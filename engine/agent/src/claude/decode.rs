//! Card E34. The decoder of Claude Code: it turns the records of a chat
//! journal into the events of the schema (CONTRACTS-3.md sections 4, 5 and
//! 8, rules 1 and 5).
//!
//! The table of section 5.3 says which record gives which events, and in
//! which order. This head adds only what the table leaves open. Where the
//! two differ, the contract wins: stop and report.
//!
//! **Pure.** No clock, no file, no random number, no log of a payload. The
//! same records in the same order give the same events.
//!
//! **Stored or transient.** A stored event has `raw_ref` = `at` of its
//! record. A transient event has no `raw_ref`. Transient are: every event
//! of a record with `at` = `None`, and the `item_delta` of a
//! `thinking_tokens` frame (that frame has a place). `seq` stays 0 on every
//! event: the caller numbers the stored ones.
//!
//! **A record with no place changes nothing that lasts.** It opens no turn,
//! and `state` gives the same text before and after it. The decoder keeps
//! what it knows from such records (the message ID of `message_start`, the
//! blocks that stream and their byte counts) apart from the state, only to
//! make transient events. A decoder made by `from_state` does not have it.
//!
//! **Notes.** A record with the source `Engine` is a note. `crate::notes`
//! makes them, and has the functions that read their words and blocks
//! (`outcome_of`, `by_of`, `kind_of`, `level_of`, `blocks_of`). In a
//! `prompt` event with the state `ACCEPTED`, `blocks` holds each block of
//! the note, a text cut at a character border at or below
//! `PROMPT_PREVIEW_MAX_BYTES`.
//!
//! **Sent lines.** A sent `control_request` gives no event, whatever its
//! subtype (`initialize`, `set_model`, `interrupt`). A sent line of a type
//! that the table does not name is `raw`.
//!
//! **The turn.**
//! - An event has the `turn_id` of the turn that is open when its record
//!   comes, also an event that is not about the turn (a prompt that is
//!   accepted while a turn runs). Every event of the record that opens a
//!   turn, and of the record that closes it, has that `turn_id`. With no
//!   open turn, `turn_id` is empty.
//! - `auto-<uuid of that frame>`: a frame with no text `uuid` gives
//!   `auto-<ts_ms of its record>`.
//! - A `turn` note that comes while a turn is open closes nothing: the new
//!   turn replaces the old one, with no `turn_completed`. (The session
//!   manager never does this.)
//!
//! **Items.**
//! - The item ID of a transient `item_started` or `item_delta`:
//!   `<message id of the newest message_start>/<event.index>`, or the `id`
//!   of the block for a `tool_use` block that started at that index. A
//!   `content_block_delta` for an index that did not start gives no event.
//!   An `input_json_delta` with an empty `partial_json` gives no event.
//! - A cut text ends at a character border at or below its limit.
//! - What the decoder keeps of a tool call until its result: the item ID,
//!   the name, the title, the parent, and if it was denied. The
//!   `item_updated` events and the last `item_completed` of the call hold
//!   `item_id`, `name`, `tool_kind` (from the name), `title`,
//!   `parent_item_id` and `status`, and the last one `output` and
//!   `output_cut`. Their `input_json` is empty: the state holds no input,
//!   and a client keeps the input of the `item_completed` with `RUNNING`.
//! - A `tool_result` for a call that the decoder does not know gives the
//!   item with the `tool_use_id`, an empty name and the kind `OTHER`.
//! - A `user` frame with no `tool_result` block and no `isReplay`: one text
//!   block for a `content` that is a text, or one for each `text` block of
//!   a list.
//! - `approval_requested` has the `tool_use_id` as the `item_id` of the
//!   event.
//! - An `approval` note gives, in this order: `approval_resolved`, the
//!   `item_updated` of an `ALLOW` outcome, `session_state`. A note for a
//!   request that is not pending gives `approval_resolved` only.
//!   `control_cancel_request` gives `approval_resolved` and then, with no
//!   other approval pending in an open turn, `session_state` `RUNNING`.
//!
//! **Usage.** The amounts of a model in `modelUsage` are `inputTokens`,
//! `cacheReadInputTokens`, `cacheCreationInputTokens`, `outputTokens`,
//! `costUSD` and `contextWindow`. The difference is taken for each of the
//! first five. When one of the four token differences of a model is below
//! 0, all five values of that model are the values of the frame. The models
//! are in the order of their names. `context_window` is no difference. The
//! `usage_updated` of a `result` sets no `context_used` and no `model`. A
//! `result` with no `modelUsage` still gives a `usage_updated`, with no
//! entry.
//!
//! **Limits.** The windows are in the order of their names. A `resetsAt`
//! that the frame does not hold is 0.
//!
//! **`raw`.** `native_type` is `<type>`, or `<type>/<subtype>` when the
//! frame has a text `subtype` (for a `control_request`: `request.subtype`).
//! A note of an unknown kind is `pitwall/<kind>`. An object with no text
//! `type` and no text `pitwall` is `unknown`. A `raw` event of a record
//! with a place is stored.

use std::collections::BTreeMap;

use pitwall_core::limits::{
    EVENT_LIST_MAX, EVENT_NAME_MAX_BYTES, EVENT_TEXT_MAX_BYTES, ITEM_BLOCKS_EVENT_MAX_BYTES, ITEM_TEXT_EVENT_MAX_BYTES,
    PROMPT_PREVIEW_MAX_BYTES, TOOL_INPUT_EVENT_MAX_BYTES, TOOL_OUTPUT_EVENT_MAX_BYTES, TOOL_TITLE_MAX,
};
use pitwall_protocol::pb;
use pitwall_protocol::pb::agent_event::Body;
use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::journal::{RecordRef, Source};
use crate::notes;

/// Changes when the same records can give other stored events. It is the
/// epoch of every `session:` stream (CONTRACTS-3.md section 11.2), and the
/// column `chat_turn.decoder_version`.
///
/// 2: every field of an event that a frame fills has a limit (section 5.6).
/// 3: `TurnCompleted.limit`, and the notes `account` and `limit_wait`
/// (CONTRACTS-6.md section 9).
pub const DECODER_VERSION: u32 = 3;

#[derive(Debug, thiserror::Error)]
pub enum DecodeError {
    /// The text is not a state that `Decoder::state` gave.
    #[error("the state of the decoder does not parse: {0}")]
    State(#[from] serde_json::Error),
    /// The state is of a decoder with another `DECODER_VERSION`.
    #[error("the state is of decoder version {found}, and this build has version {known}")]
    Version { found: u32, known: u32 },
}

type Events = Vec<pb::AgentEvent>;

/// What the decoder keeps of the process totals for one model, to give the
/// difference of the next `result` (section 5.7).
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
struct Totals {
    input: Option<u64>,
    cache_read: Option<u64>,
    cache_write: Option<u64>,
    output: Option<u64>,
    cost: Option<f64>,
}

/// What the decoder keeps of a tool call until its result. No input.
#[derive(Debug, Clone, Serialize, Deserialize)]
struct ToolCallState {
    name: String,
    title: String,
    parent: String,
    denied: bool,
}

/// The open turn. It is dropped when the turn closes, so the state stays
/// small.
#[derive(Debug, Clone, Serialize, Deserialize)]
struct TurnState {
    turn_id: String,
    prompt_id: String,
    interrupted: bool,
    tool_calls: BTreeMap<String, ToolCallState>,
    /// request ID -> item ID of the tool call.
    approvals: BTreeMap<String, String>,
    /// message ID -> count of `assistant` frames seen for it in this turn.
    msg_counts: BTreeMap<String, u32>,
    /// A `rate_limit_event` of this turn had the status `rejected`.
    rejected: bool,
    /// An `assistant` frame of this turn gave an item: the agent worked.
    worked: bool,
}

impl TurnState {
    fn fresh(turn_id: &str) -> TurnState {
        TurnState {
            turn_id: turn_id.to_string(),
            prompt_id: String::new(),
            interrupted: false,
            tool_calls: BTreeMap::new(),
            approvals: BTreeMap::new(),
            msg_counts: BTreeMap::new(),
            rejected: false,
            worked: false,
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

/// What `Decoder::limit_turn` gives.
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

/// The state of the decoder. The only thing that `state` writes.
#[derive(Debug, Clone, Serialize, Deserialize)]
struct State {
    decoder_version: u32,
    native_session_id: String,
    turn: Option<TurnState>,
    totals: BTreeMap<String, Totals>,
    limit: Option<LimitState>,
    /// The newest turn that ended: its ID, and whether the agent worked in
    /// it. A `limit_wait` note after a turn that ended at no limit waits
    /// for this one.
    last: Option<(String, bool)>,
}

/// The block that a `stream_event` started.
#[derive(Debug, Clone)]
struct StreamBlock {
    item_id: String,
    kind: BlockKind,
    text: u64,
    reasoning: u64,
    args: u64,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum BlockKind {
    Text,
    Reasoning,
}

/// What a decoder knows only from records with no place.
#[derive(Debug, Default)]
struct Stream {
    message_id: Option<String>,
    blocks: BTreeMap<u64, StreamBlock>,
}

/// The decoder of one chat. It lives as long as the engine has the chat in
/// memory, across the processes of the agent.
#[derive(Debug)]
pub struct Decoder {
    state: State,
    stream: Stream,
}

impl Decoder {
    /// A decoder at the start of a chat: no session, no turn, totals of zero.
    pub fn new() -> Decoder {
        Decoder {
            state: State {
                decoder_version: DECODER_VERSION,
                native_session_id: String::new(),
                turn: None,
                totals: BTreeMap::new(),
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
    /// in a fixed order).
    ///
    /// It holds what the next records with a place need, and no content of
    /// the chat (section 5.1, rule 6): the session ID, the open turn, the
    /// totals of the process for each model (section 5.7), an interrupt
    /// that the engine sent in this turn, the count of `assistant` frames
    /// for each message ID of the open turn, the tool calls of the open
    /// turn that have no result yet (ID, name, title, parent, if it was
    /// denied) and the pending approvals (request ID and item ID), and of
    /// a newest turn that ended at a usage limit its ID, whether the agent
    /// worked in it, and the reset that the chat waits for. No
    /// prompt text, no answer text, no tool input and no tool output.
    /// Nothing that only a record with no place gave. What belongs to a
    /// turn is dropped when the turn closes, so the text stays small.
    pub fn state(&self) -> String {
        serde_json::to_string(&self.state).unwrap_or_default()
    }

    /// The newest turn when it ended at a usage limit, until the next turn
    /// starts. The same live and after a reread of the journal: the session
    /// manager starts that turn again from it (CONTRACTS-6.md 9.2).
    pub fn limit_turn(&self) -> Option<LimitTurn> {
        self.state.limit.as_ref().map(|limit| LimitTurn {
            turn_id: limit.turn_id.clone(),
            worked: limit.worked,
            wait: limit.wait,
        })
    }

    /// Takes one record and returns its events, in their order.
    ///
    /// `source`, `ts_ms` and `payload` are those of the record. `at` is its
    /// place in the journal, or `None` for a frame that is not journaled
    /// (a `stream_event`). Every event gets `ts_ms`. A stored event gets
    /// `at` as `raw_ref`.
    ///
    /// It never fails and never panics, for any bytes. A payload that is
    /// not one JSON object (not UTF-8, not JSON, an array, a number, JSON
    /// nested too deep for `serde_json`) gives one `raw` event with the
    /// native type `not_json`. A known frame with a key of a wrong type is
    /// read as far as it goes: a value that is missing or wrong is empty,
    /// 0 or not set.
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
            Source::Sent => self.push_sent(&parsed, ts_ms, raw_ref),
            Source::Agent => self.push_frame(&parsed, ts_ms, raw_ref),
        };
        events.iter_mut().for_each(bound);
        events
    }

    // ------------------------------------------------------------ the turn

    fn turn_id(&self) -> String {
        self.state.turn.as_ref().map(|turn| turn.turn_id.clone()).unwrap_or_default()
    }

    fn auto_turn_id(&self, obj: &Value, ts_ms: u64) -> String {
        match obj.get("uuid").and_then(Value::as_str) {
            Some(uuid) if !uuid.is_empty() => format!("auto-{uuid}"),
            _ => format!("auto-{ts_ms}"),
        }
    }

    /// Opens a fresh turn for a `turn` note, an `assistant` frame or a
    /// `result` frame that comes while no turn is open. It replaces an open
    /// turn with no `turn_completed` (the session manager never does that).
    fn open_turn(&mut self, turn_id: &str, prompt_id: &str) {
        let mut turn = TurnState::fresh(turn_id);
        turn.prompt_id = prompt_id.to_string();
        self.state.turn = Some(turn);
        // A turn starts: the chat waits at no limit any more.
        self.state.limit = None;
    }

    // ------------------------------------------------------------ notes

    fn push_note(&mut self, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        match obj.get("pitwall").and_then(Value::as_str) {
            Some("prompt") => self.note_prompt(obj, ts_ms, raw_ref),
            Some("turn") => self.note_turn(obj, ts_ms, raw_ref),
            Some("cancel") => self.note_cancel(obj, ts_ms, raw_ref),
            Some("process") => self.note_process(ts_ms, raw_ref),
            Some("notice") => self.note_notice(obj, ts_ms, raw_ref),
            Some("approval") => self.note_approval(obj, ts_ms, raw_ref),
            Some("checkpoint") => self.note_checkpoint(obj, ts_ms, raw_ref),
            Some("restore") => self.note_restore(obj, ts_ms, raw_ref),
            Some("exit") => self.note_exit(obj, ts_ms, raw_ref),
            Some("account") => self.note_account(obj, ts_ms, raw_ref),
            Some("limit_wait") => self.note_limit_wait(obj, ts_ms, raw_ref),
            _ => vec![raw_event(ts_ms, &raw_native_type(obj), raw_ref)],
        }
    }

    fn note_prompt(&mut self, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let prompt_id = get_str(obj, "prompt_id").to_string();
        let blocks = notes::blocks_of(obj.get("blocks").unwrap_or(&Value::Null));
        let (preview, cut) = preview_blocks(&blocks);
        let event = make(
            ts_ms,
            &self.turn_id(),
            "",
            raw_ref,
            Body::Prompt(pb::PromptEvent {
                prompt_id,
                state: pb::PromptState::Accepted as i32,
                blocks: preview,
                cut,
            }),
        );
        vec![event]
    }

    fn note_turn(&mut self, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let turn_id = get_str(obj, "turn_id").to_string();
        let prompt_id = get_str(obj, "prompt_id").to_string();
        let blocks = notes::blocks_of(obj.get("blocks").unwrap_or(&Value::Null));
        self.open_turn(&turn_id, &prompt_id);
        let (item_blocks, text_cut) = item_blocks(&blocks);
        let item = pb::Item {
            item_id: format!("prompt-{prompt_id}"),
            kind: pb::ItemKind::UserMessage as i32,
            blocks: item_blocks,
            text_cut,
            ..Default::default()
        };
        vec![
            make(
                ts_ms,
                &turn_id,
                "",
                raw_ref,
                Body::TurnStarted(pb::TurnStarted {
                    prompt_id: prompt_id.clone(),
                }),
            ),
            make(
                ts_ms,
                &turn_id,
                "",
                raw_ref,
                Body::Prompt(pb::PromptEvent {
                    prompt_id: prompt_id.clone(),
                    state: pb::PromptState::Delivered as i32,
                    blocks: Vec::new(),
                    cut: false,
                }),
            ),
            make(
                ts_ms,
                &turn_id,
                &format!("prompt-{prompt_id}"),
                raw_ref,
                Body::ItemCompleted(pb::ItemCompleted { item: Some(item) }),
            ),
            make(
                ts_ms,
                &turn_id,
                "",
                raw_ref,
                Body::SessionState(pb::SessionStateChanged {
                    state: pb::SessionState::Running as i32,
                }),
            ),
        ]
    }

    fn note_cancel(&mut self, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let prompt_id = get_str(obj, "prompt_id").to_string();
        let event = make(
            ts_ms,
            &self.turn_id(),
            "",
            raw_ref,
            Body::Prompt(pb::PromptEvent {
                prompt_id,
                state: pb::PromptState::Cancelled as i32,
                blocks: Vec::new(),
                cut: false,
            }),
        );
        vec![event]
    }

    fn note_process(&mut self, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        self.state.totals.clear();
        self.state.turn = None;
        vec![make(
            ts_ms,
            "",
            "",
            raw_ref,
            Body::SessionState(pb::SessionStateChanged {
                state: pb::SessionState::Starting as i32,
            }),
        )]
    }

    fn note_notice(&mut self, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let notice = pb::Notice {
            level: notes::level_of(get_str(obj, "level")) as i32,
            text: get_str(obj, "text").to_string(),
        };
        vec![make(ts_ms, &self.turn_id(), "", raw_ref, Body::Notice(notice))]
    }

    /// The chat goes on under another account (CONTRACTS-6.md 9.1).
    fn note_account(&mut self, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let notice = pb::Notice {
            level: pb::NoticeLevel::Info as i32,
            text: format!("Now on account {}", get_str(obj, "to")),
        };
        vec![make(ts_ms, &self.turn_id(), "", raw_ref, Body::Notice(notice))]
    }

    /// The chat waits at a limit of its account (CONTRACTS-6.md 9.2). With
    /// no turn that ended at a limit before it, the chat waits for its
    /// newest turn: the engine writes the note also after a turn on a new
    /// account that failed with no answer.
    fn note_limit_wait(&mut self, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let resets_at_ms = get_u64(obj, "resets_at_ms").unwrap_or(0);
        match self.state.limit.as_mut() {
            Some(limit) => limit.wait = Some(resets_at_ms),
            None => {
                let (turn_id, worked) = self.state.last.clone().unwrap_or((String::new(), true));
                self.state.limit = Some(LimitState {
                    turn_id,
                    worked,
                    wait: Some(resets_at_ms),
                })
            }
        }
        vec![make(
            ts_ms,
            &self.turn_id(),
            "",
            raw_ref,
            Body::SessionState(pb::SessionStateChanged {
                state: pb::SessionState::LimitWait as i32,
            }),
        )]
    }

    fn note_approval(&mut self, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let request_id = get_str(obj, "request_id").to_string();
        let outcome = notes::outcome_of(get_str(obj, "outcome"));
        let by = notes::by_of(get_str(obj, "by"));
        let turn_id = self.turn_id();
        let mut events = vec![make(
            ts_ms,
            &turn_id,
            "",
            raw_ref,
            Body::ApprovalResolved(pb::ApprovalResolved {
                request_id: request_id.clone(),
                outcome: outcome as i32,
                by: by as i32,
            }),
        )];
        let pending = self.state.turn.as_mut().and_then(|turn| turn.approvals.remove(&request_id));
        if let Some(item_id) = pending {
            let allow = matches!(outcome, pb::ApprovalOutcome::AllowOnce | pb::ApprovalOutcome::AllowSession);
            let deny = matches!(outcome, pb::ApprovalOutcome::Deny);
            if deny
                && let Some(turn) = self.state.turn.as_mut()
                && let Some(call) = turn.tool_calls.get_mut(&item_id)
            {
                call.denied = true;
            }
            if allow {
                let item = self.tool_call_item(&item_id, pb::ToolStatus::Running, "", false, "", false);
                events.push(make(
                    ts_ms,
                    &turn_id,
                    &item_id,
                    raw_ref,
                    Body::ItemUpdated(pb::ItemUpdated { item: Some(item) }),
                ));
            }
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
        }
        events
    }

    fn note_checkpoint(&mut self, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let checkpoint = pb::CheckpointEvent {
            n: count_u32(obj, "n"),
            kind: notes::kind_of(get_str(obj, "kind")) as i32,
            restored: false,
            saved_as: 0,
        };
        vec![make(ts_ms, &self.turn_id(), "", raw_ref, Body::Checkpoint(checkpoint))]
    }

    fn note_restore(&mut self, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let checkpoint = pb::CheckpointEvent {
            n: count_u32(obj, "n"),
            kind: pb::CheckpointKind::Unspecified as i32,
            restored: true,
            saved_as: count_u32(obj, "saved_as"),
        };
        vec![make(ts_ms, &self.turn_id(), "", raw_ref, Body::Checkpoint(checkpoint))]
    }

    fn note_exit(&mut self, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let turn_id = self.turn_id();
        let mut events = Vec::new();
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
                    outcome: pb::ApprovalOutcome::Expired as i32,
                    by: pb::ApprovalBy::ProcessEnd as i32,
                }),
            ));
        }
        let calls: Vec<String> = self
            .state
            .turn
            .as_ref()
            .map(|turn| turn.tool_calls.keys().cloned().collect())
            .unwrap_or_default();
        for item_id in calls {
            let item = self.tool_call_item(&item_id, pb::ToolStatus::Cancelled, "", false, "", false);
            events.push(make(
                ts_ms,
                &turn_id,
                &item_id,
                raw_ref,
                Body::ItemCompleted(pb::ItemCompleted { item: Some(item) }),
            ));
        }
        if let Some(turn) = &self.state.turn {
            self.state.last = Some((turn.turn_id.clone(), turn.worked));
            events.push(make(
                ts_ms,
                &turn_id,
                "",
                raw_ref,
                Body::TurnCompleted(pb::TurnCompleted {
                    status: pb::TurnStatus::Failed as i32,
                    error_category: "process_exit".to_string(),
                    error_message: String::new(),
                    duration_ms: None,
                    num_turns: None,
                    limit: false,
                }),
            ));
        }
        events.push(make(
            ts_ms,
            &turn_id,
            "",
            raw_ref,
            Body::SessionExited(pb::SessionExited {
                code: obj.get("code").and_then(Value::as_i64).and_then(|value| i32::try_from(value).ok()),
                signal: get_str(obj, "signal").to_string(),
                reason: get_str(obj, "reason").to_string(),
            }),
        ));
        events.push(make(
            ts_ms,
            &turn_id,
            "",
            raw_ref,
            Body::SessionState(pb::SessionStateChanged {
                // A chat that waits at a limit still waits with no process:
                // the owner's choice comes after the stop of a change of
                // account, and after an idle stop (CONTRACTS-6.md 9.2).
                state: match self.state.limit.as_ref().and_then(|limit| limit.wait) {
                    Some(_) => pb::SessionState::LimitWait,
                    None => pb::SessionState::Exited,
                } as i32,
            }),
        ));
        self.state.turn = None;
        events
    }

    // ------------------------------------------------------------ sent lines

    fn push_sent(&mut self, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        match obj.get("type").and_then(Value::as_str) {
            Some("user") | Some("control_response") => Vec::new(),
            Some("control_request") => {
                let interrupt = obj
                    .get("request")
                    .and_then(|request| request.get("subtype"))
                    .and_then(Value::as_str)
                    == Some("interrupt");
                if interrupt && let Some(turn) = self.state.turn.as_mut() {
                    turn.interrupted = true;
                }
                Vec::new()
            }
            _ => vec![raw_event(ts_ms, &raw_native_type(obj), raw_ref)],
        }
    }

    // ------------------------------------------------------------ agent frames

    fn push_frame(&mut self, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        match obj.get("type").and_then(Value::as_str) {
            Some("control_response") => self.frame_control_response(obj, ts_ms, raw_ref),
            Some("control_request") => self.frame_control_request(obj, ts_ms, raw_ref),
            Some("control_cancel_request") => self.frame_cancel_request(obj, ts_ms, raw_ref),
            Some("system") => self.frame_system(obj, ts_ms, raw_ref),
            Some("stream_event") => self.frame_stream(obj, ts_ms),
            Some("assistant") => self.frame_assistant(obj, ts_ms, raw_ref),
            Some("user") => self.frame_user(obj, ts_ms, raw_ref),
            Some("result") => self.frame_result(obj, ts_ms, raw_ref),
            Some("rate_limit_event") => self.frame_rate_limit(obj, ts_ms, raw_ref),
            _ => vec![raw_event(ts_ms, &raw_native_type(obj), raw_ref)],
        }
    }

    fn frame_control_response(&mut self, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let response = obj.get("response");
        match response.and_then(|response| response.get("subtype")).and_then(Value::as_str) {
            Some("success") => Vec::new(),
            Some("error") => {
                let text = response
                    .and_then(|response| response.get("error"))
                    .and_then(Value::as_str)
                    .or_else(|| response.and_then(|response| response.get("response")).and_then(Value::as_str))
                    .unwrap_or("");
                vec![make(
                    ts_ms,
                    &self.turn_id(),
                    "",
                    raw_ref,
                    Body::Notice(pb::Notice {
                        level: pb::NoticeLevel::Error as i32,
                        text: text.to_string(),
                    }),
                )]
            }
            _ => vec![raw_event(ts_ms, &raw_native_type(obj), raw_ref)],
        }
    }

    fn frame_control_request(&mut self, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let subtype = obj
            .get("request")
            .and_then(|request| request.get("subtype"))
            .and_then(Value::as_str);
        match subtype {
            Some("can_use_tool") => self.frame_can_use_tool(obj, ts_ms, raw_ref),
            _ => vec![raw_event(ts_ms, &raw_native_type(obj), raw_ref)],
        }
    }

    fn frame_can_use_tool(&mut self, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let turn_id = self.turn_id();
        let request = obj.get("request").unwrap_or(&Value::Null);
        let request_id = get_str(obj, "request_id").to_string();
        let tool_use_id = get_str(request, "tool_use_id").to_string();
        let tool_name = get_str(request, "tool_name").to_string();
        let display = request.get("display_name").and_then(Value::as_str).filter(|name| !name.is_empty());
        let title = display.unwrap_or(&tool_name).to_string();
        let description = get_str(request, "description").to_string();
        let input = request.get("input").cloned().unwrap_or(Value::Null);
        let (input_json, input_cut) = input_json_of(&input);
        let mut events = vec![make(
            ts_ms,
            &turn_id,
            &tool_use_id,
            raw_ref,
            Body::ApprovalRequested(pb::ApprovalRequested {
                request_id: request_id.clone(),
                tool_name,
                title,
                description,
                input_json,
                input_cut,
                options: vec![pb::ApprovalOption::AllowOnce as i32, pb::ApprovalOption::Deny as i32],
                server: String::new(),
            }),
        )];
        let item = self.tool_call_item(&tool_use_id, pb::ToolStatus::AwaitingApproval, "", false, "", false);
        events.push(make(
            ts_ms,
            &turn_id,
            &tool_use_id,
            raw_ref,
            Body::ItemUpdated(pb::ItemUpdated { item: Some(item) }),
        ));
        if let Some(turn) = self.state.turn.as_mut() {
            turn.approvals.insert(request_id, tool_use_id.clone());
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

    fn frame_cancel_request(&mut self, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let request_id = get_str(obj, "request_id").to_string();
        let pending = self.state.turn.as_mut().and_then(|turn| turn.approvals.remove(&request_id));
        if pending.is_none() {
            return Vec::new();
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

    fn frame_system(&mut self, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        match obj.get("subtype").and_then(Value::as_str) {
            Some("init") => self.frame_init(obj, ts_ms, raw_ref),
            Some("session_state_changed") | Some("status") => Vec::new(),
            Some("thinking_tokens") => self.frame_thinking_tokens(obj, ts_ms),
            _ => vec![raw_event(ts_ms, &raw_native_type(obj), raw_ref)],
        }
    }

    fn frame_init(&mut self, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let native_session_id = get_str(obj, "session_id").to_string();
        self.state.native_session_id = native_session_id.clone();
        let started = pb::SessionStarted {
            native_session_id,
            agent_version: get_str(obj, "claude_code_version").to_string(),
            model: get_str(obj, "model").to_string(),
            permission_mode: get_str(obj, "permissionMode").to_string(),
            tools: string_array(obj, "tools"),
            commands: string_array(obj, "slash_commands"),
            capabilities: string_array(obj, "capabilities"),
        };
        vec![make(ts_ms, &self.turn_id(), "", raw_ref, Body::SessionStarted(started))]
    }

    fn frame_thinking_tokens(&mut self, obj: &Value, ts_ms: u64) -> Events {
        let Some(block) = self
            .stream
            .blocks
            .values()
            .find(|block| block.kind == BlockKind::Reasoning)
            .cloned()
        else {
            return Vec::new();
        };
        let estimated = obj
            .get("estimated_tokens")
            .and_then(Value::as_u64)
            .and_then(|value| u32::try_from(value).ok());
        let delta = pb::ItemDelta {
            channel: pb::DeltaChannel::Reasoning as i32,
            text: String::new(),
            estimated_tokens: estimated,
            cut: false,
            offset: block.reasoning,
        };
        vec![make(ts_ms, &self.turn_id(), &block.item_id, None, Body::ItemDelta(delta))]
    }

    fn frame_stream(&mut self, obj: &Value, ts_ms: u64) -> Events {
        let Some(event) = obj.get("event").filter(|event| event.is_object()) else {
            return Vec::new();
        };
        match event.get("type").and_then(Value::as_str) {
            Some("message_start") => {
                self.stream.message_id = event
                    .get("message")
                    .and_then(|message| message.get("id"))
                    .and_then(Value::as_str)
                    .map(str::to_string)
                    .or_else(|| obj.get("api_message_id").and_then(Value::as_str).map(str::to_string));
                self.stream.blocks.clear();
                Vec::new()
            }
            Some("content_block_start") => self.frame_block_start(event, ts_ms),
            Some("content_block_delta") => self.frame_block_delta(event, ts_ms),
            _ => Vec::new(),
        }
    }

    fn frame_block_start(&mut self, event: &Value, ts_ms: u64) -> Events {
        let Some(block) = event.get("content_block") else {
            return Vec::new();
        };
        let index = event.get("index").and_then(Value::as_u64).unwrap_or(0);
        let message = self.stream.message_id.clone().unwrap_or_default();
        let (kind, item_id, item) = match block.get("type").and_then(Value::as_str) {
            Some("text") => {
                let item_id = format!("{message}/{index}");
                let item = pb::Item {
                    item_id: item_id.clone(),
                    kind: pb::ItemKind::AssistantText as i32,
                    ..Default::default()
                };
                (BlockKind::Text, item_id, item)
            }
            Some("thinking") => {
                let item_id = format!("{message}/{index}");
                let item = pb::Item {
                    item_id: item_id.clone(),
                    kind: pb::ItemKind::Reasoning as i32,
                    ..Default::default()
                };
                (BlockKind::Reasoning, item_id, item)
            }
            Some("tool_use") => {
                let item_id = get_str(block, "id").to_string();
                let name = get_str(block, "name").to_string();
                let input = block.get("input").cloned().unwrap_or(Value::Null);
                let (input_json, input_cut) = input_json_of(&input);
                let item = tool_item(
                    &item_id,
                    &name,
                    &title_for(&name, &input),
                    "",
                    pb::ToolStatus::Pending,
                    &input_json,
                    input_cut,
                    "",
                    false,
                );
                // A `tool_use` block is not a reasoning block: `Text` keeps
                // it out of the search of `thinking_tokens`.
                (BlockKind::Text, item_id, item)
            }
            _ => return Vec::new(),
        };
        self.stream.blocks.insert(
            index,
            StreamBlock {
                item_id: item_id.clone(),
                kind,
                text: 0,
                reasoning: 0,
                args: 0,
            },
        );
        vec![make(
            ts_ms,
            &self.turn_id(),
            &item_id,
            None,
            Body::ItemStarted(pb::ItemStarted { item: Some(item) }),
        )]
    }

    fn frame_block_delta(&mut self, event: &Value, ts_ms: u64) -> Events {
        let index = event.get("index").and_then(Value::as_u64).unwrap_or(0);
        let Some(delta) = event.get("delta") else {
            return Vec::new();
        };
        let (channel, text, counter) = match delta.get("type").and_then(Value::as_str) {
            Some("text_delta") => (pb::DeltaChannel::Text, get_str(delta, "text").to_string(), 0u8),
            Some("thinking_delta") => (pb::DeltaChannel::Reasoning, get_str(delta, "thinking").to_string(), 1u8),
            Some("input_json_delta") => {
                let text = get_str(delta, "partial_json").to_string();
                if text.is_empty() {
                    return Vec::new();
                }
                (pb::DeltaChannel::Args, text, 2u8)
            }
            _ => return Vec::new(),
        };
        let turn_id = self.turn_id();
        let Some(block) = self.stream.blocks.get_mut(&index) else {
            return Vec::new();
        };
        let offset = match counter {
            0 => block.text,
            1 => block.reasoning,
            _ => block.args,
        };
        let added = u64::try_from(text.len()).unwrap_or(u64::MAX);
        match counter {
            0 => block.text = block.text.saturating_add(added),
            1 => block.reasoning = block.reasoning.saturating_add(added),
            _ => block.args = block.args.saturating_add(added),
        }
        let item_id = block.item_id.clone();
        let delta = pb::ItemDelta {
            channel: channel as i32,
            text,
            estimated_tokens: None,
            cut: false,
            offset,
        };
        vec![make(ts_ms, &turn_id, &item_id, None, Body::ItemDelta(delta))]
    }

    fn frame_assistant(&mut self, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let mut events = Vec::new();
        if self.state.turn.is_none() && raw_ref.is_some() {
            let auto = self.auto_turn_id(obj, ts_ms);
            self.open_turn(&auto, "");
            events.push(make(
                ts_ms,
                &auto,
                "",
                raw_ref,
                Body::TurnStarted(pb::TurnStarted { prompt_id: String::new() }),
            ));
        }
        let turn_id = self.turn_id();
        let message = obj.get("message");
        let model = message
            .and_then(|message| message.get("model"))
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_string();
        if model == "<synthetic>" {
            let text = message
                .and_then(|message| message.get("content"))
                .and_then(Value::as_array)
                .map(|content| {
                    content
                        .iter()
                        .filter(|block| block.get("type").and_then(Value::as_str) == Some("text"))
                        .filter_map(|block| block.get("text").and_then(Value::as_str))
                        .collect::<Vec<_>>()
                        .join("\n")
                })
                .unwrap_or_default();
            events.push(make(
                ts_ms,
                &turn_id,
                "",
                raw_ref,
                Body::Notice(pb::Notice {
                    level: pb::NoticeLevel::Info as i32,
                    text,
                }),
            ));
            return events;
        }
        let message_id = message
            .and_then(|message| message.get("id"))
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_string();
        let parent = obj.get("parent_tool_use_id").and_then(Value::as_str).unwrap_or("").to_string();
        let context_used = message.and_then(|message| message.get("usage")).map(|usage| {
            get_u64(usage, "input_tokens")
                .unwrap_or(0)
                .saturating_add(get_u64(usage, "cache_read_input_tokens").unwrap_or(0))
                .saturating_add(get_u64(usage, "cache_creation_input_tokens").unwrap_or(0))
        });
        let index = self
            .state
            .turn
            .as_ref()
            .and_then(|turn| turn.msg_counts.get(&message_id).copied())
            .unwrap_or(0);
        let content: Vec<Value> = message
            .and_then(|message| message.get("content"))
            .and_then(Value::as_array)
            .cloned()
            .unwrap_or_default();
        for block in &content {
            let item = match block.get("type").and_then(Value::as_str) {
                Some("text") => {
                    let (text, text_cut) = cut_text(get_str(block, "text"), ITEM_TEXT_EVENT_MAX_BYTES);
                    pb::Item {
                        item_id: format!("{message_id}/{index}"),
                        kind: pb::ItemKind::AssistantText as i32,
                        text,
                        text_cut,
                        model: model.clone(),
                        ..Default::default()
                    }
                }
                Some("thinking") => {
                    let (text, text_cut) = cut_text(get_str(block, "thinking"), ITEM_TEXT_EVENT_MAX_BYTES);
                    pb::Item {
                        item_id: format!("{message_id}/{index}"),
                        kind: pb::ItemKind::Reasoning as i32,
                        text,
                        text_cut,
                        ..Default::default()
                    }
                }
                Some("redacted_thinking") => pb::Item {
                    item_id: format!("{message_id}/{index}"),
                    kind: pb::ItemKind::Reasoning as i32,
                    redacted: true,
                    ..Default::default()
                },
                Some("tool_use") => {
                    let item_id = get_str(block, "id").to_string();
                    let name = get_str(block, "name").to_string();
                    let input = block.get("input").cloned().unwrap_or(Value::Null);
                    let (input_json, input_cut) = input_json_of(&input);
                    let title = title_for(&name, &input);
                    if let Some(turn) = self.state.turn.as_mut() {
                        turn.tool_calls.insert(
                            item_id.clone(),
                            ToolCallState {
                                name: name.clone(),
                                title: title.clone(),
                                parent: parent.clone(),
                                denied: false,
                            },
                        );
                    }
                    tool_item(
                        &item_id,
                        &name,
                        &title,
                        &parent,
                        pb::ToolStatus::Running,
                        &input_json,
                        input_cut,
                        "",
                        false,
                    )
                }
                _ => continue,
            };
            let item_id = item.item_id.clone();
            if raw_ref.is_some()
                && let Some(turn) = self.state.turn.as_mut()
            {
                turn.worked = true;
            }
            events.push(make(
                ts_ms,
                &turn_id,
                &item_id,
                raw_ref,
                Body::ItemCompleted(pb::ItemCompleted { item: Some(item) }),
            ));
        }
        if let Some(turn) = self.state.turn.as_mut() {
            turn.msg_counts.insert(message_id.clone(), index.saturating_add(1));
        }
        if index == 0 {
            events.push(make(
                ts_ms,
                &turn_id,
                "",
                raw_ref,
                Body::UsageUpdated(pb::UsageUpdated {
                    context_used,
                    model,
                    turn: Vec::new(),
                }),
            ));
        }
        events
    }

    fn frame_user(&mut self, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        if obj.get("isReplay").and_then(Value::as_bool).unwrap_or(false) {
            return Vec::new();
        }
        let turn_id = self.turn_id();
        let content = obj.get("message").and_then(|message| message.get("content"));
        if let Some(list) = content.and_then(Value::as_array) {
            let results: Vec<&Value> = list
                .iter()
                .filter(|block| block.get("type").and_then(Value::as_str) == Some("tool_result"))
                .collect();
            if !results.is_empty() {
                let mut events = Vec::new();
                for block in results {
                    let item_id = get_str(block, "tool_use_id").to_string();
                    let is_error = block.get("is_error").and_then(Value::as_bool).unwrap_or(false);
                    let denied = self
                        .state
                        .turn
                        .as_ref()
                        .and_then(|turn| turn.tool_calls.get(&item_id))
                        .map(|call| call.denied)
                        .unwrap_or(false);
                    let status = if denied {
                        pb::ToolStatus::Declined
                    } else if is_error {
                        pb::ToolStatus::Failed
                    } else {
                        pb::ToolStatus::Completed
                    };
                    let (output, output_cut) = cut_text(&tool_result_output(block.get("content")), TOOL_OUTPUT_EVENT_MAX_BYTES);
                    let item = self.tool_call_item(&item_id, status, "", false, &output, output_cut);
                    if let Some(turn) = self.state.turn.as_mut() {
                        turn.tool_calls.remove(&item_id);
                    }
                    events.push(make(
                        ts_ms,
                        &turn_id,
                        &item_id,
                        raw_ref,
                        Body::ItemCompleted(pb::ItemCompleted { item: Some(item) }),
                    ));
                }
                return events;
            }
        }
        let item_id = get_str(obj, "uuid").to_string();
        let (blocks, text_cut) = synthetic_blocks(content);
        let item = pb::Item {
            item_id: item_id.clone(),
            kind: pb::ItemKind::UserMessage as i32,
            blocks,
            synthetic: true,
            text_cut,
            ..Default::default()
        };
        vec![make(
            ts_ms,
            &turn_id,
            &item_id,
            raw_ref,
            Body::ItemCompleted(pb::ItemCompleted { item: Some(item) }),
        )]
    }

    fn frame_result(&mut self, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let mut events = Vec::new();
        if self.state.turn.is_none() && raw_ref.is_some() {
            let auto = self.auto_turn_id(obj, ts_ms);
            self.open_turn(&auto, "");
            events.push(make(
                ts_ms,
                &auto,
                "",
                raw_ref,
                Body::TurnStarted(pb::TurnStarted { prompt_id: String::new() }),
            ));
        }
        let turn_id = self.turn_id();
        let interrupted = self.state.turn.as_ref().map(|turn| turn.interrupted).unwrap_or(false);
        let calls: Vec<String> = self
            .state
            .turn
            .as_ref()
            .map(|turn| turn.tool_calls.keys().cloned().collect())
            .unwrap_or_default();
        for item_id in calls {
            let item = self.tool_call_item(&item_id, pb::ToolStatus::Cancelled, "", false, "", false);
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
        let entries = self.turn_usage(obj.get("modelUsage"));
        events.push(make(
            ts_ms,
            &turn_id,
            "",
            raw_ref,
            Body::UsageUpdated(pb::UsageUpdated {
                context_used: None,
                model: String::new(),
                turn: entries,
            }),
        ));
        let (status, category, message) = turn_status(obj, interrupted);
        let rejected = self.state.turn.as_ref().is_some_and(|turn| turn.rejected);
        let limit = is_limit(obj, rejected);
        let worked = self.state.turn.as_ref().is_some_and(|turn| turn.worked);
        if raw_ref.is_some() {
            self.state.last = Some((turn_id.clone(), worked));
        }
        if limit && raw_ref.is_some() {
            self.state.limit = Some(LimitState {
                turn_id: turn_id.clone(),
                worked,
                wait: None,
            });
        }
        events.push(make(
            ts_ms,
            &turn_id,
            "",
            raw_ref,
            Body::TurnCompleted(pb::TurnCompleted {
                status: status as i32,
                error_category: category,
                error_message: message,
                duration_ms: get_u64(obj, "duration_ms"),
                num_turns: get_u64(obj, "num_turns").and_then(|value| u32::try_from(value).ok()),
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
        self.state.turn = None;
        events
    }

    fn frame_rate_limit(&mut self, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
        let info = obj.get("rate_limit_info");
        let rejected = info.is_some_and(|info| get_str(info, "status") == "rejected");
        if rejected
            && raw_ref.is_some()
            && let Some(turn) = self.state.turn.as_mut()
        {
            turn.rejected = true;
        }
        let mut windows = Vec::new();
        if let Some(unified) = info.and_then(|info| info.get("unifiedWindows")).and_then(Value::as_object) {
            let mut keys: Vec<&String> = unified.keys().collect();
            keys.sort();
            for key in keys {
                windows.push(limit_window(key, &unified[key]));
            }
        } else {
            windows.push(pb::LimitWindow {
                id: info
                    .and_then(|info| info.get("rateLimitType"))
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_string(),
                used_percent: None,
                resets_at_ms: info
                    .and_then(|info| info.get("resetsAt"))
                    .and_then(Value::as_u64)
                    .map(resets_ms)
                    .unwrap_or(0),
                status: info
                    .and_then(|info| info.get("status"))
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_string(),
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

    // ------------------------------------------------------------ usage

    fn turn_usage(&mut self, model_usage: Option<&Value>) -> Vec<pb::ModelUsage> {
        let mut entries = Vec::new();
        let Some(usage) = model_usage.and_then(Value::as_object) else {
            return entries;
        };
        let mut keys: Vec<&String> = usage.keys().collect();
        keys.sort();
        for key in keys {
            let value = &usage[key];
            let input = get_u64(value, "inputTokens");
            let cache_read = get_u64(value, "cacheReadInputTokens");
            let cache_write = get_u64(value, "cacheCreationInputTokens");
            let output = get_u64(value, "outputTokens");
            let cost = value.get("costUSD").and_then(Value::as_f64);
            let context_window = get_u64(value, "contextWindow");
            let old = self.state.totals.get(key).cloned().unwrap_or_default();
            let underflow = [input, cache_read, cache_write, output]
                .into_iter()
                .zip([old.input, old.cache_read, old.cache_write, old.output])
                .any(|(new, old)| matches!((new, old), (Some(new), Some(old)) if new < old));
            let (new_input, new_cache_read, new_cache_write, new_output, new_cost) = if underflow {
                (input, cache_read, cache_write, output, cost)
            } else {
                (
                    diff_u64(input, old.input),
                    diff_u64(cache_read, old.cache_read),
                    diff_u64(cache_write, old.cache_write),
                    diff_u64(output, old.output),
                    diff_f64(cost, old.cost),
                )
            };
            let nonzero = [new_input, new_cache_read, new_cache_write, new_output]
                .into_iter()
                .any(|diff| diff.is_some_and(|value| value != 0))
                || new_cost.is_some_and(|value| value != 0.0);
            if nonzero {
                entries.push(pb::ModelUsage {
                    model: key.clone(),
                    input_new: new_input,
                    cache_read: new_cache_read,
                    cache_write: new_cache_write,
                    output: new_output,
                    reasoning: None,
                    cost_reported_usd: new_cost,
                    context_window,
                });
            }
            self.state.totals.insert(
                key.clone(),
                Totals {
                    input: input.or(old.input),
                    cache_read: cache_read.or(old.cache_read),
                    cache_write: cache_write.or(old.cache_write),
                    output: output.or(old.output),
                    cost: cost.or(old.cost),
                },
            );
        }
        entries
    }

    // ------------------------------------------------------------ tool calls

    fn tool_call_item(
        &self,
        item_id: &str,
        status: pb::ToolStatus,
        input_json: &str,
        input_cut: bool,
        output: &str,
        output_cut: bool,
    ) -> pb::Item {
        let (name, title, parent) = self
            .state
            .turn
            .as_ref()
            .and_then(|turn| turn.tool_calls.get(item_id))
            .map(|call| (call.name.clone(), call.title.clone(), call.parent.clone()))
            .unwrap_or_default();
        tool_item(item_id, &name, &title, &parent, status, input_json, input_cut, output, output_cut)
    }
}

impl Default for Decoder {
    fn default() -> Decoder {
        Decoder::new()
    }
}

// ------------------------------------------------------------ helpers

fn make(ts_ms: u64, turn_id: &str, item_id: &str, raw_ref: Option<pb::RecordRef>, body: Body) -> pb::AgentEvent {
    pb::AgentEvent {
        seq: 0,
        ts_ms,
        turn_id: turn_id.to_string(),
        item_id: item_id.to_string(),
        raw_ref,
        body: Some(body),
    }
}

/// Cuts a text at a character border at or below `max` bytes. True when
/// it was longer.
fn shorten(text: &mut String, max: usize) -> bool {
    if text.len() <= max {
        return false;
    }
    let mut end = max;
    while !text.is_char_boundary(end) {
        end -= 1;
    }
    text.truncate(end);
    true
}

/// An ID, a name, a model, a status or a path: `EVENT_NAME_MAX_BYTES`.
fn bound_name(name: &mut String) {
    shorten(name, EVENT_NAME_MAX_BYTES);
}

/// A title: `TOOL_TITLE_MAX` characters.
fn bound_title(title: &mut String) {
    if let Some((end, _)) = title.char_indices().nth(TOOL_TITLE_MAX) {
        title.truncate(end);
    }
}

/// The blocks of one message: at most `EVENT_LIST_MAX` of them, and all
/// together at most `ITEM_BLOCKS_EVENT_MAX_BYTES`. A block that passes the
/// total is cut, and the blocks after it are left out. True when something
/// was cut or left out.
fn bound_blocks(blocks: &mut Vec<pb::PromptBlock>) -> bool {
    let mut left = ITEM_BLOCKS_EVENT_MAX_BYTES;
    let mut cut = false;
    let mut kept = 0;
    for block in blocks.iter_mut().take(EVENT_LIST_MAX) {
        if left == 0 {
            break;
        }
        left -= match &mut block.block {
            Some(pb::prompt_block::Block::Text(text)) => {
                cut |= shorten(text, left);
                text.len()
            }
            Some(pb::prompt_block::Block::Attachment(attachment)) => {
                bound_name(&mut attachment.path);
                bound_name(&mut attachment.media_type);
                (attachment.path.len() + attachment.media_type.len()).min(left)
            }
            None => 0,
        };
        kept += 1;
    }
    cut |= kept < blocks.len();
    blocks.truncate(kept);
    cut
}

fn bound_item(item: &mut pb::Item) {
    for name in [&mut item.item_id, &mut item.model, &mut item.name, &mut item.parent_item_id] {
        bound_name(name);
    }
    bound_title(&mut item.title);
    item.text_cut |= shorten(&mut item.text, ITEM_TEXT_EVENT_MAX_BYTES);
    item.output_cut |= shorten(&mut item.output, TOOL_OUTPUT_EVENT_MAX_BYTES);
    if item.input_json.len() > TOOL_INPUT_EVENT_MAX_BYTES {
        item.input_json = CUT_INPUT.to_string();
        item.input_cut = true;
    }
    item.text_cut |= bound_blocks(&mut item.blocks);
}

/// Section 5.6: an encoded `SessionEvent` is at most
/// `SESSION_EVENT_MAX_BYTES`, whatever the agent prints. The long texts
/// are cut where they are made. This is the last step for every event: it
/// cuts every other field that a frame or a note fills, and every list.
/// The start is kept. It is here, in the decoder, so that the live chat
/// and the chat that is read again are the same.
fn bound(event: &mut pb::AgentEvent) {
    bound_name(&mut event.turn_id);
    bound_name(&mut event.item_id);
    match &mut event.body {
        Some(Body::SessionStarted(started)) => {
            for name in [
                &mut started.native_session_id,
                &mut started.agent_version,
                &mut started.model,
                &mut started.permission_mode,
            ] {
                bound_name(name);
            }
            for list in [&mut started.tools, &mut started.commands, &mut started.capabilities] {
                list.truncate(EVENT_LIST_MAX);
                list.iter_mut().for_each(bound_name);
            }
        }
        Some(Body::TurnStarted(started)) => bound_name(&mut started.prompt_id),
        Some(Body::Prompt(prompt)) => {
            bound_name(&mut prompt.prompt_id);
            prompt.cut |= bound_blocks(&mut prompt.blocks);
        }
        Some(Body::ItemStarted(pb::ItemStarted { item: Some(item) }))
        | Some(Body::ItemUpdated(pb::ItemUpdated { item: Some(item) }))
        | Some(Body::ItemCompleted(pb::ItemCompleted { item: Some(item) })) => bound_item(item),
        // The client drops the deltas that follow (their offset does not
        // fit), and the item waits for its `item_completed` (5.5).
        Some(Body::ItemDelta(delta)) => {
            shorten(&mut delta.text, ITEM_TEXT_EVENT_MAX_BYTES);
        }
        Some(Body::ApprovalRequested(requested)) => {
            bound_name(&mut requested.request_id);
            bound_name(&mut requested.tool_name);
            bound_title(&mut requested.title);
            bound_name(&mut requested.server);
            shorten(&mut requested.description, EVENT_TEXT_MAX_BYTES);
        }
        Some(Body::ApprovalResolved(resolved)) => bound_name(&mut resolved.request_id),
        Some(Body::UsageUpdated(usage)) => {
            bound_name(&mut usage.model);
            usage.turn.truncate(EVENT_LIST_MAX);
            usage.turn.iter_mut().for_each(|entry| bound_name(&mut entry.model));
        }
        Some(Body::RatelimitUpdated(limits)) => {
            bound_name(&mut limits.source);
            limits.windows.truncate(EVENT_LIST_MAX);
            for window in &mut limits.windows {
                bound_name(&mut window.id);
                bound_name(&mut window.status);
            }
        }
        Some(Body::Notice(notice)) => {
            shorten(&mut notice.text, EVENT_TEXT_MAX_BYTES);
        }
        Some(Body::TurnCompleted(completed)) => {
            bound_name(&mut completed.error_category);
            shorten(&mut completed.error_message, EVENT_TEXT_MAX_BYTES);
        }
        Some(Body::SessionExited(exited)) => {
            bound_name(&mut exited.signal);
            bound_name(&mut exited.reason);
        }
        Some(Body::Raw(raw)) => bound_name(&mut raw.native_type),
        Some(Body::NestedRun(run)) => {
            bound_name(&mut run.chat_id);
            bound_name(&mut run.agent);
            bound_name(&mut run.model);
            bound_title(&mut run.title);
        }
        Some(Body::ItemStarted(_))
        | Some(Body::ItemUpdated(_))
        | Some(Body::ItemCompleted(_))
        | Some(Body::SessionState(_))
        | Some(Body::Checkpoint(_))
        | None => {}
    }
}

fn raw_event(ts_ms: u64, native_type: &str, raw_ref: Option<pb::RecordRef>) -> pb::AgentEvent {
    make(
        ts_ms,
        "",
        "",
        raw_ref,
        Body::Raw(pb::RawEvent {
            native_type: native_type.to_string(),
        }),
    )
}

fn raw_native_type(obj: &Value) -> String {
    if let Some(kind) = obj.get("pitwall").and_then(Value::as_str) {
        return format!("pitwall/{kind}");
    }
    let Some(native) = obj.get("type").and_then(Value::as_str) else {
        return "unknown".to_string();
    };
    let subtype = if native == "control_request" {
        obj.get("request")
            .and_then(|request| request.get("subtype"))
            .and_then(Value::as_str)
    } else {
        obj.get("subtype").and_then(Value::as_str)
    };
    match subtype {
        Some(subtype) => format!("{native}/{subtype}"),
        None => native.to_string(),
    }
}

fn get_str<'a>(value: &'a Value, key: &str) -> &'a str {
    value.get(key).and_then(Value::as_str).unwrap_or("")
}

fn get_u64(value: &Value, key: &str) -> Option<u64> {
    value.get(key).and_then(Value::as_u64)
}

fn count_u32(value: &Value, key: &str) -> u32 {
    value
        .get(key)
        .and_then(Value::as_u64)
        .and_then(|number| u32::try_from(number).ok())
        .unwrap_or(0)
}

fn string_array(value: &Value, key: &str) -> Vec<String> {
    value
        .get(key)
        .and_then(Value::as_array)
        .map(|list| list.iter().filter_map(Value::as_str).map(str::to_string).collect())
        .unwrap_or_default()
}

fn resets_ms(seconds: u64) -> u64 {
    seconds.saturating_mul(1000)
}

fn limit_window(id: &str, value: &Value) -> pb::LimitWindow {
    pb::LimitWindow {
        id: id.to_string(),
        used_percent: value.get("utilization").and_then(Value::as_f64).map(|used| used * 100.0),
        resets_at_ms: value.get("resetsAt").and_then(Value::as_u64).map(resets_ms).unwrap_or(0),
        status: value.get("status").and_then(Value::as_str).unwrap_or("").to_string(),
    }
}

/// A cut text ends at a character border at or below `max` bytes.
fn cut_text(text: &str, max: usize) -> (String, bool) {
    if text.len() <= max {
        return (text.to_string(), false);
    }
    let mut end = max;
    while end > 0 && !text.is_char_boundary(end) {
        end -= 1;
    }
    (text[..end].to_string(), true)
}

fn preview_blocks(blocks: &[pb::PromptBlock]) -> (Vec<pb::PromptBlock>, bool) {
    let mut cut = false;
    let preview = blocks
        .iter()
        .map(|block| match &block.block {
            Some(pb::prompt_block::Block::Text(text)) => {
                let (text, was_cut) = cut_text(text, PROMPT_PREVIEW_MAX_BYTES);
                cut |= was_cut;
                pb::PromptBlock {
                    block: Some(pb::prompt_block::Block::Text(text)),
                }
            }
            other => pb::PromptBlock { block: other.clone() },
        })
        .collect();
    (preview, cut)
}

fn item_blocks(blocks: &[pb::PromptBlock]) -> (Vec<pb::PromptBlock>, bool) {
    let mut cut = false;
    let items = blocks
        .iter()
        .map(|block| match &block.block {
            Some(pb::prompt_block::Block::Text(text)) => {
                let (text, was_cut) = cut_text(text, ITEM_TEXT_EVENT_MAX_BYTES);
                cut |= was_cut;
                pb::PromptBlock {
                    block: Some(pb::prompt_block::Block::Text(text)),
                }
            }
            other => pb::PromptBlock { block: other.clone() },
        })
        .collect();
    (items, cut)
}

fn synthetic_blocks(content: Option<&Value>) -> (Vec<pb::PromptBlock>, bool) {
    match content {
        Some(Value::String(text)) => {
            let (text, cut) = cut_text(text, ITEM_TEXT_EVENT_MAX_BYTES);
            (
                vec![pb::PromptBlock {
                    block: Some(pb::prompt_block::Block::Text(text)),
                }],
                cut,
            )
        }
        Some(Value::Array(list)) => {
            let mut cut = false;
            let blocks = list
                .iter()
                .filter(|block| block.get("type").and_then(Value::as_str) == Some("text"))
                .map(|block| {
                    let (text, was_cut) = cut_text(get_str(block, "text"), ITEM_TEXT_EVENT_MAX_BYTES);
                    cut |= was_cut;
                    pb::PromptBlock {
                        block: Some(pb::prompt_block::Block::Text(text)),
                    }
                })
                .collect();
            (blocks, cut)
        }
        _ => (Vec::new(), false),
    }
}

fn tool_result_output(content: Option<&Value>) -> String {
    match content {
        Some(Value::String(text)) => text.clone(),
        Some(Value::Array(list)) => list
            .iter()
            .filter(|block| block.get("type").and_then(Value::as_str) == Some("text"))
            .filter_map(|block| block.get("text").and_then(Value::as_str))
            .collect::<Vec<_>>()
            .join("\n"),
        _ => String::new(),
    }
}

/// What `input_json` holds when the input is not sent (section 5.6).
pub const CUT_INPUT: &str = "{\"cut\":true}";

fn input_json_of(input: &Value) -> (String, bool) {
    let text = serde_json::to_string(input).unwrap_or_default();
    if text.len() > TOOL_INPUT_EVENT_MAX_BYTES {
        (CUT_INPUT.to_string(), true)
    } else {
        (text, false)
    }
}

fn tool_kind_for(name: &str) -> pb::ToolKind {
    match name {
        "Read" | "NotebookRead" => pb::ToolKind::Read,
        "Write" | "Edit" | "MultiEdit" | "NotebookEdit" => pb::ToolKind::Edit,
        "Glob" | "Grep" | "ToolSearch" => pb::ToolKind::Search,
        "Bash" | "BashOutput" | "KillShell" => pb::ToolKind::Execute,
        "WebFetch" | "WebSearch" => pb::ToolKind::Fetch,
        "Task" | "Agent" => pb::ToolKind::Agent,
        "AskUserQuestion" => pb::ToolKind::Question,
        "ExitPlanMode" => pb::ToolKind::PlanExit,
        _ if name.starts_with("mcp__") => pb::ToolKind::Mcp,
        _ => pb::ToolKind::Other,
    }
}

fn title_for(name: &str, input: &Value) -> String {
    let full = if let Some(path) = input.get("file_path").and_then(Value::as_str) {
        path.rsplit('/').next().unwrap_or("").to_string()
    } else if name == "Bash" {
        if let Some(description) = input.get("description").and_then(Value::as_str) {
            description.to_string()
        } else {
            input
                .get("command")
                .and_then(Value::as_str)
                .map(|command| command.split('\n').next().unwrap_or("").to_string())
                .unwrap_or_default()
        }
    } else {
        String::new()
    };
    full.chars().take(TOOL_TITLE_MAX).collect()
}

#[allow(clippy::too_many_arguments)]
fn tool_item(
    item_id: &str,
    name: &str,
    title: &str,
    parent: &str,
    status: pb::ToolStatus,
    input_json: &str,
    input_cut: bool,
    output: &str,
    output_cut: bool,
) -> pb::Item {
    pb::Item {
        item_id: item_id.to_string(),
        kind: pb::ItemKind::ToolCall as i32,
        name: name.to_string(),
        tool_kind: tool_kind_for(name) as i32,
        title: title.to_string(),
        input_json: input_json.to_string(),
        input_cut,
        status: status as i32,
        output: output.to_string(),
        output_cut,
        parent_item_id: parent.to_string(),
        ..Default::default()
    }
}

fn diff_u64(new: Option<u64>, old: Option<u64>) -> Option<u64> {
    match (new, old) {
        (Some(new), Some(old)) => new.checked_sub(old),
        (Some(new), None) => Some(new),
        (None, _) => None,
    }
}

fn diff_f64(new: Option<f64>, old: Option<f64>) -> Option<f64> {
    match (new, old) {
        (Some(new), Some(old)) => Some(new - old),
        (Some(new), None) => Some(new),
        (None, _) => None,
    }
}

fn errors_text(obj: &Value) -> String {
    obj.get("errors")
        .and_then(Value::as_array)
        .map(|errors| errors.iter().filter_map(Value::as_str).collect::<Vec<_>>().join("\n"))
        .unwrap_or_default()
}

/// `TurnCompleted.limit` of a `result` frame (CONTRACTS-6.md 9.2): the
/// turn ended with an error at a usage limit of the account. `rejected`: a
/// `rate_limit_event` of the turn had the status `rejected`. The error
/// text is the text of `result` and the texts of `errors`. A full context
/// window is no usage limit, and a turn that ended well is never one.
///
/// A first guess (CONTRACTS-6.md decision 10): no recording holds a limit.
fn is_limit(obj: &Value, rejected: bool) -> bool {
    if obj.get("is_error").and_then(Value::as_bool) != Some(true) {
        return false;
    }
    let text = format!("{}\n{}", get_str(obj, "result"), errors_text(obj)).to_lowercase();
    !text.contains("context") && (rejected || text.contains("usage limit"))
}

fn turn_status(obj: &Value, interrupted: bool) -> (pb::TurnStatus, String, String) {
    match get_str(obj, "subtype") {
        "success" => (pb::TurnStatus::Completed, String::new(), String::new()),
        "error_max_turns" => (pb::TurnStatus::MaxTurns, String::new(), String::new()),
        "error_during_execution" => {
            if get_str(obj, "terminal_reason").starts_with("aborted") || interrupted {
                (pb::TurnStatus::Interrupted, String::new(), String::new())
            } else {
                (pb::TurnStatus::Failed, "agent".to_string(), errors_text(obj))
            }
        }
        _ => (pb::TurnStatus::Failed, "agent".to_string(), errors_text(obj)),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn notice(event: &pb::AgentEvent) -> &pb::Notice {
        match event.body.as_ref().expect("an event has a body") {
            Body::Notice(notice) => notice,
            other => panic!("expected a notice, and the event holds {other:?}"),
        }
    }

    fn completed(event: &pb::AgentEvent) -> &pb::Item {
        match event.body.as_ref().expect("an event has a body") {
            Body::ItemCompleted(inner) => inner.item.as_ref().expect("item_completed has an item"),
            other => panic!("expected item_completed, and the event holds {other:?}"),
        }
    }

    fn push_frame(state: &mut Decoder, frame: Value) -> Events {
        state.push(
            Source::Agent,
            1_000,
            frame.to_string().as_bytes(),
            Some(RecordRef { segment: 1, offset: 0 }),
        )
    }

    #[test]
    fn e34_a_control_response_error_is_a_notice_with_the_text_of_its_error() {
        let mut decoder = Decoder::new();
        let events = push_frame(
            &mut decoder,
            json!({
                "type": "control_response",
                "response": { "subtype": "error", "request_id": "r1", "error": "the agent said no" },
            }),
        );
        assert_eq!(events.len(), 1, "one notice");
        let notice = notice(&events[0]);
        assert_eq!(notice.level(), pb::NoticeLevel::Error);
        assert_eq!(notice.text, "the agent said no", "the key `response.error`");
    }

    #[test]
    fn e34_a_tool_result_for_an_unknown_call_gets_the_id_and_other() {
        let mut decoder = Decoder::new();
        let events = push_frame(
            &mut decoder,
            json!({
                "type": "user",
                "uuid": "u1",
                "message": {
                    "role": "user",
                    "content": [{ "type": "tool_result", "tool_use_id": "toolu_missing", "content": "ok" }],
                },
            }),
        );
        assert_eq!(events.len(), 1, "one item");
        let item = completed(&events[0]);
        assert_eq!(item.item_id, "toolu_missing");
        assert_eq!(item.kind(), pb::ItemKind::ToolCall);
        assert_eq!(item.name, "");
        assert_eq!(item.tool_kind(), pb::ToolKind::Other);
        assert_eq!(item.status(), pb::ToolStatus::Completed);
        assert_eq!(item.input_json, "");
    }

    #[test]
    fn e34_two_init_frames_with_the_same_model_give_two_session_started() {
        let mut decoder = Decoder::new();
        let init = |session: &str| {
            json!({
                "type": "system",
                "subtype": "init",
                "session_id": session,
                "claude_code_version": "2.1.322",
                "model": "claude-haiku-5-5",
                "permissionMode": "default",
                "tools": [],
                "slash_commands": [],
                "capabilities": [],
            })
        };
        let first = push_frame(&mut decoder, init("s1"));
        let second = push_frame(&mut decoder, init("s2"));
        assert_eq!(first.len(), 1);
        assert_eq!(second.len(), 1);
        let (Body::SessionStarted(a), Body::SessionStarted(b)) =
            (first[0].body.as_ref().expect("body"), second[0].body.as_ref().expect("body"))
        else {
            panic!("two session_started");
        };
        assert_eq!(a.model, b.model);
        assert_eq!(a.native_session_id, "s1");
        assert_eq!(b.native_session_id, "s2");
    }

    #[test]
    fn e34_a_turn_note_while_a_turn_is_open_replaces_it() {
        let mut decoder = Decoder::new();
        let blocks = [pb::PromptBlock {
            block: Some(pb::prompt_block::Block::Text("one".to_string())),
        }];
        decoder.push(
            Source::Engine,
            1_000,
            &notes::turn("turn-1", "p1", &blocks),
            Some(RecordRef { segment: 1, offset: 0 }),
        );
        let events = decoder.push(
            Source::Engine,
            1_100,
            &notes::turn("turn-2", "p2", &blocks),
            Some(RecordRef { segment: 1, offset: 100 }),
        );
        let kinds: Vec<&'static str> = events
            .iter()
            .map(|event| match event.body.as_ref().expect("body") {
                Body::TurnStarted(_) => "turn_started",
                Body::Prompt(_) => "prompt",
                Body::ItemCompleted(_) => "item_completed",
                Body::SessionState(_) => "session_state",
                Body::TurnCompleted(_) => "turn_completed",
                _ => "other",
            })
            .collect();
        assert_eq!(kinds, ["turn_started", "prompt", "item_completed", "session_state"]);
        assert!(events.iter().all(|event| event.turn_id == "turn-2"), "the new turn");
        assert_eq!(decoder.turn_id(), "turn-2");
    }

    #[test]
    fn e34_thinking_tokens_with_no_streaming_reasoning_gives_no_event() {
        let mut decoder = Decoder::new();
        let events = push_frame(
            &mut decoder,
            json!({ "type": "system", "subtype": "thinking_tokens", "estimated_tokens": 50 }),
        );
        assert!(events.is_empty());
    }
}
