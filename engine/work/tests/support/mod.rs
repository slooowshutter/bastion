//! Shared by the acceptance tests of part 4 in this crate (CONTRACTS-4.md
//! 21.1, "How the tests reach the code"): a real engine on a temp root,
//! started with `Engine::start_with` (the role `Host` unless the test asks
//! for a Local engine), a FOLDER project with one
//! workspace, chats on a stand-in of `claude`, and commands sent through
//! `Upper::execute_from` with a `Caller` that the test makes.
//!
//! A test file that uses it declares `mod common;` and `mod support;`.
#![allow(dead_code)]

pub mod http;

use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use bastion_core::Paths;
use bastion_net::devices::CLI_DEVICE_ID;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_store::{SharedStore, Store};
use bastion_term::registry::{Caller, HostSubscription, Registry, RegistryOptions, SessionSubscription, Upper};
use bastion_work::engine::{Engine, EngineOptions, EngineRole, Waits, restart_place};
use serde_json::{Value, json};

use crate::common::{tools, write};

/// How long a test waits for something that comes by itself.
pub const PATIENCE: Duration = Duration::from_secs(60);

/// The stand-in of `claude` that replays the D1 fixtures (CONTRACTS-4.md 13.2 rule 11).
pub const REPLAY: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/claude-stream/replay_agent.py");

/// The stdio test server of part 4: one tool `echo` (see `mcp_echo.py`).
pub const MCP_ECHO: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/tests/support/mcp_echo.py");

/// The connection numbers of the callers that a test makes. Far above the
/// numbers of real connections, so they never meet.
static NEXT_CONNECTION: AtomicU64 = AtomicU64::new(1_000_000);

/// A new connection number.
pub fn connection() -> u64 {
    NEXT_CONNECTION.fetch_add(1, Ordering::Relaxed)
}

/// The app of the owner on a Mac of his, over the tailnet: a device ID of
/// its own, not the local socket.
pub fn app() -> Caller {
    Caller {
        device_id: new_id(),
        local: false,
        connection: connection(),
        peer_pid: None,
    }
}

/// The app on the local socket of the engine (a Local engine).
pub fn local_app() -> Caller {
    Caller {
        device_id: new_id(),
        local: true,
        connection: connection(),
        peer_pid: None,
    }
}

/// A device of the device tool: its own device ID, over the tailnet.
pub fn device(device_id: &str) -> Caller {
    Caller {
        device_id: device_id.to_string(),
        local: false,
        connection: connection(),
        peer_pid: None,
    }
}

/// The `bastion` command line on the host: the device `cli` on the local socket.
pub fn cli() -> Caller {
    Caller {
        device_id: CLI_DEVICE_ID.to_string(),
        local: true,
        connection: connection(),
        peer_pid: None,
    }
}

/// One `bastion mcp` process of an agent: the device `cli` on the local
/// socket, with a connection of its own.
pub fn mcp() -> Caller {
    cli()
}

/// Waits of milliseconds and seconds for a test: nothing waits minutes.
pub fn short_waits() -> Waits {
    Waits {
        hub_approval: Duration::from_secs(20),
        run_agent: Duration::from_secs(30),
        device_approval: Duration::from_secs(5),
        device_reply_margin: Duration::from_secs(1),
        mcp_connect: Duration::from_secs(10),
        mcp_call: Duration::from_secs(10),
        mcp_retry_first: Duration::from_millis(100),
        mcp_retry_max: Duration::from_millis(800),
        oauth_login: Duration::from_secs(30),
    }
}

pub struct P4World {
    _dir: tempfile::TempDir,
    /// A folder with a random name.
    pub top: PathBuf,
    pub store: SharedStore,
    pub engine: Engine,
    pub registry: Registry,
    pub waits: Waits,
    /// `Host` unless the test made a Local engine (`P4World::local`).
    pub role: EngineRole,
}

impl P4World {
    /// An engine with `short_waits`, whose `claude` replays the fixture `text`.
    pub async fn new() -> P4World {
        P4World::with_waits(short_waits()).await
    }

    /// An engine with these waits, whose `claude` replays the fixture `text`.
    pub async fn with_waits(waits: Waits) -> P4World {
        P4World::with_role(waits, EngineRole::Host).await
    }

    /// A Local engine (`bastiond --role local`) with `short_waits`.
    pub async fn local() -> P4World {
        P4World::with_role(short_waits(), EngineRole::Local).await
    }

    /// An engine of this role with these waits, whose `claude` replays the fixture `text`.
    pub async fn with_role(waits: Waits, role: EngineRole) -> P4World {
        P4World::build(waits, role, |_| {}).await
    }

    /// As `with_role`; `before_start` gets the registry before the engine
    /// starts on it (the first `set_upper` counts: a test can put its own
    /// upper engine in front of the engine there).
    pub async fn build(waits: Waits, role: EngineRole, before_start: impl FnOnce(&Registry)) -> P4World {
        let dir = tempfile::Builder::new().prefix("pw-p4-").tempdir_in("/tmp").expect("temp dir");
        let top = std::fs::canonicalize(dir.path())
            .expect("resolve")
            .join(format!("r{}", new_id().replace('-', "")));
        for folder in ["root/state", "home/Code"] {
            std::fs::create_dir_all(top.join(folder)).expect("folder");
        }
        let store: SharedStore = Arc::new(Mutex::new(
            Store::open(&Paths::new(top.join("root")).store(), 1_000).expect("store"),
        ));
        write(
            &top.join("root/state/settings.json"),
            &json!({ "claude_path": top.join("claude") }).to_string(),
        );
        let (engine, registry) = P4World::start(&top, &store, &waits, role, before_start).await;
        let world = P4World {
            _dir: dir,
            top,
            store,
            engine,
            registry,
            waits,
            role,
        };
        world.replay("text", "--loop");
        world
    }

    async fn start(
        top: &Path,
        store: &SharedStore,
        waits: &Waits,
        role: EngineRole,
        before_start: impl FnOnce(&Registry),
    ) -> (Engine, Registry) {
        let paths = Paths::new(top.join("root"));
        let home = top.join("home");
        let mut options = RegistryOptions::new(paths.clone());
        options.shell = vec!["/bin/sh".into()];
        options.session.step_wait = Duration::from_millis(300);
        options.store = Some(store.clone());
        options.restart_place = Some(restart_place(store.clone(), paths.clone(), home.clone()));
        let registry = Registry::load(options).await.expect("the registry");
        before_start(&registry);
        let engine = Engine::start_with(
            EngineOptions {
                paths,
                store: store.clone(),
                registry: registry.clone(),
                tools: Ok(tools(top, "exit 1")),
                home,
                documents_synced: false,
                desktop_synced: false,
            },
            waits.clone(),
            role,
        )
        .await
        .expect("the engine");
        (engine, registry)
    }

    /// The planned stop, and a second engine on the same root and store.
    pub async fn restart(&mut self) {
        self.restart_with(|_| {}).await;
    }

    /// As `restart`; `before_start` gets the new registry before the engine
    /// starts on it (as in `build`).
    pub async fn restart_with(&mut self, before_start: impl FnOnce(&Registry)) {
        self.stop().await;
        let (engine, registry) = P4World::start(&self.top, &self.store, &self.waits, self.role, before_start).await;
        self.engine = engine;
        self.registry = registry;
    }

    pub async fn stop(&self) {
        self.engine.stop_agents().await;
        self.registry.shutdown().await;
    }

    pub fn root(&self) -> PathBuf {
        self.top.join("root")
    }

    pub fn paths(&self) -> Paths {
        Paths::new(self.root())
    }

    /// From the next start of a process on, `claude` is this script. macOS
    /// scans a new program at its first run, for up to 15 seconds on a busy
    /// Mac (measured on 22 Dec). That run is here, where nothing waits for
    /// it: with `--warm` the script ends at its second line.
    pub fn claude(&self, script: &str) {
        let path = self.top.join("claude");
        let (first, rest) = script.split_once('\n').expect("a first line");
        let warm = match first.contains("python") {
            true => "import sys\nif sys.argv[1:] == ['--warm']: sys.exit()",
            false => "[ \"$1\" = --warm ] && exit",
        };
        write(&path, &format!("{first}\n{warm}\n{rest}"));
        std::fs::set_permissions(&path, std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("mode");
        let ran = std::process::Command::new(&path).arg("--warm").status();
        assert!(ran.is_ok_and(|status| status.success()), "the stand-in of claude runs");
    }

    /// `claude` replays a D1 fixture. It writes how it was started (its
    /// arguments and environment) into `argv.jsonl`.
    pub fn replay(&self, fixture: &str, flags: &str) {
        self.claude(&format!(
            "#!/bin/sh\nBASTION_FAKE_ARGV='{top}/argv.jsonl' exec python3 '{REPLAY}' --fixture {fixture} {flags} \"$@\"\n",
            top = self.top.display()
        ));
    }

    /// How the processes of `claude` were started, oldest first.
    pub fn starts(&self) -> Vec<Value> {
        std::fs::read_to_string(self.top.join("argv.jsonl"))
            .unwrap_or_default()
            .lines()
            .map(|line| serde_json::from_str(line).expect("JSON"))
            .collect()
    }

    /// Runs one command as `caller`, through `Upper::execute_from`.
    pub async fn exec(&self, caller: &Caller, body: Body) -> Result<Outcome, pb::Error> {
        self.exec_with(caller, &new_id(), body).await
    }

    pub async fn exec_with(&self, caller: &Caller, command_id: &str, body: Body) -> Result<Outcome, pb::Error> {
        let command = pb::Command {
            command_id: command_id.to_string(),
            body: Some(body),
        };
        match self.engine.execute_from(command, caller).await.result.expect("a result") {
            Outcome::Error(error) => Err(error),
            outcome => Ok(outcome),
        }
    }

    /// Runs one command as the app of the owner.
    pub async fn run(&self, body: Body) -> Result<Outcome, pb::Error> {
        self.exec(&app(), body).await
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

    /// The error of a command that must be refused.
    pub async fn refused(&self, caller: &Caller, body: Body) -> pb::Error {
        self.exec(caller, body).await.expect_err("the command is refused")
    }

    pub fn stored<T>(&self, call: impl FnOnce(&Store) -> bastion_store::Result<T>) -> T {
        call(&self.store.lock().expect("lock")).expect("the store")
    }

    /// The first organization of the store ("Personal").
    pub fn organization(&self) -> String {
        self.stored(|s| s.first_organization_id())
    }

    /// The one workspace of a new project of kind FOLDER (no git, so a turn
    /// is fast), in the first organization.
    pub async fn workspace(&self, name: &str) -> pb::Workspace {
        let main = self.top.join("home/Code").join(name);
        write(&main.join("notes.txt"), "plain\n");
        let project = self.open(&main).await;
        assert_eq!(project.kind, pb::ProjectKind::Folder as i32);
        let mut workspaces = self.stored(|s| s.workspaces_of(&project.project_id));
        workspaces.remove(0)
    }

    async fn open(&self, main: &Path) -> pb::Project {
        let open = Body::OpenProject(pb::OpenProject {
            folder_token: self.token(main).await,
            organization_id: String::new(),
        });
        match self.run(open).await {
            Ok(Outcome::Project(project)) => project,
            other => panic!("open_project: {other:?}"),
        }
    }

    /// The folder token of a path, as the app finds it.
    async fn token(&self, path: &Path) -> String {
        let list = |token: String| Body::ListFolder(pb::ListFolder { folder_token: token });
        let folder = |outcome| match outcome {
            Ok(Outcome::Folder(folder)) => folder,
            other => panic!("not a folder list: {other:?}"),
        };
        let mut here: pb::FolderList = folder(self.run(list(String::new())).await);
        while !here.parent_token.is_empty() {
            here = folder(self.run(list(here.parent_token.clone())).await);
        }
        for part in path.components() {
            let std::path::Component::Normal(name) = part else { continue };
            let name = name.to_string_lossy();
            let entry = here
                .entries
                .iter()
                .find(|e| e.name == name)
                .unwrap_or_else(|| panic!("no folder {name}"))
                .clone();
            here = folder(self.run(list(entry.folder_token)).await);
        }
        here.folder_token
    }

    /// A new chat of `claude` in the workspace.
    pub async fn chat(&self, workspace_id: &str) -> pb::Chat {
        self.chat_with_model(workspace_id, "").await
    }

    pub async fn chat_with_model(&self, workspace_id: &str, model: &str) -> pb::Chat {
        let create = Body::CreateChat(pb::CreateChat {
            workspace_id: workspace_id.to_string(),
            account: String::new(),
            model: model.to_string(),
            effort: String::new(),
            agent: String::new(),
        });
        match self.run(create).await {
            Ok(Outcome::Chat(chat)) => chat,
            other => panic!("create_chat: {other:?}"),
        }
    }

    /// Sends a prompt of one text and returns its ID.
    pub async fn send(&self, chat_id: &str, prompt: &str) -> String {
        let prompt_id = new_id();
        let send = Body::SendPrompt(pb::SendPrompt {
            steer: false,
            chat_id: chat_id.to_string(),
            prompt_id: prompt_id.clone(),
            blocks: vec![pb::PromptBlock {
                block: Some(pb::prompt_block::Block::Text(prompt.to_string())),
            }],
        });
        match self.run(send).await {
            Ok(Outcome::Prompt(_)) => prompt_id,
            other => panic!("send_prompt: {other:?}"),
        }
    }

    /// The chat as the engine sees it now.
    pub async fn read_chat(&self, chat_id: &str) -> pb::Chat {
        let subscription = self.session(chat_id).await;
        match subscription.reset {
            Some((_, reset)) => reset.chat.expect("a chat"),
            None => panic!("a session subscription with no position gets a reset"),
        }
    }

    /// Waits until the chat is in `state`.
    pub async fn wait_state(&self, chat_id: &str, state: pb::SessionState) -> pb::Chat {
        let deadline = Instant::now() + PATIENCE;
        loop {
            let chat = self.read_chat(chat_id).await;
            if chat.state == state as i32 {
                return chat;
            }
            assert!(Instant::now() < deadline, "the chat never got to {state:?}: {chat:?}");
            tokio::time::sleep(Duration::from_millis(30)).await;
        }
    }

    /// Subscribes to the `session:` stream of a chat with no position.
    pub async fn session(&self, chat_id: &str) -> SessionSubscription {
        match self.engine.watch_session(chat_id.to_string(), None, false).await {
            Ok(subscription) => subscription,
            Err(error) => panic!("watch_session: {error}"),
        }
    }

    /// Every stored event of a chat, oldest first.
    pub async fn events(&self, chat_id: &str) -> Vec<pb::AgentEvent> {
        let mut subscription = self.session(chat_id).await;
        let mut events = Vec::new();
        while let Some(event) = subscription.replay.recv().await {
            events.push(event.expect("a stored event"));
        }
        events
    }

    /// Subscribes to the `host` stream, as a client does.
    pub fn host(&self) -> HostSubscription {
        self.registry.subscribe_host()
    }

    /// A JSON-RPC message of the agent, as `bastion mcp` carries it.
    pub fn hub_call(chat_id: &str, message: &Value) -> Body {
        Body::HubCall(pb::HubCall {
            chat_id: chat_id.to_string(),
            message: message.to_string(),
        })
    }

    /// Sends one JSON-RPC message of the agent of `chat_id` on the `bastion
    /// mcp` connection `caller`, and gives its reply: `None` for an empty one.
    pub async fn hub(&self, caller: &Caller, chat_id: &str, message: &Value) -> Option<Value> {
        match self.exec(caller, P4World::hub_call(chat_id, message)).await {
            Ok(Outcome::HubReply(reply)) if reply.reply.is_empty() => None,
            Ok(Outcome::HubReply(reply)) => Some(serde_json::from_str(&reply.reply).expect("a JSON reply")),
            other => panic!("hub_call: {other:?}"),
        }
    }

    /// Adds a stdio server that runs `mcp_echo.py` with these extra
    /// arguments, and with `env_names`.
    pub fn echo_server(name: &str, env_names: &[&str], args: &[&str]) -> pb::McpServer {
        let mut command = vec!["python3".to_string(), MCP_ECHO.to_string()];
        command.extend(args.iter().map(|arg| arg.to_string()));
        pb::McpServer {
            server_id: new_id(),
            name: name.to_string(),
            transport: pb::McpTransport::Stdio as i32,
            command,
            env_names: env_names.iter().map(|name| name.to_string()).collect(),
            url: String::new(),
            auth: pb::McpAuth::None as i32,
            header_name: String::new(),
            enabled: true,
            ..Default::default()
        }
    }

    /// `upsert_mcp_server` as the app.
    pub async fn upsert_server(&self, server: pb::McpServer) -> pb::McpServer {
        match self.run(Body::UpsertMcpServer(pb::UpsertMcpServer { server: Some(server) })).await {
            Ok(Outcome::McpServer(server)) => server,
            other => panic!("upsert_mcp_server: {other:?}"),
        }
    }

    /// Waits until a server of the snapshot (as `mcp_server_upserted`
    /// events and `HostSnapshot.mcp_servers` show it) is in `state`. Reads
    /// the host stream, so it sees what a client sees.
    pub async fn wait_server(&self, server_id: &str, state: pb::McpServerState) -> pb::McpServer {
        let mut host = self.host();
        if let Some(server) = host.snapshot.mcp_servers.iter().find(|s| s.server_id == server_id)
            && server.state == state as i32
        {
            return server.clone();
        }
        let deadline = Instant::now() + PATIENCE;
        loop {
            let left = deadline.saturating_duration_since(Instant::now());
            match tokio::time::timeout(left, host.events.recv()).await {
                Ok(Ok((_, pb::host_event::Event::McpServerUpserted(server))))
                    if server.server_id == server_id && server.state == state as i32 =>
                {
                    return server;
                }
                Ok(Ok(_)) => {}
                Ok(Err(error)) => panic!("the host stream ended: {error}"),
                Err(_) => panic!("the server {server_id} never got to {state:?}"),
            }
        }
    }

    /// `set_tool_state` as the app.
    pub async fn set_tool(&self, organization_id: &str, workspace_id: &str, key: &str, state: pb::ToolState) {
        let set = Body::SetToolState(pb::SetToolState {
            organization_id: organization_id.to_string(),
            workspace_id: workspace_id.to_string(),
            key: key.to_string(),
            state: state as i32,
        });
        match self.run(set).await {
            Ok(Outcome::Done(_)) => {}
            other => panic!("set_tool_state: {other:?}"),
        }
    }

    /// `set_mcp_secret` as the app.
    pub async fn set_secret(&self, server_id: &str, slot: &str, value: &str) {
        let set = Body::SetMcpSecret(pb::SetMcpSecret {
            server_id: server_id.to_string(),
            slot: slot.to_string(),
            value: value.to_string(),
            seen_target: String::new(),
        });
        match self.run(set).await {
            Ok(Outcome::Done(_)) => {}
            other => panic!("set_mcp_secret: {other:?}"),
        }
    }
}

/// A `tools/call` request of the agent.
pub fn tools_call(id: Value, name: &str, arguments: Value) -> Value {
    json!({"jsonrpc": "2.0", "id": id, "method": "tools/call", "params": {"name": name, "arguments": arguments}})
}

/// A `tools/list` request of the agent.
pub fn tools_list(id: Value) -> Value {
    json!({"jsonrpc": "2.0", "id": id, "method": "tools/list"})
}

/// `notifications/cancelled` of the agent for `request_id`.
pub fn cancelled(request_id: Value) -> Value {
    json!({"jsonrpc": "2.0", "method": "notifications/cancelled", "params": {"requestId": request_id, "reason": "user"}})
}

/// The text of the first content block of a tool result, and its `isError`.
pub fn result_text(reply: &Value) -> (String, bool) {
    let result = &reply["result"];
    let text = result["content"][0]["text"].as_str().unwrap_or_default().to_string();
    (text, result["isError"].as_bool().unwrap_or(false))
}
/// A stand-in of `claude`. A `user` line opens a turn that stays open until
/// the file `release` appears next to the script (the turn then completes)
/// or an `interrupt` comes (the turn then ends as interrupted). Every line
/// that it reads goes to `stdin.log`.
pub const HOLD_AGENT: &str = r#"#!/usr/bin/env python3
import json, os, select, sys
top = os.path.dirname(os.path.abspath(__file__))
release = os.path.join(top, "release")
def emit(frame):
    sys.stdout.write(json.dumps(frame) + "\n")
    sys.stdout.flush()
if "-p" in sys.argv:
    sys.stdin.readline()
    emit({"type": "result", "subtype": "success", "result": ""})
    sys.exit(0)
turns = 0
open_turn = False
def finish(subtype, reason):
    global open_turn
    open_turn = False
    message = "msg_%d" % turns
    emit({"type": "assistant", "uuid": "a-%d" % turns, "message": {"id": message, "model": "script", "content": [{"type": "text", "text": "held"}], "usage": {"input_tokens": 1, "output_tokens": 1}}})
    emit({"type": "result", "subtype": subtype, "terminal_reason": reason, "is_error": False, "uuid": "r-%d" % turns, "duration_ms": 5, "num_turns": 1, "modelUsage": {"script": {"inputTokens": 1, "outputTokens": 1, "cacheReadInputTokens": 0, "cacheCreationInputTokens": 0, "costUSD": 0.0, "contextWindow": 1000}}})
buffer = b""
while True:
    if open_turn and os.path.exists(release):
        os.remove(release)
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
            message = "msg_%d" % turns
            emit({"type": "system", "subtype": "init", "session_id": "5c7e2f0a-1111-4222-8333-444455556666", "claude_code_version": "0.0.1", "model": "script"})
            emit({"type": "stream_event", "event": {"type": "message_start", "message": {"id": message}}})
            emit({"type": "stream_event", "event": {"type": "content_block_start", "index": 0, "content_block": {"type": "text", "text": ""}}})
            emit({"type": "stream_event", "event": {"type": "content_block_delta", "index": 0, "delta": {"type": "text_delta", "text": "held"}}})
"#;

/// The lines that the stand-in of `claude` read, as JSON.
pub fn stdin_log(w: &P4World) -> Vec<Value> {
    std::fs::read_to_string(w.top.join("stdin.log"))
        .unwrap_or_default()
        .lines()
        .map(|line| serde_json::from_str(line).expect("JSON"))
        .collect()
}

/// Waits until the stand-in of `claude` read the `user` line of the prompt.
pub async fn in_turn(w: &P4World) {
    let deadline = Instant::now() + PATIENCE;
    while !stdin_log(w).iter().any(|line| line["type"] == "user") {
        assert!(Instant::now() < deadline, "the agent never got the prompt");
        tokio::time::sleep(Duration::from_millis(25)).await;
    }
}

impl P4World {
    /// A chat of `HOLD_AGENT` in a new FOLDER workspace, in a turn that
    /// stays open: `release` ends it. Gives the workspace and the chat ID.
    pub async fn held_chat(&self, name: &str) -> (pb::Workspace, String) {
        self.claude(HOLD_AGENT);
        let workspace = self.workspace(name).await;
        let chat_id = self.chat(&workspace.workspace_id).await.chat_id;
        self.send(&chat_id, "hold the turn").await;
        in_turn(self).await;
        (workspace, chat_id)
    }

    /// The agent of a held chat ends its turn by itself.
    pub fn release(&self) {
        write(&self.top.join("release"), "");
    }
}

/// Every line of the log of the engine (`tracing`) in this test process,
/// from the first call on. Each line holds the message and every field, of
/// events and of spans.
pub fn log_capture() -> &'static Mutex<String> {
    static LOG: std::sync::OnceLock<&'static Mutex<String>> = std::sync::OnceLock::new();
    LOG.get_or_init(|| {
        let log: &'static Mutex<String> = Box::leak(Box::new(Mutex::new(String::new())));
        // Another subscriber of this process (none in these tests) would keep its place.
        let _ = tracing::subscriber::set_global_default(Capture { log });
        log
    })
}

/// The text of the log so far.
pub fn log_text() -> String {
    log_capture().lock().expect("lock").clone()
}

struct Capture {
    log: &'static Mutex<String>,
}

struct Line(String);

impl tracing::field::Visit for Line {
    fn record_debug(&mut self, field: &tracing::field::Field, value: &dyn std::fmt::Debug) {
        self.0.push_str(&format!(" {}={:?}", field.name(), value));
    }
}

impl Capture {
    fn push(&self, line: Line) {
        let mut log = self.log.lock().expect("lock");
        log.push_str(&line.0);
        log.push('\n');
    }
}

impl tracing::Subscriber for Capture {
    fn enabled(&self, _metadata: &tracing::Metadata<'_>) -> bool {
        true
    }

    fn new_span(&self, span: &tracing::span::Attributes<'_>) -> tracing::span::Id {
        let mut line = Line(format!("span {}", span.metadata().name()));
        span.record(&mut line);
        self.push(line);
        tracing::span::Id::from_u64(NEXT_CONNECTION.fetch_add(1, Ordering::Relaxed))
    }

    fn record(&self, _span: &tracing::span::Id, values: &tracing::span::Record<'_>) {
        let mut line = Line("record".to_string());
        values.record(&mut line);
        self.push(line);
    }

    fn record_follows_from(&self, _span: &tracing::span::Id, _follows: &tracing::span::Id) {}

    fn event(&self, event: &tracing::Event<'_>) {
        let mut line = Line(format!("{} {}", event.metadata().level(), event.metadata().target()));
        event.record(&mut line);
        self.push(line);
    }

    fn enter(&self, _span: &tracing::span::Id) {}

    fn exit(&self, _span: &tracing::span::Id) {}
}
