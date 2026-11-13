//! Card E420: `ToolMemory`, the memory copy of the tools (CONTRACTS-4.md
//! 4.2 rule 8, 5.2, 10.3, 10.4, 10.6). A store in memory; the rows are
//! written with the store functions of cards E401 and E402.

use std::collections::HashMap;

use pitwall_agent::tools::{ChatToolsInput, Family, ServerFacts, offered_hub_tools};
use pitwall_protocol::pb;
use pitwall_store::{DeviceToolRow, McpServerRow, McpToolRow, Store, ToolStateRow};
use pitwall_work::tool_memory::{ChatFacts, ToolMemory};

const NOW: u64 = 1_700_000_000_000;

fn store() -> Store {
    Store::open_in_memory(NOW).expect("store in memory")
}

fn org_of(store: &Store) -> String {
    store.first_organization_id().expect("first organization")
}

fn server(server_id: &str, name: &str, enabled: bool) -> McpServerRow {
    McpServerRow {
        server_id: server_id.to_string(),
        name: name.to_string(),
        transport: "stdio".to_string(),
        command: vec!["python3".to_string(), "server.py".to_string()],
        env_names: vec!["TOKEN".to_string()],
        url: String::new(),
        auth: "none".to_string(),
        header_name: String::new(),
        enabled,
        oauth_issuer: String::new(),
        oauth_redirect_uri: String::new(),
        created_ms: NOW,
    }
}

fn tool(server_id: &str, server_name: &str, position: u32, name: &str) -> McpToolRow {
    McpToolRow {
        server_id: server_id.to_string(),
        position,
        tool: name.to_string(),
        hub_name: Some(format!("{server_name}__{name}")),
        description: format!("The tool {name}."),
        input_schema: r#"{"type":"object"}"#.to_string(),
        read_only: position.is_multiple_of(2),
        listed_ms: NOW,
    }
}

fn state_row(organization_id: &str, workspace_id: &str, key: &str, state: &str) -> ToolStateRow {
    ToolStateRow {
        organization_id: organization_id.to_string(),
        workspace_id: workspace_id.to_string(),
        key: key.to_string(),
        state: state.to_string(),
        changed_ms: NOW,
    }
}

fn chat(chat_id: &str, organization_id: &str, workspace_id: &str, family: Option<Family>) -> ChatFacts {
    ChatFacts {
        chat_id: chat_id.to_string(),
        organization_id: organization_id.to_string(),
        workspace_id: workspace_id.to_string(),
        family,
        nested: false,
    }
}

fn names(list: &[&str]) -> Vec<String> {
    list.iter().map(|name| name.to_string()).collect()
}

fn states(rows: &[(&str, pb::ToolState)]) -> HashMap<String, pb::ToolState> {
    rows.iter().map(|(key, state)| (key.to_string(), *state)).collect()
}

/// A memory loaded from an empty store.
fn empty_memory() -> (Store, ToolMemory, String) {
    let store = store();
    let memory = ToolMemory::load(&store).expect("load");
    let org = org_of(&store);
    (store, memory, org)
}

#[test]
fn e420_load_reads_every_table() {
    let store = store();
    let org = org_of(&store);
    let alpha = server("s-alpha", "alpha", true);
    let beta = server("s-beta", "beta", false);
    store.upsert_mcp_server(&beta, false, NOW).expect("beta");
    store.upsert_mcp_server(&alpha, false, NOW).expect("alpha");
    let alpha_tools = vec![tool("s-alpha", "alpha", 0, "echo"), tool("s-alpha", "alpha", 1, "search")];
    store.replace_mcp_tools("s-alpha", &alpha_tools).expect("tools");
    store
        .set_tool_state(&state_row(&org, "", "hub:alpha__echo", "always"))
        .expect("org row");
    store
        .set_tool_state(&state_row(&org, "ws-1", "server:beta", "off"))
        .expect("ws row");
    store
        .set_tool_state(&state_row(&org, "ws-2", "hub:alpha__search", "off"))
        .expect("other ws row");
    store
        .upsert_device_tool(&DeviceToolRow {
            device_id: "dev-1".to_string(),
            name: "Mac-A".to_string(),
            paired_ms: NOW,
            seen_ms: 0,
        })
        .expect("device");
    store
        .set_agent_tools("claude", &names(&["Bash", "Read", "WebSearch"]), NOW)
        .expect("agent tools");

    let memory = ToolMemory::load(&store).expect("load");
    let input = memory.input_for(&chat("chat-1", &org, "ws-1", Some(Family::Claude)));

    assert_eq!(
        input.servers,
        vec![
            ServerFacts {
                name: "alpha".to_string(),
                state: pb::McpServerState::Connecting,
                tools: alpha_tools,
            },
            ServerFacts {
                name: "beta".to_string(),
                state: pb::McpServerState::Off,
                tools: Vec::new(),
            },
        ]
    );
    assert_eq!(input.organization, states(&[("hub:alpha__echo", pb::ToolState::Always)]));
    assert_eq!(input.workspace, states(&[("server:beta", pb::ToolState::Off)]));
    // No device is connected when the engine starts.
    assert_eq!(input.devices, vec![("Mac-A".to_string(), false)]);
    // A Claude chat that never started: the `agent_tools` row of `claude`.
    assert_eq!(input.builtins, Some(names(&["Bash", "Read", "WebSearch"])));
}

#[test]
fn e420_input_for_a_claude_chat() {
    let (_store, memory, org) = empty_memory();
    let row = server("s-notion", "notion", true);
    let tools = vec![tool("s-notion", "notion", 0, "search"), tool("s-notion", "notion", 1, "fetch")];
    memory.set_server(row);
    memory.set_server_state("s-notion", pb::McpServerState::Ready);
    memory.set_tools("s-notion", tools.clone());
    memory.set_tool_state(&org, "", "server:notion", Some(pb::ToolState::On));
    memory.set_tool_state(&org, "ws-1", "hub:notion__fetch", Some(pb::ToolState::Off));
    memory.set_devices(vec![("mac-a".to_string(), true), ("Mac-B".to_string(), false)]);
    memory.set_agents(vec![
        ("claude".to_string(), "Claude Code".to_string()),
        ("opencode".to_string(), "OpenCode".to_string()),
    ]);
    memory.set_chat_builtins("chat-1", Family::Claude, names(&["Bash", "Edit", "Task"]));

    let mut facts = chat("chat-1", &org, "ws-1", Some(Family::Claude));
    let input = memory.input_for(&facts);
    let want = ChatToolsInput {
        chat_id: "chat-1".to_string(),
        family: Some(Family::Claude),
        builtins: Some(names(&["Bash", "Edit", "Task"])),
        organization: states(&[("server:notion", pb::ToolState::On)]),
        workspace: states(&[("hub:notion__fetch", pb::ToolState::Off)]),
        servers: vec![ServerFacts {
            name: "notion".to_string(),
            state: pb::McpServerState::Ready,
            tools,
        }],
        devices: vec![("mac-a".to_string(), true), ("Mac-B".to_string(), false)],
        agents: vec![
            ("claude".to_string(), "Claude Code".to_string()),
            ("opencode".to_string(), "OpenCode".to_string()),
        ],
        nested: false,
        outside: true,
    };
    assert_eq!(input, want);

    // A nested chat says so.
    facts.nested = true;
    assert_eq!(memory.input_for(&facts), ChatToolsInput { nested: true, ..want });
}

#[test]
fn e420_workspace_rows_of_this_workspace_only() {
    let (_store, memory, org) = empty_memory();
    let other_org = "org-other";
    memory.set_tool_state(&org, "", "hub:a__x", Some(pb::ToolState::Off));
    memory.set_tool_state(&org, "ws-1", "hub:a__y", Some(pb::ToolState::Always));
    memory.set_tool_state(&org, "ws-2", "hub:a__z", Some(pb::ToolState::Off));
    memory.set_tool_state(other_org, "", "hub:b__x", Some(pb::ToolState::Off));
    memory.set_tool_state(other_org, "ws-3", "hub:b__y", Some(pb::ToolState::Off));

    let input = memory.input_for(&chat("chat-1", &org, "ws-1", Some(Family::Claude)));
    assert_eq!(input.organization, states(&[("hub:a__x", pb::ToolState::Off)]));
    assert_eq!(input.workspace, states(&[("hub:a__y", pb::ToolState::Always)]));

    let input = memory.input_for(&chat("chat-2", &org, "ws-2", Some(Family::Claude)));
    assert_eq!(input.organization, states(&[("hub:a__x", pb::ToolState::Off)]));
    assert_eq!(input.workspace, states(&[("hub:a__z", pb::ToolState::Off)]));

    let input = memory.input_for(&chat("chat-3", other_org, "ws-3", Some(Family::Claude)));
    assert_eq!(input.organization, states(&[("hub:b__x", pb::ToolState::Off)]));
    assert_eq!(input.workspace, states(&[("hub:b__y", pb::ToolState::Off)]));

    // A workspace with no row of its own.
    let input = memory.input_for(&chat("chat-4", &org, "ws-9", Some(Family::Claude)));
    assert_eq!(input.organization, states(&[("hub:a__x", pb::ToolState::Off)]));
    assert!(input.workspace.is_empty());
}

#[test]
fn e420_builtins_from_the_chat_then_the_family() {
    let store = store();
    let org = org_of(&store);
    store
        .set_agent_tools("claude", &names(&["Bash", "Read"]), NOW)
        .expect("agent tools");
    let memory = ToolMemory::load(&store).expect("load");

    // Never started: the row of the family.
    let first = chat("chat-1", &org, "ws-1", Some(Family::Claude));
    let second = chat("chat-2", &org, "ws-1", Some(Family::Claude));
    let third = chat("chat-3", &org, "ws-1", Some(Family::Claude));
    assert_eq!(memory.input_for(&first).builtins, Some(names(&["Bash", "Read"])));

    // Its own last list first; the family row follows the last list of any chat.
    memory.set_chat_builtins("chat-1", Family::Claude, names(&["Bash", "Edit"]));
    assert_eq!(memory.input_for(&first).builtins, Some(names(&["Bash", "Edit"])));
    assert_eq!(memory.input_for(&second).builtins, Some(names(&["Bash", "Edit"])));
    memory.set_chat_builtins("chat-2", Family::Claude, names(&["Write"]));
    assert_eq!(memory.input_for(&first).builtins, Some(names(&["Bash", "Edit"])));
    assert_eq!(memory.input_for(&second).builtins, Some(names(&["Write"])));
    assert_eq!(memory.input_for(&third).builtins, Some(names(&["Write"])));

    // Codex and OpenCode: the fixed lists; no family: no list.
    let codex = memory.input_for(&chat("chat-4", &org, "ws-1", Some(Family::Codex)));
    let fixed: Vec<String> = Family::Codex.builtins().iter().map(|name| name.to_string()).collect();
    assert_eq!(codex.builtins, Some(fixed));
    let opencode = memory.input_for(&chat("chat-5", &org, "ws-1", Some(Family::OpenCode)));
    let fixed: Vec<String> = Family::OpenCode.builtins().iter().map(|name| name.to_string()).collect();
    assert_eq!(opencode.builtins, Some(fixed));
    assert_eq!(memory.input_for(&chat("chat-6", &org, "ws-1", None)).builtins, None);

    // A Claude chat with no list and no row of the family: None.
    let (_store, empty, org) = empty_memory();
    assert_eq!(empty.input_for(&chat("chat-1", &org, "ws-1", Some(Family::Claude))).builtins, None);
}

#[test]
fn e420_outside_only_for_claude() {
    let (_store, memory, org) = empty_memory();
    let outside = |family| memory.input_for(&chat("chat-1", &org, "ws-1", family)).outside;
    assert!(outside(Some(Family::Claude)));
    assert!(!outside(Some(Family::Codex)));
    assert!(!outside(Some(Family::OpenCode)));
    assert!(!outside(None));
}

#[test]
fn e420_set_and_remove_server() {
    let (_store, memory, org) = empty_memory();
    let facts = chat("chat-1", &org, "ws-1", Some(Family::Claude));
    let zeta_tools = vec![tool("s-zeta", "zeta", 0, "run")];
    let alpha_tools = vec![tool("s-alpha", "alpha", 0, "echo")];
    memory.set_server(server("s-zeta", "zeta", true));
    memory.set_server(server("s-alpha", "alpha", true));
    memory.set_server_state("s-zeta", pb::McpServerState::Ready);
    memory.set_server_state("s-alpha", pb::McpServerState::NeedsLogin);
    memory.set_tools("s-zeta", zeta_tools.clone());
    memory.set_tools("s-alpha", alpha_tools.clone());
    memory.set_tool_state(&org, "", "server:alpha", Some(pb::ToolState::Off));
    memory.set_tool_state(&org, "ws-1", "hub:alpha__echo", Some(pb::ToolState::Always));
    memory.set_tool_state(&org, "", "hub:alphabet__x", Some(pb::ToolState::Off));

    // By name.
    let input = memory.input_for(&facts);
    let names_states: Vec<(String, pb::McpServerState)> = input.servers.iter().map(|server| (server.name.clone(), server.state)).collect();
    assert_eq!(
        names_states,
        vec![
            ("alpha".to_string(), pb::McpServerState::NeedsLogin),
            ("zeta".to_string(), pb::McpServerState::Ready),
        ]
    );
    assert_eq!(input.servers[0].tools, alpha_tools);
    assert_eq!(input.servers[1].tools, zeta_tools);

    // A changed row keeps the state of the server and its tools.
    let mut changed = server("s-zeta", "zeta", true);
    changed.command = vec!["node".to_string(), "other.js".to_string()];
    memory.set_server(changed);
    let input = memory.input_for(&facts);
    let names_states: Vec<(String, pb::McpServerState)> = input.servers.iter().map(|server| (server.name.clone(), server.state)).collect();
    assert_eq!(
        names_states,
        vec![
            ("alpha".to_string(), pb::McpServerState::NeedsLogin),
            ("zeta".to_string(), pb::McpServerState::Ready),
        ]
    );
    assert_eq!(input.servers[1].tools, zeta_tools);

    memory.set_server_state("s-zeta", pb::McpServerState::Failed);
    assert_eq!(memory.input_for(&facts).servers[1].state, pb::McpServerState::Failed);

    // A removed server goes with its tools and its keys.
    memory.remove_server("s-alpha");
    let input = memory.input_for(&facts);
    assert_eq!(input.servers.len(), 1);
    assert_eq!(input.servers[0].name, "zeta");
    assert_eq!(input.servers[0].tools, zeta_tools);
    assert_eq!(input.organization, states(&[("hub:alphabet__x", pb::ToolState::Off)]));
    assert!(input.workspace.is_empty());

    memory.remove_server("s-zeta");
    assert!(memory.input_for(&facts).servers.is_empty());
}

#[test]
fn e420_set_tools_replaces() {
    let (_store, memory, org) = empty_memory();
    let facts = chat("chat-1", &org, "ws-1", Some(Family::Claude));
    memory.set_server(server("s-alpha", "alpha", true));
    memory.set_server_state("s-alpha", pb::McpServerState::Ready);
    memory.set_tools(
        "s-alpha",
        vec![
            tool("s-alpha", "alpha", 0, "one"),
            tool("s-alpha", "alpha", 1, "two"),
            tool("s-alpha", "alpha", 2, "three"),
        ],
    );
    assert_eq!(memory.input_for(&facts).servers[0].tools.len(), 3);

    let after = vec![tool("s-alpha", "alpha", 0, "four")];
    memory.set_tools("s-alpha", after.clone());
    assert_eq!(memory.input_for(&facts).servers[0].tools, after);

    memory.set_tools("s-alpha", Vec::new());
    let input = memory.input_for(&facts);
    assert_eq!(input.servers.len(), 1, "the server stays with no tools");
    assert!(input.servers[0].tools.is_empty());
}

#[test]
fn e420_tool_state_inherit_removes() {
    let (_store, memory, org) = empty_memory();
    let facts = chat("chat-1", &org, "ws-1", Some(Family::Claude));
    memory.set_tool_state(&org, "", "builtin:claude:WebSearch", Some(pb::ToolState::Off));
    memory.set_tool_state(&org, "ws-1", "builtin:claude:WebSearch", Some(pb::ToolState::On));
    memory.set_tool_state(&org, "ws-1", "hub:run_agent", Some(pb::ToolState::Always));
    // A second set replaces.
    memory.set_tool_state(&org, "ws-1", "hub:run_agent", Some(pb::ToolState::Off));
    let input = memory.input_for(&facts);
    assert_eq!(input.organization, states(&[("builtin:claude:WebSearch", pb::ToolState::Off)]));
    assert_eq!(
        input.workspace,
        states(&[
            ("builtin:claude:WebSearch", pb::ToolState::On),
            ("hub:run_agent", pb::ToolState::Off)
        ])
    );

    memory.set_tool_state(&org, "ws-1", "builtin:claude:WebSearch", None);
    let input = memory.input_for(&facts);
    assert_eq!(input.organization, states(&[("builtin:claude:WebSearch", pb::ToolState::Off)]));
    assert_eq!(input.workspace, states(&[("hub:run_agent", pb::ToolState::Off)]));

    memory.set_tool_state(&org, "", "builtin:claude:WebSearch", None);
    // A row that is not there: nothing changes.
    memory.set_tool_state(&org, "", "hub:nothing", None);
    let input = memory.input_for(&facts);
    assert!(input.organization.is_empty());
    assert_eq!(input.workspace, states(&[("hub:run_agent", pb::ToolState::Off)]));
}

#[test]
fn e420_remove_workspace() {
    let (_store, memory, org) = empty_memory();
    memory.set_tool_state(&org, "", "hub:a__x", Some(pb::ToolState::Off));
    memory.set_tool_state(&org, "ws-1", "hub:a__y", Some(pb::ToolState::Off));
    memory.set_tool_state(&org, "ws-1", "server:a", Some(pb::ToolState::Off));
    memory.set_tool_state(&org, "ws-2", "hub:a__z", Some(pb::ToolState::Always));

    memory.remove_workspace("ws-1");
    let input = memory.input_for(&chat("chat-1", &org, "ws-1", Some(Family::Claude)));
    assert!(input.workspace.is_empty());
    assert_eq!(input.organization, states(&[("hub:a__x", pb::ToolState::Off)]));
    let input = memory.input_for(&chat("chat-2", &org, "ws-2", Some(Family::Claude)));
    assert_eq!(input.workspace, states(&[("hub:a__z", pb::ToolState::Always)]));
}

/// Finding 6 of the second check: after a change of many keys (a rename,
/// a remove, a reset of `always` rows), the writer gives every row again.
#[test]
fn e420_set_tool_states_replaces_all() {
    let (_store, memory, org) = empty_memory();
    memory.set_tool_state(&org, "", "hub:notion__search", Some(pb::ToolState::Always));
    memory.set_tool_state(&org, "ws-1", "server:notion", Some(pb::ToolState::Off));
    memory.set_tool_state(&org, "ws-2", "hub:run_agent", Some(pb::ToolState::Off));
    // `notion` became `wiki`: the store holds the renamed rows.
    memory.set_tool_states(vec![
        state_row(&org, "", "hub:wiki__search", "always"),
        state_row(&org, "ws-1", "server:wiki", "off"),
    ]);
    let input = memory.input_for(&chat("chat-1", &org, "ws-1", Some(Family::Claude)));
    assert_eq!(input.organization, states(&[("hub:wiki__search", pb::ToolState::Always)]));
    assert_eq!(input.workspace, states(&[("server:wiki", pb::ToolState::Off)]));
    let input = memory.input_for(&chat("chat-2", &org, "ws-2", Some(Family::Claude)));
    assert!(input.workspace.is_empty(), "{:?}", input.workspace);
    memory.set_tool_states(Vec::new());
    let input = memory.input_for(&chat("chat-1", &org, "ws-1", Some(Family::Claude)));
    assert!(input.organization.is_empty() && input.workspace.is_empty());
}

#[test]
fn e420_offered_names_sorted() {
    let (_store, memory, org) = empty_memory();
    memory.set_server(server("s-zeta", "zeta", true));
    memory.set_server(server("s-alpha", "alpha", true));
    memory.set_server(server("s-down", "down", true));
    memory.set_server_state("s-zeta", pb::McpServerState::Ready);
    memory.set_server_state("s-alpha", pb::McpServerState::Ready);
    memory.set_server_state("s-down", pb::McpServerState::Failed);
    memory.set_tools(
        "s-zeta",
        vec![tool("s-zeta", "zeta", 0, "write"), tool("s-zeta", "zeta", 1, "apply")],
    );
    memory.set_tools(
        "s-alpha",
        vec![tool("s-alpha", "alpha", 0, "search"), tool("s-alpha", "alpha", 1, "off")],
    );
    memory.set_tools("s-down", vec![tool("s-down", "down", 0, "gone")]);
    memory.set_tool_state(&org, "ws-1", "hub:alpha__off", Some(pb::ToolState::Off));
    memory.set_devices(vec![("mac-a".to_string(), true)]);
    memory.set_agents(vec![("claude".to_string(), "Claude Code".to_string())]);
    memory.set_chat_builtins("chat-1", Family::Claude, names(&["Bash"]));

    let facts = chat("chat-1", &org, "ws-1", Some(Family::Claude));
    let offered = memory.offered_names(&facts);

    let mut want: Vec<String> = offered_hub_tools(&memory.input_for(&facts))
        .into_iter()
        .filter(|tool| tool.offered)
        .map(|tool| tool.hub_name)
        .collect();
    want.sort();
    assert_eq!(offered, want);

    let mut sorted = offered.clone();
    sorted.sort();
    assert_eq!(offered, sorted);
    // A server that is not connected keeps its tools in the digest (10.4 rule 3, 10.6).
    for name in ["workspace_info", "alpha__search", "zeta__apply", "zeta__write", "down__gone"] {
        assert!(offered.iter().any(|offered| offered == name), "{name} in {offered:?}");
    }
    assert!(!offered.iter().any(|offered| offered == "alpha__off"), "alpha__off in {offered:?}");
}
