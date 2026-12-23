//! Card E18. The tables `terminal` and `command_result`, and the move from
//! the state file of part 1 (CONTRACTS-2.md section 2, CONTRACTS.md 8.1).

use rusqlite::params;

use crate::{Result, Store, StoreError};

/// Only a newly inserted Check receipt permits a launch.
pub enum CheckClaim {
    Stored(Vec<u8>),
    Reserved(CheckReservation),
}

/// Consumed once. A lost claim leaves the unconfirmed result in place.
pub struct CheckReservation {
    id: String,
    at_ms: i64,
    pending: Vec<u8>,
}

/// One row of `terminal`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TerminalRow {
    pub terminal_id: String,
    /// Empty: a terminal of no workspace.
    pub workspace_id: String,
    /// A name that the engine gave, for example "Setup". Empty: none.
    pub name: String,
    /// Where the shell starts. With `folder_private` it is kept for a new
    /// shell after an engine start and never sent to a client.
    pub folder: String,
    /// True for a terminal that was opened with a folder token.
    pub folder_private: bool,
    /// The GitHub login whose terminal this is. Empty: none.
    pub git_login_id: String,
    pub cols: u16,
    pub rows: u16,
    pub created_ms: u64,
    pub restarts: u32,
    /// False: the process ended (`exited` in the table).
    pub running: bool,
    /// The process of the terminal: its ID and its start time. 0: not known.
    pub pid: u32,
    pub pid_start: u64,
}

/// The row as SQLite hands it over: every integer is `i64`, `folder_private`
/// is 0 or 1 and `state` is the text.
struct RawTerminal {
    terminal_id: String,
    workspace_id: String,
    name: String,
    folder: String,
    folder_private: i64,
    git_login_id: String,
    cols: i64,
    rows: i64,
    created_ms: i64,
    restarts: i64,
    state: String,
    pid: i64,
    pid_start: i64,
}

impl RawTerminal {
    fn into_row(self) -> Result<TerminalRow> {
        let folder_private = match self.folder_private {
            0 => false,
            1 => true,
            other => {
                return Err(StoreError::Corrupt(format!(
                    "terminal {}: folder_private {other}",
                    self.terminal_id
                )));
            }
        };
        let running = match self.state.as_str() {
            "running" => true,
            "exited" => false,
            other => return Err(StoreError::Corrupt(format!("terminal {}: state {other}", self.terminal_id))),
        };
        Ok(TerminalRow {
            terminal_id: self.terminal_id,
            workspace_id: self.workspace_id,
            name: self.name,
            folder: self.folder,
            folder_private,
            git_login_id: self.git_login_id,
            cols: to_u16(self.cols, "cols")?,
            rows: to_u16(self.rows, "rows")?,
            created_ms: to_u64(self.created_ms, "created_ms")?,
            restarts: to_u32(self.restarts, "restarts")?,
            running,
            pid: to_u32(self.pid, "pid")?,
            pid_start: to_u64(self.pid_start, "pid_start")?,
        })
    }
}

/// A value that comes out of the database as a negative or a too large number
/// is a schema break, not a silent wrap.
fn to_u64(value: i64, what: &str) -> Result<u64> {
    u64::try_from(value).map_err(|_| StoreError::Corrupt(format!("{what}: {value}")))
}

fn to_u32(value: i64, what: &str) -> Result<u32> {
    u32::try_from(value).map_err(|_| StoreError::Corrupt(format!("{what}: {value}")))
}

fn to_u16(value: i64, what: &str) -> Result<u16> {
    u16::try_from(value).map_err(|_| StoreError::Corrupt(format!("{what}: {value}")))
}

/// A value of this crate that goes into an `INTEGER` column. A number that
/// does not fit is not a value the schema can hold.
fn into_i64(value: u64, what: &str) -> Result<i64> {
    i64::try_from(value).map_err(|_| StoreError::Corrupt(format!("{what}: {value}")))
}

/// SQLite tells the clash by its code; the text names the thing. A value that
/// another row holds is `Exists`, a missing parent row is `NotFound`.
fn sqlite_error(error: rusqlite::Error, what: &str) -> StoreError {
    if let rusqlite::Error::SqliteFailure(failure, _) = &error {
        match failure.extended_code {
            rusqlite::ffi::SQLITE_CONSTRAINT_UNIQUE
            | rusqlite::ffi::SQLITE_CONSTRAINT_PRIMARYKEY
            | rusqlite::ffi::SQLITE_CONSTRAINT_ROWID => return StoreError::Exists(what.to_string()),
            rusqlite::ffi::SQLITE_CONSTRAINT_FOREIGNKEY => return StoreError::NotFound(what.to_string()),
            _ => {}
        }
    }
    StoreError::Sql(error)
}

const SELECT_TERMINALS: &str = "SELECT terminal_id, workspace_id, name, folder, folder_private, \
     git_login_id, cols, rows, created_ms, restarts, state, pid, pid_start \
     FROM terminal ORDER BY created_ms, terminal_id";

const INSERT_TERMINAL: &str = "INSERT INTO terminal \
     (terminal_id, workspace_id, name, folder, folder_private, git_login_id, cols, rows, \
      created_ms, restarts, state, pid, pid_start) \
     VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13)";

const UPSERT_TERMINAL: &str = "INSERT INTO terminal \
     (terminal_id, workspace_id, name, folder, folder_private, git_login_id, cols, rows, \
      created_ms, restarts, state, pid, pid_start) \
     VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13) \
     ON CONFLICT(terminal_id) DO UPDATE SET \
      workspace_id = excluded.workspace_id, name = excluded.name, folder = excluded.folder, \
      folder_private = excluded.folder_private, git_login_id = excluded.git_login_id, \
      cols = excluded.cols, rows = excluded.rows, created_ms = excluded.created_ms, \
      restarts = excluded.restarts, state = excluded.state, pid = excluded.pid, \
      pid_start = excluded.pid_start";

impl Store {
    /// Every terminal, in the order of `created_ms`, then of the ID.
    pub fn terminals(&self) -> Result<Vec<TerminalRow>> {
        // Cached, as the writes below: each write of the registry runs them.
        let mut statement = self.conn().prepare_cached(SELECT_TERMINALS)?;
        let rows = statement.query_map([], |row| {
            Ok(RawTerminal {
                terminal_id: row.get(0)?,
                workspace_id: row.get(1)?,
                name: row.get(2)?,
                folder: row.get(3)?,
                folder_private: row.get(4)?,
                git_login_id: row.get(5)?,
                cols: row.get(6)?,
                rows: row.get(7)?,
                created_ms: row.get(8)?,
                restarts: row.get(9)?,
                state: row.get(10)?,
                pid: row.get(11)?,
                pid_start: row.get(12)?,
            })
        })?;
        let mut terminals = Vec::new();
        for raw in rows {
            terminals.push(raw?.into_row()?);
        }
        Ok(terminals)
    }

    /// Writes the row, new or not: every column of a terminal that exists is
    /// replaced.
    pub fn put_terminal(&self, terminal: &TerminalRow) -> Result<()> {
        let created_ms = into_i64(terminal.created_ms, "created_ms")?;
        let pid_start = into_i64(terminal.pid_start, "pid_start")?;
        let state = if terminal.running { "running" } else { "exited" };
        let what = format!("terminal {}", terminal.terminal_id);
        self.conn()
            .prepare_cached(UPSERT_TERMINAL)?
            .execute(params![
                terminal.terminal_id,
                terminal.workspace_id,
                terminal.name,
                terminal.folder,
                i64::from(terminal.folder_private),
                terminal.git_login_id,
                i64::from(terminal.cols),
                i64::from(terminal.rows),
                created_ms,
                i64::from(terminal.restarts),
                state,
                i64::from(terminal.pid),
                pid_start,
            ])
            .map_err(|error| sqlite_error(error, &what))?;
        Ok(())
    }

    /// Removes the row. A terminal that is not there is no error.
    pub fn remove_terminal(&self, terminal_id: &str) -> Result<()> {
        self.conn()
            .prepare_cached("DELETE FROM terminal WHERE terminal_id = ?1")?
            .execute([terminal_id])?;
        Ok(())
    }

    /// Makes the table hold exactly `terminals`, and stores each of
    /// `results` (`command_id`, `at_ms`, the bytes) as `store_result` does,
    /// in one transaction. A row that is the same already is not written.
    pub fn sync_terminals(&self, terminals: &[TerminalRow], results: &[(String, u64, Vec<u8>)]) -> Result<()> {
        let transaction = self.conn().unchecked_transaction()?;
        let old = self.terminals()?;
        for terminal in terminals.iter().filter(|terminal| !old.contains(terminal)) {
            self.put_terminal(terminal)?;
        }
        for gone in old
            .iter()
            .filter(|row| !terminals.iter().any(|terminal| terminal.terminal_id == row.terminal_id))
        {
            self.remove_terminal(&gone.terminal_id)?;
        }
        for (command_id, at_ms, result) in results {
            self.store_result(command_id, *at_ms, result)?;
        }
        transaction.commit()?;
        Ok(())
    }

    /// The stored result of a command: the bytes of its `CommandResult`.
    /// `None` when there is none, or when it is older than `ttl_ms` at `now_ms`.
    pub fn stored_result(&self, command_id: &str, now_ms: u64, ttl_ms: u64) -> Result<Option<Vec<u8>>> {
        let found = self
            .conn()
            .prepare_cached("SELECT at_ms, result FROM command_result WHERE command_id = ?1")?
            .query_row([command_id], |row| Ok((row.get::<_, i64>(0)?, row.get::<_, Vec<u8>>(1)?)));
        match found {
            Ok((at_ms, result)) => {
                let at_ms = to_u64(at_ms, "at_ms")?;
                // A clock that went back must not hide a fresh result.
                if now_ms.saturating_sub(at_ms) <= ttl_ms {
                    Ok(Some(result))
                } else {
                    Ok(None)
                }
            }
            Err(rusqlite::Error::QueryReturnedNoRows) => Ok(None),
            Err(error) => Err(error.into()),
        }
    }

    /// Stores a result. A second call with the same ID keeps the first result.
    pub fn store_result(&self, command_id: &str, at_ms: u64, result: &[u8]) -> Result<()> {
        let at_ms = into_i64(at_ms, "at_ms")?;
        self.conn()
            .prepare_cached("INSERT OR IGNORE INTO command_result (command_id, at_ms, result) VALUES (?1, ?2, ?3)")?
            .execute(params![command_id, at_ms, result])?;
        Ok(())
    }

    /// A crash after the shell starts cannot turn a repeated ID into a fresh Check.
    pub fn reserve_check_result(&self, id: String, now_ms: u64, ttl_ms: u64, pending: Vec<u8>) -> Result<CheckClaim> {
        let at_ms = into_i64(now_ms, "at_ms")?;
        let cutoff = into_i64(now_ms.saturating_sub(ttl_ms), "cutoff")?;
        let inserted = self.conn().execute(
            "INSERT INTO command_result (command_id, at_ms, result) VALUES (?1, ?2, ?3)
             ON CONFLICT(command_id) DO UPDATE SET at_ms = excluded.at_ms, result = excluded.result
             WHERE command_result.at_ms >= 0 AND command_result.at_ms < ?4",
            params![id, at_ms, pending, cutoff],
        )?;
        if inserted == 1 {
            return Ok(CheckClaim::Reserved(CheckReservation { id, at_ms, pending }));
        }
        self.stored_result(&id, now_ms, ttl_ms)?
            .map(CheckClaim::Stored)
            .ok_or_else(|| StoreError::Corrupt("the Check receipt is missing".into()))
    }

    /// An expired or changed reservation cannot overwrite another command's result.
    pub fn finish_check_result(&self, reservation: CheckReservation, now_ms: u64, result: &[u8]) -> Result<()> {
        let at_ms = into_i64(now_ms, "at_ms")?;
        let changed = self.conn().execute(
            "UPDATE command_result SET at_ms = ?4, result = ?5 WHERE command_id = ?1 AND at_ms = ?2 AND result = ?3",
            params![reservation.id, reservation.at_ms, reservation.pending, at_ms, result],
        )?;
        if changed != 1 {
            return Err(StoreError::Refused("the Check receipt changed".into()));
        }
        Ok(())
    }

    /// Removes every result that is older than `ttl_ms` at `now_ms`, and
    /// returns how many.
    pub fn prune_results(&self, now_ms: u64, ttl_ms: u64) -> Result<usize> {
        let cutoff = into_i64(now_ms.saturating_sub(ttl_ms), "cutoff")?;
        let removed = self.conn().execute("DELETE FROM command_result WHERE at_ms < ?1", [cutoff])?;
        Ok(removed)
    }

    /// The move from the state file of part 1. The caller read the file.
    /// When the table `engine` has no `host_id`: writes `host_id`, `starts`,
    /// every terminal and every stored result (`command_id`, `at_ms`, the
    /// bytes), in one transaction, and returns true. When the store has a
    /// `host_id` already: changes nothing and returns false.
    pub fn import_state(&self, host_id: &str, starts: u64, terminals: &[TerminalRow], results: &[(String, u64, Vec<u8>)]) -> Result<bool> {
        let has_host_id: bool = self
            .conn()
            .query_row("SELECT EXISTS(SELECT 1 FROM engine WHERE key = 'host_id')", [], |row| row.get(0))?;
        if has_host_id {
            return Ok(false);
        }

        // One transaction: a clash halfway through leaves the store as it was,
        // the host ID included.
        let transaction = self.conn().unchecked_transaction()?;
        transaction.execute(
            "INSERT INTO engine (key, value) VALUES (?1, ?2) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
            params!["host_id", host_id],
        )?;
        transaction.execute(
            "INSERT INTO engine (key, value) VALUES (?1, ?2) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
            params!["starts", starts.to_string()],
        )?;
        for terminal in terminals {
            let created_ms = into_i64(terminal.created_ms, "created_ms")?;
            let pid_start = into_i64(terminal.pid_start, "pid_start")?;
            let state = if terminal.running { "running" } else { "exited" };
            let what = format!("terminal {}", terminal.terminal_id);
            transaction
                .execute(
                    INSERT_TERMINAL,
                    params![
                        terminal.terminal_id,
                        terminal.workspace_id,
                        terminal.name,
                        terminal.folder,
                        i64::from(terminal.folder_private),
                        terminal.git_login_id,
                        i64::from(terminal.cols),
                        i64::from(terminal.rows),
                        created_ms,
                        i64::from(terminal.restarts),
                        state,
                        i64::from(terminal.pid),
                        pid_start,
                    ],
                )
                .map_err(|error| sqlite_error(error, &what))?;
        }
        for (command_id, at_ms, result) in results {
            let at_ms = into_i64(*at_ms, "at_ms")?;
            transaction.execute(
                "INSERT INTO command_result (command_id, at_ms, result) VALUES (?1, ?2, ?3)",
                params![command_id, at_ms, result],
            )?;
        }
        transaction.commit()?;
        Ok(true)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use bastion_protocol::ids::new_id;

    fn store() -> Store {
        Store::open_in_memory(1_000).expect("open")
    }

    #[test]
    fn e4528_check_reservations_survive_disconnection_and_respect_retention() -> Result<()> {
        let store = Store::open_in_memory(1_000)?;
        let id = new_id();
        let claim = |at| store.reserve_check_result(id.clone(), at, 500, vec![1]);
        let CheckClaim::Reserved(first) = claim(1_000)? else {
            panic!("missing first claim")
        };
        store.store_result(&id, 1_100, &[2])?;
        for now in [900, 1_500] {
            assert!(matches!(claim(now)?, CheckClaim::Stored(bytes) if bytes == [1]));
        }
        let CheckClaim::Reserved(second) = claim(1_501)? else {
            panic!("expired claim was not replaced")
        };
        assert!(store.finish_check_result(first, 1_501, &[2]).is_err());
        store.finish_check_result(second, 1_504, &[3])?;
        assert!(matches!(claim(2_004)?, CheckClaim::Stored(bytes) if bytes == [3]));
        Ok(())
    }

    #[test]
    fn e4528_a_failed_write_keeps_the_reservation_and_corruption_refuses_a_claim() -> Result<()> {
        let store = Store::open_in_memory(1_000)?;
        let id = new_id();
        let claim = || store.reserve_check_result(id.clone(), 1_000, 500, vec![1]);
        let CheckClaim::Reserved(first) = claim()? else {
            panic!("missing claim")
        };
        store.conn().execute_batch("PRAGMA query_only = ON")?;
        assert!(store.finish_check_result(first, 1_001, &[2]).is_err());
        store.conn().execute_batch("PRAGMA query_only = OFF")?;
        assert!(matches!(claim()?, CheckClaim::Stored(bytes) if bytes == [1]));
        store
            .conn()
            .execute("UPDATE command_result SET at_ms = -1 WHERE command_id = ?1", [&id])?;
        assert!(claim().is_err());
        Ok(())
    }

    fn terminal(terminal_id: &str, created_ms: u64) -> TerminalRow {
        TerminalRow {
            terminal_id: terminal_id.to_string(),
            workspace_id: String::new(),
            name: String::new(),
            folder: "~/code".into(),
            folder_private: false,
            git_login_id: String::new(),
            cols: 120,
            rows: 40,
            created_ms,
            restarts: 0,
            running: true,
            pid: 0,
            pid_start: 0,
        }
    }

    #[test]
    fn e18_import_state_refuses_a_duplicate_terminal_id_and_writes_nothing() {
        let store = store();
        let id = new_id();
        let terminals = [terminal(&id, 2_000), terminal(&id, 3_000)];
        let results = [(new_id(), 4_000u64, vec![7u8, 8])];

        assert!(matches!(
            store.import_state("host-1", 12, &terminals, &results),
            Err(StoreError::Exists(_))
        ));

        // Nothing at all: no host ID, no start count, no terminal, no result.
        let engine: i64 = store
            .conn()
            .query_row("SELECT count(*) FROM engine", [], |row| row.get(0))
            .expect("engine count");
        assert_eq!(engine, 0);
        assert_eq!(store.terminals().expect("list").len(), 0);
        assert_eq!(store.stored_result(&results[0].0, 4_000, 10).expect("read"), None);
    }

    #[test]
    fn e18_a_result_exactly_at_the_limit_survives_to_one_millisecond_older() {
        let store = store();
        let id = new_id();
        store.store_result(&id, 1_000, &[1, 2, 3]).expect("store");

        // A result exactly `ttl_ms` old is still there.
        assert_eq!(store.stored_result(&id, 1_500, 500).expect("at the limit"), Some(vec![1, 2, 3]));
        // One millisecond older is not.
        assert_eq!(store.stored_result(&id, 1_501, 500).expect("past the limit"), None);
        // A clock that went back keeps it.
        assert_eq!(store.stored_result(&id, 900, 500).expect("back"), Some(vec![1, 2, 3]));

        // The same line for the prune: exactly the limit keeps it.
        assert_eq!(store.prune_results(1_500, 500).expect("prune at the limit"), 0);
        assert_eq!(store.prune_results(1_501, 500).expect("prune past the limit"), 1);
    }

    #[test]
    fn e18_sync_terminals_writes_only_what_changed() {
        let store = store();
        let (kept, changed, gone) = (terminal(&new_id(), 1_000), terminal(&new_id(), 2_000), terminal(&new_id(), 3_000));
        for row in [&kept, &changed, &gone] {
            store.put_terminal(row).expect("put");
        }
        let mut now = changed.clone();
        now.cols = 90;
        let added = terminal(&new_id(), 4_000);
        let result = (new_id(), 5_000u64, vec![1u8, 2]);

        let before = store.conn().total_changes();
        store
            .sync_terminals(&[kept.clone(), now.clone(), added.clone()], std::slice::from_ref(&result))
            .expect("sync");
        // One update, one insert, one delete and one result: the same row is not written.
        assert_eq!(store.conn().total_changes() - before, 4);
        assert_eq!(store.terminals().expect("list"), [kept.clone(), now.clone(), added.clone()]);
        assert_eq!(store.stored_result(&result.0, 5_000, 10).expect("read"), Some(vec![1, 2]));

        // The same again changes nothing, and a stored result keeps its first bytes.
        let before = store.conn().total_changes();
        store
            .sync_terminals(&[kept, now, added], &[(result.0.clone(), 6_000, vec![9])])
            .expect("again");
        assert_eq!(store.conn().total_changes() - before, 0);
        assert_eq!(store.stored_result(&result.0, 5_000, 10).expect("read"), Some(vec![1, 2]));
    }

    #[test]
    fn e18_put_terminal_with_a_large_size() {
        let store = store();
        let id = new_id();
        let mut row = terminal(&id, 2_000);
        row.cols = 1_000;
        row.rows = 2;
        store.put_terminal(&row).expect("put");
        let read = store.terminals().expect("list");
        assert_eq!(read.len(), 1);
        assert_eq!((read[0].cols, read[0].rows), (1_000, 2));
    }
}
