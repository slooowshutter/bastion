//! Card E809b. `move_in_finish` on the target, steps 6 to 14 (CONTRACTS-8.md
//! 7.8): step 6 is `keep_old_copy` (card E809c), then the branch, the rows,
//! the worktree, the files of the checkpoint and of the package, the chats
//! (`move_chats_in::place_chats`, card E807b), the setup command, `READY`.
//!
//! Each step is written to the intent `move_in` before it runs, and each can
//! run again: a resend (a new `command_id`) and a start of the engine (7.10)
//! go on from the step of the intent, with `Finishing` made again from the
//! store and the disk (card E809a).

use std::collections::HashSet;
use std::path::Path;

use bastion_core::EngineError;
use bastion_core::limits::{NAME_SUFFIX_MAX, TOOL_TIMEOUT};
use bastion_protocol::pb;
use bastion_protocol::pb::{ErrorCode, WorkspaceState, WorkspaceStep};
use bastion_store::{ChatRow, CheckpointRow, MoveRowState, Store, StoreError};

use crate::engine::{Engine, copy_step, failed, now_ms};
use crate::helpers::{blocking, hidden};
use crate::move_chats_in::place_chats;
use crate::move_finish::{BRANCH_HAS_MORE, BRANCH_ON_HOST, Finishing};
use crate::move_in_write::remove_folder;
use crate::move_pack::damaged_package as damaged;
// The tests of this file read the text through `super::*`.
#[cfg(test)]
use crate::move_pack::DAMAGED;
use crate::move_package::{CHATS_PACK, MoveChatRow, MoveCheckpointRow, SHARED_PACK, WORKTREE_PACK};
use crate::moves::{self, Conflict, MoveError};
use crate::tools::{Tools, run};
use crate::{checkpoint, git, shared};

/// The folders of `state/moves/<move_id>/` on the target (10.2): the
/// unpacked packs, and the two that only the owner removes.
pub(crate) const UNPACKED: &str = "unpacked";
pub(crate) const OLD_COPY: &str = "old-copy";
pub(crate) const KEPT_SHARED: &str = "kept-shared";
/// In `unpacked/`: the shared folders that step 11 chose to put into the
/// main folder. The choice is a rename inside `unpacked/` (one disk), so a
/// step that runs again finds each folder where its choice put it.
const TO_MAIN: &str = "to-main";

/// What a client reads when git or the disk failed in a step from 6 on. What
/// they print can hold a path of the host: it goes to the log only.
const BUILD_STOPPED: &str =
    "the move stopped at a step on this host. The log of the engine has the cause. Send it again: it goes on from that step.";
/// The texts of CONTRACTS-6.md 7.5 step 2, as a restore says them.
const FOLDER_THERE: &str = "the folder of this workspace is there already: move it away first";
const CHECKED_OUT: &str = "the branch is checked out in another folder";
/// The text of CONTRACTS-6.md 7.5 step 1: the branch holds commits that the
/// `HEAD` of the checkpoint does not (lead, check of E809b).
const BRANCH_AHEAD: &str = "the branch has new commits since the archive: make a new workspace from it";

/// The allowances of project config, NULL on the target (7.8 step 8, W5):
/// one for each kind of agent.
fn allowances() -> impl Iterator<Item = pb::AgentKind> {
    bastion_agent::decode::AGENTS.iter().map(|spec| spec.pb_kind)
}

fn moved(error: MoveError) -> EngineError {
    EngineError::internal("a move of the files of a package", error)
}

impl Engine {
    /// Steps 6 to 14 of 7.8 for a move whose steps 1 to 5 are done, from
    /// `from` (6 to 14), each written to the intent `move_in` before it runs:
    /// 6. with `finishing.old_copy`, `keep_old_copy`;
    /// 7. the branch made at the head of step 4, or moved to it with `git
    ///    update-ref refs/heads/<branch> <head> <old>`;
    ///    `refs/bastion/move/<move_id>/head` removed;
    /// 8. the rows, in one call of the store, each write safe to run again
    ///    (below): the workspace row gets its name (the
    ///    next free `-<n>` of CONTRACTS-2.md 6.2 when another workspace of the
    ///    project here has it), branch, `start_ref`, `created_ms`; the chat
    ///    rows of `rows.json` (replacing rows with the same ID); their
    ///    `chat_turn` and `chat_prompt` rows removed; the checkpoint rows of
    ///    the workspace replaced by those of `rows.json`, plus the row of
    ///    step 6 (kind `BEFORE_MOVE_IN`, above `checkpoint_max`);
    ///    `checkpoint_seq` the highest number; `used_name` gets the name; the
    ///    allowances of project config are NULL;
    /// 9. `git worktree add <root>/w/<workspace_id> <branch>`, the command of
    ///    CONTRACTS-6.md 7.5 step 2 with its texts;
    /// 10. `checkpoint::checkout` of `manifest.checkpoint_n`: the work is back
    ///    as uncommitted, unstaged work; first, as a restore does, the
    ///    branch must be an ancestor of the `HEAD` of that checkpoint, which
    ///    the checkout moves it to;
    /// 11. `worktree.pack` unpacked into the worktree with
    ///    `Conflict::Replace`; each folder of `shared.pack` into
    ///    `<main>/<entry>` when that is missing or an empty folder, else into
    ///    `state/moves/<move_id>/kept-shared/<entry>`; then the steps of
    ///    CONTRACTS-2.md 6.1 from `COPY` (the copy step skips a file that is
    ///    there), the shared links, `.context/`, the exclude file, a port
    ///    block;
    /// 12. `move_chats_in::place_chats`;
    /// 13. the setup command under CONTRACTS-2.md 6.1 step `SETUP`, only when
    ///    the owner approved it on this host;
    /// 14. `READY`, `move_id` cleared, the row `finished`,
    ///    `state/moves/<move_id>/` removed except `old-copy/` and
    ///    `kept-shared/`, the intent closed, the workspace published.
    ///
    /// The answer is the workspace, `READY`.
    ///
    /// Step 8 is one call of the store, under its lock, and each of its
    /// writes can run again: the store has no transaction for a caller
    /// outside it, so a stop in the middle is made whole by step 8 running
    /// again from the intent (and `load_chats` skips the chats of this
    /// workspace until then, 7.11). A checkpoint row that is here already
    /// keeps its bytes: the row of step 6, and the rows that an earlier move
    /// brought with the same number and the same content; any other row here
    /// with the number of a row of the package refuses it as damaged.
    pub(crate) async fn move_build(&self, finishing: &mut Finishing, from: u32) -> Result<pb::Workspace, EngineError> {
        self.build_steps(finishing, from).await.map_err(hidden(BUILD_STOPPED))
    }

    async fn build_steps(&self, f: &mut Finishing, from: u32) -> Result<pb::Workspace, EngineError> {
        let intent = f.intent_id.clone();
        let step = |n: u32| self.store(|s| s.set_intent_step(&intent, n));
        let unpacked = f.folder.join(UNPACKED);
        if from <= 6 {
            step(6)?;
            if f.old_copy {
                self.keep_old_copy(f).await?;
            }
            self.crash_point("move_in:6").await;
        }
        if from <= 7 {
            step(7)?;
            self.step_branch(f).await?;
            self.crash_point("move_in:7").await;
        }
        if from <= 8 {
            step(8)?;
            self.step_rows(f)?;
            self.crash_point("move_in:8").await;
        }
        if from <= 9 {
            step(9)?;
            // Step 9 began once already only when the intent says 9.
            self.step_worktree(f, from == 9).await?;
            self.crash_point("move_in:9").await;
        }
        if from <= 10 {
            step(10)?;
            self.step_checkout(f).await?;
            self.crash_point("move_in:10").await;
        }
        if from <= 11 {
            step(11)?;
            self.step_files(f).await?;
            self.crash_point("move_in:11").await;
        }
        if from <= 12 {
            step(12)?;
            place_chats(self, &f.workspace, &unpacked.join(CHATS_PACK), &f.rows).await?;
            self.crash_point("move_in:12").await;
        } else {
            // A start skipped the chats of this workspace (7.11): step 12
            // placed them, so they join the engine now.
            for chat in &f.rows.chats {
                if let Some(row) = self.store(|s| s.chat(&chat.chat_id))? {
                    self.load_one_chat(row).await?;
                }
            }
        }
        if from <= 13 {
            step(13)?;
            let project = self.refresh_project(self.project(&f.project.project_id)?).await?;
            self.setup(&project, &mut f.workspace).await?;
            self.crash_point("move_in:13").await;
        }
        step(14)?;
        self.step_end(f).await
    }

    /// Step 7, in the line of the project (a new workspace makes branches
    /// there too).
    async fn step_branch(&self, f: &Finishing) -> Result<(), EngineError> {
        let env = self.project_env(&f.project)?;
        let line = self.line(&f.project.project_id);
        let _turn = line.lock().await;
        move_branch(
            self.tools()?,
            Path::new(&f.project.main_path),
            &env,
            &f.manifest.branch,
            &f.head,
            &f.manifest.move_id,
        )
        .await
    }

    /// Step 8, in one call of the store. The name, branch and `start_ref`
    /// are the manifest's, which 7.7 checked (step 2 found `rows.json` the
    /// same); `created_ms` is the one step 5 wrote from `rows.json` (the row
    /// of a `MOVED` workspace has it already).
    fn step_rows(&self, f: &mut Finishing) -> Result<(), EngineError> {
        let checkpoints = f.rows.checkpoints.iter().map(checkpoint_row).collect::<Result<Vec<_>, _>>()?;
        // Only the row of step 6 differs from a row of a sound package: a
        // row here and its ref, which step 4 took from the bundle, would
        // name two commits.
        let clash = self.store(|s| {
            for row in &checkpoints {
                if let Some(here) = s.checkpoint(&row.workspace_id, row.n)?
                    && here != *row
                    && here.kind != pb::CheckpointKind::BeforeMoveIn
                {
                    return Ok(Some(row.n));
                }
            }
            Ok(None)
        })?;
        if let Some(n) = clash {
            return Err(damaged(format!("the checkpoint {n} of rows.json is another one here")));
        }
        let mut workspace = f.workspace.clone();
        workspace.branch = f.manifest.branch.clone();
        workspace.start_ref = f.manifest.start_ref.clone();
        let (wanted, chats) = (f.manifest.name.as_str(), &f.rows.chats);
        let written = self.store(|s| {
            let Some(name) = moved_name(s, &workspace, wanted)? else {
                return Ok(None);
            };
            workspace.name = name;
            let id = &workspace.workspace_id;
            s.update_workspace(&workspace)?;
            s.use_name(&workspace.project_id, &workspace.name)?;
            for kind in allowances() {
                s.set_config_ok(id, kind, None)?;
            }
            for chat in chats {
                write_chat(s, chat)?;
            }
            for row in &checkpoints {
                write_checkpoint(s, row)?;
            }
            Ok(Some(workspace))
        })?;
        f.workspace = written.ok_or_else(|| {
            EngineError::internal(
                "the name of a moved workspace",
                format!("{wanted} and each -<n> after it up to {NAME_SUFFIX_MAX} are taken in the project"),
            )
        })?;
        self.publish_workspace(&f.workspace);
        Ok(())
    }

    /// Step 9, as a restore makes its worktree (CONTRACTS-6.md 7.5 step 2).
    /// `again`: the step began once already. Then a worktree of this
    /// project at the folder is the one that git made that time, with
    /// nothing of the work in it yet (it comes at steps 10 and 11): it is
    /// made again. Anything else there is not the engine's, and stays.
    async fn step_worktree(&self, f: &Finishing, again: bool) -> Result<(), EngineError> {
        let id = &f.workspace.workspace_id;
        let folder = self.worktree_folder(id)?;
        let main = Path::new(&f.project.main_path);
        let (tools, env) = (self.tools()?, self.project_env(&f.project)?);
        let line = self.line(&f.project.project_id);
        let _turn = line.lock().await;
        if again && self.own_git_folder(main, &folder, &env).await?.is_some() {
            self.drop_worktree(id, main, &folder, &env).await?;
        } else if tokio::fs::symlink_metadata(&folder).await.is_ok() {
            return Err(failed(ErrorCode::FailedPrecondition, FOLDER_THERE));
        }
        // A worktree that git wrote down for a folder that is gone.
        run(&tools.git, &["worktree", "prune"], main, &env, TOOL_TIMEOUT)
            .await?
            .ok("git worktree prune")?;
        tokio::fs::create_dir_all(self.paths().workspaces())
            .await
            .map_err(|error| EngineError::internal("the folder of the workspaces", error))?;
        let folder_text = folder.to_string_lossy();
        let added = run(
            &tools.git,
            &["worktree", "add", folder_text.as_ref(), &f.manifest.branch],
            main,
            &env,
            TOOL_TIMEOUT,
        )
        .await?;
        if !added.success() && (added.stderr.contains("already checked out") || added.stderr.contains("already used by worktree")) {
            return Err(failed(ErrorCode::FailedPrecondition, CHECKED_OUT));
        }
        added.ok("git worktree add")?;
        Ok(())
    }

    /// Step 10: checkpoint `checkpoint_n` with the commit of its row, which
    /// must be the manifest's.
    async fn step_checkout(&self, f: &Finishing) -> Result<(), EngineError> {
        let id = &f.workspace.workspace_id;
        let n = f.manifest.checkpoint_n;
        let commit = self.store(|s| s.checkpoint(id, n))?.map(|row| row.commit_id);
        if commit.as_deref() != Some(f.manifest.checkpoint_commit.as_str()) {
            return Err(damaged(format!(
                "the checkpoint {n} of rows.json is {commit:?}, the manifest names {}",
                f.manifest.checkpoint_commit
            )));
        }
        let (tools, env) = (self.tools()?, self.project_env(&f.project)?);
        let main = Path::new(&f.project.main_path);
        let commit = &f.manifest.checkpoint_commit;
        // The checkout moves the branch to the `HEAD` of the checkpoint:
        // only forward (CONTRACTS-6.md 7.5 step 1). A commit that is gone
        // is the checkout's to say.
        if let Some(head_then) = checkpoint::head_of(tools, main, &env, n, commit).await? {
            let branch = format!("refs/heads/{}", f.manifest.branch);
            let known = run(
                &tools.git,
                &["merge-base", "--is-ancestor", &branch, &head_then],
                main,
                &env,
                TOOL_TIMEOUT,
            )
            .await?;
            if known.status == Some(1) {
                return Err(failed(ErrorCode::FailedPrecondition, BRANCH_AHEAD));
            }
            known.ok("git merge-base --is-ancestor")?;
        }
        checkpoint::checkout(tools, &self.worktree_folder(id)?, &env, n, commit).await
    }

    /// Step 11, with the settings of the project now.
    async fn step_files(&self, f: &mut Finishing) -> Result<(), EngineError> {
        let id = f.workspace.workspace_id.clone();
        let folder = self.worktree_folder(&id)?;
        let project = self.refresh_project(self.project(&f.project.project_id)?).await?;
        let main = Path::new(&project.main_path).to_path_buf();
        let mut entries = project.settings.shared_folders.clone();
        // An outer folder before the ones in it.
        entries.sort();
        let (unpacked, kept) = (f.folder.join(UNPACKED), f.folder.join(KEPT_SHARED));
        let (into, from_main, listed) = (folder.clone(), main.clone(), entries.clone());
        blocking(move || {
            // The bytes that the owner had take the place of those of the
            // checkout, which the checkpoint still holds.
            moves::move_into(&unpacked.join(WORKTREE_PACK), &into, Conflict::Replace).map_err(moved)?;
            place_shared(&unpacked, &from_main, &kept, &listed)
        })
        .await?;
        copy_step(self, &project, &folder, false).await?;
        let (tools, env) = (self.tools()?, self.project_env(&project)?);
        let tracked = git::tracked(tools, &folder, &env).await?;
        let exclude = git::common_dir(tools, &main, &env).await?.join("info/exclude");
        blocking(move || {
            for entry in &entries {
                shared::link_shared(&main, &folder, entry, &tracked, &exclude)?;
            }
            shared::make_context(&folder, &exclude)
        })
        .await?;
        let start = crate::ports::port_block_start(self.paths())?;
        f.workspace.port_base = self.store(|s| s.take_port_block_from(&id, start))?;
        Ok(())
    }

    /// Step 14. The row `READY`, the move row `finished` and the intent
    /// closed are one call of the store, under its lock: no reader sees one
    /// without the others. `READY` comes first because a move row that is
    /// finished is never gone on with (card E809a: a resend answers the row
    /// as it is, a start closes the intent), so it is written only when the
    /// row is `READY`. When the end of the move row fails, the row goes back
    /// to `MOVING`, and the finish goes on from step 14. A stop between the
    /// two writes leaves a `READY` workspace with an open move, which the
    /// cancel of the target refuses (it would remove `old-copy/` and
    /// `kept-shared/`). The folder of the move goes after that, except what
    /// the owner keeps; a folder that stays is logged.
    async fn step_end(&self, f: &mut Finishing) -> Result<pb::Workspace, EngineError> {
        let mut ready = f.workspace.clone();
        ready.state = WorkspaceState::Ready as i32;
        ready.step = WorkspaceStep::Unspecified as i32;
        ready.error = None;
        ready.move_id.clear();
        // What a `MOVED` row held: it is here now.
        ready.moved_to_host_id.clear();
        ready.moved_ms = 0;
        let (moving, move_id, intent) = (&f.workspace, &f.row.move_id, &f.intent_id);
        self.store(|s| {
            s.update_workspace(&ready)?;
            if let Err(error) = s.end_move(move_id, MoveRowState::Finished, now_ms()) {
                s.update_workspace(moving)?;
                return Err(error);
            }
            if let Err(error) = s.close_intent(intent, now_ms()) {
                tracing::error!(%error, %move_id, "the intent of a finished move could not be closed: the next start closes it");
            }
            Ok(())
        })?;
        f.workspace = ready;
        let (workspace, move_id) = (&f.workspace, &f.row.move_id);
        self.publish_workspace(workspace);
        let folder = f.folder.clone();
        if let Err(error) = blocking(move || clear_move_folder(&folder)).await {
            tracing::warn!(%error, %move_id, "the folder of a finished move could not be removed: it stays");
        }
        tracing::info!(%move_id, workspace = %workspace.workspace_id, "a move finished here: the workspace is ready");
        Ok(workspace.clone())
    }
}

/// Step 7 in the repository of `main`: the branch made at `head` when it is
/// missing, or moved there with `git update-ref <branch> <head> <old>` when
/// its tip `<old>` is an ancestor of `head` and no worktree has it checked
/// out (git refuses the write when the branch moved after it was read). A
/// branch that moved since step 4 to a commit that `head` does not hold is
/// refused and never written over. Then
/// `refs/bastion/move/<move_id>/head` is removed. Can run again.
async fn move_branch(tools: &Tools, main: &Path, env: &git::Env, branch: &str, head: &str, move_id: &str) -> Result<(), EngineError> {
    let name = format!("refs/heads/{branch}");
    match git::commit_of(tools, main, &name, env).await? {
        Some(old) if old == head => {}
        Some(old) => {
            let known = run(&tools.git, &["merge-base", "--is-ancestor", &old, head], main, env, TOOL_TIMEOUT).await?;
            if known.status == Some(1) {
                return Err(failed(
                    ErrorCode::FailedPrecondition,
                    format!("{BRANCH_ON_HOST}{branch}{BRANCH_HAS_MORE}"),
                ));
            }
            known.ok("git merge-base --is-ancestor")?;
            // `update-ref` would move it under a worktree that has it (a new
            // workspace may have taken the name after a failed step 7).
            let listed = git::worktree_list(tools, main, env).await?;
            if listed.lines().any(|line| line.strip_prefix("branch ") == Some(name.as_str())) {
                return Err(failed(ErrorCode::FailedPrecondition, CHECKED_OUT));
            }
            run(
                &tools.git,
                &["update-ref", "--no-deref", &name, head, &old],
                main,
                env,
                TOOL_TIMEOUT,
            )
            .await?
            .ok("git update-ref")?;
        }
        // An empty old value: git makes the branch only when it is missing.
        None => {
            run(&tools.git, &["update-ref", "--no-deref", &name, head, ""], main, env, TOOL_TIMEOUT)
                .await?
                .ok("git update-ref")?;
        }
    }
    let moved_head = format!("refs/bastion/move/{move_id}/head");
    run(
        &tools.git,
        &["update-ref", "--no-deref", "-d", &moved_head],
        main,
        env,
        TOOL_TIMEOUT,
    )
    .await?
    .ok("git update-ref -d")?;
    Ok(())
}

/// The names that a moved workspace can take, in their order: the name of
/// the manifest, then `<city>-<n>` for each `n` after its own, up to
/// `NAME_SUFFIX_MAX` (CONTRACTS-2.md 6.2).
fn name_candidates(name: &str) -> impl Iterator<Item = String> {
    let numbered = name.rsplit_once('-').and_then(|(city, n)| {
        let n = n.parse::<u32>().ok().filter(|_| !n.starts_with(['0', '+']))?;
        (2..=NAME_SUFFIX_MAX).contains(&n).then(|| (city.to_string(), n))
    });
    let (city, first) = numbered.unwrap_or_else(|| (name.to_string(), 1));
    std::iter::once(name.to_string()).chain((first + 1..=NAME_SUFFIX_MAX).map(move |n| format!("{city}-{n}")))
}

/// The name of step 8: the first candidate (`name_candidates` of `wanted`)
/// that no other workspace of the project here has now, and that the
/// project never used, unless it is `wanted` itself or the name the row has
/// already (a step 8 that runs again keeps the name it chose). `None`: none
/// is free.
fn moved_name(s: &Store, workspace: &pb::Workspace, wanted: &str) -> Result<Option<String>, StoreError> {
    let others: HashSet<String> = s
        .workspaces_of(&workspace.project_id)?
        .into_iter()
        .filter(|other| other.workspace_id != workspace.workspace_id)
        .map(|other| other.name)
        .collect();
    for candidate in name_candidates(wanted) {
        if others.contains(&candidate) {
            continue;
        }
        if candidate == wanted || candidate == workspace.name || !s.name_used(&workspace.project_id, &candidate)? {
            return Ok(Some(candidate));
        }
    }
    Ok(None)
}

/// A chat row of `rows.json`, in place of the row with its ID (one of this
/// workspace, step 2 checked it), with no `chat_turn` and no `chat_prompt`
/// row: step 12 makes them from the journal.
fn write_chat(s: &Store, chat: &MoveChatRow) -> Result<(), StoreError> {
    let row = ChatRow {
        chat_id: chat.chat_id.clone(),
        workspace_id: chat.workspace_id.clone(),
        agent: chat.agent.clone(),
        account: chat.account.clone(),
        title: chat.title.clone(),
        model: chat.model.clone(),
        effort: chat.effort.clone(),
        native_session_id: chat.native_session_id.clone(),
        last_seq: chat.last_seq,
        cuts: chat.cuts,
        created_ms: chat.created_ms,
        active_ms: chat.active_ms,
    };
    if s.chat(&chat.chat_id)?.is_some() {
        s.update_chat(&row)?;
        s.set_chat_capabilities(&chat.chat_id, &chat.capabilities)?;
        if !chat.parent_chat_id.is_empty() {
            s.set_parent_chat_id(&chat.chat_id, &chat.parent_chat_id)?;
        }
    } else {
        s.insert_chat_with(&row, &chat.parent_chat_id, &chat.capabilities)?;
    }
    s.delete_chat_turns(&chat.chat_id)?;
    // Every prompt: each place is at or after the start of segment 0.
    s.delete_chat_prompts_from(&chat.chat_id, 0, 0)?;
    Ok(())
}

/// A checkpoint row of `rows.json`. One with the same number here stays as
/// it is: never the row of step 6 is written over.
fn write_checkpoint(s: &Store, row: &CheckpointRow) -> Result<(), StoreError> {
    match s.checkpoint(&row.workspace_id, row.n)? {
        None => s.insert_checkpoint(row),
        Some(here) if here == *row => Ok(()),
        Some(here) => {
            tracing::warn!(n = row.n, kind = ?here.kind, "a checkpoint row of this host has the number of another row of the package: the row of this host stays");
            Ok(())
        }
    }
}

fn checkpoint_row(row: &MoveCheckpointRow) -> Result<CheckpointRow, EngineError> {
    let kind = pb::CheckpointKind::try_from(row.kind)
        .ok()
        .filter(|kind| *kind != pb::CheckpointKind::Unspecified)
        .ok_or_else(|| damaged(format!("the checkpoint {} of rows.json has the kind {}", row.n, row.kind)))?;
    Ok(CheckpointRow {
        workspace_id: row.workspace_id.clone(),
        n: row.n,
        commit_id: row.commit_id.clone(),
        head_id: row.head_id.clone(),
        branch: row.branch.clone(),
        kind,
        turn_id: row.turn_id.clone(),
        created_ms: row.created_ms,
        skipped: row
            .skipped
            .iter()
            .map(|skipped| pb::SkippedFile {
                path: skipped.path.clone(),
                bytes: skipped.bytes,
            })
            .collect(),
    })
}

/// Step 11, the shared folders of the package (`unpacked/shared.pack/`):
/// each entry of the project's shared folders that it holds goes into
/// `<main>/<entry>` when that is missing or an empty folder reached through
/// folders, else into `kept/<entry>`; whatever else it holds goes into
/// `kept/` too. Never into a folder that other workspaces of this host use.
/// Each entry is chosen by a rename into `unpacked/to-main/` first, and
/// looked at again before it goes into the main folder.
fn place_shared(unpacked: &Path, main: &Path, kept: &Path, entries: &[String]) -> Result<(), EngineError> {
    let (pack, to_main) = (unpacked.join(SHARED_PACK), unpacked.join(TO_MAIN));
    let disk = |what: &'static str| move |error: std::io::Error| EngineError::internal(what, error);
    for entry in entries {
        let from = pack.join(entry);
        let folder = moves::stays_inside(&pack, Path::new(entry)) && std::fs::symlink_metadata(&from).is_ok_and(|meta| meta.is_dir());
        if folder && free_in_main(main, entry) {
            let to = to_main.join(entry);
            if let Some(parent) = to.parent() {
                std::fs::create_dir_all(parent).map_err(disk("make the folder of a shared folder"))?;
            }
            std::fs::rename(&from, &to).map_err(disk("choose the place of a shared folder"))?;
        }
    }
    for entry in entries {
        let chosen = to_main.join(entry);
        if std::fs::symlink_metadata(&chosen).is_err() {
            continue;
        }
        // Again: other workspaces may have filled it since the choice (a
        // step that runs again after a stop). An empty folder there goes
        // first, so the move is one rename on one disk.
        let place = main.join(entry);
        if !free_in_main(main, entry) {
            moves::move_into(&chosen, &kept.join(entry), Conflict::Beside).map_err(moved)?;
            continue;
        }
        match std::fs::remove_dir(&place) {
            Err(error) if error.kind() != std::io::ErrorKind::NotFound => return Err(disk("empty the place of a shared folder")(error)),
            _ => {}
        }
        moves::move_into(&chosen, &place, Conflict::Beside).map_err(moved)?;
    }
    // The folders that held the entries, empty now.
    moves::remove_empty_tree(&to_main);
    moves::remove_empty_tree(&pack);
    moves::move_into(&pack, kept, Conflict::Beside).map_err(moved)
}

/// True when `<main>/<entry>` is missing or an empty folder, and every part
/// above it that exists is a folder, not a link.
fn free_in_main(main: &Path, entry: &str) -> bool {
    let mut place = main.to_path_buf();
    for part in entry.split('/') {
        place.push(part);
        match std::fs::symlink_metadata(&place) {
            Ok(meta) if meta.is_dir() => {}
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => return true,
            _ => return false,
        }
    }
    std::fs::read_dir(&place).is_ok_and(|mut inside| inside.next().is_none())
}

/// Step 14 on the disk: `state/moves/<move_id>/` without `old-copy/` and
/// `kept-shared/`, which only the owner removes; the folder itself goes when
/// it kept nothing.
fn clear_move_folder(folder: &Path) -> Result<(), EngineError> {
    let disk = |error: std::io::Error| EngineError::internal("the folder of a finished move", error);
    let entries = match std::fs::read_dir(folder) {
        Ok(entries) => entries,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(()),
        Err(error) => return Err(disk(error)),
    };
    let mut kept = false;
    for entry in entries {
        let entry = entry.map_err(disk)?;
        let name = entry.file_name();
        if name == OLD_COPY || name == KEPT_SHARED {
            kept = true;
            continue;
        }
        if entry.file_type().map_err(disk)?.is_dir() {
            remove_folder(&entry.path()).map_err(disk)?;
        } else {
            std::fs::remove_file(entry.path()).map_err(disk)?;
        }
    }
    if !kept {
        std::fs::remove_dir(folder).map_err(disk)?;
    }
    Ok(())
}

/// The worlds of the acceptance tests, for the tests below that need whole
/// engines and a real move.
#[cfg(test)]
#[allow(clippy::duplicate_mod)]
#[path = "../tests/common/mod.rs"]
mod common;

#[cfg(test)]
mod tests {
    use std::path::PathBuf;

    use bastion_protocol::ids::new_id;
    use bastion_store::{ChatPromptRow, ChatTurnRow, MoveRow, MoveSide, ProjectRow};

    use super::common::archive_world::status;
    use super::common::codex_world::notices;
    use super::common::engine_world::{EngineWorld, PATIENCE};
    use super::common::move_world::{
        PERSONAL, Two, begin, carry, head_of, host_id, in_finish, intents, move_folder, move_rows, ok, prepare, preview, refused, settled,
    };
    use super::common::{git, git_env, repo, tools, write};
    use super::*;
    use crate::engine::MOVE_IN;
    use crate::move_package::{MoveRows, MoveWorkspaceRow};
    use bastion_term::registry::Upper;

    // ------------------------------------------------------------ step 7

    fn commit_in(main: &Path, name: &str) -> Option<String> {
        let output = std::process::Command::new("git")
            .args(["rev-parse", "-q", "--verify", &format!("{name}^{{commit}}")])
            .current_dir(main)
            .envs(git_env())
            .output()
            .expect("git runs");
        output
            .status
            .success()
            .then(|| String::from_utf8_lossy(&output.stdout).trim().to_string())
    }

    fn commit_file(main: &Path, name: &str) -> String {
        write(&main.join(name), &format!("{name}\n"));
        git(main, &["add", name]);
        git(main, &["commit", "-q", "-m", name]);
        git(main, &["rev-parse", "HEAD"]).trim().to_string()
    }

    /// 7.8 step 7: a missing branch is made at the head; a branch whose tip
    /// is an ancestor of the head is moved with its old value; one that
    /// moved meanwhile to a commit the head does not hold is refused and
    /// stays. Each time the move ref goes, and each can run again.
    #[tokio::test]
    async fn e809b_branch_made_or_moved() {
        let dir = tempfile::tempdir().expect("temp dir");
        let top = std::fs::canonicalize(dir.path()).expect("resolve");
        let main = top.join("main");
        repo(&main);
        let (tools, env) = (tools(&top, "exit 0"), git_env());
        let first = git(&main, &["rev-parse", "HEAD"]).trim().to_string();
        let head = commit_file(&main, "head.txt");
        let move_id = new_id();
        let moved_ref = format!("refs/bastion/move/{move_id}/head");

        git(&main, &["update-ref", &moved_ref, &head]);
        move_branch(&tools, &main, &env, "pw-new", &head, &move_id).await.expect("made");
        assert_eq!(commit_in(&main, "refs/heads/pw-new").as_deref(), Some(head.as_str()));
        assert_eq!(commit_in(&main, &moved_ref), None, "the move ref is gone");
        move_branch(&tools, &main, &env, "pw-new", &head, &move_id)
            .await
            .expect("again: nothing to do");
        assert_eq!(commit_in(&main, "refs/heads/pw-new").as_deref(), Some(head.as_str()));

        git(&main, &["branch", "pw-old", &first]);
        git(&main, &["update-ref", &moved_ref, &head]);
        move_branch(&tools, &main, &env, "pw-old", &head, &move_id).await.expect("moved");
        assert_eq!(commit_in(&main, "refs/heads/pw-old").as_deref(), Some(head.as_str()));
        assert_eq!(commit_in(&main, &moved_ref), None);

        // After step 4 passed, the branch got a commit of its own here.
        git(&main, &["checkout", "-q", "-b", "pw-side", &first]);
        let side = commit_file(&main, "side.txt");
        git(&main, &["checkout", "-q", "main"]);
        let error = move_branch(&tools, &main, &env, "pw-side", &head, &move_id)
            .await
            .expect_err("refused");
        assert_eq!(error.code, ErrorCode::FailedPrecondition);
        assert_eq!(
            error.message,
            "the branch pw-side on this host has commits that the moved workspace does not have"
        );
        assert_eq!(commit_in(&main, "refs/heads/pw-side"), Some(side), "never written over");

        // A workspace made here after a failed step 7 took the name: its
        // branch is an ancestor of the head, and checked out in its folder.
        let other = top.join("other");
        git(
            &main,
            &["worktree", "add", "-q", "-b", "pw-taken", other.to_str().expect("utf-8"), &first],
        );
        let error = move_branch(&tools, &main, &env, "pw-taken", &head, &move_id)
            .await
            .expect_err("refused");
        assert_eq!((error.code, error.message.as_str()), (ErrorCode::FailedPrecondition, CHECKED_OUT));
        assert_eq!(commit_in(&main, "refs/heads/pw-taken"), Some(first), "never moved under a worktree");
    }

    /// The lead's finding 4: the check that a branch is checked out reads
    /// the whole worktree list. Here the main folder has the branch, and
    /// worktrees with long paths push the list past `TOOL_OUTPUT_MAX_BYTES`;
    /// the old check kept only the end of the list, missed the main
    /// folder's entry, and moved the branch under it.
    #[tokio::test]
    async fn fix_agents_engine_a_branch_checked_out_early_in_a_long_list_is_not_moved() {
        let dir = tempfile::tempdir().expect("temp dir");
        let top = std::fs::canonicalize(dir.path()).expect("resolve");
        let main = top.join("main");
        repo(&main);
        let (tools, env) = (tools(&top, "exit 0"), git_env());
        let first = git(&main, &["rev-parse", "HEAD"]).trim().to_string();
        git(&main, &["checkout", "-q", "-b", "pw-here"]);
        let head = commit_file(&main, "head.txt");
        git(&main, &["reset", "-q", "--hard", &first]);
        let long = "x".repeat(200);
        let mut listed = 0;
        let mut n = 0;
        while listed <= bastion_core::limits::TOOL_OUTPUT_MAX_BYTES {
            let folder = top.join(format!("{long}/{long}/{long}/w{n}"));
            git(
                &main,
                &[
                    "worktree",
                    "add",
                    "-q",
                    "--no-checkout",
                    "--detach",
                    folder.to_str().expect("utf-8"),
                    &first,
                ],
            );
            listed = git(&main, &["worktree", "list", "--porcelain"]).len();
            n += 1;
        }
        let move_id = new_id();
        let error = move_branch(&tools, &main, &env, "pw-here", &head, &move_id)
            .await
            .expect_err("refused");
        assert_eq!((error.code, error.message.as_str()), (ErrorCode::FailedPrecondition, CHECKED_OUT));
        assert_eq!(
            commit_in(&main, "refs/heads/pw-here"),
            Some(first),
            "never moved under the main folder"
        );
    }

    // ------------------------------------------------------------ step 8

    #[test]
    fn e809b_name_candidates_after_own_number() {
        let all: Vec<String> = name_candidates("lisbon").collect();
        assert_eq!(&all[..3], ["lisbon", "lisbon-2", "lisbon-3"]);
        assert_eq!(all.last().map(String::as_str), Some("lisbon-99"));
        assert_eq!(all.len(), NAME_SUFFIX_MAX as usize);
        let next: Vec<String> = name_candidates("lisbon-7").take(3).collect();
        assert_eq!(next, ["lisbon-7", "lisbon-8", "lisbon-9"]);
        assert_eq!(name_candidates("lisbon-99").collect::<Vec<_>>(), ["lisbon-99"]);
    }

    /// A workspace row as step 5 writes it, of `project`, named `name`, in
    /// `MOVING`, and what steps 6 to 14 share for it: no chat and no
    /// checkpoint in `rows.json` yet.
    fn finishing(w: &EngineWorld, project: &ProjectRow, name: &str) -> Finishing {
        let (id, move_id) = (new_id(), new_id());
        let workspace = pb::Workspace {
            workspace_id: id.clone(),
            project_id: project.project_id.clone(),
            name: name.to_string(),
            branch: format!("pw-{name}"),
            start_ref: "main".to_string(),
            state: WorkspaceState::Moving as i32,
            step: WorkspaceStep::MoveIn as i32,
            move_id: move_id.clone(),
            created_ms: 1_000,
            ..Default::default()
        };
        let store = w.store.lock().expect("lock");
        store.insert_workspace(&workspace).expect("the row of step 5");
        let intent_id = store.open_intent(MOVE_IN, &id, 5_000).expect("the intent");
        Finishing {
            row: MoveRow {
                move_id: move_id.clone(),
                workspace_id: id.clone(),
                side: MoveSide::In,
                manifest: Vec::new(),
                include_shared: Vec::new(),
                target_host_id: String::new(),
                organization_id: String::new(),
                project_id: String::new(),
                state: MoveRowState::Open,
                created_ms: 1_000,
                done_ms: None,
            },
            manifest: pb::MoveManifest {
                move_id: move_id.clone(),
                workspace_id: id.clone(),
                name: name.to_string(),
                branch: format!("pw-{name}"),
                start_ref: "main".to_string(),
                ..Default::default()
            },
            intent_id,
            folder: PathBuf::from("/nonexistent"),
            rows: MoveRows {
                version: 1,
                workspace: MoveWorkspaceRow {
                    name: name.to_string(),
                    branch: format!("pw-{name}"),
                    start_ref: "main".to_string(),
                    created_ms: 1_000,
                    checkpoint_seq: 0,
                },
                chats: Vec::new(),
                checkpoints: Vec::new(),
            },
            project: project.clone(),
            workspace,
            old_copy: false,
            head: String::new(),
        }
    }

    fn stored(w: &EngineWorld, workspace_id: &str) -> pb::Workspace {
        w.store
            .lock()
            .expect("lock")
            .workspace(workspace_id)
            .expect("read")
            .expect("the row")
    }

    /// 7.8 step 8, CONTRACTS-2.md 6.2: another workspace of the project here
    /// has the name, and the project used the next one before: the moved
    /// workspace takes the next free `-<n>`, and `used_name` gets it. Step 8
    /// that runs again keeps that name. A name that nobody has stays.
    #[tokio::test(flavor = "multi_thread")]
    async fn e809b_name_taken_on_the_target() {
        let w = EngineWorld::new("exit 0").await;
        let project = w.project("alpha", "").await;
        let row = w.row(&project.project_id);
        {
            let store = w.store.lock().expect("lock");
            let other = pb::Workspace {
                workspace_id: new_id(),
                project_id: project.project_id.clone(),
                name: "lisbon".into(),
                branch: "pw-lisbon".into(),
                state: WorkspaceState::Ready as i32,
                created_ms: 500,
                ..Default::default()
            };
            store.insert_workspace(&other).expect("another workspace");
            store.use_name(&project.project_id, "lisbon").expect("used");
            store.use_name(&project.project_id, "lisbon-2").expect("used before");
        }
        let mut moved = finishing(&w, &row, "lisbon");
        let id = moved.workspace.workspace_id.clone();
        w.engine.step_rows(&mut moved).expect("step 8");
        assert_eq!(moved.workspace.name, "lisbon-3");
        assert_eq!(stored(&w, &id).name, "lisbon-3");
        assert_eq!(stored(&w, &id).branch, "pw-lisbon", "the branch does not change");
        assert!(
            w.store
                .lock()
                .expect("lock")
                .name_used(&project.project_id, "lisbon-3")
                .expect("read")
        );
        w.engine.step_rows(&mut moved).expect("step 8 again");
        assert_eq!(stored(&w, &id).name, "lisbon-3", "the name it chose");

        let mut free = finishing(&w, &row, "porto");
        w.engine.step_rows(&mut free).expect("step 8");
        assert_eq!(stored(&w, &free.workspace.workspace_id).name, "porto");
        assert!(w.store.lock().expect("lock").name_used(&project.project_id, "porto").expect("read"));
    }

    fn chat(workspace_id: &str, title: &str, parent: &str) -> MoveChatRow {
        MoveChatRow {
            chat_id: new_id(),
            workspace_id: workspace_id.to_string(),
            agent: "claude".to_string(),
            account: "a".to_string(),
            title: title.to_string(),
            model: String::new(),
            effort: String::new(),
            native_session_id: String::new(),
            last_seq: 9,
            cuts: 1,
            created_ms: 1_000,
            active_ms: 2_000,
            capabilities: vec!["images".to_string()],
            parent_chat_id: parent.to_string(),
        }
    }

    fn checkpoint(workspace_id: &str, n: u32, commit: char, kind: pb::CheckpointKind) -> CheckpointRow {
        CheckpointRow {
            workspace_id: workspace_id.to_string(),
            n,
            commit_id: commit.to_string().repeat(40),
            head_id: "b".repeat(40),
            branch: "pw-lisbon".to_string(),
            kind,
            turn_id: String::new(),
            created_ms: 1_000,
            skipped: vec![pb::SkippedFile {
                path: "big.bin".into(),
                bytes: 7,
            }],
        }
    }

    fn package_row(row: &CheckpointRow) -> MoveCheckpointRow {
        MoveCheckpointRow {
            workspace_id: row.workspace_id.clone(),
            n: row.n,
            commit_id: row.commit_id.clone(),
            head_id: row.head_id.clone(),
            branch: row.branch.clone(),
            kind: row.kind as i32,
            turn_id: row.turn_id.clone(),
            created_ms: row.created_ms,
            skipped: row
                .skipped
                .iter()
                .map(|skipped| crate::move_package::MoveSkipped {
                    path: skipped.path.clone(),
                    bytes: skipped.bytes,
                })
                .collect(),
        }
    }

    /// 7.8 step 8: a chat row here with the ID of a moved chat (as a send
    /// back finds it) takes the columns of `rows.json`, and its `chat_turn`
    /// and `chat_prompt` rows go (step 12 makes them from the journal); a
    /// new chat keeps its parent and capabilities; the checkpoint rows of
    /// the package are written and the row of step 6 is never written over;
    /// `checkpoint_seq` is the highest number; the allowances are NULL.
    /// Step 8 that runs again changes nothing more.
    #[tokio::test(flavor = "multi_thread")]
    async fn e809b_step_8_replaces_chat_rows_and_drops_turns() {
        let w = EngineWorld::new("exit 0").await;
        let project = w.project("alpha", "").await;
        let mut moved = finishing(&w, &w.row(&project.project_id), "lisbon");
        let id = moved.workspace.workspace_id.clone();
        let old = chat(&id, "on the source", "");
        let child = chat(&id, "a sub-chat", &old.chat_id);
        let step_6 = checkpoint(&id, 3, 'c', pb::CheckpointKind::BeforeMoveIn);
        {
            let store = w.store.lock().expect("lock");
            store
                .insert_chat(&ChatRow {
                    chat_id: old.chat_id.clone(),
                    workspace_id: id.clone(),
                    agent: "claude".into(),
                    account: "a".into(),
                    title: "here before".into(),
                    model: String::new(),
                    effort: String::new(),
                    native_session_id: String::new(),
                    last_seq: 3,
                    cuts: 0,
                    created_ms: 1_000,
                    active_ms: 1_500,
                })
                .expect("a chat of the old copy");
            store
                .insert_chat_turn(&ChatTurnRow {
                    chat_id: old.chat_id.clone(),
                    turn_no: 1,
                    turn_id: "turn-1".into(),
                    first_seq: 1,
                    segment: 0,
                    offset: 0,
                    decoder_version: 1,
                    decoder_state: String::new(),
                })
                .expect("a turn");
            store
                .insert_chat_prompt(&ChatPromptRow {
                    chat_id: old.chat_id.clone(),
                    prompt_id: "prompt-1".into(),
                    state: pb::PromptState::Delivered,
                    segment: 0,
                    offset: 40,
                    accepted_ms: 1_200,
                    author: String::new(),
                })
                .expect("a prompt");
            store.insert_checkpoint(&step_6).expect("the row of step 6");
            for kind in allowances() {
                store.set_config_ok(&id, kind, Some("allowed here")).expect("an allowance");
            }
        }
        let package = [
            checkpoint(&id, 1, 'd', pb::CheckpointKind::TurnEnd),
            checkpoint(&id, 2, 'e', pb::CheckpointKind::BeforeMove),
            // A package that names the number of step 6 never takes it.
            checkpoint(&id, 3, 'f', pb::CheckpointKind::TurnEnd),
        ];
        moved.rows.chats = vec![old.clone(), child.clone()];
        moved.rows.checkpoints = package.iter().map(package_row).collect();

        for run in ["step 8", "step 8 again"] {
            w.engine.step_rows(&mut moved).expect(run);
            let store = w.store.lock().expect("lock");
            let now = store.chat(&old.chat_id).expect("read").expect("the chat");
            assert_eq!(
                (now.title.as_str(), now.last_seq, now.cuts, now.active_ms),
                ("on the source", 9, 1, 2_000),
                "{run}"
            );
            assert_eq!(store.chat_capabilities(&old.chat_id).expect("read"), ["images"]);
            assert_eq!(store.newest_chat_turn(&old.chat_id).expect("read"), None, "{run}: no turn row");
            assert_eq!(
                store.chat_prompt(&old.chat_id, "prompt-1").expect("read"),
                None,
                "{run}: no prompt row"
            );
            assert!(store.chat(&child.chat_id).expect("read").is_some(), "{run}");
            assert_eq!(store.parent_chat_id(&child.chat_id).expect("read"), old.chat_id);
            let rows = store.checkpoints_of(&id, 100).expect("read");
            assert_eq!(rows, vec![step_6.clone(), package[1].clone(), package[0].clone()], "{run}");
            assert_eq!(store.checkpoint_seq(&id).expect("read"), 3);
            for kind in allowances() {
                assert_eq!(store.config_ok(&id, kind).expect("read"), None, "{run}: {kind:?}");
            }
        }
    }

    // ------------------------------------------------- a stop at each step

    /// A move of `workspace_id` opened on the target of `two`, every byte
    /// carried, with the shared folders `include_shared`. The manifest.
    async fn open_on_target(two: &Two, workspace_id: &str, include_shared: &[&str]) -> pb::MoveManifest {
        for folder in [".claude", ".codex"] {
            std::fs::create_dir_all(two.target.top.join("home").join(folder)).expect("an account folder");
        }
        let seen = ok("preview_move", preview(&two.source, workspace_id).await);
        let checked = ok("check only", begin(&two.target, &head_of(&seen), PERSONAL, "", true).await);
        assert!(checked.lacks.is_empty(), "{:?}", checked.lacks);
        let manifest = ok(
            "move_out_prepare",
            prepare(&two.source, workspace_id, &host_id(&two.target), include_shared, false).await,
        );
        let status = ok("move_in_begin", begin(&two.target, &manifest, PERSONAL, "", false).await);
        ok("carry", carry(&two.source, &two.target, &manifest, &status).await);
        manifest
    }

    /// Every path under `folder` whose name says that a file was put beside
    /// another one (`moves::Conflict::Beside`): a step that ran twice.
    fn kept_beside(folder: &Path) -> Vec<PathBuf> {
        let mut found = Vec::new();
        let mut folders = vec![folder.to_path_buf()];
        while let Some(here) = folders.pop() {
            for entry in std::fs::read_dir(&here).expect("read").flatten() {
                let path = entry.path();
                if path.to_string_lossy().contains(".bastion-kept-") {
                    found.push(path.clone());
                }
                if entry.file_type().expect("type").is_dir() {
                    folders.push(path);
                }
            }
        }
        found
    }

    /// Runs `move_in_finish` on `w` to the end of the work of `step`, where
    /// it stops for ever, as a kill there (`Engine::crash_point`); then that
    /// task is gone. The intent still names `step`.
    async fn stop_after(w: &EngineWorld, step: u32, move_id: &str, workspace_id: &str) {
        let engine = w.engine.clone();
        engine.crash_at(&format!("move_in:{step}"));
        let move_id = move_id.to_string();
        let finish = tokio::spawn(async move { engine.move_in_finish(pb::MoveInFinish { move_id }).await });
        tokio::time::timeout(PATIENCE, w.engine.crashed())
            .await
            .unwrap_or_else(|_| panic!("the finish never came to the end of step {step}"));
        finish.abort();
        assert!(finish.await.is_err_and(|error| error.is_cancelled()), "the task is gone");
        w.engine.crash_at("no point");
        let steps: Vec<u32> = intents(w)
            .into_iter()
            .filter(|(kind, subject, _)| kind == MOVE_IN && subject == workspace_id)
            .map(|(_, _, step)| step)
            .collect();
        assert_eq!(steps, [step], "the intent holds the step that stopped");
    }

    /// 7.8, 7.10: the engine is killed after the work of `step` and before
    /// the intent names the next step. At the next start the finish goes on
    /// by itself from `step`, which runs again: the workspace ends `READY`
    /// with its work, its shared folder in the main folder, one worktree,
    /// and nothing made twice.
    async fn killed_after(step: u32) {
        let mut two = Two::new().await;
        let project = two.source.project("alpha", r#"{"sharedFolders": ["data"]}"#).await;
        write(&two.source.main("alpha").join("data/shared.txt"), "shared\n");
        let workspace = two.source.workspace(&project.project_id).await;
        let id = workspace.workspace_id.clone();
        let from = two.source.folder(&id);
        write(&from.join("README.md"), "# test\n\nchanged on the source\n");
        write(&from.join("notes.txt"), "untracked on the source\n");
        write(&from.join(".context/plan.md"), "the plan\n");
        let before = status(&from);
        let manifest = open_on_target(&two, &id, &["data"]).await;
        stop_after(&two.target, step, &manifest.move_id, &id).await;
        two.target.restart(false).await;

        let there = settled(&two.target, &id, WorkspaceState::Ready).await;
        assert!(there.move_id.is_empty() && there.port_base != 0, "{there:?}");
        let to = two.target.folder(&id);
        assert_eq!(status(&to), before, "step {step}: the same work, not staged");
        let text = |path: &Path| std::fs::read_to_string(path).unwrap_or_else(|error| panic!("{}: {error}", path.display()));
        assert_eq!(text(&to.join("README.md")), "# test\n\nchanged on the source\n");
        assert_eq!(text(&to.join("notes.txt")), "untracked on the source\n");
        assert_eq!(text(&to.join(".context/plan.md")), "the plan\n");
        let main = two.target.main("alpha");
        assert_eq!(text(&main.join("data/shared.txt")), "shared\n");
        assert!(
            std::fs::symlink_metadata(to.join("data"))
                .expect("the link")
                .file_type()
                .is_symlink()
        );
        assert_eq!(kept_beside(&to), Vec::<PathBuf>::new(), "step {step}");
        assert_eq!(kept_beside(&main.join("data")), Vec::<PathBuf>::new(), "step {step}");
        let listed = git(&main, &["worktree", "list", "--porcelain"]);
        let worktree = format!("worktree {}", to.display());
        assert_eq!(listed.lines().filter(|line| *line == worktree).count(), 1, "{listed}");
        assert_eq!(
            commit_in(&main, &format!("refs/heads/{}", manifest.branch)),
            Some(manifest.head_commit.clone())
        );
        // The folder goes just after the row is `READY`.
        let deadline = std::time::Instant::now() + PATIENCE;
        while move_folder(&two.target, &manifest.move_id).exists() {
            assert!(std::time::Instant::now() < deadline, "step {step}: the folder of the move stays");
            tokio::time::sleep(std::time::Duration::from_millis(20)).await;
        }
        let row = move_rows(&two.target)
            .into_iter()
            .find(|row| row.move_id == manifest.move_id)
            .expect("the move");
        assert_eq!(row.state, MoveRowState::Finished);
        assert!(
            intents(&two.target)
                .iter()
                .all(|(kind, subject, _)| kind != MOVE_IN || *subject != id)
        );
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e809b_killed_after_step_7_goes_on() {
        killed_after(7).await;
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e809b_killed_after_step_8_goes_on() {
        killed_after(8).await;
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e809b_killed_after_step_9_goes_on() {
        killed_after(9).await;
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e809b_killed_after_step_10_goes_on() {
        killed_after(10).await;
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e809b_killed_after_step_11_goes_on() {
        killed_after(11).await;
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e809b_killed_after_step_12_goes_on() {
        killed_after(12).await;
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e809b_killed_after_step_13_goes_on() {
        killed_after(13).await;
    }

    // ---------------------------------------------- the lead's check (E809b)

    /// 7.8 step 8: a row here with the number of a row of the package and
    /// other content, which is not the row of step 6, is a damaged package:
    /// its ref (step 4) and the row would name two commits. Nothing is
    /// written.
    #[tokio::test(flavor = "multi_thread")]
    async fn e809b_step_8_refuses_another_checkpoint_here() {
        let w = EngineWorld::new("exit 0").await;
        let project = w.project("alpha", "").await;
        let mut moved = finishing(&w, &w.row(&project.project_id), "lisbon");
        let id = moved.workspace.workspace_id.clone();
        let here = checkpoint(&id, 1, 'c', pb::CheckpointKind::TurnEnd);
        w.store.lock().expect("lock").insert_checkpoint(&here).expect("a row here");
        moved.rows.checkpoints = vec![package_row(&checkpoint(&id, 1, 'd', pb::CheckpointKind::TurnEnd))];
        moved.rows.chats = vec![chat(&id, "a chat", "")];
        let error = w.engine.step_rows(&mut moved).expect_err("refused");
        assert_eq!((error.code, error.message.as_str()), (ErrorCode::FailedPrecondition, DAMAGED));
        let store = w.store.lock().expect("lock");
        assert_eq!(store.checkpoint(&id, 1).expect("read"), Some(here));
        assert_eq!(store.chat(&moved.rows.chats[0].chat_id).expect("read"), None, "nothing written");
    }

    /// 7.8 step 14: when the end of the move row fails, the row goes back to
    /// `MOVING` with its move, so the finish goes on from step 14; never a
    /// `READY` row with an open move.
    #[tokio::test(flavor = "multi_thread")]
    async fn e809b_step_14_back_to_moving_when_the_move_row_fails() {
        let w = EngineWorld::new("exit 0").await;
        let project = w.project("alpha", "").await;
        // The move has no row here: its end fails.
        let mut moved = finishing(&w, &w.row(&project.project_id), "lisbon");
        let id = moved.workspace.workspace_id.clone();
        w.engine.step_end(&mut moved).await.expect_err("the end of the move row fails");
        let now = stored(&w, &id);
        assert_eq!(now.state, WorkspaceState::Moving as i32, "{now:?}");
        assert_eq!(now.move_id, moved.row.move_id, "{now:?}");
        assert!(
            intents(&w).iter().any(|(kind, subject, _)| kind == MOVE_IN && *subject == id),
            "the intent stays: a resend goes on from step 14"
        );
    }

    /// 7.9, 10.2 (lead, check of E809b): a stop of step 14 between the row
    /// `READY` and the end of the move row leaves the move open; a cancel of
    /// it is refused and never removes `old-copy/` or `kept-shared/`.
    #[tokio::test(flavor = "multi_thread")]
    async fn e809b_cancel_refused_for_a_ready_workspace() {
        let w = EngineWorld::new("exit 0").await;
        let project = w.project("alpha", "").await;
        let moved = finishing(&w, &w.row(&project.project_id), "lisbon");
        let mut ready = moved.workspace.clone();
        ready.state = WorkspaceState::Ready as i32;
        ready.step = WorkspaceStep::Unspecified as i32;
        ready.move_id.clear();
        {
            let store = w.store.lock().expect("lock");
            store.update_workspace(&ready).expect("READY");
            store.insert_move(&moved.row).expect("the move row, still open");
            // The start closed the intent: the workspace is `READY`.
            store.close_intent(&moved.intent_id, 6_000).expect("closed");
        }
        let folder = move_folder(&w, &moved.row.move_id);
        write(&folder.join("kept-shared/data/shared.txt"), "kept\n");
        write(&folder.join("old-copy/top.log"), "old\n");

        let error = w.engine.move_cancel_in(&moved.row).await.expect_err("refused");
        assert_eq!(
            (error.code, error.message.as_str()),
            (ErrorCode::FailedPrecondition, crate::move_out_end::FINISHED)
        );
        assert!(folder.join("kept-shared/data/shared.txt").exists() && folder.join("old-copy/top.log").exists());
        let row = move_rows(&w)
            .into_iter()
            .find(|row| row.move_id == moved.row.move_id)
            .expect("the move");
        assert_eq!(row.state, MoveRowState::Open);
    }

    /// 7.8 step 11: a shared folder that a run chose for the main folder and
    /// that other workspaces filled before the move into it (a stop in
    /// between) goes to `kept-shared/` instead; an empty folder or nothing
    /// there takes it.
    #[test]
    fn e809b_shared_chosen_then_filled_goes_aside() {
        let dir = tempfile::tempdir().expect("temp dir");
        let top = std::fs::canonicalize(dir.path()).expect("resolve");
        let (unpacked, main, kept) = (top.join("unpacked"), top.join("main"), top.join("kept-shared"));
        write(&unpacked.join(TO_MAIN).join("data/shared.txt"), "from the package\n");
        write(&main.join("data/mine.txt"), "of another workspace\n");
        write(&unpacked.join(TO_MAIN).join("logs/a.txt"), "a log of the package\n");
        std::fs::create_dir_all(main.join("logs")).expect("an empty folder");
        write(&unpacked.join(TO_MAIN).join("cache/c.txt"), "a cache of the package\n");
        let entries = ["cache".to_string(), "data".to_string(), "logs".to_string()];
        place_shared(&unpacked, &main, &kept, &entries).expect("placed");

        let names = |folder: &Path| -> Vec<String> {
            let mut names: Vec<String> = std::fs::read_dir(folder)
                .expect("read")
                .map(|entry| entry.expect("entry").file_name().to_string_lossy().into_owned())
                .collect();
            names.sort();
            names
        };
        assert_eq!(names(&main.join("data")), ["mine.txt"], "the folder of the others is untouched");
        assert_eq!(
            std::fs::read_to_string(kept.join("data/shared.txt")).expect("kept aside"),
            "from the package\n"
        );
        assert_eq!(names(&main.join("logs")), ["a.txt"]);
        assert_eq!(names(&main.join("cache")), ["c.txt"]);
        assert_eq!(names(&kept), ["data"]);
    }

    /// 7.8 step 10, CONTRACTS-6.md 7.5 step 1 (lead, check of E809b): the
    /// checkout moves the branch to the `HEAD` of the checkpoint, so a
    /// branch that holds commits that this `HEAD` does not is refused with
    /// the text of a restore, and stays where it is.
    #[tokio::test(flavor = "multi_thread")]
    async fn e809b_step_10_refuses_a_branch_ahead_of_the_checkpoint() {
        use prost::Message;
        let two = Two::new().await;
        let project = two.source.project("alpha", "").await;
        let workspace = two.source.workspace(&project.project_id).await;
        let id = workspace.workspace_id.clone();
        write(&two.source.folder(&id).join("README.md"), "changed on the source\n");
        let mut manifest = open_on_target(&two, &id, &[]).await;
        stop_after(&two.target, 7, &manifest.move_id, &id).await;
        // A package whose branch is past the `HEAD` of its checkpoint.
        let main = two.target.main("alpha");
        let tree = format!("{}^{{tree}}", manifest.head_commit);
        let ahead = git(&main, &["commit-tree", &tree, "-p", &manifest.head_commit, "-m", "ahead"])
            .trim()
            .to_string();
        let branch = format!("refs/heads/{}", manifest.branch);
        git(&main, &["update-ref", &branch, &ahead]);
        manifest.head_commit = ahead.clone();
        two.target
            .store
            .lock()
            .expect("lock")
            .set_move_manifest(&manifest.move_id, &manifest.encode_to_vec())
            .expect("the manifest");

        let error = refused("the finish", in_finish(&two.target, &manifest.move_id).await);
        assert_eq!(
            (error.code, error.message.as_str()),
            (ErrorCode::FailedPrecondition as i32, BRANCH_AHEAD)
        );
        assert_eq!(commit_in(&main, &branch), Some(ahead), "the branch stays");
        let now = stored(&two.target, &id);
        assert!(now.state == WorkspaceState::Moving as i32 && now.error.is_some(), "{now:?}");
    }

    /// 7.8 steps 12 and 13 run again after a stop at their end, by a start
    /// (`restart`) or by a resend: the moved chat is a chat of the engine
    /// once, with one notice of a new session in its journal (8.5), and the
    /// workspace has one terminal, its Setup terminal.
    async fn chat_and_setup_after(step: u32, restart: bool) {
        let mut two = Two::new().await;
        let project = two.source.project("alpha", r#"{"setupCommand": "echo set up"}"#).await;
        let workspace = two.source.workspace(&project.project_id).await;
        let id = workspace.workspace_id.clone();
        // An OpenCode chat: its session does not travel (8.5).
        let chat_id = new_id();
        let row = ChatRow {
            chat_id: chat_id.clone(),
            workspace_id: id.clone(),
            agent: "opencode".into(),
            account: "a".into(),
            title: "a chat".into(),
            model: String::new(),
            effort: String::new(),
            native_session_id: String::new(),
            last_seq: 0,
            cuts: 0,
            created_ms: 1_000,
            active_ms: 1_000,
        };
        two.source.store.lock().expect("lock").insert_chat(&row).expect("a chat");
        let (source, target) = (
            bastion_core::Paths::new(two.source.top.join("root")),
            bastion_core::Paths::new(two.target.top.join("root")),
        );
        std::fs::create_dir_all(source.chat(&chat_id)).expect("its journal folder");
        write(&target.settings_file(), r#"{"agent_paths": {"opencode": "/bin/sh"}}"#);
        two.source.restart(true).await;
        two.target.restart(true).await;
        let manifest = open_on_target(&two, &id, &[]).await;
        assert_eq!(manifest.chat_ids, std::slice::from_ref(&chat_id));

        stop_after(&two.target, step, &manifest.move_id, &id).await;
        let there = if restart {
            two.target.restart(false).await;
            settled(&two.target, &id, WorkspaceState::Ready).await
        } else {
            ok("move_in_finish again", in_finish(&two.target, &manifest.move_id).await)
        };
        let what = format!("after step {step}, restart {restart}");
        assert_eq!(there.state, WorkspaceState::Ready as i32, "{what}");
        let listed = two.target.registry.subscribe_host().snapshot.chats;
        assert_eq!(listed.iter().filter(|chat| chat.chat_id == chat_id).count(), 1, "{what}");
        let mut watched = Upper::watch_session(&two.target.engine, chat_id.clone(), None, false)
            .await
            .expect("a chat of the running engine");
        let mut events = Vec::new();
        while let Some(event) = watched.replay.recv().await {
            events.push(event.expect("a stored event"));
        }
        let new_session = notices(&events)
            .into_iter()
            .filter(|notice| notice.text == crate::move_chats_in::NEW_SESSION)
            .count();
        assert_eq!(new_session, 1, "{what}: one notice");
        let stored_chat = two
            .target
            .store
            .lock()
            .expect("lock")
            .chat(&chat_id)
            .expect("read")
            .expect("the row");
        assert_eq!(stored_chat.cuts, 0, "{what}");
        assert!(!there.setup_terminal_id.is_empty(), "{what}");
        assert_eq!(
            two.target.registry.terminals_of(&id),
            std::slice::from_ref(&there.setup_terminal_id),
            "{what}"
        );
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e809b_chat_and_setup_after_a_kill_at_12() {
        chat_and_setup_after(12, true).await;
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e809b_chat_and_setup_after_a_kill_at_13() {
        chat_and_setup_after(13, true).await;
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e809b_chat_and_setup_resent_after_12() {
        chat_and_setup_after(12, false).await;
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e809b_chat_and_setup_resent_after_13() {
        chat_and_setup_after(13, false).await;
    }
}
