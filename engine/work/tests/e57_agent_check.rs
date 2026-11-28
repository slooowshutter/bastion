//! Acceptance tests of card E57: the program of an agent (CONTRACTS-5.md
//! 3.4), its environment for an account (5.1, 7.1, 13.1) and `check_agent`
//! (3.5), with small scripts in the place of the programs. No real agent
//! runs.

mod common;

use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use common::engine_world::EngineWorld;
use bastion_core::limits::{AGENT_STATUS_FRESH, CODEX_TESTED_VERSION, EVENT_NAME_MAX_BYTES, OPENCODE_TESTED_VERSION};
use bastion_protocol::pb;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_work::agent_check::{StatusCache, agent_env, agent_status, engine_env, find_program, is_tested, version_of};
use serde_json::json;

fn agent(agent_id: &str, kind: pb::AgentKind, flavor: &str, command: &[&str]) -> pb::Agent {
    pb::Agent {
        agent_id: agent_id.into(),
        kind: kind as i32,
        name: agent_id.into(),
        command: command.iter().map(|part| part.to_string()).collect(),
        env: Vec::new(),
        flavor: flavor.into(),
        model_provider: None,
        built_in: false,
    }
}

fn codex() -> pb::Agent {
    agent("codex", pb::AgentKind::Codex, "", &["codex"])
}

fn opencode() -> pb::Agent {
    agent("opencode", pb::AgentKind::Acp, "opencode", &["opencode", "acp"])
}

/// An executable script `name` in `folder`.
fn script(folder: &Path, name: &str, body: &str) -> PathBuf {
    std::fs::create_dir_all(folder).expect("folder");
    let path = folder.join(name);
    std::fs::write(&path, format!("#!/bin/sh\n{body}\n")).expect("write");
    std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o755)).expect("mode");
    path
}

/// A stand-in for `codex`: `--version` prints the tested version, and
/// `login status` ends with 0 when `CODEX_HOME` names a folder that holds
/// `logged-in`, else with 1 and "Not logged in".
const CODEX: &str = r#"case "$1" in
--version) echo "codex-cli 0.153.4" ;;
login) if [ -n "$CODEX_HOME" ] && [ -f "$CODEX_HOME/logged-in" ]; then echo "Logged in as owner@example.com"; exit 0; fi; echo "Not logged in"; exit 1 ;;
esac"#;

fn pairs(list: &[(&str, &str)]) -> Vec<(String, String)> {
    list.iter().map(|(name, value)| (name.to_string(), value.to_string())).collect()
}

// ------------------------------------------------------------ 3.4

#[test]
fn e57_the_program_comes_from_the_settings_then_the_path() {
    let temp = tempfile::tempdir().expect("temp dir");
    let first = temp.path().join("one");
    let second = temp.path().join("two");
    let in_second = script(&second, "codex", "true");
    std::fs::create_dir_all(&first).expect("folder");
    // A file that does not run, and a folder, with the name: not taken.
    std::fs::write(first.join("codex"), "not a program").expect("write");
    std::fs::create_dir_all(temp.path().join("three/codex")).expect("folder");
    let path = std::env::join_paths([first.clone(), temp.path().join("three"), second.clone()]).expect("a PATH");
    assert_eq!(find_program("codex", "codex", None, Some(&path)), Some(in_second.clone()));
    let settings = json!({"agent_paths": {"codex": "/opt/codex/bin/codex"}, "claude_path": "/opt/claude"});
    assert_eq!(
        find_program("codex", "codex", Some(&settings), Some(&path)),
        Some(PathBuf::from("/opt/codex/bin/codex")),
        "agent_paths first"
    );
    assert_eq!(
        find_program("codex-local", "codex", Some(&settings), Some(&path)),
        Some(in_second),
        "agent_paths names another entry"
    );
    assert_eq!(
        find_program("claude", "claude", Some(&settings), Some(&path)),
        Some(PathBuf::from("/opt/claude")),
        "claude_path for the entry claude"
    );
    let both = json!({"agent_paths": {"claude": "/opt/a"}, "claude_path": "/opt/b"});
    assert_eq!(find_program("claude", "claude", Some(&both), None), Some(PathBuf::from("/opt/a")));
    assert_eq!(
        find_program("codex", "claude", Some(&json!({"claude_path": "/opt/b"})), None),
        None,
        "claude_path is only for the entry claude"
    );
    assert_eq!(find_program("x", "x", Some(&json!({"agent_paths": {"x": ""}})), None), None);
    assert_eq!(find_program("x", "x", Some(&json!({"agent_paths": {"x": 5}})), None), None);
    assert_eq!(find_program("x", "", None, Some(&path)), None);
    assert_eq!(find_program("x", "nothing-here", None, Some(&path)), None);
    assert_eq!(find_program("x", "codex", None, None), None);
}

// ------------------------------------------------------------ 3.5

#[test]
fn e57_the_version_is_the_first_run_of_digits_and_dots() {
    assert_eq!(version_of("codex-cli 0.153.4\n"), "0.153.4");
    assert_eq!(version_of("1.18.28"), "1.18.28");
    assert_eq!(version_of("2.1.322 (Claude Code)\nmore 9.9"), "2.1.322");
    assert_eq!(version_of("v1.2.3-beta"), "1.2.3");
    assert_eq!(version_of("no version\n1.0"), "", "only the first line");
    assert_eq!(version_of(""), "");
    assert_eq!(version_of(". 3"), "3", "a run starts with a digit");
}

#[test]
fn e57_the_version_at_its_limit() {
    let at = "1".repeat(EVENT_NAME_MAX_BYTES);
    assert_eq!(version_of(&at), at);
    let past = format!("x {}", "2".repeat(EVENT_NAME_MAX_BYTES + 1));
    assert_eq!(version_of(&past), "2".repeat(EVENT_NAME_MAX_BYTES));
}

#[test]
fn e57_tested_is_the_constant_of_the_kind() {
    assert!(is_tested(&codex(), CODEX_TESTED_VERSION));
    assert!(!is_tested(&codex(), "0.153.5"));
    assert!(!is_tested(&codex(), ""));
    assert!(is_tested(&opencode(), OPENCODE_TESTED_VERSION));
    assert!(!is_tested(&opencode(), CODEX_TESTED_VERSION));
    let plain = agent("gemini", pb::AgentKind::Acp, "", &["gemini"]);
    assert!(!is_tested(&plain, OPENCODE_TESTED_VERSION));
    let claude = agent("claude", pb::AgentKind::Claude, "", &["claude"]);
    assert!(!is_tested(&claude, "2.1.322"));
}

// ------------------------------------------------------------ the environment

#[test]
fn e57_the_environment_of_codex_for_an_account() {
    let engine = pairs(&[
        ("PATH", "/usr/bin"),
        ("CODEX_HOME", "/somewhere"),
        ("CODEX_SANDBOX", "seatbelt"),
        ("OPENCODE_X", "kept for codex"),
        ("HOME", "/Users/owner"),
    ]);
    let mut entry = codex();
    entry.env = vec![pb::AgentEnv {
        name: "RUST_LOG".into(),
        value: "info".into(),
    }];
    let home = Path::new("/Users/owner");
    assert_eq!(
        agent_env(&engine, &entry, home, "a"),
        pairs(&[
            ("PATH", "/usr/bin"),
            ("OPENCODE_X", "kept for codex"),
            ("HOME", "/Users/owner"),
            ("RUST_LOG", "info")
        ])
    );
    assert_eq!(
        agent_env(&engine, &entry, home, "b"),
        pairs(&[
            ("PATH", "/usr/bin"),
            ("OPENCODE_X", "kept for codex"),
            ("HOME", "/Users/owner"),
            ("RUST_LOG", "info"),
            ("CODEX_HOME", "/Users/owner/.codex-b"),
        ])
    );
    assert_eq!(
        agent_env(&engine, &entry, home, "provider:local"),
        agent_env(&engine, &entry, home, "a"),
        "a provider account is as alias a"
    );
}

#[test]
fn e57_the_environment_of_opencode_and_of_claude() {
    let engine = pairs(&[
        ("OPENCODE_CONFIG", "/Users/owner/oc.json"),
        ("OPENCODE_CONFIG_DIR", "/Users/owner/oc"),
        ("OPENCODE_SERVER", "x"),
        ("OPENCODE_CONFIG_CONTENT", "{}"),
        ("CLAUDE_CONFIG_DIR", "/elsewhere"),
        ("CODEX_HOME", "/kept-for-acp"),
    ]);
    let home = Path::new("/Users/owner");
    assert_eq!(
        agent_env(&engine, &opencode(), home, "a"),
        pairs(&[
            ("OPENCODE_CONFIG", "/Users/owner/oc.json"),
            ("OPENCODE_CONFIG_DIR", "/Users/owner/oc"),
            ("CLAUDE_CONFIG_DIR", "/elsewhere"),
            ("CODEX_HOME", "/kept-for-acp"),
        ])
    );
    let claude = agent("claude", pb::AgentKind::Claude, "", &["claude"]);
    assert_eq!(
        agent_env(&engine, &claude, home, "c"),
        pairs(&[
            ("OPENCODE_CONFIG", "/Users/owner/oc.json"),
            ("OPENCODE_CONFIG_DIR", "/Users/owner/oc"),
            ("OPENCODE_SERVER", "x"),
            ("OPENCODE_CONFIG_CONTENT", "{}"),
            ("CODEX_HOME", "/kept-for-acp"),
            ("CLAUDE_CONFIG_DIR", "/Users/owner/.claude-c"),
        ])
    );
}

#[test]
fn e57_a_variable_of_the_entry_wins_over_the_one_of_the_engine() {
    let engine = pairs(&[("MODE", "engine"), ("PATH", "/bin")]);
    let mut entry = agent("gemini", pb::AgentKind::Acp, "", &["gemini"]);
    entry.env = vec![pb::AgentEnv {
        name: "MODE".into(),
        value: "entry".into(),
    }];
    assert_eq!(
        agent_env(&engine, &entry, Path::new("/h"), "a"),
        pairs(&[("PATH", "/bin"), ("MODE", "entry")])
    );
}

#[test]
fn e57_the_variables_of_this_process() {
    let vars = engine_env();
    assert!(vars.iter().any(|(name, _)| name == "PATH"), "PATH is set for the tests");
}

// ------------------------------------------------------------ agent_status

#[tokio::test(flavor = "multi_thread")]
async fn e57_the_status_of_codex_for_two_accounts() {
    let temp = tempfile::tempdir().expect("temp dir");
    let program = script(&temp.path().join("bin"), "codex", CODEX);
    let home = temp.path().join("home");
    std::fs::create_dir_all(home.join(".codex-b")).expect("folder");
    std::fs::write(home.join(".codex-b/logged-in"), "").expect("write");
    let entry = codex();
    let wait = Duration::from_secs(10);
    let env_of = |account: &str| agent_env(&engine_env(), &entry, &home, account);
    let b = agent_status(&entry, "b", Some(&program), &env_of("b"), &home, wait).await;
    assert_eq!(
        b,
        pb::AgentStatus {
            agent_id: "codex".into(),
            account: "b".into(),
            found: true,
            version: "0.153.4".into(),
            tested: true,
            login: pb::AgentLogin::LoggedIn as i32,
            login_hint: String::new(),
        }
    );
    let c = agent_status(&entry, "c", Some(&program), &env_of("c"), &home, wait).await;
    assert_eq!(c.login(), pb::AgentLogin::LoggedOut);
    assert!(c.found);
}

#[tokio::test(flavor = "multi_thread")]
async fn e57_the_login_is_unknown_where_codex_login_does_not_say_it() {
    let temp = tempfile::tempdir().expect("temp dir");
    let home = temp.path().join("home");
    std::fs::create_dir_all(&home).expect("folder");
    let wait = Duration::from_secs(10);
    let program = script(&temp.path().join("bin"), "opencode", "echo 1.18.28; exit 0");
    let status = agent_status(&opencode(), "a", Some(&program), &[], &home, wait).await;
    assert_eq!((status.found, status.version.as_str(), status.tested), (true, "1.18.28", true));
    assert_eq!(status.login(), pb::AgentLogin::Unknown);
    let codex_program = script(&temp.path().join("bin"), "codex", "echo 0.153.4; exit 0");
    let mut with_provider = codex();
    with_provider.model_provider = Some(pb::ModelProvider {
        provider: "local".into(),
        models: vec!["m".into()],
    });
    let status = agent_status(&with_provider, "provider:local", Some(&codex_program), &[], &home, wait).await;
    assert_eq!(status.login(), pb::AgentLogin::Unknown, "its login is the provider's");
}

#[tokio::test(flavor = "multi_thread")]
async fn e57_a_program_that_is_missing_or_does_not_run() {
    let temp = tempfile::tempdir().expect("temp dir");
    let home = temp.path().to_path_buf();
    let wait = Duration::from_secs(10);
    let missing = agent_status(&codex(), "a", None, &[], &home, wait).await;
    assert_eq!((missing.found, missing.version.as_str(), missing.tested), (false, "", false));
    assert_eq!(missing.login(), pb::AgentLogin::Unknown);
    let gone = agent_status(&codex(), "a", Some(&temp.path().join("nothing")), &[], &home, wait).await;
    assert!(!gone.found);
    let not_executable = temp.path().join("codex");
    std::fs::write(&not_executable, "#!/bin/sh\necho 1.0\n").expect("write");
    let status = agent_status(&codex(), "a", Some(&not_executable), &[], &home, wait).await;
    assert!(!status.found, "no execute bit");
}

#[tokio::test(flavor = "multi_thread")]
async fn e57_each_command_waits_at_most_its_limit() {
    let temp = tempfile::tempdir().expect("temp dir");
    let home = temp.path().to_path_buf();
    // `--version` answers at once; `login status` takes far longer than
    // the wait of the test, in a grandchild whose PID it writes.
    let pid_file = temp.path().join("sleep.pid");
    let slow = script(
        &temp.path().join("bin"),
        "codex",
        &format!(
            r#"case "$1" in --version) echo 0.153.4 ;; login) /bin/sleep 30 & echo $! > {pid}; wait; exit 0 ;; esac"#,
            pid = pid_file.display()
        ),
    );
    let started = Instant::now();
    // 10 s: `--version` of a script written just now must answer within the
    // wait, and a new script took over 3 s to start on the loaded Mac of
    // 16 Nov (500 ms, then 3 s, failed gates). The `sleep 30` of `login`
    // still proves the wait is kept.
    let status = agent_status(&codex(), "a", Some(&slow), &[], &home, Duration::from_secs(10)).await;
    assert!(
        started.elapsed() < Duration::from_secs(25),
        "the wait was kept: {:?}",
        started.elapsed()
    );
    assert_eq!(status.version, "0.153.4");
    assert_eq!(status.login(), pb::AgentLogin::Unknown, "no end in time");
    // The process group was killed: the `sleep 30` is gone too.
    let pid = std::fs::read_to_string(&pid_file).expect("the script wrote the PID of its sleep");
    let pid = pid.trim().to_string();
    let gone = Instant::now();
    loop {
        let alive = std::process::Command::new("/bin/kill")
            .args(["-0", &pid])
            .stderr(std::process::Stdio::null())
            .status()
            .expect("kill -0")
            .success();
        if !alive {
            break;
        }
        assert!(
            gone.elapsed() < Duration::from_secs(5),
            "the grandchild {pid} (sleep 30) still runs"
        );
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
    let silent = script(&temp.path().join("bin2"), "codex", "sleep 30");
    let status = agent_status(&codex(), "a", Some(&silent), &[], &home, Duration::from_millis(500)).await;
    assert!(status.found);
    assert_eq!(status.version, "", "no version in time");
}

#[tokio::test(flavor = "multi_thread")]
async fn e57_the_commands_run_in_the_home_folder_with_exactly_the_environment() {
    let temp = tempfile::tempdir().expect("temp dir");
    let home = std::fs::canonicalize(temp.path()).expect("resolve").join("home");
    std::fs::create_dir_all(&home).expect("folder");
    let out = temp.path().join("seen.txt");
    let program = script(
        &temp.path().join("bin"),
        "codex",
        &format!(
            "if [ \"$1\" = --version ]; then pwd > {out}; env | sort >> {out}; echo 0.153.4; fi; exit 0",
            out = out.display()
        ),
    );
    let env = pairs(&[("PATH", "/usr/bin:/bin"), ("ONLY_THIS", "1")]);
    agent_status(&codex(), "a", Some(&program), &env, &home, Duration::from_secs(10)).await;
    let seen = std::fs::read_to_string(&out).expect("the script ran");
    let mut lines = seen.lines();
    assert_eq!(lines.next(), Some(home.to_str().expect("utf-8")));
    // The shell adds a few of its own (`PWD`, `SHLVL`, `_`): the variables
    // of the test process must not be there.
    let vars: Vec<&str> = lines.collect();
    assert!(vars.contains(&"ONLY_THIS=1"), "{vars:?}");
    assert!(vars.contains(&"PATH=/usr/bin:/bin"), "{vars:?}");
    assert!(
        !vars.iter().any(|line| line.starts_with("HOME=") || line.starts_with("CARGO")),
        "{vars:?}"
    );
}

// ------------------------------------------------------------ AGENT_STATUS_FRESH

#[test]
fn e57_a_status_is_kept_for_agent_status_fresh() {
    let cache = StatusCache::default();
    let then = Instant::now();
    let entry = codex();
    let status = pb::AgentStatus {
        agent_id: "codex".into(),
        account: "b".into(),
        found: true,
        ..Default::default()
    };
    assert_eq!(cache.get(&entry, "b", then), None);
    cache.put(&entry, status.clone(), then);
    assert_eq!(cache.get(&entry, "b", then), Some(status.clone()));
    assert_eq!(
        cache.get(&entry, "b", then + AGENT_STATUS_FRESH - Duration::from_millis(1)),
        Some(status.clone()),
        "just under the limit"
    );
    assert_eq!(cache.get(&entry, "b", then + AGENT_STATUS_FRESH), None, "at the limit");
    assert_eq!(cache.get(&entry, "a", then), None, "another account");
    assert_eq!(cache.get(&opencode(), "b", then), None, "another agent");
    let mut changed = codex();
    changed.command = vec!["codex-beta".into()];
    assert_eq!(cache.get(&changed, "b", then), None, "the owner changed the entry");
    // A newer status replaces the kept one.
    let newer = pb::AgentStatus {
        version: "0.153.4".into(),
        ..status.clone()
    };
    cache.put(&entry, newer.clone(), then + Duration::from_secs(1));
    assert_eq!(cache.get(&entry, "b", then + Duration::from_secs(1)), Some(newer));
}

// ------------------------------------------------------------ the command

#[tokio::test(flavor = "multi_thread")]
async fn e57_check_agent_through_the_engine() {
    let w = EngineWorld::new("exit 1").await;
    let program = script(&w.top.join("bin"), "codex", CODEX);
    std::fs::write(
        w.top.join("root/state/settings.json"),
        serde_json::to_vec(&json!({"agent_paths": {"codex": program}})).expect("JSON"),
    )
    .expect("settings");
    let check = |agent_id: &str, account: &str| {
        Body::CheckAgent(pb::CheckAgent {
            agent_id: agent_id.into(),
            account: account.into(),
        })
    };
    let status = match w.run(check("codex", "")).await {
        Ok(Outcome::AgentStatus(status)) => status,
        other => panic!("a status: {other:?}"),
    };
    assert_eq!(status.account, "a", "empty is a");
    assert!(status.found);
    assert_eq!(status.version, "0.153.4");
    assert!(status.tested);
    let code = |result: Result<Outcome, pb::Error>| result.expect_err("an error").code();
    assert_eq!(code(w.run(check("nobody", "a")).await), pb::ErrorCode::NotFound);
    assert_eq!(code(w.run(check("opencode", "b")).await), pb::ErrorCode::NotFound, "ACP has only a");
    assert_eq!(code(w.run(check("codex", "zz")).await), pb::ErrorCode::NotFound, "no such account");
}

#[tokio::test(flavor = "multi_thread")]
async fn e57_check_agent_keeps_its_answer() {
    let w = EngineWorld::new("exit 1").await;
    let counter = w.top.join("count.txt");
    let program = script(
        &w.top.join("bin"),
        "codex",
        &format!("echo x >> {}; echo 0.153.4; exit 1", counter.display()),
    );
    std::fs::write(
        w.top.join("root/state/settings.json"),
        serde_json::to_vec(&json!({"agent_paths": {"codex": program}})).expect("JSON"),
    )
    .expect("settings");
    let check = Body::CheckAgent(pb::CheckAgent {
        agent_id: "codex".into(),
        account: "a".into(),
    });
    let first = w.run(check.clone()).await.expect("first");
    let runs = std::fs::read_to_string(&counter).expect("the program ran").lines().count();
    let second = w.run(check).await.expect("second");
    assert_eq!(first, second);
    assert_eq!(
        std::fs::read_to_string(&counter).expect("read").lines().count(),
        runs,
        "the kept status: the program did not run again"
    );
}
