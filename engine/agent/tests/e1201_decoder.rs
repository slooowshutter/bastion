//! Tests of card E1201 in the Claude decoder: the login that failed on host
//! 14 on 21 Nov (`tests/fixtures/claude-stream/auth-expired.frames.jsonl`,
//! CONTRACTS-12.md section 7), and the note `start_steps` (2.3).

use bastion_agent::claude::decode::Decoder;
use bastion_agent::{RecordRef, Source, notes};
use bastion_protocol::pb;
use bastion_protocol::pb::agent_event::Body;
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

/// The last frames of a real chat of host 14 that hit the weekly limit on
/// 22 Nov (journal `a362ee8e-…/000001.seg`, records 21 to 23): a
/// `rate_limit_event` rejected, the `<synthetic>` text of the limit, and a
/// `result` with the subtype `success` and `is_error` true.
const WEEKLY_LIMIT: &str = r#"{"type":"rate_limit_event","rate_limit_info":{"status":"rejected","resetsAt":1795384800,"rateLimitType":"seven_day","overageStatus":"rejected","overageDisabledReason":"org_level_disabled","isUsingOverage":false,"unifiedWindows":{"seven_day":{"utilization":1,"resetsAt":1795384800,"status":"rejected","surpassedThreshold":1}}},"uuid":"0aae4b5c-06fb-4a69-b860-db690d050ce7","session_id":"4b8e7627-7029-474d-867b-b0e330e1b4bc"}
{"type":"assistant","message":{"diagnostics":null,"id":"2818b69d-f91a-4386-aa94-7559e4194525","container":null,"model":"<synthetic>","role":"assistant","stop_details":null,"stop_reason":"stop_sequence","stop_sequence":"","type":"message","usage":{"output_tokens_details":null,"input_tokens":0,"output_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":0,"server_tool_use":{"web_search_requests":0,"web_fetch_requests":0},"service_tier":null,"cache_creation":{"ephemeral_1h_input_tokens":0,"ephemeral_5m_input_tokens":0},"inference_geo":null,"iterations":null,"speed":null,"fallback_credit":null},"content":[{"type":"text","text":"You've hit your weekly limit · resets 11pm (Europe/Paris)"}],"context_management":null},"parent_tool_use_id":null,"session_id":"4b8e7627-7029-474d-867b-b0e330e1b4bc","uuid":"cccc7b84-ad4f-45d3-82eb-185fa5979e35","timestamp":"2026-11-22T17:52:40.658Z","error":"rate_limit","request_id":"req_011ChJPk2PV3MgRFeYVTpkEC","is_api_error_message":true,"api_error_status":429,"api_error":"usage_limit_reached","api_error_params":{"rate_limit_info":{"status":"rejected","resetsAt":1795384800,"rateLimitType":"seven_day","overageStatus":"rejected","overageDisabledReason":"org_level_disabled","isUsingOverage":false}},"api_error_type":"rate_limit_error","api_error_origin":"first_party"}
{"duration_api_ms":0,"stop_reason":"stop_sequence","session_id":"4b8e7627-7029-474d-867b-b0e330e1b4bc","total_cost_usd":0,"usage":{"output_tokens_details":{"thinking_tokens":0},"input_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":0,"output_tokens":0,"server_tool_use":{"web_search_requests":0,"web_fetch_requests":0},"service_tier":"standard","cache_creation":{"ephemeral_1h_input_tokens":0,"ephemeral_5m_input_tokens":0},"inference_geo":"","iterations":[],"speed":"standard","fallback_credit":null},"modelUsage":{},"permission_denials":[],"terminal_reason":"api_error","fast_mode_state":"off","fast_mode_disabled_reason":"sdk_opt_in_required","subagent_stats":{"spawned":0,"requested":{"background":0,"foreground":0,"unset":0},"started_in_background":0,"max_depth":0,"spawned_by_subagents":0,"completed":0,"failed":0,"killed":{"parent":0,"user":0,"system":0},"refused":{"depth_limit":0,"concurrency_limit":0,"budget":0},"by_type":{}},"safety_stops":0,"is_error":true,"num_turns":1,"subtype":"success","api_error_status":429,"api_error_type":"rate_limit_error","api_error_origin":"first_party","api_error":"usage_limit_reached","result":"You've hit your weekly limit · resets 11pm (Europe/Paris)","type":"result","duration_ms":1397,"uuid":"5cc4bafd-83aa-498a-b8dd-440264893cbe","begun_message_ids":[],"queued_turn_count":0,"result_index":0,"model_usage_since_last_result":{},"credential_expires_at":"2026-12-19T19:30:42.786Z"}
"#;

/// CONTRACTS-12.md 7.2 as changed: a `result` with `is_error` of a turn
/// that ended at a usage limit keeps the status of before part 12
/// (`COMPLETED` for the subtype `success`), so the limit wait and its
/// notifications do not change. The same `result` at no limit is `FAILED`.
#[test]
fn e1201_an_error_result_at_a_usage_limit_keeps_its_status_of_before() {
    let turn = |chat: &mut Chat| {
        chat.note(process("charlot", "a"));
        let blocks = [pb::PromptBlock {
            block: Some(pb::prompt_block::Block::Text("Hi".into())),
        }];
        chat.push(Source::Engine, &notes::turn("t1", "p1", &blocks));
    };
    let ended = |events: &[pb::AgentEvent]| {
        events
            .iter()
            .find_map(|event| match &event.body {
                Some(Body::TurnCompleted(completed)) => Some(completed.clone()),
                _ => None,
            })
            .expect("a turn end")
    };
    let mut chat = Chat::new();
    turn(&mut chat);
    let mut events = Vec::new();
    for line in WEEKLY_LIMIT.lines() {
        events.extend(chat.push(Source::Agent, line.as_bytes()));
    }
    let completed = ended(&events);
    assert!(completed.limit, "the weekly limit of the recording");
    assert_eq!(completed.status(), pb::TurnStatus::Completed, "the status of before part 12");
    assert_eq!((completed.error_category.as_str(), completed.error_message.as_str()), ("", ""));
    // No `rate_limit_event` rejected, and a text that names no usage limit:
    // the same `result` ends no turn at a limit, and is never COMPLETED.
    let mut other = Chat::new();
    turn(&mut other);
    let result = WEEKLY_LIMIT.lines().last().expect("the result");
    let completed = ended(&other.push(Source::Agent, result.as_bytes()));
    assert!(!completed.limit);
    assert_eq!(completed.status(), pb::TurnStatus::Failed);
    assert_eq!(completed.error_message, "You've hit your weekly limit · resets 11pm (Europe/Paris)");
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
