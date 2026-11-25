//! Card E1203: what the approval mode gives a Codex and an OpenCode chat
//! (CONTRACTS-12.md 9.6), through a real engine: in `AUTO` Codex gets
//! `approvalPolicy` `"never"` and keeps the owner's own servers, and
//! OpenCode gets no forced `ask`, keeps the owner's servers, and keeps
//! each tool that is off denied, with the wildcard check of CONTRACTS-5.md
//! 7.1 on those `deny` rules. A change of the mode restarts a live process
//! of each kind: an idle one at once, one in a turn at its end.
//!
//! No real agent runs: `codex` is the wrapper of `CodexWorld` with its
//! stand-in, and `opencode` the wrapper below with a small ACP stand-in.

mod common;

use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::sync::OnceLock;
use std::time::{Duration, Instant};

use common::codex_world::{CodexWorld, notices};
use common::write;
use pitwall_agent::Source;
use pitwall_protocol::pb;
use pitwall_protocol::pb::agent_inventory_action::Action;
use pitwall_protocol::pb::command::Body;
use pitwall_protocol::pb::command_result::Result as Outcome;
use serde_json::{Value, json};

/// The notice of CONTRACTS-4.md 10.6.
const CHANGED: &str = "The tools changed. They count from the next prompt.";

/// The line of CONTRACTS-5.md 5.8 rule 6 (`ASK` only).
const CODEX_SERVERS_OFF: &str = "Your own MCP servers, apps and plugins of Codex are off in a Bastion chat. The tools of Bastion are on.";

/// The line of CONTRACTS-5.md 7.1 (`ASK` only).
const OPENCODE_SERVERS_OFF: &str = "Your own MCP servers of OpenCode are off in a Bastion chat. The tools of Bastion are on.";

const PATIENCE: Duration = Duration::from_secs(60);

async fn set_mode(c: &CodexWorld, agent: &str, mode: pb::ApprovalMode) {
    let set = Body::SetApprovalMode(pb::SetApprovalMode {
        agent: agent.to_string(),
        mode: mode as i32,
    });
    assert!(matches!(c.run(set).await, Ok(Outcome::ApprovalModes(_))), "set_approval_mode");
}

/// `server_off` of CONTRACTS-12.md 9.3 for the server `server` of the
/// agent `agent`, as the app sends it from the workspace of the world.
async fn server_off(c: &CodexWorld, agent: &str, server: &str) {
    let action = Body::AgentInventoryAction(pb::AgentInventoryAction {
        agent: agent.to_string(),
        workspace_id: c.workspace.workspace_id.clone(),
        action: Some(Action::ServerOff(server.to_string())),
        ..Default::default()
    });
    match c.run(action).await {
        Ok(Outcome::AgentInventory(inventory)) => {
            let row = inventory.servers.iter().find(|row| row.name == server).expect("the row");
            assert!(row.off, "{row:?}");
        }
        other => panic!("server_off {server}: {other:?}"),
    }
}

async fn set_tool(c: &CodexWorld, key: &str, state: pb::ToolState) {
    let set = Body::SetToolState(pb::SetToolState {
        organization_id: c.project.organization_id.clone(),
        workspace_id: String::new(),
        key: key.into(),
        state: state as i32,
    });
    assert!(matches!(c.run(set).await, Ok(Outcome::Done(_))), "set_tool_state {key}");
}

/// Waits until `done` holds, checked every 25 ms.
async fn until(what: &str, done: impl Fn() -> bool) {
    let deadline = Instant::now() + PATIENCE;
    while !done() {
        assert!(Instant::now() < deadline, "never: {what}");
        tokio::time::sleep(Duration::from_millis(25)).await;
    }
}

/// The `exit` notes of a chat whose reason is `stopped`.
fn stops(c: &CodexWorld, chat_id: &str) -> usize {
    c.notes(chat_id, "exit").iter().filter(|note| note["reason"] == "stopped").count()
}

/// The texts of the notices of a chat.
async fn notice_texts(c: &CodexWorld, chat_id: &str) -> Vec<String> {
    notices(&c.events(chat_id).await).into_iter().map(|notice| notice.text).collect()
}

/// The `-c` values that turn off a server of the owner.
fn owner_flags(argv: &[String]) -> Vec<String> {
    argv.iter()
        .filter(|arg| arg.starts_with("mcp_servers.") && arg.ends_with(".enabled=false"))
        .cloned()
        .collect()
}

// ------------------------------------------------------------ Codex

/// `AUTO`, the default: `approvalPolicy` `"never"`, no flag that turns off
/// a server of the owner, no line that says so, and a server of the owner
/// that starts is expected: the process goes on and takes the prompt
/// (CONTRACTS-5.md 5.8 rule 5 is for `ASK`).
#[tokio::test(flavor = "multi_thread")]
async fn e1203_codex_auto_never_asks_and_keeps_the_owner_servers() {
    let c = CodexWorld::new("text", &[]).await;
    c.set("mode", "owner-server");
    let chat = c.chat().await;
    c.send(&chat.chat_id, "one").await;
    let events = c.turns(&chat.chat_id, 1).await;
    assert_eq!(
        events
            .iter()
            .find_map(common::codex_world::turn_completed)
            .expect("the end")
            .status(),
        pb::TurnStatus::Completed
    );
    assert_eq!(stops(&c, &chat.chat_id), 0, "the owner's server stopped the process");
    let starts = c.chat_starts();
    assert_eq!(starts.len(), 1);
    let argv = CodexWorld::argv(&starts[0]);
    assert!(owner_flags(&argv).is_empty(), "{argv:?}");
    for kept in ["features.apps=false", "features.plugins=false", "features.multi_agent=false"] {
        assert!(argv.iter().any(|arg| arg == kept), "{kept}: {argv:?}");
    }
    let thread = c.sent_requests(&chat.chat_id, "thread/start");
    assert_eq!(thread.len(), 1);
    assert_eq!(thread[0]["params"]["approvalPolicy"], "never");
    assert!(!notice_texts(&c, &chat.chat_id).await.contains(&CODEX_SERVERS_OFF.to_string()));
    c.w.engine.stop_agents().await;
}

/// `AUTO` turns no server off, so a name that a flag cannot hold (5.8
/// rule 4) is no reason to refuse the start.
#[tokio::test(flavor = "multi_thread")]
async fn e1203_codex_auto_starts_beside_a_name_that_ask_cannot_turn_off() {
    let c = CodexWorld::new("text", &[]).await;
    c.set("mode", "e1203");
    c.set("side-fixture", "config-read");
    let chat = c.chat().await;
    c.send(&chat.chat_id, "one").await;
    c.turns(&chat.chat_id, 1).await;
    assert!(owner_flags(&CodexWorld::argv(&c.chat_starts()[0])).is_empty());
    c.w.engine.stop_agents().await;
}

/// `AUTO` with a server turned off in Bastion (CONTRACTS-12.md 9.4) whose
/// name a flag cannot hold (5.8 rule 4): the start is refused with the
/// notice of that rule, as in `ASK`, and no chat process starts.
#[tokio::test(flavor = "multi_thread")]
async fn e1203_codex_auto_refuses_a_server_off_in_bastion_that_a_flag_cannot_hold() {
    let c = CodexWorld::new("text", &[]).await;
    c.set("side-fixture", "config-read");
    off_in_store(&c, "codex", "a.b");
    let chat = c.chat().await;
    c.send(&chat.chat_id, "one").await;
    let notice = c.notice(&chat.chat_id, "has a name that Bastion cannot turn off").await;
    assert_eq!(
        notice.text,
        "The MCP server a.b of Codex has a name that Bastion cannot turn off. Rename it in the config of Codex."
    );
    assert_eq!(notice.action, "retry");
    assert!(c.chat_starts().is_empty(), "no chat process");
}

/// In `AUTO` too, a server of the owner named `pitwall` refuses the start:
/// it would merge with the hub entry (5.8 rule 2).
#[tokio::test(flavor = "multi_thread")]
async fn e1203_codex_auto_refuses_an_owner_server_named_pitwall() {
    let c = CodexWorld::new("text", &[]).await;
    c.set("side-mode", "pitwall-server");
    let chat = c.chat().await;
    c.send(&chat.chat_id, "one").await;
    let notice = c.notice(&chat.chat_id, "is named pitwall").await;
    assert_eq!(notice.action, "fix_on_host");
    assert!(c.chat_starts().is_empty());
}

/// An idle Codex process started in `AUTO` stops at once when the owner
/// chooses `ASK`; the next one resumes with `"on-request"` and his servers
/// off. A change of another agent's mode does not stop it.
#[tokio::test(flavor = "multi_thread")]
async fn e1203_codex_idle_process_stops_when_the_mode_changes() {
    let c = CodexWorld::new("text", &[]).await;
    c.set("mode", "e1203");
    let chat = c.chat().await;
    c.send(&chat.chat_id, "one").await;
    c.turns(&chat.chat_id, 1).await;
    c.wait_listed(&chat.chat_id, "IDLE", |chat| chat.state() == pb::SessionState::Idle)
        .await;

    set_mode(&c, "opencode", pb::ApprovalMode::Ask).await;
    set_mode(&c, "codex", pb::ApprovalMode::Ask).await;
    c.notice(&chat.chat_id, CHANGED).await;
    until("the idle process stopped", || stops(&c, &chat.chat_id) == 1).await;
    let changed = notice_texts(&c, &chat.chat_id).await.iter().filter(|text| *text == CHANGED).count();
    assert_eq!(changed, 1, "the mode of opencode is not in the digest of a Codex chat");
    assert_eq!(c.chat_starts().len(), 1, "the next prompt starts the next process");

    c.send(&chat.chat_id, "two").await;
    c.turns(&chat.chat_id, 2).await;
    let starts = c.chat_starts();
    assert_eq!(starts.len(), 2);
    assert!(owner_flags(&CodexWorld::argv(&starts[0])).is_empty());
    assert_eq!(
        owner_flags(&CodexWorld::argv(&starts[1])),
        ["mcp_servers.alpha.enabled=false", "mcp_servers.beta-2.enabled=false"]
    );
    assert_eq!(
        c.sent_requests(&chat.chat_id, "thread/start")[0]["params"]["approvalPolicy"],
        "never"
    );
    let resume = c.sent_requests(&chat.chat_id, "thread/resume");
    assert_eq!(resume.len(), 1);
    assert_eq!(resume[0]["params"]["approvalPolicy"], "on-request");
    c.w.engine.stop_agents().await;
}

/// `AUTO` with a server turned off in Bastion (CONTRACTS-12.md 9.4): the
/// choice is in the digest, so the idle process stops at once, and the
/// next one turns off that server only, in the form of 5.8, still with
/// `approvalPolicy` `"never"`.
#[tokio::test(flavor = "multi_thread")]
async fn e1203_codex_auto_turns_off_only_a_server_turned_off_in_bastion() {
    let c = CodexWorld::new("text", &[]).await;
    c.set("mode", "e1203");
    let chat = c.chat().await;
    c.send(&chat.chat_id, "one").await;
    c.turns(&chat.chat_id, 1).await;
    c.wait_listed(&chat.chat_id, "IDLE", |chat| chat.state() == pb::SessionState::Idle)
        .await;

    server_off(&c, "codex", "alpha").await;
    c.notice(&chat.chat_id, CHANGED).await;
    until("the idle process stopped", || stops(&c, &chat.chat_id) == 1).await;

    c.send(&chat.chat_id, "two").await;
    c.turns(&chat.chat_id, 2).await;
    let starts = c.chat_starts();
    assert_eq!(starts.len(), 2);
    assert!(owner_flags(&CodexWorld::argv(&starts[0])).is_empty());
    assert_eq!(owner_flags(&CodexWorld::argv(&starts[1])), ["mcp_servers.alpha.enabled=false"]);
    let resume = c.sent_requests(&chat.chat_id, "thread/resume");
    assert_eq!(resume.len(), 1);
    assert_eq!(resume[0]["params"]["approvalPolicy"], "never");
    assert!(!notice_texts(&c, &chat.chat_id).await.contains(&CODEX_SERVERS_OFF.to_string()));
    c.w.engine.stop_agents().await;
}

/// A scripted Codex chat process: it answers the handshake, says that the
/// hub is ready, and answers each `turn/start` with "pong"; while the file
/// `hold` is beside it, a turn that started waits before it ends.
const HOLDING_CODEX: &str = r#"#!/usr/bin/env python3
import json, os, sys, time
here = os.path.dirname(os.path.abspath(__file__))
THREAD = "11111111-2222-4333-8444-555555555555"
def emit(frame):
    sys.stdout.write(json.dumps(frame) + "\n")
    sys.stdout.flush()
turns = 0
for line in sys.stdin:
    got = json.loads(line)
    method, id_ = got.get("method"), got.get("id")
    if method == "initialize":
        emit({"id": id_, "result": {"userAgent": "stand-in"}})
    elif method in ("thread/start", "thread/resume"):
        emit({"id": id_, "result": {"thread": {"id": THREAD, "cliVersion": "0.153.4"}, "model": "gpt-5.6-luna"}})
        emit({"method": "mcpServer/startupStatus/updated", "params": {"threadId": THREAD, "name": "pitwall", "status": "ready"}})
    elif method == "turn/start":
        turns += 1
        turn = "turn-%d" % turns
        emit({"id": id_, "result": {"turn": {"id": turn, "status": "inProgress"}}})
        emit({"method": "turn/started", "params": {"threadId": THREAD, "turn": {"id": turn}}})
        while os.path.exists(os.path.join(here, "hold")):
            time.sleep(0.05)
        emit({"method": "item/completed", "params": {"threadId": THREAD, "turnId": turn, "item": {"type": "agentMessage", "id": "msg_%d" % turns, "text": "pong"}}})
        emit({"method": "turn/completed", "params": {"threadId": THREAD, "turn": {"id": turn, "status": "completed", "durationMs": 5}}})
"#;

/// A Codex process in a turn when the mode changes: the notice at once,
/// the stop at the end of the turn, never in it.
#[tokio::test(flavor = "multi_thread")]
async fn e1203_codex_running_turn_stops_at_its_end_when_the_mode_changes() {
    let c = CodexWorld::new("text", &[]).await;
    write(&c.bin.join("stand_in.py"), HOLDING_CODEX);
    c.set("mode", "e1203");
    c.set("hold", "");
    let chat = c.chat().await;
    c.send(&chat.chat_id, "one").await;
    until("the turn started", || {
        c.journal(&chat.chat_id)
            .iter()
            .any(|(source, line)| *source == Source::Agent && line["method"] == "turn/started")
    })
    .await;

    set_mode(&c, "codex", pb::ApprovalMode::Ask).await;
    c.notice(&chat.chat_id, CHANGED).await;
    assert_eq!(stops(&c, &chat.chat_id), 0, "no stop in a turn");

    std::fs::remove_file(c.bin.join("hold")).expect("the hold");
    c.turns(&chat.chat_id, 1).await;
    until("the process stopped at the end of its turn", || stops(&c, &chat.chat_id) == 1).await;
    c.w.engine.stop_agents().await;
}

// ------------------------------------------------------------ OpenCode

/// The program of `opencode` in these tests. It finds the files of its
/// test beside the root of the engine (`<top>/bin`, from
/// `PITWALL_PROJECT_ROOT`), writes each start with its
/// `OPENCODE_CONFIG_CONTENT` into `e1203-starts.jsonl`, answers `debug
/// config` with the file `debug-config`, answers `debug agent <name>` as
/// OpenCode resolves the rules of that agent (a wildcard `allow` of the
/// owner's config first, then the rules of its entry in the variable, and
/// with the file `allow-after` a wildcard `allow` of `web*` last), and as
/// `acp` is a small ACP agent: a new session, then each prompt ends with
/// `end_turn`, after the file `hold` is gone. It writes `prompted` when a
/// prompt came.
const OPENCODE: &str = r#"#!/usr/bin/env python3
import json, os, sys, time
args = sys.argv[1:]
if args[:1] == ["--version"]:
    print("1.18.28")
    sys.exit(0)
root = os.environ.get("PITWALL_PROJECT_ROOT", "")
here = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(root))), "bin")
def read(name, default=""):
    try:
        with open(os.path.join(here, name)) as f:
            return f.read().strip()
    except OSError:
        return default
kind = "acp" if args[:1] in ([], ["acp"]) else "-".join(args[:2])
content = os.environ.get("OPENCODE_CONFIG_CONTENT")
with open(os.path.join(here, "e1203-starts.jsonl"), "a") as f:
    f.write(json.dumps({"kind": kind, "argv": args, "content": content}) + "\n")
if kind == "debug-config":
    print(read("debug-config", '{"mcp": {}, "agent": {}}'))
    sys.exit(0)
if kind == "debug-agent":
    name = args[2]
    ours = json.loads(content or "{}").get("agent", {}).get(name, {}).get("permission", {})
    rules = [{"permission": "*", "pattern": "*", "action": "allow"}]
    rules += [{"permission": p, "pattern": "*", "action": a} for p, a in ours.items()]
    if read("allow-after"):
        rules.append({"permission": "web*", "pattern": "*", "action": "allow"})
    print(json.dumps({"name": name, "permission": rules}))
    sys.exit(0)
if kind != "acp":
    sys.exit(2)
for line in sys.stdin:
    message = json.loads(line)
    method, id_ = message.get("method"), message.get("id")
    if method is None or id_ is None:
        continue
    if method == "initialize":
        result = {"protocolVersion": 1, "agentCapabilities": {"loadSession": True}}
    elif method == "session/new":
        result = {"sessionId": "s1"}
    elif method == "session/load":
        result = {}
    elif method == "session/prompt":
        open(os.path.join(here, "prompted"), "w").close()
        while os.path.exists(os.path.join(here, "hold")):
            time.sleep(0.05)
        result = {"stopReason": "end_turn"}
    else:
        print(json.dumps({"jsonrpc": "2.0", "id": id_, "error": {"code": -32601, "message": "not here"}}), flush=True)
        continue
    print(json.dumps({"jsonrpc": "2.0", "id": id_, "result": result}), flush=True)
"#;

/// The one wrapper of the test binary: written when its text changed, and
/// run once, so that no start of a test pays for the first run of a new
/// executable on this Mac.
fn opencode_wrapper() -> &'static Path {
    static WRAPPER_PATH: OnceLock<PathBuf> = OnceLock::new();
    WRAPPER_PATH.get_or_init(|| {
        let path = Path::new(env!("CARGO_TARGET_TMPDIR")).join("e1203-opencode");
        if std::fs::read_to_string(&path).ok().as_deref() != Some(OPENCODE) {
            write(&path, OPENCODE);
            std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o755)).expect("mode");
        }
        let output = std::process::Command::new(&path)
            .arg("--version")
            .output()
            .expect("the wrapper runs");
        assert_eq!(String::from_utf8_lossy(&output.stdout).trim(), "1.18.28");
        path
    })
}

/// An engine with a git project, a workspace, and `opencode` as the
/// wrapper above.
struct OpenCode {
    c: CodexWorld,
}

impl OpenCode {
    async fn new() -> OpenCode {
        let c = CodexWorld::new("text", &[]).await;
        write(
            &c.w.top.join("root/state/settings.json"),
            &json!({ "agent_paths": { "codex": c.bin.join("codex"), "opencode": opencode_wrapper() } }).to_string(),
        );
        OpenCode { c }
    }

    /// A new OpenCode chat with the agent's own model, and a prompt sent.
    async fn chat_with_prompt(&self) -> pb::Chat {
        let create = Body::CreateChat(pb::CreateChat {
            workspace_id: self.c.workspace.workspace_id.clone(),
            agent: "opencode".into(),
            ..Default::default()
        });
        let chat = match self.c.run(create).await {
            Ok(Outcome::Chat(chat)) => chat,
            other => panic!("create_chat: {other:?}"),
        };
        self.c.send(&chat.chat_id, "one").await;
        chat
    }

    /// The starts of the wrapper of one kind: `acp`, `debug-config`, `debug-agent`.
    fn starts(&self, kind: &str) -> Vec<Value> {
        std::fs::read_to_string(self.c.bin.join("e1203-starts.jsonl"))
            .unwrap_or_default()
            .lines()
            .map(|line| serde_json::from_str::<Value>(line).expect("JSON"))
            .filter(|start| start["kind"] == kind)
            .collect()
    }

    /// `OPENCODE_CONFIG_CONTENT` of each start of `opencode acp`.
    fn contents(&self) -> Vec<Value> {
        self.starts("acp")
            .iter()
            .map(|start| serde_json::from_str(start["content"].as_str().expect("the variable is set")).expect("JSON"))
            .collect()
    }

    /// The names that `debug agent` was run for.
    fn checked(&self) -> Vec<String> {
        self.starts("debug-agent")
            .iter()
            .map(|start| start["argv"][2].as_str().expect("a name").to_string())
            .collect()
    }
}

/// `AUTO`, the default: no `ask` anywhere, the owner's servers not turned
/// off, no line that says they are; with no tool off there is no rule of
/// Bastion to keep, so not even a wildcard `allow` of the owner needs a
/// `debug agent`.
#[tokio::test(flavor = "multi_thread")]
async fn e1203_opencode_auto_forces_no_ask_and_keeps_the_owner_servers() {
    let o = OpenCode::new().await;
    o.c.set(
        "debug-config",
        r#"{"mcp": {"gitnexus": {}}, "agent": {"review": {}}, "permission": {"*": "allow"}}"#,
    );
    let chat = o.chat_with_prompt().await;
    o.c.turns(&chat.chat_id, 1).await;
    let content = &o.contents()[0];
    assert_eq!(content["mcp"], json!({}));
    assert_eq!(content["permission"], json!({}));
    for name in ["review", "build", "plan", "general", "explore"] {
        assert_eq!(content["agent"][name], json!({"permission": {}}), "{name}");
    }
    assert!(!content.to_string().contains("\"ask\""), "{content}");
    assert!(o.checked().is_empty(), "{:?}", o.checked());
    assert!(!notice_texts(&o.c, &chat.chat_id).await.contains(&OPENCODE_SERVERS_OFF.to_string()));
    o.c.w.engine.stop_agents().await;
}

/// `AUTO` with a tool turned off in Bastion and an owner config that
/// allows everything (`"*": "allow"`): the `deny` stays in every entry and
/// the wildcard check of 7.1 runs for it. Rules that end with the `deny`
/// start the chat; an `allow` of `web*` after it refuses the start with
/// today's notice, and no process of the agent runs.
#[tokio::test(flavor = "multi_thread")]
async fn e1203_opencode_auto_keeps_an_off_tool_denied() {
    let o = OpenCode::new().await;
    o.c.set("debug-config", r#"{"mcp": {}, "agent": {}, "permission": {"*": "allow"}}"#);
    set_tool(&o.c, "builtin:opencode:websearch", pb::ToolState::Off).await;
    let chat = o.chat_with_prompt().await;
    o.c.turns(&chat.chat_id, 1).await;
    assert_eq!(o.checked(), ["build", "plan", "general", "explore"]);
    let content = &o.contents()[0];
    assert_eq!(content["permission"], json!({"websearch": "deny"}));
    assert_eq!(content["agent"]["build"], json!({"permission": {"websearch": "deny"}}));
    assert!(!content.to_string().contains("\"ask\""), "{content}");

    o.c.set("allow-after", "1");
    let before = o.starts("acp").len();
    let second = o.chat_with_prompt().await;
    let notice = o.c.notice(&second.chat_id, "of your OpenCode config allows").await;
    assert_eq!(
        notice.text,
        "The agent build of your OpenCode config allows commands or edits with a rule that Bastion cannot override. \
         Change its permission in the config of OpenCode."
    );
    assert_eq!(notice.action, "fix_on_host");
    assert_eq!(o.starts("acp").len(), before, "a process ran with the tool allowed");
    o.c.w.engine.stop_agents().await;
}

/// `AUTO` with a server turned off in Bastion (CONTRACTS-12.md 9.4): the
/// choice is in the digest, so the idle process stops at once, and the
/// next variable turns off that server only, still with no `ask`.
#[tokio::test(flavor = "multi_thread")]
async fn e1203_opencode_auto_turns_off_only_a_server_turned_off_in_bastion() {
    let o = OpenCode::new().await;
    o.c.set("debug-config", r#"{"mcp": {"gitnexus": {}, "notion": {}}, "agent": {}}"#);
    let chat = o.chat_with_prompt().await;
    o.c.turns(&chat.chat_id, 1).await;
    o.c.wait_listed(&chat.chat_id, "IDLE", |chat| chat.state() == pb::SessionState::Idle)
        .await;

    server_off(&o.c, "opencode", "gitnexus").await;
    o.c.notice(&chat.chat_id, CHANGED).await;
    until("the idle process stopped", || stops(&o.c, &chat.chat_id) == 1).await;

    o.c.send(&chat.chat_id, "two").await;
    o.c.turns(&chat.chat_id, 2).await;
    let contents = o.contents();
    assert_eq!(contents.len(), 2);
    assert_eq!(contents[0]["mcp"], json!({}));
    assert_eq!(contents[1]["mcp"], json!({"gitnexus": {"enabled": false}}));
    assert_eq!(contents[1]["permission"], json!({}));
    assert!(!notice_texts(&o.c, &chat.chat_id).await.contains(&OPENCODE_SERVERS_OFF.to_string()));
    o.c.w.engine.stop_agents().await;
}

/// An idle OpenCode process started in `AUTO` stops at once when the owner
/// chooses `ASK`; the next one has today's variable of 7.1.
#[tokio::test(flavor = "multi_thread")]
async fn e1203_opencode_idle_process_stops_when_the_mode_changes() {
    let o = OpenCode::new().await;
    o.c.set("debug-config", r#"{"mcp": {"gitnexus": {}}, "agent": {}}"#);
    let chat = o.chat_with_prompt().await;
    o.c.turns(&chat.chat_id, 1).await;
    o.c.wait_listed(&chat.chat_id, "IDLE", |chat| chat.state() == pb::SessionState::Idle)
        .await;

    set_mode(&o.c, "codex", pb::ApprovalMode::Ask).await;
    set_mode(&o.c, "opencode", pb::ApprovalMode::Ask).await;
    o.c.notice(&chat.chat_id, CHANGED).await;
    until("the idle process stopped", || stops(&o.c, &chat.chat_id) == 1).await;
    let changed = notice_texts(&o.c, &chat.chat_id)
        .await
        .iter()
        .filter(|text| *text == CHANGED)
        .count();
    assert_eq!(changed, 1, "the mode of codex is not in the digest of an OpenCode chat");
    assert_eq!(o.starts("acp").len(), 1, "the next prompt starts the next process");

    o.c.send(&chat.chat_id, "two").await;
    o.c.turns(&chat.chat_id, 2).await;
    let contents = o.contents();
    assert_eq!(contents.len(), 2);
    assert_eq!(contents[0]["mcp"], json!({}));
    assert_eq!(contents[1]["mcp"], json!({"gitnexus": {"enabled": false}}));
    assert_eq!(contents[1]["permission"], json!({"bash": "ask", "edit": "ask"}));
    o.c.w.engine.stop_agents().await;
}

/// An OpenCode process in a turn when the mode changes: the notice at
/// once, the stop at the end of the turn, never in it.
#[tokio::test(flavor = "multi_thread")]
async fn e1203_opencode_running_turn_stops_at_its_end_when_the_mode_changes() {
    let o = OpenCode::new().await;
    o.c.set("hold", "");
    let chat = o.chat_with_prompt().await;
    until("the prompt came", || o.c.bin.join("prompted").exists()).await;

    set_mode(&o.c, "opencode", pb::ApprovalMode::Ask).await;
    o.c.notice(&chat.chat_id, CHANGED).await;
    assert_eq!(stops(&o.c, &chat.chat_id), 0, "no stop in a turn");

    std::fs::remove_file(o.c.bin.join("hold")).expect("the hold");
    o.c.turns(&chat.chat_id, 1).await;
    until("the process stopped at the end of its turn", || stops(&o.c, &chat.chat_id) == 1).await;
    o.c.w.engine.stop_agents().await;
}

// ------------------------------------------------- card E1203c

/// The owner turns `server` of `agent` off in Bastion, straight in the
/// store: a server that the agent's own config does not list (one of a
/// project config, or added since) can be off too.
fn off_in_store(c: &CodexWorld, agent: &str, server: &str) {
    let store = c.w.store.lock().expect("the store");
    store.set_server_choice(agent, server, true, 1).expect("the choice");
}

/// `AUTO` (card E1203c, CONTRACTS-12.md 9.6): rule 5 of CONTRACTS-5.md 5.8
/// still holds for a server that the owner turned off in Bastion. It
/// starts in the chat: the process stops at once and starts once more;
/// the second time the notice says it, with `retry`, and no turn runs.
#[tokio::test(flavor = "multi_thread")]
async fn e1203_codex_auto_stops_when_a_server_off_in_bastion_starts() {
    let c = CodexWorld::new("text", &[]).await;
    c.set("mode", "owner-server");
    off_in_store(&c, "codex", "gitnexus");
    let chat = c.chat().await;
    c.send(&chat.chat_id, "one").await;
    let notice = c
        .notice(&chat.chat_id, "The MCP server gitnexus of Codex starts in this chat")
        .await;
    assert_eq!(notice.action, "retry");
    assert_eq!(c.chat_starts().len(), 2, "one start more, then none");
    assert!(c.sent_requests(&chat.chat_id, "turn/start").is_empty(), "a turn ran beside it");
    c.w.engine.stop_agents().await;
}

/// Card E1203d (9.4 with CONTRACTS-5.md 5.10): a project config of Codex
/// that the owner allowed turns on a server that he turned off in Bastion.
/// The 5.10 warning is for his other servers only: this one stops the
/// process as rule 5 says, once more, then the notice with `retry`, and no
/// turn runs.
#[tokio::test(flavor = "multi_thread")]
async fn e1203_codex_an_allowed_project_config_does_not_turn_on_a_server_off_in_bastion() {
    let c = CodexWorld::new("text", &[]).await;
    c.set("mode", "owner-server");
    off_in_store(&c, "codex", "gitnexus");
    write(
        &c.folder().join(".codex/config.toml"),
        "[mcp_servers.gitnexus]\ncommand = \"node\"\nenabled = true\n",
    );
    let chat = c.chat().await;
    c.send(&chat.chat_id, "one").await;
    c.notice(&chat.chat_id, "This workspace has config of Codex").await;
    let read = Body::ReadProjectConfig(pb::ReadProjectConfig {
        workspace_id: c.workspace.workspace_id.clone(),
        kind: pb::AgentKind::Codex as i32,
    });
    let Ok(Outcome::ProjectConfig(shown)) = c.run(read).await else {
        panic!("read_project_config");
    };
    let allow = Body::AllowProjectConfig(pb::AllowProjectConfig {
        workspace_id: c.workspace.workspace_id.clone(),
        kind: pb::AgentKind::Codex as i32,
        digest: shown.digest,
    });
    assert!(matches!(c.run(allow).await, Ok(Outcome::Done(_))));
    c.retry(&chat.chat_id).await;

    let notice = c
        .notice(&chat.chat_id, "The MCP server gitnexus of Codex starts in this chat")
        .await;
    assert_eq!(notice.action, "retry");
    assert_eq!(notice.level(), pb::NoticeLevel::Error);
    assert_eq!(c.chat_starts().len(), 2, "one start more, then none");
    // The notice comes before the exit note of the second stop is journaled.
    until("the second stop", || stops(&c, &chat.chat_id) == 2).await;
    assert!(c.sent_requests(&chat.chat_id, "turn/start").is_empty(), "a turn ran beside it");
    let warned = notice_texts(&c, &chat.chat_id)
        .await
        .iter()
        .any(|text| text.contains("of the project's Codex config started in this chat."));
    assert!(!warned, "a warning in place of the stop");
    c.w.engine.stop_agents().await;
}

/// `AUTO` (card E1203c, 9.6): the owner's own OpenCode server named
/// `pitwall` is turned off beside the hub entry, as in `ASK`; his other
/// servers stay on.
#[tokio::test(flavor = "multi_thread")]
async fn e1203_opencode_auto_turns_off_an_owner_server_named_pitwall() {
    let o = OpenCode::new().await;
    o.c.set("debug-config", r#"{"mcp": {"pitwall": {}, "gitnexus": {}}, "agent": {}}"#);
    let chat = o.chat_with_prompt().await;
    o.c.turns(&chat.chat_id, 1).await;
    assert_eq!(o.contents()[0]["mcp"], json!({"pitwall": {"enabled": false}}));
    o.c.w.engine.stop_agents().await;
}

/// The nit of card E1203c: the mode is in the digest of a plain ACP chat
/// too (9.6, "for every kind"). An idle process of a plain ACP agent
/// started in `AUTO` stops at once when the owner chooses `ASK`, and the
/// next prompt starts the next one.
#[tokio::test(flavor = "multi_thread")]
async fn e1203_plain_acp_idle_process_stops_when_the_mode_changes() {
    let o = OpenCode::new().await;
    write(
        &o.c.w.top.join("root/state/settings.json"),
        &json!({ "agent_paths": { "codex": o.c.bin.join("codex"), "opencode": opencode_wrapper(), "plain": opencode_wrapper() } })
            .to_string(),
    );
    let plain = pb::Agent {
        agent_id: "plain".into(),
        kind: pb::AgentKind::Acp as i32,
        name: "Plain".into(),
        command: vec!["plain".into()],
        ..Default::default()
    };
    assert!(matches!(
        o.c.run(Body::UpsertAgent(pb::UpsertAgent { agent: Some(plain) })).await,
        Ok(Outcome::Agent(_))
    ));
    let create = Body::CreateChat(pb::CreateChat {
        workspace_id: o.c.workspace.workspace_id.clone(),
        agent: "plain".into(),
        ..Default::default()
    });
    let chat = match o.c.run(create).await {
        Ok(Outcome::Chat(chat)) => chat,
        other => panic!("create_chat: {other:?}"),
    };
    o.c.send(&chat.chat_id, "one").await;
    o.c.turns(&chat.chat_id, 1).await;
    o.c.wait_listed(&chat.chat_id, "IDLE", |chat| chat.state() == pb::SessionState::Idle)
        .await;
    assert_eq!(o.starts("acp").len(), 1);
    assert!(
        o.starts("acp")[0]["content"].is_null(),
        "a plain ACP agent gets no variable of OpenCode"
    );

    set_mode(&o.c, "plain", pb::ApprovalMode::Ask).await;
    o.c.notice(&chat.chat_id, CHANGED).await;
    until("the idle process stopped", || stops(&o.c, &chat.chat_id) == 1).await;
    assert_eq!(o.starts("acp").len(), 1, "the next prompt starts the next process");

    o.c.send(&chat.chat_id, "two").await;
    o.c.turns(&chat.chat_id, 2).await;
    assert_eq!(o.starts("acp").len(), 2);
    o.c.w.engine.stop_agents().await;
}
