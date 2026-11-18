//! Card E45 (lead). Archive, restore and delete of a workspace
//! (CONTRACTS-6.md section 7, ARCHITECTURE.md 22.6).
//!
//! These commands touch the work of the owner, so three rules hold in every
//! line here. A step that removes something comes after the step that keeps
//! it: the checkpoint and the moves of step 5 and 6 before the removal of
//! the worktree, the copy before the removal of its source (`moves.rs`).
//! Each step can run a second time: an intent in the store says which step
//! began, and a start of the engine or a resend of the command goes on from
//! it. And nothing outside the folders of the workspace is ever removed:
//! its worktree `<root>/w/<id>`, its `state/archive/<id>`, the journals of
//! its chats and its own checkpoint refs.
//!
//! `lost.rs` has the lost list and the choices, `moves.rs` the moves.

use std::collections::{BTreeMap, BTreeSet};
use std::ffi::OsStr;
use std::future::Future;
use std::os::unix::ffi::OsStrExt;
use std::path::{Path, PathBuf};
use std::sync::Arc;

use pitwall_core::EngineError;
use pitwall_core::limits::TOOL_TIMEOUT;
use pitwall_protocol::ids::{is_valid_id, new_id};
use pitwall_protocol::pb;
use pitwall_protocol::pb::host_event::Event;
use pitwall_protocol::pb::{ErrorCode, LostChoice, WorkspaceState, WorkspaceStep};
use pitwall_store::{IntentRow, ProjectRow};
use pitwall_term::session::State as SessionState;
use tokio::sync::Mutex as AsyncMutex;

use crate::engine::{Engine, copy_step, failed, now_ms};
use crate::lost::{self, Choices, LostList};
use crate::moves::{self, Conflict, MoveError};
use crate::tools::{Tools, run, run_to_file};
use crate::{checkpoint, git, project_file, shared};

/// The kinds of the intents of this file (CONTRACTS-6.md 7.1).
const ARCHIVE: &str = "archive";
const RESTORE: &str = "restore";
const DELETE: &str = "delete";

/// True for an intent that this file goes on with at a start.
pub(crate) fn is_archive_intent(kind: &str) -> bool {
    [ARCHIVE, RESTORE, DELETE].contains(&kind)
}

/// What a client reads when git, or the disk, failed in a look at a
/// workspace. What git printed can hold a path of the host: it goes to the
/// log only (CONTRACTS-6.md section 2, "Error texts").
const LOOK_FAILED: &str = "git could not read the workspace. The log of the engine has the cause.";
const ARCHIVE_STOPPED: &str =
    "the archive stopped at a step. The log of the engine has the cause. Send the archive again: it goes on from that step.";
const RESTORE_STOPPED: &str =
    "the restore stopped at a step. The log of the engine has the cause. Send the restore again: it goes on from that step.";
/// The file in `state/archive/<id>` that says: the removal of the worktree
/// began.
const REMOVING: &str = "removing";
/// What an archive keeps of `<git folder>/worktrees/<id>/`.
const GIT_PARTS: [&str; 3] = ["modules", "logs", "refs"];
const FOLDER_THERE: &str = "the folder of this workspace is there already: move it away first";
const DELETE_STOPPED: &str = "the delete stopped. The log of the engine has the cause. Send the delete again: it goes on.";

/// The files in the git folder of a worktree that say that git is in the
/// middle of an operation (7.2).
const OPERATIONS: [&str; 6] = [
    "MERGE_HEAD",
    "CHERRY_PICK_HEAD",
    "REVERT_HEAD",
    "BISECT_LOG",
    "rebase-merge",
    "rebase-apply",
];

/// How a step ended that did not work (7.1).
enum Stop {
    /// Nothing was moved: the workspace goes back to the state before the
    /// command.
    Back(EngineError),
    /// The workspace stays in `ARCHIVING` or `RESTORING` with this error,
    /// and the owner sends the command again.
    Stay(EngineError),
}

/// An error for a client: one of git or of the disk becomes `text`, and its
/// cause goes to the log. Every other error says what the owner can do, and
/// holds no path of the host.
fn hidden(text: &'static str) -> impl Fn(EngineError) -> EngineError {
    move |error| match error.code {
        ErrorCode::ToolFailed | ErrorCode::Internal => {
            tracing::error!(%error, "a step of an archive, a restore or a delete failed");
            failed(error.code, text)
        }
        _ => error,
    }
}

fn move_error(error: MoveError) -> EngineError {
    EngineError::internal("the move of a file of an archive", error)
}

/// A move on a blocking thread: a folder can hold gigabytes.
async fn moved(src: PathBuf, dest: PathBuf, conflict: Conflict) -> Result<(), MoveError> {
    match tokio::task::spawn_blocking(move || moves::move_into(&src, &dest, conflict)).await {
        Ok(result) => result,
        Err(error) => Err(MoveError::Io {
            what: "move",
            path: PathBuf::new(),
            source: std::io::Error::other(error),
        }),
    }
}

/// A command of this file runs as a task of its own: a client that goes
/// away in the middle must not stop an archive between two steps.
async fn detached<T: Send + 'static>(work: impl Future<Output = Result<T, EngineError>> + Send + 'static) -> Result<T, EngineError> {
    tokio::spawn(work)
        .await
        .map_err(|error| EngineError::internal("a command of an archive", error))?
}

fn choices_text(choices: &Choices) -> Result<String, EngineError> {
    let pairs: Vec<(&str, i32)> = choices.iter().map(|(path, wanted)| (path.as_str(), *wanted as i32)).collect();
    serde_json::to_string(&pairs).map_err(|error| EngineError::internal("the choices of an archive", error))
}

fn choices_of(text: &str) -> Result<Choices, EngineError> {
    if text.is_empty() {
        return Ok(Vec::new());
    }
    let pairs: Vec<(String, i32)> =
        serde_json::from_str(text).map_err(|error| EngineError::internal("the choices of an archive", error))?;
    pairs
        .into_iter()
        .map(|(path, wanted)| match LostChoice::try_from(wanted) {
            Ok(wanted) if wanted != LostChoice::Unspecified => Ok((path, wanted)),
            _ => Err(EngineError::internal("the choices of an archive", format!("the choice {wanted}"))),
        })
        .collect()
}

/// Where a test stops the engine. See `Engine::crash_point`.
#[cfg(test)]
#[derive(Default)]
pub(crate) struct CrashHook {
    at: std::sync::Mutex<Option<String>>,
    reached: tokio::sync::Notify,
}

impl Engine {
    /// A place where a kill of the engine is tested: with the hook of a
    /// test set to `name`, the task that comes here never goes on, as if
    /// the engine was killed at this line. Outside the tests it is nothing.
    #[cfg(test)]
    pub(crate) async fn crash_point(&self, name: &str) {
        let here = self.inner.crash.at.lock().is_ok_and(|at| at.as_deref() == Some(name));
        if here {
            self.inner.crash.reached.notify_one();
            std::future::pending::<()>().await;
        }
    }

    #[cfg(not(test))]
    pub(crate) async fn crash_point(&self, _name: &str) {}

    /// Sets the crash point of this engine.
    #[cfg(test)]
    pub(crate) fn crash_at(&self, name: &str) {
        if let Ok(mut at) = self.inner.crash.at.lock() {
            *at = Some(name.to_string());
        }
    }

    /// Waits until a task stopped at the crash point.
    #[cfg(test)]
    pub(crate) async fn crashed(&self) {
        self.inner.crash.reached.notified().await;
    }

    /// `FAILED_PRECONDITION` for a workspace in `ARCHIVING`, `ARCHIVED` or
    /// `RESTORING`: the commands of older parts that need its folder
    /// (CONTRACTS-6.md section 2). Also in `MOVING` and `MOVED`, which
    /// refuse what `ARCHIVING` and `ARCHIVED` refuse (CONTRACTS-8.md 7.12).
    pub(crate) fn not_archived(&self, workspace: &pb::Workspace) -> Result<(), EngineError> {
        let text = match WorkspaceState::try_from(workspace.state) {
            Ok(WorkspaceState::Archiving) => "this workspace is being archived",
            Ok(WorkspaceState::Archived) => "this workspace is archived: restore it first",
            Ok(WorkspaceState::Restoring) => "this workspace is being restored",
            Ok(WorkspaceState::Moving) => "this workspace is moving",
            Ok(WorkspaceState::Moved) => "this workspace moved to another host",
            _ => return Ok(()),
        };
        Err(failed(ErrorCode::FailedPrecondition, text))
    }

    /// One archive, restore or delete of a workspace at a time. The commands
    /// of a move take the same line (CONTRACTS-8.md 7.12: a moving workspace
    /// refuses what an archiving one refuses).
    pub(crate) fn archive_line(&self, workspace_id: &str) -> Arc<AsyncMutex<()>> {
        match self.inner.archive_lines.lock() {
            Ok(mut lines) => lines.entry(workspace_id.to_string()).or_default().clone(),
            // A poisoned map only costs the order: the state of the row
            // still refuses a second command.
            Err(_) => Arc::default(),
        }
    }

    fn open_intent_of(&self, kind: &str, workspace_id: &str) -> Result<Option<IntentRow>, EngineError> {
        Ok(self
            .store(|s| s.open_intents())?
            .into_iter()
            .find(|intent| intent.kind == kind && intent.subject_id == workspace_id))
    }

    fn close(&self, intent_id: &str) {
        if let Err(error) = self.store(|s| s.close_intent(intent_id, now_ms())) {
            tracing::error!(%error, "an intent could not be closed");
        }
    }

    /// `state/archive/<id>`, only for an ID that is a UUID: the path is
    /// built from nothing else.
    fn kept_folder(&self, workspace_id: &str) -> Result<PathBuf, EngineError> {
        if !is_valid_id(workspace_id) {
            return Err(EngineError::internal("the archive of a workspace", "its ID is not a UUID"));
        }
        Ok(self.paths().archive(workspace_id))
    }

    /// `<root>/w/<id>`, by the same rule.
    pub(crate) fn worktree_folder(&self, workspace_id: &str) -> Result<PathBuf, EngineError> {
        if !is_valid_id(workspace_id) {
            return Err(EngineError::internal("the folder of a workspace", "its ID is not a UUID"));
        }
        Ok(self.paths().workspace(workspace_id))
    }

    // ------------------------------------------------- what is refused

    /// The workspace and its project, when an archive is possible (7.2).
    pub(crate) async fn archivable(&self, workspace_id: &str) -> Result<(pb::Workspace, ProjectRow), EngineError> {
        let workspace = self.workspace(workspace_id)?;
        let project = self.project(&workspace.project_id)?;
        if project.kind != pb::ProjectKind::Git {
            return Err(failed(
                ErrorCode::FailedPrecondition,
                "a plain folder is not archived: it is the main folder of the owner",
            ));
        }
        self.not_archived(&workspace)?;
        if workspace.state != WorkspaceState::Ready as i32 {
            return Err(failed(ErrorCode::FailedPrecondition, "this workspace is not ready"));
        }
        let folder = self.worktree_folder(workspace_id)?;
        let (tools, env) = (self.tools()?, self.project_env(&project)?);
        let look = hidden(LOOK_FAILED);
        let head = run(&tools.git, &["symbolic-ref", "--short", "-q", "HEAD"], &folder, &env, TOOL_TIMEOUT)
            .await
            .map_err(&look)?;
        if head.stdout.trim() != workspace.branch || workspace.branch.is_empty() {
            return Err(failed(
                ErrorCode::FailedPrecondition,
                "the worktree is not on the branch of this workspace",
            ));
        }
        let git_dir = run(&tools.git, &["rev-parse", "--absolute-git-dir"], &folder, &env, TOOL_TIMEOUT)
            .await
            .and_then(|done| done.ok("git rev-parse --absolute-git-dir"))
            .map_err(&look)?;
        let git_dir = PathBuf::from(git_dir.stdout.trim());
        // A conflict left in the index (a `stash pop` leaves no mark in the
        // git folder) is an operation too: such an index has no tree, so the
        // archive could not keep it (review finding 2).
        let conflicts = run(&tools.git, &["ls-files", "--unmerged"], &folder, &env, TOOL_TIMEOUT)
            .await
            .and_then(|done| done.ok("git ls-files --unmerged"))
            .map_err(&look)?;
        if OPERATIONS.iter().any(|name| std::fs::symlink_metadata(git_dir.join(name)).is_ok()) || !conflicts.stdout.trim().is_empty() {
            return Err(failed(ErrorCode::FailedPrecondition, "finish or abort the git operation first"));
        }
        Ok((workspace, project))
    }

    // ------------------------------------------------------ the lost list

    /// The lost list of a workspace, as it is now (7.3).
    pub(crate) async fn lost_of(&self, workspace: &pb::Workspace, project: &ProjectRow) -> Result<LostList, EngineError> {
        let folder = self.worktree_folder(&workspace.workspace_id)?;
        let (tools, env) = (self.tools()?, self.project_env(project)?);
        // Under the line of the workspace, as every worktree tree.
        let (tree, left_out) = {
            let line = self.checkpoint_line(&workspace.workspace_id);
            let _one_at_a_time = line.lock().await;
            checkpoint::worktree_tree_all(tools, &folder, &env).await?
        };
        let tmp = self.tmp_folder()?;
        let files = [
            tmp.join(format!("pitwall-lost-{}", new_id())),
            tmp.join(format!("pitwall-lost-{}", new_id())),
            tmp.join(format!("pitwall-lost-{}", new_id())),
        ];
        let printed = async {
            run_to_file(
                &tools.git,
                &["ls-tree", "-r", "-l", "-z", &tree],
                &folder,
                &env,
                TOOL_TIMEOUT,
                &files[0],
            )
            .await?
            .ok("git ls-tree")?;
            let status = [
                "--no-optional-locks",
                "status",
                "--porcelain=v2",
                "-z",
                "--ignored=matching",
                "--untracked-files=normal",
                "--no-renames",
                "--ignore-submodules=all",
            ];
            run_to_file(&tools.git, &status, &folder, &env, TOOL_TIMEOUT, &files[1])
                .await?
                .ok("git status")?;
            let eol = ["ls-files", "--cached", "--others", "--exclude-standard", "--eol", "-z"];
            run_to_file(&tools.git, &eol, &folder, &env, TOOL_TIMEOUT, &files[2])
                .await?
                .ok("git ls-files --eol")?;
            let read = |path: &Path| std::fs::read(path).map_err(|error| EngineError::internal("the lost list", error));
            Ok::<_, EngineError>((read(&files[0])?, read(&files[1])?, read(&files[2])?))
        }
        .await;
        for file in &files {
            if let Err(error) = std::fs::remove_file(file)
                && error.kind() != std::io::ErrorKind::NotFound
            {
                tracing::warn!(%error, "a temporary file of the lost list could not be removed");
            }
        }
        let (tree, status, eol) = printed?;
        let changed = changed_by_filters(tools, &folder, &env, &tree).await?;
        // What a checkout writes into a text file: status 1 is "not set".
        let mut crlf_out = false;
        for (key, wanted) in [("core.autocrlf", "true"), ("core.eol", "crlf")] {
            let set = run(&tools.git, &["config", "--get", key], &folder, &env, TOOL_TIMEOUT).await?;
            crlf_out |= set.success() && set.stdout.trim().eq_ignore_ascii_case(wanted);
        }
        let (main, settings) = (PathBuf::from(&project.main_path), project.settings.clone());
        // The sizes of the folders are read from the disk.
        tokio::task::spawn_blocking(move || {
            let mut list = lost::entries(
                &folder,
                &main,
                &settings,
                &lost::Printed {
                    status: &status,
                    tree: &tree,
                    eol: &eol,
                    crlf_out,
                    left_out: &left_out,
                },
            );
            lost::add_changed(&mut list, &folder, &changed);
            list
        })
        .await
        .map_err(|error| EngineError::internal("the lost list", error))
    }

    /// The rules of `MOVE_TO_SHARED` (7.4), for choices that name every
    /// entry. `INVALID_ARGUMENT` for a rule that is broken.
    fn check_shared(&self, project: &ProjectRow, folder: &Path, list: &LostList, resolved: &Choices) -> Result<(), EngineError> {
        let tops = lost::shared_tops(list, resolved)?;
        if tops.is_empty() {
            return Ok(());
        }
        let main = Path::new(&project.main_path);
        if let project_file::FileState::Broken(_) = project_file::read(main) {
            return Err(EngineError::invalid(
                "the project file cannot be read, so no folder can be added to its shared folders",
            ));
        }
        let mut settings = project.settings.clone();
        for top in &tops {
            if !std::fs::symlink_metadata(folder.join(top)).is_ok_and(|meta| meta.is_dir()) {
                return Err(EngineError::invalid(format!(
                    "\"{top}\" is not a folder: only a folder can become a shared folder"
                )));
            }
            let taken = match std::fs::symlink_metadata(main.join(top)) {
                Ok(meta) if meta.is_dir() => std::fs::read_dir(main.join(top)).map_or(true, |mut entries| entries.next().is_some()),
                Ok(_) => true,
                Err(error) => error.kind() != std::io::ErrorKind::NotFound,
            };
            if taken {
                return Err(EngineError::invalid(format!(
                    "\"{top}\" exists in the main folder already: it cannot take the folder of this workspace"
                )));
            }
            settings.shared_folders.push(top.clone());
        }
        // The name must be one that the project file takes.
        project_file::check_settings(&settings)
    }

    // ------------------------------------------------------- the preview

    /// 7.3.
    pub(crate) async fn preview_archive(&self, ask: pb::PreviewArchive) -> Result<pb::ArchivePreview, EngineError> {
        let (workspace, project) = self.archivable(&ask.workspace_id).await?;
        let list = self.lost_of(&workspace, &project).await.map_err(hidden(LOOK_FAILED))?;
        let mut live_terminals: Vec<String> = self
            .registry()
            .terminals_of(&workspace.workspace_id)
            .into_iter()
            .filter(|id| {
                self.registry()
                    .session(id)
                    .is_some_and(|session| session.status().borrow().state != SessionState::Exited)
            })
            .collect();
        live_terminals.sort();
        Ok(pb::ArchivePreview {
            lost: lost::page(&list.entries),
            running_chats: self.running_chats_of(&workspace.workspace_id),
            live_terminals,
        })
    }

    // ------------------------------------------------------- the archive

    /// 7.4. The answer is the workspace in `ARCHIVED`.
    pub(crate) async fn archive_workspace(&self, ask: pb::ArchiveWorkspace) -> Result<pb::Workspace, EngineError> {
        let engine = self.clone();
        detached(async move { engine.archive_now(ask).await }).await
    }

    async fn archive_now(&self, ask: pb::ArchiveWorkspace) -> Result<pb::Workspace, EngineError> {
        let line = self.archive_line(&ask.workspace_id);
        let _one = line.lock().await;
        let workspace = self.workspace(&ask.workspace_id)?;
        // The same command again after a step that failed: it goes on
        // from that step, and the choices of the resend are not read.
        if workspace.state == WorkspaceState::Archiving as i32 && workspace.error.is_some() {
            let project = self.project(&workspace.project_id)?;
            let intent = self
                .open_intent_of(ARCHIVE, &workspace.workspace_id)?
                .ok_or_else(|| EngineError::internal("the archive", "it has no intent"))?;
            return self.archive_from(workspace, project, &intent.intent_id, intent.step).await;
        }
        let (mut workspace, project) = self.archivable(&ask.workspace_id).await?;
        let list = self.lost_of(&workspace, &project).await.map_err(hidden(LOOK_FAILED))?;
        let choices = lost::check_choices(&list.entries, &ask.choices)?;
        let folder = self.worktree_folder(&workspace.workspace_id)?;
        // A list that fits the choices always resolves: `check_choices` named every entry.
        let resolved = lost::resolve(&list.entries, &choices).map_err(|path| EngineError::invalid(format!("\"{path}\" has no choice")))?;
        self.check_shared(&project, &folder, &list, &resolved)?;
        // Step 1. From here on the store says what goes on.
        let id = workspace.workspace_id.clone();
        let text = choices_text(&choices)?;
        let intent = self.store(|s| {
            let intent = s.open_intent(ARCHIVE, &id, now_ms())?;
            s.set_intent_step(&intent, 1)?;
            s.set_archive_choices(&id, &text)?;
            Ok(intent)
        })?;
        workspace.state = WorkspaceState::Archiving as i32;
        workspace.step = WorkspaceStep::Archive as i32;
        workspace.error = None;
        if let Err(error) = self.store(|s| s.update_workspace(&workspace)) {
            self.close(&intent);
            return Err(error);
        }
        self.publish_workspace(&workspace);
        self.archive_from(workspace, project, &intent, 1).await
    }

    /// Runs the steps of an archive from `from`, and writes how they ended.
    async fn archive_from(
        &self,
        mut workspace: pb::Workspace,
        project: ProjectRow,
        intent: &str,
        from: u32,
    ) -> Result<pb::Workspace, EngineError> {
        if workspace.error.take().is_some() {
            self.store(|s| s.update_workspace(&workspace))?;
            self.publish_workspace(&workspace);
        }
        match self.archive_steps(&mut workspace, &project, intent, from).await {
            Ok(()) => Ok(workspace),
            Err(Stop::Back(error)) => {
                self.back_to_ready(&mut workspace, intent);
                Err(error)
            }
            Err(Stop::Stay(error)) => {
                workspace.error = Some(error.to_pb());
                if let Err(store_error) = self.store(|s| s.update_workspace(&workspace)) {
                    tracing::error!(%store_error, "the error of an archive could not be written");
                }
                self.publish_workspace(&workspace);
                Err(error)
            }
        }
    }

    /// An archive that moved nothing ends: the workspace is `READY` again,
    /// the two archive columns are cleared, and the intent is closed.
    fn back_to_ready(&self, workspace: &mut pb::Workspace, intent: &str) {
        workspace.state = WorkspaceState::Ready as i32;
        workspace.step = WorkspaceStep::Unspecified as i32;
        workspace.error = None;
        let written = self.store(|s| {
            s.update_workspace(workspace)?;
            s.clear_archive(&workspace.workspace_id)
        });
        if let Err(error) = written {
            tracing::error!(%error, "a workspace could not be put back to READY after an archive that stopped");
        }
        self.publish_workspace(workspace);
        self.close(intent);
    }

    async fn archive_steps(&self, workspace: &mut pb::Workspace, project: &ProjectRow, intent: &str, from: u32) -> Result<(), Stop> {
        let id = workspace.workspace_id.clone();
        let stay = |error: EngineError| Stop::Stay(hidden(ARCHIVE_STOPPED)(error));
        let step = |n: u32| self.store(|s| s.set_intent_step(intent, n));
        if from <= 1 {
            self.crash_point("archive:1").await;
            self.stop_chats_of(&id).await;
        }
        if from <= 2 {
            step(2).map_err(Stop::Back)?;
            self.crash_point("archive:2").await;
            for terminal in self.registry().terminals_of(&id) {
                self.registry().close(&terminal).await;
            }
        }
        if from <= 3 {
            step(3).map_err(Stop::Back)?;
            self.crash_point("archive:3").await;
            // The owner's index is part of what the checkpoint keeps.
            let taken = async {
                let taken = self
                    .take_checkpoint(workspace, project, pb::CheckpointKind::BeforeArchive, "")
                    .await?;
                self.keep_index(workspace, project, taken.n).await?;
                Ok::<_, EngineError>(taken)
            }
            .await
            .map_err(|error| {
                tracing::error!(%error, workspace = %id, "the checkpoint of an archive failed");
                Stop::Back(failed(ErrorCode::ToolFailed, "the checkpoint failed: nothing was archived"))
            })?;
            // The number and step 4 in one write: an archive that goes on
            // from step 4 always knows a checkpoint.
            self.store(|s| s.set_archive_checkpoint(&id, taken.n, intent, 4))
                .map_err(Stop::Back)?;
        }
        let folder = self.worktree_folder(&id).map_err(stay)?;
        let mut list = None;
        if from <= 4 {
            self.crash_point("archive:4").await;
            let now = self.lost_of(workspace, project).await.map_err(stay)?;
            let choices = self.stored_choices(&id).map_err(stay)?;
            let changed = || Stop::Back(failed(ErrorCode::FailedPrecondition, "files changed since the preview"));
            let resolved = lost::resolve(&now.entries, &choices).map_err(|path| {
                tracing::info!(%path, workspace = %id, "a lost entry has no choice: the archive stops");
                changed()
            })?;
            self.check_shared(project, &folder, &now, &resolved).map_err(|error| {
                tracing::info!(%error, workspace = %id, "a move to a shared folder is not possible any more: the archive stops");
                changed()
            })?;
            // From now on each entry has its own choice: a later run needs
            // no entry `…`, and knows which folders become shared.
            let text = choices_text(&resolved).map_err(stay)?;
            self.store(|s| s.set_archive_choices(&id, &text)).map_err(stay)?;
            list = Some(now);
        }
        if from <= 5 {
            step(5).map_err(stay)?;
            self.crash_point("archive:5").await;
            let now = match list {
                Some(now) => now,
                None => self.lost_of(workspace, project).await.map_err(stay)?,
            };
            let choices = self.stored_choices(&id).map_err(stay)?;
            self.keep_and_share(&id, project, &folder, &now, &choices).await.map_err(stay)?;
        }
        if from <= 6 {
            step(6).map_err(stay)?;
            self.crash_point("archive:6").await;
            let kept = self.kept_folder(&id).map_err(stay)?.join("context");
            moved(folder.join(".context"), kept, Conflict::Beside)
                .await
                .map_err(|error| stay(move_error(error)))?;
        }
        if from <= 7 {
            step(7).map_err(stay)?;
            self.crash_point("archive:7").await;
            self.last_look_and_removal(workspace, project, &folder, intent)
                .await
                .map_err(stay)?;
        }
        step(8).map_err(stay)?;
        self.crash_point("archive:8").await;
        workspace.state = WorkspaceState::Archived as i32;
        workspace.step = WorkspaceStep::Unspecified as i32;
        workspace.error = None;
        workspace.archived_ms = now_ms();
        self.store(|s| s.update_workspace(workspace)).map_err(stay)?;
        self.publish_workspace(workspace);
        self.close(intent);
        Ok(())
    }

    fn stored_choices(&self, workspace_id: &str) -> Result<Choices, EngineError> {
        choices_of(&self.store(|s| s.archive_of(workspace_id))?.1)
    }

    /// Step 5 of an archive. `KEEP`: the entry moves to
    /// `state/archive/<id>/files/<path>`. `MOVE_TO_SHARED`: the top folder
    /// moves to the main folder and becomes a shared folder. `DELETE`:
    /// nothing now. An entry with no choice is kept: it came while an
    /// archive that stopped waited to go on.
    async fn keep_and_share(
        &self,
        id: &str,
        project: &ProjectRow,
        folder: &Path,
        list: &LostList,
        choices: &Choices,
    ) -> Result<(), EngineError> {
        let files = self.kept_folder(id)?.join("files");
        let tops: BTreeSet<&str> = choices
            .iter()
            .filter(|(_, wanted)| *wanted == LostChoice::MoveToShared)
            .map(|(path, _)| lost::top_of(path))
            .collect();
        let named: BTreeMap<&str, LostChoice> = choices.iter().map(|(path, wanted)| (path.as_str(), *wanted)).collect();
        for entry in &list.entries {
            let keep = match named.get(entry.path.as_str()) {
                Some(wanted) => *wanted == LostChoice::Keep,
                // It goes with its folder to the main folder, and is kept there.
                None => !tops.contains(lost::top_of(&entry.path)),
            };
            if !keep {
                continue;
            }
            let relative = entry.relative();
            // A folder on the way that became a link since the list was
            // made would lead out of the worktree.
            if !moves::stays_inside(folder, &relative) {
                return Err(EngineError::internal("keep a file of an archive", "its path leaves the worktree"));
            }
            moved(folder.join(&relative), files.join(&relative), Conflict::Beside)
                .await
                .map_err(move_error)?;
            self.crash_point("archive:5:kept").await;
        }
        for top in tops {
            self.share(project, folder, top).await?;
        }
        Ok(())
    }

    /// `MOVE_TO_SHARED` for one top folder: the folder moves to the main
    /// folder, then the project file gets it in its shared folders. A file
    /// of the main folder is never written over.
    async fn share(&self, project: &ProjectRow, folder: &Path, top: &str) -> Result<(), EngineError> {
        let main = PathBuf::from(&project.main_path);
        let (src, dest) = (folder.join(top), main.join(top));
        // Not a real folder: it moved already, or it is the link of a restore.
        if std::fs::symlink_metadata(&src).is_ok_and(|meta| meta.is_dir()) {
            moved(src, dest.clone(), Conflict::Refuse).await.map_err(|error| match error {
                MoveError::Taken(_) => failed(
                    ErrorCode::FailedPrecondition,
                    format!("\"{top}\" in the main folder holds other files now: move them away, then send the archive again"),
                ),
                error => move_error(error),
            })?;
        }
        self.crash_point("archive:5:shared").await;
        if !std::fs::symlink_metadata(&dest).is_ok_and(|meta| meta.is_dir()) {
            return Ok(());
        }
        let mut row = self.refresh_project(self.project(&project.project_id)?).await?;
        if !row.settings.shared_folders.iter().any(|entry| entry == top) {
            row.settings.shared_folders.push(top.to_string());
            // The file first, as `update_project` does.
            project_file::write(&main, &row.settings)?;
            self.store(|s| s.update_project(&row))?;
            self.publish_project(&row).await;
        }
        let exclude = git::common_dir(self.tools()?, &main, &self.project_env(project)?)
            .await?
            .join("info/exclude");
        shared::add_exclude_line(&exclude, &format!("/{top}"))?;
        Ok(())
    }

    /// The commit of checkpoint `n` of a workspace, from its row: the
    /// engine never learns it from a ref (CONTRACTS-5.md section 16 rule
    /// 5). `None`: no such row (0 is no checkpoint).
    fn checkpoint_commit(&self, workspace_id: &str, n: u32) -> Result<Option<String>, EngineError> {
        if n == 0 {
            return Ok(None);
        }
        Ok(self.store(|s| s.checkpoint(workspace_id, n))?.map(|row| row.commit_id))
    }

    /// The index of the owner, kept beside checkpoint `n`
    /// (`checkpoint::keep_index`). One that cannot be kept (an index with
    /// a conflict in it, a ref that cannot be written) stops the archive
    /// before anything is removed: the bytes that only the index holds are
    /// in no checkpoint (review finding 2).
    pub(crate) async fn keep_index(&self, workspace: &pb::Workspace, project: &ProjectRow, n: u32) -> Result<(), EngineError> {
        let id = &workspace.workspace_id;
        let folder = self.worktree_folder(id)?;
        let (tools, env) = (self.tools()?, self.project_env(project)?);
        // Under the line of the workspace: a checkpoint sweeps the scratch files.
        let line = self.checkpoint_line(id);
        let _one_at_a_time = line.lock().await;
        checkpoint::keep_index(tools, &folder, &env, id, n).await
    }

    /// Step 7 of an archive. First a last look, on every way that leads
    /// here (the first run, a resend, a start of the engine): an archive
    /// can wait for hours between its checkpoint and this step, with the
    /// worktree in place. So what would be lost now and has no `DELETE`
    /// is kept, as in step 5, and the checkpoint is taken again: its
    /// number is the one that a restore reads. Then a mark says that the
    /// removal begins, and from there on nothing is looked at again (a
    /// worktree that is half removed must never become the checkpoint).
    /// Then `git worktree remove --force`, whatever is left of
    /// `<root>/w/<id>`, and `git worktree prune`. The branch stays.
    async fn last_look_and_removal(
        &self,
        workspace: &pb::Workspace,
        project: &ProjectRow,
        folder: &Path,
        intent: &str,
    ) -> Result<(), EngineError> {
        let id = &workspace.workspace_id;
        let (tools, env) = (self.tools()?, self.project_env(project)?);
        let main = Path::new(&project.main_path);
        let kept = self.kept_folder(id)?;
        let mark = kept.join(REMOVING);
        // CONTRACTS-8.md 7.11 a, as step 6 of a move does: a link or a file
        // at the place of the worktree, or a `.git` whose git folder is not
        // this worktree's, is not the engine's. Nothing is removed, and the
        // owner moves it away. A folder with no `.git` goes on only after
        // the mark: a removal that stopped half way.
        let marked = tokio::fs::symlink_metadata(&mark).await.is_ok();
        match tokio::fs::symlink_metadata(folder).await {
            Ok(meta) => {
                let foreign = !meta.is_dir()
                    || (self.own_git_folder(main, folder, &env).await?.is_none()
                        && (!marked || tokio::fs::symlink_metadata(folder.join(".git")).await.is_ok()));
                if foreign {
                    tracing::error!(workspace = %id, folder = %folder.display(), "the folder of a worktree that is archived is not a worktree of its project: nothing of it was removed");
                    return Err(failed(ErrorCode::FailedPrecondition, FOLDER_THERE));
                }
            }
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
            Err(error) => return Err(EngineError::internal("a look at a worktree", error)),
        }
        if !marked {
            if self.own_git_folder(main, folder, &env).await?.is_some() {
                let now = self.lost_of(workspace, project).await?;
                let choices = self.stored_choices(id)?;
                self.keep_and_share(id, project, folder, &now, &choices).await?;
                self.crash_point("archive:7:kept").await;
                let taken = self
                    .take_checkpoint(workspace, project, pb::CheckpointKind::BeforeArchive, "")
                    .await?;
                self.keep_index(workspace, project, taken.n).await?;
                self.store(|s| s.set_archive_checkpoint(id, taken.n, intent, 7))?;
            }
            self.crash_point("archive:7:checkpoint").await;
            // The checkpoint of the row must be there before anything goes:
            // it is what keeps the work that git tracks.
            // Its commit is the one of its row, never of its ref, and its
            // objects are hashed again within the tool limit (CONTRACTS-5.md
            // section 16 rule 5).
            let n = self.store(|s| s.archive_of(id))?.0;
            let commit = self.checkpoint_commit(id, n)?;
            let there = match &commit {
                Some(commit) => checkpoint::head_of(tools, main, &env, n, commit).await?.is_some(),
                None => false,
            };
            if !there {
                return Err(EngineError::internal(
                    "the removal of a worktree",
                    "the checkpoint of the archive is not there: nothing was removed",
                ));
            }
            if let Some(commit) = &commit {
                checkpoint::check_objects_within(tools, main, &env, n, commit, TOOL_TIMEOUT)
                    .await
                    .map_err(|error| {
                        EngineError::internal("the removal of a worktree", format!("{}: nothing was removed", error.message))
                    })?;
            }
            let marked = (|| {
                std::fs::create_dir_all(&kept)?;
                std::fs::File::create(&mark)?.sync_all()?;
                std::fs::File::open(&kept)?.sync_all()
            })();
            marked.map_err(|error| EngineError::internal("the mark of a removal", error))?;
        }
        // What git keeps for this worktree alone, in its own folder inside
        // the repository, which goes with the worktree: the git folders of
        // its submodules, the reflog of its `HEAD`, and its own refs. They
        // can hold commits that are nowhere else.
        if let Some(own) = self.own_git_folder(main, folder, &env).await? {
            for part in GIT_PARTS {
                moved(own.join(part), kept.join("git").join(part), Conflict::Beside)
                    .await
                    .map_err(move_error)?;
            }
        }
        self.crash_point("archive:7:modules").await;
        {
            let line = self.line(&project.project_id);
            let _turn = line.lock().await;
            self.drop_worktree(id, main, folder, &env).await?;
        }
        std::fs::remove_file(&mark).map_err(|error| EngineError::internal("the mark of a removal", error))
    }

    /// The folder of a worktree inside the repository of its project
    /// (`<common git folder>/worktrees/<name>`), only when its `gitdir`
    /// file points back to `<folder>/.git` (CONTRACTS-8.md 7.11 a). `None`:
    /// the worktree is not there, git does not know it, or its `.git`
    /// names the git folder of another worktree (a log line names it).
    pub(crate) async fn own_git_folder(&self, main: &Path, folder: &Path, env: &git::Env) -> Result<Option<PathBuf>, EngineError> {
        let dot_git = folder.join(".git");
        // A link at the place of the worktree leads to another folder.
        let real = tokio::fs::symlink_metadata(folder).await.is_ok_and(|meta| meta.is_dir());
        if !real || tokio::fs::symlink_metadata(&dot_git).await.is_err() {
            return Ok(None);
        }
        let tools = self.tools()?;
        let said = run(&tools.git, &["rev-parse", "--absolute-git-dir"], folder, env, TOOL_TIMEOUT).await?;
        if !said.success() {
            return Ok(None);
        }
        let own = tokio::fs::canonicalize(said.stdout.trim())
            .await
            .map_err(|error| EngineError::internal("the git folder of a worktree", error))?;
        // Never the git folder of the main folder, or of another repository.
        let worktrees = git::common_dir(tools, main, env).await?.join("worktrees");
        if own.parent() != Some(worktrees.as_path()) {
            return Ok(None);
        }
        // A `.git` can be written to name the git folder of another
        // worktree: that folder points back to its own worktree only. Its
        // `gitdir` holds an absolute path, or one relative to it.
        let back = match tokio::fs::read_to_string(own.join("gitdir")).await {
            Ok(text) => tokio::fs::canonicalize(own.join(text.trim())).await.ok(),
            Err(_) => None,
        };
        if back.is_none() || back != tokio::fs::canonicalize(&dot_git).await.ok() {
            tracing::warn!(folder = %folder.display(), git_folder = %own.display(), "the .git of a worktree names a git folder that does not point back to it: that git folder is not used");
            return Ok(None);
        }
        Ok(Some(own))
    }

    /// Removes the worktree of a workspace from git and from the disk. The
    /// caller holds the line of the project, and knows that nothing of the
    /// owner is in the folder that is not kept elsewhere.
    pub(crate) async fn drop_worktree(&self, id: &str, main: &Path, folder: &Path, env: &git::Env) -> Result<(), EngineError> {
        let tools = self.tools()?;
        if std::fs::symlink_metadata(folder).is_ok() {
            let folder_text = folder.to_string_lossy();
            // Git refuses some worktrees (one with a submodule): what is
            // left goes below.
            match run(
                &tools.git,
                &["worktree", "remove", "--force", folder_text.as_ref()],
                main,
                env,
                TOOL_TIMEOUT,
            )
            .await
            {
                Ok(done) if done.success() => {}
                Ok(done) => tracing::warn!(stderr = %done.stderr.trim(), "git worktree remove did not remove the worktree"),
                Err(error) => tracing::warn!(%error, "git worktree remove did not run"),
            }
        }
        self.crash_point("archive:7:removed").await;
        // Only the folder of this workspace, by its ID: never another path.
        if folder == self.worktree_folder(id)? {
            let left = folder.to_path_buf();
            tokio::task::spawn_blocking(move || match std::fs::symlink_metadata(&left) {
                Ok(meta) if meta.is_dir() => std::fs::remove_dir_all(&left),
                Ok(_) => std::fs::remove_file(&left),
                Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(()),
                Err(error) => Err(error),
            })
            .await
            .map_err(|error| EngineError::internal("remove the folder of a worktree", error))?
            .map_err(|error| EngineError::internal("remove the folder of a worktree", error))?;
        }
        run(&tools.git, &["worktree", "prune"], main, env, TOOL_TIMEOUT)
            .await?
            .ok("git worktree prune")?;
        Ok(())
    }

    // ------------------------------------------------------- the restore

    /// 7.5. The answer is the workspace in `READY`.
    pub(crate) async fn restore_workspace(&self, ask: pb::RestoreWorkspace) -> Result<pb::Workspace, EngineError> {
        let engine = self.clone();
        detached(async move { engine.restore_now(&ask.workspace_id).await }).await
    }

    async fn restore_now(&self, workspace_id: &str) -> Result<pb::Workspace, EngineError> {
        let line = self.archive_line(workspace_id);
        let _one = line.lock().await;
        let mut workspace = self.workspace(workspace_id)?;
        let project = self.project(&workspace.project_id)?;
        if workspace.state == WorkspaceState::Restoring as i32 && workspace.error.is_some() {
            let intent = self
                .open_intent_of(RESTORE, workspace_id)?
                .ok_or_else(|| EngineError::internal("the restore", "it has no intent"))?;
            return self.restore_from(workspace, project, &intent.intent_id, intent.step, true).await;
        }
        if workspace.state != WorkspaceState::Archived as i32 {
            return Err(failed(ErrorCode::FailedPrecondition, "only an archived workspace can be restored"));
        }
        // A delete that stopped removed some of what a restore needs.
        if self.open_intent_of(DELETE, workspace_id)?.is_some() {
            return Err(failed(
                ErrorCode::FailedPrecondition,
                "a delete of this workspace did not finish: send the delete again",
            ));
        }
        // Step 1: what refuses a restore. Nothing changes.
        let look = hidden(LOOK_FAILED);
        let (tools, env) = (self.tools()?, self.project_env(&project)?);
        let main = Path::new(&project.main_path);
        let n = self.store(|s| s.archive_of(workspace_id))?.0;
        // The commit of the row, never of the ref (CONTRACTS-5.md section 16 rule 5).
        let head = match self.checkpoint_commit(workspace_id, n)? {
            Some(commit) => checkpoint::head_of(tools, main, &env, n, &commit)
                .await
                .map_err(&look)?
                .map(|head| (head, commit)),
            None => None,
        };
        let Some((head, commit)) = head else {
            return Err(failed(
                ErrorCode::FailedPrecondition,
                "the checkpoint of this archive is not in the repository any more",
            ));
        };
        match checkpoint::check_objects_within(tools, main, &env, n, &commit, TOOL_TIMEOUT).await {
            Ok(_) => {}
            Err(error) if error.code == ErrorCode::FailedPrecondition => {
                return Err(failed(
                    ErrorCode::FailedPrecondition,
                    "the checkpoint of this archive is damaged in the repository",
                ));
            }
            Err(error) => return Err(look(error)),
        }
        let branch_ref = format!("refs/heads/{}", workspace.branch);
        if git::commit_of(tools, main, &branch_ref, &env).await.map_err(&look)?.is_some() {
            let known = run(
                &tools.git,
                &["merge-base", "--is-ancestor", &branch_ref, &head],
                main,
                &env,
                TOOL_TIMEOUT,
            )
            .await
            .map_err(&look)?;
            match known.status {
                Some(0) => {}
                Some(1) => {
                    return Err(failed(
                        ErrorCode::FailedPrecondition,
                        "the branch has new commits since the archive: make a new workspace from it",
                    ));
                }
                _ => {
                    return Err(look(
                        known
                            .ok("git merge-base --is-ancestor")
                            .err()
                            .unwrap_or_else(|| EngineError::internal("git merge-base", "no status")),
                    ));
                }
            }
        }
        let listing = run(&tools.git, &["worktree", "list", "--porcelain"], main, &env, TOOL_TIMEOUT)
            .await
            .and_then(|done| done.ok("git worktree list"))
            .map_err(&look)?;
        if listing
            .stdout
            .lines()
            .any(|line| line.strip_prefix("branch ") == Some(branch_ref.as_str()))
        {
            return Err(failed(ErrorCode::FailedPrecondition, "the branch is checked out in another folder"));
        }
        // The folder of an archived workspace was removed. One that is
        // there holds something that the engine did not make.
        if std::fs::symlink_metadata(self.worktree_folder(workspace_id)?).is_ok() {
            return Err(failed(ErrorCode::FailedPrecondition, FOLDER_THERE));
        }
        // Step 2. The unique index of the ports counts `RESTORING`: a
        // block that another workspace took is given up first.
        let free = !self.store(|s| s.port_block_taken(workspace_id))?;
        let intent = self.store(|s| {
            let intent = s.open_intent(RESTORE, workspace_id, now_ms())?;
            s.set_intent_step(&intent, 2)?;
            Ok(intent)
        })?;
        if !free {
            workspace.port_base = 0;
        }
        workspace.state = WorkspaceState::Restoring as i32;
        workspace.step = WorkspaceStep::Restore as i32;
        workspace.error = None;
        if let Err(error) = self.store(|s| s.update_workspace(&workspace)) {
            self.close(&intent);
            return Err(error);
        }
        self.publish_workspace(&workspace);
        self.restore_from(workspace, project, &intent, 2, false).await
    }

    /// Runs the steps of a restore from `from`. `again`: the step `from`
    /// began once already.
    async fn restore_from(
        &self,
        mut workspace: pb::Workspace,
        project: ProjectRow,
        intent: &str,
        from: u32,
        again: bool,
    ) -> Result<pb::Workspace, EngineError> {
        if workspace.error.take().is_some() {
            self.store(|s| s.update_workspace(&workspace))?;
            self.publish_workspace(&workspace);
        }
        match self.restore_steps(&mut workspace, &project, intent, from, again).await {
            Ok(()) => Ok(workspace),
            Err(error) => {
                // From step 2 on a restore never goes back by itself (7.1).
                let error = hidden(RESTORE_STOPPED)(error);
                workspace.error = Some(error.to_pb());
                if let Err(store_error) = self.store(|s| s.update_workspace(&workspace)) {
                    tracing::error!(%store_error, "the error of a restore could not be written");
                }
                self.publish_workspace(&workspace);
                Err(error)
            }
        }
    }

    async fn restore_steps(
        &self,
        workspace: &mut pb::Workspace,
        project: &ProjectRow,
        intent: &str,
        from: u32,
        again: bool,
    ) -> Result<(), EngineError> {
        let id = workspace.workspace_id.clone();
        let folder = self.worktree_folder(&id)?;
        let kept = self.kept_folder(&id)?;
        let (tools, env) = (self.tools()?, self.project_env(project)?);
        let main = PathBuf::from(&project.main_path);
        let n = self.store(|s| s.archive_of(&id))?.0;
        let step = |n: u32| self.store(|s| s.set_intent_step(intent, n));
        if from <= 2 {
            self.crash_point("restore:2").await;
            let line = self.line(&project.project_id);
            let _turn = line.lock().await;
            // A second run of this step. A worktree of this project at the
            // folder is what git checked out the first time, and nothing
            // else: the work comes in steps 3 and 4. Anything else there
            // is not the engine's, and stays.
            if again {
                if self.own_git_folder(&main, &folder, &env).await?.is_some() {
                    self.drop_worktree(&id, &main, &folder, &env).await?;
                } else if std::fs::symlink_metadata(&folder).is_ok() {
                    return Err(failed(ErrorCode::FailedPrecondition, FOLDER_THERE));
                } else {
                    // A worktree that git wrote down and never made.
                    run(&tools.git, &["worktree", "prune"], &main, &env, TOOL_TIMEOUT)
                        .await?
                        .ok("git worktree prune")?;
                }
            }
            let branch_ref = format!("refs/heads/{}", workspace.branch);
            if git::commit_of(tools, &main, &branch_ref, &env).await?.is_none() {
                let commit = self
                    .checkpoint_commit(&id, n)?
                    .ok_or_else(|| EngineError::internal("the restore", "the checkpoint of the archive has no row"))?;
                let head = checkpoint::head_of(tools, &main, &env, n, &commit)
                    .await?
                    .ok_or_else(|| EngineError::internal("the restore", "the checkpoint of the archive is gone"))?;
                run(
                    &tools.git,
                    &["branch", "--no-track", &workspace.branch, &head],
                    &main,
                    &env,
                    TOOL_TIMEOUT,
                )
                .await?
                .ok("git branch")?;
            }
            std::fs::create_dir_all(self.paths().workspaces())
                .map_err(|error| EngineError::internal("the folder of the workspaces", error))?;
            let folder_text = folder.to_string_lossy();
            let added = run(
                &tools.git,
                &["worktree", "add", folder_text.as_ref(), &workspace.branch],
                &main,
                &env,
                TOOL_TIMEOUT,
            )
            .await?;
            if !added.success() && (added.stderr.contains("already checked out") || added.stderr.contains("already used by worktree")) {
                return Err(failed(ErrorCode::FailedPrecondition, "the branch is checked out in another folder"));
            }
            added.ok("git worktree add")?;
            self.crash_point("restore:2:added").await;
        }
        if from <= 3 {
            step(3)?;
            self.crash_point("restore:3").await;
            let commit = self
                .checkpoint_commit(&id, n)?
                .ok_or_else(|| EngineError::internal("the restore", "the checkpoint of the archive has no row"))?;
            checkpoint::checkout(tools, &folder, &env, n, &commit).await?;
        }
        if from <= 4 {
            step(4)?;
            self.crash_point("restore:4").await;
            // The kept files first: the copy step skips a file that is
            // there. A kept file takes the place of the file that step 3
            // wrote at its path: it holds the bytes that the owner had (a
            // file whose line ends git changed), and the checkpoint still
            // holds the other.
            moved(kept.join("files"), folder.clone(), Conflict::Replace)
                .await
                .map_err(move_error)?;
            self.crash_point("restore:4:files").await;
            moved(kept.join("context"), folder.join(".context"), Conflict::Beside)
                .await
                .map_err(move_error)?;
            self.crash_point("restore:4:context").await;
            // What git kept for the old worktree alone: where the kept
            // submodules point, the reflog, the refs. They take the place
            // of what `git worktree add` just made.
            if std::fs::symlink_metadata(kept.join("git")).is_ok() {
                let own = self
                    .own_git_folder(&main, &folder, &env)
                    .await?
                    .ok_or_else(|| EngineError::internal("the restore", "the new worktree has no git folder"))?;
                moved(kept.join("git"), own, Conflict::Replace).await.map_err(move_error)?;
            }
            self.crash_point("restore:4:modules").await;
            // The steps of `create_workspace` from COPY, with the settings of now.
            let project = self.refresh_project(self.project(&project.project_id)?).await?;
            copy_step(self, &project, &folder, false).await?;
            let tracked = git::tracked(tools, &folder, &env).await?;
            let exclude = git::common_dir(tools, &main, &env).await?.join("info/exclude");
            for entry in &project.settings.shared_folders {
                // A folder that this workspace kept, under a name that the
                // project shares since: no link can take its place. The
                // owner cannot move it (no terminal opens in `RESTORING`),
                // so the text says what he can do from the app.
                let real = std::fs::symlink_metadata(folder.join(entry)).is_ok_and(|meta| meta.is_dir());
                if real && std::fs::read_dir(folder.join(entry)).is_ok_and(|mut inside| inside.next().is_some()) {
                    return Err(failed(
                        ErrorCode::FailedPrecondition,
                        format!(
                            "\"{entry}\" is a folder with files in this workspace, and a shared folder of the project: \
                             take it out of the shared folders of the project, then restore again"
                        ),
                    ));
                }
                shared::link_shared(&main, &folder, entry, &tracked, &exclude)?;
            }
            shared::make_context(&folder, &exclude)?;
            workspace.port_base = self.store(|s| s.take_port_block(&id))?;
        }
        if from <= 5 {
            step(5)?;
            self.crash_point("restore:5").await;
            let project = self.refresh_project(self.project(&project.project_id)?).await?;
            self.setup(&project, workspace).await?;
        }
        step(6)?;
        self.crash_point("restore:6").await;
        self.end_restore(workspace, intent)
    }

    /// Step 6 of a restore: `READY`, the archive columns cleared, and the
    /// folder of the archive removed, which holds no file any more. Can
    /// run a second time.
    fn end_restore(&self, workspace: &mut pb::Workspace, intent: &str) -> Result<(), EngineError> {
        workspace.state = WorkspaceState::Ready as i32;
        workspace.step = WorkspaceStep::Unspecified as i32;
        workspace.error = None;
        workspace.archived_ms = 0;
        self.store(|s| {
            s.update_workspace(workspace)?;
            s.clear_archive(&workspace.workspace_id)
        })?;
        self.publish_workspace(workspace);
        // Only empty folders go: a file that is still there was not moved
        // back, and it stays where the owner can find it.
        if !moves::remove_empty_tree(&self.kept_folder(&workspace.workspace_id)?) {
            tracing::warn!(workspace = %workspace.workspace_id, "the folder of an archive still holds files after its restore: it stays");
        }
        self.close(intent);
        Ok(())
    }

    // -------------------------------------------------------- the delete

    /// 7.6.
    pub(crate) async fn delete_workspace(&self, ask: pb::DeleteWorkspace) -> Result<(), EngineError> {
        let engine = self.clone();
        detached(async move { engine.delete_now(ask).await }).await
    }

    async fn delete_now(&self, ask: pb::DeleteWorkspace) -> Result<(), EngineError> {
        let line = self.archive_line(&ask.workspace_id);
        let _one = line.lock().await;
        let workspace = self.workspace(&ask.workspace_id)?;
        if workspace.state != WorkspaceState::Archived as i32 {
            return Err(failed(ErrorCode::FailedPrecondition, "only an archived workspace can be deleted"));
        }
        if ask.name != workspace.name {
            return Err(EngineError::invalid("the name does not match"));
        }
        // A delete that failed left its intent: it goes on under it.
        let intent = match self.open_intent_of(DELETE, &workspace.workspace_id)? {
            Some(intent) => intent.intent_id,
            None => self.store(|s| s.open_intent(DELETE, &workspace.workspace_id, now_ms()))?,
        };
        self.delete_from(&workspace, &intent).await.map_err(hidden(DELETE_STOPPED))
    }

    /// The files while the rows still exist, then the rows and the intent
    /// in one transaction. Removing what is gone already is no error.
    async fn delete_from(&self, workspace: &pb::Workspace, intent: &str) -> Result<(), EngineError> {
        let id = &workspace.workspace_id;
        let project = self.project(&workspace.project_id)?;
        let chats: Vec<String> = self.store(|s| s.chats_of(id))?.into_iter().map(|chat| chat.chat_id).collect();
        // No command finds the chats any more, and no journal is open.
        self.forget_chats_of(id);
        self.crash_point("delete:journals").await;
        for chat_id in &chats {
            if !is_valid_id(chat_id) {
                return Err(EngineError::internal("the journal of a chat", "its ID is not a UUID"));
            }
            remove_tree(self.paths().chat(chat_id)).await?;
            self.crash_point("delete:journal").await;
        }
        self.crash_point("delete:refs").await;
        let main = Path::new(&project.main_path);
        // With no main folder the refs are gone with it.
        if main.is_dir() {
            checkpoint::remove_refs(self.tools()?, main, &self.project_env(&project)?, id).await?;
        }
        self.crash_point("delete:kept").await;
        remove_tree(self.kept_folder(id)?).await?;
        self.crash_point("delete:rows").await;
        // Before the store closure: the first load of the memory takes the store lock (4.2 rule 8).
        let memory = self.tool_memory().await?;
        self.store(|s| {
            s.delete_workspace_rows(id, intent, now_ms())?;
            memory.remove_workspace(id);
            Ok(())
        })?;
        self.registry().publish(|snapshot| {
            snapshot.chats.retain(|chat| chat.workspace_id != *id);
            None
        });
        for chat_id in chats {
            self.registry().publish(|_| Some(Event::ChatRemoved(pb::Removed { id: chat_id })));
        }
        self.registry().publish(|snapshot| {
            snapshot.workspaces.retain(|old| old.workspace_id != *id);
            Some(Event::WorkspaceRemoved(pb::Removed { id: id.clone() }))
        });
        if let Ok(mut lines) = self.inner.archive_lines.lock() {
            lines.remove(id);
        }
        Ok(())
    }

    // -------------------------------------------- at a start of the engine

    /// An intent of this file that a start of the engine finds
    /// (CONTRACTS-6.md 7.1). The short work is done here, before the chats
    /// are read. The answer is the intent when an archive or a restore
    /// goes on: `go_on` runs it beside the start. An intent whose
    /// workspace has an error set waits for the owner, who sends the
    /// command again. Nothing else is deleted at a start.
    pub(crate) async fn intent_at_start(&self, intent: IntentRow) -> Option<IntentRow> {
        let id = &intent.subject_id;
        let workspace = match self.store(|s| s.workspace(id)) {
            Ok(Some(workspace)) => workspace,
            // The delete ended, or the store came from a backup.
            Ok(None) => {
                self.close(&intent.intent_id);
                return None;
            }
            Err(error) => {
                tracing::error!(%error, "the workspace of an intent could not be read");
                return None;
            }
        };
        let state = WorkspaceState::try_from(workspace.state).unwrap_or(WorkspaceState::Unspecified);
        match (intent.kind.as_str(), state) {
            // A delete goes on. The chats are not read yet: their journals go first.
            (DELETE, WorkspaceState::Archived) => {
                if let Err(error) = self.delete_from(&workspace, &intent.intent_id).await {
                    tracing::error!(%error, workspace = %id, "a delete that did not finish could not go on. The owner sends it again");
                }
                None
            }
            (ARCHIVE, WorkspaceState::Archiving) | (RESTORE, WorkspaceState::Restoring) if workspace.error.is_some() => None,
            // Step 4 had not started: nothing was moved.
            (ARCHIVE, WorkspaceState::Archiving) if intent.step < 4 => {
                let mut workspace = workspace;
                self.back_to_ready(&mut workspace, &intent.intent_id);
                None
            }
            (ARCHIVE, WorkspaceState::Archiving) | (RESTORE, WorkspaceState::Restoring) => Some(intent),
            // The engine stopped between the last write of the workspace
            // and the end of the intent.
            (RESTORE, WorkspaceState::Ready) => {
                let mut workspace = workspace;
                if let Err(error) = self.end_restore(&mut workspace, &intent.intent_id) {
                    tracing::error!(%error, workspace = %id, "the end of a restore could not be written");
                }
                None
            }
            // `ARCHIVED` with an intent of an archive: only the intent was
            // open. Every other pair: the command stopped before its first
            // write of the workspace.
            (kind, state) => {
                // The choices were written with the intent.
                if kind == ARCHIVE
                    && state == WorkspaceState::Ready
                    && let Err(error) = self.store(|s| s.clear_archive(id))
                {
                    tracing::error!(%error, workspace = %id, "the archive columns could not be cleared");
                }
                self.close(&intent.intent_id);
                None
            }
        }
    }

    /// Goes on with an archive or a restore that the engine was stopped
    /// in, from the step of its intent. One that fails now stays with its
    /// error, and the owner sends the command again.
    pub(crate) async fn go_on(self, intent: IntentRow) {
        let id = intent.subject_id.clone();
        let line = self.archive_line(&id);
        let _one = line.lock().await;
        let found = self.workspace(&id).and_then(|workspace| {
            let project = self.project(&workspace.project_id)?;
            Ok((workspace, project))
        });
        let (workspace, project) = match found {
            Ok(found) => found,
            Err(error) => {
                tracing::error!(%error, workspace = %id, "an archive or a restore that did not finish could not go on");
                return;
            }
        };
        let result = match intent.kind.as_str() {
            ARCHIVE if workspace.state == WorkspaceState::Archiving as i32 => {
                self.archive_from(workspace, project, &intent.intent_id, intent.step).await
            }
            RESTORE if workspace.state == WorkspaceState::Restoring as i32 => {
                self.restore_from(workspace, project, &intent.intent_id, intent.step, true).await
            }
            // A command of the owner was faster.
            _ => return,
        };
        match result {
            Ok(_) => tracing::info!(workspace = %id, kind = %intent.kind, "went on after the start of the engine, to the end"),
            Err(error) => tracing::error!(%error, workspace = %id, kind = %intent.kind, "did not go on after the start of the engine"),
        }
    }
}

/// The files of a worktree tree (`git ls-tree -r -l -z` printed `tree`)
/// that a filter attribute applies to (`lost::FILTER_ATTRIBUTES`), and
/// whose bytes on the disk are not their blob: a restore would write other
/// bytes. A file of another size is one; one of the same size is compared
/// by the hash of its bytes as they are (`git hash-object --no-filters`).
/// Decision 37 saw a changed size only, and a filter can change letters
/// and keep the size (review finding 3).
async fn changed_by_filters(tools: &Tools, folder: &Path, env: &git::Env, tree: &[u8]) -> Result<Vec<Vec<u8>>, EngineError> {
    let files = lost::tree_files(tree);
    if files.is_empty() {
        return Ok(Vec::new());
    }
    let paths: Vec<u8> = files.iter().flat_map(|(path, ..)| path.iter().copied().chain([0])).collect();
    let mut args = vec!["check-attr", "-z", "--stdin"];
    args.extend(lost::FILTER_ATTRIBUTES);
    let printed = checkpoint::git_fed(tools, folder, env, &args, &paths).await?;
    let filtered = lost::attributed(&printed);
    let (mut changed, mut same_size) = (Vec::new(), Vec::new());
    for (path, blob, size) in files {
        if !filtered.contains(path) {
            continue;
        }
        let Ok(meta) = tokio::fs::symlink_metadata(folder.join(OsStr::from_bytes(path))).await else {
            continue;
        };
        if !meta.is_file() {
            continue;
        }
        // `--stdin-paths` reads lines: a name that one line cannot carry
        // is not hashed, and its file is kept.
        let one_line = !path.contains(&b'\n') && !path.contains(&b'\r') && path.first() != Some(&b'"');
        if meta.len() != size || !one_line {
            changed.push(path.to_vec());
        } else {
            same_size.push((path, blob));
        }
    }
    if !same_size.is_empty() {
        let lines: Vec<u8> = same_size.iter().flat_map(|(path, _)| path.iter().copied().chain(*b"\n")).collect();
        let hashed = checkpoint::git_fed(tools, folder, env, &["hash-object", "--no-filters", "--stdin-paths"], &lines).await?;
        let hashed = String::from_utf8_lossy(&hashed);
        let mut hashes = hashed.lines();
        for (path, blob) in same_size {
            if hashes.next() != Some(blob.as_str()) {
                changed.push(path.to_vec());
            }
        }
    }
    Ok(changed)
}

/// Removes a folder of the engine's own state with everything in it.
/// Nothing there is no error.
async fn remove_tree(folder: PathBuf) -> Result<(), EngineError> {
    let removed = tokio::task::spawn_blocking(move || match std::fs::remove_dir_all(&folder) {
        Err(error) if error.kind() != std::io::ErrorKind::NotFound => Err(error),
        _ => Ok(()),
    })
    .await
    .map_err(|error| EngineError::internal("remove a folder of a deleted workspace", error))?;
    removed.map_err(|error| EngineError::internal("remove a folder of a deleted workspace", error))
}
