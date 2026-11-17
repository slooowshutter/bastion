//! Acceptance tests of card E58: `open_agent_login` (CONTRACTS-5.md 3.5,
//! 18.5): the typed line of each kind, and the terminal that the command
//! opens.

mod common;

use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use common::engine_world::EngineWorld;
use pitwall_protocol::ids::new_id;
use pitwall_protocol::pb;
use pitwall_protocol::pb::command::Body;
use pitwall_protocol::pb::command_result::Result as Outcome;
use pitwall_work::agent_login::{login_line, login_terminal_name};
use serde_json::json;

fn agent(agent_id: &str, kind: pb::AgentKind, flavor: &str, name: &str) -> pb::Agent {
    pb::Agent {
        agent_id: agent_id.into(),
        kind: kind as i32,
        name: name.into(),
        command: vec![agent_id.into()],
        env: Vec::new(),
        flavor: flavor.into(),
        model_provider: None,
        built_in: false,
    }
}

fn pairs(list: &[(&str, &str)]) -> Vec<(String, String)> {
    list.iter().map(|(name, value)| (name.to_string(), value.to_string())).collect()
}

#[test]
fn e58_the_typed_line_of_each_kind() {
    let codex = agent("codex", pb::AgentKind::Codex, "", "Codex");
    let opencode = agent("opencode", pb::AgentKind::Acp, "opencode", "OpenCode");
    let program = Path::new("/opt/agents/codex");
    assert_eq!(
        login_line(&codex, program, &pairs(&[("PATH", "/bin")]), &[]).as_deref(),
        Some("/opt/agents/codex login"),
        "the absolute path, never a bare name"
    );
    assert_eq!(
        login_line(&opencode, Path::new("/opt/agents/opencode"), &[], &[]).as_deref(),
        Some("/opt/agents/opencode auth login")
    );
    assert_eq!(
        login_line(&agent("claude", pb::AgentKind::Claude, "", "Claude Code"), program, &[], &[]),
        None
    );
    assert_eq!(
        login_line(&agent("gemini", pb::AgentKind::Acp, "", "Gemini"), program, &[], &[]),
        None
    );
    let mut with_provider = agent("codex-local", pb::AgentKind::Codex, "", "Codex local");
    with_provider.model_provider = Some(pb::ModelProvider {
        provider: "local".into(),
        models: vec!["m".into()],
    });
    assert_eq!(login_line(&with_provider, program, &[], &[]), None, "its login is the provider's");
    // Nothing of the entry is typed: not its name, not its command.
    let mut renamed = agent("codex", pb::AgentKind::Codex, "", "rm -rf ~");
    renamed.command = vec!["codex-beta".into()];
    assert_eq!(
        login_line(&renamed, Path::new("/opt/agents/codex-beta"), &[], &[]).as_deref(),
        Some("/opt/agents/codex-beta login")
    );
}

#[test]
fn e58_the_program_is_quoted_for_the_shell() {
    let codex = agent("codex", pb::AgentKind::Codex, "", "Codex");
    assert_eq!(
        login_line(&codex, Path::new("/opt/my apps/it's/codex"), &[], &[]).as_deref(),
        Some(r#"'/opt/my apps/it'\''s/codex' login"#)
    );
    assert_eq!(
        login_line(&codex, Path::new("/opt/a;b/$(x)/codex"), &[], &[]).as_deref(),
        Some("'/opt/a;b/$(x)/codex' login")
    );
    assert_eq!(
        login_line(&codex, Path::new("/opt/a_b-c.d/+,:@%/codex"), &[], &[]).as_deref(),
        Some("/opt/a_b-c.d/+,:@%/codex login"),
        "only safe bytes: as it is"
    );
}

#[test]
fn e58_the_codex_variables_of_the_engine_are_unset_in_the_typed_line() {
    let codex = agent("codex", pb::AgentKind::Codex, "", "Codex");
    let program = Path::new("/opt/agents/codex");
    let engine_env = pairs(&[
        ("CODEX_FOO", "1"),
        ("PATH", "/bin"),
        ("CODEX_HOME", "/elsewhere"),
        ("MY_CODEX_X", "2"),
        ("CODEX_FOO", "again"),
        ("CODEX_BAR", ""),
    ]);
    assert_eq!(
        login_line(&codex, program, &engine_env, &[]).as_deref(),
        Some("env -u CODEX_FOO -u CODEX_HOME -u CODEX_BAR /opt/agents/codex login"),
        "in the order of the engine, each name once"
    );
    // Account `b`: the terminal sets its `CODEX_HOME`, which must stay.
    let terminal_env = pairs(&[("PATH", "/bin"), ("CODEX_HOME", "/home/.codex-b")]);
    assert_eq!(
        login_line(&codex, program, &engine_env, &terminal_env).as_deref(),
        Some("env -u CODEX_FOO -u CODEX_BAR /opt/agents/codex login")
    );
    // Only `CODEX_` names for Codex: an `OPENCODE_` one stays (3.5).
    assert_eq!(
        login_line(&codex, program, &pairs(&[("OPENCODE_FOO", "1"), ("codex_foo", "2")]), &[]).as_deref(),
        Some("/opt/agents/codex login"),
        "names compare with their case"
    );
    // A name with a byte that is not safe is quoted too.
    assert_eq!(
        login_line(&codex, program, &pairs(&[("CODEX_A B", "1")]), &[]).as_deref(),
        Some("env -u 'CODEX_A B' /opt/agents/codex login")
    );
}

#[test]
fn e58_the_opencode_variables_of_the_engine_are_unset_for_the_flavor_opencode() {
    let opencode = agent("opencode", pb::AgentKind::Acp, "opencode", "OpenCode");
    let program = Path::new("/o/opencode");
    let engine_env = pairs(&[
        ("OPENCODE_FOO", "1"),
        ("CODEX_FOO", "2"),
        ("OPENCODE_CONFIG", "/owner/opencode.json"),
        ("PATH", "/bin"),
        ("OPENCODE_CONFIG_DIR", "/owner/opencode"),
        ("OPENCODE_CONFIG_CONTENT", "{}"),
        ("OPENCODE", "3"),
        ("MY_OPENCODE_X", "4"),
        ("opencode_bar", "5"),
        ("OPENCODE_FOO", "again"),
        ("OPENCODE_BAR", ""),
    ]);
    // 7.1: every `OPENCODE_` name but `OPENCODE_CONFIG` and
    // `OPENCODE_CONFIG_DIR`; a `CODEX_` name stays for OpenCode.
    assert_eq!(
        login_line(&opencode, program, &engine_env, &[]).as_deref(),
        Some("env -u OPENCODE_FOO -u OPENCODE_CONFIG_CONTENT -u OPENCODE_BAR /o/opencode auth login"),
        "in the order of the engine, each name once"
    );
    // A name that the terminal itself sets is never unset.
    let terminal_env = pairs(&[("OPENCODE_FOO", "from-the-entry")]);
    assert_eq!(
        login_line(&opencode, program, &engine_env, &terminal_env).as_deref(),
        Some("env -u OPENCODE_CONFIG_CONTENT -u OPENCODE_BAR /o/opencode auth login")
    );
    // With a model provider the line is the same (17.3).
    let mut with_provider = opencode.clone();
    with_provider.model_provider = Some(pb::ModelProvider {
        provider: "local".into(),
        models: vec!["m".into()],
    });
    assert_eq!(
        login_line(&with_provider, program, &pairs(&[("OPENCODE_FOO", "1")]), &[]).as_deref(),
        Some("env -u OPENCODE_FOO /o/opencode auth login")
    );
}

#[test]
fn e58_the_name_of_the_terminal() {
    assert_eq!(
        login_terminal_name(&agent("codex", pb::AgentKind::Codex, "", "Codex")),
        "Codex login"
    );
    assert_eq!(
        login_terminal_name(&agent("opencode", pb::AgentKind::Acp, "opencode", "OpenCode")),
        "OpenCode login"
    );
}

fn open(agent_id: &str, account: &str) -> Body {
    Body::OpenAgentLogin(pb::OpenAgentLogin {
        agent_id: agent_id.into(),
        account: account.into(),
    })
}

async fn add_entry(w: &EngineWorld, agent_id: &str, kind: pb::AgentKind, command: &str) {
    add_entry_of_flavor(w, agent_id, kind, "", command).await;
}

async fn add_entry_of_flavor(w: &EngineWorld, agent_id: &str, kind: pb::AgentKind, flavor: &str, command: &str) {
    let mut entry = agent(agent_id, kind, flavor, &format!("{agent_id} test"));
    entry.command = vec![command.into()];
    w.run(Body::UpsertAgent(pb::UpsertAgent { agent: Some(entry) }))
        .await
        .expect("an entry");
}

/// `state/settings.json` with `agent_paths`: each program of a test is
/// named there, so the engine never looks in its `PATH` (where a real
/// agent of this machine may be).
fn agent_paths(w: &EngineWorld, paths: serde_json::Value) {
    std::fs::write(
        w.top.join("root/state/settings.json"),
        serde_json::to_vec(&json!({ "agent_paths": paths })).expect("JSON"),
    )
    .expect("settings");
}

/// A stand-in program at `<top>/agents/<name>` (outside of the home folder
/// and of every `PATH`): it writes `$0`, its arguments, `CODEX_HOME`,
/// `[CODEX_FOO]` and `[OPENCODE_FOO]` to `seen`.
fn stand_in(w: &EngineWorld, name: &str, seen: &Path) -> PathBuf {
    let program = w.top.join("agents").join(name);
    std::fs::create_dir_all(w.top.join("agents")).expect("folder");
    std::fs::write(
        &program,
        format!(
            "#!/bin/sh\necho \"$0 $* $CODEX_HOME [$CODEX_FOO] [$OPENCODE_FOO]\" >> {}\n",
            seen.display()
        ),
    )
    .expect("write");
    std::fs::set_permissions(&program, std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("mode");
    program
}

async fn screen_of(w: &EngineWorld, info: &pb::TerminalInfo) -> String {
    let session = w.registry.session(&info.terminal_id).expect("the session");
    String::from_utf8_lossy(&session.snapshot().await.expect("snapshot").bytes).into_owned()
}

async fn add_account_b(w: &EngineWorld) {
    let mut organization = w.store.lock().expect("store").first_organization().expect("an organization");
    organization.accounts.push(pb::AgentAccount {
        account_id: new_id(),
        agent: "codex".into(),
        name: "b".into(),
    });
    w.store
        .lock()
        .expect("store")
        .update_organization(&organization)
        .expect("an account b");
}

/// Waits until `seen` has a line, and gives it.
async fn seen_line(w: &EngineWorld, info: &pb::TerminalInfo, seen: &Path) -> String {
    let started = Instant::now();
    loop {
        if let Ok(text) = std::fs::read_to_string(seen) {
            return text.trim().to_string();
        }
        assert!(
            started.elapsed() < Duration::from_secs(30),
            "the login command did not run: {}",
            screen_of(w, info).await
        );
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e58_the_terminal_types_the_absolute_program_with_the_folder_of_the_account() {
    let w = EngineWorld::new("exit 1").await;
    // An entry whose command is `codex-beta`, found by `agent_paths`.
    add_entry(&w, "codex-test", pb::AgentKind::Codex, "codex-beta").await;
    let seen = w.top.join("seen.txt");
    let program = stand_in(&w, "codex-beta", &seen);
    agent_paths(&w, json!({ "codex-test": program }));
    add_account_b(&w).await;
    let info = match w.run(open("codex-test", "b")).await {
        Ok(Outcome::Terminal(info)) => info,
        other => panic!("a terminal: {other:?}"),
    };
    assert_eq!(info.name, "codex-test test login");
    assert!(info.workspace_id.is_empty(), "a terminal of no workspace");
    let home = w.top.join("home/.codex-b");
    assert_eq!(
        seen_line(&w, &info, &seen).await,
        format!("{} login {} [] []", program.display(), home.display()),
        "the absolute path of agent_paths, `login`, under the folder of b"
    );
    let screen = screen_of(&w, &info).await;
    assert!(screen.contains(&format!("{} login", program.display())), "{screen}");
}

/// Set in the child run of the test below.
const CHILD_DONE: &str = "E58_CHILD_DONE";

/// The engine must run with a `CODEX_FOO` and an `OPENCODE_FOO` variable of
/// its own. A test
/// cannot set a variable of its own process safely, so the test runs
/// itself again as a child process with that variable, and the child does
/// the work.
#[test]
fn e58_an_engine_with_a_codex_variable_unsets_it_in_the_typed_line() {
    let name = "e58_an_engine_with_a_codex_variable_unsets_it_in_the_typed_line";
    match std::env::var_os(CHILD_DONE) {
        Some(done) => {
            let runtime = tokio::runtime::Runtime::new().expect("a runtime");
            runtime.block_on(codex_variable_in_the_child());
            std::fs::write(done, "done").expect("the mark of the child");
        }
        None => {
            let temp = tempfile::tempdir().expect("temp dir");
            let done = temp.path().join("done");
            let status = std::process::Command::new(std::env::current_exe().expect("the test program"))
                .args([name, "--exact", "--nocapture", "--test-threads=1"])
                .env(CHILD_DONE, &done)
                .env("CODEX_FOO", "from-the-engine")
                .env("OPENCODE_FOO", "from-the-engine")
                .status()
                .expect("the child run");
            assert!(status.success(), "the child run failed: {status}");
            assert!(done.exists(), "the child run did not reach its end");
        }
    }
}

async fn codex_variable_in_the_child() {
    assert_eq!(std::env::var("CODEX_FOO").as_deref(), Ok("from-the-engine"));
    let w = EngineWorld::new("exit 1").await;
    add_entry(&w, "codex-test", pb::AgentKind::Codex, "codex").await;
    let seen = w.top.join("seen.txt");
    let program = stand_in(&w, "codex", &seen);
    agent_paths(&w, json!({ "codex-test": program }));
    let info = match w.run(open("codex-test", "a")).await {
        Ok(Outcome::Terminal(info)) => info,
        other => panic!("a terminal: {other:?}"),
    };
    let line = seen_line(&w, &info, &seen).await;
    assert!(
        line.ends_with("[] [from-the-engine]"),
        "CODEX_FOO is not set for the Codex login, OPENCODE_FOO is: {line}"
    );
    let screen = screen_of(&w, &info).await;
    // The order of the names is the engine's, and the runner of the
    // test may have more of them (this project builds inside OpenCode).
    assert!(screen.contains("env -u ") && screen.contains("-u CODEX_FOO "), "{screen}");

    // The flavor `opencode`: its `OPENCODE_` variables go, `CODEX_` ones stay.
    add_entry_of_flavor(&w, "opencode-test", pb::AgentKind::Acp, "opencode", "opencode").await;
    let seen = w.top.join("seen-opencode.txt");
    let program = stand_in(&w, "opencode", &seen);
    agent_paths(&w, json!({ "codex-test": w.top.join("agents/codex"), "opencode-test": program }));
    let info = match w.run(open("opencode-test", "a")).await {
        Ok(Outcome::Terminal(info)) => info,
        other => panic!("a terminal: {other:?}"),
    };
    let line = seen_line(&w, &info, &seen).await;
    assert!(
        line.starts_with(&format!("{} auth login", program.display())),
        "the absolute path and `auth login`: {line}"
    );
    assert!(
        line.ends_with("[from-the-engine] []"),
        "OPENCODE_FOO is not set for the OpenCode login, CODEX_FOO is: {line}"
    );
    let screen = screen_of(&w, &info).await;
    // The order of the names is the engine's, and the runner of the
    // test may have more of them (this project builds inside OpenCode).
    assert!(screen.contains("env -u ") && screen.contains("-u OPENCODE_FOO "), "{screen}");
}

#[tokio::test(flavor = "multi_thread")]
async fn e58_nothing_is_typed_for_claude_or_a_missing_program() {
    let w = EngineWorld::new("exit 1").await;
    add_entry(&w, "claude-test", pb::AgentKind::Claude, "claude").await;
    add_entry(&w, "codex-test", pb::AgentKind::Codex, "codex").await;
    // Both programs are named by `agent_paths` to files that are not there:
    // the result does not depend on a `codex` in the `PATH` of this machine.
    agent_paths(
        &w,
        json!({
            "claude-test": w.top.join("agents/claude"),
            "codex-test": w.top.join("agents/codex"),
        }),
    );
    for agent_id in ["claude-test", "codex-test"] {
        let info = match w.run(open(agent_id, "a")).await {
            Ok(Outcome::Terminal(info)) => info,
            other => panic!("a terminal: {other:?}"),
        };
        tokio::time::sleep(Duration::from_millis(1_500)).await;
        let screen = screen_of(&w, &info).await;
        assert!(!screen.contains("login"), "{agent_id}: nothing typed: {screen}");
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e58_the_errors_and_the_stored_result() {
    let w = EngineWorld::new("exit 1").await;
    let code = |result: Result<Outcome, pb::Error>| result.expect_err("an error").code();
    assert_eq!(code(w.run(open("nobody", "a")).await), pb::ErrorCode::NotFound);
    assert_eq!(code(w.run(open("opencode", "b")).await), pb::ErrorCode::NotFound, "ACP has only a");
    // The result is stored: the same command ID gives the same terminal.
    add_entry(&w, "claude-test", pb::AgentKind::Claude, "claude").await;
    let id = new_id();
    let first = w.run_with(&id, open("claude-test", "a")).await.expect("first");
    let second = w.run_with(&id, open("claude-test", "a")).await.expect("second");
    assert_eq!(first, second);
}
