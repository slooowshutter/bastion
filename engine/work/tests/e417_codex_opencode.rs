//! Card E417: what part 4 gives Codex and OpenCode chats, through a real
//! engine (CONTRACTS-4.md 5.2, 5.4, 9, 10.5, 12.4, 22.6): the outside tools
//! and `run_agent` in their hub list (`outside` true), the hint
//! `readOnlyHint` only on the tools that only read, the flags of the hub
//! time limit and of the built-in tools that are off on the command line
//! of Codex, and the `deny` rules and the sub-agents in
//! `OPENCODE_CONFIG_CONTENT`, with the wildcard check of CONTRACTS-5.md 7.1
//! on them.
//!
//! No real agent runs: `codex` is the wrapper of `CodexWorld` with the
//! replay agent, `opencode` a wrapper (below) with the replay agent of
//! `tests/opencode-acp/`, and an outside server is a small script.

mod common;
mod support;

use std::collections::HashMap;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::sync::OnceLock;
use std::time::{Duration, Instant};

use common::codex_world::{CodexWorld, notices, turn_completed};
use common::write;
use bastion_agent::Source;
use bastion_agent::tools::{Family, offered_hub_tools};
use bastion_core::limits::{HUB_CALL_MAX, SUBAGENT_PROMPT_MAX_BYTES, SUBAGENTS_MAX};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_store::{McpServerRow, McpToolRow, Store, SubAgentRow};
use bastion_work::tool_memory::{ChatFacts, ToolMemory};
use serde_json::{Value, json};
use support::{P4World, PATIENCE, device, mcp, tools_list};

/// The text of CONTRACTS-4.md 12.3.
const TOO_LARGE: &str = "The sub-agents are too large for one command line. They are off in this chat.";

/// The text of 5.2 for a tool that a family did not get before E417.
const NOT_YET: &str = "Bastion does not give this tool to this agent yet.";

/// The model of the OpenCode recordings.
const DEEPSEEK: &str = "opencode/deepseek-v4.1-flash-free";

// ------------------------------------------------------------ the hub

/// An outside server with three tools: `look` (its server says
/// `readOnlyHint` true, or false once the file `mark` beside the script
/// says false), `write` (false) and `plain` (no annotations).
const READ_ONLY_SERVER: &str = r#"#!/usr/bin/env python3
import json, os, sys
here = os.path.dirname(os.path.abspath(__file__))
schema = {"type": "object", "properties": {}}
def tools():
    # The file `mark` beside the script with the text false: `look` says
    # readOnlyHint false at the next list.
    try:
        with open(os.path.join(here, "mark")) as f:
            look = f.read().strip() != "false"
    except OSError:
        look = True
    return [
        {"name": "look", "description": "Reads.", "inputSchema": schema, "annotations": {"readOnlyHint": look}},
        {"name": "write", "description": "Writes.", "inputSchema": schema, "annotations": {"readOnlyHint": False, "destructiveHint": True}},
        {"name": "plain", "description": "Says nothing of itself.", "inputSchema": schema},
    ]
def send(message):
    sys.stdout.write(json.dumps(message) + "\n")
    sys.stdout.flush()
for line in sys.stdin:
    try:
        request = json.loads(line)
    except ValueError:
        continue
    if "id" not in request:
        continue
    rid, method = request["id"], request.get("method")
    if method == "initialize":
        send({"jsonrpc": "2.0", "id": rid, "result": {"protocolVersion": "2025-06-18", "capabilities": {"tools": {}}, "serverInfo": {"name": "ro", "version": "1"}}})
    elif method == "tools/list":
        send({"jsonrpc": "2.0", "id": rid, "result": {"tools": tools()}})
    elif method == "ping":
        send({"jsonrpc": "2.0", "id": rid, "result": {}})
    else:
        send({"jsonrpc": "2.0", "id": rid, "error": {"code": -32601, "message": "method not found"}})
"#;

/// The server `ro` of `READ_ONLY_SERVER`, `READY` with its three tools.
async fn read_only_server(w: &P4World) {
    let script = w.top.join("ro_server.py");
    write(&script, READ_ONLY_SERVER);
    let server = w
        .upsert_server(pb::McpServer {
            server_id: new_id(),
            name: "ro".into(),
            transport: pb::McpTransport::Stdio as i32,
            command: vec!["python3".into(), script.to_string_lossy().into_owned()],
            auth: pb::McpAuth::None as i32,
            enabled: true,
            ..Default::default()
        })
        .await;
    w.wait_server(&server.server_id, pb::McpServerState::Ready).await;
}

/// A device of the device tool: `device_run` enters the hub of every chat.
async fn a_device(w: &P4World) {
    let register = Body::RegisterDevice(pb::RegisterDevice { name: "Mac mini".into() });
    match w.exec(&device(&new_id()), register).await {
        Ok(Outcome::Device(_)) => {}
        other => panic!("register_device: {other:?}"),
    }
}

/// A chat of the agent `agent` in a new workspace.
async fn chat_of(w: &P4World, agent: &str) -> pb::Chat {
    let workspace = w.workspace(&format!("w-{agent}")).await;
    let create = Body::CreateChat(pb::CreateChat {
        workspace_id: workspace.workspace_id.clone(),
        agent: agent.into(),
        ..Default::default()
    });
    match w.run(create).await {
        Ok(Outcome::Chat(chat)) => chat,
        other => panic!("create_chat {agent}: {other:?}"),
    }
}

/// The tools of the hub's `tools/list` for a chat, by name.
async fn hub_list(w: &P4World, chat_id: &str) -> HashMap<String, Value> {
    let reply = w.hub(&mcp(), chat_id, &tools_list(json!(1))).await.expect("a reply");
    reply["result"]["tools"]
        .as_array()
        .unwrap_or_else(|| panic!("no list: {reply}"))
        .iter()
        .map(|tool| (tool["name"].as_str().expect("a name").to_string(), tool.clone()))
        .collect()
}

/// The real hub list of a Codex chat: the hint on `workspace_info` and on
/// the tool that its server marked read-only, and no `annotations` member
/// on `run_agent`, `device_run`, a tool that its server said writes and a
/// tool with no mark (CONTRACTS-4.md 5.2; CONTRACTS-5.md finding 33).
#[tokio::test(flavor = "multi_thread")]
async fn e417_read_only_hint_only_on_tools_that_read() {
    let w = P4World::new().await;
    read_only_server(&w).await;
    a_device(&w).await;
    let chat = chat_of(&w, "codex").await;
    assert_eq!(chat.agent, "codex");
    let tools = hub_list(&w, &chat.chat_id).await;
    let mut listed: Vec<&str> = tools.keys().map(String::as_str).collect();
    listed.sort_unstable();
    // `send_feedback` is in the hub list of every chat since part 10
    // (CONTRACTS-10.md section 3, card E1001; its hint is tested there).
    assert_eq!(
        listed,
        [
            "device_run",
            "ro__look",
            "ro__plain",
            "ro__write",
            "run_agent",
            "send_feedback",
            "workspace_info"
        ]
    );
    for name in ["workspace_info", "ro__look"] {
        assert_eq!(tools[name]["annotations"], json!({"readOnlyHint": true}), "{name}");
    }
    for name in ["run_agent", "device_run", "ro__write", "ro__plain"] {
        assert!(tools[name].get("annotations").is_none(), "{name}: {}", tools[name]);
    }
    // The server's other annotations are not passed.
    assert_eq!(tools["ro__look"]["description"], "[ro] Reads.");
    w.stop().await;
}

fn server_row(server_id: &str, name: &str) -> McpServerRow {
    McpServerRow {
        server_id: server_id.into(),
        name: name.into(),
        transport: "stdio".into(),
        command: vec!["python3".into()],
        env_names: Vec::new(),
        url: String::new(),
        auth: "none".into(),
        header_name: String::new(),
        enabled: true,
        oauth_issuer: String::new(),
        oauth_redirect_uri: String::new(),
        created_ms: 1_000,
    }
}

/// `outside` is true for Codex and OpenCode (CONTRACTS-4.md 5.2, 10.4):
/// `ToolMemory` gives it, so an outside tool and `run_agent` are offered;
/// the real hub of a Codex chat and of an OpenCode chat lists them, and the
/// panel of the Codex chat shows them offered.
#[tokio::test(flavor = "multi_thread")]
async fn e417_outside_for_codex_and_opencode() {
    let store = Store::open_in_memory(1_000).expect("store");
    let memory = ToolMemory::load(&store).expect("load");
    memory.set_server(server_row("s-1", "notion"));
    memory.set_server_state("s-1", pb::McpServerState::Ready);
    memory.set_tools(
        "s-1",
        vec![McpToolRow {
            server_id: "s-1".into(),
            position: 0,
            tool: "search".into(),
            hub_name: Some("notion__search".into()),
            description: "Search.".into(),
            input_schema: r#"{"type":"object"}"#.into(),
            read_only: true,
            listed_ms: 1_000,
        }],
    );
    for family in [Family::Codex, Family::OpenCode] {
        let input = memory.input_for(&ChatFacts {
            chat_id: "chat-1".into(),
            organization_id: "org-1".into(),
            workspace_id: "ws-1".into(),
            family: Some(family),
            nested: false,
        });
        assert!(input.outside, "{family:?}");
        let hub = offered_hub_tools(&input);
        for name in ["run_agent", "notion__search"] {
            let tool = hub.iter().find(|tool| tool.hub_name == name).expect("the tool");
            assert!(tool.offered && tool.why.is_empty(), "{family:?} {tool:?}");
        }
        let search = hub.iter().find(|tool| tool.hub_name == "notion__search").expect("the tool");
        assert!(search.read_only, "the mark of the server is in the input of the hub");
    }

    let w = P4World::new().await;
    read_only_server(&w).await;
    for agent in ["codex", "opencode"] {
        let chat = chat_of(&w, agent).await;
        let tools = hub_list(&w, &chat.chat_id).await;
        for name in ["run_agent", "ro__look", "ro__write", "ro__plain"] {
            assert!(tools.contains_key(name), "{agent}: {name} is not offered: {tools:?}");
        }
        if agent == "codex" {
            let list = match w
                .run(Body::ListChatTools(pb::ListChatTools {
                    chat_id: chat.chat_id.clone(),
                }))
                .await
            {
                Ok(Outcome::ChatTools(list)) => list,
                other => panic!("list_chat_tools: {other:?}"),
            };
            for key in ["hub:run_agent", "hub:ro__look"] {
                let row = list.tools.iter().find(|row| row.key == key).expect("the row");
                assert!(row.offered && row.why != NOT_YET, "{row:?}");
            }
        }
    }
    w.stop().await;
}

// ------------------------------------------------------------ Codex

async fn set_tool(c: &CodexWorld, workspace_id: &str, key: &str, state: pb::ToolState) {
    let set = Body::SetToolState(pb::SetToolState {
        organization_id: c.project.organization_id.clone(),
        workspace_id: workspace_id.into(),
        key: key.into(),
        state: state as i32,
    });
    match c.run(set).await {
        Ok(Outcome::Done(_)) => {}
        other => panic!("set_tool_state {key}: {other:?}"),
    }
}

/// The command line of a real start of a Codex chat: the hub time limit,
/// then the flags of each built-in tool that is off for the chat (the
/// workspace row before the organization row), right after the two flags
/// of the hub entry (CONTRACTS-4.md 5.4, 10.2, 10.5, 22.6).
#[tokio::test(flavor = "multi_thread")]
async fn e417_codex_chat_starts_with_its_tool_flags() {
    let c = CodexWorld::new("text", &["--hub-ready", "--only-hub"]).await;
    let workspace = c.workspace.workspace_id.clone();
    set_tool(&c, "", "builtin:codex:shell", pb::ToolState::Off).await;
    set_tool(&c, &workspace, "builtin:codex:web_search", pb::ToolState::Off).await;
    set_tool(&c, "", "builtin:codex:view_image", pb::ToolState::Off).await;
    set_tool(&c, &workspace, "builtin:codex:view_image", pb::ToolState::On).await;
    let chat = c.chat().await;
    c.send(&chat.chat_id, "Reply with the single word pong").await;
    let events = c.turns(&chat.chat_id, 1).await;
    assert_eq!(
        events.iter().find_map(turn_completed).expect("the end").status(),
        pb::TurnStatus::Completed
    );
    let starts = c.chat_starts();
    let argv = CodexWorld::argv(starts.last().expect("a start of the chat"));
    let at = argv
        .iter()
        .position(|arg| arg.starts_with("mcp_servers.bastion.args="))
        .expect("the hub's arguments");
    let timeout = format!("mcp_servers.bastion.tool_timeout_sec={}", HUB_CALL_MAX.as_secs());
    assert_eq!(
        argv[at + 1..at + 9],
        [
            "-c",
            timeout.as_str(),
            "-c",
            "features.shell_tool=false",
            "-c",
            "features.unified_exec=false",
            "-c",
            r#"web_search="disabled""#,
        ],
        "{argv:?}"
    );
    assert!(argv[at + 10].starts_with("permissions.bastion.filesystem="), "{argv:?}");
    assert!(
        !argv.iter().any(|arg| arg.contains("view_image")),
        "the workspace turned it on: {argv:?}"
    );
    c.w.engine.stop_agents().await;
}

// ------------------------------------------------------------ OpenCode

/// The program of `opencode` in these tests. It finds the files of its
/// test beside the root of the engine (`<top>/bin`, from
/// `BASTION_PROJECT_ROOT`), writes each start with its
/// `OPENCODE_CONFIG_CONTENT` into `e417-starts.jsonl`, answers `debug
/// config` with the file `debug-config` (with the file `hold-config`, once
/// the file `go` is there), answers `debug agent <name>` as
/// OpenCode resolves the rules of that agent (a wildcard `allow` of the
/// owner's config first, then the rules of its entry in the variable, and
/// for the agent that the file `allow-after` names a wildcard `allow` of
/// `web*` last), and plays the recording of the file `fixture`.
const OPENCODE: &str = r#"#!/usr/bin/env python3
import json, os, sys, time
REPLAY = "REPLAY_AGENT"
args = sys.argv[1:]
if args[:1] == ["--version"]:
    print("1.18.28")
    sys.exit(0)
root = os.environ.get("BASTION_PROJECT_ROOT", "")
here = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(root))), "bin")
def read(name, default=""):
    try:
        with open(os.path.join(here, name)) as f:
            return f.read().strip()
    except OSError:
        return default
kind = "acp" if args[:1] in ([], ["acp"]) else "-".join(args[:2])
content = os.environ.get("OPENCODE_CONFIG_CONTENT")
with open(os.path.join(here, "e417-starts.jsonl"), "a") as f:
    f.write(json.dumps({"kind": kind, "argv": args, "content": content}) + "\n")
if kind == "debug-config":
    if read("hold-config"):
        # A start that runs beside the lock of its chat waits here, after
        # it made its tools, until the test writes the file `go`.
        open(os.path.join(here, "waiting"), "w").close()
        while not os.path.exists(os.path.join(here, "go")):
            time.sleep(0.05)
    print(read("debug-config", '{"mcp": {}, "agent": {}}'))
    sys.exit(0)
if kind == "debug-agent":
    name = args[2]
    ours = json.loads(content or "{}").get("agent", {}).get(name, {}).get("permission", {})
    rules = [{"permission": "*", "pattern": "*", "action": "allow"}]
    rules += [{"permission": p, "pattern": "*", "action": a} for p, a in ours.items()]
    if read("allow-after") == name:
        rules.append({"permission": "web*", "pattern": "*", "action": "allow"})
    print(json.dumps({"name": name, "permission": rules}))
    sys.exit(0)
if kind != "acp":
    sys.exit(2)
n = int(read("count", "0")) + 1
with open(os.path.join(here, "count"), "w") as f:
    f.write(str(n))
python = sys.executable
os.execv(python, [python, REPLAY, "--fixture", read("fixture"), "--process", str(n)])
"#;

/// The one wrapper of the test binary: written when its text changed, and
/// run once, so that no start of a test pays for the first run of a new
/// executable on this Mac.
fn opencode_wrapper() -> &'static Path {
    static WRAPPER_PATH: OnceLock<PathBuf> = OnceLock::new();
    WRAPPER_PATH.get_or_init(|| {
        let replay = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../tests/opencode-acp/replay_agent.py");
        let replay = std::fs::canonicalize(replay).expect("the replay agent");
        let text = OPENCODE.replace("REPLAY_AGENT", &replay.to_string_lossy());
        let path = Path::new(env!("CARGO_TARGET_TMPDIR")).join("e417-opencode");
        if std::fs::read_to_string(&path).ok().as_deref() != Some(text.as_str()) {
            write(&path, &text);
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
/// wrapper above, which plays the recording `text`.
struct OpenCode {
    c: CodexWorld,
}

impl OpenCode {
    async fn new() -> OpenCode {
        let program = opencode_wrapper();
        let c = CodexWorld::new("text", &[]).await;
        write(
            &c.w.top.join("root/state/settings.json"),
            &json!({ "agent_paths": { "codex": c.bin.join("codex"), "opencode": program } }).to_string(),
        );
        OpenCode { c }
    }

    async fn upsert(&self, name: &str, model: &str, tools: &[&str], prompt: &str) {
        let subagent = pb::SubAgent {
            subagent_id: new_id(),
            organization_id: self.c.project.organization_id.clone(),
            name: name.into(),
            family: "opencode".into(),
            description: format!("The agent {name}."),
            prompt: prompt.into(),
            model: model.into(),
            tools: tools.iter().map(|tool| tool.to_string()).collect(),
            updated_ms: 0,
        };
        let body = Body::UpsertSubagent(pb::UpsertSubAgent { subagent: Some(subagent) });
        match self.c.run(body).await {
            Ok(Outcome::Subagent(_)) => {}
            other => panic!("upsert_subagent {name}: {other:?}"),
        }
    }

    /// A new OpenCode chat, with the first prompt of the recording sent.
    async fn chat_with_prompt(&self) -> pb::Chat {
        let create = Body::CreateChat(pb::CreateChat {
            workspace_id: self.c.workspace.workspace_id.clone(),
            agent: "opencode".into(),
            model: DEEPSEEK.into(),
            ..Default::default()
        });
        let chat = match self.c.run(create).await {
            Ok(Outcome::Chat(chat)) => chat,
            other => panic!("create_chat: {other:?}"),
        };
        self.c.send(&chat.chat_id, &first_prompt()).await;
        chat
    }

    /// The starts of the wrapper of one kind: `acp`, `debug-config`, `debug-agent`.
    fn starts(&self, kind: &str) -> Vec<Value> {
        std::fs::read_to_string(self.c.bin.join("e417-starts.jsonl"))
            .unwrap_or_default()
            .lines()
            .map(|line| serde_json::from_str::<Value>(line).expect("JSON"))
            .filter(|start| start["kind"] == kind)
            .collect()
    }

    /// `OPENCODE_CONFIG_CONTENT` of the newest start of `opencode acp`.
    fn content(&self) -> Value {
        let starts = self.starts("acp");
        let content = starts.last().expect("a start of opencode acp")["content"]
            .as_str()
            .expect("the variable is set");
        serde_json::from_str(content).expect("JSON")
    }
}

/// The text of the first `session/prompt` of the recording `text`.
fn first_prompt() -> String {
    prompt_of("text", 1)
}

/// The text of the first `session/prompt` of process `process` of an
/// OpenCode recording.
fn prompt_of(fixture: &str, process: u64) -> String {
    let path = Path::new(env!("CARGO_MANIFEST_DIR")).join(format!("../../tests/fixtures/opencode-acp/{fixture}.sent.jsonl"));
    std::fs::read_to_string(path)
        .expect("the recording")
        .lines()
        .map(|line| serde_json::from_str::<Value>(line).expect("JSON"))
        .filter(|line| line["p"] == process)
        .map(|line| serde_json::from_str::<Value>(line["line"].as_str().expect("line")).expect("JSON"))
        .find(|line| line["method"] == "session/prompt")
        .and_then(|line| line["params"]["prompt"][0]["text"].as_str().map(str::to_string))
        .expect("a prompt")
}

async fn opencode_tool(o: &OpenCode, workspace_id: &str, key: &str) {
    set_tool(&o.c, workspace_id, key, pb::ToolState::Off).await;
}

/// A real start of an OpenCode chat (CONTRACTS-4.md 10.5, 12.4): `deny` for
/// each built-in tool that is off, at the top and in each agent entry after
/// the two `ask` rules; one entry for each sub-agent of the organization,
/// with its model and its tools; the turn runs; no notice of 12.3.
#[tokio::test(flavor = "multi_thread")]
async fn e417_opencode_chat_starts_with_its_deny_rules_and_subagents() {
    let o = OpenCode::new().await;
    o.c.ask_mode("opencode").await;
    let workspace = o.c.workspace.workspace_id.clone();
    opencode_tool(&o, "", "builtin:opencode:websearch").await;
    opencode_tool(&o, &workspace, "builtin:opencode:bash").await;
    o.upsert("reviewer", "anthropic/claude-haiku-5-5", &["read", "grep"], "Review the change.")
        .await;
    o.upsert("helper", "", &[], "Help.").await;
    let chat = o.chat_with_prompt().await;
    let events = o.c.turns(&chat.chat_id, 1).await;
    assert_eq!(
        events.iter().find_map(turn_completed).expect("the end").status(),
        pb::TurnStatus::Completed
    );
    assert!(notices(&events).iter().all(|notice| notice.text != TOO_LARGE));
    assert!(o.starts("debug-agent").is_empty(), "no wildcard: no `debug agent`");

    let content = o.content();
    let off = json!({"bash": "deny", "edit": "ask", "websearch": "deny"});
    assert_eq!(content["permission"], off);
    for name in ["build", "plan", "general", "explore"] {
        assert_eq!(content["agent"][name], json!({"permission": off}), "{name}");
    }
    assert_eq!(
        content["agent"]["reviewer"],
        json!({
            "mode": "subagent",
            "description": "The agent reviewer.",
            "prompt": "Review the change.",
            "model": "anthropic/claude-haiku-5-5",
            "permission": {
                "bash": "deny", "edit": "deny", "glob": "deny", "lsp": "deny", "skill": "deny",
                "task": "deny", "todowrite": "deny", "webfetch": "deny", "websearch": "deny",
            },
        })
    );
    assert_eq!(
        content["agent"]["helper"],
        json!({"mode": "subagent", "description": "The agent helper.", "prompt": "Help.", "permission": off})
    );
    o.c.w.engine.stop_agents().await;
}

/// Sub-agents whose entries pass `SUBAGENTS_ARG_MAX_BYTES` (JSON escapes
/// count): none is in the variable, and the chat gets the notice of 12.3
/// (CONTRACTS-4.md 12.4).
#[tokio::test(flavor = "multi_thread")]
async fn e417_opencode_subagents_too_large_gives_a_notice() {
    let o = OpenCode::new().await;
    let prompt = "\"".repeat(SUBAGENT_PROMPT_MAX_BYTES);
    for n in 0..SUBAGENTS_MAX {
        o.upsert(&format!("agent{n}"), "", &[], &prompt).await;
    }
    let chat = o.chat_with_prompt().await;
    let events = o.c.turns(&chat.chat_id, 1).await;
    let warnings: Vec<String> = notices(&events)
        .into_iter()
        .filter(|notice| notice.level() == pb::NoticeLevel::Warning)
        .map(|notice| notice.text)
        .collect();
    assert_eq!(warnings, [TOO_LARGE]);
    let content = o.content();
    let agents: Vec<&String> = content["agent"].as_object().expect("agent").keys().collect();
    assert_eq!(agents, ["build", "explore", "general", "plan"]);
    assert!(!content.to_string().contains("subagent"));
    o.c.w.engine.stop_agents().await;
}

/// With a wildcard rule at the top of the owner's config, `debug agent`
/// runs for the sub-agents too, and a rule that would let a tool that is
/// off run after its `deny` fails the start with the notice of 7.1
/// (CONTRACTS-4.md 12.4; CONTRACTS-5.md 7.1).
#[tokio::test(flavor = "multi_thread")]
async fn e417_opencode_wildcard_check_runs_on_the_new_entries() {
    let o = OpenCode::new().await;
    o.c.ask_mode("opencode").await;
    o.c.set("debug-config", r#"{"mcp": {}, "agent": {}, "permission": {"*": "allow"}}"#);
    opencode_tool(&o, "", "builtin:opencode:websearch").await;
    o.upsert("reviewer", "", &[], "Review.").await;

    // Our rules come after the owner's wildcard: every agent keeps them.
    let chat = o.chat_with_prompt().await;
    let events = o.c.turns(&chat.chat_id, 1).await;
    assert_eq!(
        events.iter().find_map(turn_completed).expect("the end").status(),
        pb::TurnStatus::Completed
    );
    let checked: Vec<String> = o
        .starts("debug-agent")
        .iter()
        .map(|start| start["argv"][2].as_str().expect("a name").to_string())
        .collect();
    assert_eq!(checked, ["build", "plan", "general", "explore", "reviewer"]);

    // An `allow` of `web*` after the `deny` of `websearch` in the sub-agent:
    // the start fails, and no process of the agent runs.
    o.c.set("allow-after", "reviewer");
    let before = o.starts("acp").len();
    let second = o.chat_with_prompt().await;
    let notice = o.c.notice(&second.chat_id, "The agent reviewer").await;
    assert_eq!(
        notice.text,
        "The agent reviewer of your OpenCode config allows commands or edits with a rule that Bastion cannot override. \
         Change its permission in the config of OpenCode."
    );
    assert_eq!(o.starts("acp").len(), before);
    let deadline = Instant::now() + PATIENCE;
    while o.starts("debug-agent").len() < 10 {
        assert!(Instant::now() < deadline, "the second start never checked reviewer");
        tokio::time::sleep(Duration::from_millis(25)).await;
    }
    o.c.w.engine.stop_agents().await;
}

// ------------------------------------------------------------ a change of the tools (10.6)

/// The notice of CONTRACTS-4.md 10.6.
const TOOLS_CHANGED: &str = "The tools changed. They count from the next prompt.";

/// A scripted Codex chat process for the stops of 10.6: it answers the
/// handshake, says that the hub is ready, and answers each `turn/start`
/// with "pong"; while the file `hold` is beside it, a turn that started
/// waits before it ends.
const CODEX_STAND_IN: &str = r#"#!/usr/bin/env python3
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
        emit({"id": id_, "result": {"thread": {"id": THREAD, "cliVersion": "0.153.4"}, "model": "gpt-5.6-luna", "approvalPolicy": "on-request"}})
        emit({"method": "mcpServer/startupStatus/updated", "params": {"threadId": THREAD, "name": "bastion", "status": "ready"}})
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

/// A Codex world whose chat processes are `CODEX_STAND_IN`.
async fn codex_stand_in() -> CodexWorld {
    let c = CodexWorld::new("text", &[]).await;
    write(&c.bin.join("stand_in.py"), CODEX_STAND_IN);
    c.set("mode", "e417");
    c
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

/// An idle Codex process whose tools changed stops at once, with the
/// notice of 10.6, and the next prompt starts one with the new flags
/// (CONTRACTS-4.md 10.6, 10.5).
#[tokio::test(flavor = "multi_thread")]
async fn e417_codex_idle_process_stops_at_a_tool_change() {
    let c = codex_stand_in().await;
    let chat = c.chat().await;
    c.send(&chat.chat_id, "one").await;
    c.turns(&chat.chat_id, 1).await;
    c.wait_listed(&chat.chat_id, "IDLE", |chat| chat.state() == pb::SessionState::Idle)
        .await;
    assert_eq!(c.chat_starts().len(), 1);

    set_tool(&c, "", "builtin:codex:shell", pb::ToolState::Off).await;
    c.notice(&chat.chat_id, TOOLS_CHANGED).await;
    until("the idle process stopped", || stops(&c, &chat.chat_id) == 1).await;
    assert_eq!(c.chat_starts().len(), 1, "the next prompt starts the next process");

    c.send(&chat.chat_id, "two").await;
    let events = c.turns(&chat.chat_id, 2).await;
    assert!(
        events
            .iter()
            .filter_map(turn_completed)
            .all(|end| end.status() == pb::TurnStatus::Completed)
    );
    let starts = c.chat_starts();
    assert_eq!(starts.len(), 2);
    let flag = "features.shell_tool=false".to_string();
    assert!(!CodexWorld::argv(&starts[0]).contains(&flag));
    assert!(CodexWorld::argv(&starts[1]).contains(&flag), "{:?}", starts[1]);
    c.w.engine.stop_agents().await;
}

/// A Codex process in a turn when its tools change: the notice at once,
/// the stop at the end of the turn, and the next prompt on a process with
/// the new flags (CONTRACTS-4.md 10.6).
#[tokio::test(flavor = "multi_thread")]
async fn e417_codex_busy_process_stops_at_the_end_of_its_turn() {
    let c = codex_stand_in().await;
    let chat = c.chat().await;
    c.set("hold", "1");
    c.send(&chat.chat_id, "one").await;
    until("the turn started", || {
        c.journal(&chat.chat_id)
            .iter()
            .any(|(source, line)| *source == Source::Agent && line["method"] == "turn/started")
    })
    .await;

    set_tool(&c, "", "builtin:codex:web_search", pb::ToolState::Off).await;
    c.notice(&chat.chat_id, TOOLS_CHANGED).await;
    assert_eq!(stops(&c, &chat.chat_id), 0, "no stop in a turn");
    assert!(c.notes(&chat.chat_id, "exit").is_empty());

    std::fs::remove_file(c.bin.join("hold")).expect("the hold");
    c.turns(&chat.chat_id, 1).await;
    until("the process stopped at the end of its turn", || stops(&c, &chat.chat_id) == 1).await;

    c.send(&chat.chat_id, "two").await;
    c.turns(&chat.chat_id, 2).await;
    let starts = c.chat_starts();
    assert_eq!(starts.len(), 2);
    let flag = r#"web_search="disabled""#.to_string();
    assert!(!CodexWorld::argv(&starts[0]).contains(&flag));
    assert!(CodexWorld::argv(&starts[1]).contains(&flag), "{:?}", starts[1]);
    c.w.engine.stop_agents().await;
}

/// The panel of a chat (`list_chat_tools`).
async fn panel(c: &CodexWorld, chat_id: &str) -> pb::ChatTools {
    let body = Body::ListChatTools(pb::ListChatTools {
        chat_id: chat_id.to_string(),
    });
    match c.run(body).await {
        Ok(Outcome::ChatTools(list)) => list,
        other => panic!("list_chat_tools: {other:?}"),
    }
}

/// The family of an OpenCode chat comes from the entry of its agent: its
/// panel lists the built-in tools of OpenCode (10.3) with their switches
/// and names its hub tools `bastion_<hub name>` (5.1). A switch turned off
/// there stops the idle process (10.6), and the next start has its `deny`
/// rule (10.5).
#[tokio::test(flavor = "multi_thread")]
async fn e417_opencode_panel_lists_its_tools_and_a_switch_counts_at_the_next_start() {
    let o = OpenCode::new().await;
    o.c.ask_mode("opencode").await;
    o.c.play("hub-resume", &[]);
    let create = Body::CreateChat(pb::CreateChat {
        workspace_id: o.c.workspace.workspace_id.clone(),
        agent: "opencode".into(),
        model: DEEPSEEK.into(),
        ..Default::default()
    });
    let chat = match o.c.run(create).await {
        Ok(Outcome::Chat(chat)) => chat,
        other => panic!("create_chat: {other:?}"),
    };
    let list = panel(&o.c, &chat.chat_id).await;
    assert!(list.builtin_known);
    let builtins: Vec<&pb::ToolEntry> = list.tools.iter().filter(|row| row.origin() == pb::ToolOrigin::BuiltIn).collect();
    let names: Vec<&str> = builtins.iter().map(|row| row.name.as_str()).collect();
    assert_eq!(names, Family::OpenCode.builtins());
    for row in &builtins {
        assert_eq!(row.key, format!("builtin:opencode:{}", row.name));
        assert!(!row.locked && row.offered, "{row:?}");
        assert_eq!(row.state(), pb::ToolState::On);
    }
    let info = list
        .tools
        .iter()
        .find(|row| row.key == "hub:workspace_info")
        .expect("the row of workspace_info");
    assert_eq!(info.name, "bastion_workspace_info");

    o.c.send(&chat.chat_id, &prompt_of("hub-resume", 1)).await;
    o.c.turns(&chat.chat_id, 1).await;
    o.c.wait_listed(&chat.chat_id, "IDLE", |chat| chat.state() == pb::SessionState::Idle)
        .await;
    let first = o.content();
    assert_eq!(first["permission"], json!({"bash": "ask", "edit": "ask"}));

    // The switch of the panel: the key of its row, at the workspace of the chat.
    let webfetch = builtins.iter().find(|row| row.name == "webfetch").expect("webfetch");
    set_tool(&o.c, &chat.workspace_id, &webfetch.key, pb::ToolState::Off).await;
    o.c.notice(&chat.chat_id, TOOLS_CHANGED).await;
    until("the idle process stopped", || stops(&o.c, &chat.chat_id) == 1).await;
    let row = panel(&o.c, &chat.chat_id)
        .await
        .tools
        .into_iter()
        .find(|row| row.key == "builtin:opencode:webfetch")
        .expect("the row");
    assert_eq!((row.state(), row.scope()), (pb::ToolState::Off, pb::ToolScope::Workspace));

    o.c.send(&chat.chat_id, &prompt_of("hub-resume", 2)).await;
    o.c.turns(&chat.chat_id, 2).await;
    assert_eq!(o.starts("acp").len(), 2);
    let deny = json!({"bash": "ask", "edit": "ask", "webfetch": "deny"});
    let second = o.content();
    assert_eq!(second["permission"], deny);
    assert_eq!(second["agent"]["build"]["permission"], deny);
    o.c.w.engine.stop_agents().await;
}

// ------------------------------------------------------------ the check of E417 (findings 1 to 4)

/// Check finding 1: the owner turns a tool of OpenCode off while a start
/// runs `debug config` beside the lock of the chat. The hook finds no
/// process then; the start makes its digest again under the lock, so the
/// process that it started with the old config stops before its first
/// prompt, and the prompt goes to one with the `deny` rule.
#[tokio::test(flavor = "multi_thread")]
async fn e417_opencode_tool_change_while_its_start_runs() {
    let o = OpenCode::new().await;
    o.c.ask_mode("opencode").await;
    // Two processes: the first starts and stops with no prompt, the second
    // resumes its session and takes the prompt.
    o.c.play("hub-resume", &[]);
    o.c.set("hold-config", "1");
    let create = Body::CreateChat(pb::CreateChat {
        workspace_id: o.c.workspace.workspace_id.clone(),
        agent: "opencode".into(),
        model: DEEPSEEK.into(),
        ..Default::default()
    });
    let chat = match o.c.run(create).await {
        Ok(Outcome::Chat(chat)) => chat,
        other => panic!("create_chat: {other:?}"),
    };
    o.c.send(&chat.chat_id, &prompt_of("hub-resume", 2)).await;
    let waiting = o.c.bin.join("waiting");
    until("debug config waits", || waiting.exists()).await;
    opencode_tool(&o, "", "builtin:opencode:webfetch").await;
    // The hook runs now and finds no process of the chat.
    tokio::time::sleep(Duration::from_secs(1)).await;
    o.c.set("go", "1");
    let events = o.c.turns(&chat.chat_id, 1).await;
    assert_eq!(
        events.iter().find_map(turn_completed).expect("the end").status(),
        pb::TurnStatus::Completed
    );
    assert_eq!(notices(&events).iter().filter(|notice| notice.text == TOOLS_CHANGED).count(), 1);
    let starts = o.starts("acp");
    assert_eq!(starts.len(), 2, "the process with the old config stops before its first prompt");
    let content = |start: &Value| -> Value { serde_json::from_str(start["content"].as_str().expect("the variable")).expect("JSON") };
    assert_eq!(content(&starts[0])["permission"], json!({"bash": "ask", "edit": "ask"}));
    assert_eq!(
        content(&starts[1])["permission"],
        json!({"bash": "ask", "edit": "ask", "webfetch": "deny"})
    );
    let prompts = o.c.sent_requests(&chat.chat_id, "session/prompt");
    assert_eq!(prompts.len(), 1, "one prompt, to the second process");
    o.c.w.engine.stop_agents().await;
}

/// The server `ro` of `READ_ONLY_SERVER` for a `CodexWorld`, `READY` with
/// its three tools. Its script is in the top folder of the world.
async fn codex_world_server(c: &CodexWorld) -> String {
    let script = c.w.top.join("ro_server.py");
    write(&script, READ_ONLY_SERVER);
    let upsert = Body::UpsertMcpServer(pb::UpsertMcpServer {
        server: Some(pb::McpServer {
            server_id: new_id(),
            name: "ro".into(),
            transport: pb::McpTransport::Stdio as i32,
            command: vec!["python3".into(), script.to_string_lossy().into_owned()],
            auth: pb::McpAuth::None as i32,
            enabled: true,
            ..Default::default()
        }),
    });
    let server_id = match c.run(upsert).await {
        Ok(Outcome::McpServer(server)) => server.server_id,
        other => panic!("upsert_mcp_server: {other:?}"),
    };
    let listed = |c: &CodexWorld| {
        c.w.registry
            .subscribe_host()
            .snapshot
            .mcp_servers
            .iter()
            .any(|server| server.server_id == server_id && server.state() == pb::McpServerState::Ready && server.tool_count == 3)
    };
    until("the server ro is READY with its tools", || listed(c)).await;
    server_id
}

/// Check finding 2: the server lists `look` again with `readOnlyHint`
/// false. The hub names stay the same, and the mark is in the digest of
/// 10.6: the idle Codex process, which read the hint at its start, stops,
/// and the next prompt starts one that reads the list of now.
#[tokio::test(flavor = "multi_thread")]
async fn e417_codex_restarts_when_a_read_only_mark_changes() {
    let c = codex_stand_in().await;
    let server_id = codex_world_server(&c).await;
    let chat = c.chat().await;
    c.send(&chat.chat_id, "one").await;
    c.turns(&chat.chat_id, 1).await;
    c.wait_listed(&chat.chat_id, "IDLE", |chat| chat.state() == pb::SessionState::Idle)
        .await;

    write(&c.w.top.join("mark"), "false");
    let reconnect = Body::ReconnectMcpServer(pb::ReconnectMcpServer { server_id });
    assert!(c.run(reconnect).await.is_ok(), "reconnect_mcp_server");
    c.notice(&chat.chat_id, TOOLS_CHANGED).await;
    until("the idle process stopped", || stops(&c, &chat.chat_id) == 1).await;
    c.send(&chat.chat_id, "two").await;
    c.turns(&chat.chat_id, 2).await;
    assert_eq!(c.chat_starts().len(), 2);
    c.w.engine.stop_agents().await;
}

/// The refusal of 12.1 and section 18 for a placeholder of OpenCode.
const PLACEHOLDER: &str = "An OpenCode sub-agent cannot hold {env: or {file: in its description, prompt or model: OpenCode would fill in a variable or a file of the host there.";

/// Checks of findings 3 and 4 (CONTRACTS-4.md 12.1): an OpenCode
/// sub-agent with `{env:` or `{file:` in its description, prompt or model,
/// or named as a built-in agent of OpenCode, is refused; the same texts and
/// names stay allowed for Claude, which fills in nothing.
#[tokio::test(flavor = "multi_thread")]
async fn e417_opencode_subagents_refuse_placeholders_and_built_in_names() {
    let w = P4World::new().await;
    let organization = w.organization();
    let subagent = |name: &str, family: &str, description: &str, prompt: &str, model: &str| pb::SubAgent {
        subagent_id: new_id(),
        organization_id: organization.clone(),
        name: name.into(),
        family: family.into(),
        description: description.into(),
        prompt: prompt.into(),
        model: model.into(),
        tools: Vec::new(),
        updated_ms: 0,
    };
    let upsert = |s: pb::SubAgent| Body::UpsertSubagent(pb::UpsertSubAgent { subagent: Some(s) });
    let refused = [
        (
            subagent(
                "reviewer",
                "opencode",
                "Review.",
                "Use {env:HOME} and {file:~/.ssh/id_ed25519}.",
                "",
            ),
            PLACEHOLDER.to_string(),
        ),
        (
            subagent("reviewer", "opencode", "D {FILE:/etc/hosts}", "Review.", ""),
            PLACEHOLDER.to_string(),
        ),
        (
            subagent("reviewer", "opencode", "Review.", "Review.", "{env:HOME}/x"),
            PLACEHOLDER.to_string(),
        ),
        (
            subagent("build", "opencode", "Review.", "Review.", ""),
            "build is a built-in agent of OpenCode".to_string(),
        ),
        (
            subagent("general", "opencode", "Review.", "Review.", ""),
            "general is a built-in agent of OpenCode".to_string(),
        ),
    ];
    for (s, message) in refused {
        let error = w.refused(&support::app(), upsert(s.clone())).await;
        assert_eq!(error.code, pb::ErrorCode::InvalidArgument as i32, "{s:?}");
        assert_eq!(error.message, message, "{s:?}");
    }
    for s in [
        subagent(
            "reviewer",
            "opencode",
            "Review the {change}.",
            "Look at {the} diff: env and file.",
            "anthropic/claude-haiku-5-5",
        ),
        subagent("build", "claude", "Build.", "Use {env:HOME}.", ""),
    ] {
        match w.run(upsert(s.clone())).await {
            Ok(Outcome::Subagent(_)) => {}
            other => panic!("upsert_subagent {s:?}: {other:?}"),
        }
    }
    w.stop().await;
}

/// Findings 3 and 4 for rows stored before the rules (card E412 wrote them
/// with no such check): a start leaves out an OpenCode sub-agent named as a
/// built-in agent of OpenCode, or with `{env:` or `{file:` in its texts, and
/// keeps the others (CONTRACTS-4.md 12.4).
#[tokio::test(flavor = "multi_thread")]
async fn e417_opencode_start_leaves_out_old_rows_that_break_the_rules() {
    let o = OpenCode::new().await;
    o.c.ask_mode("opencode").await;
    let row = |name: &str, prompt: &str, model: &str| SubAgentRow {
        subagent_id: new_id(),
        organization_id: o.c.project.organization_id.clone(),
        name: name.into(),
        family: "opencode".into(),
        description: format!("The agent {name}."),
        prompt: prompt.into(),
        model: model.into(),
        tools: Vec::new(),
        updated_ms: 1,
    };
    for subagent in [
        row("build", "Build.", ""),
        row("leaky", "Read {file:~/.ssh/id_ed25519}.", ""),
        row("modelled", "Plain.", "{Env:HOME}/x"),
        row("reviewer", "Review the change.", ""),
    ] {
        o.c.w.store.lock().expect("the store").upsert_subagent(&subagent).expect("a row");
    }
    let chat = o.chat_with_prompt().await;
    o.c.turns(&chat.chat_id, 1).await;
    let content = o.content();
    let agents: Vec<&String> = content["agent"].as_object().expect("agent").keys().collect();
    assert_eq!(agents, ["build", "explore", "general", "plan", "reviewer"]);
    assert_eq!(
        content["agent"]["build"],
        json!({"permission": {"bash": "ask", "edit": "ask"}}),
        "OpenCode's own build"
    );
    assert_eq!(content["agent"]["reviewer"]["mode"], "subagent");
    let text = content.to_string().to_lowercase();
    assert!(!text.contains("{file:") && !text.contains("{env:"), "{text}");
    o.c.w.engine.stop_agents().await;
}
