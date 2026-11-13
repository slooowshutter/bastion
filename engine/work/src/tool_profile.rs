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

use pitwall_core::{EngineError, not_built};
use pitwall_protocol::pb;

use crate::engine::Engine;

impl Engine {
    /// `list_chat_tools` (10.4): `tools::chat_tools` of the input that
    /// `ToolMemory::input_for` gives for the chat. `NOT_FOUND` for no chat.
    pub(crate) async fn list_chat_tools(&self, chat_id: &str) -> Result<pb::ChatTools, EngineError> {
        let _ = chat_id;
        not_built("E412")
    }

    /// `set_tool_state` (10.1, 10.2): `NOT_FOUND` for the organization or a
    /// workspace that is not of it; `INVALID_ARGUMENT` for a key that does not
    /// parse, `ALWAYS` for a key that does not ask, `OFF` for a locked key,
    /// `UNSPECIFIED`. `INHERIT` removes the row. Sends `tools_changed`.
    pub(crate) async fn set_tool_state(&self, set: pb::SetToolState) -> Result<(), EngineError> {
        let _ = set;
        not_built("E412")
    }

    /// `upsert_subagent` (12.1): `check_subagent`, `NOT_FOUND` for the
    /// organization, `ALREADY_EXISTS` for the name in the organization and
    /// the family, `LIMIT_EXCEEDED` above `SUBAGENTS_MAX`,
    /// `FAILED_PRECONDITION` for a change of `organization_id` or of
    /// `family`. Sends `subagent_upserted` with an empty `prompt` (12.2).
    pub(crate) async fn upsert_subagent(&self, upsert: pb::UpsertSubAgent) -> Result<pb::SubAgent, EngineError> {
        let _ = upsert;
        not_built("E412")
    }

    /// `remove_subagent`: `NOT_FOUND`. Sends `subagent_removed`.
    pub(crate) async fn remove_subagent(&self, subagent_id: &str) -> Result<(), EngineError> {
        let _ = subagent_id;
        not_built("E412")
    }

    /// `read_subagent`: the sub-agent with its prompt. `NOT_FOUND`.
    pub(crate) async fn read_subagent(&self, subagent_id: &str) -> Result<pb::SubAgent, EngineError> {
        let _ = subagent_id;
        not_built("E412")
    }

    /// The sub-agents for `HostSnapshot.subagents`, each with an empty
    /// prompt, by organization, family, then name.
    #[allow(dead_code)] // The snapshot of card E419 reads it.
    pub(crate) async fn subagent_snapshot(&self) -> Result<Vec<pb::SubAgent>, EngineError> {
        not_built("E412")
    }
}

/// The checks of 12.1, else `INVALID_ARGUMENT`: `subagent_id` a UUID v4;
/// `name` 1 to `SUBAGENT_NAME_MAX` characters of `a-z`, `0-9` and `-`, the
/// first a letter, not a built-in agent of Claude (`claude`, `explore`,
/// `general-purpose`, `plan`, `statusline-setup`, `web-fetch`); `family`
/// `claude` or `opencode` (`codex` refused); `description` 1 to
/// `SUBAGENT_DESCRIPTION_MAX_BYTES`, no control character but the line end;
/// `prompt` 1 to `SUBAGENT_PROMPT_MAX_BYTES`; `model` empty or
/// `tools::is_model_name`, and for `opencode` `<provider>/<model>`; `tools`
/// at most `SUBAGENT_TOOLS_MAX` names, for `opencode` each of 10.3, for
/// `claude` each of `A-Z`, `a-z`, `0-9`, `_`.
#[allow(dead_code)] // `upsert_subagent` calls it from card E412.
pub fn check_subagent(subagent: &pb::SubAgent) -> Result<(), EngineError> {
    let _ = subagent;
    not_built("E412")
}
