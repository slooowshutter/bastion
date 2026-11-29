//! Acceptance tests of card E809a: `move_in_finish` on the target, steps 1
//! to 5 (CONTRACTS-8.md 7.8), and the start rules of an intent `move_in`
//! (7.10). Two real engines, the test as the app (`common::move_world`).
//!
//! After step 5 the finish goes on in `move_build` (card E809b). These
//! tests hold before and after that card: they look at what steps 1 to 5
//! wrote, and take either the answer of the whole finish or the
//! `not_built` of E809b (`e809_world::finish_through_step_5`).

mod common;
mod e809_world;

use bastion_core::limits::MOVE_DISK_SPARE_BYTES;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::{ErrorCode, MoveState, WorkspaceState, WorkspaceStep};
use bastion_store::{ChatRow, GitLoginRow, MoveRowState};
use prost::Message;

use common::engine_world::EngineWorld;
use common::move_world::{PERSONAL, Two, assert_error, begin, host_id, in_finish, move_folder, refused};
use common::{git, write};
use e809_world::{finish_through_step_5, opened, project_at, row, work};

/// The step-5 row of a first move: `MOVING`, step `MOVE_IN`, the move, the
/// source, the project of step 3; or, when card E809b is built and the
/// finish ran to its end, `READY` with the same source and project.
fn assert_step_5_row(
    target: &EngineWorld,
    workspace_id: &str,
    move_id: &str,
    source_host: &str,
    project_id: &str,
    whole: Option<&pb::Workspace>,
) {
    let now = row(target, workspace_id).expect("step 5 wrote the workspace row");
    assert_eq!(now.came_from_host_id, source_host, "came_from_host_id: {now:?}");
    assert_eq!(now.project_id, project_id, "the project of step 3: {now:?}");
    match whole {
        None => {
            assert_eq!(now.state, WorkspaceState::Moving as i32, "{now:?}");
            assert_eq!(now.step, WorkspaceStep::MoveIn as i32, "{now:?}");
            assert_eq!(now.move_id, move_id, "{now:?}");
        }
        Some(answered) => {
            assert_eq!(answered.workspace_id, workspace_id);
            assert_eq!(now.state, WorkspaceState::Ready as i32, "{now:?}");
            assert!(now.move_id.is_empty(), "{now:?}");
        }
    }
}

/// 7.8 step 5 and 7.7 (no origin): the first `move_in_finish` of a move
/// makes the project from the bundle and writes the workspace row before
/// anything else of the workspace.
#[tokio::test(flavor = "multi_thread")]
async fn e809a_row_from_step_5() {
    let two = Two::new().await;
    let (_, workspace) = work(&two.source, "").await;
    let id = workspace.workspace_id.clone();
    let (manifest, status) = opened(&two.source, &two.target, &id, &[], "").await;
    assert!(!status.will_clone && !status.replaces_old_copy, "{status:?}");
    assert!(row(&two.target, &id).is_none(), "no workspace row before move_in_finish");

    let whole = finish_through_step_5(&two.target, &manifest.move_id).await;
    let project = project_at(&two.target, &two.target.main("alpha")).expect("the project of step 3");
    assert_step_5_row(
        &two.target,
        &id,
        &manifest.move_id,
        &host_id(&two.source),
        &project.project_id,
        whole.as_ref(),
    );
    // The port block of the row: a new workspace here gets one.
    let now = row(&two.target, &id).expect("the row");
    assert_eq!(now.name, workspace.name, "{now:?}");
}

/// 7.7 and 7.8 step 3, with no origin: `git clone --branch <base branch>
/// <bundle>`, then `git remote remove origin`; the project row as
/// `open_project` makes it, in the projects folder of the target.
#[tokio::test(flavor = "multi_thread")]
async fn e809a_no_origin_from_bundle() {
    let two = Two::new().await;
    let (_, workspace) = work(&two.source, "").await;
    let id = workspace.workspace_id.clone();
    let source_main_head = git(&two.source.main("alpha"), &["rev-parse", "refs/heads/main"]);
    let (manifest, _) = opened(&two.source, &two.target, &id, &[], "").await;
    assert!(
        manifest.origin_url.is_empty(),
        "the origin of the source is a path of its host: {manifest:?}"
    );
    let whole = finish_through_step_5(&two.target, &manifest.move_id).await;

    let main = two.target.main("alpha");
    let project = project_at(&two.target, &main).expect("a project made from the bundle");
    assert_eq!(project.kind, pb::ProjectKind::Git);
    assert_eq!(project.name, "alpha");
    assert_eq!(project.organization_id, PERSONAL, "organization_id of move_in_begin (8.2)");
    assert!(git(&main, &["remote"]).trim().is_empty(), "no remote left: the bundle is no origin");
    assert_eq!(
        git(&main, &["rev-parse", "refs/heads/main"]),
        source_main_head,
        "the base branch of the bundle"
    );
    assert_step_5_row(
        &two.target,
        &id,
        &manifest.move_id,
        &host_id(&two.source),
        &project.project_id,
        whole.as_ref(),
    );
}

/// 7.7 and 7.8 step 3, with a GitHub origin that this host does not have:
/// `will_clone`, then a clone with the login of the organization
/// (`clone_project`, a `gh` that clones from a folder of the disk).
#[tokio::test(flavor = "multi_thread")]
async fn e809a_clone_when_missing() {
    let source = EngineWorld::new("exit 0").await;
    let (_, workspace) = work(&source, "").await;
    let id = workspace.workspace_id.clone();
    // The repository that GitHub would hold: the origin of the source.
    let remote = source.origin("alpha");
    let log = source.top.join("target-gh.log");
    let gh = format!(
        r#"echo "$*" >> "{log}"
case "$1 $2" in
  "auth status") echo "github.com: Logged in to github.com account acme-bot (keyring)"; exit 0 ;;
  "repo clone") git clone -q "{remote}" "$4" ;;
  *) exit 0 ;;
esac"#,
        log = log.display(),
        remote = remote.display()
    );
    let target = EngineWorld::new(&gh).await;
    // The organization of the target has a GitHub login that works.
    let login = new_id();
    {
        let store = target.store.lock().expect("lock");
        store
            .insert_git_login(&GitLoginRow {
                git_login_id: login.clone(),
                name: "acme".into(),
                created_ms: 1_000,
            })
            .expect("a login");
        let mut personal = store.organization(PERSONAL).expect("read").expect("Personal");
        personal.git_login_id = login.clone();
        store.update_organization(&personal).expect("the login of Personal");
    }
    std::fs::create_dir_all(e809_world::paths(&target).gh_login(&login)).expect("the folder of the login");
    let two = Two { source, target };

    // The workspace of a project whose origin is on GitHub: the app carries
    // the manifest as the source made it, with that origin. (The source of
    // this test has its origin on the disk, so the test writes it.)
    let seen = common::move_world::ok("preview_move", common::move_world::preview(&two.source, &id).await);
    let mut head = common::move_world::head_of(&seen);
    head.origin_url = "https://github.com/acme/alpha.git".into();
    let checked = common::move_world::ok("check only", begin(&two.target, &head, PERSONAL, "", true).await);
    assert!(checked.lacks.is_empty(), "{:?}", checked.lacks);
    assert!(
        checked.will_clone,
        "a GitHub origin that no project here has is cloned: {checked:?}"
    );
    let mut manifest = common::move_world::ok(
        "move_out_prepare",
        common::move_world::prepare(&two.source, &id, &host_id(&two.target), &[], false).await,
    );
    manifest.origin_url = head.origin_url.clone();
    let status = common::move_world::ok("move_in_begin", begin(&two.target, &manifest, PERSONAL, "", false).await);
    assert!(status.will_clone, "{status:?}");
    common::move_world::ok(
        "carry",
        common::move_world::carry(&two.source, &two.target, &manifest, &status).await,
    );
    let whole = finish_through_step_5(&two.target, &manifest.move_id).await;

    let main = two.target.main("alpha");
    let project = project_at(&two.target, &main).expect("the clone is a project of the target");
    assert_eq!(project.organization_id, PERSONAL);
    let calls = std::fs::read_to_string(&log).expect("gh ran");
    assert!(calls.lines().any(|line| line.starts_with("repo clone ")), "{calls}");
    assert!(main.join(".git").exists(), "the clone is in the projects folder");
    assert_step_5_row(
        &two.target,
        &id,
        &manifest.move_id,
        &host_id(&two.source),
        &project.project_id,
        whole.as_ref(),
    );
}

/// 7.8 step 1: the lacks run again before step 5. Here the folder that the
/// bundle would make appeared after `move_in_begin`: the lack `PROJECT`
/// with its text, nothing written; once it is gone, the finish goes on.
#[tokio::test(flavor = "multi_thread")]
async fn e809a_lacks_again_at_finish() {
    let two = Two::new().await;
    let (_, workspace) = work(&two.source, "").await;
    let id = workspace.workspace_id.clone();
    let (manifest, _) = opened(&two.source, &two.target, &id, &[], "").await;
    let main = two.target.main("alpha");
    write(&main.join("mine.txt"), "a folder of the owner\n");

    let error = refused("finish with a lack", in_finish(&two.target, &manifest.move_id).await);
    assert_eq!(error.code, ErrorCode::FailedPrecondition as i32, "{error:?}");
    assert!(
        error.message.starts_with("A folder alpha is in the projects folder of ")
            && error.message.ends_with(": choose its project, or move it away."),
        "the text of the lack PROJECT (7.7): {}",
        error.message
    );
    assert!(row(&two.target, &id).is_none(), "no workspace row before step 5");
    assert!(project_at(&two.target, &main).is_none(), "no project made");
    assert_eq!(
        std::fs::read_to_string(main.join("mine.txt")).expect("kept"),
        "a folder of the owner\n"
    );
    assert_eq!(e809_world::move_row(&two.target, &manifest.move_id).state, MoveRowState::Open);

    std::fs::remove_dir_all(&main).expect("the owner moves it away");
    let whole = finish_through_step_5(&two.target, &manifest.move_id).await;
    let project = project_at(&two.target, &main).expect("the project of step 3");
    assert_step_5_row(
        &two.target,
        &id,
        &manifest.move_id,
        &host_id(&two.source),
        &project.project_id,
        whole.as_ref(),
    );
}

/// 7.8 step 1: at finish the lack `DISK` asks for 2 × `manifest.bytes` +
/// `MOVE_DISK_SPARE_BYTES` (the package is on the disk already), not the 3
/// × of `move_in_begin`. The test writes `bytes` of the stored manifest
/// (what `DISK` counts) between the two calls: the volume cannot be filled.
#[tokio::test(flavor = "multi_thread")]
async fn e809a_disk_counts_what_is_left() {
    let two = Two::new().await;
    let (_, workspace) = work(&two.source, "").await;
    let id = workspace.workspace_id.clone();
    let (manifest, status) = opened(&two.source, &two.target, &id, &[], "").await;
    let free = status.free_bytes;
    assert!(free > MOVE_DISK_SPARE_BYTES, "the volume of the test has {free} bytes free");
    let room = free - MOVE_DISK_SPARE_BYTES;
    let stored = |bytes: u64| {
        let mut changed = manifest.clone();
        changed.bytes = bytes;
        let store = two.target.store.lock().expect("lock");
        store
            .set_move_manifest(&manifest.move_id, &changed.encode_to_vec())
            .expect("the stored manifest");
    };

    // Twice the package does not fit: refused, with the text of 7.7.
    stored(room / 3 * 2);
    let error = refused(
        "finish without room for twice the package",
        in_finish(&two.target, &manifest.move_id).await,
    );
    assert_eq!(error.code, ErrorCode::FailedPrecondition as i32, "{error:?}");
    assert!(
        error.message.ends_with(" GB free for this move."),
        "the text of the lack DISK: {}",
        error.message
    );
    assert!(row(&two.target, &id).is_none(), "nothing written before step 5");

    // Twice fits, three times would not: the finish goes on.
    stored(room / 5 * 2);
    let whole = finish_through_step_5(&two.target, &manifest.move_id).await;
    let project = project_at(&two.target, &two.target.main("alpha")).expect("the project");
    assert_step_5_row(
        &two.target,
        &id,
        &manifest.move_id,
        &host_id(&two.source),
        &project.project_id,
        whole.as_ref(),
    );
}

/// 7.8 step 1: a file whose bytes differ from its `sha256` is cut to 0
/// bytes and the answer says so; the app sends it again from 0, and then
/// the finish goes on.
#[tokio::test(flavor = "multi_thread")]
async fn e809a_damaged_file_sent_again() {
    let two = Two::new().await;
    let (_, workspace) = work(&two.source, "").await;
    let id = workspace.workspace_id.clone();
    let (manifest, _) = opened(&two.source, &two.target, &id, &[], "").await;
    let bundle = move_folder(&two.target, &manifest.move_id).join("repo.bundle");
    let mut bytes = std::fs::read(&bundle).expect("the bundle arrived");
    let last = bytes.len() - 1;
    bytes[last] ^= 0xff;
    std::fs::write(&bundle, &bytes).expect("one byte changed on the way");

    let error = refused("finish with a damaged file", in_finish(&two.target, &manifest.move_id).await);
    assert_error(
        &error,
        ErrorCode::FailedPrecondition,
        "a file of the package was damaged on the way: it is sent again",
    );
    assert_eq!(std::fs::metadata(&bundle).expect("still there").len(), 0, "cut to 0 bytes");
    assert!(row(&two.target, &id).is_none(), "nothing written before step 5");

    // The app asks where each file stands, and sends that one again.
    let again = common::move_world::ok("move_in_begin again", begin(&two.target, &manifest, PERSONAL, "", false).await);
    assert_eq!(again.state, MoveState::Open as i32, "{again:?}");
    let held = again.files.iter().find(|file| file.name == "repo.bundle").expect("listed");
    assert_eq!(held.received, 0);
    common::move_world::ok(
        "carry again",
        common::move_world::carry(&two.source, &two.target, &manifest, &again).await,
    );
    let whole = finish_through_step_5(&two.target, &manifest.move_id).await;
    let project = project_at(&two.target, &two.target.main("alpha")).expect("the project");
    assert_step_5_row(
        &two.target,
        &id,
        &manifest.move_id,
        &host_id(&two.source),
        &project.project_id,
        whole.as_ref(),
    );
}

/// 7.8: a file that is not complete refuses the finish, and nothing is
/// checked or written.
#[tokio::test(flavor = "multi_thread")]
async fn e809a_incomplete_package_refused() {
    let two = Two::new().await;
    let (_, workspace) = work(&two.source, "").await;
    let id = workspace.workspace_id.clone();
    let seen = common::move_world::ok("preview", common::move_world::preview(&two.source, &id).await);
    let checked = common::move_world::ok(
        "check",
        begin(&two.target, &common::move_world::head_of(&seen), PERSONAL, "", true).await,
    );
    assert!(checked.lacks.is_empty(), "{:?}", checked.lacks);
    let manifest = common::move_world::ok(
        "prepare",
        common::move_world::prepare(&two.source, &id, &host_id(&two.target), &[], false).await,
    );
    let _ = common::move_world::ok("begin", begin(&two.target, &manifest, PERSONAL, "", false).await);
    // Nothing carried yet.
    let error = refused("finish of an empty package", in_finish(&two.target, &manifest.move_id).await);
    assert_error(&error, ErrorCode::FailedPrecondition, "the package is not complete");
    assert!(row(&two.target, &id).is_none());

    let unknown = refused("finish of an unknown move", in_finish(&two.target, &new_id()).await);
    assert_eq!(unknown.code, ErrorCode::NotFound as i32, "{unknown:?}");
}

/// 7.8 step 2: `rows.json` names a chat that is here in another workspace:
/// the package is damaged, and nothing is written.
#[tokio::test(flavor = "multi_thread")]
async fn e809a_foreign_chat_id_refused() {
    let mut two = Two::new().await;
    let (_, workspace) = work(&two.source, "").await;
    let id = workspace.workspace_id.clone();
    // A chat of the workspace on the source, with its journal folder.
    let chat_id = new_id();
    let chat = |workspace_id: &str| ChatRow {
        chat_id: chat_id.clone(),
        workspace_id: workspace_id.to_string(),
        agent: "claude".into(),
        account: "a".into(),
        title: "a chat".into(),
        model: String::new(),
        effort: String::new(),
        native_session_id: String::new(),
        last_seq: 0,
        cuts: 0,
        created_ms: 1_000,
        active_ms: 1_000,
    };
    two.source.store.lock().expect("lock").insert_chat(&chat(&id)).expect("a chat");
    std::fs::create_dir_all(e809_world::paths(&two.source).chat(&chat_id)).expect("its journal folder");
    // The target has the agent of the chat (no lack AGENT), and a chat with
    // the same ID in a workspace of its own.
    write(
        &e809_world::paths(&two.target).settings_file(),
        r#"{"agent_paths": {"claude": "/bin/sh"}}"#,
    );
    let beta = two.target.project("beta", "").await;
    let other = two.target.workspace(&beta.project_id).await;
    two.target
        .store
        .lock()
        .expect("lock")
        .insert_chat(&chat(&other.workspace_id))
        .expect("the chat of the target");
    // Both engines start again, so each reads its chats and its settings.
    two.source.restart(true).await;
    two.target.restart(true).await;

    let (manifest, _) = opened(&two.source, &two.target, &id, &[], "").await;
    assert_eq!(manifest.chat_ids, vec![chat_id.clone()], "{manifest:?}");
    let error = refused("finish with a foreign chat", in_finish(&two.target, &manifest.move_id).await);
    assert_error(&error, ErrorCode::FailedPrecondition, "the package is damaged");
    assert!(row(&two.target, &id).is_none(), "no workspace row");
    let kept = two
        .target
        .store
        .lock()
        .expect("lock")
        .chat(&chat_id)
        .expect("read")
        .expect("the chat");
    assert_eq!(kept.workspace_id, other.workspace_id, "the chat of the target is untouched");
}

/// A target project that the owner chose (`project_id`), with a branch of
/// the name of the moved branch at `tip`.
async fn chosen_project_with_branch(two: &Two, branch: &str, extra_commit: bool) -> pb::Project {
    let main = two.target.main("alpha");
    let origin = two.source.origin("alpha");
    git(
        &two.target.top.join("home/Code"),
        &["clone", "-q", origin.to_str().expect("utf-8"), "alpha"],
    );
    git(&main, &["branch", branch, "main"]);
    if extra_commit {
        git(&main, &["switch", "-q", branch]);
        write(&main.join("only-here.txt"), "a commit that the moved workspace does not have\n");
        git(&main, &["add", "only-here.txt"]);
        git(&main, &["commit", "-q", "-m", "only here"]);
        git(&main, &["switch", "-q", "main"]);
    }
    two.target.open(&main).await
}

/// 7.8 step 4: a branch of that name here whose tip is not an ancestor of
/// the moved head is refused, with its text; nothing is written.
#[tokio::test(flavor = "multi_thread")]
async fn e809a_diverged_branch_refused() {
    let two = Two::new().await;
    let (_, workspace) = work(&two.source, "").await;
    let id = workspace.workspace_id.clone();
    let project = chosen_project_with_branch(&two, &workspace.branch, true).await;
    let main = two.target.main("alpha");
    let tip = git(&main, &["rev-parse", &format!("refs/heads/{}", workspace.branch)]);
    let (manifest, _) = opened(&two.source, &two.target, &id, &[], &project.project_id).await;

    let error = refused("finish with a diverged branch", in_finish(&two.target, &manifest.move_id).await);
    assert_error(
        &error,
        ErrorCode::FailedPrecondition,
        &format!(
            "the branch {} on this host has commits that the moved workspace does not have",
            workspace.branch
        ),
    );
    assert!(row(&two.target, &id).is_none(), "no workspace row before step 5");
    assert_eq!(
        git(&main, &["rev-parse", &format!("refs/heads/{}", workspace.branch)]),
        tip,
        "the branch of the target is untouched"
    );
}

/// 7.8 step 4: a branch of that name here whose tip is an ancestor of the
/// moved head passes: moving it loses nothing.
#[tokio::test(flavor = "multi_thread")]
async fn e809a_ancestor_branch_passes() {
    let two = Two::new().await;
    let (_, workspace) = work(&two.source, "").await;
    let id = workspace.workspace_id.clone();
    // The moved branch is one commit ahead of main.
    let folder = two.source.folder(&id);
    write(&folder.join("committed.txt"), "committed on the source\n");
    git(&folder, &["add", "committed.txt"]);
    git(&folder, &["commit", "-q", "-m", "on the branch"]);
    let project = chosen_project_with_branch(&two, &workspace.branch, false).await;
    let (manifest, _) = opened(&two.source, &two.target, &id, &[], &project.project_id).await;
    assert_eq!(manifest.head_commit, git(&folder, &["rev-parse", "HEAD"]).trim(), "{manifest:?}");

    let whole = finish_through_step_5(&two.target, &manifest.move_id).await;
    assert_step_5_row(
        &two.target,
        &id,
        &manifest.move_id,
        &host_id(&two.source),
        &project.project_id,
        whole.as_ref(),
    );
}

/// 7.10: an intent `move_in` at a step before 5 that a start finds is
/// closed, and the move stays open; the next finish unpacks again.
#[tokio::test(flavor = "multi_thread")]
async fn e809a_crash_before_step_5_leaves_open() {
    let mut two = Two::new().await;
    let (_, workspace) = work(&two.source, "").await;
    let id = workspace.workspace_id.clone();
    let (manifest, _) = opened(&two.source, &two.target, &id, &[], "").await;
    // A finish that was killed in step 2: its intent, and a half unpack.
    e809_world::open_intent(&two.target, "move_in", &id, 2);
    let leftover = move_folder(&two.target, &manifest.move_id).join("unpacked/worktree.pack/half.txt");
    write(&leftover, "half unpacked\n");
    two.target.restart(false).await;

    assert!(
        e809_world::intent_steps(&two.target, "move_in", &id).is_empty(),
        "the intent is closed at the start"
    );
    assert_eq!(e809_world::move_row(&two.target, &manifest.move_id).state, MoveRowState::Open);
    assert!(row(&two.target, &id).is_none(), "nothing more");
    let again = common::move_world::ok("move_in_begin again", begin(&two.target, &manifest, PERSONAL, "", false).await);
    assert_eq!(again.state, MoveState::Open as i32, "{again:?}");
    for file in &manifest.files {
        let held = again.files.iter().find(|held| held.name == file.name).expect("listed");
        assert_eq!(held.received, file.bytes, "{}: every byte is still there", file.name);
    }

    let whole = finish_through_step_5(&two.target, &manifest.move_id).await;
    assert!(!leftover.exists(), "unpacked/ is made again");
    let project = project_at(&two.target, &two.target.main("alpha")).expect("the project");
    assert_step_5_row(
        &two.target,
        &id,
        &manifest.move_id,
        &host_id(&two.source),
        &project.project_id,
        whole.as_ref(),
    );
}

/// 7.8 step 4 as the lead changed it (17 Nov, after S8b): the target takes
/// `refs/heads/<branch>` from the bundle only when `git bundle list-heads`
/// names it; else the head is `manifest.head_commit`, which must be a
/// commit here (after `git fetch origin`). Either way the head equals
/// `manifest.head_commit`. The case of a workspace with only uncommitted
/// work in a project with an origin: its branch is at a commit of origin,
/// so the bundle leaves the branch out (7.4, the `^<object>` lines).
#[tokio::test(flavor = "multi_thread")]
async fn e809a_branch_from_head_commit() {
    // An origin that is not a path of the host, so the manifest names it
    // and the bundle leaves out what origin has. No test reaches it: a
    // fetch fails at once, and every commit it would bring is here.
    const ORIGIN: &str = "https://github.invalid/acme/alpha.git";
    let two = Two::new().await;
    let main = two.source.main("alpha");
    common::repo(&main);
    write(&main.join(".gitignore"), ".env*\n*.log\n");
    git(&main, &["add", ".gitignore"]);
    git(&main, &["commit", "-q", "-m", "settings"]);
    common::with_origin(&main, &two.source.origin("alpha"));
    git(&main, &["remote", "set-url", "origin", ORIGIN]);
    let project = two.source.open(&main).await;
    assert_eq!(project.origin_url, ORIGIN);
    let workspace = two.source.workspace(&project.project_id).await;
    let id = workspace.workspace_id.clone();
    let folder = two.source.folder(&id);
    write(&folder.join("README.md"), "# test\n\nonly uncommitted work\n");
    write(&folder.join("notes.txt"), "untracked\n");
    let tip = git(&folder, &["rev-parse", "HEAD"]).trim().to_string();
    assert_eq!(
        tip,
        git(&main, &["rev-parse", "refs/remotes/origin/main"]).trim(),
        "no commit of its own"
    );
    // The target has the project, with the same origin: it matches (7.7).
    let target_main = two.target.main("alpha");
    let bare = two.source.origin("alpha");
    git(
        &two.target.top.join("home/Code"),
        &["clone", "-q", bare.to_str().expect("utf-8"), "alpha"],
    );
    git(&target_main, &["remote", "set-url", "origin", ORIGIN]);
    let there_project = two.target.open(&target_main).await;

    let (manifest, _) = opened(&two.source, &two.target, &id, &[], "").await;
    assert_eq!(manifest.origin_url, ORIGIN, "{manifest:?}");
    assert_eq!(manifest.head_commit, tip, "{manifest:?}");
    let bundle = move_folder(&two.target, &manifest.move_id).join("repo.bundle");
    let heads = git(&target_main, &["bundle", "list-heads", bundle.to_str().expect("utf-8")]);
    assert!(
        !heads.contains(&format!("refs/heads/{}", workspace.branch)),
        "the case of this test: the bundle does not name the branch: {heads}"
    );

    let whole = finish_through_step_5(&two.target, &manifest.move_id).await;
    let branch = e809_world::commit_of(&target_main, &format!("refs/heads/{}", workspace.branch));
    let move_head = e809_world::commit_of(&target_main, &format!("refs/bastion/move/{}/head", manifest.move_id));
    match whole {
        // Steps 6 and 7 ran: the branch is at the head, the move ref gone.
        Some(_) => {
            assert_eq!(branch.as_deref(), Some(tip.as_str()), "the branch at manifest.head_commit");
            assert_eq!(move_head, None);
        }
        // Stopped after step 5: step 4 recorded the head for step 7.
        None => assert_eq!(move_head.as_deref(), Some(tip.as_str()), "refs/bastion/move/<move_id>/head"),
    }
    assert_step_5_row(
        &two.target,
        &id,
        &manifest.move_id,
        &host_id(&two.source),
        &there_project.project_id,
        whole.as_ref(),
    );
}

/// CONTRACTS-8.md 8.5 (lead, check of E807a): the rule of a session ID is
/// only for chats of `claude` and `codex`. An OpenCode chat that ran has an
/// ID of its own form (`ses_…`): `rows.json` is not refused for it, and the
/// target clears it (its session does not travel).
#[tokio::test(flavor = "multi_thread")]
async fn e809a_opencode_session_id_cleared() {
    let mut two = Two::new().await;
    let (_, workspace) = work(&two.source, "").await;
    let id = workspace.workspace_id.clone();
    let chat_id = new_id();
    let chat = ChatRow {
        chat_id: chat_id.clone(),
        workspace_id: id.clone(),
        agent: "opencode".into(),
        account: "a".into(),
        title: "an OpenCode chat".into(),
        model: String::new(),
        effort: String::new(),
        native_session_id: "ses_4b1f2c9a0d7e".into(),
        last_seq: 0,
        cuts: 0,
        created_ms: 1_000,
        active_ms: 1_000,
    };
    two.source.store.lock().expect("lock").insert_chat(&chat).expect("a chat");
    std::fs::create_dir_all(e809_world::paths(&two.source).chat(&chat_id)).expect("its journal folder");
    // The target has the agent of the chat (no lack AGENT).
    write(
        &e809_world::paths(&two.target).settings_file(),
        r#"{"agent_paths": {"opencode": "/bin/sh"}}"#,
    );
    two.source.restart(true).await;
    two.target.restart(true).await;

    let (manifest, _) = opened(&two.source, &two.target, &id, &[], "").await;
    assert_eq!(manifest.chat_ids, vec![chat_id.clone()], "{manifest:?}");
    // Not refused as damaged: the finish passes step 2.
    let whole = finish_through_step_5(&two.target, &manifest.move_id).await;
    let project = project_at(&two.target, &two.target.main("alpha")).expect("the project of step 3");
    assert_step_5_row(
        &two.target,
        &id,
        &manifest.move_id,
        &host_id(&two.source),
        &project.project_id,
        whole.as_ref(),
    );
    if whole.is_some() {
        let moved = two
            .target
            .store
            .lock()
            .expect("lock")
            .chat(&chat_id)
            .expect("read")
            .expect("the chat moved");
        assert_eq!(moved.native_session_id, "", "the session of an OpenCode chat does not travel");
    }
}
