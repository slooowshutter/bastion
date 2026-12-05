//! Tests of card E46 in the decoder: `TurnCompleted.limit`, and the notes
//! `account` and `limit_wait` (CONTRACTS-6.md section 9, `DECODER_VERSION`
//! 3). No recording holds a real limit (decision 10): the frames are made
//! by hand, in the form of the frames of `tests/fixtures/claude-stream/`.

use bastion_agent::claude::decode::{DECODER_VERSION, Decoder, LimitTurn};
use bastion_agent::journal::{RecordRef, Source};
use bastion_agent::notes;
use bastion_protocol::pb;
use bastion_protocol::pb::agent_event::Body;
use bastion_protocol::pb::prompt_block::Block;
use serde_json::{Value, json};

/// A decoder with the places of a journal of one segment.
struct Chat {
    decoder: Decoder,
    offset: u64,
}

impl Chat {
    fn new() -> Chat {
        let mut chat = Chat {
            decoder: Decoder::new(),
            offset: 0,
        };
        chat.note(notes::process(7, "", false, "a"));
        chat
    }

    fn push(&mut self, source: Source, payload: &[u8]) -> Vec<pb::AgentEvent> {
        self.offset += 100;
        let at = RecordRef {
            segment: 1,
            offset: self.offset,
        };
        self.decoder.push(source, self.offset, payload, Some(at))
    }

    fn note(&mut self, note: Vec<u8>) -> Vec<pb::AgentEvent> {
        self.push(Source::Engine, &note)
    }

    fn frame(&mut self, frame: Value) -> Vec<pb::AgentEvent> {
        self.push(Source::Agent, frame.to_string().as_bytes())
    }

    /// The notes of a prompt that starts turn `turn_id`.
    fn turn(&mut self, turn_id: &str) {
        let blocks = [pb::PromptBlock {
            block: Some(Block::Text("Fix the login".to_string())),
        }];
        self.note(notes::prompt("p1", &blocks));
        self.note(notes::turn(turn_id, "p1", &blocks));
    }

    /// The `turn_completed` of a `result` frame.
    fn result(&mut self, frame: Value) -> pb::TurnCompleted {
        completed(&self.frame(frame))
    }
}

fn completed(events: &[pb::AgentEvent]) -> pb::TurnCompleted {
    events
        .iter()
        .find_map(|event| match &event.body {
            Some(Body::TurnCompleted(completed)) => Some(completed.clone()),
            _ => None,
        })
        .expect("a turn_completed")
}

fn states(events: &[pb::AgentEvent]) -> Vec<pb::SessionState> {
    events
        .iter()
        .filter_map(|event| match &event.body {
            Some(Body::SessionState(state)) => Some(state.state()),
            _ => None,
        })
        .collect()
}

/// A `rate_limit_event` with a status.
fn rate_limit(status: &str) -> Value {
    json!({
        "type": "rate_limit_event",
        "rate_limit_info": { "status": status, "resetsAt": 1_800_000_000u64, "rateLimitType": "five_hour" },
    })
}

/// A `result` that is an error, with a text.
fn error_result(text: &str) -> Value {
    json!({ "type": "result", "subtype": "success", "is_error": true, "result": text, "duration_ms": 5, "num_turns": 1 })
}

fn assistant_text(text: &str) -> Value {
    json!({
        "type": "assistant",
        "uuid": "a-1",
        "message": { "id": "msg_1", "model": "claude-haiku-5-5", "content": [{ "type": "text", "text": text }], "usage": { "input_tokens": 1 } },
    })
}

#[test]
fn e46_the_decoder_is_version_7() {
    assert_eq!(DECODER_VERSION, 7);
}

#[test]
fn e46_an_error_result_with_usage_limit_is_a_limit() {
    let mut chat = Chat::new();
    chat.turn("t1");
    assert!(chat.result(error_result("Claude AI usage limit reached|1800000000")).limit);
    // In any case of the letters, and in the list `errors` too.
    chat.turn("t2");
    assert!(chat.result(error_result("You reached your USAGE LIMIT.")).limit);
    chat.turn("t3");
    let in_errors =
        json!({ "type": "result", "subtype": "error_during_execution", "is_error": true, "errors": ["x", "Usage limit reached"] });
    let completed = chat.result(in_errors);
    assert!(completed.limit);
    assert_eq!(
        completed.status(),
        pb::TurnStatus::Failed,
        "the status of the turn is that of its subtype"
    );
}

#[test]
fn e46_a_rejected_event_and_an_error_result_is_a_limit() {
    let mut chat = Chat::new();
    chat.turn("t1");
    chat.frame(rate_limit("rejected"));
    assert!(chat.result(error_result("You've hit your session limit")).limit);
    // The event counts for its turn only.
    chat.turn("t2");
    assert!(!chat.result(error_result("You've hit your session limit")).limit);
    // An event that allows is no limit.
    chat.turn("t3");
    chat.frame(rate_limit("allowed"));
    chat.frame(rate_limit("allowed_warning"));
    assert!(!chat.result(error_result("The request failed")).limit);
}

#[test]
fn e46_a_rejected_event_and_a_result_that_ended_well_is_no_limit() {
    let mut chat = Chat::new();
    chat.turn("t1");
    chat.frame(rate_limit("rejected"));
    let fine = json!({ "type": "result", "subtype": "success", "is_error": false, "result": "usage limit", "duration_ms": 5 });
    assert!(!chat.result(fine).limit);
    assert_eq!(chat.decoder.limit_turn(), None);
    // With no `is_error` at all, the turn ended well too.
    chat.turn("t2");
    chat.frame(rate_limit("rejected"));
    assert!(
        !chat
            .result(json!({ "type": "result", "subtype": "success", "result": "usage limit" }))
            .limit
    );
}

#[test]
fn e46_a_full_context_window_is_no_limit() {
    let mut chat = Chat::new();
    chat.turn("t1");
    assert!(!chat.result(error_result("Context limit reached")).limit);
    // Also when an event of the turn was rejected, and with the other words.
    chat.turn("t2");
    chat.frame(rate_limit("rejected"));
    assert!(!chat.result(error_result("Usage limit of the context window")).limit);
    assert_eq!(chat.decoder.limit_turn(), None);
}

#[test]
fn e46_the_end_of_a_process_is_no_limit() {
    let mut chat = Chat::new();
    chat.turn("t1");
    chat.frame(rate_limit("rejected"));
    let completed = completed(&chat.note(notes::exit(Some(1), None, "crashed")));
    assert!(!completed.limit);
    assert_eq!(chat.decoder.limit_turn(), None);
}

#[test]
fn e46_the_limit_turn_says_whether_the_agent_worked() {
    let mut chat = Chat::new();
    chat.turn("t1");
    assert!(chat.result(error_result("usage limit")).limit);
    let limit = |turn_id: &str, worked: bool, wait: Option<u64>| {
        Some(LimitTurn {
            turn_id: turn_id.to_string(),
            worked,
            wait,
        })
    };
    assert_eq!(chat.decoder.limit_turn(), limit("t1", false, None), "no item of the agent");

    // The text of a limit is a message of the model `<synthetic>`: a
    // notice, and no item.
    chat.turn("t2");
    let synthetic = json!({
        "type": "assistant",
        "message": { "id": "msg_s", "model": "<synthetic>", "content": [{ "type": "text", "text": "Usage limit reached" }] },
    });
    chat.frame(synthetic);
    chat.result(error_result("usage limit"));
    assert_eq!(chat.decoder.limit_turn(), limit("t2", false, None));

    chat.turn("t3");
    chat.frame(assistant_text("I changed the first file."));
    chat.result(error_result("usage limit"));
    assert_eq!(chat.decoder.limit_turn(), limit("t3", true, None));

    // The state carries it, and the next turn ends it.
    let mut again = Decoder::from_state(&chat.decoder.state()).expect("the state");
    assert_eq!(again.limit_turn(), limit("t3", true, None));
    let blocks = [pb::PromptBlock {
        block: Some(Block::Text("Continue.".to_string())),
    }];
    let at = RecordRef { segment: 1, offset: 9_000 };
    again.push(Source::Engine, 1, &notes::turn("t4", "p4", &blocks), Some(at));
    assert_eq!(again.limit_turn(), None);
}

#[test]
fn e46_the_note_limit_wait_gives_the_state_until_the_next_turn() {
    let mut chat = Chat::new();
    chat.turn("t1");
    let events = chat.frame(error_result("usage limit"));
    assert_eq!(states(&events), [pb::SessionState::Idle]);
    let events = chat.note(notes::limit_wait(1_800_000_000_000));
    assert_eq!(states(&events), [pb::SessionState::LimitWait]);
    assert_eq!(events.len(), 1);
    assert!(events[0].raw_ref.is_some(), "stored");
    assert_eq!(chat.decoder.limit_turn().expect("a limit").wait, Some(1_800_000_000_000));

    // The process ends (an idle stop, or the stop of a change of account):
    // the chat still waits.
    let events = chat.note(notes::exit(Some(0), None, "stopped"));
    assert_eq!(states(&events), [pb::SessionState::LimitWait]);
    assert!(events.iter().any(|event| matches!(event.body, Some(Body::SessionExited(_)))));

    // The same after a reread from the state.
    let mut again = Decoder::from_state(&chat.decoder.state()).expect("the state");
    let at = |offset| Some(RecordRef { segment: 1, offset });
    let events = again.push(Source::Engine, 1, &notes::process(8, "", true, "b"), at(8_000));
    assert_eq!(states(&events), [pb::SessionState::Starting]);
    let events = again.push(Source::Engine, 2, &notes::exit(Some(1), None, "crashed"), at(8_100));
    assert_eq!(
        states(&events),
        [pb::SessionState::LimitWait],
        "a start that failed: it waits again"
    );

    // A turn starts: the wait is over, and the next end of a process is `EXITED`.
    chat.note(notes::process(9, "", true, "b"));
    chat.turn("t2");
    assert_eq!(chat.decoder.limit_turn(), None);
    chat.frame(json!({ "type": "result", "subtype": "success", "is_error": false }));
    let events = chat.note(notes::exit(Some(0), None, "idle"));
    assert_eq!(states(&events), [pb::SessionState::Exited]);
}

#[test]
fn e46_a_limit_wait_with_unknown_reset_is_zero() {
    let mut chat = Chat::new();
    chat.turn("t1");
    chat.frame(error_result("usage limit"));
    chat.note(notes::limit_wait(0));
    assert_eq!(chat.decoder.limit_turn().expect("a limit").wait, Some(0));
    // A note of a wrong form waits too, with no known reset.
    let mut other = Chat::new();
    let events = other.note(br#"{"bastion":"limit_wait","resets_at_ms":"soon"}"#.to_vec());
    assert_eq!(states(&events), [pb::SessionState::LimitWait]);
    assert_eq!(other.decoder.limit_turn().expect("a limit").wait, Some(0));
}

#[test]
fn e46_the_note_account_is_a_notice() {
    let mut chat = Chat::new();
    let events = chat.note(notes::account("a", "b", "user"));
    assert_eq!(events.len(), 1);
    assert!(events[0].raw_ref.is_some(), "stored");
    let Some(Body::Notice(notice)) = &events[0].body else {
        panic!("not a notice: {events:?}");
    };
    assert_eq!(notice.level(), pb::NoticeLevel::Info);
    assert_eq!(notice.text, "Now on account b");
    // The note has the keys of the contract.
    let note: Value = serde_json::from_slice(&notes::account("a", "b", "limit")).expect("JSON");
    assert_eq!(note, json!({ "bastion": "account", "from": "a", "to": "b", "by": "limit" }));
    let note: Value = serde_json::from_slice(&notes::limit_wait(5)).expect("JSON");
    assert_eq!(note, json!({ "bastion": "limit_wait", "resets_at_ms": 5 }));
}

#[test]
fn e46_a_frame_with_no_place_changes_no_limit() {
    let mut chat = Chat::new();
    chat.turn("t1");
    // A record with no place changes nothing that a stored event depends on.
    let before = chat.decoder.state();
    chat.decoder
        .push(Source::Agent, 1, rate_limit("rejected").to_string().as_bytes(), None);
    assert_eq!(chat.decoder.state(), before);
    assert!(!chat.result(error_result("You've hit your session limit")).limit);
}
