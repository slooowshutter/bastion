//! Card E806c. The source of a move, the end: `move_read`,
//! `move_out_finish`, `move_cancel` of a move whose row here is of the side
//! `out`, and what a start of the engine does with an intent `move_out`
//! (CONTRACTS-8.md 7.6, 7.8, 7.9, 7.10).

use pitwall_core::EngineError;
use pitwall_protocol::not_built;
use pitwall_protocol::pb;
use pitwall_store::{IntentRow, MoveRow};

use crate::engine::Engine;

/// The text of a cancel or a finish of a move that finished here (7.9).
pub const FINISHED: &str = "the move finished on this host";
/// The text of `move_read` or `move_out_finish` of a move that is not
/// prepared here as `out` (7.6, 7.8).
pub const NOT_PREPARED: &str = "the move is not prepared on this host";

impl Engine {
    /// `move_read` (7.6): at most `MOVE_CHUNK_BYTES` of the file `file` of
    /// the package from `offset`, read on a blocking thread; empty `data` at
    /// or past its end. `NOT_FOUND`: no move with this ID here, or a `file`
    /// that is not in its stored manifest. `FAILED_PRECONDITION`
    /// `NOT_PREPARED`: the move is not prepared here as `out` (no manifest
    /// yet, finished, cancelled, or a row of the side `in`).
    pub(crate) async fn move_read(&self, ask: pb::MoveRead) -> Result<pb::MoveChunk, EngineError> {
        let _ = ask;
        not_built("E806c")
    }

    /// `move_out_finish` (7.8), once the target answered `READY` (the app
    /// sends it; the source trusts it). Refused (`FAILED_PRECONDITION`
    /// `NOT_PREPARED`) unless the move is prepared here; `NOT_FOUND` for no
    /// such move. A finished move answers the workspace as it is. Steps,
    /// with the intent `move_out` at step 6: state `MOVED`,
    /// `moved_to_host_id` the `target_host_id` of the row, `moved_ms` now,
    /// `move_id` cleared, no step; the port block free (the unique index of
    /// ports leaves out `MOVED`); `state/moves/<move_id>/` removed except
    /// `lost.json`; the row `finished` (it keeps the manifest); the intent
    /// closed; the workspace published. The worktree stays as the old copy.
    pub(crate) async fn move_out_finish(&self, ask: pb::MoveOutFinish) -> Result<pb::Workspace, EngineError> {
        let _ = ask;
        not_built("E806c")
    }

    /// `move_cancel` of a move whose row here is of the side `out` (7.9):
    /// while it is open (prepared or in steps 1 to 5 of prepare),
    /// `move_out_back`; a cancelled row: done; a finished row:
    /// `FAILED_PRECONDITION` `FINISHED`.
    pub(crate) async fn move_cancel_out(&self, row: &MoveRow) -> Result<(), EngineError> {
        let _ = row;
        not_built("E806c")
    }
}

/// An intent `move_out` that a start of the engine finds (7.10), before the
/// chats are read. At steps 1 to 4: back to `READY` (`move_out_back`), the
/// answer `None`. At step 5: the move stays prepared, the intent open, the
/// answer `None`. At step 6: the answer is the intent, and `go_on` runs
/// `move_out_finish` beside the start. Nothing is removed but what
/// `move_out_back` removes. A failure is logged with its cause and leaves
/// the intent open.
pub(crate) async fn intent_at_start(engine: &Engine, intent: IntentRow) -> Option<IntentRow> {
    let _ = (engine, intent);
    not_built("E806c")
}

/// Goes on with `move_out_finish` from step 6 for an intent that
/// `intent_at_start` answered, once the engine is whole. A failure is
/// logged with its cause.
pub(crate) async fn go_on(engine: Engine, intent: IntentRow) {
    let _ = (engine, intent);
    not_built("E806c")
}
