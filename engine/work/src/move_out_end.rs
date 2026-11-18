//! Card E806c. The source of a move, the end: `move_read`,
//! `move_out_finish`, `move_cancel` of a move whose row here is of the side
//! `out`, and what a start of the engine does with an intent `move_out`
//! (CONTRACTS-8.md 7.6, 7.8, 7.9, 7.10).
//!
//! One command of a workspace at a time, as `move_out.rs`: each command
//! here takes the line of the workspace (`Engine::archive_line`) around its
//! own steps, and never while it calls `move_out_back`, which takes it
//! itself.

use std::io::{Read, Seek, SeekFrom};
use std::os::unix::fs::OpenOptionsExt;
use std::path::Path;

use pitwall_core::EngineError;
use pitwall_core::limits::MOVE_CHUNK_BYTES;
use pitwall_protocol::ids::is_valid_id;
use pitwall_protocol::pb;
use pitwall_protocol::pb::{ErrorCode, WorkspaceState, WorkspaceStep};
use pitwall_store::{IntentRow, MoveRow, MoveRowState, MoveSide};
use prost::Message;

use crate::engine::{Engine, MOVE_OUT, failed, now_ms};
use crate::move_package::LOST_JSON;

/// The text of a cancel of a move that finished here (7.9).
pub const FINISHED: &str = "the move finished on this host";
/// The text of `move_read` or `move_out_finish` of a move that is not
/// prepared here as `out` (7.6, 7.8).
pub const NOT_PREPARED: &str = "the move is not prepared on this host";

/// The step of the intent `move_out` at which a move is prepared (7.3 step
/// 5), and the one at which `move_out_finish` began (7.8).
const PREPARED: u32 = 5;
const FINISHING: u32 = 6;

fn not_prepared() -> EngineError {
    failed(ErrorCode::FailedPrecondition, NOT_PREPARED)
}

fn no_move(move_id: &str) -> EngineError {
    EngineError::not_found(format!("no move {move_id} on this host"))
}

/// The row of `move_id`, of the side `out`. `NOT_FOUND`: no such row, or an
/// ID that is not a UUID (the folder of a move is built from the ID, and
/// from nothing else). `NOT_PREPARED`: a row of the side `in`.
fn out_row(engine: &Engine, move_id: &str) -> Result<MoveRow, EngineError> {
    if !is_valid_id(move_id) {
        return Err(no_move(move_id));
    }
    let row = engine.store(|s| s.move_row(move_id))?.ok_or_else(|| no_move(move_id))?;
    if row.side != MoveSide::Out {
        return Err(not_prepared());
    }
    Ok(row)
}

/// True for a row whose prepare reached step 5 and that is not finished or
/// cancelled: its package is whole on the disk.
fn is_prepared(row: &MoveRow) -> bool {
    row.state == MoveRowState::Open && !row.manifest.is_empty()
}

/// The open intents `move_out` of a workspace.
fn out_intents(engine: &Engine, workspace_id: &str) -> Result<Vec<IntentRow>, EngineError> {
    Ok(engine
        .store(|s| s.open_intents())?
        .into_iter()
        .filter(|intent| intent.kind == MOVE_OUT && intent.subject_id == workspace_id)
        .collect())
}

/// At most `MOVE_CHUNK_BYTES` of the file at `path` from `offset`; nothing
/// at or past its end, which is `bytes` of the manifest at most (an offset
/// above `i64::MAX` cannot be sought to). A link at `path`, or anything but
/// a regular file, is refused.
fn read_chunk(path: &Path, offset: u64, bytes: u64) -> std::io::Result<Vec<u8>> {
    let mut file = std::fs::OpenOptions::new()
        .read(true)
        .custom_flags(rustix::fs::OFlags::NOFOLLOW.bits() as i32)
        .open(path)?;
    let meta = file.metadata()?;
    if !meta.is_file() {
        return Err(std::io::Error::other("a file of the package is not a regular file"));
    }
    let length = meta.len().min(bytes);
    if offset >= length {
        return Ok(Vec::new());
    }
    let size = (length - offset).min(MOVE_CHUNK_BYTES as u64);
    file.seek(SeekFrom::Start(offset))?;
    // At most `MOVE_CHUNK_BYTES`: the cast loses nothing.
    let mut data = Vec::with_capacity(size as usize);
    file.take(size).read_to_end(&mut data)?;
    Ok(data)
}

/// Removes every entry of the package folder but `lost.json` (7.4: "Remove
/// the old copy" compares with it, card E809d). Links are removed as links.
/// A folder or an entry that is gone already is no error: a finish runs
/// again.
fn empty_but_lost(folder: &Path) -> std::io::Result<()> {
    let entries = match std::fs::read_dir(folder) {
        Ok(entries) => entries,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(()),
        Err(error) => return Err(error),
    };
    for entry in entries {
        let entry = entry?;
        if entry.file_name() == LOST_JSON {
            continue;
        }
        let path = entry.path();
        let removed = if entry.file_type()?.is_dir() {
            std::fs::remove_dir_all(&path)
        } else {
            std::fs::remove_file(&path)
        };
        match removed {
            Err(error) if error.kind() != std::io::ErrorKind::NotFound => return Err(error),
            _ => {}
        }
    }
    Ok(())
}

impl Engine {
    /// `move_read` (7.6): at most `MOVE_CHUNK_BYTES` of the file `file` of
    /// the package from `offset`, read on a blocking thread; empty `data` at
    /// or past its end. `NOT_FOUND`: no move with this ID here, or a `file`
    /// that is not in its stored manifest. `FAILED_PRECONDITION`
    /// `NOT_PREPARED`: the move is not prepared here as `out` (no manifest
    /// yet, finished, cancelled, or a row of the side `in`).
    pub(crate) async fn move_read(&self, ask: pb::MoveRead) -> Result<pb::MoveChunk, EngineError> {
        let row = out_row(self, &ask.move_id)?;
        // A finish or a cancel removes the package: never in the middle of a
        // read.
        let line = self.archive_line(&row.workspace_id);
        let _one = line.lock().await;
        let row = out_row(self, &ask.move_id)?;
        // A finish that began wrote `MOVED`: the package is not read any more.
        let moving = self
            .store(|s| s.workspace(&row.workspace_id))?
            .is_some_and(|workspace| workspace.state == WorkspaceState::Moving as i32 && workspace.move_id == row.move_id);
        if !is_prepared(&row) || !moving {
            return Err(not_prepared());
        }
        let manifest =
            pb::MoveManifest::decode(row.manifest.as_slice()).map_err(|error| EngineError::internal("the manifest of a move", error))?;
        // The name is compared as text with the names of the manifest; only
        // a name of the manifest is joined to the folder.
        let Some(file) = manifest.files.iter().find(|file| file.name == ask.file) else {
            return Err(EngineError::not_found(format!(
                "no file {:?} in the move {}",
                ask.file, row.move_id
            )));
        };
        let (path, bytes) = (self.paths().move_folder(&row.move_id).join(&file.name), file.bytes);
        let offset = ask.offset;
        let data = tokio::task::spawn_blocking(move || read_chunk(&path, offset, bytes))
            .await
            .map_err(|error| EngineError::internal("read a file of a package", error))?
            .map_err(|error| {
                tracing::error!(%error, move_id = %row.move_id, file = %ask.file, offset, "a file of a package could not be read");
                EngineError::internal("read a file of a package", error)
            })?;
        tracing::debug!(move_id = %row.move_id, file = %ask.file, offset, size = data.len(), "a chunk of a package was read");
        Ok(pb::MoveChunk {
            file: ask.file,
            offset,
            data,
        })
    }

    /// `move_out_finish` (7.8), once the target answered `READY` (the app
    /// sends it; the source trusts it). Refused (`FAILED_PRECONDITION`
    /// `NOT_PREPARED`) unless the move is prepared here; `NOT_FOUND` for no
    /// such move. A finished move answers the workspace as it is. Steps,
    /// with the intent `move_out` at step 6: state `MOVED`,
    /// `moved_to_host_id` the `target_host_id` of the row, `moved_ms` now,
    /// `move_id` cleared, no step; the port block free (the unique index of
    /// ports leaves out `MOVED`); `state/moves/<move_id>/` removed except
    /// `lost.json`; the row `finished` (it keeps the manifest); the intent
    /// closed; the workspace published. The worktree stays as the old copy.
    pub(crate) async fn move_out_finish(&self, ask: pb::MoveOutFinish) -> Result<pb::Workspace, EngineError> {
        let row = out_row(self, &ask.move_id)?;
        let line = self.archive_line(&row.workspace_id);
        let _one = line.lock().await;
        // Again under the line: a cancel or a finish may have run meanwhile.
        let row = out_row(self, &ask.move_id)?;
        let id = row.workspace_id.clone();
        match row.state {
            MoveRowState::Finished => return self.workspace(&id),
            _ if !is_prepared(&row) => return Err(not_prepared()),
            _ => {}
        }
        let mut workspace = self.workspace(&id)?;
        // `MOVED` with the row still open: a finish that stopped after the
        // write of the workspace goes on from there.
        let moving = workspace.state == WorkspaceState::Moving as i32 && workspace.move_id == row.move_id;
        if !moving && workspace.state != WorkspaceState::Moved as i32 {
            tracing::error!(move_id = %row.move_id, workspace = %id, state = workspace.state, "a prepared move of a workspace that is not moving is not finished");
            return Err(not_prepared());
        }
        let intent = match out_intents(self, &id)?.into_iter().next() {
            Some(intent) => intent.intent_id,
            None => self.store(|s| s.open_intent(MOVE_OUT, &id, now_ms()))?,
        };
        self.store(|s| s.set_intent_step(&intent, FINISHING))?;
        if moving {
            workspace.state = WorkspaceState::Moved as i32;
            workspace.step = WorkspaceStep::Unspecified as i32;
            workspace.error = None;
            workspace.move_id = String::new();
            workspace.moved_to_host_id = row.target_host_id.clone();
            workspace.moved_ms = now_ms();
            self.store(|s| s.update_workspace(&workspace))?;
            self.publish_workspace(&workspace);
        }
        let folder = self.paths().move_folder(&row.move_id);
        tokio::task::spawn_blocking(move || empty_but_lost(&folder))
            .await
            .map_err(|error| EngineError::internal("remove the package of a move", error))?
            .map_err(|error| {
                tracing::error!(%error, move_id = %row.move_id, "the package of a finished move could not be removed: the finish goes on at its next run");
                EngineError::internal("remove the package of a move", error)
            })?;
        self.store(|s| {
            s.end_move(&row.move_id, MoveRowState::Finished, now_ms())?;
            s.close_intent(&intent, now_ms())
        })?;
        tracing::info!(move_id = %row.move_id, workspace = %id, "a move finished on this host as its source");
        self.workspace(&id)
    }

    /// `move_cancel` of a move whose row here is of the side `out` (7.9):
    /// while it is open (prepared or in steps 1 to 5 of prepare),
    /// `move_out_back`; a cancelled row: done; a finished row:
    /// `FAILED_PRECONDITION` `FINISHED`.
    pub(crate) async fn move_cancel_out(&self, row: &MoveRow) -> Result<(), EngineError> {
        match row.state {
            MoveRowState::Cancelled => Ok(()),
            MoveRowState::Finished => Err(failed(ErrorCode::FailedPrecondition, FINISHED)),
            // It reads the row again under the line of the workspace, and
            // refuses a move whose finish began.
            MoveRowState::Open => self.move_out_back(&row.move_id).await.map(|_| ()),
        }
    }
}

/// An intent `move_out` that a start of the engine finds (7.10), before the
/// chats are read. At steps 1 to 4: back to `READY` (`move_out_back`), the
/// answer `None`. At step 5: the move stays prepared, the intent open, the
/// answer `None`. At step 6: the answer is the intent, and `go_on` runs
/// `move_out_finish` beside the start. Nothing is removed but what
/// `move_out_back` removes. A failure is logged with its cause and leaves
/// the intent open.
///
/// At steps 1 to 5, an intent whose workspace has no open move of the side
/// `out` is closed: its prepare wrote no row yet, or a way back stopped
/// before it closed the intent.
pub(crate) async fn intent_at_start(engine: &Engine, intent: IntentRow) -> Option<IntentRow> {
    let id = intent.subject_id.clone();
    match intent.step {
        step if step > PREPARED => Some(intent),
        step => {
            match engine.store(|s| s.open_move_of(&id, MoveSide::Out)) {
                Ok(Some(_)) if step == PREPARED => {}
                Ok(Some(row)) => match engine.move_out_back(&row.move_id).await {
                    Ok(_) => {
                        tracing::info!(move_id = %row.move_id, workspace = %id, step, "a move that was being prepared went back to READY")
                    }
                    Err(error) => {
                        tracing::error!(%error, move_id = %row.move_id, workspace = %id, step, "a move that was being prepared could not go back to READY")
                    }
                },
                // The prepare stopped before it wrote its row (step 1), or a
                // way back stopped before it closed the intent (any step to
                // 5): nothing else holds the workspace.
                Ok(None) => {
                    if let Err(error) = engine.store(|s| s.close_intent(&intent.intent_id, now_ms())) {
                        tracing::error!(%error, workspace = %id, step, "the intent of a move with no open row could not be closed");
                    }
                }
                Err(error) => tracing::error!(%error, workspace = %id, step, "the move of an intent move_out could not be read"),
            }
            None
        }
    }
}

/// Goes on with `move_out_finish` from step 6 for an intent that
/// `intent_at_start` answered, once the engine is whole. A failure is
/// logged with its cause.
pub(crate) async fn go_on(engine: Engine, intent: IntentRow) {
    let id = intent.subject_id.clone();
    match engine.store(|s| s.open_move_of(&id, MoveSide::Out)) {
        Ok(Some(row)) => {
            let ask = pb::MoveOutFinish {
                move_id: row.move_id.clone(),
            };
            match engine.move_out_finish(ask).await {
                Ok(_) => {
                    tracing::info!(move_id = %row.move_id, workspace = %id, "a finish of a move went on after the start of the engine, to the end")
                }
                Err(error) => {
                    tracing::error!(%error, move_id = %row.move_id, workspace = %id, "a finish of a move did not go on after the start of the engine; its intent stays open")
                }
            }
        }
        // The finish ended its row before it closed the intent.
        Ok(None) => {
            if let Err(error) = engine.store(|s| s.close_intent(&intent.intent_id, now_ms())) {
                tracing::error!(%error, workspace = %id, "the intent of a finished move could not be closed");
            }
        }
        Err(error) => tracing::error!(%error, workspace = %id, "the move of an intent move_out could not be read"),
    }
}

/// The worlds of the acceptance tests, for the tests below that need a
/// whole engine and a real prepare.
#[cfg(test)]
#[allow(clippy::duplicate_mod)]
#[path = "../tests/common/mod.rs"]
mod common;

#[cfg(test)]
mod tests {
    use pitwall_protocol::ids::new_id;

    use super::common::archive_world::work;
    use super::common::engine_world::EngineWorld;
    use super::common::move_world::{assert_error, intents, move_folder, ok, out_finish, prepare, read, refused};
    use super::*;

    fn row(side: MoveSide, state: MoveRowState, manifest: Vec<u8>) -> MoveRow {
        MoveRow {
            move_id: new_id(),
            workspace_id: new_id(),
            side,
            manifest,
            include_shared: Vec::new(),
            target_host_id: new_id(),
            organization_id: String::new(),
            project_id: String::new(),
            state,
            created_ms: 1,
            done_ms: (state != MoveRowState::Open).then_some(2),
        }
    }

    fn insert(w: &EngineWorld, row: &MoveRow) {
        w.store.lock().expect("lock").insert_move(row).expect("the row");
    }

    fn stored_row(w: &EngineWorld, move_id: &str) -> MoveRow {
        w.store.lock().expect("lock").move_row(move_id).expect("read").expect("the row")
    }

    /// The only open intent `move_out`, with its step.
    fn out_intent(w: &EngineWorld) -> IntentRow {
        let open = w.store.lock().expect("lock").open_intents().expect("read");
        let mut found: Vec<IntentRow> = open.into_iter().filter(|intent| intent.kind == MOVE_OUT).collect();
        assert_eq!(found.len(), 1, "{found:?}");
        found.remove(0)
    }

    fn at_step(w: &EngineWorld, mut intent: IntentRow, step: u32) -> IntentRow {
        w.store
            .lock()
            .expect("lock")
            .set_intent_step(&intent.intent_id, step)
            .expect("the step");
        intent.step = step;
        intent
    }

    /// 7.6, 7.8: a row of the side `in` (even with a manifest that names the
    /// file), and an open row of the side `out` whose manifest is still
    /// empty (steps 1 to 4 of prepare), are not prepared here: a read and a
    /// finish are `NOT_PREPARED`, though the file is on the disk.
    #[tokio::test(flavor = "multi_thread")]
    async fn e806c_read_not_prepared_rows() {
        let w = EngineWorld::new("exit 1").await;
        let manifest = pb::MoveManifest {
            files: vec![pb::MoveFile {
                name: "repo.bundle".into(),
                bytes: 3,
                ..Default::default()
            }],
            ..Default::default()
        };
        let incoming = row(MoveSide::In, MoveRowState::Open, manifest.encode_to_vec());
        let early = row(MoveSide::Out, MoveRowState::Open, Vec::new());
        for row in [&incoming, &early] {
            insert(&w, row);
            let folder = move_folder(&w, &row.move_id);
            std::fs::create_dir_all(&folder).expect("the folder");
            std::fs::write(folder.join("repo.bundle"), "abc").expect("a file");

            let error = refused("move_read", read(&w, &row.move_id, "repo.bundle", 0).await);
            assert_error(&error, ErrorCode::FailedPrecondition, NOT_PREPARED);
            let error = refused("move_out_finish", out_finish(&w, &row.move_id).await);
            assert_error(&error, ErrorCode::FailedPrecondition, NOT_PREPARED);
            assert_eq!(&stored_row(&w, &row.move_id), row, "nothing changed");
            assert!(folder.join("repo.bundle").exists());
        }
        w.registry.shutdown().await;
    }

    /// 7.9: a cancel of a row that is cancelled is done, and changes
    /// nothing; one of a finished row is `FINISHED`.
    #[tokio::test(flavor = "multi_thread")]
    async fn e806c_cancel_of_a_cancelled_row_is_done() {
        let w = EngineWorld::new("exit 1").await;
        let cancelled = row(MoveSide::Out, MoveRowState::Cancelled, vec![1]);
        let finished = row(MoveSide::Out, MoveRowState::Finished, vec![1]);
        insert(&w, &cancelled);
        insert(&w, &finished);

        w.engine.move_cancel_out(&cancelled).await.expect("done");
        assert_eq!(stored_row(&w, &cancelled.move_id), cancelled);
        let error = w.engine.move_cancel_out(&finished).await.expect_err("finished");
        assert_eq!((error.code, error.message.as_str()), (ErrorCode::FailedPrecondition, FINISHED));
        assert_eq!(stored_row(&w, &finished.move_id), finished);
        w.registry.shutdown().await;
    }

    /// 7.10: at steps 2 and 3 a start goes back to `READY` (7.3); at step 5
    /// the move stays prepared and the intent open; at step 6 the answer is
    /// the intent and nothing changes yet (`go_on` finishes). An intent of
    /// step 1 whose prepare wrote no row yet, and one of step 5 whose way
    /// back cancelled the row but stopped before it closed the intent, are
    /// closed, and nothing else changes.
    #[tokio::test(flavor = "multi_thread")]
    async fn e806c_start_rule_at_each_step() {
        let w = EngineWorld::new("exit 1").await;
        let work = work(&w).await;
        let id = work.id().to_string();
        for step in [2, 3] {
            let manifest = ok("move_out_prepare", prepare(&w, &id, &new_id(), &[], false).await);
            let intent = at_step(&w, out_intent(&w), step);

            assert!(intent_at_start(&w.engine, intent).await.is_none(), "step {step}");

            let stored = w.stored_workspace(&id);
            assert_eq!(stored.state, WorkspaceState::Ready as i32, "step {step}: {stored:?}");
            assert_eq!((stored.move_id.as_str(), stored.moved_to_host_id.as_str()), ("", ""));
            assert!(!move_folder(&w, &manifest.move_id).exists(), "step {step}");
            assert_eq!(stored_row(&w, &manifest.move_id).state, MoveRowState::Cancelled);
            assert!(intents(&w).is_empty(), "step {step}: {:?}", intents(&w));
            assert!(work.folder.join("README.md").exists(), "the worktree stays");
        }

        let manifest = ok("move_out_prepare", prepare(&w, &id, &new_id(), &[], false).await);
        let still_prepared = |step: u32| {
            let stored = w.stored_workspace(&id);
            assert_eq!(
                (stored.state, stored.move_id.as_str()),
                (WorkspaceState::Moving as i32, manifest.move_id.as_str()),
                "step {step}"
            );
            assert!(move_folder(&w, &manifest.move_id).join("repo.bundle").exists(), "step {step}");
            assert_eq!(stored_row(&w, &manifest.move_id).state, MoveRowState::Open, "step {step}");
            assert_eq!(intents(&w), vec![(MOVE_OUT.to_string(), id.clone(), step)]);
        };
        let intent = out_intent(&w);
        assert_eq!(intent.step, PREPARED);
        assert!(intent_at_start(&w.engine, intent).await.is_none());
        still_prepared(PREPARED);
        let intent = at_step(&w, out_intent(&w), FINISHING);
        assert_eq!(intent_at_start(&w.engine, intent.clone()).await, Some(intent));
        still_prepared(FINISHING);
        w.registry.shutdown().await;

        let w = EngineWorld::new("exit 1").await;
        let cancelled = row(MoveSide::Out, MoveRowState::Cancelled, vec![1]);
        insert(&w, &cancelled);
        for (step, subject) in [(1, new_id()), (PREPARED, cancelled.workspace_id.clone())] {
            let intent = {
                let store = w.store.lock().expect("lock");
                let intent = store.open_intent(MOVE_OUT, &subject, now_ms()).expect("an intent");
                store.set_intent_step(&intent, step).expect("the step");
                intent
            };
            let intent = IntentRow {
                intent_id: intent,
                kind: MOVE_OUT.to_string(),
                subject_id: subject,
                step,
                created_ms: now_ms(),
                done_ms: None,
            };
            assert!(intent_at_start(&w.engine, intent).await.is_none(), "step {step}");
            assert!(intents(&w).is_empty(), "step {step}: {:?}", intents(&w));
        }
        assert_eq!(stored_row(&w, &cancelled.move_id), cancelled);
        w.registry.shutdown().await;
    }

    /// 7.8, each step can run again: a finish that stopped after it wrote
    /// `MOVED` and emptied the package folder, here with the folder gone
    /// whole, ends the row and closes the intent, and keeps the workspace
    /// as that run wrote it. A finish that stopped after the row was
    /// finished: `go_on` closes its intent and changes nothing else.
    #[tokio::test(flavor = "multi_thread")]
    async fn e806c_finish_runs_again_without_its_folder() {
        let w = EngineWorld::new("exit 1").await;
        let work = work(&w).await;
        let id = work.id().to_string();
        let target = new_id();
        let manifest = ok("move_out_prepare", prepare(&w, &id, &target, &[], false).await);
        at_step(&w, out_intent(&w), FINISHING);
        let mut moved = w.stored_workspace(&id);
        moved.state = WorkspaceState::Moved as i32;
        moved.step = WorkspaceStep::Unspecified as i32;
        moved.move_id = String::new();
        moved.moved_to_host_id = target.clone();
        moved.moved_ms = 1_234;
        w.store.lock().expect("lock").update_workspace(&moved).expect("MOVED");
        std::fs::remove_dir_all(move_folder(&w, &manifest.move_id)).expect("the folder goes");

        let answer = ok("move_out_finish", out_finish(&w, &manifest.move_id).await);

        assert_eq!(answer, moved, "the workspace as the first run wrote it");
        assert_eq!(w.stored_workspace(&id), moved);
        assert_eq!(stored_row(&w, &manifest.move_id).state, MoveRowState::Finished);
        assert!(intents(&w).is_empty(), "{:?}", intents(&w));
        assert!(!move_folder(&w, &manifest.move_id).exists(), "nothing is made again");

        let left = {
            let store = w.store.lock().expect("lock");
            let intent = store.open_intent(MOVE_OUT, &id, now_ms()).expect("an intent");
            store.set_intent_step(&intent, FINISHING).expect("the step");
            intent
        };
        go_on(w.engine.clone(), out_intent(&w)).await;
        assert!(intents(&w).is_empty(), "{left} stays open: {:?}", intents(&w));
        assert_eq!(w.stored_workspace(&id), moved);
        w.registry.shutdown().await;
    }

    /// 7.6, 7.8: a prepared row whose workspace is not `MOVING` with this
    /// move is not prepared: a finish and a read are refused and nothing
    /// changes. Back in `MOVING` with no open intent, the finish opens its
    /// intent and closes it at the end.
    #[tokio::test(flavor = "multi_thread")]
    async fn e806c_finish_refused_unless_moving() {
        let w = EngineWorld::new("exit 1").await;
        let work = work(&w).await;
        let id = work.id().to_string();
        let manifest = ok("move_out_prepare", prepare(&w, &id, &new_id(), &[], false).await);
        let moving = w.stored_workspace(&id);
        let mut ready = moving.clone();
        ready.state = WorkspaceState::Ready as i32;
        ready.move_id = String::new();
        w.store.lock().expect("lock").update_workspace(&ready).expect("READY");

        let error = refused("move_out_finish", out_finish(&w, &manifest.move_id).await);
        assert_error(&error, ErrorCode::FailedPrecondition, NOT_PREPARED);
        let error = refused("move_read", read(&w, &manifest.move_id, "repo.bundle", 0).await);
        assert_error(&error, ErrorCode::FailedPrecondition, NOT_PREPARED);
        assert_eq!(w.stored_workspace(&id), ready);
        assert_eq!(intents(&w), vec![(MOVE_OUT.to_string(), id.clone(), PREPARED)]);
        assert_eq!(stored_row(&w, &manifest.move_id).state, MoveRowState::Open);
        assert!(move_folder(&w, &manifest.move_id).join("repo.bundle").exists());

        w.store.lock().expect("lock").update_workspace(&moving).expect("MOVING");
        let intent = out_intent(&w).intent_id;
        w.store.lock().expect("lock").close_intent(&intent, now_ms()).expect("closed");
        let moved = ok("move_out_finish", out_finish(&w, &manifest.move_id).await);
        assert_eq!(moved.state, WorkspaceState::Moved as i32, "{moved:?}");
        assert_eq!(stored_row(&w, &manifest.move_id).state, MoveRowState::Finished);
        assert!(intents(&w).is_empty(), "{:?}", intents(&w));
        w.registry.shutdown().await;
    }

    /// A chunk at the end of a file holds what is left; the end is the size
    /// of the manifest when the file is longer; an offset that cannot be
    /// sought to is past the end. A link, or a folder, at the name is
    /// refused.
    #[test]
    fn e806c_chunk_of_a_short_file() {
        let top = tempfile::tempdir().expect("a folder");
        let path = top.path().join("f");
        std::fs::write(&path, b"0123456789").expect("write");
        assert_eq!(read_chunk(&path, 0, 10).expect("read"), b"0123456789");
        assert_eq!(read_chunk(&path, 7, 10).expect("read"), b"789");
        assert_eq!(read_chunk(&path, 0, 4).expect("read"), b"0123");
        assert_eq!(read_chunk(&path, 2, 4).expect("read"), b"23");
        assert!(read_chunk(&path, 4, 4).expect("read").is_empty());
        assert_eq!(read_chunk(&path, 7, u64::MAX).expect("read"), b"789");
        assert!(read_chunk(&path, 10, 10).expect("read").is_empty());
        assert!(read_chunk(&path, i64::MAX as u64 + 1, u64::MAX).expect("read").is_empty());
        assert!(read_chunk(&path, u64::MAX, u64::MAX).expect("read").is_empty());

        let link = top.path().join("link");
        std::os::unix::fs::symlink(&path, &link).expect("a link");
        read_chunk(&link, 0, 10).expect_err("a link is not opened");
        read_chunk(top.path(), 0, 10).expect_err("a folder is not a file of a package");
    }

    /// The folder of a finished move keeps `lost.json` only; a link is
    /// removed as a link; a folder that is gone is no error.
    #[test]
    fn e806c_empty_but_lost_follows_no_link() {
        let top = tempfile::tempdir().expect("a folder");
        let folder = top.path().join("move");
        let elsewhere = top.path().join("elsewhere");
        std::fs::create_dir_all(folder.join("unpacked/deep")).expect("folders");
        std::fs::create_dir_all(&elsewhere).expect("folders");
        std::fs::write(elsewhere.join("keep.txt"), "keep").expect("write");
        std::fs::write(folder.join(LOST_JSON), "[]").expect("write");
        std::fs::write(folder.join("repo.bundle"), "b").expect("write");
        std::fs::write(folder.join("unpacked/deep/x"), "x").expect("write");
        std::os::unix::fs::symlink(&elsewhere, folder.join("link")).expect("a link");

        empty_but_lost(&folder).expect("emptied");
        let left: Vec<String> = std::fs::read_dir(&folder)
            .expect("read")
            .map(|entry| entry.expect("entry").file_name().to_string_lossy().into_owned())
            .collect();
        assert_eq!(left, [LOST_JSON]);
        assert!(elsewhere.join("keep.txt").exists(), "nothing through the link");
        empty_but_lost(&top.path().join("gone")).expect("a folder that is gone");
    }
}
