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
//!   agent asked for something that Pitwall does not support yet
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

use pitwall_protocol::not_built;
use pitwall_protocol::pb;

use crate::decode::DecodeError;
use crate::journal::{RecordRef, Source};

/// Changes when the same records can give other stored events
/// (CONTRACTS-5.md 4.4).
pub const DECODER_VERSION: u32 = 1;

/// The decoder of one chat. It lives as long as the engine has the chat in
/// memory, across the processes of the agent.
#[derive(Debug)]
pub struct Decoder {
    _private: (),
}

impl Decoder {
    /// A decoder at the start of a chat: no session, no turn, no open
    /// request, a count of 0 `process` notes.
    pub fn new() -> Decoder {
        not_built("E52")
    }

    /// A decoder from the text that `state` gave. It then behaves as the
    /// decoder that gave the text, for every later record with a place:
    /// the same stored events, and `state` gives the same text again.
    ///
    /// `State` for a text that does not parse as a state. `Version` for a
    /// state whose `decoder_version` is not `DECODER_VERSION`.
    pub fn from_state(_state: &str) -> Result<Decoder, DecodeError> {
        not_built("E52")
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
        not_built("E52")
    }

    /// Takes one record and returns its events, in their order. `at` is
    /// its place in the journal, or `None` for a line that is not journaled
    /// (`crate::decode::journaled`). It never fails and never panics, for
    /// any bytes: a payload that is not one JSON object gives one `raw`
    /// with the native type `not_json` (4.4 rule 1).
    pub fn push(&mut self, _source: Source, _ts_ms: u64, _payload: &[u8], _at: Option<RecordRef>) -> Vec<pb::AgentEvent> {
        not_built("E52")
    }
}

impl Default for Decoder {
    fn default() -> Decoder {
        Decoder::new()
    }
}
