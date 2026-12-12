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

use bastion_core::EngineError;
use bastion_core::limits::TOOL_TIMEOUT;
use bastion_protocol::ids::{is_valid_id, new_id};
use bastion_protocol::pb;
use bastion_protocol::pb::host_event::Event;
use bastion_protocol::pb::{ErrorCode, LostChoice, WorkspaceState, WorkspaceStep};
use bastion_store::{IntentRow, ProjectRow};
use bastion_term::session::State as SessionState;
use tokio::sync::Mutex as AsyncMutex;

use crate::engine::{Engine, copy_step, failed, now_ms};
use crate::helpers::{blocking, hidden};
use crate::lost::{self, Choices, LostList};
use crate::moves::{self, Conflict, MoveError};
use crate::tools::{Tools, run, run_via_file};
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
/// The file in `state/archive/<id>` (and in the folder of a move, for its
/// old copy) that says: the removal of the worktree began. From then on the
/// worktree is never looked at again: one that is half removed must never
/// become a checkpoint or a lost list.
pub(crate) const REMOVING: &str = "removing";
/// What an archive (and the old copy of a move) keeps of
/// `<git folder>/worktrees/<id>/`: the git folders of its submodules, the
/// reflog of its `HEAD`, its own refs.
pub(crate) const GIT_PARTS: [&str; 3] = ["modules", "logs", "refs"];
/// CONTRACTS-6.md 7.5 step 2: a folder at the place of the worktree that is
/// not a worktree of the project.
pub(crate) const FOLDER_THERE: &str = "the folder of this workspace is there already: move it away first";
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

fn move_error(error: MoveError) -> EngineError {
    EngineError::internal("the move of a file of an archive", error)
}

/// What is at `path`, with no link followed. `None`: nothing.
async fn look(path: &Path) -> Result<Option<std::fs::Metadata>, EngineError> {
    match tokio::fs::symlink_metadata(path).await {
        Ok(meta) => Ok(Some(meta)),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(None),
        Err(error) => Err(EngineError::internal("a look at a worktree", error)),
    }
}

/// The mark `REMOVING` in `folder` (made when missing), on the disk with
/// its name before the removal begins.
pub(crate) async fn mark_removal(folder: &Path) -> Result<(), EngineError> {
    let folder = folder.to_path_buf();
    blocking(move || {
        let marked = std::fs::create_dir_all(&folder)
            .and_then(|()| std::fs::File::create(folder.join(REMOVING))?.sync_all())
            .and_then(|()| std::fs::File::open(&folder)?.sync_all());
        marked.map_err(|error| EngineError::internal("the mark of a removal", error))
    })
    .await
}

/// Moves `GIT_PARTS` of the own git folder `own` of a worktree into `to`
/// (`Conflict::Beside`): they go with the worktree.
pub(crate) async fn keep_git_parts(own: &Path, to: &Path) -> Result<(), EngineError> {
    for part in GIT_PARTS {
        moved(own.join(part), to.join(part), Conflict::Beside).await.map_err(move_error)?;
    }
    Ok(())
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

    /// The open intents of `kind` whose subject is `subject_id`.
    pub(crate) fn open_intents_of(&self, kind: &str, subject_id: &str) -> Result<Vec<IntentRow>, EngineError> {
        Ok(self
            .store(|s| s.open_intents())?
            .into_iter()
            .filter(|intent| intent.kind == kind && intent.subject_id == subject_id)
            .collect())
    }

    /// The first of `open_intents_of`.
    pub(crate) fn open_intent_of(&self, kind: &str, subject_id: &str) -> Result<Option<IntentRow>, EngineError> {
        Ok(self.open_intents_of(kind, subject_id)?.into_iter().next())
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
        // Part 30 (CONTRACTS-30.md 4.2): no archive and no move of Chief's
        // own workspace.
        crate::chief::home::refuse_own(&project)?;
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
        // Each list goes through a file of `state/tmp`: it has no limit, and
        // it is longer than what `run` keeps.
        let tmp = self.tmp_folder()?;
        let out = || tmp.join(format!("bastion-lost-{}", new_id()));
        let (done, tree) = run_via_file(
            &tools.git,
            &["ls-tree", "-r", "-l", "-z", &tree],
            &folder,
            &env,
            TOOL_TIMEOUT,
            &out(),
        )
        .await?;
        done.ok("git ls-tree")?;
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
        let (done, status) = run_via_file(&tools.git, &status, &folder, &env, TOOL_TIMEOUT, &out()).await?;
        done.ok("git status")?;
        let eol = ["ls-files", "--cached", "--others", "--exclude-standard", "--eol", "-z"];
        let (done, eol) = run_via_file(&tools.git, &eol, &folder, &env, TOOL_TIMEOUT, &out()).await?;
        done.ok("git ls-files --eol")?;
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
        // The intent stays open: the next start puts the workspace back.
        if let Err(error) = written {
            tracing::error!(%error, "a workspace could not be put back to READY after an archive that stopped");
            return;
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
        // A copy: a write that fails must leave the row as it was.
        let mut done = workspace.clone();
        done.state = WorkspaceState::Archived as i32;
        done.step = WorkspaceStep::Unspecified as i32;
        done.error = None;
        done.archived_ms = now_ms();
        self.store(|s| s.update_workspace(&done)).map_err(stay)?;
        *workspace = done;
        // CONTRACTS-12.md section 3: the debug files of its chats go.
        self.remove_debug_files_of(&id).await;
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
        if look(folder).await?.is_some() {
            self.own_worktree(id, main, folder, &env, marked).await?;
        }
        if !marked {
            if self.own_git_folder(main, folder, &env).await?.is_some() {
                // Notes written to `.context` since step 6 go with the rest.
                moved(folder.join(".context"), kept.join("context"), Conflict::Beside)
                    .await
                    .map_err(move_error)?;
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
            mark_removal(&kept).await?;
        }
        // What git keeps for this worktree alone, in its own folder inside
        // the repository, which goes with the worktree. It can hold commits
        // that are nowhere else.
        if let Some(own) = self.own_git_folder(main, folder, &env).await? {
            keep_git_parts(&own, &kept.join("git")).await?;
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

    /// The own git folder of the worktree at `folder`, which is there. A
    /// link or a file at its place, or a `.git` that names a git folder that
    /// is not this worktree's (CONTRACTS-8.md 7.11 a), is not the engine's:
    /// nothing of it is used, moved or removed, and the owner moves it away
    /// (`FOLDER_THERE`). With the mark `REMOVING` (`marked`) a folder with no
    /// `.git` is a worktree that git removed in part: `None`, and the removal
    /// goes on.
    pub(crate) async fn own_worktree(
        &self,
        id: &str,
        main: &Path,
        folder: &Path,
        env: &git::Env,
        marked: bool,
    ) -> Result<Option<PathBuf>, EngineError> {
        let real = look(folder).await?.is_some_and(|meta| meta.is_dir());
        let own = match real {
            true => self.own_git_folder(main, folder, env).await?,
            false => None,
        };
        if own.is_none() && (!real || !marked || look(&folder.join(".git")).await?.is_some()) {
            tracing::error!(workspace = %id, folder = %folder.display(), "the folder of a worktree is not a worktree of its project: nothing of it was used or removed");
            return Err(failed(ErrorCode::FailedPrecondition, FOLDER_THERE));
        }
        Ok(own)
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
            blocking(move || {
                crate::helpers::remove_any(&left).map_err(|error| EngineError::internal("remove the folder of a worktree", error))
            })
            .await?;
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
        let listing = crate::git::worktree_list(tools, main, &env).await.map_err(&look)?;
        if listing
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

    /// Also for the old copy of a `MOVED` workspace and for a half-made copy
    /// (CONTRACTS-8.md 7.12, 7.9): their checks come first, with nothing
    /// removed yet, then the intent, then the delete. The line of the
    /// workspace is held to the end, so no command of a move comes between
    /// two of its steps.
    async fn delete_now(&self, ask: pb::DeleteWorkspace) -> Result<(), EngineError> {
        let line = self.archive_line(&ask.workspace_id);
        let _one = line.lock().await;
        let workspace = self.workspace(&ask.workspace_id)?;
        // Part 30 (CONTRACTS-30.md 4.2): never for Chief's own project.
        crate::chief::home::refuse_own(&self.project(&workspace.project_id)?)?;
        let kind = DeleteKind::of(&workspace)?;
        if ask.name != workspace.name {
            return Err(EngineError::invalid("the name does not match"));
        }
        let id = &workspace.workspace_id;
        // A delete that failed left its intent: it goes on under it. An
        // intent that does not hold any more was left by an earlier copy of
        // the workspace: it ends, and this delete is checked as a new one.
        let open = match self.open_intent_of(DELETE, id)? {
            Some(intent) if self.delete_intent_holds(&intent, kind)? => Some(intent.intent_id),
            Some(stale) => {
                self.close(&stale.intent_id);
                None
            }
            None => None,
        };
        match kind {
            DeleteKind::Archived => {}
            DeleteKind::OldCopy => {
                let n = self.old_copy_check(&workspace, ask.even_if_changed, open.is_some()).await?;
                if n > 0 {
                    // Nothing of it was removed yet: a start must not go on
                    // with a delete that the owner did not confirm again.
                    if let Some(intent) = &open {
                        self.close(intent);
                    }
                    return Err(failed(ErrorCode::FailedPrecondition, format!("{OLD_COPY_CHANGED}{n} files")));
                }
            }
            DeleteKind::HalfMade => self.check_half_made(&workspace, open.is_some()).await?,
        }
        let intent = match open {
            Some(intent) => intent,
            None => self.store(|s| {
                let intent = s.open_intent(DELETE, id, now_ms())?;
                if kind.step() != 0 {
                    s.set_intent_step(&intent, kind.step())?;
                }
                Ok(intent)
            })?,
        };
        self.delete_of(kind, &workspace, &intent).await.map_err(hidden(DELETE_STOPPED))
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
            // Part 17 (CONTRACTS-17.md 6.1): its progress goes with it.
            snapshot.workspace_progress.retain(|old| old.workspace_id != *id);
            Some(Event::WorkspaceRemoved(pb::Removed { id: id.clone() }))
        });
        if let Ok(mut lines) = self.inner.archive_lines.lock() {
            lines.remove(id);
        }
        Ok(())
    }

    // ----------------------------- the delete of a copy that moved (part 8)

    /// The delete of `kind`, under its open intent, from wherever an
    /// earlier run of it stopped.
    async fn delete_of(&self, kind: DeleteKind, workspace: &pb::Workspace, intent: &str) -> Result<(), EngineError> {
        match kind {
            DeleteKind::Archived => self.delete_from(workspace, intent).await,
            DeleteKind::OldCopy => self.delete_old_copy(workspace, intent).await,
            DeleteKind::HalfMade => self.delete_half_made(workspace, intent).await,
        }
    }

    /// The intent `delete` that a start of the engine finds, of the kind of
    /// the workspace as it is: the delete goes on, without its checks
    /// again, in the line of the workspace.
    async fn delete_at_start(&self, kind: DeleteKind, workspace: &pb::Workspace, intent: &str) {
        let line = self.archive_line(&workspace.workspace_id);
        let _one = line.lock().await;
        if let Err(error) = self.delete_of(kind, workspace, intent).await {
            tracing::error!(%error, workspace = %workspace.workspace_id, "a delete that did not finish could not go on. The owner sends it again");
        }
    }

    /// "Remove the old copy" before anything is removed (CONTRACTS-8.md
    /// 7.12): the finished move of the old copy is known, and the folder of
    /// its worktree is the engine's (7.11 a). The answer is the number of
    /// files that changed since the move, 0 when the owner confirmed a
    /// second time (`even_if_changed`). `began`: an intent of this delete is
    /// open. Then a worktree that is not whole any more is one that the
    /// delete began to remove, after the owner's yes: it is not compared
    /// again (0). A whole one is, on every run that the owner sends.
    async fn old_copy_check(&self, workspace: &pb::Workspace, even_if_changed: bool, began: bool) -> Result<usize, EngineError> {
        let project = self.project(&workspace.project_id)?;
        let record = self.finished_move(&workspace.workspace_id)?;
        let place = self
            .copy_worktree(&workspace.workspace_id, &project)
            .await
            .map_err(hidden(LOOK_FAILED))?;
        let whole = place == CopyWorktree::Own;
        if even_if_changed || (began && !whole) {
            return Ok(0);
        }
        self.old_copy_changes(workspace, &project, &record, whole)
            .await
            .map_err(hidden(LOOK_FAILED))
    }

    /// "Remove the half-made copy" before anything is removed
    /// (CONTRACTS-8.md 7.9): the folder of its worktree, when there is one,
    /// is the engine's (7.11 a). And on a send back (the row was `MOVED`
    /// here: step 5 keeps its `moved_ms`), step 6 kept the old copy: until
    /// it ended, the worktree, the chats and their journals here are the old
    /// copy's, which the owner did not name. `began`: an intent of this
    /// delete is open, and that look was made before it.
    async fn check_half_made(&self, workspace: &pb::Workspace, began: bool) -> Result<(), EngineError> {
        let id = &workspace.workspace_id;
        let project = self.project(&workspace.project_id)?;
        self.copy_worktree(id, &project).await.map_err(hidden(LOOK_FAILED))?;
        let kept = self.move_in_step(id)?.is_some_and(|step| step > OLD_COPY_STEP);
        if !began && workspace.moved_ms != 0 && !kept {
            return Err(failed(ErrorCode::FailedPrecondition, OLD_COPY_NOT_KEPT));
        }
        Ok(())
    }

    /// The finished move of the side `out` that made a `MOVED` row: the
    /// newest one (7.12).
    fn finished_move(&self, workspace_id: &str) -> Result<bastion_store::MoveRow, EngineError> {
        self.store(|s| s.finished_move_of(workspace_id, bastion_store::MoveSide::Out))?
            .ok_or_else(|| failed(ErrorCode::FailedPrecondition, NO_FINISHED_MOVE))
    }

    /// True when an open intent `delete` is the one of the copy that is here
    /// now (CONTRACTS-8.md 7.12, after the check of E809d, b): its step is
    /// the one of `kind`, and no move of the workspace into this host
    /// finished after it opened. Every way out of `MOVED`, or of a half-made
    /// copy, goes through such a move; `ARCHIVED` cannot be left while the
    /// intent is open (the restore refuses).
    fn delete_intent_holds(&self, intent: &IntentRow, kind: DeleteKind) -> Result<bool, EngineError> {
        let came_back = self
            .store(|s| s.finished_move_of(&intent.subject_id, bastion_store::MoveSide::In))?
            .and_then(|row| row.done_ms)
            .is_some_and(|done| done >= intent.created_ms);
        Ok(intent.step == kind.step() && !came_back)
    }

    /// The step of the open intent `move_in` of a workspace (7.8), if any:
    /// `move_in_finish` began.
    pub(crate) fn move_in_step(&self, workspace_id: &str) -> Result<Option<u32>, EngineError> {
        Ok(self.open_intent_of(crate::engine::MOVE_IN, workspace_id)?.map(|intent| intent.step))
    }

    /// `state/moves/<move_id>`, only for an ID that is a UUID.
    fn move_folder_of(&self, move_id: &str) -> Result<PathBuf, EngineError> {
        if !is_valid_id(move_id) {
            return Err(EngineError::internal("the folder of a move", "its ID is not a UUID"));
        }
        Ok(self.paths().move_folder(move_id))
    }

    /// What is at `<root>/w/<id>`, the place of the worktree of a copy that
    /// a delete removes. `FAILED_PRECONDITION` `FOLDER_THERE`, as an archive
    /// and step 6 of a move answer (CONTRACTS-8.md 7.11 a): a link or a file
    /// at the place, or a `.git` whose git folder is not this worktree's.
    /// Nothing is removed here.
    async fn copy_worktree(&self, id: &str, project: &ProjectRow) -> Result<CopyWorktree, EngineError> {
        let folder = self.worktree_folder(id)?;
        let main = Path::new(&project.main_path);
        let env = self.project_env(project)?;
        // `Some(true)`: a folder; `Some(false)`: a link or a file.
        let there = match tokio::fs::symlink_metadata(&folder).await {
            Ok(meta) => Some(meta.is_dir()),
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => None,
            Err(error) => return Err(EngineError::internal("a look at a worktree", error)),
        };
        if let Some(is_dir) = there {
            if self.own_git_folder(main, &folder, &env).await?.is_some() {
                return Ok(CopyWorktree::Own);
            }
            if !is_dir || tokio::fs::symlink_metadata(folder.join(".git")).await.is_ok() {
                tracing::error!(workspace = %id, folder = %folder.display(), "the folder of a copy to delete is not a worktree of its project: nothing of it was removed");
                return Err(failed(ErrorCode::FailedPrecondition, FOLDER_THERE));
            }
        }
        // No `.git` there: only a worktree that git lists at this place is
        // the engine's. With no main folder git lists nothing.
        if !tokio::fs::metadata(main).await.is_ok_and(|meta| meta.is_dir()) {
            return Ok(CopyWorktree::Unlisted);
        }
        let listed = crate::git::worktree_list(self.tools()?, main, &env).await?;
        // Git writes the real path of a worktree.
        let real = match tokio::fs::canonicalize(self.paths().workspaces()).await {
            Ok(workspaces) => Some(workspaces.join(id)),
            Err(error) => {
                tracing::warn!(%error, "the real path of the folder of the workspaces could not be read: a worktree listed under it is not seen");
                None
            }
        };
        let known = listed
            .lines()
            .filter_map(|line| line.strip_prefix("worktree "))
            .any(|path| Path::new(path) == folder || real.as_deref() == Some(Path::new(path)));
        Ok(if known { CopyWorktree::Listed } else { CopyWorktree::Unlisted })
    }

    /// The worktree of a copy goes, in the line of the project, as an
    /// archive removes one (`drop_worktree`: `git worktree remove --force`,
    /// what is left of `<root>/w/<id>`, `git worktree prune`), but only a
    /// worktree that git lists for this workspace: a folder there that git
    /// does not list stays (a folder of the owner that step 9 of a move
    /// refused). The terminals of the workspace end first.
    async fn remove_copy_worktree(&self, workspace: &pb::Workspace, project: &ProjectRow) -> Result<(), EngineError> {
        let id = &workspace.workspace_id;
        for terminal in self.registry().terminals_of(id) {
            self.registry().close(&terminal).await;
        }
        let folder = self.worktree_folder(id)?;
        let line = self.line(&project.project_id);
        let _turn = line.lock().await;
        match self.copy_worktree(id, project).await? {
            CopyWorktree::Own | CopyWorktree::Listed => {
                let env = self.project_env(project)?;
                self.drop_worktree(id, Path::new(&project.main_path), &folder, &env).await
            }
            CopyWorktree::Unlisted => {
                if tokio::fs::symlink_metadata(&folder).await.is_ok() {
                    tracing::warn!(workspace = %id, folder = %folder.display(), "a folder at the place of the worktree of a deleted copy is no worktree that git lists: it stays");
                }
                Ok(())
            }
        }
    }

    /// The number of files of the old copy that differ from what moved
    /// (7.12), each path once: where the worktree tree now, made in the mode
    /// of an archive (`checkpoint::worktree_tree_all`: the flags cleared, as
    /// the `BEFORE_MOVE` checkpoint was made), differs from the tree of
    /// checkpoint `checkpoint_n` of the manifest of the move; and each lost
    /// entry now that is not in `lost.json` with the same bytes and
    /// modification time, or that is gone; and each change of `.context/`
    /// since `moved_ms` (`context_changes`). A worktree that is not `whole`
    /// holds nothing now. A checkpoint or a `lost.json` that cannot be read
    /// (a log line says why) held nothing then: every file counts, and only
    /// the second confirmation removes them.
    async fn old_copy_changes(
        &self,
        workspace: &pb::Workspace,
        project: &ProjectRow,
        record: &bastion_store::MoveRow,
        whole: bool,
    ) -> Result<usize, EngineError> {
        let id = &workspace.workspace_id;
        let (tools, env) = (self.tools()?, self.project_env(project)?);
        let main = Path::new(&project.main_path);
        let folder = self.worktree_folder(id)?;
        let empty = checkpoint::git_fed(tools, main, &env, &["hash-object", "-t", "tree", "--stdin"], b"").await?;
        let empty = String::from_utf8_lossy(&empty).trim().to_string();
        let then = self.moved_tree(id, main, &env, record).await?.unwrap_or_else(|| empty.clone());
        let (now, lost_now) = if whole {
            // Under the line of the workspace, as every worktree tree.
            let (tree, _) = {
                let line = self.checkpoint_line(id);
                let _one_at_a_time = line.lock().await;
                checkpoint::worktree_tree_all(tools, &folder, &env).await?
            };
            (tree, self.lost_of(workspace, project).await?.entries)
        } else {
            (empty, Vec::new())
        };
        let printed = checkpoint::git_fed(tools, main, &env, &["diff-tree", "-r", "-z", "--name-only", &then, &now], b"").await?;
        let mut changed: BTreeSet<Vec<u8>> = printed
            .split(|byte| *byte == 0)
            .filter(|path| !path.is_empty())
            .map(<[u8]>::to_vec)
            .collect();
        let path = self.move_folder_of(&record.move_id)?.join(crate::move_package::LOST_JSON);
        let read = match tokio::fs::read(&path).await {
            Ok(bytes) => serde_json::from_slice::<Vec<crate::move_package::LostRecord>>(&bytes).map_err(|error| error.to_string()),
            Err(error) => Err(error.to_string()),
        };
        let records = read.unwrap_or_else(|error| {
            tracing::warn!(%error, workspace = %id, "lost.json of the move of an old copy could not be read: every lost entry counts as changed");
            Vec::new()
        });
        let moved: BTreeMap<&str, (u64, u64)> = records
            .iter()
            .map(|record| (record.path.as_str(), (record.bytes, record.modified_ms)))
            .collect();
        let mut seen = BTreeSet::new();
        for entry in &lost_now {
            seen.insert(entry.path.as_str());
            let modified_ms = modified_ms(&folder.join(entry.relative())).await;
            if moved.get(entry.path.as_str()) != Some(&(entry.bytes, modified_ms)) {
                changed.insert(entry.raw.clone());
            }
        }
        for record in &records {
            if !seen.contains(record.path.as_str()) {
                changed.insert(record.path.as_bytes().to_vec());
            }
        }
        // `.context/` is in neither the tree nor `lost.json`: what changed
        // there after the move counts too (7.12, after the check of E809d, a).
        if whole {
            let (context, since) = (folder.join(".context"), workspace.moved_ms);
            let newer = tokio::task::spawn_blocking(move || {
                let mut found = Vec::new();
                context_changes(&context, b".context", since, &mut found).map(|_| found)
            })
            .await
            .map_err(|error| EngineError::internal("a look at .context/ of an old copy", error))?
            .map_err(|error| EngineError::internal("a look at .context/ of an old copy", error))?;
            changed.extend(newer);
        }
        Ok(changed.len())
    }

    /// `<commit>^{tree}` of checkpoint `checkpoint_n` of the manifest of a
    /// finished move, its commit from its row (CONTRACTS-5.md section 16
    /// rule 5). `None`, with a log line: the manifest, the row or the commit
    /// is not there.
    async fn moved_tree(
        &self,
        id: &str,
        main: &Path,
        env: &git::Env,
        record: &bastion_store::MoveRow,
    ) -> Result<Option<String>, EngineError> {
        let manifest = match crate::move_package::manifest_of(record) {
            Ok(manifest) => manifest,
            Err(error) => {
                tracing::warn!(%error, workspace = %id, move_id = %record.move_id, "the manifest of the move of an old copy cannot be read: every file counts as changed");
                return Ok(None);
            }
        };
        let n = manifest.checkpoint_n;
        let Some(commit) = self.checkpoint_commit(id, n)? else {
            tracing::warn!(workspace = %id, n, "the checkpoint of the move of an old copy has no row: every file counts as changed");
            return Ok(None);
        };
        match checkpoint::verify(self.tools()?, main, env, n, &commit).await {
            Ok(()) => Ok(Some(format!("{commit}^{{tree}}"))),
            Err(error) if error.code == ErrorCode::FailedPrecondition => {
                tracing::warn!(%error, workspace = %id, n, "the checkpoint of the move of an old copy is gone: every file counts as changed");
                Ok(None)
            }
            Err(error) => Err(error),
        }
    }

    /// "Remove the old copy" (CONTRACTS-8.md 7.12), after its check: `git
    /// worktree remove --force` of its folder first, then
    /// `state/moves/<move_id>/` of its finished move (`lost.json`), then
    /// the order of CONTRACTS-6.md 7.6 (`delete_from`). The branch stays,
    /// and nothing on another host is touched.
    async fn delete_old_copy(&self, workspace: &pb::Workspace, intent: &str) -> Result<(), EngineError> {
        let project = self.project(&workspace.project_id)?;
        let record = self.finished_move(&workspace.workspace_id)?;
        self.remove_copy_worktree(workspace, &project).await?;
        self.crash_point("delete:worktree").await;
        remove_tree(self.move_folder_of(&record.move_id)?).await?;
        self.crash_point("delete:move").await;
        self.delete_from(workspace, intent).await
    }

    /// "Remove the half-made copy" (CONTRACTS-8.md 7.9), after its check:
    /// its worktree (only one that git lists for it), the session files and
    /// the journals that step 12 wrote, the package of its move (what step
    /// 6 and step 11 kept for the owner stays: `old-copy/`, `kept-shared/`),
    /// the `move` row `cancelled` and the intent `move_in` closed; then, in
    /// one transaction, the rows of the workspace, its chats, prompts, turns
    /// and checkpoints, and the intent. Its checkpoint refs and its branch
    /// stay: they hold the checkpoint of an old copy (7.11). Removing what
    /// is gone already is no error.
    async fn delete_half_made(&self, workspace: &pb::Workspace, intent: &str) -> Result<(), EngineError> {
        let id = &workspace.workspace_id;
        let project = self.project(&workspace.project_id)?;
        let folder = self.move_folder_of(&workspace.move_id)?;
        self.remove_copy_worktree(workspace, &project).await?;
        self.crash_point("delete:worktree").await;
        let chats = self.store(|s| s.chats_of(id))?;
        // No command finds the chats any more, and no journal is open.
        self.forget_chats_of(id);
        self.remove_session_files(workspace, &chats).await?;
        for chat in &chats {
            if !is_valid_id(&chat.chat_id) {
                return Err(EngineError::internal("the journal of a chat", "its ID is not a UUID"));
            }
            remove_tree(self.paths().chat(&chat.chat_id)).await?;
        }
        tokio::task::spawn_blocking(move || clear_half_made(&folder))
            .await
            .map_err(|error| EngineError::internal("the folder of a cancelled move", error))?
            .map_err(|error| EngineError::internal("the folder of a cancelled move", error))?;
        let move_id = &workspace.move_id;
        self.store(|s| {
            let ours = s
                .move_row(move_id)?
                .is_some_and(|row| row.side == bastion_store::MoveSide::In && row.workspace_id == *id);
            if ours {
                s.end_move(move_id, bastion_store::MoveRowState::Cancelled, now_ms())?;
            }
            for open in s.open_intents()? {
                if open.kind == crate::engine::MOVE_IN && open.subject_id == *id {
                    s.close_intent(&open.intent_id, now_ms())?;
                }
            }
            Ok(())
        })?;
        self.crash_point("delete:cancelled").await;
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
        for chat in chats {
            self.registry()
                .publish(|_| Some(Event::ChatRemoved(pb::Removed { id: chat.chat_id })));
        }
        self.registry().publish(|snapshot| {
            snapshot.workspaces.retain(|old| old.workspace_id != *id);
            // Part 17 (CONTRACTS-17.md 6.1): its progress goes with it.
            snapshot.workspace_progress.retain(|old| old.workspace_id != *id);
            Some(Event::WorkspaceRemoved(pb::Removed { id: id.clone() }))
        });
        if let Ok(mut lines) = self.inner.archive_lines.lock() {
            lines.remove(id);
        }
        Ok(())
    }

    /// The session files that step 12 of the finish wrote (CONTRACTS-8.md
    /// 8.3, 8.4), once that step ended (the intent `move_in` is past it), or
    /// began on a host that had no old copy (`moved_ms` 0: those paths can
    /// be no one else's):
    /// for a Claude chat its transcript `<session>.jsonl` and its side
    /// folder `<session>/` in the projects folder of this worktree, for a
    /// Codex chat its session file. Only the chats of the manifest (on a
    /// send back the old copy's other chats keep their files), and only a
    /// session ID that passes its rule and that no chat of another
    /// workspace has. `memory/` stays: step 12 put its files beside this
    /// host's own. On a send back whose step 12 did not end, nothing goes
    /// (those paths can still be the old copy's), and a log line says so.
    async fn remove_session_files(&self, workspace: &pb::Workspace, chats: &[bastion_store::ChatRow]) -> Result<(), EngineError> {
        let id = &workspace.workspace_id;
        match self.move_in_step(id)? {
            Some(step) if step > CHATS_STEP => {}
            // No old copy was here: those paths can only be step 12's.
            Some(CHATS_STEP) if workspace.moved_ms == 0 => {}
            Some(CHATS_STEP) => {
                tracing::warn!(workspace = %id, "the chats of a half-made copy stopped in the middle: their session files stay");
                return Ok(());
            }
            _ => return Ok(()),
        }
        let row = self.store(|s| s.move_row(&workspace.move_id))?;
        let manifest = match row.map(|row| crate::move_package::manifest_of(&row)) {
            Some(Ok(manifest)) => manifest,
            Some(Err(error)) => {
                tracing::warn!(%error, workspace = %id, "the manifest of a half-made copy cannot be read: the session files of its chats stay");
                return Ok(());
            }
            None => {
                tracing::warn!(workspace = %id, "a half-made copy has no move row: the session files of its chats stay");
                return Ok(());
            }
        };
        let moved: BTreeSet<&str> = manifest.chat_ids.iter().map(String::as_str).collect();
        // On a disk that does not tell case apart, `ABC.jsonl` is `abc.jsonl`.
        let others: BTreeSet<String> = self
            .store(|s| s.chats())?
            .into_iter()
            .filter(|chat| chat.workspace_id != *id && !chat.native_session_id.is_empty())
            .map(|chat| chat.native_session_id.to_ascii_lowercase())
            .collect();
        let sessions: Vec<(String, String, String)> = chats
            .iter()
            .filter(|chat| moved.contains(chat.chat_id.as_str()))
            .filter(|chat| crate::move_chats_out::session_id_ok(&chat.agent, &chat.native_session_id))
            .filter(|chat| {
                let shared = others.contains(&chat.native_session_id.to_ascii_lowercase());
                if shared {
                    tracing::warn!(chat = %chat.chat_id, "a chat of another workspace has the session of a chat of a half-made copy: its files stay");
                }
                !shared
            })
            .map(|chat| (chat.agent.clone(), chat.account.clone(), chat.native_session_id.clone()))
            .collect();
        if sessions.is_empty() {
            return Ok(());
        }
        let (home, workspaces, id) = (self.inner.options.home.clone(), self.paths().workspaces(), id.clone());
        let removed = tokio::task::spawn_blocking(move || -> std::io::Result<()> {
            use crate::chats::accounts::{account_folder, codex_folder, config_folder, encoded_folder, find_codex_session};
            for (agent, account, session) in sessions {
                if agent == "claude" {
                    let folder = match account.as_str() {
                        "a" => Some(config_folder(&home, "a")),
                        account => account_folder(&home, "claude", account),
                    };
                    // Step 12 encoded the real path of the worktree.
                    let Some(folder) = folder else { continue };
                    let real = match std::fs::canonicalize(&workspaces) {
                        Ok(real) => real,
                        Err(error) => {
                            tracing::warn!(%error, "the real path of the folder of the workspaces could not be read: the Claude session files of a half-made copy stay");
                            continue;
                        }
                    };
                    let projects = folder.join("projects").join(encoded_folder(&real.join(&id)));
                    remove_path(&projects.join(format!("{session}.jsonl")))?;
                    remove_path(&projects.join(&session))?;
                } else if agent == "codex"
                    && let Some(folder) = codex_folder(&home, &account)
                    && let Some(relative) = find_codex_session(&folder, &session)?
                {
                    remove_path(&folder.join(relative))?;
                }
            }
            Ok(())
        })
        .await
        .map_err(|error| EngineError::internal("the session files of a half-made copy", error))?;
        removed.map_err(|error| EngineError::internal("the session files of a half-made copy", error))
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
            // A delete goes on: of an archived workspace, of an old copy, or
            // of a half-made copy (CONTRACTS-8.md 7.10). The chats are not
            // read yet: their journals go first. An intent that does not hold
            // for the workspace now was left by an earlier copy of it: it
            // ends below, and removes nothing the owner did not name (7.12,
            // after the check of E809d, b).
            (DELETE, _)
                if DeleteKind::of(&workspace)
                    .and_then(|kind| self.delete_intent_holds(&intent, kind))
                    .unwrap_or_else(|error| {
                        tracing::error!(%error, workspace = %id, "an intent delete could not be matched to its workspace: it ends, and nothing is removed");
                        false
                    }) =>
            {
                if let Ok(kind) = DeleteKind::of(&workspace) {
                    self.delete_at_start(kind, &workspace, &intent.intent_id).await;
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

// ------------------------- the delete of a copy that moved (part 8), below

/// The text of CONTRACTS-8.md 7.12, followed by the count and ` files`.
const OLD_COPY_CHANGED: &str = "the old copy changed after the move: ";
/// A `MOVED` row with no finished move here (a store from a backup): what
/// the old copy holds cannot be compared with what moved.
const NO_FINISHED_MOVE: &str = "the move of this old copy is not known on this host, so its changes cannot be checked: nothing was removed";
/// A half-made copy of a send back whose step 6 did not end (7.11).
const OLD_COPY_NOT_KEPT: &str = "the old copy on this host is not kept yet: try the move again first";
/// The steps of `move_in_finish` (CONTRACTS-8.md 7.8) that keep the old
/// copy of a send back, and that place the chats.
const OLD_COPY_STEP: u32 = 6;
const CHATS_STEP: u32 = 12;

/// What a delete removes.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum DeleteKind {
    /// An `ARCHIVED` workspace (CONTRACTS-6.md 7.6).
    Archived,
    /// The old copy of a `MOVED` workspace (CONTRACTS-8.md 7.12).
    OldCopy,
    /// A target in `MOVING`, step `MOVE_IN`, with `error` set: a row of
    /// step 5 of a finish that stopped (CONTRACTS-8.md 7.9).
    HalfMade,
}

impl DeleteKind {
    /// The kind of a workspace in its state now, or the refusal.
    fn of(workspace: &pb::Workspace) -> Result<DeleteKind, EngineError> {
        match WorkspaceState::try_from(workspace.state) {
            Ok(WorkspaceState::Archived) => Ok(DeleteKind::Archived),
            Ok(WorkspaceState::Moved) => Ok(DeleteKind::OldCopy),
            Ok(WorkspaceState::Moving) if workspace.step == WorkspaceStep::MoveIn as i32 && workspace.error.is_some() => {
                Ok(DeleteKind::HalfMade)
            }
            Ok(WorkspaceState::Moving) => Err(failed(ErrorCode::FailedPrecondition, "this workspace is moving")),
            _ => Err(failed(ErrorCode::FailedPrecondition, "only an archived workspace can be deleted")),
        }
    }

    /// The step that the intent `delete` of this kind holds: 0, as an
    /// archive always wrote it, but for a half-made copy. A delete goes on
    /// only under an intent of the kind of the workspace now, so an intent
    /// of an old copy that a send back made `MOVING` since never removes the
    /// half-made copy that the owner did not name.
    fn step(self) -> u32 {
        match self {
            DeleteKind::Archived | DeleteKind::OldCopy => 0,
            DeleteKind::HalfMade => 1,
        }
    }
}

/// What is at the place of the worktree of a copy that a delete removes
/// (`Engine::copy_worktree`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum CopyWorktree {
    /// A worktree of the project whose `.git` points back to it (7.11 a):
    /// the old copy whole.
    Own,
    /// No `.git` there, and git lists a worktree at the place: one that a
    /// removal stopped in, its folder in part or all gone.
    Listed,
    /// Git lists no worktree at the place: nothing of it is the engine's.
    Unlisted,
}

/// The modification time of what is at `path` (no link followed), in
/// milliseconds since 1970, as `lost.json` holds it: 0 when it cannot be
/// read.
async fn modified_ms(path: &Path) -> u64 {
    match tokio::fs::symlink_metadata(path).await.and_then(|meta| meta.modified()) {
        Ok(time) => time
            .duration_since(std::time::UNIX_EPOCH)
            .map_or(0, |since| u64::try_from(since.as_millis()).unwrap_or(u64::MAX)),
        Err(error) => {
            tracing::info!(%error, path = %path.display(), "the time of a lost entry could not be read: 0, as lost.json has it then");
            0
        }
    }
}

/// Removes what is at `path`: a file, a link (never what it leads to) or
/// a folder with everything in it. Nothing there is no error. Blocking.
fn remove_path(path: &Path) -> std::io::Result<()> {
    match std::fs::symlink_metadata(path) {
        Ok(meta) if meta.is_dir() => std::fs::remove_dir_all(path),
        Ok(_) => std::fs::remove_file(path),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(()),
        Err(error) => Err(error),
    }
}

/// `state/moves/<move_id>/` of a half-made copy without the package and
/// what was unpacked of it. What the move kept for the owner stays:
/// `old-copy/` (step 6) and `kept-shared/` (step 11). The folder itself
/// goes when it kept nothing. Blocking.
fn clear_half_made(folder: &Path) -> std::io::Result<()> {
    use crate::move_build::{KEPT_SHARED, OLD_COPY};
    let entries = match std::fs::read_dir(folder) {
        Ok(entries) => entries,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(()),
        Err(error) => return Err(error),
    };
    let mut kept = false;
    for entry in entries {
        let entry = entry?;
        if entry.file_name() == OLD_COPY || entry.file_name() == KEPT_SHARED {
            kept = true;
        } else {
            remove_path(&entry.path())?;
        }
    }
    if !kept {
        std::fs::remove_dir(folder)?;
    }
    Ok(())
}

/// The changes under the folder `dir` (shown as `shown`) of an old copy
/// since `since_ms` (`moved_ms`), into `found`: each entry that is not a
/// folder whose modification time is `since_ms` or later, or cannot be read;
/// and a folder of such a time in which no entry counted (an entry removed,
/// or moved in with its old time). No link is followed. True when something
/// under `dir` counted. Nothing at `dir` is no change. Blocking.
fn context_changes(dir: &Path, shown: &[u8], since_ms: u64, found: &mut Vec<Vec<u8>>) -> std::io::Result<bool> {
    let newer = |meta: &std::fs::Metadata| {
        meta.modified().map_or(true, |time| {
            time.duration_since(std::time::UNIX_EPOCH)
                .map_or(true, |since| u64::try_from(since.as_millis()).unwrap_or(u64::MAX) >= since_ms)
        })
    };
    let top = match std::fs::symlink_metadata(dir) {
        Ok(meta) => meta,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(false),
        Err(error) => return Err(error),
    };
    // A link at the place of `.context` is not followed: only its own time.
    if !top.is_dir() {
        let counted = newer(&top);
        if counted {
            found.push(shown.to_vec());
        }
        return Ok(counted);
    }
    let mut counted = false;
    for entry in std::fs::read_dir(dir)? {
        let entry = entry?;
        let meta = entry.metadata()?;
        let path = [shown, b"/", entry.file_name().as_bytes()].concat();
        if meta.is_dir() {
            counted |= context_changes(&entry.path(), &path, since_ms, found)?;
        } else if newer(&meta) {
            found.push(path);
            counted = true;
        }
    }
    if !counted && newer(&top) {
        found.push([shown, b"/"].concat());
        counted = true;
    }
    Ok(counted)
}

/// The worlds of the acceptance tests, for the tests of card E809d below.
#[cfg(test)]
#[allow(clippy::duplicate_mod)]
#[path = "../tests/common/mod.rs"]
mod common;

/// Card E809d: what the acceptance tests of `tests/e809d_delete_moved.rs`
/// do not reach.
#[cfg(test)]
mod e809d_tests {
    use std::path::{Path, PathBuf};

    use bastion_protocol::ids::new_id;
    use bastion_protocol::pb;
    use bastion_protocol::pb::command::Body;
    use bastion_protocol::pb::{ErrorCode, WorkspaceState, WorkspaceStep};
    use bastion_store::{ChatRow, MoveRow, MoveRowState, MoveSide};
    use bastion_term::registry::Upper;
    use prost::Message;

    use super::common::engine_world::{EngineWorld, PATIENCE};
    use super::common::move_world::{Two, assert_error, intents, move_folder, move_rows, move_workspace, ok, refused};
    use super::common::{git, write};
    use super::{DELETE, FOLDER_THERE, NO_FINISHED_MOVE, OLD_COPY_CHANGED, OLD_COPY_NOT_KEPT};
    use crate::chats::accounts::encoded_folder;
    use crate::engine::MOVE_IN;

    /// Session IDs that the rules of Claude and Codex take.
    const S1: &str = "0b7c4a4e-7f3e-4c41-9d6b-2f0e7c1a9b11";
    const S2: &str = "0b7c4a4e-7f3e-4c41-9d6b-2f0e7c1a9b12";
    const S3: &str = "0b7c4a4e-7f3e-4c41-9d6b-2f0e7c1a9b13";
    const S4: &str = "0b7c4a4e-7f3e-4c41-9d6b-2f0e7c1a9b14";

    /// `delete_workspace` as the app sends it.
    async fn delete(w: &EngineWorld, id: &str, name: &str, even_if_changed: bool) -> Result<(), pb::Error> {
        let body = Body::DeleteWorkspace(pb::DeleteWorkspace {
            workspace_id: id.to_string(),
            name: name.to_string(),
            even_if_changed,
        });
        w.run(body).await.map(|_| ())
    }

    fn row(w: &EngineWorld, id: &str) -> Option<pb::Workspace> {
        w.store.lock().expect("lock").workspace(id).expect("read")
    }

    /// The open intents `delete` of a workspace: their steps.
    fn deletes(w: &EngineWorld, id: &str) -> Vec<u32> {
        intents(w)
            .into_iter()
            .filter(|(kind, subject, _)| kind == DELETE && subject == id)
            .map(|(_, _, step)| step)
            .collect()
    }

    /// A workspace of the project `alpha` of `w` with work in it: a changed
    /// tracked file, an untracked file, an ignored file (a lost entry) and a
    /// note in `.context/`.
    async fn work(w: &EngineWorld) -> pb::Workspace {
        let project = w.project("alpha", "").await;
        let workspace = w.workspace(&project.project_id).await;
        let folder = w.folder(&workspace.workspace_id);
        write(&folder.join("README.md"), "# test\n\nchanged on the source\n");
        write(&folder.join("notes.txt"), "untracked on the source\n");
        write(&folder.join("top.log"), "an ignored log of the source\n");
        write(&folder.join(".context/plan.md"), "the plan\n");
        workspace
    }

    /// A workspace with work, moved from the source to the target of `two`:
    /// the workspace (`MOVED` on the source now) and the ID of its move.
    async fn old_copy(two: &Two) -> (pb::Workspace, String) {
        let workspace = work(&two.source).await;
        for folder in [".claude", ".codex"] {
            std::fs::create_dir_all(two.target.top.join("home").join(folder)).expect("an account folder");
        }
        let (_, here) = ok("the move", move_workspace(&two.source, &two.target, &workspace.workspace_id).await);
        assert_eq!(here.state, WorkspaceState::Moved as i32);
        let record = move_rows(&two.source)
            .into_iter()
            .find(|row| row.workspace_id == workspace.workspace_id && row.side == MoveSide::Out)
            .expect("the move of the source");
        (workspace, record.move_id)
    }

    /// A workspace of `w` put as a target leaves a finish that stopped after
    /// step 5: `MOVING`, step `MOVE_IN`, an error, `moved_ms` (not 0: it was
    /// `MOVED` here, a send back), an open move of the side `in` whose
    /// manifest names `chat_ids`, and the intent `move_in` at `step`. Its
    /// worktree is the one of its creation. The ID of the move.
    fn half_made(w: &EngineWorld, workspace: &pb::Workspace, moved_ms: u64, step: u32, chat_ids: &[&str]) -> String {
        let (id, move_id) = (workspace.workspace_id.clone(), new_id());
        let mut moving = w.stored_workspace(&id);
        moving.state = WorkspaceState::Moving as i32;
        moving.step = WorkspaceStep::MoveIn as i32;
        moving.error = Some(pb::Error {
            code: ErrorCode::FailedPrecondition as i32,
            message: "a step of the finish failed".to_string(),
        });
        moving.moved_ms = moved_ms;
        moving.move_id = move_id.clone();
        let manifest = pb::MoveManifest {
            move_id: move_id.clone(),
            workspace_id: id.clone(),
            chat_ids: chat_ids.iter().map(|chat| chat.to_string()).collect(),
            ..Default::default()
        };
        let store = w.store.lock().expect("lock");
        store.update_workspace(&moving).expect("the row");
        store
            .insert_move(&MoveRow {
                move_id: move_id.clone(),
                workspace_id: id.clone(),
                side: MoveSide::In,
                manifest: manifest.encode_to_vec(),
                include_shared: Vec::new(),
                target_host_id: String::new(),
                organization_id: String::new(),
                project_id: String::new(),
                state: MoveRowState::Open,
                created_ms: 1_000,
                done_ms: None,
            })
            .expect("the move");
        let intent = store.open_intent(MOVE_IN, &id, 2_000).expect("the intent");
        store.set_intent_step(&intent, step).expect("its step");
        move_id
    }

    fn chat(workspace_id: &str, agent: &str, session: &str) -> ChatRow {
        ChatRow {
            chat_id: new_id(),
            workspace_id: workspace_id.to_string(),
            agent: agent.to_string(),
            account: "a".to_string(),
            title: String::new(),
            model: String::new(),
            effort: String::new(),
            native_session_id: session.to_string(),
            last_seq: 0,
            cuts: 0,
            created_ms: 1_000,
            active_ms: 1_000,
        }
    }

    /// A `MOVED` row whose finished move is not in the store (a store from
    /// a backup): refused, even with the second confirmation, and nothing
    /// is removed.
    #[tokio::test(flavor = "multi_thread")]
    async fn e809d_moved_without_its_move_refused() {
        let w = EngineWorld::new("exit 0").await;
        let workspace = work(&w).await;
        let id = workspace.workspace_id.clone();
        w.set_state(&id, WorkspaceState::Moved);
        for even_if_changed in [false, true] {
            let error = refused("delete with no move", delete(&w, &id, &workspace.name, even_if_changed).await);
            assert_error(&error, ErrorCode::FailedPrecondition, NO_FINISHED_MOVE);
        }
        assert_eq!(row(&w, &id).expect("the row").state, WorkspaceState::Moved as i32);
        assert!(w.folder(&id).join("top.log").exists() && w.folder(&id).join(".context/plan.md").exists());
        assert!(deletes(&w, &id).is_empty(), "no intent");
        w.registry.shutdown().await;
    }

    /// The typed name, for an old copy and for a half-made copy: anything
    /// but the name is refused as for an archive, and nothing is removed.
    #[tokio::test(flavor = "multi_thread")]
    async fn e809d_wrong_name_refused() {
        let w = EngineWorld::new("exit 0").await;
        let moved = work(&w).await;
        w.set_state(&moved.workspace_id, WorkspaceState::Moved);
        let half = w.workspace(&moved.project_id).await;
        half_made(&w, &half, 0, 7, &[]);
        for workspace in [&moved, &half] {
            let id = &workspace.workspace_id;
            let before = row(&w, id);
            for wrong in ["", "nope", &workspace.name.to_uppercase(), &format!("{} ", workspace.name)] {
                let error = refused("a wrong name", delete(&w, id, wrong, true).await);
                assert_error(&error, ErrorCode::InvalidArgument, "the name does not match");
            }
            assert_eq!(row(&w, id), before);
            assert!(w.folder(id).join("README.md").exists());
            assert!(deletes(&w, id).is_empty());
        }
        w.registry.shutdown().await;
    }

    /// A `MOVING` row that is no half-made copy: one with no error (the
    /// finish runs, or goes on), and one of the step `MOVE_OUT` (a source).
    #[tokio::test(flavor = "multi_thread")]
    async fn e809d_moving_but_not_half_made_refused() {
        let w = EngineWorld::new("exit 0").await;
        let first = work(&w).await;
        let second = w.workspace(&first.project_id).await;
        half_made(&w, &first, 0, 7, &[]);
        half_made(&w, &second, 0, 7, &[]);
        let mut running = w.stored_workspace(&first.workspace_id);
        running.error = None;
        let mut source = w.stored_workspace(&second.workspace_id);
        source.step = WorkspaceStep::MoveOut as i32;
        for changed in [&running, &source] {
            w.store.lock().expect("lock").update_workspace(changed).expect("update");
            let error = refused(
                "a delete of a moving row",
                delete(&w, &changed.workspace_id, &changed.name, true).await,
            );
            assert_error(&error, ErrorCode::FailedPrecondition, "this workspace is moving");
            assert_eq!(row(&w, &changed.workspace_id).as_ref(), Some(changed));
            assert!(w.folder(&changed.workspace_id).join("README.md").exists());
            assert!(deletes(&w, &changed.workspace_id).is_empty());
        }
        let cancelled = move_rows(&w).iter().any(|row| row.state != MoveRowState::Open);
        assert!(!cancelled, "no move ended");
        w.registry.shutdown().await;
    }

    /// The count names each changed file once: two tracked files changed,
    /// a new file, a lost entry changed and a new lost entry.
    #[tokio::test(flavor = "multi_thread")]
    async fn e809d_change_count_of_several_files() {
        let two = Two::new().await;
        let (workspace, move_id) = old_copy(&two).await;
        let (id, folder) = (workspace.workspace_id.clone(), two.source.folder(&workspace.workspace_id));
        write(&folder.join("README.md"), "# test\n\nchanged after the move\n");
        write(&folder.join("notes.txt"), "untracked, changed after the move\n");
        write(&folder.join("new.txt"), "new after the move\n");
        write(&folder.join("top.log"), "the ignored log, changed after the move\n");
        write(&folder.join("extra.log"), "a new ignored log\n");

        let error = refused("a changed old copy", delete(&two.source, &id, &workspace.name, false).await);
        assert_error(&error, ErrorCode::FailedPrecondition, &format!("{OLD_COPY_CHANGED}5 files"));
        assert_eq!(row(&two.source, &id).expect("the row").state, WorkspaceState::Moved as i32);
        assert!(folder.join("extra.log").exists() && folder.join(".context/plan.md").exists());
        assert!(move_folder(&two.source, &move_id).join("lost.json").exists());
        assert!(deletes(&two.source, &id).is_empty(), "no intent before the check passed");
        two.source.registry.shutdown().await;
        two.target.registry.shutdown().await;
    }

    /// A delete of an old copy killed after its worktree went and before
    /// the rows: the next start goes on, without the check, to the end.
    #[tokio::test(flavor = "multi_thread")]
    async fn e809d_killed_after_the_worktree_goes_on_at_start() {
        let mut two = Two::new().await;
        let (workspace, move_id) = old_copy(&two).await;
        let (id, folder) = (workspace.workspace_id.clone(), two.source.folder(&workspace.workspace_id));
        let main = two.source.main("alpha");
        two.source.engine.crash_at("delete:worktree");
        let engine = two.source.engine.clone();
        let body = Body::DeleteWorkspace(pb::DeleteWorkspace {
            workspace_id: id.clone(),
            name: workspace.name.clone(),
            even_if_changed: false,
        });
        let command = tokio::spawn(async move {
            let command = pb::Command {
                command_id: new_id(),
                body: Some(body),
            };
            engine.execute(command, true).await
        });
        tokio::time::timeout(PATIENCE, two.source.engine.crashed())
            .await
            .expect("the delete came to the crash point");
        command.abort();
        assert!(!folder.exists(), "the worktree went");
        assert!(row(&two.source, &id).is_some(), "the rows are there");
        assert_eq!(deletes(&two.source, &id), [0]);

        two.source.restart(false).await;
        assert!(row(&two.source, &id).is_none(), "the delete went on at the start");
        assert!(!move_folder(&two.source, &move_id).exists());
        assert!(deletes(&two.source, &id).is_empty());
        assert_eq!(git(&main, &["for-each-ref", &format!("refs/bastion/cp/{id}/")]), "");
        assert_ne!(git(&main, &["branch", "--list", &workspace.branch]), "", "the branch stays");
        two.source.registry.shutdown().await;
        two.target.registry.shutdown().await;
    }

    /// A delete of an old copy that stopped before it removed anything,
    /// then a change of the old copy: the owner's resend compares again and
    /// is refused with the count, and its intent ends, so a start does not
    /// go on with what the owner did not confirm again.
    #[tokio::test(flavor = "multi_thread")]
    async fn e809d_changed_since_a_stopped_delete_ends_its_intent() {
        let mut two = Two::new().await;
        let (workspace, move_id) = old_copy(&two).await;
        let (id, folder) = (workspace.workspace_id.clone(), two.source.folder(&workspace.workspace_id));
        two.source
            .store
            .lock()
            .expect("lock")
            .open_intent(DELETE, &id, 3_000)
            .expect("an intent");
        write(&folder.join("README.md"), "# test\n\nchanged after the delete stopped\n");

        let error = refused("a resend", delete(&two.source, &id, &workspace.name, false).await);
        assert_error(&error, ErrorCode::FailedPrecondition, &format!("{OLD_COPY_CHANGED}1 files"));
        assert!(deletes(&two.source, &id).is_empty(), "the intent ended");
        two.source.restart(false).await;
        assert_eq!(row(&two.source, &id).expect("the row").state, WorkspaceState::Moved as i32);
        assert!(folder.join("README.md").exists() && folder.join("top.log").exists());
        assert!(move_folder(&two.source, &move_id).join("lost.json").exists());
        two.source.registry.shutdown().await;
        two.target.registry.shutdown().await;
    }

    /// 7.11 a: a `.git` of the old copy, or of a half-made copy, that names
    /// the git folder of another workspace: refused, even with the second
    /// confirmation, and nothing of either is removed.
    #[tokio::test(flavor = "multi_thread")]
    async fn e809d_foreign_git_folder_refused() {
        let two = Two::new().await;
        let (workspace, move_id) = old_copy(&two).await;
        let w = &two.source;
        let id = workspace.workspace_id.clone();
        let other = w.workspace(&workspace.project_id).await;
        let other_folder = w.folder(&other.workspace_id);
        let other_own = PathBuf::from(git(&other_folder, &["rev-parse", "--absolute-git-dir"]).trim());
        let half = w.workspace(&workspace.project_id).await;
        half_made(w, &half, 0, 7, &[]);
        for copy in [&workspace, &half] {
            let folder = w.folder(&copy.workspace_id);
            write(&folder.join(".git"), &format!("gitdir: {}\n", other_own.display()));
            let error = refused("a foreign .git", delete(w, &copy.workspace_id, &copy.name, true).await);
            assert_error(&error, ErrorCode::FailedPrecondition, FOLDER_THERE);
            assert!(folder.join("README.md").exists(), "the copy stays");
            assert!(row(w, &copy.workspace_id).is_some());
            assert!(deletes(w, &copy.workspace_id).is_empty());
        }
        assert!(w.folder(&id).join("top.log").exists());
        assert!(move_folder(w, &move_id).join("lost.json").exists());
        assert!(other_own.join("HEAD").exists() && other_folder.join("README.md").exists());
        assert_eq!(
            git(&other_folder, &["rev-parse", "--absolute-git-dir"]).trim(),
            other_own.to_string_lossy()
        );
        two.source.registry.shutdown().await;
        two.target.registry.shutdown().await;
    }

    /// A half-made copy of a send back whose step 6 did not end: its
    /// worktree is still the old copy, which the owner did not name. The
    /// delete waits until step 6 kept it; an intent of another kind left
    /// open does not skip that check.
    #[tokio::test(flavor = "multi_thread")]
    async fn e809d_half_made_waits_for_its_old_copy() {
        let w = EngineWorld::new("exit 0").await;
        let workspace = work(&w).await;
        let id = workspace.workspace_id.clone();
        let move_id = half_made(&w, &workspace, 5_000, 6, &[]);
        // An intent of an old copy's delete, left open by an earlier state.
        let stale = w.store.lock().expect("lock").open_intent(DELETE, &id, 3_000).expect("an intent");
        let error = refused("a half-made copy at step 6", delete(&w, &id, &workspace.name, true).await);
        assert_error(&error, ErrorCode::FailedPrecondition, OLD_COPY_NOT_KEPT);
        assert!(w.folder(&id).join("top.log").exists() && w.folder(&id).join(".context/plan.md").exists());
        assert_eq!(row(&w, &id).expect("the row").state, WorkspaceState::Moving as i32);
        assert!(deletes(&w, &id).is_empty(), "the stale intent {stale} ended");

        // Step 6 ended: the delete goes.
        let intent = w
            .store
            .lock()
            .expect("lock")
            .open_intents()
            .expect("read")
            .into_iter()
            .find(|intent| intent.kind == MOVE_IN)
            .expect("the intent move_in");
        w.store.lock().expect("lock").set_intent_step(&intent.intent_id, 7).expect("step");
        ok("the delete", delete(&w, &id, &workspace.name, false).await);
        assert!(row(&w, &id).is_none());
        assert!(!w.folder(&id).exists());
        let ended = move_rows(&w).into_iter().find(|row| row.move_id == move_id).expect("the move");
        assert_eq!(ended.state, MoveRowState::Cancelled);
        assert!(intents(&w).is_empty(), "{:?}", intents(&w));
        w.registry.shutdown().await;
    }

    /// At a start, an intent `delete` of another kind than the workspace is
    /// now (an old copy's, and the workspace became a half-made copy since)
    /// ends, and removes nothing.
    #[tokio::test(flavor = "multi_thread")]
    async fn e809d_intent_of_another_kind_removes_nothing_at_start() {
        let mut w = EngineWorld::new("exit 0").await;
        let workspace = work(&w).await;
        let id = workspace.workspace_id.clone();
        let move_id = half_made(&w, &workspace, 0, 7, &[]);
        w.store.lock().expect("lock").open_intent(DELETE, &id, 3_000).expect("an intent");
        let before = row(&w, &id);

        w.restart(false).await;
        assert_eq!(row(&w, &id), before, "the half-made copy stays");
        assert!(w.folder(&id).join("top.log").exists());
        assert!(deletes(&w, &id).is_empty(), "the intent ended");
        let open = move_rows(&w).into_iter().find(|row| row.move_id == move_id).expect("the move");
        assert_eq!(open.state, MoveRowState::Open);
        w.registry.shutdown().await;
    }

    /// The files of a half-made copy whose step 12 ended, and whose step
    /// `step` stopped: what goes and what stays.
    struct SessionFiles {
        w: EngineWorld,
        id: String,
        name: String,
        move_id: String,
        /// Claude: the projects folder of the worktree.
        projects: PathBuf,
        /// Codex: the day folder of `sessions/`.
        day: PathBuf,
        /// The journal of the moved Claude chat.
        journal: PathBuf,
    }

    impl SessionFiles {
        /// Chats: Claude `S1` and Codex `S3` came with the move; Claude `S2`
        /// is a chat of the old copy that did not move; Codex `S4` came
        /// with the move, and a chat of another workspace has that session
        /// too. `memory/` holds this host's file and one that step 12 put
        /// beside it. The folder of the move holds the package, `unpacked/`,
        /// `old-copy/` and `kept-shared/`.
        async fn new(moved_ms: u64, step: u32) -> SessionFiles {
            let w = EngineWorld::new("exit 0").await;
            let workspace = work(&w).await;
            let other = w.workspace(&workspace.project_id).await;
            let id = workspace.workspace_id.clone();
            let chats = [
                chat(&id, "claude", S1),
                chat(&id, "claude", S2),
                chat(&id, "codex", S3),
                chat(&id, "codex", S4),
                chat(&other.workspace_id, "codex", S4),
            ];
            {
                let store = w.store.lock().expect("lock");
                for row in &chats {
                    store.insert_chat(row).expect("a chat");
                }
            }
            let moved = [chats[0].chat_id.as_str(), chats[2].chat_id.as_str(), chats[3].chat_id.as_str()];
            let move_id = half_made(&w, &workspace, moved_ms, step, &moved);
            let home = w.top.join("home");
            let projects = home.join(".claude/projects").join(encoded_folder(&w.folder(&id)));
            let day = home.join(".codex/sessions/2026/11/18");
            for file in [
                projects.join(format!("{S1}.jsonl")),
                projects.join(S1).join("subagents/a.jsonl"),
                projects.join(format!("{S2}.jsonl")),
                projects.join("memory/MEMORY.md"),
                projects.join("memory/MEMORY.md.bastion-kept-1"),
                day.join(format!("rollout-2026-11-18T10-00-00-{S3}.jsonl")),
                day.join(format!("rollout-2026-11-18T11-00-00-{S4}.jsonl")),
            ] {
                write(&file, "a session file\n");
            }
            let journal = w.top.join("root/state/chats").join(&chats[0].chat_id);
            write(&journal.join("000001.seg"), "a journal\n");
            let folder = move_folder(&w, &move_id);
            for file in [
                "rows.json",
                "chats.pack",
                "unpacked/chats.pack/x",
                "old-copy/files/a.txt",
                "kept-shared/s/b.txt",
            ] {
                write(&folder.join(file), "of the move\n");
            }
            SessionFiles {
                name: workspace.name.clone(),
                w,
                id,
                move_id,
                projects,
                day,
                journal,
            }
        }

        fn exists(&self, path: &Path) -> bool {
            std::fs::symlink_metadata(path).is_ok()
        }

        /// What stays in any case, and what the delete removes always.
        fn assert_common(&self) {
            assert!(row(&self.w, &self.id).is_none());
            assert!(!self.w.folder(&self.id).exists());
            assert!(!self.exists(&self.journal), "the journal of a moved chat");
            assert!(self.w.store.lock().expect("lock").chats_of(&self.id).expect("read").is_empty());
            assert!(self.exists(&self.projects.join(format!("{S2}.jsonl"))), "a chat of the old copy");
            assert!(self.exists(&self.projects.join("memory/MEMORY.md")));
            assert!(self.exists(&self.projects.join("memory/MEMORY.md.bastion-kept-1")));
            assert!(
                self.exists(&self.day.join(format!("rollout-2026-11-18T11-00-00-{S4}.jsonl"))),
                "a session of another workspace"
            );
            let folder = move_folder(&self.w, &self.move_id);
            assert!(self.exists(&folder.join("old-copy/files/a.txt")) && self.exists(&folder.join("kept-shared/s/b.txt")));
            for gone in ["rows.json", "chats.pack", "unpacked"] {
                assert!(!self.exists(&folder.join(gone)), "{gone} of the package");
            }
            let ended = move_rows(&self.w)
                .into_iter()
                .find(|row| row.move_id == self.move_id)
                .expect("the move");
            assert_eq!(ended.state, MoveRowState::Cancelled);
            assert!(intents(&self.w).is_empty(), "{:?}", intents(&self.w));
        }
    }

    /// 7.9: once step 12 ended, the session files that it wrote for the
    /// moved chats go; those of a chat that did not move, of another
    /// workspace, and `memory/` stay.
    #[tokio::test(flavor = "multi_thread")]
    async fn e809d_half_made_removes_what_step_12_wrote() {
        let s = SessionFiles::new(5_000, 13).await;
        ok("the delete", delete(&s.w, &s.id, &s.name, false).await);
        s.assert_common();
        assert!(!s.exists(&s.projects.join(format!("{S1}.jsonl"))), "the transcript");
        assert!(!s.exists(&s.projects.join(S1)), "the side folder");
        assert!(
            !s.exists(&s.day.join(format!("rollout-2026-11-18T10-00-00-{S3}.jsonl"))),
            "the Codex file"
        );
        s.w.registry.shutdown().await;
    }

    /// A step 12 of a send back that stopped in the middle: which session
    /// files it wrote is not known (the old copy's are at the same paths),
    /// so they all stay.
    #[tokio::test(flavor = "multi_thread")]
    async fn e809d_half_made_in_step_12_keeps_session_files() {
        let s = SessionFiles::new(5_000, 12).await;
        ok("the delete", delete(&s.w, &s.id, &s.name, false).await);
        s.assert_common();
        assert!(s.exists(&s.projects.join(format!("{S1}.jsonl"))));
        assert!(s.exists(&s.projects.join(S1).join("subagents/a.jsonl")));
        assert!(s.exists(&s.day.join(format!("rollout-2026-11-18T10-00-00-{S3}.jsonl"))));
        s.w.registry.shutdown().await;
    }

    /// A step 12 that stopped in the middle on a host that had no old copy:
    /// the files at the paths of the moved sessions can only be its own, so
    /// they go.
    #[tokio::test(flavor = "multi_thread")]
    async fn e809d_half_made_in_step_12_of_a_first_move_removes_them() {
        let s = SessionFiles::new(0, 12).await;
        ok("the delete", delete(&s.w, &s.id, &s.name, false).await);
        s.assert_common();
        assert!(!s.exists(&s.projects.join(format!("{S1}.jsonl"))));
        assert!(!s.exists(&s.projects.join(S1)));
        assert!(!s.exists(&s.day.join(format!("rollout-2026-11-18T10-00-00-{S3}.jsonl"))));
        s.w.registry.shutdown().await;
    }

    /// 7.12, after the check of E809d (a): `.context/` is in neither the
    /// tree nor `lost.json`, and what changed there after the move counts:
    /// a file removed (its folder's time), then a file added.
    #[tokio::test(flavor = "multi_thread")]
    async fn e809d_context_changed_after_the_move_counts() {
        let two = Two::new().await;
        let (workspace, move_id) = old_copy(&two).await;
        let (id, folder) = (workspace.workspace_id.clone(), two.source.folder(&workspace.workspace_id));
        std::fs::remove_file(folder.join(".context/plan.md")).expect("remove");
        let error = refused("a removed note", delete(&two.source, &id, &workspace.name, false).await);
        assert_error(&error, ErrorCode::FailedPrecondition, &format!("{OLD_COPY_CHANGED}1 files"));
        write(&folder.join(".context/later.md"), "written in the old copy after the move\n");
        let error = refused("a new note", delete(&two.source, &id, &workspace.name, false).await);
        assert_error(&error, ErrorCode::FailedPrecondition, &format!("{OLD_COPY_CHANGED}1 files"));
        assert!(folder.join(".context/later.md").exists());
        assert!(deletes(&two.source, &id).is_empty());

        ok("the second confirmation", delete(&two.source, &id, &workspace.name, true).await);
        assert!(row(&two.source, &id).is_none() && !folder.exists());
        assert!(!move_folder(&two.source, &move_id).exists());
        two.source.registry.shutdown().await;
        two.target.registry.shutdown().await;
    }

    /// 7.12, after the check of E809d (b): a delete of an old copy fails and
    /// leaves its intent; the workspace comes back here and moves away
    /// again. The intent was for the first old copy: a start ends it, and
    /// the new old copy stays.
    #[tokio::test(flavor = "multi_thread")]
    async fn e809d_intent_of_an_earlier_copy_removes_nothing_at_start() {
        use std::os::unix::fs::PermissionsExt;
        let mut two = Two::new().await;
        let (workspace, _) = old_copy(&two).await;
        let id = workspace.workspace_id.clone();
        let (main, folder) = (two.source.main("alpha"), two.source.folder(&id));
        // Git cannot remove the checkpoint refs: the delete stops after the worktree went.
        let refs = main.join(".git/refs/bastion/cp").join(&id);
        std::fs::set_permissions(&refs, std::fs::Permissions::from_mode(0o555)).expect("mode");
        let error = refused("a delete that stops", delete(&two.source, &id, &workspace.name, false).await);
        std::fs::set_permissions(&refs, std::fs::Permissions::from_mode(0o755)).expect("mode");
        assert_eq!(error.code, ErrorCode::ToolFailed as i32, "{error:?}");
        assert_eq!(deletes(&two.source, &id), [0]);

        // Back here, then away again: a new old copy, with its own work.
        for home in [&two.source, &two.target] {
            for account in [".claude", ".codex"] {
                std::fs::create_dir_all(home.top.join("home").join(account)).expect("an account folder");
            }
        }
        ok("the send back", move_workspace(&two.target, &two.source, &id).await);
        write(&folder.join("second.txt"), "work of the second stay here\n");
        let (_, here) = ok("the second move", move_workspace(&two.source, &two.target, &id).await);
        assert_eq!(here.state, WorkspaceState::Moved as i32);
        assert_eq!(deletes(&two.source, &id), [0], "no command ended the intent");

        two.source.restart(false).await;
        assert_eq!(row(&two.source, &id).expect("the row").state, WorkspaceState::Moved as i32);
        assert!(
            folder.join("second.txt").exists() && folder.join("README.md").exists(),
            "the new old copy stays"
        );
        assert!(deletes(&two.source, &id).is_empty(), "the intent ended");
        two.source.registry.shutdown().await;
        two.target.registry.shutdown().await;
    }
}
