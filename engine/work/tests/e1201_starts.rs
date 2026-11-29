//! Tests of card E1201: the steps of a start of a Claude chat
//! (CONTRACTS-12.md sections 2 to 7), through a whole engine with a git
//! project and a scripted `claude` that writes its debug file as Claude
//! Code 2.1.322 does. The transient events of the `session:` stream, the
//! stored note, the row of `chat_start`, `list_chat_starts`, the debug
//! files, and the expired login of host 14 (`auth-expired.frames.jsonl`).
//! No real agent runs.

mod common;

use std::os::unix::fs::PermissionsExt;
use std::time::{Duration, Instant};

use bastion_core::limits::{CHAT_STARTS_LIST_MAX, START_STEPS_EVERY};
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use bastion_protocol::pb::agent_event::Body as EventBody;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_store::ChatStartRow;
use bastion_term::registry::Upper;
use common::claude_world::ClaudeWorld;
use common::codex_world::{notices, turn_completed};
use common::write;

const AUTH_EXPIRED: &str = concat!(
    env!("CARGO_MANIFEST_DIR"),
    "/../../tests/fixtures/claude-stream/auth-expired.frames.jsonl"
);

const PATIENCE: Duration = Duration::from_secs(60);

/// A `claude` whose start takes known times, read from the file `mode` of
/// its folder: `steps` (the start of 2.2, with debug lines), `hang` (no
/// answer after the user frame), `auth` (the frames of host 14 after the
/// user frame), `fast` (no wait), `held` (as `steps`, and `initialize` is
/// answered once the file `go` is there). Its first line is a
/// `hook_started` frame.
const SCRIPTED: &str = r#"#!/usr/bin/env python3
import json, os, sys, time
BIN = "BIN_FOLDER"
argv = sys.argv[1:]
if argv[:1] == ["--warm"]:
    sys.exit(0)
def emit(frame):
    sys.stdout.write(json.dumps(frame) + "\n")
    sys.stdout.flush()
if "-p" in argv:
    sys.stdin.readline()
    emit({"type": "result", "subtype": "success", "result": ""})
    sys.exit(0)
with open(os.path.join(BIN, "claude-starts.jsonl"), "a") as out:
    out.write(json.dumps({"argv": argv}) + "\n")
mode = open(os.path.join(BIN, "mode")).read().strip()
debug = argv[argv.index("--debug-file") + 1] if "--debug-file" in argv else None
def log(*lines):
    if debug:
        with open(debug, "a") as f:
            for line in lines:
                f.write("2026-11-22T18:43:07.851Z [DEBUG] " + line + "\n")
def wait(seconds):
    if mode != "fast":
        time.sleep(seconds)
wait(0.3)
log("[STARTUP] Loading MCP configs...", 'MCP server "notion": Starting connection with timeout of 30000ms')
emit({"type": "system", "subtype": "hook_started", "hook_id": "h1", "hook_name": "SessionStart:startup"})
turns = 0
for line in sys.stdin:
    got = json.loads(line)
    if got.get("type") == "control_request":
        if got["request"]["subtype"] == "initialize":
            while mode == "held" and not os.path.exists(os.path.join(BIN, "go")):
                time.sleep(0.05)
            wait(0.6)
            log(
                "Hooks: SessionStart:startup [node /h/.claude/plugins/cache/stripe/start.mjs] (plugin stripe@claude-plugins-official) finished with status 0 (580ms)",
                "Hooks: SessionStart:startup [bash \"/h/my hooks/warm.sh\"] finished with status 1 (12ms)",
                'MCP server "notion": Successfully connected (transport: http) in 118ms',
                'MCP server "pencil": Connection failed after 53ms, 53ms of it awake (ENOENT): ENOENT: no such file or directory, posix_spawn \'/h/pencil\'',
                'MCP server "gmail": Skipping connection (cached needs-auth)',
                "a line that matches no rule",
            )
            emit({"type": "system", "subtype": "hook_response", "hook_id": "h1", "exit_code": 0})
        emit({"type": "control_response", "response": {"subtype": "success", "request_id": got["request_id"]}})
    elif got.get("type") == "user":
        turns += 1
        if mode == "hang":
            continue
        if mode == "auth":
            frames = [json.loads(l) for l in open(os.path.join(BIN, "fixture")) if l.strip()]
            at = [n for n, f in enumerate(frames) if f.get("type") == "control_response"][0]
            for frame in frames[at + 1:]:
                emit(frame)
            continue
        wait(0.5)
        emit({"type": "system", "subtype": "init", "session_id": "5c7e2f0a-1111-4222-8333-444455556666", "claude_code_version": "2.1.399", "model": "script",
              "mcp_servers": [{"name": "notion", "status": "connected"}, {"name": "pencil", "status": "failed"}, {"name": "gmail", "status": "needs-auth"},
                              {"name": "bastion", "status": "connected"}, {"name": "slow", "status": "pending"}]})
        emit({"type": "system", "subtype": "api_retry", "attempt": 1, "max_retries": 10, "retry_delay_ms": 5, "error_status": 529, "error": "overloaded_error"})
        wait(0.4)
        message = "msg_%d_%d" % (os.getpid(), turns)
        emit({"type": "stream_event", "event": {"type": "message_start", "message": {"id": message}}})
        emit({"type": "stream_event", "event": {"type": "content_block_start", "index": 0, "content_block": {"type": "text", "text": ""}}})
        emit({"type": "assistant", "uuid": "a-%d" % turns, "message": {"id": message, "model": "script", "content": [{"type": "text", "text": "ready"}], "usage": {"input_tokens": 1, "output_tokens": 1}}})
        emit({"type": "result", "subtype": "success", "is_error": False, "duration_ms": 5, "num_turns": 1, "modelUsage": {}})
"#;

struct World {
    w: ClaudeWorld,
}

impl World {
    async fn new(mode: &str) -> World {
        World::on(ClaudeWorld::new().await, mode)
    }

    /// `new`, with the stand-in git of `ClaudeWorld::new_with`.
    async fn with_git(mode: &str) -> World {
        World::on(ClaudeWorld::new_with(true).await, mode)
    }

    fn on(w: ClaudeWorld, mode: &str) -> World {
        let claude = w.c.bin.join("claude");
        write(&claude, &SCRIPTED.replace("BIN_FOLDER", &w.c.bin.to_string_lossy()));
        std::fs::set_permissions(&claude, std::fs::Permissions::from_mode(0o755)).expect("mode");
        let world = World { w };
        world.mode(mode);
        world
    }

    /// A Claude account `name` of the organization of the workspace, logged
    /// in on this host (its config folder is there).
    async fn add_account(&self, name: &str) {
        let mut organization = {
            let store = self.w.c.w.store.lock().expect("lock");
            let project = store.project(&self.w.c.workspace.project_id).expect("read").expect("the project");
            store
                .organization(&project.organization_id)
                .expect("read")
                .expect("the organization")
        };
        organization.accounts.push(pb::AgentAccount {
            account_id: bastion_protocol::ids::new_id(),
            agent: "claude".to_string(),
            name: name.to_string(),
        });
        let update = Body::UpdateOrganization(pb::UpdateOrganization {
            organization: Some(organization),
        });
        assert!(self.w.c.run(update).await.is_ok());
        std::fs::create_dir_all(self.w.c.w.top.join(format!("home/.claude-{name}"))).expect("the config folder");
    }

    async fn set_account(&self, chat_id: &str, account: &str) {
        let update = Body::UpdateChat(pb::UpdateChat {
            chat_id: chat_id.to_string(),
            account: Some(account.to_string()),
            ..Default::default()
        });
        assert!(matches!(self.w.c.run(update).await, Ok(Outcome::Chat(_))));
    }

    fn mode(&self, mode: &str) {
        write(&self.w.c.bin.join("mode"), mode);
    }

    fn chat_dir(&self, chat_id: &str) -> std::path::PathBuf {
        self.w.c.w.top.join("root/state/chats").join(chat_id)
    }

    fn debug_files(&self, chat_id: &str) -> Vec<String> {
        let mut names: Vec<String> = std::fs::read_dir(self.chat_dir(chat_id))
            .expect("the chat folder")
            .map(|entry| entry.expect("entry").file_name().to_string_lossy().into_owned())
            .filter(|name| name.starts_with("claude-"))
            .collect();
        names.sort();
        names
    }

    async fn starts(&self, chat_id: &str, limit: u32) -> Result<Vec<pb::ChatStart>, pb::Error> {
        let list = Body::ListChatStarts(pb::ListChatStarts {
            chat_id: chat_id.to_string(),
            limit,
        });
        match self.w.c.run(list).await? {
            Outcome::ChatStarts(list) => Ok(list.starts),
            other => panic!("list_chat_starts: {other:?}"),
        }
    }

    /// Every event of the chat's stream, stored and transient, from a
    /// subscribe before the prompt, with the moment each came, until `done`.
    async fn follow(&self, chat_id: &str, text: &str, done: impl Fn(&pb::AgentEvent) -> bool) -> Vec<(Instant, pb::AgentEvent)> {
        let mut subscription = Upper::watch_session(&self.w.c.w.engine, chat_id.to_string(), None, false)
            .await
            .expect("subscribe");
        while subscription.replay.recv().await.is_some() {}
        self.w.c.send(chat_id, text).await;
        let mut got = Vec::new();
        let deadline = tokio::time::Instant::now() + PATIENCE;
        loop {
            let event = tokio::time::timeout_at(deadline, subscription.events.recv())
                .await
                .expect("the end came")
                .expect("an event");
            let end = done(&event);
            got.push((Instant::now(), event));
            if end {
                return got;
            }
        }
    }
}

fn steps_of(event: &pb::AgentEvent) -> Option<&pb::StartSteps> {
    match &event.body {
        Some(EventBody::StartSteps(steps)) => Some(steps),
        _ => None,
    }
}

fn state(steps: &pb::StartSteps, id: &str) -> pb::StartStepState {
    steps.steps.iter().find(|step| step.id == id).expect("the step").state()
}

fn children(step: &pb::StartStep) -> Vec<(&str, &str, Option<u64>, &str)> {
    step.children
        .iter()
        .map(|child| (child.name.as_str(), child.status.as_str(), child.duration_ms, child.detail.as_str()))
        .collect()
}

const IDS: [&str; 6] = ["prepare", "spawn", "hooks", "checkpoint", "mcp", "first_reply"];

#[tokio::test(flavor = "multi_thread")]
async fn e1201_a_start_has_its_six_steps_live_and_stored_right_before_the_first_reply() {
    let w = World::new("steps").await;
    let chat = w.w.claude_chat().await;
    let events = w.follow(&chat.chat_id, "Say ready", |event| turn_completed(event).is_some()).await;

    // Live: transient, the first one with `prepare` running, one start.
    let live: Vec<(Instant, &pb::StartSteps, u64)> = events
        .iter()
        .filter(|(_, event)| event.seq == 0)
        .filter_map(|(at, event)| steps_of(event).map(|steps| (*at, steps, event.ts_ms)))
        .collect();
    assert!(live.len() >= 3, "a transient at the start and at changes: {}", live.len());
    let first = live[0].1;
    assert_eq!(state(first, "prepare"), pb::StartStepState::Running);
    assert!(IDS[1..].iter().all(|id| state(first, id) == pb::StartStepState::Pending));
    let start_id = first.start_id.clone();
    assert_eq!(start_id.len(), 36);
    assert_eq!(start_id, start_id.to_lowercase());
    assert!(live.iter().all(|(_, steps, _)| steps.start_id == start_id && !steps.done));
    assert!(live.iter().all(|(_, event_steps, _)| event_steps.steps.len() == 6));
    // At most one in each period (2.3): the times they were sent.
    for pair in live.windows(2) {
        let gap = pair[1].2.saturating_sub(pair[0].2);
        assert!(
            u128::from(gap) + 5 >= START_STEPS_EVERY.as_millis(),
            "two transients {gap} ms apart"
        );
    }
    assert!(
        live.iter().any(|(_, steps, _)| state(steps, "mcp") == pb::StartStepState::Running),
        "the MCP step is seen while it runs"
    );
    assert!(
        live.iter()
            .any(|(_, steps, _)| steps.steps[2].children.iter().any(|child| child.name == "stripe")),
        "the hooks of the debug file come live"
    );

    // Stored: one event, done, right before the first output of the agent.
    let stored: Vec<&pb::AgentEvent> = events.iter().map(|(_, event)| event).filter(|event| event.seq > 0).collect();
    let at = stored
        .iter()
        .position(|event| steps_of(event).is_some())
        .expect("a stored start_steps");
    assert_eq!(stored.iter().filter(|event| steps_of(event).is_some()).count(), 1);
    let first_output = stored
        .iter()
        .position(|event| matches!(&event.body, Some(EventBody::ItemCompleted(completed)) if completed.item.as_ref().is_some_and(|item| item.kind() == pb::ItemKind::AssistantText)))
        .expect("the answer");
    assert_eq!(at + 1, first_output, "the stored steps come right before the first reply");
    assert!(
        stored[..at]
            .iter()
            .any(|event| matches!(event.body, Some(EventBody::SessionStarted(_))))
    );
    let end = steps_of(stored[at]).expect("steps").clone();
    assert_eq!(end.start_id, start_id);
    assert!(end.done);
    assert_eq!(end.steps.iter().map(|step| step.id.as_str()).collect::<Vec<_>>(), IDS);
    assert!(end.steps.iter().all(|step| step.state() == pb::StartStepState::Done), "{end:?}");
    // Each step runs from the end of the one before it.
    let mut offset = 0;
    for step in &end.steps {
        assert_eq!(step.offset_ms, offset, "{}", step.id);
        offset += step.duration_ms.expect("a duration");
    }
    assert_eq!(end.total_ms, Some(offset));
    let took = |id: &str| {
        end.steps
            .iter()
            .find(|step| step.id == id)
            .and_then(|step| step.duration_ms)
            .expect("ms")
    };
    // The waits of the script (a loaded host only makes them longer).
    assert!(took("spawn") >= 250, "spawn {}", took("spawn"));
    assert!(took("hooks") >= 550, "hooks {}", took("hooks"));
    assert!(took("mcp") >= 450, "mcp {}", took("mcp"));
    assert!(took("first_reply") >= 350, "first_reply {}", took("first_reply"));
    assert_eq!(end.steps[1].detail, "2.1.399", "the version of system/init");
    assert_eq!(
        children(&end.steps[2]),
        [("stripe", "ok", Some(580), ""), ("warm.sh", "failed", Some(12), "")]
    );
    assert_eq!(
        children(&end.steps[4]),
        [
            ("pencil", "failed", Some(53), "ENOENT"),
            ("gmail", "needs_auth", None, ""),
            ("slow", "pending", None, ""),
            ("bastion", "connected", None, ""),
            ("notion", "connected", Some(118), ""),
        ]
    );
    assert_eq!((end.mcp_connected, end.mcp_needs_auth, end.mcp_failed, end.mcp_other), (2, 1, 1, 1));
    assert_eq!(children(&end.steps[5]), [("Retry 1 of 10", "retry", None, "529 overloaded_error")]);
    assert!(children(&end.steps[0]).is_empty() && children(&end.steps[3]).is_empty());

    // The row of `chat_start`, the same steps.
    let starts = w.starts(&chat.chat_id, 0).await.expect("the starts");
    assert_eq!(starts.len(), 1);
    let row = &starts[0];
    assert_eq!(row.steps.as_ref(), Some(&end));
    assert_eq!(
        (
            row.chat_id.as_str(),
            row.agent.as_str(),
            row.agent_version.as_str(),
            row.account.as_str(),
            row.outcome.as_str()
        ),
        (chat.chat_id.as_str(), "claude", "2.1.399", chat.account.as_str(), "ok")
    );
    assert_eq!(row.workspace_id, w.w.c.workspace.workspace_id);
    assert!(!row.host.is_empty());

    // The debug file: made by the engine, mode 0600, on the command line
    // before `--resume`, and what the script wrote is still there.
    let argv = &w.w.claude_starts()[0]["argv"];
    let argv: Vec<&str> = argv.as_array().expect("argv").iter().filter_map(|arg| arg.as_str()).collect();
    let file = w.chat_dir(&chat.chat_id).join("claude-1.txt");
    let flags = argv.iter().position(|arg| *arg == "--debug=hooks,mcp,startup").expect("the flags");
    assert_eq!(argv[flags + 1..flags + 3], ["--debug-file", file.to_str().expect("utf-8")]);
    assert!(!argv.contains(&"--resume"));
    let meta = std::fs::metadata(&file).expect("the debug file");
    assert_eq!(meta.permissions().mode() & 0o777, 0o600);
    assert!(meta.len() > 0);
}

#[tokio::test(flavor = "multi_thread")]
async fn e1201_the_expired_login_of_host_14_fails_first_reply_with_its_retries_and_a_login_notice() {
    let w = World::new("auth").await;
    std::fs::copy(AUTH_EXPIRED, w.w.c.bin.join("fixture")).expect("the fixture");
    let chat = w.w.claude_chat().await;
    let events = w.follow(&chat.chat_id, "hiiiii", |event| turn_completed(event).is_some()).await;
    let stored: Vec<pb::AgentEvent> = events.into_iter().map(|(_, event)| event).filter(|event| event.seq > 0).collect();
    let end = stored.iter().find_map(steps_of).expect("the stored steps").clone();
    assert_eq!(state(&end, "first_reply"), pb::StartStepState::Failed);
    assert!(IDS[..5].iter().all(|id| state(&end, id) == pb::StartStepState::Done));
    assert_eq!(
        children(&end.steps[5]),
        [("Retry 1 of 10", "retry", None, "401 authentication_failed")]
    );
    // 52 servers of host 14: 1 connected, 34 need sign-in, 17 failed.
    assert_eq!(
        (end.mcp_connected, end.mcp_needs_auth, end.mcp_failed, end.mcp_other),
        (1, 34, 17, 0)
    );
    // The 52 of `system/init`, and the 3 of the script's debug file that
    // host 14 does not have.
    assert_eq!(end.steps[4].children.len(), 55);
    let error = notices(&stored)
        .into_iter()
        .find(|notice| notice.level() == pb::NoticeLevel::Error)
        .expect("an error notice");
    let host = rustix::system::uname().nodename().to_string_lossy().into_owned();
    let host = host.strip_suffix(".local").unwrap_or(&host).to_string();
    assert_eq!(
        (error.text.as_str(), error.action.as_str()),
        (
            format!("Claude is not logged in on {host} for account {}. Log in again.", chat.account).as_str(),
            "login"
        )
    );
    let completed = stored.iter().find_map(turn_completed).expect("the turn end");
    assert_eq!(completed.status(), pb::TurnStatus::Failed, "never COMPLETED");
    let starts = w.starts(&chat.chat_id, 0).await.expect("the starts");
    assert_eq!(starts[0].outcome, "failed");
}

#[tokio::test(flavor = "multi_thread")]
async fn e1201_a_stop_during_the_start_fails_the_step_that_ran_and_the_start_is_stopped() {
    let w = World::new("hang").await;
    let chat = w.w.claude_chat().await;
    let events = w
        .follow(&chat.chat_id, "one", |event| {
            event.seq == 0 && steps_of(event).is_some_and(|steps| state(steps, "mcp") == pb::StartStepState::Running)
        })
        .await;
    assert!(!events.is_empty());
    w.w.c.stop_chat(&chat.chat_id).await;
    let stored =
        w.w.c
            .wait(&chat.chat_id, "the stored steps", |events| {
                events.iter().any(|event| steps_of(event).is_some())
            })
            .await;
    let end = stored.iter().find_map(steps_of).expect("steps").clone();
    assert!(end.done);
    assert_eq!(state(&end, "mcp"), pb::StartStepState::Failed);
    assert!(
        end.steps[4].children.iter().all(|child| child.status != "stopped"),
        "no child for the stop"
    );
    assert_eq!(
        state(&end, "first_reply"),
        pb::StartStepState::Pending,
        "a step not reached stays pending"
    );
    assert_eq!(end.steps[5].offset_ms, 0);
    let starts = w.starts(&chat.chat_id, 0).await.expect("the starts");
    assert_eq!(starts[0].outcome, "stopped");
    assert_eq!(starts[0].steps.as_ref(), Some(&end));
    assert_eq!(stored.iter().filter(|event| steps_of(event).is_some()).count(), 1, "one note");
}

#[tokio::test(flavor = "multi_thread")]
async fn e1201_each_start_has_its_debug_file_and_three_are_kept() {
    let w = World::new("fast").await;
    let chat = w.w.claude_chat().await;
    for n in 1..=4 {
        w.follow(&chat.chat_id, "again", |event| turn_completed(event).is_some()).await;
        w.w.c.stop_chat(&chat.chat_id).await;
        let files = w.debug_files(&chat.chat_id);
        assert_eq!(
            files.last().map(String::as_str),
            Some(format!("claude-{n}.txt").as_str()),
            "{files:?}"
        );
    }
    assert_eq!(w.debug_files(&chat.chat_id), ["claude-2.txt", "claude-3.txt", "claude-4.txt"]);
    let starts = w.starts(&chat.chat_id, 0).await.expect("the starts");
    assert_eq!(starts.len(), 4);
    assert!(starts.iter().all(|start| start.outcome == "ok"));
    // Newest first.
    let started: Vec<u64> = starts.iter().map(|start| start.steps.as_ref().expect("steps").started_ms).collect();
    assert!(started.windows(2).all(|pair| pair[0] >= pair[1]), "{started:?}");
    // The process note names the host, for the login notice (7.1).
    assert!(
        w.w.c
            .notes(&chat.chat_id, "process")
            .iter()
            .all(|note| note["host"].as_str().is_some_and(|host| !host.is_empty()))
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn e1201_list_chat_starts_is_newest_first_limited_and_knows_its_chats() {
    let w = World::new("fast").await;
    let chat = w.w.claude_chat().await;
    let other = w.w.claude_chat().await;
    let row = |start_id: String, chat_id: &str, started_ms: u64| ChatStartRow {
        start_id,
        chat_id: chat_id.to_string(),
        workspace_id: w.w.c.workspace.workspace_id.clone(),
        agent: "claude".into(),
        started_ms,
        outcome: "ok".into(),
        steps: prost::Message::encode_to_vec(&pb::StartSteps {
            started_ms,
            done: true,
            ..Default::default()
        }),
        ..Default::default()
    };
    {
        let store = w.w.c.w.store.lock().expect("lock");
        for n in 0..CHAT_STARTS_LIST_MAX as u64 + 5 {
            store
                .insert_chat_start(&row(format!("s{n:04}"), &chat.chat_id, 1_000 + n))
                .expect("insert");
        }
        store
            .insert_chat_start(&row("other".into(), &other.chat_id, 999_999))
            .expect("insert");
    }
    let started = |starts: &[pb::ChatStart]| {
        starts
            .iter()
            .map(|start| start.steps.as_ref().expect("steps").started_ms)
            .collect::<Vec<_>>()
    };
    let three = w.starts(&chat.chat_id, 3).await.expect("three");
    assert_eq!(started(&three), [1_504, 1_503, 1_502]);
    assert_eq!(
        w.starts(&chat.chat_id, 0).await.expect("all").len(),
        CHAT_STARTS_LIST_MAX,
        "0: the most"
    );
    assert_eq!(w.starts(&chat.chat_id, 100_000).await.expect("all").len(), CHAT_STARTS_LIST_MAX);
    let every = w.starts("", 2).await.expect("every chat");
    assert_eq!(
        every.iter().map(|start| start.chat_id.as_str()).collect::<Vec<_>>(),
        [other.chat_id.as_str(), chat.chat_id.as_str()]
    );
    assert_eq!(w.starts(&other.chat_id, 0).await.expect("one").len(), 1);
    let unknown = w.starts("5c7e2f0a-1111-4222-8333-444455556666", 0).await.expect_err("unknown");
    assert_eq!(unknown.code, ErrorCode::NotFound as i32);
}

/// Fix round of E1201: a prompt cancelled while its start runs stops the
/// start at once (CONTRACTS-12.md 2.1), with `cancel_prompt` or with the
/// `cancel_queued` of `interrupt_chat`. Its debug file is read no more, and
/// the next prompt, which goes to the same process, takes no part of it:
/// before, it ended that start with the time of both, and a false WARN.
#[tokio::test(flavor = "multi_thread")]
async fn e1201_a_prompt_cancelled_during_its_start_stops_the_start() {
    let w = World::new("held").await;
    for by_interrupt in [false, true] {
        let _ = std::fs::remove_file(w.w.c.bin.join("go"));
        let chat = w.w.claude_chat().await;
        let mut subscription = Upper::watch_session(&w.w.c.w.engine, chat.chat_id.clone(), None, false)
            .await
            .expect("subscribe");
        while subscription.replay.recv().await.is_some() {}
        let prompt_id = w.w.c.send(&chat.chat_id, "one").await;
        // The start runs: its first steps came.
        loop {
            let event = tokio::time::timeout(PATIENCE, subscription.events.recv())
                .await
                .expect("the steps came")
                .expect("an event");
            if steps_of(&event).is_some() {
                break;
            }
        }
        let cancel = match by_interrupt {
            false => Body::CancelPrompt(pb::CancelPrompt {
                chat_id: chat.chat_id.clone(),
                prompt_id,
            }),
            true => Body::InterruptChat(pb::InterruptChat {
                chat_id: chat.chat_id.clone(),
                cancel_queued: true,
            }),
        };
        assert!(matches!(w.w.c.run(cancel).await, Ok(Outcome::Done(_))));
        let starts = w.starts(&chat.chat_id, 0).await.expect("the starts");
        assert_eq!(starts.len(), 1, "the start ended with the cancel");
        assert_eq!(starts[0].outcome, "stopped");
        let end = starts[0].steps.clone().expect("the steps");
        assert!(end.done);
        assert!(end.steps.iter().all(|step| step.state() != pb::StartStepState::Running), "{end:?}");
        // The process goes on; the next prompt goes to it with no start.
        write(&w.w.c.bin.join("go"), "");
        let events = w.follow(&chat.chat_id, "two", |event| turn_completed(event).is_some()).await;
        assert!(
            events.iter().all(|(_, event)| steps_of(event).is_none()),
            "a prompt to a live process has no steps"
        );
        let starts = w.starts(&chat.chat_id, 0).await.expect("the starts");
        assert_eq!(starts.len(), 1, "the next prompt took over no start");
        assert_eq!((starts[0].outcome.as_str(), starts[0].steps.as_ref()), ("stopped", Some(&end)));
        let stored = w.w.c.events(&chat.chat_id).await;
        assert_eq!(stored.iter().filter(|event| steps_of(event).is_some()).count(), 1, "one note");
    }
}

/// Fix round of E1201: the account of a chat changes while its start runs
/// beside the lock (the listing below the workspace folder waits): the
/// start begins again for that account and goes on (2.1). Its row and its
/// span name the account it ran under.
#[tokio::test(flavor = "multi_thread")]
async fn e1201_a_start_that_begins_again_for_another_account_names_that_account() {
    let w = World::with_git("fast").await;
    w.add_account("b").await;
    let chat = w.w.c.chat_of("claude", "a").await.expect("a Claude chat");
    assert_eq!(chat.account, "a");

    w.w.git_hold(true);
    w.w.c.send(&chat.chat_id, "one").await;
    w.w.git_held().await;
    w.set_account(&chat.chat_id, "b").await;
    w.w.git_hold(false);
    w.w.c.turns(&chat.chat_id, 1).await;

    let starts = w.starts(&chat.chat_id, 0).await.expect("the starts");
    assert_eq!(starts.len(), 1, "one start, that began again");
    assert_eq!((starts[0].account.as_str(), starts[0].outcome.as_str()), ("b", "ok"));
    let process = w.w.c.notes(&chat.chat_id, "process");
    assert_eq!(process.len(), 1);
    assert_eq!(process[0]["account"], "b");
}

/// Fix round of E1201: a process that the engine itself stops during its
/// start (here for a change of account, CONTRACTS-6.md 9.1) ends that start
/// `stopped`, not `failed`; the start of the next process for the new
/// account is a start of its own.
#[tokio::test(flavor = "multi_thread")]
async fn e1201_a_start_whose_process_the_engine_stops_is_stopped() {
    let w = World::new("held").await;
    w.add_account("b").await;
    let chat = w.w.c.chat_of("claude", "a").await.expect("a Claude chat");
    w.w.c.send(&chat.chat_id, "one").await;
    // Its process runs and waits before its answer to `initialize`.
    let deadline = Instant::now() + PATIENCE;
    while w.w.claude_starts().is_empty() {
        assert!(Instant::now() < deadline, "no process started");
        tokio::time::sleep(Duration::from_millis(25)).await;
    }
    w.set_account(&chat.chat_id, "b").await;
    write(&w.w.c.bin.join("go"), "");
    w.w.c.turns(&chat.chat_id, 1).await;
    let starts = w.starts(&chat.chat_id, 0).await.expect("the starts");
    let seen: Vec<(&str, &str)> = starts
        .iter()
        .map(|start| (start.account.as_str(), start.outcome.as_str()))
        .collect();
    assert_eq!(seen, [("b", "ok"), ("a", "stopped")], "newest first");
}

/// What a test subscriber of `tracing` saw of one span.
#[derive(Debug, Clone, Default)]
struct SeenSpan {
    name: &'static str,
    parent: Option<u64>,
    entered: u32,
}

/// A subscriber that keeps each span with its parent and how often it was
/// entered. Spans with no explicit parent take the span that the thread is
/// in.
#[derive(Default)]
struct Spans {
    next: std::sync::atomic::AtomicU64,
    spans: std::sync::Mutex<std::collections::HashMap<u64, SeenSpan>>,
    current: std::sync::Mutex<std::collections::HashMap<std::thread::ThreadId, Vec<u64>>>,
}

struct SpansSubscriber(std::sync::Arc<Spans>);

impl tracing::Subscriber for SpansSubscriber {
    fn enabled(&self, _: &tracing::Metadata<'_>) -> bool {
        true
    }

    fn new_span(&self, span: &tracing::span::Attributes<'_>) -> tracing::span::Id {
        let id = self.0.next.fetch_add(1, std::sync::atomic::Ordering::SeqCst) + 1;
        let parent = match span.parent() {
            Some(parent) => Some(parent.into_u64()),
            None if span.is_contextual() => self
                .0
                .current
                .lock()
                .expect("lock")
                .get(&std::thread::current().id())
                .and_then(|stack| stack.last().copied()),
            None => None,
        };
        let seen = SeenSpan {
            name: span.metadata().name(),
            parent,
            entered: 0,
        };
        self.0.spans.lock().expect("lock").insert(id, seen);
        tracing::span::Id::from_u64(id)
    }

    fn record(&self, _: &tracing::span::Id, _: &tracing::span::Record<'_>) {}

    fn record_follows_from(&self, _: &tracing::span::Id, _: &tracing::span::Id) {}

    fn event(&self, _: &tracing::Event<'_>) {}

    fn enter(&self, span: &tracing::span::Id) {
        if let Some(seen) = self.0.spans.lock().expect("lock").get_mut(&span.into_u64()) {
            seen.entered += 1;
        }
        let mut current = self.0.current.lock().expect("lock");
        current.entry(std::thread::current().id()).or_default().push(span.into_u64());
    }

    fn exit(&self, span: &tracing::span::Id) {
        let mut current = self.0.current.lock().expect("lock");
        if let Some(stack) = current.get_mut(&std::thread::current().id())
            && let Some(at) = stack.iter().rposition(|id| *id == span.into_u64())
        {
            stack.remove(at);
        }
    }
}

/// Fix round of E1201 (CONTRACTS-12.md section 5): each of the six step
/// spans is a child of `chat.start` and is entered while its step runs, and
/// the work before the spawn and before the prompt runs in the child spans
/// of `prepare` and `checkpoint`. The whole engine runs on threads that
/// all report to one test subscriber.
#[test]
fn e1201_the_step_spans_are_entered_and_hold_the_work_of_their_step() {
    let spans = std::sync::Arc::new(Spans::default());
    let dispatch = tracing::Dispatch::new(SpansSubscriber(spans.clone()));
    // With one dispatcher only, `tracing` asks the dispatcher of the thread
    // that first meets a span whether it is ever wanted: the thread of
    // another test of this binary has none, and the answer would stay
    // "never". A second one makes it ask every registered dispatcher.
    let _second = tracing::Dispatch::new(SpansSubscriber(std::sync::Arc::default()));
    let _main = tracing::dispatcher::set_default(&dispatch);
    let on_threads = dispatch.clone();
    let runtime = tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .on_thread_start(move || {
            // For the whole life of the thread.
            std::mem::forget(tracing::dispatcher::set_default(&on_threads));
        })
        .build()
        .expect("a runtime");
    runtime.block_on(async {
        let w = World::new("steps").await;
        let chat = w.w.claude_chat().await;
        w.follow(&chat.chat_id, "Say ready", |event| turn_completed(event).is_some()).await;
        let starts = w.starts(&chat.chat_id, 0).await.expect("the starts");
        assert_eq!(starts[0].outcome, "ok");
    });
    drop(runtime);

    let seen = spans.spans.lock().expect("lock").clone();
    let named = |name: &str| -> Vec<(u64, SeenSpan)> {
        seen.iter()
            .filter(|(_, span)| span.name == name)
            .map(|(id, span)| (*id, span.clone()))
            .collect()
    };
    let start = named("chat.start");
    assert_eq!(start.len(), 1, "one start");
    let start = start[0].0;
    let step = |name: &str| -> u64 {
        let found: Vec<(u64, SeenSpan)> = named(name).into_iter().filter(|(_, span)| span.parent == Some(start)).collect();
        assert_eq!(found.len(), 1, "one step {name} in chat.start");
        assert!(found[0].1.entered > 0, "the step {name} was entered");
        found[0].0
    };
    let steps: Vec<u64> = IDS.iter().map(|id| step(id)).collect();
    let within = |mut id: u64, ancestor: u64| loop {
        if id == ancestor {
            return true;
        }
        match seen.get(&id).and_then(|span| span.parent) {
            Some(parent) => id = parent,
            None => return false,
        }
    };
    let children = |name: &str, of: u64| {
        let found: Vec<(u64, SeenSpan)> = named(name).into_iter().filter(|(id, _)| within(*id, of)).collect();
        assert!(!found.is_empty(), "{name} in its step");
        assert!(found.iter().all(|(_, span)| span.entered > 0), "{name} was entered");
    };
    children("claude_below", steps[0]);
    children("claude_checked", steps[0]);
    for name in [
        "listed_before_prompt",
        "claude_config_holds",
        "take_checkpoint",
        "checkpoint_lock",
        "git",
    ] {
        children(name, steps[3]);
    }
    // The listing before the prompt is timed alone, not with the delivery.
    let listing = named("listed_before_prompt");
    assert!(
        named("take_checkpoint")
            .iter()
            .all(|(id, _)| !listing.iter().any(|(listed, _)| within(*id, *listed)))
    );
}
