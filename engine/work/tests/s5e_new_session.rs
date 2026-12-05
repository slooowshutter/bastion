//! Tests of card S5e: `update_chat` with `new_session` for a chat of
//! `claude` (CONTRACTS-5.md 5.5), with a real registry, a real store and a
//! script agent in the place of `claude`, as the `e37_` tests have it.

mod common;

use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use bastion_agent::{RecordRef, Source, journal};
use bastion_core::Paths;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::agent_event::Body as EventBody;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_store::chats::CLAUDE_CAPABILITIES;
use bastion_store::{SharedStore, Store};
use bastion_term::registry::{Registry, RegistryOptions, Upper};
use bastion_work::engine::{Engine, EngineOptions, restart_place};
use common::write;
use serde_json::{Value, json};

const PATIENCE: Duration = Duration::from_secs(90);

/// The session that the script agent reports, in every process.
const SESSION: &str = "5c7e2f0a-1111-4222-8333-444455556666";

const NEW_SESSION: &str = "A new session of the agent starts here. The agent does not remember the turns above.";

/// A script agent: it writes its arguments into `argv.jsonl`, answers each
/// request, writes each line that it reads into `stdin.log`, and at each
/// prompt reports its session, runs `TURN` and prints a `result`.
const SCRIPT_AGENT: &str = r#"#!/usr/bin/env python3
import json, os, sys
top = os.path.dirname(os.path.abspath(__file__))
def emit(frame):
    sys.stdout.write(json.dumps(frame) + "\n")
    sys.stdout.flush()
def init():
    emit({"type": "system", "subtype": "init", "session_id": "SESSION", "claude_code_version": "0.0.1", "model": "script"})
if "-p" in sys.argv:
    sys.stdin.readline()
    emit({"type": "result", "subtype": "success", "result": ""})
    sys.exit(0)
with open(os.path.join(top, "argv.jsonl"), "a") as log:
    log.write(json.dumps({"argv": sys.argv[1:]}) + "\n")
turns = 0
for line in sys.stdin:
    with open(os.path.join(top, "stdin.log"), "a") as log:
        log.write(line)
    got = json.loads(line)
    if got.get("type") == "control_request":
        emit({"type": "control_response", "response": {"subtype": "success", "request_id": got["request_id"]}})
    elif got.get("type") == "user":
        turns += 1
        init()
TURN
        emit({"type": "assistant", "uuid": "a-%d" % turns, "message": {"id": "msg_%d" % turns, "model": "script", "content": [{"type": "text", "text": "done"}], "usage": {"input_tokens": 1, "output_tokens": 1}}})
        emit({"type": "result", "subtype": "success", "uuid": "r-%d" % turns, "duration_ms": 5, "num_turns": 1, "modelUsage": {"script": {"inputTokens": turns, "outputTokens": turns, "cacheReadInputTokens": 0, "cacheCreationInputTokens": 0, "costUSD": 0.0, "contextWindow": 1000}}})
"#;

/// A turn that ends at once.
const AT_ONCE: &str = "        pass";

/// A turn that ends when the file `go` is there, and reports its session
/// once more before its end.
const UNTIL_GO: &str =
    "        import time\n        while not os.path.exists(os.path.join(top, \"go\")):\n            time.sleep(0.05)\n        init()";

struct World {
    _dir: tempfile::TempDir,
    top: PathBuf,
    store: SharedStore,
    engine: Engine,
    registry: Registry,
}

impl World {
    async fn new(turn: &str) -> World {
        let dir = tempfile::Builder::new().prefix("pw-s5e-").tempdir_in("/tmp").expect("temp dir");
        let top = std::fs::canonicalize(dir.path()).expect("resolve");
        for folder in ["root/state", "home/Code"] {
            std::fs::create_dir_all(top.join(folder)).expect("folder");
        }
        let store: SharedStore = Arc::new(Mutex::new(
            Store::open(&Paths::new(top.join("root")).store(), 1_000).expect("store"),
        ));
        write(
            &top.join("root/state/settings.json"),
            &json!({ "claude_path": top.join("claude") }).to_string(),
        );
        let agent = top.join("claude");
        write(&agent, &SCRIPT_AGENT.replace("SESSION", SESSION).replace("TURN", turn));
        std::fs::set_permissions(&agent, std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("mode");
        let (engine, registry) = World::start(&top, &store).await;
        World {
            _dir: dir,
            top,
            store,
            engine,
            registry,
        }
    }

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

    /// The one workspace of a new project of kind FOLDER.
    async fn workspace(&self) -> String {
        let main = self.top.join("home/Code/plain");
        write(&main.join("notes.txt"), "plain\n");
        let list = |token: String| Body::ListFolder(pb::ListFolder { folder_token: token });
        let folder = |outcome| match outcome {
            Ok(Outcome::Folder(folder)) => folder,
            other => panic!("not a folder list: {other:?}"),
        };
        let mut here: pb::FolderList = folder(self.run(list(String::new())).await);
        while !here.parent_token.is_empty() {
            here = folder(self.run(list(here.parent_token.clone())).await);
        }
        for part in main.components() {
            let std::path::Component::Normal(name) = part else { continue };
            let name = name.to_string_lossy();
            let entry = here.entries.iter().find(|e| e.name == name).expect("the folder").clone();
            here = folder(self.run(list(entry.folder_token)).await);
        }
        let open = Body::OpenProject(pb::OpenProject {
            folder_token: here.folder_token,
            organization_id: String::new(),
        });
        let Ok(Outcome::Project(project)) = self.run(open).await else {
            panic!("open_project");
        };
        let store = self.store.lock().expect("lock");
        store.workspaces_of(&project.project_id).expect("the store").remove(0).workspace_id
    }

    async fn chat(&self, workspace_id: &str) -> pb::Chat {
        let create = Body::CreateChat(pb::CreateChat {
            workspace_id: workspace_id.to_string(),
            ..Default::default()
        });
        match self.run(create).await {
            Ok(Outcome::Chat(chat)) => chat,
            other => panic!("create_chat: {other:?}"),
        }
    }

    async fn send(&self, chat_id: &str, text: &str) {
        let send = Body::SendPrompt(pb::SendPrompt {
            steer: false,
            chat_id: chat_id.to_string(),
            prompt_id: new_id(),
            blocks: vec![pb::PromptBlock {
                block: Some(pb::prompt_block::Block::Text(text.to_string())),
            }],
        });
        assert!(matches!(self.run(send).await, Ok(Outcome::Prompt(_))));
    }

    async fn new_session(&self, chat_id: &str) -> pb::Chat {
        let update = Body::UpdateChat(pb::UpdateChat {
            chat_id: chat_id.to_string(),
            new_session: Some(true),
            ..Default::default()
        });
        match self.run(update).await {
            Ok(Outcome::Chat(chat)) => chat,
            other => panic!("update_chat: {other:?}"),
        }
    }

    async fn stop_chat(&self, chat_id: &str) {
        let stop = Body::StopChat(pb::StopChat {
            chat_id: chat_id.to_string(),
        });
        assert!(matches!(self.run(stop).await, Ok(Outcome::Done(_))));
    }

    /// The chat as the `host` stream holds it.
    fn listed(&self, chat_id: &str) -> pb::Chat {
        self.registry
            .subscribe_host()
            .snapshot
            .chats
            .into_iter()
            .find(|chat| chat.chat_id == chat_id)
            .expect("the chat is on the host stream")
    }

    fn stored_session(&self, chat_id: &str) -> String {
        let store = self.store.lock().expect("lock");
        store.chat(chat_id).expect("the store").expect("the chat").native_session_id
    }

    /// The stored events of now, read from the stream.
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

    async fn wait(&self, chat_id: &str, what: &str, done: impl Fn(&[pb::AgentEvent]) -> bool) -> Vec<pb::AgentEvent> {
        let deadline = Instant::now() + PATIENCE;
        loop {
            let events = self.events(chat_id).await;
            if done(&events) {
                return events;
            }
            assert!(Instant::now() < deadline, "never: {what}");
            tokio::time::sleep(Duration::from_millis(25)).await;
        }
    }

    async fn turns(&self, chat_id: &str, count: usize) -> Vec<pb::AgentEvent> {
        self.wait(chat_id, &format!("{count} turns ended"), |events| {
            events
                .iter()
                .filter(|event| matches!(event.body, Some(EventBody::TurnCompleted(_))))
                .count()
                >= count
        })
        .await
    }

    /// The arguments of each start of the agent, oldest first.
    fn starts(&self) -> Vec<Vec<String>> {
        std::fs::read_to_string(self.top.join("argv.jsonl"))
            .unwrap_or_default()
            .lines()
            .map(|line| {
                let start: Value = serde_json::from_str(line).expect("JSON");
                start["argv"]
                    .as_array()
                    .expect("a list")
                    .iter()
                    .map(|arg| arg.as_str().expect("text").to_string())
                    .collect()
            })
            .collect()
    }

    /// The notes `process` of the journal of a chat.
    fn processes(&self, chat_id: &str) -> Vec<Value> {
        let dir = self.top.join("root/state/chats").join(chat_id);
        journal::read(&dir, RecordRef { segment: 1, offset: 0 })
            .expect("the journal")
            .map(|record| record.expect("a record"))
            .filter(|record| record.source == Source::Engine)
            .map(|record| serde_json::from_slice::<Value>(&record.payload).expect("JSON"))
            .filter(|note| note["bastion"] == "process")
            .collect()
    }

    async fn in_turn(&self) {
        let deadline = Instant::now() + PATIENCE;
        let user = || {
            std::fs::read_to_string(self.top.join("stdin.log"))
                .unwrap_or_default()
                .lines()
                .any(|line| serde_json::from_str::<Value>(line).is_ok_and(|line| line["type"] == "user"))
        };
        while !user() {
            assert!(Instant::now() < deadline, "the agent never got the prompt");
            tokio::time::sleep(Duration::from_millis(25)).await;
        }
    }
}

fn has_exit(events: &[pb::AgentEvent], count: usize) -> bool {
    events
        .iter()
        .filter(|event| matches!(&event.body, Some(EventBody::SessionExited(exited)) if exited.reason == "stopped"))
        .count()
        >= count
}

fn infos(events: &[pb::AgentEvent]) -> Vec<String> {
    events
        .iter()
        .filter_map(|event| match &event.body {
            Some(EventBody::Notice(notice)) if notice.level() == pb::NoticeLevel::Info => Some(notice.text.clone()),
            _ => None,
        })
        .collect()
}

fn resumes(argv: &[String]) -> Option<String> {
    let at = argv.iter().position(|arg| arg == "--resume")?;
    argv.get(at + 1).cloned()
}

#[tokio::test(flavor = "multi_thread")]
async fn s5e_a_new_session_stops_an_idle_process_and_the_next_start_has_no_resume() {
    let mut w = World::new(AT_ONCE).await;
    let workspace_id = w.workspace().await;
    let chat = w.chat(&workspace_id).await;
    let chat_id = chat.chat_id.clone();
    // A new chat of `claude` has the capabilities of 3.6, and `steer` of
    // its kind (CONTRACTS-3.md 18.3).
    let capabilities: Vec<String> = CLAUDE_CAPABILITIES.iter().chain(&["steer"]).map(|name| name.to_string()).collect();
    assert_eq!(chat.capabilities, capabilities);
    w.send(&chat_id, "one").await;
    w.turns(&chat_id, 1).await;
    assert_eq!(w.listed(&chat_id).native_session_id, SESSION);

    // The idle process holds the old session: it is stopped now.
    let changed = w.new_session(&chat_id).await;
    assert_eq!(changed.native_session_id, "");
    let events = w.wait(&chat_id, "the end of the process", |events| has_exit(events, 1)).await;
    assert_eq!(infos(&events), [NEW_SESSION]);
    assert_eq!(w.listed(&chat_id).native_session_id, "");
    assert_eq!(w.stored_session(&chat_id), "");

    // A start of the engine reads the journal again and keeps it empty.
    w.restart().await;
    assert_eq!(w.stored_session(&chat_id), "");
    assert_eq!(w.listed(&chat_id).capabilities, capabilities);

    // The next process starts a new session: no `--resume`.
    w.send(&chat_id, "two").await;
    w.turns(&chat_id, 2).await;
    let starts = w.starts();
    assert_eq!(starts.len(), 2);
    assert_eq!(resumes(&starts[1]), None, "{:?}", starts[1]);
    let processes = w.processes(&chat_id);
    assert_eq!((&processes[0]["resume"], &processes[1]["resume"]), (&json!(false), &json!(false)));

    // The session that the new process reported is the chat's from now on.
    assert_eq!(w.listed(&chat_id).native_session_id, SESSION);
    w.stop_chat(&chat_id).await;
    w.send(&chat_id, "three").await;
    w.turns(&chat_id, 3).await;
    assert_eq!(resumes(&w.starts()[2]).as_deref(), Some(SESSION));
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn s5e_a_new_session_in_a_turn_stops_the_process_at_the_end_of_that_turn() {
    let w = World::new(UNTIL_GO).await;
    let workspace_id = w.workspace().await;
    let chat_id = w.chat(&workspace_id).await.chat_id;
    w.send(&chat_id, "one").await;
    w.in_turn().await;

    // The turn that runs is not stopped.
    let changed = w.new_session(&chat_id).await;
    assert_eq!(changed.native_session_id, "");
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert!(!has_exit(&w.events(&chat_id).await, 1), "the turn that runs is not stopped");
    assert_eq!(w.processes(&chat_id).len(), 1);

    // At its end the process goes. The session that it reported once more
    // in the turn is the old one, and is not taken.
    write(&w.top.join("go"), "");
    let events = w.wait(&chat_id, "the end of the process", |events| has_exit(events, 1)).await;
    assert_eq!(infos(&events), [NEW_SESSION]);
    assert_eq!(w.listed(&chat_id).native_session_id, "");
    assert_eq!(w.stored_session(&chat_id), "");

    w.send(&chat_id, "two").await;
    w.turns(&chat_id, 2).await;
    let starts = w.starts();
    assert_eq!(starts.len(), 2);
    assert_eq!(resumes(&starts[1]), None, "{:?}", starts[1]);
    assert_eq!(w.processes(&chat_id)[1]["resume"], json!(false));
    w.stop().await;
}

/// CONTRACTS-5.md section 21 rule 2: a chat of an agent that the registry
/// does not hold opens and reads, and a start of its process fails.
#[tokio::test(flavor = "multi_thread")]
async fn s5e_a_chat_of_an_unknown_agent_reads_and_does_not_start() {
    let mut w = World::new(AT_ONCE).await;
    let workspace_id = w.workspace().await;
    let chat_id = new_id();
    {
        let store = w.store.lock().expect("lock");
        store
            .insert_chat(&bastion_store::ChatRow {
                chat_id: chat_id.clone(),
                workspace_id,
                agent: "gone".into(),
                account: "a".into(),
                title: String::new(),
                model: String::new(),
                effort: String::new(),
                native_session_id: String::new(),
                last_seq: 0,
                cuts: 0,
                created_ms: 5,
                active_ms: 5,
            })
            .expect("a chat from a backup");
    }
    w.restart().await;
    assert_eq!(w.listed(&chat_id).agent, "gone");
    w.send(&chat_id, "one").await;
    let events = w
        .wait(&chat_id, "the notice of the start", |events| {
            events
                .iter()
                .any(|event| matches!(&event.body, Some(EventBody::Notice(notice)) if notice.level() == pb::NoticeLevel::Error))
        })
        .await;
    let text = events
        .iter()
        .find_map(|event| match &event.body {
            Some(EventBody::Notice(notice)) => Some(notice.text.clone()),
            _ => None,
        })
        .expect("a notice");
    assert!(text.contains("This chat's agent is not in the list of agents."), "{text}");
    assert!(w.starts().is_empty(), "no program ran");
    assert_eq!(w.listed(&chat_id).queued, 1, "the prompt stays");
    w.stop().await;
}
