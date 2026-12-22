//! Card E414: the hub tool `run_agent` (CONTRACTS-4.md section 13, 5.3
//! "Every call that waits ends", 9), and the model rule of `create_chat`
//! and `update_chat` (22.5, row 11.1). Before part 5 the nested chat is a
//! second chat of `claude` (13.2 rule 11): both chats run `NEST_AGENT`, a
//! stand-in whose answer depends on its prompt.

mod common;
mod support;

use std::time::{Duration, Instant};

use bastion_core::limits::{CHATS_MAX, RUN_AGENT_RESULT_MAX_BYTES, SUBAGENT_MODEL_MAX_BYTES};
use bastion_protocol::pb;
use bastion_protocol::pb::agent_event::Body as EventBody;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::{ApprovalOption, ErrorCode, ToolState, TurnStatus};
use bastion_term::registry::{Caller, Upper};
use bastion_work::engine::Waits;
use serde_json::{Value, json};
use support::{P4World, PATIENCE, cancelled, in_turn, mcp, result_text, short_waits, tools_call};

/// A stand-in of `claude`. The text of a prompt says what the turn does:
/// `answer:<text>` completes with that text, `big:<n>` completes with `n`
/// bytes of `y`, `fail:<text>` fails with that error, anything else stays
/// open until the file `release` appears or an `interrupt` comes.
const NEST_AGENT: &str = r#"#!/usr/bin/env python3
import json, os, select, sys
top = os.path.dirname(os.path.abspath(__file__))
release = os.path.join(top, "release")
with open(os.path.join(top, "argv.jsonl"), "a") as log:
    log.write(json.dumps({"argv": sys.argv[1:]}) + "\n")
def emit(frame):
    sys.stdout.write(json.dumps(frame) + "\n")
    sys.stdout.flush()
if "-p" in sys.argv:
    sys.stdin.readline()
    emit({"type": "result", "subtype": "success", "result": ""})
    sys.exit(0)
turns = 0
open_turn = False
usage = {"script": {"inputTokens": 1, "outputTokens": 1, "cacheReadInputTokens": 0, "cacheCreationInputTokens": 0, "costUSD": 0.0, "contextWindow": 1000}}
def text_of(got):
    content = got.get("message", {}).get("content", [])
    if isinstance(content, str):
        return content
    return "".join(c.get("text", "") for c in content if isinstance(c, dict))
def say(text):
    message = "msg_%d" % turns
    emit({"type": "stream_event", "event": {"type": "message_start", "message": {"id": message}}})
    emit({"type": "stream_event", "event": {"type": "content_block_start", "index": 0, "content_block": {"type": "text", "text": ""}}})
    emit({"type": "stream_event", "event": {"type": "content_block_delta", "index": 0, "delta": {"type": "text_delta", "text": text}}})
    emit({"type": "assistant", "uuid": "a-%d" % turns, "message": {"id": message, "model": "script", "content": [{"type": "text", "text": text}], "usage": {"input_tokens": 1, "output_tokens": 1}}})
def finish(subtype, reason, errors=None):
    global open_turn
    open_turn = False
    frame = {"type": "result", "subtype": subtype, "terminal_reason": reason, "is_error": subtype != "success", "uuid": "r-%d" % turns, "duration_ms": 5, "num_turns": 1, "modelUsage": usage}
    if errors:
        frame["errors"] = errors
    emit(frame)
buffer = b""
while True:
    if open_turn and os.path.exists(release):
        os.remove(release)
        say("released")
        finish("success", "completed")
    ready, _, _ = select.select([0], [], [], 0.05)
    if not ready:
        continue
    chunk = os.read(0, 65536)
    if not chunk:
        break
    buffer += chunk
    while b"\n" in buffer:
        line, buffer = buffer.split(b"\n", 1)
        if not line.strip():
            continue
        with open(os.path.join(top, "stdin.log"), "ab") as log:
            log.write(line + b"\n")
        got = json.loads(line)
        if got.get("type") == "control_request":
            emit({"type": "control_response", "response": {"subtype": "success", "request_id": got["request_id"]}})
            if got.get("request", {}).get("subtype") == "interrupt" and open_turn:
                finish("error_during_execution", "aborted_streaming")
        elif got.get("type") == "user":
            turns += 1
            open_turn = True
            emit({"type": "system", "subtype": "init", "session_id": "5c7e2f0a-1111-4222-8333-%012d" % (os.getpid() % 10**12), "claude_code_version": "0.0.1", "model": "script"})
            text = text_of(got)
            if text.startswith("answer:"):
                say(text[len("answer:"):])
                finish("success", "completed")
            elif text.startswith("big:"):
                say("y" * int(text[len("big:"):]))
                finish("success", "completed")
            elif text.startswith("fail:"):
                finish("error_during_execution", "", [text[len("fail:"):]])
"#;

/// The waits of a test that reaches the time limit of `run_agent`. A nested
/// run must start its turn, and a good one must end it, within the limit:
/// with one second a busy Mac did neither.
fn limited_waits() -> Waits {
    Waits {
        run_agent: Duration::from_secs(5),
        ..short_waits()
    }
}

/// A world whose `claude` is `NEST_AGENT`, and a chat in a turn that stays open.
struct Nest {
    w: P4World,
    workspace: pb::Workspace,
    parent: String,
}

impl Nest {
    async fn new(always: bool) -> Nest {
        Nest::with_waits(short_waits(), always).await
    }

    /// `always`: `hub:run_agent` is ALWAYS for the organization, so no card.
    async fn with_waits(waits: Waits, always: bool) -> Nest {
        let w = P4World::with_waits(waits).await;
        w.claude(NEST_AGENT);
        let workspace = w.workspace("plain").await;
        if always {
            w.set_tool(&w.organization(), "", "hub:run_agent", ToolState::Always).await;
        }
        let parent = w.chat(&workspace.workspace_id).await.chat_id;
        w.send(&parent, "hold the turn").await;
        in_turn(&w).await;
        Nest { w, workspace, parent }
    }

    /// The chats whose parent is `parent`.
    fn nested(&self) -> Vec<String> {
        let parents = self.w.stored(|s| s.parent_chat_ids());
        parents
            .into_iter()
            .filter(|(_, parent)| *parent == self.parent)
            .map(|(chat, _)| chat)
            .collect()
    }

    fn chat_count(&self) -> usize {
        self.w.stored(|s| s.chats_of(&self.workspace.workspace_id)).len()
    }
}

/// One call of `run_agent` with the JSON-RPC id `id`; the future owns its message.
async fn run_agent(w: &P4World, caller: &Caller, chat_id: &str, id: Value, arguments: Value) -> Option<Value> {
    let message = tools_call(id, "run_agent", arguments);
    tokio::time::timeout(PATIENCE, w.hub(caller, chat_id, &message))
        .await
        .expect("the call ended in time")
}

fn task(agent: &str, task: &str) -> Value {
    json!({ "agent": agent, "task": task })
}

fn reply_text(reply: Option<Value>) -> (String, bool) {
    result_text(&reply.expect("a reply"))
}

/// The first `turn_completed` of a chat.
async fn first_turn_end(w: &P4World, chat_id: &str) -> pb::TurnCompleted {
    let deadline = Instant::now() + PATIENCE;
    loop {
        let found = w.events(chat_id).await.into_iter().find_map(|event| match event.body {
            Some(EventBody::TurnCompleted(done)) => Some(done),
            _ => None,
        });
        if let Some(found) = found {
            return found;
        }
        assert!(Instant::now() < deadline, "the turn of {chat_id} never ended");
        tokio::time::sleep(Duration::from_millis(30)).await;
    }
}

/// Waits until the parent has one nested chat that is in its turn.
async fn nested_in_turn(n: &Nest) -> String {
    let deadline = Instant::now() + PATIENCE;
    loop {
        if let Some(chat_id) = n.nested().into_iter().next() {
            let started =
                n.w.events(&chat_id)
                    .await
                    .iter()
                    .any(|e| matches!(e.body, Some(EventBody::TurnStarted(_))));
            if started {
                return chat_id;
            }
        }
        assert!(Instant::now() < deadline, "no nested chat in a turn");
        tokio::time::sleep(Duration::from_millis(30)).await;
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e414_nested_chat_made_and_result_returned() {
    let n = Nest::new(false).await;
    let w = &n.w;
    // The panel: `run_agent` is offered, and asks (state ON by default).
    let list = Body::ListChatTools(pb::ListChatTools { chat_id: n.parent.clone() });
    let tools = match w.run(list).await {
        Ok(Outcome::ChatTools(tools)) => tools,
        other => panic!("list_chat_tools: {other:?}"),
    };
    let row = tools
        .tools
        .iter()
        .find(|row| row.key == "hub:run_agent")
        .expect("the row of run_agent");
    assert!(row.offered && row.asks, "{row:?}");
    assert_eq!(row.state, ToolState::On as i32);
    let caller = mcp();
    let arguments = json!({ "agent": "claude", "model": "haiku-x", "task": "answer:forty-two" });
    let (reply, ()) = tokio::join!(run_agent(w, &caller, &n.parent, json!(1), arguments), async {
        // The engine question of section 9 comes first (`hub:run_agent` is ON).
        let deadline = Instant::now() + PATIENCE;
        let asked = loop {
            let found = w.events(&n.parent).await.into_iter().find_map(|event| match event.body {
                Some(EventBody::ApprovalRequested(asked)) if asked.request_id.starts_with("hub-") => Some(asked),
                _ => None,
            });
            if let Some(found) = found {
                break found;
            }
            assert!(Instant::now() < deadline, "no engine question");
            tokio::time::sleep(Duration::from_millis(30)).await;
        };
        assert_eq!((asked.title.as_str(), asked.server.as_str()), ("Run another agent", "bastion"));
        assert_eq!(asked.tool_name, "mcp__bastion__run_agent");
        assert!(n.nested().is_empty(), "the chat was made before the answer");
        let answer = Body::AnswerApproval(pb::AnswerApproval {
            chat_id: n.parent.clone(),
            request_id: asked.request_id,
            decision: ApprovalOption::AllowOnce as i32,
            message: String::new(),
            choice_id: String::new(),
        });
        assert!(matches!(w.run(answer).await, Ok(Outcome::Done(_))));
    });
    let (text, is_error) = reply_text(reply);
    assert!(!is_error, "{text}");
    assert_eq!(text, "forty-two\n(chat: answer:forty-two)");
    let nested = n.nested();
    assert_eq!(nested.len(), 1);
    let chat = w.read_chat(&nested[0]).await;
    assert_eq!(chat.parent_chat_id, n.parent);
    assert_eq!(chat.workspace_id, n.workspace.workspace_id);
    assert_eq!(
        (chat.agent.as_str(), chat.model.as_str(), chat.title.as_str()),
        ("claude", "haiku-x", "answer:forty-two")
    );
    // The task is its prompt, and the chat stays after the run.
    let prompt = w.events(&nested[0]).await.into_iter().find_map(|event| match event.body {
        Some(EventBody::Prompt(prompt)) => Some(prompt),
        _ => None,
    });
    let blocks = prompt.expect("the prompt of the nested chat").blocks;
    assert_eq!(blocks[0].block, Some(pb::prompt_block::Block::Text("answer:forty-two".to_string())));
    assert_eq!(first_turn_end(w, &nested[0]).await.status, TurnStatus::Completed as i32);
    let starts = w.starts();
    assert!(
        starts
            .iter()
            .any(|start| start["argv"].to_string().contains("\"--model\",\"haiku-x\"")),
        "the nested chat did not start with its model: {starts:?}"
    );
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e414_parent_gets_nested_run_event() {
    let n = Nest::new(true).await;
    let arguments = json!({ "agent": "claude", "model": "m1", "task": "answer:done\nand more lines" });
    let (_, is_error) = reply_text(run_agent(&n.w, &mcp(), &n.parent, json!(1), arguments).await);
    assert!(!is_error);
    let nested = n.nested();
    assert_eq!(nested.len(), 1);
    let runs: Vec<pb::NestedRun> =
        n.w.events(&n.parent)
            .await
            .into_iter()
            .filter_map(|event| match event.body {
                Some(EventBody::NestedRun(run)) => Some(run),
                _ => None,
            })
            .collect();
    assert_eq!(
        runs,
        [pb::NestedRun {
            chat_id: nested[0].clone(),
            agent: "claude".to_string(),
            model: "m1".to_string(),
            title: "answer:done".to_string(),
        }]
    );
    n.w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e414_one_run_at_a_time_for_a_workspace() {
    let n = Nest::new(true).await;
    let w = &n.w;
    let caller = mcp();
    let (first, ()) = tokio::join!(run_agent(w, &caller, &n.parent, json!(1), task("claude", "slow")), async {
        nested_in_turn(&n).await;
        let started = Instant::now();
        let (text, is_error) = reply_text(run_agent(w, &mcp(), &n.parent, json!(2), task("claude", "answer:x")).await);
        assert!(started.elapsed() < Duration::from_secs(5), "the second call waited");
        assert_eq!(
            (text.as_str(), is_error),
            ("Another agent runs in this workspace now. Try again when it ends.", true)
        );
        assert_eq!(n.nested().len(), 1, "no queue");
        assert_eq!(w.hub(&caller, &n.parent, &cancelled(json!(1))).await, None);
    });
    assert_eq!(first, None);
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e414_nested_chat_cannot_run_agent() {
    let n = Nest::new(true).await;
    let (_, is_error) = reply_text(run_agent(&n.w, &mcp(), &n.parent, json!(1), task("claude", "answer:x")).await);
    assert!(!is_error);
    let nested = n.nested().remove(0);
    let (text, is_error) = reply_text(run_agent(&n.w, &mcp(), &nested, json!(1), task("claude", "answer:y")).await);
    assert_eq!((text.as_str(), is_error), ("A nested chat cannot start another agent.", true));
    let parents = n.w.stored(|s| s.parent_chat_ids());
    assert_eq!(parents.len(), 1, "a second level was made: {parents:?}");
    n.w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e414_unknown_agent() {
    let n = Nest::new(true).await;
    let before = n.chat_count();
    let (text, is_error) = reply_text(run_agent(&n.w, &mcp(), &n.parent, json!(1), task("nope", "answer:x")).await);
    // The registry of the host (CONTRACTS-4.md 13.1, changed 25 Nov 2026).
    let agents: Vec<String> = n.w.stored(|s| s.agents()).into_iter().map(|agent| agent.agent_id).collect();
    assert!(agents.iter().any(|id| id == "codex"), "{agents:?}");
    let listed = format!("No agent nope. Agents: {}.", agents.join(", "));
    assert_eq!((text.as_str(), is_error), (listed.as_str(), true));
    assert_eq!(n.chat_count(), before);
    n.w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e414_model_with_a_dash_is_refused() {
    let n = Nest::new(true).await;
    let before = n.chat_count();
    for model in ["--dangerously-skip-permissions", "-x", "two words", "tab\there"] {
        let arguments = json!({ "agent": "claude", "model": model, "task": "answer:x" });
        let (text, is_error) = reply_text(run_agent(&n.w, &mcp(), &n.parent, json!(1), arguments).await);
        assert!(is_error, "{model:?}");
        assert_eq!(text, format!("Not a model name: {model}."));
    }
    let long = "m".repeat(SUBAGENT_MODEL_MAX_BYTES + 1);
    let arguments = json!({ "agent": "claude", "model": long, "task": "answer:x" });
    let (text, is_error) = reply_text(run_agent(&n.w, &mcp(), &n.parent, json!(1), arguments).await);
    assert!(is_error && text.starts_with("Not a model name: "), "{text:?}");
    assert!(
        text.len() < 64 + "Not a model name: .".len() + 8,
        "the model is cut at 64 bytes: {text:?}"
    );
    assert_eq!(n.chat_count(), before, "a chat was made");
    n.w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e414_create_chat_refuses_a_bad_model() {
    let w = P4World::new().await;
    let workspace = w.workspace("plain").await;
    let create = |model: &str| {
        Body::CreateChat(pb::CreateChat {
            workspace_id: workspace.workspace_id.clone(),
            account: String::new(),
            model: model.to_string(),
            effort: String::new(),
            agent: String::new(),
        })
    };
    for model in ["-x", "--dangerously-skip-permissions", "a b", "a\u{1}b"] {
        let error = w.refused(&support::app(), create(model)).await;
        assert_eq!(error.code, ErrorCode::InvalidArgument as i32, "{model:?}");
        assert_eq!(error.message, format!("Not a model name: {model}."));
    }
    let error = w.refused(&support::app(), create(&"m".repeat(SUBAGENT_MODEL_MAX_BYTES + 1))).await;
    assert_eq!(error.code, ErrorCode::InvalidArgument as i32);
    let longest = "m".repeat(SUBAGENT_MODEL_MAX_BYTES);
    let chat = w.chat_with_model(&workspace.workspace_id, &longest).await;
    assert_eq!(chat.model, longest);
    let update = |model: &str| {
        Body::UpdateChat(pb::UpdateChat {
            chat_id: chat.chat_id.clone(),
            model: Some(model.to_string()),
            ..Default::default()
        })
    };
    let error = w.refused(&support::app(), update("-x")).await;
    assert_eq!(error.code, ErrorCode::InvalidArgument as i32);
    assert_eq!(error.message, "Not a model name: -x.");
    assert!(matches!(w.run(update("claude-haiku-4")).await, Ok(Outcome::Chat(_))));
    assert!(matches!(w.run(update("")).await, Ok(Outcome::Chat(_))), "empty is the default");
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e414_time_limit_interrupts() {
    let n = Nest::with_waits(limited_waits(), true).await;
    let started = Instant::now();
    let (text, is_error) = reply_text(run_agent(&n.w, &mcp(), &n.parent, json!(1), task("claude", "slow")).await);
    assert!(started.elapsed() >= limited_waits().run_agent);
    assert!(is_error);
    let minutes = text
        .strip_prefix("The agent did not end in ")
        .and_then(|rest| rest.strip_suffix(" minutes. It was stopped. Its chat stays."))
        .unwrap_or_else(|| panic!("{text:?}"));
    assert!(minutes.parse::<u64>().is_ok(), "{text:?}");
    let nested = n.nested();
    assert_eq!(nested.len(), 1, "the chat stays");
    assert_eq!(first_turn_end(&n.w, &nested[0]).await.status, TurnStatus::Interrupted as i32);
    n.w.stop().await;
}

/// A slow nested run; `end` ends the call in one of the ways of 5.3: no
/// reply, and the nested turn is interrupted.
async fn ended_by(n: &Nest, end: impl AsyncFnOnce(&Nest, &Caller)) {
    let caller = mcp();
    let (reply, ()) = tokio::join!(run_agent(&n.w, &caller, &n.parent, json!(5), task("claude", "slow")), async {
        nested_in_turn(n).await;
        end(n, &caller).await;
    });
    assert_eq!(reply, None);
    let nested = n.nested().remove(0);
    assert_eq!(first_turn_end(&n.w, &nested).await.status, TurnStatus::Interrupted as i32);
}

#[tokio::test(flavor = "multi_thread")]
async fn e414_cancel_interrupts() {
    let n = Nest::new(true).await;
    ended_by(&n, async |n, caller| {
        assert_eq!(n.w.hub(caller, &n.parent, &cancelled(json!(5))).await, None);
    })
    .await;
    n.w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e414_parent_interrupt_stops_the_nested_run() {
    let n = Nest::new(true).await;
    ended_by(&n, async |n, _| {
        let interrupt = Body::InterruptChat(pb::InterruptChat {
            chat_id: n.parent.clone(),
            cancel_queued: false,
        });
        assert!(matches!(n.w.run(interrupt).await, Ok(Outcome::Done(_))));
    })
    .await;
    n.w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e414_failed_turn_is_an_error() {
    let n = Nest::new(true).await;
    let (text, is_error) = reply_text(run_agent(&n.w, &mcp(), &n.parent, json!(1), task("claude", "fail:it broke")).await);
    assert!(is_error);
    assert!(text.starts_with("The agent's turn ended: "), "{text:?}");
    assert!(text.contains("it broke"), "{text:?}");
    assert_eq!(n.nested().len(), 1, "the chat stays");
    n.w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e414_result_cut() {
    let n = Nest::new(true).await;
    let size = RUN_AGENT_RESULT_MAX_BYTES * 2;
    let title = format!("big:{size}");
    let (text, is_error) = reply_text(run_agent(&n.w, &mcp(), &n.parent, json!(1), task("claude", &title)).await);
    assert!(!is_error);
    let (body, chat) = text.rsplit_once('\n').expect("the chat line");
    assert_eq!(chat, format!("(chat: {title})"));
    let kept = body
        .strip_suffix("\n[cut by Bastion]")
        .unwrap_or_else(|| panic!("no cut line: …{}", &body[body.len().saturating_sub(40)..]));
    assert!(kept.bytes().all(|b| b == b'y'));
    assert!(
        kept.len() <= RUN_AGENT_RESULT_MAX_BYTES && kept.len() > RUN_AGENT_RESULT_MAX_BYTES / 2,
        "{}",
        kept.len()
    );
    n.w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e414_chats_max() {
    let n = Nest::new(true).await;
    while n.chat_count() < CHATS_MAX {
        n.w.chat(&n.workspace.workspace_id).await;
    }
    let (text, is_error) = reply_text(run_agent(&n.w, &mcp(), &n.parent, json!(1), task("claude", "answer:x")).await);
    assert_eq!((text.as_str(), is_error), ("This workspace has too many chats.", true));
    assert!(n.nested().is_empty());
    n.w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e414_lock_released_on_every_path() {
    let n = Nest::with_waits(limited_waits(), true).await;
    let works = async |id: i64| {
        let (text, is_error) = reply_text(run_agent(&n.w, &mcp(), &n.parent, json!(id), task("claude", "answer:fine")).await);
        assert!(!is_error, "the lock was not given back: {text}");
    };
    // A failed turn.
    reply_text(run_agent(&n.w, &mcp(), &n.parent, json!(1), task("claude", "fail:no")).await);
    works(2).await;
    // The time limit.
    reply_text(run_agent(&n.w, &mcp(), &n.parent, json!(3), task("claude", "slow")).await);
    works(4).await;
    // A cancel of the agent.
    let caller = mcp();
    let (reply, ()) = tokio::join!(run_agent(&n.w, &caller, &n.parent, json!(5), task("claude", "slow")), async {
        let deadline = Instant::now() + PATIENCE;
        while n.nested().len() < 5 {
            assert!(Instant::now() < deadline, "no third nested run");
            tokio::time::sleep(Duration::from_millis(30)).await;
        }
        assert_eq!(n.w.hub(&caller, &n.parent, &cancelled(json!(5))).await, None);
    });
    assert_eq!(reply, None);
    works(6).await;
    // The end of the `bastion mcp` connection.
    let caller = mcp();
    let (reply, ()) = tokio::join!(run_agent(&n.w, &caller, &n.parent, json!(7), task("claude", "slow")), async {
        let deadline = Instant::now() + PATIENCE;
        while n.nested().len() < 7 {
            assert!(Instant::now() < deadline, "no fourth nested run");
            tokio::time::sleep(Duration::from_millis(30)).await;
        }
        Upper::connection_closed(&n.w.engine, &caller);
    });
    assert_eq!(reply, None);
    works(8).await;
    assert_eq!(n.nested().len(), 8);
    n.w.stop().await;
}

/// Moved from E419 (CONTRACTS-4.md 21.2, after the second check): every
/// `pb::Chat` is made in `chats.rs`, which this card changes. The parent is
/// written behind the engine, so a restart reads it from the store.
#[tokio::test(flavor = "multi_thread")]
async fn e414_chat_has_parent_chat_id() {
    let mut w = P4World::new().await;
    let workspace = w.workspace("plain").await;
    let parent = w.chat(&workspace.workspace_id).await.chat_id;
    let child = w.chat(&workspace.workspace_id).await.chat_id;
    w.stored(|s| s.set_parent_chat_id(&child, &parent));
    w.restart().await;
    let mut host = w.host();
    let of = |chats: &[pb::Chat], chat_id: &str| chats.iter().find(|c| c.chat_id == chat_id).expect("in the snapshot").clone();
    assert_eq!(of(&host.snapshot.chats, &child).parent_chat_id, parent);
    assert_eq!(of(&host.snapshot.chats, &parent).parent_chat_id, "");
    assert_eq!(w.read_chat(&child).await.parent_chat_id, parent);
    // A change of the chat keeps it.
    let rename = Body::UpdateChat(pb::UpdateChat {
        chat_id: child.clone(),
        title: Some("renamed".to_string()),
        ..Default::default()
    });
    match w.run(rename).await {
        Ok(Outcome::Chat(chat)) => assert_eq!(chat.parent_chat_id, parent),
        other => panic!("update_chat: {other:?}"),
    }
    loop {
        match tokio::time::timeout(PATIENCE, host.events.recv()).await {
            Ok(Ok((_, pb::host_event::Event::ChatUpserted(chat)))) if chat.chat_id == child => {
                assert_eq!(chat.parent_chat_id, parent);
                break;
            }
            Ok(Ok(_)) => {}
            other => panic!("no chat_upserted: {other:?}"),
        }
    }
    w.stop().await;
}

/// Code check 2, finding 7: a nested chat whose agent does not start keeps
/// no prompt in its queue once `run_agent` answered and gave the workspace
/// back. The old code left the prompt there, to run later with no caller.
#[tokio::test(flavor = "multi_thread")]
async fn e414_a_failed_start_leaves_no_prompt() {
    let n = Nest::new(true).await;
    // The parent runs already; the next process does not start.
    std::fs::remove_file(n.w.top.join("claude")).expect("remove claude");
    let (text, is_error) = reply_text(run_agent(&n.w, &mcp(), &n.parent, json!(1), task("claude", "answer:x")).await);
    assert!(is_error);
    assert!(text.starts_with("The agent's turn ended: failed. "), "{text:?}");
    let nested = n.nested();
    assert_eq!(nested.len(), 1, "the chat stays");
    let deadline = Instant::now() + PATIENCE;
    loop {
        let snapshot = n.w.registry.subscribe_host().snapshot;
        let chat = snapshot.chats.iter().find(|c| c.chat_id == nested[0]).expect("in the snapshot");
        if chat.queued == 0 {
            break;
        }
        assert!(Instant::now() < deadline, "the prompt still waits in the queue");
        tokio::time::sleep(Duration::from_millis(30)).await;
    }
    n.w.stop().await;
}

/// Code check 2, finding 23: the warning that a start writes before the turn
/// (12.3) is not the detail of a turn that failed. The old code took the
/// last notice of the journal, also one from before the turn.
#[tokio::test(flavor = "multi_thread")]
async fn e414_a_notice_before_the_turn_is_no_detail() {
    use bastion_core::limits::{SUBAGENT_PROMPT_MAX_BYTES, SUBAGENTS_MAX};
    let n = Nest::new(true).await;
    let organization = n.w.organization();
    // Sub-agents too large for one command line: each start warns.
    for k in 0..SUBAGENTS_MAX {
        let subagent = pb::SubAgent {
            subagent_id: bastion_protocol::ids::new_id(),
            organization_id: organization.clone(),
            name: format!("agent{k}"),
            family: "claude".to_string(),
            description: "d".to_string(),
            prompt: "\"".repeat(SUBAGENT_PROMPT_MAX_BYTES),
            ..Default::default()
        };
        let body = Body::UpsertSubagent(pb::UpsertSubAgent { subagent: Some(subagent) });
        assert!(matches!(n.w.run(body).await, Ok(Outcome::Subagent(_))));
    }
    // A failed turn with no error text of its own.
    let (text, is_error) = reply_text(run_agent(&n.w, &mcp(), &n.parent, json!(1), task("claude", "fail:")).await);
    assert!(is_error);
    assert!(text.starts_with("The agent's turn ended: "), "{text:?}");
    assert!(!text.contains("too large"), "{text:?}");
    n.w.stop().await;
}
