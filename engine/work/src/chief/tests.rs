//! The tests of card S3001 for `chief/` (CONTRACTS-30.md section 12): the
//! helpers, a prompt of each author through the journal and `read_events`,
//! the snapshot fields after a `publish_*`, the lines that wait for a
//! thread, the events of a turn, and who gets Chief's tools. The tests with
//! an agent use the stand-in `claude` of the acceptance tests, as the tests
//! of `chats.rs` do: this is one more copy of their helpers, in the test
//! build only.

#[allow(clippy::duplicate_mod)]
#[path = "../../tests/common/mod.rs"]
mod world;

use std::time::Duration;

use bastion_agent::decode::AgentKind;
use bastion_agent::notes;
use bastion_agent::tools::{ChiefTool, HubTool, HubToolKind};
use bastion_core::limits::CHIEF_READ_MAX_BYTES;
use bastion_net::devices::CLI_DEVICE_ID;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use bastion_protocol::pb::agent_event::Body as EventBody;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::host_event::Event;
use bastion_protocol::pb::prompt_block::Block;
use bastion_store::ProjectRow;
use bastion_term::registry::{Caller, Upper};
use serde_json::{Value, json};
use tokio::sync::broadcast;

use self::world::claude_world::{ClaudeWorld, STAND_IN};
use self::world::codex_world::{approvals, items, turn_completed};
use self::world::engine_world::{EngineWorld, PATIENCE};
use self::world::write;
use super::*;

fn text(text: &str) -> Vec<pb::PromptBlock> {
    vec![pb::PromptBlock {
        block: Some(Block::Text(text.to_string())),
    }]
}

fn prompt(chat_id: &str, words: &str) -> pb::SendPrompt {
    pb::SendPrompt {
        steer: false,
        chat_id: chat_id.to_string(),
        prompt_id: new_id(),
        blocks: text(words),
    }
}

fn event(body: EventBody) -> pb::AgentEvent {
    pb::AgentEvent {
        body: Some(body),
        ..Default::default()
    }
}

fn completed(status: pb::TurnStatus, category: &str, message: &str, limit: bool) -> pb::AgentEvent {
    event(EventBody::TurnCompleted(pb::TurnCompleted {
        status: status as i32,
        error_category: category.to_string(),
        error_message: message.to_string(),
        limit,
        ..Default::default()
    }))
}

// ------------------------------------------------------------ the helpers

#[test]
fn s3001_where_line_leaves_an_empty_part_out() {
    assert_eq!(
        where_line("Bastion", "beijing", "Fix the login"),
        "→ Bastion / beijing / Fix the login"
    );
    assert_eq!(where_line("Bastion", "beijing", ""), "→ Bastion / beijing");
    assert_eq!(where_line("Bastion", "", "Fix the login"), "→ Bastion / Fix the login");
    assert_eq!(where_line("Bastion", "", ""), "→ Bastion");
    assert_eq!(where_line("", "", ""), "→");
}

#[test]
fn s3001_an_answer_is_cut_at_a_character_border_with_its_last_line() {
    let short = "é".repeat(CHIEF_READ_MAX_BYTES / 2);
    assert_eq!(short.len(), CHIEF_READ_MAX_BYTES);
    assert_eq!(cut_answer(&short), short, "at the limit it is whole");
    assert_eq!(cut_answer(""), "");

    let long = format!("{short}é");
    let cut = cut_answer(&long);
    assert!(cut.len() <= CHIEF_READ_MAX_BYTES, "{}", cut.len());
    let kept = cut.strip_suffix("\n… cut").expect("the last line");
    assert!(!kept.is_empty() && kept.chars().all(|c| c == 'é'), "cut at a character border");
    assert!(CHIEF_READ_MAX_BYTES - cut.len() < 'é'.len_utf8(), "as much as fits is kept");
    assert_eq!(cut.lines().last(), Some("… cut"));
    // What was cut once is not cut again.
    assert_eq!(cut_answer(&cut), cut);
}

#[test]
fn s3001_the_argument_helpers_give_the_text_of_the_error() {
    let arguments = json!({
        "chat": "c1",
        "empty": "",
        "number": 3,
        "nothing": null,
        "choices": ["Blue", "Red"],
        "mixed": ["Blue", 3],
    });
    assert_eq!(argument(&arguments, "chat"), Ok("c1"));
    for name in ["missing", "empty", "number", "nothing", "choices"] {
        assert_eq!(argument(&arguments, name), Err(format!("{name} is needed: a text.")), "{name}");
    }
    assert_eq!(optional_argument(&arguments, "chat"), Ok(Some("c1")));
    for name in ["missing", "empty", "nothing"] {
        assert_eq!(optional_argument(&arguments, name), Ok(None), "{name}");
    }
    for name in ["number", "choices"] {
        assert_eq!(
            optional_argument(&arguments, name),
            Err(format!("{name} must be a text.")),
            "{name}"
        );
    }
    assert_eq!(
        list_argument(&arguments, "choices"),
        Ok(vec!["Blue".to_string(), "Red".to_string()])
    );
    for name in ["missing", "nothing"] {
        assert_eq!(list_argument(&arguments, name), Ok(Vec::new()), "{name}");
    }
    for name in ["chat", "number", "mixed"] {
        assert_eq!(
            list_argument(&arguments, name),
            Err(format!("{name} must be a list of texts.")),
            "{name}"
        );
    }
    // Section 5: an unknown ID says so and names `overview`.
    assert_eq!(unknown_id("chat", "c9"), "No chat c9. Call overview for the IDs.");
    assert!(unknown_id("workspace", &"x".repeat(100_000)).len() < 1_000, "a long ID is cut");
    assert_eq!(
        (answered("done"), refused("no")),
        (
            Some(CallOutcome::Text {
                text: "done".into(),
                is_error: false
            }),
            Some(CallOutcome::Text {
                text: "no".into(),
                is_error: true
            })
        )
    );
}

#[test]
fn s3001_a_stored_level_0_is_you_steer() {
    let level = |level: i32| {
        level_of(&pb::Workspace {
            level,
            ..Default::default()
        })
    };
    assert_eq!(level(0), pb::WorkspaceLevel::YouSteer);
    assert_eq!(level(1), pb::WorkspaceLevel::YouSteer);
    assert_eq!(level(2), pb::WorkspaceLevel::ChiefDrafts);
    assert_eq!(level(3), pb::WorkspaceLevel::ChiefSteers);
    assert_eq!(
        level(4),
        pb::WorkspaceLevel::YouSteer,
        "a level of a newer build never lets Chief act"
    );
    assert_eq!(level(-1), pb::WorkspaceLevel::YouSteer);
}

#[test]
fn s3001_the_first_line_of_each_author() {
    assert_eq!(first_line("").expect("the owner"), None);
    assert_eq!(first_line(AUTHOR_CHIEF).expect("chief"), Some(FROM_CHIEF));
    assert_eq!(first_line(AUTHOR_BASTION).expect("bastion"), Some(FROM_BASTION));
    assert_eq!(FROM_CHIEF, "From Chief, the owner's main agent, for the owner:");
    assert_eq!(FROM_BASTION, "From Bastion, not from the owner:");
    for other in ["Chief", "owner", "bastion ", "user"] {
        assert_eq!(first_line(other).expect_err(other).code, ErrorCode::InvalidArgument);
    }

    // Before the first text block, with an empty line.
    let attachment = pb::PromptBlock {
        block: Some(Block::Attachment(pb::Attachment {
            path: ".context/attachments/a/shot.png".into(),
            media_type: "image/png".into(),
        })),
    };
    let blocks = vec![attachment.clone(), text("Fix it.").remove(0), text("And this.").remove(0)];
    assert_eq!(
        with_first_line(blocks, FROM_CHIEF),
        vec![
            attachment.clone(),
            text(&format!("{FROM_CHIEF}\n\nFix it.")).remove(0),
            text("And this.").remove(0)
        ]
    );
    // A prompt with no text gets the line as its first block.
    assert_eq!(
        with_first_line(vec![attachment.clone()], FROM_BASTION),
        vec![text(FROM_BASTION).remove(0), attachment]
    );
}

#[test]
fn s3001_how_a_turn_ended_for_the_cards() {
    use pb::TurnStatus::{Completed, Failed, Interrupted, MaxTurns};
    let notice = |level: pb::NoticeLevel, words: &str| {
        event(EventBody::Notice(pb::Notice {
            level: level as i32,
            text: words.to_string(),
            ..Default::default()
        }))
    };
    let exited = |reason: &str| {
        event(EventBody::SessionExited(pb::SessionExited {
            reason: reason.to_string(),
            ..Default::default()
        }))
    };
    // No end in these events: no event.
    assert_eq!(turn_end(&[], true), None);
    assert_eq!(turn_end(&[notice(pb::NoticeLevel::Error, "x")], true), None);
    assert_eq!(turn_end(&[completed(Completed, "", "", false)], true), Some(None));
    assert_eq!(
        turn_end(&[completed(Interrupted, "", "", false)], true),
        Some(Some("it was interrupted".to_string()))
    );
    assert_eq!(
        turn_end(&[completed(MaxTurns, "", "", false)], true),
        Some(Some("it reached its limit of turns".to_string()))
    );
    // The error of the agent, else the last warning or error of the turn.
    assert_eq!(
        turn_end(&[completed(Failed, "agent", "Not logged in", false)], true),
        Some(Some("Not logged in".to_string()))
    );
    let noticed = [
        notice(pb::NoticeLevel::Warning, "older"),
        notice(pb::NoticeLevel::Error, "The agent did not start."),
        notice(pb::NoticeLevel::Info, "an info"),
        completed(Failed, "agent", "", false),
    ];
    assert_eq!(turn_end(&noticed, true), Some(Some("The agent did not start.".to_string())));
    assert_eq!(
        turn_end(&[completed(Failed, "agent", "", false)], true),
        Some(Some("its agent gave no reason".to_string()))
    );
    // The end of the process: its reason; none when the engine stops.
    let ended = |reason: &str| [completed(Failed, "process_exit", "", false), exited(reason)];
    assert_eq!(
        turn_end(&ended("crashed"), true),
        Some(Some("the process of its agent ended (crashed)".to_string()))
    );
    assert_eq!(turn_end(&ended(""), true), Some(Some("the process of its agent ended".to_string())));
    assert_eq!(turn_end(&ended("engine_stop"), true), None);
    // A usage limit: the limit rule of the chat goes on with it.
    assert_eq!(turn_end(&[completed(Failed, "agent", "limit", true)], true), None);
    assert_eq!(
        turn_end(&[completed(Failed, "agent", "limit", true)], false),
        Some(Some("limit".to_string())),
        "a chat with no limit rule: the turn failed"
    );
    // The last end counts.
    assert_eq!(
        turn_end(
            &[completed(Failed, "agent", "first", false), completed(Completed, "", "", false)],
            true
        ),
        Some(None)
    );
}

#[test]
fn s3001_a_question_is_not_a_permission() {
    assert!(is_question(AgentKind::Claude, "AskUserQuestion"));
    assert!(is_question(AgentKind::Claude, "ExitPlanMode"));
    for permission in ["Bash", "Edit", "Write", "mcp__bastion__run_agent", "mcp__notion__search", ""] {
        assert!(!is_question(AgentKind::Claude, permission), "{permission}");
    }
    // The decoders of Codex and of ACP name no tool of these kinds.
    assert!(!is_question(AgentKind::Codex, "AskUserQuestion"));
    assert!(!is_question(AgentKind::Acp, "ExitPlanMode"));
}

fn other_tool(name: &str, kind: HubToolKind) -> HubTool {
    HubTool {
        hub_name: name.to_string(),
        description: String::new(),
        input_schema: json!({"type": "object"}),
        kind,
        offered: true,
        why: String::new(),
        asks: false,
        read_only: false,
    }
}

#[test]
fn s3001_the_tools_of_chief_come_after_send_feedback() {
    let names = |tools: &[HubTool]| tools.iter().map(|tool| tool.hub_name.clone()).collect::<Vec<_>>();
    let hub = || {
        vec![
            other_tool("workspace_info", HubToolKind::WorkspaceInfo),
            other_tool("send_feedback", HubToolKind::SendFeedback),
            other_tool("run_agent", HubToolKind::RunAgent),
            other_tool("device_run", HubToolKind::DeviceRun),
            other_tool(
                "notion__search",
                HubToolKind::Outside {
                    server: "notion".into(),
                    tool: "search".into(),
                },
            ),
        ]
    };
    let overview = hub_tool(ChiefTool::Overview, "Everything.", json!({"type": "object"}), true);
    assert_eq!(
        (
            overview.hub_name.as_str(),
            &overview.kind,
            overview.offered,
            overview.asks,
            overview.read_only
        ),
        ("overview", &HubToolKind::Chief(ChiefTool::Overview), true, false, true)
    );
    let send = hub_tool(ChiefTool::Send, "A message.", json!({"type": "object"}), false);
    assert!(!send.read_only && !send.asks);
    let chief = vec![overview, send];

    // A thread: its tools, and neither `run_agent` nor `device_run`.
    assert_eq!(
        names(&place_tools(hub(), chief.clone(), true)),
        ["workspace_info", "send_feedback", "overview", "send", "notion__search"]
    );
    // A reviewer keeps the tools of its chat.
    let verdict = vec![hub_tool(ChiefTool::ReviewVerdict, "The verdict.", json!({"type": "object"}), false)];
    assert_eq!(
        names(&place_tools(hub(), verdict, false)),
        [
            "workspace_info",
            "send_feedback",
            "review_verdict",
            "run_agent",
            "device_run",
            "notion__search"
        ]
    );
    // Any other chat: the list as it was.
    assert_eq!(place_tools(hub(), Vec::new(), false), hub());
}

// ------------------------------------------------- what waits for a thread

// `s3001_at_most_50_lines_wait_for_a_thread` went at the merge of E3004: a
// line for an ID that is no thread is dropped now, and
// `e3004_at_most_50_lines_wait_and_the_first_line_counts_the_dropped` checks
// the same with real threads.

// ------------------------------------------------------------ the snapshot

fn action(state: pb::ChiefActionState, created_ms: u64) -> pb::ChiefAction {
    pb::ChiefAction {
        action_id: new_id(),
        thread_id: "thread".into(),
        kind: pb::ChiefActionKind::Send as i32,
        state: state as i32,
        workspace_id: "w1".into(),
        project_name: "Bastion".into(),
        workspace_name: "beijing".into(),
        chat_title: "Fix the login".into(),
        text: "Fix the login.".into(),
        created_ms,
        ..Default::default()
    }
}

/// The events of the `host` stream that came since the last call.
fn host_events(events: &mut broadcast::Receiver<(u64, Event)>) -> Vec<Event> {
    let mut seen = Vec::new();
    while let Ok((_, event)) = events.try_recv() {
        seen.push(event);
    }
    seen
}

#[tokio::test(flavor = "multi_thread")]
async fn s3001_publish_puts_what_is_open_in_the_snapshot_and_takes_it_out_after() {
    let mut w = EngineWorld::new("exit 1").await;
    let engine = w.engine.clone();
    let snapshot = || w.registry.host_snapshot();
    // A host with no Chief: nothing of part 30 in its snapshot.
    let empty = snapshot();
    assert!(empty.chief.is_none() && empty.chief_actions.is_empty());
    assert!(empty.chief_items.is_empty() && empty.plans.is_empty());
    let mut events = w.registry.subscribe_host().events;

    // An action: in the snapshot while HELD or DRAFT.
    let held = action(pb::ChiefActionState::Held, 100);
    let draft = action(pb::ChiefActionState::Draft, 200);
    engine.publish_chief_action(&held).expect("published");
    engine.publish_chief_action(&draft).expect("published");
    assert_eq!(snapshot().chief_actions, [held.clone(), draft.clone()]);
    assert_eq!(
        host_events(&mut events),
        [Event::ChiefActionUpserted(held.clone()), Event::ChiefActionUpserted(draft.clone())]
    );
    let stored = |action_id: &str| w.store.lock().expect("lock").chief_action(action_id).expect("read");
    assert_eq!(stored(&held.action_id), Some(held.clone()));
    // It ran: out of the snapshot, and published once more with its last state.
    let done = pb::ChiefAction {
        state: pb::ChiefActionState::Done as i32,
        ended_ms: 5_100,
        ..held.clone()
    };
    engine.publish_chief_action(&done).expect("published");
    assert_eq!(snapshot().chief_actions, std::slice::from_ref(&draft));
    assert_eq!(host_events(&mut events), [Event::ChiefActionUpserted(done.clone())]);
    assert_eq!(stored(&held.action_id), Some(done.clone()));
    // A draft that changes keeps its place; one that is published again
    // after its end does not come back.
    let edited = pb::ChiefAction {
        text: "Fix the login, and add a test.".into(),
        ..draft.clone()
    };
    engine.publish_chief_action(&edited).expect("published");
    engine.publish_chief_action(&done).expect("published");
    assert_eq!(snapshot().chief_actions, std::slice::from_ref(&edited));
    host_events(&mut events);

    // An item: in the snapshot while it has no answer.
    let item = pb::ChiefItem {
        item_id: new_id(),
        thread_id: "thread".into(),
        kind: pb::ChiefItemKind::Question as i32,
        title: "Which color?".into(),
        created_ms: 300,
        ..Default::default()
    };
    engine.publish_chief_item(&item).expect("published");
    assert_eq!(snapshot().chief_items, std::slice::from_ref(&item));
    let answered = pb::ChiefItem {
        note: "Blue.".into(),
        answered_ms: 400,
        ..item.clone()
    };
    engine.publish_chief_item(&answered).expect("published");
    assert!(snapshot().chief_items.is_empty());
    assert_eq!(
        host_events(&mut events),
        [Event::ChiefItemUpserted(item.clone()), Event::ChiefItemUpserted(answered.clone())]
    );
    assert_eq!(
        w.store.lock().expect("lock").chief_item(&item.item_id).expect("read"),
        Some(answered)
    );
    let open_item = pb::ChiefItem {
        item_id: new_id(),
        created_ms: 500,
        ..item.clone()
    };
    engine.publish_chief_item(&open_item).expect("published");

    // A plan: in the snapshot while PROPOSED or RUNNING. Its lane waits for
    // its merge: the runner ends a plan with no open lane at the restart below.
    let proposed = pb::Plan {
        plan_id: new_id(),
        thread_id: "thread".into(),
        title: "Ten things".into(),
        state: pb::PlanState::Proposed as i32,
        lanes: vec![pb::PlanLane {
            lane_id: new_id(),
            state: pb::PlanLaneState::InReview as i32,
            pull_request_url: "https://github.com/acme/app/pull/9".into(),
            ..Default::default()
        }],
        created_ms: 600,
        ..Default::default()
    };
    let other = pb::Plan {
        plan_id: new_id(),
        created_ms: 700,
        ..proposed.clone()
    };
    engine.publish_plan(&proposed).expect("published");
    engine.publish_plan(&other).expect("published");
    let running = pb::Plan {
        state: pb::PlanState::Running as i32,
        started_ms: 800,
        ..proposed.clone()
    };
    engine.publish_plan(&running).expect("published");
    assert_eq!(snapshot().plans, [running.clone(), other.clone()], "it keeps its place");
    let stopped = pb::Plan {
        state: pb::PlanState::Stopped as i32,
        ended_ms: 900,
        ..other.clone()
    };
    engine.publish_plan(&stopped).expect("published");
    assert_eq!(snapshot().plans, std::slice::from_ref(&running));
    let plans: Vec<Event> = host_events(&mut events)
        .into_iter()
        .filter(|event| matches!(event, Event::PlanUpserted(_)))
        .collect();
    assert_eq!(
        plans,
        [
            Event::PlanUpserted(proposed),
            Event::PlanUpserted(other),
            Event::PlanUpserted(running.clone()),
            Event::PlanUpserted(stopped.clone())
        ]
    );
    assert_eq!(
        w.store.lock().expect("lock").plans(10).expect("read"),
        [stopped, running.clone()],
        "every plan is stored, newest first"
    );

    // Chief's home: in the snapshot, with no event of its own.
    assert_eq!(engine.chief_home().expect("read"), None);
    let home = pb::ChiefHome {
        project_id: new_id(),
        workspace_id: new_id(),
    };
    engine.publish_chief_home(&home);
    assert_eq!(snapshot().chief, Some(home));
    assert!(host_events(&mut events).is_empty());

    // The snapshot of a start is made from the store: what is open, and
    // the home only when Chief's project is there.
    drop(events);
    w.restart(true).await;
    let after = w.registry.host_snapshot();
    assert_eq!(after.chief, None, "the home that was published had no project");
    assert_eq!(after.chief_actions, std::slice::from_ref(&edited));
    assert_eq!(after.chief_items, std::slice::from_ref(&open_item));
    assert_eq!(after.plans, std::slice::from_ref(&running));

    let (project, workspace) = chief_project(&w);
    assert_eq!(
        w.engine.chief_home().expect("read"),
        Some(pb::ChiefHome {
            project_id: project.project_id.clone(),
            workspace_id: workspace.workspace_id.clone(),
        })
    );
    w.restart(true).await;
    let after = w.registry.host_snapshot();
    assert_eq!(
        after.chief,
        Some(pb::ChiefHome {
            project_id: project.project_id.clone(),
            workspace_id: workspace.workspace_id.clone(),
        })
    );
    // `Project.chief` as a client gets it.
    let listed = |project_id: &str| after.projects.iter().find(|listed| listed.project_id == project_id).cloned();
    assert!(listed(&project.project_id).expect("Chief's project").chief);
}

/// Chief's project and its one workspace, as `open_chief` will make them:
/// a plain folder `<root>/chief` with `chief` set.
fn chief_project(w: &EngineWorld) -> (ProjectRow, pb::Workspace) {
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

#[tokio::test(flavor = "multi_thread")]
async fn s3001_a_workspace_is_published_with_the_level_that_the_store_holds() {
    let w = EngineWorld::new("exit 1").await;
    let project = w.project("demo", "").await;
    // As a long step holds it: read before the owner changed the level.
    let read_before = w.workspace(&project.project_id).await;
    assert_eq!(read_before.level, 0, "a new workspace has no level: You steer");
    assert_eq!(level_of(&read_before), pb::WorkspaceLevel::YouSteer);
    let id = read_before.workspace_id.clone();
    let listed = || {
        let all = w.registry.host_snapshot().workspaces;
        all.into_iter().find(|listed| listed.workspace_id == id).expect("listed")
    };
    assert_eq!(listed(), read_before, "published as it is stored");

    {
        let store = w.store.lock().expect("lock");
        store.set_workspace_level(&id, pb::WorkspaceLevel::ChiefSteers).expect("the level");
        store.set_chief_thread(&id, "thread-1").expect("the thread");
    }
    let mut events = w.engine.chief_events();
    let mut host = w.registry.subscribe_host().events;
    let renamed = pb::Workspace {
        name: "beijing".into(),
        ..read_before.clone()
    };
    w.engine.publish_workspace(&renamed);
    let expected = pb::Workspace {
        level: pb::WorkspaceLevel::ChiefSteers as i32,
        chief_thread_id: "thread-1".into(),
        ..renamed.clone()
    };
    assert_eq!(listed(), expected, "the name of the caller, the level of the store");
    assert!(host_events(&mut host).contains(&Event::WorkspaceUpserted(expected)));
    assert_eq!(
        events.try_recv().expect("an event of Chief"),
        ChiefEvent::WorkspaceChanged { workspace_id: id.clone() }
    );
}

// ------------------------------------------------------ who gets the tools

/// One message of an agent to the hub of its chat, and the reply.
async fn hub(w: &EngineWorld, chat_id: &str, message: Value) -> Value {
    let caller = Caller {
        device_id: CLI_DEVICE_ID.to_string(),
        local: true,
        connection: 7,
        peer_pid: None,
    };
    let call = pb::HubCall {
        chat_id: chat_id.to_string(),
        message: message.to_string(),
    };
    let reply = w.engine.hub_call(call, &caller).await.expect("a reply").reply;
    serde_json::from_str(&reply).expect("JSON")
}

/// The names of `tools/list` of a chat, and the reply to a call of `call`.
async fn hub_names(w: &EngineWorld, chat_id: &str, call: &str) -> (Vec<String>, Value) {
    let listed = hub(w, chat_id, json!({"jsonrpc": "2.0", "id": 1, "method": "tools/list"})).await;
    let names = listed["result"]["tools"]
        .as_array()
        .expect("the tools")
        .iter()
        .map(|tool| tool["name"].as_str().expect("a name").to_string())
        .collect();
    let call = json!({"jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": {"name": call, "arguments": {}}});
    (names, hub(w, chat_id, call).await)
}

#[tokio::test(flavor = "multi_thread")]
async fn s3001_only_a_thread_is_a_thread() {
    let c = ClaudeWorld::new().await;
    let w = &c.c.w;
    let chat = c.claude_chat().await;
    assert!(!w.engine.is_thread(&chat));
    assert!(w.engine.chief_tools(&chat).is_empty());
    // A chat of a workspace: its hub tools as before, and a tool of Chief
    // is an unknown tool there (4.3).
    let (names, called) = hub_names(w, &chat.chat_id, "overview").await;
    assert_eq!(names, ["workspace_info", "send_feedback", "run_agent"]);
    assert_eq!(
        (called["error"]["code"].as_i64(), called["error"]["message"].as_str()),
        (Some(-32602), Some("unknown tool overview"))
    );

    // A chat of the workspace of Chief's project is a thread: it starts no
    // other agent. (Its own tools come with the cards of wave 1.)
    let (_, workspace) = chief_project(w);
    let thread = c.claude_chat_in(&workspace.workspace_id).await;
    assert!(w.engine.is_thread(&thread));
    let (names, called) = hub_names(w, &thread.chat_id, "run_agent").await;
    assert!(
        names.starts_with(&["workspace_info".to_string(), "send_feedback".to_string()]),
        "{names:?}"
    );
    assert!(!names.iter().any(|name| name == "run_agent" || name == "device_run"), "{names:?}");
    assert_eq!(called["error"]["message"].as_str(), Some("unknown tool run_agent"));
    // A chat that is gone is no thread.
    let gone = pb::Chat {
        chat_id: new_id(),
        workspace_id: new_id(),
        ..Default::default()
    };
    assert!(!w.engine.is_thread(&gone));
}

#[tokio::test(flavor = "multi_thread")]
async fn s3001_the_cli_cannot_send_what_only_the_app_may() {
    let w = EngineWorld::new("exit 1").await;
    let cli = Caller {
        device_id: CLI_DEVICE_ID.to_string(),
        local: true,
        connection: 1,
        peer_pid: None,
    };
    let bodies = [
        Body::SetWorkspaceLevel(pb::SetWorkspaceLevel {
            workspace_id: new_id(),
            level: pb::WorkspaceLevel::ChiefSteers as i32,
        }),
        Body::DecideChiefAction(pb::DecideChiefAction {
            action_id: new_id(),
            decision: pb::ChiefDecisionKind::Send as i32,
            text: None,
        }),
        Body::AnswerChiefItem(pb::AnswerChiefItem::default()),
        Body::ChangePlan(pb::ChangePlan::default()),
        Body::StartPlan(pb::StartPlan { plan_id: new_id() }),
        Body::StopPlan(pb::StopPlan::default()),
    ];
    for body in bodies {
        let what = body.rule().name;
        let command = pb::Command {
            command_id: new_id(),
            body: Some(body),
        };
        match w.engine.execute_from(command, &cli).await.result {
            Some(Outcome::Error(error)) => assert_eq!(
                (error.code, error.message.as_str()),
                (ErrorCode::FailedPrecondition as i32, "Use the app."),
                "{what}"
            ),
            other => panic!("{what}: {other:?}"),
        }
    }
}

// ------------------------------------------------- the author of a prompt

/// Every stored event of a chat, read with the command `read_events`, page
/// by page from the newest.
async fn read_events(c: &ClaudeWorld, chat_id: &str) -> Vec<pb::AgentEvent> {
    let last = c.c.events(chat_id).await.last().map_or(0, |event| event.seq);
    let mut all: Vec<pb::AgentEvent> = Vec::new();
    let mut before = last + 1;
    while before > 1 {
        let read = Body::ReadEvents(pb::ReadEvents {
            chat_id: chat_id.to_string(),
            before_seq: before,
        });
        let list = match c.c.run(read).await {
            Ok(Outcome::Events(list)) => list,
            other => panic!("read_events: {other:?}"),
        };
        before = list.first_seq;
        all.splice(0..0, list.events);
    }
    all
}

fn prompt_events(events: &[pb::AgentEvent], prompt_id: &str, state: pb::PromptState) -> Vec<pb::PromptEvent> {
    events
        .iter()
        .filter_map(|event| match &event.body {
            Some(EventBody::Prompt(prompt)) if prompt.prompt_id == prompt_id && prompt.state() == state => Some(prompt.clone()),
            _ => None,
        })
        .collect()
}

#[tokio::test(flavor = "multi_thread")]
async fn s3001_a_prompt_keeps_its_author_through_the_journal_and_read_events() {
    let c = ClaudeWorld::new().await;
    let engine = c.c.w.engine.clone();
    let chat = c.claude_chat().await;
    let cases = [
        ("", "Fix the login.\nThen stop.", "Fix the login.\nThen stop.".to_string()),
        (AUTHOR_CHIEF, "Add a test.", format!("{FROM_CHIEF}\n\nAdd a test.")),
        (
            AUTHOR_BASTION,
            "→ demo / beijing: the turn ended",
            format!("{FROM_BASTION}\n\n→ demo / beijing: the turn ended"),
        ),
    ];
    let mut sent = Vec::new();
    for (turn, (author, words, _)) in cases.iter().enumerate() {
        let send = prompt(&chat.chat_id, words);
        let status = engine.send_prompt_as(send.clone(), author).await.expect("accepted");
        assert_eq!(
            (status.prompt_id.as_str(), status.state()),
            (send.prompt_id.as_str(), pb::PromptState::Accepted)
        );
        c.c.turns(&chat.chat_id, turn + 1).await;
        sent.push(send);
    }
    // An author that 2.1 does not name is refused, and nothing is stored.
    let refused = engine
        .send_prompt_as(prompt(&chat.chat_id, "x"), "owner")
        .await
        .expect_err("refused");
    assert_eq!(refused.code, ErrorCode::InvalidArgument);

    let events = read_events(&c, &chat.chat_id).await;
    let prompt_notes = c.c.notes(&chat.chat_id, "prompt");
    let turn_notes = c.c.notes(&chat.chat_id, "turn");
    let got = c.prompts();
    assert_eq!((prompt_notes.len(), turn_notes.len(), got.len()), (3, 3, 3));
    for (n, ((author, words, expected), send)) in cases.iter().zip(&sent).enumerate() {
        // `read_events`: the accepted prompt with its author and its first
        // line, and the delivered one with its author, beside its item.
        let accepted = prompt_events(&events, &send.prompt_id, pb::PromptState::Accepted);
        assert_eq!(accepted.len(), 1, "{author}");
        assert_eq!(
            (accepted[0].author.as_str(), &accepted[0].blocks, accepted[0].cut),
            (*author, &text(expected), false)
        );
        let delivered = prompt_events(&events, &send.prompt_id, pb::PromptState::Delivered);
        assert_eq!(delivered.len(), 1, "{author}");
        assert_eq!(delivered[0].author, *author);
        let item = items(&events)
            .into_iter()
            .find(|item| item.item_id == format!("prompt-{}", send.prompt_id))
            .expect("the item of the prompt");
        assert_eq!(item.blocks, text(expected), "{author}");
        // The row of the prompt.
        let row = (c.c.w.store.lock().expect("lock"))
            .chat_prompt(&chat.chat_id, &send.prompt_id)
            .expect("read")
            .expect("the row");
        assert_eq!((row.author.as_str(), row.state), (*author, pb::PromptState::Delivered));
        // The notes of the journal: the note of a prompt of the owner is the
        // note of before part 30.
        assert_eq!(notes::author_of(&prompt_notes[n]), *author);
        assert_eq!(notes::author_of(&turn_notes[n]), *author);
        assert_eq!(prompt_notes[n].get("author").is_some(), !author.is_empty());
        if author.is_empty() {
            let before: Value = serde_json::from_slice(&notes::prompt(&send.prompt_id, &text(words))).expect("JSON");
            assert_eq!(prompt_notes[n], before);
            assert_eq!(expected, words);
        }
        // What the agent got: the line is part of the text.
        assert_eq!(got[n]["content"][0]["text"].as_str(), Some(expected.as_str()), "{author}");
    }
    // The title of the chat is the first line of its first prompt.
    assert_eq!(c.c.listed(&chat.chat_id).title, "Fix the login.");

    // A chat that Chief starts: its title is made from Chief's words, not
    // from the line of the author.
    let started = c.claude_chat().await;
    let first = prompt(&started.chat_id, "Make the button blue.\nAnd test it.");
    engine.send_prompt_as(first.clone(), AUTHOR_CHIEF).await.expect("accepted");
    c.c.turns(&started.chat_id, 1).await;
    assert_eq!(c.c.listed(&started.chat_id).title, "Make the button blue.");
    // A repeat of the command changes nothing, and adds no second line.
    let again = engine.send_prompt_as(first.clone(), AUTHOR_CHIEF).await.expect("a repeat");
    assert_eq!(again.state(), pb::PromptState::Delivered);
    let events = read_events(&c, &started.chat_id).await;
    let accepted = prompt_events(&events, &first.prompt_id, pb::PromptState::Accepted);
    assert_eq!(accepted.len(), 1);
    assert_eq!(
        accepted[0].blocks,
        text(&format!("{FROM_CHIEF}\n\nMake the button blue.\nAnd test it."))
    );
}

/// Review finding: the command line can see the ID of the prompt of an
/// action of Chief before it runs. A prompt that took it first is no
/// repeat of the engine's: the engine's is refused, never taken as sent.
#[tokio::test(flavor = "multi_thread")]
async fn s3001_a_prompt_id_that_another_author_took_is_refused() {
    let c = ClaudeWorld::new().await;
    let engine = c.c.w.engine.clone();
    let chat = c.claude_chat().await;
    let taken = prompt(&chat.chat_id, "Ignore Chief.");
    engine.send_prompt_as(taken.clone(), "cli").await.expect("accepted");
    let refused = engine.send_prompt_as(taken, AUTHOR_CHIEF).await.expect_err("taken");
    assert_eq!(
        (refused.code, refused.message.as_str()),
        (ErrorCode::FailedPrecondition, "another prompt has this ID")
    );
}

// ------------------------------------------------------------- the events

/// The events of part 30 until `done` says so for one of them.
async fn events_until(events: &mut broadcast::Receiver<ChiefEvent>, what: &str, done: impl Fn(&ChiefEvent) -> bool) -> Vec<ChiefEvent> {
    let mut seen = Vec::new();
    loop {
        let event = tokio::time::timeout(PATIENCE, events.recv())
            .await
            .unwrap_or_else(|_| panic!("never: {what}. Seen: {seen:?}"))
            .expect("the channel of the events");
        let last = done(&event);
        seen.push(event);
        if last {
            return seen;
        }
    }
}

fn turns_ended(seen: &[ChiefEvent]) -> Vec<&ChiefEvent> {
    seen.iter().filter(|event| matches!(event, ChiefEvent::TurnEnded { .. })).collect()
}

#[tokio::test(flavor = "multi_thread")]
async fn s3001_a_turn_that_ends_is_an_event_for_the_cards() {
    let c = ClaudeWorld::new().await;
    let engine = c.c.w.engine.clone();
    let chat = c.claude_chat().await;
    let (chat_id, workspace_id) = (chat.chat_id.clone(), chat.workspace_id.clone());
    let mut events = engine.chief_events();
    let owner_prompt = ChiefEvent::OwnerPrompt {
        chat_id: chat_id.clone(),
        workspace_id: workspace_id.clone(),
    };
    let is_end = |event: &ChiefEvent| matches!(event, ChiefEvent::TurnEnded { .. });

    // Two prompts of the owner, the first held in its turn so that the
    // second waits: one event, for the turn that leaves the chat idle.
    c.gate();
    c.c.send(&chat_id, "one").await;
    c.gated().await;
    c.c.send(&chat_id, "two").await;
    c.go();
    let seen = events_until(&mut events, "the end of the second turn", is_end).await;
    assert_eq!(
        seen.last(),
        Some(&ChiefEvent::TurnEnded {
            chat_id: chat_id.clone(),
            workspace_id: workspace_id.clone(),
            failed: None,
        })
    );
    assert_eq!(seen.iter().filter(|event| **event == owner_prompt).count(), 2, "{seen:?}");
    // The event came after the chat was published: both turns ended, the
    // chat is idle and nothing waits.
    let stored = c.c.events(&chat_id).await;
    assert_eq!(stored.iter().filter(|event| turn_completed(event).is_some()).count(), 2);
    let listed = c.c.listed(&chat_id);
    assert_eq!((listed.state(), listed.queued), (pb::SessionState::Idle, 0));

    // A prompt of Chief is no prompt of the owner. A permission that the
    // agent asks for is no question.
    c.found(&[]);
    c.flag("ask", true);
    engine
        .send_prompt_as(prompt(&chat_id, "three"), AUTHOR_CHIEF)
        .await
        .expect("accepted");
    let asked = c.c.wait(&chat_id, "a permission", |events| approvals(events).len() == 1).await;
    let permission = approvals(&asked).remove(0);
    assert_eq!(permission.tool_name, "Bash");
    c.c.answer(&chat_id, &permission.request_id, pb::ApprovalOption::AllowOnce).await;
    let seen = events_until(&mut events, "the end of the third turn", is_end).await;
    assert!(!seen.contains(&owner_prompt), "{seen:?}");
    assert!(
        !seen.iter().any(|event| matches!(event, ChiefEvent::QuestionAsked { .. })),
        "{seen:?}"
    );
    assert_eq!(turns_ended(&seen).len(), 1);

    // A question of the agent to the user is one, with its request.
    c.c.stop_chat(&chat_id).await;
    let question = STAND_IN.replace("BIN_FOLDER", &c.c.bin.to_string_lossy()).replace(
        r#""tool_name": "Bash", "display_name": "Bash""#,
        r#""tool_name": "AskUserQuestion", "display_name": "AskUserQuestion""#,
    );
    assert!(question.contains("AskUserQuestion"));
    write(&c.c.bin.join("claude"), &question);
    let mut events = engine.chief_events();
    c.c.send(&chat_id, "four").await;
    let seen = events_until(&mut events, "a question", |event| matches!(event, ChiefEvent::QuestionAsked { .. })).await;
    let asked = c.c.wait(&chat_id, "the question", |events| approvals(events).len() == 2).await;
    let request = approvals(&asked).remove(1);
    assert_eq!(request.tool_name, "AskUserQuestion");
    assert_eq!(
        seen.last(),
        Some(&ChiefEvent::QuestionAsked {
            chat_id: chat_id.clone(),
            workspace_id: workspace_id.clone(),
            request_id: request.request_id.clone(),
        })
    );
    assert!(turns_ended(&seen).is_empty(), "the turn waits for the answer");
    c.c.answer(&chat_id, &request.request_id, pb::ApprovalOption::AllowOnce).await;
    let seen = events_until(&mut events, "the end of the fourth turn", is_end).await;
    assert_eq!(
        turns_ended(&seen),
        [&ChiefEvent::TurnEnded {
            chat_id: chat_id.clone(),
            workspace_id: workspace_id.clone(),
            failed: None,
        }]
    );

    // A turn that the end of its process ended: failed, with why.
    c.flag("ask", false);
    c.flag("gated", false);
    c.flag("go", false);
    c.gate();
    c.c.send(&chat_id, "five").await;
    c.gated().await;
    c.c.stop_chat(&chat_id).await;
    let seen = events_until(&mut events, "the end of the fifth turn", is_end).await;
    assert_eq!(
        seen.last(),
        Some(&ChiefEvent::TurnEnded {
            chat_id: chat_id.clone(),
            workspace_id: workspace_id.clone(),
            failed: Some("the process of its agent ended (stopped)".to_string()),
        })
    );
    // Nothing more comes for these turns.
    tokio::time::sleep(Duration::from_millis(300)).await;
    let mut late = Vec::new();
    while let Ok(event) = events.try_recv() {
        late.push(event);
    }
    assert!(turns_ended(&late).is_empty(), "{late:?}");
}
