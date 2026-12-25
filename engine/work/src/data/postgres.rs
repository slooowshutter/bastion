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
//!
//! **SQL.** Only the simple query protocol (decision 1): each command is one
//! text, `prefix` then its statements, read to its end, then `ROLLBACK`.
//! A name or a value of a request becomes SQL only through `ident` and
//! `literal` (3.7 rules 4 and 5); names come from the kept schema.

use std::collections::HashMap;
use std::pin::pin;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use bastion_core::EngineError;
use bastion_core::limits::{
    DATA_CELL_FULL_MAX_BYTES, DATA_CELL_MAX_BYTES, DATA_CONNECT_TIMEOUT, DATA_IDLE_CLOSE, DATA_PAGE_ROWS, DATA_QUERY_ROWS_MAX,
    DATA_QUERY_TIMEOUT, DATA_RESULT_BYTES, DATA_SCHEMA_OBJECTS_MAX,
};
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use futures_util::StreamExt;
use prost::Message;
use tokio::sync::{Mutex as Turn, MutexGuard as TurnGuard};
use tokio_postgres::config::SslMode;
use tokio_postgres::error::{DbError, ErrorPosition};
use tokio_postgres::{CancelToken, Client, SimpleQueryMessage, SimpleQueryRow};

use super::address::{PgHost, PgUrl};
use super::postgres_tls::{self, Tls};
use super::{Run, Stop, ident, key_columns, lock, result_column};
use crate::helpers::field_len;

/// The text of 3.4 for an address with a certificate parameter.
const CERTIFICATE: &str = "This address needs a certificate file (sslcert, sslkey or sslrootcert), which Bastion cannot use yet.";
/// The text of 3.9 for an object with no primary key.
const NO_KEY: &str = "This table has no primary key.";
/// The `notice` of a console text with several statements (3.8).
const ONLY_FIRST: &str = "Only the first result is shown.";
/// Postgres's own answer to a cancel request (3.11): a stop answers so
/// also when it came before the statement was sent.
const STOPPED: &str = "canceling statement due to user request";
const QUERY_CANCELED: &str = "57014";
/// The statements of `prefix`, before the command's own.
const PREFIX_STATEMENTS: usize = 3;
/// The answer to a console text with a statement that is not a read (3.8).
const NOT_A_READ: &str =
    "The console only reads, in a read-only transaction. It runs SELECT, WITH, VALUES, TABLE, EXPLAIN, SHOW, SET and RESET.";
/// Postgres's SQLSTATE for a write in a read-only transaction.
const READ_ONLY: &str = "25006";
/// The first keywords of every statement of Postgres (`gram.y`) that the
/// console refuses (3.8): all but `SELECT`, `WITH`, `VALUES`, `TABLE`,
/// `EXPLAIN`, `SHOW`, and `SET` and `RESET` of a setting that is not a
/// transaction's. A statement with another first word is a syntax error,
/// and Postgres then runs none of the text: it is sent, so the console
/// shows where the error is.
const NOT_READS: [&str; 45] = [
    "ABORT",
    "ALTER",
    "ANALYSE",
    "ANALYZE",
    "BEGIN",
    "CALL",
    "CHECKPOINT",
    "CLOSE",
    "CLUSTER",
    "COMMENT",
    "COMMIT",
    "COPY",
    "CREATE",
    "DEALLOCATE",
    "DECLARE",
    "DELETE",
    "DISCARD",
    "DO",
    "DROP",
    "END",
    "EXECUTE",
    "FETCH",
    "GRANT",
    "IMPORT",
    "INSERT",
    "LISTEN",
    "LOAD",
    "LOCK",
    "MERGE",
    "MOVE",
    "NOTIFY",
    "PREPARE",
    "REASSIGN",
    "REFRESH",
    "REINDEX",
    "RELEASE",
    "REVOKE",
    "ROLLBACK",
    "SAVEPOINT",
    "SECURITY",
    "START",
    "TRUNCATE",
    "UNLISTEN",
    "UPDATE",
    "VACUUM",
];
/// What an answer holds besides its columns and rows: `more`,
/// `elapsed_ms`, `tag`, `notice`.
const ANSWER_ROOM: usize = 256;

/// The namespaces that are shown (3.5), as a condition on `n.nspname`.
const SHOWN_NAMESPACE: &str = "n.nspname NOT IN ('pg_catalog', 'information_schema', 'pg_toast') \
     AND left(n.nspname, 8) <> 'pg_temp_' AND left(n.nspname, 14) <> 'pg_toast_temp_'";

/// Numbers the sessions, so the idle watch of one never closes the next.
static SESSION_NUMBERS: AtomicU64 = AtomicU64::new(1);

/// The Postgres sessions of the engine (3.3): at most two for each
/// workspace and connection, browse and console, and the schema kept for
/// each connection (3.5). Closed after `DATA_IDLE_CLOSE` with no command,
/// when the connection leaves the finder's answer (`forget`), and when the
/// engine stops (this value is dropped).
pub(crate) struct Sessions {
    /// By workspace and connection.
    connections: Mutex<HashMap<(String, String), Arc<Kept>>>,
    /// `DATA_IDLE_CLOSE`; a test sets a shorter one.
    idle: Duration,
}

impl Default for Sessions {
    fn default() -> Sessions {
        Sessions {
            connections: Mutex::default(),
            idle: DATA_IDLE_CLOSE,
        }
    }
}

/// One Postgres connection of a workspace, as the frame gives it.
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

/// What the engine keeps for one connection of one workspace.
#[derive(Default)]
struct Kept {
    /// Each session runs one command at a time: the next waits its turn.
    browse: Turn<Option<Session>>,
    console: Turn<Option<Session>>,
    /// The kept schema (3.5): until `refresh` or `forget`, not when an idle
    /// session closes.
    schema: Mutex<Option<pb::DataSchema>>,
}

#[derive(Debug, Clone, Copy)]
enum Role {
    /// Schema, structure, rows and cells.
    Browse,
    /// `run_data_query`.
    Console,
}

impl Kept {
    fn turn(&self, role: Role) -> &Turn<Option<Session>> {
        match role {
            Role::Browse => &self.browse,
            Role::Console => &self.console,
        }
    }
}

/// An open session.
struct Session {
    client: Client,
    /// For its cancel requests: the session's TLS mode.
    tls: Tls,
    /// The task that drives the connection.
    connection: tokio::task::JoinHandle<()>,
    /// The end of its last command.
    used: Instant,
    number: u64,
}

impl Session {
    /// Closes the session at once, its statement cancelled: the rest of a
    /// result cannot be skipped (3.8).
    fn close_now(self) {
        let stop = stopper(&self);
        stop();
        self.connection.abort();
    }
}

/// How much of a command's answer is kept.
struct Limits {
    /// The text of one cell (3.11).
    cell: usize,
    /// Rows kept of one statement.
    rows: usize,
    /// Encoded bytes of the kept statement's column names and rows.
    bytes: usize,
    /// Only the first statement that gives rows keeps them (3.8).
    first_only: bool,
    /// At a limit, stop reading (the console, 3.8); else the rest is read
    /// and dropped, and the session stays.
    stop: bool,
}

/// A catalog read keeps everything: its size is the catalog's.
const CATALOG: Limits = Limits {
    cell: usize::MAX,
    rows: usize::MAX,
    bytes: usize::MAX,
    first_only: false,
    stop: false,
};

/// What a command's text gave, the prefix left out.
#[derive(Default)]
struct Batch {
    /// One for each statement read, in order.
    results: Vec<Output>,
    /// The first statement error (3.11).
    error: Option<pb::DataQueryError>,
    /// Rows were left out at a limit.
    more: bool,
    /// The reading stopped at the cap: the session is closed (3.8).
    cut_short: bool,
    /// The first row kept passes the limit alone.
    too_big: bool,
    /// The `ROLLBACK` failed: the session is closed.
    broken: bool,
    elapsed_ms: u32,
}

/// What one statement gave.
#[derive(Default)]
struct Output {
    /// Its column names, when it gave rows.
    columns: Option<Vec<String>>,
    rows: Vec<pb::DataRow>,
    /// The encoded bytes of the names and the rows kept.
    bytes: usize,
}

impl Sessions {
    /// Sessions closed after `idle` with no command, for a test.
    #[cfg(test)]
    fn with_idle(idle: Duration) -> Sessions {
        Sessions {
            idle,
            ..Sessions::default()
        }
    }

    /// `read_data_schema` (3.5). The schema kept for the connection answers
    /// with no query, unless `read.refresh` is true. Else, on the browse
    /// session (opened now if it is not, 3.3): one round trip on the
    /// catalog as one simple query of several `SELECT`s, plus
    /// `server_version`, in the transaction of 3.3; the namespaces, objects,
    /// columns and enums of 3.5, at most `DATA_SCHEMA_OBJECTS_MAX` objects
    /// and `DATA_RESULT_BYTES` (then `cut`); `server` is `PostgreSQL
    /// <server_version>`. The answer is kept until `refresh` or `forget`.
    ///
    /// A session that does not open: `TOOL_FAILED` "Could not connect to
    /// <address>: <reason>." (3.1 rule 6); an address with a certificate
    /// parameter or an unknown `sslmode`: `TOOL_FAILED` with the texts of
    /// 3.4.
    pub(crate) async fn read_data_schema(&self, target: &Target<'_>, read: &pb::ReadDataSchema) -> Result<pb::DataSchema, EngineError> {
        let kept = self.kept(target);
        if !read.refresh
            && let Some(schema) = lock(&kept.schema).clone()
        {
            return Ok(schema);
        }
        let batch = self.command(&kept, Role::Browse, target, None, &schema_sql(), &CATALOG).await?;
        let schema = schema_of(catalog(batch)?)?;
        *lock(&kept.schema) = Some(schema.clone());
        Ok(schema)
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
        let kept = self.kept(target);
        let (namespace, object) = kept_object(&kept, &read.namespace, &read.name)?;
        let sql = structure_sql(&namespace, &object.name);
        let batch = self.command(&kept, Role::Browse, target, None, &sql, &CATALOG).await?;
        let structure = structure_of(object, catalog(batch)?)?.ok_or_else(|| no_table(&read.namespace, &read.name))?;
        checked("read_data_structure", structure)
    }

    /// `read_data_rows` (3.7) for `run`, on the browse session: the object
    /// and every column named must be in the kept schema (`NOT_FOUND` as
    /// 3.6, `INVALID_ARGUMENT` for a column); the one `SELECT` of 3.7, names
    /// from the kept schema in `"…"` and values as `E'…'` literals (rules 4
    /// and 5), `LIMIT DATA_PAGE_ROWS + 1`; the answer with the columns of the
    /// schema, at most `DATA_PAGE_ROWS` rows and `DATA_RESULT_BYTES`,
    /// `more`, `elapsed_ms`. A failed statement, a timeout and a stop are
    /// `DataResult.error` (3.11). An `offset` above `i64::MAX` is
    /// `INVALID_ARGUMENT`; a first row that alone passes `DATA_RESULT_BYTES`
    /// is `INTERNAL`.
    pub(crate) async fn read_data_rows(
        &self,
        target: &Target<'_>,
        run: &Run,
        read: &pb::ReadDataRows,
    ) -> Result<pb::DataResult, EngineError> {
        let kept = self.kept(target);
        let (namespace, object) = kept_object(&kept, &read.namespace, &read.name)?;
        let sql = rows_sql(&namespace, &object, read)?;
        let columns: Vec<_> = object.columns.iter().map(result_column).collect();
        let limits = Limits {
            cell: DATA_CELL_MAX_BYTES,
            rows: DATA_PAGE_ROWS,
            bytes: room_for_rows(&columns),
            first_only: false,
            stop: false,
        };
        let batch = fits(
            "read_data_rows",
            self.command(&kept, Role::Browse, target, Some(run), &sql, &limits).await?,
        )?;
        checked("read_data_rows", page(columns, batch))
    }

    /// `run_data_query` (3.8) for `run`, on the console session. A text with
    /// a statement that is not a read (`refusal`) answers `DataResult.error`
    /// `25006` and sends nothing, not even a connect. Else `query.sql` as it
    /// is inside the transaction of 3.3, the rows read as they come
    /// (`simple_query_raw`), at most `DATA_QUERY_ROWS_MAX` and
    /// `DATA_RESULT_BYTES` (then `more`, a cancel request, and the session
    /// closed); the first statement that gives rows, else the last one,
    /// `notice` when the text held
    /// several statements, `tag` the first keyword of the statement that gave
    /// the answer and its row count. Columns have names only.
    pub(crate) async fn run_data_query(
        &self,
        target: &Target<'_>,
        run: &Run,
        query: &pb::RunDataQuery,
    ) -> Result<pb::DataResult, EngineError> {
        if let Some(error) = refusal(&query.sql) {
            return Ok(pb::DataResult {
                error: Some(error),
                ..Default::default()
            });
        }
        let kept = self.kept(target);
        let limits = Limits {
            cell: DATA_CELL_MAX_BYTES,
            rows: DATA_QUERY_ROWS_MAX,
            bytes: DATA_RESULT_BYTES - ANSWER_ROOM,
            first_only: true,
            stop: true,
        };
        let batch = fits(
            "run_data_query",
            self.command(&kept, Role::Console, target, Some(run), &query.sql, &limits).await?,
        )?;
        checked("run_data_query", console_answer(&query.sql, batch))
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
        let kept = self.kept(target);
        let (namespace, object) = kept_object(&kept, &read.namespace, &read.name)?;
        let sql = cell_sql(&namespace, &object, read)?;
        let columns: Vec<_> = object
            .columns
            .iter()
            .filter(|column| column.name == read.column)
            .map(result_column)
            .collect();
        let limits = Limits {
            cell: DATA_CELL_FULL_MAX_BYTES,
            rows: 1,
            bytes: room_for_rows(&columns),
            first_only: false,
            stop: false,
        };
        let batch = fits(
            "read_data_cell",
            self.command(&kept, Role::Browse, target, Some(run), &sql, &limits).await?,
        )?;
        let mut answer = page(columns, batch);
        // One row at most: `more` would only say the key was not unique.
        answer.more = false;
        checked("read_data_cell", answer)
    }

    /// Closes the sessions, and drops the kept schema, of the connections
    /// `gone` of the workspace `workspace_id`: they left the finder's answer
    /// (3.2). `gone` holds `connection_id`s, never empty. A failure is
    /// logged with its cause.
    pub(crate) async fn forget(&self, workspace_id: &str, gone: &[String]) {
        let mut connections = lock(&self.connections);
        for connection_id in gone {
            // A command still running keeps its session until it answers.
            if connections.remove(&(workspace_id.to_string(), connection_id.clone())).is_some() {
                tracing::info!(
                    workspace_id,
                    connection_id,
                    "the postgres sessions of a connection that left the list are closed"
                );
            }
        }
    }

    fn kept(&self, target: &Target<'_>) -> Arc<Kept> {
        let key = (target.workspace_id.to_string(), target.connection_id.to_string());
        lock(&self.connections).entry(key).or_default().clone()
    }

    /// The session of `role`, opened now when it is not, held until the
    /// guard drops.
    async fn open<'k>(&self, kept: &'k Arc<Kept>, role: Role, target: &Target<'_>) -> Result<TurnGuard<'k, Option<Session>>, EngineError> {
        let mut turn = kept.turn(role).lock().await;
        if turn.as_ref().is_some_and(|session| session.client.is_closed()) {
            *turn = None;
        }
        if turn.is_none() {
            let session = connect(target).await?;
            self.watch(kept, role, session.number);
            *turn = Some(session);
        }
        Ok(turn)
    }

    /// Closes the session `number` once it had no command for `self.idle`
    /// (3.3). It waits for a running command, which counts as use.
    fn watch(&self, kept: &Arc<Kept>, role: Role, number: u64) {
        let (kept, idle) = (Arc::downgrade(kept), self.idle);
        tokio::spawn(async move {
            let mut wait = idle;
            loop {
                tokio::time::sleep(wait).await;
                let Some(kept) = kept.upgrade() else { return };
                let mut turn = kept.turn(role).lock().await;
                let Some(session) = turn.as_ref().filter(|session| session.number == number) else {
                    return;
                };
                match idle_left(session.used.elapsed(), idle) {
                    Some(left) => wait = left,
                    None => {
                        *turn = None;
                        tracing::info!(
                            number,
                            ?role,
                            "a postgres session closed after {} s with no command",
                            idle.as_secs()
                        );
                        return;
                    }
                }
            }
        });
    }

    /// Runs `sql` after the prefix on the session of `role`, reads it by
    /// `limits`, and rolls back (3.3). A session that broke, or a console
    /// run stopped at its cap, is closed.
    async fn command(
        &self,
        kept: &Arc<Kept>,
        role: Role,
        target: &Target<'_>,
        run: Option<&Run>,
        sql: &str,
        limits: &Limits,
    ) -> Result<Batch, EngineError> {
        if run.is_some_and(Run::stopped) {
            return Ok(Batch::stopped());
        }
        let mut turn = self.open(kept, role, target).await?;
        let Some(session) = turn.as_mut() else {
            return Err(EngineError::internal("a postgres session", "no session after opening one"));
        };
        let answer = send(session, run, sql, limits).await;
        session.used = Instant::now();
        match answer {
            Ok(batch) => {
                if (batch.cut_short || batch.broken)
                    && let Some(session) = turn.take()
                {
                    session.close_now();
                }
                Ok(batch)
            }
            Err(error) => {
                *turn = None;
                Err(tool_failed(format!("The session to {} ended: {}.", target.address, reason(&error))))
            }
        }
    }
}

/// How long a session may still stay idle; `None`: close it now.
fn idle_left(idle_for: Duration, idle: Duration) -> Option<Duration> {
    idle.checked_sub(idle_for).filter(|left| !left.is_zero())
}

/// Opens a session (3.3, 3.4) within `DATA_CONNECT_TIMEOUT`, with
/// `application_name` `bastion`.
async fn connect(target: &Target<'_>) -> Result<Session, EngineError> {
    let url = target.url;
    if url.has_certificate {
        return Err(tool_failed(CERTIFICATE));
    }
    let modes = postgres_tls::modes(&url.sslmode, &url.channel_binding).map_err(tool_failed)?;
    let failed = |reason: String| tool_failed(format!("Could not connect to {}: {reason}.", target.address));
    let mut config = tokio_postgres::Config::new();
    // libpq ignores `sslmode` on a Unix socket, which has no TLS.
    let ssl = match &url.host {
        PgHost::Tcp(name) => {
            config.host(name);
            modes.ssl
        }
        PgHost::Socket(folder) => {
            config.host_path(folder);
            SslMode::Disable
        }
    };
    config
        .port(url.port)
        .user(&url.user)
        .dbname(&url.database)
        .application_name("bastion")
        .ssl_mode(ssl)
        .channel_binding(modes.binding)
        .connect_timeout(DATA_CONNECT_TIMEOUT);
    if let Some(password) = &url.password {
        config.password(password.expose());
    }
    let tls = Tls::new(ssl, modes.check).await.map_err(failed)?;
    let deadline = tokio::time::Instant::now() + DATA_CONNECT_TIMEOUT;
    let (client, connection) = match open(&config, &tls, deadline).await {
        Ok(opened) => opened,
        // As libpq (3.4): with `prefer`, a TLS handshake that fails is
        // tried once more without TLS.
        Err(Some(error)) if ssl == SslMode::Prefer && postgres_tls::handshake_failed(&error) => {
            config.ssl_mode(SslMode::Disable);
            match open(&config, &tls, deadline).await {
                Ok(opened) => opened,
                Err(again) => return Err(failed(format!("{}; without TLS: {}", reason(&error), open_failure(again.as_ref())))),
            }
        }
        Err(error) => return Err(failed(open_failure(error.as_ref()))),
    };
    let number = SESSION_NUMBERS.fetch_add(1, Ordering::Relaxed);
    let connection = tokio::spawn(async move {
        if let Err(error) = connection.await {
            tracing::info!(number, error = %reason(&error), "a postgres session ended with an error");
        }
    });
    tracing::info!(connection_id = target.connection_id, number, "a postgres session opened");
    Ok(Session {
        client,
        tls,
        connection,
        used: Instant::now(),
        number,
    })
}

/// What a session's connection task drives.
type Opened = (
    Client,
    tokio_postgres::Connection<tokio_postgres::Socket, postgres_tls::Stream<tokio_postgres::Socket>>,
);

/// One try to open a session by `deadline`. `Err(None)`: no answer in
/// time.
async fn open(config: &tokio_postgres::Config, tls: &Tls, deadline: tokio::time::Instant) -> Result<Opened, Option<tokio_postgres::Error>> {
    match tokio::time::timeout_at(deadline, config.connect(tls.clone())).await {
        Ok(opened) => opened.map_err(Some),
        Err(_) => Err(None),
    }
}

/// The `<reason>` of a try of `open`.
fn open_failure(error: Option<&tokio_postgres::Error>) -> String {
    match error {
        Some(error) => reason(error),
        None => format!("no answer within {} seconds", DATA_CONNECT_TIMEOUT.as_secs()),
    }
}

/// What stops the statement of a session: a cancel request on a new
/// connection, with the session's TLS mode (3.10). It does not block.
fn stopper(session: &Session) -> Stop {
    let (token, tls) = (session.client.cancel_token(), session.tls.clone());
    let runtime = tokio::runtime::Handle::current();
    Box::new(move || drop(runtime.spawn(cancel(token, tls))))
}

async fn cancel(token: CancelToken, tls: Tls) {
    if let Err(error) = token.cancel_query(tls).await {
        tracing::warn!(error = %reason(&error), "a postgres cancel request failed");
    }
}

/// The start of every command's text (3.3).
fn prefix(timeout: Duration) -> String {
    format!(
        "BEGIN READ ONLY; SET LOCAL statement_timeout = {}; SET LOCAL standard_conforming_strings = on; ",
        timeout.as_millis()
    )
}

/// Sends `sql` after the prefix for `run`, reads its answer, and rolls
/// back. An `Err` is a session that broke.
async fn send(session: &Session, run: Option<&Run>, sql: &str, limits: &Limits) -> Result<Batch, tokio_postgres::Error> {
    if let Some(run) = run {
        // A stop that came while the run waited for its turn: nothing is
        // sent, and no cancel goes to the session, where it could stop the
        // next command.
        if run.stopped() {
            return Ok(Batch::stopped());
        }
        run.set_stop(stopper(session));
    }
    let started = Instant::now();
    let read = read_answer(&session.client, sql, limits).await;
    // A late stop must not cancel the next command of this session.
    if let Some(run) = run {
        run.set_stop(Box::new(|| {}));
    }
    let mut batch = read?;
    batch.elapsed_ms = u32::try_from(started.elapsed().as_millis()).unwrap_or(u32::MAX);
    if !batch.cut_short
        && let Err(error) = session.client.batch_execute("ROLLBACK").await
    {
        tracing::warn!(error = %reason(&error), "a postgres rollback failed; the session is closed");
        batch.broken = true;
    }
    Ok(batch)
}

/// Reads the answer of `prefix` and `sql` as it comes, by `limits`: to
/// its end, or to the cap when `limits.stop`.
async fn read_answer(client: &Client, sql: &str, limits: &Limits) -> Result<Batch, tokio_postgres::Error> {
    let prefix = prefix(DATA_QUERY_TIMEOUT);
    let mut stream = pin!(client.simple_query_raw(&format!("{prefix}{sql}")).await?);
    let mut batch = Batch::default();
    let mut current = Output::default();
    // Statements complete, the prefix's included.
    let mut done: usize = 0;
    let mut shown = None;
    while let Some(message) = stream.next().await {
        let index = done.checked_sub(PREFIX_STATEMENTS);
        match message {
            Ok(SimpleQueryMessage::RowDescription(columns)) => {
                if index.is_some() && shown.is_none() {
                    let names: Vec<String> = columns.iter().map(|column| column.name().to_string()).collect();
                    current.bytes = result_columns_len(&names);
                    current.columns = Some(names);
                }
            }
            Ok(SimpleQueryMessage::Row(row)) => {
                let Some(index) = index else { continue };
                // The console keeps the first statement that gives rows (3.8).
                if (limits.first_only && *shown.get_or_insert(index) != index) || batch.more {
                    continue;
                }
                let row = data_row(&row, limits.cell);
                let cost = field_len(row.encoded_len());
                if current.rows.len() >= limits.rows || current.bytes.saturating_add(cost) > limits.bytes {
                    // A first row that alone passes the limit can never be
                    // answered: `INTERNAL`, not an empty page (3.7 rule 6).
                    batch.too_big = current.rows.is_empty();
                    batch.more = true;
                    if limits.stop {
                        batch.cut_short = true;
                        batch.results.push(current);
                        return Ok(batch);
                    }
                    continue;
                }
                current.bytes += cost;
                current.rows.push(row);
            }
            Ok(SimpleQueryMessage::CommandComplete(_)) => {
                done += 1;
                if done > PREFIX_STATEMENTS {
                    batch.results.push(std::mem::take(&mut current));
                }
            }
            Ok(_) => {}
            // A statement error ends the text; the server still sends the
            // end of the answer, which is read.
            Err(error) => match error.as_db_error() {
                Some(db) => {
                    batch.error.get_or_insert_with(|| query_error(db, prefix.len()));
                    current = Output::default();
                }
                None => return Err(error),
            },
        }
    }
    Ok(batch)
}

impl Batch {
    /// The answer of a run stopped before its statement was sent (3.11).
    fn stopped() -> Batch {
        Batch {
            error: Some(pb::DataQueryError {
                message: STOPPED.to_string(),
                code: QUERY_CANCELED.to_string(),
                ..Default::default()
            }),
            ..Batch::default()
        }
    }
}

/// A statement error as 3.11 gives it. `position` counts from the start of
/// the command's own text, after the prefix of `offset` characters.
fn query_error(db: &DbError, offset: usize) -> pb::DataQueryError {
    let position = match db.position() {
        Some(ErrorPosition::Original(at)) => usize::try_from(*at)
            .ok()
            .and_then(|at| at.checked_sub(offset))
            .and_then(|at| u32::try_from(at).ok())
            .unwrap_or(0),
        _ => 0,
    };
    pb::DataQueryError {
        message: db.message().to_string(),
        detail: db.detail().unwrap_or_default().to_string(),
        hint: db.hint().unwrap_or_default().to_string(),
        position,
        code: db.code().code().to_string(),
    }
}

/// The driver's text of an error with its causes; a server's error is its
/// message (3.1 rule 6). The driver sends the password to the server only,
/// so no text of it holds the password.
fn reason(error: &tokio_postgres::Error) -> String {
    if let Some(db) = error.as_db_error() {
        return db.message().to_string();
    }
    let mut text = error.to_string();
    let mut cause = std::error::Error::source(error);
    while let Some(next) = cause {
        text = format!("{text}: {next}");
        cause = next.source();
    }
    text
}

fn tool_failed(message: impl Into<String>) -> EngineError {
    EngineError::new(ErrorCode::ToolFailed, message)
}

fn no_table(namespace: &str, name: &str) -> EngineError {
    EngineError::not_found(format!("No table {namespace}.{name}. Refresh the schema."))
}

/// A first row that alone passes `DATA_RESULT_BYTES` can never be
/// answered: `INTERNAL` (3.7 rule 6), unless a statement error came.
fn fits(what: &str, batch: Batch) -> Result<Batch, EngineError> {
    if batch.too_big && batch.error.is_none() {
        return Err(EngineError::internal(what, "one row alone is above DATA_RESULT_BYTES"));
    }
    Ok(batch)
}

/// An answer above `DATA_RESULT_BYTES` is `INTERNAL` (3.1 rule 7).
fn checked<T: Message>(what: &str, answer: T) -> Result<T, EngineError> {
    let bytes = answer.encoded_len();
    if bytes > DATA_RESULT_BYTES {
        return Err(EngineError::internal(
            what,
            format!("the answer is {bytes} bytes, above DATA_RESULT_BYTES"),
        ));
    }
    Ok(answer)
}

/// The bytes that the rows of an answer with `columns` may take.
fn room_for_rows(columns: &[pb::DataResultColumn]) -> usize {
    let columns: usize = columns.iter().map(|column| field_len(column.encoded_len())).sum();
    DATA_RESULT_BYTES.saturating_sub(columns + ANSWER_ROOM)
}

/// The bytes of console columns that hold names only.
fn result_columns_len(names: &[String]) -> usize {
    names.iter().map(|name| field_len(field_len(name.len()))).sum()
}

/// A row of Postgres's text values, each cut at `max` bytes (3.11).
fn data_row(row: &SimpleQueryRow, max: usize) -> pb::DataRow {
    let cells = (0..row.len())
        .map(|index| match row.try_get(index) {
            Ok(value) => cell(value, max),
            // Not UTF-8 (a `SQL_ASCII` database): the driver gives no
            // bytes of such a value, so it shows as one U+FFFD, cut, and
            // the session goes on (3.11).
            Err(error) => {
                tracing::debug!(error = %reason(&error), "a postgres value is not UTF-8");
                pb::DataCell {
                    text: char::REPLACEMENT_CHARACTER.to_string(),
                    cut: true,
                    ..Default::default()
                }
            }
        })
        .collect();
    pb::DataRow { cells }
}

/// A cell of 3.11: `NULL` apart from an empty text; the text cut at a
/// character boundary to `max` bytes; `bytes` the full length.
fn cell(value: Option<&str>, max: usize) -> pb::DataCell {
    let Some(text) = value else {
        return pb::DataCell {
            is_null: true,
            ..Default::default()
        };
    };
    let end = text.floor_char_boundary(max);
    pb::DataCell {
        text: text[..end].to_string(),
        is_null: false,
        cut: end < text.len(),
        bytes: text.len() as u64,
    }
}

/// A Postgres literal (3.7 rule 5): `E'…'`, every `\` and every `'`
/// doubled. An `E` string reads `\` as an escape whatever
/// `standard_conforming_strings` says; the `SET LOCAL` of `prefix` cannot
/// help, as Postgres reads the whole text before it runs its first
/// statement.
fn literal(value: &str) -> String {
    format!("E'{}'", value.replace('\\', "\\\\").replace('\'', "''"))
}

// ----------------------------------------------------- the kept schema

/// The object `namespace`.`name` of the kept schema, and the namespace's
/// name as kept.
fn kept_object(kept: &Kept, namespace: &str, name: &str) -> Result<(String, pb::DataObject), EngineError> {
    lock(&kept.schema)
        .as_ref()
        .and_then(|schema| schema.namespaces.iter().find(|kept| kept.name == namespace))
        .and_then(|kept| {
            let object = kept.objects.iter().find(|object| object.name == name)?;
            Some((kept.name.clone(), object.clone()))
        })
        .ok_or_else(|| no_table(namespace, name))
}

fn column_of<'a>(object: &'a pb::DataObject, name: &str, what: &str) -> Result<&'a pb::DataColumn, EngineError> {
    object
        .columns
        .iter()
        .find(|column| column.name == name)
        .ok_or_else(|| EngineError::invalid(format!("{what} names a column that is not in the schema")))
}

// --------------------------------------------------- the SQL of commands

fn schema_sql() -> String {
    format!(
        "SELECT pg_catalog.current_setting('server_version'); \
         SELECT n.nspname FROM pg_catalog.pg_namespace n WHERE {SHOWN_NAMESPACE} ORDER BY n.nspname <> 'public', n.nspname; \
         SELECT n.nspname, c.relname, c.relkind, c.reltuples::bigint, coalesce(d.description, ''), \
         (SELECT json_agg(json_build_array(a.attname, pg_catalog.format_type(a.atttypid, a.atttypmod), NOT a.attnotnull, \
         coalesce(pg_catalog.pg_get_expr(ad.adbin, ad.adrelid), ''), coalesce(array_position(k.conkey, a.attnum), 0), \
         coalesce(cd.description, '')) ORDER BY a.attnum) \
         FROM pg_catalog.pg_attribute a \
         LEFT JOIN pg_catalog.pg_attrdef ad ON ad.adrelid = a.attrelid AND ad.adnum = a.attnum \
         LEFT JOIN pg_catalog.pg_description cd ON cd.objoid = a.attrelid \
         AND cd.classoid = 'pg_catalog.pg_class'::regclass AND cd.objsubid = a.attnum \
         WHERE a.attrelid = c.oid AND a.attnum > 0 AND NOT a.attisdropped) \
         FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace \
         LEFT JOIN pg_catalog.pg_constraint k ON k.conrelid = c.oid AND k.contype = 'p' \
         LEFT JOIN pg_catalog.pg_description d ON d.objoid = c.oid \
         AND d.classoid = 'pg_catalog.pg_class'::regclass AND d.objsubid = 0 \
         WHERE c.relkind IN ('r', 'p', 'v', 'm', 'f') AND NOT c.relispartition AND {SHOWN_NAMESPACE} \
         ORDER BY n.nspname <> 'public', n.nspname, c.relname LIMIT {objects}; \
         SELECT n.nspname, t.typname, json_agg(e.enumlabel ORDER BY e.enumsortorder) \
         FROM pg_catalog.pg_enum e JOIN pg_catalog.pg_type t ON t.oid = e.enumtypid \
         JOIN pg_catalog.pg_namespace n ON n.oid = t.typnamespace \
         WHERE {SHOWN_NAMESPACE} GROUP BY n.nspname, t.typname ORDER BY n.nspname, t.typname",
        objects = DATA_SCHEMA_OBJECTS_MAX + 1
    )
}

fn structure_sql(namespace: &str, name: &str) -> String {
    let object = format!(
        "(SELECT c.oid FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace \
         WHERE n.nspname = {} AND c.relname = {})",
        literal(namespace),
        literal(name)
    );
    let keys = |side: &str| {
        format!(
            "SELECT k.conname, fn.nspname, f.relname, \
             (SELECT json_agg(a.attname ORDER BY u.i) FROM unnest(k.conkey) WITH ORDINALITY u(n, i) \
             JOIN pg_catalog.pg_attribute a ON a.attrelid = k.conrelid AND a.attnum = u.n), \
             tn.nspname, t.relname, \
             (SELECT json_agg(a.attname ORDER BY u.i) FROM unnest(k.confkey) WITH ORDINALITY u(n, i) \
             JOIN pg_catalog.pg_attribute a ON a.attrelid = k.confrelid AND a.attnum = u.n), \
             k.confupdtype, k.confdeltype \
             FROM pg_catalog.pg_constraint k \
             JOIN pg_catalog.pg_class f ON f.oid = k.conrelid JOIN pg_catalog.pg_namespace fn ON fn.oid = f.relnamespace \
             JOIN pg_catalog.pg_class t ON t.oid = k.confrelid JOIN pg_catalog.pg_namespace tn ON tn.oid = t.relnamespace \
             WHERE k.contype = 'f' AND k.conparentid = 0 AND k.{side} = {object} ORDER BY k.conname, fn.nspname, f.relname"
        )
    };
    format!(
        "SELECT c.relkind, c.relrowsecurity, c.relforcerowsecurity, pg_catalog.pg_total_relation_size(c.oid), \
         pg_catalog.pg_relation_size(c.oid), pg_catalog.pg_indexes_size(c.oid), \
         CASE WHEN c.relkind IN ('v', 'm') THEN pg_catalog.pg_get_viewdef(c.oid) END, \
         (SELECT p.conname FROM pg_catalog.pg_constraint p WHERE p.conrelid = c.oid AND p.contype = 'p'), \
         CASE WHEN c.relkind IN ('v', 'm') THEN ( \
             SELECT pg_catalog.json_agg(pg_catalog.json_build_array(n.nspname, t.relname) ORDER BY n.nspname, t.relname, t.oid) \
             FROM pg_catalog.pg_class t JOIN pg_catalog.pg_namespace n ON n.oid = t.relnamespace \
             WHERE t.oid IN (SELECT d.refobjid FROM pg_catalog.pg_rewrite r JOIN pg_catalog.pg_depend d \
                 ON d.classid = 'pg_catalog.pg_rewrite'::regclass AND d.objid = r.oid \
                 WHERE r.ev_class = c.oid AND r.rulename = '_RETURN' AND d.deptype = 'n' \
                 AND d.refclassid = 'pg_catalog.pg_class'::regclass) \
             AND t.oid <> c.oid AND t.relkind IN ('r', 'p', 'v', 'm', 'f') AND NOT t.relispartition AND {SHOWN_NAMESPACE} \
         ) END \
         FROM pg_catalog.pg_class c WHERE c.oid = {object}; \
         {out}; {into}; \
         SELECT i.relname, pg_catalog.pg_get_indexdef(x.indexrelid), x.indisunique, x.indisprimary, a.amname, \
         CASE WHEN i.relkind = 'i' THEN pg_catalog.pg_relation_size(i.oid) END, \
         CASE WHEN i.relkind = 'i' AND pg_catalog.current_setting('track_counts') = 'on' THEN s.idx_scan END, \
         pg_catalog.array_to_json(ARRAY(SELECT pg_catalog.pg_get_indexdef(i.oid, n, false) \
         FROM pg_catalog.generate_series(1, x.indnkeyatts::integer) n ORDER BY n)) \
         FROM pg_catalog.pg_index x JOIN pg_catalog.pg_class i ON i.oid = x.indexrelid \
         LEFT JOIN pg_catalog.pg_am a ON a.oid = i.relam \
         LEFT JOIN pg_catalog.pg_stat_user_indexes s ON s.indexrelid = x.indexrelid AND s.relid = x.indrelid \
         WHERE x.indrelid = {object} ORDER BY i.relname; \
         SELECT k.conname, pg_catalog.pg_get_constraintdef(k.oid) FROM pg_catalog.pg_constraint k \
         WHERE k.contype = 'c' AND k.conrelid = {object} ORDER BY k.conname; \
         SELECT g.tgname, pg_catalog.pg_get_triggerdef(g.oid) FROM pg_catalog.pg_trigger g \
         WHERE g.tgrelid = {object} AND NOT g.tgisinternal ORDER BY g.tgname; \
         SELECT p.polname, p.polpermissive, p.polcmd, \
         (SELECT json_agg(r.role ORDER BY r.role) FROM (SELECT CASE WHEN o = 0 THEN 'public' \
         ELSE pg_catalog.pg_get_userbyid(o)::text END AS role FROM unnest(p.polroles) o) r), \
         coalesce(pg_catalog.pg_get_expr(p.polqual, p.polrelid), ''), \
         coalesce(pg_catalog.pg_get_expr(p.polwithcheck, p.polrelid), '') \
         FROM pg_catalog.pg_policy p WHERE p.polrelid = {object} ORDER BY p.polname",
        out = keys("conrelid"),
        into = keys("confrelid"),
    )
}

/// The `SELECT` of 3.7.
fn rows_sql(namespace: &str, object: &pb::DataObject, read: &pb::ReadDataRows) -> Result<String, EngineError> {
    if i64::try_from(read.offset).is_err() {
        return Err(EngineError::invalid(format!("offset must be at most {}", i64::MAX)));
    }
    let names: Vec<String> = object.columns.iter().map(|column| ident(&column.name)).collect();
    let mut sql = format!("SELECT {} FROM {}.{}", names.join(", "), ident(namespace), ident(&object.name));
    let conditions = read
        .filters
        .iter()
        .map(|filter| condition(object, filter))
        .collect::<Result<Vec<_>, _>>()?;
    if !conditions.is_empty() {
        sql = format!("{sql} WHERE {}", conditions.join(" AND "));
    }
    let mut order = Vec::new();
    let mut sorted = None;
    if !read.sort_column.is_empty() {
        let column = column_of(object, &read.sort_column, "sort_column")?;
        order.push(format!("{}{}", ident(&column.name), if read.descending { " DESC" } else { "" }));
        sorted = Some(column.name.as_str());
    }
    for key in key_columns(object) {
        if sorted != Some(key.name.as_str()) {
            order.push(ident(&key.name));
        }
    }
    if !order.is_empty() {
        sql = format!("{sql} ORDER BY {}", order.join(", "));
    }
    Ok(format!("{sql} LIMIT {} OFFSET {}", DATA_PAGE_ROWS + 1, read.offset))
}

/// One filter of 3.7 rule 3.
fn condition(object: &pb::DataObject, filter: &pb::DataFilter) -> Result<String, EngineError> {
    let column = ident(&column_of(object, &filter.column, "a filter")?.name);
    let value = literal(&filter.value);
    let compare = |sign: &str| format!("{column} {sign} {value}");
    Ok(match pb::DataFilterOp::try_from(filter.op) {
        Ok(pb::DataFilterOp::Equal) => compare("="),
        Ok(pb::DataFilterOp::NotEqual) => compare("<>"),
        Ok(pb::DataFilterOp::Less) => compare("<"),
        Ok(pb::DataFilterOp::Greater) => compare(">"),
        Ok(pb::DataFilterOp::Contains) => {
            format!("pg_catalog.strpos(pg_catalog.lower({column}::text), pg_catalog.lower({value})) > 0")
        }
        Ok(pb::DataFilterOp::StartsWith) => {
            format!("pg_catalog.left({column}::text, pg_catalog.char_length({value})) = {value}")
        }
        Ok(pb::DataFilterOp::IsNull) => format!("{column} IS NULL"),
        Ok(pb::DataFilterOp::NotNull) => format!("{column} IS NOT NULL"),
        Ok(pb::DataFilterOp::Unspecified) | Err(_) => return Err(EngineError::invalid("the op of a filter must be set")),
    })
}

/// The `SELECT` of 3.9.
fn cell_sql(namespace: &str, object: &pb::DataObject, read: &pb::ReadDataCell) -> Result<String, EngineError> {
    let keys = key_columns(object);
    if keys.is_empty() {
        return Err(EngineError::new(ErrorCode::FailedPrecondition, NO_KEY));
    }
    if read.key.len() != keys.len() {
        return Err(EngineError::invalid(format!(
            "key must hold {} texts, one for each column of the primary key",
            keys.len()
        )));
    }
    if read.key.iter().any(|value| value.contains('\0')) {
        return Err(EngineError::invalid("a value of key holds a NUL"));
    }
    let column = column_of(object, &read.column, "column")?;
    let conditions: Vec<String> = keys
        .iter()
        .zip(&read.key)
        .map(|(key, value)| format!("{} = {}", ident(&key.name), literal(value)))
        .collect();
    Ok(format!(
        "SELECT {} FROM {}.{} WHERE {}",
        ident(&column.name),
        ident(namespace),
        ident(&object.name),
        conditions.join(" AND ")
    ))
}

// ----------------------------------------------------------- the answers

/// The outputs of a catalog read; its statement error is the command's.
fn catalog(batch: Batch) -> Result<Vec<Output>, EngineError> {
    match batch.error {
        Some(error) => Err(tool_failed(error.message)),
        None => Ok(batch.results),
    }
}

/// The text of a cell of a catalog row; empty for `NULL`.
fn text(row: &pb::DataRow, index: usize) -> &str {
    row.cells.get(index).map_or("", |cell| cell.text.as_str())
}

fn flag(row: &pb::DataRow, index: usize) -> bool {
    text(row, index) == "t"
}

fn number(row: &pb::DataRow, index: usize) -> u64 {
    text(row, index).parse().unwrap_or(0)
}

/// A JSON array of the catalog; `NULL` is none.
fn json<T: serde::de::DeserializeOwned + Default>(row: &pb::DataRow, index: usize) -> Result<T, EngineError> {
    match text(row, index) {
        "" => Ok(T::default()),
        value => serde_json::from_str(value).map_err(|error| EngineError::internal("the postgres catalog", error)),
    }
}

/// The outputs of a catalog read of `count` statements.
fn outputs<const COUNT: usize>(results: Vec<Output>) -> Result<[Output; COUNT], EngineError> {
    let length = results.len();
    <[Output; COUNT]>::try_from(results)
        .map_err(|_| EngineError::internal("the postgres catalog", format!("{length} results, not {COUNT}")))
}

/// The schema of 3.5 from the four results of `schema_sql`.
fn schema_of(results: Vec<Output>) -> Result<pb::DataSchema, EngineError> {
    let [version, namespaces, objects, enums] = outputs(results)?;
    let mut schema = pb::DataSchema {
        server: format!("PostgreSQL {}", version.rows.first().map_or("", |row| text(row, 0))),
        ..Default::default()
    };
    let mut index = HashMap::new();
    for row in &namespaces.rows {
        index.insert(text(row, 0).to_string(), schema.namespaces.len());
        schema.namespaces.push(pb::DataNamespace {
            name: text(row, 0).to_string(),
            ..Default::default()
        });
    }
    for row in &enums.rows {
        if let Some(&at) = index.get(text(row, 0)) {
            schema.namespaces[at].enums.push(pb::DataEnum {
                name: text(row, 1).to_string(),
                labels: json(row, 2)?,
            });
        }
    }
    // Each namespace's length can take two bytes more, and `cut` two.
    let mut room = DATA_RESULT_BYTES.saturating_sub(schema.encoded_len() + 2 * schema.namespaces.len() + 2);
    let mut count = 0;
    for row in &objects.rows {
        let Some(&at) = index.get(text(row, 0)) else { continue };
        let object = object_of(row)?;
        let cost = field_len(object.encoded_len());
        if count == DATA_SCHEMA_OBJECTS_MAX || cost > room {
            schema.cut = true;
            break;
        }
        room -= cost;
        count += 1;
        schema.namespaces[at].objects.push(object);
    }
    checked("read_data_schema", schema)
}

/// One object of 3.5 from a row of `schema_sql`.
fn object_of(row: &pb::DataRow) -> Result<pb::DataObject, EngineError> {
    let kind = match text(row, 2) {
        "v" => pb::DataObjectKind::View,
        "m" => pb::DataObjectKind::MaterializedView,
        "f" => pb::DataObjectKind::ForeignTable,
        _ => pb::DataObjectKind::Table,
    };
    // `reltuples` is -1 for a table never analyzed (3.5): no estimate.
    let estimate = text(row, 3).parse::<i64>().ok().and_then(|tuples| u64::try_from(tuples).ok());
    let columns: Vec<(String, String, bool, String, u32, String)> = json(row, 5)?;
    Ok(pb::DataObject {
        name: text(row, 1).to_string(),
        kind: kind as i32,
        has_estimate: estimate.is_some(),
        row_estimate: estimate.unwrap_or(0),
        comment: text(row, 4).to_string(),
        columns: columns
            .into_iter()
            .map(|(name, r#type, nullable, default_value, key_position, comment)| pb::DataColumn {
                name,
                r#type,
                nullable,
                default_value,
                key_position,
                comment,
            })
            .collect(),
    })
}

fn index_activity(row: &pb::DataRow) -> Result<pb::DataIndexActivity, EngineError> {
    let measured = |column: usize| {
        let Some(cell) = row.cells.get(column) else { return Ok(None) };
        if cell.is_null || cell.cut {
            return Ok(None);
        }
        cell.text
            .parse::<u64>()
            .map(Some)
            .map_err(|error| EngineError::internal("the postgres index measurements", error))
    };
    Ok(pb::DataIndexActivity {
        name: text(row, 0).to_string(),
        access_method: text(row, 4).to_string(),
        bytes: measured(5)?,
        scans: measured(6)?,
        keys: json(row, 7)?,
    })
}

/// The structure of 3.6 from the seven results of `structure_sql`; `None`
/// when the object is gone from the database.
fn structure_of(object: pb::DataObject, results: Vec<Output>) -> Result<Option<pb::DataStructure>, EngineError> {
    let [main, keys_out, keys_in, indexes, checks, triggers, policies] = outputs(results)?;
    let Some(row) = main.rows.first() else {
        return Ok(None);
    };
    let has_size = matches!(text(row, 0), "r" | "p" | "m");
    let named = |output: &Output| -> Vec<pb::DataNamedText> {
        output
            .rows
            .iter()
            .map(|row| pb::DataNamedText {
                name: text(row, 0).to_string(),
                definition: text(row, 1).to_string(),
            })
            .collect()
    };
    let policies = policies
        .rows
        .iter()
        .map(|row| {
            Ok(pb::DataPolicy {
                name: text(row, 0).to_string(),
                permissive: flag(row, 1),
                command: policy_command(text(row, 2)).to_string(),
                roles: json(row, 3)?,
                using: text(row, 4).to_string(),
                with_check: text(row, 5).to_string(),
            })
        })
        .collect::<Result<_, EngineError>>()?;
    Ok(Some(pb::DataStructure {
        primary_key_name: text(row, 7).to_string(),
        view_sources: json::<Vec<(String, String)>>(row, 8)?
            .into_iter()
            .map(|(namespace, name)| pb::DataViewSource { namespace, name })
            .collect(),
        keys_out: foreign_keys(&keys_out)?,
        keys_in: foreign_keys(&keys_in)?,
        index_activity: indexes.rows.iter().map(index_activity).collect::<Result<_, _>>()?,
        indexes: indexes
            .rows
            .iter()
            .map(|row| pb::DataIndex {
                name: text(row, 0).to_string(),
                definition: text(row, 1).to_string(),
                unique: flag(row, 2),
                primary: flag(row, 3),
            })
            .collect(),
        checks: named(&checks),
        triggers: named(&triggers),
        row_security: flag(row, 1),
        row_security_forced: flag(row, 2),
        policies,
        has_size,
        total_bytes: if has_size { number(row, 3) } else { 0 },
        table_bytes: if has_size { number(row, 4) } else { 0 },
        index_bytes: if has_size { number(row, 5) } else { 0 },
        definition: text(row, 6).to_string(),
        object: Some(object),
    }))
}

fn foreign_keys(output: &Output) -> Result<Vec<pb::DataForeignKey>, EngineError> {
    output
        .rows
        .iter()
        .map(|row| {
            Ok(pb::DataForeignKey {
                name: text(row, 0).to_string(),
                from_namespace: text(row, 1).to_string(),
                from_name: text(row, 2).to_string(),
                from_columns: json(row, 3)?,
                to_namespace: text(row, 4).to_string(),
                to_name: text(row, 5).to_string(),
                to_columns: json(row, 6)?,
                on_update: key_action(text(row, 7)).to_string(),
                on_delete: key_action(text(row, 8)).to_string(),
            })
        })
        .collect()
}

/// `confupdtype` and `confdeltype` as SQL words.
fn key_action(code: &str) -> &'static str {
    match code {
        "r" => "RESTRICT",
        "c" => "CASCADE",
        "n" => "SET NULL",
        "d" => "SET DEFAULT",
        _ => "NO ACTION",
    }
}

/// `polcmd` as SQL words.
fn policy_command(code: &str) -> &'static str {
    match code {
        "r" => "SELECT",
        "a" => "INSERT",
        "w" => "UPDATE",
        "d" => "DELETE",
        _ => "ALL",
    }
}

/// The answer of a rows page or a cell: the schema's `columns`, or the
/// statement error.
fn page(columns: Vec<pb::DataResultColumn>, batch: Batch) -> pb::DataResult {
    let mut answer = pb::DataResult {
        columns,
        elapsed_ms: batch.elapsed_ms,
        ..Default::default()
    };
    match batch.error {
        Some(error) => answer.error = Some(error),
        None => {
            answer.rows = batch.results.into_iter().next().map(|output| output.rows).unwrap_or_default();
            answer.more = batch.more;
        }
    }
    answer
}

/// The answer of a console text (3.8).
fn console_answer(sql: &str, batch: Batch) -> pb::DataResult {
    let mut answer = pb::DataResult {
        elapsed_ms: batch.elapsed_ms,
        ..Default::default()
    };
    if let Some(error) = batch.error {
        answer.error = Some(error);
        return answer;
    }
    let words = keywords(sql);
    let word = |index: usize| words.get(index).map_or("", String::as_str);
    let mut results = batch.results;
    // The first statement that gives rows, else the last one (3.8).
    let given = results.iter().position(|output| !output.rows.is_empty());
    if let Some(at) = given.or_else(|| results.len().checked_sub(1)) {
        let output = results.swap_remove(at);
        answer.tag = match output.columns {
            Some(_) => format!("{} {}", word(at), output.rows.len()).trim_start().to_string(),
            None => word(at).to_string(),
        };
        answer.columns = output
            .columns
            .unwrap_or_default()
            .into_iter()
            .map(|name| pb::DataResultColumn {
                name,
                r#type: String::new(),
            })
            .collect();
        answer.rows = output.rows;
        answer.more = batch.more;
    }
    if words.len() > 1 {
        answer.notice = ONLY_FIRST.to_string();
    }
    answer
}

/// The refusal of a console text with a statement that is not a read
/// (3.8), before anything is sent: `None` when every statement is one.
/// The text is split both ways that the server may read a `'…'` string,
/// with `standard_conforming_strings` on and off: Postgres reads the whole
/// text with the session's own setting before the `SET LOCAL` of `prefix`
/// runs, and a database can have it off.
fn refusal(sql: &str) -> Option<pb::DataQueryError> {
    let refused = [false, true]
        .into_iter()
        .flat_map(|escapes| statements(sql, escapes))
        .find(|statement| match statement.keyword.as_str() {
            "SET" | "RESET" => statement.transaction,
            keyword => NOT_READS.contains(&keyword),
        })?;
    let what = match refused.keyword.as_str() {
        keyword @ ("SET" | "RESET") => format!("{keyword} of a transaction setting"),
        keyword => keyword.to_string(),
    };
    Some(pb::DataQueryError {
        message: NOT_A_READ.to_string(),
        detail: format!("{what} is refused, so nothing was sent to the database."),
        code: READ_ONLY.to_string(),
        ..Default::default()
    })
}

/// One statement of a console text, as Postgres splits it.
#[derive(Default)]
struct Statement {
    /// Its first word, in capitals; empty when no word came. Leading `(`
    /// are skipped (`(SELECT 1)`).
    keyword: String,
    /// A word or a quoted name holds `TRANSACTION`, or a `U&"…"` name,
    /// whose escapes could spell it, came.
    transaction: bool,
}

impl Statement {
    fn word(&mut self, word: &str) {
        let word = word.to_uppercase();
        self.transaction |= word.contains("TRANSACTION");
        if self.keyword.is_empty() {
            self.keyword = word;
        }
    }
}

/// How the text of a `'` quote is read.
#[derive(Clone, Copy, PartialEq, Eq)]
enum Quote {
    /// `'…'` with `standard_conforming_strings` on, and `U&'…'`: `''` is a
    /// quote, `\` is a character.
    Standard,
    /// `E'…'`, and `'…'` with `standard_conforming_strings` off: `''` is a
    /// quote, and `\` takes the next character.
    Escapes,
    /// `B'…'` and `X'…'`: the first `'` ends it.
    Bits,
}

/// The first keyword of each statement of a console text, in capitals, as
/// Postgres splits it with `standard_conforming_strings` on.
fn keywords(sql: &str) -> Vec<String> {
    statements(sql, false).into_iter().map(|statement| statement.keyword).collect()
}

/// The statements of a console text as the lexer of Postgres (`scan.l`)
/// splits it: at a `;` outside a quote, a quoted name, a dollar quote and a
/// comment. A piece of spaces and comments only is no statement. With
/// `escapes`, a `'…'` string reads `\` as `E'…'` does.
fn statements(sql: &str, escapes: bool) -> Vec<Statement> {
    let plain = if escapes { Quote::Escapes } else { Quote::Standard };
    let chars: Vec<char> = sql.chars().collect();
    let at = |index: usize| chars.get(index).copied();
    let mut statements = Vec::new();
    let mut current: Option<Statement> = None;
    let mut index = 0;
    while let Some(c) = at(index) {
        let next = at(index + 1);
        if c == ';' {
            statements.extend(current.take());
            index += 1;
            continue;
        }
        if c == '-' && next == Some('-') {
            index = line_end(&chars, index);
            continue;
        }
        if c == '/' && next == Some('*') {
            index = comment_end(&chars, index);
            continue;
        }
        if is_space(c) {
            index += 1;
            continue;
        }
        let statement = current.get_or_insert_with(Statement::default);
        match c {
            c if is_name_start(c) => {
                let start = index;
                while at(index).is_some_and(is_name_part) {
                    index += 1;
                }
                let word: String = chars[start..index].iter().collect();
                // A quote with a prefix opens only right after a word of
                // one letter: `E'…'`, `B'…'`, `X'…'`, `U&'…'`, `U&"…"`.
                match (word.to_ascii_uppercase().as_str(), at(index), at(index + 1)) {
                    ("E", Some('\''), _) => index = quote_end(&chars, index, Quote::Escapes),
                    ("B" | "X", Some('\''), _) => index = quote_end(&chars, index, Quote::Bits),
                    ("U", Some('&'), Some('\'')) => index = quote_end(&chars, index + 1, Quote::Standard),
                    ("U", Some('&'), Some('"')) => {
                        statement.transaction = true;
                        index = name_end(&chars, index + 1);
                    }
                    _ => statement.word(&word),
                }
            }
            '\'' => index = quote_end(&chars, index, plain),
            '"' => {
                let end = name_end(&chars, index);
                statement.transaction |= chars[index..end].iter().collect::<String>().to_uppercase().contains("TRANSACTION");
                index = end;
            }
            '$' => index = dollar_end(&chars, index),
            _ => index += 1,
        }
    }
    statements.extend(current);
    statements
}

/// Postgres's `space`.
fn is_space(c: char) -> bool {
    matches!(c, ' ' | '\t' | '\n' | '\r' | '\x0B' | '\x0C')
}

/// Postgres's `ident_start`: every character past ASCII is a letter of a
/// name, also a space such as U+00A0.
fn is_name_start(c: char) -> bool {
    c.is_ascii_alphabetic() || c == '_' || !c.is_ascii()
}

/// Postgres's `ident_cont`.
fn is_name_part(c: char) -> bool {
    is_name_start(c) || c.is_ascii_digit() || c == '$'
}

/// The index of the newline (`\n` or `\r`) that ends the `--` comment at
/// `start`, or the end.
fn line_end(chars: &[char], start: usize) -> usize {
    chars[start..]
        .iter()
        .position(|c| matches!(c, '\n' | '\r'))
        .map_or(chars.len(), |at| start + at)
}

/// The index after the `/* … */` comment at `start`, which nests.
fn comment_end(chars: &[char], start: usize) -> usize {
    let (mut depth, mut index) = (0, start);
    while let Some(&c) = chars.get(index) {
        match (c, chars.get(index + 1)) {
            ('/', Some('*')) => (depth, index) = (depth + 1, index + 2),
            ('*', Some('/')) => (depth, index) = (depth - 1, index + 2),
            _ => index += 1,
        }
        if depth == 0 {
            return index;
        }
    }
    chars.len()
}

/// The index after the quote of `kind` whose `'` is at `start`. As in
/// Postgres, a quote followed by spaces and `--` comments with a newline,
/// then a `'`, goes on as the same kind (`'a'` newline `'b'` is `'ab'`).
fn quote_end(chars: &[char], start: usize, kind: Quote) -> usize {
    let mut index = start + 1;
    while let Some(&c) = chars.get(index) {
        let doubled = c == '\'' && kind != Quote::Bits && chars.get(index + 1) == Some(&'\'');
        if doubled || (c == '\\' && kind == Quote::Escapes) {
            index += 2;
        } else if c == '\'' {
            match continued(chars, index + 1) {
                Some(quote) => index = quote + 1,
                None => return index + 1,
            }
        } else {
            index += 1;
        }
    }
    chars.len()
}

/// Where a quote that ended before `start` goes on (Postgres's
/// `quotecontinue`): the index of the next `'` after spaces and `--`
/// comments that hold a newline.
fn continued(chars: &[char], start: usize) -> Option<usize> {
    let (mut index, mut newline) = (start, false);
    loop {
        match *chars.get(index)? {
            '\'' if newline => return Some(index),
            '-' if chars.get(index + 1) == Some(&'-') => index = line_end(chars, index),
            c if is_space(c) => {
                newline |= matches!(c, '\n' | '\r');
                index += 1;
            }
            _ => return None,
        }
    }
}

/// The index after the quoted name whose `"` is at `start`: a doubled `"`
/// stays inside.
fn name_end(chars: &[char], start: usize) -> usize {
    let mut index = start + 1;
    while let Some(&c) = chars.get(index) {
        match (c, chars.get(index + 1)) {
            ('"', Some('"')) => index += 2,
            ('"', _) => return index + 1,
            _ => index += 1,
        }
    }
    chars.len()
}

/// The index after a dollar quote `$tag$…$tag$` that opens at `start`, or
/// after the `$` when none opens there (`$1`). A tag is a name with no `$`.
fn dollar_end(chars: &[char], start: usize) -> usize {
    let mut end = start + 1;
    if chars.get(end).is_some_and(|&c| is_name_start(c)) {
        while chars.get(end).is_some_and(|&c| c != '$' && is_name_part(c)) {
            end += 1;
        }
    }
    if chars.get(end) != Some(&'$') {
        return start + 1;
    }
    let tag = &chars[start..=end];
    let mut index = end + 1;
    while index + tag.len() <= chars.len() {
        if &chars[index..index + tag.len()] == tag {
            return index + tag.len();
        }
        index += 1;
    }
    chars.len()
}

#[cfg(test)]
mod tests {
    use std::path::{Path, PathBuf};
    use std::process::Command;

    use bastion_protocol::ids::new_id;

    use super::super::{Runs, address};
    use super::*;

    #[test]
    fn e1302_unit_names_and_literals() {
        assert_eq!(ident("users"), "\"users\"");
        assert_eq!(ident("we\"ird \"\"name"), "\"we\"\"ird \"\"\"\"name\"");
        assert_eq!(literal("plain"), "E'plain'");
        assert_eq!(literal("it's"), "E'it''s'");
        assert_eq!(literal("\\"), "E'\\\\'");
        // `\'` cannot end the literal early, whatever the server's setting.
        assert_eq!(literal("\\'; COMMIT; DELETE FROM t; --"), "E'\\\\''; COMMIT; DELETE FROM t; --'");
        assert_eq!(literal("café ☕"), "E'café ☕'");
        assert_eq!(literal(""), "E''");
    }

    #[test]
    fn e1302_unit_the_prefix_of_every_command() {
        assert_eq!(
            prefix(DATA_QUERY_TIMEOUT),
            "BEGIN READ ONLY; SET LOCAL statement_timeout = 30000; SET LOCAL standard_conforming_strings = on; "
        );
        assert_eq!(keywords(&prefix(Duration::from_millis(5))).len(), PREFIX_STATEMENTS);
    }

    #[test]
    fn e1302_unit_the_keywords_of_a_console_text() {
        let words = |sql: &str| keywords(sql);
        assert_eq!(words("select 1"), ["SELECT"]);
        assert_eq!(words("  explain analyze select 1;  "), ["EXPLAIN"]);
        assert_eq!(
            words("SELECT 1; SELECT 2;;  ; with x as (select 1) table x"),
            ["SELECT", "SELECT", "WITH"]
        );
        assert_eq!(words("-- a comment; not a statement\nSHOW work_mem -- end;"), ["SHOW"]);
        assert_eq!(words("/* one /* two; */ still; */ VALUES (1)"), ["VALUES"]);
        assert_eq!(words("(SELECT 1) UNION (SELECT 2)"), ["SELECT"]);
        assert_eq!(words("select ';'; select \";\"\"\"; select 2"), ["SELECT", "SELECT", "SELECT"]);
        assert_eq!(words("select E'it\\'s; still'; select 'a''b;'"), ["SELECT", "SELECT"]);
        // With standard strings a `\` escapes nothing: the quote ends at `'`.
        assert_eq!(words("select '\\'; select 2"), ["SELECT", "SELECT"]);
        assert_eq!(words("do $$ begin; end $$; select $tag$ a;$ $tag$, $1"), ["DO", "SELECT"]);
        assert_eq!(words("select 'open; select 2"), ["SELECT"]);
        assert_eq!(words("-- only a comment"), Vec::<String>::new());
        assert_eq!(words(";;"), Vec::<String>::new());
        assert_eq!(words("sélect 1"), ["SÉLECT"]);
    }

    /// The keywords of a text read as Postgres reads it with
    /// `standard_conforming_strings` on, and off.
    fn both(sql: &str) -> [Vec<String>; 2] {
        [false, true].map(|escapes| statements(sql, escapes).into_iter().map(|statement| statement.keyword).collect())
    }

    #[test]
    fn e1302_unit_the_keywords_of_tricky_texts() {
        let words = |sql: &str| keywords(sql);
        // Case, and comments before the keyword.
        assert_eq!(words("commit; End; rollBack"), ["COMMIT", "END", "ROLLBACK"]);
        assert_eq!(words("/* x */ COMMIT"), ["COMMIT"]);
        assert_eq!(words("-- x\nCOMMIT"), ["COMMIT"]);
        assert_eq!(words("/* /* */ */ COMMIT"), ["COMMIT"]);
        assert_eq!(words("/*/ still in it */ COMMIT"), ["COMMIT"]);
        // A `--` comment also ends at `\r`.
        assert_eq!(words("SELECT 1; -- x\rCOMMIT; DELETE FROM t"), ["SELECT", "COMMIT", "DELETE"]);
        // A `;` inside a quote, a quoted name, or a dollar quote.
        assert_eq!(words("SELECT 'a; COMMIT'; END"), ["SELECT", "END"]);
        assert_eq!(words("SELECT E'it\\'s; COMMIT'; END"), ["SELECT", "END"]);
        assert_eq!(words("SELECT e'\\\\'; COMMIT"), ["SELECT", "COMMIT"]);
        assert_eq!(words("SELECT \"quoted;name\", \"a\"\";b\"; END"), ["SELECT", "END"]);
        assert_eq!(words("SELECT $$; COMMIT; $$; END"), ["SELECT", "END"]);
        assert_eq!(words("SELECT $tag$; $$; COMMIT; $ta$ $tag$; END"), ["SELECT", "END"]);
        assert_eq!(words("SELECT $1; COMMIT"), ["SELECT", "COMMIT"]);
        assert_eq!(words("SELECT U&'d\\0061t; COMMIT', U&\"a;b\"; END"), ["SELECT", "END"]);
        // `''` in a bit or hex string ends it, and a new string starts.
        assert_eq!(words("SELECT B'01''; COMMIT', X'1F'; END"), ["SELECT", "END"]);
        // Leading parentheses, and empty statements.
        assert_eq!(words("((SELECT 1)); (COMMIT)"), ["SELECT", "COMMIT"]);
        assert_eq!(words(";;"), Vec::<String>::new());
        assert_eq!(words(" ; /* */ ;\n-- x\n; COMMIT ;;"), ["COMMIT"]);
        // Past ASCII every character is a letter of a name, as in
        // Postgres: a `$$` after one is not a dollar quote, and U+00A0 is
        // no space.
        assert_eq!(words("SELECT 1 AS ☃$$; COMMIT; SELECT $$"), ["SELECT", "COMMIT", "SELECT"]);
        assert_eq!(words("SELECT $☃$; COMMIT; $☃$; END"), ["SELECT", "END"]);
        assert_eq!(words("\u{a0}COMMIT"), ["\u{a0}COMMIT"]);
        // A quote, a newline and a quote go on as one quote of the first
        // kind, also over a `--` comment: here an `E'…'`.
        assert_eq!(words("SELECT E'x'\n'\\''; COMMIT"), ["SELECT", "COMMIT"]);
        assert_eq!(words("SELECT E'x' -- c\n  '\\''; COMMIT"), ["SELECT", "COMMIT"]);
        assert_eq!(words("SELECT 'x'\n'\\''; COMMIT"), ["SELECT"]);
        assert_eq!(words("SELECT E'x' /* c */\n'\\''; COMMIT"), ["SELECT"]);
        // With `standard_conforming_strings` off a `'…'` string reads `\`
        // as an escape; a bit string never does.
        assert_eq!(
            both("SELECT '\\''; COMMIT; DELETE FROM t; SELECT ''"),
            [vec!["SELECT"], vec!["SELECT", "COMMIT", "DELETE", "SELECT"]]
        );
        assert_eq!(both("SELECT '\\'; COMMIT"), [vec!["SELECT", "COMMIT"], vec!["SELECT"]]);
        assert_eq!(both("SELECT B'\\'; COMMIT"), [vec!["SELECT", "COMMIT"], vec!["SELECT", "COMMIT"]]);
        assert_eq!(both("SELECT N'\\'; COMMIT"), [vec!["SELECT", "COMMIT"], vec!["SELECT"]]);
    }

    #[test]
    fn e1302_unit_the_console_refuses_what_is_not_a_read() {
        for sql in [
            "COMMIT; CREATE TABLE x (a int)",
            "END; INSERT INTO t VALUES (1)",
            "ROLLBACK; DELETE FROM t",
            "commit",
            "End",
            "abort",
            "/* x */ COMMIT",
            "-- x\nCOMMIT",
            "/* /* */ */ COMMIT",
            "SELECT 1; ROLLBACK",
            "(COMMIT)",
            "BEGIN",
            "START TRANSACTION READ WRITE",
            "SAVEPOINT a",
            "RELEASE a",
            "PREPARE TRANSACTION 'x'",
            "PREPARE p AS SELECT 1",
            "DISCARD ALL",
            "COPY t TO STDOUT",
            "INSERT INTO t VALUES (1)",
            "DO $$ BEGIN END $$",
            "CALL p()",
            "SET TRANSACTION READ WRITE",
            "set local transaction_read_only = off",
            "SET SESSION CHARACTERISTICS AS TRANSACTION READ WRITE",
            "SET \"transaction_read_only\" TO DEFAULT",
            "SET U&\"\\0074ransaction_read_only\" = off",
            "RESET transaction_read_only",
            // Hidden from one reading of `'…'`, not from the other.
            "SELECT '\\''; COMMIT; DELETE FROM t; SELECT ''",
            "SELECT '\\'; COMMIT; SELECT 1",
            "SELECT E'x'\n'\\''; COMMIT",
        ] {
            let error = refusal(sql).unwrap_or_else(|| panic!("not refused: {sql}"));
            assert_eq!((error.code.as_str(), error.message.as_str()), (READ_ONLY, NOT_A_READ), "{sql}");
        }
        for sql in [
            "SELECT 1",
            "with x as (select 1) table x",
            "VALUES (1)",
            "TABLE t",
            "EXPLAIN ANALYZE SELECT 1",
            "SHOW server_version",
            "SET LOCAL work_mem = '8MB'",
            "SET search_path = 'transaction'",
            "RESET work_mem",
            "SELECT 'COMMIT; DELETE FROM t'",
            "SELECT E'\\'; COMMIT'",
            "SELECT \"x;COMMIT\"",
            "SELECT $$; COMMIT; $$",
            "SELECT 1 AS transaction",
            "SELECT 1;; SELECT 2",
            "SELECT 1 -- ; COMMIT",
            "(SELECT 1) UNION (SELECT 2)",
            // No statement starts so: a syntax error, which runs nothing.
            "SELEC 1",
            "-- only a comment",
        ] {
            assert_eq!(refusal(sql).map(|error| error.detail), None, "{sql}");
        }
        let detail = |sql: &str| refusal(sql).map(|error| error.detail);
        assert_eq!(
            detail("select 1; commit"),
            Some("COMMIT is refused, so nothing was sent to the database.".into())
        );
        assert_eq!(
            detail("SET TRANSACTION READ WRITE"),
            Some("SET of a transaction setting is refused, so nothing was sent to the database.".into())
        );
    }

    #[test]
    fn e1302_unit_the_answer_of_a_console_text() {
        let output = |columns: Option<&[&str]>, rows: usize| Output {
            columns: columns.map(|names| names.iter().map(|name| name.to_string()).collect()),
            rows: vec![pb::DataRow::default(); rows],
            bytes: 0,
        };
        let batch = |results: Vec<Output>| Batch {
            results,
            elapsed_ms: 7,
            ..Batch::default()
        };
        let answer = console_answer("select 1 as a", batch(vec![output(Some(&["a"]), 1)]));
        assert_eq!(
            (answer.tag.as_str(), answer.notice.as_str(), answer.elapsed_ms),
            ("SELECT 1", "", 7)
        );
        assert_eq!(
            answer.columns,
            [pb::DataResultColumn {
                name: "a".into(),
                r#type: String::new()
            }]
        );
        let two = console_answer(
            "set x = 1; explain select 1; select 2",
            batch(vec![
                output(None, 0),
                output(Some(&["QUERY PLAN"]), 12),
                output(Some(&["?column?"]), 1),
            ]),
        );
        assert_eq!(
            (two.tag.as_str(), two.notice.as_str(), two.rows.len()),
            ("EXPLAIN 12", ONLY_FIRST, 12)
        );
        let none = console_answer("set x = 1; set y = 2", batch(vec![output(None, 0), output(None, 0)]));
        assert_eq!((none.tag.as_str(), none.columns.len()), ("SET", 0));
        // A result with no rows is not the answer when a later one has rows.
        let later = console_answer(
            "select 1 where false; select 2",
            batch(vec![output(Some(&["a"]), 0), output(Some(&["b"]), 1)]),
        );
        assert_eq!((later.tag.as_str(), later.columns[0].name.as_str()), ("SELECT 1", "b"));
        // None gives rows: the last statement, with its columns if it has some.
        let empty = console_answer(
            "set x = 1; select 1 where false",
            batch(vec![output(None, 0), output(Some(&["a"]), 0)]),
        );
        assert_eq!((empty.tag.as_str(), empty.columns.len(), empty.rows.len()), ("SELECT 0", 1, 0));
        let last = console_answer(
            "select 1 where false; reset x",
            batch(vec![output(Some(&["a"]), 0), output(None, 0)]),
        );
        assert_eq!((last.tag.as_str(), last.columns.len()), ("RESET", 0));
        let failed = console_answer("select x", Batch::stopped());
        assert_eq!(
            failed.error.map(|error| (error.code, error.message)),
            Some((QUERY_CANCELED.into(), STOPPED.into()))
        );
        assert!(failed.tag.is_empty());
    }

    #[test]
    fn e1302_unit_a_cell_is_cut_at_a_character_boundary() {
        assert_eq!(
            cell(None, 4),
            pb::DataCell {
                is_null: true,
                ..Default::default()
            }
        );
        assert_eq!(
            cell(Some(""), 4),
            pb::DataCell {
                bytes: 0,
                ..Default::default()
            }
        );
        assert_eq!(
            cell(Some("abcd"), 4),
            pb::DataCell {
                text: "abcd".into(),
                bytes: 4,
                ..Default::default()
            }
        );
        assert_eq!(
            cell(Some("abcde"), 4),
            pb::DataCell {
                text: "abcd".into(),
                cut: true,
                bytes: 5,
                ..Default::default()
            }
        );
        // `€` is three bytes: four bytes hold one.
        assert_eq!(
            cell(Some("€€"), 4),
            pb::DataCell {
                text: "€".into(),
                cut: true,
                bytes: 6,
                ..Default::default()
            }
        );
    }

    #[test]
    fn e1302_unit_the_rows_select_and_its_order() {
        let column = |name: &str, key_position: u32| pb::DataColumn {
            name: name.into(),
            r#type: "text".into(),
            key_position,
            ..Default::default()
        };
        let object = pb::DataObject {
            name: "t\"x".into(),
            columns: vec![column("b", 2), column("a", 1), column("c", 0)],
            ..Default::default()
        };
        let read = |change: &dyn Fn(&mut pb::ReadDataRows)| {
            let mut read = pb::ReadDataRows::default();
            change(&mut read);
            rows_sql("s", &object, &read)
        };
        assert_eq!(
            read(&|_| {}).ok(),
            Some("SELECT \"b\", \"a\", \"c\" FROM \"s\".\"t\"\"x\" ORDER BY \"a\", \"b\" LIMIT 201 OFFSET 0".into())
        );
        let sorted = read(&|r| {
            r.sort_column = "b".into();
            r.descending = true;
            r.offset = 400;
        });
        assert_eq!(
            sorted.ok(),
            Some("SELECT \"b\", \"a\", \"c\" FROM \"s\".\"t\"\"x\" ORDER BY \"b\" DESC, \"a\" LIMIT 201 OFFSET 400".into())
        );
        let filtered = read(&|r| {
            r.filters = vec![
                pb::DataFilter {
                    column: "c".into(),
                    op: pb::DataFilterOp::StartsWith as i32,
                    value: "x'y".into(),
                },
                pb::DataFilter {
                    column: "a".into(),
                    op: pb::DataFilterOp::IsNull as i32,
                    value: "ignored".into(),
                },
            ];
        });
        assert_eq!(
            filtered.ok(),
            Some(
                "SELECT \"b\", \"a\", \"c\" FROM \"s\".\"t\"\"x\" WHERE pg_catalog.left(\"c\"::text, pg_catalog.char_length(E'x''y')) = E'x''y' \
                 AND \"a\" IS NULL ORDER BY \"a\", \"b\" LIMIT 201 OFFSET 0"
                    .into()
            )
        );
        let code = |result: Result<String, EngineError>| result.err().map(|error| error.code);
        assert_eq!(code(read(&|r| r.sort_column = "nope".into())), Some(ErrorCode::InvalidArgument));
        assert_eq!(code(read(&|r| r.offset = i64::MAX as u64)), None);
        assert_eq!(code(read(&|r| r.offset = i64::MAX as u64 + 1)), Some(ErrorCode::InvalidArgument));
        assert_eq!(code(read(&|r| r.offset = u64::MAX)), Some(ErrorCode::InvalidArgument));
        let unknown = read(&|r| {
            r.filters = vec![pb::DataFilter {
                column: "c\"; DROP TABLE t; --".into(),
                op: pb::DataFilterOp::Equal as i32,
                value: "x".into(),
            }]
        });
        assert_eq!(code(unknown), Some(ErrorCode::InvalidArgument));
        // No key: no order.
        let plain = pb::DataObject {
            name: "v".into(),
            columns: vec![column("c", 0)],
            ..Default::default()
        };
        assert_eq!(
            rows_sql("s", &plain, &pb::ReadDataRows::default()).ok(),
            Some("SELECT \"c\" FROM \"s\".\"v\" LIMIT 201 OFFSET 0".into())
        );
    }

    #[test]
    fn e1302_unit_an_idle_session_closes_when_its_time_is_up() {
        let idle = Duration::from_secs(300);
        assert_eq!(idle_left(Duration::ZERO, idle), Some(idle));
        assert_eq!(idle_left(Duration::from_secs(100), idle), Some(Duration::from_secs(200)));
        assert_eq!(idle_left(idle, idle), None);
        assert_eq!(idle_left(Duration::from_secs(301), idle), None);
    }

    // ------------------------------------------- with a real server

    /// A Postgres of the test in a temp folder, its socket there too,
    /// stopped on drop (CONTRACTS-13.md section 6).
    struct Server {
        dir: tempfile::TempDir,
        bin: PathBuf,
        port: u16,
    }

    impl Server {
        fn start() -> Server {
            // On `PATH`, else Homebrew's (CONTRACTS-13.md section 6).
            let bin = std::env::var_os("PATH")
                .iter()
                .flat_map(|path| std::env::split_paths(path).collect::<Vec<_>>())
                .chain([PathBuf::from("/opt/homebrew/opt/postgresql@16/bin")])
                .find(|folder| folder.join("initdb").is_file())
                .expect("install PostgreSQL 16: brew install postgresql@16");
            let dir = tempfile::Builder::new().prefix("pg").tempdir_in("/tmp").expect("a temp folder");
            let port = std::net::TcpListener::bind("127.0.0.1:0")
                .and_then(|listener| listener.local_addr())
                .expect("a free port")
                .port();
            let server = Server { dir, bin, port };
            let data = server.data();
            server.run(
                "initdb",
                &[
                    "-D",
                    &data,
                    "-U",
                    "postgres",
                    "-A",
                    "trust",
                    "-E",
                    "UTF8",
                    "--locale=C",
                    "--no-sync",
                ],
            );
            let settings = format!(
                "listen_addresses = ''\nunix_socket_directories = '{}'\nport = {port}\nfsync = off\nautovacuum = off\n",
                server.dir.path().display()
            );
            let config = Path::new(&data).join("postgresql.conf");
            let mut text = std::fs::read_to_string(&config).expect("postgresql.conf");
            text.push_str(&settings);
            std::fs::write(&config, text).expect("postgresql.conf");
            let log = server.dir.path().join("log").display().to_string();
            server.run("pg_ctl", &["-D", &data, "-l", &log, "-w", "-t", "60", "start"]);
            server
        }

        fn data(&self) -> String {
            self.dir.path().join("data").display().to_string()
        }

        fn run(&self, tool: &str, args: &[&str]) {
            let output = Command::new(self.bin.join(tool)).args(args).output().expect("a tool of postgres");
            assert!(output.status.success(), "{tool}: {}", String::from_utf8_lossy(&output.stderr));
        }

        async fn admin(&self) -> Client {
            let mut config = tokio_postgres::Config::new();
            config
                .host_path(self.dir.path())
                .port(self.port)
                .user("postgres")
                .dbname("postgres");
            let (client, connection) = config.connect(tokio_postgres::NoTls).await.expect("the admin connects");
            tokio::spawn(async move {
                if let Err(error) = connection.await {
                    eprintln!("the admin connection: {error}");
                }
            });
            client
        }
    }

    impl Drop for Server {
        fn drop(&mut self) {
            let data = self.data();
            let stopped = Command::new(self.bin.join("pg_ctl"))
                .args(["-D", &data, "-m", "immediate", "-w", "stop"])
                .output();
            if let Err(error) = stopped {
                eprintln!("pg_ctl stop: {error}");
            }
        }
    }

    async fn bastion_sessions(admin: &Client) -> String {
        let rows = admin
            .simple_query("SELECT count(*) FROM pg_stat_activity WHERE application_name = 'bastion'")
            .await
            .expect("pg_stat_activity");
        rows.iter()
            .find_map(|message| match message {
                SimpleQueryMessage::Row(row) => row.get(0).map(str::to_string),
                _ => None,
            })
            .expect("a count")
    }

    /// The keywords that start a statement on the server of the test are
    /// exactly `NOT_READS` and the reads of 3.8: a Postgres that adds a
    /// statement fails here, before its keyword can pass the console.
    #[tokio::test(flavor = "multi_thread")]
    async fn e1302_unit_the_refused_keywords_are_every_statement_of_the_server_but_reads() {
        let server = tokio::task::spawn_blocking(Server::start).await.expect("the server starts");
        let admin = server.admin().await;
        let keywords = admin
            .simple_query("SELECT upper(word) FROM pg_get_keywords() ORDER BY 1")
            .await
            .expect("the keywords");
        let mut starts = Vec::new();
        for message in &keywords {
            let SimpleQueryMessage::Row(row) = message else { continue };
            let word = row.get(0).expect("a keyword");
            // Alone, a word that starts no statement is a syntax error at
            // its first character; any other answer is a statement's.
            let first_is_wrong = admin.simple_query(word).await.err().is_some_and(|error| {
                error
                    .as_db_error()
                    .is_some_and(|db| db.code().code() == "42601" && db.position() == Some(&ErrorPosition::Original(1)))
            });
            if !first_is_wrong {
                starts.push(word.to_string());
            }
        }
        let reads = ["EXPLAIN", "RESET", "SELECT", "SET", "SHOW", "TABLE", "VALUES", "WITH"];
        let mut known: Vec<String> = NOT_READS.iter().chain(&reads).map(|word| word.to_string()).collect();
        known.sort();
        assert_eq!(starts, known);
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e1302_unit_the_schema_outlives_an_idle_session() {
        let server = tokio::task::spawn_blocking(Server::start).await.expect("the server starts");
        let admin = server.admin().await;
        admin
            .batch_execute(
                "CREATE TABLE kept (id int PRIMARY KEY, name text); INSERT INTO kept VALUES (1, 'one'); CREATE TABLE gone (x int)",
            )
            .await
            .expect("tables");
        // Long enough to count the open session below on a busy Mac.
        let sessions = Sessions::with_idle(Duration::from_secs(5));
        let url = address::parse(&format!(
            "postgresql://postgres@/postgres?host={}&port={}",
            server.dir.path().display(),
            server.port
        ))
        .expect("the address reads");
        let target = Target {
            workspace_id: "w",
            connection_id: "c",
            address: "postgres://postgres@[socket]/postgres",
            url: &url,
        };
        let names =
            |schema: &pb::DataSchema| -> Vec<String> { schema.namespaces[0].objects.iter().map(|object| object.name.clone()).collect() };
        let schema = sessions
            .read_data_schema(&target, &pb::ReadDataSchema::default())
            .await
            .expect("the schema");
        assert_eq!(names(&schema), ["gone", "kept"]);
        assert_eq!(bastion_sessions(&admin).await, "1");

        // The idle limit closes the session, and its server process ends.
        let kept = sessions.kept(&target);
        let deadline = Instant::now() + Duration::from_secs(30);
        while kept.browse.lock().await.is_some() || bastion_sessions(&admin).await != "0" {
            assert!(Instant::now() < deadline, "the idle session is still open");
            tokio::time::sleep(Duration::from_millis(50)).await;
        }

        // The schema is still kept: a dropped table still shows, and the
        // rows of a kept one read on a new session.
        admin.batch_execute("DROP TABLE gone").await.expect("drop");
        let again = sessions
            .read_data_schema(&target, &pb::ReadDataSchema::default())
            .await
            .expect("kept");
        assert_eq!(names(&again), ["gone", "kept"]);
        assert_eq!(bastion_sessions(&admin).await, "0", "a kept schema opens no session");
        let runs = Runs::default();
        let run = runs.start(&new_id()).expect("a run");
        let read = pb::ReadDataRows {
            namespace: "public".into(),
            name: "kept".into(),
            ..Default::default()
        };
        let rows = sessions.read_data_rows(&target, &run, &read).await.expect("rows");
        assert_eq!(rows.error, None);
        let cells: Vec<&str> = rows.rows[0].cells.iter().map(|cell| cell.text.as_str()).collect();
        assert_eq!(cells, ["1", "one"]);
        assert_eq!(
            names(
                &sessions
                    .read_data_schema(&target, &pb::ReadDataSchema::default())
                    .await
                    .expect("kept")
            ),
            ["gone", "kept"]
        );
        // `refresh` reads it again; `forget` drops it with the sessions.
        let refreshed = sessions
            .read_data_schema(
                &target,
                &pb::ReadDataSchema {
                    refresh: true,
                    ..Default::default()
                },
            )
            .await
            .expect("refreshed");
        assert_eq!(names(&refreshed), ["kept"]);
        drop(kept);
        sessions.forget("w", &["c".to_string()]).await;
        assert!(lock(&sessions.connections).is_empty());
        let deadline = Instant::now() + Duration::from_secs(30);
        while bastion_sessions(&admin).await != "0" {
            assert!(Instant::now() < deadline, "the forgotten session is still open");
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
        let read_again = sessions.read_data_rows(&target, &run, &read).await.expect_err("no kept schema");
        assert_eq!(read_again.message, "No table public.kept. Refresh the schema.");
    }

    #[test]
    fn e3753_missing_index_counters_are_not_zero_and_partial_counters_are_not_numbers() -> Result<(), Box<dyn std::error::Error>> {
        let mut row = pb::DataRow::default();
        row.cells.resize(8, pb::DataCell::default());
        row.cells[0].text = "by_name".into();
        row.cells[5].is_null = true;
        row.cells[6].text = "0".into();
        let stats = index_activity(&row)?;
        assert_eq!(stats.bytes, None);
        assert_eq!(stats.scans, Some(0));
        assert_eq!(pb::DataIndexActivity::decode(&*stats.encode_to_vec())?, stats);
        row.cells[6].text = "-1".into();
        assert!(index_activity(&row).is_err());
        row.cells[6].text = "92".into();
        row.cells[6].cut = true;
        assert_eq!(index_activity(&row)?.scans, None);
        row.cells[6].is_null = true;
        row.cells[6].cut = false;
        assert_eq!(index_activity(&row)?.scans, None);
        row.cells[7].text = "invalid".into();
        assert!(index_activity(&row).is_err());
        Ok(())
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3753_catalog_tracks_only_the_queried_indexes_and_excludes_included_columns() -> Result<(), Box<dyn std::error::Error>> {
        let server = tokio::task::spawn_blocking(Server::start).await?;
        let admin = server.admin().await;
        admin
            .batch_execute(
                r#"CREATE TABLE artists (id int PRIMARY KEY, title text, "Sort, key" int, extra int);
               CREATE INDEX "Posts today" ON artists ("Sort, key", lower(title)) INCLUDE (extra);
               CREATE SCHEMA other;
               CREATE TABLE other.artists (id int, extra int);
               CREATE INDEX "Posts today" ON other.artists (extra);"#,
            )
            .await?;
        let sessions = Sessions::default();
        let url = address::parse(&format!(
            "postgresql://postgres@/postgres?host={}&port={}",
            server.dir.path().display(),
            server.port
        ))
        .map_err(|_| "invalid test address")?;
        let target = Target {
            workspace_id: "w",
            connection_id: "c",
            address: "postgres://postgres@[socket]/postgres",
            url: &url,
        };
        sessions.read_data_schema(&target, &pb::ReadDataSchema::default()).await?;
        let read = pb::ReadDataStructure {
            namespace: "public".into(),
            name: "artists".into(),
            ..Default::default()
        };
        let result = sessions.read_data_structure(&target, &read).await?;
        assert_eq!(result.index_activity.len(), 2);
        let primary = result
            .index_activity
            .iter()
            .find(|index| index.name == "artists_pkey")
            .ok_or("missing primary")?;
        assert_eq!(primary.access_method, "btree");
        assert_eq!(primary.keys, ["id"]);
        assert!(primary.scans.is_some());
        assert!(primary.bytes.is_some_and(|size| size > 0));
        let other = result
            .index_activity
            .iter()
            .find(|index| index.name == "Posts today")
            .ok_or("missing expression index")?;
        assert_eq!(other.keys, [r#""Sort, key""#, "lower(title)"]);
        assert_eq!(pb::DataStructure::decode(&*result.encode_to_vec())?, result);
        Ok(())
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3758_reads_only_direct_dependencies_without_executing_the_view() -> Result<(), Box<dyn std::error::Error>> {
        let server = tokio::task::spawn_blocking(Server::start).await?;
        let admin = server.admin().await;
        admin
            .batch_execute(
                r#"CREATE SCHEMA "Other team";
               CREATE TABLE public."Results, v2" (id int PRIMARY KEY, title text);
               CREATE TABLE "Other team"."Results, v2" (id int PRIMARY KEY, title text);
               CREATE VIEW report AS
                  SELECT a.id, a.title, b.title AS other_title
                  FROM public."Results, v2" a JOIN "Other team"."Results, v2" b ON b.id = a.id;
               CREATE MATERIALIZED VIEW report_snapshot AS SELECT * FROM report WITH NO DATA;
               CREATE VIEW no_source AS SELECT 1 / 0 AS would_fail;
               CREATE VIEW catalog_only AS SELECT relname FROM pg_catalog.pg_class;"#,
            )
            .await?;
        let sessions = Sessions::default();
        let url = address::parse(&format!(
            "postgresql://postgres@/postgres?host={}&port={}",
            server.dir.path().display(),
            server.port
        ))
        .map_err(|_| "invalid test address")?;
        let target = Target {
            workspace_id: "w",
            connection_id: "c",
            address: "postgres://postgres@[socket]/postgres",
            url: &url,
        };
        sessions.read_data_schema(&target, &pb::ReadDataSchema::default()).await?;
        let source = |namespace: &str, name: &str| pb::DataViewSource {
            namespace: namespace.into(),
            name: name.into(),
        };
        for (name, expected) in [
            ("Results, v2", vec![]),
            ("no_source", vec![]),
            ("catalog_only", vec![]),
            ("report_snapshot", vec![source("public", "report")]),
            ("report", vec![source("Other team", "Results, v2"), source("public", "Results, v2")]),
        ] {
            let read = pb::ReadDataStructure {
                namespace: "public".into(),
                name: name.into(),
                ..Default::default()
            };
            let structure = sessions.read_data_structure(&target, &read).await?;
            assert_eq!(structure.view_sources, expected, "{name}");
            assert_eq!(pb::DataStructure::decode(&*structure.encode_to_vec())?, structure);
        }
        Ok(())
    }
}
