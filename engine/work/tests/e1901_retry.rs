//! Tests of card E1901 (to-do 24, CONTRACTS-3.md 5.11) through a whole
//! engine with a scripted `claude`: the variable `CLAUDE_CODE_MAX_RETRIES`
//! of its start, the stored `api_retry` events and `Chat.retry` while the
//! agent retries, the end of the retry at the first text that streams, and
//! the same events after a restart of the engine. No real agent runs.

mod common;

use std::os::unix::fs::PermissionsExt;

use common::claude_world::ClaudeWorld;
use common::codex_world::{items, turn_completed};
use common::write;
use bastion_core::limits::CLAUDE_MAX_RETRIES;
use bastion_protocol::pb;
use bastion_protocol::pb::agent_event::Body as EventBody;
use serde_json::Value;

/// A `claude` that writes its `CLAUDE_CODE_MAX_RETRIES` to
/// `claude-env.jsonl`, and at each prompt: `init`, two `api_retry` frames,
/// then waits for the file `streams`; then a text that streams, and waits
/// for the file `answers`; then the text and the `result`.
const SCRIPTED: &str = r#"#!/usr/bin/env python3
import json, os, sys, time
BIN = "BIN_FOLDER"
argv = sys.argv[1:]
if argv[:1] == ["--warm"]:
    sys.exit(0)
def emit(frame):
    sys.stdout.write(json.dumps(frame) + "\n")
    sys.stdout.flush()
def wait_for(name):
    while not os.path.exists(os.path.join(BIN, name)):
        time.sleep(0.02)
if "-p" in argv:
    sys.stdin.readline()
    emit({"type": "result", "subtype": "success", "result": ""})
    sys.exit(0)
with open(os.path.join(BIN, "claude-env.jsonl"), "a") as out:
    out.write(json.dumps({"retries": os.environ.get("CLAUDE_CODE_MAX_RETRIES")}) + "\n")
turns = 0
for line in sys.stdin:
    got = json.loads(line)
    if got.get("type") == "control_request":
        emit({"type": "control_response", "response": {"subtype": "success", "request_id": got["request_id"]}})
    elif got.get("type") == "user":
        turns += 1
        emit({"type": "system", "subtype": "init", "session_id": "5c7e2f0a-1111-4222-8333-444455556666", "claude_code_version": "2.1.399",
              "model": "script", "mcp_servers": [{"name": "bastion", "status": "connected"}]})
        for attempt, delay in [(1, 509), (2, 8000)]:
            emit({"type": "system", "subtype": "api_retry", "attempt": attempt, "max_retries": 15, "retry_delay_ms": delay,
                  "error_status": 529, "error": "overloaded", "session_id": "s", "uuid": "r-%d-%d" % (turns, attempt)})
        wait_for("streams")
        message = "msg_%d_%d" % (os.getpid(), turns)
        emit({"type": "stream_event", "event": {"type": "message_start", "message": {"id": message}}})
        emit({"type": "stream_event", "event": {"type": "content_block_start", "index": 0, "content_block": {"type": "text", "text": ""}}})
        emit({"type": "stream_event", "event": {"type": "content_block_delta", "index": 0, "delta": {"type": "text_delta", "text": "rea"}}})
        wait_for("answers")
        emit({"type": "assistant", "uuid": "a-%d" % turns, "message": {"id": message, "model": "script", "content": [{"type": "text", "text": "ready"}],
              "usage": {"input_tokens": 1, "output_tokens": 1}}})
        emit({"type": "result", "subtype": "success", "is_error": False, "duration_ms": 5, "num_turns": 1, "modelUsage": {}})
"#;

async fn world() -> ClaudeWorld {
    let w = ClaudeWorld::new().await;
    let claude = w.c.bin.join("claude");
    write(&claude, &SCRIPTED.replace("BIN_FOLDER", &w.c.bin.to_string_lossy()));
    std::fs::set_permissions(&claude, std::fs::Permissions::from_mode(0o755)).expect("mode");
    w
}

fn retries(events: &[pb::AgentEvent]) -> Vec<(u64, pb::ApiRetry)> {
    events
        .iter()
        .filter_map(|event| match &event.body {
            Some(EventBody::ApiRetry(retry)) => Some((event.seq, retry.clone())),
            _ => None,
        })
        .collect()
}

fn retry(attempt: u32, retry_delay_ms: u64) -> pb::ApiRetry {
    pb::ApiRetry {
        attempt,
        max_retries: 15,
        retry_delay_ms,
        error_status: 529,
        error: "overloaded".to_string(),
        message: String::new(),
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e1901_a_retry_is_stored_in_the_record_until_the_first_text_and_read_again_the_same() {
    let mut w = world().await;
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, "Go").await;

    // While the agent waits: both tries are stored, and the record holds the newest.
    let events = w.c.wait(&chat.chat_id, "two retries", |events| retries(events).len() == 2).await;
    let stored = retries(&events);
    assert_eq!(
        stored.iter().map(|(_, retry)| retry.clone()).collect::<Vec<_>>(),
        [retry(1, 509), retry(2, 8_000)]
    );
    assert!(stored.iter().all(|(seq, _)| *seq > 0), "stored events have their number");
    assert!(
        events
            .iter()
            .all(|event| !matches!(&event.body, Some(EventBody::Raw(raw)) if raw.native_type == "system/api_retry"))
    );
    w.c.wait_listed(&chat.chat_id, "the record retries", |listed| listed.retry == Some(retry(2, 8_000)))
        .await;
    assert_eq!(
        w.c.listed(&chat.chat_id).state(),
        pb::SessionState::Running,
        "a retry is no state of its own"
    );

    // The first text that streams ends it, before any stored frame of the model.
    write(&w.c.bin.join("streams"), "");
    w.c.wait_listed(&chat.chat_id, "the retry ends", |listed| listed.retry.is_none())
        .await;
    let events = w.c.events(&chat.chat_id).await;
    assert!(
        !items(&events).iter().any(|item| item.kind() == pb::ItemKind::AssistantText),
        "only the streamed text came yet"
    );

    write(&w.c.bin.join("answers"), "");
    let events = w.c.turns(&chat.chat_id, 1).await;
    assert_eq!(retries(&events), stored);
    assert!(events.iter().any(|event| turn_completed(event).is_some()));
    assert_eq!(w.c.listed(&chat.chat_id).retry, None);

    // The owner's environment of the engine wins, else Claude's most.
    let started: Vec<Value> = std::fs::read_to_string(w.c.bin.join("claude-env.jsonl"))
        .expect("the start of claude")
        .lines()
        .map(|line| serde_json::from_str(line).expect("JSON"))
        .collect();
    let owner = std::env::var("CLAUDE_CODE_MAX_RETRIES").ok().filter(|value| !value.is_empty());
    let expected = owner.unwrap_or_else(|| CLAUDE_MAX_RETRIES.to_string());
    assert_eq!(started[0]["retries"], Value::String(expected));

    // The journal read again by a new engine gives the same numbers and bodies.
    w.c.w.restart(true).await;
    let again = w.c.events(&chat.chat_id).await;
    assert_eq!(retries(&again), stored);
    assert_eq!(w.c.listed(&chat.chat_id).retry, None, "no retry after a restart");
}
