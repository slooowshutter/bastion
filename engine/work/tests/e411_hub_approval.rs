//! Card E411: the engine question before an outside tool, and the calls that
//! wait (CONTRACTS-4.md 5.3 and section 9; CONTRACTS-3.md section 8 rule 8,
//! 22.5 rows 4 and 8), through `Upper::execute_from` of a real engine with an
//! outside tool of the stdio test server `mcp_echo.py`.
//!
//! The chat is in a turn of a stand-in of `claude` that holds its turn open
//! until the test releases it or interrupts it, and logs each line that it
//! reads, so a test sees what the engine wrote to the agent.

mod common;
mod support;

use std::path::PathBuf;
use std::time::{Duration, Instant};

use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::agent_event::Body as EventBody;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::host_event::Event as HostEvent;
use bastion_protocol::pb::{ApprovalBy, ApprovalOption, ApprovalOutcome, ErrorCode, SessionState, ToolState};
use bastion_term::registry::{Caller, Upper};
use bastion_work::engine::Waits;
use serde_json::{Value, json};
use support::{HOLD_AGENT, P4World, PATIENCE, cancelled, device, in_turn, mcp, result_text, short_waits, stdin_log, tools_call};

/// The hub name of the tool `echo` of the server `echo` (CONTRACTS-4.md 5.1).
const ECHO: &str = "echo__echo";

/// The fixed texts of section 9.
const DENIED: &str = "The owner denied this tool call.";

/// A world with the server `echo` READY (it logs what it gets into
/// `echo.log`), and one chat in a turn of `HOLD_AGENT`.
struct Held {
    w: P4World,
    workspace: pb::Workspace,
    chat_id: String,
}

impl Held {
    async fn new() -> Held {
        Held::with_waits(short_waits()).await
    }

    async fn with_waits(waits: Waits) -> Held {
        let w = P4World::with_waits(waits).await;
        w.ask_mode("claude").await;
        add_echo(&w).await;
        w.claude(HOLD_AGENT);
        let workspace = w.workspace("plain").await;
        let chat_id = w.chat(&workspace.workspace_id).await.chat_id;
        w.send(&chat_id, "hold the turn").await;
        in_turn(&w).await;
        Held { w, workspace, chat_id }
    }
}

/// Adds the stdio server `echo` and waits until it is READY.
async fn add_echo(w: &P4World) {
    let log = echo_log(w);
    let log = log.to_str().expect("a UTF-8 path");
    let server = w.upsert_server(P4World::echo_server("echo", &[], &["--log", log])).await;
    w.wait_server(&server.server_id, pb::McpServerState::Ready).await;
}

fn echo_log(w: &P4World) -> PathBuf {
    w.top.join("echo.log")
}

/// The `tools/call` requests that the server `echo` got.
fn echo_calls(w: &P4World) -> Vec<Value> {
    std::fs::read_to_string(echo_log(w))
        .unwrap_or_default()
        .lines()
        .map(|line| serde_json::from_str::<Value>(line).expect("JSON"))
        .filter(|line| line["method"] == "tools/call")
        .collect()
}

/// A call of the tool `echo` with the id `id`.
fn echo_call(id: Value) -> Value {
    tools_call(id, ECHO, json!({ "expect": "x" }))
}

/// The hub call, with a time limit.
async fn within<T>(future: impl std::future::Future<Output = T>) -> T {
    tokio::time::timeout(PATIENCE, future).await.expect("the call ended in time")
}

/// One call of `echo` with the id `id` on `caller`. The future owns its
/// message, so it can run beside the answer of the test.
async fn echo_once(w: &P4World, caller: &Caller, chat_id: &str, id: Value) -> Option<Value> {
    w.hub(caller, chat_id, &echo_call(id)).await
}

/// `echo_once` within `PATIENCE`.
async fn echo(w: &P4World, caller: &Caller, chat_id: &str, id: Value) -> Option<Value> {
    within(echo_once(w, caller, chat_id, id)).await
}

/// The `approval_requested` events of engine questions (`hub-` prefix).
fn hub_questions(events: &[pb::AgentEvent]) -> Vec<(pb::AgentEvent, pb::ApprovalRequested)> {
    events
        .iter()
        .filter_map(|event| match &event.body {
            Some(EventBody::ApprovalRequested(asked)) if asked.request_id.starts_with("hub-") => Some((event.clone(), asked.clone())),
            _ => None,
        })
        .collect()
}

fn resolutions(events: &[pb::AgentEvent]) -> Vec<pb::ApprovalResolved> {
    events
        .iter()
        .filter_map(|event| match &event.body {
            Some(EventBody::ApprovalResolved(resolved)) => Some(resolved.clone()),
            _ => None,
        })
        .collect()
}

/// Waits for an engine question of the chat that is not resolved yet, and
/// gives its event and the question.
async fn question(w: &P4World, chat_id: &str) -> (pb::AgentEvent, pb::ApprovalRequested) {
    question_besides(w, chat_id, &[]).await
}

/// As `question`, but not one of `known`.
async fn question_besides(w: &P4World, chat_id: &str, known: &[&str]) -> (pb::AgentEvent, pb::ApprovalRequested) {
    let deadline = Instant::now() + PATIENCE;
    loop {
        let events = w.events(chat_id).await;
        let resolved = resolutions(&events);
        let open = hub_questions(&events).into_iter().find(|(_, asked)| {
            !known.contains(&asked.request_id.as_str()) && !resolved.iter().any(|done| done.request_id == asked.request_id)
        });
        if let Some(open) = open {
            return open;
        }
        assert!(Instant::now() < deadline, "no engine question came");
        tokio::time::sleep(Duration::from_millis(30)).await;
    }
}

/// Waits for the `approval_resolved` of `request_id`.
async fn resolution(w: &P4World, chat_id: &str, request_id: &str) -> pb::ApprovalResolved {
    let deadline = Instant::now() + PATIENCE;
    loop {
        let found = resolutions(&w.events(chat_id).await)
            .into_iter()
            .find(|resolved| resolved.request_id == request_id);
        if let Some(found) = found {
            return found;
        }
        assert!(Instant::now() < deadline, "the question {request_id} was never resolved");
        tokio::time::sleep(Duration::from_millis(30)).await;
    }
}

fn answer_body(chat_id: &str, request_id: &str, decision: ApprovalOption, message: &str) -> Body {
    Body::AnswerApproval(pb::AnswerApproval {
        chat_id: chat_id.to_string(),
        request_id: request_id.to_string(),
        decision: decision as i32,
        message: message.to_string(),
        choice_id: String::new(),
    })
}

/// `answer_approval` as the app; it must answer `done`.
async fn answer(w: &P4World, chat_id: &str, request_id: &str, decision: ApprovalOption, message: &str) {
    match w.run(answer_body(chat_id, request_id, decision, message)).await {
        Ok(Outcome::Done(_)) => {}
        other => panic!("answer_approval: {other:?}"),
    }
}

async fn interrupt(w: &P4World, chat_id: &str) {
    let body = Body::InterruptChat(pb::InterruptChat {
        chat_id: chat_id.to_string(),
        cancel_queued: false,
    });
    match w.run(body).await {
        Ok(Outcome::Done(_)) => {}
        other => panic!("interrupt_chat: {other:?}"),
    }
}

fn is_uuid_v4(text: &str) -> bool {
    let bytes = text.as_bytes();
    bytes.len() == 36
        && bytes.iter().enumerate().all(|(at, byte)| match at {
            8 | 13 | 18 | 23 => *byte == b'-',
            14 => *byte == b'4',
            _ => byte.is_ascii_digit() || (b'a'..=b'f').contains(byte),
        })
}

/// The reply of a call that ran `echo`: the server's own result, passed as
/// it came (no `TOKEN` in its environment, so its text is `wrong`).
fn assert_echo_ran(reply: &Option<Value>, id: Value) {
    let reply = reply.as_ref().expect("a reply");
    assert_eq!(reply["id"], id);
    assert_eq!(result_text(reply), ("wrong".to_string(), false), "{reply}");
}

/// A turn of the chat completed with this status.
async fn turn_end(w: &P4World, chat_id: &str) -> pb::TurnCompleted {
    let deadline = Instant::now() + PATIENCE;
    loop {
        let found = w.events(chat_id).await.into_iter().find_map(|event| match event.body {
            Some(EventBody::TurnCompleted(done)) => Some(done),
            _ => None,
        });
        if let Some(found) = found {
            return found;
        }
        assert!(Instant::now() < deadline, "the turn never ended");
        tokio::time::sleep(Duration::from_millis(30)).await;
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e411_allow_once_runs_the_call() {
    let h = Held::new().await;
    let (w, chat_id) = (&h.w, h.chat_id.as_str());
    let caller = mcp();
    let (reply, (event, asked)) = tokio::join!(echo(w, &caller, chat_id, json!(1)), async {
        let (event, asked) = question(w, chat_id).await;
        // The question waits: the chat requires an action, and nothing ran.
        let chat = w.read_chat(chat_id).await;
        assert_eq!(chat.state, SessionState::RequiresAction as i32);
        assert_eq!(chat.pending_approvals, 1);
        assert!(echo_calls(w).is_empty(), "the tool ran before the answer");
        answer(w, chat_id, &asked.request_id, ApprovalOption::AllowOnce, "").await;
        (event, asked)
    });
    // The question (section 9 rule 2).
    let uuid = asked.request_id.strip_prefix("hub-").expect("the prefix hub-");
    assert!(is_uuid_v4(uuid), "{}", asked.request_id);
    assert_eq!(asked.tool_name, "mcp__bastion__echo__echo");
    assert_eq!(asked.title, "echo: echo");
    assert!(
        asked.description.ends_with("Answers ok when it got the token."),
        "{:?}",
        asked.description
    );
    assert_eq!(
        serde_json::from_str::<Value>(&asked.input_json).expect("JSON"),
        json!({ "expect": "x" })
    );
    assert!(!asked.input_cut);
    assert_eq!(
        asked.options,
        [
            ApprovalOption::AllowOnce as i32,
            ApprovalOption::AllowAlways as i32,
            ApprovalOption::Deny as i32
        ]
    );
    assert_eq!(asked.server, "echo");
    assert_eq!(event.item_id, "");
    // The call ran once, with the tool name of the server and the arguments.
    assert_echo_ran(&reply, json!(1));
    let calls = echo_calls(w);
    assert_eq!(calls.len(), 1);
    assert_eq!(calls[0]["params"]["name"], "echo");
    assert_eq!(calls[0]["params"]["arguments"], json!({ "expect": "x" }));
    let resolved = resolution(w, chat_id, &asked.request_id).await;
    assert_eq!(resolved.outcome, ApprovalOutcome::AllowOnce as i32);
    assert_eq!(resolved.by, ApprovalBy::User as i32);
    let chat = w.read_chat(chat_id).await;
    assert_eq!(chat.pending_approvals, 0);
    assert_eq!(chat.state, SessionState::Running as i32, "the turn goes on");
    // "Allow once" writes no row: the next call asks again.
    let rows = w.stored(|s| s.tool_states());
    assert!(rows.iter().all(|row| row.key != format!("hub:{ECHO}")), "{rows:?}");
    let (reply, _) = tokio::join!(echo(w, &caller, chat_id, json!(2)), async {
        let (_, again) = question_besides(w, chat_id, &[&asked.request_id]).await;
        answer(w, chat_id, &again.request_id, ApprovalOption::AllowOnce, "").await;
    });
    assert_echo_ran(&reply, json!(2));
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e411_allow_always_writes_the_profile() {
    let h = Held::new().await;
    let (w, chat_id) = (&h.w, h.chat_id.as_str());
    let organization_id = w.organization();
    let mut host = w.host();
    let caller = mcp();
    let (reply, asked) = tokio::join!(echo(w, &caller, chat_id, json!("a")), async {
        let (_, asked) = question(w, chat_id).await;
        answer(w, chat_id, &asked.request_id, ApprovalOption::AllowAlways, "").await;
        asked
    });
    assert_echo_ran(&reply, json!("a"));
    assert_eq!(echo_calls(w).len(), 1);
    let resolved = resolution(w, chat_id, &asked.request_id).await;
    assert_eq!(resolved.outcome, ApprovalOutcome::AllowAlways as i32);
    assert_eq!(resolved.by, ApprovalBy::User as i32);
    // The row of the organization (workspace ''), and `tools_changed`.
    let rows = w.stored(|s| s.tool_states());
    let row = rows
        .iter()
        .find(|row| row.key == format!("hub:{ECHO}"))
        .unwrap_or_else(|| panic!("no row hub:{ECHO}: {rows:?}"));
    assert_eq!(
        (row.organization_id.as_str(), row.workspace_id.as_str(), row.state.as_str()),
        (organization_id.as_str(), "", "always")
    );
    let deadline = Instant::now() + PATIENCE;
    loop {
        let left = deadline.saturating_duration_since(Instant::now());
        match tokio::time::timeout(left, host.events.recv()).await {
            Ok(Ok((_, HostEvent::ToolsChanged(changed)))) => {
                assert_eq!(
                    changed,
                    pb::ToolsChanged {
                        organization_id: organization_id.clone(),
                        workspace_id: String::new(),
                    }
                );
                break;
            }
            Ok(Ok(_)) => {}
            Ok(Err(error)) => panic!("the host stream ended: {error}"),
            Err(_) => panic!("no tools_changed"),
        }
    }
    // The panel shows it.
    let tools = match w
        .run(Body::ListChatTools(pb::ListChatTools {
            chat_id: chat_id.to_string(),
        }))
        .await
    {
        Ok(Outcome::ChatTools(tools)) => tools,
        other => panic!("list_chat_tools: {other:?}"),
    };
    let entry = tools
        .tools
        .iter()
        .find(|entry| entry.key == format!("hub:{ECHO}"))
        .expect("the row of echo");
    assert_eq!(entry.state, ToolState::Always as i32);
    assert_eq!(entry.scope, pb::ToolScope::Organization as i32);
    assert!(!entry.asks);
    // The next call asks nothing.
    let reply = echo(w, &caller, chat_id, json!("b")).await;
    assert_echo_ran(&reply, json!("b"));
    assert_eq!(hub_questions(&w.events(chat_id).await).len(), 1);
    w.stop().await;
}

/// Finding 11 of the second check: "Always" is written at the scope of the
/// row that decided the state, so a workspace row `on` does not hide it.
#[tokio::test(flavor = "multi_thread")]
async fn e411_always_over_a_workspace_on_row() {
    let h = Held::new().await;
    let (w, chat_id) = (&h.w, h.chat_id.as_str());
    let organization_id = w.organization();
    let workspace_id = h.workspace.workspace_id.clone();
    // The owner turned the tool off and on again in the panel of this
    // workspace: a row `on` of the workspace.
    w.set_tool(&organization_id, &workspace_id, &format!("hub:{ECHO}"), ToolState::On)
        .await;
    let caller = mcp();
    let (reply, _) = tokio::join!(echo(w, &caller, chat_id, json!("a")), async {
        let (_, asked) = question(w, chat_id).await;
        answer(w, chat_id, &asked.request_id, ApprovalOption::AllowAlways, "").await;
    });
    assert_echo_ran(&reply, json!("a"));
    let rows: Vec<(String, String, String)> = w
        .stored(|s| s.tool_states())
        .into_iter()
        .filter(|row| row.key == format!("hub:{ECHO}"))
        .map(|row| (row.organization_id, row.workspace_id, row.state))
        .collect();
    assert_eq!(rows, [(organization_id, workspace_id, "always".to_string())]);
    // The next call asks nothing.
    let reply = echo(w, &caller, chat_id, json!("b")).await;
    assert_echo_ran(&reply, json!("b"));
    assert_eq!(hub_questions(&w.events(chat_id).await).len(), 1);
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e411_deny_gives_the_text_and_message() {
    let h = Held::new().await;
    let (w, chat_id) = (&h.w, h.chat_id.as_str());
    let caller = mcp();
    let (reply, first) = tokio::join!(echo(w, &caller, chat_id, json!(1)), async {
        let (_, asked) = question(w, chat_id).await;
        answer(w, chat_id, &asked.request_id, ApprovalOption::Deny, "Use the other tool.").await;
        asked
    });
    let reply = reply.expect("a reply");
    assert_eq!(reply["id"], 1);
    assert_eq!(result_text(&reply), (format!("{DENIED}\nUse the other tool."), true), "{reply}");
    let resolved = resolution(w, chat_id, &first.request_id).await;
    assert_eq!(resolved.outcome, ApprovalOutcome::Deny as i32);
    assert_eq!(resolved.by, ApprovalBy::User as i32);
    // With no message: the text alone.
    let (reply, _) = tokio::join!(echo(w, &caller, chat_id, json!(2)), async {
        let (_, asked) = question_besides(w, chat_id, &[&first.request_id]).await;
        answer(w, chat_id, &asked.request_id, ApprovalOption::Deny, "").await;
    });
    let reply = reply.expect("a reply");
    assert_eq!(reply["id"], 2);
    assert_eq!(result_text(&reply), (DENIED.to_string(), true), "{reply}");
    assert!(echo_calls(w).is_empty(), "a denied tool ran");
    // A denial writes no row.
    let rows = w.stored(|s| s.tool_states());
    assert!(rows.iter().all(|row| row.key != format!("hub:{ECHO}")), "{rows:?}");
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e411_time_limit_expires() {
    let waits = Waits {
        hub_approval: Duration::from_millis(300),
        ..short_waits()
    };
    let h = Held::with_waits(waits.clone()).await;
    let (w, chat_id) = (&h.w, h.chat_id.as_str());
    let started = Instant::now();
    let reply = echo(w, &mcp(), chat_id, json!(1)).await;
    assert!(started.elapsed() >= waits.hub_approval, "the reply came before the time limit");
    let reply = reply.expect("a reply");
    assert_eq!(reply["id"], 1);
    let (text, is_error) = result_text(&reply);
    assert!(is_error);
    // "Nobody answered in <n> minutes. The tool did not run." with n the
    // minutes of HUB_APPROVAL_WAIT.
    let minutes = text
        .strip_prefix("Nobody answered in ")
        .and_then(|rest| rest.strip_suffix(" minutes. The tool did not run."))
        .unwrap_or_else(|| panic!("not the text of the time limit: {text:?}"));
    assert!(minutes.parse::<u64>().is_ok(), "{text:?}");
    let events = w.events(chat_id).await;
    let questions = hub_questions(&events);
    assert_eq!(questions.len(), 1);
    let request_id = questions[0].1.request_id.clone();
    let resolved = resolution(w, chat_id, &request_id).await;
    assert_eq!(resolved.outcome, ApprovalOutcome::Expired as i32);
    assert_eq!(resolved.by, ApprovalBy::TimeLimit as i32);
    assert_eq!(w.read_chat(chat_id).await.pending_approvals, 0);
    // An answer after it changes nothing.
    answer(w, chat_id, &request_id, ApprovalOption::AllowOnce, "").await;
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert!(echo_calls(w).is_empty(), "the tool ran");
    assert_eq!(resolutions(&w.events(chat_id).await).len(), 1);
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e411_cancel_from_the_agent() {
    let h = Held::new().await;
    let (w, chat_id) = (&h.w, h.chat_id.as_str());
    let caller = mcp();
    let other = mcp();
    let (reply, request_id) = tokio::join!(echo(w, &caller, chat_id, json!(7)), async {
        let (_, asked) = question(w, chat_id).await;
        // The key is (connection, id): the same id on another connection
        // is another call.
        assert_eq!(w.hub(&other, chat_id, &cancelled(json!(7))).await, None);
        tokio::time::sleep(Duration::from_millis(300)).await;
        assert_eq!(w.read_chat(chat_id).await.pending_approvals, 1, "a cancel of another connection");
        assert!(resolutions(&w.events(chat_id).await).is_empty());
        // The cancel of the agent, on the connection of the call.
        assert_eq!(w.hub(&caller, chat_id, &cancelled(json!(7))).await, None);
        asked.request_id
    });
    // No reply for a cancelled request.
    assert_eq!(reply, None);
    let resolved = resolution(w, chat_id, &request_id).await;
    assert_eq!(resolved.outcome, ApprovalOutcome::Cancelled as i32);
    assert_eq!(resolved.by, ApprovalBy::Agent as i32);
    assert_eq!(w.read_chat(chat_id).await.pending_approvals, 0);
    assert!(echo_calls(w).is_empty(), "a cancelled call ran");
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e411_cancel_before_the_call() {
    let h = Held::new().await;
    let (w, chat_id) = (&h.w, h.chat_id.as_str());
    let caller = mcp();
    // The cancel comes first: the engine keeps it.
    assert_eq!(w.hub(&caller, chat_id, &cancelled(json!(9))).await, None);
    let reply = tokio::time::timeout(Duration::from_secs(10), w.hub(&caller, chat_id, &echo_call(json!(9))))
        .await
        .expect("a cancelled call does not wait");
    assert_eq!(reply, None, "a cancelled call gets no reply");
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert!(hub_questions(&w.events(chat_id).await).is_empty(), "a cancelled call asked");
    assert!(echo_calls(w).is_empty(), "a cancelled call ran");
    // Only that key: another id of the connection, and the same id on
    // another connection, ask.
    let other = mcp();
    for (on, id) in [(&caller, json!(10)), (&other, json!(9))] {
        let (reply, _) = tokio::join!(echo(w, on, chat_id, id.clone()), async {
            let (_, asked) = question(w, chat_id).await;
            answer(w, chat_id, &asked.request_id, ApprovalOption::AllowOnce, "").await;
        });
        assert_echo_ran(&reply, id);
    }
    assert_eq!(echo_calls(w).len(), 2);
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e411_interrupt_cancels_the_question() {
    let h = Held::new().await;
    let (w, chat_id) = (&h.w, h.chat_id.as_str());
    let caller = mcp();
    let (reply, request_id) = tokio::join!(echo(w, &caller, chat_id, json!(1)), async {
        let (_, asked) = question(w, chat_id).await;
        interrupt(w, chat_id).await;
        asked.request_id
    });
    assert_eq!(reply, None);
    let resolved = resolution(w, chat_id, &request_id).await;
    assert_eq!(resolved.outcome, ApprovalOutcome::Cancelled as i32);
    assert_eq!(resolved.by, ApprovalBy::Agent as i32);
    assert_eq!(turn_end(w, chat_id).await.status, pb::TurnStatus::Interrupted as i32);
    // A late "Allow once" runs nothing.
    answer(w, chat_id, &request_id, ApprovalOption::AllowOnce, "").await;
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert!(echo_calls(w).is_empty(), "the tool ran after the interrupt");
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e411_turn_end_cancels_the_question() {
    let h = Held::new().await;
    let (w, chat_id) = (&h.w, h.chat_id.as_str());
    let caller = mcp();
    let (reply, request_id) = tokio::join!(echo(w, &caller, chat_id, json!(1)), async {
        let (_, asked) = question(w, chat_id).await;
        // The agent ends its turn by itself.
        common::write(&w.top.join("release"), "");
        asked.request_id
    });
    assert_eq!(reply, None);
    assert_eq!(turn_end(w, chat_id).await.status, pb::TurnStatus::Completed as i32);
    let resolved = resolution(w, chat_id, &request_id).await;
    assert_eq!(resolved.outcome, ApprovalOutcome::Cancelled as i32);
    assert_eq!(resolved.by, ApprovalBy::Agent as i32);
    assert_eq!(w.read_chat(chat_id).await.pending_approvals, 0);
    assert!(echo_calls(w).is_empty(), "the tool ran after the end of the turn");
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e411_connection_end_cancels_the_question() {
    let h = Held::new().await;
    let (w, chat_id) = (&h.w, h.chat_id.as_str());
    let closing = mcp();
    let staying = mcp();
    let (closed_reply, stayed_reply, ()) =
        tokio::join!(echo(w, &closing, chat_id, json!(1)), echo(w, &staying, chat_id, json!(1)), async {
            let (_, first) = question(w, chat_id).await;
            let (_, second) = question_besides(w, chat_id, &[&first.request_id]).await;
            Upper::connection_closed(&w.engine, &closing);
            // Only the question of that connection ends.
            let deadline = Instant::now() + PATIENCE;
            let (ended, open) = loop {
                let resolved = resolutions(&w.events(chat_id).await);
                if let Some(done) = resolved.first() {
                    assert_eq!(resolved.len(), 1, "{resolved:?}");
                    let open = if done.request_id == first.request_id { second } else { first };
                    break (done.clone(), open);
                }
                assert!(Instant::now() < deadline, "the end of the connection ended no question");
                tokio::time::sleep(Duration::from_millis(30)).await;
            };
            assert_eq!(ended.outcome, ApprovalOutcome::Cancelled as i32);
            assert_eq!(ended.by, ApprovalBy::Agent as i32);
            assert_eq!(w.read_chat(chat_id).await.pending_approvals, 1);
            answer(w, chat_id, &open.request_id, ApprovalOption::AllowOnce, "").await;
        });
    assert_eq!(closed_reply, None);
    assert_echo_ran(&stayed_reply, json!(1));
    assert_eq!(echo_calls(w).len(), 1, "only the call of the open connection ran");
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e411_answer_after_the_end_changes_nothing() {
    let h = Held::new().await;
    let (w, chat_id) = (&h.w, h.chat_id.as_str());
    let caller = mcp();
    let (reply, request_id) = tokio::join!(echo(w, &caller, chat_id, json!(3)), async {
        let (_, asked) = question(w, chat_id).await;
        assert_eq!(w.hub(&caller, chat_id, &cancelled(json!(3))).await, None);
        asked.request_id
    });
    assert_eq!(reply, None);
    let resolved = resolution(w, chat_id, &request_id).await;
    assert_eq!(resolved.outcome, ApprovalOutcome::Cancelled as i32);
    let before = w.events(chat_id).await.len();
    // Each answer after the end: `done`, and nothing changes.
    for decision in [ApprovalOption::AllowOnce, ApprovalOption::AllowAlways, ApprovalOption::Deny] {
        answer(w, chat_id, &request_id, decision, "").await;
    }
    tokio::time::sleep(Duration::from_millis(300)).await;
    let events = w.events(chat_id).await;
    assert_eq!(events.len(), before, "an answer after the end wrote an event");
    assert_eq!(resolutions(&events).len(), 1);
    assert!(echo_calls(w).is_empty(), "the tool ran");
    let rows = w.stored(|s| s.tool_states());
    assert!(rows.iter().all(|row| row.key != format!("hub:{ECHO}")), "{rows:?}");
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e411_always_state_asks_nothing() {
    let h = Held::new().await;
    let (w, chat_id) = (&h.w, h.chat_id.as_str());
    let organization_id = w.organization();
    w.set_tool(&organization_id, "", &format!("hub:{ECHO}"), ToolState::Always).await;
    let caller = mcp();
    let reply = echo(w, &caller, chat_id, json!(1)).await;
    assert_echo_ran(&reply, json!(1));
    assert_eq!(echo_calls(w).len(), 1);
    assert!(hub_questions(&w.events(chat_id).await).is_empty(), "ALWAYS asked");
    // A row ON of the workspace holds over the organization: it asks again.
    w.set_tool(&organization_id, &h.workspace.workspace_id, &format!("hub:{ECHO}"), ToolState::On)
        .await;
    let (reply, ()) = tokio::join!(echo(w, &caller, chat_id, json!(2)), async {
        let (_, asked) = question(w, chat_id).await;
        answer(w, chat_id, &asked.request_id, ApprovalOption::AllowOnce, "").await;
    });
    assert_echo_ran(&reply, json!(2));
    assert_eq!(hub_questions(&w.events(chat_id).await).len(), 1);
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e411_device_run_and_workspace_info_ask_nothing() {
    let w = P4World::new().await;
    w.claude(HOLD_AGENT);
    let workspace = w.workspace("plain").await;
    let chat_id = w.chat(&workspace.workspace_id).await.chat_id;
    w.send(&chat_id, "hold the turn").await;
    in_turn(&w).await;
    // A device of the owner.
    let mac = device(&new_id());
    let register = Body::RegisterDevice(pb::RegisterDevice {
        name: "studio".to_string(),
    });
    match w.exec(&mac, register).await {
        Ok(Outcome::Device(_)) => {}
        other => panic!("register_device: {other:?}"),
    }
    let mut stream = match Upper::watch_device(&w.engine, &mac).await {
        Ok(stream) => stream,
        Err(error) => panic!("watch_device: {error}"),
    };
    let caller = mcp();
    // `workspace_info` answers at once.
    let reply = within(w.hub(&caller, &chat_id, &tools_call(json!(1), "workspace_info", json!({})))).await;
    let reply = reply.expect("a reply");
    let (text, is_error) = result_text(&reply);
    assert!(!is_error && !text.is_empty(), "{reply}");
    // `device_run`: the question is on the device, not in the chat.
    let run = tools_call(json!(2), "device_run", json!({ "device": "studio", "command": "hostname" }));
    let (reply, ()) = tokio::join!(within(w.hub(&caller, &chat_id, &run)), async {
        let request = match tokio::time::timeout(PATIENCE, stream.events.recv()).await {
            Ok(Some(pb::device_event::Event::Request(request))) => request,
            other => panic!("no request on the device: {other:?}"),
        };
        assert_eq!(request.command, "hostname");
        assert!(hub_questions(&w.events(&chat_id).await).is_empty(), "the engine asked in the chat");
        let answer = Body::AnswerDeviceRun(pb::AnswerDeviceRun {
            request_id: request.request_id.clone(),
            decision: pb::DeviceDecision::RunOnce as i32,
            result: Some(pb::DeviceRunResult {
                exit_code: Some(0),
                output: "studio\n".to_string(),
                duration_ms: 5,
                ..Default::default()
            }),
        });
        match w.exec(&mac, answer).await {
            Ok(Outcome::Done(_)) => {}
            other => panic!("answer_device_run: {other:?}"),
        }
    });
    let reply = reply.expect("a reply");
    let (text, is_error) = result_text(&reply);
    assert!(!is_error, "{reply}");
    assert!(text.starts_with("exit code 0"), "{text:?}");
    let events = w.events(&chat_id).await;
    assert!(
        !events
            .iter()
            .any(|event| matches!(event.body, Some(EventBody::ApprovalRequested(_)))),
        "a question in the chat"
    );
    assert_eq!(w.read_chat(&chat_id).await.pending_approvals, 0);
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e411_answer_writes_no_line_to_the_agent() {
    let h = Held::new().await;
    let (w, chat_id) = (&h.w, h.chat_id.as_str());
    let caller = mcp();
    let read_before = stdin_log(w).len();
    let mut asked_ids = Vec::new();
    for (id, decision) in [(1, ApprovalOption::AllowOnce), (2, ApprovalOption::Deny)] {
        let (reply, request_id) = tokio::join!(echo(w, &caller, chat_id, json!(id)), async {
            let known: Vec<&str> = asked_ids.iter().map(String::as_str).collect();
            let (_, asked) = question_besides(w, chat_id, &known).await;
            answer(w, chat_id, &asked.request_id, decision, "no").await;
            asked.request_id
        });
        assert!(reply.is_some(), "the answer is the reply of the hub call");
        asked_ids.push(request_id);
    }
    tokio::time::sleep(Duration::from_millis(300)).await;
    let read = stdin_log(w);
    assert_eq!(read.len(), read_before, "the engine wrote to the agent: {read:?}");
    assert!(
        !read.iter().any(|line| line["type"] == "control_response"),
        "a control_response went to the agent: {read:?}"
    );
    for request_id in &asked_ids {
        assert!(
            !read.iter().any(|line| line.to_string().contains(request_id.as_str())),
            "the agent got a line about {request_id}"
        );
    }
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e411_allow_always_on_an_agent_question_is_refused() {
    let w = P4World::new().await;
    w.ask_mode("claude").await;
    add_echo(&w).await;
    // The agent asks for its own tool `Write` (the D1 fixture `allow`).
    w.replay("allow", "");
    let workspace = w.workspace("plain").await;
    let chat_id = w.chat(&workspace.workspace_id).await.chat_id;
    w.send(&chat_id, "Write the file").await;
    let deadline = Instant::now() + PATIENCE;
    let agent_question = loop {
        let found = w.events(&chat_id).await.into_iter().find_map(|event| match event.body {
            Some(EventBody::ApprovalRequested(asked)) => Some(asked),
            _ => None,
        });
        if let Some(found) = found {
            break found;
        }
        assert!(Instant::now() < deadline, "the agent never asked");
        tokio::time::sleep(Duration::from_millis(30)).await;
    };
    assert!(!agent_question.request_id.starts_with("hub-"));
    assert_eq!(agent_question.server, "");
    let caller = mcp();
    let (reply, ()) = tokio::join!(echo(&w, &caller, &chat_id, json!(1)), async {
        let (_, engine_question) = question(&w, &chat_id).await;
        // ALLOW_ALWAYS on the question of the agent: INVALID_ARGUMENT, and
        // the question still waits.
        let error = w
            .refused(
                &support::app(),
                answer_body(&chat_id, &agent_question.request_id, ApprovalOption::AllowAlways, ""),
            )
            .await;
        assert_eq!(error.code, ErrorCode::InvalidArgument as i32);
        assert_eq!(w.read_chat(&chat_id).await.pending_approvals, 2);
        assert!(
            resolutions(&w.events(&chat_id).await)
                .iter()
                .all(|done| done.request_id != agent_question.request_id)
        );
        // On the engine question it is an answer.
        answer(&w, &chat_id, &engine_question.request_id, ApprovalOption::AllowAlways, "").await;
    });
    assert_echo_ran(&reply, json!(1));
    // The question of the agent takes ALLOW_ONCE, and its turn goes on.
    answer(&w, &chat_id, &agent_question.request_id, ApprovalOption::AllowOnce, "").await;
    let resolved = resolution(&w, &chat_id, &agent_question.request_id).await;
    assert_eq!(resolved.outcome, ApprovalOutcome::AllowOnce as i32);
    assert_eq!(turn_end(&w, &chat_id).await.status, pb::TurnStatus::Completed as i32);
    w.stop().await;
}

/// The schema of part 4 has no `choice_id` (part 5): the choice that is not
/// an answer of an engine question is `ALLOW_SESSION`.
#[tokio::test(flavor = "multi_thread")]
async fn e411_choice_on_an_engine_question_is_refused() {
    let h = Held::new().await;
    let (w, chat_id) = (&h.w, h.chat_id.as_str());
    let caller = mcp();
    let (reply, ()) = tokio::join!(echo(w, &caller, chat_id, json!(1)), async {
        let (_, asked) = question(w, chat_id).await;
        for decision in [ApprovalOption::AllowSession, ApprovalOption::Unspecified] {
            let error = w
                .refused(&support::app(), answer_body(chat_id, &asked.request_id, decision, ""))
                .await;
            assert_eq!(error.code, ErrorCode::InvalidArgument as i32, "{decision:?}");
        }
        // The question still waits, and nothing ran.
        assert_eq!(w.read_chat(chat_id).await.pending_approvals, 1);
        assert!(resolutions(&w.events(chat_id).await).is_empty());
        assert!(echo_calls(w).is_empty());
        answer(w, chat_id, &asked.request_id, ApprovalOption::AllowOnce, "").await;
    });
    assert_echo_ran(&reply, json!(1));
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e411_restart_expires_the_question() {
    let mut h = Held::new().await;
    let chat_id = h.chat_id.clone();
    let caller: Caller = mcp();
    let w = &h.w;
    let (reply, request_id) = tokio::join!(tokio::time::timeout(PATIENCE, echo_once(w, &caller, &chat_id, json!(1))), async {
        let (_, asked) = question(w, &chat_id).await;
        // The planned stop ends the process of the chat.
        w.engine.stop_agents().await;
        asked.request_id
    });
    // The end of its process ends the call: no reply.
    assert_eq!(reply.expect("the call ended with the process"), None);
    h.w.restart().await;
    let w = &h.w;
    let resolved = resolution(w, &chat_id, &request_id).await;
    assert_eq!(resolved.outcome, ApprovalOutcome::Expired as i32);
    assert_eq!(resolved.by, ApprovalBy::ProcessEnd as i32);
    assert_eq!(w.read_chat(&chat_id).await.pending_approvals, 0);
    // An answer after the restart changes nothing.
    let before = w.events(&chat_id).await.len();
    answer(w, &chat_id, &request_id, ApprovalOption::AllowOnce, "").await;
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert_eq!(w.events(&chat_id).await.len(), before);
    assert!(echo_calls(w).is_empty(), "the tool ran");
    w.stop().await;
}

/// Finding 1 of the second code check: a call that reaches the question
/// after its turn ended asks nothing and runs nothing (5.3). The old code
/// wrote the question on the idle chat.
#[tokio::test(flavor = "multi_thread")]
async fn e411_no_open_turn_asks_nothing() {
    let h = Held::new().await;
    let (w, chat_id) = (&h.w, h.chat_id.as_str());
    common::write(&w.top.join("release"), "");
    assert_eq!(turn_end(w, chat_id).await.status, pb::TurnStatus::Completed as i32);
    let caller = mcp();
    let reply = echo(w, &caller, chat_id, json!(1)).await;
    assert_eq!(reply, None, "a call with no open turn got a reply");
    assert!(hub_questions(&w.events(chat_id).await).is_empty(), "a question on an idle chat");
    let chat = w.read_chat(chat_id).await;
    assert_eq!(chat.pending_approvals, 0);
    assert_ne!(chat.state, SessionState::RequiresAction as i32);
    assert!(echo_calls(w).is_empty(), "the tool ran");
    w.stop().await;
}

/// Finding 8 of the second code check: a question whose call is dropped
/// (its task aborted) is closed, and a late answer runs nothing. The old
/// code kept its waiter in a static map, and the late answer wrote a note
/// for a call that no longer existed.
#[tokio::test(flavor = "multi_thread")]
async fn e411_dropped_call_closes_its_question() {
    let h = Held::new().await;
    let (w, chat_id) = (&h.w, h.chat_id.as_str());
    let caller = mcp();
    let mut call = Box::pin(echo_once(w, &caller, chat_id, json!(1)));
    let asked = tokio::select! {
        reply = &mut call => panic!("the call ended before its question: {reply:?}"),
        (_, asked) = question(w, chat_id) => asked,
    };
    drop(call);
    let resolved = resolution(w, chat_id, &asked.request_id).await;
    assert_eq!(resolved.outcome, ApprovalOutcome::Cancelled as i32);
    assert_eq!(resolved.by, ApprovalBy::Agent as i32);
    assert_eq!(w.read_chat(chat_id).await.pending_approvals, 0);
    let before = w.events(chat_id).await.len();
    answer(w, chat_id, &asked.request_id, ApprovalOption::AllowAlways, "").await;
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert_eq!(w.events(chat_id).await.len(), before, "a late answer wrote an event");
    let rows = w.stored(|s| s.tool_states());
    assert!(rows.iter().all(|row| row.key != format!("hub:{ECHO}")), "{rows:?}");
    assert!(echo_calls(w).is_empty(), "the tool ran");
    w.stop().await;
}
