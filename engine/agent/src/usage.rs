//! Card E35. The fold: from the events of a chat to the rows of the three
//! usage tables (CONTRACTS-3.md section 9, rules 2 and 3, sections 5.7 and
//! 5.8, and ARCHITECTURE.md section 21, rules 1 to 6).
//!
//! The fold is pure: no clock, no file, no store. The session manager calls
//! it at the end of each turn with the events of that turn, and
//! `pitwall chat rebuild-usage` calls it with every event of a chat. Both
//! give the same rows, because a row comes from events of one turn only.
//!
//! No row holds content: no text of a prompt or of an answer, no input and
//! no output of a tool, no title. Only names, counts, times and places.

// The stubs do not use their arguments. Card E35 removes this line.
#![allow(unused_variables)]

use pitwall_core::not_built;
use pitwall_protocol::pb;
use pitwall_store::UsageRows;

/// What the rows need and the events do not hold.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FoldContext {
    pub chat_id: String,
    pub organization_id: String,
    pub workspace_id: String,
    /// `claude` in part 3.
    pub agent: String,
    /// The version of the agent before the first event of the list, or
    /// empty. Each `session_started` event of the list replaces it for the
    /// rows that follow.
    pub agent_version: String,
    /// The alias of the account.
    pub account: String,
}

/// Makes the usage rows of a list of events. The events are in the order of
/// the chat, and the list holds whole turns. A transient event (no `raw_ref`)
/// is skipped: a row comes from stored events only.
///
/// **`usage_turn`.** At each `turn_completed`: one row for each entry of
/// `turn` of the newest `usage_updated` before it with the same `turn_id`
/// that has entries (the one of the `result` frame). A turn with no such
/// event (an interrupt before any answer), or with an empty `turn_id`,
/// gives no row.
/// - `model` and the five token columns, `cost_reported_usd`: the entry. A
///   value that the entry does not set is `None`, and a value of 0 is
///   `Some(0)`.
/// - `ts_ms`, `segment`, `offset`: the time and `raw_ref` of that
///   `usage_updated`.
/// - `duration_ms`: the one of `turn_completed`, `None` when it is not set.
/// - `status`: `completed`, `interrupted`, `failed` or `max_turns`.
/// - `agent_version`: see `FoldContext`. `subagent_of` is `None`.
///
/// **`tool_call`.** At each `item_completed` of a `tool_call` item with the
/// status `COMPLETED`, `FAILED`, `DECLINED` or `CANCELLED`: one row. An
/// `item_completed` with the status `RUNNING` is the start of the call and
/// gives no row.
/// - `ts_ms`: the time of that event. `turn_id`, `item_id`: of that event.
/// - `tool`: the name of the item. When it is empty, the name of the start.
/// - `source`: `mcp:<server>` for a name `mcp__<server>__<tool>` (the
///   server is the text between the first two `__`, and neither part is
///   empty), else `builtin`.
/// - `duration_ms`: the time of that event minus the time of the start
///   (the `item_completed` of the same `item_id` with the status
///   `RUNNING`). `None` when the list holds no start, 0 when the clock went
///   back.
/// - `status`: `completed`, `failed`, `declined` or `cancelled`.
/// - `approval`: `None` when no `approval_requested` event has this
///   `item_id`. Else the word of the outcome of the `approval_resolved`
///   with the `request_id` of that request (`crate::notes::outcome_name`:
///   `allow_once`, `deny`, `expired` or `cancelled`), and `None` while the
///   list holds no such event. With two requests for one call, the newest.
/// - `input_bytes`: the length of `input_json` of the start, 0 with no
///   start. `output_bytes`: the length of `output` of that event. Both
///   count bytes of what the event holds, after a cut.
///
/// **`limit_sample`.** At each `ratelimit_updated`: one row for each window.
/// - `ts_ms`: the time of the event. `window`, `status`: of the window.
/// - `used_percent`: of the window, `None` when it is not set.
/// - `resets_at_ms`: of the window, `None` for 0.
/// - `source`: of the event. `trigger`: `event`.
/// - `chat_id`: the chat. `turn_id`: of the event, `None` when it is empty.
///
/// The rows of each table are in the order of the events that made them.
pub fn fold(context: &FoldContext, events: &[pb::AgentEvent]) -> UsageRows {
    not_built("E35")
}
