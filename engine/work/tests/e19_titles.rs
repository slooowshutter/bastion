//! The title of a workspace (CONTRACTS-2.md 6.7, 2 Dec 2026): a small call
//! names a workspace from the first message of its first chat, beside the
//! chat; its first words when the call fails or takes too long; the owner's
//! title always wins; a workspace with no title is named at the start. A
//! stand-in `claude` answers the small calls: the real one never runs here.

mod common;

use std::path::Path;
use std::time::{Duration, Instant};

use bastion_core::Paths;
use bastion_core::limits::WORKSPACE_TITLE_MAX;
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_work::chats::AgentWaits;
use common::codex_world::CodexWorld;
use common::write;
use serde_json::{Value, json};

const PATIENCE: Duration = Duration::from_secs(60);

/// The first message of the tests, as the owner said it on 23 Nov
/// (docs/TODO.md 83.2).
const FIRST: &str = "the login page on FitFight shows a blank screen on Safari, can you fix it";

/// A stand-in `claude`. A small call (`--json-schema`) writes its argv and
/// its stdin to `title-calls.jsonl`, then by the file `title-mode`: `fail`
/// ends with 1, `hang` never answers, `hold` waits for the file `go`, else
/// it answers the text of the file `title`. At its end it writes a line to
/// `title-ends`. Anything else (a chat, a limit probe) ends at once.
const STAND_IN: &str = r#"#!/usr/bin/env python3
import json, os, sys, time
BIN = "BIN_FOLDER"
def at(name):
    return os.path.join(BIN, name)
def read(name, default=""):
    return open(at(name)).read() if os.path.exists(at(name)) else default
argv = sys.argv[1:]
if "--json-schema" not in argv:
    sys.exit(0)
text = sys.stdin.read()
with open(at("title-calls.jsonl"), "a") as out:
    out.write(json.dumps({"argv": argv, "stdin": text}) + "\n")
mode = read("title-mode").strip()
if mode == "fail":
    sys.stderr.write("Not logged in. Please run /login\n")
    sys.exit(1)
if mode == "hang":
    time.sleep(600)
if mode == "hold":
    while not os.path.exists(at("go")):
        time.sleep(0.02)
print(json.dumps({"type": "result", "subtype": "success", "is_error": False, "structured_output": {"title": read("title")}}))
with open(at("title-ends"), "a") as out:
    out.write("1\n")
"#;

/// A git project with one workspace, and the stand-in as `claude`.
async fn world() -> CodexWorld {
    let c = CodexWorld::new("text", &["--hub-ready", "--only-hub"]).await;
    let claude = c.bin.join("claude");
    write(&claude, &STAND_IN.replace("BIN_FOLDER", &c.bin.to_string_lossy()));
    std::fs::set_permissions(&claude, std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("mode");
    write(
        &c.w.top.join("root/state/settings.json"),
        &json!({ "agent_paths": { "codex": c.bin.join("codex") }, "claude_path": claude }).to_string(),
    );
    c
}

/// A Claude chat of the workspace, and its first message.
async fn first_message(c: &CodexWorld, text: &str) -> pb::Chat {
    let chat = c.chat_of("claude", "").await.expect("a Claude chat");
    c.send(&chat.chat_id, text).await;
    chat
}

fn calls(c: &CodexWorld) -> Vec<Value> {
    std::fs::read_to_string(c.bin.join("title-calls.jsonl"))
        .unwrap_or_default()
        .lines()
        .map(|line| serde_json::from_str(line).expect("JSON"))
        .collect()
}

/// Waits until the workspace has a title, stored and sent to the clients
/// (the engine stores it first), and returns it.
async fn titled(c: &CodexWorld, what: &str) -> String {
    let deadline = Instant::now() + PATIENCE;
    loop {
        let workspace = c.w.stored_workspace(&c.workspace.workspace_id);
        if !workspace.title.is_empty() && shown(c) == workspace.title {
            return workspace.title;
        }
        assert!(Instant::now() < deadline, "no title came: {what}");
        tokio::time::sleep(Duration::from_millis(30)).await;
    }
}

/// The title of the workspace in the `host` snapshot that clients get.
fn shown(c: &CodexWorld) -> String {
    let snapshot = c.w.registry.host_snapshot();
    let workspace = snapshot.workspaces.iter().find(|w| w.workspace_id == c.workspace.workspace_id);
    workspace.expect("the workspace in the snapshot").title.clone()
}

/// Waits until each small call asked for before now has ended and its title
/// is stored. They run one at a time and in order (docs/TODO.md 83.6), so the
/// next one names its chat only after them. That is one call more.
async fn settled(c: &CodexWorld) {
    let next = first_message(c, "a later message").await;
    c.wait_listed(&next.chat_id, "the later chat named", |chat| chat.title != "a later message")
        .await;
}

async fn rename(c: &CodexWorld, workspace_id: &str, title: &str) -> Result<pb::Workspace, pb::Error> {
    let body = Body::RenameWorkspace(pb::RenameWorkspace {
        workspace_id: workspace_id.to_string(),
        title: title.to_string(),
    });
    match c.run(body).await {
        Ok(Outcome::Workspace(workspace)) => Ok(workspace),
        Ok(other) => panic!("rename_workspace: {other:?}"),
        Err(error) => Err(error),
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e19_the_first_message_names_the_workspace_once() {
    let c = world().await;
    write(&c.bin.join("title"), "\"Fix FitFight Safari Login.\"\n");
    let city = c.workspace.name.clone();
    first_message(&c, FIRST).await;
    assert_eq!(titled(&c, "the first message").await, "Fix FitFight Safari Login");
    assert_eq!(shown(&c), "Fix FitFight Safari Login", "the clients get it");
    let workspace = c.w.stored_workspace(&c.workspace.workspace_id);
    assert_eq!(
        (workspace.name.as_str(), workspace.branch.as_str()),
        (city.as_str(), c.workspace.branch.as_str())
    );

    // The cheapest model of the chat's agent, the message on stdin only.
    let made = calls(&c);
    assert_eq!(made.len(), 1, "{made:?}");
    let argv: Vec<&str> = made[0]["argv"].as_array().expect("argv").iter().filter_map(Value::as_str).collect();
    let after = |flag: &str| argv.iter().position(|arg| *arg == flag).map(|at| argv[at + 1]);
    assert_eq!(after("--model"), Some("haiku"));
    assert_eq!(after("--tools"), Some(""));
    assert!(argv.contains(&"--no-session-persistence"), "{argv:?}");
    assert!(
        !argv.iter().any(|arg| arg.contains("FitFight")),
        "the message is never on the command line: {argv:?}"
    );
    assert_eq!(made[0]["stdin"], format!("<message>\n{FIRST}\n</message>"));

    // Another chat's first message names that chat (rule 8), never the
    // workspace again.
    write(&c.bin.join("title"), "Fix The Sign-Up Form");
    let other = first_message(&c, "and now the sign-up form").await;
    c.wait_listed(&other.chat_id, "the second chat named", |chat| chat.title == "Fix The Sign-Up Form")
        .await;
    assert_eq!(calls(&c).len(), 2);
    assert_eq!(c.w.stored_workspace(&c.workspace.workspace_id).title, "Fix FitFight Safari Login");
}

#[tokio::test(flavor = "multi_thread")]
async fn e19_a_call_that_fails_gives_the_first_words() {
    let c = world().await;
    write(&c.bin.join("title-mode"), "fail");
    first_message(&c, &format!("{FIRST} please, it blocks the release\nAnd a second line")).await;
    let title = titled(&c, "the first words").await;
    assert_eq!(title, "the login page on FitFight shows a blank screen on Safari…");
    assert!(title.chars().count() <= WORKSPACE_TITLE_MAX);
    assert_eq!(calls(&c).len(), 1);
}

#[tokio::test(flavor = "multi_thread")]
async fn e19_a_call_past_its_wait_gives_the_first_words() {
    let c = world().await;
    c.w.engine.set_agent_waits(AgentWaits {
        workspace_title: Duration::from_secs(1),
        ..AgentWaits::default()
    });
    write(&c.bin.join("title-mode"), "hang");
    let started = Instant::now();
    first_message(&c, "Fix the login").await;
    assert_eq!(titled(&c, "the first words after the wait").await, "Fix the login");
    assert!(
        started.elapsed() < Duration::from_secs(20),
        "the wait was not kept: {:?}",
        started.elapsed()
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn e19_the_owner_title_is_never_overwritten() {
    let c = world().await;
    write(&c.bin.join("title-mode"), "hold");
    write(&c.bin.join("title"), "Fix FitFight Safari Login");
    let id = c.workspace.workspace_id.clone();
    first_message(&c, FIRST).await;
    // The owner names the workspace while the small call runs.
    let deadline = Instant::now() + PATIENCE;
    while calls(&c).is_empty() {
        assert!(Instant::now() < deadline, "no small call started");
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
    let renamed = rename(&c, &id, "  Safari bug  ").await.expect("rename_workspace");
    assert_eq!(renamed.title, "Safari bug");
    assert_eq!(shown(&c), "Safari bug");
    write(&c.bin.join("go"), "");
    settled(&c).await;
    assert_eq!(c.w.stored_workspace(&id).title, "Safari bug", "the made title never wins");
    assert_eq!(shown(&c), "Safari bug");

    // Empty: the owner's title goes, and the one that the engine made shows.
    let back = rename(&c, &id, " ").await.expect("rename_workspace");
    assert_eq!(back.title, "Fix FitFight Safari Login");
    assert_eq!(shown(&c), "Fix FitFight Safari Login");

    // What the contract refuses.
    let long = rename(&c, &id, &"x".repeat(WORKSPACE_TITLE_MAX + 1)).await.expect_err("too long");
    assert_eq!(long.code, ErrorCode::InvalidArgument as i32);
    let control = rename(&c, &id, "a\tb").await.expect_err("a control character");
    assert_eq!(control.code, ErrorCode::InvalidArgument as i32);
    let missing = rename(&c, "8f0c3a1e-0000-4000-8000-000000000000", "x")
        .await
        .expect_err("no workspace");
    assert_eq!(missing.code, ErrorCode::NotFound as i32);
    // A title that is exactly the limit is taken.
    let full = "y".repeat(WORKSPACE_TITLE_MAX);
    assert_eq!(rename(&c, &id, &full).await.expect("the limit").title, full);
}

#[tokio::test(flavor = "multi_thread")]
async fn e19_a_workspace_with_no_title_is_named_at_the_start() {
    let mut c = world().await;
    write(&c.bin.join("title"), "First Title");
    first_message(&c, FIRST).await;
    assert_eq!(titled(&c, "the first message").await, "First Title");
    // A workspace of a build before titles: its column is empty.
    let store = Paths::new(c.w.top.join("root")).store();
    clear_titles(&store);
    write(&c.bin.join("title"), "Backfilled Safari Login");
    c.w.restart(true).await;
    assert_eq!(titled(&c, "the start").await, "Backfilled Safari Login");
    assert_eq!(shown(&c), "Backfilled Safari Login");
    let made = calls(&c);
    assert_eq!(made.len(), 2, "{made:?}");
    assert_eq!(
        made[1]["stdin"],
        format!("<message>\n{FIRST}\n</message>"),
        "from the first message"
    );
    // Once: the next start names nothing.
    c.w.restart(true).await;
    tokio::time::sleep(Duration::from_millis(1500)).await;
    assert_eq!(calls(&c).len(), 2);
}

/// Empties both titles of every workspace, as a store of a build before
/// titles holds them.
fn clear_titles(store: &Path) {
    let db = rusqlite::Connection::open(store).expect("the store");
    db.execute("UPDATE workspace SET title = '', owner_title = ''", []).expect("clear");
}

#[tokio::test(flavor = "multi_thread")]
async fn e19_a_codex_chat_asks_its_lightest_model() {
    let c = world().await;
    let chat = c.chat().await;
    c.send(&chat.chat_id, FIRST).await;
    // The stand-in of Codex fails the small call: the first words.
    assert_eq!(
        titled(&c, "the first words").await,
        "the login page on FitFight shows a blank screen on Safari…"
    );
    let small = std::fs::read_to_string(c.bin.join("small-calls.jsonl")).expect("a small call of Codex");
    let argv: Vec<String> = serde_json::from_str::<Value>(small.lines().next().expect("one")).expect("JSON")["argv"]
        .as_array()
        .expect("argv")
        .iter()
        .filter_map(|arg| arg.as_str().map(str::to_string))
        .collect();
    let after = |flag: &str| argv.iter().position(|arg| arg == flag).map(|at| argv[at + 1].as_str());
    assert_eq!(argv[..2], ["exec".to_string(), "--ephemeral".to_string()]);
    assert_eq!(after("--model"), Some("gpt-5.6-luna"));
    assert_eq!(after("--sandbox"), Some("read-only"));
    assert!(
        argv.iter().any(|arg| arg == "--ignore-user-config"),
        "no MCP server of the owner: {argv:?}"
    );
    assert_eq!(argv.last().map(String::as_str), Some("-"), "the message on stdin");
    assert!(calls(&c).is_empty(), "no call of Claude for a Codex chat");
}

#[tokio::test(flavor = "multi_thread")]
async fn e19_a_folder_project_keeps_its_name() {
    let c = world().await;
    write(&c.bin.join("title"), "Fix FitFight Safari Login");
    let main = c.w.top.join("home/Code/notes");
    write(&main.join("notes.txt"), "plain\n");
    let project = c.w.open(&main).await;
    assert_eq!(project.kind, pb::ProjectKind::Folder as i32);
    let folder = c.w.only_workspace(&project.project_id);
    let create = Body::CreateChat(pb::CreateChat {
        workspace_id: folder.workspace_id.clone(),
        agent: "claude".to_string(),
        ..Default::default()
    });
    let Ok(Outcome::Chat(chat)) = c.run(create).await else {
        panic!("a chat in the folder");
    };
    c.send(&chat.chat_id, FIRST).await;
    settled(&c).await;
    assert_eq!(c.listed(&chat.chat_id).title, "Fix FitFight Safari Login");
    assert_eq!(
        calls(&c).len(),
        2,
        "one small call for the folder's chat only (rule 8), one of `settled`"
    );
    assert_eq!(c.w.stored_workspace(&folder.workspace_id).title, "");
}

#[tokio::test(flavor = "multi_thread")]
async fn e19_the_first_message_names_its_chat() {
    let c = world().await;
    write(&c.bin.join("title-mode"), "hold");
    write(&c.bin.join("title"), "Fix FitFight Safari Login");
    let chat = first_message(&c, FIRST).await;
    // Until the answer, the title of the chat is the first line of its message.
    assert_eq!(c.listed(&chat.chat_id).title, FIRST);
    write(&c.bin.join("go"), "");
    c.wait_listed(&chat.chat_id, "the made title", |chat| chat.title == "Fix FitFight Safari Login")
        .await;
    assert_eq!(titled(&c, "the workspace").await, "Fix FitFight Safari Login");
    assert_eq!(calls(&c).len(), 1, "one small call names the chat and its workspace");

    // The owner names the next chat while its small call runs: the owner's title stays.
    std::fs::remove_file(c.bin.join("go")).expect("go");
    let other = first_message(&c, "and now the sign-up form").await;
    let deadline = Instant::now() + PATIENCE;
    while calls(&c).len() < 2 {
        assert!(Instant::now() < deadline, "no second small call");
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
    let rename = Body::UpdateChat(pb::UpdateChat {
        chat_id: other.chat_id.clone(),
        title: Some("Sign-up".to_string()),
        ..Default::default()
    });
    assert!(matches!(c.run(rename).await, Ok(Outcome::Chat(_))));
    write(&c.bin.join("go"), "");
    let ends = || {
        std::fs::read_to_string(c.bin.join("title-ends"))
            .unwrap_or_default()
            .lines()
            .count()
    };
    while ends() < 2 {
        assert!(Instant::now() < deadline, "the second small call never ended");
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
    tokio::time::sleep(Duration::from_millis(500)).await;
    assert_eq!(c.listed(&other.chat_id).title, "Sign-up", "the made title never wins");
}
