//! Acceptance tests of card E58: the `doctor` checks `codex` and
//! `opencode` (CONTRACTS-5.md 19.1), with small scripts in the place of
//! the programs, named by `agent_paths` of `state/settings.json`.

use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};

use pitwall_cli::doctor::run_checks_part5;
use pitwall_core::Paths;
use pitwall_core::limits::{CODEX_TESTED_VERSION, OPENCODE_TESTED_VERSION};
use pitwall_protocol::pb;
use pitwall_store::Store;
use serde_json::json;

fn script(folder: &Path, name: &str, body: &str) -> PathBuf {
    std::fs::create_dir_all(folder).expect("folder");
    let path = folder.join(name);
    std::fs::write(&path, format!("#!/bin/sh\n{body}\n")).expect("write");
    std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o755)).expect("mode");
    path
}

fn settings(paths: &Paths, value: serde_json::Value) {
    std::fs::create_dir_all(paths.state()).expect("state");
    std::fs::write(paths.settings_file(), serde_json::to_vec(&value).expect("JSON")).expect("settings");
}

/// `login status` ends with 0 when `CODEX_HOME` holds `logged-in`.
const CODEX: &str = r#"case "$1" in
--version) echo "codex-cli 0.153.4" ;;
login) if [ -n "$CODEX_HOME" ] && [ -f "$CODEX_HOME/logged-in" ]; then exit 0; fi; echo "Not logged in"; exit 1 ;;
esac"#;

#[tokio::test(flavor = "multi_thread")]
async fn e58_codex_and_opencode_with_the_login_of_each_account() {
    let dir = tempfile::tempdir().expect("temp dir");
    let paths = Paths::new(dir.path().join("root"));
    let home = dir.path().join("home");
    std::fs::create_dir_all(home.join(".codex-b")).expect("folder");
    std::fs::write(home.join(".codex-b/logged-in"), "").expect("write");
    let codex = script(&dir.path().join("bin"), "codex", CODEX);
    let opencode = script(&dir.path().join("bin"), "opencode", "echo 1.18.28");
    settings(&paths, json!({"agent_paths": {"codex": codex, "opencode": opencode}}));
    std::fs::create_dir_all(paths.state()).expect("state");
    let store = Store::open(&paths.store(), 1).expect("store");
    let mut organization = store.first_organization().expect("the first organization");
    for (agent, name) in [("codex", "b"), ("claude", "c"), ("codex", "d")] {
        organization.accounts.push(pb::AgentAccount {
            account_id: pitwall_protocol::ids::new_id(),
            agent: agent.into(),
            name: name.into(),
        });
    }
    store.update_organization(&organization).expect("accounts");
    drop(store);

    let checks = run_checks_part5(&paths, &home).await;
    let names: Vec<&str> = checks.iter().map(|check| check.name.as_str()).collect();
    assert_eq!(names, ["codex", "opencode"]);
    assert!(checks.iter().all(|check| check.ok), "{checks:?}");
    assert_eq!(
        checks[0].detail,
        "0.153.4, tested; account a: logged out; account b: logged in; account d: logged out"
    );
    assert_eq!(checks[1].detail, "1.18.28, tested");
    assert_eq!(CODEX_TESTED_VERSION, "0.153.4");
    assert_eq!(OPENCODE_TESTED_VERSION, "1.18.28");
}

#[tokio::test(flavor = "multi_thread")]
async fn e58_a_version_that_is_not_the_tested_one_and_a_missing_program() {
    let dir = tempfile::tempdir().expect("temp dir");
    let paths = Paths::new(dir.path().join("root"));
    let home = dir.path().join("home");
    std::fs::create_dir_all(&home).expect("home");
    let codex = script(
        &dir.path().join("bin"),
        "codex",
        r#"[ "$1" = --version ] && echo "codex-cli 0.160.0"; exit 1"#,
    );
    settings(
        &paths,
        json!({"agent_paths": {"codex": codex, "opencode": dir.path().join("no-such-program")}}),
    );
    let checks = run_checks_part5(&paths, &home).await;
    assert!(checks[0].ok, "{:?}", checks[0]);
    assert_eq!(
        checks[0].detail, "0.160.0, not tested with Bastion (tested: 0.153.4); account a: logged out",
        "a store that cannot be read: the account a alone"
    );
    assert!(checks[1].ok, "an agent that is not installed is no fault");
    assert_eq!(checks[1].detail, "not installed: no OpenCode chat can run");
}

#[tokio::test(flavor = "multi_thread")]
async fn e58_a_program_that_prints_no_version_fails_its_check() {
    let dir = tempfile::tempdir().expect("temp dir");
    let paths = Paths::new(dir.path().join("root"));
    let home = dir.path().join("home");
    std::fs::create_dir_all(&home).expect("home");
    let broken = script(&dir.path().join("bin"), "opencode", "echo broken >&2; exit 3");
    let codex = script(&dir.path().join("bin"), "codex", CODEX);
    settings(&paths, json!({"agent_paths": {"codex": codex, "opencode": broken}}));
    let checks = run_checks_part5(&paths, &home).await;
    assert!(!checks[1].ok);
    assert_eq!(checks[1].detail, format!("{} --version printed no version", broken.display()));
    assert!(!checks[1].detail.contains("broken"), "no output of the command");
}
