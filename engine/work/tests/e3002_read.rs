//! Card E3002: Chief's tools that read (CONTRACTS-30.md 5.1), on a whole
//! engine. A thread of Chief calls `overview`, `read_workspace`,
//! `read_chat` and `read_diff` through the tool hub, as its agent does, on
//! a host with two organizations, real git repositories and chats of a
//! stand-in `claude` that does what its prompt names. No model runs.
//!
//! The unit tests of `chief/read.rs` hold the table of every word: each
//! state of a chat, each author of a prompt, each row and each answer.

mod common;

use std::time::{Duration, Instant};

use bastion_core::limits::{CHIEF_READ_MAX_BYTES, CHIEF_WAKE_ANSWER_BYTES};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_store::{LimitSampleRow, ProjectRow, UsageRows};
use common::archive_world::archive_keeping_all;
use common::claude_world::ClaudeWorld;
use common::engine_world::{EngineWorld, PATIENCE};
use common::{git, write};
use serde_json::{Value, json};

/// A `claude` that does what the words of its prompt name: `TOOLS` (a file
/// read, an answer, a command that fails), `HOLD` (it waits for the file
/// `go`), `ASK` (a question to the user, which it waits on), `LONG` (an
/// answer of 9,000 bytes). Then it answers `Done: <the last line>`.
const STAND_IN: &str = r#"#!/usr/bin/env python3
import json, os, sys, time, uuid
BIN = "BIN_FOLDER"
def emit(frame):
    sys.stdout.write(json.dumps(frame) + "\n")
    sys.stdout.flush()
argv = sys.argv[1:]
if argv[:1] == ["--warm"]:
    sys.exit(0)
if "-p" in argv:
    sys.stdin.readline()
    emit({"type": "result", "subtype": "success", "result": ""})
    sys.exit(0)
usage = {"input_tokens": 1, "output_tokens": 1}
session = str(uuid.uuid4())
turns = 0
def say(text):
    emit({"type": "assistant", "uuid": str(uuid.uuid4()), "message": {"id": "msg_" + uuid.uuid4().hex, "model": "script", "content": [{"type": "text", "text": text}], "usage": usage}})
def use(name, tool_input):
    tool = "toolu_" + uuid.uuid4().hex
    emit({"type": "assistant", "uuid": str(uuid.uuid4()), "message": {"id": "msg_" + tool, "model": "script", "content": [{"type": "tool_use", "id": tool, "name": name, "input": tool_input}], "usage": usage}})
    return tool
def result(tool, text, failed=False):
    emit({"type": "user", "message": {"role": "user", "content": [{"type": "tool_result", "tool_use_id": tool, "content": text, "is_error": failed}]}})
for line in sys.stdin:
    got = json.loads(line)
    if got.get("type") == "control_request":
        emit({"type": "control_response", "response": {"subtype": "success", "request_id": got["request_id"], "response": {"commands": []}}})
    elif got.get("type") == "user":
        turns += 1
        content = got["message"]["content"]
        words = " ".join(block.get("text", "") for block in content) if isinstance(content, list) else str(content)
        emit({"type": "system", "subtype": "init", "session_id": session, "claude_code_version": "2.1.322", "model": "script", "slash_commands": []})
        if "TOOLS" in words:
            result(use("Read", {"file_path": "README.md"}), "WHAT-THE-TOOL-GAVE")
            say("I read the file.\nNow the tests.")
            result(use("Bash", {"command": "cargo test", "description": "Run the tests"}), "1 test failed", True)
        if "HOLD" in words:
            deadline = time.time() + 120
            while time.time() < deadline and not os.path.exists(os.path.join(BIN, "go")):
                time.sleep(0.02)
        if "ASK" in words:
            question = {"questions": [{"question": "Which database should the login use?", "header": "Database", "multiSelect": False, "options": [{"label": "Postgres", "description": "Managed, slower to set up"}, {"label": "SQLite", "description": "One file"}]}]}
            tool = use("AskUserQuestion", question)
            emit({"type": "control_request", "request_id": "ask-%d-%d" % (os.getpid(), turns), "request": {"subtype": "can_use_tool", "tool_name": "AskUserQuestion", "display_name": "AskUserQuestion", "input": question, "description": "", "tool_use_id": tool}})
            for answer in sys.stdin:
                if json.loads(answer).get("type") == "control_response":
                    break
        if "LONG" in words:
            say("L" * 9000 + " the end")
        else:
            say("Done: " + words.strip().splitlines()[-1])
        model_usage = {"script": {"inputTokens": 1, "outputTokens": 1, "cacheReadInputTokens": 0, "cacheCreationInputTokens": 0, "costUSD": 0.0, "contextWindow": 1000}}
        emit({"type": "result", "subtype": "success", "is_error": False, "duration_ms": 5, "num_turns": 1, "modelUsage": model_usage})
"#;

/// The first line of `overview` and of `read_workspace`.
const YOU: &str = "In this text \"you\" is the owner: \"You steer\" is his level, and \"next: you merge\" is his step.";

/// A world whose `claude` is `STAND_IN`: the project `demo` with one
/// workspace, as `ClaudeWorld` makes them.
async fn world() -> ClaudeWorld {
    let c = ClaudeWorld::new().await;
    write(&c.c.bin.join("claude"), &STAND_IN.replace("BIN_FOLDER", &c.c.bin.to_string_lossy()));
    c
}

/// Chief's project and its one workspace in the store, as `open_chief`
/// (card E3001) makes them: a plain folder `<root>/chief` with `chief` set.
fn chief_home(w: &EngineWorld) -> (ProjectRow, pb::Workspace) {
    let folder = w.top.join("root/chief");
    std::fs::create_dir_all(&folder).expect("Chief's folder");
    let store = w.store.lock().expect("lock");
    let project = ProjectRow {
        project_id: new_id(),
        name: "Chief".into(),
        organization_id: store.first_organization_id().expect("the organization"),
        kind: pb::ProjectKind::Folder,
        origin_url: String::new(),
        main_path: folder.to_string_lossy().into_owned(),
        settings: pb::ProjectSettings::default(),
        branch_prefix: String::new(),
        created_ms: 9_000,
        chief: true,
    };
    store.insert_project(&project).expect("Chief's project");
    let workspace = pb::Workspace {
        workspace_id: new_id(),
        project_id: project.project_id.clone(),
        name: "Chief".into(),
        state: pb::WorkspaceState::Ready as i32,
        created_ms: 9_000,
        ..Default::default()
    };
    store.insert_workspace(&workspace).expect("its workspace");
    (project, workspace)
}

/// One call of a tool by the agent of the thread `thread`, through the
/// tool hub: the text of the answer, and whether it is an error.
async fn call(w: &EngineWorld, thread: &str, tool: &str, arguments: Value) -> (String, bool) {
    let message = json!({"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {"name": tool, "arguments": arguments}});
    let body = Body::HubCall(pb::HubCall {
        chat_id: thread.to_string(),
        message: message.to_string(),
    });
    let reply = match w.run(body).await {
        Ok(Outcome::HubReply(reply)) => reply.reply,
        other => panic!("hub_call {tool}: {other:?}"),
    };
    let reply: Value = serde_json::from_str(&reply).unwrap_or_else(|error| panic!("the reply of {tool} is JSON: {error}: {reply}"));
    let result = &reply["result"];
    let text = result["content"][0]["text"]
        .as_str()
        .unwrap_or_else(|| panic!("{tool} answers a text: {reply}"));
    (text.to_string(), result["isError"].as_bool().expect("isError"))
}

/// The answer of a call that worked.
async fn read(w: &EngineWorld, thread: &str, tool: &str, arguments: Value) -> String {
    let (text, is_error) = call(w, thread, tool, arguments).await;
    assert!(!is_error, "{tool}: {text}");
    text
}

/// The error text of a call that the tool refused.
async fn refused(w: &EngineWorld, thread: &str, tool: &str, arguments: Value) -> String {
    let (text, is_error) = call(w, thread, tool, arguments).await;
    assert!(is_error, "{tool} answered: {text}");
    text
}

/// The lines of `text` from the line `head` to the next line that starts
/// at the margin.
fn section<'a>(text: &'a str, head: &str) -> Vec<&'a str> {
    let mut lines = text.lines().skip_while(|line| !line.starts_with(head));
    let first = lines.next().unwrap_or_else(|| panic!("no line {head}: {text}"));
    std::iter::once(first)
        .chain(lines.take_while(|line| line.starts_with(' ')))
        .collect()
}

/// Waits until the turn `turn` of a chat started: the store has its row.
async fn started(c: &ClaudeWorld, chat_id: &str, turn: u32) {
    let newest = || {
        let store = c.c.w.store.lock().expect("lock");
        store.newest_chat_turn(chat_id).expect("read").map_or(0, |row| row.turn_no)
    };
    // Each turn has the whole wait: a busy Mac takes seconds for one.
    let mut at = newest();
    let mut deadline = Instant::now() + PATIENCE;
    while at < turn {
        assert!(Instant::now() < deadline, "never: turn {turn} of the chat started, at {at}");
        tokio::time::sleep(Duration::from_millis(25)).await;
        let now = newest();
        if now != at {
            (at, deadline) = (now, Instant::now() + PATIENCE);
        }
    }
}

fn chat_in(c: &ClaudeWorld, chat_id: &str) -> pb::Chat {
    c.c.listed(chat_id)
}

fn limit(account: &str, window: &str, percent: f64, resets_in: Duration, now: u64) -> LimitSampleRow {
    LimitSampleRow {
        ts_ms: now - 60_000,
        account: account.into(),
        agent: "claude".into(),
        window: window.into(),
        used_percent: Some(percent),
        resets_at_ms: Some(now + resets_in.as_millis() as u64),
        status: "allowed".into(),
        source: "event".into(),
        trigger: "event".into(),
        chat_id: None,
        turn_id: None,
    }
}

fn now_ms() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .expect("the clock")
        .as_millis() as u64
}

#[tokio::test(flavor = "multi_thread")]
async fn e3002_live_overview_and_read_workspace_of_a_host_with_two_organizations() {
    let mut c = world().await;
    let (demo, beijing) = (c.c.project.clone(), c.c.workspace.clone());
    let folder = c.folder();

    // A second organization with a git project that has no workspace, and a
    // plain folder.
    let home_id = new_id();
    let made = Body::CreateOrganization(pb::CreateOrganization {
        organization_id: home_id.clone(),
        name: "Home".into(),
    });
    assert!(matches!(c.c.w.run(made).await, Ok(Outcome::Organization(_))));
    let site = c.c.w.project("site", "").await;
    std::fs::create_dir_all(c.c.w.main("notes")).expect("a plain folder");
    let notes = c.c.w.open(&c.c.w.main("notes")).await;
    for project in [&site, &notes] {
        let moved = Body::UpdateProject(pb::UpdateProject {
            project_id: project.project_id.clone(),
            name: project.name.clone(),
            organization_id: home_id.clone(),
            settings: None,
            branch_prefix: String::new(),
            approve_setup: false,
        });
        assert!(c.c.w.run(moved).await.is_ok(), "the project moves to Home");
    }
    let notes_workspace = c.c.w.only_workspace(&notes.project_id);
    assert_eq!(notes_workspace.port_base, 0, "a plain folder has no port block");

    // A second workspace of `demo`, archived.
    let cairo = c.c.w.workspace(&demo.project_id).await;
    let archived = archive_keeping_all(&c.c.w, &cairo.workspace_id).await;
    assert_eq!(archived.state, pb::WorkspaceState::Archived as i32);

    // Work in the first one: a changed file, a new one, and what the agent
    // asks the owner to test.
    write(&folder.join("README.md"), "# test\n\nThe login is fixed.\n");
    write(&folder.join("src/login.rs"), "pub fn login() -> bool {\n    true\n}\n");
    write(
        &folder.join(".context/review.json"),
        r#"{"items": [{"id": "login", "title": "The login works"}, {"id": "signup", "title": "The sign-up"}]}"#,
    );

    // What the store holds of Chief: its own project, the level of the
    // workspace, an item, a draft, a held action, a plan; and the readings
    // of two accounts.
    let (chief_project, chief_workspace) = chief_home(&c.c.w);
    let now = now_ms();
    let item = pb::ChiefItem {
        item_id: new_id(),
        thread_id: "a-thread".into(),
        kind: pb::ChiefItemKind::Question as i32,
        workspace_id: beijing.workspace_id.clone(),
        title: "Which color for the button?".into(),
        // Sixty hours ago: the words of its wait do not change while the test runs.
        created_ms: now - 60 * 3_600_000,
        ..Default::default()
    };
    let action = |state: pb::ChiefActionState, text: &str| pb::ChiefAction {
        action_id: new_id(),
        thread_id: "a-thread".into(),
        kind: pb::ChiefActionKind::StartChat as i32,
        state: state as i32,
        project_id: demo.project_id.clone(),
        workspace_id: beijing.workspace_id.clone(),
        project_name: demo.name.clone(),
        workspace_name: beijing.name.clone(),
        text: text.into(),
        created_ms: now,
        ..Default::default()
    };
    let draft = action(pb::ChiefActionState::Draft, "Write the release notes.\nKeep them short.");
    // Held for an hour: an engine that starts runs a held action whose time
    // passed (5.2 step 7), and this one must still be held when the test reads.
    let held = pb::ChiefAction {
        runs_at_ms: now + 3_600_000,
        ..action(pb::ChiefActionState::Held, "Held for an hour.")
    };
    let plan = pb::Plan {
        plan_id: new_id(),
        thread_id: "a-thread".into(),
        title: "Ten things".into(),
        state: pb::PlanState::Proposed as i32,
        lanes: vec![pb::PlanLane {
            tasks: vec![pb::PlanTask::default(), pb::PlanTask::default()],
            ..Default::default()
        }],
        created_ms: now,
        ..Default::default()
    };
    {
        let store = c.c.w.store.lock().expect("lock");
        store
            .set_workspace_level(&beijing.workspace_id, pb::WorkspaceLevel::ChiefSteers)
            .expect("the level");
        store.put_chief_item(&item).expect("the item");
        store.put_chief_action(&draft).expect("the draft");
        store.put_chief_action(&held).expect("the held action");
        store.put_plan(&plan).expect("the plan");
        let limits = vec![
            limit("a", "five_hour", 42.0, Duration::from_secs(2 * 3_600 + 30 * 60), now),
            limit("a", "seven_day", 81.0, Duration::from_secs(76 * 3_600 + 30 * 60), now),
        ];
        let rows = UsageRows {
            limits,
            ..Default::default()
        };
        store.insert_usage(&rows).expect("the readings");
    }
    // The engine starts again: its snapshot holds all of it, as after
    // `open_chief` and the cards that publish.
    c.c.w.restart(true).await;
    let w = &c.c.w;
    let snapshot = w.registry.host_snapshot();
    assert!(
        snapshot
            .projects
            .iter()
            .any(|project| project.project_id == chief_project.project_id && project.chief)
    );
    let work = snapshot
        .organizations
        .iter()
        .find(|organization| organization.organization_id != home_id);
    let work = work.expect("the first organization").clone();

    // The thread, and chats of the workspace in four states.
    let thread = c.claude_chat_in(&chief_workspace.workspace_id).await;
    let idle = c.claude_chat().await;
    c.c.send(&idle.chat_id, "Say hello.").await;
    c.c.turns(&idle.chat_id, 1).await;
    let long = c.claude_chat().await;
    c.c.send(&long.chat_id, "A LONG answer, please.").await;
    c.c.turns(&long.chat_id, 1).await;
    let asks = c.claude_chat().await;
    c.c.send(&asks.chat_id, "ASK me which database.").await;
    c.c.wait_listed(&asks.chat_id, "a question waits", |chat| chat.pending_approvals == 1)
        .await;
    let runs = c.claude_chat().await;
    c.c.send(&runs.chat_id, "HOLD on.").await;
    c.c.send(&runs.chat_id, "And then this.").await;
    c.c.wait_listed(&runs.chat_id, "a turn runs and a prompt waits", |chat| {
        chat.state() == pb::SessionState::Running && chat.queued == 1
    })
    .await;
    let fresh = c.claude_chat().await;
    for chat in [&idle, &long] {
        c.c.wait_listed(&chat.chat_id, "idle", |chat| chat.state() == pb::SessionState::Idle)
            .await;
    }
    // The progress of the workspace: the two test items of the agent, one
    // answered by the owner; and the question of the chat on its rows.
    let answered = Body::AnswerTestItem(pb::AnswerTestItem {
        workspace_id: beijing.workspace_id.clone(),
        item_id: "login".into(),
        answer: pb::TestAnswer::Works as i32,
        note: String::new(),
    });
    let progress_of = || {
        let all = w.registry.host_snapshot().workspace_progress;
        all.into_iter().find(|progress| progress.workspace_id == beijing.workspace_id)
    };
    let deadline = Instant::now() + PATIENCE;
    while !progress_of().is_some_and(|progress| progress.tests.len() == 2 && progress.lines_added.is_some()) {
        assert!(
            Instant::now() < deadline,
            "the progress never held the test items: {:?}",
            progress_of()
        );
        tokio::time::sleep(Duration::from_millis(25)).await;
    }
    assert!(matches!(w.run(answered).await, Ok(Outcome::Done(_))));
    let settled = |progress: &pb::WorkspaceProgress| {
        progress.tests.iter().any(|item| item.answer() == pb::TestAnswer::Works)
            && progress.waits_on() == pb::WaitsOn::You
            && progress
                .left
                .iter()
                .any(|row| row.id == "questions" && row.text == "1 approval waits")
    };
    while !progress_of().as_ref().is_some_and(settled) {
        assert!(Instant::now() < deadline, "the progress never settled: {:?}", progress_of());
        tokio::time::sleep(Duration::from_millis(25)).await;
    }
    // A port of the block of the workspace listens.
    // The first free one: another test of this machine can hold one of them.
    let port_base = w.stored_workspace(&beijing.workspace_id).port_base;
    let block = port_base..port_base + bastion_core::limits::PORT_BLOCK;
    let free = block
        .clone()
        .find_map(|port| Some((std::net::TcpListener::bind(("127.0.0.1", port as u16)).ok()?, port)));
    let (listener, port) = free.expect("a free port in the block of the workspace");

    // ------------------------------------------------------------ overview
    let text = read(w, &thread.chat_id, "overview", json!({})).await;
    println!("--- overview ---\n{text}\n");
    let lines: Vec<&str> = text.lines().collect();
    assert_eq!(lines[0], YOU);
    let at = |line: &str| {
        let found = lines.iter().position(|known| *known == line);
        found.unwrap_or_else(|| panic!("no line {line:?} in:\n{text}"))
    };
    // The two organizations, the first one made first, and their projects,
    // each name with its whole ID.
    let work_at = at(&format!("Organization {} (org {})", work.name, work.organization_id));
    let home_at = at(&format!("Organization Home (org {home_id})"));
    assert!(work_at < home_at);
    assert_eq!(
        lines[work_at + 1],
        format!("  Project demo (project {}), a git repository", demo.project_id)
    );
    // A project with no workspace still shows.
    let site_at = at(&format!("  Project site (project {}), a git repository", site.project_id));
    assert!(site_at > home_at);
    assert_eq!(lines[site_at + 1], "    no workspace");
    let notes_at = at(&format!("  Project notes (project {}), a plain folder", notes.project_id));
    assert_eq!(
        lines[notes_at + 1],
        format!(
            "    Workspace {} (ws {}): branch none; level You steer; stage not known; waits on not known; next: not known; lines not counted",
            notes_workspace.name, notes_workspace.workspace_id
        )
    );
    assert_eq!(lines[notes_at + 2], "      no chat");
    // The workspace: name, ID, branch, level, stage, who it waits on, `next`, the lines.
    assert_eq!(
        lines[work_at + 2],
        format!(
            "    Workspace {} (ws {}): branch {}; level Chief steers; stage Building; waits on the owner; next: answer 1 approval; lines +2 -0",
            beijing.name, beijing.workspace_id, beijing.branch
        )
    );
    // Its chats in the order they were made: ID, title, agent, model,
    // state, the questions and the prompts that wait.
    let chat_line = |chat: &pb::Chat, title: &str, state: &str, questions: u32, prompts: u32| {
        format!(
            "      Chat {title} (chat {}): agent claude; account a; model default; state {state}; questions waiting {questions}; prompts waiting {prompts}",
            chat.chat_id
        )
    };
    assert_eq!(
        lines[work_at + 3..work_at + 8],
        [
            chat_line(&idle, "Say hello.", "idle", 0, 0),
            chat_line(&long, "A LONG answer, please.", "idle", 0, 0),
            chat_line(&asks, "ASK me which database.", "waits for an answer", 1, 0),
            chat_line(&runs, "HOLD on.", "running", 0, 1),
            chat_line(&fresh, "no title yet", "no process", 0, 0),
        ]
    );
    // The archived workspace and Chief's own are absent, with their chats.
    for absent in [
        &cairo.workspace_id,
        &cairo.name,
        &chief_project.project_id,
        &chief_workspace.workspace_id,
        &thread.chat_id,
        &held.action_id,
    ] {
        assert!(!text.contains(absent.as_str()), "{absent} is in:\n{text}");
    }
    assert_eq!(lines.iter().filter(|line| line.trim_start().starts_with("Workspace ")).count(), 2);
    // The accounts, the items, the drafts and the plans, one line each.
    // (The minutes move while the test runs: the unit tests have each word.)
    let accounts = section(&text, "Accounts:");
    assert_eq!(accounts.len(), 2, "{accounts:?}");
    assert!(
        accounts[1].starts_with("  claude a: 5-hour 42% used, resets in 2 h "),
        "{accounts:?}"
    );
    assert!(
        accounts[1].contains(" ago; week 81% used, resets in 3 d 4 h, read "),
        "{accounts:?}"
    );
    assert_eq!(
        section(&text, "Items that wait"),
        [
            "Items that wait for the owner:".to_string(),
            format!(
                "  question Which color for the button? (item {}): about {} (ws {}); waits 2 d 12 h",
                item.item_id, beijing.name, beijing.workspace_id
            )
        ]
    );
    assert_eq!(
        section(&text, "Drafts that wait"),
        [
            "Drafts that wait for the owner's Send:".to_string(),
            format!(
                "  new chat → demo / {} (action {}), for ws {}: Write the release notes.",
                beijing.name, draft.action_id, beijing.workspace_id
            )
        ]
    );
    assert_eq!(
        section(&text, "Plans:"),
        [
            "Plans:".to_string(),
            format!("  Ten things (plan {}): proposed; lanes 1; tasks 2", plan.plan_id)
        ]
    );
    assert_eq!(lines.last(), section(&text, "Plans:").last(), "the plans are last");

    // One project, and an ID that names none.
    let one = read(w, &thread.chat_id, "overview", json!({"project": site.project_id})).await;
    let tree: Vec<&str> = one.lines().skip(1).take_while(|line| *line != "Accounts:").collect();
    assert_eq!(tree, [lines[home_at], lines[site_at], "    no workspace"]);
    for unknown in ["no-such-project", chief_project.project_id.as_str(), beijing.workspace_id.as_str()] {
        assert_eq!(
            refused(w, &thread.chat_id, "overview", json!({"project": unknown})).await,
            format!("No project {unknown}. Call overview for the IDs.")
        );
    }
    assert_eq!(
        refused(w, &thread.chat_id, "overview", json!({"project": 7})).await,
        "project must be a text."
    );

    // ------------------------------------------------------ read_workspace
    // On a very busy Mac `lsof` can go past `PORT_SCAN_TIMEOUT`. The text says
    // so, as it must, and the next read scans again.
    let deadline = Instant::now() + PATIENCE;
    let text = loop {
        let text = read(w, &thread.chat_id, "read_workspace", json!({"workspace": beijing.workspace_id})).await;
        if !text.contains("the ports could not be scanned") || Instant::now() > deadline {
            break text;
        }
    };
    println!("--- read_workspace ---\n{text}\n");
    let lines: Vec<&str> = text.lines().collect();
    assert_eq!(
        lines[..8],
        [
            YOU.to_string(),
            format!(
                "Workspace {} (ws {}) of project demo (project {})",
                beijing.name, beijing.workspace_id, demo.project_id
            ),
            format!("branch {}", beijing.branch),
            "level Chief steers".to_string(),
            "stage Building".to_string(),
            "waits on the owner".to_string(),
            "next: answer 1 approval".to_string(),
            "PR none".to_string(),
        ]
    );
    // The rows of "left before merge", each with its state and its text.
    assert_eq!(
        section(&text, "Left before merge:"),
        [
            "Left before merge:",
            "  agent_done: not done, for the owner: An agent waits for your answer",
            "  committed: not done, for the agent: 2 files not committed",
            "  questions: not done, for the owner: 1 approval waits",
            "  pr_open: not done, for the agent: No PR yet",
            "  tested: not done, for the owner: 1 of 2 to test",
            "  merge: not done, for the owner: Merge it",
        ]
    );
    assert_eq!(
        section(&text, "Test items:"),
        [
            "Test items:",
            "  The login works (test login): works",
            "  The sign-up (test signup): open"
        ]
    );
    let ports = section(&text, "Ports that listen:");
    let mine = ports.iter().find(|line| line.starts_with(&format!("  {port} on 127.0.0.1: ")));
    assert!(
        mine.is_some_and(|line| line.ends_with(&format!("(pid {})", std::process::id()))),
        "{ports:?}"
    );
    assert_eq!(
        section(&text, "Files changed"),
        [
            "Files changed against origin/main: 2; lines +5 -0",
            "  README.md: modified, +2 -0",
            "  src/login.rs: added, +3 -0",
        ]
    );
    // Each chat, with the start of its last answer below it.
    let chats = section(&text, "Chats:");
    let after = |chat: &pb::Chat| {
        let line = chats.iter().position(|line| line.contains(&chat.chat_id));
        &chats[line.unwrap_or_else(|| panic!("no chat {} in {chats:?}", chat.chat_id)) + 1..]
    };
    assert_eq!(
        chats[1],
        chat_line(&idle, "Say hello.", "idle", 0, 0).replacen("      Chat ", "  ", 1)
    );
    assert_eq!(after(&idle)[..2], ["  its last answer:", "      Done: Say hello."]);
    let start = format!("      {}", "L".repeat(CHIEF_WAKE_ANSWER_BYTES));
    assert_eq!(
        after(&long)[..3],
        [
            "  its last answer:",
            start.as_str(),
            "  the answer goes on: read_chat gives it whole"
        ]
    );
    assert_eq!(after(&asks)[0], "  its last answer: none in its last 10 turns");
    assert_eq!(after(&fresh), ["  its last answer: none in its last 10 turns"]);
    drop(listener);

    // A plain folder: no branch, so no rows and no diff, and the answer says so.
    let text = read(
        w,
        &thread.chat_id,
        "read_workspace",
        json!({"workspace": notes_workspace.workspace_id}),
    )
    .await;
    assert_eq!(
        text.lines().collect::<Vec<_>>(),
        [
            YOU,
            format!(
                "Workspace {} (ws {}) of project notes (project {})",
                notes_workspace.name, notes_workspace.workspace_id, notes.project_id
            )
            .as_str(),
            "branch none",
            "level You steer",
            "stage not known",
            "waits on not known",
            "next: not known",
            "PR not known yet",
            "Left before merge:",
            "  none",
            "Test items:",
            "  none",
            "Ports that listen:",
            "  none",
            "Files changed: not known: a plain folder has no branch.",
            "Chats:",
            "  none",
        ]
    );

    // An ID that `overview` does not print names no workspace: an unknown
    // one, the archived one, Chief's own, the ID of a chat.
    for unknown in [
        "no-such-workspace",
        cairo.workspace_id.as_str(),
        chief_workspace.workspace_id.as_str(),
        idle.chat_id.as_str(),
    ] {
        for tool in ["read_workspace", "read_diff"] {
            assert_eq!(
                refused(w, &thread.chat_id, tool, json!({"workspace": unknown})).await,
                format!("No workspace {unknown}. Call overview for the IDs."),
                "{tool}"
            );
        }
    }
    assert_eq!(
        refused(w, &thread.chat_id, "read_workspace", json!({})).await,
        "workspace is needed: a text."
    );
    // A chat of the archived workspace, Chief's own thread, and no chat.
    for unknown in ["no-such-chat", thread.chat_id.as_str(), beijing.workspace_id.as_str()] {
        assert_eq!(
            refused(w, &thread.chat_id, "read_chat", json!({"chat": unknown})).await,
            format!("No chat {unknown}. Call overview for the IDs.")
        );
    }

    // The tools read: nothing of the host changed, and the turn still waits.
    assert_eq!(chat_in(&c, &runs.chat_id).queued, 1);
    assert_eq!(chat_in(&c, &asks.chat_id).pending_approvals, 1);
    c.flag("go", true);
    c.c.turns(&runs.chat_id, 2).await;
    c.c.stop_chat(&asks.chat_id).await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e3002_live_read_chat_gives_the_last_turns_and_the_question_that_waits() {
    let c = world().await;
    let w = &c.c.w;
    let (_, chief_workspace) = chief_home(w);
    let thread = c.claude_chat_in(&chief_workspace.workspace_id).await;
    let workspace = c.c.workspace.clone();
    let chat = c.claude_chat().await;
    let id = chat.chat_id.as_str();

    // Fifty-two turns, two more than the most that one call gives. The
    // third one uses tools.
    for turn in 1..=52 {
        match turn {
            3 => c.c.send(id, "Use your TOOLS.\n\nThen say so.").await,
            _ => c.c.send(id, &format!("Turn {turn}.")).await,
        };
        // The queue of a chat is short: each batch starts before the next.
        if turn % 13 == 0 {
            started(&c, id, turn).await;
        }
    }
    started(&c, id, 52).await;
    c.c.wait_listed(id, "idle", |chat| chat.state() == pb::SessionState::Idle && chat.queued == 0)
        .await;
    let name = format!(
        "Chat Turn 1. (chat {id}) of workspace {} (ws {})",
        workspace.name, workspace.workspace_id
    );
    let turn_lines = |text: &str| -> Vec<String> {
        let turns = text.lines().filter(|line| line.starts_with("turn "));
        turns.map(str::to_string).collect()
    };
    let turns_from = |first: u32| -> Vec<String> {
        let turns = (first..=52).map(|turn| format!("turn {turn}, prompt from the owner:"));
        turns.collect()
    };

    // `turns` at its default: the last ten, oldest first.
    let text = read(w, &thread.chat_id, "read_chat", json!({"chat": id})).await;
    let lines: Vec<&str> = text.lines().collect();
    assert_eq!(lines[0], format!("{name}: turns 43 to 52 of 52"));
    assert_eq!(lines[1], "state idle; questions waiting 0; prompts waiting 0");
    assert_eq!(turn_lines(&text), turns_from(43));
    assert_eq!(
        lines[2..7],
        [
            "turn 43, prompt from the owner:",
            "  Turn 43.",
            "answer:",
            "  Done: Turn 43.",
            "the turn ended: completed"
        ]
    );
    assert_eq!(
        lines[lines.len() - 5..],
        [
            "turn 52, prompt from the owner:",
            "  Turn 52.",
            "answer:",
            "  Done: Turn 52.",
            "the turn ended: completed"
        ]
    );

    // At its limit: fifty turns, and not the two before them. Each prompt
    // with its author, each tool call as one line, each answer in full.
    let text = read(w, &thread.chat_id, "read_chat", json!({"chat": id, "turns": 50})).await;
    println!("--- read_chat ---\n{}\n", text.lines().take(22).collect::<Vec<_>>().join("\n"));
    let lines: Vec<&str> = text.lines().collect();
    assert_eq!(lines[0], format!("{name}: turns 3 to 52 of 52"));
    assert_eq!(turn_lines(&text), turns_from(3));
    assert_eq!(
        lines[2..7],
        [
            "turn 3, prompt from the owner:",
            "  Use your TOOLS.",
            "",
            "  Then say so.",
            "tool call, read: README.md"
        ]
    );
    assert_eq!(lines[7..10], ["answer:", "  I read the file.", "  Now the tests."]);
    assert_eq!(lines[10], "tool call, execute: Run the tests (it failed)");
    assert_eq!(lines[11..14], ["answer:", "  Done: Then say so.", "the turn ended: completed"]);
    assert_eq!(
        lines[14..18],
        ["turn 4, prompt from the owner:", "  Turn 4.", "answer:", "  Done: Turn 4."]
    );
    // What a tool gave is not in the answer: a tool call is its line.
    assert!(!text.contains("WHAT-THE-TOOL-GAVE") && !text.contains("1 test failed"), "{text}");

    // A count, and above the limit.
    let text = read(w, &thread.chat_id, "read_chat", json!({"chat": id, "turns": 2})).await;
    assert_eq!(text.lines().next(), Some(format!("{name}: turns 51 to 52 of 52").as_str()));
    assert_eq!(turn_lines(&text), turns_from(51));
    for wrong in [json!(51), json!(0), json!("10")] {
        assert_eq!(
            refused(w, &thread.chat_id, "read_chat", json!({"chat": id, "turns": wrong})).await,
            "turns must be a whole number from 1 to 50."
        );
    }
    assert_eq!(refused(w, &thread.chat_id, "read_chat", json!({})).await, "chat is needed: a text.");

    // A question of the agent waits, and a prompt behind it.
    c.c.send(id, "ASK me which database.").await;
    c.c.wait_listed(id, "a question waits", |chat| chat.pending_approvals == 1).await;
    c.c.send(id, "And fix the footer.\nToday.").await;
    c.c.wait_listed(id, "a prompt waits", |chat| chat.queued == 1).await;
    let request_id = match c.c.events(id).await.iter().rev().find_map(|event| match &event.body {
        Some(pb::agent_event::Body::ApprovalRequested(asked)) => Some(asked.request_id.clone()),
        _ => None,
    }) {
        Some(request_id) => request_id,
        None => panic!("no request in the events"),
    };
    let text = read(w, &thread.chat_id, "read_chat", json!({"chat": id, "turns": 1})).await;
    println!("--- read_chat, a question waits ---\n{text}\n");
    assert_eq!(
        text.lines().collect::<Vec<_>>(),
        [
            format!("{name}: turns 53 to 53 of 53").as_str(),
            "state waits for an answer; questions waiting 1; prompts waiting 1",
            "turn 53, prompt from the owner:",
            "  ASK me which database.",
            "tool call, question: AskUserQuestion (it waits for an answer)",
            "the turn has not ended",
            format!("question that waits (request_id {request_id}): AskUserQuestion").as_str(),
            "question: Which database should the login use?",
            "choice \"Postgres\": Managed, slower to set up",
            "choice \"SQLite\": One file",
            "prompt that waits: And fix the footer.",
        ]
    );
    c.c.stop_chat(id).await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e3002_live_read_chat_leaves_the_oldest_turns_out_when_they_pass_the_limit() {
    let c = world().await;
    let w = &c.c.w;
    let (_, chief_workspace) = chief_home(w);
    let thread = c.claude_chat_in(&chief_workspace.workspace_id).await;
    let chat = c.claude_chat().await;
    let id = chat.chat_id.as_str();
    // Eight answers of 9,000 bytes: five fit in an answer of 49,152 bytes.
    for turn in 1..=8 {
        c.c.send(id, &format!("A LONG answer, number {turn}.")).await;
    }
    c.c.turns(id, 8).await;
    let text = read(w, &thread.chat_id, "read_chat", json!({"chat": id})).await;
    assert!(text.len() <= CHIEF_READ_MAX_BYTES, "{}", text.len());
    let first = text.lines().next().expect("a first line");
    assert!(
        first.ends_with(": turns 4 to 8 of 8; older turns left out to fit an answer: 3"),
        "{first}"
    );
    let turns: Vec<&str> = text.lines().filter(|line| line.starts_with("turn ")).collect();
    assert_eq!(turns.len(), 5);
    assert_eq!(turns[0], "turn 4, prompt from the owner:");
    // Each answer that is given is given in full, and the newest is last.
    assert_eq!(text.matches(&format!("  {} the end\n", "L".repeat(9_000))).count(), 5);
    assert!(text.ends_with("the turn ended: completed"), "the answer is not cut");
    assert!(!text.contains("… cut"));
    // Asked for fewer: nothing is left out.
    let text = read(w, &thread.chat_id, "read_chat", json!({"chat": id, "turns": 3})).await;
    assert!(
        text.lines().next().is_some_and(|line| line.ends_with(": turns 6 to 8 of 8")),
        "{text}"
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn e3002_live_read_diff_names_an_env_file_and_masks_a_token() {
    let c = world().await;
    let w = &c.c.w;
    let (_, chief_workspace) = chief_home(w);
    let thread = c.claude_chat_in(&chief_workspace.workspace_id).await;
    let workspace = c.c.workspace.clone();
    let folder = c.folder();
    let id = workspace.workspace_id.as_str();
    let name = format!("{} (ws {id})", workspace.name);

    // Nothing changed yet.
    assert_eq!(
        read(w, &thread.chat_id, "read_diff", json!({"workspace": id})).await,
        format!("Workspace {name}\nFiles changed against origin/main: none")
    );

    // A token as GitHub makes them, made here so that no file of the
    // repository holds one.
    let token = format!("ghp_{}", "a1B2c3D4e5".repeat(4));
    let password = "hunter2-the-password";
    write(&folder.join("README.md"), "# test\n\nThe login is fixed.\n");
    write(&folder.join("src/login.rs"), "pub fn login() -> bool {\n    true\n}\n");
    write(
        &folder.join("deploy.sh"),
        &format!("#!/bin/sh\ncurl -H \"Authorization: Bearer {token}\" https://api.example.com/deploy\n"),
    );
    // Env files that git holds: committed, and one in a folder, not committed.
    write(&folder.join(".env.production"), &format!("DATABASE_PASSWORD={password}\n"));
    git(&folder, &["add", "-f", ".env.production"]);
    git(&folder, &["commit", "-q", "-m", "the production settings"]);
    write(&folder.join("web/.env.local"), &format!("SESSION_KEY={password}\n"));
    git(&folder, &["add", "-f", "web/.env.local"]);
    write(&folder.join(".env.example"), "DATABASE_PASSWORD=\n");
    git(&folder, &["add", "-f", ".env.example"]);
    let long: String = (0..4_000).map(|line| format!("line {line} of a long file\n")).collect();
    write(&folder.join("long.txt"), &long);

    // With no path: the files changed and their counts. An env file is named.
    let text = read(w, &thread.chat_id, "read_diff", json!({"workspace": id})).await;
    println!("--- read_diff ---\n{text}\n");
    assert_eq!(
        text.lines().collect::<Vec<_>>(),
        [
            format!("Workspace {name}").as_str(),
            "Files changed against origin/main: 7; lines +4010 -0",
            "  .env.example: added, +1 -0",
            "  .env.production: added, +1 -0, it holds secrets: read_diff does not show it",
            "  README.md: modified, +2 -0",
            "  deploy.sh: added, +2 -0",
            "  long.txt: added, +4000 -0",
            "  src/login.rs: added, +3 -0",
            "  web/.env.local: added, +1 -0, it holds secrets: read_diff does not show it",
        ]
    );

    // With a path: the diff of that file.
    let text = read(w, &thread.chat_id, "read_diff", json!({"workspace": id, "path": "README.md"})).await;
    println!("--- read_diff, a path ---\n{text}\n");
    let lines: Vec<&str> = text.lines().collect();
    assert_eq!(lines[0], format!("Diff of README.md in {name} against origin/main:"));
    assert_eq!(lines[1], "diff --git a/README.md b/README.md");
    assert_eq!(lines[lines.len() - 4..], ["@@ -1 +1,3 @@", " # test", "+", "+The login is fixed."]);

    // An env file is named and never printed.
    for path in [".env.production", "web/.env.local"] {
        let text = read(w, &thread.chat_id, "read_diff", json!({"workspace": id, "path": path})).await;
        assert_eq!(text, format!("{path}: not shown, it holds secrets"));
    }
    // One that holds no secret by the rule of the engine is a file as another.
    let text = read(w, &thread.chat_id, "read_diff", json!({"workspace": id, "path": ".env.example"})).await;
    assert!(text.ends_with("+DATABASE_PASSWORD="), "{text}");

    // A token in a diff is masked.
    let text = read(w, &thread.chat_id, "read_diff", json!({"workspace": id, "path": "deploy.sh"})).await;
    println!("--- read_diff, a token ---\n{text}\n");
    assert!(!text.contains(&token) && !text.contains(&token[4..]), "{text}");
    assert!(
        text.contains(&format!(
            "+curl -H \"Authorization: Bearer {}\" https://api.example.com/deploy",
            "*".repeat(token.len())
        )),
        "{text}"
    );

    // An answer above the limit is cut, with its last line.
    let text = read(w, &thread.chat_id, "read_diff", json!({"workspace": id, "path": "long.txt"})).await;
    assert!(
        text.len() <= CHIEF_READ_MAX_BYTES && text.len() > CHIEF_READ_MAX_BYTES - 8,
        "{}",
        text.len()
    );
    assert_eq!(text.lines().last(), Some("… cut"));
    assert!(text.starts_with(&format!(
        "Diff of long.txt in {name} against origin/main:\ndiff --git a/long.txt b/long.txt\n"
    )));
    assert!(text.contains("\n+line 0 of a long file\n") && !text.contains("+line 3999 of a long file"));

    // A path that is no changed file: a folder, a file with no change, a
    // path that is no path of a workspace.
    for path in ["web", "src", "nothing.txt", ".gitignore"] {
        assert_eq!(
            refused(w, &thread.chat_id, "read_diff", json!({"workspace": id, "path": path})).await,
            format!("No changed file {path} in {name}. Call read_diff with no path for the files.")
        );
    }
    let text = refused(w, &thread.chat_id, "read_diff", json!({"workspace": id, "path": "../outside.txt"})).await;
    assert!(text.starts_with("No changed file ../outside.txt in "), "{text}");
    assert_eq!(
        refused(w, &thread.chat_id, "read_diff", json!({"workspace": id, "path": ["a"]})).await,
        "path must be a text."
    );

    // No answer of a tool held a value of an env file.
    for (tool, arguments) in [
        ("overview", json!({})),
        ("read_workspace", json!({"workspace": id})),
        ("read_diff", json!({"workspace": id})),
        ("read_diff", json!({"workspace": id, "path": "web/.env.local"})),
    ] {
        let (text, _) = call(w, &thread.chat_id, tool, arguments).await;
        assert!(!text.contains(password) && !text.contains(&token), "{tool}: {text}");
    }
    // Nothing was changed by the reads: the same files, and no commit more.
    assert_eq!(git(&folder, &["log", "--oneline", "origin/main..HEAD"]).lines().count(), 1);
    assert!(w.tmp_files().is_empty(), "{:?}", w.tmp_files());
}

#[tokio::test(flavor = "multi_thread")]
async fn e3002_live_only_a_thread_has_the_tools_and_they_have_the_read_only_hint() {
    let c = world().await;
    let w = &c.c.w;
    let (_, chief_workspace) = chief_home(w);
    let thread = c.claude_chat_in(&chief_workspace.workspace_id).await;
    let chat = c.claude_chat().await;
    let list = |chat_id: String| async move {
        let body = Body::HubCall(pb::HubCall {
            chat_id,
            message: json!({"jsonrpc": "2.0", "id": 1, "method": "tools/list"}).to_string(),
        });
        match w.run(body).await {
            Ok(Outcome::HubReply(reply)) => serde_json::from_str::<Value>(&reply.reply).expect("JSON"),
            other => panic!("tools/list: {other:?}"),
        }
    };
    let listed = list(thread.chat_id.clone()).await;
    let tools = listed["result"]["tools"].as_array().expect("the tools");
    let names: Vec<&str> = tools.iter().filter_map(|tool| tool["name"].as_str()).collect();
    let first = names.iter().position(|name| *name == "overview").expect("overview is offered");
    assert_eq!(names[first..first + 4], ["overview", "read_workspace", "read_chat", "read_diff"]);
    for tool in &tools[first..first + 4] {
        assert_eq!(tool["annotations"]["readOnlyHint"], json!(true), "{tool}");
        assert_eq!(tool["inputSchema"]["type"], json!("object"), "{tool}");
        assert!(tool["description"].as_str().is_some_and(|words| words.len() > 40), "{tool}");
    }
    // A chat of a workspace has none of them.
    let listed = list(chat.chat_id.clone()).await;
    let names: Vec<&str> = (listed["result"]["tools"].as_array().expect("the tools").iter())
        .filter_map(|tool| tool["name"].as_str())
        .collect();
    for tool in ["overview", "read_workspace", "read_chat", "read_diff"] {
        assert!(!names.contains(&tool), "{names:?}");
    }
}
