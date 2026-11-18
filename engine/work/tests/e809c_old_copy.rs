//! Acceptance tests of card E809c: step 6 of `move_in_finish`, the old copy
//! of a workspace that comes back to a host that holds it as `MOVED`
//! (CONTRACTS-8.md 7.11, D7), and the send backs of 7.7 and 7.8 (15.2:
//! every send back test is this card's). Two real engines: a workspace
//! goes from A to B, then back to A.

mod common;
mod e809_world;

use pitwall_protocol::pb;
use pitwall_protocol::pb::{CheckpointKind, WorkspaceState, WorkspaceStep};

use common::move_world::{Two, host_id, in_finish, move_folder, refused};
use common::{git, write};
use e809_world::{checkpoints, commit_of, file_in_commit, files_under, first_move, move_with, opened, row, settled};

/// The one checkpoint of the kind `BEFORE_MOVE_IN` of a workspace on `w`.
fn old_copy_checkpoint(w: &common::engine_world::EngineWorld, workspace_id: &str) -> pitwall_store::CheckpointRow {
    let mut found: Vec<_> = checkpoints(w, workspace_id)
        .into_iter()
        .filter(|row| row.kind == CheckpointKind::BeforeMoveIn)
        .collect();
    assert_eq!(found.len(), 1, "one checkpoint of the old copy: {found:?}");
    found.remove(0)
}

/// The file named `name` under `folder`, at any depth, with its text.
fn find_named(folder: &std::path::Path, name: &str) -> Vec<String> {
    files_under(folder)
        .into_iter()
        .filter(|path| path.file_name().is_some_and(|file| file == name))
        .map(|path| std::fs::read_to_string(folder.join(&path)).expect("read"))
        .collect()
}

/// 7.11: a send back to the host that holds the workspace as `MOVED`. The
/// old copy is kept before anything of it goes: a checkpoint of the kind
/// `BEFORE_MOVE_IN` holds what the owner did there after the move, the
/// lost entries go to `old-copy/`, then the worktree is made again from the
/// package. One workspace ID on both hosts.
#[tokio::test(flavor = "multi_thread")]
async fn e809c_send_back_keeps_old_copy() {
    let two = Two::new().await;
    let (workspace, _, there, here) = first_move(&two).await;
    let id = workspace.workspace_id.clone();
    assert_eq!(
        (there.state, here.state),
        (WorkspaceState::Ready as i32, WorkspaceState::Moved as i32)
    );
    let a = two.source.folder(&id);
    let b = two.target.folder(&id);
    // On A, the owner touched the old copy after the move; an allowance of
    // A stays from before.
    write(&a.join("late.txt"), "written in the old copy after the move\n");
    two.source
        .store
        .lock()
        .expect("lock")
        .set_config_ok(&id, pb::AgentKind::Claude, Some("allowed on A before"))
        .expect("an allowance");
    // On B, more work.
    write(&b.join("README.md"), "# test\n\nedited on B\n");

    let (back, now_on_a, now_on_b) = move_with(&two.target, &two.source, &id, &[], "").await;
    assert_eq!(now_on_a.state, WorkspaceState::Ready as i32, "{now_on_a:?}");
    assert_eq!(now_on_a.came_from_host_id, host_id(&two.target));
    assert_eq!(now_on_b.state, WorkspaceState::Moved as i32);
    assert_eq!(now_on_b.moved_to_host_id, host_id(&two.source));

    // The work of B is on A.
    assert_eq!(
        std::fs::read_to_string(a.join("README.md")).expect("README"),
        "# test\n\nedited on B\n"
    );
    assert!(!a.join("late.txt").exists(), "the worktree is made again from the package");
    // What the old copy held is kept: in its checkpoint...
    let main = two.source.main("alpha");
    let kept = old_copy_checkpoint(&two.source, &id);
    assert_eq!(
        file_in_commit(&main, &kept.commit_id, "late.txt").as_deref(),
        Some("written in the old copy after the move\n"),
        "the checkpoint of the old copy holds what the owner did there"
    );
    assert_eq!(
        file_in_commit(&main, &kept.commit_id, "README.md").as_deref(),
        Some("# test\n\nchanged on the source, not staged\n")
    );
    // ...and the lost entries in old-copy/.
    let old_copy = move_folder(&two.source, &back.move_id).join("old-copy");
    assert_eq!(
        find_named(&old_copy, "top.log"),
        vec!["an ignored log of the source\n".to_string()],
        "the ignored file of the old copy"
    );
    // The allowances of project config are not carried (7.8 step 8).
    assert_eq!(
        two.source
            .store
            .lock()
            .expect("lock")
            .config_ok(&id, pb::AgentKind::Claude)
            .expect("read"),
        None
    );
}

/// 7.11 point 2: the number of the checkpoint of the old copy is above
/// every number of the package, and no checkpoint of the package
/// overwrites it.
#[tokio::test(flavor = "multi_thread")]
async fn e809c_old_copy_number_above_package() {
    let two = Two::new().await;
    let (workspace, _, _, _) = first_move(&two).await;
    let id = workspace.workspace_id.clone();
    write(&two.target.folder(&id).join("more.txt"), "more work on B\n");
    let (back, _, _) = move_with(&two.target, &two.source, &id, &[], "").await;

    let kept = old_copy_checkpoint(&two.source, &id);
    assert!(kept.n > back.checkpoint_max, "{} above {}", kept.n, back.checkpoint_max);
    let rows = checkpoints(&two.source, &id);
    let mut numbers: Vec<u32> = rows.iter().map(|row| row.n).collect();
    numbers.dedup();
    assert_eq!(numbers.len(), rows.len(), "one row for each number");
    assert!(
        rows.iter()
            .any(|row| row.n == back.checkpoint_n && row.kind == CheckpointKind::BeforeMove)
    );
    let main = two.source.main("alpha");
    for row in &rows {
        assert_eq!(
            commit_of(&main, &format!("refs/pitwall/cp/{id}/{}", row.n)).as_deref(),
            Some(row.commit_id.as_str()),
            "the ref of checkpoint {}",
            row.n
        );
    }
    let seq = two.source.store.lock().expect("lock").checkpoint_seq(&id).expect("read");
    assert_eq!(seq, kept.n, "checkpoint_seq is the highest number (7.8 step 8)");
}

/// 7.10 and 7.11 point 1: a send back that stops after the old copy was
/// kept (step 6) and before the rows (step 8) goes on at the next start
/// from its step: the old copy is not kept a second time, nothing of it is
/// lost, and the workspace ends `READY`.
#[tokio::test(flavor = "multi_thread")]
async fn e809c_crash_between_old_copy_and_rows() {
    let mut two = Two::new().await;
    let (workspace, _, _, _) = first_move(&two).await;
    let id = workspace.workspace_id.clone();
    write(&two.source.folder(&id).join("late.txt"), "late\n");
    write(&two.target.folder(&id).join("README.md"), "# test\n\nedited on B\n");
    // A commit on B, so the send back must move A's branch at step 7 (with
    // no commit, A's branch is already at the head and step 7 writes
    // nothing: lead, 18 Nov, from the builder of E809c).
    let b = two.target.folder(&id);
    write(&b.join("from-b.txt"), "committed on B\n");
    git(&b, &["add", "from-b.txt"]);
    git(&b, &["commit", "-q", "-m", "on B"]);
    // Step 7 of the send back cannot move the branch on A while git holds
    // its lock file: the send back stops right after step 6.
    let main = two.source.main("alpha");
    let lock = git(&main, &["rev-parse", "--git-common-dir"]);
    let lock = main.join(lock.trim()).join(format!("refs/heads/{}.lock", workspace.branch));
    write(&lock, "");
    let (back, _) = opened(&two.target, &two.source, &id, &[], "").await;
    let _ = refused("the send back with the branch locked", in_finish(&two.source, &back.move_id).await);
    let stopped = row(&two.source, &id).expect("the row");
    assert_eq!(stopped.state, WorkspaceState::Moving as i32, "{stopped:?}");
    assert_eq!(stopped.step, WorkspaceStep::MoveIn as i32, "{stopped:?}");
    assert_eq!(e809_world::intent_steps(&two.source, "move_in", &id), vec![7], "past the old copy");
    let kept_before = old_copy_checkpoint(&two.source, &id);
    let old_copy = move_folder(&two.source, &back.move_id).join("old-copy");
    let files_before = files_under(&old_copy);
    assert!(!files_before.is_empty(), "the old copy was kept");

    // As if the engine had been killed there.
    std::fs::remove_file(&lock).expect("the lock is gone");
    e809_world::clear_error(&two.source, &id);
    two.source.restart(false).await;
    let now = settled(&two.source, &id, WorkspaceState::Ready).await;
    assert_eq!(now.came_from_host_id, host_id(&two.target));
    assert_eq!(
        old_copy_checkpoint(&two.source, &id).n,
        kept_before.n,
        "one checkpoint of the old copy"
    );
    assert_eq!(files_under(&old_copy), files_before, "old-copy/ as step 6 left it");
    assert_eq!(
        std::fs::read_to_string(two.source.folder(&id).join("README.md")).expect("README"),
        "# test\n\nedited on B\n"
    );
    assert_eq!(file_in_commit(&main, &kept_before.commit_id, "late.txt").as_deref(), Some("late\n"));
}

/// 7.8 step 5: the old port block of the `MOVED` row is free while it is
/// moved; when another workspace took it, the row gets no block first and a
/// new one at step 11.
#[tokio::test(flavor = "multi_thread")]
async fn e809c_send_back_port_taken() {
    let two = Two::new().await;
    let (workspace, _, _, here) = first_move(&two).await;
    let id = workspace.workspace_id.clone();
    let old_block = workspace.port_base;
    assert_ne!(old_block, 0);
    assert_eq!(here.state, WorkspaceState::Moved as i32);
    // A new workspace of the project on A takes the block that is free now.
    let other = two.source.workspace(&here.project_id).await;
    assert_eq!(other.port_base, old_block, "the block of a MOVED row is free (7.8)");

    let (_, back_on_a, _) = move_with(&two.target, &two.source, &id, &[], "").await;
    assert_eq!(back_on_a.state, WorkspaceState::Ready as i32);
    assert_ne!(back_on_a.port_base, 0, "a block again (step 11)");
    assert_ne!(back_on_a.port_base, other.port_base, "never the block of another workspace");
    let other_now = row(&two.source, &other.workspace_id).expect("the other workspace");
    assert_eq!(other_now.port_base, old_block, "the other workspace keeps its block");
}

/// 7.7 `BRANCH` and 7.8 step 4 (round 2, finding 42): after "Remove the old
/// copy" on A (the row and the worktree gone, the branch kept, CONTRACTS-6.md
/// 7.6), a send back to A takes the project that the owner chose, and
/// moves the branch that was left behind to the moved head, which holds it.
#[tokio::test(flavor = "multi_thread")]
async fn e809c_send_back_after_old_copy_removed() {
    let two = Two::new().await;
    let (workspace, _, _, here) = first_move(&two).await;
    let id = workspace.workspace_id.clone();
    let main_a = two.source.main("alpha");
    let left_tip = commit_of(&main_a, &format!("refs/heads/{}", workspace.branch)).expect("the branch on A");
    // "Remove the old copy" as it leaves A: the worktree and the rows go,
    // the branch stays. (Card E809d does it with `delete_workspace`; here
    // the test leaves A in that state by hand.)
    let a = two.source.folder(&id);
    git(&main_a, &["worktree", "remove", "--force", a.to_str().expect("utf-8")]);
    git(&main_a, &["worktree", "prune"]);
    for name in e809_world::refs_under(&main_a, &format!("refs/pitwall/cp/{id}/")) {
        git(&main_a, &["update-ref", "-d", &name]);
    }
    {
        let store = two.source.store.lock().expect("lock");
        let intent = store.open_intent("delete", &id, 5_000).expect("an intent");
        store.delete_workspace_rows(&id, &intent, 6_000).expect("the rows go");
    }
    assert!(row(&two.source, &id).is_none());
    // On B, a commit on the branch: the head moves ahead of what A kept.
    let b = two.target.folder(&id);
    write(&b.join("from-b.txt"), "committed on B\n");
    git(&b, &["add", "from-b.txt"]);
    git(&b, &["commit", "-q", "-m", "on B"]);
    let head_b = git(&b, &["rev-parse", "HEAD"]).trim().to_string();

    let (_, back_on_a, _) = move_with(&two.target, &two.source, &id, &[], &here.project_id).await;
    assert_eq!(back_on_a.state, WorkspaceState::Ready as i32);
    assert_eq!(back_on_a.project_id, here.project_id, "the project that the owner chose");
    assert_eq!(back_on_a.came_from_host_id, host_id(&two.target));
    let tip = commit_of(&main_a, &format!("refs/heads/{}", workspace.branch)).expect("the branch");
    assert_eq!(tip, head_b, "the branch moved to the moved head");
    assert_eq!(
        git(&main_a, &["merge-base", "--is-ancestor", &left_tip, &tip]),
        "",
        "the old tip is in it: nothing lost"
    );
    assert_eq!(
        std::fs::read_to_string(a.join("from-b.txt")).expect("the work of B"),
        "committed on B\n"
    );
}
