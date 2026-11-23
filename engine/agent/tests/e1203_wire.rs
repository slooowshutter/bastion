//! Card E1203: what the approval mode of an agent changes in the lines and
//! the variable that the engine writes (CONTRACTS-12.md 9.6): the
//! `approvalPolicy` of Codex, and `OPENCODE_CONFIG_CONTENT` of OpenCode.

use pitwall_agent::acp::wire::{OpencodeConfig, PermissionRule, opencode_mode_config, opencode_tools_config};
use pitwall_agent::codex::wire::{approval_policy, thread_resume, thread_resume_with_mode, thread_start, thread_start_with_mode};
use pitwall_protocol::pb::ApprovalMode;
use pitwall_store::SubAgentRow;
use serde_json::{Value, json};

const SCHEMA: &str = concat!(
    env!("CARGO_MANIFEST_DIR"),
    "/../../tests/fixtures/codex-stream/schema/ClientRequest.json"
);

fn json_of(line: &[u8]) -> Value {
    serde_json::from_slice(line).expect("a JSON line")
}

#[test]
fn e1203_codex_auto_never_asks_and_ask_is_todays_line() {
    let start = json_of(&thread_start_with_mode(2, "/w", "", "Be brief.", ApprovalMode::Auto));
    assert_eq!(
        start,
        json!({"id":2,"method":"thread/start","params":{"cwd":"/w","approvalPolicy":"never","developerInstructions":"Be brief."}})
    );
    let resume = json_of(&thread_resume_with_mode(3, "t-1", "/w", "gpt-x", "Be brief.", ApprovalMode::Auto));
    assert_eq!(
        resume,
        json!({"id":3,"method":"thread/resume","params":{"threadId":"t-1","excludeTurns":true,"cwd":"/w","model":"gpt-x",
            "approvalPolicy":"never","developerInstructions":"Be brief."}})
    );
    // ASK is the line of part 5, byte for byte.
    assert_eq!(
        thread_start_with_mode(2, "/w", "gpt-x", "I.", ApprovalMode::Ask),
        thread_start(2, "/w", "gpt-x", "I.")
    );
    assert_eq!(
        thread_resume_with_mode(3, "t", "/w", "", "I.", ApprovalMode::Ask),
        thread_resume(3, "t", "/w", "", "I.")
    );
    assert_eq!(approval_policy(ApprovalMode::Ask), "on-request");
    assert_eq!(approval_policy(ApprovalMode::Auto), "never");
    assert_eq!(
        approval_policy(ApprovalMode::Unspecified),
        "on-request",
        "only AUTO runs with no question"
    );
}

/// Both values are in the enum `AskForApproval` of the schema of Codex
/// 0.153.4 that the recordings hold.
#[test]
fn e1203_codex_both_policies_are_in_the_schema() {
    let schema: Value = serde_json::from_str(&std::fs::read_to_string(SCHEMA).expect("the schema")).expect("JSON");
    let values = schema["definitions"]["AskForApproval"]["oneOf"][0]["enum"]
        .as_array()
        .expect("the enum of AskForApproval")
        .clone();
    for mode in [ApprovalMode::Auto, ApprovalMode::Ask] {
        assert!(values.contains(&json!(approval_policy(mode))), "{mode:?}: {values:?}");
    }
}

fn names(list: &[&str]) -> Vec<String> {
    list.iter().map(|name| name.to_string()).collect()
}

fn subagent(name: &str, tools: &[&str]) -> SubAgentRow {
    SubAgentRow {
        subagent_id: format!("id-{name}"),
        organization_id: "org".into(),
        name: name.into(),
        family: "opencode".into(),
        description: "Reviews.".into(),
        prompt: "Review.".into(),
        model: String::new(),
        tools: names(tools),
        updated_ms: 0,
    }
}

fn content(config: &pitwall_agent::acp::wire::ToolsConfig) -> Value {
    serde_json::from_str(&config.content).expect("JSON")
}

/// `AUTO`: no `ask` anywhere and of the owner's servers only those turned
/// off in Bastion off (CONTRACTS-12.md 9.4); a tool that is off keeps its
/// `deny` at the top, in every agent entry and in the sub-agents, and the
/// rules that the check of 7.1 must find are those `deny` rules only.
#[test]
fn e1203_opencode_auto_forces_no_ask_and_keeps_every_deny() {
    let servers = names(&["gitnexus", "a.b"]);
    let agents = names(&["review"]);
    let config = OpencodeConfig {
        servers: &servers,
        agents: &agents,
        instruction_file: "/r/state/chats/c/instruction.md",
    };
    let rows = [subagent("reviewer", &["read"])];
    let auto = opencode_mode_config(&config, &names(&["websearch", "bash"]), &rows, ApprovalMode::Auto, &[]);
    let value = content(&auto);
    assert_eq!(value["mcp"], json!({}), "the owner's servers stay on");
    let chosen = opencode_mode_config(&config, &[], &[], ApprovalMode::Auto, &names(&["a.b"]));
    assert_eq!(
        content(&chosen)["mcp"],
        json!({"a.b": {"enabled": false}}),
        "the one turned off in Bastion"
    );
    assert_eq!(value["permission"], json!({"bash": "deny", "websearch": "deny"}));
    for name in ["review", "build", "plan", "general", "explore"] {
        assert_eq!(
            value["agent"][name],
            json!({"permission": {"bash": "deny", "websearch": "deny"}}),
            "{name}"
        );
    }
    let reviewer = &value["agent"]["reviewer"]["permission"];
    assert!(
        reviewer.as_object().expect("rules").values().all(|action| action == "deny"),
        "{reviewer}"
    );
    assert_eq!(reviewer["websearch"], "deny");
    assert_eq!(reviewer["edit"], "deny", "a tool that its row does not hold");
    assert!(reviewer.get("read").is_none());
    assert_eq!(value["instructions"], json!(["/r/state/chats/c/instruction.md"]));
    assert!(!auto.content.contains("\"ask\""), "{}", auto.content);
    let review: Vec<PermissionRule> = auto
        .agents
        .iter()
        .find(|(name, _)| name == "review")
        .map(|(_, rules)| rules.clone())
        .expect("the entry of review");
    assert!(review.iter().all(|rule| rule.action == "deny") && review.len() == 2, "{review:?}");

    // No tool off: nothing at all to keep, and still no `ask`.
    let none = opencode_mode_config(&config, &[], &[], ApprovalMode::Auto, &[]);
    let value = content(&none);
    assert_eq!(value["permission"], json!({}));
    assert_eq!(value["mcp"], json!({}));
    assert!(none.agents.iter().all(|(_, rules)| rules.is_empty()));
}

/// `ASK` is exactly the variable of part 5 and part 4.
#[test]
fn e1203_opencode_ask_is_todays_variable() {
    let servers = names(&["gitnexus"]);
    let agents = names(&["review"]);
    let config = OpencodeConfig {
        servers: &servers,
        agents: &agents,
        instruction_file: "/i.md",
    };
    let rows = [subagent("reviewer", &[])];
    let off = names(&["lsp"]);
    let ask = opencode_mode_config(&config, &off, &rows, ApprovalMode::Ask, &servers);
    assert_eq!(ask, opencode_tools_config(&config, &off, &rows));
    let unspecified = opencode_mode_config(&config, &off, &rows, ApprovalMode::Unspecified, &servers);
    assert_eq!(unspecified, ask, "only AUTO runs with no question");
    let value = content(&ask);
    assert_eq!(value["mcp"], json!({"gitnexus": {"enabled": false}}));
    assert_eq!(value["permission"], json!({"bash": "ask", "edit": "ask", "lsp": "deny"}));
}
