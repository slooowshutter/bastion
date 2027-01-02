//! Card E56. The registry of agents: the table `agent` (CONTRACTS-5.md
//! section 21), the three built-in entries (3.2), and every check of an
//! entry (3.1 and 17.1).
//!
//! **The lead reads the guards of `check_entry` one by one**: the names of
//! a variable that look like a key, the names that the engine sets itself,
//! and the rule that no field holds a path of the host. They are a guard
//! against a mistake, not a proof (3.1).
//!
//! No value of `env` is ever written to a log or to the text of an error:
//! an error names the variable, never its value.

use bastion_core::limits::{
    AGENT_ARG_MAX_BYTES, AGENT_ARGS_MAX, AGENT_ENTRY_MAX_BYTES, AGENT_ENV_MAX, AGENT_ENV_NAME_MAX, AGENT_ENV_VALUE_MAX_BYTES, AGENT_ID_MAX,
    AGENT_MODELS_MAX, AGENT_NAME_MAX, AGENTS_MAX, EVENT_NAME_MAX_BYTES,
};
use bastion_protocol::pb;
use prost::Message;
use rusqlite::OptionalExtension;

use crate::{Result, Store, StoreError};

/// The four entries of 3.2, in this order: (`agent_id`, kind, flavor,
/// `command`, name). Each host has them, and none can be removed.
pub const BUILT_IN: [(&str, pb::AgentKind, &str, &[&str], &str); 4] = [
    ("claude", pb::AgentKind::Claude, "", &["claude"], "Claude Code"),
    ("codex", pb::AgentKind::Codex, "", &["codex"], "Codex"),
    ("opencode", pb::AgentKind::Acp, "opencode", &["opencode", "acp"], "OpenCode"),
    ("antigravity", pb::AgentKind::Acp, "antigravity", &["agy", "acp"], "Antigravity"),
];

/// The starts of the names of variables that the engine sets itself or
/// that move the config of an agent (3.1): a name that starts with one of
/// them is refused. `CODEX_` holds `CODEX_HOME`, `CLAUDE_CONFIG` holds
/// `CLAUDE_CONFIG_DIR`, `OPENCODE_CONFIG` holds `OPENCODE_CONFIG_CONTENT`
/// and `OPENCODE_CONFIG` itself (which would load a workspace file that
/// 5.10 never checks), `XDG_` holds `XDG_CONFIG_HOME` and `XDG_DATA_HOME`
/// (the config and the data folders of OpenCode).
pub const ENGINE_VARIABLE_PREFIXES: [&str; 5] = ["CODEX_", "CLAUDE_CONFIG", "OPENCODE_CONFIG", "BASTION_", "XDG_"];

/// The whole names of variables that are refused for the same reason
/// (3.1): `HOME` moves every config folder of an agent.
pub const ENGINE_VARIABLE_NAMES: [&str; 1] = ["HOME"];

/// The built-in entries of `BUILT_IN` as `Agent` messages, in their
/// order: no `env`, no model provider, `built_in` true.
pub fn built_in_agents() -> Vec<pb::Agent> {
    BUILT_IN
        .iter()
        .map(|(agent_id, kind, flavor, command, name)| pb::Agent {
            agent_id: (*agent_id).to_string(),
            kind: *kind as i32,
            name: (*name).to_string(),
            command: command.iter().map(|part| (*part).to_string()).collect(),
            env: Vec::new(),
            flavor: (*flavor).to_string(),
            model_provider: None,
            built_in: true,
        })
        .collect()
}

/// The text of the `kind` column (section 21): `claude`, `codex` or `acp`.
fn kind_text(kind: pb::AgentKind) -> &'static str {
    match kind {
        pb::AgentKind::Claude => "claude",
        pb::AgentKind::Codex => "codex",
        pb::AgentKind::Acp => "acp",
        pb::AgentKind::Unspecified => "unspecified",
    }
}

/// The text of the `kind` column from its wire number, after `check_entry`.
fn kind_of(kind: i32) -> Result<pb::AgentKind> {
    match pb::AgentKind::try_from(kind) {
        Ok(kind @ (pb::AgentKind::Claude | pb::AgentKind::Codex | pb::AgentKind::Acp)) => Ok(kind),
        _ => Err(StoreError::Corrupt(format!("an agent entry holds the kind {kind}"))),
    }
}

/// The kind of a stored text. Another text is a value that the schema does
/// not allow: `store.agents()` refuses it as `Corrupt`.
fn kind_from_text(text: &str) -> Result<pb::AgentKind> {
    match text {
        "claude" => Ok(pb::AgentKind::Claude),
        "codex" => Ok(pb::AgentKind::Codex),
        "acp" => Ok(pb::AgentKind::Acp),
        other => Err(StoreError::Corrupt(format!("an agent entry holds the kind {other}"))),
    }
}

/// The other side: a `u64` time that does not fit the `INTEGER` column.
fn ms_to_i64(value: u64) -> Result<i64> {
    i64::try_from(value).map_err(|_| StoreError::Corrupt(format!("a time does not fit the store: {value}")))
}

/// The nine raw columns of one `agent` row, in the order of `SELECT`.
type RawAgent = (String, String, String, String, String, String, String, String, i64);

/// Parses the JSON list of texts of `command` or `models`.
fn json_list(field: &str, text: &str) -> Result<Vec<String>> {
    serde_json::from_str::<Vec<String>>(text)
        .map_err(|error| StoreError::Corrupt(format!("the {field} of an agent entry is not a JSON list of texts: {error}")))
}

/// Parses the JSON list of `[name, value]` of `env`. The error text names
/// the agent ID and the column only: the serde_json error can quote a value
/// of `env`, which is never written down.
fn json_env(agent_id: &str, text: &str) -> Result<Vec<pb::AgentEnv>> {
    let pairs = serde_json::from_str::<Vec<(String, String)>>(text)
        .map_err(|_| StoreError::Corrupt(format!("the env of the agent {agent_id} is not a JSON list of pairs")))?;
    Ok(pairs.into_iter().map(|(name, value)| pb::AgentEnv { name, value }).collect())
}

/// Builds one entry from its nine raw columns. A `kind` that is not
/// `claude`, `codex` or `acp`, or a JSON list that does not read, is
/// `StoreError::Corrupt`.
fn agent_from_raw(raw: RawAgent) -> Result<pb::Agent> {
    let (agent_id, kind, flavor, name, command, env, provider, models, built_in) = raw;
    let kind = kind_from_text(&kind)?;
    let command = json_list("command", &command)?;
    let env = json_env(&agent_id, &env)?;
    let models = json_list("models", &models)?;
    let model_provider = if provider.is_empty() {
        None
    } else {
        Some(pb::ModelProvider { provider, models })
    };
    Ok(pb::Agent {
        agent_id,
        kind: kind as i32,
        name,
        command,
        env,
        flavor,
        model_provider,
        built_in: built_in != 0,
    })
}

/// True for a name that ends with one of the four words of 3.1, with no
/// case.
fn ends_with_a_key_word(name: &str) -> bool {
    let upper = name.to_ascii_uppercase();
    ["KEY", "TOKEN", "SECRET", "PASSWORD"].iter().any(|word| upper.ends_with(word))
}

/// True for a name that the engine sets itself or that moves an agent's
/// config (3.1): compared with its case as written.
fn is_engine_variable(name: &str) -> bool {
    ENGINE_VARIABLE_PREFIXES.iter().any(|prefix| name.starts_with(prefix)) || ENGINE_VARIABLE_NAMES.contains(&name)
}

/// True for a name of a variable: `[A-Za-z_][A-Za-z0-9_]*`.
fn is_variable_name(name: &str) -> bool {
    let mut chars = name.chars();
    match chars.next() {
        Some(first) if first.is_ascii_alphabetic() || first == '_' => {}
        _ => return false,
    }
    chars.all(|c| c.is_ascii_alphanumeric() || c == '_')
}

/// The agent ID rule (3.1 rule 1): 1 to `AGENT_ID_MAX` characters of `a` to
/// `z`, `0` to `9` and `-`, the first a letter.
pub fn agent_id_ok(id: &str) -> bool {
    (1..=AGENT_ID_MAX).contains(&id.chars().count())
        && id
            .chars()
            .enumerate()
            .all(|(at, c)| c.is_ascii_lowercase() || (at > 0 && (c.is_ascii_digit() || c == '-')))
}

/// The provider rule (17.1): 1 to `AGENT_ID_MAX` characters of letters,
/// digits, `_`, `-` and `.`.
pub fn provider_ok(provider: &str) -> bool {
    (1..=AGENT_ID_MAX).contains(&provider.chars().count())
        && provider.chars().all(|c| c.is_ascii_alphanumeric() || matches!(c, '_' | '-' | '.'))
}

/// Every check of an entry that a client sent (3.1 and 17.1). `Ok` when the
/// entry may be stored. `built_in` is not looked at: the engine sets it.
///
/// `StoreError::Invalid` (`INVALID_ARGUMENT`), with a text that names the
/// field (and for a variable its name, never its value), for the first
/// rule that fails, in this order:
///
/// 1. `agent_id`: 1 to `AGENT_ID_MAX` characters, each `a` to `z`, `0` to
///    `9` or `-`, the first a letter.
/// 2. `kind`: `CLAUDE`, `CODEX` or `ACP` (not `UNSPECIFIED`, not a number
///    that the enum does not name).
/// 3. `name`: 1 to `AGENT_NAME_MAX` characters (`chars().count()`), none a
///    control character (`char::is_control`).
/// 4. `command`: 1 to `AGENT_ARGS_MAX` entries, each at most
///    `AGENT_ARG_MAX_BYTES` bytes. The first entry is not empty and holds no
///    `/`. No entry starts with `/` or `~`.
/// 5. `env`: 0 to `AGENT_ENV_MAX` variables. A name matches
///    `[A-Za-z_][A-Za-z0-9_]*` and has at most `AGENT_ENV_NAME_MAX`
///    characters. A name that ends with `KEY`, `TOKEN`, `SECRET` or
///    `PASSWORD`, compared with no case (`API_KEY`, `github_token`,
///    `MyPassword`), is refused. A name that starts with one of
///    `ENGINE_VARIABLE_PREFIXES` (`CODEX_`, `CLAUDE_CONFIG`,
///    `OPENCODE_CONFIG`, `BASTION_`, `XDG_`; so `OPENCODE_CONFIG` itself,
///    `XDG_DATA_HOME` and `BASTION_` alone too), or that is one of
///    `ENGINE_VARIABLE_NAMES` (`HOME`), is refused (3.1, the names that the
///    engine sets itself or that move an agent's config). These are
///    compared with their case as written here: `codex_home` and
///    `xdg_data_home` are names that no program reads, and are allowed. A value has at most
///    `AGENT_ENV_VALUE_MAX_BYTES` bytes and does not start with `/` or
///    `~`. Two variables with the same name are refused (3.1).
/// 6. `flavor`: empty, or `opencode` or `antigravity` with the kind `ACP`.
/// 7. `model_provider`, when it is set: only for the kind `CODEX`, or the
///    kind `ACP` with the flavor `opencode`. `provider` is 1 to
///    `AGENT_ID_MAX` characters, each an ASCII letter, an ASCII digit, `_`,
///    `-` or `.`. `models` has 1 to `AGENT_MODELS_MAX` names, each 1 to
///    `EVENT_NAME_MAX_BYTES` bytes (a model name of 0 bytes is refused:
///    3.1).
///
/// Then `StoreError::Full` (`LIMIT_EXCEEDED`) when the encoded entry
/// (`prost::Message::encoded_len`) is more than `AGENT_ENTRY_MAX_BYTES`.
/// Exactly a limit is allowed, for every limit of this list.
pub fn check_entry(agent: &pb::Agent) -> Result<()> {
    // 1. agent_id
    if !agent_id_ok(&agent.agent_id) {
        return Err(StoreError::Invalid(
            "the agent_id must have 1 to AGENT_ID_MAX characters of a-z, 0-9 and -, the first a letter".into(),
        ));
    }

    // 2. kind
    let kind = match pb::AgentKind::try_from(agent.kind) {
        Ok(kind @ (pb::AgentKind::Claude | pb::AgentKind::Codex | pb::AgentKind::Acp)) => kind,
        _ => {
            return Err(StoreError::Invalid("the kind of an agent entry is CLAUDE, CODEX or ACP".into()));
        }
    };

    // 3. name
    let name_len = agent.name.chars().count();
    if !(1..=AGENT_NAME_MAX).contains(&name_len) || agent.name.chars().any(char::is_control) {
        return Err(StoreError::Invalid(
            "the name of an agent must have 1 to AGENT_NAME_MAX characters, with no control character".into(),
        ));
    }

    // 4. command
    if agent.command.is_empty() || agent.command.len() > AGENT_ARGS_MAX {
        return Err(StoreError::Invalid(format!(
            "the command of an agent has 1 to {AGENT_ARGS_MAX} entries"
        )));
    }
    for (at, part) in agent.command.iter().enumerate() {
        if part.len() > AGENT_ARG_MAX_BYTES {
            return Err(StoreError::Invalid(format!(
                "an entry of the command is more than {AGENT_ARG_MAX_BYTES} bytes"
            )));
        }
        if at == 0 && part.is_empty() {
            return Err(StoreError::Invalid("the first entry of the command is not empty".into()));
        }
        if at == 0 && part.contains('/') {
            return Err(StoreError::Invalid("the first entry of the command holds no /".into()));
        }
        if part.starts_with('/') || part.starts_with('~') {
            return Err(StoreError::Invalid(
                "no entry of the command starts with / or ~ (no path of the host)".into(),
            ));
        }
    }

    // 5. env
    if agent.env.len() > AGENT_ENV_MAX {
        return Err(StoreError::Invalid(format!("an agent has at most {AGENT_ENV_MAX} variables")));
    }
    let mut seen: Vec<&str> = Vec::with_capacity(agent.env.len());
    for variable in &agent.env {
        let name = variable.name.as_str();
        if name.chars().count() > AGENT_ENV_NAME_MAX || !is_variable_name(name) {
            return Err(StoreError::Invalid(format!(
                "the name of the variable {name} is not [A-Za-z_][A-Za-z0-9_]* of at most {AGENT_ENV_NAME_MAX} characters"
            )));
        }
        if ends_with_a_key_word(name) {
            return Err(StoreError::Invalid(format!(
                "a variable named {name} looks like a key: a name that ends with KEY, TOKEN, SECRET or PASSWORD is refused"
            )));
        }
        if is_engine_variable(name) {
            return Err(StoreError::Invalid(format!(
                "the variable {name} is set by the engine or moves an agent's config"
            )));
        }
        if variable.value.len() > AGENT_ENV_VALUE_MAX_BYTES {
            return Err(StoreError::Invalid(format!(
                "the value of the variable {name} is more than {AGENT_ENV_VALUE_MAX_BYTES} bytes"
            )));
        }
        if variable.value.starts_with('/') || variable.value.starts_with('~') {
            return Err(StoreError::Invalid(format!(
                "the value of the variable {name} starts with / or ~ (no path of the host)"
            )));
        }
        if seen.contains(&name) {
            return Err(StoreError::Invalid(format!("the variable {name} is given twice")));
        }
        seen.push(name);
    }

    // 6. flavor
    if !agent.flavor.is_empty() && !(matches!(agent.flavor.as_str(), "opencode" | "antigravity") && kind == pb::AgentKind::Acp) {
        return Err(StoreError::Invalid(
            "the flavor is empty, or opencode or antigravity for the kind ACP".into(),
        ));
    }

    // 7. model_provider
    if let Some(provider) = &agent.model_provider {
        let allowed = kind == pb::AgentKind::Codex || (kind == pb::AgentKind::Acp && agent.flavor == "opencode");
        if !allowed {
            return Err(StoreError::Invalid(
                "a model provider is only for the kind CODEX, or ACP with the flavor opencode".into(),
            ));
        }
        if !provider_ok(&provider.provider) {
            return Err(StoreError::Invalid(
                "the provider is 1 to AGENT_ID_MAX characters of letters, digits, _ - and .".into(),
            ));
        }
        if provider.models.is_empty() || provider.models.len() > AGENT_MODELS_MAX {
            return Err(StoreError::Invalid(format!(
                "a model provider has 1 to {AGENT_MODELS_MAX} model names"
            )));
        }
        for model in &provider.models {
            if model.is_empty() || model.len() > EVENT_NAME_MAX_BYTES {
                return Err(StoreError::Invalid(format!("a model name has 1 to {EVENT_NAME_MAX_BYTES} bytes")));
            }
        }
    }

    if agent.encoded_len() > AGENT_ENTRY_MAX_BYTES {
        return Err(StoreError::Full(format!(
            "the encoded agent entry is more than {AGENT_ENTRY_MAX_BYTES} bytes"
        )));
    }
    Ok(())
}

/// The JSON text of the `env` column.
fn env_text(env: &[pb::AgentEnv]) -> Result<String> {
    let pairs: Vec<(&str, &str)> = env
        .iter()
        .map(|variable| (variable.name.as_str(), variable.value.as_str()))
        .collect();
    serde_json::to_string(&pairs).map_err(|error| StoreError::Corrupt(format!("the env could not be written: {error}")))
}

impl Store {
    /// Every entry of the registry, in the order of `position`. The stored
    /// JSON lists give `command`, `env` (a list of `[name, value]`) and
    /// `models`; `provider` empty gives no `model_provider`. A row whose
    /// `kind` is not `claude`, `codex` or `acp`, or whose JSON does not
    /// read, is `StoreError::Corrupt`.
    pub fn agents(&self) -> Result<Vec<pb::Agent>> {
        let mut stmt = self
            .conn()
            .prepare("SELECT agent_id, kind, flavor, name, command, env, provider, models, built_in FROM agent ORDER BY position")?;
        let rows = stmt.query_map([], |row| {
            Ok((
                row.get::<_, String>(0)?,
                row.get::<_, String>(1)?,
                row.get::<_, String>(2)?,
                row.get::<_, String>(3)?,
                row.get::<_, String>(4)?,
                row.get::<_, String>(5)?,
                row.get::<_, String>(6)?,
                row.get::<_, String>(7)?,
                row.get::<_, i64>(8)?,
            ))
        })?;
        let mut agents = Vec::new();
        for row in rows {
            agents.push(agent_from_raw(row?)?);
        }
        Ok(agents)
    }

    /// One entry, or `None` when the registry has no entry with that ID.
    pub fn agent(&self, agent_id: &str) -> Result<Option<pb::Agent>> {
        let raw = self
            .conn()
            .query_row(
                "SELECT agent_id, kind, flavor, name, command, env, provider, models, built_in FROM agent WHERE agent_id = ?1",
                [agent_id],
                |row| {
                    Ok((
                        row.get::<_, String>(0)?,
                        row.get::<_, String>(1)?,
                        row.get::<_, String>(2)?,
                        row.get::<_, String>(3)?,
                        row.get::<_, String>(4)?,
                        row.get::<_, String>(5)?,
                        row.get::<_, String>(6)?,
                        row.get::<_, String>(7)?,
                        row.get::<_, i64>(8)?,
                    ))
                },
            )
            .optional()?;
        match raw {
            Some(raw) => Ok(Some(agent_from_raw(raw)?)),
            None => Ok(None),
        }
    }

    /// Makes each entry of `BUILT_IN` that the table does not hold, with
    /// `built_in` 1, `created_ms` = `now_ms` and the next `position`. An
    /// entry that is there is not changed (the owner may have renamed it).
    /// The engine calls it at each start (3.2). Safe to repeat.
    pub fn add_built_in_agents(&self, now_ms: u64) -> Result<()> {
        let tx = self.conn().unchecked_transaction()?;
        let mut position: i64 = tx.query_row("SELECT COALESCE(MAX(position), -1) + 1 FROM agent", [], |row| row.get(0))?;
        for (agent_id, kind, flavor, command, name) in BUILT_IN.iter() {
            let there: Option<String> = tx
                .query_row("SELECT agent_id FROM agent WHERE agent_id = ?1", [*agent_id], |row| row.get(0))
                .optional()?;
            if there.is_some() {
                continue;
            }
            let command_text = serde_json::to_string(command)
                .map_err(|error| StoreError::Corrupt(format!("a built-in command could not be written: {error}")))?;
            tx.execute(
                "INSERT INTO agent (agent_id, kind, flavor, name, command, env, provider, models, built_in, position, created_ms)
                 VALUES (?1, ?2, ?3, ?4, ?5, '[]', '', '[]', 1, ?6, ?7)",
                rusqlite::params![agent_id, kind_text(*kind), flavor, name, command_text, position, ms_to_i64(now_ms)?],
            )?;
            position += 1;
        }
        tx.commit()?;
        Ok(())
    }

    /// `upsert_agent` (section 2, 3.1, 3.2). Gives the entry as it is stored.
    ///
    /// - A new `agent_id`: `check_entry`, then `StoreError::Full` when the
    ///   registry holds `AGENTS_MAX` entries already. The row gets
    ///   `built_in` 0, `created_ms` = `now_ms` and a `position` one more than
    ///   the highest.
    /// - An `agent_id` that is there: the stored `kind` and `built_in` are
    ///   kept, whatever the client sent (the schema: "replaces every field
    ///   except `kind` and `built_in`"), and `check_entry` runs on the entry
    ///   with them. For a built-in entry every field but `name` must equal
    ///   the stored one, else `StoreError::Refused` (`FAILED_PRECONDITION`).
    ///   `position` and `created_ms` do not change.
    ///
    /// The same entry sent twice gives the same row (safe to repeat).
    pub fn upsert_agent(&self, agent: &pb::Agent, now_ms: u64) -> Result<pb::Agent> {
        match self.agent(&agent.agent_id)? {
            None => {
                check_entry(agent)?;
                let count: i64 = self.conn().query_row("SELECT COUNT(*) FROM agent", [], |row| row.get(0))?;
                if usize::try_from(count).map_err(|_| StoreError::Corrupt("the count of agents does not fit".into()))? >= AGENTS_MAX {
                    return Err(StoreError::Full(format!("the registry holds {AGENTS_MAX} entries already")));
                }
                let position: i64 = self
                    .conn()
                    .query_row("SELECT COALESCE(MAX(position), -1) + 1 FROM agent", [], |row| row.get(0))?;
                let stored = pb::Agent {
                    built_in: false,
                    ..agent.clone()
                };
                self.write_agent(&stored, position, now_ms)?;
                Ok(stored)
            }
            Some(kept) => {
                let candidate = pb::Agent {
                    kind: kept.kind,
                    built_in: kept.built_in,
                    ..agent.clone()
                };
                check_entry(&candidate)?;
                if kept.built_in {
                    let same = pb::Agent {
                        name: kept.name.clone(),
                        ..candidate.clone()
                    };
                    if same != kept {
                        return Err(StoreError::Refused("a built-in entry may change only its name".into()));
                    }
                }
                let tx = self.conn().unchecked_transaction()?;
                if kept.command != candidate.command
                    || kept.env != candidate.env
                    || kept.flavor != candidate.flavor
                    || kept.model_provider != candidate.model_provider
                {
                    self.revoke_approve_all(&candidate.agent_id)?;
                }
                self.update_agent(&candidate)?;
                tx.commit()?;
                Ok(candidate)
            }
        }
    }

    /// `remove_agent` (section 2). `StoreError::NotFound` for an ID that the
    /// registry does not hold. `StoreError::Refused` for a built-in entry,
    /// and for an entry that a chat names (`chat.agent` of any row of `chat`): its text then says "used by <n> chats".
    pub fn remove_agent(&self, agent_id: &str) -> Result<()> {
        let stored = self
            .agent(agent_id)?
            .ok_or_else(|| StoreError::NotFound(format!("no agent {agent_id}")))?;
        if stored.built_in {
            return Err(StoreError::Refused(format!("the built-in entry {agent_id} cannot be removed")));
        }
        let used: i64 = self
            .conn()
            .query_row("SELECT COUNT(*) FROM chat WHERE agent = ?1", [agent_id], |row| row.get(0))?;
        if used > 0 {
            return Err(StoreError::Refused(format!("used by {used} chats")));
        }
        let tx = self.conn().unchecked_transaction()?;
        self.revoke_approve_all(agent_id)?;
        tx.execute("DELETE FROM agent WHERE agent_id = ?1", [agent_id])?;
        tx.commit()?;
        Ok(())
    }

    /// Writes one new row. `check_entry` ran; `kind` and the two JSON lists
    /// are written as they are held.
    fn write_agent(&self, agent: &pb::Agent, position: i64, now_ms: u64) -> Result<()> {
        let command = serde_json::to_string(&agent.command)
            .map_err(|error| StoreError::Corrupt(format!("a command could not be written: {error}")))?;
        let env = env_text(&agent.env)?;
        let (provider, models) = match &agent.model_provider {
            Some(provider) => (
                provider.provider.clone(),
                serde_json::to_string(&provider.models)
                    .map_err(|error| StoreError::Corrupt(format!("the models could not be written: {error}")))?,
            ),
            None => (String::new(), "[]".to_string()),
        };
        self.conn().execute(
            "INSERT INTO agent (agent_id, kind, flavor, name, command, env, provider, models, built_in, position, created_ms)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11)",
            rusqlite::params![
                agent.agent_id,
                kind_of(agent.kind).map(kind_text)?,
                agent.flavor,
                agent.name,
                command,
                env,
                provider,
                models,
                if agent.built_in { 1 } else { 0 },
                position,
                ms_to_i64(now_ms)?,
            ],
        )?;
        Ok(())
    }

    /// Replaces every field but `kind`, `built_in`, `position` and
    /// `created_ms` of an entry that is there.
    fn update_agent(&self, agent: &pb::Agent) -> Result<()> {
        let command = serde_json::to_string(&agent.command)
            .map_err(|error| StoreError::Corrupt(format!("a command could not be written: {error}")))?;
        let env = env_text(&agent.env)?;
        let (provider, models) = match &agent.model_provider {
            Some(provider) => (
                provider.provider.clone(),
                serde_json::to_string(&provider.models)
                    .map_err(|error| StoreError::Corrupt(format!("the models could not be written: {error}")))?,
            ),
            None => (String::new(), "[]".to_string()),
        };
        self.conn().execute(
            "UPDATE agent SET flavor = ?2, name = ?3, command = ?4, env = ?5, provider = ?6, models = ?7 WHERE agent_id = ?1",
            rusqlite::params![agent.agent_id, agent.flavor, agent.name, command, env, provider, models],
        )?;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn store() -> Store {
        Store::open_in_memory(1).expect("open")
    }

    fn entry(agent_id: &str) -> pb::Agent {
        pb::Agent {
            agent_id: agent_id.into(),
            kind: pb::AgentKind::Acp as i32,
            name: "Gemini".into(),
            command: vec!["gemini".into(), "--experimental-acp".into()],
            env: Vec::new(),
            flavor: String::new(),
            model_provider: None,
            built_in: false,
        }
    }

    fn variable(name: &str, value: &str) -> pb::AgentEnv {
        pb::AgentEnv {
            name: name.into(),
            value: value.into(),
        }
    }

    #[test]
    fn e56_a_row_of_an_unknown_kind_is_corrupt() {
        let store = store();
        store
            .conn()
            .execute(
                "INSERT INTO agent (agent_id, kind, name, command, position, created_ms)
                 VALUES ('x', 'gemini', 'Gemini', '[\"gemini\"]', 0, 1)",
                [],
            )
            .expect("a row by hand");
        assert!(matches!(store.agents(), Err(StoreError::Corrupt(_))));
        assert!(matches!(store.agent("x"), Err(StoreError::Corrupt(_))));
    }

    #[test]
    fn e56_a_row_whose_command_is_not_a_json_list_is_corrupt() {
        let store = store();
        store
            .conn()
            .execute(
                "INSERT INTO agent (agent_id, kind, name, command, position, created_ms)
                 VALUES ('x', 'acp', 'Gemini', '\"gemini\"', 0, 1)",
                [],
            )
            .expect("a row by hand");
        assert!(matches!(store.agents(), Err(StoreError::Corrupt(_))));
    }

    #[test]
    fn e56_a_broken_env_row_never_names_a_value() {
        let store = store();
        store
            .conn()
            .execute(
                "INSERT INTO agent (agent_id, kind, name, command, env, position, created_ms)
                 VALUES ('x', 'acp', 'Gemini', '[\"gemini\"]', '[[\"MODE\",\"SECRETVALUE\"', 0, 1)",
                [],
            )
            .expect("a row by hand");
        let error = store.agents().expect_err("a broken env is corrupt");
        let text = match error {
            StoreError::Corrupt(text) => text,
            other => panic!("not corrupt: {other:?}"),
        };
        assert!(!text.contains("SECRETVALUE"), "{text}");
        assert!(text.contains("x"), "{text}");
        assert!(text.contains("env"), "{text}");
    }

    #[test]
    fn e56_after_a_remove_in_the_middle_the_order_holds_and_a_new_entry_comes_last() {
        let store = store();
        store.add_built_in_agents(1).expect("the built-in entries");
        store.upsert_agent(&entry("gemini"), 2).expect("gemini");
        store.upsert_agent(&entry("other"), 3).expect("other");
        store.remove_agent("gemini").expect("remove the middle");
        store.upsert_agent(&entry("last"), 4).expect("a new entry");
        let ids: Vec<String> = store.agents().expect("read").into_iter().map(|agent| agent.agent_id).collect();
        assert_eq!(ids, ["claude", "codex", "opencode", "antigravity", "other", "last"]);
    }

    #[test]
    fn e56_an_env_name_at_the_limit_that_ends_with_key_is_refused() {
        let name = format!("{}KEY", "N".repeat(AGENT_ENV_NAME_MAX - 3));
        assert_eq!(name.chars().count(), AGENT_ENV_NAME_MAX);
        let mut agent = entry("x");
        agent.env = vec![variable(&name, "x")];
        assert!(matches!(check_entry(&agent), Err(StoreError::Invalid(_))));
    }
}
