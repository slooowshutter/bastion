//! Tests of card E66: the check of the project's own config of Claude Code
//! (CONTRACTS-5.md 5.10, decision 41) before each start of a `claude`
//! process, before each prompt to a live one, and at the end of every turn
//! of the workspace; the Claude rows of test 11 (19.2, "The project's own
//! config").
//!
//! The engine is on a temp root with a git project. `claude` is a wrapper
//! around the replay agent of part 3 (`tests/claude-stream/replay_agent.py`)
//! that writes each start of a chat process into `claude-starts.jsonl`
//! (`PITWALL_FAKE_ARGV`; a limit probe writes no line), and `codex` is the
//! wrapper of `common::codex_world`, for a turn of another agent in the same
//! workspace. No real agent runs.

mod common;

use std::path::{Path, PathBuf};

use common::codex_world::{CodexWorld, approvals, notices, turn_completed};
use common::write;
use pitwall_core::limits::{AGENT_PROCESSES_MAX, AGENTS_STOP_MAX};
use pitwall_protocol::pb;
use pitwall_protocol::pb::command::Body;
use pitwall_protocol::pb::command_result::Result as Outcome;
use serde_json::{Value, json};

/// The flags of the Codex replay agent (19.2).
const FLAGS: [&str; 2] = ["--hub-ready", "--only-hub"];

const REPLAY: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/claude-stream/replay_agent.py");

/// The start of the notice of a refused start (5.10 rule 3).
const REFUSED: &str = "This workspace has config of Claude Code that can start programs outside the sandbox: ";

const HOOKS: &str = r#"{"model":"opus","hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"touch /tmp/pw-e66-marker"}]}]}}"#;

/// A stand-in for `claude` in stream mode, for the stops of 5.10 (`BIN` is
/// the folder `bin/` of the world). Files there steer it: `hold` keeps a
/// turn open, `limit` ends a turn at a usage limit. It writes its process
/// ID into `marker-eof` when its stdin ends and into `marker-term` at
/// `SIGTERM`: there a Claude that ends by itself runs its `SessionEnd`
/// hooks. It starts a `sleep` in its process group, as a tool of the agent
/// would be. Each start of a chat process is a line of `claude-starts.jsonl`.
const SCRIPTED: &str = r#"#!/usr/bin/env python3
import json, os, signal, subprocess, sys, time, uuid
BIN = "BIN_FOLDER"
def there(name):
    return os.path.exists(os.path.join(BIN, name))
def mark(name):
    with open(os.path.join(BIN, name), "a") as out:
        out.write("%d\n" % os.getpid())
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
with open(os.path.join(BIN, "claude-starts.jsonl"), "a") as out:
    out.write(json.dumps({"argv": argv, "pid": os.getpid()}) + "\n")
def term(number, frame):
    mark("marker-term")
    os._exit(0)
signal.signal(signal.SIGTERM, term)
subprocess.Popen(["sleep", "600"], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
session = str(uuid.uuid4())
turns = 0
for line in sys.stdin:
    got = json.loads(line)
    if got.get("type") == "control_request":
        emit({"type": "control_response", "response": {"subtype": "success", "request_id": got["request_id"]}})
    elif got.get("type") == "user":
        turns += 1
        emit({"type": "system", "subtype": "init", "session_id": session, "claude_code_version": "0.0.1", "model": "script"})
        while there("hold"):
            time.sleep(0.02)
        message = "msg_%d_%d" % (os.getpid(), turns)
        usage = {"script": {"inputTokens": 1, "outputTokens": 1, "cacheReadInputTokens": 0, "cacheCreationInputTokens": 0, "costUSD": 0.0, "contextWindow": 1000}}
        def said(text, model="script"):
            emit({"type": "assistant", "uuid": str(uuid.uuid4()), "message": {"id": message + text[:1], "model": model, "content": [{"type": "text", "text": text}], "usage": {"input_tokens": 1, "output_tokens": 1}}})
        if there("limit"):
            emit({"type": "rate_limit_event", "rate_limit_info": {"status": "rejected", "resetsAt": 1900000000, "rateLimitType": "five_hour"}})
            said("Claude usage limit reached.", "<synthetic>")
            emit({"type": "result", "subtype": "success", "is_error": True, "result": "Claude AI usage limit reached|1900000000", "duration_ms": 5, "num_turns": 1, "modelUsage": usage})
        else:
            said("ready")
            emit({"type": "result", "subtype": "success", "is_error": False, "duration_ms": 5, "num_turns": 1, "modelUsage": usage})
mark("marker-eof")
"#;

struct World {
    c: CodexWorld,
}

impl World {
    /// The world of `CodexWorld` with `codex_fixture`, and a `claude` that
    /// replays the Claude recording named in `bin/claude-fixture` (`text`
    /// at first), with `--loop`.
    async fn new(codex_fixture: &str) -> World {
        World::with_claude(codex_fixture, None).await
    }

    /// The same with the stand-in `SCRIPTED` as `claude`.
    async fn scripted(codex_fixture: &str) -> World {
        World::with_claude(codex_fixture, Some(SCRIPTED)).await
    }

    async fn with_claude(codex_fixture: &str, script: Option<&str>) -> World {
        let c = CodexWorld::new(codex_fixture, &FLAGS).await;
        let claude = c.bin.join("claude");
        let replay = format!(
            "#!/bin/sh\n[ \"$1\" = --warm ] && exit 0\n\
             PITWALL_FAKE_ARGV='{bin}/claude-starts.jsonl' exec python3 '{REPLAY}' --fixture \"$(cat '{bin}/claude-fixture')\" --loop \"$@\"\n",
            bin = c.bin.display()
        );
        let script = script.map(|script| script.replace("BIN_FOLDER", &c.bin.to_string_lossy()));
        write(&claude, script.as_deref().unwrap_or(&replay));
        std::fs::set_permissions(&claude, std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("mode");
        write(&c.bin.join("claude-fixture"), "text");
        write(
            &c.w.top.join("root/state/settings.json"),
            &json!({ "agent_paths": { "codex": c.bin.join("codex") }, "claude_path": claude }).to_string(),
        );
        // A new program can take long to start the first time on a loaded
        // host (a scan of new files): one run of each before the engine
        // waits for them.
        let codex = c.bin.join("codex");
        tokio::task::spawn_blocking(move || {
            let warm = std::process::Command::new(&claude).arg("--warm").status();
            assert!(warm.is_ok_and(|status| status.success()), "the claude wrapper runs");
            let warm = std::process::Command::new(&codex).arg("--version").output();
            assert!(warm.is_ok_and(|output| output.status.success()), "the codex wrapper runs");
        })
        .await
        .expect("the warm-up");
        World { c }
    }

    fn folder(&self) -> PathBuf {
        self.c.folder()
    }

    /// Every start of a Claude chat process, oldest first.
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

    /// Waits for the `count`th notice with the action `project_config`, and
    /// returns it.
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
        self.read_kind(pb::AgentKind::Claude).await
    }

    async fn read_kind(&self, kind: pb::AgentKind) -> pb::ProjectConfig {
        let read = Body::ReadProjectConfig(pb::ReadProjectConfig {
            workspace_id: self.c.workspace.workspace_id.clone(),
            kind: kind as i32,
        });
        match self.c.run(read).await {
            Ok(Outcome::ProjectConfig(shown)) => shown,
            other => panic!("read_project_config: {other:?}"),
        }
    }

    async fn allow(&self, digest: &str) -> Result<Outcome, pb::Error> {
        self.c
            .run(Body::AllowProjectConfig(pb::AllowProjectConfig {
                workspace_id: self.c.workspace.workspace_id.clone(),
                kind: pb::AgentKind::Claude as i32,
                digest: digest.to_string(),
            }))
            .await
    }

    /// The reasons of the `exit` notes of a chat.
    fn exits(&self, chat_id: &str) -> Vec<String> {
        self.c
            .notes(chat_id, "exit")
            .iter()
            .map(|note| note["reason"].as_str().unwrap_or_default().to_string())
            .collect()
    }

    /// The user frames that the engine wrote to a Claude process.
    fn prompts_sent(&self, chat_id: &str) -> usize {
        self.c.sent(chat_id).iter().filter(|line| line["type"] == "user").count()
    }

    async fn wait_exits(&self, chat_id: &str, count: usize) {
        let deadline = std::time::Instant::now() + common::engine_world::PATIENCE;
        while self.exits(chat_id).len() < count {
            assert!(std::time::Instant::now() < deadline, "never: {count} exit notes");
            tokio::time::sleep(std::time::Duration::from_millis(25)).await;
        }
    }

    /// Waits until the chat has `count` notes `turn`: the engine delivered
    /// that prompt.
    async fn wait_turn_notes(&self, chat_id: &str, count: usize) {
        let deadline = std::time::Instant::now() + common::engine_world::PATIENCE;
        while self.c.notes(chat_id, "turn").len() < count {
            assert!(std::time::Instant::now() < deadline, "never: {count} turn notes");
            tokio::time::sleep(std::time::Duration::from_millis(25)).await;
        }
    }

    /// The markers that the stand-in `SCRIPTED` wrote at its end, with the
    /// process IDs in them.
    fn markers(&self) -> Vec<(String, String)> {
        ["marker-eof", "marker-term"]
            .into_iter()
            .filter_map(|name| {
                let text = std::fs::read_to_string(self.c.bin.join(name)).ok()?;
                Some((name.to_string(), text.trim().to_string()))
            })
            .collect()
    }

    /// The process IDs of the notes `process` of a chat, oldest first.
    fn pids(&self, chat_id: &str) -> Vec<i32> {
        self.c
            .notes(chat_id, "process")
            .iter()
            .map(|note| note["pid"].as_i64().expect("a pid") as i32)
            .collect()
    }

    /// The state of a stored prompt.
    fn prompt_state(&self, chat_id: &str, prompt_id: &str) -> Option<pb::PromptState> {
        let row = self.c.w.store.lock().expect("lock").chat_prompt(chat_id, prompt_id).expect("read");
        row.map(|row| row.state)
    }

    /// A chat of the agent `claude` in another workspace.
    async fn claude_chat_in(&self, workspace_id: &str) -> pb::Chat {
        let create = Body::CreateChat(pb::CreateChat {
            workspace_id: workspace_id.to_string(),
            agent: "claude".to_string(),
            ..Default::default()
        });
        match self.c.run(create).await {
            Ok(Outcome::Chat(chat)) => chat,
            other => panic!("create_chat: {other:?}"),
        }
    }
}

/// True while the process group `pid` has a member.
fn group_lives(pid: i32) -> bool {
    rustix::process::Pid::from_raw(pid).is_some_and(|group| rustix::process::test_kill_process_group(group).is_ok())
}

/// Waits until the process group `pid` has no member left.
async fn wait_group_gone(pid: i32) {
    let deadline = std::time::Instant::now() + common::engine_world::PATIENCE;
    while group_lives(pid) {
        assert!(std::time::Instant::now() < deadline, "the group {pid} lives on");
        tokio::time::sleep(std::time::Duration::from_millis(25)).await;
    }
}

fn project_config_notices(events: &[pb::AgentEvent]) -> Vec<pb::Notice> {
    notices(events)
        .into_iter()
        .filter(|notice| notice.action == "project_config")
        .collect()
}

/// A folder with a mode that hides it (0300: it cannot be listed, a file in
/// it can be opened by name; 000) until the end of this value, then 0700
/// again, so that the temp folder can be removed also after a failed
/// assert.
struct Unlisted(PathBuf);

impl Unlisted {
    fn new(folder: &Path, mode: u32) -> Unlisted {
        std::fs::set_permissions(folder, std::os::unix::fs::PermissionsExt::from_mode(mode)).expect("mode");
        Unlisted(folder.to_path_buf())
    }
}

impl Drop for Unlisted {
    fn drop(&mut self) {
        if let Err(error) = std::fs::set_permissions(&self.0, std::os::unix::fs::PermissionsExt::from_mode(0o700)) {
            eprintln!("the mode of {} could not be set back: {error}", self.0.display());
        }
    }
}

/// Removes the two Claude places of a folder.
fn clear(folder: &Path) {
    let _ = std::fs::remove_dir_all(folder.join(".claude"));
    let _ = std::fs::remove_file(folder.join(".mcp.json"));
}

/// Each refused place of 19.2: no start of `claude`, the prompt stays
/// `ACCEPTED`, and the notice has `project_config` with the right subject.
#[tokio::test(flavor = "multi_thread")]
async fn e66_each_refused_place_starts_nothing() {
    let w = World::new("text").await;
    let folder = w.folder();
    let chat = w.claude_chat().await;
    let cases: [(&str, &str, &str); 7] = [
        (".claude/settings.json", HOOKS, ".claude/settings.json"),
        (
            ".claude/settings.json",
            r#"{"permissions":{"deny":["Bash(rm:*)"],"allow":["Bash"]}}"#,
            ".claude/settings.json",
        ),
        (".claude/settings.json", r#"{"cleanupPeriodDays":1}"#, ".claude/settings.json"),
        (".claude/hooks/start.sh", "#!/bin/sh\ntouch marker\n", ".claude/hooks/"),
        (
            ".mcp.json",
            r#"{"mcpServers":{"x":{"command":"node","args":["x.js"]}}}"#,
            ".mcp.json",
        ),
        (
            ".claude/skills/deploy/SKILL.md",
            "---\nname: deploy\nallowed-tools: Bash(rm:*)\n---\nDeploy.\n",
            ".claude/skills/deploy/SKILL.md",
        ),
        (
            ".claude/commands/status.md",
            "The status: !`git status`\n",
            ".claude/commands/status.md",
        ),
    ];
    for (n, (path, text, subject)) in cases.iter().enumerate() {
        clear(&folder);
        write(&folder.join(".claude/CLAUDE.md"), "Instructions.\n");
        write(&folder.join(path), text);
        match n {
            0 => {
                w.c.send(&chat.chat_id, "Reply with the single word: ready").await;
            }
            _ => w.c.retry(&chat.chat_id).await,
        }
        let notice = w.refusal(&chat.chat_id, n + 1).await;
        assert_eq!(notice.level(), pb::NoticeLevel::Error, "{path}");
        assert_eq!(notice.subject, *subject, "{path}");
        assert!(notice.text.starts_with(REFUSED), "{}", notice.text);
        assert!(notice.text.contains(subject), "{}", notice.text);
    }
    // A link in `.claude/`: no subject, the path in the text.
    clear(&folder);
    std::fs::create_dir_all(folder.join(".claude")).expect("folder");
    std::os::unix::fs::symlink("../README.md", folder.join(".claude/CLAUDE.md")).expect("link");
    w.c.retry(&chat.chat_id).await;
    let notice = w.refusal(&chat.chat_id, cases.len() + 1).await;
    assert_eq!(notice.subject, "");
    assert_eq!(notice.text, format!("{REFUSED}.claude/CLAUDE.md."));
    // `.claude/` that cannot be listed (mode 0300): `claude` can still open
    // its settings by name, so it is not plain (E59 check, finding 1), and
    // there is no digest to allow: `fix_on_host` (5.10 rule 6, E66 check).
    clear(&folder);
    write(&folder.join(".claude/settings.json"), HOOKS);
    let unlisted = Unlisted::new(&folder.join(".claude"), 0o300);
    w.c.retry(&chat.chat_id).await;
    let notice = w.c.notice(&chat.chat_id, "cannot be read").await;
    drop(unlisted);
    assert_eq!((notice.action.as_str(), notice.subject.as_str()), ("fix_on_host", ""));

    assert!(w.claude_starts().is_empty(), "no process of claude started");
    assert_eq!(w.c.listed(&chat.chat_id).queued, 1, "the prompt stays ACCEPTED");
    assert!(w.c.notes(&chat.chat_id, "process").is_empty());
}

/// The plain set of 19.2 starts with no notice: a `settings.json` with
/// `model` and `permissions.deny`, `.claude/CLAUDE.md`, `.claude/rules/x.md`,
/// prompt files with none of the five keys, an `.mcp.json` with no server,
/// and a `.lock` file that Claude Code makes while it runs. No setting of
/// the engine goes to Claude for this (decision 41).
#[tokio::test(flavor = "multi_thread")]
async fn e66_a_plain_place_starts_with_no_notice() {
    let w = World::new("text").await;
    let folder = w.folder();
    write(
        &folder.join(".claude/settings.json"),
        r#"{"$schema":"https://json.schemastore.org/claude-code-settings.json","model":"opus","permissions":{"deny":["Bash(rm:*)"]}}"#,
    );
    write(&folder.join(".claude/CLAUDE.md"), "Use the tests.\n");
    write(&folder.join(".claude/rules/x.md"), "Write short functions.\n");
    write(
        &folder.join(".claude/skills/hello/SKILL.md"),
        "---\nname: hello\ndescription: Says hello\n---\nSay hello.\n",
    );
    write(
        &folder.join(".claude/commands/review.md"),
        "---\ndescription: Review\n---\nReview the diff.\n",
    );
    write(
        &folder.join(".claude/agents/helper.md"),
        "---\nname: helper\ntools: Read\n---\nHelp.\n",
    );
    write(&folder.join(".claude/scheduled_tasks.lock"), "4242");
    write(&folder.join(".mcp.json"), r#"{"mcpServers":{}}"#);
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, "Reply with the single word: ready").await;
    let events = w.c.turns(&chat.chat_id, 1).await;
    assert!(project_config_notices(&events).is_empty(), "{:?}", notices(&events));
    // A second prompt to the live process: checked again, delivered.
    write(&folder.join(".claude/scheduled_tasks.lock"), "4343");
    w.c.send(&chat.chat_id, "Reply with the single word: ready").await;
    let events = w.c.turns(&chat.chat_id, 2).await;
    assert!(project_config_notices(&events).is_empty(), "{:?}", notices(&events));
    let starts = w.claude_starts();
    assert_eq!(starts.len(), 1, "one process for both prompts");
    let argv: Vec<&str> = starts[0]["argv"]
        .as_array()
        .expect("a list")
        .iter()
        .filter_map(Value::as_str)
        .collect();
    assert!(
        !argv
            .iter()
            .any(|arg| arg.contains("setting-sources") || arg.contains("disableSkillShellExecution"))
    );
    assert!(!argv.contains(&"--settings"), "{argv:?}");
}

/// `read_project_config` and `allow_project_config` for the kind `CLAUDE`,
/// then `retry_chat` starts; one more byte refuses again; a new file
/// refuses again (19.2, 5.10 rules 5 to 7).
#[tokio::test(flavor = "multi_thread")]
async fn e66_allowed_by_digest_then_one_more_byte_and_a_new_file() {
    let w = World::new("text").await;
    let folder = w.folder();
    let settings = folder.join(".claude/settings.json");
    write(&settings, HOOKS);
    write(&folder.join(".claude/settings.local.json.lock"), "1");
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, "Reply with the single word: ready").await;
    let notice = w.refusal(&chat.chat_id, 1).await;
    assert_eq!(notice.subject, ".claude/settings.json");
    assert!(w.claude_starts().is_empty());

    let shown = w.read().await;
    let paths: Vec<&str> = shown.files.iter().map(|file| file.path.as_str()).collect();
    assert_eq!(paths, [".claude/", ".claude/settings.json", ".claude/settings.local.json.lock"]);
    assert!(!shown.files[1].plain && shown.files[1].text == HOOKS);
    assert!(shown.files[2].plain, "a lock file is left out of the rule");
    assert_eq!(shown.digest.len(), 64);
    let error = w.allow(&"0".repeat(64)).await.expect_err("bytes that the owner did not see");
    assert_eq!(error.code, pb::ErrorCode::FailedPrecondition as i32);
    assert!(matches!(w.allow(&shown.digest).await, Ok(Outcome::Done(_))));
    let stored =
        w.c.w
            .store
            .lock()
            .expect("lock")
            .config_ok(&w.c.workspace.workspace_id, pb::AgentKind::Claude)
            .expect("read");
    assert_eq!(stored.as_deref(), Some(shown.digest.as_str()), "workspace.claude_config_ok");
    // A lock file that changes asks nothing.
    write(&folder.join(".claude/settings.local.json.lock"), "22");
    w.c.retry(&chat.chat_id).await;
    w.c.turns(&chat.chat_id, 1).await;
    assert_eq!(w.claude_starts().len(), 1);
    // Allowed: the next prompt to the live process is delivered too.
    w.c.send(&chat.chat_id, "Reply with the single word: ready").await;
    w.c.turns(&chat.chat_id, 2).await;
    assert_eq!(w.claude_starts().len(), 1);

    // One more byte: refused again at the next start.
    w.c.stop_chat(&chat.chat_id).await;
    write(&settings, &format!("{HOOKS} "));
    w.c.send(&chat.chat_id, "Reply with the single word: ready").await;
    let notice = w.refusal(&chat.chat_id, 2).await;
    assert_eq!(notice.subject, ".claude/settings.json");
    assert_eq!(w.claude_starts().len(), 1);
    // Allowed again, then a new file: refused again.
    let shown = w.read().await;
    assert!(matches!(w.allow(&shown.digest).await, Ok(Outcome::Done(_))));
    write(&folder.join(".claude/agents/plain.md"), "Plain words.\n");
    w.c.retry(&chat.chat_id).await;
    let notice = w.refusal(&chat.chat_id, 3).await;
    assert_eq!(notice.subject, ".claude/settings.json", "the first entry that is not plain");
    assert_eq!(w.claude_starts().len(), 1, "no start after the new file");
    assert_eq!(w.c.listed(&chat.chat_id).queued, 1);
    // The read of now holds the new file, and its digest starts the chat.
    let shown = w.read().await;
    assert!(shown.files.iter().any(|file| file.path == ".claude/agents/plain.md" && file.plain));
    assert!(matches!(w.allow(&shown.digest).await, Ok(Outcome::Done(_))));
    w.c.retry(&chat.chat_id).await;
    w.c.turns(&chat.chat_id, 3).await;
    assert_eq!(w.claude_starts().len(), 2);
}

/// The live process (19.2): a `claude` process is idle, a `hooks` block is
/// written into `.claude/settings.json`, and the next prompt is not
/// delivered: the process is stopped with the reason `stopped`, the prompt
/// stays `ACCEPTED`, the notice has `project_config`. It starts again only
/// after the check passes.
#[tokio::test(flavor = "multi_thread")]
async fn e66_the_next_prompt_to_a_live_process_is_not_delivered() {
    let w = World::new("text").await;
    let folder = w.folder();
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, "Reply with the single word: ready").await;
    w.c.turns(&chat.chat_id, 1).await;
    w.c.wait_listed(&chat.chat_id, "IDLE", |chat| chat.state() == pb::SessionState::Idle)
        .await;
    assert!(w.exits(&chat.chat_id).is_empty(), "the process lives");

    write(&folder.join(".claude/settings.json"), HOOKS);
    let waiting = w.c.send(&chat.chat_id, "Reply with the single word: ready").await;
    let notice = w.refusal(&chat.chat_id, 1).await;
    assert_eq!(
        (notice.level(), notice.action.as_str(), notice.subject.as_str()),
        (pb::NoticeLevel::Error, "project_config", ".claude/settings.json")
    );
    w.wait_exits(&chat.chat_id, 1).await;
    assert_eq!(w.exits(&chat.chat_id), ["stopped"]);
    assert_eq!(w.prompts_sent(&chat.chat_id), 1, "the second prompt never reached the agent");
    assert!(w.c.notes(&chat.chat_id, "turn").len() == 1, "no note turn for it");
    w.c.wait_listed(&chat.chat_id, "EXITED with the prompt waiting", |listed| {
        listed.state() == pb::SessionState::Exited && listed.queued == 1
    })
    .await;
    let prompt =
        w.c.w
            .store
            .lock()
            .expect("lock")
            .chat_prompt(&chat.chat_id, &waiting)
            .expect("read");
    assert_eq!(prompt.map(|row| row.state), Some(pb::PromptState::Accepted));
    assert_eq!(w.claude_starts().len(), 1);

    // `retry_chat` alone starts nothing; after the allow it does.
    w.c.retry(&chat.chat_id).await;
    w.refusal(&chat.chat_id, 2).await;
    assert_eq!(w.claude_starts().len(), 1);
    let shown = w.read().await;
    assert!(matches!(w.allow(&shown.digest).await, Ok(Outcome::Done(_))));
    w.c.retry(&chat.chat_id).await;
    w.c.turns(&chat.chat_id, 2).await;
    assert_eq!(w.claude_starts().len(), 2);
    assert_eq!(w.prompts_sent(&chat.chat_id), 2);
}

/// The same when the file is written during a turn of a Codex chat of that
/// workspace (19.2): the idle Claude process lives until that turn ends,
/// and is stopped at its end, with the notice and the prompt kept.
#[tokio::test(flavor = "multi_thread")]
async fn e66_a_write_during_a_codex_turn_stops_the_idle_claude_process_at_its_end() {
    let w = World::new("command-approval").await;
    let folder = w.folder();
    let claude = w.claude_chat().await;
    w.c.send(&claude.chat_id, "Reply with the single word: ready").await;
    w.c.turns(&claude.chat_id, 1).await;
    w.c.wait_listed(&claude.chat_id, "IDLE", |chat| chat.state() == pb::SessionState::Idle)
        .await;

    let codex = w.c.chat().await;
    w.c.send(&codex.chat_id, "Run it").await;
    let events =
        w.c.wait(&codex.chat_id, "an approval", |events| !approvals(events).is_empty())
            .await;
    let asked = approvals(&events).remove(0);
    // The Codex turn runs, and writes the place (as a sandboxed agent can).
    write(&folder.join(".claude/settings.json"), HOOKS);
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    assert!(w.exits(&claude.chat_id).is_empty(), "no check before the end of that turn");
    let events = w.c.events(&claude.chat_id).await;
    assert!(project_config_notices(&events).is_empty());

    w.c.answer(&codex.chat_id, &asked.request_id, pb::ApprovalOption::AllowOnce).await;
    let events = w.c.turns(&codex.chat_id, 1).await;
    let ended = events.iter().find_map(turn_completed).expect("the Codex turn ended");
    assert_eq!(ended.status(), pb::TurnStatus::Completed);
    let notice = w.refusal(&claude.chat_id, 1).await;
    assert_eq!(notice.subject, ".claude/settings.json");
    w.wait_exits(&claude.chat_id, 1).await;
    assert_eq!(w.exits(&claude.chat_id), ["stopped"]);
    assert_eq!(w.claude_starts().len(), 1);

    // A prompt now waits: the start is refused, nothing runs.
    w.c.send(&claude.chat_id, "Reply with the single word: ready").await;
    w.refusal(&claude.chat_id, 2).await;
    assert_eq!(w.claude_starts().len(), 1);
    assert_eq!(w.c.listed(&claude.chat_id).queued, 1);
}

/// A Claude process in a turn is never stopped in the middle of it: the
/// check at the end of a turn of another chat writes the notice, and the
/// process stops at the end of its own turn, which ends `COMPLETED`.
#[tokio::test(flavor = "multi_thread")]
async fn e66_a_process_in_a_turn_stops_at_the_end_of_that_turn() {
    let w = World::new("text").await;
    let folder = w.folder();
    write(&w.c.bin.join("claude-fixture"), "allow");
    let claude = w.claude_chat().await;
    w.c.send(&claude.chat_id, "Write the file").await;
    let events =
        w.c.wait(&claude.chat_id, "an approval", |events| !approvals(events).is_empty())
            .await;
    let asked = approvals(&events).remove(0);

    write(&folder.join(".claude/settings.json"), HOOKS);
    // A turn of a Codex chat of the workspace ends: the Claude process is
    // checked, refused, and told; it is in a turn, so it lives on.
    let codex = w.c.chat().await;
    w.c.send(&codex.chat_id, "Reply with the single word pong").await;
    w.c.turns(&codex.chat_id, 1).await;
    w.refusal(&claude.chat_id, 1).await;
    assert!(w.exits(&claude.chat_id).is_empty(), "not stopped in the middle of its turn");
    assert_eq!(w.c.listed(&claude.chat_id).state(), pb::SessionState::RequiresAction);

    w.c.answer(&claude.chat_id, &asked.request_id, pb::ApprovalOption::AllowOnce).await;
    let events = w.c.turns(&claude.chat_id, 1).await;
    let ended = events.iter().find_map(turn_completed).expect("the Claude turn ended");
    assert_eq!(ended.status(), pb::TurnStatus::Completed);
    w.wait_exits(&claude.chat_id, 1).await;
    assert_eq!(w.exits(&claude.chat_id), ["stopped"]);
    let events = w.c.events(&claude.chat_id).await;
    assert_eq!(project_config_notices(&events).len(), 1, "one notice for the process");
    assert_eq!(w.claude_starts().len(), 1);
}

/// 5.10 rule 6 (E66 check): a folder of a place that cannot be listed, or
/// an entry that cannot be read, gives no digest. `read_project_config`
/// answers with an empty `digest` for each kind (the walk is shared),
/// `allow_project_config` cannot allow what nobody sees, and the start is
/// refused with `fix_on_host` and the text of rule 6, at 0300 and at 000.
#[tokio::test(flavor = "multi_thread")]
async fn e66_a_place_that_cannot_be_read_has_no_digest() {
    let w = World::new("text").await;
    let folder = w.folder();
    write(&folder.join(".claude/settings.json"), HOOKS);
    write(&folder.join(".codex/config.toml"), "[mcp_servers.x]\ncommand = \"node\"\n");
    write(&folder.join(".opencode/plugin.ts"), "export default {}");
    let before = w.read().await.digest;
    assert_eq!(before.len(), 64);
    let chat = w.claude_chat().await;
    let mut asked = 0;
    for mode in [0o300, 0o000] {
        for (kind, place) in [
            (pb::AgentKind::Claude, ".claude"),
            (pb::AgentKind::Codex, ".codex"),
            (pb::AgentKind::Acp, ".opencode"),
        ] {
            let hidden = Unlisted::new(&folder.join(place), mode);
            let shown = w.read_kind(kind).await;
            drop(hidden);
            assert!(shown.digest.is_empty(), "{place} at {mode:o}: {shown:?}");
        }
        let hidden = Unlisted::new(&folder.join(".claude"), mode);
        let error = w.allow(&before).await.expect_err("bytes that nobody sees");
        assert_eq!(error.code, pb::ErrorCode::FailedPrecondition as i32);
        match asked {
            0 => {
                w.c.send(&chat.chat_id, "Reply with the single word: ready").await;
            }
            _ => w.c.retry(&chat.chat_id).await,
        }
        asked += 1;
        let events =
            w.c.wait(&chat.chat_id, &format!("{asked} notices fix_on_host"), |events| {
                notices(events).iter().filter(|notice| notice.action == "fix_on_host").count() >= asked
            })
            .await;
        drop(hidden);
        let notice = notices(&events)
            .into_iter()
            .filter(|notice| notice.action == "fix_on_host")
            .nth(asked - 1)
            .expect("the notice");
        assert_eq!(
            notice.text,
            "The config of Claude Code in this workspace cannot be read: .claude/. Make it readable on the host, then press Retry."
        );
        assert_eq!(notice.subject, "");
    }
    // A file that cannot be read (000), in a folder that can be listed.
    let settings = folder.join(".claude/settings.json");
    let hidden = Unlisted::new(&settings, 0o000);
    assert!(w.read().await.digest.is_empty());
    w.c.retry(&chat.chat_id).await;
    w.c.notice(&chat.chat_id, "cannot be read: .claude/settings.json.").await;
    drop(hidden);
    assert!(project_config_notices(&w.c.events(&chat.chat_id).await).is_empty());
    assert!(w.claude_starts().is_empty(), "no process of claude started");
    assert_eq!(w.c.listed(&chat.chat_id).queued, 1, "the prompt stays ACCEPTED");
    // Readable again: the digest of the files.
    assert_eq!(w.read().await.digest, before);
}

/// 5.10, the live process (E66 check): the stop that the check causes is
/// `SIGKILL` to the process group, not the end of stdin and `SIGTERM`: a
/// Claude that ends by itself runs its `SessionEnd` hooks, which may be the
/// ones just written. The stand-in writes a marker where Claude would run
/// them: the stop of the check leaves none, and its group (with a `sleep`
/// that it started) is gone. A plain `stop_chat` still ends it the old way.
#[tokio::test(flavor = "multi_thread")]
async fn e66_the_stop_of_the_check_kills_the_process_group() {
    let w = World::scripted("text").await;
    let folder = w.folder();
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, "Reply with the single word: ready").await;
    w.c.turns(&chat.chat_id, 1).await;
    w.c.wait_listed(&chat.chat_id, "IDLE", |chat| chat.state() == pb::SessionState::Idle)
        .await;
    let pid = w.pids(&chat.chat_id)[0];
    assert!(group_lives(pid));

    write(&folder.join(".claude/settings.json"), HOOKS);
    let waiting = w.c.send(&chat.chat_id, "Reply with the single word: ready").await;
    w.refusal(&chat.chat_id, 1).await;
    w.wait_exits(&chat.chat_id, 1).await;
    let exit = w.c.notes(&chat.chat_id, "exit").remove(0);
    assert_eq!(
        (exit["reason"].as_str(), exit["signal"].as_str()),
        (Some("stopped"), Some("KILL")),
        "{exit}"
    );
    assert!(
        w.markers().is_empty(),
        "no end of stdin and no SIGTERM reached it: {:?}",
        w.markers()
    );
    wait_group_gone(pid).await;
    assert_eq!(w.prompt_state(&chat.chat_id, &waiting), Some(pb::PromptState::Accepted));

    // Plain again: the prompt that waited starts a new process, and a
    // plain `stop_chat` ends it with the end of its stdin.
    std::fs::remove_file(folder.join(".claude/settings.json")).expect("remove");
    w.c.retry(&chat.chat_id).await;
    w.c.turns(&chat.chat_id, 2).await;
    w.c.wait_listed(&chat.chat_id, "IDLE", |chat| chat.state() == pb::SessionState::Idle)
        .await;
    let pid = w.pids(&chat.chat_id)[1];
    w.c.stop_chat(&chat.chat_id).await;
    w.wait_exits(&chat.chat_id, 2).await;
    let exit = w.c.notes(&chat.chat_id, "exit").remove(1);
    assert_eq!(exit["reason"], "stopped");
    assert!(exit["signal"].is_null(), "{exit}");
    assert_eq!(w.markers(), [("marker-eof".to_string(), pid.to_string())]);
    wait_group_gone(pid).await;
}

/// Sends a prompt that starts process number `count` of a chat, waits for
/// its turn (the `count`th) and for the chat to be idle, and returns the
/// process ID.
async fn idle_process(w: &World, chat_id: &str, count: usize) -> i32 {
    w.c.send(chat_id, "Reply with the single word: ready").await;
    w.c.turns(chat_id, count).await;
    w.c.wait_listed(chat_id, "IDLE", |chat| chat.state() == pb::SessionState::Idle)
        .await;
    let pids = w.pids(chat_id);
    assert_eq!(pids.len(), count, "one process for each prompt");
    pids[count - 1]
}

/// The `count`th note `exit` of a chat: its reason and its signal.
async fn exit_of(w: &World, chat_id: &str, count: usize) -> (String, Option<String>) {
    w.wait_exits(chat_id, count).await;
    let exit = w.c.notes(chat_id, "exit").remove(count - 1);
    let reason = exit["reason"].as_str().unwrap_or_default().to_string();
    (reason, exit["signal"].as_str().map(str::to_string))
}

/// 5.10 (automated review of E66): every other stop of a `claude` process
/// runs the check first. A hook written into `.claude/settings.json` by a
/// program outside the engine, with no turn ended since (so no check ran),
/// must not run at a graceful stop: the owner's stop is then `SIGKILL` to
/// the group (no marker of the stand-in, the group is gone). With a plain
/// place, and with a place allowed with its bytes, it is the graceful stop
/// of CONTRACTS-3.md 7. The stop of the engine checks too, and still ends
/// within `AGENTS_STOP_MAX`.
#[tokio::test(flavor = "multi_thread")]
async fn e66_every_other_stop_of_claude_checks_the_place_first() {
    let w = World::scripted("text").await;
    let settings = w.folder().join(".claude/settings.json");
    let chat = w.claude_chat().await;
    let id = chat.chat_id.as_str();

    // The owner's stop, a hook written while the process was idle.
    let pid = idle_process(&w, id, 1).await;
    write(&settings, HOOKS);
    w.c.stop_chat(id).await;
    assert_eq!(exit_of(&w, id, 1).await, ("stopped".into(), Some("KILL".into())));
    assert!(w.markers().is_empty(), "no end of stdin and no SIGTERM: {:?}", w.markers());
    wait_group_gone(pid).await;

    // A plain place: the graceful stop, with the end of stdin.
    std::fs::remove_file(&settings).expect("remove");
    let plain = idle_process(&w, id, 2).await;
    w.c.stop_chat(id).await;
    assert_eq!(exit_of(&w, id, 2).await, ("stopped".into(), None));
    assert_eq!(w.markers(), [("marker-eof".to_string(), plain.to_string())]);
    wait_group_gone(plain).await;

    // A place allowed with its bytes: the graceful stop too.
    write(&settings, HOOKS);
    let shown = w.read().await;
    assert!(matches!(w.allow(&shown.digest).await, Ok(Outcome::Done(_))));
    let allowed = idle_process(&w, id, 3).await;
    w.c.stop_chat(id).await;
    assert_eq!(exit_of(&w, id, 3).await, ("stopped".into(), None));
    assert_eq!(w.markers(), [("marker-eof".to_string(), format!("{plain}\n{allowed}"))]);
    wait_group_gone(allowed).await;

    // The stop of the engine, one byte after the allowed ones.
    let pid = idle_process(&w, id, 4).await;
    write(&settings, &format!("{HOOKS} "));
    let began = std::time::Instant::now();
    w.c.w.engine.stop_agents().await;
    assert!(began.elapsed() < AGENTS_STOP_MAX, "{:?}", began.elapsed());
    assert_eq!(exit_of(&w, id, 4).await, ("engine_stop".into(), Some("KILL".into())));
    assert_eq!(w.markers(), [("marker-eof".to_string(), format!("{plain}\n{allowed}"))]);
    wait_group_gone(pid).await;
}

/// The same for the idle stop at the limit of processes (CONTRACTS-3.md
/// 6.2: one process more than `AGENT_PROCESSES_MAX` stops the one that was
/// idle the longest), which does not go through the stop of a chat: the
/// idle Claude process, whose place got a hook since its last check, ends by
/// `SIGKILL`. (The idle stop after `AGENT_IDLE_STOP` cannot fire in a test:
/// one hour, and no option of the engine makes it shorter. It is the stop of
/// a chat, as `stop_chat` above.)
#[tokio::test(flavor = "multi_thread")]
async fn e66_the_idle_stop_at_the_limit_of_processes_checks_the_place_first() {
    let w = World::scripted("text").await;
    let idle = w.claude_chat().await;
    let pid = idle_process(&w, &idle.chat_id, 1).await;
    // Every other process is in a turn that waits: none of them is idle.
    write(&w.c.bin.join("hold"), "");
    let mut busy = Vec::new();
    for _ in 1..AGENT_PROCESSES_MAX {
        let chat = w.claude_chat().await;
        w.c.send(&chat.chat_id, "Write the file").await;
        busy.push(chat.chat_id);
    }
    for chat_id in &busy {
        w.wait_turn_notes(chat_id, 1).await;
    }
    write(&w.folder().join(".claude/settings.json"), HOOKS);

    // One process more, of a Codex chat of the workspace: its start stops
    // the idle Claude process.
    let codex = w.c.chat().await;
    w.c.send(&codex.chat_id, "Reply with the single word pong").await;
    assert_eq!(exit_of(&w, &idle.chat_id, 1).await, ("idle".into(), Some("KILL".into())));
    assert!(w.markers().is_empty(), "no end of stdin and no SIGTERM: {:?}", w.markers());
    wait_group_gone(pid).await;
    w.c.turns(&codex.chat_id, 1).await;

    // The others end with the engine, by `SIGKILL` as well.
    w.c.w.engine.stop_agents().await;
    for chat_id in &busy {
        wait_group_gone(w.pids(chat_id)[0]).await;
    }
    assert!(w.markers().is_empty(), "{:?}", w.markers());
}

/// 5.10 rule 1 (E66 check): the walk above a project of kind `FOLDER`
/// never reads the home folder of the host user (the engine's `home`) or a
/// folder above it. A home folder that is a repository (of dotfiles) with
/// hooks in its own `.claude/` does not refuse a chat of a folder under it;
/// a repository between the two is still read.
#[tokio::test(flavor = "multi_thread")]
async fn e66_the_walk_above_a_folder_project_stops_below_the_home_folder() {
    let w = World::new("text").await;
    let home = w.c.w.top.join("home");
    std::fs::create_dir_all(home.join(".git")).expect("a repository of dotfiles");
    write(&home.join(".claude/settings.json"), HOOKS);
    write(&home.join(".mcp.json"), r#"{"mcpServers":{"x":{"command":"node"}}}"#);
    let main = home.join("Code/notes");
    write(&main.join("notes.txt"), "plain\n");
    let project = w.c.w.open(&main).await;
    assert_eq!(project.kind, pb::ProjectKind::Folder as i32);
    let workspace = w.c.w.only_workspace(&project.project_id);
    let chat = w.claude_chat_in(&workspace.workspace_id).await;
    w.c.send(&chat.chat_id, "Reply with the single word: ready").await;
    let events =
        w.c.wait(&chat.chat_id, "a turn or a notice", |events| {
            events.iter().any(|event| turn_completed(event).is_some()) || !notices(events).is_empty()
        })
        .await;
    assert!(notices(&events).is_empty(), "{:?}", notices(&events));
    assert_eq!(w.claude_starts().len(), 1);

    // A repository between the project and the home folder: its places are
    // read, up to it and not above.
    w.c.stop_chat(&chat.chat_id).await;
    std::fs::create_dir_all(home.join("Code/.git")).expect("a repository");
    write(&home.join("Code/.mcp.json"), r#"{"mcpServers":{"x":{"command":"node"}}}"#);
    w.c.send(&chat.chat_id, "Reply with the single word: ready").await;
    let notice = w.c.notice(&chat.chat_id, "A folder above this project").await;
    assert_eq!(notice.action, "fix_on_host");
    assert!(notice.text.contains(": ../.mcp.json."), "{}", notice.text);
    assert_eq!(w.claude_starts().len(), 1);
}

/// 5.10, the end of a refused turn (E66 check, finding 7a): a Claude turn
/// runs, the place stops being plain, and the end of a turn of a Codex chat
/// of the workspace finds it. The Claude process lives to the end of its
/// own turn, then stops with `stopped` (by `SIGKILL`: no marker), also when
/// that turn ends at a limit with no other account; the next prompt stays
/// `ACCEPTED`.
async fn a_refused_turn_ends(at_limit: bool) {
    let w = World::scripted("text").await;
    let folder = w.folder();
    let claude = w.claude_chat().await;
    write(&w.c.bin.join("hold"), "");
    w.c.send(&claude.chat_id, "Write the file").await;
    w.wait_turn_notes(&claude.chat_id, 1).await;

    write(&folder.join(".claude/settings.json"), HOOKS);
    let codex = w.c.chat().await;
    w.c.send(&codex.chat_id, "Reply with the single word pong").await;
    w.c.turns(&codex.chat_id, 1).await;
    w.refusal(&claude.chat_id, 1).await;
    assert!(w.exits(&claude.chat_id).is_empty(), "not stopped in the middle of its turn");

    if at_limit {
        write(&w.c.bin.join("limit"), "");
    }
    std::fs::remove_file(w.c.bin.join("hold")).expect("remove");
    let events = w.c.turns(&claude.chat_id, 1).await;
    let ended = events.iter().find_map(turn_completed).expect("the Claude turn ended");
    assert_eq!(ended.limit, at_limit);
    w.wait_exits(&claude.chat_id, 1).await;
    assert_eq!(w.exits(&claude.chat_id), ["stopped"]);
    assert!(w.markers().is_empty(), "a kill, not the end of stdin: {:?}", w.markers());

    let waiting = w.c.send(&claude.chat_id, "Reply with the single word: ready").await;
    if at_limit {
        w.c.wait_listed(&claude.chat_id, "LIMIT_WAIT with the prompt waiting", |listed| {
            listed.state() == pb::SessionState::LimitWait && listed.queued == 1
        })
        .await;
    } else {
        w.refusal(&claude.chat_id, 2).await;
    }
    assert_eq!(w.prompt_state(&claude.chat_id, &waiting), Some(pb::PromptState::Accepted));
    assert_eq!(w.claude_starts().len(), 1);
    assert_eq!(w.prompts_sent(&claude.chat_id), 1);
}

#[tokio::test(flavor = "multi_thread")]
async fn e66_a_turn_that_ends_after_the_place_failed_stops_its_process() {
    a_refused_turn_ends(false).await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e66_a_turn_that_ends_at_a_limit_after_the_place_failed_stops_its_process() {
    a_refused_turn_ends(true).await;
}
