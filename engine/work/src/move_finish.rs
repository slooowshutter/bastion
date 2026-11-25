//! Card E809a. `move_in_finish` on the target, steps 1 to 5 (CONTRACTS-8.md
//! 7.8): the lacks again, the hashes, the unpack and `rows.json`, the
//! project, the refs and the branch check, the workspace row and its port;
//! then `move_build` (card E809b) for steps 6 to 14. And what a start of the
//! engine does with an intent `move_in` (7.10).
//!
//! The intent `move_in` (subject: the workspace ID of the manifest) holds
//! the step that began. A step before 5 that fails leaves the move open and
//! nothing else; from step 5 on a failure leaves the row `MOVING`, step
//! `MOVE_IN`, with `error` set. Each step can run again.
//!
//! The finish holds the line of the workspace (`archive_line`) around its
//! steps, as `move_cancel_in` does: a cancel never runs beside a finish, and
//! each reads the `move` row again under the line. The move has reached step
//! 5 when its workspace row here is `MOVING` with its `move_id`: an intent
//! at step 5 with no such row (a stop between the two writes) is a move
//! before step 5.

use std::collections::HashSet;
use std::fs::{DirBuilder, OpenOptions};
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt};
use std::path::{Path, PathBuf};
use std::sync::PoisonError;

use pitwall_core::EngineError;
use pitwall_core::limits::{CLONE_TIMEOUT, TOOL_TIMEOUT};
use pitwall_protocol::ids::is_valid_id;
use pitwall_protocol::pb;
use pitwall_protocol::pb::{ErrorCode, MoveLackKind, WorkspaceState, WorkspaceStep};
use pitwall_store::{ChatRow, IntentRow, MoveRow, MoveRowState, MoveSide, ProjectRow};
use prost::Message;

use crate::add_clone::clone_project;
use crate::add_open::{AddContext, check_main_folder, open_project};
use crate::checkpoint::git_fed;
use crate::engine::{Engine, MOVE_IN, failed, now_ms, organization_env};
use crate::move_chats_in::read_rows;
use crate::move_chats_out::session_id_ok;
use crate::move_in::{LackCall, Lacks, ProjectSource};
use crate::move_in_write::{NOT_OPEN, move_lock, remove_folder};
use crate::move_pack::{DAMAGED, PackKind, read_pack};
use crate::move_package::{CHATS_PACK, MoveRows, REPO_BUNDLE, ROWS_JSON, SHARED_PACK, WORKTREE_PACK, file_sha256};
use crate::tools::{Tools, run};

/// The texts of 7.8 that a client reads.
pub const NOT_COMPLETE: &str = "the package is not complete";
pub const DAMAGED_ON_THE_WAY: &str = "a file of the package was damaged on the way: it is sent again";
pub const ORIGIN_LACKS: &str = "origin lacks commits that the package needs: cancel, then move again with the whole history";
/// Followed by the branch and `BRANCH_HAS_MORE`.
pub const BRANCH_ON_HOST: &str = "the branch ";
pub const BRANCH_HAS_MORE: &str = " on this host has commits that the moved workspace does not have";

/// The step that writes the workspace row (7.8 step 5): from it on the move
/// cannot be cancelled here, and a failure is written to the row.
const ROW_STEP: u32 = 5;
/// The first step of `move_build` (card E809b).
const BUILD_STEP: u32 = 6;

/// `NOT_FOUND`: no move of the side `in` with this ID here.
const NO_MOVE: &str = "no move with this ID on this host";
/// Step 3 failed in git, `gh` or the disk. What they print can hold a path
/// of the host: it goes to the log only.
const PROJECT_FAILED: &str = "the project of the move could not be made on this host. The log of the engine has the cause.";
/// Step 4 failed in git or the disk, as `PROJECT_FAILED`.
const REFS_FAILED: &str = "git could not take the commits of the package. The log of the engine has the cause.";

/// The folder of the unpacked packs in the folder of a move (7.5, 10.2).
const UNPACKED: &str = "unpacked";
/// The packs of a package, each with its rule for links (7.5).
const PACKS: [(&str, PackKind); 3] = [
    (WORKTREE_PACK, PackKind::Worktree),
    (CHATS_PACK, PackKind::Chats),
    (SHARED_PACK, PackKind::Shared),
];
/// The files that every package holds (7.4); `shared.pack` only with
/// shared folders.
const REQUIRED: [&str; 4] = [REPO_BUNDLE, WORKTREE_PACK, CHATS_PACK, ROWS_JSON];
/// The agent entries whose chats carry their session files: the rule of a
/// session ID is theirs only (8.5, lead, check of E807a).
const SESSION_AGENTS: [&str; 2] = ["claude", "codex"];
/// What `git bundle verify` prints for a missing prerequisite (with
/// `LC_ALL=C`).
const LACKS_PREREQUISITES: &str = "lacks these prerequisite commits";

/// What the steps of `move_in_finish` share from step 6 on (cards E809b and
/// E809c). Made again from the store and the disk at each run, so a resend
/// or a start goes on from any step.
// Its fields are read by `move_build` (card E809b) once that card is built.
#[allow(dead_code)]
#[derive(Debug, Clone)]
pub(crate) struct Finishing {
    /// The row of the move (side `in`).
    pub row: MoveRow,
    /// Its manifest, decoded.
    pub manifest: pb::MoveManifest,
    /// The intent `move_in` of this run.
    pub intent_id: String,
    /// `state/moves/<move_id>/`.
    pub folder: PathBuf,
    /// `rows.json`, checked at step 2.
    pub rows: MoveRows,
    /// The project of step 3.
    pub project: ProjectRow,
    /// The workspace row of step 5 (`MOVING`, step `MOVE_IN`).
    pub workspace: pb::Workspace,
    /// The workspace was here as `MOVED` before step 5: step 6 keeps its old
    /// copy (7.11, card E809c).
    pub old_copy: bool,
    /// The commit of `refs/pitwall/move/<move_id>/head` (step 4).
    pub head: String,
}

/// A move of the side `in` that `move_in_finish` looked up.
enum Found {
    Open(MoveRow),
    /// A finished move: the workspace as it is.
    Finished(pb::Workspace),
}

/// `FAILED_PRECONDITION` `move_pack::DAMAGED`. The cause goes to the log
/// only: the package came from another host.
fn damaged(why: impl std::fmt::Display) -> EngineError {
    tracing::error!(%why, "a package of a move was refused");
    failed(ErrorCode::FailedPrecondition, DAMAGED)
}

/// An error of git, `gh` or the disk becomes `text` for the client, its
/// cause in the log. An error that says what the owner can do stays.
fn hidden(text: &'static str) -> impl Fn(EngineError) -> EngineError {
    move |error| match error.code {
        ErrorCode::ToolFailed | ErrorCode::Internal => {
            tracing::error!(%error, "a step of move_in_finish failed");
            failed(error.code, text)
        }
        _ => error,
    }
}

/// Disk work of a step on a blocking thread: a package can be gigabytes.
async fn blocking<T: Send + 'static>(work: impl FnOnce() -> Result<T, EngineError> + Send + 'static) -> Result<T, EngineError> {
    tokio::task::spawn_blocking(work)
        .await
        .map_err(|error| EngineError::internal("a step of move_in_finish", error))?
}

fn manifest_of(row: &MoveRow) -> Result<pb::MoveManifest, EngineError> {
    pb::MoveManifest::decode(row.manifest.as_slice()).map_err(|error| EngineError::internal("the manifest of a move", error))
}

fn disk(what: &'static str) -> impl Fn(std::io::Error) -> EngineError {
    move |error| EngineError::internal(what, error)
}

/// `NOT_COMPLETE` when a file of the manifest holds fewer bytes on the disk
/// than its size (7.6: `received` is that length, 0 for no file).
fn complete(folder: &Path, files: &[pb::MoveFile]) -> Result<(), EngineError> {
    for file in files {
        let received = match std::fs::symlink_metadata(folder.join(&file.name)) {
            Ok(meta) if meta.is_file() => meta.len(),
            Ok(_) => 0,
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => 0,
            Err(error) => return Err(disk("what arrived of a move")(error)),
        };
        if received < file.bytes {
            return Err(failed(ErrorCode::FailedPrecondition, NOT_COMPLETE));
        }
    }
    Ok(())
}

/// Step 1, the hashes: each file against its `sha256`. Each file that
/// differs is cut to 0 bytes, never removed (`received` is its length on the
/// disk), and the answer is `DAMAGED_ON_THE_WAY`; the others stay.
fn check_hashes(folder: &Path, files: &[pb::MoveFile]) -> Result<(), EngineError> {
    let mut cut = Vec::new();
    for file in files {
        let path = folder.join(&file.name);
        if file_sha256(&path)? == file.sha256 {
            continue;
        }
        let nofollow = rustix::fs::OFlags::NOFOLLOW.bits() as i32;
        OpenOptions::new()
            .write(true)
            .custom_flags(nofollow)
            .open(&path)
            .and_then(|opened| {
                opened.set_len(0)?;
                opened.sync_all()
            })
            .map_err(disk("cut a damaged file of a move"))?;
        cut.push(file.name.as_str());
    }
    if cut.is_empty() {
        return Ok(());
    }
    tracing::warn!(files = ?cut, "files of a move were damaged on the way: they are cut to 0 bytes and sent again");
    Err(failed(ErrorCode::FailedPrecondition, DAMAGED_ON_THE_WAY))
}

/// Step 2, the unpack: `unpacked/` of an earlier run removed and made again,
/// each pack of the manifest unpacked into `unpacked/<pack>/` by its rule
/// (7.5), then `rows.json` read. A package without one of the files that
/// every package holds is damaged.
fn unpack(folder: &Path, manifest: &pb::MoveManifest) -> Result<MoveRows, EngineError> {
    let listed = |name: &str| manifest.files.iter().any(|file| file.name == name);
    if let Some(missing) = REQUIRED.iter().find(|name| !listed(name)) {
        return Err(damaged(format!("the manifest names no {missing}")));
    }
    let unpacked = folder.join(UNPACKED);
    remove_folder(&unpacked).map_err(disk("remove the unpacked packs of an earlier run"))?;
    DirBuilder::new()
        .mode(0o700)
        .create(&unpacked)
        .map_err(disk("make the folder of the unpacked packs"))?;
    for (name, kind) in PACKS {
        if listed(name) {
            read_pack(kind, &folder.join(name), &unpacked.join(name), &[])?;
        }
    }
    read_rows(&folder.join(ROWS_JSON))
}

/// The checks of 7.8 step 2 of `rows` against the manifest and `here`, the
/// chat rows of this host, before any row or file is written: the workspace
/// row has the manifest's `name`, `branch` and `start_ref`; every chat
/// row and checkpoint row has the manifest's `workspace_id`; the chat IDs are
/// `manifest.chat_ids`, each once; each (agent, account) of a chat is in
/// `needs`; no chat ID is here in another workspace; a chat of `claude` or
/// `codex` has an empty `native_session_id` or one of its rule
/// (`session_id_ok`) that no chat of another workspace here has (without
/// case: the session files of an account share one folder). Every other
/// chat's `native_session_id` is cleared, never refused (8.5). The cause of
/// a refusal, for the log.
fn checked_rows(manifest: &pb::MoveManifest, mut rows: MoveRows, here: &[ChatRow]) -> Result<MoveRows, String> {
    let id = manifest.workspace_id.as_str();
    // Later steps use these values as checked: the manifest's are (7.7).
    let workspace = &rows.workspace;
    if (&workspace.name, &workspace.branch, &workspace.start_ref) != (&manifest.name, &manifest.branch, &manifest.start_ref) {
        return Err("the workspace row of rows.json is not the workspace of the manifest".to_string());
    }
    if let Some(chat) = rows.chats.iter().find(|chat| chat.workspace_id != id) {
        return Err(format!("the chat {} of rows.json is of another workspace", chat.chat_id));
    }
    if let Some(checkpoint) = rows.checkpoints.iter().find(|checkpoint| checkpoint.workspace_id != id) {
        return Err(format!("the checkpoint {} of rows.json is of another workspace", checkpoint.n));
    }
    let ids: HashSet<&str> = rows.chats.iter().map(|chat| chat.chat_id.as_str()).collect();
    let wanted: HashSet<&str> = manifest.chat_ids.iter().map(String::as_str).collect();
    if ids.len() != rows.chats.len() || ids != wanted {
        return Err("the chats of rows.json are not the chats of the manifest".to_string());
    }
    let needs: HashSet<(&str, &str)> = manifest
        .needs
        .iter()
        .map(|need| (need.agent_id.as_str(), need.account.as_str()))
        .collect();
    if let Some(chat) = rows
        .chats
        .iter()
        .find(|chat| !needs.contains(&(chat.agent.as_str(), chat.account.as_str())))
    {
        return Err(format!(
            "the chat {} has an agent and an account that the manifest does not need",
            chat.chat_id
        ));
    }
    let mut sessions = HashSet::new();
    for chat in here.iter().filter(|chat| chat.workspace_id != id) {
        if ids.contains(chat.chat_id.as_str()) {
            return Err(format!("the chat {} is here in another workspace", chat.chat_id));
        }
        if !chat.native_session_id.is_empty() {
            sessions.insert(chat.native_session_id.to_ascii_lowercase());
        }
    }
    for chat in &mut rows.chats {
        if !SESSION_AGENTS.contains(&chat.agent.as_str()) {
            chat.native_session_id.clear();
            continue;
        }
        let session = &chat.native_session_id;
        if session.is_empty() {
            continue;
        }
        if !session_id_ok(&chat.agent, session) {
            return Err(format!("the chat {} has a session ID that its rule refuses", chat.chat_id));
        }
        if sessions.contains(&session.to_ascii_lowercase()) {
            return Err(format!(
                "the chat {} has the session of a chat of another workspace here",
                chat.chat_id
            ));
        }
    }
    Ok(rows)
}

/// The git of step 4, in the main folder of the project.
struct Repo<'a> {
    tools: &'a Tools,
    main: &'a Path,
    env: &'a [(String, String)],
}

impl Repo<'_> {
    /// `git bundle verify`: true when it passes, false for a missing
    /// prerequisite; any other refusal is a damaged package.
    async fn verified(&self, bundle: &str) -> Result<bool, EngineError> {
        let done = run(&self.tools.git, &["bundle", "verify", bundle], self.main, self.env, CLONE_TIMEOUT)
            .await
            .map_err(hidden(REFS_FAILED))?;
        if done.success() {
            return Ok(true);
        }
        if done.stderr.contains(LACKS_PREREQUISITES) {
            tracing::info!(stderr = %done.stderr.trim(), "the bundle of a move needs commits that are not here");
            return Ok(false);
        }
        Err(damaged(format!("git bundle verify: {}", done.stderr.trim())))
    }

    /// The one `git fetch origin` of step 4. A fetch that fails is logged:
    /// what it would bring is then checked as missing.
    async fn fetch_origin(&self) {
        let fetched = run(
            &self.tools.git,
            &["fetch", "--no-recurse-submodules", "origin"],
            self.main,
            self.env,
            CLONE_TIMEOUT,
        )
        .await
        .and_then(|done| done.ok("git fetch origin"));
        match fetched {
            Ok(_) => tracing::info!("git fetch origin for the commits of a package"),
            Err(error) => tracing::warn!(
                error = %crate::logs::redact::hide(&error.to_string()),
                "git fetch origin failed: the package is checked with the commits here"
            ),
        }
    }

    /// True when `commit` is a commit here (`git cat-file -e`).
    async fn has_commit(&self, commit: &str) -> Result<bool, EngineError> {
        let object = format!("{commit}^{{commit}}");
        let done = run(&self.tools.git, &["cat-file", "-e", &object], self.main, self.env, TOOL_TIMEOUT)
            .await
            .map_err(hidden(REFS_FAILED))?;
        Ok(done.success())
    }

    /// One git command that must pass; its failure is `REFS_FAILED`.
    async fn must(&self, args: &[&str], what: &str, timeout: std::time::Duration) -> Result<String, EngineError> {
        run(&self.tools.git, args, self.main, self.env, timeout)
            .await
            .and_then(|done| done.ok(what))
            .map(|done| done.stdout)
            .map_err(hidden(REFS_FAILED))
    }

    /// The branch check of step 4: each branch here whose name is `branch`
    /// without regard to case (a volume of macOS folds case: a case twin is
    /// the same branch) passes only when its tip is an ancestor of `head`.
    async fn branch_passes(&self, branch: &str, head: &str) -> Result<(), EngineError> {
        let listed = git_fed(
            self.tools,
            self.main,
            self.env,
            &["for-each-ref", "--format=%(refname)", "refs/heads/"],
            b"",
        )
        .await
        .map_err(hidden(REFS_FAILED))?;
        let wanted = branch.to_lowercase();
        for name in String::from_utf8_lossy(&listed).lines() {
            if name.strip_prefix("refs/heads/").is_none_or(|here| here.to_lowercase() != wanted) {
                continue;
            }
            let done = run(
                &self.tools.git,
                &["merge-base", "--is-ancestor", name, head],
                self.main,
                self.env,
                TOOL_TIMEOUT,
            )
            .await
            .map_err(hidden(REFS_FAILED))?;
            match done.status {
                Some(0) => {}
                Some(1) => {
                    return Err(failed(
                        ErrorCode::FailedPrecondition,
                        format!("{BRANCH_ON_HOST}{branch}{BRANCH_HAS_MORE}"),
                    ));
                }
                _ => {
                    let error = done
                        .ok("git merge-base --is-ancestor")
                        .err()
                        .unwrap_or_else(|| EngineError::internal("git merge-base", "no status"));
                    return Err(hidden(REFS_FAILED)(error));
                }
            }
        }
        Ok(())
    }
}

impl Engine {
    /// `move_in_finish` (7.8), as a task of its own (`engine.rs`).
    /// `NOT_FOUND`: no move of the side `in` with this ID here. A finished
    /// move answers the workspace as it is. A cancelled one:
    /// `FAILED_PRECONDITION` `move_in_write::NOT_OPEN`. A file whose length on
    /// the disk is below its size: `FAILED_PRECONDITION` `NOT_COMPLETE`.
    ///
    /// Steps, each written to the intent `move_in` before it runs, from the
    /// step the intent holds:
    /// 1. while the move has not reached step 5: `lacks` with
    ///    `LackCall::Finish` (a lack is `FAILED_PRECONDITION` with its text);
    ///    then each file against its `sha256` (`move_package::file_sha256`):
    ///    a file that differs is cut to 0 bytes, and the answer is
    ///    `FAILED_PRECONDITION` `DAMAGED_ON_THE_WAY`;
    /// 2. the packs unpacked into `unpacked/<pack>/` (`move_pack::read_pack`;
    ///    a folder `unpacked/` of an earlier run is removed first), then
    ///    `move_chats_in::read_rows`, refused as `move_pack::DAMAGED` unless
    ///    every chat and checkpoint row has the manifest's `workspace_id`,
    ///    the set of `chat_id` equals `manifest.chat_ids`, every (agent,
    ///    account) of a chat row is in `needs`, every `native_session_id`
    ///    of a chat of `claude` or `codex` passes
    ///    `move_chats_out::session_id_ok` or is empty (any other chat's is
    ///    cleared, never refused: CONTRACTS-8.md 8.5), and no
    ///    `chat_id` is here in another workspace;
    /// 3. the project of the lacks: an existing one; a clone
    ///    (`clone_project`, the login of the organization, `CLONE_TIMEOUT`);
    ///    or `git clone --branch <base branch> <bundle> <projects
    ///    folder>/<project name>`, then `git remote remove origin`; then the
    ///    project row as `open_project` makes it;
    /// 4. `git bundle verify` (a missing prerequisite after one `git fetch
    ///    origin`: `FAILED_PRECONDITION` `ORIGIN_LACKS`); `git fetch <bundle>
    ///    +refs/pitwall/cp/<id>/*:refs/pitwall/cp/<id>/*`, with
    ///    `+refs/heads/<branch>:refs/pitwall/move/<move_id>/head` only when
    ///    `git bundle list-heads` names `refs/heads/<branch>` (a branch with
    ///    no commit of its own drops out of a thin bundle); else
    ///    `refs/pitwall/move/<move_id>/head` is set to
    ///    `manifest.head_commit` once `git cat-file -e
    ///    <head_commit>^{commit}` passes (after `git fetch origin`; else
    ///    `ORIGIN_LACKS`). Either way that head must equal
    ///    `manifest.head_commit`, else `FAILED_PRECONDITION`
    ///    `move_pack::DAMAGED` (the lead's change of 7.8 step 4, commit
    ///    cc62520c of the lead branch). The branch here passes when it is
    ///    missing or its tip is an ancestor of that head (`git merge-base
    ///    --is-ancestor`), else `FAILED_PRECONDITION` `BRANCH_ON_HOST`
    ///    <branch> `BRANCH_HAS_MORE`;
    /// 5. the workspace row, before the old copy or the branch is touched:
    ///    made (or the `MOVED` row updated) in `MOVING`, step `MOVE_IN`,
    ///    `move_id` set, `came_from_host_id` the manifest's
    ///    `source_host_id`, the project of step 3; when another workspace
    ///    holds its old port block (`port_block_taken`), `port_base` 0 first.
    ///
    /// Then `move_build` (card E809b) runs steps 6 to 14 and its answer is
    /// the answer. From step 5 on an error is written to the row (`error`)
    /// before it is answered.
    pub(crate) async fn move_in_finish(&self, ask: pb::MoveInFinish) -> Result<pb::Workspace, EngineError> {
        let row = match self.in_move(&ask.move_id)? {
            Found::Open(row) => row,
            Found::Finished(workspace) => return Ok(workspace),
        };
        // One command of a workspace at a time: `move_cancel_in` takes the
        // same line, so a cancel never runs beside the steps.
        let line = self.archive_line(&row.workspace_id);
        let _one = line.lock().await;
        // Again under the line: a cancel may have ended the move meanwhile.
        match self.in_move(&row.move_id)? {
            Found::Open(row) => self.finish_open(row).await,
            Found::Finished(workspace) => Ok(workspace),
        }
    }

    /// The row of the move `move_id` of the side `in`: `NOT_FOUND` when
    /// there is none, `NOT_OPEN` when it was cancelled.
    fn in_move(&self, move_id: &str) -> Result<Found, EngineError> {
        // The ID names a folder and a ref: only a checked one is looked up.
        if !is_valid_id(move_id) {
            return Err(EngineError::not_found(NO_MOVE));
        }
        let row = self
            .store(|s| s.move_row(move_id))?
            .filter(|row| row.side == MoveSide::In)
            .ok_or_else(|| EngineError::not_found(NO_MOVE))?;
        match row.state {
            MoveRowState::Open => Ok(Found::Open(row)),
            MoveRowState::Finished => Ok(Found::Finished(self.workspace(&row.workspace_id)?)),
            MoveRowState::Cancelled => Err(failed(ErrorCode::FailedPrecondition, NOT_OPEN)),
        }
    }

    /// The workspace row that step 5 of the move `move_id` wrote: `MOVING`
    /// with that `move_id`. `None` while the move has not reached step 5.
    fn row_of_move(&self, workspace_id: &str, move_id: &str) -> Result<Option<pb::Workspace>, EngineError> {
        Ok(self
            .store(|s| s.workspace(workspace_id))?
            .filter(|workspace| workspace.state == WorkspaceState::Moving as i32 && workspace.move_id == move_id))
    }

    /// An open move, under the line of its workspace: on from the step of
    /// its intent when it reached step 5, else steps 1 to 5 from step 1 (what
    /// an earlier run did before step 5 runs again), then `move_build`.
    async fn finish_open(&self, row: MoveRow) -> Result<pb::Workspace, EngineError> {
        let manifest = manifest_of(&row)?;
        let id = row.workspace_id.clone();
        let intent = self
            .store(|s| s.open_intents())?
            .into_iter()
            .find(|intent| intent.kind == MOVE_IN && intent.subject_id == id);
        if let Some(intent) = &intent
            && intent.step >= ROW_STEP
            && let Some(workspace) = self.row_of_move(&id, &row.move_id)?
        {
            return self.finish_again(row, manifest, intent.clone(), workspace).await;
        }
        let intent_id = match intent {
            Some(intent) => intent.intent_id,
            None => self.store(|s| s.open_intent(MOVE_IN, &id, now_ms()))?,
        };
        match self.steps_to_row(&row, &manifest, &intent_id).await {
            Ok(finishing) => self.build(finishing, BUILD_STEP).await,
            Err(error) => {
                // Before step 5 the move stays open and nothing else: the app
                // sends it again, or cancels; `move_write` takes bytes again.
                if let Err(close) = self.store(|s| s.close_intent(&intent_id, now_ms())) {
                    tracing::error!(error = %close, move_id = %row.move_id, "the intent of a finish that stopped before step 5 could not be closed");
                }
                tracing::info!(%error, move_id = %row.move_id, workspace = %id, "move_in_finish stopped before step 5: the move stays open");
                Err(error)
            }
        }
    }

    /// Steps 1 to 5, each written to the intent before it runs.
    async fn steps_to_row(&self, row: &MoveRow, manifest: &pb::MoveManifest, intent: &str) -> Result<Finishing, EngineError> {
        let folder = self.paths().move_folder(&row.move_id);
        let step = |n: u32| self.store(|s| s.set_intent_step(intent, n));

        // 1. The lacks again, then the hashes.
        step(1)?;
        let (barrier, files) = (folder.clone(), manifest.files.clone());
        blocking(move || {
            // `move_write` appends under the lock of the move and refuses
            // once the intent is open: when the lock is free, no write is
            // under way, and the lengths stay.
            let lock = move_lock(&barrier);
            drop(lock.lock().unwrap_or_else(PoisonError::into_inner));
            complete(&barrier, &files)?;
            // What an earlier run unpacked is not counted by the lack `DISK`:
            // step 2 makes it again.
            remove_folder(&barrier.join(UNPACKED)).map_err(disk("remove the unpacked packs of an earlier run"))
        })
        .await?;
        let project_id = match self.made_before(row, manifest).await? {
            Some(project_id) => project_id,
            None => row.project_id.clone(),
        };
        let Lacks {
            lacks,
            project: source,
            organization_id,
            ..
        } = self
            .lacks(manifest, &row.organization_id, &project_id, LackCall::Finish(&row.move_id))
            .await?;
        if let Some(lack) = lacks.first() {
            return Err(failed(ErrorCode::FailedPrecondition, lack.text.clone()));
        }
        let (hashed, files) = (folder.clone(), manifest.files.clone());
        blocking(move || check_hashes(&hashed, &files)).await?;

        // 2. The unpack and `rows.json`.
        step(2)?;
        let rows = self.unpacked_rows(&folder, manifest).await?;

        // 3. The project.
        step(3)?;
        let made = !matches!(source, Some(ProjectSource::Existing(_)));
        let project = self.step_3(manifest, source, &organization_id, &folder).await?;

        // 4. The refs, the head and the branch.
        step(4)?;
        // The lack `BRANCH` for a project that step 3 made, which step 1
        // could not look at: never the branch of the new main folder.
        if made {
            let again = self
                .lacks(manifest, &organization_id, &project.project_id, LackCall::Finish(&row.move_id))
                .await?;
            if let Some(lack) = again.lacks.iter().find(|lack| lack.kind() == MoveLackKind::Branch) {
                return Err(failed(ErrorCode::FailedPrecondition, lack.text.clone()));
            }
        }
        let head = self.step_4(&project, manifest, &folder).await?;

        // 5. The workspace row.
        step(ROW_STEP)?;
        let workspace = self.step_5(manifest, &project, &rows)?;
        tracing::info!(move_id = %row.move_id, workspace = %workspace.workspace_id, "a move wrote its workspace row here (step 5)");
        Ok(Finishing {
            row: row.clone(),
            manifest: manifest.clone(),
            intent_id: intent.to_string(),
            folder,
            rows,
            project,
            old_copy: workspace.moved_ms != 0,
            workspace,
            head,
        })
    }

    /// The project that step 3 of an earlier run of this move made, for the
    /// lacks of a resend: else its folder is the lack `PROJECT` (E808a
    /// builder note). The `move` row would hold its ID, but no call of the
    /// store writes `move.project_id` after `move_in_begin`; so it is found
    /// by what step 3 makes: a project of kind `GIT` in the folder of the
    /// clone or of the bundle, made after the move opened (with no origin
    /// for the bundle). `None` when the move names a project already, or
    /// when there is no such project.
    async fn made_before(&self, row: &MoveRow, manifest: &pb::MoveManifest) -> Result<Option<String>, EngineError> {
        if !row.project_id.is_empty() {
            return Ok(None);
        }
        let name = if manifest.origin_url.is_empty() {
            Some(manifest.project_name.clone())
        } else {
            crate::pulls::github_repo(&manifest.origin_url).and_then(|repo| repo.split_once('/').map(|(_, name)| name.to_string()))
        };
        // A projects folder that does not answer is the lack `PROJECT`.
        let (Some(name), Ok(projects)) = (name, self.checked_projects_folder().await) else {
            return Ok(None);
        };
        let Ok(real) = tokio::fs::canonicalize(projects.join(name)).await else {
            return Ok(None);
        };
        let Some(real) = real.to_str() else {
            return Ok(None);
        };
        let found = self.store(|s| s.project_by_main_path(real))?;
        Ok(found
            .filter(|project| {
                project.kind == pb::ProjectKind::Git
                    && project.created_ms >= row.created_ms
                    && (!manifest.origin_url.is_empty() || project.origin_url.is_empty())
            })
            .map(|project| project.project_id))
    }

    /// Step 2: the packs unpacked again and `rows.json` checked. On a
    /// refusal `unpacked/` goes: nothing of it is used.
    async fn unpacked_rows(&self, folder: &Path, manifest: &pb::MoveManifest) -> Result<MoveRows, EngineError> {
        let (from, listed) = (folder.to_path_buf(), manifest.clone());
        let checked = match blocking(move || unpack(&from, &listed)).await {
            Ok(rows) => self.checked(manifest, rows),
            Err(error) => Err(error),
        };
        if checked.is_err() {
            let unpacked = folder.join(UNPACKED);
            let removed = blocking(move || remove_folder(&unpacked).map_err(disk("remove the unpacked packs"))).await;
            if let Err(error) = removed {
                tracing::error!(%error, move_id = %manifest.move_id, "the unpacked packs of a refused package stay until the next run");
            }
        }
        checked
    }

    /// The checks of step 2 against the chats of this host.
    fn checked(&self, manifest: &pb::MoveManifest, rows: MoveRows) -> Result<MoveRows, EngineError> {
        let here = self.store(|s| s.chats())?;
        checked_rows(manifest, rows, &here).map_err(damaged)
    }

    /// Step 3: the project of the lacks; a clone or a project made from the
    /// bundle is published as `open_project` publishes one.
    async fn step_3(
        &self,
        manifest: &pb::MoveManifest,
        source: Option<ProjectSource>,
        organization_id: &str,
        folder: &Path,
    ) -> Result<ProjectRow, EngineError> {
        let made = match source {
            Some(ProjectSource::Existing(project)) => return Ok(*project),
            Some(ProjectSource::Clone) => self.clone_moved(manifest, organization_id).await,
            Some(ProjectSource::FromBundle) => self.project_from_bundle(manifest, organization_id, &folder.join(REPO_BUNDLE)).await,
            None => Err(EngineError::internal("the project of a move", "the lacks named none")),
        }
        .map_err(hidden(PROJECT_FAILED))?;
        tracing::info!(project = %made.project_id, move_id = %manifest.move_id, "a move made its project here (step 3)");
        self.publish_project(&made).await;
        Ok(made)
    }

    /// A clone of the GitHub origin with the login of the organization
    /// (CONTRACTS-2.md 5.1).
    async fn clone_moved(&self, manifest: &pb::MoveManifest, organization_id: &str) -> Result<ProjectRow, EngineError> {
        let repo = crate::pulls::github_repo(&manifest.origin_url)
            .ok_or_else(|| EngineError::internal("the clone of a move", "the origin is not a GitHub repository"))?;
        let mut env = self.logged_in_env(&self.login_of(organization_id)?).await?;
        env.extend(organization_env(self.paths(), organization_id, ""));
        let projects = self.checked_projects_folder().await?;
        clone_project(&self.add_context()?, &env, &repo, &projects, organization_id).await
    }

    /// With no origin: `git clone --branch <base branch> <bundle>
    /// <projects folder>/<project name>`, `git remote remove origin` (never
    /// `git init` and a fetch into the checked-out branch), then
    /// `open_project`. The folder is made with one call that fails when
    /// something is there, so a folder of the owner is never written into;
    /// after a failure it is removed.
    async fn project_from_bundle(
        &self,
        manifest: &pb::MoveManifest,
        organization_id: &str,
        bundle: &Path,
    ) -> Result<ProjectRow, EngineError> {
        let context = self.add_context()?;
        let projects = self.checked_projects_folder().await?;
        let target = projects.join(&manifest.project_name);
        let (checking, parent, made) = (context.clone(), projects, target.clone());
        blocking(move || {
            check_main_folder(&checking, &made)?;
            std::fs::create_dir_all(&parent).map_err(disk("make the projects folder"))?;
            std::fs::create_dir(&made).map_err(disk("make the folder of a project from a bundle"))
        })
        .await?;
        let env = organization_env(self.paths(), organization_id, "");
        let made = self
            .cloned_from_bundle(&context, &target, bundle, manifest, organization_id, &env)
            .await;
        if made.is_err() {
            let removed = blocking(move || std::fs::remove_dir_all(&target).map_err(disk("remove a project from a bundle"))).await;
            if let Err(error) = removed {
                tracing::error!(%error, move_id = %manifest.move_id, "the folder of a project that a move did not finish making stays");
            }
        }
        made
    }

    /// The git and `open_project` of `project_from_bundle`, into the empty
    /// folder `target`.
    async fn cloned_from_bundle(
        &self,
        context: &AddContext,
        target: &Path,
        bundle: &Path,
        manifest: &pb::MoveManifest,
        organization_id: &str,
        env: &[(String, String)],
    ) -> Result<ProjectRow, EngineError> {
        let tools = self.tools()?;
        let utf8 = |path: &Path| {
            path.to_str()
                .map(str::to_string)
                .ok_or_else(|| EngineError::internal("a project from a bundle", "a path is not UTF-8"))
        };
        let (from, into) = (utf8(bundle)?, utf8(target)?);
        let projects = target.parent().unwrap_or(target);
        let branch = format!("--branch={}", manifest.base_branch);
        run(
            &tools.git,
            &["clone", "--quiet", &branch, "--", &from, &into],
            projects,
            env,
            CLONE_TIMEOUT,
        )
        .await?
        .ok("git clone <bundle>")?;
        run(&tools.git, &["remote", "remove", "origin"], target, env, TOOL_TIMEOUT)
            .await?
            .ok("git remote remove origin")?;
        open_project(context, target, organization_id, env).await
    }

    /// Step 4: the checkpoint refs and the head of the package in the
    /// repository of the project, the head checked against the manifest,
    /// then the branch check. The answer is the head.
    async fn step_4(&self, project: &ProjectRow, manifest: &pb::MoveManifest, folder: &Path) -> Result<String, EngineError> {
        let mut env = self.project_env(project)?;
        // `git bundle verify` is read as English text.
        env.push(("LC_ALL".to_string(), "C".to_string()));
        let repo = Repo {
            tools: self.tools()?,
            main: Path::new(&project.main_path),
            env: &env,
        };
        let bundle = folder.join(REPO_BUNDLE);
        let bundle = bundle
            .to_str()
            .ok_or_else(|| EngineError::internal("the bundle of a move", "its path is not UTF-8"))?;
        let mut fetched = false;
        if !repo.verified(bundle).await? {
            repo.fetch_origin().await;
            fetched = true;
            if !repo.verified(bundle).await? {
                return Err(failed(ErrorCode::FailedPrecondition, ORIGIN_LACKS));
            }
        }
        let branch = format!("refs/heads/{}", manifest.branch);
        let head_ref = format!("refs/pitwall/move/{}/head", manifest.move_id);
        let heads = repo
            .must(&["bundle", "list-heads", bundle, &branch], "git bundle list-heads", TOOL_TIMEOUT)
            .await?;
        let listed = heads.lines().any(|line| line.split_whitespace().nth(1) == Some(branch.as_str()));
        // A checkpoint ref here that the package names with another commit
        // (the checkpoint of an old copy that "Remove the half-made copy"
        // left, whose number a later move meets) is kept under another name
        // before the fetch writes over it (7.11 c).
        let prefix = format!("refs/pitwall/cp/{}/", manifest.workspace_id);
        let here = repo
            .must(
                &["for-each-ref", "--format=%(objectname) %(refname)", &prefix],
                "git for-each-ref",
                TOOL_TIMEOUT,
            )
            .await?;
        let in_bundle = repo
            .must(&["bundle", "list-heads", bundle], "git bundle list-heads", TOOL_TIMEOUT)
            .await?;
        for (object, name) in in_bundle.lines().filter_map(|line| line.split_once(' ')) {
            let Some(n) = name.strip_prefix(&prefix) else { continue };
            let Some((old, _)) = here.lines().filter_map(|line| line.split_once(' ')).find(|(_, here)| *here == name) else {
                continue;
            };
            if old != object {
                let kept = format!("refs/pitwall/kept/{}/{n}-{}", manifest.workspace_id, manifest.move_id);
                repo.must(&["update-ref", &kept, old], "git update-ref", TOOL_TIMEOUT).await?;
                tracing::warn!(%name, %kept, "a checkpoint ref here names another commit than the package's: it is kept");
            }
        }
        // Fetched again with `+`: a run before may have fetched them. Never
        // pruned (`fetch.prune` of the owner): refs of the old copy that the
        // package lacks stay for step 6.
        let checkpoints = format!("+{prefix}*:{prefix}*");
        let moved = format!("+{branch}:{head_ref}");
        let mut fetch = vec!["fetch", "--no-tags", "--no-prune", "--no-recurse-submodules", bundle, &checkpoints];
        if listed {
            fetch.push(&moved);
        }
        repo.must(&fetch, "git fetch <bundle>", CLONE_TIMEOUT).await?;
        if !listed {
            // A branch with no commit of its own is not in a thin bundle:
            // its head is a commit of origin.
            if !repo.has_commit(&manifest.head_commit).await? {
                if !fetched {
                    repo.fetch_origin().await;
                }
                if !repo.has_commit(&manifest.head_commit).await? {
                    return Err(failed(ErrorCode::FailedPrecondition, ORIGIN_LACKS));
                }
            }
            repo.must(&["update-ref", &head_ref, &manifest.head_commit], "git update-ref", TOOL_TIMEOUT)
                .await?;
        }
        let head = crate::git::commit_of(repo.tools, repo.main, &head_ref, repo.env)
            .await
            .map_err(hidden(REFS_FAILED))?;
        if head.as_deref() != Some(manifest.head_commit.as_str()) {
            return Err(damaged(format!(
                "the head of the package is {head:?}, the manifest names {}",
                manifest.head_commit
            )));
        }
        repo.branch_passes(&manifest.branch, &manifest.head_commit).await?;
        Ok(manifest.head_commit.clone())
    }

    /// Step 5: the workspace row, made or (a `MOVED` row, or this row of an
    /// earlier run) updated, in `MOVING`, step `MOVE_IN`. The look at the
    /// port block and the write are one call of the store: the unique index
    /// of ports counts `MOVING`.
    fn step_5(&self, manifest: &pb::MoveManifest, project: &ProjectRow, rows: &MoveRows) -> Result<pb::Workspace, EngineError> {
        let id = &manifest.workspace_id;
        let here = self.store(|s| s.workspace(id))?;
        let fresh = here.is_none();
        let mut workspace = match here {
            Some(workspace)
                if workspace.project_id == project.project_id
                    && (workspace.state == WorkspaceState::Moved as i32
                        || (workspace.state == WorkspaceState::Moving as i32 && workspace.move_id == manifest.move_id)) =>
            {
                workspace
            }
            // The lack `WORKSPACE` of step 1 refuses such a row.
            Some(workspace) => {
                return Err(EngineError::internal(
                    "the row of a moved workspace",
                    format!("the workspace is here in the state {} of another project or move", workspace.state),
                ));
            }
            None => pb::Workspace {
                workspace_id: id.clone(),
                project_id: project.project_id.clone(),
                name: manifest.name.clone(),
                branch: manifest.branch.clone(),
                start_ref: manifest.start_ref.clone(),
                created_ms: rows.workspace.created_ms,
                ..Default::default()
            },
        };
        workspace.state = WorkspaceState::Moving as i32;
        workspace.step = WorkspaceStep::MoveIn as i32;
        workspace.move_id = manifest.move_id.clone();
        workspace.came_from_host_id = manifest.source_host_id.clone();
        workspace.error = None;
        let written = self.store(|s| {
            if fresh {
                s.insert_workspace(&workspace)?;
            } else {
                // A block that another workspace took is given up first, as
                // restore step 2 does.
                if s.port_block_taken(id)? {
                    workspace.port_base = 0;
                }
                s.update_workspace(&workspace)?;
            }
            Ok(workspace)
        })?;
        self.publish_workspace(&written);
        Ok(written)
    }

    /// A move that reached step 5, from the step of its intent: a resend
    /// after a failure (the error goes until this run ends), or a start.
    /// `Finishing` is made again from the store and the disk.
    async fn finish_again(
        &self,
        row: MoveRow,
        manifest: pb::MoveManifest,
        intent: IntentRow,
        mut workspace: pb::Workspace,
    ) -> Result<pb::Workspace, EngineError> {
        if workspace.error.take().is_some() {
            self.store(|s| s.update_workspace(&workspace))?;
            self.publish_workspace(&workspace);
        }
        let (workspace_id, move_id) = (workspace.workspace_id.clone(), row.move_id.clone());
        match self.again(row, manifest, &intent, workspace).await {
            Ok(finishing) => self.build(finishing, intent.step.max(BUILD_STEP)).await,
            Err(error) => Err(self.failed_after_row(&workspace_id, &move_id, error)),
        }
    }

    async fn again(
        &self,
        row: MoveRow,
        manifest: pb::MoveManifest,
        intent: &IntentRow,
        workspace: pb::Workspace,
    ) -> Result<Finishing, EngineError> {
        let folder = self.paths().move_folder(&row.move_id);
        let path = folder.join(ROWS_JSON);
        let rows = blocking(move || read_rows(&path)).await?;
        let rows = self.checked(&manifest, rows)?;
        let project = self.project(&workspace.project_id)?;
        Ok(Finishing {
            intent_id: intent.intent_id.clone(),
            folder,
            rows,
            project,
            // Step 5 keeps the `moved_ms` of a `MOVED` row; a new row has 0.
            old_copy: workspace.moved_ms != 0,
            // Step 4 checked the head against the manifest; step 7 removes
            // its ref.
            head: manifest.head_commit.clone(),
            row,
            manifest,
            workspace,
        })
    }

    /// Steps 6 to 14 (`move_build`, card E809b) from `from`. Its error is
    /// written to the row first.
    async fn build(&self, mut finishing: Finishing, from: u32) -> Result<pb::Workspace, EngineError> {
        let (workspace_id, move_id) = (finishing.workspace.workspace_id.clone(), finishing.row.move_id.clone());
        self.move_build(&mut finishing, from)
            .await
            .map_err(|error| self.failed_after_row(&workspace_id, &move_id, error))
    }

    /// From step 5 on, an error is written to the row of the move before it
    /// is answered (7.8): the owner sends the finish again, or removes the
    /// half-made copy.
    fn failed_after_row(&self, workspace_id: &str, move_id: &str, error: EngineError) -> EngineError {
        tracing::error!(%error, workspace = %workspace_id, %move_id, "move_in_finish failed from step 5 on: the row keeps the error");
        match self.row_of_move(workspace_id, move_id) {
            Ok(Some(mut workspace)) => {
                workspace.error = Some(error.to_pb());
                match self.store(|s| s.update_workspace(&workspace)) {
                    Ok(()) => self.publish_workspace(&workspace),
                    Err(store_error) => tracing::error!(error = %store_error, "the error of a move could not be written"),
                }
            }
            Ok(None) => {}
            Err(store_error) => tracing::error!(error = %store_error, "the row of a move could not be read"),
        }
        error
    }
}

/// True when this host has a move of the side `in` of the workspace (the
/// caller found none open): it ended, finished or cancelled. A store that
/// cannot be read answers false, and the intent stays.
fn ended_here(engine: &Engine, workspace_id: &str) -> bool {
    match engine.store(|s| s.moves()) {
        Ok(moves) => moves.iter().any(|row| row.side == MoveSide::In && row.workspace_id == workspace_id),
        Err(error) => {
            tracing::error!(%error, workspace = %workspace_id, "the moves could not be read: the intent move_in stays");
            false
        }
    }
}

/// An intent `move_in` that a start of the engine finds (7.10), before the
/// chats are read (`load_chats` skips the chats of a workspace with an
/// intent `move_in` at step 6 or later). At steps 1 to 4: the intent is
/// closed and the move stays open (the next `move_in_finish` unpacks
/// again), the answer `None`. From step 5 on: the answer is the intent, and
/// `go_on` goes on from its step, as a restore does. Nothing is removed. A
/// failure is logged with its cause and leaves the intent open.
pub(crate) async fn intent_at_start(engine: &Engine, intent: IntentRow) -> Option<IntentRow> {
    let id = intent.subject_id.clone();
    let line = engine.archive_line(&id);
    let _one = line.lock().await;
    // `None`: no open move of the side `in`; else the row of its step 5,
    // when that step wrote it.
    let found = engine.store(|s| s.open_move_of(&id, MoveSide::In)).and_then(|open| match open {
        Some(row) => engine.row_of_move(&id, &row.move_id).map(Some),
        None => Ok(None),
    });
    match found {
        Ok(Some(Some(workspace))) if intent.step >= ROW_STEP => {
            if workspace.error.is_some() {
                // As a restore with an error: it waits for the owner.
                tracing::info!(workspace = %id, step = intent.step, "a move that stopped with an error waits for the owner: move_in_finish again, or remove the half-made copy");
                return None;
            }
            Some(intent)
        }
        // No move of the side `in` of this workspace at all (a store from
        // a backup): the intent stays as it is, its chats out of the engine
        // (test `e806c_start_keeps_move_intents_and_skips_moving_in_chats`).
        Ok(None) if intent.step >= ROW_STEP && !ended_here(engine, &id) => {
            tracing::warn!(workspace = %id, step = intent.step, "an intent move_in from step 5 on has no move here: it stays open");
            None
        }
        // Before step 5, a step 5 that wrote no row (a stop between the two
        // writes): nothing of the workspace was written. Or the move ended
        // (finished, a stop before step 14 closed its intent; or cancelled),
        // as a restore whose workspace is `READY` already.
        Ok(_) => {
            match engine.store(|s| s.close_intent(&intent.intent_id, now_ms())) {
                Ok(()) => {
                    tracing::info!(workspace = %id, step = intent.step, "an intent move_in with nothing to go on with is closed: a move before step 5 stays open, and the next move_in_finish runs its steps again")
                }
                Err(error) => {
                    tracing::error!(%error, workspace = %id, step = intent.step, "an intent move_in with nothing to go on with could not be closed")
                }
            }
            None
        }
        Err(error) => {
            tracing::error!(%error, workspace = %id, step = intent.step, "the move of an intent move_in could not be read: the intent stays");
            None
        }
    }
}

/// Goes on with `move_in_finish` from the step of `intent`, once the engine
/// is whole. A failure is written to the workspace row and logged.
pub(crate) async fn go_on(engine: Engine, intent: IntentRow) {
    let id = intent.subject_id.clone();
    let line = engine.archive_line(&id);
    let _one = line.lock().await;
    // Again under the line: a command of the owner may have been faster.
    let ready = engine.store(|s| s.open_intents()).and_then(|open| {
        if !open.iter().any(|still| still.intent_id == intent.intent_id) {
            return Ok(None);
        }
        let Some(row) = engine.store(|s| s.open_move_of(&id, MoveSide::In))? else {
            return Ok(None);
        };
        let workspace = engine.row_of_move(&id, &row.move_id)?;
        Ok(workspace.filter(|workspace| workspace.error.is_none()).map(|_| row))
    });
    match ready {
        Ok(Some(row)) => match engine.finish_open(row).await {
            Ok(_) => tracing::info!(workspace = %id, "a move went on after the start of the engine, to the end"),
            Err(error) => tracing::error!(%error, workspace = %id, "a move did not go on after the start of the engine"),
        },
        Ok(None) => tracing::info!(workspace = %id, "a move that the start would go on with changed meanwhile"),
        Err(error) => tracing::error!(%error, workspace = %id, "a move could not go on after the start of the engine"),
    }
}

/// The worlds of the acceptance tests, for the tests below that need two
/// whole engines and a real move.
#[cfg(test)]
#[allow(clippy::duplicate_mod)]
#[path = "../tests/common/mod.rs"]
mod common;

#[cfg(test)]
mod tests {
    use pitwall_protocol::ids::new_id;

    use super::common::engine_world::EngineWorld;
    use super::common::move_world::{
        PERSONAL, Two, assert_error, begin, cancel, carry, head_of, host_id, in_finish, move_folder, ok, prepare, preview, refused,
    };
    use super::common::{git, repo, with_origin, write};
    use super::*;
    use crate::move_package::{MoveChatRow, MoveCheckpointRow, MoveWorkspaceRow};

    /// A session ID that both rules take: 36 characters of hex digits and
    /// `-` (Claude), and a UUID (Codex).
    const SESSION: &str = "0b7c4a4e-7f3e-4c41-9d6b-2f0e7c1a9b10";

    // ------------------------------------------------------ rows.json alone

    fn chat(workspace_id: &str, agent: &str, session: &str) -> MoveChatRow {
        MoveChatRow {
            chat_id: new_id(),
            workspace_id: workspace_id.to_string(),
            agent: agent.to_string(),
            account: "a".to_string(),
            title: "a chat".to_string(),
            model: String::new(),
            effort: String::new(),
            native_session_id: session.to_string(),
            last_seq: 3,
            cuts: 0,
            created_ms: 1_000,
            active_ms: 2_000,
            capabilities: Vec::new(),
            parent_chat_id: String::new(),
        }
    }

    fn checkpoint(workspace_id: &str, n: u32) -> MoveCheckpointRow {
        MoveCheckpointRow {
            workspace_id: workspace_id.to_string(),
            n,
            commit_id: "a".repeat(40),
            head_id: "b".repeat(40),
            branch: "pw-moved".to_string(),
            kind: pb::CheckpointKind::BeforeMove as i32,
            turn_id: String::new(),
            created_ms: 1_000,
            skipped: Vec::new(),
        }
    }

    /// A manifest and its `rows.json` with `chats`: the chat IDs and the
    /// needs of the manifest are those of the chats.
    fn package(workspace_id: &str, chats: Vec<MoveChatRow>) -> (pb::MoveManifest, MoveRows) {
        let manifest = pb::MoveManifest {
            workspace_id: workspace_id.to_string(),
            name: "lisbon".to_string(),
            branch: "pw-moved".to_string(),
            start_ref: "main".to_string(),
            chat_ids: chats.iter().map(|chat| chat.chat_id.clone()).collect(),
            needs: chats
                .iter()
                .map(|chat| pb::MoveNeed {
                    agent_id: chat.agent.clone(),
                    account: chat.account.clone(),
                })
                .collect(),
            ..Default::default()
        };
        let rows = MoveRows {
            version: 1,
            workspace: MoveWorkspaceRow {
                name: "lisbon".to_string(),
                branch: "pw-moved".to_string(),
                start_ref: "main".to_string(),
                created_ms: 1_000,
                checkpoint_seq: 1,
            },
            chats,
            checkpoints: vec![checkpoint(workspace_id, 1)],
        };
        (manifest, rows)
    }

    /// A chat row of this host.
    fn here(chat_id: &str, workspace_id: &str, session: &str) -> ChatRow {
        ChatRow {
            chat_id: chat_id.to_string(),
            workspace_id: workspace_id.to_string(),
            agent: "claude".to_string(),
            account: "a".to_string(),
            title: "a chat here".to_string(),
            model: String::new(),
            effort: String::new(),
            native_session_id: session.to_string(),
            last_seq: 0,
            cuts: 0,
            created_ms: 1_000,
            active_ms: 1_000,
        }
    }

    /// 7.8 step 2: rows that keep every rule pass as they are, the
    /// checkpoints too; a chat of the workspace that is here already (a
    /// send back) is no foreign chat.
    #[test]
    fn e809a_rows_that_keep_the_rules() {
        let id = new_id();
        let (manifest, rows) = package(
            &id,
            vec![chat(&id, "claude", SESSION), chat(&id, "codex", SESSION), chat(&id, "claude", "")],
        );
        let mine = here(&rows.chats[0].chat_id, &id, SESSION);
        assert_eq!(checked_rows(&manifest, rows.clone(), &[mine]), Ok(rows));
    }

    /// 7.8 step 2 (lead, check of E809a): the workspace row of `rows.json`
    /// with a `name`, `branch` or `start_ref` that is not the manifest's
    /// (later steps use them as checked).
    #[test]
    fn e809a_rows_workspace_not_the_manifests() {
        let id = new_id();
        let (manifest, rows) = package(&id, vec![chat(&id, "claude", SESSION)]);
        let changes: [fn(&mut MoveWorkspaceRow); 3] = [
            |workspace| workspace.name = "porto".to_string(),
            |workspace| workspace.branch = "main".to_string(),
            |workspace| workspace.start_ref = "--upload-pack=x".to_string(),
        ];
        for change in changes {
            let mut other = rows.clone();
            change(&mut other.workspace);
            assert!(checked_rows(&manifest, other.clone(), &[]).is_err(), "{:?}", other.workspace);
        }
        assert!(checked_rows(&manifest, rows, &[]).is_ok());
    }

    /// 7.8 step 2: a chat row of another workspace ID.
    #[test]
    fn e809a_rows_chat_of_another_workspace() {
        let id = new_id();
        let (manifest, mut rows) = package(&id, vec![chat(&id, "claude", SESSION)]);
        rows.chats[0].workspace_id = new_id();
        assert!(checked_rows(&manifest, rows, &[]).is_err());
    }

    /// 7.8 step 2: a checkpoint row of another workspace ID.
    #[test]
    fn e809a_rows_checkpoint_of_another_workspace() {
        let id = new_id();
        let (manifest, mut rows) = package(&id, vec![chat(&id, "claude", SESSION)]);
        rows.checkpoints.push(checkpoint(&new_id(), 2));
        assert!(checked_rows(&manifest, rows, &[]).is_err());
    }

    /// 7.8 step 2: the set of chat IDs differs from `chat_ids`: a chat more,
    /// a chat less, or one chat twice.
    #[test]
    fn e809a_rows_chat_ids_differ() {
        let id = new_id();
        let (manifest, rows) = package(&id, vec![chat(&id, "claude", SESSION), chat(&id, "claude", "")]);
        let mut more = rows.clone();
        more.chats.push(chat(&id, "claude", ""));
        assert!(
            checked_rows(&manifest, more, &[]).is_err(),
            "a chat that the manifest does not name"
        );
        let mut less = rows.clone();
        less.chats.pop();
        assert!(checked_rows(&manifest, less, &[]).is_err(), "a chat of the manifest missing");
        let mut twice = rows.clone();
        twice.chats[1] = twice.chats[0].clone();
        let mut named = manifest.clone();
        named.chat_ids = vec![rows.chats[0].chat_id.clone()];
        assert!(checked_rows(&named, twice, &[]).is_err(), "one chat twice");
        assert!(checked_rows(&manifest, rows, &[]).is_ok());
    }

    /// 7.8 step 2: an (agent, account) that is not in `needs` reaches an
    /// account that no lack checked.
    #[test]
    fn e809a_rows_need_missing() {
        let id = new_id();
        let (manifest, rows) = package(&id, vec![chat(&id, "claude", SESSION)]);
        let mut other_account = rows.clone();
        other_account.chats[0].account = "b".to_string();
        assert!(checked_rows(&manifest, other_account, &[]).is_err());
        let mut other_agent = rows;
        other_agent.chats[0].agent = "codex".to_string();
        assert!(checked_rows(&manifest, other_agent, &[]).is_err());
    }

    /// 7.8 step 2: a session ID of a chat of `claude` or `codex` that its
    /// rule refuses (it would be part of a path).
    #[test]
    fn e809a_rows_bad_session_id() {
        let id = new_id();
        for (agent, session) in [
            ("claude", "../../escape"),
            ("claude", "ses_4b1f2c9a0d7e"),
            ("codex", "0b7c4a4e7f3e4c419d6b2f0e7c1a9b10abcd"),
            ("codex", "../rollout"),
        ] {
            let (manifest, rows) = package(&id, vec![chat(&id, agent, session)]);
            assert!(checked_rows(&manifest, rows, &[]).is_err(), "{agent} {session}");
        }
    }

    /// 7.8 step 2: a chat ID that is here in another workspace, and a
    /// session ID of a chat of another workspace here, in any case.
    #[test]
    fn e809a_rows_foreign_chat_or_session() {
        let id = new_id();
        let (manifest, rows) = package(&id, vec![chat(&id, "claude", SESSION)]);
        let foreign_chat = here(&rows.chats[0].chat_id, &new_id(), "");
        assert!(checked_rows(&manifest, rows.clone(), &[foreign_chat]).is_err());
        let foreign_session = here(&new_id(), &new_id(), &SESSION.to_uppercase());
        assert!(checked_rows(&manifest, rows, &[foreign_session]).is_err());
    }

    /// 8.5 (lead, check of E807a): the session ID of a chat of any other
    /// entry (OpenCode, `codex-local`) is cleared, never refused, whatever
    /// it holds; the IDs of `claude` and `codex` stay.
    #[test]
    fn e809a_rows_other_sessions_cleared() {
        let id = new_id();
        let chats = vec![
            chat(&id, "opencode", "ses_4b1f2c9a0d7e"),
            chat(&id, "codex-local", SESSION),
            chat(&id, "opencode", "../../escape"),
            chat(&id, "claude", SESSION),
        ];
        let (manifest, rows) = package(&id, chats);
        let checked = checked_rows(&manifest, rows, &[]).expect("not refused");
        let sessions: Vec<&str> = checked.chats.iter().map(|chat| chat.native_session_id.as_str()).collect();
        assert_eq!(sessions, ["", "", "", SESSION]);
    }

    // -------------------------------------------------- with two engines

    /// A move opened on the target with every byte carried, for a workspace
    /// of `workspace_id` on the source, with the project `project_id` of the
    /// owner's choice (empty: none). The manifest.
    async fn open_on_target(two: &Two, workspace_id: &str, project_id: &str) -> pb::MoveManifest {
        for folder in [".claude", ".codex"] {
            std::fs::create_dir_all(two.target.top.join("home").join(folder)).expect("an account folder");
        }
        let seen = ok("preview_move", preview(&two.source, workspace_id).await);
        let checked = ok("check only", begin(&two.target, &head_of(&seen), PERSONAL, project_id, true).await);
        assert!(checked.lacks.is_empty(), "{:?}", checked.lacks);
        let manifest = ok(
            "move_out_prepare",
            prepare(&two.source, workspace_id, &host_id(&two.target), &[], false).await,
        );
        let status = ok("move_in_begin", begin(&two.target, &manifest, PERSONAL, project_id, false).await);
        ok("carry", carry(&two.source, &two.target, &manifest, &status).await);
        manifest
    }

    /// A workspace with work in a project `alpha` whose origin is a path of
    /// the source (so the target makes the project from the bundle), and its
    /// move opened on the target.
    async fn opened(two: &Two) -> (String, pb::MoveManifest) {
        let project = two.source.project("alpha", "").await;
        let workspace = two.source.workspace(&project.project_id).await;
        let id = workspace.workspace_id;
        write(&two.source.folder(&id).join("README.md"), "# test\n\nchanged on the source\n");
        let manifest = open_on_target(two, &id, "").await;
        (id, manifest)
    }

    /// `move_in_finish` through step 5: the whole finish once card E809b is
    /// built, else its `not_built` after step 5.
    async fn through_step_5(w: &EngineWorld, move_id: &str) {
        match in_finish(w, move_id).await {
            Ok(_) => {}
            Err(error) if error.message.contains("not built yet: card E809b") => {}
            Err(error) => panic!("move_in_finish: {:?} {}", ErrorCode::try_from(error.code), error.message),
        }
    }

    fn store_manifest(w: &EngineWorld, manifest: &pb::MoveManifest) {
        w.store
            .lock()
            .expect("lock")
            .set_move_manifest(&manifest.move_id, &manifest.encode_to_vec())
            .expect("the stored manifest");
    }

    fn row(w: &EngineWorld, workspace_id: &str) -> Option<pb::Workspace> {
        w.store.lock().expect("lock").workspace(workspace_id).expect("read")
    }

    fn projects_at(w: &EngineWorld, main: &Path) -> Vec<ProjectRow> {
        let all = w.store.lock().expect("lock").projects().expect("read");
        all.into_iter().filter(|project| Path::new(&project.main_path) == main).collect()
    }

    fn move_state(w: &EngineWorld, move_id: &str) -> MoveRowState {
        w.store
            .lock()
            .expect("lock")
            .move_row(move_id)
            .expect("read")
            .expect("the row")
            .state
    }

    /// The open intents `move_in` of a workspace.
    fn finish_intents(w: &EngineWorld, workspace_id: &str) -> Vec<IntentRow> {
        let open = w.store.lock().expect("lock").open_intents().expect("read");
        open.into_iter()
            .filter(|intent| intent.kind == MOVE_IN && intent.subject_id == workspace_id)
            .collect()
    }

    /// An intent `move_in` at `step`, as a finish that was killed there
    /// leaves it.
    fn open_intent(w: &EngineWorld, workspace_id: &str, step: u32) -> IntentRow {
        let store = w.store.lock().expect("lock");
        let intent_id = store.open_intent(MOVE_IN, workspace_id, 5_000).expect("an intent");
        store.set_intent_step(&intent_id, step).expect("its step");
        let open = store.open_intents().expect("read");
        open.into_iter().find(|intent| intent.intent_id == intent_id).expect("open")
    }

    /// The move is open, its intent closed, and nothing of the workspace is
    /// written: what a step before 5 leaves.
    fn left_open(w: &EngineWorld, workspace_id: &str, move_id: &str) {
        assert!(row(w, workspace_id).is_none(), "no workspace row before step 5");
        assert_eq!(move_state(w, move_id), MoveRowState::Open);
        assert!(finish_intents(w, workspace_id).is_empty(), "the intent is closed");
    }

    /// The row of step 5 with the project of step 3 (or `READY` when card
    /// E809b ran the rest).
    fn assert_row_of_step_5(w: &EngineWorld, workspace_id: &str, move_id: &str, project_id: &str) {
        let now = row(w, workspace_id).expect("the row of step 5");
        assert_eq!(now.project_id, project_id, "{now:?}");
        let moving = now.state == WorkspaceState::Moving as i32 && now.move_id == move_id;
        assert!(moving || now.state == WorkspaceState::Ready as i32, "{now:?}");
    }

    /// 7.5, 7.8 step 2: a pack that the reader refuses (a `..` part), whose
    /// hash is the manifest's: `the package is damaged`, and nothing is
    /// written: no row, no project, no `unpacked/`.
    #[tokio::test(flavor = "multi_thread")]
    async fn e809a_refused_pack_is_damaged() {
        let two = Two::new().await;
        let (id, mut manifest) = opened(&two).await;
        let folder = move_folder(&two.target, &manifest.move_id);
        let path = b"../escape.txt";
        let mut pack = b"PWPACK1\n".to_vec();
        pack.push(1);
        pack.extend((path.len() as u16).to_be_bytes());
        pack.extend(path);
        pack.extend(0o644u32.to_be_bytes());
        pack.extend(3u64.to_be_bytes());
        pack.extend(b"bad");
        pack.push(0);
        std::fs::write(folder.join(WORKTREE_PACK), &pack).expect("the pack");
        let file = manifest.files.iter_mut().find(|file| file.name == WORKTREE_PACK).expect("listed");
        file.bytes = pack.len() as u64;
        file.sha256 = file_sha256(&folder.join(WORKTREE_PACK)).expect("its hash");
        manifest.bytes = manifest.files.iter().map(|file| file.bytes).sum();
        store_manifest(&two.target, &manifest);

        let error = refused("a refused pack", in_finish(&two.target, &manifest.move_id).await);
        assert_error(&error, ErrorCode::FailedPrecondition, DAMAGED);
        left_open(&two.target, &id, &manifest.move_id);
        assert!(projects_at(&two.target, &two.target.main("alpha")).is_empty(), "no project");
        assert!(!folder.join(UNPACKED).exists(), "nothing of the packs stays");
        assert!(!folder.join("escape.txt").exists());
    }

    /// 7.8 step 4: a thin bundle needs a commit that origin has and this
    /// host does not; one `git fetch origin` does not bring it (origin
    /// cannot be reached): `ORIGIN_LACKS`, and the move stays open.
    #[tokio::test(flavor = "multi_thread")]
    async fn e809a_origin_lacks_commits() {
        const ORIGIN: &str = "https://github.invalid/acme/alpha.git";
        let two = Two::new().await;
        let main = two.source.main("alpha");
        repo(&main);
        let bare = two.source.origin("alpha");
        with_origin(&main, &bare);
        // The target clones origin now: it lacks the commit below.
        let there = two.target.main("alpha");
        git(
            &two.target.top.join("home/Code"),
            &["clone", "-q", bare.to_str().expect("utf-8"), "alpha"],
        );
        git(&there, &["remote", "set-url", "origin", ORIGIN]);
        write(&main.join("later.txt"), "a commit of origin that the target does not have\n");
        git(&main, &["add", "later.txt"]);
        git(&main, &["commit", "-q", "-m", "later"]);
        git(&main, &["push", "-q", "origin", "main"]);
        git(&main, &["remote", "set-url", "origin", ORIGIN]);
        let project = two.source.open(&main).await;
        let workspace = two.source.workspace(&project.project_id).await;
        let id = workspace.workspace_id;
        write(&two.source.folder(&id).join("README.md"), "changed on the source\n");
        two.target.open(&there).await;
        let manifest = open_on_target(&two, &id, "").await;
        assert_eq!(manifest.origin_url, ORIGIN, "a thin bundle");

        let error = refused(
            "a bundle with a missing prerequisite",
            in_finish(&two.target, &manifest.move_id).await,
        );
        assert_error(&error, ErrorCode::FailedPrecondition, ORIGIN_LACKS);
        left_open(&two.target, &id, &manifest.move_id);
    }

    /// 7.8 step 3 fails (here `git clone --branch` of a base branch that the
    /// bundle does not hold): the folder it made goes, the move stays open,
    /// and a resend makes the project once and goes on.
    #[tokio::test(flavor = "multi_thread")]
    async fn e809a_resend_after_step_3() {
        let two = Two::new().await;
        let (id, manifest) = opened(&two).await;
        let main = two.target.main("alpha");
        let mut wrong = manifest.clone();
        wrong.base_branch = "not-in-the-bundle".into();
        store_manifest(&two.target, &wrong);

        let error = refused("a clone that fails", in_finish(&two.target, &manifest.move_id).await);
        assert_error(&error, ErrorCode::ToolFailed, PROJECT_FAILED);
        left_open(&two.target, &id, &manifest.move_id);
        assert!(!main.exists(), "the folder of step 3 is removed");
        assert!(projects_at(&two.target, &main).is_empty());

        store_manifest(&two.target, &manifest);
        through_step_5(&two.target, &manifest.move_id).await;
        let made = projects_at(&two.target, &main);
        assert_eq!(made.len(), 1, "{made:?}");
        assert_row_of_step_5(&two.target, &id, &manifest.move_id, &made[0].project_id);
    }

    /// 7.8 step 4 fails after step 3 made the project from the bundle (here
    /// a head that is not the bundle's: the package is damaged). The resend
    /// finds that project (no lack `PROJECT` for its folder), makes none
    /// more, fetches the refs again and goes on.
    #[tokio::test(flavor = "multi_thread")]
    async fn e809a_resend_after_step_4() {
        let two = Two::new().await;
        let (id, manifest) = opened(&two).await;
        let main = two.target.main("alpha");
        let mut wrong = manifest.clone();
        wrong.head_commit = manifest.checkpoint_commit.clone();
        store_manifest(&two.target, &wrong);

        let error = refused("a head that is not the bundle's", in_finish(&two.target, &manifest.move_id).await);
        assert_error(&error, ErrorCode::FailedPrecondition, DAMAGED);
        left_open(&two.target, &id, &manifest.move_id);
        let made = projects_at(&two.target, &main);
        assert_eq!(made.len(), 1, "step 3 made the project: {made:?}");

        store_manifest(&two.target, &manifest);
        through_step_5(&two.target, &manifest.move_id).await;
        assert_eq!(projects_at(&two.target, &main), made, "the same project, not a second one");
        assert_row_of_step_5(&two.target, &id, &manifest.move_id, &made[0].project_id);
        let checkpoints = git(&main, &["for-each-ref", "--format=%(refname)", &format!("refs/pitwall/cp/{id}/")]);
        assert!(!checkpoints.trim().is_empty(), "the checkpoint refs of step 4");
    }

    /// 7.9, 7.8: a finish of a move that was cancelled here is `NOT_OPEN`.
    #[tokio::test(flavor = "multi_thread")]
    async fn e809a_cancelled_move_not_open() {
        let two = Two::new().await;
        let (id, manifest) = opened(&two).await;
        ok("move_cancel", cancel(&two.target, &manifest.move_id).await);
        assert_eq!(move_state(&two.target, &manifest.move_id), MoveRowState::Cancelled);
        let error = refused("a finish of a cancelled move", in_finish(&two.target, &manifest.move_id).await);
        assert_error(&error, ErrorCode::FailedPrecondition, NOT_OPEN);
        assert!(row(&two.target, &id).is_none());
    }

    /// 7.10: an intent `move_in` at step 4 that a start finds is closed, the
    /// move stays open, and nothing is removed.
    #[tokio::test(flavor = "multi_thread")]
    async fn e809a_start_at_step_4_closes() {
        let two = Two::new().await;
        let (id, manifest) = opened(&two).await;
        let intent = open_intent(&two.target, &id, 4);
        assert!(intent_at_start(&two.target.engine, intent).await.is_none(), "it does not go on");
        left_open(&two.target, &id, &manifest.move_id);
        for file in &manifest.files {
            let held = std::fs::metadata(move_folder(&two.target, &manifest.move_id).join(&file.name)).expect("kept");
            assert_eq!(held.len(), file.bytes, "{}", file.name);
        }
    }

    /// 7.10 (check of E809a): an intent `move_in` whose move ended is closed
    /// at a start, as a restore whose workspace is `READY` already: the stop
    /// came after step 14 marked the move finished and before it closed the
    /// intent, or a cancel ended the move. With no move of the workspace
    /// here at all, the intent stays (`e806c_start_keeps_move_intents_…`).
    #[tokio::test(flavor = "multi_thread")]
    async fn e809a_start_after_the_move_ended() {
        let w = EngineWorld::new("exit 1").await;
        for (state, step, closed) in [
            (Some(MoveRowState::Finished), 14, true),
            (Some(MoveRowState::Cancelled), 6, true),
            (None, 6, false),
        ] {
            let id = new_id();
            if let Some(state) = state {
                let row = MoveRow {
                    move_id: new_id(),
                    workspace_id: id.clone(),
                    side: MoveSide::In,
                    manifest: Vec::new(),
                    include_shared: Vec::new(),
                    target_host_id: String::new(),
                    organization_id: String::new(),
                    project_id: String::new(),
                    state,
                    created_ms: 1_000,
                    done_ms: Some(2_000),
                };
                w.store.lock().expect("lock").insert_move(&row).expect("the move");
            }
            let intent = open_intent(&w, &id, step);
            assert!(intent_at_start(&w.engine, intent).await.is_none(), "{state:?}: nothing goes on");
            assert_eq!(finish_intents(&w, &id).is_empty(), closed, "{state:?} at step {step}");
        }
    }

    /// 7.10: an intent `move_in` at step 5 goes on at a start once its row
    /// is there, and stays open; with an error on the row it waits for the
    /// owner, open; with no row of the move (a stop between the intent and
    /// the row) nothing was written: it is closed, the move stays open.
    #[tokio::test(flavor = "multi_thread")]
    async fn e809a_start_at_step_5() {
        let two = Two::new().await;
        let (id, manifest) = opened(&two).await;

        let intent = open_intent(&two.target, &id, 5);
        assert!(intent_at_start(&two.target.engine, intent).await.is_none());
        left_open(&two.target, &id, &manifest.move_id);

        let project = two.target.project("beta", "").await;
        let mut moving = pb::Workspace {
            workspace_id: id.clone(),
            project_id: project.project_id,
            name: manifest.name.clone(),
            branch: manifest.branch.clone(),
            state: WorkspaceState::Moving as i32,
            step: WorkspaceStep::MoveIn as i32,
            move_id: manifest.move_id.clone(),
            created_ms: 1_000,
            ..Default::default()
        };
        two.target
            .store
            .lock()
            .expect("lock")
            .insert_workspace(&moving)
            .expect("the row of step 5");
        let intent = open_intent(&two.target, &id, 5);
        let back = intent_at_start(&two.target.engine, intent.clone()).await;
        assert_eq!(back.map(|back| back.intent_id), Some(intent.intent_id.clone()), "it goes on");
        let open: Vec<u32> = finish_intents(&two.target, &id).iter().map(|intent| intent.step).collect();
        assert_eq!(open, [5], "the intent stays open");

        moving.error = Some(pb::Error {
            code: ErrorCode::ToolFailed as i32,
            message: "a step failed".into(),
        });
        two.target.store.lock().expect("lock").update_workspace(&moving).expect("the error");
        assert!(
            intent_at_start(&two.target.engine, intent).await.is_none(),
            "it waits for the owner"
        );
        let open: Vec<u32> = finish_intents(&two.target, &id).iter().map(|intent| intent.step).collect();
        assert_eq!(open, [5], "the intent stays open");
        assert_eq!(move_state(&two.target, &manifest.move_id), MoveRowState::Open);
    }
}
