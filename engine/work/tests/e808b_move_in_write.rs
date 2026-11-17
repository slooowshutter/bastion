//! Acceptance tests of card E808b: the target of a move, `move_write` and
//! `move_cancel` of a move of the side `in` (CONTRACTS-8.md 7.6, 7.9), and
//! the cancel of a stale move by `move_in_begin` (7.7 step 4), which calls
//! this card's cancel. The target alone, with a manifest made by hand: the
//! move opens with `move_in_begin` (card E808a, an earlier card: until it is
//! merged a test stops at its `not_built`). The steps of `move_in_finish`
//! are made from the outside: an intent `move_in` at that step in the store.

mod common;

use common::engine_world::EngineWorld;
use common::move_world::{PERSONAL, assert_error, begin, cancel, move_folder, ok, refused, write};
use pitwall_core::limits::MOVE_CHUNK_BYTES;
use pitwall_protocol::ids::new_id;
use pitwall_protocol::pb;
use pitwall_protocol::pb::{ErrorCode, MoveLackKind, MoveState};
use pitwall_store::MoveRowState;
use sha2::{Digest, Sha256};

const NOT_OPEN: &str = "the move is not open on this host";
const PAST_CANCEL: &str = "the move is past the point where it can be cancelled on this host: finish it, or remove the half-made copy";
const FINISHED: &str = "the move finished on this host";

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

/// Bytes that are not all the same, so a byte in the wrong place shows.
fn bytes(len: usize) -> Vec<u8> {
    (0..len).map(|i| (i % 251) as u8).collect()
}

/// A whole manifest made by hand for a workspace of a new ID, with the
/// files `files`.
fn manifest(files: &[(&str, &[u8])]) -> pb::MoveManifest {
    let files: Vec<pb::MoveFile> = files
        .iter()
        .map(|(name, data)| pb::MoveFile {
            name: name.to_string(),
            bytes: data.len() as u64,
            sha256: hex(&Sha256::digest(data)),
        })
        .collect();
    pb::MoveManifest {
        version: 1,
        move_id: new_id(),
        source_host_id: new_id(),
        workspace_id: new_id(),
        name: "lisbon".to_string(),
        branch: "pw-moved".to_string(),
        start_ref: "main".to_string(),
        project_name: "beta".to_string(),
        origin_url: String::new(),
        base_branch: "main".to_string(),
        organization_id: PERSONAL.to_string(),
        organization_name: "Personal".to_string(),
        checkpoint_n: 1,
        checkpoint_commit: "a".repeat(40),
        head_commit: "b".repeat(40),
        needs: Vec::new(),
        bytes: files.iter().map(|file| file.bytes).sum(),
        files,
        checkpoint_max: 1,
        chat_ids: Vec::new(),
    }
}

/// A target with the move of `manifest` open.
async fn opened(manifest: &pb::MoveManifest) -> EngineWorld {
    let w = EngineWorld::new("exit 1").await;
    let status = ok("move_in_begin", begin(&w, manifest, PERSONAL, "", false).await);
    assert_eq!(status.move_id, manifest.move_id, "the move opens: {:?}", status.lacks);
    w
}

/// What the target holds of a file: its bytes on the disk (none: empty).
fn held(w: &EngineWorld, move_id: &str, file: &str) -> Vec<u8> {
    std::fs::read(move_folder(w, move_id).join(file)).unwrap_or_default()
}

fn row_state(w: &EngineWorld, move_id: &str) -> MoveRowState {
    w.store
        .lock()
        .expect("lock")
        .move_row(move_id)
        .expect("read")
        .expect("the row")
        .state
}

/// An intent `move_in` of the workspace of `manifest` at `step`, as
/// `move_in_finish` writes it.
fn finish_at(w: &EngineWorld, manifest: &pb::MoveManifest, step: u32) -> String {
    let store = w.store.lock().expect("lock");
    let intent = store.open_intent("move_in", &manifest.workspace_id, 2_000).expect("an intent");
    store.set_intent_step(&intent, step).expect("the step");
    intent
}

// ---------------------------------------------------------------- 7.6

/// 7.6: an `offset` that is not what the target holds writes nothing,
/// `written` is false and `received` says where to go on; at that offset
/// the bytes are appended. A resend of a chunk that arrived is not written
/// twice.
#[tokio::test(flavor = "multi_thread")]
async fn e808b_write_wrong_offset_not_written() {
    let data = bytes(100);
    let m = manifest(&[("repo.bundle", &data), ("rows.json", b"{}")]);
    let w = opened(&m).await;
    let id = &m.move_id;

    let early = ok("move_write", write(&w, id, "repo.bundle", 10, data[10..20].to_vec()).await);
    assert_eq!((early.file.as_str(), early.received, early.written), ("repo.bundle", 0, false));
    assert!(held(&w, id, "repo.bundle").is_empty());

    let first = ok("move_write", write(&w, id, "repo.bundle", 0, data[..40].to_vec()).await);
    assert_eq!((first.received, first.written), (40, true));
    let again = ok("move_write", write(&w, id, "repo.bundle", 0, data[..40].to_vec()).await);
    assert_eq!((again.received, again.written), (40, false), "a resend is not written twice");
    let behind = ok("move_write", write(&w, id, "repo.bundle", 39, data[39..41].to_vec()).await);
    assert_eq!((behind.received, behind.written), (40, false));
    let rest = ok("move_write", write(&w, id, "repo.bundle", 40, data[40..].to_vec()).await);
    assert_eq!((rest.received, rest.written), (100, true));
    assert_eq!(held(&w, id, "repo.bundle"), data);

    // `move_in_begin` again says how far each file came (7.6, after a cut).
    let status = ok("move_in_begin", begin(&w, &m, PERSONAL, "", false).await);
    assert_eq!(status.state(), MoveState::Open);
    let files: Vec<(&str, u64)> = status.files.iter().map(|file| (file.name.as_str(), file.received)).collect();
    assert_eq!(files, vec![("repo.bundle", 100), ("rows.json", 0)]);
    w.registry.shutdown().await;
}

/// `MOVE_CHUNK_BYTES`: a write of exactly the limit is taken; one byte more
/// is `INVALID_ARGUMENT` and writes nothing.
#[tokio::test(flavor = "multi_thread")]
async fn e808b_write_at_chunk_limit() {
    let data = bytes(MOVE_CHUNK_BYTES + 1);
    let m = manifest(&[("worktree.pack", &data)]);
    let w = opened(&m).await;
    let id = &m.move_id;

    let error = refused("move_write", write(&w, id, "worktree.pack", 0, data.clone()).await);
    assert_eq!(error.code, ErrorCode::InvalidArgument as i32, "{error:?}");
    assert!(held(&w, id, "worktree.pack").is_empty(), "nothing is written");

    let whole = ok(
        "move_write",
        write(&w, id, "worktree.pack", 0, data[..MOVE_CHUNK_BYTES].to_vec()).await,
    );
    assert_eq!((whole.received, whole.written), (MOVE_CHUNK_BYTES as u64, true));
    let last = ok(
        "move_write",
        write(&w, id, "worktree.pack", MOVE_CHUNK_BYTES as u64, data[MOVE_CHUNK_BYTES..].to_vec()).await,
    );
    assert_eq!((last.received, last.written), (data.len() as u64, true));
    assert!(held(&w, id, "worktree.pack") == data);
    w.registry.shutdown().await;
}

/// 7.6: `offset + data` above the size of the file in the manifest is
/// `INVALID_ARGUMENT`, and nothing is written.
#[tokio::test(flavor = "multi_thread")]
async fn e808b_write_past_size_refused() {
    let data = bytes(10);
    let m = manifest(&[("rows.json", &data)]);
    let w = opened(&m).await;
    let id = &m.move_id;
    let error = refused("move_write", write(&w, id, "rows.json", 0, bytes(11)).await);
    assert_eq!(error.code, ErrorCode::InvalidArgument as i32, "{error:?}");
    ok("move_write", write(&w, id, "rows.json", 0, data[..6].to_vec()).await);
    let error = refused("move_write", write(&w, id, "rows.json", 6, bytes(5)).await);
    assert_eq!(error.code, ErrorCode::InvalidArgument as i32, "{error:?}");
    assert_eq!(held(&w, id, "rows.json"), data[..6]);
    // Exactly to the end is taken.
    let end = ok("move_write", write(&w, id, "rows.json", 6, data[6..].to_vec()).await);
    assert_eq!((end.received, end.written), (10, true));
    w.registry.shutdown().await;
}

/// 7.6: `NOT_FOUND` for a move that is not here and for a file that is not
/// in its stored manifest; a name is never a path.
#[tokio::test(flavor = "multi_thread")]
async fn e808b_write_unknown_file() {
    let m = manifest(&[("repo.bundle", b"abc")]);
    let w = opened(&m).await;
    let id = &m.move_id;
    for file in ["rows.json", "lost.json", "../repo.bundle", "unpacked/x", ""] {
        let error = refused("move_write", write(&w, id, file, 0, b"a".to_vec()).await);
        assert_eq!(error.code, ErrorCode::NotFound as i32, "{file:?}: {error:?}");
    }
    let error = refused("move_write", write(&w, &new_id(), "repo.bundle", 0, b"a".to_vec()).await);
    assert_eq!(error.code, ErrorCode::NotFound as i32, "{error:?}");
    let entries: Vec<String> = std::fs::read_dir(move_folder(&w, id))
        .expect("the folder of the move")
        .map(|entry| entry.expect("entry").file_name().to_string_lossy().into_owned())
        .collect();
    assert!(entries.iter().all(|name| name == "repo.bundle"), "{entries:?}");
    assert!(!w.top.join("root/state/repo.bundle").exists());
    w.registry.shutdown().await;
}

// ---------------------------------------------------------------- 7.9

/// 7.9 on the target, before step 5: the folder of the move goes, the row
/// is `cancelled`; a write is then refused, a begin says `CANCELLED`, a
/// second cancel is done.
#[tokio::test(flavor = "multi_thread")]
async fn e808b_cancel_drops_files() {
    let data = bytes(64);
    let m = manifest(&[("repo.bundle", &data)]);
    let w = opened(&m).await;
    let id = &m.move_id;
    ok("move_write", write(&w, id, "repo.bundle", 0, data[..32].to_vec()).await);
    let intent = finish_at(&w, &m, 2);

    ok("move_cancel", cancel(&w, id).await);

    assert!(!move_folder(&w, id).exists(), "the folder of the move is removed");
    assert_eq!(row_state(&w, id), MoveRowState::Cancelled);
    let open = w.store.lock().expect("lock").open_intents().expect("read");
    assert!(
        open.iter().all(|row| row.intent_id != intent),
        "the intent of the move is closed: {open:?}"
    );
    let error = refused("move_write", write(&w, id, "repo.bundle", 32, data[32..].to_vec()).await);
    assert_error(&error, ErrorCode::FailedPrecondition, NOT_OPEN);
    let status = ok("move_in_begin", begin(&w, &m, PERSONAL, "", false).await);
    assert_eq!(status.state(), MoveState::Cancelled);
    ok("move_cancel again", cancel(&w, id).await);
    w.registry.shutdown().await;
}

/// 7.9: from step 5 of `move_in_finish` on, a cancel is refused (the
/// workspace row exists: finish it, or remove the half-made copy), and
/// nothing is removed; a write is refused once the finish began.
#[tokio::test(flavor = "multi_thread")]
async fn e808b_cancel_after_step_5_refused() {
    let data = bytes(16);
    let m = manifest(&[("repo.bundle", &data)]);
    let w = opened(&m).await;
    let id = &m.move_id;
    ok("move_write", write(&w, id, "repo.bundle", 0, data.clone()).await);
    finish_at(&w, &m, 5);

    let error = refused("move_cancel", cancel(&w, id).await);
    assert_error(&error, ErrorCode::FailedPrecondition, PAST_CANCEL);
    assert_eq!(row_state(&w, id), MoveRowState::Open);
    assert_eq!(held(&w, id, "repo.bundle"), data, "nothing is removed");
    let error = refused("move_write", write(&w, id, "repo.bundle", 16, Vec::new()).await);
    assert_error(&error, ErrorCode::FailedPrecondition, NOT_OPEN);
    w.registry.shutdown().await;
}

/// 7.9: a finished move is never cancelled.
#[tokio::test(flavor = "multi_thread")]
async fn e808b_cancel_finished_refused() {
    let m = manifest(&[("repo.bundle", b"abc")]);
    let w = opened(&m).await;
    let id = &m.move_id;
    w.store
        .lock()
        .expect("lock")
        .end_move(id, MoveRowState::Finished, 3_000)
        .expect("finished");
    let error = refused("move_cancel", cancel(&w, id).await);
    assert_error(&error, ErrorCode::FailedPrecondition, FINISHED);
    assert_eq!(row_state(&w, id), MoveRowState::Finished);
    w.registry.shutdown().await;
}

/// 7.7 step 4 (named `e808a_new_move_replaces_stale_open` in 15.2; it calls
/// this card's cancel): an open move of the same workspace with another
/// `move_id` that has not begun step 5 is cancelled first, and the new one
/// opens; one that has begun step 5 is the lack `WORKSPACE`, and nothing
/// opens.
#[tokio::test(flavor = "multi_thread")]
async fn e808b_new_move_replaces_stale_open() {
    let first = manifest(&[("repo.bundle", b"first")]);
    let w = opened(&first).await;
    ok("move_write", write(&w, &first.move_id, "repo.bundle", 0, b"fir".to_vec()).await);

    let mut second = manifest(&[("repo.bundle", b"second")]);
    second.workspace_id = first.workspace_id.clone();
    let status = ok("move_in_begin", begin(&w, &second, PERSONAL, "", false).await);
    assert_eq!(status.move_id, second.move_id, "the new move opens: {:?}", status.lacks);
    assert_eq!(row_state(&w, &first.move_id), MoveRowState::Cancelled);
    assert!(!move_folder(&w, &first.move_id).exists(), "the stale move is cancelled");
    assert_eq!(row_state(&w, &second.move_id), MoveRowState::Open);

    // The second reached step 5: a third is refused, and the second stays.
    finish_at(&w, &second, 5);
    let mut third = manifest(&[("repo.bundle", b"third")]);
    third.workspace_id = first.workspace_id.clone();
    let status = ok("move_in_begin", begin(&w, &third, PERSONAL, "", false).await);
    assert_eq!(
        status.lacks.iter().map(|lack| lack.kind()).collect::<Vec<_>>(),
        vec![MoveLackKind::Workspace]
    );
    assert!(status.move_id.is_empty());
    assert_eq!(row_state(&w, &second.move_id), MoveRowState::Open);
    let rows = w.store.lock().expect("lock").moves().expect("read");
    assert!(rows.iter().all(|row| row.move_id != third.move_id), "{rows:?}");
    w.registry.shutdown().await;
}
