//! Tests of card E61: the approvals of the three kinds through the whole
//! engine (CONTRACTS-5.md section 9), with the replay agents of
//! `tests/codex-stream/` and `tests/opencode-acp/` and their stand-ins.
//! Each test checks the line that the agent got, the note `approval` before
//! it, and that a refused answer writes nothing.

mod common;

use bastion_agent::Source;
use bastion_agent::notes;
use bastion_protocol::pb;
use bastion_protocol::pb::agent_event::Body as EventBody;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use common::acp_world::AcpWorld;
use common::codex_world::{CodexWorld, approvals, items, turn_completed};
use serde_json::{Value, json};

/// The flags of the replay agent of Codex for every row but the one of
/// 5.8 rule 5 (19.2).
const FLAGS: [&str; 2] = ["--hub-ready", "--only-hub"];

/// The model of the ACP recordings (they set it in their handshake).
const DEEPSEEK: &str = "opencode/deepseek-v4.1-flash-free";

fn answer(chat_id: &str, request_id: &str, decision: pb::ApprovalOption, choice_id: &str, message: &str) -> Body {
    Body::AnswerApproval(pb::AnswerApproval {
        chat_id: chat_id.to_string(),
        request_id: request_id.to_string(),
        decision: decision as i32,
        message: message.to_string(),
        choice_id: choice_id.to_string(),
    })
}

/// The first approval of a chat, once the chat waits for the owner.
async fn first_approval(c: &CodexWorld, chat_id: &str) -> pb::ApprovalRequested {
    let events = c.wait(chat_id, "an approval", |events| !approvals(events).is_empty()).await;
    c.wait_listed(chat_id, "REQUIRES_ACTION", |chat| chat.state() == pb::SessionState::RequiresAction)
        .await;
    approvals(&events).remove(0)
}

/// The answers to the request of the agent with the JSON `id` 0.
fn answers(c: &CodexWorld, chat_id: &str) -> Vec<Value> {
    c.sent(chat_id)
        .into_iter()
        .filter(|line| line["id"] == 0 && (line.get("result").is_some() || line.get("error").is_some()))
        .collect()
}

/// The one note `approval`, and that it comes before the answer (9.1 rule 2).
fn note_before_answer(c: &CodexWorld, chat_id: &str) -> Value {
    let journal = c.journal(chat_id);
    let note = journal
        .iter()
        .position(|(source, line)| *source == Source::Engine && line["bastion"] == "approval")
        .expect("the note");
    let line = journal
        .iter()
        .position(|(source, line)| *source == Source::Sent && line["id"] == 0 && line.get("result").is_some())
        .expect("the answer");
    assert!(note < line, "the note first, then the answer");
    let notes = c.notes(chat_id, "approval");
    assert_eq!(notes.len(), 1);
    notes[0].clone()
}

// ------------------------------------------------------------------ Codex

/// `command-approval` with `ALLOW_ONCE`: `accept`, the note with the
/// outcome `allow_once` and an empty `choice` first; the call runs.
#[tokio::test(flavor = "multi_thread")]
async fn e61_codex_allow_once_writes_accept() {
    let c = CodexWorld::new("command-approval", &FLAGS).await;
    let chat = c.chat().await;
    c.send(&chat.chat_id, "Run it").await;
    let asked = first_approval(&c, &chat.chat_id).await;
    c.answer(&chat.chat_id, &asked.request_id, pb::ApprovalOption::AllowOnce).await;
    let events = c.turns(&chat.chat_id, 1).await;
    assert_eq!(answers(&c, &chat.chat_id), [json!({"id": 0, "result": {"decision": "accept"}})]);
    let note = note_before_answer(&c, &chat.chat_id);
    assert_eq!(
        note,
        json!({"bastion": "approval", "request_id": asked.request_id, "outcome": "allow_once", "by": "user", "choice": ""})
    );
    let call = items(&events)
        .into_iter()
        .find(|item| item.kind() == pb::ItemKind::ToolCall)
        .expect("the call");
    assert_eq!(call.status(), pb::ToolStatus::Completed);
}

/// `deny` with `DENY` and a message: `decline`, and the message is not
/// read (Codex has no `deny_message`, 9.1 rule 4).
#[tokio::test(flavor = "multi_thread")]
async fn e61_codex_deny_writes_decline_and_ignores_the_message() {
    let c = CodexWorld::new("deny", &FLAGS).await;
    let chat = c.chat().await;
    assert!(!chat.capabilities.iter().any(|name| name == "deny_message"));
    c.send(&chat.chat_id, "Run it").await;
    let asked = first_approval(&c, &chat.chat_id).await;
    let done = c
        .run(answer(
            &chat.chat_id,
            &asked.request_id,
            pb::ApprovalOption::Deny,
            "",
            "never run rm",
        ))
        .await;
    assert!(matches!(done, Ok(Outcome::Done(_))));
    c.turns(&chat.chat_id, 1).await;
    assert_eq!(answers(&c, &chat.chat_id), [json!({"id": 0, "result": {"decision": "decline"}})]);
    assert_eq!(note_before_answer(&c, &chat.chat_id)["outcome"], "deny");
    let journal = serde_json::to_string(&c.journal(&chat.chat_id).iter().map(|(_, line)| line).collect::<Vec<_>>()).expect("JSON");
    assert!(!journal.contains("never run rm"), "the message reached nothing");
}

/// `DENY_AND_STOP`: `cancel`, and the note says `deny_and_stop` (the turn
/// is interrupted by Codex itself; the recording goes on as it was).
#[tokio::test(flavor = "multi_thread")]
async fn e61_codex_deny_and_stop_writes_cancel() {
    let c = CodexWorld::new("command-approval", &FLAGS).await;
    let chat = c.chat().await;
    c.send(&chat.chat_id, "Run it").await;
    let asked = first_approval(&c, &chat.chat_id).await;
    c.answer(&chat.chat_id, &asked.request_id, pb::ApprovalOption::DenyAndStop).await;
    let events = c.turns(&chat.chat_id, 1).await;
    assert_eq!(answers(&c, &chat.chat_id), [json!({"id": 0, "result": {"decision": "cancel"}})]);
    assert_eq!(note_before_answer(&c, &chat.chat_id)["outcome"], "deny_and_stop");
    let resolved = events
        .iter()
        .find_map(|event| match &event.body {
            Some(EventBody::ApprovalResolved(resolved)) => Some(resolved.clone()),
            _ => None,
        })
        .expect("approval_resolved");
    assert_eq!(
        (resolved.outcome(), resolved.by()),
        (pb::ApprovalOutcome::DenyAndStop, pb::ApprovalBy::User)
    );
}

/// The MCP question of `hub` with `ALLOW_ONCE`:
/// `{"action":"accept","content":{}}`.
#[tokio::test(flavor = "multi_thread")]
async fn e61_codex_the_mcp_question_with_allow_once() {
    let c = CodexWorld::new("hub", &["--only-hub"]).await;
    let chat = c.chat().await;
    c.send(&chat.chat_id, "Call the tool workspace_info").await;
    let asked = first_approval(&c, &chat.chat_id).await;
    assert_eq!(asked.tool_name, "mcp__bastion__workspace_info");
    c.answer(&chat.chat_id, &asked.request_id, pb::ApprovalOption::AllowOnce).await;
    c.turns(&chat.chat_id, 1).await;
    assert_eq!(
        answers(&c, &chat.chat_id),
        [json!({"id": 0, "result": {"action": "accept", "content": {}}})]
    );
    assert_eq!(note_before_answer(&c, &chat.chat_id)["outcome"], "allow_once");
}

/// Another decision, and a `choice_id`, are `INVALID_ARGUMENT` for Codex:
/// no note, no line, and the card stays; an answer for a request that is
/// not pending is `done` and writes nothing.
#[tokio::test(flavor = "multi_thread")]
async fn e61_codex_another_decision_writes_nothing() {
    let c = CodexWorld::new("command-approval", &FLAGS).await;
    let chat = c.chat().await;
    c.send(&chat.chat_id, "Run it").await;
    let asked = first_approval(&c, &chat.chat_id).await;
    for (decision, choice_id) in [
        (pb::ApprovalOption::AllowSession, ""),
        (pb::ApprovalOption::AllowAlways, ""),
        (pb::ApprovalOption::Unspecified, ""),
        (pb::ApprovalOption::AllowOnce, "accept"),
    ] {
        let error = c
            .run(answer(&chat.chat_id, &asked.request_id, decision, choice_id, ""))
            .await
            .expect_err("refused");
        assert_eq!(error.code, pb::ErrorCode::InvalidArgument as i32, "{decision:?} {choice_id}");
    }
    let done = c.run(answer(&chat.chat_id, "1:99", pb::ApprovalOption::AllowOnce, "", "")).await;
    assert!(matches!(done, Ok(Outcome::Done(_))), "not pending: done");
    assert!(c.notes(&chat.chat_id, "approval").is_empty(), "no note");
    assert!(answers(&c, &chat.chat_id).is_empty(), "no line");
    assert_eq!(c.listed(&chat.chat_id).state(), pb::SessionState::RequiresAction, "the card stays");
    c.answer(&chat.chat_id, &asked.request_id, pb::ApprovalOption::AllowOnce).await;
    c.turns(&chat.chat_id, 1).await;
    // Answered: a second answer is not pending any more.
    c.answer(&chat.chat_id, &asked.request_id, pb::ApprovalOption::Deny).await;
    assert_eq!(answers(&c, &chat.chat_id).len(), 1);
}

/// 9.1 rule 3: the process ends with the request open: `EXPIRED` by
/// `PROCESS_END`, and the chat takes no answer for it.
#[tokio::test(flavor = "multi_thread")]
async fn e61_codex_an_open_approval_expires_at_the_end_of_the_process() {
    let c = CodexWorld::new("command-approval", &FLAGS).await;
    let chat = c.chat().await;
    c.send(&chat.chat_id, "Run it").await;
    let asked = first_approval(&c, &chat.chat_id).await;
    c.stop_chat(&chat.chat_id).await;
    let events = c.events(&chat.chat_id).await;
    let resolved = events
        .iter()
        .find_map(|event| match &event.body {
            Some(EventBody::ApprovalResolved(resolved)) if resolved.request_id == asked.request_id => Some(resolved.clone()),
            _ => None,
        })
        .expect("the approval ended");
    assert_eq!(
        (resolved.outcome(), resolved.by()),
        (pb::ApprovalOutcome::Expired, pb::ApprovalBy::ProcessEnd)
    );
    c.answer(&chat.chat_id, &asked.request_id, pb::ApprovalOption::AllowOnce).await;
    assert!(answers(&c, &chat.chat_id).is_empty(), "nothing for a process that is gone");
}

// -------------------------------------------------------------------- ACP

/// `permission-allow` with a `choice_id`: the option of that choice, and
/// the note holds it as `choice` with the outcome of its kind.
#[tokio::test(flavor = "multi_thread")]
async fn e61_acp_a_choice_id_selects_its_option() {
    let a = AcpWorld::new("permission-allow").await;
    let chat = a.chat_of("opencode", DEEPSEEK).await;
    a.c.send(&chat.chat_id, "Run it").await;
    let asked = first_approval(&a.c, &chat.chat_id).await;
    let ids: Vec<&str> = asked.choices.iter().map(|choice| choice.id.as_str()).collect();
    assert_eq!(ids, ["once", "always", "reject"]);
    // The decision is not read when a choice is given.
    let done =
        a.c.run(answer(&chat.chat_id, &asked.request_id, pb::ApprovalOption::Deny, "once", ""))
            .await;
    assert!(matches!(done, Ok(Outcome::Done(_))));
    let events = a.c.turns(&chat.chat_id, 1).await;
    assert_eq!(
        answers(&a.c, &chat.chat_id),
        [json!({"jsonrpc": "2.0", "id": 0, "result": {"outcome": {"outcome": "selected", "optionId": "once"}}})]
    );
    let note = note_before_answer(&a.c, &chat.chat_id);
    assert_eq!(
        (note["outcome"].as_str(), note["choice"].as_str()),
        (Some("allow_once"), Some("once"))
    );
    assert_eq!(
        events.iter().find_map(turn_completed).expect("end").status(),
        pb::TurnStatus::Completed
    );
}

/// `permission-deny` with the decision `DENY` alone: the first choice of
/// that kind (`reject`).
#[tokio::test(flavor = "multi_thread")]
async fn e61_acp_the_decision_alone_takes_the_first_choice_of_its_kind() {
    let a = AcpWorld::new("permission-deny").await;
    let chat = a.chat_of("opencode", DEEPSEEK).await;
    a.c.send(&chat.chat_id, "Run it").await;
    let asked = first_approval(&a.c, &chat.chat_id).await;
    a.c.answer(&chat.chat_id, &asked.request_id, pb::ApprovalOption::Deny).await;
    a.c.turns(&chat.chat_id, 1).await;
    assert_eq!(
        answers(&a.c, &chat.chat_id)[0]["result"],
        json!({"outcome": {"outcome": "selected", "optionId": "reject"}})
    );
    let note = note_before_answer(&a.c, &chat.chat_id);
    assert_eq!((note["outcome"].as_str(), note["choice"].as_str()), (Some("deny"), Some("reject")));
}

/// A `choice_id` that is not a choice of the request: `INVALID_ARGUMENT`,
/// nothing written, and the card stays; a real one then answers.
#[tokio::test(flavor = "multi_thread")]
async fn e61_acp_a_choice_id_that_is_not_a_choice_is_refused() {
    let a = AcpWorld::new("permission-allow").await;
    let chat = a.chat_of("opencode", DEEPSEEK).await;
    a.c.send(&chat.chat_id, "Run it").await;
    let asked = first_approval(&a.c, &chat.chat_id).await;
    let error =
        a.c.run(answer(
            &chat.chat_id,
            &asked.request_id,
            pb::ApprovalOption::AllowOnce,
            "sometimes",
            "",
        ))
        .await
        .expect_err("not a choice");
    assert_eq!(error.code, pb::ErrorCode::InvalidArgument as i32);
    // `DENY_AND_STOP` is no kind of a choice of ACP.
    let error =
        a.c.run(answer(&chat.chat_id, &asked.request_id, pb::ApprovalOption::DenyAndStop, "", ""))
            .await
            .expect_err("no choice of that kind");
    assert_eq!(error.code, pb::ErrorCode::InvalidArgument as i32);
    assert!(a.c.notes(&chat.chat_id, "approval").is_empty(), "no note");
    assert!(answers(&a.c, &chat.chat_id).is_empty(), "no line");
    assert_eq!(a.c.listed(&chat.chat_id).state(), pb::SessionState::RequiresAction);
    let done =
        a.c.run(answer(
            &chat.chat_id,
            &asked.request_id,
            pb::ApprovalOption::Unspecified,
            "always",
            "",
        ))
        .await;
    assert!(matches!(done, Ok(Outcome::Done(_))));
    a.c.turns(&chat.chat_id, 1).await;
    let note = note_before_answer(&a.c, &chat.chat_id);
    assert_eq!(
        (note["outcome"].as_str(), note["choice"].as_str()),
        (Some("allow_session"), Some("always"))
    );
}

/// A request with no usable choice (9.3): no `choices`, the option `DENY`
/// alone; `DENY` answers `cancelled`, the note says `deny` with an empty
/// `choice`; `ALLOW_ONCE` is refused.
#[tokio::test(flavor = "multi_thread")]
async fn e61_acp_a_request_with_no_usable_choice_is_one_deny() {
    let a = AcpWorld::new("text").await;
    a.c.set("mode", "no-choice");
    let chat = a.chat_of("opencode", "").await;
    a.c.send(&chat.chat_id, "one").await;
    let asked = first_approval(&a.c, &chat.chat_id).await;
    assert!(asked.choices.is_empty());
    assert_eq!(asked.options().collect::<Vec<_>>(), [pb::ApprovalOption::Deny]);
    let error =
        a.c.run(answer(&chat.chat_id, &asked.request_id, pb::ApprovalOption::AllowOnce, "", ""))
            .await
            .expect_err("nothing to allow");
    assert_eq!(error.code, pb::ErrorCode::InvalidArgument as i32);
    a.c.answer(&chat.chat_id, &asked.request_id, pb::ApprovalOption::Deny).await;
    a.c.turns(&chat.chat_id, 1).await;
    let received: Vec<Value> = a.received().into_iter().filter(|line| line["id"] == 0).collect();
    assert_eq!(
        received,
        [json!({"jsonrpc": "2.0", "id": 0, "result": {"outcome": {"outcome": "cancelled"}}})]
    );
    let note = note_before_answer(&a.c, &chat.chat_id);
    assert_eq!((note["outcome"].as_str(), note["choice"].as_str()), (Some("deny"), Some("")));
}

/// An answer for a request that is not pending, in an ACP chat: `done`,
/// and nothing is written.
#[tokio::test(flavor = "multi_thread")]
async fn e61_acp_an_answer_that_is_not_pending_is_done() {
    let a = AcpWorld::new("permission-allow").await;
    let chat = a.chat_of("opencode", DEEPSEEK).await;
    a.c.send(&chat.chat_id, "Run it").await;
    let asked = first_approval(&a.c, &chat.chat_id).await;
    let done =
        a.c.run(answer(&chat.chat_id, "1:7", pb::ApprovalOption::AllowOnce, "once", ""))
            .await;
    assert!(matches!(done, Ok(Outcome::Done(_))));
    assert!(a.c.notes(&chat.chat_id, "approval").is_empty());
    assert!(answers(&a.c, &chat.chat_id).is_empty());
    a.c.answer(&chat.chat_id, &asked.request_id, pb::ApprovalOption::AllowOnce).await;
    a.c.turns(&chat.chat_id, 1).await;
}

// ------------------------------------------------------------------ notes

/// The word of `DENY_AND_STOP` in a note (S5p, 9.1 rule 5), both ways.
#[test]
fn e61_the_word_of_deny_and_stop() {
    assert_eq!(notes::outcome_name(pb::ApprovalOutcome::DenyAndStop), "deny_and_stop");
    assert_eq!(notes::outcome_of("deny_and_stop"), pb::ApprovalOutcome::DenyAndStop);
}
