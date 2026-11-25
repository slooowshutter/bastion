//! Card E51. The decoder of Codex: it turns the records of a chat
//! journal into the events of the schema (CONTRACTS-5.md section 6, 4.4,
//! 9.2, 12.1, 12.2 and 12.4).
//!
//! `push`, `state` and `from_state` have the signature and the six rules
//! of CONTRACTS-3.md 5.1, and the seven rules of CONTRACTS-5.md 4.4. The
//! rows of the notes are those of `crate::notes_events`: this decoder
//! implements `NoteState` on its state and calls `notes_events::push` for a
//! record with the source `Engine`. Every event gets `notes_events::bound`
//! as the last step.
//!
//! **The wire.** One JSON-RPC message for each record, with no `"jsonrpc"`
//! key (`crate::rpc`, `Dialect::Bare`). `crate::rpc::shape` tells a
//! request, a notification, an answer and an error answer apart; use it,
//! and write no second reader of the form of a message. A record of the
//! source `Sent` is a line that the engine wrote: it gives no event (6.2),
//! and a sent request is kept as an open host request (4.4 rule 3) by its
//! `id`, with its method (and for `turn/start` its `params.model`, the
//! model of the turn of 12.1).
//!
//! **The table of 6.2, row by row, with what the contract leaves to this
//! file:**
//!
//! - Every event gets the `ts_ms` of its record (4.4 rule 5) and the
//!   `turn_id` of the open turn (the engine's, from the `turn` note: 6.1),
//!   or an empty `turn_id` with no open turn. A stored event gets `at` as
//!   `raw_ref`; an event of a record with no place has none and is
//!   transient (CONTRACTS-3.md 5.1 rule 3).
//! - The rows say "stored unless the row says transient": `item_started`
//!   of an `agentMessage` and of a `reasoning` (their record has a place,
//!   and still the event has no `raw_ref`), and every `item_delta`, are
//!   transient. Every other event of a record with a place is stored.
//! - The `item_id` of an event about an item is the `id` of the Codex item
//!   (`msg_…`, `rs_…`, `exec-…`): `params.item.id` for `item/started` and
//!   `item/completed`, `params.itemId` for a delta and an approval request.
//! - `session_started` (answer to `thread/start` or `thread/resume`):
//!   `native_session_id` = `result.thread.id`, `agent_version` =
//!   `result.thread.cliVersion`, `model` = `result.model`,
//!   `permission_mode` = `result.approvalPolicy` when it is a text, else
//!   `granular`, `capabilities` = `["images", "model_list", "effort",
//!   "account", "limits"]` (3.6, in that order), always: the decoder does
//!   not know the entry. For an entry with a model provider the session
//!   manager (card E61) takes `account` and `limits` out (3.6); this file
//!   never does. Then `session_state` `IDLE`
//!   when no turn is open. The decoder keeps the thread ID as the native
//!   session and `result.model` as the model of the session. No path of the
//!   answer is read (4.4 rule 7).
//! - `item_delta` of `item/agentMessage/delta` (channel `TEXT`), of
//!   `item/reasoning/summaryTextDelta` and `item/reasoning/textDelta`
//!   (channel `REASONING`), and of `item/commandExecution/outputDelta`
//!   (channel `OUTPUT`): `text` = `params.delta`, `offset` = the bytes of
//!   that channel of that item before this text (CONTRACTS-3.md 5.3). The
//!   count of those bytes is kept beside the state, never in it (a record
//!   with no place changes no state: CONTRACTS-3.md 5.1 rule 5).
//! - The tool calls of 6.4. The `item_completed` of `item/started` has the
//!   status `RUNNING` and holds `name`, `tool_kind`, `title` and
//!   `input_json`. The `item_completed` of `item/completed` holds the last
//!   status, `output`, `name`, `tool_kind` and `title`, and an empty
//!   `input_json` (a client keeps the one that it has: CONTRACTS-3.md 5.10
//!   rule 1). An `item/completed` with no `item/started` before it gives
//!   one `item_completed` with the input and the last status. A
//!   `commandExecution` with the status `declined`, or a call whose
//!   approval the owner denied (`NoteState::deny_call`), is `DECLINED`.
//!   The title of a `commandExecution` is the first line of
//!   `commandActions[0].command`, else of `command`. The title of a
//!   `fileChange` is the text after the last `/` of `changes[0].path`,
//!   then ` and <n> more` when there are `n` more changes. The title of an
//!   `mcpToolCall` is `tool`, its name `mcp__<server>__<tool>`.
//! - Approvals (9.2): `approval_requested` with `request_id` =
//!   `<n>:<id_text(id)>` (4.4 rule 4; `<n>` = the count of `process` notes
//!   so far), `options` = `[ALLOW_ONCE, DENY, DENY_AND_STOP]`, no
//!   `choices`, and the `item_id`, `tool_name`, `title`, `description` and
//!   `input_json` of the table of 9.2; then `item_updated` of the tool
//!   call with the status `AWAITING_APPROVAL` (left out when the decoder
//!   does not know the call); then `session_state` `REQUIRES_ACTION`. The
//!   item of `item_updated` is `NoteState::call_item` (no input, no
//!   output). The `input_json` of a file change is the
//!   `{"changes":[…]}` that the decoder keeps of the running `fileChange`
//!   with that `itemId` (6.4: `kind` is the text `kind.type`, and
//!   `move_path` only when `kind.move_path` is set), `{}` when it does not
//!   know it.
//! - `serverRequest/resolved` (`params.requestId`) of a pending approval:
//!   `approval_resolved` `CANCELLED` by `AGENT`, then `session_state`
//!   `RUNNING` when no other approval of the open turn is pending. For a
//!   request that is not pending (the `approval` note answered it first):
//!   none.
//! - `thread/tokenUsage/updated`: `usage_updated` with `context_used` =
//!   `params.tokenUsage.last.inputTokens`, `model` = the model of the
//!   session, an empty `turn`. The decoder adds `last` to the sums of the
//!   open turn by the formula of 12.1 and keeps `modelContextWindow`.
//! - `account/rateLimits/updated`: `ratelimit_updated` with `source`
//!   `event` and the windows of 12.2, in the order `primary`, `secondary`
//!   (`resets_at_ms` = `resetsAt` × 1,000, or 0).
//! - `error` (schema): `notice` with `params.error.message`, level
//!   `WARNING` when `params.willRetry` is true, else `ERROR`, with no
//!   action. The decoder keeps `params.error.codexErrorInfo` of the open
//!   turn when `willRetry` is false, for 12.4. With `willRetry` true, an
//!   `api_retry` follows the notice (CONTRACTS-3.md 5.11, to-do 24).
//! - `mcpServer/startupStatus/updated` with `params.name` `pitwall` and
//!   `params.status` `failed`: `notice` level `ERROR`, text "The tools of
//!   Bastion did not start in this chat.", action `retry`. Every other
//!   start notification: none.
//! - The others of 5.8 (an agent request that is not an approval): `raw`
//!   with the method as `native_type`, then `notice` level `WARNING` with
//!   "The agent asked for something that Bastion does not support yet
//!   (<method>)." and no action.
//! - An error answer to `initialize`, `thread/start`, `thread/resume`, or
//!   to another host request (not `turn/start`, not `turn/interrupt`):
//!   `notice` level `ERROR` with `error.message`, no action (the session
//!   manager writes the notice with its action).
//!
//! **The end of a turn (6.3)**, from `turn/completed` of the native turn,
//! from an error answer to `turn/start`, and before the events of the note
//! `exit` in a turn: in this order, `item_completed` `CANCELLED` for each
//! tool call of the turn with no result; `approval_resolved` `CANCELLED`
//! by `AGENT` for each pending approval (for the note `exit` these come
//! from `notes_events`, which expires them); `usage_updated` with one
//! `ModelUsage` (12.1: the model of the turn's `turn/start`, else the model
//! of the session; each bucket the sum over the frames of the turn;
//! `context_window` = the last `modelContextWindow`; `cost_reported_usd`
//! not set), **left out when the turn had no `thread/tokenUsage/updated`**;
//! `turn_completed`; `session_state` `IDLE`. `turn_completed`: the status
//! of 6.3, `duration_ms` = `turn.durationMs` (not set for an error answer
//! and for the note `exit`), `num_turns` not set, `limit` by 12.4.
//!
//! **An interrupted message** has no `item/completed` (6.3): it gives no
//! stored item. The decoder makes none for it at the end of the turn.

use std::collections::BTreeMap;

use pitwall_core::limits::{ITEM_TEXT_EVENT_MAX_BYTES, TOOL_INPUT_EVENT_MAX_BYTES};
use pitwall_protocol::pb;
use pitwall_protocol::pb::agent_event::Body;
use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::claude::decode::LimitTurn;
use crate::decode::DecodeError;
use crate::journal::{RecordRef, Source};
use crate::notes_events::{self, CUT_INPUT, NoteState, bound, cut_text, get_str, get_u64, make, raw_event};
use crate::rpc::{self, Shape};

/// Changes when the same records can give other stored events
/// (CONTRACTS-5.md 4.4).
///
/// 2: the notes `hub_approval` and `nested_run` (CONTRACTS-4.md 9 rule 9,
/// 22.6; card E417), read by `notes_events`.
/// 3: an `error` notification with `willRetry` true also gives `api_retry`
/// (CONTRACTS-3.md 5.11).
pub const DECODER_VERSION: u32 = 3;

type Events = Vec<pb::AgentEvent>;

/// What the decoder keeps of one tool call of the open turn with no result
/// yet. No output, no full input: only what a later approval or the end of
/// the turn needs.
#[derive(Debug, Clone, Serialize, Deserialize)]
struct CallState {
    name: String,
    title: String,
    /// The `pb::ToolKind` as its number.
    kind: i32,
    denied: bool,
    /// The `mcpToolCall` server (an approval of the MCP question finds it).
    server: String,
    /// The `{"changes":[…]}` of a running `fileChange`, cut as an
    /// `input_json` (6.4); `None` for another kind.
    changes: Option<String>,
    /// The order in which the call started: the newest one is the last.
    order: u64,
}

/// A pending approval of the open turn. The JSON `id` is kept to answer it
/// (4.4 rule 4).
#[derive(Debug, Clone, Serialize, Deserialize)]
struct ApprovalState {
    id: Value,
    item_id: String,
}

/// The sums of the usage of the open turn, from the `thread/tokenUsage`
/// frames (12.1).
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
struct UsageSums {
    input_new: u64,
    cache_read: u64,
    cache_write: u64,
    output: u64,
    reasoning: u64,
    context_window: Option<u64>,
    /// A `thread/tokenUsage/updated` of this turn came.
    saw: bool,
}

/// The open turn.
#[derive(Debug, Clone, Serialize, Deserialize)]
struct TurnState {
    turn_id: String,
    prompt_id: String,
    native_turn: String,
    /// The model of the turn's `turn/start`, else the model of the session.
    model: String,
    calls: BTreeMap<String, CallState>,
    approvals: BTreeMap<String, ApprovalState>,
    usage: UsageSums,
    /// The turn made an item of the agent (`assistant_text`, `reasoning` or
    /// a tool call).
    worked: bool,
    /// The `codexErrorInfo` of an `error` notification with `willRetry`
    /// false (12.4).
    codex_error_info: String,
    next_order: u64,
}

impl TurnState {
    fn fresh(turn_id: &str) -> TurnState {
        TurnState {
            turn_id: turn_id.to_string(),
            prompt_id: String::new(),
            native_turn: String::new(),
            model: String::new(),
            calls: BTreeMap::new(),
            approvals: BTreeMap::new(),
            usage: UsageSums::default(),
            worked: false,
            codex_error_info: String::new(),
            next_order: 0,
        }
    }
}

/// The newest turn, when it ended at a usage limit and no turn started
/// since (CONTRACTS-6.md 9.2).
#[derive(Debug, Clone, Serialize, Deserialize)]
struct LimitState {
    turn_id: String,
    worked: bool,
    /// The `resets_at_ms` of a `limit_wait` note: the chat waits.
    wait: Option<u64>,
}

/// The state of the decoder. The only thing that `state` writes.
#[derive(Debug, Clone, Serialize, Deserialize)]
struct State {
    decoder_version: u32,
    native_session_id: String,
    model: String,
    turn: Option<TurnState>,
    /// The sent requests with no answer yet: `id_text` -> method.
    open_requests: BTreeMap<String, String>,
    /// The count of `process` notes so far (4.4 rule 4).
    process_count: u32,
    limit: Option<LimitState>,
    /// The newest turn that ended: its ID and whether the agent worked in
    /// it. A `limit_wait` note after it waits for this one.
    last: Option<(String, bool)>,
}

/// What a decoder knows only from records with no place: the bytes of each
/// channel of each item, for the `offset` of a delta (CONTRACTS-3.md 5.3).
#[derive(Debug, Default)]
struct Stream {
    offsets: BTreeMap<(String, i32), u64>,
}

/// The decoder of one chat. It lives as long as the engine has the chat in
/// memory, across the processes of the agent.
#[derive(Debug)]
pub struct Decoder {
    state: State,
    stream: Stream,
}

impl Decoder {
    /// A decoder at the start of a chat: no session, no turn, no open
    /// request, a count of 0 `process` notes.
    pub fn new() -> Decoder {
        Decoder {
            state: State {
                decoder_version: DECODER_VERSION,
                native_session_id: String::new(),
                model: String::new(),
                turn: None,
                open_requests: BTreeMap::new(),
                process_count: 0,
                limit: None,
                last: None,
            },
            stream: Stream::default(),
        }
    }

    /// A decoder from the text that `state` gave. It then behaves as the
    /// decoder that gave the text, for every later record with a place:
    /// the same stored events, and `state` gives the same text again.
    ///
    /// `State` for a text that does not parse as a state. `Version` for a
    /// state whose `decoder_version` is not `DECODER_VERSION`.
    pub fn from_state(state: &str) -> Result<Decoder, DecodeError> {
        let value: Value = serde_json::from_str(state)?;
        if let Some(found) = value.get("decoder_version").and_then(Value::as_u64)
            && found != u64::from(DECODER_VERSION)
        {
            let found = u32::try_from(found).unwrap_or(u32::MAX);
            return Err(DecodeError::Version {
                found,
                known: DECODER_VERSION,
            });
        }
        let parsed: State = serde_json::from_value(value)?;
        Ok(Decoder {
            state: parsed,
            stream: Stream::default(),
        })
    }

    /// The state as one JSON object, with the key `decoder_version` =
    /// `DECODER_VERSION`. The same state always gives the same text (keys
    /// in a fixed order: `BTreeMap`, never `HashMap`).
    ///
    /// It holds what CONTRACTS-5.md 4.4 rule 6 lists: the native session,
    /// the model of the session, the open turn (the engine's ID, its prompt
    /// ID, its native turn, the model of its `turn/start`), the sums of the
    /// usage of the open turn and its last `modelContextWindow`, the tool
    /// calls with no result (ID, name, title, kind, if it was declined),
    /// the pending approvals (request ID, JSON `id`, item ID), the open
    /// host requests (`id` and method), the count of `process` notes, the
    /// `codexErrorInfo` of 12.4, and of a newest turn that ended at a usage
    /// limit what `limit_turn` gives. While a turn is open, and only then,
    /// the `changes` of each running file change, cut as an `input_json`
    /// (6.4). At a turn start it holds no content of the chat: no prompt,
    /// no text, no input and no output.
    pub fn state(&self) -> String {
        serde_json::to_string(&self.state).unwrap_or_default()
    }

    /// The newest turn when it ended at a usage limit (12.4: its
    /// `turn_completed` had `limit` true), until the next turn starts. The
    /// same live and after a reread of the journal: the session manager
    /// starts that turn again from it (CONTRACTS-6.md 9.2). `worked` is
    /// true when the turn made an item of the agent (`assistant_text`,
    /// `reasoning` or a tool call); `wait` is the `resets_at_ms` of a
    /// `limit_wait` note after it. As `claude::decode::Decoder::limit_turn`.
    pub fn limit_turn(&self) -> Option<LimitTurn> {
        self.state.limit.as_ref().map(|limit| LimitTurn {
            turn_id: limit.turn_id.clone(),
            worked: limit.worked,
            wait: limit.wait,
        })
    }

    /// Takes one record and returns its events, in their order. `at` is
    /// its place in the journal, or `None` for a line that is not journaled
    /// (`crate::decode::journaled`). It never fails and never panics, for
    /// any bytes: a payload that is not one JSON object gives one `raw`
    /// with the native type `not_json` (4.4 rule 1); the rows of `raw` are
    /// those of 4.4 rule 2 and 6.1.
    pub fn push(&mut self, source: Source, ts_ms: u64, payload: &[u8], at: Option<RecordRef>) -> Vec<pb::AgentEvent> {
        let raw_ref = at.map(pb::RecordRef::from);
        let parsed: Value = match serde_json::from_slice(payload) {
            Ok(value) => value,
            Err(_) => return vec![raw_event(ts_ms, "not_json", raw_ref)],
        };
        if !parsed.is_object() {
            return vec![raw_event(ts_ms, "not_json", raw_ref)];
        }
        let mut events = match source {
            Source::Engine => self.push_note(&parsed, ts_ms, raw_ref),
            Source::Sent => self.push_sent(&parsed),
            Source::Agent => self.push_frame(&parsed, ts_ms, raw_ref),
        };
        events.iter_mut().for_each(bound);
        events
    }

    // ------------------------------------------------------------ notes

    fn push_note(&mut self, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        // A `process` note starts a new process: the offsets of the deltas
        // of the process that ended are dropped (CONTRACTS-3.md 5.3).
        if get_str(obj, "pitwall") == "process" {
            self.stream.offsets.clear();
        }
        // A turn that ends by the note `exit` gets its sums before its
        // `turn_completed` (6.3). The usage is read before `notes_events`
        // drops the turn.
        let exit_usage = if get_str(obj, "pitwall") == "exit" {
            self.turn_usage_event(ts_ms, raw_ref)
        } else {
            None
        };
        match notes_events::push(&mut self.state, obj, ts_ms, raw_ref) {
            Some(mut events) => {
                // An allowed approval of a call that the decoder does not
                // know gets no `item_updated` (9.2): with no name and no end,
                // it would be a tool row that runs for ever.
                if get_str(obj, "pitwall") == "approval" {
                    events.retain(|event| !matches!(event.body, Some(Body::ItemUpdated(_))) || self.knows_call(&event.item_id));
                }
                if let Some(usage) = exit_usage {
                    match events.iter().position(|event| matches!(event.body, Some(Body::TurnCompleted(_)))) {
                        Some(at) => events.insert(at, usage),
                        None => events.push(usage),
                    }
                }
                events
            }
            None => vec![raw_event(ts_ms, "unknown", raw_ref)],
        }
    }

    // ------------------------------------------------------------ sent lines

    fn push_sent(&mut self, obj: &Value) -> Events {
        if let Shape::Request { id, method } = rpc::shape(obj) {
            if method == "turn/start" {
                let model = obj
                    .get("params")
                    .and_then(|params| params.get("model"))
                    .and_then(Value::as_str)
                    .unwrap_or("");
                if !model.is_empty()
                    && let Some(turn) = self.state.turn.as_mut()
                {
                    turn.model = model.to_string();
                }
            }
            self.state.open_requests.insert(rpc::id_text(id), method.to_string());
        }
        Vec::new()
    }

    // ------------------------------------------------------------ agent frames

    fn push_frame(&mut self, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        match rpc::shape(obj) {
            Shape::Notification { method } => self.frame_notify(obj, method, ts_ms, raw_ref),
            Shape::Request { id, method } => self.frame_request(obj, id, method, ts_ms, raw_ref),
            Shape::Result { id } => self.frame_result(obj, id, ts_ms, raw_ref),
            Shape::Error { id, message, .. } => self.frame_error_answer(obj, id, message, ts_ms, raw_ref),
            Shape::Other => vec![raw_event(ts_ms, "unknown", raw_ref)],
        }
    }

    fn frame_notify(&mut self, obj: &Value, method: &str, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let params = obj.get("params").unwrap_or(&Value::Null);
        // 6.1 rule 1: the check of the thread comes before every row of 6.2.
        if self.other_thread(params) {
            return vec![raw_event(ts_ms, &format!("other-thread/{method}"), raw_ref)];
        }
        match method {
            "thread/started"
            | "thread/status/changed"
            | "remoteControl/status/changed"
            | "thread/goal/cleared"
            | "deprecationNotice"
            | "turn/diff/updated" => Vec::new(),
            "turn/started" => self.frame_turn_started(params, ts_ms, raw_ref),
            "turn/completed" => self.frame_turn_completed(params, ts_ms, raw_ref),
            "serverRequest/resolved" => self.frame_server_request_resolved(params, ts_ms, raw_ref),
            "mcpServer/startupStatus/updated" => self.frame_mcp_startup(params, ts_ms, raw_ref),
            "error" => self.frame_error_notification(params, ts_ms, raw_ref),
            "account/rateLimits/updated" => self.frame_rate_limits(obj, ts_ms, raw_ref),
            "thread/tokenUsage/updated" => self.frame_token_usage(params, ts_ms, raw_ref),
            "item/started" | "item/completed" => self.frame_item(obj, method, ts_ms, raw_ref),
            "item/agentMessage/delta" => self.frame_delta(params, pb::DeltaChannel::Text, ts_ms),
            "item/reasoning/summaryTextDelta" | "item/reasoning/textDelta" => self.frame_delta(params, pb::DeltaChannel::Reasoning, ts_ms),
            "item/commandExecution/outputDelta" => self.frame_delta(params, pb::DeltaChannel::Output, ts_ms),
            other => vec![raw_event(ts_ms, other, raw_ref)],
        }
    }

    fn frame_request(&mut self, obj: &Value, id: &Value, method: &str, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        match method {
            "item/commandExecution/requestApproval" => self.approval(obj, id, method, ApprovalKind::Command, ts_ms, raw_ref),
            "item/fileChange/requestApproval" => self.approval(obj, id, method, ApprovalKind::FileChange, ts_ms, raw_ref),
            "mcpServer/elicitation/request" if is_mcp_approval(obj) => {
                self.approval(obj, id, method, ApprovalKind::McpTool, ts_ms, raw_ref)
            }
            other => vec![
                raw_event(ts_ms, other, raw_ref),
                make(
                    ts_ms,
                    &self.turn_id(),
                    "",
                    raw_ref,
                    Body::Notice(pb::Notice {
                        level: pb::NoticeLevel::Warning as i32,
                        text: format!("The agent asked for something that Bastion does not support yet ({other})."),
                        ..Default::default()
                    }),
                ),
            ],
        }
    }

    fn frame_result(&mut self, obj: &Value, id: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let Some(method) = self.state.open_requests.remove(&rpc::id_text(id)) else {
            return vec![raw_event(ts_ms, "response", raw_ref)];
        };
        match method.as_str() {
            "thread/start" | "thread/resume" => self.session_started(obj, ts_ms, raw_ref),
            "turn/start" => {
                let native = obj
                    .get("result")
                    .and_then(|result| result.get("turn"))
                    .and_then(|turn| turn.get("id"))
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_string();
                if !native.is_empty()
                    && let Some(turn) = self.state.turn.as_mut()
                {
                    turn.native_turn = native;
                }
                Vec::new()
            }
            // `initialize`, `turn/interrupt` and every other host request.
            _ => Vec::new(),
        }
    }

    fn frame_error_answer(&mut self, _obj: &Value, id: &Value, message: &str, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let Some(method) = self.state.open_requests.remove(&rpc::id_text(id)) else {
            return vec![raw_event(ts_ms, "response", raw_ref)];
        };
        match method.as_str() {
            "turn/start" => {
                let stored = self
                    .state
                    .turn
                    .as_ref()
                    .map(|turn| turn.codex_error_info.clone())
                    .unwrap_or_default();
                let limit = is_limit(true, "", &stored, message);
                self.end_turn(ts_ms, raw_ref, pb::TurnStatus::Failed, "agent", message, None, limit)
            }
            "turn/interrupt" => Vec::new(),
            _ => vec![make(
                ts_ms,
                &self.turn_id(),
                "",
                raw_ref,
                Body::Notice(pb::Notice {
                    level: pb::NoticeLevel::Error as i32,
                    text: message.to_string(),
                    ..Default::default()
                }),
            )],
        }
    }

    // ------------------------------------------------------------ session

    fn session_started(&mut self, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let result = obj.get("result").unwrap_or(&Value::Null);
        let thread = result.get("thread").unwrap_or(&Value::Null);
        let native_session_id = get_str(thread, "id").to_string();
        let agent_version = get_str(thread, "cliVersion").to_string();
        let model = get_str(result, "model").to_string();
        let permission_mode = result
            .get("approvalPolicy")
            .and_then(Value::as_str)
            .filter(|text| !text.is_empty())
            .unwrap_or("granular")
            .to_string();
        // An answer that leaves the thread or the model out (a later
        // `session_started`) keeps the ones of the state.
        let native_session_id = if native_session_id.is_empty() {
            self.state.native_session_id.clone()
        } else {
            native_session_id
        };
        let model = if model.is_empty() { self.state.model.clone() } else { model };
        self.state.native_session_id = native_session_id.clone();
        self.state.model = model.clone();
        let started = pb::SessionStarted {
            native_session_id,
            agent_version,
            model,
            permission_mode,
            tools: Vec::new(),
            commands: Vec::new(),
            capabilities: ["images", "model_list", "effort", "account", "limits"]
                .iter()
                .map(|name| (*name).to_string())
                .collect(),
        };
        let turn_id = self.turn_id();
        let mut events = vec![make(ts_ms, &turn_id, "", raw_ref, Body::SessionStarted(started))];
        if self.state.turn.is_none() {
            events.push(make(
                ts_ms,
                &turn_id,
                "",
                raw_ref,
                Body::SessionState(pb::SessionStateChanged {
                    state: pb::SessionState::Idle as i32,
                }),
            ));
        }
        events
    }

    // ------------------------------------------------------------ turn

    fn frame_turn_started(&mut self, params: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        if self.other_thread(params) {
            return vec![raw_event(ts_ms, "other-thread/turn/started", raw_ref)];
        }
        let native = get_str(params.get("turn").unwrap_or(&Value::Null), "id").to_string();
        if let Some(turn) = self.state.turn.as_mut() {
            if turn.native_turn.is_empty() {
                turn.native_turn = native.clone();
            }
            if turn.native_turn == native {
                return Vec::new();
            }
            return vec![raw_event(ts_ms, "other-turn/turn/started", raw_ref)];
        }
        let auto = format!("auto-{native}");
        self.state.open_turn(&auto, "");
        if let Some(turn) = self.state.turn.as_mut() {
            turn.native_turn = native;
        }
        vec![
            make(
                ts_ms,
                &auto,
                "",
                raw_ref,
                Body::TurnStarted(pb::TurnStarted { prompt_id: String::new() }),
            ),
            make(
                ts_ms,
                &auto,
                "",
                raw_ref,
                Body::SessionState(pb::SessionStateChanged {
                    state: pb::SessionState::Running as i32,
                }),
            ),
        ]
    }

    fn frame_turn_completed(&mut self, params: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let turn_obj = params.get("turn").unwrap_or(&Value::Null);
        let native = get_str(turn_obj, "id").to_string();
        // 6.1 rule 3: a `turn/completed` with no open turn, or of another
        // native turn, changes nothing.
        let closed = match &self.state.turn {
            None => true,
            Some(turn) => !turn.native_turn.is_empty() && turn.native_turn != native,
        };
        if closed {
            return vec![raw_event(ts_ms, "other-turn/turn/completed", raw_ref)];
        }
        let error = turn_obj.get("error").unwrap_or(&Value::Null);
        let codex_info = get_str(error, "codexErrorInfo");
        let message = get_str(error, "message");
        let stored = self
            .state
            .turn
            .as_ref()
            .map(|turn| turn.codex_error_info.clone())
            .unwrap_or_default();
        let (status, category) = match get_str(turn_obj, "status") {
            "completed" => (pb::TurnStatus::Completed, ""),
            "interrupted" => (pb::TurnStatus::Interrupted, ""),
            _ => (pb::TurnStatus::Failed, "agent"),
        };
        let message = if status == pb::TurnStatus::Failed { message } else { "" };
        let failed = status == pb::TurnStatus::Failed;
        let limit = failed && is_limit(failed, codex_info, &stored, message);
        let duration_ms = get_u64(turn_obj, "durationMs");
        self.end_turn(ts_ms, raw_ref, status, category, message, duration_ms, limit)
    }

    #[allow(clippy::too_many_arguments)]
    fn end_turn(
        &mut self,
        ts_ms: u64,
        raw_ref: Option<pb::RecordRef>,
        status: pb::TurnStatus,
        category: &str,
        message: &str,
        duration_ms: Option<u64>,
        limit: bool,
    ) -> Events {
        let turn_id = self.turn_id();
        let mut events = Vec::new();
        let calls: Vec<String> = self
            .state
            .turn
            .as_ref()
            .map(|turn| turn.calls.keys().cloned().collect())
            .unwrap_or_default();
        for item_id in calls {
            let item = self.state.call_item_of(&item_id, pb::ToolStatus::Cancelled);
            events.push(make(
                ts_ms,
                &turn_id,
                &item_id,
                raw_ref,
                Body::ItemCompleted(pb::ItemCompleted { item: Some(item) }),
            ));
        }
        let approvals: Vec<String> = self
            .state
            .turn
            .as_ref()
            .map(|turn| turn.approvals.keys().cloned().collect())
            .unwrap_or_default();
        for request_id in approvals {
            events.push(make(
                ts_ms,
                &turn_id,
                "",
                raw_ref,
                Body::ApprovalResolved(pb::ApprovalResolved {
                    request_id,
                    outcome: pb::ApprovalOutcome::Cancelled as i32,
                    by: pb::ApprovalBy::Agent as i32,
                }),
            ));
        }
        if let Some(usage) = self.turn_usage_event(ts_ms, raw_ref) {
            events.push(usage);
        }
        events.push(make(
            ts_ms,
            &turn_id,
            "",
            raw_ref,
            Body::TurnCompleted(pb::TurnCompleted {
                status: status as i32,
                error_category: category.to_string(),
                error_message: message.to_string(),
                duration_ms,
                num_turns: None,
                limit,
            }),
        ));
        events.push(make(
            ts_ms,
            &turn_id,
            "",
            raw_ref,
            Body::SessionState(pb::SessionStateChanged {
                state: pb::SessionState::Idle as i32,
            }),
        ));
        let worked = self.state.turn.as_ref().map(|turn| turn.worked).unwrap_or(false);
        if raw_ref.is_some() {
            self.state.last = Some((turn_id.clone(), worked));
        }
        if limit && raw_ref.is_some() {
            self.state.limit = Some(LimitState {
                turn_id,
                worked,
                wait: None,
            });
        }
        self.state.turn = None;
        // The offsets of the deltas of the turn are dropped: they live
        // beside the state and the chat does not grow with them.
        self.stream.offsets.clear();
        events
    }

    /// The `usage_updated` of the end of the open turn (12.1). `None` when
    /// the turn had no `thread/tokenUsage/updated`.
    fn turn_usage_event(&self, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Option<pb::AgentEvent> {
        let turn = self.state.turn.as_ref()?;
        if !turn.usage.saw {
            return None;
        }
        let usage = &turn.usage;
        let model = if turn.model.is_empty() {
            self.state.model.clone()
        } else {
            turn.model.clone()
        };
        let entry = pb::ModelUsage {
            model,
            input_new: Some(usage.input_new),
            cache_read: Some(usage.cache_read),
            cache_write: Some(usage.cache_write),
            output: Some(usage.output),
            reasoning: Some(usage.reasoning),
            cost_reported_usd: None,
            context_window: usage.context_window,
        };
        Some(make(
            ts_ms,
            &turn.turn_id,
            "",
            raw_ref,
            Body::UsageUpdated(pb::UsageUpdated {
                context_used: None,
                model: String::new(),
                turn: vec![entry],
            }),
        ))
    }

    // ------------------------------------------------------------ approvals

    fn approval(
        &mut self,
        obj: &Value,
        id: &Value,
        method: &str,
        kind: ApprovalKind,
        ts_ms: u64,
        raw_ref: Option<pb::RecordRef>,
    ) -> Events {
        // An approval with no open turn changes nothing: the session
        // manager answers it with a decline (6.1, 9.1 rule 1).
        if self.state.turn.is_none() {
            return vec![raw_event(ts_ms, method, raw_ref)];
        }
        let params = obj.get("params").unwrap_or(&Value::Null);
        let other = self.other_thread(params);
        let request_id = format!("{}:{}", self.state.process_count, rpc::id_text(id));
        let (mut item_id, tool_name, title, description, input_json, input_cut, known) = match kind {
            ApprovalKind::Command => {
                let item_id = get_str(params, "itemId").to_string();
                let known = self.knows_call(&item_id);
                let title = if known {
                    self.call_field(&item_id, |call| call.title.clone()).unwrap_or_default()
                } else {
                    "shell".to_string()
                };
                let input = serde_json::json!({
                    "command": get_str(params, "command"),
                    "cwd": get_str(params, "cwd"),
                });
                let (input_json, input_cut) = input_json_value(&input);
                (
                    item_id,
                    "shell".to_string(),
                    title,
                    get_str(params, "reason").to_string(),
                    input_json,
                    input_cut,
                    known,
                )
            }
            ApprovalKind::FileChange => {
                let item_id = get_str(params, "itemId").to_string();
                let known = self.knows_call(&item_id);
                let title = if known {
                    self.call_field(&item_id, |call| call.title.clone()).unwrap_or_default()
                } else {
                    "apply_patch".to_string()
                };
                let input_json = if known {
                    self.call_field(&item_id, |call| call.changes.clone())
                        .flatten()
                        .unwrap_or_else(|| "{}".to_string())
                } else {
                    "{}".to_string()
                };
                // The `changes` of the running file change were already cut
                // at the item start (6.4).
                let input_cut = input_json == CUT_INPUT;
                (
                    item_id,
                    "apply_patch".to_string(),
                    title,
                    get_str(params, "reason").to_string(),
                    input_json,
                    input_cut,
                    known,
                )
            }
            ApprovalKind::McpTool => {
                let server = get_str(params, "serverName").to_string();
                let found = self.newest_mcp_call(&server);
                let (item_id, tool, known) = match &found {
                    Some(call) => (call.0.clone(), call.1.clone(), true),
                    None => (String::new(), String::new(), false),
                };
                let tool_name = format!("mcp__{server}__{tool}");
                let input = params
                    .get("_meta")
                    .and_then(|meta| meta.get("tool_params"))
                    .cloned()
                    .unwrap_or_else(|| Value::Object(Default::default()));
                let (input_json, input_cut) = input_json_value(&input);
                (
                    item_id,
                    tool_name,
                    tool,
                    get_str(params, "message").to_string(),
                    input_json,
                    input_cut,
                    known,
                )
            }
        };
        let description = if other {
            item_id = String::new();
            format!("From a sub-agent. {description}")
        } else {
            description
        };
        let known = known && !other;
        let turn_id = self.turn_id();
        let mut events = vec![make(
            ts_ms,
            &turn_id,
            &item_id,
            raw_ref,
            Body::ApprovalRequested(pb::ApprovalRequested {
                request_id: request_id.clone(),
                tool_name,
                title,
                description,
                input_json,
                input_cut,
                options: vec![
                    pb::ApprovalOption::AllowOnce as i32,
                    pb::ApprovalOption::Deny as i32,
                    pb::ApprovalOption::DenyAndStop as i32,
                ],
                choices: Vec::new(),
                // The agent asks (CONTRACTS-4.md section 9): no server.
                server: String::new(),
            }),
        )];
        if known {
            let item = self.state.call_item_of(&item_id, pb::ToolStatus::AwaitingApproval);
            events.push(make(
                ts_ms,
                &turn_id,
                &item_id,
                raw_ref,
                Body::ItemUpdated(pb::ItemUpdated { item: Some(item) }),
            ));
        }
        events.push(make(
            ts_ms,
            &turn_id,
            "",
            raw_ref,
            Body::SessionState(pb::SessionStateChanged {
                state: pb::SessionState::RequiresAction as i32,
            }),
        ));
        if let Some(turn) = self.state.turn.as_mut() {
            turn.approvals.insert(request_id, ApprovalState { id: id.clone(), item_id });
        }
        events
    }

    fn frame_server_request_resolved(&mut self, params: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let agent_id = params.get("requestId").map(rpc::id_text).unwrap_or_default();
        let request_id = self
            .state
            .turn
            .as_ref()
            .and_then(|turn| turn.approvals.iter().find(|(_, state)| rpc::id_text(&state.id) == agent_id))
            .map(|(request_id, _)| request_id.clone());
        let Some(request_id) = request_id else {
            return Vec::new();
        };
        if let Some(turn) = self.state.turn.as_mut() {
            turn.approvals.remove(&request_id);
        }
        let turn_id = self.turn_id();
        let mut events = vec![make(
            ts_ms,
            &turn_id,
            "",
            raw_ref,
            Body::ApprovalResolved(pb::ApprovalResolved {
                request_id,
                outcome: pb::ApprovalOutcome::Cancelled as i32,
                by: pb::ApprovalBy::Agent as i32,
            }),
        )];
        let more = self.state.turn.as_ref().map(|turn| !turn.approvals.is_empty()).unwrap_or(false);
        if self.state.turn.is_some() && !more {
            events.push(make(
                ts_ms,
                &turn_id,
                "",
                raw_ref,
                Body::SessionState(pb::SessionStateChanged {
                    state: pb::SessionState::Running as i32,
                }),
            ));
        }
        events
    }

    // ------------------------------------------------------------ items

    fn frame_item(&mut self, obj: &Value, method: &str, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let params = obj.get("params").unwrap_or(&Value::Null);
        if self.other_thread(params) {
            return vec![raw_event(ts_ms, &format!("other-thread/{method}"), raw_ref)];
        }
        let item = params.get("item").unwrap_or(&Value::Null);
        let item_type = get_str(item, "type").to_string();
        let item_id = get_str(item, "id").to_string();
        let started = method == "item/started";
        match item_type.as_str() {
            "userMessage" => Vec::new(),
            "agentMessage" => self.item_agent_message(item, &item_id, started, ts_ms, raw_ref),
            "reasoning" => self.item_reasoning(item, &item_id, started, ts_ms, raw_ref),
            "commandExecution" | "fileChange" | "mcpToolCall" => self.item_tool(item, &item_type, &item_id, started, ts_ms, raw_ref),
            other => vec![raw_event(ts_ms, &format!("item/{other}"), raw_ref)],
        }
    }

    fn item_agent_message(&mut self, item: &Value, item_id: &str, started: bool, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let turn_id = self.turn_id();
        if started {
            self.mark_worked(raw_ref.is_some());
            let item = pb::Item {
                item_id: item_id.to_string(),
                kind: pb::ItemKind::AssistantText as i32,
                ..Default::default()
            };
            return vec![make(
                ts_ms,
                &turn_id,
                item_id,
                None,
                Body::ItemStarted(pb::ItemStarted { item: Some(item) }),
            )];
        }
        self.mark_worked(raw_ref.is_some());
        let (text, text_cut) = cut_text(get_str(item, "text"), ITEM_TEXT_EVENT_MAX_BYTES);
        let item = pb::Item {
            item_id: item_id.to_string(),
            kind: pb::ItemKind::AssistantText as i32,
            text,
            text_cut,
            model: self.state.model.clone(),
            ..Default::default()
        };
        vec![make(
            ts_ms,
            &turn_id,
            item_id,
            raw_ref,
            Body::ItemCompleted(pb::ItemCompleted { item: Some(item) }),
        )]
    }

    fn item_reasoning(&mut self, item: &Value, item_id: &str, started: bool, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let turn_id = self.turn_id();
        if started {
            self.mark_worked(raw_ref.is_some());
            let item = pb::Item {
                item_id: item_id.to_string(),
                kind: pb::ItemKind::Reasoning as i32,
                ..Default::default()
            };
            return vec![make(
                ts_ms,
                &turn_id,
                item_id,
                None,
                Body::ItemStarted(pb::ItemStarted { item: Some(item) }),
            )];
        }
        let summary = joined_text(item.get("summary"));
        let content = joined_text(item.get("content"));
        if summary.is_empty() && content.is_empty() {
            return Vec::new();
        }
        self.mark_worked(raw_ref.is_some());
        let text = if summary.is_empty() { content } else { summary };
        let (text, text_cut) = cut_text(&text, ITEM_TEXT_EVENT_MAX_BYTES);
        let item = pb::Item {
            item_id: item_id.to_string(),
            kind: pb::ItemKind::Reasoning as i32,
            text,
            text_cut,
            ..Default::default()
        };
        vec![make(
            ts_ms,
            &turn_id,
            item_id,
            raw_ref,
            Body::ItemCompleted(pb::ItemCompleted { item: Some(item) }),
        )]
    }

    fn item_tool(
        &mut self,
        item: &Value,
        item_type: &str,
        item_id: &str,
        started: bool,
        ts_ms: u64,
        raw_ref: Option<pb::RecordRef>,
    ) -> Events {
        let turn_id = self.turn_id();
        let (name, kind, title, changes, server, output) = match item_type {
            "commandExecution" => (
                "shell".to_string(),
                pb::ToolKind::Execute as i32,
                command_title(item),
                None,
                String::new(),
                get_str(item, "aggregatedOutput").to_string(),
            ),
            "fileChange" => (
                "apply_patch".to_string(),
                pb::ToolKind::Edit as i32,
                file_change_title(item.get("changes")),
                Some(changes_value(item.get("changes"))),
                String::new(),
                String::new(),
            ),
            _ => {
                let server = get_str(item, "server").to_string();
                let tool = get_str(item, "tool").to_string();
                (
                    format!("mcp__{server}__{tool}"),
                    pb::ToolKind::Mcp as i32,
                    tool,
                    None,
                    server,
                    mcp_output(item),
                )
            }
        };
        if started {
            self.mark_worked(raw_ref.is_some());
            let (input_json, input_cut) = tool_input(item_type, item, changes.as_ref());
            // The `changes` of a running file change are kept cut as an
            // `input_json`, for its approval (6.4).
            let changes_json = changes.as_ref().map(|_| input_json.clone());
            if let Some(turn) = self.state.turn.as_mut() {
                let order = turn.next_order;
                turn.next_order = turn.next_order.saturating_add(1);
                turn.calls.insert(
                    item_id.to_string(),
                    CallState {
                        name: name.clone(),
                        title: title.clone(),
                        kind,
                        denied: false,
                        server,
                        changes: changes_json,
                        order,
                    },
                );
            }
            let item = tool_item(
                item_id,
                &name,
                kind,
                &title,
                &input_json,
                input_cut,
                pb::ToolStatus::Running as i32,
                "",
            );
            return vec![make(
                ts_ms,
                &turn_id,
                item_id,
                raw_ref,
                Body::ItemCompleted(pb::ItemCompleted { item: Some(item) }),
            )];
        }
        self.mark_worked(raw_ref.is_some());
        let known = self.knows_call(item_id);
        let denied = self.call_field(item_id, |call| call.denied).unwrap_or(false);
        let status = if denied {
            pb::ToolStatus::Declined as i32
        } else {
            tool_status(get_str(item, "status"))
        };
        if let Some(turn) = self.state.turn.as_mut() {
            turn.calls.remove(item_id);
        }
        // An `item/completed` with no `item/started` before it still holds
        // the input of the completed item (6.4).
        let (input_json, input_cut) = if known {
            (String::new(), false)
        } else {
            tool_input(item_type, item, changes.as_ref())
        };
        let item = tool_item(item_id, &name, kind, &title, &input_json, input_cut, status, &output);
        vec![make(
            ts_ms,
            &turn_id,
            item_id,
            raw_ref,
            Body::ItemCompleted(pb::ItemCompleted { item: Some(item) }),
        )]
    }

    fn frame_delta(&mut self, params: &Value, channel: pb::DeltaChannel, ts_ms: u64) -> Events {
        if self.other_thread(params) {
            return Vec::new();
        }
        let item_id = get_str(params, "itemId").to_string();
        let text = get_str(params, "delta").to_string();
        let key = (item_id.clone(), channel as i32);
        let offset = self.stream.offsets.get(&key).copied().unwrap_or(0);
        let added = u64::try_from(text.len()).unwrap_or(u64::MAX);
        self.stream.offsets.insert(key, offset.saturating_add(added));
        vec![make(
            ts_ms,
            &self.turn_id(),
            &item_id,
            None,
            Body::ItemDelta(pb::ItemDelta {
                channel: channel as i32,
                text,
                estimated_tokens: None,
                cut: false,
                offset,
            }),
        )]
    }

    // ------------------------------------------------------------ usage and limits

    fn frame_token_usage(&mut self, params: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        if self.other_thread(params) {
            return vec![raw_event(ts_ms, "other-thread/thread/tokenUsage/updated", raw_ref)];
        }
        let token_usage = params.get("tokenUsage").unwrap_or(&Value::Null);
        let last = token_usage.get("last").unwrap_or(&Value::Null);
        let context_used = get_u64(last, "inputTokens");
        let input = get_u64(last, "inputTokens").unwrap_or(0);
        let cached = get_u64(last, "cachedInputTokens").unwrap_or(0);
        let cache_write = get_u64(last, "cacheWriteInputTokens").unwrap_or(0);
        let output = get_u64(last, "outputTokens").unwrap_or(0);
        let reasoning = get_u64(last, "reasoningOutputTokens").unwrap_or(0);
        // `cachedInputTokens` is inside `inputTokens` (12.1). A frame of a
        // fault where the cached count is above the input count must
        // saturate: subtract, never wrap, so the decoder never panics.
        let input_new = input.saturating_sub(cached).saturating_sub(cache_write);
        let output_new = output.saturating_sub(reasoning);
        let context_window = get_u64(token_usage, "modelContextWindow");
        if let Some(turn) = self.state.turn.as_mut() {
            let usage = &mut turn.usage;
            usage.saw = true;
            usage.input_new = usage.input_new.saturating_add(input_new);
            usage.cache_read = usage.cache_read.saturating_add(cached);
            usage.cache_write = usage.cache_write.saturating_add(cache_write);
            usage.output = usage.output.saturating_add(output_new);
            usage.reasoning = usage.reasoning.saturating_add(reasoning);
            if context_window.is_some() {
                usage.context_window = context_window;
            }
        }
        vec![make(
            ts_ms,
            &self.turn_id(),
            "",
            raw_ref,
            Body::UsageUpdated(pb::UsageUpdated {
                context_used,
                model: self.state.model.clone(),
                turn: Vec::new(),
            }),
        )]
    }

    fn frame_rate_limits(&mut self, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let params = obj.get("params").unwrap_or(&Value::Null);
        let limits = params.get("rateLimits").unwrap_or(&Value::Null);
        let limit_id = limits.get("limitId").and_then(Value::as_str).unwrap_or("codex").to_string();
        let reached = !limits.get("rateLimitReachedType").map(Value::is_null).unwrap_or(true)
            || limits.get("spendControlReached").and_then(Value::as_bool).unwrap_or(false);
        let at_full = ["primary", "secondary"]
            .iter()
            .any(|slot| window_percent(limits.get(*slot)) >= Some(100.0));
        let mut windows = Vec::new();
        for slot in ["primary", "secondary"] {
            let Some(window) = limits.get(slot).filter(|value| value.is_object()) else {
                continue;
            };
            let duration = get_u64(window, "windowDurationMins");
            let mut id = format!("{limit_id}:{slot}");
            if let Some(duration) = duration {
                id.push_str(&format!(":{duration}"));
            }
            let used_percent = window.get("usedPercent").and_then(Value::as_f64);
            let status = if used_percent.is_some_and(|percent| percent >= 100.0) || (reached && !at_full) {
                "limited"
            } else {
                "allowed"
            };
            windows.push(pb::LimitWindow {
                id,
                used_percent,
                resets_at_ms: get_u64(window, "resetsAt").map(|seconds| seconds.saturating_mul(1000)).unwrap_or(0),
                status: status.to_string(),
            });
        }
        vec![make(
            ts_ms,
            &self.turn_id(),
            "",
            raw_ref,
            Body::RatelimitUpdated(pb::RateLimitUpdated {
                windows,
                source: "event".to_string(),
            }),
        )]
    }

    fn frame_error_notification(&mut self, params: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        if self.other_thread(params) {
            return vec![raw_event(ts_ms, "other-thread/error", raw_ref)];
        }
        let error = params.get("error").unwrap_or(&Value::Null);
        let message = get_str(error, "message").to_string();
        let will_retry = params.get("willRetry").and_then(Value::as_bool).unwrap_or(false);
        if !will_retry && let Some(turn) = self.state.turn.as_mut() {
            // A later error of the same turn with no info does not erase
            // the one that the limit rule read (12.4).
            // Nor does a later one with another code: any error of the turn
            // that said `usageLimitExceeded` counts.
            let info = get_str(error, "codexErrorInfo");
            if !info.is_empty() && turn.codex_error_info != "usageLimitExceeded" {
                turn.codex_error_info = info.to_string();
            }
        }
        let level = if will_retry {
            pb::NoticeLevel::Warning
        } else {
            pb::NoticeLevel::Error
        };
        let retry = will_retry.then(|| api_retry_of(error, &message));
        let mut events = vec![make(
            ts_ms,
            &self.turn_id(),
            "",
            raw_ref,
            Body::Notice(pb::Notice {
                level: level as i32,
                text: message,
                ..Default::default()
            }),
        )];
        if let Some(retry) = retry {
            events.push(make(ts_ms, &self.turn_id(), "", raw_ref, Body::ApiRetry(retry)));
        }
        events
    }

    fn frame_mcp_startup(&mut self, params: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        if self.other_thread(params) {
            return vec![raw_event(ts_ms, "other-thread/mcpServer/startupStatus/updated", raw_ref)];
        }
        let name = get_str(params, "name");
        let status = get_str(params, "status");
        if name == "pitwall" && status == "failed" {
            return vec![make(
                ts_ms,
                &self.turn_id(),
                "",
                raw_ref,
                Body::Notice(pb::Notice {
                    level: pb::NoticeLevel::Error as i32,
                    text: "The tools of Bastion did not start in this chat.".to_string(),
                    action: "retry".to_string(),
                    ..Default::default()
                }),
            )];
        }
        Vec::new()
    }

    // ------------------------------------------------------------ helpers

    fn turn_id(&self) -> String {
        self.state.turn.as_ref().map(|turn| turn.turn_id.clone()).unwrap_or_default()
    }

    fn mark_worked(&mut self, stored: bool) {
        if stored && let Some(turn) = self.state.turn.as_mut() {
            turn.worked = true;
        }
    }

    fn other_thread(&self, params: &Value) -> bool {
        if self.state.native_session_id.is_empty() {
            return false;
        }
        let native = match params.get("threadId").and_then(Value::as_str) {
            Some(thread) => thread,
            None => match params.get("thread").and_then(|thread| thread.get("id")).and_then(Value::as_str) {
                Some(thread) => thread,
                None => return false,
            },
        };
        native != self.state.native_session_id
    }

    fn knows_call(&self, item_id: &str) -> bool {
        self.state.turn.as_ref().is_some_and(|turn| turn.calls.contains_key(item_id))
    }

    fn call_field<T>(&self, item_id: &str, field: impl FnOnce(&CallState) -> T) -> Option<T> {
        self.state.turn.as_ref().and_then(|turn| turn.calls.get(item_id)).map(field)
    }

    /// The newest running `mcpToolCall` of the server as `(item_id, tool)`.
    fn newest_mcp_call(&self, server: &str) -> Option<(String, String)> {
        let turn = self.state.turn.as_ref()?;
        turn.calls
            .iter()
            .filter(|(_, call)| call.kind == pb::ToolKind::Mcp as i32 && call.server == server)
            .max_by_key(|(_, call)| call.order)
            .map(|(item_id, call)| (item_id.clone(), call.title.clone()))
    }
}

impl State {
    /// The item of a tool call of the open turn with this status, from what
    /// the state keeps of it. No input, no output.
    fn call_item_of(&self, item_id: &str, status: pb::ToolStatus) -> pb::Item {
        let (name, title, kind) = self
            .turn
            .as_ref()
            .and_then(|turn| turn.calls.get(item_id))
            .map(|call| (call.name.clone(), call.title.clone(), call.kind))
            .unwrap_or_default();
        tool_item(item_id, &name, kind, &title, "", false, status as i32, "")
    }
}

/// The rows of the notes (`crate::notes_events`) on the state of Codex.
impl NoteState for State {
    fn turn_id(&self) -> String {
        self.turn.as_ref().map(|turn| turn.turn_id.clone()).unwrap_or_default()
    }

    fn turn_open(&self) -> bool {
        self.turn.is_some()
    }

    fn open_turn(&mut self, turn_id: &str, prompt_id: &str) {
        let mut turn = TurnState::fresh(turn_id);
        turn.prompt_id = prompt_id.to_string();
        turn.model = self.model.clone();
        self.turn = Some(turn);
        // A turn starts: the chat waits at no limit any more.
        self.limit = None;
    }

    fn process_started(&mut self) {
        self.process_count = self.process_count.saturating_add(1);
        self.turn = None;
        self.open_requests.clear();
    }

    /// An engine question (CONTRACTS-4.md section 9) has no request of the
    /// agent to answer: its JSON `id` is null.
    fn add_approval(&mut self, request_id: &str, item_id: &str) {
        if let Some(turn) = self.turn.as_mut() {
            turn.approvals.insert(
                request_id.to_string(),
                ApprovalState {
                    id: Value::Null,
                    item_id: item_id.to_string(),
                },
            );
        }
    }

    fn take_approval(&mut self, request_id: &str) -> Option<String> {
        self.turn
            .as_mut()
            .and_then(|turn| turn.approvals.remove(request_id))
            .map(|approval| approval.item_id)
    }

    fn approvals(&self) -> Vec<String> {
        self.turn
            .as_ref()
            .map(|turn| turn.approvals.keys().cloned().collect())
            .unwrap_or_default()
    }

    fn open_calls(&self) -> Vec<String> {
        self.turn
            .as_ref()
            .map(|turn| turn.calls.keys().cloned().collect())
            .unwrap_or_default()
    }

    fn deny_call(&mut self, item_id: &str) {
        if let Some(call) = self.turn.as_mut().and_then(|turn| turn.calls.get_mut(item_id)) {
            call.denied = true;
        }
    }

    fn call_item(&self, item_id: &str, status: pb::ToolStatus) -> pb::Item {
        self.call_item_of(item_id, status)
    }

    fn limit_wait(&mut self, resets_at_ms: u64) {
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

    fn waits(&self) -> bool {
        self.limit.as_ref().and_then(|limit| limit.wait).is_some()
    }

    fn process_ended(&mut self) {
        if let Some(turn) = self.turn.take() {
            self.last = Some((turn.turn_id, turn.worked));
        }
    }
}

impl Default for Decoder {
    fn default() -> Decoder {
        Decoder::new()
    }
}

// ------------------------------------------------------------ helpers

#[derive(Debug, Clone, Copy)]
enum ApprovalKind {
    Command,
    FileChange,
    McpTool,
}

/// 5.8: the mode `form` and `_meta.codex_approval_kind` `mcp_tool_call`.
/// Another mode is one of "the others", even with that `_meta`.
fn is_mcp_approval(obj: &Value) -> bool {
    let params = obj.get("params");
    params.and_then(|params| params.get("mode")).and_then(Value::as_str) == Some("form")
        && params
            .and_then(|params| params.get("_meta"))
            .and_then(|meta| meta.get("codex_approval_kind"))
            .and_then(Value::as_str)
            == Some("mcp_tool_call")
}

fn window_percent(window: Option<&Value>) -> Option<f64> {
    window.and_then(|window| window.get("usedPercent")).and_then(Value::as_f64)
}

fn tool_status(status: &str) -> i32 {
    match status {
        "completed" => pb::ToolStatus::Completed as i32,
        "failed" => pb::ToolStatus::Failed as i32,
        "declined" => pb::ToolStatus::Declined as i32,
        _ => pb::ToolStatus::Running as i32,
    }
}

#[allow(clippy::too_many_arguments)]
fn tool_item(item_id: &str, name: &str, kind: i32, title: &str, input_json: &str, input_cut: bool, status: i32, output: &str) -> pb::Item {
    pb::Item {
        item_id: item_id.to_string(),
        kind: pb::ItemKind::ToolCall as i32,
        name: name.to_string(),
        tool_kind: kind,
        title: title.to_string(),
        input_json: input_json.to_string(),
        input_cut,
        status,
        output: output.to_string(),
        ..Default::default()
    }
}

/// The `input_json` of a value, and true when it was cut (5.6).
fn input_json_value(value: &Value) -> (String, bool) {
    let text = value.to_string();
    if text.len() > TOOL_INPUT_EVENT_MAX_BYTES {
        (CUT_INPUT.to_string(), true)
    } else {
        (text, false)
    }
}

/// The `input_json` of a tool call (6.4), and true when it was cut (5.6).
/// A file change uses the `{"changes":[…]}` that the caller built.
fn tool_input(item_type: &str, item: &Value, changes: Option<&Value>) -> (String, bool) {
    if item_type == "fileChange" {
        return changes.map(input_json_value).unwrap_or_else(|| ("{}".to_string(), false));
    }
    let input = if item_type == "commandExecution" {
        serde_json::json!({
            "command": get_str(item, "command"),
            "cwd": get_str(item, "cwd"),
        })
    } else {
        item.get("arguments").cloned().unwrap_or(Value::Null)
    };
    input_json_value(&input)
}

fn first_line(text: &str) -> String {
    text.split('\n').next().unwrap_or("").to_string()
}

fn command_title(item: &Value) -> String {
    let command = item
        .get("commandActions")
        .and_then(Value::as_array)
        .and_then(|actions| actions.first())
        .and_then(|action| action.get("command"))
        .and_then(Value::as_str)
        .or_else(|| item.get("command").and_then(Value::as_str))
        .unwrap_or("");
    first_line(command)
}

fn file_change_title(changes: Option<&Value>) -> String {
    let Some(changes) = changes.and_then(Value::as_array) else {
        return String::new();
    };
    let Some(first) = changes.first() else {
        return String::new();
    };
    let path = first.get("path").and_then(Value::as_str).unwrap_or("");
    let name = path.rsplit('/').next().unwrap_or("");
    let more = changes.len().saturating_sub(1);
    if more == 0 {
        name.to_string()
    } else {
        format!("{name} and {more} more")
    }
}

fn changes_value(changes: Option<&Value>) -> Value {
    let list = changes.and_then(Value::as_array).cloned().unwrap_or_default();
    let out: Vec<Value> = list
        .iter()
        .map(|change| {
            let kind = change.get("kind").unwrap_or(&Value::Null);
            let mut entry = serde_json::Map::new();
            entry.insert("path".to_string(), change.get("path").cloned().unwrap_or(Value::Null));
            entry.insert("kind".to_string(), kind.get("type").cloned().unwrap_or_else(|| kind.clone()));
            entry.insert("diff".to_string(), change.get("diff").cloned().unwrap_or(Value::Null));
            if let Some(move_path) = kind.get("move_path").filter(|value| !value.is_null()) {
                entry.insert("move_path".to_string(), move_path.clone());
            }
            Value::Object(entry)
        })
        .collect();
    serde_json::json!({ "changes": out })
}

/// The output of an `mcpToolCall`: the text entries of `result.content`,
/// joined with a line end; for `failed`, `error.message` (6.4).
fn mcp_output(item: &Value) -> String {
    if get_str(item, "status") == "failed" {
        return get_str(item.get("error").unwrap_or(&Value::Null), "message").to_string();
    }
    item.get("result")
        .and_then(|result| result.get("content"))
        .and_then(Value::as_array)
        .map(|content| {
            content
                .iter()
                .filter_map(|entry| entry.get("text").and_then(Value::as_str))
                .collect::<Vec<_>>()
                .join("\n")
        })
        .unwrap_or_default()
}

/// The `api_retry` event of an `error` notification with `willRetry` true
/// (CONTRACTS-3.md 5.11): the count of its text ("Reconnecting... 2/5"),
/// else 0 and 0; the `httpStatusCode` of its `codexErrorInfo`, else 0; its
/// `additionalDetails` as the error, else its text. Codex says no wait.
fn api_retry_of(error: &Value, message: &str) -> pb::ApiRetry {
    let (attempt, max_retries) = retry_count(message).unwrap_or((0, 0));
    let error_status = error
        .get("codexErrorInfo")
        .and_then(Value::as_object)
        .and_then(|info| info.values().find_map(|variant| get_u64(variant, "httpStatusCode")))
        .map(|status| u32::try_from(status).unwrap_or(0))
        .unwrap_or(0);
    let details = get_str(error, "additionalDetails");
    pb::ApiRetry {
        attempt,
        max_retries,
        retry_delay_ms: 0,
        error_status,
        error: if details.is_empty() { message } else { details }.to_string(),
        message: message.to_string(),
    }
}

/// The first `<n>/<m>` of a text, two whole numbers: "Reconnecting...
/// 2/5" gives 2 and 5. `None` when the text has none.
fn retry_count(text: &str) -> Option<(u32, u32)> {
    text.split(|c: char| !c.is_ascii_digit() && c != '/').find_map(|word| {
        let (attempt, max) = word.split_once('/')?;
        Some((attempt.parse().ok()?, max.parse().ok()?))
    })
}

fn joined_text(list: Option<&Value>) -> String {
    list.and_then(Value::as_array)
        .map(|list| list.iter().filter_map(Value::as_str).collect::<Vec<_>>().join("\n\n"))
        .unwrap_or_default()
}

/// `TurnCompleted.limit` of a turn (CONTRACTS-6.md 9.2): the turn ended
/// `FAILED` and a `codexErrorInfo` of the turn, or of an `error`
/// notification of it with `willRetry` false, is `usageLimitExceeded`, or
/// the error message holds `usage limit` (no case). Never for
/// `contextWindowExceeded`, `rateLimitExceeded` and `sessionBudgetExceeded`.
fn is_limit(failed: bool, error_info: &str, stored_info: &str, message: &str) -> bool {
    // The code of the turn decides when it has one, else the stored one.
    let code = if error_info.is_empty() { stored_info } else { error_info };
    if !failed || ["contextWindowExceeded", "rateLimitExceeded", "sessionBudgetExceeded"].contains(&code) {
        return false;
    }
    error_info == "usageLimitExceeded" || stored_info == "usageLimitExceeded" || message.to_lowercase().contains("usage limit")
}

#[cfg(test)]
mod tests {
    use super::*;
    use pitwall_core::limits::EVENT_TEXT_MAX_BYTES;
    use serde_json::json;

    const AT: RecordRef = RecordRef { segment: 1, offset: 0 };

    fn parsed_json(text: &str) -> Value {
        serde_json::from_str(text).expect("JSON")
    }

    fn agent(decoder: &mut Decoder, message: Value) -> Events {
        decoder.push(Source::Agent, 1_000, &serde_json::to_vec(&message).expect("JSON"), Some(AT))
    }

    fn sent(decoder: &mut Decoder, message: Value) -> Events {
        decoder.push(Source::Sent, 1_000, &serde_json::to_vec(&message).expect("JSON"), Some(AT))
    }

    fn note(decoder: &mut Decoder, note: Vec<u8>) -> Events {
        decoder.push(Source::Engine, 1_000, &note, Some(AT))
    }

    fn kinds(events: &[pb::AgentEvent]) -> Vec<&'static str> {
        events
            .iter()
            .map(|event| match event.body.as_ref().expect("a body") {
                Body::TurnStarted(_) => "turn_started",
                Body::ItemCompleted(_) => "item_completed",
                Body::ItemUpdated(_) => "item_updated",
                Body::ApprovalResolved(_) => "approval_resolved",
                Body::UsageUpdated(_) => "usage_updated",
                Body::TurnCompleted(_) => "turn_completed",
                Body::SessionState(_) => "session_state",
                Body::Notice(_) => "notice",
                Body::Raw(_) => "raw",
                _ => "other",
            })
            .collect()
    }

    fn completed(item: &pb::AgentEvent) -> &pb::Item {
        match item.body.as_ref().expect("a body") {
            Body::ItemCompleted(completed) => completed.item.as_ref().expect("an item"),
            other => panic!("not item_completed: {other:?}"),
        }
    }

    fn requested(event: &pb::AgentEvent) -> &pb::ApprovalRequested {
        match event.body.as_ref().expect("a body") {
            Body::ApprovalRequested(requested) => requested,
            other => panic!("not approval_requested: {other:?}"),
        }
    }

    fn raw_of(event: &pb::AgentEvent) -> &str {
        match event.body.as_ref().expect("a body") {
            Body::Raw(raw) => &raw.native_type,
            other => panic!("not raw: {other:?}"),
        }
    }

    fn started_of(event: &pb::AgentEvent) -> &pb::SessionStarted {
        match event.body.as_ref().expect("a body") {
            Body::SessionStarted(started) => started,
            other => panic!("not session_started: {other:?}"),
        }
    }

    fn ended_of(event: &pb::AgentEvent) -> &pb::TurnCompleted {
        match event.body.as_ref().expect("a body") {
            Body::TurnCompleted(completed) => completed,
            other => panic!("not turn_completed: {other:?}"),
        }
    }

    /// The JSON `{"command":…,"cwd":…}` of a command call, as the decoder
    /// builds it, with no command.
    fn command_overhead() -> usize {
        serde_json::json!({"command": "", "cwd": ""}).to_string().len()
    }

    fn with_thread() -> Decoder {
        let mut decoder = Decoder::new();
        note(&mut decoder, crate::notes::process(1, "0.153.4", false, "a"));
        sent(&mut decoder, json!({"id":2,"method":"thread/start","params":{}}));
        agent(
            &mut decoder,
            json!({"id":2,"result":{"thread":{"id":"t","cliVersion":"0.153.4"},"model":"m","approvalPolicy":"on-request"}}),
        );
        decoder
    }

    fn open_turn(decoder: &mut Decoder, number: usize) {
        let blocks = [pb::PromptBlock {
            block: Some(pb::prompt_block::Block::Text("Go".into())),
        }];
        note(decoder, crate::notes::prompt(&format!("p{number}"), &blocks));
        note(
            decoder,
            crate::notes::turn(&format!("turn-{number}"), &format!("p{number}"), &blocks),
        );
    }

    #[test]
    fn e51_a_reasoning_with_a_summary_joins_its_entries_with_an_empty_line() {
        let mut decoder = with_thread();
        open_turn(&mut decoder, 1);
        let item = json!({"type":"reasoning","id":"rs_1","summary":["one","two"],"content":[]});
        agent(&mut decoder, json!({"method":"item/started","params":{"item":item}}));
        let events = agent(&mut decoder, json!({"method":"item/completed","params":{"item":item}}));
        assert_eq!(kinds(&events), ["item_completed"]);
        assert_eq!(completed(&events[0]).text, "one\n\ntwo");
        assert_eq!(completed(&events[0]).kind(), pb::ItemKind::Reasoning);
    }

    #[test]
    fn e51_a_reasoning_with_only_content_gives_its_entries() {
        let mut decoder = with_thread();
        open_turn(&mut decoder, 1);
        let item = json!({"type":"reasoning","id":"rs_2","summary":[],"content":["a","b"]});
        agent(&mut decoder, json!({"method":"item/started","params":{"item":item}}));
        let events = agent(&mut decoder, json!({"method":"item/completed","params":{"item":item}}));
        assert_eq!(completed(&events[0]).text, "a\n\nb");
    }

    #[test]
    fn e51_an_mcp_call_that_failed_has_the_error_message_as_its_output() {
        let mut decoder = with_thread();
        open_turn(&mut decoder, 1);
        let started =
            json!({"type":"mcpToolCall","id":"exec-1","server":"pitwall","tool":"workspace_info","status":"inProgress","arguments":{}});
        agent(&mut decoder, json!({"method":"item/started","params":{"item":started}}));
        let failed = json!({"type":"mcpToolCall","id":"exec-1","server":"pitwall","tool":"workspace_info","status":"failed","arguments":{},"error":{"message":"boom"}});
        let events = agent(&mut decoder, json!({"method":"item/completed","params":{"item":failed}}));
        assert_eq!(completed(&events[0]).status(), pb::ToolStatus::Failed);
        assert_eq!(completed(&events[0]).output, "boom");
    }

    #[test]
    fn e51_the_title_of_a_command_is_its_first_line() {
        let mut decoder = with_thread();
        open_turn(&mut decoder, 1);
        let item = json!({"type":"commandExecution","id":"exec-2","command":"fallback","status":"inProgress",
            "commandActions":[{"type":"unknown","command":"one\ntwo"}]});
        let events = agent(&mut decoder, json!({"method":"item/started","params":{"item":item}}));
        assert_eq!(completed(&events[0]).title, "one");
    }

    #[test]
    fn e51_the_end_of_a_turn_lists_the_calls_then_the_approvals_then_the_usage() {
        let mut decoder = with_thread();
        open_turn(&mut decoder, 1);
        sent(
            &mut decoder,
            json!({"id":3,"method":"turn/start","params":{"threadId":"t","input":[]}}),
        );
        agent(&mut decoder, json!({"id":3,"result":{"turn":{"id":"u","status":"inProgress"}}}));
        for id in ["exec-a", "exec-b"] {
            let item = json!({"type":"commandExecution","id":id,"command":"ls","status":"inProgress","commandActions":[{"type":"unknown","command":"ls"}]});
            agent(&mut decoder, json!({"method":"item/started","params":{"item":item}}));
        }
        agent(
            &mut decoder,
            json!({"id":0,"method":"item/commandExecution/requestApproval","params":{"itemId":"exec-a","command":"ls","cwd":"/w"}}),
        );
        let events = agent(
            &mut decoder,
            json!({"method":"turn/completed","params":{"threadId":"t","turn":{"id":"u","status":"completed","durationMs":3}}}),
        );
        assert_eq!(
            kinds(&events),
            [
                "item_completed",
                "item_completed",
                "approval_resolved",
                "turn_completed",
                "session_state"
            ]
        );
        assert_eq!(completed(&events[0]).status(), pb::ToolStatus::Cancelled);
        assert_eq!(completed(&events[1]).status(), pb::ToolStatus::Cancelled);
    }

    #[test]
    fn e51_a_cached_count_above_the_input_count_saturates() {
        let mut decoder = with_thread();
        open_turn(&mut decoder, 1);
        sent(
            &mut decoder,
            json!({"id":3,"method":"turn/start","params":{"threadId":"t","input":[]}}),
        );
        agent(&mut decoder, json!({"id":3,"result":{"turn":{"id":"u","status":"inProgress"}}}));
        // `cachedInputTokens` is inside `inputTokens`: a fault where it is
        // above must saturate, never wrap, so the decoder never panics.
        agent(
            &mut decoder,
            json!({"method":"thread/tokenUsage/updated","params":{"tokenUsage":{"last":
                {"inputTokens":5,"cachedInputTokens":10,"cacheWriteInputTokens":0,"outputTokens":3,"reasoningOutputTokens":7},
                "modelContextWindow":100}}}),
        );
        let events = agent(
            &mut decoder,
            json!({"method":"turn/completed","params":{"threadId":"t","turn":{"id":"u","status":"completed","durationMs":3}}}),
        );
        let usage = events
            .iter()
            .find_map(|event| match event.body.as_ref() {
                Some(Body::UsageUpdated(usage)) => usage.turn.first().cloned(),
                _ => None,
            })
            .expect("the usage of the turn");
        assert_eq!(usage.input_new, Some(0));
        assert_eq!(usage.output, Some(0));
        assert_eq!(usage.reasoning, Some(7));
    }

    #[test]
    fn e51_the_state_after_a_thread_start_holds_no_path_of_the_answer() {
        let mut decoder = Decoder::new();
        note(&mut decoder, crate::notes::process(1, "0.153.4", false, "a"));
        sent(&mut decoder, json!({"id":2,"method":"thread/start","params":{}}));
        agent(
            &mut decoder,
            json!({"id":2,"result":{"thread":{"id":"t","cliVersion":"0.153.4","path":"/Users/owner/.codex/sessions/secret.jsonl"},
                "model":"m","approvalPolicy":"on-request","cwd":"/Users/owner/project","instructionSources":["/Users/owner/AGENTS.md"]}}),
        );
        let state = decoder.state();
        assert!(!state.contains("/Users/owner"), "no path of the answer: {state}");
    }

    // ------------------------------------------------------------ input cut (5.6)

    #[test]
    fn e51_a_tool_input_at_the_limit_is_kept_and_one_byte_more_is_cut() {
        let overhead = command_overhead();
        let mut decoder = with_thread();
        open_turn(&mut decoder, 1);
        let exact = "x".repeat(TOOL_INPUT_EVENT_MAX_BYTES - overhead);
        let item = json!({"type":"commandExecution","id":"exec-a","command":exact,"cwd":"","status":"inProgress"});
        let events = agent(&mut decoder, json!({"method":"item/started","params":{"item":item}}));
        let kept = completed(&events[0]);
        assert_eq!(kept.input_json.len(), TOOL_INPUT_EVENT_MAX_BYTES);
        assert!(!kept.input_cut);

        let over = "x".repeat(TOOL_INPUT_EVENT_MAX_BYTES - overhead + 1);
        let item = json!({"type":"commandExecution","id":"exec-b","command":over,"cwd":"","status":"inProgress"});
        let events = agent(&mut decoder, json!({"method":"item/started","params":{"item":item}}));
        let cut = completed(&events[0]);
        assert_eq!(cut.input_json, CUT_INPUT);
        assert!(cut.input_cut);
    }

    #[test]
    fn e51_a_command_approval_input_at_the_limit_is_kept_and_one_byte_more_is_cut() {
        let overhead = command_overhead();
        let mut decoder = with_thread();
        open_turn(&mut decoder, 1);
        let exact = "x".repeat(TOOL_INPUT_EVENT_MAX_BYTES - overhead);
        let events = agent(
            &mut decoder,
            json!({"id":0,"method":"item/commandExecution/requestApproval","params":{"itemId":"exec-x","command":exact,"cwd":""}}),
        );
        let kept = requested(&events[0]);
        assert_eq!(kept.input_json.len(), TOOL_INPUT_EVENT_MAX_BYTES);
        assert!(!kept.input_cut);

        let over = "x".repeat(TOOL_INPUT_EVENT_MAX_BYTES - overhead + 1);
        let events = agent(
            &mut decoder,
            json!({"id":1,"method":"item/commandExecution/requestApproval","params":{"itemId":"exec-y","command":over,"cwd":""}}),
        );
        let cut = requested(&events[0]);
        assert_eq!(cut.input_json, CUT_INPUT);
        assert!(cut.input_cut);
    }

    #[test]
    fn e51_a_file_change_approval_input_at_the_limit_is_kept_and_one_byte_more_is_cut() {
        let item_of = |diff: String| {
            json!({"type":"fileChange","id":"exec-fc","status":"inProgress",
                "changes":[{"path":"/w/a.txt","kind":{"type":"add"},"diff":diff}]})
        };
        let probe = item_of(String::new());
        let overhead = changes_value(probe.get("changes")).to_string().len();
        let mut decoder = with_thread();
        open_turn(&mut decoder, 1);

        let exact = item_of("x".repeat(TOOL_INPUT_EVENT_MAX_BYTES - overhead));
        let events = agent(&mut decoder, json!({"method":"item/started","params":{"item":exact}}));
        let kept = completed(&events[0]);
        assert_eq!(kept.input_json.len(), TOOL_INPUT_EVENT_MAX_BYTES);
        assert!(!kept.input_cut);
        let asked = agent(
            &mut decoder,
            json!({"id":0,"method":"item/fileChange/requestApproval","params":{"itemId":"exec-fc"}}),
        );
        let kept = requested(&asked[0]);
        assert_eq!(kept.input_json.len(), TOOL_INPUT_EVENT_MAX_BYTES);
        assert!(!kept.input_cut);

        let over = item_of("x".repeat(TOOL_INPUT_EVENT_MAX_BYTES - overhead + 1));
        let events = agent(&mut decoder, json!({"method":"item/started","params":{"item":over}}));
        let cut = completed(&events[0]);
        assert_eq!(cut.input_json, CUT_INPUT);
        assert!(cut.input_cut);
        let asked = agent(
            &mut decoder,
            json!({"id":1,"method":"item/fileChange/requestApproval","params":{"itemId":"exec-fc"}}),
        );
        let cut = requested(&asked[0]);
        assert_eq!(cut.input_json, CUT_INPUT);
        assert!(cut.input_cut);
    }

    // ------------------------------------------------------------ completed without started

    #[test]
    fn e51_a_completed_tool_call_with_no_start_before_it_holds_its_input_and_last_status() {
        let mut decoder = with_thread();
        open_turn(&mut decoder, 1);
        let events = agent(
            &mut decoder,
            json!({"method":"item/completed","params":{"item":{"type":"commandExecution","id":"exec-nostart",
                "command":"echo hi","cwd":"/w","status":"completed","aggregatedOutput":"hi\n"}}}),
        );
        assert_eq!(kinds(&events), ["item_completed"]);
        let item = completed(&events[0]);
        assert_eq!(item.status(), pb::ToolStatus::Completed);
        assert_eq!(parsed_json(&item.input_json), json!({"command":"echo hi","cwd":"/w"}));
        assert_eq!(item.output, "hi\n");
        // It is not left as an open call at the end of the turn.
        let events = agent(
            &mut decoder,
            json!({"method":"turn/completed","params":{"threadId":"t","turn":{"id":"u","status":"completed","durationMs":1}}}),
        );
        assert_eq!(kinds(&events), ["turn_completed", "session_state"]);
    }

    // ------------------------------------------------------------ approvals without a turn

    #[test]
    fn e51_an_approval_with_no_open_turn_is_raw_and_stores_nothing() {
        for method in ["item/commandExecution/requestApproval", "item/fileChange/requestApproval"] {
            let mut decoder = with_thread();
            assert!(decoder.state.turn.is_none());
            let events = agent(
                &mut decoder,
                json!({"id":0,"method":method,"params":{"itemId":"exec-1","command":"ls","cwd":"/w"}}),
            );
            assert_eq!(kinds(&events), ["raw"]);
            assert_eq!(raw_of(&events[0]), method);
            assert!(decoder.state.turn.is_none());
        }
    }

    // ------------------------------------------------------------ another thread (6.1)

    #[test]
    fn e51_a_frame_of_another_thread_is_raw_before_every_row() {
        let methods = [
            "thread/started",
            "thread/status/changed",
            "turn/diff/updated",
            "serverRequest/resolved",
            "item/agentMessage/delta",
            "item/reasoning/summaryTextDelta",
            "item/commandExecution/outputDelta",
        ];
        for method in methods {
            let mut decoder = with_thread();
            open_turn(&mut decoder, 1);
            let events = agent(
                &mut decoder,
                json!({"method":method,"params":{"threadId":"sub","itemId":"m","delta":"x","requestId":0}}),
            );
            assert_eq!(kinds(&events), ["raw"], "{method}");
            assert_eq!(raw_of(&events[0]), format!("other-thread/{method}"), "{method}");
        }
    }

    // ------------------------------------------------------------ another turn (6.1)

    #[test]
    fn e51_a_turn_completed_with_no_open_turn_is_raw() {
        let mut decoder = with_thread();
        let events = agent(
            &mut decoder,
            json!({"method":"turn/completed","params":{"threadId":"t","turn":{"id":"u1","status":"completed"}}}),
        );
        assert_eq!(kinds(&events), ["raw"]);
        assert_eq!(raw_of(&events[0]), "other-turn/turn/completed");
    }

    // ------------------------------------------------------------ a later session_started

    #[test]
    fn e51_a_later_session_started_keeps_the_native_session_and_the_model() {
        let mut decoder = with_thread();
        sent(&mut decoder, json!({"id":5,"method":"thread/resume","params":{}}));
        let events = agent(
            &mut decoder,
            json!({"id":5,"result":{"thread":{"cliVersion":"0.153.4"},"approvalPolicy":"on-request"}}),
        );
        let started = started_of(&events[0]);
        assert_eq!(started.native_session_id, "t");
        assert_eq!(started.model, "m");
        assert_eq!(decoder.state.native_session_id, "t");
        assert_eq!(decoder.state.model, "m");
    }

    // ------------------------------------------------------------ the error info of a turn

    #[test]
    fn e51_a_later_error_with_no_info_does_not_erase_the_usage_limit() {
        let mut decoder = with_thread();
        open_turn(&mut decoder, 1);
        sent(
            &mut decoder,
            json!({"id":3,"method":"turn/start","params":{"threadId":"t","input":[]}}),
        );
        agent(&mut decoder, json!({"id":3,"result":{"turn":{"id":"u","status":"inProgress"}}}));
        agent(
            &mut decoder,
            json!({"method":"error","params":{"threadId":"t","turnId":"u","willRetry":false,
                "error":{"message":"You've hit your usage limit.","codexErrorInfo":"usageLimitExceeded"}}}),
        );
        agent(
            &mut decoder,
            json!({"method":"error","params":{"threadId":"t","turnId":"u","willRetry":false,"error":{"message":"gone"}}}),
        );
        let events = agent(
            &mut decoder,
            json!({"method":"turn/completed","params":{"threadId":"t","turn":{"id":"u","status":"failed","error":{"message":"stopped"},"durationMs":5}}}),
        );
        let end = events
            .iter()
            .find(|event| matches!(event.body, Some(Body::TurnCompleted(_))))
            .expect("the end");
        assert!(ended_of(end).limit);
    }

    // ------------------------------------------------------------ the offsets of a turn

    #[test]
    fn e51_the_offsets_of_a_turn_are_dropped_when_the_turn_ends_and_at_a_process() {
        let mut decoder = with_thread();
        open_turn(&mut decoder, 1);
        sent(
            &mut decoder,
            json!({"id":3,"method":"turn/start","params":{"threadId":"t","input":[]}}),
        );
        agent(&mut decoder, json!({"id":3,"result":{"turn":{"id":"u","status":"inProgress"}}}));
        for number in 0..1_000 {
            agent(
                &mut decoder,
                json!({"method":"item/agentMessage/delta","params":{"threadId":"t","itemId":format!("m{number}"),"delta":"x"}}),
            );
        }
        assert_eq!(decoder.stream.offsets.len(), 1_000);
        agent(
            &mut decoder,
            json!({"method":"turn/completed","params":{"threadId":"t","turn":{"id":"u","status":"completed","durationMs":1}}}),
        );
        assert!(decoder.stream.offsets.is_empty(), "the turn ended");

        agent(
            &mut decoder,
            json!({"method":"item/agentMessage/delta","params":{"threadId":"t","itemId":"m","delta":"x"}}),
        );
        assert!(!decoder.stream.offsets.is_empty());
        note(&mut decoder, crate::notes::process(2, "0.153.4", true, "a"));
        assert!(decoder.stream.offsets.is_empty(), "a new process");
    }

    // ------------------------------------------------------------ the edges of the text limits

    #[test]
    fn e51_an_item_text_at_the_limit_is_kept_and_one_byte_more_is_cut_at_a_char() {
        let mut decoder = with_thread();
        open_turn(&mut decoder, 1);
        let exact = "a".repeat(ITEM_TEXT_EVENT_MAX_BYTES);
        let item = json!({"type":"agentMessage","id":"msg-exact","text":exact});
        let events = agent(&mut decoder, json!({"method":"item/completed","params":{"item":item}}));
        let kept = completed(&events[0]);
        assert_eq!(kept.text.len(), ITEM_TEXT_EVENT_MAX_BYTES);
        assert!(!kept.text_cut);

        // The byte at the limit is in the middle of a two-byte character:
        // the cut ends at the character border below the limit.
        let over = format!("{}é", "a".repeat(ITEM_TEXT_EVENT_MAX_BYTES - 1));
        let item = json!({"type":"agentMessage","id":"msg-over","text":over});
        let events = agent(&mut decoder, json!({"method":"item/completed","params":{"item":item}}));
        let cut = completed(&events[0]);
        assert_eq!(cut.text.len(), ITEM_TEXT_EVENT_MAX_BYTES - 1);
        assert!(cut.text_cut);
    }

    #[test]
    fn e51_a_notice_text_at_the_limit_is_kept_and_one_byte_more_is_cut_at_a_char() {
        let mut decoder = with_thread();
        open_turn(&mut decoder, 1);
        let exact = "a".repeat(EVENT_TEXT_MAX_BYTES);
        let events = agent(
            &mut decoder,
            json!({"method":"error","params":{"threadId":"t","willRetry":false,"error":{"message":exact}}}),
        );
        let notice = match events[0].body.as_ref().expect("a body") {
            Body::Notice(notice) => notice,
            other => panic!("not a notice: {other:?}"),
        };
        assert_eq!(notice.text.len(), EVENT_TEXT_MAX_BYTES);

        let over = format!("{}é", "a".repeat(EVENT_TEXT_MAX_BYTES - 1));
        let events = agent(
            &mut decoder,
            json!({"method":"error","params":{"threadId":"t","willRetry":false,"error":{"message":over}}}),
        );
        let notice = match events[0].body.as_ref().expect("a body") {
            Body::Notice(notice) => notice,
            other => panic!("not a notice: {other:?}"),
        };
        assert_eq!(notice.text.len(), EVENT_TEXT_MAX_BYTES - 1);
    }

    // ------------------------------------------------------------ the review of 14 Nov

    fn turn_with_native(decoder: &mut Decoder) {
        open_turn(decoder, 1);
        sent(decoder, json!({"id":3,"method":"turn/start","params":{"threadId":"t","input":[]}}));
        agent(decoder, json!({"id":3,"result":{"turn":{"id":"u","status":"inProgress"}}}));
    }

    fn allowed(decoder: &mut Decoder, request_id: &str) -> Events {
        note(
            decoder,
            crate::notes::approval(request_id, pb::ApprovalOutcome::AllowOnce, pb::ApprovalBy::User),
        )
    }

    #[test]
    fn e51_an_allowed_approval_of_a_call_that_is_not_known_gives_no_item_update() {
        // Another thread (item_id empty), and an `itemId` with no `item/started`.
        for (thread, item) in [("sub", "exec-sub"), ("t", "exec-unknown")] {
            let mut decoder = with_thread();
            turn_with_native(&mut decoder);
            agent(
                &mut decoder,
                json!({"id":0,"method":"item/commandExecution/requestApproval",
                    "params":{"threadId":thread,"itemId":item,"command":"ls","cwd":"/w"}}),
            );
            let events = allowed(&mut decoder, "1:0");
            assert!(kinds(&events).contains(&"approval_resolved"), "{thread}");
            assert!(!kinds(&events).contains(&"item_updated"), "{thread}: {events:?}");
            assert!(kinds(&events).contains(&"session_state"), "{thread}: back to running");
        }
        // A call that the decoder knows still gets its `RUNNING`.
        let mut decoder = with_thread();
        turn_with_native(&mut decoder);
        let item = json!({"type":"commandExecution","id":"exec-1","command":"ls","status":"inProgress","commandActions":[{"type":"unknown","command":"ls"}]});
        agent(&mut decoder, json!({"method":"item/started","params":{"item":item}}));
        agent(
            &mut decoder,
            json!({"id":0,"method":"item/commandExecution/requestApproval","params":{"threadId":"t","itemId":"exec-1","command":"ls","cwd":"/w"}}),
        );
        let events = allowed(&mut decoder, "1:0");
        let updated = events
            .iter()
            .find(|event| matches!(event.body, Some(Body::ItemUpdated(_))))
            .expect("the update of a known call");
        assert_eq!(updated.item_id, "exec-1");
    }

    fn turn_end_limit(decoder: &mut Decoder, error: Value) -> bool {
        let events = agent(
            decoder,
            json!({"method":"turn/completed","params":{"threadId":"t","turn":{"id":"u","status":"failed","error":error,"durationMs":5}}}),
        );
        let end = events
            .iter()
            .find(|event| matches!(event.body, Some(Body::TurnCompleted(_))))
            .expect("the end");
        ended_of(end).limit
    }

    #[test]
    fn e51_the_three_other_codes_are_never_a_usage_limit_whatever_the_message() {
        for code in ["contextWindowExceeded", "rateLimitExceeded", "sessionBudgetExceeded"] {
            let mut decoder = with_thread();
            turn_with_native(&mut decoder);
            let error = json!({"message":"over the usage limit of this session","codexErrorInfo":code});
            assert!(!turn_end_limit(&mut decoder, error), "{code}");
        }
        let mut decoder = with_thread();
        turn_with_native(&mut decoder);
        assert!(turn_end_limit(&mut decoder, json!({"message":"You've hit your usage limit."})));
    }

    #[test]
    fn e51_a_later_error_with_another_code_does_not_erase_the_usage_limit() {
        let mut decoder = with_thread();
        turn_with_native(&mut decoder);
        for (message, code) in [("You've hit your usage limit.", "usageLimitExceeded"), ("other", "other")] {
            agent(
                &mut decoder,
                json!({"method":"error","params":{"threadId":"t","turnId":"u","willRetry":false,
                    "error":{"message":message,"codexErrorInfo":code}}}),
            );
        }
        assert!(turn_end_limit(&mut decoder, json!({"message":"stopped"})));
    }

    #[test]
    fn e51_an_elicitation_of_another_mode_is_not_an_approval() {
        let mut decoder = with_thread();
        turn_with_native(&mut decoder);
        let request = |mode: &str| {
            json!({"method":"mcpServer/elicitation/request","id":0,"params":{"threadId":"t","turnId":"u",
                "serverName":"pitwall","mode":mode,"message":"Open this?","_meta":{"codex_approval_kind":"mcp_tool_call"}}})
        };
        let events = agent(&mut decoder, request("url"));
        assert_eq!(raw_of(&events[0]), "mcpServer/elicitation/request");
        assert!(!events.iter().any(|event| matches!(event.body, Some(Body::ApprovalRequested(_)))));
        let events = agent(&mut decoder, request("form"));
        assert!(events.iter().any(|event| matches!(event.body, Some(Body::ApprovalRequested(_)))));
    }
}
