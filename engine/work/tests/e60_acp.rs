//! Tests of card E60, round 2: an OpenCode chat through the whole engine
//! (CONTRACTS-5.md section 7), with the replay agent of
//! `tests/opencode-acp/`: the ACP rows of test 11 (19.2), the project's own
//! config of OpenCode (5.10), `list_models` (11.2), and each wait of
//! section 20 that this card owns, at its limit, with a stand-in and the
//! short waits of `Engine::set_agent_waits`.
//!
//! The program of the agent `opencode` (`agent_paths.opencode`) is one
//! wrapper for the whole test binary, written once into the temp folder of
//! the target and run once before any engine starts: on this Mac a new
//! executable takes seconds to start the first time, and that is no limit
//! of the engine. The wrapper finds the files of its test beside the root
//! of the engine (`<top>/bin`, from `BASTION_PROJECT_ROOT`): it writes each
//! start into `opencode-starts.jsonl` (its arguments, its folder, its
//! process ID, its `OPENCODE_` and `BASTION_` variables and the names of
//! all of them), answers `debug config` and `debug agent` (or never ends,
//! with a background child in its group), counts the starts of `acp` and
//! gives `--process <n>` to the replay agent, or plays a stand-in.

mod common;

use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::sync::OnceLock;
use std::time::{Duration, Instant};

use common::archive_world::{archive, choices, in_state, preview};
use common::codex_world::{CodexWorld, approvals, items, notices, turn_completed};
use common::engine_world::PATIENCE;
use common::write;
use bastion_core::limits::JOURNAL_SEGMENT_MAX_BYTES;
use bastion_protocol::pb;
use bastion_protocol::pb::agent_event::Body as EventBody;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_work::chats::AgentWaits;
use serde_json::{Value, json};

const DEEPSEEK: &str = "opencode/deepseek-v4.1-flash-free";

const SERVERS_OFF: &str = "Your own MCP servers of OpenCode are off in a Bastion chat. The tools of Bastion are on.";

/// The program of the agent `opencode` in a test.
const WRAPPER: &str = r#"#!/usr/bin/env python3
import json, os, subprocess, sys, time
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
def released():
    while not os.path.exists(os.path.join(here, "release")):
        time.sleep(0.05)
def hang():
    # A command that never ends, with a background child in its group: the
    # stop of the engine must reach both.
    child = subprocess.Popen(["/bin/sleep", "120"], stdin=subprocess.DEVNULL,
                             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    with open(os.path.join(here, "group-" + kind), "w") as f:
        f.write("%d %d" % (os.getpid(), child.pid))
    time.sleep(120)
# `acp` for OpenCode; no argument for a plain ACP agent (7.1).
kind = "acp" if args[:1] in ([], ["acp"]) else "-".join(args[:2])
with open(os.path.join(here, "opencode-starts.jsonl"), "a") as f:
    env = {k: v for k, v in os.environ.items() if k.startswith(("OPENCODE_", "BASTION_"))}
    f.write(json.dumps({"kind": kind, "argv": args, "cwd": os.getcwd(), "pid": os.getpid(), "env": env,
                        "names": sorted(os.environ)}) + "\n")
mode = read("mode")
if kind == "debug-config":
    if mode == "hang-config":
        hang()
    if mode == "slow-config":
        released()
    if mode == "writes-at-start":
        # OpenCode writes into `.opencode/` when it loads a plugin (5.10 rule 7).
        with open(os.path.join(".opencode", "package.json"), "w") as f:
            f.write("{}\n")
    print(read("debug-config", '{"mcp": {"gitnexus": {"type": "local"}}, "agent": {}}'))
    sys.exit(0)
if kind == "debug-agent":
    if mode == "hang-agent":
        hang()
    print(read("debug-agent", '{"permission": [{"permission": "bash", "pattern": "*", "action": "ask"}, {"permission": "edit", "pattern": "*", "action": "ask"}]}'))
    sys.exit(0)
if kind != "acp":
    sys.exit(2)
n = int(read("count", "0")) + 1
with open(os.path.join(here, "count"), "w") as f:
    f.write(str(n))
STANDS_IN = ("silent", "no-session", "no-config", "no-cancel", "held-prompt", "v2", "logged-out",
             "config-error", "resume-refused", "ends-early", "no-options", "stand-in", "ask-always",
             "prompt-logged-out", "late-config", "pad")
if mode in STANDS_IN:
    # A stand-in that leaves one answer out, gives an error answer, holds a
    # prompt or a model change until the test writes the file `release`,
    # asks for an approval, or prints much after its session.
    current = "a/one"
    def options():
        return [{"id": "model", "category": "model", "currentValue": current,
                 "options": [{"value": "a/one", "name": "One"}, {"value": "a/two", "name": "Two"}]}]
    asked = None
    for line in sys.stdin:
        message = json.loads(line)
        method, id_ = message.get("method"), message.get("id")
        if method is None and asked is not None and id_ == 0:
            # The answer of the owner: the turn ends.
            print(json.dumps({"jsonrpc": "2.0", "id": asked, "result": {"stopReason": "end_turn"}}), flush=True)
            asked = None
            continue
        if method is None or id_ is None or mode == "silent":
            continue
        result, error = None, None
        if method == "initialize":
            if mode == "ends-early":
                sys.exit(4)
            capabilities = {"sessionCapabilities": {"resume": {}}} if mode == "resume-refused" else {"loadSession": True}
            result = {"protocolVersion": 2 if mode == "v2" else 1, "agentCapabilities": capabilities}
            if mode == "logged-out":
                result, error = None, "Authentication required: run opencode auth login"
        elif method == "session/new" and mode != "no-session":
            result = {"sessionId": "s1"} if mode == "no-options" else {"sessionId": "s1", "configOptions": options()}
        elif method == "session/resume" and mode == "resume-refused":
            error = "Session not found: s1"
        elif method == "session/set_config_option" and mode == "config-error":
            error = "Invalid value for the option model"
        elif method == "session/set_config_option" and mode not in ("no-config", "no-session"):
            if mode == "late-config":
                released()
            current = message["params"]["value"]
            result = {"configOptions": options()}
        elif method == "session/prompt" and mode == "ask-always":
            # Only `allow_always` and `reject_once`, as a second ACP agent can.
            asked = id_
            print(json.dumps({"jsonrpc": "2.0", "id": 0, "method": "session/request_permission", "params": {
                "sessionId": "s1",
                "toolCall": {"toolCallId": "call_1", "title": "ls", "kind": "execute", "status": "pending",
                             "rawInput": {"command": "ls"}},
                "options": [{"optionId": "always", "kind": "allow_always", "name": "Always allow"},
                            {"optionId": "reject", "kind": "reject_once", "name": "Reject"}]}}), flush=True)
            continue
        elif method == "session/prompt" and mode == "prompt-logged-out":
            error = "Unauthorized: run opencode auth login"
        elif method == "session/prompt" and mode != "no-cancel":
            if mode == "held-prompt":
                released()
            result = {"stopReason": "end_turn"}
        else:
            continue
        answer = {"result": result} if error is None else {"error": {"code": -32000, "message": error}}
        print(json.dumps(dict({"jsonrpc": "2.0", "id": id_}, **answer)), flush=True)
        if mode == "pad" and method == "session/new":
            # After its session, lines that end just past a segment of the
            # journal (JOURNAL_SEGMENT_MAX_BYTES, 64 MiB): the next record
            # opens a new segment file.
            for _ in range(16):
                sys.stdout.write("x" * 4194304 + "\n")
            sys.stdout.flush()
    sys.exit(0)
python = sys.executable
os.execv(python, [python, REPLAY, "--fixture", read("fixture"), "--process", str(n)])
"#;

/// The one wrapper of the test binary: written when its text changed, and
/// run once, so that no wait of a test pays for the first start of a new
/// executable.
fn wrapper() -> &'static Path {
    static WRAPPER_PATH: OnceLock<PathBuf> = OnceLock::new();
    WRAPPER_PATH.get_or_init(|| {
        let replay = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../tests/opencode-acp/replay_agent.py");
        let replay = std::fs::canonicalize(replay).expect("the replay agent");
        let text = WRAPPER.replace("REPLAY_AGENT", &replay.to_string_lossy());
        let path = Path::new(env!("CARGO_TARGET_TMPDIR")).join("e60-opencode");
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

/// A wait at its limit that the agent must also pass once before it (the
/// handshake, or `debug config`): room for a start of Python on a loaded
/// Mac. The test is of the limit of the engine, not of the speed of the Mac.
const ROOM: Duration = Duration::from_secs(5);

/// What a wait at its limit may take above it on a loaded Mac: the upper
/// bound of each test of a wait is the short wait plus this. For
/// `AGENT_INIT_MAX` (180 s), `AGENT_INIT_WAIT` (60 s) and
/// `AGENT_INTERRUPT_WAIT` (15 s) a start that waited the contract's number
/// in place of `agent_waits()` fails the test; `AGENT_STATUS_WAIT` (10 s)
/// has the bound `STATUS_BOUND` in its two tests.
const LOAD: Duration = Duration::from_secs(10);

/// The upper bound of the two tests of `AGENT_STATUS_WAIT`: below its 10
/// seconds, so a wait of the contract's number in place of the short one
/// of the test fails them (E61 item 21).
const STATUS_BOUND: Duration = Duration::from_millis(9_500);

/// Short waits for one wait at its limit; the others stay long.
fn short(edit: impl FnOnce(&mut AgentWaits)) -> AgentWaits {
    let mut waits = AgentWaits::default();
    edit(&mut waits);
    waits
}

/// An engine with a git project and a workspace, and the wrapper as the
/// program of `opencode`.
struct Acp {
    c: CodexWorld,
}

impl Acp {
    async fn new(fixture: &str) -> Acp {
        let program = wrapper();
        let c = CodexWorld::new(fixture, &[]).await;
        write(
            &c.w.top.join("root/state/settings.json"),
            &json!({ "agent_paths": { "codex": c.bin.join("codex"), "opencode": program } }).to_string(),
        );
        Acp { c }
    }

    /// A chat of an agent with a model (empty: the agent's own).
    async fn chat_of(&self, agent: &str, model: &str) -> pb::Chat {
        let create = Body::CreateChat(pb::CreateChat {
            workspace_id: self.c.workspace.workspace_id.clone(),
            agent: agent.to_string(),
            model: model.to_string(),
            ..Default::default()
        });
        match self.c.run(create).await {
            Ok(Outcome::Chat(chat)) => chat,
            other => panic!("create_chat: {other:?}"),
        }
    }

    /// An OpenCode chat with a model (the one of the recordings, or empty).
    async fn chat_with(&self, model: &str) -> pb::Chat {
        self.chat_of("opencode", model).await
    }

    /// A plain ACP agent (no flavor) named "Plain" whose command is
    /// `command` alone. `installed`: its program is the wrapper, beside
    /// those of `codex` and `opencode`; else 3.4 finds none.
    async fn add_plain(&self, agent_id: &str, command: &str, installed: bool) {
        let plain = pb::Agent {
            agent_id: agent_id.into(),
            kind: pb::AgentKind::Acp as i32,
            name: "Plain".into(),
            command: vec![command.into()],
            ..Default::default()
        };
        assert!(matches!(
            self.c.run(Body::UpsertAgent(pb::UpsertAgent { agent: Some(plain) })).await,
            Ok(Outcome::Agent(_))
        ));
        if installed {
            let file = self.c.w.top.join("root/state/settings.json");
            let mut settings: Value = serde_json::from_str(&std::fs::read_to_string(&file).expect("the settings")).expect("JSON");
            settings["agent_paths"][agent_id] = json!(wrapper());
            write(&file, &settings.to_string());
        }
    }

    async fn chat(&self) -> pb::Chat {
        self.chat_with(DEEPSEEK).await
    }

    /// The starts of the wrapper of one kind: `acp`, `debug-config`,
    /// `debug-agent`.
    fn starts(&self, kind: &str) -> Vec<Value> {
        std::fs::read_to_string(self.c.bin.join("opencode-starts.jsonl"))
            .unwrap_or_default()
            .lines()
            .map(|line| serde_json::from_str::<Value>(line).expect("JSON"))
            .filter(|start| kind.is_empty() || start["kind"] == kind)
            .collect()
    }

    /// The prompts of a recording, in order.
    fn prompts(fixture: &str, process: u64) -> Vec<String> {
        let path = Path::new(env!("CARGO_MANIFEST_DIR")).join(format!("../../tests/fixtures/opencode-acp/{fixture}.sent.jsonl"));
        std::fs::read_to_string(path)
            .expect("the recording")
            .lines()
            .map(|line| serde_json::from_str::<Value>(line).expect("JSON"))
            .filter(|line| line["p"] == process)
            .map(|line| serde_json::from_str::<Value>(line["line"].as_str().expect("line")).expect("JSON"))
            .filter(|line| line["method"] == "session/prompt")
            .map(|line| line["params"]["prompt"][0]["text"].as_str().expect("text").to_string())
            .collect()
    }

    fn texts(events: &[pb::AgentEvent]) -> Vec<String> {
        items(events)
            .into_iter()
            .filter(|item| item.kind() == pb::ItemKind::AssistantText)
            .map(|item| item.text)
            .collect()
    }

    fn calls(events: &[pb::AgentEvent]) -> Vec<pb::Item> {
        items(events)
            .into_iter()
            .filter(|item| item.kind() == pb::ItemKind::ToolCall)
            .collect()
    }

    /// The sent lines with a method, in order.
    fn methods(&self, chat_id: &str) -> Vec<String> {
        self.c
            .sent(chat_id)
            .iter()
            .filter_map(|line| line["method"].as_str().map(str::to_string))
            .collect()
    }

    async fn running(&self, chat_id: &str) {
        self.c
            .wait_listed(chat_id, "RUNNING", |chat| chat.state() == pb::SessionState::Running)
            .await;
    }

    async fn update(&self, update: pb::UpdateChat) -> pb::Chat {
        match self.c.run(Body::UpdateChat(update)).await {
            Ok(Outcome::Chat(chat)) => chat,
            other => panic!("update_chat: {other:?}"),
        }
    }

    async fn list_models(&self, chat_id: &str) -> Result<pb::ModelList, pb::Error> {
        let list = Body::ListModels(pb::ListModels {
            chat_id: chat_id.to_string(),
            agent_id: String::new(),
        });
        match self.c.run(list).await {
            Ok(Outcome::Models(models)) => Ok(models),
            Ok(other) => panic!("list_models: {other:?}"),
            Err(error) => Err(error),
        }
    }

    async fn read_config(&self) -> pb::ProjectConfig {
        let read = Body::ReadProjectConfig(pb::ReadProjectConfig {
            workspace_id: self.c.workspace.workspace_id.clone(),
            kind: pb::AgentKind::Acp as i32,
        });
        match self.c.run(read).await {
            Ok(Outcome::ProjectConfig(shown)) => shown,
            other => panic!("read_project_config: {other:?}"),
        }
    }

    async fn allow_config(&self, digest: &str) {
        let allow = Body::AllowProjectConfig(pb::AllowProjectConfig {
            workspace_id: self.c.workspace.workspace_id.clone(),
            kind: pb::AgentKind::Acp as i32,
            digest: digest.to_string(),
        });
        assert!(matches!(self.c.run(allow).await, Ok(Outcome::Done(_))));
    }

    /// The process IDs that a command of the wrapper that never ends
    /// wrote: its own, and the one of its background child.
    async fn group(&self, kind: &str) -> Vec<i32> {
        let file = self.c.bin.join(format!("group-{kind}"));
        let read = || -> Vec<i32> {
            std::fs::read_to_string(&file)
                .unwrap_or_default()
                .split_whitespace()
                .filter_map(|pid| pid.parse().ok())
                .collect()
        };
        within(STOPPED, "the process IDs of a command", || read().len() == 2).await;
        read()
    }

    /// The notices with this action.
    async fn notices_with(&self, chat_id: &str, action: &str) -> usize {
        notices(&self.c.events(chat_id).await)
            .iter()
            .filter(|notice| notice.action == action)
            .count()
    }
}

/// True while the process lives.
fn alive(pid: i32) -> bool {
    rustix::process::Pid::from_raw(pid).is_some_and(|pid| rustix::process::test_kill_process(pid).is_ok())
}

/// Waits until `done` holds, at most `limit`.
async fn within(limit: Duration, what: &str, done: impl Fn() -> bool) {
    let deadline = Instant::now() + limit;
    while !done() {
        assert!(Instant::now() < deadline, "never in {limit:?}: {what}");
        tokio::time::sleep(Duration::from_millis(25)).await;
    }
}

/// The stop of the driver (end of input, `SIGTERM` after `AGENT_STOP_WAIT`,
/// `SIGKILL` after `AGENT_KILL_WAIT`), with room for a loaded Mac; far
/// below the 120 seconds of a command that never ends.
const STOPPED: Duration = Duration::from_secs(20);

// ------------------------------------------------------------ the rows of 19.2

/// `text`: the session, "pong", `COMPLETED`, `IDLE`; the command line and
/// the environment of 7.1, `debug config` before the agent, the
/// instruction file, the handshake of 7.2 with the hub entry, and the line
/// of 7.1 in the chat.
#[tokio::test(flavor = "multi_thread")]
async fn e60_text_answers_pong_with_the_process_of_7_1() {
    let a = Acp::new("text").await;
    a.c.ask_mode("opencode").await;
    let chat = a.chat().await;
    assert_eq!(chat.agent, "opencode");
    a.c.send(&chat.chat_id, &Acp::prompts("text", 1)[0]).await;
    let events = a.c.turns(&chat.chat_id, 1).await;
    let started = events
        .iter()
        .find_map(|event| match &event.body {
            Some(EventBody::SessionStarted(started)) => Some(started.clone()),
            _ => None,
        })
        .expect("session_started");
    assert_eq!(started.native_session_id, "ses_e2fa67ab5ffe7fNyP9WfSsYc53");
    assert_eq!(Acp::texts(&events), ["pong"]);
    assert_eq!(
        events.iter().find_map(turn_completed).expect("the end").status(),
        pb::TurnStatus::Completed
    );
    a.c.wait_listed(&chat.chat_id, "IDLE", |chat| chat.state() == pb::SessionState::Idle)
        .await;
    assert_eq!(a.c.listed(&chat.chat_id).native_session_id, started.native_session_id);
    let infos: Vec<pb::Notice> = notices(&events).into_iter().filter(|notice| notice.text == SERVERS_OFF).collect();
    assert_eq!(infos.len(), 1);
    assert_eq!(infos[0].level(), pb::NoticeLevel::Info);

    // 7.1: `debug config` with no variable of the engine, then `acp` with it.
    let all = a.starts("");
    let kinds: Vec<&str> = all.iter().map(|start| start["kind"].as_str().unwrap_or_default()).collect();
    assert_eq!(kinds, ["debug-config", "acp"], "no `debug agent`: no wildcard rule");
    let folder = std::fs::canonicalize(a.c.folder()).expect("canonical");
    for start in &all {
        assert_eq!(start["cwd"], folder.to_string_lossy().as_ref());
        for name in start["names"].as_array().expect("names") {
            let name = name.as_str().expect("a name");
            assert!(
                !name.starts_with("OPENCODE_") || ["OPENCODE_CONFIG", "OPENCODE_CONFIG_DIR", "OPENCODE_CONFIG_CONTENT"].contains(&name),
                "{name} of the engine reached the agent"
            );
        }
        assert_eq!(start["env"]["BASTION_WORKSPACE"], a.c.workspace.name);
    }
    assert_eq!(all[0]["argv"], json!(["debug", "config"]));
    assert!(all[0]["env"].get("OPENCODE_CONFIG_CONTENT").is_none());
    assert_eq!(all[1]["argv"], json!(["acp"]), "no argument is added");
    let content: Value = serde_json::from_str(all[1]["env"]["OPENCODE_CONFIG_CONTENT"].as_str().expect("the variable")).expect("JSON");
    assert_eq!(content["mcp"], json!({"gitnexus": {"enabled": false}}));
    assert_eq!(content["permission"], json!({"bash": "ask", "edit": "ask"}));
    let agents: Vec<&String> = content["agent"].as_object().expect("agent").keys().collect();
    assert_eq!(agents, ["build", "explore", "general", "plan"]);
    let file = a.c.w.top.join("root/state/chats").join(&chat.chat_id).join("instruction.md");
    assert_eq!(content["instructions"], json!([file.to_string_lossy()]));
    let meta = std::fs::metadata(&file).expect("the instruction file");
    assert_eq!(meta.permissions().mode() & 0o777, 0o600);
    assert!(std::fs::read_to_string(&file).expect("read").contains(&a.c.workspace.name));

    // 7.2: the handshake, with the hub entry of section 14.
    assert_eq!(
        a.methods(&chat.chat_id),
        ["initialize", "session/new", "session/set_config_option", "session/prompt"]
    );
    let sent = a.c.sent(&chat.chat_id);
    assert_eq!(sent[0]["params"]["protocolVersion"], 1);
    assert_eq!(sent[0]["params"]["clientInfo"]["name"], "bastion");
    assert_eq!(sent[1]["params"]["cwd"], a.c.folder().to_string_lossy().as_ref());
    let hub = &sent[1]["params"]["mcpServers"][0];
    assert_eq!(hub["name"], "bastion");
    assert_eq!(
        hub["args"],
        json!(["--root", a.c.w.top.join("root").to_string_lossy(), "mcp", "--chat", chat.chat_id])
    );
    assert_eq!(
        sent[2]["params"],
        json!({"sessionId": started.native_session_id, "configId": "model", "value": DEEPSEEK})
    );
    assert_eq!(a.starts("acp").len(), 1);
}

/// `permission-allow`: the approval with the choices of the agent;
/// `ALLOW_ONCE` writes the option `once`; the call ends `COMPLETED` with 42.
#[tokio::test(flavor = "multi_thread")]
async fn e60_permission_allow_runs_the_command() {
    let a = Acp::new("permission-allow").await;
    let chat = a.chat().await;
    a.c.send(&chat.chat_id, &Acp::prompts("permission-allow", 1)[0]).await;
    let events =
        a.c.wait(&chat.chat_id, "the approval", |events| !approvals(events).is_empty())
            .await;
    let asked = approvals(&events).remove(0);
    let ids: Vec<&str> = asked.choices.iter().map(|choice| choice.id.as_str()).collect();
    assert_eq!(ids, ["once", "always", "reject"]);
    a.c.answer(&chat.chat_id, &asked.request_id, pb::ApprovalOption::AllowOnce).await;
    let events = a.c.turns(&chat.chat_id, 1).await;
    let answer =
        a.c.sent(&chat.chat_id)
            .into_iter()
            .find(|line| line["id"] == 0 && line.get("result").is_some());
    assert_eq!(
        answer.expect("the answer")["result"],
        json!({"outcome": {"outcome": "selected", "optionId": "once"}})
    );
    let calls = Acp::calls(&events);
    assert_eq!(calls.len(), 1);
    assert_eq!(calls[0].status(), pb::ToolStatus::Completed);
    assert_eq!(calls[0].output.trim(), "42");
    assert_eq!(
        events.iter().find_map(turn_completed).expect("end").status(),
        pb::TurnStatus::Completed
    );
}

/// `permission-deny`: the call `DECLINED`, the turn `COMPLETED`, no text.
#[tokio::test(flavor = "multi_thread")]
async fn e60_permission_deny_declines_and_ends_the_turn_with_no_text() {
    let a = Acp::new("permission-deny").await;
    let chat = a.chat().await;
    a.c.send(&chat.chat_id, &Acp::prompts("permission-deny", 1)[0]).await;
    let events =
        a.c.wait(&chat.chat_id, "the approval", |events| !approvals(events).is_empty())
            .await;
    let asked = approvals(&events).remove(0);
    a.c.answer(&chat.chat_id, &asked.request_id, pb::ApprovalOption::Deny).await;
    let events = a.c.turns(&chat.chat_id, 1).await;
    let answer =
        a.c.sent(&chat.chat_id)
            .into_iter()
            .find(|line| line["id"] == 0 && line.get("result").is_some());
    assert_eq!(answer.expect("the answer")["result"]["outcome"]["optionId"], "reject");
    assert_eq!(Acp::calls(&events)[0].status(), pb::ToolStatus::Declined);
    assert_eq!(
        events.iter().find_map(turn_completed).expect("end").status(),
        pb::TurnStatus::Completed
    );
    assert!(Acp::texts(&events).is_empty());
}

/// `permission-edit`: the error answer of 7.6 to `fs/write_text_file`.
#[tokio::test(flavor = "multi_thread")]
async fn e60_permission_edit_answers_the_write_request_with_an_error() {
    let a = Acp::new("permission-edit").await;
    let chat = a.chat().await;
    a.c.send(&chat.chat_id, &Acp::prompts("permission-edit", 1)[0]).await;
    let events =
        a.c.wait(&chat.chat_id, "the approval", |events| !approvals(events).is_empty())
            .await;
    let asked = approvals(&events).remove(0);
    a.c.answer(&chat.chat_id, &asked.request_id, pb::ApprovalOption::AllowOnce).await;
    let events = a.c.turns(&chat.chat_id, 1).await;
    assert!(
        a.c.sent(&chat.chat_id)
            .contains(&json!({"jsonrpc": "2.0", "id": 1, "error": {"code": -32601, "message": "not supported by this host"}})),
        "{:?}",
        a.c.sent(&chat.chat_id)
    );
    assert!(!a.c.folder().join("hello.txt").exists(), "the engine writes no file");
    assert_eq!(Acp::texts(&events), ["done"]);
    assert_eq!(
        events.iter().find_map(turn_completed).expect("end").status(),
        pb::TurnStatus::Completed
    );
}

/// `cancel`: `session/cancel`, the turn `INTERRUPTED` with the text that
/// came, and the next prompt on the same process.
#[tokio::test(flavor = "multi_thread")]
async fn e60_cancel_keeps_the_text_that_came() {
    let a = Acp::new("cancel").await;
    let chat = a.chat().await;
    let prompts = Acp::prompts("cancel", 1);
    a.c.send(&chat.chat_id, &prompts[0]).await;
    a.running(&chat.chat_id).await;
    a.c.interrupt(&chat.chat_id).await;
    let events = a.c.turns(&chat.chat_id, 1).await;
    assert_eq!(
        a.c.sent_requests(&chat.chat_id, "session/cancel"),
        [json!({"jsonrpc": "2.0", "method": "session/cancel", "params": {"sessionId": "ses_e2fa429efffefx52F0eA1DGqNb"}})]
    );
    assert_eq!(
        events.iter().find_map(turn_completed).expect("end").status(),
        pb::TurnStatus::Interrupted
    );
    let texts = Acp::texts(&events);
    assert_eq!(texts.len(), 1);
    assert!(
        texts[0].starts_with("The history of tea") && texts[0].ends_with(" to process its"),
        "{texts:?}"
    );
    a.c.send(&chat.chat_id, &prompts[1]).await;
    let events = a.c.turns(&chat.chat_id, 2).await;
    assert_eq!(Acp::texts(&events).last().map(String::as_str), Some("pong"));
    assert_eq!(a.starts("acp").len(), 1, "the same process");
}

/// `hub-resume`: `mcpServers` with the hub entry and the hub tool call;
/// after a restart of the engine, process 2: `session/resume` and a prompt
/// on the model that the session kept.
#[tokio::test(flavor = "multi_thread")]
async fn e60_hub_resume_then_a_resume_after_a_restart() {
    let mut a = Acp::new("hub-resume").await;
    a.c.ask_mode("opencode").await;
    let chat = a.chat().await;
    a.c.send(&chat.chat_id, &Acp::prompts("hub-resume", 1)[0]).await;
    let events = a.c.turns(&chat.chat_id, 1).await;
    let calls = Acp::calls(&events);
    assert_eq!(calls.len(), 1);
    assert_eq!(calls[0].name, "mcp__bastion__workspace_info");
    assert_eq!(calls[0].status(), pb::ToolStatus::Completed);
    assert!(approvals(&events).is_empty(), "an MCP tool runs with no question");
    assert_eq!(Acp::texts(&events), ["Branch: quince-branch; code word: quince-41."]);
    let session = "ses_e2f21a4eeffewnpUFLRsL0OAbR";
    assert_eq!(a.c.listed(&chat.chat_id).native_session_id, session);

    a.c.w.restart(true).await;
    a.c.send(&chat.chat_id, &Acp::prompts("hub-resume", 2)[0]).await;
    let events = a.c.turns(&chat.chat_id, 2).await;
    assert_eq!(Acp::texts(&events).last().map(String::as_str), Some("quince-branch quince-41"));
    let resumed = a.c.sent_requests(&chat.chat_id, "session/resume");
    assert_eq!(resumed.len(), 1);
    assert_eq!(resumed[0]["params"]["sessionId"], session);
    assert_eq!(resumed[0]["params"]["cwd"], a.c.folder().to_string_lossy().as_ref());
    assert_eq!(resumed[0]["params"]["mcpServers"][0]["name"], "bastion");
    assert_eq!(
        a.c.sent_requests(&chat.chat_id, "session/set_config_option").len(),
        1,
        "the session kept its model"
    );
    assert_eq!(a.starts("acp").len(), 2);
    let infos = notices(&events).into_iter().filter(|notice| notice.text == SERVERS_OFF).count();
    assert_eq!(infos, 1, "once for each chat");
}

// ------------------------------------------------------------ 5.10

/// The project's own config of OpenCode (19.2): `opencode.json` with a
/// `plugin` key, and a file in `.opencode/plugin/`, are refused with no
/// start of the agent and no `debug config`; a plain `opencode.json` with
/// `.opencode/.gitignore` starts.
#[tokio::test(flavor = "multi_thread")]
async fn e60_the_project_config_of_opencode_is_checked_before_any_program() {
    let a = Acp::new("text").await;
    let folder = a.c.folder();
    write(&folder.join("opencode.json"), r#"{"plugin":["x"]}"#);
    let chat = a.chat().await;
    a.c.send(&chat.chat_id, "Reply with the single word pong").await;
    let notice = a.c.notice(&chat.chat_id, "This workspace has config of OpenCode").await;
    assert_eq!(notice.level(), pb::NoticeLevel::Error);
    assert_eq!(
        (notice.action.as_str(), notice.subject.as_str()),
        ("project_config", "opencode.json")
    );
    assert!(a.starts("").is_empty(), "no `debug config`, no `acp`");
    assert_eq!(a.c.listed(&chat.chat_id).queued, 1, "the prompt stays ACCEPTED");

    write(&folder.join("opencode.json"), r#"{"model":"opencode/x"}"#);
    write(&folder.join(".opencode/plugin/x.ts"), "export default {}\n");
    a.c.retry(&chat.chat_id).await;
    a.c.wait(&chat.chat_id, "a second refusal", |events| {
        notices(events).iter().any(|notice| notice.subject == ".opencode/plugin/")
    })
    .await;
    assert!(a.starts("").is_empty());

    std::fs::remove_dir_all(folder.join(".opencode/plugin")).expect("remove");
    write(&folder.join(".opencode/.gitignore"), "node_modules\n");
    a.c.retry(&chat.chat_id).await;
    let events = a.c.turns(&chat.chat_id, 1).await;
    assert_eq!(Acp::texts(&events), ["pong"]);
    assert_eq!(a.starts("debug-config").len(), 1);
    assert_eq!(a.starts("acp").len(), 1);
}

/// 5.10 rules 5 and 7: allowed by its digest, the start goes on; OpenCode
/// writes into `.opencode/` at that start, and the digest taken again when
/// the session is up covers it: the next start does not ask again.
#[tokio::test(flavor = "multi_thread")]
async fn e60_an_allowed_config_is_taken_again_when_the_session_is_up() {
    // Two processes: the second resumes the session of the first.
    let a = Acp::new("hub-resume").await;
    a.c.set("mode", "writes-at-start");
    write(&a.c.folder().join(".opencode/plugin/x.ts"), "export default {}\n");
    let chat = a.chat().await;
    a.c.send(&chat.chat_id, "Reply with the single word pong").await;
    a.c.notice(&chat.chat_id, "This workspace has config of OpenCode").await;
    let shown = a.read_config().await;
    assert_eq!(shown.digest.len(), 64);
    a.allow_config(&shown.digest).await;
    a.c.retry(&chat.chat_id).await;
    a.c.turns(&chat.chat_id, 1).await;
    assert!(a.c.folder().join(".opencode/package.json").exists());
    assert_ne!(a.read_config().await.digest, shown.digest, "the files changed at the start");

    a.c.stop_chat(&chat.chat_id).await;
    a.c.send(&chat.chat_id, "Reply with the single word pong").await;
    let events = a.c.turns(&chat.chat_id, 2).await;
    let refusals = notices(&events)
        .into_iter()
        .filter(|notice| notice.action == "project_config")
        .count();
    assert_eq!(refusals, 1, "no second question");
    assert_eq!(a.starts("acp").len(), 2);
}

// ------------------------------------------------------------ list_models

/// 11.2: a chat with no process starts one with steps 1 and 2 only, and
/// answers from the list of `session/new`; the model of the chat is set
/// after it, and a prompt then runs on the same process.
#[tokio::test(flavor = "multi_thread")]
async fn e60_list_models_starts_a_process_and_answers_after_step_two() {
    let a = Acp::new("text").await;
    let chat = a.chat().await;
    let models = a.list_models(&chat.chat_id).await.expect("the models");
    assert_eq!(models.models.len(), 15, "the cut list of the recording");
    assert!(models.models.iter().any(|model| model.id == DEEPSEEK));
    assert!(models.models.iter().all(|model| !model.is_default));
    // The newest list: of `session/new` (big-pickle has no effort), or
    // already of the change to the model of the chat that follows it.
    assert!(
        models.efforts.is_empty() || models.efforts == ["low", "high", "max"],
        "{:?}",
        models.efforts
    );
    a.c.send(&chat.chat_id, &Acp::prompts("text", 1)[0]).await;
    let events = a.c.turns(&chat.chat_id, 1).await;
    assert_eq!(Acp::texts(&events), ["pong"]);
    assert_eq!(
        a.methods(&chat.chat_id),
        ["initialize", "session/new", "session/set_config_option", "session/prompt"]
    );
    assert_eq!(a.starts("acp").len(), 1);
    // With a live process: its newest list, with the efforts of the model.
    let models = a.list_models(&chat.chat_id).await.expect("the models");
    assert_eq!(models.efforts, ["low", "high", "max"]);

    // A Claude chat gets the host's list (since 25 Nov 2026).
    let claude = a.chat_of("", "").await;
    let models = a.list_models(&claude.chat_id).await.expect("the host's list");
    let rows: Vec<(&str, &str, &str, bool)> = models
        .models
        .iter()
        .map(|model| (model.id.as_str(), model.name.as_str(), model.note.as_str(), model.is_default))
        .collect();
    assert_eq!(
        rows,
        [
            ("", "Default", "The model of your Claude settings", true),
            ("fable", "Fable 5.2", "For the hardest work", false),
            ("opus", "Opus 5.5", "Deep work", false),
            ("sonnet", "Sonnet 5.5", "Everyday work", false),
            ("haiku", "Haiku 5.5", "Fast and light", false),
        ]
    );
    assert_eq!(models.efforts, ["low", "medium", "high", "xhigh", "max"]);
    assert!(!models.cut);
}

// ------------------------------------------------------------ the waits of section 20

/// `AGENT_STATUS_WAIT` of `debug config` (7.1): no end, the start failed
/// with `retry` at the short wait of the test, no `acp` started, and the
/// command and its background child are gone.
#[tokio::test(flavor = "multi_thread")]
async fn e60_debug_config_that_does_not_end_fails_the_start_at_its_wait() {
    let a = Acp::new("text").await;
    a.c.set("mode", "hang-config");
    let wait = Duration::from_millis(900);
    a.c.w.engine.set_agent_waits(short(|waits| waits.status = wait));
    let chat = a.chat().await;
    let started = Instant::now();
    a.c.send(&chat.chat_id, "one").await;
    let notice =
        a.c.notice(&chat.chat_id, "Bastion could not read the MCP servers of OpenCode.")
            .await;
    let waited = started.elapsed();
    assert!(waited >= wait, "{waited:?}");
    // Below `AGENT_STATUS_WAIT` (10 s): a start that waited the contract's
    // number in place of `agent_waits().status` fails it (E61 item 21).
    assert!(waited < STATUS_BOUND, "{waited:?}");
    assert_eq!(notice.action, "retry");
    assert!(a.starts("acp").is_empty());
    assert_eq!(a.c.listed(&chat.chat_id).queued, 1);
    let group = a.group("debug-config").await;
    assert_eq!(group.len(), 2);
    within(STOPPED, "the end of `debug config` and of its child", || {
        group.iter().all(|pid| !alive(*pid))
    })
    .await;
}

/// `AGENT_STATUS_WAIT` of `debug agent` (7.1): an agent with a wildcard
/// rule, and `debug agent` does not end: `fix_on_host` at the short wait of
/// the test, and the command and its background child are gone.
#[tokio::test(flavor = "multi_thread")]
async fn e60_debug_agent_that_does_not_end_fails_the_start_at_its_wait() {
    let a = Acp::new("text").await;
    a.c.ask_mode("opencode").await;
    a.c.set("mode", "hang-agent");
    a.c.set(
        "debug-config",
        r#"{"mcp": {}, "agent": {"review": {"permission": {"*": "allow"}}}}"#,
    );
    // `debug config` must end within the same wait.
    let wait = ROOM;
    a.c.w.engine.set_agent_waits(short(|waits| waits.status = wait));
    let chat = a.chat().await;
    let started = Instant::now();
    a.c.send(&chat.chat_id, "one").await;
    let notice = a.c.notice(&chat.chat_id, "The agent review of your OpenCode config").await;
    let waited = started.elapsed();
    assert!(waited >= wait, "{waited:?}");
    assert!(waited < STATUS_BOUND, "{waited:?}");
    assert_eq!(notice.action, "fix_on_host");
    let group = a.group("debug-agent").await;
    within(STOPPED, "the end of `debug agent` and of its child", || {
        group.iter().all(|pid| !alive(*pid))
    })
    .await;
    assert_eq!(a.starts("debug-agent")[0]["argv"], json!(["debug", "agent", "review"]));
    let content: Value =
        serde_json::from_str(a.starts("debug-agent")[0]["env"]["OPENCODE_CONFIG_CONTENT"].as_str().expect("set")).expect("JSON");
    assert_eq!(content["agent"]["review"], json!({"permission": {"bash": "ask", "edit": "ask"}}));
    assert!(a.starts("acp").is_empty());
}

/// 7.1: a rule after the `ask` of the engine that allows `git` with no
/// card cannot be overridden: `fix_on_host`, and no `acp`.
#[tokio::test(flavor = "multi_thread")]
async fn e60_an_agent_whose_rules_allow_a_command_does_not_start() {
    let a = Acp::new("text").await;
    a.c.ask_mode("opencode").await;
    a.c.set("debug-config", r#"{"mcp": {}, "agent": {}, "permission": {"*": "allow"}}"#);
    a.c.set(
        "debug-agent",
        r#"{"permission": [{"permission": "bash", "pattern": "*", "action": "ask"}, {"permission": "edit", "pattern": "*", "action": "ask"}, {"permission": "bash", "pattern": "git *", "action": "allow"}]}"#,
    );
    let chat = a.chat().await;
    a.c.send(&chat.chat_id, "one").await;
    let notice = a.c.notice(&chat.chat_id, "of your OpenCode config allows commands or edits").await;
    assert_eq!(notice.action, "fix_on_host");
    // A top-level wildcard: the built-in agents are checked, the first fails.
    assert_eq!(a.starts("debug-agent")[0]["argv"], json!(["debug", "agent", "build"]));
    assert!(a.starts("acp").is_empty());
}

/// `AGENT_INIT_WAIT`: a request of the handshake with no answer.
#[tokio::test(flavor = "multi_thread")]
async fn e60_a_handshake_request_with_no_answer_fails_the_start_at_its_wait() {
    let a = Acp::new("text").await;
    a.c.set("mode", "silent");
    a.c.w.engine.set_agent_waits(short(|waits| waits.init = Duration::from_millis(900)));
    let chat = a.chat().await;
    a.c.send(&chat.chat_id, "one").await;
    let notice = a.c.notice(&chat.chat_id, "OpenCode did not answer initialize in time.").await;
    assert_eq!(notice.action, "retry");
    a.c.wait(&chat.chat_id, "the end of the process", |events| {
        events.iter().any(|event| matches!(event.body, Some(EventBody::SessionExited(_))))
    })
    .await;
    assert_eq!(a.c.notes(&chat.chat_id, "exit")[0]["reason"], "stopped");
    assert_eq!(a.c.listed(&chat.chat_id).queued, 1, "the prompt stays ACCEPTED");
}

/// `AGENT_INIT_MAX` of the start that `list_models` makes (11.2):
/// `session/new` gets no answer; `FAILED_PRECONDITION` with the text of
/// the notice.
#[tokio::test(flavor = "multi_thread")]
async fn e60_list_models_fails_at_the_wait_of_the_whole_handshake() {
    let a = Acp::new("text").await;
    a.c.set("mode", "no-session");
    a.c.w
        .engine
        .set_agent_waits(short(|waits| waits.init_max = Duration::from_millis(1500)));
    let chat = a.chat().await;
    let started = Instant::now();
    let error = a.list_models(&chat.chat_id).await.expect_err("no list");
    let waited = started.elapsed();
    assert!(waited >= Duration::from_millis(1500), "{waited:?}");
    assert!(waited < Duration::from_millis(1500) + LOAD, "{waited:?}");
    assert_eq!(error.code, pb::ErrorCode::FailedPrecondition as i32);
    assert_eq!(error.message, "OpenCode did not finish its start in time.");
    let notice = a.c.notice(&chat.chat_id, "OpenCode did not finish its start in time.").await;
    assert_eq!(notice.action, "retry");
}

/// `AGENT_INIT_WAIT` of a model change after the handshake (11.3): the
/// row goes back to the model that the agent has, with `choose_model`.
#[tokio::test(flavor = "multi_thread")]
async fn e60_a_model_change_with_no_answer_goes_back_at_its_wait() {
    let a = Acp::new("text").await;
    a.c.set("mode", "no-config");
    // Each request of the handshake has the same wait.
    a.c.w.engine.set_agent_waits(short(|waits| waits.init = ROOM));
    let chat = a.chat_with("").await;
    a.c.send(&chat.chat_id, "one").await;
    a.c.turns(&chat.chat_id, 1).await;
    a.c.wait_listed(&chat.chat_id, "IDLE", |chat| chat.state() == pb::SessionState::Idle)
        .await;
    let started = Instant::now();
    let updated = a
        .update(pb::UpdateChat {
            chat_id: chat.chat_id.clone(),
            model: Some("a/two".to_string()),
            ..Default::default()
        })
        .await;
    assert_eq!(updated.model, "a/two", "the row changes at once");
    let notice = a.c.notice(&chat.chat_id, "OpenCode did not take the model a/two.").await;
    let waited = started.elapsed();
    assert!(waited >= ROOM, "{waited:?}");
    assert!(waited < ROOM + LOAD, "{waited:?}");
    assert_eq!(notice.action, "choose_model");
    a.c.wait_listed(&chat.chat_id, "the model of the agent", |chat| chat.model == "a/one")
        .await;
    let asked = a.c.sent_requests(&chat.chat_id, "session/set_config_option");
    assert_eq!(
        asked[0]["params"],
        json!({"sessionId": "s1", "configId": "model", "value": "a/two"})
    );
}

/// `AGENT_INTERRUPT_WAIT`: `session/cancel` is written, the turn does not
/// end, and the process stops; the note `exit` ends the turn.
#[tokio::test(flavor = "multi_thread")]
async fn e60_a_turn_that_does_not_end_after_an_interrupt_stops_the_process() {
    let a = Acp::new("text").await;
    a.c.set("mode", "no-cancel");
    a.c.w
        .engine
        .set_agent_waits(short(|waits| waits.interrupt = Duration::from_millis(900)));
    let chat = a.chat_with("").await;
    a.c.send(&chat.chat_id, "one").await;
    a.running(&chat.chat_id).await;
    let started = Instant::now();
    a.c.interrupt(&chat.chat_id).await;
    let events = a.c.turns(&chat.chat_id, 1).await;
    let waited = started.elapsed();
    assert!(waited >= Duration::from_millis(900), "{waited:?}");
    assert!(waited < Duration::from_millis(900) + LOAD, "{waited:?}");
    assert_eq!(a.c.sent_requests(&chat.chat_id, "session/cancel")[0]["params"]["sessionId"], "s1");
    let ended = events.iter().find_map(turn_completed).expect("end").clone();
    assert_eq!(ended.status(), pb::TurnStatus::Failed);
    assert_eq!(ended.error_category, "process_exit");
    assert_eq!(a.c.notes(&chat.chat_id, "exit")[0]["reason"], "stopped");
}

// ------------------------------------------------------------ more of section 7

/// 7.4 with an approval that waits: the note `approval` (cancelled, by
/// `user`) and the answer `cancelled` first, then `session/cancel`.
#[tokio::test(flavor = "multi_thread")]
async fn e60_an_interrupt_cancels_the_pending_approval_first() {
    let a = Acp::new("permission-allow").await;
    let chat = a.chat().await;
    a.c.send(&chat.chat_id, &Acp::prompts("permission-allow", 1)[0]).await;
    let events =
        a.c.wait(&chat.chat_id, "the approval", |events| !approvals(events).is_empty())
            .await;
    let asked = approvals(&events).remove(0);
    a.c.interrupt(&chat.chat_id).await;
    // The replay agent takes the answer `cancelled` as the answer that it
    // waited for, and plays the rest of its turn.
    a.c.turns(&chat.chat_id, 1).await;
    let notes = a.c.notes(&chat.chat_id, "approval");
    assert_eq!(notes.len(), 1);
    assert_eq!(notes[0]["request_id"], asked.request_id.as_str());
    assert_eq!(notes[0]["outcome"], "cancelled");
    assert_eq!(notes[0]["by"], "user");
    let sent = a.c.sent(&chat.chat_id);
    let answer = sent
        .iter()
        .position(|line| line["id"] == 0 && line.get("result").is_some())
        .expect("the answer");
    let cancel = sent.iter().position(|line| line["method"] == "session/cancel").expect("the cancel");
    assert!(answer < cancel, "the approval first (7.4)");
    assert_eq!(sent[answer]["result"], json!({"outcome": {"outcome": "cancelled"}}));
}

/// 7.3 and 11.3: a model change during a turn is set when the turn ends,
/// before the next prompt; a change with an idle process at once.
#[tokio::test(flavor = "multi_thread")]
async fn e60_a_model_change_during_a_turn_is_set_before_the_next_prompt() {
    let a = Acp::new("text").await;
    // The prompt is answered once the file `release` is there.
    a.c.set("mode", "held-prompt");
    let chat = a.chat_with("").await;
    a.c.send(&chat.chat_id, "one").await;
    a.running(&chat.chat_id).await;
    a.update(pb::UpdateChat {
        chat_id: chat.chat_id.clone(),
        model: Some("a/two".to_string()),
        ..Default::default()
    })
    .await;
    assert!(
        a.c.sent_requests(&chat.chat_id, "session/set_config_option").is_empty(),
        "not into a turn"
    );
    a.c.send(&chat.chat_id, "two").await;
    a.c.set("release", "");
    a.c.turns(&chat.chat_id, 2).await;
    assert_eq!(
        a.methods(&chat.chat_id),
        [
            "initialize",
            "session/new",
            "session/prompt",
            "session/set_config_option",
            "session/prompt"
        ]
    );
    assert_eq!(
        a.c.sent_requests(&chat.chat_id, "session/set_config_option")[0]["params"]["value"],
        "a/two"
    );
    assert_eq!(a.c.listed(&chat.chat_id).model, "a/two");
    // Idle: at once.
    a.c.wait_listed(&chat.chat_id, "IDLE", |chat| chat.state() == pb::SessionState::Idle)
        .await;
    a.update(pb::UpdateChat {
        chat_id: chat.chat_id.clone(),
        model: Some("a/one".to_string()),
        ..Default::default()
    })
    .await;
    a.c.wait(&chat.chat_id, "the second change", |_| {
        a.c.sent_requests(&chat.chat_id, "session/set_config_option").len() == 2
    })
    .await;
    assert_eq!(a.starts("acp").len(), 1);
}

/// A plain ACP agent (7.1, 15.3): no check of 5.10, no `debug config`, no
/// `OPENCODE_CONFIG_CONTENT`, no instruction file, no line of the
/// servers, and the start instruction as the first block of the first
/// prompt of its new session.
#[tokio::test(flavor = "multi_thread")]
async fn e60_a_plain_acp_agent_gets_its_instruction_in_the_first_prompt() {
    let a = Acp::new("text").await;
    a.add_plain("plain", "plain-agent", true).await;
    // The project config of OpenCode is no business of this agent.
    write(&a.c.folder().join(".opencode/plugin/x.ts"), "export default {}\n");
    let chat = a.chat_of("plain", DEEPSEEK).await;
    a.c.send(&chat.chat_id, "Reply with the single word pong").await;
    let events = a.c.turns(&chat.chat_id, 1).await;
    assert_eq!(Acp::texts(&events), ["pong"]);
    let starts = a.starts("");
    assert_eq!(starts.len(), 1, "{starts:?}");
    assert_eq!(starts[0]["kind"], "acp");
    assert_eq!(starts[0]["argv"], json!([]), "the command of the entry, nothing added");
    assert!(starts[0]["env"].get("OPENCODE_CONFIG_CONTENT").is_none());
    let prompt = &a.c.sent_requests(&chat.chat_id, "session/prompt")[0]["params"]["prompt"];
    let first = prompt[0]["text"].as_str().expect("a text block");
    assert!(first.starts_with("<bastion>\n") && first.ends_with("\n</bastion>"), "{first}");
    assert_eq!(prompt[1]["text"], "Reply with the single word pong");
    assert!(notices(&events).iter().all(|notice| notice.text != SERVERS_OFF));
    assert!(
        !a.c.w
            .top
            .join("root/state/chats")
            .join(&chat.chat_id)
            .join("instruction.md")
            .exists()
    );
}

// ------------------------------------------------------------ the failed starts (18.6)

/// Each failure of a handshake has its notice of the level `error` and its
/// action, the process is stopped, and the prompt stays `ACCEPTED`: another
/// version of ACP (`manage_agents`), an error answer with the words of a
/// login (`login`, after the decoder's notice with the agent's words), a
/// model that the agent does not take (`choose_model`), and a process that
/// ends before its start is done (`retry`).
#[tokio::test(flavor = "multi_thread")]
async fn e60_each_failed_handshake_has_its_notice_and_its_action() {
    let a = Acp::new("text").await;
    let chat = a.chat_with("a/two").await;
    a.c.set("mode", "v2");
    a.c.send(&chat.chat_id, "one").await;
    let notice =
        a.c.notice(&chat.chat_id, "This agent speaks version 2 of ACP. Bastion speaks version 1.")
            .await;
    assert_eq!((notice.level(), notice.action.as_str()), (pb::NoticeLevel::Error, "manage_agents"));

    a.c.set("mode", "logged-out");
    a.c.retry(&chat.chat_id).await;
    let notice = a.c.notice(&chat.chat_id, "OpenCode is not logged in.").await;
    assert_eq!((notice.level(), notice.action.as_str()), (pb::NoticeLevel::Error, "login"));
    let events = a.c.events(&chat.chat_id).await;
    assert!(
        notices(&events)
            .iter()
            .any(|notice| notice.text == "Authentication required: run opencode auth login" && notice.action.is_empty()),
        "the words of the agent, once (8.1)"
    );

    a.c.set("mode", "config-error");
    a.c.retry(&chat.chat_id).await;
    let notice = a.c.notice(&chat.chat_id, "OpenCode did not take the model a/two.").await;
    assert_eq!((notice.level(), notice.action.as_str()), (pb::NoticeLevel::Error, "choose_model"));

    a.c.set("mode", "ends-early");
    a.c.retry(&chat.chat_id).await;
    let notice = a.c.notice(&chat.chat_id, "OpenCode ended before its start was done.").await;
    assert_eq!((notice.level(), notice.action.as_str()), (pb::NoticeLevel::Error, "retry"));

    assert_eq!(a.starts("acp").len(), 4);
    assert!(a.c.sent_requests(&chat.chat_id, "session/prompt").is_empty());
    assert_eq!(a.c.listed(&chat.chat_id).queued, 1, "the prompt stays ACCEPTED");
}

/// 7.5: a resume that the agent refuses is a failed start with
/// `new_session`; "Start a new session" (`update_chat` with `new_session`,
/// then `retry_chat`) starts the next process with `session/new`.
#[tokio::test(flavor = "multi_thread")]
async fn e60_a_resume_that_the_agent_refuses_asks_for_a_new_session() {
    let a = Acp::new("text").await;
    a.c.set("mode", "resume-refused");
    let chat = a.chat_with("").await;
    a.c.send(&chat.chat_id, "one").await;
    a.c.turns(&chat.chat_id, 1).await;
    a.c.wait_listed(&chat.chat_id, "the session", |chat| chat.native_session_id == "s1")
        .await;
    a.c.stop_chat(&chat.chat_id).await;
    a.c.send(&chat.chat_id, "two").await;
    let notice = a.c.notice(&chat.chat_id, "OpenCode could not find the session of this chat.").await;
    assert_eq!(notice.action, "new_session");
    let resumed = a.c.sent_requests(&chat.chat_id, "session/resume");
    assert_eq!(resumed[0]["params"]["sessionId"], "s1");
    assert_eq!(a.c.listed(&chat.chat_id).queued, 1, "the prompt stays ACCEPTED");

    a.update(pb::UpdateChat {
        chat_id: chat.chat_id.clone(),
        new_session: Some(true),
        ..Default::default()
    })
    .await;
    a.c.retry(&chat.chat_id).await;
    a.c.turns(&chat.chat_id, 2).await;
    assert_eq!(a.c.sent_requests(&chat.chat_id, "session/new").len(), 2);
    assert_eq!(a.starts("acp").len(), 3);
}

/// 3.4: an agent whose program is not found: `install`, and nothing runs.
#[tokio::test(flavor = "multi_thread")]
async fn e60_an_agent_that_is_not_installed_asks_for_its_install() {
    let a = Acp::new("text").await;
    a.add_plain("missing", "bastion-e60-not-installed", false).await;
    let chat = a.chat_of("missing", "").await;
    a.c.send(&chat.chat_id, "one").await;
    let notice = a.c.notice(&chat.chat_id, "Plain is not installed on this host.").await;
    assert_eq!((notice.level(), notice.action.as_str()), (pb::NoticeLevel::Error, "install"));
    assert!(a.starts("").is_empty());
    assert_eq!(a.c.listed(&chat.chat_id).queued, 1);
}

// ------------------------------------------------------------ list_models, more

/// 11.2: an agent whose session comes with no `configOptions` lists no
/// model, at once and not at the end of the wait of the handshake; the
/// process that it started takes the next prompt.
#[tokio::test(flavor = "multi_thread")]
async fn e60_list_models_of_an_agent_with_no_config_options() {
    let a = Acp::new("text").await;
    a.c.set("mode", "no-options");
    a.c.w
        .engine
        .set_agent_waits(short(|waits| waits.init_max = Duration::from_secs(40)));
    let chat = a.chat_with("").await;
    let error = a.list_models(&chat.chat_id).await.expect_err("no list");
    assert_eq!(error.code, pb::ErrorCode::FailedPrecondition as i32);
    assert_eq!(error.message, "OpenCode lists no model.");
    a.c.send(&chat.chat_id, "one").await;
    a.c.turns(&chat.chat_id, 1).await;
    assert_eq!(a.starts("acp").len(), 1);
}

/// 11.1: the list of a Codex chat, from `model/list` of a side process
/// (recording `limits`), with the efforts of the model of the chat, or of
/// the default model; the list is kept for the next ask.
#[tokio::test(flavor = "multi_thread")]
async fn e60_list_models_of_a_codex_chat() {
    let a = Acp::new("text").await;
    a.c.set("side-fixture", "limits");
    let chat = a.chat_of("codex", "gpt-5.6-luna").await;
    let models = a.list_models(&chat.chat_id).await.expect("the models");
    let ids: Vec<&str> = models.models.iter().map(|model| model.id.as_str()).collect();
    assert_eq!(
        ids,
        [
            "gpt-6-astra",
            "gpt-reserve",
            "gpt-5.6-sol",
            "gpt-5.6-terra",
            "gpt-5.6-luna",
            "codex-auto-review"
        ]
    );
    let defaults: Vec<&str> = models
        .models
        .iter()
        .filter(|model| model.is_default)
        .map(|model| model.id.as_str())
        .collect();
    assert_eq!(defaults, ["gpt-6-astra"]);
    assert_eq!(models.efforts, ["low", "medium", "high", "xhigh", "max"]);
    assert!(!models.cut);

    let other = a.chat_of("codex", "").await;
    let models = a.list_models(&other.chat_id).await.expect("the models");
    assert_eq!(models.efforts, ["low", "medium", "high", "xhigh", "max", "ultra"]);
    let sides = a.c.starts().into_iter().filter(|start| start["chat"] == false).count();
    assert_eq!(sides, 1, "the list is kept");
}

// ------------------------------------------------------------ the fix round of the checker (16 Nov)

/// 9.1 rule 2 and 9.3: an agent that offers only `allow_always` and
/// `reject_once`, answered `ALLOW_ONCE`: `INVALID_ARGUMENT`, and nothing is
/// written: no note `approval`, no line to the agent, and the card stays.
/// `DENY` then takes the option `reject`.
#[tokio::test(flavor = "multi_thread")]
async fn e60_an_answer_that_the_options_of_the_agent_cannot_carry_writes_nothing() {
    let a = Acp::new("text").await;
    a.c.set("mode", "ask-always");
    let chat = a.chat_with("").await;
    a.c.send(&chat.chat_id, "one").await;
    let events =
        a.c.wait(&chat.chat_id, "the approval", |events| !approvals(events).is_empty())
            .await;
    let asked = approvals(&events).remove(0);
    let ids: Vec<&str> = asked.choices.iter().map(|choice| choice.id.as_str()).collect();
    assert_eq!(ids, ["always", "reject"]);
    a.c.wait_listed(&chat.chat_id, "the card", |chat| chat.state() == pb::SessionState::RequiresAction)
        .await;
    let once = Body::AnswerApproval(pb::AnswerApproval {
        chat_id: chat.chat_id.clone(),
        request_id: asked.request_id.clone(),
        decision: pb::ApprovalOption::AllowOnce as i32,
        ..Default::default()
    });
    let error = a.c.run(once).await.expect_err("no option of that kind");
    assert_eq!(error.code, pb::ErrorCode::InvalidArgument as i32);
    assert!(a.c.notes(&chat.chat_id, "approval").is_empty(), "no note");
    assert!(a.c.sent(&chat.chat_id).iter().all(|line| line["id"] != 0), "nothing for the agent");
    let events = a.c.events(&chat.chat_id).await;
    assert!(
        events
            .iter()
            .all(|event| !matches!(event.body, Some(EventBody::ApprovalResolved(_)))),
        "the card stays"
    );
    assert_eq!(a.c.listed(&chat.chat_id).state(), pb::SessionState::RequiresAction);

    a.c.answer(&chat.chat_id, &asked.request_id, pb::ApprovalOption::Deny).await;
    a.c.turns(&chat.chat_id, 1).await;
    let answers: Vec<Value> = a.c.sent(&chat.chat_id).into_iter().filter(|line| line["id"] == 0).collect();
    assert_eq!(
        answers,
        [json!({"jsonrpc": "2.0", "id": 0, "result": {"outcome": {"outcome": "selected", "optionId": "reject"}}})]
    );
    let notes = a.c.notes(&chat.chat_id, "approval");
    assert_eq!(notes.len(), 1);
    assert_eq!(notes[0]["outcome"], "deny");
}

/// 7.3: an error answer to `session/prompt` with the words of 7.2 ends the
/// turn `FAILED` with the agent's words, and the notice "<name> is not
/// logged in." with the action `login` follows; the process lives on.
#[tokio::test(flavor = "multi_thread")]
async fn e60_a_prompt_that_fails_for_a_login_asks_for_a_login() {
    let a = Acp::new("text").await;
    a.c.set("mode", "prompt-logged-out");
    let chat = a.chat_with("").await;
    a.c.send(&chat.chat_id, "one").await;
    let notice = a.c.notice(&chat.chat_id, "OpenCode is not logged in.").await;
    assert_eq!((notice.level(), notice.action.as_str()), (pb::NoticeLevel::Error, "login"));
    let events = a.c.turns(&chat.chat_id, 1).await;
    let ended = events.iter().find_map(turn_completed).expect("the end").clone();
    assert_eq!(ended.status(), pb::TurnStatus::Failed);
    assert_eq!(ended.error_category, "agent");
    assert_eq!(ended.error_message, "Unauthorized: run opencode auth login");
    assert!(a.c.notes(&chat.chat_id, "exit").is_empty(), "the process lives on");
    assert_eq!(a.starts("acp").len(), 1);
}

/// A planned stop of the engine that comes while `debug config` runs
/// (each side command can take `AGENT_STATUS_WAIT`, under the lock of the
/// chat): no agent starts after it, and the prompt stays `ACCEPTED`.
#[tokio::test(flavor = "multi_thread")]
async fn e60_a_stop_of_the_engine_during_debug_config_starts_no_agent() {
    let a = Acp::new("text").await;
    a.c.set("mode", "slow-config");
    let chat = a.chat().await;
    a.c.send(&chat.chat_id, "one").await;
    within(PATIENCE, "`debug config`", || a.starts("debug-config").len() == 1).await;
    let engine = a.c.w.engine.clone();
    let stop = tokio::spawn(async move { engine.stop_agents().await });
    // The stop began: it waits for the lock of the chat.
    tokio::time::sleep(Duration::from_secs(1)).await;
    a.c.set("release", "");
    stop.await.expect("the stop of the agents");
    assert!(a.starts("acp").is_empty(), "{:?}", a.starts(""));
    assert_eq!(a.c.listed(&chat.chat_id).queued, 1, "the prompt stays ACCEPTED");
}

/// The same with an archive of the workspace (CONTRACTS-6.md 7.4): from
/// `ARCHIVING` on, no agent starts after `debug config`.
#[tokio::test(flavor = "multi_thread")]
async fn e60_an_archive_during_debug_config_starts_no_agent() {
    let a = Acp::new("text").await;
    a.c.set("mode", "slow-config");
    let chat = a.chat().await;
    a.c.send(&chat.chat_id, "one").await;
    within(PATIENCE, "`debug config`", || a.starts("debug-config").len() == 1).await;
    let id = a.c.workspace.workspace_id.clone();
    let seen = preview(&a.c.w, &id).await.expect("the preview");
    let archived = archive(&a.c.w, &id, choices(&seen, &[]));
    let release = async {
        in_state(&a.c.w, &id, pb::WorkspaceState::Archiving).await;
        a.c.set("release", "");
    };
    let (archived, ()) = tokio::join!(archived, release);
    assert_eq!(archived.expect("the archive").state, pb::WorkspaceState::Archived as i32);
    assert!(a.starts("acp").is_empty(), "{:?}", a.starts(""));
}

/// 11.2: the start of `list_models` sends no step 3. A model that the
/// agent does not list stays in the row, with no notice; a model that it
/// lists is set before the first prompt of that process (7.3), and the one
/// that it does not list gets the failure rule of 11.3 there.
#[tokio::test(flavor = "multi_thread")]
async fn e60_list_models_sets_the_model_only_before_the_first_prompt() {
    let a = Acp::new("text").await;
    a.c.set("mode", "stand-in");
    let unlisted = a.chat_with("z/none").await;
    let models = a.list_models(&unlisted.chat_id).await.expect("the models");
    let ids: Vec<&str> = models.models.iter().map(|model| model.id.as_str()).collect();
    assert_eq!(ids, ["a/one", "a/two"]);
    assert_eq!(a.c.listed(&unlisted.chat_id).model, "z/none", "the model of the owner stays");
    assert!(a.c.sent_requests(&unlisted.chat_id, "session/set_config_option").is_empty());
    let errors = notices(&a.c.events(&unlisted.chat_id).await)
        .into_iter()
        .filter(|notice| notice.level() == pb::NoticeLevel::Error)
        .count();
    assert_eq!(errors, 0, "no notice");

    let chosen = a.chat_with("a/two").await;
    a.list_models(&chosen.chat_id).await.expect("the models");
    assert!(a.c.sent_requests(&chosen.chat_id, "session/set_config_option").is_empty());
    a.c.send(&chosen.chat_id, "one").await;
    a.c.turns(&chosen.chat_id, 1).await;
    assert_eq!(
        a.methods(&chosen.chat_id),
        ["initialize", "session/new", "session/set_config_option", "session/prompt"]
    );
    assert_eq!(
        a.c.sent_requests(&chosen.chat_id, "session/set_config_option")[0]["params"]["value"],
        "a/two"
    );
    assert_eq!(a.c.listed(&chosen.chat_id).model, "a/two");

    a.c.send(&unlisted.chat_id, "one").await;
    let notice = a.c.notice(&unlisted.chat_id, "z/none is not a model of this agent.").await;
    assert_eq!(notice.action, "choose_model");
    a.c.wait_listed(&unlisted.chat_id, "the model of the agent", |chat| chat.model == "a/one")
        .await;
    assert!(a.c.sent_requests(&unlisted.chat_id, "session/prompt").is_empty());
    assert_eq!(a.c.listed(&unlisted.chat_id).queued, 1, "the prompt stays ACCEPTED");
    assert_eq!(a.starts("acp").len(), 2);
}

/// 11.3: the answer to a model change that comes after its wait still
/// says what the agent has: the row takes that model, so the chat never
/// shows a model that the agent does not have.
#[tokio::test(flavor = "multi_thread")]
async fn e60_a_late_answer_to_a_model_change_sets_the_model_of_the_agent() {
    let a = Acp::new("text").await;
    a.c.set("mode", "late-config");
    a.c.w.engine.set_agent_waits(short(|waits| waits.init = ROOM));
    let chat = a.chat_with("").await;
    a.c.send(&chat.chat_id, "one").await;
    a.c.turns(&chat.chat_id, 1).await;
    a.c.wait_listed(&chat.chat_id, "IDLE", |chat| chat.state() == pb::SessionState::Idle)
        .await;
    a.update(pb::UpdateChat {
        chat_id: chat.chat_id.clone(),
        model: Some("a/two".to_string()),
        ..Default::default()
    })
    .await;
    a.c.notice(&chat.chat_id, "OpenCode did not take the model a/two.").await;
    a.c.wait_listed(&chat.chat_id, "the model of before", |chat| chat.model == "a/one")
        .await;
    a.c.set("release", "");
    a.c.wait_listed(&chat.chat_id, "the model that the agent took late", |chat| chat.model == "a/two")
        .await;
    a.c.send(&chat.chat_id, "two").await;
    a.c.turns(&chat.chat_id, 2).await;
    assert_eq!(
        a.c.sent_requests(&chat.chat_id, "session/set_config_option").len(),
        1,
        "the agent has the model of the row"
    );
}

/// Gives a folder the mode 0500 while it lives, and 0700 back.
struct ReadOnly(PathBuf);

impl ReadOnly {
    fn new(folder: &Path) -> ReadOnly {
        std::fs::set_permissions(folder, std::fs::Permissions::from_mode(0o500)).expect("mode");
        ReadOnly(folder.to_path_buf())
    }
}

impl Drop for ReadOnly {
    fn drop(&mut self) {
        let _ = std::fs::set_permissions(&self.0, std::fs::Permissions::from_mode(0o700));
    }
}

/// A process whose note `process` cannot be written (the journal of the
/// chat is at the end of a segment, and its folder takes no new file) has
/// no conversation and no timer: it is stopped at once, and frees its slot.
#[tokio::test(flavor = "multi_thread")]
async fn e60_a_process_whose_note_cannot_be_written_is_stopped() {
    let a = Acp::new("text").await;
    a.c.set("mode", "pad");
    a.add_plain("plain", "plain-agent", true).await;
    let chat = a.chat_of("plain", "").await;
    // Process 1 prints lines that end just past the first segment of the
    // journal after its session; the next record needs a new segment file.
    a.list_models(&chat.chat_id).await.expect("the models");
    let dir = a.c.w.top.join("root/state/chats").join(&chat.chat_id);
    let size = || std::fs::metadata(dir.join("000001.seg")).map_or(0, |meta| meta.len());
    within(PATIENCE, "a full segment", || size() >= JOURNAL_SEGMENT_MAX_BYTES).await;
    assert!(!dir.join("000002.seg").exists());
    let _read_only = ReadOnly::new(&dir);
    a.c.stop_chat(&chat.chat_id).await;
    let error = a.list_models(&chat.chat_id).await.expect_err("no start");
    assert_eq!(error.code, pb::ErrorCode::FailedPrecondition as i32);
    assert!(error.message.contains("the journal of the chat"), "{}", error.message);
    within(PATIENCE, "the second start", || a.starts("acp").len() == 2).await;
    let starts = a.starts("acp");
    let pid = starts[1]["pid"].as_i64().expect("a process ID") as i32;
    within(STOPPED, "the end of the process whose note was not written", || !alive(pid)).await;
}

/// 5.10 at every start of a chat that has a session: a resume after
/// `stop_chat`, after a restart of the engine, and the start that
/// `list_models` makes. A plugin of the project written after the first
/// start is refused each time, with no `debug config` and no `acp`.
#[tokio::test(flavor = "multi_thread")]
async fn e60_the_check_of_5_10_runs_at_each_start_of_a_chat_with_a_session() {
    let mut a = Acp::new("text").await;
    a.c.set("mode", "stand-in");
    let chat = a.chat_with("").await;
    a.c.send(&chat.chat_id, "one").await;
    a.c.turns(&chat.chat_id, 1).await;
    a.c.wait_listed(&chat.chat_id, "the session", |chat| chat.native_session_id == "s1")
        .await;
    a.c.stop_chat(&chat.chat_id).await;
    write(&a.c.folder().join(".opencode/plugin/x.ts"), "export default {}\n");

    // A resume after `stop_chat`.
    a.c.send(&chat.chat_id, "two").await;
    a.c.notice(&chat.chat_id, "This workspace has config of OpenCode").await;
    assert_eq!(a.notices_with(&chat.chat_id, "project_config").await, 1);

    // A resume after a restart of the engine.
    a.c.w.restart(true).await;
    a.c.retry(&chat.chat_id).await;
    a.c.wait(&chat.chat_id, "the refusal after a restart", |events| {
        notices(events).iter().filter(|notice| notice.action == "project_config").count() == 2
    })
    .await;

    // The start of `list_models`.
    let error = a.list_models(&chat.chat_id).await.expect_err("refused");
    assert_eq!(error.code, pb::ErrorCode::FailedPrecondition as i32);
    assert!(error.message.contains("config of OpenCode"), "{}", error.message);
    assert_eq!(a.notices_with(&chat.chat_id, "project_config").await, 3);

    assert_eq!(a.starts("debug-config").len(), 1);
    assert_eq!(a.starts("acp").len(), 1);
}
