//! Acceptance tests of card E401: the tables `mcp_server`, `mcp_tool`,
//! `tool_state` and `agent_tools` (CONTRACTS-4.md sections 4.1, 4.2 rules 1
//! to 4, 5.1 rule 4, 6.1 and 10.1).

use bastion_protocol::pb;
use bastion_store::{McpServerRow, McpToolRow, Store, StoreError, ToolStateRow};

/// The servers of these tests. The IDs sort as their letters do.
const NOTION: &str = "aaaaaaaa-0000-4000-8000-000000000001";
const OTHER: &str = "bbbbbbbb-0000-4000-8000-000000000002";
const THIRD: &str = "cccccccc-0000-4000-8000-000000000003";
const WORK: &str = "11111111-0000-4000-8000-000000000011";
const SIDE: &str = "22222222-0000-4000-8000-000000000022";

fn store() -> Store {
    Store::open_in_memory(1_000).expect("open")
}

/// The first organization of the store, and the organizations Work and Side.
fn store_with_organizations() -> (Store, String) {
    let store = store();
    for (organization_id, name) in [(WORK, "Work"), (SIDE, "Side")] {
        store
            .insert_organization(&pb::Organization {
                organization_id: organization_id.into(),
                name: name.into(),
                created_ms: 2_000,
                ..Default::default()
            })
            .expect("an organization");
    }
    let first = store.first_organization_id().expect("the first organization");
    (store, first)
}

fn stdio(server_id: &str, name: &str) -> McpServerRow {
    McpServerRow {
        server_id: server_id.into(),
        name: name.into(),
        transport: "stdio".into(),
        command: vec!["npx".into(), "-y".into(), "@acme/server \"quoted\" \\ back".into()],
        env_names: vec!["ACME_TOKEN".into(), "ACME_REGION".into()],
        url: String::new(),
        auth: "none".into(),
        header_name: String::new(),
        enabled: true,
        oauth_issuer: String::new(),
        oauth_redirect_uri: String::new(),
        created_ms: 5_000,
    }
}

fn http(server_id: &str, name: &str) -> McpServerRow {
    McpServerRow {
        server_id: server_id.into(),
        name: name.into(),
        transport: "http".into(),
        command: Vec::new(),
        env_names: Vec::new(),
        url: "https://mcp.example.com/mcp".into(),
        auth: "header".into(),
        header_name: "X-Api-Key".into(),
        enabled: false,
        oauth_issuer: String::new(),
        oauth_redirect_uri: String::new(),
        created_ms: 6_000,
    }
}

fn tool(server_id: &str, position: u32, name: &str, hub_name: Option<&str>) -> McpToolRow {
    McpToolRow {
        server_id: server_id.into(),
        position,
        tool: name.into(),
        hub_name: hub_name.map(String::from),
        description: format!("The tool {name}."),
        input_schema: r#"{"type":"object","properties":{"q":{"type":"string"}}}"#.into(),
        read_only: position.is_multiple_of(2),
        listed_ms: 7_000,
    }
}

fn state(organization_id: &str, workspace_id: &str, key: &str, value: &str) -> ToolStateRow {
    ToolStateRow {
        organization_id: organization_id.into(),
        workspace_id: workspace_id.into(),
        key: key.into(),
        state: value.into(),
        changed_ms: 8_000,
    }
}

/// The rows of `tool_state` as (organization, workspace, key, state), sorted:
/// the order of `tool_states` and the time of a change are not part of these tests.
fn states(store: &Store) -> Vec<(String, String, String, String)> {
    let mut rows: Vec<_> = store
        .tool_states()
        .expect("the tool states")
        .into_iter()
        .map(|row| (row.organization_id, row.workspace_id, row.key, row.state))
        .collect();
    rows.sort();
    rows
}

fn entry(organization_id: &str, workspace_id: &str, key: &str, value: &str) -> (String, String, String, String) {
    (organization_id.into(), workspace_id.into(), key.into(), value.into())
}

/// The hub names of the tools of one server, in their order.
fn hub_names(store: &Store, server_id: &str) -> Vec<Option<String>> {
    store
        .mcp_tools()
        .expect("the tools")
        .into_iter()
        .filter(|row| row.server_id == server_id)
        .map(|row| row.hub_name)
        .collect()
}

#[test]
fn e401_server_roundtrip() {
    let store = store();
    let local = stdio(NOTION, "notion");
    let remote = http(OTHER, "acme");
    assert_eq!(
        store.upsert_mcp_server(&local, false, 5_000).expect("a stdio server"),
        Vec::<String>::new()
    );
    assert_eq!(
        store.upsert_mcp_server(&remote, false, 6_000).expect("an http server"),
        Vec::<String>::new()
    );

    assert_eq!(store.mcp_server(NOTION).expect("read"), Some(local.clone()));
    assert_eq!(store.mcp_server(OTHER).expect("read"), Some(remote.clone()));
    assert_eq!(store.mcp_server(THIRD).expect("no row"), None);
    // By name: acme before notion.
    assert_eq!(store.mcp_servers().expect("every server"), [remote.clone(), local.clone()]);

    // A second upsert replaces every field of the row.
    let mut changed = local.clone();
    changed.command = vec!["uvx".into(), "acme-mcp".into()];
    changed.env_names = Vec::new();
    changed.enabled = false;
    store.upsert_mcp_server(&changed, false, 9_000).expect("a change");
    assert_eq!(store.mcp_server(NOTION).expect("read"), Some(changed.clone()));
    assert_eq!(store.mcp_servers().expect("every server"), [remote, changed]);
}

#[test]
fn e401_server_name_is_unique() {
    let store = store();
    store.upsert_mcp_server(&stdio(NOTION, "notion"), false, 5_000).expect("the first");
    let clash = http(OTHER, "notion");
    assert!(matches!(store.upsert_mcp_server(&clash, false, 6_000), Err(StoreError::Exists(_))));
    assert_eq!(store.mcp_server(OTHER).expect("read"), None);

    // Its own name again: fine. A rename onto another server's name: refused.
    store
        .upsert_mcp_server(&stdio(NOTION, "notion"), false, 7_000)
        .expect("its own name");
    store.upsert_mcp_server(&http(OTHER, "acme"), false, 8_000).expect("another name");
    assert!(matches!(
        store.upsert_mcp_server(&http(OTHER, "notion"), false, 9_000),
        Err(StoreError::Exists(_))
    ));
    assert_eq!(store.mcp_server(OTHER).expect("read").map(|row| row.name), Some("acme".to_string()));
}

#[test]
fn e401_tools_replace_in_order() {
    let store = store();
    store.upsert_mcp_server(&stdio(NOTION, "notion"), false, 5_000).expect("notion");
    store.upsert_mcp_server(&http(OTHER, "acme"), false, 5_000).expect("acme");
    assert_eq!(store.mcp_tools().expect("no tool yet"), Vec::<McpToolRow>::new());

    // In the order of the list of the server, not of the names.
    let first = vec![
        tool(NOTION, 0, "zeta", Some("notion__zeta")),
        tool(NOTION, 1, "alpha", Some("notion__alpha")),
        tool(NOTION, 2, "mid", Some("notion__mid")),
    ];
    let acme = vec![tool(OTHER, 0, "b", Some("acme__b")), tool(OTHER, 1, "a", Some("acme__a"))];
    store.replace_mcp_tools(OTHER, &acme).expect("tools of acme");
    store.replace_mcp_tools(NOTION, &first).expect("tools of notion");
    let mut all = first.clone();
    all.extend(acme.clone());
    assert_eq!(store.mcp_tools().expect("the tools"), all);

    // The next list replaces the old rows: a tool that went is gone, the order is new.
    let second = vec![
        tool(NOTION, 0, "mid", Some("notion__mid")),
        tool(NOTION, 1, "zeta", Some("notion__zeta")),
    ];
    store.replace_mcp_tools(NOTION, &second).expect("the next list");
    let mut all = second;
    all.extend(acme.clone());
    assert_eq!(store.mcp_tools().expect("the tools"), all);

    // An empty list removes every row of the server, and only of that one.
    store.replace_mcp_tools(NOTION, &[]).expect("an empty list");
    assert_eq!(store.mcp_tools().expect("the tools"), acme);
}

#[test]
fn e401_tool_with_no_hub_name() {
    let store = store();
    store.upsert_mcp_server(&stdio(NOTION, "notion"), false, 5_000).expect("a server");
    // Two tools left out of the hub (5.1 rule 4): the unique index allows many NULLs.
    let tools = vec![
        tool(NOTION, 0, "search", Some("notion__search")),
        tool(NOTION, 1, "", None),
        tool(NOTION, 2, "search!", None),
    ];
    store.replace_mcp_tools(NOTION, &tools).expect("replace");
    assert_eq!(store.mcp_tools().expect("the tools"), tools);
    assert_eq!(hub_names(&store, NOTION), [Some("notion__search".to_string()), None, None]);
}

#[test]
fn e401_tool_state_inherit_removes_row() {
    let (store, first) = store_with_organizations();
    store
        .set_tool_state(&state(&first, "", "server:notion", "off"))
        .expect("an organization row");
    store
        .set_tool_state(&state(&first, "ws-1", "hub:notion__search", "always"))
        .expect("a workspace row");
    store
        .set_tool_state(&state(WORK, "", "builtin:claude:WebSearch", "off"))
        .expect("another organization");
    assert_eq!(
        states(&store),
        [
            entry(&first, "", "server:notion", "off"),
            entry(&first, "ws-1", "hub:notion__search", "always"),
            entry(WORK, "", "builtin:claude:WebSearch", "off"),
        ]
    );
    // Every field comes back as written.
    let read = store.tool_states().expect("the tool states");
    assert!(read.contains(&state(&first, "ws-1", "hub:notion__search", "always")));

    // A second write of the same key replaces the row.
    let mut again = state(&first, "ws-1", "hub:notion__search", "on");
    again.changed_ms = 9_000;
    store.set_tool_state(&again).expect("replace");
    assert!(store.tool_states().expect("the tool states").contains(&again));
    assert_eq!(store.tool_states().expect("the tool states").len(), 3);

    // INHERIT removes the row; the same key of the organization row stays apart.
    store.remove_tool_state(&first, "ws-1", "hub:notion__search").expect("inherit");
    assert_eq!(
        states(&store),
        [
            entry(&first, "", "server:notion", "off"),
            entry(WORK, "", "builtin:claude:WebSearch", "off")
        ]
    );
    // No row: still Ok.
    store.remove_tool_state(&first, "ws-1", "hub:notion__search").expect("no row");
    store
        .remove_tool_state(SIDE, "", "server:notion")
        .expect("no row of that organization");
    store.remove_tool_state(&first, "", "server:notion").expect("the organization row");
    assert_eq!(states(&store), [entry(WORK, "", "builtin:claude:WebSearch", "off")]);
}

#[test]
fn e401_rename_server_renames_keys() {
    let (store, first) = store_with_organizations();
    store.upsert_mcp_server(&stdio(NOTION, "notion"), false, 5_000).expect("notion");
    store.upsert_mcp_server(&http(OTHER, "notionab"), false, 5_000).expect("notionab");
    store.upsert_mcp_server(&http(THIRD, "notion-2"), false, 5_000).expect("notion-2");
    store
        .replace_mcp_tools(
            NOTION,
            &[
                tool(NOTION, 0, "search", Some("notion__search")),
                tool(NOTION, 1, "x.y", Some("notion__x_y")),
                tool(NOTION, 2, "", None),
            ],
        )
        .expect("tools of notion");
    store
        .replace_mcp_tools(OTHER, &[tool(OTHER, 0, "c", Some("notionab__c"))])
        .expect("tools of notionab");
    let rows = [
        state(&first, "", "server:notion", "off"),
        state(&first, "", "hub:notion__search", "always"),
        state(WORK, "ws-1", "hub:notion__x_y", "off"),
        // Keys of other servers whose names start with "notion", and a built-in key.
        state(&first, "", "hub:notionab__c", "always"),
        state(&first, "", "server:notionab", "off"),
        state(&first, "", "server:notion-2", "off"),
        state(WORK, "", "hub:notion-2__a", "on"),
        state(WORK, "", "builtin:claude:notion", "off"),
    ];
    for row in &rows {
        store.set_tool_state(row).expect("a tool state");
    }

    let mut renamed = stdio(NOTION, "wiki");
    renamed.created_ms = 5_000;
    assert_eq!(
        store.upsert_mcp_server(&renamed, false, 9_000).expect("rename"),
        Vec::<String>::new()
    );

    assert_eq!(store.mcp_server(NOTION).expect("read"), Some(renamed));
    // The first part of each hub name changes; the part after `__` stays; NULL stays NULL.
    assert_eq!(
        hub_names(&store, NOTION),
        [Some("wiki__search".to_string()), Some("wiki__x_y".to_string()), None]
    );
    assert_eq!(hub_names(&store, OTHER), [Some("notionab__c".to_string())]);
    let mut expected = vec![
        entry(&first, "", "server:wiki", "off"),
        entry(&first, "", "hub:wiki__search", "always"),
        entry(WORK, "ws-1", "hub:wiki__x_y", "off"),
        entry(&first, "", "hub:notionab__c", "always"),
        entry(&first, "", "server:notionab", "off"),
        entry(&first, "", "server:notion-2", "off"),
        entry(WORK, "", "hub:notion-2__a", "on"),
        entry(WORK, "", "builtin:claude:notion", "off"),
    ];
    expected.sort();
    assert_eq!(states(&store), expected);
}

#[test]
fn e401_reset_always_of_a_server() {
    let (store, first) = store_with_organizations();
    store.upsert_mcp_server(&http(NOTION, "notion"), false, 5_000).expect("notion");
    store.upsert_mcp_server(&http(OTHER, "notionab"), false, 5_000).expect("notionab");
    let rows = [
        state(&first, "", "hub:notion__search", "always"),
        state(&first, "ws-1", "hub:notion__create", "always"),
        state(&first, "", "hub:notion__delete", "off"),
        state(&first, "", "server:notion", "on"),
        state(SIDE, "ws-2", "hub:notion__search", "always"),
        // WORK has no `always` row of notion: an `off` one, and an `always` of another server.
        state(WORK, "", "hub:notion__search", "off"),
        state(WORK, "", "hub:notionab__c", "always"),
        state(WORK, "", "hub:run_agent", "always"),
    ];
    for row in &rows {
        store.set_tool_state(row).expect("a tool state");
    }

    let mut moved = http(NOTION, "notion");
    moved.url = "https://elsewhere.example.org/mcp".into();
    let mut changed = store.upsert_mcp_server(&moved, true, 9_000).expect("a new origin");
    changed.sort();
    // Each organization once, even with two rows that changed.
    let mut organizations = vec![first.clone(), SIDE.to_string()];
    organizations.sort();
    assert_eq!(changed, organizations);
    assert_eq!(store.mcp_server(NOTION).expect("read"), Some(moved.clone()));

    let mut expected = vec![
        entry(&first, "", "hub:notion__search", "on"),
        entry(&first, "ws-1", "hub:notion__create", "on"),
        entry(&first, "", "hub:notion__delete", "off"),
        entry(&first, "", "server:notion", "on"),
        entry(SIDE, "ws-2", "hub:notion__search", "on"),
        entry(WORK, "", "hub:notion__search", "off"),
        entry(WORK, "", "hub:notionab__c", "always"),
        entry(WORK, "", "hub:run_agent", "always"),
    ];
    expected.sort();
    assert_eq!(states(&store), expected);

    // No `always` row is left: nothing changes, no organization.
    assert_eq!(store.upsert_mcp_server(&moved, true, 10_000).expect("again"), Vec::<String>::new());
    // Without `reset_always` an `always` row stays.
    store.set_tool_state(&state(WORK, "", "hub:notion__x", "always")).expect("always");
    assert_eq!(
        store.upsert_mcp_server(&moved, false, 11_000).expect("no reset"),
        Vec::<String>::new()
    );
    assert!(states(&store).contains(&entry(WORK, "", "hub:notion__x", "always")));
}

#[test]
fn e401_remove_server_cascades_tools_and_keys() {
    let (store, first) = store_with_organizations();
    store.upsert_mcp_server(&stdio(NOTION, "notion"), false, 5_000).expect("notion");
    store.upsert_mcp_server(&http(OTHER, "notionab"), false, 5_000).expect("notionab");
    store
        .replace_mcp_tools(
            NOTION,
            &[tool(NOTION, 0, "search", Some("notion__search")), tool(NOTION, 1, "", None)],
        )
        .expect("tools of notion");
    let kept = vec![tool(OTHER, 0, "c", Some("notionab__c"))];
    store.replace_mcp_tools(OTHER, &kept).expect("tools of notionab");
    let rows = [
        state(&first, "", "server:notion", "off"),
        state(&first, "ws-1", "hub:notion__search", "always"),
        state(WORK, "", "hub:notion__gone", "off"),
        state(&first, "", "hub:notionab__c", "always"),
        state(&first, "", "server:notionab", "off"),
        state(&first, "", "server:notion-2", "off"),
        state(WORK, "", "builtin:claude:notion", "off"),
    ];
    for row in &rows {
        store.set_tool_state(row).expect("a tool state");
    }

    store.remove_mcp_server(NOTION).expect("remove");
    assert_eq!(store.mcp_server(NOTION).expect("read"), None);
    assert_eq!(store.mcp_servers().expect("every server").len(), 1);
    assert_eq!(store.mcp_tools().expect("the tools"), kept);
    let mut expected = vec![
        entry(&first, "", "hub:notionab__c", "always"),
        entry(&first, "", "server:notionab", "off"),
        entry(&first, "", "server:notion-2", "off"),
        entry(WORK, "", "builtin:claude:notion", "off"),
    ];
    expected.sort();
    assert_eq!(states(&store), expected);

    assert!(matches!(store.remove_mcp_server(NOTION), Err(StoreError::NotFound(_))));
}

/// Finding 14 of the second check: a hub name that leaves the list of its
/// server loses its "Always", so a later tool that takes the name does not
/// get it (5.1 rule 4).
#[test]
fn e401_tool_that_leaves_loses_always() {
    let (store, first) = store_with_organizations();
    store.upsert_mcp_server(&stdio(NOTION, "notion"), false, 5_000).expect("notion");
    store.upsert_mcp_server(&http(OTHER, "notionab"), false, 5_000).expect("notionab");
    store
        .replace_mcp_tools(
            NOTION,
            &[
                tool(NOTION, 0, "x.y", Some("notion__x_y")),
                tool(NOTION, 1, "search", Some("notion__search")),
            ],
        )
        .expect("the first list");
    let rows = [
        state(&first, "", "hub:notion__x_y", "always"),
        state(WORK, "ws-1", "hub:notion__x_y", "always"),
        state(SIDE, "", "hub:notion__x_y", "off"),
        state(&first, "", "hub:notion__search", "always"),
        // A key of another server whose name starts with the same letters.
        state(&first, "", "hub:notionab__x_y", "always"),
    ];
    for row in &rows {
        store.set_tool_state(row).expect("a tool state");
    }

    // `x.y` leaves the list.
    store
        .replace_mcp_tools(NOTION, &[tool(NOTION, 0, "search", Some("notion__search"))])
        .expect("the second list");
    let mut expected = vec![
        entry(&first, "", "hub:notion__x_y", "on"),
        entry(WORK, "ws-1", "hub:notion__x_y", "on"),
        entry(SIDE, "", "hub:notion__x_y", "off"),
        entry(&first, "", "hub:notion__search", "always"),
        entry(&first, "", "hub:notionab__x_y", "always"),
    ];
    expected.sort();
    assert_eq!(states(&store), expected);
}

#[test]
fn e401_oauth_client_columns() {
    let store = store();
    let mut row = http(NOTION, "notion");
    row.auth = "oauth".into();
    row.header_name = String::new();
    store.upsert_mcp_server(&row, false, 5_000).expect("a server");
    store
        .set_oauth_client(NOTION, "https://auth.example.com", "http://127.0.0.1:49152/callback")
        .expect("the client");
    let read = store.mcp_server(NOTION).expect("read").expect("the row");
    assert_eq!(read.oauth_issuer, "https://auth.example.com");
    assert_eq!(read.oauth_redirect_uri, "http://127.0.0.1:49152/callback");
    // Only these two columns change.
    row.oauth_issuer = read.oauth_issuer.clone();
    row.oauth_redirect_uri = read.oauth_redirect_uri.clone();
    assert_eq!(read, row);

    store.set_oauth_client(NOTION, "", "").expect("cleared");
    assert_eq!(
        store.mcp_server(NOTION).expect("read").map(|row| row.oauth_issuer),
        Some(String::new())
    );
    assert!(matches!(
        store.set_oauth_client(OTHER, "https://auth.example.com", "http://127.0.0.1:1/callback"),
        Err(StoreError::NotFound(_))
    ));
}

#[test]
fn e401_agent_tools_upsert() {
    let store = store();
    assert_eq!(store.agent_tools("claude").expect("no row"), None);
    let tools: Vec<String> = ["WebSearch", "Bash", "mcp__github__create_issue", "Read"].map(String::from).into();
    store.set_agent_tools("claude", &tools, 5_000).expect("a row");
    assert_eq!(store.agent_tools("claude").expect("read"), Some(tools));
    assert_eq!(store.agent_tools("codex").expect("another family"), None);

    // A second report replaces the list, in its new order.
    let newer: Vec<String> = ["Read", "Bash"].map(String::from).into();
    store.set_agent_tools("claude", &newer, 6_000).expect("replace");
    assert_eq!(store.agent_tools("claude").expect("read"), Some(newer.clone()));

    store.set_agent_tools("opencode", &[], 7_000).expect("an empty list");
    assert_eq!(store.agent_tools("opencode").expect("read"), Some(Vec::new()));
    assert_eq!(store.agent_tools("claude").expect("read"), Some(newer));
}

#[test]
fn e401_load_all_for_memory() {
    let (store, first) = store_with_organizations();
    // Made in an order that is not the order of the reads.
    let zulu = http(NOTION, "zulu");
    let alpha = stdio(THIRD, "alpha");
    let mike = http(OTHER, "mike");
    for row in [&zulu, &alpha, &mike] {
        store.upsert_mcp_server(row, false, 5_000).expect("a server");
    }
    let third_tools = vec![tool(THIRD, 0, "b", Some("alpha__b")), tool(THIRD, 1, "a", Some("alpha__a"))];
    let notion_tools = vec![
        tool(NOTION, 0, "z", Some("zulu__z")),
        tool(NOTION, 1, "y", None),
        tool(NOTION, 2, "x", Some("zulu__x")),
    ];
    store.replace_mcp_tools(THIRD, &third_tools).expect("tools");
    store.replace_mcp_tools(NOTION, &notion_tools).expect("tools");
    let rows = vec![
        state(&first, "", "server:mike", "off"),
        state(WORK, "ws-9", "hub:zulu__z", "always"),
        state(SIDE, "", "builtin:opencode:websearch", "off"),
    ];
    for row in &rows {
        store.set_tool_state(row).expect("a tool state");
    }
    let claude: Vec<String> = ["Bash", "Read"].map(String::from).into();
    store.set_agent_tools("claude", &claude, 6_000).expect("agent tools");

    // Servers by name.
    assert_eq!(store.mcp_servers().expect("servers"), [alpha, mike, zulu]);
    // Tools by server_id, then position.
    let mut tools = notion_tools;
    tools.extend(third_tools);
    assert_eq!(store.mcp_tools().expect("tools"), tools);
    // Every tool state, with every field.
    let mut read = store.tool_states().expect("tool states");
    read.sort_by(|a, b| a.key.cmp(&b.key));
    let mut written = rows;
    written.sort_by(|a, b| a.key.cmp(&b.key));
    assert_eq!(read, written);
    assert_eq!(store.agent_tools("claude").expect("agent tools"), Some(claude));
}
