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

use std::path::PathBuf;

use pitwall_core::EngineError;
use pitwall_protocol::not_built;
use pitwall_protocol::pb;
use pitwall_store::{IntentRow, MoveRow, ProjectRow};

use crate::engine::Engine;
use crate::move_package::MoveRows;

/// The texts of 7.8 that a client reads.
pub const NOT_COMPLETE: &str = "the package is not complete";
pub const DAMAGED_ON_THE_WAY: &str = "a file of the package was damaged on the way: it is sent again";
pub const ORIGIN_LACKS: &str = "origin lacks commits that the package needs: cancel, then move again with the whole history";
/// Followed by the branch and `BRANCH_HAS_MORE`.
pub const BRANCH_ON_HOST: &str = "the branch ";
pub const BRANCH_HAS_MORE: &str = " on this host has commits that the moved workspace does not have";

/// What the steps of `move_in_finish` share from step 6 on (cards E809b and
/// E809c). Made again from the store and the disk at each run, so a resend
/// or a start goes on from any step.
// Made by `move_in_finish` (card E809a) once that card is built.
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
        let _ = ask;
        not_built("E809a")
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
    let _ = (engine, intent);
    not_built("E809a")
}

/// Goes on with `move_in_finish` from the step of `intent`, once the engine
/// is whole. A failure is written to the workspace row and logged.
pub(crate) async fn go_on(engine: Engine, intent: IntentRow) {
    let _ = (engine, intent);
    not_built("E809a")
}
