//! Card E38, the store side. The checkpoints of a workspace: their rows,
//! their notes in a chat, and the two commands (CONTRACTS-3.md section 10,
//! rules 1 and 6 to 9). `checkpoint.rs` is the git part.

use std::sync::Arc;
use std::sync::atomic::Ordering;

use bastion_agent::{Source, notes};
use bastion_core::EngineError;
use bastion_core::limits::{CHECKPOINT_CHECK_WAIT, CHECKPOINT_LIST_MAX, TOOL_TIMEOUT};
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_store::{CheckpointRow, ProjectRow};
use tokio::sync::Mutex as AsyncMutex;
use tracing::Instrument;

use super::{Chat, State};
use crate::checkpoint::{self, Checked, Taken, WorktreeTree};
use crate::engine::{Engine, failed, now_ms, workspace_folder};
use crate::review::git_cause;
use crate::tools::run;

fn listed(row: CheckpointRow) -> pb::Checkpoint {
    pb::Checkpoint {
        workspace_id: row.workspace_id,
        n: row.n,
        kind: row.kind as i32,
        turn_id: row.turn_id,
        branch: row.branch,
        created_ms: row.created_ms,
        skipped: row.skipped,
    }
}

impl Engine {
    /// The line of a workspace: one checkpoint or restore at a time (rule 6).
    pub(crate) fn checkpoint_line(&self, workspace_id: &str) -> Arc<AsyncMutex<()>> {
        match self.inner.chats.lines.lock() {
            Ok(mut lines) => lines.entry(workspace_id.to_string()).or_default().clone(),
            // A poisoned map only costs the order, not the work.
            Err(_) => Arc::default(),
        }
    }

    /// Writes the row of a checkpoint that has none: one that was made now,
    /// or one whose ref was found with no row (rule 1). The ref is first.
    fn keep_checkpoint(&self, workspace_id: &str, taken: &Taken, kind: pb::CheckpointKind, turn_id: &str) -> Result<(), EngineError> {
        self.store(|s| {
            if s.checkpoint(workspace_id, taken.n)?.is_some() {
                return Ok(());
            }
            s.insert_checkpoint(&CheckpointRow {
                workspace_id: workspace_id.to_string(),
                n: taken.n,
                commit_id: taken.commit_id.clone(),
                head_id: taken.head_id.clone(),
                branch: taken.branch.clone(),
                kind,
                turn_id: turn_id.to_string(),
                created_ms: now_ms(),
                skipped: taken.skipped.clone(),
            })
        })
    }

    /// One checkpoint of a workspace of a git project, with its row.
    pub(crate) async fn take_checkpoint(
        &self,
        workspace: &pb::Workspace,
        project: &ProjectRow,
        kind: pb::CheckpointKind,
        turn_id: &str,
    ) -> Result<Taken, EngineError> {
        let line = self.checkpoint_line(&workspace.workspace_id);
        // The wait for the line, timed in the step `checkpoint` of a start
        // (CONTRACTS-12.md section 5).
        let _one_at_a_time = line.lock().instrument(tracing::info_span!("checkpoint_lock")).await;
        self.take_in_line(workspace, project, kind, turn_id).await
    }

    /// The highest row of a workspace: its number and its commit. The
    /// engine trusts it, never a ref (CONTRACTS-5.md section 16 rule 5).
    /// The turns that the chats of a workspace began so far (`Chat::begin_turn`).
    fn turns_begun(&self, workspace_id: &str) -> u64 {
        self.all_chats()
            .iter()
            .filter(|chat| chat.workspace_id == workspace_id)
            .map(|chat| chat.turns_begun.load(Ordering::SeqCst))
            .fold(0, u64::wrapping_add)
    }

    fn last_row(&self, workspace_id: &str) -> Result<Option<(u32, String)>, EngineError> {
        let rows = self.store(|s| s.checkpoints_of(workspace_id, 1))?;
        Ok(rows.into_iter().next().map(|row| (row.n, row.commit_id)))
    }

    /// `take_checkpoint`, for a caller that holds the line of the workspace.
    async fn take_in_line(
        &self,
        workspace: &pb::Workspace,
        project: &ProjectRow,
        kind: pb::CheckpointKind,
        turn_id: &str,
    ) -> Result<Taken, EngineError> {
        let id = &workspace.workspace_id;
        let last = self.last_row(id)?;
        let folder = workspace_folder(self.paths(), project, workspace);
        let last = last.as_ref().map(|(n, commit)| (*n, commit.as_str()));
        let taken = checkpoint::take_after(self.tools()?, &folder, &self.project_env(project)?, id, kind, turn_id, last).await?;
        self.keep_checkpoint(id, &taken, kind, turn_id)?;
        Ok(taken)
    }

    /// The checkpoint `TURN_END` of a turn of `chat_id`, then the repair of
    /// the refs of the workspace, both under its line (CONTRACTS-5.md
    /// section 16 rule 5): no checkpoint of another chat is between a ref
    /// and its row. Each repair is a warning in the log with the chat ID; a
    /// repair that fails does not fail the checkpoint.
    async fn take_turn_end(
        &self,
        workspace: &pb::Workspace,
        project: &ProjectRow,
        turn_id: &str,
        chat_id: &str,
    ) -> Result<Taken, EngineError> {
        let id = &workspace.workspace_id;
        let line = self.checkpoint_line(id);
        let _one_at_a_time = line.lock().await;
        // The repair runs also after a checkpoint that failed: a planted ref
        // can be the cause.
        let taken = self.take_in_line(workspace, project, pb::CheckpointKind::TurnEnd, turn_id).await;
        let repaired = async {
            let rows: Vec<(u32, String)> = self
                .store(|s| s.checkpoints_of(id, usize::MAX))?
                .into_iter()
                .map(|row| (row.n, row.commit_id))
                .collect();
            let folder = workspace_folder(self.paths(), project, workspace);
            checkpoint::repair_refs(self.tools()?, &folder, &self.project_env(project)?, id, &rows).await
        };
        match repaired.await {
            Ok(repairs) => {
                for repair in repairs {
                    tracing::warn!(chat = %chat_id, workspace = %id, %repair, "a checkpoint ref was repaired");
                }
            }
            Err(error) => {
                tracing::warn!(%error, chat = %chat_id, workspace = %id, "the checkpoint refs could not be read for their repair")
            }
        }
        taken
    }

    /// The worktree tree of a workspace of a git project (CONTRACTS-6.md
    /// section 1), made under the line of the workspace: a diff never
    /// removes the temporary index of a checkpoint that runs.
    pub(crate) async fn worktree_tree(&self, workspace: &pb::Workspace, project: &ProjectRow) -> Result<WorktreeTree, EngineError> {
        let line = self.checkpoint_line(&workspace.workspace_id);
        let _one_at_a_time = line.lock().await;
        let folder = workspace_folder(self.paths(), project, workspace);
        checkpoint::worktree_tree(self.tools()?, &folder, &self.project_env(project)?).await
    }

    /// Like `worktree_tree`, clearing `--skip-worktree` and `--assume-unchanged`
    /// on the temporary index so a reviewer cannot hide tracked file changes.
    pub(crate) async fn worktree_tree_unmarked(
        &self,
        workspace: &pb::Workspace,
        project: &ProjectRow,
    ) -> Result<WorktreeTree, EngineError> {
        let line = self.checkpoint_line(&workspace.workspace_id);
        let _one_at_a_time = line.lock().await;
        let folder = workspace_folder(self.paths(), project, workspace);
        checkpoint::worktree_tree_unmarked(self.tools()?, &folder, &self.project_env(project)?).await
    }

    /// The checkpoint of a turn and its note in the chat (section 6.4,
    /// steps 2 and 5). A workspace of a plain folder has none, and gets no
    /// note. One that fails is a notice: the turn goes on.
    ///
    /// Before git, and before the wait for the line of the workspace, a
    /// look at its folders (`look_before_git`): one that fails runs no git,
    /// and the notice ends with its text (CONTRACTS-17.md 2.2 rule 2). A
    /// git command that fails gives its cause to the notice (rule 3).
    pub(super) async fn checkpoint_note(&self, chat: &Chat, st: &mut State, kind: pb::CheckpointKind, turn_id: &str) {
        // The worktree of a git project, for the cause of a failure.
        let mut worktree = None;
        let taken = async {
            let workspace = self.workspace(&chat.workspace_id)?;
            let project = self.project(&workspace.project_id)?;
            if project.kind != pb::ProjectKind::Git {
                return Ok(None);
            }
            let folder = worktree.insert(workspace_folder(self.paths(), &project, &workspace));
            self.look_before_git(folder, &project).await?;
            if kind == pb::CheckpointKind::TurnEnd {
                return self.take_turn_end(&workspace, &project, turn_id, &chat.chat_id).await.map(Some);
            }
            self.take_checkpoint(&workspace, &project, kind, turn_id).await.map(Some)
        };
        match taken.await {
            Ok(None) => {}
            Ok(Some(taken)) => {
                if let Err(error) = self.record(chat, st, Source::Engine, &notes::checkpoint(taken.n, kind, turn_id)) {
                    tracing::error!(%error, chat = %chat.chat_id, "the note of a checkpoint could not be written");
                }
            }
            Err(error) => {
                // The log has the whole error. The notice has the text of a
                // refusal of the engine (the look's among them), which holds
                // no path of the host, or the cause that git gave, with its
                // paths written short; else no cause.
                tracing::warn!(%error, chat = %chat.chat_id, "a checkpoint failed");
                let when = match kind {
                    pb::CheckpointKind::TurnEnd => "at the end of this turn",
                    _ => "before this prompt",
                };
                let cause = match error.code {
                    ErrorCode::FailedPrecondition => Some(error.message),
                    _ => worktree
                        .as_deref()
                        .and_then(|folder| git_cause(&error, folder, &self.inner.options.home)),
                };
                let text = match cause {
                    Some(cause) => format!("The checkpoint {when} could not be made: {cause}"),
                    None => format!("The checkpoint {when} could not be made. The log of the engine has the cause."),
                };
                self.notice(chat, st, pb::NoticeLevel::Warning, &text);
            }
        }
    }

    pub(crate) fn list_checkpoints(&self, workspace_id: &str) -> Result<pb::CheckpointList, EngineError> {
        self.workspace(workspace_id)?;
        let rows = self.store(|s| s.checkpoints_of(workspace_id, CHECKPOINT_LIST_MAX))?;
        Ok(pb::CheckpointList {
            checkpoints: rows.into_iter().map(listed).collect(),
        })
    }

    /// `restore_checkpoint` (CONTRACTS-3.md 10.7 and CONTRACTS-5.md section
    /// 16 rule 5): `Outcome::Checkpoint`, the checkpoint that holds the files
    /// as they were before the restore, or `Outcome::CheckNeeded` when the
    /// check of the objects did not end in `CHECKPOINT_CHECK_WAIT` (nothing
    /// was restored).
    ///
    /// The commit is the one of the row, never of the ref. Before anything
    /// is made it is checked (`checkpoint::verify`: gone), then its objects
    /// are hashed again as `restore.check` says: within
    /// `CHECKPOINT_CHECK_WAIT`, under the line of the workspace
    /// (`UNSPECIFIED`); within `TOOL_TIMEOUT` and outside the line, so that a
    /// turn can start meanwhile (`FULL`: over it, `TOOL_FAILED` and nothing
    /// restored); or not at all (`NONE`). Over a limit the git processes of
    /// the check are killed. One restore of a workspace runs at a time: a
    /// second one meanwhile is `FAILED_PRECONDITION`.
    pub async fn restore_checkpoint_checked(&self, restore: pb::RestoreCheckpoint) -> Result<Outcome, EngineError> {
        let workspace = self.workspace(&restore.workspace_id)?;
        self.not_archived(&workspace)?;
        let id = &workspace.workspace_id;
        let project = self.project(&workspace.project_id)?;
        if project.kind != pb::ProjectKind::Git {
            return Err(failed(ErrorCode::FailedPrecondition, "a plain folder has no checkpoints"));
        }
        let chat = match restore.chat_id.as_str() {
            "" => None,
            chat_id => Some(self.chat(chat_id)?).filter(|chat| chat.workspace_id == *id),
        };
        if chat.is_none() && !restore.chat_id.is_empty() {
            return Err(EngineError::invalid("this chat is of another workspace"));
        }
        let row = self
            .store(|s| s.checkpoint(id, restore.n))?
            .ok_or_else(|| EngineError::not_found(format!("no checkpoint {}", restore.n)))?;
        let folder = workspace_folder(self.paths(), &project, &workspace);
        let env = self.project_env(&project)?;
        let tools = self.tools()?;
        // What git says can hold a path of the host: it stays in the log.
        let hidden = |error: EngineError| match error.code {
            ErrorCode::ToolFailed | ErrorCode::Internal => {
                tracing::error!(%error, workspace = %id, "a restore of a checkpoint failed");
                failed(
                    ErrorCode::ToolFailed,
                    "git could not restore the checkpoint. The log of the engine has the cause.",
                )
            }
            _ => error,
        };
        let check = pb::CheckpointCheck::try_from(restore.check).unwrap_or(pb::CheckpointCheck::Unspecified);
        // One check, and so one restore, of a workspace at a time.
        let checking = self.checkpoint_line(&format!("{id}/check"));
        let Ok(_one_check) = checking.try_lock() else {
            return Err(failed(
                ErrorCode::FailedPrecondition,
                "A check of a checkpoint runs for this workspace.",
            ));
        };
        checkpoint::verify(tools, &folder, &env, row.n, &row.commit_id)
            .await
            .map_err(hidden)?;
        // The turns of the workspace before a check that runs outside the line.
        let begun = self.turns_begun(id);
        if check == pb::CheckpointCheck::Full
            && let Checked::Needed { .. } = checkpoint::check_objects(tools, &folder, &env, row.n, &row.commit_id, TOOL_TIMEOUT)
                .await
                .map_err(hidden)?
        {
            // This cause names no path: it is the answer (section 16 rule 5).
            return Err(failed(
                ErrorCode::ToolFailed,
                format!(
                    "the check of the objects of checkpoint {} did not end in {} seconds",
                    row.n,
                    TOOL_TIMEOUT.as_secs()
                ),
            ));
        }
        let saved = {
            let line = self.checkpoint_line(id);
            let _one_at_a_time = line.lock().await;
            // A chat marks its turn before it waits in this line, so a turn
            // that starts now is seen here, or it starts after the restore.
            let running = self
                .all_chats()
                .iter()
                .any(|chat| chat.workspace_id == *id && chat.in_turn.load(Ordering::SeqCst));
            if running {
                return Err(failed(
                    ErrorCode::FailedPrecondition,
                    "a turn of a chat of this workspace runs: the agent writes into these files",
                ));
            }
            // A turn that started and ended while `FULL` hashed could change
            // an object that was hashed already.
            if self.turns_begun(id) != begun {
                return Err(failed(
                    ErrorCode::FailedPrecondition,
                    "a turn of a chat of this workspace ran during the check: the agent could change these files. Restore again",
                ));
            }
            // Before anything is made: a reset would move the wrong branch.
            let branch = run(&tools.git, &["symbolic-ref", "--short", "-q", "HEAD"], &folder, &env, TOOL_TIMEOUT)
                .await
                .map_err(hidden)?
                .stdout
                .trim()
                .to_string();
            if branch != row.branch {
                return Err(failed(
                    ErrorCode::FailedPrecondition,
                    format!(
                        "the checkpoint is of the branch \"{}\" and the workspace is on \"{branch}\"",
                        row.branch
                    ),
                ));
            }
            if check == pb::CheckpointCheck::Unspecified {
                let checked = checkpoint::check_objects(tools, &folder, &env, row.n, &row.commit_id, CHECKPOINT_CHECK_WAIT)
                    .await
                    .map_err(hidden)?;
                if let Checked::Needed { estimated_ms } = checked {
                    return Ok(Outcome::CheckNeeded(pb::CheckNeeded { n: row.n, estimated_ms }));
                }
            }
            let last = self.last_row(id)?;
            let last = last.as_ref().map(|(n, commit)| (*n, commit.as_str()));
            let saved = checkpoint::restore_row(tools, &folder, &env, id, row.n, &row.commit_id, last)
                .await
                .map_err(hidden)?;
            self.keep_checkpoint(id, &saved, pb::CheckpointKind::BeforeRestore, "")?;
            saved
        };
        // The line is free again: a chat that waits in it holds its own lock.
        if let Some(chat) = chat {
            let mut st = chat.state.lock().await;
            if let Err(error) = self.record(&chat, &mut st, Source::Engine, &notes::restore(restore.n, saved.n)) {
                tracing::error!(%error, chat = %chat.chat_id, "the note of a restore could not be written");
            }
        }
        self.store(|s| s.checkpoint(id, saved.n))?
            .map(listed)
            .map(Outcome::Checkpoint)
            .ok_or_else(|| EngineError::internal("the restore", "its checkpoint has no row"))
    }
}
