//! What the three decoders share besides the rows of the notes
//! (`crate::notes_events`): the load of a state and the start of `push`,
//! the events of one line, the item of a tool call, the rows of an approval
//! request and of its cancel, the end of a turn, and the usage limit of a
//! turn (Claude and Codex).
//!
//! It moved out of the three decoders with no change of an event and of a
//! stored state (fix wave of 25 Nov 2026): each decoder keeps its own state
//! and calls these on it.

use bastion_protocol::pb;
use bastion_protocol::pb::agent_event::Body;
use serde::de::DeserializeOwned;
use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::decode::DecodeError;
use crate::notes_events::{NoteState, make};

pub(crate) type Events = Vec<pb::AgentEvent>;

// ------------------------------------------------------------ the state

/// The state of a decoder from the text that its `state` gave. `State` for
/// a text that does not parse as one, `Version` for a state whose
/// `decoder_version` is not `version`.
pub(crate) fn load_state<S: DeserializeOwned>(text: &str, version: u32) -> Result<S, DecodeError> {
    let value: Value = serde_json::from_str(text)?;
    if let Some(found) = value.get("decoder_version").and_then(Value::as_u64)
        && found != u64::from(version)
    {
        let found = u32::try_from(found).unwrap_or(u32::MAX);
        return Err(DecodeError::Version { found, known: version });
    }
    Ok(serde_json::from_value(value)?)
}

/// The payload of a record, parsed once (`decode::parse`), when it is one
/// JSON object. `None` for any other bytes, which give `raw` `not_json`:
/// not UTF-8, not JSON, an array, a number, JSON nested too deep for
/// `serde_json`.
pub(crate) fn object_of(parsed: Option<&Value>) -> Option<&Value> {
    parsed.filter(|value| value.is_object())
}

// ------------------------------------------------------------ one event

/// `session_state` with this state.
pub(crate) fn session_state(ts_ms: u64, turn_id: &str, raw_ref: Option<pb::RecordRef>, state: pb::SessionState) -> pb::AgentEvent {
    make(
        ts_ms,
        turn_id,
        "",
        raw_ref,
        Body::SessionState(pb::SessionStateChanged { state: state as i32 }),
    )
}

/// A `notice` with no action and no subject.
pub(crate) fn notice(ts_ms: u64, turn_id: &str, raw_ref: Option<pb::RecordRef>, level: pb::NoticeLevel, text: String) -> pb::AgentEvent {
    make(
        ts_ms,
        turn_id,
        "",
        raw_ref,
        Body::Notice(pb::Notice {
            level: level as i32,
            text,
            ..Default::default()
        }),
    )
}

/// The `notice` of an agent request that the engine does not support
/// (CONTRACTS-5.md 5.8, 7.6).
pub(crate) fn not_supported(ts_ms: u64, turn_id: &str, raw_ref: Option<pb::RecordRef>, method: &str) -> pb::AgentEvent {
    let text = format!("The agent asked for something that Bastion does not support yet ({method}).");
    notice(ts_ms, turn_id, raw_ref, pb::NoticeLevel::Warning, text)
}

/// `approval_resolved` of one request.
pub(crate) fn resolved(
    ts_ms: u64,
    turn_id: &str,
    raw_ref: Option<pb::RecordRef>,
    request_id: String,
    outcome: pb::ApprovalOutcome,
    by: pb::ApprovalBy,
) -> pb::AgentEvent {
    make(
        ts_ms,
        turn_id,
        "",
        raw_ref,
        Body::ApprovalResolved(pb::ApprovalResolved {
            request_id,
            outcome: outcome as i32,
            by: by as i32,
        }),
    )
}

/// A transient `item_started`: the event has the ID of the item.
pub(crate) fn item_started(ts_ms: u64, turn_id: &str, item: pb::Item) -> pb::AgentEvent {
    let item_id = item.item_id.clone();
    make(
        ts_ms,
        turn_id,
        &item_id,
        None,
        Body::ItemStarted(pb::ItemStarted { item: Some(item) }),
    )
}

/// `item_updated`: the event has the ID of the item.
pub(crate) fn item_updated(ts_ms: u64, turn_id: &str, raw_ref: Option<pb::RecordRef>, item: pb::Item) -> pb::AgentEvent {
    let item_id = item.item_id.clone();
    make(
        ts_ms,
        turn_id,
        &item_id,
        raw_ref,
        Body::ItemUpdated(pb::ItemUpdated { item: Some(item) }),
    )
}

/// `item_completed`: the event has the ID of the item.
pub(crate) fn item_completed(ts_ms: u64, turn_id: &str, raw_ref: Option<pb::RecordRef>, item: pb::Item) -> pb::AgentEvent {
    let item_id = item.item_id.clone();
    make(
        ts_ms,
        turn_id,
        &item_id,
        raw_ref,
        Body::ItemCompleted(pb::ItemCompleted { item: Some(item) }),
    )
}

/// The item of a tool call, with no input, no output and no parent: the
/// caller adds what it has.
pub(crate) fn tool_item(item_id: &str, name: &str, tool_kind: i32, title: &str, status: pb::ToolStatus) -> pb::Item {
    pb::Item {
        item_id: item_id.to_string(),
        kind: pb::ItemKind::ToolCall as i32,
        name: name.to_string(),
        tool_kind,
        title: title.to_string(),
        status: status as i32,
        ..Default::default()
    }
}

// ------------------------------------------------------------ approvals

/// The rows of an approval request of the agent: `approval_requested`,
/// then the `item_updated` of its tool call with `AWAITING_APPROVAL` when
/// `item` is given, then `session_state` `REQUIRES_ACTION`.
pub(crate) fn approval_asked(
    ts_ms: u64,
    turn_id: &str,
    raw_ref: Option<pb::RecordRef>,
    item_id: &str,
    requested: pb::ApprovalRequested,
    item: Option<pb::Item>,
) -> Events {
    let mut events = vec![make(ts_ms, turn_id, item_id, raw_ref, Body::ApprovalRequested(requested))];
    events.extend(item.map(|item| item_updated(ts_ms, turn_id, raw_ref, item)));
    events.push(session_state(ts_ms, turn_id, raw_ref, pb::SessionState::RequiresAction));
    events
}

/// `session_state` `RUNNING` when a turn is open and no approval of it
/// waits any more.
pub(crate) fn running_again(state: &impl NoteState, ts_ms: u64, turn_id: &str, raw_ref: Option<pb::RecordRef>) -> Option<pb::AgentEvent> {
    (state.turn_open() && state.approvals().is_empty()).then(|| session_state(ts_ms, turn_id, raw_ref, pb::SessionState::Running))
}

/// The agent took back a request that the state no longer holds:
/// `approval_resolved` `CANCELLED` by `AGENT`, then `running_again`.
pub(crate) fn agent_cancelled(state: &impl NoteState, ts_ms: u64, raw_ref: Option<pb::RecordRef>, request_id: String) -> Events {
    let turn_id = state.turn_id();
    let cancelled = pb::ApprovalOutcome::Cancelled;
    let mut events = vec![resolved(ts_ms, &turn_id, raw_ref, request_id, cancelled, pb::ApprovalBy::Agent)];
    events.extend(running_again(state, ts_ms, &turn_id, raw_ref));
    events
}

// ------------------------------------------------------------ the end of a turn

/// The end of the open turn, in this order: `item_completed` `CANCELLED`
/// for each tool call with no result, `approval_resolved` `CANCELLED` by
/// `AGENT` for each pending approval, `usage_updated` when there is one,
/// `turn_completed`, `session_state` `IDLE` (CONTRACTS-3.md 5.3,
/// CONTRACTS-5.md 6.3 and 8.4). The caller then drops the turn.
pub(crate) fn close_turn(
    state: &impl NoteState,
    ts_ms: u64,
    raw_ref: Option<pb::RecordRef>,
    usage: Option<pb::UsageUpdated>,
    completed: pb::TurnCompleted,
) -> Events {
    let turn_id = state.turn_id();
    let mut events: Events = state
        .open_calls()
        .iter()
        .map(|item_id| item_completed(ts_ms, &turn_id, raw_ref, state.call_item(item_id, pb::ToolStatus::Cancelled)))
        .collect();
    for request_id in state.approvals() {
        let cancelled = pb::ApprovalOutcome::Cancelled;
        events.push(resolved(ts_ms, &turn_id, raw_ref, request_id, cancelled, pb::ApprovalBy::Agent));
    }
    events.extend(usage.map(|usage| make(ts_ms, &turn_id, "", raw_ref, Body::UsageUpdated(usage))));
    events.push(make(ts_ms, &turn_id, "", raw_ref, Body::TurnCompleted(completed)));
    events.push(session_state(ts_ms, &turn_id, raw_ref, pb::SessionState::Idle));
    events
}

// ------------------------------------------------------------ usage limits

/// What `limit_turn` gives: the newest turn, when it ended at a usage limit
/// and no turn started since (CONTRACTS-6.md 9.2).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LimitTurn {
    pub turn_id: String,
    /// The turn made an item of the agent: its work is in the transcript,
    /// and the agent must not get the same prompt again.
    pub worked: bool,
    /// The chat is in `LIMIT_WAIT`: the earliest reset of a full window of
    /// its account, or 0 when that is not known.
    pub wait: Option<u64>,
}

/// The newest turn, when it ended at a usage limit and no turn started
/// since.
#[derive(Debug, Clone, Serialize, Deserialize)]
struct LimitState {
    turn_id: String,
    worked: bool,
    /// The `resets_at_ms` of a `limit_wait` note: the chat waits.
    wait: Option<u64>,
}

/// The usage limits of the turns of a chat of Claude or Codex (CONTRACTS-6.md
/// 9.2). Flattened into the state of the decoder: its two keys stay where
/// they were.
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub(crate) struct Limits {
    limit: Option<LimitState>,
    /// The newest turn that ended: its ID, and whether the agent worked in
    /// it. A `limit_wait` note after a turn that ended at no limit waits
    /// for this one.
    last: Option<(String, bool)>,
}

impl Limits {
    /// The newest turn when it ended at a usage limit, until the next turn
    /// starts. The same live and after a reread of the journal.
    pub(crate) fn turn(&self) -> Option<LimitTurn> {
        self.limit.as_ref().map(|limit| LimitTurn {
            turn_id: limit.turn_id.clone(),
            worked: limit.worked,
            wait: limit.wait,
        })
    }

    /// A turn starts: the chat waits at no limit any more.
    pub(crate) fn turn_started(&mut self) {
        self.limit = None;
    }

    /// A turn ended at a record with a place; `limit`: at a usage limit.
    pub(crate) fn turn_ended(&mut self, turn_id: &str, worked: bool, limit: bool) {
        self.last = Some((turn_id.to_string(), worked));
        if limit {
            self.limit = Some(LimitState {
                turn_id: turn_id.to_string(),
                worked,
                wait: None,
            });
        }
    }

    /// The process ended while this turn was open.
    pub(crate) fn process_ended(&mut self, turn_id: String, worked: bool) {
        self.last = Some((turn_id, worked));
    }

    /// A `limit_wait` note. With no turn that ended at a limit before it,
    /// the chat waits for its newest turn: the engine writes the note also
    /// after a turn on a new account that failed with no answer.
    pub(crate) fn wait(&mut self, resets_at_ms: u64) {
        match self.limit.as_mut() {
            Some(limit) => limit.wait = Some(resets_at_ms),
            None => {
                let (turn_id, worked) = self.last.clone().unwrap_or((String::new(), true));
                self.limit = Some(LimitState {
                    turn_id,
                    worked,
                    wait: Some(resets_at_ms),
                });
            }
        }
    }

    /// The chat waits at a limit.
    pub(crate) fn waits(&self) -> bool {
        self.limit.as_ref().and_then(|limit| limit.wait).is_some()
    }
}

#[cfg(test)]
mod tests {
    use super::LimitTurn;
    use crate::{acp, claude, codex};

    /// States that the decoders wrote before this core: each loads, gives
    /// the same text again, and keeps its limit. Their versions are those
    /// of now: CONTRACTS-3.md 5.11 made Claude 6 and Codex 3, and 18.5
    /// Claude 7 and Codex 4, with no change of the layout.
    #[test]
    fn agent_a_state_of_before_the_shared_core_writes_the_same_bytes() {
        let claude = r#"{"decoder_version":7,"native_session_id":"s","turn":{"turn_id":"t1","prompt_id":"p1","interrupted":false,"tool_calls":{"toolu_1":{"name":"Write","title":"a.txt","parent":"","denied":false}},"approvals":{"r1":"toolu_1"},"msg_counts":{"msg_1":1},"rejected":false,"worked":true},"totals":{"m":{"input":3,"cache_read":null,"cache_write":1,"output":2,"cost":0.5}},"limit":{"turn_id":"t0","worked":false,"wait":5556},"last":["t0",false],"host":"h","account":"a"}"#;
        let decoder = claude::decode::Decoder::from_state(claude).expect("a Claude state");
        assert_eq!(decoder.state(), claude);
        let wanted = LimitTurn {
            turn_id: "t0".into(),
            worked: false,
            wait: Some(5556),
        };
        assert_eq!(decoder.limit_turn(), Some(wanted));

        let codex = r#"{"decoder_version":4,"native_session_id":"s","model":"gpt","turn":{"turn_id":"t1","prompt_id":"p1","native_turn":"n","model":"gpt","calls":{"exec-1":{"name":"shell","title":"ls","kind":4,"denied":false,"server":"","changes":null,"order":0}},"approvals":{"1:0":{"id":0,"item_id":"exec-1"},"hub-1":{"id":null,"item_id":""}},"usage":{"input_new":0,"cache_read":0,"cache_write":0,"output":0,"reasoning":0,"context_window":null,"saw":false},"worked":true,"codex_error_info":"","next_order":1},"open_requests":{"7":"turn/start"},"process_count":1,"limit":null,"last":["t0",true]}"#;
        let decoder = codex::decode::Decoder::from_state(codex).expect("a Codex state");
        assert_eq!(decoder.state(), codex);
        assert_eq!(decoder.limit_turn(), None);

        let acp = r#"{"decoder_version":2,"native_session_id":"s","agent_version":"1","image":true,"model":"m","mode":"build","has_model":true,"has_effort":true,"commands":["c"],"turn":{"turn_id":"t","prompt_id":"p","ts_ms":14885,"had_tool_call":false,"cost_seen":false,"parts":1,"open":{"message_id":"msg","n":0,"reasoning":false,"text":"pong","cut":false,"total":4},"cost_before":0.0,"tool_calls":{},"approvals":{"1:77":{"id":77,"item_id":"tc"}}},"size":200000,"costs":{"s":{"amount":0.0,"currency":"USD"}},"requests":{"5":{"method":"session/prompt","session":"s"}},"process_count":1}"#;
        let decoder = acp::decode::Decoder::from_state(acp).expect("an ACP state");
        assert_eq!(decoder.state(), acp);
    }
}
