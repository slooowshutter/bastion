//! Card E58. `open_agent_login` (CONTRACTS-5.md 3.5, 18.5): a terminal
//! with the environment of an agent and an account, and the login command
//! of the agent typed into it.
//!
//! **The lead reads the environment of the terminal and the typed line one
//! by one.** The typed line holds only the absolute path of the program
//! (quoted for the shell), the fixed words `login` or `auth login`, and
//! `env -u <name>` for the variables of the engine that a chat of that kind
//! drops (`CODEX_` ones for Codex, `OPENCODE_` ones for OpenCode): never
//! the name of the entry, its command, its `env` or the account.
//!
//! The lead joined the command to the engine (`engine.rs`: its result is
//! stored, as the result of `open_terminal`).

use std::path::Path;

use pitwall_core::EngineError;
use pitwall_protocol::not_built;
use pitwall_protocol::pb;

use crate::engine::Engine;

/// The line that the engine types into the login terminal (3.5), with no
/// line end, or `None` when it types nothing.
///
/// - `None` for the kind `CLAUDE`, a plain ACP agent (the kind `ACP` with
///   an empty flavor), and an entry of the kind `CODEX` with a model
///   provider (its login is the provider's; the app says what to do, 18.5).
/// - The words, joined by one space:
///   1. When at least one name is unset (below): `env`, then `-u` and the
///      name for each such name.
///   2. The program: `program` (the absolute path that
///      `agent_check::find_program` gives, 3.4), written as a shell word.
///      Never a bare name that the shell would look up in its own `PATH`.
///   3. For the kind `CODEX`: `login`. For the kind `ACP` with the flavor
///      `opencode` (with or without a model provider): `auth login`.
/// - The names that are unset: the variables of the engine that a chat of
///   that kind drops (3.5). Each name of `engine_env` (the variables of the
///   engine, `agent_check::engine_env`) that:
///   - for the kind `CODEX`: starts with `CODEX_` (5.1);
///   - for the flavor `opencode`: starts with `OPENCODE_` and is not
///     `OPENCODE_CONFIG` or `OPENCODE_CONFIG_DIR` (7.1: those two name the
///     owner's own config and stay). A `CODEX_` name stays here, and an
///     `OPENCODE_` name stays for the kind `CODEX`;
///
///   and that is not a name of `terminal_env` (the list that the terminal
///   gets as `OpenSpec.env`: a `CODEX_HOME` of account `b` is set there,
///   and must stay). Names compare with their case (`codex_foo` stays). In
///   the order of `engine_env`, each name once. So the terminal has the
///   variables of a chat of that account (3.5, 5.1, 7.1).
/// - A shell word: the text as it is when it is not empty and each of its
///   bytes is an ASCII letter, an ASCII digit or one of `_ - . / + , : @ %`;
///   else the text between `'` and `'`, with each `'` in it written as
///   `'\''`. So `/opt/my apps/it's/codex` is `'/opt/my apps/it'\''s/codex'`
///   and `CODEX_FOO` is `CODEX_FOO`.
///
/// Pure: no I/O.
pub fn login_line(agent: &pb::Agent, program: &Path, engine_env: &[(String, String)], terminal_env: &[(String, String)]) -> Option<String> {
    let _ = (agent, program, engine_env, terminal_env);
    not_built("E58")
}

/// The name of the login terminal: `<name of the agent> login`, for
/// example `Codex login` (3.5).
pub fn login_terminal_name(agent: &pb::Agent) -> String {
    let _ = agent;
    not_built("E58")
}

impl Engine {
    /// `open_agent_login { agent_id, account }` (section 2, 3.5).
    ///
    /// 1. The entry (`Store::agent`): `NOT_FOUND` when there is none.
    ///    `account` empty is `a`; an account that `check_agent` would refuse
    ///    is `NOT_FOUND` too (the same rule of 13.1, card E57).
    /// 2. A terminal of no workspace (`OpenSpec` with an empty
    ///    `workspace_id`), in the home folder of the host user
    ///    (`inner.options.home`), named `login_terminal_name`, whose `env`
    ///    is `agent_check::agent_env` of `agent_check::engine_env` for the
    ///    agent and account: the `env` of the entry and the config folder of
    ///    the account (`CODEX_HOME` or `CLAUDE_CONFIG_DIR`). `OpenSpec.env`
    ///    only adds to the variables of the engine (CONTRACTS-2.md 3.4): the
    ///    `env -u` of `login_line` takes the variables of the engine that a
    ///    chat of that kind drops out of the typed command.
    /// 3. The program: `agent_check::find_program` (the settings file read
    ///    again, the `PATH` of the engine), as `check_agent` finds it. When
    ///    it gives a path that is a regular file (after links) with an
    ///    execute bit, and `login_line` (with that path, `engine_env`, and
    ///    the `env` of step 2) gives a line: the line and `\n` are typed
    ///    into the terminal, as the step SETUP types its command
    ///    (`Session::input` with the epoch of the terminal). Else nothing is
    ///    typed: a terminal with no program is where the owner installs it
    ///    (18.6). An `agent_paths` entry to a file that is not there is a
    ///    program that is not found.
    /// 4. The result is the `TerminalInfo` of the terminal.
    ///
    /// No blocking call on the runtime: the settings file is read with
    /// `tokio::fs` or in `spawn_blocking`.
    pub(crate) async fn open_agent_login(&self, open: pb::OpenAgentLogin) -> Result<pb::TerminalInfo, EngineError> {
        let _ = open;
        not_built("E58")
    }
}
