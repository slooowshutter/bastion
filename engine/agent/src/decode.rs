//! The lead's. The seam between the session manager and the decoder of
//! each kind of agent (CONTRACTS-5.md 3.7, 4.2 and 4.4).
//!
//! The session manager holds one `AnyDecoder` for each chat, made from the
//! kind of the chat's agent. It asks `journaled` which records go to the
//! journal, and `decoder_version` for `chat_turn.decoder_version` and the
//! epoch of the `session:` stream. Nothing else in the engine looks at the
//! kind of a decoder.

use pitwall_protocol::pb;
use serde_json::Value;

use crate::claude::decode::LimitTurn;
use crate::journal::{RecordRef, Source};
use crate::{acp, claude, codex, notes};

/// The kind of an agent: it chooses the driver and the decoder.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum AgentKind {
    Claude,
    Codex,
    Acp,
}

impl AgentKind {
    /// The text form: `claude`, `codex` or `acp`. It is the column
    /// `limit_sample.agent` and `AgentAccount.agent` (CONTRACTS-5.md 12.1, 13.1).
    pub fn name(self) -> &'static str {
        match self {
            AgentKind::Claude => "claude",
            AgentKind::Codex => "codex",
            AgentKind::Acp => "acp",
        }
    }

    /// The kind of a text form. `None` for any other text.
    pub fn from_name(name: &str) -> Option<AgentKind> {
        match name {
            "claude" => Some(AgentKind::Claude),
            "codex" => Some(AgentKind::Codex),
            "acp" => Some(AgentKind::Acp),
            _ => None,
        }
    }
}

#[derive(Debug, thiserror::Error)]
pub enum DecodeError {
    /// The text is not a state that `state` of that decoder gave.
    #[error("the state of the decoder does not parse: {0}")]
    State(#[from] serde_json::Error),
    /// The state is of a decoder with another version.
    #[error("the state is of decoder version {found}, and this build has version {known}")]
    Version { found: u32, known: u32 },
}

/// The `DECODER_VERSION` of the decoder of a kind (CONTRACTS-5.md 4.4).
pub fn decoder_version(kind: AgentKind) -> u32 {
    match kind {
        AgentKind::Claude => claude::decode::DECODER_VERSION,
        AgentKind::Codex => codex::decode::DECODER_VERSION,
        AgentKind::Acp => acp::decode::DECODER_VERSION,
    }
}

/// The methods of the Codex notifications that are not journaled: the
/// partial parts of an item, whose end frame holds all of it (4.2).
const CODEX_PARTIAL: [&str; 13] = [
    "item/agentMessage/delta",
    "item/commandExecution/outputDelta",
    "turn/diff/updated",
    "item/reasoning/summaryTextDelta",
    "item/reasoning/summaryPartAdded",
    "item/reasoning/textDelta",
    "item/plan/delta",
    "item/fileChange/outputDelta",
    "item/fileChange/patchUpdated",
    "item/mcpToolCall/progress",
    "command/exec/outputDelta",
    "process/outputDelta",
    "thread/realtime/",
];

/// False for a line of the agent that the journal does not keep, true for
/// every other record (CONTRACTS-5.md 4.2, CONTRACTS-3.md 2.2 rule 7).
///
/// - `claude`: a `stream_event` frame, read exactly as part 3 read it (see
///   `ClaudeHead`).
/// - `codex`: a notification (a text `method`, no `id`) with a method of
///   the table of 4.2, or one that starts with `thread/realtime/`.
/// - `acp`: none.
pub fn journaled(kind: AgentKind, source: Source, payload: &[u8]) -> bool {
    if source != Source::Agent {
        return true;
    }
    match kind {
        AgentKind::Claude => serde_json::from_slice::<ClaudeHead>(payload).map_or(true, |head| head.kind != "stream_event"),
        AgentKind::Codex => {
            let Ok(Value::Object(message)) = serde_json::from_slice::<Value>(payload) else {
                return true;
            };
            let method = match message.get("method") {
                Some(Value::String(method)) if !message.contains_key("id") => method.as_str(),
                _ => return true,
            };
            !CODEX_PARTIAL.iter().any(|partial| match partial.strip_suffix('/') {
                Some(_) => method.starts_with(partial),
                None => method == *partial,
            })
        }
        AgentKind::Acp => true,
    }
}

/// The frame of Claude as the session manager of part 3 parsed it to decide
/// what is journaled: a frame that does not parse into this form (a wrong
/// type of `request`, `response` or `is_error`, a key twice) was journaled,
/// whatever its `type`. Kept as it was, so the same frames are journaled.
#[derive(serde::Deserialize)]
struct ClaudeHead {
    #[serde(default, rename = "type")]
    kind: String,
    // Read only for their form.
    #[serde(default, rename = "request")]
    _request: Option<ClaudeHeadRequest>,
    #[serde(default, rename = "response")]
    _response: Option<ClaudeHeadResponse>,
    #[serde(default, rename = "is_error")]
    _is_error: Option<bool>,
}

#[derive(serde::Deserialize)]
struct ClaudeHeadRequest {
    #[serde(default, rename = "input")]
    _input: Option<Value>,
}

#[derive(serde::Deserialize)]
struct ClaudeHeadResponse {
    #[serde(default, rename = "request_id")]
    _request_id: String,
    #[serde(default, rename = "subtype")]
    _subtype: String,
}

/// The decoder of one chat, of the kind of its agent.
// One for each chat, never in a long list; and the decoders of Codex and
// ACP are as large as the one of Claude once cards E51 and E52 build them.
#[allow(clippy::large_enum_variant)]
#[derive(Debug)]
pub enum AnyDecoder {
    Claude(claude::decode::Decoder),
    Codex(codex::decode::Decoder),
    Acp(acp::decode::Decoder),
}

impl AnyDecoder {
    /// A decoder at the start of a chat.
    pub fn new(kind: AgentKind) -> AnyDecoder {
        match kind {
            AgentKind::Claude => AnyDecoder::Claude(claude::decode::Decoder::new()),
            AgentKind::Codex => AnyDecoder::Codex(codex::decode::Decoder::new()),
            AgentKind::Acp => AnyDecoder::Acp(acp::decode::Decoder::new()),
        }
    }

    /// A decoder of this kind from the text that `state` gave.
    pub fn from_state(kind: AgentKind, state: &str) -> Result<AnyDecoder, DecodeError> {
        Ok(match kind {
            AgentKind::Claude => AnyDecoder::Claude(claude::decode::Decoder::from_state(state)?),
            AgentKind::Codex => AnyDecoder::Codex(codex::decode::Decoder::from_state(state)?),
            AgentKind::Acp => AnyDecoder::Acp(acp::decode::Decoder::from_state(state)?),
        })
    }

    pub fn kind(&self) -> AgentKind {
        match self {
            AnyDecoder::Claude(_) => AgentKind::Claude,
            AnyDecoder::Codex(_) => AgentKind::Codex,
            AnyDecoder::Acp(_) => AgentKind::Acp,
        }
    }

    /// The state as one JSON text (CONTRACTS-3.md 5.1 rule 6).
    pub fn state(&self) -> String {
        match self {
            AnyDecoder::Claude(decoder) => decoder.state(),
            AnyDecoder::Codex(decoder) => decoder.state(),
            AnyDecoder::Acp(decoder) => decoder.state(),
        }
    }

    /// Takes one record and returns its events (CONTRACTS-3.md 5.1).
    pub fn push(&mut self, source: Source, ts_ms: u64, payload: &[u8], at: Option<RecordRef>) -> Vec<pb::AgentEvent> {
        match self {
            AnyDecoder::Claude(decoder) => decoder.push(source, ts_ms, payload, at),
            AnyDecoder::Codex(decoder) => decoder.push(source, ts_ms, payload, at),
            AnyDecoder::Acp(decoder) => decoder.push(source, ts_ms, payload, at),
        }
    }

    /// The newest turn when it ended at a usage limit (CONTRACTS-6.md 9.2).
    /// Claude and Codex have the limit rule (12.4); an ACP agent never
    /// ends a turn at a limit and gives `None`.
    pub fn limit_turn(&self) -> Option<LimitTurn> {
        match self {
            AnyDecoder::Claude(decoder) => decoder.limit_turn(),
            AnyDecoder::Codex(decoder) => decoder.limit_turn(),
            AnyDecoder::Acp(_) => None,
        }
    }
}

/// Part 14 (CONTRACTS-14.md 3.2): the decoder of a chat whose agent can
/// change. It holds the decoder of the stretch of now and the ID of its
/// agent; at a note `agent` it becomes a decoder of the new kind.
#[derive(Debug)]
pub struct ChatDecoder {
    agent: String,
    decoder: AnyDecoder,
}

impl ChatDecoder {
    /// A decoder at the start of a chat whose first agent is `agent`.
    pub fn new(agent: &str, kind: AgentKind) -> ChatDecoder {
        ChatDecoder {
            agent: agent.to_string(),
            decoder: AnyDecoder::new(kind),
        }
    }

    /// A decoder of a stretch of `agent` from the text that `state` gave.
    pub fn from_state(agent: &str, kind: AgentKind, state: &str) -> Result<ChatDecoder, DecodeError> {
        Ok(ChatDecoder {
            agent: agent.to_string(),
            decoder: AnyDecoder::from_state(kind, state)?,
        })
    }

    /// The agent whose records the decoder reads now.
    pub fn agent(&self) -> &str {
        &self.agent
    }

    pub fn kind(&self) -> AgentKind {
        self.decoder.kind()
    }

    /// The count of `process` notes of the chat so far (3.2 rule 2).
    pub fn processes(&self) -> u32 {
        match &self.decoder {
            AnyDecoder::Claude(decoder) => decoder.processes(),
            AnyDecoder::Codex(decoder) => decoder.processes(),
            AnyDecoder::Acp(decoder) => decoder.processes(),
        }
    }

    /// The state of the decoder of now. The agent is not in it: the row of
    /// `chat_turn` holds it (3.2 rule 3).
    pub fn state(&self) -> String {
        self.decoder.state()
    }

    /// Takes one record and returns its events. A note `agent` whose `kind`
    /// is one of the three gives its events from the decoder of now, then
    /// makes the decoder a new one of that kind, whose count of `process`
    /// notes starts at the note's `processes`, and `agent` its `to` (3.2
    /// rule 1). Nothing else of the state passes: the note comes after the
    /// end of a process, so nothing is open.
    pub fn push(&mut self, source: Source, ts_ms: u64, payload: &[u8], at: Option<RecordRef>) -> Vec<pb::AgentEvent> {
        let events = self.decoder.push(source, ts_ms, payload, at);
        // The first event of a note `agent` is its notice: no other note is
        // read a second time.
        let changed = matches!(
            events.first().and_then(|event| event.body.as_ref()),
            Some(pb::agent_event::Body::Notice(notice)) if notice.action == "agent_changed"
        );
        if source == Source::Engine
            && changed
            && let Ok(note) = serde_json::from_slice::<Value>(payload)
            && let Some(note) = notes::agent_of(&note)
            && let Some(kind) = AgentKind::from_name(&note.kind)
        {
            self.decoder = match kind {
                AgentKind::Claude => AnyDecoder::Claude(claude::decode::Decoder::after(note.processes)),
                AgentKind::Codex => AnyDecoder::Codex(codex::decode::Decoder::after(note.processes)),
                AgentKind::Acp => AnyDecoder::Acp(acp::decode::Decoder::after(note.processes)),
            };
            self.agent = note.to;
        }
        events
    }

    /// As `AnyDecoder::limit_turn`, for the stretch of now.
    pub fn limit_turn(&self) -> Option<LimitTurn> {
        self.decoder.limit_turn()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn s5e_the_text_form_of_a_kind_round_trips() {
        for kind in [AgentKind::Claude, AgentKind::Codex, AgentKind::Acp] {
            assert_eq!(AgentKind::from_name(kind.name()), Some(kind));
        }
        assert_eq!(AgentKind::from_name("Claude"), None);
        assert_eq!(AgentKind::from_name("opencode"), None);
    }

    #[test]
    fn s5e_codex_keeps_out_only_the_partial_notifications() {
        let codex = |line: &str| journaled(AgentKind::Codex, Source::Agent, line.as_bytes());
        assert!(!codex(r#"{"method":"item/agentMessage/delta","params":{}}"#));
        assert!(!codex(r#"{"jsonrpc":"2.0","method":"turn/diff/updated"}"#));
        assert!(!codex(r#"{"method":"thread/realtime/started"}"#));
        assert!(!codex(r#"{"method":"process/outputDelta"}"#));
        // A request with the same method, an answer, another method, other bytes.
        assert!(codex(r#"{"id":3,"method":"item/agentMessage/delta"}"#));
        assert!(codex(r#"{"id":3,"result":{}}"#));
        assert!(codex(r#"{"method":"item/completed"}"#));
        assert!(codex(r#"{"method":"thread/realtimeX"}"#));
        assert!(codex("not json"));
        // What the engine writes and its notes are always journaled.
        assert!(journaled(
            AgentKind::Codex,
            Source::Sent,
            br#"{"method":"item/agentMessage/delta"}"#
        ));
        assert!(journaled(
            AgentKind::Codex,
            Source::Engine,
            br#"{"method":"item/agentMessage/delta"}"#
        ));
    }

    #[test]
    fn s5e_claude_keeps_out_a_stream_event_frame_of_the_agent_only() {
        let frame = br#"{"type":"stream_event","event":{}}"#;
        assert!(!journaled(AgentKind::Claude, Source::Agent, frame));
        assert!(journaled(AgentKind::Claude, Source::Sent, frame));
        assert!(journaled(AgentKind::Claude, Source::Agent, br#"{"type":"assistant"}"#));
        // As in part 3: a frame that did not parse as the head is journaled.
        assert!(journaled(
            AgentKind::Claude,
            Source::Agent,
            br#"{"type":"stream_event","is_error":"x"}"#
        ));
        assert!(journaled(AgentKind::Claude, Source::Agent, b"not json"));
        assert!(journaled(AgentKind::Acp, Source::Agent, frame));
    }
}
