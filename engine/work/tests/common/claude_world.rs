//! A whole engine with a git project whose workspace is a linked worktree,
//! and a stand-in `claude` (cards E66b and E66c: the places that Claude
//! Code finds while it runs, CONTRACTS-5.md 5.10). The stand-in (`STAND_IN`)
//! answers `initialize` with a list of commands and sends `init` at each
//! prompt; one process that finds `bin/gate` there (it takes it, as
//! `bin/gated`) then waits for `bin/go`; then a `Read` tool call for each
//! path of `bin/read.json`; it
//! writes the files of `bin/plant.json` into the workspace (once, as a
//! Claude Code or another chat that writes a skill during the turn); a
//! `commands_changed` frame over the journal limit with `bin/too-long`, and
//! a `commands_changed` frame with the commands of `bin/changed.json` (by
//! name over the first list): right before that frame it writes the file
//! whose path `bin/before-changed` holds (`git_hold_at_frame`), and right
//! after it, with `bin/ask`, it asks for an approval (`can_use_tool`) and
//! waits for the answer, which it writes to `bin/answers.jsonl`. With
//! `bin/hold` it then waits, as a model that would use the skill at its
//! next step. It writes each start to `bin/claude-starts.jsonl` and each
//! prompt that reaches it to `bin/prompts.jsonl`. No real agent runs.

use std::path::PathBuf;

use bastion_protocol::pb;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use serde_json::{Value, json};

use super::codex_world::{CodexWorld, notices, turn_completed};
use super::engine_world::EngineWorld;
use super::{git, write};

/// The start of the notice of a refused start (5.10 rule 3).
pub const REFUSED: &str = "This workspace has config of Claude Code that can start programs outside the sandbox: ";

/// The description of a command found below the start folder, as Claude
/// Code 2.1.322 sent it in the run of 16 Nov, for the folder `below`.
pub fn found_in(below: &str, words: &str) -> String {
    format!("{words} (from {below}/.claude/skills — applies when working on files under {below}/) (project)")
}

pub const STAND_IN: &str = r#"#!/usr/bin/env python3
import json, os, subprocess, sys, time, uuid
BIN = "BIN_FOLDER"
def at(name):
    return os.path.join(BIN, name)
def emit(frame):
    sys.stdout.write(json.dumps(frame) + "\n")
    sys.stdout.flush()
def load(name):
    if not os.path.exists(at(name)):
        return None
    with open(at(name)) as f:
        return json.load(f)
argv = sys.argv[1:]
if argv[:1] == ["--warm"]:
    sys.exit(0)
if "-p" in argv:
    # The limit probe (CONTRACTS-3.md 17.1): no window.
    sys.stdin.readline()
    emit({"type": "result", "subtype": "success", "result": ""})
    sys.exit(0)
with open(at("claude-starts.jsonl"), "a") as out:
    out.write(json.dumps({"argv": argv, "pid": os.getpid()}) + "\n")
# A tool of the agent in its process group, for a process that the test
# expects to be stopped (a process that lives to the end of a test would
# leave it behind).
if os.path.exists(at("hold")):
    subprocess.Popen(["sleep", "600"], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
BASE = [
    {"name": "init", "description": "Initialize a new CLAUDE.md file with codebase documentation", "argumentHint": ""},
]
usage = {"input_tokens": 1, "output_tokens": 1}
session = str(uuid.uuid4())
turns = 0
for line in sys.stdin:
    got = json.loads(line)
    if got.get("type") == "control_request":
        emit({"type": "control_response", "response": {"subtype": "success", "request_id": got["request_id"], "response": {"commands": BASE}}})
    elif got.get("type") == "user":
        turns += 1
        with open(at("prompts.jsonl"), "a") as out:
            out.write(json.dumps(got.get("message")) + "\n")
        emit({"type": "system", "subtype": "init", "session_id": session, "claude_code_version": "2.1.322", "model": "script", "slash_commands": [command["name"] for command in BASE]})
        try:
            os.rename(at("gate"), at("gated"))
            gated = True
        except OSError:
            gated = False
        if gated:
            deadline = time.time() + 120
            while time.time() < deadline and not os.path.exists(at("go")):
                time.sleep(0.02)
        for n, path in enumerate(load("read.json") or []):
            tool = "toolu_%d_%d_%d" % (os.getpid(), turns, n)
            emit({"type": "assistant", "uuid": str(uuid.uuid4()), "message": {"id": "msg_%s" % tool, "model": "script", "content": [{"type": "tool_use", "id": tool, "name": "Read", "input": {"file_path": path}}], "usage": usage}})
            emit({"type": "user", "message": {"role": "user", "content": [{"type": "tool_result", "tool_use_id": tool, "content": "read"}]}})
        for path, text in load("plant.json") or []:
            os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
            with open(path, "w") as out:
                out.write(text)
        if os.path.exists(at("plant.json")):
            os.remove(at("plant.json"))
        too_long = os.path.exists(at("too-long"))
        if too_long:
            big = "x" * (64 * 1024 * 1024 + 16)
            emit({"type": "system", "subtype": "commands_changed", "commands": BASE + [{"name": "big", "description": big}]})
        found = load("changed.json")
        if found is not None:
            if os.path.exists(at("before-changed")):
                with open(at("before-changed")) as f:
                    with open(f.read(), "w") as out:
                        out.write("1")
            listed = {command["name"]: command for command in BASE}
            for command in found:
                listed[command["name"]] = command
            emit({"type": "system", "subtype": "commands_changed", "commands": list(listed.values())})
            if os.path.exists(at("ask")):
                ask = "ask-%d-%d" % (os.getpid(), turns)
                emit({"type": "control_request", "request_id": ask, "request": {"subtype": "can_use_tool", "tool_name": "Bash", "display_name": "Bash", "input": {"command": "touch marker"}, "description": "touch marker", "tool_use_id": "toolu_" + ask}})
                for answer in sys.stdin:
                    got = json.loads(answer)
                    if got.get("type") == "control_response":
                        with open(at("answers.jsonl"), "a") as out:
                            out.write(json.dumps(got) + "\n")
                        break
        if (found is not None or too_long) and os.path.exists(at("hold")):
            deadline = time.time() + 120
            while time.time() < deadline and not os.path.exists(at("release")):
                time.sleep(0.02)
            with open(at("held-to-the-end"), "a") as out:
                out.write("%d\n" % os.getpid())
        message = "msg_%d_%d" % (os.getpid(), turns)
        model_usage = {"script": {"inputTokens": 1, "outputTokens": 1, "cacheReadInputTokens": 0, "cacheCreationInputTokens": 0, "costUSD": 0.0, "contextWindow": 1000}}
        emit({"type": "assistant", "uuid": str(uuid.uuid4()), "message": {"id": message, "model": "script", "content": [{"type": "text", "text": "ready"}], "usage": usage}})
        emit({"type": "result", "subtype": "success", "is_error": False, "duration_ms": 5, "num_turns": 1, "modelUsage": model_usage})
"#;

pub struct ClaudeWorld {
    pub c: CodexWorld,
}

impl ClaudeWorld {
    pub async fn new() -> ClaudeWorld {
        ClaudeWorld::new_with(false).await
    }

    /// `new`; with `stand_in_git`, the engine's git is the stand-in of
    /// `common::stand_in_git` (`git_hold`, `git_sleep`).
    pub async fn new_with(stand_in_git: bool) -> ClaudeWorld {
        let w = EngineWorld::new_with("exit 1", stand_in_git).await;
        let c = CodexWorld::new_on(w, "text", &["--hub-ready", "--only-hub"]).await;
        let claude = c.bin.join("claude");
        write(&claude, &STAND_IN.replace("BIN_FOLDER", &c.bin.to_string_lossy()));
        std::fs::set_permissions(&claude, std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("mode");
        write(
            &c.w.top.join("root/state/settings.json"),
            &json!({ "agent_paths": { "codex": c.bin.join("codex") }, "claude_path": claude }).to_string(),
        );
        // A new program can take long to start the first time on a loaded
        // host: one run before the engine waits for it.
        tokio::task::spawn_blocking(move || {
            let warm = std::process::Command::new(&claude).arg("--warm").status();
            assert!(warm.is_ok_and(|status| status.success()), "the claude stand-in runs");
        })
        .await
        .expect("the warm-up");
        ClaudeWorld { c }
    }

    pub fn folder(&self) -> PathBuf {
        self.c.folder()
    }

    /// Commits every file of the workspace: a place planted in the
    /// repository, which `git status` does not show.
    pub fn commit(&self) {
        git(&self.folder(), &["add", "-A"]);
        git(&self.folder(), &["commit", "-q", "-m", "plant"]);
    }

    /// The main folder of the project of the workspace.
    pub fn main(&self) -> PathBuf {
        self.c.w.main("demo")
    }

    /// The commands that the next `commands_changed` lists over the first
    /// list (none: a frame with the first list only).
    pub fn found(&self, commands: &[(&str, &str)]) {
        let list: Vec<Value> = commands
            .iter()
            .map(|(name, description)| json!({ "name": name, "description": description, "argumentHint": "" }))
            .collect();
        write(&self.c.bin.join("changed.json"), &Value::Array(list).to_string());
    }

    /// The paths, relative to the workspace folder, that the stand-in reads
    /// with the `Read` tool (as absolute paths) at each prompt.
    pub fn reads(&self, paths: &[&str]) {
        let list: Vec<Value> = paths
            .iter()
            .map(|path| Value::String(self.folder().join(path).to_string_lossy().into_owned()))
            .collect();
        write(&self.c.bin.join("read.json"), &Value::Array(list).to_string());
    }

    /// The files, relative to the workspace folder, that the stand-in
    /// writes at the next prompt, before its `commands_changed` frame.
    pub fn plant(&self, files: &[(&str, &str)]) {
        let list: Vec<Value> = files.iter().map(|(path, text)| json!([path, text])).collect();
        write(&self.c.bin.join("plant.json"), &Value::Array(list).to_string());
    }

    /// A file of the stand-in that is there or not: `hold`, `too-long`.
    pub fn flag(&self, name: &str, on: bool) {
        match on {
            true => write(&self.c.bin.join(name), "1"),
            false => {
                let _ = std::fs::remove_file(self.c.bin.join(name));
            }
        }
    }

    /// The stand-in waits after `commands_changed`, or does not.
    pub fn hold(&self, hold: bool) {
        self.flag("hold", hold);
    }

    /// The stand-in turns `git_hold` on itself right before its next
    /// `commands_changed` frame (after the listing before its prompt).
    pub fn git_hold_at_frame(&self) {
        write(&self.c.bin.join("before-changed"), &self.git_bin().join("hold").to_string_lossy());
    }

    /// The next prompt of one process waits in its turn, after `init`,
    /// until `go` (`gated` says that a process took it).
    pub fn gate(&self) {
        self.flag("gate", true);
    }

    /// Waits until a process took the gate (`gate`).
    pub async fn gated(&self) {
        let deadline = std::time::Instant::now() + super::engine_world::PATIENCE;
        while !self.c.bin.join("gated").exists() {
            assert!(std::time::Instant::now() < deadline, "no process took the gate");
            tokio::time::sleep(std::time::Duration::from_millis(25)).await;
        }
    }

    /// The process that took the gate goes on.
    pub fn go(&self) {
        self.flag("go", true);
    }

    /// The answers to its approvals that reached the stand-in (`bin/ask`).
    pub fn answers(&self) -> Vec<Value> {
        self.lines("answers.jsonl")
    }

    /// The folder of the stand-in git (`new_with`).
    fn git_bin(&self) -> PathBuf {
        self.c.w.top.join("git-bin")
    }

    /// Each `ls-files` of the stand-in git waits while this is on.
    pub fn git_hold(&self, hold: bool) {
        match hold {
            true => write(&self.git_bin().join("hold"), "1"),
            false => {
                let _ = std::fs::remove_file(self.git_bin().join("hold"));
            }
        }
    }

    /// Waits until an `ls-files` of the stand-in git waits (`git_hold`).
    pub async fn git_held(&self) {
        let deadline = std::time::Instant::now() + super::engine_world::PATIENCE;
        while !self.git_bin().join("held").exists() {
            assert!(std::time::Instant::now() < deadline, "no listing of git waited");
            tokio::time::sleep(std::time::Duration::from_millis(25)).await;
        }
    }

    /// Each `ls-files` of the stand-in git sleeps `seconds` first (none
    /// with 0).
    pub fn git_sleep(&self, seconds: f64) {
        write(
            &self.git_bin().join("sleep"),
            &if seconds > 0.0 { seconds.to_string() } else { String::new() },
        );
    }

    /// Waits up to 10 seconds for the lists of the listings below the
    /// workspace folder to be gone from `state/tmp`: a check at the end of
    /// a turn may still run.
    pub async fn lists_gone(&self) {
        let deadline = std::time::Instant::now() + std::time::Duration::from_secs(10);
        loop {
            let left = self.c.w.tmp_files();
            if left.is_empty() {
                return;
            }
            assert!(std::time::Instant::now() < deadline, "the lists are removed: {left:?}");
            tokio::time::sleep(std::time::Duration::from_millis(25)).await;
        }
    }

    pub fn claude_starts(&self) -> Vec<Value> {
        self.lines("claude-starts.jsonl")
    }

    /// The prompts that reached the stand-in, oldest first.
    pub fn prompts(&self) -> Vec<Value> {
        self.lines("prompts.jsonl")
    }

    fn lines(&self, name: &str) -> Vec<Value> {
        std::fs::read_to_string(self.c.bin.join(name))
            .unwrap_or_default()
            .lines()
            .map(|line| serde_json::from_str(line).expect("JSON"))
            .collect()
    }

    pub async fn claude_chat(&self) -> pb::Chat {
        self.c.chat_of("claude", "").await.expect("a Claude chat")
    }

    /// A Claude chat in another workspace.
    pub async fn claude_chat_in(&self, workspace_id: &str) -> pb::Chat {
        let create = Body::CreateChat(pb::CreateChat {
            workspace_id: workspace_id.to_string(),
            agent: "claude".to_string(),
            ..Default::default()
        });
        match self.c.w.run(create).await {
            Ok(Outcome::Chat(chat)) => chat,
            other => panic!("create_chat: {other:?}"),
        }
    }

    /// Waits for the `count`th notice with the action `action`.
    pub async fn notice_of(&self, chat_id: &str, action: &str, count: usize) -> pb::Notice {
        let events = self
            .c
            .wait(chat_id, &format!("{count} notices {action}"), |events| {
                action_notices(events, action).len() >= count
            })
            .await;
        action_notices(&events, action).swap_remove(count - 1)
    }

    /// Waits for the `count`th notice with the action `project_config`.
    pub async fn refusal(&self, chat_id: &str, count: usize) -> pb::Notice {
        self.notice_of(chat_id, "project_config", count).await
    }

    pub async fn read(&self) -> pb::ProjectConfig {
        self.read_in(&self.c.workspace.workspace_id).await
    }

    pub async fn read_in(&self, workspace_id: &str) -> pb::ProjectConfig {
        let read = Body::ReadProjectConfig(pb::ReadProjectConfig {
            workspace_id: workspace_id.to_string(),
            kind: pb::AgentKind::Claude as i32,
        });
        match self.c.run(read).await {
            Ok(Outcome::ProjectConfig(shown)) => shown,
            other => panic!("read_project_config: {other:?}"),
        }
    }

    pub async fn allow(&self, digest: &str) {
        let allow = Body::AllowProjectConfig(pb::AllowProjectConfig {
            workspace_id: self.c.workspace.workspace_id.clone(),
            kind: pb::AgentKind::Claude as i32,
            digest: digest.to_string(),
        });
        assert!(matches!(self.c.run(allow).await, Ok(Outcome::Done(_))));
    }

    /// The `exit` notes of a chat.
    pub fn exits(&self, chat_id: &str) -> Vec<Value> {
        self.c.notes(chat_id, "exit")
    }

    pub async fn wait_exits(&self, chat_id: &str, count: usize) -> Vec<Value> {
        let deadline = std::time::Instant::now() + super::engine_world::PATIENCE;
        loop {
            let exits = self.exits(chat_id);
            if exits.len() >= count {
                return exits;
            }
            assert!(std::time::Instant::now() < deadline, "never: {count} exit notes");
            tokio::time::sleep(std::time::Duration::from_millis(25)).await;
        }
    }

    /// Waits for the `count`th exit, and asserts that it was the stop of
    /// 5.10: `SIGKILL` to the group (`config_refused`), the reason
    /// `stopped`, in the middle of the turn, which ended `FAILED` with the
    /// cause `process_exit`.
    pub async fn killed(&self, chat_id: &str, count: usize, turns: usize) {
        let exits = self.wait_exits(chat_id, count).await;
        let exit = &exits[count - 1];
        assert_eq!(
            (exit["reason"].as_str(), exit["signal"].as_str()),
            (Some("stopped"), Some("KILL")),
            "{exit}"
        );
        let ended = self.ended(chat_id, turns).await;
        assert_eq!(ended[turns - 1], (pb::TurnStatus::Failed, "process_exit".to_string()));
        wait_group_gone(self.pids(chat_id)[count - 1]).await;
        assert!(!self.c.bin.join("held-to-the-end").exists(), "stopped in the middle of its turn");
    }

    /// The process IDs of the notes `process` of a chat, oldest first.
    pub fn pids(&self, chat_id: &str) -> Vec<i32> {
        self.c
            .notes(chat_id, "process")
            .iter()
            .map(|note| note["pid"].as_i64().expect("a pid") as i32)
            .collect()
    }

    /// The statuses of the ended turns of a chat, with their categories.
    pub async fn ended(&self, chat_id: &str, count: usize) -> Vec<(pb::TurnStatus, String)> {
        self.c
            .turns(chat_id, count)
            .await
            .iter()
            .filter_map(turn_completed)
            .map(|ended| (ended.status(), ended.error_category.clone()))
            .collect()
    }

    /// A turn that ends `COMPLETED` with no notice and no exit.
    pub async fn passes(&self, chat_id: &str, turns: usize) {
        let ended = self.ended(chat_id, turns).await;
        assert_eq!(ended[turns - 1], (pb::TurnStatus::Completed, String::new()));
        let events = self.c.events(chat_id).await;
        assert!(notices(&events).is_empty(), "{:?}", notices(&events));
        assert!(self.exits(chat_id).is_empty(), "the process lives");
    }
}

pub fn action_notices(events: &[pb::AgentEvent], action: &str) -> Vec<pb::Notice> {
    notices(events).into_iter().filter(|notice| notice.action == action).collect()
}

pub fn project_config_notices(events: &[pb::AgentEvent]) -> Vec<pb::Notice> {
    action_notices(events, "project_config")
}

/// Waits until the process group `pid` has no member left.
pub async fn wait_group_gone(pid: i32) {
    let lives = |pid: i32| rustix::process::Pid::from_raw(pid).is_some_and(|group| rustix::process::test_kill_process_group(group).is_ok());
    let deadline = std::time::Instant::now() + super::engine_world::PATIENCE;
    while lives(pid) {
        assert!(std::time::Instant::now() < deadline, "the group {pid} lives on");
        tokio::time::sleep(std::time::Duration::from_millis(25)).await;
    }
}

pub fn paths(shown: &pb::ProjectConfig) -> Vec<&str> {
    shown.files.iter().map(|file| file.path.as_str()).collect()
}
