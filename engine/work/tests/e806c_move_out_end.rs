//! Acceptance tests of card E806c: the source of a move, the end:
//! `move_read`, `move_out_finish`, `move_cancel` of a move of the side
//! `out`, and what a start of the engine does with an intent `move_out`
//! (CONTRACTS-8.md 7.6, 7.8, 7.9, 7.10). One engine: the source trusts the
//! app, so a test sends `move_out_finish` with no target (7.8).
//!
//! Each test prepares a real move first (cards E806b and E806a, earlier
//! cards): until they are merged a test stops at their `not_built`. A crash
//! is made from the outside: the real state of a prepare, then the step of
//! its intent set in the store as a kill would have left it, then a start
//! of a new engine on the same root (`EngineWorld::restart(false)`).

mod common;

use std::path::Path;
use std::time::{Duration, Instant};

use common::archive_world::{Work, picture, work};
use common::engine_world::{EngineWorld, PATIENCE};
use common::move_world::{assert_error, cancel, intents, move_folder, ok, out_finish, prepare, read, refused, settled};
use common::write;
use pitwall_core::Paths;
use pitwall_core::limits::MOVE_CHUNK_BYTES;
use pitwall_protocol::ids::new_id;
use pitwall_protocol::pb;
use pitwall_protocol::pb::command::Body;
use pitwall_protocol::pb::command_result::Result as Outcome;
use pitwall_protocol::pb::{ErrorCode, WorkspaceState};
use pitwall_store::MoveRowState;
use pitwall_work::move_package::LostRecord;
use serde_json::json;
use sha2::{Digest, Sha256};

const FINISHED: &str = "the move finished on this host";
const NOT_PREPARED: &str = "the move is not prepared on this host";

/// A workspace with every kind of work, and its move prepared to the host
/// `target`.
async fn prepared(w: &EngineWorld, target: &str) -> (Work, pb::MoveManifest) {
    let work = work(w).await;
    let manifest = ok("move_out_prepare", prepare(w, work.id(), target, &[], false).await);
    (work, manifest)
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

/// The open intent of `kind` for `subject`: its ID.
fn intent_id(w: &EngineWorld, kind: &str, subject: &str) -> String {
    let open = w.store.lock().expect("lock").open_intents().expect("read");
    open.into_iter()
        .find(|intent| intent.kind == kind && intent.subject_id == subject)
        .unwrap_or_else(|| panic!("no open intent {kind} of {subject}"))
        .intent_id
}

fn set_step(w: &EngineWorld, intent_id: &str, step: u32) {
    w.store.lock().expect("lock").set_intent_step(intent_id, step).expect("the step");
}

fn row_of(w: &EngineWorld, move_id: &str) -> pitwall_store::MoveRow {
    w.store
        .lock()
        .expect("lock")
        .move_row(move_id)
        .expect("read")
        .expect("the move row")
}

/// The names in a folder, sorted.
fn names(folder: &Path) -> Vec<String> {
    let mut names: Vec<String> = std::fs::read_dir(folder)
        .expect("read the folder")
        .map(|entry| entry.expect("entry").file_name().to_string_lossy().into_owned())
        .collect();
    names.sort();
    names
}

// ---------------------------------------------------------------- 7.6

/// 7.6, `MOVE_CHUNK_BYTES`: a chunk holds at most `MOVE_CHUNK_BYTES` (the
/// worktree pack holds the 11 MiB file of the work, so it is longer than
/// one chunk); at the end, one byte; at or past the end, nothing. Read
/// whole, every file of the package is its bytes on the disk, with the size
/// and the SHA-256 of the manifest.
#[tokio::test(flavor = "multi_thread")]
async fn e806c_read_chunk_at_limit() {
    let w = EngineWorld::new("exit 1").await;
    let (_work, manifest) = prepared(&w, &new_id()).await;
    let id = &manifest.move_id;
    let pack = manifest
        .files
        .iter()
        .find(|file| file.name == "worktree.pack")
        .expect("a worktree pack")
        .clone();
    assert!(pack.bytes > MOVE_CHUNK_BYTES as u64 + 1, "{pack:?}");

    let first = ok("move_read", read(&w, id, &pack.name, 0).await);
    assert_eq!((first.file.as_str(), first.offset), (pack.name.as_str(), 0));
    assert_eq!(first.data.len(), MOVE_CHUNK_BYTES, "a whole chunk, never more");
    let last = ok("move_read", read(&w, id, &pack.name, pack.bytes - 1).await);
    assert_eq!((last.offset, last.data.len()), (pack.bytes - 1, 1));
    for offset in [pack.bytes, pack.bytes + 1, u64::MAX] {
        let past = ok("move_read", read(&w, id, &pack.name, offset).await);
        assert!(past.data.is_empty(), "at {offset}");
    }

    for file in &manifest.files {
        let mut bytes = Vec::new();
        loop {
            let chunk = ok("move_read", read(&w, id, &file.name, bytes.len() as u64).await);
            assert!(chunk.data.len() <= MOVE_CHUNK_BYTES);
            if chunk.data.is_empty() {
                break;
            }
            bytes.extend_from_slice(&chunk.data);
        }
        assert_eq!(bytes.len() as u64, file.bytes, "{}", file.name);
        assert_eq!(hex(&Sha256::digest(&bytes)), file.sha256, "{}", file.name);
        let on_disk = std::fs::read(move_folder(&w, id).join(&file.name)).expect("the file of the package");
        assert!(on_disk == bytes, "{} is its bytes on the disk", file.name);
    }
    w.registry.shutdown().await;
}

/// 7.6: `NOT_FOUND` for a move that is not here, and for a file that is not
/// in the stored manifest (`lost.json` is in the folder, not in the
/// manifest; a path is never a file of a package).
#[tokio::test(flavor = "multi_thread")]
async fn e806c_read_unknown_file() {
    let w = EngineWorld::new("exit 1").await;
    let (_work, manifest) = prepared(&w, &new_id()).await;
    assert!(move_folder(&w, &manifest.move_id).join("lost.json").exists());
    for file in ["lost.json", "shared.pack", "../repo.bundle", "repo.bundle/x", ""] {
        let error = refused("move_read", read(&w, &manifest.move_id, file, 0).await);
        assert_eq!(error.code, ErrorCode::NotFound as i32, "{file:?}: {error:?}");
    }
    for move_id in [new_id(), "not-an-id".to_string(), "../moves".to_string()] {
        let error = refused("move_read", read(&w, &move_id, "repo.bundle", 0).await);
        assert_eq!(error.code, ErrorCode::NotFound as i32, "{move_id:?}: {error:?}");
    }
    w.registry.shutdown().await;
}

// ---------------------------------------------------------------- 7.9

/// 7.9 on the source, 7.3 "back to READY": a prepared move that is
/// cancelled leaves the workspace `READY` with its files, no `move_id`, no
/// package and no intent; the row is `cancelled`. A cancel of a cancelled
/// or unknown move is done; a read of a cancelled move is refused.
#[tokio::test(flavor = "multi_thread")]
async fn e806c_cancel_back_to_ready() {
    let w = EngineWorld::new("exit 1").await;
    let work = work(&w).await;
    let before = picture(&work.folder);
    let manifest = ok("move_out_prepare", prepare(&w, work.id(), &new_id(), &[], false).await);

    ok("move_cancel", cancel(&w, &manifest.move_id).await);

    let stored = w.stored_workspace(work.id());
    assert_eq!(stored.state, WorkspaceState::Ready as i32, "{stored:?}");
    assert_eq!((stored.step, &stored.error, stored.move_id.as_str()), (0, &None, ""));
    assert_eq!(picture(&work.folder), before, "every file is there as it was");
    assert!(!move_folder(&w, &manifest.move_id).exists(), "the package is removed");
    assert!(intents(&w).is_empty(), "{:?}", intents(&w));
    let row = row_of(&w, &manifest.move_id);
    assert_eq!(row.state, MoveRowState::Cancelled);
    assert!(row.done_ms.is_some());

    ok("move_cancel again", cancel(&w, &manifest.move_id).await);
    ok("move_cancel of an unknown move", cancel(&w, &new_id()).await);
    let error = refused("move_read", read(&w, &manifest.move_id, "repo.bundle", 0).await);
    assert_error(&error, ErrorCode::FailedPrecondition, NOT_PREPARED);
    let error = refused("move_out_finish", out_finish(&w, &manifest.move_id).await);
    assert_error(&error, ErrorCode::FailedPrecondition, NOT_PREPARED);
    // The workspace moves again, with a new move.
    let again = ok("move_out_prepare", prepare(&w, work.id(), &new_id(), &[], false).await);
    assert_ne!(again.move_id, manifest.move_id);
    w.registry.shutdown().await;
}

/// 7.9: after `move_out_finish`, a cancel is refused: the target holds the
/// workspace now (two live copies must never exist).
#[tokio::test(flavor = "multi_thread")]
async fn e806c_cancel_after_finish_refused() {
    let w = EngineWorld::new("exit 1").await;
    let (work, manifest) = prepared(&w, &new_id()).await;
    ok("move_out_finish", out_finish(&w, &manifest.move_id).await);

    let error = refused("move_cancel", cancel(&w, &manifest.move_id).await);
    assert_error(&error, ErrorCode::FailedPrecondition, FINISHED);
    assert_eq!(w.stored_workspace(work.id()).state, WorkspaceState::Moved as i32);
    assert_eq!(row_of(&w, &manifest.move_id).state, MoveRowState::Finished);
    w.registry.shutdown().await;
}

// ---------------------------------------------------------------- 7.8

/// 7.8 `move_out_finish`: `MOVED`, with the target of the prepare and the
/// time, no `move_id`, no step; the port block is free for another
/// workspace (the unique index of ports leaves out `MOVED`); the worktree
/// stays as the old copy; the row is `finished` with its manifest; the
/// intent is closed. A second finish answers the workspace as it is.
#[tokio::test(flavor = "multi_thread")]
async fn e806c_finish_moved_frees_ports() {
    let w = EngineWorld::new("exit 1").await;
    let target = new_id();
    let (work, manifest) = prepared(&w, &target).await;
    let port_base = w.stored_workspace(work.id()).port_base;
    assert_ne!(port_base, 0, "a workspace has a port block");
    let before = picture(&work.folder);
    let started = now_ms();

    let moved = ok("move_out_finish", out_finish(&w, &manifest.move_id).await);

    assert_eq!(moved.state, WorkspaceState::Moved as i32, "{moved:?}");
    assert_eq!(moved.moved_to_host_id, target);
    assert!(moved.moved_ms >= started && moved.moved_ms <= now_ms(), "{moved:?}");
    assert_eq!((moved.move_id.as_str(), moved.step, &moved.error), ("", 0, &None));
    assert_eq!(w.stored_workspace(work.id()), moved, "the answer is the row");
    assert_eq!(picture(&work.folder), before, "the old copy stays");
    let row = row_of(&w, &manifest.move_id);
    assert_eq!(row.state, MoveRowState::Finished);
    let stored: pb::MoveManifest = prost::Message::decode(row.manifest.as_slice()).expect("the stored manifest");
    assert_eq!(stored, manifest, "the row keeps its manifest");
    assert!(intents(&w).is_empty(), "{:?}", intents(&w));

    // The block of the moved workspace is the first free one again.
    let next = w.workspace(&work.project.project_id).await;
    assert_eq!(next.port_base, port_base, "the port block of a MOVED workspace is free");

    let again = ok("move_out_finish again", out_finish(&w, &manifest.move_id).await);
    assert_eq!(again, moved);
    w.registry.shutdown().await;
}

/// 7.8 `move_out_finish`, 7.4: the package folder goes, but `lost.json`
/// stays: the whole lost list that "Remove the old copy" compares with
/// (7.12).
#[tokio::test(flavor = "multi_thread")]
async fn e806c_finish_keeps_lost_json() {
    let w = EngineWorld::new("exit 1").await;
    let (_work, manifest) = prepared(&w, &new_id()).await;
    let folder = move_folder(&w, &manifest.move_id);
    let lost_before = std::fs::read(folder.join("lost.json")).expect("lost.json");

    ok("move_out_finish", out_finish(&w, &manifest.move_id).await);

    assert_eq!(names(&folder), ["lost.json"]);
    assert_eq!(std::fs::read(folder.join("lost.json")).expect("lost.json"), lost_before);
    let records: Vec<LostRecord> = serde_json::from_slice(&lost_before).expect("a list of LostRecord");
    let paths: Vec<&str> = records.iter().map(|record| record.path.as_str()).collect();
    for path in ["big.bin", "build/", "fresh/", "sub/", "top.log"] {
        assert!(paths.contains(&path), "{path} in {paths:?}");
    }
    w.registry.shutdown().await;
}

/// 7.8: a finish of a move that is not prepared here is refused.
#[tokio::test(flavor = "multi_thread")]
async fn e806c_finish_unknown_refused() {
    let w = EngineWorld::new("exit 1").await;
    let (work, _manifest) = prepared(&w, &new_id()).await;
    let error = refused("move_out_finish", out_finish(&w, &new_id()).await);
    assert_eq!(error.code, ErrorCode::NotFound as i32, "{error:?}");
    assert_eq!(w.stored_workspace(work.id()).state, WorkspaceState::Moving as i32);
    w.registry.shutdown().await;
}

// --------------------------------------------------------------- 7.10

/// 7.10: an intent `move_out` at steps 1 to 4 at a start goes back to
/// `READY` (7.3): the package goes, the row is `cancelled`, the intent is
/// closed. Each of the steps 1 and 4.
#[tokio::test(flavor = "multi_thread")]
async fn e806c_crash_before_package_goes_back() {
    let mut w = EngineWorld::new("exit 1").await;
    let work = work(&w).await;
    let id = work.id().to_string();
    for step in [4, 1] {
        let manifest = ok("move_out_prepare", prepare(&w, &id, &new_id(), &[], false).await);
        set_step(&w, &intent_id(&w, "move_out", &id), step);

        w.restart(false).await;

        let stored = settled(&w, &id, WorkspaceState::Ready).await;
        assert_eq!((stored.step, stored.move_id.as_str()), (0, ""), "step {step}: {stored:?}");
        assert!(!move_folder(&w, &manifest.move_id).exists(), "step {step}");
        assert_eq!(row_of(&w, &manifest.move_id).state, MoveRowState::Cancelled, "step {step}");
        assert!(intents(&w).is_empty(), "step {step}: {:?}", intents(&w));
        assert!(work.folder.join("README.md").exists(), "the worktree stays");
    }
    w.registry.shutdown().await;
}

/// 7.10: an intent `move_out` at step 5 stays prepared at a start: the
/// workspace is `MOVING` with its move, the intent stays open, the package
/// is read, and a prepare answers the same manifest.
#[tokio::test(flavor = "multi_thread")]
async fn e806c_crash_when_prepared_stays() {
    let mut w = EngineWorld::new("exit 1").await;
    let (work, manifest) = prepared(&w, &new_id()).await;

    w.restart(false).await;

    let stored = w.stored_workspace(work.id());
    assert_eq!(stored.state, WorkspaceState::Moving as i32, "{stored:?}");
    assert_eq!(stored.move_id, manifest.move_id);
    assert_eq!(intents(&w), vec![("move_out".to_string(), work.id().to_string(), 5)]);
    let chunk = ok("move_read", read(&w, &manifest.move_id, "repo.bundle", 0).await);
    assert!(!chunk.data.is_empty());
    let again = ok("move_out_prepare", prepare(&w, work.id(), &new_id(), &[], false).await);
    assert_eq!(again, manifest);
    w.registry.shutdown().await;
}

/// 7.10: an intent `move_out` at step 6 (the finish began) goes on at a
/// start, beside it: the workspace ends `MOVED`, the row `finished`, the
/// folder holds `lost.json` only, the intent is closed.
#[tokio::test(flavor = "multi_thread")]
async fn e806c_crash_in_finish_goes_on() {
    let mut w = EngineWorld::new("exit 1").await;
    let target = new_id();
    let (work, manifest) = prepared(&w, &target).await;
    set_step(&w, &intent_id(&w, "move_out", work.id()), 6);

    w.restart(false).await;

    let moved = settled(&w, work.id(), WorkspaceState::Moved).await;
    assert_eq!(moved.moved_to_host_id, target);
    let deadline = Instant::now() + PATIENCE;
    while !intents(&w).is_empty() {
        assert!(Instant::now() < deadline, "the intent stays open: {:?}", intents(&w));
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
    assert_eq!(row_of(&w, &manifest.move_id).state, MoveRowState::Finished);
    assert_eq!(names(&move_folder(&w, &manifest.move_id)), ["lost.json"]);
    w.registry.shutdown().await;
}

/// The start rule of the engine (7.10, 7.11 step 1; the S8a check): with an
/// open intent `move_out` at step 5 and an open intent `move_in` at step 6
/// for another workspace, a start keeps both open, the prepared move stays
/// readable, and the chats of the workspace that moves in stay out of the
/// running engine (`load_chats` skips them: their rows and journals may be
/// those of an old copy that is being replaced) while the other chats are
/// read. A rule of a card that is not built (or that fails) leaves its
/// intent open and the start goes on. Nothing is removed at a start.
#[tokio::test(flavor = "multi_thread")]
async fn e806c_start_keeps_move_intents_and_skips_moving_in_chats() {
    let mut w = EngineWorld::new("exit 1").await;
    let claude = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/common/e45_agent.py");
    write(
        &Paths::new(w.top.join("root")).settings_file(),
        &json!({ "claude_path": claude }).to_string(),
    );
    let work = work(&w).await;
    let other = w.workspace(&work.project.project_id).await;
    let chat_out = new_chat(&w, work.id()).await;
    let chat_in = new_chat(&w, &other.workspace_id).await;
    let manifest = ok("move_out_prepare", prepare(&w, work.id(), &new_id(), &[], false).await);
    {
        let store = w.store.lock().expect("lock");
        let intent = store.open_intent("move_in", &other.workspace_id, 2_000).expect("an intent");
        store.set_intent_step(&intent, 6).expect("the step");
    }
    let paths = Paths::new(w.top.join("root"));
    let other_folder = w.folder(&other.workspace_id);

    w.restart(false).await;

    // Both intents are open, at their steps.
    let mut open = intents(&w);
    open.sort();
    let mut want = vec![
        ("move_in".to_string(), other.workspace_id.clone(), 6),
        ("move_out".to_string(), work.id().to_string(), 5),
    ];
    want.sort();
    assert_eq!(open, want);
    // The prepared move stays prepared and readable.
    assert_eq!(w.stored_workspace(work.id()).move_id, manifest.move_id);
    let chunk = ok("move_read", read(&w, &manifest.move_id, "repo.bundle", 0).await);
    assert!(!chunk.data.is_empty());
    // The chat of the workspace that moves in is not in the running engine;
    // the chat of the other workspace is.
    let snapshot = w.registry.subscribe_host().snapshot;
    let loaded: Vec<&str> = snapshot.chats.iter().map(|chat| chat.chat_id.as_str()).collect();
    assert!(loaded.contains(&chat_out.as_str()), "{loaded:?}");
    assert!(!loaded.contains(&chat_in.as_str()), "{loaded:?}");
    let read_events = Body::ReadEvents(pb::ReadEvents {
        chat_id: chat_in.clone(),
        before_seq: 1,
    });
    // Refused: the chat is not loaded (the engine's existing answer for a
    // stored chat that is not loaded; the app never asks, since the chat
    // is not in the snapshot: lead, 18 Nov).
    let error = refused("read_events", w.run(read_events).await);
    assert!(
        [ErrorCode::NotFound as i32, ErrorCode::Internal as i32].contains(&error.code),
        "{error:?}"
    );
    // Nothing was removed: its row, its journal, its worktree, the package.
    let row = w.store.lock().expect("lock").chat(&chat_in).expect("read");
    assert!(row.is_some(), "the chat row stays");
    assert!(paths.chat(&chat_in).exists(), "the journal stays");
    assert!(other_folder.join("README.md").exists(), "the worktree stays");
    assert!(move_folder(&w, &manifest.move_id).join("repo.bundle").exists());
    w.registry.shutdown().await;
}

async fn new_chat(w: &EngineWorld, workspace_id: &str) -> String {
    let create = Body::CreateChat(pb::CreateChat {
        workspace_id: workspace_id.to_string(),
        ..Default::default()
    });
    match w.run(create).await {
        Ok(Outcome::Chat(chat)) => chat.chat_id,
        other => panic!("create_chat: {other:?}"),
    }
}

fn now_ms() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .expect("time")
        .as_millis() as u64
}
