//! Acceptance tests of card E52: the decoder of an ACP agent
//! (CONTRACTS-5.md sections 8, 4.4, 9.3, 12.1 and the numbers of 12.5),
//! against the recordings of `opencode acp` 1.18.28
//! (`tests/fixtures/opencode-acp/`), played as the session manager plays a
//! chat (`replay/mod.rs`).

mod replay;

use bastion_agent::decode::{AgentKind, AnyDecoder, DecodeError};
use bastion_agent::journal::Source;
use bastion_agent::notes;
use bastion_core::limits::{APPROVAL_CHOICES_MAX, EVENT_NAME_MAX_BYTES, ITEM_TEXT_EVENT_MAX_BYTES};
use bastion_protocol::pb;
use replay::*;
use serde_json::{Value, json};

const ACP: AgentKind = AgentKind::Acp;
const DEEPSEEK: &str = "opencode/deepseek-v4.1-flash-free";
const SEVEN: [&str; 7] = [
    "text",
    "permission-allow",
    "permission-deny",
    "permission-edit",
    "cancel",
    "load",
    "hub-resume",
];

fn run(name: &str) -> (Vec<Rec>, Run) {
    let records = scenario(ACP, name);
    let run = play(ACP, &records);
    (records, run)
}

fn stored_kinds(events: &[pb::AgentEvent]) -> Vec<&'static str> {
    events.iter().filter(|event| event.raw_ref.is_some()).map(kind).collect()
}

/// A decoder after `initialize`, `session/new` (session `s`, model `m`)
/// and the note `process`.
fn with_session() -> Live {
    let mut live = Live::new(ACP);
    live.note(notes::process(1, "1.18.28", false, "a"));
    live.sent(&json!({"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}));
    live.agent(&json!({"jsonrpc":"2.0","id":1,"result":{"protocolVersion":1,"agentCapabilities":{"promptCapabilities":{"image":false}},"agentInfo":{"version":"9"}}}));
    live.sent(&json!({"jsonrpc":"2.0","id":2,"method":"session/new","params":{"cwd":"/w","mcpServers":[]}}));
    live.agent(&json!({"jsonrpc":"2.0","id":2,"result":{"sessionId":"s","configOptions":[
        {"id":"model","category":"model","type":"select","currentValue":"m","options":[{"value":"m","name":"M"}]}]}}));
    live
}

fn update(update: Value) -> Value {
    json!({"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"s","update":update}})
}

// ------------------------------------------------------------ the session

#[test]
fn e52_text_the_session_starts_and_the_model_change_restarts_it() {
    let (_, run) = run("text");
    assert!(run.of("frame:1:1").is_empty(), "the answer to initialize gives nothing");
    let events = run.of("frame:1:2");
    assert_eq!(kinds(events), ["session_started", "session_state"]);
    let started = session_started(&events[0]);
    assert_eq!(started.native_session_id, "ses_e2fa67ab5ffe7fNyP9WfSsYc53");
    assert_eq!(started.agent_version, "1.18.28");
    assert_eq!(started.model, "opencode/big-pickle");
    assert_eq!(started.permission_mode, "build");
    assert_eq!(started.capabilities, ["images", "model_list"]);
    assert_eq!(state_of(&events[1]), pb::SessionState::Idle);

    let changed = run.of("frame:1:3");
    assert_eq!(kinds(changed), ["session_started", "session_state"]);
    let again = session_started(&changed[0]);
    assert_eq!(again.native_session_id, "ses_e2fa67ab5ffe7fNyP9WfSsYc53");
    assert_eq!(again.model, DEEPSEEK);
    assert_eq!(
        again.capabilities,
        ["images", "model_list", "effort"],
        "the effort option came with the model"
    );

    let commands = run.of("frame:1:4");
    assert_eq!(kinds(commands), ["session_started"]);
    let listed = session_started(&commands[0]);
    assert_eq!(listed.commands, ["agent-desktop", "ask-matt", "built-in-browser"]);
    assert_eq!(listed.model, DEEPSEEK);
    assert_eq!(listed.native_session_id, "ses_e2fa67ab5ffe7fNyP9WfSsYc53");
    assert!(changed.iter().chain(commands).all(|event| event.raw_ref.is_some()));
}

#[test]
fn e52_text_one_chunk_is_one_answer_closed_by_the_answer_to_the_prompt() {
    let (_, run) = run("text");
    let chunk = run.of("frame:1:5");
    assert_eq!(kinds(chunk), ["item_started", "item_delta"]);
    assert!(chunk.iter().all(|event| event.raw_ref.is_none()), "transient");
    assert_eq!(chunk[0].item_id, "msg_1d0598785001jjmOyC4iVrzR4N/0");
    assert_eq!(item(&chunk[0]).kind(), pb::ItemKind::AssistantText);
    // usage_update does not close the part.
    let usage_events = run.of("frame:1:6");
    assert_eq!(stored_kinds(usage_events), ["usage_updated"]);
    assert_eq!(usage(&usage_events[0]).context_used, Some(16_904));
    assert_eq!(usage(&usage_events[0]).model, DEEPSEEK);

    let end = run.of("frame:1:7");
    assert_eq!(kinds(end), ["item_completed", "usage_updated", "turn_completed", "session_state"]);
    let answer = item(&end[0]);
    assert_eq!(answer.item_id, "msg_1d0598785001jjmOyC4iVrzR4N/0");
    assert_eq!(answer.text, "pong");
    assert_eq!(answer.model, DEEPSEEK);
    assert!(end[0].raw_ref.is_some(), "stored, with the place of the record that closed it");
    let finished = turn_completed(&end[2]);
    assert_eq!(finished.status(), pb::TurnStatus::Completed);
    // 36.795 s, the answer, minus 17.363 s... the turn note came with the sent prompt.
    assert!(finished.duration_ms.is_some());
    assert!(!finished.limit);
    assert_eq!(state_of(&end[3]), pb::SessionState::Idle);
}

#[test]
fn e52_the_duration_is_the_time_from_the_turn_note_to_the_answer() {
    let mut live = with_session();
    live.turn(1);
    let start = live.ts_ms;
    live.sent(&json!({"jsonrpc":"2.0","id":3,"method":"session/prompt","params":{"sessionId":"s","prompt":[]}}));
    live.agent(&update(
        json!({"sessionUpdate":"agent_message_chunk","messageId":"m1","content":{"type":"text","text":"hi"}}),
    ));
    let events = live.agent(
        &json!({"jsonrpc":"2.0","id":3,"result":{"stopReason":"end_turn","usage":{"inputTokens":1,"outputTokens":1,"totalTokens":2}}}),
    );
    let end = events.iter().find(|event| kind(event) == "turn_completed").expect("the end");
    assert_eq!(turn_completed(end).duration_ms, Some(live.ts_ms - start));
}

// ------------------------------------------------------------ 12.5

/// (scenario, turn, input_new, cache_read, cache_write, output, reasoning, sum)
const TURNS: [(&str, usize, [u64; 5], u64); 5] = [
    ("text", 1, [15_112, 1_792, 0, 4, 0], 16_908),
    ("cancel", 2, [96, 17_024, 0, 4, 0], 17_124),
    ("load", 1, [16_904, 0, 0, 2, 0], 16_906),
    ("load", 2, [14_878, 2_048, 0, 5, 0], 16_931),
    ("hub-resume", 2, [14_789, 2_432, 0, 10, 0], 17_231),
];

#[test]
fn e52_the_usage_of_each_turn_with_no_tool_call_is_the_numbers_of_12_5() {
    for (name, number, buckets, sum) in TURNS {
        let (_, run) = run(name);
        let entry = turn_usage(&run.stored(), number).unwrap_or_else(|| panic!("{name}: turn {number} has no usage"));
        assert_eq!(entry.model, DEEPSEEK, "{name} {number}");
        let got = [entry.input_new, entry.cache_read, entry.cache_write, entry.output, entry.reasoning];
        assert_eq!(
            got,
            buckets.map(Some),
            "{name} turn {number}: a missing key is 0 when the total leaves no room"
        );
        assert_eq!(buckets.iter().sum::<u64>(), sum, "{name} turn {number}");
        assert_eq!(entry.context_window, Some(200_000), "{name} {number}");
        assert_eq!(entry.cost_reported_usd, Some(0.0), "{name} {number}: USD, 0 in every recording");
    }
}

#[test]
fn e52_a_turn_with_a_tool_call_has_no_token_numbers() {
    for (name, number) in [
        ("permission-allow", 1),
        ("permission-deny", 1),
        ("permission-edit", 1),
        ("hub-resume", 1),
    ] {
        let (_, run) = run(name);
        let entry = turn_usage(&run.stored(), number).unwrap_or_else(|| panic!("{name}: no usage"));
        assert_eq!(entry.model, DEEPSEEK, "{name}");
        assert_eq!(
            [entry.input_new, entry.cache_read, entry.cache_write, entry.output, entry.reasoning],
            [None; 5],
            "{name}: not reported"
        );
        assert_eq!(entry.context_window, Some(200_000), "{name}");
        assert_eq!(entry.cost_reported_usd, Some(0.0), "{name}");
    }
}

#[test]
fn e52_a_missing_key_is_not_set_when_the_total_has_room_for_it() {
    let mut live = with_session();
    live.turn(1);
    live.sent(&json!({"jsonrpc":"2.0","id":3,"method":"session/prompt","params":{"sessionId":"s","prompt":[]}}));
    let events = live.agent(&json!({"jsonrpc":"2.0","id":3,"result":{"stopReason":"end_turn","usage":{"inputTokens":10,"outputTokens":5,"totalTokens":40,"cachedReadTokens":20}}}));
    let usage_event = events
        .iter()
        .find(|event| kind(event) == "usage_updated")
        .expect("the usage of the turn");
    let entry = &usage(usage_event).turn[0];
    assert_eq!(entry.input_new, Some(10));
    assert_eq!(entry.cache_read, Some(20));
    assert_eq!(entry.output, Some(5));
    assert_eq!(entry.cache_write, None, "40 is more than 35: the missing keys are not known");
    assert_eq!(entry.reasoning, None);
}

#[test]
fn e52_the_cost_of_a_turn_is_the_difference_of_the_running_cost() {
    let mut live = with_session();
    let cost = |amount: f64, currency: &str| {
        update(json!({"sessionUpdate":"usage_update","used":5,"size":100,"cost":{"amount":amount,"currency":currency}}))
    };
    let turn = |live: &mut Live, number: usize, id: u64, amount: f64, currency: &str| -> pb::ModelUsage {
        live.turn(number);
        live.sent(&json!({"jsonrpc":"2.0","id":id,"method":"session/prompt","params":{"sessionId":"s","prompt":[]}}));
        live.agent(&cost(amount, currency));
        let events = live.agent(
            &json!({"jsonrpc":"2.0","id":id,"result":{"stopReason":"end_turn","usage":{"inputTokens":1,"outputTokens":1,"totalTokens":2}}}),
        );
        let found = events.iter().find(|event| kind(event) == "usage_updated").expect("usage");
        usage(found).turn[0].clone()
    };
    assert_eq!(
        turn(&mut live, 1, 3, 0.25, "USD").cost_reported_usd,
        Some(0.25),
        "the first counts from 0"
    );
    assert_eq!(turn(&mut live, 2, 4, 0.75, "USD").cost_reported_usd, Some(0.5));
    assert_eq!(
        turn(&mut live, 3, 5, 0.1, "USD").cost_reported_usd,
        Some(0.1),
        "below zero: the value of the frame"
    );
    assert_eq!(turn(&mut live, 4, 6, 0.2, "EUR").cost_reported_usd, None, "not USD");
}

/// One turn of the native session `session` with a `usage_update` of
/// `amount` USD: its `cost_reported_usd`.
fn cost_turn(live: &mut Live, session: &str, number: usize, id: u64, amount: f64) -> Option<f64> {
    live.turn(number);
    live.sent(&json!({"jsonrpc":"2.0","id":id,"method":"session/prompt","params":{"sessionId":session,"prompt":[]}}));
    live.agent(
        &json!({"jsonrpc":"2.0","method":"session/update","params":{"sessionId":session,"update":
        {"sessionUpdate":"usage_update","used":5,"size":100,"cost":{"amount":amount,"currency":"USD"}}}}),
    );
    let events = live.agent(
        &json!({"jsonrpc":"2.0","id":id,"result":{"stopReason":"end_turn","usage":{"inputTokens":1,"outputTokens":1,"totalTokens":2}}}),
    );
    let found = events.iter().find(|event| kind(event) == "usage_updated").expect("usage");
    usage(found).turn[0].cost_reported_usd
}

#[test]
fn e52_the_cost_baseline_is_of_the_same_native_session() {
    let options = json!([{"id":"model","category":"model","type":"select","currentValue":"m","options":[{"value":"m","name":"M"}]}]);
    let mut live = with_session();
    assert_eq!(cost_turn(&mut live, "s", 1, 3, 0.25), Some(0.25), "the first counts from 0");
    // A second process resumes the same session: the baseline is kept.
    live.note(notes::process(2, "1.18.28", true, "a"));
    live.sent(&json!({"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}));
    live.agent(&json!({"jsonrpc":"2.0","id":1,"result":{"protocolVersion":1,"agentCapabilities":{"promptCapabilities":{"image":false}},"agentInfo":{"version":"9"}}}));
    live.sent(&json!({"jsonrpc":"2.0","id":2,"method":"session/resume","params":{"sessionId":"s","cwd":"/w","mcpServers":[]}}));
    live.agent(&json!({"jsonrpc":"2.0","id":2,"result":{"configOptions":options}}));
    assert_eq!(cost_turn(&mut live, "s", 2, 3, 0.75), Some(0.5), "0.75 - 0.25 in the session s");
    // A new session: no subtraction across sessions.
    live.note(notes::process(3, "1.18.28", false, "a"));
    live.sent(&json!({"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}));
    live.agent(&json!({"jsonrpc":"2.0","id":1,"result":{"protocolVersion":1,"agentCapabilities":{"promptCapabilities":{"image":false}},"agentInfo":{"version":"9"}}}));
    live.sent(&json!({"jsonrpc":"2.0","id":2,"method":"session/new","params":{"cwd":"/w","mcpServers":[]}}));
    live.agent(&json!({"jsonrpc":"2.0","id":2,"result":{"sessionId":"s2","configOptions":options}}));
    assert_eq!(
        cost_turn(&mut live, "s2", 3, 3, 1.0),
        Some(1.0),
        "the new session counts from 0, not 1.0 - 0.75"
    );
    assert_eq!(cost_turn(&mut live, "s2", 4, 4, 1.25), Some(0.25));
}

#[test]
fn e52_a_usage_update_of_zero_gives_no_event() {
    let mut live = with_session();
    live.turn(1);
    assert!(
        live.agent(&update(
            json!({"sessionUpdate":"usage_update","used":0,"size":5,"cost":{"amount":0,"currency":"USD"}})
        ))
        .is_empty()
    );
}

// ------------------------------------------------------------ cancel

#[test]
fn e52_cancel_the_text_that_came_is_kept_and_the_turn_is_interrupted() {
    let (_, run) = run("cancel");
    // The thought part closes at the first chunk of the answer.
    let first_text = run.of("frame:1:11");
    assert_eq!(stored_kinds(first_text), ["item_completed"]);
    let thought = item(&first_text[0]);
    assert_eq!(thought.item_id, "msg_1d05bd7ce001IrmFG8xxMc57nD/0");
    assert_eq!(thought.kind(), pb::ItemKind::Reasoning);
    assert_eq!(
        thought.text,
        "The user wants an essay about the history of tea, about 800 words, plain text, no tools. Just write it directly.\n\nLet me write a well-structured ~800 word essay."
    );
    // A thought and the text of one answer share a messageId: two parts.
    assert_eq!(
        first_text
            .iter()
            .filter(|e| e.raw_ref.is_none())
            .map(|e| e.item_id.clone())
            .collect::<Vec<_>>()[0],
        "msg_1d05bd7ce001IrmFG8xxMc57nD/1"
    );

    assert!(run.of("frame:1:24").is_empty(), "used 0 after a cancel: no event");
    let end = run.of("frame:1:25");
    assert_eq!(
        kinds(end),
        ["item_completed", "turn_completed", "session_state"],
        "no usage entry for a cancelled turn"
    );
    let kept = item(&end[0]);
    assert_eq!(kept.item_id, "msg_1d05bd7ce001IrmFG8xxMc57nD/1");
    assert!(kept.text.starts_with("The history of tea begins, according to Chinese legend"));
    assert!(
        kept.text
            .ends_with(" first learned to cultivate it deliberately and to process its")
    );
    assert_eq!(turn_completed(&end[1]).status(), pb::TurnStatus::Interrupted);

    let stored = run.stored();
    assert_eq!(end_of_turn(&stored, 2).status(), pb::TurnStatus::Completed);
    let pong = completions(&stored, "msg_1d05c01b3001348hh2Gjw10Elo/0");
    assert_eq!(pong.len(), 1);
    assert_eq!(pong[0].text, "pong");
}

#[test]
fn e52_a_long_part_keeps_its_start() {
    let mut live = with_session();
    live.turn(1);
    let piece = "é".repeat(1_000);
    let mut sent = 0;
    while sent <= ITEM_TEXT_EVENT_MAX_BYTES {
        live.agent(&update(
            json!({"sessionUpdate":"agent_message_chunk","messageId":"m1","content":{"type":"text","text":piece}}),
        ));
        sent += piece.len();
    }
    let events = live.agent(&update(
        json!({"sessionUpdate":"tool_call","toolCallId":"c1","title":"bash","kind":"execute","status":"pending","rawInput":{}}),
    ));
    let closed = item(&events[0]);
    assert_eq!(closed.item_id, "m1/0");
    assert!(closed.text_cut);
    assert!(closed.text.len() <= ITEM_TEXT_EVENT_MAX_BYTES);
    assert!(closed.text.len() > ITEM_TEXT_EVENT_MAX_BYTES - 4, "it keeps as much as fits");
    assert!(closed.text.chars().all(|c| c == 'é'));
}

// ------------------------------------------------------------ tools and approvals

const ALLOWED: &str = "call_5a31a2ed044848bc94c9f140";

#[test]
fn e52_permission_allow_the_call_from_pending_to_completed() {
    let (_, run) = run("permission-allow");
    let stored = run.stored();
    let calls = completions(&stored, ALLOWED);
    assert_eq!(calls.len(), 3, "PENDING, RUNNING at the first in_progress, then COMPLETED");
    assert_eq!(calls[0].status(), pb::ToolStatus::Pending);
    assert_eq!(calls[0].name, "bash");
    assert_eq!(calls[0].tool_kind(), pb::ToolKind::Execute);
    assert_eq!(
        parsed(&calls[0].input_json),
        json!({"cwd": "/private/tmp/pw-p5rec/acp-permission-allow"})
    );
    assert_eq!(calls[1].status(), pb::ToolStatus::Running);
    assert_eq!(calls[1].title, "python3 -c 'print(6*7)'");
    assert_eq!(
        parsed(&calls[1].input_json),
        json!({"command": "python3 -c 'print(6*7)'", "cwd": "/private/tmp/pw-p5rec/acp-permission-allow"})
    );
    assert_eq!(calls[2].status(), pb::ToolStatus::Completed);
    assert_eq!(calls[2].output, "42\n");
    assert!(
        run.of("frame:1:8").iter().all(|event| kind(event) != "item_completed"),
        "a later in_progress gives none"
    );
}

#[test]
fn e52_permission_allow_the_request_is_a_card_with_the_choices_of_the_agent() {
    let (_, run) = run("permission-allow");
    let events = run.of("frame:1:7");
    assert_eq!(kinds(events), ["approval_requested", "item_updated", "session_state"]);
    let asked = approval(&events[0]);
    assert_eq!(asked.request_id, "1:0");
    assert_eq!(events[0].item_id, ALLOWED);
    assert_eq!(asked.tool_name, "bash");
    assert_eq!(asked.title, "python3 -c 'print(6*7)'");
    assert_eq!(asked.description, "");
    assert_eq!(parsed(&asked.input_json), json!({"command": "python3 -c 'print(6*7)'"}));
    let choices: Vec<(String, String, pb::ApprovalOption)> = asked
        .choices
        .iter()
        .map(|choice| (choice.id.clone(), choice.label.clone(), choice.kind()))
        .collect();
    assert_eq!(
        choices,
        [
            ("once".to_string(), "Allow once".to_string(), pb::ApprovalOption::AllowOnce),
            ("always".to_string(), "Always allow".to_string(), pb::ApprovalOption::AllowSession),
            ("reject".to_string(), "Reject".to_string(), pb::ApprovalOption::Deny),
        ]
    );
    assert_eq!(
        asked.options().collect::<Vec<_>>(),
        [
            pb::ApprovalOption::AllowOnce,
            pb::ApprovalOption::AllowSession,
            pb::ApprovalOption::Deny
        ]
    );
    assert_eq!(item(&events[1]).status(), pb::ToolStatus::AwaitingApproval);
    assert_eq!(state_of(&events[2]), pb::SessionState::RequiresAction);
}

#[test]
fn e52_permission_deny_the_call_is_declined_and_the_turn_completes_with_no_text() {
    let (_, run) = run("permission-deny");
    let stored = run.stored();
    let calls = completions(&stored, "call_00_w9j40035mdkus0rkcxzr5ov3");
    let last = calls.last().expect("the call");
    assert_eq!(last.status(), pb::ToolStatus::Declined);
    assert_eq!(last.output, "The user rejected permission to use this specific tool call.");
    assert_eq!(end_of_turn(&stored, 1).status(), pb::TurnStatus::Completed);
    assert!(
        !stored
            .iter()
            .any(|event| kind(event) == "item_completed" && item(event).kind() == pb::ItemKind::AssistantText)
    );
}

#[test]
fn e52_permission_edit_the_write_request_gives_nothing() {
    let (_, run) = run("permission-edit");
    assert!(run.of("frame:1:8").is_empty(), "fs/write_text_file is expected");
    let asked = run.of("frame:1:7");
    let request = approval(&asked[0]);
    assert_eq!(request.tool_name, "write");
    assert_eq!(request.title, "/private/tmp/pw-p5rec/acp-permission-edit/hello.txt");
    assert!(
        parsed(&request.input_json)["diff"]
            .as_str()
            .expect("the diff")
            .contains("+patch test")
    );
    let calls = completions(&run.stored(), "call_00_ET_Ik7GVeo6tDSq9AhGrqzU6028");
    assert_eq!(calls[0].tool_kind(), pb::ToolKind::Edit);
    assert_eq!(calls.last().expect("done").status(), pb::ToolStatus::Completed);
    assert_eq!(calls.last().expect("done").output, "Wrote file successfully.");
}

#[test]
fn e52_hub_resume_the_hub_tool_is_named_for_the_hub() {
    let (_, run) = run("hub-resume");
    let calls = completions(&run.stored(), "call_9b1adf5307d1464fa94ba279");
    assert_eq!(calls[0].name, "mcp__bastion__workspace_info");
    assert_eq!(calls[0].tool_kind(), pb::ToolKind::Mcp);
    let done = calls.last().expect("done");
    assert_eq!(done.status(), pb::ToolStatus::Completed);
    assert!(done.output.contains("branch: quince-branch"));
    // Process 2: session/resume, and the session ID comes from the sent request.
    let resumed = run.of("frame:2:14");
    assert_eq!(kinds(resumed), ["session_started", "session_state"]);
    assert_eq!(session_started(&resumed[0]).native_session_id, "ses_e2f21a4eeffewnpUFLRsL0OAbR");
    assert_eq!(session_started(&resumed[0]).model, DEEPSEEK);
    let answer = completions(&run.stored(), "msg_1d0dfd362001SnHESbhflAzKm2/0");
    assert_eq!(answer[0].text, "quince-branch quince-41");
}

#[test]
fn e52_load_the_history_gives_no_event_and_session_list_is_raw() {
    let (_, run) = run("load");
    assert!(run.of("frame:2:9").is_empty(), "the history of session/load");
    assert!(run.of("frame:2:10").is_empty());
    let loaded = run.of("frame:2:11");
    assert_eq!(kinds(loaded), ["session_started", "session_state"]);
    assert_eq!(session_started(&loaded[0]).native_session_id, "ses_e2fa3af45ffeVnf6N7e4NZqpNM");
    let word = completions(&run.stored(), "msg_1d05ccffc001OPXxEuhveG6KdU/0");
    assert_eq!(word[0].text, "marmalade");
    let listed = run.of("frame:3:22");
    assert_eq!(kinds(listed), ["raw"]);
    assert_eq!(raw_type(&listed[0]), "response/session/list");
}

fn asked_with(options: Value) -> pb::ApprovalRequested {
    let mut live = with_session();
    live.turn(1);
    let events = live.agent(
        &json!({"jsonrpc":"2.0","id":7,"method":"session/request_permission","params":{"sessionId":"s",
        "toolCall":{"toolCallId":"c9","title":"t","rawInput":{}},"options":options}}),
    );
    approval(&events[0]).clone()
}

#[test]
fn e52_a_request_with_no_usable_choice_has_one_deny() {
    for options in [json!([]), json!([{"optionId":"x","kind":"something_else","name":"X"}]), json!(null)] {
        let asked = asked_with(options.clone());
        assert!(asked.choices.is_empty(), "{options}");
        assert_eq!(asked.options().collect::<Vec<_>>(), [pb::ApprovalOption::Deny], "{options}");
    }
}

#[test]
fn e52_choices_are_cut_at_their_limits() {
    let long = "x".repeat(EVENT_NAME_MAX_BYTES + 10);
    let many: Vec<Value> = (0..APPROVAL_CHOICES_MAX + 2)
        .map(|n| json!({"optionId": format!("{long}{n}"), "kind": "reject_always", "name": long}))
        .collect();
    let asked = asked_with(Value::Array(many));
    assert_eq!(asked.choices.len(), APPROVAL_CHOICES_MAX);
    assert!(
        asked
            .choices
            .iter()
            .all(|choice| choice.id.len() <= EVENT_NAME_MAX_BYTES && choice.label.len() <= EVENT_NAME_MAX_BYTES)
    );
    assert_eq!(asked.options().collect::<Vec<_>>(), [pb::ApprovalOption::Deny], "each kind once");
    let exact: Vec<Value> = (0..APPROVAL_CHOICES_MAX)
        .map(|n| json!({"optionId": format!("o{n}"), "kind": "allow_once", "name": "A"}))
        .collect();
    assert_eq!(asked_with(Value::Array(exact)).choices.len(), APPROVAL_CHOICES_MAX);
}

#[test]
fn e52_the_kinds_of_an_acp_tool() {
    let mut live = with_session();
    live.turn(1);
    for (acp, ours) in [
        ("read", pb::ToolKind::Read),
        ("edit", pb::ToolKind::Edit),
        ("delete", pb::ToolKind::Edit),
        ("move", pb::ToolKind::Edit),
        ("search", pb::ToolKind::Search),
        ("execute", pb::ToolKind::Execute),
        ("fetch", pb::ToolKind::Fetch),
        ("think", pb::ToolKind::Other),
        ("other", pb::ToolKind::Other),
    ] {
        let events = live.agent(&update(
            json!({"sessionUpdate":"tool_call","toolCallId":format!("c-{acp}"),"title":"x","kind":acp,"status":"pending","rawInput":{}}),
        ));
        assert_eq!(item(&events[0]).tool_kind(), ours, "{acp}");
    }
    let unknown = live.agent(&update(
        json!({"sessionUpdate":"tool_call_update","toolCallId":"nobody","status":"completed","content":[]}),
    ));
    let call = item(&unknown[0]);
    assert_eq!(call.name, "");
    assert_eq!(call.tool_kind(), pb::ToolKind::Other);
    assert_eq!(call.status(), pb::ToolStatus::Completed);
}

#[test]
fn e52_the_end_of_a_turn_cancels_what_is_open_in_order() {
    let mut live = with_session();
    live.turn(1);
    live.sent(&json!({"jsonrpc":"2.0","id":3,"method":"session/prompt","params":{"sessionId":"s","prompt":[]}}));
    live.agent(&update(
        json!({"sessionUpdate":"agent_thought_chunk","messageId":"m1","content":{"type":"text","text":"hm"}}),
    ));
    live.agent(&update(
        json!({"sessionUpdate":"tool_call","toolCallId":"c1","title":"bash","kind":"execute","status":"pending","rawInput":{}}),
    ));
    live.agent(&json!({"jsonrpc":"2.0","id":0,"method":"session/request_permission","params":{"sessionId":"s","toolCall":{"toolCallId":"c1","title":"ls","rawInput":{}},"options":[]}}));
    let events = live.agent(&json!({"jsonrpc":"2.0","id":3,"result":{"stopReason":"max_turn_requests","usage":{"inputTokens":1,"outputTokens":1,"totalTokens":2}}}));
    assert_eq!(
        kinds(&events),
        [
            "item_completed",
            "approval_resolved",
            "usage_updated",
            "turn_completed",
            "session_state"
        ]
    );
    assert_eq!(item(&events[0]).status(), pb::ToolStatus::Cancelled);
    assert_eq!(turn_completed(&events[3]).status(), pb::TurnStatus::MaxTurns);
    let other = {
        let mut live = with_session();
        live.turn(1);
        live.sent(&json!({"jsonrpc":"2.0","id":3,"method":"session/prompt","params":{"sessionId":"s","prompt":[]}}));
        live.agent(&json!({"jsonrpc":"2.0","id":3,"result":{"stopReason":"refusal"}}))
    };
    let end = other.iter().find(|event| kind(event) == "turn_completed").expect("the end");
    assert_eq!(turn_completed(end).status(), pb::TurnStatus::Failed);
    assert_eq!(turn_completed(end).error_category, "agent");
    assert_eq!(turn_completed(end).error_message, "refusal");
}

#[test]
fn e52_an_error_answer_to_the_prompt_fails_the_turn() {
    let mut live = with_session();
    live.turn(1);
    live.sent(&json!({"jsonrpc":"2.0","id":3,"method":"session/prompt","params":{"sessionId":"s","prompt":[]}}));
    let events = live.agent(&json!({"jsonrpc":"2.0","id":3,"error":{"code":-32000,"message":"no api key"}}));
    let end = events.iter().find(|event| kind(event) == "turn_completed").expect("the end");
    assert_eq!(turn_completed(end).status(), pb::TurnStatus::Failed);
    assert_eq!(turn_completed(end).error_category, "agent");
    assert_eq!(turn_completed(end).error_message, "no api key");
}

// ------------------------------------------------------------ raw

#[test]
fn e52_no_frame_of_the_seven_recordings_is_raw_but_the_answer_to_session_list() {
    for name in SEVEN {
        let (_, run) = run(name);
        for (label, events) in &run.per_record {
            if name == "load" && label == "frame:3:22" {
                continue;
            }
            assert!(!events.iter().any(|event| kind(event) == "raw"), "{name} {label}");
        }
    }
}

#[test]
fn e52_raw_frames() {
    let mut live = with_session();
    assert_eq!(raw_type(&live.push(Source::Agent, b"{nope")[0]), "not_json");
    let late = live.agent(&update(
        json!({"sessionUpdate":"agent_message_chunk","messageId":"m","content":{"type":"text","text":"x"}}),
    ));
    assert_eq!(raw_type(&late[0]), "late/agent_message_chunk", "no turn is open");
    let other = live.agent(
        &json!({"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"zzz","update":{"sessionUpdate":"usage_update","used":3}}}),
    );
    assert_eq!(raw_type(&other[0]), "other-session/session/update");
    live.turn(1);
    let plan = live.agent(&update(json!({"sessionUpdate":"plan","entries":[]})));
    assert_eq!(raw_type(&plan[0]), "session/update/plan");
    let picture = live.agent(&update(
        json!({"sessionUpdate":"agent_message_chunk","messageId":"m","content":{"type":"image","data":"x"}}),
    ));
    assert!(
        picture
            .iter()
            .any(|event| kind(event) == "raw" && raw_type(event) == "session/update/chunk/image")
    );
    let terminal = live.agent(&json!({"jsonrpc":"2.0","id":4,"method":"terminal/create","params":{"sessionId":"s"}}));
    assert_eq!(kinds(&terminal), ["raw", "notice"]);
    assert_eq!(raw_type(&terminal[0]), "terminal/create");
    assert_eq!(
        notice(&terminal[1]).text,
        "The agent asked for something that Bastion does not support yet (terminal/create)."
    );
    assert_eq!(raw_type(&live.agent(&json!({"jsonrpc":"2.0","id":77,"result":{}}))[0]), "response");
}

// ------------------------------------------------------------ the journal and the state

#[test]
fn e52_the_journal_alone_gives_the_same_stored_events() {
    for name in SEVEN {
        let (records, run) = run(name);
        let journal: Vec<Rec> = records.iter().filter(|record| record.at.is_some()).cloned().collect();
        assert_eq!(play(ACP, &journal).stored(), run.stored(), "{name}");
    }
}

#[test]
fn e52_a_decoder_from_the_state_goes_on_as_the_one_that_gave_it() {
    for name in SEVEN {
        let (records, whole) = run(name);
        for cut_label in ["note:turn:1", "note:turn:2"] {
            let Some(cut) = records.iter().position(|record| record.label == cut_label) else {
                continue;
            };
            let mut first = AnyDecoder::new(ACP);
            let before = play_into(&mut first, &records[..=cut]);
            let state = first.state();
            assert_eq!(serde_json::from_str::<Value>(&state).expect("JSON")["decoder_version"], 2);
            let mut second = AnyDecoder::from_state(ACP, &state).expect("from_state");
            assert_eq!(second.state(), state, "{name}");
            let after = play_into(&mut second, &records[cut + 1..]);
            let mut stored = before.stored();
            stored.extend(after.stored());
            assert_eq!(stored, whole.stored(), "{name} {cut_label}");
        }
    }
}

#[test]
fn e52_the_state_at_a_turn_start_holds_no_content() {
    let (records, _) = run("cancel");
    let cut = records.iter().position(|record| record.label == "note:turn:2").expect("turn 2");
    let mut decoder = AnyDecoder::new(ACP);
    play_into(&mut decoder, &records[..=cut]);
    let state = decoder.state();
    assert!(!state.contains("history of tea"), "{state}");
    assert!(!state.contains("Reply with the single word pong"), "{state}");
    assert!(!state.contains("/private/tmp"), "{state}");
}

#[test]
fn e52_a_state_of_another_version_is_refused() {
    assert!(matches!(
        AnyDecoder::from_state(ACP, r#"{"decoder_version":3}"#),
        Err(DecodeError::Version { found: 3, known: 2 })
    ));
    assert!(matches!(AnyDecoder::from_state(ACP, "[]"), Err(DecodeError::State(_))));
}

#[test]
fn e52_any_bytes_never_panic() {
    let mut live = Live::new(ACP);
    for payload in [
        &b""[..],
        b"\x00\xff",
        b"[]",
        b"{\"jsonrpc\":\"2.0\",\"method\":\"session/update\",\"params\":{\"update\":7}}",
        b"{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{\"stopReason\":5,\"usage\":[]}}",
        b"{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"session/request_permission\",\"params\":{\"options\":{}}}",
    ] {
        for source in [Source::Agent, Source::Sent, Source::Engine] {
            live.push(source, payload);
        }
    }
}
