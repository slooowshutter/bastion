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
//!
//! **Read only.** The file is opened read only with `query_only` on, so a
//! write fails with "attempt to write a readonly database". The console also
//! refuses `ATTACH` and `VACUUM`, which `query_only` lets through: the first
//! opens any database file of the host, and `VACUUM INTO` makes a new file
//! before it fails.

use std::collections::HashMap;
use std::path::Path;
use std::sync::{Arc, Mutex, Weak};
use std::time::{Duration, Instant};

use pitwall_core::EngineError;
use pitwall_core::limits::{
    DATA_CELL_FULL_MAX_BYTES, DATA_CELL_MAX_BYTES, DATA_IDLE_CLOSE, DATA_PAGE_ROWS, DATA_QUERY_ROWS_MAX, DATA_QUERY_TIMEOUT,
    DATA_RESULT_BYTES, DATA_SCHEMA_OBJECTS_MAX, DATA_SQLITE_BUSY_TIMEOUT,
};
use pitwall_protocol::pb;
use pitwall_protocol::pb::ErrorCode;
use pitwall_store::ProjectRow;
use prost::Message;
use rusqlite::fallible_iterator::FallibleIterator;
use rusqlite::types::{Value, ValueRef};
use rusqlite::{Batch, Connection, InterruptHandle, OpenFlags, OptionalExtension, Row, Statement, ffi};
use tracing::warn;

use super::{Run, lock};
use crate::files;

/// A file's place in `Sessions`: the workspace and the `connection_id`.
type Key = (String, String);

/// The open connections, by workspace and file.
type Open = Mutex<HashMap<Key, Arc<Session>>>;

/// The SQLite connections of the engine (3.3): one for each workspace and
/// file, opened by `rusqlite` with `SQLITE_OPEN_READ_ONLY` and
/// `SQLITE_OPEN_NO_MUTEX`, then `PRAGMA query_only = ON` and a busy timeout
/// of `DATA_SQLITE_BUSY_TIMEOUT`, and the schema kept for each (3.5). Closed
/// as a Postgres session is: after `DATA_IDLE_CLOSE` with no command, when
/// the file leaves the finder's answer (`forget`), and when the engine stops
/// (this value is dropped).
#[derive(Default)]
pub(crate) struct Sessions {
    open: Arc<Open>,
    /// The kept schemas (3.5). They stay until `refresh` or `forget`, also
    /// when an idle connection closes.
    schemas: Mutex<HashMap<Key, Arc<pb::DataSchema>>>,
}

/// One SQLite file of a workspace, as the frame gives it.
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

impl Target<'_> {
    fn key(&self) -> Key {
        (self.workspace_id.to_string(), self.connection_id.to_string())
    }
}

impl Sessions {
    /// `read_data_schema` (3.5). The schema kept for the file answers with
    /// no query, unless `read.refresh` is true or the file left the finder's
    /// answer since (`forget`). Else one namespace `main`: the objects of
    /// `sqlite_schema` (`table` and `view`, not names that start with
    /// `sqlite_`), the columns of `pragma_table_xinfo` (hidden ones left out)
    /// with the declared type as written, `has_estimate` false, no enums;
    /// `server` is `SQLite <sqlite_version()>`; at most
    /// `DATA_SCHEMA_OBJECTS_MAX` objects and `DATA_RESULT_BYTES` (then
    /// `cut`). The answer is kept.
    ///
    /// A file that does not open: `TOOL_FAILED` "Could not connect to
    /// <address>: <reason>." (3.1 rule 6).
    pub(crate) async fn read_data_schema(&self, target: &Target<'_>, read: &pb::ReadDataSchema) -> Result<pb::DataSchema, EngineError> {
        let key = target.key();
        if !read.refresh
            && let Some(kept) = lock(&self.schemas).get(&key)
        {
            return Ok(pb::DataSchema::clone(kept));
        }
        let session = self.session(target).await?;
        let schema = call(&session, None, DATA_QUERY_TIMEOUT, read_schema)
            .await?
            .map_err(|error| unreadable(target, &error))?;
        lock(&self.schemas).insert(key, Arc::new(schema.clone()));
        Ok(schema)
    }

    /// `read_data_structure` (3.6): the object must be in the kept schema,
    /// else `NOT_FOUND` "No table <namespace>.<name>. Refresh the schema."
    /// Then the fields of the SQLite column of 3.6.
    pub(crate) async fn read_data_structure(
        &self,
        target: &Target<'_>,
        read: &pb::ReadDataStructure,
    ) -> Result<pb::DataStructure, EngineError> {
        let (schema, object) = self.kept(target, &read.namespace, &read.name)?;
        let session = self.session(target).await?;
        let structure = call(&session, None, DATA_QUERY_TIMEOUT, move |conn, _| {
            read_structure(conn, &schema, object)
        })
        .await?
        .map_err(|error| unreadable(target, &error))?;
        let bytes = structure.encoded_len();
        if bytes > DATA_RESULT_BYTES {
            return Err(EngineError::internal(
                "read_data_structure",
                format!("the answer is {bytes} bytes, above DATA_RESULT_BYTES"),
            ));
        }
        Ok(structure)
    }

    /// `read_data_rows` (3.7) for `run`: the object and every column named
    /// must be in the kept schema (`NOT_FOUND` as 3.6, `INVALID_ARGUMENT` for
    /// a column); the one `SELECT` of 3.7 with names from the kept schema in
    /// `"…"` and each value bound as `?`; the order of rule 2 (`rowid` for a
    /// table with one and no primary key); `LIMIT DATA_PAGE_ROWS + 1`; the
    /// answer with the columns of the schema, at most `DATA_PAGE_ROWS` rows
    /// and `DATA_RESULT_BYTES` of rows (rule 6), `more`, `elapsed_ms`. A
    /// failed statement, a run longer than `DATA_QUERY_TIMEOUT` and a stop
    /// are `DataResult.error` (3.11).
    pub(crate) async fn read_data_rows(
        &self,
        target: &Target<'_>,
        run: &Run,
        read: &pb::ReadDataRows,
    ) -> Result<pb::DataResult, EngineError> {
        let (_, object) = self.kept(target, &read.namespace, &read.name)?;
        let query = rows_query(&object, read)?;
        self.run_query(target, run, query, DATA_PAGE_ROWS, DATA_CELL_MAX_BYTES).await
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
        self.console(target, run, &query.sql, DATA_QUERY_TIMEOUT).await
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
        let (_, object) = self.kept(target, &read.namespace, &read.name)?;
        let query = cell_query(&object, read)?;
        self.run_query(target, run, query, 1, DATA_CELL_FULL_MAX_BYTES).await
    }

    /// Closes the connections, and drops the kept schema, of the files
    /// `gone` of the workspace `workspace_id`: they left the finder's answer
    /// (3.2). `gone` holds `connection_id`s, never empty. A failure is
    /// logged with its cause.
    pub(crate) async fn forget(&self, workspace_id: &str, gone: &[String]) {
        let closing: Vec<Arc<Session>> = gone
            .iter()
            .filter_map(|connection_id| {
                let key = (workspace_id.to_string(), connection_id.clone());
                lock(&self.schemas).remove(&key);
                lock(&self.open).remove(&key)
            })
            .collect();
        if closing.is_empty() {
            return;
        }
        if let Err(error) = tokio::task::spawn_blocking(move || closing.into_iter().for_each(close)).await {
            warn!(%error, "the SQLite connections of a workspace could not be closed");
        }
    }

    /// The kept schema and its object `namespace.name` (3.6).
    fn kept(&self, target: &Target<'_>, namespace: &str, name: &str) -> Result<(Arc<pb::DataSchema>, pb::DataObject), EngineError> {
        let schema = lock(&self.schemas).get(&target.key()).cloned();
        schema
            .and_then(|schema| {
                let object = schema
                    .namespaces
                    .iter()
                    .filter(|space| space.name == namespace)
                    .flat_map(|space| &space.objects)
                    .find(|object| object.name == name)
                    .cloned()?;
                Some((schema, object))
            })
            .ok_or_else(|| EngineError::not_found(format!("No table {namespace}.{name}. Refresh the schema.")))
    }

    /// The connection of the file, opened now if it is not (3.3). A file
    /// that does not open: `TOOL_FAILED` (3.1 rule 6).
    async fn session(&self, target: &Target<'_>) -> Result<Arc<Session>, EngineError> {
        let key = target.key();
        if let Some(session) = lock(&self.open).get(&key) {
            return Ok(session.clone());
        }
        let (folder, project, path) = (target.folder.to_path_buf(), target.project.clone(), target.path.to_string());
        let conn = tokio::task::spawn_blocking(move || open(&folder, &project, &path))
            .await
            .map_err(|error| EngineError::internal("opening a SQLite file", error))?
            .map_err(|reason| EngineError::new(ErrorCode::ToolFailed, format!("Could not connect to {}: {reason}.", target.path)))?;
        let session = Arc::new(Session {
            interrupt: Arc::new(conn.get_interrupt_handle()),
            conn: Arc::new(tokio::sync::Mutex::new(conn)),
            used: Mutex::new(Instant::now()),
        });
        let kept = lock(&self.open).entry(key.clone()).or_insert_with(|| session.clone()).clone();
        if Arc::ptr_eq(&kept, &session) {
            tokio::spawn(close_idle(
                Arc::downgrade(&self.open),
                key,
                Arc::downgrade(&session),
                DATA_IDLE_CLOSE,
            ));
        } else {
            // Another command opened the file meanwhile: this one goes.
            tokio::task::spawn_blocking(move || close(session));
        }
        Ok(kept)
    }

    /// A page of rows (3.7) or a cell (3.9) for `run`: `query` with at most
    /// `max` rows of cells cut at `cell_max`.
    async fn run_query(
        &self,
        target: &Target<'_>,
        run: &Run,
        query: Query,
        max: usize,
        cell_max: usize,
    ) -> Result<pb::DataResult, EngineError> {
        if run.stopped() {
            return Ok(failed(&interrupted(), Some(Halt::Stopped), Instant::now()));
        }
        let session = self.session(target).await?;
        call(&session, Some(run), DATA_QUERY_TIMEOUT, move |conn, brake| {
            let started = Instant::now();
            let read = conn
                .prepare(&query.sql)
                .and_then(|mut statement| collect(&mut statement, rusqlite::params_from_iter(query.values), max, cell_max, brake));
            answer(read, query.columns, String::new(), brake, started)
        })
        .await?
    }

    /// `run_data_query` with the time limit `limit` (3.11).
    async fn console(&self, target: &Target<'_>, run: &Run, sql: &str, limit: Duration) -> Result<pb::DataResult, EngineError> {
        if run.stopped() {
            return Ok(failed(&interrupted(), Some(Halt::Stopped), Instant::now()));
        }
        let session = self.session(target).await?;
        let sql = sql.to_string();
        call(&session, Some(run), limit, move |conn, brake| console_statement(conn, brake, &sql)).await?
    }
}

// ------------------------------------------------------------ connections

/// One open file.
struct Session {
    /// Held by one command for all its work (3.3): the next waits its turn.
    conn: Arc<tokio::sync::Mutex<Connection>>,
    interrupt: Arc<InterruptHandle>,
    /// The start or the end of its last command, for `DATA_IDLE_CLOSE`.
    used: Mutex<Instant>,
}

impl Session {
    fn touch(&self) {
        *lock(&self.used) = Instant::now();
    }
}

/// Opens `path` of the workspace in `folder` by 3.3. The error is the
/// `<reason>` of 3.1 rule 6.
fn open(folder: &Path, project: &ProjectRow, path: &str) -> Result<Connection, String> {
    let place = files::resolve(folder, project, path).map_err(|error| error.message)?;
    // `resolve` gives a place with no link in it; `NOFOLLOW` refuses a link
    // put there since.
    let flags = OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX | OpenFlags::SQLITE_OPEN_NOFOLLOW;
    let opened = || -> rusqlite::Result<Connection> {
        let conn = Connection::open_with_flags(&place, flags)?;
        conn.execute_batch("PRAGMA query_only = ON")?;
        conn.busy_timeout(DATA_SQLITE_BUSY_TIMEOUT)?;
        // Opening reads nothing: a file that is not a database fails here,
        // not at its first command.
        conn.query_row("SELECT count(*) FROM sqlite_schema", [], |_| Ok(()))?;
        Ok(conn)
    };
    opened().map_err(|error| message_of(&error))
}

/// Closes a connection that no command holds. One that a command still
/// holds closes when that command ends.
fn close(session: Arc<Session>) {
    let Ok(session) = Arc::try_unwrap(session) else {
        return;
    };
    let Ok(conn) = Arc::try_unwrap(session.conn) else {
        return;
    };
    if let Err((_, error)) = conn.into_inner().close() {
        warn!(%error, "a SQLite connection did not close cleanly");
    }
}

/// Closes the connection `session` of `key` once it had no command for
/// `idle` (3.3). Ends when it left `open` another way.
async fn close_idle(open: Weak<Open>, key: Key, session: Weak<Session>, idle: Duration) {
    loop {
        let wait = {
            let (Some(open), Some(current)) = (open.upgrade(), session.upgrade()) else {
                return;
            };
            let mut map = lock(&open);
            if !map.get(&key).is_some_and(|kept| Arc::ptr_eq(kept, &current)) {
                return;
            }
            let left = idle.saturating_sub(lock(&current.used).elapsed());
            if left.is_zero() && current.conn.try_lock().is_ok() {
                let gone = map.remove(&key);
                drop((map, current));
                if let Some(gone) = gone {
                    tokio::task::spawn_blocking(move || close(gone));
                }
                return;
            }
            if left.is_zero() { idle } else { left }
        };
        tokio::time::sleep(wait).await;
    }
}

// --------------------------------------------------------- stops (3.10)

/// Why a statement was interrupted (3.11).
#[derive(Debug, Clone, Copy, PartialEq)]
enum Halt {
    Stopped,
    TimedOut,
}

/// What stops the statement of one command. `stop_data_run` (through the
/// register), the time limit and the end of the command share it.
struct Brake {
    interrupt: Arc<InterruptHandle>,
    state: Mutex<BrakeState>,
}

#[derive(Default)]
struct BrakeState {
    halt: Option<Halt>,
    /// The command gave the connection back.
    released: bool,
}

impl Brake {
    /// Asks the command to stop, and interrupts its statement while it holds
    /// the connection, never a statement of the next command. The first
    /// reason stays.
    fn pull(&self, why: Halt) {
        let mut state = lock(&self.state);
        state.halt.get_or_insert(why);
        if !state.released {
            self.interrupt.interrupt();
        }
    }

    fn halt(&self) -> Option<Halt> {
        lock(&self.state).halt
    }

    fn release(&self) {
        lock(&self.state).released = true;
    }
}

/// A command whose future is dropped before its answer stops its statement,
/// so that no endless statement keeps the connection.
struct PullOnDrop(Arc<Brake>);

impl Drop for PullOnDrop {
    fn drop(&mut self) {
        self.0.pull(Halt::Stopped);
    }
}

/// Runs `work` off the runtime on the connection of `session`, alone on it
/// (3.3). A stop of `run` (3.10) and the end of `limit` (3.11) interrupt
/// its statement, and the work reads why in its `Brake`.
///
/// SQLite forgets an interrupt that comes while no statement runs, so the
/// work also reads the brake before a statement and between rows.
async fn call<T, F>(session: &Session, run: Option<&Run>, limit: Duration, work: F) -> Result<T, EngineError>
where
    T: Send + 'static,
    F: FnOnce(&Connection, &Brake) -> T + Send + 'static,
{
    let conn = session.conn.clone().lock_owned().await;
    session.touch();
    let brake = Arc::new(Brake {
        interrupt: session.interrupt.clone(),
        state: Mutex::default(),
    });
    let _dropped = PullOnDrop(brake.clone());
    if let Some(run) = run {
        let stop = brake.clone();
        run.set_stop(Box::new(move || stop.pull(Halt::Stopped)));
    }
    let inner = brake.clone();
    let mut task = tokio::task::spawn_blocking(move || {
        let out = work(&conn, &inner);
        (conn, out)
    });
    let deadline = tokio::time::sleep(limit);
    tokio::pin!(deadline);
    let joined = tokio::select! {
        biased;
        joined = &mut task => joined,
        () = &mut deadline => {
            brake.pull(Halt::TimedOut);
            (&mut task).await
        }
    };
    brake.release();
    session.touch();
    let (_conn, out) = joined.map_err(|error| EngineError::internal("a SQLite command", error))?;
    Ok(out)
}

// ------------------------------------------------------------ the schema

/// The objects and columns of 3.5.
fn read_schema(conn: &Connection, brake: &Brake) -> rusqlite::Result<pb::DataSchema> {
    let version: String = conn.query_row("SELECT sqlite_version()", [], |row| row.get(0))?;
    let mut schema = pb::DataSchema {
        server: format!("SQLite {version}"),
        ..Default::default()
    };
    let mut main = pb::DataNamespace {
        name: "main".into(),
        ..Default::default()
    };
    // The bytes of the answer but the namespace, with `cut` set; and of the
    // namespace so far.
    let around = schema.encoded_len() + 2;
    let mut inside = main.encoded_len();
    let mut list = conn.prepare(
        "SELECT name, type FROM sqlite_schema WHERE type IN ('table', 'view') AND name NOT LIKE 'sqlite\\_%' ESCAPE '\\' ORDER BY name",
    )?;
    let found = list
        .query_map([], |row| Ok((text(row, 0)?, text(row, 1)?)))?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    let mut xinfo =
        conn.prepare("SELECT name, type, \"notnull\", dflt_value, pk FROM pragma_table_xinfo(?1, 'main') WHERE hidden <> 1 ORDER BY cid")?;
    for (name, kind) in found {
        halted(brake)?;
        let columns = match read_columns(&mut xinfo, &name) {
            Ok(columns) => columns,
            Err(error) if is_interrupt(&error) => return Err(error),
            // A virtual table whose module this build lacks: listed without
            // its columns.
            Err(error) => {
                warn!(table = name.as_str(), %error, "the columns of a SQLite table could not be read");
                Vec::new()
            }
        };
        let kind = if kind == "view" {
            pb::DataObjectKind::View
        } else {
            pb::DataObjectKind::Table
        };
        let object = pb::DataObject {
            name,
            kind: kind as i32,
            columns,
            ..Default::default()
        };
        let next = inside + delimited(object.encoded_len());
        if main.objects.len() == DATA_SCHEMA_OBJECTS_MAX || around + delimited(next) > DATA_RESULT_BYTES {
            schema.cut = true;
            break;
        }
        inside = next;
        main.objects.push(object);
    }
    schema.namespaces.push(main);
    Ok(schema)
}

fn read_columns(statement: &mut Statement<'_>, table: &str) -> rusqlite::Result<Vec<pb::DataColumn>> {
    statement
        .query_map([table], |row| {
            Ok(pb::DataColumn {
                name: text(row, 0)?,
                r#type: text(row, 1)?,
                nullable: row.get::<_, i64>(2)? == 0,
                default_value: text(row, 3)?,
                key_position: u32::try_from(row.get::<_, i64>(4)?).unwrap_or(0),
                comment: String::new(),
            })
        })?
        .collect()
}

/// The bytes of a message of `len` bytes in a field of its parent.
fn delimited(len: usize) -> usize {
    1 + prost::length_delimiter_len(len) + len
}

/// The SQLite column of 3.6 for `object` of the kept `schema`.
fn read_structure(conn: &Connection, schema: &pb::DataSchema, object: pb::DataObject) -> rusqlite::Result<pb::DataStructure> {
    let name = object.name.clone();
    let objects: Vec<&pb::DataObject> = schema.namespaces.iter().flat_map(|space| &space.objects).collect();
    // The foreign keys of every table, from this one or to it.
    let mut keys: Vec<(i64, pb::DataForeignKey)> = Vec::new();
    let mut statement = conn.prepare(
        "SELECT m.name, f.id, f.\"table\", f.\"from\", f.\"to\", f.on_update, f.on_delete \
         FROM sqlite_schema AS m, pragma_foreign_key_list(m.name, 'main') AS f \
         WHERE m.type = 'table' AND (m.name = ?1 OR f.\"table\" = ?1 COLLATE NOCASE) ORDER BY m.name, f.id, f.seq",
    )?;
    let mut rows = statement.query([&name])?;
    while let Some(row) = rows.next()? {
        let (from_name, id) = (text(row, 0)?, row.get::<_, i64>(1)?);
        if !keys.last().is_some_and(|(last, key)| *last == id && key.from_name == from_name) {
            let to_name = text(row, 2)?;
            // The kept name of the table it points to, as `REFERENCES` may
            // write it in another case.
            let to_name = objects
                .iter()
                .find(|other| other.name.eq_ignore_ascii_case(&to_name))
                .map_or(to_name, |other| other.name.clone());
            let key = pb::DataForeignKey {
                from_namespace: "main".into(),
                from_name,
                to_namespace: "main".into(),
                to_name,
                on_update: text(row, 5)?,
                on_delete: text(row, 6)?,
                ..Default::default()
            };
            keys.push((id, key));
        }
        if let Some((_, key)) = keys.last_mut() {
            key.from_columns.push(text(row, 3)?);
            // `REFERENCES parent` with no column names the parent's key.
            let to = match row.get_ref(4)? {
                ValueRef::Null => objects
                    .iter()
                    .find(|other| other.name == key.to_name)
                    .and_then(|parent| {
                        key_columns(parent)
                            .get(key.from_columns.len() - 1)
                            .map(|column| column.name.clone())
                    })
                    .unwrap_or_default(),
                _ => text(row, 4)?,
            };
            key.to_columns.push(to);
        }
    }
    let keys_out = keys
        .iter()
        .filter(|(_, key)| key.from_name == name)
        .map(|(_, key)| key.clone())
        .collect();
    let keys_in = keys
        .into_iter()
        .filter(|(_, key)| key.to_name == name)
        .map(|(_, key)| key)
        .collect();

    let indexes = conn
        .prepare(
            "SELECT i.name, i.\"unique\", i.origin, s.sql FROM pragma_index_list(?1, 'main') AS i \
             LEFT JOIN sqlite_schema AS s ON s.type = 'index' AND s.name = i.name ORDER BY i.name",
        )?
        .query_map([&name], |row| {
            Ok(pb::DataIndex {
                name: text(row, 0)?,
                unique: row.get::<_, i64>(1)? != 0,
                primary: text(row, 2)? == "pk",
                definition: text(row, 3)?,
            })
        })?
        .collect::<rusqlite::Result<_>>()?;
    let triggers = conn
        .prepare("SELECT name, sql FROM sqlite_schema WHERE type = 'trigger' AND tbl_name = ?1 COLLATE NOCASE ORDER BY name")?
        .query_map([&name], |row| {
            Ok(pb::DataNamedText {
                name: text(row, 0)?,
                definition: text(row, 1)?,
            })
        })?
        .collect::<rusqlite::Result<_>>()?;
    let definition = conn
        .query_row(
            "SELECT sql FROM sqlite_schema WHERE type IN ('table', 'view') AND name = ?1",
            [&name],
            |row| text(row, 0),
        )
        .optional()?
        .unwrap_or_default();
    Ok(pb::DataStructure {
        object: Some(object),
        keys_out,
        keys_in,
        indexes,
        triggers,
        definition,
        ..Default::default()
    })
}

/// A text of the catalog. A name that is not UTF-8 gets U+FFFD; `NULL` is
/// empty.
fn text(row: &Row<'_>, index: usize) -> rusqlite::Result<String> {
    Ok(match row.get_ref(index)? {
        ValueRef::Null => String::new(),
        ValueRef::Integer(number) => number.to_string(),
        ValueRef::Real(number) => number.to_string(),
        ValueRef::Text(bytes) | ValueRef::Blob(bytes) => String::from_utf8_lossy(bytes).into_owned(),
    })
}

/// A read of the catalog that failed after the file opened.
fn unreadable(target: &Target<'_>, error: &rusqlite::Error) -> EngineError {
    EngineError::new(
        ErrorCode::ToolFailed,
        format!("Could not read {}: {}.", target.path, message_of(error)),
    )
}

// ----------------------------------------------------- rows (3.7, 3.9)

/// A statement of 3.7 or 3.9 built from the kept schema: names quoted (rule
/// 4), every value bound.
struct Query {
    sql: String,
    values: Vec<Value>,
    columns: Vec<pb::DataResultColumn>,
}

/// A name of the kept schema in `"…"`, every `"` doubled.
fn quote(name: &str) -> String {
    format!("\"{}\"", name.replace('"', "\"\""))
}

fn column<'a>(object: &'a pb::DataObject, name: &str) -> Result<&'a pb::DataColumn, EngineError> {
    object
        .columns
        .iter()
        .find(|column| column.name == name)
        .ok_or_else(|| EngineError::invalid(format!("No column {name} in main.{}. Refresh the schema.", object.name)))
}

fn result_column(column: &pb::DataColumn) -> pb::DataResultColumn {
    pb::DataResultColumn {
        name: column.name.clone(),
        r#type: column.r#type.clone(),
    }
}

/// The primary key's columns, in key order.
fn key_columns(object: &pb::DataObject) -> Vec<&pb::DataColumn> {
    let mut keys: Vec<&pb::DataColumn> = object.columns.iter().filter(|column| column.key_position > 0).collect();
    keys.sort_by_key(|column| column.key_position);
    keys
}

/// The `SELECT` of 3.7.
fn rows_query(object: &pb::DataObject, read: &pb::ReadDataRows) -> Result<Query, EngineError> {
    let mut values = Vec::new();
    let mut filters = Vec::new();
    for filter in &read.filters {
        let name = quote(&column(object, &filter.column)?.name);
        let (sql, binds) = match pb::DataFilterOp::try_from(filter.op) {
            Ok(pb::DataFilterOp::Equal) => (format!("{name} = ?"), 1),
            Ok(pb::DataFilterOp::NotEqual) => (format!("{name} <> ?"), 1),
            Ok(pb::DataFilterOp::Less) => (format!("{name} < ?"), 1),
            Ok(pb::DataFilterOp::Greater) => (format!("{name} > ?"), 1),
            Ok(pb::DataFilterOp::Contains) => (format!("instr(lower({name}), lower(?)) > 0"), 1),
            Ok(pb::DataFilterOp::StartsWith) => (format!("substr({name}, 1, length(?)) = ?"), 2),
            Ok(pb::DataFilterOp::IsNull) => (format!("{name} IS NULL"), 0),
            Ok(pb::DataFilterOp::NotNull) => (format!("{name} IS NOT NULL"), 0),
            Ok(pb::DataFilterOp::Unspecified) | Err(_) => return Err(EngineError::invalid("the op of a filter must be set")),
        };
        filters.push(sql);
        values.extend(std::iter::repeat_n(Value::Text(filter.value.clone()), binds));
    }
    let mut order = Vec::new();
    if !read.sort_column.is_empty() {
        let direction = if read.descending { "DESC" } else { "ASC" };
        order.push(format!("{} {direction}", quote(&column(object, &read.sort_column)?.name)));
    }
    let keys = key_columns(object);
    if keys.is_empty() && object.kind == pb::DataObjectKind::Table as i32 {
        // A table with no primary key has a rowid (WITHOUT ROWID needs one).
        order.push("rowid".into());
    }
    order.extend(keys.iter().map(|key| quote(&key.name)));
    let offset = i64::try_from(read.offset).map_err(|_| EngineError::invalid("offset is too large"))?;

    let names: Vec<String> = object.columns.iter().map(|column| quote(&column.name)).collect();
    let mut sql = format!("SELECT {} FROM \"main\".{}", names.join(", "), quote(&object.name));
    if !filters.is_empty() {
        sql.push_str(" WHERE ");
        sql.push_str(&filters.join(" AND "));
    }
    if !order.is_empty() {
        sql.push_str(" ORDER BY ");
        sql.push_str(&order.join(", "));
    }
    sql.push_str(" LIMIT ? OFFSET ?");
    values.extend([Value::Integer(DATA_PAGE_ROWS as i64 + 1), Value::Integer(offset)]);
    Ok(Query {
        sql,
        values,
        columns: object.columns.iter().map(result_column).collect(),
    })
}

/// The `SELECT` of 3.9.
fn cell_query(object: &pb::DataObject, read: &pb::ReadDataCell) -> Result<Query, EngineError> {
    let keys = key_columns(object);
    if keys.is_empty() {
        return Err(EngineError::new(ErrorCode::FailedPrecondition, "This table has no primary key."));
    }
    if read.key.len() != keys.len() {
        return Err(EngineError::invalid(format!(
            "key must hold {} texts, one for each key column",
            keys.len()
        )));
    }
    let column = column(object, &read.column)?;
    let matches: Vec<String> = keys.iter().map(|key| format!("{} = ?", quote(&key.name))).collect();
    Ok(Query {
        sql: format!(
            "SELECT {} FROM \"main\".{} WHERE {}",
            quote(&column.name),
            quote(&object.name),
            matches.join(" AND ")
        ),
        values: read.key.iter().map(|text| Value::Text(text.clone())).collect(),
        columns: vec![result_column(column)],
    })
}

// ------------------------------------------------------ the console (3.8)

/// One console statement on `conn`.
fn console_statement(conn: &Connection, brake: &Brake, sql: &str) -> Result<pb::DataResult, EngineError> {
    let started = Instant::now();
    let word = first_word(sql);
    if let Err(error) = guard(conn, &word) {
        return Ok(failed(&error, brake.halt(), started));
    }
    let mut batch = Batch::new(conn, sql);
    let mut statement = match batch.next() {
        Ok(Some(statement)) => statement,
        // Spaces and comments only.
        Ok(None) => {
            return Ok(pb::DataResult {
                elapsed_ms: elapsed(started),
                ..Default::default()
            });
        }
        Err(error) => return Ok(failed(&error, brake.halt(), started)),
    };
    if !matches!(batch.next(), Ok(None)) {
        return Err(EngineError::invalid("Run one statement at a time."));
    }
    let columns: Vec<pb::DataResultColumn> = statement
        .columns()
        .map(|column| pb::DataResultColumn {
            name: column.name().to_string(),
            r#type: column.decl_type().unwrap_or_default().to_string(),
        })
        .collect();
    let read = collect(&mut statement, [], DATA_QUERY_ROWS_MAX, DATA_CELL_MAX_BYTES, brake);
    drop(statement);
    // A `BEGIN` of the console ends with its run, so no lock outlives it.
    if !conn.is_autocommit()
        && let Err(error) = conn.execute_batch("ROLLBACK")
    {
        warn!(%error, "a transaction of the SQLite console could not be rolled back");
    }
    let tag = match &read {
        Ok(page) if !columns.is_empty() => format!("SELECT {}", page.rows.len()),
        _ => word,
    };
    answer(read, columns, tag, brake, started)
}

/// Before each console statement: `query_only` again, as a statement before
/// may have turned it off; `ATTACH` and `VACUUM` refused as writes (see the
/// head of this file).
fn guard(conn: &Connection, word: &str) -> rusqlite::Result<()> {
    conn.execute_batch("PRAGMA query_only = ON")?;
    if word == "ATTACH" || word == "VACUUM" {
        return Err(rusqlite::Error::SqliteFailure(
            ffi::Error::new(ffi::SQLITE_READONLY),
            Some("attempt to write a readonly database".into()),
        ));
    }
    Ok(())
}

/// The first word of the first statement, in capitals: spaces, comments and
/// empty statements before it skipped.
fn first_word(sql: &str) -> String {
    let mut rest = sql;
    loop {
        rest = rest.trim_start_matches(|c: char| c.is_whitespace() || c == ';');
        if let Some(after) = rest.strip_prefix("--") {
            rest = after.split_once('\n').map_or("", |(_, next)| next);
        } else if let Some(after) = rest.strip_prefix("/*") {
            rest = after.split_once("*/").map_or("", |(_, next)| next);
        } else {
            break;
        }
    }
    rest.chars()
        .take_while(|c| c.is_ascii_alphanumeric() || *c == '_')
        .collect::<String>()
        .to_ascii_uppercase()
}

// ------------------------------------------------- values and errors (3.11)

/// The rows that a statement gave.
#[derive(Default)]
struct Page {
    rows: Vec<pb::DataRow>,
    /// A row was left: the cap of rows, or the next row would take the rows
    /// above `DATA_RESULT_BYTES`.
    more: bool,
}

/// Runs `statement` with `params`: at most `max` rows of cells cut at
/// `cell_max`, stopping at the first row that would take the encoded rows
/// above `DATA_RESULT_BYTES` (3.7 rule 6, 3.8).
fn collect(
    statement: &mut Statement<'_>,
    params: impl rusqlite::Params,
    max: usize,
    cell_max: usize,
    brake: &Brake,
) -> rusqlite::Result<Page> {
    let width = statement.column_count();
    halted(brake)?;
    let mut rows = statement.query(params)?;
    let mut page = Page::default();
    let mut bytes = 0;
    while let Some(row) = rows.next()? {
        halted(brake)?;
        if page.rows.len() == max {
            page.more = true;
            break;
        }
        let cells = (0..width)
            .map(|index| row.get_ref(index).map(|value| cell(value, cell_max)))
            .collect::<rusqlite::Result<Vec<_>>>()?;
        let row = pb::DataRow { cells };
        let next = bytes + delimited(row.encoded_len());
        if next > DATA_RESULT_BYTES {
            page.more = true;
            break;
        }
        bytes = next;
        page.rows.push(row);
    }
    Ok(page)
}

/// The answer of a statement: its rows, or its error. A first row alone
/// above `DATA_RESULT_BYTES` cannot be sent: `INTERNAL` (3.1 rule 7).
fn answer(
    read: rusqlite::Result<Page>,
    columns: Vec<pb::DataResultColumn>,
    tag: String,
    brake: &Brake,
    started: Instant,
) -> Result<pb::DataResult, EngineError> {
    match read {
        Err(error) => Ok(failed(&error, brake.halt(), started)),
        Ok(page) if page.more && page.rows.is_empty() => Err(EngineError::internal(
            "a SQLite statement",
            "its first row is above DATA_RESULT_BYTES",
        )),
        Ok(page) => Ok(pb::DataResult {
            columns,
            rows: page.rows,
            more: page.more,
            elapsed_ms: elapsed(started),
            tag,
            ..Default::default()
        }),
    }
}

/// A cell of 3.11, its text cut at `max` bytes.
fn cell(value: ValueRef<'_>, max: usize) -> pb::DataCell {
    let whole = |text: String| pb::DataCell {
        bytes: text.len() as u64,
        text,
        ..Default::default()
    };
    match value {
        ValueRef::Null => pb::DataCell {
            is_null: true,
            ..Default::default()
        },
        ValueRef::Integer(number) => whole(number.to_string()),
        // `{:?}` is the shortest text that reads back as the same f64, and
        // keeps `1.0` apart from the integer 1.
        ValueRef::Real(number) => whole(format!("{number:?}")),
        ValueRef::Text(bytes) => {
            // Enough bytes for `max` of text: a character cut at the end of
            // `head` starts after `max`.
            let head = &bytes[..bytes.len().min(max + 4)];
            let mut text = String::from_utf8_lossy(head).into_owned();
            let cut = text.len() > max;
            text.truncate(text.floor_char_boundary(max));
            pb::DataCell {
                text,
                is_null: false,
                cut,
                bytes: bytes.len() as u64,
            }
        }
        ValueRef::Blob(bytes) => {
            const HEX: &[u8; 16] = b"0123456789abcdef";
            let shown = &bytes[..bytes.len().min(max / 2)];
            let mut text = String::with_capacity(shown.len() * 2 + 3);
            text.push_str("x'");
            for byte in shown {
                text.push(char::from(HEX[usize::from(byte >> 4)]));
                text.push(char::from(HEX[usize::from(byte & 0xf)]));
            }
            text.push('\'');
            pb::DataCell {
                text,
                is_null: false,
                cut: shown.len() < bytes.len(),
                bytes: bytes.len() as u64,
            }
        }
    }
}

/// The error of an interrupted statement.
fn interrupted() -> rusqlite::Error {
    rusqlite::Error::SqliteFailure(ffi::Error::new(ffi::SQLITE_INTERRUPT), None)
}

fn is_interrupt(error: &rusqlite::Error) -> bool {
    error.sqlite_error_code() == Some(rusqlite::ErrorCode::OperationInterrupted)
}

/// Interrupted when the brake was pulled, also before a statement starts.
fn halted(brake: &Brake) -> rusqlite::Result<()> {
    match brake.halt() {
        Some(_) => Err(interrupted()),
        None => Ok(()),
    }
}

/// SQLite's text of an error, without the statement that rusqlite adds.
fn message_of(error: &rusqlite::Error) -> String {
    match error {
        rusqlite::Error::SqliteFailure(_, Some(message)) => message.clone(),
        rusqlite::Error::SqlInputError { msg, .. } => msg.clone(),
        other => other.to_string(),
    }
}

/// A statement error (3.11): SQLite's message and its extended code; the
/// texts of 3.11 for a stop and the time limit.
fn failed(error: &rusqlite::Error, halt: Option<Halt>, started: Instant) -> pb::DataResult {
    let code = match error {
        rusqlite::Error::SqliteFailure(error, _) | rusqlite::Error::SqlInputError { error, .. } => error.extended_code.to_string(),
        _ => String::new(),
    };
    let message = match halt.filter(|_| is_interrupt(error)) {
        Some(Halt::Stopped) => "Stopped.".to_string(),
        Some(Halt::TimedOut) => format!(
            "The statement ran longer than {} seconds and was stopped.",
            DATA_QUERY_TIMEOUT.as_secs()
        ),
        None => message_of(error),
    };
    pb::DataResult {
        error: Some(pb::DataQueryError {
            message,
            code,
            ..Default::default()
        }),
        elapsed_ms: elapsed(started),
        ..Default::default()
    }
}

fn elapsed(started: Instant) -> u32 {
    u32::try_from(started.elapsed().as_millis()).unwrap_or(u32::MAX)
}

#[cfg(test)]
mod tests {
    use std::path::PathBuf;

    use pitwall_protocol::ids::new_id;

    use super::super::Runs;
    use super::*;

    const ENDLESS: &str = "WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM c) SELECT count(*) FROM c";

    /// A workspace folder in a temp folder, with its project.
    struct Place {
        _dir: tempfile::TempDir,
        folder: PathBuf,
        project: ProjectRow,
    }

    impl Place {
        fn new(sql: &str) -> Place {
            let dir = tempfile::tempdir().expect("temp dir");
            let folder = std::fs::canonicalize(dir.path()).expect("resolve");
            Connection::open(folder.join("app.db"))
                .expect("open")
                .execute_batch(sql)
                .expect("the test's SQL");
            Place {
                project: ProjectRow {
                    project_id: "22222222-2222-4222-8222-222222222222".into(),
                    name: "app".into(),
                    organization_id: "00000000-0000-4000-8000-000000000001".into(),
                    kind: pb::ProjectKind::Folder,
                    origin_url: String::new(),
                    main_path: folder.to_string_lossy().into_owned(),
                    settings: pb::ProjectSettings::default(),
                    branch_prefix: String::new(),
                    created_ms: 1,
                },
                folder,
                _dir: dir,
            }
        }

        fn target(&self) -> Target<'_> {
            Target {
                workspace_id: "w",
                connection_id: "c",
                folder: &self.folder,
                project: &self.project,
                path: "app.db",
            }
        }
    }

    fn schema_read(refresh: bool) -> pb::ReadDataSchema {
        pb::ReadDataSchema {
            refresh,
            ..Default::default()
        }
    }

    fn names(schema: &pb::DataSchema) -> Vec<&str> {
        schema.namespaces[0].objects.iter().map(|object| object.name.as_str()).collect()
    }

    fn message(result: &pb::DataResult) -> (&str, &str) {
        let error = result.error.as_ref().expect("a statement error");
        (error.message.as_str(), error.code.as_str())
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e1303_unit_the_time_limit_interrupts_a_statement_with_its_text() {
        let place = Place::new("CREATE TABLE t (x);");
        let (sessions, runs) = (Sessions::default(), Runs::default());
        let run = runs.start(&new_id()).expect("starts");
        let started = Instant::now();
        let result = sessions
            .console(&place.target(), &run, ENDLESS, Duration::from_millis(300))
            .await
            .expect("an answer");
        assert_eq!(message(&result), ("The statement ran longer than 30 seconds and was stopped.", "9"));
        assert!(started.elapsed() < Duration::from_secs(10), "{:?}", started.elapsed());
        // The connection serves the next statement.
        let next = runs.start(&new_id()).expect("starts");
        let result = sessions
            .console(&place.target(), &next, "SELECT 1", DATA_QUERY_TIMEOUT)
            .await
            .expect("rows");
        assert_eq!(result.tag, "SELECT 1");
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e1303_unit_a_stop_reaches_its_own_run_only() {
        let place = Place::new("CREATE TABLE t (x);");
        let (sessions, runs) = (Sessions::default(), Runs::default());
        let (first_id, second_id) = (new_id(), new_id());
        let (first, second) = (runs.start(&first_id).expect("starts"), runs.start(&second_id).expect("starts"));
        let target = place.target();
        let started = Instant::now();
        // The first holds the connection; the second waits for its turn and
        // is stopped there; the first is stopped later.
        let (one, two, stopped_first_at) = tokio::join!(
            async {
                let answer = sessions.console(&target, &first, ENDLESS, DATA_QUERY_TIMEOUT).await;
                (answer, started.elapsed())
            },
            async {
                tokio::time::sleep(Duration::from_millis(100)).await;
                sessions.console(&target, &second, "SELECT 1", DATA_QUERY_TIMEOUT).await
            },
            async {
                tokio::time::sleep(Duration::from_millis(300)).await;
                runs.stop(&second_id);
                tokio::time::sleep(Duration::from_millis(300)).await;
                let at = started.elapsed();
                runs.stop(&first_id);
                at
            }
        );
        let (one, ended_at) = one;
        assert_eq!(message(&one.expect("an answer")), ("Stopped.", "9"));
        assert!(ended_at >= stopped_first_at, "the stop of the second run reached the first");
        assert_eq!(message(&two.expect("an answer")), ("Stopped.", "9"));
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e1303_unit_a_run_stopped_before_it_starts_runs_nothing() {
        let place = Place::new("CREATE TABLE t (x);");
        let (sessions, runs) = (Sessions::default(), Runs::default());
        let id = new_id();
        let run = runs.start(&id).expect("starts");
        runs.stop(&id);
        let result = sessions
            .console(&place.target(), &run, "SELECT 1", DATA_QUERY_TIMEOUT)
            .await
            .expect("an answer");
        assert_eq!(message(&result), ("Stopped.", "9"));
        assert!(lock(&sessions.open).is_empty(), "no connection was opened");
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e1303_unit_an_idle_connection_closes_and_its_schema_stays_until_forget() {
        let place = Place::new("CREATE TABLE t (x); INSERT INTO t VALUES (1);");
        let (sessions, runs) = (Sessions::default(), Runs::default());
        let target = place.target();
        let schema = sessions.read_data_schema(&target, &schema_read(false)).await.expect("the schema");
        assert_eq!(names(&schema), ["t"]);
        let session = lock(&sessions.open).get(&target.key()).map(Arc::downgrade).expect("open");
        close_idle(Arc::downgrade(&sessions.open), target.key(), session, Duration::from_millis(50)).await;
        assert!(lock(&sessions.open).is_empty());

        // The kept schema answers with no connection, and the rows need no
        // schema read: a table made since is not seen.
        Connection::open(place.folder.join("app.db"))
            .expect("open")
            .execute_batch("CREATE TABLE later (y);")
            .expect("a new table");
        let kept = sessions.read_data_schema(&target, &schema_read(false)).await.expect("kept");
        assert_eq!(kept, schema);
        assert!(lock(&sessions.open).is_empty());
        let read = pb::ReadDataRows {
            namespace: "main".into(),
            name: "t".into(),
            ..Default::default()
        };
        let run = runs.start(&new_id()).expect("starts");
        let rows = sessions.read_data_rows(&target, &run, &read).await.expect("rows");
        assert_eq!(rows.rows.len(), 1);
        assert_eq!(lock(&sessions.open).len(), 1);
        assert_eq!(
            names(&sessions.read_data_schema(&target, &schema_read(false)).await.expect("kept")),
            ["t"]
        );

        // Gone from the finder's answer: closed, and the schema dropped.
        sessions.forget("w", &["c".to_string()]).await;
        assert!(lock(&sessions.open).is_empty() && lock(&sessions.schemas).is_empty());
        let error = sessions.read_data_rows(&target, &run, &read).await.expect_err("no kept schema");
        assert_eq!(
            (error.code, error.message.as_str()),
            (ErrorCode::NotFound, "No table main.t. Refresh the schema.")
        );
        // A refresh reads the file again.
        let fresh = sessions.read_data_schema(&target, &schema_read(true)).await.expect("fresh");
        assert_eq!(names(&fresh), ["later", "t"]);
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e1303_unit_the_schema_stops_at_its_object_cap() {
        let mut sql = String::new();
        for n in 0..=DATA_SCHEMA_OBJECTS_MAX {
            sql.push_str(&format!("CREATE TABLE t{n:05} (x);"));
        }
        let place = Place::new(&sql);
        let schema = Sessions::default()
            .read_data_schema(&place.target(), &schema_read(false))
            .await
            .expect("the schema");
        assert!(schema.cut);
        assert_eq!(schema.namespaces[0].objects.len(), DATA_SCHEMA_OBJECTS_MAX);
        assert!(schema.encoded_len() <= DATA_RESULT_BYTES);
    }

    #[test]
    fn e1303_unit_cells_by_3_11() {
        let text = |value: ValueRef<'_>, max: usize| {
            let cell = cell(value, max);
            (cell.text, cell.is_null, cell.cut, cell.bytes)
        };
        assert_eq!(text(ValueRef::Null, 8), (String::new(), true, false, 0));
        assert_eq!(text(ValueRef::Integer(-7), 8), ("-7".into(), false, false, 2));
        assert_eq!(text(ValueRef::Real(1.0), 8).0, "1.0");
        assert_eq!(text(ValueRef::Real(0.1), 8).0, "0.1");
        assert_eq!(text(ValueRef::Real(1e300), 8).0, "1e300");
        assert_eq!(text(ValueRef::Real(-2.5e-7), 8).0, "-2.5e-7");
        assert_eq!(text(ValueRef::Text(b""), 8), (String::new(), false, false, 0));
        assert_eq!(text(ValueRef::Text(b"abc"), 3), ("abc".into(), false, false, 3));
        assert_eq!(text(ValueRef::Text("ééé".as_bytes()), 5), ("éé".into(), false, true, 6));
        assert_eq!(text(ValueRef::Text(b"a\xffb"), 8), ("a\u{fffd}b".into(), false, false, 3));
        // A long text is read only up to its cut.
        let long = "é".repeat(100_000);
        assert_eq!(text(ValueRef::Text(long.as_bytes()), 7), ("ééé".into(), false, true, 200_000));
        assert_eq!(text(ValueRef::Blob(&[0, 255, 16]), 4), ("x'00ff'".into(), false, true, 3));
        assert_eq!(text(ValueRef::Blob(&[0, 255]), 4), ("x'00ff'".into(), false, false, 2));
        assert_eq!(text(ValueRef::Blob(&[]), 4), ("x''".into(), false, false, 0));
    }

    #[test]
    fn e1303_unit_the_first_word_of_a_statement() {
        assert_eq!(first_word("select 1"), "SELECT");
        assert_eq!(first_word("  -- a\n /* b\n c */ ;; attach 'x' AS y"), "ATTACH");
        assert_eq!(first_word("/*x*/Vacuum"), "VACUUM");
        assert_eq!(first_word("-- only a comment"), "");
        assert_eq!(first_word("/* never closed"), "");
        assert_eq!(first_word("(SELECT 1)"), "");
    }

    #[test]
    fn e1303_unit_names_are_quoted_and_values_bound() {
        assert_eq!(quote("a\"b"), "\"a\"\"b\"");
        let object = pb::DataObject {
            name: "t\"x".into(),
            kind: pb::DataObjectKind::Table as i32,
            columns: vec![pb::DataColumn {
                name: "c".into(),
                ..Default::default()
            }],
            ..Default::default()
        };
        let read = pb::ReadDataRows {
            filters: vec![pb::DataFilter {
                column: "c".into(),
                op: pb::DataFilterOp::StartsWith as i32,
                value: "'; DROP TABLE t; --".into(),
            }],
            offset: 7,
            ..Default::default()
        };
        let query = rows_query(&object, &read).expect("a query");
        assert_eq!(
            query.sql,
            "SELECT \"c\" FROM \"main\".\"t\"\"x\" WHERE substr(\"c\", 1, length(?)) = ? ORDER BY rowid LIMIT ? OFFSET ?"
        );
        let text = Value::Text("'; DROP TABLE t; --".into());
        assert_eq!(
            query.values,
            [text.clone(), text, Value::Integer(DATA_PAGE_ROWS as i64 + 1), Value::Integer(7)]
        );
        let view = pb::DataObject {
            kind: pb::DataObjectKind::View as i32,
            ..object
        };
        let query = rows_query(&view, &pb::ReadDataRows::default()).expect("a query");
        assert!(!query.sql.contains("ORDER BY"), "{}", query.sql);
        let huge = pb::ReadDataRows {
            offset: u64::MAX,
            ..Default::default()
        };
        assert_eq!(
            rows_query(&view, &huge).err().map(|error| error.code),
            Some(ErrorCode::InvalidArgument)
        );
    }
}
