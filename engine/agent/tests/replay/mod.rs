//! Shared by the acceptance tests of cards E51 and E52: a recording of
//! `tests/fixtures/codex-stream/` or `tests/fixtures/opencode-acp/` played as
//! the session manager plays a chat (CONTRACTS-5.md 4.1, 4.2).
//!
//! The records, in the order of their time (a frame first at the same
//! time: the recorder wrote only after it had read): the note `process` at
//! the start of each process of the recording (the note `exit`, code 0,
//! before the second one), every line that the agent printed (source 1)
//! and every line that the recorder sent (source 2), with the notes
//! `prompt` and `turn` before each `turn/start` or `session/prompt`, the
//! note `approval` before each answer to an approval request, and the note
//! `exit` at the end. A line that `journaled` keeps out has no place.
//!
//! Nothing here calls the code of a card: the request ID of an approval is
//! made here from its rule (4.4 rule 4).
#![allow(dead_code)]

use std::collections::HashMap;

use bastion_agent::decode::{AgentKind, AnyDecoder, journaled};
use bastion_agent::journal::{RecordRef, Source};
use bastion_agent::notes;
use bastion_core::limits::JOURNAL_RECORD_HEAD;
use bastion_protocol::pb;
use bastion_protocol::pb::agent_event::Body;
use serde_json::Value;

pub const BASE_MS: u64 = 1_794_000_000_000;

const FIXTURES: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/fixtures");

#[derive(Debug, Clone)]
pub struct Rec {
    /// `note:process:<p>`, `note:prompt:<k>`, `note:turn:<k>`,
    /// `note:approval:<k>`, `note:exit:<p>`, `sent:<p>:<step>`, `frame:<p>:<n>`.
    pub label: String,
    pub source: Source,
    pub ts_ms: u64,
    pub payload: Vec<u8>,
    pub at: Option<RecordRef>,
}

pub fn prompt_id(number: usize) -> String {
    format!("00000000-0000-4000-8000-{number:012}")
}

pub fn turn_id(number: usize) -> String {
    format!("10000000-0000-4000-8000-{number:012}")
}

fn set_of(kind: AgentKind) -> &'static str {
    match kind {
        AgentKind::Codex => "codex-stream",
        AgentKind::Acp => "opencode-acp",
        AgentKind::Claude => panic!("not a recording of part 5"),
    }
}

pub fn lines(kind: AgentKind, scenario: &str, file: &str) -> Vec<Value> {
    let path = format!("{FIXTURES}/{}/{scenario}.{file}.jsonl", set_of(kind));
    std::fs::read_to_string(&path)
        .unwrap_or_else(|error| panic!("{path}: {error}"))
        .lines()
        .map(|line| serde_json::from_str(line).unwrap_or_else(|error| panic!("{path}: {error}")))
        .collect()
}

/// Frame `n` of process `p` of a recording, as JSON.
pub fn frame(kind: AgentKind, scenario: &str, p: u64, n: u64) -> Value {
    lines(kind, scenario, "frames")
        .into_iter()
        .find(|line| line["p"] == p && line["n"] == n)
        .unwrap_or_else(|| panic!("{scenario} has no frame {n} of process {p}"))["json"]
        .clone()
}

/// The JSON text of an ID (4.4 rule 4), written here from its rule.
fn id_text(id: &Value) -> String {
    serde_json::to_string(id).expect("JSON")
}

fn text_blocks(list: &Value) -> Vec<pb::PromptBlock> {
    list.as_array()
        .map(|blocks| {
            blocks
                .iter()
                .filter_map(|block| block["text"].as_str())
                .map(|text| pb::PromptBlock {
                    block: Some(pb::prompt_block::Block::Text(text.to_string())),
                })
                .collect()
        })
        .unwrap_or_default()
}

/// Records with places that grow as in one segment of a journal.
pub struct Tape {
    pub kind: AgentKind,
    pub records: Vec<Rec>,
    offset: u64,
}

impl Tape {
    pub fn new(kind: AgentKind) -> Tape {
        Tape {
            kind,
            records: Vec::new(),
            offset: 0,
        }
    }

    pub fn add(&mut self, label: impl Into<String>, source: Source, ts_ms: u64, payload: Vec<u8>) {
        let at = journaled(self.kind, source, &payload).then(|| {
            let at = RecordRef {
                segment: 1,
                offset: self.offset,
            };
            self.offset += (JOURNAL_RECORD_HEAD + payload.len()) as u64;
            at
        });
        self.records.push(Rec {
            label: label.into(),
            source,
            ts_ms,
            payload,
            at,
        });
    }
}

/// The outcome of a recorded answer to an approval request.
fn outcome_of(kind: AgentKind, request: &Value, answer: &Value) -> pb::ApprovalOutcome {
    match kind {
        AgentKind::Codex => {
            let word = answer["result"]["decision"].as_str().or(answer["result"]["action"].as_str());
            match word {
                Some("accept") => pb::ApprovalOutcome::AllowOnce,
                Some("decline") => pb::ApprovalOutcome::Deny,
                Some("cancel") => pb::ApprovalOutcome::DenyAndStop,
                other => panic!("an answer with the decision {other:?}"),
            }
        }
        _ => {
            let option = answer["result"]["outcome"]["optionId"].as_str().expect("an option ID");
            let chosen = request["params"]["options"]
                .as_array()
                .and_then(|options| options.iter().find(|entry| entry["optionId"] == option))
                .expect("the option of the request");
            match chosen["kind"].as_str() {
                Some("allow_once") => pb::ApprovalOutcome::AllowOnce,
                Some("allow_always") => pb::ApprovalOutcome::AllowSession,
                _ => pb::ApprovalOutcome::Deny,
            }
        }
    }
}

/// The records of one recording.
pub fn scenario(kind: AgentKind, name: &str) -> Vec<Rec> {
    let mut merged: Vec<(u64, u8, Value)> = Vec::new();
    for line in lines(kind, name, "frames") {
        merged.push(((line["t"].as_f64().expect("t") * 1000.0).round() as u64, 0, line));
    }
    for line in lines(kind, name, "sent") {
        merged.push(((line["t"].as_f64().expect("t") * 1000.0).round() as u64, 1, line));
    }
    merged.sort_by_key(|(t, source, _)| (*t, *source));

    let version = match kind {
        AgentKind::Codex => "0.153.4",
        _ => "1.18.28",
    };
    let mut tape = Tape::new(kind);
    let mut process = 0;
    let mut prompts = 0;
    let mut approvals = 0;
    let mut asked: HashMap<String, Value> = HashMap::new();
    let mut last = BASE_MS;
    for (t, source, line) in merged {
        let ts_ms = BASE_MS + t;
        last = ts_ms;
        let p = line["p"].as_u64().expect("p");
        if p != process {
            if process != 0 {
                tape.add(
                    format!("note:exit:{process}"),
                    Source::Engine,
                    ts_ms,
                    notes::exit(Some(0), None, "stopped"),
                );
            }
            process = p;
            asked.clear();
            tape.add(
                format!("note:process:{p}"),
                Source::Engine,
                ts_ms,
                notes::process(4242 + p as u32, version, p > 1, "a"),
            );
        }
        if source == 0 {
            let message = &line["json"];
            if message.get("id").is_some() && message["method"].is_string() {
                asked.insert(id_text(&message["id"]), message.clone());
            }
            tape.add(
                format!("frame:{p}:{}", line["n"]),
                Source::Agent,
                ts_ms,
                serde_json::to_vec(message).expect("JSON"),
            );
            continue;
        }
        let text = line["line"].as_str().expect("line");
        let sent: Value = serde_json::from_str(text).expect("a sent line is JSON");
        let prompt = match kind {
            AgentKind::Codex => (sent["method"] == "turn/start").then(|| text_blocks(&sent["params"]["input"])),
            _ => (sent["method"] == "session/prompt").then(|| text_blocks(&sent["params"]["prompt"])),
        };
        if let Some(blocks) = prompt {
            prompts += 1;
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
        if sent.get("method").is_none() && sent.get("result").is_some() {
            let id = id_text(&sent["id"]);
            if let Some(request) = asked.remove(&id) {
                approvals += 1;
                tape.add(
                    format!("note:approval:{approvals}"),
                    Source::Engine,
                    ts_ms,
                    notes::approval(&format!("{process}:{id}"), outcome_of(kind, &request, &sent), pb::ApprovalBy::User),
                );
            }
        }
        tape.add(format!("sent:{p}:{}", line["step"]), Source::Sent, ts_ms, text.as_bytes().to_vec());
    }
    tape.add(
        format!("note:exit:{process}"),
        Source::Engine,
        last + 1,
        notes::exit(Some(0), None, "stopped"),
    );
    tape.records
}

/// The records up to and with the one that has this label.
pub fn until(records: &[Rec], label: &str) -> Vec<Rec> {
    let end = records
        .iter()
        .position(|record| record.label == label)
        .unwrap_or_else(|| panic!("no record {label}"));
    records[..=end].to_vec()
}

/// The events of each record, with the label of the record.
pub struct Run {
    pub per_record: Vec<(String, Vec<pb::AgentEvent>)>,
}

pub fn play_into(decoder: &mut AnyDecoder, records: &[Rec]) -> Run {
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

pub fn play(kind: AgentKind, records: &[Rec]) -> Run {
    play_into(&mut AnyDecoder::new(kind), records)
}

impl Run {
    pub fn of(&self, label: &str) -> &[pb::AgentEvent] {
        let mut found = self.per_record.iter().filter(|(name, _)| name == label);
        let (_, events) = found.next().unwrap_or_else(|| panic!("no record {label}"));
        assert!(found.next().is_none(), "two records with the label {label}");
        events
    }

    pub fn all(&self) -> Vec<pb::AgentEvent> {
        self.per_record.iter().flat_map(|(_, events)| events.clone()).collect()
    }

    pub fn stored(&self) -> Vec<pb::AgentEvent> {
        self.all().into_iter().filter(|event| event.raw_ref.is_some()).collect()
    }
}

/// A decoder with a clock and a journal place, for records made by hand.
pub struct Live {
    pub decoder: AnyDecoder,
    pub ts_ms: u64,
    offset: u64,
}

impl Live {
    pub fn new(kind: AgentKind) -> Live {
        Live {
            decoder: AnyDecoder::new(kind),
            ts_ms: BASE_MS,
            offset: 0,
        }
    }

    pub fn push(&mut self, source: Source, payload: &[u8]) -> Vec<pb::AgentEvent> {
        self.ts_ms += 10;
        let kind = self.decoder.kind();
        let at = journaled(kind, source, payload).then(|| {
            let at = RecordRef {
                segment: 1,
                offset: self.offset,
            };
            self.offset += (JOURNAL_RECORD_HEAD + payload.len()) as u64;
            at
        });
        self.decoder.push(source, self.ts_ms, payload, at)
    }

    pub fn agent(&mut self, message: &Value) -> Vec<pb::AgentEvent> {
        self.push(Source::Agent, &serde_json::to_vec(message).expect("JSON"))
    }

    pub fn sent(&mut self, message: &Value) -> Vec<pb::AgentEvent> {
        self.push(Source::Sent, &serde_json::to_vec(message).expect("JSON"))
    }

    pub fn note(&mut self, note: Vec<u8>) -> Vec<pb::AgentEvent> {
        self.push(Source::Engine, &note)
    }

    /// The notes `prompt` and `turn` of prompt number `number`.
    pub fn turn(&mut self, number: usize) -> Vec<pb::AgentEvent> {
        let blocks = [pb::PromptBlock {
            block: Some(pb::prompt_block::Block::Text("Go".into())),
        }];
        let mut events = self.note(notes::prompt(&prompt_id(number), &blocks));
        events.extend(self.note(notes::turn(&turn_id(number), &prompt_id(number), &blocks)));
        events
    }
}

// ------------------------------------------------------------ reading events

pub fn kind(event: &pb::AgentEvent) -> &'static str {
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
        Body::NestedRun(_) => "nested_run",
        Body::StartSteps(_) => "start_steps",
        Body::ApiRetry(_) => "api_retry",
        Body::Raw(_) => "raw",
    }
}

pub fn kinds(events: &[pb::AgentEvent]) -> Vec<&'static str> {
    events.iter().map(kind).collect()
}

/// The item of an `item_started`, `item_updated` or `item_completed`.
pub fn item(event: &pb::AgentEvent) -> &pb::Item {
    match event.body.as_ref() {
        Some(Body::ItemStarted(started)) => started.item.as_ref().expect("an item"),
        Some(Body::ItemUpdated(updated)) => updated.item.as_ref().expect("an item"),
        Some(Body::ItemCompleted(completed)) => completed.item.as_ref().expect("an item"),
        other => panic!("not an item event: {other:?}"),
    }
}

/// The stored `item_completed` events of one item, in order.
pub fn completions(events: &[pb::AgentEvent], item_id: &str) -> Vec<pb::Item> {
    events
        .iter()
        .filter(|event| event.raw_ref.is_some() && kind(event) == "item_completed")
        .map(item)
        .filter(|item| item.item_id == item_id)
        .cloned()
        .collect()
}

pub fn session_started(event: &pb::AgentEvent) -> &pb::SessionStarted {
    match event.body.as_ref() {
        Some(Body::SessionStarted(started)) => started,
        other => panic!("not session_started: {other:?}"),
    }
}

pub fn state_of(event: &pb::AgentEvent) -> pb::SessionState {
    match event.body.as_ref() {
        Some(Body::SessionState(changed)) => changed.state(),
        other => panic!("not session_state: {other:?}"),
    }
}

pub fn turn_completed(event: &pb::AgentEvent) -> &pb::TurnCompleted {
    match event.body.as_ref() {
        Some(Body::TurnCompleted(completed)) => completed,
        other => panic!("not turn_completed: {other:?}"),
    }
}

pub fn approval(event: &pb::AgentEvent) -> &pb::ApprovalRequested {
    match event.body.as_ref() {
        Some(Body::ApprovalRequested(requested)) => requested,
        other => panic!("not approval_requested: {other:?}"),
    }
}

pub fn notice(event: &pb::AgentEvent) -> &pb::Notice {
    match event.body.as_ref() {
        Some(Body::Notice(notice)) => notice,
        other => panic!("not a notice: {other:?}"),
    }
}

pub fn raw_type(event: &pb::AgentEvent) -> &str {
    match event.body.as_ref() {
        Some(Body::Raw(raw)) => &raw.native_type,
        other => panic!("not raw: {other:?}"),
    }
}

pub fn usage(event: &pb::AgentEvent) -> &pb::UsageUpdated {
    match event.body.as_ref() {
        Some(Body::UsageUpdated(usage)) => usage,
        other => panic!("not usage_updated: {other:?}"),
    }
}

pub fn windows(event: &pb::AgentEvent) -> &pb::RateLimitUpdated {
    match event.body.as_ref() {
        Some(Body::RatelimitUpdated(limits)) => limits,
        other => panic!("not ratelimit_updated: {other:?}"),
    }
}

/// The stored `usage_updated` of the end of turn `number`: the one with a
/// `turn` list. `None` when the turn has none.
pub fn turn_usage(events: &[pb::AgentEvent], number: usize) -> Option<pb::ModelUsage> {
    let found: Vec<&pb::UsageUpdated> = events
        .iter()
        .filter(|event| event.raw_ref.is_some() && kind(event) == "usage_updated" && event.turn_id == turn_id(number))
        .map(usage)
        .filter(|usage| !usage.turn.is_empty())
        .collect();
    assert!(found.len() <= 1, "turn {number} has {} usage_updated with amounts", found.len());
    found.first().map(|usage| {
        assert_eq!(usage.turn.len(), 1, "one model in each recorded turn");
        usage.turn[0].clone()
    })
}

/// The stored `turn_completed` of turn `number`.
pub fn end_of_turn(events: &[pb::AgentEvent], number: usize) -> pb::TurnCompleted {
    let found: Vec<&pb::AgentEvent> = events
        .iter()
        .filter(|event| event.raw_ref.is_some() && kind(event) == "turn_completed" && event.turn_id == turn_id(number))
        .collect();
    assert_eq!(found.len(), 1, "turn {number} ends once");
    turn_completed(found[0]).clone()
}

pub fn parsed(text: &str) -> Value {
    serde_json::from_str(text).unwrap_or_else(|error| panic!("not JSON ({error}): {text}"))
}
