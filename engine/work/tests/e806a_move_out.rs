//! Acceptance tests of card E806a: the source of a move, `preview_move` and
//! `move_out_prepare` (CONTRACTS-8.md 7.2, 7.3, 7.12), with a real registry,
//! a real store and the real `git`. A fake `claude` stands for the agent
//! (`tests/common/e45_agent.py`).
//!
//! The package of step 4 is card E806b, an earlier card: a test that
//! reaches it stops at E806b's `not_built` until that card is merged, then
//! at this card's. Every command goes as the Mac app sends it
//! (`move_world::as_mac`: an approver, 3.2).

mod common;

use std::os::unix::fs::PermissionsExt;
use std::path::Path;
use std::time::{Duration, Instant};

use bastion_core::Paths;
use bastion_core::limits::MOVE_DISK_SPARE_BYTES;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::prompt_block::Block;
use bastion_protocol::pb::{CheckpointKind, ErrorCode, LostWhy, SessionState, WorkspaceState, WorkspaceStep};
use bastion_store::MoveRowState;
use common::archive_world::{BIG, Work, checkpoint_refs, picture, work};
use common::engine_world::{EngineWorld, PATIENCE};
use common::move_world::{as_mac, assert_error, host_id, move_folder, move_rows, ok, prepare, preview, refused};
use common::{git, write};
use serde_json::{Value, json};

/// The texts of 7.3 and 7.12 that a client reads.
const QUEUED: &str = "a chat of this workspace has prompts in its queue: send or cancel them first";
const NOT_SHARED: &str = "not a shared folder of this project";
const CHECKPOINT_FAILED: &str = "the checkpoint failed: nothing moved";
const MOVING: &str = "this workspace is moving";
const MOVED: &str = "this workspace moved to another host";
const PLAIN_FOLDER: &str = "a plain folder is not archived: it is the main folder of the owner";

// ------------------------------------------------------------ helpers

/// Puts the fake agent in the place of `claude` for the engine of `w`.
fn fake_agent(w: &EngineWorld) {
    let claude = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/common/e45_agent.py");
    write(
        &Paths::new(w.top.join("root")).settings_file(),
        &json!({ "claude_path": claude }).to_string(),
    );
}

fn lines(w: &EngineWorld, name: &str) -> Vec<Value> {
    std::fs::read_to_string(w.top.join(name))
        .unwrap_or_default()
        .lines()
        .map(|line| serde_json::from_str(line).expect("a line of JSON"))
        .collect()
}

async fn chat(w: &EngineWorld, workspace_id: &str) -> Result<String, pb::Error> {
    let create = Body::CreateChat(pb::CreateChat {
        workspace_id: workspace_id.to_string(),
        ..Default::default()
    });
    match w.run(create).await? {
        Outcome::Chat(chat) => Ok(chat.chat_id),
        other => panic!("create_chat: {other:?}"),
    }
}

fn send(chat_id: &str, text: &str) -> Body {
    Body::SendPrompt(pb::SendPrompt {
        steer: false,
        chat_id: chat_id.to_string(),
        prompt_id: new_id(),
        blocks: vec![pb::PromptBlock {
            block: Some(Block::Text(text.to_string())),
        }],
    })
}

fn listed(w: &EngineWorld, chat_id: &str) -> pb::Chat {
    let snapshot = w.registry.subscribe_host().snapshot;
    snapshot
        .chats
        .into_iter()
        .find(|chat| chat.chat_id == chat_id)
        .expect("the chat is on the host stream")
}

async fn until<T: std::fmt::Debug>(what: &str, seen: impl Fn() -> T, done: impl Fn(&T) -> bool) {
    let deadline = Instant::now() + PATIENCE * 2;
    loop {
        let now = seen();
        if done(&now) {
            return;
        }
        assert!(Instant::now() < deadline, "{what} did not happen: {now:?}");
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
}

/// A chat whose first turn ended: its agent process lives, idle.
async fn idle_chat(w: &EngineWorld, workspace_id: &str) -> String {
    let chat_id = chat(w, workspace_id).await.expect("a chat");
    w.run(send(&chat_id, "first")).await.expect("the first prompt");
    until(
        "the end of the first turn",
        || listed(w, &chat_id),
        |chat| chat.state() == SessionState::Idle,
    )
    .await;
    chat_id
}

async fn open_terminal(w: &EngineWorld, workspace_id: &str) -> pb::TerminalInfo {
    let open = Body::OpenTerminal(pb::OpenTerminal {
        workspace_id: workspace_id.to_string(),
        cols: 80,
        rows: 24,
        ..Default::default()
    });
    match w.run(open).await {
        Ok(Outcome::Terminal(info)) => info,
        other => panic!("open_terminal: {other:?}"),
    }
}

/// A workspace that no move touched: `READY` with no step, no error and no
/// `move_id`, its files as they were, no intent, no `move` row that is
/// open, no checkpoint ref.
fn untouched(w: &EngineWorld, work: &Work, before: &std::collections::BTreeMap<String, String>) {
    untouched_since(w, work, before, &[]);
}

/// As `untouched`, for a workspace whose chats made checkpoints before the
/// move command: the checkpoint refs are those of before (lead, 18 Nov).
fn untouched_since(w: &EngineWorld, work: &Work, before: &std::collections::BTreeMap<String, String>, refs_before: &[String]) {
    let stored = w.stored_workspace(work.id());
    assert_eq!(stored.state, WorkspaceState::Ready as i32, "{stored:?}");
    assert_eq!((stored.step, &stored.error, stored.move_id.as_str()), (0, &None, ""), "{stored:?}");
    assert_eq!(&picture(&work.folder), before, "no file changed");
    let intents = w.store.lock().expect("lock").open_intents().expect("read");
    assert!(intents.is_empty(), "{intents:?}");
    assert!(move_rows(w).iter().all(|row| row.state != MoveRowState::Open), "{:?}", move_rows(w));
    assert_eq!(checkpoint_refs(&work.main, work.id()), refs_before, "no checkpoint was made");
}

/// The free bytes of the volume of `path`, as an engine reads them.
fn free_bytes(path: &Path) -> u64 {
    let stat = rustix::fs::statvfs(path).expect("statvfs");
    stat.f_bavail.saturating_mul(stat.f_frsize)
}

// ---------------------------------------------------------------- 7.2

/// 7.2: what travels and its size, each shared folder, what stays in the
/// old copy (the lost entries of the kinds `IGNORED` and `NESTED_REPO`), the
/// chats and terminals, and the head of the manifest. Nothing changes.
#[tokio::test(flavor = "multi_thread")]
async fn e806a_preview_stays_and_sizes() {
    let w = EngineWorld::new("exit 1").await;
    fake_agent(&w);
    let work = work(&w).await;
    let id = work.id();
    let chat_id = chat(&w, id).await.expect("a chat");
    let terminal = open_terminal(&w, id).await;
    let before = picture(&work.folder);

    let seen = ok("preview_move", preview(&w, id).await);

    let stays: Vec<(&str, LostWhy)> = seen.stays.iter().map(|entry| (entry.path.as_str(), entry.why())).collect();
    assert_eq!(
        stays,
        vec![
            ("build/", LostWhy::Ignored),
            ("fresh/", LostWhy::NestedRepo),
            ("sub/", LostWhy::NestedRepo),
            ("top.log", LostWhy::Ignored),
        ],
        "only what a move does not carry, sorted by path"
    );
    // The package: the big file of the lost list, the copy of `.env`,
    // `.context/`, the journal of the chat and the bundle.
    let carried = BIG + "SECRET=2\n".len() as u64 + "the plan\n".len() as u64;
    assert!(seen.bytes >= carried, "{} < {carried}", seen.bytes);
    assert!(seen.bytes < carried + 8 * 1024 * 1024, "{} is far above {carried}", seen.bytes);
    let shared_bytes = "shared by every workspace\n".len() as u64;
    assert_eq!(
        seen.shared,
        vec![pb::MoveSharedFolder {
            path: "data".to_string(),
            bytes: shared_bytes,
            files: 1,
            too_large: false,
        }]
    );
    assert!(seen.running_chats.is_empty(), "{:?}", seen.running_chats);
    // Part 17 (CONTRACTS-17.md 3.3): the workspace's own "Setup" terminal too.
    assert_eq!(seen.live_terminals.len(), 2, "{:?}", seen.live_terminals);
    assert!(seen.live_terminals.contains(&terminal.terminal_id));
    assert!(seen.queued_chats.is_empty());
    assert_eq!(
        seen.new_session_chats,
        vec![chat_id.clone()],
        "a chat with no session starts a new one there"
    );

    let row = w.store.lock().expect("lock").chat(&chat_id).expect("read").expect("the chat row");
    let stored = w.stored_workspace(id);
    let head = seen.head.clone().expect("a head");
    assert_eq!(
        head,
        pb::MoveManifest {
            version: 1,
            move_id: String::new(),
            source_host_id: host_id(&w),
            workspace_id: id.to_string(),
            name: stored.name.clone(),
            branch: stored.branch.clone(),
            start_ref: stored.start_ref.clone(),
            project_name: work.project.name.clone(),
            origin_url: work.project.origin_url.clone(),
            base_branch: "main".to_string(),
            organization_id: bastion_store::FIRST_ORGANIZATION_ID.to_string(),
            organization_name: bastion_store::FIRST_ORGANIZATION.to_string(),
            checkpoint_n: 0,
            checkpoint_commit: String::new(),
            head_commit: String::new(),
            needs: vec![pb::MoveNeed {
                agent_id: row.agent.clone(),
                account: row.account.clone(),
            }],
            files: Vec::new(),
            bytes: seen.bytes,
            checkpoint_max: 0,
            chat_ids: vec![chat_id.clone()],
        }
    );

    // Nothing changed, and the terminal lives.
    untouched(&w, &work, &before);
    assert!(move_rows(&w).is_empty());
    assert!(w.registry.session(&terminal.terminal_id).is_some(), "the terminal lives");
    w.registry.shutdown().await;
}

/// 7.2 and 7.12: refused as `preview_archive` is, with its texts, and in
/// `MOVING` and `MOVED` with the texts of 7.12; `NOT_FOUND` for a workspace
/// that is not here.
#[tokio::test(flavor = "multi_thread")]
async fn e806a_preview_refused_as_an_archive() {
    let w = EngineWorld::new("exit 1").await;
    let work = work(&w).await;
    let id = work.id();
    for (state, text) in [(WorkspaceState::Moving, MOVING), (WorkspaceState::Moved, MOVED)] {
        w.set_state(id, state);
        let error = refused("preview_move", preview(&w, id).await);
        assert_error(&error, ErrorCode::FailedPrecondition, text);
        let error = refused("move_out_prepare", prepare(&w, id, &new_id(), &[], false).await);
        assert_error(&error, ErrorCode::FailedPrecondition, text);
    }
    for state in [WorkspaceState::Creating, WorkspaceState::Failed, WorkspaceState::Archived] {
        w.set_state(id, state);
        let error = refused("preview_move", preview(&w, id).await);
        assert_eq!(error.code, ErrorCode::FailedPrecondition as i32, "{state:?}: {error:?}");
    }
    let error = refused("preview_move", preview(&w, &new_id()).await);
    assert_eq!(error.code, ErrorCode::NotFound as i32, "{error:?}");
    w.registry.shutdown().await;
}

/// 7.2, 7.3: a project of kind `FOLDER` (the owner's own folder) never
/// moves, with the text of an archive.
#[tokio::test(flavor = "multi_thread")]
async fn e806a_folder_project_refused() {
    let w = EngineWorld::new("exit 1").await;
    let main = w.main("plain");
    write(&main.join("notes.txt"), "the owner's own folder\n");
    let project = w.open(&main).await;
    let workspace = w.only_workspace(&project.project_id);
    let id = &workspace.workspace_id;
    let error = refused("preview_move", preview(&w, id).await);
    assert_error(&error, ErrorCode::FailedPrecondition, PLAIN_FOLDER);
    let error = refused("move_out_prepare", prepare(&w, id, &new_id(), &[], false).await);
    assert_error(&error, ErrorCode::FailedPrecondition, PLAIN_FOLDER);
    assert_eq!(w.stored_workspace(id).state, WorkspaceState::Ready as i32);
    assert!(move_rows(&w).is_empty());
    assert_eq!(
        std::fs::read_to_string(main.join("notes.txt")).expect("read"),
        "the owner's own folder\n"
    );
    w.registry.shutdown().await;
}

// ---------------------------------------------------------------- 7.3

/// 7.3, 8.6: a chat with a prompt in its queue refuses the move before any
/// change; the preview names it, and the turn that runs goes on.
#[tokio::test(flavor = "multi_thread")]
async fn e806a_queued_prompt_refused() {
    let w = EngineWorld::new("exit 1").await;
    fake_agent(&w);
    let work = work(&w).await;
    let id = work.id().to_string();
    let chat_id = idle_chat(&w, &id).await;
    // The second turn stays open, and a third prompt waits behind it.
    write(&w.top.join("hold"), "");
    w.run(send(&chat_id, "second")).await.expect("the second prompt");
    until("the second turn", || lines(&w, "prompts.jsonl"), |prompts| prompts.len() == 2).await;
    w.run(send(&chat_id, "third")).await.expect("the third prompt");
    until("a prompt that waits", || listed(&w, &chat_id), |chat| chat.queued == 1).await;
    let before = picture(&work.folder);
    let refs_before = checkpoint_refs(&work.main, &id);

    let seen = ok("preview_move", preview(&w, &id).await);
    assert_eq!(seen.queued_chats, vec![chat_id.clone()]);
    assert_eq!(seen.running_chats, vec![chat_id.clone()]);

    let error = refused("move_out_prepare", prepare(&w, &id, &new_id(), &[], false).await);
    assert_error(&error, ErrorCode::FailedPrecondition, QUEUED);
    untouched_since(&w, &work, &before, &refs_before);
    assert!(move_rows(&w).is_empty());
    // The turn was not interrupted and the queue stays.
    assert_eq!(listed(&w, &chat_id).state(), SessionState::Running);
    assert_eq!(listed(&w, &chat_id).queued, 1);
    assert!(lines(&w, "controls.jsonl").iter().all(|line| line["subtype"] != "interrupt"));
    std::fs::remove_file(w.top.join("hold")).expect("remove");
    w.engine.stop_agents().await;
    w.registry.shutdown().await;
}

/// 7.3: a target host ID that is not an ID, or that is this host, and an
/// entry of `include_shared` that is not a shared folder of the project:
/// `INVALID_ARGUMENT`, before any change.
#[tokio::test(flavor = "multi_thread")]
async fn e806a_bad_arguments_refused_before_any_change() {
    let w = EngineWorld::new("exit 1").await;
    let work = work(&w).await;
    let id = work.id();
    let before = picture(&work.folder);
    for target in ["", "not-an-id", &host_id(&w)] {
        let error = refused("move_out_prepare", prepare(&w, id, target, &[], false).await);
        assert_eq!(error.code, ErrorCode::InvalidArgument as i32, "{target:?}: {error:?}");
        untouched(&w, &work, &before);
    }
    for entry in ["notes", "../data", "data/x"] {
        let error = refused("move_out_prepare", prepare(&w, id, &new_id(), &[entry], false).await);
        assert_error(&error, ErrorCode::InvalidArgument, NOT_SHARED);
        untouched(&w, &work, &before);
    }
    let error = refused("move_out_prepare", prepare(&w, &new_id(), &new_id(), &[], false).await);
    assert_eq!(error.code, ErrorCode::NotFound as i32, "{error:?}");
    assert!(move_rows(&w).is_empty());
    w.registry.shutdown().await;
}

/// 7.3, `MOVE_DISK_SPARE_BYTES`: the volume of the root must hold the
/// `bytes` of a preview made now plus `MOVE_DISK_SPARE_BYTES`. A sparse
/// file (no blocks on the disk) whose size is the free space less the spare
/// plus a margin makes the need pass the free space; nothing changes. The
/// margin covers what the other processes of this Mac write meanwhile: the
/// exact limit is tested by the card's own unit tests on the comparison.
#[tokio::test(flavor = "multi_thread")]
async fn e806a_source_disk_refused() {
    let w = EngineWorld::new("exit 1").await;
    let work = work(&w).await;
    let id = work.id();
    let huge = work.folder.join("huge.bin");
    let size = free_bytes(&w.top).saturating_sub(MOVE_DISK_SPARE_BYTES) + 512 * 1024 * 1024;
    std::fs::File::create(&huge).expect("create").set_len(size).expect("a sparse file");
    let before = picture_without(&work.folder, "huge.bin");

    let error = refused("move_out_prepare", prepare(&w, id, &new_id(), &[], false).await);
    assert_eq!(error.code, ErrorCode::FailedPrecondition as i32, "{error:?}");
    assert!(
        error.message.starts_with("this host needs ") && error.message.ends_with(" GB free to make the package"),
        "{}",
        error.message
    );
    std::fs::remove_file(&huge).expect("remove");
    untouched(&w, &work, &before);
    assert!(move_rows(&w).is_empty());
    // With the space there, the same command prepares the move.
    let manifest = ok("move_out_prepare", prepare(&w, id, &new_id(), &[], false).await);
    assert_eq!(w.stored_workspace(id).state, WorkspaceState::Moving as i32);
    assert_eq!(w.stored_workspace(id).move_id, manifest.move_id);
    w.registry.shutdown().await;
}

/// `picture` of a folder with one big file left out (it is never read).
fn picture_without(folder: &Path, name: &str) -> std::collections::BTreeMap<String, String> {
    let moved = folder.with_file_name(format!("{name}.aside"));
    std::fs::rename(folder.join(name), &moved).expect("aside");
    let seen = picture(folder);
    std::fs::rename(&moved, folder.join(name)).expect("back");
    seen
}

/// 7.3 steps 1 and 2: the turn that runs is interrupted (its end is the
/// turn boundary), the agent process stops, the terminals close; the
/// workspace is `MOVING`, step `MOVE_OUT`, with the new `move_id`, and from
/// then on refuses what `ARCHIVING` refuses (7.12).
#[tokio::test(flavor = "multi_thread")]
async fn e806a_stops_chats_and_terminals() {
    let w = EngineWorld::new("exit 1").await;
    fake_agent(&w);
    let work = work(&w).await;
    let id = work.id().to_string();
    let chat_id = idle_chat(&w, &id).await;
    write(&w.top.join("hold"), "");
    w.run(send(&chat_id, "second")).await.expect("the second prompt");
    until("the second turn", || lines(&w, "prompts.jsonl"), |prompts| prompts.len() == 2).await;
    let terminal = open_terminal(&w, &id).await;

    let manifest = ok("move_out_prepare", prepare(&w, &id, &new_id(), &[], false).await);

    let controls: Vec<String> = lines(&w, "controls.jsonl")
        .iter()
        .map(|line| format!("{} {}", line["subtype"].as_str().expect("subtype"), line["held"]))
        .collect();
    assert_eq!(controls, ["initialize false", "interrupt true"], "the turn got the interrupt");
    assert_eq!(lines(&w, "ends.jsonl").len(), 1, "the process ended");
    assert_eq!(listed(&w, &chat_id).state(), SessionState::Exited);
    assert!(w.registry.session(&terminal.terminal_id).is_none(), "the terminal is closed");

    let stored = w.stored_workspace(&id);
    assert_eq!(stored.state, WorkspaceState::Moving as i32, "{stored:?}");
    assert_eq!(stored.step, WorkspaceStep::MoveOut as i32, "{stored:?}");
    assert_eq!(stored.move_id, manifest.move_id);
    assert!(stored.error.is_none(), "{stored:?}");
    assert_eq!(manifest.chat_ids, vec![chat_id.clone()]);

    // 7.12: what `ARCHIVING` refuses, with the text of a move.
    let error = refused("send_prompt", w.run(send(&chat_id, "after")).await);
    assert_error(&error, ErrorCode::FailedPrecondition, MOVING);
    let error = refused(
        "open_terminal",
        w.run(Body::OpenTerminal(pb::OpenTerminal {
            workspace_id: id.clone(),
            cols: 80,
            rows: 24,
            ..Default::default()
        }))
        .await,
    );
    assert_error(&error, ErrorCode::FailedPrecondition, MOVING);
    let error = refused("preview_move", preview(&w, &id).await);
    assert_error(&error, ErrorCode::FailedPrecondition, MOVING);
    let archive = Body::ArchiveWorkspace(pb::ArchiveWorkspace {
        workspace_id: id.clone(),
        choices: Vec::new(),
    });
    let error = refused("archive_workspace", w.run(archive).await);
    assert_error(&error, ErrorCode::FailedPrecondition, MOVING);
    // The journals and the checkpoints are read.
    match w.run(Body::ListCheckpoints(pb::ListCheckpoints { workspace_id: id.clone() })).await {
        Ok(Outcome::Checkpoints(list)) => assert!(!list.checkpoints.is_empty()),
        other => panic!("list_checkpoints: {other:?}"),
    }
    assert_eq!(
        lines(&w, "prompts.jsonl").len(),
        2,
        "no prompt reached an agent after the move began"
    );
    std::fs::remove_file(w.top.join("hold")).expect("remove");
    w.engine.stop_agents().await;
    w.registry.shutdown().await;
}

/// 7.3 step 3: a checkpoint of the kind `BEFORE_MOVE` holds the work as it
/// is (changed, staged and untracked files), with no note in any chat; the
/// manifest names it and the commit of the branch.
#[tokio::test(flavor = "multi_thread")]
async fn e806a_checkpoint_before_move() {
    let w = EngineWorld::new("exit 1").await;
    fake_agent(&w);
    let work = work(&w).await;
    let id = work.id().to_string();
    let chat_id = idle_chat(&w, &id).await;
    // A change after the chat's last checkpoint, so the move makes a new
    // one (with nothing changed, it reuses that checkpoint, as an archive
    // does: checkpoint.rs, lead, 18 Nov).
    write(&work.folder.join("after-the-chat.txt"), "after\n");

    let manifest = ok("move_out_prepare", prepare(&w, &id, &new_id(), &[], false).await);

    let n = manifest.checkpoint_n;
    assert!(n >= 1, "{manifest:?}");
    let row = w
        .store
        .lock()
        .expect("lock")
        .checkpoint(&id, n)
        .expect("read")
        .expect("the checkpoint row");
    assert_eq!(row.kind, CheckpointKind::BeforeMove);
    assert_eq!(row.turn_id, "", "a checkpoint of no turn");
    assert_eq!(manifest.checkpoint_commit, row.commit_id);
    assert_eq!(manifest.checkpoint_max, n, "no checkpoint above it");
    let branch = w.stored_workspace(&id).branch;
    assert_eq!(
        manifest.head_commit,
        git(&work.folder, &["rev-parse", &format!("refs/heads/{branch}")]).trim()
    );
    assert!(checkpoint_refs(&work.main, &id).contains(&format!("refs/bastion/cp/{id}/{n}")));
    let show = |path: &str| git(&work.folder, &["show", &format!("{}:{path}", row.commit_id)]);
    assert_eq!(show("README.md"), "# test\n\nchanged, not staged\n");
    assert_eq!(show("src/lib.rs"), "pub fn one() -> u32 {\n    2\n}\n");
    assert_eq!(show("staged-new.txt"), "new and staged\n");
    assert_eq!(show("notes/todo.txt"), "untracked\n");
    assert_eq!(show("after-the-chat.txt"), "after\n");
    // No note in any chat (7.3 step 3, as an archive).
    match w
        .run(Body::ReadEvents(pb::ReadEvents {
            chat_id: chat_id.clone(),
            before_seq: listed(&w, &chat_id).last_seq + 1,
        }))
        .await
    {
        Ok(Outcome::Events(events)) => assert!(
            events.events.iter().all(|event| !matches!(
                &event.body,
                Some(pb::agent_event::Body::Checkpoint(checkpoint)) if checkpoint.kind() == CheckpointKind::BeforeMove
            )),
            "{events:?}"
        ),
        other => panic!("read_events: {other:?}"),
    }
    w.engine.stop_agents().await;
    w.registry.shutdown().await;
}

/// 7.3 step 3 and CONTRACTS-6.md decision 35: the skip-worktree and
/// assume-unchanged flags are cleared in the scratch index of the
/// checkpoint, so it holds the bytes on the disk; the owner's index keeps
/// its flags.
#[tokio::test(flavor = "multi_thread")]
async fn e806a_flagged_file_in_checkpoint() {
    let w = EngineWorld::new("exit 1").await;
    let work = work(&w).await;
    let id = work.id().to_string();
    git(&work.folder, &["update-index", "--skip-worktree", "README.md"]);
    write(&work.folder.join("README.md"), "# test\n\nhidden by skip-worktree\n");
    git(&work.folder, &["update-index", "--assume-unchanged", "run.sh"]);
    write(&work.folder.join("run.sh"), "#!/bin/sh\necho hidden by assume-unchanged\n");

    let manifest = ok("move_out_prepare", prepare(&w, &id, &new_id(), &[], false).await);

    let show = |path: &str| git(&work.folder, &["show", &format!("{}:{path}", manifest.checkpoint_commit)]);
    assert_eq!(show("README.md"), "# test\n\nhidden by skip-worktree\n");
    assert_eq!(show("run.sh"), "#!/bin/sh\necho hidden by assume-unchanged\n");
    let flags = git(&work.folder, &["ls-files", "-v", "README.md", "run.sh"]);
    assert_eq!(flags, "S README.md\nh run.sh\n", "the owner's index keeps its flags");
    w.registry.shutdown().await;
}

/// 7.3 "back to READY": a checkpoint that fails ends the prepare with
/// `TOOL_FAILED` and nothing moved: the workspace is `READY` with no
/// `move_id`, the package folder is gone, the `move` row is `cancelled`, the
/// intent is closed, and the chats stay stopped. The same command then
/// works once the cause is gone.
#[tokio::test(flavor = "multi_thread")]
async fn e806a_failure_back_to_ready() {
    let w = EngineWorld::new("exit 1").await;
    fake_agent(&w);
    let work = work(&w).await;
    let id = work.id().to_string();
    let chat_id = idle_chat(&w, &id).await;
    let before = picture(&work.folder);
    // The folder of the refs of this workspace (the turn wrote its
    // checkpoints there) can no longer be written: git cannot write the ref
    // of the checkpoint.
    let refs = work.main.join(".git/refs/bastion/cp").join(&id);
    std::fs::create_dir_all(&refs).expect("the folder of the refs");
    let refs_before = checkpoint_refs(&work.main, &id);
    let mode = |bits| std::fs::set_permissions(&refs, std::fs::Permissions::from_mode(bits)).expect("mode");
    mode(0o555);

    let result = prepare(&w, &id, &new_id(), &[], false).await;
    mode(0o755);
    let error = refused("move_out_prepare", result);
    assert_error(&error, ErrorCode::ToolFailed, CHECKPOINT_FAILED);

    // `untouched` with the checkpoints of the turn, which were there before.
    let stored = w.stored_workspace(&id);
    assert_eq!(stored.state, WorkspaceState::Ready as i32, "{stored:?}");
    assert_eq!((stored.step, &stored.error, stored.move_id.as_str()), (0, &None, ""), "{stored:?}");
    assert_eq!(picture(&work.folder), before, "no file changed");
    assert!(common::move_world::intents(&w).is_empty(), "{:?}", common::move_world::intents(&w));
    assert_eq!(checkpoint_refs(&work.main, &id), refs_before);
    let rows = move_rows(&w);
    assert_eq!(rows.len(), 1, "{rows:?}");
    assert_eq!(rows[0].state, MoveRowState::Cancelled);
    assert!(rows[0].done_ms.is_some());
    assert!(!move_folder(&w, &rows[0].move_id).exists(), "the package folder is removed");
    assert_eq!(listed(&w, &chat_id).state(), SessionState::Exited, "the chats stay stopped");

    let manifest = ok("move_out_prepare", prepare(&w, &id, &new_id(), &[], false).await);
    assert_ne!(manifest.move_id, rows[0].move_id, "a new move");
    assert_eq!(w.stored_workspace(&id).state, WorkspaceState::Moving as i32);
    w.engine.stop_agents().await;
    w.registry.shutdown().await;
}

/// 7.3, W9: a workspace in `MOVING` whose move is prepared answers its
/// manifest again, and nothing changes: one row, one intent, the same
/// package.
#[tokio::test(flavor = "multi_thread")]
async fn e806a_prepare_again_gives_manifest() {
    let w = EngineWorld::new("exit 1").await;
    let work = work(&w).await;
    let id = work.id().to_string();
    let target = new_id();

    let first = ok("move_out_prepare", prepare(&w, &id, &target, &[], false).await);
    let package: Vec<(String, Vec<u8>)> = first
        .files
        .iter()
        .map(|file| {
            let bytes = std::fs::read(move_folder(&w, &first.move_id).join(&file.name)).expect("a file of the package");
            (file.name.clone(), bytes)
        })
        .collect();
    let again = ok("move_out_prepare", prepare(&w, &id, &target, &[], false).await);

    assert_eq!(again, first);
    let rows = move_rows(&w);
    assert_eq!(rows.len(), 1, "{rows:?}");
    assert_eq!(
        (rows[0].state, rows[0].target_host_id.as_str()),
        (MoveRowState::Open, target.as_str())
    );
    let intents: Vec<(String, String, u32)> = common::move_world::intents(&w);
    assert_eq!(intents, vec![("move_out".to_string(), id.clone(), 5)]);
    for (name, bytes) in package {
        let now = std::fs::read(move_folder(&w, &first.move_id).join(&name)).expect("a file of the package");
        assert_eq!(now, bytes, "{name} was not made again");
    }
    // As the app sends it after a lost answer: a new command, the same body.
    match as_mac(&w, common::move_world::prepare_body(&id, &target, &[], false)).await {
        Ok(Outcome::MoveManifest(manifest)) => assert_eq!(manifest, first),
        other => panic!("move_out_prepare: {other:?}"),
    }
    w.registry.shutdown().await;
}
