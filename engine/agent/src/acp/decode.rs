//! Card E52. The decoder of an ACP agent: it turns the records of a chat
//! journal into the events of the schema (CONTRACTS-5.md section 8, 4.4,
//! 9.3 and 12.1).
//!
//! `push`, `state` and `from_state` have the signature and the six rules
//! of CONTRACTS-3.md 5.1, and the seven rules of CONTRACTS-5.md 4.4. The
//! rows of the notes are those of `crate::notes_events`: this decoder
//! implements `NoteState` on its state and calls `notes_events::push` for a
//! record with the source `Engine`. Every event gets `notes_events::bound`
//! as the last step.
//!
//! **The wire.** One JSON-RPC 2.0 message for each record
//! (`crate::rpc`, `Dialect::V2`). `crate::rpc::shape` tells a request, a
//! notification, an answer and an error answer apart; use it, and write no
//! second reader of the form of a message. A record of the source `Sent`
//! gives no event (8.1); a sent request is kept as an open host request
//! (4.4 rule 3) by its `id`, with its method, and for `session/resume` and
//! `session/load` the `sessionId` that was sent. Every line of an ACP
//! agent is journaled (4.2): each record of the agent has a place.
//!
//! **The table of 8.1, with what the contract leaves to this file:**
//!
//! - Every event gets the `ts_ms` of its record and the `turn_id` of the
//!   open turn (the engine's, from the `turn` note; ACP has no turn ID),
//!   or an empty `turn_id`. A stored event gets `at` as `raw_ref`.
//! - The answer to `initialize`: no event. The decoder keeps
//!   `result.agentInfo.version` and whether
//!   `result.agentCapabilities.promptCapabilities.image` is true.
//! - `session_started` (answer to `session/new`, `session/resume`,
//!   `session/load`): `native_session_id` = `result.sessionId` (for
//!   `session/new`) or the `sessionId` of the sent request; `agent_version`
//!   = the version that `initialize` gave; `model` = `currentValue` of the
//!   entry of `result.configOptions` whose `category` is `model`, else
//!   empty; `permission_mode` = `currentValue` of the option of the
//!   category `mode`, else empty; `capabilities` = the names of 3.6 that
//!   hold now, in this order: `images` (the `initialize` answer said
//!   `image` true), `model_list` (an option of the category `model`),
//!   `effort` (an option of the category `thought_level`). Then
//!   `session_state` `IDLE` when no turn is open.
//! - The answer to `session/set_config_option`: the decoder keeps the
//!   current model and options from `result.configOptions`. When the
//!   capabilities differ from those of the last `session_started`:
//!   `session_started` again (the same fields, with the new model and
//!   capabilities), then `session_state` `IDLE` when no turn is open. Else
//!   no event.
//! - `available_commands_update`: `session_started` again with the fields
//!   of the last one and `commands` = the `name` of each entry of
//!   `availableCommands`, at most `EVENT_LIST_MAX`. It closes no part.
//! - `usage_update`: `usage_updated` with `context_used` = `used` and the
//!   current model, none when `used` is 0. The decoder keeps `size` and
//!   `cost` in both cases (12.1).
//! - The answer to a host request whose method the table names no row for
//!   (`session/list`): `raw` with the native type `response/<method>`. An
//!   answer that matches no open host request: `raw` `response` (4.4 rule
//!   2).
//! - A notification or a request with a `params.sessionId` that is not the
//!   native session of the chat: `raw` `other-session/<method>`. A chunk,
//!   a `tool_call` or a `tool_call_update` while no turn is open: `raw`
//!   `late/<sessionUpdate>`. A `session/update` of another kind: `raw`
//!   `session/update/<sessionUpdate>`. A `session/update` while a sent
//!   `session/load` has no answer yet: none (the history).
//! - `fs/write_text_file`, `fs/read_text_file`: none. Another agent
//!   request: `raw` with the method, then `notice` level `WARNING` "The
//!   agent asked for something that Bastion does not support yet
//!   (<method>)." (7.6, 5.8). An error answer to one of the five
//!   handshake requests: `notice` level `ERROR` with `error.message`.
//!
//! **Parts (8.2).** A part is a run of chunks of one kind and one
//! `messageId`. Its `item_id` is `<messageId>/<n>`, `<n>` counting the
//! parts of the turn from 0. Its first chunk gives a transient
//! `item_started` (`assistant_text` or `reasoning`, empty text), each chunk
//! a transient `item_delta` (channel `TEXT` or `REASONING`, `offset` = the
//! bytes of the part before it). A part closes at the next record of the
//! agent that is not one of its chunks, not a `usage_update` and not an
//! `available_commands_update`, at a `turn` note and at the note `exit`
//! (a record of the source `Sent` closes nothing): one stored
//! `item_completed` with the whole text (`assistant_text` with the current
//! model, or `reasoning`), with the place of the record that closed it as
//! `raw_ref`, before the events of that record. A part with an empty text
//! gives none. A text above `ITEM_TEXT_EVENT_MAX_BYTES` keeps its start
//! (cut at a character boundary) and `text_cut` is true. A chunk whose
//! `content.type` is not `text` adds nothing and gives `raw`
//! `session/update/chunk/<type>`.
//!
//! **Tool calls (8.3):** the table of 8.3 and the kinds of the ACP `kind`.
//! The `title` of the `tool_call` frame is the name (`bash`, `write`): a
//! name that starts with `pitwall_` is `mcp__pitwall__<the rest>` with the
//! kind `MCP`. `output` is the `content.text` of each entry of `content`
//! whose `type` is `content`, joined with `\n`. A call whose approval the
//! owner denied (`NoteState::deny_call`) ends `DECLINED`.
//!
//! **Approvals (9.3):** `approval_requested` with `request_id` =
//! `<n>:<id_text(id)>` (4.4 rule 4), `item_id` = `toolCall.toolCallId`,
//! `tool_name` = the name of that tool call (8.3; the decoder's, or empty
//! when it does not know it), `title` = `toolCall.title`, `description`
//! empty, `input_json` = `toolCall.rawInput`, the `choices` and `options`
//! of 9.3 (at most `APPROVAL_CHOICES_MAX` choices; `id` and `label` cut at
//! `EVENT_NAME_MAX_BYTES`; `options` = the kind of each choice once, in the
//! order of the choices; with no usable choice, no `choices` and `options`
//! = `[DENY]`); then `item_updated` with `AWAITING_APPROVAL` (left out for
//! a call that the decoder does not know); then `session_state`
//! `REQUIRES_ACTION`.
//!
//! **The end of a turn (8.4)**, from the answer or the error answer to
//! the open `session/prompt`: the parts close; `item_completed`
//! `CANCELLED` for each tool call with no last status; `approval_resolved`
//! `CANCELLED` by `AGENT` for each pending approval; `usage_updated` with
//! one `ModelUsage` (12.1: the current model; the buckets of `result.usage`
//! by the rule of the missing keys; all five not set when the turn had a
//! tool call; `context_window` = `size` of the last `usage_update`;
//! `cost_reported_usd` by the rule of 12.1), left out for the stop reason
//! `cancelled`; `turn_completed` (the stop reasons of 8.4, `duration_ms` =
//! this record's `ts_ms` minus the one of the `turn` note, `limit` false);
//! `session_state` `IDLE`. The note `exit` in a turn: the open parts close
//! first, then the rows of `notes_events`.
//!
//! **The cost of a turn (12.1)**: `cost.amount` of the last `usage_update`
//! of the turn minus the baseline, only when its `cost.currency` is `USD`
//! (else not set). The baseline is the `cost.amount` of the last
//! `usage_update` before the turn **in the same native session**: it is
//! kept across processes (a `session/resume` or `session/load` of the same
//! `sessionId` keeps it), and it is 0 when the native session of the chat
//! changes (a `session_started` with another `native_session_id`, for
//! example the answer to `session/new` after a new session) or when the
//! session had no `usage_update` yet. Never a subtraction across two native
//! sessions. A difference below zero is taken as the amount of the frame.
//!
//! NOTE: the cost was 0 in every recording, so the rule above is not proven
//! by them (CONTRACTS-5.md section 23, item 9).

use std::collections::BTreeMap;

use pitwall_core::limits::{
    APPROVAL_CHOICES_MAX, EVENT_LIST_MAX, EVENT_NAME_MAX_BYTES, ITEM_TEXT_EVENT_MAX_BYTES, TOOL_INPUT_EVENT_MAX_BYTES,
};
use pitwall_protocol::pb;
use pitwall_protocol::pb::agent_event::Body;
use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::decode::DecodeError;
use crate::journal::{RecordRef, Source};
use crate::notes_events::{self, CUT_INPUT, NoteState, bound, cut_text, get_str, get_u64, make};
use crate::rpc::{self, Shape};

/// Changes when the same records can give other stored events
/// (CONTRACTS-5.md 4.4).
///
/// 2: the notes `hub_approval` and `nested_run` (CONTRACTS-4.md 9 rule 9,
/// 22.6; card E417), read by `notes_events`.
pub const DECODER_VERSION: u32 = 2;

type Events = Vec<pb::AgentEvent>;

/// The newest `usage_update` cost of one native session (12.1). It is kept
/// across processes.
#[derive(Debug, Clone, Serialize, Deserialize)]
struct CostState {
    amount: f64,
    currency: String,
}

/// A tool call of the open turn with no last status. No input. Its title
/// is the newest one that a frame gave (4.4 rule 6): ACP sends only the
/// fields that change, and a later item of the call needs it.
#[derive(Debug, Clone, Serialize, Deserialize)]
struct ToolCall {
    name: String,
    #[serde(default)]
    title: String,
    kind: i32,
    started: bool,
    declined: bool,
}

/// A pending approval: the JSON `id` of the agent request and the item ID
/// of its tool call.
#[derive(Debug, Clone, Serialize, Deserialize)]
struct Approval {
    id: Value,
    item_id: String,
}

/// A sent request with no answer yet (4.4 rule 3).
#[derive(Debug, Clone, Serialize, Deserialize)]
struct OpenRequest {
    method: String,
    session: String,
}

/// One open message part (8.2). `text` keeps only the start, at most
/// `ITEM_TEXT_EVENT_MAX_BYTES`; `total` counts the bytes of the whole part.
#[derive(Debug, Clone, Serialize, Deserialize)]
struct Part {
    message_id: String,
    n: u32,
    reasoning: bool,
    text: String,
    cut: bool,
    total: u64,
}

/// The open turn. It is dropped when the turn closes, so the state stays
/// small and holds no content outside a turn.
#[derive(Debug, Clone, Serialize, Deserialize)]
struct TurnState {
    turn_id: String,
    prompt_id: String,
    ts_ms: u64,
    had_tool_call: bool,
    cost_seen: bool,
    parts: u32,
    open: Option<Part>,
    cost_before: Option<f64>,
    tool_calls: BTreeMap<String, ToolCall>,
    approvals: BTreeMap<String, Approval>,
}

/// The state of the decoder. The only thing that `state` writes.
#[derive(Debug, Clone, Serialize, Deserialize)]
struct State {
    decoder_version: u32,
    native_session_id: String,
    agent_version: String,
    image: bool,
    model: String,
    mode: String,
    has_model: bool,
    has_effort: bool,
    commands: Vec<String>,
    turn: Option<TurnState>,
    size: Option<u64>,
    costs: BTreeMap<String, CostState>,
    requests: BTreeMap<String, OpenRequest>,
    process_count: u32,
}

/// The decoder of one chat. It lives as long as the engine has the chat in
/// memory, across the processes of the agent.
#[derive(Debug)]
pub struct Decoder {
    state: State,
}

impl Decoder {
    /// A decoder at the start of a chat: no session, no turn, no open
    /// request, a count of 0 `process` notes.
    pub fn new() -> Decoder {
        Decoder::after(0)
    }

    /// A decoder at the start of a stretch of the chat that follows a note
    /// `agent` (CONTRACTS-14.md 3.2 rule 2): as `new`, with a count of
    /// `processes` `process` notes so far, so the request ID of an approval
    /// stays unique in the chat.
    pub fn after(processes: u32) -> Decoder {
        Decoder {
            state: State {
                decoder_version: DECODER_VERSION,
                native_session_id: String::new(),
                agent_version: String::new(),
                image: false,
                model: String::new(),
                mode: String::new(),
                has_model: false,
                has_effort: false,
                commands: Vec::new(),
                turn: None,
                size: None,
                costs: BTreeMap::new(),
                requests: BTreeMap::new(),
                process_count: processes,
            },
        }
    }

    /// The count of `process` notes of the chat so far (4.4 rule 4).
    pub fn processes(&self) -> u32 {
        self.state.process_count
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
        Ok(Decoder { state: parsed })
    }

    /// The state as one JSON object, with the key `decoder_version` =
    /// `DECODER_VERSION`. The same state always gives the same text (keys
    /// in a fixed order: `BTreeMap`, never `HashMap`).
    ///
    /// It holds what CONTRACTS-5.md 4.4 rule 6 lists: the native session,
    /// the agent version and the image capability of `initialize`, the
    /// current model, mode and capabilities, the open turn (the engine's ID,
    /// its prompt ID, the `ts_ms` of its `turn` note, whether it had a tool
    /// call, the count of its parts), the `size` and the newest `cost` of
    /// `usage_update` (the cost also of the turns before, for 12.1, with
    /// the native session it belongs to), the
    /// tool calls with no last status (ID, name, kind, whether it started
    /// to run, if it was declined), the pending approvals (request ID, JSON
    /// `id`, item ID), the open host requests (`id`, method, sent
    /// `sessionId`), the count of `process` notes. While a turn is open,
    /// and only then, the text of each open part, at most
    /// `ITEM_TEXT_EVENT_MAX_BYTES` (8.2). At a turn start it holds no
    /// content of the chat.
    pub fn state(&self) -> String {
        serde_json::to_string(&self.state).unwrap_or_default()
    }

    /// Takes one record and returns its events, in their order. `at` is
    /// its place in the journal, or `None` for a line that is not journaled
    /// (`crate::decode::journaled`). It never fails and never panics, for
    /// any bytes: a payload that is not one JSON object gives one `raw`
    /// with the native type `not_json` (4.4 rule 1).
    pub fn push(&mut self, source: Source, ts_ms: u64, payload: &[u8], at: Option<RecordRef>) -> Vec<pb::AgentEvent> {
        let raw_ref = at.map(pb::RecordRef::from);
        let parsed: Value = match serde_json::from_slice(payload) {
            Ok(value) => value,
            Err(_) => return vec![self.raw(ts_ms, "not_json", raw_ref)],
        };
        if !parsed.is_object() {
            return vec![self.raw(ts_ms, "not_json", raw_ref)];
        }
        match source {
            Source::Engine => return self.push_note(&parsed, ts_ms, raw_ref),
            Source::Sent => return self.push_sent(&parsed, ts_ms),
            Source::Agent => {}
        }
        let mut events = self.push_agent(&parsed, ts_ms, raw_ref);
        events.iter_mut().for_each(bound);
        events
    }

    // ------------------------------------------------------------ helpers

    /// The `turn_id` of the open turn, or empty.
    fn turn_id(&self) -> String {
        self.state.turn.as_ref().map(|turn| turn.turn_id.clone()).unwrap_or_default()
    }

    fn turn_open(&self) -> bool {
        self.state.turn.is_some()
    }

    /// A `raw` event with the `turn_id` of the open turn (its table row in
    /// 8.1 says no more).
    fn raw(&self, ts_ms: u64, native_type: &str, raw_ref: Option<pb::RecordRef>) -> pb::AgentEvent {
        make(
            ts_ms,
            &self.turn_id(),
            "",
            raw_ref,
            Body::Raw(pb::RawEvent {
                native_type: native_type.to_string(),
            }),
        )
    }

    /// The capabilities of 3.6 that hold now, in their order.
    fn capabilities(&self) -> Vec<String> {
        let mut caps = Vec::new();
        if self.state.image {
            caps.push("images".to_string());
        }
        if self.state.has_model {
            caps.push("model_list".to_string());
        }
        if self.state.has_effort {
            caps.push("effort".to_string());
        }
        caps
    }

    /// A `session_started` with the fields the decoder holds now and the
    /// given commands.
    fn session_started(&self, commands: Vec<String>) -> pb::SessionStarted {
        pb::SessionStarted {
            native_session_id: self.state.native_session_id.clone(),
            agent_version: self.state.agent_version.clone(),
            model: self.state.model.clone(),
            permission_mode: self.state.mode.clone(),
            capabilities: self.capabilities(),
            commands,
            tools: Vec::new(),
        }
    }

    /// Reads `category` and `currentValue` of each config option (7.2).
    fn apply_config(&mut self, options: Option<&Value>) {
        let Some(list) = options.and_then(Value::as_array) else {
            return;
        };
        let mut model = String::new();
        let mut mode = String::new();
        let mut has_model = false;
        let mut has_effort = false;
        for entry in list {
            let current = get_str(entry, "currentValue").to_string();
            match get_str(entry, "category") {
                "model" => {
                    has_model = true;
                    model = current;
                }
                "mode" => mode = current,
                "thought_level" => has_effort = true,
                _ => {}
            }
        }
        self.state.model = model;
        self.state.mode = mode;
        self.state.has_model = has_model;
        self.state.has_effort = has_effort;
    }

    /// Closes the open part, if any, with the text that came. `None` for a
    /// part with no text and for no open part.
    fn close_part(&mut self, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Option<pb::AgentEvent> {
        let model = self.state.model.clone();
        let turn = self.state.turn.as_mut()?;
        let part = turn.open.take()?;
        if part.text.is_empty() {
            return None;
        }
        let turn_id = turn.turn_id.clone();
        let item_id = format!("{}/{}", part.message_id, part.n);
        let item = pb::Item {
            item_id: item_id.clone(),
            kind: if part.reasoning {
                pb::ItemKind::Reasoning as i32
            } else {
                pb::ItemKind::AssistantText as i32
            },
            text: part.text,
            text_cut: part.cut,
            model: if part.reasoning { String::new() } else { model },
            ..Default::default()
        };
        Some(make(
            ts_ms,
            &turn_id,
            &item_id,
            raw_ref,
            Body::ItemCompleted(pb::ItemCompleted { item: Some(item) }),
        ))
    }

    /// The item of a tool call of the open turn, from what the state keeps.
    fn tool_call_item(&self, item_id: &str, status: pb::ToolStatus, output: &str) -> pb::Item {
        self.state.call_item_with(item_id, status, output)
    }

    // ------------------------------------------------------------ notes

    fn push_note(&mut self, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let kind = obj.get("pitwall").and_then(Value::as_str);
        let mut events = Vec::new();
        if matches!(kind, Some("turn") | Some("exit"))
            && let Some(mut event) = self.close_part(ts_ms, raw_ref)
        {
            bound(&mut event);
            events.push(event);
        }
        match notes_events::push(&mut self.state, obj, ts_ms, raw_ref) {
            Some(note_events) => events.extend(note_events),
            None => events.push(self.raw(ts_ms, "unknown", raw_ref)),
        }
        if kind == Some("turn")
            && let Some(turn) = self.state.turn.as_mut()
        {
            turn.ts_ms = ts_ms;
        }
        events
    }

    // ------------------------------------------------------------ sent lines

    fn push_sent(&mut self, obj: &Value, _ts_ms: u64) -> Events {
        if let Shape::Request { id, method } = rpc::shape(obj) {
            let session = obj
                .get("params")
                .map(|params| get_str(params, "sessionId").to_string())
                .unwrap_or_default();
            self.state.requests.insert(
                rpc::id_text(id),
                OpenRequest {
                    method: method.to_string(),
                    session,
                },
            );
        }
        Vec::new()
    }

    // ------------------------------------------------------------ agent frames

    fn push_agent(&mut self, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let shape = rpc::shape(obj);
        if shape == (Shape::Notification { method: "session/update" }) && self.load_open() {
            return Vec::new();
        }
        let mut events = Vec::new();
        if self.closes_part(&shape, obj)
            && let Some(event) = self.close_part(ts_ms, raw_ref)
        {
            events.push(event);
        }
        match shape {
            Shape::Request { id, method } => events.extend(self.agent_request(id, method, obj, ts_ms, raw_ref)),
            Shape::Notification { method } => events.extend(self.agent_notification(method, obj, ts_ms, raw_ref)),
            Shape::Result { id } => events.extend(self.agent_answer(id, obj, ts_ms, raw_ref)),
            Shape::Error { id, message, .. } => events.extend(self.agent_error(id, message, ts_ms, raw_ref)),
            Shape::Other => events.push(self.raw(ts_ms, "unknown", raw_ref)),
        }
        events
    }

    /// A sent `session/load` with no answer yet: the next `session/update`
    /// is the history (8.1).
    fn load_open(&self) -> bool {
        self.state.requests.values().any(|request| request.method == "session/load")
    }

    /// A record of the agent that closes an open part (8.2 rule 3).
    fn closes_part(&self, shape: &Shape, obj: &Value) -> bool {
        match shape {
            Shape::Notification { method } if *method == "session/update" => {
                let kind = obj
                    .get("params")
                    .and_then(|params| params.get("update"))
                    .and_then(|update| update.get("sessionUpdate"))
                    .and_then(Value::as_str)
                    .unwrap_or("");
                !matches!(
                    kind,
                    "agent_message_chunk" | "agent_thought_chunk" | "usage_update" | "available_commands_update"
                )
            }
            _ => true,
        }
    }

    /// The `params.sessionId` matches the native session of the chat, or
    /// there is none to check.
    fn session_ok(&self, params: &Value) -> bool {
        match params.get("sessionId").and_then(Value::as_str) {
            Some(id) => id == self.state.native_session_id,
            None => true,
        }
    }

    // ------------------------------------------------------------ notifications

    fn agent_notification(&mut self, method: &str, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let params = obj.get("params").unwrap_or(&Value::Null);
        if !self.session_ok(params) {
            return vec![self.raw(ts_ms, &format!("other-session/{method}"), raw_ref)];
        }
        if method == "session/update" {
            return self.session_update(params, ts_ms, raw_ref);
        }
        vec![self.raw(ts_ms, method, raw_ref)]
    }

    fn session_update(&mut self, params: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let update = params.get("update").unwrap_or(&Value::Null);
        let kind = get_str(update, "sessionUpdate");
        match kind {
            "agent_message_chunk" | "agent_thought_chunk" => self.chunk(kind, update, ts_ms, raw_ref),
            "usage_update" => self.usage_update(update, ts_ms, raw_ref),
            "available_commands_update" => self.available_commands(update, ts_ms, raw_ref),
            "user_message_chunk" => Vec::new(),
            "tool_call" => self.tool_call(update, ts_ms, raw_ref),
            "tool_call_update" => self.tool_call_update(update, ts_ms, raw_ref),
            other => vec![self.raw(ts_ms, &format!("session/update/{other}"), raw_ref)],
        }
    }

    fn chunk(&mut self, kind: &str, update: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        if !self.turn_open() {
            return vec![self.raw(ts_ms, &format!("late/{kind}"), raw_ref)];
        }
        let content = update.get("content").unwrap_or(&Value::Null);
        let ctype = get_str(content, "type");
        if ctype != "text" {
            return vec![self.raw(ts_ms, &format!("session/update/chunk/{ctype}"), raw_ref)];
        }
        let text = get_str(content, "text");
        let turn_id = self.turn_id();
        // A chunk with no `messageId` takes the ID of its turn, so IDs
        // never repeat across turns.
        let given = get_str(update, "messageId");
        let message_id = if given.is_empty() { turn_id.clone() } else { given.to_string() };
        let reasoning = kind == "agent_thought_chunk";
        let same = self
            .state
            .turn
            .as_ref()
            .and_then(|turn| turn.open.as_ref())
            .is_some_and(|part| part.message_id == message_id && part.reasoning == reasoning);
        let mut events = Vec::new();
        let item_id = if same {
            self.state
                .turn
                .as_ref()
                .and_then(|turn| turn.open.as_ref())
                .map(|part| format!("{}/{}", part.message_id, part.n))
                .unwrap_or_default()
        } else {
            if let Some(event) = self.close_part(ts_ms, raw_ref) {
                events.push(event);
            }
            let turn = self.state.turn.as_mut().expect("a turn is open");
            let n = turn.parts;
            turn.parts = turn.parts.saturating_add(1);
            turn.open = Some(Part {
                message_id: message_id.clone(),
                n,
                reasoning,
                text: String::new(),
                cut: false,
                total: 0,
            });
            let item_id = format!("{message_id}/{n}");
            let item = pb::Item {
                item_id: item_id.clone(),
                kind: if reasoning {
                    pb::ItemKind::Reasoning as i32
                } else {
                    pb::ItemKind::AssistantText as i32
                },
                ..Default::default()
            };
            events.push(make(
                ts_ms,
                &turn_id,
                &item_id,
                None,
                Body::ItemStarted(pb::ItemStarted { item: Some(item) }),
            ));
            item_id
        };
        let (offset, channel) = {
            let turn = self.state.turn.as_mut().expect("a turn is open");
            let part = turn.open.as_mut().expect("a part is open");
            let offset = part.total;
            part.total = part.total.saturating_add(u64::try_from(text.len()).unwrap_or(u64::MAX));
            if !part.cut {
                part.text.push_str(text);
                if part.text.len() > ITEM_TEXT_EVENT_MAX_BYTES {
                    let (kept, _) = cut_text(&part.text, ITEM_TEXT_EVENT_MAX_BYTES);
                    part.text = kept;
                    part.cut = true;
                }
            }
            (
                offset,
                if reasoning {
                    pb::DeltaChannel::Reasoning
                } else {
                    pb::DeltaChannel::Text
                },
            )
        };
        events.push(make(
            ts_ms,
            &turn_id,
            &item_id,
            None,
            Body::ItemDelta(pb::ItemDelta {
                channel: channel as i32,
                text: text.to_string(),
                estimated_tokens: None,
                cut: false,
                offset,
            }),
        ));
        events
    }

    fn usage_update(&mut self, update: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let used = get_u64(update, "used");
        if let Some(size) = get_u64(update, "size") {
            self.state.size = Some(size);
        }
        if let Some(cost) = update.get("cost")
            && let Some(amount) = cost.get("amount").and_then(Value::as_f64)
        {
            self.state.costs.insert(
                self.state.native_session_id.clone(),
                CostState {
                    amount,
                    currency: get_str(cost, "currency").to_string(),
                },
            );
            if let Some(turn) = self.state.turn.as_mut() {
                turn.cost_seen = true;
            }
        }
        if used.unwrap_or(0) == 0 {
            return Vec::new();
        }
        vec![make(
            ts_ms,
            &self.turn_id(),
            "",
            raw_ref,
            Body::UsageUpdated(pb::UsageUpdated {
                context_used: used,
                model: self.state.model.clone(),
                turn: Vec::new(),
            }),
        )]
    }

    fn available_commands(&mut self, update: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let commands: Vec<String> = update
            .get("availableCommands")
            .and_then(Value::as_array)
            .map(|list| {
                list.iter()
                    .filter_map(|entry| entry.get("name").and_then(Value::as_str).map(str::to_string))
                    .take(EVENT_LIST_MAX)
                    .collect()
            })
            .unwrap_or_default();
        self.state.commands = commands.clone();
        let started = self.session_started(commands);
        vec![make(ts_ms, &self.turn_id(), "", raw_ref, Body::SessionStarted(started))]
    }

    // ------------------------------------------------------------ tool calls

    fn tool_call(&mut self, update: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        if !self.turn_open() {
            return vec![self.raw(ts_ms, "late/tool_call", raw_ref)];
        }
        let id = get_str(update, "toolCallId").to_string();
        let title = get_str(update, "title").to_string();
        let (name, kind) = name_kind(&title, get_str(update, "kind"));
        let input = update.get("rawInput").cloned().unwrap_or(Value::Null);
        let (input_json, input_cut) = input_json_of(&input);
        let turn_id = self.turn_id();
        if let Some(turn) = self.state.turn.as_mut() {
            turn.had_tool_call = true;
            turn.tool_calls.insert(
                id.clone(),
                ToolCall {
                    name: name.clone(),
                    title: title.clone(),
                    kind: kind as i32,
                    started: false,
                    declined: false,
                },
            );
        }
        let mut item = tool_item(&id, &name, kind, &title, pb::ToolStatus::Pending, &input_json, "");
        item.input_cut = input_cut;
        vec![make(
            ts_ms,
            &turn_id,
            &id,
            raw_ref,
            Body::ItemCompleted(pb::ItemCompleted { item: Some(item) }),
        )]
    }

    fn tool_call_update(&mut self, update: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        if !self.turn_open() {
            return vec![self.raw(ts_ms, "late/tool_call_update", raw_ref)];
        }
        let id = get_str(update, "toolCallId").to_string();
        let status = get_str(update, "status");
        // A call that the decoder does not know gives an event only when it
        // ends. Else it leaves no state and no event: its line stays in the
        // journal.
        let known = self.state.turn.as_ref().is_some_and(|turn| turn.tool_calls.contains_key(&id));
        if !known && !matches!(status, "completed" | "failed") {
            return Vec::new();
        }
        let turn_id = self.turn_id();
        let (name, kept_title, kind, started, declined) = match self.state.turn.as_ref().and_then(|turn| turn.tool_calls.get(&id)) {
            Some(call) => (
                call.name.clone(),
                call.title.clone(),
                pb::ToolKind::try_from(call.kind).unwrap_or(pb::ToolKind::Other),
                call.started,
                call.declined,
            ),
            None => (String::new(), String::new(), pb::ToolKind::Other, false, false),
        };
        let title = match get_str(update, "title") {
            "" => kept_title,
            given => given.to_string(),
        };
        if let Some(turn) = self.state.turn.as_mut() {
            turn.had_tool_call = true;
        }
        match status {
            "in_progress" => {
                if started {
                    return Vec::new();
                }
                if let Some(call) = self.state.turn.as_mut().and_then(|turn| turn.tool_calls.get_mut(&id)) {
                    call.started = true;
                    call.title = title.clone();
                }
                let input = update.get("rawInput").cloned().unwrap_or(Value::Null);
                let (input_json, input_cut) = input_json_of(&input);
                let mut item = tool_item(&id, &name, kind, &title, pb::ToolStatus::Running, &input_json, "");
                item.input_cut = input_cut;
                vec![make(
                    ts_ms,
                    &turn_id,
                    &id,
                    raw_ref,
                    Body::ItemCompleted(pb::ItemCompleted { item: Some(item) }),
                )]
            }
            "completed" | "failed" => {
                let output = output_of(update);
                let status = if declined {
                    pb::ToolStatus::Declined
                } else if status == "failed" {
                    pb::ToolStatus::Failed
                } else {
                    pb::ToolStatus::Completed
                };
                if let Some(turn) = self.state.turn.as_mut() {
                    turn.tool_calls.remove(&id);
                }
                let item = tool_item(&id, &name, kind, &title, status, "", &output);
                vec![make(
                    ts_ms,
                    &turn_id,
                    &id,
                    raw_ref,
                    Body::ItemCompleted(pb::ItemCompleted { item: Some(item) }),
                )]
            }
            _ => Vec::new(),
        }
    }

    // ------------------------------------------------------------ agent requests

    fn agent_request(&mut self, id: &Value, method: &str, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let params = obj.get("params").unwrap_or(&Value::Null);
        if !self.session_ok(params) {
            return vec![self.raw(ts_ms, &format!("other-session/{method}"), raw_ref)];
        }
        match method {
            "session/request_permission" => self.request_permission(id, params, ts_ms, raw_ref),
            "fs/write_text_file" | "fs/read_text_file" => Vec::new(),
            other => {
                let mut events = vec![self.raw(ts_ms, other, raw_ref)];
                events.push(make(
                    ts_ms,
                    &self.turn_id(),
                    "",
                    raw_ref,
                    Body::Notice(pb::Notice {
                        level: pb::NoticeLevel::Warning as i32,
                        text: format!("The agent asked for something that Bastion does not support yet ({other})."),
                        ..Default::default()
                    }),
                ));
                events
            }
        }
    }

    fn request_permission(&mut self, id: &Value, params: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        if !self.turn_open() {
            return vec![self.raw(ts_ms, "late/session/request_permission", raw_ref)];
        }
        let turn_id = self.turn_id();
        let tool = params.get("toolCall").unwrap_or(&Value::Null);
        let item_id = get_str(tool, "toolCallId").to_string();
        let title = get_str(tool, "title").to_string();
        let input = tool.get("rawInput").cloned().unwrap_or(Value::Null);
        let (input_json, input_cut) = input_json_of(&input);
        let request_id = format!("{}:{}", self.state.process_count, rpc::id_text(id));
        let (tool_name, tool_kind) = match self.state.turn.as_ref().and_then(|turn| turn.tool_calls.get(&item_id)) {
            Some(call) => (call.name.clone(), pb::ToolKind::try_from(call.kind).unwrap_or(pb::ToolKind::Other)),
            None => (String::new(), pb::ToolKind::Other),
        };
        let known = self.state.turn.as_ref().is_some_and(|turn| turn.tool_calls.contains_key(&item_id));
        let (choices, options) = approval_choices(params.get("options"));
        let mut events = vec![make(
            ts_ms,
            &turn_id,
            &item_id,
            raw_ref,
            Body::ApprovalRequested(pb::ApprovalRequested {
                request_id: request_id.clone(),
                tool_name: tool_name.clone(),
                title: title.clone(),
                description: String::new(),
                input_json,
                input_cut,
                options,
                choices,
                // The agent asks (CONTRACTS-4.md section 9): no server.
                server: String::new(),
            }),
        )];
        if known {
            let item = tool_item(&item_id, &tool_name, tool_kind, &title, pb::ToolStatus::AwaitingApproval, "", "");
            events.push(make(
                ts_ms,
                &turn_id,
                &item_id,
                raw_ref,
                Body::ItemUpdated(pb::ItemUpdated { item: Some(item) }),
            ));
        }
        if let Some(turn) = self.state.turn.as_mut() {
            turn.approvals.insert(
                request_id,
                Approval {
                    id: id.clone(),
                    item_id: item_id.clone(),
                },
            );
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
        events
    }

    // ------------------------------------------------------------ answers

    fn agent_answer(&mut self, id: &Value, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let key = rpc::id_text(id);
        let Some(request) = self.state.requests.remove(&key) else {
            return vec![self.raw(ts_ms, "response", raw_ref)];
        };
        let result = obj.get("result").unwrap_or(&Value::Null);
        match request.method.as_str() {
            "initialize" => self.answer_initialize(result),
            "session/new" => self.answer_session(result, None, ts_ms, raw_ref),
            "session/resume" | "session/load" => self.answer_session(result, Some(request.session), ts_ms, raw_ref),
            "session/set_config_option" => self.answer_config(result, ts_ms, raw_ref),
            "session/prompt" => self.finish(result, None, ts_ms, raw_ref),
            other => vec![self.raw(ts_ms, &format!("response/{other}"), raw_ref)],
        }
    }

    fn agent_error(&mut self, id: &Value, message: &str, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let key = rpc::id_text(id);
        let Some(request) = self.state.requests.remove(&key) else {
            return vec![self.raw(ts_ms, "response", raw_ref)];
        };
        match request.method.as_str() {
            "initialize" | "session/new" | "session/resume" | "session/load" | "session/set_config_option" => {
                vec![make(
                    ts_ms,
                    &self.turn_id(),
                    "",
                    raw_ref,
                    Body::Notice(pb::Notice {
                        level: pb::NoticeLevel::Error as i32,
                        text: message.to_string(),
                        ..Default::default()
                    }),
                )]
            }
            "session/prompt" => self.finish(&Value::Null, Some(message), ts_ms, raw_ref),
            other => vec![self.raw(ts_ms, &format!("response/{other}"), raw_ref)],
        }
    }

    /// The answer to `initialize`: no event, only what the decoder keeps.
    fn answer_initialize(&mut self, result: &Value) -> Events {
        self.state.agent_version = result
            .get("agentInfo")
            .and_then(|info| info.get("version"))
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_string();
        self.state.image = result
            .get("agentCapabilities")
            .and_then(|caps| caps.get("promptCapabilities"))
            .and_then(|prompt| prompt.get("image"))
            .and_then(Value::as_bool)
            .unwrap_or(false);
        Vec::new()
    }

    fn answer_session(&mut self, result: &Value, session: Option<String>, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        self.state.native_session_id = session.unwrap_or_else(|| get_str(result, "sessionId").to_string());
        self.apply_config(result.get("configOptions"));
        let started = self.session_started(Vec::new());
        let turn_id = self.turn_id();
        let mut events = vec![make(ts_ms, &turn_id, "", raw_ref, Body::SessionStarted(started))];
        if !self.turn_open() {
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

    fn answer_config(&mut self, result: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let before = self.capabilities();
        self.apply_config(result.get("configOptions"));
        if before == self.capabilities() {
            return Vec::new();
        }
        let started = self.session_started(self.state.commands.clone());
        let turn_id = self.turn_id();
        let mut events = vec![make(ts_ms, &turn_id, "", raw_ref, Body::SessionStarted(started))];
        if !self.turn_open() {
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

    // ------------------------------------------------------------ the end of a turn

    /// The end of a turn, from the answer or the error answer to the open
    /// `session/prompt` (8.4).
    fn finish(&mut self, result: &Value, error: Option<&str>, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let turn_id = self.turn_id();
        let (turn_ts, had_tool_call, cost_before, cost_seen) = self
            .state
            .turn
            .as_ref()
            .map(|turn| (Some(turn.ts_ms), turn.had_tool_call, turn.cost_before, turn.cost_seen))
            .unwrap_or((None, false, None, false));
        let reason = get_str(result, "stopReason");
        let mut events = Vec::new();
        // Every tool call with no last status (8.4).
        let calls: Vec<String> = self
            .state
            .turn
            .as_ref()
            .map(|turn| turn.tool_calls.keys().cloned().collect())
            .unwrap_or_default();
        for item_id in calls {
            let item = self.tool_call_item(&item_id, pb::ToolStatus::Cancelled, "");
            events.push(make(
                ts_ms,
                &turn_id,
                &item_id,
                raw_ref,
                Body::ItemCompleted(pb::ItemCompleted { item: Some(item) }),
            ));
        }
        // Every pending approval (8.4).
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
        // The amounts of the turn, left out for the stop reason `cancelled`.
        if error.is_some() || reason != "cancelled" {
            let entry = self.turn_usage(result.get("usage"), had_tool_call, cost_before, cost_seen);
            events.push(make(
                ts_ms,
                &turn_id,
                "",
                raw_ref,
                Body::UsageUpdated(pb::UsageUpdated {
                    context_used: None,
                    model: String::new(),
                    turn: vec![entry],
                }),
            ));
        }
        let (status, category, message) = if let Some(error) = error {
            (pb::TurnStatus::Failed, "agent".to_string(), error.to_string())
        } else {
            match reason {
                "end_turn" => (pb::TurnStatus::Completed, String::new(), String::new()),
                "cancelled" => (pb::TurnStatus::Interrupted, String::new(), String::new()),
                "max_turn_requests" => (pb::TurnStatus::MaxTurns, String::new(), String::new()),
                other => (pb::TurnStatus::Failed, "agent".to_string(), other.to_string()),
            }
        };
        events.push(make(
            ts_ms,
            &turn_id,
            "",
            raw_ref,
            Body::TurnCompleted(pb::TurnCompleted {
                status: status as i32,
                error_category: category,
                error_message: message,
                duration_ms: turn_ts.map(|start| ts_ms.saturating_sub(start)),
                num_turns: None,
                limit: false,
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
        self.state.turn = None;
        events
    }

    /// The one `ModelUsage` of a turn (12.1).
    fn turn_usage(&self, usage: Option<&Value>, had_tool_call: bool, cost_before: Option<f64>, cost_seen: bool) -> pb::ModelUsage {
        let (input_new, cache_read, cache_write, output, reasoning) = if had_tool_call {
            (None, None, None, None, None)
        } else {
            match usage {
                Some(usage) => usage_buckets(usage),
                None => (None, None, None, None, None),
            }
        };
        pb::ModelUsage {
            model: self.state.model.clone(),
            input_new,
            cache_read,
            cache_write,
            output,
            reasoning,
            cost_reported_usd: self.cost_of(cost_before, cost_seen),
            context_window: self.state.size,
        }
    }

    /// `cost.amount` of the last `usage_update` of the turn minus the
    /// baseline, only for `USD` and the same native session (12.1). With no
    /// `usage_update` in the turn there is no cost to report.
    fn cost_of(&self, cost_before: Option<f64>, cost_seen: bool) -> Option<f64> {
        if !cost_seen {
            return None;
        }
        let cost = self.state.costs.get(&self.state.native_session_id)?;
        if cost.currency != "USD" {
            return None;
        }
        let baseline = cost_before.unwrap_or(0.0);
        let difference = cost.amount - baseline;
        Some(if difference < 0.0 { cost.amount } else { difference })
    }
}

impl Default for Decoder {
    fn default() -> Decoder {
        Decoder::new()
    }
}

/// The rows of the notes (`crate::notes_events`) on the state of ACP.
impl State {
    /// The item of a tool call of the open turn with this status, from what
    /// the state keeps of it: its name, its kind and its title. No input.
    fn call_item_with(&self, item_id: &str, status: pb::ToolStatus, output: &str) -> pb::Item {
        match self.turn.as_ref().and_then(|turn| turn.tool_calls.get(item_id)) {
            Some(call) => {
                let kind = pb::ToolKind::try_from(call.kind).unwrap_or(pb::ToolKind::Other);
                tool_item(item_id, &call.name, kind, &call.title, status, "", output)
            }
            None => tool_item(item_id, "", pb::ToolKind::Other, "", status, "", output),
        }
    }
}

impl NoteState for State {
    fn turn_id(&self) -> String {
        self.turn.as_ref().map(|turn| turn.turn_id.clone()).unwrap_or_default()
    }

    fn turn_open(&self) -> bool {
        self.turn.is_some()
    }

    fn open_turn(&mut self, turn_id: &str, prompt_id: &str) {
        let cost_before = self.costs.get(&self.native_session_id).map(|cost| cost.amount);
        self.turn = Some(TurnState {
            turn_id: turn_id.to_string(),
            prompt_id: prompt_id.to_string(),
            ts_ms: 0,
            had_tool_call: false,
            cost_seen: false,
            parts: 0,
            open: None,
            cost_before,
            tool_calls: BTreeMap::new(),
            approvals: BTreeMap::new(),
        });
    }

    fn process_started(&mut self) {
        self.process_count = self.process_count.saturating_add(1);
        self.turn = None;
        self.requests.clear();
        self.commands.clear();
    }

    /// An engine question (CONTRACTS-4.md section 9) has no request of the
    /// agent to answer: its JSON `id` is null.
    fn add_approval(&mut self, request_id: &str, item_id: &str) {
        if let Some(turn) = self.turn.as_mut() {
            turn.approvals.insert(
                request_id.to_string(),
                Approval {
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
            .map(|turn| turn.tool_calls.keys().cloned().collect())
            .unwrap_or_default()
    }

    fn deny_call(&mut self, item_id: &str) {
        if let Some(call) = self.turn.as_mut().and_then(|turn| turn.tool_calls.get_mut(item_id)) {
            call.declined = true;
        }
    }

    fn call_item(&self, item_id: &str, status: pb::ToolStatus) -> pb::Item {
        self.call_item_with(item_id, status, "")
    }

    fn limit_wait(&mut self, _resets_at_ms: u64) {}

    fn waits(&self) -> bool {
        false
    }

    fn process_ended(&mut self) {
        self.turn = None;
    }
}

// ------------------------------------------------------------ helpers

/// The name and kind of a tool call: the `title` of the frame is the name,
/// and `pitwall_` names the hub (8.3).
fn name_kind(title: &str, acp_kind: &str) -> (String, pb::ToolKind) {
    match title.strip_prefix("pitwall_") {
        Some(rest) => (format!("mcp__pitwall__{rest}"), pb::ToolKind::Mcp),
        None => (title.to_string(), tool_kind(acp_kind)),
    }
}

/// The kinds of the ACP `kind` (8.3).
fn tool_kind(acp_kind: &str) -> pb::ToolKind {
    match acp_kind {
        "read" => pb::ToolKind::Read,
        "edit" | "delete" | "move" => pb::ToolKind::Edit,
        "search" => pb::ToolKind::Search,
        "execute" => pb::ToolKind::Execute,
        "fetch" => pb::ToolKind::Fetch,
        _ => pb::ToolKind::Other,
    }
}

/// The JSON text of a tool input (8.3), cut at `TOOL_INPUT_EVENT_MAX_BYTES`
/// with the mark of 5.6. Null gives an empty text.
fn input_json_of(input: &Value) -> (String, bool) {
    if input.is_null() {
        return (String::new(), false);
    }
    let text = input.to_string();
    if text.len() > TOOL_INPUT_EVENT_MAX_BYTES {
        (CUT_INPUT.to_string(), true)
    } else {
        (text, false)
    }
}

/// The `text` of each entry of `content` whose `type` is `content`, joined
/// with a line end (8.3).
fn output_of(update: &Value) -> String {
    update
        .get("content")
        .and_then(Value::as_array)
        .map(|list| {
            list.iter()
                .filter(|entry| get_str(entry, "type") == "content")
                .filter_map(|entry| entry.get("content").and_then(|content| content.get("text")).and_then(Value::as_str))
                .collect::<Vec<_>>()
                .join("\n")
        })
        .unwrap_or_default()
}

fn tool_item(
    item_id: &str,
    name: &str,
    kind: pb::ToolKind,
    title: &str,
    status: pb::ToolStatus,
    input_json: &str,
    output: &str,
) -> pb::Item {
    pb::Item {
        item_id: item_id.to_string(),
        kind: pb::ItemKind::ToolCall as i32,
        name: name.to_string(),
        tool_kind: kind as i32,
        title: title.to_string(),
        input_json: input_json.to_string(),
        status: status as i32,
        output: output.to_string(),
        ..Default::default()
    }
}

/// The five buckets of an ACP `usage`: `input_new`, `cache_read`,
/// `cache_write`, `output` and `reasoning`.
type Buckets = (Option<u64>, Option<u64>, Option<u64>, Option<u64>, Option<u64>);

/// The five buckets of the `usage` of an answer, by the rule of the missing
/// keys (12.1).
fn usage_buckets(usage: &Value) -> Buckets {
    let input = get_u64(usage, "inputTokens");
    let output = get_u64(usage, "outputTokens");
    let cache_read = get_u64(usage, "cachedReadTokens");
    let cache_write = get_u64(usage, "cachedWriteTokens");
    let reasoning = get_u64(usage, "thoughtTokens");
    let total = get_u64(usage, "totalTokens");
    // Saturates: the numbers are the agent's, and a decoder never panics (4.4 rule 1).
    let present = [input, output, cache_read, cache_write, reasoning]
        .into_iter()
        .flatten()
        .fold(0u64, u64::saturating_add);
    if total == Some(present) {
        (
            input,
            Some(cache_read.unwrap_or(0)),
            Some(cache_write.unwrap_or(0)),
            output,
            Some(reasoning.unwrap_or(0)),
        )
    } else {
        (input, cache_read, cache_write, output, reasoning)
    }
}

/// The `choices` and `options` of an approval (9.3). With no usable choice:
/// no `choices`, and `options` `[DENY]` alone.
fn approval_choices(options: Option<&Value>) -> (Vec<pb::ApprovalChoice>, Vec<i32>) {
    let mut choices = Vec::new();
    let mut kinds: Vec<i32> = Vec::new();
    if let Some(list) = options.and_then(Value::as_array) {
        for entry in list {
            let Some(kind) = choice_kind(get_str(entry, "kind")) else {
                continue;
            };
            if choices.len() >= APPROVAL_CHOICES_MAX {
                break;
            }
            let (id, _) = cut_text(get_str(entry, "optionId"), EVENT_NAME_MAX_BYTES);
            let (label, _) = cut_text(get_str(entry, "name"), EVENT_NAME_MAX_BYTES);
            choices.push(pb::ApprovalChoice {
                id,
                label,
                kind: kind as i32,
            });
            if !kinds.contains(&(kind as i32)) {
                kinds.push(kind as i32);
            }
        }
    }
    if choices.is_empty() {
        (Vec::new(), vec![pb::ApprovalOption::Deny as i32])
    } else {
        (choices, kinds)
    }
}

/// The kind of a choice from the ACP `kind` (9.3). `None` for a kind that
/// the engine does not know.
fn choice_kind(acp_kind: &str) -> Option<pb::ApprovalOption> {
    match acp_kind {
        "allow_once" => Some(pb::ApprovalOption::AllowOnce),
        "allow_always" => Some(pb::ApprovalOption::AllowSession),
        "reject_once" | "reject_always" => Some(pb::ApprovalOption::Deny),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::notes;
    use serde_json::json;

    fn push(decoder: &mut Decoder, source: Source, payload: &[u8]) -> Events {
        decoder.push(source, 1_000, payload, Some(RecordRef { segment: 1, offset: 0 }))
    }

    fn agent(decoder: &mut Decoder, message: Value) -> Events {
        push(decoder, Source::Agent, message.to_string().as_bytes())
    }

    fn engine(decoder: &mut Decoder, note: Vec<u8>) -> Events {
        push(decoder, Source::Engine, &note)
    }

    fn update(update: Value) -> Value {
        json!({"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"s","update":update}})
    }

    fn begun() -> Decoder {
        let mut decoder = Decoder::new();
        engine(&mut decoder, notes::process(1, "1.18.28", false, "a"));
        push(
            &mut decoder,
            Source::Sent,
            &json!({"jsonrpc":"2.0","id":1,"method":"initialize","params":{}})
                .to_string()
                .into_bytes(),
        );
        agent(
            &mut decoder,
            json!({"jsonrpc":"2.0","id":1,"result":{"agentCapabilities":{"promptCapabilities":{"image":false}},"agentInfo":{"version":"1"}}}),
        );
        push(
            &mut decoder,
            Source::Sent,
            &json!({"jsonrpc":"2.0","id":2,"method":"session/new","params":{"cwd":"/w","mcpServers":[]}})
                .to_string()
                .into_bytes(),
        );
        agent(
            &mut decoder,
            json!({"jsonrpc":"2.0","id":2,"result":{"sessionId":"s","configOptions":[{"id":"model","category":"model","currentValue":"m"}]}}),
        );
        engine(
            &mut decoder,
            notes::turn(
                "t1",
                "p1",
                &[pb::PromptBlock {
                    block: Some(pb::prompt_block::Block::Text("go".into())),
                }],
            ),
        );
        decoder
    }

    fn completed(decoder: &mut Decoder, message: Value) -> Vec<pb::Item> {
        agent(decoder, message)
            .into_iter()
            .filter_map(|event| match event.body {
                Some(Body::ItemCompleted(inner)) => inner.item,
                _ => None,
            })
            .collect()
    }

    #[test]
    fn e52_a_thought_and_a_text_with_one_id_are_two_parts() {
        let mut decoder = begun();
        let first = agent(
            &mut decoder,
            update(json!({"sessionUpdate":"agent_thought_chunk","messageId":"m","content":{"type":"text","text":"hm"}})),
        );
        assert_eq!(first.iter().map(|event| event.item_id.clone()).collect::<Vec<_>>(), ["m/0", "m/0"]);
        let second = agent(
            &mut decoder,
            update(json!({"sessionUpdate":"agent_message_chunk","messageId":"m","content":{"type":"text","text":"hi"}})),
        );
        let closed = second
            .iter()
            .find_map(|event| match event.body.as_ref() {
                Some(Body::ItemCompleted(inner)) => inner.item.clone(),
                _ => None,
            })
            .expect("the thought part closed");
        assert_eq!(closed.item_id, "m/0");
        assert_eq!(closed.kind(), pb::ItemKind::Reasoning);
        let started = second
            .iter()
            .find_map(|event| match event.body.as_ref() {
                Some(Body::ItemStarted(inner)) => inner.item.clone(),
                _ => None,
            })
            .expect("the text part started");
        assert_eq!(started.item_id, "m/1");
        assert_eq!(started.kind(), pb::ItemKind::AssistantText);
    }

    #[test]
    fn e52_a_usage_update_between_chunks_does_not_close_and_a_tool_call_does() {
        let mut decoder = begun();
        agent(
            &mut decoder,
            update(json!({"sessionUpdate":"agent_message_chunk","messageId":"m","content":{"type":"text","text":"a"}})),
        );
        let between = agent(&mut decoder, update(json!({"sessionUpdate":"usage_update","used":5,"size":100})));
        assert!(
            !between.iter().any(|event| matches!(event.body, Some(Body::ItemCompleted(_)))),
            "a usage_update closes no part"
        );
        agent(
            &mut decoder,
            update(json!({"sessionUpdate":"agent_message_chunk","messageId":"m","content":{"type":"text","text":"b"}})),
        );
        let closed = completed(
            &mut decoder,
            update(json!({"sessionUpdate":"tool_call","toolCallId":"c","title":"bash","kind":"execute","status":"pending","rawInput":{}})),
        );
        assert_eq!(closed[0].item_id, "m/0", "the part closes before the tool call");
        assert_eq!(closed[0].text, "ab");
        assert_eq!(closed[1].item_id, "c", "then the tool call itself");
    }

    #[test]
    fn e52_an_image_chunk_is_raw_and_adds_no_text() {
        let mut decoder = begun();
        let events = agent(
            &mut decoder,
            update(json!({"sessionUpdate":"agent_message_chunk","messageId":"m","content":{"type":"image","data":"x"}})),
        );
        assert_eq!(events.len(), 1);
        assert!(matches!(events[0].body, Some(Body::Raw(_))));
        assert_eq!(
            match events[0].body.as_ref().expect("body") {
                Body::Raw(raw) => raw.native_type.as_str(),
                other => panic!("not raw: {other:?}"),
            },
            "session/update/chunk/image"
        );
        let events = agent(
            &mut decoder,
            update(json!({"sessionUpdate":"tool_call","toolCallId":"c","title":"bash","kind":"execute","status":"pending","rawInput":{}})),
        );
        let closed = events
            .iter()
            .find_map(|event| match event.body.as_ref() {
                Some(Body::ItemCompleted(inner)) => inner.item.clone(),
                _ => None,
            })
            .expect("the part");
        assert!(closed.text.is_empty(), "the image added no text");
    }

    #[test]
    fn e52_a_tool_call_update_of_an_unknown_call_gets_empty_name_and_other() {
        let mut decoder = begun();
        let closed = completed(
            &mut decoder,
            update(json!({"sessionUpdate":"tool_call_update","toolCallId":"nobody","status":"completed","content":[]})),
        );
        assert_eq!(closed.len(), 1);
        assert_eq!(closed[0].item_id, "nobody");
        assert_eq!(closed[0].name, "");
        assert_eq!(closed[0].tool_kind(), pb::ToolKind::Other);
        assert_eq!(closed[0].status(), pb::ToolStatus::Completed);
    }

    #[test]
    fn e52_the_exit_note_closes_the_open_part_first() {
        let mut decoder = begun();
        agent(
            &mut decoder,
            update(json!({"sessionUpdate":"agent_message_chunk","messageId":"m","content":{"type":"text","text":"bye"}})),
        );
        let events = push(&mut decoder, Source::Engine, &notes::exit(Some(0), None, "stopped"));
        let first = events.first().expect("events");
        assert!(matches!(first.body, Some(Body::ItemCompleted(_))));
        assert_eq!(first.raw_ref.as_ref().expect("stored").offset, 0, "the place of the exit note");
        assert!(events.iter().any(|event| matches!(event.body, Some(Body::SessionExited(_)))));
    }

    #[test]
    fn e52_a_part_closed_by_a_turn_note_is_bounded() {
        let mut decoder = begun();
        let long = "m".repeat(EVENT_NAME_MAX_BYTES + 10);
        agent(
            &mut decoder,
            update(json!({"sessionUpdate":"agent_message_chunk","messageId":long,"content":{"type":"text","text":"x"}})),
        );
        let events = push(
            &mut decoder,
            Source::Engine,
            &notes::turn(
                "t2",
                "p2",
                &[pb::PromptBlock {
                    block: Some(pb::prompt_block::Block::Text("go".into())),
                }],
            ),
        );
        let closed = events
            .iter()
            .find_map(|event| match event.body.as_ref() {
                Some(Body::ItemCompleted(inner)) => inner.item.clone(),
                _ => None,
            })
            .expect("the part closed");
        assert!(
            closed.item_id.len() <= EVENT_NAME_MAX_BYTES,
            "a part closed by a note is bounded too"
        );
    }

    #[test]
    fn e52_a_cost_other_than_usd_gives_none() {
        let mut decoder = begun();
        push(
            &mut decoder,
            Source::Sent,
            &json!({"jsonrpc":"2.0","id":3,"method":"session/prompt","params":{"sessionId":"s","prompt":[]}})
                .to_string()
                .into_bytes(),
        );
        agent(
            &mut decoder,
            update(json!({"sessionUpdate":"usage_update","used":5,"size":100,"cost":{"amount":0.5,"currency":"EUR"}})),
        );
        let events = agent(
            &mut decoder,
            json!({"jsonrpc":"2.0","id":3,"result":{"stopReason":"end_turn","usage":{"inputTokens":1,"outputTokens":1,"totalTokens":2}}}),
        );
        let usage = events
            .iter()
            .find_map(|event| match event.body.as_ref() {
                Some(Body::UsageUpdated(inner)) => Some(inner),
                _ => None,
            })
            .expect("usage");
        assert_eq!(usage.turn[0].cost_reported_usd, None);
    }

    #[test]
    fn e52_a_cost_below_the_baseline_is_the_value_of_the_frame() {
        let mut decoder = begun();
        // Turn 1: cost 0.25.
        push(
            &mut decoder,
            Source::Sent,
            &json!({"jsonrpc":"2.0","id":3,"method":"session/prompt","params":{"sessionId":"s","prompt":[]}})
                .to_string()
                .into_bytes(),
        );
        agent(
            &mut decoder,
            update(json!({"sessionUpdate":"usage_update","used":5,"size":100,"cost":{"amount":0.25,"currency":"USD"}})),
        );
        agent(
            &mut decoder,
            json!({"jsonrpc":"2.0","id":3,"result":{"stopReason":"end_turn","usage":{"inputTokens":1,"outputTokens":1,"totalTokens":2}}}),
        );
        // Turn 2: cost 0.1, below the baseline.
        engine(
            &mut decoder,
            notes::turn(
                "t2",
                "p2",
                &[pb::PromptBlock {
                    block: Some(pb::prompt_block::Block::Text("go".into())),
                }],
            ),
        );
        push(
            &mut decoder,
            Source::Sent,
            &json!({"jsonrpc":"2.0","id":4,"method":"session/prompt","params":{"sessionId":"s","prompt":[]}})
                .to_string()
                .into_bytes(),
        );
        agent(
            &mut decoder,
            update(json!({"sessionUpdate":"usage_update","used":5,"size":100,"cost":{"amount":0.1,"currency":"USD"}})),
        );
        let events = agent(
            &mut decoder,
            json!({"jsonrpc":"2.0","id":4,"result":{"stopReason":"end_turn","usage":{"inputTokens":1,"outputTokens":1,"totalTokens":2}}}),
        );
        let usage = events
            .iter()
            .find_map(|event| match event.body.as_ref() {
                Some(Body::UsageUpdated(inner)) => Some(inner),
                _ => None,
            })
            .expect("usage");
        assert_eq!(usage.turn[0].cost_reported_usd, Some(0.1));
    }

    // ------------------------------------------------- second round

    /// `initialize` and `session/new` or `session/load` for one native
    /// session, with the model option of `begun`.
    fn open_session(decoder: &mut Decoder, init_id: u64, method: &str, session_id: &str) {
        push(
            decoder,
            Source::Sent,
            &json!({"jsonrpc":"2.0","id":init_id,"method":"initialize","params":{}})
                .to_string()
                .into_bytes(),
        );
        agent(
            decoder,
            json!({"jsonrpc":"2.0","id":init_id,"result":{"agentCapabilities":{"promptCapabilities":{"image":false}},"agentInfo":{"version":"1"}}}),
        );
        let sid = init_id + 1;
        let params = if method == "session/load" {
            json!({"sessionId": session_id, "cwd":"/w","mcpServers":[]})
        } else {
            json!({"cwd":"/w","mcpServers":[]})
        };
        push(
            decoder,
            Source::Sent,
            &json!({"jsonrpc":"2.0","id":sid,"method":method,"params":params})
                .to_string()
                .into_bytes(),
        );
        agent(
            decoder,
            json!({"jsonrpc":"2.0","id":sid,"result":{"sessionId":session_id,"configOptions":[{"id":"model","category":"model","currentValue":"m"}]}}),
        );
    }

    /// One turn of `session` with a `usage_update` of `amount` USD: its
    /// `cost_reported_usd`.
    fn prompt_cost(decoder: &mut Decoder, session: &str, prompt_id: u64, amount: f64) -> Option<f64> {
        engine(
            decoder,
            notes::turn(
                "t",
                "p",
                &[pb::PromptBlock {
                    block: Some(pb::prompt_block::Block::Text("go".into())),
                }],
            ),
        );
        push(
            decoder,
            Source::Sent,
            &json!({"jsonrpc":"2.0","id":prompt_id,"method":"session/prompt","params":{"sessionId":session,"prompt":[]}})
                .to_string()
                .into_bytes(),
        );
        agent(
            decoder,
            json!({"jsonrpc":"2.0","method":"session/update","params":{"sessionId":session,"update":
            {"sessionUpdate":"usage_update","used":5,"size":100,"cost":{"amount":amount,"currency":"USD"}}}}),
        );
        let events = agent(
            decoder,
            json!({"jsonrpc":"2.0","id":prompt_id,"result":{"stopReason":"end_turn","usage":{"inputTokens":1,"outputTokens":1,"totalTokens":2}}}),
        );
        events
            .iter()
            .find_map(|event| match event.body.as_ref() {
                Some(Body::UsageUpdated(inner)) => Some(inner.turn[0].cost_reported_usd),
                _ => None,
            })
            .flatten()
    }

    fn started_item(events: &Events) -> String {
        events
            .iter()
            .find_map(|event| match event.body.as_ref() {
                Some(Body::ItemStarted(inner)) => inner.item.as_ref().map(|item| item.item_id.clone()),
                _ => None,
            })
            .expect("an item started")
    }

    #[test]
    fn e52_the_input_json_of_an_approval_and_of_a_tool_call_is_cut() {
        let at_limit = "a".repeat(TOOL_INPUT_EVENT_MAX_BYTES - 2);
        let over = "a".repeat(TOOL_INPUT_EVENT_MAX_BYTES - 1);
        let mut decoder = begun();

        let ask = |events: &Events| match events[0].body.as_ref() {
            Some(Body::ApprovalRequested(inner)) => inner.clone(),
            other => panic!("not an approval: {other:?}"),
        };
        let events = agent(
            &mut decoder,
            json!({"jsonrpc":"2.0","id":7,"method":"session/request_permission","params":{"sessionId":"s",
            "toolCall":{"toolCallId":"c9","title":"t","rawInput": at_limit},"options":[]}}),
        );
        let exact = ask(&events);
        assert!(!exact.input_cut, "exactly the limit is kept");
        assert_eq!(exact.input_json.len(), TOOL_INPUT_EVENT_MAX_BYTES);
        let events = agent(
            &mut decoder,
            json!({"jsonrpc":"2.0","id":8,"method":"session/request_permission","params":{"sessionId":"s",
            "toolCall":{"toolCallId":"c9b","title":"t","rawInput": over},"options":[]}}),
        );
        let cut = ask(&events);
        assert!(cut.input_cut, "one byte more is cut");
        assert_eq!(cut.input_json, CUT_INPUT);

        let first_item = |events: &Events| match events[0].body.as_ref() {
            Some(Body::ItemCompleted(inner)) => inner.item.clone().expect("the item"),
            other => panic!("not an item: {other:?}"),
        };
        let events = agent(
            &mut decoder,
            update(
                json!({"sessionUpdate":"tool_call","toolCallId":"c1","title":"bash","kind":"execute","status":"pending","rawInput": at_limit}),
            ),
        );
        let exact = first_item(&events);
        assert!(!exact.input_cut, "exactly the limit is kept");
        assert_eq!(exact.input_json.len(), TOOL_INPUT_EVENT_MAX_BYTES);
        let events = agent(
            &mut decoder,
            update(
                json!({"sessionUpdate":"tool_call","toolCallId":"c2","title":"bash","kind":"execute","status":"pending","rawInput": over}),
            ),
        );
        let cut = first_item(&events);
        assert!(cut.input_cut, "one byte more is cut");
        assert_eq!(cut.input_json, CUT_INPUT);
    }

    #[test]
    fn e52_an_unknown_kind_is_dropped_before_the_choice_limit() {
        let mut decoder = begun();
        let mut options: Vec<Value> = (0..APPROVAL_CHOICES_MAX)
            .map(|n| json!({"optionId": format!("x{n}"), "kind":"mystery", "name":"X"}))
            .collect();
        options.push(json!({"optionId":"once","kind":"allow_once","name":"Allow once"}));
        let events = agent(
            &mut decoder,
            json!({"jsonrpc":"2.0","id":7,"method":"session/request_permission","params":{"sessionId":"s",
            "toolCall":{"toolCallId":"c9","title":"t","rawInput":{}},"options":options}}),
        );
        let asked = match events[0].body.as_ref() {
            Some(Body::ApprovalRequested(inner)) => inner.clone(),
            other => panic!("not an approval: {other:?}"),
        };
        assert_eq!(asked.choices.len(), 1, "the unknown kinds are dropped first");
        assert_eq!(asked.choices[0].id, "once");
        assert_eq!(asked.choices[0].kind(), pb::ApprovalOption::AllowOnce);
    }

    #[test]
    fn e52_the_config_change_keeps_the_commands_of_the_state() {
        let mut decoder = begun();
        agent(
            &mut decoder,
            update(json!({"sessionUpdate":"available_commands_update","availableCommands":[{"name":"foo"},{"name":"bar"}]})),
        );
        push(
            &mut decoder,
            Source::Sent,
            &json!({"jsonrpc":"2.0","id":5,"method":"session/set_config_option","params":{"sessionId":"s"}})
                .to_string()
                .into_bytes(),
        );
        let events = agent(
            &mut decoder,
            json!({"jsonrpc":"2.0","id":5,"result":{"configOptions":[
            {"id":"model","category":"model","currentValue":"m2"},
            {"id":"effort","category":"thought_level","currentValue":"high"}]}}),
        );
        let started = events
            .iter()
            .find_map(|event| match event.body.as_ref() {
                Some(Body::SessionStarted(inner)) => Some(inner),
                _ => None,
            })
            .expect("session_started again");
        assert_eq!(started.model, "m2");
        assert_eq!(started.commands, ["foo", "bar"], "the commands of the state");
    }

    #[test]
    fn e52_the_cost_baseline_is_kept_per_native_session() {
        let mut decoder = Decoder::new();
        engine(&mut decoder, notes::process(1, "1.18.28", false, "a"));
        open_session(&mut decoder, 1, "session/new", "s");
        assert_eq!(prompt_cost(&mut decoder, "s", 3, 0.7), Some(0.7), "the first counts from 0");

        engine(&mut decoder, notes::process(2, "1.18.28", false, "a"));
        open_session(&mut decoder, 10, "session/new", "s2");
        assert_eq!(prompt_cost(&mut decoder, "s2", 13, 0.2), Some(0.2), "s2 counts from 0");

        engine(&mut decoder, notes::process(3, "1.18.28", true, "a"));
        open_session(&mut decoder, 20, "session/load", "s");
        let cost = prompt_cost(&mut decoder, "s", 23, 0.9).expect("a cost");
        assert!(
            (cost - 0.2).abs() < 1e-9,
            "the load of s keeps the baseline of s, not of s2: {cost}"
        );
    }

    #[test]
    fn e52_a_turn_with_no_usage_update_has_no_cost() {
        let mut decoder = Decoder::new();
        engine(&mut decoder, notes::process(1, "1.18.28", false, "a"));
        open_session(&mut decoder, 1, "session/new", "s");
        assert_eq!(prompt_cost(&mut decoder, "s", 3, 0.25), Some(0.25));
        engine(
            &mut decoder,
            notes::turn(
                "t",
                "p",
                &[pb::PromptBlock {
                    block: Some(pb::prompt_block::Block::Text("go".into())),
                }],
            ),
        );
        push(
            &mut decoder,
            Source::Sent,
            &json!({"jsonrpc":"2.0","id":4,"method":"session/prompt","params":{"sessionId":"s","prompt":[]}})
                .to_string()
                .into_bytes(),
        );
        let events = agent(
            &mut decoder,
            json!({"jsonrpc":"2.0","id":4,"result":{"stopReason":"end_turn","usage":{"inputTokens":1,"outputTokens":1,"totalTokens":2}}}),
        );
        let usage = events
            .iter()
            .find_map(|event| match event.body.as_ref() {
                Some(Body::UsageUpdated(inner)) => Some(inner),
                _ => None,
            })
            .expect("usage");
        assert_eq!(usage.turn[0].cost_reported_usd, None, "no usage_update, no cost");
    }

    #[test]
    fn e52_an_unknown_tool_call_update_with_no_end_leaves_no_state() {
        let mut decoder = begun();
        assert!(
            agent(
                &mut decoder,
                update(json!({"sessionUpdate":"tool_call_update","toolCallId":"nobody"}))
            )
            .is_empty(),
            "no status"
        );
        assert!(
            agent(
                &mut decoder,
                update(json!({"sessionUpdate":"tool_call_update","toolCallId":"nobody2","status":"in_progress"}))
            )
            .is_empty(),
            "a status that is not completed or failed"
        );
        push(
            &mut decoder,
            Source::Sent,
            &json!({"jsonrpc":"2.0","id":3,"method":"session/prompt","params":{"sessionId":"s","prompt":[]}})
                .to_string()
                .into_bytes(),
        );
        let events = agent(
            &mut decoder,
            json!({"jsonrpc":"2.0","id":3,"result":{"stopReason":"end_turn","usage":{"inputTokens":4,"outputTokens":5,"totalTokens":9}}}),
        );
        assert!(
            !events.iter().any(|event| event.item_id == "nobody" || event.item_id == "nobody2"),
            "no item for an unknown call"
        );
        let usage = events
            .iter()
            .find_map(|event| match event.body.as_ref() {
                Some(Body::UsageUpdated(inner)) => Some(inner),
                _ => None,
            })
            .expect("usage");
        assert_eq!(usage.turn[0].input_new, Some(4), "the turn had no tool call");
        assert_eq!(usage.turn[0].output, Some(5));
    }

    #[test]
    fn e52_a_permission_request_with_no_open_turn_is_late_raw() {
        let mut decoder = Decoder::new();
        engine(&mut decoder, notes::process(1, "1.18.28", false, "a"));
        open_session(&mut decoder, 1, "session/new", "s");
        let events = agent(
            &mut decoder,
            json!({"jsonrpc":"2.0","id":7,"method":"session/request_permission","params":{"sessionId":"s",
            "toolCall":{"toolCallId":"c9","title":"t","rawInput":{}},"options":[]}}),
        );
        assert_eq!(events.len(), 1);
        let native = match events[0].body.as_ref() {
            Some(Body::Raw(raw)) => raw.native_type.clone(),
            other => panic!("not raw: {other:?}"),
        };
        assert_eq!(native, "late/session/request_permission");
        assert!(!decoder.state().contains("c9"), "nothing is stored");
    }

    #[test]
    fn e52_a_chunk_with_no_message_id_uses_the_turn_id() {
        let mut decoder = begun();
        let first = agent(
            &mut decoder,
            update(json!({"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"a"}})),
        );
        let id1 = started_item(&first);
        engine(
            &mut decoder,
            notes::turn(
                "t2",
                "p2",
                &[pb::PromptBlock {
                    block: Some(pb::prompt_block::Block::Text("go".into())),
                }],
            ),
        );
        let second = agent(
            &mut decoder,
            update(json!({"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"b"}})),
        );
        let id2 = started_item(&second);
        assert_eq!(id1, "t1/0");
        assert_eq!(id2, "t2/0");
        assert_ne!(id1, id2, "IDs never repeat across turns");
    }

    #[test]
    fn e52_the_available_commands_are_cut_at_the_event_list_limit() {
        let mut decoder = Decoder::new();
        engine(&mut decoder, notes::process(1, "1.18.28", false, "a"));
        open_session(&mut decoder, 1, "session/new", "s");
        let many: Vec<Value> = (0..EVENT_LIST_MAX + 1).map(|n| json!({"name": format!("c{n}")})).collect();
        let events = agent(
            &mut decoder,
            update(json!({"sessionUpdate":"available_commands_update","availableCommands": many})),
        );
        let started = events
            .iter()
            .find_map(|event| match event.body.as_ref() {
                Some(Body::SessionStarted(inner)) => Some(inner),
                _ => None,
            })
            .expect("session_started");
        assert_eq!(started.commands.len(), EVENT_LIST_MAX);
    }

    // ------------------------------------------------------------ the review of 14 Nov

    fn prompt_sent(decoder: &mut Decoder) {
        push(
            decoder,
            Source::Sent,
            &json!({"jsonrpc":"2.0","id":3,"method":"session/prompt","params":{"sessionId":"s","prompt":[]}})
                .to_string()
                .into_bytes(),
        );
    }

    fn items(events: &Events) -> Vec<pb::Item> {
        events
            .iter()
            .filter_map(|event| match event.body.as_ref() {
                Some(Body::ItemCompleted(inner)) => inner.item.clone(),
                Some(Body::ItemUpdated(inner)) => inner.item.clone(),
                _ => None,
            })
            .collect()
    }

    #[test]
    fn e52_a_tool_call_keeps_its_title_for_the_items_that_follow() {
        let mut decoder = begun();
        prompt_sent(&mut decoder);
        for id in ["c1", "c2"] {
            agent(
                &mut decoder,
                update(
                    json!({"sessionUpdate":"tool_call","toolCallId":id,"title":"bash","kind":"execute","status":"pending","rawInput":{}}),
                ),
            );
            agent(
                &mut decoder,
                update(
                    json!({"sessionUpdate":"tool_call_update","toolCallId":id,"status":"in_progress","title":"npm test","rawInput":{"command":"npm test"}}),
                ),
            );
        }
        // A last frame with no title: the title of the call stays.
        let done = items(&agent(
            &mut decoder,
            update(json!({"sessionUpdate":"tool_call_update","toolCallId":"c1","status":"completed","content":[]})),
        ));
        assert_eq!(done.len(), 1);
        assert_eq!((done[0].status(), done[0].title.as_str()), (pb::ToolStatus::Completed, "npm test"));
        // The end of the turn cancels the other call with its title.
        let end = items(&agent(
            &mut decoder,
            json!({"jsonrpc":"2.0","id":3,"result":{"stopReason":"cancelled"}}),
        ));
        let cancelled = end.iter().find(|item| item.item_id == "c2").expect("the open call");
        assert_eq!(
            (cancelled.status(), cancelled.title.as_str()),
            (pb::ToolStatus::Cancelled, "npm test")
        );
    }

    #[test]
    fn e52_token_counts_that_overflow_their_sum_do_not_panic() {
        let mut decoder = begun();
        prompt_sent(&mut decoder);
        let events = agent(
            &mut decoder,
            json!({"jsonrpc":"2.0","id":3,"result":{"stopReason":"end_turn","usage":{"inputTokens":u64::MAX,"outputTokens":1,"totalTokens":5}}}),
        );
        assert!(events.iter().any(|event| matches!(event.body, Some(Body::TurnCompleted(_)))));
    }
}
