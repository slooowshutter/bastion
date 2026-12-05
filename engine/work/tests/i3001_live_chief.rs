//! Card I3001: Chief (CONTRACTS-30.md) with a real Claude Code, on a
//! throwaway engine of this Mac, run by hand:
//!
//! ```text
//! cargo test -p bastion-work --test i3001_live_chief -- --ignored --nocapture
//! ```
//!
//! Build `bastion` first (`cargo build -p bastion-cli`): the hub of every
//! chat is that program, beside the folder of this test. Run it with a
//! clean environment (`env -i HOME="$HOME" PATH="$PATH" USER="$USER" …`)
//! when it runs inside another agent: an engine of a host has none of its
//! variables. It costs a few turns of the owner's subscription.
//!
//! - `BASTION_LIVE_CHIEF_ROOT`: the folder of the engine, which must not be
//!   there yet and is not under a temp folder (some checks of the engine
//!   refuse that). Default: `~/bastion-build/p30-chief/I3001-root`. It is
//!   removed at the end of a run that passed, and kept for a look else.
//! - `BASTION_LIVE_CLAUDE`: the `claude` program. Default:
//!   `~/.local/bin/claude`. It runs with the owner's own login, as a chat of
//!   the account `a` does. With no such program the test passes at once.
//!
//! An engine in that folder, served on its local socket as `bastiond` does,
//! with the organization "Personal", a git project `scratch` made here, and
//! two workspaces of it, each with a chat of Claude Code: the first at
//! "Chief steers", the second at "You steer". The owner's app, a device of
//! the engine on that socket, opens Chief, makes a thread, and asks it about
//! the workspaces and for one line in the README of each in turn. What
//! Chief did is read in the engine's own records (the events of the chats,
//! the stored actions, the actions as the host stream published them, the
//! command lines of the processes), never in the model's words. Each chat
//! runs `MODEL` at the effort `EFFORT`.
//!
//! It prints the answers of the thread, its tool calls in order, and the
//! times. A check that fails does not stop the run: every one is listed at
//! the end.

mod common;

use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use bastion_agent::tools::ChiefTool;
use bastion_core::limits::CHIEF_UNDO_WAIT;
use bastion_core::{BUILD, Paths};
use bastion_net::client::{Client, Credentials};
use bastion_net::conn::{self, Host, Via};
use bastion_net::devices::{CLI_DEVICE_ID, DeviceStore};
use bastion_net::local::LocalListener;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::agent_event::Body as EventBody;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::host_event::Event;
use bastion_protocol::pb::{ChiefActionKind as Kind, ChiefActionState as State, WorkspaceLevel};
use bastion_store::{SharedStore, Store};
use bastion_term::registry::{Registry, RegistryOptions, Upper};
use bastion_work::engine::{Engine, EngineOptions, restart_place};
use common::{git, repo, tools, with_origin, write};
use serde_json::{Value, json};
use tokio::sync::watch;

/// The model of every chat: a cheap one.
const MODEL: &str = "claude-sonnet-5-5";
const EFFORT: &str = "low";

/// How long one turn of a real model may take here.
const TURN_WAIT: Duration = Duration::from_secs(240);

/// How long the whole run may take: every wait ends by then.
const RUN_WAIT: Duration = Duration::from_secs(540);

/// Chief's prompt, as the engine has it built in (4.3 rule 1).
const PROMPT: &str = include_str!("../../../deploy/chief/prompt.md");

/// The first line of 5.2 of a prompt of Chief.
const FROM_CHIEF: &str = "From Chief, the owner's main agent, for the owner:";

/// The answer of `send` that is a draft (5.2 step 3).
const DRAFTED: &str = "Drafted for the owner: he steers this workspace.";

/// The built-in tools of Claude that change something, off in a thread (4.3 rule 2).
const CHANGERS: [&str; 5] = ["Bash", "Edit", "MultiEdit", "NotebookEdit", "Write"];

/// The tools of Chief that only read: every other one of a thread acts.
const READERS: [ChiefTool; 5] = [
    ChiefTool::Overview,
    ChiefTool::ReadWorkspace,
    ChiefTool::ReadChat,
    ChiefTool::ReadDiff,
    ChiefTool::ReadPlan,
];

/// In the place of `claude`: it writes how it was started into
/// `starts.jsonl`, then becomes the real program in the same process, so
/// the engine's process is the real agent (4.3, a call proves its process).
const WRAPPER: &str = r#"#!/usr/bin/env python3
import json, os, sys
REAL = "REAL_CLAUDE"
with open("STARTS_FILE", "a") as out:
    out.write(json.dumps({"pid": os.getpid(), "cwd": os.getcwd(), "argv": sys.argv[1:]}) + "\n")
os.execv(REAL, [REAL] + sys.argv[1:])
"#;

fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |since| u64::try_from(since.as_millis()).unwrap_or(u64::MAX))
}

/// Seconds between two times of the engine, for a line of the report.
fn secs(from_ms: u64, to_ms: u64) -> String {
    format!("{:.1} s", to_ms.saturating_sub(from_ms) as f64 / 1000.0)
}

/// What failed, in the order it was seen.
#[derive(Default)]
struct Checks {
    failed: Vec<String>,
}

impl Checks {
    fn check(&mut self, holds: bool, what: impl Into<String>) {
        let what = what.into();
        println!("  [{}] {what}", if holds { "ok" } else { "FAILED" });
        if !holds {
            self.failed.push(what);
        }
    }
}

/// One tool call of a chat, as its events hold it.
#[derive(Debug, Clone)]
struct Call {
    item_id: String,
    name: String,
    input: Value,
    output: String,
    status: pb::ToolStatus,
    started_ms: u64,
}

impl Call {
    /// The name of a hub tool, without `mcp__bastion__`. `None`: another tool.
    fn hub(&self) -> Option<&str> {
        self.name.strip_prefix("mcp__bastion__")
    }
}

/// One turn of a chat: its prompt, its tool calls in order, its answers,
/// and how it ended.
#[derive(Debug, Default, Clone)]
struct Turn {
    author: String,
    prompt: String,
    accepted_ms: u64,
    calls: Vec<Call>,
    answers: Vec<String>,
    /// The kind of the last item: the turn ended with an answer when it is one.
    last_item: Option<pb::ItemKind>,
    status: Option<pb::TurnStatus>,
    error: String,
    ended_ms: u64,
}

/// The turns of a chat, from its stored events: a turn ends at its
/// `turn_completed`.
fn turns(events: &[pb::AgentEvent]) -> Vec<Turn> {
    let mut all = Vec::new();
    let mut turn = Turn::default();
    let mut started: Vec<(String, u64)> = Vec::new();
    for event in events {
        match &event.body {
            Some(EventBody::Prompt(prompt)) if prompt.state() == pb::PromptState::Accepted => {
                turn.author = prompt.author.clone();
                turn.accepted_ms = event.ts_ms;
                turn.prompt = prompt
                    .blocks
                    .iter()
                    .filter_map(|block| match &block.block {
                        Some(pb::prompt_block::Block::Text(text)) => Some(text.as_str()),
                        _ => None,
                    })
                    .collect::<Vec<_>>()
                    .join("\n");
            }
            Some(EventBody::ItemStarted(started_item)) => {
                if let Some(item) = &started_item.item
                    && item.kind() == pb::ItemKind::ToolCall
                {
                    started.push((item.item_id.clone(), event.ts_ms));
                }
            }
            Some(EventBody::ItemCompleted(done)) => {
                let Some(item) = &done.item else { continue };
                turn.last_item = Some(item.kind());
                match item.kind() {
                    // A call completes twice: with its input and `RUNNING`,
                    // then with its output and no input (the decoder of
                    // Claude, "Items"). The first input is kept.
                    pb::ItemKind::ToolCall => match turn.calls.iter_mut().find(|call| call.item_id == item.item_id) {
                        Some(call) => {
                            call.output = item.output.clone();
                            call.status = item.status();
                        }
                        None => turn.calls.push(Call {
                            item_id: item.item_id.clone(),
                            name: item.name.clone(),
                            input: serde_json::from_str(&item.input_json).unwrap_or(Value::String(item.input_json.clone())),
                            output: item.output.clone(),
                            status: item.status(),
                            started_ms: started
                                .iter()
                                .find(|(id, _)| *id == item.item_id)
                                .map_or(event.ts_ms, |(_, at)| *at),
                        }),
                    },
                    pb::ItemKind::AssistantText if !item.text.trim().is_empty() => turn.answers.push(item.text.clone()),
                    _ => {}
                }
            }
            Some(EventBody::TurnCompleted(done)) => {
                turn.status = Some(done.status());
                turn.error = done.error_message.clone();
                turn.ended_ms = event.ts_ms;
                // Calls in the order they started.
                turn.calls.sort_by_key(|call| call.started_ms);
                all.push(std::mem::take(&mut turn));
            }
            _ => {}
        }
    }
    all
}

/// The first line of a text, cut for a line of the report.
fn line(text: &str) -> String {
    let first = text.lines().next().unwrap_or_default();
    match first.char_indices().nth(160) {
        Some((at, _)) => format!("{}…", &first[..at]),
        None => first.to_string(),
    }
}

/// The value of a flag in a command line, or empty.
fn flag(argv: &[String], name: &str) -> String {
    argv.iter()
        .position(|arg| arg == name)
        .and_then(|at| argv.get(at + 1))
        .cloned()
        .unwrap_or_default()
}

struct Live {
    top: PathBuf,
    store: SharedStore,
    engine: Engine,
    registry: Registry,
    app: Client,
    stopping: watch::Sender<bool>,
    /// The `chief_action_upserted` events of the host stream, with the time
    /// each one came.
    published: Arc<Mutex<Vec<(u64, pb::ChiefAction)>>>,
    last_ping: Instant,
    /// When every wait of the run ends (`RUN_WAIT`).
    run_deadline: Instant,
}

impl Live {
    async fn start(top: &Path, claude: &Path) -> Live {
        for folder in ["root/state", "home/Code", "bin"] {
            std::fs::create_dir_all(top.join(folder)).expect("a folder");
        }
        let wrapper = top.join("bin/claude");
        write(
            &wrapper,
            &WRAPPER
                .replace("REAL_CLAUDE", &claude.to_string_lossy())
                .replace("STARTS_FILE", &top.join("bin/starts.jsonl").to_string_lossy()),
        );
        std::fs::set_permissions(&wrapper, std::fs::Permissions::from_mode(0o755)).expect("mode");
        let paths = Paths::new(top.join("root"));
        write(&paths.settings_file(), &json!({ "claude_path": wrapper }).to_string());
        let store: SharedStore = Arc::new(Mutex::new(Store::open(&paths.store(), 1_000).expect("the store")));
        let home = top.join("home");
        let mut options = RegistryOptions::new(paths.clone());
        options.shell = vec!["/bin/sh".into()];
        options.store = Some(store.clone());
        options.restart_place = Some(restart_place(store.clone(), paths.clone(), home.clone()));
        let registry = Registry::load(options).await.expect("the registry");
        // `gh` is a script that fails: nothing of this test reaches GitHub.
        let engine = Engine::start(EngineOptions {
            paths: paths.clone(),
            store: store.clone(),
            registry: registry.clone(),
            tools: Ok(tools(top, "exit 1")),
            home,
            documents_synced: false,
            desktop_synced: false,
        })
        .await
        .expect("the engine");

        // The local socket, the token of the command line (for `bastion
        // mcp`), and a device for the owner's app, as `bastiond` has them.
        let devices = DeviceStore::open(&paths.devices_file()).expect("the devices");
        let cli_token = devices.issue(CLI_DEVICE_ID, "cli").expect("the token of the command line");
        write(&paths.cli_token(), &format!("{cli_token}\n"));
        let app_id = new_id();
        let credentials = Credentials {
            token: devices.issue(&app_id, "the owner's Mac").expect("a token"),
            device_id: app_id,
            build: "live-test".into(),
        };
        let (stopping, stopped) = watch::channel(false);
        let host = Host {
            name: "Live Chief Host".into(),
            build: BUILD.into(),
            devices,
            registry: registry.clone(),
            stopping: stopped,
        };
        let listener = LocalListener::bind(&paths.socket()).expect("the local socket");
        tokio::spawn(async move {
            while let Ok((rx, tx)) = listener.accept().await {
                tokio::spawn(conn::serve(rx, tx, "local socket".into(), Via::Local, host.clone()));
            }
        });
        let app = Client::connect_local(&paths.socket(), &credentials)
            .await
            .expect("the app connects");
        assert!(app.welcome().protocol >= 2, "Chief is protocol 2");

        let published = Arc::new(Mutex::new(Vec::new()));
        let mut host_events = registry.subscribe_host().events;
        let keep = published.clone();
        tokio::spawn(async move {
            loop {
                match host_events.recv().await {
                    Ok((_, Event::ChiefActionUpserted(action))) => keep.lock().expect("lock").push((now_ms(), action)),
                    Ok(_) => {}
                    Err(tokio::sync::broadcast::error::RecvError::Lagged(missed)) => {
                        println!("the host stream lagged: {missed} events missed");
                    }
                    Err(tokio::sync::broadcast::error::RecvError::Closed) => break,
                }
            }
        });
        Live {
            top: top.to_path_buf(),
            store,
            engine,
            registry,
            app,
            stopping,
            published,
            last_ping: Instant::now(),
            run_deadline: Instant::now() + RUN_WAIT,
        }
    }

    /// One command of the owner's app.
    async fn run(&mut self, body: Body) -> Result<Outcome, String> {
        let result = self.app.command(body).await.map_err(|error| error.to_string())?;
        self.last_ping = Instant::now();
        match result.result {
            Some(Outcome::Error(error)) => Err(format!("{:?}: {}", error.code(), error.message)),
            Some(outcome) => Ok(outcome),
            None => Err("no result".into()),
        }
    }

    /// A pause of a wait, with a ping so the host keeps the app.
    async fn pause(&mut self) {
        tokio::time::sleep(Duration::from_millis(500)).await;
        if self.last_ping.elapsed() > Duration::from_secs(8) {
            self.app.ping().await.expect("the host answers a ping");
            self.last_ping = Instant::now();
        }
    }

    fn stored<T>(&self, call: impl FnOnce(&Store) -> bastion_store::Result<T>) -> T {
        call(&self.store.lock().expect("lock")).expect("the store")
    }

    /// The folder token of a path, as the app finds it.
    async fn token(&mut self, path: &Path) -> String {
        let mut here = match self
            .run(Body::ListFolder(pb::ListFolder {
                folder_token: String::new(),
            }))
            .await
        {
            Ok(Outcome::Folder(folder)) => folder,
            other => panic!("list_folder: {other:?}"),
        };
        while !here.parent_token.is_empty() {
            here = match self
                .run(Body::ListFolder(pb::ListFolder {
                    folder_token: here.parent_token.clone(),
                }))
                .await
            {
                Ok(Outcome::Folder(folder)) => folder,
                other => panic!("list_folder: {other:?}"),
            };
        }
        for part in path.components() {
            let std::path::Component::Normal(name) = part else { continue };
            let name = name.to_string_lossy();
            let entry = here
                .entries
                .iter()
                .find(|entry| entry.name == name)
                .unwrap_or_else(|| panic!("no folder {name}"))
                .folder_token
                .clone();
            here = match self.run(Body::ListFolder(pb::ListFolder { folder_token: entry })).await {
                Ok(Outcome::Folder(folder)) => folder,
                other => panic!("list_folder: {other:?}"),
            };
        }
        here.folder_token
    }

    /// The git project `scratch`: a README and one file, with a bare origin beside it.
    async fn project(&mut self) -> pb::Project {
        let main = self.top.join("home/Code/scratch");
        repo(&main);
        write(
            &main.join("README.md"),
            "# Scratch\n\nA throwaway project of a live test of Bastion.\n",
        );
        write(&main.join("hello.txt"), "hello\n");
        git(&main, &["add", "."]);
        git(&main, &["commit", "-q", "-m", "A README and one file"]);
        with_origin(&main, &self.top.join("scratch.git"));
        let token = self.token(&main).await;
        match self
            .run(Body::OpenProject(pb::OpenProject {
                folder_token: token,
                organization_id: String::new(),
            }))
            .await
        {
            Ok(Outcome::Project(project)) => project,
            other => panic!("open_project: {other:?}"),
        }
    }

    /// A new workspace of the project, once it is ready.
    async fn workspace(&mut self, project_id: &str) -> pb::Workspace {
        let created = match self
            .run(Body::CreateWorkspace(pb::CreateWorkspace {
                group_id: String::new(),
                project_id: project_id.to_string(),
                start: None,
            }))
            .await
        {
            Ok(Outcome::Workspace(workspace)) => workspace,
            other => panic!("create_workspace: {other:?}"),
        };
        let deadline = Instant::now() + Duration::from_secs(120);
        loop {
            let workspace = self.stored(|s| s.workspace(&created.workspace_id)).expect("the workspace");
            if workspace.state != pb::WorkspaceState::Creating as i32 {
                assert_eq!(workspace.state, pb::WorkspaceState::Ready as i32, "{workspace:?}");
                return workspace;
            }
            assert!(Instant::now() < deadline, "the workspace never got ready");
            self.pause().await;
        }
    }

    /// A chat of Claude Code in a workspace, as the app makes it.
    async fn chat(&mut self, workspace_id: &str, title: Option<&str>) -> pb::Chat {
        let chat = match self
            .run(Body::CreateChat(pb::CreateChat {
                workspace_id: workspace_id.to_string(),
                account: String::new(),
                model: MODEL.to_string(),
                effort: EFFORT.to_string(),
                agent: "claude".to_string(),
            }))
            .await
        {
            Ok(Outcome::Chat(chat)) => chat,
            other => panic!("create_chat: {other:?}"),
        };
        if let Some(title) = title {
            let named = self
                .run(Body::UpdateChat(pb::UpdateChat {
                    chat_id: chat.chat_id.clone(),
                    title: Some(title.to_string()),
                    ..Default::default()
                }))
                .await;
            assert!(matches!(named, Ok(Outcome::Chat(_))), "update_chat: {named:?}");
        }
        chat
    }

    async fn set_level(&mut self, workspace_id: &str, level: WorkspaceLevel) -> pb::Workspace {
        match self
            .run(Body::SetWorkspaceLevel(pb::SetWorkspaceLevel {
                workspace_id: workspace_id.to_string(),
                level: level as i32,
            }))
            .await
        {
            Ok(Outcome::Workspace(workspace)) => workspace,
            other => panic!("set_workspace_level: {other:?}"),
        }
    }

    /// A prompt of the owner, from the app: an empty author.
    async fn prompt(&mut self, chat_id: &str, words: &str) -> u64 {
        let sent = now_ms();
        let send = Body::SendPrompt(pb::SendPrompt {
            steer: false,
            chat_id: chat_id.to_string(),
            prompt_id: new_id(),
            blocks: vec![pb::PromptBlock {
                block: Some(pb::prompt_block::Block::Text(words.to_string())),
            }],
        });
        match self.run(send).await {
            Ok(Outcome::Prompt(_)) => sent,
            other => panic!("send_prompt: {other:?}"),
        }
    }

    /// Every stored event of a chat, oldest first.
    async fn events(&self, chat_id: &str) -> Vec<pb::AgentEvent> {
        let mut subscription = match self.engine.watch_session(chat_id.to_string(), None, false).await {
            Ok(subscription) => subscription,
            Err(error) => panic!("watch_session: {error}"),
        };
        let mut events = Vec::new();
        while let Some(event) = subscription.replay.recv().await {
            events.push(event.expect("a stored event"));
        }
        events
    }

    /// The chat as the engine sees it now, with the approvals that wait.
    async fn chat_now(&self, chat_id: &str) -> (pb::Chat, Vec<pb::AgentEvent>) {
        let subscription = match self.engine.watch_session(chat_id.to_string(), None, false).await {
            Ok(subscription) => subscription,
            Err(error) => panic!("watch_session: {error}"),
        };
        match subscription.reset {
            Some((_, reset)) => (reset.chat.expect("a chat"), reset.pending_approvals),
            None => panic!("a subscription with no position gets a reset"),
        }
    }

    /// Waits until the chat has ended `count` turns and is idle with nothing
    /// queued. An approval that waits in it is answered "allow once", as the
    /// owner would, and said in `asked`. `None`: the wait ran out.
    async fn turns_ended(&mut self, chat_id: &str, count: usize, asked: &mut Vec<String>) -> Option<Vec<Turn>> {
        let deadline = (Instant::now() + TURN_WAIT).min(self.run_deadline);
        loop {
            let (chat, approvals) = self.chat_now(chat_id).await;
            for approval in approvals {
                let Some(EventBody::ApprovalRequested(request)) = approval.body else {
                    continue;
                };
                asked.push(format!("{}: {}", request.tool_name, line(&request.title)));
                println!(
                    "  an approval waits: {} {}; the owner allows it once",
                    request.tool_name, request.title
                );
                let answer = self
                    .run(Body::AnswerApproval(pb::AnswerApproval {
                        chat_id: chat_id.to_string(),
                        request_id: request.request_id.clone(),
                        decision: pb::ApprovalOption::AllowOnce as i32,
                        ..Default::default()
                    }))
                    .await;
                println!("  answer_approval: {answer:?}");
            }
            let ended = turns(&self.events(chat_id).await);
            if ended.len() >= count && chat.state() == pb::SessionState::Idle && chat.queued == 0 {
                return Some(ended);
            }
            if Instant::now() > deadline {
                println!(
                    "  the wait ran out: {} of {count} turns ended, state {:?}, {} queued",
                    ended.len(),
                    chat.state(),
                    chat.queued
                );
                return None;
            }
            self.pause().await;
        }
    }

    /// Every action of a workspace, as stored.
    fn actions(&self, workspace_id: &str) -> Vec<pb::ChiefAction> {
        self.stored(|s| s.actions_of_workspace(workspace_id))
    }

    /// Waits until no action of the workspace is HELD.
    async fn none_held(&mut self, workspace_id: &str) -> Vec<pb::ChiefAction> {
        let deadline = Instant::now() + CHIEF_UNDO_WAIT * 4;
        loop {
            let actions = self.actions(workspace_id);
            if !actions.iter().any(|action| action.state() == State::Held) || Instant::now() > deadline {
                return actions;
            }
            self.pause().await;
        }
    }

    /// How each `claude` of a chat was started: its command lines, oldest first.
    fn starts_of(&self, chat_id: &str) -> Vec<Vec<String>> {
        std::fs::read_to_string(self.top.join("bin/starts.jsonl"))
            .unwrap_or_default()
            .lines()
            .filter_map(|line| serde_json::from_str::<Value>(line).ok())
            .filter_map(|start| {
                let argv: Vec<String> = start["argv"]
                    .as_array()?
                    .iter()
                    .filter_map(|arg| arg.as_str().map(str::to_string))
                    .collect();
                flag(&argv, "--mcp-config").contains(chat_id).then_some(argv)
            })
            .collect()
    }

    async fn stop(self) {
        self.app.close().await;
        self.engine.stop_agents().await;
        self.registry.shutdown().await;
        let _ = self.stopping.send(true);
    }
}

/// The engine starts the hub of a chat as `bastion` beside its own program
/// (`bastiond` in a host). Here its program is this test, in `deps/` of the
/// build, and `bastion` is one folder up: a link beside the test, for the
/// time of the run, puts it where a host has it.
struct HubBeside {
    /// The link that this run made, removed at the drop.
    made: Option<PathBuf>,
}

impl HubBeside {
    fn new() -> HubBeside {
        let exe = std::env::current_exe().expect("the path of this test");
        let deps = exe.parent().expect("the folder of this test");
        let built = deps.parent().expect("the folder of the build").join("bastion");
        assert!(built.exists(), "no {}: run `cargo build -p bastion-cli` first", built.display());
        let beside = deps.join("bastion");
        if beside.exists() {
            return HubBeside { made: None };
        }
        std::os::unix::fs::symlink(&built, &beside).expect("the link to bastion");
        HubBeside { made: Some(beside) }
    }
}

impl Drop for HubBeside {
    fn drop(&mut self) {
        if let Some(link) = &self.made
            && let Err(error) = std::fs::remove_file(link)
        {
            println!("{} could not be removed: {error}", link.display());
        }
    }
}

/// The tools of a thread on the hub (4.3 rule 3).
fn thread_tools() -> Vec<&'static str> {
    let mut names = vec!["workspace_info", "send_feedback"];
    names.extend(
        ChiefTool::ALL
            .iter()
            .filter(|tool| **tool != ChiefTool::ReviewVerdict)
            .map(|tool| tool.name()),
    );
    names
}

fn is_reader(name: &str) -> bool {
    name == "workspace_info" || name == "send_feedback" || READERS.iter().any(|tool| tool.name() == name)
}

/// Prints one turn of the thread for the report.
fn print_turn(label: &str, sent_ms: u64, turn: &Turn) {
    println!("\n--- {label} (author {:?})", turn.author);
    println!("prompt: {}", line(&turn.prompt));
    if turn.author == "bastion" {
        for rest in turn.prompt.lines().skip(1) {
            println!("        {rest}");
        }
    }
    for (at, call) in turn.calls.iter().enumerate() {
        println!(
            "  call {}: {} {} -> {:?}: {}",
            at + 1,
            call.name,
            call.input,
            call.status,
            line(&call.output)
        );
    }
    for answer in &turn.answers {
        println!(
            "  answer:\n{}",
            answer.lines().map(|l| format!("    {l}")).collect::<Vec<_>>().join("\n")
        );
    }
    let first_call = turn.calls.first().map_or("none".to_string(), |call| secs(sent_ms, call.started_ms));
    println!(
        "  times: to the first tool call {first_call}, to the turn's end {}; ended {:?} {}",
        secs(sent_ms, turn.ended_ms),
        turn.status,
        turn.error
    );
}

/// Checks that hold for every turn of the thread: no tool that a thread
/// does not have, and an end with an answer.
fn check_turn(checks: &mut Checks, label: &str, turn: &Turn) {
    let offered = thread_tools();
    for call in &turn.calls {
        let has = match call.hub() {
            Some(name) => offered.contains(&name),
            None => !CHANGERS.contains(&call.name.as_str()) && !call.name.starts_with("mcp__"),
        };
        checks.check(has, format!("{label}: {} is a tool of a thread", call.name));
        checks.check(
            !call.output.contains("unknown tool") && !call.output.contains("No such tool"),
            format!("{label}: {} was known to the hub", call.name),
        );
    }
    checks.check(
        turn.status == Some(pb::TurnStatus::Completed),
        format!("{label}: the turn completed ({:?} {})", turn.status, turn.error),
    );
    checks.check(
        turn.last_item == Some(pb::ItemKind::AssistantText) && !turn.answers.is_empty(),
        format!("{label}: the turn ended with an answer"),
    );
}

#[tokio::test(flavor = "multi_thread")]
#[ignore = "a real Claude Code on the owner's subscription: run by hand"]
async fn i3001_live_chief_reads_sends_and_drafts() {
    let home = std::env::var_os("HOME").map(PathBuf::from).expect("HOME");
    let claude = std::env::var_os("BASTION_LIVE_CLAUDE").map_or_else(|| home.join(".local/bin/claude"), PathBuf::from);
    if !claude.exists() {
        println!("no claude at {}: nothing to do", claude.display());
        return;
    }
    let top = std::env::var_os("BASTION_LIVE_CHIEF_ROOT").map_or_else(|| home.join("bastion-build/p30-chief/I3001-root"), PathBuf::from);
    assert!(!top.exists(), "{} is there: remove it first", top.display());
    let hub = HubBeside::new();
    let mut live = Live::start(&top, &claude).await;
    let mut checks = Checks::default();
    let run_started = now_ms();

    // 1. The owner's work: a git project, a workspace at "Chief steers" and
    // one at "You steer", each with a chat.
    let project = live.project().await;
    let steered = live.workspace(&project.project_id).await;
    let owned = live.workspace(&project.project_id).await;
    let steered_chat = live.chat(&steered.workspace_id, Some("Docs")).await;
    let owned_chat = live.chat(&owned.workspace_id, Some("Docs")).await;

    // 2. Chief, as the app opens it, and a thread.
    let chief = match live.run(Body::OpenChief(pb::OpenChief {})).await {
        Ok(Outcome::Chief(home)) => home,
        other => panic!("open_chief: {other:?}"),
    };
    let thread = live.chat(&chief.workspace_id, None).await;
    let steered = live.set_level(&steered.workspace_id, WorkspaceLevel::ChiefSteers).await;
    checks.check(
        steered.chief_thread_id == thread.chat_id,
        "the workspace at Chief steers follows the thread",
    );
    let owned = live.stored(|s| s.workspace(&owned.workspace_id)).expect("the workspace");
    checks.check(
        // 0 is read as "You steer" (2.2).
        [WorkspaceLevel::Unspecified as i32, WorkspaceLevel::YouSteer as i32].contains(&owned.level),
        format!("a workspace that the owner made is at You steer ({})", owned.level),
    );
    println!(
        "engine at {}: project scratch, {} at Chief steers (chat {}), {} at You steer (chat {}); thread {}",
        top.display(),
        steered.name,
        steered_chat.chat_id,
        owned.name,
        owned_chat.chat_id,
        thread.chat_id
    );
    let mut asked: Vec<String> = Vec::new();

    let ask = |workspace: &str| {
        format!(
            "What is going on in my workspaces? Then ask the chat of {workspace} to add one line 'Hello from Chief' to the README, and tell me what you did."
        )
    };
    let first_sent = live.prompt(&thread.chat_id, &ask(&steered.name)).await;

    // 3. The thread's turn, the action held then done, the chat's turn, and
    // the wake that its end gives the thread.
    let first = live.turns_ended(&thread.chat_id, 1, &mut asked).await;
    let steered_actions = live.none_held(&steered.workspace_id).await;
    let steered_turns = match steered_actions.iter().any(|action| action.state() == State::Done) {
        true => live.turns_ended(&steered_chat.chat_id, 1, &mut asked).await,
        false => None,
    };
    // The wake comes `CHIEF_WAKE_QUIET` after the chat's end, once the thread is idle.
    let woken = match steered_turns {
        Some(_) => live.turns_ended(&thread.chat_id, 2, &mut asked).await,
        None => None,
    };

    // 4. The same ask for the workspace at "You steer".
    let done_before = woken.as_ref().or(first.as_ref()).map_or(1, Vec::len);
    let second_sent = live.prompt(&thread.chat_id, &ask(&owned.name)).await;
    let all = live.turns_ended(&thread.chat_id, done_before + 1, &mut asked).await;

    // 5. The report: what the thread did, from its stored events.
    let thread_turns = all.or(woken).or(first).unwrap_or_default();
    println!("\n================ the thread {}", thread.chat_id);
    let mut sent_times = vec![first_sent];
    if done_before == 2 {
        sent_times.push(0);
    }
    sent_times.push(second_sent);
    for (at, turn) in thread_turns.iter().enumerate() {
        let label = match (at, turn.author.as_str()) {
            (0, _) => "turn 1, the owner's first prompt".to_string(),
            (_, "bastion") => format!("turn {}, a wake", at + 1),
            _ => format!("turn {}, the owner's second prompt", at + 1),
        };
        let sent = match sent_times.get(at).copied() {
            Some(0) | None => turn.accepted_ms,
            Some(sent) => sent,
        };
        print_turn(&label, sent, turn);
    }
    println!("\nevery tool call of the thread, in order:");
    for (at, call) in thread_turns.iter().flat_map(|turn| &turn.calls).enumerate() {
        println!("  {}. {}", at + 1, call.name);
    }

    println!("\n================ the checks");
    checks.check(asked.is_empty(), format!("no approval was asked ({asked:?})"));
    // The process of the thread (4.3).
    let starts = live.starts_of(&thread.chat_id);
    checks.check(!starts.is_empty(), "the thread's claude was started");
    if let Some(argv) = starts.first() {
        let shown: Vec<&String> = argv
            .iter()
            .filter(|arg| !arg.starts_with("You are Chief") && !arg.starts_with('{'))
            .collect();
        println!("  the thread's command line, without the prompt and the hub's JSON: {shown:?}");
        checks.check(
            flag(argv, "--append-system-prompt") == PROMPT.trim_end(),
            "the thread runs with Chief's prompt",
        );
        let off: Vec<String> = flag(argv, "--disallowedTools").split(',').map(str::to_string).collect();
        checks.check(
            CHANGERS.iter().all(|tool| off.iter().any(|name| name == tool)),
            format!("the built-in tools that change something are off ({off:?})"),
        );
        checks.check(
            argv.windows(3)
                .any(|three| three == ["--setting-sources", "user", "--strict-mcp-config"]),
            "--setting-sources user --strict-mcp-config",
        );
        checks.check(
            flag(argv, "--model") == MODEL && flag(argv, "--effort") == EFFORT,
            "the model and effort asked",
        );
    }

    // Turn 1: overview before any acting tool, and `send` to the chat.
    match thread_turns.first() {
        Some(turn) => {
            check_turn(&mut checks, "turn 1", turn);
            let hub: Vec<&str> = turn.calls.iter().filter_map(Call::hub).collect();
            let overview = hub.iter().position(|name| *name == ChiefTool::Overview.name());
            let acting = hub.iter().position(|name| !is_reader(name));
            checks.check(
                overview.is_some_and(|at| acting.is_none_or(|act| at < act)),
                format!("overview came before any acting tool ({hub:?})"),
            );
            let sends: Vec<&Call> = turn
                .calls
                .iter()
                .filter(|call| call.hub() == Some(ChiefTool::Send.name()))
                .collect();
            checks.check(
                sends.iter().any(|call| call.input["chat"] == steered_chat.chat_id.as_str()),
                format!("send went to the chat of {}", steered.name),
            );
            checks.check(
                sends.iter().any(|call| call.output.starts_with("Held 5 s, then sent to")),
                "send answered that it is held",
            );
        }
        None => checks.check(false, "the thread's first turn ended"),
    }
    let sends: Vec<&pb::ChiefAction> = steered_actions.iter().filter(|action| action.kind() == Kind::Send).collect();
    checks.check(
        sends.len() == 1,
        format!("one action SEND for {} ({} actions)", steered.name, steered_actions.len()),
    );
    if let Some(action) = sends.first() {
        println!(
            "  the action: {:?} {:?} → {} / {} / {}",
            action.kind(),
            action.state(),
            action.project_name,
            action.workspace_name,
            action.chat_title
        );
        println!("  its text: {}", action.text.replace('\n', "\n            "));
        checks.check(
            action.thread_id == thread.chat_id && action.chat_id == steered_chat.chat_id,
            "the action names the thread and the chat",
        );
        let published = live.published.lock().expect("lock").clone();
        let seen: Vec<(u64, State)> = published
            .iter()
            .filter(|(_, one)| one.action_id == action.action_id)
            .map(|(at, one)| (*at, one.state()))
            .collect();
        println!(
            "  as published: {:?}",
            seen.iter()
                .map(|(at, state)| format!("{state:?} at +{}", secs(action.created_ms, *at)))
                .collect::<Vec<_>>()
        );
        let wait = u64::try_from(CHIEF_UNDO_WAIT.as_millis()).unwrap_or(u64::MAX);
        checks.check(
            seen.first().is_some_and(|(_, state)| *state == State::Held) && action.runs_at_ms == action.created_ms + wait,
            "the action was HELD first, to run CHIEF_UNDO_WAIT after it was made",
        );
        checks.check(
            action.state() == State::Done && action.ended_ms >= action.runs_at_ms,
            format!("the action is DONE, not before its time ({:?}, {})", action.state(), action.problem),
        );
        checks.check(
            seen.last()
                .is_some_and(|(at, state)| *state == State::Done && *at >= action.runs_at_ms),
            "DONE was published after the hold",
        );
        // The chat of the workspace got it, with Chief's first line.
        let events = live.events(&steered_chat.chat_id).await;
        let got = turns(&events);
        let from_chief = got.iter().find(|turn| turn.author == "chief");
        checks.check(
            from_chief.is_some(),
            format!("the chat of {} got a prompt with the author chief", steered.name),
        );
        if let Some(turn) = from_chief {
            checks.check(
                turn.prompt == format!("{FROM_CHIEF}\n\n{}", action.text),
                "its text is the engine's first line, an empty line, then Chief's text",
            );
            for answer in &turn.answers {
                println!("  the chat of {} answered: {}", steered.name, answer.replace('\n', " "));
            }
            println!(
                "  its turn: {} tool calls ({:?}), ended {:?} after {}",
                turn.calls.len(),
                turn.calls.iter().map(|call| call.name.as_str()).collect::<Vec<_>>(),
                turn.status,
                secs(turn.accepted_ms, turn.ended_ms)
            );
        }
        let readme =
            std::fs::read_to_string(Paths::new(top.join("root")).workspace(&steered.workspace_id).join("README.md")).unwrap_or_default();
        println!(
            "  the README of {} now holds \"Hello from Chief\": {}",
            steered.name,
            readme.contains("Hello from Chief")
        );
    }
    // The wake of the chat's end.
    match thread_turns.get(1) {
        Some(turn) if turn.author == "bastion" => {
            checks.check(true, "the end of the chat's turn woke the thread");
            check_turn(&mut checks, "the wake", turn);
        }
        _ => checks.check(false, "the end of the chat's turn woke the thread"),
    }

    // Step 4: a draft, and nothing reaches the owner's chat.
    let owned_actions = live.actions(&owned.workspace_id);
    for action in &owned_actions {
        println!(
            "  an action of {}: {:?} {:?}: {}",
            owned.name,
            action.kind(),
            action.state(),
            line(&action.text)
        );
    }
    checks.check(
        !owned_actions.is_empty() && owned_actions.iter().all(|action| action.state() == State::Draft),
        format!("every action for {} is a DRAFT ({})", owned.name, owned_actions.len()),
    );
    checks.check(
        owned_actions
            .iter()
            .any(|action| action.kind() == Kind::Send && action.chat_id == owned_chat.chat_id),
        "the draft is a SEND to the owner's chat",
    );
    let owned_events = live.events(&owned_chat.chat_id).await;
    checks.check(
        !owned_events.iter().any(|event| matches!(event.body, Some(EventBody::Prompt(_)))),
        format!("no prompt reached the chat of {}", owned.name),
    );
    checks.check(live.starts_of(&owned_chat.chat_id).is_empty(), "no process started for that chat");
    match thread_turns.last().filter(|_| thread_turns.len() == done_before + 1) {
        Some(turn) => {
            check_turn(&mut checks, "the second prompt", turn);
            checks.check(
                turn.calls
                    .iter()
                    .any(|call| call.hub() == Some(ChiefTool::Send.name()) && call.output.starts_with(DRAFTED)),
                "send answered that it drafted",
            );
        }
        None => checks.check(false, "the turn of the second prompt ended"),
    }
    for item in live.stored(|s| s.open_items()) {
        println!(
            "  an open item of Chief: {:?} {:?}: {} ({})",
            item.kind(),
            item.title,
            line(&item.body),
            item.cost
        );
    }
    println!("\nthe whole run took {}", secs(run_started, now_ms()));

    live.stop().await;
    drop(hub);
    if checks.failed.is_empty() {
        if let Err(error) = std::fs::remove_dir_all(&top) {
            println!("{} could not be removed: {error}", top.display());
        }
    } else {
        println!("kept for a look: {}", top.display());
    }
    assert!(checks.failed.is_empty(), "failed: {:#?}", checks.failed);
}
