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
//!   turn when `willRetry` is false, for 12.4.
//! - `mcpServer/startupStatus/updated` with `params.name` `pitwall` and
//!   `params.status` `failed`: `notice` level `ERROR`, text "The tools of
//!   Pitwall did not start in this chat.", action `retry`. Every other
//!   start notification: none.
//! - The others of 5.8 (an agent request that is not an approval): `raw`
//!   with the method as `native_type`, then `notice` level `WARNING` with
//!   "The agent asked for something that Pitwall does not support yet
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

use pitwall_protocol::not_built;
use pitwall_protocol::pb;

use crate::claude::decode::LimitTurn;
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
        not_built("E51")
    }

    /// A decoder from the text that `state` gave. It then behaves as the
    /// decoder that gave the text, for every later record with a place:
    /// the same stored events, and `state` gives the same text again.
    ///
    /// `State` for a text that does not parse as a state. `Version` for a
    /// state whose `decoder_version` is not `DECODER_VERSION`.
    pub fn from_state(_state: &str) -> Result<Decoder, DecodeError> {
        not_built("E51")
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
        not_built("E51")
    }

    /// The newest turn when it ended at a usage limit (12.4: its
    /// `turn_completed` had `limit` true), until the next turn starts. The
    /// same live and after a reread of the journal: the session manager
    /// starts that turn again from it (CONTRACTS-6.md 9.2). `worked` is
    /// true when the turn made an item of the agent (`assistant_text`,
    /// `reasoning` or a tool call); `wait` is the `resets_at_ms` of a
    /// `limit_wait` note after it. As `claude::decode::Decoder::limit_turn`.
    pub fn limit_turn(&self) -> Option<LimitTurn> {
        not_built("E51")
    }

    /// Takes one record and returns its events, in their order. `at` is
    /// its place in the journal, or `None` for a line that is not journaled
    /// (`crate::decode::journaled`). It never fails and never panics, for
    /// any bytes: a payload that is not one JSON object gives one `raw`
    /// with the native type `not_json` (4.4 rule 1); the rows of `raw` are
    /// those of 4.4 rule 2 and 6.1.
    pub fn push(&mut self, _source: Source, _ts_ms: u64, _payload: &[u8], _at: Option<RecordRef>) -> Vec<pb::AgentEvent> {
        not_built("E51")
    }
}

impl Default for Decoder {
    fn default() -> Decoder {
        Decoder::new()
    }
}
