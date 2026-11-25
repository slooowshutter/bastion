//! Card E1402 (CONTRACTS-14.md): a whole engine with an agent of each kind,
//! each a scripted stand-in that records what reaches it, so a chat can go
//! from one to another. No real agent runs.
//!
//! - `claude`: a stand-in of Claude Code that takes `--resume <id>` as its
//!   session (else a new one), answers each prompt with "ready" and a
//!   `result` with usage, and writes each start to `claude-starts.jsonl`
//!   and each user frame (with its session) to `prompts.jsonl`. A turn is
//!   held while `claude-hold` is there.
//! - `codex`: the wrapper of `CodexWorld` with the mode `e1402`, which runs
//!   the stand-in below: a new thread at `thread/start` (a UUID), the same
//!   one at `thread/resume` (refused once when `codex-refuse` is there), and
//!   at `turn/start` (written with its thread to `codex-turns.jsonl`)
//!   "pong" with a token count, held while `codex-hold` is there; with
//!   `limit` (taken once) the turn ends at a usage limit, with
//!   `limit-after-item` (taken once) the same after its message. With
//!   `die-init` (taken once, by a process that is not refused) it ends at
//!   `initialize`. At the end of its stdin it writes `eof`, and waits while
//!   `exit-hold` is there (the engine ends it after its stop wait).
//! - `plain`: a plain ACP agent (no flavor): a new session at `session/new`,
//!   `session/resume` (refused once when `acp-refuse` is there), and at
//!   `session/prompt` (written with its session to `acp-prompts.jsonl`)
//!   "ok", held while `acp-hold` is there.
//!
//! A hold ends after five minutes at the latest. A process that a test
//! leaves held when it kills its engine (`EngineWorld::restart(false)`)
//! stays silent, so the engine of before writes nothing more; it ends with
//! the test. The files are in the folder `bin` of the world.
#![allow(dead_code)]

use std::path::PathBuf;
use std::time::{Duration, Instant};

use pitwall_protocol::ids::new_id;
use pitwall_protocol::pb;
use pitwall_protocol::pb::agent_event::Body as EventBody;
use pitwall_protocol::pb::command::Body;
use pitwall_protocol::pb::command_result::Result as Outcome;
use pitwall_store::ChatRow;
use pitwall_store::chats::{ChatAgents, ChatSessionRow, TurnAgent};
use serde_json::{Value, json};

use super::common::codex_world::{CodexWorld, notices, turn_completed};
use super::common::engine_world::{EngineWorld, PATIENCE};
use super::common::write;

const CLAUDE: &str = r#"#!/usr/bin/env python3
import json, os, sys, time, uuid
BIN = "BIN_FOLDER"
def at(name):
    return os.path.join(BIN, name)
def emit(frame):
    sys.stdout.write(json.dumps(frame) + "\n")
    sys.stdout.flush()
argv = sys.argv[1:]
if argv[:1] == ["--warm"]:
    sys.exit(0)
if "-p" in argv:
    sys.stdin.readline()
    emit({"type": "result", "subtype": "success", "result": ""})
    sys.exit(0)
with open(at("claude-starts.jsonl"), "a") as out:
    out.write(json.dumps({"argv": argv, "pid": os.getpid()}) + "\n")
session = argv[argv.index("--resume") + 1] if "--resume" in argv else str(uuid.uuid4())
turns = 0
for line in sys.stdin:
    got = json.loads(line)
    if got.get("type") == "control_request":
        emit({"type": "control_response", "response": {"subtype": "success", "request_id": got["request_id"], "response": {"commands": []}}})
    elif got.get("type") == "user":
        turns += 1
        with open(at("prompts.jsonl"), "a") as out:
            out.write(json.dumps({"session": session, "message": got.get("message")}) + "\n")
        emit({"type": "system", "subtype": "init", "session_id": session, "claude_code_version": "2.1.322", "model": "script", "slash_commands": []})
        deadline = time.time() + 300
        while os.path.exists(at("claude-hold")) and time.time() < deadline:
            time.sleep(0.02)
        message = "msg_%d_%d" % (os.getpid(), turns)
        usage = {"input_tokens": 3, "output_tokens": 2}
        model_usage = {"script": {"inputTokens": 3, "outputTokens": 2, "cacheReadInputTokens": 0, "cacheCreationInputTokens": 0, "costUSD": 0.0, "contextWindow": 1000}}
        emit({"type": "assistant", "uuid": str(uuid.uuid4()), "session_id": session, "message": {"id": message, "model": "script", "content": [{"type": "text", "text": "ready"}], "usage": usage}})
        emit({"type": "result", "subtype": "success", "is_error": False, "duration_ms": 5, "num_turns": 1, "session_id": session, "usage": usage, "modelUsage": model_usage})
"#;

const CODEX: &str = r#"#!/usr/bin/env python3
import json, os, sys, time, uuid
here = os.path.dirname(os.path.abspath(__file__))
def at(name):
    return os.path.join(here, name)
def emit(frame):
    sys.stdout.write(json.dumps(frame) + "\n")
    sys.stdout.flush()
thread = ""
turns = 0
def hub():
    emit({"method": "mcpServer/startupStatus/updated", "params": {"threadId": thread, "name": "pitwall", "status": "ready"}})
for line in sys.stdin:
    with open(at("received.jsonl"), "a") as f:
        f.write(line)
    got = json.loads(line)
    method, id_ = got.get("method"), got.get("id")
    if method == "initialize":
        if not os.path.exists(at("codex-refuse")):
            try:
                os.rename(at("die-init"), at("died-init"))
                sys.exit(4)
            except OSError:
                pass
        emit({"id": id_, "result": {"userAgent": "stand-in"}})
    elif method == "thread/start":
        thread = str(uuid.uuid4())
        emit({"id": id_, "result": {"thread": {"id": thread, "cliVersion": "0.153.4"}, "model": "gpt-5.6", "approvalPolicy": "on-request"}})
        hub()
    elif method == "thread/resume":
        if os.path.exists(at("codex-refuse")):
            os.remove(at("codex-refuse"))
            emit({"id": id_, "error": {"code": -32600, "message": "no rollout found for thread id"}})
            continue
        thread = got["params"]["threadId"]
        emit({"id": id_, "result": {"thread": {"id": thread, "cliVersion": "0.153.4"}, "model": "gpt-5.6", "approvalPolicy": "on-request"}})
        hub()
    elif method == "turn/start":
        turns += 1
        turn = "turn-%d-%d" % (os.getpid(), turns)
        with open(at("codex-turns.jsonl"), "a") as f:
            f.write(json.dumps({"thread": thread, "params": got["params"]}) + "\n")
        emit({"id": id_, "result": {"turn": {"id": turn, "status": "inProgress"}}})
        emit({"method": "turn/started", "params": {"threadId": thread, "turn": {"id": turn}}})
        deadline = time.time() + 300
        while os.path.exists(at("codex-hold")) and time.time() < deadline:
            time.sleep(0.02)
        error = {"message": "You've hit your usage limit.", "codexErrorInfo": "usageLimitExceeded"}
        if os.path.exists(at("limit")):
            os.remove(at("limit"))
            emit({"method": "turn/completed", "params": {"threadId": thread, "turn": {"id": turn, "status": "failed", "error": error}}})
            continue
        emit({"method": "item/completed", "params": {"threadId": thread, "turnId": turn, "item": {"type": "agentMessage", "id": "msg-%d-%d" % (os.getpid(), turns), "text": "pong"}}})
        if os.path.exists(at("limit-after-item")):
            os.remove(at("limit-after-item"))
            emit({"method": "turn/completed", "params": {"threadId": thread, "turn": {"id": turn, "status": "failed", "error": error}}})
            continue
        count = {"totalTokens": 7, "inputTokens": 5, "cachedInputTokens": 0, "cacheWriteInputTokens": 0, "outputTokens": 2, "reasoningOutputTokens": 0}
        emit({"method": "thread/tokenUsage/updated", "params": {"threadId": thread, "turnId": turn, "tokenUsage": {"total": count, "last": count, "modelContextWindow": 258400}}})
        emit({"method": "turn/completed", "params": {"threadId": thread, "turn": {"id": turn, "status": "completed", "durationMs": 5}}})
    elif method == "turn/interrupt":
        emit({"id": id_, "result": {}})
    elif method is not None and id_ is not None:
        emit({"id": id_, "error": {"code": -32601, "message": "not in this stand-in"}})
with open(at("eof"), "w") as f:
    f.write("1")
deadline = time.time() + 300
while os.path.exists(at("exit-hold")) and time.time() < deadline:
    time.sleep(0.02)
"#;

const ACP: &str = r#"#!/usr/bin/env python3
import json, os, sys, time, uuid
BIN = "BIN_FOLDER"
def at(name):
    return os.path.join(BIN, name)
def emit(frame):
    frame["jsonrpc"] = "2.0"
    sys.stdout.write(json.dumps(frame) + "\n")
    sys.stdout.flush()
if sys.argv[1:2] == ["--version"]:
    print("0.1.0")
    sys.exit(0)
with open(at("acp-starts.jsonl"), "a") as out:
    out.write(json.dumps({"argv": sys.argv[1:], "pid": os.getpid()}) + "\n")
session = ""
turns = 0
for line in sys.stdin:
    with open(at("acp-received.jsonl"), "a") as f:
        f.write(line)
    got = json.loads(line)
    method, id_ = got.get("method"), got.get("id")
    if method == "initialize":
        emit({"id": id_, "result": {"protocolVersion": 1, "agentCapabilities": {"loadSession": False, "promptCapabilities": {"image": False}, "sessionCapabilities": {"resume": {}}}}})
    elif method == "session/new":
        session = "ses-" + str(uuid.uuid4())
        emit({"id": id_, "result": {"sessionId": session}})
    elif method == "session/resume":
        if os.path.exists(at("acp-refuse")):
            os.remove(at("acp-refuse"))
            emit({"id": id_, "error": {"code": -32602, "message": "no such session"}})
            continue
        session = got["params"]["sessionId"]
        emit({"id": id_, "result": {}})
    elif method == "session/prompt":
        turns += 1
        with open(at("acp-prompts.jsonl"), "a") as out:
            out.write(json.dumps({"session": session, "prompt": got["params"]["prompt"]}) + "\n")
        deadline = time.time() + 300
        while os.path.exists(at("acp-hold")) and time.time() < deadline:
            time.sleep(0.02)
        emit({"method": "session/update", "params": {"sessionId": session, "update": {"sessionUpdate": "agent_message_chunk", "messageId": "m-%d-%d" % (os.getpid(), turns), "content": {"type": "text", "text": "ok"}}}})
        emit({"id": id_, "result": {"stopReason": "end_turn"}})
    elif method is not None and id_ is not None:
        emit({"id": id_, "error": {"code": -32601, "message": "not in this stand-in"}})
"#;

/// The agent ID and the name of the plain ACP agent.
pub const PLAIN: &str = "plain";

pub struct SwapWorld {
    pub c: CodexWorld,
}

impl SwapWorld {
    pub async fn new() -> SwapWorld {
        SwapWorld::on(EngineWorld::new("exit 1").await).await
    }

    /// The world on the engine `w`.
    pub async fn on(w: EngineWorld) -> SwapWorld {
        let c = CodexWorld::new_on(w, "text", &["--hub-ready", "--only-hub"]).await;
        let world = SwapWorld { c };
        world.programs().await;
        let entry = pb::Agent {
            agent_id: PLAIN.to_string(),
            kind: pb::AgentKind::Acp as i32,
            name: "Plain".to_string(),
            command: vec!["plain-acp".to_string()],
            ..Default::default()
        };
        let upsert = Body::UpsertAgent(pb::UpsertAgent { agent: Some(entry) });
        assert!(matches!(world.c.run(upsert).await, Ok(Outcome::Agent(_))));
        world
    }

    /// The three stand-ins and the settings that name them.
    async fn programs(&self) {
        let bin = &self.c.bin;
        let claude = bin.join("claude");
        let acp = bin.join("plain-acp");
        write(&claude, &CLAUDE.replace("BIN_FOLDER", &bin.to_string_lossy()));
        write(&acp, &ACP.replace("BIN_FOLDER", &bin.to_string_lossy()));
        write(&bin.join("stand_in.py"), CODEX);
        for program in [&claude, &acp] {
            std::fs::set_permissions(program, std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("mode");
        }
        self.c.set("mode", "e1402");
        write(
            &self.c.w.top.join("root/state/settings.json"),
            &json!({ "agent_paths": { "codex": bin.join("codex"), PLAIN: acp }, "claude_path": claude }).to_string(),
        );
        // A new program can take long to start the first time on a loaded host.
        let (claude, acp) = (claude.clone(), acp.clone());
        tokio::task::spawn_blocking(move || {
            for (program, flag) in [(claude, "--warm"), (acp, "--version")] {
                let warm = std::process::Command::new(&program).arg(flag).output();
                assert!(warm.is_ok_and(|out| out.status.success()), "{} runs", program.display());
            }
        })
        .await
        .expect("the warm-up");
    }

    pub async fn chat(&self, agent: &str) -> pb::Chat {
        self.c.chat_of(agent, "").await.expect("create_chat")
    }

    /// `update_chat` with these fields.
    pub async fn update(&self, update: pb::UpdateChat) -> Result<pb::Chat, pb::Error> {
        match self.c.run(Body::UpdateChat(update)).await? {
            Outcome::Chat(chat) => Ok(chat),
            other => panic!("update_chat: {other:?}"),
        }
    }

    /// `update_chat` with `agent`, and the model of the new agent.
    pub async fn change(&self, chat_id: &str, agent: &str, model: Option<&str>) -> Result<pb::Chat, pb::Error> {
        self.update(pb::UpdateChat {
            chat_id: chat_id.to_string(),
            agent: Some(agent.to_string()),
            model: model.map(str::to_string),
            ..Default::default()
        })
        .await
    }

    /// Sends a prompt of these text blocks.
    pub async fn send(&self, chat_id: &str, texts: &[&str]) -> String {
        let prompt_id = new_id();
        let send = Body::SendPrompt(pb::SendPrompt {
            chat_id: chat_id.to_string(),
            prompt_id: prompt_id.clone(),
            blocks: texts.iter().map(|text| text_block(text)).collect(),
        });
        assert!(matches!(self.c.run(send).await, Ok(Outcome::Prompt(_))));
        prompt_id
    }

    /// Sends one prompt and waits for the end of its turn: the `count`th.
    pub async fn turn(&self, chat_id: &str, text: &str, count: usize) -> Vec<pb::AgentEvent> {
        self.send(chat_id, &[text]).await;
        self.c.turns(chat_id, count).await
    }

    /// A file of the stand-ins is there, or not.
    pub fn flag(&self, name: &str, on: bool) {
        match on {
            true => write(&self.c.bin.join(name), "1"),
            false => {
                let _ = std::fs::remove_file(self.c.bin.join(name));
            }
        }
    }

    fn lines(&self, name: &str) -> Vec<Value> {
        std::fs::read_to_string(self.c.bin.join(name))
            .unwrap_or_default()
            .lines()
            .map(|line| serde_json::from_str(line).expect("JSON"))
            .collect()
    }

    /// The user frames that reached Claude, each with its session.
    pub fn claude_prompts(&self) -> Vec<Value> {
        self.lines("prompts.jsonl")
    }

    pub fn claude_starts(&self) -> Vec<Value> {
        self.lines("claude-starts.jsonl")
    }

    /// The `turn/start` of Codex, each with its thread.
    pub fn codex_turns(&self) -> Vec<Value> {
        self.lines("codex-turns.jsonl")
    }

    /// The lines that Codex read.
    pub fn codex_received(&self) -> Vec<Value> {
        self.lines("received.jsonl")
    }

    /// The `session/prompt` of the ACP agent, each with its session.
    pub fn acp_prompts(&self) -> Vec<Value> {
        self.lines("acp-prompts.jsonl")
    }

    pub fn acp_received(&self) -> Vec<Value> {
        self.lines("acp-received.jsonl")
    }

    pub fn row(&self, chat_id: &str) -> ChatRow {
        self.c.w.store.lock().expect("lock").chat(chat_id).expect("read").expect("the chat")
    }

    pub fn row_of_newest_turn(&self, chat_id: &str) -> pitwall_store::ChatTurnRow {
        let store = self.c.w.store.lock().expect("lock");
        store.newest_chat_turn(chat_id).expect("read").expect("a row")
    }

    pub fn agents(&self, chat_id: &str) -> ChatAgents {
        self.c.w.store.lock().expect("lock").chat_agents(chat_id).expect("read")
    }

    pub fn sessions(&self, chat_id: &str) -> Vec<ChatSessionRow> {
        self.c.w.store.lock().expect("lock").chat_sessions(chat_id).expect("read")
    }

    pub fn session_of(&self, chat_id: &str, agent: &str) -> Option<ChatSessionRow> {
        self.sessions(chat_id).into_iter().find(|row| row.agent == agent)
    }

    pub fn turn_agents(&self, chat_id: &str) -> Vec<TurnAgent> {
        self.c.w.store.lock().expect("lock").turn_agents(chat_id).expect("read")
    }

    /// The notices of the stored events with the action `agent_changed`.
    pub async fn changed(&self, chat_id: &str) -> Vec<pb::Notice> {
        changed_notices(&self.c.events(chat_id).await)
    }

    /// Waits until the chat has `count` notes `agent`.
    pub async fn agent_notes(&self, chat_id: &str, count: usize) -> Vec<Value> {
        let deadline = Instant::now() + PATIENCE;
        loop {
            let notes = self.c.notes(chat_id, "agent");
            if notes.len() >= count {
                return notes;
            }
            assert!(Instant::now() < deadline, "never: {count} notes agent");
            tokio::time::sleep(Duration::from_millis(25)).await;
        }
    }

    /// Waits until the row of the chat has the agent `agent`.
    pub async fn on_agent(&self, chat_id: &str, agent: &str) {
        let deadline = Instant::now() + PATIENCE;
        while self.row(chat_id).agent != agent {
            assert!(Instant::now() < deadline, "never: the chat on {agent}");
            tokio::time::sleep(Duration::from_millis(25)).await;
        }
    }

    /// Waits until `file` of the stand-ins has `count` lines.
    pub async fn lines_of(&self, name: &str, count: usize) -> Vec<Value> {
        let deadline = Instant::now() + PATIENCE;
        loop {
            let lines = self.lines(name);
            if lines.len() >= count {
                return lines;
            }
            assert!(Instant::now() < deadline, "never: {count} lines in {name}");
            tokio::time::sleep(Duration::from_millis(25)).await;
        }
    }

    /// Adds accounts (kind, name) to the organization, each with its config
    /// folder on this host.
    pub async fn accounts(&self, accounts: &[(&str, &str)]) {
        let mut organization = self.c.w.store.lock().expect("lock").first_organization().expect("read");
        for (kind, name) in accounts {
            organization.accounts.push(pb::AgentAccount {
                account_id: new_id(),
                agent: kind.to_string(),
                name: name.to_string(),
            });
            std::fs::create_dir_all(self.c.w.top.join(format!("home/.{kind}-{name}"))).expect("a config folder");
        }
        self.organization(organization).await;
    }

    pub async fn organization(&self, organization: pb::Organization) {
        let update = Body::UpdateOrganization(pb::UpdateOrganization {
            organization: Some(organization),
        });
        assert!(self.c.run(update).await.is_ok());
    }

    /// The place of the newest record of the journal that `what` takes.
    pub fn place(&self, chat_id: &str, what: impl Fn(pitwall_agent::Source, &Value) -> bool) -> Option<usize> {
        self.c.journal(chat_id).iter().rposition(|(source, line)| what(*source, line))
    }

    /// The handoff files of the workspace.
    pub fn handoff_folder(&self) -> PathBuf {
        self.c.folder().join(".context/handoff")
    }
}

pub fn text_block(text: &str) -> pb::PromptBlock {
    pb::PromptBlock {
        block: Some(pb::prompt_block::Block::Text(text.to_string())),
    }
}

pub fn changed_notices(events: &[pb::AgentEvent]) -> Vec<pb::Notice> {
    notices(events)
        .into_iter()
        .filter(|notice| notice.action == "agent_changed")
        .collect()
}

/// The statuses of the ended turns.
pub fn ended(events: &[pb::AgentEvent]) -> Vec<pb::TurnStatus> {
    events.iter().filter_map(turn_completed).map(|ended| ended.status()).collect()
}

/// The `turn_id` of each `turn_started`, in order.
pub fn turn_ids(events: &[pb::AgentEvent]) -> Vec<String> {
    events
        .iter()
        .filter(|event| matches!(event.body, Some(EventBody::TurnStarted(_))))
        .map(|event| event.turn_id.clone())
        .collect()
}

/// The texts of the first block of a Claude user frame, of a Codex
/// `turn/start` input and of an ACP `session/prompt`.
pub fn claude_texts(prompt: &Value) -> Vec<String> {
    texts_of(&prompt["message"]["content"])
}

pub fn codex_texts(turn: &Value) -> Vec<String> {
    texts_of(&turn["params"]["input"])
}

pub fn acp_texts(prompt: &Value) -> Vec<String> {
    texts_of(&prompt["prompt"])
}

fn texts_of(blocks: &Value) -> Vec<String> {
    blocks
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|block| block["text"].as_str().map(str::to_string))
        .collect()
}
