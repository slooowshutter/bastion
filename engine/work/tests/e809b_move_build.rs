//! Acceptance tests of card E809b: `move_in_finish` on the target, steps 7
//! to 14 (CONTRACTS-8.md 7.8), and the whole path of 7.1 with two real
//! engines in one test, the test as the app (`common::move_world`). Every
//! test here is a first move: a send back (step 6, the old copy) is card
//! E809c's.

mod common;
mod e809_world;

use std::os::unix::fs::PermissionsExt;
use std::time::Duration;

use pitwall_protocol::pb;
use pitwall_protocol::pb::command::Body;
use pitwall_protocol::pb::command_result::Result as Outcome;
use pitwall_protocol::pb::{ErrorCode, WorkspaceState, WorkspaceStep};
use pitwall_store::MoveRowState;

use common::archive_world::{BIG, big_file, status};
use common::move_world::{
    PERSONAL, Two, begin, carry, head_of, host_id, in_finish, move_folder, ok, out_finish, prepare, preview, refused,
};
use common::{git, write};
use e809_world::{commit_of, files_under, first_move, move_row, move_with, opened, project_at, refs_under, row, settled, work};

/// 7.8 steps 7, 9, 14: the workspace is `READY` on its branch in a
/// worktree of its own, the move ref is gone, the move row is finished,
/// and nothing of the move is left in `state/moves/`.
#[tokio::test(flavor = "multi_thread")]
async fn e809b_first_move_ready_on_branch() {
    let two = Two::new().await;
    let (workspace, manifest, there, _) = first_move(&two).await;
    let id = &workspace.workspace_id;
    assert_eq!(there.state, WorkspaceState::Ready as i32, "{there:?}");
    assert!(there.move_id.is_empty() && there.error.is_none(), "{there:?}");
    assert_eq!(there.name, workspace.name);
    assert_eq!(there.branch, workspace.branch);
    assert_eq!(there.start_ref, workspace.start_ref);
    assert_eq!(there.created_ms, workspace.created_ms, "the columns of rows.json (7.8 step 8)");
    assert_eq!(there.came_from_host_id, host_id(&two.source));
    assert_ne!(there.port_base, 0, "a port block (step 11)");

    let folder = two.target.folder(id);
    assert_eq!(git(&folder, &["symbolic-ref", "--short", "HEAD"]).trim(), workspace.branch);
    let main = two.target.main("alpha");
    let listed = e809_world::worktrees(&main);
    assert!(
        listed.contains(&folder.to_string_lossy().into_owned()),
        "a worktree of the project: {listed:?}"
    );
    assert_eq!(
        commit_of(&main, &format!("refs/heads/{}", workspace.branch)).as_deref(),
        Some(manifest.head_commit.as_str()),
        "the branch at the moved head (step 7)"
    );
    assert!(refs_under(&main, "refs/pitwall/move/").is_empty(), "the move ref is gone");
    assert_eq!(move_row(&two.target, &manifest.move_id).state, MoveRowState::Finished);
    assert!(
        e809_world::intent_steps(&two.target, "move_in", id).is_empty(),
        "the intent is closed"
    );
    assert!(
        !move_folder(&two.target, &manifest.move_id).exists(),
        "nothing kept: no old copy, no kept shared folder"
    );
    // The checkpoints travelled: the rows and their refs.
    let rows = e809_world::checkpoints(&two.target, id);
    assert!(
        rows.iter()
            .any(|row| row.n == manifest.checkpoint_n && row.kind == pb::CheckpointKind::BeforeMove)
    );
    for checkpoint in &rows {
        assert_eq!(
            commit_of(&main, &format!("refs/pitwall/cp/{id}/{}", checkpoint.n)).as_deref(),
            Some(checkpoint.commit_id.as_str()),
            "checkpoint {}",
            checkpoint.n
        );
    }
}

/// 7.8 steps 10 and 11: the work is back on the target as uncommitted,
/// unstaged work (the checkpoint of the move), with the files of the
/// package (the copy list, `.context/`, a file too large for a checkpoint)
/// and their modes; what stays in the old copy (ignored files, nested
/// repositories) is not there.
#[tokio::test(flavor = "multi_thread")]
async fn e809b_work_back_uncommitted() {
    let two = Two::new().await;
    let project = two.source.project("alpha", r#"{"copyList": [".env*"]}"#).await;
    let workspace = two.source.workspace(&project.project_id).await;
    let id = workspace.workspace_id.clone();
    let from = two.source.folder(&id);
    write(&from.join("README.md"), "# test\n\nchanged, not staged\n");
    write(&from.join("staged.txt"), "new and staged\n");
    git(&from, &["add", "staged.txt"]);
    write(&from.join("notes/todo.txt"), "untracked\n");
    write(&from.join("tool.sh"), "#!/bin/sh\necho tool\n");
    std::fs::set_permissions(from.join("tool.sh"), std::fs::Permissions::from_mode(0o755)).expect("mode");
    write(&from.join(".env"), "SECRET=2\n");
    big_file(&from.join("big.bin"));
    write(&from.join("top.log"), "an ignored log\n");
    write(&from.join(".context/plan.md"), "the plan\n");
    write(&from.join("nested/n.txt"), "a repository of its own\n");
    git(&from.join("nested"), &["init", "-q", "-b", "main"]);
    let before: Vec<String> = status(&from).into_iter().filter(|line| !line.contains("nested")).collect();

    let (_, there, _) = move_with(&two.source, &two.target, &id, &[], "").await;
    assert_eq!(there.state, WorkspaceState::Ready as i32);
    let to = two.target.folder(&id);
    assert_eq!(status(&to), before, "the same work, not staged");
    let text = |path: &str| std::fs::read_to_string(to.join(path)).unwrap_or_else(|error| panic!("{path}: {error}"));
    assert_eq!(text("README.md"), "# test\n\nchanged, not staged\n");
    assert_eq!(text("staged.txt"), "new and staged\n");
    assert_eq!(text("notes/todo.txt"), "untracked\n");
    assert_eq!(
        text(".env"),
        "SECRET=2\n",
        "the copy of the workspace, not the one of the main folder"
    );
    assert_eq!(text(".context/plan.md"), "the plan\n");
    let mode = std::fs::metadata(to.join("tool.sh")).expect("tool.sh").permissions().mode() & 0o777;
    assert_eq!(mode, 0o755, "the mode travels");
    assert_eq!(
        std::fs::metadata(to.join("big.bin")).expect("big.bin").len(),
        BIG,
        "a file too large for a checkpoint travels in worktree.pack"
    );
    assert!(!to.join("top.log").exists(), "an ignored file stays in the old copy");
    assert!(!to.join("nested").exists(), "a nested repository stays in the old copy");
}

/// 7.8 step 11: a shared folder of the package goes into the main folder of
/// the target when it has none there.
#[tokio::test(flavor = "multi_thread")]
async fn e809b_shared_into_empty_main() {
    let two = Two::new().await;
    let project = two.source.project("alpha", r#"{"sharedFolders": ["data"]}"#).await;
    write(&two.source.main("alpha").join("data/shared.txt"), "shared by every workspace\n");
    let workspace = two.source.workspace(&project.project_id).await;
    let id = workspace.workspace_id.clone();
    let (manifest, there, _) = move_with(&two.source, &two.target, &id, &["data"], "").await;
    assert_eq!(there.state, WorkspaceState::Ready as i32);
    let main = two.target.main("alpha");
    assert_eq!(
        std::fs::read_to_string(main.join("data/shared.txt")).expect("in the main folder"),
        "shared by every workspace\n"
    );
    assert!(!move_folder(&two.target, &manifest.move_id).join("kept-shared").exists());
    // The workspace links it, as every workspace of the project does.
    let link = two.target.folder(&id).join("data");
    assert!(std::fs::symlink_metadata(&link).expect("the shared link").file_type().is_symlink());
}

/// 7.8 step 11: a shared folder of the package never goes into a folder
/// that other workspaces of the target use: it is kept in
/// `state/moves/<move_id>/kept-shared/<entry>`, and stays after the move.
#[tokio::test(flavor = "multi_thread")]
async fn e809b_shared_kept_aside() {
    let two = Two::new().await;
    let project = two.source.project("alpha", r#"{"sharedFolders": ["data"]}"#).await;
    write(&two.source.main("alpha").join("data/shared.txt"), "shared on the source\n");
    let workspace = two.source.workspace(&project.project_id).await;
    let id = workspace.workspace_id.clone();
    // The target holds the project already, with its own `data`.
    let origin = two.source.origin("alpha");
    git(
        &two.target.top.join("home/Code"),
        &["clone", "-q", origin.to_str().expect("utf-8"), "alpha"],
    );
    let main = two.target.main("alpha");
    write(&main.join("data/mine.txt"), "shared on the target\n");
    let chosen = two.target.open(&main).await;

    let (manifest, there, _) = move_with(&two.source, &two.target, &id, &["data"], &chosen.project_id).await;
    assert_eq!(there.state, WorkspaceState::Ready as i32);
    assert_eq!(there.project_id, chosen.project_id);
    assert_eq!(
        files_under(&main.join("data")),
        vec![std::path::PathBuf::from("mine.txt")],
        "the folder of the target is untouched"
    );
    let kept = move_folder(&two.target, &manifest.move_id).join("kept-shared/data/shared.txt");
    assert_eq!(std::fs::read_to_string(&kept).expect("kept aside"), "shared on the source\n");
}

/// 7.8 step 8: the allowances of project config do not travel: the owner
/// allows again on the target (CONTRACTS-5.md 5.10).
#[tokio::test(flavor = "multi_thread")]
async fn e809b_allowances_not_carried() {
    let two = Two::new().await;
    let (_, workspace) = work(&two.source, "").await;
    let id = workspace.workspace_id.clone();
    {
        let store = two.source.store.lock().expect("lock");
        for kind in [pb::AgentKind::Claude, pb::AgentKind::Codex, pb::AgentKind::Acp] {
            store
                .set_config_ok(&id, kind, Some("a digest the owner allowed"))
                .expect("allowed on the source");
        }
    }
    let (_, there, _) = move_with(&two.source, &two.target, &id, &[], "").await;
    assert_eq!(there.state, WorkspaceState::Ready as i32);
    let store = two.target.store.lock().expect("lock");
    for kind in [pb::AgentKind::Claude, pb::AgentKind::Codex, pb::AgentKind::Acp] {
        assert_eq!(store.config_ok(&id, kind).expect("read"), None, "{kind:?}");
    }
}

/// 7.8 step 13: the setup command runs only when the owner approved it on
/// this host. Approved on the source, it is typed and not run on the
/// target.
#[tokio::test(flavor = "multi_thread")]
async fn e809b_setup_only_when_approved_here() {
    let two = Two::new().await;
    let project = two.source.project("alpha", r#"{"setupCommand": "echo ran > setup.out"}"#).await;
    let approve = Body::UpdateProject(pb::UpdateProject {
        project_id: project.project_id.clone(),
        name: "alpha".into(),
        organization_id: project.organization_id.clone(),
        settings: project.settings.clone(),
        branch_prefix: two.source.row(&project.project_id).branch_prefix,
        approve_setup: true,
    });
    match two.source.run(approve).await {
        Ok(Outcome::Project(saved)) => assert!(saved.setup_approved),
        other => panic!("the approval on the source: {other:?}"),
    }
    let workspace = two.source.workspace(&project.project_id).await;
    let id = workspace.workspace_id.clone();
    let ran = two.source.folder(&id).join("setup.out");
    let deadline = std::time::Instant::now() + common::engine_world::PATIENCE;
    while !ran.exists() {
        assert!(std::time::Instant::now() < deadline, "the setup never ran on the source");
        tokio::time::sleep(Duration::from_millis(30)).await;
    }
    tokio::time::sleep(Duration::from_millis(300)).await;
    std::fs::remove_file(&ran).expect("the test removes what the source ran");

    let (_, there, _) = move_with(&two.source, &two.target, &id, &[], "").await;
    assert_eq!(there.state, WorkspaceState::Ready as i32);
    assert!(!there.setup_terminal_id.is_empty(), "the setup command waits in its terminal");
    tokio::time::sleep(Duration::from_millis(800)).await;
    assert!(
        !two.target.folder(&id).join("setup.out").exists(),
        "a command approved on another host ran on the target"
    );
}

/// 7.8: a step from 5 on that fails leaves `MOVING`, step `MOVE_IN`, with
/// the error; `move_in_finish` sent again goes on from that step.
#[tokio::test(flavor = "multi_thread")]
async fn e809b_resend_goes_on_from_the_failed_step() {
    let two = Two::new().await;
    let (_, workspace) = work(&two.source, "").await;
    let id = workspace.workspace_id.clone();
    let (manifest, _) = opened(&two.source, &two.target, &id, &[], "").await;
    // Something of the owner where the worktree goes: step 9 refuses it.
    let folder = two.target.folder(&id);
    write(&folder.join("in-the-way.txt"), "of the owner\n");

    let error = refused(
        "finish into a folder that is there",
        in_finish(&two.target, &manifest.move_id).await,
    );
    assert_eq!(error.code, ErrorCode::FailedPrecondition as i32, "{error:?}");
    assert!(
        error.message.contains("is there already"),
        "the text of CONTRACTS-6.md 7.5 step 2: {}",
        error.message
    );
    let stopped = row(&two.target, &id).expect("the row of step 5");
    assert_eq!(stopped.state, WorkspaceState::Moving as i32, "{stopped:?}");
    assert_eq!(stopped.step, WorkspaceStep::MoveIn as i32, "{stopped:?}");
    assert!(stopped.error.is_some(), "the error is on the row: {stopped:?}");
    assert_eq!(
        e809_world::intent_steps(&two.target, "move_in", &id),
        vec![9],
        "the intent holds step 9"
    );
    assert_eq!(
        std::fs::read_to_string(folder.join("in-the-way.txt")).expect("kept"),
        "of the owner\n"
    );

    std::fs::remove_dir_all(&folder).expect("the owner moves it away");
    let there = ok("move_in_finish again", in_finish(&two.target, &manifest.move_id).await);
    assert_eq!(there.state, WorkspaceState::Ready as i32, "{there:?}");
    assert!(there.error.is_none());
    assert_eq!(
        std::fs::read_to_string(folder.join("README.md")).expect("the work"),
        "# test\n\nchanged on the source, not staged\n"
    );
}

/// 7.10: an intent `move_in` from step 5 on that a start finds goes on by
/// itself, as a restore does, to `READY`.
#[tokio::test(flavor = "multi_thread")]
async fn e809b_crash_goes_on_at_start() {
    let mut two = Two::new().await;
    let (_, workspace) = work(&two.source, "").await;
    let id = workspace.workspace_id.clone();
    let (manifest, _) = opened(&two.source, &two.target, &id, &[], "").await;
    let folder = two.target.folder(&id);
    write(&folder.join("in-the-way.txt"), "of the owner\n");
    let _ = refused(
        "finish into a folder that is there",
        in_finish(&two.target, &manifest.move_id).await,
    );
    assert_eq!(e809_world::intent_steps(&two.target, "move_in", &id), vec![9]);
    // As if the engine had been killed in step 9, not stopped by it.
    std::fs::remove_dir_all(&folder).expect("gone");
    e809_world::clear_error(&two.target, &id);
    two.target.restart(false).await;

    let there = settled(&two.target, &id, WorkspaceState::Ready).await;
    assert!(there.move_id.is_empty(), "{there:?}");
    assert_eq!(move_row(&two.target, &manifest.move_id).state, MoveRowState::Finished);
    assert!(e809_world::intent_steps(&two.target, "move_in", &id).is_empty());
    assert_eq!(
        std::fs::read_to_string(folder.join("README.md")).expect("the work"),
        "# test\n\nchanged on the source, not staged\n"
    );
}

/// 7.1 and 16.1: the proof of the path of a move with two real engines in
/// one process, the test as the app: the preview and the check-only begin,
/// prepare (the source `MOVING`), begin, every byte carried one chunk at a
/// time, the finish on the target (`READY`), then the finish on the source
/// (`MOVED`, its worktree kept as the old copy).
#[tokio::test(flavor = "multi_thread")]
async fn e809b_full_two_engine_move() {
    let two = Two::new().await;
    let (_, workspace) = work(&two.source, "").await;
    let id = workspace.workspace_id.clone();
    let from = two.source.folder(&id);

    let seen = ok("preview_move", preview(&two.source, &id).await);
    let head = head_of(&seen);
    assert_eq!(head.workspace_id, id);
    assert!(head.move_id.is_empty() && head.files.is_empty(), "a head: {head:?}");
    let checked = ok("check only", begin(&two.target, &head, PERSONAL, "", true).await);
    assert!(checked.lacks.is_empty() && checked.move_id.is_empty(), "{checked:?}");
    assert!(row(&two.target, &id).is_none(), "check_only stores nothing");

    let manifest = ok("prepare", prepare(&two.source, &id, &host_id(&two.target), &[], false).await);
    let moving = row(&two.source, &id).expect("the source row");
    assert_eq!(moving.state, WorkspaceState::Moving as i32);
    assert_eq!(moving.move_id, manifest.move_id);
    let opened = ok("begin", begin(&two.target, &manifest, PERSONAL, "", false).await);
    assert_eq!(opened.move_id, manifest.move_id);
    assert!(opened.files.iter().all(|file| file.received == 0), "{opened:?}");
    ok("carry", carry(&two.source, &two.target, &manifest, &opened).await);

    let there = ok("move_in_finish", in_finish(&two.target, &manifest.move_id).await);
    assert_eq!(there.state, WorkspaceState::Ready as i32);
    let here = ok("move_out_finish", out_finish(&two.source, &manifest.move_id).await);
    assert_eq!(here.state, WorkspaceState::Moved as i32);
    assert_eq!(here.moved_to_host_id, host_id(&two.target));
    assert!(here.moved_ms > 0);
    assert_eq!(there.came_from_host_id, host_id(&two.source));
    // One workspace ID on both hosts; the old copy stays on the source.
    assert_eq!(there.workspace_id, here.workspace_id);
    assert!(from.join("README.md").exists(), "the old copy stays");
    let to = two.target.folder(&id);
    for path in ["README.md", "notes.txt", ".context/plan.md"] {
        assert_eq!(
            std::fs::read(from.join(path)).expect("source"),
            std::fs::read(to.join(path)).expect("target"),
            "{path}"
        );
    }
    assert!(project_at(&two.target, &two.target.main("alpha")).is_some());
}
