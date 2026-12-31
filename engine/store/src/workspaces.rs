//! Card E17. The tables `workspace` and `intent`, and the port blocks
//! (CONTRACTS-2.md sections 2, 6.1 step 6, and 6.6).
//!
//! A workspace travels as `pb::Workspace`. Its pin lives in `engine`.
//! `state` and `step` are stored as the numbers of the schema, and
//! `error` as its code and its message (code 0: no error, and `error` is
//! `None` when it is read).

use std::collections::BTreeSet;

use bastion_core::limits::{PORT_BLOCK, PORT_FIRST, PORT_LAST};
use bastion_protocol::ids::{is_valid_id, new_id};
use bastion_protocol::pb;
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

const PIN_PREFIX: &str = "workspace_pin:";

/// Read the host's decision in the same snapshot as the workspace.
const WORKSPACE_COLUMNS: &str = "workspace_id, project_id, name, branch, start_ref, state, step, \
     error_code, error_message, port_base, setup_terminal_id, created_ms, archived_ms, \
     moved_to_host_id, moved_ms, came_from_host_id, move_id, title, owner_title, group_id, level, chief_thread_id, \
     (SELECT value FROM engine WHERE key = ?1 || workspace.workspace_id) AS pin";

fn pin_of(value: String) -> Result<pb::WorkspacePin> {
    let (pinned, changed_ms) =
        serde_json::from_str::<(bool, u64)>(&value).map_err(|error| StoreError::Corrupt(format!("invalid workspace pin: {error}")))?;
    if changed_ms == 0 {
        return Err(StoreError::Corrupt("a workspace pin has no revision".into()));
    }
    Ok(pb::WorkspacePin { pinned, changed_ms })
}

fn remove_pin(tx: &rusqlite::Transaction<'_>, workspace_id: &str) -> Result<()> {
    tx.execute("DELETE FROM engine WHERE key = ?1 || ?2", params![PIN_PREFIX, workspace_id])?;
    Ok(())
}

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
    let moved_ms: i64 = row.get("moved_ms")?;
    let level: i64 = row.get("level")?;
    // NULL: the workspace is not archived.
    let archived_ms: Option<i64> = row.get("archived_ms")?;
    let code = i32_of(error_code, "error_code")?;
    let message: String = row.get("error_message")?;
    // Code 0 is no error, whatever the message holds.
    let error = if code == 0 { None } else { Some(pb::Error { code, message }) };
    // CONTRACTS-2.md 6.7: the owner's title wins over the one the engine made.
    let owner_title: String = row.get("owner_title")?;
    let title = match owner_title.is_empty() {
        true => row.get("title")?,
        false => owner_title,
    };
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
        // Part 8 (CONTRACTS-8.md 10.1): the columns of 0006_part8.sql.
        moved_to_host_id: row.get("moved_to_host_id")?,
        moved_ms: u64_of(moved_ms, "moved_ms")?,
        came_from_host_id: row.get("came_from_host_id")?,
        move_id: row.get("move_id")?,
        title,
        group_id: row.get("group_id")?,
        pin: row.get::<_, Option<String>>("pin")?.map(pin_of).transpose()?,
        // Part 30 (CONTRACTS-30.md 2.4): the columns of 0033_part30.sql, as
        // they are stored. A stored 0 means "You steer": the engine reads it
        // so where it makes the message (`chief::level_of`).
        level: i32_of(level, "level")?,
        chief_thread_id: row.get("chief_thread_id")?,
    })
}

/// `archived_ms` of a workspace for its column: 0 is NULL.
fn archived_column(workspace: &pb::Workspace) -> Result<Option<i64>> {
    match workspace.archived_ms {
        0 => Ok(None),
        ms => Ok(Some(i64_of(ms, "archived_ms")?)),
    }
}

/// The column of the allowed config of an agent kind (section 21).
fn config_ok_column(kind: pb::AgentKind) -> Result<&'static str> {
    match kind {
        pb::AgentKind::Codex => Ok("codex_config_ok"),
        pb::AgentKind::Acp => Ok("opencode_config_ok"),
        pb::AgentKind::Claude => Ok("claude_config_ok"),
        pb::AgentKind::Unspecified => Err(StoreError::Invalid("an agent kind is needed".to_string())),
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
        stmt.query_and_then([PIN_PREFIX], workspace_of)?.collect()
    }

    pub fn workspace(&self, workspace_id: &str) -> Result<Option<pb::Workspace>> {
        let sql = format!("SELECT {WORKSPACE_COLUMNS} FROM workspace WHERE workspace_id = ?2");
        let mut stmt = self.conn().prepare(&sql)?;
        let mut rows = stmt.query(params![PIN_PREFIX, workspace_id])?;
        match rows.next()? {
            Some(row) => Ok(Some(workspace_of(row)?)),
            None => Ok(None),
        }
    }

    /// The workspaces of one project, in the same order.
    pub fn workspaces_of(&self, project_id: &str) -> Result<Vec<pb::Workspace>> {
        let sql = format!("SELECT {WORKSPACE_COLUMNS} FROM workspace WHERE project_id = ?2 ORDER BY created_ms, workspace_id");
        let mut stmt = self.conn().prepare(&sql)?;
        stmt.query_and_then(params![PIN_PREFIX, project_id], workspace_of)?.collect()
    }

    /// An explicit unpin is a decision too. Only an untouched workspace has revision zero.
    pub fn set_workspace_pin(&self, set: &pb::SetWorkspacePin, now_ms: u64) -> Result<pb::Workspace> {
        if !is_valid_id(&set.workspace_id) || set.created_ms == 0 {
            return Err(StoreError::Invalid(
                "a workspace pin needs its workspace ID and creation time".into(),
            ));
        }
        let tx = rusqlite::Transaction::new_unchecked(self.conn(), TransactionBehavior::Immediate)?;
        let mut workspace = self
            .workspace(&set.workspace_id)?
            .ok_or_else(|| StoreError::NotFound(set.workspace_id.clone()))?;
        if workspace.created_ms != set.created_ms || workspace.state() != pb::WorkspaceState::Ready || workspace.archived_ms != 0 {
            return Err(StoreError::Refused("the workspace changed or is no longer ready".into()));
        }
        let previous = workspace.pin.map_or(0, |pin| pin.changed_ms);
        if previous != set.expected_changed_ms {
            return Err(StoreError::Refused("the workspace pin changed, review it again".into()));
        }
        if workspace.pin.is_none_or(|pin| pin.pinned != set.pinned) {
            let next = previous
                .checked_add(1)
                .ok_or_else(|| StoreError::Corrupt("workspace pin revision overflow".into()))?;
            let changed_ms = now_ms.max(next);
            let value = serde_json::to_string(&(set.pinned, changed_ms))
                .map_err(|error| StoreError::Corrupt(format!("cannot encode workspace pin: {error}")))?;
            self.set_engine_value(&format!("{PIN_PREFIX}{}", set.workspace_id), &value)?;
            workspace.pin = Some(pb::WorkspacePin {
                pinned: set.pinned,
                changed_ms,
            });
        }
        tx.commit()?;
        Ok(workspace)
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
             error_code, error_message, port_base, setup_terminal_id, created_ms, archived_ms, \
             moved_to_host_id, moved_ms, came_from_host_id, move_id, group_id, level, chief_thread_id) \
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15, ?16, ?17, ?18, ?19, ?20)",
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
                workspace.moved_to_host_id,
                i64_of(workspace.moved_ms, "moved_ms")?,
                workspace.came_from_host_id,
                workspace.move_id,
                workspace.group_id,
                workspace.level,
                workspace.chief_thread_id,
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

    /// The title that the engine made (CONTRACTS-2.md 6.7), once: a
    /// workspace that has one keeps it. True when it was written. `NotFound`
    /// for no such workspace.
    pub fn set_workspace_title(&self, workspace_id: &str, title: &str) -> Result<bool> {
        let changed = self.conn().execute(
            "UPDATE workspace SET title = ?2 WHERE workspace_id = ?1 AND title = ''",
            params![workspace_id, title],
        )?;
        if changed == 0 && self.workspace(workspace_id)?.is_none() {
            return Err(StoreError::NotFound(workspace_id.to_string()));
        }
        Ok(changed > 0)
    }

    /// The owner's title (CONTRACTS-2.md 6.7). Empty removes it. `NotFound`
    /// for no such workspace.
    pub fn set_workspace_owner_title(&self, workspace_id: &str, title: &str) -> Result<()> {
        let changed = self.conn().execute(
            "UPDATE workspace SET owner_title = ?2 WHERE workspace_id = ?1",
            params![workspace_id, title],
        )?;
        if changed == 0 {
            return Err(StoreError::NotFound(workspace_id.to_string()));
        }
        Ok(())
    }

    /// Replaces every column except the ID, the project, `created_ms`, the
    /// titles and the group (CONTRACTS-2.md 6.7 and 6.8: their own calls
    /// write them, so an older copy of the workspace never takes one back),
    /// and the two of part 30, `level` and `chief_thread_id`: a workspace
    /// that a long step read before the owner changed its level must not
    /// write the old level back. Only `set_workspace_level` and
    /// `set_chief_thread` change them (`chief.rs`). `NotFound` for no such
    /// workspace.
    pub fn update_workspace(&self, workspace: &pb::Workspace) -> Result<()> {
        let (error_code, error_message) = error_columns(workspace);
        let changed = self.conn().execute(
            "UPDATE workspace SET name = ?1, branch = ?2, start_ref = ?3, state = ?4, step = ?5, \
             error_code = ?6, error_message = ?7, port_base = ?8, setup_terminal_id = ?9, archived_ms = ?11, \
             moved_to_host_id = ?12, moved_ms = ?13, came_from_host_id = ?14, move_id = ?15 \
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
                workspace.moved_to_host_id,
                i64_of(workspace.moved_ms, "moved_ms")?,
                workspace.came_from_host_id,
                workspace.move_id,
            ],
        )?;
        if changed == 0 {
            return Err(StoreError::NotFound(workspace.workspace_id.clone()));
        }
        Ok(())
    }

    /// Removes the row, and the tool profile of the workspace (CONTRACTS-4.md
    /// 4.2 rule 3), in one transaction. `NotFound` for no such workspace.
    pub fn remove_workspace(&self, workspace_id: &str) -> Result<()> {
        let tx = rusqlite::Transaction::new_unchecked(self.conn(), TransactionBehavior::Immediate)?;
        let changed = tx.execute("DELETE FROM workspace WHERE workspace_id = ?1", params![workspace_id])?;
        if changed == 0 {
            return Err(StoreError::NotFound(workspace_id.to_string()));
        }
        tx.execute("DELETE FROM tool_state WHERE workspace_id = ?1", params![workspace_id])?;
        remove_pin(&tx, workspace_id)?;
        crate::saved_artifacts::remove_copies(&tx, workspace_id)?;
        tx.commit()?;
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

        let taken: BTreeSet<u32> = {
            let mut stmt = tx.prepare("SELECT port_base FROM workspace WHERE port_base != 0 AND state NOT IN (?1, ?2)")?;
            stmt.query_and_then(
                params![pb::WorkspaceState::Archived as i32, pb::WorkspaceState::Moved as i32],
                |row| u32_of(row.get(0)?, "port_base"),
            )?
            .collect::<Result<_>>()?
        };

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

    /// Writes a new intent with a new ID (`bastion_protocol::ids::new_id`)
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

    /// The two archive columns of a workspace (CONTRACTS-6.md 7.1): the
    /// number of the checkpoint of its archive (0: none) and the choices of
    /// the archive as JSON (empty: none). `NotFound` for no such workspace.
    pub fn archive_of(&self, workspace_id: &str) -> Result<(u32, String)> {
        let found: Option<(Option<i64>, Option<String>)> = self
            .conn()
            .query_row(
                "SELECT archive_checkpoint, archive_choices FROM workspace WHERE workspace_id = ?1",
                params![workspace_id],
                |row| Ok((row.get(0)?, row.get(1)?)),
            )
            .optional()?;
        let Some((checkpoint, choices)) = found else {
            return Err(StoreError::NotFound(workspace_id.to_string()));
        };
        Ok((u32_of(checkpoint.unwrap_or(0), "archive_checkpoint")?, choices.unwrap_or_default()))
    }

    /// Writes the choices of an archive. `NotFound` for no such workspace.
    pub fn set_archive_choices(&self, workspace_id: &str, choices: &str) -> Result<()> {
        let changed = self.conn().execute(
            "UPDATE workspace SET archive_choices = ?1 WHERE workspace_id = ?2",
            params![choices, workspace_id],
        )?;
        if changed == 0 {
            return Err(StoreError::NotFound(workspace_id.to_string()));
        }
        Ok(())
    }

    /// Writes the number of the checkpoint of an archive and the step of
    /// its intent, in one transaction: an intent at that step always finds
    /// the number (CONTRACTS-6.md 7.4 step 3). `NotFound` for no such
    /// workspace or intent.
    pub fn set_archive_checkpoint(&self, workspace_id: &str, n: u32, intent_id: &str, step: u32) -> Result<()> {
        let tx = rusqlite::Transaction::new_unchecked(self.conn(), TransactionBehavior::Immediate)?;
        let changed = tx.execute(
            "UPDATE workspace SET archive_checkpoint = ?1 WHERE workspace_id = ?2",
            params![i64::from(n), workspace_id],
        )?;
        if changed == 0 {
            return Err(StoreError::NotFound(workspace_id.to_string()));
        }
        let changed = tx.execute(
            "UPDATE intent SET step = ?1 WHERE intent_id = ?2",
            params![i64::from(step), intent_id],
        )?;
        if changed == 0 {
            return Err(StoreError::NotFound(intent_id.to_string()));
        }
        tx.commit()?;
        Ok(())
    }

    /// Clears the two archive columns. `NotFound` for no such workspace.
    pub fn clear_archive(&self, workspace_id: &str) -> Result<()> {
        let changed = self.conn().execute(
            "UPDATE workspace SET archive_checkpoint = NULL, archive_choices = NULL WHERE workspace_id = ?1",
            params![workspace_id],
        )?;
        if changed == 0 {
            return Err(StoreError::NotFound(workspace_id.to_string()));
        }
        Ok(())
    }

    /// The digest of the project's own config of an agent kind that the
    /// owner allowed in this workspace (CONTRACTS-5.md 5.10 rule 6, section
    /// 21): `CODEX`, `ACP` (OpenCode) or `CLAUDE`. `None`: none.
    /// `NotFound` for no such workspace, `Invalid` for no kind.
    pub fn config_ok(&self, workspace_id: &str, kind: pb::AgentKind) -> Result<Option<String>> {
        let sql = format!("SELECT {} FROM workspace WHERE workspace_id = ?1", config_ok_column(kind)?);
        let found: Option<Option<String>> = self.conn().query_row(&sql, params![workspace_id], |row| row.get(0)).optional()?;
        found.ok_or_else(|| StoreError::NotFound(workspace_id.to_string()))
    }

    /// Writes that digest. `None` clears it. `NotFound` for no such
    /// workspace, `Invalid` for no kind.
    pub fn set_config_ok(&self, workspace_id: &str, kind: pb::AgentKind, digest: Option<&str>) -> Result<()> {
        let sql = format!("UPDATE workspace SET {} = ?1 WHERE workspace_id = ?2", config_ok_column(kind)?);
        if self.conn().execute(&sql, params![digest, workspace_id])? == 0 {
            return Err(StoreError::NotFound(workspace_id.to_string()));
        }
        Ok(())
    }

    /// The relative paths of the git repositories that the engine reported
    /// in this workspace (CONTRACTS-5.md 5.7 rule 8), in their order.
    /// `NotFound` for no such workspace.
    pub fn nested_reported(&self, workspace_id: &str) -> Result<Vec<String>> {
        let text: Option<String> = self
            .conn()
            .query_row(
                "SELECT nested_reported FROM workspace WHERE workspace_id = ?1",
                params![workspace_id],
                |row| row.get(0),
            )
            .optional()?;
        crate::chats::list_of(
            &text.ok_or_else(|| StoreError::NotFound(workspace_id.to_string()))?,
            "nested_reported",
        )
    }

    /// Replaces that list. `NotFound` for no such workspace.
    pub fn set_nested_reported(&self, workspace_id: &str, paths: &[String]) -> Result<()> {
        let changed = self.conn().execute(
            "UPDATE workspace SET nested_reported = ?1 WHERE workspace_id = ?2",
            params![crate::chats::list_text(paths), workspace_id],
        )?;
        if changed == 0 {
            return Err(StoreError::NotFound(workspace_id.to_string()));
        }
        Ok(())
    }

    /// True when another workspace that holds a port block (every state
    /// but ARCHIVED and MOVED) has the block of this one. False for a
    /// workspace with no block.
    pub fn port_block_taken(&self, workspace_id: &str) -> Result<bool> {
        let count: i64 = self.conn().query_row(
            "SELECT count(*) FROM workspace AS other, workspace AS mine \
             WHERE mine.workspace_id = ?1 AND other.workspace_id != ?1 AND mine.port_base != 0 \
             AND other.port_base = mine.port_base AND other.state NOT IN (?2, ?3)",
            params![workspace_id, pb::WorkspaceState::Archived as i32, pb::WorkspaceState::Moved as i32],
            |row| row.get(0),
        )?;
        Ok(count > 0)
    }

    /// The end of `delete_workspace` (CONTRACTS-6.md 7.6), in one
    /// transaction: the rows of the workspace, of its chats with their
    /// prompts and turns, and of its checkpoints go, and the intent is
    /// closed. The usage rows stay. A workspace that is gone already is no
    /// error: a delete that runs again ends here too.
    pub fn delete_workspace_rows(&self, workspace_id: &str, intent_id: &str, now_ms: u64) -> Result<()> {
        let tx = rusqlite::Transaction::new_unchecked(self.conn(), TransactionBehavior::Immediate)?;
        // `chat_turn` and `chat_prompt` go with their chat, `checkpoint`
        // with its workspace (ON DELETE CASCADE).
        tx.execute(
            "DELETE FROM engine WHERE key IN (SELECT ?1 || chat_id FROM chat WHERE workspace_id = ?2)",
            params![crate::chats::FAILURE_PREFIX, workspace_id],
        )?;
        self.remove_chief_work(workspace_id)?;
        tx.execute("DELETE FROM chat WHERE workspace_id = ?1", params![workspace_id])?;
        tx.execute("DELETE FROM workspace WHERE workspace_id = ?1", params![workspace_id])?;
        // The tool profile of the workspace (CONTRACTS-4.md 4.2 rule 3).
        tx.execute("DELETE FROM tool_state WHERE workspace_id = ?1", params![workspace_id])?;
        remove_pin(&tx, workspace_id)?;
        crate::saved_artifacts::remove_copies(&tx, workspace_id)?;
        tx.execute(
            "UPDATE intent SET done_ms = COALESCE(done_ms, ?1) WHERE intent_id = ?2",
            params![i64_of(now_ms, "done_ms")?, intent_id],
        )?;
        tx.commit()?;
        Ok(())
    }

    /// The intents with no `done_ms`, in the order of `created_ms`, then of the ID.
    pub fn open_intents(&self) -> Result<Vec<IntentRow>> {
        let mut stmt = self.conn().prepare(
            "SELECT intent_id, kind, subject_id, step, created_ms, done_ms FROM intent \
             WHERE done_ms IS NULL ORDER BY created_ms, intent_id",
        )?;
        stmt.query_and_then([], intent_of)?.collect()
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
    fn e45_the_archive_columns_are_written_and_cleared() {
        let (store, project_id) = store_with_project();
        let one = workspace(&project_id, 1);
        store.insert_workspace(&one).expect("insert");
        let id = &one.workspace_id;
        assert_eq!(store.archive_of(id).expect("read"), (0, String::new()));
        store.set_archive_choices(id, "[]").expect("choices");
        let intent = store.open_intent("archive", id, 5).expect("intent");
        store.set_archive_checkpoint(id, 7, &intent, 4).expect("checkpoint");
        assert_eq!(store.archive_of(id).expect("read"), (7, "[]".to_string()));
        assert_eq!(store.open_intents().expect("intents")[0].step, 4);
        // `update_workspace` does not touch them.
        store.update_workspace(&one).expect("update");
        assert_eq!(store.archive_of(id).expect("read"), (7, "[]".to_string()));
        // No intent: the number is not written either.
        assert!(store.set_archive_checkpoint(id, 9, "no-such-intent", 4).is_err());
        assert_eq!(store.archive_of(id).expect("read").0, 7);
        store.clear_archive(id).expect("clear");
        assert_eq!(store.archive_of(id).expect("read"), (0, String::new()));
        assert!(matches!(store.archive_of("none"), Err(StoreError::NotFound(_))));
    }

    #[test]
    fn e45_a_block_is_taken_when_another_workspace_holds_it() {
        let (store, project_id) = store_with_project();
        let first = workspace(&project_id, 1);
        store.insert_workspace(&first).expect("first");
        assert_eq!(store.take_port_block(&first.workspace_id).expect("block"), PORT_FIRST);
        assert!(!store.port_block_taken(&first.workspace_id).expect("alone"));
        let mut archived = store.workspace(&first.workspace_id).expect("read").expect("there");
        archived.state = pb::WorkspaceState::Archived as i32;
        store.update_workspace(&archived).expect("archive");
        let second = workspace(&project_id, 2);
        store.insert_workspace(&second).expect("second");
        assert_eq!(store.take_port_block(&second.workspace_id).expect("the freed block"), PORT_FIRST);
        assert!(store.port_block_taken(&first.workspace_id).expect("taken"));
        // The one that holds it: the archived one does not count.
        assert!(!store.port_block_taken(&second.workspace_id).expect("the holder"));
    }

    #[test]
    fn e45_delete_removes_the_rows_of_a_workspace_and_closes_the_intent() {
        let (store, project_id) = store_with_project();
        let (gone, stays) = (workspace(&project_id, 1), workspace(&project_id, 2));
        for one in [&gone, &stays] {
            store.insert_workspace(one).expect("insert");
            store
                .conn()
                .execute(
                    "INSERT INTO chat (chat_id, workspace_id, agent, account, created_ms, active_ms) VALUES (?1, ?2, 'claude', 'a', 1, 1)",
                    params![format!("chat-{}", one.workspace_id), one.workspace_id],
                )
                .expect("chat");
            store
                .conn()
                .execute(
                    "INSERT INTO chat_prompt (chat_id, prompt_id, state, segment, \"offset\", accepted_ms) VALUES (?1, 'p', 'accepted', 1, 0, 1)",
                    params![format!("chat-{}", one.workspace_id)],
                )
                .expect("prompt");
            store
                .conn()
                .execute(
                    "INSERT INTO checkpoint (workspace_id, n, commit_id, head_id, branch, kind, created_ms, skipped) VALUES (?1, 1, 'c', 'h', 'b', 1, 1, '[]')",
                    params![one.workspace_id],
                )
                .expect("checkpoint");
        }
        let intent = store.open_intent("delete", &gone.workspace_id, 5).expect("intent");
        store.delete_workspace_rows(&gone.workspace_id, &intent, 9).expect("delete");
        let count = |table: &str| -> i64 {
            store
                .conn()
                .query_row(&format!("SELECT count(*) FROM {table}"), [], |row| row.get(0))
                .expect("count")
        };
        for table in ["workspace", "chat", "chat_prompt", "checkpoint"] {
            assert_eq!(count(table), 1, "{table}");
        }
        assert_eq!(store.workspace(&gone.workspace_id).expect("read"), None);
        assert!(store.workspace(&stays.workspace_id).expect("read").is_some());
        assert!(store.open_intents().expect("intents").is_empty());
        // A second run: nothing is there, and that is no error.
        store.delete_workspace_rows(&gone.workspace_id, &intent, 10).expect("again");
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
