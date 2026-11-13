//! Card E17. The tables `workspace` and `intent`, and the port blocks
//! (CONTRACTS-2.md sections 2, 6.1 step 6, and 6.6).
//!
//! A workspace travels as `pb::Workspace`: every field of the message is a
//! column. `state` and `step` are stored as the numbers of the schema, and
//! `error` as its code and its message (code 0: no error, and `error` is
//! `None` when it is read).

use std::collections::BTreeSet;

use pitwall_core::limits::{PORT_BLOCK, PORT_FIRST, PORT_LAST};
use pitwall_protocol::{ids::new_id, pb};
use rusqlite::{OptionalExtension, TransactionBehavior, params};

use crate::{Result, Store, StoreError};

/// One row of `intent`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct IntentRow {
    pub intent_id: String,
    pub kind: String,
    pub subject_id: String,
    pub step: u32,
    pub created_ms: u64,
    /// `None` while the work runs.
    pub done_ms: Option<u64>,
}

/// The columns of `workspace` that hold a `pb::Workspace`, in the order of
/// `workspace_of`.
const WORKSPACE_COLUMNS: &str = "workspace_id, project_id, name, branch, start_ref, state, step, \
     error_code, error_message, port_base, setup_terminal_id, created_ms, archived_ms";

fn u64_of(value: i64, column: &str) -> Result<u64> {
    u64::try_from(value).map_err(|_| StoreError::Corrupt(format!("{column} does not fit a u64: {value}")))
}

fn u32_of(value: i64, column: &str) -> Result<u32> {
    u32::try_from(value).map_err(|_| StoreError::Corrupt(format!("{column} does not fit a u32: {value}")))
}

fn i32_of(value: i64, column: &str) -> Result<i32> {
    i32::try_from(value).map_err(|_| StoreError::Corrupt(format!("{column} does not fit an i32: {value}")))
}

fn i64_of(value: u64, what: &str) -> Result<i64> {
    i64::try_from(value).map_err(|_| StoreError::Corrupt(format!("{what} does not fit an integer: {value}")))
}

/// Reads one row of `workspace`. A `state` or `step` number that this build
/// does not know is kept as it is.
fn workspace_of(row: &rusqlite::Row<'_>) -> Result<pb::Workspace> {
    let state: i64 = row.get("state")?;
    let step: i64 = row.get("step")?;
    let error_code: i64 = row.get("error_code")?;
    let port_base: i64 = row.get("port_base")?;
    let created_ms: i64 = row.get("created_ms")?;
    // NULL: the workspace is not archived.
    let archived_ms: Option<i64> = row.get("archived_ms")?;
    let code = i32_of(error_code, "error_code")?;
    let message: String = row.get("error_message")?;
    // Code 0 is no error, whatever the message holds.
    let error = if code == 0 { None } else { Some(pb::Error { code, message }) };
    Ok(pb::Workspace {
        workspace_id: row.get("workspace_id")?,
        project_id: row.get("project_id")?,
        name: row.get("name")?,
        branch: row.get("branch")?,
        start_ref: row.get("start_ref")?,
        state: i32_of(state, "state")?,
        step: i32_of(step, "step")?,
        error,
        port_base: u32_of(port_base, "port_base")?,
        setup_terminal_id: row.get("setup_terminal_id")?,
        created_ms: u64_of(created_ms, "created_ms")?,
        archived_ms: u64_of(archived_ms.unwrap_or(0), "archived_ms")?,
    })
}

/// `archived_ms` of a workspace for its column: 0 is NULL.
fn archived_column(workspace: &pb::Workspace) -> Result<Option<i64>> {
    match workspace.archived_ms {
        0 => Ok(None),
        ms => Ok(Some(i64_of(ms, "archived_ms")?)),
    }
}

fn intent_of(row: &rusqlite::Row<'_>) -> Result<IntentRow> {
    let step: i64 = row.get("step")?;
    let created_ms: i64 = row.get("created_ms")?;
    let done_ms: Option<i64> = row.get("done_ms")?;
    let done_ms = match done_ms {
        Some(value) => Some(u64_of(value, "done_ms")?),
        None => None,
    };
    Ok(IntentRow {
        intent_id: row.get("intent_id")?,
        kind: row.get("kind")?,
        subject_id: row.get("subject_id")?,
        step: u32_of(step, "step")?,
        created_ms: u64_of(created_ms, "created_ms")?,
        done_ms,
    })
}

/// The columns of `error` as the two values of the schema. `None` is code 0
/// and an empty message.
fn error_columns(workspace: &pb::Workspace) -> (i32, &str) {
    match &workspace.error {
        Some(error) => (error.code, error.message.as_str()),
        None => (0, ""),
    }
}

impl Store {
    /// Every workspace, in the order of `created_ms`, then of the ID.
    pub fn workspaces(&self) -> Result<Vec<pb::Workspace>> {
        let sql = format!("SELECT {WORKSPACE_COLUMNS} FROM workspace ORDER BY created_ms, workspace_id");
        let mut stmt = self.conn().prepare(&sql)?;
        let mut rows = stmt.query([])?;
        let mut out = Vec::new();
        while let Some(row) = rows.next()? {
            out.push(workspace_of(row)?);
        }
        Ok(out)
    }

    pub fn workspace(&self, workspace_id: &str) -> Result<Option<pb::Workspace>> {
        let sql = format!("SELECT {WORKSPACE_COLUMNS} FROM workspace WHERE workspace_id = ?1");
        let mut stmt = self.conn().prepare(&sql)?;
        let mut rows = stmt.query(params![workspace_id])?;
        match rows.next()? {
            Some(row) => Ok(Some(workspace_of(row)?)),
            None => Ok(None),
        }
    }

    /// The workspaces of one project, in the same order.
    pub fn workspaces_of(&self, project_id: &str) -> Result<Vec<pb::Workspace>> {
        let sql = format!("SELECT {WORKSPACE_COLUMNS} FROM workspace WHERE project_id = ?1 ORDER BY created_ms, workspace_id");
        let mut stmt = self.conn().prepare(&sql)?;
        let mut rows = stmt.query(params![project_id])?;
        let mut out = Vec::new();
        while let Some(row) = rows.next()? {
            out.push(workspace_of(row)?);
        }
        Ok(out)
    }

    /// How many workspaces have this state.
    pub fn count_workspaces_in(&self, state: pb::WorkspaceState) -> Result<u32> {
        let count: i64 = self
            .conn()
            .query_row("SELECT count(*) FROM workspace WHERE state = ?1", params![state as i32], |row| {
                row.get(0)
            })?;
        u32::try_from(count).map_err(|_| StoreError::Corrupt(format!("a count of workspaces does not fit: {count}")))
    }

    /// `Exists` for an ID that is taken, `NotFound` for no such project.
    pub fn insert_workspace(&self, workspace: &pb::Workspace) -> Result<()> {
        let (error_code, error_message) = error_columns(workspace);
        let written = self.conn().execute(
            "INSERT INTO workspace (workspace_id, project_id, name, branch, start_ref, state, step, \
             error_code, error_message, port_base, setup_terminal_id, created_ms, archived_ms) \
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13)",
            params![
                workspace.workspace_id,
                workspace.project_id,
                workspace.name,
                workspace.branch,
                workspace.start_ref,
                workspace.state,
                workspace.step,
                error_code,
                error_message,
                i64::from(workspace.port_base),
                workspace.setup_terminal_id,
                i64_of(workspace.created_ms, "created_ms")?,
                archived_column(workspace)?,
            ],
        );
        match written {
            Ok(_) => Ok(()),
            Err(rusqlite::Error::SqliteFailure(code, _))
                if code.extended_code == rusqlite::ffi::SQLITE_CONSTRAINT_UNIQUE
                    || code.extended_code == rusqlite::ffi::SQLITE_CONSTRAINT_PRIMARYKEY =>
            {
                Err(StoreError::Exists(workspace.workspace_id.clone()))
            }
            Err(rusqlite::Error::SqliteFailure(code, _)) if code.extended_code == rusqlite::ffi::SQLITE_CONSTRAINT_FOREIGNKEY => {
                Err(StoreError::NotFound(workspace.project_id.clone()))
            }
            Err(error) => Err(StoreError::Sql(error)),
        }
    }

    /// Replaces every column except the ID, the project and `created_ms`.
    /// `NotFound` for no such workspace.
    pub fn update_workspace(&self, workspace: &pb::Workspace) -> Result<()> {
        let (error_code, error_message) = error_columns(workspace);
        let changed = self.conn().execute(
            "UPDATE workspace SET name = ?1, branch = ?2, start_ref = ?3, state = ?4, step = ?5, \
             error_code = ?6, error_message = ?7, port_base = ?8, setup_terminal_id = ?9, archived_ms = ?11 \
             WHERE workspace_id = ?10",
            params![
                workspace.name,
                workspace.branch,
                workspace.start_ref,
                workspace.state,
                workspace.step,
                error_code,
                error_message,
                i64::from(workspace.port_base),
                workspace.setup_terminal_id,
                workspace.workspace_id,
                archived_column(workspace)?,
            ],
        )?;
        if changed == 0 {
            return Err(StoreError::NotFound(workspace.workspace_id.clone()));
        }
        Ok(())
    }

    /// Removes the row. `NotFound` for no such workspace.
    pub fn remove_workspace(&self, workspace_id: &str) -> Result<()> {
        let changed = self
            .conn()
            .execute("DELETE FROM workspace WHERE workspace_id = ?1", params![workspace_id])?;
        if changed == 0 {
            return Err(StoreError::NotFound(workspace_id.to_string()));
        }
        Ok(())
    }

    /// Gives the workspace the first free port block and returns its first
    /// port, in one transaction. The blocks start at `PORT_FIRST` and each
    /// has `PORT_BLOCK` ports. A block is free when no workspace has its
    /// first port as `port_base`, except workspaces in the states ARCHIVED
    /// and MOVED. A workspace that has a block already keeps it and gets its
    /// number again. `Full` when the next block would pass `PORT_LAST`.
    /// `NotFound` for no such workspace.
    pub fn take_port_block(&self, workspace_id: &str) -> Result<u32> {
        self.take_port_block_from(workspace_id, PORT_FIRST)
    }

    /// As `take_port_block`, with the blocks starting at `start` and not at
    /// `PORT_FIRST`: two engines of one host (the stable one and the test
    /// one) each have a store, and with the same start they would hand out
    /// the same port numbers. A block is free when it shares no port with a
    /// block that is taken, also one that an earlier start gave.
    /// `Invalid` when not even one block fits from `start` to `PORT_LAST`.
    pub fn take_port_block_from(&self, workspace_id: &str, start: u32) -> Result<u32> {
        if start == 0 || start.saturating_add(PORT_BLOCK - 1) > PORT_LAST {
            return Err(StoreError::Invalid(format!(
                "the port blocks cannot start at {start}: no block fits from there to {PORT_LAST}"
            )));
        }
        // BEGIN IMMEDIATE: the read of the taken blocks and the write of the
        // new one are one transaction, so two engines cannot take one block.
        let tx = rusqlite::Transaction::new_unchecked(self.conn(), TransactionBehavior::Immediate)?;

        let existing: Option<i64> = tx
            .query_row(
                "SELECT port_base FROM workspace WHERE workspace_id = ?1",
                params![workspace_id],
                |row| row.get(0),
            )
            .optional()?;
        let Some(existing) = existing else {
            return Err(StoreError::NotFound(workspace_id.to_string()));
        };
        if existing != 0 {
            let base = u32_of(existing, "port_base")?;
            tx.commit()?;
            return Ok(base);
        }

        let mut taken: BTreeSet<u32> = BTreeSet::new();
        {
            let mut stmt = tx.prepare("SELECT port_base FROM workspace WHERE port_base != 0 AND state NOT IN (?1, ?2)")?;
            let mut rows = stmt.query(params![pb::WorkspaceState::Archived as i32, pb::WorkspaceState::Moved as i32])?;
            while let Some(row) = rows.next()? {
                let base: i64 = row.get(0)?;
                taken.insert(u32_of(base, "port_base")?);
            }
        }

        let mut base = start;
        loop {
            // The last block that fits ends at `PORT_LAST`.
            if base + PORT_BLOCK - 1 > PORT_LAST {
                return Err(StoreError::Full(format!("no port block is left under {PORT_LAST}")));
            }
            // No taken block starts less than a block away, on either side.
            if taken.range(base.saturating_sub(PORT_BLOCK - 1)..base + PORT_BLOCK).next().is_none() {
                break;
            }
            base += PORT_BLOCK;
        }

        let changed = tx.execute(
            "UPDATE workspace SET port_base = ?1 WHERE workspace_id = ?2",
            params![i64::from(base), workspace_id],
        )?;
        if changed == 0 {
            return Err(StoreError::NotFound(workspace_id.to_string()));
        }
        tx.commit()?;
        Ok(base)
    }

    /// Writes a new intent with a new ID (`pitwall_protocol::ids::new_id`)
    /// and the step 0, and returns the ID.
    pub fn open_intent(&self, kind: &str, subject_id: &str, now_ms: u64) -> Result<String> {
        let intent_id = new_id();
        self.conn().execute(
            "INSERT INTO intent (intent_id, kind, subject_id, step, created_ms, done_ms) \
             VALUES (?1, ?2, ?3, 0, ?4, NULL)",
            params![intent_id, kind, subject_id, i64_of(now_ms, "created_ms")?],
        )?;
        Ok(intent_id)
    }

    /// `NotFound` for no such intent.
    pub fn set_intent_step(&self, intent_id: &str, step: u32) -> Result<()> {
        let changed = self.conn().execute(
            "UPDATE intent SET step = ?1 WHERE intent_id = ?2",
            params![i64::from(step), intent_id],
        )?;
        if changed == 0 {
            return Err(StoreError::NotFound(intent_id.to_string()));
        }
        Ok(())
    }

    /// Sets `done_ms`. An intent that is closed already keeps its first time.
    /// `NotFound` for no such intent.
    pub fn close_intent(&self, intent_id: &str, now_ms: u64) -> Result<()> {
        // `COALESCE` keeps a time that is there already, and the row count
        // still names an intent that exists but is closed.
        let changed = self.conn().execute(
            "UPDATE intent SET done_ms = COALESCE(done_ms, ?1) WHERE intent_id = ?2",
            params![i64_of(now_ms, "done_ms")?, intent_id],
        )?;
        if changed == 0 {
            return Err(StoreError::NotFound(intent_id.to_string()));
        }
        Ok(())
    }

    /// The intents with no `done_ms`, in the order of `created_ms`, then of the ID.
    pub fn open_intents(&self) -> Result<Vec<IntentRow>> {
        let mut stmt = self.conn().prepare(
            "SELECT intent_id, kind, subject_id, step, created_ms, done_ms FROM intent \
             WHERE done_ms IS NULL ORDER BY created_ms, intent_id",
        )?;
        let mut rows = stmt.query([])?;
        let mut out = Vec::new();
        while let Some(row) = rows.next()? {
            out.push(intent_of(row)?);
        }
        Ok(out)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::FIRST_ORGANIZATION_ID;

    fn store_with_project() -> (Store, String) {
        let store = Store::open_in_memory(1_000).expect("open");
        let project_id = new_id();
        store
            .conn()
            .execute(
                "INSERT INTO project (project_id, name, organization_id, kind, main_path, base_branch, \
                 copy_list, shared_folders, rebuildable, created_ms) \
                 VALUES (?1, 'alpha', ?2, 'git', '/x/alpha', 'main', '[]', '[]', '[]', 1)",
                params![project_id, FIRST_ORGANIZATION_ID],
            )
            .expect("project");
        (store, project_id)
    }

    fn workspace(project_id: &str, created_ms: u64) -> pb::Workspace {
        pb::Workspace {
            workspace_id: new_id(),
            project_id: project_id.into(),
            state: pb::WorkspaceState::Creating as i32,
            step: pb::WorkspaceStep::Name as i32,
            created_ms,
            ..Default::default()
        }
    }

    #[test]
    fn e17_a_moved_workspace_frees_its_block() {
        let (store, project_id) = store_with_project();
        let first = workspace(&project_id, 1);
        let second = workspace(&project_id, 2);
        store.insert_workspace(&first).expect("first");
        store.insert_workspace(&second).expect("second");
        assert_eq!(store.take_port_block(&first.workspace_id).expect("first"), PORT_FIRST);
        assert_eq!(
            store.take_port_block(&second.workspace_id).expect("second"),
            PORT_FIRST + PORT_BLOCK
        );

        let mut moved = store.workspace(&first.workspace_id).expect("read").expect("there");
        moved.state = pb::WorkspaceState::Moved as i32;
        store.update_workspace(&moved).expect("move");

        let third = workspace(&project_id, 3);
        store.insert_workspace(&third).expect("third");
        assert_eq!(store.take_port_block(&third.workspace_id).expect("the freed block"), PORT_FIRST);
    }

    #[test]
    fn e17_take_port_block_fills_a_hole_in_the_middle() {
        let (store, project_id) = store_with_project();
        let all: Vec<pb::Workspace> = (0..3).map(|i| workspace(&project_id, i)).collect();
        for one in &all {
            store.insert_workspace(one).expect("insert");
        }
        assert_eq!(store.take_port_block(&all[0].workspace_id).expect("0"), PORT_FIRST);
        assert_eq!(store.take_port_block(&all[1].workspace_id).expect("1"), PORT_FIRST + PORT_BLOCK);
        assert_eq!(store.take_port_block(&all[2].workspace_id).expect("2"), PORT_FIRST + 2 * PORT_BLOCK);

        store.remove_workspace(&all[1].workspace_id).expect("remove the middle");
        let next = workspace(&project_id, 9);
        store.insert_workspace(&next).expect("next");
        assert_eq!(
            store.take_port_block(&next.workspace_id).expect("the hole"),
            PORT_FIRST + PORT_BLOCK
        );
    }

    #[test]
    fn e17_an_unknown_state_number_survives_a_read_and_a_write() {
        let (store, project_id) = store_with_project();
        let odd = pb::Workspace {
            state: 99,
            step: 42,
            ..workspace(&project_id, 1)
        };
        store.insert_workspace(&odd).expect("insert");
        assert_eq!(store.workspace(&odd.workspace_id).expect("read"), Some(odd.clone()));

        let mut again = odd.clone();
        again.state = 123;
        store.update_workspace(&again).expect("update");
        assert_eq!(store.workspace(&odd.workspace_id).expect("read again"), Some(again));
    }
}
