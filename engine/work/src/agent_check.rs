//! Card E57. The program of an agent (CONTRACTS-5.md 3.4), its
//! environment for one account (5.1, 7.1, 13.1), and `check_agent` (3.5):
//! found, version, tested, login, and the status that is kept.
//!
//! **The lead reads the environment of each process one by one**
//! (`agent_env`): a variable of the engine that must not reach the agent,
//! the config folder of an account, and the `env` of the entry. Nothing that
//! `--version` or `login status` prints is logged or kept but the version:
//! `login status` can print the email of the owner (3.5).
//!
//! The lead joined `check_agent` to the engine (`engine.rs`: it runs
//! beside the other commands, and its result is not stored).

use std::ffi::OsStr;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use pitwall_core::EngineError;
use pitwall_protocol::not_built;
use pitwall_protocol::pb;
use serde_json::Value;

use crate::engine::Engine;

/// The program of an agent (3.4), in this order:
///
/// 1. the text of `agent_paths.<agent_id>` of `settings` (the parsed
///    `state/settings.json`), when it is a text that is not empty;
/// 2. for the `agent_id` `claude` only: the text of `claude_path` of
///    `settings`, when it is a text that is not empty;
/// 3. the first `<folder>/<command0>` of `path` (a `PATH` value, split with
///    `std::env::split_paths`) that is a regular file (after links) with an
///    execute bit.
///
/// `None` when none of the three gives a program (`settings` `None`: the
/// file is not there or not JSON; `path` `None`: no `PATH`). The paths of 1
/// and 2 are given as they are written: whether they run is `found` of
/// `agent_status`. `command0` is `command[0]` of the entry: a name with no
/// `/` (3.1); an empty `command0` finds nothing in the `PATH`.
pub fn find_program(agent_id: &str, command0: &str, settings: Option<&Value>, path: Option<&OsStr>) -> Option<PathBuf> {
    let _ = (agent_id, command0, settings, path);
    not_built("E57")
}

/// The version in what `<program> --version` printed (3.5): the first run
/// of ASCII digits and dots in the first line of `output` that starts with
/// a digit, cut at `EVENT_NAME_MAX_BYTES` bytes. Empty when the first line
/// has no digit. `codex-cli 0.153.4` gives `0.153.4`; `1.18.28` gives
/// `1.18.28`; `2.1.322 (Claude Code)` gives `2.1.322`.
pub fn version_of(output: &str) -> String {
    let _ = output;
    not_built("E57")
}

/// `tested` of 3.5: for the kind `CODEX`, `version` is
/// `CODEX_TESTED_VERSION`; for the kind `ACP` with the flavor `opencode`,
/// `version` is `OPENCODE_TESTED_VERSION`; false for every other entry
/// (the kind `CLAUDE`, a plain ACP agent) and for an empty version. The
/// versions are compared as texts, exactly.
pub fn is_tested(agent: &pb::Agent, version: &str) -> bool {
    let _ = (agent, version);
    not_built("E57")
}

/// The environment of a process of an agent for one account (5.1, 7.1,
/// 13.1), as the whole list: the caller clears the environment of the
/// child and gives it exactly this list. From `engine_env` (the variables
/// of the engine, in their order), in this order:
///
/// 1. For the kind `CODEX`: every variable whose name starts with `CODEX_`
///    is left out. For the kind `ACP`: every variable whose name starts with
///    `OPENCODE_` is left out, except `OPENCODE_CONFIG` and
///    `OPENCODE_CONFIG_DIR`. For the kind `CLAUDE`: `CLAUDE_CONFIG_DIR` is
///    left out.
/// 2. Then each variable of `agent.env`, in its order (one of the engine
///    with the same name is left out: the entry wins).
/// 3. Then the config folder of the account (13.1): for the kind `CODEX`
///    and an account other than `a`, `CODEX_HOME` = `<home>/.codex-<account>`;
///    for the kind `CLAUDE` and an account other than `a`,
///    `CLAUDE_CONFIG_DIR` = `<home>/.claude-<account>`. For the account `a`,
///    for an account `provider:<provider>` (13.1: as alias `a`) and for the
///    kind `ACP`: nothing.
///
/// `OPENCODE_CONFIG_CONTENT` and the variables of the workspace are not
/// set here: the lead's conversations add them (7.1, CONTRACTS-3.md 6.2).
pub fn agent_env(engine_env: &[(String, String)], agent: &pb::Agent, home: &Path, account: &str) -> Vec<(String, String)> {
    let _ = (engine_env, agent, home, account);
    not_built("E57")
}

/// The status of an agent for an account (3.5), with no store and no
/// cache. `program` is the program of `find_program`; `env` is the whole
/// environment of `agent_env`; `home` is the folder that both commands run
/// in (the home folder of the host user, never a workspace: 5.10 rule 3);
/// `wait` is the limit of each command (`AGENT_STATUS_WAIT`; a test gives a
/// small one).
///
/// - `agent_id` and `account` are those given.
/// - `found`: `program` is there, is a regular file (after links) and has
///   an execute bit.
/// - `version`: `version_of` of the standard output of `<program>
///   --version`, run with `env`, no input, in `home`, at most `wait`. Empty
///   when it is not found, does not end in `wait`, or prints no version.
///   Each command runs in a process group of its own; when it does not end
///   in `wait`, the whole group is killed (`SIGKILL` to the group), so a
///   child that it started (a `sleep` of a script) is gone too.
/// - `tested`: `is_tested`.
/// - `login`: for the kind `CODEX` with no model provider and `found`:
///   `<program> login status` the same way; status 0 is `LOGGED_IN`,
///   another status `LOGGED_OUT`, no end in `wait` or no start `UNKNOWN`.
///   Nothing that it printed is read. Every other case: `UNKNOWN`.
/// - `login_hint`: empty (the lead fills it from a handshake, 18.5).
///
/// It never fails: a command that cannot run gives the values above, and
/// the cause goes to the log with `tracing::warn!` (with no output of the
/// command and no value of `env`).
pub async fn agent_status(
    agent: &pb::Agent,
    account: &str,
    program: Option<&Path>,
    env: &[(String, String)],
    home: &Path,
    wait: Duration,
) -> pb::AgentStatus {
    let _ = (agent, account, program, env, home, wait);
    not_built("E57")
}

/// The statuses that the engine keeps, for each agent and account, for
/// `AGENT_STATUS_FRESH` (3.5). One for each engine (`Inner`). It is shared
/// by the tasks of the engine: its private fields hold their own lock
/// (`std::sync::Mutex`, never held across an `await`).
#[derive(Default)]
pub struct StatusCache {
    _private: (),
}

impl StatusCache {
    /// The status kept for this entry and account, when it was put less
    /// than `AGENT_STATUS_FRESH` before `now` (put at `t`: still there at
    /// `t + AGENT_STATUS_FRESH - 1 ms`, gone at `t + AGENT_STATUS_FRESH`),
    /// and with an entry equal to `agent` (every field): an entry that the
    /// owner changed since is checked again.
    pub fn get(&self, agent: &pb::Agent, account: &str, now: Instant) -> Option<pb::AgentStatus> {
        let _ = (agent, account, now);
        not_built("E57")
    }

    /// Keeps `status` for `agent` (the entry it was made for) and for
    /// `status.account`, put at `now`. It replaces the one kept for the same
    /// `agent_id` and account.
    pub fn put(&self, agent: &pb::Agent, status: pb::AgentStatus, now: Instant) {
        let _ = (agent, status, now);
        not_built("E57")
    }
}

/// The variables of this process, as `agent_env` takes them: each one
/// whose name and value are both UTF-8 (`std::env::vars_os`), in the order
/// of the environment. Another one is left out, never a panic.
pub fn engine_env() -> Vec<(String, String)> {
    not_built("E57")
}

impl Engine {
    /// `check_agent { agent_id, account }` (section 2, 3.5).
    ///
    /// 1. The entry of the registry (`Store::agent`): `NOT_FOUND` when there
    ///    is none.
    /// 2. `account` empty is `a`. The kind `ACP` takes only `a`; an entry
    ///    with a model provider takes `a` and `provider:<provider>`; the
    ///    kinds `CLAUDE` and `CODEX` take `a` and the name of every account
    ///    of an organization whose `agent` is the kind's name (`claude`,
    ///    `codex`). Another account: `NOT_FOUND` (13.1).
    /// 3. A status that `inner.agent_status` kept for them less than
    ///    `AGENT_STATUS_FRESH` ago is the answer.
    /// 4. Else `agent_status` with the program of `find_program` (the
    ///    settings file read again, the `PATH` of the engine), `agent_env`
    ///    of `engine_env` for the account, the home folder of the engine,
    ///    and `AGENT_STATUS_WAIT`; the status is kept, and is the answer.
    ///
    /// No blocking call on the runtime: the settings file is read with
    /// `tokio::fs` or in `spawn_blocking`. No model request is made.
    pub(crate) async fn check_agent(&self, check: pb::CheckAgent) -> Result<pb::AgentStatus, EngineError> {
        let _ = (check, &self.inner.agent_status);
        not_built("E57")
    }
}
