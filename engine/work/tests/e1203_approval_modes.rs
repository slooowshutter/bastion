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
/// starts one with no `--permission-mode`, the line of part 3.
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
        ask[6..9],
        ["--permission-prompt-tool", "stdio", "--append-system-prompt"],
        "{ask:?}"
    );
    assert!(!ask.iter().any(|arg| arg == "--permission-mode"), "{ask:?}");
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
