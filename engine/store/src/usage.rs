//! Card E35. The three usage tables: `usage_turn`, `tool_call` and
//! `limit_sample` (CONTRACTS-3.md section 9, rules 2 and 3, and
//! ARCHITECTURE.md section 21).
//!
//! The tables are derived: `pitwall_agent::usage::fold` makes the rows from
//! the events of a chat, and this file only writes and reads them. No row
//! holds content of a chat. An `Option` that is `None` is NULL in the table:
//! the agent did not report the value. It is never written as 0.

// The stubs do not use their arguments. Card E35 removes this line.
#![allow(unused_variables)]

use pitwall_core::not_built;

use crate::{Result, Store};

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

impl Store {
    /// Writes every row, in one transaction. A row whose primary key is in
    /// the table already is left as it is, and that is no error: the same
    /// rows written a second time change nothing (`INSERT OR IGNORE`).
    /// A number that does not fit an SQLite integer is `Corrupt`, and then
    /// no row is written.
    pub fn insert_usage(&self, rows: &UsageRows) -> Result<()> {
        not_built("E35")
    }

    /// Removes every row of the three tables with this `chat_id`, in one
    /// transaction. A chat with no row is no error. A limit sample of no
    /// chat stays.
    pub fn delete_usage_of_chat(&self, chat_id: &str) -> Result<()> {
        not_built("E35")
    }

    /// The `usage_turn` rows of a chat, in the order of `ts_ms`, then of
    /// `turn_id`, then of `model`.
    pub fn usage_turns_of(&self, chat_id: &str) -> Result<Vec<UsageTurnRow>> {
        not_built("E35")
    }

    /// The `tool_call` rows of a chat, in the order of `ts_ms`, then of
    /// `item_id`.
    pub fn tool_calls_of(&self, chat_id: &str) -> Result<Vec<ToolCallRow>> {
        not_built("E35")
    }

    /// The `limit_sample` rows of a chat, in the order of `ts_ms`, then of
    /// `window`, then of `source`.
    pub fn limit_samples_of(&self, chat_id: &str) -> Result<Vec<LimitSampleRow>> {
        not_built("E35")
    }
}
