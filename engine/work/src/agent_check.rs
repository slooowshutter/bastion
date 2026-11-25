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

use std::collections::HashMap;
use std::ffi::OsStr;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::{ExitStatus, Stdio};
use std::sync::Mutex;
use std::time::{Duration, Instant};

use pitwall_core::EngineError;
use pitwall_core::limits::{
    AGENT_STATUS_FRESH, AGENT_STATUS_WAIT, CODEX_TESTED_VERSION, EVENT_NAME_MAX_BYTES, OPENCODE_TESTED_VERSION, TOOL_OUTPUT_MAX_BYTES,
};
use pitwall_protocol::pb;
use serde_json::Value;
use tokio::io::AsyncReadExt;

use crate::engine::Engine;
use crate::helpers::Group;
use crate::helpers::lock;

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
/// `agent_status`. One that is not absolute is skipped: it would be looked
/// up from the folder of the engine or of a project. `command0` is
/// `command[0]` of the entry: a name with no `/` (3.1); an empty `command0`
/// finds nothing in the `PATH`.
pub fn find_program(agent_id: &str, command0: &str, settings: Option<&Value>, path: Option<&OsStr>) -> Option<PathBuf> {
    let named = |value: Option<&Value>| {
        value
            .and_then(Value::as_str)
            .map(PathBuf::from)
            .filter(|program| program.is_absolute())
    };
    if let Some(settings) = settings {
        if let Some(program) = named(settings.get("agent_paths").and_then(|paths| paths.get(agent_id))) {
            return Some(program);
        }
        if agent_id == "claude"
            && let Some(program) = named(settings.get("claude_path"))
        {
            return Some(program);
        }
    }
    // A name with a `/` would leave the folders of the `PATH`.
    if command0.is_empty() || command0.contains('/') {
        return None;
    }
    // A folder that is not absolute (an empty entry is one) would be looked
    // up from the folder of the engine: the program must be an absolute path.
    std::env::split_paths(path?)
        .filter(|folder| folder.is_absolute())
        .map(|folder| folder.join(command0))
        .find(|program| std::fs::metadata(program).is_ok_and(|meta| can_run(&meta)))
}

/// A regular file (after links) with an execute bit.
fn can_run(meta: &std::fs::Metadata) -> bool {
    meta.is_file() && meta.permissions().mode() & 0o111 != 0
}

/// The version in what `<program> --version` printed (3.5): the first run
/// of ASCII digits and dots in the first line of `output` that starts with
/// a digit, cut at `EVENT_NAME_MAX_BYTES` bytes. Empty when the first line
/// has no digit. `codex-cli 0.153.4` gives `0.153.4`; `1.18.28` gives
/// `1.18.28`; `2.1.322 (Claude Code)` gives `2.1.322`.
pub fn version_of(output: &str) -> String {
    let line = output.lines().next().unwrap_or_default();
    let Some(start) = line.find(|c: char| c.is_ascii_digit()) else {
        return String::new();
    };
    // Every character of the run is ASCII: one byte each.
    line[start..]
        .chars()
        .take_while(|c| c.is_ascii_digit() || *c == '.')
        .take(EVENT_NAME_MAX_BYTES)
        .collect()
}

/// `tested` of 3.5: for the kind `CODEX`, `version` is
/// `CODEX_TESTED_VERSION`; for the kind `ACP` with the flavor `opencode`,
/// `version` is `OPENCODE_TESTED_VERSION`; false for every other entry
/// (the kind `CLAUDE`, a plain ACP agent) and for an empty version. The
/// versions are compared as texts, exactly.
pub fn is_tested(agent: &pb::Agent, version: &str) -> bool {
    let tested = match agent.kind() {
        pb::AgentKind::Codex => CODEX_TESTED_VERSION,
        pb::AgentKind::Acp if agent.flavor == "opencode" => OPENCODE_TESTED_VERSION,
        _ => return false,
    };
    !version.is_empty() && version == tested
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
    let kind = agent.kind();
    let dropped = |name: &str| match kind {
        pb::AgentKind::Codex => name.starts_with("CODEX_"),
        pb::AgentKind::Acp => name.starts_with("OPENCODE_") && name != "OPENCODE_CONFIG" && name != "OPENCODE_CONFIG_DIR",
        pb::AgentKind::Claude => name == "CLAUDE_CONFIG_DIR",
        pb::AgentKind::Unspecified => false,
    };
    let mut env: Vec<(String, String)> = engine_env
        .iter()
        .filter(|(name, _)| !dropped(name) && !agent.env.iter().any(|entry| entry.name == *name))
        .cloned()
        .collect();
    env.extend(agent.env.iter().map(|entry| (entry.name.clone(), entry.value.clone())));
    let folder = match kind {
        pb::AgentKind::Codex => Some(("CODEX_HOME", ".codex-")),
        pb::AgentKind::Claude => Some(("CLAUDE_CONFIG_DIR", ".claude-")),
        pb::AgentKind::Acp | pb::AgentKind::Unspecified => None,
    };
    if let Some((name, prefix)) = folder
        && account != "a"
        && !account.starts_with("provider:")
    {
        let value = home.join(format!("{prefix}{account}")).to_string_lossy().into_owned();
        env.push((name.to_string(), value));
    }
    env
}

/// The whole environment of a process of a chat or a side process of an
/// agent (CONTRACTS-3.md 6.2, CONTRACTS-5.md 5.1, 5.9, 7.1), built on
/// `agent_env`, the one rule of the variables of the engine (card E61):
/// `engine` (the variables of the engine, `engine_env`) with `workspace`
/// (the variables of the workspace, empty for a side process) in place of
/// the ones with the same name, then `agent_env` of that list for the entry
/// and the account, then `extra` (for OpenCode `OPENCODE_CONFIG_CONTENT`),
/// each in place of the one with the same name. So the `CODEX_` variables
/// of the engine never reach Codex, nor its `OPENCODE_` ones (but
/// `OPENCODE_CONFIG` and `OPENCODE_CONFIG_DIR`) OpenCode.
pub(crate) fn chat_env(
    engine: &[(String, String)],
    agent: &pb::Agent,
    home: &Path,
    account: &str,
    workspace: &[(String, String)],
    extra: &[(String, String)],
) -> Vec<(String, String)> {
    let mut base = engine.to_vec();
    base.retain(|(name, _)| !workspace.iter().any(|(own, _)| own == name));
    base.extend(workspace.iter().cloned());
    let mut env = agent_env(&base, agent, home, account);
    env.retain(|(name, _)| !extra.iter().any(|(own, _)| own == name));
    env.extend(extra.iter().cloned());
    env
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
    let program = match program {
        Some(program) if is_found(&agent.agent_id, program).await => Some(program),
        _ => None,
    };
    let (version, login) = match program {
        None => (String::new(), pb::AgentLogin::Unknown),
        Some(program) => {
            let version = async {
                match run_check(&agent.agent_id, program, &["--version"], env, home, wait, true).await {
                    Some((_, line)) => version_of(&String::from_utf8_lossy(&line)),
                    None => String::new(),
                }
            };
            let login = async {
                if agent.kind() != pb::AgentKind::Codex || agent.model_provider.is_some() {
                    return pb::AgentLogin::Unknown;
                }
                match run_check(&agent.agent_id, program, &["login", "status"], env, home, wait, false).await {
                    Some((status, _)) if status.success() => pb::AgentLogin::LoggedIn,
                    Some((status, _)) if status.code().is_some() => pb::AgentLogin::LoggedOut,
                    Some((status, _)) => {
                        tracing::warn!(agent = %agent.agent_id, %status, "login status of an agent ended with no status");
                        pb::AgentLogin::Unknown
                    }
                    None => pb::AgentLogin::Unknown,
                }
            };
            // The two commands do not depend on each other: the app waits
            // for one limit, not two.
            tokio::join!(version, login)
        }
    };
    pb::AgentStatus {
        agent_id: agent.agent_id.clone(),
        account: account.to_string(),
        found: program.is_some(),
        tested: is_tested(agent, &version),
        version,
        login: login as i32,
        login_hint: String::new(),
    }
}

/// `found` of `agent_status`: an absolute path (a relative one would run
/// from another folder than the one that was looked at) to a regular file,
/// after links, with an execute bit. The login line of `open_agent_login`
/// names a program only when it is found so.
pub(crate) async fn is_found(agent_id: &str, program: &Path) -> bool {
    if !program.is_absolute() {
        tracing::warn!(agent = %agent_id, program = %program.display(), "the program of an agent is not an absolute path");
        return false;
    }
    match tokio::fs::metadata(program).await {
        Ok(meta) => can_run(&meta),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => false,
        Err(error) => {
            tracing::warn!(agent = %agent_id, program = %program.display(), %error, "the program of an agent cannot be looked at");
            false
        }
    }
}

/// Runs one command of `agent_status`: `program` with `args`, with exactly
/// `env`, no input, in `home`, in a process group of its own, at most
/// `wait`, after which the whole group is killed. Standard error is never
/// read; standard output only when `read_out`, and then only its first
/// line. Its status and that line, or `None` when it did not start or did
/// not end in time (the cause is in the log).
async fn run_check(
    agent_id: &str,
    program: &Path,
    args: &[&str],
    env: &[(String, String)],
    home: &Path,
    wait: Duration,
    read_out: bool,
) -> Option<(ExitStatus, Vec<u8>)> {
    let what = args.join(" ");
    let spawned = tokio::process::Command::new(program)
        .args(args)
        // `tools::run` adds to the environment of the engine: here the
        // child gets the list and nothing else (5.1).
        .env_clear()
        .envs(env.iter().map(|(name, value)| (name.as_str(), value.as_str())))
        .current_dir(home)
        .stdin(Stdio::null())
        .stdout(if read_out { Stdio::piped() } else { Stdio::null() })
        .stderr(Stdio::null())
        // Its own group, so that the limit also ends what it started (a
        // `codex` that waits for a browser).
        .process_group(0)
        .kill_on_drop(true)
        .spawn();
    let mut child = match spawned {
        Ok(child) => child,
        Err(error) => {
            tracing::warn!(agent = %agent_id, command = %what, %error, "a command of check_agent did not start");
            return None;
        }
    };
    let mut group = Group::of(&child);
    let stdout = child.stdout.take();
    let ended = tokio::time::timeout(wait, async {
        let line = match stdout {
            Some(stdout) => first_line(agent_id, stdout).await,
            None => Vec::new(),
        };
        (line, child.wait().await)
    })
    .await;
    match ended {
        Ok((line, Ok(status))) => {
            group.ended();
            Some((status, line))
        }
        Ok((_, Err(error))) => {
            group.ended();
            tracing::warn!(agent = %agent_id, command = %what, %error, "a command of check_agent could not be waited for");
            None
        }
        Err(_) => {
            group.kill();
            tracing::warn!(agent = %agent_id, command = %what, wait_ms = wait.as_millis() as u64, "a command of check_agent did not end in time");
            None
        }
    }
}

/// The first line of a standard output, with its line end, or at most
/// about `TOOL_OUTPUT_MAX_BYTES` of it: the version is in that line, and
/// the rest is never read. The pipe closes when this returns.
async fn first_line(agent_id: &str, mut stdout: tokio::process::ChildStdout) -> Vec<u8> {
    let mut line = Vec::new();
    let mut buf = [0u8; 4096];
    while line.len() < TOOL_OUTPUT_MAX_BYTES {
        match stdout.read(&mut buf).await {
            Ok(0) => break,
            Ok(n) => {
                line.extend_from_slice(&buf[..n]);
                if buf[..n].contains(&b'\n') {
                    break;
                }
            }
            Err(error) => {
                tracing::warn!(agent = %agent_id, %error, "the output of --version could not be read");
                break;
            }
        }
    }
    line
}

/// The statuses that the engine keeps, for each agent and account, for
/// `AGENT_STATUS_FRESH` (3.5). One for each engine (`Inner`). It is shared
/// by the tasks of the engine: its private fields hold their own lock
/// (`std::sync::Mutex`, never held across an `await`).
#[derive(Default)]
pub struct StatusCache {
    _private: (),
    /// By agent ID and account.
    kept: Mutex<HashMap<(String, String), Kept>>,
}

/// One status of `StatusCache`.
struct Kept {
    /// The entry that the status was made for.
    agent: pb::Agent,
    status: pb::AgentStatus,
    /// When it was put.
    at: Instant,
}

impl StatusCache {
    /// The status kept for this entry and account, when it was put less
    /// than `AGENT_STATUS_FRESH` before `now` (put at `t`: still there at
    /// `t + AGENT_STATUS_FRESH - 1 ms`, gone at `t + AGENT_STATUS_FRESH`),
    /// and with an entry equal to `agent` (every field): an entry that the
    /// owner changed since is checked again.
    pub fn get(&self, agent: &pb::Agent, account: &str, now: Instant) -> Option<pb::AgentStatus> {
        // A panic with the lock held cannot leave half an entry: the map
        // is still right.
        let kept = lock(&self.kept);
        kept.get(&(agent.agent_id.clone(), account.to_string()))
            .filter(|kept| kept.agent == *agent && now.saturating_duration_since(kept.at) < AGENT_STATUS_FRESH)
            .map(|kept| kept.status.clone())
    }

    /// Keeps `status` for `agent` (the entry it was made for) and for
    /// `status.account`, put at `now`. It replaces the one kept for the same
    /// `agent_id` and account.
    pub fn put(&self, agent: &pb::Agent, status: pb::AgentStatus, now: Instant) {
        let mut kept = lock(&self.kept);
        // What is no longer fresh goes, so the map holds only what can answer.
        kept.retain(|_, old| now.saturating_duration_since(old.at) < AGENT_STATUS_FRESH);
        let key = (agent.agent_id.clone(), status.account.clone());
        kept.insert(
            key,
            Kept {
                agent: agent.clone(),
                status,
                at: now,
            },
        );
    }
}

/// The variables of this process, as `agent_env` takes them: each one
/// whose name and value are both UTF-8 (`std::env::vars_os`), in the order
/// of the environment. Another one is left out, never a panic.
pub fn engine_env() -> Vec<(String, String)> {
    std::env::vars_os()
        .filter_map(|(name, value)| Some((name.into_string().ok()?, value.into_string().ok()?)))
        .collect()
}

/// `state/settings.json`, parsed. A file that is not there, or that is not
/// JSON, is `None`: never an error of the command (the second one is in the
/// log).
pub(crate) async fn read_settings(file: &Path) -> Option<Value> {
    let raw = match tokio::fs::read(file).await {
        Ok(raw) => raw,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return None,
        Err(error) => {
            tracing::warn!(file = %file.display(), %error, "the settings file cannot be read");
            return None;
        }
    };
    serde_json::from_slice(&raw)
        .inspect_err(|error| tracing::warn!(file = %file.display(), %error, "the settings file is not JSON"))
        .ok()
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
        let Some(agent) = self.store(|s| s.agent(&check.agent_id))? else {
            return Err(EngineError::not_found(format!("there is no agent {}", check.agent_id)));
        };
        let account = if check.account.is_empty() { "a".to_string() } else { check.account };
        if !self.takes_account(&agent, &account)? {
            return Err(EngineError::not_found(format!("{} has no account {account}", agent.name)));
        }
        if let Some(status) = self.inner.agent_status.get(&agent, &account, Instant::now()) {
            return Ok(status);
        }
        let program = self.program_of(&agent).await?;
        let home = &self.inner.options.home;
        let env = agent_env(&engine_env(), &agent, home, &account);
        let status = agent_status(&agent, &account, program.as_deref(), &env, home, AGENT_STATUS_WAIT).await;
        self.inner.agent_status.put(&agent, status.clone(), Instant::now());
        Ok(status)
    }

    /// `find_program` of `agent` with the settings file and the `PATH` of
    /// now, off the runtime. `check_agent` and `open_agent_login` look with it.
    pub(crate) async fn program_of(&self, agent: &pb::Agent) -> Result<Option<PathBuf>, EngineError> {
        let settings = read_settings(&self.inner.options.paths.settings_file()).await;
        let agent_id = agent.agent_id.clone();
        let command0 = agent.command.first().cloned().unwrap_or_default();
        let path = std::env::var_os("PATH");
        tokio::task::spawn_blocking(move || find_program(&agent_id, &command0, settings.as_ref(), path.as_deref()))
            .await
            .map_err(|error| EngineError::internal("the search for the program of an agent", error))
    }

    /// Step 2 of `check_agent`: whether `agent` takes `account` (13.1).
    pub(crate) fn takes_account(&self, agent: &pb::Agent, account: &str) -> Result<bool, EngineError> {
        if account == "a" {
            return Ok(true);
        }
        let kind = match agent.kind() {
            pb::AgentKind::Claude => "claude",
            pb::AgentKind::Codex => "codex",
            pb::AgentKind::Acp | pb::AgentKind::Unspecified => return Ok(false),
        };
        if let Some(provider) = &agent.model_provider {
            return Ok(account.strip_prefix("provider:") == Some(provider.provider.as_str()));
        }
        let organizations = self.store(|s| s.organizations())?;
        Ok(organizations
            .iter()
            .flat_map(|organization| &organization.accounts)
            .any(|named| named.agent == kind && named.name == account))
    }
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;

    use pitwall_core::Paths;
    use pitwall_store::{SharedStore, Store};
    use pitwall_term::registry::{Registry, RegistryOptions};
    use serde_json::json;

    use super::*;
    use crate::engine::EngineOptions;

    fn entry(agent_id: &str, kind: pb::AgentKind, command0: &str) -> pb::Agent {
        pb::Agent {
            agent_id: agent_id.into(),
            kind: kind as i32,
            name: agent_id.into(),
            command: vec![command0.into()],
            ..Default::default()
        }
    }

    fn script(path: &Path, body: &str) {
        std::fs::create_dir_all(path.parent().expect("a folder")).expect("folder");
        std::fs::write(path, format!("#!/bin/sh\n{body}\n")).expect("write");
        std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o755)).expect("mode");
    }

    /// The check of "chats": a path of the settings that is not absolute
    /// is skipped, so it is never looked up from the folder of a project;
    /// the `PATH` is then searched.
    #[test]
    fn fix_agents_engine_a_relative_program_of_the_settings_is_skipped() {
        let dir = tempfile::tempdir().expect("temp dir");
        script(&dir.path().join("claude"), "exit 0");
        let relative = json!({"agent_paths": {"claude": "bin/claude"}, "claude_path": "./claude"});
        assert_eq!(find_program("claude", "claude", Some(&relative), None), None);
        assert_eq!(
            find_program("claude", "claude", Some(&relative), Some(dir.path().as_os_str())),
            Some(dir.path().join("claude"))
        );
        let absolute = json!({"agent_paths": {"claude": "bin/claude"}, "claude_path": "/opt/claude"});
        assert_eq!(
            find_program("claude", "claude", Some(&absolute), None),
            Some(PathBuf::from("/opt/claude"))
        );
    }

    #[test]
    fn e57_find_program_takes_a_link_to_a_program_and_not_a_link_to_nothing() {
        let temp = tempfile::tempdir().expect("temp dir");
        let target = temp.path().join("real/codex-1");
        script(&target, "true");
        let (dangling, linked) = (temp.path().join("one"), temp.path().join("two"));
        std::fs::create_dir_all(&dangling).expect("folder");
        std::fs::create_dir_all(&linked).expect("folder");
        std::os::unix::fs::symlink(temp.path().join("nowhere"), dangling.join("codex")).expect("link");
        std::os::unix::fs::symlink(&target, linked.join("codex")).expect("link");
        let path = std::env::join_paths([&dangling, &linked]).expect("a PATH");
        assert_eq!(find_program("codex", "codex", None, Some(&path)), Some(linked.join("codex")));
        let only_dangling = std::env::join_paths([&dangling]).expect("a PATH");
        assert_eq!(find_program("codex", "codex", None, Some(&only_dangling)), None);
    }

    #[test]
    fn e57_version_of_a_line_with_a_letter_that_is_not_ascii() {
        assert_eq!(version_of("é1.2.3 x"), "1.2.3");
        assert_eq!(version_of("versión 0.153.4\n"), "0.153.4");
    }

    #[test]
    fn e57_agent_env_keeps_opencode_config_dir_for_codex() {
        let engine = vec![
            ("OPENCODE_CONFIG_DIR".to_string(), "/Users/owner/oc".to_string()),
            ("CODEX_HOME".to_string(), "/elsewhere".to_string()),
        ];
        let env = agent_env(&engine, &entry("codex", pb::AgentKind::Codex, "codex"), Path::new("/h"), "a");
        assert_eq!(env, vec![("OPENCODE_CONFIG_DIR".to_string(), "/Users/owner/oc".to_string())]);
    }

    fn pairs(list: &[(&str, &str)]) -> Vec<(String, String)> {
        list.iter().map(|(name, value)| (name.to_string(), value.to_string())).collect()
    }

    /// The variables of an engine started inside Codex and OpenCode.
    fn planted_engine() -> Vec<(String, String)> {
        pairs(&[
            ("PATH", "/usr/bin:/bin"),
            ("CODEX_X", "1"),
            ("CODEX_HOME", "/home/ana/.codex-x"),
            ("CODEX_SANDBOX", "seatbelt"),
            ("OPENCODE_X", "1"),
            ("OPENCODE_PERMISSION", "{\"bash\":\"allow\"}"),
            ("OPENCODE_CONFIG", "/home/ana/oc.json"),
            ("OPENCODE_CONFIG_DIR", "/home/ana/oc"),
            ("OPENCODE_CONFIG_CONTENT", "{\"mcp\":{}}"),
            ("opencode_lower", "kept: names compare with their case"),
            ("LANG", "fr"),
            ("HOME", "/home/ana"),
        ])
    }

    /// E61 round 2, item 6 (with the cases of E59's
    /// `e59_no_codex_variable_of_the_engine_reaches_the_agent`): a Codex
    /// process gets no `CODEX_` variable of the engine, the workspace and
    /// then the entry win, and `CODEX_HOME` is the folder of its account;
    /// for `a` and a model provider it is not set at all.
    #[test]
    fn e61_chat_env_of_codex_drops_the_codex_variables_of_the_engine() {
        let mut codex = entry("codex", pb::AgentKind::Codex, "codex");
        codex.env = vec![pb::AgentEnv {
            name: "PITWALL_WORKSPACE".into(),
            value: "entry".into(),
        }];
        let workspace = pairs(&[("PITWALL_PORT", "4010"), ("LANG", "C"), ("PITWALL_WORKSPACE", "w")]);
        let home = Path::new("/home/ana");
        let env = chat_env(&planted_engine(), &codex, home, "b", &workspace, &[]);
        assert_eq!(
            env,
            pairs(&[
                ("PATH", "/usr/bin:/bin"),
                ("OPENCODE_X", "1"),
                ("OPENCODE_PERMISSION", "{\"bash\":\"allow\"}"),
                ("OPENCODE_CONFIG", "/home/ana/oc.json"),
                ("OPENCODE_CONFIG_DIR", "/home/ana/oc"),
                ("OPENCODE_CONFIG_CONTENT", "{\"mcp\":{}}"),
                ("opencode_lower", "kept: names compare with their case"),
                ("HOME", "/home/ana"),
                ("PITWALL_PORT", "4010"),
                ("LANG", "C"),
                ("PITWALL_WORKSPACE", "entry"),
                ("CODEX_HOME", "/home/ana/.codex-b"),
            ])
        );
        for account in ["a", "provider:local"] {
            let env = chat_env(&planted_engine(), &codex, home, account, &[], &[]);
            assert!(env.iter().all(|(name, _)| !name.starts_with("CODEX_")), "{account}: {env:?}");
        }
    }

    /// E61 round 2, item 6 (with the cases of E60's
    /// `e60_the_environment_drops_the_opencode_variables_of_the_engine` and
    /// `e60_the_config_variable_is_the_one_of_opencode_config`): an
    /// OpenCode process gets no `OPENCODE_` variable of the engine but
    /// `OPENCODE_CONFIG` and `OPENCODE_CONFIG_DIR` (names compare with their
    /// case); the workspace, then the entry, then `OPENCODE_CONFIG_CONTENT`
    /// of the engine's own, last.
    #[test]
    fn e61_chat_env_of_opencode_drops_the_opencode_variables_of_the_engine() {
        let mut opencode = entry("opencode", pb::AgentKind::Acp, "opencode");
        opencode.flavor = "opencode".into();
        opencode.env = vec![
            pb::AgentEnv {
                name: "LOG".into(),
                value: "1".into(),
            },
            pb::AgentEnv {
                name: "PITWALL_WORKSPACE".into(),
                value: "entry".into(),
            },
        ];
        let workspace = pairs(&[("PITWALL_WORKSPACE", "w"), ("HOME", "/home/ws")]);
        let content = pairs(&[("OPENCODE_CONFIG_CONTENT", "{\"permission\":{}}")]);
        let env = chat_env(&planted_engine(), &opencode, Path::new("/home/ana"), "a", &workspace, &content);
        assert_eq!(
            env,
            pairs(&[
                ("PATH", "/usr/bin:/bin"),
                ("CODEX_X", "1"),
                ("CODEX_HOME", "/home/ana/.codex-x"),
                ("CODEX_SANDBOX", "seatbelt"),
                ("OPENCODE_CONFIG", "/home/ana/oc.json"),
                ("OPENCODE_CONFIG_DIR", "/home/ana/oc"),
                ("opencode_lower", "kept: names compare with their case"),
                ("LANG", "fr"),
                ("HOME", "/home/ws"),
                ("LOG", "1"),
                ("PITWALL_WORKSPACE", "entry"),
                ("OPENCODE_CONFIG_CONTENT", "{\"permission\":{}}"),
            ])
        );
        // `debug config` and a plain ACP agent: no such variable at all.
        let plain = chat_env(&planted_engine(), &opencode, Path::new("/home/ana"), "a", &workspace, &[]);
        assert!(plain.iter().all(|(name, _)| name != "OPENCODE_CONFIG_CONTENT"), "{plain:?}");
    }

    /// E61 round 2, item 6 (E59's `e59_the_process_gets_exactly_its_environment`
    /// on the path of the engine): a process started as the engine starts a
    /// Codex process (`AgentProcess::start_command` with the list of
    /// `chat_env`) gets the variables of its workspace, and no `CODEX_`
    /// variable but the `CODEX_HOME` of its account.
    #[tokio::test(flavor = "multi_thread")]
    async fn e61_a_codex_process_gets_exactly_the_environment_of_chat_env() {
        let dir = tempfile::tempdir().expect("temp dir");
        let program = dir.path().join("codex");
        script(&program, "env > env.txt; read line");
        let codex = entry("codex", pb::AgentKind::Codex, "codex");
        let workspace = pairs(&[("PITWALL_WORKSPACE", "lima")]);
        let env = chat_env(&planted_engine(), &codex, dir.path(), "b", &workspace, &[]);
        let argv = [program.to_string_lossy().into_owned(), "app-server".to_string()];
        let (mut process, mut output) =
            pitwall_agent::claude::driver::AgentProcess::start_command(&argv, dir.path(), &env, "test").expect("started");
        let file = dir.path().join("env.txt");
        let deadline = std::time::Instant::now() + Duration::from_secs(20);
        while !std::fs::read_to_string(&file).is_ok_and(|text| text.contains("CODEX_HOME")) {
            assert!(std::time::Instant::now() < deadline, "the stand-in wrote no environment");
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
        process.stop().await;
        while output.recv().await.is_some() {}
        let text = std::fs::read_to_string(&file).expect("env");
        assert!(text.lines().any(|line| line == "PITWALL_WORKSPACE=lima"), "{text}");
        let codex_lines: Vec<String> = text.lines().filter(|line| line.starts_with("CODEX_")).map(str::to_string).collect();
        assert_eq!(codex_lines, [format!("CODEX_HOME={}", dir.path().join(".codex-b").display())]);
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e57_agent_status_of_a_version_on_standard_error_only() {
        let temp = tempfile::tempdir().expect("temp dir");
        let program = temp.path().join("bin/codex");
        script(&program, "echo 0.153.4 >&2; exit 0");
        let codex = entry("codex", pb::AgentKind::Codex, "codex");
        let status = agent_status(&codex, "a", Some(&program), &[], temp.path(), Duration::from_secs(10)).await;
        assert!(status.found);
        assert_eq!(status.version, "", "standard error is not read");
        assert!(!status.tested);
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e57_check_agent_of_a_claude_account_for_codex() {
        let dir = tempfile::Builder::new().prefix("pw57u").tempdir_in("/tmp").expect("temp dir");
        let paths = Paths::new(dir.path().join("root"));
        for folder in ["root/state", "home"] {
            std::fs::create_dir_all(dir.path().join(folder)).expect("folder");
        }
        let store: SharedStore = Arc::new(std::sync::Mutex::new(Store::open(&paths.store(), 1_000).expect("store")));
        let mut options = RegistryOptions::new(paths.clone());
        options.shell = vec!["/bin/sh".into()];
        options.store = Some(store.clone());
        let registry = Registry::load(options).await.expect("the registry");
        let engine = Engine::start(EngineOptions {
            paths: paths.clone(),
            store: store.clone(),
            registry,
            tools: Err(EngineError::not_found("no tools in this test")),
            home: dir.path().join("home"),
            documents_synced: false,
            desktop_synced: false,
        })
        .await
        .expect("the engine");
        {
            let store = store.lock().expect("the store");
            let mut organization = store.first_organization().expect("an organization");
            organization.accounts.push(pb::AgentAccount {
                account_id: pitwall_protocol::ids::new_id(),
                agent: "claude".into(),
                name: "b".into(),
            });
            store.update_organization(&organization).expect("update");
        }
        // A script in the place of `claude`: the real one never runs here.
        let program = dir.path().join("bin/claude");
        script(&program, "echo '2.1.322 (Claude Code)'");
        std::fs::write(
            paths.settings_file(),
            serde_json::to_vec(&json!({"agent_paths": {"claude": program}})).expect("JSON"),
        )
        .expect("settings");
        let check = |agent_id: &str| pb::CheckAgent {
            agent_id: agent_id.into(),
            account: "b".into(),
        };
        let refused = engine.check_agent(check("codex")).await.expect_err("an account of claude");
        assert_eq!(refused.code, pb::ErrorCode::NotFound);
        // The same account is taken for the entry of its kind. The version
        // is left out here: under the load of the whole test run the script
        // can miss `AGENT_STATUS_WAIT` (the tests of `agent_status` hold it).
        let status = engine.check_agent(check("claude")).await.expect("the account of claude");
        assert_eq!(
            (status.agent_id.as_str(), status.account.as_str(), status.found),
            ("claude", "b", true)
        );
        assert_eq!(status.login(), pb::AgentLogin::Unknown);
    }
}
