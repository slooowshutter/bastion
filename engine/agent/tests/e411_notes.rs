//! Acceptance tests of card E411 for the decoder of Claude: the notes
//! `hub_approval` (CONTRACTS-4.md section 9 rule 2) and `nested_run`
//! (section 13.2 rule 6) give their events.

use pitwall_agent::claude::decode::Decoder;
use pitwall_agent::journal::{RecordRef, Source};
use pitwall_agent::notes;
use pitwall_core::limits::JOURNAL_RECORD_HEAD;
use pitwall_protocol::pb;
use pitwall_protocol::pb::agent_event::Body;
use serde_json::{Value, json};

const BASE_MS: u64 = 1_794_000_000_000;
const PROMPT_ID: &str = "00000000-0000-4000-8000-000000000001";
const TURN_ID: &str = "10000000-0000-4000-8000-000000000001";
const REQUEST_ID: &str = "hub-6f1c2a4e-8b3d-4c5e-9f70-1a2b3c4d5e6f";

/// A decoder fed with notes of the engine, each at a new place of the journal.
struct Live {
    decoder: Decoder,
    ts_ms: u64,
    offset: u64,
}

impl Live {
    /// A process that started, and a first prompt that was delivered.
    fn in_a_turn() -> Live {
        let mut live = Live {
            decoder: Decoder::new(),
            ts_ms: BASE_MS,
            offset: 0,
        };
        let blocks = [pb::PromptBlock {
            block: Some(pb::prompt_block::Block::Text("Go".into())),
        }];
        live.note(notes::process(4242, "2.1.322", false, "a"));
        live.note(notes::prompt(PROMPT_ID, &blocks));
        live.note(notes::turn(TURN_ID, PROMPT_ID, &blocks));
        live
    }

    fn note(&mut self, note: Vec<u8>) -> Vec<pb::AgentEvent> {
        self.ts_ms += 10;
        let at = RecordRef {
            segment: 1,
            offset: self.offset,
        };
        self.offset += (JOURNAL_RECORD_HEAD + note.len()) as u64;
        self.decoder.push(Source::Engine, self.ts_ms, &note, Some(at))
    }
}

/// The session states that the events set, in order.
fn states(events: &[pb::AgentEvent]) -> Vec<pb::SessionState> {
    events
        .iter()
        .filter_map(|event| match &event.body {
            Some(Body::SessionState(changed)) => Some(changed.state()),
            _ => None,
        })
        .collect()
}

#[test]
fn e411_note_gives_approval_requested_with_server() {
    let mut live = Live::in_a_turn();
    let input = json!({"query": "open \"bugs\"", "limit": 5});
    let note = notes::hub_approval(
        REQUEST_ID,
        "mcp__pitwall__notion__search",
        "notion: search",
        "[notion] Search the pages of the workspace.",
        &input,
        "notion",
    );
    let events = live.note(note);

    let requested: Vec<&pb::AgentEvent> = events
        .iter()
        .filter(|event| matches!(event.body, Some(Body::ApprovalRequested(_))))
        .collect();
    assert_eq!(requested.len(), 1, "one approval_requested: {events:?}");
    let event = requested[0];
    assert_eq!(event.turn_id, TURN_ID);
    assert_eq!(event.item_id, "", "an engine question has no item");
    let Some(Body::ApprovalRequested(asked)) = &event.body else {
        unreachable!("filtered above");
    };
    assert_eq!(asked.request_id, REQUEST_ID);
    assert_eq!(asked.tool_name, "mcp__pitwall__notion__search");
    assert_eq!(asked.title, "notion: search");
    assert_eq!(asked.description, "[notion] Search the pages of the workspace.");
    let sent: Value = serde_json::from_str(&asked.input_json).expect("input_json is JSON");
    assert_eq!(sent, input);
    assert!(!asked.input_cut);
    assert_eq!(asked.server, "notion");
    assert_eq!(
        asked.options,
        vec![
            pb::ApprovalOption::AllowOnce as i32,
            pb::ApprovalOption::AllowAlways as i32,
            pb::ApprovalOption::Deny as i32,
        ]
    );
    assert_eq!(states(&events), vec![pb::SessionState::RequiresAction], "{events:?}");

    // The owner answers "Always": the question is resolved, and the chat no longer waits.
    let answered = live.note(notes::approval(REQUEST_ID, pb::ApprovalOutcome::AllowAlways, pb::ApprovalBy::User));
    let resolved: Vec<&pb::ApprovalResolved> = answered
        .iter()
        .filter_map(|event| match &event.body {
            Some(Body::ApprovalResolved(resolved)) => Some(resolved),
            _ => None,
        })
        .collect();
    assert_eq!(
        resolved,
        vec![&pb::ApprovalResolved {
            request_id: REQUEST_ID.into(),
            outcome: pb::ApprovalOutcome::AllowAlways as i32,
            by: pb::ApprovalBy::User as i32,
        }]
    );
    assert_eq!(states(&answered).last(), Some(&pb::SessionState::Running), "{answered:?}");
}

#[test]
fn e411_note_nested_run_gives_event() {
    let mut live = Live::in_a_turn();
    let note = notes::nested_run(
        "20000000-0000-4000-8000-000000000002",
        "opencode",
        "claude-haiku-5-5",
        "Fix the failing test",
    );
    let events = live.note(note);
    let runs: Vec<&pb::NestedRun> = events
        .iter()
        .filter_map(|event| match &event.body {
            Some(Body::NestedRun(run)) => Some(run),
            _ => None,
        })
        .collect();
    assert_eq!(
        runs,
        vec![&pb::NestedRun {
            chat_id: "20000000-0000-4000-8000-000000000002".into(),
            agent: "opencode".into(),
            model: "claude-haiku-5-5".into(),
            title: "Fix the failing test".into(),
        }],
        "{events:?}"
    );

    // An empty model (the default of the agent) stays empty.
    let events = live.note(notes::nested_run("20000000-0000-4000-8000-000000000003", "claude", "", "Second"));
    let run = events
        .iter()
        .find_map(|event| match &event.body {
            Some(Body::NestedRun(run)) => Some(run.clone()),
            _ => None,
        })
        .expect("a nested_run event");
    assert_eq!(run.model, "");
    assert_eq!(run.agent, "claude");
    assert_eq!(run.title, "Second");
}

#[test]
fn e411_note_hub_approval_with_no_turn_does_not_wait() {
    // The process started, and no turn is open: the engine asks nothing then,
    // and a note that comes anyway leaves the chat idle.
    let mut live = Live::in_a_turn();
    live.note(notes::exit(Some(0), None, "idle"));
    let note = notes::hub_approval(
        REQUEST_ID,
        "mcp__pitwall__notion__search",
        "notion: search",
        "",
        &json!({}),
        "notion",
    );
    let events = live.note(note);
    assert!(
        events.iter().any(|event| matches!(event.body, Some(Body::ApprovalRequested(_)))),
        "{events:?}"
    );
    assert_eq!(states(&events), Vec::<pb::SessionState>::new(), "{events:?}");
}
