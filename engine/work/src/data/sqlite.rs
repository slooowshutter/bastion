//! Card E1303 (the signatures by E1301). The SQLite driver of the database
//! browser (CONTRACTS-13.md 3.3 and 3.5 to 3.11).
//!
//! **Who calls.** The frame (`mod.rs`) has checked the device (3.1 rule 1),
//! the workspace (rule 3), the connection (rule 4), the `run_id` (rule 5)
//! and what of a request needs no driver: the lengths and NULs of 3.7 and
//! 3.8, the count of filters, `UNSPECIFIED` operators. It gives the file as
//! a `Target`, and a run as a `Run` that is in the register from before the
//! call until after it (3.10).
//!
//! **Stopping.** A function that runs a statement for a `Run` gives the run
//! what stops it with `Run::set_stop` as soon as the statement can be
//! stopped: the connection's interrupt. It reads `Run::stopped` before a
//! statement it has not started yet.
//!
//! **Off the runtime.** All the work on a file runs in `spawn_blocking`
//! (3.3).

use std::path::Path;

use pitwall_core::EngineError;
use pitwall_protocol::{not_built, pb};
use pitwall_store::ProjectRow;

use super::Run;

/// The SQLite connections of the engine (3.3): one for each workspace and
/// file, opened by `rusqlite` with `SQLITE_OPEN_READ_ONLY` and
/// `SQLITE_OPEN_NO_MUTEX`, then `PRAGMA query_only = ON` and a busy timeout
/// of `DATA_SQLITE_BUSY_TIMEOUT`, and the schema kept for each (3.5). Closed
/// as a Postgres session is: after `DATA_IDLE_CLOSE` with no command, when
/// the file leaves the finder's answer (`forget`), and when the engine stops
/// (this value is dropped). Card E1303 adds its fields.
#[derive(Default)]
pub(crate) struct Sessions {
    _private: (),
}

/// One SQLite file of a workspace, as the frame gives it.
// The fields are read by card E1303.
#[allow(dead_code)]
pub(crate) struct Target<'a> {
    /// Connections are kept for each workspace and file (3.3).
    pub(crate) workspace_id: &'a str,
    /// `DataConnection.connection_id` (2.7).
    pub(crate) connection_id: &'a str,
    /// The folder of the workspace, and its project: `path` is resolved in
    /// it by the path rule (CONTRACTS-6.md 3.1, `files::resolve`), so no
    /// link leads out of the workspace.
    pub(crate) folder: &'a Path,
    pub(crate) project: &'a ProjectRow,
    /// The file, relative to the folder of the workspace: also its address
    /// (2.5).
    pub(crate) path: &'a str,
}

impl Sessions {
    /// `read_data_schema` (3.5). The schema kept for the file answers with
    /// no query, unless `read.refresh` is true or the connection closed
    /// since. Else one namespace `main`: the objects of `sqlite_schema`
    /// (`table` and `view`, not names that start with `sqlite_`), the
    /// columns of `pragma_table_xinfo` (hidden ones left out) with the
    /// declared type as written, `has_estimate` false, no enums; `server` is
    /// `SQLite <sqlite_version()>`; at most `DATA_SCHEMA_OBJECTS_MAX`
    /// objects and `DATA_RESULT_BYTES` (then `cut`). The answer is kept.
    ///
    /// A file that does not open: `TOOL_FAILED` "Could not connect to
    /// <address>: <reason>." (3.1 rule 6).
    pub(crate) async fn read_data_schema(&self, target: &Target<'_>, read: &pb::ReadDataSchema) -> Result<pb::DataSchema, EngineError> {
        let _ = (target, read);
        not_built("E1303")
    }

    /// `read_data_structure` (3.6): the object must be in the kept schema,
    /// else `NOT_FOUND` "No table <namespace>.<name>. Refresh the schema."
    /// Then the fields of the SQLite column of 3.6.
    pub(crate) async fn read_data_structure(
        &self,
        target: &Target<'_>,
        read: &pb::ReadDataStructure,
    ) -> Result<pb::DataStructure, EngineError> {
        let _ = (target, read);
        not_built("E1303")
    }

    /// `read_data_rows` (3.7) for `run`: the object and every column named
    /// must be in the kept schema (`NOT_FOUND` as 3.6, `INVALID_ARGUMENT` for
    /// a column); the one `SELECT` of 3.7 with names from the kept schema in
    /// `"…"` and each value bound as `?`; the order of rule 2 (`rowid` for a
    /// table with one and no primary key); `LIMIT DATA_PAGE_ROWS + 1`; the
    /// answer with the columns of the schema, at most `DATA_PAGE_ROWS` rows,
    /// `more`, `elapsed_ms`. A failed statement, a run longer than
    /// `DATA_QUERY_TIMEOUT` and a stop are `DataResult.error` (3.11).
    pub(crate) async fn read_data_rows(
        &self,
        target: &Target<'_>,
        run: &Run,
        read: &pb::ReadDataRows,
    ) -> Result<pb::DataResult, EngineError> {
        let _ = (target, run, read);
        not_built("E1303")
    }

    /// `run_data_query` (3.8) for `run`: one statement only (more than
    /// spaces and comments after the first: `INVALID_ARGUMENT` "Run one
    /// statement at a time."); at most `DATA_QUERY_ROWS_MAX` rows and
    /// `DATA_RESULT_BYTES` (then `more`); columns with the declared type
    /// when SQLite knows it; `tag` `SELECT <n>` or the statement's first
    /// word.
    pub(crate) async fn run_data_query(
        &self,
        target: &Target<'_>,
        run: &Run,
        query: &pb::RunDataQuery,
    ) -> Result<pb::DataResult, EngineError> {
        let _ = (target, run, query);
        not_built("E1303")
    }

    /// `read_data_cell` (3.9) for `run`: the object needs a primary key
    /// (else `FAILED_PRECONDITION` "This table has no primary key."),
    /// `read.key` one text for each key column (else `INVALID_ARGUMENT`),
    /// each bound as `?`. One column, one row (none when the row is gone),
    /// the cell cut at `DATA_CELL_FULL_MAX_BYTES`.
    pub(crate) async fn read_data_cell(
        &self,
        target: &Target<'_>,
        run: &Run,
        read: &pb::ReadDataCell,
    ) -> Result<pb::DataResult, EngineError> {
        let _ = (target, run, read);
        not_built("E1303")
    }

    /// Closes the connections, and drops the kept schema, of the files
    /// `gone` of the workspace `workspace_id`: they left the finder's answer
    /// (3.2). `gone` holds `connection_id`s, never empty. A failure is
    /// logged with its cause.
    pub(crate) async fn forget(&self, workspace_id: &str, gone: &[String]) {
        let _ = (workspace_id, gone);
        not_built("E1303")
    }
}
