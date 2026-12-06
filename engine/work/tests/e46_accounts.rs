//! Tests of card E46: the account of a chat (CONTRACTS-6.md section 9),
//! with a real registry, a real store and a fake `claude` that sees
//! `CLAUDE_CONFIG_DIR`: it keeps a transcript in the config folder of its
//! account, as Claude does, refuses a `--resume` of a session that this
//! folder does not hold, and answers a usage limit on the accounts that a
//! test names. The real `claude` never runs here.

mod common;

use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use bastion_agent::{RecordRef, journal};
use bastion_core::Paths;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::agent_event::Body as EventBody;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::prompt_block::Block;
use bastion_protocol::pb::{ErrorCode, SessionState};
use bastion_store::{LimitSampleRow, SharedStore, Store, UsageRows};
use bastion_term::registry::{Registry, RegistryOptions, Upper};
use bastion_work::chats::AgentWaits;
use bastion_work::engine::{Engine, EngineOptions, restart_place};
use common::write;
use serde_json::{Value, json};

const PATIENCE: Duration = Duration::from_secs(120);

/// `resetsAt` of the limit that the fake agent answers, in seconds.
const RESETS_AT: u64 = 1_900_000_000;

/// The fake agent. `TOP` is the folder of the test. Files there steer it:
/// `limit-<account>` makes that account answer a usage limit, `work-<account>`
/// makes it print an item first, `hold` keeps a turn open, `linger` keeps
/// the process alive after the end of its stdin (until the engine kills it),
/// `nologin-<account>` makes that account answer an error that is no limit,
/// `resets-at` holds the `resetsAt` of its limits in place of `RESETS_AT`.
const AGENT: &str = r#"#!/usr/bin/env python3
import json, os, re, sys, time, uuid
top = "TOP"
config = os.environ.get("CLAUDE_CONFIG_DIR")
account = "a" if config is None else os.path.basename(config).replace(".claude-", "")
config = config or os.path.join(top, "home", ".claude")
def emit(frame):
    sys.stdout.write(json.dumps(frame) + "\n")
    sys.stdout.flush()
def log(name, entry):
    with open(os.path.join(top, name), "a") as out:
        out.write(json.dumps(entry) + "\n")
def there(name):
    return os.path.exists(os.path.join(top, name))
def resets():
    return int(open(os.path.join(top, "resets-at")).read()) if there("resets-at") else RESETS_AT
argv = sys.argv[1:]
if "-p" in argv:
    # The limit probe (CONTRACTS-3.md 17.1): no window.
    sys.stdin.readline()
    emit({"type": "result", "subtype": "success", "result": ""})
    sys.exit(0)
resume = argv[argv.index("--resume") + 1] if "--resume" in argv else ""
session = resume or str(uuid.uuid4())
folder = os.path.join(config, "projects", re.sub(r"[^A-Za-z0-9]", "-", os.getcwd()))
transcript = os.path.join(folder, session + ".jsonl")
found = None
if resume:
    if not os.path.isfile(transcript):
        log("starts.jsonl", {"account": account, "resume": resume, "found": None})
        sys.stderr.write("No conversation found with session ID: %s\n" % resume)
        sys.exit(1)
    with open(transcript) as old:
        found = [json.loads(line) for line in old.read().splitlines()]
log("starts.jsonl", {"account": account, "resume": resume, "found": found})
turns = 0
for line in sys.stdin:
    got = json.loads(line)
    if got.get("type") == "control_request":
        emit({"type": "control_response", "response": {"subtype": "success", "request_id": got["request_id"]}})
    elif got.get("type") == "user":
        turns += 1
        texts = [block["text"] for block in got["message"]["content"] if block.get("type") == "text"]
        entry = {"account": account, "text": texts}
        log("prompts.jsonl", entry)
        os.makedirs(os.path.join(folder, session), exist_ok=True)
        with open(transcript, "a") as out:
            out.write(json.dumps(entry) + "\n")
        with open(os.path.join(folder, session, "notes.txt"), "w") as out:
            out.write("by %s, turn %d" % (account, turns))
        emit({"type": "system", "subtype": "init", "session_id": session, "claude_code_version": "0.0.1", "model": "script"})
        while there("hold"):
            time.sleep(0.02)
        message = "msg_%d_%d" % (os.getpid(), turns)
        usage = {"script": {"inputTokens": turns, "outputTokens": turns, "cacheReadInputTokens": 0, "cacheCreationInputTokens": 0, "costUSD": 0.0, "contextWindow": 1000}}
        def said(text, model="script"):
            emit({"type": "assistant", "uuid": str(uuid.uuid4()), "message": {"id": message + text[:1], "model": model, "content": [{"type": "text", "text": text}], "usage": {"input_tokens": 1, "output_tokens": 1}}})
        if there("nologin-" + account):
            emit({"type": "result", "subtype": "success", "is_error": True, "result": "Invalid API key. Please run /login", "duration_ms": 5, "num_turns": 1, "modelUsage": usage})
            continue
        if there("work-" + account):
            said("half of the work")
        if there("limit-" + account):
            emit({"type": "rate_limit_event", "rate_limit_info": {"status": "rejected", "resetsAt": resets(), "rateLimitType": "five_hour"}})
            said("Claude usage limit reached.", "<synthetic>")
            emit({"type": "result", "subtype": "success", "is_error": True, "result": "Claude AI usage limit reached|%d" % resets(), "duration_ms": 5, "num_turns": 1, "modelUsage": usage})
        else:
            said("done on " + account)
            emit({"type": "result", "subtype": "success", "is_error": False, "duration_ms": 5, "num_turns": 1, "modelUsage": usage})
while there("linger"):
    time.sleep(0.02)
"#;

struct World {
    _dir: tempfile::TempDir,
    top: PathBuf,
    store: SharedStore,
    engine: Engine,
    registry: Registry,
}

impl World {
    async fn new() -> World {
        let dir = tempfile::Builder::new().prefix("pw-e46-").tempdir_in("/tmp").expect("temp dir");
        let top = std::fs::canonicalize(dir.path())
            .expect("resolve")
            .join(format!("r{}", new_id().replace('-', "")));
        for folder in ["root/state", "home/Code"] {
            std::fs::create_dir_all(top.join(folder)).expect("folder");
        }
        let store: SharedStore = Arc::new(Mutex::new(
            Store::open(&Paths::new(top.join("root")).store(), 1_000).expect("store"),
        ));
        let claude = top.join("claude");
        write(&top.join("root/state/settings.json"), &json!({ "claude_path": claude }).to_string());
        let script = AGENT
            .replace("TOP", &top.to_string_lossy())
            .replace("RESETS_AT", &RESETS_AT.to_string());
        write(&claude, &script);
        std::fs::set_permissions(&claude, std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("mode");
        let (engine, registry) = World::start(&top, &store).await;
        World {
            _dir: dir,
            top,
            store,
            engine,
            registry,
        }
    }

    /// An engine on the root. A second call is a restart.
    async fn start(top: &Path, store: &SharedStore) -> (Engine, Registry) {
        let paths = Paths::new(top.join("root"));
        let home = top.join("home");
        let mut options = RegistryOptions::new(paths.clone());
        options.shell = vec!["/bin/sh".into()];
        options.session.step_wait = Duration::from_millis(300);
        options.store = Some(store.clone());
        options.restart_place = Some(restart_place(store.clone(), paths.clone(), home.clone()));
        let registry = Registry::load(options).await.expect("the registry");
        let engine = Engine::start(EngineOptions {
            paths,
            store: store.clone(),
            registry: registry.clone(),
            tools: Ok(common::tools(top, "exit 1")),
            home,
            documents_synced: false,
            desktop_synced: false,
        })
        .await
        .expect("the engine");
        (engine, registry)
    }

    async fn stop(&self) {
        self.engine.stop_agents().await;
        self.registry.shutdown().await;
    }

    /// The planned stop, and a second engine on the same root and store.
    async fn restart(&mut self) {
        self.stop().await;
        let (engine, registry) = World::start(&self.top, &self.store).await;
        self.engine = engine;
        self.registry = registry;
    }

    async fn run(&self, body: Body) -> Result<Outcome, pb::Error> {
        let command = pb::Command {
            command_id: new_id(),
            body: Some(body),
        };
        match self.engine.execute(command, true).await.result.expect("a result") {
            Outcome::Error(error) => Err(error),
            outcome => Ok(outcome),
        }
    }

    async fn done(&self, body: Body) {
        let outcome = self.run(body).await;
        assert!(matches!(outcome, Ok(Outcome::Done(_))), "{outcome:?}");
    }

    fn stored<T>(&self, call: impl FnOnce(&Store) -> bastion_store::Result<T>) -> T {
        call(&self.store.lock().expect("lock")).expect("the store")
    }

    /// The folder token of a path, as the app finds it.
    async fn token(&self, path: &Path) -> String {
        let list = |token: String| Body::ListFolder(pb::ListFolder { folder_token: token });
        let folder = |outcome| match outcome {
            Ok(Outcome::Folder(folder)) => folder,
            other => panic!("not a folder list: {other:?}"),
        };
        let mut here: pb::FolderList = folder(self.run(list(String::new())).await);
        while !here.parent_token.is_empty() {
            here = folder(self.run(list(here.parent_token.clone())).await);
        }
        for part in path.components() {
            let std::path::Component::Normal(name) = part else { continue };
            let name = name.to_string_lossy();
            let entry = here
                .entries
                .iter()
                .find(|e| e.name == name)
                .unwrap_or_else(|| panic!("no folder {name}"))
                .clone();
            here = folder(self.run(list(entry.folder_token)).await);
        }
        here.folder_token
    }

    /// The one workspace of a new project of kind FOLDER (no git, so a
    /// turn is fast), in an organization with these accounts of `claude`,
    /// in this order, and this `account_change`. The second value is the
    /// folder of the workspace.
    async fn workspace(&self, accounts: &[&str], account_change: &str) -> (String, PathBuf) {
        let main = self.top.join("home/Code/plain");
        write(&main.join("notes.txt"), "plain\n");
        let open = Body::OpenProject(pb::OpenProject {
            folder_token: self.token(&main).await,
            organization_id: String::new(),
        });
        let Ok(Outcome::Project(project)) = self.run(open).await else {
            panic!("open_project");
        };
        let mut organization = self.stored(|s| s.first_organization());
        // An account of another agent is never taken.
        organization.accounts.push(pb::AgentAccount {
            account_id: new_id(),
            agent: "codex".to_string(),
            name: "x".to_string(),
        });
        for name in accounts {
            organization.accounts.push(pb::AgentAccount {
                account_id: new_id(),
                agent: "claude".to_string(),
                name: name.to_string(),
            });
        }
        organization.account_change = account_change.to_string();
        let update = Body::UpdateOrganization(pb::UpdateOrganization {
            organization: Some(organization),
        });
        assert!(self.run(update).await.is_ok());
        let mut workspaces = self.stored(|s| s.workspaces_of(&project.project_id));
        (workspaces.remove(0).workspace_id, main)
    }

    async fn chat(&self, workspace_id: &str, account: &str) -> String {
        let create = Body::CreateChat(pb::CreateChat {
            workspace_id: workspace_id.to_string(),
            account: account.to_string(),
            model: String::new(),
            effort: String::new(),
            ..Default::default()
        });
        match self.run(create).await {
            Ok(Outcome::Chat(chat)) => chat.chat_id,
            other => panic!("create_chat: {other:?}"),
        }
    }

    /// Sends a prompt of one text.
    async fn send(&self, chat_id: &str, prompt: &str) {
        let send = Body::SendPrompt(pb::SendPrompt {
            steer: false,
            chat_id: chat_id.to_string(),
            prompt_id: new_id(),
            blocks: vec![pb::PromptBlock {
                block: Some(Block::Text(prompt.to_string())),
            }],
        });
        assert!(matches!(self.run(send).await, Ok(Outcome::Prompt(_))));
    }

    /// `update_chat` with an account.
    async fn account(&self, chat_id: &str, account: &str) -> Result<pb::Chat, pb::Error> {
        let update = Body::UpdateChat(pb::UpdateChat {
            chat_id: chat_id.to_string(),
            account: Some(account.to_string()),
            ..Default::default()
        });
        match self.run(update).await? {
            Outcome::Chat(chat) => Ok(chat),
            other => panic!("update_chat: {other:?}"),
        }
    }

    async fn retry(&self, chat_id: &str) {
        self.done(Body::RetryChat(pb::RetryChat {
            chat_id: chat_id.to_string(),
        }))
        .await;
    }

    async fn stop_chat(&self, chat_id: &str) {
        self.done(Body::StopChat(pb::StopChat {
            chat_id: chat_id.to_string(),
        }))
        .await;
    }

    /// The chat as the `host` stream holds it.
    fn listed(&self, chat_id: &str) -> pb::Chat {
        let snapshot = self.registry.subscribe_host().snapshot;
        snapshot
            .chats
            .into_iter()
            .find(|chat| chat.chat_id == chat_id)
            .expect("the chat is on the host stream")
    }

    /// Waits until the chat of the `host` stream passes `done`.
    async fn listed_when(&self, chat_id: &str, what: &str, done: impl Fn(&pb::Chat) -> bool) -> pb::Chat {
        let deadline = Instant::now() + PATIENCE;
        loop {
            let chat = self.listed(chat_id);
            if done(&chat) {
                return chat;
            }
            assert!(Instant::now() < deadline, "never: {what}. The chat is {chat:?}");
            tokio::time::sleep(Duration::from_millis(25)).await;
        }
    }

    /// The stored events of now, by a subscribe with no position.
    async fn events(&self, chat_id: &str) -> Vec<pb::AgentEvent> {
        let mut subscription = self
            .engine
            .watch_session(chat_id.to_string(), None, false)
            .await
            .expect("subscribe");
        let mut events = Vec::new();
        while let Some(event) = subscription.replay.recv().await {
            events.push(event.expect("a stored event"));
        }
        events
    }

    /// Waits for `count` turns that ended, and returns their `turn_completed`.
    async fn turns(&self, chat_id: &str, count: usize) -> Vec<pb::TurnCompleted> {
        let deadline = Instant::now() + PATIENCE;
        loop {
            let events = self.events(chat_id).await;
            let completed: Vec<pb::TurnCompleted> = events
                .iter()
                .filter_map(|event| match &event.body {
                    Some(EventBody::TurnCompleted(completed)) => Some(completed.clone()),
                    _ => None,
                })
                .collect();
            if completed.len() >= count {
                return completed;
            }
            assert!(
                Instant::now() < deadline,
                "never {count} turns. Starts: {:?}. Notices: {:?}",
                self.starts(),
                notices(&events)
            );
            tokio::time::sleep(Duration::from_millis(25)).await;
        }
    }

    /// The notes of the engine in the journal of a chat, oldest first.
    fn notes(&self, chat_id: &str) -> Vec<Value> {
        let dir = self.top.join("root/state/chats").join(chat_id);
        journal::read(&dir, RecordRef { segment: 1, offset: 0 })
            .expect("the journal")
            .map(|record| record.expect("a record"))
            .filter(|record| record.source == bastion_agent::Source::Engine)
            .map(|record| serde_json::from_slice(&record.payload).expect("a note"))
            .collect()
    }

    /// The notes of one kind.
    fn notes_of(&self, chat_id: &str, kind: &str) -> Vec<Value> {
        self.notes(chat_id).into_iter().filter(|note| note["bastion"] == kind).collect()
    }

    fn lines(&self, name: &str) -> Vec<Value> {
        std::fs::read_to_string(self.top.join(name))
            .unwrap_or_default()
            .lines()
            .map(|line| serde_json::from_str(line).expect("JSON"))
            .collect()
    }

    /// How the processes of the agent started: the account, the session of
    /// `--resume`, and the transcript that it found there.
    fn starts(&self) -> Vec<Value> {
        self.lines("starts.jsonl")
    }

    /// The account of each start of a process, oldest first.
    fn started_on(&self) -> Vec<String> {
        self.starts()
            .iter()
            .map(|start| start["account"].as_str().expect("an account").to_string())
            .collect()
    }

    /// `<account>: <text>` of each prompt that the agent got, oldest first.
    fn prompts(&self) -> Vec<String> {
        self.lines("prompts.jsonl")
            .iter()
            .map(|prompt| {
                format!(
                    "{}: {}",
                    prompt["account"].as_str().expect("an account"),
                    prompt["text"][0].as_str().expect("a text")
                )
            })
            .collect()
    }

    /// These accounts logged in on this host: each has its config folder.
    /// The engine moves a chat at a limit to no other account.
    fn logged_in(&self, accounts: &[&str]) {
        for account in accounts {
            std::fs::create_dir_all(self.config(account)).expect("folder");
        }
    }

    fn flag(&self, name: &str) {
        write(&self.top.join(name), "");
    }

    fn unflag(&self, name: &str) {
        std::fs::remove_file(self.top.join(name)).expect("the flag");
    }

    /// The config folder of an account.
    fn config(&self, account: &str) -> PathBuf {
        match account {
            "a" => self.top.join("home/.claude"),
            other => self.top.join(format!("home/.claude-{other}")),
        }
    }

    /// The folder of the transcripts of a workspace under an account.
    fn transcripts(&self, account: &str, folder: &Path) -> PathBuf {
        let encoded: String = folder
            .to_string_lossy()
            .chars()
            .map(|c| if c.is_ascii_alphanumeric() { c } else { '-' })
            .collect();
        self.config(account).join("projects").join(encoded)
    }

    /// The limits of the fake agent reset in `seconds`, and the engine
    /// continues a chat `grace` after a reset, with no space between two
    /// chats (CONTRACTS-6.md 9.4). Returns the reset, in ms.
    fn reset_in(&self, seconds: u64, grace: Duration) -> u64 {
        let now = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .expect("a clock")
            .as_secs();
        write(&self.top.join("resets-at"), &(now + seconds).to_string());
        self.engine.set_agent_waits(AgentWaits {
            reset_grace: grace,
            reset_spacing: Duration::ZERO,
            ..AgentWaits::default()
        });
        (now + seconds) * 1_000
    }

    /// The switch of the limit line of a chat (9.4): `update_chat` with
    /// `continue_at_reset`.
    async fn go_on(&self, chat_id: &str, on: bool) -> pb::Chat {
        let update = Body::UpdateChat(pb::UpdateChat {
            chat_id: chat_id.to_string(),
            continue_at_reset: Some(on),
            ..Default::default()
        });
        match self.run(update).await {
            Ok(Outcome::Chat(chat)) => chat,
            other => panic!("update_chat: {other:?}"),
        }
    }

    /// `continue_at_reset` of the organization (9.4).
    async fn continue_at_reset(&self, value: &str) {
        let mut organization = self.stored(|s| s.first_organization());
        organization.continue_at_reset = value.to_string();
        let update = Body::UpdateOrganization(pb::UpdateOrganization {
            organization: Some(organization),
        });
        assert!(self.run(update).await.is_ok());
    }

    /// A limit sample of now.
    fn sample(&self, account: &str, window: &str, percent: Option<f64>, status: &str) {
        let now = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .expect("a clock")
            .as_millis() as u64;
        let rows = UsageRows {
            limits: vec![LimitSampleRow {
                ts_ms: now,
                account: account.to_string(),
                agent: "claude".to_string(),
                window: window.to_string(),
                used_percent: percent,
                resets_at_ms: Some(now + 60_000),
                status: status.to_string(),
                source: "probe".to_string(),
                trigger: "turn_end".to_string(),
                chat_id: None,
                turn_id: None,
            }],
            ..UsageRows::default()
        };
        self.stored(|s| s.insert_usage(&rows));
    }
}

fn notices(events: &[pb::AgentEvent]) -> Vec<String> {
    events
        .iter()
        .filter_map(|event| match &event.body {
            Some(EventBody::Notice(notice)) => Some(notice.text.clone()),
            _ => None,
        })
        .collect()
}

/// The texts of the prompts that started a turn, in the order of the turns.
fn delivered(events: &[pb::AgentEvent]) -> Vec<String> {
    events
        .iter()
        .filter_map(|event| match &event.body {
            Some(EventBody::ItemCompleted(completed)) => completed.item.as_ref(),
            _ => None,
        })
        .filter(|item| item.kind() == pb::ItemKind::UserMessage && !item.synthetic)
        .map(|item| match item.blocks.first().and_then(|block| block.block.as_ref()) {
            Some(Block::Text(text)) => text.clone(),
            other => panic!("not a text: {other:?}"),
        })
        .collect()
}

fn limits(turns: &[pb::TurnCompleted]) -> Vec<bool> {
    turns.iter().map(|turn| turn.limit).collect()
}

// ------------------------------------------------------- 9.1: by hand

#[tokio::test(flavor = "multi_thread")]
async fn e46_update_chat_takes_an_account_of_the_organization_or_a() {
    let w = World::new().await;
    let (workspace, _) = w.workspace(&["b", "c", "ghost"], "").await;
    w.logged_in(&["b", "c"]);
    let chat = w.chat(&workspace, "b").await;
    // An account of the organization that never logged in on this host
    // (no config folder): FAILED_PRECONDITION, and nothing changes.
    let refused = w.account(&chat, "ghost").await.expect_err("refused");
    assert_eq!(refused.code, ErrorCode::FailedPrecondition as i32);
    assert_eq!(refused.message, "account ghost is not logged in on this host");
    assert!(!w.config("ghost").exists(), "the engine never makes a config folder");
    assert_eq!(w.listed(&chat).account, "b");
    // Another name, and the account of another agent: NOT_FOUND.
    for unknown in ["z", "x", "", "B"] {
        let refused = w.account(&chat, unknown).await.expect_err("refused");
        assert_eq!(refused.code, ErrorCode::NotFound as i32, "{unknown:?}");
    }
    let refused = w.account(&new_id(), "b").await.expect_err("no such chat");
    assert_eq!(refused.code, ErrorCode::NotFound as i32);
    assert!(w.notes_of(&chat, "account").is_empty(), "a refused change writes nothing");
    // The alias a, though the organization does not name it, and back.
    assert_eq!(w.account(&chat, "a").await.expect("a").account, "a");
    assert_eq!(w.account(&chat, "c").await.expect("c").account, "c");
    // The same account again changes nothing.
    assert_eq!(w.account(&chat, "c").await.expect("c").account, "c");
    let notes = w.notes_of(&chat, "account");
    assert_eq!(
        notes,
        [
            json!({ "bastion": "account", "from": "b", "to": "a", "by": "user" }),
            json!({ "bastion": "account", "from": "a", "to": "c", "by": "user" }),
        ]
    );
    assert_eq!(notices(&w.events(&chat).await), ["Now on account a", "Now on account c"]);
    assert_eq!(w.listed(&chat).account, "c");
    assert_eq!(w.stored(|s| s.chat(&chat)).expect("the row").account, "c");
    // A chat with no session has no transcript: nothing is copied, and no process started.
    assert!(!w.config("c").join("projects").exists());
    assert!(w.starts().is_empty());
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e46_a_change_by_hand_copies_the_transcript_and_resumes_under_the_new_account() {
    let w = World::new().await;
    let (workspace, folder) = w.workspace(&["b"], "").await;
    w.logged_in(&["b"]);
    let chat = w.chat(&workspace, "a").await;
    w.send(&chat, "one").await;
    w.turns(&chat, 1).await;
    let session = w.listed(&chat).native_session_id;
    assert!(!session.is_empty());
    let (of_a, of_b) = (w.transcripts("a", &folder), w.transcripts("b", &folder));
    let name = format!("{session}.jsonl");
    assert!(of_a.join(&name).is_file(), "the agent keeps its transcript under account a");
    assert!(!of_b.exists());

    // An idle process is stopped now. The change is made at its end.
    w.account(&chat, "b").await.expect("the change");
    let listed = w.listed_when(&chat, "on account b", |chat| chat.account == "b").await;
    assert_eq!(listed.state(), SessionState::Exited);
    let kinds: Vec<String> = w
        .notes(&chat)
        .iter()
        .map(|note| note["bastion"].as_str().expect("a kind").to_string())
        .filter(|kind| ["process", "exit", "account"].contains(&kind.as_str()))
        .collect();
    assert_eq!(kinds, ["process", "exit", "account"], "the note comes after the end of the process");
    assert_eq!(w.notes_of(&chat, "exit")[0]["reason"], "stopped");
    assert_eq!(
        w.notes_of(&chat, "account"),
        [json!({ "bastion": "account", "from": "a", "to": "b", "by": "user" })]
    );
    // The transcript and the folder of the session are under account b.
    let read = |path: PathBuf| std::fs::read_to_string(path).expect("read");
    assert_eq!(read(of_b.join(&name)), read(of_a.join(&name)));
    assert_eq!(read(of_b.join(&session).join("notes.txt")), "by a, turn 1");
    assert_eq!(w.started_on(), ["a"], "nothing starts by itself");

    // The next prompt starts a process under account b, with `--resume`.
    w.send(&chat, "two").await;
    let turns = w.turns(&chat, 2).await;
    assert_eq!(turns[1].status(), pb::TurnStatus::Completed);
    let starts = w.starts();
    assert_eq!(starts.len(), 2);
    assert_eq!(starts[1]["account"], "b");
    assert_eq!(starts[1]["resume"], json!(session));
    assert_eq!(
        starts[1]["found"],
        json!([{ "account": "a", "text": ["one"] }]),
        "the session of account a"
    );
    assert_eq!(w.prompts(), ["a: one", "b: two"]);
    let processes = w.notes_of(&chat, "process");
    assert_eq!((&processes[1]["account"], &processes[1]["resume"]), (&json!("b"), &json!(true)));
    // The usage rows of each turn have the account of that turn.
    let mut usage: Vec<String> = w.stored(|s| s.usage_turns_of(&chat)).into_iter().map(|row| row.account).collect();
    usage.sort();
    assert_eq!(usage, ["a", "b"]);

    // Back to a, a turn, and to b again: the older copy under b would miss
    // the turns since. It is replaced, always.
    w.stop_chat(&chat).await;
    assert_eq!(w.account(&chat, "a").await.expect("with no process: at once").account, "a");
    w.send(&chat, "three").await;
    w.turns(&chat, 3).await;
    w.stop_chat(&chat).await;
    std::fs::write(of_b.join(&session).join("stale.txt"), "of the older copy").expect("write");
    assert_eq!(w.account(&chat, "b").await.expect("at once").account, "b");
    assert!(!of_b.join(&session).join("stale.txt").exists());
    assert_eq!(read(of_b.join(&session).join("notes.txt")), "by a, turn 1");
    w.send(&chat, "four").await;
    w.turns(&chat, 4).await;
    let starts = w.starts();
    assert_eq!(w.started_on(), ["a", "b", "a", "b"]);
    assert_eq!(
        starts[3]["found"],
        json!([
            { "account": "a", "text": ["one"] },
            { "account": "b", "text": ["two"] },
            { "account": "a", "text": ["three"] },
        ])
    );
    assert_eq!(
        notices(&w.events(&chat).await),
        ["Now on account b", "Now on account a", "Now on account b"],
        "no warning"
    );
    // No temporary name stays beside the transcripts.
    let mut names: Vec<String> = std::fs::read_dir(&of_b)
        .expect("list")
        .map(|entry| entry.expect("entry").file_name().to_string_lossy().into_owned())
        .collect();
    names.sort();
    assert_eq!(names, [session.clone(), name]);
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e46_a_change_during_a_turn_takes_effect_at_its_end() {
    let w = World::new().await;
    let (workspace, _) = w.workspace(&["b"], "").await;
    w.logged_in(&["b"]);
    let chat = w.chat(&workspace, "a").await;
    w.flag("hold");
    w.send(&chat, "one").await;
    w.listed_when(&chat, "a turn runs", |chat| chat.state() == SessionState::Running)
        .await;
    w.send(&chat, "two").await;
    let answered = w.account(&chat, "b").await.expect("the change");
    assert_eq!(answered.account, "a", "the turn that runs stays under its account");
    assert_eq!(answered.state(), SessionState::Running);
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert!(w.notes_of(&chat, "account").is_empty());
    assert!(w.notes_of(&chat, "exit").is_empty(), "the process is not stopped in its turn");

    // The turn ends: the process is stopped, the account changes, and the
    // prompt that waited starts the next process.
    w.unflag("hold");
    let turns = w.turns(&chat, 2).await;
    assert_eq!(limits(&turns), [false, false]);
    assert_eq!(w.prompts(), ["a: one", "b: two"]);
    assert_eq!(w.listed(&chat).account, "b");
    let usage = w.stored(|s| s.usage_turns_of(&chat));
    let account_of = |turn_id: &str| usage.iter().find(|row| row.turn_id == turn_id).expect("a row").account.clone();
    let turn_ids: Vec<String> = w
        .notes_of(&chat, "turn")
        .iter()
        .map(|note| note["turn_id"].as_str().expect("an ID").to_string())
        .collect();
    assert_eq!((account_of(&turn_ids[0]).as_str(), account_of(&turn_ids[1]).as_str()), ("a", "b"));

    // A change that the owner takes back before the end of the turn is no change.
    w.flag("hold");
    w.send(&chat, "three").await;
    w.listed_when(&chat, "a turn runs", |chat| chat.state() == SessionState::Running)
        .await;
    w.account(&chat, "a").await.expect("the change");
    w.account(&chat, "b").await.expect("back");
    w.unflag("hold");
    w.turns(&chat, 3).await;
    w.send(&chat, "four").await;
    w.turns(&chat, 4).await;
    assert_eq!(w.started_on(), ["a", "b"], "the process of account b lives on");
    assert_eq!(w.notes_of(&chat, "account").len(), 1);
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e46_linked_config_folders_keep_one_transcript() {
    // As on the 16: `projects` of account b is the owner's link to the one
    // of account a.
    let w = World::new().await;
    let (workspace, folder) = w.workspace(&["b"], "").await;
    std::fs::create_dir_all(w.config("a").join("projects")).expect("folder");
    std::fs::create_dir_all(w.config("b")).expect("folder");
    std::os::unix::fs::symlink(w.config("a").join("projects"), w.config("b").join("projects")).expect("link");
    let chat = w.chat(&workspace, "a").await;
    w.send(&chat, "one").await;
    w.turns(&chat, 1).await;
    let session = w.listed(&chat).native_session_id;
    let file = w.transcripts("a", &folder).join(format!("{session}.jsonl"));
    let inode = |path: &Path| std::os::unix::fs::MetadataExt::ino(&std::fs::metadata(path).expect("the file"));
    let before = inode(&file);

    w.account(&chat, "b").await.expect("the change");
    w.listed_when(&chat, "on account b", |chat| chat.account == "b").await;
    assert_eq!(inode(&file), before, "the one file is not replaced by a copy of itself");
    assert!(
        std::fs::symlink_metadata(w.config("b").join("projects"))
            .expect("the link")
            .file_type()
            .is_symlink()
    );
    w.send(&chat, "two").await;
    w.turns(&chat, 2).await;
    assert_eq!(w.starts()[1]["found"], json!([{ "account": "a", "text": ["one"] }]));
    assert_eq!(
        std::fs::read_to_string(&file).expect("read").lines().count(),
        2,
        "both accounts write the one file"
    );
    assert_eq!(notices(&w.events(&chat).await), ["Now on account b"]);
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e46_a_transcript_that_is_not_there_is_a_warning_in_the_chat() {
    let w = World::new().await;
    let (workspace, folder) = w.workspace(&["b"], "").await;
    w.logged_in(&["b"]);
    let chat = w.chat(&workspace, "a").await;
    w.send(&chat, "one").await;
    w.turns(&chat, 1).await;
    w.stop_chat(&chat).await;
    std::fs::remove_dir_all(w.transcripts("a", &folder)).expect("remove");
    assert_eq!(w.account(&chat, "b").await.expect("the change").account, "b");
    let texts = notices(&w.events(&chat).await);
    assert_eq!(
        texts,
        [
            "Now on account b",
            "Account a has no transcript of this session. The agent may not find the conversation."
        ]
    );
    let top = w.top.to_string_lossy().into_owned();
    assert!(texts.iter().all(|text| !text.contains(&top)), "no path of the host");
    w.stop().await;
}

// ------------------------------------------------------- 9.2: at a limit

#[tokio::test(flavor = "multi_thread")]
async fn e46_at_a_limit_the_chat_goes_on_under_the_next_account_with_the_same_prompt() {
    let w = World::new().await;
    let (workspace, folder) = w.workspace(&["a", "b"], "").await;
    w.logged_in(&["b"]);
    let chat = w.chat(&workspace, "").await;
    assert_eq!(w.listed(&chat).account, "a");
    w.flag("limit-a");
    w.flag("hold");
    w.send(&chat, "Fix the login").await;
    w.listed_when(&chat, "a turn runs", |chat| chat.state() == SessionState::Running)
        .await;
    // A prompt that waits in the queue goes after the one of the engine.
    w.send(&chat, "Then the tests").await;
    w.unflag("hold");

    let turns = w.turns(&chat, 3).await;
    assert_eq!(limits(&turns), [true, false, false]);
    assert_eq!(turns[1].status(), pb::TurnStatus::Completed);
    // The turn made no item of the agent: the same blocks again.
    assert_eq!(w.prompts(), ["a: Fix the login", "b: Fix the login", "b: Then the tests"]);
    let events = w.events(&chat).await;
    assert_eq!(delivered(&events), ["Fix the login", "Fix the login", "Then the tests"]);
    assert_eq!(
        w.notes_of(&chat, "account"),
        [json!({ "bastion": "account", "from": "a", "to": "b", "by": "limit" })]
    );
    assert!(notices(&events).contains(&"Now on account b".to_string()));
    assert!(w.notes_of(&chat, "limit_wait").is_empty());
    // The process of account b took the session of account a.
    let starts = w.starts();
    assert_eq!(w.started_on(), ["a", "b"]);
    assert_eq!(starts[1]["found"], json!([{ "account": "a", "text": ["Fix the login"] }]));
    assert!(
        w.transcripts("b", &folder)
            .join(format!("{}.jsonl", w.listed(&chat).native_session_id))
            .is_file()
    );
    // The prompt of the engine is a prompt of its own: accepted, then delivered.
    let prompts = w.notes_of(&chat, "prompt");
    let turn_notes = w.notes_of(&chat, "turn");
    assert_eq!((prompts.len(), turn_notes.len()), (3, 3));
    assert_eq!(
        turn_notes[1]["prompt_id"], prompts[2]["prompt_id"],
        "made after the two of the owner"
    );
    assert_ne!(turn_notes[1]["prompt_id"], turn_notes[0]["prompt_id"]);
    assert_eq!(turn_notes[2]["prompt_id"], prompts[1]["prompt_id"]);
    let listed = w
        .listed_when(&chat, "idle with an empty queue", |chat| {
            chat.state() == SessionState::Idle && chat.queued == 0
        })
        .await;
    assert_eq!((listed.account.as_str(), listed.resets_at_ms), ("b", 0));
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e46_after_work_of_the_agent_the_next_account_gets_continue() {
    let w = World::new().await;
    let (workspace, _) = w.workspace(&["a", "b"], "").await;
    w.logged_in(&["b"]);
    let chat = w.chat(&workspace, "a").await;
    w.flag("limit-a");
    w.flag("work-a");
    w.send(&chat, "Fix the login").await;
    let turns = w.turns(&chat, 2).await;
    assert_eq!(limits(&turns), [true, false]);
    // The work of the turn is in the transcript: the agent must not do it twice.
    assert_eq!(w.prompts(), ["a: Fix the login", "b: Continue."]);
    assert_eq!(delivered(&w.events(&chat).await), ["Fix the login", "Continue."]);
    assert_eq!(w.listed(&chat).title, "Fix the login", "the prompt of the engine names no chat");
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e46_each_account_is_tried_once_around_and_then_the_chat_waits() {
    let w = World::new().await;
    let (workspace, _) = w.workspace(&["b", "c", "d"], "").await;
    w.logged_in(&["b", "c", "d"]);
    let chat = w.chat(&workspace, "c").await;
    for account in ["b", "c", "d"] {
        w.flag(&format!("limit-{account}"));
    }
    w.send(&chat, "Fix the login").await;
    // c, then d, then from the first: b. Never c again.
    let listed = w
        .listed_when(&chat, "the chat waits at the limit", |chat| chat.state() == SessionState::LimitWait)
        .await;
    assert_eq!(listed.account, "b");
    assert_eq!(listed.resets_at_ms, RESETS_AT * 1_000, "the reset of the full window of account b");
    assert_eq!(w.started_on(), ["c", "d", "b"]);
    assert_eq!(limits(&w.turns(&chat, 3).await), [true, true, true]);
    assert_eq!(
        w.notes_of(&chat, "account"),
        [
            json!({ "bastion": "account", "from": "c", "to": "d", "by": "limit" }),
            json!({ "bastion": "account", "from": "d", "to": "b", "by": "limit" }),
        ]
    );
    assert_eq!(
        w.notes_of(&chat, "limit_wait"),
        [json!({ "bastion": "limit_wait", "resets_at_ms": RESETS_AT * 1_000 })]
    );
    tokio::time::sleep(Duration::from_millis(400)).await;
    assert_eq!(w.started_on().len(), 3, "nothing starts by itself");

    // A prompt in LIMIT_WAIT is accepted, and waits with the queue.
    w.send(&chat, "Then the tests").await;
    tokio::time::sleep(Duration::from_millis(400)).await;
    let listed = w.listed(&chat);
    assert_eq!((listed.state(), listed.queued), (SessionState::LimitWait, 1));
    assert_eq!(w.prompts().len(), 3);

    // `retry_chat` in LIMIT_WAIT starts the turn again, under the account
    // of now. Its limit is still there: the chat waits again, and no
    // account is tried a second time.
    w.retry(&chat).await;
    assert_eq!(limits(&w.turns(&chat, 4).await), [true, true, true, true]);
    w.listed_when(&chat, "it waits again", |chat| {
        chat.state() == SessionState::LimitWait && chat.queued == 1
    })
    .await;
    assert_eq!(w.notes_of(&chat, "limit_wait").len(), 2);
    assert_eq!(w.notes_of(&chat, "account").len(), 2);

    // After the reset the owner retries: the same blocks, then the queue.
    w.unflag("limit-b");
    w.retry(&chat).await;
    let turns = w.turns(&chat, 6).await;
    assert_eq!(limits(&turns), [true, true, true, true, false, false]);
    assert_eq!(
        w.prompts(),
        [
            "c: Fix the login",
            "d: Fix the login",
            "b: Fix the login",
            "b: Fix the login",
            "b: Fix the login",
            "b: Then the tests"
        ]
    );
    let listed = w
        .listed_when(&chat, "idle", |chat| chat.state() == SessionState::Idle && chat.queued == 0)
        .await;
    assert_eq!(listed.resets_at_ms, 0);

    // A turn ended without a limit: the count starts again. The event of
    // the turn that account c rejected is a fresh sample of a full window,
    // so c would not qualify: a newer sample of that window (a probe, with
    // its own name for it) says that it is free again. d is still full.
    w.unflag("limit-c");
    w.flag("limit-b");
    w.sample("c", "Current session", Some(3.0), "ok");
    w.send(&chat, "More").await;
    let turns = w.turns(&chat, 8).await;
    assert_eq!(limits(&turns[6..]), [true, false]);
    assert_eq!(w.listed(&chat).account, "c");
    assert_eq!(w.prompts().last().map(String::as_str), Some("c: More"));
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e46_the_samples_choose_among_the_accounts() {
    let w = World::new().await;
    let (workspace, _) = w.workspace(&["b", "c", "d", "e"], "").await;
    w.logged_in(&["b", "c", "d", "e"]);
    let chat = w.chat(&workspace, "b").await;
    w.flag("limit-b");
    // A fresh sample says that c is full, by its status; d, by its percent.
    w.sample("c", "Current session", Some(40.0), "limited");
    w.sample("d", "seven_day", Some(100.0), "allowed");
    // e has a fresh sample below 100.
    w.sample("e", "Current session", Some(99.0), "ok");
    w.send(&chat, "Fix the login").await;
    let turns = w.turns(&chat, 2).await;
    assert_eq!(limits(&turns), [true, false]);
    assert_eq!(w.started_on(), ["b", "e"]);
    assert_eq!(
        w.notes_of(&chat, "account"),
        [json!({ "bastion": "account", "from": "b", "to": "e", "by": "limit" })]
    );
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e46_with_manual_the_chat_waits_and_the_owner_continues_on_another_account() {
    let mut w = World::new().await;
    let (workspace, _) = w.workspace(&["a", "b"], "manual").await;
    w.logged_in(&["b"]);
    let chat = w.chat(&workspace, "a").await;
    w.flag("limit-a");
    w.flag("work-a");
    w.send(&chat, "Fix the login").await;
    let listed = w
        .listed_when(&chat, "the chat waits at the limit", |chat| chat.state() == SessionState::LimitWait)
        .await;
    assert_eq!((listed.account.as_str(), listed.resets_at_ms), ("a", RESETS_AT * 1_000));
    assert!(w.notes_of(&chat, "account").is_empty(), "manual: no change by the engine");
    assert_eq!(w.started_on(), ["a"]);
    // The stream of the chat says it too.
    let states: Vec<SessionState> = w
        .events(&chat)
        .await
        .iter()
        .filter_map(|event| match &event.body {
            Some(EventBody::SessionState(state)) => Some(state.state()),
            _ => None,
        })
        .collect();
    assert_eq!(states.last(), Some(&SessionState::LimitWait));

    // The engine restarts: the chat still waits, with its reset.
    w.restart().await;
    let listed = w.listed(&chat);
    assert_eq!(
        (listed.state(), listed.account.as_str(), listed.resets_at_ms),
        (SessionState::LimitWait, "a", RESETS_AT * 1_000)
    );

    // "Continue on account b": `update_chat` with the account, then `retry_chat`.
    assert_eq!(w.account(&chat, "b").await.expect("the change").account, "b");
    let listed = w.listed(&chat);
    assert_eq!(listed.state(), SessionState::LimitWait, "the choice is not the start");
    assert_eq!(listed.resets_at_ms, 0, "account b has no sample of a full window");
    // Back to a: the reset of its full window again.
    assert_eq!(w.account(&chat, "a").await.expect("back").resets_at_ms, RESETS_AT * 1_000);
    assert_eq!(w.account(&chat, "b").await.expect("the change").resets_at_ms, 0);
    w.retry(&chat).await;
    let turns = w.turns(&chat, 2).await;
    assert_eq!(limits(&turns), [true, false]);
    // The agent had worked in the turn: `Continue.`.
    assert_eq!(w.prompts(), ["a: Fix the login", "b: Continue."]);
    assert_eq!(
        w.notes_of(&chat, "account").last(),
        Some(&json!({ "bastion": "account", "from": "a", "to": "b", "by": "user" }))
    );
    let listed = w.listed_when(&chat, "idle", |chat| chat.state() == SessionState::Idle).await;
    assert_eq!((listed.account.as_str(), listed.resets_at_ms), ("b", 0));
    // A second `retry_chat` starts nothing more.
    w.retry(&chat).await;
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert_eq!(w.prompts().len(), 2);
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e46_a_stop_of_the_owner_ends_the_automatic_change() {
    let w = World::new().await;
    let (workspace, _) = w.workspace(&["a", "b"], "").await;
    w.logged_in(&["b"]);
    let chat = w.chat(&workspace, "a").await;
    w.flag("limit-a");
    // The process of account a takes its time to end: the owner stops the
    // chat while the engine waits for that end to start the one of b.
    w.flag("linger");
    w.send(&chat, "Fix the login").await;
    assert_eq!(limits(&w.turns(&chat, 1).await), [true]);
    w.stop_chat(&chat).await;
    w.unflag("linger");
    let listed = w.listed_when(&chat, "on account b", |chat| chat.account == "b").await;
    // The turn is not done, and the journal says so: the chat waits. b has
    // no sample of a full window: its reset is not known.
    assert_eq!((listed.state(), listed.resets_at_ms), (SessionState::LimitWait, 0));
    assert!(!w.notes_of(&chat, "limit_wait").is_empty());
    tokio::time::sleep(Duration::from_millis(500)).await;
    assert_eq!(w.started_on(), ["a"], "the owner stopped the chat: no process starts");
    // What the engine would have started waits for `retry_chat`.
    w.retry(&chat).await;
    assert_eq!(limits(&w.turns(&chat, 2).await), [true, false]);
    assert_eq!(w.prompts(), ["a: Fix the login", "b: Fix the login"]);
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e46_a_chat_that_waits_still_waits_with_no_process() {
    let w = World::new().await;
    let (workspace, _) = w.workspace(&["a", "b"], "").await;
    w.logged_in(&["b"]);
    let chat = w.chat(&workspace, "a").await;
    // With b at its limit too there is no next account: the chat waits,
    // and a stop of the chat keeps it waiting.
    w.flag("limit-a");
    w.flag("limit-b");
    w.send(&chat, "Fix the login").await;
    w.listed_when(&chat, "the chat waits at the limit", |chat| chat.state() == SessionState::LimitWait)
        .await;
    w.stop_chat(&chat).await;
    let listed = w.listed(&chat);
    assert_eq!(
        (listed.state(), listed.account.as_str()),
        (SessionState::LimitWait, "b"),
        "with no process the chat still waits"
    );
    // `interrupt_chat` with `cancel_queued` in LIMIT_WAIT cancels the queue.
    w.send(&chat, "Then the tests").await;
    w.done(Body::InterruptChat(pb::InterruptChat {
        chat_id: chat.clone(),
        cancel_queued: true,
    }))
    .await;
    assert_eq!(w.listed(&chat).queued, 0);
    w.unflag("limit-b");
    w.retry(&chat).await;
    let turns = w.turns(&chat, 3).await;
    assert_eq!(limits(&turns), [true, true, false]);
    assert_eq!(w.prompts().last().map(String::as_str), Some("b: Fix the login"));
    w.stop().await;
}

// ------------------------------------------------- the checker of card E46

/// Waits a short while for a count of prompts that the agent got.
async fn prompts_within(w: &World, count: usize, wait: Duration) -> Vec<String> {
    let deadline = Instant::now() + wait;
    loop {
        let prompts = w.prompts();
        if prompts.len() >= count || Instant::now() >= deadline {
            return prompts;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
}

/// Checker finding 1. The engine restarts (a planned stop, as a deploy
/// makes it) between the turn that ended at a limit and the start of the
/// next process. The prompt that the engine was about to start again is
/// only in memory: after the restart the chat is on the new account, not
/// in LIMIT_WAIT, and `retry_chat` starts nothing. The owner's prompt is
/// dropped with no word.
#[tokio::test(flavor = "multi_thread")]
async fn e46_checker_a_restart_during_the_automatic_change_keeps_the_turn() {
    let mut w = World::new().await;
    let (workspace, _) = w.workspace(&["a", "b"], "").await;
    let chat = w.chat(&workspace, "a").await;
    w.flag("limit-a");
    // The process of account a takes its time to end: the engine stops
    // while it waits for that end to start the process of b.
    w.flag("linger");
    w.send(&chat, "Fix the login").await;
    assert_eq!(limits(&w.turns(&chat, 1).await), [true]);
    w.restart().await;
    w.unflag("linger");
    assert_eq!(w.prompts(), ["a: Fix the login"], "nothing started before the restart");
    let listed = w.listed(&chat);
    // Either the chat says that it waits, or `retry_chat` starts the turn
    // again: one of the two must tell the owner that the prompt is not done.
    w.retry(&chat).await;
    let prompts = prompts_within(&w, 2, Duration::from_secs(20)).await;
    assert!(
        prompts.len() == 2 && prompts[1].ends_with(": Fix the login"),
        "after a restart the turn that ended at a limit is gone: the chat is {:?} on account {}, the agent got {prompts:?}",
        listed.state(),
        listed.account
    );
    w.stop().await;
}

/// Checker finding 2. An account of the organization that never logged in
/// (it has no config folder at all) is chosen at a limit: it has no
/// sample, so it qualifies. The engine makes its config folder, copies the
/// transcript into it and moves the chat there.
#[tokio::test(flavor = "multi_thread")]
async fn e46_checker_an_account_with_no_config_folder_is_not_chosen_at_a_limit() {
    let w = World::new().await;
    let (workspace, _) = w.workspace(&["a", "ghost"], "").await;
    let chat = w.chat(&workspace, "a").await;
    assert!(!w.config("ghost").exists());
    w.flag("limit-a");
    w.send(&chat, "Fix the login").await;
    assert!(limits(&w.turns(&chat, 1).await)[0]);
    let listed = w
        .listed_when(&chat, "the limit is handled", |chat| {
            chat.state() == SessionState::LimitWait || chat.account != "a"
        })
        .await;
    assert_eq!(
        (listed.account.as_str(), w.config("ghost").exists()),
        ("a", false),
        "the chat went to an account with no config folder, and the engine made the folder"
    );
    w.stop().await;
}

/// A check that passes: "Continue on account b" of card A36 with the
/// process of the limit still alive: `update_chat` and `retry_chat` one
/// after the other, with no wait between them.
#[tokio::test(flavor = "multi_thread")]
async fn e46_checker_continue_on_another_account_with_a_live_process() {
    let w = World::new().await;
    let (workspace, _) = w.workspace(&["a", "b"], "manual").await;
    w.logged_in(&["b"]);
    let chat = w.chat(&workspace, "a").await;
    w.flag("limit-a");
    w.send(&chat, "Fix the login").await;
    w.listed_when(&chat, "the chat waits at the limit", |chat| chat.state() == SessionState::LimitWait)
        .await;
    w.send(&chat, "Then the tests").await;
    let _ = w.account(&chat, "b").await.expect("the change");
    w.retry(&chat).await;
    w.retry(&chat).await;
    let turns = w.turns(&chat, 3).await;
    assert_eq!(limits(&turns), [true, false, false]);
    assert_eq!(w.prompts(), ["a: Fix the login", "b: Fix the login", "b: Then the tests"]);
    assert_eq!(w.started_on(), ["a", "b"]);
    w.stop().await;
}

// ------------------------------------------------------------- round 2

#[tokio::test(flavor = "multi_thread")]
async fn e46_a_restart_during_the_automatic_change_leaves_the_chat_waiting() {
    let mut w = World::new().await;
    let (workspace, _) = w.workspace(&["a", "b"], "").await;
    w.logged_in(&["b"]);
    let chat = w.chat(&workspace, "a").await;
    w.flag("limit-a");
    // The engine stops while it waits for the end of the process of a.
    w.flag("linger");
    w.send(&chat, "Fix the login").await;
    assert_eq!(limits(&w.turns(&chat, 1).await), [true]);
    w.restart().await;
    w.unflag("linger");
    let listed = w.listed(&chat);
    assert_eq!(
        (listed.state(), listed.account.as_str()),
        (SessionState::LimitWait, "b"),
        "the journal says that the turn waits"
    );
    assert_eq!(w.prompts(), ["a: Fix the login"]);
    w.retry(&chat).await;
    assert_eq!(limits(&w.turns(&chat, 2).await), [true, false]);
    assert_eq!(w.prompts(), ["a: Fix the login", "b: Fix the login"]);
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e46_a_journal_that_ends_at_a_limit_turn_waits_after_the_load() {
    // The engine was killed right after the `result` of a limit: no note
    // says that the chat waits. The load writes it.
    let mut w = World::new().await;
    let (workspace, _) = w.workspace(&["a"], "manual").await;
    let chat = w.chat(&workspace, "a").await;
    w.flag("limit-a");
    w.send(&chat, "Fix the login").await;
    w.listed_when(&chat, "the chat waits", |chat| chat.state() == SessionState::LimitWait)
        .await;
    w.stop().await;
    // The journal as a kill would have left it: cut before the `limit_wait` note.
    let dir = w.top.join("root/state/chats").join(&chat);
    let records: Vec<journal::Record> = journal::read(&dir, RecordRef { segment: 1, offset: 0 })
        .expect("the journal")
        .map(|record| record.expect("a record"))
        .collect();
    let cut = records
        .iter()
        .find(|record| {
            record.payload.starts_with(br#"{"bastion":"limit_wait""#) || record.payload.windows(12).any(|part| part == b"\"limit_wait\"")
        })
        .expect("the note")
        .at;
    let segment = dir.join("000001.seg");
    let file = std::fs::OpenOptions::new().write(true).open(&segment).expect("the segment");
    file.set_len(cut.offset).expect("cut");
    drop(file);
    let (engine, registry) = World::start(&w.top, &w.store).await;
    w.engine = engine;
    w.registry = registry;
    let listed = w.listed(&chat);
    assert_eq!((listed.state(), listed.resets_at_ms), (SessionState::LimitWait, 0));
    assert_eq!(
        w.notes_of(&chat, "limit_wait"),
        [json!({ "bastion": "limit_wait", "resets_at_ms": 0 })]
    );
    w.unflag("limit-a");
    w.retry(&chat).await;
    assert_eq!(limits(&w.turns(&chat, 2).await), [true, false]);
    assert_eq!(w.prompts(), ["a: Fix the login", "a: Fix the login"]);
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e46_an_account_that_does_not_answer_sends_the_chat_back_to_wait() {
    let w = World::new().await;
    let (workspace, _) = w.workspace(&["a", "b", "c"], "").await;
    // c never logged in here: it has no config folder, and is never chosen.
    w.logged_in(&["b"]);
    let chat = w.chat(&workspace, "a").await;
    w.flag("limit-a");
    // b has a config folder and no login: its turn ends in an error that
    // is no limit, with no item.
    w.flag("nologin-b");
    w.send(&chat, "Fix the login").await;
    let listed = w
        .listed_when(&chat, "the chat waits", |chat| chat.state() == SessionState::LimitWait)
        .await;
    assert_eq!(
        (listed.account.as_str(), listed.resets_at_ms),
        ("a", RESETS_AT * 1_000),
        "back on the account that it came from, with the reset of its limit"
    );
    assert_eq!(
        w.notes_of(&chat, "account"),
        [
            json!({ "bastion": "account", "from": "a", "to": "b", "by": "limit" }),
            json!({ "bastion": "account", "from": "b", "to": "a", "by": "limit" }),
        ]
    );
    let events = w.events(&chat).await;
    assert!(
        notices(&events).contains(&"Account b did not answer; this chat waits on a".to_string()),
        "{:?}",
        notices(&events)
    );
    assert_eq!(w.started_on(), ["a", "b"]);
    assert!(!w.config("c").exists(), "the engine makes no config folder");
    tokio::time::sleep(Duration::from_millis(400)).await;
    assert_eq!(w.started_on().len(), 2, "nothing more starts by itself");

    // The limit of a is still there: a retry waits again, and b is not tried again.
    w.retry(&chat).await;
    assert_eq!(limits(&w.turns(&chat, 3).await), [true, false, true]);
    let listed = w
        .listed_when(&chat, "it waits again", |chat| chat.state() == SessionState::LimitWait)
        .await;
    assert_eq!(listed.account, "a");
    assert_eq!(w.notes_of(&chat, "account").len(), 2);
    // After the reset the turn runs, with the blocks of the owner's prompt.
    w.unflag("limit-a");
    w.retry(&chat).await;
    w.turns(&chat, 4).await;
    assert_eq!(
        w.prompts(),
        ["a: Fix the login", "b: Fix the login", "a: Fix the login", "a: Fix the login"]
    );
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e46_a_change_that_the_engine_did_not_finish_is_said_once_at_the_load() {
    let mut w = World::new().await;
    let (workspace, _) = w.workspace(&["b"], "").await;
    let chat = w.chat(&workspace, "a").await;
    w.stop().await;
    // The engine was killed between the note `account` and the row of the chat.
    let dir = w.top.join("root/state/chats").join(&chat);
    let mut log = journal::Journal::open(&dir).expect("the journal");
    log.append(bastion_agent::Source::Engine, 1, &bastion_agent::notes::account("a", "b", "user"))
        .expect("append");
    log.sync().expect("sync");
    drop(log);
    for _ in 0..2 {
        let (engine, registry) = World::start(&w.top, &w.store).await;
        w.engine = engine;
        w.registry = registry;
        assert_eq!(w.listed(&chat).account, "a", "the row wins: the transcript is whole there");
        assert_eq!(
            notices(&w.events(&chat).await),
            ["Now on account b", "The change to account b did not finish; this chat stays on a."],
            "said once, also after a second start"
        );
        w.stop().await;
    }
}

// CONTRACTS-6.md 9.3: a full account is skipped until its reset, and a
// chat goes back to the first account of the order after it.

#[tokio::test(flavor = "multi_thread")]
async fn e46_a_new_chat_starts_on_the_first_account_that_is_not_full() {
    let w = World::new().await;
    let (workspace, _) = w.workspace(&["a", "b"], "").await;
    w.logged_in(&["b"]);
    w.sample("a", "five_hour", Some(100.0), "rejected");
    let chat = w.chat(&workspace, "").await;
    assert_eq!(w.listed(&chat).account, "b", "account a is full until its reset");
    w.send(&chat, "Fix the login").await;
    assert_eq!(limits(&w.turns(&chat, 1).await), [false]);
    assert_eq!(w.started_on(), ["b"], "no turn is spent on the full account");
    // A name that the owner gives is kept, full or not.
    assert_eq!(w.listed(&w.chat(&workspace, "a").await).account, "a");
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e46_after_its_reset_a_chat_goes_back_to_the_first_account() {
    let w = World::new().await;
    let (workspace, folder) = w.workspace(&["a", "b"], "").await;
    w.logged_in(&["b"]);
    let chat = w.chat(&workspace, "").await;
    w.flag("limit-a");
    w.send(&chat, "Fix the login").await;
    assert_eq!(limits(&w.turns(&chat, 2).await), [true, false]);
    w.unflag("limit-a");
    // Before the reset (the limit said 2030), a new process stays on b.
    w.stop_chat(&chat).await;
    w.listed_when(&chat, "no process", |chat| chat.state() == SessionState::Exited)
        .await;
    w.send(&chat, "Then the tests").await;
    w.turns(&chat, 3).await;
    assert_eq!(w.started_on(), ["a", "b", "b"]);
    // The reset came: a newer sample of the window has room.
    w.sample("a", "five_hour", Some(0.0), "allowed");
    w.stop_chat(&chat).await;
    w.listed_when(&chat, "no process", |chat| chat.state() == SessionState::Exited)
        .await;
    w.send(&chat, "Then the docs").await;
    w.turns(&chat, 4).await;
    assert_eq!(w.started_on(), ["a", "b", "b", "a"]);
    assert_eq!(
        w.prompts(),
        ["a: Fix the login", "b: Fix the login", "b: Then the tests", "a: Then the docs"]
    );
    assert_eq!(
        w.notes_of(&chat, "account"),
        [
            json!({ "bastion": "account", "from": "a", "to": "b", "by": "limit" }),
            json!({ "bastion": "account", "from": "b", "to": "a", "by": "back" }),
        ]
    );
    assert!(notices(&w.events(&chat).await).contains(&"Back on account a: its limit reset".to_string()));
    // The process of a took the session, with the turns made on b.
    assert_eq!(
        w.starts()[3]["found"],
        json!([
            { "account": "a", "text": ["Fix the login"] },
            { "account": "b", "text": ["Fix the login"] },
            { "account": "b", "text": ["Then the tests"] },
        ])
    );
    assert!(
        w.transcripts("a", &folder)
            .join(format!("{}.jsonl", w.listed(&chat).native_session_id))
            .is_file()
    );
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e46_a_chat_stays_on_the_account_that_the_owner_chose() {
    let w = World::new().await;
    let (workspace, _) = w.workspace(&["a", "b"], "").await;
    w.logged_in(&["b"]);
    // By name at the start, and by `update_chat`: both stay on b.
    let named = w.chat(&workspace, "b").await;
    let moved = w.chat(&workspace, "").await;
    assert!(w.account(&moved, "b").await.is_ok());
    for chat in [&named, &moved] {
        w.send(chat, "Fix the login").await;
        w.turns(chat, 1).await;
    }
    assert_eq!(w.started_on(), ["b", "b"]);
    assert_eq!(w.notes_of(&named, "account"), Vec::<Value>::new());
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e46_with_manual_a_chat_never_goes_back_by_itself() {
    let w = World::new().await;
    let (workspace, _) = w.workspace(&["a", "b"], "manual").await;
    w.logged_in(&["b"]);
    // The engine put the new chat on b, not the owner.
    w.sample("a", "five_hour", Some(100.0), "rejected");
    let chat = w.chat(&workspace, "").await;
    assert_eq!(w.listed(&chat).account, "b");
    w.send(&chat, "Fix the login").await;
    w.turns(&chat, 1).await;
    // The reset came, but the change of account is the owner's.
    w.sample("a", "five_hour", Some(0.0), "allowed");
    w.stop_chat(&chat).await;
    w.listed_when(&chat, "no process", |chat| chat.state() == SessionState::Exited)
        .await;
    w.send(&chat, "Then the tests").await;
    w.turns(&chat, 2).await;
    assert_eq!(w.started_on(), ["b", "b"]);
    assert_eq!(w.notes_of(&chat, "account"), Vec::<Value>::new());
    w.stop().await;
}

// ------------------------------------- 9.4: continue at the reset (to-do 23)

#[tokio::test(flavor = "multi_thread")]
async fn t23_a_chat_that_waits_continues_by_itself_on_the_first_account_that_reset() {
    let w = World::new().await;
    let (workspace, _) = w.workspace(&["b", "c"], "").await;
    w.logged_in(&["b", "c"]);
    let chat = w.chat(&workspace, "b").await;
    let grace = Duration::from_millis(300);
    let reset = w.reset_in(10, grace);
    w.flag("limit-b");
    w.flag("limit-c");
    w.send(&chat, "Fix the login").await;
    let listed = w
        .listed_when(&chat, "the chat waits at the limit", |chat| chat.state() == SessionState::LimitWait)
        .await;
    assert_eq!(listed.account, "c");
    assert_eq!(listed.resets_at_ms, reset);
    assert_eq!(listed.continues_at_ms, reset + 300, "it continues by itself, after the grace");
    // Both accounts reset at the same time: b, the first of the order, takes the chat.
    w.unflag("limit-b");
    w.unflag("limit-c");
    let turns = w.turns(&chat, 3).await;
    assert_eq!(limits(&turns), [true, true, false]);
    assert!(
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .expect("a clock")
            .as_millis() as u64
            >= reset + 300,
        "never before the reset and its grace"
    );
    assert_eq!(w.prompts(), ["b: Fix the login", "c: Fix the login", "b: Fix the login"]);
    assert_eq!(
        w.notes_of(&chat, "account"),
        [
            json!({ "bastion": "account", "from": "b", "to": "c", "by": "limit" }),
            json!({ "bastion": "account", "from": "c", "to": "b", "by": "back" }),
        ]
    );
    let shown = notices(&w.events(&chat).await);
    assert!(
        shown.contains(&"The limit reset: this chat goes on by itself.".to_string()),
        "{shown:?}"
    );
    let listed = w.listed_when(&chat, "idle", |chat| chat.state() == SessionState::Idle).await;
    assert_eq!((listed.resets_at_ms, listed.continues_at_ms), (0, 0));
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn t23_a_limit_that_comes_back_after_the_reset_waits_for_the_owner() {
    let w = World::new().await;
    let (workspace, _) = w.workspace(&["a"], "").await;
    let chat = w.chat(&workspace, "a").await;
    w.reset_in(10, Duration::from_millis(100));
    w.flag("limit-a");
    w.send(&chat, "Fix the login").await;
    w.listed_when(&chat, "the chat waits", |chat| {
        chat.state() == SessionState::LimitWait && chat.continues_at_ms > 0
    })
    .await;
    // At the reset the engine continues once; the limit is still there.
    assert_eq!(limits(&w.turns(&chat, 2).await), [true, true]);
    let listed = w
        .listed_when(&chat, "it waits for the owner", |chat| chat.state() == SessionState::LimitWait)
        .await;
    assert_eq!(listed.continues_at_ms, 0);
    let shown = notices(&w.events(&chat).await);
    assert!(
        shown.contains(&"The chat did not go on after the reset, so it waits for you. Continue by hand.".to_string()),
        "{shown:?}"
    );
    tokio::time::sleep(Duration::from_millis(600)).await;
    assert_eq!(w.prompts().len(), 2, "no third try by itself");
    // The owner continues by hand: the next wait may continue by itself again.
    w.reset_in(10, Duration::from_millis(100));
    w.retry(&chat).await;
    w.listed_when(&chat, "it waits, armed again", |chat| {
        chat.state() == SessionState::LimitWait && chat.continues_at_ms > 0
    })
    .await;
    w.unflag("limit-a");
    assert_eq!(limits(&w.turns(&chat, 4).await), [true, true, true, false]);
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn t23_with_the_setting_off_the_chat_waits_for_the_owner() {
    let w = World::new().await;
    let (workspace, _) = w.workspace(&["a"], "").await;
    w.continue_at_reset("off").await;
    assert_eq!(w.stored(|s| s.first_organization()).continue_at_reset, "off");
    let chat = w.chat(&workspace, "a").await;
    let reset = w.reset_in(10, Duration::from_millis(100));
    w.flag("limit-a");
    w.send(&chat, "Fix the login").await;
    let listed = w
        .listed_when(&chat, "the chat waits", |chat| chat.state() == SessionState::LimitWait)
        .await;
    assert_eq!((listed.resets_at_ms, listed.continues_at_ms), (reset, 0));
    w.unflag("limit-a");
    // Past the reset and its grace.
    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .expect("a clock")
        .as_millis() as u64;
    tokio::time::sleep(Duration::from_millis((reset + 1_500).saturating_sub(now))).await;
    assert_eq!(w.prompts().len(), 1, "nothing starts by itself");
    // A value that is neither on nor off is refused.
    let mut organization = w.stored(|s| s.first_organization());
    organization.continue_at_reset = "sometimes".to_string();
    let update = Body::UpdateOrganization(pb::UpdateOrganization {
        organization: Some(organization),
    });
    assert!(matches!(w.run(update).await, Err(error) if error.code() == ErrorCode::InvalidArgument));
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn t23_a_wait_is_armed_again_after_a_restart_of_the_engine() {
    let mut w = World::new().await;
    let (workspace, _) = w.workspace(&["a"], "").await;
    let chat = w.chat(&workspace, "a").await;
    // A reset far ahead: the timer of the old engine never fires here.
    let reset = w.reset_in(3_600, Duration::from_millis(100));
    w.flag("limit-a");
    w.send(&chat, "Fix the login").await;
    w.listed_when(&chat, "the chat waits", |chat| {
        chat.state() == SessionState::LimitWait && chat.continues_at_ms > 0
    })
    .await;
    w.restart().await;
    let listed = w.listed(&chat);
    assert_eq!(listed.state(), SessionState::LimitWait);
    assert_eq!(listed.continues_at_ms, reset + 60_000, "the grace of the engine's own waits");
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn t23_a_reset_that_passed_while_the_engine_was_down_continues_at_the_start() {
    let mut w = World::new().await;
    let (workspace, _) = w.workspace(&["a"], "").await;
    let chat = w.chat(&workspace, "a").await;
    // The old engine's grace is long: its own timer never fires here.
    let reset = w.reset_in(8, Duration::from_secs(3_600));
    w.flag("limit-a");
    w.send(&chat, "Fix the login").await;
    w.listed_when(&chat, "the chat waits", |chat| {
        chat.state() == SessionState::LimitWait && chat.continues_at_ms > 0
    })
    .await;
    w.stop().await;
    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .expect("a clock")
        .as_millis() as u64;
    tokio::time::sleep(Duration::from_millis((reset + 500).saturating_sub(now))).await;
    w.restart().await;
    let listed = w.listed(&chat);
    assert_eq!(listed.state(), SessionState::LimitWait);
    assert!(
        listed.continues_at_ms >= reset + 60_000,
        "armed from the wait's own reset: {}",
        listed.continues_at_ms
    );
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn t23_a_chat_that_the_owner_stopped_does_not_go_on_by_itself() {
    let w = World::new().await;
    let (workspace, _) = w.workspace(&["a"], "").await;
    let chat = w.chat(&workspace, "a").await;
    let reset = w.reset_in(10, Duration::from_millis(100));
    w.flag("limit-a");
    w.send(&chat, "Fix the login").await;
    w.listed_when(&chat, "the chat waits", |chat| {
        chat.state() == SessionState::LimitWait && chat.continues_at_ms > 0
    })
    .await;
    w.stop_chat(&chat).await;
    let listed = w
        .listed_when(&chat, "it waits for the owner", |chat| chat.continues_at_ms == 0)
        .await;
    assert_eq!(listed.state(), SessionState::LimitWait);
    w.unflag("limit-a");
    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .expect("a clock")
        .as_millis() as u64;
    tokio::time::sleep(Duration::from_millis((reset + 1_500).saturating_sub(now))).await;
    assert_eq!(w.prompts().len(), 1, "nothing starts by itself after a stop");
    let shown = notices(&w.events(&chat).await);
    assert!(!shown.iter().any(|text| text.contains("did not go on")), "{shown:?}");
    // His retry continues it.
    w.retry(&chat).await;
    assert_eq!(limits(&w.turns(&chat, 2).await), [true, false]);
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn t23_the_switch_of_the_limit_line_wins_over_the_organization() {
    let mut w = World::new().await;
    let (workspace, _) = w.workspace(&["a"], "").await;
    let chat = w.chat(&workspace, "a").await;
    let reset = w.reset_in(20, Duration::from_millis(100));
    w.flag("limit-a");
    w.send(&chat, "Fix the login").await;
    w.listed_when(&chat, "the chat waits", |chat| {
        chat.state() == SessionState::LimitWait && chat.continues_at_ms > 0
    })
    .await;
    // Off for this chat: its wait drops the continue, the organization stays on.
    let listed = w.go_on(&chat, false).await;
    assert_eq!((listed.continues_at_ms, listed.continue_at_reset.as_str()), (0, "off"));
    assert_ne!(w.stored(|s| s.first_organization()).continue_at_reset, "off");
    // Kept across a restart of the engine.
    w.restart().await;
    let listed = w.listed(&chat);
    assert_eq!(
        (listed.state(), listed.continues_at_ms, listed.continue_at_reset.as_str()),
        (SessionState::LimitWait, 0, "off")
    );
    // The organization off, this chat on: the chat's choice wins.
    w.reset_in(20, Duration::from_millis(100));
    w.continue_at_reset("off").await;
    let listed = w.go_on(&chat, true).await;
    assert_eq!((listed.continues_at_ms, listed.continue_at_reset.as_str()), (reset + 100, "on"));
    w.unflag("limit-a");
    assert_eq!(limits(&w.turns(&chat, 2).await), [true, false]);
    w.stop().await;
}

/// A wait with no reset to wait for (1 Dec 2026: a chat on the 14 waited
/// 9 days on an account with room). The owner moves the waiting chat to
/// an account with room and does not press Retry: it goes on by itself
/// after the grace.
#[tokio::test(flavor = "multi_thread")]
async fn t23_a_wait_on_an_account_with_room_goes_on_by_itself() {
    let w = World::new().await;
    let (workspace, _) = w.workspace(&["a", "b"], "manual").await;
    w.logged_in(&["b"]);
    let chat = w.chat(&workspace, "a").await;
    w.reset_in(3_600, Duration::from_millis(300));
    w.flag("limit-a");
    w.send(&chat, "Fix the login").await;
    w.listed_when(&chat, "the chat waits", |chat| chat.state() == SessionState::LimitWait)
        .await;
    w.account(&chat, "b").await.expect("the change");
    // The idle process of a ends first: the change comes at its end.
    let listed = w.listed_when(&chat, "on account b", |chat| chat.account == "b").await;
    assert_eq!(listed.resets_at_ms, 0, "b has no full window");
    assert_eq!(limits(&w.turns(&chat, 2).await), [true, false]);
    assert_eq!(w.prompts(), ["a: Fix the login", "b: Fix the login"]);
    w.stop().await;
}

/// The owner's "Continue on account b" fails at the start (b lost the
/// transcript, as a start that does not answer in time). The wait arms
/// again: the engine tries once more after the grace, then waits for the
/// owner and says so. Never a third start by itself.
#[tokio::test(flavor = "multi_thread")]
async fn t23_a_start_that_fails_in_a_wait_tries_once_more_by_itself() {
    let w = World::new().await;
    let (workspace, folder) = w.workspace(&["a", "b"], "manual").await;
    w.logged_in(&["b"]);
    let chat = w.chat(&workspace, "a").await;
    w.reset_in(3_600, Duration::from_millis(300));
    w.flag("limit-a");
    w.send(&chat, "Fix the login").await;
    w.listed_when(&chat, "the chat waits", |chat| chat.state() == SessionState::LimitWait)
        .await;
    let session = w.listed(&chat).native_session_id;
    w.account(&chat, "b").await.expect("the change");
    w.listed_when(&chat, "on account b", |chat| chat.account == "b").await;
    std::fs::remove_file(w.transcripts("b", &folder).join(format!("{session}.jsonl"))).expect("the copy");
    w.retry(&chat).await;
    let stopped = "The chat did not go on after the reset, so it waits for you. Continue by hand.";
    let deadline = Instant::now() + PATIENCE;
    while !notices(&w.events(&chat).await).iter().any(|text| text == stopped) {
        assert!(Instant::now() < deadline, "no second try: {:?}", w.started_on());
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    assert_eq!(w.started_on(), ["a", "b", "b"]);
    let listed = w.listed(&chat);
    assert_eq!((listed.state(), listed.continues_at_ms), (SessionState::LimitWait, 0));
    tokio::time::sleep(Duration::from_millis(900)).await;
    assert_eq!(w.started_on(), ["a", "b", "b"], "no third start by itself");
    w.stop().await;
}
