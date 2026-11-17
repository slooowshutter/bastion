//! Card E412: `list_chat_tools`, `set_tool_state` and the three sub-agent
//! commands (CONTRACTS-4.md sections 2, 4.2 rule 8, 10.1, 10.2, 10.4, 12.1,
//! 12.2), through `Upper::execute_from` of a real engine.

mod common;
mod support;

use std::time::Instant;

use pitwall_core::limits::{
    SUBAGENT_DESCRIPTION_MAX_BYTES, SUBAGENT_MODEL_MAX_BYTES, SUBAGENT_NAME_MAX, SUBAGENT_PROMPT_MAX_BYTES, SUBAGENT_TOOLS_MAX,
    SUBAGENTS_MAX, TOOL_KEY_MAX_BYTES,
};
use pitwall_protocol::ids::new_id;
use pitwall_protocol::pb;
use pitwall_protocol::pb::command::Body;
use pitwall_protocol::pb::command_result::Result as Outcome;
use pitwall_protocol::pb::host_event::Event as HostEvent;
use pitwall_protocol::pb::{ErrorCode, ToolOrigin, ToolScope, ToolState};
use pitwall_term::registry::HostSubscription;
use serde_json::Value;
use support::{P4World, PATIENCE, app};

/// The `tools` of the `init` frame of `tests/fixtures/p4/init-agent-mcp.json`,
/// as the `agent_tools` row keeps them: without the names of the hub
/// (CONTRACTS-4.md 10.3).
fn reported_tools() -> Vec<String> {
    let path = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/fixtures/p4/init-agent-mcp.json");
    let frame: Value = serde_json::from_str(&std::fs::read_to_string(path).expect("the fixture")).expect("JSON");
    frame["tools"]
        .as_array()
        .expect("a list")
        .iter()
        .map(|name| name.as_str().expect("text").to_string())
        .filter(|name| !name.starts_with("mcp__pitwall__"))
        .collect()
}

fn set_body(organization_id: &str, workspace_id: &str, key: &str, state: ToolState) -> Body {
    Body::SetToolState(pb::SetToolState {
        organization_id: organization_id.to_string(),
        workspace_id: workspace_id.to_string(),
        key: key.to_string(),
        state: state as i32,
    })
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

fn row<'a>(tools: &'a pb::ChatTools, key: &str) -> &'a pb::ToolEntry {
    tools
        .tools
        .iter()
        .find(|entry| entry.key == key)
        .unwrap_or_else(|| panic!("no row {key} in {tools:?}"))
}

/// The state and the scope of one row of the list of a chat.
async fn state_of(w: &P4World, chat_id: &str, key: &str) -> (ToolState, ToolScope) {
    let tools = list(w, chat_id).await;
    let entry = row(&tools, key);
    (entry.state(), entry.scope())
}

/// The rows of `tool_state` with this key, as (organization, workspace, state).
fn stored_states(w: &P4World, key: &str) -> Vec<(String, String, String)> {
    w.stored(|s| s.tool_states())
        .into_iter()
        .filter(|row| row.key == key)
        .map(|row| (row.organization_id, row.workspace_id, row.state))
        .collect()
}

/// A second organization, "Work".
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

/// A sub-agent that passes every check of 12.1.
fn subagent(organization_id: &str, name: &str, family: &str) -> pb::SubAgent {
    pb::SubAgent {
        subagent_id: new_id(),
        organization_id: organization_id.to_string(),
        name: name.to_string(),
        family: family.to_string(),
        description: "Reviews code".to_string(),
        prompt: "You are a code reviewer.".to_string(),
        model: String::new(),
        tools: Vec::new(),
        updated_ms: 0,
    }
}

fn upsert_body(subagent: &pb::SubAgent) -> Body {
    Body::UpsertSubagent(pb::UpsertSubAgent {
        subagent: Some(subagent.clone()),
    })
}

async fn upserted(w: &P4World, subagent: &pb::SubAgent) -> pb::SubAgent {
    match w.run(upsert_body(subagent)).await {
        Ok(Outcome::Subagent(made)) => made,
        other => panic!("upsert_subagent {}: {other:?}", subagent.name),
    }
}

async fn read(w: &P4World, subagent_id: &str) -> Result<Outcome, pb::Error> {
    w.run(Body::ReadSubagent(pb::ReadSubAgent {
        subagent_id: subagent_id.to_string(),
    }))
    .await
}

/// Each sub-agent is refused with `code`, and is not stored.
async fn all_refused(w: &P4World, cases: Vec<(&str, pb::SubAgent)>, code: ErrorCode) {
    for (case, subagent) in cases {
        let error = w.refused(&app(), upsert_body(&subagent)).await;
        assert_eq!(error.code(), code, "{case}: {error:?}");
    }
}

/// The next event of the `host` stream that `pick` takes.
async fn next_host<T>(host: &mut HostSubscription, what: &str, pick: impl Fn(HostEvent) -> Option<T>) -> T {
    let deadline = Instant::now() + PATIENCE;
    loop {
        let left = deadline.saturating_duration_since(Instant::now());
        match tokio::time::timeout(left, host.events.recv()).await {
            Ok(Ok((_, event))) => {
                if let Some(found) = pick(event) {
                    return found;
                }
            }
            Ok(Err(error)) => panic!("the host stream ended: {error}"),
            Err(_) => panic!("no {what} on the host stream"),
        }
    }
}

fn tools_changed(event: HostEvent) -> Option<(String, String)> {
    match event {
        HostEvent::ToolsChanged(changed) => Some((changed.organization_id, changed.workspace_id)),
        _ => None,
    }
}

// ------------------------------------------------------------ the list

#[tokio::test(flavor = "multi_thread")]
async fn e412_list_for_a_claude_chat() {
    let mut w = P4World::new().await;
    // The `agent_tools` row of `claude`, as a `session_started` wrote it;
    // the engine that starts on this store reads it (4.2 rule 8).
    let reported = reported_tools();
    w.stored(|s| s.set_agent_tools("claude", &reported, 1));
    w.restart().await;
    let workspace = w.workspace("alpha").await;
    let chat = w.chat(&workspace.workspace_id).await;

    let tools = list(&w, &chat.chat_id).await;
    assert_eq!(tools.chat_id, chat.chat_id);
    assert!(tools.builtin_known);
    assert!(!tools.cut);
    // 10.4 rule 1: built-in tools in the order of the list, the agent MCP
    // tools, then the engine tools; no `device_run` with no device.
    let (builtins, agent_mcp): (Vec<String>, Vec<String>) = reported.iter().cloned().partition(|name| !name.starts_with("mcp__"));
    assert_eq!(agent_mcp, ["mcp__github__create_issue"]);
    let mut keys: Vec<String> = builtins.iter().map(|name| format!("builtin:claude:{name}")).collect();
    keys.push("builtin:claude:mcp__github__create_issue".to_string());
    keys.extend(["hub:workspace_info".to_string(), "hub:run_agent".to_string()]);
    assert_eq!(tools.tools.iter().map(|entry| entry.key.clone()).collect::<Vec<_>>(), keys);

    for (entry, name) in tools.tools.iter().zip(&builtins) {
        assert_eq!(entry.name, *name);
        assert_eq!(entry.origin(), ToolOrigin::BuiltIn, "{name}");
        assert_eq!((entry.server.as_str(), entry.description.as_str()), ("", ""), "{name}");
        assert_eq!((entry.state(), entry.scope()), (ToolState::On, ToolScope::Default), "{name}");
        assert!(
            !entry.locked && !entry.asks && entry.offered && entry.next_prompt,
            "{name}: {entry:?}"
        );
    }
    let github = row(&tools, "builtin:claude:mcp__github__create_issue");
    assert_eq!(
        (github.name.as_str(), github.origin(), github.server.as_str()),
        ("mcp__github__create_issue", ToolOrigin::AgentMcp, "github")
    );
    assert!(github.next_prompt);

    let info = row(&tools, "hub:workspace_info");
    assert_eq!(
        (info.name.as_str(), info.origin(), info.server.as_str()),
        ("mcp__pitwall__workspace_info", ToolOrigin::Engine, "")
    );
    assert_eq!((info.state(), info.scope()), (ToolState::On, ToolScope::Default));
    assert!(info.locked && !info.asks && info.offered && info.next_prompt, "{info:?}");

    let run_agent = row(&tools, "hub:run_agent");
    assert_eq!(
        (run_agent.name.as_str(), run_agent.origin()),
        ("mcp__pitwall__run_agent", ToolOrigin::Engine)
    );
    assert!(!run_agent.locked && run_agent.asks && run_agent.next_prompt, "{run_agent:?}");
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e412_list_before_any_report() {
    let w = P4World::new().await;
    let workspace = w.workspace("alpha").await;
    let chat = w.chat(&workspace.workspace_id).await;

    // No `session_started` and no `agent_tools` row: the built-in tools are not known.
    let tools = list(&w, &chat.chat_id).await;
    assert_eq!(tools.chat_id, chat.chat_id);
    assert!(!tools.builtin_known);
    assert!(
        tools.tools.iter().all(|entry| entry.origin() == ToolOrigin::Engine),
        "only the engine tools: {tools:?}"
    );
    assert_eq!(
        tools.tools.iter().map(|entry| entry.key.as_str()).collect::<Vec<_>>(),
        ["hub:workspace_info", "hub:run_agent"]
    );

    let error = w
        .refused(&app(), Body::ListChatTools(pb::ListChatTools { chat_id: new_id() }))
        .await;
    assert_eq!(error.code(), ErrorCode::NotFound);
    w.stop().await;
}

// ------------------------------------------------------------ set_tool_state

#[tokio::test(flavor = "multi_thread")]
async fn e412_set_writes_the_workspace_row() {
    let w = P4World::new().await;
    let organization = w.organization();
    let workspace = w.workspace("alpha").await;
    let chat = w.chat(&workspace.workspace_id).await;
    let ws = workspace.workspace_id.as_str();

    // The organization says "always"; the workspace says "off", and wins (10.2 rule 1).
    w.set_tool(&organization, "", "hub:run_agent", ToolState::Always).await;
    assert_eq!(
        stored_states(&w, "hub:run_agent"),
        [(organization.clone(), String::new(), "always".to_string())]
    );
    assert_eq!(
        state_of(&w, &chat.chat_id, "hub:run_agent").await,
        (ToolState::Always, ToolScope::Organization)
    );

    w.set_tool(&organization, ws, "hub:run_agent", ToolState::Off).await;
    let mut rows = stored_states(&w, "hub:run_agent");
    rows.sort();
    assert_eq!(
        rows,
        [
            (organization.clone(), String::new(), "always".to_string()),
            (organization.clone(), ws.to_string(), "off".to_string()),
        ]
    );
    let tools = list(&w, &chat.chat_id).await;
    let entry = row(&tools, "hub:run_agent");
    assert_eq!((entry.state(), entry.scope()), (ToolState::Off, ToolScope::Workspace));
    // An off hub row does not ask, and counts at once (10.4 rule 2).
    assert!(!entry.asks && !entry.next_prompt, "{entry:?}");

    // The same again changes nothing.
    w.set_tool(&organization, ws, "hub:run_agent", ToolState::Off).await;
    assert_eq!(stored_states(&w, "hub:run_agent").len(), 2);
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e412_inherit_removes_the_row() {
    let w = P4World::new().await;
    let organization = w.organization();
    let workspace = w.workspace("alpha").await;
    let chat = w.chat(&workspace.workspace_id).await;
    let ws = workspace.workspace_id.as_str();

    w.set_tool(&organization, ws, "builtin:claude:WebSearch", ToolState::Off).await;
    assert_eq!(
        stored_states(&w, "builtin:claude:WebSearch"),
        [(organization.clone(), ws.to_string(), "off".to_string())]
    );
    w.set_tool(&organization, ws, "builtin:claude:WebSearch", ToolState::Inherit).await;
    assert!(stored_states(&w, "builtin:claude:WebSearch").is_empty());

    w.set_tool(&organization, ws, "hub:run_agent", ToolState::Off).await;
    w.set_tool(&organization, ws, "hub:run_agent", ToolState::Inherit).await;
    assert!(stored_states(&w, "hub:run_agent").is_empty());
    assert_eq!(
        state_of(&w, &chat.chat_id, "hub:run_agent").await,
        (ToolState::On, ToolScope::Default)
    );
    // With no row, `INHERIT` again is done and changes nothing.
    w.set_tool(&organization, ws, "hub:run_agent", ToolState::Inherit).await;
    assert!(stored_states(&w, "hub:run_agent").is_empty());

    // The row of the organization goes the same way.
    w.set_tool(&organization, "", "hub:run_agent", ToolState::Off).await;
    assert_eq!(
        state_of(&w, &chat.chat_id, "hub:run_agent").await,
        (ToolState::Off, ToolScope::Organization)
    );
    w.set_tool(&organization, "", "hub:run_agent", ToolState::Inherit).await;
    assert!(stored_states(&w, "hub:run_agent").is_empty());
    assert_eq!(
        state_of(&w, &chat.chat_id, "hub:run_agent").await,
        (ToolState::On, ToolScope::Default)
    );
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e412_always_only_for_asking_keys() {
    let w = P4World::new().await;
    let organization = w.organization();
    let workspace = w.workspace("alpha").await;
    let ws = workspace.workspace_id.as_str();

    // 10.2 rule 3: `ALWAYS` for an outside tool and for `run_agent` only,
    // even when no server has that tool yet (10.1).
    w.set_tool(&organization, ws, "hub:run_agent", ToolState::Always).await;
    w.set_tool(&organization, "", "hub:notion__search", ToolState::Always).await;
    assert_eq!(
        stored_states(&w, "hub:notion__search"),
        [(organization.clone(), String::new(), "always".to_string())]
    );

    for key in [
        "builtin:claude:WebSearch",
        "builtin:opencode:websearch",
        "hub:workspace_info",
        "hub:device_run",
        "server:notion",
    ] {
        for scope in ["", ws] {
            let error = w.refused(&app(), set_body(&organization, scope, key, ToolState::Always)).await;
            assert_eq!(error.code(), ErrorCode::InvalidArgument, "ALWAYS for {key}: {error:?}");
        }
        assert!(stored_states(&w, key).is_empty(), "a refused command writes nothing: {key}");
    }
    // `server:` keys take ON and OFF.
    w.set_tool(&organization, ws, "server:notion", ToolState::Off).await;
    w.set_tool(&organization, ws, "server:notion", ToolState::On).await;
    assert_eq!(
        stored_states(&w, "server:notion"),
        [(organization.clone(), ws.to_string(), "on".to_string())]
    );
    // `UNSPECIFIED` is no state.
    let error = w
        .refused(&app(), set_body(&organization, ws, "hub:run_agent", ToolState::Unspecified))
        .await;
    assert_eq!(error.code(), ErrorCode::InvalidArgument);
    assert_eq!(
        stored_states(&w, "hub:run_agent"),
        [(organization.clone(), ws.to_string(), "always".to_string())]
    );
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e412_off_refused_for_locked() {
    let w = P4World::new().await;
    let organization = w.organization();
    let workspace = w.workspace("alpha").await;
    let ws = workspace.workspace_id.as_str();

    // A key that is not locked takes OFF.
    w.set_tool(&organization, ws, "builtin:codex:shell", ToolState::Off).await;
    // 10.2 rule 4: the two locked keys.
    for key in ["hub:workspace_info", "builtin:codex:apply_patch"] {
        for scope in ["", ws] {
            let error = w.refused(&app(), set_body(&organization, scope, key, ToolState::Off)).await;
            assert_eq!(error.code(), ErrorCode::InvalidArgument, "OFF for {key}: {error:?}");
        }
        assert!(stored_states(&w, key).is_empty(), "a refused command writes nothing: {key}");
    }
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e412_key_too_long() {
    let w = P4World::new().await;
    let organization = w.organization();
    let workspace = w.workspace("alpha").await;
    let ws = workspace.workspace_id.as_str();

    // 10.1: a key is at most `TOOL_KEY_MAX_BYTES`.
    let head = "builtin:claude:";
    let longest = format!("{head}{}", "a".repeat(TOOL_KEY_MAX_BYTES - head.len()));
    assert_eq!(longest.len(), TOOL_KEY_MAX_BYTES);
    w.set_tool(&organization, ws, &longest, ToolState::Off).await;
    assert_eq!(stored_states(&w, &longest).len(), 1);

    let too_long = format!("{longest}a");
    let error = w.refused(&app(), set_body(&organization, ws, &too_long, ToolState::Off)).await;
    assert_eq!(error.code(), ErrorCode::InvalidArgument);
    assert!(stored_states(&w, &too_long).is_empty());

    // Keys that do not parse (10.1).
    for key in [
        "",
        "WebSearch",
        "builtin:claude:",
        "builtin:claude:Web Search",
        "builtin:claude:Read,Write",
        "builtin:gemini:Read",
        "hub:",
        "tool:WebSearch",
    ] {
        let error = w.refused(&app(), set_body(&organization, ws, key, ToolState::Off)).await;
        assert_eq!(error.code(), ErrorCode::InvalidArgument, "the key {key:?}: {error:?}");
    }
    assert_eq!(w.stored(|s| s.tool_states()).len(), 1, "only the longest key");
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e412_workspace_of_another_organization() {
    let w = P4World::new().await;
    let organization = w.organization();
    let workspace = w.workspace("alpha").await;
    let ws = workspace.workspace_id.as_str();
    let work = other_organization(&w).await;

    let key = "builtin:claude:WebSearch";
    // The workspace is of the first organization, not of "Work".
    let error = w.refused(&app(), set_body(&work, ws, key, ToolState::Off)).await;
    assert_eq!(error.code(), ErrorCode::NotFound, "{error:?}");
    // No such organization; no such workspace.
    let error = w.refused(&app(), set_body(&new_id(), "", key, ToolState::Off)).await;
    assert_eq!(error.code(), ErrorCode::NotFound, "{error:?}");
    let error = w.refused(&app(), set_body(&organization, &new_id(), key, ToolState::Off)).await;
    assert_eq!(error.code(), ErrorCode::NotFound, "{error:?}");
    assert!(w.stored(|s| s.tool_states()).is_empty());

    // The organization scope of "Work" is fine.
    w.set_tool(&work, "", key, ToolState::Off).await;
    assert_eq!(stored_states(&w, key), [(work.clone(), String::new(), "off".to_string())]);
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e412_tools_changed_event() {
    let w = P4World::new().await;
    let organization = w.organization();
    let workspace = w.workspace("alpha").await;
    let ws = workspace.workspace_id.as_str();
    let mut host = w.host();

    // A refused command sends no event: the first one is of the next command.
    let error = w
        .refused(&app(), set_body(&organization, ws, "builtin:claude:WebSearch", ToolState::Always))
        .await;
    assert_eq!(error.code(), ErrorCode::InvalidArgument);
    w.set_tool(&organization, "", "hub:run_agent", ToolState::Off).await;
    assert_eq!(
        next_host(&mut host, "tools_changed", tools_changed).await,
        (organization.clone(), String::new())
    );
    w.set_tool(&organization, ws, "hub:run_agent", ToolState::On).await;
    assert_eq!(
        next_host(&mut host, "tools_changed", tools_changed).await,
        (organization.clone(), ws.to_string())
    );
    w.set_tool(&organization, ws, "hub:run_agent", ToolState::Inherit).await;
    assert_eq!(
        next_host(&mut host, "tools_changed", tools_changed).await,
        (organization.clone(), ws.to_string())
    );
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e412_memory_follows_the_store() {
    let mut w = P4World::new().await;
    let organization = w.organization();
    let workspace = w.workspace("alpha").await;
    let chat = w.chat(&workspace.workspace_id).await;
    let ws = workspace.workspace_id.as_str();

    // 4.2 rule 8: each change reaches the memory copy that the list reads.
    w.set_tool(&organization, ws, "hub:run_agent", ToolState::Off).await;
    assert_eq!(
        state_of(&w, &chat.chat_id, "hub:run_agent").await,
        (ToolState::Off, ToolScope::Workspace)
    );
    w.set_tool(&organization, ws, "hub:run_agent", ToolState::Inherit).await;
    assert_eq!(
        state_of(&w, &chat.chat_id, "hub:run_agent").await,
        (ToolState::On, ToolScope::Default)
    );
    w.set_tool(&organization, "", "hub:run_agent", ToolState::Always).await;
    assert_eq!(
        state_of(&w, &chat.chat_id, "hub:run_agent").await,
        (ToolState::Always, ToolScope::Organization)
    );
    // A refused command leaves the memory as it is.
    let error = w
        .refused(&app(), set_body(&organization, ws, "hub:run_agent", ToolState::Unspecified))
        .await;
    assert_eq!(error.code(), ErrorCode::InvalidArgument);
    assert_eq!(
        state_of(&w, &chat.chat_id, "hub:run_agent").await,
        (ToolState::Always, ToolScope::Organization)
    );

    // The next engine reads the same from the store.
    w.restart().await;
    assert_eq!(
        state_of(&w, &chat.chat_id, "hub:run_agent").await,
        (ToolState::Always, ToolScope::Organization)
    );
    w.stop().await;
}

// ------------------------------------------------------------ sub-agents

#[tokio::test(flavor = "multi_thread")]
async fn e412_subagent_checks() {
    let w = P4World::new().await;
    let organization = w.organization();
    let base = subagent(&organization, "reviewer", "claude");
    let made = upserted(&w, &base).await;
    assert_eq!(
        (
            made.subagent_id.as_str(),
            made.organization_id.as_str(),
            made.name.as_str(),
            made.family.as_str()
        ),
        (base.subagent_id.as_str(), organization.as_str(), "reviewer", "claude")
    );
    assert!(made.updated_ms > 0);

    // Changes of one sub-agent that pass every check of 12.1, at each limit.
    let with = |change: &dyn Fn(&mut pb::SubAgent)| {
        let mut changed = base.clone();
        change(&mut changed);
        changed
    };
    let good = [
        with(&|s| s.name = format!("a{}", "b".repeat(SUBAGENT_NAME_MAX - 1))),
        with(&|s| s.name = "a1-b2".to_string()),
        with(&|s| s.description = "d".repeat(SUBAGENT_DESCRIPTION_MAX_BYTES)),
        with(&|s| s.description = "Reviews code.\nOnly reads.".to_string()),
        with(&|s| s.prompt = "p".repeat(SUBAGENT_PROMPT_MAX_BYTES)),
        with(&|s| s.model = "m".repeat(SUBAGENT_MODEL_MAX_BYTES)),
        with(&|s| s.model = "haiku".to_string()),
        with(&|s| s.tools = (0..SUBAGENT_TOOLS_MAX).map(|n| format!("Tool_{n}")).collect()),
        with(&|s| s.tools = vec!["Read".to_string(), "mcp__github__create_issue".to_string()]),
    ];
    for subagent in &good {
        upserted(&w, subagent).await;
    }

    let refused = vec![
        ("an ID that is not a UUID", with(&|s| s.subagent_id = "reviewer-1".to_string())),
        ("an ID in upper case", with(&|s| s.subagent_id = new_id().to_uppercase())),
        ("no name", with(&|s| s.name = String::new())),
        (
            "a name above the limit",
            with(&|s| s.name = format!("a{}", "b".repeat(SUBAGENT_NAME_MAX))),
        ),
        ("a name in upper case", with(&|s| s.name = "Reviewer".to_string())),
        ("a name that starts with a digit", with(&|s| s.name = "1reviewer".to_string())),
        ("a name that starts with a dash", with(&|s| s.name = "-reviewer".to_string())),
        ("a name with _", with(&|s| s.name = "code_reviewer".to_string())),
        ("a name with a space", with(&|s| s.name = "code reviewer".to_string())),
        ("no description", with(&|s| s.description = String::new())),
        (
            "a description above the limit",
            with(&|s| s.description = "d".repeat(SUBAGENT_DESCRIPTION_MAX_BYTES + 1)),
        ),
        ("a description with a tab", with(&|s| s.description = "Reviews\tcode".to_string())),
        ("a description with a NUL", with(&|s| s.description = "Reviews\0code".to_string())),
        ("no prompt", with(&|s| s.prompt = String::new())),
        (
            "a prompt above the limit",
            with(&|s| s.prompt = "p".repeat(SUBAGENT_PROMPT_MAX_BYTES + 1)),
        ),
        (
            "a model above the limit",
            with(&|s| s.model = "m".repeat(SUBAGENT_MODEL_MAX_BYTES + 1)),
        ),
        ("a model with a space", with(&|s| s.model = "claude haiku".to_string())),
        ("a model with a line end", with(&|s| s.model = "haiku\n".to_string())),
        (
            "tools above the limit",
            with(&|s| s.tools = (0..=SUBAGENT_TOOLS_MAX).map(|n| format!("Tool_{n}")).collect()),
        ),
        ("a Claude tool with a dash", with(&|s| s.tools = vec!["Web-Search".to_string()])),
        ("a Claude tool with a comma", with(&|s| s.tools = vec!["Read,Write".to_string()])),
        ("an empty Claude tool", with(&|s| s.tools = vec![String::new()])),
    ];
    all_refused(&w, refused, ErrorCode::InvalidArgument).await;

    // OpenCode: `<provider>/<model>` and the tools of 10.3.
    let open = subagent(&organization, "helper", "opencode");
    let open_with = |change: &dyn Fn(&mut pb::SubAgent)| {
        let mut changed = open.clone();
        change(&mut changed);
        changed
    };
    upserted(&w, &open_with(&|s| s.model = "deepseek/deepseek-chat".to_string())).await;
    upserted(&w, &open_with(&|s| s.tools = vec!["websearch".to_string(), "bash".to_string()])).await;
    let refused = vec![
        ("an OpenCode model with no /", open_with(&|s| s.model = "deepseek-chat".to_string())),
        (
            "an OpenCode tool of Claude",
            open_with(&|s| s.tools = vec!["WebSearch".to_string()]),
        ),
        (
            "an OpenCode tool that it does not have",
            open_with(&|s| s.tools = vec!["shell".to_string()]),
        ),
    ];
    all_refused(&w, refused, ErrorCode::InvalidArgument).await;

    // The name is unique in the organization and the family.
    let twin = subagent(&organization, "helper", "opencode");
    all_refused(&w, vec![("the same name", twin.clone())], ErrorCode::AlreadyExists).await;
    // An organization that does not exist.
    all_refused(
        &w,
        vec![("no such organization", subagent(&new_id(), "lonely", "claude"))],
        ErrorCode::NotFound,
    )
    .await;
    // A sub-agent keeps its organization and its family.
    let work = other_organization(&w).await;
    let refused = vec![
        ("another family", open_with(&|s| s.family = "claude".to_string())),
        ("another organization", open_with(&|s| s.organization_id = work.clone())),
    ];
    all_refused(&w, refused, ErrorCode::FailedPrecondition).await;
    // The same name in the other family is another sub-agent.
    upserted(&w, &subagent(&organization, "helper", "claude")).await;

    // Nothing refused was stored.
    let error = read(&w, &twin.subagent_id).await.expect_err("never stored");
    assert_eq!(error.code(), ErrorCode::NotFound);
    let Ok(Outcome::Subagent(kept)) = read(&w, &open.subagent_id).await else {
        panic!("read_subagent")
    };
    assert_eq!(
        (kept.organization_id.as_str(), kept.family.as_str()),
        (organization.as_str(), "opencode")
    );
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e412_subagent_name_of_claude_refused() {
    let w = P4World::new().await;
    let organization = w.organization();
    // The agents of the D1 init frame, in lower case (12.1).
    let names = ["claude", "explore", "general-purpose", "plan", "statusline-setup", "web-fetch"];
    let mut cases = Vec::new();
    for name in names {
        for family in ["claude", "opencode"] {
            cases.push((name, subagent(&organization, name, family)));
        }
    }
    all_refused(&w, cases, ErrorCode::InvalidArgument).await;
    // A name that only starts like one is fine.
    upserted(&w, &subagent(&organization, "explorer", "claude")).await;
    upserted(&w, &subagent(&organization, "planner", "claude")).await;
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e412_codex_family_refused() {
    let w = P4World::new().await;
    let organization = w.organization();
    // 12.5: no sub-agent for Codex; and no other family.
    let cases = ["codex", "", "Claude", "acp", "gemini"]
        .into_iter()
        .map(|family| (family, subagent(&organization, "reviewer", family)))
        .collect();
    all_refused(&w, cases, ErrorCode::InvalidArgument).await;
    upserted(&w, &subagent(&organization, "reviewer", "claude")).await;
    upserted(&w, &subagent(&organization, "reviewer", "opencode")).await;
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e412_subagent_model_with_a_dash_refused() {
    let w = P4World::new().await;
    let organization = w.organization();
    // 13.2 rule 3: a model never starts with `-`, so it is never a flag.
    let cases = ["-x", "--resume", "-"]
        .into_iter()
        .map(|model| {
            let mut s = subagent(&organization, "reviewer", "claude");
            s.model = model.to_string();
            (model, s)
        })
        .collect();
    all_refused(&w, cases, ErrorCode::InvalidArgument).await;
    let mut inside = subagent(&organization, "reviewer", "claude");
    inside.model = "claude-haiku-4-5".to_string();
    assert_eq!(upserted(&w, &inside).await.model, "claude-haiku-4-5");
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e412_subagent_events_without_prompt() {
    let w = P4World::new().await;
    let organization = w.organization();
    let mut host = w.host();
    let mut s = subagent(&organization, "reviewer", "claude");
    s.model = "haiku".to_string();
    s.tools = vec!["Read".to_string(), "Grep".to_string()];

    let made = upserted(&w, &s).await;
    // 12.2: the event carries the sub-agent with an empty prompt.
    let event = next_host(&mut host, "subagent_upserted", |event| match event {
        HostEvent::SubagentUpserted(sub) => Some(sub),
        _ => None,
    })
    .await;
    assert_eq!(
        event,
        pb::SubAgent {
            prompt: String::new(),
            updated_ms: made.updated_ms,
            ..s.clone()
        }
    );

    // A change sends it again.
    s.description = "Reviews code, and only reads.".to_string();
    upserted(&w, &s).await;
    let event = next_host(&mut host, "subagent_upserted", |event| match event {
        HostEvent::SubagentUpserted(sub) => Some(sub),
        _ => None,
    })
    .await;
    assert_eq!(event.description, s.description);
    assert_eq!(event.prompt, "");

    let remove = Body::RemoveSubagent(pb::RemoveSubAgent {
        subagent_id: s.subagent_id.clone(),
    });
    assert!(matches!(w.run(remove).await, Ok(Outcome::Done(_))));
    let removed = next_host(&mut host, "subagent_removed", |event| match event {
        HostEvent::SubagentRemoved(removed) => Some(removed.id),
        _ => None,
    })
    .await;
    assert_eq!(removed, s.subagent_id);
    let error = read(&w, &s.subagent_id).await.expect_err("removed");
    assert_eq!(error.code(), ErrorCode::NotFound);
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e412_read_gives_the_prompt() {
    let w = P4World::new().await;
    let organization = w.organization();
    let mut s = subagent(&organization, "reviewer", "claude");
    s.prompt = "You are a code reviewer.\nYou only read.".to_string();
    s.model = "haiku".to_string();
    s.tools = vec!["Read".to_string()];
    let made = upserted(&w, &s).await;

    let Ok(Outcome::Subagent(got)) = read(&w, &s.subagent_id).await else {
        panic!("read_subagent")
    };
    assert_eq!(
        got,
        pb::SubAgent {
            updated_ms: made.updated_ms,
            ..s.clone()
        }
    );
    assert!(got.updated_ms > 0);

    let error = read(&w, &new_id()).await.expect_err("no such sub-agent");
    assert_eq!(error.code(), ErrorCode::NotFound);
    let remove = Body::RemoveSubagent(pb::RemoveSubAgent { subagent_id: new_id() });
    let error = w.refused(&app(), remove).await;
    assert_eq!(error.code(), ErrorCode::NotFound);
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e412_subagents_max() {
    let w = P4World::new().await;
    let organization = w.organization();
    let mut made = Vec::new();
    for n in 0..SUBAGENTS_MAX {
        let s = subagent(&organization, &format!("agent{n}"), "claude");
        upserted(&w, &s).await;
        made.push(s);
    }
    let one_more = subagent(&organization, "extra", "claude");
    all_refused(&w, vec![("one more", one_more.clone())], ErrorCode::LimitExceeded).await;
    let error = read(&w, &one_more.subagent_id).await.expect_err("never stored");
    assert_eq!(error.code(), ErrorCode::NotFound);

    // A change of one that exists is no new one.
    let mut changed = made[0].clone();
    changed.description = "Another text".to_string();
    upserted(&w, &changed).await;
    // The limit is for one organization and one family.
    upserted(&w, &subagent(&organization, "extra", "opencode")).await;
    let work = other_organization(&w).await;
    upserted(&w, &subagent(&work, "extra", "claude")).await;

    // After a remove, there is room for one.
    let remove = Body::RemoveSubagent(pb::RemoveSubAgent {
        subagent_id: made[1].subagent_id.clone(),
    });
    assert!(matches!(w.run(remove).await, Ok(Outcome::Done(_))));
    upserted(&w, &one_more).await;
    w.stop().await;
}

/// Code check 2, finding 16: `ALWAYS` is for the key of an outside tool,
/// whose hub name holds `__`, and for `hub:run_agent`. The old code took it
/// for any other `hub:` name.
#[tokio::test(flavor = "multi_thread")]
async fn e412_always_refused_for_a_hub_name_that_is_no_tool() {
    let w = P4World::new().await;
    let organization = w.organization();
    for key in ["hub:foo", "hub:run_agnt"] {
        let error = w.refused(&app(), set_body(&organization, "", key, ToolState::Always)).await;
        assert_eq!(error.code(), ErrorCode::InvalidArgument, "ALWAYS for {key}: {error:?}");
        assert!(stored_states(&w, key).is_empty(), "a refused command writes nothing: {key}");
    }
    w.stop().await;
}

/// Code check 2, finding 15: a tool of the hub has no `builtin:` key, so a
/// locked tool cannot be turned off by that way. The old code took the key.
#[tokio::test(flavor = "multi_thread")]
async fn e412_a_hub_name_is_no_builtin_key() {
    let w = P4World::new().await;
    let organization = w.organization();
    let key = "builtin:claude:mcp__pitwall__workspace_info";
    let error = w.refused(&app(), set_body(&organization, "", key, ToolState::Off)).await;
    assert_eq!(error.code(), ErrorCode::InvalidArgument, "{error:?}");
    assert!(stored_states(&w, key).is_empty());
    w.stop().await;
}
