//! Card E35. The three usage tables: `usage_turn`, `tool_call` and
//! `limit_sample` (CONTRACTS-3.md section 9, rules 2 and 3, and
//! ARCHITECTURE.md section 21).
//!
//! The tables are derived: `bastion_agent::usage::fold` makes the rows from
//! the events of a chat, and this file only writes and reads them. No row
//! holds content of a chat. An `Option` that is `None` is NULL in the table:
//! the agent did not report the value. It is never written as 0.

use rusqlite::params;

use crate::{Result, Store, StoreError};

/// One row of `usage_turn`: what one model used in one turn.
#[derive(Debug, Clone, PartialEq)]
pub struct UsageTurnRow {
    pub chat_id: String,
    pub turn_id: String,
    pub model: String,
    /// The time of the `result` frame of the turn.
    pub ts_ms: u64,
    pub organization_id: String,
    pub workspace_id: String,
    /// `claude` in part 3.
    pub agent: String,
    /// For example `2.1.322`. Empty: not known.
    pub agent_version: String,
    /// The alias of the account.
    pub account: String,
    /// Always `None` in part 3.
    pub subagent_of: Option<String>,
    pub input_new: Option<u64>,
    pub cache_read: Option<u64>,
    pub cache_write: Option<u64>,
    pub output: Option<u64>,
    pub reasoning: Option<u64>,
    pub cost_reported_usd: Option<f64>,
    pub duration_ms: Option<u64>,
    /// `completed`, `interrupted`, `failed` or `max_turns`.
    pub status: String,
    /// The place of the `result` frame in the journal of the chat.
    pub segment: u32,
    pub offset: u64,
}

/// One row of `tool_call`: one tool call that ended.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ToolCallRow {
    pub chat_id: String,
    pub turn_id: String,
    pub item_id: String,
    /// The time at which the call ended.
    pub ts_ms: u64,
    /// The name of the tool, for example `Write`.
    pub tool: String,
    /// `builtin`, or `mcp:<server>`.
    pub source: String,
    /// From the `assistant` frame of the call to its result. `None`: the
    /// start was not seen.
    pub duration_ms: Option<u64>,
    /// `completed`, `failed`, `declined` or `cancelled`.
    pub status: String,
    /// `None`: the call asked for no approval. Else `allow_once`, `deny`,
    /// `expired` or `cancelled`.
    pub approval: Option<String>,
    pub input_bytes: u64,
    pub output_bytes: u64,
}

/// One row of `limit_sample`: one window of a limit at one moment.
#[derive(Debug, Clone, PartialEq)]
pub struct LimitSampleRow {
    pub ts_ms: u64,
    pub account: String,
    pub agent: String,
    /// The native name of the window, for example `seven_day`.
    pub window: String,
    pub used_percent: Option<f64>,
    pub resets_at_ms: Option<u64>,
    pub status: String,
    /// `event` for a frame of the agent.
    pub source: String,
    /// `event` in this version.
    pub trigger: String,
    /// `None`: a sample of no chat.
    pub chat_id: Option<String>,
    pub turn_id: Option<String>,
}

/// What one fold gives, and what one `insert_usage` writes.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct UsageRows {
    pub turns: Vec<UsageTurnRow>,
    pub tools: Vec<ToolCallRow>,
    pub limits: Vec<LimitSampleRow>,
}

/// `u64` to `i64` for the database. A value that does not fit is `Corrupt`.
fn i64_of(value: u64, column: &str) -> Result<i64> {
    i64::try_from(value).map_err(|_| StoreError::Corrupt(format!("{column} does not fit an integer: {value}")))
}

/// The same, for a value that can be NULL. `None` stays NULL, never 0.
fn opt_i64(value: Option<u64>, column: &str) -> Result<Option<i64>> {
    match value {
        Some(value) => Ok(Some(i64_of(value, column)?)),
        None => Ok(None),
    }
}

/// `i64` from the database to `u64`. A negative value is not of the schema.
fn u64_of(value: i64, column: &str) -> Result<u64> {
    u64::try_from(value).map_err(|_| StoreError::Corrupt(format!("{column} does not fit: {value}")))
}

fn opt_u64_of(value: Option<i64>, column: &str) -> Result<Option<u64>> {
    match value {
        Some(value) => Ok(Some(u64_of(value, column)?)),
        None => Ok(None),
    }
}

fn u32_of(value: i64, column: &str) -> Result<u32> {
    u32::try_from(value).map_err(|_| StoreError::Corrupt(format!("{column} does not fit: {value}")))
}

const TURN_COLUMNS: &str = "chat_id, turn_id, model, ts_ms, organization_id, workspace_id, agent, agent_version, \
     account, subagent_of, input_new, cache_read, cache_write, output, reasoning, cost_reported_usd, duration_ms, \
     status, segment, \"offset\"";

const TOOL_COLUMNS: &str = "chat_id, turn_id, item_id, ts_ms, tool, source, duration_ms, status, approval, \
     input_bytes, output_bytes";

const SAMPLE_COLUMNS: &str = "ts_ms, account, agent, \"window\", used_percent, resets_at_ms, status, source, \
     \"trigger\", chat_id, turn_id";

fn usage_turn_of(row: &rusqlite::Row<'_>) -> Result<UsageTurnRow> {
    let ts_ms: i64 = row.get("ts_ms")?;
    let segment: i64 = row.get("segment")?;
    let offset: i64 = row.get("offset")?;
    let input_new: Option<i64> = row.get("input_new")?;
    let cache_read: Option<i64> = row.get("cache_read")?;
    let cache_write: Option<i64> = row.get("cache_write")?;
    let output: Option<i64> = row.get("output")?;
    let reasoning: Option<i64> = row.get("reasoning")?;
    let duration_ms: Option<i64> = row.get("duration_ms")?;
    Ok(UsageTurnRow {
        chat_id: row.get("chat_id")?,
        turn_id: row.get("turn_id")?,
        model: row.get("model")?,
        ts_ms: u64_of(ts_ms, "ts_ms")?,
        organization_id: row.get("organization_id")?,
        workspace_id: row.get("workspace_id")?,
        agent: row.get("agent")?,
        agent_version: row.get("agent_version")?,
        account: row.get("account")?,
        subagent_of: row.get("subagent_of")?,
        input_new: opt_u64_of(input_new, "input_new")?,
        cache_read: opt_u64_of(cache_read, "cache_read")?,
        cache_write: opt_u64_of(cache_write, "cache_write")?,
        output: opt_u64_of(output, "output")?,
        reasoning: opt_u64_of(reasoning, "reasoning")?,
        cost_reported_usd: row.get("cost_reported_usd")?,
        duration_ms: opt_u64_of(duration_ms, "duration_ms")?,
        status: row.get("status")?,
        segment: u32_of(segment, "segment")?,
        offset: u64_of(offset, "offset")?,
    })
}

fn tool_call_of(row: &rusqlite::Row<'_>) -> Result<ToolCallRow> {
    let ts_ms: i64 = row.get("ts_ms")?;
    let duration_ms: Option<i64> = row.get("duration_ms")?;
    let input_bytes: i64 = row.get("input_bytes")?;
    let output_bytes: i64 = row.get("output_bytes")?;
    Ok(ToolCallRow {
        chat_id: row.get("chat_id")?,
        turn_id: row.get("turn_id")?,
        item_id: row.get("item_id")?,
        ts_ms: u64_of(ts_ms, "ts_ms")?,
        tool: row.get("tool")?,
        source: row.get("source")?,
        duration_ms: opt_u64_of(duration_ms, "duration_ms")?,
        status: row.get("status")?,
        approval: row.get("approval")?,
        input_bytes: u64_of(input_bytes, "input_bytes")?,
        output_bytes: u64_of(output_bytes, "output_bytes")?,
    })
}

fn limit_sample_of(row: &rusqlite::Row<'_>) -> Result<LimitSampleRow> {
    let ts_ms: i64 = row.get("ts_ms")?;
    let resets_at_ms: Option<i64> = row.get("resets_at_ms")?;
    Ok(LimitSampleRow {
        ts_ms: u64_of(ts_ms, "ts_ms")?,
        account: row.get("account")?,
        agent: row.get("agent")?,
        window: row.get("window")?,
        used_percent: row.get("used_percent")?,
        resets_at_ms: opt_u64_of(resets_at_ms, "resets_at_ms")?,
        status: row.get("status")?,
        source: row.get("source")?,
        trigger: row.get("trigger")?,
        chat_id: row.get("chat_id")?,
        turn_id: row.get("turn_id")?,
    })
}

impl Store {
    /// Writes every row, in one transaction. A row whose primary key is in
    /// the table already is left as it is, and that is no error: the same
    /// rows written a second time change nothing (`INSERT OR IGNORE`).
    /// A number that does not fit an SQLite integer is `Corrupt`, and then
    /// no row is written.
    pub fn insert_usage(&self, rows: &UsageRows) -> Result<()> {
        let tx = self.conn().unchecked_transaction()?;
        {
            // Cached, as the two below: they run at the end of every turn.
            let mut statement = tx.prepare_cached(
                "INSERT OR IGNORE INTO usage_turn (chat_id, turn_id, model, ts_ms, organization_id, workspace_id, \
                 agent, agent_version, account, subagent_of, input_new, cache_read, cache_write, output, reasoning, \
                 cost_reported_usd, duration_ms, status, segment, \"offset\") \
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15, ?16, ?17, ?18, ?19, ?20)",
            )?;
            for row in &rows.turns {
                statement.execute(params![
                    row.chat_id,
                    row.turn_id,
                    row.model,
                    i64_of(row.ts_ms, "ts_ms")?,
                    row.organization_id,
                    row.workspace_id,
                    row.agent,
                    row.agent_version,
                    row.account,
                    row.subagent_of.as_deref(),
                    opt_i64(row.input_new, "input_new")?,
                    opt_i64(row.cache_read, "cache_read")?,
                    opt_i64(row.cache_write, "cache_write")?,
                    opt_i64(row.output, "output")?,
                    opt_i64(row.reasoning, "reasoning")?,
                    row.cost_reported_usd,
                    opt_i64(row.duration_ms, "duration_ms")?,
                    row.status,
                    i64::from(row.segment),
                    i64_of(row.offset, "offset")?,
                ])?;
            }
        }
        {
            let mut statement = tx.prepare_cached(
                "INSERT OR IGNORE INTO tool_call (chat_id, turn_id, item_id, ts_ms, tool, source, duration_ms, \
                 status, approval, input_bytes, output_bytes) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11)",
            )?;
            for row in &rows.tools {
                statement.execute(params![
                    row.chat_id,
                    row.turn_id,
                    row.item_id,
                    i64_of(row.ts_ms, "ts_ms")?,
                    row.tool,
                    row.source,
                    opt_i64(row.duration_ms, "duration_ms")?,
                    row.status,
                    row.approval.as_deref(),
                    i64_of(row.input_bytes, "input_bytes")?,
                    i64_of(row.output_bytes, "output_bytes")?,
                ])?;
            }
        }
        {
            let mut statement = tx.prepare_cached(
                "INSERT OR IGNORE INTO limit_sample (ts_ms, account, agent, \"window\", used_percent, resets_at_ms, \
                 status, source, \"trigger\", chat_id, turn_id) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11)",
            )?;
            for row in &rows.limits {
                statement.execute(params![
                    i64_of(row.ts_ms, "ts_ms")?,
                    row.account,
                    row.agent,
                    row.window,
                    row.used_percent,
                    opt_i64(row.resets_at_ms, "resets_at_ms")?,
                    row.status,
                    row.source,
                    row.trigger,
                    row.chat_id.as_deref(),
                    row.turn_id.as_deref(),
                ])?;
            }
        }
        tx.commit()?;
        Ok(())
    }

    /// Removes every row of the three tables with this `chat_id` that the
    /// journal can make again, in one transaction. A chat with no row is no
    /// error. A limit sample of no chat stays, and so does a sample of the
    /// limit probe (source `probe`): no journal holds it (CONTRACTS-3.md 17.4).
    pub fn delete_usage_of_chat(&self, chat_id: &str) -> Result<()> {
        let tx = self.conn().unchecked_transaction()?;
        tx.execute("DELETE FROM usage_turn WHERE chat_id = ?1", params![chat_id])?;
        tx.execute("DELETE FROM tool_call WHERE chat_id = ?1", params![chat_id])?;
        tx.execute(
            "DELETE FROM limit_sample WHERE chat_id = ?1 AND source <> 'probe'",
            params![chat_id],
        )?;
        tx.commit()?;
        Ok(())
    }

    /// The `usage_turn` rows of a chat, in the order of `ts_ms`, then of
    /// `turn_id`, then of `model`.
    pub fn usage_turns_of(&self, chat_id: &str) -> Result<Vec<UsageTurnRow>> {
        let sql = format!("SELECT {TURN_COLUMNS} FROM usage_turn WHERE chat_id = ?1 ORDER BY ts_ms, turn_id, model");
        let mut statement = self.conn().prepare(&sql)?;
        statement.query_and_then(params![chat_id], usage_turn_of)?.collect()
    }

    /// The `tool_call` rows of a chat, in the order of `ts_ms`, then of
    /// `item_id`.
    pub fn tool_calls_of(&self, chat_id: &str) -> Result<Vec<ToolCallRow>> {
        let sql = format!("SELECT {TOOL_COLUMNS} FROM tool_call WHERE chat_id = ?1 ORDER BY ts_ms, item_id");
        let mut statement = self.conn().prepare(&sql)?;
        statement.query_and_then(params![chat_id], tool_call_of)?.collect()
    }

    /// The newest sample of each window of each account and agent, of any
    /// source, in the order of the account, the agent and the window. For
    /// `bastion limits`.
    pub fn latest_limits(&self) -> Result<Vec<LimitSampleRow>> {
        let sql = format!(
            "SELECT {SAMPLE_COLUMNS} FROM limit_sample AS s WHERE ts_ms = (SELECT MAX(ts_ms) FROM limit_sample \
             WHERE account = s.account AND agent = s.agent AND \"window\" = s.\"window\") \
             GROUP BY account, agent, \"window\" ORDER BY account, agent, \"window\""
        );
        let mut statement = self.conn().prepare(&sql)?;
        statement.query_and_then([], limit_sample_of)?.collect()
    }

    /// An event and a probe can report the same window in the same millisecond.
    /// Keep both for account selection so a lower reading cannot hide a full one.
    pub fn latest_limits_with_ties(&self) -> Result<Vec<LimitSampleRow>> {
        let sql = format!(
            "SELECT {SAMPLE_COLUMNS} FROM limit_sample AS s WHERE ts_ms = (SELECT MAX(ts_ms) FROM limit_sample \
             WHERE account = s.account AND agent = s.agent AND \"window\" = s.\"window\")"
        );
        let mut statement = self.conn().prepare(&sql)?;
        statement.query_and_then([], limit_sample_of)?.collect()
    }

    /// The `limit_sample` rows of a chat, in the order of `ts_ms`, then of
    /// `window`, then of `source`.
    pub fn limit_samples_of(&self, chat_id: &str) -> Result<Vec<LimitSampleRow>> {
        let sql = format!("SELECT {SAMPLE_COLUMNS} FROM limit_sample WHERE chat_id = ?1 ORDER BY ts_ms, \"window\", source");
        let mut statement = self.conn().prepare(&sql)?;
        statement.query_and_then(params![chat_id], limit_sample_of)?.collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn turn(chat_id: &str, turn_id: &str, ts_ms: u64) -> UsageTurnRow {
        UsageTurnRow {
            chat_id: chat_id.into(),
            turn_id: turn_id.into(),
            model: "claude-haiku-5-5".into(),
            ts_ms,
            organization_id: "org-1".into(),
            workspace_id: "workspace-1".into(),
            agent: "claude".into(),
            agent_version: "2.1.322".into(),
            account: "a".into(),
            subagent_of: None,
            input_new: Some(1),
            cache_read: Some(2),
            cache_write: Some(3),
            output: Some(4),
            reasoning: None,
            cost_reported_usd: None,
            duration_ms: Some(5),
            status: "completed".into(),
            segment: 1,
            offset: 10,
        }
    }

    fn tool(chat_id: &str, item_id: &str, ts_ms: u64) -> ToolCallRow {
        ToolCallRow {
            chat_id: chat_id.into(),
            turn_id: "turn-1".into(),
            item_id: item_id.into(),
            ts_ms,
            tool: "Write".into(),
            source: "builtin".into(),
            duration_ms: Some(3),
            status: "completed".into(),
            approval: None,
            input_bytes: 1,
            output_bytes: 2,
        }
    }

    fn sample(chat_id: &str, window: &str, ts_ms: u64) -> LimitSampleRow {
        LimitSampleRow {
            ts_ms,
            account: "a".into(),
            agent: "claude".into(),
            window: window.into(),
            used_percent: Some(1.0),
            resets_at_ms: Some(2),
            status: "allowed".into(),
            source: "event".into(),
            trigger: "event".into(),
            chat_id: Some(chat_id.into()),
            turn_id: Some("turn-1".into()),
        }
    }

    fn counts(store: &Store, chat_id: &str) -> (usize, usize, usize) {
        (
            store.usage_turns_of(chat_id).expect("turns").len(),
            store.tool_calls_of(chat_id).expect("tools").len(),
            store.limit_samples_of(chat_id).expect("limits").len(),
        )
    }

    #[test]
    fn e35_a_ts_ms_of_minus_one_reads_as_corrupt() {
        let store = Store::open_in_memory(1_000).expect("open");
        let rows = UsageRows {
            turns: vec![turn("chat-1", "turn-1", 5_000)],
            ..Default::default()
        };
        store.insert_usage(&rows).expect("insert");
        store.conn().execute("UPDATE usage_turn SET ts_ms = -1", []).expect("set by hand");
        assert!(matches!(store.usage_turns_of("chat-1"), Err(StoreError::Corrupt(_))));
    }

    #[test]
    fn e35_delete_takes_a_percent_or_a_quote_literally() {
        let store = Store::open_in_memory(1_000).expect("open");
        let chats = ["a%b", "a_b", "a'b", "plain"];
        let mut rows = UsageRows::default();
        for chat in chats {
            rows.turns.push(turn(chat, "turn-1", 5_000));
            rows.tools.push(tool(chat, "toolu_1", 4_000));
            rows.limits.push(sample(chat, chat, 3_000));
        }
        store.insert_usage(&rows).expect("insert");
        for chat in chats {
            assert_eq!(counts(&store, chat), (1, 1, 1), "{chat}");
        }

        // `a%b` would match `a_b` were the value a `LIKE` pattern.
        store.delete_usage_of_chat("a%b").expect("delete");
        assert_eq!(counts(&store, "a%b"), (0, 0, 0));
        assert_eq!(counts(&store, "a_b"), (1, 1, 1), "the percent is literal");

        // A quote in the value is a parameter, not SQL.
        store.delete_usage_of_chat("a'b").expect("delete");
        assert_eq!(counts(&store, "a'b"), (0, 0, 0));
        assert_eq!(counts(&store, "plain"), (1, 1, 1));
    }
}
