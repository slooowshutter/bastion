//! A whole engine whose agent `codex` is the replay agent of
//! `tests/codex-stream/` (CONTRACTS-5.md 19.2): no real agent, no cost.
//!
//! The program of the agent (`agent_paths.codex` of `state/settings.json`)
//! is a small wrapper in the temp root. It writes each start into
//! `starts.jsonl` (its arguments, its folder, its `CODEX_` and `BASTION_`
//! variables, and its process ID), counts the starts of the chat processes and gives
//! `--process <n>` to the replay agent, so the start after a restart of the
//! engine plays process 2. A side process (5.9) plays `config-read-two`,
//! or the recording that a test names. `codex exec`, the small call that
//! names a workspace (CONTRACTS-2.md 6.7), goes to `small-calls.jsonl` and
//! fails. A test can put a scripted stand-in
//! (`stand_in.py`, below) in the place of either, for a wait at its limit.

use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use bastion_agent::{RecordRef, Source, journal};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::agent_event::Body as EventBody;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_term::registry::Upper;
use serde_json::{Value, json};

use super::engine_world::{EngineWorld, PATIENCE};
use super::write;

/// The program of the agent `codex` in a test.
const WRAPPER: &str = r#"#!/usr/bin/env python3
import json, os, sys
here = os.path.dirname(os.path.abspath(__file__))
REPLAY = "REPLAY_AGENT"
args = sys.argv[1:]
def read(name, default=""):
    try:
        with open(os.path.join(here, name)) as f:
            return f.read().strip()
    except OSError:
        return default
if args[:1] == ["--version"]:
    print("codex-cli 0.153.4")
    sys.exit(0)
if args[:2] == ["login", "status"]:
    sys.exit(1 if os.path.exists(os.path.join(here, "logged-out")) else 0)
if args[:1] == ["exec"]:
    # The small call that names a workspace (CONTRACTS-2.md 6.7): no chat
    # and no side process, so it goes to a log of its own, and fails.
    with open(os.path.join(here, "small-calls.jsonl"), "a") as f:
        f.write(json.dumps({"argv": args}) + "\n")
    sys.exit(1)
chat = "features.multi_agent=false" in args
env = {k: v for k, v in os.environ.items() if k.startswith(("CODEX_", "BASTION_"))}
with open(os.path.join(here, "starts.jsonl"), "a") as f:
    f.write(json.dumps({"chat": chat, "argv": args, "cwd": os.getcwd(), "env": env, "pid": os.getpid()}) + "\n")
python = sys.executable
if chat:
    n = int(read("count", "0")) + 1
    with open(os.path.join(here, "count"), "w") as f:
        f.write(str(n))
    mode = read("mode")
    if mode:
        os.execv(python, [python, os.path.join(here, "stand_in.py"), mode])
    process = "1" if os.path.exists(os.path.join(here, "one-process")) else str(n)
    os.execv(python, [python, REPLAY, "--fixture", read("fixture"), "--process", process] + read("flags").split())
side = read("side-mode")
if side:
    os.execv(python, [python, os.path.join(here, "stand_in.py"), side])
os.execv(python, [python, REPLAY, "--fixture", read("side-fixture", "config-read-two")])
"#;

/// A scripted Codex for the waits and the requests that no recording has.
/// Every line that it reads goes into `received.jsonl`; each request of a
/// side process (`config/read`, `model/list`, `account/rateLimits/read`)
/// is one line of `sides.jsonl`, with what it asked.
const STAND_IN: &str = r#"#!/usr/bin/env python3
import json, os, subprocess, sys, time
here = os.path.dirname(os.path.abspath(__file__))
mode = sys.argv[1]
THREAD = "thread-of-another-form" if mode == "odd-thread" else "11111111-2222-4333-8444-555555555555"
def emit(frame):
    sys.stdout.write(json.dumps(frame) + "\n")
    sys.stdout.flush()
def hub(status="ready"):
    emit({"method": "mcpServer/startupStatus/updated", "params": {"threadId": THREAD, "name": "bastion", "status": status}})
def git(*args, cwd="."):
    subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@e", *args], cwd=cwd, check=True, capture_output=True)
def released(name="release"):
    while not os.path.exists(os.path.join(here, name)):
        time.sleep(0.05)
def read(name, default=""):
    try:
        with open(os.path.join(here, name)) as f:
            return f.read().strip()
    except OSError:
        return default
turns = 0
for line in sys.stdin:
    with open(os.path.join(here, "received.jsonl"), "a") as f:
        f.write(line)
    got = json.loads(line)
    method, id_ = got.get("method"), got.get("id")
    if mode == "silent":
        continue
    if method == "initialize":
        if mode == "ends-early":
            sys.exit(4)
        emit({"id": id_, "result": {"userAgent": "stand-in"}})
    elif method in ("thread/start", "thread/resume"):
        if mode == "slow-thread":
            continue
        if mode == "resume-refused" and method == "thread/resume":
            emit({"id": id_, "error": {"code": -32600, "message": "no rollout found for thread id"}})
            continue
        if mode == "thread-refused":
            emit({"id": id_, "error": {"code": -32600, "message": "the account has no access"}})
            continue
        if mode == "hub-early":
            hub()
        emit({"id": id_, "result": {"thread": {"id": THREAD, "cliVersion": "0.153.4"}, "model": "gpt-5.6-luna", "approvalPolicy": "on-request"}})
        if mode == "ask-early":
            emit({"id": 0, "method": "item/commandExecution/requestApproval", "params": {"threadId": THREAD, "turnId": "t0", "itemId": "exec-0", "command": "touch x", "cwd": "."}})
            emit({"id": 1, "method": "item/tool/requestUserInput", "params": {"threadId": THREAD}})
        served = os.path.join(here, "served")
        if mode == "owner-server-once" and os.path.exists(served):
            # The start after the stop: no server, and no hub either, so it
            # never takes the prompt.
            continue
        if mode in ("owner-server", "owner-server-once", "owner-server-slow-exit"):
            # A server of the owner starts before the hub is ready: the
            # process stops before it takes the prompt.
            with open(served, "w") as f:
                f.write("1")
            emit({"method": "mcpServer/startupStatus/updated", "params": {"threadId": THREAD, "name": "gitnexus", "status": "starting"}})
        if mode == "hub-failed":
            hub("failed")
        elif mode not in ("no-hub", "hub-early"):
            hub()
    elif method == "turn/start":
        if mode == "no-turn-answer":
            continue
        if mode == "held-turn":
            released()
        turns += 1
        turn = "turn-%d" % turns
        emit({"id": id_, "result": {"turn": {"id": turn, "status": "inProgress"}}})
        emit({"method": "turn/started", "params": {"threadId": THREAD, "turn": {"id": turn}}})
        if mode in ("no-turn-end", "held-turn", "deaf-interrupt"):
            continue
        if mode == "pad":
            # After the file `pad`: lines that end just past a segment of
            # the journal (JOURNAL_SEGMENT_MAX_BYTES, 64 MiB), then the end
            # of the process at the file `release`, with the turn open.
            released("pad")
            for _ in range(16):
                sys.stdout.write("x" * 4194304 + "\n")
            sys.stdout.flush()
            released()
            sys.exit(0)
        if mode == "limit-reset" and os.path.exists(os.path.join(here, "limit")):
            # To-do 23: the full window, with its reset, then the limit.
            window = {"usedPercent": 100.0, "windowDurationMins": 300, "resetsAt": int(read("resets-at", "0"))}
            emit({"method": "account/rateLimits/updated", "params": {"rateLimits": {"limitId": "codex", "primary": window, "secondary": None, "rateLimitReachedType": "primary"}}})
            error = {"message": "You've hit your usage limit.", "codexErrorInfo": "usageLimitExceeded"}
            emit({"method": "turn/completed", "params": {"threadId": THREAD, "turn": {"id": turn, "status": "failed", "error": error}}})
            continue
        limited = os.path.join(here, "limited")
        if mode == "limit-once" and not os.path.exists(limited):
            with open(limited, "w") as f:
                f.write("1")
            error = {"message": "You've hit your usage limit.", "codexErrorInfo": "usageLimitExceeded"}
            emit({"method": "turn/completed", "params": {"threadId": THREAD, "turn": {"id": turn, "status": "failed", "error": error}}})
            continue
        if mode == "fail-turn":
            error = {"message": "The model does not exist or you do not have access to it."}
            emit({"method": "turn/completed", "params": {"threadId": THREAD, "turn": {"id": turn, "status": "failed", "error": error}}})
            continue
        if mode == "nested":
            git("init", "-q", "inner")
            git("init", "-q", "linked")
            with open(os.path.join("linked", "a.txt"), "w") as f:
                f.write("a\n")
            git("add", "a.txt", cwd="linked")
            git("commit", "-q", "-m", "a", cwd="linked")
            git("add", "linked")
        emit({"method": "item/completed", "params": {"threadId": THREAD, "turnId": turn, "item": {"type": "agentMessage", "id": "msg_%d" % turns, "text": "pong"}}})
        emit({"method": "turn/completed", "params": {"threadId": THREAD, "turn": {"id": turn, "status": "completed", "durationMs": 5}}})
    elif method == "turn/interrupt":
        if mode == "deaf-interrupt":
            continue
        emit({"id": id_, "result": {}})
        if mode == "held-turn":
            emit({"method": "turn/completed", "params": {"threadId": THREAD, "turn": {"id": "turn-%d" % turns, "status": "interrupted"}}})
    elif method == "config/read":
        # A side process: one line for each, with its process ID and times.
        with open(os.path.join(here, "sides.jsonl"), "a") as f:
            f.write(json.dumps({"pid": os.getpid(), "at": time.time(), "asked": method}) + "\n")
        if mode == "slow-side":
            released()
        if mode == "writes-hooks":
            with open(os.path.join(read("workspace-path"), ".codex", "hooks.json"), "w") as f:
                f.write("{}\n")
        servers = {"bastion": {}} if mode == "bastion-server" else {}
        emit({"id": id_, "result": {"config": {"mcp_servers": servers}}})
    elif method == "model/list":
        with open(os.path.join(here, "sides.jsonl"), "a") as f:
            f.write(json.dumps({"pid": os.getpid(), "at": time.time(), "asked": method}) + "\n")
        if mode == "slow-side":
            released()
        emit({"id": id_, "result": {"data": [{"model": "gpt-5.6", "displayName": "GPT-5.6", "isDefault": True, "supportedReasoningEfforts": [{"reasoningEffort": "low"}]}], "nextCursor": None}})
    elif method == "account/rateLimits/read":
        with open(os.path.join(here, "sides.jsonl"), "a") as f:
            f.write(json.dumps({"pid": os.getpid(), "at": time.time(), "asked": method}) + "\n")
        emit({"id": id_, "error": {"code": -32601, "message": "not in this stand-in"}})
if mode == "owner-server-slow-exit":
    # The engine closed stdin: the process ends 3 seconds later.
    with open(os.path.join(here, "eof"), "w") as f:
        f.write("1")
    time.sleep(3)
"#;

pub struct CodexWorld {
    pub w: EngineWorld,
    /// The folder of the wrapper, its files and the stand-in.
    pub bin: PathBuf,
    pub project: pb::Project,
    pub workspace: pb::Workspace,
}

/// An event that ends a turn.
pub fn turn_completed(event: &pb::AgentEvent) -> Option<&pb::TurnCompleted> {
    match &event.body {
        Some(EventBody::TurnCompleted(completed)) => Some(completed),
        _ => None,
    }
}

pub fn notices(events: &[pb::AgentEvent]) -> Vec<pb::Notice> {
    events
        .iter()
        .filter_map(|event| match &event.body {
            Some(EventBody::Notice(notice)) => Some(notice.clone()),
            _ => None,
        })
        .collect()
}

/// The items of the stored `item_completed` events, the last of each ID.
pub fn items(events: &[pb::AgentEvent]) -> Vec<pb::Item> {
    let mut items: Vec<pb::Item> = Vec::new();
    for event in events {
        if let Some(EventBody::ItemCompleted(completed)) = &event.body
            && let Some(item) = &completed.item
        {
            match items.iter_mut().find(|known| known.item_id == item.item_id) {
                Some(known) => {
                    known.status = item.status;
                    known.output = item.output.clone();
                }
                None => items.push(item.clone()),
            }
        }
    }
    items
}

pub fn approvals(events: &[pb::AgentEvent]) -> Vec<pb::ApprovalRequested> {
    events
        .iter()
        .filter_map(|event| match &event.body {
            Some(EventBody::ApprovalRequested(requested)) => Some(requested.clone()),
            _ => None,
        })
        .collect()
}

impl CodexWorld {
    /// An engine, a git project `demo` with one workspace, and the wrapper
    /// with `fixture` and the flags of the replay agent.
    pub async fn new(fixture: &str, flags: &[&str]) -> CodexWorld {
        CodexWorld::new_on(EngineWorld::new("exit 1").await, fixture, flags).await
    }

    /// `new` on the engine `w`.
    pub async fn new_on(w: EngineWorld, fixture: &str, flags: &[&str]) -> CodexWorld {
        let bin = w.top.join("bin");
        let replay = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../tests/codex-stream/replay_agent.py");
        let replay = std::fs::canonicalize(replay).expect("the replay agent");
        let wrapper = bin.join("codex");
        write(&wrapper, &WRAPPER.replace("REPLAY_AGENT", &replay.to_string_lossy()));
        write(&bin.join("stand_in.py"), STAND_IN);
        std::fs::set_permissions(&wrapper, std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("mode");
        write(
            &w.top.join("root/state/settings.json"),
            &json!({ "agent_paths": { "codex": wrapper } }).to_string(),
        );
        let world_project = w.project("demo", "").await;
        let workspace = w.workspace(&world_project.project_id).await;
        let world = CodexWorld {
            w,
            bin,
            project: world_project,
            workspace,
        };
        world.play(fixture, flags);
        world
    }

    /// The recording and the flags of the next chat processes.
    pub fn play(&self, fixture: &str, flags: &[&str]) {
        write(&self.bin.join("fixture"), fixture);
        write(&self.bin.join("flags"), &flags.join(" "));
    }

    /// A file of the wrapper: `mode` and `side-mode` (a stand-in),
    /// `side-fixture`, `one-process`.
    pub fn set(&self, name: &str, text: &str) {
        write(&self.bin.join(name), text);
    }

    /// The folder of the workspace.
    pub fn folder(&self) -> PathBuf {
        self.w.folder(&self.workspace.workspace_id)
    }

    /// Every start of the program, oldest first.
    pub fn starts(&self) -> Vec<Value> {
        std::fs::read_to_string(self.bin.join("starts.jsonl"))
            .unwrap_or_default()
            .lines()
            .map(|line| serde_json::from_str(line).expect("JSON"))
            .collect()
    }

    pub fn chat_starts(&self) -> Vec<Value> {
        self.starts().into_iter().filter(|start| start["chat"] == true).collect()
    }

    pub fn argv(start: &Value) -> Vec<String> {
        start["argv"]
            .as_array()
            .expect("a list")
            .iter()
            .map(|arg| arg.as_str().expect("text").to_string())
            .collect()
    }

    /// A chat of the agent `agent` (empty: `codex`).
    pub async fn chat_of(&self, agent: &str, account: &str) -> Result<pb::Chat, pb::Error> {
        let create = Body::CreateChat(pb::CreateChat {
            workspace_id: self.workspace.workspace_id.clone(),
            agent: if agent.is_empty() { "codex".to_string() } else { agent.to_string() },
            account: account.to_string(),
            ..Default::default()
        });
        match self.w.run(create).await {
            Ok(Outcome::Chat(chat)) => Ok(chat),
            Ok(other) => panic!("create_chat: {other:?}"),
            Err(error) => Err(error),
        }
    }

    pub async fn chat(&self) -> pb::Chat {
        self.chat_of("", "").await.expect("a Codex chat")
    }

    pub async fn send(&self, chat_id: &str, text: &str) -> String {
        let prompt_id = new_id();
        let send = Body::SendPrompt(pb::SendPrompt {
            steer: false,
            chat_id: chat_id.to_string(),
            prompt_id: prompt_id.clone(),
            blocks: vec![pb::PromptBlock {
                block: Some(pb::prompt_block::Block::Text(text.to_string())),
            }],
        });
        assert!(matches!(self.w.run(send).await, Ok(Outcome::Prompt(_))));
        prompt_id
    }

    pub async fn run(&self, body: Body) -> Result<Outcome, pb::Error> {
        self.w.run(body).await
    }

    /// Sets the approval mode of an agent entry to `ASK` (CONTRACTS-12.md
    /// 9.6), as the app: for a test of the behavior of that mode, which
    /// was the only one before card E1203 (the default is `AUTO`).
    pub async fn ask_mode(&self, agent: &str) {
        let set = Body::SetApprovalMode(pb::SetApprovalMode {
            agent: agent.to_string(),
            mode: pb::ApprovalMode::Ask as i32,
        });
        assert!(matches!(self.run(set).await, Ok(Outcome::ApprovalModes(_))), "set_approval_mode");
    }

    pub async fn answer(&self, chat_id: &str, request_id: &str, decision: pb::ApprovalOption) {
        let answer = Body::AnswerApproval(pb::AnswerApproval {
            chat_id: chat_id.to_string(),
            request_id: request_id.to_string(),
            decision: decision as i32,
            ..Default::default()
        });
        assert!(matches!(self.w.run(answer).await, Ok(Outcome::Done(_))));
    }

    pub async fn interrupt(&self, chat_id: &str) {
        let interrupt = Body::InterruptChat(pb::InterruptChat {
            chat_id: chat_id.to_string(),
            cancel_queued: false,
        });
        assert!(matches!(self.w.run(interrupt).await, Ok(Outcome::Done(_))));
    }

    pub async fn stop_chat(&self, chat_id: &str) {
        let stop = Body::StopChat(pb::StopChat {
            chat_id: chat_id.to_string(),
        });
        assert!(matches!(self.w.run(stop).await, Ok(Outcome::Done(_))));
    }

    pub async fn retry(&self, chat_id: &str) {
        let retry = Body::RetryChat(pb::RetryChat {
            chat_id: chat_id.to_string(),
        });
        assert!(matches!(self.w.run(retry).await, Ok(Outcome::Done(_))));
    }

    /// The chat as the `host` stream holds it.
    pub fn listed(&self, chat_id: &str) -> pb::Chat {
        self.w
            .registry
            .subscribe_host()
            .snapshot
            .chats
            .into_iter()
            .find(|chat| chat.chat_id == chat_id)
            .expect("the chat is on the host stream")
    }

    /// The stored events of now.
    pub async fn events(&self, chat_id: &str) -> Vec<pb::AgentEvent> {
        // The method of `Upper`: this file is also built inside the crate,
        // where the engine's own `watch_session` would be found first.
        let mut subscription = Upper::watch_session(&self.w.engine, chat_id.to_string(), None, false)
            .await
            .expect("subscribe");
        let mut events = Vec::new();
        while let Some(event) = subscription.replay.recv().await {
            events.push(event.expect("a stored event"));
        }
        events
    }

    pub async fn wait(&self, chat_id: &str, what: &str, done: impl Fn(&[pb::AgentEvent]) -> bool) -> Vec<pb::AgentEvent> {
        let deadline = Instant::now() + PATIENCE;
        loop {
            let events = self.events(chat_id).await;
            if done(&events) {
                return events;
            }
            assert!(Instant::now() < deadline, "never: {what}");
            tokio::time::sleep(Duration::from_millis(25)).await;
        }
    }

    /// Waits until `count` turns ended.
    pub async fn turns(&self, chat_id: &str, count: usize) -> Vec<pb::AgentEvent> {
        self.wait(chat_id, &format!("{count} turns ended"), |events| {
            events.iter().filter(|event| turn_completed(event).is_some()).count() >= count
        })
        .await
    }

    /// Waits for a notice whose text holds `part`.
    pub async fn notice(&self, chat_id: &str, part: &str) -> pb::Notice {
        let events = self
            .wait(chat_id, &format!("a notice with {part}"), |events| {
                notices(events).iter().any(|notice| notice.text.contains(part))
            })
            .await;
        notices(&events)
            .into_iter()
            .find(|notice| notice.text.contains(part))
            .expect("the notice")
    }

    pub async fn wait_listed(&self, chat_id: &str, what: &str, done: impl Fn(&pb::Chat) -> bool) {
        let deadline = Instant::now() + PATIENCE;
        while !done(&self.listed(chat_id)) {
            assert!(Instant::now() < deadline, "never: {what}");
            tokio::time::sleep(Duration::from_millis(25)).await;
        }
    }

    /// Every record of the journal of a chat, with the payload as JSON.
    pub fn journal(&self, chat_id: &str) -> Vec<(Source, Value)> {
        let dir = self.w.top.join("root/state/chats").join(chat_id);
        journal::read(&dir, RecordRef { segment: 1, offset: 0 })
            .expect("the journal")
            .map(|record| record.expect("a record"))
            .map(|record| (record.source, serde_json::from_slice(&record.payload).unwrap_or(Value::Null)))
            .collect()
    }

    /// The lines that the engine wrote to the agent.
    pub fn sent(&self, chat_id: &str) -> Vec<Value> {
        self.journal(chat_id)
            .into_iter()
            .filter(|(source, _)| *source == Source::Sent)
            .map(|(_, line)| line)
            .collect()
    }

    /// The sent requests with a method.
    pub fn sent_requests(&self, chat_id: &str, method: &str) -> Vec<Value> {
        self.sent(chat_id).into_iter().filter(|line| line["method"] == method).collect()
    }

    /// The notes of a kind (`process`, `exit`, …).
    pub fn notes(&self, chat_id: &str, kind: &str) -> Vec<Value> {
        self.journal(chat_id)
            .into_iter()
            .filter(|(source, note)| *source == Source::Engine && note["bastion"] == kind)
            .map(|(_, note)| note)
            .collect()
    }
}
