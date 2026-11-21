//! Card E808b. The target of a move: `move_write`, and `move_cancel` of a
//! move whose row here is of the side `in` (CONTRACTS-8.md 7.6, 7.9).
//!
//! `received` of a file is its length on the disk, in
//! `state/moves/<move_id>/<file>`: there is no other record (7.6).
//!
//! Two writes of one move can come close together after a cut. Each one
//! reads the row, looks at the length on the disk and appends while it holds
//! the lock of its move (`move_lock`), on a blocking thread. A cancel removes
//! the folder and ends the row under the same lock, so a write that waited
//! for it finds the row cancelled.

use std::collections::BTreeMap;
use std::io::Write;
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, PoisonError, Weak};

use pitwall_core::EngineError;
use pitwall_core::limits::{MOVE_CHUNK_BYTES, TOOL_TIMEOUT};
use pitwall_protocol::ids::is_valid_id;
use pitwall_protocol::pb;
use pitwall_protocol::pb::ErrorCode;
use pitwall_store::{IntentRow, MoveRow, MoveRowState, MoveSide};
use prost::Message;

use crate::engine::{Engine, MOVE_IN, failed, now_ms};
use crate::move_in::normalized_origin;
use crate::move_out_end::FINISHED;
use crate::tools::run;

/// The text of a cancel from step 5 of `move_in_finish` on (7.9).
pub const PAST_CANCEL: &str = "the move is past the point where it can be cancelled on this host: finish it, or remove the half-made copy";
/// The text of a write to a move that is not open here (7.6).
pub const NOT_OPEN: &str = "the move is not open on this host";

const NO_MOVE: &str = "no move with this ID on this host";
const NO_FILE: &str = "no file of this name in the move";
const PAST_SIZE: &str = "the chunk goes past the size of the file in the manifest";

/// The step of the intent `move_in` that writes the workspace row (7.8 step
/// 5): from it on, a cancel removes nothing.
const ROW_STEP: u32 = 5;

/// The lock of the move whose folder is `folder`: one for each move in the
/// process, held on a blocking thread only. Keyed by the folder, so two
/// engines on two roots never share one. `move_in_finish` (card E809a) can
/// take and drop it once after it writes step 1, so no write is under way
/// when it reads the lengths.
pub(crate) fn move_lock(folder: &Path) -> Arc<Mutex<()>> {
    static LOCKS: Mutex<BTreeMap<PathBuf, Weak<Mutex<()>>>> = Mutex::new(BTreeMap::new());
    // Each change of the map is one call: a panic leaves it whole.
    let mut locks = LOCKS.lock().unwrap_or_else(PoisonError::into_inner);
    // A lock that no call holds any more goes.
    locks.retain(|_, lock| lock.strong_count() > 0);
    if let Some(lock) = locks.get(folder).and_then(Weak::upgrade) {
        return lock;
    }
    let lock = Arc::new(Mutex::new(()));
    locks.insert(folder.to_path_buf(), Arc::downgrade(&lock));
    lock
}

/// The open intents `move_in` of a workspace: `move_in_finish` began, and
/// the highest step says where it stands. Empty when it has none.
fn finish_intents(engine: &Engine, workspace_id: &str) -> Result<Vec<IntentRow>, EngineError> {
    Ok(engine
        .store(|s| s.open_intents())?
        .into_iter()
        .filter(|intent| intent.kind == MOVE_IN && intent.subject_id == workspace_id)
        .collect())
}

fn manifest_of(row: &MoveRow) -> Result<pb::MoveManifest, EngineError> {
    pb::MoveManifest::decode(row.manifest.as_slice()).map_err(|error| EngineError::internal("the manifest of a move", error))
}

/// Appends `data` to the file at `path` when the file holds `offset` bytes
/// now. The answer is its length on the disk after, and whether this call
/// wrote. A file that is not there holds 0 bytes; it is made (mode 0600, as
/// a new file, never through a link) only when there is something to write.
/// `whole`: the file reaches its size with this write, and gets `fsync`. A
/// write or an `fsync` that fails cuts the file back to `offset`, so the app
/// sends the chunk again. (A crash between the write and the `fsync` leaves
/// a whole file that was not synced; the hashes of the finish catch a tail
/// that a power cut lost.)
fn append(path: &Path, offset: u64, data: &[u8], whole: bool) -> std::io::Result<(u64, bool)> {
    let nofollow = rustix::fs::OFlags::NOFOLLOW.bits() as i32;
    let held = match std::fs::OpenOptions::new().append(true).custom_flags(nofollow).open(path) {
        Ok(file) => Some(file),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => None,
        Err(error) => return Err(error),
    };
    let length = match &held {
        Some(file) => {
            let meta = file.metadata()?;
            if !meta.is_file() {
                return Err(std::io::Error::other("a file of a move is not a regular file"));
            }
            meta.len()
        }
        None => 0,
    };
    if offset != length {
        return Ok((length, false));
    }
    if data.is_empty() {
        return Ok((length, true));
    }
    let mut file = match held {
        Some(file) => file,
        None => std::fs::OpenOptions::new()
            .append(true)
            .create_new(true)
            .mode(0o600)
            .custom_flags(nofollow)
            .open(path)?,
    };
    let done = file.write_all(data).and_then(|()| if whole { file.sync_all() } else { Ok(()) });
    if let Err(error) = done {
        if let Err(cut) = file.set_len(offset) {
            tracing::error!(error = %cut, offset, "a file of a move could not be cut back after a failed write: it holds part of a chunk");
        }
        return Err(error);
    }
    // At most `MOVE_CHUNK_BYTES` (checked before): the cast loses nothing.
    Ok((offset + data.len() as u64, true))
}

/// Sets every folder of the tree at `top` to 0700, a folder before what it
/// holds, and follows no link (a link is never a folder here). The pack
/// reader gives each folder the mode of the pack, and `remove_dir_all`
/// cannot empty a folder of 0500 or 0000, as `move_pack::discard` knows.
fn open_folders(top: &Path) -> std::io::Result<()> {
    let mut folders = vec![top.to_path_buf()];
    while let Some(folder) = folders.pop() {
        match std::fs::symlink_metadata(&folder) {
            Ok(meta) if meta.is_dir() => {}
            Ok(_) => continue,
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => continue,
            Err(error) => return Err(error),
        }
        std::fs::set_permissions(&folder, std::fs::Permissions::from_mode(0o700))?;
        for entry in std::fs::read_dir(&folder)? {
            let entry = entry?;
            if entry.file_type()?.is_dir() {
                folders.push(entry.path());
            }
        }
    }
    Ok(())
}

/// Removes the folder of a move, not through a link (`remove_dir_all`
/// removes a link as a link), its closed folders opened first. A folder
/// that is gone is no error. For the finish too (`unpacked/` again, step 14).
pub(crate) fn remove_folder(folder: &Path) -> std::io::Result<()> {
    open_folders(folder)?;
    match std::fs::remove_dir_all(folder) {
        Err(error) if error.kind() != std::io::ErrorKind::NotFound => Err(error),
        _ => Ok(()),
    }
}

impl Engine {
    /// `move_write` (7.6). `NOT_FOUND`: no move with this ID here, or a
    /// `file` that is not in its stored manifest. `FAILED_PRECONDITION`
    /// `NOT_OPEN`: the row is not open, or is of the side `out`, or
    /// `move_in_finish` began. `INVALID_ARGUMENT`: `data` above
    /// `MOVE_CHUNK_BYTES`, or `offset + data` above the size of that file in
    /// the manifest. `offset` not equal to the length of the file on the disk
    /// now: nothing is written, `written` false, `received` that length. Else
    /// the bytes are appended (the file is made with mode 0600 at offset 0),
    /// `written` true, and the file gets `fsync` when it reaches its size.
    /// The write runs on a blocking thread. Data is never logged.
    pub(crate) async fn move_write(&self, ask: pb::MoveWrite) -> Result<pb::MoveWritten, EngineError> {
        // The folder is built from the ID and from nothing else: a checked one.
        if !is_valid_id(&ask.move_id) {
            return Err(EngineError::not_found(NO_MOVE));
        }
        let engine = self.clone();
        tokio::task::spawn_blocking(move || engine.write_chunk(ask))
            .await
            .map_err(|error| EngineError::internal("write a file of a move", error))?
    }

    /// `move_write` on a blocking thread, under the lock of the move: the
    /// checks, then the length on the disk and the append as one step.
    fn write_chunk(&self, ask: pb::MoveWrite) -> Result<pb::MoveWritten, EngineError> {
        let folder = self.paths().move_folder(&ask.move_id);
        let lock = move_lock(&folder);
        // A panic while it was held left at most part of a chunk, which the
        // length on the disk says: a poisoned lock is taken as it is.
        let _one = lock.lock().unwrap_or_else(PoisonError::into_inner);
        let row = self
            .store(|s| s.move_row(&ask.move_id))?
            .ok_or_else(|| EngineError::not_found(NO_MOVE))?;
        if row.side != MoveSide::In || row.state != MoveRowState::Open || !finish_intents(self, &row.workspace_id)?.is_empty() {
            return Err(failed(ErrorCode::FailedPrecondition, NOT_OPEN));
        }
        let manifest = manifest_of(&row)?;
        // The name is compared as text with the names of the manifest; only
        // a name of the manifest is joined to the folder.
        let file = manifest
            .files
            .iter()
            .find(|file| file.name == ask.file)
            .ok_or_else(|| EngineError::not_found(NO_FILE))?;
        if ask.data.len() > MOVE_CHUNK_BYTES {
            return Err(EngineError::invalid(format!("a chunk holds at most {MOVE_CHUNK_BYTES} bytes")));
        }
        let size = ask.data.len() as u64;
        let end = ask
            .offset
            .checked_add(size)
            .filter(|end| *end <= file.bytes)
            .ok_or_else(|| EngineError::invalid(PAST_SIZE))?;
        let whole = end == file.bytes;
        let (received, written) = append(&folder.join(&file.name), ask.offset, &ask.data, whole).map_err(|error| {
            tracing::error!(%error, move_id = %row.move_id, file = %file.name, offset = ask.offset, size, "a chunk of a move could not be written");
            EngineError::internal("write a file of a move", error)
        })?;
        tracing::debug!(move_id = %row.move_id, file = %file.name, offset = ask.offset, size, received, written, "a chunk of a move");
        if written && whole && size > 0 {
            tracing::info!(move_id = %row.move_id, file = %file.name, size = file.bytes, "a file of a move arrived whole");
        }
        Ok(pb::MoveWritten {
            file: file.name.clone(),
            received,
            written,
        })
    }

    /// `move_cancel` of a move whose row here is of the side `in` (7.9).
    /// Open and `move_in_finish` not at step 5: `state/moves/<move_id>/` and
    /// `refs/pitwall/move/<move_id>/head` (in the main folder of the project,
    /// when one is known) removed, the row `cancelled`, an intent `move_in`
    /// of the move closed; a project made in step 3 and the checkpoint refs
    /// of step 4 stay. From step 5 on: `FAILED_PRECONDITION` `PAST_CANCEL`.
    /// Finished: `FAILED_PRECONDITION` `move_out_end::FINISHED`. Cancelled:
    /// done. Also used by `move_in_begin` for a stale move (7.7 step 4).
    /// It takes the line of the workspace (`archive_line`): never call it
    /// while that line is held.
    pub(crate) async fn move_cancel_in(&self, row: &MoveRow) -> Result<(), EngineError> {
        // One command of a workspace at a time: a finish cannot reach step 5
        // between the look at its step and the removal.
        let line = self.archive_line(&row.workspace_id);
        let _one = line.lock().await;
        // Again under the line: a finish or another cancel may have run.
        let Some(row) = self.store(|s| s.move_row(&row.move_id))? else {
            return Ok(());
        };
        match row.state {
            MoveRowState::Cancelled => return Ok(()),
            MoveRowState::Finished => return Err(failed(ErrorCode::FailedPrecondition, FINISHED)),
            MoveRowState::Open => {}
        }
        let intents = finish_intents(self, &row.workspace_id)?;
        if intents.iter().any(|intent| intent.step >= ROW_STEP) {
            return Err(failed(ErrorCode::FailedPrecondition, PAST_CANCEL));
        }
        // A stop of step 14 between the row `READY` and the end of the move
        // row leaves the move open: its folder holds `old-copy/` and
        // `kept-shared/`, which only the owner removes (lead, check of E809b).
        let ready = self
            .store(|s| s.workspace(&row.workspace_id))?
            .is_some_and(|workspace| workspace.state == pb::WorkspaceState::Ready as i32);
        if ready {
            return Err(failed(ErrorCode::FailedPrecondition, FINISHED));
        }
        // The folder and the ref are built from the ID and from nothing else.
        if !is_valid_id(&row.move_id) {
            tracing::error!(workspace = %row.workspace_id, "a move row whose ID is not an ID is not cancelled");
            return Err(EngineError::internal("cancel a move", "its row holds no valid ID"));
        }
        self.remove_move_ref(&row).await?;
        let engine = self.clone();
        let move_id = row.move_id.clone();
        tokio::task::spawn_blocking(move || engine.drop_move(&move_id, &intents))
            .await
            .map_err(|error| EngineError::internal("cancel a move", error))??;
        tracing::info!(move_id = %row.move_id, workspace = %row.workspace_id, "a move was cancelled on this host as its target");
        Ok(())
    }

    /// The end of a cancel, on a blocking thread, under the lock of the
    /// move: its folder goes, then the intents are closed, then the row is
    /// `cancelled`. The row is the last, so a cancel that stopped before it
    /// runs again; a folder that is gone already is no error.
    fn drop_move(&self, move_id: &str, intents: &[IntentRow]) -> Result<(), EngineError> {
        let folder = self.paths().move_folder(move_id);
        let lock = move_lock(&folder);
        let _one = lock.lock().unwrap_or_else(PoisonError::into_inner);
        remove_folder(&folder).map_err(|error| {
            tracing::error!(%error, %move_id, "the folder of a cancelled move could not be removed: the move stays open");
            EngineError::internal("remove the folder of a move", error)
        })?;
        self.store(|s| {
            for intent in intents {
                s.close_intent(&intent.intent_id, now_ms())?;
            }
            s.end_move(move_id, MoveRowState::Cancelled, now_ms())
        })
    }

    /// Removes `refs/pitwall/move/<move_id>/head` (7.8 step 4) in each git
    /// project here that step 3 can have taken (7.7): the project of the
    /// workspace row here, the chosen one, one with the same normalized
    /// origin; with no origin, one with no origin (made from the bundle). A
    /// ref that is not there is no error. A project where git fails is
    /// logged and left: the ref holds nothing that a later move needs, and a
    /// cancel does not wait on it. A manifest that does not decode is logged,
    /// and only the first two are looked at.
    async fn remove_move_ref(&self, row: &MoveRow) -> Result<(), EngineError> {
        // `Some(None)`: a manifest with no origin.
        let origin = match manifest_of(row) {
            Ok(manifest) => Some((!manifest.origin_url.is_empty()).then(|| normalized_origin(&manifest.origin_url))),
            Err(error) => {
                tracing::error!(%error, move_id = %row.move_id, "the manifest of a cancelled move does not decode: the cancel goes on");
                None
            }
        };
        let moved = self
            .store(|s| s.workspace(&row.workspace_id))?
            .map(|workspace| workspace.project_id);
        let projects: Vec<_> = self
            .store(|s| s.projects())?
            .into_iter()
            .filter(|project| {
                project.kind == pb::ProjectKind::Git
                    && (project.project_id == row.project_id
                        || moved.as_ref() == Some(&project.project_id)
                        || match &origin {
                            Some(Some(origin)) => !project.origin_url.is_empty() && normalized_origin(&project.origin_url) == *origin,
                            Some(None) => project.origin_url.is_empty(),
                            None => false,
                        })
            })
            .collect();
        if projects.is_empty() {
            return Ok(());
        }
        let tools = match self.tools() {
            Ok(tools) => tools,
            Err(error) => {
                tracing::warn!(%error, move_id = %row.move_id, "no git: the ref of a cancelled move is left");
                return Ok(());
            }
        };
        let name = format!("refs/pitwall/move/{}/head", row.move_id);
        for project in &projects {
            let removed = match self.project_env(project) {
                Ok(env) => run(
                    &tools.git,
                    &["update-ref", "-d", &name],
                    Path::new(&project.main_path),
                    &env,
                    TOOL_TIMEOUT,
                )
                .await
                .and_then(|done| done.ok("git update-ref -d")),
                Err(error) => Err(error),
            };
            if let Err(error) = removed {
                tracing::warn!(%error, move_id = %row.move_id, project = %project.project_id, "the ref of a cancelled move could not be removed in a project: it is left");
            }
        }
        Ok(())
    }
}

/// The worlds of the acceptance tests, for the tests below that need a
/// whole engine.
#[cfg(test)]
#[allow(clippy::duplicate_mod)]
#[path = "../tests/common/mod.rs"]
mod common;

#[cfg(test)]
mod tests {
    use pitwall_protocol::ids::new_id;

    use super::common::engine_world::EngineWorld;
    use super::common::move_world::{PERSONAL, assert_error, begin, cancel, move_folder, ok, refused, write};
    use super::*;

    /// A whole manifest made by hand for a workspace of a new ID, with
    /// files of these names and sizes. The hashes are not checked here.
    fn manifest(files: &[(&str, u64)]) -> pb::MoveManifest {
        let files: Vec<pb::MoveFile> = files
            .iter()
            .map(|(name, bytes)| pb::MoveFile {
                name: name.to_string(),
                bytes: *bytes,
                sha256: "0".repeat(64),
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

    async fn open(w: &EngineWorld, manifest: &pb::MoveManifest, project_id: &str) {
        let status = ok("move_in_begin", begin(w, manifest, PERSONAL, project_id, false).await);
        assert_eq!(status.move_id, manifest.move_id, "the move opens: {:?}", status.lacks);
    }

    fn held(w: &EngineWorld, move_id: &str, file: &str) -> Option<Vec<u8>> {
        std::fs::read(move_folder(w, move_id).join(file)).ok()
    }

    fn stored_row(w: &EngineWorld, move_id: &str) -> MoveRow {
        w.store.lock().expect("lock").move_row(move_id).expect("read").expect("the row")
    }

    fn answer(written: &pb::MoveWritten) -> (u64, bool) {
        (written.received, written.written)
    }

    /// How long a write is seen to wait for the lock of its move.
    const WAIT: std::time::Duration = std::time::Duration::from_millis(300);

    /// The lock of the move of `folder`, held by another thread until a
    /// unit is sent on the answer's sender; the thread is the second part.
    fn hold_lock(folder: PathBuf) -> (std::sync::mpsc::Sender<()>, std::thread::JoinHandle<()>) {
        let (held_tx, held_rx) = std::sync::mpsc::channel();
        let (free_tx, free_rx) = std::sync::mpsc::channel::<()>();
        let holder = std::thread::spawn(move || {
            let lock = move_lock(&folder);
            let _held = lock.lock().unwrap_or_else(PoisonError::into_inner);
            held_tx.send(()).expect("held");
            free_rx.recv().ok();
        });
        held_rx.recv().expect("the lock is held");
        (free_tx, holder)
    }

    /// 7.6: a write of 0 bytes at `received` changes nothing and is
    /// `written`; it makes no file. One at another offset is not written.
    #[tokio::test(flavor = "multi_thread")]
    async fn e808b_write_of_nothing_at_received() {
        let w = EngineWorld::new("exit 1").await;
        let m = manifest(&[("repo.bundle", 10)]);
        open(&w, &m, "").await;
        let id = &m.move_id;

        let nothing = ok("move_write", write(&w, id, "repo.bundle", 0, Vec::new()).await);
        assert_eq!(answer(&nothing), (0, true));
        assert_eq!(held(&w, id, "repo.bundle"), None, "no file is made");

        ok("move_write", write(&w, id, "repo.bundle", 0, b"abcd".to_vec()).await);
        let nothing = ok("move_write", write(&w, id, "repo.bundle", 4, Vec::new()).await);
        assert_eq!(answer(&nothing), (4, true));
        let behind = ok("move_write", write(&w, id, "repo.bundle", 3, Vec::new()).await);
        assert_eq!(answer(&behind), (4, false));
        assert_eq!(held(&w, id, "repo.bundle").as_deref(), Some(&b"abcd"[..]));
        w.registry.shutdown().await;
    }

    /// 7.6: a file that is complete takes no byte more; a resend of its
    /// first chunk is not written; 0 bytes at its end is done. The file is
    /// made with mode 0600.
    #[tokio::test(flavor = "multi_thread")]
    async fn e808b_write_to_a_complete_file() {
        let w = EngineWorld::new("exit 1").await;
        let m = manifest(&[("rows.json", 8)]);
        open(&w, &m, "").await;
        let id = &m.move_id;

        let whole = ok("move_write", write(&w, id, "rows.json", 0, b"{\"a\":12}".to_vec()).await);
        assert_eq!((whole.file.as_str(), whole.received, whole.written), ("rows.json", 8, true));
        let mode = std::fs::metadata(move_folder(&w, id).join("rows.json"))
            .expect("the file")
            .permissions()
            .mode();
        assert_eq!(mode & 0o777, 0o600);

        let error = refused("move_write", write(&w, id, "rows.json", 8, b"x".to_vec()).await);
        assert_eq!(error.code, ErrorCode::InvalidArgument as i32, "{error:?}");
        let again = ok("move_write", write(&w, id, "rows.json", 0, b"{\"a\":12}".to_vec()).await);
        assert_eq!(answer(&again), (8, false));
        let end = ok("move_write", write(&w, id, "rows.json", 8, Vec::new()).await);
        assert_eq!(answer(&end), (8, true));
        let past = refused("move_write", write(&w, id, "rows.json", u64::MAX, b"x".to_vec()).await);
        assert_eq!(past.code, ErrorCode::InvalidArgument as i32, "{past:?}");
        assert_eq!(held(&w, id, "rows.json").as_deref(), Some(&b"{\"a\":12}"[..]));
        w.registry.shutdown().await;
    }

    /// 7.6: a row of the side `out` is not open here as a target, though
    /// its manifest names the file and the file is there: `NOT_OPEN`, and
    /// nothing is written.
    #[tokio::test(flavor = "multi_thread")]
    async fn e808b_write_to_an_out_row_not_open() {
        let w = EngineWorld::new("exit 1").await;
        let m = manifest(&[("repo.bundle", 6)]);
        let row = MoveRow {
            move_id: m.move_id.clone(),
            workspace_id: m.workspace_id.clone(),
            side: MoveSide::Out,
            manifest: m.encode_to_vec(),
            include_shared: Vec::new(),
            target_host_id: new_id(),
            organization_id: String::new(),
            project_id: String::new(),
            state: MoveRowState::Open,
            created_ms: 1,
            done_ms: None,
        };
        w.store.lock().expect("lock").insert_move(&row).expect("the row");
        let folder = move_folder(&w, &m.move_id);
        std::fs::create_dir_all(&folder).expect("the folder");
        std::fs::write(folder.join("repo.bundle"), "abc").expect("a file");

        for offset in [0, 3] {
            let error = refused("move_write", write(&w, &m.move_id, "repo.bundle", offset, b"def".to_vec()).await);
            assert_error(&error, ErrorCode::FailedPrecondition, NOT_OPEN);
        }
        assert_eq!(held(&w, &m.move_id, "repo.bundle").as_deref(), Some(&b"abc"[..]));
        assert_eq!(stored_row(&w, &m.move_id), row);
        w.registry.shutdown().await;
    }

    /// Writes of one chunk that come at once: each waits for the lock of
    /// its move, and the length check and the append are one step under it,
    /// so one of them writes and the others answer where the file stands.
    #[tokio::test(flavor = "multi_thread")]
    async fn e808b_writes_at_once_append_once() {
        let w = EngineWorld::new("exit 1").await;
        let m = manifest(&[("chats.pack", 4_096)]);
        open(&w, &m, "").await;
        let chunk: Vec<u8> = (0..1_024).map(|i| (i % 251) as u8).collect();
        ok("move_write", write(&w, &m.move_id, "chats.pack", 0, chunk.clone()).await);

        let (free, holder) = hold_lock(move_folder(&w, &m.move_id));
        let mut writes = tokio::task::JoinSet::new();
        for _ in 0..8 {
            let engine = w.engine.clone();
            let ask = pb::MoveWrite {
                move_id: m.move_id.clone(),
                file: "chats.pack".to_string(),
                offset: 1_024,
                data: chunk.clone(),
            };
            writes.spawn(async move { engine.move_write(ask).await });
        }
        let waiting = tokio::time::timeout(WAIT, writes.join_next()).await;
        assert!(waiting.is_err(), "a write ran while the lock of its move was held: {waiting:?}");
        free.send(()).expect("free");
        holder.join().expect("the holder");
        let mut answers = Vec::new();
        while let Some(done) = writes.join_next().await {
            answers.push(answer(&done.expect("the task").expect("an answer")));
        }
        answers.sort();
        let mut wanted = vec![(2_048, false); 7];
        wanted.push((2_048, true));
        assert_eq!(answers, wanted);
        assert_eq!(held(&w, &m.move_id, "chats.pack"), Some([chunk.clone(), chunk].concat()));
        w.registry.shutdown().await;
    }

    /// A write that waits for the lock of its move while a cancel ends the
    /// row reads the row under the lock: `NOT_OPEN`, and nothing is written.
    #[tokio::test(flavor = "multi_thread")]
    async fn e808b_write_after_a_cancel_not_open() {
        let w = EngineWorld::new("exit 1").await;
        let m = manifest(&[("repo.bundle", 6)]);
        open(&w, &m, "").await;
        ok("move_write", write(&w, &m.move_id, "repo.bundle", 0, b"abc".to_vec()).await);

        let (free, holder) = hold_lock(move_folder(&w, &m.move_id));
        let engine = w.engine.clone();
        let ask = pb::MoveWrite {
            move_id: m.move_id.clone(),
            file: "repo.bundle".to_string(),
            offset: 3,
            data: b"def".to_vec(),
        };
        let mut waiting = tokio::spawn(async move { engine.move_write(ask).await });
        assert!(
            tokio::time::timeout(WAIT, &mut waiting).await.is_err(),
            "the write waits for the lock"
        );
        w.store
            .lock()
            .expect("lock")
            .end_move(&m.move_id, MoveRowState::Cancelled, 3_000)
            .expect("cancelled");
        free.send(()).expect("free");
        holder.join().expect("the holder");

        let error = waiting.await.expect("the task").expect_err("refused");
        assert_eq!((error.code, error.message.as_str()), (ErrorCode::FailedPrecondition, NOT_OPEN));
        assert_eq!(held(&w, &m.move_id, "repo.bundle").as_deref(), Some(&b"abc"[..]));
        w.registry.shutdown().await;
    }

    /// 7.9 after a failed finish: the pack reader left folders of mode 0500
    /// and 0000 in `unpacked/` (the modes of the pack). A cancel opens them
    /// and removes the whole folder of the move; a link in it to a closed
    /// folder elsewhere is removed as a link, and that folder keeps its mode.
    #[tokio::test(flavor = "multi_thread")]
    async fn e808b_cancel_removes_closed_folders() {
        let w = EngineWorld::new("exit 1").await;
        let m = manifest(&[("worktree.pack", 6)]);
        open(&w, &m, "").await;
        let folder = move_folder(&w, &m.move_id);
        let pack = folder.join("unpacked/worktree.pack");
        let elsewhere = w.top.join("elsewhere");
        for (name, mode) in [("closed", 0o500), ("shut", 0o000)] {
            let inner = pack.join(name).join("deep");
            std::fs::create_dir_all(&inner).expect("folders");
            std::fs::write(inner.join("f"), "x").expect("a file");
            std::fs::set_permissions(&inner, std::fs::Permissions::from_mode(mode)).expect("the mode");
            std::fs::set_permissions(pack.join(name), std::fs::Permissions::from_mode(mode)).expect("the mode");
        }
        std::fs::create_dir_all(&elsewhere).expect("a folder");
        std::fs::write(elsewhere.join("keep"), "keep").expect("a file");
        std::fs::set_permissions(&elsewhere, std::fs::Permissions::from_mode(0o500)).expect("the mode");
        std::os::unix::fs::symlink(&elsewhere, pack.join("link")).expect("a link");

        ok("move_cancel", cancel(&w, &m.move_id).await);

        assert!(!folder.exists(), "the folder of the move is removed");
        assert_eq!(stored_row(&w, &m.move_id).state, MoveRowState::Cancelled);
        let mode = std::fs::metadata(&elsewhere).expect("it stays").permissions().mode();
        assert_eq!(mode & 0o777, 0o500, "nothing through the link");
        assert!(elsewhere.join("keep").exists());
        std::fs::set_permissions(&elsewhere, std::fs::Permissions::from_mode(0o700)).expect("open again");
        w.registry.shutdown().await;
    }

    /// 7.9: a manifest that does not decode does not stop the cancel (lead,
    /// check of E808b): the folder goes, every intent `move_in` of the
    /// workspace is closed, the row is `cancelled`.
    #[tokio::test(flavor = "multi_thread")]
    async fn e808b_cancel_of_a_manifest_that_does_not_decode() {
        let w = EngineWorld::new("exit 1").await;
        let (move_id, workspace_id) = (new_id(), new_id());
        let row = MoveRow {
            move_id: move_id.clone(),
            workspace_id: workspace_id.clone(),
            side: MoveSide::In,
            manifest: vec![0xff],
            include_shared: Vec::new(),
            target_host_id: String::new(),
            organization_id: PERSONAL.to_string(),
            project_id: String::new(),
            state: MoveRowState::Open,
            created_ms: 1,
            done_ms: None,
        };
        manifest_of(&row).expect_err("the manifest does not decode");
        {
            let store = w.store.lock().expect("lock");
            store.insert_move(&row).expect("the row");
            for step in [1, 3] {
                let intent = store.open_intent(MOVE_IN, &workspace_id, 2_000).expect("an intent");
                store.set_intent_step(&intent, step).expect("the step");
            }
        }
        let folder = move_folder(&w, &move_id);
        std::fs::create_dir_all(&folder).expect("the folder");
        std::fs::write(folder.join("repo.bundle"), "abc").expect("a file");

        ok("move_cancel", cancel(&w, &move_id).await);

        assert!(!folder.exists());
        assert_eq!(stored_row(&w, &move_id).state, MoveRowState::Cancelled);
        let open = w.store.lock().expect("lock").open_intents().expect("read");
        assert!(open.is_empty(), "{open:?}");
        w.registry.shutdown().await;
    }

    /// 7.9: a cancel whose folder is gone already (a cancel that stopped
    /// after it removed the folder) runs again: the row is `cancelled` and
    /// the intent `move_in` of step 3 is closed.
    #[tokio::test(flavor = "multi_thread")]
    async fn e808b_cancel_runs_again_without_its_folder() {
        let w = EngineWorld::new("exit 1").await;
        let m = manifest(&[("repo.bundle", 6)]);
        open(&w, &m, "").await;
        ok("move_write", write(&w, &m.move_id, "repo.bundle", 0, b"abc".to_vec()).await);
        {
            let store = w.store.lock().expect("lock");
            let intent = store.open_intent(MOVE_IN, &m.workspace_id, 2_000).expect("an intent");
            store.set_intent_step(&intent, 3).expect("the step");
        }
        std::fs::remove_dir_all(move_folder(&w, &m.move_id)).expect("the folder goes");

        ok("move_cancel", cancel(&w, &m.move_id).await);

        assert_eq!(stored_row(&w, &m.move_id).state, MoveRowState::Cancelled);
        assert!(!move_folder(&w, &m.move_id).exists(), "nothing is made again");
        let open = w.store.lock().expect("lock").open_intents().expect("read");
        assert!(open.is_empty(), "{open:?}");
        w.registry.shutdown().await;
    }

    /// 7.9: a stray `refs/pitwall/move/<move_id>/head` in the project of the
    /// move (here the chosen one) goes with a cancel; the checkpoint refs of
    /// step 4 and the project stay.
    #[tokio::test(flavor = "multi_thread")]
    async fn e808b_cancel_removes_a_stray_move_ref() {
        let w = EngineWorld::new("exit 1").await;
        let project = w.project("gamma", "").await;
        let m = manifest(&[("repo.bundle", 6)]);
        open(&w, &m, &project.project_id).await;
        let main = w.main("gamma");
        let head = format!("refs/pitwall/move/{}/head", m.move_id);
        let checkpoint = format!("refs/pitwall/cp/{}/1", m.workspace_id);
        super::common::git(&main, &["update-ref", &head, "HEAD"]);
        super::common::git(&main, &["update-ref", &checkpoint, "HEAD"]);

        ok("move_cancel", cancel(&w, &m.move_id).await);

        let refs = super::common::git(&main, &["for-each-ref", "--format=%(refname)", "refs/pitwall/"]);
        assert_eq!(refs.lines().collect::<Vec<_>>(), vec![checkpoint.as_str()]);
        assert_eq!(stored_row(&w, &m.move_id).state, MoveRowState::Cancelled);
        assert!(w.store.lock().expect("lock").project(&project.project_id).expect("read").is_some());
        assert!(main.join("README.md").exists());
        w.registry.shutdown().await;
    }

    /// A link at the name of a file is never written through, and a folder
    /// there is no file of a move; nothing is made beside them.
    #[test]
    fn e808b_append_follows_no_link() {
        let top = tempfile::tempdir().expect("a folder");
        let elsewhere = top.path().join("elsewhere");
        std::fs::write(&elsewhere, "keep").expect("write");
        let link = top.path().join("repo.bundle");
        std::os::unix::fs::symlink(&elsewhere, &link).expect("a link");
        append(&link, 0, b"x", false).expect_err("a link is not opened");
        append(&link, 4, b"x", false).expect_err("a link is not opened");
        assert_eq!(std::fs::read(&elsewhere).expect("read"), b"keep");

        let folder = top.path().join("rows.json");
        std::fs::create_dir(&folder).expect("a folder");
        append(&folder, 0, b"x", false).expect_err("a folder is not a file of a move");

        let file = top.path().join("chats.pack");
        assert_eq!(append(&file, 1, b"x", false).expect("looked"), (0, false));
        assert!(!file.exists(), "a write that is not at its offset makes nothing");
        assert_eq!(append(&file, 0, b"ab", false).expect("written"), (2, true));
        assert_eq!(append(&file, 2, b"c", true).expect("written"), (3, true));
        assert_eq!(std::fs::read(&file).expect("read"), b"abc");
    }
}
