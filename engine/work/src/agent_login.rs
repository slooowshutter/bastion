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

use std::os::unix::fs::PermissionsExt;
use std::path::Path;

use pitwall_core::EngineError;
use pitwall_protocol::pb;
use pitwall_term::registry::OpenSpec;

use crate::agent_check::{agent_env, engine_env, find_program, read_settings};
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
    let codex = match agent.kind() {
        pb::AgentKind::Codex if agent.model_provider.is_none() => true,
        pb::AgentKind::Acp if agent.flavor == "opencode" => false,
        _ => return None,
    };
    let dropped = |name: &str| {
        if codex {
            name.starts_with("CODEX_")
        } else {
            name.starts_with("OPENCODE_") && name != "OPENCODE_CONFIG" && name != "OPENCODE_CONFIG_DIR"
        }
    };
    let mut unset: Vec<&str> = Vec::new();
    for (name, _) in engine_env {
        if dropped(name) && !terminal_env.iter().any(|(set, _)| set == name) && !unset.contains(&name.as_str()) {
            unset.push(name);
        }
    }
    // A control character is typed into the terminal as a key (^C, ^U, an
    // escape), whatever the quotes around it; a path that is not UTF-8
    // would be typed as another path. Nothing is typed (lead, E58 review).
    let program = program.to_str().filter(|path| !path.chars().any(char::is_control))?;
    // `env` takes each word with a `=` before the program as a variable,
    // quoted or not: such a path would set one, and `env` would then run
    // the next word (`login` of the system). Nothing is typed.
    if !unset.is_empty() && program.contains('=') {
        return None;
    }
    let mut words = Vec::new();
    if !unset.is_empty() {
        words.push("env".to_string());
        for name in unset {
            words.push("-u".to_string());
            words.push(shell_word(name));
        }
    }
    words.push(shell_word(program));
    words.push(if codex { "login" } else { "auth login" }.to_string());
    Some(words.join(" "))
}

/// `text` as one word of the shell (the rule of `login_line`).
fn shell_word(text: &str) -> String {
    let plain = !text.is_empty()
        && text
            .bytes()
            .all(|byte| byte.is_ascii_alphanumeric() || b"_-./+,:@%".contains(&byte));
    if plain {
        text.to_string()
    } else {
        format!("'{}'", text.replace('\'', r"'\''"))
    }
}

/// The name of the login terminal: `<name of the agent> login`, for
/// example `Codex login` (3.5).
pub fn login_terminal_name(agent: &pb::Agent) -> String {
    format!("{} login", agent.name)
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
        let Some(agent) = self.store(|s| s.agent(&open.agent_id))? else {
            return Err(EngineError::not_found(format!("there is no agent {}", open.agent_id)));
        };
        let account = if open.account.is_empty() { "a".to_string() } else { open.account };
        if !self.takes_account(&agent, &account)? {
            return Err(EngineError::not_found(format!("{} has no account {account}", agent.name)));
        }
        // The program is looked for before the terminal opens: a search
        // that fails leaves no terminal behind.
        let settings = read_settings(&self.paths().settings_file()).await;
        let agent_id = agent.agent_id.clone();
        let command0 = agent.command.first().cloned().unwrap_or_default();
        let path = std::env::var_os("PATH");
        let program = tokio::task::spawn_blocking(move || find_program(&agent_id, &command0, settings.as_ref(), path.as_deref()))
            .await
            .map_err(|error| EngineError::internal("the search for the program of an agent", error))?;
        let home = &self.inner.options.home;
        // The variables that the terminal gets on top of the engine's: the
        // `env` of the entry and the config folder of the account, which is
        // `agent_env` with no variable of the engine. The engine's own are
        // there already, and given again they would put back the engine's
        // `TERM`, `COLORTERM` and `TERM_PROGRAM` over the terminal's.
        let env = agent_env(&[], &agent, home, &account);
        let line = match &program {
            Some(program) if can_run(&agent.agent_id, program).await => login_line(&agent, program, &engine_env(), &env),
            _ => None,
        };
        let terminal = self
            .registry()
            .open(OpenSpec {
                cwd: home.clone(),
                env,
                name: login_terminal_name(&agent),
                ..OpenSpec::default()
            })
            .await?;
        if let Some(line) = line {
            let session = self
                .registry()
                .session(&terminal.terminal_id)
                .ok_or_else(|| EngineError::internal("the login terminal", "it is gone"))?;
            session.input(terminal.epoch, format!("{line}\n").as_bytes()).await?;
        }
        Ok(terminal)
    }
}

/// Whether the login line may name `program`: an absolute path (the shell
/// of the terminal starts in another folder than the engine) to a regular
/// file, after links, with an execute bit.
async fn can_run(agent_id: &str, program: &Path) -> bool {
    if !program.is_absolute() {
        tracing::warn!(agent = %agent_id, program = %program.display(), "the program of an agent is not an absolute path");
        return false;
    }
    match tokio::fs::metadata(program).await {
        Ok(meta) => meta.is_file() && meta.permissions().mode() & 0o111 != 0,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => false,
        Err(error) => {
            tracing::warn!(agent = %agent_id, program = %program.display(), %error, "the program of an agent cannot be looked at");
            false
        }
    }
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;
    use std::time::{Duration, Instant};

    use pitwall_core::Paths;
    use pitwall_store::{SharedStore, Store};
    use pitwall_term::registry::{Registry, RegistryOptions};

    use super::*;
    use crate::engine::EngineOptions;

    fn entry(agent_id: &str, kind: pb::AgentKind, flavor: &str, name: &str) -> pb::Agent {
        pb::Agent {
            agent_id: agent_id.into(),
            kind: kind as i32,
            name: name.into(),
            command: vec![agent_id.into()],
            flavor: flavor.into(),
            ..Default::default()
        }
    }

    fn pairs(list: &[(&str, &str)]) -> Vec<(String, String)> {
        list.iter().map(|(name, value)| (name.to_string(), value.to_string())).collect()
    }

    #[test]
    fn e58_login_line_of_opencode_with_a_model_provider_is_auth_login() {
        let mut opencode = entry("opencode-local", pb::AgentKind::Acp, "opencode", "OpenCode local");
        opencode.model_provider = Some(pb::ModelProvider {
            provider: "local".into(),
            models: vec!["m".into()],
        });
        assert_eq!(
            login_line(&opencode, Path::new("/o/opencode"), &[], &[]).as_deref(),
            Some("/o/opencode auth login"),
            "17.3: the engine types it, as for every OpenCode entry"
        );
    }

    #[test]
    fn e58_login_line_unsets_the_engine_codex_home_for_account_a() {
        let codex = entry("codex", pb::AgentKind::Codex, "", "Codex");
        let engine = pairs(&[("PATH", "/bin"), ("CODEX_HOME", "/elsewhere")]);
        let home = Path::new("/Users/owner");
        // The `env` of the terminal of account `a` sets no `CODEX_HOME`.
        let terminal = agent_env(&[], &codex, home, "a");
        assert!(terminal.iter().all(|(name, _)| name != "CODEX_HOME"), "{terminal:?}");
        assert_eq!(
            login_line(&codex, Path::new("/opt/codex"), &engine, &terminal).as_deref(),
            Some("env -u CODEX_HOME /opt/codex login")
        );
        // Account `b`: its own `CODEX_HOME` is set by the terminal and stays.
        let terminal = agent_env(&[], &codex, home, "b");
        assert_eq!(terminal, pairs(&[("CODEX_HOME", "/Users/owner/.codex-b")]));
        assert_eq!(
            login_line(&codex, Path::new("/opt/codex"), &engine, &terminal).as_deref(),
            Some("/opt/codex login")
        );
    }

    #[test]
    fn e58_login_line_never_unsets_the_names_of_the_other_kind() {
        let codex = entry("codex", pb::AgentKind::Codex, "", "Codex");
        let engine = pairs(&[("OPENCODE_CONFIG_CONTENT", "{}"), ("CODEX_HOME", "/elsewhere")]);
        assert_eq!(
            login_line(&codex, Path::new("/opt/codex"), &engine, &[]).as_deref(),
            Some("env -u CODEX_HOME /opt/codex login"),
            "OPENCODE_CONFIG_CONTENT stays for Codex"
        );
        let opencode = entry("opencode", pb::AgentKind::Acp, "opencode", "OpenCode");
        assert_eq!(
            login_line(&opencode, Path::new("/o/opencode"), &engine, &[]).as_deref(),
            Some("env -u OPENCODE_CONFIG_CONTENT /o/opencode auth login"),
            "CODEX_HOME stays for OpenCode"
        );
    }

    #[test]
    fn e58_login_terminal_name_keeps_a_space_at_the_end_of_the_name() {
        assert_eq!(
            login_terminal_name(&entry("codex", pb::AgentKind::Codex, "", "Codex ")),
            "Codex  login"
        );
    }

    #[test]
    fn e58_login_line_types_nothing_for_a_path_with_an_equal_sign_after_env() {
        let codex = entry("codex", pb::AgentKind::Codex, "", "Codex");
        let program = Path::new("/opt/a=b/codex");
        assert_eq!(
            login_line(&codex, program, &pairs(&[("CODEX_FOO", "1")]), &[]),
            None,
            "env would take the path for a variable and run `login`"
        );
        // With no `env` before it, the shell runs the quoted path itself.
        assert_eq!(login_line(&codex, program, &[], &[]).as_deref(), Some("'/opt/a=b/codex' login"));
    }

    #[test]
    fn e58_login_line_types_nothing_for_a_path_with_a_control_character() {
        let codex = entry("codex", pb::AgentKind::Codex, "", "Codex");
        for path in ["/opt/x\u{3}/codex", "/opt/x\u{15}y/codex", "/opt/x\ny/codex", "/opt/\u{1b}[A/codex"] {
            assert_eq!(login_line(&codex, Path::new(path), &[], &[]), None, "{path:?}");
        }
        assert_eq!(
            login_line(&codex, Path::new("/opt/é/codex"), &[], &[]).as_deref(),
            Some("'/opt/é/codex' login")
        );
    }

    /// The whole command with `/bin/sh` as the program of `codex`: a program
    /// that is not new starts at once (a new script can wait for the scan of
    /// new files of this Mac). The typed `/bin/sh login` runs the script
    /// `login` of the home folder, which writes what the login would get.
    #[tokio::test(flavor = "multi_thread")]
    async fn e58_the_login_of_account_b_keeps_the_variables_of_the_terminal() {
        let dir = tempfile::Builder::new().prefix("pw58u").tempdir_in("/tmp").expect("temp dir");
        let paths = Paths::new(dir.path().join("root"));
        let home = dir.path().join("home");
        for folder in [paths.state(), home.clone()] {
            std::fs::create_dir_all(folder).expect("folder");
        }
        let store: SharedStore = Arc::new(std::sync::Mutex::new(Store::open(&paths.store(), 1_000).expect("store")));
        let mut options = RegistryOptions::new(paths.clone());
        options.shell = vec!["/bin/sh".into()];
        options.store = Some(store.clone());
        let registry = Registry::load(options).await.expect("the registry");
        let engine = Engine::start(EngineOptions {
            paths: paths.clone(),
            store: store.clone(),
            registry: registry.clone(),
            tools: Err(EngineError::not_found("no tools in this test")),
            home: home.clone(),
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
                agent: "codex".into(),
                name: "b".into(),
            });
            store.update_organization(&organization).expect("update");
        }
        std::fs::write(paths.settings_file(), r#"{"agent_paths":{"codex":"/bin/sh"}}"#).expect("settings");
        let seen = dir.path().join("seen.txt");
        std::fs::write(
            home.join("login"),
            format!("echo \"$CODEX_HOME [$TERM_PROGRAM]\" > {}\n", seen.display()),
        )
        .expect("the script");
        let info = engine
            .open_agent_login(pb::OpenAgentLogin {
                agent_id: "codex".into(),
                account: "b".into(),
            })
            .await
            .expect("the terminal");
        assert_eq!(
            (info.name.as_str(), info.workspace_id.as_str(), info.folder.as_str()),
            ("Codex login", "", "")
        );
        let started = Instant::now();
        let line = loop {
            if let Ok(text) = std::fs::read_to_string(&seen) {
                break text.trim().to_string();
            }
            assert!(started.elapsed() < Duration::from_secs(30), "the login line did not run");
            tokio::time::sleep(Duration::from_millis(100)).await;
        };
        // The folder of `b`, and the terminal's own `TERM_PROGRAM`, not one
        // of the engine.
        assert_eq!(line, format!("{} [Pitwall]", home.join(".codex-b").display()));
    }
}
