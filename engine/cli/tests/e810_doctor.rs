//! Acceptance tests of card E810: the checks `service` and `moves` of
//! `bastion doctor`, and `GIT_MIN_VERSION` (CONTRACTS-8.md 6.1, 7.10, 12,
//! 13). The service programs are scripts that stand for `launchctl`,
//! `systemctl` and `loginctl` and record their arguments; the store is a
//! real one on a temp root.

use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};

use bastion_cli::doctor::{ServicePrograms, check_moves, check_service, git_new_enough};
use bastion_core::Paths;
use bastion_core::limits::GIT_MIN_VERSION;
use bastion_protocol::ids::new_id;
use bastion_store::{MoveRow, MoveRowState, MoveSide, Store};

fn temp() -> tempfile::TempDir {
    tempfile::Builder::new().prefix("pw").tempdir_in("/tmp").expect("temp dir")
}

/// A root with its state folder.
fn root(dir: &Path) -> Paths {
    let paths = Paths::new(dir.join("root"));
    std::fs::create_dir_all(paths.state()).expect("state");
    std::fs::set_permissions(paths.state(), std::fs::Permissions::from_mode(0o700)).expect("mode");
    paths
}

fn script(path: &Path, body: &str) {
    std::fs::write(path, format!("#!/bin/sh\n{body}\n")).expect("write");
    std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o755)).expect("mode");
}

/// Programs that answer 0 for the jobs or units named in `alive` and 113
/// for any other, and write each call to `calls`.
fn programs(dir: &Path, alive: &[&str], linger: &str) -> (ServicePrograms, PathBuf) {
    let calls = dir.join("calls");
    let mut known = String::new();
    for name in alive {
        known.push_str(&format!("    *{name}) exit 0 ;;\n"));
    }
    let body = format!(
        "printf '%s ' \"$(basename \"$0\")\" \"$@\" >> '{calls}'; echo >> '{calls}'\nfor arg in \"$@\"; do last=$arg; done\ncase \"$last\" in\n{known}    *) exit 113 ;;\nesac",
        calls = calls.display()
    );
    let (launchctl, systemctl) = (dir.join("launchctl"), dir.join("systemctl"));
    script(&launchctl, &body);
    script(&systemctl, &body);
    let loginctl = dir.join("loginctl");
    script(
        &loginctl,
        &format!(
            "printf '%s ' loginctl \"$@\" >> '{calls}'; echo >> '{calls}'\necho {linger}",
            calls = calls.display()
        ),
    );
    (
        ServicePrograms {
            launchctl,
            systemctl,
            loginctl,
        },
        calls,
    )
}

fn calls(file: &Path) -> String {
    std::fs::read_to_string(file).unwrap_or_default()
}

#[cfg(target_os = "macos")]
fn uid() -> String {
    let output = std::process::Command::new("/usr/bin/id").arg("-u").output().expect("id runs");
    String::from_utf8_lossy(&output.stdout).trim().to_string()
}

/// 6.1: `state/service.json` names the two jobs of an install; on a Mac
/// each must answer `launchctl print gui/<uid>/<label>`.
#[cfg(target_os = "macos")]
#[tokio::test]
async fn e810_service_from_file() {
    let dir = temp();
    let paths = root(dir.path());
    std::fs::write(
        paths.service_file(),
        r#"{"engine": "com.marclamy.bastion.engine.p8", "keeper": "com.marclamy.bastion.keeper.p8"}"#,
    )
    .expect("write");
    let (both, file) = programs(
        dir.path(),
        &["com.marclamy.bastion.engine.p8", "com.marclamy.bastion.keeper.p8"],
        "yes",
    );
    let check = check_service(&paths, &both).await;
    assert_eq!(check.name, "service");
    assert!(check.ok, "{check:?}");
    assert!(
        check.detail.contains("com.marclamy.bastion.engine.p8") && check.detail.contains("com.marclamy.bastion.keeper.p8"),
        "{check:?}"
    );
    let asked = calls(&file);
    let uid = uid();
    assert!(
        asked.contains(&format!("launchctl print gui/{uid}/com.marclamy.bastion.engine.p8")),
        "{asked}"
    );
    assert!(
        asked.contains(&format!("launchctl print gui/{uid}/com.marclamy.bastion.keeper.p8")),
        "{asked}"
    );

    let dir = temp();
    let (engine_only, _) = programs(dir.path(), &["com.marclamy.bastion.engine.p8"], "yes");
    let check = check_service(&paths, &engine_only).await;
    assert!(!check.ok, "the Keeper's job is not there: {check:?}");
    assert!(check.detail.contains("com.marclamy.bastion.keeper.p8"), "{check:?}");

    // A file that does not parse, and a value that is no label: failed,
    // and nothing runs with such a value.
    for text in [
        "not json",
        r#"{"engine": "com.marclamy.bastion.engine"}"#,
        r#"{"engine": "a;b", "keeper": "com.marclamy.bastion.keeper"}"#,
    ] {
        std::fs::write(paths.service_file(), text).expect("write");
        let dir = temp();
        let (any, file) = programs(dir.path(), &["com.marclamy.bastion.engine", "com.marclamy.bastion.keeper"], "yes");
        let check = check_service(&paths, &any).await;
        assert!(!check.ok, "{text}: {check:?}");
        assert!(!calls(&file).contains("a;b"), "{text}: a value that is no label ran");
    }
}

/// 6.1 on Linux: both units active, and linger on.
#[cfg(target_os = "linux")]
#[tokio::test]
async fn e810_service_units_and_linger() {
    let dir = temp();
    let paths = root(dir.path());
    std::fs::write(
        paths.service_file(),
        r#"{"engine": "bastion-engine-p8.service", "keeper": "bastion-keeper-p8.service"}"#,
    )
    .expect("write");
    let (both, file) = programs(dir.path(), &["bastion-engine-p8.service", "bastion-keeper-p8.service"], "yes");
    let check = check_service(&paths, &both).await;
    assert!(check.ok, "{check:?}");
    let asked = calls(&file);
    assert!(
        asked.contains("systemctl --user is-active --quiet bastion-engine-p8.service"),
        "{asked}"
    );
    assert!(asked.contains("Linger"), "{asked}");
    let dir = temp();
    let (no_linger, _) = programs(dir.path(), &["bastion-engine-p8.service", "bastion-keeper-p8.service"], "no");
    assert!(!check_service(&paths, &no_linger).await.ok);
}

/// 6.1: with no `state/service.json` (the Local engine, a hand start) the
/// check passes as "no service", and asks nothing.
#[tokio::test]
async fn e810_no_service_file_passes() {
    let dir = temp();
    let paths = root(dir.path());
    let (none, file) = programs(dir.path(), &[], "no");
    let check = check_service(&paths, &none).await;
    assert_eq!(check.name, "service");
    assert!(check.ok, "{check:?}");
    assert!(check.detail.contains("no service"), "{check:?}");
    assert_eq!(calls(&file), "", "nothing was asked");
}

fn move_row(workspace_id: &str, side: MoveSide, state: MoveRowState) -> MoveRow {
    MoveRow {
        move_id: new_id(),
        workspace_id: workspace_id.to_string(),
        side,
        manifest: Vec::new(),
        include_shared: Vec::new(),
        target_host_id: String::new(),
        organization_id: String::new(),
        project_id: String::new(),
        state,
        created_ms: 1_000,
        done_ms: (state != MoveRowState::Open).then_some(2_000),
    }
}

/// 7.10: every folder of `state/moves/` has its row: the check passes and
/// counts the `old-copy/` and `kept-shared/` folders kept on purpose.
/// Nothing is removed.
#[tokio::test]
async fn e810_moves_counts_kept() {
    let dir = temp();
    let paths = root(dir.path());
    let store = Store::open(&paths.store(), 1_000).expect("the store");
    let rows = [
        move_row(&new_id(), MoveSide::In, MoveRowState::Finished),
        move_row(&new_id(), MoveSide::In, MoveRowState::Finished),
        move_row(&new_id(), MoveSide::Out, MoveRowState::Finished),
        move_row(&new_id(), MoveSide::Out, MoveRowState::Open),
    ];
    for row in &rows {
        store.insert_move(row).expect("a row");
    }
    drop(store);
    let kept = [
        paths.move_folder(&rows[0].move_id).join("old-copy/notes.md"),
        paths.move_folder(&rows[1].move_id).join("old-copy/git/logs/HEAD"),
        paths.move_folder(&rows[1].move_id).join("kept-shared/data/a.txt"),
        paths.move_folder(&rows[2].move_id).join("lost.json"),
        paths.move_folder(&rows[3].move_id).join("repo.bundle"),
    ];
    for file in &kept {
        std::fs::create_dir_all(file.parent().expect("a folder")).expect("folders");
        std::fs::write(file, "kept").expect("write");
    }
    let check = check_moves(&paths);
    assert_eq!(check.name, "moves");
    assert!(check.ok, "{check:?}");
    assert!(check.detail.contains("2 old-copy"), "{check:?}");
    assert!(check.detail.contains("1 kept-shared"), "{check:?}");
    for file in &kept {
        assert!(file.exists(), "{} was removed", file.display());
    }

    let empty = temp();
    let paths = root(empty.path());
    drop(Store::open(&paths.store(), 1_000).expect("the store"));
    let check = check_moves(&paths);
    assert!(check.ok, "no state/moves: {check:?}");
}

/// 7.10: a folder of `state/moves/` with no row fails the check, which
/// names it; nothing is removed.
#[tokio::test]
async fn e810_moves_fails_on_orphan() {
    let dir = temp();
    let paths = root(dir.path());
    drop(Store::open(&paths.store(), 1_000).expect("the store"));
    let orphan = new_id();
    let file = paths.move_folder(&orphan).join("worktree.pack");
    std::fs::create_dir_all(file.parent().expect("a folder")).expect("folders");
    std::fs::write(&file, "PWPACK1\n").expect("write");
    let check = check_moves(&paths);
    assert_eq!(check.name, "moves");
    assert!(!check.ok, "{check:?}");
    assert!(check.detail.contains(&orphan), "{check:?}");
    assert!(file.exists(), "doctor removes nothing");
}

/// `GIT_MIN_VERSION`, at the limit and one minor version below, as git
/// prints it on a Mac and on Linux.
#[test]
fn e810_git_at_limit() {
    let (major, minor) = GIT_MIN_VERSION;
    assert!(git_new_enough(&format!("git version {major}.{minor}.0")));
    assert!(git_new_enough(&format!("git version {major}.{minor}.0 (Apple Git-130)")));
    assert!(git_new_enough(&format!("git version {major}.{}.1", minor + 8)));
    assert!(git_new_enough(&format!("git version {}.0.0", major + 1)));
    assert!(!git_new_enough(&format!("git version {major}.{}.9", minor - 1)));
    assert!(!git_new_enough(&format!("git version {}.99.0", major - 1)));
    for bad in ["", "git version", "git version x.y", "hub version 2.40.0 extra", "git version 2"] {
        assert!(!git_new_enough(bad), "{bad:?}");
    }
}

/// 13: `bastion doctor` prints the lines `service` and `moves` after the
/// others.
#[test]
fn e810_doctor_prints_service_and_moves() {
    let dir = temp();
    let paths = root(dir.path());
    drop(Store::open(&paths.store(), 1_000).expect("the store"));
    let output = std::process::Command::new(env!("CARGO_BIN_EXE_bastion"))
        .arg("--root")
        .arg(paths.root())
        .arg("doctor")
        .output()
        .expect("bastion runs");
    let text = String::from_utf8_lossy(&output.stdout);
    let names: Vec<&str> = text.lines().filter_map(|line| line.split_whitespace().nth(1)).collect();
    let at = |name: &str| names.iter().position(|n| *n == name);
    assert!(at("service").is_some(), "{text}");
    assert!(at("moves").is_some(), "{text}");
    assert_eq!(names.len().checked_sub(2), at("service"), "service and moves come last: {text}");
    assert!(
        text.lines().any(|line| line.starts_with("ok") && line.contains(" service ")),
        "no service file passes: {text}"
    );
}
