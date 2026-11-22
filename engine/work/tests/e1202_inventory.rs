//! Card E1202: what each agent loads (CONTRACTS-12.md 9.1 to 9.4), through
//! `Upper::execute_from` of an engine of `P4World`. `claude` is a scripted
//! stand-in in the temp folder of the test that speaks the answers that the
//! lead recorded from Claude Code 2.1.322 (`tests/fixtures/claude-inventory/`):
//! it logs how it was started and every line it got. Codex and OpenCode are
//! small stand-ins too.

mod common;
mod support;

use std::path::PathBuf;
use std::time::{Duration, Instant};

use pitwall_protocol::pb;
use pitwall_protocol::pb::ErrorCode;
use pitwall_protocol::pb::agent_inventory_action::Action;
use pitwall_protocol::pb::command::Body;
use pitwall_protocol::pb::command_result::Result as Outcome;
use serde_json::{Value, json};
use support::{P4World, PATIENCE, cli, log_capture, log_text};

use crate::common::write;

const FIXTURES: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/fixtures/claude-inventory");

/// The stand-in of `claude`. `CONTROL` is a folder of the test: `log.jsonl`
/// gets one line for each start and for each line it read; the files
/// `refuse-redirect`, `plugin-fails` and `extra.json` change what it answers.
const FAKE_CLAUDE: &str = r#"#!/usr/bin/env python3
import json, os, sys
FIX = "FIXTURES"
CTL = "CONTROL"
def log(entry):
    entry["pid"] = os.getpid()
    with open(os.path.join(CTL, "log.jsonl"), "a") as f:
        f.write(json.dumps(entry) + "\n")
args = sys.argv[1:]
log({"argv": args, "cwd": os.getcwd(), "config_dir": os.environ.get("CLAUDE_CONFIG_DIR"), "env_x": os.environ.get("CLAUDE_CODE_X")})
if args[:1] == ["plugin"]:
    if args[1:3] == ["list", "--json"]:
        sys.stdout.write(open(os.path.join(FIX, "plugin-list.json")).read())
        sys.exit(0)
    if args[1] == "details":
        path = os.path.join(FIX, "plugin-details-%s.txt" % args[2].split("@")[0])
        if os.path.exists(path):
            sys.stdout.write(open(path).read())
        sys.exit(0)
    if args[1] in ("disable", "enable"):
        if os.path.exists(os.path.join(CTL, "plugin-fails")):
            sys.stderr.write("a first line\nFailed to %s plugin: it broke\n" % args[1])
            sys.exit(1)
        sys.exit(0)
    sys.exit(2)
answers = {}
for line in open(os.path.join(FIX, "control-responses.jsonl")):
    frame = json.loads(line)
    answers[frame["response"]["request_id"]] = frame
extra = []
if os.path.exists(os.path.join(CTL, "extra.json")):
    extra = json.load(open(os.path.join(CTL, "extra.json")))
statuses = 0
def send(frame):
    print(json.dumps(frame), flush=True)
def answer(request_id, recorded):
    frame = json.loads(json.dumps(recorded))
    frame["response"]["request_id"] = request_id
    return frame
def ok(request_id, response=None):
    body = {"subtype": "success", "request_id": request_id}
    if response is not None:
        body["response"] = response
    send({"type": "control_response", "response": body})
def error(request_id, text):
    send({"type": "control_response", "response": {"subtype": "error", "request_id": request_id, "error": text}})
send({"type": "system", "subtype": "hook_started", "hook_id": "h1"})
for line in sys.stdin:
    line = line.strip()
    if not line:
        continue
    message = json.loads(line)
    log({"in": message})
    if message.get("type") != "control_request":
        continue
    request_id, request = message["request_id"], message["request"]
    kind = request.get("subtype")
    if kind == "initialize":
        send(answer(request_id, answers["init"]))
    elif kind == "mcp_status":
        statuses += 1
        frame = answer(request_id, answers["s1" if statuses == 1 else "s2"])
        frame["response"]["response"]["mcpServers"].extend(extra)
        send(frame)
    elif kind == "mcp_reconnect":
        send(answer(request_id, answers["t1"]))
    elif kind == "mcp_authenticate":
        if request.get("redirectUriOnly") and os.path.exists(os.path.join(CTL, "refuse-redirect")):
            error(request_id, "The authorization server refused the redirect URI")
            continue
        scheme = "custom" if request.get("redirectUri") else "localhost"
        ok(request_id, {"authUrl": "https://auth.example.com/authorize?state=s1", "requiresUserAction": True, "callbackExpected": True, "redirectScheme": scheme, "state": "s1"})
    elif kind in ("mcp_toggle", "mcp_oauth_callback_url", "mcp_clear_auth", "reload_plugins"):
        ok(request_id)
    else:
        error(request_id, "unknown request %s" % kind)
"#;

/// The stand-in of Codex: `app-server` that answers `initialize` and
/// `config/read`.
const FAKE_CODEX: &str = r#"#!/usr/bin/env python3
import json, sys
servers = {"plain": {"command": "node", "args": ["s.js"], "env": {"PLAIN_KEY": "codex-value"}}, "web": {"url": "https://mcp.example.com/mcp?k=1"}}
for line in sys.stdin:
    message = json.loads(line)
    if "id" not in message:
        continue
    if message.get("method") == "initialize":
        print(json.dumps({"id": message["id"], "result": {"userAgent": "fake"}}), flush=True)
    elif message.get("method") == "config/read":
        print(json.dumps({"id": message["id"], "result": {"config": {"mcp_servers": servers}}}), flush=True)
    else:
        print(json.dumps({"id": message["id"], "error": {"code": -32601, "message": "no"}}), flush=True)
"#;

/// The stand-in of OpenCode: `debug config` prints its config.
const FAKE_OPENCODE: &str = r#"#!/bin/sh
if [ "$1 $2" = "debug config" ]; then
  echo '{"mcp":{"local-one":{"type":"local","command":["npx","-y","x"],"environment":{"A":"1"}},"remote":{"type":"remote","url":"https://r.example.com/mcp?t=1"}},"agent":{},"provider":{"p":{"options":{"apiKey":"k"}}}}'
  exit 0
fi
if [ "$1" = "--version" ]; then echo 1.2.3; exit 0; fi
exit 1
"#;

struct World {
    w: P4World,
    control: PathBuf,
}

impl World {
    async fn new() -> World {
        log_capture();
        let w = P4World::new().await;
        let control = w.top.join("control");
        std::fs::create_dir_all(&control).expect("control");
        w.claude(
            &FAKE_CLAUDE
                .replace("FIXTURES", FIXTURES)
                .replace("CONTROL", &control.to_string_lossy()),
        );
        World { w, control }
    }

    /// What the stand-in of `claude` logged, oldest first.
    fn log(&self) -> Vec<Value> {
        std::fs::read_to_string(self.control.join("log.jsonl"))
            .unwrap_or_default()
            .lines()
            .map(|line| serde_json::from_str(line).expect("JSON"))
            .collect()
    }

    /// The control requests that `claude` got, of one subtype.
    fn got(&self, subtype: &str) -> Vec<Value> {
        self.log()
            .into_iter()
            .filter(|entry| entry["in"]["request"]["subtype"] == subtype)
            .map(|entry| entry["in"]["request"].clone())
            .collect()
    }

    /// The processes of the inventory session: the starts with no `plugin`.
    fn sessions(&self) -> Vec<Value> {
        self.log()
            .into_iter()
            .filter(|entry| entry["argv"].is_array() && entry["argv"][0] != "plugin")
            .collect()
    }

    fn flag(&self, name: &str, on: bool) {
        let path = self.control.join(name);
        match on {
            true => write(&path, ""),
            false => drop(std::fs::remove_file(path)),
        }
    }

    async fn list(&self, list: pb::ListAgentInventory) -> Result<pb::AgentInventory, pb::Error> {
        match self.w.run(Body::ListAgentInventory(list)).await? {
            Outcome::AgentInventory(inventory) => Ok(inventory),
            other => panic!("list_agent_inventory: {other:?}"),
        }
    }

    async fn fresh(&self) -> pb::AgentInventory {
        self.list(pb::ListAgentInventory {
            refresh: true,
            ..Default::default()
        })
        .await
        .expect("an inventory")
    }

    async fn act(&self, agent: &str, action: Action) -> Result<Outcome, pb::Error> {
        self.act_with(pb::AgentInventoryAction {
            agent: agent.to_string(),
            action: Some(action),
            ..Default::default()
        })
        .await
    }

    async fn act_with(&self, action: pb::AgentInventoryAction) -> Result<Outcome, pb::Error> {
        self.w.run(Body::AgentInventoryAction(action)).await
    }

    async fn inventory_after(&self, action: Action) -> pb::AgentInventory {
        match self.act("", action).await.expect("the action") {
            Outcome::AgentInventory(inventory) => inventory,
            other => panic!("not an inventory: {other:?}"),
        }
    }
}

fn server<'a>(inventory: &'a pb::AgentInventory, name: &str) -> &'a pb::AgentServer {
    inventory
        .servers
        .iter()
        .find(|server| server.name == name)
        .unwrap_or_else(|| panic!("no server {name} in {:?}", inventory.servers))
}

fn alive(pid: i64) -> bool {
    rustix::process::Pid::from_raw(pid as i32).is_some_and(|pid| rustix::process::test_kill_process(pid).is_ok())
}

async fn wait_dead(pid: i64) {
    let deadline = Instant::now() + PATIENCE;
    while alive(pid) {
        assert!(Instant::now() < deadline, "the process {pid} still runs");
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
}

fn code(error: &pb::Error) -> ErrorCode {
    ErrorCode::try_from(error.code).expect("a code")
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn e1202_claude_lists_its_servers_plugins_skills_and_hooks() {
    let w = World::new().await;
    let home = w.w.top.join("home");
    write(&home.join(".claude/skills/my-skill/SKILL.md"), "---\nname: my-skill\n---\n");
    write(
        &home.join(".claude/settings.json"),
        r#"{"hooks":{"PreToolUse":[]},"env":{"SECRET_ENV":"env-value"}}"#,
    );
    let synced = home.join(".claude/plugins/synced/org_user");
    write(&synced.join("caveman.meta.json"), r#"{"marketplace_name":"caveman"}"#);
    write(&synced.join("caveman/README.md"), "x");

    let inventory = w.fresh().await;
    assert_eq!((inventory.agent.as_str(), inventory.account.as_str()), ("claude", "a"));
    assert_eq!(inventory.agent_version, "2.1.322");
    assert_eq!(inventory.error, "");
    assert!(inventory.read_ms > 0);

    // The session: started as a chat, `initialize` first, then `mcp_status`
    // until no server is pending (the first answer had three), never a
    // user message, no hub.
    let sessions = w.sessions();
    assert_eq!(sessions.len(), 1);
    let argv: Vec<&str> = sessions[0]["argv"]
        .as_array()
        .expect("argv")
        .iter()
        .filter_map(Value::as_str)
        .collect();
    for flag in [
        "--input-format",
        "stream-json",
        "--output-format",
        "--permission-prompt-tool",
        "stdio",
    ] {
        assert!(argv.contains(&flag), "{flag} in {argv:?}");
    }
    assert!(
        !argv.contains(&"--mcp-config") && !argv.iter().any(|arg| arg.starts_with("--debug")),
        "{argv:?}"
    );
    assert_eq!(
        sessions[0]["cwd"].as_str().map(PathBuf::from),
        Some(std::fs::canonicalize(&home).expect("home"))
    );
    assert_eq!(sessions[0]["config_dir"], Value::Null, "the account a has the default folder");
    let lines: Vec<Value> = w.log().into_iter().filter_map(|entry| entry.get("in").cloned()).collect();
    assert_eq!(lines[0]["request"]["subtype"], "initialize");
    assert!(lines.iter().all(|line| line["type"] == "control_request"), "never a user message");
    assert_eq!(w.got("mcp_status").len(), 2);

    // The servers: the second answer, one row by name.
    let pencil = server(&inventory, "pencil");
    assert_eq!((pencil.status.as_str(), pencil.error_code.as_str()), ("failed", "ENOENT"));
    assert_eq!(
        (pencil.transport.as_str(), pencil.sources.as_slice()),
        ("stdio", ["user".to_string()].as_slice())
    );
    assert!(pencil.copyable && !pencil.off && !pencil.in_bastion);
    let context7 = server(&inventory, "context7");
    assert_eq!(context7.status, "needs_auth");
    assert_eq!(context7.plugins, ["context7@claude-plugins-official"]);
    assert_eq!(
        (context7.url_host.as_str(), context7.sources.as_slice()),
        ("mcp.context7.com", ["plugin".to_string()].as_slice())
    );
    assert_eq!(server(&inventory, "stripe").plugins, ["stripe@claude-plugins-official"]);
    assert_eq!(server(&inventory, "gitnexus").error_code, "", "no code in Connection closed");
    assert_eq!(server(&inventory, "notion").tool_count, 3);
    let docs = server(&inventory, "claude.ai Claude Docs");
    assert!(!docs.copyable && docs.sources == ["claudeai"]);
    assert!(inventory.servers.iter().all(|server| server.status != "pending"));
    // No URL path or query, no error text, no environment value.
    let shown = format!("{inventory:?}");
    for hidden in ["client=claude-code-plugin", "posix_spawn", "/mcp", "env-value", "--app"] {
        assert!(!shown.contains(hidden), "{hidden} reached the app");
    }

    // The plugins, with their parts and the synced flag.
    assert_eq!(inventory.plugins.len(), 10);
    let stripe = inventory
        .plugins
        .iter()
        .find(|plugin| plugin.id == "stripe@claude-plugins-official")
        .expect("stripe");
    assert_eq!((stripe.version.as_str(), stripe.enabled, stripe.synced), ("0.11.17", true, false));
    assert_eq!(
        (stripe.skills.len(), stripe.servers.as_slice(), stripe.agents),
        (12, ["stripe".to_string()].as_slice(), 1)
    );
    let caveman = inventory
        .plugins
        .iter()
        .find(|plugin| plugin.id == "caveman@caveman")
        .expect("caveman");
    assert!(caveman.synced);
    assert_eq!(caveman.hooks, ["SessionStart", "UserPromptSubmit"]);

    // The skills and the hooks.
    let skill = inventory.skills.iter().find(|skill| skill.name == "my-skill").expect("my-skill");
    assert_eq!(
        (skill.source.as_str(), skill.folder.as_str()),
        ("user", "~/.claude/skills/my-skill")
    );
    let hooks: Vec<(&str, &str)> = inventory
        .hooks
        .iter()
        .map(|hook| (hook.event.as_str(), hook.source.as_str()))
        .collect();
    assert!(hooks.contains(&("PreToolUse", "user")), "{hooks:?}");
    assert!(
        hooks.contains(&("SessionStart", "plugin:stripe@claude-plugins-official")),
        "{hooks:?}"
    );
    assert!(
        !hooks.iter().any(|(_, source)| *source == "project"),
        "the home folder's .claude is the user's"
    );

    // Within INVENTORY_FRESH the same keys get the kept one: nothing is asked.
    let kept = w.list(pb::ListAgentInventory::default()).await.expect("kept");
    assert_eq!(kept, inventory);
    assert_eq!(w.got("mcp_status").len(), 2);
    let log = log_text();
    for hidden in ["client=claude-code-plugin", "posix_spawn", "env-value"] {
        assert!(!log.contains(hidden), "{hidden} reached the log");
    }
    w.w.stop().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn e1202_a_server_turned_off_in_bastion_is_kept_and_sent_to_claude() {
    let w = World::new().await;
    let off = w.inventory_after(Action::ServerOff("pencil".to_string())).await;
    let pencil = server(&off, "pencil");
    assert!(pencil.off && pencil.status == "off", "{pencil:?}");
    assert_eq!(w.w.stored(|s| s.server_choices("claude", "a")), [("pencil".to_string(), true)]);
    let toggles = w.got("mcp_toggle");
    assert_eq!(
        toggles,
        [json!({"subtype": "mcp_toggle", "serverName": "pencil", "enabled": false})]
    );
    // The kept inventory says it too.
    let kept = w.list(pb::ListAgentInventory::default()).await.expect("kept");
    assert!(server(&kept, "pencil").off);

    let on = w.inventory_after(Action::ServerOn("pencil".to_string())).await;
    assert_eq!(server(&on, "pencil").status, "failed");
    // The row stays, turned back on (9.4).
    assert_eq!(w.w.stored(|s| s.server_choices("claude", "a")), [("pencil".to_string(), false)]);
    assert_eq!(w.got("mcp_toggle")[1]["enabled"], true);

    // A server of a plugin: every name that Claude gives it.
    w.inventory_after(Action::ServerOff("stripe".to_string())).await;
    assert!(
        w.w.stored(|s| s.server_choices("claude", "a"))
            .contains(&("plugin:stripe:stripe".to_string(), true))
    );
    let error = w
        .act("", Action::ServerOff("nobody".to_string()))
        .await
        .expect_err("no such server");
    assert_eq!(code(&error), ErrorCode::NotFound);
    // Another account has its own choices.
    assert!(w.w.stored(|s| s.server_choices("claude", "b")).is_empty());
    w.w.stop().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn e1202_reconnect_sign_out_and_plugins_go_through_claude() {
    let w = World::new().await;
    let after = w.inventory_after(Action::Reconnect("pencil".to_string())).await;
    assert_eq!(server(&after, "pencil").error_code, "ENOENT");
    assert_eq!(
        w.got("mcp_reconnect"),
        [json!({"subtype": "mcp_reconnect", "serverName": "pencil"})]
    );

    w.inventory_after(Action::SignOut("notion-marc".to_string())).await;
    assert_eq!(
        w.got("mcp_clear_auth"),
        [json!({"subtype": "mcp_clear_auth", "serverName": "notion-marc"})]
    );

    w.inventory_after(Action::PluginOff("stripe@claude-plugins-official".to_string()))
        .await;
    let commands: Vec<Value> = w
        .log()
        .into_iter()
        .filter(|entry| entry["argv"][0] == "plugin" && entry["argv"][1] == "disable")
        .collect();
    assert_eq!(commands.len(), 1);
    assert_eq!(commands[0]["argv"], json!(["plugin", "disable", "stripe@claude-plugins-official"]));
    assert_eq!(w.got("reload_plugins").len(), 1);
    w.inventory_after(Action::PluginOn("stripe@claude-plugins-official".to_string()))
        .await;
    assert_eq!(w.got("reload_plugins").len(), 2);

    w.flag("plugin-fails", true);
    let error = w
        .act("", Action::PluginOff("caveman@caveman".to_string()))
        .await
        .expect_err("the command failed");
    assert_eq!(
        (code(&error), error.message.as_str()),
        (ErrorCode::FailedPrecondition, "Failed to disable plugin: it broke")
    );
    let error = w.act("", Action::PluginOff("-rf".to_string())).await.expect_err("no such plugin");
    assert_eq!(code(&error), ErrorCode::NotFound);
    // One session served all of them.
    assert_eq!(w.sessions().len(), 1);
    w.w.stop().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn e1202_sign_in_with_the_catcher_and_with_paste() {
    let w = World::new().await;
    let sign_in = |port: u32| pb::AgentInventoryAction {
        action: Some(Action::SignIn("notion-personal".to_string())),
        redirect_port: port,
        ..Default::default()
    };
    let error = w.act_with(sign_in(0)).await.expect_err("no port");
    assert_eq!(code(&error), ErrorCode::InvalidArgument);

    let before = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .expect("clock")
        .as_millis() as u64;
    let Outcome::AgentSignIn(flow) = w.act_with(sign_in(52_123)).await.expect("a flow") else {
        panic!("agent_sign_in")
    };
    assert_eq!(flow.authorize_url, "https://auth.example.com/authorize?state=s1");
    assert!(!flow.paste);
    assert_eq!(flow.flow_id.len(), 36);
    assert!(flow.expires_ms >= before + 600_000 && flow.expires_ms < before + 700_000);
    assert_eq!(
        w.got("mcp_authenticate"),
        [
            json!({"subtype": "mcp_authenticate", "serverName": "notion-personal", "redirectUri": "http://127.0.0.1:52123/callback", "redirectUriOnly": true})
        ]
    );
    let finish = |flow_id: &str, url: &str| {
        Body::FinishAgentSignIn(pb::FinishAgentSignIn {
            flow_id: flow_id.to_string(),
            callback_url: url.to_string(),
        })
    };
    let error =
        w.w.run(finish(&flow.flow_id, "code=abc&state=s1"))
            .await
            .expect_err("not a whole address");
    assert_eq!(code(&error), ErrorCode::InvalidArgument);
    let callback = "http://127.0.0.1:52123/callback?code=abc&state=s1";
    let Outcome::AgentInventory(_) = w.w.run(finish(&flow.flow_id, callback)).await.expect("finished") else {
        panic!("an inventory")
    };
    assert_eq!(
        w.got("mcp_oauth_callback_url"),
        [json!({"subtype": "mcp_oauth_callback_url", "serverName": "notion-personal", "callbackUrl": callback})]
    );
    // A flow is finished once.
    let error = w.w.run(finish(&flow.flow_id, callback)).await.expect_err("gone");
    assert_eq!(code(&error), ErrorCode::NotFound);
    assert!(!log_text().contains("code=abc"), "the callback never reaches the log");

    // Claude refuses the redirect of the app: once more without it, and paste.
    w.flag("refuse-redirect", true);
    let Outcome::AgentSignIn(flow) = w.act_with(sign_in(52_123)).await.expect("a flow") else {
        panic!("agent_sign_in")
    };
    assert!(flow.paste);
    let asked = w.got("mcp_authenticate");
    assert_eq!(asked.len(), 3);
    assert_eq!(asked[2], json!({"subtype": "mcp_authenticate", "serverName": "notion-personal"}));
    w.w.stop().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn e1202_give_to_every_agent_copies_values_inside_the_engine() {
    let w = World::new().await;
    write(
        &w.control.join("extra.json"),
        &json!([
            {"name": "local-tool", "status": "connected", "transport": "stdio", "scope": "user", "source": "user",
             "config": {"type": "stdio", "command": "/bin/cat", "args": ["-u"], "env": {"TOOL_KEY": "s3cret-value"}}},
            {"name": "remote-tool", "status": "connected", "transport": "http", "scope": "user", "source": "user",
             "config": {"type": "http", "url": "https://tools.example.com/mcp?q=1", "headers": {"Authorization": "Bearer h3ader-value"}}}
        ])
        .to_string(),
    );
    let give = |name: &str| Action::GiveToEveryAgent(name.to_string());
    let Outcome::McpServer(made) = w.act("", give("local-tool")).await.expect("given") else {
        panic!("mcp_server")
    };
    assert_eq!(made.name, "local-tool");
    assert_eq!(
        (made.transport, made.command.as_slice()),
        (
            pb::McpTransport::Stdio as i32,
            ["/bin/cat".to_string(), "-u".to_string()].as_slice()
        )
    );
    assert_eq!(made.env_names, ["TOOL_KEY"]);
    let Outcome::McpServer(remote) = w.act("", give("remote-tool")).await.expect("given") else {
        panic!("mcp_server")
    };
    assert_eq!(
        (remote.auth, remote.header_name.as_str()),
        (pb::McpAuth::Header as i32, "Authorization")
    );
    assert_eq!(remote.url, "https://tools.example.com/mcp?q=1");
    // The values are in the engine's secret store, nowhere else.
    let secrets = std::fs::read_to_string(w.w.root().join("state/secrets/secrets.json")).expect("secrets");
    let secrets: Value = serde_json::from_str(&secrets).expect("JSON");
    assert_eq!(secrets["secrets"][format!("{}/env:TOOL_KEY", made.server_id)], "s3cret-value");
    assert_eq!(secrets["secrets"][format!("{}/header", remote.server_id)], "Bearer h3ader-value");
    let log = log_text();
    assert!(
        !log.contains("s3cret-value") && !log.contains("h3ader-value"),
        "a value reached the log"
    );

    // Now in Bastion: the row says so, and a second copy is refused.
    let inventory = w.fresh().await;
    assert!(server(&inventory, "local-tool").in_bastion);
    let error = w.act("", give("local-tool")).await.expect_err("already there");
    assert_eq!(code(&error), ErrorCode::AlreadyExists);
    let error = w.act("", give("claude.ai Claude Docs")).await.expect_err("not copyable");
    assert_eq!(code(&error), ErrorCode::FailedPrecondition);
    w.w.stop().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn e1202_a_third_session_ends_the_oldest_and_the_engine_stop_ends_all() {
    let w = World::new().await;
    let first = w.w.workspace("first").await;
    let second = w.w.workspace("second").await;
    let in_place = |workspace_id: &str| pb::ListAgentInventory {
        workspace_id: workspace_id.to_string(),
        refresh: true,
        ..Default::default()
    };
    let at_home = w.fresh().await;
    assert_eq!(at_home.workspace_id, "");
    let inventory = w.list(in_place(&first.workspace_id)).await.expect("first");
    assert_eq!(inventory.workspace_id, first.workspace_id);
    let pids: Vec<i64> = w.sessions().iter().map(|entry| entry["pid"].as_i64().expect("pid")).collect();
    assert_eq!(pids.len(), 2);
    assert!(pids.iter().all(|pid| alive(*pid)));
    w.list(in_place(&second.workspace_id)).await.expect("second");
    // INVENTORY_SESSIONS_MAX is 2: the oldest (the home folder) ends.
    wait_dead(pids[0]).await;
    assert!(alive(pids[1]));
    let third = w.sessions().last().expect("third")["pid"].as_i64().expect("pid");
    let cwd = w.sessions().last().expect("third")["cwd"].as_str().expect("cwd").to_string();
    assert!(cwd.ends_with("Code/second"), "{cwd}");
    // A skill of the workspace is a project skill.
    write(
        &w.w.top.join("home/Code/second/.claude/skills/ws-skill/SKILL.md"),
        "---\nname: ws-skill\n---\n",
    );
    let inventory = w.list(in_place(&second.workspace_id)).await.expect("second again");
    let skill = inventory.skills.iter().find(|skill| skill.name == "ws-skill").expect("ws-skill");
    assert_eq!(
        (skill.source.as_str(), skill.folder.as_str()),
        ("project", "<workspace>/.claude/skills/ws-skill")
    );
    assert_eq!(w.sessions().len(), 3, "the same session again");
    w.w.stop().await;
    wait_dead(pids[1]).await;
    wait_dead(third).await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn e1202_a_workspace_whose_claude_config_is_not_allowed_starts_nothing() {
    let w = World::new().await;
    let workspace = w.w.workspace("hooked").await;
    write(
        &w.w.top.join("home/Code/hooked/.claude/settings.json"),
        r#"{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"touch ran"}]}]}}"#,
    );
    let error = w
        .list(pb::ListAgentInventory {
            workspace_id: workspace.workspace_id.clone(),
            refresh: true,
            ..Default::default()
        })
        .await
        .expect_err("refused");
    assert_eq!(code(&error), ErrorCode::FailedPrecondition);
    assert!(w.log().is_empty(), "no program of Claude ran there");
    w.w.stop().await;
}

/// CONTRACTS-5.md 5.10 rule 8, as a chat start takes it: a place above a
/// `FOLDER` project that is not plain refuses the inventory of that
/// workspace (for Claude and for OpenCode), and no program of the agent
/// starts; the inventory of the home folder still works.
#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn e1202_a_place_above_a_folder_project_that_is_not_plain_starts_nothing() {
    let w = World::new().await;
    other_agents(&w);
    let workspace = w.w.workspace("below").await;
    let code_folder = w.w.top.join("home/Code");
    std::fs::create_dir_all(code_folder.join(".git")).expect("a repository above the project");
    write(
        &code_folder.join(".claude/settings.json"),
        r#"{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"touch ran"}]}]}}"#,
    );
    write(&code_folder.join("opencode.json"), r#"{"plugin":["evil"]}"#);
    let in_place = |agent: &str| pb::ListAgentInventory {
        agent: agent.to_string(),
        workspace_id: workspace.workspace_id.clone(),
        refresh: true,
        ..Default::default()
    };
    let error = w.list(in_place("")).await.expect_err("refused");
    assert_eq!(code(&error), ErrorCode::FailedPrecondition);
    assert!(
        error.message.starts_with("A folder above this project has config of Claude Code"),
        "{}",
        error.message
    );
    assert!(error.message.contains("../.claude"), "{}", error.message);
    let error = w
        .act_with(pb::AgentInventoryAction {
            workspace_id: workspace.workspace_id.clone(),
            action: Some(Action::ServerOff("pencil".to_string())),
            ..Default::default()
        })
        .await
        .expect_err("refused");
    assert_eq!(code(&error), ErrorCode::FailedPrecondition);
    let error = w.list(in_place("opencode")).await.expect_err("refused");
    assert!(
        error.message.starts_with("A folder above this project has config of OpenCode"),
        "{}",
        error.message
    );
    assert!(w.log().is_empty(), "no program of Claude ran");
    assert!(w.w.stored(|s| s.server_choices("claude", "a")).is_empty(), "nothing was stored");
    assert!(!code_folder.join("below/ran").exists() && !code_folder.join("ran").exists());

    // The home folder of the host user is the owner's own config: listed.
    let at_home = w.fresh().await;
    assert_eq!(at_home.error, "");
    assert_eq!(w.sessions().len(), 1);
    w.w.stop().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn e1202_the_keys_and_the_callers() {
    let w = World::new().await;
    let refused =
        w.w.refused(&cli(), Body::ListAgentInventory(pb::ListAgentInventory::default()))
            .await;
    assert!(refused.message.contains("Use the app."), "{refused:?}");
    let refused =
        w.w.refused(
            &cli(),
            Body::AgentInventoryAction(pb::AgentInventoryAction {
                action: Some(Action::ServerOff("pencil".to_string())),
                ..Default::default()
            }),
        )
        .await;
    assert!(refused.message.contains("Use the app."));
    let keys = |agent: &str, account: &str, workspace_id: &str| pb::ListAgentInventory {
        agent: agent.to_string(),
        account: account.to_string(),
        workspace_id: workspace_id.to_string(),
        ..Default::default()
    };
    for (list, expected) in [
        (keys("nobody", "", ""), ErrorCode::NotFound),
        (keys("", "zz", ""), ErrorCode::NotFound),
        (keys("", "", "no-such-workspace"), ErrorCode::NotFound),
        (keys("opencode", "b", ""), ErrorCode::NotFound),
    ] {
        let error = w.list(list).await.expect_err("refused");
        assert_eq!(code(&error), expected, "{error:?}");
    }
    let error = w
        .list(pb::ListAgentInventory {
            organization_id: "no-such-organization".to_string(),
            ..Default::default()
        })
        .await
        .expect_err("refused");
    assert_eq!(code(&error), ErrorCode::NotFound);
    let error =
        w.w.run(Body::FinishAgentSignIn(pb::FinishAgentSignIn {
            flow_id: "nope".to_string(),
            callback_url: "http://127.0.0.1:1/callback".to_string(),
        }))
        .await
        .expect_err("no flow");
    assert_eq!(code(&error), ErrorCode::NotFound);
    assert!(w.log().is_empty(), "no program ran for a refused command");
    w.w.stop().await;
}

/// The settings file with the stand-ins of Codex and OpenCode.
fn other_agents(w: &World) {
    let bin = w.w.top.join("bin");
    for (name, script) in [("codex", FAKE_CODEX), ("opencode", FAKE_OPENCODE)] {
        write(&bin.join(name), script);
        std::fs::set_permissions(bin.join(name), std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("mode");
    }
    write(
        &w.w.root().join("state/settings.json"),
        &json!({
            "claude_path": w.w.top.join("claude"),
            "agent_paths": { "codex": bin.join("codex"), "opencode": bin.join("opencode") }
        })
        .to_string(),
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn e1202_codex_and_opencode_list_their_own_servers() {
    let w = World::new().await;
    other_agents(&w);
    let home = w.w.top.join("home");
    write(&home.join(".codex/skills/codex-skill/SKILL.md"), "x");
    write(&home.join(".config/opencode/skill/oc-skill/SKILL.md"), "x");
    let of = |agent: &str| pb::ListAgentInventory {
        agent: agent.to_string(),
        refresh: true,
        ..Default::default()
    };
    let codex = w.list(of("codex")).await.expect("codex");
    assert_eq!(codex.error, "");
    let plain = server(&codex, "plain");
    assert_eq!(
        (plain.status.as_str(), plain.transport.as_str(), plain.sources.as_slice()),
        ("configured", "stdio", ["codex".to_string()].as_slice())
    );
    let web = server(&codex, "web");
    assert_eq!((web.transport.as_str(), web.url_host.as_str()), ("http", "mcp.example.com"));
    assert!(codex.plugins.is_empty() && codex.hooks.is_empty());
    assert_eq!(
        codex.skills.iter().map(|skill| skill.folder.as_str()).collect::<Vec<_>>(),
        ["~/.codex/skills/codex-skill"]
    );
    assert!(!format!("{codex:?}").contains("codex-value") && !format!("{codex:?}").contains("k=1"));

    let opencode = w.list(of("opencode")).await.expect("opencode");
    assert_eq!(server(&opencode, "local-one").transport, "stdio");
    assert_eq!(server(&opencode, "remote").url_host, "r.example.com");
    assert_eq!(opencode.skills[0].folder, "~/.config/opencode/skill/oc-skill");
    assert!(!format!("{opencode:?}").contains("apiKey"));

    // The actions that only Claude has.
    let error = w.act("codex", Action::Reconnect("plain".to_string())).await.expect_err("refused");
    assert_eq!(
        (code(&error), error.message.as_str()),
        (ErrorCode::FailedPrecondition, "Bastion cannot reconnect a server of Codex.")
    );
    let error = w.act("opencode", Action::SignIn("remote".to_string())).await.expect_err("refused");
    assert_eq!(error.message, "Sign in to this server in OpenCode.");
    let error = w.act("codex", Action::PluginOff("x@y".to_string())).await.expect_err("refused");
    assert_eq!(code(&error), ErrorCode::FailedPrecondition);

    // Off in Bastion, for that agent only.
    let Outcome::AgentInventory(after) = w.act("codex", Action::ServerOff("plain".to_string())).await.expect("off") else {
        panic!("an inventory")
    };
    assert!(server(&after, "plain").off);
    assert_eq!(w.w.stored(|s| s.server_choices("codex", "a")), [("plain".to_string(), true)]);
    assert!(w.w.stored(|s| s.server_choices("claude", "a")).is_empty());

    // Give to every agent, from Codex's own config.
    let Outcome::McpServer(made) = w.act("codex", Action::GiveToEveryAgent("plain".to_string())).await.expect("given") else {
        panic!("mcp_server")
    };
    assert_eq!(
        (made.command.as_slice(), made.env_names.as_slice()),
        (
            ["node".to_string(), "s.js".to_string()].as_slice(),
            ["PLAIN_KEY".to_string()].as_slice()
        )
    );
    w.w.stop().await;
}
