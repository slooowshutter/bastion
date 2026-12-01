//! What the acceptance tests of the cards E809a to E809d share, on top of
//! `common::move_world`: a workspace with work in it, the path of 7.1 cut
//! into its parts (open the move on the target, then finish), and the
//! looks at the store and the disk of a host that the tests make.
//!
//! These tests move a workspace between two real engines, so a test meets
//! the `not_built` of an earlier card of 15.2 first while that card is not
//! built (E806b, E806a, E806c, E808a, E808b, E807b): that is the order of
//! the cards. Once they are built, each test stops only at its own card.
#![allow(dead_code)]

use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use bastion_core::Paths;
use bastion_protocol::pb;
use bastion_protocol::pb::{ErrorCode, WorkspaceState};
use bastion_store::{CheckpointRow, ProjectRow};

use crate::common::engine_world::{EngineWorld, PATIENCE};
use crate::common::move_world::{self, PERSONAL, Two, begin, carry, head_of, host_id, in_finish, ok, out_finish, prepare, preview};
use crate::common::{git, write};

/// The answer of the not-built `move_build` (card E809b) after step 5.
pub const E809B_NOT_BUILT: &str = "not built yet: card E809b";

/// A project `alpha` on `w` (a bare origin beside it on the disk: on the
/// target the origin is a path of the host, so the manifest has no origin
/// and the target makes the project from the bundle, 7.7) with
/// `project_file` as its `bastion.json`, and one workspace with work in it:
/// a changed tracked file, a new untracked file, an ignored file
/// (`top.log`, a lost entry of the kind `IGNORED`: it stays in the old
/// copy) and a note in `.context/`.
pub async fn work(w: &EngineWorld, project_file: &str) -> (pb::Project, pb::Workspace) {
    let project = w.project("alpha", project_file).await;
    let workspace = w.workspace(&project.project_id).await;
    let folder = w.folder(&workspace.workspace_id);
    write(&folder.join("README.md"), "# test\n\nchanged on the source, not staged\n");
    write(&folder.join("notes.txt"), "untracked on the source\n");
    write(&folder.join("top.log"), "an ignored log of the source\n");
    write(&folder.join(".context/plan.md"), "the plan\n");
    (project, workspace)
}

/// A move opened on the target, every byte carried: the preview, the
/// check-only begin (no lack, else the test fails with them), prepare on
/// the source, begin on the target with `project_id`, the carry. The
/// manifest and the answer of the begin that opened it.
pub async fn opened(
    source: &EngineWorld,
    target: &EngineWorld,
    workspace_id: &str,
    include_shared: &[&str],
    project_id: &str,
) -> (pb::MoveManifest, pb::MoveInStatus) {
    // The target has the config folders of the account `a` (CONTRACTS-8.md
    // 7.7 checks them for every need since the check of E808a: lead, 18 Nov).
    for folder in [".claude", ".codex"] {
        std::fs::create_dir_all(target.top.join("home").join(folder)).expect("an account folder");
    }
    let seen = ok("preview_move", preview(source, workspace_id).await);
    let checked = ok(
        "move_in_begin, check only",
        begin(target, &head_of(&seen), PERSONAL, project_id, true).await,
    );
    assert!(checked.lacks.is_empty(), "the target lacks: {:?}", checked.lacks);
    let manifest = ok(
        "move_out_prepare",
        prepare(source, workspace_id, &host_id(target), include_shared, false).await,
    );
    let status = ok("move_in_begin", begin(target, &manifest, PERSONAL, project_id, false).await);
    assert_eq!(status.move_id, manifest.move_id, "the move opens on the target: {status:?}");
    ok("the carry", carry(source, target, &manifest, &status).await);
    (manifest, status)
}

/// `move_in_finish` as the cards of steps 1 to 5 see it (15.2: a card that
/// calls a later card meets its `not_built` only after its own steps):
/// `Some` with the workspace when the whole finish ran (card E809b is
/// built), `None` when it stopped at the `not_built` of E809b, after step
/// 5. Any other error fails the test with its text.
pub async fn finish_through_step_5(target: &EngineWorld, move_id: &str) -> Option<pb::Workspace> {
    match in_finish(target, move_id).await {
        Ok(workspace) => Some(workspace),
        Err(error) if error.message.contains(E809B_NOT_BUILT) => None,
        Err(error) => panic!("move_in_finish: {:?} {}", ErrorCode::try_from(error.code), error.message),
    }
}

/// The whole path of 7.1 with the shared folders and the project of the
/// owner's choice: the manifest, the workspace on the target (`READY`) and
/// on the source (`MOVED`).
pub async fn move_with(
    source: &EngineWorld,
    target: &EngineWorld,
    workspace_id: &str,
    include_shared: &[&str],
    project_id: &str,
) -> (pb::MoveManifest, pb::Workspace, pb::Workspace) {
    let (manifest, _) = opened(source, target, workspace_id, include_shared, project_id).await;
    let there = ok("move_in_finish", in_finish(target, &manifest.move_id).await);
    let here = ok("move_out_finish", out_finish(source, &manifest.move_id).await);
    (manifest, there, here)
}

/// A first move from the source to the target of `two`, of a workspace
/// with work: the manifest and the two rows after it.
pub async fn first_move(two: &Two) -> (pb::Workspace, pb::MoveManifest, pb::Workspace, pb::Workspace) {
    let (_, workspace) = work(&two.source, "").await;
    let (manifest, there, here) = move_with(&two.source, &two.target, &workspace.workspace_id, &[], "").await;
    (workspace, manifest, there, here)
}

/// The project row of `w` whose main folder is `main`.
pub fn project_at(w: &EngineWorld, main: &Path) -> Option<ProjectRow> {
    let projects = w.store.lock().expect("lock").projects().expect("read");
    projects.into_iter().find(|project| Path::new(&project.main_path) == main)
}

/// The row of a workspace, if there is one.
pub fn row(w: &EngineWorld, workspace_id: &str) -> Option<pb::Workspace> {
    w.store.lock().expect("lock").workspace(workspace_id).expect("read")
}

/// The checkpoint rows of a workspace, the newest first.
pub fn checkpoints(w: &EngineWorld, workspace_id: &str) -> Vec<CheckpointRow> {
    w.store.lock().expect("lock").checkpoints_of(workspace_id, 10_000).expect("read")
}

/// The row of a move on `w`.
pub fn move_row(w: &EngineWorld, move_id: &str) -> bastion_store::MoveRow {
    move_world::move_rows(w)
        .into_iter()
        .find(|row| row.move_id == move_id)
        .unwrap_or_else(|| panic!("no move row {move_id}"))
}

/// Takes the error off a row, as if the engine had been killed in the
/// middle of the step instead of failing it: then nothing waits for the
/// owner, and a start goes on by itself (7.10).
pub fn clear_error(w: &EngineWorld, workspace_id: &str) {
    let mut workspace = row(w, workspace_id).expect("the workspace");
    workspace.error = None;
    w.store.lock().expect("lock").update_workspace(&workspace).expect("update");
}

/// Opens an intent of `kind` for a workspace at `step`, as a command that
/// was killed at that step leaves it. Its ID.
pub fn open_intent(w: &EngineWorld, kind: &str, workspace_id: &str, step: u32) -> String {
    let store = w.store.lock().expect("lock");
    let intent = store.open_intent(kind, workspace_id, 5_000).expect("an intent");
    store.set_intent_step(&intent, step).expect("its step");
    intent
}

/// The open intents of `kind` of a workspace: their steps.
pub fn intent_steps(w: &EngineWorld, kind: &str, workspace_id: &str) -> Vec<u32> {
    move_world::intents(w)
        .into_iter()
        .filter(|(found, subject, _)| found == kind && subject == workspace_id)
        .map(|(_, _, step)| step)
        .collect()
}

/// The root of `w` as `Paths`.
pub fn paths(w: &EngineWorld) -> Paths {
    Paths::new(w.top.join("root"))
}

/// Waits until `done` holds for the row of a workspace (`None`: no row).
pub async fn row_when(
    w: &EngineWorld,
    workspace_id: &str,
    what: &str,
    done: impl Fn(Option<&pb::Workspace>) -> bool,
) -> Option<pb::Workspace> {
    let deadline = Instant::now() + PATIENCE;
    loop {
        let now = row(w, workspace_id);
        if done(now.as_ref()) {
            return now;
        }
        assert!(Instant::now() < deadline, "{what} did not happen: {now:?}");
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
}

/// Waits until the workspace is `state` with no error.
pub async fn settled(w: &EngineWorld, workspace_id: &str, state: WorkspaceState) -> pb::Workspace {
    move_world::settled(w, workspace_id, state).await
}

/// The commit that a ref names in the repository of `main`, or `None`.
pub fn commit_of(main: &Path, name: &str) -> Option<String> {
    let output = std::process::Command::new("git")
        .args(["rev-parse", "-q", "--verify", &format!("{name}^{{commit}}")])
        .current_dir(main)
        .envs(crate::common::git_env())
        .output()
        .expect("git runs");
    output
        .status
        .success()
        .then(|| String::from_utf8_lossy(&output.stdout).trim().to_string())
}

/// The refs under `prefix` in the repository of `main`.
pub fn refs_under(main: &Path, prefix: &str) -> Vec<String> {
    git(main, &["for-each-ref", "--format=%(refname)", prefix])
        .lines()
        .map(str::to_string)
        .collect()
}

/// The text of a file in a commit of the repository of `main`, or `None`.
pub fn file_in_commit(main: &Path, commit: &str, path: &str) -> Option<String> {
    let output = std::process::Command::new("git")
        .args(["show", &format!("{commit}:{path}")])
        .current_dir(main)
        .envs(crate::common::git_env())
        .output()
        .expect("git runs");
    output.status.success().then(|| String::from_utf8_lossy(&output.stdout).to_string())
}

/// Every file under `folder` (no link followed), as paths relative to it.
pub fn files_under(folder: &Path) -> Vec<PathBuf> {
    fn walk(top: &Path, dir: &Path, into: &mut Vec<PathBuf>) {
        let Ok(entries) = std::fs::read_dir(dir) else { return };
        for entry in entries.flatten() {
            let path = entry.path();
            let Ok(meta) = std::fs::symlink_metadata(&path) else { continue };
            if meta.is_dir() {
                walk(top, &path, into);
            } else {
                into.push(path.strip_prefix(top).expect("under the top").to_path_buf());
            }
        }
    }
    let mut found = Vec::new();
    walk(folder, folder, &mut found);
    found.sort();
    found
}

/// The worktrees that git knows in the repository of `main`.
pub fn worktrees(main: &Path) -> Vec<String> {
    git(main, &["worktree", "list", "--porcelain"])
        .lines()
        .filter_map(|line| line.strip_prefix("worktree "))
        .map(str::to_string)
        .collect()
}

/// A typed `delete_workspace` of a workspace, with or without the second
/// confirmation (7.9, 7.12), as `Connection.removeCopy` sends it.
pub fn delete_body(workspace_id: &str, name: &str, even_if_changed: bool) -> pb::command::Body {
    pb::command::Body::DeleteWorkspace(pb::DeleteWorkspace {
        workspace_id: workspace_id.to_string(),
        name: name.to_string(),
        even_if_changed,
    })
}

/// `delete_workspace`, sent as the app sends it.
pub async fn delete(w: &EngineWorld, workspace_id: &str, name: &str, even_if_changed: bool) -> Result<(), pb::Error> {
    match w.run(delete_body(workspace_id, name, even_if_changed)).await? {
        pb::command_result::Result::Done(_) => Ok(()),
        other => panic!("delete_workspace: {other:?}"),
    }
}
