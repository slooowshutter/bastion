//! Card E418: a Claude chat lists and calls a tool of an outside server
//! through the hub after one card (CONTRACTS-4.md sections 5, 9 and 20,
//! item 1). The engine is real, the outside server is `tests/p4/echo_mcp.py`
//! (its tool `say`, hub name `echo__say`), over stdio and over Streamable
//! HTTP on loopback, and `claude` is a stand-in that plays one turn which
//! calls `mcp__bastion__echo__say`.
//!
//! The stand-in does not run `bastion mcp` (that binary is of another
//! crate): it writes each JSON-RPC line that it would send to the hub into
//! `hub.out`, and reads the replies from `hub.in`. The test carries those
//! lines to the engine as `hub_call` of one `bastion mcp` connection, as
//! `engine/cli/src/mcp.rs` does.

mod common;
mod support;

use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::time::{Duration, Instant};

use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::agent_event::Body as EventBody;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::{ApprovalBy, ApprovalOption, ApprovalOutcome, ItemKind, ToolStatus, TurnStatus};
use serde_json::{Value, json};
use support::{P4World, PATIENCE, mcp};

/// The outside server of this card.
const ECHO: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/p4/echo_mcp.py");

/// The journal reader of the `done-*.sh` scripts.
const JOURNAL: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/p4/journal.py");

/// The name of the tool as Claude calls it (CONTRACTS-4.md 5.1).
const SAY: &str = "mcp__bastion__echo__say";

/// The text that goes through the server and back.
const WORD: &str = "quince-41";

/// A stand-in of `claude`. At a `user` line it opens a turn, talks to the
/// hub (`initialize`, `notifications/initialized`, `tools/list`), and when
/// the list holds `echo__say` it calls it with the text `quince-41`, as an
/// assistant `tool_use`, then gives the result back as a `tool_result` and
/// ends the turn with the text "echo: <result>". It writes its arguments to
/// `argv.jsonl`.
const HUB_AGENT: &str = r#"#!/usr/bin/env python3
import json, os, sys, time
top = os.path.dirname(os.path.abspath(__file__))
with open(os.path.join(top, "argv.jsonl"), "a") as log:
    log.write(json.dumps({"argv": sys.argv[1:]}) + "\n")
def emit(frame):
    sys.stdout.write(json.dumps(frame) + "\n")
    sys.stdout.flush()
if "-p" in sys.argv:
    sys.stdin.readline()
    emit({"type": "result", "subtype": "success", "result": ""})
    sys.exit(0)
def hub(message):
    with open(os.path.join(top, "hub.out"), "a") as out:
        out.write(json.dumps(message) + "\n")
    if "id" not in message:
        return None
    deadline = time.time() + 60
    while time.time() < deadline:
        try:
            with open(os.path.join(top, "hub.in")) as replies:
                for line in replies:
                    reply = json.loads(line)
                    if reply.get("id") == message["id"]:
                        return reply
        except FileNotFoundError:
            pass
        time.sleep(0.02)
    return {"error": {"message": "the hub did not answer"}}
usage = {"script": {"inputTokens": 1, "outputTokens": 1, "cacheReadInputTokens": 0, "cacheCreationInputTokens": 0, "costUSD": 0.0, "contextWindow": 1000}}
turns = 0
def say(text):
    message = "msg_t%d" % turns
    emit({"type": "stream_event", "event": {"type": "message_start", "message": {"id": message}}})
    emit({"type": "stream_event", "event": {"type": "content_block_start", "index": 0, "content_block": {"type": "text", "text": ""}}})
    emit({"type": "stream_event", "event": {"type": "content_block_delta", "index": 0, "delta": {"type": "text_delta", "text": text}}})
    emit({"type": "assistant", "uuid": "a-t%d" % turns, "message": {"id": message, "model": "script", "content": [{"type": "text", "text": text}], "usage": {"input_tokens": 1, "output_tokens": 1}}})
def finish():
    emit({"type": "result", "subtype": "success", "terminal_reason": "completed", "is_error": False, "uuid": "r-%d" % turns, "duration_ms": 5, "num_turns": 1, "modelUsage": usage})
def turn():
    emit({"type": "system", "subtype": "init", "session_id": "5c7e2f0a-1111-4222-8333-000000000418", "claude_code_version": "0.0.1", "model": "script", "tools": ["Read", "mcp__bastion__workspace_info", "mcp__bastion__echo__say"]})
    hub({"jsonrpc": "2.0", "id": 0, "method": "initialize", "params": {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "claude-code", "version": "0.0.1"}}})
    hub({"jsonrpc": "2.0", "method": "notifications/initialized"})
    listed = hub({"jsonrpc": "2.0", "id": 1, "method": "tools/list"})
    names = [tool.get("name") for tool in listed.get("result", {}).get("tools", [])]
    if "echo__say" not in names:
        say("no echo__say in the hub: %s" % names)
        finish()
        return
    arguments = {"text": "quince-41"}
    emit({"type": "assistant", "uuid": "a-call-%d" % turns, "message": {"id": "msg_c%d" % turns, "model": "script", "content": [{"type": "tool_use", "id": "toolu_e418_%d" % turns, "name": "mcp__bastion__echo__say", "input": arguments}], "usage": {"input_tokens": 1, "output_tokens": 1}}})
    reply = hub({"jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": {"name": "echo__say", "arguments": arguments}})
    result = reply.get("result", {})
    text = "".join(block.get("text", "") for block in result.get("content", []) if isinstance(block, dict))
    if "error" in reply:
        text = reply["error"].get("message", "")
    emit({"type": "user", "message": {"role": "user", "content": [{"type": "tool_result", "tool_use_id": "toolu_e418_%d" % turns, "content": [{"type": "text", "text": text}], "is_error": bool(result.get("isError")) or "error" in reply}]}})
    say("echo: " + text)
    finish()
for line in sys.stdin:
    if not line.strip():
        continue
    got = json.loads(line)
    if got.get("type") == "control_request":
        emit({"type": "control_response", "response": {"subtype": "success", "request_id": got["request_id"]}})
    elif got.get("type") == "user":
        turns += 1
        turn()
"#;

/// The echo server over HTTP on loopback, stopped when it is dropped.
struct HttpEcho {
    _child: tokio::process::Child,
    url: String,
}

impl HttpEcho {
    async fn start(top: &Path, log: &Path) -> HttpEcho {
        let port_file = top.join("echo.port");
        let child = tokio::process::Command::new("python3")
            .arg(ECHO)
            .arg("--log")
            .arg(log)
            .arg("--http")
            .arg(&port_file)
            .stdin(Stdio::null())
            .kill_on_drop(true)
            .spawn()
            .expect("the HTTP echo server starts");
        let deadline = Instant::now() + PATIENCE;
        let port = loop {
            if let Ok(text) = std::fs::read_to_string(&port_file)
                && let Ok(port) = text.trim().parse::<u16>()
            {
                break port;
            }
            assert!(Instant::now() < deadline, "the HTTP echo server never wrote its port");
            tokio::time::sleep(Duration::from_millis(20)).await;
        };
        HttpEcho {
            _child: child,
            url: format!("http://127.0.0.1:{port}/mcp"),
        }
    }
}

fn stdio_server(log: &Path) -> pb::McpServer {
    pb::McpServer {
        server_id: new_id(),
        name: "echo".to_string(),
        transport: pb::McpTransport::Stdio as i32,
        command: vec![
            "python3".to_string(),
            ECHO.to_string(),
            "--log".to_string(),
            log.to_string_lossy().into_owned(),
        ],
        auth: pb::McpAuth::None as i32,
        enabled: true,
        ..Default::default()
    }
}

fn http_server(url: &str) -> pb::McpServer {
    pb::McpServer {
        server_id: new_id(),
        name: "echo".to_string(),
        transport: pb::McpTransport::Http as i32,
        url: url.to_string(),
        auth: pb::McpAuth::None as i32,
        enabled: true,
        ..Default::default()
    }
}

/// The lines of a file of JSON lines; none when it does not exist.
fn json_lines(path: &Path) -> Vec<Value> {
    std::fs::read_to_string(path)
        .unwrap_or_default()
        .lines()
        .filter(|line| !line.trim().is_empty())
        .map(|line| serde_json::from_str(line).expect("JSON"))
        .collect()
}

/// The `tools/call` requests that the outside server got.
fn server_calls(log: &Path) -> Vec<Value> {
    json_lines(log)
        .into_iter()
        .filter(|message| message["method"] == "tools/call")
        .collect()
}

/// The chat ID of the hub entry of `--mcp-config` (CONTRACTS-3.md 16.3).
fn hub_chat_of(args: &[Value]) -> String {
    let at = args
        .iter()
        .position(|arg| arg == "--mcp-config")
        .expect("the stand-in got --mcp-config");
    let config: Value = serde_json::from_str(args[at + 1].as_str().expect("a text")).expect("JSON");
    let entry = &config["mcpServers"]["bastion"];
    let hub_args: Vec<&str> = entry["args"]
        .as_array()
        .expect("the entry bastion has args")
        .iter()
        .filter_map(Value::as_str)
        .collect();
    let chat = hub_args
        .iter()
        .position(|arg| *arg == "--chat")
        .expect("the hub entry names its chat");
    assert!(hub_args.contains(&"mcp"), "{hub_args:?}");
    hub_args[chat + 1].to_string()
}

/// Carries the hub lines of the stand-in to the engine on one `bastion mcp`
/// connection, until the reply of its `tools/call` went back. Gives each
/// line with its reply.
async fn carry(w: &P4World, chat_id: &str) -> Vec<(Value, Option<Value>)> {
    let caller = mcp();
    let (out, back) = (w.top.join("hub.out"), w.top.join("hub.in"));
    let mut done = Vec::new();
    let deadline = Instant::now() + PATIENCE;
    loop {
        let lines = json_lines(&out);
        if done.len() < lines.len() {
            let message = lines[done.len()].clone();
            let reply = w.hub(&caller, chat_id, &message).await;
            if let Some(reply) = &reply {
                let mut file = std::fs::read_to_string(&back).unwrap_or_default();
                file.push_str(&format!("{reply}\n"));
                // One rename, so the stand-in never reads half a line.
                let next = w.top.join("hub.in.new");
                std::fs::write(&next, file).expect("write");
                std::fs::rename(&next, &back).expect("rename");
            }
            let call = message["method"] == "tools/call";
            done.push((message, reply));
            if call {
                return done;
            }
            continue;
        }
        assert!(Instant::now() < deadline, "the stand-in never called the tool: {done:?}");
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
}

/// Waits for the one engine question of the chat, checks it, and answers
/// "Allow once" as the app.
async fn allow_the_card(w: &P4World, chat_id: &str) -> pb::ApprovalRequested {
    let deadline = Instant::now() + PATIENCE;
    let asked = loop {
        let found = w.events(chat_id).await.into_iter().find_map(|event| match event.body {
            Some(EventBody::ApprovalRequested(asked)) => Some(asked),
            _ => None,
        });
        if let Some(asked) = found {
            break asked;
        }
        assert!(Instant::now() < deadline, "no card came");
        tokio::time::sleep(Duration::from_millis(30)).await;
    };
    let answer = Body::AnswerApproval(pb::AnswerApproval {
        chat_id: chat_id.to_string(),
        request_id: asked.request_id.clone(),
        decision: ApprovalOption::AllowOnce as i32,
        message: String::new(),
        choice_id: String::new(),
    });
    match w.run(answer).await {
        Ok(Outcome::Done(_)) => {}
        other => panic!("answer_approval: {other:?}"),
    }
    asked
}

/// Waits until the chat has a `turn_completed`, and gives every event.
async fn turn_done(w: &P4World, chat_id: &str) -> Vec<pb::AgentEvent> {
    let deadline = Instant::now() + PATIENCE;
    loop {
        let events = w.events(chat_id).await;
        if events.iter().any(|e| matches!(e.body, Some(EventBody::TurnCompleted(_)))) {
            return events;
        }
        assert!(Instant::now() < deadline, "the turn never ended: {events:?}");
        tokio::time::sleep(Duration::from_millis(30)).await;
    }
}

/// The whole case of section 20 item 1 for one outside server: the server
/// is READY, a Claude chat lists `echo__say` through the hub, calls it,
/// gets one card, "Allow once", and the server runs the call once.
async fn hub_outside(w: &P4World, server: pb::McpServer, log: &Path) {
    let server = w.upsert_server(server).await;
    w.wait_server(&server.server_id, pb::McpServerState::Ready).await;
    w.claude(HUB_AGENT);
    let workspace = w.workspace("plain").await;
    let chat_id = w.chat(&workspace.workspace_id).await.chat_id;
    w.send(&chat_id, "Call the tool say of the server echo with the text quince-41.")
        .await;

    let (lines, asked) = tokio::join!(carry(w, &chat_id), allow_the_card(w, &chat_id));

    // The process got the hub entry of this chat and may call every hub tool
    // without a question of its own (5.4).
    let args = w
        .starts()
        .into_iter()
        .filter_map(|start| start["argv"].as_array().cloned())
        .find(|args| args.iter().any(|arg| arg == "--mcp-config"))
        .expect("a start of the chat process");
    assert_eq!(hub_chat_of(&args), chat_id);
    let allowed = args.iter().position(|arg| arg == "--allowedTools").expect("--allowedTools");
    assert_eq!(args[allowed + 1], "mcp__bastion");

    // The list of the hub: the tool, its server in front of its
    // description, and no `readOnlyHint`: its server said false (5.2, E417).
    let listed = lines
        .iter()
        .find(|(message, _)| message["method"] == "tools/list")
        .and_then(|(_, reply)| reply.clone())
        .expect("a reply to tools/list");
    let tools = listed["result"]["tools"].as_array().expect("tools").clone();
    let say = tools
        .iter()
        .find(|tool| tool["name"] == "echo__say")
        .unwrap_or_else(|| panic!("echo__say is not offered: {tools:?}"));
    assert_eq!(say["description"], "[echo] Says the text back.");
    assert!(say.get("annotations").is_none(), "{say}");
    assert_eq!(say["inputSchema"]["required"], json!(["text"]));
    assert!(tools.iter().any(|tool| tool["name"] == "workspace_info"), "{tools:?}");

    // The card of the engine.
    assert_eq!(asked.tool_name, SAY);
    assert_eq!(asked.title, "echo: say");
    assert_eq!(asked.server, "echo");
    assert!(asked.request_id.starts_with("hub-"), "{}", asked.request_id);
    let input: Value = serde_json::from_str(&asked.input_json).expect("JSON input");
    assert_eq!(input, json!({"text": WORD}));

    // The reply of the call is the result of the server.
    let (_, reply) = lines.last().expect("the call");
    let reply = reply.clone().expect("a reply to tools/call");
    assert_eq!(reply["id"], 2);
    assert_eq!(reply["result"]["content"], json!([{"type": "text", "text": WORD}]));
    assert_eq!(reply["result"]["isError"], false);

    // The chat: one card, allowed once by the owner, the tool call
    // completed with the result, and the turn completed.
    let events = turn_done(w, &chat_id).await;
    let cards: Vec<&pb::ApprovalRequested> = events
        .iter()
        .filter_map(|e| match &e.body {
            Some(EventBody::ApprovalRequested(asked)) => Some(asked),
            _ => None,
        })
        .collect();
    assert_eq!(cards.len(), 1, "one card, never two: {cards:?}");
    let resolved = events
        .iter()
        .find_map(|e| match &e.body {
            Some(EventBody::ApprovalResolved(resolved)) if resolved.request_id == asked.request_id => Some(resolved.clone()),
            _ => None,
        })
        .expect("the card is resolved");
    assert_eq!(resolved.outcome(), ApprovalOutcome::AllowOnce);
    assert_eq!(resolved.by(), ApprovalBy::User);
    // The last event of the call: the first `item_completed` is the end of
    // its input (RUNNING), the last one carries the result.
    let call = events
        .iter()
        .rev()
        .find_map(|e| match &e.body {
            Some(EventBody::ItemCompleted(done)) => done
                .item
                .clone()
                .filter(|item| item.kind() == ItemKind::ToolCall && item.name == SAY),
            _ => None,
        })
        .unwrap_or_else(|| panic!("no completed call of {SAY}: {events:?}"));
    assert_eq!(call.status(), ToolStatus::Completed);
    assert!(call.output.contains(WORD), "{call:?}");
    let ended = events
        .iter()
        .find_map(|e| match &e.body {
            Some(EventBody::TurnCompleted(ended)) => Some(ended.clone()),
            _ => None,
        })
        .expect("turn_completed");
    assert_eq!(ended.status(), TurnStatus::Completed);
    let said = events.iter().any(|e| match &e.body {
        Some(EventBody::ItemCompleted(done)) => done
            .item
            .as_ref()
            .is_some_and(|item| item.kind() == ItemKind::AssistantText && item.text == format!("echo: {WORD}")),
        _ => false,
    });
    assert!(said, "the agent did not get the result: {events:?}");

    // The server got the call once, with the name it gave and the arguments
    // of the agent (6.5 rule 1).
    let calls = server_calls(log);
    assert_eq!(calls.len(), 1, "{calls:?}");
    assert_eq!(calls[0]["params"]["name"], "say");
    assert_eq!(calls[0]["params"]["arguments"], json!({"text": WORD}));

    // The journal as `tests/p4/done-mcp.sh` reads it: one note
    // `hub_approval` of the card, and the init frame of the agent.
    let folder = w.paths().chat(&chat_id);
    let notes = journal(&folder, &["notes", "hub_approval", "0"]).await;
    assert_eq!(notes.len(), 1, "{notes:?}");
    assert_eq!(notes[0]["tool_name"], SAY);
    assert_eq!(notes[0]["server"], "echo");
    assert_eq!(notes[0]["request_id"], asked.request_id.as_str());
    assert!(notes[0].get("input").is_none(), "the reader never prints the input");
    let inits = journal(&folder, &["init-tools", "0"]).await;
    assert_eq!(inits.len(), 1, "{inits:?}");
    assert!(inits[0].as_array().is_some_and(|tools| tools.contains(&json!(SAY))), "{inits:?}");
}

/// The journal reader of the scripts (`tests/p4/journal.py`) on a chat folder.
async fn journal(folder: &Path, args: &[&str]) -> Vec<Value> {
    let output = tokio::process::Command::new("python3")
        .arg(JOURNAL)
        .arg(args[0])
        .arg(folder)
        .args(&args[1..])
        .output()
        .await
        .expect("journal.py runs");
    assert!(output.status.success(), "{}", String::from_utf8_lossy(&output.stderr));
    String::from_utf8_lossy(&output.stdout)
        .lines()
        .map(|line| serde_json::from_str(line).expect("JSON"))
        .collect()
}

fn echo_log(w: &P4World) -> PathBuf {
    w.top.join("echo.log")
}

#[tokio::test(flavor = "multi_thread")]
async fn e418_hub_outside_claude() {
    let w = P4World::new().await;
    w.ask_mode("claude").await;
    let log = echo_log(&w);
    hub_outside(&w, stdio_server(&log), &log).await;
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e418_hub_outside_claude_http() {
    let w = P4World::new().await;
    w.ask_mode("claude").await;
    let log = echo_log(&w);
    let echo = HttpEcho::start(&w.top, &log).await;
    hub_outside(&w, http_server(&echo.url), &log).await;
    w.stop().await;
}

/// The echo server itself, with no engine: what the case above relies on.
#[tokio::test(flavor = "multi_thread")]
async fn e418_echo_server_over_stdio() {
    use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
    let mut child = tokio::process::Command::new("python3")
        .arg(ECHO)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .kill_on_drop(true)
        .spawn()
        .expect("the echo server starts");
    let mut stdin = child.stdin.take().expect("stdin");
    let mut stdout = BufReader::new(child.stdout.take().expect("stdout")).lines();
    let lines = [
        json!({"jsonrpc": "2.0", "id": 1, "method": "tools/list"}),
        json!({"jsonrpc": "2.0", "method": "notifications/initialized"}),
        json!({"jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": {"name": "say", "arguments": {"text": "hi"}}}),
        json!({"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": {"name": "other", "arguments": {}}}),
    ];
    for line in &lines {
        stdin.write_all(format!("{line}\n").as_bytes()).await.expect("write");
    }
    let mut next = async || -> Value {
        let line = tokio::time::timeout(PATIENCE, stdout.next_line())
            .await
            .expect("in time")
            .expect("read")
            .expect("a line");
        serde_json::from_str(&line).expect("JSON")
    };
    let listed = next().await;
    assert_eq!(listed["result"]["tools"][0]["name"], "say");
    assert_eq!(listed["result"]["tools"][0]["annotations"]["readOnlyHint"], false);
    // The notification has no answer: the next line answers id 2.
    let said = next().await;
    assert_eq!(said["id"], 2);
    assert_eq!(said["result"]["content"][0]["text"], "hi");
    let unknown = next().await;
    assert_eq!(unknown["error"]["code"], -32602);
}
