//! Card E412. The tools panel and the sub-agents (CONTRACTS-4.md sections
//! 10 and 12): `list_chat_tools`, `set_tool_state`, `upsert_subagent`,
//! `remove_subagent` and `read_subagent`, with their checks and their `host`
//! events.
//!
//! Every check runs before any write; a refused command changes nothing.
//! Each change: `self.tool_memory().await?` first; then, in one
//! `self.store(|s| …)`, the store and the same change in `ToolMemory`; then
//! the event (a sub-agent event changes the list `subagents` of the
//! snapshot in the same `Registry::publish`); then the hook
//! `self.tools_changed(organization_id, workspace_id)` (CONTRACTS-4.md 4.2
//! rule 8, 10.6 rule 2).

use pitwall_agent::acp::wire::BUILT_IN_AGENTS;
use pitwall_agent::hub::MCP_TOOL_PREFIX;
use pitwall_agent::tools::{self, Family, is_model_name, parse_key};
use pitwall_core::EngineError;
use pitwall_core::limits::{
    SUBAGENT_DESCRIPTION_MAX_BYTES, SUBAGENT_MODEL_MAX_BYTES, SUBAGENT_NAME_MAX, SUBAGENT_PROMPT_MAX_BYTES, SUBAGENT_TOOLS_MAX,
    SUBAGENTS_MAX, TOOL_KEY_MAX_BYTES,
};
use pitwall_protocol::ids::is_valid_id;
use pitwall_protocol::pb;
use pitwall_protocol::pb::host_event::Event;
use pitwall_store::{SubAgentRow, ToolStateRow};

use crate::engine::{Engine, now_ms};

/// The names of the built-in agents of Claude; a sub-agent may not take one (12.1).
const CLAUDE_AGENT_NAMES: &[&str] = &["claude", "explore", "general-purpose", "plan", "statusline-setup", "web-fetch"];

/// The refusal of 12.1 for an OpenCode sub-agent whose description, prompt
/// or model holds `{env:` or `{file:` (section 18): OpenCode fills in a
/// variable of its environment or a file of the host there, inside
/// `OPENCODE_CONFIG_CONTENT` too, so the text would reach the model of every
/// OpenCode chat of the organization (check of E417, finding 3).
const OPENCODE_PLACEHOLDER: &str = "An OpenCode sub-agent cannot hold {env: or {file: in its description, prompt or model: OpenCode would fill in a variable or a file of the host there.";

impl Engine {
    /// `list_chat_tools` (10.4): `tools::chat_tools` of the input that
    /// `ToolMemory::input_for` gives for the chat. `NOT_FOUND` for no chat.
    /// An outside tool that runs with no question in the mode `AUTO` of the
    /// chat (CONTRACTS-12.md 9.6, `runs_unasked`) has `asks` false.
    pub(crate) async fn list_chat_tools(&self, chat_id: &str) -> Result<pb::ChatTools, EngineError> {
        let chat = self
            .store(|s| s.chat(chat_id))?
            .ok_or_else(|| EngineError::not_found(format!("no chat {chat_id}")))?;
        // The family of the chat from the entry of its agent (10.4, 10.3).
        let facts = self.tool_facts(chat_id, &chat.workspace_id, &chat.agent)?;
        let input = self.tool_memory().await?.input_for(&facts);
        let mut list = tools::chat_tools(&input);
        if self.runs_unasked(&facts, &chat.agent) {
            for entry in list.tools.iter_mut().filter(|entry| entry.origin() == pb::ToolOrigin::Outside) {
                entry.asks = false;
            }
        }
        Ok(list)
    }

    /// `set_tool_state` (10.1, 10.2): `NOT_FOUND` for the organization or a
    /// workspace that is not of it; `INVALID_ARGUMENT` for a key that does not
    /// parse, `ALWAYS` for a key that does not ask, `OFF` for a locked key,
    /// `UNSPECIFIED`. `INHERIT` removes the row. Sends `tools_changed`.
    pub(crate) async fn set_tool_state(&self, set: pb::SetToolState) -> Result<(), EngineError> {
        if self.store(|s| s.organization(&set.organization_id))?.is_none() {
            return Err(EngineError::not_found(format!("no organization {}", set.organization_id)));
        }
        if !set.workspace_id.is_empty() {
            let workspace = self.workspace(&set.workspace_id)?;
            let project = self.project(&workspace.project_id)?;
            if project.organization_id != set.organization_id {
                return Err(EngineError::not_found(format!(
                    "the workspace {} is not of {}",
                    set.workspace_id, set.organization_id
                )));
            }
        }
        if set.key.len() > TOOL_KEY_MAX_BYTES {
            return Err(EngineError::invalid(format!("a tool key is at most {TOOL_KEY_MAX_BYTES} bytes")));
        }
        let key = parse_key(&set.key).ok_or_else(|| EngineError::invalid(format!("this is not a tool key: {}", set.key)))?;
        // A tool of the hub has its `hub:` key: as a built-in name it would
        // reach `--disallowedTools` past the lock of 10.2 rule 4.
        if let tools::ToolKey::Builtin { name, .. } = &key
            && name.starts_with(MCP_TOOL_PREFIX)
        {
            return Err(EngineError::invalid(format!("this is not a tool key: {}", set.key)));
        }
        let state = pb::ToolState::try_from(set.state).map_err(|_| EngineError::invalid("this is not a tool state"))?;
        match state {
            pb::ToolState::Unspecified => return Err(EngineError::invalid("a state is ON, OFF, ALWAYS or INHERIT")),
            pb::ToolState::Always if !key_asks(&key) => {
                return Err(EngineError::invalid("ALWAYS is for an outside tool and for run_agent only"));
            }
            pb::ToolState::Off if key_locked(&key) => {
                return Err(EngineError::invalid(format!("{} is locked and is never off", set.key)));
            }
            _ => {}
        }

        let memory = self.tool_memory().await?;
        let organization_id = set.organization_id.clone();
        let workspace_id = set.workspace_id.clone();
        let key_text = set.key.clone();
        let inherit = state == pb::ToolState::Inherit;
        let stored = if inherit { None } else { Some(state) };
        self.store(|s| {
            if inherit {
                s.remove_tool_state(&organization_id, &workspace_id, &key_text)?;
            } else {
                s.set_tool_state(&ToolStateRow {
                    organization_id: organization_id.clone(),
                    workspace_id: workspace_id.clone(),
                    key: key_text.clone(),
                    state: state_name(state).to_string(),
                    changed_ms: now_ms(),
                })?;
            }
            memory.set_tool_state(&organization_id, &workspace_id, &key_text, stored);
            Ok(())
        })?;

        self.registry().publish(|_| {
            Some(Event::ToolsChanged(pb::ToolsChanged {
                organization_id: set.organization_id.clone(),
                workspace_id: set.workspace_id.clone(),
            }))
        });
        self.tools_changed(&set.organization_id, &set.workspace_id);
        Ok(())
    }

    /// `upsert_subagent` (12.1): `check_subagent`, `NOT_FOUND` for the
    /// organization, `ALREADY_EXISTS` for the name in the organization and
    /// the family, `LIMIT_EXCEEDED` above `SUBAGENTS_MAX`,
    /// `FAILED_PRECONDITION` for a change of `organization_id` or of
    /// `family`. Sends `subagent_upserted` with an empty `prompt` (12.2).
    pub(crate) async fn upsert_subagent(&self, upsert: pb::UpsertSubAgent) -> Result<pb::SubAgent, EngineError> {
        let subagent = upsert.subagent.ok_or_else(|| EngineError::invalid("a sub-agent"))?;
        check_subagent(&subagent)?;
        let made = pb::SubAgent {
            updated_ms: now_ms(),
            ..subagent
        };
        let row = SubAgentRow {
            subagent_id: made.subagent_id.clone(),
            organization_id: made.organization_id.clone(),
            name: made.name.clone(),
            family: made.family.clone(),
            description: made.description.clone(),
            prompt: made.prompt.clone(),
            model: made.model.clone(),
            tools: made.tools.clone(),
            updated_ms: made.updated_ms,
        };
        let event = pb::SubAgent {
            prompt: String::new(),
            ..made.clone()
        };
        // The checks, the write and the list of the snapshot in one call of
        // the store: a write of another connection cannot come in between,
        // and the lists are published in the order of the writes.
        self.store(|s| {
            if let Err(refused) = check_subagent_rows(s, &row) {
                return Ok(Err(refused));
            }
            s.upsert_subagent(&row)?;
            let list: Vec<pb::SubAgent> = s.subagents()?.iter().map(subagent_pb).collect();
            self.registry().publish(|snapshot| {
                snapshot.subagents = list.clone();
                Some(Event::SubagentUpserted(event.clone()))
            });
            Ok(Ok(()))
        })??;
        self.tools_changed(&made.organization_id, "");
        Ok(made)
    }

    /// `remove_subagent`: `NOT_FOUND`. Sends `subagent_removed`.
    pub(crate) async fn remove_subagent(&self, subagent_id: &str) -> Result<(), EngineError> {
        let removed = subagent_id.to_string();
        // One call of the store, as in `upsert_subagent`.
        let existing = self
            .store(|s| {
                let Some(existing) = s.subagent(subagent_id)? else {
                    return Ok(None);
                };
                s.remove_subagent(subagent_id)?;
                let list: Vec<pb::SubAgent> = s.subagents()?.iter().map(subagent_pb).collect();
                self.registry().publish(|snapshot| {
                    snapshot.subagents = list.clone();
                    Some(Event::SubagentRemoved(pb::Removed { id: removed.clone() }))
                });
                Ok(Some(existing))
            })?
            .ok_or_else(|| EngineError::not_found(format!("no sub-agent {subagent_id}")))?;
        self.tools_changed(&existing.organization_id, "");
        Ok(())
    }

    /// `read_subagent`: the sub-agent with its prompt. `NOT_FOUND`.
    pub(crate) async fn read_subagent(&self, subagent_id: &str) -> Result<pb::SubAgent, EngineError> {
        self.store(|s| s.subagent(subagent_id))?
            .as_ref()
            .map(subagent_pb)
            .ok_or_else(|| EngineError::not_found(format!("no sub-agent {subagent_id}")))
    }

    /// The sub-agents for `HostSnapshot.subagents`, each with an empty
    /// prompt, by organization, family, then name.
    pub(crate) async fn subagent_snapshot(&self) -> Result<Vec<pb::SubAgent>, EngineError> {
        Ok(self.store(|s| s.subagents())?.iter().map(subagent_pb).collect())
    }
}

/// The checks of `upsert_subagent` against the store (12.1): the
/// organization, the name in the organization and the family,
/// `SUBAGENTS_MAX`, and no change of organization or family.
fn check_subagent_rows(s: &pitwall_store::Store, row: &SubAgentRow) -> Result<(), EngineError> {
    let refused = |code, text: String| Err(EngineError::new(code, text));
    let read = |error: pitwall_store::StoreError| EngineError::from(error);
    if s.organization(&row.organization_id).map_err(read)?.is_none() {
        return Err(EngineError::not_found(format!("no organization {}", row.organization_id)));
    }
    let existing = s.subagent(&row.subagent_id).map_err(read)?;
    let twins = s.subagents_of(&row.organization_id, &row.family).map_err(read)?;
    if twins
        .iter()
        .any(|other| other.name == row.name && other.subagent_id != row.subagent_id)
    {
        return refused(
            pb::ErrorCode::AlreadyExists,
            format!("the sub-agent {} of this family exists", row.name),
        );
    }
    if existing.is_none() && s.count_subagents(&row.organization_id, &row.family).map_err(read)? >= SUBAGENTS_MAX {
        return refused(
            pb::ErrorCode::LimitExceeded,
            format!("at most {SUBAGENTS_MAX} sub-agents for one organization and family"),
        );
    }
    if let Some(existing) = &existing
        && (existing.organization_id != row.organization_id || existing.family != row.family)
    {
        return refused(
            pb::ErrorCode::FailedPrecondition,
            "a sub-agent keeps its organization and its family".to_string(),
        );
    }
    Ok(())
}

/// One stored row as the wire message (with its prompt, if the read had one).
fn subagent_pb(row: &SubAgentRow) -> pb::SubAgent {
    pb::SubAgent {
        subagent_id: row.subagent_id.clone(),
        organization_id: row.organization_id.clone(),
        name: row.name.clone(),
        family: row.family.clone(),
        description: row.description.clone(),
        prompt: row.prompt.clone(),
        model: row.model.clone(),
        tools: row.tools.clone(),
        updated_ms: row.updated_ms,
    }
}

/// 10.2 rule 3: `ALWAYS` is for the key of an outside tool and for `hub:run_agent`.
fn key_asks(key: &tools::ToolKey) -> bool {
    match key {
        // The hub name of an outside tool always holds `__` (5.1 rule 2).
        tools::ToolKey::Hub(name) => name == "run_agent" || name.contains("__"),
        _ => false,
    }
}

/// 10.2 rule 4: the two locked keys.
fn key_locked(key: &tools::ToolKey) -> bool {
    match key {
        tools::ToolKey::Hub(name) => name == "workspace_info",
        tools::ToolKey::Builtin { family, name } => *family == Family::Codex && name == tools::CODEX_APPLY_PATCH.name,
        _ => false,
    }
}

/// The stored name of a `ToolState` (`on`, `off` or `always`).
fn state_name(state: pb::ToolState) -> &'static str {
    match state {
        pb::ToolState::On | pb::ToolState::Unspecified | pb::ToolState::Inherit => "on",
        pb::ToolState::Off => "off",
        pb::ToolState::Always => "always",
    }
}

/// True when one of the texts holds `{env:` or `{file:`, in any case: what
/// OpenCode fills in (12.1).
fn has_placeholder(texts: &[&str]) -> bool {
    texts.iter().any(|text| {
        let text = text.to_lowercase();
        text.contains("{env:") || text.contains("{file:")
    })
}

/// True for a stored OpenCode sub-agent that the two rules of 12.1 for
/// `opencode` let into `OPENCODE_CONFIG_CONTENT`: not named as a built-in
/// agent of OpenCode, and no `{env:` or `{file:` in its description, prompt
/// or model. A row written before those rules (card E412) can break them;
/// the start leaves it out (12.4).
pub(crate) fn opencode_row_allowed(row: &SubAgentRow) -> bool {
    !BUILT_IN_AGENTS.contains(&row.name.as_str()) && !has_placeholder(&[&row.description, &row.prompt, &row.model])
}

/// The checks of 12.1, else `INVALID_ARGUMENT`: `subagent_id` a UUID v4;
/// `name` 1 to `SUBAGENT_NAME_MAX` characters of `a-z`, `0-9` and `-`, the
/// first a letter, not a built-in agent of Claude (`claude`, `explore`,
/// `general-purpose`, `plan`, `statusline-setup`, `web-fetch`), and for
/// `opencode` not a built-in agent of OpenCode (`build`, `plan`, `general`,
/// `explore`: ours would take its place); `family` `claude` or `opencode`
/// (`codex` refused); `description` 1 to `SUBAGENT_DESCRIPTION_MAX_BYTES`,
/// no control character but the line end; `prompt` 1 to
/// `SUBAGENT_PROMPT_MAX_BYTES`; `model` empty or `tools::is_model_name`, and
/// for `opencode` `<provider>/<model>`; for `opencode`, no `{env:` and no
/// `{file:` (in any case) in `description`, `prompt` and `model`
/// (`OPENCODE_PLACEHOLDER`); `tools` at most `SUBAGENT_TOOLS_MAX` names, for
/// `opencode` each of 10.3, for `claude` each of `A-Z`, `a-z`, `0-9`, `_`.
pub fn check_subagent(subagent: &pb::SubAgent) -> Result<(), EngineError> {
    if !is_valid_id(&subagent.subagent_id) {
        return Err(EngineError::invalid("the ID of a sub-agent is a UUID v4 in lower case"));
    }
    let name: Vec<char> = subagent.name.chars().collect();
    let first_ok = name.first().is_some_and(|c| c.is_ascii_lowercase());
    let body_ok = name.iter().all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || *c == '-');
    if !first_ok || !body_ok || name.len() > SUBAGENT_NAME_MAX {
        return Err(EngineError::invalid(format!(
            "the name of a sub-agent is 1 to {SUBAGENT_NAME_MAX} characters of a-z, 0-9 and -, the first a letter"
        )));
    }
    if CLAUDE_AGENT_NAMES.contains(&subagent.name.as_str()) {
        return Err(EngineError::invalid(format!("{} is a built-in agent of Claude", subagent.name)));
    }
    let family = match Family::from_name(&subagent.family) {
        Some(family @ (Family::Claude | Family::OpenCode)) => family,
        _ => return Err(EngineError::invalid("the family of a sub-agent is claude or opencode")),
    };
    if subagent.description.is_empty() || subagent.description.len() > SUBAGENT_DESCRIPTION_MAX_BYTES {
        return Err(EngineError::invalid(format!(
            "the description of a sub-agent is 1 to {SUBAGENT_DESCRIPTION_MAX_BYTES} bytes"
        )));
    }
    if subagent.description.chars().any(|c| c != '\n' && c.is_control()) {
        return Err(EngineError::invalid(
            "the description of a sub-agent holds no control character but the line end",
        ));
    }
    if subagent.prompt.is_empty() || subagent.prompt.len() > SUBAGENT_PROMPT_MAX_BYTES {
        return Err(EngineError::invalid(format!(
            "the prompt of a sub-agent is 1 to {SUBAGENT_PROMPT_MAX_BYTES} bytes"
        )));
    }
    if !is_model_name(&subagent.model) || subagent.model.len() > SUBAGENT_MODEL_MAX_BYTES {
        return Err(EngineError::invalid("the model of a sub-agent is empty or a model name"));
    }
    if family == Family::OpenCode && !subagent.model.is_empty() && !subagent.model.contains('/') {
        return Err(EngineError::invalid("the model of an OpenCode sub-agent is <provider>/<model>"));
    }
    if family == Family::OpenCode && BUILT_IN_AGENTS.contains(&subagent.name.as_str()) {
        return Err(EngineError::invalid(format!("{} is a built-in agent of OpenCode", subagent.name)));
    }
    if family == Family::OpenCode && has_placeholder(&[&subagent.description, &subagent.prompt, &subagent.model]) {
        return Err(EngineError::invalid(OPENCODE_PLACEHOLDER));
    }
    if subagent.tools.len() > SUBAGENT_TOOLS_MAX {
        return Err(EngineError::invalid(format!("a sub-agent has at most {SUBAGENT_TOOLS_MAX} tools")));
    }
    for tool in &subagent.tools {
        match family {
            Family::Claude => {
                let ok = !tool.is_empty() && tool.chars().all(|c| c.is_ascii_alphanumeric() || c == '_');
                if !ok {
                    return Err(EngineError::invalid(format!("{tool} is not a tool name of Claude")));
                }
            }
            _ => {
                if !family.builtins().contains(&tool.as_str()) {
                    return Err(EngineError::invalid(format!("{tool} is not a built-in tool of OpenCode")));
                }
            }
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use pitwall_protocol::ids::new_id;

    fn base(family: &str) -> pb::SubAgent {
        pb::SubAgent {
            subagent_id: new_id(),
            organization_id: "org-1".to_string(),
            name: "reviewer".to_string(),
            family: family.to_string(),
            description: "Reviews code".to_string(),
            prompt: "You are a code reviewer.".to_string(),
            model: String::new(),
            tools: Vec::new(),
            updated_ms: 0,
        }
    }

    #[test]
    fn e412_a_description_with_a_tab_is_refused() {
        let mut subagent = base("claude");
        subagent.description = "Reviews\tcode".to_string();
        assert!(check_subagent(&subagent).is_err());
    }

    #[test]
    fn e412_a_description_with_a_line_end_is_taken() {
        let mut subagent = base("claude");
        subagent.description = "Reviews code.\nOnly reads.".to_string();
        assert!(check_subagent(&subagent).is_ok());
    }

    #[test]
    fn e412_an_opencode_model_without_a_slash_is_refused() {
        let mut subagent = base("opencode");
        subagent.model = "deepseek-chat".to_string();
        assert!(check_subagent(&subagent).is_err());
        subagent.model = "deepseek/deepseek-chat".to_string();
        assert!(check_subagent(&subagent).is_ok());
    }
}
