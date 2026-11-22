//! Tests of card E1201 in the Claude decoder: the login that failed on host
//! 14 on 21 Nov (`tests/fixtures/claude-stream/auth-expired.frames.jsonl`,
//! CONTRACTS-12.md section 7), and the note `start_steps` (2.3).

use pitwall_agent::claude::decode::Decoder;
use pitwall_agent::{RecordRef, Source, notes};
use pitwall_protocol::pb;
use pitwall_protocol::pb::agent_event::Body;
use serde_json::{Value, json};

const AUTH_EXPIRED: &str = include_str!("../../../tests/fixtures/claude-stream/auth-expired.frames.jsonl");

/// A decoder fed like the session manager feeds it: every record has a
/// place, one after the other.
struct Chat {
    decoder: Decoder,
    offset: u64,
}

impl Chat {
    fn new() -> Chat {
        Chat {
            decoder: Decoder::new(),
            offset: 0,
        }
    }

    fn push(&mut self, source: Source, payload: &[u8]) -> Vec<pb::AgentEvent> {
        self.offset += 1_000;
        let at = RecordRef {
            segment: 1,
            offset: self.offset,
        };
        self.decoder.push(source, 1_000 + self.offset, payload, Some(at))
    }

    fn note(&mut self, note: Value) -> Vec<pb::AgentEvent> {
        self.push(Source::Engine, note.to_string().as_bytes())
    }
}

fn notices(events: &[pb::AgentEvent]) -> Vec<pb::Notice> {
    events
        .iter()
        .filter_map(|event| match &event.body {
            Some(Body::Notice(notice)) => Some(notice.clone()),
            _ => None,
        })
        .collect()
}

/// The process note as the session manager writes it, with its host.
fn process(host: &str, account: &str) -> Value {
    let mut note: Value = serde_json::from_slice(&notes::process(41, "2.1.323", false, account)).expect("JSON");
    note["host"] = json!(host);
    note
}

#[test]
fn e1201_the_expired_login_of_host_14_is_an_error_with_login_and_a_failed_turn() {
    let mut chat = Chat::new();
    chat.note(process("charlot", "a"));
    let blocks = [pb::PromptBlock {
        block: Some(pb::prompt_block::Block::Text("hiiiii".into())),
    }];
    chat.push(Source::Engine, &notes::turn("t1", "p1", &blocks));
    let mut events = Vec::new();
    for line in AUTH_EXPIRED.lines().filter(|line| !line.trim().is_empty()) {
        events.extend(chat.push(Source::Agent, line.as_bytes()));
    }
    let said = notices(&events);
    assert_eq!(said.len(), 1, "{said:?}");
    assert_eq!(said[0].level(), pb::NoticeLevel::Error);
    assert_eq!(said[0].text, "Claude is not logged in on charlot for account a. Log in again.");
    assert_eq!(said[0].action, "login");
    // Not a message of the agent: no item of the frame of `<synthetic>`.
    assert!(
        !events.iter().any(|event| matches!(&event.body, Some(Body::ItemCompleted(_)))),
        "the text of the agent is no item"
    );
    let completed: Vec<&pb::TurnCompleted> = events
        .iter()
        .filter_map(|event| match &event.body {
            Some(Body::TurnCompleted(completed)) => Some(completed),
            _ => None,
        })
        .collect();
    assert_eq!(completed.len(), 1);
    assert_eq!(completed[0].status(), pb::TurnStatus::Failed, "never COMPLETED");
    assert_eq!(completed[0].error_category, "agent");
    assert_eq!(
        completed[0].error_message,
        "Failed to authenticate: OAuth session expired and could not be refreshed"
    );
    assert!(!completed[0].limit, "an expired login is no usage limit");
    assert!(
        events.iter().all(|event| event.raw_ref.is_some()),
        "every event of the fixture is stored"
    );
}

#[test]
fn e1201_an_error_result_of_any_subtype_is_never_completed() {
    let mut chat = Chat::new();
    let result = |subtype: &str, is_error: bool| json!({ "type": "result", "subtype": subtype, "is_error": is_error, "result": "it broke", "duration_ms": 5, "num_turns": 1 });
    let status = |events: Vec<pb::AgentEvent>| {
        events
            .iter()
            .find_map(|event| match &event.body {
                Some(Body::TurnCompleted(completed)) => Some((completed.status(), completed.error_message.clone())),
                _ => None,
            })
            .expect("a turn end")
    };
    let push = |chat: &mut Chat, frame: Value| chat.push(Source::Agent, frame.to_string().as_bytes());
    assert_eq!(
        status(push(&mut chat, result("success", true))),
        (pb::TurnStatus::Failed, "it broke".to_string())
    );
    assert_eq!(
        status(push(&mut chat, result("success", false))),
        (pb::TurnStatus::Completed, String::new())
    );
    assert_eq!(status(push(&mut chat, result("error_max_turns", true))).0, pb::TurnStatus::MaxTurns);
}

#[test]
fn e1201_a_login_notice_before_any_process_note_names_no_host() {
    let mut chat = Chat::new();
    let frame = json!({ "type": "assistant", "error": "authentication_failed", "message": { "model": "<synthetic>", "content": [] } });
    let said = notices(&chat.push(Source::Agent, frame.to_string().as_bytes()));
    assert_eq!(said[0].text, "Claude is not logged in on this host for account . Log in again.");
    assert_eq!(said[0].action, "login");
}

#[test]
fn e1201_the_note_start_steps_is_a_stored_start_steps_event_of_the_open_turn() {
    let mut chat = Chat::new();
    chat.note(process("studio", "b"));
    let blocks = [pb::PromptBlock {
        block: Some(pb::prompt_block::Block::Text("one".into())),
    }];
    chat.push(Source::Engine, &notes::turn("t1", "p1", &blocks));
    let start = pb::StartSteps {
        start_id: "5c7e2f0a-1111-4222-8333-444455556666".into(),
        started_ms: 1_000,
        steps: ["prepare", "spawn", "hooks", "checkpoint", "mcp", "first_reply"]
            .iter()
            .enumerate()
            .map(|(n, id)| pb::StartStep {
                id: id.to_string(),
                state: pb::StartStepState::Done as i32,
                offset_ms: n as u64 * 10,
                duration_ms: Some(10),
                detail: if *id == "spawn" { "2.1.322".into() } else { String::new() },
                children: Vec::new(),
            })
            .collect(),
        done: true,
        total_ms: Some(60),
        mcp_connected: 1,
        ..Default::default()
    };
    let events = chat.push(Source::Engine, &notes::start_steps(&start));
    assert_eq!(events.len(), 1);
    assert_eq!(events[0].turn_id, "t1");
    assert!(events[0].raw_ref.is_some(), "stored");
    assert_eq!(events[0].body, Some(Body::StartSteps(start)));
    // The state carries no step: a decoder made from it gives the same events.
    let mut again = Decoder::from_state(&chat.decoder.state()).expect("the state");
    let frame = json!({ "type": "assistant", "error": "authentication_failed", "message": { "model": "<synthetic>", "content": [] } });
    let said = notices(&again.push(
        Source::Agent,
        9,
        frame.to_string().as_bytes(),
        Some(RecordRef {
            segment: 1,
            offset: 99_000,
        }),
    ));
    assert_eq!(said[0].text, "Claude is not logged in on studio for account b. Log in again.");
}
