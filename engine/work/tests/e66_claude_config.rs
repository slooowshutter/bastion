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

struct World {
    c: CodexWorld,
}

impl World {
    /// The world of `CodexWorld` with `codex_fixture`, and a `claude` that
    /// replays the Claude recording named in `bin/claude-fixture` (`text`
    /// at first), with `--loop`.
    async fn new(codex_fixture: &str) -> World {
        let c = CodexWorld::new(codex_fixture, &FLAGS).await;
        let claude = c.bin.join("claude");
        write(
            &claude,
            &format!(
                "#!/bin/sh\n[ \"$1\" = --warm ] && exit 0\n\
                 PITWALL_FAKE_ARGV='{bin}/claude-starts.jsonl' exec python3 '{REPLAY}' --fixture \"$(cat '{bin}/claude-fixture')\" --loop \"$@\"\n",
                bin = c.bin.display()
            ),
        );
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
        let read = Body::ReadProjectConfig(pb::ReadProjectConfig {
            workspace_id: self.c.workspace.workspace_id.clone(),
            kind: pb::AgentKind::Claude as i32,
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
}

fn project_config_notices(events: &[pb::AgentEvent]) -> Vec<pb::Notice> {
    notices(events)
        .into_iter()
        .filter(|notice| notice.action == "project_config")
        .collect()
}

/// A folder with the mode 0300 (it cannot be listed, a file in it can be
/// opened by name) until the end of this value, then 0700 again, so that
/// the temp folder can be removed also after a failed assert.
struct Unlisted(PathBuf);

impl Unlisted {
    fn new(folder: &Path) -> Unlisted {
        std::fs::set_permissions(folder, std::os::unix::fs::PermissionsExt::from_mode(0o300)).expect("mode");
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
    // its settings by name, so it is not plain (E59 check, finding 1).
    clear(&folder);
    write(&folder.join(".claude/settings.json"), HOOKS);
    let unlisted = Unlisted::new(&folder.join(".claude"));
    w.c.retry(&chat.chat_id).await;
    let notice = w.refusal(&chat.chat_id, cases.len() + 2).await;
    drop(unlisted);
    assert_eq!(notice.subject, ".claude/");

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
