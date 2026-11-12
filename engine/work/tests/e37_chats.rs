//! Tests of card E37: the session manager, with a real registry, a real
//! store and the real `git`. `claude` is a wrapper script around the replay
//! agent of `tests/claude-stream/`, or a small script agent. The real
//! `claude` never runs here. CONTRACTS-3.md sections 3, 5.6, 6, 7, 8 and 11.
//! The tests of the checkpoint commands (card E38) are at the end.

mod common;

use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use common::{git, repo, with_origin, write};
use pitwall_agent::claude::decode::{DECODER_VERSION, Decoder};
use pitwall_agent::{RecordRef, Source, journal, notes};
use pitwall_core::Paths;
use pitwall_core::limits::{
    AGENT_KILL_WAIT, AGENT_PROCESSES_MAX, AGENT_STOP_WAIT, CHATS_MAX, PROMPT_QUEUE_MAX, READ_EVENTS_MAX_BYTES, SESSION_EVENT_MAX_BYTES,
    SESSION_REPLAY_TURNS, SESSION_SUBSCRIBER_QUEUE,
};
use pitwall_protocol::ids::new_id;
use pitwall_protocol::pb;
use pitwall_protocol::pb::agent_event::Body as EventBody;
use pitwall_protocol::pb::command::Body;
use pitwall_protocol::pb::command_result::Result as Outcome;
use pitwall_protocol::pb::prompt_block::Block;
use pitwall_protocol::pb::{ErrorCode, PromptState, ResetReason, SessionState};
use pitwall_store::{SharedStore, Store};
use pitwall_term::registry::{Registry, RegistryOptions, SessionSubscription, Upper};
use pitwall_work::engine::{Engine, EngineOptions, restart_place};
use prost::Message;
use serde_json::{Value, json};

const PATIENCE: Duration = Duration::from_secs(90);

const FIXTURES: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/fixtures/claude-stream");
const REPLAY: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/claude-stream/replay_agent.py");

/// A script agent: it answers each request of the engine, writes each line
/// that it reads into `stdin.log`, and at each prompt runs `{turn}` and
/// prints a `result`. `emit` prints one frame.
const SCRIPT_AGENT: &str = r#"#!/usr/bin/env python3
import json, os, sys
top = os.path.dirname(os.path.abspath(__file__))
def emit(frame):
    sys.stdout.write(json.dumps(frame) + "\n")
    sys.stdout.flush()
def text(index, piece):
    emit({"type": "stream_event", "event": {"type": "content_block_delta", "index": index, "delta": {"type": "text_delta", "text": piece}}})
turns = 0
for line in sys.stdin:
    with open(os.path.join(top, "stdin.log"), "a") as log:
        log.write(line)
    got = json.loads(line)
    if got.get("type") == "control_request":
        emit({"type": "control_response", "response": {"subtype": "success", "request_id": got["request_id"]}})
    elif got.get("type") == "user":
        turns += 1
        message = "msg_%d" % turns
        emit({"type": "system", "subtype": "init", "session_id": "5c7e2f0a-1111-4222-8333-444455556666", "claude_code_version": "0.0.1", "model": "script"})
        emit({"type": "stream_event", "event": {"type": "message_start", "message": {"id": message}}})
        emit({"type": "stream_event", "event": {"type": "content_block_start", "index": 0, "content_block": {"type": "text", "text": ""}}})
        said = "done"
TURN
        emit({"type": "assistant", "uuid": "a-%d" % turns, "message": {"id": message, "model": "script", "content": [{"type": "text", "text": said}], "usage": {"input_tokens": 1, "output_tokens": 1}}})
        emit({"type": "result", "subtype": "success", "uuid": "r-%d" % turns, "duration_ms": 5, "num_turns": 1, "modelUsage": {"script": {"inputTokens": turns, "outputTokens": turns, "cacheReadInputTokens": 0, "cacheCreationInputTokens": 0, "costUSD": 0.0, "contextWindow": 1000}}})
"#;

struct World {
    _dir: tempfile::TempDir,
    /// A folder with a random name: the leak test looks for it.
    top: PathBuf,
    store: SharedStore,
    engine: Engine,
    registry: Registry,
}

fn make_runnable(path: &Path) {
    std::fs::set_permissions(path, std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("mode");
}

impl World {
    /// A world whose `claude` replays a fixture. `flags` are those of the
    /// replay agent, for example `--loop`.
    async fn new(fixture: &str, flags: &str) -> World {
        let dir = tempfile::Builder::new().prefix("pw-e37-").tempdir_in("/tmp").expect("temp dir");
        let top = std::fs::canonicalize(dir.path())
            .expect("resolve")
            .join(format!("r{}", new_id().replace('-', "")));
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
        let (engine, registry) = World::start(&top, &store).await;
        let world = World {
            _dir: dir,
            top,
            store,
            engine,
            registry,
        };
        world.replay(fixture, flags);
        world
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

    /// The planned stop, and a second engine on the same root and store.
    async fn restart(&mut self) {
        self.stop().await;
        let (engine, registry) = World::start(&self.top, &self.store).await;
        self.engine = engine;
        self.registry = registry;
    }

    async fn stop(&self) {
        self.engine.stop_agents().await;
        self.registry.shutdown().await;
    }

    /// From the next start of a process on, `claude` is this script. It
    /// writes how it was started into `argv.jsonl`.
    fn claude(&self, script: &str) {
        let path = self.top.join("claude");
        write(&path, script);
        make_runnable(&path);
    }

    fn replay(&self, fixture: &str, flags: &str) {
        self.claude(&format!(
            "#!/bin/sh\nPITWALL_FAKE_ARGV='{top}/argv.jsonl' exec python3 '{REPLAY}' --fixture {fixture} {flags} \"$@\"\n",
            top = self.top.display()
        ));
    }

    /// `claude` is the script agent, with `turn` as what a turn does:
    /// Python statements with an indent of 8 spaces.
    fn script_agent(&self, turn: &str) {
        self.claude(&SCRIPT_AGENT.replace("TURN", turn));
    }

    /// How the processes of `claude` were started, oldest first.
    fn starts(&self) -> Vec<Value> {
        std::fs::read_to_string(self.top.join("argv.jsonl"))
            .unwrap_or_default()
            .lines()
            .map(|line| serde_json::from_str(line).expect("JSON"))
            .collect()
    }

    /// The lines that the script agent read, as JSON.
    fn stdin_log(&self) -> Vec<Value> {
        std::fs::read_to_string(self.top.join("stdin.log"))
            .unwrap_or_default()
            .lines()
            .map(|line| serde_json::from_str(line).expect("JSON"))
            .collect()
    }

    async fn run_with(&self, command_id: &str, body: Body) -> Result<Outcome, pb::Error> {
        let command = pb::Command {
            command_id: command_id.to_string(),
            body: Some(body),
        };
        match self.engine.execute(command, true).await.result.expect("a result") {
            Outcome::Error(error) => Err(error),
            outcome => Ok(outcome),
        }
    }

    async fn run(&self, body: Body) -> Result<Outcome, pb::Error> {
        self.run_with(&new_id(), body).await
    }

    /// The code of the error that a command answers.
    async fn refused(&self, body: Body) -> i32 {
        self.run(body).await.expect_err("the command is refused").code
    }

    async fn done(&self, body: Body) {
        let outcome = self.run(body).await;
        assert!(matches!(outcome, Ok(Outcome::Done(_))), "{outcome:?}");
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

    async fn open(&self, main: &Path) -> pb::Project {
        let open = Body::OpenProject(pb::OpenProject {
            folder_token: self.token(main).await,
            organization_id: String::new(),
        });
        match self.run(open).await {
            Ok(Outcome::Project(project)) => project,
            other => panic!("open_project: {other:?}"),
        }
    }

    /// A ready workspace of a new git project. The second value is its folder.
    async fn workspace(&self, name: &str) -> (pb::Workspace, PathBuf) {
        let main = self.top.join("home/Code").join(name);
        repo(&main);
        with_origin(&main, &self.top.join(format!("{name}.git")));
        let project = self.open(&main).await;
        let create = Body::CreateWorkspace(pb::CreateWorkspace {
            project_id: project.project_id,
            start: None,
        });
        let Ok(Outcome::Workspace(created)) = self.run(create).await else {
            panic!("create_workspace");
        };
        let deadline = Instant::now() + PATIENCE;
        loop {
            let workspace = self.stored(|s| s.workspace(&created.workspace_id)).expect("the workspace");
            if workspace.state == pb::WorkspaceState::Ready as i32 {
                let folder = self.top.join("root/w").join(&workspace.workspace_id);
                return (workspace, folder);
            }
            assert!(Instant::now() < deadline, "the workspace never got ready: {workspace:?}");
            tokio::time::sleep(Duration::from_millis(30)).await;
        }
    }

    /// The one workspace of a new project of kind FOLDER: no git, so no
    /// checkpoint, and a turn is fast.
    async fn folder_workspace(&self, name: &str) -> (pb::Workspace, PathBuf) {
        let main = self.top.join("home/Code").join(name);
        write(&main.join("notes.txt"), "plain\n");
        let project = self.open(&main).await;
        assert_eq!(project.kind, pb::ProjectKind::Folder as i32);
        let mut workspaces = self.stored(|s| s.workspaces_of(&project.project_id));
        (workspaces.remove(0), main)
    }

    fn stored<T>(&self, call: impl FnOnce(&Store) -> pitwall_store::Result<T>) -> T {
        call(&self.store.lock().expect("lock")).expect("the store")
    }

    async fn chat_with(&self, workspace_id: &str, account: &str, model: &str, effort: &str) -> pb::Chat {
        let create = Body::CreateChat(pb::CreateChat {
            workspace_id: workspace_id.to_string(),
            account: account.to_string(),
            model: model.to_string(),
            effort: effort.to_string(),
        });
        match self.run(create).await {
            Ok(Outcome::Chat(chat)) => chat,
            other => panic!("create_chat: {other:?}"),
        }
    }

    async fn chat(&self, workspace_id: &str) -> String {
        self.chat_with(workspace_id, "", "", "").await.chat_id
    }

    async fn send_blocks(&self, chat_id: &str, prompt_id: &str, blocks: Vec<pb::PromptBlock>) -> Result<pb::PromptStatus, pb::Error> {
        let send = Body::SendPrompt(pb::SendPrompt {
            chat_id: chat_id.to_string(),
            prompt_id: prompt_id.to_string(),
            blocks,
        });
        match self.run(send).await? {
            Outcome::Prompt(status) => Ok(status),
            other => panic!("send_prompt: {other:?}"),
        }
    }

    /// Sends a prompt of one text and returns its ID.
    async fn send(&self, chat_id: &str, prompt: &str) -> String {
        let prompt_id = new_id();
        let status = self
            .send_blocks(chat_id, &prompt_id, vec![text(prompt)])
            .await
            .expect("the prompt is accepted");
        assert_eq!(status.state, PromptState::Accepted as i32);
        prompt_id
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

    /// Every stored event of a chat, by `read_events` back to number 1.
    async fn events(&self, chat_id: &str) -> Vec<pb::AgentEvent> {
        let row = self.stored(|s| s.chat(chat_id)).expect("the chat");
        // The store has the number of the last turn end. The stream has the one of now.
        let mut before = self.listed(chat_id).last_seq.max(row.last_seq) + 1;
        let mut all = Vec::new();
        while before > 1 {
            let read = Body::ReadEvents(pb::ReadEvents {
                chat_id: chat_id.to_string(),
                before_seq: before,
            });
            let list = match self.run(read).await {
                Ok(Outcome::Events(list)) => list,
                // The number of the stream was behind: ask for what there is.
                Err(error) if error.code == ErrorCode::InvalidArgument as i32 && all.is_empty() => {
                    before -= 1;
                    continue;
                }
                other => panic!("read_events: {other:?}"),
            };
            assert_eq!(list.events.first().map(|event| event.seq), Some(list.first_seq));
            assert_eq!(list.events.last().map(|event| event.seq), Some(before - 1));
            before = list.first_seq;
            all.splice(0..0, list.events);
        }
        for (index, event) in all.iter().enumerate() {
            assert_eq!(event.seq, index as u64 + 1, "the numbers have no gap");
            assert!(event.raw_ref.is_some(), "a stored event has its place");
        }
        all
    }

    /// Waits until the stored events of a chat pass `done`, and returns them.
    async fn wait(&self, chat_id: &str, what: &str, done: impl Fn(&[pb::AgentEvent]) -> bool) -> Vec<pb::AgentEvent> {
        let deadline = Instant::now() + PATIENCE;
        loop {
            let events = self.latest(chat_id).await;
            if done(&events) {
                return events;
            }
            assert!(Instant::now() < deadline, "never: {what}. The chat holds: {:?}", kinds(&events));
            tokio::time::sleep(Duration::from_millis(25)).await;
        }
    }

    /// The stored events of now, by a subscribe with no position (a chat
    /// of these tests has fewer turns than a reset sends, unless said).
    async fn latest(&self, chat_id: &str) -> Vec<pb::AgentEvent> {
        let mut subscription = self.subscribe(chat_id, None).await;
        replayed(&mut subscription).await
    }

    /// Waits for `count` turns that ended.
    async fn turns(&self, chat_id: &str, count: usize) -> Vec<pb::AgentEvent> {
        self.wait(chat_id, &format!("{count} turns ended"), |events| completed(events).len() >= count)
            .await
    }

    async fn subscribe(&self, chat_id: &str, position: Option<pb::Position>) -> SessionSubscription {
        self.engine
            .watch_session(chat_id.to_string(), position, false)
            .await
            .expect("subscribe")
    }

    /// The records of the journal of a chat.
    fn journal(&self, chat_id: &str) -> Vec<journal::Record> {
        journal::read(&self.journal_dir(chat_id), RecordRef { segment: 1, offset: 0 })
            .expect("the journal")
            .map(|record| record.expect("a record"))
            .collect()
    }

    fn journal_dir(&self, chat_id: &str) -> PathBuf {
        self.top.join("root/state/chats").join(chat_id)
    }

    /// The lines that the engine wrote to the agent, as JSON.
    fn sent(&self, chat_id: &str) -> Vec<Value> {
        self.journal(chat_id)
            .iter()
            .filter(|record| record.source == Source::Sent)
            .map(|record| serde_json::from_slice(&record.payload).expect("JSON"))
            .collect()
    }

    /// The notes of the engine in the journal of a chat, as JSON.
    fn notes(&self, chat_id: &str) -> Vec<Value> {
        self.journal(chat_id)
            .iter()
            .filter(|record| record.source == Source::Engine)
            .map(|record| serde_json::from_slice(&record.payload).expect("JSON"))
            .collect()
    }
}

fn text(text: &str) -> pb::PromptBlock {
    pb::PromptBlock {
        block: Some(Block::Text(text.to_string())),
    }
}

/// The stored events that a subscription replays, to their end.
async fn replayed(subscription: &mut SessionSubscription) -> Vec<pb::AgentEvent> {
    let mut events = Vec::new();
    while let Some(event) = subscription.replay.recv().await {
        events.push(event.expect("a stored event"));
    }
    events
}

/// One word for each event: its kind, with what matters of it.
fn kind(event: &pb::AgentEvent) -> String {
    let status = |item: &Option<pb::Item>| {
        let item = item.clone().unwrap_or_default();
        let kind = item.kind().as_str_name().trim_start_matches("ITEM_KIND_").to_lowercase();
        match item.kind() {
            pb::ItemKind::ToolCall => format!("{kind}:{}", item.status().as_str_name().trim_start_matches("TOOL_STATUS_").to_lowercase()),
            _ => kind,
        }
    };
    match event.body.as_ref().expect("a body") {
        EventBody::SessionStarted(_) => "session_started".to_string(),
        EventBody::SessionState(state) => format!("state:{}", state.state().as_str_name().trim_start_matches("SESSION_STATE_").to_lowercase()),
        EventBody::TurnStarted(_) => "turn_started".to_string(),
        EventBody::Prompt(prompt) => format!("prompt:{}", prompt.state().as_str_name().trim_start_matches("PROMPT_STATE_").to_lowercase()),
        EventBody::ItemStarted(started) => format!("item_started:{}", status(&started.item)),
        EventBody::ItemDelta(_) => "item_delta".to_string(),
        EventBody::ItemUpdated(updated) => format!("item_updated:{}", status(&updated.item)),
        EventBody::ItemCompleted(completed) => format!("item_completed:{}", status(&completed.item)),
        EventBody::ApprovalRequested(_) => "approval_requested".to_string(),
        EventBody::ApprovalResolved(resolved) => format!(
            "approval_resolved:{}",
            resolved.outcome().as_str_name().trim_start_matches("APPROVAL_OUTCOME_").to_lowercase()
        ),
        EventBody::UsageUpdated(_) => "usage_updated".to_string(),
        EventBody::RatelimitUpdated(_) => "ratelimit_updated".to_string(),
        EventBody::Notice(notice) => format!("notice:{}", notes::level_name(notice.level())),
        EventBody::TurnCompleted(completed) => format!(
            "turn_completed:{}",
            completed.status().as_str_name().trim_start_matches("TURN_STATUS_").to_lowercase()
        ),
        EventBody::SessionExited(exited) => format!("session_exited:{}", exited.reason),
        EventBody::Checkpoint(checkpoint) if checkpoint.restored => "restored".to_string(),
        EventBody::Checkpoint(checkpoint) => format!("checkpoint:{}", notes::kind_name(checkpoint.kind())),
        EventBody::Raw(raw) => format!("raw:{}", raw.native_type),
    }
}

fn kinds(events: &[pb::AgentEvent]) -> Vec<String> {
    events.iter().map(kind).collect()
}

fn has(events: &[pb::AgentEvent], wanted: &str) -> bool {
    events.iter().any(|event| kind(event) == wanted)
}

/// The `turn_completed` events.
fn completed(events: &[pb::AgentEvent]) -> Vec<&pb::TurnCompleted> {
    events
        .iter()
        .filter_map(|event| match &event.body {
            Some(EventBody::TurnCompleted(completed)) => Some(completed),
            _ => None,
        })
        .collect()
}

/// The texts of the notices of a level.
fn notices(events: &[pb::AgentEvent], level: pb::NoticeLevel) -> Vec<String> {
    events
        .iter()
        .filter_map(|event| match &event.body {
            Some(EventBody::Notice(notice)) if notice.level() == level => Some(notice.text.clone()),
            _ => None,
        })
        .collect()
}

/// The prompts that started a turn, in the order of the turns.
fn delivered(events: &[pb::AgentEvent]) -> Vec<String> {
    events
        .iter()
        .filter_map(|event| match &event.body {
            Some(EventBody::TurnStarted(started)) => Some(started.prompt_id.clone()),
            _ => None,
        })
        .collect()
}

/// The lines of a fixture file, as JSON.
fn fixture_lines(name: &str, kind: &str) -> Vec<Value> {
    std::fs::read_to_string(format!("{FIXTURES}/{name}.{kind}.jsonl"))
        .expect("the fixture")
        .lines()
        .filter(|line| !line.trim().is_empty())
        .map(|line| serde_json::from_str(line).expect("JSON"))
        .collect()
}

/// The lines that the recorder sent in a fixture.
fn fixture_sent(name: &str) -> Vec<Value> {
    fixture_lines(name, "sent")
        .iter()
        .map(|entry| serde_json::from_str(entry["line"].as_str().expect("a line")).expect("JSON"))
        .collect()
}

/// The frames that the agent printed in a fixture.
fn fixture_frames(name: &str) -> Vec<Value> {
    fixture_lines(name, "frames")
        .into_iter()
        .filter_map(|mut entry| entry.get_mut("json").map(Value::take))
        .collect()
}

// ------------------------------------------------------------- one turn

#[tokio::test(flavor = "multi_thread")]
async fn e37_a_whole_turn_of_the_fixture_text() {
    let w = World::new("text", "").await;
    let (workspace, folder) = w.workspace("alpha").await;
    let created = w.chat_with(&workspace.workspace_id, "", "", "").await;
    assert_eq!((created.account.as_str(), created.agent.as_str()), ("a", "claude"));
    assert_eq!(created.state, SessionState::Exited as i32, "a new chat has no process");
    assert_eq!((created.last_seq, created.title.as_str()), (0, ""));
    let chat_id = created.chat_id;

    let prompt_id = w.send(&chat_id, "Say ready\nand nothing else").await;
    w.turns(&chat_id, 1).await;
    let events = w
        .wait(&chat_id, "the checkpoint of the turn end", |events| has(events, "checkpoint:turn_end"))
        .await;
    assert_eq!(events, w.events(&chat_id).await, "a subscribe and read_events give the same list");
    assert_eq!(
        kinds(&events),
        [
            "prompt:accepted",
            "state:starting",
            "checkpoint:before_prompt",
            "turn_started",
            "prompt:delivered",
            "item_completed:user_message",
            "state:running",
            "session_started",
            "ratelimit_updated",
            "item_completed:assistant_text",
            "usage_updated",
            "usage_updated",
            "turn_completed:completed",
            "state:idle",
            "checkpoint:turn_end",
        ]
    );
    let turn_started = &events[3];
    assert!(events[3..14].iter().all(|event| event.turn_id == turn_started.turn_id));
    // The two checkpoints are around the turn: no turn is open at their notes.
    assert!(events[2].turn_id.is_empty() && events[14].turn_id.is_empty());
    assert!(matches!(&turn_started.body, Some(EventBody::TurnStarted(started)) if started.prompt_id == prompt_id));

    // The chat row, and the chat on the `host` stream.
    let session_id = fixture_frames("text")
        .iter()
        .find_map(|frame| (frame["subtype"] == "init").then(|| frame["session_id"].as_str().expect("an ID").to_string()))
        .expect("an init frame");
    let row = w.stored(|s| s.chat(&chat_id)).expect("the chat");
    assert_eq!(row.native_session_id, session_id);
    assert_eq!(row.last_seq, events.len() as u64);
    assert_eq!(row.title, "Say ready", "the first line of the first prompt");
    assert_eq!(row.active_ms, events.last().expect("events").ts_ms);
    let listed = w.listed(&chat_id);
    assert_eq!(listed.state, SessionState::Idle as i32);
    assert_eq!((listed.queued, listed.pending_approvals), (0, 0));
    assert_eq!((listed.title.as_str(), listed.native_session_id.as_str()), ("Say ready", session_id.as_str()));

    // The row of the turn: the place of its note, and the number of its first event.
    let turns = w.stored(|s| s.chat_turns(&chat_id, 1, 99));
    assert_eq!(turns.len(), 1);
    assert_eq!((turns[0].turn_no, &turns[0].turn_id), (1, &turn_started.turn_id));
    assert_eq!(turns[0].first_seq, turn_started.seq);
    let place = turn_started.raw_ref.as_ref().expect("a place");
    assert_eq!((turns[0].segment, turns[0].offset), (place.segment, place.offset));
    assert_eq!(turns[0].decoder_version, DECODER_VERSION);
    // The state is the one before the note: a decoder made from it gives
    // the events of the turn again.
    let mut decoder = Decoder::from_state(&turns[0].decoder_state).expect("the state");
    let again: Vec<pb::AgentEvent> = w
        .journal(&chat_id)
        .iter()
        .filter(|record| (record.at.segment, record.at.offset) >= (place.segment, place.offset))
        .flat_map(|record| decoder.push(record.source, record.ts_ms, &record.payload, Some(record.at)))
        .filter(|event| event.raw_ref.is_some())
        .collect();
    assert_eq!(kinds(&again), kinds(&events[3..]));
    let prompt = w.stored(|s| s.chat_prompt(&chat_id, &prompt_id)).expect("the prompt");
    assert_eq!(prompt.state, PromptState::Delivered);

    // The usage rows of the turn.
    let usage = w.stored(|s| s.usage_turns_of(&chat_id));
    assert_eq!(usage.len(), 1);
    assert_eq!((usage[0].turn_id.as_str(), usage[0].status.as_str()), (turn_started.turn_id.as_str(), "completed"));
    assert_eq!((usage[0].account.as_str(), usage[0].workspace_id.as_str()), ("a", workspace.workspace_id.as_str()));
    assert_eq!(usage[0].agent_version, "2.1.322");
    assert!(usage[0].output.is_some_and(|output| output > 0));
    assert_eq!(w.stored(|s| s.limit_samples_of(&chat_id)).len(), 1);

    // The journal: every line that was sent, and no partial frame.
    let records = w.journal(&chat_id);
    assert!(
        records
            .iter()
            .all(|record| !String::from_utf8_lossy(&record.payload).contains("\"stream_event\""))
    );
    let sent = w.sent(&chat_id);
    assert_eq!(sent.len(), 2);
    assert_eq!(sent[0]["request"]["subtype"], "initialize");
    assert_eq!(
        sent[1],
        json!({ "type": "user", "message": { "role": "user", "content": [{ "type": "text", "text": "Say ready\nand nothing else" }] } })
    );
    let process = &w.notes(&chat_id)[1];
    assert_eq!((&process["pitwall"], &process["resume"], &process["account"]), (&json!("process"), &json!(false), &json!("a")));

    // How the process was started.
    let starts = w.starts();
    assert_eq!(starts.len(), 1);
    let argv: Vec<&str> = starts[0]["argv"]
        .as_array()
        .expect("a list")
        .iter()
        .map(|arg| arg.as_str().expect("text"))
        .collect();
    assert_eq!(
        argv[..9],
        [
            "--input-format",
            "stream-json",
            "--output-format",
            "stream-json",
            "--verbose",
            "--include-partial-messages",
            "--permission-prompt-tool",
            "stdio",
            "--append-system-prompt",
        ]
    );
    assert_eq!(argv.len(), 10, "no model, no effort, no resume: {argv:?}");
    assert!(argv[9].starts_with(&format!(
        "You work in a git worktree of the project \"alpha\", on the branch {}, made from origin/main.\n",
        workspace.branch
    )));
    assert!(argv[9].contains(&format!("$PITWALL_PORT ({})", workspace.port_base)));
    assert_eq!(starts[0]["cwd"], json!(folder), "the folder of the workspace");
    assert_eq!(starts[0]["config_dir"], Value::Null, "account a: CLAUDE_CONFIG_DIR is not set");
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e37_the_account_the_model_and_the_effort_of_a_chat_reach_the_process() {
    let w = World::new("text", "").await;
    let (workspace, _) = w.folder_workspace("plain").await;
    let id = &workspace.workspace_id;
    // No account of the organization: the alias a.
    assert_eq!(w.chat_with(id, "", "", "").await.account, "a");
    let mut organization = w.stored(|s| s.first_organization());
    for (name, agent) in [("codex one", "codex"), ("b", "claude"), ("c", "claude")] {
        organization.accounts.push(pb::AgentAccount {
            account_id: new_id(),
            agent: agent.to_string(),
            name: name.to_string(),
        });
    }
    let update = Body::UpdateOrganization(pb::UpdateOrganization {
        organization: Some(organization),
    });
    assert!(w.run(update).await.is_ok());
    // With no account: the first one of the organization for claude.
    let chat = w.chat_with(id, "", "opus", "high").await;
    assert_eq!((chat.account.as_str(), chat.model.as_str(), chat.effort.as_str()), ("b", "opus", "high"));
    assert_eq!(w.chat_with(id, "a", "", "").await.account, "a");
    assert_eq!(w.chat_with(id, "c", "", "").await.account, "c");
    let create = |workspace_id: &str, account: &str, model: &str| {
        Body::CreateChat(pb::CreateChat {
            workspace_id: workspace_id.to_string(),
            account: account.to_string(),
            model: model.to_string(),
            effort: String::new(),
        })
    };
    assert_eq!(w.refused(create(id, "codex one", "")).await, ErrorCode::NotFound as i32);
    assert_eq!(w.refused(create(id, "z", "")).await, ErrorCode::NotFound as i32);
    assert_eq!(w.refused(create(&new_id(), "", "")).await, ErrorCode::NotFound as i32);
    assert_eq!(w.refused(create(id, "", "--resume")).await, ErrorCode::InvalidArgument as i32);

    w.send(&chat.chat_id, "go").await;
    w.turns(&chat.chat_id, 1).await;
    let starts = w.starts();
    let argv: Vec<&str> = starts[0]["argv"]
        .as_array()
        .expect("a list")
        .iter()
        .map(|arg| arg.as_str().expect("text"))
        .collect();
    assert_eq!(argv[8..13], ["--model", "opus", "--effort", "high", "--append-system-prompt"]);
    assert_eq!(
        argv[13],
        "You work in the folder of the project \"plain\". It is not a git repository.\n\
         The folder .context/ is for notes, plans and files that must not be committed. Git ignores it. \
         Files that the user attached are in .context/attachments/."
    );
    assert_eq!(starts[0]["config_dir"], json!(w.top.join("home/.claude-b")), "account b: its own config folder");
    // A plain folder has no checkpoint, and that is no notice.
    let events = w.latest(&chat.chat_id).await;
    assert!(!kinds(&events).iter().any(|kind| kind.starts_with("checkpoint") || kind.starts_with("notice")));
    w.stop().await;
}
