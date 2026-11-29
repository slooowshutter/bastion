//! Card E413: the Claude start of part 4 and the restart after a change
//! (CONTRACTS-4.md 5.4, 10.3, 10.5, 10.6, 12.3; CONTRACTS-3.md 6.2 as 22.5
//! changes it), through `Upper::execute_from` of a real engine whose
//! `claude` is the replay stand-in that writes its arguments.

mod common;
mod support;

use std::time::{Duration, Instant};

use bastion_core::limits::{HUB_CALL_MAX, SUBAGENT_PROMPT_MAX_BYTES, SUBAGENTS_ARG_MAX_BYTES, SUBAGENTS_MAX};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::agent_event::Body as EventBody;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::{SessionState, ToolOrigin, ToolScope, ToolState};
use serde_json::{Value, json};
use support::{P4World, PATIENCE, REPLAY};

/// The notice of 10.6.
const CHANGED: &str = "The tools changed. They count from the next prompt.";
/// The notice of 12.3.
const TOO_LARGE: &str = "The sub-agents are too large for one command line. They are off in this chat.";

/// The `tools` of the `init` frame of the D1 fixture `text`.
fn text_tools() -> Vec<String> {
    let path = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/fixtures/claude-stream/text.frames.jsonl");
    let frames = std::fs::read_to_string(path).expect("the fixture");
    for line in frames.lines().filter(|line| !line.trim().is_empty()) {
        let entry: Value = serde_json::from_str(line).expect("JSON");
        let frame = &entry["json"];
        if frame["type"] == "system" && frame["subtype"] == "init" {
            return frame["tools"]
                .as_array()
                .expect("a list")
                .iter()
                .map(|name| name.as_str().expect("text").to_string())
                .collect();
        }
    }
    panic!("no init frame in the fixture")
}

/// The arguments of one start of `claude`.
fn argv(start: &Value) -> Vec<String> {
    let mut argv: Vec<String> = start["argv"]
        .as_array()
        .expect("a list")
        .iter()
        .map(|arg| arg.as_str().expect("text").to_string())
        .collect();
    // CONTRACTS-12.md section 3 (tests `e1201_`): the debug flags of each
    // process, with a new file each time, come before `--resume`.
    if let Some(at) = argv.iter().position(|arg| arg == "--debug=hooks,mcp,startup") {
        argv.drain(at..at + 3);
    }
    // CONTRACTS-12.md 9.6 (tests `e1203_`): the approval mode right after
    // `--permission-prompt-tool stdio`, in every mode since card E1203c.
    if argv.get(8).is_some_and(|arg| arg == "--permission-mode") {
        argv.drain(8..10);
    }
    argv
}

/// The names of `--disallowedTools`, sorted: 10.5 joins them with ",".
fn names(joined: &str) -> Vec<String> {
    let mut names: Vec<String> = joined.split(',').map(str::to_string).collect();
    names.sort();
    names
}

/// Waits until the stored events of a chat pass `done`, and gives them.
async fn wait_events(w: &P4World, chat_id: &str, what: &str, done: impl Fn(&[pb::AgentEvent]) -> bool) -> Vec<pb::AgentEvent> {
    let deadline = Instant::now() + PATIENCE;
    loop {
        let events = tokio::time::timeout(PATIENCE, w.events(chat_id))
            .await
            .expect("the events of the chat");
        if done(&events) {
            return events;
        }
        assert!(Instant::now() < deadline, "never {what}: {events:?}");
        tokio::time::sleep(Duration::from_millis(30)).await;
    }
}

fn completed(events: &[pb::AgentEvent]) -> usize {
    events
        .iter()
        .filter(|event| matches!(event.body, Some(EventBody::TurnCompleted(_))))
        .count()
}

/// The reasons of the `session_exited` events.
fn exits(events: &[pb::AgentEvent]) -> Vec<String> {
    events
        .iter()
        .filter_map(|event| match &event.body {
            Some(EventBody::SessionExited(exited)) => Some(exited.reason.clone()),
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

/// Waits for `count` ended turns of the chat, then for its state `IDLE`.
async fn turns(w: &P4World, chat_id: &str, count: usize) -> Vec<pb::AgentEvent> {
    let events = wait_events(w, chat_id, &format!("{count} turns"), |events| completed(events) >= count).await;
    w.wait_state(chat_id, SessionState::Idle).await;
    events
}

/// Waits until the process of the chat was stopped (10.6: reason `stopped`)
/// `count` times in all, and the chat has no process.
async fn stopped(w: &P4World, chat_id: &str, count: usize) -> Vec<pb::AgentEvent> {
    let events = wait_events(w, chat_id, "a stop of the process", |events| {
        exits(events).iter().filter(|reason| *reason == "stopped").count() >= count
    })
    .await;
    w.wait_state(chat_id, SessionState::Exited).await;
    events
}

fn subagent(organization_id: &str, name: &str, family: &str) -> pb::SubAgent {
    pb::SubAgent {
        subagent_id: new_id(),
        organization_id: organization_id.to_string(),
        name: name.to_string(),
        family: family.to_string(),
        description: format!("The agent {name}"),
        prompt: format!("You are {name}."),
        model: String::new(),
        tools: Vec::new(),
        updated_ms: 0,
    }
}

async fn upsert(w: &P4World, subagent: &pb::SubAgent) {
    let body = Body::UpsertSubagent(pb::UpsertSubAgent {
        subagent: Some(subagent.clone()),
    });
    match w.run(body).await {
        Ok(Outcome::Subagent(_)) => {}
        other => panic!("upsert_subagent {}: {other:?}", subagent.name),
    }
}

async fn list(w: &P4World, chat_id: &str) -> pb::ChatTools {
    let body = Body::ListChatTools(pb::ListChatTools {
        chat_id: chat_id.to_string(),
    });
    match w.run(body).await {
        Ok(Outcome::ChatTools(tools)) => tools,
        other => panic!("list_chat_tools: {other:?}"),
    }
}

/// The rows of built-in tools of a list, as (name, state, scope).
fn builtins(tools: &pb::ChatTools) -> Vec<(String, ToolState, ToolScope)> {
    tools
        .tools
        .iter()
        .filter(|entry| entry.origin() == ToolOrigin::BuiltIn)
        .map(|entry| (entry.name.clone(), entry.state(), entry.scope()))
        .collect()
}

async fn other_organization(w: &P4World) -> String {
    let organization_id = new_id();
    let create = Body::CreateOrganization(pb::CreateOrganization {
        organization_id: organization_id.clone(),
        name: "Work".to_string(),
    });
    match w.run(create).await {
        Ok(Outcome::Organization(_)) => organization_id,
        other => panic!("create_organization: {other:?}"),
    }
}

// ------------------------------------------------------------ the flags

#[tokio::test(flavor = "multi_thread")]
async fn e413_allowed_tools_is_the_server() {
    let w = P4World::new().await;
    w.ask_mode("claude").await;
    let organization = w.organization();
    let workspace = w.workspace("alpha").await;
    let ws = workspace.workspace_id.as_str();
    let chat = w.chat(ws).await;
    // A tool that was off and is back to the default: no tool is off.
    w.set_tool(&organization, ws, "builtin:claude:WebSearch", ToolState::Off).await;
    w.set_tool(&organization, ws, "builtin:claude:WebSearch", ToolState::Inherit).await;

    w.send(&chat.chat_id, "Say ready").await;
    turns(&w, &chat.chat_id, 1).await;
    let starts = w.starts();
    assert_eq!(starts.len(), 1);
    let args = argv(&starts[0]);
    // 5.4: the whole hub; no tool off and no sub-agent: the 14 arguments of e37.
    assert_eq!(args.len(), 14, "{args:?}");
    assert_eq!(args[10], "--mcp-config");
    assert_eq!(args[12..14], ["--allowedTools", "mcp__bastion"]);
    assert!(!args.iter().any(|arg| arg == "--disallowedTools" || arg == "--agents"), "{args:?}");
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e413_off_builtin_is_disallowed_at_next_start() {
    let w = P4World::new().await;
    w.ask_mode("claude").await;
    let organization = w.organization();
    let workspace = w.workspace("alpha").await;
    let ws = workspace.workspace_id.as_str();
    let chat = w.chat(ws).await;
    // Off for the workspace, off for the organization; a tool of another
    // family and a hub tool do not go on the command line.
    w.set_tool(&organization, ws, "builtin:claude:WebSearch", ToolState::Off).await;
    w.set_tool(&organization, "", "builtin:claude:Bash", ToolState::Off).await;
    w.set_tool(&organization, ws, "builtin:opencode:websearch", ToolState::Off).await;
    w.set_tool(&organization, ws, "hub:run_agent", ToolState::Off).await;

    w.send(&chat.chat_id, "first").await;
    turns(&w, &chat.chat_id, 1).await;
    let first = argv(&w.starts()[0]);
    assert_eq!(first.len(), 16, "{first:?}");
    assert_eq!(first[12..15], ["--allowedTools", "mcp__bastion", "--disallowedTools"]);
    assert_eq!(names(&first[15]), ["Bash", "WebSearch"]);

    // One more tool off: the next start has it, before `--resume` (22.5, row 6.2).
    let session = w.read_chat(&chat.chat_id).await.native_session_id;
    assert!(!session.is_empty());
    w.set_tool(&organization, ws, "builtin:claude:Read", ToolState::Off).await;
    stopped(&w, &chat.chat_id, 1).await;
    w.send(&chat.chat_id, "second").await;
    turns(&w, &chat.chat_id, 2).await;
    let starts = w.starts();
    assert_eq!(starts.len(), 2);
    let second = argv(&starts[1]);
    assert_eq!(second.len(), 18, "{second:?}");
    assert_eq!(second[12..15], ["--allowedTools", "mcp__bastion", "--disallowedTools"]);
    assert_eq!(names(&second[15]), ["Bash", "Read", "WebSearch"]);
    assert_eq!(second[16..18], ["--resume".to_string(), session]);
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e413_agents_flag_holds_the_subagents() {
    let w = P4World::new().await;
    w.ask_mode("claude").await;
    let organization = w.organization();
    let workspace = w.workspace("alpha").await;
    let ws = workspace.workspace_id.as_str();
    let chat = w.chat(ws).await;

    let mut reviewer = subagent(&organization, "reviewer", "claude");
    reviewer.description = "Reviews code.\nIt only reads.".to_string();
    reviewer.prompt = "You are a code reviewer. Say \"done\" at the end.".to_string();
    reviewer.model = "haiku".to_string();
    reviewer.tools = vec!["Read".to_string(), "Grep".to_string()];
    upsert(&w, &reviewer).await;
    let quick = subagent(&organization, "quick", "claude");
    upsert(&w, &quick).await;
    // Not for this chat: another family, another organization.
    let mut helper = subagent(&organization, "helper", "opencode");
    helper.model = "deepseek/deepseek-chat".to_string();
    upsert(&w, &helper).await;
    let work = other_organization(&w).await;
    upsert(&w, &subagent(&work, "stranger", "claude")).await;
    w.set_tool(&organization, ws, "builtin:claude:WebSearch", ToolState::Off).await;

    w.send(&chat.chat_id, "go").await;
    turns(&w, &chat.chat_id, 1).await;
    let args = argv(&w.starts()[0]);
    // The order of 22.5 (row 6.2): allowed, disallowed, then the sub-agents.
    assert_eq!(args.len(), 18, "{args:?}");
    assert_eq!(
        args[12..17],
        ["--allowedTools", "mcp__bastion", "--disallowedTools", "WebSearch", "--agents"]
    );
    assert!(!args[17].contains('\n'), "one line: {}", args[17]);
    let agents: Value = serde_json::from_str(&args[17]).expect("the JSON of --agents");
    // 12.3: `model` and `tools` are left out when empty.
    assert_eq!(
        agents,
        json!({
            "reviewer": {
                "description": reviewer.description,
                "prompt": reviewer.prompt,
                "model": "haiku",
                "tools": ["Read", "Grep"],
            },
            "quick": {
                "description": quick.description,
                "prompt": quick.prompt,
            },
        })
    );
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e413_agents_too_large_gives_a_notice() {
    let w = P4World::new().await;
    w.ask_mode("claude").await;
    let organization = w.organization();
    let workspace = w.workspace("alpha").await;
    let chat = w.chat(&workspace.workspace_id).await;
    // Each prompt at its limit, of characters that JSON escapes: the JSON
    // of `--agents` passes `SUBAGENTS_ARG_MAX_BYTES`.
    for n in 0..SUBAGENTS_MAX {
        let mut s = subagent(&organization, &format!("agent{n}"), "claude");
        s.prompt = "\"".repeat(SUBAGENT_PROMPT_MAX_BYTES);
        upsert(&w, &s).await;
    }
    const { assert!(SUBAGENTS_MAX * 2 * SUBAGENT_PROMPT_MAX_BYTES > SUBAGENTS_ARG_MAX_BYTES) };

    w.send(&chat.chat_id, "go").await;
    let events = turns(&w, &chat.chat_id, 1).await;
    let args = argv(&w.starts()[0]);
    assert_eq!(args.len(), 14, "no --agents: {args:?}");
    assert!(!args.iter().any(|arg| arg == "--agents"));
    assert_eq!(notices(&events, pb::NoticeLevel::Warning), [TOO_LARGE]);
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e413_tool_timeout_in_the_environment() {
    let w = P4World::new().await;
    let organization = w.organization();
    let workspace = w.workspace("alpha").await;
    let chat = w.chat(&workspace.workspace_id).await;
    // A `claude` that writes its environment, then replays the fixture. A
    // limit probe (`-p`) is not a start of the chat.
    let env_file = w.top.join("env.txt");
    w.claude(&format!(
        "#!/bin/sh\ncase \" $* \" in *\" -p \"*) ;; *) env > '{env}' ;; esac\n\
         BASTION_FAKE_ARGV='{top}/argv.jsonl' exec python3 '{REPLAY}' --fixture text \"$@\"\n",
        env = env_file.display(),
        top = w.top.display(),
    ));
    w.set_tool(&organization, "", "builtin:claude:WebSearch", ToolState::Off).await;

    w.send(&chat.chat_id, "go").await;
    turns(&w, &chat.chat_id, 1).await;
    let env = std::fs::read_to_string(&env_file).expect("the environment of the process");
    let values: Vec<&str> = env.lines().filter_map(|line| line.strip_prefix("MCP_TOOL_TIMEOUT=")).collect();
    // 5.4 and 16: the derived limit `HUB_CALL_MAX`, in milliseconds.
    let expected = HUB_CALL_MAX.as_millis().to_string();
    assert_eq!(values, [expected.as_str()]);
    w.stop().await;
}

// ------------------------------------------------------------ the restart

#[tokio::test(flavor = "multi_thread")]
async fn e413_idle_process_stops_after_a_change() {
    let w = P4World::new().await;
    w.ask_mode("claude").await;
    let organization = w.organization();
    let workspace = w.workspace("alpha").await;
    let ws = workspace.workspace_id.as_str();
    let chat = w.chat(ws).await;
    w.set_tool(&organization, ws, "hub:run_agent", ToolState::Always).await;
    w.send(&chat.chat_id, "first").await;
    turns(&w, &chat.chat_id, 1).await;
    assert_eq!(w.starts().len(), 1);

    // 10.6: an idle process whose digest changed stops at once.
    w.set_tool(&organization, ws, "builtin:claude:WebSearch", ToolState::Off).await;
    let events = stopped(&w, &chat.chat_id, 1).await;
    assert_eq!(notices(&events, pb::NoticeLevel::Info), [CHANGED]);
    assert_eq!(w.starts().len(), 1, "no start before the next prompt");

    let session = w.read_chat(&chat.chat_id).await.native_session_id;
    w.send(&chat.chat_id, "second").await;
    turns(&w, &chat.chat_id, 2).await;
    let starts = w.starts();
    assert_eq!(starts.len(), 2);
    let second = argv(&starts[1]);
    assert_eq!(second[14..16], ["--disallowedTools", "WebSearch"]);
    assert_eq!(second[16..18], ["--resume".to_string(), session]);
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e413_running_turn_stops_at_its_end() {
    let w = P4World::new().await;
    w.ask_mode("claude").await;
    let organization = w.organization();
    let workspace = w.workspace("alpha").await;
    let ws = workspace.workspace_id.as_str();
    let chat = w.chat(ws).await;
    w.set_tool(&organization, ws, "hub:run_agent", ToolState::Always).await;
    // A turn that waits for the owner's answer: it runs while the tools change.
    w.replay("allow", "");
    w.send(&chat.chat_id, "Write the file").await;
    let events = wait_events(&w, &chat.chat_id, "an approval request", |events| {
        events
            .iter()
            .any(|event| matches!(event.body, Some(EventBody::ApprovalRequested(_))))
    })
    .await;
    let request_id = events
        .iter()
        .find_map(|event| match &event.body {
            Some(EventBody::ApprovalRequested(requested)) => Some(requested.request_id.clone()),
            _ => None,
        })
        .expect("the request");
    let next = w.send(&chat.chat_id, "next").await;

    w.set_tool(&organization, ws, "builtin:claude:WebSearch", ToolState::Off).await;
    // The turn goes on: the process is not stopped in it.
    let now = w.read_chat(&chat.chat_id).await;
    assert_eq!(now.state, SessionState::RequiresAction as i32);
    assert!(exits(&w.events(&chat.chat_id).await).is_empty());

    // The next process replays the fixture with no question.
    w.replay("text", "");
    let answer = Body::AnswerApproval(pb::AnswerApproval {
        chat_id: chat.chat_id.clone(),
        request_id,
        decision: pb::ApprovalOption::AllowOnce as i32,
        message: String::new(),
        choice_id: String::new(),
    });
    assert!(matches!(w.run(answer).await, Ok(Outcome::Done(_))));
    let events = turns(&w, &chat.chat_id, 2).await;

    // The stop is at the end of the first turn, before the queued prompt.
    let place = |found: &dyn Fn(&EventBody) -> bool| {
        events
            .iter()
            .position(|event| event.body.as_ref().is_some_and(found))
            .expect("the event")
    };
    let first_end = place(&|body| matches!(body, EventBody::TurnCompleted(_)));
    let stop = place(&|body| matches!(body, EventBody::SessionExited(exited) if exited.reason == "stopped"));
    let next_turn = place(&|body| matches!(body, EventBody::TurnStarted(started) if started.prompt_id == next));
    assert!(first_end < stop && stop < next_turn, "{first_end} {stop} {next_turn}");
    assert_eq!(notices(&events, pb::NoticeLevel::Info), [CHANGED]);
    let starts = w.starts();
    assert_eq!(starts.len(), 2);
    let second = argv(&starts[1]);
    assert_eq!(second[14..16], ["--disallowedTools", "WebSearch"]);
    assert_eq!(second[16], "--resume");
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e413_hub_tool_turned_on_restarts() {
    let w = P4World::new().await;
    let organization = w.organization();
    let workspace = w.workspace("alpha").await;
    let chat = w.chat(&workspace.workspace_id).await;
    w.set_tool(&organization, "", "hub:run_agent", ToolState::Off).await;
    w.send(&chat.chat_id, "first").await;
    turns(&w, &chat.chat_id, 1).await;
    let first = argv(&w.starts()[0]);

    // The command line stays the same; the offered hub names change (10.6, W23).
    w.set_tool(&organization, "", "hub:run_agent", ToolState::Inherit).await;
    let events = stopped(&w, &chat.chat_id, 1).await;
    assert_eq!(notices(&events, pb::NoticeLevel::Info), [CHANGED]);

    let session = w.read_chat(&chat.chat_id).await.native_session_id;
    w.send(&chat.chat_id, "second").await;
    turns(&w, &chat.chat_id, 2).await;
    let starts = w.starts();
    assert_eq!(starts.len(), 2);
    let mut expected = first;
    expected.extend(["--resume".to_string(), session]);
    assert_eq!(argv(&starts[1]), expected);
    w.stop().await;
}

/// Finding 7 of the second check: the connection of a server is not in
/// the digest, so a server that becomes `READY` with the list it had needs
/// no restart, and a process that started meanwhile had its tools.
#[tokio::test(flavor = "multi_thread")]
async fn e413_server_ready_later_needs_no_restart() {
    let w = P4World::new().await;
    let made = w.upsert_server(P4World::echo_server("echo", &[], &["--start-delay", "2"])).await;
    w.wait_server(&made.server_id, pb::McpServerState::Ready).await;
    let workspace = w.workspace("alpha").await;
    let chat = w.chat(&workspace.workspace_id).await;
    // The server connects again, slowly (as `npx` at its first start), and a prompt comes meanwhile.
    let reconnect = Body::ReconnectMcpServer(pb::ReconnectMcpServer {
        server_id: made.server_id.clone(),
    });
    match w.run(reconnect).await {
        Ok(Outcome::McpServer(server)) => assert_eq!(server.state, pb::McpServerState::Connecting as i32),
        other => panic!("reconnect_mcp_server: {other:?}"),
    }
    // The hub offers the known tools of a server that is not connected (10.4 rule 3).
    let listed = w
        .hub(&support::mcp(), &chat.chat_id, &support::tools_list(json!(1)))
        .await
        .expect("a reply");
    let names: Vec<&str> = listed["result"]["tools"]
        .as_array()
        .expect("a list of tools")
        .iter()
        .filter_map(|tool| tool["name"].as_str())
        .collect();
    assert!(names.contains(&"echo__echo"), "{names:?}");
    w.send(&chat.chat_id, "first").await;
    turns(&w, &chat.chat_id, 1).await;
    // READY with the same list: no `tools_changed`, so no restart.
    w.wait_server(&made.server_id, pb::McpServerState::Ready).await;
    w.send(&chat.chat_id, "second").await;
    let events = turns(&w, &chat.chat_id, 2).await;
    assert_eq!(w.starts().len(), 1, "the same process for both turns");
    assert!(exits(&events).is_empty(), "{:?}", exits(&events));
    assert!(notices(&events, pb::NoticeLevel::Info).is_empty());
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e413_unchanged_digest_keeps_the_process() {
    let w = P4World::new().await;
    let organization = w.organization();
    let workspace = w.workspace("alpha").await;
    let ws = workspace.workspace_id.as_str();
    let other = w.workspace("beta").await;
    let chat = w.chat(ws).await;
    w.set_tool(&organization, ws, "builtin:claude:WebSearch", ToolState::Off).await;
    w.send(&chat.chat_id, "first").await;
    turns(&w, &chat.chat_id, 1).await;
    assert_eq!(w.starts().len(), 1);

    // Changes that put nothing new on the command line, in the environment,
    // or in the offered hub names of this chat.
    w.set_tool(&organization, ws, "builtin:claude:WebSearch", ToolState::Off).await;
    w.set_tool(&organization, ws, "builtin:opencode:websearch", ToolState::Off).await;
    w.set_tool(&organization, ws, "hub:run_agent", ToolState::Always).await;
    w.set_tool(&organization, &other.workspace_id, "builtin:claude:Bash", ToolState::Off)
        .await;
    upsert(&w, &subagent(&organization, "helper", "opencode")).await;
    let work = other_organization(&w).await;
    upsert(&w, &subagent(&work, "stranger", "claude")).await;

    w.send(&chat.chat_id, "second").await;
    let events = turns(&w, &chat.chat_id, 2).await;
    assert_eq!(w.starts().len(), 1, "the same process for both turns");
    assert!(exits(&events).is_empty(), "{:?}", exits(&events));
    assert!(notices(&events, pb::NoticeLevel::Info).is_empty());
    w.stop().await;
}

// ------------------------------------------------------------ the built-in list

#[tokio::test(flavor = "multi_thread")]
async fn e413_agent_tools_written_on_a_new_list() {
    let mut w = P4World::new().await;
    // An old row; the engine that starts on this store reads it.
    w.stored(|s| s.set_agent_tools("claude", &["Old".to_string()], 1));
    w.restart().await;
    let workspace = w.workspace("alpha").await;
    let never = w.chat(&workspace.workspace_id).await;
    let tools = list(&w, &never.chat_id).await;
    assert!(tools.builtin_known);
    assert_eq!(builtins(&tools), [("Old".to_string(), ToolState::On, ToolScope::Default)]);

    // A `session_started` with another list replaces the row (4.2 rule 4).
    let chat = w.chat(&workspace.workspace_id).await;
    w.send(&chat.chat_id, "go").await;
    turns(&w, &chat.chat_id, 1).await;
    let reported = text_tools();
    assert_eq!(w.stored(|s| s.agent_tools("claude")), Some(reported.clone()));
    // A chat that never started lists the new row (10.3).
    let tools = list(&w, &never.chat_id).await;
    assert_eq!(builtins(&tools).into_iter().map(|(name, _, _)| name).collect::<Vec<_>>(), reported);
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e413_builtins_of_the_chat_in_memory() {
    let w = P4World::new().await;
    let organization = w.organization();
    let workspace = w.workspace("alpha").await;
    let ws = workspace.workspace_id.as_str();
    let chat = w.chat(ws).await;
    // Before its first start the chat has no list.
    assert!(!list(&w, &chat.chat_id).await.builtin_known);

    w.send(&chat.chat_id, "go").await;
    turns(&w, &chat.chat_id, 1).await;
    let reported = text_tools();
    let tools = list(&w, &chat.chat_id).await;
    assert!(tools.builtin_known);
    assert_eq!(
        builtins(&tools),
        reported
            .iter()
            .map(|name| (name.clone(), ToolState::On, ToolScope::Default))
            .collect::<Vec<_>>()
    );

    // 10.3: an off tool of the list stays in its place; an off tool that
    // the agent did not report is added at the end.
    w.set_tool(&organization, ws, "builtin:claude:WebSearch", ToolState::Off).await;
    w.set_tool(&organization, ws, "builtin:claude:Gone", ToolState::Off).await;
    let tools = list(&w, &chat.chat_id).await;
    let mut expected: Vec<(String, ToolState, ToolScope)> = reported
        .iter()
        .map(|name| match name.as_str() {
            "WebSearch" => (name.clone(), ToolState::Off, ToolScope::Workspace),
            _ => (name.clone(), ToolState::On, ToolScope::Default),
        })
        .collect();
    expected.push(("Gone".to_string(), ToolState::Off, ToolScope::Workspace));
    assert_eq!(builtins(&tools), expected);
    w.stop().await;
}
