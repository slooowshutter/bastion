//! Part 13 (CONTRACTS-13.md), card E1301: the database browser in the
//! engine. The frame of the seven commands: the finder's answer kept for
//! each workspace, the checks that need no driver, the register of the runs
//! in progress, and the call into the driver of the connection's kind.
//!
//! - `env_file.rs`, `address.rs`, `finder.rs`: the finder (section 2) and
//!   the reading of a Postgres address (3.4), E1301.
//! - `postgres.rs`: the Postgres driver, E1302. `sqlite.rs`: the SQLite
//!   driver, E1303.
//!
//! **Who calls.** `engine.rs` routes the commands here after its guard has
//! refused the device `cli` (3.1 rule 1). No answer is stored as a command
//! result, and every command runs beside the later commands of its
//! connection (rule 2).
//!
//! **Secrets.** The finder's answer keeps the passwords in memory only. An
//! error text here is fixed, or names an ID: never a field that can hold a
//! value of the owner's data.

mod address;
mod env_file;
pub mod finder;
mod postgres;
mod postgres_tls;
mod sqlite;

use std::collections::{HashMap, HashSet};
use std::future::Future;
use std::path::PathBuf;
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};

use pitwall_core::EngineError;
use pitwall_core::limits::{DATA_FILTER_VALUE_MAX_BYTES, DATA_FILTERS_MAX, DATA_RESULT_BYTES, DATA_SQL_MAX_BYTES};
use pitwall_protocol::ids::is_valid_id;
use pitwall_protocol::pb;
use pitwall_protocol::pb::ErrorCode;
use pitwall_store::ProjectRow;
use prost::Message;

use crate::engine::{Engine, failed, workspace_folder};
use finder::{Connection, Kind};

/// The text of 3.1 rule 4.
const GONE: &str = "The connection is not in this workspace any more. Refresh the list.";

/// What the engine keeps for the database browser.
#[derive(Default)]
pub(crate) struct Data {
    /// The finder's last answer for each workspace, with its secrets (3.2).
    found: Mutex<HashMap<String, Vec<Connection>>>,
    runs: Runs,
    postgres: postgres::Sessions,
    sqlite: sqlite::Sessions,
}

/// The `connection_id`s that left a workspace's answer, by driver.
#[derive(Debug, Default, PartialEq)]
struct Gone {
    postgres: Vec<String>,
    sqlite: Vec<String>,
}

impl Data {
    /// The connection `connection_id` of the workspace's last answer.
    fn kept(&self, workspace_id: &str, connection_id: &str) -> Option<Connection> {
        lock(&self.found)
            .get(workspace_id)?
            .iter()
            .find(|connection| connection.connection_id == connection_id)
            .cloned()
    }

    /// Keeps `connections` as the workspace's answer, in place of the one
    /// before (3.2). Gives the connections that left it.
    fn keep(&self, workspace_id: &str, connections: Vec<Connection>) -> Gone {
        let now: HashSet<String> = connections.iter().map(|c| c.connection_id.clone()).collect();
        let before = lock(&self.found).insert(workspace_id.to_string(), connections);
        let mut gone = Gone::default();
        for connection in before.unwrap_or_default() {
            if !now.contains(&connection.connection_id) {
                match connection.kind {
                    Kind::Postgres(_) => gone.postgres.push(connection.connection_id),
                    Kind::Sqlite(_) => gone.sqlite.push(connection.connection_id),
                }
            }
        }
        gone
    }

    /// Closes the sessions of the connections that left a workspace's
    /// answer (3.2). A driver is called only when one of its own left.
    async fn forget(&self, workspace_id: &str, gone: Gone) {
        if !gone.postgres.is_empty() {
            self.postgres.forget(workspace_id, &gone.postgres).await;
        }
        if !gone.sqlite.is_empty() {
            self.sqlite.forget(workspace_id, &gone.sqlite).await;
        }
    }

    /// 3.1 rule 4: the connection of the workspace's last answer; when it is
    /// not there, `find` runs the finder once more and keeps its answer, and
    /// a connection still unknown is `NOT_FOUND`.
    async fn connection<F, Fut>(&self, workspace_id: &str, connection_id: &str, find: F) -> Result<Connection, EngineError>
    where
        F: FnOnce() -> Fut,
        Fut: Future<Output = Result<(), EngineError>>,
    {
        if let Some(connection) = self.kept(workspace_id, connection_id) {
            return Ok(connection);
        }
        find().await?;
        self.kept(workspace_id, connection_id).ok_or_else(|| EngineError::not_found(GONE))
    }
}

// --------------------------------------------------------- the runs (3.10)

/// What stops one run: Postgres sends a cancel request, SQLite interrupts
/// (3.10). It must not block, and may be called from any thread.
pub(crate) type Stop = Box<dyn FnOnce() + Send>;

/// The runs of `read_data_rows`, `run_data_query` and `read_data_cell` in
/// progress, by `run_id`, for both drivers.
#[derive(Clone, Default)]
struct Runs(Arc<Mutex<HashMap<String, Slot>>>);

#[derive(Default)]
struct Slot {
    /// Given by the driver; taken when it is called.
    stop: Option<Stop>,
    /// `stop_data_run` asked.
    stopped: bool,
}

impl Runs {
    /// Puts `run_id` in the register until its `Run` is dropped. A `run_id`
    /// that is running: `INVALID_ARGUMENT` (3.1 rule 5).
    fn start(&self, run_id: &str) -> Result<Run, EngineError> {
        let mut runs = lock(&self.0);
        if runs.contains_key(run_id) {
            return Err(EngineError::invalid("this run_id is running already"));
        }
        runs.insert(run_id.to_string(), Slot::default());
        Ok(Run {
            run_id: run_id.to_string(),
            runs: self.clone(),
        })
    }

    /// `stop_data_run` (3.10): the run's stopper is called once, now or when
    /// the driver gives it. An unknown or ended `run_id`: nothing.
    fn stop(&self, run_id: &str) {
        let stop = {
            let mut runs = lock(&self.0);
            let Some(slot) = runs.get_mut(run_id) else {
                return;
            };
            slot.stopped = true;
            slot.stop.take()
        };
        if let Some(stop) = stop {
            stop();
        }
    }
}

/// One run in the register, from its start to its answer: dropping it takes
/// it out, also when the run failed (3.10).
pub(crate) struct Run {
    run_id: String,
    runs: Runs,
}

// The drivers of E1302 and E1303 call these.
#[allow(dead_code)]
impl Run {
    /// Gives the register what stops this run, as soon as its statement can
    /// be stopped. When `stop_data_run` came before, `stop` is called at
    /// once. A later call replaces the stopper before.
    pub(crate) fn set_stop(&self, stop: Stop) {
        let now = {
            let mut runs = lock(&self.runs.0);
            match runs.get_mut(&self.run_id) {
                Some(slot) if !slot.stopped => {
                    slot.stop = Some(stop);
                    None
                }
                _ => Some(stop),
            }
        };
        if let Some(stop) = now {
            stop();
        }
    }

    /// True once `stop_data_run` asked to stop this run: a driver does not
    /// start a statement then, and answers as for a stopped one (3.11).
    pub(crate) fn stopped(&self) -> bool {
        lock(&self.runs.0).get(&self.run_id).is_some_and(|slot| slot.stopped)
    }
}

impl Drop for Run {
    fn drop(&mut self) {
        lock(&self.runs.0).remove(&self.run_id);
    }
}

/// A name in SQL, the same in Postgres and SQLite (3.7 rule 4): in `"…"`,
/// every `"` doubled.
fn ident(name: &str) -> String {
    format!("\"{}\"", name.replace('"', "\"\""))
}

/// The primary key's columns of `object`, in key order.
fn key_columns(object: &pb::DataObject) -> Vec<&pb::DataColumn> {
    let mut keys: Vec<&pb::DataColumn> = object.columns.iter().filter(|column| column.key_position > 0).collect();
    keys.sort_by_key(|column| column.key_position);
    keys
}

/// The column of an answer for a column of the kept schema.
fn result_column(column: &pb::DataColumn) -> pb::DataResultColumn {
    pb::DataResultColumn {
        name: column.name.clone(),
        r#type: column.r#type.clone(),
    }
}

/// A lock whose holder panicked still guards sound data: each change under
/// it is one insert or one remove.
fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(PoisonError::into_inner)
}

// ----------------------------------------------------- the checks of 3.1

/// 3.1 rule 5: a UUID in lower case (CONTRACTS.md section 3).
fn check_run_id(run_id: &str) -> Result<(), EngineError> {
    if is_valid_id(run_id) {
        Ok(())
    } else {
        Err(EngineError::invalid("run_id must be a UUID in lower case"))
    }
}

/// The filters of 3.7 rule 3: at most `DATA_FILTERS_MAX`, an operator that
/// is not `UNSPECIFIED`, and a value of at most
/// `DATA_FILTER_VALUE_MAX_BYTES` with no NUL (`IS_NULL` and `NOT_NULL` do
/// not read it).
fn check_filters(filters: &[pb::DataFilter]) -> Result<(), EngineError> {
    if filters.len() > DATA_FILTERS_MAX {
        return Err(EngineError::invalid(format!("at most {DATA_FILTERS_MAX} filters")));
    }
    for filter in filters {
        let op = match pb::DataFilterOp::try_from(filter.op) {
            Ok(pb::DataFilterOp::Unspecified) | Err(_) => {
                return Err(EngineError::invalid("the op of a filter must be set"));
            }
            Ok(op) => op,
        };
        if matches!(op, pb::DataFilterOp::IsNull | pb::DataFilterOp::NotNull) {
            continue;
        }
        if filter.value.len() > DATA_FILTER_VALUE_MAX_BYTES {
            return Err(EngineError::invalid(format!(
                "the value of a filter must be at most {DATA_FILTER_VALUE_MAX_BYTES} bytes"
            )));
        }
        if filter.value.contains('\0') {
            return Err(EngineError::invalid("the value of a filter holds a NUL"));
        }
    }
    Ok(())
}

/// 3.8: 1 to `DATA_SQL_MAX_BYTES` bytes after trimming, no NUL.
fn check_sql(sql: &str) -> Result<(), EngineError> {
    let trimmed = sql.trim();
    if trimmed.is_empty() || trimmed.len() > DATA_SQL_MAX_BYTES {
        return Err(EngineError::invalid(format!(
            "sql must be 1 to {DATA_SQL_MAX_BYTES} bytes after trimming"
        )));
    }
    if sql.contains('\0') {
        return Err(EngineError::invalid("sql holds a NUL"));
    }
    Ok(())
}

// ------------------------------------------------------------ the commands

/// The workspace of a data command, `READY` (3.1 rule 3).
struct Ready {
    workspace_id: String,
    /// The worktree, or the main folder of a plain folder.
    folder: PathBuf,
    project: ProjectRow,
}

impl Ready {
    fn postgres<'a>(&'a self, connection: &'a Connection, url: &'a address::PgUrl) -> postgres::Target<'a> {
        postgres::Target {
            workspace_id: &self.workspace_id,
            connection_id: &connection.connection_id,
            address: &connection.address,
            url,
        }
    }

    fn sqlite<'a>(&'a self, connection: &'a Connection, path: &'a str) -> sqlite::Target<'a> {
        sqlite::Target {
            workspace_id: &self.workspace_id,
            connection_id: &connection.connection_id,
            folder: &self.folder,
            project: &self.project,
            path,
        }
    }
}

impl Engine {
    /// 3.1 rule 3: the workspace must be `READY`, else `FAILED_PRECONDITION`,
    /// as `search_files`. `NOT_FOUND` for no such workspace.
    fn data_ready(&self, workspace_id: &str) -> Result<Ready, EngineError> {
        let workspace = self.workspace(workspace_id)?;
        if workspace.state != pb::WorkspaceState::Ready as i32 {
            return Err(failed(ErrorCode::FailedPrecondition, "this workspace is not ready"));
        }
        let project = self.project(&workspace.project_id)?;
        Ok(Ready {
            folder: workspace_folder(self.paths(), &project, &workspace),
            workspace_id: workspace.workspace_id,
            project,
        })
    }

    /// Runs the finder off the runtime, keeps its answer for the workspace,
    /// and closes the sessions of the connections that left it (3.2).
    async fn find_and_keep(&self, ready: &Ready) -> Result<pb::DataConnectionList, EngineError> {
        let (folder, project) = (ready.folder.clone(), ready.project.clone());
        let found = tokio::task::spawn_blocking(move || finder::find(&folder, &project))
            .await
            .map_err(|error| EngineError::internal("the finder", error))?;
        let answer = found.answer();
        let gone = self.inner.data.keep(&ready.workspace_id, found.connections);
        self.inner.data.forget(&ready.workspace_id, gone).await;
        Ok(answer)
    }

    /// 3.1 rule 4, for this engine's finder.
    async fn data_connection(&self, ready: &Ready, connection_id: &str) -> Result<Connection, EngineError> {
        let find = || async { self.find_and_keep(ready).await.map(|_| ()) };
        self.inner.data.connection(&ready.workspace_id, connection_id, find).await
    }

    /// `list_data_connections` (3.2): the finder's answer, kept for the
    /// workspace. It opens no session. An answer above `DATA_RESULT_BYTES`
    /// is `INTERNAL` (3.1 rule 7).
    pub(crate) async fn list_data_connections(&self, list: pb::ListDataConnections) -> Result<pb::DataConnectionList, EngineError> {
        let ready = self.data_ready(&list.workspace_id)?;
        let answer = self.find_and_keep(&ready).await?;
        let bytes = answer.encoded_len();
        if bytes > DATA_RESULT_BYTES {
            return Err(EngineError::internal(
                "list_data_connections",
                format!("the answer is {bytes} bytes, above DATA_RESULT_BYTES"),
            ));
        }
        Ok(answer)
    }

    /// `read_data_schema` (3.5), by the driver of the connection.
    pub(crate) async fn read_data_schema(&self, read: pb::ReadDataSchema) -> Result<pb::DataSchema, EngineError> {
        let ready = self.data_ready(&read.workspace_id)?;
        let connection = self.data_connection(&ready, &read.connection_id).await?;
        let data = &self.inner.data;
        match &connection.kind {
            Kind::Postgres(url) => data.postgres.read_data_schema(&ready.postgres(&connection, url), &read).await,
            Kind::Sqlite(path) => data.sqlite.read_data_schema(&ready.sqlite(&connection, path), &read).await,
        }
    }

    /// `read_data_structure` (3.6), by the driver of the connection.
    pub(crate) async fn read_data_structure(&self, read: pb::ReadDataStructure) -> Result<pb::DataStructure, EngineError> {
        let ready = self.data_ready(&read.workspace_id)?;
        let connection = self.data_connection(&ready, &read.connection_id).await?;
        let data = &self.inner.data;
        match &connection.kind {
            Kind::Postgres(url) => data.postgres.read_data_structure(&ready.postgres(&connection, url), &read).await,
            Kind::Sqlite(path) => data.sqlite.read_data_structure(&ready.sqlite(&connection, path), &read).await,
        }
    }

    /// `read_data_rows` (3.7): the `run_id` and the filters are checked,
    /// the run is in the register until the driver answers.
    pub(crate) async fn read_data_rows(&self, read: pb::ReadDataRows) -> Result<pb::DataResult, EngineError> {
        let ready = self.data_ready(&read.workspace_id)?;
        check_run_id(&read.run_id)?;
        check_filters(&read.filters)?;
        let run = self.inner.data.runs.start(&read.run_id)?;
        let connection = self.data_connection(&ready, &read.connection_id).await?;
        let data = &self.inner.data;
        match &connection.kind {
            Kind::Postgres(url) => data.postgres.read_data_rows(&ready.postgres(&connection, url), &run, &read).await,
            Kind::Sqlite(path) => data.sqlite.read_data_rows(&ready.sqlite(&connection, path), &run, &read).await,
        }
    }

    /// `run_data_query` (3.8): the `run_id` and `sql` are checked, the run
    /// is in the register until the driver answers.
    pub(crate) async fn run_data_query(&self, query: pb::RunDataQuery) -> Result<pb::DataResult, EngineError> {
        let ready = self.data_ready(&query.workspace_id)?;
        check_run_id(&query.run_id)?;
        check_sql(&query.sql)?;
        let run = self.inner.data.runs.start(&query.run_id)?;
        let connection = self.data_connection(&ready, &query.connection_id).await?;
        let data = &self.inner.data;
        match &connection.kind {
            Kind::Postgres(url) => data.postgres.run_data_query(&ready.postgres(&connection, url), &run, &query).await,
            Kind::Sqlite(path) => data.sqlite.run_data_query(&ready.sqlite(&connection, path), &run, &query).await,
        }
    }

    /// `read_data_cell` (3.9): the `run_id` is checked, the run is in the
    /// register until the driver answers.
    pub(crate) async fn read_data_cell(&self, read: pb::ReadDataCell) -> Result<pb::DataResult, EngineError> {
        let ready = self.data_ready(&read.workspace_id)?;
        check_run_id(&read.run_id)?;
        let run = self.inner.data.runs.start(&read.run_id)?;
        let connection = self.data_connection(&ready, &read.connection_id).await?;
        let data = &self.inner.data;
        match &connection.kind {
            Kind::Postgres(url) => data.postgres.read_data_cell(&ready.postgres(&connection, url), &run, &read).await,
            Kind::Sqlite(path) => data.sqlite.read_data_cell(&ready.sqlite(&connection, path), &run, &read).await,
        }
    }

    /// `stop_data_run` (3.10): answers at once. No workspace, so no check of
    /// its state; an unknown or ended `run_id` is `done` too.
    pub(crate) fn stop_data_run(&self, stop: pb::StopDataRun) -> Result<(), EngineError> {
        check_run_id(&stop.run_id)?;
        self.inner.data.runs.stop(&stop.run_id);
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use std::sync::atomic::{AtomicUsize, Ordering};

    use pitwall_protocol::ids::new_id;

    use super::*;

    fn connection(id: &str, kind: Kind) -> Connection {
        Connection {
            connection_id: id.to_string(),
            name: id.to_string(),
            address: id.to_string(),
            tag: pb::DataTag::Local,
            sources: Vec::new(),
            kind,
        }
    }

    fn sqlite(id: &str) -> Connection {
        connection(id, Kind::Sqlite(format!("{id}.db")))
    }

    fn postgres(id: &str) -> Connection {
        let url = address::parse(&format!("postgres://app@{id}/db")).expect("reads");
        connection(id, Kind::Postgres(url))
    }

    /// A stopper that counts its calls.
    fn counter() -> (Arc<AtomicUsize>, Stop) {
        let calls = Arc::new(AtomicUsize::new(0));
        let counted = calls.clone();
        (
            calls,
            Box::new(move || {
                counted.fetch_add(1, Ordering::SeqCst);
            }),
        )
    }

    #[test]
    fn e1301_unit_a_run_is_stopped_through_the_register() {
        let runs = Runs::default();
        let id = new_id();
        let run = runs.start(&id).expect("starts");
        let (calls, stop) = counter();
        run.set_stop(stop);
        assert!(!run.stopped());
        assert_eq!(calls.load(Ordering::SeqCst), 0);
        runs.stop(&id);
        assert!(run.stopped());
        assert_eq!(calls.load(Ordering::SeqCst), 1);
        // A second stop calls nothing more.
        runs.stop(&id);
        assert_eq!(calls.load(Ordering::SeqCst), 1);
        // An unknown run: nothing, and no entry.
        runs.stop(&new_id());
        assert_eq!(lock(&runs.0).len(), 1);
    }

    #[test]
    fn e1301_unit_a_stop_before_the_stopper_calls_it_when_it_comes() {
        let runs = Runs::default();
        let id = new_id();
        let run = runs.start(&id).expect("starts");
        runs.stop(&id);
        assert!(run.stopped());
        let (calls, stop) = counter();
        run.set_stop(stop);
        assert_eq!(calls.load(Ordering::SeqCst), 1);
    }

    #[test]
    fn e1301_unit_a_run_leaves_the_register_at_its_answer_also_when_it_fails() {
        let runs = Runs::default();
        let id = new_id();
        let failing = || -> Result<(), EngineError> {
            let run = runs.start(&id)?;
            let (_, stop) = counter();
            run.set_stop(stop);
            // While it runs, the same ID is refused (3.1 rule 5).
            let again = runs.start(&id).err().map(|error| error.code);
            assert_eq!(again, Some(ErrorCode::InvalidArgument));
            Err(EngineError::new(ErrorCode::ToolFailed, "the driver failed"))
        };
        assert!(failing().is_err());
        assert!(lock(&runs.0).is_empty());
        // Its stopper is gone with it: a late stop calls nothing.
        runs.stop(&id);
        // The ID can run again.
        let again = runs.start(&id).expect("free again");
        drop(again);
        assert!(lock(&runs.0).is_empty());
    }

    #[test]
    fn e1301_unit_a_stopper_from_another_thread_stops_a_run_that_waits() {
        let runs = Runs::default();
        let id = new_id();
        let run = runs.start(&id).expect("starts");
        let (sender, receiver) = std::sync::mpsc::channel::<()>();
        run.set_stop(Box::new(move || {
            let _ = sender.send(());
        }));
        let stopper = runs.clone();
        let other = id.clone();
        std::thread::spawn(move || stopper.stop(&other)).join().expect("the thread");
        assert!(receiver.recv_timeout(std::time::Duration::from_secs(5)).is_ok());
    }

    #[tokio::test]
    async fn e1301_unit_an_unknown_connection_runs_the_finder_once_more() {
        let data = Data::default();
        assert_eq!(data.keep("w1", vec![postgres("a")]), Gone::default());
        let finds = AtomicUsize::new(0);
        let find = |connections: Vec<Connection>| {
            let (data, finds) = (&data, &finds);
            move || async move {
                finds.fetch_add(1, Ordering::SeqCst);
                data.keep("w1", connections);
                Ok(())
            }
        };
        // Known: no run of the finder.
        let known = data.connection("w1", "a", find(Vec::new())).await.expect("known");
        assert_eq!(known.connection_id, "a");
        assert_eq!(finds.load(Ordering::SeqCst), 0);
        // Unknown, found by the new run.
        let new = data
            .connection("w1", "b", find(vec![postgres("a"), sqlite("b")]))
            .await
            .expect("found again");
        assert_eq!(new.connection_id, "b");
        assert_eq!(finds.load(Ordering::SeqCst), 1);
        // Still unknown after the run: the text of rule 4.
        let error = data
            .connection("w1", "c", find(vec![postgres("a"), sqlite("b")]))
            .await
            .expect_err("gone");
        assert_eq!((error.code, error.message.as_str()), (ErrorCode::NotFound, GONE));
        assert_eq!(finds.load(Ordering::SeqCst), 2);
        // Another workspace has its own answer.
        let other = data.connection("w2", "a", find(Vec::new())).await.expect_err("not in w2");
        assert_eq!(other.code, ErrorCode::NotFound);
        // A failure of the finder is the error.
        let failed = data
            .connection("w1", "z", || async { Err(EngineError::internal("the finder", "it broke")) })
            .await
            .expect_err("failed");
        assert_eq!(failed.code, ErrorCode::Internal);
    }

    #[test]
    fn e1301_unit_keep_gives_the_connections_that_left_by_driver() {
        let data = Data::default();
        assert_eq!(
            data.keep("w", vec![postgres("a"), postgres("b"), sqlite("c"), sqlite("d")]),
            Gone::default()
        );
        let gone = data.keep("w", vec![postgres("b"), sqlite("d"), sqlite("e")]);
        assert_eq!(
            gone,
            Gone {
                postgres: vec!["a".into()],
                sqlite: vec!["c".into()],
            }
        );
        assert!(data.kept("w", "a").is_none());
        assert!(data.kept("w", "e").is_some());
        assert_eq!(data.keep("other", Vec::new()), Gone::default());
        assert!(data.kept("w", "b").is_some(), "another workspace changes nothing here");
    }

    #[test]
    fn e1301_unit_the_checks_of_a_request() {
        let filter = |op: pb::DataFilterOp, value: &str| pb::DataFilter {
            column: "name".into(),
            op: op as i32,
            value: value.into(),
        };
        let code = |result: Result<(), EngineError>| result.err().map(|error| error.code);
        let invalid = Some(ErrorCode::InvalidArgument);
        assert_eq!(code(check_run_id(&new_id())), None);
        assert_eq!(code(check_run_id(&new_id().to_uppercase())), invalid);
        assert_eq!(code(check_run_id("run-1")), invalid);
        assert_eq!(code(check_run_id("")), invalid);

        let full = vec![filter(pb::DataFilterOp::Equal, "x"); DATA_FILTERS_MAX];
        assert_eq!(code(check_filters(&full)), None);
        let mut over = full.clone();
        over.push(filter(pb::DataFilterOp::Equal, "x"));
        assert_eq!(code(check_filters(&over)), invalid);
        assert_eq!(code(check_filters(&[filter(pb::DataFilterOp::Unspecified, "x")])), invalid);
        let unknown = pb::DataFilter {
            op: 99,
            ..filter(pb::DataFilterOp::Equal, "x")
        };
        assert_eq!(code(check_filters(&[unknown])), invalid);
        let long = "v".repeat(DATA_FILTER_VALUE_MAX_BYTES);
        assert_eq!(code(check_filters(&[filter(pb::DataFilterOp::Contains, &long)])), None);
        let longer = format!("{long}v");
        assert_eq!(code(check_filters(&[filter(pb::DataFilterOp::Contains, &longer)])), invalid);
        assert_eq!(code(check_filters(&[filter(pb::DataFilterOp::StartsWith, "a\0b")])), invalid);
        // IS_NULL and NOT_NULL do not read their value.
        assert_eq!(code(check_filters(&[filter(pb::DataFilterOp::IsNull, &longer)])), None);
        assert_eq!(code(check_filters(&[filter(pb::DataFilterOp::NotNull, "a\0b")])), None);

        assert_eq!(code(check_sql("  select 1  ")), None);
        assert_eq!(code(check_sql(" \n\t ")), invalid);
        assert_eq!(code(check_sql("")), invalid);
        assert_eq!(code(check_sql("select '\0'")), invalid);
        let most = format!("  {}  ", "x".repeat(DATA_SQL_MAX_BYTES));
        assert_eq!(code(check_sql(&most)), None);
        assert_eq!(code(check_sql(&"x".repeat(DATA_SQL_MAX_BYTES + 1))), invalid);
        // No text of the request is in an error.
        let error = check_filters(&[filter(pb::DataFilterOp::Equal, "secret\0value")]).expect_err("refused");
        assert!(!error.message.contains("secret"), "{}", error.message);
    }
}
