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

// The stubs do not use their arguments. Card E34 removes this line.
#![allow(unused_variables)]

use pitwall_core::not_built;
use pitwall_protocol::pb;

use crate::journal::{RecordRef, Source};

/// Changes when the same records can give other stored events. It is the
/// epoch of every `session:` stream (CONTRACTS-3.md section 11.2), and the
/// column `chat_turn.decoder_version`.
pub const DECODER_VERSION: u32 = 1;

#[derive(Debug, thiserror::Error)]
pub enum DecodeError {
    /// The text is not a state that `Decoder::state` gave.
    #[error("the state of the decoder does not parse: {0}")]
    State(#[from] serde_json::Error),
    /// The state is of a decoder with another `DECODER_VERSION`.
    #[error("the state is of decoder version {found}, and this build has version {known}")]
    Version { found: u32, known: u32 },
}

/// The decoder of one chat. It lives as long as the engine has the chat in
/// memory, across the processes of the agent.
#[derive(Debug)]
pub struct Decoder {
    _private: (),
}

impl Decoder {
    /// A decoder at the start of a chat: no session, no turn, totals of zero.
    pub fn new() -> Decoder {
        not_built("E34")
    }

    /// A decoder from the text that `state` gave. It then behaves as the
    /// decoder that gave the text, for every later record with a place:
    /// the same stored events, and `state` gives the same text again.
    ///
    /// `State` for a text that does not parse as a state. `Version` for a
    /// state whose `decoder_version` is not `DECODER_VERSION`.
    pub fn from_state(state: &str) -> Result<Decoder, DecodeError> {
        not_built("E34")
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
    /// denied) and the pending approvals (request ID and item ID). No
    /// prompt text, no answer text, no tool input and no tool output.
    /// Nothing that only a record with no place gave. What belongs to a
    /// turn is dropped when the turn closes, so the text stays small.
    pub fn state(&self) -> String {
        not_built("E34")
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
        not_built("E34")
    }
}

impl Default for Decoder {
    fn default() -> Decoder {
        Decoder::new()
    }
}
