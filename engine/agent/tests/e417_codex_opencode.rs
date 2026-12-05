//! Card E417: what part 4 gives Codex and OpenCode chats, as pure
//! functions (CONTRACTS-4.md 5.2, 5.4, 9, 10.5, 12.4, 22.6; CONTRACTS-5.md
//! 5.1, 7.1): the hub time limit and the flags of the built-in tools that
//! are off on the Codex command line, the `deny` rules and the sub-agents
//! in `OPENCODE_CONFIG_CONTENT` with the wildcard check of 7.1 on them, the
//! notes `hub_approval` and `nested_run` in the Codex and ACP decoders, and
//! the read-only mark of each hub tool.

use std::collections::HashMap;

use bastion_agent::acp::process::{agent_asks, agent_keeps};
use bastion_agent::acp::wire::{
    BUILT_IN_AGENTS, CONFIG_VARIABLE, ConfigNames, OpencodeConfig, PermissionRule, agents_to_check_with, opencode_config,
    opencode_tools_config,
};
use bastion_agent::codex::wire::{ChatArgs, chat_args, chat_args_with_tools, tool_flags};
use bastion_agent::decode::{AgentKind, AnyDecoder, decoder_version};
use bastion_agent::journal::{RecordRef, Source};
use bastion_agent::notes;
use bastion_agent::tools::{ChatToolsInput, Family, HubToolKind, ServerFacts, offered_hub_tools};
use bastion_core::limits::{HUB_CALL_MAX, JOURNAL_RECORD_HEAD, SUBAGENTS_ARG_MAX_BYTES};
use bastion_protocol::pb;
use bastion_protocol::pb::agent_event::Body;
use bastion_store::{McpToolRow, SubAgentRow};
use serde_json::{Value, json};

// ------------------------------------------------------------ Codex

/// The arguments of a chat with `off`.
fn codex_args(off: &[&str]) -> Vec<String> {
    let off: Vec<String> = off.iter().map(|name| name.to_string()).collect();
    chat_args_with_tools(&codex_chat(), &off).expect("arguments")
}

fn codex_chat() -> ChatArgs<'static> {
    ChatArgs {
        rest: &[],
        owner_servers: &[],
        tool: "/opt/bastion/bin/bastion",
        root: "/r",
        chat_id: "c-1",
        profile: &[],
        model_provider: "",
    }
}

/// The `-c` values between the flag of the hub's arguments and the flag of
/// the sandbox table: what part 4 put there.
fn part4(args: &[String]) -> Vec<String> {
    let start = args
        .iter()
        .position(|arg| arg.starts_with("mcp_servers.bastion.args="))
        .expect("the hub's arguments");
    let end = args
        .iter()
        .position(|arg| arg.starts_with("permissions.bastion.filesystem="))
        .expect("the sandbox table");
    let between = &args[start + 1..end - 1];
    assert!(between.len().is_multiple_of(2), "pairs: {between:?}");
    between
        .chunks(2)
        .map(|pair| {
            assert_eq!(pair[0], "-c", "{between:?}");
            pair[1].clone()
        })
        .collect()
}

/// `-c mcp_servers.bastion.tool_timeout_sec=<HUB_CALL_MAX in seconds>`
/// right after the two flags of the hub entry, and nothing else of part 5
/// moves (CONTRACTS-4.md 5.4, 22.6).
#[test]
fn e417_codex_tool_timeout_flag() {
    let timeout = format!("mcp_servers.bastion.tool_timeout_sec={}", HUB_CALL_MAX.as_secs());
    let args = codex_args(&[]);
    assert_eq!(part4(&args), std::slice::from_ref(&timeout));
    let at = args.iter().position(|arg| *arg == timeout).expect("the flag");
    assert!(args[at - 2].starts_with("mcp_servers.bastion.args="), "{args:?}");
    assert!(args[at - 4].starts_with("mcp_servers.bastion.command="), "{args:?}");
    // The value is a TOML integer, as `serde_json` writes it (CONTRACTS-5.md 5.1).
    let value = timeout.rsplit_once('=').expect("a value").1;
    assert_eq!(serde_json::from_str::<u64>(value).expect("an integer"), HUB_CALL_MAX.as_secs());
    assert!(HUB_CALL_MAX.as_secs() > 60, "above the default of Codex");

    // The command line of part 5 with the one pair in its place.
    let mut wanted = chat_args(&codex_chat()).expect("arguments");
    let place = wanted
        .iter()
        .position(|arg| arg.starts_with("mcp_servers.bastion.args="))
        .expect("the hub's arguments")
        + 1;
    wanted.insert(place, timeout);
    wanted.insert(place, "-c".to_string());
    assert_eq!(args, wanted);
    assert_eq!(tool_flags(&[]), args[place..place + 2]);
}

/// Each row of 10.5: the flags of one tool that is off, after the time
/// limit; `shell` with both features; `apply_patch` and a name that 10.3
/// does not list have none; several tools in the order of 10.3.
#[test]
fn e417_codex_off_tools_flags() {
    let timeout = format!("mcp_servers.bastion.tool_timeout_sec={}", HUB_CALL_MAX.as_secs());
    let rows: [(&str, &[&str]); 10] = [
        ("shell", &["features.shell_tool=false", "features.unified_exec=false"]),
        ("web_search", &[r#"web_search="disabled""#]),
        ("view_image", &["features.view_image=false"]),
        ("image_generation", &["features.image_generation=false"]),
        (
            "browser_use",
            &[
                "features.browser_use=false",
                "features.browser_use_external=false",
                "features.browser_use_full_cdp_access=false",
                "features.in_app_browser=false",
            ],
        ),
        ("computer_use", &["features.computer_use=false"]),
        ("sleep_tool", &["features.sleep_tool=false"]),
        ("tool_suggest", &["features.tool_suggest=false"]),
        ("apply_patch", &[]),
        ("Bash", &[]),
    ];
    let mut every: Vec<String> = vec![timeout.clone()];
    for (tool, flags) in rows {
        let mut wanted = vec![timeout.clone()];
        wanted.extend(flags.iter().map(|flag| flag.to_string()));
        assert_eq!(part4(&codex_args(&[tool])), wanted, "{tool}");
        every.extend(flags.iter().map(|flag| flag.to_string()));
    }
    // Every row of 10.3 has its line above.
    for tool in Family::Codex.builtins() {
        assert!(rows.iter().any(|(name, _)| name == tool), "{tool}");
    }
    // All off, named in another order: the order of 10.3, each once.
    let mut all: Vec<&str> = Family::Codex.builtins().to_vec();
    all.reverse();
    all.push("shell");
    assert_eq!(part4(&codex_args(&all)), every);
    // Each value reads back as TOML would: a bool, or the one text.
    for flag in &every[1..] {
        let (_, value) = flag.split_once('=').expect("key=value");
        let value: Value = serde_json::from_str(value).expect("a JSON value");
        assert!(value == json!(false) || value == json!("disabled"), "{flag}");
    }
}

// ------------------------------------------------------------ OpenCode

const INSTRUCTION: &str = "/r/state/chats/c-1/instruction.md";

fn names(list: &[&str]) -> Vec<String> {
    list.iter().map(|name| name.to_string()).collect()
}

fn subagent(name: &str, model: &str, tools: &[&str]) -> SubAgentRow {
    SubAgentRow {
        subagent_id: format!("00000000-0000-4000-8000-{:012}", name.len()),
        organization_id: "org-1".into(),
        name: name.into(),
        family: "opencode".into(),
        description: format!("The agent {name}."),
        prompt: format!("You are {name}. Say \"hi\".\nThen stop."),
        model: model.into(),
        tools: names(tools),
        updated_ms: 1,
    }
}

fn rules(list: &[(&str, &str)]) -> Vec<PermissionRule> {
    list.iter()
        .map(|(permission, action)| PermissionRule {
            permission: permission.to_string(),
            action: action.to_string(),
        })
        .collect()
}

/// `"<tool>":"deny"` for each built-in tool that is off, in the top-level
/// `permission` and in each agent entry, after `bash` and `edit`; an off
/// `bash` is `deny` in place of `ask` (CONTRACTS-4.md 10.5).
#[test]
fn e417_opencode_off_tools_deny() {
    let servers = names(&["gitnexus"]);
    let agents = names(&["review"]);
    let config = OpencodeConfig {
        servers: &servers,
        agents: &agents,
        instruction_file: INSTRUCTION,
    };
    let tools = opencode_tools_config(&config, &names(&["websearch", "bash", "nothing", "apply_patch"]), &[]);
    assert!(!tools.content.contains('\n'));
    assert!(!tools.subagents_cut);
    assert!(tools.subagents.is_empty());
    let value: Value = serde_json::from_str(&tools.content).expect("JSON");
    let permission = json!({"bash": "deny", "edit": "ask", "websearch": "deny"});
    assert_eq!(
        value,
        json!({
            "permission": permission,
            "agent": {
                "review": {"permission": permission},
                "build": {"permission": permission},
                "plan": {"permission": permission},
                "general": {"permission": permission},
                "explore": {"permission": permission},
            },
            "instructions": [INSTRUCTION],
            "mcp": {"gitnexus": {"enabled": false}},
        })
    );
    // In the text, the `deny` comes after the two rules of part 5.
    assert!(
        tools
            .content
            .contains(r#""permission":{"bash":"deny","edit":"ask","websearch":"deny"}"#),
        "{}",
        tools.content
    );
    // What `debug agent` must end with, for each entry.
    let wanted = rules(&[("bash", "deny"), ("edit", "ask"), ("websearch", "deny")]);
    let listed: Vec<&str> = tools.agents.iter().map(|(name, _)| name.as_str()).collect();
    assert_eq!(listed, ["build", "explore", "general", "plan", "review"]);
    assert!(tools.agents.iter().all(|(_, rules)| *rules == wanted), "{:?}", tools.agents);

    // Every tool of 10.3 off: `bash` and `edit` first, then the others.
    let all = names(Family::OpenCode.builtins());
    let every = opencode_tools_config(&config, &all, &[]);
    let value: Value = serde_json::from_str(&every.content).expect("JSON");
    let top = value["permission"].as_object().expect("an object");
    assert_eq!(top.len(), Family::OpenCode.builtins().len());
    assert!(top.values().all(|action| action == "deny"));
    let keys: Vec<&String> = top.keys().collect();
    assert_eq!(keys[..2], ["bash", "edit"]);
    assert!(
        every.content.contains(r#""permission":{"bash":"deny","edit":"deny","glob":"deny""#),
        "{}",
        every.content
    );

    // Nothing off: the variable of part 5, as it was.
    let none = opencode_tools_config(&config, &[], &[]);
    assert_eq!(none.content, opencode_config(&config));
    let ask = rules(&[("bash", "ask"), ("edit", "ask")]);
    assert!(none.agents.iter().all(|(_, list)| *list == ask));
}

/// One entry in `agent` for each sub-agent of OpenCode (CONTRACTS-4.md
/// 12.4): `mode`, `description`, `prompt`, `model` (left out when empty),
/// and its `permission` with `deny` for each built-in tool that its list
/// does not hold and for each tool that is off. Ours wins over an agent of
/// the owner with the same name, and with a wildcard at the top the
/// sub-agents are checked too.
#[test]
fn e417_opencode_subagents_in_config() {
    let agents = names(&["review", "mine"]);
    let config = OpencodeConfig {
        servers: &[],
        agents: &agents,
        instruction_file: INSTRUCTION,
    };
    let subagents = [
        subagent("review", "anthropic/claude-haiku-5-5", &["read", "grep", "bash"]),
        subagent("helper", "", &[]),
    ];
    let tools = opencode_tools_config(&config, &names(&["webfetch"]), &subagents);
    assert!(!tools.subagents_cut);
    assert_eq!(tools.subagents, ["helper", "review"]);
    let value: Value = serde_json::from_str(&tools.content).expect("JSON");
    let plain = json!({"permission": {"bash": "ask", "edit": "ask", "webfetch": "deny"}});
    assert_eq!(value["permission"], plain["permission"]);
    for name in ["mine", "build", "plan", "general", "explore"] {
        assert_eq!(value["agent"][name], plain, "{name}");
    }
    assert_eq!(
        value["agent"]["review"],
        json!({
            "mode": "subagent",
            "description": "The agent review.",
            "prompt": "You are review. Say \"hi\".\nThen stop.",
            "model": "anthropic/claude-haiku-5-5",
            "permission": {
                "bash": "ask", "edit": "deny", "glob": "deny", "lsp": "deny", "skill": "deny",
                "task": "deny", "todowrite": "deny", "webfetch": "deny", "websearch": "deny",
            },
        }),
        "ours wins over the owner's agent review"
    );
    assert_eq!(
        value["agent"]["helper"],
        json!({
            "mode": "subagent",
            "description": "The agent helper.",
            "prompt": "You are helper. Say \"hi\".\nThen stop.",
            "permission": {"bash": "ask", "edit": "ask", "webfetch": "deny"},
        }),
        "no model: the chat's; no tools: all but the ones that are off"
    );
    assert!(
        tools.content.contains(r#""permission":{"bash":"ask","edit":"deny","glob":"deny""#),
        "{}",
        tools.content
    );
    let review = &tools.agents.iter().find(|(name, _)| name == "review").expect("review").1;
    assert_eq!(review[..2], rules(&[("bash", "ask"), ("edit", "deny")]));
    assert_eq!(review.len(), 9);

    // 7.1 for the new entries: a wildcard at the top checks every entry,
    // the sub-agents too; else only the owner's agents with a wildcard.
    let top = ConfigNames {
        agents: agents.clone(),
        top_wildcard: true,
        ..ConfigNames::default()
    };
    let mut wanted = names(&["review", "mine"]);
    wanted.extend(names(&BUILT_IN_AGENTS));
    wanted.push("helper".into());
    assert_eq!(agents_to_check_with(&top, &tools), wanted);
    let one = ConfigNames {
        agents: agents.clone(),
        wildcard_agents: names(&["mine"]),
        ..ConfigNames::default()
    };
    assert_eq!(agents_to_check_with(&one, &tools), ["mine"]);
}

/// The whole environment string `OPENCODE_CONFIG_CONTENT=<content>` with
/// the sub-agent entries above `SUBAGENTS_ARG_MAX_BYTES` (one string of the
/// environment, 12.3; check finding 7): none of them is in the variable, an
/// agent of the owner with the same name keeps its own entry, and
/// `subagents_cut` says so (CONTRACTS-4.md 12.4). At the limit exactly they
/// are in. The rest of the variable counts: the entries alone stay far
/// below the limit here.
#[test]
fn e417_opencode_subagents_too_large() {
    let agents = names(&["a"]);
    let servers: Vec<String> = (0..20).map(|n| format!("server-of-the-owner-{n}")).collect();
    let config = OpencodeConfig {
        servers: &servers,
        agents: &agents,
        instruction_file: INSTRUCTION,
    };
    let string_len = |content: &str| CONFIG_VARIABLE.len() + 1 + content.len();
    let mut row = subagent("a", "", &[]);
    row.prompt = String::new();
    let empty = opencode_tools_config(&config, &[], std::slice::from_ref(&row));
    let room = SUBAGENTS_ARG_MAX_BYTES - string_len(&empty.content);
    let mut at_limit = row.clone();
    at_limit.prompt = "p".repeat(room);
    let fits = opencode_tools_config(&config, &[], std::slice::from_ref(&at_limit));
    assert_eq!(string_len(&fits.content), SUBAGENTS_ARG_MAX_BYTES);
    assert!(!fits.subagents_cut);
    assert_eq!(fits.subagents, ["a"]);
    let value: Value = serde_json::from_str(&fits.content).expect("JSON");
    assert_eq!(value["agent"]["a"]["mode"], "subagent");

    // One byte more: the sub-agents are off in this chat, though their
    // entries alone are below the limit.
    let mut over = at_limit.clone();
    over.prompt.push('p');
    let entry = json!({"a": {"mode": "subagent", "description": over.description, "prompt": over.prompt, "permission": {"bash": "ask", "edit": "ask"}}});
    assert!(
        entry.to_string().len() < SUBAGENTS_ARG_MAX_BYTES - 500,
        "the rest of the variable counts"
    );
    let cut = opencode_tools_config(&config, &names(&["lsp"]), &[over, subagent("b", "x/y", &[])]);
    assert!(cut.subagents_cut);
    assert!(cut.subagents.is_empty());
    let value: Value = serde_json::from_str(&cut.content).expect("JSON");
    let plain = json!({"permission": {"bash": "ask", "edit": "ask", "lsp": "deny"}});
    assert_eq!(value["agent"]["a"], plain, "the owner's agent a keeps its entry");
    assert!(value["agent"].get("b").is_none());
    assert!(!cut.content.contains("subagent"));
    assert!(string_len(&cut.content) < SUBAGENTS_ARG_MAX_BYTES);
    let listed: Vec<&str> = cut.agents.iter().map(|(name, _)| name.as_str()).collect();
    assert_eq!(listed, ["a", "build", "explore", "general", "plan"]);
    // JSON escapes count: quotes double the size of a prompt.
    let mut quotes = row.clone();
    quotes.prompt = "\"".repeat(room / 2 + 1);
    assert!(opencode_tools_config(&config, &[], &[quotes]).subagents_cut);
    // No sub-agent: nothing to cut.
    assert!(!opencode_tools_config(&config, &[], &[]).subagents_cut);
}

/// The output of `debug agent` with the rules of an agent, as OpenCode
/// prints them (7.1).
fn printed(rules: &[(&str, &str, &str)]) -> Vec<u8> {
    let list: Vec<Value> = rules
        .iter()
        .map(|(permission, pattern, action)| json!({"permission": permission, "pattern": pattern, "action": action}))
        .collect();
    json!({"name": "x", "permission": list}).to_string().into_bytes()
}

/// The wildcard check of CONTRACTS-5.md 7.1 runs on the new rules too: the
/// last rule that matches a tool that is off must be `deny`, and no later
/// rule may let it run.
#[test]
fn e417_opencode_wildcard_check_on_the_new_entries() {
    let wanted = rules(&[("bash", "ask"), ("edit", "ask"), ("websearch", "deny")]);
    let ours = [("bash", "*", "ask"), ("edit", "*", "ask"), ("websearch", "*", "deny")];

    // The owner's wildcard first, ours after: kept.
    let mut kept = vec![("*", "*", "allow")];
    kept.extend(ours);
    assert!(agent_keeps(&printed(&kept), &wanted));

    // The owner's wildcard after ours: the tool that is off would run.
    let mut after = ours.to_vec();
    after.push(("web*", "*", "allow"));
    assert!(agent_asks(&printed(&after)), "part 5 alone sees nothing wrong");
    assert!(!agent_keeps(&printed(&after), &wanted));
    // A narrower `ask` after the `deny` lets it run after a card: refused too.
    let mut narrower = ours.to_vec();
    narrower.push(("websearch", "docs.*", "ask"));
    assert!(!agent_keeps(&printed(&narrower), &wanted));
    // No rule at all for the tool: refused.
    assert!(!agent_keeps(&printed(&ours[..2]), &wanted));
    // An off `bash`: its last rule must be `deny`, not `ask`.
    let bash_off = rules(&[("bash", "deny"), ("edit", "ask")]);
    assert!(agent_keeps(&printed(&[("bash", "*", "deny"), ("edit", "*", "ask")]), &bash_off));
    assert!(!agent_keeps(&printed(&[("bash", "*", "ask"), ("edit", "*", "ask")]), &bash_off));
    // Nothing to check, or output that does not parse: refused.
    assert!(!agent_keeps(&printed(&ours), &[]));
    assert!(!agent_keeps(b"not json", &wanted));
}

// ------------------------------------------------------------ the decoders

const PROMPT_ID: &str = "00000000-0000-4000-8000-000000000001";
const TURN_ID: &str = "10000000-0000-4000-8000-000000000001";
const ASK_ID: &str = "hub-6f1c2a4e-8b3d-4c5e-9f70-1a2b3c4d5e6f";
const LEFT_ID: &str = "hub-7a2d3b5f-9c4e-4d6f-8a81-2b3c4d5e6f70";

/// A decoder of `kind` fed with notes of the engine, each at a new place.
struct Live {
    decoder: AnyDecoder,
    ts_ms: u64,
    offset: u64,
}

impl Live {
    /// A process, a prompt and its turn.
    fn in_a_turn(kind: AgentKind) -> Live {
        let mut live = Live {
            decoder: AnyDecoder::new(kind),
            ts_ms: 1_794_000_000_000,
            offset: 0,
        };
        let blocks = [pb::PromptBlock {
            block: Some(pb::prompt_block::Block::Text("Go".into())),
        }];
        live.note(notes::process(4242, "0.153.4", false, "a"));
        live.note(notes::prompt(PROMPT_ID, &blocks));
        live.note(notes::turn(TURN_ID, PROMPT_ID, &blocks));
        live
    }

    fn note(&mut self, note: Vec<u8>) -> Vec<pb::AgentEvent> {
        self.ts_ms += 10;
        let at = RecordRef {
            segment: 1,
            offset: self.offset,
        };
        self.offset += (JOURNAL_RECORD_HEAD + note.len()) as u64;
        self.decoder.push(Source::Engine, self.ts_ms, &note, Some(at))
    }
}

fn states(events: &[pb::AgentEvent]) -> Vec<pb::SessionState> {
    events
        .iter()
        .filter_map(|event| match &event.body {
            Some(Body::SessionState(changed)) => Some(changed.state()),
            _ => None,
        })
        .collect()
}

fn resolved(events: &[pb::AgentEvent]) -> Vec<pb::ApprovalResolved> {
    events
        .iter()
        .filter_map(|event| match &event.body {
            Some(Body::ApprovalResolved(resolved)) => Some(resolved.clone()),
            _ => None,
        })
        .collect()
}

/// The engine's question, its answer, a nested run and the end of the
/// process, through the decoder of `kind`, whose version grew by one.
fn reads_the_notes(kind: AgentKind) {
    // Codex grew once more for `api_retry` (to-do 24), and for the note
    // `steer` (CONTRACTS-3.md 18.5).
    let version = if kind == AgentKind::Codex { 4 } else { 2 };
    assert_eq!(decoder_version(kind), version, "{kind:?}");
    let mut live = Live::in_a_turn(kind);
    let state: Value = serde_json::from_str(&live.decoder.state()).expect("the state");
    assert_eq!(state["decoder_version"], version);

    // The engine asks (CONTRACTS-4.md 9 rule 2): a card with the server, no item.
    let input = json!({"query": "open \"bugs\""});
    let events = live.note(notes::hub_approval(
        ASK_ID,
        "mcp__bastion__notion__search",
        "notion: search",
        "[notion] Search the pages.",
        &input,
        "notion",
    ));
    let asked = events
        .iter()
        .find_map(|event| match &event.body {
            Some(Body::ApprovalRequested(asked)) => Some((event.clone(), asked.clone())),
            _ => None,
        })
        .unwrap_or_else(|| panic!("{kind:?}: no approval_requested: {events:?}"));
    let (event, asked) = asked;
    assert_eq!((event.turn_id.as_str(), event.item_id.as_str()), (TURN_ID, ""));
    assert_eq!(asked.request_id, ASK_ID);
    assert_eq!(asked.tool_name, "mcp__bastion__notion__search");
    assert_eq!(asked.title, "notion: search");
    assert_eq!(asked.server, "notion");
    assert_eq!(serde_json::from_str::<Value>(&asked.input_json).expect("JSON"), input);
    assert_eq!(
        asked.options,
        [
            pb::ApprovalOption::AllowOnce as i32,
            pb::ApprovalOption::AllowAlways as i32,
            pb::ApprovalOption::Deny as i32
        ]
    );
    assert_eq!(states(&events), [pb::SessionState::RequiresAction]);

    // "Allow once": resolved, and the chat runs again.
    let answered = live.note(notes::approval(ASK_ID, pb::ApprovalOutcome::AllowOnce, pb::ApprovalBy::User));
    assert_eq!(
        resolved(&answered),
        [pb::ApprovalResolved {
            request_id: ASK_ID.into(),
            outcome: pb::ApprovalOutcome::AllowOnce as i32,
            by: pb::ApprovalBy::User as i32,
        }]
    );
    assert_eq!(states(&answered), [pb::SessionState::Running]);

    // A nested run (CONTRACTS-4.md 13.2 rule 6).
    let events = live.note(notes::nested_run(
        "20000000-0000-4000-8000-000000000002",
        "claude",
        "haiku",
        "Fix the test",
    ));
    let runs: Vec<pb::NestedRun> = events
        .iter()
        .filter_map(|event| match &event.body {
            Some(Body::NestedRun(run)) => Some(run.clone()),
            _ => None,
        })
        .collect();
    assert_eq!(
        runs,
        [pb::NestedRun {
            chat_id: "20000000-0000-4000-8000-000000000002".into(),
            agent: "claude".into(),
            model: "haiku".into(),
            title: "Fix the test".into(),
        }]
    );
    assert!(events.iter().all(|event| event.turn_id == TURN_ID));

    // A question that waits when the process ends: expired.
    live.note(notes::hub_approval(
        LEFT_ID,
        "mcp__bastion__run_agent",
        "Run another agent",
        "",
        &json!({}),
        "bastion",
    ));
    let ended = live.note(notes::exit(Some(0), None, "stopped"));
    assert_eq!(
        resolved(&ended),
        [pb::ApprovalResolved {
            request_id: LEFT_ID.into(),
            outcome: pb::ApprovalOutcome::Expired as i32,
            by: pb::ApprovalBy::ProcessEnd as i32,
        }],
        "{kind:?}: {ended:?}"
    );
}

#[test]
fn e417_codex_decoder_reads_the_notes() {
    reads_the_notes(AgentKind::Codex);
}

#[test]
fn e417_acp_decoder_reads_the_notes() {
    reads_the_notes(AgentKind::Acp);
}

// ------------------------------------------------------------ the hub

fn tool_row(tool: &str, read_only: bool) -> McpToolRow {
    McpToolRow {
        server_id: "6f1c2d3e-0000-4000-8000-000000000001".into(),
        position: 0,
        tool: tool.into(),
        hub_name: Some(format!("notion__{tool}")),
        description: String::new(),
        input_schema: r#"{"type":"object"}"#.into(),
        read_only,
        listed_ms: 0,
    }
}

/// `HubTool.read_only` (CONTRACTS-4.md 5.2): `workspace_info`, and an
/// outside tool whose server said `readOnlyHint` true; never `run_agent` or
/// `device_run`, for every family.
#[test]
fn e417_hub_tools_carry_the_read_only_mark_of_the_server() {
    for family in [Some(Family::Claude), Some(Family::Codex), Some(Family::OpenCode), None] {
        let input = ChatToolsInput {
            chat_id: "chat-1".into(),
            family,
            builtins: family.map(|family| names(family.builtins())),
            organization: HashMap::new(),
            workspace: HashMap::new(),
            servers: vec![ServerFacts {
                name: "notion".into(),
                state: pb::McpServerState::Ready,
                tools: vec![tool_row("search", true), tool_row("delete", false)],
            }],
            devices: vec![("Mac mini".into(), true)],
            agents: vec![("claude".into(), "Claude".into())],
            nested: false,
            outside: true,
        };
        let marks: Vec<(String, bool, bool)> = offered_hub_tools(&input)
            .into_iter()
            .map(|tool| {
                if tool.kind == HubToolKind::RunAgent || tool.kind == HubToolKind::DeviceRun {
                    assert!(!tool.read_only, "{tool:?}");
                }
                (tool.hub_name, tool.offered, tool.read_only)
            })
            .collect();
        assert_eq!(
            marks,
            [
                ("workspace_info".to_string(), true, true),
                ("run_agent".to_string(), true, false),
                ("device_run".to_string(), true, false),
                ("notion__search".to_string(), true, true),
                ("notion__delete".to_string(), true, false),
            ],
            "{family:?}"
        );
    }
}
