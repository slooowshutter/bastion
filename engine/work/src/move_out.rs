//! Card E806a. The source of a move: `preview_move` and `move_out_prepare`
//! (CONTRACTS-8.md 7.2, 7.3), and the way back to `READY`.
//!
//! As an archive (`archive.rs`, whose helpers `archivable`, `lost_of`,
//! `worktree_folder`, `crash_point` are `pub(crate)` for this file): one
//! command of a workspace at a time, an intent `move_out` whose step is
//! written before each step, and a step that can run again. `engine.rs`
//! runs each command as a task of its own (CONTRACTS-8.md 3.1). The package
//! of step 4 is `move_package::make_package` (card E806b).

use std::ffi::OsStr;
use std::os::unix::ffi::OsStrExt;
use std::path::{Path, PathBuf};

use bastion_core::EngineError;
use bastion_core::limits::{CHECKPOINT_FILE_MAX_BYTES, MOVE_DISK_SPARE_BYTES, MOVE_PACK_ENTRIES_MAX, MOVE_PACKAGE_MAX_BYTES};
use bastion_protocol::ids::{is_valid_id, new_id};
use bastion_protocol::pb;
use bastion_protocol::pb::{ErrorCode, LostWhy, WorkspaceState, WorkspaceStep};
use bastion_store::{MoveRow, MoveRowState, MoveSide, ProjectRow};
use bastion_term::session::State as SessionState;
use prost::Message;

use crate::checkpoint::git_fed;
use crate::engine::{Engine, MOVE_OUT, failed, now_ms};
use crate::helpers::{blocking, hidden};
use crate::lost::{self, Lost};
use crate::move_chats_out::chats_out;
use crate::move_out_end::FINISHED;
use crate::move_package::{self, IGNORED_STATUS, PackageRequest, TOO_LARGE, rebuilt, worktree_entries};
use crate::moves::tree_bytes;

/// The texts of 7.3 that a client reads. The refusals of an archive keep
/// their own texts (CONTRACTS-6.md 7.2, `archivable`).
pub const QUEUED: &str = "a chat of this workspace has prompts in its queue: send or cancel them first";
/// Followed by the GB that the host needs free (`(bytes +
/// MOVE_DISK_SPARE_BYTES) / 10^9`, rounded up) and ` GB free to make the
/// package`.
pub const DISK: &str = "this host needs ";
pub const NOT_SHARED: &str = "not a shared folder of this project";
pub const BAD_TARGET: &str = "the target host ID is not valid";
pub const CHECKPOINT_FAILED: &str = "the checkpoint failed: nothing moved";

/// What a client reads when git or the disk failed in a look at the
/// workspace: what they printed can hold a path of the host, so it goes to
/// the log only (as `hidden` in `archive.rs`).
const LOOK_FAILED: &str = "git could not read the workspace. The log of the engine has the cause.";

/// The unit of the `DISK` text.
pub(crate) const GB: u64 = 1_000_000_000;

/// Every untracked file of a worktree, one record each: git reads none of
/// them.
const UNTRACKED_STATUS: [&str; 7] = [
    "--no-optional-locks",
    "status",
    "--porcelain=v2",
    "-z",
    "--untracked-files=all",
    "--no-renames",
    "--ignore-submodules=all",
];

/// What the package of a workspace would hold now, without shared folders.
struct Measured {
    /// The files of `worktree.pack` and `chats.pack`, and the bundle.
    bytes: u64,
    /// The whole lost list, read once for `bytes` and `stays`.
    lost: Vec<Lost>,
    new_session_chats: Vec<String>,
}

/// `DISK` when `free` bytes do not hold a package of `bytes` and
/// `MOVE_DISK_SPARE_BYTES` (7.3). The text names what the host needs free.
fn disk_refusal(bytes: u64, free: u64) -> Result<(), EngineError> {
    let need = bytes.saturating_add(MOVE_DISK_SPARE_BYTES);
    if free >= need {
        return Ok(());
    }
    Err(failed(
        ErrorCode::FailedPrecondition,
        format!("{DISK}{} GB free to make the package", need.div_ceil(GB)),
    ))
}

/// `LIMIT_EXCEEDED` `TOO_LARGE`, as the package would fail at step 4, when
/// it would hold more than `MOVE_PACKAGE_MAX_BYTES`: `bytes` counts the
/// files and the bundle, and a pack adds to them.
fn limit_refusal(bytes: u64) -> Result<(), EngineError> {
    if bytes <= MOVE_PACKAGE_MAX_BYTES {
        return Ok(());
    }
    Err(failed(
        ErrorCode::LimitExceeded,
        format!("{TOO_LARGE}{} GB", MOVE_PACKAGE_MAX_BYTES >> 30),
    ))
}

/// The free bytes of the volume of `path`, for this user.
async fn free_bytes(path: &Path) -> Result<u64, EngineError> {
    let path = path.to_path_buf();
    tokio::task::spawn_blocking(move || rustix::fs::statvfs(&path))
        .await
        .map_err(|error| EngineError::internal("the free space of the root", error))?
        .map(|stat| stat.f_bavail.saturating_mul(stat.f_frsize))
        .map_err(|error| EngineError::internal("the free space of the root", error))
}

/// One shared folder of the project (7.2): its files and their bytes, with
/// no link followed, counted up to `MOVE_PACK_ENTRIES_MAX` files; above,
/// `too_large`. A folder that is not reached through folders only (missing,
/// or a link on the way) holds nothing that travels.
fn shared_folder(main: &Path, entry: &str) -> pb::MoveSharedFolder {
    let mut folder = pb::MoveSharedFolder {
        path: entry.to_string(),
        ..Default::default()
    };
    let mut top = main.to_path_buf();
    for part in entry.split('/') {
        top.push(part);
        if !std::fs::symlink_metadata(&top).is_ok_and(|meta| meta.is_dir()) {
            return folder;
        }
    }
    let mut folders = vec![top];
    while let Some(dir) = folders.pop() {
        let entries = match std::fs::read_dir(&dir) {
            Ok(entries) => entries,
            Err(error) => {
                tracing::warn!(%error, %entry, "a folder of a shared folder could not be read: it is not counted");
                continue;
            }
        };
        for found in entries {
            let meta = match found.and_then(|found| std::fs::symlink_metadata(found.path()).map(|meta| (found.path(), meta))) {
                Ok(meta) => meta,
                Err(error) => {
                    tracing::warn!(%error, %entry, "an entry of a shared folder could not be read: it is not counted");
                    continue;
                }
            };
            match meta {
                (path, meta) if meta.is_dir() => folders.push(path),
                (_, meta) if meta.is_file() => {
                    if folder.files >= MOVE_PACK_ENTRIES_MAX as u64 {
                        folder.too_large = true;
                        return folder;
                    }
                    folder.files += 1;
                    folder.bytes += meta.len();
                }
                _ => {}
            }
        }
    }
    folder
}

impl Engine {
    /// `preview_move` (7.2): refused as `preview_archive` is (CONTRACTS-6.md
    /// 7.2, with the same texts: `archivable`), and in `MOVING` and `MOVED`
    /// (7.12). Nothing changes. `bytes`: the files that `worktree.pack` and
    /// `chats.pack` would hold, plus `git rev-list --objects --disk-usage` of
    /// the revisions of the bundle (7.4). `shared`: each shared folder of the
    /// project, its bytes and files (a walk with no link followed, cut at
    /// `MOVE_PACK_ENTRIES_MAX` files with `too_large`). `stays`: the lost
    /// entries of the kinds `IGNORED` and `NESTED_REPO`, with the limits and
    /// the `…` entry of CONTRACTS-6.md 7.3 (`lost::page`). `running_chats`,
    /// `live_terminals`: as `archive_preview`. `queued_chats`: chats with a
    /// prompt in their queue. `new_session_chats`:
    /// `move_chats_out::chats_out`. `head`: `move_package::manifest_head`
    /// with `bytes` set.
    pub(crate) async fn preview_move(&self, ask: pb::PreviewMove) -> Result<pb::MovePreview, EngineError> {
        let (workspace, project) = self.archivable(&ask.workspace_id).await?;
        let id = workspace.workspace_id.clone();
        let mut head = move_package::manifest_head(self, &id).await.map_err(hidden(LOOK_FAILED))?;
        let measured = self
            .measure(&workspace, &project, !head.origin_url.is_empty())
            .await
            .map_err(hidden(LOOK_FAILED))?;
        head.bytes = measured.bytes;
        let (main, entries) = (PathBuf::from(&project.main_path), project.settings.shared_folders.clone());
        let shared = tokio::task::spawn_blocking(move || entries.iter().map(|entry| shared_folder(&main, entry)).collect())
            .await
            .map_err(|error| hidden(LOOK_FAILED)(EngineError::internal("the shared folders of a move", error)))?;
        let stays: Vec<Lost> = measured
            .lost
            .into_iter()
            .filter(|entry| matches!(entry.why, LostWhy::Ignored | LostWhy::NestedRepo))
            .collect();
        let mut new_session_chats = measured.new_session_chats;
        new_session_chats.sort();
        Ok(pb::MovePreview {
            bytes: measured.bytes,
            shared,
            stays: lost::page(&stays),
            running_chats: self.running_chats_of(&id),
            live_terminals: self.live_terminals_of(&id),
            queued_chats: self.queued_chats_of(&id),
            new_session_chats,
            head: Some(head),
        })
    }

    /// `move_out_prepare` (7.3). Refused before any change, in this order:
    /// the refusals of an archive (`archivable`); a chat with a queued prompt
    /// (`QUEUED`); less free space on the volume of the root than the
    /// `bytes` of a preview made now plus `MOVE_DISK_SPARE_BYTES`
    /// (`FAILED_PRECONDITION` `DISK` …); `bytes` above
    /// `MOVE_PACKAGE_MAX_BYTES` (`LIMIT_EXCEEDED`, the text of step 4); a
    /// name in the package that cannot travel (`FAILED_PRECONDITION`, as
    /// step 4 refuses it); an entry of `include_shared` that is
    /// not a shared folder of the project (`INVALID_ARGUMENT` `NOT_SHARED`);
    /// `target_host_id` not a valid ID, or the host ID of this engine
    /// (`INVALID_ARGUMENT` `BAD_TARGET`). Right before step 1 the workspace
    /// and the queues are read again: the measure takes time. A workspace
    /// in `MOVING` whose move is prepared (its `move` row has a manifest)
    /// answers that manifest again, and nothing changes.
    ///
    /// Steps, each written to the intent `move_out` (subject: the workspace)
    /// before it runs:
    /// 1. state `MOVING`, step `MOVE_OUT`, `move_id` a new ID, the `move`
    ///    row (side `out`, `include_shared`, `target_host_id`); every chat
    ///    stopped as an archive stops them (a turn that runs is interrupted;
    ///    pending approvals end), every process stopped;
    /// 2. every terminal of the workspace closed;
    /// 3. a checkpoint of the kind `BEFORE_MOVE`, with no note in any chat; a
    ///    failure goes back to `READY` with `TOOL_FAILED`
    ///    `CHECKPOINT_FAILED`;
    /// 4. `move_package::make_package`; its error goes back to `READY` with
    ///    that error;
    /// 5. the manifest stored in the row (`set_move_manifest`). The answer.
    ///
    /// The intent stays open: `move_out_finish` or `move_cancel` closes it
    /// (card E806c). The workspace is published at each change of state.
    /// `moved_to_host_id` is set at step 1 (7.3 step 1).
    pub(crate) async fn move_out_prepare(&self, ask: pb::MoveOutPrepare) -> Result<pb::MoveManifest, EngineError> {
        let line = self.archive_line(&ask.workspace_id);
        let _one = line.lock().await;
        let workspace = self.workspace(&ask.workspace_id)?;
        if let Some(manifest) = self.prepared_manifest(&workspace)? {
            return Ok(manifest);
        }
        let (workspace, project) = self.archivable(&ask.workspace_id).await?;
        let id = workspace.workspace_id.clone();
        if !self.queued_chats_of(&id).is_empty() {
            return Err(failed(ErrorCode::FailedPrecondition, QUEUED));
        }
        let free = free_bytes(self.paths().root()).await.map_err(hidden(LOOK_FAILED))?;
        // The files too large for a checkpoint travel in `worktree.pack`:
        // their size alone can refuse, before the lost list of the preview
        // reads the worktree (its `git ls-files --eol` reads every
        // untracked file whole).
        let too_large = self.too_large_bytes(&workspace, &project).await.map_err(hidden(LOOK_FAILED))?;
        disk_refusal(too_large, free)?;
        limit_refusal(too_large)?;
        if ask
            .include_shared
            .iter()
            .any(|entry| !project.settings.shared_folders.contains(entry))
        {
            return Err(EngineError::invalid(NOT_SHARED));
        }
        let thin = !self.pb_project(&project).await.origin_url.is_empty();
        let bytes = self.measure(&workspace, &project, thin).await.map_err(hidden(LOOK_FAILED))?.bytes;
        // `shared.pack` too, as step 4 makes it.
        let (main, checked) = (PathBuf::from(&project.main_path), ask.include_shared.clone());
        let shared = blocking(move || move_package::shared_bytes(&main, &checked))
            .await
            .map_err(hidden(LOOK_FAILED))?;
        let bytes = bytes.saturating_add(shared);
        disk_refusal(bytes, free)?;
        limit_refusal(bytes)?;
        if !is_valid_id(&ask.target_host_id) || ask.target_host_id == self.registry().host_id() {
            return Err(EngineError::invalid(BAD_TARGET));
        }
        // An open row or intent of a prepare or a way back that stopped half
        // way: the row would hold the index `move_open`, and a second
        // intent would stand beside the one of this move.
        if let Some(stale) = self.store(|s| s.open_move_of(&id, MoveSide::Out))? {
            tracing::warn!(move_id = %stale.move_id, workspace = %id, "an open move of a READY workspace is cancelled first");
            self.back_in_line(&stale.move_id, &id).await?;
        }
        for stale in self.open_intents_of(MOVE_OUT, &id)? {
            tracing::warn!(intent = %stale.intent_id, workspace = %id, "an open intent move_out of a READY workspace is closed first");
            self.store(|s| s.close_intent(&stale.intent_id, now_ms()))?;
        }
        // Again, right before step 1: a prompt queued or a change written
        // while the measure ran (`send_prompt` takes no line of a move;
        // from `MOVING` on it is refused, 7.12).
        let workspace = self.workspace(&id)?;
        self.not_archived(&workspace)?;
        if workspace.state != WorkspaceState::Ready as i32 {
            return Err(failed(ErrorCode::FailedPrecondition, "this workspace is not ready"));
        }
        if !self.queued_chats_of(&id).is_empty() {
            return Err(failed(ErrorCode::FailedPrecondition, QUEUED));
        }
        let move_id = new_id();
        let steps = async {
            let intent = self.store(|s| {
                let intent = s.open_intent(MOVE_OUT, &id, now_ms())?;
                s.set_intent_step(&intent, 1)?;
                Ok(intent)
            })?;
            self.prepare_steps(workspace, &project, &ask, &intent, &move_id).await
        };
        match steps.await {
            Ok(manifest) => Ok(manifest),
            Err(error) => {
                if let Err(back) = self.back_in_line(&move_id, &id).await {
                    tracing::error!(error = %back, %move_id, "a move that stopped could not go back to READY");
                }
                Err(error)
            }
        }
    }

    /// The manifest of the prepared move of a workspace in `MOVING`: its
    /// `move` row is open, of the side `out`, and holds a manifest (step 5).
    fn prepared_manifest(&self, workspace: &pb::Workspace) -> Result<Option<pb::MoveManifest>, EngineError> {
        if workspace.state != WorkspaceState::Moving as i32 || workspace.move_id.is_empty() {
            return Ok(None);
        }
        let row = self.store(|s| s.move_row(&workspace.move_id))?;
        let Some(row) = row.filter(|row| {
            row.side == MoveSide::Out
                && row.state == MoveRowState::Open
                && row.workspace_id == workspace.workspace_id
                && !row.manifest.is_empty()
        }) else {
            return Ok(None);
        };
        move_package::manifest_of(&row).map(Some)
    }

    /// Steps 1 to 5 of a prepare, with the intent at step 1. An error leaves
    /// the rest to the caller, which goes back to `READY`.
    async fn prepare_steps(
        &self,
        mut workspace: pb::Workspace,
        project: &ProjectRow,
        ask: &pb::MoveOutPrepare,
        intent: &str,
        move_id: &str,
    ) -> Result<pb::MoveManifest, EngineError> {
        let id = workspace.workspace_id.clone();
        let step = |n: u32| self.store(|s| s.set_intent_step(intent, n));

        // Step 1 is in the intent already.
        self.crash_point("move_out:1").await;
        let row = MoveRow {
            move_id: move_id.to_string(),
            workspace_id: id.clone(),
            side: MoveSide::Out,
            manifest: Vec::new(),
            include_shared: ask.include_shared.clone(),
            target_host_id: ask.target_host_id.clone(),
            organization_id: String::new(),
            project_id: String::new(),
            state: MoveRowState::Open,
            created_ms: now_ms(),
            done_ms: None,
        };
        workspace.state = WorkspaceState::Moving as i32;
        workspace.step = WorkspaceStep::MoveOut as i32;
        workspace.error = None;
        workspace.move_id = move_id.to_string();
        // So another app can "Go on" to the right host (7.1).
        workspace.moved_to_host_id = ask.target_host_id.clone();
        self.store(|s| {
            s.insert_move(&row)?;
            s.update_workspace(&workspace)
        })?;
        self.publish_workspace(&workspace);
        self.stop_chats_of(&id).await;

        step(2)?;
        self.crash_point("move_out:2").await;
        for terminal in self.registry().terminals_of(&id) {
            self.registry().close(&terminal).await;
        }

        step(3)?;
        self.crash_point("move_out:3").await;
        // The owner's index is part of what the checkpoint keeps
        // (CONTRACTS-6.md decision 35), as for an archive.
        let taken = async {
            let taken = self
                .take_checkpoint(&workspace, project, pb::CheckpointKind::BeforeMove, "")
                .await?;
            self.keep_index(&workspace, project, taken.n).await?;
            Ok::<_, EngineError>(taken)
        }
        .await
        .map_err(|error| {
            tracing::error!(%error, workspace = %id, "the checkpoint of a move failed");
            failed(ErrorCode::ToolFailed, CHECKPOINT_FAILED)
        })?;

        step(4)?;
        self.crash_point("move_out:4").await;
        let request = PackageRequest {
            move_id: move_id.to_string(),
            workspace_id: id.clone(),
            include_shared: ask.include_shared.clone(),
            full_bundle: ask.full_bundle,
            checkpoint_n: taken.n,
        };
        let manifest = move_package::make_package(self, &request).await?;

        // The manifest before the step: a start at step 4 goes back to
        // `READY`, while a step 5 with no manifest could not go on.
        let encoded = manifest.encode_to_vec();
        self.store(|s| {
            s.set_move_manifest(move_id, &encoded)?;
            s.set_intent_step(intent, 5)
        })?;
        self.crash_point("move_out:5").await;
        Ok(manifest)
    }

    /// Back to `READY` from a move of this host as source that is not
    /// finished (7.3): `state/moves/<move_id>/` removed, the workspace
    /// `READY` with no step, no error and no `move_id`, the `move` row
    /// `cancelled`, the intent `move_out` of the workspace closed, the
    /// workspace published. The chats stay stopped. Each part can run
    /// again: a row that is cancelled already, a folder that is gone, an
    /// intent that is closed are no error. Used by step 3 and 4 above, by
    /// `move_cancel` on the source and by a start at steps 1 to 4 (card
    /// E806c). `NOT_FOUND` for no such move; `FAILED_PRECONDITION` `the move
    /// finished on this host` for a finished one.
    ///
    /// It takes the line of the workspace (`archive_line`) itself: a caller
    /// must not hold it. `moved_to_host_id` is cleared too (7.3 step 1). A
    /// move whose `move_out_finish` began (its intent at step 6) is
    /// finished.
    // Called by the card E806c once it is built.
    #[allow(dead_code)]
    pub(crate) async fn move_out_back(&self, move_id: &str) -> Result<pb::Workspace, EngineError> {
        let no_such = || EngineError::not_found(format!("no move {move_id} of this host as source"));
        // The folder of the move is built from the ID: nothing else may name it.
        if !is_valid_id(move_id) {
            return Err(no_such());
        }
        let row = self
            .store(|s| s.move_row(move_id))?
            .filter(|row| row.side == MoveSide::Out)
            .ok_or_else(no_such)?;
        let line = self.archive_line(&row.workspace_id);
        let _one = line.lock().await;
        self.back_in_line(move_id, &row.workspace_id).await
    }

    /// `move_out_back`, for a caller that holds the line of the workspace.
    /// A row that is not there is no error: a prepare may have stopped
    /// before it wrote one.
    async fn back_in_line(&self, move_id: &str, workspace_id: &str) -> Result<pb::Workspace, EngineError> {
        if !is_valid_id(move_id) {
            return Err(EngineError::internal("the way back of a move", "its ID is not a UUID"));
        }
        let finished = self
            .store(|s| s.move_row(move_id))?
            .is_some_and(|row| row.state == MoveRowState::Finished);
        let intents = self.open_intents_of(MOVE_OUT, workspace_id)?;
        if finished || intents.iter().any(|intent| intent.step >= 6) {
            return Err(failed(ErrorCode::FailedPrecondition, FINISHED));
        }
        let folder = self.paths().move_folder(move_id);
        // A folder that cannot be removed does not hold the workspace in
        // `MOVING`: the rest goes on, and the error is the answer.
        let removed = tokio::task::spawn_blocking(move || match std::fs::remove_dir_all(&folder) {
            Err(error) if error.kind() != std::io::ErrorKind::NotFound => Err(error),
            _ => Ok(()),
        })
        .await
        .map_err(|error| EngineError::internal("remove the package of a move", error))
        .and_then(|removed| removed.map_err(|error| EngineError::internal("remove the package of a move", error)));
        if let Err(error) = &removed {
            tracing::error!(%error, %move_id, "the package of a move that went back to READY stays on the disk");
        }
        let mut workspace = self.store(|s| s.workspace(workspace_id))?;
        if let Some(workspace) = workspace.as_mut()
            && workspace.state == WorkspaceState::Moving as i32
            && workspace.move_id == move_id
        {
            workspace.state = WorkspaceState::Ready as i32;
            workspace.step = WorkspaceStep::Unspecified as i32;
            workspace.error = None;
            workspace.move_id = String::new();
            workspace.moved_to_host_id = String::new();
            self.store(|s| s.update_workspace(workspace))?;
        }
        if self.store(|s| s.move_row(move_id))?.is_some() {
            self.store(|s| s.end_move(move_id, MoveRowState::Cancelled, now_ms()))?;
        }
        for intent in intents {
            self.store(|s| s.close_intent(&intent.intent_id, now_ms()))?;
        }
        let workspace = workspace.ok_or_else(|| EngineError::not_found(format!("no workspace {workspace_id}")))?;
        self.publish_workspace(&workspace);
        removed?;
        Ok(workspace)
    }

    /// What the package of a workspace would hold now, without shared
    /// folders (7.2 `bytes`). `thin`: the bundle leaves out the objects of
    /// origin. Sizes come from the metadata; the lost list is the one of
    /// `lost_of`, as an archive preview reads it.
    async fn measure(&self, workspace: &pb::Workspace, project: &ProjectRow, thin: bool) -> Result<Measured, EngineError> {
        let id = &workspace.workspace_id;
        let folder = self.worktree_folder(id)?;
        let (tools, env) = (self.tools()?, self.project_env(project)?);
        let list = self.lost_of(workspace, project).await?;
        let status = git_fed(tools, &folder, &env, &IGNORED_STATUS, b"").await?;
        let bundle = self.bundle_bytes(workspace, project, thin).await?;
        let chats = self.store(|s| s.chats_of(id))?;
        let (paths, home) = (self.paths().clone(), self.inner.options.home.clone());
        let (settings, lost) = (project.settings.clone(), list.entries);
        tokio::task::spawn_blocking(move || {
            let out = chats_out(&paths, &home, &folder, &chats)?;
            let files: u64 = worktree_entries(&folder, &settings, &status, &lost)?
                .iter()
                .map(|entry| &entry.from)
                .chain(out.entries.iter().map(|entry| &entry.from))
                .map(|path| tree_bytes(path))
                .sum();
            Ok(Measured {
                bytes: files.saturating_add(bundle),
                lost,
                new_session_chats: out.new_session_chats,
            })
        })
        .await
        .map_err(|error| EngineError::internal("the size of a package", error))?
    }

    /// The bytes of the untracked files above `CHECKPOINT_FILE_MAX_BYTES`
    /// (the lost kind `TOO_LARGE`) outside the folders that a build makes
    /// again: at most what `measure` counts, read from the metadata only.
    async fn too_large_bytes(&self, workspace: &pb::Workspace, project: &ProjectRow) -> Result<u64, EngineError> {
        let folder = self.worktree_folder(&workspace.workspace_id)?;
        let (tools, env) = (self.tools()?, self.project_env(project)?);
        let status = git_fed(tools, &folder, &env, &UNTRACKED_STATUS, b"").await?;
        let settings = project.settings.clone();
        tokio::task::spawn_blocking(move || {
            status
                .split(|byte| *byte == 0)
                .filter_map(|record| record.strip_prefix(b"? "))
                .filter(|raw| !rebuilt(&String::from_utf8_lossy(raw), &settings))
                .filter_map(|raw| std::fs::symlink_metadata(folder.join(OsStr::from_bytes(raw))).ok())
                .filter(|meta| meta.is_file() && meta.len() > CHECKPOINT_FILE_MAX_BYTES)
                .map(|meta| meta.len())
                .fold(0u64, u64::saturating_add)
        })
        .await
        .map_err(|error| EngineError::internal("the size of a package", error))
    }

    /// `git rev-list --objects --disk-usage` of the revisions of the bundle
    /// (7.4), in the main folder: the branch, the checkpoint refs of the
    /// workspace, and the base branch (not `thin`) or every object of
    /// `refs/remotes/origin/` left out (`thin`).
    async fn bundle_bytes(&self, workspace: &pb::Workspace, project: &ProjectRow, thin: bool) -> Result<u64, EngineError> {
        let (tools, env) = (self.tools()?, self.project_env(project)?);
        let main = Path::new(&project.main_path);
        let mut input = format!("refs/heads/{}\n", workspace.branch);
        let checkpoints = format!("refs/bastion/cp/{}/", workspace.workspace_id);
        let refs = git_fed(tools, main, &env, &["for-each-ref", "--format=%(refname)", &checkpoints], b"").await?;
        for name in String::from_utf8_lossy(&refs).lines() {
            input.push_str(&format!("{name}\n"));
        }
        let base = &project.settings.base_branch;
        if thin {
            let origin = git_fed(
                tools,
                main,
                &env,
                &["for-each-ref", "--format=%(objectname)", "refs/remotes/origin/"],
                b"",
            )
            .await?;
            for object in String::from_utf8_lossy(&origin).lines() {
                input.push_str(&format!("^{object}\n"));
            }
        } else if !base.is_empty()
            && crate::git::commit_of(tools, main, &format!("refs/heads/{base}"), &env)
                .await?
                .is_some()
        {
            input.push_str(&format!("refs/heads/{base}\n"));
        }
        let printed = git_fed(
            tools,
            main,
            &env,
            &["rev-list", "--objects", "--disk-usage", "--stdin"],
            input.as_bytes(),
        )
        .await?;
        String::from_utf8_lossy(&printed)
            .trim()
            .parse()
            .map_err(|error| EngineError::internal("git rev-list --disk-usage", error))
    }

    /// The terminals of a workspace that are alive, sorted, as
    /// `preview_archive` lists them.
    fn live_terminals_of(&self, workspace_id: &str) -> Vec<String> {
        let mut live: Vec<String> = self
            .registry()
            .terminals_of(workspace_id)
            .into_iter()
            .filter(|id| {
                self.registry()
                    .session(id)
                    .is_some_and(|session| session.status().borrow().state != SessionState::Exited)
            })
            .collect();
        live.sort();
        live
    }

    /// The chats of a workspace with a prompt in their queue, sorted (8.6),
    /// as the `host` stream shows them. Read in the step of a publish that
    /// changes nothing: a subscription would count as a watcher.
    fn queued_chats_of(&self, workspace_id: &str) -> Vec<String> {
        let mut queued = Vec::new();
        self.registry().publish(|snapshot| {
            queued = snapshot
                .chats
                .iter()
                .filter(|chat| chat.workspace_id == workspace_id && chat.queued > 0)
                .map(|chat| chat.chat_id.clone())
                .collect();
            None
        });
        queued.sort();
        queued
    }
}

/// The worlds of the acceptance tests, for the tests below that need a
/// whole engine and the line of its checkpoints. `archive_crash_tests`
/// loads them too, as a module of its own that this file cannot reach.
#[cfg(test)]
#[allow(clippy::duplicate_mod)]
#[path = "../tests/common/mod.rs"]
mod common;

#[cfg(test)]
mod tests {
    use std::time::{Duration, Instant};

    use bastion_core::Paths;
    use bastion_protocol::pb::command::Body;
    use bastion_protocol::pb::prompt_block::Block;
    use bastion_protocol::pb::{SessionState, WorkspaceState};
    use serde_json::{Value, json};

    use super::common::archive_world::work;
    use super::common::engine_world::{EngineWorld, PATIENCE};
    use super::common::move_world::{assert_error, intents, move_folder, move_rows, ok, prepare, refused};
    use super::common::write;
    use super::*;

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
        w.registry
            .subscribe_host()
            .snapshot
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

    /// The workspace is `READY` with no move, and no row of `move_id` is open.
    fn back_and_clear(w: &EngineWorld, id: &str, move_id: &str) {
        let stored = w.stored_workspace(id);
        assert_eq!(stored.state, WorkspaceState::Ready as i32, "{stored:?}");
        assert_eq!(
            (
                stored.step,
                &stored.error,
                stored.move_id.as_str(),
                stored.moved_to_host_id.as_str()
            ),
            (0, &None, "", ""),
            "{stored:?}"
        );
        assert!(!move_folder(w, move_id).exists(), "the package folder is removed");
        assert!(intents(w).is_empty(), "{:?}", intents(w));
        let row = w.store.lock().expect("lock").move_row(move_id).expect("read").expect("the row");
        assert_eq!(row.state, MoveRowState::Cancelled);
        assert!(row.done_ms.is_some());
    }

    /// The check of the queues before step 1 (check finding 1): a prompt
    /// queued while the measure runs (here it waits for the line of the
    /// checkpoints, which the test holds) refuses the move, and nothing
    /// changes: the turn runs on and the prompt waits.
    #[tokio::test(flavor = "multi_thread")]
    async fn e806a_prompt_queued_during_the_measure_refused() {
        let w = EngineWorld::new("exit 1").await;
        fake_agent(&w);
        let work = work(&w).await;
        let id = work.id().to_string();
        let chat_id = match w
            .run(Body::CreateChat(pb::CreateChat {
                workspace_id: id.clone(),
                ..Default::default()
            }))
            .await
        {
            Ok(pb::command_result::Result::Chat(chat)) => chat.chat_id,
            other => panic!("create_chat: {other:?}"),
        };
        w.run(send(&chat_id, "first")).await.expect("the first prompt");
        until(
            "the end of the first turn",
            || listed(&w, &chat_id),
            |chat| chat.state() == SessionState::Idle,
        )
        .await;
        write(&w.top.join("hold"), "");
        w.run(send(&chat_id, "second")).await.expect("the second prompt");
        until("the second turn", || lines(&w, "prompts.jsonl"), |prompts| prompts.len() == 2).await;

        let line = w.engine.checkpoint_line(&id);
        let held = line.lock().await;
        let queue_meanwhile = async {
            // Long enough for the prepare to read the queues and reach the
            // line; a prepare that comes later is refused all the same.
            tokio::time::sleep(Duration::from_secs(2)).await;
            w.run(send(&chat_id, "third")).await.expect("the third prompt");
            until("a prompt that waits", || listed(&w, &chat_id), |chat| chat.queued == 1).await;
            drop(held);
        };
        let target = new_id();
        let (result, ()) = tokio::join!(prepare(&w, &id, &target, &[], false), queue_meanwhile);

        let error = refused("move_out_prepare", result);
        assert_error(&error, ErrorCode::FailedPrecondition, QUEUED);
        let stored = w.stored_workspace(&id);
        assert_eq!(stored.state, WorkspaceState::Ready as i32, "{stored:?}");
        assert_eq!((stored.move_id.as_str(), stored.moved_to_host_id.as_str()), ("", ""));
        assert!(intents(&w).is_empty(), "{:?}", intents(&w));
        assert!(move_rows(&w).is_empty(), "{:?}", move_rows(&w));
        assert_eq!(listed(&w, &chat_id).state(), SessionState::Running);
        assert_eq!(listed(&w, &chat_id).queued, 1);
        assert!(lines(&w, "controls.jsonl").iter().all(|line| line["subtype"] != "interrupt"));
        std::fs::remove_file(w.top.join("hold")).expect("remove");
        w.engine.stop_agents().await;
        w.registry.shutdown().await;
    }

    /// `move_out_back` of a prepared move (7.3, the card's trap): step 1
    /// names the target in `moved_to_host_id`; the way back removes the
    /// package, clears `move_id` and `moved_to_host_id`, cancels the row and
    /// closes the intent. Again: no error. An unknown move is `NOT_FOUND`,
    /// a finished one `FINISHED`.
    #[tokio::test(flavor = "multi_thread")]
    async fn e806a_back_from_a_prepared_move() {
        let w = EngineWorld::new("exit 1").await;
        let work = work(&w).await;
        let id = work.id().to_string();
        let target = new_id();
        let manifest = ok("move_out_prepare", prepare(&w, &id, &target, &[], false).await);
        assert_eq!(w.stored_workspace(&id).moved_to_host_id, target);
        assert!(move_folder(&w, &manifest.move_id).join("repo.bundle").exists());

        let back = w.engine.move_out_back(&manifest.move_id).await.expect("back to READY");
        assert_eq!(back, w.stored_workspace(&id));
        back_and_clear(&w, &id, &manifest.move_id);
        w.engine.move_out_back(&manifest.move_id).await.expect("again: no error");
        back_and_clear(&w, &id, &manifest.move_id);
        for unknown in [new_id(), "../x".to_string()] {
            let error = w.engine.move_out_back(&unknown).await.expect_err("no such move");
            assert_eq!(error.code, ErrorCode::NotFound, "{unknown}: {error:?}");
        }

        let again = ok("move_out_prepare", prepare(&w, &id, &target, &[], false).await);
        w.store
            .lock()
            .expect("lock")
            .end_move(&again.move_id, MoveRowState::Finished, now_ms())
            .expect("finished");
        let error = w.engine.move_out_back(&again.move_id).await.expect_err("finished");
        assert_eq!((error.code, error.message.as_str()), (ErrorCode::FailedPrecondition, FINISHED));
        w.registry.shutdown().await;
    }

    /// 7.3 step 4: a package that cannot be made (a checked shared folder
    /// that is a link in the main folder) goes back to `READY` after its
    /// folder was made: the folder is removed, the row cancelled, the
    /// target cleared.
    #[tokio::test(flavor = "multi_thread")]
    async fn e806a_package_failure_back_to_ready() {
        let w = EngineWorld::new("exit 1").await;
        let work = work(&w).await;
        let id = work.id().to_string();
        std::fs::rename(work.main.join("data"), work.main.join("data-real")).expect("aside");
        std::os::unix::fs::symlink(work.main.join("data-real"), work.main.join("data")).expect("a link");

        let error = refused("move_out_prepare", prepare(&w, &id, &new_id(), &["data"], false).await);
        assert_eq!(error.code, ErrorCode::FailedPrecondition as i32, "{error:?}");
        let rows = move_rows(&w);
        assert_eq!(rows.len(), 1, "{rows:?}");
        back_and_clear(&w, &id, &rows[0].move_id);
        w.registry.shutdown().await;
    }

    /// `MOVE_DISK_SPARE_BYTES`: exactly `bytes` and the spare free passes;
    /// one byte less is `DISK`.
    #[test]
    fn e806a_disk_at_the_limit() {
        let bytes = 123_456_789;
        disk_refusal(bytes, bytes + MOVE_DISK_SPARE_BYTES).expect("exactly enough");
        disk_refusal(bytes, u64::MAX).expect("more than enough");
        let error = disk_refusal(bytes, bytes + MOVE_DISK_SPARE_BYTES - 1).expect_err("one byte less");
        assert_eq!(error.code, ErrorCode::FailedPrecondition);
        assert_eq!(error.message, "this host needs 2 GB free to make the package");
        let error = disk_refusal(u64::MAX, u64::MAX - 1).expect_err("a need that does not fit");
        assert_eq!(error.code, ErrorCode::FailedPrecondition);
    }

    /// The GB of the text: what the host needs free, `bytes` and the spare,
    /// over 10^9 and rounded up.
    #[test]
    fn e806a_disk_text_rounds_up() {
        let text = |need: u64| disk_refusal(need - MOVE_DISK_SPARE_BYTES, 0).expect_err("refused").message;
        assert_eq!(text(2 * GB), "this host needs 2 GB free to make the package");
        assert_eq!(text(2 * GB + 1), "this host needs 3 GB free to make the package");
        assert_eq!(text(MOVE_DISK_SPARE_BYTES), "this host needs 2 GB free to make the package");
        assert_eq!(text(5 * GB - 1), "this host needs 5 GB free to make the package");
    }

    /// The lead's finding 5: a shared folder that a move takes is measured
    /// at the prepare as `shared.pack` holds it, and a name in it that
    /// cannot travel refuses before anything is stopped. The old prepare
    /// measured none, made the move row, stopped the chats, and failed at
    /// step 4.
    #[tokio::test(flavor = "multi_thread")]
    async fn fix_agents_engine_a_shared_name_that_cannot_travel_refuses_at_the_prepare() {
        let w = EngineWorld::new("exit 1").await;
        let project = w.project("alpha", r#"{"sharedFolders": ["data"]}"#).await;
        write(&w.main("alpha").join("data/bad\u{1}name.txt"), "x");
        let workspace = w.workspace(&project.project_id).await;
        let id = workspace.workspace_id.clone();
        let error = refused("move_out_prepare", prepare(&w, &id, &new_id(), &["data"], false).await);
        assert_eq!(error.code, ErrorCode::FailedPrecondition as i32);
        assert!(error.message.contains("cannot travel"), "{}", error.message);
        let stored = w.stored_workspace(&id);
        assert_eq!(stored.state, WorkspaceState::Ready as i32, "{stored:?}");
        assert!(intents(&w).is_empty(), "{:?}", intents(&w));
        assert!(move_rows(&w).is_empty(), "{:?}", move_rows(&w));
        w.registry.shutdown().await;
    }

    /// `shared_bytes` counts the files of the shared folders, no link
    /// followed, as `shared.pack` holds them.
    #[test]
    fn fix_agents_engine_the_shared_folders_of_a_move_are_measured() {
        let top = tempfile::tempdir().expect("a folder");
        let main = top.path().join("main");
        std::fs::create_dir_all(main.join("data/deep")).expect("folders");
        std::fs::write(main.join("data/a.txt"), "12345").expect("write");
        std::fs::write(main.join("data/deep/b.txt"), "123").expect("write");
        std::os::unix::fs::symlink("a.txt", main.join("data/link")).expect("a link");
        // The pack of step 4: the 8 bytes of the files, the link's target,
        // and the headers.
        assert!(move_package::shared_bytes(&main, &["data".into()]).expect("measured") > 8 + 5);
        assert_eq!(move_package::shared_bytes(&main, &[]).expect("nothing"), 0);
        std::fs::create_dir_all(main.join("data/.GIT")).expect("a folder");
        let error = move_package::shared_bytes(&main, &["data".into()]).expect_err("a .git part");
        assert_eq!(error.code, ErrorCode::FailedPrecondition);
    }

    /// A shared folder is walked with no link followed; one with a link on
    /// the way to it, or missing, holds nothing.
    #[test]
    fn e806a_shared_folder_follows_no_link() {
        let top = tempfile::tempdir().expect("a folder");
        let main = top.path().join("main");
        let elsewhere = top.path().join("elsewhere");
        std::fs::create_dir_all(main.join("data/deep")).expect("folders");
        std::fs::create_dir_all(&elsewhere).expect("folders");
        std::fs::write(main.join("data/a.txt"), "12345").expect("write");
        std::fs::write(main.join("data/deep/b.txt"), "123").expect("write");
        std::fs::write(elsewhere.join("far.txt"), "far away").expect("write");
        std::os::unix::fs::symlink(&elsewhere, main.join("data/link")).expect("a link");
        std::os::unix::fs::symlink(&elsewhere, main.join("linked")).expect("a link");

        let seen = shared_folder(&main, "data");
        assert_eq!((seen.files, seen.bytes, seen.too_large), (2, 8, false));
        assert_eq!(seen.path, "data");
        assert_eq!(
            shared_folder(&main, "linked"),
            pb::MoveSharedFolder {
                path: "linked".into(),
                ..Default::default()
            }
        );
        assert_eq!(shared_folder(&main, "missing").files, 0);
        assert_eq!(shared_folder(&main, "data/deep").bytes, 3);
    }

    /// Fix wave "work", item 2: the limit of step 4 refuses at the prepare,
    /// above `MOVE_PACKAGE_MAX_BYTES` only.
    #[test]
    fn fix_work_the_limit_of_the_package_refuses_above_it_only() {
        assert!(limit_refusal(MOVE_PACKAGE_MAX_BYTES).is_ok());
        let error = limit_refusal(MOVE_PACKAGE_MAX_BYTES + 1).expect_err("above");
        assert_eq!(error.code, ErrorCode::LimitExceeded);
        assert_eq!(error.message, format!("{TOO_LARGE}{} GB", MOVE_PACKAGE_MAX_BYTES >> 30));
    }

    /// Fix wave "work", item 2: the measure of a prepare takes the entries
    /// of `worktree.pack` as the package does, so a lost entry whose name is
    /// not UTF-8 refuses before anything is stopped. The APFS of a Mac holds
    /// no such name: the entry is made up, as git would print it on Linux.
    #[test]
    fn fix_work_a_lost_name_that_is_not_utf8_cannot_travel_at_the_measure() {
        let dir = tempfile::tempdir().expect("temp");
        let lost = [Lost {
            raw: b"big-\xff.bin".to_vec(),
            path: "big-\u{fffd}.bin".to_string(),
            bytes: CHECKPOINT_FILE_MAX_BYTES + 1,
            why: LostWhy::TooLarge,
        }];
        let error = worktree_entries(dir.path(), &pb::ProjectSettings::default(), b"", &lost).expect_err("refused");
        assert_eq!(error.code, ErrorCode::FailedPrecondition);
        assert!(error.message.contains("cannot travel"), "{}", error.message);
    }
}
