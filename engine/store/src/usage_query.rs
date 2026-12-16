//! Card E47. The two reads of the usage dashboard: `usage_query` and
//! `limit_history` (CONTRACTS-6.md section 10), over the three usage tables
//! of `usage.rs` (CONTRACTS-3.md section 9).
//!
//! **Read only.** Nothing here writes a row. The tables hold no content of
//! a chat, and so does every answer.
//!
//! **Who calls.** The engine (`engine.rs`, the lead) calls the two methods
//! with the message of the client and sends the answer. A value of the
//! client that the contract does not allow is `StoreError::Invalid`, which
//! the engine answers as `INVALID_ARGUMENT`.
//!
//! **How.** Read the rows of the range with one `SELECT` (the index on
//! `ts_ms` finds them), then group and sum them in Rust. No SQL is built
//! from a value of the client: a value is always a parameter (`?1`).
//!
//! `local_time` is the lead's and is written. `standard_window` and the two
//! methods are card E47's. `codex_standard_window` is card E64's (part 5).

use std::collections::{BTreeMap, HashMap};

use prost::Message;
use rusqlite::params;

use bastion_core::limits::{HABIT_BUCKET_MS, HABIT_PAST_MS, LIMIT_REPORT_BYTES, USAGE_REPORT_BYTES, USAGE_ROWS_MAX};
use bastion_protocol::pb;

use crate::{Result, Store, StoreError};

/// The value of the key `WORKSPACE` for a tool call whose chat has no row
/// any more (10.1).
pub const UNKNOWN_WORKSPACE: &str = "unknown";

/// A moment in the time zone of a client.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct LocalTime {
    pub year: i64,
    /// 1 to 12.
    pub month: u32,
    /// 1 to 31.
    pub day: u32,
    /// 0 to 23.
    pub hour: u32,
    /// 1 (Monday) to 7 (Sunday).
    pub weekday: u32,
}

/// The date, the hour and the weekday of `ts_ms` (milliseconds since 1970
/// in UTC) for a clock that is `utc_offset_minutes` ahead of UTC (10.1:
/// one offset for the whole query). Pure, and it never fails.
///
/// The keys of 10.1 are made from it: `DAY` is `YYYY-MM-DD`
/// (`{year:04}-{month:02}-{day:02}`), `DAY_HOUR` is `YYYY-MM-DD HH`, `HOUR`
/// is `HH` (`00` to `23`), `WEEKDAY` is the one digit `1` to `7`.
pub fn local_time(ts_ms: u64, utc_offset_minutes: i32) -> LocalTime {
    let local_ms = i64::try_from(ts_ms)
        .unwrap_or(i64::MAX)
        .saturating_add(i64::from(utc_offset_minutes) * 60_000);
    let days = local_ms.div_euclid(86_400_000);
    let hour = (local_ms.rem_euclid(86_400_000) / 3_600_000) as u32;
    // The civil date of a day number (days since 1970-01-01), by the
    // algorithm of Howard Hinnant: years start in March, in eras of 400 years.
    let shifted = days + 719_468;
    let era = shifted.div_euclid(146_097);
    let day_of_era = shifted.rem_euclid(146_097);
    let year_of_era = (day_of_era - day_of_era / 1_460 + day_of_era / 36_524 - day_of_era / 146_096) / 365;
    let day_of_year = day_of_era - (365 * year_of_era + year_of_era / 4 - year_of_era / 100);
    let month_from_march = (5 * day_of_year + 2) / 153;
    let day = (day_of_year - (153 * month_from_march + 2) / 5 + 1) as u32;
    let month = if month_from_march < 10 {
        month_from_march + 3
    } else {
        month_from_march - 9
    } as u32;
    let year = year_of_era + era * 400 + i64::from(month <= 2);
    LocalTime {
        year,
        month,
        day,
        hour,
        // 1 January 1970 was a Thursday.
        weekday: ((days + 3).rem_euclid(7) + 1) as u32,
    }
}

/// The standard window of a native window name (the table of 10.2). Pure.
/// The native names are compared exactly, with their case. The rules,
/// tried in this order:
///
/// 1. `five_hour` and `Current session` give `session`.
/// 2. `seven_day` and `Current week (all models)` give `weekly_all`.
/// 3. `seven_day_<x>` with an `<x>` that is not empty gives `weekly_<x>`,
///    and `Current week (<X>)` with an `<X>` that is not empty gives
///    `weekly_<X>`; in both the part after `weekly_` is in lower case
///    (`str::to_lowercase`). So `seven_day_opus` gives `weekly_opus`, and
///    `Current week (Fable)` gives `weekly_fable`.
/// 4. Any other name is given back as it is: `Current week`, `seven_day_`,
///    `opus_daily`, an empty name.
pub fn standard_window(native: &str) -> String {
    // Part 5: the windows of Codex (card E64).
    if native.starts_with("codex:") {
        return codex_standard_window(native);
    }
    match native {
        "five_hour" | "Current session" => return "session".to_string(),
        "seven_day" | "Current week (all models)" => return "weekly_all".to_string(),
        _ => {}
    }
    if let Some(rest) = native.strip_prefix("seven_day_")
        && !rest.is_empty()
    {
        return format!("weekly_{}", rest.to_lowercase());
    }
    if let Some(inner) = native.strip_prefix("Current week (").and_then(|rest| rest.strip_suffix(')'))
        && !inner.is_empty()
    {
        return format!("weekly_{}", inner.to_lowercase());
    }
    native.to_string()
}

/// Card E64. The standard window of a native name of a Codex window
/// (CONTRACTS-5.md 12.2: the two rows that part 5 adds to the table of
/// CONTRACTS-6.md 10.2). Pure. `standard_window` calls it for every name
/// that starts with `codex:`, before its own rules.
///
/// `codex:primary:300` and `codex:secondary:300` give `session`;
/// `codex:primary:10080` and `codex:secondary:10080` give `weekly_all`. Any
/// other name is given back as it is: another slot (`codex:third:300`),
/// another length (`codex:primary:60`), no length (`codex:primary`), more
/// parts (`codex:primary:300:x`), a length with a sign or a space. The
/// names are compared exactly, with their case.
pub fn codex_standard_window(native: &str) -> String {
    match native {
        "codex:primary:300" | "codex:secondary:300" => "session".to_string(),
        "codex:primary:10080" | "codex:secondary:10080" => "weekly_all".to_string(),
        _ => native.to_string(),
    }
}

// ------------------------------------------------------------ the helpers

/// A bound of a range as a database integer. Above `i64::MAX` it is read
/// as `i64::MAX` (10.1).
fn clamp_i64(value: u64) -> i64 {
    i64::try_from(value).unwrap_or(i64::MAX)
}

/// `i64` from the database to `u64`. A negative value is not of the schema.
fn u64_of(value: i64, column: &str) -> Result<u64> {
    u64::try_from(value).map_err(|_| StoreError::Corrupt(format!("{column} does not fit: {value}")))
}

/// The same, for a value that can be NULL. `None` stays NULL, never 0.
fn opt_u64_of(value: Option<i64>, column: &str) -> Result<Option<u64>> {
    match value {
        Some(value) => Ok(Some(u64_of(value, column)?)),
        None => Ok(None),
    }
}

/// One key of `group_by` or of a filter. The key is checked once, and its
/// values are the values of the client.
struct Filter {
    key: pb::UsageKey,
    values: Vec<String>,
}

/// Keys specific to ended tool calls (10.1).
fn is_tool_key(key: pb::UsageKey) -> bool {
    use pb::UsageKey::*;
    matches!(
        key,
        Tool | Source | ToolItem | ToolTurn | ToolStatus | ToolApproval | ToolDurationReported
    )
}

/// The keys that only a row of `usage_turn` has.
fn is_turn_only(key: pb::UsageKey) -> bool {
    matches!(
        key,
        pb::UsageKey::Agent
            | pb::UsageKey::Account
            | pb::UsageKey::Model
            | pb::UsageKey::Organization
            | pb::UsageKey::Turn
            | pb::UsageKey::TurnStatus
            | pb::UsageKey::CostReported
            | pb::UsageKey::DurationReported
    )
}

/// A number of the wire that is a key of the schema, and not `UNSPECIFIED`.
fn key_of(value: i32) -> Result<pb::UsageKey> {
    match pb::UsageKey::try_from(value) {
        Ok(pb::UsageKey::Unspecified) | Err(_) => Err(StoreError::Invalid(format!("not a usage key: {value}"))),
        Ok(key) => Ok(key),
    }
}

/// The value of a time key of a moment, in the zone of the query. `None`
/// when the key is no time key.
fn time_value(key: pb::UsageKey, ts_ms: u64, utc_offset_minutes: i32) -> Option<String> {
    let at = local_time(ts_ms, utc_offset_minutes);
    Some(match key {
        pb::UsageKey::Day => format!("{:04}-{:02}-{:02}", at.year, at.month, at.day),
        pb::UsageKey::DayHour => format!("{:04}-{:02}-{:02} {:02}", at.year, at.month, at.day, at.hour),
        pb::UsageKey::Hour => format!("{:02}", at.hour),
        pb::UsageKey::Weekday => at.weekday.to_string(),
        _ => return None,
    })
}

// ---------------------------------------------------------- turns family

/// The columns of `usage_turn` that a query reads.
const TURN_COLUMNS: &str = "chat_id, turn_id, model, ts_ms, organization_id, workspace_id, agent, account, input_new, cache_read, \
     cache_write, output, reasoning, cost_reported_usd, duration_ms, status";

/// One row of `usage_turn`, as a query reads it. Only what the answer uses.
struct QTurn {
    chat_id: String,
    turn_id: String,
    model: String,
    ts_ms: u64,
    organization_id: String,
    workspace_id: String,
    agent: String,
    account: String,
    input_new: Option<u64>,
    cache_read: Option<u64>,
    cache_write: Option<u64>,
    output: Option<u64>,
    reasoning: Option<u64>,
    cost_reported_usd: Option<f64>,
    duration_ms: Option<u64>,
    status: String,
}

fn q_turn_of(row: &rusqlite::Row<'_>) -> Result<QTurn> {
    let ts_ms: i64 = row.get("ts_ms")?;
    let input_new: Option<i64> = row.get("input_new")?;
    let cache_read: Option<i64> = row.get("cache_read")?;
    let cache_write: Option<i64> = row.get("cache_write")?;
    let output: Option<i64> = row.get("output")?;
    let reasoning: Option<i64> = row.get("reasoning")?;
    let duration_ms: Option<i64> = row.get("duration_ms")?;
    Ok(QTurn {
        chat_id: row.get("chat_id")?,
        turn_id: row.get("turn_id")?,
        model: row.get("model")?,
        ts_ms: u64_of(ts_ms, "ts_ms")?,
        organization_id: row.get("organization_id")?,
        workspace_id: row.get("workspace_id")?,
        agent: row.get("agent")?,
        account: row.get("account")?,
        input_new: opt_u64_of(input_new, "input_new")?,
        cache_read: opt_u64_of(cache_read, "cache_read")?,
        cache_write: opt_u64_of(cache_write, "cache_write")?,
        output: opt_u64_of(output, "output")?,
        reasoning: opt_u64_of(reasoning, "reasoning")?,
        status: row.get("status")?,
        cost_reported_usd: row.get("cost_reported_usd")?,
        duration_ms: opt_u64_of(duration_ms, "duration_ms")?,
    })
}

/// The value of a key for a row of `usage_turn` (10.1).
fn turn_value(row: &QTurn, key: pb::UsageKey, utc_offset_minutes: i32) -> String {
    if let Some(value) = time_value(key, row.ts_ms, utc_offset_minutes) {
        return value;
    }
    match key {
        pb::UsageKey::Agent => row.agent.clone(),
        pb::UsageKey::Account => row.account.clone(),
        pb::UsageKey::Model => row.model.clone(),
        pb::UsageKey::Organization => row.organization_id.clone(),
        pb::UsageKey::Workspace => row.workspace_id.clone(),
        pb::UsageKey::Chat => row.chat_id.clone(),
        pb::UsageKey::Turn => format!("{}/{}", row.chat_id, row.turn_id),
        pb::UsageKey::TurnStatus => match row.status.as_str() {
            "completed" | "failed" | "interrupted" | "max_turns" => row.status.clone(),
            _ => "unknown".into(),
        },
        pb::UsageKey::CostReported => if row.cost_reported_usd.is_some() { "reported" } else { "missing" }.into(),
        pb::UsageKey::DurationReported => if row.duration_ms.is_some() { "reported" } else { "missing" }.into(),
        _ => String::new(),
    }
}

/// The sum of a token column over the rows of a group that reported it.
#[derive(Default)]
struct TokenSum {
    value: u64,
    reported: u64,
}

impl TokenSum {
    fn add(&mut self, value: Option<u64>) {
        if let Some(value) = value {
            self.value = self.value.saturating_add(value);
            self.reported += 1;
        }
    }

    fn sum(&self) -> Option<pb::UsageSum> {
        Some(pb::UsageSum {
            value: self.value,
            reported: self.reported,
        })
    }
}

/// One distinct turn of a group: its end, the highest duration it reported,
/// and the account and agent of its rows in the group.
struct TurnAgg {
    chat_id: String,
    end: u64,
    duration: Option<u64>,
    pairs: Vec<(String, String)>,
    shared: bool,
}

impl TurnAgg {
    /// The first moment of the turn: `end - duration`, and 0 below 0.
    fn start(&self) -> u64 {
        self.end.saturating_sub(self.duration.unwrap_or(0))
    }
}

/// One group of a query of turns.
struct TurnGroup {
    keys: Vec<String>,
    turns: HashMap<(String, String), TurnAgg>,
    input_new: TokenSum,
    cache_read: TokenSum,
    cache_write: TokenSum,
    output: TokenSum,
    reasoning: TokenSum,
    cost_reported_usd: f64,
    price_rows: u64,
    priced: u64,
}

impl TurnGroup {
    fn new(keys: Vec<String>) -> TurnGroup {
        TurnGroup {
            keys,
            turns: HashMap::new(),
            input_new: TokenSum::default(),
            cache_read: TokenSum::default(),
            cache_write: TokenSum::default(),
            output: TokenSum::default(),
            reasoning: TokenSum::default(),
            cost_reported_usd: 0.0,
            price_rows: 0,
            priced: 0,
        }
    }

    fn add(&mut self, row: &QTurn) {
        let key = (row.chat_id.clone(), row.turn_id.clone());
        let turn = self.turns.entry(key).or_insert_with(|| TurnAgg {
            chat_id: row.chat_id.clone(),
            end: row.ts_ms,
            duration: None,
            pairs: Vec::new(),
            shared: false,
        });
        turn.end = turn.end.max(row.ts_ms);
        if let Some(duration) = row.duration_ms {
            turn.duration = Some(turn.duration.map_or(duration, |current| current.max(duration)));
        }
        let pair = (row.account.clone(), row.agent.clone());
        if !turn.pairs.contains(&pair) {
            turn.pairs.push(pair);
        }
        self.input_new.add(row.input_new);
        self.cache_read.add(row.cache_read);
        self.cache_write.add(row.cache_write);
        self.output.add(row.output);
        self.reasoning.add(row.reasoning);
        self.price_rows += 1;
        if let Some(cost) = row.cost_reported_usd {
            self.priced += 1;
            self.cost_reported_usd += cost;
        }
    }

    fn row(&self, group_by: &[pb::UsageKey]) -> pb::UsageRow {
        let mut duration_ms = 0u64;
        let mut shared_turns = 0u64;
        for turn in self.turns.values() {
            duration_ms = duration_ms.saturating_add(turn.duration.unwrap_or(0));
            if turn.shared {
                shared_turns += 1;
            }
        }
        // With `TURN` in `group_by` the group holds one turn, and the row
        // names it.
        let (ts_ms, chat_id, turn_id) = if group_by.contains(&pb::UsageKey::Turn) {
            match self.turns.iter().next() {
                Some((key, turn)) => (turn.end, key.0.clone(), key.1.clone()),
                None => (0, String::new(), String::new()),
            }
        } else {
            (0, String::new(), String::new())
        };
        pb::UsageRow {
            keys: self.keys.clone(),
            turns: self.turns.len() as u64,
            input_new: self.input_new.sum(),
            cache_read: self.cache_read.sum(),
            cache_write: self.cache_write.sum(),
            output: self.output.sum(),
            reasoning: self.reasoning.sum(),
            cost_reported_usd: self.cost_reported_usd,
            duration_ms,
            calls: 0,
            failures: 0,
            output_bytes: 0,
            shared_turns,
            ts_ms,
            chat_id,
            turn_id,
        }
    }
}

/// One row of `usage_turn` that an overlap of `shared_turns` uses.
struct Span {
    chat_id: String,
    start: u64,
    end: u64,
}

/// The rows of one account and agent, sorted by start, so that one turn is
/// answered with one binary search and not with a look at every row: turns
/// one after the other on one account would else cost the square of their
/// number, under the lock of the store.
struct Spans {
    spans: Vec<Span>,
    /// For each `i`, what the spans `0..=i` reach.
    reach: Vec<Reach>,
}

/// What some first spans reach. The highest end of the spans of every chat
/// but one is `top`'s end when that chat is another one, and `other` when
/// it is the chat of `top`.
#[derive(Clone, Copy)]
struct Reach {
    /// The span with the highest end.
    top: usize,
    /// The highest end of a span whose chat is not the chat of `top`.
    other: Option<u64>,
}

impl Spans {
    fn new(mut spans: Vec<Span>) -> Spans {
        spans.sort_unstable_by_key(|span| span.start);
        let mut reach: Vec<Reach> = Vec::with_capacity(spans.len());
        let mut at = Reach { top: 0, other: None };
        for (i, span) in spans.iter().enumerate() {
            let top = &spans[at.top];
            if span.chat_id == top.chat_id {
                if span.end > top.end {
                    at.top = i;
                }
            } else if span.end > top.end {
                at = Reach {
                    top: i,
                    other: Some(top.end),
                };
            } else {
                at.other = Some(at.other.map_or(span.end, |other| other.max(span.end)));
            }
            reach.push(at);
        }
        Spans { spans, reach }
    }

    /// Whether a span of a chat other than `chat_id` has a moment in common
    /// with `start..=end`: `span.start <= end` and `start <= span.end`.
    fn meets_other_chat(&self, chat_id: &str, start: u64, end: u64) -> bool {
        let before = self.spans.partition_point(|span| span.start <= end);
        let Some(at) = before.checked_sub(1).map(|i| self.reach[i]) else {
            return false;
        };
        let top = &self.spans[at.top];
        let highest = if top.chat_id != chat_id { Some(top.end) } else { at.other };
        highest.is_some_and(|highest| start <= highest)
    }
}

/// The rows of `usage_turn` that a query can meet, by account and agent.
type SharedIndex = HashMap<(String, String), Spans>;

/// Whether a turn of a group is shared: a row of another chat on the same
/// account and agent has a moment in common with `[end - duration, end]`
/// (10.1). The row is looked for in the whole table.
fn turn_is_shared(index: &SharedIndex, turn: &TurnAgg) -> bool {
    turn.pairs.iter().any(|pair| {
        index
            .get(pair)
            .is_some_and(|spans| spans.meets_other_chat(&turn.chat_id, turn.start(), turn.end))
    })
}

// ---------------------------------------------------------- tools family

/// One row of `tool_call` with the workspace of its chat (NULL when the
/// chat has no row any more).
struct QTool {
    chat_id: String,
    turn_id: String,
    item_id: String,
    approval: Option<String>,
    ts_ms: u64,
    tool: String,
    source: String,
    duration_ms: Option<u64>,
    status: String,
    output_bytes: u64,
    workspace_id: Option<String>,
}

fn q_tool_of(row: &rusqlite::Row<'_>) -> Result<QTool> {
    let ts_ms: i64 = row.get("ts_ms")?;
    let duration_ms: Option<i64> = row.get("duration_ms")?;
    let output_bytes: i64 = row.get("output_bytes")?;
    Ok(QTool {
        turn_id: row.get("turn_id")?,
        item_id: row.get("item_id")?,
        approval: row.get("approval")?,
        chat_id: row.get("chat_id")?,
        ts_ms: u64_of(ts_ms, "ts_ms")?,
        tool: row.get("tool")?,
        source: row.get("source")?,
        duration_ms: opt_u64_of(duration_ms, "duration_ms")?,
        status: row.get("status")?,
        output_bytes: u64_of(output_bytes, "output_bytes")?,
        workspace_id: row.get("workspace_id")?,
    })
}

/// The value of a key for a row of `tool_call` (10.1).
fn tool_value(row: &QTool, key: pb::UsageKey, utc_offset_minutes: i32) -> String {
    if let Some(value) = time_value(key, row.ts_ms, utc_offset_minutes) {
        return value;
    }
    match key {
        pb::UsageKey::Tool => row.tool.clone(),
        pb::UsageKey::Source => row.source.clone(),
        pb::UsageKey::ToolItem => row.item_id.clone(),
        pb::UsageKey::ToolTurn => row.turn_id.clone(),
        pb::UsageKey::ToolDurationReported => if row.duration_ms.is_some() { "reported" } else { "missing" }.into(),
        pb::UsageKey::ToolStatus => match row.status.as_str() {
            status @ ("completed" | "failed" | "declined" | "cancelled") => status,
            _ => "unknown",
        }
        .into(),
        pb::UsageKey::ToolApproval => match row.approval.as_deref() {
            None => "none",
            Some(answer @ ("allow_once" | "deny" | "expired" | "cancelled")) => answer,
            Some(_) => "unknown",
        }
        .into(),
        pb::UsageKey::Workspace => row.workspace_id.clone().unwrap_or_else(|| UNKNOWN_WORKSPACE.to_string()),
        pb::UsageKey::Chat => row.chat_id.clone(),
        _ => String::new(),
    }
}

// --------------------------------------------------------- limit_history

/// The columns of `limit_sample` that a history reads.
const SAMPLE_COLUMNS: &str = "ts_ms, account, agent, \"window\", used_percent, resets_at_ms, status, source, \"trigger\", chat_id, turn_id";

/// One row of `limit_sample`, as a history reads it.
struct QSamp {
    ts_ms: u64,
    account: String,
    agent: String,
    window: String,
    used_percent: Option<f64>,
    resets_at_ms: Option<u64>,
    status: String,
    source: String,
    trigger: String,
    chat_id: Option<String>,
    turn_id: Option<String>,
}

fn q_sample_of(row: &rusqlite::Row<'_>) -> Result<QSamp> {
    let ts_ms: i64 = row.get("ts_ms")?;
    let resets_at_ms: Option<i64> = row.get("resets_at_ms")?;
    Ok(QSamp {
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

/// The key of the bucket of a row: account, agent, window and bucket (10.2).
#[derive(PartialEq, Eq, Hash)]
struct BucketKey {
    account: String,
    agent: String,
    window: String,
    slot: u64,
}

/// Keeps the newest sample of each window of each account and agent in each
/// bucket; of several at the newest moment, the one whose source is last as
/// bytes.
fn bucket(data: &mut Vec<QSamp>, bucket_ms: u64) {
    let mut best: HashMap<BucketKey, QSamp> = HashMap::new();
    for row in data.drain(..) {
        let key = BucketKey {
            account: row.account.clone(),
            agent: row.agent.clone(),
            window: row.window.clone(),
            slot: row.ts_ms / bucket_ms,
        };
        let replace = match best.get(&key) {
            Some(current) => (row.ts_ms, &row.source) > (current.ts_ms, &current.source),
            None => true,
        };
        if replace {
            best.insert(key, row);
        }
    }
    data.extend(best.into_values());
}

/// One sample of the answer of a history.
fn sample_row(row: &QSamp) -> pb::LimitSample {
    pb::LimitSample {
        ts_ms: row.ts_ms,
        account: row.account.clone(),
        agent: row.agent.clone(),
        window: row.window.clone(),
        used_percent: row.used_percent,
        resets_at_ms: row.resets_at_ms.unwrap_or(0),
        status: row.status.clone(),
        source: row.source.clone(),
        trigger: row.trigger.clone(),
        standard_window: standard_window(&row.window),
        chat_id: row.chat_id.clone().unwrap_or_default(),
        turn_id: row.turn_id.clone().unwrap_or_default(),
    }
}

/// The first rows that fit `USAGE_ROWS_MAX` and `USAGE_REPORT_BYTES`. The
/// first row is always taken (10.1).
fn cut_rows(rows: Vec<pb::UsageRow>) -> pb::UsageReport {
    let mut out: Vec<pb::UsageRow> = Vec::new();
    let mut bytes = 0usize;
    let mut cut = false;
    for row in rows {
        let len = row.encoded_len();
        if out.len() >= USAGE_ROWS_MAX || (!out.is_empty() && bytes + len > USAGE_REPORT_BYTES) {
            cut = true;
            break;
        }
        bytes += len;
        out.push(row);
    }
    pb::UsageReport {
        rows: out,
        cut,
        ..Default::default()
    }
}

fn add_day_coverage(report: &mut pb::UsageReport, groups: &BTreeMap<Vec<String>, TurnGroup>) {
    report.day_coverage = groups
        .values()
        .take(report.rows.len())
        .map(|group| pb::UsageDayCoverage {
            day: group.keys[0].clone(),
            rows: group.price_rows,
            reported: group.priced,
            timed_turns: group.turns.values().filter(|turn| turn.duration.is_some()).count() as u64,
        })
        .collect();
    if report.encoded_len() > USAGE_REPORT_BYTES {
        report.day_coverage.clear();
    }
}

impl Store {
    /// Completed calls across this Mac's retained non-Chief workspaces.
    /// Anchor buckets at the start of the requested history, not at a wall-clock boundary.
    pub fn habit_activity(&self, checked_ms: u64) -> Result<Vec<u64>> {
        if checked_ms < HABIT_PAST_MS || i64::try_from(checked_ms).is_err() {
            return Err(StoreError::Invalid("Invalid habit activity interval".into()));
        }
        let mut statement = self.conn().prepare(
            "SELECT (a.ts_ms - ?1) / ?3 AS bucket, COUNT(*)
             FROM tool_call a JOIN chat h ON h.chat_id = a.chat_id
             JOIN workspace s ON s.workspace_id = h.workspace_id
             JOIN project p ON p.project_id = s.project_id
             WHERE a.ts_ms >= ?1 AND a.ts_ms < ?2 AND a.ts_ms >= s.created_ms
               AND a.status = 'completed' AND p.chief = 0 AND s.state IN (?4, ?5)
               AND s.moved_ms = 0 AND s.moved_to_host_id = '' AND s.move_id = ''
             GROUP BY bucket",
        )?;
        let mut rows = statement.query(params![
            clamp_i64(checked_ms - HABIT_PAST_MS),
            clamp_i64(checked_ms),
            clamp_i64(HABIT_BUCKET_MS),
            pb::WorkspaceState::Ready as i32,
            pb::WorkspaceState::Archived as i32,
        ])?;
        let mut calls = vec![0; (HABIT_PAST_MS / HABIT_BUCKET_MS) as usize];
        while let Some(row) = rows.next()? {
            let count = usize::try_from(row.get::<_, i64>(0)?)
                .ok()
                .and_then(|index| calls.get_mut(index))
                .ok_or_else(|| StoreError::Corrupt("Invalid habit activity bucket".into()))?;
            *count = u64_of(row.get(1)?, "calls")?;
        }
        Ok(calls)
    }

    /// One project, its retained workspaces and its activity in [from_ms, to_ms).
    /// Keep the identity check and the counts in one snapshot. A turn may have
    /// several model rows, while a call has no workspace of its own.
    pub fn habit_report(&self, project_id: &str, project_created_ms: u64, from_ms: u64, to_ms: u64) -> Result<pb::HabitRun> {
        if from_ms >= to_ms || i64::try_from(to_ms).is_err() {
            return Err(StoreError::Invalid("Invalid habit report interval".into()));
        }
        let mut statement = self.conn().prepare(
            "WITH spaces AS (
                 SELECT workspace_id, created_ms FROM workspace
                 WHERE project_id = ?1 AND state IN (?2, ?3)
                   AND moved_ms = 0 AND moved_to_host_id = '' AND move_id = ''
             ), turns AS (
                 SELECT u.chat_id, u.turn_id, MAX(u.status = 'failed') AS failed
                 FROM usage_turn u JOIN spaces s ON s.workspace_id = u.workspace_id
                 WHERE u.ts_ms >= ?4 AND u.ts_ms < ?5 AND u.ts_ms >= s.created_ms
                 GROUP BY u.chat_id, u.turn_id
             )
             SELECT p.created_ms, p.chief, (SELECT COUNT(*) FROM spaces),
                    t.chats, t.turns, t.failed_turns, c.calls, c.failed_calls
             FROM project p
             CROSS JOIN (
                 SELECT COUNT(DISTINCT chat_id) AS chats, COUNT(*) AS turns,
                        COUNT(*) FILTER (WHERE failed) AS failed_turns
                 FROM turns
             ) t
             CROSS JOIN (
                 SELECT COUNT(*) AS calls, COUNT(*) FILTER (WHERE a.status = 'failed') AS failed_calls
                 FROM tool_call a JOIN chat h ON h.chat_id = a.chat_id
                 JOIN spaces s ON s.workspace_id = h.workspace_id
                 WHERE a.ts_ms >= ?4 AND a.ts_ms < ?5 AND a.ts_ms >= s.created_ms
             ) c
             WHERE p.project_id = ?1",
        )?;
        let mut rows = statement.query(params![
            project_id,
            pb::WorkspaceState::Ready as i32,
            pb::WorkspaceState::Archived as i32,
            clamp_i64(from_ms),
            clamp_i64(to_ms),
        ])?;
        let row = rows.next()?.ok_or_else(|| StoreError::NotFound("habit project".into()))?;
        if u64_of(row.get(0)?, "created_ms")? != project_created_ms || row.get::<_, bool>(1)? {
            return Err(StoreError::Refused("The habit project is unavailable".into()));
        }
        Ok(pb::HabitRun {
            from_ms,
            to_ms,
            workspaces: u64_of(row.get(2)?, "workspaces")?,
            chats: u64_of(row.get(3)?, "chats")?,
            turns: u64_of(row.get(4)?, "turns")?,
            failed_turns: u64_of(row.get(5)?, "failed_turns")?,
            calls: u64_of(row.get(6)?, "calls")?,
            failed_calls: u64_of(row.get(7)?, "failed_calls")?,
            ..Default::default()
        })
    }

    /// The rows of `usage_turn` of the whole table that end at or after
    /// `from`, grouped by account and agent, for `shared_turns`. One
    /// statement, whatever the number of turns of the answer. A row that
    /// ends before the start of every turn meets none of them, so `from`
    /// (the earliest start) leaves out only rows that cannot count.
    fn shared_spans(&self, from: u64) -> Result<SharedIndex> {
        let sql = "SELECT chat_id, ts_ms, account, agent, duration_ms FROM usage_turn WHERE ts_ms >= ?1";
        let mut statement = self.conn().prepare(sql)?;
        let mut rows = statement.query(params![clamp_i64(from)])?;
        let mut index: HashMap<(String, String), Vec<Span>> = HashMap::new();
        while let Some(row) = rows.next()? {
            let ts_ms: i64 = row.get("ts_ms")?;
            let duration_ms: Option<i64> = row.get("duration_ms")?;
            let chat_id: String = row.get("chat_id")?;
            let account: String = row.get("account")?;
            let agent: String = row.get("agent")?;
            let ts_ms = u64_of(ts_ms, "ts_ms")?;
            let duration_ms = opt_u64_of(duration_ms, "duration_ms")?;
            index.entry((account, agent)).or_default().push(Span {
                chat_id,
                start: ts_ms.saturating_sub(duration_ms.unwrap_or(0)),
                end: ts_ms,
            });
        }
        Ok(index.into_iter().map(|(pair, spans)| (pair, Spans::new(spans))).collect())
    }

    /// A query of the family turns.
    fn usage_query_turns(
        &self,
        group_by: &[pb::UsageKey],
        filters: &[Filter],
        utc_offset_minutes: i32,
        from: i64,
        to: i64,
    ) -> Result<pb::UsageReport> {
        let sql = format!(
            "SELECT {TURN_COLUMNS} FROM usage_turn WHERE ts_ms >= ?1 AND ts_ms < ?2 \
             ORDER BY ts_ms, chat_id, turn_id, model"
        );
        let mut statement = self.conn().prepare(&sql)?;
        let data: Vec<QTurn> = statement.query_and_then(params![from, to], q_turn_of)?.collect::<Result<_>>()?;

        let mut groups: BTreeMap<Vec<String>, TurnGroup> = BTreeMap::new();
        let mut models = BTreeMap::new();
        for row in &data {
            let passes = filters.iter().all(|filter| {
                let value = turn_value(row, filter.key, utc_offset_minutes);
                filter.values.iter().any(|wanted| wanted == &value)
            });
            if !passes {
                continue;
            }
            // usage_turn has one row per (chat, turn, model). Borrow its names
            // and stop collecting as soon as the complete list cannot fit.
            if group_by == [pb::UsageKey::Workspace] && models.len() <= USAGE_ROWS_MAX {
                *models.entry((&row.workspace_id, &row.model)).or_insert(0_u64) += 1;
            }
            let keys: Vec<String> = group_by.iter().map(|key| turn_value(row, *key, utc_offset_minutes)).collect();
            groups.entry(keys.clone()).or_insert_with(|| TurnGroup::new(keys)).add(row);
        }

        let earliest = groups.values().flat_map(|group| group.turns.values()).map(TurnAgg::start).min();
        if let Some(earliest) = earliest {
            let index = self.shared_spans(earliest)?;
            for group in groups.values_mut() {
                for turn in group.turns.values_mut() {
                    if !turn.shared {
                        turn.shared = turn_is_shared(&index, turn);
                    }
                }
            }
        }

        let rows: Vec<pb::UsageRow> = groups.values().map(|group| group.row(group_by)).collect();
        let mut report = cut_rows(rows);
        if group_by == [pb::UsageKey::Day] {
            add_day_coverage(&mut report, &groups);
        }
        if matches!(group_by, [pb::UsageKey::Model | pb::UsageKey::Workspace]) {
            // Coverage is optional and must never displace a returned row.
            report.price_coverage = groups
                .values()
                .take(report.rows.len())
                .map(|group| pb::UsagePriceCoverage {
                    key: group.keys[0].clone(),
                    rows: group.price_rows,
                    reported: group.priced,
                })
                .collect();
            if report.encoded_len() > USAGE_REPORT_BYTES {
                report.price_coverage.clear();
            }
        }
        if !report.cut && !report.price_coverage.is_empty() && models.len() <= USAGE_ROWS_MAX {
            let mut remaining = USAGE_REPORT_BYTES.saturating_sub(report.encoded_len());
            for ((workspace, model), turns) in models {
                // Check the strings before allocating. Count framing once below.
                let Some(left) = remaining.checked_sub(workspace.len()).and_then(|n| n.checked_sub(model.len())) else {
                    report.workspace_models.clear();
                    break;
                };
                remaining = left;
                report.workspace_models.push(pb::UsageWorkspaceModel {
                    workspace_id: workspace.clone(),
                    model: model.clone(),
                    turns,
                });
            }
            if report.encoded_len() > USAGE_REPORT_BYTES {
                report.workspace_models.clear();
            }
        }
        Ok(report)
    }

    /// A query of the family tools.
    fn usage_query_tools(
        &self,
        group_by: &[pb::UsageKey],
        filters: &[Filter],
        utc_offset_minutes: i32,
        from: i64,
        to: i64,
    ) -> Result<pb::UsageReport> {
        let sql = "SELECT t.chat_id, t.turn_id, t.item_id, t.approval, t.ts_ms, t.tool, t.source, t.duration_ms, t.status, t.output_bytes, \
                   c.workspace_id FROM tool_call t LEFT JOIN chat c ON c.chat_id = t.chat_id \
                   WHERE t.ts_ms >= ?1 AND t.ts_ms < ?2 ORDER BY t.ts_ms, t.chat_id, t.item_id";
        let mut statement = self.conn().prepare(sql)?;
        let data = statement.query_and_then(params![from, to], q_tool_of)?;
        // Item IDs are unique only inside one chat. Never attach a time
        // or a turn to a group that could contain more than one call.
        let single = group_by.contains(&pb::UsageKey::Chat) && group_by.contains(&pb::UsageKey::ToolItem);
        let mut groups: BTreeMap<Vec<String>, pb::UsageRow> = BTreeMap::new();
        for row in data {
            let row = row?;
            if !filters
                .iter()
                .all(|filter| filter.values.contains(&tool_value(&row, filter.key, utc_offset_minutes)))
            {
                continue;
            }
            let keys = group_by.iter().map(|key| tool_value(&row, *key, utc_offset_minutes)).collect();
            let group = groups.entry(keys).or_default();
            group.calls += 1;
            group.failures += u64::from(row.status == "failed");
            if let Some(duration) = row.duration_ms {
                group.duration_ms = group.duration_ms.saturating_add(duration);
            }
            group.output_bytes = group.output_bytes.saturating_add(row.output_bytes);
            if single {
                group.ts_ms = row.ts_ms;
                group.chat_id = row.chat_id;
                group.turn_id = row.turn_id;
            }
        }
        let rows = groups.into_iter().map(|(keys, row)| pb::UsageRow { keys, ..row }).collect();
        Ok(cut_rows(rows))
    }

    /// `usage_query` (10.1): sums of the usage rows of a time range, in
    /// groups.
    ///
    /// # What is refused (`StoreError::Invalid`), before any read
    ///
    /// - A number in `query.group_by`, or the `key` of an entry of
    ///   `query.filter`, that is no value of `pb::UsageKey`, or that is
    ///   `USAGE_KEY_UNSPECIFIED`.
    /// - A query of the family tools (below) with one of the keys `AGENT`,
    ///   `ACCOUNT`, `MODEL`, `ORGANIZATION`, `TURN`, `TURN_STATUS`,
    ///   `COST_REPORTED` or `DURATION_REPORTED` in `group_by` or in a
    ///   filter.
    ///
    /// # The family of the query
    ///
    /// **Tools** when any group or filter key belongs only to tools
    /// (see `is_tool_key`). Else **turns**. A query of turns reads the
    /// table `usage_turn` only, a query of tools the table `tool_call`
    /// (and `chat`, for the workspace).
    ///
    /// # The rows
    ///
    /// The rows of the table with `query.from_ms <= ts_ms < query.to_ms`.
    /// A bound above `i64::MAX` is read as `i64::MAX`. `from_ms` at or
    /// above `to_ms` gives no row, and is no error.
    ///
    /// # The value of a key, for one row
    ///
    /// - `DAY`, `DAY_HOUR`, `HOUR`, `WEEKDAY`: from
    ///   `local_time(ts_ms of the row, query.utc_offset_minutes)`, in the
    ///   formats that `local_time` names: `2026-11-12`, `2026-11-12 09`,
    ///   `09`, `4`.
    /// - A row of `usage_turn`: `AGENT` is `agent`, `ACCOUNT` is `account`,
    ///   `MODEL` is `model`, `ORGANIZATION` is `organization_id`,
    ///   `WORKSPACE` is `workspace_id`, `CHAT` is `chat_id`, `TURN` is
    ///   `<chat_id>/<turn_id>`.
    /// - A row of `tool_call`: `TOOL` is `tool`, `SOURCE` is `source`,
    ///   `CHAT` is `chat_id`, `WORKSPACE` is the `workspace_id` of the row
    ///   of the table `chat` with that `chat_id`, and `UNKNOWN_WORKSPACE`
    ///   when the chat has no row. `TOOL_ITEM` and `TOOL_TURN` are the raw
    ///   IDs within a chat. `TOOL_STATUS` and `TOOL_APPROVAL` are the
    ///   recognized outcomes. `TOOL_DURATION_REPORTED` distinguishes a
    ///   missing duration from a reported one, including zero.
    ///
    /// # Filters
    ///
    /// A row passes when, for **each** entry of `query.filter`, the value
    /// of the row for the key of the entry equals one of its `values`
    /// (and between the entries, or inside one). An entry with no value
    /// lets no row pass. No filter: every row passes.
    ///
    /// # Groups
    ///
    /// The rows that pass are put in groups by their values for the keys
    /// of `group_by`, in its order: those values are `keys` of the answer
    /// row. An empty `group_by` gives one group with no key, and no row at
    /// all when no row passes.
    ///
    /// # A row of the answer, family turns
    ///
    /// A **turn** is one `(chat_id, turn_id)`. The table has one row for
    /// each model of a turn, so one turn can have several rows in a group.
    ///
    /// - `turns`: how many distinct turns the group has.
    /// - `duration_ms`: for each distinct turn of the group, the highest
    ///   `duration_ms` of its rows in the group that is not NULL (0 when
    ///   all are NULL), counted one time; the sum of those.
    /// - `input_new`, `cache_read`, `cache_write`, `output`, `reasoning`:
    ///   each is set (`Some`), with `value` the sum of the column over the
    ///   rows where it is not NULL, and `reported` the count of those
    ///   rows. All NULL: `value` 0 and `reported` 0.
    /// - `cost_reported_usd`: the sum of the column over the rows where it
    ///   is not NULL, added in the order `ts_ms`, `chat_id`, `turn_id`,
    ///   `model`.
    /// - `shared_turns`: how many distinct turns of the group are
    ///   **shared**. The time of a turn is from `end - duration` to `end`,
    ///   both included: `end` is the highest `ts_ms` of its rows in the
    ///   group, and `duration` the highest `duration_ms` of its rows in
    ///   the group that is not NULL (0 when all are NULL). A start below 0
    ///   is 0. A turn is shared when the table `usage_turn` holds a row of
    ///   **another** `chat_id` (a second turn of the same chat does not
    ///   count), with the `account` and the `agent` of one of its rows in
    ///   the group, whose time (`ts_ms - duration_ms` to `ts_ms`, NULL as
    ///   0) has a moment in common with it:
    ///   `other.start <= turn.end` and `turn.start <= other.end`. The
    ///   other row is looked for in the whole table: the range and the
    ///   filters of the query do not apply to it.
    /// - `ts_ms`, `chat_id`, `turn_id`: only when `group_by` holds `TURN`:
    ///   the highest `ts_ms` of the rows of the group (the end of the
    ///   turn), and the chat and the turn. Else 0 and empty.
    /// - `calls`, `failures`, `output_bytes`: 0.
    ///
    /// # A row of the answer, family tools
    ///
    /// - `calls`: the count of the rows of the group. `failures`: those
    ///   whose `status` is `failed`. `duration_ms`: the sum of the column
    ///   over the rows where it is not NULL. `output_bytes`: the sum of
    ///   the column.
    /// - `turns` and `shared_turns` are 0, the five sums of tokens are not
    ///   set (`None`), `cost_reported_usd` is 0. Only grouping by both
    ///   `CHAT` and `TOOL_ITEM` gives the call end in `ts_ms` and sets
    ///   `chat_id` and `turn_id`. Else zero and empty.
    ///
    /// # The order and the cut
    ///
    /// The rows of the answer are sorted by `keys`, compared one key after
    /// the other as bytes (the order of `Vec<String>`). `rows` holds the
    /// first ones: at most `USAGE_ROWS_MAX`, and as long as the sum of
    /// `prost::Message::encoded_len` of the rows stays at or below
    /// `USAGE_REPORT_BYTES`. The first row is always taken. `cut` is true
    /// when a row was left out.
    ///
    /// A sum that does not fit a `u64` stays at `u64::MAX`
    /// (`saturating_add`).
    ///
    /// A number of a row that was read and that does not fit (a negative
    /// `duration_ms`, count of tokens or `output_bytes`) is
    /// `StoreError::Corrupt`. (A negative `ts_ms` is below every range: its
    /// row is never read.)
    pub fn usage_query(&self, query: &pb::UsageQuery) -> Result<pb::UsageReport> {
        let group_by: Vec<pb::UsageKey> = query.group_by.iter().map(|value| key_of(*value)).collect::<Result<_>>()?;
        let filters: Vec<Filter> = query
            .filter
            .iter()
            .map(|filter| {
                Ok(Filter {
                    key: key_of(filter.key)?,
                    values: filter.values.clone(),
                })
            })
            .collect::<Result<_>>()?;

        let tools = group_by.iter().any(|key| is_tool_key(*key)) || filters.iter().any(|filter| is_tool_key(filter.key));
        if tools {
            for key in group_by.iter().chain(filters.iter().map(|filter| &filter.key)) {
                if is_turn_only(*key) {
                    return Err(StoreError::Invalid(format!("a query of tools has no key {key:?}")));
                }
            }
        }

        let from = clamp_i64(query.from_ms);
        let to = clamp_i64(query.to_ms);
        if from >= to {
            return Ok(pb::UsageReport::default());
        }
        if tools {
            self.usage_query_tools(&group_by, &filters, query.utc_offset_minutes, from, to)
        } else {
            self.usage_query_turns(&group_by, &filters, query.utc_offset_minutes, from, to)
        }
    }

    /// `limit_history` (10.2): the limit samples of a time range, oldest
    /// first.
    ///
    /// 1. **The rows** of `limit_sample` with
    ///    `query.from_ms <= ts_ms < query.to_ms` (a bound above `i64::MAX`
    ///    is read as `i64::MAX`), and, when `query.account` is not empty,
    ///    with exactly that `account`.
    /// 2. **Buckets**, when `query.bucket_ms` is above 0: the bucket of a
    ///    row is `ts_ms / bucket_ms` (whole division). Of the rows with the
    ///    same `account`, `agent`, `window` and bucket, only the one with
    ///    the highest `ts_ms` stays; of several with that `ts_ms`, the one
    ///    whose `source` is last in byte order.
    /// 3. **The order**: `ts_ms`, then `account`, `agent`, `window` and
    ///    `source`, each as bytes.
    /// 4. **One sample** of the answer has the columns of its row:
    ///    `window` is the native name, `standard_window` is
    ///    `standard_window(window)`; `used_percent` is not set when the
    ///    column is NULL; `resets_at_ms` is 0 when it is NULL; `chat_id`
    ///    and `turn_id` are empty when they are NULL.
    /// 5. **The cut.** The samples are taken from the first, one `ts_ms`
    ///    after the other: all samples of a `ts_ms` are taken when the sum
    ///    of `prost::Message::encoded_len` of the samples taken so far plus
    ///    theirs stays at or below `LIMIT_REPORT_BYTES`; else none of them
    ///    is taken, the reading ends, and `cut` is true. The samples of the
    ///    first `ts_ms` are always taken. So an answer never ends inside
    ///    one `ts_ms`, and the client asks again with `from_ms` = the last
    ///    `ts_ms` plus 1.
    ///
    /// A number of a row that was read and that does not fit (a negative
    /// `resets_at_ms`) is `StoreError::Corrupt`.
    pub fn limit_history(&self, query: &pb::LimitHistory) -> Result<pb::LimitSamples> {
        let from = clamp_i64(query.from_ms);
        let to = clamp_i64(query.to_ms);
        if from >= to {
            return Ok(pb::LimitSamples::default());
        }

        let sql = format!(
            "SELECT {SAMPLE_COLUMNS} FROM limit_sample WHERE ts_ms >= ?1 AND ts_ms < ?2 \
             AND (?3 = '' OR account = ?3)"
        );
        let mut statement = self.conn().prepare(&sql)?;
        let mut data: Vec<QSamp> = statement
            .query_and_then(params![from, to, query.account], q_sample_of)?
            .collect::<Result<_>>()?;

        if query.bucket_ms > 0 {
            bucket(&mut data, query.bucket_ms);
        }
        data.sort_by(|a, b| {
            a.ts_ms
                .cmp(&b.ts_ms)
                .then_with(|| a.account.cmp(&b.account))
                .then_with(|| a.agent.cmp(&b.agent))
                .then_with(|| a.window.cmp(&b.window))
                .then_with(|| a.source.cmp(&b.source))
        });

        let mut samples: Vec<pb::LimitSample> = Vec::new();
        let mut bytes = 0usize;
        let mut cut = false;
        let mut index = 0;
        while index < data.len() {
            let ts_ms = data[index].ts_ms;
            let mut end = index;
            while end < data.len() && data[end].ts_ms == ts_ms {
                end += 1;
            }
            let group: Vec<pb::LimitSample> = data[index..end].iter().map(sample_row).collect();
            let group_bytes: usize = group.iter().map(|sample| sample.encoded_len()).sum();
            if !samples.is_empty() && bytes + group_bytes > LIMIT_REPORT_BYTES {
                cut = true;
                break;
            }
            bytes += group_bytes;
            samples.extend(group);
            index = end;
        }
        Ok(pb::LimitSamples { samples, cut })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::usage::{LimitSampleRow, ToolCallRow, UsageRows, UsageTurnRow};

    /// Thursday 12 November 2026, 09:30:00 UTC.
    const T: u64 = 1_794_475_800_000;
    const MINUTE: u64 = 60_000;

    /// The lead's: the clock of the keys of 10.1.
    #[test]
    fn p60_local_time_gives_the_date_the_hour_and_the_weekday() {
        let at = |ts_ms, offset| {
            let t = local_time(ts_ms, offset);
            (t.year, t.month, t.day, t.hour, t.weekday)
        };
        // The first moment: Thursday 1 January 1970.
        assert_eq!(at(0, 0), (1970, 1, 1, 0, 4));
        // One hour west of it is the day before, a Wednesday.
        assert_eq!(at(0, -60), (1969, 12, 31, 23, 3));
        // 12 November 2026, 09:30 UTC, a Thursday.
        let nov_12 = 1_794_475_800_000;
        assert_eq!(at(nov_12, 0), (2026, 11, 12, 9, 4));
        assert_eq!(at(nov_12, 60), (2026, 11, 12, 10, 4));
        // 15 hours ahead it is the next day.
        assert_eq!(at(nov_12, 15 * 60), (2026, 11, 13, 0, 5));
        // Half-hour zones: 09:30 UTC is 15:00 in India.
        assert_eq!(at(nov_12, 330), (2026, 11, 12, 15, 4));
        // 29 February of a leap year, and the day after: a Thursday and a Friday.
        let feb_29_2024 = 1_709_164_800_000;
        assert_eq!(at(feb_29_2024, 0), (2024, 2, 29, 0, 4));
        assert_eq!(at(feb_29_2024 + 86_400_000, 0), (2024, 3, 1, 0, 5));
        // 2000 was a leap year, 2100 is not: 1 March 2100 follows 28 February.
        let feb_28_2100 = 4_107_456_000_000;
        assert_eq!(at(feb_28_2100, 0), (2100, 2, 28, 0, 7));
        assert_eq!(at(feb_28_2100 + 86_400_000, 0), (2100, 3, 1, 0, 1));
        // The last second of a year, and a Monday.
        assert_eq!(at(1_798_761_599_000, 0), (2026, 12, 31, 23, 4));
        assert_eq!(at(1_794_182_400_000, 0), (2026, 11, 9, 0, 1));
        // A value above the range of the database does not panic.
        let _ = local_time(u64::MAX, i32::MAX);
        let _ = local_time(0, i32::MIN);
    }

    fn turn_row(chat_id: &str, turn_id: &str, ts_ms: u64) -> UsageTurnRow {
        UsageTurnRow {
            chat_id: chat_id.into(),
            turn_id: turn_id.into(),
            model: "fable".into(),
            ts_ms,
            organization_id: "org-1".into(),
            workspace_id: "ws-1".into(),
            agent: "claude".into(),
            agent_version: "2.1.322".into(),
            account: "a".into(),
            subagent_of: None,
            input_new: Some(1),
            cache_read: None,
            cache_write: None,
            output: None,
            reasoning: None,
            cost_reported_usd: None,
            duration_ms: Some(1_000),
            status: "completed".into(),
            segment: 1,
            offset: 10,
        }
    }

    fn tool_row(chat_id: &str, tool: &str, ts_ms: u64) -> ToolCallRow {
        ToolCallRow {
            chat_id: chat_id.into(),
            turn_id: "turn-1".into(),
            item_id: format!("item-{tool}-{ts_ms}"),
            ts_ms,
            tool: tool.into(),
            source: "builtin".into(),
            duration_ms: Some(100),
            status: "completed".into(),
            approval: None,
            input_bytes: 1,
            output_bytes: 2,
        }
    }

    fn limit_row(ts_ms: u64) -> LimitSampleRow {
        LimitSampleRow {
            ts_ms,
            account: "a".into(),
            agent: "claude".into(),
            window: "five_hour".into(),
            used_percent: Some(1.0),
            resets_at_ms: Some(ts_ms + MINUTE),
            status: "allowed".into(),
            source: "event".into(),
            trigger: "event".into(),
            chat_id: None,
            turn_id: None,
        }
    }

    fn ask(group_by: &[pb::UsageKey]) -> pb::UsageQuery {
        pb::UsageQuery {
            from_ms: 0,
            to_ms: u64::MAX,
            group_by: group_by.iter().map(|key| *key as i32).collect(),
            filter: Vec::new(),
            utc_offset_minutes: 0,
        }
    }

    fn only(key: pb::UsageKey, values: &[&str]) -> pb::UsageFilter {
        pb::UsageFilter {
            key: key as i32,
            values: values.iter().map(|value| value.to_string()).collect(),
        }
    }

    fn habit_store() -> Result<Store> {
        let store = Store::open_in_memory(T - MINUTE)?;
        for id in ["project", "elsewhere", "chief"] {
            store.insert_project(&crate::ProjectRow {
                project_id: id.into(),
                name: id.into(),
                organization_id: store.first_organization_id()?,
                main_path: format!("/{id}"),
                kind: pb::ProjectKind::Git,
                origin_url: String::new(),
                settings: pb::ProjectSettings::default(),
                branch_prefix: String::new(),
                created_ms: T - MINUTE,
                chief: id == "chief",
            })?;
        }
        Ok(store)
    }

    fn activity_chat(store: &Store, id: &str, project: &str, state: pb::WorkspaceState) -> Result<()> {
        let archived = state == pb::WorkspaceState::Archived;
        store.insert_workspace(&pb::Workspace {
            workspace_id: id.into(),
            project_id: project.into(),
            state: state as i32,
            created_ms: if archived { T + 1 } else { T - MINUTE },
            archived_ms: if archived { T + MINUTE } else { 0 },
            moved_ms: if id == "moved-time" { T } else { 0 },
            moved_to_host_id: if id == "moved-host" { "away".into() } else { String::new() },
            move_id: if id == "move-id" { "transfer".into() } else { String::new() },
            came_from_host_id: if id == "incoming" { "previous".into() } else { String::new() },
            ..Default::default()
        })?;
        store.insert_chat(&crate::ChatRow {
            chat_id: format!("chat-{id}"),
            workspace_id: id.into(),
            agent: "claude".into(),
            account: String::new(),
            title: String::new(),
            model: String::new(),
            effort: String::new(),
            native_session_id: String::new(),
            last_seq: 0,
            cuts: 0,
            created_ms: T + 1,
            active_ms: T + 1,
        })
    }

    #[test]
    fn e4094_completed_calls_fill_half_open_buckets_from_the_exact_host_time() -> Result<()> {
        let store = habit_store()?;
        activity_chat(&store, "active", "project", pb::WorkspaceState::Ready)?;
        let start = T + 1;
        let end = start + HABIT_PAST_MS;
        let mut rows = UsageRows::default();
        for at in [
            start - 1,
            start,
            start + HABIT_BUCKET_MS - 1,
            start + HABIT_BUCKET_MS,
            end - 2,
            end - 1,
            end,
            end + 1,
        ] {
            rows.tools.push(tool_row("chat-active", "Read", at));
        }
        rows.tools.push(tool_row("chat-active", "List", end - 1));
        for status in ["failed", "declined", "cancelled", "pending", "unknown"] {
            rows.tools.push(ToolCallRow {
                status: status.into(),
                ..tool_row("chat-active", status, start)
            });
        }
        store.insert_usage(&rows)?;
        let before = store.conn().total_changes();
        let mut expected = vec![0; (HABIT_PAST_MS / HABIT_BUCKET_MS) as usize];
        expected[0] = 2;
        expected[1] = 1;
        expected[(HABIT_PAST_MS / HABIT_BUCKET_MS) as usize - 1] = 3;
        assert_eq!(store.habit_activity(end)?, expected);
        assert_eq!(store.conn().total_changes(), before);
        Ok(())
    }

    #[test]
    fn e4094_activity_includes_other_local_projects_but_excludes_chief_moved_and_pre_creation_calls() -> Result<()> {
        use pb::WorkspaceState::{Archived, Moved, Moving, Ready};
        let store = habit_store()?;
        let mut rows = UsageRows::default();
        for (id, project, state) in [
            ("active", "project", Ready),
            ("archived", "project", Archived),
            ("incoming", "elsewhere", Ready),
            ("private", "chief", Ready),
            ("moving", "project", Moving),
            ("moved", "project", Moved),
            ("moved-time", "project", Ready),
            ("moved-host", "project", Archived),
            ("move-id", "project", Ready),
        ] {
            activity_chat(&store, id, project, state)?;
            rows.tools.push(tool_row(&format!("chat-{id}"), "Read", T + 1));
        }
        rows.tools.push(tool_row("chat-archived", "Read", T));
        rows.tools.push(tool_row("chat-deleted", "Read", T + 1));
        store.insert_usage(&rows)?;
        let calls = store.habit_activity(T + HABIT_PAST_MS)?;
        assert_eq!(calls[0], 3);
        assert!(calls[1..].iter().all(|count| *count == 0));
        assert_eq!(habit_store()?.habit_activity(T + HABIT_PAST_MS)?, vec![0; calls.len()]);
        Ok(())
    }

    #[test]
    fn e4094_activity_rejects_bad_clocks_and_keeps_the_last_signed_millisecond_exact() -> Result<()> {
        let store = habit_store()?;
        activity_chat(&store, "active", "project", pb::WorkspaceState::Ready)?;
        let last = i64::MAX as u64;
        for end in [0, HABIT_PAST_MS - 1, last + 1, u64::MAX] {
            assert!(matches!(store.habit_activity(end), Err(StoreError::Invalid(_))));
        }
        let buckets = (HABIT_PAST_MS / HABIT_BUCKET_MS) as usize;
        assert_eq!(store.habit_activity(HABIT_PAST_MS)?, vec![0; buckets]);
        store.insert_usage(&UsageRows {
            tools: [last - HABIT_PAST_MS, last - 1, last]
                .map(|at| tool_row("chat-active", "Read", at))
                .to_vec(),
            ..Default::default()
        })?;
        let calls = store.habit_activity(last)?;
        assert_eq!(calls.len(), buckets);
        assert_eq!(calls[0], 1);
        assert_eq!(calls[buckets - 1], 1);
        Ok(())
    }

    #[test]
    fn e4060_empty_project_identity_and_checked_bounds() -> Result<()> {
        let store = habit_store()?;
        let report = |id, created, from, to| store.habit_report(id, created, from, to);
        assert_eq!(
            report("project", T - MINUTE, 0, T)?,
            pb::HabitRun {
                to_ms: T,
                ..Default::default()
            }
        );
        assert!(matches!(report("gone", T - MINUTE, 0, T), Err(StoreError::NotFound(_))));
        assert!(matches!(report("chief", T - MINUTE, 0, T), Err(StoreError::Refused(_))));
        assert!(matches!(report("project", T, 0, T), Err(StoreError::Refused(_))));
        for (from, to) in [(0, 0), (T, T), (T, T - 1), (0, u64::MAX)] {
            assert!(matches!(report("project", T - MINUTE, from, to), Err(StoreError::Invalid(_))));
        }
        Ok(())
    }

    #[test]
    fn e4060_distinct_turns_and_ended_calls_have_separate_workspace_sources() -> Result<()> {
        use pb::WorkspaceState::{Archived, Moved, Moving, Ready};
        let store = habit_store()?;
        for (id, project, state) in [
            ("ws-1", "project", Ready),
            ("archive", "project", Archived),
            ("quiet", "project", Ready),
            ("away", "project", Moved),
            ("moving", "project", Moving),
            ("stale", "project", Ready),
            ("other", "elsewhere", Ready),
        ] {
            store.insert_workspace(&pb::Workspace {
                workspace_id: id.into(),
                project_id: project.into(),
                state: state as i32,
                created_ms: if state == Archived { T + 1 } else { T - MINUTE },
                archived_ms: if state == Archived { T + MINUTE } else { 0 },
                moved_ms: if id == "stale" { T } else { 0 },
                came_from_host_id: if id == "ws-1" { "previous".into() } else { String::new() },
                ..Default::default()
            })?;
            store.insert_chat(&crate::ChatRow {
                chat_id: id.into(),
                workspace_id: id.into(),
                agent: "claude".into(),
                account: String::new(),
                title: String::new(),
                model: String::new(),
                effort: String::new(),
                native_session_id: String::new(),
                last_seq: 0,
                cuts: 0,
                created_ms: T + 1,
                active_ms: T + 1,
            })?;
        }
        let mut rows = UsageRows::default();
        for (chat, workspace, turn, model, at, status) in [
            ("ws-1", "ws-1", "first", "a", T, "completed"),
            ("ws-1", "ws-1", "first", "b", T, "failed"),
            ("ws-1", "ws-1", "first", "c", T, "failed"),
            ("ws-1", "ws-1", "second", "a", T + 1, "interrupted"),
            ("other", "archive", "first", "a", T + 1, "completed"),
            ("removed", "ws-1", "first", "a", T + MINUTE - 1, "failed"),
            ("archive", "archive", "earlier", "a", T, "failed"),
            ("ws-1", "ws-1", "before", "a", T - 1, "failed"),
            ("ws-1", "ws-1", "end", "a", T + MINUTE, "failed"),
        ] {
            rows.turns.push(UsageTurnRow {
                workspace_id: workspace.into(),
                model: model.into(),
                status: status.into(),
                ..turn_row(chat, turn, at)
            });
        }
        for (chat, at, status) in [
            ("ws-1", T - 1, "failed"),
            ("ws-1", T, "failed"),
            ("ws-1", T + MINUTE, "failed"),
            ("archive", T, "failed"),
            ("archive", T + 1, "declined"),
            ("archive", T + MINUTE - 1, "completed"),
            ("removed", T + 1, "failed"),
        ] {
            rows.tools.push(ToolCallRow {
                status: status.into(),
                ..tool_row(chat, "Read", at)
            });
        }
        for id in ["moving", "away", "stale", "other"] {
            rows.turns.push(UsageTurnRow {
                workspace_id: id.into(),
                ..turn_row(id, "outside", T + 1)
            });
            rows.tools.push(tool_row(id, "Read", T + 1));
        }
        store.insert_usage(&rows)?;
        let before = store.conn().total_changes();
        let report = store.habit_report("project", T - MINUTE, T, T + MINUTE)?;
        assert_eq!(store.conn().total_changes(), before);
        assert_eq!(
            report,
            pb::HabitRun {
                from_ms: T,
                to_ms: T + MINUTE,
                workspaces: 3,
                chats: 3,
                turns: 4,
                failed_turns: 2,
                calls: 3,
                failed_calls: 1,
                ..Default::default()
            }
        );
        Ok(())
    }

    #[test]
    fn e47_a_negative_duration_reads_as_corrupt() {
        let store = Store::open_in_memory(1_000).expect("open");
        store
            .insert_usage(&UsageRows {
                turns: vec![turn_row("chat-1", "turn-1", T)],
                ..Default::default()
            })
            .expect("insert");
        store
            .conn()
            .execute("UPDATE usage_turn SET duration_ms = -1", [])
            .expect("set by hand");
        let error = store.usage_query(&ask(&[])).expect_err("a negative duration");
        assert!(matches!(error, StoreError::Corrupt(_)));
    }

    #[test]
    fn e47_a_negative_reset_reads_as_corrupt() {
        let store = Store::open_in_memory(1_000).expect("open");
        store
            .insert_usage(&UsageRows {
                limits: vec![limit_row(T)],
                ..Default::default()
            })
            .expect("insert");
        store
            .conn()
            .execute("UPDATE limit_sample SET resets_at_ms = -1", [])
            .expect("set by hand");
        let query = pb::LimitHistory {
            from_ms: 0,
            to_ms: u64::MAX,
            account: String::new(),
            bucket_ms: 0,
        };
        let error = store.limit_history(&query).expect_err("a negative reset");
        assert!(matches!(error, StoreError::Corrupt(_)));
    }

    #[test]
    fn e47_a_filter_of_the_same_key_twice_holds_both() {
        let mut fable = turn_row("chat-1", "turn-1", T);
        fable.model = "fable".into();
        let mut opus = turn_row("chat-2", "turn-1", T);
        opus.model = "opus".into();
        let store = Store::open_in_memory(1_000).expect("open");
        store
            .insert_usage(&UsageRows {
                turns: vec![fable, opus],
                ..Default::default()
            })
            .expect("insert");

        let mut with = ask(&[pb::UsageKey::Chat]);
        with.filter = vec![only(pb::UsageKey::Model, &["fable"])];
        let report = store.usage_query(&with).expect("a report");
        assert_eq!(report.rows.len(), 1);
        assert_eq!(report.rows[0].keys, ["chat-1"]);

        // The same key twice: the two entries are joined with AND.
        with.filter = vec![only(pb::UsageKey::Model, &["fable"]), only(pb::UsageKey::Model, &["opus"])];
        assert_eq!(store.usage_query(&with).expect("a report").rows.len(), 0);
        with.filter = vec![only(pb::UsageKey::Model, &["fable"]), only(pb::UsageKey::Model, &["fable", "opus"])];
        let report = store.usage_query(&with).expect("a report");
        assert_eq!(report.rows.len(), 1);
        assert_eq!(report.rows[0].keys, ["chat-1"]);
    }

    #[test]
    fn e47_a_group_by_of_the_same_key_twice_repeats_the_value() {
        let store = Store::open_in_memory(1_000).expect("open");
        store
            .insert_usage(&UsageRows {
                turns: vec![turn_row("chat-1", "turn-1", T)],
                ..Default::default()
            })
            .expect("insert");
        let report = store
            .usage_query(&ask(&[pb::UsageKey::Chat, pb::UsageKey::Chat]))
            .expect("a report");
        assert_eq!(report.rows.len(), 1);
        assert_eq!(report.rows[0].keys, ["chat-1", "chat-1"]);
    }

    #[test]
    fn e47_a_query_of_tools_grouped_by_weekday() {
        let store = Store::open_in_memory(1_000).expect("open");
        store
            .insert_usage(&UsageRows {
                tools: vec![tool_row("chat-1", "Write", T), tool_row("chat-1", "Bash", T)],
                ..Default::default()
            })
            .expect("insert");
        // Thursday 12 November 2026 is the weekday 4.
        let report = store
            .usage_query(&ask(&[pb::UsageKey::Tool, pb::UsageKey::Weekday]))
            .expect("a report");
        let seen: Vec<(Vec<String>, u64)> = report.rows.iter().map(|row| (row.keys.clone(), row.calls)).collect();
        assert_eq!(
            seen,
            [
                (vec!["Bash".to_string(), "4".to_string()], 1),
                (vec!["Write".to_string(), "4".to_string()], 1),
            ]
        );
    }

    #[test]
    fn e47_a_bucket_bigger_than_every_moment_keeps_the_newest() {
        let store = Store::open_in_memory(1_000).expect("open");
        let mut older = limit_row(T);
        older.used_percent = Some(10.0);
        let mut newer = limit_row(T + MINUTE);
        newer.used_percent = Some(20.0);
        store
            .insert_usage(&UsageRows {
                limits: vec![older, newer],
                ..Default::default()
            })
            .expect("insert");
        let query = pb::LimitHistory {
            from_ms: 0,
            to_ms: u64::MAX,
            account: String::new(),
            // Above every `ts_ms`: every sample falls in the bucket 0.
            bucket_ms: u64::MAX,
        };
        let samples = store.limit_history(&query).expect("the samples");
        assert!(!samples.cut);
        assert_eq!(samples.samples.len(), 1);
        assert_eq!(samples.samples[0].ts_ms, T + MINUTE);
        assert_eq!(samples.samples[0].used_percent, Some(20.0));
    }

    /// The reading of `shared_turns` in 10.1, with a look at every row of
    /// the table for each turn: the reference for the index. Its keys are
    /// `TURN`, `CHAT`, `MODEL`, `ACCOUNT` and `AGENT`, and its one filter is
    /// on `MODEL`. Gives `(keys, turns, shared_turns)` in the order of keys.
    fn plain_shared_turns(table: &[UsageTurnRow], query: &pb::UsageQuery) -> Vec<(Vec<String>, u64, u64)> {
        type Turn = (u64, Option<u64>, Vec<(String, String)>);
        let value = |row: &UsageTurnRow, key: i32| match pb::UsageKey::try_from(key) {
            Ok(pb::UsageKey::Turn) => format!("{}/{}", row.chat_id, row.turn_id),
            Ok(pb::UsageKey::Chat) => row.chat_id.clone(),
            Ok(pb::UsageKey::Model) => row.model.clone(),
            Ok(pb::UsageKey::Account) => row.account.clone(),
            Ok(pb::UsageKey::Agent) => row.agent.clone(),
            other => panic!("not a key of the reference: {other:?}"),
        };
        let mut groups: BTreeMap<Vec<String>, HashMap<(String, String), Turn>> = BTreeMap::new();
        for row in table {
            let in_range = query.from_ms <= row.ts_ms && row.ts_ms < query.to_ms;
            let passes = query.filter.iter().all(|filter| filter.values.contains(&value(row, filter.key)));
            if !in_range || !passes {
                continue;
            }
            let keys = query.group_by.iter().map(|key| value(row, *key)).collect();
            let turn = groups
                .entry(keys)
                .or_default()
                .entry((row.chat_id.clone(), row.turn_id.clone()))
                .or_insert((row.ts_ms, None, Vec::new()));
            turn.0 = turn.0.max(row.ts_ms);
            turn.1 = turn.1.max(row.duration_ms);
            turn.2.push((row.account.clone(), row.agent.clone()));
        }
        groups
            .into_iter()
            .map(|(keys, turns)| {
                let shared = turns.iter().filter(|((chat_id, _), (end, duration, pairs))| {
                    let start = end.saturating_sub(duration.unwrap_or(0));
                    table.iter().any(|other| {
                        let other_start = other.ts_ms.saturating_sub(other.duration_ms.unwrap_or(0));
                        other.chat_id != *chat_id
                            && pairs.contains(&(other.account.clone(), other.agent.clone()))
                            && other_start <= *end
                            && start <= other.ts_ms
                    })
                });
                (keys, turns.len() as u64, shared.count() as u64)
            })
            .collect()
    }

    /// A small xorshift: the same cases on every run.
    struct Dice(u64);

    impl Dice {
        fn below(&mut self, n: u64) -> u64 {
            self.0 ^= self.0 << 13;
            self.0 ^= self.0 >> 7;
            self.0 ^= self.0 << 17;
            self.0 % n
        }
    }

    // Review finding 11: the index of `shared_turns` answers as a look at
    // every row does, at the borders of the turns and of the range too.
    #[test]
    fn lead_shared_turns_match_a_look_at_every_row() {
        use pb::UsageKey::{Account, Agent, Chat, Model, Turn};
        let store = Store::open_in_memory(1_000).expect("open");
        let mut dice = Dice(0x5eed_1234_abcd_0001);
        let shapes: [&[pb::UsageKey]; 7] = [&[], &[Turn], &[Model], &[Account, Turn], &[Chat], &[Agent, Model], &[Model, Turn]];
        let (mut shared, mut alone) = (0u64, 0u64);
        for _ in 0..400 {
            // Few chats, accounts and moments, so that turns touch and
            // overlap often, and a duration often reaches back past 0.
            let mut table: Vec<UsageTurnRow> = Vec::new();
            for _ in 0..1 + dice.below(40) {
                let mut row = turn_row(
                    &format!("chat-{}", dice.below(4)),
                    &format!("turn-{}", dice.below(3)),
                    dice.below(60),
                );
                row.model = format!("m{}", dice.below(2));
                row.account = format!("a{}", dice.below(2));
                row.agent = format!("g{}", dice.below(2));
                row.duration_ms = (dice.below(4) != 0).then(|| dice.below(25));
                let taken = table
                    .iter()
                    .any(|other| (&other.chat_id, &other.turn_id, &other.model) == (&row.chat_id, &row.turn_id, &row.model));
                if !taken {
                    table.push(row);
                }
            }
            store.conn().execute("DELETE FROM usage_turn", []).expect("an empty table");
            store
                .insert_usage(&UsageRows {
                    turns: table.clone(),
                    ..Default::default()
                })
                .expect("insert");

            for _ in 0..4 {
                let mut query = ask(shapes[dice.below(shapes.len() as u64) as usize]);
                query.from_ms = if dice.below(3) == 0 { 0 } else { dice.below(60) };
                if dice.below(3) != 0 {
                    query.to_ms = query.from_ms + 1 + dice.below(60);
                }
                if dice.below(3) == 0 {
                    query.filter = vec![only(Model, &["m0"])];
                }
                let report = store.usage_query(&query).expect("a report");
                assert!(!report.cut);
                let found: Vec<(Vec<String>, u64, u64)> = report
                    .rows
                    .iter()
                    .map(|row| (row.keys.clone(), row.turns, row.shared_turns))
                    .collect();
                let expected = plain_shared_turns(&table, &query);
                assert_eq!(found, expected, "query {query:?} over {} rows", table.len());
                for (_, turns, shared_turns) in &expected {
                    shared += shared_turns;
                    alone += turns - shared_turns;
                }
            }
        }
        // Both answers came up many times, so the comparison means something.
        assert!(shared > 1_000 && alone > 1_000, "{shared} shared, {alone} not shared");
    }

    // Review finding 11: turns one after the other on one account and agent,
    // each in its own chat. A look at every row for each turn makes 10^10
    // checks here, minutes; the index needs well under a second.
    #[test]
    fn lead_disjoint_turns_of_one_account_are_not_quadratic() {
        const TURNS: u64 = 100_000;
        let store = Store::open_in_memory(1_000).expect("open");
        store
            .conn()
            .execute(
                "WITH RECURSIVE n(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM n WHERE i + 1 < ?1) \
                 INSERT INTO usage_turn (chat_id, turn_id, model, ts_ms, organization_id, workspace_id, agent, \
                 agent_version, account, duration_ms, status, segment, \"offset\") \
                 SELECT printf('chat-%06d', i), 'turn-1', 'fable', 1000 + 10 * i, 'org-1', 'ws-1', 'claude', '1', \
                 'a', 5, 'completed', 1, i FROM n",
                params![TURNS as i64],
            )
            .expect("the turns");
        // On a thread, so that the old way fails at the bound and does not
        // hold the test for its minutes.
        let (done, answer) = std::sync::mpsc::channel();
        std::thread::spawn(move || {
            let _ = done.send(store.usage_query(&ask(&[])));
        });
        let report = answer
            .recv_timeout(std::time::Duration::from_secs(60))
            .expect("an answer within 60 seconds")
            .expect("a report");
        assert_eq!(report.rows.len(), 1);
        assert_eq!((report.rows[0].turns, report.rows[0].shared_turns), (TURNS, 0));
    }

    #[test]
    fn e4050_prices_count_matching_model_rows_not_turns() -> Result<()> {
        use pb::UsageKey::{Account, Model, Workspace};
        let store = Store::open_in_memory(1_000)?;
        let mut free = turn_row("source", "a", T);
        free.cost_reported_usd = Some(0.0);
        let mut unknown = free.clone();
        unknown.model = "other".into();
        unknown.cost_reported_usd = None;
        let mut paid = turn_row("source", "b", T);
        paid.cost_reported_usd = Some(0.5);
        store.insert_usage(&UsageRows {
            turns: vec![free, unknown, paid],
            ..Default::default()
        })?;
        let report = store.usage_query(&ask(&[Workspace]))?;
        assert_eq!(report.rows[0].turns, 2);
        assert_eq!(report.rows[0].cost_reported_usd, 0.5);
        assert_eq!(
            report.price_coverage,
            [pb::UsagePriceCoverage {
                key: "ws-1".into(),
                rows: 3,
                reported: 2
            }]
        );
        let models = store.usage_query(&ask(&[Model]))?;
        assert_eq!(
            models.price_coverage,
            [
                pb::UsagePriceCoverage {
                    key: "fable".into(),
                    rows: 2,
                    reported: 2
                },
                pb::UsagePriceCoverage {
                    key: "other".into(),
                    rows: 1,
                    reported: 0
                },
            ]
        );
        let mut filtered = ask(&[Workspace]);
        filtered.filter = vec![only(Model, &["other"])];
        let missing = store.usage_query(&filtered)?;
        assert_eq!(
            missing.price_coverage,
            [pb::UsagePriceCoverage {
                key: "ws-1".into(),
                rows: 1,
                reported: 0
            }]
        );
        for keys in [vec![], vec![Account], vec![Model, Workspace]] {
            assert!(store.usage_query(&ask(&keys))?.price_coverage.is_empty());
        }
        Ok(())
    }

    #[test]
    fn e4050_price_coverage_does_not_displace_rows_or_exceed_the_budget() -> Result<()> {
        let store = Store::open_in_memory(1_000)?;
        let mut turns = vec![];
        for i in 0..=USAGE_ROWS_MAX {
            let mut row = turn_row("source", &i.to_string(), T);
            row.model = format!("{i:0>96}");
            row.workspace_id = format!("w{i:05}");
            row.cost_reported_usd = Some(0.0);
            turns.push(row);
        }
        store.insert_usage(&UsageRows {
            turns,
            ..Default::default()
        })?;
        let long = store.usage_query(&ask(&[pb::UsageKey::Model]))?;
        assert!(long.cut);
        assert_eq!(long.rows.len(), USAGE_ROWS_MAX);
        assert!(long.price_coverage.is_empty());
        assert!(long.encoded_len() <= USAGE_REPORT_BYTES);
        let short = store.usage_query(&ask(&[pb::UsageKey::Workspace]))?;
        assert!(short.cut);
        assert_eq!(short.rows.len(), USAGE_ROWS_MAX);
        assert_eq!(short.price_coverage.len(), USAGE_ROWS_MAX);
        for (row, price) in short.rows.iter().zip(short.price_coverage) {
            assert_eq!(row.keys[0], price.key);
            assert_eq!((price.rows, price.reported), (1, 1));
        }
        Ok(())
    }

    #[test]
    fn e3764_reports_turn_facts_only_when_present_and_keeps_model_rows_distinct() -> Result<()> {
        use pb::UsageKey::{CostReported, DurationReported, Turn, TurnStatus};
        let store = Store::open_in_memory(1_000)?;
        let mut free = turn_row("source", "same", T);
        free.duration_ms = Some(0);
        free.cost_reported_usd = Some(0.0);
        let mut missing = free.clone();
        missing.model = "other".into();
        missing.cost_reported_usd = None;
        let mut turns = vec![free, missing];
        for status in ["failed", "interrupted", "max_turns", "unexpected"] {
            let mut row = turn_row("other", status, T);
            row.status = status.into();
            row.duration_ms = None;
            row.cost_reported_usd = Some(0.25);
            turns.push(row);
        }
        store.insert_usage(&UsageRows {
            turns,
            ..Default::default()
        })?;
        let original = store.usage_query(&ask(&[]))?;
        assert_eq!(original.rows[0].turns, 5);
        assert_eq!(original.rows[0].cost_reported_usd, 1.0);
        let mut split = ask(&[Turn, TurnStatus, CostReported, DurationReported]);
        split.filter = vec![only(TurnStatus, &["completed"])];
        let rows = store.usage_query(&split)?.rows;
        assert_eq!(rows.len(), 2);
        assert_eq!(rows[0].keys, ["source/same", "completed", "missing", "reported"]);
        assert_eq!(rows[1].keys, ["source/same", "completed", "reported", "reported"]);
        assert!(
            rows.iter()
                .all(|row| row.duration_ms == 0 && row.cost_reported_usd == 0.0 && row.ts_ms == T)
        );
        split.filter = vec![only(CostReported, &["reported"]), only(DurationReported, &["missing"])];
        let mut statuses: Vec<_> = store.usage_query(&split)?.rows.into_iter().map(|row| row.keys[1].clone()).collect();
        statuses.sort();
        assert_eq!(statuses, ["failed", "interrupted", "max_turns", "unknown"]);
        Ok(())
    }

    #[test]
    fn e3764_turn_facts_cannot_be_applied_to_tool_queries() -> Result<()> {
        use pb::UsageKey::{CostReported, DurationReported, Source, Tool, TurnStatus};
        let store = Store::open_in_memory(1_000)?;
        for key in [TurnStatus, CostReported, DurationReported] {
            assert!(matches!(store.usage_query(&ask(&[Tool, key])), Err(StoreError::Invalid(_))));
            let mut filtered = ask(&[Source]);
            filtered.filter.push(only(key, &["missing"]));
            assert!(matches!(store.usage_query(&filtered), Err(StoreError::Invalid(_))));
        }
        Ok(())
    }

    #[test]
    fn e3813_item_and_chat_identify_one_call_without_time_or_name_matching() -> Result<()> {
        use pb::UsageKey::{Chat, Tool, ToolApproval, ToolDurationReported, ToolItem, ToolStatus, ToolTurn};
        let store = Store::open_in_memory(1_000)?;
        let mut missing = tool_row("a", "Read", T);
        missing.item_id = "same".into();
        missing.duration_ms = None;
        let mut zero = missing.clone();
        zero.item_id = "other".into();
        zero.duration_ms = Some(0);
        zero.approval = Some("deny".into());
        zero.status = "declined".into();
        let mut other = missing.clone();
        other.chat_id = "b".into();
        other.status = "failed".into();
        let mut next = missing.clone();
        next.turn_id = "turn-2".into();
        next.item_id = "second".into();
        store.insert_usage(&UsageRows {
            tools: vec![missing, zero, other, next],
            ..Default::default()
        })?;

        let mut query = ask(&[Chat, ToolItem, Tool, ToolTurn, ToolStatus, ToolApproval, ToolDurationReported]);
        query.filter = vec![only(Chat, &["a"]), only(ToolTurn, &["turn-1"])];
        let answer = store.usage_query(&query)?;
        assert!(!answer.cut);
        assert_eq!(answer.rows.len(), 2);
        let rows = answer.rows;
        assert_eq!(rows[0].keys, ["a", "other", "Read", "turn-1", "declined", "deny", "reported"]);
        assert_eq!(rows[1].keys, ["a", "same", "Read", "turn-1", "completed", "none", "missing"]);
        for row in rows {
            assert_eq!(row.calls, 1);
            assert_eq!(row.duration_ms, 0);
            assert_eq!(row.chat_id, "a");
            assert_eq!(row.turn_id, "turn-1");
            assert_eq!(row.ts_ms, T);
        }
        let mut cross = ask(&[ToolItem]);
        cross.filter.push(only(ToolItem, &["same"]));
        let answer = store.usage_query(&cross)?;
        assert_eq!(answer.rows.len(), 1);
        let row = &answer.rows[0];
        assert_eq!((row.calls, row.failures), (2, 1));
        assert_eq!(row.ts_ms, 0);
        assert!(row.chat_id.is_empty() && row.turn_id.is_empty());

        let legacy = store.usage_query(&ask(&[Tool]))?;
        assert_eq!(legacy.rows.len(), 1);
        let row = &legacy.rows[0];
        assert_eq!((row.calls, row.failures, row.output_bytes), (4, 1, 8));
        assert_eq!(row.ts_ms, 0);
        assert!(row.chat_id.is_empty() && row.turn_id.is_empty());
        Ok(())
    }

    #[test]
    fn e3813_tool_outcomes_and_approvals_use_only_known_words() -> Result<()> {
        use pb::UsageKey::{ToolApproval, ToolDurationReported, ToolItem, ToolStatus, ToolTurn, Turn};
        let store = Store::open_in_memory(1_000)?;
        let mut tools = Vec::new();
        for (number, (status, approval)) in [
            ("completed", "allow_once"),
            ("failed", "expired"),
            ("cancelled", "cancelled"),
            ("declined", "deny"),
            ("other status", "other answer"),
        ]
        .into_iter()
        .enumerate()
        {
            let mut row = tool_row("a", "Read", T);
            row.item_id = number.to_string();
            row.status = status.into();
            row.approval = Some(approval.into());
            tools.push(row);
        }
        store.insert_usage(&UsageRows {
            tools,
            ..Default::default()
        })?;
        let answer = store.usage_query(&ask(&[ToolItem, ToolStatus, ToolApproval]))?;
        assert_eq!(answer.rows.len(), 5);
        assert_eq!(answer.rows[0].keys, ["0", "completed", "allow_once"]);
        assert_eq!(answer.rows[1].keys, ["1", "failed", "expired"]);
        assert_eq!(answer.rows[2].keys, ["2", "cancelled", "cancelled"]);
        assert_eq!(answer.rows[3].keys, ["3", "declined", "deny"]);
        assert_eq!(answer.rows[4].keys, ["4", "unknown", "unknown"]);
        for key in [ToolItem, ToolStatus, ToolApproval, ToolDurationReported, ToolTurn] {
            assert!(matches!(store.usage_query(&ask(&[key, Turn])), Err(StoreError::Invalid(_))));
            let mut filtered = ask(&[Turn]);
            filtered.filter.push(only(key, &["anything"]));
            assert!(matches!(store.usage_query(&filtered), Err(StoreError::Invalid(_))));
        }
        Ok(())
    }

    #[test]
    fn e4214_workspace_models_follow_the_filtered_turns_including_shared_models() -> Result<()> {
        use pb::UsageKey::{Account, Model, Workspace};
        let store = Store::open_in_memory(1_000)?;
        let first = turn_row("source", "a", T);
        let mut second_model = first.clone();
        second_model.model = "other".into();
        second_model.cost_reported_usd = None;
        let mut other = turn_row("another", "a", T);
        other.workspace_id = "ws-2".into();
        let mut excluded = turn_row("source", "c", T);
        excluded.account = "different".into();
        store.insert_usage(&UsageRows {
            turns: vec![
                other,
                second_model,
                first,
                turn_row("source", "b", T),
                excluded,
                turn_row("source", "d", T + 1),
            ],
            ..Default::default()
        })?;
        let mut query = ask(&[Workspace]);
        query.filter.push(only(Account, &["a"]));
        query.to_ms = T + 1;
        let report = store.usage_query(&query)?;
        assert!(!report.cut);
        assert_eq!(report.rows[0].turns, 2);
        assert_eq!(report.price_coverage[0].rows, 3);
        let counts: Vec<_> = report
            .workspace_models
            .iter()
            .map(|m| (m.workspace_id.as_str(), m.model.as_str(), m.turns))
            .collect();
        assert_eq!(counts, [("ws-1", "fable", 2), ("ws-1", "other", 1), ("ws-2", "fable", 1)]);
        query.filter.push(only(Model, &["other"]));
        let filtered = store.usage_query(&query)?;
        assert_eq!(filtered.workspace_models, [report.workspace_models[1].clone()]);
        for keys in [vec![], vec![Model], vec![Workspace, Model], vec![Account]] {
            assert!(store.usage_query(&ask(&keys))?.workspace_models.is_empty());
        }
        Ok(())
    }

    #[test]
    fn e4214_workspace_models_never_displace_rows_or_prices() -> Result<()> {
        use pb::UsageKey::Workspace;
        let store = Store::open_in_memory(1_000)?;
        let mut turns = vec![];
        for i in 0..=USAGE_ROWS_MAX {
            let mut row = turn_row("source", &i.to_string(), T);
            row.model = format!("model-{i}");
            turns.push(row);
        }
        store.insert_usage(&UsageRows {
            turns,
            ..Default::default()
        })?;
        let report = store.usage_query(&ask(&[Workspace]))?;
        assert!(!report.cut);
        assert!(report.workspace_models.is_empty());
        assert_eq!(report.price_coverage.len(), 1);
        assert_eq!(report.rows[0].turns, report.price_coverage[0].rows);
        store.conn().execute("UPDATE usage_turn SET workspace_id = model", [])?;
        let cut = store.usage_query(&ask(&[Workspace]))?;
        assert!(cut.cut);
        assert!(cut.workspace_models.is_empty());
        assert_eq!(cut.rows.len(), USAGE_ROWS_MAX);
        assert_eq!(cut.price_coverage.len(), USAGE_ROWS_MAX);

        let store = Store::open_in_memory(1_000)?;
        let mut row = turn_row("source", "a", T);
        row.model = "m".repeat(USAGE_REPORT_BYTES);
        store.insert_usage(&UsageRows {
            turns: vec![row],
            ..Default::default()
        })?;
        let report = store.usage_query(&ask(&[Workspace]))?;
        assert!(!report.cut);
        assert!(report.workspace_models.is_empty());
        assert_eq!(report.price_coverage.len(), 1);
        assert_eq!(report.rows[0].turns, 1);
        assert!(report.encoded_len() <= USAGE_REPORT_BYTES);
        Ok(())
    }

    #[test]
    fn e4350_days_count_filtered_model_prices_and_distinct_timed_turns() -> Result<()> {
        use pb::UsageKey::{Chat, Day, Model, Tool, Workspace};
        let store = Store::open_in_memory(T)?;
        let mut free = turn_row("one", "a", T);
        free.duration_ms = Some(0);
        free.cost_reported_usd = Some(0.0);
        let mut missing = turn_row("one", "a", T);
        missing.model = "other".into();
        missing.duration_ms = None;
        let mut paid = turn_row("two", "a", T);
        paid.cost_reported_usd = Some(0.5);
        let mut repeated = turn_row("two", "a", T);
        repeated.model = "other".into();
        repeated.duration_ms = Some(500);
        let mut next = turn_row("one", "b", T + 24 * 60 * MINUTE);
        next.duration_ms = None;
        store.insert_usage(&UsageRows {
            turns: vec![next, missing, free, paid, repeated],
            tools: vec![tool_row("one", "Read", T)],
            ..Default::default()
        })?;

        let mut query = ask(&[Day]);
        let report = store.usage_query(&query)?;
        assert!(!report.cut && report.price_coverage.is_empty() && report.workspace_models.is_empty());
        assert_eq!(report.rows.len(), 2);
        assert_eq!((report.rows[0].turns, report.rows[0].duration_ms), (2, 1_000));
        assert_eq!(report.rows[0].cost_reported_usd, 0.5);
        assert_eq!(report.rows[0].input_new, Some(pb::UsageSum { value: 4, reported: 4 }));
        let days: Vec<_> = report
            .day_coverage
            .iter()
            .map(|day| (day.day.as_str(), day.rows, day.reported, day.timed_turns))
            .collect();
        assert_eq!(days, [("2026-11-12", 4, 2, 2), ("2026-11-13", 1, 0, 0)]);

        query.to_ms = T + 1;
        query.filter.push(only(Chat, &["one"]));
        for (model, measured) in [("fable", 1), ("other", 0)] {
            let mut filtered = query.clone();
            filtered.filter.push(only(Model, &[model]));
            let result = store.usage_query(&filtered)?;
            assert_eq!((result.rows[0].cost_reported_usd, result.rows[0].duration_ms), (0.0, 0));
            assert_eq!(
                result.day_coverage,
                [pb::UsageDayCoverage {
                    day: result.rows[0].keys[0].clone(),
                    rows: 1,
                    reported: measured,
                    timed_turns: measured,
                }]
            );
        }
        for keys in [vec![], vec![Day, Day], vec![Day, Model], vec![Model], vec![Workspace]] {
            assert!(store.usage_query(&ask(&keys))?.day_coverage.is_empty());
        }
        let mut tools = ask(&[Day]);
        tools.filter.push(only(Tool, &["Read"]));
        let calls = store.usage_query(&tools)?;
        assert_eq!(calls.rows[0].calls, 1);
        assert!(calls.day_coverage.is_empty());
        Ok(())
    }

    #[test]
    fn e4350_cut_report_keeps_coverage_for_the_returned_days_only() -> Result<()> {
        let store = Store::open_in_memory(T)?;
        let turns = (0..=USAGE_ROWS_MAX)
            .map(|i| turn_row("source", &i.to_string(), T + i as u64 * 24 * 60 * MINUTE))
            .collect();
        store.insert_usage(&UsageRows {
            turns,
            ..Default::default()
        })?;
        let report = store.usage_query(&ask(&[pb::UsageKey::Day]))?;
        assert!(report.cut);
        assert_eq!(report.rows.len(), USAGE_ROWS_MAX);
        assert_eq!(report.day_coverage.len(), report.rows.len());
        assert!(report.encoded_len() <= USAGE_REPORT_BYTES);
        for (row, day) in report.rows.iter().zip(report.day_coverage) {
            assert_eq!(row.keys[0], day.day);
            assert_eq!((day.rows, day.reported, day.timed_turns), (1, 0, 1));
        }
        Ok(())
    }

    #[test]
    fn e4350_omit_all_coverage_when_only_the_rows_fit() {
        // Real day keys are short. Stretch one to exercise the encoded byte budget.
        let mut groups = BTreeMap::new();
        for day in ["2026-11-12".to_string(), "x".repeat(USAGE_REPORT_BYTES / 2)] {
            let keys = vec![day];
            groups.insert(keys.clone(), TurnGroup::new(keys));
        }
        let rows = groups.values().map(|group| group.row(&[pb::UsageKey::Day])).collect();
        let mut report = cut_rows(rows);
        assert!(!report.cut && report.encoded_len() <= USAGE_REPORT_BYTES);
        let original = report.clone();
        add_day_coverage(&mut report, &groups);
        assert_eq!(report, original);
    }
}
