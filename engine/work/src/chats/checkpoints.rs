//! Card E38, the store side. The checkpoints of a workspace: their rows,
//! their notes in a chat, and the two commands (CONTRACTS-3.md section 10,
//! rules 1 and 6 to 9). `checkpoint.rs` is the git part.

use std::sync::Arc;
use std::sync::atomic::Ordering;

use pitwall_agent::{Source, notes};
use pitwall_core::EngineError;
use pitwall_core::limits::{CHECKPOINT_LIST_MAX, TOOL_TIMEOUT};
use pitwall_protocol::pb;
use pitwall_protocol::pb::ErrorCode;
use pitwall_store::{CheckpointRow, ProjectRow};
use tokio::sync::Mutex as AsyncMutex;

use super::{Chat, State};
use crate::checkpoint::{self, Taken, WorktreeTree};
use crate::engine::{Engine, failed, now_ms, workspace_folder};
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
        let id = &workspace.workspace_id;
        let line = self.checkpoint_line(id);
        let _one_at_a_time = line.lock().await;
        let known = self.store(|s| s.highest_checkpoint(id))?;
        let folder = workspace_folder(self.paths(), project, workspace);
        let taken = checkpoint::take(self.tools()?, &folder, &self.project_env(project)?, id, kind, turn_id, known).await?;
        self.keep_checkpoint(id, &taken, kind, turn_id)?;
        Ok(taken)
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

    /// The checkpoint of a turn and its note in the chat (section 6.4,
    /// steps 2 and 5). A workspace of a plain folder has none, and gets no
    /// note. One that fails is a notice: the turn goes on.
    pub(super) async fn checkpoint_note(&self, chat: &Chat, st: &mut State, kind: pb::CheckpointKind, turn_id: &str) {
        let taken = async {
            let workspace = self.workspace(&chat.workspace_id)?;
            let project = self.project(&workspace.project_id)?;
            if project.kind != pb::ProjectKind::Git {
                return Ok(None);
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
                // The message of git can hold a path of the host: it stays in the log.
                tracing::warn!(%error, chat = %chat.chat_id, "a checkpoint failed");
                let when = match kind {
                    pb::CheckpointKind::TurnEnd => "at the end of this turn",
                    _ => "before this prompt",
                };
                let text = format!("The checkpoint {when} could not be made. The log of the engine has the cause.");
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

    /// Rule 7. The answer is the checkpoint that holds the files as they
    /// were before the restore.
    pub(crate) async fn restore_checkpoint(&self, restore: pb::RestoreCheckpoint) -> Result<pb::Checkpoint, EngineError> {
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
            let known = self.store(|s| s.highest_checkpoint(id))?;
            let saved = checkpoint::restore(tools, &folder, &env, id, restore.n, known)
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
            .ok_or_else(|| EngineError::internal("the restore", "its checkpoint has no row"))
    }
}
