//! Card E1203: the approval mode of each agent (CONTRACTS-12.md 9.6),
//! through `Upper::execute_from` of a real engine: `list_approval_modes`
//! and `set_approval_mode`, the hub in `AUTO` (an outside tool, and
//! `device_run` with the device's card), Claude's flag of the mode, and a
//! change of the mode that restarts a live Claude process (the mode is in
//! its digest).
//!
//! The Codex and OpenCode starts are in `e1203_codex_opencode.rs`.

mod common;
mod support;

use std::time::{Duration, Instant};

use pitwall_protocol::ids::new_id;
use pitwall_protocol::pb;
use pitwall_protocol::pb::agent_event::Body as EventBody;
use pitwall_protocol::pb::command::Body;
use pitwall_protocol::pb::command_result::Result as Outcome;
use pitwall_protocol::pb::device_event::Event as DeviceEvent;
use pitwall_protocol::pb::{ApprovalMode, DeviceDecision, ErrorCode, SessionState, ToolState};
use pitwall_term::registry::Upper;
use pitwall_work::chats::AgentWaits;
use serde_json::{Value, json};
use support::{P4World, PATIENCE, cli, device, in_turn, mcp, result_text, tools_call};

/// The notice of CONTRACTS-4.md 10.6.
const CHANGED: &str = "The tools changed. They count from the next prompt.";

/// The hub name of the tool `echo` of the server `echo`.
const ECHO: &str = "echo__echo";

fn set(agent: &str, mode: i32) -> Body {
    Body::SetApprovalMode(pb::SetApprovalMode {
        agent: agent.to_string(),
        mode,
    })
}

/// The modes of `list_approval_modes`, as (agent, mode).
async fn modes(w: &P4World) -> Vec<(String, ApprovalMode)> {
    match w.run(Body::ListApprovalModes(pb::ListApprovalModes {})).await {
        Ok(Outcome::ApprovalModes(list)) => of(list),
        other => panic!("list_approval_modes: {other:?}"),
    }
}

fn of(list: pb::ApprovalModes) -> Vec<(String, ApprovalMode)> {
    list.modes.into_iter().map(|entry| (entry.agent.clone(), entry.mode())).collect()
}

async fn set_mode(w: &P4World, agent: &str, mode: ApprovalMode) -> Vec<(String, ApprovalMode)> {
    match w.run(set(agent, mode as i32)).await {
        Ok(Outcome::ApprovalModes(list)) => of(list),
        other => panic!("set_approval_mode: {other:?}"),
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e1203_every_agent_entry_is_auto_with_no_row() {
    let w = P4World::new().await;
    let agents: Vec<String> = w.stored(|s| s.agents()).into_iter().map(|agent| agent.agent_id).collect();
    assert!(agents.len() >= 3, "{agents:?}");
    let listed = modes(&w).await;
    let wanted: Vec<(String, ApprovalMode)> = agents.iter().map(|agent| (agent.clone(), ApprovalMode::Auto)).collect();
    assert_eq!(listed, wanted, "every entry, in the order of the registry");
    // The cli may read the modes: only a change is the owner's.
    assert!(matches!(
        w.exec(&cli(), Body::ListApprovalModes(pb::ListApprovalModes {})).await,
        Ok(Outcome::ApprovalModes(_))
    ));
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1203_a_mode_is_set_answered_and_kept_across_a_restart() {
    let mut w = P4World::new().await;
    let listed = set_mode(&w, "codex", ApprovalMode::Ask).await;
    for (agent, mode) in &listed {
        let wanted = if agent == "codex" { ApprovalMode::Ask } else { ApprovalMode::Auto };
        assert_eq!(*mode, wanted, "{agent}");
    }
    assert_eq!(w.stored(|s| s.approval_mode("codex")), ApprovalMode::Ask);
    w.restart().await;
    assert_eq!(modes(&w).await, listed, "the store keeps it");
    let back = set_mode(&w, "codex", ApprovalMode::Auto).await;
    assert!(back.iter().all(|(_, mode)| *mode == ApprovalMode::Auto), "{back:?}");
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1203_set_approval_mode_refuses_what_the_contract_refuses() {
    let w = P4World::new().await;
    let error = w.refused(&support::app(), set("no-such-agent", ApprovalMode::Ask as i32)).await;
    assert_eq!(error.code, ErrorCode::NotFound as i32, "{error:?}");
    for mode in [ApprovalMode::Unspecified as i32, 7] {
        let error = w.refused(&support::app(), set("codex", mode)).await;
        assert_eq!(error.code, ErrorCode::InvalidArgument as i32, "{mode}: {error:?}");
    }
    // An agent on the host speaks as `cli`, also through `pitwall mcp`: it
    // can never change its own mode.
    for caller in [cli(), mcp()] {
        let error = w.refused(&caller, set("claude", ApprovalMode::Auto as i32)).await;
        assert_eq!(error.code, ErrorCode::FailedPrecondition as i32);
        assert_eq!(error.message, "Use the app.");
    }
    assert!(w.stored(|s| s.approval_modes()).is_empty(), "nothing was written");
    w.stop().await;
}

// ------------------------------------------------------------ the hub

fn echo_log(w: &P4World) -> std::path::PathBuf {
    w.top.join("echo.log")
}

/// The `tools/call` requests that the server `echo` got.
fn echo_calls(w: &P4World) -> usize {
    std::fs::read_to_string(echo_log(w))
        .unwrap_or_default()
        .lines()
        .map(|line| serde_json::from_str::<Value>(line).expect("JSON"))
        .filter(|line| line["method"] == "tools/call")
        .count()
}

/// The `approval_requested` events of engine questions.
fn hub_questions(events: &[pb::AgentEvent]) -> Vec<pb::ApprovalRequested> {
    events
        .iter()
        .filter_map(|event| match &event.body {
            Some(EventBody::ApprovalRequested(asked)) if asked.request_id.starts_with("hub-") => Some(asked.clone()),
            _ => None,
        })
        .collect()
}

/// One call of `echo`, within `PATIENCE`.
async fn echo(w: &P4World, chat_id: &str, id: Value) -> Option<Value> {
    let call = tools_call(id, ECHO, json!({ "expect": "x" }));
    tokio::time::timeout(PATIENCE, w.hub(&mcp(), chat_id, &call))
        .await
        .expect("the call ended in time")
}

/// 9.6, the hub: in `AUTO` an outside tool in state `ON` runs with no
/// question, as one in `ALWAYS`; `OFF` stays off; in `ASK` the engine asks
/// again, from the next call on (the hub reads the mode at each call).
#[tokio::test(flavor = "multi_thread")]
async fn e1203_auto_runs_an_outside_tool_on_with_no_question() {
    let w = P4World::new().await;
    let log = echo_log(&w);
    let server = w
        .upsert_server(P4World::echo_server("echo", &[], &["--log", log.to_str().expect("UTF-8")]))
        .await;
    w.wait_server(&server.server_id, pb::McpServerState::Ready).await;
    let (workspace, chat_id) = w.held_chat("plain").await;

    let reply = echo(&w, &chat_id, json!(1)).await.expect("a reply");
    assert_eq!(
        result_text(&reply),
        ("wrong".to_string(), false),
        "the server's own result: {reply}"
    );
    assert_eq!(echo_calls(&w), 1);
    assert!(hub_questions(&w.events(&chat_id).await).is_empty(), "AUTO asked");
    assert_eq!(w.read_chat(&chat_id).await.pending_approvals, 0);
    assert!(w.stored(|s| s.tool_states()).is_empty(), "no row `always` is written");

    // OFF stays off.
    let organization = w.organization();
    w.set_tool(&organization, &workspace.workspace_id, &format!("hub:{ECHO}"), ToolState::Off)
        .await;
    let reply = echo(&w, &chat_id, json!(2)).await.expect("a reply");
    assert!(result_text(&reply).1, "an OFF tool ran: {reply}");
    assert_eq!(echo_calls(&w), 1);

    // ASK: the engine question of CONTRACTS-4.md section 9 again.
    w.set_tool(&organization, &workspace.workspace_id, &format!("hub:{ECHO}"), ToolState::On)
        .await;
    set_mode(&w, "claude", ApprovalMode::Ask).await;
    let (reply, ()) = tokio::join!(echo(&w, &chat_id, json!(3)), async {
        let deadline = Instant::now() + PATIENCE;
        let asked = loop {
            if let Some(asked) = hub_questions(&w.events(&chat_id).await).pop() {
                break asked;
            }
            assert!(Instant::now() < deadline, "ASK did not ask");
            tokio::time::sleep(Duration::from_millis(30)).await;
        };
        assert_eq!(echo_calls(&w), 1, "the tool ran before the answer");
        let answer = Body::AnswerApproval(pb::AnswerApproval {
            chat_id: chat_id.clone(),
            request_id: asked.request_id,
            decision: pb::ApprovalOption::AllowOnce as i32,
            message: String::new(),
            choice_id: String::new(),
        });
        assert!(matches!(w.run(answer).await, Ok(Outcome::Done(_))));
    });
    assert_eq!(result_text(&reply.expect("a reply")), ("wrong".to_string(), false));
    assert_eq!(echo_calls(&w), 2);
    w.stop().await;
}

/// 9.6, the hub: in `AUTO` `device_run` keeps the device's own card. The
/// request reaches the device and the call waits for its answer; the
/// engine asks nothing of its own.
#[tokio::test(flavor = "multi_thread")]
async fn e1203_auto_keeps_the_device_card_of_device_run() {
    let w = P4World::new().await;
    let (_, chat_id) = w.held_chat("plain").await;
    set_mode(&w, "claude", ApprovalMode::Auto).await;
    let mac = device(&new_id());
    let register = Body::RegisterDevice(pb::RegisterDevice { name: "studio".into() });
    assert!(matches!(w.exec(&mac, register).await, Ok(Outcome::Device(_))), "register_device");
    let mut stream = match Upper::watch_device(&w.engine, &mac).await {
        Ok(stream) => stream,
        Err(error) => panic!("watch_device: {error}"),
    };
    let call = tools_call(json!(1), "device_run", json!({ "device": "studio", "command": "date" }));
    let agent = mcp();
    let (reply, ()) = tokio::join!(tokio::time::timeout(PATIENCE, w.hub(&agent, &chat_id, &call)), async {
        let request = match tokio::time::timeout(PATIENCE, stream.events.recv()).await {
            Ok(Some(DeviceEvent::Request(request))) => request,
            other => panic!("the device got no request: {other:?}"),
        };
        assert_eq!(request.command, "date");
        let answer = Body::AnswerDeviceRun(pb::AnswerDeviceRun {
            request_id: request.request_id,
            decision: DeviceDecision::Deny as i32,
            result: None,
        });
        assert!(matches!(w.exec(&mac, answer).await, Ok(Outcome::Done(_))), "answer_device_run");
    });
    let reply = reply.expect("the call ended in time").expect("a reply");
    assert_eq!(result_text(&reply), ("The owner denied this command on studio.".to_string(), true));
    assert!(hub_questions(&w.events(&chat_id).await).is_empty(), "the engine asked");
    w.stop().await;
}

// ------------------------------------------------------------ the digest

/// The reasons of the `session_exited` events.
fn exits(events: &[pb::AgentEvent]) -> Vec<String> {
    events
        .iter()
        .filter_map(|event| match &event.body {
            Some(EventBody::SessionExited(exited)) => Some(exited.reason.clone()),
            _ => None,
        })
        .collect()
}

fn infos(events: &[pb::AgentEvent]) -> Vec<String> {
    events
        .iter()
        .filter_map(|event| match &event.body {
            Some(EventBody::Notice(notice)) if notice.level() == pb::NoticeLevel::Info => Some(notice.text.clone()),
            _ => None,
        })
        .collect()
}

fn completed(events: &[pb::AgentEvent]) -> usize {
    events
        .iter()
        .filter(|event| matches!(event.body, Some(EventBody::TurnCompleted(_))))
        .count()
}

/// Waits until the stored events of a chat pass `done`, and gives them.
async fn wait_events(w: &P4World, chat_id: &str, what: &str, done: impl Fn(&[pb::AgentEvent]) -> bool) -> Vec<pb::AgentEvent> {
    let deadline = Instant::now() + PATIENCE;
    loop {
        let events = w.events(chat_id).await;
        if done(&events) {
            return events;
        }
        assert!(Instant::now() < deadline, "never {what}");
        tokio::time::sleep(Duration::from_millis(30)).await;
    }
}

fn stops(events: &[pb::AgentEvent]) -> usize {
    exits(events).iter().filter(|reason| *reason == "stopped").count()
}

/// The arguments of one start of the replayed `claude`.
fn argv_of(start: &Value) -> Vec<String> {
    start["argv"]
        .as_array()
        .expect("a list")
        .iter()
        .map(|arg| arg.as_str().expect("text").to_string())
        .collect()
}

/// 9.6: a Claude process started in `AUTO` has `--permission-mode auto`
/// right after `--permission-prompt-tool stdio`. Idle, it stops at once
/// when the owner chooses `ASK` (the notice of 10.6), and the next prompt
/// starts one with `--permission-mode default` there (card E1203c).
#[tokio::test(flavor = "multi_thread")]
async fn e1203_claude_idle_process_stops_when_the_mode_changes() {
    let w = P4World::new().await;
    let workspace = w.workspace("alpha").await;
    let chat = w.chat(&workspace.workspace_id).await;
    w.send(&chat.chat_id, "first").await;
    wait_events(&w, &chat.chat_id, "the first turn", |events| completed(events) == 1).await;
    w.wait_state(&chat.chat_id, SessionState::Idle).await;
    assert_eq!(w.starts().len(), 1);
    let auto = argv_of(&w.starts()[0]);
    assert_eq!(
        auto[6..10],
        ["--permission-prompt-tool", "stdio", "--permission-mode", "auto"],
        "{auto:?}"
    );

    set_mode(&w, "codex", ApprovalMode::Ask).await;
    set_mode(&w, "claude", ApprovalMode::Ask).await;
    let events = wait_events(&w, &chat.chat_id, "the stop", |events| stops(events) == 1).await;
    assert_eq!(infos(&events), [CHANGED], "once, for the mode of its own agent");
    w.wait_state(&chat.chat_id, SessionState::Exited).await;
    assert_eq!(w.starts().len(), 1, "no start before the next prompt");

    w.send(&chat.chat_id, "second").await;
    wait_events(&w, &chat.chat_id, "the second turn", |events| completed(events) == 2).await;
    assert_eq!(w.starts().len(), 2);
    let ask = argv_of(&w.starts()[1]);
    assert_eq!(
        ask[6..11],
        [
            "--permission-prompt-tool",
            "stdio",
            "--permission-mode",
            "default",
            "--append-system-prompt"
        ],
        "{ask:?}"
    );
    w.stop().await;
}

/// 9.6: a Claude process in a turn when the mode changes gets the notice at
/// once and stops at the end of that turn, never in it.
#[tokio::test(flavor = "multi_thread")]
async fn e1203_claude_running_turn_stops_at_its_end_when_the_mode_changes() {
    let w = P4World::new().await;
    let (_, chat_id) = w.held_chat("held").await;
    in_turn(&w).await;
    set_mode(&w, "claude", ApprovalMode::Ask).await;
    wait_events(&w, &chat_id, "the notice", |events| infos(events).contains(&CHANGED.to_string())).await;
    let now = w.read_chat(&chat_id).await;
    assert_eq!(now.state, SessionState::Running as i32);
    assert!(exits(&w.events(&chat_id).await).is_empty(), "no stop in a turn");

    w.release();
    let events = wait_events(&w, &chat_id, "the stop at the end of the turn", |events| stops(events) == 1).await;
    let end = events
        .iter()
        .position(|event| matches!(event.body, Some(EventBody::TurnCompleted(_))))
        .expect("the end of the turn");
    let stop = events
        .iter()
        .position(|event| matches!(&event.body, Some(EventBody::SessionExited(exited)) if exited.reason == "stopped"))
        .expect("the stop");
    assert!(end < stop, "{end} {stop}");
    w.stop().await;
}

// ------------------------------------------------- card E1203c

/// True when the first stop of a process (`session_exited` `stopped`)
/// comes before the start of the turn `turn` (from 0): the replay does not
/// log which process got which prompt, so the order of the events tells.
fn exit_before_turn(events: &[pb::AgentEvent], turn: usize) -> bool {
    let stop = events
        .iter()
        .position(|event| matches!(&event.body, Some(EventBody::SessionExited(exited)) if exited.reason == "stopped"));
    let started = events
        .iter()
        .enumerate()
        .filter(|(_, event)| matches!(event.body, Some(EventBody::TurnStarted(_))))
        .map(|(at, _)| at)
        .nth(turn);
    matches!((stop, started), (Some(stop), Some(started)) if stop < started)
}

/// 9.6 (card E1203c): `set_approval_mode` answers only after the live
/// processes of the old mode are marked, so a prompt sent right after the
/// answer goes to a process started in `ASK`, never to the idle one of
/// `AUTO`.
#[tokio::test(flavor = "multi_thread")]
async fn e1203_a_prompt_right_after_ask_never_runs_in_auto() {
    let w = P4World::new().await;
    let workspace = w.workspace("alpha").await;
    let chat = w.chat(&workspace.workspace_id).await;
    w.send(&chat.chat_id, "first").await;
    wait_events(&w, &chat.chat_id, "the first turn", |events| completed(events) == 1).await;
    w.wait_state(&chat.chat_id, SessionState::Idle).await;

    set_mode(&w, "claude", ApprovalMode::Ask).await;
    w.send(&chat.chat_id, "second").await;
    let events = wait_events(&w, &chat.chat_id, "the second turn", |events| completed(events) == 2).await;
    assert!(exit_before_turn(&events, 1), "the second turn ran on the first process: {events:?}");
    let starts = w.starts();
    assert_eq!(starts.len(), 2);
    assert!(argv_of(&starts[0]).windows(2).any(|pair| pair == ["--permission-mode", "auto"]));
    assert!(argv_of(&starts[1]).windows(2).any(|pair| pair == ["--permission-mode", "default"]));
    w.stop().await;
}

/// 9.6 (card E1203c): each start compares the mode that its process
/// started in with the mode of now before it hands a prompt over. A mode
/// written with no hook at all (here straight into the store) still
/// restarts the process at the next prompt.
#[tokio::test(flavor = "multi_thread")]
async fn e1203_the_mode_of_now_is_compared_before_each_prompt() {
    let w = P4World::new().await;
    let workspace = w.workspace("alpha").await;
    let chat = w.chat(&workspace.workspace_id).await;
    w.send(&chat.chat_id, "first").await;
    wait_events(&w, &chat.chat_id, "the first turn", |events| completed(events) == 1).await;
    w.wait_state(&chat.chat_id, SessionState::Idle).await;

    w.stored(|s| s.set_approval_mode("claude", ApprovalMode::Ask, 1));
    w.send(&chat.chat_id, "second").await;
    let events = wait_events(&w, &chat.chat_id, "the second turn", |events| completed(events) == 2).await;
    assert!(exit_before_turn(&events, 1), "the second turn ran on the first process: {events:?}");
    let starts = w.starts();
    assert_eq!(starts.len(), 2);
    assert!(argv_of(&starts[1]).windows(2).any(|pair| pair == ["--permission-mode", "default"]));
    w.stop().await;
}

/// 9.6 (card E1203c): a digest that cannot be made again marks the process
/// stale, so an idle one stops, in place of a process that goes on with
/// what it holds. Here the rows of its workspace are gone from the store.
#[tokio::test(flavor = "multi_thread")]
async fn e1203_a_digest_that_cannot_be_made_stops_the_idle_process() {
    let w = P4World::new().await;
    let workspace = w.workspace("alpha").await;
    let chat = w.chat(&workspace.workspace_id).await;
    w.send(&chat.chat_id, "first").await;
    wait_events(&w, &chat.chat_id, "the first turn", |events| completed(events) == 1).await;
    w.wait_state(&chat.chat_id, SessionState::Idle).await;

    w.stored(|s| s.delete_workspace_rows(&workspace.workspace_id, "none", 1));
    set_mode(&w, "codex", ApprovalMode::Ask).await;
    let events = wait_events(&w, &chat.chat_id, "the stop", |events| stops(events) == 1).await;
    assert_eq!(infos(&events), [CHANGED]);
    w.stop().await;
}

/// A stand-in of `claude` for the server choices of 9.4. It logs into
/// `toggle.jsonl` how it was started, each line it read (`in`) and each
/// request it answered (`answered`), with its pid. It answers an
/// `mcp_toggle` after 200 ms, with an error for the server `<name>` when
/// the file `refuse-<name>` is beside it, and never when `mute-<name>`
/// is; a user frame gets a turn of one text.
const TOGGLE_CLAUDE: &str = r#"#!/usr/bin/env python3
import json, os, sys, time
top = os.path.dirname(os.path.abspath(__file__))
def emit(frame):
    sys.stdout.write(json.dumps(frame) + "\n")
    sys.stdout.flush()
if "-p" in sys.argv:
    sys.stdin.readline()
    emit({"type": "result", "subtype": "success", "result": ""})
    sys.exit(0)
def log(entry):
    entry["pid"] = os.getpid()
    with open(os.path.join(top, "toggle.jsonl"), "a") as f:
        f.write(json.dumps(entry) + "\n")
log({"argv": sys.argv[1:]})
USAGE = {"input_tokens": 1, "output_tokens": 1}
for line in sys.stdin:
    line = line.strip()
    if not line:
        continue
    got = json.loads(line)
    log({"in": got})
    if got.get("type") == "control_request":
        request = got.get("request", {})
        subtype = "success"
        if request.get("subtype") == "mcp_toggle":
            server = request.get("serverName", "")
            if os.path.exists(os.path.join(top, "mute-" + server)):
                continue
            time.sleep(0.2)
            if os.path.exists(os.path.join(top, "refuse-" + server)):
                subtype = "error"
        log({"answered": got["request_id"]})
        emit({"type": "control_response", "response": {"subtype": subtype, "request_id": got["request_id"], "error": "no server"}})
    elif got.get("type") == "user":
        emit({"type": "system", "subtype": "init", "session_id": "5c7e2f0a-1111-4222-8333-444455556666", "claude_code_version": "0.0.1", "model": "script"})
        emit({"type": "assistant", "uuid": "a-text", "message": {"id": "msg_text", "model": "script", "content": [{"type": "text", "text": "ready"}], "usage": USAGE}})
        emit({"type": "result", "subtype": "success", "uuid": "r-turn", "duration_ms": 5, "num_turns": 1, "modelUsage": {"script": {"inputTokens": 1, "outputTokens": 1, "cacheReadInputTokens": 0, "cacheCreationInputTokens": 0, "costUSD": 0.0, "contextWindow": 1000}}})
"#;

/// `AGENT_INIT_WAIT` in the tests of a toggle with no answer: the start of
/// the stand-in has it too, so not too short on a busy host.
const TOGGLE_WAIT: Duration = Duration::from_secs(5);

/// A world whose `claude` is `TOGGLE_CLAUDE`, with `pencil` turned off and
/// `notion` turned back on in Bastion, and a chat of `claude`.
async fn toggle_world() -> (P4World, String) {
    let w = P4World::new().await;
    w.claude(TOGGLE_CLAUDE);
    w.stored(|s| s.set_server_choice("claude", "pencil", true, 1));
    w.stored(|s| s.set_server_choice("claude", "notion", false, 1));
    let workspace = w.workspace("alpha").await;
    let chat = w.chat(&workspace.workspace_id).await;
    (w, chat.chat_id)
}

/// What `TOGGLE_CLAUDE` logged, oldest first.
fn toggle_log(w: &P4World) -> Vec<Value> {
    std::fs::read_to_string(w.top.join("toggle.jsonl"))
        .unwrap_or_default()
        .lines()
        .map(|line| serde_json::from_str(line).expect("JSON"))
        .collect()
}

fn mark(w: &P4World, name: &str) {
    std::fs::write(w.top.join(name), "").expect("a file of the stand-in");
}

/// The notices of a chat with the action `retry`: a start that failed.
/// (The error answer of a toggle is a notice of its own, with the words of
/// the agent and no action, as every error answer of Claude.)
fn retries(events: &[pb::AgentEvent]) -> Vec<pb::Notice> {
    events
        .iter()
        .filter_map(|event| match &event.body {
            Some(EventBody::Notice(notice)) if notice.action == "retry" => Some(notice.clone()),
            _ => None,
        })
        .collect()
}

/// 9.4 (card E1203c): the engine waits for the answer to each toggle
/// before the user frame: both answers come before it, though each takes
/// 200 ms.
#[tokio::test(flavor = "multi_thread")]
async fn e1203_claude_waits_for_the_answer_to_each_toggle_before_the_user_frame() {
    let (w, chat_id) = toggle_world().await;
    w.send(&chat_id, "first").await;
    wait_events(&w, &chat_id, "the turn", |events| completed(events) == 1).await;
    let log = toggle_log(&w);
    let toggles: Vec<String> = log
        .iter()
        .filter(|entry| entry["in"]["request"]["subtype"] == "mcp_toggle")
        .map(|entry| entry["in"]["request_id"].as_str().expect("an ID").to_string())
        .collect();
    assert_eq!(toggles.len(), 2, "{log:?}");
    let user = log.iter().position(|entry| entry["in"]["type"] == "user").expect("the user frame");
    for request_id in &toggles {
        let answered = log.iter().position(|entry| entry["answered"] == *request_id).expect("its answer");
        assert!(answered < user, "the user frame came before the answer to {request_id}: {log:?}");
    }
    w.stop().await;
}

/// 9.4 (card E1203c): in `AUTO`, a toggle that turns a server off and
/// answers an error fails the start with `retry`, and no prompt reaches
/// the process; one that turns a server back on and fails is logged only.
#[tokio::test(flavor = "multi_thread")]
async fn e1203_claude_auto_fails_the_start_when_a_server_stays_on() {
    let (w, chat_id) = toggle_world().await;
    mark(&w, "refuse-pencil");
    mark(&w, "refuse-notion");
    w.send(&chat_id, "first").await;
    let events = wait_events(&w, &chat_id, "the failed start", |events| stops(events) == 1).await;
    let failed = retries(&events);
    assert_eq!(failed.len(), 1, "{failed:?}");
    assert!(failed[0].text.starts_with("The MCP server pencil is off in Bastion"), "{failed:?}");
    assert_eq!(failed[0].level(), pb::NoticeLevel::Error);
    assert_eq!(completed(&events), 0);
    assert!(
        !toggle_log(&w).iter().any(|entry| entry["in"]["type"] == "user"),
        "a prompt reached it"
    );
    assert_eq!(w.read_chat(&chat_id).await.queued, 1, "the prompt waits");

    // Back on only: the start goes on.
    std::fs::remove_file(w.top.join("refuse-pencil")).expect("the file");
    let workspace = w.workspace("beta").await;
    let other = w.chat(&workspace.workspace_id).await;
    w.send(&other.chat_id, "first").await;
    wait_events(&w, &other.chat_id, "the turn", |events| completed(events) == 1).await;
    w.stop().await;
}

/// 9.4 (card E1203c): in `AUTO`, a toggle that turns a server off and gets
/// no answer within `AGENT_INIT_WAIT` fails the start too.
#[tokio::test(flavor = "multi_thread")]
async fn e1203_claude_auto_fails_the_start_when_a_toggle_gets_no_answer() {
    let (w, chat_id) = toggle_world().await;
    w.engine.set_agent_waits(AgentWaits {
        init: TOGGLE_WAIT,
        ..AgentWaits::default()
    });
    mark(&w, "mute-pencil");
    w.send(&chat_id, "first").await;
    let events = wait_events(&w, &chat_id, "the failed start", |events| stops(events) == 1).await;
    let failed = retries(&events);
    assert_eq!(failed.len(), 1, "{failed:?}");
    assert!(failed[0].text.starts_with("The MCP server pencil is off in Bastion"), "{failed:?}");
    assert_eq!(failed[0].level(), pb::NoticeLevel::Error);
    assert!(
        !toggle_log(&w).iter().any(|entry| entry["in"]["type"] == "user"),
        "a prompt reached it"
    );
    w.stop().await;
}

/// 9.4 (card E1203c): in `ASK` the same errors are logged and the start
/// goes on (a card still guards each tool); a toggle with no answer is
/// given up after `AGENT_INIT_WAIT`.
#[tokio::test(flavor = "multi_thread")]
async fn e1203_claude_ask_goes_on_when_a_toggle_fails() {
    let (w, chat_id) = toggle_world().await;
    w.engine.set_agent_waits(AgentWaits {
        init: TOGGLE_WAIT,
        ..AgentWaits::default()
    });
    set_mode(&w, "claude", ApprovalMode::Ask).await;
    mark(&w, "refuse-pencil");
    mark(&w, "mute-notion");
    w.send(&chat_id, "first").await;
    let events = wait_events(&w, &chat_id, "the turn", |events| completed(events) == 1).await;
    assert!(retries(&events).is_empty(), "{:?}", retries(&events));
    w.stop().await;
}

// ------------------------------------------------- the hub and the panel

/// A plain ACP agent (no flavor): a new session, then each prompt ends
/// with `end_turn` once the file `release` is beside it.
const PLAIN_ACP: &str = r#"#!/usr/bin/env python3
import json, os, sys, time
top = os.path.dirname(os.path.abspath(__file__))
if sys.argv[1:2] == ["--version"]:
    print("1.0.0")
    sys.exit(0)
for line in sys.stdin:
    message = json.loads(line)
    method, id_ = message.get("method"), message.get("id")
    if method is None or id_ is None:
        continue
    if method == "initialize":
        result = {"protocolVersion": 1, "agentCapabilities": {"loadSession": True}}
    elif method == "session/new":
        result = {"sessionId": "s1"}
    elif method == "session/load":
        result = {}
    elif method == "session/prompt":
        open(os.path.join(top, "prompted"), "w").close()
        while not os.path.exists(os.path.join(top, "release")):
            time.sleep(0.05)
        os.remove(os.path.join(top, "release"))
        result = {"stopReason": "end_turn"}
    else:
        print(json.dumps({"jsonrpc": "2.0", "id": id_, "error": {"code": -32601, "message": "not here"}}), flush=True)
        continue
    print(json.dumps({"jsonrpc": "2.0", "id": id_, "result": result}), flush=True)
"#;

/// The agent entry `plain`, a plain ACP agent whose program is `PLAIN_ACP`.
async fn add_plain(w: &P4World) {
    let path = w.top.join("plain");
    std::fs::write(&path, PLAIN_ACP).expect("the stand-in");
    std::fs::set_permissions(&path, std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("mode");
    std::fs::write(
        w.top.join("root/state/settings.json"),
        json!({ "claude_path": w.top.join("claude"), "agent_paths": { "plain": path } }).to_string(),
    )
    .expect("the settings");
    let plain = pb::Agent {
        agent_id: "plain".into(),
        kind: pb::AgentKind::Acp as i32,
        name: "Plain".into(),
        command: vec!["plain".into()],
        ..Default::default()
    };
    assert!(matches!(
        w.run(Body::UpsertAgent(pb::UpsertAgent { agent: Some(plain) })).await,
        Ok(Outcome::Agent(_))
    ));
}

/// A chat of the agent entry `agent` in the workspace.
async fn chat_of(w: &P4World, workspace_id: &str, agent: &str) -> String {
    let create = Body::CreateChat(pb::CreateChat {
        workspace_id: workspace_id.to_string(),
        agent: agent.to_string(),
        ..Default::default()
    });
    match w.run(create).await {
        Ok(Outcome::Chat(chat)) => chat.chat_id,
        other => panic!("create_chat: {other:?}"),
    }
}

/// The `asks` of the row of the outside tool `echo` in the tools panel of a chat.
async fn echo_asks(w: &P4World, chat_id: &str) -> bool {
    let list = Body::ListChatTools(pb::ListChatTools {
        chat_id: chat_id.to_string(),
    });
    let tools = match w.run(list).await {
        Ok(Outcome::ChatTools(tools)) => tools,
        other => panic!("list_chat_tools: {other:?}"),
    };
    tools
        .tools
        .iter()
        .find(|row| row.key == format!("hub:{ECHO}"))
        .unwrap_or_else(|| panic!("no row of echo: {tools:?}"))
        .asks
}

/// The server `echo`, ready.
async fn echo_ready(w: &P4World) {
    let log = echo_log(w);
    let server = w
        .upsert_server(P4World::echo_server("echo", &[], &["--log", log.to_str().expect("UTF-8")]))
        .await;
    w.wait_server(&server.server_id, pb::McpServerState::Ready).await;
}

/// 9.6 (card E1203c): the hub rule of `AUTO` is for Claude, Codex and
/// OpenCode only: a plain ACP chat in `AUTO` keeps the engine's question
/// for each outside tool, and its panel says so; a Claude chat's panel
/// says `asks` false in `AUTO` and true in `ASK`.
#[tokio::test(flavor = "multi_thread")]
async fn e1203_a_plain_acp_chat_keeps_the_engine_question() {
    let w = P4World::new().await;
    echo_ready(&w).await;
    add_plain(&w).await;
    let workspace = w.workspace("alpha").await;
    let claude = w.chat(&workspace.workspace_id).await.chat_id;
    let plain = chat_of(&w, &workspace.workspace_id, "plain").await;
    assert!(!echo_asks(&w, &claude).await, "a Claude chat in AUTO");
    assert!(echo_asks(&w, &plain).await, "a plain ACP chat in AUTO");
    set_mode(&w, "claude", ApprovalMode::Ask).await;
    assert!(echo_asks(&w, &claude).await, "a Claude chat in ASK");
    set_mode(&w, "claude", ApprovalMode::Auto).await;

    w.send(&plain, "hold the turn").await;
    let deadline = Instant::now() + PATIENCE;
    while !w.top.join("prompted").exists() {
        assert!(Instant::now() < deadline, "the prompt never came");
        tokio::time::sleep(Duration::from_millis(25)).await;
    }
    let (reply, ()) = tokio::join!(echo(&w, &plain, json!(1)), async {
        let deadline = Instant::now() + PATIENCE;
        let asked = loop {
            if let Some(asked) = hub_questions(&w.events(&plain).await).pop() {
                break asked;
            }
            assert!(Instant::now() < deadline, "AUTO did not ask in a plain ACP chat");
            tokio::time::sleep(Duration::from_millis(30)).await;
        };
        assert_eq!(echo_calls(&w), 0, "the tool ran before the answer");
        let answer = Body::AnswerApproval(pb::AnswerApproval {
            chat_id: plain.clone(),
            request_id: asked.request_id,
            decision: pb::ApprovalOption::AllowOnce as i32,
            message: String::new(),
            choice_id: String::new(),
        });
        assert!(matches!(w.run(answer).await, Ok(Outcome::Done(_))));
    });
    assert_eq!(result_text(&reply.expect("a reply")), ("wrong".to_string(), false));
    assert_eq!(echo_calls(&w), 1);
    std::fs::write(w.top.join("release"), "").expect("release");
    w.stop().await;
}

/// 9.6 (card E1203c): a nested chat runs in the stricter of the caller's
/// and the target's modes. A plain ACP caller in `ASK` starts a Claude
/// chat (`AUTO`) through `run_agent`: its process has `--permission-mode
/// default`, and its panel says that an outside tool asks.
#[tokio::test(flavor = "multi_thread")]
async fn e1203_a_nested_chat_runs_in_the_stricter_mode() {
    let w = P4World::new().await;
    echo_ready(&w).await;
    add_plain(&w).await;
    set_mode(&w, "plain", ApprovalMode::Ask).await;
    let organization = w.organization();
    w.set_tool(&organization, "", "hub:run_agent", ToolState::Always).await;
    let workspace = w.workspace("alpha").await;
    let caller = chat_of(&w, &workspace.workspace_id, "plain").await;
    let call = tools_call(json!(1), "run_agent", json!({ "agent": "claude", "task": "say hi" }));
    let reply = tokio::time::timeout(PATIENCE, w.hub(&mcp(), &caller, &call))
        .await
        .expect("the call ended in time")
        .expect("a reply");
    assert!(!result_text(&reply).1, "{reply}");
    let nested: Vec<String> = w
        .stored(|s| s.parent_chat_ids())
        .into_iter()
        .filter(|(_, parent)| *parent == caller)
        .map(|(chat, _)| chat)
        .collect();
    assert_eq!(nested.len(), 1);
    let starts = w.starts();
    assert_eq!(starts.len(), 1);
    assert!(
        argv_of(&starts[0]).windows(2).any(|pair| pair == ["--permission-mode", "default"]),
        "{starts:?}"
    );
    assert!(echo_asks(&w, &nested[0]).await, "the nested chat runs unasked");
    // The caller's mode back in AUTO: the nested chat is AUTO too.
    set_mode(&w, "plain", ApprovalMode::Auto).await;
    assert!(!echo_asks(&w, &nested[0]).await);
    w.stop().await;
}
