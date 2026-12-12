//! Tests of card E37: the session manager, with a real registry, a real
//! store and the real `git`. `claude` is a wrapper script around the replay
//! agent of `tests/claude-stream/`, or a small script agent. The real
//! `claude` never runs here. CONTRACTS-3.md sections 3, 5.6, 6, 7, 8 and 11.
//! The tests of the checkpoint commands (card E38) are at the end.

mod common;

use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use bastion_agent::claude::decode::{DECODER_VERSION, Decoder};
use bastion_agent::{RecordRef, Source, journal, notes};
use bastion_core::Paths;
use bastion_core::limits::{
    AGENT_INIT_WAIT, AGENT_KILL_WAIT, AGENT_PROCESSES_MAX, AGENT_STOP_WAIT, AGENTS_STOP_MAX, ATTACHMENT_IMAGE_MAX_BYTES, CHATS_MAX,
    JOURNAL_SEGMENT_MAX_BYTES, PROMPT_BLOCKS_MAX, PROMPT_PREVIEW_MAX_BYTES, PROMPT_QUEUE_MAX, READ_EVENTS_MAX_BYTES,
    SESSION_EVENT_MAX_BYTES, SESSION_REPLAY_TURNS, SESSION_RESET_MAX_BYTES, SESSION_SUBSCRIBER_QUEUE,
};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::agent_event::Body as EventBody;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::prompt_block::Block;
use bastion_protocol::pb::{ErrorCode, PromptState, ResetReason, SessionState};
use bastion_store::{SharedStore, Store};
use bastion_term::registry::{Registry, RegistryOptions, SessionSubscription, Upper};
use bastion_work::engine::{Engine, EngineOptions, restart_place};
use common::{git, repo, with_origin, write};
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
if "-p" in sys.argv:
    # The limit probe (CONTRACTS-3.md 17.1): one line in, one result out, no log.
    sys.stdin.readline()
    emit({"type": "result", "subtype": "success", "result": ""})
    sys.exit(0)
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
            "#!/bin/sh\nBASTION_FAKE_ARGV='{top}/argv.jsonl' exec python3 '{REPLAY}' --fixture {fixture} {flags} \"$@\"\n",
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
            ..Default::default()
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

    fn stored<T>(&self, call: impl FnOnce(&Store) -> bastion_store::Result<T>) -> T {
        call(&self.store.lock().expect("lock")).expect("the store")
    }

    async fn chat_with(&self, workspace_id: &str, account: &str, model: &str, effort: &str) -> pb::Chat {
        let create = Body::CreateChat(pb::CreateChat {
            workspace_id: workspace_id.to_string(),
            account: account.to_string(),
            model: model.to_string(),
            effort: effort.to_string(),
            ..Default::default()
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
            steer: false,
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
            pb::ItemKind::ToolCall => format!(
                "{kind}:{}",
                item.status().as_str_name().trim_start_matches("TOOL_STATUS_").to_lowercase()
            ),
            _ => kind,
        }
    };
    match event.body.as_ref().expect("a body") {
        EventBody::SessionStarted(_) => "session_started".to_string(),
        EventBody::SessionState(state) => format!(
            "state:{}",
            state.state().as_str_name().trim_start_matches("SESSION_STATE_").to_lowercase()
        ),
        EventBody::TurnStarted(_) => "turn_started".to_string(),
        EventBody::Prompt(prompt) => format!(
            "prompt:{}",
            prompt.state().as_str_name().trim_start_matches("PROMPT_STATE_").to_lowercase()
        ),
        EventBody::ItemStarted(started) => format!("item_started:{}", status(&started.item)),
        EventBody::ItemDelta(_) => "item_delta".to_string(),
        EventBody::ItemUpdated(updated) => format!("item_updated:{}", status(&updated.item)),
        EventBody::ItemCompleted(completed) => format!("item_completed:{}", status(&completed.item)),
        EventBody::ApprovalRequested(_) => "approval_requested".to_string(),
        EventBody::ApprovalResolved(resolved) => format!(
            "approval_resolved:{}",
            resolved
                .outcome()
                .as_str_name()
                .trim_start_matches("APPROVAL_OUTCOME_")
                .to_lowercase()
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
        EventBody::NestedRun(_) => "nested_run".to_string(),
        EventBody::StartSteps(_) => "start_steps".to_string(),
        EventBody::ApiRetry(_) => "api_retry".to_string(),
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
    // CONTRACTS-12.md 9.6: the line of part 3 is the one of the mode ASK.
    let ask = Body::SetApprovalMode(pb::SetApprovalMode {
        agent: "claude".into(),
        mode: pb::ApprovalMode::Ask as i32,
    });
    assert!(matches!(w.run(ask).await, Ok(Outcome::ApprovalModes(_))));
    let (workspace, folder) = w.workspace("alpha").await;
    let created = w.chat_with(&workspace.workspace_id, "", "", "").await;
    assert_eq!((created.account.as_str(), created.agent.as_str()), ("a", "claude"));
    assert_eq!(created.state, SessionState::Exited as i32, "a new chat has no process");
    assert_eq!((created.last_seq, created.title.as_str()), (0, ""));
    let chat_id = created.chat_id;

    let prompt_id = w.send(&chat_id, "Say ready\nand nothing else").await;
    w.turns(&chat_id, 1).await;
    let events = w
        .wait(&chat_id, "the checkpoint of the turn end", |events| {
            has(events, "checkpoint:turn_end")
        })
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
            // CONTRACTS-12.md 2.3: the steps of the start, before the first reply.
            "start_steps",
            "item_completed:assistant_text",
            "usage_updated",
            "usage_updated",
            "turn_completed:completed",
            "state:idle",
            "checkpoint:turn_end",
        ]
    );
    let turn_started = &events[3];
    assert!(events[3..15].iter().all(|event| event.turn_id == turn_started.turn_id));
    // The two checkpoints are around the turn: no turn is open at their notes.
    assert!(events[2].turn_id.is_empty() && events[15].turn_id.is_empty());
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
    assert_eq!(
        (listed.title.as_str(), listed.native_session_id.as_str()),
        ("Say ready", session_id.as_str())
    );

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
    assert_eq!(
        (usage[0].turn_id.as_str(), usage[0].status.as_str()),
        (turn_started.turn_id.as_str(), "completed")
    );
    assert_eq!(
        (usage[0].account.as_str(), usage[0].workspace_id.as_str()),
        ("a", workspace.workspace_id.as_str())
    );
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
    assert_eq!(
        (&process["bastion"], &process["resume"], &process["account"]),
        (&json!("process"), &json!(false), &json!("a"))
    );

    // How the process was started.
    let starts = w.starts();
    assert_eq!(starts.len(), 1);
    let mut argv: Vec<&str> = starts[0]["argv"]
        .as_array()
        .expect("a list")
        .iter()
        .map(|arg| arg.as_str().expect("text"))
        .collect();
    // CONTRACTS-12.md 9.6 (card E1203c): `ASK` says `default` right after
    // `--permission-prompt-tool stdio`; the line of part 3 is the rest.
    assert_eq!(argv[8..10], ["--permission-mode", "default"]);
    argv.drain(8..10);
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
    // CONTRACTS-3.md third version, 16.3: the two flags of the tool hub.
    // CONTRACTS-12.md section 3: the debug flags of the process at the end.
    assert_eq!(argv.len(), 17, "no model, no effort, no resume: {argv:?}");
    assert_eq!(argv[14..16], ["--debug=hooks,mcp,startup", "--debug-file"]);
    assert_eq!(argv[10], "--mcp-config");
    let hub: Value = serde_json::from_str(argv[11]).expect("the hub entry is JSON");
    assert_eq!(hub["mcpServers"]["bastion"]["type"], "stdio");
    assert_eq!(argv[12..14], ["--allowedTools", "mcp__bastion"]);
    assert!(argv[9].starts_with(&format!(
        "You work in a git worktree of the project \"alpha\", on the branch {}, made from origin/main.\n",
        workspace.branch
    )));
    assert!(argv[9].contains(&format!("$BASTION_PORT ({})", workspace.port_base)));
    assert_eq!(starts[0]["cwd"], json!(folder), "the folder of the workspace");
    assert_eq!(starts[0]["config_dir"], Value::Null, "account a: CLAUDE_CONFIG_DIR is not set");
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e37_the_account_the_model_and_the_effort_of_a_chat_reach_the_process() {
    let w = World::new("text", "").await;
    // CONTRACTS-12.md 9.6: the line of part 3 is the one of the mode ASK.
    let ask = Body::SetApprovalMode(pb::SetApprovalMode {
        agent: "claude".into(),
        mode: pb::ApprovalMode::Ask as i32,
    });
    assert!(matches!(w.run(ask).await, Ok(Outcome::ApprovalModes(_))));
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
    assert_eq!(
        (chat.account.as_str(), chat.model.as_str(), chat.effort.as_str()),
        ("b", "opus", "high")
    );
    assert_eq!(w.chat_with(id, "a", "", "").await.account, "a");
    assert_eq!(w.chat_with(id, "c", "", "").await.account, "c");
    let create = |workspace_id: &str, account: &str, model: &str| {
        Body::CreateChat(pb::CreateChat {
            workspace_id: workspace_id.to_string(),
            account: account.to_string(),
            model: model.to_string(),
            effort: String::new(),
            ..Default::default()
        })
    };
    assert_eq!(w.refused(create(id, "codex one", "")).await, ErrorCode::NotFound as i32);
    assert_eq!(w.refused(create(id, "z", "")).await, ErrorCode::NotFound as i32);
    assert_eq!(w.refused(create(&new_id(), "", "")).await, ErrorCode::NotFound as i32);
    assert_eq!(w.refused(create(id, "", "--resume")).await, ErrorCode::InvalidArgument as i32);

    w.send(&chat.chat_id, "go").await;
    w.turns(&chat.chat_id, 1).await;
    let starts = w.starts();
    let mut argv: Vec<&str> = starts[0]["argv"]
        .as_array()
        .expect("a list")
        .iter()
        .map(|arg| arg.as_str().expect("text"))
        .collect();
    // CONTRACTS-12.md 9.6 (card E1203c): `ASK` says `default`.
    assert_eq!(argv[8..10], ["--permission-mode", "default"]);
    argv.drain(8..10);
    assert_eq!(argv[8..13], ["--model", "opus", "--effort", "high", "--append-system-prompt"]);
    assert_eq!(
        argv[13],
        "You work in the folder of the project \"plain\". It is not a git repository.\n\
         The folder .context/ is for notes, plans and files that must not be committed. Git ignores it. \
         Files that the user attached are in .context/attachments/."
    );
    assert_eq!(
        starts[0]["config_dir"],
        json!(w.top.join("home/.claude-b")),
        "account b: its own config folder"
    );
    // A plain folder has no checkpoint, and that is no notice.
    let events = w.latest(&chat.chat_id).await;
    assert!(
        !kinds(&events)
            .iter()
            .any(|kind| kind.starts_with("checkpoint") || kind.starts_with("notice"))
    );
    w.stop().await;
}

// ------------------------------------------------------------ approvals

fn answer(chat_id: &str, request_id: &str, decision: pb::ApprovalOption, message: &str) -> Body {
    Body::AnswerApproval(pb::AnswerApproval {
        chat_id: chat_id.to_string(),
        request_id: request_id.to_string(),
        decision: decision as i32,
        message: message.to_string(),
        ..Default::default()
    })
}

/// Waits for the approval request of a chat and returns its event.
async fn approval_of(w: &World, chat_id: &str) -> pb::AgentEvent {
    let events = w
        .wait(chat_id, "an approval request", |events| has(events, "approval_requested"))
        .await;
    events
        .into_iter()
        .find(|event| matches!(event.body, Some(EventBody::ApprovalRequested(_))))
        .expect("the request")
}

fn request_id_of(event: &pb::AgentEvent) -> String {
    match &event.body {
        Some(EventBody::ApprovalRequested(requested)) => requested.request_id.clone(),
        other => panic!("not an approval request: {other:?}"),
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e37_an_approval_that_the_owner_allows() {
    let w = World::new("allow", "").await;
    let (workspace, _) = w.folder_workspace("plain").await;
    let chat_id = w.chat(&workspace.workspace_id).await;
    w.send(&chat_id, "Write the file").await;
    let requested = approval_of(&w, &chat_id).await;
    let request_id = request_id_of(&requested);
    let Some(EventBody::ApprovalRequested(request)) = &requested.body else {
        panic!("not a request");
    };
    assert_eq!(request.tool_name, "Write");
    assert_eq!(
        request.options,
        [pb::ApprovalOption::AllowOnce as i32, pb::ApprovalOption::Deny as i32]
    );
    let waiting = w.listed(&chat_id);
    assert_eq!((waiting.state, waiting.pending_approvals), (SessionState::RequiresAction as i32, 1));

    // Only "allow once" and "deny" are answers (section 8 rule 3).
    for decision in [pb::ApprovalOption::AllowSession, pb::ApprovalOption::Unspecified] {
        assert_eq!(
            w.refused(answer(&chat_id, &request_id, decision, "")).await,
            ErrorCode::InvalidArgument as i32
        );
    }
    assert_eq!(
        w.refused(answer(&new_id(), &request_id, pb::ApprovalOption::AllowOnce, "")).await,
        ErrorCode::NotFound as i32
    );
    // A request that is not pending: done, and nothing changes.
    w.done(answer(&chat_id, "no-such-request", pb::ApprovalOption::Deny, "")).await;
    assert_eq!(w.sent(&chat_id).len(), 2, "initialize and the prompt");

    // Two devices press at the same moment: the first one counts.
    let (first, second) = tokio::join!(
        w.run(answer(&chat_id, &request_id, pb::ApprovalOption::AllowOnce, "")),
        w.run(answer(&chat_id, &request_id, pb::ApprovalOption::AllowOnce, ""))
    );
    assert!(matches!((first, second), (Ok(Outcome::Done(_)), Ok(Outcome::Done(_)))));
    let events = w.turns(&chat_id, 1).await;
    // A late answer of another device changes nothing.
    w.done(answer(&chat_id, &request_id, pb::ApprovalOption::Deny, "too late")).await;
    assert_eq!(w.latest(&chat_id).await.len(), events.len());

    // The line that the agent got is the one of the fixture.
    let sent = w.sent(&chat_id);
    assert_eq!(sent.len(), 3, "one answer: {sent:?}");
    assert_eq!(sent[2], fixture_sent("allow")[2]);
    // The note is before the line.
    let records = w.journal(&chat_id);
    let line = records
        .iter()
        .position(|record| record.source == Source::Sent && String::from_utf8_lossy(&record.payload).contains("updatedInput"))
        .expect("the line");
    let note: Value = serde_json::from_slice(&records[line - 1].payload).expect("JSON");
    // With the key `choice`, empty, as for every kind (CONTRACTS-5.md 9.1
    // rule 5, section 22; card E61).
    assert_eq!(
        note,
        json!({ "bastion": "approval", "request_id": request_id, "outcome": "allow_once", "by": "user", "choice": "" })
    );
    assert_eq!(
        kinds(&events)
            .iter()
            .filter(|kind| kind.starts_with("approval") || kind.contains("tool_call") || kind.starts_with("state:"))
            .collect::<Vec<_>>(),
        [
            "state:starting",
            "state:running",
            "item_completed:tool_call:running",
            "approval_requested",
            "item_updated:tool_call:awaiting_approval",
            "state:requires_action",
            "approval_resolved:allow_once",
            "item_updated:tool_call:running",
            "state:running",
            "item_completed:tool_call:completed",
            "state:idle",
        ]
    );
    let done = w.listed(&chat_id);
    assert_eq!((done.state, done.pending_approvals), (SessionState::Idle as i32, 0));
    let tools = w.stored(|s| s.tool_calls_of(&chat_id));
    assert_eq!(tools.len(), 1);
    assert_eq!(
        (tools[0].tool.as_str(), tools[0].status.as_str(), tools[0].approval.as_deref()),
        ("Write", "completed", Some("allow_once"))
    );
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e37_an_approval_that_the_owner_denies() {
    let w = World::new("deny", "").await;
    let (workspace, _) = w.folder_workspace("plain").await;
    let chat_id = w.chat(&workspace.workspace_id).await;
    w.send(&chat_id, "Write the file").await;
    let request_id = request_id_of(&approval_of(&w, &chat_id).await);
    w.done(answer(&chat_id, &request_id, pb::ApprovalOption::Deny, "The person said no."))
        .await;
    let events = w.turns(&chat_id, 1).await;
    assert_eq!(w.sent(&chat_id)[2], fixture_sent("deny")[2], "the line of the fixture");
    assert!(has(&events, "approval_resolved:deny") && has(&events, "item_completed:tool_call:declined"));
    assert_eq!(w.stored(|s| s.tool_calls_of(&chat_id))[0].approval.as_deref(), Some("deny"));

    // With no message, the agent is told the sentence of the contract.
    let other = w.chat(&workspace.workspace_id).await;
    w.send(&other, "Write the file").await;
    let request_id = request_id_of(&approval_of(&w, &other).await);
    w.done(answer(&other, &request_id, pb::ApprovalOption::Deny, "")).await;
    w.turns(&other, 1).await;
    assert_eq!(
        w.sent(&other)[2]["response"]["response"],
        json!({ "behavior": "deny", "message": "The user denied this tool use." })
    );
    w.stop().await;
}

// ------------------------------------------------- interrupt, the stream

/// Waits until an item of the chat streams and its text stands still: the
/// replay of `interrupt` then waits for the interrupt line.
async fn streaming(w: &World, chat_id: &str) -> Vec<pb::AgentEvent> {
    let deadline = Instant::now() + PATIENCE;
    let mut before = Vec::new();
    loop {
        let open = w.subscribe(chat_id, None).await.open;
        if !open.is_empty() && open == before {
            return open;
        }
        before = open;
        assert!(Instant::now() < deadline, "no item ever streamed");
        tokio::time::sleep(Duration::from_millis(150)).await;
    }
}

fn interrupt(chat_id: &str, cancel_queued: bool) -> Body {
    Body::InterruptChat(pb::InterruptChat {
        chat_id: chat_id.to_string(),
        cancel_queued,
    })
}

#[tokio::test(flavor = "multi_thread")]
async fn e37_an_interrupt_ends_the_turn_and_a_late_subscriber_gets_the_text_so_far() {
    let w = World::new("interrupt", "").await;
    let (workspace, _) = w.folder_workspace("plain").await;
    let chat_id = w.chat(&workspace.workspace_id).await;
    // With no turn: done, and nothing is written.
    w.done(interrupt(&chat_id, false)).await;
    assert!(w.journal(&chat_id).is_empty());
    assert_eq!(w.refused(interrupt(&new_id(), false)).await, ErrorCode::NotFound as i32);

    // This subscriber is there from the start: it sees each piece.
    let mut early = w.subscribe(&chat_id, None).await;
    w.send(&chat_id, "Count to 400").await;
    let open = streaming(&w, &chat_id).await;
    let mut pieces = String::new();
    let mut live_stored = Vec::new();
    while let Ok(event) = early.events.try_recv() {
        match &event.body {
            Some(EventBody::ItemDelta(delta)) => {
                assert_eq!((event.seq, &event.raw_ref), (0, &None), "transient");
                assert_eq!(delta.offset, pieces.len() as u64, "the offset is the bytes before");
                pieces.push_str(&delta.text);
            }
            Some(EventBody::ItemStarted(_)) => assert_eq!(event.seq, 0),
            // CONTRACTS-12.md 2.3: the steps of the start, transient.
            Some(EventBody::StartSteps(_)) if event.seq == 0 => {}
            _ => live_stored.push(event),
        }
    }
    assert!(pieces.starts_with("1\n2\n3\n"), "{pieces:?}");
    // The late one gets the item and its text so far, in one piece (rule 5).
    assert_eq!(open.len(), 2, "{:?}", kinds(&open));
    assert_eq!(kind(&open[0]), "item_started:assistant_text");
    let Some(EventBody::ItemDelta(so_far)) = &open[1].body else {
        panic!("not a delta");
    };
    assert_eq!((so_far.text.as_str(), so_far.offset, so_far.cut), (pieces.as_str(), 0, false));
    assert_eq!(so_far.channel, pb::DeltaChannel::Text as i32);
    assert!(
        open.iter()
            .all(|event| event.seq == 0 && event.raw_ref.is_none() && event.item_id == open[0].item_id)
    );
    // The stored events came live with their numbers, in order, with no gap.
    assert_eq!(live_stored, w.latest(&chat_id).await);

    // Two prompts wait. The interrupt takes them out of the queue.
    let (second, third) = (w.send(&chat_id, "two").await, w.send(&chat_id, "three").await);
    assert_eq!(w.listed(&chat_id).queued, 2);
    w.done(interrupt(&chat_id, true)).await;
    let events = w.turns(&chat_id, 1).await;
    assert_eq!(completed(&events)[0].status(), pb::TurnStatus::Interrupted);
    assert_eq!(kinds(&events).iter().filter(|kind| *kind == "prompt:cancelled").count(), 2);
    for prompt_id in [&second, &third] {
        assert_eq!(
            w.stored(|s| s.chat_prompt(&chat_id, prompt_id)).expect("the prompt").state,
            PromptState::Cancelled
        );
    }
    let sent = w.sent(&chat_id);
    assert_eq!(sent.len(), 3);
    assert_eq!(sent[2]["request"]["subtype"], "interrupt");
    assert_eq!(
        (&sent[2]["type"], sent[2].as_object().map(|line| line.len())),
        (&json!("control_request"), Some(3))
    );
    // A second interrupt of the same turn writes nothing more.
    w.done(interrupt(&chat_id, false)).await;
    assert_eq!(w.sent(&chat_id).len(), 3);
    let idle = w.listed(&chat_id);
    assert_eq!((idle.state, idle.queued), (SessionState::Idle as i32, 0));
    assert!(w.subscribe(&chat_id, None).await.open.is_empty(), "the item that was left is gone");

    // The process lives on: the next prompt runs on it.
    w.send(&chat_id, "after").await;
    let events = w.turns(&chat_id, 2).await;
    assert_eq!(completed(&events)[1].status(), pb::TurnStatus::Completed);
    assert_eq!(w.starts().len(), 1, "one process for both turns");
    w.stop().await;
}

// ------------------------------------------------------------ the queue

fn cancel(chat_id: &str, prompt_id: &str) -> Body {
    Body::CancelPrompt(pb::CancelPrompt {
        chat_id: chat_id.to_string(),
        prompt_id: prompt_id.to_string(),
    })
}

#[tokio::test(flavor = "multi_thread")]
async fn e37_prompts_that_come_while_a_turn_runs_wait_and_run_in_order() {
    let w = World::new("allow", "--loop").await;
    let (workspace, _) = w.folder_workspace("plain").await;
    let chat_id = w.chat(&workspace.workspace_id).await;
    let first = w.send(&chat_id, "one").await;
    // The turn waits for an approval: it runs for as long as the test wants.
    let request_id = request_id_of(&approval_of(&w, &chat_id).await);
    let second = w.send(&chat_id, "two").await;
    let third = w.send(&chat_id, "three").await;
    let fourth = w.send(&chat_id, "four").await;
    assert_eq!(w.listed(&chat_id).queued, 3);
    assert_eq!(
        delivered(&w.latest(&chat_id).await),
        std::slice::from_ref(&first),
        "nothing is sent into a running turn"
    );

    // The same prompt again, after a cut of the connection: nothing changes.
    let before = w.latest(&chat_id).await.len();
    let again = w.send_blocks(&chat_id, &second, vec![text("two")]).await.expect("a repeat");
    assert_eq!((again.state, again.turn_id.as_str()), (PromptState::Accepted as i32, ""));
    let again = w.send_blocks(&chat_id, &first, vec![text("one")]).await.expect("a repeat");
    assert_eq!(again.state, PromptState::Delivered as i32);
    assert_eq!(again.turn_id, w.stored(|s| s.chat_turns(&chat_id, 1, 1))[0].turn_id);
    assert_eq!((w.latest(&chat_id).await.len(), w.listed(&chat_id).queued), (before, 3));

    // `cancel_prompt`.
    w.done(cancel(&chat_id, &third)).await;
    w.done(cancel(&chat_id, &third)).await;
    assert_eq!(
        w.refused(cancel(&chat_id, &first)).await,
        ErrorCode::FailedPrecondition as i32,
        "it was delivered"
    );
    assert_eq!(w.refused(cancel(&chat_id, &new_id())).await, ErrorCode::NotFound as i32);
    assert_eq!(w.listed(&chat_id).queued, 2);
    assert_eq!(
        kinds(&w.latest(&chat_id).await)
            .iter()
            .filter(|kind| *kind == "prompt:cancelled")
            .count(),
        1
    );

    // The queue has `PROMPT_QUEUE_MAX` places.
    let mut filled = Vec::new();
    for _ in 2..PROMPT_QUEUE_MAX {
        filled.push(w.send(&chat_id, "more").await);
    }
    let one_more = w
        .send_blocks(&chat_id, &new_id(), vec![text("too many")])
        .await
        .expect_err("the queue is full");
    assert_eq!(one_more.code, ErrorCode::LimitExceeded as i32);
    for prompt_id in &filled {
        w.done(cancel(&chat_id, prompt_id)).await;
    }

    // What a prompt must be (7.2).
    let attachment = |path: &str| pb::PromptBlock {
        block: Some(Block::Attachment(pb::Attachment {
            path: path.to_string(),
            media_type: "image/png".to_string(),
        })),
    };
    for bad in [
        vec![],
        vec![pb::PromptBlock { block: None }],
        vec![text("x"); 51],
        vec![text(&"x".repeat(524_289))],
        vec![attachment(".context/attachments/1/missing.png")],
        vec![attachment("notes.txt")],
        vec![attachment(".context/attachments/../../notes.txt")],
    ] {
        let refused = w.send_blocks(&chat_id, &new_id(), bad).await.expect_err("a bad prompt");
        assert_eq!(refused.code, ErrorCode::InvalidArgument as i32);
    }
    let refused = w.send_blocks(&chat_id, "not-an-id", vec![text("x")]).await.expect_err("a bad ID");
    assert_eq!(refused.code, ErrorCode::InvalidArgument as i32);
    let refused = w.send_blocks(&new_id(), &new_id(), vec![text("x")]).await.expect_err("no chat");
    assert_eq!(refused.code, ErrorCode::NotFound as i32);

    // The turn ends: the two that wait run one after the other, in order.
    w.done(answer(&chat_id, &request_id, pb::ApprovalOption::AllowOnce, "")).await;
    let events = w.turns(&chat_id, 3).await;
    assert_eq!(delivered(&events), [first, second.clone(), fourth.clone()]);
    let states: Vec<PromptState> = [&second, &third, &fourth]
        .iter()
        .map(|prompt_id| w.stored(|s| s.chat_prompt(&chat_id, prompt_id)).expect("the prompt").state)
        .collect();
    assert_eq!(states, [PromptState::Delivered, PromptState::Cancelled, PromptState::Delivered]);
    assert_eq!(w.listed(&chat_id).queued, 0);
    assert_eq!(w.starts().len(), 1, "one process");
    let turns = w.stored(|s| s.chat_turns(&chat_id, 1, 99));
    assert_eq!(turns.iter().map(|turn| turn.turn_no).collect::<Vec<_>>(), [1, 2, 3]);
    // The replay prints the same totals in each `result`: the two turns
    // that it played again used nothing more, and get no row (5.7).
    assert_eq!(w.stored(|s| s.usage_turns_of(&chat_id)).len(), 1);
    w.stop().await;
}

// ------------------------------------------------ a process that fails

/// The count of frames that the replay of a fixture prints up to the first
/// one that passes `is`.
fn frames_until(fixture: &str, is: impl Fn(&Value) -> bool) -> usize {
    fixture_frames(fixture).iter().position(is).expect("the frame") + 1
}

fn retry(chat_id: &str) -> Body {
    Body::RetryChat(pb::RetryChat {
        chat_id: chat_id.to_string(),
    })
}

fn stop_chat(chat_id: &str) -> Body {
    Body::StopChat(pb::StopChat {
        chat_id: chat_id.to_string(),
    })
}

#[tokio::test(flavor = "multi_thread")]
async fn e37_a_crash_of_the_agent_fails_the_turn_and_the_queue_waits_for_a_retry() {
    let after_request = frames_until("allow", |frame| frame["request"]["subtype"] == "can_use_tool");
    let w = World::new("allow", &format!("--die-after {after_request}")).await;
    let (workspace, _) = w.folder_workspace("plain").await;
    let chat_id = w.chat(&workspace.workspace_id).await;
    let first = w.send(&chat_id, "one").await;
    let second = w.send(&chat_id, "two").await;
    let events = w
        .wait(&chat_id, "the end of the process", |events| has(events, "state:exited"))
        .await;
    let tail: Vec<String> = kinds(&events).into_iter().rev().take(5).rev().collect();
    assert_eq!(
        tail,
        [
            "approval_resolved:expired",
            "item_completed:tool_call:cancelled",
            "turn_completed:failed",
            "session_exited:crashed",
            "state:exited",
        ]
    );
    let failed = completed(&events)[0];
    assert_eq!(
        (failed.status(), failed.error_category.as_str()),
        (pb::TurnStatus::Failed, "process_exit")
    );
    let exited = events
        .iter()
        .find_map(|event| match &event.body {
            Some(EventBody::SessionExited(exited)) => Some(exited.clone()),
            _ => None,
        })
        .expect("the exit");
    assert_eq!((exited.code, exited.signal.as_str()), (Some(3), ""));
    let resolved = events
        .iter()
        .find_map(|event| match &event.body {
            Some(EventBody::ApprovalResolved(resolved)) => Some(resolved.by()),
            _ => None,
        })
        .expect("the approval");
    assert_eq!(resolved, pb::ApprovalBy::ProcessEnd);
    let tools = w.stored(|s| s.tool_calls_of(&chat_id));
    assert_eq!(
        (tools[0].status.as_str(), tools[0].approval.as_deref()),
        ("cancelled", Some("expired"))
    );

    // The queue does not go on by itself after a crash (7.4).
    tokio::time::sleep(Duration::from_millis(400)).await;
    let crashed = w.listed(&chat_id);
    assert_eq!(
        (crashed.state, crashed.queued, crashed.pending_approvals),
        (SessionState::Exited as i32, 1, 0)
    );
    assert_eq!(w.starts().len(), 1);
    assert_eq!(delivered(&w.latest(&chat_id).await), std::slice::from_ref(&first));
    assert_eq!(
        w.stored(|s| s.accepted_chat_prompts(&chat_id))
            .iter()
            .map(|prompt| prompt.prompt_id.as_str())
            .collect::<Vec<_>>(),
        [second.as_str()]
    );

    // `retry_chat` goes on, in the session of the agent.
    w.replay("text", "");
    w.done(retry(&chat_id)).await;
    let events = w.turns(&chat_id, 2).await;
    assert_eq!(delivered(&events), [first, second]);
    assert_eq!(completed(&events)[1].status(), pb::TurnStatus::Completed);
    let starts = w.starts();
    assert_eq!(starts.len(), 2);
    let argv: Vec<&str> = starts[1]["argv"]
        .as_array()
        .expect("a list")
        .iter()
        .map(|arg| arg.as_str().expect("text"))
        .collect();
    let session_id = fixture_frames("allow")
        .iter()
        .find_map(|frame| (frame["subtype"] == "init").then(|| frame["session_id"].as_str().expect("an ID").to_string()))
        .expect("an init frame");
    assert_eq!(argv[argv.len() - 2..], ["--resume", session_id.as_str()]);
    let process: Vec<Value> = w.notes(&chat_id).into_iter().filter(|note| note["bastion"] == "process").collect();
    assert_eq!((&process[0]["resume"], &process[1]["resume"]), (&json!(false), &json!(true)));
    // With no turn and nothing in the queue, a retry does nothing.
    w.done(retry(&chat_id)).await;
    assert_eq!(w.refused(retry(&new_id())).await, ErrorCode::NotFound as i32);
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e37_a_start_that_fails_is_a_notice_and_the_prompt_stays_accepted() {
    let w = World::new("text", "").await;
    let (workspace, _) = w.folder_workspace("plain").await;
    let chat_id = w.chat(&workspace.workspace_id).await;
    let random = w.top.file_name().expect("a name").to_string_lossy().into_owned();

    // The program is not there.
    std::fs::remove_file(w.top.join("claude")).expect("remove");
    let prompt_id = w.send(&chat_id, "one").await;
    let events = w.wait(&chat_id, "a notice", |events| has(events, "notice:error")).await;
    // CONTRACTS-12.md 2.3: the steps of the start that failed.
    assert_eq!(kinds(&events), ["prompt:accepted", "notice:error", "start_steps"]);
    let said = &notices(&events, pb::NoticeLevel::Error)[0];
    assert!(
        said.starts_with("The agent did not start: the agent claude did not start: "),
        "{said}"
    );
    assert!(!said.contains(&random), "a notice of the engine holds no path of the host: {said}");
    let waiting = w.listed(&chat_id);
    assert_eq!((waiting.state, waiting.queued), (SessionState::Exited as i32, 1));
    assert_eq!(
        w.stored(|s| s.chat_prompt(&chat_id, &prompt_id)).expect("the prompt").state,
        PromptState::Accepted
    );

    // The program ends before it answers `initialize`.
    w.claude("#!/bin/sh\necho 'not logged in' >&2\nexit 7\n");
    w.done(retry(&chat_id)).await;
    let events = w
        .wait(&chat_id, "the end of the process", |events| has(events, "state:exited"))
        .await;
    assert_eq!(
        kinds(&events)[3..],
        [
            "state:starting",
            "notice:error",
            "start_steps",
            "session_exited:crashed",
            "state:exited"
        ]
    );
    assert!(notices(&events, pb::NoticeLevel::Error)[1].starts_with("The agent ended before it answered"));
    assert_eq!(w.listed(&chat_id).queued, 1);

    // With the program back, a retry runs the prompt that waited.
    w.replay("text", "");
    w.done(retry(&chat_id)).await;
    let events = w.turns(&chat_id, 1).await;
    assert_eq!(delivered(&events), [prompt_id]);
    w.stop().await;
}

/// The limit probe (CONTRACTS-3.md section 17) through the engine: a send
/// starts one `-p` process with `/usage`, and its windows become rows with
/// the source `probe` and the trigger `turn_start`. The turn end within 30
/// seconds makes no second probe.
#[tokio::test(flavor = "multi_thread")]
async fn lead_a_send_stores_the_windows_of_a_limit_probe() {
    let w = World::new("text", "").await;
    let (workspace, _) = w.folder_workspace("plain").await;
    let chat_id = w.chat(&workspace.workspace_id).await;
    let usage = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../tests/fixtures/limit-probe/usage-b.txt");
    w.claude(&format!(
        // The small call for a chat's title (CONTRACTS-2.md 6.7 rule 8) is no probe.
        "#!/bin/sh\ncase \"$*\" in *--json-schema*) exit 0;; esac\nif [ \"$1\" = -p ]; then echo probe >> '{top}/probes'; BASTION_FAKE_USAGE='{usage}' exec python3 '{REPLAY}' \"$@\"; fi\nexec python3 '{REPLAY}' --fixture text \"$@\"\n",
        top = w.top.display(),
        usage = usage.display(),
    ));
    w.send(&chat_id, "one").await;
    w.turns(&chat_id, 1).await;
    let mut rows = Vec::new();
    for _ in 0..100 {
        rows = w.stored(|s| s.limit_samples_of(&chat_id));
        if rows.iter().any(|row| row.source == "probe") {
            break;
        }
        tokio::time::sleep(std::time::Duration::from_millis(100)).await;
    }
    let probe: Vec<_> = rows.iter().filter(|row| row.source == "probe").collect();
    assert_eq!(
        probe.iter().map(|row| row.window.as_str()).collect::<Vec<_>>(),
        ["Current week (Fable)", "Current week (all models)"],
        "the windows of usage-b.txt: {rows:?}"
    );
    assert!(
        probe
            .iter()
            .all(|row| row.trigger == "turn_start" && row.status == "allowed" && row.resets_at_ms.is_some())
    );
    assert_eq!(probe[1].used_percent, Some(14.0));
    let probes = std::fs::read_to_string(w.top.join("probes")).unwrap_or_default();
    assert_eq!(probes.lines().count(), 1, "one probe in 30 seconds for an account");
    assert_eq!(
        w.stored(|s| s.latest_limits()).iter().filter(|row| row.source == "probe").count(),
        2
    );
    w.stop().await;
}

/// Checker finding M2 (12 Nov): `hub_call` from a device would give it the
/// folder of the workspace on the host. Only the local socket gets the hub.
#[tokio::test(flavor = "multi_thread")]
async fn lead_the_tool_hub_answers_only_on_the_local_socket() {
    let w = World::new("text", "").await;
    let (workspace, _) = w.folder_workspace("plain").await;
    let chat_id = w.chat(&workspace.workspace_id).await;
    let call = || pb::Command {
        command_id: new_id(),
        body: Some(Body::HubCall(pb::HubCall {
            chat_id: chat_id.clone(),
            message: r#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#.to_string(),
        })),
    };
    match w.engine.execute(call(), false).await.result.expect("a result") {
        Outcome::Error(error) => assert_eq!(error.code, ErrorCode::FailedPrecondition as i32),
        other => panic!("a device got an answer of the hub: {other:?}"),
    }
    w.stop().await;
}

/// The owner's `SessionStart` hooks run before the answer to `initialize`.
/// A hook that runs longer than `AGENT_INIT_WAIT` does not fail the start
/// (found by test 13 on the 14, 12 Nov). This test takes 65 seconds: the
/// hook runs longer than `AGENT_INIT_WAIT`.
#[tokio::test(flavor = "multi_thread")]
async fn lead_a_slow_hook_of_the_owner_does_not_fail_the_start() {
    let w = World::new("text", "").await;
    let (workspace, _) = w.folder_workspace("plain").await;
    let chat_id = w.chat(&workspace.workspace_id).await;
    w.claude(
        r#"#!/usr/bin/env python3
import json, sys, time
def emit(frame):
    sys.stdout.write(json.dumps(frame) + "\n")
    sys.stdout.flush()
if "-p" in sys.argv:
    sys.stdin.readline()
    emit({"type": "result", "subtype": "success", "result": ""})
    sys.exit(0)
for line in sys.stdin:
    got = json.loads(line)
    if got.get("type") == "control_request" and got["request"]["subtype"] == "initialize":
        emit({"type": "system", "subtype": "hook_started", "hook_id": "h1", "hook_name": "SessionStart:startup"})
        time.sleep(65)
        emit({"type": "system", "subtype": "hook_response", "hook_id": "h1", "hook_name": "SessionStart:startup", "exit_code": 0})
        emit({"type": "control_response", "response": {"subtype": "success", "request_id": got["request_id"]}})
    elif got.get("type") == "user":
        emit({"type": "result", "subtype": "success", "uuid": "r-1", "duration_ms": 5, "num_turns": 1})
"#,
    );
    w.send(&chat_id, "one").await;
    let events = w.turns(&chat_id, 1).await;
    assert!(
        !kinds(&events).iter().any(|kind| kind.starts_with("notice")),
        "no notice of a failed start: {:?}",
        kinds(&events)
    );
    w.stop().await;
}

/// `AGENT_INIT_WAIT` is 60 seconds: this test takes that long.
#[tokio::test(flavor = "multi_thread")]
async fn e37_an_agent_that_does_not_answer_initialize_is_stopped() {
    let w = World::new("text", "").await;
    let (workspace, _) = w.folder_workspace("plain").await;
    let chat_id = w.chat(&workspace.workspace_id).await;
    // It reads and says nothing.
    w.claude("#!/bin/sh\nexec cat > /dev/null\n");
    let prompt_id = w.send(&chat_id, "one").await;
    let started = Instant::now();
    let events = w
        .wait(&chat_id, "the end of the process", |events| has(events, "state:exited"))
        .await;
    assert!(
        started.elapsed() >= AGENT_INIT_WAIT - Duration::from_secs(1),
        "the engine waits for the answer"
    );
    assert_eq!(
        kinds(&events),
        [
            "prompt:accepted",
            "state:starting",
            "notice:error",
            "start_steps",
            "session_exited:stopped",
            "state:exited"
        ]
    );
    assert!(notices(&events, pb::NoticeLevel::Error)[0].starts_with(&format!(
        "The agent did not answer the start request in {} seconds.",
        AGENT_INIT_WAIT.as_secs()
    )));
    assert_eq!(w.listed(&chat_id).queued, 1, "the prompt stays at the head of the queue");
    assert_eq!(
        w.stored(|s| s.chat_prompt(&chat_id, &prompt_id)).expect("the prompt").state,
        PromptState::Accepted
    );
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e37_stop_chat_kills_a_process_that_does_not_listen_and_the_queue_stays() {
    let w = World::new("allow", "--deaf").await;
    let (workspace, _) = w.folder_workspace("plain").await;
    let chat_id = w.chat(&workspace.workspace_id).await;
    w.done(stop_chat(&chat_id)).await;
    assert!(w.journal(&chat_id).is_empty(), "no process: nothing to stop");
    assert_eq!(w.refused(stop_chat(&new_id())).await, ErrorCode::NotFound as i32);

    let first = w.send(&chat_id, "one").await;
    approval_of(&w, &chat_id).await;
    let second = w.send(&chat_id, "two").await;
    let started = Instant::now();
    w.done(stop_chat(&chat_id)).await;
    // The end of stdin, then SIGTERM, then SIGKILL (6.2).
    assert!(started.elapsed() >= AGENT_STOP_WAIT + AGENT_KILL_WAIT);
    // The command answers when the note `exit` is written.
    let events = w.latest(&chat_id).await;
    let tail: Vec<String> = kinds(&events).into_iter().rev().take(3).rev().collect();
    assert_eq!(tail, ["turn_completed:failed", "session_exited:stopped", "state:exited"]);
    let exit = w.notes(&chat_id).pop().expect("a note");
    assert_eq!(
        exit,
        json!({ "bastion": "exit", "code": null, "signal": "KILL", "reason": "stopped" })
    );
    tokio::time::sleep(Duration::from_millis(300)).await;
    let stopped = w.listed(&chat_id);
    assert_eq!(
        (stopped.state, stopped.queued),
        (SessionState::Exited as i32, 1),
        "the queue stays, and waits"
    );
    assert_eq!((w.starts().len(), delivered(&w.latest(&chat_id).await)), (1, vec![first.clone()]));

    w.replay("text", "");
    w.done(retry(&chat_id)).await;
    assert_eq!(delivered(&w.turns(&chat_id, 2).await), [first, second]);
    w.stop().await;
}

// ------------------------------------------- a restart of the engine (6.5)

fn epoch(cuts: u32) -> u32 {
    DECODER_VERSION * 65_536 + cuts
}

/// The file of the first segment of the journal of a chat.
fn segment(w: &World, chat_id: &str) -> PathBuf {
    w.journal_dir(chat_id).join("000001.seg")
}

fn cut_file(path: &Path, len: u64) {
    let file = std::fs::OpenOptions::new().write(true).open(path).expect("open");
    file.set_len(len).expect("cut");
}

#[tokio::test(flavor = "multi_thread")]
async fn e37_a_planned_stop_ends_every_process_and_the_next_start_changes_nothing() {
    let mut w = World::new("allow", "").await;
    let (workspace, _) = w.folder_workspace("plain").await;
    let chat_id = w.chat(&workspace.workspace_id).await;
    w.send(&chat_id, "one").await;
    approval_of(&w, &chat_id).await;
    let waiting = w.send(&chat_id, "two").await;

    // The planned stop, in the middle of a turn.
    w.stop().await;
    let events = w.latest(&chat_id).await;
    let tail: Vec<String> = kinds(&events).into_iter().rev().take(5).rev().collect();
    assert_eq!(
        tail,
        [
            "approval_resolved:expired",
            "item_completed:tool_call:cancelled",
            "turn_completed:failed",
            "session_exited:engine_stop",
            "state:exited",
        ]
    );
    // A command then answers as every other one does.
    assert_eq!(w.refused(retry(&chat_id)).await, ErrorCode::ShuttingDown as i32);
    let records = w.journal(&chat_id).len();
    let turns = w.stored(|s| s.chat_turns(&chat_id, 1, 99));
    let row = w.stored(|s| s.chat(&chat_id)).expect("the chat");
    assert_eq!(row.last_seq, events.len() as u64);

    w.restart().await;
    assert_eq!(w.journal(&chat_id).len(), records, "a clean journal gets no record");
    assert_eq!(w.latest(&chat_id).await, events, "the same events with the same numbers");
    assert_eq!(w.events(&chat_id).await, events);
    assert_eq!(w.stored(|s| s.chat(&chat_id)).expect("the chat"), row);
    assert_eq!(w.stored(|s| s.chat_turns(&chat_id, 1, 99)), turns);
    // No cut: the epoch of the stream is the one of before.
    let current = w
        .subscribe(
            &chat_id,
            Some(pb::Position {
                epoch: epoch(0),
                at: events.len() as u64,
            }),
        )
        .await;
    assert!(current.reset.is_none() && current.epoch == epoch(0));
    // The queue is still there, and it does not go on by itself.
    tokio::time::sleep(Duration::from_millis(400)).await;
    let listed = w.listed(&chat_id);
    assert_eq!(
        (listed.state, listed.queued, listed.pending_approvals, listed.last_seq),
        (SessionState::Exited as i32, 1, 0, events.len() as u64)
    );
    assert_eq!(w.starts().len(), 1);
    let reset = w.subscribe(&chat_id, None).await.reset.expect("a reset").1;
    assert_eq!(reset.queue.len(), 1);
    assert_eq!(
        (reset.queue[0].prompt_id.as_str(), &reset.queue[0].blocks),
        (waiting.as_str(), &vec![text("two")])
    );
    assert!(reset.pending_approvals.is_empty(), "after a restart every approval is expired");

    // The owner looks, and goes on.
    w.replay("text", "");
    w.done(retry(&chat_id)).await;
    let after = w.turns(&chat_id, 2).await;
    assert_eq!(after[..events.len()], events[..]);
    assert_eq!(
        w.starts()[1]["argv"].as_array().expect("a list").iter().rev().nth(1),
        Some(&json!("--resume"))
    );
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e37_a_start_after_a_kill_ends_the_process_of_the_journal_and_gives_a_turn_note_its_row() {
    let mut w = World::new("text", "--loop").await;
    let (workspace, _) = w.folder_workspace("plain").await;
    let chat_id = w.chat(&workspace.workspace_id).await;
    w.send(&chat_id, "one").await;
    w.turns(&chat_id, 1).await;
    w.send(&chat_id, "two").await;
    let events = w.turns(&chat_id, 2).await;
    w.stop().await;
    let turns = w.stored(|s| s.chat_turns(&chat_id, 1, 99));
    assert_eq!(turns.len(), 2);

    // As a kill of the engine in the second turn leaves it: the journal
    // ends before the `result`, at the end of a record, and the rows of
    // the second turn were not written.
    let records = w.journal(&chat_id);
    let results: Vec<&journal::Record> = records
        .iter()
        .filter(|record| record.source == Source::Agent && String::from_utf8_lossy(&record.payload).contains("\"type\":\"result\""))
        .collect();
    cut_file(&segment(&w, &chat_id), results[1].at.offset);
    {
        let store = w.store.lock().expect("lock");
        store
            .delete_chat_turns_from(&chat_id, turns[1].segment, turns[1].offset)
            .expect("the row of the second turn");
        store
            .set_chat_prompt_state(&chat_id, &delivered(&events)[1], PromptState::Accepted)
            .expect("the row of the second prompt");
        // The chat row is the one of before that turn too: a chat that
        // counted more events than its journal gives lost its end (6.5).
        let mut row = store.chat(&chat_id).expect("the store").expect("the chat");
        row.last_seq = turns[1].first_seq - 1;
        store.update_chat(&row).expect("the chat row");
    }
    let kept = records.iter().filter(|record| record.at.offset < results[1].at.offset).count();

    w.restart().await;
    // One record more: the note `exit` with the reason `crashed`.
    let after = w.journal(&chat_id);
    assert_eq!(after.len(), kept + 1);
    assert_eq!(
        serde_json::from_slice::<Value>(&after[kept].payload).expect("JSON"),
        json!({ "bastion": "exit", "code": null, "signal": null, "reason": "crashed" })
    );
    let now = w.latest(&chat_id).await;
    let tail: Vec<String> = kinds(&now).into_iter().rev().take(3).rev().collect();
    assert_eq!(tail, ["turn_completed:failed", "session_exited:crashed", "state:exited"]);
    assert_eq!(completed(&now)[1].error_category, "process_exit");
    // Before the lost end, the events and their numbers are those of before.
    let same = now.len() - 3;
    assert_eq!(now[..same], events[..same]);
    // The `turn` note of the second turn has its row again, as it was.
    assert_eq!(w.stored(|s| s.chat_turns(&chat_id, 1, 99)), turns);
    assert_eq!(
        w.stored(|s| s.chat_prompt(&chat_id, &delivered(&events)[1]))
            .expect("the prompt")
            .state,
        PromptState::Delivered,
        "its turn started: the journal says so"
    );
    let row = w.stored(|s| s.chat(&chat_id)).expect("the chat");
    assert_eq!((row.last_seq, row.cuts), (now.len() as u64, 0), "the end of a record is no cut");
    assert_eq!(w.listed(&chat_id).state, SessionState::Exited as i32);
    assert_eq!(w.subscribe(&chat_id, None).await.epoch, epoch(0));
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e37_a_journal_that_lost_its_end_changes_the_epoch_and_the_rows_past_the_end_go() {
    let mut w = World::new("text", "--loop").await;
    let (workspace, _) = w.folder_workspace("plain").await;
    let chat_id = w.chat(&workspace.workspace_id).await;
    w.send(&chat_id, "one").await;
    w.turns(&chat_id, 1).await;
    let second = w.send(&chat_id, "two").await;
    let events = w.turns(&chat_id, 2).await;
    w.stop().await;
    let turns = w.stored(|s| s.chat_turns(&chat_id, 1, 99));
    let usage = w.stored(|s| s.limit_samples_of(&chat_id));
    assert_eq!(usage.len(), 2, "one limit frame in each turn");
    let old = pb::Position {
        epoch: epoch(0),
        at: events.len() as u64,
    };

    // A crash of the host before a sync: the file ends inside the `turn`
    // note of the second turn.
    cut_file(&segment(&w, &chat_id), turns[1].offset + 9);
    w.restart().await;

    let row = w.stored(|s| s.chat(&chat_id)).expect("the chat");
    assert_eq!(row.cuts, 1);
    // The note `exit` is written at the place of the cut.
    assert!(std::fs::metadata(segment(&w, &chat_id)).expect("the file").len() > turns[1].offset);
    // The row of the turn that is past the end is gone, the other one stays.
    assert_eq!(w.stored(|s| s.chat_turns(&chat_id, 1, 99)), turns[..1]);
    // The events before the cut are those of before. Then the process ends.
    let now = w.latest(&chat_id).await;
    let before_turn = turns[1].first_seq as usize - 1;
    assert_eq!(now[..before_turn], events[..before_turn]);
    assert_eq!(kinds(&now[before_turn..]), ["session_exited:crashed", "state:exited"]);
    assert_eq!(row.last_seq, now.len() as u64);
    // The numbers that a client holds can mean other events: a new epoch.
    let subscription = w.subscribe(&chat_id, Some(old)).await;
    assert_eq!(subscription.epoch, epoch(1));
    assert_eq!(subscription.reset.as_ref().map(|reset| reset.0), Some(ResetReason::NewEpoch));
    // The usage rows were built again from what the journal still holds.
    assert_eq!(w.stored(|s| s.limit_samples_of(&chat_id)), usage[..1]);
    // The prompt of the lost turn is in the journal, and its turn is not:
    // it is accepted again, at the head of the queue. It waits for the owner.
    assert_eq!(
        w.stored(|s| s.chat_prompt(&chat_id, &second)).expect("the prompt").state,
        PromptState::Accepted
    );
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert_eq!((w.listed(&chat_id).queued, w.starts().len()), (1, 1));
    w.done(retry(&chat_id)).await;
    let after = w.turns(&chat_id, 2).await;
    assert_eq!(delivered(&after)[1], second);

    // Bytes that are no record at the end: cut, and nothing else is lost.
    w.stop().await;
    let whole = w.latest(&chat_id).await;
    let len = std::fs::metadata(segment(&w, &chat_id)).expect("the file").len();
    std::fs::OpenOptions::new()
        .append(true)
        .open(segment(&w, &chat_id))
        .and_then(|mut file| std::io::Write::write_all(&mut file, &[7; 11]))
        .expect("append");
    w.restart().await;
    assert_eq!(std::fs::metadata(segment(&w, &chat_id)).expect("the file").len(), len);
    assert_eq!(w.stored(|s| s.chat(&chat_id)).expect("the chat").cuts, 2);
    assert_eq!(w.latest(&chat_id).await, whole);
    assert_eq!(w.stored(|s| s.chat_turns(&chat_id, 1, 99)).len(), 2);
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e37_rows_of_another_decoder_version_are_made_again() {
    let mut w = World::new("text", "--loop").await;
    let (workspace, _) = w.folder_workspace("plain").await;
    let chat_id = w.chat(&workspace.workspace_id).await;
    for prompt in ["one", "two"] {
        w.send(&chat_id, prompt).await;
    }
    w.turns(&chat_id, 2).await;
    w.stop().await;
    let events = w.latest(&chat_id).await;
    let turns = w.stored(|s| s.chat_turns(&chat_id, 1, 99));
    // The newest row is of a decoder that this build does not have.
    {
        let store = w.store.lock().expect("lock");
        store.delete_chat_turns(&chat_id).expect("delete");
        store.insert_chat_turn(&turns[0]).expect("insert");
        let mut other = turns[1].clone();
        other.decoder_version = DECODER_VERSION + 1;
        other.decoder_state = "{\"of\":\"another decoder\"}".to_string();
        store.insert_chat_turn(&other).expect("insert");
    }
    w.restart().await;
    assert_eq!(
        w.stored(|s| s.chat_turns(&chat_id, 1, 99)),
        turns,
        "read from the start, each turn has its row again"
    );
    assert_eq!(w.latest(&chat_id).await, events);
    assert_eq!(w.stored(|s| s.chat(&chat_id)).expect("the chat").cuts, 0);
    w.stop().await;
}

// --------------------------------------------------- the `session:` stream

fn position(at: u64) -> Option<pb::Position> {
    Some(pb::Position { epoch: epoch(0), at })
}

#[tokio::test(flavor = "multi_thread")]
async fn e37_a_subscriber_gets_a_reset_or_what_it_misses_and_then_each_event() {
    let w = World::new("allow", "--loop").await;
    let (workspace, _) = w.folder_workspace("plain").await;
    let chat_id = w.chat(&workspace.workspace_id).await;
    assert!(
        w.engine
            .watch_session(new_id(), None, false)
            .await
            .is_err_and(|error| error.code == ErrorCode::NotFound)
    );

    // A chat with nothing: a reset at number 0.
    let mut first = w.subscribe(&chat_id, None).await;
    let (reason, reset) = first.reset.take().expect("a reset");
    assert_eq!((reason, reset.seq, first.epoch), (ResetReason::First, 0, epoch(0)));
    assert_eq!(reset.chat.as_ref().map(|chat| chat.chat_id.as_str()), Some(chat_id.as_str()));
    assert!(replayed(&mut first).await.is_empty() && first.open.is_empty());

    w.send(&chat_id, "one").await;
    let requested = approval_of(&w, &chat_id).await;
    let waiting = w.send(&chat_id, &"é".repeat(5_000)).await;
    let stored = w.latest(&chat_id).await;

    // Live: the stored events with their numbers, and transient ones between.
    let mut live = Vec::new();
    while live.len() < stored.len() {
        let event = tokio::time::timeout(PATIENCE, first.events.recv())
            .await
            .expect("an event")
            .expect("the stream");
        if event.seq != 0 {
            live.push(event);
        } else {
            assert!(event.raw_ref.is_none());
        }
    }
    assert_eq!(live, stored);

    // A reset holds the chat, the queue as previews, and the approvals that wait.
    let mut late = w.subscribe(&chat_id, None).await;
    let (_, reset) = late.reset.take().expect("a reset");
    let chat = reset.chat.expect("the chat");
    assert_eq!(
        (chat.state, chat.queued, chat.pending_approvals, chat.last_seq),
        (SessionState::RequiresAction as i32, 1, 1, stored.len() as u64)
    );
    assert_eq!(reset.pending_approvals, [requested]);
    assert_eq!(reset.queue.len(), 1);
    assert_eq!((reset.queue[0].prompt_id.as_str(), reset.queue[0].cut), (waiting.as_str(), true));
    assert!(matches!(&reset.queue[0].blocks[0].block, Some(Block::Text(preview)) if preview.len() == 4_096));
    assert_eq!(replayed(&mut late).await, stored);

    // With a position: `resume_current`, and the events above it.
    let mut current = w.subscribe(&chat_id, position(4)).await;
    assert!(current.reset.is_none());
    assert_eq!(replayed(&mut current).await, stored[4..]);
    let mut at_the_end = w.subscribe(&chat_id, position(stored.len() as u64)).await;
    assert!(at_the_end.reset.is_none() && replayed(&mut at_the_end).await.is_empty());
    // A position past the end, and one of another epoch.
    let ahead = w.subscribe(&chat_id, position(stored.len() as u64 + 1)).await;
    assert_eq!(ahead.reset.map(|reset| (reset.0, reset.1.seq)), Some((ResetReason::Ahead, 0)));
    let other = w
        .subscribe(
            &chat_id,
            Some(pb::Position {
                epoch: epoch(0) + 1,
                at: 2,
            }),
        )
        .await;
    assert_eq!(other.reset.map(|reset| reset.0), Some(ResetReason::NewEpoch));

    // What comes after the subscribe arrives live, after the replay.
    let request_id = request_id_of(&reset.pending_approvals[0]);
    w.done(answer(&chat_id, &request_id, pb::ApprovalOption::AllowOnce, "")).await;
    let all = w.turns(&chat_id, 2).await;
    let mut live = Vec::new();
    while live.len() < all.len() - stored.len() {
        let event = tokio::time::timeout(PATIENCE, current.events.recv())
            .await
            .expect("an event")
            .expect("the stream");
        if event.seq != 0 {
            live.push(event);
        }
    }
    assert_eq!(live, all[stored.len()..]);
    assert_eq!(live.first().map(|event| event.seq), Some(stored.len() as u64 + 1));
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e37_a_reset_sends_the_newest_turns_and_a_client_far_behind_gets_a_reset() {
    let w = World::new("text", "--loop").await;
    let (workspace, _) = w.folder_workspace("plain").await;
    let chat_id = w.chat(&workspace.workspace_id).await;
    let count = SESSION_REPLAY_TURNS as usize + 2;
    for turn in 1..=count {
        w.send(&chat_id, &format!("prompt {turn}")).await;
        // Not `turns`: a subscribe of this chat does not give every turn.
        let deadline = Instant::now() + PATIENCE;
        while w.stored(|s| s.chat_turns(&chat_id, 1, 99)).len() < turn || w.listed(&chat_id).state != SessionState::Idle as i32 {
            assert!(Instant::now() < deadline, "turn {turn} never ended");
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
    }
    let all = w.events(&chat_id).await;
    assert_eq!(completed(&all).len(), count);
    let turns = w.stored(|s| s.chat_turns(&chat_id, 1, 99));
    // Turn 22 is the newest. A reset sends 20 turns: from turn 3 on.
    let from = turns[count - SESSION_REPLAY_TURNS as usize].first_seq;
    let mut first = w.subscribe(&chat_id, None).await;
    let (reason, reset) = first.reset.take().expect("a reset");
    assert_eq!((reason, reset.seq), (ResetReason::First, from - 1));
    let replay = replayed(&mut first).await;
    assert_eq!(replay, all[from as usize - 1..]);
    assert_eq!(delivered(&replay).len(), SESSION_REPLAY_TURNS as usize);

    // The turn that is 20 turns before the newest is turn 2: a client that
    // holds less than its first event is too far behind.
    let far = turns[count - 1 - SESSION_REPLAY_TURNS as usize].first_seq;
    let mut behind = w.subscribe(&chat_id, position(far - 1)).await;
    let (reason, reset) = behind.reset.take().expect("a reset");
    assert_eq!((reason, reset.seq), (ResetReason::TooFarBehind, from - 1));
    assert_eq!(replayed(&mut behind).await, replay);
    // One event more, and it gets what it misses.
    let mut near = w.subscribe(&chat_id, position(far)).await;
    assert!(near.reset.is_none());
    assert_eq!(replayed(&mut near).await, all[far as usize..]);

    // `read_events` gives the older ones, back to number 1.
    let read = Body::ReadEvents(pb::ReadEvents {
        chat_id: chat_id.clone(),
        before_seq: from,
    });
    let Ok(Outcome::Events(older)) = w.run(read).await else {
        panic!("read_events");
    };
    assert_eq!((older.first_seq, &older.events[..]), (1, &all[..from as usize - 1]));
    w.stop().await;
}

/// The script agent with one text item of `count` pieces of `size` bytes.
fn streaming_agent(count: usize, size: usize) -> String {
    format!("        piece = 'x' * {size}\n        for n in range({count}):\n            text(0, piece)\n        said = piece")
}

#[tokio::test(flavor = "multi_thread")]
async fn e37_a_subscriber_that_reads_too_slowly_loses_its_place_and_gets_a_reset() {
    let w = World::new("text", "").await;
    let (workspace, _) = w.folder_workspace("plain").await;
    let chat_id = w.chat(&workspace.workspace_id).await;
    // One turn with more events than the queue of a subscriber holds.
    w.script_agent(&streaming_agent(SESSION_SUBSCRIBER_QUEUE + 500, 1));
    let mut slow = w.subscribe(&chat_id, None).await;
    w.send(&chat_id, "a long answer").await;
    w.turns(&chat_id, 1).await;
    assert!(matches!(
        slow.events.recv().await,
        Err(tokio::sync::broadcast::error::RecvError::Lagged(_))
    ));
    // The connection then asks again, and says that it lost its place.
    let mut again = w.engine.watch_session(chat_id.clone(), None, true).await.expect("subscribe");
    let (reason, reset) = again.reset.take().expect("a reset");
    assert_eq!((reason, reset.seq), (ResetReason::TooFarBehind, 0));
    assert_eq!(replayed(&mut again).await, w.events(&chat_id).await);
    // The agent never waited for that subscriber: the turn ended.
    assert_eq!(w.listed(&chat_id).state, SessionState::Idle as i32);
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e37_read_events_pages_back_to_the_first_event() {
    let w = World::new("text", "").await;
    let (workspace, _) = w.folder_workspace("plain").await;
    let chat_id = w.chat(&workspace.workspace_id).await;
    // Each answer is 300 KiB: three turns do not fit in one page.
    w.script_agent(&streaming_agent(1, 300 * 1024));
    for turn in 1..=3 {
        w.send(&chat_id, &format!("prompt {turn}")).await;
        w.turns(&chat_id, turn).await;
    }
    let all = w.latest(&chat_id).await;
    let read = |before_seq: u64| {
        Body::ReadEvents(pb::ReadEvents {
            chat_id: chat_id.clone(),
            before_seq,
        })
    };
    let mut pages = Vec::new();
    let mut before = all.len() as u64 + 1;
    let mut paged = Vec::new();
    while before > 1 {
        let Ok(Outcome::Events(list)) = w.run(read(before)).await else {
            panic!("read_events");
        };
        let size: usize = list.events.iter().map(|event| event.encoded_len()).sum();
        assert!(size <= READ_EVENTS_MAX_BYTES || list.events.len() == 1, "a page fits");
        assert_eq!(list.events.first().map(|event| event.seq), Some(list.first_seq));
        assert_eq!(
            list.events.last().map(|event| event.seq),
            Some(before - 1),
            "it ends at before_seq - 1"
        );
        before = list.first_seq;
        pages.push(list.events.len());
        paged.splice(0..0, list.events);
    }
    assert!(pages.len() >= 2, "more than one page: {pages:?}");
    assert_eq!(paged, all, "the pages are exactly the stored list");
    // A page is as full as it can be: one event more would not fit.
    let Ok(Outcome::Events(newest)) = w.run(read(all.len() as u64 + 1)).await else {
        panic!("read_events");
    };
    let with_one_more: usize = all[newest.first_seq as usize - 2..].iter().map(|event| event.encoded_len()).sum();
    assert!(with_one_more > READ_EVENTS_MAX_BYTES);

    for bad in [0, 1, all.len() as u64 + 2] {
        assert_eq!(w.refused(read(bad)).await, ErrorCode::InvalidArgument as i32, "before_seq {bad}");
    }
    let no_chat = Body::ReadEvents(pb::ReadEvents {
        chat_id: new_id(),
        before_seq: 2,
    });
    assert_eq!(w.refused(no_chat).await, ErrorCode::NotFound as i32);
    w.stop().await;
}

/// Every fixture through the decoder, as the engine feeds it: no event is
/// larger than a `session_event` may be (5.6).
#[test]
fn e37_every_event_of_every_fixture_fits_in_a_message() {
    let manifest: Value =
        serde_json::from_str(&std::fs::read_to_string(format!("{FIXTURES}/manifest.json")).expect("the manifest")).expect("JSON");
    let scenarios = manifest["scenarios"].as_object().expect("the scenarios");
    assert_eq!(scenarios.len(), 7);
    let mut largest = 0;
    for name in scenarios.keys() {
        let mut decoder = Decoder::new();
        let mut offset = 0;
        let mut events = decoder.push(
            Source::Engine,
            1,
            &notes::turn("t1", "p1", &[text("go")]),
            Some(RecordRef { segment: 1, offset }),
        );
        for frame in fixture_frames(name) {
            offset += 100;
            let at = (frame["type"] != "stream_event").then_some(RecordRef { segment: 1, offset });
            events.extend(decoder.push(Source::Agent, 2, frame.to_string().as_bytes(), at));
        }
        assert!(events.len() > 5, "{name}");
        for event in events {
            let message = pb::SessionEvent {
                handle: u32::MAX,
                event: Some(event),
            };
            largest = largest.max(message.encoded_len());
        }
    }
    assert!(largest > 0 && largest <= SESSION_EVENT_MAX_BYTES, "{largest}");
}

// ------------------------------------------- what the engine writes (6.3)

fn update(chat_id: &str, title: Option<&str>, model: Option<&str>, effort: Option<&str>) -> Body {
    Body::UpdateChat(pb::UpdateChat {
        chat_id: chat_id.to_string(),
        title: title.map(str::to_string),
        model: model.map(str::to_string),
        effort: effort.map(str::to_string),
        account: None,
        ..Default::default()
    })
}

#[tokio::test(flavor = "multi_thread")]
async fn e37_a_model_change_with_a_live_process_is_sent_before_the_next_prompt() {
    let w = World::new("model-change", "").await;
    let (workspace, _) = w.folder_workspace("plain").await;
    let chat_id = w.chat(&workspace.workspace_id).await;

    // The title of the owner stays: the first prompt does not replace it.
    let Ok(Outcome::Chat(named)) = w.run(update(&chat_id, Some("My chat"), None, None)).await else {
        panic!("update_chat");
    };
    assert_eq!(named.title, "My chat");
    assert_eq!(
        w.refused(update(&chat_id, Some(&"x".repeat(81)), None, None)).await,
        ErrorCode::InvalidArgument as i32
    );
    assert_eq!(
        w.refused(update(&chat_id, Some("a\nb"), None, None)).await,
        ErrorCode::InvalidArgument as i32
    );
    assert_eq!(
        w.refused(update(&chat_id, None, Some("-p"), None)).await,
        ErrorCode::InvalidArgument as i32
    );
    assert_eq!(
        w.refused(update(&new_id(), Some("x"), None, None)).await,
        ErrorCode::NotFound as i32
    );

    w.send(&chat_id, "one").await;
    w.turns(&chat_id, 1).await;
    assert_eq!(w.sent(&chat_id).len(), 2, "no model was chosen: nothing is sent for it");

    // Only the fields that are set change.
    let Ok(Outcome::Chat(changed)) = w.run(update(&chat_id, None, Some("sonnet"), Some("high"))).await else {
        panic!("update_chat");
    };
    assert_eq!(
        (changed.title.as_str(), changed.model.as_str(), changed.effort.as_str()),
        ("My chat", "sonnet", "high")
    );
    let row = w.stored(|s| s.chat(&chat_id)).expect("the chat");
    assert_eq!(
        (row.title.as_str(), row.model.as_str(), row.effort.as_str()),
        ("My chat", "sonnet", "high")
    );
    assert_eq!(w.listed(&chat_id).model, "sonnet");
    assert_eq!(w.sent(&chat_id).len(), 2, "the line waits for the next prompt");

    w.send(&chat_id, "two").await;
    let events = w.turns(&chat_id, 2).await;
    let mut sent = w.sent(&chat_id);
    assert_eq!(sent.len(), 4);
    // The line of the fixture, with the request ID of this run.
    let mut recorded = fixture_sent("model-change")[2].clone();
    recorded["request_id"] = sent[2]["request_id"].take();
    sent[2]["request_id"] = recorded["request_id"].clone();
    assert_eq!(sent[2], recorded);
    assert_eq!(sent[3]["type"], "user");
    let models: Vec<&str> = events
        .iter()
        .filter_map(|event| match &event.body {
            Some(EventBody::SessionStarted(started)) => Some(started.model.as_str()),
            _ => None,
        })
        .collect();
    assert_eq!(models.len(), 2);
    assert_ne!(models[0], models[1], "the `init` frame of the second turn has the new model");
    // The same model again: no second line.
    w.stop().await;
    assert_eq!(w.starts().len(), 1);
}

#[tokio::test(flavor = "multi_thread")]
async fn e37_a_picture_goes_to_the_agent_and_not_into_the_journal() {
    let w = World::new("text", "").await;
    let (workspace, folder) = w.folder_workspace("plain").await;
    let chat_id = w.chat(&workspace.workspace_id).await;
    w.script_agent("        pass");
    std::fs::create_dir_all(folder.join(".context/attachments/1")).expect("folder");
    std::fs::write(folder.join(".context/attachments/1/shot.png"), b"foobar").expect("the picture");
    std::fs::write(folder.join(".context/attachments/1/notes.txt"), b"plain text").expect("the file");
    // The agent can make links in its workspace. The engine follows none out of it.
    std::os::unix::fs::symlink("/etc/hosts", folder.join(".context/attachments/1/link.png")).expect("link");
    let attachment = |name: &str, media_type: &str| pb::PromptBlock {
        block: Some(Block::Attachment(pb::Attachment {
            path: format!(".context/attachments/1/{name}"),
            media_type: media_type.to_string(),
        })),
    };
    let refused = w
        .send_blocks(&chat_id, &new_id(), vec![attachment("link.png", "image/png")])
        .await
        .expect_err("a link out of the workspace");
    assert_eq!(refused.code, ErrorCode::InvalidArgument as i32);

    let blocks = vec![
        attachment("shot.png", "image/png"),
        text("What is this?"),
        attachment("notes.txt", "text/plain"),
    ];
    w.send_blocks(&chat_id, &new_id(), blocks.clone()).await.expect("accepted");
    let events = w.turns(&chat_id, 1).await;
    // The frame holds the picture, and a text with the path of each file.
    let frames: Vec<Value> = w.stdin_log().into_iter().filter(|line| line["type"] == "user").collect();
    assert_eq!(
        frames,
        [json!({ "type": "user", "message": { "role": "user", "content": [
            { "type": "image", "source": { "type": "base64", "media_type": "image/png", "data": "Zm9vYmFy" } },
            { "type": "text", "text": ".context/attachments/1/shot.png" },
            { "type": "text", "text": "What is this?" },
            { "type": "text", "text": ".context/attachments/1/notes.txt" },
        ] } })]
    );
    // The `sent` record says where the picture is, and does not hold it.
    let sent = w.sent(&chat_id);
    assert_eq!(
        sent[1]["message"]["content"][0]["source"]["data"],
        "6 bytes, in .context/attachments/1/shot.png"
    );
    for index in 1..4 {
        assert_eq!(sent[1]["message"]["content"][index], frames[0]["message"]["content"][index]);
    }
    assert!(
        w.journal(&chat_id)
            .iter()
            .all(|record| !String::from_utf8_lossy(&record.payload).contains("Zm9vYmFy"))
    );
    // The event holds the paths, relative to the workspace.
    let message = events
        .iter()
        .find_map(|event| match &event.body {
            Some(EventBody::ItemCompleted(completed)) => completed.item.clone().filter(|item| item.kind() == pb::ItemKind::UserMessage),
            _ => None,
        })
        .expect("the message of the owner");
    assert_eq!(message.blocks, blocks);
    w.stop().await;
}

// ----------------------------------------------------------- the limits

#[tokio::test(flavor = "multi_thread")]
async fn e37_one_more_process_than_the_limit_stops_the_one_that_was_idle_the_longest() {
    let w = World::new("allow", "").await;
    let (workspace, _) = w.folder_workspace("plain").await;
    // As many chats as processes may run, each in a turn that waits.
    let mut chats = Vec::new();
    for _ in 0..AGENT_PROCESSES_MAX {
        let chat_id = w.chat(&workspace.workspace_id).await;
        w.send(&chat_id, "go").await;
        chats.push(chat_id);
    }
    let mut requests = Vec::new();
    for chat_id in &chats {
        requests.push(request_id_of(&approval_of(&w, chat_id).await));
    }
    assert_eq!(w.starts().len(), AGENT_PROCESSES_MAX);

    // One more, and none is idle: the start failed, and the prompt waits.
    let extra = w.chat(&workspace.workspace_id).await;
    let prompt_id = w.send(&extra, "go").await;
    let events = w.wait(&extra, "a notice", |events| has(events, "notice:error")).await;
    // CONTRACTS-12.md 2.3: the steps of the start that failed.
    assert_eq!(kinds(&events), ["prompt:accepted", "notice:error", "start_steps"]);
    assert_eq!(
        notices(&events, pb::NoticeLevel::Error)[0],
        format!(
            "The agent did not start: {AGENT_PROCESSES_MAX} agent processes run, and none of them is idle. The prompt waits in the queue."
        )
    );
    assert_eq!(w.listed(&extra).queued, 1);

    // Two get idle, the second chat first. The retry stops that one.
    for index in [1, 0] {
        w.done(answer(&chats[index], &requests[index], pb::ApprovalOption::AllowOnce, ""))
            .await;
        w.turns(&chats[index], 1).await;
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
    w.done(retry(&extra)).await;
    approval_of(&w, &extra).await;
    assert_eq!(delivered(&w.latest(&extra).await), [prompt_id]);
    let stopped = w
        .wait(&chats[1], "the end of the idle process", |events| has(events, "state:exited"))
        .await;
    assert!(has(&stopped, "session_exited:idle"), "{:?}", kinds(&stopped));
    assert_eq!(w.listed(&chats[0]).state, SessionState::Idle as i32, "the other idle one runs on");
    assert_eq!(w.starts().len(), AGENT_PROCESSES_MAX + 1);
    // The chat whose process was stopped starts a new one at its next prompt.
    w.done(answer(&chats[2], &requests[2], pb::ApprovalOption::AllowOnce, "")).await;
    w.turns(&chats[2], 1).await;
    w.send(&chats[1], "again").await;
    let again = w
        .wait(&chats[1], "a second approval request", |events| {
            kinds(events).iter().filter(|kind| *kind == "approval_requested").count() == 2
        })
        .await;
    assert!(has(&again, "session_exited:idle"));
    w.stop().await;
    for chat_id in chats.iter().chain([&extra]) {
        assert_eq!(w.listed(chat_id).state, SessionState::Exited as i32);
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e37_a_workspace_has_a_limit_of_chats_and_a_chat_needs_a_ready_workspace() {
    let w = World::new("text", "").await;
    let (workspace, _) = w.folder_workspace("plain").await;
    let id = workspace.workspace_id.clone();
    let mut subscription = w.registry.subscribe_host();
    for _ in 0..CHATS_MAX {
        w.chat(&id).await;
    }
    let create = |workspace_id: &str| {
        Body::CreateChat(pb::CreateChat {
            workspace_id: workspace_id.to_string(),
            ..Default::default()
        })
    };
    assert_eq!(w.refused(create(&id)).await, ErrorCode::LimitExceeded as i32);
    assert_eq!(w.stored(|s| s.chats_of(&id)).len(), CHATS_MAX);
    // Each new chat came on the `host` stream one time, and is in the snapshot.
    let mut upserted = 0;
    while let Ok((_, event)) = subscription.events.try_recv() {
        if matches!(event, pb::host_event::Event::ChatUpserted(_)) {
            upserted += 1;
        }
    }
    assert_eq!(upserted, CHATS_MAX);
    assert_eq!(w.registry.subscribe_host().snapshot.chats.len(), CHATS_MAX);

    // The result of `create_chat` is stored: the same command makes no second chat.
    let (other, _) = w.folder_workspace("second").await;
    let command_id = new_id();
    let first = w.run_with(&command_id, create(&other.workspace_id)).await;
    let again = w.run_with(&command_id, create(&other.workspace_id)).await;
    assert!(first.is_ok() && first == again);
    assert_eq!(w.stored(|s| s.chats_of(&other.workspace_id)).len(), 1);

    // A workspace that is not ready has no chat.
    let mut failed = other.clone();
    failed.state = pb::WorkspaceState::Failed as i32;
    w.stored(|s| s.update_workspace(&failed));
    assert_eq!(w.refused(create(&other.workspace_id)).await, ErrorCode::FailedPrecondition as i32);
    w.stop().await;
}

// -------------------------------------------- the paths of the host (5.6)

/// An event with the content of the agent taken out, by the names of
/// section 5.6. A notice is content when its record is a frame of the agent.
fn without_agent_content(mut event: pb::AgentEvent, from_agent: bool) -> pb::AgentEvent {
    let clear = |item: &mut Option<pb::Item>| {
        if let Some(item) = item {
            item.text.clear();
            item.input_json.clear();
            item.output.clear();
            item.title.clear();
        }
    };
    match event.body.as_mut() {
        Some(EventBody::ItemStarted(body)) => clear(&mut body.item),
        Some(EventBody::ItemUpdated(body)) => clear(&mut body.item),
        Some(EventBody::ItemCompleted(body)) => clear(&mut body.item),
        Some(EventBody::ApprovalRequested(body)) => {
            body.description.clear();
            body.input_json.clear();
        }
        Some(EventBody::Notice(body)) if from_agent => body.text.clear(),
        Some(EventBody::TurnCompleted(body)) => body.error_message.clear(),
        _ => {}
    }
    event
}

#[tokio::test(flavor = "multi_thread")]
async fn e37_no_field_that_the_engine_fills_holds_a_path_of_the_host() {
    let w = World::new("allow", "").await;
    let (workspace, folder) = w.workspace("alpha").await;
    let id = workspace.workspace_id.clone();
    let chat_id = w.chat(&id).await;
    let needle = w.top.file_name().expect("a name").to_string_lossy().into_owned();
    let mut seen = Vec::new();

    // A start that fails: the program is a path under the random folder.
    std::fs::remove_file(w.top.join("claude")).expect("remove");
    w.send(&chat_id, "one").await;
    w.wait(&chat_id, "a notice", |events| has(events, "notice:error")).await;
    // A turn with an approval and an attachment, and both checkpoints.
    // In the turns that the replay plays again, it waits for no answer.
    w.replay("allow", "--loop");
    std::fs::create_dir_all(folder.join(".context/attachments/1")).expect("folder");
    std::fs::write(folder.join(".context/attachments/1/a.txt"), "x").expect("file");
    let attachment = pb::PromptBlock {
        block: Some(Block::Attachment(pb::Attachment {
            path: ".context/attachments/1/a.txt".to_string(),
            media_type: "text/plain".to_string(),
        })),
    };
    w.send_blocks(&chat_id, &new_id(), vec![text("two"), attachment])
        .await
        .expect("accepted");
    w.done(retry(&chat_id)).await;
    let request_id = request_id_of(&approval_of(&w, &chat_id).await);
    let waiting = w.subscribe(&chat_id, None).await.reset.expect("a reset").1;
    seen.push(format!("{:?}", waiting.chat));
    seen.push(format!("{:?}", waiting.queue));
    w.done(answer(&chat_id, &request_id, pb::ApprovalOption::AllowOnce, "")).await;
    w.wait(&chat_id, "two turns and their checkpoints", |events| {
        kinds(events).iter().filter(|kind| *kind == "checkpoint:turn_end").count() == 2
    })
    .await;
    // A checkpoint that fails: git says where, and the notice does not.
    let hidden = folder.with_extension("hidden");
    std::fs::rename(folder.join(".git"), &hidden).expect("break the worktree");
    w.send(&chat_id, "three").await;
    let events = w
        .wait(&chat_id, "the notices of the checkpoints", |events| {
            notices(events, pb::NoticeLevel::Warning).len() == 2
        })
        .await;
    assert_eq!(
        notices(&events, pb::NoticeLevel::Warning),
        [
            // Part 17 (CONTRACTS-17.md 2.2 rule 3): the cause, with no path of the host.
            "The checkpoint before this prompt could not be made: fatal: not a git repository (or any of the parent directories): .git",
            "The checkpoint at the end of this turn could not be made: fatal: not a git repository (or any of the parent directories): .git",
        ]
    );
    assert_eq!(completed(&events).len(), 3, "the turn goes on with no checkpoint");
    std::fs::rename(&hidden, folder.join(".git")).expect("mend the worktree");
    w.stop().await;

    // Every stored event, the chat, the checkpoints, and the errors of the engine.
    let agent_records: Vec<(u32, u64)> = w
        .journal(&chat_id)
        .iter()
        .filter(|record| record.source == Source::Agent)
        .map(|record| (record.at.segment, record.at.offset))
        .collect();
    let all = w.latest(&chat_id).await;
    assert!(all.len() > 60 && has(&all, "session_exited:engine_stop"));
    for event in all {
        let place = event.raw_ref.as_ref().map(|at| (at.segment, at.offset)).expect("a place");
        let from_agent = agent_records.contains(&place);
        seen.push(format!("{:?}", without_agent_content(event, from_agent)));
    }
    seen.push(format!("{:?}", w.listed(&chat_id)));
    seen.push(format!("{:?}", w.stored(|s| s.checkpoints_of(&id, 99))));
    for line in &seen {
        assert!(!line.contains(&needle), "a path of the host: {line}");
    }
    // The test can find one: the journal has them, in the frames of the engine.
    assert!(w.starts()[0]["cwd"].as_str().expect("a path").contains(&needle));
}

// ------------------------------------------- checkpoints (card E38, 10.6-9)

fn restore(workspace_id: &str, n: u32, chat_id: &str) -> Body {
    Body::RestoreCheckpoint(pb::RestoreCheckpoint {
        workspace_id: workspace_id.to_string(),
        n,
        chat_id: chat_id.to_string(),
        ..Default::default()
    })
}

async fn checkpoints(w: &World, workspace_id: &str) -> Vec<pb::Checkpoint> {
    let list = Body::ListCheckpoints(pb::ListCheckpoints {
        workspace_id: workspace_id.to_string(),
    });
    match w.run(list).await {
        Ok(Outcome::Checkpoints(list)) => list.checkpoints,
        other => panic!("list_checkpoints: {other:?}"),
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e38_a_turn_has_its_two_checkpoints_and_a_restore_puts_the_files_back() {
    let w = World::new("allow", "").await;
    let (workspace, folder) = w.workspace("alpha").await;
    let id = workspace.workspace_id.clone();
    let chat_id = w.chat(&id).await;
    assert!(checkpoints(&w, &id).await.is_empty());
    // The turn of this agent makes a file.
    w.script_agent("        open('made.txt', 'w').write('by the agent\\n')");
    w.send(&chat_id, "make a file").await;
    let events = w
        .wait(&chat_id, "the checkpoint of the turn end", |events| {
            has(events, "checkpoint:turn_end")
        })
        .await;
    let numbers: Vec<(u32, pb::CheckpointKind)> = events
        .iter()
        .filter_map(|event| match &event.body {
            Some(EventBody::Checkpoint(checkpoint)) => Some((checkpoint.n, checkpoint.kind())),
            _ => None,
        })
        .collect();
    assert_eq!(numbers, [(1, pb::CheckpointKind::BeforePrompt), (2, pb::CheckpointKind::TurnEnd)]);
    let turn_id = events
        .iter()
        .find(|event| matches!(event.body, Some(EventBody::TurnStarted(_))))
        .expect("a turn")
        .turn_id
        .clone();
    // The notes know the turn, and the list is the newest first.
    let notes: Vec<Value> = w
        .notes(&chat_id)
        .into_iter()
        .filter(|note| note["bastion"] == "checkpoint")
        .collect();
    assert_eq!(
        notes,
        [
            json!({ "bastion": "checkpoint", "n": 1, "kind": "before_prompt", "turn_id": turn_id }),
            json!({ "bastion": "checkpoint", "n": 2, "kind": "turn_end", "turn_id": turn_id }),
        ]
    );
    let listed = checkpoints(&w, &id).await;
    assert_eq!(listed.iter().map(|checkpoint| checkpoint.n).collect::<Vec<_>>(), [2, 1]);
    assert_eq!(listed[0].kind, pb::CheckpointKind::TurnEnd as i32);
    assert!(
        listed
            .iter()
            .all(|checkpoint| checkpoint.turn_id == turn_id && checkpoint.branch == workspace.branch && checkpoint.workspace_id == id)
    );
    assert_eq!(w.stored(|s| s.checkpoint_seq(&id)), 2);
    // The ref is there, and the checkpoint of the turn end holds the file.
    let made = git(&folder, &["ls-tree", "-r", "--name-only", &format!("refs/bastion/cp/{id}/2")]);
    assert!(made.lines().any(|line| line == "made.txt"));
    let before = git(&folder, &["ls-tree", "-r", "--name-only", &format!("refs/bastion/cp/{id}/1")]);
    assert!(!before.lines().any(|line| line == "made.txt"));

    // A turn that changes nothing makes no new checkpoint: it finds the one before.
    w.script_agent("        pass");
    w.done(stop_chat(&chat_id)).await;
    w.send(&chat_id, "do nothing").await;
    let events = w
        .wait(&chat_id, "the checkpoints of the second turn", |events| {
            kinds(events).iter().filter(|kind| *kind == "checkpoint:turn_end").count() == 2
        })
        .await;
    let found: Vec<u32> = events
        .iter()
        .filter_map(|event| match &event.body {
            Some(EventBody::Checkpoint(checkpoint)) => Some(checkpoint.n),
            _ => None,
        })
        .collect();
    assert_eq!(found, [1, 2, 2, 2]);
    assert_eq!(checkpoints(&w, &id).await.len(), 2);

    // Refused: no such workspace, no such checkpoint, a chat of another workspace.
    assert_eq!(w.refused(restore(&new_id(), 1, "")).await, ErrorCode::NotFound as i32);
    assert_eq!(w.refused(restore(&id, 9, "")).await, ErrorCode::NotFound as i32);
    assert_eq!(w.refused(restore(&id, 1, &new_id())).await, ErrorCode::NotFound as i32);
    let (plain, _) = w.folder_workspace("plain").await;
    let plain_chat = w.chat(&plain.workspace_id).await;
    assert_eq!(w.refused(restore(&id, 1, &plain_chat)).await, ErrorCode::InvalidArgument as i32);
    // Refused: a plain folder has no checkpoints.
    assert_eq!(
        w.refused(restore(&plain.workspace_id, 1, "")).await,
        ErrorCode::FailedPrecondition as i32
    );
    assert!(checkpoints(&w, &plain.workspace_id).await.is_empty());
    // Refused: a turn of a chat of that workspace runs.
    w.replay("allow", "");
    let busy = w.chat(&id).await;
    w.send(&busy, "write").await;
    approval_of(&w, &busy).await;
    assert_eq!(w.refused(restore(&id, 1, &chat_id)).await, ErrorCode::FailedPrecondition as i32);
    w.done(stop_chat(&busy)).await;
    // Refused: the owner changed the branch.
    git(&folder, &["checkout", "-q", "-b", "other"]);
    let refused = w.run(restore(&id, 1, &chat_id)).await.expect_err("another branch");
    assert_eq!(refused.code, ErrorCode::FailedPrecondition as i32);
    assert!(refused.message.contains("\"other\""), "{}", refused.message);
    git(&folder, &["checkout", "-q", &workspace.branch]);
    assert_eq!(checkpoints(&w, &id).await.len(), 2, "a refused restore makes nothing");
    assert!(folder.join("made.txt").is_file());

    // The restore: the files of checkpoint 1, and the state before it is saved.
    write(&folder.join("later.txt"), "by the owner\n");
    let command_id = new_id();
    let Ok(Outcome::Checkpoint(saved)) = w.run_with(&command_id, restore(&id, 1, &chat_id)).await else {
        panic!("restore_checkpoint");
    };
    assert_eq!(
        (saved.n, saved.kind, saved.turn_id.as_str()),
        (3, pb::CheckpointKind::BeforeRestore as i32, "")
    );
    assert!(!folder.join("made.txt").exists() && !folder.join("later.txt").exists());
    assert!(folder.join("README.md").is_file());
    assert_eq!(git(&folder, &["status", "--porcelain"]).trim(), "");
    let listed = checkpoints(&w, &id).await;
    assert_eq!(listed.iter().map(|checkpoint| checkpoint.n).collect::<Vec<_>>(), [3, 2, 1]);
    assert_eq!(listed[0], saved);
    // The chat where the owner pressed "Restore to here" says so.
    let events = w.latest(&chat_id).await;
    let Some(EventBody::Checkpoint(restored)) = &events.last().expect("events").body else {
        panic!("not a checkpoint event: {:?}", kinds(&events));
    };
    assert_eq!((restored.restored, restored.n, restored.saved_as), (true, 1, 3));
    assert_eq!(
        w.notes(&chat_id).pop(),
        Some(json!({ "bastion": "restore", "n": 1, "saved_as": 3 }))
    );
    // Its result is stored: the same command restores nothing a second time.
    write(&folder.join("after.txt"), "kept\n");
    let again = w.run_with(&command_id, restore(&id, 1, &chat_id)).await;
    assert_eq!(again, Ok(Outcome::Checkpoint(saved)));
    assert!(folder.join("after.txt").is_file());
    assert_eq!(w.latest(&chat_id).await.len(), events.len());
    // With no chat: no note. A restore to the saved state undoes the restore.
    std::fs::remove_file(folder.join("after.txt")).expect("remove");
    assert!(matches!(w.run(restore(&id, 3, "")).await, Ok(Outcome::Checkpoint(_))));
    assert!(folder.join("made.txt").is_file() && folder.join("later.txt").is_file());
    assert_eq!(w.latest(&chat_id).await.len(), events.len());
    assert_eq!(w.stored(|s| s.checkpoint_seq(&id)), w.stored(|s| s.highest_checkpoint(&id)));
    w.stop().await;
}

// ------------------------------------------- the fixes of the checker of part 3

/// An agent that answers `initialize` with an error, and reads on.
const REFUSING_AGENT: &str = r#"#!/usr/bin/env python3
import json, sys
for line in sys.stdin:
    got = json.loads(line)
    if got.get("type") == "control_request":
        answer = {"subtype": "error", "request_id": got["request_id"], "error": "not today"}
        sys.stdout.write(json.dumps({"type": "control_response", "response": answer}) + "\n")
        sys.stdout.flush()
"#;

#[tokio::test(flavor = "multi_thread")]
async fn e37_an_error_answer_to_initialize_stops_the_process_and_nothing_hangs() {
    let w = World::new("text", "").await;
    let (workspace, _) = w.folder_workspace("plain").await;
    let chat_id = w.chat(&workspace.workspace_id).await;
    w.claude(REFUSING_AGENT);
    let prompt_id = w.send(&chat_id, "one").await;
    let ended = w.wait(&chat_id, "the end of the process", |events| has(events, "state:exited"));
    let events = tokio::time::timeout(Duration::from_secs(20), ended)
        .await
        .expect("the process that refused the start is stopped, and its end is written");
    assert_eq!(
        kinds(&events),
        [
            "prompt:accepted",
            "state:starting",
            "notice:error",
            "notice:error",
            "start_steps",
            "session_exited:stopped",
            "state:exited"
        ]
    );
    // The words of the agent, then the notice of the engine with its
    // action (CONTRACTS-5.md 18.6; card E61, lead decision of round 2).
    assert_eq!(
        notices(&events, pb::NoticeLevel::Error),
        [
            "not today",
            "The agent did not start: it refused the start request. The prompt waits in the queue."
        ]
    );
    assert_eq!(w.listed(&chat_id).queued, 1, "the prompt stays at the head of the queue");
    assert_eq!(
        w.stored(|s| s.chat_prompt(&chat_id, &prompt_id)).expect("the prompt").state,
        PromptState::Accepted
    );
    // The chat still takes commands, and the engine stops.
    tokio::time::timeout(Duration::from_secs(5), w.done(stop_chat(&chat_id)))
        .await
        .expect("stop_chat answers");
    tokio::time::timeout(Duration::from_secs(5), w.stop())
        .await
        .expect("the engine stops");
}

/// `AGENTS_STOP_MAX` is 12 seconds: this test takes that long.
#[tokio::test(flavor = "multi_thread")]
async fn e37_the_stop_of_the_engine_does_not_wait_for_ever_for_a_chat_that_is_busy() {
    let w = World::new("text", "").await;
    let (workspace, folder) = w.workspace("alpha").await;
    let chat_id = w.chat(&workspace.workspace_id).await;
    // A checkpoint that does not end: a filter of git waits until the file
    // `hold` is gone. The chat holds its lock over that checkpoint.
    let (hold, seen) = (w.top.join("hold"), w.top.join("seen"));
    write(&hold, "");
    let filter = format!(
        "touch '{}'; while [ -e '{}' ]; do sleep 0.1; done; cat",
        seen.display(),
        hold.display()
    );
    git(&folder, &["config", "filter.hold.clean", &filter]);
    write(&folder.join(".gitattributes"), "*.held filter=hold\n");
    write(&folder.join("new.held"), "new\n");
    w.send(&chat_id, "one").await;
    let deadline = Instant::now() + PATIENCE;
    while !seen.exists() {
        assert!(Instant::now() < deadline, "the checkpoint never started");
        tokio::time::sleep(Duration::from_millis(25)).await;
    }

    let started = Instant::now();
    let stopped = tokio::time::timeout(AGENTS_STOP_MAX + Duration::from_secs(10), w.engine.stop_agents()).await;
    let took = started.elapsed();
    std::fs::remove_file(&hold).expect("remove");
    assert!(stopped.is_ok(), "the stop of the agents has an upper time limit");
    assert!(took >= AGENTS_STOP_MAX, "it waits for the chat that long: {took:?}");
    assert!(took < AGENTS_STOP_MAX + Duration::from_secs(3), "{took:?}");
    w.registry.shutdown().await;
}

/// An agent that answers `initialize`, and then reads nothing more.
const NOT_READING_AGENT: &str = r#"#!/usr/bin/env python3
import json, sys, time
got = json.loads(sys.stdin.readline())
sys.stdout.write(json.dumps({"type": "control_response", "response": {"subtype": "success", "request_id": got["request_id"]}}) + "\n")
sys.stdout.flush()
time.sleep(600)
"#;

/// `AGENT_STOP_WAIT` is 5 seconds: this test takes two times that.
#[tokio::test(flavor = "multi_thread")]
async fn e37_an_agent_that_does_not_read_holds_no_chat_and_is_stopped() {
    let w = World::new("text", "").await;
    let (workspace, _) = w.folder_workspace("plain").await;
    let chat_id = w.chat(&workspace.workspace_id).await;
    w.claude(NOT_READING_AGENT);
    // More than a pipe holds.
    w.send(&chat_id, &"x".repeat(400_000)).await;
    let delivered = w.wait(&chat_id, "the start of the turn", |events| has(events, "state:running"));
    tokio::time::timeout(Duration::from_secs(10), delivered)
        .await
        .expect("the chat is not held by a write to an agent that does not read");
    let renamed = tokio::time::timeout(Duration::from_secs(2), w.run(update(&chat_id, Some("still here"), None, None))).await;
    assert!(matches!(renamed, Ok(Ok(Outcome::Chat(_)))), "{renamed:?}");

    // The line is not written in `AGENT_STOP_WAIT`: the process is stopped.
    let events = w
        .wait(&chat_id, "the end of the process", |events| has(events, "state:exited"))
        .await;
    let tail: Vec<String> = kinds(&events).into_iter().rev().take(6).rev().collect();
    assert_eq!(
        tail,
        [
            "state:running",
            "notice:error",
            // CONTRACTS-12.md 2.2: the start failed at its step `mcp`.
            "start_steps",
            "turn_completed:failed",
            "session_exited:stopped",
            "state:exited"
        ]
    );
    assert!(notices(&events, pb::NoticeLevel::Error)[0].starts_with("The agent does not read what the engine writes."));
    let exit = w.notes(&chat_id).pop().expect("a note");
    assert_eq!(
        exit,
        json!({ "bastion": "exit", "code": null, "signal": "TERM", "reason": "stopped" })
    );
    // `stop_chat` can take seconds: it runs beside the later commands.
    let stop = pb::Command {
        command_id: new_id(),
        body: Some(stop_chat(&chat_id)),
    };
    assert!(w.engine.beside(&stop));
    w.stop().await;
}

/// What a turn of the script agent does to end only when its stdin ends:
/// it reads on, and takes no interrupt.
const UNTIL_STDIN_ENDS: &str = "        while sys.stdin.readline():\n            pass";

/// How many processes the chat started.
fn processes(w: &World, chat_id: &str) -> usize {
    w.notes(chat_id).iter().filter(|note| note["bastion"] == "process").count()
}

/// Waits until the script agent has read the user frame of a prompt.
async fn in_turn(w: &World) {
    let deadline = Instant::now() + PATIENCE;
    while !w.stdin_log().iter().any(|line| line["type"] == "user") {
        assert!(Instant::now() < deadline, "the agent never got the prompt");
        tokio::time::sleep(Duration::from_millis(25)).await;
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e37_the_queue_waits_after_a_stop_whose_process_still_printed_its_result() {
    let w = World::new("text", "").await;
    let (workspace, _) = w.folder_workspace("plain").await;
    let chat_id = w.chat(&workspace.workspace_id).await;
    w.script_agent(UNTIL_STDIN_ENDS);
    let first = w.send(&chat_id, "one").await;
    in_turn(&w).await;
    w.send(&chat_id, "two").await;
    // The agent prints its `result` when its stdin closes: while it is stopped.
    w.done(stop_chat(&chat_id)).await;
    let events = w.latest(&chat_id).await;
    let tail: Vec<String> = kinds(&events).into_iter().rev().take(4).rev().collect();
    assert_eq!(
        tail,
        ["turn_completed:completed", "state:idle", "session_exited:stopped", "state:exited"]
    );
    // The owner stopped the chat: he looks first (7.4).
    tokio::time::sleep(Duration::from_millis(500)).await;
    assert_eq!(processes(&w, &chat_id), 1, "the queue went on by itself after stop_chat");
    let stopped = w.listed(&chat_id);
    assert_eq!((stopped.state, stopped.queued), (SessionState::Exited as i32, 1));
    assert_eq!(delivered(&w.latest(&chat_id).await), [first]);
    w.stop().await;
}

/// `AGENT_INTERRUPT_WAIT` is 15 seconds: this test takes that long.
#[tokio::test(flavor = "multi_thread")]
async fn e37_the_queue_waits_after_an_interrupt_that_ended_by_a_stop() {
    let w = World::new("text", "").await;
    let (workspace, _) = w.folder_workspace("plain").await;
    let chat_id = w.chat(&workspace.workspace_id).await;
    w.script_agent(UNTIL_STDIN_ENDS);
    let first = w.send(&chat_id, "one").await;
    in_turn(&w).await;
    w.send(&chat_id, "two").await;
    w.done(interrupt(&chat_id, false)).await;
    // No `result` after the interrupt: the engine stops the process (7.5).
    let events = w
        .wait(&chat_id, "the end of the process", |events| has(events, "state:exited"))
        .await;
    assert!(has(&events, "session_exited:stopped"));
    tokio::time::sleep(Duration::from_millis(500)).await;
    assert_eq!(processes(&w, &chat_id), 1, "the queue went on by itself after the stop");
    assert_eq!(w.listed(&chat_id).queued, 1);
    assert_eq!(delivered(&w.latest(&chat_id).await), [first]);
    w.stop().await;
}

async fn listed_state(w: &World, chat_id: &str, state: SessionState, what: &str) {
    let deadline = Instant::now() + Duration::from_secs(40);
    while w.listed(chat_id).state != state as i32 {
        assert!(Instant::now() < deadline, "never: {what}");
        tokio::time::sleep(Duration::from_millis(25)).await;
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e37_a_journal_that_fails_in_a_turn_ends_the_turn_and_the_chat_goes_on() {
    use std::os::unix::fs::PermissionsExt;
    let mut w = World::new("text", "").await;
    let (workspace, _) = w.folder_workspace("plain").await;
    let chat_id = w.chat(&workspace.workspace_id).await;
    // The first segment is nearly full: the big frame of the turn fills it,
    // and the frame after it needs the next segment file.
    w.stop().await;
    let dir = w.journal_dir(&chat_id);
    {
        let mut journal = journal::Journal::open(&dir).expect("open");
        let fill = vec![b'x'; JOURNAL_SEGMENT_MAX_BYTES as usize - 512 * 1024];
        journal.append(Source::Agent, 1, &fill).expect("append");
        journal.sync().expect("sync");
    }
    w.restart().await;
    w.script_agent(
        "        emit({\"type\": \"pad\", \"pad\": \"x\" * (1024 * 1024)})\n        \
         while not os.path.exists(os.path.join(top, \"go\")):\n            time.sleep(0.05)",
    );
    let script = std::fs::read_to_string(w.top.join("claude")).expect("the script");
    w.claude(&script.replace("import json, os, sys", "import json, os, sys, time"));

    w.send(&chat_id, "one").await;
    listed_state(&w, &chat_id, SessionState::Running, "the turn started").await;
    let deadline = Instant::now() + PATIENCE;
    while std::fs::metadata(dir.join("000001.seg")).expect("the segment").len() < JOURNAL_SEGMENT_MAX_BYTES {
        assert!(Instant::now() < deadline, "the big frame never came");
        tokio::time::sleep(Duration::from_millis(25)).await;
    }
    // No new segment file can be made: the journal fails at the next frame.
    std::fs::set_permissions(&dir, std::fs::Permissions::from_mode(0o500)).expect("mode");
    write(&w.top.join("go"), "");
    // The frames are lost, the `result` too. The process is stopped, and
    // the turn ends in memory though no note can be written.
    let deadline = Instant::now() + Duration::from_secs(40);
    while w.listed(&chat_id).state != SessionState::Exited as i32 {
        if Instant::now() >= deadline {
            std::fs::set_permissions(&dir, std::fs::Permissions::from_mode(0o700)).expect("mode");
            panic!("the turn never ended after the journal failed");
        }
        tokio::time::sleep(Duration::from_millis(25)).await;
    }
    std::fs::set_permissions(&dir, std::fs::Permissions::from_mode(0o700)).expect("mode");
    assert!(!dir.join("000002.seg").exists());

    // The disk works again: the next prompt starts a process and has its turn.
    std::fs::remove_file(w.top.join("go")).expect("remove");
    w.script_agent("        pass");
    let second = w.send(&chat_id, "two").await;
    listed_state(&w, &chat_id, SessionState::Idle, "the turn of the second prompt").await;
    let events = w.latest(&chat_id).await;
    assert_eq!(delivered(&events).last(), Some(&second));
    assert_eq!(completed(&events).len(), 1, "the lost turn has no end in the journal");
    assert_eq!(processes(&w, &chat_id), 2);
    w.stop().await;
}

fn argv_of(start: &Value) -> Vec<String> {
    start["argv"]
        .as_array()
        .expect("a list")
        .iter()
        .map(|arg| arg.as_str().expect("text").to_string())
        .collect()
}

#[tokio::test(flavor = "multi_thread")]
async fn e37_a_model_set_back_to_the_default_stops_the_process_and_the_next_one_has_no_model() {
    let w = World::new("text", "--loop").await;
    let (workspace, _) = w.folder_workspace("plain").await;
    let chat_id = w.chat_with(&workspace.workspace_id, "", "sonnet", "").await.chat_id;
    w.send(&chat_id, "one").await;
    w.turns(&chat_id, 1).await;
    assert!(argv_of(&w.starts()[0]).contains(&"--model".to_string()));

    // No line tells a live process to take its default model again: the
    // idle process is stopped, and the next one starts with no `--model`.
    let Ok(Outcome::Chat(changed)) = w.run(update(&chat_id, None, Some(""), None)).await else {
        panic!("update_chat");
    };
    assert_eq!(changed.model, "");
    let ended = w.wait(&chat_id, "the end of the process", |events| has(events, "state:exited"));
    let events = tokio::time::timeout(Duration::from_secs(20), ended)
        .await
        .expect("the process with the old model is stopped");
    assert!(has(&events, "session_exited:stopped"));
    assert!(w.sent(&chat_id).iter().all(|line| line["request"]["subtype"] != "set_model"));
    let second = w.send(&chat_id, "two").await;
    let events = w.turns(&chat_id, 2).await;
    assert_eq!(delivered(&events)[1], second);
    let starts = w.starts();
    assert_eq!(starts.len(), 2);
    let argv = argv_of(&starts[1]);
    assert!(!argv.contains(&"--model".to_string()), "{argv:?}");
    assert!(argv.contains(&"--resume".to_string()), "{argv:?}");

    // While a turn runs, the process is stopped at the end of that turn,
    // and the prompt that waits starts the next process.
    w.run(update(&chat_id, None, Some("opus"), None)).await.expect("update_chat");
    w.script_agent(UNTIL_GO);
    w.done(stop_chat(&chat_id)).await;
    let third = w.send(&chat_id, "three").await;
    in_turn(&w).await;
    let before = processes(&w, &chat_id);
    w.run(update(&chat_id, None, Some(""), None)).await.expect("update_chat");
    let fourth = w.send(&chat_id, "four").await;
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert_eq!(processes(&w, &chat_id), before, "the turn that runs is not stopped");
    write(&w.top.join("go"), "");
    let events = w.turns(&chat_id, 4).await;
    assert_eq!(delivered(&events)[2..], [third, fourth]);
    assert_eq!(processes(&w, &chat_id), before + 1, "the fourth prompt has a process of its own");
    assert!(completed(&events).iter().all(|turn| turn.status() == pb::TurnStatus::Completed));
    w.stop().await;
}

/// What a turn of the script agent does to end when the file `go` is there.
const UNTIL_GO: &str = "        import time\n        while not os.path.exists(os.path.join(top, \"go\")):\n            time.sleep(0.05)";

#[tokio::test(flavor = "multi_thread")]
async fn e37_a_picture_above_the_limit_goes_to_the_agent_as_its_path() {
    let w = World::new("text", "").await;
    let (workspace, folder) = w.folder_workspace("plain").await;
    let chat_id = w.chat(&workspace.workspace_id).await;
    w.script_agent("        pass");
    std::fs::create_dir_all(folder.join(".context/attachments/1")).expect("folder");
    let big = vec![7u8; ATTACHMENT_IMAGE_MAX_BYTES as usize + 1];
    std::fs::write(folder.join(".context/attachments/1/big.png"), &big).expect("the picture");
    std::fs::write(folder.join(".context/attachments/1/full.png"), &big[1..]).expect("the picture");
    std::fs::write(folder.join(".context/attachments/1/shot.png"), b"foobar").expect("the picture");
    let attachment = |name: &str| pb::PromptBlock {
        block: Some(Block::Attachment(pb::Attachment {
            path: format!(".context/attachments/1/{name}"),
            media_type: "image/png".to_string(),
        })),
    };
    let blocks = vec![attachment("big.png"), attachment("shot.png"), attachment("full.png")];
    w.send_blocks(&chat_id, &new_id(), blocks).await.expect("accepted");
    w.turns(&chat_id, 1).await;
    let frames: Vec<Value> = w.stdin_log().into_iter().filter(|line| line["type"] == "user").collect();
    let content = frames[0]["message"]["content"].as_array().expect("a list");
    let shape: Vec<(&str, usize)> = content
        .iter()
        .map(|block| {
            let kind = block["type"].as_str().expect("a type");
            let size = block["source"]["data"].as_str().map_or(0, str::len);
            (kind, size)
        })
        .collect();
    // The picture above the limit is its path only. One at the limit is sent.
    assert_eq!(
        shape,
        [
            ("text", 0),
            ("image", 8),
            ("text", 0),
            ("image", (ATTACHMENT_IMAGE_MAX_BYTES as usize).div_ceil(3) * 4),
            ("text", 0)
        ]
    );
    assert_eq!(content[0], json!({ "type": "text", "text": ".context/attachments/1/big.png" }));
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e37_a_journal_that_lost_whole_records_is_cut_too() {
    let mut w = World::new("text", "--loop").await;
    let (workspace, _) = w.folder_workspace("plain").await;
    let chat_id = w.chat(&workspace.workspace_id).await;
    w.send(&chat_id, "one").await;
    w.turns(&chat_id, 1).await;
    let second = w.send(&chat_id, "two").await;
    let events = w.turns(&chat_id, 2).await;
    w.stop().await;
    let turns = w.stored(|s| s.chat_turns(&chat_id, 1, 99));
    let old = pb::Position {
        epoch: epoch(0),
        at: events.len() as u64,
    };

    // A crash of the host before a sync, and the file ends at the end of a
    // record: before the `result` of the second turn. No record is torn.
    // Every row of the store has its place, but the chat counted more
    // events than the journal still gives.
    let records = w.journal(&chat_id);
    let results: Vec<&journal::Record> = records
        .iter()
        .filter(|record| record.source == Source::Agent && String::from_utf8_lossy(&record.payload).contains("\"type\":\"result\""))
        .collect();
    cut_file(&segment(&w, &chat_id), results[1].at.offset);
    w.restart().await;
    let row = w.stored(|s| s.chat(&chat_id)).expect("the chat");
    assert_eq!(row.cuts, 1, "fewer events than the chat counted: the journal lost its end");
    let now = w.latest(&chat_id).await;
    assert_eq!(row.last_seq, now.len() as u64);
    let subscription = w.subscribe(&chat_id, Some(old)).await;
    assert_eq!(subscription.epoch, epoch(1));
    assert_eq!(subscription.reset.as_ref().map(|reset| reset.0), Some(ResetReason::NewEpoch));
    assert_eq!(
        w.stored(|s| s.chat_turns(&chat_id, 1, 99)),
        turns,
        "the rows are made again from the journal"
    );

    // The same, and the file ends before the `turn` note of the second
    // turn. The chat row is the one of before that turn (the count of
    // events fits), but the row of the turn points past the end.
    w.stop().await;
    cut_file(&segment(&w, &chat_id), turns[1].offset);
    {
        let store = w.store.lock().expect("lock");
        let mut row = store.chat(&chat_id).expect("the store").expect("the chat");
        row.last_seq = turns[1].first_seq - 1;
        store.update_chat(&row).expect("the chat row");
    }
    w.restart().await;
    let row = w.stored(|s| s.chat(&chat_id)).expect("the chat");
    assert_eq!(row.cuts, 2, "a row of a turn at the end of the journal: the journal lost its end");
    assert_eq!(w.stored(|s| s.chat_turns(&chat_id, 1, 99)), turns[..1]);
    let now = w.latest(&chat_id).await;
    let before_turn = turns[1].first_seq as usize - 1;
    assert_eq!(now[..before_turn], events[..before_turn]);
    assert_eq!(kinds(&now[before_turn..]), ["session_exited:crashed", "state:exited"]);
    assert_eq!(w.subscribe(&chat_id, None).await.epoch, epoch(2));
    // The prompt of the lost turn is accepted again, and waits.
    assert_eq!(
        w.stored(|s| s.chat_prompt(&chat_id, &second)).expect("the prompt").state,
        PromptState::Accepted
    );
    assert_eq!(w.listed(&chat_id).queued, 1);
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e38_a_restore_that_git_refuses_answers_with_no_path_of_the_host() {
    let w = World::new("text", "").await;
    let (workspace, folder) = w.workspace("alpha").await;
    let id = workspace.workspace_id.clone();
    let chat_id = w.chat(&id).await;
    w.script_agent("        open('made.txt', 'w').write('by the agent\\n')");
    w.send(&chat_id, "make a file").await;
    w.wait(&chat_id, "the checkpoint of the turn end", |events| {
        has(events, "checkpoint:turn_end")
    })
    .await;
    // Another git holds the index: git says so with the path of its lock.
    let git_dir = PathBuf::from(git(&folder, &["rev-parse", "--absolute-git-dir"]).trim());
    write(&git_dir.join("index.lock"), "");
    let error = w.run(restore(&id, 1, "")).await.expect_err("git refuses");
    std::fs::remove_file(git_dir.join("index.lock")).expect("remove");
    let random = w.top.file_name().expect("a name").to_string_lossy().into_owned();
    assert!(!error.message.contains(&random), "a path of the host: {}", error.message);
    assert_eq!(error.code, ErrorCode::ToolFailed as i32);
    assert_eq!(
        error.message,
        "git could not restore the checkpoint. The log of the engine has the cause."
    );
    // With the lock gone, the same restore works.
    assert!(matches!(w.run(restore(&id, 1, "")).await, Ok(Outcome::Checkpoint(_))));
    assert!(!folder.join("made.txt").exists());
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e37_a_reset_with_a_full_queue_and_big_approvals_fits_in_a_message() {
    let w = World::new("text", "").await;
    let (workspace, _) = w.folder_workspace("plain").await;
    let chat_id = w.chat(&workspace.workspace_id).await;
    // The turn asks for five tools, each with a big input, and waits.
    w.script_agent(
        "        for n in range(5):\n            \
         emit({\"type\": \"control_request\", \"request_id\": \"req-%d\" % n, \"request\": {\"subtype\": \"can_use_tool\", \
         \"tool_name\": \"Write\", \"tool_use_id\": \"tool-%d\" % n, \"input\": {\"content\": \"x\" * 250000}}})\n        \
         while sys.stdin.readline():\n            pass",
    );
    w.send(&chat_id, "one").await;
    let deadline = Instant::now() + PATIENCE;
    while w.listed(&chat_id).pending_approvals < 5 {
        assert!(Instant::now() < deadline, "the approvals never came");
        tokio::time::sleep(Duration::from_millis(25)).await;
    }
    // The queue is full, and every block of every prompt is as long as a preview.
    for _ in 0..PROMPT_QUEUE_MAX {
        let blocks = vec![text(&"y".repeat(PROMPT_PREVIEW_MAX_BYTES)); PROMPT_BLOCKS_MAX];
        w.send_blocks(&chat_id, &new_id(), blocks).await.expect("accepted");
    }

    let subscription = w.subscribe(&chat_id, None).await;
    let (reason, reset) = subscription.reset.expect("a reset");
    let message = pb::HostMessage {
        body: Some(pb::host_message::Body::ResumeReset(pb::ResumeReset {
            handle: 1,
            epoch: subscription.epoch,
            reason: reason as i32,
            state: Some(pb::resume_reset::State::Session(reset.clone())),
        })),
    };
    assert!(
        bastion_protocol::message::encode_host(&message).is_ok(),
        "the reset is {} bytes: it fits in no message frame",
        message.encoded_len()
    );
    assert!(reset.encoded_len() <= SESSION_RESET_MAX_BYTES, "{}", reset.encoded_len());
    // Nothing is left out: every prompt and every approval is there, cut.
    assert_eq!(reset.queue.len(), PROMPT_QUEUE_MAX);
    for prompt in &reset.queue {
        assert!(prompt.cut);
        assert_eq!(prompt.blocks.len(), PROMPT_BLOCKS_MAX);
        assert!(
            prompt
                .blocks
                .iter()
                .all(|block| matches!(&block.block, Some(Block::Text(text)) if !text.is_empty()))
        );
    }
    let inputs: Vec<(bool, usize)> = reset
        .pending_approvals
        .iter()
        .map(|event| match &event.body {
            Some(EventBody::ApprovalRequested(requested)) => (requested.input_cut, requested.input_json.len()),
            other => panic!("not an approval: {other:?}"),
        })
        .collect();
    assert_eq!(inputs.len(), 5);
    assert!(!inputs[0].0 && inputs[0].1 > 250_000, "the first one has its input");
    assert_eq!(inputs[4], (true, "{\"cut\":true}".len()), "the budget is reached: the input is cut");
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn bug_remove_project_fails_when_its_folder_has_a_chat() {
    let w = World::new("text", "").await;
    let (workspace, _) = w.folder_workspace("plain").await;
    let chat_id = w.chat(&workspace.workspace_id).await;
    w.send(&chat_id, "hello").await;
    w.turns(&chat_id, 1).await;
    w.done(Body::RemoveProject(pb::RemoveProject {
        project_id: workspace.project_id.clone(),
    }))
    .await;
    assert!(w.stored(|s| s.projects()).is_empty());
    assert!(w.stored(|s| s.workspaces_of(&workspace.project_id)).is_empty());
    assert!(w.stored(|s| s.chat(&chat_id)).is_none());
    assert!(w.registry.subscribe_host().snapshot.chats.is_empty());
    w.stop().await;
}
