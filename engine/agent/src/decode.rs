//! The lead's. The seam between the session manager and the decoder of
//! each kind of agent (CONTRACTS-5.md 3.7, 4.2 and 4.4).
//!
//! The session manager holds one `AnyDecoder` for each chat, made from the
//! kind of the chat's agent. It parses each record once (`parse`), asks
//! `journaled_parsed` which records go to the journal, gives the same parse
//! to `push_parsed`, and asks `decoder_version` for
//! `chat_turn.decoder_version` and the epoch of the `session:` stream.
//! Nothing else in the engine looks at the kind of a decoder.
//!
//! What differs from one kind to another is one row of `AGENTS`: its name,
//! its decoder and that decoder's version, the rule of what is journaled,
//! the family of its built-in tools, whether its turns end at a usage
//! limit, and the host's own model list of the kind.

use bastion_protocol::pb;
use bastion_store::chats::CLAUDE_CAPABILITIES;
use serde::Deserialize;
use serde_json::Value;

pub use crate::decoder_core::LimitTurn;
use crate::journal::{RecordRef, Source};
use crate::tools::Family;
use crate::{acp, claude, codex};

/// The kind of an agent: it chooses the driver and the decoder.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum AgentKind {
    Claude,
    Codex,
    Acp,
}

impl AgentKind {
    /// Its row of `AGENTS`.
    pub fn spec(self) -> &'static AgentSpec {
        // The rows are in the order of the kinds (a test checks it).
        &AGENTS[self as usize]
    }

    /// The text form: `claude`, `codex` or `acp`. It is the column
    /// `limit_sample.agent` and `AgentAccount.agent` (CONTRACTS-5.md 12.1, 13.1).
    pub fn name(self) -> &'static str {
        self.spec().name
    }

    /// The kind of a text form. `None` for any other text.
    pub fn from_name(name: &str) -> Option<AgentKind> {
        AGENTS.iter().find(|spec| spec.name == name).map(|spec| spec.kind)
    }

    /// The kind of the protocol's kind. `None` for `UNSPECIFIED`.
    pub fn from_pb(kind: pb::AgentKind) -> Option<AgentKind> {
        AGENTS.iter().find(|spec| spec.pb_kind == kind).map(|spec| spec.kind)
    }

    /// The family of the built-in tools of an entry of this kind and
    /// `flavor` (CONTRACTS-4.md section 1). `None` for an ACP agent that is
    /// not OpenCode.
    pub fn family(self, flavor: &str) -> Option<Family> {
        let spec = self.spec();
        (spec.flavor.is_empty() || spec.flavor == flavor).then_some(spec.family)
    }
}

/// One kind of agent: what the engine knows of a kind by its kind.
#[derive(Debug)]
pub struct AgentSpec {
    pub kind: AgentKind,
    /// The kind in the protocol (`Agent.kind`).
    pub pb_kind: pb::AgentKind,
    /// The text form of the kind (`AgentKind::name`).
    pub name: &'static str,
    /// The `DECODER_VERSION` of its decoder (CONTRACTS-5.md 4.4).
    pub decoder_version: u32,
    /// Its turns can end at a usage limit (CONTRACTS-6.md 9.2,
    /// CONTRACTS-5.md 12.4): its decoder gives `limit_turn`.
    pub limits: bool,
    /// The family of its built-in tools, for an entry of the flavor
    /// `flavor`, or of every flavor when `flavor` is empty.
    pub family: Family,
    pub flavor: &'static str,
    /// The host's own model list of the kind (CONTRACTS-5.md 11), in its
    /// order. Empty: the agent gives its list.
    pub models: &'static [HostModel],
    /// The efforts of that list, for a chat with the capability `effort`.
    pub efforts: &'static [&'static str],
    /// The capabilities of a new chat, the column "from the start" of
    /// CONTRACTS-5.md 3.6 (`capability`). An entry with a model provider
    /// has no `account` and no `limits` (17.2).
    pub capabilities: &'static [&'static str],
    /// After each handshake a chat takes the capabilities that the agent
    /// gave (3.6); else it keeps those of its kind.
    pub handshake_capabilities: bool,
    /// A prompt can go into a turn that runs (CONTRACTS-3.md section 18):
    /// every chat of the kind has the capability `steer`, whatever its
    /// handshake gave.
    pub steer: bool,
    /// The config folder of the account `a` in the home folder; an account
    /// `<x>` has `<folder>-<x>` (CONTRACTS-5.md 13.1). Empty: one login only.
    pub config_folder: &'static str,
    /// It speaks JSON-RPC: the answer to a request of the agent needs the
    /// JSON `id` of that request (4.4 rule 4).
    pub json_rpc: bool,
    /// The decisions that answer an approval of this kind (9.1), and the
    /// refusal of another one.
    pub approval_options: &'static [pb::ApprovalOption],
    pub approval_rule: &'static str,
    /// An approval can also be answered with one of the agent's own
    /// choices (`choice_id`).
    pub approval_choices: bool,
    /// False for a line of the agent that the journal does not keep, from
    /// its parse, or from its bytes when `parse` gave `None`.
    journaled: fn(Option<&Value>, &[u8]) -> bool,
    new: fn() -> Box<dyn KindDecoder>,
    from_state: fn(&str) -> Result<Box<dyn KindDecoder>, DecodeError>,
}

/// One model of a host's own list (`pb::ModelChoice`).
#[derive(Debug)]
pub struct HostModel {
    pub id: &'static str,
    pub name: &'static str,
    /// One short line under the name in the picker.
    pub note: &'static str,
    pub is_default: bool,
}

impl AgentSpec {
    /// `list_models` of a chat or an entry of this kind when the host holds
    /// the list; `effort`: the chat has the capability `effort`. `None`
    /// when the agent gives its own list.
    pub fn host_models(&self, effort: bool) -> Option<pb::ModelList> {
        let models = self
            .models
            .iter()
            .map(|model| pb::ModelChoice {
                id: model.id.to_string(),
                name: model.name.to_string(),
                is_default: model.is_default,
                note: model.note.to_string(),
            })
            .collect::<Vec<_>>();
        let efforts = self.efforts.iter().filter(|_| effort).map(|effort| effort.to_string()).collect();
        (!models.is_empty()).then_some(pb::ModelList {
            models,
            efforts,
            cut: false,
        })
    }
}

/// The kinds of agent, one row each, in the order of `AgentKind`.
pub static AGENTS: [AgentSpec; 3] = [
    AgentSpec {
        kind: AgentKind::Claude,
        pb_kind: pb::AgentKind::Claude,
        name: "claude",
        decoder_version: claude::decode::DECODER_VERSION,
        limits: true,
        family: Family::Claude,
        flavor: "",
        // An alias lets Claude Code pick its newest model of that family.
        models: &[
            HostModel {
                id: "",
                name: "Default",
                note: "The model of your Claude settings",
                is_default: true,
            },
            HostModel {
                id: "fable",
                name: "Fable 5.2",
                note: "For the hardest work",
                is_default: false,
            },
            HostModel {
                id: "opus",
                name: "Opus 5.5",
                note: "Deep work",
                is_default: false,
            },
            HostModel {
                id: "sonnet",
                name: "Sonnet 5.5",
                note: "Everyday work",
                is_default: false,
            },
            HostModel {
                id: "haiku",
                name: "Haiku 5.5",
                note: "Fast and light",
                is_default: false,
            },
        ],
        // The values of `claude --effort`.
        efforts: &["low", "medium", "high", "xhigh", "max"],
        capabilities: &CLAUDE_CAPABILITIES,
        // Claude keeps its list of part 3.
        handshake_capabilities: false,
        steer: true,
        config_folder: ".claude",
        json_rpc: false,
        approval_options: &[pb::ApprovalOption::AllowOnce, pb::ApprovalOption::Deny],
        approval_rule: "an approval is answered with ALLOW_ONCE or DENY",
        approval_choices: false,
        journaled: claude_journaled,
        new: || Box::new(claude::decode::Decoder::new()),
        from_state: |state| Ok(Box::new(claude::decode::Decoder::from_state(state)?)),
    },
    AgentSpec {
        kind: AgentKind::Codex,
        pb_kind: pb::AgentKind::Codex,
        name: "codex",
        decoder_version: codex::decode::DECODER_VERSION,
        limits: true,
        family: Family::Codex,
        flavor: "",
        models: &[],
        efforts: &[],
        capabilities: &[
            capability::IMAGES,
            capability::MODEL_LIST,
            capability::EFFORT,
            capability::ACCOUNT,
            capability::LIMITS,
        ],
        handshake_capabilities: true,
        steer: true,
        config_folder: ".codex",
        json_rpc: true,
        approval_options: &[
            pb::ApprovalOption::AllowOnce,
            pb::ApprovalOption::Deny,
            pb::ApprovalOption::DenyAndStop,
        ],
        approval_rule: "an approval of Codex is answered with ALLOW_ONCE, DENY or DENY_AND_STOP",
        approval_choices: false,
        journaled: codex_journaled,
        new: || Box::new(codex::decode::Decoder::new()),
        from_state: |state| Ok(Box::new(codex::decode::Decoder::from_state(state)?)),
    },
    AgentSpec {
        kind: AgentKind::Acp,
        pb_kind: pb::AgentKind::Acp,
        name: "acp",
        decoder_version: acp::decode::DECODER_VERSION,
        limits: false,
        family: Family::OpenCode,
        flavor: "opencode",
        models: &[],
        efforts: &[],
        capabilities: &[capability::MODEL_LIST],
        handshake_capabilities: true,
        // ACP has no message into a prompt that runs.
        steer: false,
        config_folder: "",
        json_rpc: true,
        approval_options: &[
            pb::ApprovalOption::AllowOnce,
            pb::ApprovalOption::AllowSession,
            pb::ApprovalOption::Deny,
        ],
        approval_rule: "an approval of an ACP agent is answered with a choice, or ALLOW_ONCE, ALLOW_SESSION or DENY",
        approval_choices: true,
        // Every line of an ACP agent is journaled.
        journaled: |_, _| true,
        new: || Box::new(acp::decode::Decoder::new()),
        from_state: |state| Ok(Box::new(acp::decode::Decoder::from_state(state)?)),
    },
];

/// The names of the capabilities of a session (CONTRACTS-5.md 3.6).
pub mod capability {
    pub const IMAGES: &str = "images";
    pub const MODEL_LIST: &str = "model_list";
    pub const EFFORT: &str = "effort";
    pub const DENY_MESSAGE: &str = "deny_message";
    pub const ACCOUNT: &str = "account";
    pub const LIMITS: &str = "limits";
    /// CONTRACTS-3.md section 18: of the kind (`AgentSpec::steer`).
    pub const STEER: &str = "steer";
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
    kind.spec().decoder_version
}

/// A record parsed once, for the journal rule, the decoder and the session
/// manager. `None`: not JSON (not UTF-8, nested too deep, more than one
/// value).
pub fn parse(payload: &[u8]) -> Option<Value> {
    serde_json::from_slice(payload).ok()
}

/// False for a line of the agent that the journal does not keep, true for
/// every other record (CONTRACTS-5.md 4.2, CONTRACTS-3.md 2.2 rule 7).
///
/// - `claude`: a `stream_event` frame, read exactly as part 3 read it (see
///   `ClaudeHead`).
/// - `codex`: a notification (a text `method`, no `id`) with a method of
///   the table of 4.2, or one that starts with `thread/realtime/`.
/// - `acp`: none.
pub fn journaled(kind: AgentKind, source: Source, payload: &[u8]) -> bool {
    journaled_parsed(kind, source, parse(payload).as_ref(), payload)
}

/// `journaled` of `payload` with what `parse` gave for it.
pub fn journaled_parsed(kind: AgentKind, source: Source, parsed: Option<&Value>, payload: &[u8]) -> bool {
    source != Source::Agent || (kind.spec().journaled)(parsed, payload)
}

fn claude_journaled(parsed: Option<&Value>, payload: &[u8]) -> bool {
    let head = match parsed {
        Some(value) => ClaudeHead::deserialize(value),
        // JSON that a `Value` does not take but this head does (a lone
        // surrogate escape, a number past `f64`, deep nesting in a field
        // it skips): read from the bytes, as part 3 read it.
        None => serde_json::from_slice::<ClaudeHead>(payload),
    };
    head.map_or(true, |head| head.kind != "stream_event")
}

fn codex_journaled(parsed: Option<&Value>, _: &[u8]) -> bool {
    let Some(Value::Object(message)) = parsed else {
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

/// The frame of Claude as the session manager of part 3 parsed it to decide
/// what is journaled: a frame that does not parse into this form (a wrong
/// type of `request`, `response` or `is_error`) was journaled, whatever its
/// `type`. Kept as it was, so the same frames are journaled. It is read from
/// the parse of the record: a key twice now counts once, its last value,
/// as the decoder reads it.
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

/// The decoder of one kind, as `AnyDecoder` holds it. Each kind's
/// `Decoder` implements it with its own methods of the same names.
pub(crate) trait KindDecoder: std::fmt::Debug + Send + Sync {
    fn push(&mut self, source: Source, ts_ms: u64, parsed: Option<&Value>, at: Option<RecordRef>) -> Vec<pb::AgentEvent>;
    fn state(&self) -> String;
    /// `None` for a kind whose turns never end at a usage limit.
    fn limit_turn(&self) -> Option<LimitTurn> {
        None
    }
}

impl KindDecoder for claude::decode::Decoder {
    fn push(&mut self, source: Source, ts_ms: u64, parsed: Option<&Value>, at: Option<RecordRef>) -> Vec<pb::AgentEvent> {
        self.push_parsed(source, ts_ms, parsed, at)
    }

    fn state(&self) -> String {
        claude::decode::Decoder::state(self)
    }

    fn limit_turn(&self) -> Option<LimitTurn> {
        claude::decode::Decoder::limit_turn(self)
    }
}

impl KindDecoder for codex::decode::Decoder {
    fn push(&mut self, source: Source, ts_ms: u64, parsed: Option<&Value>, at: Option<RecordRef>) -> Vec<pb::AgentEvent> {
        self.push_parsed(source, ts_ms, parsed, at)
    }

    fn state(&self) -> String {
        codex::decode::Decoder::state(self)
    }

    fn limit_turn(&self) -> Option<LimitTurn> {
        codex::decode::Decoder::limit_turn(self)
    }
}

impl KindDecoder for acp::decode::Decoder {
    fn push(&mut self, source: Source, ts_ms: u64, parsed: Option<&Value>, at: Option<RecordRef>) -> Vec<pb::AgentEvent> {
        self.push_parsed(source, ts_ms, parsed, at)
    }

    fn state(&self) -> String {
        acp::decode::Decoder::state(self)
    }
}

/// The decoder of one chat, of the kind of its agent.
#[derive(Debug)]
pub struct AnyDecoder {
    kind: AgentKind,
    decoder: Box<dyn KindDecoder>,
}

impl AnyDecoder {
    /// A decoder at the start of a chat.
    pub fn new(kind: AgentKind) -> AnyDecoder {
        AnyDecoder {
            kind,
            decoder: (kind.spec().new)(),
        }
    }

    /// A decoder of this kind from the text that `state` gave.
    pub fn from_state(kind: AgentKind, state: &str) -> Result<AnyDecoder, DecodeError> {
        Ok(AnyDecoder {
            kind,
            decoder: (kind.spec().from_state)(state)?,
        })
    }

    pub fn kind(&self) -> AgentKind {
        self.kind
    }

    /// The state as one JSON text (CONTRACTS-3.md 5.1 rule 6).
    pub fn state(&self) -> String {
        self.decoder.state()
    }

    /// Takes one record and returns its events (CONTRACTS-3.md 5.1).
    pub fn push(&mut self, source: Source, ts_ms: u64, payload: &[u8], at: Option<RecordRef>) -> Vec<pb::AgentEvent> {
        self.push_parsed(source, ts_ms, parse(payload).as_ref(), at)
    }

    /// `push` of a record that `parse` read: the same events.
    pub fn push_parsed(&mut self, source: Source, ts_ms: u64, parsed: Option<&Value>, at: Option<RecordRef>) -> Vec<pb::AgentEvent> {
        self.decoder.push(source, ts_ms, parsed, at)
    }

    /// The newest turn when it ended at a usage limit (CONTRACTS-6.md 9.2).
    /// Claude and Codex have the limit rule (12.4); an ACP agent never
    /// ends a turn at a limit and gives `None`.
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

#[cfg(test)]
mod table_tests {
    use super::*;
    use crate::notes;

    #[test]
    fn agent_the_table_is_in_the_order_of_the_kinds() {
        for (place, spec) in AGENTS.iter().enumerate() {
            assert_eq!(spec.kind as usize, place);
            assert_eq!(spec.kind.spec().name, spec.name);
        }
    }

    #[test]
    fn fix_agents_engine_each_kind_of_the_protocol_has_its_row() {
        for spec in &AGENTS {
            assert_eq!(AgentKind::from_pb(spec.pb_kind), Some(spec.kind));
            // A kind with accounts has their folders, and the capability.
            assert_eq!(
                !spec.config_folder.is_empty(),
                spec.capabilities.contains(&capability::ACCOUNT),
                "{}",
                spec.name
            );
        }
        assert_eq!(AgentKind::from_pb(pb::AgentKind::Unspecified), None);
    }

    #[test]
    fn agent_the_family_of_a_kind_and_its_flavor() {
        assert_eq!(AgentKind::Claude.family(""), Some(Family::Claude));
        assert_eq!(AgentKind::Codex.family("any"), Some(Family::Codex));
        assert_eq!(AgentKind::Acp.family("opencode"), Some(Family::OpenCode));
        assert_eq!(AgentKind::Acp.family(""), None);
        assert_eq!(AgentKind::Acp.family("gemini"), None);
        // `Family::of` reads the same table.
        for kind in [AgentKind::Claude, AgentKind::Codex, AgentKind::Acp] {
            for flavor in ["", "opencode", "gemini"] {
                assert_eq!(Family::of(kind.name(), flavor), kind.family(flavor));
            }
        }
        assert_eq!(Family::of("opencode", "opencode"), None);
    }

    #[test]
    fn agent_limits_says_which_kinds_give_a_limit_turn() {
        for spec in &AGENTS {
            let mut decoder = AnyDecoder::new(spec.kind);
            let at = Some(RecordRef { segment: 1, offset: 0 });
            decoder.push(Source::Engine, 1, &notes::process(1, "v", false, "a"), at);
            decoder.push(Source::Engine, 2, &notes::limit_wait(99), at);
            assert_eq!(decoder.limit_turn().is_some(), spec.limits, "{}", spec.name);
            assert_eq!(decoder.kind(), spec.kind);
        }
    }

    /// A journal written before the rename to Bastion names the kind of its
    /// notes with the old key: each kind decodes it as today's note, so the
    /// owner's prompts of an old chat still show (1 Dec 2026).
    #[test]
    fn notes_of_the_old_name_decode_as_today() {
        let old = |note: Vec<u8>| -> Vec<u8> {
            let mut note: Value = serde_json::from_slice(&note).expect("a note is JSON");
            let kind = note.as_object_mut().and_then(|note| note.remove("bastion")).expect("a kind");
            note[concat!("pit", "wall")] = kind;
            note.to_string().into_bytes()
        };
        let blocks = [pb::PromptBlock {
            block: Some(pb::prompt_block::Block::Text("Redesign the phone app".into())),
        }];
        let notes = [
            notes::process(1, "2.1.330", false, "a"),
            notes::prompt("p1", &blocks),
            notes::turn("t1", "p1", &blocks),
            notes::exit(Some(0), None, "stopped"),
        ];
        for spec in &AGENTS {
            let (mut today, mut before) = (AnyDecoder::new(spec.kind), AnyDecoder::new(spec.kind));
            for (n, note) in notes.iter().enumerate() {
                let at = Some(RecordRef {
                    segment: 1,
                    offset: n as u64,
                });
                let want = today.push(Source::Engine, 7, note, at);
                assert!(
                    want.iter().all(|event| !matches!(event.body, Some(pb::agent_event::Body::Raw(_)))),
                    "{}",
                    spec.name
                );
                assert_eq!(before.push(Source::Engine, 7, &old(note.clone()), at), want, "{}", spec.name);
            }
        }
    }

    /// Item 4 of brief "agents-engine": one parse per record gives what the
    /// parses of the bytes gave. For every frame of the recorded fixtures of
    /// each kind (and of the other kinds, and cut copies): the journal rule
    /// of the old head parse of the bytes, and the same events from
    /// `push_parsed` as from `push`.
    #[test]
    fn fix_agents_engine_one_parse_journals_and_decodes_as_the_bytes_did() {
        let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../tests/fixtures");
        let mut lines: Vec<Vec<u8>> = Vec::new();
        for folder in ["claude-stream", "codex-stream", "opencode-acp"] {
            let mut files: Vec<_> = std::fs::read_dir(root.join(folder))
                .expect("the fixtures")
                .map(|entry| entry.expect("an entry").path())
                .filter(|path| path.to_string_lossy().ends_with(".jsonl"))
                .collect();
            files.sort();
            for file in files {
                for line in std::fs::read(&file).expect("a fixture").split(|byte| *byte == b'\n') {
                    lines.push(line.to_vec());
                    lines.push(line[..line.len() / 2].to_vec());
                }
            }
        }
        assert!(lines.len() > 1000, "{} lines", lines.len());
        // JSON that a `Value` refuses and the old head parse took.
        let deep = format!("{{\"type\":\"stream_event\",\"x\":{}1{}}}", "[".repeat(200), "]".repeat(200));
        for odd in [
            r#"{"type":"stream_event","x":"\ud83d"}"#,
            r#"{"type":"stream_event","n":1e400}"#,
            deep.as_str(),
        ] {
            assert!(parse(odd.as_bytes()).is_none(), "{odd}");
            lines.push(odd.as_bytes().to_vec());
        }
        let old_claude = |line: &[u8]| serde_json::from_slice::<ClaudeHead>(line).map_or(true, |head| head.kind != "stream_event");
        for spec in &AGENTS {
            let (mut by_bytes, mut by_parse) = (AnyDecoder::new(spec.kind), AnyDecoder::new(spec.kind));
            for (n, line) in lines.iter().enumerate() {
                let parsed = parse(line);
                if spec.kind == AgentKind::Claude {
                    assert_eq!(
                        journaled_parsed(spec.kind, Source::Agent, parsed.as_ref(), line),
                        old_claude(line),
                        "{}",
                        String::from_utf8_lossy(line)
                    );
                }
                assert_eq!(
                    journaled_parsed(spec.kind, Source::Agent, parsed.as_ref(), line),
                    journaled(spec.kind, Source::Agent, line)
                );
                let at = Some(RecordRef {
                    segment: 1,
                    offset: n as u64,
                });
                assert_eq!(
                    by_parse.push_parsed(Source::Agent, n as u64, parsed.as_ref(), at),
                    by_bytes.push(Source::Agent, n as u64, line, at),
                    "{}",
                    String::from_utf8_lossy(line)
                );
            }
            assert_eq!(by_parse.state(), by_bytes.state());
        }
    }

    #[test]
    fn fix_agents_engine_only_claude_has_the_host_s_model_list() {
        let list = AgentKind::Claude.spec().host_models(true).expect("the list of Claude");
        let rows: Vec<(&str, &str, &str, bool)> = list
            .models
            .iter()
            .map(|model| (model.id.as_str(), model.name.as_str(), model.note.as_str(), model.is_default))
            .collect();
        assert_eq!(
            rows,
            [
                ("", "Default", "The model of your Claude settings", true),
                ("fable", "Fable 5.2", "For the hardest work", false),
                ("opus", "Opus 5.5", "Deep work", false),
                ("sonnet", "Sonnet 5.5", "Everyday work", false),
                ("haiku", "Haiku 5.5", "Fast and light", false),
            ]
        );
        assert_eq!(list.efforts, ["low", "medium", "high", "xhigh", "max"]);
        assert!(!list.cut);
        let no_effort = AgentKind::Claude.spec().host_models(false).expect("the list");
        assert!(no_effort.efforts.is_empty());
        assert_eq!(no_effort.models, list.models);
        assert!(AgentKind::Codex.spec().host_models(true).is_none());
        assert!(AgentKind::Acp.spec().host_models(true).is_none());
    }

    #[test]
    fn agent_each_kind_has_its_decoder_and_version() {
        for spec in &AGENTS {
            let state = AnyDecoder::new(spec.kind).state();
            assert!(
                state.starts_with(&format!("{{\"decoder_version\":{},", spec.decoder_version)),
                "{state}"
            );
            assert_eq!(decoder_version(spec.kind), spec.decoder_version);
            let again = AnyDecoder::from_state(spec.kind, &state).expect("the state loads");
            assert_eq!(again.state(), state);
        }
    }
}
