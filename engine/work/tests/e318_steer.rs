//! Tests of card E318 (CONTRACTS-3.md section 18): a prompt steered into
//! the turn that runs, through a whole engine. Claude is a scripted stand-in
//! that behaves as the recordings `steer-*` of `tests/fixtures/claude-stream`
//! show; Codex replays its recording `steer-tools`. No real agent runs.

mod common;

use std::os::unix::fs::PermissionsExt;

use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::agent_event::Body as EventBody;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::{ErrorCode, PromptState};
use common::claude_world::ClaudeWorld;
use common::codex_world::{CodexWorld, items, turn_completed};
use common::write;
use serde_json::Value;

/// A `claude` as the recordings show it (18.2). It writes its
/// `CLAUDE_CODE_EMIT_SESSION_STATE_EVENTS` to `claude-env.jsonl` and every
/// line that it reads to `stdin.jsonl`. With that variable at 1, and no
/// file `silent`, it prints `session_state_changed` as Claude does.
///
/// A prompt that starts with "hold" makes a tool call and keeps its turn
/// open. A line that comes while a turn is open is a steered one: in the
/// mode `tools` (the file `mode`, `tools` when none) the agent reads it after
/// the tool call and ends the turn with "took: <text>"; in the mode `text` it
/// ends its turn first, waits half a second, then begins a turn of its own
/// with "took: <text>". An interrupt ends the open turn. Any other prompt
/// answers "done: <text>".
const STEER_AGENT: &str = r#"#!/usr/bin/env python3
import json, os, sys, time
BIN = "BIN_FOLDER"
argv = sys.argv[1:]
if argv[:1] == ["--warm"]:
    sys.exit(0)
def emit(frame):
    sys.stdout.write(json.dumps(frame) + "\n")
    sys.stdout.flush()
def there(name):
    return os.path.exists(os.path.join(BIN, name))
if "-p" in argv:
    sys.stdin.readline()
    emit({"type": "result", "subtype": "success", "result": ""})
    sys.exit(0)
emits = os.environ.get("CLAUDE_CODE_EMIT_SESSION_STATE_EVENTS")
with open(os.path.join(BIN, "claude-env.jsonl"), "a") as out:
    out.write(json.dumps({"states": emits}) + "\n")
states = emits == "1" and not there("silent")
mode = open(os.path.join(BIN, "mode")).read().strip() if there("mode") else "tools"
SID = "5c7e2f0a-1111-4222-8333-444455556666"
pid = os.getpid()
def state(name):
    if states:
        emit({"type": "system", "subtype": "session_state_changed", "state": name, "session_id": SID, "uuid": "st-%d-%d" % (pid, time.time_ns())})
def init():
    emit({"type": "system", "subtype": "init", "session_id": SID, "claude_code_version": "2.1.399", "model": "script",
          "mcp_servers": [{"name": "bastion", "status": "connected"}]})
def answer(n, text):
    emit({"type": "assistant", "uuid": "a-%d-%d" % (pid, n), "message": {"id": "msg_%d_%d" % (pid, n), "model": "script",
          "content": [{"type": "text", "text": text}], "usage": {"input_tokens": 1, "output_tokens": 1}}})
def result(n, subtype="success"):
    emit({"type": "result", "subtype": subtype, "is_error": subtype != "success", "uuid": "r-%d-%d" % (pid, n),
          "duration_ms": 5, "num_turns": 1, "modelUsage": {}})
turn = 0
open_turn = False
for line in sys.stdin:
    with open(os.path.join(BIN, "stdin.jsonl"), "a") as log:
        log.write(line)
    got = json.loads(line)
    if got.get("type") == "control_request":
        emit({"type": "control_response", "response": {"subtype": "success", "request_id": got["request_id"]}})
        if got.get("request", {}).get("subtype") == "interrupt" and open_turn:
            result(turn, "error_during_execution")
            open_turn = False
            state("idle")
        continue
    if got.get("type") != "user":
        continue
    text = got["message"]["content"][0]["text"]
    if not open_turn:
        turn += 1
        open_turn = True
        state("running")
        init()
        if text.startswith("hold"):
            emit({"type": "assistant", "uuid": "t-%d-%d" % (pid, turn), "message": {"id": "msg_t_%d_%d" % (pid, turn), "model": "script",
                  "content": [{"type": "tool_use", "id": "toolu_%d" % turn, "name": "Write", "input": {"file_path": "a.txt", "content": "a"}}],
                  "usage": {"input_tokens": 1, "output_tokens": 1}}})
            continue
        answer(turn, "done: " + text)
        result(turn)
        open_turn = False
        state("idle")
    elif mode == "tools":
        emit({"type": "user", "message": {"role": "user", "content": [{"tool_use_id": "toolu_%d" % turn, "type": "tool_result", "content": "ok"}]}})
        answer(turn, "took: " + text)
        result(turn)
        open_turn = False
        state("idle")
    else:
        answer(turn, "written")
        result(turn)
        open_turn = False
        time.sleep(0.5)
        turn += 1
        init()
        answer(turn, "took: " + text)
        result(turn)
        state("idle")
"#;

async fn world(mode: &str) -> ClaudeWorld {
    let w = ClaudeWorld::new().await;
    let claude = w.c.bin.join("claude");
    write(&claude, &STEER_AGENT.replace("BIN_FOLDER", &w.c.bin.to_string_lossy()));
    std::fs::set_permissions(&claude, std::fs::Permissions::from_mode(0o755)).expect("mode");
    write(&w.c.bin.join("mode"), mode);
    w
}

fn text(text: &str) -> pb::PromptBlock {
    pb::PromptBlock {
        block: Some(pb::prompt_block::Block::Text(text.to_string())),
    }
}

/// `send_prompt` with `steer`, and its answer.
async fn send_steer(c: &CodexWorld, chat_id: &str, prompt_id: &str, words: &str) -> pb::PromptStatus {
    let send = Body::SendPrompt(pb::SendPrompt {
        chat_id: chat_id.to_string(),
        prompt_id: prompt_id.to_string(),
        blocks: vec![text(words)],
        steer: true,
    });
    match c.run(send).await {
        Ok(Outcome::Prompt(status)) => status,
        other => panic!("send_prompt: {other:?}"),
    }
}

async fn steer_prompt(c: &CodexWorld, chat_id: &str, prompt_id: &str) -> Result<pb::PromptStatus, pb::Error> {
    let steer = Body::SteerPrompt(pb::SteerPrompt {
        chat_id: chat_id.to_string(),
        prompt_id: prompt_id.to_string(),
    });
    match c.run(steer).await? {
        Outcome::Prompt(status) => Ok(status),
        other => panic!("steer_prompt: {other:?}"),
    }
}

/// Waits until the open turn holds a tool call: the agent works.
async fn working(c: &CodexWorld, chat_id: &str) -> Vec<pb::AgentEvent> {
    c.wait(chat_id, "a tool call in the turn", |events| {
        items(events).iter().any(|item| item.kind() == pb::ItemKind::ToolCall)
    })
    .await
}

fn turn_starts(events: &[pb::AgentEvent]) -> Vec<(String, String)> {
    events
        .iter()
        .filter_map(|event| match &event.body {
            Some(EventBody::TurnStarted(started)) => Some((event.turn_id.clone(), started.prompt_id.clone())),
            _ => None,
        })
        .collect()
}

/// The position of the first event that passes `found`.
fn at(events: &[pb::AgentEvent], what: &str, found: impl Fn(&pb::AgentEvent) -> bool) -> usize {
    events.iter().position(found).unwrap_or_else(|| panic!("no {what}"))
}

fn delivered(prompt_id: &str) -> impl Fn(&pb::AgentEvent) -> bool + '_ {
    move |event| matches!(&event.body, Some(EventBody::Prompt(prompt)) if prompt.prompt_id == prompt_id && prompt.state() == PromptState::Delivered)
}

fn item_of(id: String) -> impl Fn(&pb::AgentEvent) -> bool {
    move |event| matches!(&event.body, Some(EventBody::ItemCompleted(done)) if done.item.as_ref().is_some_and(|item| item.item_id == id))
}

fn said(words: &'static str) -> impl Fn(&pb::AgentEvent) -> bool {
    move |event| {
        matches!(&event.body, Some(EventBody::ItemCompleted(done))
            if done.item.as_ref().is_some_and(|item| item.kind() == pb::ItemKind::AssistantText && item.text == words))
    }
}

fn read_lines(c: &CodexWorld, name: &str) -> Vec<Value> {
    std::fs::read_to_string(c.bin.join(name))
        .unwrap_or_default()
        .lines()
        .map(|line| serde_json::from_str(line).expect("JSON"))
        .collect()
}

fn prompt_state(c: &CodexWorld, chat_id: &str, prompt_id: &str) -> PromptState {
    c.w.store
        .lock()
        .expect("the store")
        .chat_prompt(chat_id, prompt_id)
        .expect("read")
        .expect("the prompt")
        .state
}

#[tokio::test(flavor = "multi_thread")]
async fn e318_a_steered_prompt_goes_into_the_turn_that_runs() {
    let mut w = world("tools").await;
    let chat = w.claude_chat().await;
    assert!(chat.capabilities.iter().any(|name| name == "steer"), "{:?}", chat.capabilities);
    let first = w.c.send(&chat.chat_id, "hold: write a.txt").await;
    let events = working(&w.c, &chat.chat_id).await;
    let (turn_id, _) = turn_starts(&events).remove(0);

    // 18.4 rule 1: steered at once, in the open turn.
    let second = new_id();
    let status = send_steer(&w.c, &chat.chat_id, &second, "end with banana").await;
    assert_eq!(
        (status.state(), status.turn_id.as_str()),
        (PromptState::Delivered, turn_id.as_str())
    );
    let events =
        w.c.wait(&chat.chat_id, "the steered answer", |events| {
            events.iter().any(said("took: end with banana"))
        })
        .await;
    assert_eq!(turn_starts(&events), [(turn_id.clone(), first)], "one turn");
    let call = at(
        &events,
        "the tool call",
        |event| matches!(&event.body, Some(EventBody::ItemCompleted(done)) if done.item.as_ref().is_some_and(|item| item.kind() == pb::ItemKind::ToolCall)),
    );
    let prompt = at(&events, "DELIVERED", delivered(&second));
    let message = at(&events, "the message of the owner", item_of(format!("prompt-{second}")));
    let answer = at(&events, "the answer", said("took: end with banana"));
    assert!(
        call < prompt && prompt < message && message < answer,
        "{call} {prompt} {message} {answer}"
    );
    assert_eq!(events[prompt].turn_id, turn_id);
    assert_eq!(events[message].turn_id, turn_id);
    let Some(EventBody::ItemCompleted(done)) = &events[message].body else {
        unreachable!()
    };
    let item = done.item.as_ref().expect("the item");
    assert_eq!(item.kind(), pb::ItemKind::UserMessage);
    assert_eq!(item.blocks, [text("end with banana")]);
    assert_eq!(events.iter().filter(|event| turn_completed(event).is_some()).count(), 1);

    // The line went to the agent, the note and the row say so.
    let lines = read_lines(&w.c, "stdin.jsonl");
    let users: Vec<&Value> = lines.iter().filter(|line| line["type"] == "user").collect();
    assert_eq!(users.len(), 2);
    assert_eq!(users[1]["message"]["content"][0]["text"], "end with banana");
    let notes = w.c.notes(&chat.chat_id, "steer");
    assert_eq!(notes.len(), 1);
    assert_eq!(
        (notes[0]["prompt_id"].as_str(), notes[0]["turn_id"].as_str()),
        (Some(second.as_str()), Some(turn_id.as_str()))
    );
    assert_eq!(prompt_state(&w.c, &chat.chat_id, &second), PromptState::Delivered);
    assert_eq!(read_lines(&w.c, "claude-env.jsonl")[0]["states"], "1", "18.6 rule 1");

    // A repeat answers the state of now (7.3 rule 1).
    let again = send_steer(&w.c, &chat.chat_id, &second, "end with banana").await;
    assert_eq!(again.state(), PromptState::Delivered);

    // The agent said `idle`: the next prompt is a turn of its own.
    w.c.send(&chat.chat_id, "after").await;
    let events = w.c.turns(&chat.chat_id, 2).await;
    assert!(events.iter().any(said("done: after")));

    // A restart reads the same events from the journal (18.5 rules 3 and 4).
    let before = w.c.events(&chat.chat_id).await;
    w.c.w.restart(true).await;
    // The planned stop adds the end of the process after them.
    let after = w.c.events(&chat.chat_id).await;
    assert_eq!(after[..before.len()], before[..]);
    assert_eq!(prompt_state(&w.c, &chat.chat_id, &second), PromptState::Delivered);
}

#[tokio::test(flavor = "multi_thread")]
async fn e318_the_queue_waits_for_the_turn_that_the_agent_starts_itself() {
    let w = world("text").await;
    let chat = w.claude_chat().await;
    let first = w.c.send(&chat.chat_id, "hold: count").await;
    working(&w.c, &chat.chat_id).await;
    let second = new_id();
    assert_eq!(
        send_steer(&w.c, &chat.chat_id, &second, "say after").await.state(),
        PromptState::Delivered
    );
    // A prompt that is not steered waits in the queue.
    let third = w.c.send(&chat.chat_id, "third").await;

    // 18.6 rule 1: it starts only after the turn that the agent began by
    // itself for the steered prompt, at `idle`.
    let events = w.c.turns(&chat.chat_id, 3).await;
    let starts = turn_starts(&events);
    assert_eq!(starts.len(), 3, "{starts:?}");
    assert_eq!(starts[0].1, first);
    assert!(starts[1].0.starts_with("auto-") && starts[1].1.is_empty(), "{starts:?}");
    assert_eq!(starts[2].1, third);
    let took = at(&events, "the answer to the steered prompt", said("took: say after"));
    let auto_end = events
        .iter()
        .position(|event| turn_completed(event).is_some() && event.turn_id == starts[1].0)
        .expect("the end of the turn of the agent");
    let third_start = at(
        &events,
        "the turn of the third",
        |event| matches!(&event.body, Some(EventBody::TurnStarted(started)) if started.prompt_id == third),
    );
    assert!(took < auto_end && auto_end < third_start, "{took} {auto_end} {third_start}");
    assert_eq!(events[took].turn_id, starts[1].0);
    assert!(events.iter().any(said("done: third")));
}

#[tokio::test(flavor = "multi_thread")]
async fn e318_with_no_state_frames_the_queue_goes_on_at_the_result() {
    let w = world("tools").await;
    write(&w.c.bin.join("silent"), "");
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, "hold: write").await;
    working(&w.c, &chat.chat_id).await;
    let second = new_id();
    assert_eq!(
        send_steer(&w.c, &chat.chat_id, &second, "and this").await.state(),
        PromptState::Delivered
    );
    w.c.turns(&chat.chat_id, 1).await;
    // No `idle` ever comes: a prompt still starts its turn (18.6 rule 1).
    w.c.send(&chat.chat_id, "next").await;
    let events = w.c.turns(&chat.chat_id, 2).await;
    assert!(events.iter().any(said("done: next")));
}

#[tokio::test(flavor = "multi_thread")]
async fn e318_steer_prompt_moves_a_prompt_of_the_queue_and_says_why_it_cannot() {
    let w = world("tools").await;
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, "hold: write").await;
    working(&w.c, &chat.chat_id).await;
    let queued = w.c.send(&chat.chat_id, "queued first").await;
    let cancelled = w.c.send(&chat.chat_id, "cancelled").await;
    let cancel = Body::CancelPrompt(pb::CancelPrompt {
        chat_id: chat.chat_id.clone(),
        prompt_id: cancelled.clone(),
    });
    assert!(matches!(w.c.run(cancel).await, Ok(Outcome::Done(_))));

    let refused = |error: pb::Error| (ErrorCode::try_from(error.code).expect("a code"), error.message);
    let error = steer_prompt(&w.c, &chat.chat_id, &cancelled).await.expect_err("cancelled");
    assert_eq!(
        refused(error),
        (ErrorCode::FailedPrecondition, "This prompt was cancelled.".to_string())
    );
    let error = steer_prompt(&w.c, &chat.chat_id, &new_id()).await.expect_err("unknown");
    assert_eq!(ErrorCode::try_from(error.code), Ok(ErrorCode::NotFound));

    let status = steer_prompt(&w.c, &chat.chat_id, &queued).await.expect("steered");
    assert_eq!(status.state(), PromptState::Delivered);
    let error = steer_prompt(&w.c, &chat.chat_id, &queued).await.expect_err("given already");
    assert_eq!(
        refused(error),
        (ErrorCode::FailedPrecondition, "This prompt was given to the agent.".to_string())
    );
    let events = w.c.turns(&chat.chat_id, 1).await;
    assert!(events.iter().any(said("took: queued first")));
    assert_eq!(w.c.listed(&chat.chat_id).queued, 0);

    // A turn that the owner interrupted takes no prompt: it waits, and
    // runs as the next turn.
    w.c.send(&chat.chat_id, "hold: again").await;
    w.c.wait(&chat.chat_id, "a second tool call", |events| turn_starts(events).len() == 2)
        .await;
    working(&w.c, &chat.chat_id).await;
    let waits = w.c.send(&chat.chat_id, "waits").await;
    let interrupt = Body::InterruptChat(pb::InterruptChat {
        chat_id: chat.chat_id.clone(),
        cancel_queued: false,
    });
    // The stand-in ends the turn at the interrupt; the steer may come
    // before or after that end, and is refused either way.
    assert!(matches!(w.c.run(interrupt).await, Ok(Outcome::Done(_))));
    let error = steer_prompt(&w.c, &chat.chat_id, &waits).await.expect_err("no turn takes it");
    assert_eq!(
        refused(error),
        (
            ErrorCode::FailedPrecondition,
            "No turn runs that can take it: it waits in the queue.".to_string()
        )
    );
    let events = w.c.turns(&chat.chat_id, 3).await;
    assert!(events.iter().any(said("done: waits")));
}

#[tokio::test(flavor = "multi_thread")]
async fn e318_codex_steers_with_turn_steer_and_notes_the_prompt_at_its_answer() {
    let c = CodexWorld::new("steer-tools", &["--hub-ready", "--only-hub"]).await;
    let chat = c.chat().await;
    assert!(chat.capabilities.iter().any(|name| name == "steer"), "{:?}", chat.capabilities);
    let first = c.send(&chat.chat_id, "Run these three shell commands").await;
    working(&c, &chat.chat_id).await;

    // 18.4 rule 1: Codex answers later, so the prompt is still accepted.
    let second = new_id();
    let words = "Also: end your final line with the word banana.";
    let status = send_steer(&c, &chat.chat_id, &second, words).await;
    assert_eq!(status.state(), PromptState::Accepted);
    let events = c.turns(&chat.chat_id, 1).await;
    let starts = turn_starts(&events);
    assert_eq!(starts.len(), 1);
    assert_eq!(starts[0].1, first);
    let prompt = at(&events, "DELIVERED", delivered(&second));
    let message = at(&events, "the message of the owner", item_of(format!("prompt-{second}")));
    assert!(prompt < message);
    assert_eq!(events[message].turn_id, starts[0].0);
    // The `userMessage` of Codex for it gives no second message.
    let owner_messages = items(&events)
        .iter()
        .filter(|item| item.kind() == pb::ItemKind::UserMessage)
        .count();
    assert_eq!(owner_messages, 2, "the prompt and the steered one");
    assert_eq!(prompt_state(&c, &chat.chat_id, &second), PromptState::Delivered);

    let steers = c.sent_requests(&chat.chat_id, "turn/steer");
    assert_eq!(steers.len(), 1);
    let native = c.sent_requests(&chat.chat_id, "turn/start")[0]["id"].clone();
    assert!(!native.is_null());
    assert_eq!(steers[0]["params"]["input"][0]["text"], words);
    assert!(steers[0]["params"]["expectedTurnId"].as_str().is_some_and(|turn| !turn.is_empty()));
    assert_eq!(c.notes(&chat.chat_id, "steer").len(), 1);
}

/// The five Claude recordings of 18.2 through the decoder, as the engine
/// feeds it: the turns that the agent began by itself are `auto-` turns,
/// and `session_state_changed` gives no event (5.3, decision 18).
#[test]
fn e318_the_claude_recordings_decode_as_section_18_says() {
    use bastion_agent::claude::decode::Decoder;
    use bastion_agent::{RecordRef, Source, notes};

    let fixtures = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/fixtures/claude-stream");
    for (name, turns) in [
        ("steer-tools", 1),
        ("steer-text", 2),
        ("steer-two", 2),
        ("steer-interrupt", 2),
        ("steer-replay", 1),
    ] {
        let mut decoder = Decoder::new();
        let mut offset = 0;
        let mut events = decoder.push(
            Source::Engine,
            1,
            &notes::turn("t1", "p1", &[text("go")]),
            Some(RecordRef { segment: 1, offset }),
        );
        let frames = std::fs::read_to_string(format!("{fixtures}/{name}.frames.jsonl")).expect("the recording");
        for line in frames.lines() {
            let record: Value = serde_json::from_str(line).expect("JSON");
            let Some(frame) = record.get("json") else { continue };
            offset += 100;
            let at = (frame["type"] != "stream_event").then_some(RecordRef { segment: 1, offset });
            let before = events.len();
            events.extend(decoder.push(Source::Agent, 2, frame.to_string().as_bytes(), at));
            if frame["subtype"] == "session_state_changed" {
                assert_eq!(events.len(), before, "{name}: no event for it");
            }
        }
        let ended: Vec<&pb::AgentEvent> = events.iter().filter(|event| turn_completed(event).is_some()).collect();
        assert_eq!(ended.len(), turns, "{name}");
        assert_eq!(ended[0].turn_id, "t1", "{name}");
        for later in &ended[1..] {
            assert!(later.turn_id.starts_with("auto-"), "{name}: {}", later.turn_id);
        }
        assert!(
            !events
                .iter()
                .any(|event| matches!(&event.body, Some(EventBody::Raw(raw)) if raw.native_type.contains("session_state"))),
            "{name}"
        );
    }
}

/// 18.5 rule 1: a steered picture is read with no lock held and goes to
/// Claude as a picture; the `sent` record keeps its size and path only (6.3).
#[tokio::test(flavor = "multi_thread")]
async fn e318_a_steered_picture_goes_as_a_picture_and_the_journal_keeps_its_path() {
    let w = world("tools").await;
    let chat = w.claude_chat().await;
    let folder = format!(".context/attachments/{}", new_id());
    let path = format!("{folder}/dot.png");
    let png: &[u8] = &[0x89, b'P', b'N', b'G', 13, 10, 26, 10, 1, 2, 3];
    std::fs::create_dir_all(w.c.folder().join(&folder)).expect("the folder");
    std::fs::write(w.c.folder().join(&path), png).expect("the picture");
    w.c.send(&chat.chat_id, "hold: write").await;
    working(&w.c, &chat.chat_id).await;

    let picture = pb::PromptBlock {
        block: Some(pb::prompt_block::Block::Attachment(pb::Attachment {
            path: path.clone(),
            media_type: "image/png".to_string(),
        })),
    };
    let send = Body::SendPrompt(pb::SendPrompt {
        chat_id: chat.chat_id.clone(),
        prompt_id: new_id(),
        blocks: vec![text("look"), picture],
        steer: true,
    });
    let Ok(Outcome::Prompt(status)) = w.c.run(send).await else {
        panic!("send_prompt")
    };
    assert_eq!(status.state(), PromptState::Delivered);
    w.c.turns(&chat.chat_id, 1).await;

    let lines = read_lines(&w.c, "stdin.jsonl");
    let steered = lines.iter().filter(|line| line["type"] == "user").nth(1).expect("the steered line");
    let content = &steered["message"]["content"];
    assert_eq!(content[0]["text"], "look");
    assert_eq!(content[1]["type"], "image");
    assert_eq!(content[1]["source"]["media_type"], "image/png");
    assert_eq!(content[1]["source"]["data"].as_str().map(str::len), Some(16), "11 bytes in base64");
    assert_eq!(content[2]["text"], path.as_str());
    let sent = w.c.sent(&chat.chat_id);
    let journaled = sent.iter().filter(|line| line["type"] == "user").nth(1).expect("its sent record");
    assert_eq!(journaled["message"]["content"][1]["source"]["data"], format!("11 bytes, in {path}"));
}
