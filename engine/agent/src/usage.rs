//! Card E35. The fold: from the events of a chat to the rows of the three
//! usage tables (CONTRACTS-3.md section 9, rules 2 and 3, sections 5.7 and
//! 5.8, and ARCHITECTURE.md section 21, rules 1 to 6).
//!
//! The fold is pure: no clock, no file, no store. The session manager calls
//! it at the end of each turn with the events of that turn, and
//! `bastion chat rebuild-usage` calls it with every event of a chat. Both
//! give the same rows, because a row comes from events of one turn only.
//!
//! No row holds content: no text of a prompt or of an answer, no input and
//! no output of a tool, no title. Only names, counts, times and places.

use std::collections::HashMap;

use bastion_protocol::pb;
use bastion_protocol::pb::agent_event::Body;
use bastion_store::{LimitSampleRow, ToolCallRow, UsageRows, UsageTurnRow};

use crate::decode::AgentKind;

/// What the rows need and the events do not hold.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FoldContext {
    pub chat_id: String,
    pub organization_id: String,
    pub workspace_id: String,
    /// The ID of the agent entry of the chat: `usage_turn.agent`
    /// (CONTRACTS-5.md 12.1).
    pub agent: String,
    /// The kind of that agent: `limit_sample.agent`. A limit belongs to an
    /// account of a vendor, and two entries of one kind share their
    /// accounts (CONTRACTS-5.md 12.1, 12.3).
    pub kind: AgentKind,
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
/// - `agent`: the kind of `FoldContext`, never the agent ID.
/// - `ts_ms`: the time of the event. `window`, `status`: of the window.
/// - `used_percent`: of the window, `None` when it is not set.
/// - `resets_at_ms`: of the window, `None` for 0.
/// - `source`: of the event. `trigger`: `event`.
/// - `chat_id`: the chat. `turn_id`: of the event, `None` when it is empty.
///
/// The rows of each table are in the order of the events that made them.
/// The place of the start of a tool call, kept until its end.
struct ToolStart {
    ts_ms: u64,
    name: String,
    input_bytes: u64,
}

/// The newest `usage_updated` with entries, kept until the end of its turn.
struct PendingTurn {
    turn_id: String,
    ts_ms: u64,
    segment: u32,
    offset: u64,
    entries: Vec<pb::ModelUsage>,
}

/// The word of a `TurnStatus` for the column `usage_turn.status`.
fn turn_status_name(status: pb::TurnStatus) -> &'static str {
    match status {
        pb::TurnStatus::Completed => "completed",
        pb::TurnStatus::Interrupted => "interrupted",
        pb::TurnStatus::Failed => "failed",
        pb::TurnStatus::MaxTurns => "max_turns",
        pb::TurnStatus::Unspecified => "",
    }
}

/// The word of a `ToolStatus` for the column `tool_call.status`.
fn tool_status_name(status: pb::ToolStatus) -> &'static str {
    match status {
        pb::ToolStatus::Completed => "completed",
        pb::ToolStatus::Failed => "failed",
        pb::ToolStatus::Declined => "declined",
        pb::ToolStatus::Cancelled => "cancelled",
        _ => "",
    }
}

/// `mcp:<server>` for a name `mcp__<server>__<tool>`, else `builtin`.
fn source_of(name: &str) -> String {
    match name.strip_prefix("mcp__").and_then(|rest| rest.split_once("__")) {
        Some((server, tool)) if !server.is_empty() && !tool.is_empty() => format!("mcp:{server}"),
        _ => "builtin".to_string(),
    }
}

/// A window of a limit event becomes a row.
fn limit_row(context: &FoldContext, event: &pb::AgentEvent, source: &str, window: &pb::LimitWindow) -> LimitSampleRow {
    LimitSampleRow {
        ts_ms: event.ts_ms,
        account: context.account.clone(),
        agent: context.kind.name().to_string(),
        window: window.id.clone(),
        used_percent: window.used_percent,
        resets_at_ms: if window.resets_at_ms == 0 {
            None
        } else {
            Some(window.resets_at_ms)
        },
        status: window.status.clone(),
        source: source.to_string(),
        trigger: "event".to_string(),
        chat_id: Some(context.chat_id.clone()),
        turn_id: if event.turn_id.is_empty() {
            None
        } else {
            Some(event.turn_id.clone())
        },
    }
}

pub fn fold(context: &FoldContext, events: &[pb::AgentEvent]) -> UsageRows {
    let mut rows = UsageRows::default();
    let mut agent_version = context.agent_version.clone();
    let mut pending: Option<PendingTurn> = None;
    let mut starts: HashMap<String, ToolStart> = HashMap::new();
    let mut item_request: HashMap<String, String> = HashMap::new();
    let mut request_outcome: HashMap<String, String> = HashMap::new();

    for event in events {
        // A transient event is not in the journal: it makes no row.
        let Some(raw) = event.raw_ref.as_ref() else {
            continue;
        };
        let Some(body) = event.body.as_ref() else {
            continue;
        };
        match body {
            Body::SessionStarted(session) => {
                agent_version = session.agent_version.clone();
            }
            Body::UsageUpdated(usage) => {
                // The `usage_updated` of a `result` holds the entries of its
                // turn. The one of an `assistant` frame has none: it never
                // replaces what we keep.
                if !event.turn_id.is_empty() && !usage.turn.is_empty() {
                    pending = Some(PendingTurn {
                        turn_id: event.turn_id.clone(),
                        ts_ms: event.ts_ms,
                        segment: raw.segment,
                        offset: raw.offset,
                        entries: usage.turn.clone(),
                    });
                }
            }
            Body::TurnCompleted(done) => {
                if let Some(turn) = &pending
                    && turn.turn_id == event.turn_id
                {
                    for entry in &turn.entries {
                        rows.turns.push(UsageTurnRow {
                            chat_id: context.chat_id.clone(),
                            turn_id: turn.turn_id.clone(),
                            model: entry.model.clone(),
                            ts_ms: turn.ts_ms,
                            organization_id: context.organization_id.clone(),
                            workspace_id: context.workspace_id.clone(),
                            agent: context.agent.clone(),
                            agent_version: agent_version.clone(),
                            account: context.account.clone(),
                            subagent_of: None,
                            input_new: entry.input_new,
                            cache_read: entry.cache_read,
                            cache_write: entry.cache_write,
                            output: entry.output,
                            reasoning: entry.reasoning,
                            cost_reported_usd: entry.cost_reported_usd,
                            duration_ms: done.duration_ms,
                            status: turn_status_name(done.status()).to_string(),
                            segment: turn.segment,
                            offset: turn.offset,
                        });
                    }
                    pending = None;
                }
            }
            Body::ItemCompleted(done) => {
                let Some(item) = done.item.as_ref() else {
                    continue;
                };
                // An item of another kind is no tool call.
                if item.kind() != pb::ItemKind::ToolCall {
                    continue;
                }
                match item.status() {
                    pb::ToolStatus::Running => {
                        starts.insert(
                            event.item_id.clone(),
                            ToolStart {
                                ts_ms: event.ts_ms,
                                name: item.name.clone(),
                                input_bytes: item.input_json.len() as u64,
                            },
                        );
                    }
                    status
                    @ (pb::ToolStatus::Completed | pb::ToolStatus::Failed | pb::ToolStatus::Declined | pb::ToolStatus::Cancelled) => {
                        let start = starts.get(&event.item_id);
                        let tool = if item.name.is_empty() {
                            start.map(|start| start.name.clone()).unwrap_or_default()
                        } else {
                            item.name.clone()
                        };
                        let duration_ms = start.map(|start| event.ts_ms.saturating_sub(start.ts_ms));
                        let input_bytes = start.map(|start| start.input_bytes).unwrap_or(0);
                        let approval = item_request
                            .get(&event.item_id)
                            .and_then(|request| request_outcome.get(request))
                            .cloned();
                        let source = source_of(&tool);
                        rows.tools.push(ToolCallRow {
                            chat_id: context.chat_id.clone(),
                            turn_id: event.turn_id.clone(),
                            item_id: event.item_id.clone(),
                            ts_ms: event.ts_ms,
                            tool,
                            source,
                            duration_ms,
                            status: tool_status_name(status).to_string(),
                            approval,
                            input_bytes,
                            output_bytes: item.output.len() as u64,
                        });
                    }
                    _ => {}
                }
            }
            Body::ApprovalRequested(request) => {
                item_request.insert(event.item_id.clone(), request.request_id.clone());
            }
            Body::ApprovalResolved(resolved) => {
                request_outcome.insert(
                    resolved.request_id.clone(),
                    crate::notes::outcome_name(resolved.outcome()).to_string(),
                );
            }
            Body::RatelimitUpdated(rate) => {
                for window in &rate.windows {
                    rows.limits.push(limit_row(context, event, &rate.source, window));
                }
            }
            _ => {}
        }
    }
    rows
}

#[cfg(test)]
mod tests {
    use super::*;
    use bastion_protocol::pb::agent_event::Body;

    fn context() -> FoldContext {
        FoldContext {
            chat_id: "chat-1".into(),
            organization_id: "org-1".into(),
            workspace_id: "ws-1".into(),
            agent: "claude".into(),
            kind: AgentKind::Claude,
            agent_version: String::new(),
            account: "a".into(),
        }
    }

    fn event(ts_ms: u64, turn_id: &str, item_id: &str, body: Body) -> pb::AgentEvent {
        pb::AgentEvent {
            seq: ts_ms,
            ts_ms,
            turn_id: turn_id.into(),
            item_id: item_id.into(),
            raw_ref: Some(pb::RecordRef {
                segment: 2,
                offset: ts_ms * 100,
            }),
            body: Some(body),
        }
    }

    fn usage(ts_ms: u64, turn_id: &str) -> pb::AgentEvent {
        event(
            ts_ms,
            turn_id,
            "",
            Body::UsageUpdated(pb::UsageUpdated {
                context_used: None,
                model: String::new(),
                turn: vec![pb::ModelUsage {
                    model: "haiku".into(),
                    input_new: Some(1),
                    ..Default::default()
                }],
            }),
        )
    }

    fn completed(ts_ms: u64, turn_id: &str) -> pb::AgentEvent {
        event(
            ts_ms,
            turn_id,
            "",
            Body::TurnCompleted(pb::TurnCompleted {
                status: pb::TurnStatus::Completed as i32,
                ..Default::default()
            }),
        )
    }

    fn tool(ts_ms: u64, item_id: &str, kind: pb::ItemKind, status: pb::ToolStatus, name: &str) -> pb::AgentEvent {
        event(
            ts_ms,
            "t1",
            item_id,
            Body::ItemCompleted(pb::ItemCompleted {
                item: Some(pb::Item {
                    item_id: item_id.into(),
                    kind: kind as i32,
                    name: name.into(),
                    status: status as i32,
                    ..Default::default()
                }),
            }),
        )
    }

    fn requested(ts_ms: u64, item_id: &str, request_id: &str) -> pb::AgentEvent {
        event(
            ts_ms,
            "t1",
            item_id,
            Body::ApprovalRequested(pb::ApprovalRequested {
                request_id: request_id.into(),
                ..Default::default()
            }),
        )
    }

    fn resolved(ts_ms: u64, request_id: &str, outcome: pb::ApprovalOutcome) -> pb::AgentEvent {
        event(
            ts_ms,
            "t1",
            "",
            Body::ApprovalResolved(pb::ApprovalResolved {
                request_id: request_id.into(),
                outcome: outcome as i32,
                by: pb::ApprovalBy::User as i32,
            }),
        )
    }

    /// CONTRACTS-5.md 12.1: the usage of a turn is of the agent entry, a
    /// limit of the kind.
    #[test]
    fn s5e_usage_turn_holds_the_agent_and_limit_sample_the_kind() {
        let local = FoldContext {
            agent: "codex-local".into(),
            kind: AgentKind::Codex,
            ..context()
        };
        let limit = event(
            12,
            "t1",
            "",
            Body::RatelimitUpdated(pb::RateLimitUpdated {
                windows: vec![pb::LimitWindow {
                    id: "codex:primary:300".into(),
                    ..Default::default()
                }],
                source: "event".into(),
            }),
        );
        let rows = fold(&local, &[usage(10, "t1"), limit, completed(13, "t1")]);
        assert_eq!(rows.turns.len(), 1);
        assert_eq!(rows.turns[0].agent, "codex-local");
        assert_eq!(rows.limits.len(), 1);
        assert_eq!(rows.limits[0].agent, "codex");
    }

    #[test]
    fn e35_the_newest_approval_request_of_a_call_counts() {
        let events = [
            tool(10, "toolu_1", pb::ItemKind::ToolCall, pb::ToolStatus::Running, "Write"),
            requested(11, "toolu_1", "r1"),
            resolved(12, "r1", pb::ApprovalOutcome::AllowOnce),
            requested(13, "toolu_1", "r2"),
            resolved(14, "r2", pb::ApprovalOutcome::Deny),
            tool(20, "toolu_1", pb::ItemKind::ToolCall, pb::ToolStatus::Completed, "Write"),
        ];
        let rows = fold(&context(), &events);
        assert_eq!(rows.tools.len(), 1);
        assert_eq!(rows.tools[0].approval.as_deref(), Some("deny"));
    }

    #[test]
    fn e35_a_turn_completed_of_another_turn_gives_no_row() {
        let events = [usage(10, "t1"), completed(10, "t2")];
        assert_eq!(fold(&context(), &events).turns, []);
        // The usage of `t1` is still there for the end of `t1`.
        let events = [usage(10, "t1"), completed(10, "t2"), completed(11, "t1")];
        let rows = fold(&context(), &events);
        assert_eq!(rows.turns.len(), 1);
        assert_eq!(rows.turns[0].turn_id, "t1");
    }

    #[test]
    fn e35_a_user_message_inside_a_call_changes_nothing() {
        let without = [
            tool(10, "toolu_1", pb::ItemKind::ToolCall, pb::ToolStatus::Running, "Read"),
            tool(40, "toolu_1", pb::ItemKind::ToolCall, pb::ToolStatus::Completed, "Read"),
        ];
        let with = [
            tool(10, "toolu_1", pb::ItemKind::ToolCall, pb::ToolStatus::Running, "Read"),
            tool(20, "msg_1", pb::ItemKind::UserMessage, pb::ToolStatus::Completed, ""),
            tool(40, "toolu_1", pb::ItemKind::ToolCall, pb::ToolStatus::Completed, "Read"),
        ];
        assert_eq!(fold(&context(), &with), fold(&context(), &without));
        assert_eq!(fold(&context(), &without).tools[0].duration_ms, Some(30));
    }
}
