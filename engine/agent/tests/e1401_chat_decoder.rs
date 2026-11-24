//! Tests of card E1401: a decoder that changes kind at a note `agent`
//! (CONTRACTS-14.md 3.1 and 3.2), against a journal stitched from real
//! recordings (`tests/fixtures/`): Claude Code with an approval, a note
//! `agent`, Codex with an approval, a note, OpenCode, a note back to Codex
//! with an approval, a note back to Claude Code.
//!
//! Each recording is played as the session manager plays a chat (the notes
//! `process`, `prompt`, `turn`, `approval` and `exit` around its lines), and
//! the IDs that the engine writes are made unique in the chat, as the engine
//! makes them: the prompt and turn IDs, and the `<n>:<id>` of an approval,
//! whose `<n>` is the count of `process` notes of the chat.

mod replay;

use std::collections::{BTreeSet, HashMap};

use pitwall_agent::decode::{AgentKind, AnyDecoder, ChatDecoder, journaled};
use pitwall_agent::handoff::{HandoffInput, HandoffWriter};
use pitwall_agent::journal::{RecordRef, Source};
use pitwall_agent::notes::{self, AgentNote};
use pitwall_core::limits::JOURNAL_RECORD_HEAD;
use pitwall_protocol::pb;
use pitwall_protocol::pb::agent_event::Body;
use serde_json::{Value, json};

const CLAUDE_FIXTURES: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/fixtures/claude-stream");
const GOLDEN: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/tests/e1401_golden");

/// One record of the stitched journal.
#[derive(Debug, Clone)]
struct Rec {
    label: String,
    source: Source,
    ts_ms: u64,
    payload: Vec<u8>,
    at: Option<RecordRef>,
}

/// One stretch of the chat: an agent and the recording that it played.
struct Stretch {
    agent: &'static str,
    name: &'static str,
    kind: AgentKind,
    model: &'static str,
    scenario: &'static str,
}

const STRETCHES: [Stretch; 5] = [
    Stretch {
        agent: "claude",
        name: "Claude Code",
        kind: AgentKind::Claude,
        model: "claude-haiku-5-5",
        scenario: "allow",
    },
    Stretch {
        agent: "codex",
        name: "Codex",
        kind: AgentKind::Codex,
        model: "gpt-5.6-luna",
        scenario: "command-approval",
    },
    Stretch {
        agent: "opencode",
        name: "OpenCode",
        kind: AgentKind::Acp,
        model: "",
        scenario: "permission-allow",
    },
    Stretch {
        agent: "codex",
        name: "Codex",
        kind: AgentKind::Codex,
        model: "gpt-5.6-luna",
        scenario: "deny",
    },
    Stretch {
        agent: "claude",
        name: "Claude Code",
        kind: AgentKind::Claude,
        model: "claude-haiku-5-5",
        scenario: "text",
    },
];

// ------------------------------------------------------------ the recordings

fn claude_lines(scenario: &str, file: &str) -> Vec<Value> {
    let path = format!("{CLAUDE_FIXTURES}/{scenario}.{file}.jsonl");
    std::fs::read_to_string(&path)
        .unwrap_or_else(|error| panic!("{path}: {error}"))
        .lines()
        .map(|line| serde_json::from_str(line).unwrap_or_else(|error| panic!("{path}: {error}")))
        .collect()
}

fn text_block(text: &str) -> pb::PromptBlock {
    pb::PromptBlock {
        block: Some(pb::prompt_block::Block::Text(text.to_string())),
    }
}

/// A recording of Claude Code as the session manager plays it (as in the
/// tests of card E34). The places are made by `stitch`.
fn claude_scenario(name: &str) -> Vec<replay::Rec> {
    let mut merged: Vec<(u64, u8, Value)> = Vec::new();
    for line in claude_lines(name, "frames") {
        merged.push(((line["t"].as_f64().expect("t") * 1000.0).round() as u64, 0, line));
    }
    for line in claude_lines(name, "sent") {
        merged.push(((line["t"].as_f64().expect("t") * 1000.0).round() as u64, 1, line));
    }
    merged.sort_by_key(|(t, source, _)| (*t, *source));
    let base = replay::BASE_MS;
    let mut records = Vec::new();
    let mut add = |label: String, source: Source, ts_ms: u64, payload: Vec<u8>| {
        records.push(replay::Rec {
            label,
            source,
            ts_ms,
            payload,
            at: None,
        })
    };
    add(
        "note:process:1".into(),
        Source::Engine,
        base,
        notes::process(4242, "2.1.322", false, "a"),
    );
    let mut prompts = 0;
    let mut asked = BTreeSet::new();
    let mut last = base;
    for (t, source, line) in merged {
        let ts_ms = base + t;
        last = ts_ms;
        if source == 0 {
            let frame = &line["json"];
            if frame["type"] == "control_request" && frame["request"]["subtype"] == "can_use_tool" {
                asked.insert(frame["request_id"].as_str().expect("request_id").to_string());
            }
            add(
                format!("frame:1:{}", line["n"]),
                Source::Agent,
                ts_ms,
                serde_json::to_vec(frame).expect("JSON"),
            );
            continue;
        }
        let text = line["line"].as_str().expect("line");
        let sent: Value = serde_json::from_str(text).expect("a sent line is JSON");
        if sent["type"] == "user" {
            prompts += 1;
            let blocks: Vec<pb::PromptBlock> = sent["message"]["content"]
                .as_array()
                .expect("content")
                .iter()
                .filter_map(|block| block["text"].as_str())
                .map(text_block)
                .collect();
            add(
                format!("note:prompt:{prompts}"),
                Source::Engine,
                ts_ms,
                notes::prompt(&replay::prompt_id(prompts), &blocks),
            );
            add(
                format!("note:turn:{prompts}"),
                Source::Engine,
                ts_ms,
                notes::turn(&replay::turn_id(prompts), &replay::prompt_id(prompts), &blocks),
            );
        }
        let answered = sent["response"]["request_id"].as_str().unwrap_or_default();
        if sent["type"] == "control_response" && asked.contains(answered) {
            let outcome = match sent["response"]["response"]["behavior"].as_str() {
                Some("allow") => pb::ApprovalOutcome::AllowOnce,
                _ => pb::ApprovalOutcome::Deny,
            };
            add(
                "note:approval:1".into(),
                Source::Engine,
                ts_ms,
                notes::approval(answered, outcome, pb::ApprovalBy::User),
            );
        }
        add(format!("sent:1:{}", line["step"]), Source::Sent, ts_ms, text.as_bytes().to_vec());
    }
    add(
        "note:exit:1".into(),
        Source::Engine,
        last + 1,
        notes::exit(Some(0), None, "stopped"),
    );
    records
}

fn recording(stretch: &Stretch) -> Vec<replay::Rec> {
    match stretch.kind {
        AgentKind::Claude => claude_scenario(stretch.scenario),
        kind => replay::scenario(kind, stretch.scenario),
    }
}

/// The note `agent` before stretch `index` (from 1).
fn note_before(index: usize, processes: u32, turns: u32) -> AgentNote {
    let from = &STRETCHES[index - 1];
    let to = &STRETCHES[index];
    let returning = STRETCHES[..index - 1].iter().any(|before| before.agent == to.agent);
    AgentNote {
        from: from.agent.into(),
        from_kind: from.kind.name().into(),
        to: to.agent.into(),
        kind: to.kind.name().into(),
        name: to.name.into(),
        model: to.model.into(),
        resume: returning,
        turns,
        handoff: format!(".context/handoff/chat-{index}.md"),
        processes,
    }
}

/// The whole journal: each recording with the IDs of the chat, a note
/// `agent` between two, and the places of one segment.
struct Journal {
    records: Vec<Rec>,
    /// The kind of the stretch of each record, for `journaled`.
    kinds: Vec<AgentKind>,
    /// The notes `agent`, in order, with their place in `records`.
    notes: Vec<(usize, AgentNote)>,
    /// turn_id -> the name of the agent of the turn.
    names: HashMap<String, String>,
}

fn stitch() -> Journal {
    let mut journal = Journal {
        records: Vec::new(),
        kinds: Vec::new(),
        notes: Vec::new(),
        names: HashMap::new(),
    };
    let mut processes = 0u32;
    let mut prompts = 0usize;
    // The turns of the chat so far, and that count when each agent left.
    let mut turns = 0u32;
    let mut left_at: HashMap<&str, u32> = HashMap::new();
    let mut offset = 0u64;
    let mut place = |kind: AgentKind, source: Source, payload: &[u8]| {
        journaled(kind, source, payload).then(|| {
            let at = RecordRef { segment: 1, offset };
            offset += (JOURNAL_RECORD_HEAD + payload.len()) as u64;
            at
        })
    };
    for (index, stretch) in STRETCHES.iter().enumerate() {
        let shift = index as u64 * 1_000_000;
        if index > 0 {
            left_at.insert(STRETCHES[index - 1].agent, turns);
            // 4.1: every turn for an agent new to the chat, else the turns since it left.
            let handoff = turns - left_at.get(stretch.agent).copied().unwrap_or(0);
            let note = note_before(index, processes, handoff);
            let payload = notes::agent(&note);
            let ts_ms = replay::BASE_MS + shift - 1;
            journal.notes.push((journal.records.len(), note));
            journal.records.push(Rec {
                label: format!("{index}/note:agent"),
                source: Source::Engine,
                at: place(stretch.kind, Source::Engine, &payload),
                ts_ms,
                payload,
            });
            journal.kinds.push(stretch.kind);
        }
        let base = processes;
        let mut local: HashMap<String, String> = HashMap::new();
        for record in recording(stretch) {
            let mut payload = record.payload.clone();
            if record.source == Source::Engine {
                let mut note: Value = serde_json::from_slice(&payload).expect("a note");
                match note["pitwall"].as_str() {
                    Some("process") => processes += 1,
                    Some("prompt") => {
                        prompts += 1;
                        let local_id = note["prompt_id"].as_str().expect("prompt_id").to_string();
                        local.insert(local_id, replay::prompt_id(prompts));
                        note["prompt_id"] = json!(replay::prompt_id(prompts));
                    }
                    Some("turn") => {
                        let local_id = note["prompt_id"].as_str().expect("prompt_id");
                        let prompt_id = local[local_id].clone();
                        let turn_id = prompt_id.replacen("00000000", "10000000", 1);
                        note["prompt_id"] = json!(prompt_id);
                        note["turn_id"] = json!(turn_id);
                        journal.names.insert(turn_id, stretch.name.to_string());
                        turns += 1;
                    }
                    Some("approval") if stretch.kind != AgentKind::Claude => {
                        // `<p>:<id>` of the recording, `<n>:<id>` of the chat.
                        let request = note["request_id"].as_str().expect("request_id");
                        let (p, id) = request.split_once(':').expect("<p>:<id>");
                        let p: u32 = p.parse().expect("p");
                        note["request_id"] = json!(format!("{}:{id}", base + p));
                    }
                    _ => {}
                }
                payload = serde_json::to_vec(&note).expect("JSON");
            }
            journal.records.push(Rec {
                label: format!("{index}/{}", record.label),
                source: record.source,
                ts_ms: record.ts_ms + shift,
                at: place(stretch.kind, record.source, &payload),
                payload,
            });
            journal.kinds.push(stretch.kind);
        }
    }
    journal
}

// ------------------------------------------------------------ reading

fn stored(events: &[pb::AgentEvent]) -> Vec<pb::AgentEvent> {
    events.iter().filter(|event| event.raw_ref.is_some()).cloned().collect()
}

/// A read live, record by record, with what the decoder was before each record.
struct LiveRead {
    per_record: Vec<Vec<pb::AgentEvent>>,
    /// (agent, kind, state, processes) before each record.
    before: Vec<(String, AgentKind, String, u32)>,
    decoder: ChatDecoder,
}

fn read_live(journal: &Journal) -> LiveRead {
    let mut decoder = ChatDecoder::new("claude", AgentKind::Claude);
    let mut per_record = Vec::new();
    let mut before = Vec::new();
    for record in &journal.records {
        before.push((decoder.agent().to_string(), decoder.kind(), decoder.state(), decoder.processes()));
        per_record.push(decoder.push(record.source, record.ts_ms, &record.payload, record.at));
    }
    LiveRead {
        per_record,
        before,
        decoder,
    }
}

/// The stored events of the records with a place, from `from` on.
fn read_from(decoder: &mut ChatDecoder, journal: &Journal, from: usize) -> Vec<pb::AgentEvent> {
    journal.records[from..]
        .iter()
        .filter(|record| record.at.is_some())
        .flat_map(|record| stored(&decoder.push(record.source, record.ts_ms, &record.payload, record.at)))
        .collect()
}

fn is_note(record: &Rec, kind: &str) -> bool {
    record.source == Source::Engine
        && serde_json::from_slice::<Value>(&record.payload).is_ok_and(|note| note["pitwall"].as_str() == Some(kind))
}

fn requested(events: &[pb::AgentEvent]) -> Vec<String> {
    events
        .iter()
        .filter_map(|event| match &event.body {
            Some(Body::ApprovalRequested(requested)) => Some(requested.request_id.clone()),
            _ => None,
        })
        .collect()
}

fn resolved_by_user(events: &[pb::AgentEvent]) -> Vec<String> {
    events
        .iter()
        .filter_map(|event| match &event.body {
            Some(Body::ApprovalResolved(resolved)) if resolved.by() == pb::ApprovalBy::User => Some(resolved.request_id.clone()),
            _ => None,
        })
        .collect()
}

// ------------------------------------------------------------ the journal

#[test]
fn e1401_the_stitched_journal_reads_the_same_live_and_from_its_start() {
    let journal = stitch();
    let live = read_live(&journal);
    let live_stored: Vec<pb::AgentEvent> = live.per_record.iter().flat_map(|events| stored(events)).collect();
    let mut start = ChatDecoder::new("claude", AgentKind::Claude);
    assert_eq!(read_from(&mut start, &journal, 0), live_stored);
    assert_eq!(start.state(), live.decoder.state());
    assert_eq!((start.agent(), start.kind(), start.processes()), ("claude", AgentKind::Claude, 5));
    // Every kind had its turns, and some frames had no place.
    assert!(journal.records.iter().any(|record| record.at.is_none()));
    assert!(live_stored.len() > 100, "{} stored events", live_stored.len());
}

#[test]
fn e1401_the_stitched_journal_reads_the_same_from_each_row_of_chat_turn() {
    let journal = stitch();
    let live = read_live(&journal);
    let mut rows = Vec::new();
    for (index, record) in journal.records.iter().enumerate() {
        if !is_note(record, "turn") {
            continue;
        }
        // The row holds the state before its note, its agent and its kind (3.3).
        let (agent, kind, state, _) = &live.before[index];
        rows.push((agent.clone(), *kind));
        let mut decoder = ChatDecoder::from_state(agent, *kind, state).unwrap_or_else(|error| panic!("row at {index}: {error}"));
        let wanted: Vec<pb::AgentEvent> = live.per_record[index..].iter().flat_map(|events| stored(events)).collect();
        assert_eq!(read_from(&mut decoder, &journal, index), wanted, "from the row of {}", record.label);
        assert_eq!(decoder.state(), live.decoder.state(), "{}", record.label);
        assert_eq!(decoder.processes(), live.decoder.processes(), "{}", record.label);
    }
    let rows: Vec<(&str, AgentKind)> = rows.iter().map(|(agent, kind)| (agent.as_str(), *kind)).collect();
    assert_eq!(
        rows,
        [
            ("claude", AgentKind::Claude),
            ("codex", AgentKind::Codex),
            ("opencode", AgentKind::Acp),
            ("codex", AgentKind::Codex),
            ("claude", AgentKind::Claude),
        ]
    );
}

#[test]
fn e1401_each_note_changes_the_decoder_after_its_own_events() {
    let journal = stitch();
    let live = read_live(&journal);
    assert_eq!(journal.notes.len(), 4);
    for (place, note) in &journal.notes {
        let (agent, kind, _, processes) = &live.before[*place];
        // The count of the note is the count of the decoder of now (3.1).
        assert_eq!(*processes, note.processes, "{note:?}");
        assert_eq!(agent, &note.from);
        assert_eq!(kind.name(), note.from_kind);
        // Its events come from the decoder of now: the notice, then EXITED.
        let events = &live.per_record[*place];
        assert_eq!(events.len(), 2, "{events:?}");
        match &events[0].body {
            Some(Body::Notice(notice)) => {
                assert_eq!(notice.level(), pb::NoticeLevel::Info);
                assert_eq!(notice.action, "agent_changed");
                assert_eq!(notice.subject, note.handoff);
            }
            other => panic!("a notice first, got {other:?}"),
        }
        assert_eq!(
            events[1].body,
            Some(Body::SessionState(pb::SessionStateChanged {
                state: pb::SessionState::Exited as i32
            }))
        );
        assert!(events.iter().all(|event| event.raw_ref.is_some() && event.turn_id.is_empty()));
        // Then the decoder is a new one of the note's kind and agent.
        let (agent, kind, state, processes) = &live.before[place + 1];
        assert_eq!(
            (agent.as_str(), kind.name(), *processes),
            (note.to.as_str(), note.kind.as_str(), note.processes)
        );
        let fresh = ChatDecoder::from_state(&note.to, *kind, state).expect("the state");
        assert_eq!(fresh.limit_turn(), None);
    }
    let counts: Vec<u32> = journal.notes.iter().map(|(_, note)| note.processes).collect();
    assert_eq!(counts, [1, 2, 3, 4]);
}

#[test]
fn e1401_every_approval_id_is_unique_in_the_chat() {
    let journal = stitch();
    let live = read_live(&journal);
    let events: Vec<pb::AgentEvent> = live.per_record.iter().flat_map(|events| stored(events)).collect();
    let asked = requested(&events);
    let unique: BTreeSet<&String> = asked.iter().collect();
    assert_eq!(unique.len(), asked.len(), "{asked:?}");
    // Claude's own ID, then `<n>:<id>` with the count of the chat: two
    // Codex stretches whose agent gave the same ID 0.
    assert_eq!(
        asked,
        ["d5786f44-20d4-46fe-aed9-26d867de5f5b", "2:0", "3:0", "4:0"].map(String::from)
    );
    // Each note `approval` answered its own request.
    assert_eq!(resolved_by_user(&events), asked);
    // With no count from the note, the two Codex stretches would clash.
    let mut decoder = ChatDecoder::new("claude", AgentKind::Claude);
    let mut unchanged = Vec::new();
    for (index, record) in journal.records.iter().enumerate() {
        if is_note(record, "agent") {
            let kind = journal.kinds[index];
            decoder = ChatDecoder::new("x", kind);
            continue;
        }
        unchanged.extend(decoder.push(record.source, record.ts_ms, &record.payload, record.at));
    }
    let asked = requested(&unchanged);
    assert_eq!(asked.iter().filter(|id| id.as_str() == "1:0").count(), 3, "{asked:?}");
}

#[test]
fn e1401_a_stored_claude_state_with_no_count_reads_the_same_after_the_note() {
    let journal = stitch();
    let live = read_live(&journal);
    let first_turn = journal.records.iter().position(|record| is_note(record, "turn")).expect("a turn");
    let (agent, kind, state, processes) = &live.before[first_turn];
    assert_eq!((*kind, *processes), (AgentKind::Claude, 1));
    // A state that a build before part 14 stored: no count.
    let mut old: Value = serde_json::from_str(state).expect("the state");
    assert!(old.as_object_mut().expect("an object").remove("process_count").is_some(), "{state}");
    let mut decoder = ChatDecoder::from_state(agent, *kind, &old.to_string()).expect("an old state reads");
    assert_eq!(decoder.processes(), 0);
    let wanted: Vec<pb::AgentEvent> = live.per_record[first_turn..].iter().flat_map(|events| stored(events)).collect();
    assert_eq!(read_from(&mut decoder, &journal, first_turn), wanted);
    // After the first note, the count is the note's.
    assert_eq!(decoder.processes(), live.decoder.processes());
    assert_eq!(decoder.state(), live.decoder.state());
}

#[test]
fn e1401_the_claude_count_is_a_key_of_its_state_and_starts_from_the_note() {
    use pitwall_agent::claude::decode::Decoder;
    let mut decoder = Decoder::after(7);
    assert_eq!(decoder.processes(), 7);
    decoder.push(
        Source::Engine,
        1,
        &notes::process(1, "2.1.322", false, "a"),
        Some(RecordRef { segment: 1, offset: 0 }),
    );
    assert_eq!(decoder.processes(), 8);
    let state: Value = serde_json::from_str(&decoder.state()).expect("the state");
    assert_eq!(state["process_count"], 8);
    assert_eq!(Decoder::new().processes(), 0);
    // The other two kinds.
    assert_eq!(pitwall_agent::codex::decode::Decoder::after(3).processes(), 3);
    assert_eq!(pitwall_agent::acp::decode::Decoder::after(4).processes(), 4);
}

// ------------------------------------------------------------ the note

fn note_events(kind: AgentKind, note: &AgentNote) -> Vec<pb::AgentEvent> {
    AnyDecoder::new(kind).push(Source::Engine, 5, &notes::agent(note), Some(RecordRef { segment: 1, offset: 0 }))
}

fn notice_text(events: &[pb::AgentEvent]) -> String {
    match &events[0].body {
        Some(Body::Notice(notice)) => notice.text.clone(),
        other => panic!("not a notice: {other:?}"),
    }
}

#[test]
fn e1401_the_note_gives_the_same_events_in_every_decoder() {
    let note = AgentNote {
        from: "claude".into(),
        from_kind: "claude".into(),
        to: "codex".into(),
        kind: "codex".into(),
        name: "Codex".into(),
        model: "gpt-5.5".into(),
        resume: false,
        turns: 3,
        handoff: ".context/handoff/c-1.md".into(),
        processes: 2,
    };
    let claude = note_events(AgentKind::Claude, &note);
    assert_eq!(note_events(AgentKind::Codex, &note), claude);
    assert_eq!(note_events(AgentKind::Acp, &note), claude);
    assert_eq!(
        claude[0].body,
        Some(Body::Notice(pb::Notice {
            level: pb::NoticeLevel::Info as i32,
            text: "Codex · gpt-5.5 from here. It has this chat as text (3 turns).".into(),
            action: "agent_changed".into(),
            subject: ".context/handoff/c-1.md".into(),
        }))
    );
    assert_eq!(claude.len(), 2);
}

#[test]
fn e1401_the_texts_of_the_notice() {
    let text = |resume: bool, model: &str, turns: u32| {
        let note = AgentNote {
            name: "OpenCode".into(),
            model: model.into(),
            kind: "acp".into(),
            resume,
            turns,
            ..Default::default()
        };
        notice_text(&note_events(AgentKind::Claude, &note))
    };
    assert_eq!(text(false, "m1", 2), "OpenCode · m1 from here. It has this chat as text (2 turns).");
    assert_eq!(text(false, "m1", 1), "OpenCode · m1 from here. It has this chat as text (1 turn).");
    assert_eq!(text(false, "", 4), "OpenCode from here. It has this chat as text (4 turns).");
    assert_eq!(text(false, "m1", 0), "OpenCode from here.");
    assert_eq!(
        text(true, "m1", 5),
        "OpenCode from here. It continues its own session, with the 5 turns since it left."
    );
    assert_eq!(
        text(true, "", 1),
        "OpenCode from here. It continues its own session, with the 1 turn since it left."
    );
    assert_eq!(text(true, "m1", 0), "OpenCode from here. It continues its own session.");
}

#[test]
fn e1401_a_note_of_another_kind_gives_its_notice_and_changes_nothing() {
    let mut decoder =
        ChatDecoder::from_state("codex", AgentKind::Codex, &pitwall_agent::codex::decode::Decoder::after(2).state()).expect("the state");
    let note = AgentNote {
        to: "gemini".into(),
        kind: "gemini".into(),
        name: "Gemini".into(),
        processes: 9,
        ..Default::default()
    };
    let before = decoder.state();
    let events = decoder.push(Source::Engine, 5, &notes::agent(&note), Some(RecordRef { segment: 1, offset: 0 }));
    assert_eq!(events.len(), 1, "{events:?}");
    assert_eq!(notice_text(&events), "Gemini from here.");
    assert_eq!(
        (decoder.agent(), decoder.kind(), decoder.processes(), decoder.state()),
        ("codex", AgentKind::Codex, 2, before)
    );
}

#[test]
fn e1401_the_note_ends_a_wait_at_a_limit() {
    for kind in [AgentKind::Claude, AgentKind::Codex] {
        let mut live = replay::Live::new(kind);
        live.note(notes::process(1, "1", false, "a"));
        live.note(notes::exit(Some(0), None, "stopped"));
        live.note(notes::limit_wait(99));
        assert!(live.decoder.limit_turn().is_some_and(|limit| limit.wait == Some(99)), "{kind:?}");
        let note = AgentNote {
            to: "opencode".into(),
            kind: "acp".into(),
            name: "OpenCode".into(),
            processes: 1,
            ..Default::default()
        };
        let events = live.note(notes::agent(&note));
        assert_eq!(
            events.last().and_then(|event| event.body.clone()),
            Some(Body::SessionState(pb::SessionStateChanged {
                state: pb::SessionState::Exited as i32
            })),
            "{kind:?}"
        );
    }
    // Through the decoder of a chat, the wait is gone with the old decoder.
    let mut decoder = ChatDecoder::new("claude", AgentKind::Claude);
    let at = Some(RecordRef { segment: 1, offset: 0 });
    for note in [
        notes::process(1, "1", false, "a"),
        notes::exit(Some(0), None, "stopped"),
        notes::limit_wait(99),
    ] {
        decoder.push(Source::Engine, 1, &note, at);
    }
    assert!(decoder.limit_turn().is_some());
    let note = AgentNote {
        to: "codex".into(),
        kind: "codex".into(),
        processes: 1,
        ..Default::default()
    };
    decoder.push(Source::Engine, 2, &notes::agent(&note), at);
    assert_eq!(
        (decoder.agent(), decoder.kind(), decoder.limit_turn()),
        ("codex", AgentKind::Codex, None)
    );
}

// ------------------------------------------------------------ the handoff of this chat

/// The handoff that Claude Code gets when it comes back for the last
/// stretch: every turn since its first one, from the stored events.
#[test]
fn e1401_the_handoff_of_the_stitched_chat() {
    let journal = stitch();
    let live = read_live(&journal);
    let (last_note, note) = journal.notes.last().expect("a note");
    let first_turn = journal.records.iter().position(|record| is_note(record, "turn")).expect("a turn");
    // The range of an agent that comes back: the turns after its last one.
    let second_turn = journal.records[first_turn + 1..]
        .iter()
        .position(|record| is_note(record, "turn"))
        .map(|at| at + first_turn + 1)
        .expect("a second turn");
    let mut writer = HandoffWriter::new(HandoffInput {
        returning: true,
        file: note.handoff.clone(),
        first_turn_no: 2,
        first_name: "Codex".into(),
        names: journal.names.clone(),
    });
    for events in &live.per_record[second_turn..*last_note] {
        stored(events).iter().for_each(|event| writer.push(event));
    }
    let handoff = writer.finish();
    assert_eq!(handoff.turns, note.turns, "the turns since Claude Code left");
    assert!(note.resume);
    assert_eq!(handoff.prompt_text, handoff.file_text);
    golden("stitched", &handoff.file_text);

    // OpenCode is new to the chat at the second note: every turn so far.
    let (second_note, note) = &journal.notes[1];
    assert!(!note.resume);
    let mut writer = HandoffWriter::new(HandoffInput {
        returning: false,
        file: note.handoff.clone(),
        first_turn_no: 1,
        first_name: "Claude Code".into(),
        names: journal.names.clone(),
    });
    for events in &live.per_record[first_turn..*second_note] {
        stored(events).iter().for_each(|event| writer.push(event));
    }
    let handoff = writer.finish();
    assert_eq!(handoff.turns, note.turns);
    assert_eq!(handoff.prompt_text, handoff.file_text);
    golden("stitched_new", &handoff.file_text);
}

fn golden(name: &str, text: &str) {
    let path = format!("{GOLDEN}/{name}.md");
    if std::env::var_os("E1401_BLESS").is_some() {
        std::fs::write(&path, text).unwrap_or_else(|error| panic!("{path}: {error}"));
    }
    let wanted = std::fs::read_to_string(&path).unwrap_or_else(|error| panic!("{path}: {error}"));
    assert_eq!(text, wanted, "{name}: the text differs from {path}");
}
