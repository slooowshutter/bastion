//! Acceptance tests of card E809d: `delete_workspace` of the old copy of a
//! `MOVED` workspace, with its change check in the mode of an archive and
//! the second typed confirmation, and of a half-made copy on a target; the
//! intent `delete` of both at a start (CONTRACTS-8.md 7.9, 7.12, 7.10).
//! Two real engines; "Remove the old copy" and "Remove the half-made
//! copy" are sent as `Connection.removeCopy` sends them.

mod common;
mod e809_world;

use bastion_protocol::pb::{ErrorCode, WorkspaceState, WorkspaceStep};
use bastion_store::MoveRowState;

use common::move_world::{Two, assert_error, in_finish, move_folder, refused};
use common::{git, write};
use e809_world::{commit_of, delete, first_move, move_row, opened, refs_under, row, work};

/// The texts of 7.12, for `n` files.
fn changed_text(n: usize) -> String {
    format!("the old copy changed after the move: {n} files")
}

/// 7.12: "Remove the old copy" of an old copy that did not change: the
/// worktree, the rows and `state/moves/<move_id>/` (with `lost.json`) go;
/// the branch stays; nothing on the target is touched.
#[tokio::test(flavor = "multi_thread")]
async fn e809d_delete_old_copy() {
    let two = Two::new().await;
    let (workspace, manifest, there, here) = first_move(&two).await;
    let id = workspace.workspace_id.clone();
    assert_eq!(here.state, WorkspaceState::Moved as i32);
    let main = two.source.main("alpha");
    let folder = two.source.folder(&id);
    assert!(
        move_folder(&two.source, &manifest.move_id).join("lost.json").exists(),
        "the source keeps lost.json"
    );

    let removed = delete(&two.source, &id, &workspace.name, false).await;
    assert!(removed.is_ok(), "{removed:?}");
    assert!(row(&two.source, &id).is_none(), "the row is gone");
    assert!(!folder.exists(), "the worktree of the old copy is gone");
    assert!(
        !e809_world::worktrees(&main).contains(&folder.to_string_lossy().into_owned()),
        "git forgot it"
    );
    assert!(!move_folder(&two.source, &manifest.move_id).exists(), "its move folder is gone");
    assert!(
        refs_under(&main, &format!("refs/bastion/cp/{id}/")).is_empty(),
        "its checkpoint refs are gone"
    );
    assert!(
        commit_of(&main, &format!("refs/heads/{}", workspace.branch)).is_some(),
        "the branch stays (CONTRACTS-6.md 7.6)"
    );
    // The target holds the workspace as before.
    let on_b = row(&two.target, &id).expect("the target row");
    assert_eq!(on_b.state, there.state);
    assert!(two.target.folder(&id).join("README.md").exists());
}

/// 7.12: an old copy whose files changed after the move is refused with
/// the count, and nothing is removed.
#[tokio::test(flavor = "multi_thread")]
async fn e809d_old_copy_changed_refused() {
    let two = Two::new().await;
    let (workspace, manifest, _, _) = first_move(&two).await;
    let id = workspace.workspace_id.clone();
    let folder = two.source.folder(&id);
    write(&folder.join("README.md"), "# test\n\nchanged in the old copy after the move\n");

    let error = refused(
        "delete of a changed old copy",
        delete(&two.source, &id, &workspace.name, false).await,
    );
    assert_error(&error, ErrorCode::FailedPrecondition, &changed_text(1));
    let kept = row(&two.source, &id).expect("the row stays");
    assert_eq!(kept.state, WorkspaceState::Moved as i32);
    assert_eq!(
        std::fs::read_to_string(folder.join("README.md")).expect("the worktree stays"),
        "# test\n\nchanged in the old copy after the move\n"
    );
    assert!(move_folder(&two.source, &manifest.move_id).join("lost.json").exists());
}

/// 7.12: the lost entries count too: an ignored file of the old copy that
/// changed since `lost.json` was written (its bytes, its time).
#[tokio::test(flavor = "multi_thread")]
async fn e809d_changed_lost_entry_refused() {
    let two = Two::new().await;
    let (workspace, _, _, _) = first_move(&two).await;
    let id = workspace.workspace_id.clone();
    let folder = two.source.folder(&id);
    write(&folder.join("top.log"), "an ignored log, longer since the move\n");

    let error = refused(
        "delete with a changed lost entry",
        delete(&two.source, &id, &workspace.name, false).await,
    );
    assert_error(&error, ErrorCode::FailedPrecondition, &changed_text(1));
    assert!(row(&two.source, &id).is_some(), "nothing removed");
}

/// 7.12: the second typed confirmation (`even_if_changed`) removes a
/// changed old copy.
#[tokio::test(flavor = "multi_thread")]
async fn e809d_changed_with_confirmation() {
    let two = Two::new().await;
    let (workspace, manifest, _, _) = first_move(&two).await;
    let id = workspace.workspace_id.clone();
    let folder = two.source.folder(&id);
    write(&folder.join("README.md"), "# test\n\nchanged in the old copy after the move\n");
    write(&folder.join("new-after.txt"), "new in the old copy\n");

    let removed = delete(&two.source, &id, &workspace.name, true).await;
    assert!(removed.is_ok(), "{removed:?}");
    assert!(row(&two.source, &id).is_none());
    assert!(!folder.exists());
    assert!(!move_folder(&two.source, &manifest.move_id).exists());
}

/// 7.12: the comparison is made in the mode of an archive
/// (`checkpoint::worktree_tree_all`, the flags cleared, as the
/// `BEFORE_MOVE` checkpoint was made): a file that skip-worktree or
/// assume-unchanged hides from git is no change when it is as it moved.
#[tokio::test(flavor = "multi_thread")]
async fn e809d_flagged_file_not_a_change() {
    let two = Two::new().await;
    let (_, workspace) = work(&two.source, "").await;
    let id = workspace.workspace_id.clone();
    let from = two.source.folder(&id);
    // Two files changed, then hidden from git by the owner's flags.
    git(&from, &["update-index", "--skip-worktree", "README.md"]);
    write(&from.join("README.md"), "# test\n\nchanged under skip-worktree\n");
    write(&from.join(".gitignore"), ".env*\n*.log\n# changed under assume-unchanged\n");
    git(&from, &["update-index", "--assume-unchanged", ".gitignore"]);
    let (_, _, _) = e809_world::move_with(&two.source, &two.target, &id, &[], "").await;
    // The flags are still set in the old copy: git shows no change there.
    assert_eq!(git(&from, &["status", "--porcelain", "--", "README.md", ".gitignore"]), "");

    let removed = delete(&two.source, &id, &workspace.name, false).await;
    assert!(removed.is_ok(), "a flagged file as it moved is no change: {removed:?}");
    assert!(row(&two.source, &id).is_none());
}

/// 7.9: "Remove the half-made copy": a target workspace in `MOVING`, step
/// `MOVE_IN`, with an error, is removed with its rows; the move row is
/// cancelled; the checkpoint refs stay.
#[tokio::test(flavor = "multi_thread")]
async fn e809d_delete_half_made() {
    let two = Two::new().await;
    let (_, workspace) = work(&two.source, "").await;
    let id = workspace.workspace_id.clone();
    // The target holds the project already (the owner chooses it), and git
    // holds the lock of the branch there: step 7 cannot make the branch, so
    // the finish stops after the row of step 5, with its error.
    let origin = two.source.origin("alpha");
    git(
        &two.target.top.join("home/Code"),
        &["clone", "-q", origin.to_str().expect("utf-8"), "alpha"],
    );
    let main = two.target.main("alpha");
    let chosen = two.target.open(&main).await;
    let lock = main.join(".git").join(format!("refs/heads/{}.lock", workspace.branch));
    write(&lock, "");
    let (manifest, _) = opened(&two.source, &two.target, &id, &[], &chosen.project_id).await;
    let _ = refused("finish with the branch locked", in_finish(&two.target, &manifest.move_id).await);
    let half = row(&two.target, &id).expect("the half-made copy");
    assert_eq!(half.state, WorkspaceState::Moving as i32);
    assert_eq!(half.step, WorkspaceStep::MoveIn as i32);
    assert!(half.error.is_some(), "{half:?}");
    std::fs::remove_file(&lock).expect("the lock is gone");

    let removed = delete(&two.target, &id, &half.name, false).await;
    assert!(removed.is_ok(), "{removed:?}");
    assert!(row(&two.target, &id).is_none(), "the rows are gone");
    assert!(!two.target.folder(&id).exists(), "no folder of it");
    assert_eq!(move_row(&two.target, &manifest.move_id).state, MoveRowState::Cancelled);
    assert!(
        !refs_under(&main, &format!("refs/bastion/cp/{id}/")).is_empty(),
        "the checkpoint refs stay (7.9)"
    );
    assert!(main.join("README.md").exists(), "the project and its main folder stay");
    // The source still holds its prepared move; the app cancels it there.
    assert_eq!(row(&two.source, &id).expect("the source").state, WorkspaceState::Moving as i32);
}

/// 7.10 and CONTRACTS-6.md 7.1: a delete of an old copy that the engine
/// was stopped in goes on at the next start, before the chats are read.
#[tokio::test(flavor = "multi_thread")]
async fn e809d_delete_crash_goes_on() {
    let mut two = Two::new().await;
    let (workspace, manifest, _, _) = first_move(&two).await;
    let id = workspace.workspace_id.clone();
    let folder = two.source.folder(&id);
    // The delete passed its check and opened its intent, then the engine
    // was killed.
    e809_world::open_intent(&two.source, "delete", &id, 0);
    two.source.restart(false).await;

    assert!(row(&two.source, &id).is_none(), "the delete went on at the start");
    assert!(!folder.exists());
    assert!(!move_folder(&two.source, &manifest.move_id).exists());
    assert!(
        e809_world::intent_steps(&two.source, "delete", &id).is_empty(),
        "its intent is closed"
    );
}
