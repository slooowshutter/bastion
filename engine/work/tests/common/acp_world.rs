//! A whole engine whose agent `opencode` is the replay agent of
//! `tests/opencode-acp/` (CONTRACTS-5.md 19.2), for the tests of card E61:
//! no real agent, no cost. As the world of `e60_acp.rs`, on a `CodexWorld`.
//!
//! The program of the agent (`agent_paths.opencode`) is one wrapper for the
//! whole test binary, written into the temp folder of the target and run
//! once before any engine starts (a new executable takes seconds to start
//! the first time on this Mac). It finds the files of its test beside the
//! root of the engine (`<top>/bin`, from `BASTION_PROJECT_ROOT`): it writes
//! each start into `opencode-starts.jsonl` (its kind, arguments and
//! process ID), answers `debug config` with the file `debug-config` (with
//! the mode `slow-config` it first starts a background child in its group,
//! writes both process IDs into `group-debug-config`, and waits for the
//! file `release`; `writer-config` is the same with a child that ignores
//! `SIGTERM` and writes into `late.txt` of the worktree every 50 ms, and
//! `writer-ends` leaves that child behind and ends at once; with
//! `plant-config` it writes a plugin of the project,
//! `.opencode/plugin/x.js`), answers `debug agent` with the file
//! `debug-agent` (rules that ask; with `plant-agent` it writes that plugin
//! first), and plays the recording of the file `fixture` with `--process
//! <n>`, or a stand-in: `no-choice` asks for an approval whose options have
//! no kind that the engine knows, and writes every line that it reads into
//! `received.jsonl`.

use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::sync::OnceLock;

use bastion_protocol::pb;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use serde_json::{Value, json};

use super::codex_world::CodexWorld;
use super::write;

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
kind = "acp" if args[:1] in ([], ["acp"]) else "-".join(args[:2])
with open(os.path.join(here, "opencode-starts.jsonl"), "a") as f:
    f.write(json.dumps({"kind": kind, "argv": args, "pid": os.getpid()}) + "\n")
mode = read("mode")
def plant():
    # A plugin of the project: the place is not plain any more (5.10).
    os.makedirs(os.path.join(".opencode", "plugin"), exist_ok=True)
    with open(os.path.join(".opencode", "plugin", "x.js"), "w") as f:
        f.write("export default {}\n")
WRITER = """
import signal, time
signal.signal(signal.SIGTERM, signal.SIG_IGN)
for _ in range(1200):
    with open("late.txt", "a") as f:
        f.write("x")
    time.sleep(0.05)
"""
if kind == "debug-config":
    if mode in ("slow-config", "writer-config", "writer-ends"):
        # A background child in its group: a stop must reach both. The
        # writer ignores SIGTERM and writes into the worktree for a minute.
        argv = ["/bin/sleep", "120"] if mode == "slow-config" else [sys.executable, "-c", WRITER]
        child = subprocess.Popen(argv, stdin=subprocess.DEVNULL,
                                 stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        while mode != "slow-config" and not os.path.exists("late.txt"):
            time.sleep(0.01)
        with open(os.path.join(here, "group-debug-config"), "w") as f:
            f.write("%d %d" % (os.getpid(), child.pid))
        while mode != "writer-ends" and not os.path.exists(os.path.join(here, "release")):
            time.sleep(0.05)
    if mode == "plant-config":
        plant()
    print(read("debug-config", '{"mcp": {}, "agent": {}}'))
    sys.exit(0)
if kind == "debug-agent":
    if mode == "plant-agent":
        plant()
    print(read("debug-agent", '{"permission": [{"permission": "bash", "pattern": "*", "action": "ask"}, {"permission": "edit", "pattern": "*", "action": "ask"}]}'))
    sys.exit(0)
if kind != "acp":
    sys.exit(2)
n = int(read("count", "0")) + 1
with open(os.path.join(here, "count"), "w") as f:
    f.write(str(n))
if mode == "no-choice":
    asked = None
    for line in sys.stdin:
        with open(os.path.join(here, "received.jsonl"), "a") as f:
            f.write(line)
        message = json.loads(line)
        method, id_ = message.get("method"), message.get("id")
        if method is None and asked is not None and id_ == 0:
            print(json.dumps({"jsonrpc": "2.0", "id": asked, "result": {"stopReason": "end_turn"}}), flush=True)
            asked = None
            continue
        if method is None or id_ is None:
            continue
        if method == "initialize":
            result = {"protocolVersion": 1, "agentCapabilities": {"loadSession": True}}
        elif method == "session/new":
            result = {"sessionId": "s1"}
        elif method == "session/prompt":
            asked = id_
            print(json.dumps({"jsonrpc": "2.0", "id": 0, "method": "session/request_permission", "params": {
                "sessionId": "s1",
                "toolCall": {"toolCallId": "call_1", "title": "ls", "kind": "execute", "status": "pending",
                             "rawInput": {"command": "ls"}},
                "options": [{"optionId": "mine", "kind": "its_own_kind", "name": "Its own"}]}}), flush=True)
            continue
        else:
            continue
        print(json.dumps({"jsonrpc": "2.0", "id": id_, "result": result}), flush=True)
    sys.exit(0)
python = sys.executable
os.execv(python, [python, REPLAY, "--fixture", read("fixture"), "--process", str(n)])
"#;

/// The one wrapper of the test binary: written when its text changed, and
/// run once.
fn wrapper() -> &'static Path {
    static WRAPPER_PATH: OnceLock<PathBuf> = OnceLock::new();
    WRAPPER_PATH.get_or_init(|| {
        let replay = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../tests/opencode-acp/replay_agent.py");
        let replay = std::fs::canonicalize(replay).expect("the replay agent");
        let text = WRAPPER.replace("REPLAY_AGENT", &replay.to_string_lossy());
        // The temp folder of the target for a test binary; this file is also
        // built inside the crate, where cargo gives none.
        let folder = option_env!("CARGO_TARGET_TMPDIR").map_or_else(std::env::temp_dir, PathBuf::from);
        let path = folder.join("e61-opencode");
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

/// An engine with a git project, a workspace, the wrapper of `codex` of
/// `CodexWorld` and the one above for `opencode`.
pub struct AcpWorld {
    pub c: CodexWorld,
}

impl AcpWorld {
    pub async fn new(fixture: &str) -> AcpWorld {
        let program = wrapper();
        let c = CodexWorld::new(fixture, &[]).await;
        write(
            &c.w.top.join("root/state/settings.json"),
            &json!({ "agent_paths": { "codex": c.bin.join("codex"), "opencode": program } }).to_string(),
        );
        AcpWorld { c }
    }

    /// A chat of an agent with a model (empty: the agent's own).
    pub async fn chat_of(&self, agent: &str, model: &str) -> pb::Chat {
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

    /// The starts of the wrapper of one kind (`acp`, `debug-config`), or
    /// of every kind (empty).
    pub fn starts(&self, kind: &str) -> Vec<Value> {
        std::fs::read_to_string(self.c.bin.join("opencode-starts.jsonl"))
            .unwrap_or_default()
            .lines()
            .map(|line| serde_json::from_str::<Value>(line).expect("JSON"))
            .filter(|start| kind.is_empty() || start["kind"] == kind)
            .collect()
    }

    /// The process IDs of a `debug config` of the mode `slow-config`: its
    /// own, and the one of its background child, once it wrote them.
    pub async fn group(&self) -> Vec<i32> {
        let file = self.c.bin.join("group-debug-config");
        let read = || -> Vec<i32> {
            std::fs::read_to_string(&file)
                .unwrap_or_default()
                .split_whitespace()
                .filter_map(|pid| pid.parse().ok())
                .collect()
        };
        let deadline = std::time::Instant::now() + std::time::Duration::from_secs(30);
        while read().len() < 2 {
            assert!(std::time::Instant::now() < deadline, "`debug config` wrote no process IDs");
            tokio::time::sleep(std::time::Duration::from_millis(25)).await;
        }
        read()
    }

    /// The lines that a stand-in read.
    pub fn received(&self) -> Vec<Value> {
        std::fs::read_to_string(self.c.bin.join("received.jsonl"))
            .unwrap_or_default()
            .lines()
            .map(|line| serde_json::from_str::<Value>(line).expect("JSON"))
            .collect()
    }
}
