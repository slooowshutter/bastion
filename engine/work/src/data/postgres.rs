//! Card E1302 (the signatures by E1301). The Postgres driver of the
//! database browser (CONTRACTS-13.md 3.3 to 3.11, and the TLS of 3.4).
//!
//! **Who calls.** The frame (`mod.rs`) has checked the device (3.1 rule 1),
//! the workspace (rule 3), the connection (rule 4), the `run_id` (rule 5)
//! and what of a request needs no driver: the lengths and NULs of 3.7 and
//! 3.8, the count of filters, `UNSPECIFIED` operators. It gives the
//! connection as a `Target`, and a run as a `Run` that is in the register
//! from before the call until after it (3.10).
//!
//! **Stopping.** A function that runs a statement for a `Run` gives the run
//! what stops it with `Run::set_stop` as soon as the statement can be
//! stopped: a cancel request with the session's cancel token and its TLS
//! mode. It reads `Run::stopped` before a statement it has not sent yet.
//!
//! **Secrets.** `Target::url` holds the password. It never reaches a log, an
//! error or an answer; a `<reason>` of the driver never holds it (3.1 rule
//! 6).

use pitwall_core::EngineError;
use pitwall_protocol::{not_built, pb};

use super::Run;
use super::address::PgUrl;

/// The Postgres sessions of the engine (3.3): at most two for each
/// workspace and connection, browse and console, and the schema kept for
/// each connection (3.5). Closed after `DATA_IDLE_CLOSE` with no command,
/// when the connection leaves the finder's answer (`forget`), and when the
/// engine stops (this value is dropped). Card E1302 adds its fields.
#[derive(Default)]
pub(crate) struct Sessions {
    _private: (),
}

/// One Postgres connection of a workspace, as the frame gives it.
// The fields are read by card E1302.
#[allow(dead_code)]
pub(crate) struct Target<'a> {
    /// Sessions are kept for each workspace and connection (3.3).
    pub(crate) workspace_id: &'a str,
    /// `DataConnection.connection_id` (2.7).
    pub(crate) connection_id: &'a str,
    /// The address of 2.7, with no password: the `<address>` of
    /// "Could not connect to <address>: <reason>." (3.1 rule 6).
    pub(crate) address: &'a str,
    /// What the finder read of the address (3.4), with the password: the
    /// address of the connection's first source, or of its direct source
    /// (2.4).
    pub(crate) url: &'a PgUrl,
}

impl Sessions {
    /// `read_data_schema` (3.5). The schema kept for the connection answers
    /// with no query, unless `read.refresh` is true or the browse session
    /// closed since. Else, on the browse session (opened now if it is not,
    /// 3.3): one round trip on the catalog as one simple query of several
    /// `SELECT`s, plus `server_version`, in the transaction of 3.3; the
    /// namespaces, objects, columns and enums of 3.5, at most
    /// `DATA_SCHEMA_OBJECTS_MAX` objects and `DATA_RESULT_BYTES` (then
    /// `cut`); `server` is `PostgreSQL <server_version>`. The answer is kept.
    ///
    /// A session that does not open: `TOOL_FAILED` "Could not connect to
    /// <address>: <reason>." (3.1 rule 6); an address with a certificate
    /// parameter or an unknown `sslmode`: `TOOL_FAILED` with the texts of
    /// 3.4.
    pub(crate) async fn read_data_schema(&self, target: &Target<'_>, read: &pb::ReadDataSchema) -> Result<pb::DataSchema, EngineError> {
        let _ = (target, read);
        not_built("E1302")
    }

    /// `read_data_structure` (3.6): the object `read.namespace`.`read.name`
    /// must be in the kept schema, else `NOT_FOUND` "No table
    /// <namespace>.<name>. Refresh the schema." Then one round trip on the
    /// browse session (one simple query of several `SELECT`s): the fields of
    /// the Postgres column of 3.6.
    pub(crate) async fn read_data_structure(
        &self,
        target: &Target<'_>,
        read: &pb::ReadDataStructure,
    ) -> Result<pb::DataStructure, EngineError> {
        let _ = (target, read);
        not_built("E1302")
    }

    /// `read_data_rows` (3.7) for `run`, on the browse session: the object
    /// and every column named must be in the kept schema (`NOT_FOUND` as
    /// 3.6, `INVALID_ARGUMENT` for a column); the one `SELECT` of 3.7, names
    /// from the kept schema in `"…"` and values as `'…'` literals (rules 4
    /// and 5), `LIMIT DATA_PAGE_ROWS + 1`; the answer with the columns of the
    /// schema, at most `DATA_PAGE_ROWS` rows, `more`, `elapsed_ms`. A failed
    /// statement, a timeout and a stop are `DataResult.error` (3.11).
    pub(crate) async fn read_data_rows(
        &self,
        target: &Target<'_>,
        run: &Run,
        read: &pb::ReadDataRows,
    ) -> Result<pb::DataResult, EngineError> {
        let _ = (target, run, read);
        not_built("E1302")
    }

    /// `run_data_query` (3.8) for `run`, on the console session: `query.sql`
    /// as it is inside the transaction of 3.3, the rows read as they come
    /// (`simple_query_raw`), at most `DATA_QUERY_ROWS_MAX` and
    /// `DATA_RESULT_BYTES` (then `more`, a cancel request, and the session
    /// closed); the first result that gives rows, `notice` when the text held
    /// several statements, `tag` of the last. Columns have names only.
    pub(crate) async fn run_data_query(
        &self,
        target: &Target<'_>,
        run: &Run,
        query: &pb::RunDataQuery,
    ) -> Result<pb::DataResult, EngineError> {
        let _ = (target, run, query);
        not_built("E1302")
    }

    /// `read_data_cell` (3.9) for `run`, on the browse session: the object
    /// needs a primary key (else `FAILED_PRECONDITION` "This table has no
    /// primary key."), `read.key` one text for each key column (else
    /// `INVALID_ARGUMENT`); `SELECT <column> FROM <object> WHERE <key col> =
    /// <lit> AND …` by rules 3.7.4 and 3.7.5. One column, one row (none when
    /// the row is gone), the cell cut at `DATA_CELL_FULL_MAX_BYTES`.
    pub(crate) async fn read_data_cell(
        &self,
        target: &Target<'_>,
        run: &Run,
        read: &pb::ReadDataCell,
    ) -> Result<pb::DataResult, EngineError> {
        let _ = (target, run, read);
        not_built("E1302")
    }

    /// Closes the sessions, and drops the kept schema, of the connections
    /// `gone` of the workspace `workspace_id`: they left the finder's answer
    /// (3.2). `gone` holds `connection_id`s, never empty. A failure is
    /// logged with its cause.
    pub(crate) async fn forget(&self, workspace_id: &str, gone: &[String]) {
        let _ = (workspace_id, gone);
        not_built("E1302")
    }
}
