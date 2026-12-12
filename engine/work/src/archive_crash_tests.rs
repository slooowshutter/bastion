//! Card E45 (lead). A kill of the engine at each step of an archive, of a
//! restore and of a delete (CONTRACTS-6.md 7.1): a task of the engine stops
//! for ever at a crash point (`Engine::crash_point`, which only a test
//! build has), the test starts a second engine on the same root and store,
//! and looks at what that start does. In every case the work of the owner
//! is whole: where an archive went on, a restore gives every byte back.
//!
//! The rules themselves are tested from outside, in `tests/e45_archive.rs`.

#[path = "../tests/common/mod.rs"]
mod common;

use std::collections::BTreeMap;
use std::path::Path;

use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::{LostChoice, WorkspaceState};
use bastion_term::registry::Upper;
use common::archive_world::{
    Work, archive, archive_body, archive_columns, archive_keeping_all, checkpoint_refs, choices, delete_body, in_state, kept, open_intents,
    picture, preview, restore, restore_body, status, stored_when, submodule, work, work_in,
};
use common::engine_world::{EngineWorld, PATIENCE};
use common::{git, write};

/// Sends `body`, and waits until the engine stopped at `point` for ever.
async fn stop_at(w: &EngineWorld, point: &str, body: Body) {
    w.engine.crash_at(point);
    let engine = w.engine.clone();
    let command = tokio::spawn(async move {
        let command = pb::Command {
            command_id: new_id(),
            body: Some(body),
        };
        engine.execute(command, true).await
    });
    tokio::time::timeout(PATIENCE, w.engine.crashed())
        .await
        .unwrap_or_else(|_| panic!("the engine never came to the crash point {point}"));
    command.abort();
}

/// `stop_at`, then a second engine as after a kill.
async fn crash(w: &mut EngineWorld, point: &str, body: Body) {
    stop_at(w, point, body).await;
    w.restart(false).await;
}

/// The work of `work`, plus the ignored folder `cache/` that the archive
/// moves to a shared folder, and a submodule with a commit of its own.
async fn world() -> (EngineWorld, Work) {
    let w = EngineWorld::new("exit 1").await;
    let work = work(&w).await;
    write(&work.folder.join("cache/c1.bin"), "cache one");
    write(&work.folder.join("cache/deep/c2.bin"), "cache two");
    submodule(&w, &work);
    (w, work)
}

/// The commit of the submodule of the workspace, which only its git
/// folder inside the repository of the project holds.
fn submodule_head(work: &Work) -> String {
    git(&work.folder.join("lib"), &["rev-parse", "HEAD"])
}

/// What a restore gives back of `before`, after an archive that kept
/// everything but `top.log` (deleted) and `cache/` (moved to a shared
/// folder: the workspace has a link to it now).
fn after_the_choices(before: &BTreeMap<String, String>, main: &Path) -> BTreeMap<String, String> {
    let mut expected: BTreeMap<String, String> = before
        .iter()
        .filter(|(path, _)| !path.starts_with("cache/") && *path != "top.log")
        .map(|(path, what)| (path.clone(), what.clone()))
        .collect();
    expected.insert("cache".to_string(), format!("link to {}", main.join("cache").display()));
    expected
}

/// The number in the row is the newest checkpoint of the workspace: the
/// one that was taken right before the worktree went.
fn newest_checkpoint_is_stored(w: &EngineWorld, id: &str) -> bool {
    let rows = w.store.lock().expect("lock").checkpoints_of(id, 100).expect("read");
    rows.first()
        .is_some_and(|row| row.kind == pb::CheckpointKind::BeforeArchive && row.n == archive_columns(w, id).0)
}

/// A kill of the engine at `point` of an archive. Before step 4 the
/// workspace is `READY` again with nothing moved. From step 4 on the
/// archive goes on to its end, with the stored choices, and a restore then
/// gives everything back.
async fn kill_in_an_archive(point: &str, goes_on: bool) {
    let (mut w, work) = world().await;
    let id = work.id().to_string();
    let (before, status_before) = (picture(&work.folder), status(&work.folder));
    let local = submodule_head(&work);
    let seen = preview(&w, &id).await.expect("the preview");
    let chosen = choices(&seen, &[("cache/", LostChoice::MoveToShared), ("top.log", LostChoice::Delete)]);
    crash(&mut w, point, archive_body(&id, chosen)).await;

    if !goes_on {
        let workspace = in_state(&w, &id, WorkspaceState::Ready).await;
        assert_eq!(workspace.archived_ms, 0);
        assert_eq!(picture(&work.folder), before, "{point}: nothing was moved");
        assert_eq!(status(&work.folder), status_before);
        assert_eq!(submodule_head(&work), local);
        assert_eq!(
            archive_columns(&w, &id),
            (0, String::new()),
            "{point}: the archive columns are cleared"
        );
        assert!(open_intents(&w).is_empty(), "{point}: {:?}", open_intents(&w));
        assert!(!kept(&w, &id).join("files").exists());
        return;
    }
    let workspace = in_state(&w, &id, WorkspaceState::Archived).await;
    assert!(workspace.archived_ms > 0);
    stored_when(&w, &id, "the end of the intent", |_| open_intents(&w).is_empty()).await;
    assert!(!work.folder.exists(), "{point}: the worktree is gone");
    assert!(newest_checkpoint_is_stored(&w, &id), "{point}: the row names the last checkpoint");
    assert!(!kept(&w, &id).join("removing").exists(), "{point}: the mark of the removal is gone");
    assert_eq!(
        std::fs::read_to_string(work.main.join("cache/c1.bin")).expect("shared"),
        "cache one"
    );
    assert_eq!(
        std::fs::read_to_string(work.main.join("cache/deep/c2.bin")).expect("shared"),
        "cache two"
    );
    let settings = w.row(&work.project.project_id).settings;
    assert_eq!(
        settings.shared_folders,
        ["data", "cache"],
        "{point}: the project file got the folder"
    );
    let file = std::fs::read_to_string(work.main.join("bastion.json")).expect("the project file");
    assert!(file.contains("\"cache\""), "{file}");

    restore(&w, &id)
        .await
        .unwrap_or_else(|error| panic!("{point}: the restore: {error:?}"));
    assert_eq!(
        picture(&work.folder),
        after_the_choices(&before, &work.main),
        "{point}: every byte is back"
    );
    assert_eq!(submodule_head(&work), local, "{point}: the commit of the submodule is back");
    let mut status_after = status_before.clone();
    status_after.retain(|line| !line.contains("cache"));
    assert_eq!(status(&work.folder), status_after);
    assert!(!kept(&w, &id).exists(), "{point}: nothing is left in the archive");
    w.registry.shutdown().await;
}

macro_rules! archive_kills {
    ($($name:ident: $point:expr, $goes_on:expr;)*) => {$(
        #[tokio::test(flavor = "multi_thread")]
        async fn $name() {
            kill_in_an_archive($point, $goes_on).await;
        }
    )*};
}

archive_kills! {
    e45_a_kill_before_the_agents_stop_leaves_the_workspace_ready: "archive:1", false;
    e45_a_kill_before_the_terminals_close_leaves_the_workspace_ready: "archive:2", false;
    e45_a_kill_before_the_checkpoint_leaves_the_workspace_ready: "archive:3", false;
    e45_a_kill_before_the_second_look_at_the_lost_list_goes_on: "archive:4", true;
    e45_a_kill_before_the_choices_goes_on: "archive:5", true;
    e45_a_kill_after_the_first_kept_entry_goes_on: "archive:5:kept", true;
    e45_a_kill_between_the_shared_move_and_the_project_file_goes_on: "archive:5:shared", true;
    e45_a_kill_before_the_context_moves_goes_on: "archive:6", true;
    e45_a_kill_before_the_worktree_is_removed_goes_on: "archive:7", true;
    e45_a_kill_after_the_last_look_goes_on: "archive:7:kept", true;
    e45_a_kill_after_the_last_checkpoint_goes_on: "archive:7:checkpoint", true;
    e45_a_kill_after_the_git_folders_of_the_submodules_moved_goes_on: "archive:7:modules", true;
    e45_a_kill_in_the_removal_of_the_worktree_goes_on: "archive:7:removed", true;
    e45_a_kill_before_the_last_write_of_an_archive_goes_on: "archive:8", true;
}

/// A kill before step 4 ran, then a file that came while the engine was
/// down: the start looks at the lost list again, finds an entry with no
/// choice, and the workspace is `READY` with nothing moved.
#[tokio::test(flavor = "multi_thread")]
async fn e45_a_file_that_came_while_the_engine_was_down_stops_the_archive() {
    let (mut w, work) = world().await;
    let id = work.id().to_string();
    let seen = preview(&w, &id).await.expect("the preview");
    stop_at(&w, "archive:4", archive_body(&id, choices(&seen, &[]))).await;
    write(&work.folder.join("late.log"), "came after the preview");
    let before = picture(&work.folder);
    w.restart(false).await;
    in_state(&w, &id, WorkspaceState::Ready).await;
    assert_eq!(picture(&work.folder), before);
    assert_eq!(archive_columns(&w, &id), (0, String::new()));
    assert!(open_intents(&w).is_empty());
    w.registry.shutdown().await;
}

/// A kill after the removal of the worktree began, with half of its files
/// gone: the start does not take the checkpoint again (it would hold half
/// of the work). It removes the rest, and the restore gives everything back.
#[tokio::test(flavor = "multi_thread")]
async fn e45_a_worktree_that_is_half_removed_never_becomes_the_checkpoint() {
    let (mut w, work) = world().await;
    let id = work.id().to_string();
    let before = picture(&work.folder);
    let seen = preview(&w, &id).await.expect("the preview");
    stop_at(&w, "archive:7:modules", archive_body(&id, choices(&seen, &[]))).await;
    assert!(kept(&w, &id).join("removing").exists(), "the mark is written before anything goes");
    let stored = archive_columns(&w, &id).0;
    // What a kill in the middle of `git worktree remove` leaves.
    std::fs::remove_file(work.folder.join("README.md")).expect("remove");
    std::fs::remove_dir_all(work.folder.join("src")).expect("remove");
    w.restart(false).await;
    in_state(&w, &id, WorkspaceState::Archived).await;
    assert_eq!(archive_columns(&w, &id).0, stored, "no checkpoint of the half that was left");
    restore(&w, &id).await.expect("the restore");
    assert_eq!(picture(&work.folder), before);
    w.registry.shutdown().await;
}

/// A kill of the engine at `point` of a restore: the start goes on, and
/// every byte is back.
async fn kill_in_a_restore(point: &str) {
    let (mut w, work) = world().await;
    let id = work.id().to_string();
    let (before, status_before) = (picture(&work.folder), status(&work.folder));
    let local = submodule_head(&work);
    let archived = archive_keeping_all(&w, &id).await;
    assert_eq!(archived.state, WorkspaceState::Archived as i32);
    crash(&mut w, point, restore_body(&id)).await;
    let workspace = in_state(&w, &id, WorkspaceState::Ready).await;
    stored_when(&w, &id, "the end of the intent", |_| open_intents(&w).is_empty()).await;
    assert_eq!(workspace.archived_ms, 0);
    assert_eq!(picture(&work.folder), before, "{point}: every byte is back");
    assert_eq!(status(&work.folder), status_before);
    assert_eq!(submodule_head(&work), local, "{point}: the commit of the submodule is back");
    assert_eq!(archive_columns(&w, &id), (0, String::new()));
    assert!(!kept(&w, &id).exists(), "{point}: nothing is left in the archive");
    assert_eq!(git(&work.folder, &["branch", "--show-current"]).trim(), workspace.branch);
    w.registry.shutdown().await;
}

macro_rules! restore_kills {
    ($($name:ident: $point:expr;)*) => {$(
        #[tokio::test(flavor = "multi_thread")]
        async fn $name() {
            kill_in_a_restore($point).await;
        }
    )*};
}

restore_kills! {
    e45_a_kill_before_the_worktree_is_added_goes_on: "restore:2";
    e45_a_kill_after_the_worktree_is_added_goes_on: "restore:2:added";
    e45_a_kill_before_the_files_of_the_checkpoint_goes_on: "restore:3";
    e45_a_kill_before_the_kept_files_move_back_goes_on: "restore:4";
    e45_a_kill_after_the_kept_files_moved_back_goes_on: "restore:4:files";
    e45_a_kill_after_the_context_moved_back_goes_on: "restore:4:context";
    e45_a_kill_after_the_git_folders_of_the_submodules_moved_back_goes_on: "restore:4:modules";
    e45_a_kill_before_the_setup_goes_on: "restore:5";
    e45_a_kill_before_the_last_write_of_a_restore_goes_on: "restore:6";
}

/// A kill before the worktree of a restore was added, then a folder at its
/// place that the engine did not make: the start does not remove it. The
/// restore waits with an error, and goes on when the folder is away.
#[tokio::test(flavor = "multi_thread")]
async fn e45_a_folder_that_came_while_the_engine_was_down_is_never_removed() {
    let (mut w, work) = world().await;
    let id = work.id().to_string();
    let before = picture(&work.folder);
    archive_keeping_all(&w, &id).await;
    stop_at(&w, "restore:2", restore_body(&id)).await;
    write(&work.folder.join("of-the-owner.txt"), "not of the engine");
    w.restart(false).await;

    let stuck = stored_when(&w, &id, "the error of the restore", |now| {
        now.is_some_and(|now| now.error.is_some())
    })
    .await
    .expect("the workspace");
    assert_eq!(stuck.state, WorkspaceState::Restoring as i32);
    let error = stuck.error.expect("the error");
    assert_eq!(error.code, pb::ErrorCode::FailedPrecondition as i32);
    assert_eq!(error.message, "the folder of this workspace is there already: move it away first");
    assert_eq!(
        std::fs::read_to_string(work.folder.join("of-the-owner.txt")).expect("the file stays"),
        "not of the engine"
    );
    assert!(kept(&w, &id).join("files/big.bin").exists(), "the kept files wait");

    // The same answer at a resend, and the file still stays.
    assert!(restore(&w, &id).await.is_err());
    assert!(work.folder.join("of-the-owner.txt").exists());
    std::fs::remove_dir_all(&work.folder).expect("the owner moves it away");
    restore(&w, &id).await.expect("the restore goes on");
    assert_eq!(picture(&work.folder), before);
    w.registry.shutdown().await;
}

/// A kill of the engine at `point` of a delete: the start finds the
/// intent and the delete goes on. The other workspace of the project keeps
/// everything.
async fn kill_in_a_delete(point: &str) {
    let (mut w, work) = world().await;
    let id = work.id().to_string();
    let other = work_in(&w, &work.project).await;
    // A checkpoint of the other workspace: its ref must stay.
    let other_archived = archive_keeping_all(&w, other.id()).await;
    restore(&w, other.id()).await.expect("the other workspace is back");
    let other_before = picture(&other.folder);
    let other_refs = checkpoint_refs(&work.main, other.id());
    assert!(!other_refs.is_empty());
    let archived = archive_keeping_all(&w, &id).await;
    assert!(kept(&w, &id).join("files/big.bin").exists());
    assert!(!checkpoint_refs(&work.main, &id).is_empty());

    crash(&mut w, point, delete_body(&id, &archived.name)).await;
    stored_when(&w, &id, "the end of the delete", |now| now.is_none()).await;
    assert!(open_intents(&w).is_empty(), "{point}: {:?}", open_intents(&w));
    assert!(!kept(&w, &id).exists(), "{point}: the kept files are gone");
    assert!(checkpoint_refs(&work.main, &id).is_empty(), "{point}: the checkpoint refs are gone");
    // The branch stays.
    assert!(!git(&work.main, &["branch", "--list", &archived.name]).trim().is_empty());
    // Nothing of the other workspace went.
    assert_eq!(picture(&other.folder), other_before);
    assert_eq!(checkpoint_refs(&work.main, other.id()), other_refs);
    assert_eq!(w.stored_workspace(other.id()).state, WorkspaceState::Ready as i32);
    assert!(!git(&work.main, &["branch", "--list", &other_archived.name]).trim().is_empty());
    w.registry.shutdown().await;
}

macro_rules! delete_kills {
    ($($name:ident: $point:expr;)*) => {$(
        #[tokio::test(flavor = "multi_thread")]
        async fn $name() {
            kill_in_a_delete($point).await;
        }
    )*};
}

delete_kills! {
    e45_a_kill_before_the_journals_go_lets_the_delete_go_on: "delete:journals";
    e45_a_kill_before_the_refs_go_lets_the_delete_go_on: "delete:refs";
    e45_a_kill_before_the_kept_files_go_lets_the_delete_go_on: "delete:kept";
    e45_a_kill_before_the_rows_go_lets_the_delete_go_on: "delete:rows";
}

/// The checker of card E45, finding 1. A kill of the engine after step 3
/// of an archive, then work in the worktree while the engine is down (the
/// folder is there, and nothing tells the owner to keep out): the start
/// goes on with the checkpoint of before the kill, and step 7 removes the
/// edit of a tracked file and a new small file. No entry named them: a
/// fresh worktree tree holds them, so the lost list of step 4 or 5 is
/// silent, and the checkpoint that is kept is the old one.
async fn work_while_the_engine_was_down(point: &str) {
    let (mut w, work) = world().await;
    let id = work.id().to_string();
    let seen = preview(&w, &id).await.expect("the preview");
    stop_at(&w, point, archive_body(&id, choices(&seen, &[]))).await;
    write(&work.folder.join("README.md"), "# test\n\nwritten while the engine was down\n");
    write(&work.folder.join("notes/late.txt"), "a new small file\n");
    let before = picture(&work.folder);
    w.restart(false).await;
    in_state(&w, &id, WorkspaceState::Archived).await;
    stored_when(&w, &id, "the end of the intent", |_| open_intents(&w).is_empty()).await;
    restore(&w, &id).await.expect("the restore");
    let after = picture(&work.folder);
    let differs: Vec<&String> = before.keys().filter(|path| after.get(*path) != before.get(*path)).collect();
    assert!(differs.is_empty(), "{point}: gone or older after the restore: {differs:?}");
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e45_check_work_done_while_the_engine_was_down_at_step_4_is_lost() {
    work_while_the_engine_was_down("archive:4").await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e45_check_work_done_while_the_engine_was_down_at_step_5_is_lost() {
    work_while_the_engine_was_down("archive:5").await;
}

/// A note put into `.context` while an archive waited at step 7 (after the
/// move of step 6) is kept by the last look, and a restore brings it back.
#[tokio::test(flavor = "multi_thread")]
async fn bug_a_note_written_to_context_after_step_6_is_lost() {
    let (mut w, work) = world().await;
    let id = work.id().to_string();
    let seen = preview(&w, &id).await.expect("the preview");
    stop_at(&w, "archive:7", archive_body(&id, choices(&seen, &[]))).await;
    write(&work.folder.join(".context/late.md"), "written while the archive waited\n");
    w.restart(false).await;
    in_state(&w, &id, WorkspaceState::Archived).await;
    stored_when(&w, &id, "the end of the intent", |_| open_intents(&w).is_empty()).await;
    restore(&w, &id).await.expect("the restore");
    assert_eq!(
        std::fs::read_to_string(work.folder.join(".context/late.md")).expect("the note is back"),
        "written while the archive waited\n"
    );
    w.registry.shutdown().await;
}

/// A second connection to the store of `w`, to make the next write of a
/// workspace fail like a busy or full disk would.
fn break_writes(w: &EngineWorld, only_when: &str) {
    let conn = rusqlite::Connection::open(w.engine.paths().store()).expect("a second connection");
    conn.execute_batch(&format!(
        "CREATE TRIGGER broken BEFORE UPDATE ON workspace WHEN {only_when} BEGIN SELECT RAISE(ABORT, 'broken'); END;"
    ))
    .expect("the trigger");
}

fn repair_writes(w: &EngineWorld) {
    let conn = rusqlite::Connection::open(w.engine.paths().store()).expect("a second connection");
    conn.execute_batch("DROP TRIGGER broken;").expect("drop the trigger");
}

/// The write of READY fails at the start of an engine: the intent stays
/// open, so the next start puts the workspace back.
#[tokio::test(flavor = "multi_thread")]
async fn bug_a_failed_write_of_ready_closes_the_intent() {
    let (mut w, work) = world().await;
    let id = work.id().to_string();
    let seen = preview(&w, &id).await.expect("the preview");
    stop_at(&w, "archive:3", archive_body(&id, choices(&seen, &[]))).await;
    break_writes(&w, "1");
    w.restart(false).await;
    assert_eq!(open_intents(&w).len(), 1, "the intent waits for a write that works");
    repair_writes(&w);
    w.restart(false).await;
    in_state(&w, &id, WorkspaceState::Ready).await;
    assert!(open_intents(&w).is_empty());
    w.registry.shutdown().await;
}

/// The write of ARCHIVED fails once: the row says ARCHIVING with the
/// error, and a resend ends the archive.
#[tokio::test(flavor = "multi_thread")]
async fn bug_a_failed_last_write_leaves_the_row_archived_with_an_error() {
    let (mut w, work) = world().await;
    let id = work.id().to_string();
    let seen = preview(&w, &id).await.expect("the preview");
    stop_at(&w, "archive:8", archive_body(&id, choices(&seen, &[]))).await;
    break_writes(
        &w,
        &format!("NEW.state = {} AND NEW.error_code = 0", WorkspaceState::Archived as i32),
    );
    w.restart(false).await;
    let stuck = stored_when(&w, &id, "the error of the archive", |now| {
        now.is_some_and(|now| now.error.is_some())
    })
    .await
    .expect("the workspace");
    assert_eq!(stuck.state, WorkspaceState::Archiving as i32);
    repair_writes(&w);
    let done = archive(&w, &id, vec![]).await.expect("the resend");
    assert_eq!(done.state, WorkspaceState::Archived as i32);
    assert!(done.error.is_none());
    stored_when(&w, &id, "the end of the intent", |_| open_intents(&w).is_empty()).await;
    w.registry.shutdown().await;
}
