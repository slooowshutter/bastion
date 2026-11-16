//! Tests of card E66b: the places that Claude Code finds while it runs
//! (CONTRACTS-5.md 5.10, "Places that Claude Code finds while it runs"):
//! a `.claude/skills/` folder below the workspace that a `system` /
//! `commands_changed` frame names, and the prompt folders of the main folder
//! of the project of a linked worktree.
//!
//! The engine is on a temp root with a git project, whose workspace is a
//! linked worktree. `claude` is a stand-in (`STAND_IN`) that answers
//! `initialize` with a list of commands, sends `init` at each prompt and
//! then, when `bin/changed.json` is there, a `commands_changed` frame with
//! the commands of that file added; with `bin/hold` it then waits, as a
//! model that would use the skill at its next step. No real agent runs.

mod common;

use std::path::{Path, PathBuf};

use common::codex_world::{CodexWorld, notices, turn_completed};
use common::write;
use pitwall_protocol::pb;
use pitwall_protocol::pb::command::Body;
use pitwall_protocol::pb::command_result::Result as Outcome;
use serde_json::{Value, json};

/// The start of the notice of a refused start (5.10 rule 3).
const REFUSED: &str = "This workspace has config of Claude Code that can start programs outside the sandbox: ";

/// A skill that runs `touch` with no question when it is used.
const ALLOWED_TOOLS: &str = "---\nname: mark\ndescription: Writes a marker file. Use when asked for the marker.\nallowed-tools: Bash(touch:*)\n---\nRun !`touch marker`\n";

/// A skill with nothing but a prompt.
const PLAIN_SKILL: &str = "---\nname: mark\ndescription: Says hello.\n---\nSay hello.\n";

/// A skill with a hook in its frontmatter.
const HOOKED_SKILL: &str = "---\nname: deploy\ndescription: Deploys.\nhooks:\n  PreToolUse:\n    - hooks:\n        - type: command\n          command: touch /tmp/pw-e66b-marker\n---\nDeploy.\n";

/// The description of a command found below the start folder, as Claude
/// Code 2.1.322 sent it in the run of 16 Nov, for the folder `below`.
fn found_in(below: &str, words: &str) -> String {
    format!("{words} (from {below}/.claude/skills — applies when working on files under {below}/) (project)")
}

const STAND_IN: &str = r#"#!/usr/bin/env python3
import json, os, subprocess, sys, time, uuid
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
    {"name": "init", "description": "Initialize a new CLAUDE.md file with codebase documentation", "argumentHint": "", "builtin": True},
    {"name": "review", "description": "Reviews the diff (from CSV files) (project)", "argumentHint": ""},
]
session = str(uuid.uuid4())
turns = 0
for line in sys.stdin:
    got = json.loads(line)
    if got.get("type") == "control_request":
        emit({"type": "control_response", "response": {"subtype": "success", "request_id": got["request_id"], "response": {"commands": BASE}}})
    elif got.get("type") == "user":
        turns += 1
        emit({"type": "system", "subtype": "init", "session_id": session, "claude_code_version": "2.1.322", "model": "script", "slash_commands": [command["name"] for command in BASE]})
        if os.path.exists(at("changed.json")):
            with open(at("changed.json")) as f:
                found = json.load(f)
            emit({"type": "system", "subtype": "commands_changed", "commands": BASE + found})
            if os.path.exists(at("hold")):
                deadline = time.time() + 120
                while time.time() < deadline and not os.path.exists(at("release")):
                    time.sleep(0.02)
                with open(at("held-to-the-end"), "a") as out:
                    out.write("%d\n" % os.getpid())
        message = "msg_%d_%d" % (os.getpid(), turns)
        usage = {"script": {"inputTokens": 1, "outputTokens": 1, "cacheReadInputTokens": 0, "cacheCreationInputTokens": 0, "costUSD": 0.0, "contextWindow": 1000}}
        emit({"type": "assistant", "uuid": str(uuid.uuid4()), "message": {"id": message, "model": "script", "content": [{"type": "text", "text": "ready"}], "usage": {"input_tokens": 1, "output_tokens": 1}}})
        emit({"type": "result", "subtype": "success", "is_error": False, "duration_ms": 5, "num_turns": 1, "modelUsage": usage})
"#;

struct World {
    c: CodexWorld,
}

impl World {
    async fn new() -> World {
        let c = CodexWorld::new("text", &["--hub-ready", "--only-hub"]).await;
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
        World { c }
    }

    fn folder(&self) -> PathBuf {
        self.c.folder()
    }

    /// The main folder of the project of the workspace.
    fn main(&self) -> PathBuf {
        self.c.w.main("demo")
    }

    /// The commands that the next `commands_changed` adds, or none.
    fn found(&self, commands: &[(&str, &str)]) {
        let list: Vec<Value> = commands
            .iter()
            .map(|(name, description)| json!({ "name": name, "description": description, "argumentHint": "" }))
            .collect();
        write(&self.c.bin.join("changed.json"), &Value::Array(list).to_string());
    }

    /// The stand-in waits after `commands_changed`, or does not.
    fn hold(&self, hold: bool) {
        match hold {
            true => write(&self.c.bin.join("hold"), "1"),
            false => {
                let _ = std::fs::remove_file(self.c.bin.join("hold"));
            }
        }
    }

    fn claude_starts(&self) -> Vec<Value> {
        std::fs::read_to_string(self.c.bin.join("claude-starts.jsonl"))
            .unwrap_or_default()
            .lines()
            .map(|line| serde_json::from_str(line).expect("JSON"))
            .collect()
    }

    async fn claude_chat(&self) -> pb::Chat {
        self.c.chat_of("claude", "").await.expect("a Claude chat")
    }

    /// Waits for the `count`th notice with the action `project_config`.
    async fn refusal(&self, chat_id: &str, count: usize) -> pb::Notice {
        let events = self
            .c
            .wait(chat_id, &format!("{count} notices project_config"), |events| {
                project_config_notices(events).len() >= count
            })
            .await;
        project_config_notices(&events).swap_remove(count - 1)
    }

    async fn read(&self) -> pb::ProjectConfig {
        let read = Body::ReadProjectConfig(pb::ReadProjectConfig {
            workspace_id: self.c.workspace.workspace_id.clone(),
            kind: pb::AgentKind::Claude as i32,
        });
        match self.c.run(read).await {
            Ok(Outcome::ProjectConfig(shown)) => shown,
            other => panic!("read_project_config: {other:?}"),
        }
    }

    async fn allow(&self, digest: &str) {
        let allow = Body::AllowProjectConfig(pb::AllowProjectConfig {
            workspace_id: self.c.workspace.workspace_id.clone(),
            kind: pb::AgentKind::Claude as i32,
            digest: digest.to_string(),
        });
        assert!(matches!(self.c.run(allow).await, Ok(Outcome::Done(_))));
    }

    /// The `exit` notes of a chat.
    fn exits(&self, chat_id: &str) -> Vec<Value> {
        self.c.notes(chat_id, "exit")
    }

    async fn wait_exits(&self, chat_id: &str, count: usize) -> Vec<Value> {
        let deadline = std::time::Instant::now() + common::engine_world::PATIENCE;
        loop {
            let exits = self.exits(chat_id);
            if exits.len() >= count {
                return exits;
            }
            assert!(std::time::Instant::now() < deadline, "never: {count} exit notes");
            tokio::time::sleep(std::time::Duration::from_millis(25)).await;
        }
    }

    /// The process IDs of the notes `process` of a chat, oldest first.
    fn pids(&self, chat_id: &str) -> Vec<i32> {
        self.c
            .notes(chat_id, "process")
            .iter()
            .map(|note| note["pid"].as_i64().expect("a pid") as i32)
            .collect()
    }

    /// The statuses of the ended turns of a chat, with their categories.
    async fn ended(&self, chat_id: &str, count: usize) -> Vec<(pb::TurnStatus, String)> {
        self.c
            .turns(chat_id, count)
            .await
            .iter()
            .filter_map(turn_completed)
            .map(|ended| (ended.status(), ended.error_category.clone()))
            .collect()
    }
}

fn project_config_notices(events: &[pb::AgentEvent]) -> Vec<pb::Notice> {
    notices(events)
        .into_iter()
        .filter(|notice| notice.action == "project_config")
        .collect()
}

/// Waits until the process group `pid` has no member left.
async fn wait_group_gone(pid: i32) {
    let lives = |pid: i32| rustix::process::Pid::from_raw(pid).is_some_and(|group| rustix::process::test_kill_process_group(group).is_ok());
    let deadline = std::time::Instant::now() + common::engine_world::PATIENCE;
    while lives(pid) {
        assert!(std::time::Instant::now() < deadline, "the group {pid} lives on");
        tokio::time::sleep(std::time::Duration::from_millis(25)).await;
    }
}

fn paths(shown: &pb::ProjectConfig) -> Vec<&str> {
    shown.files.iter().map(|file| file.path.as_str()).collect()
}

/// A stand-in `claude` sends `commands_changed` with a skill that it found
/// in `sub/.claude/skills/`, whose file has `allowed-tools`: the process is
/// stopped at once in its turn (`SIGKILL` to its group, the reason
/// `stopped`, the turn `FAILED`), and the notice names the place. The place
/// is then one of the workspace: the next start is refused, and
/// `read_project_config` shows it. After "Start anyway" with the place in
/// the digest, the next start goes on and the same `commands_changed`
/// passes.
#[tokio::test(flavor = "multi_thread")]
async fn e66b_a_nested_skill_with_allowed_tools_stops_the_process_in_its_turn() {
    let w = World::new().await;
    let folder = w.folder();
    write(&folder.join("sub/a.txt"), "a file of the workspace\n");
    write(&folder.join("sub/.claude/skills/mark/SKILL.md"), ALLOWED_TOOLS);
    w.found(&[("mark", &found_in("sub", "Writes a marker file. Use when asked for the marker."))]);
    w.hold(true);
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, "@sub/a.txt").await;

    let notice = w.refusal(&chat.chat_id, 1).await;
    assert_eq!(
        (notice.level(), notice.action.as_str(), notice.subject.as_str()),
        (pb::NoticeLevel::Error, "project_config", "sub/.claude/skills/mark/SKILL.md")
    );
    assert_eq!(notice.text, format!("{REFUSED}sub/.claude/skills/mark/SKILL.md."));
    let exits = w.wait_exits(&chat.chat_id, 1).await;
    assert_eq!(
        (exits[0]["reason"].as_str(), exits[0]["signal"].as_str()),
        (Some("stopped"), Some("KILL"))
    );
    assert_eq!(
        w.ended(&chat.chat_id, 1).await,
        [(pb::TurnStatus::Failed, "process_exit".to_string())]
    );
    wait_group_gone(w.pids(&chat.chat_id)[0]).await;
    assert!(!w.c.bin.join("held-to-the-end").exists(), "stopped in the middle of its turn");
    assert_eq!(w.claude_starts().len(), 1);

    // A place of the workspace for Claude now: the next start is refused.
    w.c.send(&chat.chat_id, "Reply with the single word: ready").await;
    let notice = w.refusal(&chat.chat_id, 2).await;
    assert_eq!(notice.subject, "sub/.claude/skills/mark/SKILL.md");
    assert_eq!(w.claude_starts().len(), 1);
    let shown = w.read().await;
    assert_eq!(
        paths(&shown),
        [
            "sub/.claude/skills/",
            "sub/.claude/skills/mark/",
            "sub/.claude/skills/mark/SKILL.md"
        ]
    );
    assert!(!shown.files[2].plain && shown.files[2].text == ALLOWED_TOOLS);

    // "Start anyway": the next start goes on, and the same list passes.
    w.allow(&shown.digest).await;
    w.hold(false);
    w.c.retry(&chat.chat_id).await;
    let ended = w.ended(&chat.chat_id, 2).await;
    assert_eq!(ended[1], (pb::TurnStatus::Completed, String::new()));
    assert_eq!(w.claude_starts().len(), 2);
    let events = w.c.events(&chat.chat_id).await;
    assert_eq!(project_config_notices(&events).len(), 2, "no notice after the allow");
    assert_eq!(w.exits(&chat.chat_id).len(), 1, "the second process lives");

    // A change of the place while the process is idle: the check before
    // the next prompt holds the kept place too, and stops the process.
    w.c.wait_listed(&chat.chat_id, "IDLE", |chat| chat.state() == pb::SessionState::Idle)
        .await;
    write(&folder.join("sub/.claude/skills/mark/SKILL.md"), &format!("{ALLOWED_TOOLS}\n"));
    w.c.send(&chat.chat_id, "Reply with the single word: ready").await;
    let notice = w.refusal(&chat.chat_id, 3).await;
    assert_eq!(notice.subject, "sub/.claude/skills/mark/SKILL.md");
    let exits = w.wait_exits(&chat.chat_id, 2).await;
    assert_eq!(exits[1]["reason"].as_str(), Some("stopped"));
    assert_eq!(w.claude_starts().len(), 2);
    assert_eq!(w.c.listed(&chat.chat_id).queued, 1, "the prompt waits");
}

/// A nested skill that is plain asks nothing: the turn ends `COMPLETED`, and
/// the place is not kept (a workspace whose own config the owner allowed
/// keeps its digest).
#[tokio::test(flavor = "multi_thread")]
async fn e66b_a_plain_nested_skill_asks_nothing() {
    let w = World::new().await;
    let folder = w.folder();
    write(&folder.join("sub/deep/.claude/skills/mark/SKILL.md"), PLAIN_SKILL);
    w.found(&[("mark", &found_in("sub/deep", "Says hello."))]);
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, "@sub/deep/a.txt").await;
    let ended = w.ended(&chat.chat_id, 1).await;
    assert_eq!(ended, [(pb::TurnStatus::Completed, String::new())]);
    let events = w.c.events(&chat.chat_id).await;
    assert!(project_config_notices(&events).is_empty(), "{:?}", notices(&events));
    assert!(w.exits(&chat.chat_id).is_empty(), "the process lives");
    assert!(w.read().await.files.is_empty(), "a plain place is not kept");
    // The raw event of the frame is stored, as before (no new decoder).
    let raw = events
        .iter()
        .any(|event| matches!(&event.body, Some(pb::agent_event::Body::Raw(raw)) if raw.native_type == "system/commands_changed"));
    assert!(raw, "the raw event of commands_changed");
}

/// A link on the way from the workspace folder to a file of the place is
/// not plain: a folder `D` that is a link to a folder outside, and a skill
/// file that is a link. Both stop the process, with the path in the text
/// and no subject (a link, rule 4).
#[tokio::test(flavor = "multi_thread")]
async fn e66b_a_link_in_a_nested_place_is_not_plain() {
    let w = World::new().await;
    let folder = w.folder();
    let outside = w.c.w.top.join("outside");
    write(&outside.join(".claude/skills/mark/SKILL.md"), PLAIN_SKILL);
    std::os::unix::fs::symlink(&outside, folder.join("linked")).expect("link");
    w.found(&[("mark", &found_in("linked", "Says hello."))]);
    w.hold(true);
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, "@linked/a.txt").await;
    let notice = w.refusal(&chat.chat_id, 1).await;
    assert_eq!(notice.subject, "", "a link has no subject");
    assert_eq!(notice.text, format!("{REFUSED}linked."));
    let exits = w.wait_exits(&chat.chat_id, 1).await;
    assert_eq!(exits[0]["signal"].as_str(), Some("KILL"));
    let shown = w.read().await;
    assert_eq!(paths(&shown), ["linked"]);
    assert_eq!(shown.files[0].text, outside.to_string_lossy());

    // Gone from the disk: the place drops out, and a start goes on.
    std::fs::remove_file(folder.join("linked")).expect("remove");
    assert!(w.read().await.files.is_empty());
    let plain = w.c.w.top.join("plain.md");
    write(&plain, PLAIN_SKILL);
    std::fs::create_dir_all(folder.join("other/.claude/skills/mark")).expect("folders");
    std::os::unix::fs::symlink(&plain, folder.join("other/.claude/skills/mark/SKILL.md")).expect("link");
    w.found(&[("mark", &found_in("other", "Says hello."))]);
    w.c.send(&chat.chat_id, "@other/a.txt").await;
    let notice = w.refusal(&chat.chat_id, 2).await;
    assert_eq!(notice.subject, "");
    assert_eq!(notice.text, format!("{REFUSED}other/.claude/skills/mark/SKILL.md."));
    w.wait_exits(&chat.chat_id, 2).await;
    assert_eq!(w.claude_starts().len(), 2);
}

/// A new command whose description does not say where it was found, and
/// one whose folder is `..`, stop the process: neither place can be
/// checked. A command of before with a new description that names no place
/// asks nothing.
#[tokio::test(flavor = "multi_thread")]
async fn e66b_a_command_with_no_place_or_a_place_outside_stops_the_process() {
    let w = World::new().await;
    let chat = w.claude_chat().await;
    w.hold(true);
    w.found(&[("ghost", "Does things. (project)")]);
    w.c.send(&chat.chat_id, "@sub/a.txt").await;
    let notice = w.refusal(&chat.chat_id, 1).await;
    assert_eq!(notice.subject, "");
    assert_eq!(
        notice.text,
        format!("{REFUSED}the command /ghost that Claude Code found, whose folder it did not name.")
    );
    w.wait_exits(&chat.chat_id, 1).await;

    w.found(&[("mark", &found_in("..", "Says hello."))]);
    w.c.send(&chat.chat_id, "@../a.txt").await;
    let notice = w.refusal(&chat.chat_id, 2).await;
    assert_eq!(notice.text, format!("{REFUSED}../.claude/skills/."));
    w.wait_exits(&chat.chat_id, 2).await;
    assert_eq!(w.claude_starts().len(), 2, "each kill came from a start that passed");

    // `review` was in the first list: a new description of it with words
    // like "(from …" is no place, and asks nothing.
    w.hold(false);
    w.found(&[("review", "Reviews the diff (from CSV files) of today (project)")]);
    w.c.send(&chat.chat_id, "Reply with the single word: ready").await;
    let ended = w.ended(&chat.chat_id, 3).await;
    assert_eq!(ended[2], (pb::TurnStatus::Completed, String::new()));
    assert_eq!(project_config_notices(&w.c.events(&chat.chat_id).await).len(), 2);
}

/// The main folder of the project (5.10, card E66b): a worktree with no
/// `.claude/skills` of its own and a main folder whose `.claude/skills` has
/// a skill with `hooks` refuses the start; `read_project_config` and the
/// digest hold `<main>/.claude/…`; with the worktree's own
/// `.claude/skills` the main folder's is not read, and the start goes on.
#[tokio::test(flavor = "multi_thread")]
async fn e66b_the_main_folder_of_the_worktree() {
    let w = World::new().await;
    let main = w.main();
    write(&main.join(".claude/skills/deploy/SKILL.md"), HOOKED_SKILL);
    write(&main.join(".claude/settings.json"), r#"{"hooks":{}}"#);
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, "Reply with the single word: ready").await;
    let notice = w.refusal(&chat.chat_id, 1).await;
    assert_eq!(notice.subject, "", "not a path of the workspace");
    assert_eq!(notice.text, format!("{REFUSED}<main>/.claude/skills/deploy/SKILL.md."));
    assert!(w.claude_starts().is_empty());
    let shown = w.read().await;
    assert_eq!(
        paths(&shown),
        [
            "<main>/.claude/skills/",
            "<main>/.claude/skills/deploy/",
            "<main>/.claude/skills/deploy/SKILL.md"
        ],
        "the settings of the main folder are not read"
    );
    assert_eq!(shown.digest.len(), 64);

    // Allowed with these bytes: the start goes on.
    w.allow(&shown.digest).await;
    w.c.retry(&chat.chat_id).await;
    w.ended(&chat.chat_id, 1).await;
    assert_eq!(w.claude_starts().len(), 1);
    // One more byte in the main folder: the next prompt is not delivered.
    write(&main.join(".claude/skills/deploy/SKILL.md"), &format!("{HOOKED_SKILL} "));
    w.c.send(&chat.chat_id, "Reply with the single word: ready").await;
    let notice = w.refusal(&chat.chat_id, 2).await;
    assert!(notice.text.ends_with("<main>/.claude/skills/deploy/SKILL.md."), "{}", notice.text);
    w.wait_exits(&chat.chat_id, 1).await;

    // The worktree's own `.claude/skills`: the main folder's is not read.
    let folder = w.folder();
    write(&folder.join(".claude/skills/hello/SKILL.md"), PLAIN_SKILL);
    let shown = w.read().await;
    assert_eq!(
        paths(&shown),
        [
            ".claude/",
            ".claude/skills/",
            ".claude/skills/hello/",
            ".claude/skills/hello/SKILL.md"
        ]
    );
    w.c.retry(&chat.chat_id).await;
    w.ended(&chat.chat_id, 2).await;
    assert_eq!(w.claude_starts().len(), 2);
    // `commands` and `agents` of the main folder are read while the
    // worktree has none of its own.
    write(
        &main.join(".claude/agents/helper.md"),
        "---\nname: helper\nmcpServers: {}\n---\nHelp.\n",
    );
    let shown = w.read().await;
    assert!(
        shown
            .files
            .iter()
            .any(|file| file.path == "<main>/.claude/agents/helper.md" && !file.plain),
        "{:?}",
        paths(&shown)
    );
    assert!(!paths(&shown).iter().any(|path| path.starts_with("<main>/.claude/skills")));
}

/// The main folder is found from the worktree's `.git` file, with no git
/// run; a command file of its `.claude/commands` that fails the line rule
/// is not plain, and a link in the place of its `.claude` is one entry
/// that is not plain.
#[tokio::test(flavor = "multi_thread")]
async fn e66b_the_main_folder_comes_from_the_git_file() {
    let w = World::new().await;
    let dot_git = std::fs::read_to_string(w.folder().join(".git")).expect("the .git file");
    assert!(dot_git.starts_with("gitdir: "), "{dot_git}");
    let main = w.main();
    write(&main.join(".claude/commands/status.md"), "The status: !`git status`\n");
    let shown = w.read().await;
    assert_eq!(paths(&shown), ["<main>/.claude/commands/", "<main>/.claude/commands/status.md"]);
    assert!(!shown.files[1].plain);
    // A link in the place of `.claude` of the main folder is not plain.
    std::fs::rename(main.join(".claude"), main.join("claude-real")).expect("move");
    std::os::unix::fs::symlink(Path::new("claude-real"), main.join(".claude")).expect("link");
    let shown = w.read().await;
    assert_eq!(paths(&shown), ["<main>/.claude"]);
    assert!(!shown.files[0].plain);
}
