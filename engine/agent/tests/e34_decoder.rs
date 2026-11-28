//! Acceptance tests of card E34: the decoder of Claude Code. CONTRACTS-3.md
//! sections 4, 5 and 8, against the frames that `claude` 2.1.322 printed
//! (`tests/fixtures/claude-stream/`).
//!
//! A test plays a scenario as the session manager will: the note `process`,
//! then the lines of stdin and of stdout in the order of their time, with
//! the notes `prompt` and `turn` before each prompt, the note `approval`
//! before each answer to `can_use_tool`, and the note `exit` at the end.
//! A `stream_event` frame has no place in the journal.

use std::collections::BTreeSet;

use pitwall_agent::claude::decode::{DECODER_VERSION, DecodeError, Decoder};
use pitwall_agent::journal::{RecordRef, Source};
use pitwall_agent::notes;
use pitwall_core::limits::{
    ITEM_TEXT_EVENT_MAX_BYTES, JOURNAL_RECORD_HEAD, PROMPT_PREVIEW_MAX_BYTES, TOOL_INPUT_EVENT_MAX_BYTES, TOOL_OUTPUT_EVENT_MAX_BYTES,
    TOOL_TITLE_MAX,
};
use pitwall_protocol::pb;
use pitwall_protocol::pb::agent_event::Body;
use serde_json::{Value, json};

const FIXTURES: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/fixtures/claude-stream");
const SCENARIOS: [&str; 7] = ["text", "image", "allow", "deny", "interrupt", "model-change", "no-print"];

/// The time of the first record of a scenario.
const BASE_MS: u64 = 1_794_000_000_000;

const HAIKU: &str = "claude-haiku-5-5";
const SONNET: &str = "claude-sonnet-5-5";

// ------------------------------------------------------------ the records

/// One record, as the session manager gives it to the decoder.
#[derive(Debug, Clone)]
struct Rec {
    /// `note:process`, `note:prompt:1`, `note:turn:1`, `sent:<step>`,
    /// `frame:<n>`, `note:approval` (before the `sent` of the answer), `note:exit`.
    label: String,
    source: Source,
    ts_ms: u64,
    payload: Vec<u8>,
    /// `None` for a `stream_event` frame: it is not journaled.
    at: Option<RecordRef>,
}

/// Records with places that grow as in a real journal of one segment.
#[derive(Default)]
struct Tape {
    records: Vec<Rec>,
    offset: u64,
}

impl Tape {
    fn add(&mut self, label: impl Into<String>, source: Source, ts_ms: u64, payload: Vec<u8>) {
        let streamed = source == Source::Agent
            && serde_json::from_slice::<Value>(&payload)
                .map(|frame| frame["type"] == "stream_event")
                .unwrap_or(false);
        let at = if streamed {
            None
        } else {
            let at = RecordRef {
                segment: 1,
                offset: self.offset,
            };
            self.offset += (JOURNAL_RECORD_HEAD + payload.len()) as u64;
            Some(at)
        };
        self.records.push(Rec {
            label: label.into(),
            source,
            ts_ms,
            payload,
            at,
        });
    }
}

fn prompt_id(number: usize) -> String {
    format!("00000000-0000-4000-8000-{number:012}")
}

fn turn_id(number: usize) -> String {
    format!("10000000-0000-4000-8000-{number:012}")
}

fn text_block(text: &str) -> pb::PromptBlock {
    pb::PromptBlock {
        block: Some(pb::prompt_block::Block::Text(text.to_string())),
    }
}

fn picture_block() -> pb::PromptBlock {
    pb::PromptBlock {
        block: Some(pb::prompt_block::Block::Attachment(pb::Attachment {
            path: ".context/attachments/1/picture.png".into(),
            media_type: "image/png".into(),
        })),
    }
}

fn lines(scenario: &str, file: &str) -> Vec<Value> {
    let path = format!("{FIXTURES}/{scenario}.{file}.jsonl");
    std::fs::read_to_string(&path)
        .unwrap_or_else(|error| panic!("{path}: {error}"))
        .lines()
        .map(|line| serde_json::from_str(line).unwrap_or_else(|error| panic!("{path}: {error}")))
        .collect()
}

/// The frame number `n` of a scenario, as JSON.
fn frame(scenario: &str, n: u64) -> Value {
    lines(scenario, "frames")
        .into_iter()
        .find(|line| line["n"] == n)
        .unwrap_or_else(|| panic!("{scenario} has no frame {n}"))["json"]
        .clone()
}

fn bytes(frame: &Value) -> Vec<u8> {
    serde_json::to_vec(frame).expect("JSON")
}

/// The blocks of the `prompt` note for a user line that the recorder sent.
fn blocks_of_user_line(line: &Value) -> Vec<pb::PromptBlock> {
    line["message"]["content"]
        .as_array()
        .expect("the content of a prompt is a list")
        .iter()
        .map(|block| match block["type"].as_str() {
            Some("text") => text_block(block["text"].as_str().expect("text")),
            Some("image") => picture_block(),
            other => panic!("a block of the kind {other:?} in a fixture prompt"),
        })
        .collect()
}

/// The records of one scenario.
fn scenario(name: &str) -> Vec<Rec> {
    // (time in ms, 0 for a frame and 1 for a sent line, the line). At the
    // same time a frame comes first: after the first line, the recorder
    // only wrote after it had read something.
    let mut merged: Vec<(u64, u8, Value)> = Vec::new();
    for line in lines(name, "frames") {
        merged.push(((line["t"].as_f64().expect("t") * 1000.0).round() as u64, 0, line));
    }
    for line in lines(name, "sent") {
        merged.push(((line["t"].as_f64().expect("t") * 1000.0).round() as u64, 1, line));
    }
    merged.sort_by_key(|(t, kind, _)| (*t, *kind));

    let mut tape = Tape::default();
    tape.add("note:process", Source::Engine, BASE_MS, notes::process(4242, "2.1.322", false, "a"));
    let mut prompts = 0;
    let mut asked: BTreeSet<String> = BTreeSet::new();
    let mut last = BASE_MS;
    for (t, kind, line) in merged {
        let ts_ms = BASE_MS + t;
        last = ts_ms;
        if kind == 0 {
            let frame = &line["json"];
            if frame["type"] == "control_request" && frame["request"]["subtype"] == "can_use_tool" {
                asked.insert(frame["request_id"].as_str().expect("request_id").to_string());
            }
            tape.add(format!("frame:{}", line["n"]), Source::Agent, ts_ms, bytes(frame));
            continue;
        }
        let text = line["line"].as_str().expect("line");
        let sent: Value = serde_json::from_str(text).expect("a sent line is JSON");
        if sent["type"] == "user" {
            prompts += 1;
            let blocks = blocks_of_user_line(&sent);
            tape.add(
                format!("note:prompt:{prompts}"),
                Source::Engine,
                ts_ms,
                notes::prompt(&prompt_id(prompts), &blocks),
            );
            tape.add(
                format!("note:turn:{prompts}"),
                Source::Engine,
                ts_ms,
                notes::turn(&turn_id(prompts), &prompt_id(prompts), &blocks),
            );
        }
        // The engine writes the note of an answer first, then the answer.
        let answered = sent["response"]["request_id"].as_str().unwrap_or_default();
        if sent["type"] == "control_response" && asked.contains(answered) {
            let outcome = match sent["response"]["response"]["behavior"].as_str() {
                Some("allow") => pb::ApprovalOutcome::AllowOnce,
                Some("deny") => pb::ApprovalOutcome::Deny,
                other => panic!("an answer with the behavior {other:?}"),
            };
            tape.add(
                "note:approval",
                Source::Engine,
                ts_ms,
                notes::approval(answered, outcome, pb::ApprovalBy::User),
            );
        }
        tape.add(format!("sent:{}", line["step"]), Source::Sent, ts_ms, text.as_bytes().to_vec());
    }
    tape.add("note:exit", Source::Engine, last + 1, notes::exit(Some(0), None, "stopped"));
    tape.records
}

/// The records of a scenario up to and with the one that has this label.
fn scenario_until(name: &str, label: &str) -> Vec<Rec> {
    let records = scenario(name);
    let end = records
        .iter()
        .position(|record| record.label == label)
        .unwrap_or_else(|| panic!("{name} has no record {label}"));
    records[..=end].to_vec()
}

// ------------------------------------------------------------ the runs

/// The events of each record, with the label of the record.
struct Run {
    per_record: Vec<(String, Vec<pb::AgentEvent>)>,
}

fn play_into(decoder: &mut Decoder, records: &[Rec]) -> Run {
    Run {
        per_record: records
            .iter()
            .map(|record| {
                (
                    record.label.clone(),
                    decoder.push(record.source, record.ts_ms, &record.payload, record.at),
                )
            })
            .collect(),
    }
}

fn play(records: &[Rec]) -> Run {
    play_into(&mut Decoder::new(), records)
}

impl Run {
    /// The events of the one record with this label.
    fn of(&self, label: &str) -> &[pb::AgentEvent] {
        let mut found = self.per_record.iter().filter(|(name, _)| name == label);
        let (_, events) = found.next().unwrap_or_else(|| panic!("no record {label}"));
        assert!(found.next().is_none(), "two records with the label {label}");
        events
    }

    fn all(&self) -> Vec<pb::AgentEvent> {
        self.per_record.iter().flat_map(|(_, events)| events.clone()).collect()
    }

    fn stored(&self) -> Vec<pb::AgentEvent> {
        self.all().into_iter().filter(is_stored).collect()
    }
}

/// Section 5.1, rule 3: an event is stored when its `raw_ref` is set, and only then.
fn is_stored(event: &pb::AgentEvent) -> bool {
    event.raw_ref.is_some()
}

fn stored_of(events: &[pb::AgentEvent]) -> Vec<pb::AgentEvent> {
    events.iter().filter(|event| is_stored(event)).cloned().collect()
}

/// A decoder with a clock and a journal place, for records made by hand.
struct Live {
    decoder: Decoder,
    ts_ms: u64,
    offset: u64,
}

impl Live {
    fn new() -> Live {
        Live {
            decoder: Decoder::new(),
            ts_ms: BASE_MS,
            offset: 0,
        }
    }

    /// A process that started, and the first prompt that was delivered.
    fn in_a_turn() -> Live {
        let mut live = Live::new();
        live.note(notes::process(4242, "2.1.322", false, "a"));
        live.next_turn(1);
        live
    }

    /// The notes `prompt` and `turn` of prompt number `number`.
    fn next_turn(&mut self, number: usize) {
        let blocks = [text_block("Go")];
        self.note(notes::prompt(&prompt_id(number), &blocks));
        self.note(notes::turn(&turn_id(number), &prompt_id(number), &blocks));
    }

    fn push(&mut self, source: Source, payload: &[u8], journaled: bool) -> Vec<pb::AgentEvent> {
        self.ts_ms += 10;
        let at = journaled.then_some(RecordRef {
            segment: 1,
            offset: self.offset,
        });
        if journaled {
            self.offset += (JOURNAL_RECORD_HEAD + payload.len()) as u64;
        }
        self.decoder.push(source, self.ts_ms, payload, at)
    }

    fn agent(&mut self, frame: &Value) -> Vec<pb::AgentEvent> {
        self.push(Source::Agent, &bytes(frame), frame["type"] != "stream_event")
    }

    fn sent(&mut self, frame: &Value) -> Vec<pb::AgentEvent> {
        self.push(Source::Sent, &bytes(frame), true)
    }

    fn note(&mut self, note: Vec<u8>) -> Vec<pb::AgentEvent> {
        self.push(Source::Engine, &note, true)
    }
}

// ------------------------------------------------------------ reading events

fn kind(event: &pb::AgentEvent) -> &'static str {
    match event.body.as_ref().expect("an event has a body") {
        Body::SessionStarted(_) => "session_started",
        Body::SessionState(_) => "session_state",
        Body::TurnStarted(_) => "turn_started",
        Body::Prompt(_) => "prompt",
        Body::ItemStarted(_) => "item_started",
        Body::ItemDelta(_) => "item_delta",
        Body::ItemUpdated(_) => "item_updated",
        Body::ItemCompleted(_) => "item_completed",
        Body::ApprovalRequested(_) => "approval_requested",
        Body::ApprovalResolved(_) => "approval_resolved",
        Body::UsageUpdated(_) => "usage_updated",
        Body::RatelimitUpdated(_) => "ratelimit_updated",
        Body::Notice(_) => "notice",
        Body::TurnCompleted(_) => "turn_completed",
        Body::SessionExited(_) => "session_exited",
        Body::Checkpoint(_) => "checkpoint",
        Body::Raw(_) => "raw",
        Body::NestedRun(_) => "nested_run",
        Body::StartSteps(_) => "start_steps",
        Body::ApiRetry(_) => "api_retry",
    }
}

fn kinds(events: &[pb::AgentEvent]) -> Vec<&'static str> {
    events.iter().map(kind).collect()
}

/// The body of an event, which must be of this kind.
macro_rules! body {
    ($event:expr, $variant:ident) => {
        match &$event.body {
            Some(Body::$variant(inner)) => inner,
            other => panic!("expected {}, and the event holds {:?}", stringify!($variant), other),
        }
    };
}

fn completed(event: &pb::AgentEvent) -> &pb::Item {
    let item = body!(event, ItemCompleted).item.as_ref().expect("item_completed has an item");
    assert_eq!(event.item_id, item.item_id, "the event names its item");
    item
}

fn started(event: &pb::AgentEvent) -> &pb::Item {
    let item = body!(event, ItemStarted).item.as_ref().expect("item_started has an item");
    assert_eq!(event.item_id, item.item_id, "the event names its item");
    item
}

fn updated(event: &pb::AgentEvent) -> &pb::Item {
    let item = body!(event, ItemUpdated).item.as_ref().expect("item_updated has an item");
    assert_eq!(event.item_id, item.item_id, "the event names its item");
    item
}

fn state_of(event: &pb::AgentEvent) -> pb::SessionState {
    body!(event, SessionState).state()
}

fn close(value: Option<f64>, wanted: f64) -> bool {
    value.is_some_and(|value| (value - wanted).abs() < 1e-12)
}

/// Checks one entry of the usage of a turn: input, cache read, cache write, output, cost.
fn assert_usage(entry: &pb::ModelUsage, model: &str, tokens: [u64; 4], cost: f64) {
    assert_eq!(entry.model, model);
    assert_eq!(
        [entry.input_new, entry.cache_read, entry.cache_write, entry.output],
        tokens.map(Some),
        "the tokens of {model}"
    );
    assert_eq!(entry.reasoning, None, "Claude counts reasoning inside output");
    assert!(
        close(entry.cost_reported_usd, cost),
        "the cost of {model}: {:?}",
        entry.cost_reported_usd
    );
    assert_eq!(entry.context_window, Some(1_000_000));
}

fn json_of(text: &str) -> Value {
    serde_json::from_str(text).unwrap_or_else(|error| panic!("not JSON: {error}: {text}"))
}

// ------------------------------------------------------------ frames made by hand

/// An `assistant` frame with one block.
fn assistant(uuid: &str, message_id: &str, block: Value) -> Value {
    json!({
        "type": "assistant",
        "uuid": uuid,
        "session_id": "66dba76d-7a2d-48fb-84c5-82aeb625231a",
        "parent_tool_use_id": null,
        "message": {
            "id": message_id,
            "model": HAIKU,
            "role": "assistant",
            "type": "message",
            "content": [block],
            "usage": { "input_tokens": 1, "cache_read_input_tokens": 2, "cache_creation_input_tokens": 3, "output_tokens": 4 },
        },
    })
}

fn tool_use(id: &str, name: &str, input: Value) -> Value {
    json!({ "type": "tool_use", "id": id, "name": name, "input": input })
}

/// A `user` frame with the result of one tool call.
fn tool_result(tool_use_id: &str, content: Value, is_error: bool) -> Value {
    let mut block = json!({ "type": "tool_result", "tool_use_id": tool_use_id, "content": content });
    if is_error {
        block["is_error"] = json!(true);
    }
    json!({
        "type": "user",
        "uuid": "0a0a0a0a-0000-4000-8000-000000000001",
        "parent_tool_use_id": null,
        "message": { "role": "user", "content": [block] },
    })
}

/// A `result` frame with the totals of one model.
fn result_with(model_usage: Value) -> Value {
    json!({
        "type": "result",
        "subtype": "success",
        "is_error": false,
        "num_turns": 1,
        "duration_ms": 1000,
        "terminal_reason": "completed",
        "uuid": "0b0b0b0b-0000-4000-8000-000000000001",
        "modelUsage": model_usage,
    })
}

fn totals(input: u64, output: u64, cache_read: u64, cache_write: u64, cost: f64) -> Value {
    json!({
        "inputTokens": input,
        "outputTokens": output,
        "cacheReadInputTokens": cache_read,
        "cacheCreationInputTokens": cache_write,
        "costUSD": cost,
        "contextWindow": 1_000_000,
    })
}

// ------------------------------------------------------------ the scenario `text`

const NONE: [&str; 0] = [];

/// The stored events of a scenario with one prompt and one answer of one block.
const ONE_ANSWER: [&str; 15] = [
    "session_state",   // note process: STARTING
    "prompt",          // note prompt: ACCEPTED
    "turn_started",    // note turn
    "prompt",          // DELIVERED
    "item_completed",  // the message of the owner
    "session_state",   // RUNNING
    "session_started", // init
    "ratelimit_updated",
    "item_completed", // the answer
    "usage_updated",  // the context of that message
    "usage_updated",  // result: the amounts of the turn
    "turn_completed",
    "session_state",  // IDLE
    "session_exited", // note exit
    "session_state",  // EXITED
];

#[test]
fn e34_text_gives_these_stored_events_in_this_order() {
    let run = play(&scenario("text"));
    assert_eq!(kinds(&run.stored()), ONE_ANSWER);
    // What the engine wrote, the answer to `initialize`, the state and status
    // frames of the agent, and the stream frames that only frame a message.
    for silent in [
        "sent:1", "sent:3", "frame:1", "frame:2", "frame:4", "frame:6", "frame:10", "frame:11", "frame:12", "frame:14",
    ] {
        assert_eq!(kinds(run.of(silent)), NONE, "{silent}");
    }
    let states: Vec<pb::SessionState> = run
        .stored()
        .iter()
        .filter(|event| kind(event) == "session_state")
        .map(state_of)
        .collect();
    assert_eq!(
        states,
        [
            pb::SessionState::Starting,
            pb::SessionState::Running,
            pb::SessionState::Idle,
            pb::SessionState::Exited
        ]
    );
}

#[test]
fn e34_text_the_prompt_and_the_turn() {
    let run = play(&scenario("text"));
    let blocks = [text_block("Reply with the single word: ready")];

    let accepted = run.of("note:prompt:1");
    assert_eq!(kinds(accepted), ["prompt"]);
    let prompt = body!(accepted[0], Prompt);
    assert_eq!(
        (prompt.prompt_id.as_str(), prompt.state()),
        (prompt_id(1).as_str(), pb::PromptState::Accepted)
    );
    assert_eq!(prompt.blocks, blocks, "a short prompt is whole in its preview");
    assert!(!prompt.cut);
    assert_eq!((accepted[0].item_id.as_str(), accepted[0].turn_id.as_str()), ("", ""));

    let delivered = run.of("note:turn:1");
    assert_eq!(kinds(delivered), ["turn_started", "prompt", "item_completed", "session_state"]);
    assert_eq!(body!(delivered[0], TurnStarted).prompt_id, prompt_id(1));
    let prompt = body!(delivered[1], Prompt);
    assert_eq!(
        (prompt.prompt_id.as_str(), prompt.state()),
        (prompt_id(1).as_str(), pb::PromptState::Delivered)
    );
    assert_eq!(prompt.blocks, [], "the blocks are in the item");
    let message = completed(&delivered[2]);
    assert_eq!(message.item_id, format!("prompt-{}", prompt_id(1)));
    assert_eq!(message.kind(), pb::ItemKind::UserMessage);
    assert_eq!(message.blocks, blocks);
    assert!(!message.synthetic && !message.text_cut);
    assert_eq!(state_of(&delivered[3]), pb::SessionState::Running);

    // Every event from the turn note to the result is of the turn.
    let labels: Vec<&str> = run.per_record.iter().map(|(label, _)| label.as_str()).collect();
    let first = labels.iter().position(|label| *label == "note:turn:1").expect("the turn note");
    let last = labels.iter().position(|label| *label == "frame:13").expect("the result");
    for (index, (label, events)) in run.per_record.iter().enumerate() {
        for event in events {
            let wanted = if (first..=last).contains(&index) {
                turn_id(1)
            } else {
                String::new()
            };
            assert_eq!(event.turn_id, wanted, "{label}: {}", kind(event));
        }
    }
}

#[test]
fn e34_text_session_started_holds_what_init_says() {
    let run = play(&scenario("text"));
    let events = run.of("frame:3");
    assert_eq!(kinds(events), ["session_started"]);
    let session = body!(events[0], SessionStarted);
    assert_eq!(session.native_session_id, "66dba76d-7a2d-48fb-84c5-82aeb625231a");
    assert_eq!(session.agent_version, "2.1.322");
    assert_eq!(session.model, HAIKU);
    assert_eq!(session.permission_mode, "default");
    assert_eq!(session.tools.len(), 29);
    assert_eq!(session.tools[..3], ["Task", "AskUserQuestion", "Bash"]);
    assert_eq!(session.commands.len(), 56);
    assert_eq!(session.commands[..2], ["deep-research", "design"]);
    assert_eq!(session.capabilities.len(), 15);
    assert_eq!(session.capabilities[..2], ["interrupt_receipt_v1", "interrupt_cancel_queued_v1"]);
    // No path of the frame is taken.
    let shown = format!("{session:?}");
    for path in ["/private/tmp/pw-d1", "/Users/owner", "cc-socks"] {
        assert!(!shown.contains(path), "the event holds {path}");
    }
}

#[test]
fn e34_text_the_answer_streams_and_then_completes() {
    let run = play(&scenario("text"));
    let item_id = "msg_011CgwpM9Ms3eiGbKhNLCxhX/0";

    let start = run.of("frame:7");
    assert_eq!(kinds(start), ["item_started"]);
    let item = started(&start[0]);
    assert_eq!((item.item_id.as_str(), item.kind()), (item_id, pb::ItemKind::AssistantText));

    let delta = run.of("frame:8");
    assert_eq!(kinds(delta), ["item_delta"]);
    assert_eq!(delta[0].item_id, item_id);
    let part = body!(delta[0], ItemDelta);
    assert_eq!(
        (part.channel(), part.text.as_str(), part.offset),
        (pb::DeltaChannel::Text, "ready", 0)
    );
    for event in start.iter().chain(delta) {
        assert!(!is_stored(event));
        assert_eq!(event.turn_id, turn_id(1));
    }

    let whole = run.of("frame:9");
    assert_eq!(kinds(whole), ["item_completed", "usage_updated"]);
    let item = completed(&whole[0]);
    assert_eq!(item.item_id, item_id);
    assert_eq!(item.kind(), pb::ItemKind::AssistantText);
    assert_eq!((item.text.as_str(), item.model.as_str(), item.text_cut), ("ready", HAIKU, false));
    let usage = body!(whole[1], UsageUpdated);
    // 2 new, 15,594 read from the cache, 4,623 written to it.
    assert_eq!(usage.context_used, Some(20_219));
    assert_eq!(usage.model, HAIKU);
    assert_eq!(usage.turn, []);
    assert!(whole.iter().all(is_stored));
}

#[test]
fn e34_text_the_result_gives_the_usage_and_ends_the_turn() {
    let run = play(&scenario("text"));
    let events = run.of("frame:13");
    assert_eq!(kinds(events), ["usage_updated", "turn_completed", "session_state"]);
    let usage = body!(events[0], UsageUpdated);
    assert_eq!(usage.context_used, None);
    assert_eq!(usage.turn.len(), 1);
    assert_usage(&usage.turn[0], HAIKU, [1_176, 15_594, 4_623, 18], 0.0012071400000000002);
    let end = body!(events[1], TurnCompleted);
    assert_eq!(end.status(), pb::TurnStatus::Completed);
    assert_eq!((end.error_category.as_str(), end.error_message.as_str()), ("", ""));
    assert_eq!((end.duration_ms, end.num_turns), (Some(3_288), Some(1)));
    assert_eq!(state_of(&events[2]), pb::SessionState::Idle);

    let exit = run.of("note:exit");
    assert_eq!(kinds(exit), ["session_exited", "session_state"]);
    let exited = body!(exit[0], SessionExited);
    assert_eq!(
        (exited.code, exited.signal.as_str(), exited.reason.as_str()),
        (Some(0), "", "stopped")
    );
    assert_eq!(state_of(&exit[1]), pb::SessionState::Exited);
}

#[test]
fn e34_the_rate_limit_frame_gives_its_window() {
    let run = play(&scenario("text"));
    let events = run.of("frame:5");
    assert_eq!(kinds(events), ["ratelimit_updated"]);
    let limits = body!(events[0], RatelimitUpdated);
    assert_eq!(limits.source, "event");
    assert_eq!(limits.windows.len(), 1);
    let window = &limits.windows[0];
    assert_eq!(window.id, "seven_day");
    assert!(
        window.used_percent.is_some_and(|percent| (percent - 53.0).abs() < 1e-9),
        "{:?}",
        window.used_percent
    );
    assert_eq!(window.resets_at_ms, 1_794_780_000_000, "resetsAt is in seconds");
    assert_eq!(window.status, "allowed");
}

#[test]
fn e34_rate_limit_windows_keep_their_native_names_and_a_frame_with_none_gives_one() {
    let mut live = Live::in_a_turn();
    let mut two = frame("text", 5);
    two["rate_limit_info"]["unifiedWindows"] = json!({
        "seven_day": { "utilization": 0.53, "resetsAt": 1_794_780_000u64, "status": "allowed" },
        "a_new_window": { "utilization": 1.0, "resetsAt": 1_794_000_500u64, "status": "rejected" },
    });
    let events = live.agent(&two);
    let limits = body!(events[0], RatelimitUpdated);
    let seen: Vec<(&str, u64, &str)> = limits
        .windows
        .iter()
        .map(|window| (window.id.as_str(), window.resets_at_ms, window.status.as_str()))
        .collect();
    assert_eq!(
        seen,
        [
            ("a_new_window", 1_794_000_500_000, "rejected"),
            ("seven_day", 1_794_780_000_000, "allowed")
        ]
    );
    assert!(limits.windows[0].used_percent.is_some_and(|percent| (percent - 100.0).abs() < 1e-9));

    let mut none = frame("text", 5);
    none["rate_limit_info"].as_object_mut().expect("an object").remove("unifiedWindows");
    let events = live.agent(&none);
    assert_eq!(kinds(&events), ["ratelimit_updated"]);
    let limits = body!(events[0], RatelimitUpdated);
    assert_eq!(limits.source, "event");
    assert_eq!(limits.windows.len(), 1);
    let window = &limits.windows[0];
    assert_eq!(
        (window.id.as_str(), window.used_percent, window.resets_at_ms, window.status.as_str()),
        ("seven_day", None, 1_794_780_000_000, "allowed")
    );
}

// ------------------------------------------------------------ the scenario `image`

#[test]
fn e34_image_a_reasoning_item_and_a_text_item_of_one_message() {
    let run = play(&scenario("image"));
    let message = "msg_011CgwpMQwVo3V2rtebXw9Vy";
    let thinking_id = format!("{message}/0");
    let text_id = format!("{message}/1");

    // The prompt holds the picture as an attachment, and its text.
    let blocks = [
        picture_block(),
        text_block("This picture is one flat color. Name the color in one word."),
    ];
    assert_eq!(body!(run.of("note:prompt:1")[0], Prompt).blocks, blocks);
    assert_eq!(completed(&run.of("note:turn:1")[2]).blocks, blocks);

    let start = run.of("frame:6");
    assert_eq!(kinds(start), ["item_started"]);
    let item = started(&start[0]);
    assert_eq!(
        (item.item_id.as_str(), item.kind()),
        (thinking_id.as_str(), pb::ItemKind::Reasoning)
    );

    // `thinking_tokens` is in the journal, and its event is transient all the same.
    for (label, tokens) in [("frame:7", 50), ("frame:10", 223)] {
        let events = run.of(label);
        assert_eq!(kinds(events), ["item_delta"], "{label}");
        assert_eq!(events[0].item_id, thinking_id);
        let delta = body!(events[0], ItemDelta);
        assert_eq!(
            (delta.channel(), delta.text.as_str(), delta.estimated_tokens),
            (pb::DeltaChannel::Reasoning, "", Some(tokens))
        );
        assert_eq!(events[0].raw_ref, None, "{label}: transient");
    }
    for label in ["frame:8", "frame:9"] {
        let events = run.of(label);
        assert_eq!(kinds(events), ["item_delta"], "{label}");
        assert_eq!(events[0].item_id, thinking_id);
        assert_eq!(body!(events[0], ItemDelta).channel(), pb::DeltaChannel::Reasoning);
    }
    assert_eq!(kinds(run.of("frame:11")), NONE, "a signature_delta gives nothing");

    // Claude prints one `assistant` frame for each block of the message.
    let thinking = run.of("frame:12");
    assert_eq!(kinds(thinking), ["item_completed", "usage_updated"]);
    let item = completed(&thinking[0]);
    assert_eq!(item.item_id, thinking_id);
    assert_eq!(item.kind(), pb::ItemKind::Reasoning);
    assert_eq!((item.text.as_str(), item.redacted), ("", false));
    assert_eq!(body!(thinking[1], UsageUpdated).context_used, Some(20_294));

    let item = started(&run.of("frame:14")[0]);
    assert_eq!(
        (item.item_id.as_str(), item.kind()),
        (text_id.as_str(), pb::ItemKind::AssistantText)
    );
    let delta = &run.of("frame:15")[0];
    assert_eq!(
        (delta.item_id.as_str(), body!(delta, ItemDelta).text.as_str()),
        (text_id.as_str(), "Red")
    );

    // The second frame of the same message: its item, and no second context size.
    let text = run.of("frame:16");
    assert_eq!(kinds(text), ["item_completed"]);
    let item = completed(&text[0]);
    assert_eq!(item.item_id, text_id);
    assert_eq!(item.kind(), pb::ItemKind::AssistantText);
    assert_eq!((item.text.as_str(), item.model.as_str()), ("Red", HAIKU));

    let end = run.of("frame:21");
    assert_usage(&body!(end[0], UsageUpdated).turn[0], HAIKU, [2, 15_594, 4_698, 85], 0.00113824);
    assert_eq!(body!(end[1], TurnCompleted).status(), pb::TurnStatus::Completed);
}

// ------------------------------------------------------------ the scenarios `allow` and `deny`

const ALLOW_TOOL: &str = "toolu_01NPvoTL1ivjcemy115FxvNC";
const ALLOW_REQUEST: &str = "d5786f44-20d4-46fe-aed9-26d867de5f5b";
const DENY_TOOL: &str = "toolu_01R3n5Yg3PPrLYxZwerFBhWc";
const DENY_REQUEST: &str = "49858346-625a-4a5e-ab81-6619e56cd0e5";

/// The fields that the decoder keeps of a tool call until its result.
fn assert_write_call(item: &pb::Item, id: &str, title: &str, status: pb::ToolStatus) {
    assert_eq!(item.item_id, id);
    assert_eq!(item.kind(), pb::ItemKind::ToolCall);
    assert_eq!(
        (item.name.as_str(), item.tool_kind(), item.title.as_str()),
        ("Write", pb::ToolKind::Edit, title)
    );
    assert_eq!(item.status(), status);
}

#[test]
fn e34_allow_the_tool_call_from_its_first_part_to_the_approval() {
    let run = play(&scenario("allow"));
    let input = json!({ "file_path": "/private/tmp/pw-d1/work/allowed.txt", "content": "permission test" });

    let start = run.of("frame:7");
    assert_eq!(kinds(start), ["item_started"]);
    let item = started(&start[0]);
    assert_eq!(item.item_id, ALLOW_TOOL);
    assert_eq!(
        (item.kind(), item.name.as_str(), item.status()),
        (pb::ItemKind::ToolCall, "Write", pb::ToolStatus::Pending)
    );

    // The input streams as pieces of JSON text, each with the count of bytes before it.
    let mut streamed = String::new();
    for n in 9..=14 {
        let events = run.of(&format!("frame:{n}"));
        assert_eq!(kinds(events), ["item_delta"], "frame {n}");
        assert_eq!(events[0].item_id, ALLOW_TOOL);
        let part = body!(events[0], ItemDelta);
        assert_eq!(part.channel(), pb::DeltaChannel::Args);
        assert_eq!(part.offset, streamed.len() as u64, "frame {n}");
        streamed.push_str(&part.text);
    }
    assert_eq!(json_of(&streamed), input);

    let call = run.of("frame:15");
    assert_eq!(kinds(call), ["item_completed", "usage_updated"]);
    let item = completed(&call[0]);
    assert_write_call(item, ALLOW_TOOL, "allowed.txt", pb::ToolStatus::Running);
    assert_eq!(json_of(&item.input_json), input);
    assert!(!item.input_cut);
    assert_eq!((item.output.as_str(), item.parent_item_id.as_str()), ("", ""));
    assert_eq!(body!(call[1], UsageUpdated).context_used, Some(20_239));

    assert_eq!(
        kinds(run.of("frame:19")),
        NONE,
        "the state comes from can_use_tool, not from this frame"
    );

    let asked = run.of("frame:20");
    assert_eq!(kinds(asked), ["approval_requested", "item_updated", "session_state"]);
    assert_eq!(asked[0].item_id, ALLOW_TOOL);
    let request = body!(asked[0], ApprovalRequested);
    assert_eq!(request.request_id, ALLOW_REQUEST);
    assert_eq!(
        (request.tool_name.as_str(), request.title.as_str(), request.description.as_str()),
        ("Write", "Write", "allowed.txt")
    );
    assert_eq!(json_of(&request.input_json), input);
    assert!(!request.input_cut);
    // The frame has `permission_suggestions`, and "allow for this session" is not offered all the same.
    assert_eq!(
        request.options,
        [pb::ApprovalOption::AllowOnce as i32, pb::ApprovalOption::Deny as i32]
    );
    assert_write_call(updated(&asked[1]), ALLOW_TOOL, "allowed.txt", pb::ToolStatus::AwaitingApproval);
    assert_eq!(state_of(&asked[2]), pb::SessionState::RequiresAction);
    assert!(asked.iter().all(is_stored));
}

#[test]
fn e34_allow_the_answer_and_the_result_of_the_tool() {
    let run = play(&scenario("allow"));
    let labels: Vec<&str> = run.per_record.iter().map(|(label, _)| label.as_str()).collect();
    let note = labels.iter().position(|label| *label == "note:approval").expect("the note");
    assert_eq!(labels[note + 1], "sent:5", "the note is in the journal before the answer");
    assert_eq!(kinds(run.of("sent:5")), NONE);

    let answer = run.of("note:approval");
    assert_eq!(kinds(answer), ["approval_resolved", "item_updated", "session_state"]);
    let resolved = body!(answer[0], ApprovalResolved);
    assert_eq!(
        (resolved.request_id.as_str(), resolved.outcome(), resolved.by()),
        (ALLOW_REQUEST, pb::ApprovalOutcome::AllowOnce, pb::ApprovalBy::User)
    );
    assert_write_call(updated(&answer[1]), ALLOW_TOOL, "allowed.txt", pb::ToolStatus::Running);
    assert_eq!(state_of(&answer[2]), pb::SessionState::Running);
    assert_eq!(kinds(run.of("frame:21")), NONE);

    let done = run.of("frame:22");
    assert_eq!(kinds(done), ["item_completed"]);
    let item = completed(&done[0]);
    assert_write_call(item, ALLOW_TOOL, "allowed.txt", pb::ToolStatus::Completed);
    assert_eq!(
        item.output,
        "File created successfully at: /private/tmp/pw-d1/work/allowed.txt (file state is current in your context — no need to Read it back)"
    );
    assert!(!item.output_cut);
    assert_eq!(item.input_json, "", "the decoder keeps no input until the result");

    let text = run.of("frame:27");
    assert_eq!(kinds(text), ["item_completed", "usage_updated"], "the first frame of a new message");
    let item = completed(&text[0]);
    assert_eq!(
        (item.item_id.as_str(), item.text.as_str()),
        ("msg_011CgwpMobWGgn6s5JkMCYAi/0", "Done.")
    );
    assert_eq!(body!(text[1], UsageUpdated).context_used, Some(20_404));

    let end = run.of("frame:31");
    assert_eq!(
        kinds(end),
        ["usage_updated", "turn_completed", "session_state"],
        "no tool call is open at the result"
    );
    assert_usage(
        &body!(end[0], UsageUpdated).turn[0],
        HAIKU,
        [1_198, 35_831, 4_808, 115],
        0.0014972100000000001,
    );
    let completed_turn = body!(end[1], TurnCompleted);
    assert_eq!(completed_turn.status(), pb::TurnStatus::Completed);
    assert_eq!((completed_turn.duration_ms, completed_turn.num_turns), (Some(4_605), Some(2)));

    // One approval, asked one time and answered one time.
    let stored = kinds(&run.stored());
    assert_eq!(stored.iter().filter(|kind| **kind == "approval_requested").count(), 1);
    assert_eq!(stored.iter().filter(|kind| **kind == "approval_resolved").count(), 1);
}

#[test]
fn e34_deny_the_tool_call_is_declined() {
    let run = play(&scenario("deny"));

    let asked = run.of("frame:19");
    assert_eq!(kinds(asked), ["approval_requested", "item_updated", "session_state"]);
    let request = body!(asked[0], ApprovalRequested);
    assert_eq!(
        (request.request_id.as_str(), request.description.as_str()),
        (DENY_REQUEST, "denied.txt")
    );
    assert_write_call(updated(&asked[1]), DENY_TOOL, "denied.txt", pb::ToolStatus::AwaitingApproval);

    // A denial puts no tool call back to RUNNING.
    let answer = run.of("note:approval");
    assert_eq!(kinds(answer), ["approval_resolved", "session_state"]);
    let resolved = body!(answer[0], ApprovalResolved);
    assert_eq!(
        (resolved.request_id.as_str(), resolved.outcome(), resolved.by()),
        (DENY_REQUEST, pb::ApprovalOutcome::Deny, pb::ApprovalBy::User)
    );
    assert_eq!(state_of(&answer[1]), pb::SessionState::Running);

    let done = run.of("frame:21");
    assert_eq!(kinds(done), ["item_completed"]);
    let item = completed(&done[0]);
    // `is_error` is true, and the owner denied it: DECLINED wins.
    assert_write_call(item, DENY_TOOL, "denied.txt", pb::ToolStatus::Declined);
    assert_eq!(item.output, "The person said no.");

    let text = completed(&run.of("frame:31")[0]);
    assert_eq!(
        text.text,
        "Not allowed: the Write to `denied.txt` was refused, so I did not create the file."
    );
    let end = run.of("frame:35");
    assert_usage(
        &body!(end[0], UsageUpdated).turn[0],
        HAIKU,
        [1_212, 35_845, 4_787, 140],
        0.0015070500000000002,
    );
    assert_eq!(body!(end[1], TurnCompleted).status(), pb::TurnStatus::Completed);
}

#[test]
fn e34_a_tool_result_with_an_error_and_no_denial_is_failed() {
    let mut live = Live::in_a_turn();
    live.agent(&assistant(
        "u1",
        "msg_1",
        tool_use("toolu_1", "Bash", json!({ "command": "false" })),
    ));
    let events = live.agent(&tool_result("toolu_1", json!("exit status 1"), true));
    assert_eq!(kinds(&events), ["item_completed"]);
    let item = completed(&events[0]);
    assert_eq!(
        (item.item_id.as_str(), item.status(), item.output.as_str()),
        ("toolu_1", pb::ToolStatus::Failed, "exit status 1")
    );
}

#[test]
fn e34_an_approval_with_no_display_name_has_the_name_of_the_tool_as_its_title() {
    let mut records = scenario_until("allow", "frame:19");
    let mut request = frame("allow", 20);
    request["request"]
        .as_object_mut()
        .expect("an object")
        .remove("permission_suggestions");
    request["request"].as_object_mut().expect("an object").remove("display_name");
    let last = records.last().expect("records").clone();
    records.push(Rec {
        label: "request".into(),
        payload: bytes(&request),
        at: Some(RecordRef { segment: 2, offset: 0 }),
        ..last
    });
    let run = play(&records);
    let asked = body!(run.of("request")[0], ApprovalRequested);
    assert_eq!(
        asked.options,
        [pb::ApprovalOption::AllowOnce as i32, pb::ApprovalOption::Deny as i32]
    );
    assert_eq!(asked.title, "Write");
}

#[test]
fn e34_the_agent_takes_an_approval_back() {
    let records = scenario_until("allow", "frame:20");
    let mut decoder = Decoder::new();
    play_into(&mut decoder, &records);
    let at = Some(RecordRef { segment: 3, offset: 0 });
    // A request that is not pending: nothing.
    let other = bytes(&json!({ "type": "control_cancel_request", "request_id": "no-such-request" }));
    assert_eq!(kinds(&decoder.push(Source::Agent, BASE_MS + 9_000, &other, at)), NONE);

    let cancel = bytes(&json!({ "type": "control_cancel_request", "request_id": ALLOW_REQUEST }));
    let events = decoder.push(Source::Agent, BASE_MS + 9_001, &cancel, at);
    assert_eq!(kinds(&events), ["approval_resolved", "session_state"]);
    let resolved = body!(events[0], ApprovalResolved);
    assert_eq!(
        (resolved.request_id.as_str(), resolved.outcome(), resolved.by()),
        (ALLOW_REQUEST, pb::ApprovalOutcome::Cancelled, pb::ApprovalBy::Agent)
    );
    assert_eq!(state_of(&events[1]), pb::SessionState::Running);
    // It is not pending any more.
    assert_eq!(kinds(&decoder.push(Source::Agent, BASE_MS + 9_002, &cancel, at)), NONE);
}

// ------------------------------------------------------------ the scenario `interrupt`

#[test]
fn e34_interrupt_the_first_turn_is_interrupted_and_the_second_completes() {
    let run = play(&scenario("interrupt"));
    assert_eq!(kinds(run.of("sent:6")), NONE, "the interrupt line gives no event");
    assert_eq!(kinds(run.of("frame:28")), NONE, "and its answer gives none");

    let cut = run.of("frame:29");
    assert_eq!(kinds(cut), ["item_completed", "usage_updated"]);
    let item = completed(&cut[0]);
    assert_eq!(item.item_id, "msg_011CgwpNUw7vgSB89he4ASsR/0");
    assert!(
        item.text.starts_with("1\n2\n3\n") && item.text.ends_with("\n79\n80"),
        "{}",
        item.text
    );

    // Claude tells itself that it was interrupted: a message that the owner did not write.
    let note = run.of("frame:30");
    assert_eq!(kinds(note), ["item_completed"]);
    let item = completed(&note[0]);
    assert_eq!(item.item_id, "5e42ece6-d2ee-4dd0-8a09-087db30e90df", "the uuid of the frame");
    assert_eq!(item.kind(), pb::ItemKind::UserMessage);
    assert!(item.synthetic);
    assert_eq!(item.blocks, [text_block("[Request interrupted by user]")]);
    assert_eq!(note[0].turn_id, turn_id(1));

    let first = run.of("frame:34");
    assert_eq!(kinds(first), ["usage_updated", "turn_completed", "session_state"]);
    assert_usage(
        &body!(first[0], UsageUpdated).turn[0],
        HAIKU,
        [1_184, 0, 0, 19],
        0.00012790000000000002,
    );
    let end = body!(first[1], TurnCompleted);
    assert_eq!(end.status(), pb::TurnStatus::Interrupted);
    assert_eq!(
        (end.error_category.as_str(), end.duration_ms, end.num_turns),
        ("", Some(3_518), Some(2))
    );
    assert!(first.iter().all(|event| event.turn_id == turn_id(1)));

    let second = run.of("frame:46");
    assert_eq!(kinds(second), ["usage_updated", "turn_completed", "session_state"]);
    let end = body!(second[1], TurnCompleted);
    assert_eq!(end.status(), pb::TurnStatus::Completed);
    assert_eq!((end.duration_ms, end.num_turns), (Some(2_001), Some(1)));
    assert!(second.iter().all(|event| event.turn_id == turn_id(2)));
    assert_eq!(completed(&run.of("frame:42")[0]).text, "after");

    let stored = kinds(&run.stored());
    for (kind, count) in [
        ("turn_started", 2),
        ("turn_completed", 2),
        ("session_started", 2),
        ("ratelimit_updated", 1),
    ] {
        assert_eq!(stored.iter().filter(|name| **name == kind).count(), count, "{kind}");
    }
}

#[test]
fn e34_interrupt_the_usage_of_the_second_turn_is_the_difference_of_the_two_results() {
    let run = play(&scenario("interrupt"));
    // The two `result` frames hold totals of the process:
    //   input 1,184 -> 1,186   output 19 -> 22   cache read 0 -> 16,072
    //   cache write 0 -> 4,362   cost 0.0001279 -> 0.00116272
    let usage = body!(run.of("frame:46")[0], UsageUpdated);
    assert_eq!(usage.turn.len(), 1);
    assert_usage(&usage.turn[0], HAIKU, [2, 16_072, 4_362, 3], 0.00103482);
}

#[test]
fn e34_the_usage_of_each_result_is_what_the_frame_itself_calls_since_the_last_result() {
    // The decoder does not read `model_usage_since_last_result`. In the fixtures it equals the difference.
    let mut results = 0;
    for name in SCENARIOS {
        let run = play(&scenario(name));
        for line in lines(name, "frames") {
            if line["json"]["type"] != "result" {
                continue;
            }
            results += 1;
            let label = format!("frame:{}", line["n"]);
            let usage = body!(run.of(&label)[0], UsageUpdated);
            let since = line["json"]["model_usage_since_last_result"]
                .as_object()
                .expect("the key of the frame");
            let models: Vec<&str> = usage.turn.iter().map(|entry| entry.model.as_str()).collect();
            assert_eq!(models, since.keys().map(String::as_str).collect::<Vec<_>>(), "{name} {label}");
            for entry in &usage.turn {
                let frame = &since[&entry.model];
                let tokens = ["inputTokens", "cacheReadInputTokens", "cacheCreationInputTokens", "outputTokens"]
                    .map(|key| frame[key].as_u64().expect("a count"));
                assert_usage(entry, &entry.model, tokens, frame["costUSD"].as_f64().expect("a cost"));
            }
        }
    }
    assert_eq!(results, 9);
}

// ------------------------------------------------------------ the scenario `model-change`

#[test]
fn e34_model_change_a_second_session_started_and_the_usage_of_each_model() {
    let run = play(&scenario("model-change"));
    assert_eq!(body!(run.of("frame:3")[0], SessionStarted).model, HAIKU);
    assert_eq!(kinds(run.of("sent:5")), NONE, "set_model gives no event");
    assert_eq!(kinds(run.of("frame:16")), NONE, "and its answer gives none");

    let second = run.of("frame:18");
    assert_eq!(kinds(second), ["session_started"]);
    let session = body!(second[0], SessionStarted);
    assert_eq!(session.model, SONNET);
    assert_eq!(
        session.native_session_id, "c8ff6d94-5bbe-4c62-a1ae-2b11bcc9a243",
        "the same session"
    );

    let answer = run.of("frame:23");
    let item = completed(&answer[0]);
    assert_eq!((item.text.as_str(), item.model.as_str()), ("two", SONNET));
    let context = body!(answer[1], UsageUpdated);
    assert_eq!((context.context_used, context.model.as_str()), (Some(20_651), SONNET));

    let first = body!(run.of("frame:13")[0], UsageUpdated);
    assert_eq!(first.turn.len(), 1);
    assert_usage(&first.turn[0], HAIKU, [1_175, 15_594, 4_622, 17], 0.00120634);

    // The second result still lists the first model with the same totals:
    // its difference is zero in every column, and it gets no entry.
    let last = body!(run.of("frame:27")[0], UsageUpdated);
    assert_eq!(last.turn.len(), 1, "{:?}", last.turn);
    assert_usage(&last.turn[0], SONNET, [2, 12_932, 7_717, 3], 0.0321952);
}

#[test]
fn e34_model_change_a_user_frame_that_is_a_replay_gives_no_event() {
    let run = play(&scenario("model-change"));
    assert_eq!(frame("model-change", 15)["isReplay"], true);
    assert_eq!(kinds(run.of("frame:15")), NONE);

    let stored = run.stored();
    let turns: Vec<&str> = stored
        .iter()
        .filter(|event| kind(event) == "turn_started")
        .map(|event| event.turn_id.as_str())
        .collect();
    assert_eq!(turns, [turn_id(1), turn_id(2)]);
    assert!(
        stored
            .iter()
            .all(|event| kind(event) != "item_completed" || !completed(event).synthetic),
        "no message that the owner did not write"
    );
}

// ------------------------------------------------------------ the scenario `no-print`

#[test]
fn e34_no_print_works_with_no_answer_to_initialize() {
    let run = play(&scenario("no-print"));
    assert_eq!(kinds(&run.stored()), ONE_ANSWER);
    let session = body!(run.of("frame:2")[0], SessionStarted);
    assert_eq!((session.agent_version.as_str(), session.model.as_str()), ("2.1.322", HAIKU));
    assert_eq!(session.native_session_id, "f52bdc8f-f593-4d1a-b108-47975cdebc08");
    assert_eq!(completed(&run.of("frame:8")[0]).text, "ready");
    let end = run.of("frame:12");
    // A value of 0 in the frame is 0, not "not set".
    assert_usage(&body!(end[0], UsageUpdated).turn[0], HAIKU, [1_176, 20_217, 0, 18], 0.00032877);
    assert_eq!(body!(end[1], TurnCompleted).status(), pb::TurnStatus::Completed);
}

// ------------------------------------------------------------ property 1: stored and transient

#[test]
fn e34_an_event_is_stored_when_its_record_has_a_place_and_it_is_no_part_of_a_stream() {
    for name in SCENARIOS {
        let records = scenario(name);
        let run = play(&records);
        let mut stored = 0;
        for (record, (label, events)) in records.iter().zip(&run.per_record) {
            for event in events {
                let what = format!("{name} {label} {}", kind(event));
                assert_eq!(event.seq, 0, "{what}: the caller numbers the events");
                assert_eq!(event.ts_ms, record.ts_ms, "{what}");
                if is_stored(event) {
                    stored += 1;
                    assert!(record.at.is_some(), "{what}: a frame that is not journaled gives no stored event");
                    assert_eq!(event.raw_ref, record.at.map(pb::RecordRef::from), "{what}");
                } else {
                    // In the fixtures the transient events are the parts of items.
                    assert!(matches!(kind(event), "item_started" | "item_delta"), "{what} is transient");
                    let streamed = record.at.is_none() || label == "frame:7" || label == "frame:10";
                    assert!(streamed, "{what}: a transient event of a journaled record");
                }
            }
        }
        assert!(stored >= 15, "{name}: {stored} stored events");
    }
}

#[test]
fn e34_item_ids_of_stored_items_do_not_collide() {
    for name in SCENARIOS {
        let run = play(&scenario(name));
        // An item is completed one time, except a tool call: at its call and at its result.
        let mut seen: BTreeSet<(String, i32)> = BTreeSet::new();
        for event in run.stored() {
            if kind(&event) != "item_completed" {
                continue;
            }
            let item = completed(&event);
            assert!(!item.item_id.is_empty(), "{name}");
            assert!(
                seen.insert((item.item_id.clone(), item.status)),
                "{name}: {} is completed two times with the status {}",
                item.item_id,
                item.status
            );
        }
    }
}

// ------------------------------------------------------------ property 2: replay

#[test]
fn e34_the_journal_alone_gives_the_same_stored_events() {
    for name in SCENARIOS {
        let records = scenario(name);
        let live = play(&records).stored();
        let journaled: Vec<Rec> = records.iter().filter(|record| record.at.is_some()).cloned().collect();
        assert!(journaled.len() < records.len(), "{name} has stream frames");
        let replayed = play(&journaled);
        assert_eq!(replayed.stored(), live, "{name}");
        // And the same records give the same events a second time, the transient ones too.
        assert_eq!(play(&records).all(), play(&records).all(), "{name}");
    }
}

#[test]
fn e34_a_record_with_no_place_changes_no_state() {
    let mut checked = 0;
    for name in SCENARIOS {
        let mut decoder = Decoder::new();
        for record in scenario(name) {
            let before = decoder.state();
            decoder.push(record.source, record.ts_ms, &record.payload, record.at);
            if record.at.is_none() {
                checked += 1;
                assert_eq!(decoder.state(), before, "{name} {}", record.label);
            }
        }
    }
    assert!(checked > 80, "{checked} stream frames");
}

// ------------------------------------------------------------ property 3: the state

#[test]
fn e34_a_decoder_from_the_state_goes_on_as_the_one_that_gave_it() {
    for name in SCENARIOS {
        let records = scenario(name);
        let reference = play(&records);
        let mut decoder = Decoder::new();
        for boundary in 0..=records.len() {
            let state = decoder.state();
            assert_eq!(state, decoder.state(), "{name}: the state is the same text each time");
            let mut copy = Decoder::from_state(&state).unwrap_or_else(|error| panic!("{name} at {boundary}: {error}"));
            assert_eq!(copy.state(), state, "{name} at {boundary}: the state round trips");
            // The rest of the journal: the records with a place.
            let rest: Vec<Rec> = records[boundary..].iter().filter(|record| record.at.is_some()).cloned().collect();
            let wanted: Vec<pb::AgentEvent> = reference.per_record[boundary..]
                .iter()
                .flat_map(|(_, events)| stored_of(events))
                .collect();
            assert_eq!(
                play_into(&mut copy, &rest).stored(),
                wanted,
                "{name}: from the state before record {boundary}"
            );
            if let Some(record) = records.get(boundary) {
                decoder.push(record.source, record.ts_ms, &record.payload, record.at);
            }
        }
    }
}

#[test]
fn e34_the_state_names_its_version_and_another_version_is_refused() {
    let state = Decoder::new().state();
    let mut value = json_of(&state);
    assert_eq!(value["decoder_version"], DECODER_VERSION, "{state}");

    value["decoder_version"] = json!(DECODER_VERSION + 1);
    match Decoder::from_state(&value.to_string()) {
        Err(DecodeError::Version { found, known }) => assert_eq!((found, known), (DECODER_VERSION + 1, DECODER_VERSION)),
        other => panic!("expected Version, got {other:?}"),
    }
    for wrong in ["", "not json", "[1,2]", "42", "{\"decoder_version\":"] {
        assert!(matches!(Decoder::from_state(wrong), Err(DecodeError::State(_))), "{wrong:?}");
    }
}

// ------------------------------------------------------------ property 8: the state is small

#[test]
fn e34_the_state_stays_small_and_holds_no_text_of_the_chat() {
    // Parts of prompts, of answers, of the input and of the output of a tool, of the tool list.
    let content = [
        "Reply with the single word",
        "This picture is one flat color",
        "Use the Write tool",
        "Count from 1 to 400",
        "permission test",
        "File created successfully",
        "The person said no",
        "Not allowed: the Write",
        "Request interrupted by user",
        "local-command-stdout",
        "78\\n79",
        "deep-research",
        "AskUserQuestion",
    ];
    for name in SCENARIOS {
        let mut decoder = Decoder::new();
        for record in scenario(name) {
            decoder.push(record.source, record.ts_ms, &record.payload, record.at);
            let state = decoder.state();
            assert!(
                state.len() < 16 * 1024,
                "{name} after {}: the state has {} bytes",
                record.label,
                state.len()
            );
            assert!(json_of(&state).is_object());
            for text in content {
                assert!(!state.contains(text), "{name} after {}: the state holds {text:?}", record.label);
            }
        }
        // After the exit nothing is open.
        assert!(decoder.state().len() < 2 * 1024, "{name}: {}", decoder.state());
    }
}

// ------------------------------------------------------------ property 4: never a panic

fn assert_not_json(events: &[pb::AgentEvent], journaled: bool, what: &str) {
    assert_eq!(events.len(), 1, "{what}: one event");
    assert_eq!(body!(events[0], Raw).native_type, "not_json", "{what}");
    assert_eq!(is_stored(&events[0]), journaled, "{what}");
}

#[test]
fn e34_a_cut_line_of_any_length_is_one_raw_event() {
    let mut live = Live::in_a_turn();
    for name in SCENARIOS {
        let mut payloads: Vec<Vec<u8>> = lines(name, "frames").iter().map(|line| bytes(&line["json"])).collect();
        payloads.extend(
            lines(name, "sent")
                .iter()
                .map(|line| line["line"].as_str().expect("line").as_bytes().to_vec()),
        );
        for (index, payload) in payloads.iter().enumerate() {
            // Every cut of a short line. Of a long one: every cut of its start, then one in a thousand.
            let cuts: Vec<usize> = if payload.len() <= 2_000 {
                (0..payload.len()).collect()
            } else {
                (0..200).chain((200..payload.len()).step_by(997)).collect()
            };
            for cut in cuts {
                let journaled = cut % 2 == 0;
                let events = live.push(Source::Agent, &payload[..cut], journaled);
                assert_not_json(&events, journaled, &format!("{name} line {index} cut at {cut}"));
            }
        }
    }
    // The decoder still works after all of that.
    let events = live.agent(&frame("text", 9));
    assert_eq!(kinds(&events), ["item_completed", "usage_updated"]);
}

#[test]
fn e34_bytes_that_are_no_json_object_are_one_raw_event() {
    let mut live = Live::in_a_turn();
    let mut cases: Vec<(String, Vec<u8>)> = vec![
        ("an array".into(), b"[1,2,3]".to_vec()),
        ("an array of objects".into(), b"[{\"type\":\"result\"}]".to_vec()),
        ("a number".into(), b"42".to_vec()),
        ("a text".into(), b"\"type\"".to_vec()),
        ("null".into(), b"null".to_vec()),
        ("true".into(), b"true".to_vec()),
        ("nothing".into(), Vec::new()),
        ("spaces".into(), b"   ".to_vec()),
        ("two objects".into(), b"{\"type\":\"result\"}{\"type\":\"result\"}".to_vec()),
        (
            "bytes that are not UTF-8".into(),
            vec![b'{', b'"', 0xFF, 0xFE, b'"', b':', b'1', b'}'],
        ),
        ("a zero byte".into(), vec![0]),
        ("arrays nested deep".into(), "[".repeat(200_000).into_bytes()),
        (
            "objects nested deep".into(),
            format!("{}1{}", "{\"a\":".repeat(20_000), "}".repeat(20_000)).into_bytes(),
        ),
        (
            "a frame with a value nested deep".into(),
            format!(
                "{{\"type\":\"assistant\",\"message\":{}{}}}",
                "[".repeat(50_000),
                "]".repeat(50_000)
            )
            .into_bytes(),
        ),
    ];
    // Bytes from a fixed generator: the same ones in every run.
    let mut seed = 0x2545_F491_4F6C_DD1Du64;
    for case in 0..300 {
        let mut noise = Vec::new();
        for _ in 0..(case * 7 % 400) {
            seed ^= seed << 13;
            seed ^= seed >> 7;
            seed ^= seed << 17;
            noise.push((seed >> 24) as u8);
        }
        // A noise that starts as an object is still none.
        if case % 3 == 0 {
            noise.insert(0, b'{');
        }
        if serde_json::from_slice::<Value>(&noise)
            .map(|value| value.is_object())
            .unwrap_or(false)
        {
            continue;
        }
        cases.push((format!("noise {case}"), noise));
    }
    for (name, payload) in &cases {
        for source in [Source::Agent, Source::Sent, Source::Engine] {
            for journaled in [true, false] {
                let events = live.push(source, payload, journaled);
                assert_not_json(&events, journaled, &format!("{name} from {source:?}"));
            }
        }
    }
}

#[test]
fn e34_a_known_frame_with_values_of_a_wrong_type_does_not_panic() {
    // Each key of each kind of frame, replaced by a value of another type.
    let wrong = [
        json!(null),
        json!(7),
        json!("text"),
        json!([1, [2]]),
        json!({ "a": { "b": 1 } }),
        json!(-1.5e300),
    ];
    let mut frames: Vec<Value> = Vec::new();
    for (name, n) in [
        ("text", 1),
        ("text", 3),
        ("text", 5),
        ("text", 6),
        ("text", 7),
        ("text", 8),
        ("text", 9),
        ("text", 13),
        ("image", 7),
        ("allow", 20),
        ("allow", 22),
        ("interrupt", 30),
        ("model-change", 15),
    ] {
        frames.push(frame(name, n));
    }
    frames.push(json!({ "type": "control_cancel_request", "request_id": "r1" }));
    let mut live = Live::in_a_turn();
    let mut pushed = 0;
    for original in &frames {
        // Two levels of keys are enough to reach every value that the decoder reads.
        let top: Vec<String> = original.as_object().expect("a frame").keys().cloned().collect();
        for key in &top {
            for value in &wrong {
                let mut changed = original.clone();
                changed[key] = value.clone();
                live.agent(&changed);
                pushed += 1;
            }
            let inner: Vec<String> = original[key]
                .as_object()
                .map(|map| map.keys().cloned().collect())
                .unwrap_or_default();
            for inner_key in inner.iter().take(40) {
                for value in &wrong {
                    let mut changed = original.clone();
                    changed[key][inner_key] = value.clone();
                    live.agent(&changed);
                    pushed += 1;
                }
            }
        }
    }
    assert!(pushed > 1_000, "{pushed} frames were pushed");
    // Notes with wrong values too.
    for note in [
        json!({ "pitwall": "prompt", "prompt_id": 5, "blocks": "x" }),
        json!({ "pitwall": "turn" }),
        json!({ "pitwall": "turn", "turn_id": [], "blocks": { "type": "text" } }),
        json!({ "pitwall": "approval", "request_id": null, "outcome": 3, "by": [] }),
        json!({ "pitwall": "exit", "code": "zero", "signal": 9 }),
        json!({ "pitwall": "checkpoint", "n": -1, "kind": {} }),
        json!({ "pitwall": "restore", "n": 1e40, "saved_as": "x" }),
        json!({ "pitwall": "notice", "level": 5 }),
        json!({ "pitwall": "process", "pid": "x" }),
        json!({ "pitwall": 5 }),
    ] {
        live.note(bytes(&note));
    }
    // The decoder still gives a state that it can read.
    let state = live.decoder.state();
    Decoder::from_state(&state).expect("the state after odd frames");
}

// ------------------------------------------------------------ property 5: unknown frames

#[test]
fn e34_an_unknown_frame_is_one_raw_event_with_its_native_type() {
    let mut live = Live::in_a_turn();
    let cases = [
        (json!({ "type": "mystery_frame", "data": [1, 2] }), "mystery_frame"),
        (json!({ "type": "mystery_frame", "subtype": "odd" }), "mystery_frame/odd"),
        (json!({ "type": "system", "subtype": "mystery" }), "system/mystery"),
        (json!({ "type": "system" }), "system"),
        (
            json!({ "type": "control_request", "request_id": "r9", "request": { "subtype": "mcp_message" } }),
            "control_request/mcp_message",
        ),
        (json!({}), "unknown"),
        (json!({ "type": 5 }), "unknown"),
    ];
    for (payload, native_type) in &cases {
        let events = live.agent(payload);
        assert_eq!(kinds(&events), ["raw"], "{payload}");
        assert_eq!(body!(events[0], Raw).native_type, *native_type, "{payload}");
        assert!(is_stored(&events[0]), "{payload}: a raw event of a journaled record is stored");
        assert_eq!(events[0].item_id, "");
    }
    // Not journaled: the same event, transient.
    let events = live.push(Source::Agent, &bytes(&cases[0].0), false);
    assert_eq!(kinds(&events), ["raw"]);
    assert!(!is_stored(&events[0]));

    let events = live.note(bytes(&json!({ "pitwall": "mystery", "n": 1 })));
    assert_eq!(kinds(&events), ["raw"]);
    assert_eq!(body!(events[0], Raw).native_type, "pitwall/mystery");

    let events = live.sent(&json!({ "type": "mystery_line" }));
    assert_eq!(kinds(&events), ["raw"]);
    assert_eq!(body!(events[0], Raw).native_type, "mystery_line");
    // What the engine sends by the contract gives nothing.
    for known in [
        json!({ "type": "control_request", "request_id": "r1", "request": { "subtype": "initialize" } }),
        json!({ "type": "control_request", "request_id": "r2", "request": { "subtype": "set_model", "model": "opus" } }),
        json!({ "type": "control_request", "request_id": "r3", "request": { "subtype": "interrupt" } }),
        json!({ "type": "control_response", "response": { "subtype": "success", "request_id": "r4" } }),
        json!({ "type": "user", "message": { "role": "user", "content": [{ "type": "text", "text": "Go" }] } }),
    ] {
        assert_eq!(kinds(&live.sent(&known)), NONE, "{known}");
    }
}

#[test]
fn e34_unknown_keys_of_a_known_frame_are_ignored() {
    let mut plain = Live::in_a_turn();
    let mut extended = Live::in_a_turn();
    for n in [3, 5, 6, 7, 8, 9, 13] {
        let original = frame("text", n);
        let mut more = original.clone();
        more["a_key_of_next_year"] = json!({ "deep": [1, 2, { "x": null }] });
        if more["message"].is_object() {
            more["message"]["another_new_key"] = json!("value");
        }
        // The longer frame moves the place of the next record: compare all but the place.
        let no_place = |events: Vec<pb::AgentEvent>| -> Vec<pb::AgentEvent> {
            let zero = pb::RecordRef { segment: 0, offset: 0 };
            events
                .into_iter()
                .map(|event| pb::AgentEvent {
                    raw_ref: event.raw_ref.map(|_| zero),
                    ..event
                })
                .collect()
        };
        let events = no_place(extended.agent(&more));
        assert_eq!(events, no_place(plain.agent(&original)), "frame {n}");
        if [3, 5, 7, 8, 9, 13].contains(&n) {
            assert!(!events.is_empty(), "frame {n}");
        }
    }
}

// ------------------------------------------------------------ property 6: the exit

#[test]
fn e34_the_exit_note_expires_a_pending_approval_and_fails_the_open_turn() {
    let records = scenario_until("allow", "frame:20");
    let mut decoder = Decoder::new();
    play_into(&mut decoder, &records);
    let at = RecordRef { segment: 3, offset: 0 };
    let events = decoder.push(
        Source::Engine,
        BASE_MS + 9_000,
        &notes::exit(None, Some("SIGKILL"), "crashed"),
        Some(at),
    );
    assert!(events.iter().all(is_stored));
    assert_eq!(
        kinds(&events),
        [
            "approval_resolved",
            "item_completed",
            "turn_completed",
            "session_exited",
            "session_state"
        ]
    );
    let resolved = body!(events[0], ApprovalResolved);
    assert_eq!(
        (resolved.request_id.as_str(), resolved.outcome(), resolved.by()),
        (ALLOW_REQUEST, pb::ApprovalOutcome::Expired, pb::ApprovalBy::ProcessEnd)
    );
    assert_write_call(completed(&events[1]), ALLOW_TOOL, "allowed.txt", pb::ToolStatus::Cancelled);
    let end = body!(events[2], TurnCompleted);
    assert_eq!(
        (end.status(), end.error_category.as_str()),
        (pb::TurnStatus::Failed, "process_exit")
    );
    assert_eq!(events[2].turn_id, turn_id(1));
    let exited = body!(events[3], SessionExited);
    assert_eq!(
        (exited.code, exited.signal.as_str(), exited.reason.as_str()),
        (None, "SIGKILL", "crashed")
    );
    assert_eq!(state_of(&events[4]), pb::SessionState::Exited);

    // Nothing is open after it: a second exit closes nothing more.
    let again = decoder.push(Source::Engine, BASE_MS + 9_001, &notes::exit(Some(1), None, "stopped"), Some(at));
    assert_eq!(kinds(&again), ["session_exited", "session_state"]);
    assert!(again.iter().all(|event| event.turn_id.is_empty()));
    // An answer for a request that is not pending gives its event and nothing else.
    let late = notes::approval(ALLOW_REQUEST, pb::ApprovalOutcome::AllowOnce, pb::ApprovalBy::User);
    assert_eq!(
        kinds(&decoder.push(Source::Engine, BASE_MS + 9_002, &late, Some(at))),
        ["approval_resolved"]
    );
}

#[test]
fn e34_a_result_with_an_approval_still_pending_cancels_the_tool_call_and_the_approval() {
    let mut records = scenario_until("allow", "frame:20");
    let last = records.last().expect("records").clone();
    records.push(Rec {
        label: "result".into(),
        payload: bytes(&frame("allow", 31)),
        at: Some(RecordRef { segment: 2, offset: 0 }),
        ..last
    });
    let run = play(&records);
    let events = run.of("result");
    assert_eq!(
        kinds(events),
        [
            "item_completed",
            "approval_resolved",
            "usage_updated",
            "turn_completed",
            "session_state"
        ]
    );
    assert_write_call(completed(&events[0]), ALLOW_TOOL, "allowed.txt", pb::ToolStatus::Cancelled);
    let resolved = body!(events[1], ApprovalResolved);
    assert_eq!(
        (resolved.request_id.as_str(), resolved.outcome(), resolved.by()),
        (ALLOW_REQUEST, pb::ApprovalOutcome::Cancelled, pb::ApprovalBy::Agent)
    );
    assert_eq!(state_of(&events[4]), pb::SessionState::Idle);
    assert!(events.iter().all(|event| event.turn_id == turn_id(1)));
}

// ------------------------------------------------------------ property 7: sizes

#[test]
fn e34_a_tool_output_above_the_limit_is_cut_at_a_character_border() {
    let mut live = Live::in_a_turn();
    live.agent(&assistant(
        "u1",
        "msg_1",
        tool_use("toolu_1", "Bash", json!({ "command": "cat big" })),
    ));
    // Three bytes for each character: the limit falls inside one.
    let long = "€".repeat(TOOL_OUTPUT_EVENT_MAX_BYTES / 3 + 10_000);
    assert!(long.len() > TOOL_OUTPUT_EVENT_MAX_BYTES && !TOOL_OUTPUT_EVENT_MAX_BYTES.is_multiple_of(3));
    let events = live.agent(&tool_result("toolu_1", json!(long), false));
    let item = completed(&events[0]);
    assert!(item.output_cut);
    assert_eq!(
        item.output.len(),
        TOOL_OUTPUT_EVENT_MAX_BYTES / 3 * 3,
        "the last whole character below the limit"
    );
    assert!(long.starts_with(&item.output), "the start is kept");
    assert_eq!(item.status(), pb::ToolStatus::Completed);

    // Exactly the limit is not cut.
    live.agent(&assistant(
        "u2",
        "msg_2",
        tool_use("toolu_2", "Bash", json!({ "command": "cat fits" })),
    ));
    let fits = "x".repeat(TOOL_OUTPUT_EVENT_MAX_BYTES);
    let events = live.agent(&tool_result("toolu_2", json!(fits), false));
    let item = completed(&events[0]);
    assert!(!item.output_cut);
    assert_eq!(item.output.len(), TOOL_OUTPUT_EVENT_MAX_BYTES);
}

#[test]
fn e34_the_text_blocks_of_a_tool_result_are_joined_with_a_line_end() {
    let mut live = Live::in_a_turn();
    live.agent(&assistant(
        "u1",
        "msg_1",
        tool_use("toolu_1", "Read", json!({ "file_path": "/w/a.txt" })),
    ));
    let content = json!([
        { "type": "text", "text": "first" },
        { "type": "image", "source": { "type": "base64", "media_type": "image/png", "data": "AAAA" } },
        { "type": "text", "text": "second" },
    ]);
    let events = live.agent(&tool_result("toolu_1", content, false));
    let item = completed(&events[0]);
    assert_eq!(item.output, "first\nsecond");
    assert!(!item.output_cut);
}

#[test]
fn e34_a_tool_input_above_the_limit_is_replaced() {
    let mut live = Live::in_a_turn();
    let content = "y".repeat(TOOL_INPUT_EVENT_MAX_BYTES);
    let input = json!({ "file_path": "/w/big.txt", "content": content });
    let events = live.agent(&assistant("u1", "msg_1", tool_use("toolu_1", "Write", input.clone())));
    let item = completed(&events[0]);
    assert_eq!(item.input_json, "{\"cut\":true}");
    assert!(item.input_cut);
    assert_eq!(item.title, "big.txt", "the title comes from the whole input");

    let request = json!({
        "type": "control_request",
        "request_id": "r1",
        "request": { "subtype": "can_use_tool", "tool_name": "Write", "input": input, "tool_use_id": "toolu_1" },
    });
    let events = live.agent(&request);
    let asked = body!(events[0], ApprovalRequested);
    assert_eq!(asked.input_json, "{\"cut\":true}");
    assert!(asked.input_cut);
}

#[test]
fn e34_a_long_text_of_an_item_is_cut_and_marked() {
    let long = "€".repeat(ITEM_TEXT_EVENT_MAX_BYTES / 3 + 1_000);
    let kept = ITEM_TEXT_EVENT_MAX_BYTES / 3 * 3;
    assert_ne!(kept, ITEM_TEXT_EVENT_MAX_BYTES, "the limit falls inside a character");
    let fits = "x".repeat(ITEM_TEXT_EVENT_MAX_BYTES);

    let mut live = Live::in_a_turn();
    let events = live.agent(&assistant("u1", "msg_1", json!({ "type": "text", "text": long })));
    let item = completed(&events[0]);
    assert!(item.text_cut);
    assert_eq!(item.text.len(), kept);
    assert!(long.starts_with(&item.text), "the start is kept");

    let events = live.agent(&assistant(
        "u2",
        "msg_2",
        json!({ "type": "thinking", "thinking": long, "signature": "s" }),
    ));
    let item = completed(&events[0]);
    assert_eq!((item.kind(), item.text_cut, item.text.len()), (pb::ItemKind::Reasoning, true, kept));

    let events = live.agent(&assistant("u3", "msg_3", json!({ "type": "text", "text": fits })));
    let item = completed(&events[0]);
    assert_eq!((item.text_cut, item.text.len()), (false, ITEM_TEXT_EVENT_MAX_BYTES));

    // The message of the owner at the turn note: each text block by itself.
    let blocks = [text_block("short"), text_block(&long), picture_block()];
    let events = live.note(notes::turn(&turn_id(2), &prompt_id(2), &blocks));
    let item = completed(&events[2]);
    assert!(item.text_cut);
    assert_eq!(item.blocks.len(), 3);
    assert_eq!(item.blocks[0], text_block("short"));
    assert_eq!(item.blocks[1], text_block(&long[..kept]));
    assert_eq!(item.blocks[2], picture_block());
}

#[test]
fn e34_an_accepted_prompt_holds_a_preview() {
    let long = format!("{}€ and the rest of a long prompt", "a".repeat(PROMPT_PREVIEW_MAX_BYTES - 1));
    let mut live = Live::new();
    let events = live.note(notes::prompt(
        &prompt_id(1),
        &[text_block(&long), picture_block(), text_block("short")],
    ));
    assert_eq!(kinds(&events), ["prompt"]);
    let prompt = body!(events[0], Prompt);
    assert!(prompt.cut);
    // The limit falls inside the "€": the preview ends before it.
    assert_eq!(
        prompt.blocks,
        [
            text_block(&"a".repeat(PROMPT_PREVIEW_MAX_BYTES - 1)),
            picture_block(),
            text_block("short")
        ]
    );

    let exact = "b".repeat(PROMPT_PREVIEW_MAX_BYTES);
    let events = live.note(notes::prompt(&prompt_id(2), &[text_block(&exact)]));
    let prompt = body!(events[0], Prompt);
    assert!(!prompt.cut);
    assert_eq!(prompt.blocks, [text_block(&exact)]);
}

// ------------------------------------------------------------ items

#[test]
fn e34_the_kind_and_the_title_of_each_tool() {
    use pb::ToolKind::*;
    let long_command = "x".repeat(200);
    let long_accents = "é".repeat(100);
    let long_name = format!("/w/{}.txt", "n".repeat(200));
    let cases: Vec<(&str, Value, pb::ToolKind, String)> = vec![
        ("Read", json!({ "file_path": "/w/src/main.rs" }), Read, "main.rs".into()),
        ("Read", json!({ "file_path": long_name }), Read, "n".repeat(TOOL_TITLE_MAX)),
        ("NotebookRead", json!({ "notebook_path": "/w/a.ipynb" }), Read, "".into()),
        (
            "Write",
            json!({ "file_path": "/w/deep/er/new file.txt", "content": "c" }),
            Edit,
            "new file.txt".into(),
        ),
        (
            "Edit",
            json!({ "file_path": "top.md", "old_string": "a", "new_string": "b" }),
            Edit,
            "top.md".into(),
        ),
        ("MultiEdit", json!({ "file_path": "/w/x.rs", "edits": [] }), Edit, "x.rs".into()),
        ("NotebookEdit", json!({}), Edit, "".into()),
        ("Glob", json!({ "pattern": "**/*.rs" }), Search, "".into()),
        ("Grep", json!({ "pattern": "todo" }), Search, "".into()),
        ("ToolSearch", json!({ "query": "q" }), Search, "".into()),
        (
            "Bash",
            json!({ "command": "cargo test", "description": "Run the tests" }),
            Execute,
            "Run the tests".into(),
        ),
        ("Bash", json!({ "command": "ls -la\nrm -rf target" }), Execute, "ls -la".into()),
        ("Bash", json!({ "command": long_command }), Execute, "x".repeat(TOOL_TITLE_MAX)),
        ("Bash", json!({ "command": long_accents }), Execute, "é".repeat(TOOL_TITLE_MAX)),
        (
            "Bash",
            json!({ "command": "true", "description": long_accents }),
            Execute,
            "é".repeat(TOOL_TITLE_MAX),
        ),
        ("BashOutput", json!({ "bash_id": "1" }), Execute, "".into()),
        ("KillShell", json!({ "shell_id": "1" }), Execute, "".into()),
        ("WebFetch", json!({ "url": "https://example.com" }), Fetch, "".into()),
        ("WebSearch", json!({ "query": "q" }), Fetch, "".into()),
        ("Task", json!({ "prompt": "p" }), Agent, "".into()),
        ("Agent", json!({ "prompt": "p" }), Agent, "".into()),
        ("AskUserQuestion", json!({ "questions": [] }), Question, "".into()),
        ("ExitPlanMode", json!({ "plan": "p" }), PlanExit, "".into()),
        ("mcp__github__create_issue", json!({ "title": "t" }), Mcp, "".into()),
        (
            "CronCreate",
            json!({ "file_path": "/w/jobs/nightly.cron" }),
            Other,
            "nightly.cron".into(),
        ),
        ("read", json!({}), Other, "".into()),
    ];
    let mut live = Live::in_a_turn();
    for (index, (name, input, tool_kind, title)) in cases.iter().enumerate() {
        let id = format!("toolu_{index}");
        let events = live.agent(&assistant(
            &format!("u{index}"),
            &format!("msg_{index}"),
            tool_use(&id, name, input.clone()),
        ));
        assert_eq!(kinds(&events), ["item_completed", "usage_updated"], "{name}");
        let item = completed(&events[0]);
        assert_eq!(item.item_id, id);
        assert_eq!(item.name, *name);
        assert_eq!(item.tool_kind(), *tool_kind, "{name}");
        assert_eq!(item.title, *title, "{name} {input}");
        assert_eq!(item.status(), pb::ToolStatus::Running);
        assert_eq!(json_of(&item.input_json), *input, "{name}");
    }
}

#[test]
fn e34_the_index_of_an_item_is_the_count_of_frames_of_its_message_before_it() {
    let mut live = Live::in_a_turn();
    let thinking = live.agent(&assistant(
        "u1",
        "msg_A",
        json!({ "type": "thinking", "thinking": "Let me see.", "signature": "s" }),
    ));
    let tool = live.agent(&assistant(
        "u2",
        "msg_A",
        tool_use("toolu_1", "Read", json!({ "file_path": "/w/a" })),
    ));
    let text = live.agent(&assistant("u3", "msg_A", json!({ "type": "text", "text": "Here." })));
    let hidden = live.agent(&assistant("u4", "msg_B", json!({ "type": "redacted_thinking", "data": "opaque" })));

    // The context size comes with the first frame of a message only.
    assert_eq!(kinds(&thinking), ["item_completed", "usage_updated"]);
    assert_eq!(body!(thinking[1], UsageUpdated).context_used, Some(6));
    assert_eq!(kinds(&tool), ["item_completed"]);
    assert_eq!(kinds(&text), ["item_completed"]);
    assert_eq!(kinds(&hidden), ["item_completed", "usage_updated"]);

    let item = completed(&thinking[0]);
    assert_eq!((item.item_id.as_str(), item.kind()), ("msg_A/0", pb::ItemKind::Reasoning));
    assert_eq!((item.text.as_str(), item.redacted), ("Let me see.", false));
    assert_eq!(completed(&tool[0]).item_id, "toolu_1");
    let item = completed(&text[0]);
    assert_eq!((item.item_id.as_str(), item.text.as_str()), ("msg_A/2", "Here."));
    let item = completed(&hidden[0]);
    assert_eq!((item.item_id.as_str(), item.kind()), ("msg_B/0", pb::ItemKind::Reasoning));
    assert_eq!((item.text.as_str(), item.redacted), ("", true));

    // The count is of the turn: in the next turn the same message ID starts at 0 again.
    live.agent(&result_with(json!({})));
    live.next_turn(2);
    let again = live.agent(&assistant("u5", "msg_A", json!({ "type": "text", "text": "Again." })));
    assert_eq!(completed(&again[0]).item_id, "msg_A/0");
}

#[test]
fn e34_a_tool_call_of_a_sub_agent_names_its_parent() {
    let mut live = Live::in_a_turn();
    let mut inner = assistant("u1", "msg_1", tool_use("toolu_child", "Read", json!({ "file_path": "/w/a" })));
    inner["parent_tool_use_id"] = json!("toolu_parent");
    let events = live.agent(&inner);
    assert_eq!(completed(&events[0]).parent_item_id, "toolu_parent");
    let done = live.agent(&tool_result("toolu_child", json!("ok"), false));
    assert_eq!(completed(&done[0]).parent_item_id, "toolu_parent", "the result keeps it");
}

#[test]
fn e34_a_message_of_the_model_synthetic_is_a_notice_and_no_item() {
    let mut live = Live::in_a_turn();
    let mut made_up = frame("text", 9);
    made_up["message"]["model"] = json!("<synthetic>");
    made_up["message"]["content"] = json!([{ "type": "text", "text": "API Error: the service is busy" }]);
    let events = live.agent(&made_up);
    assert!(!kinds(&events).contains(&"item_completed"), "{:?}", kinds(&events));
    let notice = events.iter().find(|event| kind(event) == "notice").expect("a notice");
    let body = body!(notice, Notice);
    assert_eq!(
        (body.level(), body.text.as_str()),
        (pb::NoticeLevel::Info, "API Error: the service is busy")
    );
    assert!(is_stored(notice));
}

#[test]
fn e34_a_user_frame_of_the_agent_with_a_text_or_a_list_is_a_synthetic_message() {
    let mut live = Live::in_a_turn();
    let as_text = json!({
        "type": "user",
        "uuid": "0c0c0c0c-0000-4000-8000-000000000001",
        "message": { "role": "user", "content": "A text that the agent wrote to itself" },
    });
    let events = live.agent(&as_text);
    assert_eq!(kinds(&events), ["item_completed"]);
    let item = completed(&events[0]);
    assert_eq!(item.item_id, "0c0c0c0c-0000-4000-8000-000000000001");
    assert_eq!((item.kind(), item.synthetic), (pb::ItemKind::UserMessage, true));
    assert_eq!(item.blocks, [text_block("A text that the agent wrote to itself")]);

    let as_list = json!({
        "type": "user",
        "uuid": "0c0c0c0c-0000-4000-8000-000000000002",
        "message": { "role": "user", "content": [{ "type": "text", "text": "one" }, { "type": "text", "text": "two" }] },
    });
    let item_events = live.agent(&as_list);
    assert_eq!(completed(&item_events[0]).blocks, [text_block("one"), text_block("two")]);

    let mut replay = as_text.clone();
    replay["isReplay"] = json!(true);
    assert_eq!(kinds(&live.agent(&replay)), NONE);
}

// ------------------------------------------------------------ turns

#[test]
fn e34_an_agent_that_begins_by_itself_opens_an_auto_turn() {
    let mut live = Live::new();
    live.note(notes::process(4242, "2.1.322", true, "a"));
    // Frames that are no `assistant` and no `result` open no turn.
    let events = live.agent(&frame("text", 3));
    assert_eq!(kinds(&events), ["session_started"]);
    assert_eq!(events[0].turn_id, "");
    assert_eq!(kinds(&live.agent(&frame("text", 5))), ["ratelimit_updated"]);
    let events = live.agent(&frame("text", 7));
    assert_eq!(kinds(&events), ["item_started"], "a record with no place opens no turn");
    assert_eq!(events[0].turn_id, "");

    let events = live.agent(&frame("text", 9));
    assert_eq!(kinds(&events), ["turn_started", "item_completed", "usage_updated"]);
    let auto = "auto-f961f752-3a7e-4676-9efe-8788a197f8c1";
    assert_eq!(body!(events[0], TurnStarted).prompt_id, "");
    assert!(events.iter().all(|event| event.turn_id == auto && is_stored(event)));

    let end = live.agent(&frame("text", 13));
    assert_eq!(kinds(&end), ["usage_updated", "turn_completed", "session_state"]);
    assert!(end.iter().all(|event| event.turn_id == auto));

    // A result with no open turn opens one too.
    let alone = live.agent(&frame("text", 13));
    assert_eq!(kinds(&alone), ["turn_started", "usage_updated", "turn_completed", "session_state"]);
    assert!(
        alone
            .iter()
            .all(|event| event.turn_id == "auto-a321758b-c0a0-44c1-897c-9fca66e98b24")
    );

    // A frame with no uuid: the time of its record.
    let mut bare = frame("text", 9);
    bare.as_object_mut().expect("a frame").remove("uuid");
    let events = live.agent(&bare);
    assert_eq!(kinds(&events)[0], "turn_started");
    assert_eq!(events[0].turn_id, format!("auto-{}", live.ts_ms));
}

#[test]
fn e34_the_status_of_a_turn_comes_from_the_result() {
    let with = |subtype: &str, terminal_reason: Option<&str>| {
        let mut result = frame("text", 13);
        result["subtype"] = json!(subtype);
        result["is_error"] = json!(subtype != "success");
        result["errors"] = json!(["first cause", "second cause"]);
        match terminal_reason {
            Some(reason) => result["terminal_reason"] = json!(reason),
            None => {
                result.as_object_mut().expect("a frame").remove("terminal_reason");
            }
        }
        result
    };
    let end_of = |live: &mut Live, result: &Value| {
        let events = live.agent(result);
        let end = events.iter().find(|event| kind(event) == "turn_completed").expect("turn_completed");
        let end = body!(end, TurnCompleted);
        (end.status(), end.error_category.clone(), end.error_message.clone())
    };
    let failed = (pb::TurnStatus::Failed, "agent", "first cause\nsecond cause");
    let cases = [
        (with("success", Some("completed")), (pb::TurnStatus::Completed, "", "")),
        (with("error_max_turns", Some("max_turns")), (pb::TurnStatus::MaxTurns, "", "")),
        (
            with("error_during_execution", Some("aborted_streaming")),
            (pb::TurnStatus::Interrupted, "", ""),
        ),
        (
            with("error_during_execution", Some("aborted_tools")),
            (pb::TurnStatus::Interrupted, "", ""),
        ),
        (
            with("error_during_execution", Some("aborted_in_a_new_way")),
            (pb::TurnStatus::Interrupted, "", ""),
        ),
        (with("error_during_execution", Some("model_error")), failed),
        (with("error_during_execution", None), failed),
        (with("error_of_next_year", Some("aborted_streaming")), failed),
        (with("error_of_next_year", None), failed),
    ];
    for (result, (status, category, message)) in &cases {
        let mut live = Live::in_a_turn();
        assert_eq!(
            end_of(&mut live, result),
            (*status, category.to_string(), message.to_string()),
            "{} {}",
            result["subtype"],
            result["terminal_reason"]
        );
    }

    // After an interrupt that the engine sent in this turn, an error is an interrupt.
    let interrupt = json!({ "type": "control_request", "request_id": "req-9", "request": { "subtype": "interrupt" } });
    let mut live = Live::in_a_turn();
    assert_eq!(kinds(&live.sent(&interrupt)), NONE);
    assert_eq!(
        end_of(&mut live, &with("error_during_execution", None)).0,
        pb::TurnStatus::Interrupted
    );
    // It is remembered until that result only.
    live.next_turn(2);
    assert_eq!(end_of(&mut live, &with("error_during_execution", None)).0, pb::TurnStatus::Failed);
    // And a turn that completes after an interrupt is completed.
    let mut live = Live::in_a_turn();
    live.sent(&interrupt);
    assert_eq!(end_of(&mut live, &with("success", Some("completed"))).0, pb::TurnStatus::Completed);
}

#[test]
fn e34_a_tool_call_that_is_open_at_the_result_is_cancelled_first() {
    let mut live = Live::in_a_turn();
    live.agent(&assistant(
        "u1",
        "msg_1",
        tool_use("toolu_1", "Bash", json!({ "command": "sleep 100" })),
    ));
    live.agent(&assistant(
        "u2",
        "msg_1",
        tool_use("toolu_2", "Read", json!({ "file_path": "/w/a" })),
    ));
    live.agent(&tool_result("toolu_2", json!("done"), false));
    let events = live.agent(&frame("interrupt", 34));
    assert_eq!(
        kinds(&events),
        ["item_completed", "usage_updated", "turn_completed", "session_state"]
    );
    let item = completed(&events[0]);
    assert_eq!(
        (item.item_id.as_str(), item.name.as_str(), item.status()),
        ("toolu_1", "Bash", pb::ToolStatus::Cancelled)
    );
    assert_eq!(body!(events[2], TurnCompleted).status(), pb::TurnStatus::Interrupted);
}

// ------------------------------------------------------------ usage

#[test]
fn e34_the_usage_counts_from_zero_after_each_process_note() {
    let mut live = Live::in_a_turn();
    let first = live.agent(&result_with(json!({ HAIKU: totals(100, 10, 1_000, 50, 0.5) })));
    assert_usage(&body!(first[0], UsageUpdated).turn[0], HAIKU, [100, 1_000, 50, 10], 0.5);

    // The same process: the difference.
    live.next_turn(2);
    let second = live.agent(&result_with(json!({ HAIKU: totals(130, 15, 1_000, 60, 0.75) })));
    assert_usage(&body!(second[0], UsageUpdated).turn[0], HAIKU, [30, 0, 10, 5], 0.25);

    // A new process: its first result counts from zero, also when its totals are higher.
    live.note(notes::exit(Some(0), None, "idle"));
    assert_eq!(kinds(&live.note(notes::process(4343, "2.1.322", true, "a"))), ["session_state"]);
    live.next_turn(3);
    let third = live.agent(&result_with(json!({ HAIKU: totals(500, 20, 3_000, 70, 2.0) })));
    assert_usage(&body!(third[0], UsageUpdated).turn[0], HAIKU, [500, 3_000, 70, 20], 2.0);
}

#[test]
fn e34_a_count_that_went_back_is_taken_as_it_is() {
    let mut live = Live::in_a_turn();
    live.agent(&result_with(
        json!({ HAIKU: totals(100, 10, 1_000, 50, 0.5), SONNET: totals(7, 7, 7, 7, 0.07) }),
    ));
    live.next_turn(2);
    // The agent started the count of one model again. The other model goes on.
    let events = live.agent(&result_with(
        json!({ HAIKU: totals(40, 4, 400, 20, 0.2), SONNET: totals(9, 8, 7, 7, 0.09) }),
    ));
    let usage = body!(events[0], UsageUpdated);
    assert_eq!(usage.turn.len(), 2, "in the order of the names: {:?}", usage.turn);
    assert_usage(&usage.turn[0], HAIKU, [40, 400, 20, 4], 0.2);
    assert_usage(&usage.turn[1], SONNET, [2, 0, 0, 1], 0.02);
}

#[test]
fn e34_an_amount_that_the_frame_does_not_hold_is_not_set() {
    let mut live = Live::in_a_turn();
    let events = live.agent(&result_with(json!({ HAIKU: { "inputTokens": 5, "outputTokens": 0 } })));
    let usage = body!(events[0], UsageUpdated);
    assert_eq!(usage.turn.len(), 1);
    let entry = &usage.turn[0];
    assert_eq!((entry.input_new, entry.output), (Some(5), Some(0)));
    assert_eq!((entry.cache_read, entry.cache_write, entry.reasoning), (None, None, None));
    assert_eq!((entry.cost_reported_usd, entry.context_window), (None, None));
    let end = body!(events[1], TurnCompleted);
    assert_eq!((end.duration_ms, end.num_turns), (Some(1_000), Some(1)));

    // A result with no usage at all: an event with no entry, and no number in turn_completed.
    live.next_turn(2);
    let events = live.agent(&json!({ "type": "result", "subtype": "success" }));
    assert_eq!(kinds(&events), ["usage_updated", "turn_completed", "session_state"]);
    assert_eq!(body!(events[0], UsageUpdated).turn, []);
    let end = body!(events[1], TurnCompleted);
    assert_eq!(
        (end.status(), end.duration_ms, end.num_turns),
        (pb::TurnStatus::Completed, None, None)
    );
}

// ------------------------------------------------------------ notes

#[test]
fn e34_the_notes_cancel_checkpoint_restore_and_notice() {
    let mut live = Live::new();
    live.note(notes::process(4242, "2.1.322", false, "a"));
    live.note(notes::prompt(&prompt_id(1), &[text_block("One")]));

    let events = live.note(notes::cancel(&prompt_id(1)));
    assert_eq!(kinds(&events), ["prompt"]);
    let prompt = body!(events[0], Prompt);
    assert_eq!(
        (prompt.prompt_id.as_str(), prompt.state()),
        (prompt_id(1).as_str(), pb::PromptState::Cancelled)
    );
    assert!(is_stored(&events[0]));

    let events = live.note(notes::checkpoint(7, pb::CheckpointKind::BeforePrompt, &turn_id(1)));
    assert_eq!(kinds(&events), ["checkpoint"]);
    let checkpoint = body!(events[0], Checkpoint);
    assert_eq!(
        (checkpoint.n, checkpoint.kind(), checkpoint.restored, checkpoint.saved_as),
        (7, pb::CheckpointKind::BeforePrompt, false, 0)
    );
    let events = live.note(notes::checkpoint(8, pb::CheckpointKind::TurnEnd, ""));
    assert_eq!(body!(events[0], Checkpoint).kind(), pb::CheckpointKind::TurnEnd);

    let events = live.note(notes::restore(7, 9));
    assert_eq!(kinds(&events), ["checkpoint"]);
    let checkpoint = body!(events[0], Checkpoint);
    assert_eq!((checkpoint.n, checkpoint.restored, checkpoint.saved_as), (7, true, 9));

    let events = live.note(notes::notice(
        pb::NoticeLevel::Error,
        "The agent did not start: no program `claude`",
    ));
    assert_eq!(kinds(&events), ["notice"]);
    let notice = body!(events[0], Notice);
    assert_eq!(
        (notice.level(), notice.text.as_str()),
        (pb::NoticeLevel::Error, "The agent did not start: no program `claude`")
    );
    let events = live.note(notes::notice(pb::NoticeLevel::Warning, "The checkpoint failed"));
    assert_eq!(body!(events[0], Notice).level(), pb::NoticeLevel::Warning);
    assert!(is_stored(&events[0]));
}

#[test]
fn e34_two_approvals_wait_and_the_state_is_running_after_the_last_answer() {
    let mut live = Live::in_a_turn();
    for (tool, request) in [("toolu_1", "r1"), ("toolu_2", "r2")] {
        live.agent(&assistant(
            tool,
            "msg_1",
            tool_use(tool, "Write", json!({ "file_path": "/w/a.txt", "content": "c" })),
        ));
        let events = live.agent(&json!({
            "type": "control_request",
            "request_id": request,
            "request": { "subtype": "can_use_tool", "tool_name": "Write", "input": {}, "tool_use_id": tool },
        }));
        assert_eq!(kinds(&events), ["approval_requested", "item_updated", "session_state"]);
    }
    let first = live.note(notes::approval("r1", pb::ApprovalOutcome::AllowOnce, pb::ApprovalBy::User));
    assert_eq!(kinds(&first), ["approval_resolved", "item_updated"], "another approval still waits");
    assert_eq!(updated(&first[1]).item_id, "toolu_1");
    let second = live.note(notes::approval("r2", pb::ApprovalOutcome::Deny, pb::ApprovalBy::User));
    assert_eq!(kinds(&second), ["approval_resolved", "session_state"]);
    assert_eq!(state_of(&second[1]), pb::SessionState::Running);
}

// ------------------------------------------------------------ sizes (5.6)

/// The size of an event on the wire, with the largest number that the
/// engine can give it.
fn wire_size(event: &pb::AgentEvent) -> usize {
    use prost::Message;
    let event = pb::AgentEvent {
        seq: u64::MAX,
        ..event.clone()
    };
    pb::SessionEvent {
        handle: u32::MAX,
        event: Some(event),
    }
    .encoded_len()
}

/// Frames and notes that an agent with a fault, or a hostile one, could
/// print: every field that the decoder takes is far too long, and every
/// list far too many.
fn hostile_records() -> Vec<(&'static str, Source, Value)> {
    let huge = "é".repeat(1024 * 1024);
    let long = "x".repeat(300_000);
    let many: Vec<Value> = (0..100_000).map(|n| json!(format!("mcp__server__tool_number_{n:06}"))).collect();
    let names: Vec<Value> = (0..2_000).map(|_| json!(huge[..2_000].to_string())).collect();
    let mut windows = serde_json::Map::new();
    let mut models = serde_json::Map::new();
    for n in 0..50_000 {
        windows.insert(
            format!("window_{n}_{}", &long[..200]),
            json!({ "utilization": 0.5, "resetsAt": 1, "status": long[..200] }),
        );
        models.insert(
            format!("model_{n}_{}", &long[..200]),
            json!({ "inputTokens": n, "outputTokens": n, "cacheReadInputTokens": n, "cacheCreationInputTokens": n, "costUSD": 0.5, "contextWindow": 1 }),
        );
    }
    let attachment = json!({ "type": "attachment", "path": huge, "media_type": huge });
    vec![
        (
            "a notice of the engine",
            Source::Engine,
            json!({ "pitwall": "notice", "level": "error", "text": huge }),
        ),
        (
            "a prompt with long names",
            Source::Engine,
            json!({ "pitwall": "prompt", "prompt_id": huge, "blocks": [attachment, { "type": "text", "text": huge }] }),
        ),
        (
            "a turn with long names",
            Source::Engine,
            json!({ "pitwall": "turn", "turn_id": huge, "prompt_id": huge, "blocks": [attachment, { "type": "text", "text": huge }] }),
        ),
        (
            "an error answer",
            Source::Agent,
            json!({ "type": "control_response", "response": { "subtype": "error", "request_id": huge, "error": huge } }),
        ),
        (
            "an approval",
            Source::Agent,
            json!({ "type": "control_request", "request_id": huge, "request": {
                "subtype": "can_use_tool", "tool_name": huge, "display_name": huge, "description": huge,
                "tool_use_id": huge, "input": { "command": long },
            } }),
        ),
        (
            "an approval that is taken back",
            Source::Agent,
            json!({ "type": "control_cancel_request", "request_id": huge }),
        ),
        (
            "a frame of an unknown kind",
            Source::Agent,
            json!({ "type": huge, "subtype": huge }),
        ),
        (
            "a system frame of an unknown kind",
            Source::Agent,
            json!({ "type": "system", "subtype": huge }),
        ),
        ("a note of an unknown kind", Source::Engine, json!({ "pitwall": huge })),
        (
            "init with long lists",
            Source::Agent,
            json!({ "type": "system", "subtype": "init", "session_id": huge, "claude_code_version": huge, "model": huge,
                "permissionMode": huge, "tools": many, "slash_commands": many, "capabilities": many }),
        ),
        (
            "init with long names",
            Source::Agent,
            json!({ "type": "system", "subtype": "init", "session_id": "s", "tools": names, "slash_commands": names, "capabilities": names }),
        ),
        (
            "the start of a streaming tool call",
            Source::Agent,
            json!({ "type": "stream_event", "event": { "type": "message_start", "message": { "id": huge } } }),
        ),
        (
            "a streaming block",
            Source::Agent,
            json!({ "type": "stream_event", "event": { "type": "content_block_start", "index": 0,
                "content_block": { "type": "tool_use", "id": huge, "name": huge, "input": {} } } }),
        ),
        (
            "a streaming piece",
            Source::Agent,
            json!({ "type": "stream_event", "event": { "type": "content_block_delta", "index": 0,
                "delta": { "type": "input_json_delta", "partial_json": huge } } }),
        ),
        (
            "a streaming text",
            Source::Agent,
            json!({ "type": "stream_event", "event": { "type": "content_block_start", "index": 1, "content_block": { "type": "text", "text": "" } } }),
        ),
        (
            "a streaming text piece",
            Source::Agent,
            json!({ "type": "stream_event", "event": { "type": "content_block_delta", "index": 1, "delta": { "type": "text_delta", "text": huge } } }),
        ),
        (
            "a text",
            Source::Agent,
            json!({ "type": "assistant", "uuid": huge, "parent_tool_use_id": huge,
                "message": { "id": huge, "model": huge, "content": [{ "type": "text", "text": huge }], "usage": { "input_tokens": 1 } } }),
        ),
        (
            "a tool call",
            Source::Agent,
            json!({ "type": "assistant", "uuid": "u", "parent_tool_use_id": huge,
                "message": { "id": "m", "model": huge, "content": [{ "type": "tool_use", "id": huge, "name": huge,
                    "input": { "description": huge, "command": huge } }] } }),
        ),
        (
            "a tool result",
            Source::Agent,
            json!({ "type": "user", "message": { "content": [{ "type": "tool_result", "tool_use_id": huge, "content": huge }] } }),
        ),
        (
            "a message of the agent itself",
            Source::Agent,
            json!({ "type": "assistant", "uuid": "u", "message": { "id": "m", "model": "<synthetic>", "content": [{ "type": "text", "text": huge }] } }),
        ),
        (
            "a user message with many long blocks",
            Source::Agent,
            json!({ "type": "user", "uuid": huge, "message": { "content": (0..20).map(|_| json!({ "type": "text", "text": long })).collect::<Vec<_>>() } }),
        ),
        (
            "a user message with very many blocks",
            Source::Agent,
            json!({ "type": "user", "uuid": "u", "message": { "content": (0..300_000).map(|_| json!({ "type": "text", "text": "" })).collect::<Vec<_>>() } }),
        ),
        (
            "a user message of one text",
            Source::Agent,
            json!({ "type": "user", "uuid": "u", "message": { "content": huge } }),
        ),
        (
            "a limit frame with many windows",
            Source::Agent,
            json!({ "type": "rate_limit_event", "rate_limit_info": { "unifiedWindows": windows } }),
        ),
        (
            "a limit frame with long names",
            Source::Agent,
            json!({ "type": "rate_limit_event", "rate_limit_info": { "rateLimitType": huge, "status": huge, "resetsAt": 1 } }),
        ),
        (
            "a result that failed",
            Source::Agent,
            json!({ "type": "result", "subtype": "error_during_execution", "uuid": huge, "errors": [huge, huge, huge], "modelUsage": models }),
        ),
        (
            "the end of the process",
            Source::Engine,
            json!({ "pitwall": "exit", "code": 1, "signal": huge, "reason": huge }),
        ),
    ]
}

#[test]
fn e34_every_event_of_every_fixture_and_of_hostile_frames_fits_in_a_session_event() {
    use pitwall_core::limits::SESSION_EVENT_MAX_BYTES;
    const { assert!(SESSION_EVENT_MAX_BYTES < pitwall_protocol::frame::MAX_MESSAGE_FRAME) };
    let mut largest = 0;
    let mut count = 0;
    for name in ["text", "allow", "deny", "image", "interrupt", "model-change", "no-print"] {
        for event in play(&scenario(name)).all() {
            largest = largest.max(wire_size(&event));
            count += 1;
        }
    }
    assert!(count > 100, "the fixtures were read: {count}");
    assert!(largest <= SESSION_EVENT_MAX_BYTES, "an event of a fixture has {largest} bytes");

    // Outside a turn and in one, journaled and not: the same limit.
    let mut too_large = Vec::new();
    let records: Vec<(&str, Source, bool, Vec<u8>)> = hostile_records()
        .into_iter()
        .map(|(what, source, record)| (what, source, record["type"] == "stream_event", bytes(&record)))
        .collect();
    for in_turn in [false, true] {
        for journaled in [true, false] {
            let mut live = if in_turn { Live::in_a_turn() } else { Live::new() };
            for (what, source, streamed, record) in &records {
                let stored = journaled && !streamed;
                for event in live.push(*source, record, stored) {
                    let size = wire_size(&event);
                    if size > SESSION_EVENT_MAX_BYTES {
                        too_large.push(format!("{what}: {} of {size} bytes", kind(&event)));
                    }
                }
            }
            // The state of the decoder is still read back.
            Decoder::from_state(&live.decoder.state()).expect("the state");
        }
    }
    too_large.sort();
    too_large.dedup();
    assert!(
        too_large.is_empty(),
        "events above SESSION_EVENT_MAX_BYTES:\n{}",
        too_large.join("\n")
    );
}

#[test]
fn e34_what_a_frame_fills_is_cut_at_the_limits_of_an_event() {
    use pitwall_core::limits::{EVENT_LIST_MAX, EVENT_NAME_MAX_BYTES, EVENT_TEXT_MAX_BYTES, ITEM_BLOCKS_EVENT_MAX_BYTES, TOOL_TITLE_MAX};
    let mut live = Live::in_a_turn();
    let long = "é".repeat(200_000);

    // A notice, from a note and from a frame: the start is kept.
    let events = live.note(notes::notice(pb::NoticeLevel::Error, &long));
    let Some(Body::Notice(notice)) = &events[0].body else {
        panic!("not a notice");
    };
    assert_eq!(notice.text.len(), EVENT_TEXT_MAX_BYTES);
    assert!(long.starts_with(&notice.text));
    // A short one is as it was.
    let events = live.note(notes::notice(pb::NoticeLevel::Info, "short"));
    assert!(matches!(&events[0].body, Some(Body::Notice(notice)) if notice.text == "short"));

    // An approval: the names, the title and the description.
    let events = live.agent(&json!({ "type": "control_request", "request_id": "req-1", "request": {
        "subtype": "can_use_tool", "tool_name": long, "display_name": long, "description": long,
        "tool_use_id": "tool-1", "input": {},
    } }));
    let Some(Body::ApprovalRequested(requested)) = &events[0].body else {
        panic!("not an approval");
    };
    assert_eq!(requested.request_id, "req-1");
    assert!(requested.tool_name.len() <= EVENT_NAME_MAX_BYTES && long.starts_with(&requested.tool_name));
    assert_eq!(requested.title.chars().count(), TOOL_TITLE_MAX);
    assert_eq!(requested.description.len(), EVENT_TEXT_MAX_BYTES);

    // The lists of `init`: the first entries.
    let tools: Vec<String> = (0..EVENT_LIST_MAX + 10).map(|n| format!("tool-{n}")).collect();
    let events =
        live.agent(&json!({ "type": "system", "subtype": "init", "session_id": "s-1", "tools": tools, "slash_commands": ["a", "b"] }));
    let Some(Body::SessionStarted(started)) = &events[0].body else {
        panic!("not session_started");
    };
    assert_eq!(started.tools, tools[..EVENT_LIST_MAX]);
    assert_eq!(started.commands, ["a", "b"]);

    // A message of the agent's own with many blocks: the blocks share one
    // total, and the rest is left out.
    let block = "b".repeat(ITEM_BLOCKS_EVENT_MAX_BYTES / 2 + 10);
    let events = live.agent(&json!({ "type": "user", "uuid": "u-1", "message": { "content": [
        { "type": "text", "text": block }, { "type": "text", "text": block }, { "type": "text", "text": "last" },
    ] } }));
    let item = completed(&events[0]);
    let sizes: Vec<usize> = item
        .blocks
        .iter()
        .map(|block| match &block.block {
            Some(pb::prompt_block::Block::Text(text)) => text.len(),
            _ => panic!("not a text"),
        })
        .collect();
    assert_eq!(sizes, [block.len(), ITEM_BLOCKS_EVENT_MAX_BYTES - block.len()]);
    assert!(item.text_cut);

    // The message of a turn that failed.
    let events = live.agent(&json!({ "type": "result", "subtype": "error_during_execution", "errors": [long, long] }));
    let failed = events
        .iter()
        .find_map(|event| match &event.body {
            Some(Body::TurnCompleted(completed)) => Some(completed),
            _ => None,
        })
        .expect("turn_completed");
    assert_eq!(failed.error_message.len(), EVENT_TEXT_MAX_BYTES);

    // The native type of a frame that the decoder has no rule for.
    let events = live.agent(&json!({ "type": long }));
    assert!(
        matches!(&events[0].body, Some(Body::Raw(raw)) if raw.native_type.len() <= EVENT_NAME_MAX_BYTES && long.starts_with(&raw.native_type))
    );
}
