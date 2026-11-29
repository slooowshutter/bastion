//! Acceptance tests of card E51: the decoder of Codex (CONTRACTS-5.md
//! sections 6, 4.4, 9.2, 12.1, 12.2, 12.4 and the numbers of 12.5), against
//! the recordings of `codex app-server` 0.153.4
//! (`tests/fixtures/codex-stream/`), played as the session manager plays a
//! chat (`replay/mod.rs`).

mod replay;

use bastion_agent::claude::decode::LimitTurn;
use bastion_agent::decode::{AgentKind, AnyDecoder, DecodeError};
use bastion_agent::journal::Source;
use bastion_agent::notes;
use bastion_protocol::pb;
use replay::*;
use serde_json::{Value, json};

const CODEX: AgentKind = AgentKind::Codex;
const LUNA: &str = "gpt-5.6-luna";

/// The thirteen recordings of test 11 (CONTRACTS-5.md 19.2): every chat
/// scenario, `git-sandbox` and `limits`.
const THIRTEEN: [&str; 13] = [
    "text",
    "command-approval",
    "deny",
    "file-change",
    "interrupt",
    "resume",
    "commit-in-worktree",
    "commit-in-worktree-unanswered",
    "profile-commit",
    "hub",
    "hub-resume",
    "git-sandbox",
    "limits",
];

/// A decoder after a process note and the answer to `thread/start` of
/// the thread `t`.
fn with_thread() -> Live {
    let mut live = Live::new(CODEX);
    live.note(notes::process(1, "0.153.4", false, "a"));
    live.sent(&json!({"id":2,"method":"thread/start","params":{}}));
    live.agent(&json!({"id":2,"result":{"thread":{"id":"t","cliVersion":"0.153.4"},"model":"m","approvalPolicy":"on-request"}}));
    live
}

fn run(name: &str) -> (Vec<Rec>, Run) {
    let records = scenario(CODEX, name);
    let run = play(CODEX, &records);
    (records, run)
}

fn stored_kinds(events: &[pb::AgentEvent]) -> Vec<&'static str> {
    events.iter().filter(|event| event.raw_ref.is_some()).map(kind).collect()
}

// ------------------------------------------------------------ text

#[test]
fn e51_text_the_answer_to_thread_start_starts_the_session() {
    let (_, run) = run("text");
    let events = run.of("frame:1:3");
    assert_eq!(kinds(events), ["session_started", "session_state"]);
    let started = session_started(&events[0]);
    assert_eq!(started.native_session_id, "01a1d054-29c4-76b3-ae9f-7d7e6775e80c");
    assert_eq!(started.agent_version, "0.153.4");
    assert_eq!(started.model, LUNA);
    assert_eq!(started.permission_mode, "on-request");
    assert_eq!(started.capabilities, ["images", "model_list", "effort", "account", "limits"]);
    assert_eq!(state_of(&events[1]), pb::SessionState::Idle);
    assert!(events.iter().all(|event| event.raw_ref.is_some() && event.turn_id.is_empty()));
}

#[test]
fn e51_text_one_answer_and_the_end_of_the_turn() {
    let (_, run) = run("text");
    let stored = run.stored();
    let answers: Vec<&pb::Item> = stored
        .iter()
        .filter(|event| kind(event) == "item_completed")
        .map(item)
        .filter(|item| item.kind() == pb::ItemKind::AssistantText)
        .collect();
    assert_eq!(answers.len(), 1);
    assert_eq!(answers[0].item_id, "msg_0642ac7ff0ad26fe016af5d820daa087d29b3d9f4277bba89c");
    assert_eq!(answers[0].text, "pong");
    assert_eq!(answers[0].model, LUNA);
    let end = end_of_turn(&stored, 1);
    assert_eq!(end.status(), pb::TurnStatus::Completed);
    assert_eq!(end.duration_ms, Some(4_596));
    assert_eq!(end.num_turns, None);
    assert!(!end.limit);
    // The record of turn/completed ends with these three.
    let last = run
        .per_record
        .iter()
        .find(|(_, events)| events.iter().any(|event| kind(event) == "turn_completed"))
        .map(|(_, events)| kinds(events))
        .expect("turn/completed");
    assert_eq!(last, ["usage_updated", "turn_completed", "session_state"]);
}

#[test]
fn e51_text_the_answer_streams_and_its_item_started_is_transient() {
    let (_, run) = run("text");
    let all = run.all();
    let id = "msg_0642ac7ff0ad26fe016af5d820daa087d29b3d9f4277bba89c";
    let started: Vec<&pb::AgentEvent> = all
        .iter()
        .filter(|event| kind(event) == "item_started" && event.item_id == id)
        .collect();
    assert_eq!(started.len(), 1);
    assert!(started[0].raw_ref.is_none(), "transient, though its record has a place");
    assert_eq!(item(started[0]).kind(), pb::ItemKind::AssistantText);
    assert_eq!(item(started[0]).text, "");
    let deltas: Vec<&pb::AgentEvent> = all
        .iter()
        .filter(|event| kind(event) == "item_delta" && event.item_id == id)
        .collect();
    assert!(!deltas.is_empty());
    let mut offset = 0;
    let mut text = String::new();
    for delta in deltas {
        assert!(delta.raw_ref.is_none());
        let Some(pb::agent_event::Body::ItemDelta(body)) = &delta.body else {
            panic!("a delta")
        };
        assert_eq!(body.channel(), pb::DeltaChannel::Text);
        assert_eq!(body.offset, offset);
        offset += body.text.len() as u64;
        text.push_str(&body.text);
        assert_eq!(delta.turn_id, turn_id(1));
    }
    assert_eq!(text, "pong");
}

// ------------------------------------------------------------ 12.5

/// (scenario, turn, input_new, cache_read, cache_write, output, reasoning, sum)
const TURNS: [(&str, usize, [u64; 5], u64); 13] = [
    ("text", 1, [20_425, 0, 0, 5, 0], 20_430),
    ("command-approval", 1, [19_973, 19_584, 0, 85, 0], 39_642),
    ("deny", 1, [18_084, 17_536, 0, 97, 77], 35_794),
    ("file-change", 1, [7_161, 32_384, 0, 81, 17], 39_643),
    ("interrupt", 2, [297, 20_224, 0, 5, 0], 20_526),
    ("resume", 1, [20_430, 0, 0, 5, 0], 20_435),
    ("resume", 2, [232, 20_224, 0, 7, 0], 20_463),
    ("commit-in-worktree", 1, [21_895, 82_176, 0, 410, 131], 104_612),
    ("commit-in-worktree-unanswered", 1, [28_687, 153_088, 0, 829, 409], 183_013),
    ("profile-commit", 1, [24_733, 219_264, 0, 999, 183], 245_179),
    ("hub", 1, [17_142, 32_640, 0, 107, 23], 49_912),
    ("hub-resume", 1, [30_918, 184_320, 0, 313, 441], 215_992),
    ("hub-resume", 2, [288, 29_568, 0, 8, 0], 29_864),
];

#[test]
fn e51_the_usage_of_each_recorded_turn_is_the_numbers_of_12_5() {
    for (name, number, buckets, sum) in TURNS {
        let (_, run) = run(name);
        let stored = run.stored();
        let entry = turn_usage(&stored, number).unwrap_or_else(|| panic!("{name}: turn {number} has no usage"));
        assert_eq!(entry.model, LUNA, "{name} {number}");
        let got = [entry.input_new, entry.cache_read, entry.cache_write, entry.output, entry.reasoning];
        assert_eq!(got, buckets.map(Some), "{name} turn {number}");
        assert_eq!(buckets.iter().sum::<u64>(), sum, "{name} turn {number}: the sum of 12.5");
        assert_eq!(entry.context_window, Some(258_400), "{name} {number}");
        assert_eq!(entry.cost_reported_usd, None, "{name} {number}: Codex reports no cost");
    }
}

#[test]
fn e51_an_interrupted_turn_with_no_usage_frame_has_no_usage_entry() {
    let (_, run) = run("interrupt");
    let stored = run.stored();
    assert_eq!(turn_usage(&stored, 1), None);
    assert_eq!(end_of_turn(&stored, 1).status(), pb::TurnStatus::Interrupted);
    assert_eq!(end_of_turn(&stored, 1).duration_ms, Some(5_897));
}

#[test]
fn e51_a_turn_that_ends_by_the_note_exit_gets_the_sums_so_far_and_fails() {
    let (_, run) = run("commit-in-worktree-unanswered");
    let events = run.of("note:exit:1");
    let order = stored_kinds(events);
    let usage_at = order
        .iter()
        .position(|kind| *kind == "usage_updated")
        .expect("the usage of the turn");
    let end_at = order
        .iter()
        .position(|kind| *kind == "turn_completed")
        .expect("the end of the turn");
    assert!(usage_at < end_at, "the usage before turn_completed: {order:?}");
    let end = end_of_turn(&run.stored(), 1);
    assert_eq!(end.status(), pb::TurnStatus::Failed);
    assert_eq!(end.error_category, "process_exit");
    // The approval that nobody answered expired, and the command that it
    // asked for got no result.
    assert!(order.contains(&"approval_resolved"));
}

// ------------------------------------------------------------ approvals and tools

const COMMAND: &str = "exec-08e11278-3858-4e12-9799-c5461d3b04b4";

#[test]
fn e51_command_approval_the_request_is_an_approval_card() {
    let (_, run) = run("command-approval");
    let events = run.of("frame:1:42");
    assert_eq!(kinds(events), ["approval_requested", "item_updated", "session_state"]);
    let asked = approval(&events[0]);
    assert_eq!(asked.request_id, "1:0");
    assert_eq!(events[0].item_id, COMMAND);
    assert_eq!(asked.tool_name, "shell");
    assert_eq!(asked.title, "python3 -c 'print(6*7)'");
    assert_eq!(asked.description, "", "no reason: the command stays in the sandbox");
    assert_eq!(
        parsed(&asked.input_json),
        json!({"command": "/bin/zsh -lc \"python3 -c 'print(6*7)'\"", "cwd": "/private/tmp/pw-p5rec/command-approval"})
    );
    assert_eq!(
        asked.options().collect::<Vec<_>>(),
        [
            pb::ApprovalOption::AllowOnce,
            pb::ApprovalOption::Deny,
            pb::ApprovalOption::DenyAndStop
        ]
    );
    assert!(asked.choices.is_empty());
    assert_eq!(item(&events[1]).status(), pb::ToolStatus::AwaitingApproval);
    assert_eq!(item(&events[1]).item_id, COMMAND);
    assert_eq!(state_of(&events[2]), pb::SessionState::RequiresAction);
    assert!(events.iter().all(|event| event.raw_ref.is_some() && event.turn_id == turn_id(1)));
}

#[test]
fn e51_command_approval_the_call_runs_and_completes_with_its_output() {
    let (_, run) = run("command-approval");
    let stored = run.stored();
    let calls = completions(&stored, COMMAND);
    assert_eq!(calls.len(), 2, "RUNNING at item/started, then the last status");
    let running = &calls[0];
    assert_eq!(running.kind(), pb::ItemKind::ToolCall);
    assert_eq!(running.status(), pb::ToolStatus::Running);
    assert_eq!(running.name, "shell");
    assert_eq!(running.tool_kind(), pb::ToolKind::Execute);
    assert_eq!(running.title, "python3 -c 'print(6*7)'");
    assert_eq!(
        parsed(&running.input_json),
        json!({"command": "/bin/zsh -lc \"python3 -c 'print(6*7)'\"", "cwd": "/private/tmp/pw-p5rec/command-approval"})
    );
    let done = &calls[1];
    assert_eq!(done.status(), pb::ToolStatus::Completed);
    assert_eq!(done.output, "42\n");
    assert_eq!(done.input_json, "", "a later event holds no input");
    // The output streamed on the channel OUTPUT, transient.
    let all = run.all();
    let output: Vec<&pb::AgentEvent> = all
        .iter()
        .filter(|event| kind(event) == "item_delta" && event.item_id == COMMAND)
        .collect();
    assert!(!output.is_empty());
    for delta in output {
        assert!(delta.raw_ref.is_none());
        let Some(pb::agent_event::Body::ItemDelta(body)) = &delta.body else {
            panic!("a delta")
        };
        assert_eq!(body.channel(), pb::DeltaChannel::Output);
    }
    // The note answered the approval; serverRequest/resolved then gives nothing.
    assert!(stored_kinds(run.of("frame:1:43")).is_empty());
}

#[test]
fn e51_deny_the_call_is_declined_and_the_turn_goes_on() {
    let (_, run) = run("deny");
    let stored = run.stored();
    let calls = completions(&stored, "exec-0493fd58-bc0f-4f97-a6ad-be2a0edbc782");
    assert_eq!(calls.last().expect("the call").status(), pb::ToolStatus::Declined);
    assert_eq!(calls.last().expect("the call").output, "");
    assert_eq!(end_of_turn(&stored, 1).status(), pb::TurnStatus::Completed);
    let texts: Vec<String> = stored
        .iter()
        .filter(|event| kind(event) == "item_completed")
        .map(item)
        .filter(|item| item.kind() == pb::ItemKind::AssistantText)
        .map(|item| item.text.clone())
        .collect();
    assert_eq!(
        texts,
        [
            "Running the requested command now.",
            "The command was rejected before execution, so no output was produced."
        ]
    );
}

const PATCH: &str = "exec-4334f472-e1e7-47bc-b252-b6c05725dd54";

#[test]
fn e51_file_change_the_approval_holds_the_patch_of_the_item() {
    let (_, run) = run("file-change");
    let changes = json!({"changes": [{"path": "/private/tmp/pw-p5rec/file-change/hello.txt", "kind": "add", "diff": "patch test\n"}]});
    let started = run.of("frame:1:49");
    assert_eq!(stored_kinds(started), ["item_completed"]);
    let running = item(&started[0]);
    assert_eq!(running.item_id, PATCH);
    assert_eq!(running.name, "apply_patch");
    assert_eq!(running.tool_kind(), pb::ToolKind::Edit);
    assert_eq!(running.title, "hello.txt");
    assert_eq!(running.status(), pb::ToolStatus::Running);
    assert_eq!(parsed(&running.input_json), changes);

    let asked = run.of("frame:1:51");
    assert_eq!(kinds(asked), ["approval_requested", "item_updated", "session_state"]);
    let request = approval(&asked[0]);
    assert_eq!(request.request_id, "1:0");
    assert_eq!(request.tool_name, "apply_patch");
    assert_eq!(request.title, "hello.txt");
    assert_eq!(asked[0].item_id, PATCH);
    assert_eq!(parsed(&request.input_json), changes, "the request holds no patch: it is the item's");

    let done = completions(&run.stored(), PATCH);
    assert_eq!(done.last().expect("done").status(), pb::ToolStatus::Completed);
    assert_eq!(done.last().expect("done").output, "");
}

#[test]
fn e51_the_title_of_a_file_change_with_more_changes() {
    let mut live = with_thread();
    live.turn(1);
    let events = live.agent(
        &json!({"method":"item/started","params":{"item":{"type":"fileChange","id":"exec-x","changes":[
        {"path":"/w/src/a.rs","kind":{"type":"update","move_path":"/w/src/b.rs"},"diff":"-a\n+b\n"},
        {"path":"/w/c.txt","kind":{"type":"delete"},"diff":""},
        {"path":"/w/d.txt","kind":{"type":"add"},"diff":"d\n"}],"status":"inProgress"},"threadId":"t","turnId":"u"}}),
    );
    let call = item(&events[0]);
    assert_eq!(call.title, "a.rs and 2 more");
    assert_eq!(
        parsed(&call.input_json),
        json!({"changes":[
            {"path":"/w/src/a.rs","kind":"update","diff":"-a\n+b\n","move_path":"/w/src/b.rs"},
            {"path":"/w/c.txt","kind":"delete","diff":""},
            {"path":"/w/d.txt","kind":"add","diff":"d\n"}]})
    );
}

// ------------------------------------------------------------ interrupt

#[test]
fn e51_interrupt_the_first_turn_is_interrupted_and_its_message_is_not_kept() {
    let (_, run) = run("interrupt");
    let stored = run.stored();
    assert!(
        completions(&stored, "msg_047b62b3e3496d6e016af5d867678887d2b2d4c117fe7fe591").is_empty(),
        "an interrupted message gets no item/completed and no stored item"
    );
    assert_eq!(end_of_turn(&stored, 1).status(), pb::TurnStatus::Interrupted);
    let pong = completions(&stored, "msg_047b62b3e3496d6e016af5d86a949487d2bc632988316d32ee");
    assert_eq!(pong.len(), 1);
    assert_eq!(pong[0].text, "pong");
    assert_eq!(end_of_turn(&stored, 2).status(), pb::TurnStatus::Completed);
    // The answer to turn/interrupt gives nothing.
    assert!(run.of("frame:1:94").is_empty());
}

// ------------------------------------------------------------ the hub

const HUB_CALL: &str = "exec-6e6d9562-4ecf-4ab2-9833-5e434a7eb99f";

#[test]
fn e51_hub_the_mcp_question_is_an_approval_of_the_running_call() {
    let (_, run) = run("hub");
    let events = run.of("frame:1:18");
    assert_eq!(kinds(events), ["approval_requested", "item_updated", "session_state"]);
    let asked = approval(&events[0]);
    assert_eq!(asked.request_id, "1:0");
    assert_eq!(events[0].item_id, HUB_CALL, "the newest mcpToolCall of the server that runs");
    assert_eq!(asked.tool_name, "mcp__bastion__workspace_info");
    assert_eq!(asked.title, "workspace_info");
    assert_eq!(asked.description, "Allow the bastion MCP server to run tool \"workspace_info\"?");
    assert_eq!(parsed(&asked.input_json), json!({}));
    assert_eq!(
        asked.options().collect::<Vec<_>>(),
        [
            pb::ApprovalOption::AllowOnce,
            pb::ApprovalOption::Deny,
            pb::ApprovalOption::DenyAndStop
        ]
    );
}

#[test]
fn e51_hub_the_call_is_named_for_the_hub_and_holds_its_text() {
    let (_, run) = run("hub");
    let calls = completions(&run.stored(), HUB_CALL);
    assert_eq!(calls.len(), 2);
    assert_eq!(calls[0].name, "mcp__bastion__workspace_info");
    assert_eq!(calls[0].tool_kind(), pb::ToolKind::Mcp);
    assert_eq!(calls[0].title, "workspace_info");
    assert_eq!(parsed(&calls[0].input_json), json!({}));
    assert_eq!(calls[1].status(), pb::ToolStatus::Completed);
    assert_eq!(
        calls[1].output,
        "project: demo\nhost: recorder\nfolder: (the folder of the recording)\nbranch: quince-branch, made from origin/main\nattachments: .context/attachments/"
    );
}

#[test]
fn e51_hub_resume_the_hub_that_failed_is_a_notice_and_a_failed_call_has_its_error() {
    let (_, run) = run("hub-resume");
    let events = run.of("frame:1:72");
    assert_eq!(kinds(events), ["notice"]);
    let said = notice(&events[0]);
    assert_eq!(said.level(), pb::NoticeLevel::Error);
    assert_eq!(said.text, "The tools of Bastion did not start in this chat.");
    assert_eq!(said.action, "retry");
    let stored = run.stored();
    let failed = completions(&stored, "exec-de03928f-9ccd-4bad-b54c-d26ccf462182");
    assert_eq!(failed.last().expect("the call").status(), pb::ToolStatus::Failed);
    assert_eq!(
        failed.last().expect("the call").output,
        "resources/list failed: failed to get client: MCP startup failed: MCP client startup timed out after 30s"
    );
    let owner = completions(&stored, "exec-83b02acc-542e-4b27-97d3-e953b9921de8");
    assert_eq!(owner[0].name, "mcp__node_repl__js");
    assert_eq!(owner.last().expect("the call").status(), pb::ToolStatus::Completed);
    // The other start notifications give nothing.
    assert!(run.of("frame:1:6").is_empty());
}

#[test]
fn e51_resume_the_second_process_resumes_the_same_thread() {
    for name in ["resume", "hub-resume"] {
        let (_, run) = run(name);
        let sessions: Vec<pb::SessionStarted> = run
            .stored()
            .iter()
            .filter(|event| kind(event) == "session_started")
            .map(|event| session_started(event).clone())
            .collect();
        assert_eq!(sessions.len(), 2, "{name}");
        assert_eq!(sessions[0].native_session_id, sessions[1].native_session_id, "{name}");
        assert_eq!(end_of_turn(&run.stored(), 2).status(), pb::TurnStatus::Completed, "{name}");
    }
}

// ------------------------------------------------------------ limits (12.2)

#[test]
fn e51_a_rate_limit_frame_gives_the_two_windows_named_with_their_length() {
    let (_, run) = run("hub");
    let events = run.of("frame:1:15");
    assert_eq!(kinds(events), ["ratelimit_updated"]);
    let limits = windows(&events[0]);
    assert_eq!(limits.source, "event");
    let got: Vec<(String, Option<f64>, u64, String)> = limits
        .windows
        .iter()
        .map(|w| (w.id.clone(), w.used_percent, w.resets_at_ms, w.status.clone()))
        .collect();
    assert_eq!(
        got,
        [
            ("codex:primary:300".to_string(), Some(1.0), 1_794_514_545_000, "allowed".to_string()),
            (
                "codex:secondary:10080".to_string(),
                Some(24.0),
                1_794_690_394_000,
                "allowed".to_string()
            ),
        ]
    );
}

fn rate_limits(params: Value) -> Vec<(String, Option<f64>, u64, String)> {
    let mut live = Live::new(CODEX);
    live.note(notes::process(1, "0.153.4", false, "a"));
    let events = live.agent(&json!({"method":"account/rateLimits/updated","params":{"rateLimits":params}}));
    windows(&events[0])
        .windows
        .iter()
        .map(|w| (w.id.clone(), w.used_percent, w.resets_at_ms, w.status.clone()))
        .collect()
}

#[test]
fn e51_the_status_and_the_names_of_the_windows() {
    let full = rate_limits(
        json!({"limitId":null,"primary":{"usedPercent":100,"windowDurationMins":300,"resetsAt":10},
        "secondary":null,"rateLimitReachedType":null,"spendControlReached":false}),
    );
    assert_eq!(
        full,
        [("codex:primary:300".to_string(), Some(100.0), 10_000, "limited".to_string())]
    );
    let reached = rate_limits(
        json!({"limitId":"codex","primary":{"usedPercent":40,"windowDurationMins":300,"resetsAt":null},
        "secondary":{"usedPercent":10},"rateLimitReachedType":"rateLimitReached","spendControlReached":false}),
    );
    assert_eq!(
        reached,
        [
            ("codex:primary:300".to_string(), Some(40.0), 0, "limited".to_string()),
            ("codex:secondary".to_string(), Some(10.0), 0, "limited".to_string()),
        ],
        "reached and no window at 100: both are limited; no duration: no last part"
    );
    let one_full = rate_limits(json!({"limitId":"other","primary":{"usedPercent":100,"windowDurationMins":60},
        "secondary":{"usedPercent":5,"windowDurationMins":10080},"spendControlReached":true}));
    assert_eq!(
        one_full,
        [
            ("other:primary:60".to_string(), Some(100.0), 0, "limited".to_string()),
            ("other:secondary:10080".to_string(), Some(5.0), 0, "allowed".to_string()),
        ],
        "a window at 100: only that one is limited"
    );
}

// ------------------------------------------------------------ the limit rule (12.4)

fn ended(error: Value, before: Option<Value>) -> pb::TurnCompleted {
    let mut live = with_thread();
    live.turn(1);
    live.sent(&json!({"id":3,"method":"turn/start","params":{"threadId":"t","input":[]}}));
    live.agent(&json!({"id":3,"result":{"turn":{"id":"u","status":"inProgress"}}}));
    if let Some(frame) = before {
        live.agent(&frame);
    }
    let events = live.agent(
        &json!({"method":"turn/completed","params":{"threadId":"t","turn":{"id":"u","status":"failed","error":error,"durationMs":5}}}),
    );
    let end = events.iter().find(|event| kind(event) == "turn_completed").expect("the end");
    turn_completed(end).clone()
}

#[test]
fn e51_a_turn_that_failed_at_a_usage_limit_has_limit() {
    let at_limit = ended(json!({"message":"x","codexErrorInfo":"usageLimitExceeded"}), None);
    assert_eq!(at_limit.status(), pb::TurnStatus::Failed);
    assert_eq!(at_limit.error_category, "agent");
    assert_eq!(at_limit.error_message, "x");
    assert!(at_limit.limit);
    assert!(
        ended(json!({"message":"You've hit your usage limit. Try later."}), None).limit,
        "the words, no case"
    );
    let notified = json!({"method":"error","params":{"threadId":"t","turnId":"u","willRetry":false,
        "error":{"message":"m","codexErrorInfo":"usageLimitExceeded"}}});
    assert!(ended(json!({"message":"stopped"}), Some(notified)).limit);
    for other in ["contextWindowExceeded", "rateLimitExceeded", "sessionBudgetExceeded"] {
        assert!(!ended(json!({"message":"m","codexErrorInfo":other}), None).limit, "{other}");
    }
    let retried = json!({"method":"error","params":{"threadId":"t","turnId":"u","willRetry":true,
        "error":{"message":"m","codexErrorInfo":"usageLimitExceeded"}}});
    assert!(
        !ended(json!({"message":"stopped"}), Some(retried)).limit,
        "an error that will be retried"
    );
}

fn limit(turn: usize, worked: bool, wait: Option<u64>) -> Option<LimitTurn> {
    Some(LimitTurn {
        turn_id: turn_id(turn),
        worked,
        wait,
    })
}

/// Turn `number` of the thread `t`, with the native turn `u<number>`, up
/// to its `turn/completed`, whose `turn` object gets the keys of `end`.
/// No recording holds a usage limit (12.4): the frames have the shape of
/// the schema of 0.153.4 (`TurnCompletedNotification`, `TurnError`).
fn one_turn(live: &mut Live, number: usize, agent_text: bool, end: Value) {
    let native = format!("u{number}");
    live.turn(number);
    live.sent(&json!({"id":10 + number,"method":"turn/start","params":{"threadId":"t","input":[]}}));
    live.agent(&json!({"id":10 + number,"result":{"turn":{"id":native,"status":"inProgress"}}}));
    if agent_text {
        let item = json!({"type":"agentMessage","id":format!("msg_{number}"),"text":"Hi"});
        live.agent(&json!({"method":"item/started","params":{"threadId":"t","turnId":native,"item":item}}));
        live.agent(&json!({"method":"item/completed","params":{"threadId":"t","turnId":native,"item":item}}));
    }
    let mut turn = json!({"id":native,"durationMs":5});
    if let (Some(turn), Some(end)) = (turn.as_object_mut(), end.as_object()) {
        turn.extend(end.clone());
    }
    live.agent(&json!({"method":"turn/completed","params":{"threadId":"t","turn":turn}}));
}

fn usage_limit() -> Value {
    json!({"status":"failed","error":{"message":"You've hit your usage limit.","codexErrorInfo":"usageLimitExceeded"}})
}

#[test]
fn e51_limit_turn_schema_a_turn_at_a_usage_limit_then_its_wait() {
    // (schema) No recording holds a usage-limit frame.
    let mut live = with_thread();
    assert_eq!(live.decoder.limit_turn(), None, "no turn yet");
    one_turn(&mut live, 1, false, usage_limit());
    assert_eq!(
        live.decoder.limit_turn(),
        limit(1, false, None),
        "no item of the agent, no wait yet"
    );
    // The session manager writes `limit_wait` with the reset time.
    live.note(notes::limit_wait(1_794_000_600_000));
    assert_eq!(live.decoder.limit_turn(), limit(1, false, Some(1_794_000_600_000)));
    // The same after a reread: the state keeps it.
    let again = AnyDecoder::from_state(CODEX, &live.decoder.state()).expect("state");
    assert_eq!(again.limit_turn(), limit(1, false, Some(1_794_000_600_000)));
    // The next turn starts: no limit turn.
    live.turn(2);
    assert_eq!(live.decoder.limit_turn(), None);
}

#[test]
fn e51_limit_turn_schema_says_whether_the_agent_worked() {
    // (schema) No recording holds a usage-limit frame.
    let mut live = with_thread();
    one_turn(&mut live, 1, true, usage_limit());
    assert_eq!(live.decoder.limit_turn(), limit(1, true, None), "an agent message was made");
}

#[test]
fn e51_limit_turn_is_none_for_a_normal_turn_and_another_failure() {
    let mut live = with_thread();
    one_turn(&mut live, 1, true, json!({"status":"completed","error":null}));
    assert_eq!(live.decoder.limit_turn(), None, "a completed turn");
    one_turn(
        &mut live,
        2,
        false,
        json!({"status":"failed","error":{"message":"m","codexErrorInfo":"contextWindowExceeded"}}),
    );
    assert_eq!(live.decoder.limit_turn(), None, "a full context is no usage limit");
    // The recordings: no turn of `text` ends at a limit.
    let mut decoder = AnyDecoder::new(CODEX);
    play_into(&mut decoder, &scenario(CODEX, "text"));
    assert_eq!(decoder.limit_turn(), None, "text");
}

#[test]
fn e51_the_error_notification_is_a_notice_by_its_retry() {
    let mut live = Live::new(CODEX);
    live.note(notes::process(1, "0.153.4", false, "a"));
    live.turn(1);
    let events = live.agent(&json!({"method":"error","params":{"willRetry":true,"error":{"message":"busy"}}}));
    assert_eq!(kinds(&events), ["notice", "api_retry"]);
    assert_eq!(notice(&events[0]).level(), pb::NoticeLevel::Warning);
    assert_eq!(notice(&events[0]).text, "busy");
    let events = live.agent(&json!({"method":"error","params":{"willRetry":false,"error":{"message":"gone"}}}));
    assert_eq!(notice(&events[0]).level(), pb::NoticeLevel::Error);
}

#[test]
fn e51_an_error_answer_to_turn_start_ends_the_turn() {
    let mut live = Live::new(CODEX);
    live.note(notes::process(1, "0.153.4", false, "a"));
    live.turn(1);
    live.sent(&json!({"id":3,"method":"turn/start","params":{"threadId":"t","input":[]}}));
    let events = live.agent(&json!({"id":3,"error":{"code":-32600,"message":"no such model"}}));
    assert_eq!(kinds(&events), ["turn_completed", "session_state"]);
    let end = turn_completed(&events[0]);
    assert_eq!(end.status(), pb::TurnStatus::Failed);
    assert_eq!(end.error_category, "agent");
    assert_eq!(end.error_message, "no such model");
    assert_eq!(end.duration_ms, None);
}

// ------------------------------------------------------------ raw (4.4 rule 2, 6.1)

#[test]
fn e51_no_frame_of_the_thirteen_recordings_is_raw() {
    for name in THIRTEEN {
        let (_, run) = run(name);
        for (label, events) in &run.per_record {
            assert!(
                !events.iter().any(|event| kind(event) == "raw"),
                "{name} {label}: {:?}",
                events.iter().filter(|event| kind(event) == "raw").map(raw_type).collect::<Vec<_>>()
            );
        }
    }
}

#[test]
fn e51_unknown_frames_are_raw() {
    let mut live = Live::new(CODEX);
    live.note(notes::process(1, "0.153.4", false, "a"));
    assert_eq!(raw_type(&live.push(Source::Agent, b"not json")[0]), "not_json");
    assert_eq!(raw_type(&live.push(Source::Agent, b"[1,2]")[0]), "not_json");
    assert_eq!(
        raw_type(&live.agent(&json!({"method":"thread/name/updated","params":{}}))[0]),
        "thread/name/updated"
    );
    assert_eq!(raw_type(&live.agent(&json!({"id":99,"result":{}}))[0]), "response");
    assert_eq!(raw_type(&live.agent(&json!({"what":1}))[0]), "unknown");
    assert_eq!(raw_type(&live.note(br#"{"bastion":"later"}"#.to_vec())[0]), "bastion/later");
    live.turn(1);
    let other = live.agent(&json!({"method":"item/started","params":{"item":{"type":"webSearch","id":"ws_1"}}}));
    assert_eq!(raw_type(&other[0]), "item/webSearch");
    // A raw event of a record with a place is stored.
    assert!(other[0].raw_ref.is_some());
}

#[test]
fn e51_another_agent_request_is_raw_then_a_notice() {
    let mut live = Live::new(CODEX);
    live.note(notes::process(1, "0.153.4", false, "a"));
    live.turn(1);
    let events = live.agent(&json!({"id":5,"method":"item/tool/requestUserInput","params":{}}));
    assert_eq!(kinds(&events), ["raw", "notice"]);
    assert_eq!(raw_type(&events[0]), "item/tool/requestUserInput");
    assert_eq!(notice(&events[1]).level(), pb::NoticeLevel::Warning);
    assert_eq!(
        notice(&events[1]).text,
        "The agent asked for something that Bastion does not support yet (item/tool/requestUserInput)."
    );
}

#[test]
fn e51_frames_of_another_thread_or_turn() {
    let mut live = with_thread();
    live.turn(1);
    live.sent(&json!({"id":3,"method":"turn/start","params":{"threadId":"t","input":[]}}));
    live.agent(&json!({"id":3,"result":{"turn":{"id":"u1","status":"inProgress"}}}));
    let other = live.agent(
        &json!({"method":"item/started","params":{"threadId":"sub","turnId":"x","item":{"type":"agentMessage","id":"m1","text":""}}}),
    );
    assert_eq!(kinds(&other), ["raw"]);
    assert_eq!(raw_type(&other[0]), "other-thread/item/started");
    let other_turn = live.agent(&json!({"method":"turn/completed","params":{"threadId":"t","turn":{"id":"u9","status":"completed"}}}));
    assert_eq!(raw_type(&other_turn[0]), "other-turn/turn/completed");
    let asked = live.agent(&json!({"id":0,"method":"item/commandExecution/requestApproval","params":{"threadId":"sub","turnId":"x","itemId":"exec-sub","command":"ls","cwd":"/w"}}));
    assert_eq!(kind(&asked[0]), "approval_requested");
    assert_eq!(asked[0].item_id, "", "an approval of another thread has no item");
    assert!(approval(&asked[0]).description.starts_with("From a sub-agent. "));
    // The turn of the chat still ends by its own turn/completed.
    let end =
        live.agent(&json!({"method":"turn/completed","params":{"threadId":"t","turn":{"id":"u1","status":"completed","durationMs":3}}}));
    assert!(end.iter().any(|event| kind(event) == "turn_completed"));
}

#[test]
fn e51_a_turn_that_the_agent_began_by_itself() {
    let mut live = with_thread();
    let events = live.agent(&json!({"method":"turn/started","params":{"threadId":"t","turn":{"id":"u5","status":"inProgress"}}}));
    assert_eq!(kinds(&events), ["turn_started", "session_state"]);
    assert_eq!(events[0].turn_id, "auto-u5");
    let Some(pb::agent_event::Body::TurnStarted(started)) = &events[0].body else {
        panic!("turn_started")
    };
    assert_eq!(started.prompt_id, "");
    assert_eq!(state_of(&events[1]), pb::SessionState::Running);
}

#[test]
fn e51_the_agent_takes_an_approval_back() {
    let mut live = Live::new(CODEX);
    live.note(notes::process(1, "0.153.4", false, "a"));
    live.turn(1);
    live.agent(&json!({"id":0,"method":"item/commandExecution/requestApproval","params":{"itemId":"exec-1","command":"ls","cwd":"/w"}}));
    let events = live.agent(&json!({"method":"serverRequest/resolved","params":{"requestId":0}}));
    assert_eq!(kinds(&events), ["approval_resolved", "session_state"]);
    let Some(pb::agent_event::Body::ApprovalResolved(resolved)) = &events[0].body else {
        panic!("approval_resolved")
    };
    assert_eq!(resolved.request_id, "1:0");
    assert_eq!(resolved.outcome(), pb::ApprovalOutcome::Cancelled);
    assert_eq!(resolved.by(), pb::ApprovalBy::Agent);
    assert_eq!(state_of(&events[1]), pb::SessionState::Running);
}

#[test]
fn e51_the_request_id_counts_the_processes() {
    let mut live = Live::new(CODEX);
    live.note(notes::process(1, "0.153.4", false, "a"));
    live.note(notes::exit(Some(0), None, "stopped"));
    live.note(notes::process(2, "0.153.4", true, "a"));
    live.turn(1);
    let events = live
        .agent(&json!({"id":"r0","method":"item/commandExecution/requestApproval","params":{"itemId":"exec-1","command":"ls","cwd":"/w"}}));
    assert_eq!(approval(&events[0]).request_id, "2:\"r0\"");
}

// ------------------------------------------------------------ the journal and the state

#[test]
fn e51_the_journal_alone_gives_the_same_stored_events() {
    for name in THIRTEEN {
        let (records, run) = run(name);
        let journal: Vec<Rec> = records.iter().filter(|record| record.at.is_some()).cloned().collect();
        assert_eq!(play(CODEX, &journal).stored(), run.stored(), "{name}");
    }
}

#[test]
fn e51_a_decoder_from_the_state_at_a_turn_start_goes_on_as_the_one_that_gave_it() {
    for name in ["command-approval", "file-change", "interrupt", "resume", "hub-resume"] {
        let (records, whole) = run(name);
        let cut = records.iter().position(|record| record.label == "note:turn:1").expect("a turn");
        let mut first = AnyDecoder::new(CODEX);
        let before = play_into(&mut first, &records[..=cut]);
        let state = first.state();
        let parsed_state: Value = serde_json::from_str(&state).expect("the state is JSON");
        assert_eq!(parsed_state["decoder_version"], 3);
        let mut second = AnyDecoder::from_state(CODEX, &state).expect("from_state");
        assert_eq!(second.state(), state, "{name}: the same text again");
        let after = play_into(&mut second, &records[cut + 1..]);
        let mut stored = before.stored();
        stored.extend(after.stored());
        assert_eq!(stored, whole.stored(), "{name}");
    }
}

#[test]
fn e51_the_state_at_a_turn_start_holds_no_content() {
    let (records, _) = run("text");
    let cut = records.iter().position(|record| record.label == "note:turn:1").expect("a turn");
    let mut decoder = AnyDecoder::new(CODEX);
    play_into(&mut decoder, &records[..=cut]);
    let state = decoder.state();
    assert!(!state.contains("Reply with the single word pong"), "{state}");
    assert!(!state.contains("/Users/owner"), "no path of the handshake: {state}");
    assert!(!state.contains("/private/tmp"), "no path of the handshake: {state}");
}

#[test]
fn e51_a_state_of_another_version_or_not_a_state_is_refused() {
    assert!(matches!(
        AnyDecoder::from_state(CODEX, r#"{"decoder_version":99}"#),
        Err(DecodeError::Version { found: 99, known: 3 })
    ));
    assert!(matches!(AnyDecoder::from_state(CODEX, "not json"), Err(DecodeError::State(_))));
}

#[test]
fn e51_any_bytes_never_panic() {
    let mut live = Live::new(CODEX);
    for payload in [
        &b""[..],
        b"\xff\xfe",
        b"{",
        b"null",
        b"{\"id\":{}}",
        b"{\"method\":\"item/completed\",\"params\":{\"item\":5}}",
        b"{\"method\":\"turn/completed\",\"params\":[]}",
        b"{\"method\":\"thread/tokenUsage/updated\",\"params\":{\"tokenUsage\":{\"last\":{\"inputTokens\":-1}}}}",
    ] {
        for source in [Source::Agent, Source::Sent, Source::Engine] {
            live.push(source, payload);
        }
    }
}
