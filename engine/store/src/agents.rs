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

use pitwall_protocol::pb;

use crate::{Result, Store};

/// The three entries of 3.2, in this order: (`agent_id`, kind, flavor,
/// `command`, name). Each host has them, and none can be removed.
pub const BUILT_IN: [(&str, pb::AgentKind, &str, &[&str], &str); 3] = [
    ("claude", pb::AgentKind::Claude, "", &["claude"], "Claude Code"),
    ("codex", pb::AgentKind::Codex, "", &["codex"], "Codex"),
    ("opencode", pb::AgentKind::Acp, "opencode", &["opencode", "acp"], "OpenCode"),
];

/// The starts of the names of variables that the engine sets itself or
/// that move the config of an agent (3.1): a name that starts with one of
/// them is refused. `CODEX_` holds `CODEX_HOME`, `CLAUDE_CONFIG` holds
/// `CLAUDE_CONFIG_DIR`, `OPENCODE_CONFIG` holds `OPENCODE_CONFIG_CONTENT`
/// and `OPENCODE_CONFIG` itself (which would load a workspace file that
/// 5.10 never checks), `XDG_` holds `XDG_CONFIG_HOME` and `XDG_DATA_HOME`
/// (the config and the data folders of OpenCode).
pub const ENGINE_VARIABLE_PREFIXES: [&str; 5] = ["CODEX_", "CLAUDE_CONFIG", "OPENCODE_CONFIG", "PITWALL_", "XDG_"];

/// The whole names of variables that are refused for the same reason
/// (3.1): `HOME` moves every config folder of an agent.
pub const ENGINE_VARIABLE_NAMES: [&str; 1] = ["HOME"];

/// The three built-in entries of `BUILT_IN` as `Agent` messages, in their
/// order: no `env`, no model provider, `built_in` true.
pub fn built_in_agents() -> Vec<pb::Agent> {
    pitwall_protocol::not_built("E56")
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
///    `OPENCODE_CONFIG`, `PITWALL_`, `XDG_`; so `OPENCODE_CONFIG` itself,
///    `XDG_DATA_HOME` and `PITWALL_` alone too), or that is one of
///    `ENGINE_VARIABLE_NAMES` (`HOME`), is refused (3.1, the names that the
///    engine sets itself or that move an agent's config). These are
///    compared with their case as written here: `codex_home` and
///    `xdg_data_home` are names that no program reads, and are allowed. A value has at most
///    `AGENT_ENV_VALUE_MAX_BYTES` bytes and does not start with `/` or
///    `~`. Two variables with the same name are refused (3.1).
/// 6. `flavor`: empty, or `opencode` with the kind `ACP`.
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
    let _ = agent;
    pitwall_protocol::not_built("E56")
}

impl Store {
    /// Every entry of the registry, in the order of `position`. The stored
    /// JSON lists give `command`, `env` (a list of `[name, value]`) and
    /// `models`; `provider` empty gives no `model_provider`. A row whose
    /// `kind` is not `claude`, `codex` or `acp`, or whose JSON does not
    /// read, is `StoreError::Corrupt`.
    pub fn agents(&self) -> Result<Vec<pb::Agent>> {
        pitwall_protocol::not_built("E56")
    }

    /// One entry, or `None` when the registry has no entry with that ID.
    pub fn agent(&self, agent_id: &str) -> Result<Option<pb::Agent>> {
        let _ = agent_id;
        pitwall_protocol::not_built("E56")
    }

    /// Makes each entry of `BUILT_IN` that the table does not hold, with
    /// `built_in` 1, `created_ms` = `now_ms` and the next `position`. An
    /// entry that is there is not changed (the owner may have renamed it).
    /// The engine calls it at each start (3.2). Safe to repeat.
    pub fn add_built_in_agents(&self, now_ms: u64) -> Result<()> {
        let _ = now_ms;
        pitwall_protocol::not_built("E56")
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
        let _ = (agent, now_ms);
        pitwall_protocol::not_built("E56")
    }

    /// `remove_agent` (section 2). `StoreError::NotFound` for an ID that the
    /// registry does not hold. `StoreError::Refused` for a built-in entry,
    /// and for an entry that a chat names (`chat.agent` of any row of `chat`): its text then says "used by <n> chats".
    pub fn remove_agent(&self, agent_id: &str) -> Result<()> {
        let _ = agent_id;
        pitwall_protocol::not_built("E56")
    }
}
