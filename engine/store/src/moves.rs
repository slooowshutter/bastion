//! Card E806a. The table `move` (CONTRACTS-8.md 10.1): one move of one
//! workspace, on one side. Migration `0006_part8.sql` makes it.
//!
//! The source writes its row at step 1 of `move_out_prepare` (7.3), the
//! target at step 5 of `move_in_begin` (7.7). A row is `open` until the move
//! is `finished` or `cancelled`, and stays after that: a finished row of the
//! source keeps the manifest that "Remove the old copy" compares with (7.12),
//! and a target answers the `state` of a `move_id` that it knows (7.7 step 1).
//! The unique index `move_open` allows one open move of a workspace on each
//! side.

use pitwall_protocol::not_built;

use crate::{Result, Store};

/// Which side of a move a row is: the column `side`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum MoveSide {
    /// `out`: this host is the source.
    Out,
    /// `in`: this host is the target.
    In,
}

/// The column `state` of a row.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum MoveRowState {
    /// `open`: the move runs, or stopped and can go on.
    Open,
    /// `finished`: `move_out_finish` (source) or step 14 of `move_in_finish`
    /// (target) ended it.
    Finished,
    /// `cancelled`: `move_cancel`, a stale move (7.7 step 4), the way back
    /// to `READY` of a source (7.3), or the removal of a half-made copy
    /// (7.9).
    Cancelled,
}

/// One row of `move`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MoveRow {
    pub move_id: String,
    pub workspace_id: String,
    pub side: MoveSide,
    /// The encoded `pb::MoveManifest`. Empty on the source until step 5 of
    /// `move_out_prepare`.
    pub manifest: Vec<u8>,
    /// Source: the entries of `include_shared` of the prepare (the column
    /// holds them as a JSON array of texts).
    pub include_shared: Vec<String>,
    /// Source: the `Welcome.host_id` of the target, which `move_out_finish`
    /// writes as `moved_to_host_id`.
    pub target_host_id: String,
    /// Target: `organization_id` of the `move_in_begin` that opened it.
    pub organization_id: String,
    /// Target: `project_id` of that `move_in_begin`. Empty: none chosen.
    pub project_id: String,
    pub state: MoveRowState,
    pub created_ms: u64,
    /// When it was finished or cancelled. `None` while it is open.
    pub done_ms: Option<u64>,
}

impl Store {
    /// Writes a new row as it is given. `StoreError::Exists` when a row has
    /// that `move_id`, or when the workspace has an open move on that side
    /// already (the index `move_open`); nothing is written then. A value that
    /// does not fit its column (a time above `i64::MAX`) is
    /// `StoreError::Invalid`.
    pub fn insert_move(&self, row: &MoveRow) -> Result<()> {
        let _ = row;
        not_built("E806a")
    }

    /// The row of `move_id`, in any state. `None` for no such row.
    pub fn move_row(&self, move_id: &str) -> Result<Option<MoveRow>> {
        let _ = move_id;
        not_built("E806a")
    }

    /// The open row of a workspace on one side. `None` when it has none.
    pub fn open_move_of(&self, workspace_id: &str, side: MoveSide) -> Result<Option<MoveRow>> {
        let _ = (workspace_id, side);
        not_built("E806a")
    }

    /// The newest finished row of a workspace on one side (the greatest
    /// `done_ms`): the move that made a `MOVED` row, for "Remove the old
    /// copy" (7.12). `None` when it has none.
    pub fn finished_move_of(&self, workspace_id: &str, side: MoveSide) -> Result<Option<MoveRow>> {
        let _ = (workspace_id, side);
        not_built("E806a")
    }

    /// Every row, in the order of `created_ms`, then of the ID: for the
    /// check `moves` of `doctor` (7.10) and for the tests.
    pub fn moves(&self) -> Result<Vec<MoveRow>> {
        not_built("E806a")
    }

    /// Sets the manifest of an open row (step 5 of `move_out_prepare`).
    /// `StoreError::NotFound` for no such row, `StoreError::Refused` for a
    /// row that is not open.
    pub fn set_move_manifest(&self, move_id: &str, manifest: &[u8]) -> Result<()> {
        let _ = (move_id, manifest);
        not_built("E806a")
    }

    /// Ends an open row: `state` becomes `finished` or `cancelled` (never
    /// `open`: `StoreError::Invalid`) and `done_ms` is set. A row that is
    /// ended already keeps its state and its time, and this is no error: a
    /// step that runs again ends here too. `StoreError::NotFound` for no
    /// such row.
    pub fn end_move(&self, move_id: &str, state: MoveRowState, now_ms: u64) -> Result<()> {
        let _ = (move_id, state, now_ms);
        not_built("E806a")
    }
}
