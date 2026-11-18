//! Card E806a. The source of a move: `preview_move` and `move_out_prepare`
//! (CONTRACTS-8.md 7.2, 7.3), and the way back to `READY`.
//!
//! As an archive (`archive.rs`, whose helpers `archivable`, `lost_of`,
//! `worktree_folder`, `crash_point` are `pub(crate)` for this file): one
//! command of a workspace at a time, an intent `move_out` whose step is
//! written before each step, and a step that can run again. `engine.rs`
//! runs each command as a task of its own (CONTRACTS-8.md 3.1). The package
//! of step 4 is `move_package::make_package` (card E806b).

use std::collections::{BTreeMap, BTreeSet};
use std::ffi::OsStr;
use std::os::unix::ffi::OsStrExt;
use std::path::{Path, PathBuf};

use pitwall_core::EngineError;
use pitwall_core::limits::{CHECKPOINT_FILE_MAX_BYTES, MOVE_DISK_SPARE_BYTES, MOVE_PACK_ENTRIES_MAX, REBUILD_FOLDERS};
use pitwall_protocol::ids::{is_valid_id, new_id};
use pitwall_protocol::pb;
use pitwall_protocol::pb::{ErrorCode, LostWhy, WorkspaceState, WorkspaceStep};
use pitwall_store::{MoveRow, MoveRowState, MoveSide, ProjectRow};
use pitwall_term::session::State as SessionState;
use prost::Message;

use crate::checkpoint::git_fed;
use crate::copy::matches;
use crate::engine::{Engine, MOVE_OUT, failed, now_ms};
use crate::lost::{self, Lost};
use crate::move_chats_out::chats_out;
use crate::move_out_end::FINISHED;
use crate::move_package::{self, PackageRequest};
use crate::moves::tree_bytes;

/// The texts of 7.3 that a client reads. The refusals of an archive keep
/// their own texts (CONTRACTS-6.md 7.2, `archivable`).
pub const QUEUED: &str = "a chat of this workspace has prompts in its queue: send or cancel them first";
/// Followed by the GB (`bytes / 10^9`, rounded up) and ` GB free to make the package`.
pub const DISK: &str = "this host needs ";
pub const NOT_SHARED: &str = "not a shared folder of this project";
pub const BAD_TARGET: &str = "the target host ID is not valid";
pub const CHECKPOINT_FAILED: &str = "the checkpoint failed: nothing moved";

/// What a client reads when git or the disk failed in a look at the
/// workspace: what they printed can hold a path of the host, so it goes to
/// the log only (as `hidden` in `archive.rs`).
const LOOK_FAILED: &str = "git could not read the workspace. The log of the engine has the cause.";

/// The unit of the `DISK` text.
const GB: u64 = 1_000_000_000;

/// The ignored files of a worktree as `worktree.pack` reads them (7.4).
const IGNORED_STATUS: [&str; 7] = [
    "--no-optional-locks",
    "status",
    "--porcelain=v2",
    "-z",
    "--ignored=matching",
    "--untracked-files=normal",
    "--no-renames",
];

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

/// A git or disk error becomes `LOOK_FAILED`, with its cause in the log.
/// Every other error says what the owner can do.
fn hidden(error: EngineError) -> EngineError {
    match error.code {
        ErrorCode::ToolFailed | ErrorCode::Internal => {
            tracing::error!(%error, "a look at a workspace for a move failed");
            failed(error.code, LOOK_FAILED)
        }
        _ => error,
    }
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

/// The free bytes of the volume of `path`, for this user.
async fn free_bytes(path: &Path) -> Result<u64, EngineError> {
    let path = path.to_path_buf();
    tokio::task::spawn_blocking(move || rustix::fs::statvfs(&path))
        .await
        .map_err(|error| EngineError::internal("the free space of the root", error))?
        .map(|stat| stat.f_bavail.saturating_mul(stat.f_frsize))
        .map_err(|error| EngineError::internal("the free space of the root", error))
}

/// True when a part of the path is a folder that a build makes again:
/// never in a package (7.4).
fn rebuilt(path: &str, settings: &pb::ProjectSettings) -> bool {
    path.split('/')
        .any(|part| REBUILD_FOLDERS.contains(&part) || settings.rebuildable.iter().any(|name| name == part))
}

/// Where the files of `worktree.pack` are (7.4): each file of the copy list
/// that git ignores (`status`, as `IGNORED_STATUS` prints it), `.context/`,
/// and the lost entries of the kinds `TOO_LARGE` and `CHANGED_BYTES`. A
/// path below another one is left out: the pack holds it once.
fn worktree_files(worktree: &Path, settings: &pb::ProjectSettings, status: &[u8], lost: &[Lost]) -> Vec<PathBuf> {
    let mut found: BTreeMap<String, PathBuf> = BTreeMap::new();
    for record in status.split(|byte| *byte == 0) {
        let Some(raw) = record.strip_prefix(b"! ") else { continue };
        let Ok(path) = std::str::from_utf8(raw) else { continue };
        if path.ends_with('/') || rebuilt(path, settings) || !settings.copy_list.iter().any(|pattern| matches(pattern, path)) {
            continue;
        }
        let from = worktree.join(path);
        if std::fs::symlink_metadata(&from).is_ok_and(|meta| meta.is_file()) {
            found.insert(path.to_string(), from);
        }
    }
    found.insert(".context".to_string(), worktree.join(".context"));
    for entry in lost
        .iter()
        .filter(|entry| matches!(entry.why, LostWhy::TooLarge | LostWhy::ChangedBytes))
    {
        found.insert(entry.path.trim_end_matches('/').to_string(), worktree.join(entry.relative()));
    }
    let mut kept: BTreeSet<String> = BTreeSet::new();
    let mut out = Vec::new();
    // A path sorts after each of its parents.
    for (path, from) in found {
        if path.match_indices('/').any(|(at, _)| kept.contains(&path[..at])) {
            continue;
        }
        kept.insert(path);
        out.push(from);
    }
    out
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
        let mut head = move_package::manifest_head(self, &id).await.map_err(hidden)?;
        let measured = self
            .measure(&workspace, &project, !head.origin_url.is_empty())
            .await
            .map_err(hidden)?;
        head.bytes = measured.bytes;
        let (main, entries) = (PathBuf::from(&project.main_path), project.settings.shared_folders.clone());
        let shared = tokio::task::spawn_blocking(move || entries.iter().map(|entry| shared_folder(&main, entry)).collect())
            .await
            .map_err(|error| hidden(EngineError::internal("the shared folders of a move", error)))?;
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
    /// (`QUEUED`); `target_host_id` not a valid ID, or the host ID of this
    /// engine (`INVALID_ARGUMENT` `BAD_TARGET`); an entry of
    /// `include_shared` that is not a shared folder of the project
    /// (`INVALID_ARGUMENT` `NOT_SHARED`); less free space on the volume of
    /// the root than the `bytes` of a preview made now plus
    /// `MOVE_DISK_SPARE_BYTES` (`FAILED_PRECONDITION` `DISK` …). A workspace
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
    ///
    /// The refusals run in the order of CONTRACTS-8.md 7.3, which wins over
    /// the list above: the archive's, `QUEUED`, `DISK`, `NOT_SHARED`, then
    /// `BAD_TARGET`. `moved_to_host_id` is set at step 1 (7.3 step 1).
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
        let free = free_bytes(self.paths().root()).await.map_err(hidden)?;
        // The files too large for a checkpoint travel in `worktree.pack`:
        // their size alone can refuse, before the lost list of the preview
        // reads the worktree (its `git ls-files --eol` reads every
        // untracked file whole).
        disk_refusal(self.too_large_bytes(&workspace, &project).await.map_err(hidden)?, free)?;
        let thin = !self.pb_project(&project).await.origin_url.is_empty();
        let bytes = self.measure(&workspace, &project, thin).await.map_err(hidden)?.bytes;
        disk_refusal(bytes, free)?;
        if ask
            .include_shared
            .iter()
            .any(|entry| !project.settings.shared_folders.contains(entry))
        {
            return Err(EngineError::invalid(NOT_SHARED));
        }
        if !is_valid_id(&ask.target_host_id) || ask.target_host_id == self.registry().host_id() {
            return Err(EngineError::invalid(BAD_TARGET));
        }
        // An open row of a way back that stopped half way: it would hold
        // the index `move_open`.
        if let Some(stale) = self.store(|s| s.open_move_of(&id, MoveSide::Out))? {
            tracing::warn!(move_id = %stale.move_id, workspace = %id, "an open move of a READY workspace is cancelled first");
            self.back_in_line(&stale.move_id, &id).await?;
        }
        let move_id = new_id();
        let intent = self.store(|s| s.open_intent(MOVE_OUT, &id, now_ms()))?;
        match self.prepare_steps(workspace, &project, &ask, &intent, &move_id).await {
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
        pb::MoveManifest::decode(row.manifest.as_slice())
            .map(Some)
            .map_err(|error| EngineError::internal("the manifest of a move", error))
    }

    /// Steps 1 to 5 of a prepare. An error leaves the rest to the caller,
    /// which goes back to `READY`.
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

        step(1)?;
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

        let encoded = manifest.encode_to_vec();
        self.store(|s| {
            s.set_intent_step(intent, 5)?;
            s.set_move_manifest(move_id, &encoded)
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
        let intents: Vec<_> = self
            .store(|s| s.open_intents())?
            .into_iter()
            .filter(|intent| intent.kind == MOVE_OUT && intent.subject_id == workspace_id)
            .collect();
        if finished || intents.iter().any(|intent| intent.step >= 6) {
            return Err(failed(ErrorCode::FailedPrecondition, FINISHED));
        }
        let folder = self.paths().move_folder(move_id);
        tokio::task::spawn_blocking(move || match std::fs::remove_dir_all(&folder) {
            Err(error) if error.kind() != std::io::ErrorKind::NotFound => Err(error),
            _ => Ok(()),
        })
        .await
        .map_err(|error| EngineError::internal("remove the package of a move", error))?
        .map_err(|error| EngineError::internal("remove the package of a move", error))?;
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
            let files: u64 = worktree_files(&folder, &settings, &status, &lost)
                .iter()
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
    /// (the lost kind `TOO_LARGE`): at most what `measure` counts, read from
    /// the metadata only.
    async fn too_large_bytes(&self, workspace: &pb::Workspace, project: &ProjectRow) -> Result<u64, EngineError> {
        let folder = self.worktree_folder(&workspace.workspace_id)?;
        let (tools, env) = (self.tools()?, self.project_env(project)?);
        let status = git_fed(tools, &folder, &env, &UNTRACKED_STATUS, b"").await?;
        tokio::task::spawn_blocking(move || {
            status
                .split(|byte| *byte == 0)
                .filter_map(|record| record.strip_prefix(b"? "))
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
        let checkpoints = format!("refs/pitwall/cp/{}/", workspace.workspace_id);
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

#[cfg(test)]
mod tests {
    use super::*;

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
}
