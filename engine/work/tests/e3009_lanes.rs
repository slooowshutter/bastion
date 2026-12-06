//! Card E3009, part 2 (CONTRACTS-30.md section 6 rule 1b), through a real
//! engine: the workspace of a lane of a running plan wakes its thread only
//! for a question of its agent, and once its lane ended it wakes the thread
//! as any workspace at "Chief steers" does.
//!
//! The plan is in the store and no driver moves it (no `PlanChanged` is
//! sent), so each turn here is one that the test makes. The plan of two
//! lanes that the runner runs with fake agents is in `chief::run::tests`:
//! its thread gets the runner's lines and no other.
//!
//! The clock of the sender of the wakes is the system's: a wake comes
//! `CHIEF_WAKE_QUIET` after its last line. Wakes come in the order of their
//! lines, so a line that should not be there shows in the wake that follows.

mod common;

use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::agent_event::Body as EventBody;
use bastion_protocol::pb::prompt_block::Block;
use bastion_store::ProjectRow;
use common::claude_world::ClaudeWorld;
use common::codex_world::{approvals, items};
use common::write;

/// The stand-in `claude`. A prompt whose first word is `ASK` (after the
/// line of its author) asks one question and goes on when it is answered;
/// every turn answers "Done: " and the prompt.
const AGENT: &str = r#"#!/usr/bin/env python3
import json, os, sys, uuid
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
model_usage = {"script": {"inputTokens": 1, "outputTokens": 1, "cacheReadInputTokens": 0, "cacheCreationInputTokens": 0, "costUSD": 0.0, "contextWindow": 1000}}
session = str(uuid.uuid4())
turns = 0
COLOR = {"question": "Which color for the button?", "header": "Color", "multiSelect": False, "options": [{"label": "Blue", "description": "As the logo."}, {"label": "Red", "description": "As the alerts."}]}
for line in sys.stdin:
    got = json.loads(line)
    if got.get("type") == "control_request":
        emit({"type": "control_response", "response": {"subtype": "success", "request_id": got["request_id"], "response": {"commands": []}}})
    elif got.get("type") == "user":
        turns += 1
        content = got["message"]["content"]
        text = content if isinstance(content, str) else "".join(block.get("text", "") for block in content)
        emit({"type": "system", "subtype": "init", "session_id": session, "claude_code_version": "2.1.322", "model": "script", "slash_commands": []})
        words = text.split("\n\n", 1)[1] if text.startswith("From ") and "\n\n" in text else text
        if words.split()[:1] == ["ASK"]:
            request = "ask-%d-%d" % (os.getpid(), turns)
            emit({"type": "control_request", "request_id": request, "request": {"subtype": "can_use_tool", "tool_name": "AskUserQuestion", "display_name": "AskUserQuestion", "input": {"questions": [COLOR]}, "description": "", "tool_use_id": "toolu_" + request}})
            for answer in sys.stdin:
                if json.loads(answer).get("type") == "control_response":
                    break
        message = "msg_%d_%d" % (os.getpid(), turns)
        emit({"type": "assistant", "uuid": str(uuid.uuid4()), "message": {"id": message, "model": "script", "content": [{"type": "text", "text": "Done: " + words}], "usage": usage}})
        emit({"type": "result", "subtype": "success", "is_error": False, "duration_ms": 5, "num_turns": 1, "modelUsage": model_usage})
"#;

/// The first line of a wake (`chief::FROM_BASTION`), then its lines.
const FROM_BASTION: &str = "From Bastion, not from the owner:";

/// A host with the git project `demo` and its workspace, Chief's project
/// with one thread, and a chat of `demo` whose workspace is at "Chief
/// steers" and is the lane of a running plan of two lanes.
struct Lane {
    c: ClaudeWorld,
    thread: String,
    chat: String,
    plan: pb::Plan,
}

impl Lane {
    async fn new() -> Lane {
        let c = ClaudeWorld::new().await;
        write(&c.c.bin.join("claude"), AGENT);
        let home = chief_home(&c);
        let thread = c.claude_chat_in(&home).await.chat_id;
        let workspace_id = c.c.workspace.workspace_id.clone();
        {
            let store = c.c.w.store.lock().expect("lock");
            store
                .set_workspace_level(&workspace_id, pb::WorkspaceLevel::ChiefSteers)
                .expect("the level");
            store.set_chief_thread(&workspace_id, &thread).expect("the thread");
        }
        let chat = c.claude_chat().await.chat_id;
        let lane = |title: &str, state: pb::PlanLaneState| pb::PlanLane {
            lane_id: new_id(),
            title: title.into(),
            project_id: c.c.project.project_id.clone(),
            agent: "claude".into(),
            state: state as i32,
            ..Default::default()
        };
        let first = pb::PlanLane {
            workspace_id,
            chat_id: chat.clone(),
            ..lane("the button", pb::PlanLaneState::Running)
        };
        let second = pb::PlanLane {
            after_lane_id: first.lane_id.clone(),
            waits: "waits for the button to merge".into(),
            ..lane("the badge", pb::PlanLaneState::Waiting)
        };
        let plan = pb::Plan {
            plan_id: new_id(),
            thread_id: thread.clone(),
            title: "Two things".into(),
            state: pb::PlanState::Running as i32,
            lanes: vec![first, second],
            created_ms: 10_000,
            changed_ms: 10_000,
            started_ms: 11_000,
            ..Default::default()
        };
        let lane = Lane { c, thread, chat, plan };
        lane.store_plan();
        lane
    }

    fn store_plan(&self) {
        self.c.c.w.store.lock().expect("lock").put_plan(&self.plan).expect("the plan");
    }

    /// The owner writes in the chat of the lane, and its turn ends: the
    /// `count`th turn of the chat.
    async fn owner_says(&self, words: &str, count: usize) {
        self.c.c.send(&self.chat, words).await;
        self.idle_after(count).await;
    }

    async fn idle_after(&self, count: usize) {
        self.c.c.turns(&self.chat, count).await;
        let idle = |chat: &pb::Chat| chat.state() == pb::SessionState::Idle && chat.queued == 0;
        self.c.c.wait_listed(&self.chat, "the chat is idle", idle).await;
    }

    /// The lines of each wake that the thread was given, oldest first, once
    /// `count` wakes were.
    async fn wakes(&self, count: usize) -> Vec<Vec<String>> {
        let what = format!("{count} wakes of the thread");
        let events = self.c.c.wait(&self.thread, &what, |events| wakes_in(events).len() >= count).await;
        wakes_in(&events)
    }
}

/// Chief's project and its one workspace, as `open_chief` makes them: a
/// plain folder `<root>/chief` with `chief` set. The answer: the ID of the
/// workspace.
fn chief_home(c: &ClaudeWorld) -> String {
    let w = &c.c.w;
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
        project_id: project.project_id,
        name: "Chief".into(),
        state: pb::WorkspaceState::Ready as i32,
        created_ms: 9_000,
        ..Default::default()
    };
    store.insert_workspace(&workspace).expect("its workspace");
    workspace.workspace_id
}

/// The lines of each wake of a chat: its prompts of the author `bastion`
/// that it accepted, with no first line.
fn wakes_in(events: &[pb::AgentEvent]) -> Vec<Vec<String>> {
    let given = items(events);
    let prompts = events.iter().filter_map(|event| match &event.body {
        Some(EventBody::Prompt(prompt)) if prompt.author == "bastion" && prompt.state() == pb::PromptState::Accepted => Some(prompt),
        _ => None,
    });
    let texts = prompts.filter_map(|prompt| {
        let item = given.iter().find(|item| item.item_id == format!("prompt-{}", prompt.prompt_id))?;
        let blocks = item.blocks.iter().filter_map(|block| match &block.block {
            Some(Block::Text(text)) => Some(text.as_str()),
            _ => None,
        });
        Some(blocks.collect::<String>())
    });
    let lines = |text: String| {
        let lines = text.strip_prefix(FROM_BASTION).unwrap_or(&text).trim_start_matches('\n');
        lines.lines().map(str::to_string).collect()
    };
    texts.map(lines).collect()
}

#[tokio::test(flavor = "multi_thread")]
async fn e3009_a_lane_wakes_its_thread_only_for_a_question_and_as_any_workspace_once_it_ended() {
    let mut t = Lane::new().await;
    let chat = t.chat.clone();

    // The end of a turn of the lane's workspace: the runner's to follow.
    t.owner_says("Make the button.", 1).await;

    // A question of its agent wakes the thread, with that line only.
    t.c.c.send(&chat, "ASK which color").await;
    let asked = t.c.c.wait(&chat, "a question", |events| !approvals(events).is_empty()).await;
    let request_id = approvals(&asked)[0].request_id.clone();
    let wakes = t.wakes(1).await;
    assert_eq!(wakes.len(), 1, "{wakes:#?}");
    assert_eq!(wakes[0].len(), 1, "the question only: {wakes:#?}");
    let asks = format!("(chat {chat}) asks, request_id {request_id}: \"Which color for the button?\"");
    assert!(wakes[0][0].contains(&asks), "{}", wakes[0][0]);
    // The owner answers it: that turn ends, and is the runner's too.
    t.c.c.answer(&chat, &request_id, pb::ApprovalOption::AllowOnce).await;
    t.idle_after(2).await;

    // The lane is stopped; the plan runs on with its second lane. A turn
    // there now wakes the thread, as in any workspace at "Chief steers".
    t.plan.lanes[0].state = pb::PlanLaneState::Stopped as i32;
    t.store_plan();
    t.owner_says("Make it blue.", 3).await;
    let wakes = t.wakes(2).await;
    assert_eq!(wakes.len(), 2, "{wakes:#?}");
    assert_eq!(wakes[1].len(), 1, "the last turn only: {wakes:#?}");
    let line = &wakes[1][0];
    assert!(line.contains(&format!("(chat {chat}): the turn ended.")), "{line}");
    assert!(line.ends_with("Last answer: Done: Make it blue."), "{line}");

    // And so once the plan ended.
    t.plan.lanes[0].state = pb::PlanLaneState::Merged as i32;
    t.plan.lanes[1].state = pb::PlanLaneState::Dropped as i32;
    t.plan.state = pb::PlanState::Done as i32;
    t.store_plan();
    t.owner_says("Add a test.", 4).await;
    let wakes = t.wakes(3).await;
    assert_eq!(wakes.len(), 3, "{wakes:#?}");
    assert_eq!(wakes[2].len(), 1, "{wakes:#?}");
    assert!(wakes[2][0].ends_with("Last answer: Done: Add a test."), "{}", wakes[2][0]);
    t.c.c.w.registry.shutdown().await;
}
