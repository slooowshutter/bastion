//! Card E1201. The table `chat_start`: one row per start of a chat that
//! ended (CONTRACTS-12.md 4.1). Migration `0010_part12.sql` makes it.
//! `steps` is the encoded final `StartSteps`; this file does not read it.

use rusqlite::params;

use crate::{Result, Store, StoreError};

/// One row of `chat_start`. A `<step>_ms` is `None` for a step with no
/// duration.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct ChatStartRow {
    pub start_id: String,
    pub chat_id: String,
    pub workspace_id: String,
    pub organization_id: String,
    pub agent: String,
    pub agent_version: String,
    pub account: String,
    pub host: String,
    pub started_ms: u64,
    pub total_ms: u64,
    pub prepare_ms: Option<u64>,
    pub spawn_ms: Option<u64>,
    pub hooks_ms: Option<u64>,
    pub checkpoint_ms: Option<u64>,
    pub mcp_ms: Option<u64>,
    pub first_reply_ms: Option<u64>,
    pub mcp_connected: u32,
    pub mcp_needs_auth: u32,
    pub mcp_failed: u32,
    pub mcp_other: u32,
    /// `ok`, `failed` or `stopped`.
    pub outcome: String,
    pub steps: Vec<u8>,
}

/// The columns, in the order of `read_row`.
const COLUMNS: &str = "start_id, chat_id, workspace_id, organization_id, agent, agent_version, account, host, started_ms, total_ms, \
     prepare_ms, spawn_ms, hooks_ms, checkpoint_ms, mcp_ms, first_reply_ms, mcp_connected, mcp_needs_auth, mcp_failed, mcp_other, \
     outcome, steps";

impl Store {
    /// Adds the row of a start that ended. `StoreError::Invalid` for an
    /// outcome that is not `ok`, `failed` or `stopped`; `StoreError::Exists`
    /// for a `start_id` that has its row already.
    pub fn insert_chat_start(&self, row: &ChatStartRow) -> Result<()> {
        if !matches!(row.outcome.as_str(), "ok" | "failed" | "stopped") {
            return Err(StoreError::Invalid(format!("not an outcome of a start: {}", row.outcome)));
        }
        let ms = |value: u64| i64::try_from(value).unwrap_or(i64::MAX);
        let step = |value: Option<u64>| value.map(ms);
        let written = self.conn.execute(
            &format!(
                "INSERT OR IGNORE INTO chat_start ({COLUMNS}) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15, ?16, \
                 ?17, ?18, ?19, ?20, ?21, ?22)"
            ),
            params![
                row.start_id,
                row.chat_id,
                row.workspace_id,
                row.organization_id,
                row.agent,
                row.agent_version,
                row.account,
                row.host,
                ms(row.started_ms),
                ms(row.total_ms),
                step(row.prepare_ms),
                step(row.spawn_ms),
                step(row.hooks_ms),
                step(row.checkpoint_ms),
                step(row.mcp_ms),
                step(row.first_reply_ms),
                row.mcp_connected,
                row.mcp_needs_auth,
                row.mcp_failed,
                row.mcp_other,
                row.outcome,
                row.steps
            ],
        )?;
        if written == 0 {
            return Err(StoreError::Exists(format!("the start {}", row.start_id)));
        }
        Ok(())
    }

    /// The starts of the chat `chat_id`, or of every chat when it is empty,
    /// newest first by `started_ms`, then by `start_id`; at most `limit`.
    pub fn chat_starts(&self, chat_id: &str, limit: usize) -> Result<Vec<ChatStartRow>> {
        let limit = i64::try_from(limit).unwrap_or(i64::MAX);
        let order = "ORDER BY started_ms DESC, start_id DESC LIMIT";
        let rows = if chat_id.is_empty() {
            let mut statement = self.conn.prepare(&format!("SELECT {COLUMNS} FROM chat_start {order} ?1"))?;
            statement
                .query_map([limit], read_row)?
                .collect::<std::result::Result<Vec<_>, _>>()?
        } else {
            let mut statement = self
                .conn
                .prepare(&format!("SELECT {COLUMNS} FROM chat_start WHERE chat_id = ?1 {order} ?2"))?;
            statement
                .query_map(params![chat_id, limit], read_row)?
                .collect::<std::result::Result<Vec<_>, _>>()?
        };
        Ok(rows)
    }
}

fn read_row(row: &rusqlite::Row) -> rusqlite::Result<ChatStartRow> {
    let ms = |index: usize| -> rusqlite::Result<u64> { Ok(u64::try_from(row.get::<_, i64>(index)?).unwrap_or(0)) };
    let step = |index: usize| -> rusqlite::Result<Option<u64>> {
        Ok(row.get::<_, Option<i64>>(index)?.map(|value| u64::try_from(value).unwrap_or(0)))
    };
    Ok(ChatStartRow {
        start_id: row.get(0)?,
        chat_id: row.get(1)?,
        workspace_id: row.get(2)?,
        organization_id: row.get(3)?,
        agent: row.get(4)?,
        agent_version: row.get(5)?,
        account: row.get(6)?,
        host: row.get(7)?,
        started_ms: ms(8)?,
        total_ms: ms(9)?,
        prepare_ms: step(10)?,
        spawn_ms: step(11)?,
        hooks_ms: step(12)?,
        checkpoint_ms: step(13)?,
        mcp_ms: step(14)?,
        first_reply_ms: step(15)?,
        mcp_connected: row.get(16)?,
        mcp_needs_auth: row.get(17)?,
        mcp_failed: row.get(18)?,
        mcp_other: row.get(19)?,
        outcome: row.get(20)?,
        steps: row.get(21)?,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn row(start_id: &str, chat_id: &str, started_ms: u64) -> ChatStartRow {
        ChatStartRow {
            start_id: start_id.into(),
            chat_id: chat_id.into(),
            workspace_id: "w".into(),
            organization_id: "o".into(),
            agent: "claude".into(),
            agent_version: "2.1.322".into(),
            account: "a".into(),
            host: "studio".into(),
            started_ms,
            total_ms: 5_000,
            prepare_ms: Some(100),
            spawn_ms: Some(300),
            hooks_ms: None,
            checkpoint_ms: None,
            mcp_ms: None,
            first_reply_ms: None,
            mcp_connected: 2,
            mcp_needs_auth: 34,
            mcp_failed: 16,
            mcp_other: 0,
            outcome: "failed".into(),
            steps: vec![1, 2, 3],
        }
    }

    #[test]
    fn e1201_starts_newest_first_by_chat_and_limited() {
        let store = Store::open_in_memory(1_000).expect("store");
        for (start, chat, at) in [("s1", "c1", 10), ("s2", "c2", 30), ("s4", "c1", 20), ("s3", "c1", 20)] {
            store.insert_chat_start(&row(start, chat, at)).expect("insert");
        }
        let ids = |rows: Vec<ChatStartRow>| rows.into_iter().map(|row| row.start_id).collect::<Vec<_>>();
        assert_eq!(ids(store.chat_starts("", 10).expect("all")), ["s2", "s4", "s3", "s1"]);
        assert_eq!(ids(store.chat_starts("c1", 10).expect("c1")), ["s4", "s3", "s1"]);
        assert_eq!(ids(store.chat_starts("c1", 1).expect("one")), ["s4"]);
        assert!(store.chat_starts("c9", 10).expect("none").is_empty());
        assert_eq!(
            store.chat_starts("c2", 10).expect("c2")[0],
            row("s2", "c2", 30),
            "every column comes back"
        );
    }

    #[test]
    fn e1201_a_wrong_outcome_or_a_second_row_is_refused() {
        let store = Store::open_in_memory(1_000).expect("store");
        let mut bad = row("s1", "c1", 1);
        bad.outcome = "done".into();
        assert!(matches!(store.insert_chat_start(&bad), Err(StoreError::Invalid(_))));
        store.insert_chat_start(&row("s1", "c1", 1)).expect("insert");
        assert!(matches!(store.insert_chat_start(&row("s1", "c1", 1)), Err(StoreError::Exists(_))));
    }
}
