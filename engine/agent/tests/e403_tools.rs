//! Acceptance tests of card E403: hub names, the keys of the tool profile,
//! the tool list of a chat and the hub tools of a chat (CONTRACTS-4.md
//! sections 5.1, 5.2, 10.1 to 10.4, 13.1, 13.2 rule 3, 14.3, 16 and 18).

use std::collections::{HashMap, HashSet};

use pitwall_agent::tools::{
    ChatToolsInput, Family, HubTool, HubToolKind, ServerFacts, ToolKey, assign_hub_names, chat_tools, hub_name, is_model_name,
    offered_hub_tools, parse_key,
};
use pitwall_core::limits::{
    CHAT_TOOLS_MAX_BYTES, DEVICE_APPROVAL_WAIT, DEVICE_REPLY_MARGIN, DEVICE_RUN_DEFAULT_TIMEOUT, DEVICE_RUN_MAX_TIMEOUT, HUB_APPROVAL_WAIT,
    HUB_CALL_MAX, HUB_DESCRIPTION_MAX_BYTES, HUB_NAME_MAX, HUB_TOOLS_MAX, MCP_CALL_MAX, MCP_TOOL_SCHEMA_MAX_BYTES, RUN_AGENT_MAX,
    SUBAGENT_MODEL_MAX_BYTES, TOOL_DESCRIPTION_SHOW_BYTES, TOOL_KEY_MAX_BYTES,
};
use pitwall_protocol::pb;
use pitwall_store::McpToolRow;
use prost::Message;
use serde_json::{Value, json};
use sha2::{Digest, Sha256};

/// The D1 init frame with one agent MCP tool and one hub tool appended.
const FIXTURE: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/fixtures/p4/init-agent-mcp.json");

/// 5.1 step 3: the count of hex characters of the hash in a cut name.
const HASH_HEX: usize = 8;

const SCHEMA: &str = r#"{"type":"object","properties":{"q":{"type":"string"}}}"#;

/// 10.3, the fixed lists.
const CODEX: [&str; 9] = [
    "shell",
    "apply_patch",
    "web_search",
    "view_image",
    "image_generation",
    "browser_use",
    "computer_use",
    "sleep_tool",
    "tool_suggest",
];
const OPENCODE: [&str; 11] = [
    "bash",
    "read",
    "edit",
    "glob",
    "grep",
    "webfetch",
    "task",
    "todowrite",
    "websearch",
    "lsp",
    "skill",
];

// Section 18, `ToolEntry.why`.
const WHY_NOT_CONNECTED: &str = "The server is not connected.";
const WHY_SERVER_OFF: &str = "The server is off.";
const WHY_CLASH: &str = "Its name clashes with another tool of this server.";
const WHY_NO_NAME: &str = "It has no name.";
const WHY_SCHEMA_LARGE: &str = "Its input schema is too large.";
const WHY_SCHEMA_INVALID: &str = "Its input schema is not valid.";
const WHY_TOO_MANY: &str = "Too many tools: turn some off.";
const WHY_NESTED: &str = "A nested chat cannot start another agent.";
const WHY_NOT_YET: &str = "Bastion does not give this tool to this agent yet.";
/// 5.3, and the doc comment of `offered_hub_tools`.
const WHY_TOOL_OFF: &str = "This tool is off in Bastion.";

// ------------------------------------------------------------------ helpers

/// The first 8 hex characters (lower case) of the SHA-256 of `tool`.
fn hex8(tool: &str) -> String {
    let digest = Sha256::digest(tool.as_bytes());
    let hex: String = digest.iter().map(|byte| format!("{byte:02x}")).collect();
    hex[..HASH_HEX].to_string()
}

/// 5.1 step 3: the first characters of `joined`, `_`, and the hash of the tool as the server gave it.
fn cut_form(joined: &str, tool: &str) -> String {
    let head: String = joined.chars().take(HUB_NAME_MAX - 1 - HASH_HEX).collect();
    format!("{head}_{}", hex8(tool))
}

fn set(names: &[&str]) -> HashSet<String> {
    names.iter().map(|name| name.to_string()).collect()
}

fn strings(names: &[&str]) -> Vec<String> {
    names.iter().map(|name| name.to_string()).collect()
}

fn tool_row(position: u32, tool: &str, hub: Option<&str>, description: &str, schema: &str) -> McpToolRow {
    McpToolRow {
        server_id: "6f1c2d3e-0000-4000-8000-000000000001".into(),
        position,
        tool: tool.into(),
        hub_name: hub.map(str::to_string),
        description: description.into(),
        input_schema: schema.into(),
        read_only: false,
        listed_ms: 0,
    }
}

/// A server whose tools have clean names: the hub name is `<server>__<tool>`.
fn server(name: &str, state: pb::McpServerState, tools: &[&str]) -> ServerFacts {
    let rows = tools
        .iter()
        .enumerate()
        .map(|(place, tool)| {
            tool_row(
                place as u32,
                tool,
                Some(&format!("{name}__{tool}")),
                &format!("The tool {tool}."),
                SCHEMA,
            )
        })
        .collect();
    ServerFacts {
        name: name.into(),
        state,
        tools: rows,
    }
}

fn ready(name: &str, tools: &[&str]) -> ServerFacts {
    server(name, pb::McpServerState::Ready, tools)
}

/// A Claude chat that reported two built-in tools, with the registry of part 4.
fn claude() -> ChatToolsInput {
    ChatToolsInput {
        chat_id: "chat-1".into(),
        family: Some(Family::Claude),
        builtins: Some(strings(&["Bash", "Read"])),
        agents: vec![("claude".into(), "Claude Code".into())],
        outside: true,
        ..ChatToolsInput::default()
    }
}

fn codex() -> ChatToolsInput {
    ChatToolsInput {
        family: Some(Family::Codex),
        builtins: Some(strings(&CODEX)),
        ..claude()
    }
}

fn opencode() -> ChatToolsInput {
    ChatToolsInput {
        family: Some(Family::OpenCode),
        builtins: Some(strings(&OPENCODE)),
        ..claude()
    }
}

fn states(rows: &[(&str, pb::ToolState)]) -> HashMap<String, pb::ToolState> {
    rows.iter().map(|(key, state)| (key.to_string(), *state)).collect()
}

fn entry<'a>(list: &'a pb::ChatTools, key: &str) -> &'a pb::ToolEntry {
    list.tools
        .iter()
        .find(|row| row.key == key)
        .unwrap_or_else(|| panic!("a row {key} in {:#?}", keys_of(list)))
}

fn keys_of(list: &pb::ChatTools) -> Vec<&str> {
    list.tools.iter().map(|row| row.key.as_str()).collect()
}

/// The keys of the rows of tools, in order. `server:` rows (10.4 rule 2) are
/// left out: rule 1 does not place them.
fn tool_keys(list: &pb::ChatTools) -> Vec<&str> {
    keys_of(list).into_iter().filter(|key| !key.starts_with("server:")).collect()
}

fn hub_tool<'a>(tools: &'a [HubTool], name: &str) -> &'a HubTool {
    tools
        .iter()
        .find(|tool| tool.hub_name == name)
        .unwrap_or_else(|| panic!("a hub tool {name} in {tools:#?}"))
}

fn assert_not_offered(row: &pb::ToolEntry, why: &str) {
    assert!(!row.offered, "{} is not offered: {row:?}", row.key);
    assert_eq!(row.why, why, "{row:?}");
}

fn assert_offered(row: &pb::ToolEntry) {
    assert!(row.offered, "{} is offered: {row:?}", row.key);
    assert_eq!(row.why, "", "{row:?}");
}

/// The built-in list of the fixture, as the engine gives it (10.3: without
/// the names that start with `mcp__pitwall__`).
fn fixture_builtins() -> Vec<String> {
    let text = std::fs::read_to_string(FIXTURE).expect("the fixture init-agent-mcp.json");
    let frame: Value = serde_json::from_str(&text).expect("the fixture is JSON");
    frame["tools"]
        .as_array()
        .expect("tools is a list")
        .iter()
        .map(|name| name.as_str().expect("a tool name is a string").to_string())
        .filter(|name| !name.starts_with("mcp__pitwall__"))
        .collect()
}

/// A JSON object of exactly `len` bytes.
fn schema_of_len(len: usize) -> String {
    let head = r#"{"type":"object","description":""#;
    let tail = r#""}"#;
    let schema = format!("{head}{}{tail}", "a".repeat(len - head.len() - tail.len()));
    assert_eq!(schema.len(), len);
    schema
}

/// The longest prefix of `text` of at most `max` bytes that ends at a character border.
fn cut_at(text: &str, max: usize) -> &str {
    let mut end = max.min(text.len());
    while !text.is_char_boundary(end) {
        end -= 1;
    }
    &text[..end]
}

/// The bytes that one row adds to an encoded `ChatTools` (field 2, length-delimited).
fn row_field_len(row: &pb::ToolEntry) -> usize {
    let len = row.encoded_len();
    1 + prost::length_delimiter_len(len) + len
}

// ------------------------------------------------------------- hub names

#[test]
fn e403_hub_name_clean() {
    let none = HashSet::new();
    assert_eq!(hub_name("github", "create_issue", &none).as_deref(), Some("github__create_issue"));
    assert_eq!(hub_name("github", "create-Issue2", &none).as_deref(), Some("github__create-Issue2"));
    // Each character that is not A-Z, a-z, 0-9, `_` or `-` becomes one `_`.
    assert_eq!(
        hub_name("github", "create.issue/v2 é-x_y", &none).as_deref(),
        Some("github__create_issue_v2__-x_y")
    );
    assert_eq!(hub_name("notion", "a😀b", &none).as_deref(), Some("notion__a_b"));
    assert_eq!(hub_name("notion", "search:pages", &none).as_deref(), Some("notion__search_pages"));
    assert_eq!(hub_name("my-srv", "x", &none).as_deref(), Some("my-srv__x"));
}

#[test]
fn e403_hub_name_cut_with_hash() {
    let none = HashSet::new();
    let joint = "notion__".len();

    // At the limit: no cut.
    let tool = "a".repeat(HUB_NAME_MAX - joint);
    let joined = format!("notion__{tool}");
    assert_eq!(joined.len(), HUB_NAME_MAX);
    assert_eq!(hub_name("notion", &tool, &none), Some(joined));

    // One past it: the first characters, `_`, and the hash.
    let tool = "a".repeat(HUB_NAME_MAX - joint + 1);
    let joined = format!("notion__{tool}");
    let name = hub_name("notion", &tool, &none).expect("a long name is cut, not left out");
    assert_eq!(name, cut_form(&joined, &tool));
    assert_eq!(name.len(), HUB_NAME_MAX);
    assert!(name.starts_with(&joined[..HUB_NAME_MAX - 1 - HASH_HEX]), "{name}");

    // The hash is of the name as the server gave it, not of the cleaned one.
    let tool = "find.pages.in.the.workspace.of.the.owner.by.title";
    let cleaned = tool.replace('.', "_");
    let joined = format!("notion__{cleaned}");
    assert!(joined.len() > HUB_NAME_MAX);
    let name = hub_name("notion", tool, &none).expect("a cut name");
    assert_eq!(name, cut_form(&joined, tool));
    assert_ne!(name, cut_form(&joined, &cleaned));
    assert_eq!(name.len(), HUB_NAME_MAX);

    // Characters, not bytes: 60 `é` are 60 `_`.
    let tool = "é".repeat(60);
    let joined = format!("notion__{}", "_".repeat(60));
    let name = hub_name("notion", &tool, &none).expect("a cut name");
    assert_eq!(name, cut_form(&joined, &tool));
    assert!(name.is_ascii() && name.len() == HUB_NAME_MAX, "{name}");

    // Two long names with the same start differ by their hash.
    let first = format!("{}_one", "b".repeat(HUB_NAME_MAX));
    let second = format!("{}_two", "b".repeat(HUB_NAME_MAX));
    assert_ne!(hub_name("notion", &first, &none), hub_name("notion", &second, &none));
}

#[test]
fn e403_hub_name_clash_in_one_server() {
    // A short name that is taken gets the form of step 3: all of it, `_`, the hash.
    let taken = set(&["srv__x_y"]);
    assert_eq!(hub_name("srv", "x.y", &taken), Some(format!("srv__x_y_{}", hex8("x.y"))));

    // Still taken: left out.
    let taken = set(&["srv__x_y", &format!("srv__x_y_{}", hex8("x.y"))]);
    assert_eq!(hub_name("srv", "x.y", &taken), None);

    // A long name whose cut form is taken: left out.
    let tool = "c".repeat(HUB_NAME_MAX);
    let cut = cut_form(&format!("srv__{tool}"), &tool);
    assert_eq!(hub_name("srv", &tool, &set(&[&cut])), None);

    // A long name whose first 41 characters match a taken short name keeps its cut form.
    let head = cut.chars().take(HUB_NAME_MAX - 1 - HASH_HEX).collect::<String>();
    assert_eq!(hub_name("srv", &tool, &set(&[&head])), Some(cut.clone()));

    // The whole list, in its order.
    let names = assign_hub_names("srv", &strings(&["x_y", "x.y", "x y", "z"]), &HashMap::new());
    assert_eq!(
        names,
        vec![
            Some("srv__x_y".to_string()),
            Some(format!("srv__x_y_{}", hex8("x.y"))),
            Some(format!("srv__x_y_{}", hex8("x y"))),
            Some("srv__z".to_string()),
        ]
    );
}

#[test]
fn e403_hub_name_empty_is_left_out() {
    assert_eq!(hub_name("srv", "", &HashSet::new()), None);
    assert_eq!(
        assign_hub_names("srv", &strings(&["", "a", ""]), &HashMap::new()),
        vec![None, Some("srv__a".to_string()), None]
    );

    // The panel shows a tool that was left out, with offered false.
    let mut input = claude();
    input.servers = vec![ServerFacts {
        name: "srv".into(),
        state: pb::McpServerState::Ready,
        tools: vec![
            tool_row(0, "a", Some("srv__a"), "A.", SCHEMA),
            tool_row(1, "", None, "Nameless.", SCHEMA),
            tool_row(2, "a.", None, "Clashes.", SCHEMA),
        ],
    }];
    let list = chat_tools(&input);
    let rows: Vec<&pb::ToolEntry> = list
        .tools
        .iter()
        .filter(|row| row.origin() == pb::ToolOrigin::Outside && row.server == "srv")
        .collect();
    assert_eq!(rows.len(), 3, "{rows:#?}");
    assert_eq!(rows[0].key, "hub:srv__a");
    assert_offered(rows[0]);
    assert_not_offered(rows[1], WHY_NO_NAME);
    assert_not_offered(rows[2], WHY_CLASH);

    // Neither is a hub tool: the agent cannot call them.
    let tools = offered_hub_tools(&input);
    let outside: Vec<&str> = tools
        .iter()
        .filter(|tool| matches!(tool.kind, HubToolKind::Outside { .. }))
        .map(|t| t.hub_name.as_str())
        .collect();
    assert_eq!(outside, vec!["srv__a"]);
}

#[test]
fn e403_hub_name_stays_when_the_order_changes() {
    let first = assign_hub_names("srv", &strings(&["x_y", "x.y"]), &HashMap::new());
    let cut = format!("srv__x_y_{}", hex8("x.y"));
    assert_eq!(first, vec![Some("srv__x_y".to_string()), Some(cut.clone())]);

    // The server lists them the other way round: each keeps its name.
    let before: HashMap<String, String> = [("x_y".to_string(), "srv__x_y".to_string()), ("x.y".to_string(), cut.clone())].into();
    assert_eq!(
        assign_hub_names("srv", &strings(&["x.y", "x_y"]), &before),
        vec![Some(cut.clone()), Some("srv__x_y".to_string())]
    );

    // `x.y` came first and got the short name; `x_y` is new and comes before it now.
    let before: HashMap<String, String> = [("x.y".to_string(), "srv__x_y".to_string())].into();
    assert_eq!(
        assign_hub_names("srv", &strings(&["x_y", "x.y"]), &before),
        vec![Some(format!("srv__x_y_{}", hex8("x_y"))), Some("srv__x_y".to_string())]
    );

    // A tool that is gone from the list changes nothing.
    let before: HashMap<String, String> = [("gone".to_string(), "srv__gone".to_string())].into();
    assert_eq!(assign_hub_names("srv", &strings(&["a"]), &before), vec![Some("srv__a".to_string())]);
}

// --------------------------------------------------------------- keys

#[test]
fn e403_parse_key() {
    let builtin = |family, name: &str| {
        Some(ToolKey::Builtin {
            family,
            name: name.to_string(),
        })
    };
    assert_eq!(parse_key("builtin:claude:WebSearch"), builtin(Family::Claude, "WebSearch"));
    assert_eq!(
        parse_key("builtin:claude:mcp__github__create_issue"),
        builtin(Family::Claude, "mcp__github__create_issue")
    );
    assert_eq!(parse_key("builtin:codex:apply_patch"), builtin(Family::Codex, "apply_patch"));
    assert_eq!(parse_key("builtin:opencode:websearch"), builtin(Family::OpenCode, "websearch"));
    assert_eq!(parse_key("hub:run_agent"), Some(ToolKey::Hub("run_agent".into())));
    assert_eq!(parse_key("hub:notion__search"), Some(ToolKey::Hub("notion__search".into())));
    assert_eq!(parse_key("server:notion"), Some(ToolKey::Server("notion".into())));

    for key in [
        "",
        "notion",
        "tool:x",
        "builtin:gemini:x",
        "builtin:Claude:Bash",
        "builtin:claude:",
        "builtin:claude",
        "builtin:claude:a b",
        "builtin:claude:a,b",
        "builtin:claude:a.b",
        "builtin:claude:é",
        "hub:",
        "server:",
    ] {
        assert_eq!(parse_key(key), None, "{key:?}");
    }

    let at_limit = format!("hub:{}", "a".repeat(TOOL_KEY_MAX_BYTES - "hub:".len()));
    assert_eq!(
        parse_key(&at_limit),
        Some(ToolKey::Hub("a".repeat(TOOL_KEY_MAX_BYTES - "hub:".len())))
    );
    let past = format!("{at_limit}a");
    assert_eq!(parse_key(&past), None);
}

#[test]
fn e403_model_name_rule() {
    for model in ["", "opus", "claude-sonnet-4-5", "anthropic/claude-haiku", "gpt-5.1", "a-"] {
        assert!(is_model_name(model), "{model:?} is a model name");
    }
    assert!(is_model_name(&"a".repeat(SUBAGENT_MODEL_MAX_BYTES)));
    assert!(!is_model_name(&"a".repeat(SUBAGENT_MODEL_MAX_BYTES + 1)));
    // Bytes, not characters.
    assert!(is_model_name(&"é".repeat(SUBAGENT_MODEL_MAX_BYTES / 2)));
    assert!(!is_model_name(&format!("{}a", "é".repeat(SUBAGENT_MODEL_MAX_BYTES / 2))));
    for model in [
        "-x",
        "--dangerously-skip-permissions",
        "a b",
        " opus",
        "opus\n",
        "a\tb",
        "a\u{7f}",
        "a\u{0}b",
        "\u{1b}[0m",
    ] {
        assert!(!is_model_name(model), "{model:?} is not a model name");
    }
}

#[test]
fn e403_builtin_name_with_a_comma_has_no_key() {
    assert_eq!(parse_key("builtin:claude:Web,Search"), None);
    assert_eq!(parse_key("builtin:claude:Web Search"), None);

    let mut input = claude();
    input.builtins = Some(strings(&["Bash", "Web,Search", "Bad Name", "Read"]));
    input.organization = states(&[("builtin:claude:Web,Search", pb::ToolState::Off)]);
    let list = chat_tools(&input);
    let builtins: Vec<&str> = list
        .tools
        .iter()
        .filter(|row| row.origin() == pb::ToolOrigin::BuiltIn)
        .map(|row| row.name.as_str())
        .collect();
    assert_eq!(builtins, vec!["Bash", "Read"]);
    assert!(
        list.tools
            .iter()
            .all(|row| !row.key.contains(',') && !row.key.contains(' ') && !row.name.contains(',')),
        "{:#?}",
        keys_of(&list)
    );
}

// ------------------------------------------------------- state and rows

#[test]
fn e403_state_workspace_then_organization_then_default() {
    let mut input = claude();
    input.builtins = Some(strings(&["Bash", "Read", "Write"]));
    input.servers = vec![ready("notion", &["search"])];
    input.organization = states(&[
        ("builtin:claude:Bash", pb::ToolState::Off),
        ("builtin:claude:Read", pb::ToolState::Off),
        ("hub:run_agent", pb::ToolState::Always),
        ("hub:notion__search", pb::ToolState::Always),
    ]);
    input.workspace = states(&[
        ("builtin:claude:Read", pb::ToolState::On),
        ("hub:notion__search", pb::ToolState::On),
    ]);
    let list = chat_tools(&input);

    let check = |key: &str, state: pb::ToolState, scope: pb::ToolScope| {
        let row = entry(&list, key);
        assert_eq!((row.state(), row.scope()), (state, scope), "{row:?}");
    };
    check("builtin:claude:Bash", pb::ToolState::Off, pb::ToolScope::Organization);
    check("builtin:claude:Read", pb::ToolState::On, pb::ToolScope::Workspace);
    check("builtin:claude:Write", pb::ToolState::On, pb::ToolScope::Default);
    check("hub:run_agent", pb::ToolState::Always, pb::ToolScope::Organization);
    check("hub:notion__search", pb::ToolState::On, pb::ToolScope::Workspace);
    check("hub:workspace_info", pb::ToolState::On, pb::ToolScope::Default);

    // `asks`: an outside tool or run_agent in state ON.
    assert!(!entry(&list, "hub:run_agent").asks);
    assert!(entry(&list, "hub:notion__search").asks);
    assert!(!entry(&list, "hub:workspace_info").asks);
    assert!(!entry(&list, "builtin:claude:Write").asks);
}

#[test]
fn e403_server_off_wins() {
    let mut input = claude();
    input.servers = vec![ready("notion", &["search"])];
    input.organization = states(&[("server:notion", pb::ToolState::Off)]);
    input.workspace = states(&[("hub:notion__search", pb::ToolState::Always)]);
    let list = chat_tools(&input);
    let row = entry(&list, "hub:notion__search");
    assert_eq!(
        (row.state(), row.scope()),
        (pb::ToolState::Off, pb::ToolScope::Organization),
        "{row:?}"
    );
    assert!(!row.asks && !row.next_prompt, "{row:?}");

    let tools = offered_hub_tools(&input);
    let tool = hub_tool(&tools, "notion__search");
    assert!(!tool.offered && !tool.asks, "{tool:?}");
    assert_eq!(tool.why, WHY_TOOL_OFF);

    // The workspace turns the server on again: the state of the tool holds.
    input.workspace.insert("server:notion".into(), pb::ToolState::On);
    let list = chat_tools(&input);
    let row = entry(&list, "hub:notion__search");
    assert_eq!(
        (row.state(), row.scope()),
        (pb::ToolState::Always, pb::ToolScope::Workspace),
        "{row:?}"
    );
    assert_offered(row);
    let tools = offered_hub_tools(&input);
    let tool = hub_tool(&tools, "notion__search");
    assert!(tool.offered && !tool.asks && tool.why.is_empty(), "{tool:?}");
}

#[test]
fn e403_locked_keys() {
    let mut input = claude();
    input.servers = vec![ready("notion", &["search"])];
    let list = chat_tools(&input);
    let locked: Vec<&str> = list.tools.iter().filter(|row| row.locked).map(|row| row.key.as_str()).collect();
    assert_eq!(locked, vec!["hub:workspace_info"]);

    let list = chat_tools(&codex());
    let locked: Vec<&str> = list.tools.iter().filter(|row| row.locked).map(|row| row.key.as_str()).collect();
    assert_eq!(locked, vec!["builtin:codex:apply_patch", "hub:workspace_info"]);
    assert!(!entry(&list, "builtin:codex:shell").locked);

    let list = chat_tools(&opencode());
    let locked: Vec<&str> = list.tools.iter().filter(|row| row.locked).map(|row| row.key.as_str()).collect();
    assert_eq!(locked, vec!["hub:workspace_info"]);
}

#[test]
fn e403_rows_in_order() {
    let mut builtins = fixture_builtins();
    builtins.insert(1, "mcp__zeta__ping".into());
    builtins.push("mcp__github__add_label".into());
    let mut input = claude();
    input.builtins = Some(builtins.clone());
    input.devices = vec![("Mac mini".into(), true)];
    input.servers = vec![ready("alpha", &["zed", "beta"]), ready("notion", &["search"])];
    let list = chat_tools(&input);
    assert_eq!(list.chat_id, "chat-1");
    assert!(list.builtin_known && !list.cut, "{list:?}");

    let plain: Vec<&String> = builtins.iter().filter(|name| !name.starts_with("mcp__")).collect();
    assert_eq!(plain.len(), 29, "the D1 frame reports 29 built-in tools");
    let mut expected: Vec<String> = plain.iter().map(|name| format!("builtin:claude:{name}")).collect();
    for name in ["mcp__github__add_label", "mcp__github__create_issue", "mcp__zeta__ping"] {
        expected.push(format!("builtin:claude:{name}"));
    }
    for key in [
        "hub:workspace_info",
        "hub:run_agent",
        "hub:device_run",
        "hub:alpha__zed",
        "hub:alpha__beta",
        "hub:notion__search",
    ] {
        expected.push(key.to_string());
    }
    assert_eq!(tool_keys(&list), expected);
    assert!(
        list.tools
            .iter()
            .all(|row| !row.name.starts_with("mcp__pitwall__") || row.key.starts_with("hub:"))
    );

    let row = entry(&list, "builtin:claude:Task");
    assert_eq!(
        (row.name.as_str(), row.origin(), row.server.as_str()),
        ("Task", pb::ToolOrigin::BuiltIn, "")
    );
    assert_eq!(row.description, "");
    assert_offered(row);
    for (name, server) in [
        ("mcp__github__create_issue", "github"),
        ("mcp__github__add_label", "github"),
        ("mcp__zeta__ping", "zeta"),
    ] {
        let row = entry(&list, &format!("builtin:claude:{name}"));
        assert_eq!(
            (row.name.as_str(), row.origin(), row.server.as_str()),
            (name, pb::ToolOrigin::AgentMcp, server),
            "{row:?}"
        );
    }
    for tool in ["workspace_info", "run_agent", "device_run"] {
        let row = entry(&list, &format!("hub:{tool}"));
        assert_eq!(row.name, format!("mcp__pitwall__{tool}"));
        assert_eq!((row.origin(), row.server.as_str()), (pb::ToolOrigin::Engine, ""), "{row:?}");
        assert_offered(row);
    }
    let row = entry(&list, "hub:alpha__zed");
    assert_eq!(row.name, "mcp__pitwall__alpha__zed");
    assert_eq!((row.origin(), row.server.as_str()), (pb::ToolOrigin::Outside, "alpha"));
    assert_eq!(row.description, "The tool zed.");
    assert_eq!((row.state(), row.scope()), (pb::ToolState::On, pb::ToolScope::Default));
    assert!(row.asks && !row.locked && row.next_prompt, "{row:?}");
    assert_offered(row);
}

#[test]
fn e403_not_offered_reasons() {
    let mut input = claude();
    input.nested = true;
    input.servers = vec![
        server("a-off", pb::McpServerState::Off, &["t"]),
        server("b-connecting", pb::McpServerState::Connecting, &["t"]),
        server("c-login", pb::McpServerState::NeedsLogin, &["t"]),
        server("d-failed", pb::McpServerState::Failed, &["t"]),
        ServerFacts {
            name: "e-ready".into(),
            state: pb::McpServerState::Ready,
            tools: vec![
                tool_row(
                    0,
                    "big",
                    Some("e-ready__big"),
                    "Big.",
                    &schema_of_len(MCP_TOOL_SCHEMA_MAX_BYTES + 1),
                ),
                tool_row(1, "array", Some("e-ready__array"), "Array.", "[]"),
                tool_row(2, "text", Some("e-ready__text"), "Text.", "not json"),
                tool_row(3, "edge", Some("e-ready__edge"), "Edge.", &schema_of_len(MCP_TOOL_SCHEMA_MAX_BYTES)),
                tool_row(4, "dup", None, "Dup.", SCHEMA),
                tool_row(5, "", None, "Nameless.", SCHEMA),
            ],
        },
    ];
    let list = chat_tools(&input);
    assert_not_offered(entry(&list, "hub:a-off__t"), WHY_SERVER_OFF);
    assert_not_offered(entry(&list, "hub:b-connecting__t"), WHY_NOT_CONNECTED);
    assert_not_offered(entry(&list, "hub:c-login__t"), WHY_NOT_CONNECTED);
    assert_not_offered(entry(&list, "hub:d-failed__t"), WHY_NOT_CONNECTED);
    assert_not_offered(entry(&list, "hub:e-ready__big"), WHY_SCHEMA_LARGE);
    assert_not_offered(entry(&list, "hub:e-ready__array"), WHY_SCHEMA_INVALID);
    assert_not_offered(entry(&list, "hub:e-ready__text"), WHY_SCHEMA_INVALID);
    assert_offered(entry(&list, "hub:e-ready__edge"));
    assert_not_offered(entry(&list, "hub:run_agent"), WHY_NESTED);
    assert_offered(entry(&list, "hub:workspace_info"));
    let ready: Vec<&pb::ToolEntry> = list
        .tools
        .iter()
        .filter(|row| row.origin() == pb::ToolOrigin::Outside && row.server == "e-ready")
        .collect();
    assert_eq!(ready.len(), 6, "{ready:#?}");
    assert_not_offered(ready[4], WHY_CLASH);
    assert_not_offered(ready[5], WHY_NO_NAME);
    // A tool left out of the hub has no key, and is locked: no switch (finding 19 of the second check).
    for row in &ready[4..] {
        assert!(row.key.is_empty() && row.locked, "{row:?}");
    }

    let tools = offered_hub_tools(&input);
    // The connection does not count for the hub (10.4 rule 3): the call gets 6.5 rule 2.
    for name in ["b-connecting__t", "c-login__t", "d-failed__t"] {
        let tool = hub_tool(&tools, name);
        assert!(tool.offered && tool.why.is_empty(), "{tool:?}");
    }
    for (name, why) in [
        ("a-off__t", WHY_SERVER_OFF),
        ("e-ready__big", WHY_SCHEMA_LARGE),
        ("e-ready__array", WHY_SCHEMA_INVALID),
        ("e-ready__text", WHY_SCHEMA_INVALID),
        ("run_agent", WHY_NESTED),
    ] {
        let tool = hub_tool(&tools, name);
        assert!(!tool.offered, "{tool:?}");
        assert_eq!(tool.why, why, "{name}");
    }
    let edge = hub_tool(&tools, "e-ready__edge");
    assert!(edge.offered && edge.why.is_empty(), "{edge:?}");
    assert!(edge.input_schema.is_object());

    // A Claude chat that never reported its tools.
    input.builtins = None;
    assert!(!chat_tools(&input).builtin_known);
}

#[test]
fn e403_outside_false_not_offered() {
    let mut input = codex();
    input.outside = false;
    input.devices = vec![("Mac mini".into(), true)];
    input.servers = vec![ready("notion", &["search"])];
    let list = chat_tools(&input);
    assert_not_offered(entry(&list, "hub:notion__search"), WHY_NOT_YET);
    assert_not_offered(entry(&list, "hub:run_agent"), WHY_NOT_YET);
    assert_offered(entry(&list, "hub:workspace_info"));
    assert_offered(entry(&list, "hub:device_run"));
    assert_offered(entry(&list, "builtin:codex:shell"));

    let tools = offered_hub_tools(&input);
    for name in ["notion__search", "run_agent"] {
        let tool = hub_tool(&tools, name);
        assert!(!tool.offered, "{tool:?}");
        assert_eq!(tool.why, WHY_NOT_YET);
    }
    assert!(hub_tool(&tools, "workspace_info").offered);
    assert!(hub_tool(&tools, "device_run").offered);

    // E417 sets it true.
    input.outside = true;
    assert_offered(entry(&chat_tools(&input), "hub:notion__search"));
}

#[test]
fn e403_too_many_tools() {
    let names: Vec<String> = (0..HUB_TOOLS_MAX).map(|n| format!("t{n:03}")).collect();
    let refs: Vec<&str> = names.iter().map(String::as_str).collect();
    let mut input = claude();
    input.servers = vec![ready("big", &refs)];

    // workspace_info and run_agent come first, so the last two outside tools are over.
    let tools = offered_hub_tools(&input);
    assert_eq!(tools.len(), HUB_TOOLS_MAX + 2);
    assert_eq!(tools.iter().filter(|tool| tool.offered).count(), HUB_TOOLS_MAX);
    let last = &names[HUB_TOOLS_MAX - 1];
    let before_last = &names[HUB_TOOLS_MAX - 2];
    let third = &names[HUB_TOOLS_MAX - 3];
    for name in [before_last, last] {
        let tool = hub_tool(&tools, &format!("big__{name}"));
        assert!(!tool.offered, "{tool:?}");
        assert_eq!(tool.why, WHY_TOO_MANY);
    }
    assert!(hub_tool(&tools, &format!("big__{third}")).offered);
    assert!(hub_tool(&tools, "workspace_info").offered && hub_tool(&tools, "run_agent").offered);

    let list = chat_tools(&input);
    assert_not_offered(entry(&list, &format!("hub:big__{last}")), WHY_TOO_MANY);
    assert_not_offered(entry(&list, &format!("hub:big__{before_last}")), WHY_TOO_MANY);
    assert_offered(entry(&list, &format!("hub:big__{third}")));

    // A tool turned off does not count.
    input.workspace = states(&[("hub:big__t000", pb::ToolState::Off)]);
    let tools = offered_hub_tools(&input);
    assert_eq!(tools.iter().filter(|tool| tool.offered).count(), HUB_TOOLS_MAX);
    assert_eq!(hub_tool(&tools, "big__t000").why, WHY_TOOL_OFF);
    assert!(hub_tool(&tools, &format!("big__{before_last}")).offered);
    let tool = hub_tool(&tools, &format!("big__{last}"));
    assert!(!tool.offered && tool.why == WHY_TOO_MANY, "{tool:?}");
    let list = chat_tools(&input);
    assert_offered(entry(&list, &format!("hub:big__{before_last}")));
    assert_not_offered(entry(&list, &format!("hub:big__{last}")), WHY_TOO_MANY);
}

#[test]
fn e403_cut_at_budget() {
    // Small: nothing is cut.
    let mut input = claude();
    input.servers = vec![ready("notion", &["search"])];
    let list = chat_tools(&input);
    assert!(!list.cut, "{list:?}");

    // Ten servers of 200 tools, each row with a long description: far above the budget.
    let long = "d".repeat(TOOL_DESCRIPTION_SHOW_BYTES * 2);
    let mut expected = vec![
        "builtin:claude:Bash".to_string(),
        "hub:workspace_info".to_string(),
        "hub:run_agent".to_string(),
    ];
    input.builtins = Some(strings(&["Bash"]));
    input.servers = (0..10)
        .map(|s| {
            let name = format!("s{s:02}");
            let tools = (0..200)
                .map(|t| {
                    let tool = format!("t{t:03}");
                    expected.push(format!("hub:{name}__{tool}"));
                    tool_row(t, &tool, Some(&format!("{name}__{tool}")), &long, SCHEMA)
                })
                .collect();
            ServerFacts {
                name,
                state: pb::McpServerState::Failed,
                tools,
            }
        })
        .collect();
    let list = chat_tools(&input);
    assert!(list.cut, "rows were left out");
    assert!(list.builtin_known);
    let size = list.encoded_len();
    assert!(size <= CHAT_TOOLS_MAX_BYTES, "{size}");

    // Rows from the end are left out: what stays is the start of the list.
    let kept = tool_keys(&list);
    assert!(kept.len() < expected.len());
    assert_eq!(kept, expected[..kept.len()].iter().map(String::as_str).collect::<Vec<_>>());
    // And no more than needed: one more row of the largest kind would pass the budget.
    let largest = list.tools.iter().map(row_field_len).max().expect("rows");
    assert!(size + largest > CHAT_TOOLS_MAX_BYTES, "{size} + {largest}");
}

#[test]
fn e403_description_show_cut() {
    let exact = "a".repeat(TOOL_DESCRIPTION_SHOW_BYTES);
    let long = "a".repeat(TOOL_DESCRIPTION_SHOW_BYTES + 88);
    // The border falls inside an `é`.
    let wide = format!("a{}", "é".repeat(TOOL_DESCRIPTION_SHOW_BYTES));
    let mut input = claude();
    input.servers = vec![ServerFacts {
        name: "notion".into(),
        state: pb::McpServerState::Ready,
        tools: vec![
            tool_row(0, "exact", Some("notion__exact"), &exact, SCHEMA),
            tool_row(1, "long", Some("notion__long"), &long, SCHEMA),
            tool_row(2, "wide", Some("notion__wide"), &wide, SCHEMA),
            tool_row(3, "short", Some("notion__short"), "Search pages.", SCHEMA),
        ],
    }];
    let list = chat_tools(&input);
    assert_eq!(entry(&list, "hub:notion__exact").description, exact);
    assert_eq!(entry(&list, "hub:notion__long").description, long[..TOOL_DESCRIPTION_SHOW_BYTES]);
    let shown = &entry(&list, "hub:notion__wide").description;
    assert_eq!(shown, cut_at(&wide, TOOL_DESCRIPTION_SHOW_BYTES));
    assert_eq!(shown.len(), TOOL_DESCRIPTION_SHOW_BYTES - 1);
    assert_eq!(entry(&list, "hub:notion__short").description, "Search pages.");
}

#[test]
fn e403_hub_description_cut() {
    let prefix = "[notion] ";
    let exact = "a".repeat(HUB_DESCRIPTION_MAX_BYTES - prefix.len());
    let long = "a".repeat(HUB_DESCRIPTION_MAX_BYTES);
    let wide = "é".repeat(HUB_DESCRIPTION_MAX_BYTES);
    let mut input = claude();
    input.servers = vec![ServerFacts {
        name: "notion".into(),
        state: pb::McpServerState::Ready,
        tools: vec![
            tool_row(0, "exact", Some("notion__exact"), &exact, SCHEMA),
            tool_row(1, "long", Some("notion__long"), &long, SCHEMA),
            tool_row(2, "wide", Some("notion__wide"), &wide, SCHEMA),
            tool_row(3, "search.pages", Some("notion__search_pages"), "Search pages.", SCHEMA),
        ],
    }];
    let tools = offered_hub_tools(&input);

    let tool = hub_tool(&tools, "notion__exact");
    assert_eq!(tool.description, format!("{prefix}{exact}"));
    assert_eq!(tool.description.len(), HUB_DESCRIPTION_MAX_BYTES);
    let tool = hub_tool(&tools, "notion__long");
    assert_eq!(
        tool.description,
        format!("{prefix}{}", &long[..HUB_DESCRIPTION_MAX_BYTES - prefix.len()])
    );
    let tool = hub_tool(&tools, "notion__wide");
    let whole = format!("{prefix}{wide}");
    assert_eq!(tool.description, cut_at(&whole, HUB_DESCRIPTION_MAX_BYTES));
    assert_eq!(tool.description.len(), HUB_DESCRIPTION_MAX_BYTES - 1);

    let tool = hub_tool(&tools, "notion__search_pages");
    assert_eq!(tool.description, "[notion] Search pages.");
    assert_eq!(
        tool.kind,
        HubToolKind::Outside {
            server: "notion".into(),
            tool: "search.pages".into()
        }
    );
    assert_eq!(
        tool.input_schema,
        serde_json::from_str::<Value>(SCHEMA).expect("the schema is JSON")
    );
    assert!(tool.offered && tool.asks && tool.why.is_empty(), "{tool:?}");
}

#[test]
fn e403_next_prompt_rows() {
    let mut input = claude();
    input.builtins = Some(strings(&["Bash", "Read", "mcp__github__create_issue"]));
    input.devices = vec![("Mac mini".into(), true)];
    input.servers = vec![ready("notion", &["search", "list", "pages"]), ready("zeta", &["x"])];
    input.organization = states(&[("builtin:claude:Read", pb::ToolState::Off), ("server:zeta", pb::ToolState::Off)]);
    input.workspace = states(&[
        ("builtin:claude:mcp__github__create_issue", pb::ToolState::Off),
        ("hub:notion__list", pb::ToolState::Off),
        ("hub:notion__pages", pb::ToolState::Always),
        ("hub:run_agent", pb::ToolState::Off),
    ]);
    let list = chat_tools(&input);
    for (key, next) in [
        ("builtin:claude:Bash", true),
        ("builtin:claude:Read", true),
        ("builtin:claude:mcp__github__create_issue", true),
        ("hub:workspace_info", true),
        ("hub:run_agent", false),
        ("hub:device_run", true),
        ("hub:notion__search", true),
        ("hub:notion__list", false),
        ("hub:notion__pages", true),
        ("hub:zeta__x", false),
    ] {
        assert_eq!(entry(&list, key).next_prompt, next, "{key}: {:?}", entry(&list, key));
    }
    // A `server:` row, when the list has one, follows the same rule.
    for (key, next) in [("server:zeta", false), ("server:notion", true)] {
        if let Some(row) = list.tools.iter().find(|row| row.key == key) {
            assert_eq!(row.next_prompt, next, "{row:?}");
        }
    }
}

#[test]
fn e403_claude_off_tools_stay_in_the_list() {
    let mut input = claude();
    input.organization = states(&[
        ("builtin:claude:WebSearch", pb::ToolState::Off),
        ("builtin:claude:Read", pb::ToolState::Off),
    ]);
    input.workspace = states(&[
        ("builtin:claude:Grep", pb::ToolState::Off),
        ("builtin:claude:Edit", pb::ToolState::On),
        ("builtin:codex:shell", pb::ToolState::Off),
    ]);
    let list = chat_tools(&input);
    let names: Vec<&str> = list
        .tools
        .iter()
        .filter(|row| matches!(row.origin(), pb::ToolOrigin::BuiltIn | pb::ToolOrigin::AgentMcp))
        .map(|row| row.name.as_str())
        .collect();
    // The reported ones in their order, then the ones that are OFF and no longer reported.
    assert_eq!(names[..2], ["Bash", "Read"]);
    let mut added = names[2..].to_vec();
    added.sort_unstable();
    assert_eq!(added, vec!["Grep", "WebSearch"]);
    for key in ["builtin:claude:WebSearch", "builtin:claude:Grep", "builtin:claude:Read"] {
        let row = entry(&list, key);
        assert_eq!(row.state(), pb::ToolState::Off, "{row:?}");
        assert!(row.next_prompt, "{row:?}");
    }
    assert!(
        list.tools
            .iter()
            .all(|row| row.key != "builtin:codex:shell" && row.key != "builtin:claude:Edit")
    );
}

#[test]
fn e403_nested_chat_has_no_run_agent() {
    let mut input = claude();
    input.nested = true;
    let tools = offered_hub_tools(&input);
    let tool = hub_tool(&tools, "run_agent");
    assert_eq!(tool.kind, HubToolKind::RunAgent);
    assert!(!tool.offered, "{tool:?}");
    assert_eq!(tool.why, WHY_NESTED);
    assert!(hub_tool(&tools, "workspace_info").offered);
    assert_not_offered(entry(&chat_tools(&input), "hub:run_agent"), WHY_NESTED);

    input.nested = false;
    let tools = offered_hub_tools(&input);
    assert!(hub_tool(&tools, "run_agent").offered);
    assert_offered(entry(&chat_tools(&input), "hub:run_agent"));
}

#[test]
fn e403_names_for_each_family() {
    assert_eq!(Family::of("claude", ""), Some(Family::Claude));
    assert_eq!(Family::of("codex", ""), Some(Family::Codex));
    assert_eq!(Family::of("acp", "opencode"), Some(Family::OpenCode));
    assert_eq!(Family::of("acp", ""), None);
    assert_eq!(Family::of("acp", "gemini"), None);
    assert_eq!(Family::of("opencode", "opencode"), None);
    assert_eq!(Family::of("", ""), None);
    assert_eq!(
        (Family::Claude.name(), Family::Codex.name(), Family::OpenCode.name()),
        ("claude", "codex", "opencode")
    );
    assert!(Family::Claude.builtins().is_empty());
    assert_eq!(Family::Codex.builtins(), CODEX);
    assert_eq!(Family::OpenCode.builtins(), OPENCODE);

    let servers = vec![ready("notion", &["search"])];
    for (input, prefix, family) in [
        (claude(), "mcp__pitwall__", "claude"),
        (codex(), "mcp__pitwall__", "codex"),
        (opencode(), "pitwall_", "opencode"),
    ] {
        let input = ChatToolsInput {
            servers: servers.clone(),
            ..input
        };
        let list = chat_tools(&input);
        assert!(list.builtin_known);
        let builtins: Vec<&str> = list
            .tools
            .iter()
            .filter(|row| row.origin() == pb::ToolOrigin::BuiltIn)
            .map(|row| row.key.as_str())
            .collect();
        let expected: Vec<String> = input
            .builtins
            .as_ref()
            .expect("a list")
            .iter()
            .map(|name| format!("builtin:{family}:{name}"))
            .collect();
        assert_eq!(builtins, expected);
        for tool in ["workspace_info", "run_agent", "notion__search"] {
            assert_eq!(entry(&list, &format!("hub:{tool}")).name, format!("{prefix}{tool}"), "{family}");
        }
        let first = &input.builtins.as_ref().expect("a list")[0];
        assert_eq!(entry(&list, &format!("builtin:{family}:{first}")).name, *first);
    }
}

#[test]
fn e403_offered_hub_tools_order_and_asks() {
    let mut input = claude();
    input.agents = vec![("claude".into(), "Claude Code".into()), ("opencode".into(), "OpenCode".into())];
    input.devices = vec![("Mac mini".into(), true)];
    input.servers = vec![ready("alpha", &["b", "a"]), ready("notion", &["search"])];
    input.organization = states(&[("hub:notion__search", pb::ToolState::Always)]);
    let tools = offered_hub_tools(&input);

    let names: Vec<&str> = tools.iter().map(|tool| tool.hub_name.as_str()).collect();
    assert_eq!(
        names,
        vec![
            "workspace_info",
            "run_agent",
            "device_run",
            "alpha__b",
            "alpha__a",
            "notion__search"
        ]
    );
    let kinds: Vec<&HubToolKind> = tools.iter().map(|tool| &tool.kind).collect();
    assert_eq!(
        kinds,
        vec![
            &HubToolKind::WorkspaceInfo,
            &HubToolKind::RunAgent,
            &HubToolKind::DeviceRun,
            &HubToolKind::Outside {
                server: "alpha".into(),
                tool: "b".into()
            },
            &HubToolKind::Outside {
                server: "alpha".into(),
                tool: "a".into()
            },
            &HubToolKind::Outside {
                server: "notion".into(),
                tool: "search".into()
            },
        ]
    );
    let asks: Vec<bool> = tools.iter().map(|tool| tool.asks).collect();
    assert_eq!(asks, vec![false, true, false, true, true, false]);
    assert!(tools.iter().all(|tool| tool.offered && tool.why.is_empty()), "{tools:#?}");
    assert_eq!(hub_tool(&tools, "alpha__b").description, "[alpha] The tool b.");

    // 13.1: the tool run_agent, with the agents of the registry.
    let run = hub_tool(&tools, "run_agent");
    assert_eq!(
        run.description,
        "Run another coding agent of Bastion in this workspace on one task, and get its last answer. \
         It works in the same files. Agents: claude (Claude Code), opencode (OpenCode)"
    );
    assert_eq!(
        run.input_schema,
        json!({"type":"object","properties":{
            "agent":{"type":"string","description":"The ID of an agent, for example \"opencode\"."},
            "model":{"type":"string","description":"A model of that agent. Leave it out for its default."},
            "task":{"type":"string","description":"What the agent must do."}},
          "required":["agent","task"]})
    );

    // run_agent in ALWAYS does not ask.
    input.workspace = states(&[("hub:run_agent", pb::ToolState::Always)]);
    assert!(!hub_tool(&offered_hub_tools(&input), "run_agent").asks);
}

#[test]
fn e403_device_run_only_with_a_device() {
    let input = claude();
    let tools = offered_hub_tools(&input);
    assert!(
        tools
            .iter()
            .all(|tool| tool.kind != HubToolKind::DeviceRun && tool.hub_name != "device_run"),
        "{tools:#?}"
    );
    assert!(chat_tools(&input).tools.iter().all(|row| row.key != "hub:device_run"));

    let input = ChatToolsInput {
        devices: vec![("Mac mini".into(), true), ("studio".into(), false)],
        ..claude()
    };
    let tools = offered_hub_tools(&input);
    let device = hub_tool(&tools, "device_run");
    assert_eq!(device.kind, HubToolKind::DeviceRun);
    assert!(device.offered && !device.asks, "{device:?}");
    assert_eq!(
        device.description,
        "Run one shell command on another Mac of the owner. The owner approves it on that Mac. \
         Devices: Mac mini (connected), studio (not connected)"
    );
    assert_eq!(
        device.input_schema,
        json!({"type":"object","properties":{
            "device":{"type":"string"},
            "command":{"type":"string","description":"Run by the login shell of that Mac."},
            "cwd":{"type":"string","description":"A folder of that Mac. Leave it out for the home folder."},
            "timeout":{"type":"integer","minimum":1,"maximum":DEVICE_RUN_MAX_TIMEOUT.as_secs(),
                "description":format!("Seconds. Default {}.", DEVICE_RUN_DEFAULT_TIMEOUT.as_secs())}},
          "required":["device","command"]})
    );
    let list = chat_tools(&input);
    let row = entry(&list, "hub:device_run");
    assert_eq!(row.origin(), pb::ToolOrigin::Engine);
    assert!(!row.asks && !row.locked, "{row:?}");
    assert_offered(row);
}

#[test]
fn e403_limit_sums() {
    // The limit of the hub entry is derived once, in `limits.rs` (16, 5.4).
    let hub_limit = HUB_CALL_MAX;
    assert_eq!(hub_limit, RUN_AGENT_MAX + HUB_APPROVAL_WAIT + DEVICE_REPLY_MARGIN);
    let outside_call = HUB_APPROVAL_WAIT + MCP_CALL_MAX;
    let device_call = DEVICE_APPROVAL_WAIT + DEVICE_RUN_MAX_TIMEOUT + DEVICE_REPLY_MARGIN;
    let nested_run = HUB_APPROVAL_WAIT + RUN_AGENT_MAX;
    assert!(hub_limit > outside_call, "{hub_limit:?} > {outside_call:?}");
    assert!(hub_limit > device_call, "{hub_limit:?} > {device_call:?}");
    assert!(hub_limit > nested_run, "{hub_limit:?} > {nested_run:?}");
}
