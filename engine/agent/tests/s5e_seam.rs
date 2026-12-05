//! Tests of card S5e: the seam of part 5 in the agent crate
//! (CONTRACTS-5.md 3.7, 4.2 and 4.4), against the frames that `claude`
//! 2.1.322 printed (`tests/fixtures/claude-stream/`, the fixtures of D1).
//!
//! A scenario is played as the session manager plays it: the note
//! `process`, then the lines of stdin and of stdout in the order of their
//! time, the notes `prompt` and `turn` before each prompt, the note
//! `approval` before each answer, and the note `exit` at the end.

use std::collections::BTreeSet;

use bastion_agent::claude::decode::{DECODER_VERSION, Decoder};
use bastion_agent::decode::{AgentKind, AnyDecoder, decoder_version, journaled};
use bastion_agent::journal::{RecordRef, Source};
use bastion_agent::notes;
use bastion_core::limits::JOURNAL_RECORD_HEAD;
use bastion_protocol::pb;
use serde_json::Value;

const FIXTURES: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/fixtures/claude-stream");
const SCENARIOS: [&str; 7] = ["text", "image", "allow", "deny", "interrupt", "model-change", "no-print"];
const BASE_MS: u64 = 1_794_000_000_000;

struct Rec {
    source: Source,
    ts_ms: u64,
    payload: Vec<u8>,
}

fn lines(scenario: &str, file: &str) -> Vec<Value> {
    let path = format!("{FIXTURES}/{scenario}.{file}.jsonl");
    std::fs::read_to_string(&path)
        .unwrap_or_else(|error| panic!("{path}: {error}"))
        .lines()
        .map(|line| serde_json::from_str(line).unwrap_or_else(|error| panic!("{path}: {error}")))
        .collect()
}

fn blocks_of_user_line(line: &Value) -> Vec<pb::PromptBlock> {
    use pb::prompt_block::Block;
    line["message"]["content"]
        .as_array()
        .expect("the content of a prompt is a list")
        .iter()
        .map(|block| match block["type"].as_str() {
            Some("text") => pb::PromptBlock {
                block: Some(Block::Text(block["text"].as_str().expect("text").to_string())),
            },
            _ => pb::PromptBlock {
                block: Some(Block::Attachment(pb::Attachment {
                    path: ".context/attachments/1/picture.png".into(),
                    media_type: "image/png".into(),
                })),
            },
        })
        .collect()
}

/// The records of one scenario, in their order.
fn scenario(name: &str) -> Vec<Rec> {
    let mut merged: Vec<(u64, u8, Value)> = Vec::new();
    for line in lines(name, "frames") {
        merged.push(((line["t"].as_f64().expect("t") * 1000.0).round() as u64, 0, line));
    }
    for line in lines(name, "sent") {
        merged.push(((line["t"].as_f64().expect("t") * 1000.0).round() as u64, 1, line));
    }
    merged.sort_by_key(|(t, kind, _)| (*t, *kind));
    let mut records = vec![Rec {
        source: Source::Engine,
        ts_ms: BASE_MS,
        payload: notes::process(4242, "2.1.322", false, "a"),
    }];
    let note = |records: &mut Vec<Rec>, ts_ms: u64, payload: Vec<u8>| {
        records.push(Rec {
            source: Source::Engine,
            ts_ms,
            payload,
        })
    };
    let (mut prompts, mut asked, mut last) = (0, BTreeSet::new(), BASE_MS);
    for (t, kind, line) in merged {
        let ts_ms = BASE_MS + t;
        last = ts_ms;
        if kind == 0 {
            let frame = &line["json"];
            if frame["type"] == "control_request" && frame["request"]["subtype"] == "can_use_tool" {
                asked.insert(frame["request_id"].as_str().expect("request_id").to_string());
            }
            records.push(Rec {
                source: Source::Agent,
                ts_ms,
                payload: serde_json::to_vec(frame).expect("JSON"),
            });
            continue;
        }
        let text = line["line"].as_str().expect("line");
        let sent: Value = serde_json::from_str(text).expect("a sent line is JSON");
        if sent["type"] == "user" {
            prompts += 1;
            let blocks = blocks_of_user_line(&sent);
            let (prompt_id, turn_id) = (format!("p{prompts}"), format!("t{prompts}"));
            note(&mut records, ts_ms, notes::prompt(&prompt_id, &blocks));
            note(&mut records, ts_ms, notes::turn(&turn_id, &prompt_id, &blocks));
        }
        let answered = sent["response"]["request_id"].as_str().unwrap_or_default();
        if sent["type"] == "control_response" && asked.contains(answered) {
            let outcome = match sent["response"]["response"]["behavior"].as_str() {
                Some("allow") => pb::ApprovalOutcome::AllowOnce,
                _ => pb::ApprovalOutcome::Deny,
            };
            note(&mut records, ts_ms, notes::approval(answered, outcome, pb::ApprovalBy::User));
        }
        records.push(Rec {
            source: Source::Sent,
            ts_ms,
            payload: text.as_bytes().to_vec(),
        });
    }
    note(&mut records, last + 1, notes::exit(Some(0), None, "stopped"));
    records
}

/// The rule of part 3 (CONTRACTS-3.md 2.2 rule 7): a `stream_event` frame
/// of the agent is not journaled, and every other record is.
fn part3_journaled(record: &Rec) -> bool {
    let streamed = record.source == Source::Agent
        && serde_json::from_slice::<Value>(&record.payload).is_ok_and(|frame| frame["type"] == "stream_event");
    !streamed
}

/// The places of the records in a journal of one segment, by `journaled`.
fn places(records: &[Rec]) -> Vec<Option<RecordRef>> {
    let mut offset = 0;
    records
        .iter()
        .map(|record| {
            journaled(AgentKind::Claude, record.source, &record.payload).then(|| {
                let at = RecordRef { segment: 1, offset };
                offset += (JOURNAL_RECORD_HEAD + record.payload.len()) as u64;
                at
            })
        })
        .collect()
}

#[test]
fn s5e_each_kind_has_its_decoder_version() {
    assert_eq!(decoder_version(AgentKind::Claude), 7);
    assert_eq!(decoder_version(AgentKind::Claude), DECODER_VERSION);
    assert_eq!(decoder_version(AgentKind::Codex), 4);
    assert_eq!(decoder_version(AgentKind::Acp), 2);
    assert_eq!(
        [AgentKind::Claude, AgentKind::Codex, AgentKind::Acp].map(AgentKind::name),
        ["claude", "codex", "acp"]
    );
}

#[test]
fn s5e_journaled_for_claude_is_the_rule_of_part_3_on_every_fixture() {
    let mut streamed = 0;
    for name in SCENARIOS {
        for record in scenario(name) {
            let journaled = journaled(AgentKind::Claude, record.source, &record.payload);
            assert_eq!(
                journaled,
                part3_journaled(&record),
                "{name}: {}",
                String::from_utf8_lossy(&record.payload)
            );
            streamed += usize::from(!journaled);
        }
    }
    assert!(streamed > 0, "the fixtures hold stream_event frames");
}

#[test]
fn s5e_an_any_decoder_of_claude_gives_the_events_of_the_claude_decoder() {
    for name in SCENARIOS {
        let records = scenario(name);
        let (mut claude, mut any) = (Decoder::new(), AnyDecoder::new(AgentKind::Claude));
        assert_eq!(any.kind(), AgentKind::Claude);
        for (record, at) in records.iter().zip(places(&records)) {
            let want = claude.push(record.source, record.ts_ms, &record.payload, at);
            let got = any.push(record.source, record.ts_ms, &record.payload, at);
            assert_eq!(got, want, "{name}");
            assert_eq!(any.state(), claude.state(), "{name}");
            assert_eq!(any.limit_turn(), claude.limit_turn(), "{name}");
        }
    }
}

#[test]
fn s5e_from_state_of_state_round_trips_at_every_record() {
    let stored = |events: Vec<pb::AgentEvent>| events.into_iter().filter(|event| event.raw_ref.is_some()).collect::<Vec<_>>();
    for name in SCENARIOS {
        let records = scenario(name);
        let at = places(&records);
        for index in 0..records.len() {
            // The decoder that read the records before `index`.
            let mut live = AnyDecoder::new(AgentKind::Claude);
            for (record, place) in records[..index].iter().zip(&at[..index]) {
                live.push(record.source, record.ts_ms, &record.payload, *place);
            }
            let state = live.state();
            let mut again = AnyDecoder::from_state(AgentKind::Claude, &state).expect("the state reads");
            assert_eq!(again.state(), state, "{name}: the same text again");
            // Both give the same stored events for every later record with a place.
            for (record, place) in records[index..].iter().zip(&at[index..]).filter(|(_, place)| place.is_some()) {
                assert_eq!(
                    stored(again.push(record.source, record.ts_ms, &record.payload, *place)),
                    stored(live.push(record.source, record.ts_ms, &record.payload, *place)),
                    "{name}, from record {index}"
                );
            }
        }
    }
}

#[test]
fn s5e_a_state_of_another_decoder_is_refused() {
    let state = AnyDecoder::new(AgentKind::Claude).state();
    let other = state.replace(&format!("\"decoder_version\":{DECODER_VERSION}"), "\"decoder_version\":99");
    assert_ne!(other, state);
    assert!(AnyDecoder::from_state(AgentKind::Claude, &other).is_err());
    assert!(AnyDecoder::from_state(AgentKind::Claude, "not a state").is_err());
}
