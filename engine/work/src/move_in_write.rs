//! Card E808b. The target of a move: `move_write`, and `move_cancel` of a
//! move whose row here is of the side `in` (CONTRACTS-8.md 7.6, 7.9).
//!
//! `received` of a file is its length on the disk, in
//! `state/moves/<move_id>/<file>`: there is no other record (7.6).

use pitwall_core::EngineError;
use pitwall_protocol::not_built;
use pitwall_protocol::pb;
use pitwall_store::MoveRow;

use crate::engine::Engine;

/// The text of a cancel from step 5 of `move_in_finish` on (7.9).
pub const PAST_CANCEL: &str = "the move is past the point where it can be cancelled on this host: finish it, or remove the half-made copy";
/// The text of a write to a move that is not open here (7.6).
pub const NOT_OPEN: &str = "the move is not open on this host";

impl Engine {
    /// `move_write` (7.6). `NOT_FOUND`: no move with this ID here, or a
    /// `file` that is not in its stored manifest. `FAILED_PRECONDITION`
    /// `NOT_OPEN`: the row is not open, or is of the side `out`, or
    /// `move_in_finish` began. `INVALID_ARGUMENT`: `data` above
    /// `MOVE_CHUNK_BYTES`, or `offset + data` above the size of that file in
    /// the manifest. `offset` not equal to the length of the file on the disk
    /// now: nothing is written, `written` false, `received` that length. Else
    /// the bytes are appended (the file is made with mode 0600 at offset 0),
    /// `written` true, and the file gets `fsync` when it reaches its size.
    /// The write runs on a blocking thread. Data is never logged.
    pub(crate) async fn move_write(&self, ask: pb::MoveWrite) -> Result<pb::MoveWritten, EngineError> {
        let _ = ask;
        not_built("E808b")
    }

    /// `move_cancel` of a move whose row here is of the side `in` (7.9).
    /// Open and `move_in_finish` not at step 5: `state/moves/<move_id>/` and
    /// `refs/pitwall/move/<move_id>/head` (in the main folder of the project,
    /// when one is known) removed, the row `cancelled`, an intent `move_in`
    /// of the move closed; a project made in step 3 and the checkpoint refs
    /// of step 4 stay. From step 5 on: `FAILED_PRECONDITION` `PAST_CANCEL`.
    /// Finished: `FAILED_PRECONDITION` `move_out_end::FINISHED`. Cancelled:
    /// done. Also used by `move_in_begin` for a stale move (7.7 step 4).
    pub(crate) async fn move_cancel_in(&self, row: &MoveRow) -> Result<(), EngineError> {
        let _ = row;
        not_built("E808b")
    }
}
