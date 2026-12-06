//! Acceptance tests of card E56: the registry of agents in the store
//! (CONTRACTS-5.md section 2, 3.1, 3.2, 17.1 and the limits of section 20).

use bastion_core::limits::{
    AGENT_ARG_MAX_BYTES, AGENT_ARGS_MAX, AGENT_ENTRY_MAX_BYTES, AGENT_ENV_MAX, AGENT_ENV_NAME_MAX, AGENT_ENV_VALUE_MAX_BYTES, AGENT_ID_MAX,
    AGENT_MODELS_MAX, AGENT_NAME_MAX, AGENTS_MAX, EVENT_NAME_MAX_BYTES,
};
use bastion_protocol::pb;
use bastion_store::agents::{BUILT_IN, built_in_agents, check_entry};
use bastion_store::{ChatRow, Store, StoreError};
use prost::Message;

fn store() -> Store {
    let store = Store::open_in_memory(1).expect("open");
    store.add_built_in_agents(5).expect("the built-in entries");
    store
}

/// A plain ACP entry that every check lets through.
fn entry(agent_id: &str) -> pb::Agent {
    pb::Agent {
        agent_id: agent_id.into(),
        kind: pb::AgentKind::Acp as i32,
        name: "Gemini".into(),
        command: vec!["gemini".into(), "--experimental-acp".into()],
        env: vec![pb::AgentEnv {
            name: "GEMINI_MODEL".into(),
            value: "flash".into(),
        }],
        flavor: String::new(),
        model_provider: None,
        built_in: false,
    }
}

fn provider(models: Vec<String>) -> pb::ModelProvider {
    pb::ModelProvider {
        provider: "local".into(),
        models,
    }
}

fn invalid(agent: &pb::Agent) -> bool {
    matches!(check_entry(agent), Err(StoreError::Invalid(_)))
}

fn env(name: &str, value: &str) -> pb::AgentEnv {
    pb::AgentEnv {
        name: name.into(),
        value: value.into(),
    }
}

// ------------------------------------------------------------ 3.2

#[test]
fn e56_the_three_built_in_entries() {
    let built = built_in_agents();
    let ids: Vec<&str> = built.iter().map(|agent| agent.agent_id.as_str()).collect();
    // 1 Dec 2026 (TODO 112.2): Antigravity is the fourth built-in entry.
    assert_eq!(ids, ["claude", "codex", "opencode", "antigravity"]);
    assert_eq!(built[0].kind(), pb::AgentKind::Claude);
    assert_eq!(built[0].command, ["claude"]);
    assert_eq!(built[0].name, "Claude Code");
    assert_eq!(built[1].kind(), pb::AgentKind::Codex);
    assert_eq!(built[1].command, ["codex"]);
    assert_eq!(built[1].name, "Codex");
    assert_eq!(built[2].kind(), pb::AgentKind::Acp);
    assert_eq!(built[2].flavor, "opencode");
    assert_eq!(built[2].command, ["opencode", "acp"]);
    assert_eq!(built[2].name, "OpenCode");
    assert_eq!(built[3].kind(), pb::AgentKind::Acp);
    assert_eq!(built[3].flavor, "antigravity");
    assert_eq!(built[3].command, ["agy", "acp"]);
    assert_eq!(built[3].name, "Antigravity");
    for agent in &built {
        assert!(agent.built_in);
        assert!(agent.env.is_empty());
        assert!(agent.model_provider.is_none());
        check_entry(agent).expect("a built-in entry passes every check");
    }
    assert_eq!(BUILT_IN.len(), 4);
}

#[test]
fn e56_the_built_in_entries_are_made_once_and_kept() {
    let store = Store::open_in_memory(1).expect("open");
    assert!(store.agents().expect("read").is_empty(), "the migration makes none");
    store.add_built_in_agents(5).expect("make");
    assert_eq!(store.agents().expect("read"), built_in_agents());
    // A renamed built-in entry stays renamed at the next start.
    let mut renamed = built_in_agents()[1].clone();
    renamed.name = "Codex (work)".into();
    store.upsert_agent(&renamed, 6).expect("rename");
    store.add_built_in_agents(7).expect("again");
    let agents = store.agents().expect("read");
    assert_eq!(agents.len(), BUILT_IN.len());
    assert_eq!(agents[1].name, "Codex (work)");
}

// ------------------------------------------------------------ upsert

#[test]
fn e56_a_new_entry_is_stored_last_and_read_back() {
    let store = store();
    let mut sent = entry("gemini");
    sent.built_in = true;
    let stored = store.upsert_agent(&sent, 10).expect("upsert");
    assert!(!stored.built_in, "the engine sets built_in");
    assert_eq!(
        stored,
        pb::Agent {
            built_in: false,
            ..sent.clone()
        }
    );
    assert_eq!(store.agent("gemini").expect("read"), Some(stored.clone()));
    assert_eq!(store.agents().expect("read").last(), Some(&stored));
    assert_eq!(store.agent("none").expect("read"), None);
    // The same entry again: the same row.
    assert_eq!(store.upsert_agent(&sent, 11).expect("again"), stored);
    assert_eq!(store.agents().expect("read").len(), BUILT_IN.len() + 1);
}

#[test]
fn e56_an_entry_with_a_model_provider_is_read_back() {
    let store = store();
    let codex_local = pb::Agent {
        agent_id: "codex-local".into(),
        kind: pb::AgentKind::Codex as i32,
        name: "Codex local".into(),
        command: vec!["codex".into()],
        env: Vec::new(),
        flavor: String::new(),
        model_provider: Some(provider(vec!["qwen3-coder".into(), "gpt-oss-20b".into()])),
        built_in: false,
    };
    let stored = store.upsert_agent(&codex_local, 10).expect("upsert");
    assert_eq!(stored, codex_local);
    assert_eq!(store.agent("codex-local").expect("read"), Some(codex_local));
}

#[test]
fn e56_a_replace_keeps_the_kind_and_the_place() {
    let store = store();
    store.upsert_agent(&entry("gemini"), 10).expect("first");
    store.upsert_agent(&entry("other"), 11).expect("second");
    let mut changed = entry("gemini");
    changed.kind = pb::AgentKind::Codex as i32;
    changed.name = "Gemini CLI".into();
    let stored = store.upsert_agent(&changed, 12).expect("replace");
    assert_eq!(stored.kind(), pb::AgentKind::Acp, "the kind never changes");
    assert_eq!(stored.name, "Gemini CLI");
    let ids: Vec<String> = store.agents().expect("read").into_iter().map(|agent| agent.agent_id).collect();
    assert_eq!(ids, ["claude", "codex", "opencode", "antigravity", "gemini", "other"]);
}

#[test]
fn e56_a_built_in_entry_changes_only_its_name() {
    let store = store();
    let mut renamed = built_in_agents()[2].clone();
    renamed.name = "OpenCode (mine)".into();
    let stored = store.upsert_agent(&renamed, 10).expect("rename");
    assert_eq!(stored.name, "OpenCode (mine)");
    assert!(stored.built_in);
    let mut other_command = built_in_agents()[1].clone();
    other_command.command = vec!["codex-beta".into()];
    assert!(matches!(store.upsert_agent(&other_command, 11), Err(StoreError::Refused(_))));
    let mut with_env = built_in_agents()[0].clone();
    with_env.env = vec![env("FOO", "1")];
    assert!(matches!(store.upsert_agent(&with_env, 11), Err(StoreError::Refused(_))));
    let mut with_provider = built_in_agents()[1].clone();
    with_provider.model_provider = Some(provider(vec!["m".into()]));
    assert!(matches!(store.upsert_agent(&with_provider, 11), Err(StoreError::Refused(_))));
    assert_eq!(store.agent("codex").expect("read"), Some(built_in_agents()[1].clone()));
}

#[test]
fn e56_at_most_agents_max_entries() {
    let store = store();
    for n in BUILT_IN.len()..AGENTS_MAX {
        store.upsert_agent(&entry(&format!("a{n}")), 10).expect("under the limit");
    }
    assert_eq!(store.agents().expect("read").len(), AGENTS_MAX);
    assert!(matches!(store.upsert_agent(&entry("one-more"), 11), Err(StoreError::Full(_))));
    // A replace at the limit is no new entry.
    let mut renamed = entry(&format!("a{}", BUILT_IN.len()));
    renamed.name = "renamed".into();
    store.upsert_agent(&renamed, 12).expect("a replace");
}

#[test]
fn e56_an_entry_that_fails_a_check_is_not_stored() {
    let store = store();
    let mut bad = entry("gemini");
    bad.command = vec!["/usr/local/bin/gemini".into()];
    assert!(matches!(store.upsert_agent(&bad, 10), Err(StoreError::Invalid(_))));
    assert_eq!(store.agent("gemini").expect("read"), None);
}

// ------------------------------------------------------------ remove

#[test]
fn e56_remove_an_entry() {
    let store = store();
    store.upsert_agent(&entry("gemini"), 10).expect("upsert");
    store.remove_agent("gemini").expect("remove");
    assert_eq!(store.agent("gemini").expect("read"), None);
    assert!(matches!(store.remove_agent("gemini"), Err(StoreError::NotFound(_))));
    for built in ["claude", "codex", "opencode", "antigravity"] {
        assert!(matches!(store.remove_agent(built), Err(StoreError::Refused(_))), "{built}");
    }
}

#[test]
fn e56_an_entry_that_a_chat_names_cannot_be_removed() {
    let store = store();
    store.upsert_agent(&entry("gemini"), 10).expect("upsert");
    let project_id = bastion_protocol::ids::new_id();
    store
        .insert_project(&bastion_store::ProjectRow {
            project_id: project_id.clone(),
            name: "app".into(),
            organization_id: store.first_organization_id().expect("an organization"),
            kind: pb::ProjectKind::Folder,
            origin_url: String::new(),
            main_path: "/x".into(),
            settings: Default::default(),
            branch_prefix: String::new(),
            created_ms: 2,
            chief: false,
        })
        .expect("a project");
    store
        .insert_workspace(&pb::Workspace {
            workspace_id: "w".into(),
            project_id,
            name: "caracas".into(),
            state: pb::WorkspaceState::Ready as i32,
            created_ms: 3,
            ..Default::default()
        })
        .expect("a workspace");
    for chat_id in ["c1", "c2"] {
        store
            .insert_chat(&ChatRow {
                chat_id: chat_id.into(),
                workspace_id: "w".into(),
                agent: "gemini".into(),
                account: "a".into(),
                title: String::new(),
                model: String::new(),
                effort: String::new(),
                native_session_id: String::new(),
                last_seq: 0,
                cuts: 0,
                created_ms: 4,
                active_ms: 4,
            })
            .expect("a chat");
    }
    match store.remove_agent("gemini") {
        Err(StoreError::Refused(text)) => assert!(text.contains("used by 2 chats"), "{text}"),
        other => panic!("refused: {other:?}"),
    }
    assert!(store.agent("gemini").expect("read").is_some());
}

// ------------------------------------------------------------ the checks of 3.1

#[test]
fn e56_the_agent_id() {
    for good in ["a", "gemini", "codex-local", "a1-2", &format!("a{}", "b".repeat(AGENT_ID_MAX - 1))] {
        check_entry(&entry(good)).unwrap_or_else(|error| panic!("{good}: {error}"));
    }
    for bad in [
        "",
        "1a",
        "-a",
        "Gemini",
        "a_b",
        "a.b",
        "a b",
        "é",
        &format!("a{}", "b".repeat(AGENT_ID_MAX)),
    ] {
        assert!(invalid(&entry(bad)), "{bad:?}");
    }
}

#[test]
fn e56_the_kind_and_the_flavor() {
    let mut no_kind = entry("x");
    no_kind.kind = pb::AgentKind::Unspecified as i32;
    assert!(invalid(&no_kind));
    let mut unknown = entry("x");
    unknown.kind = 99;
    assert!(invalid(&unknown));
    let mut opencode = entry("x");
    opencode.flavor = "opencode".into();
    check_entry(&opencode).expect("opencode is a flavor of ACP");
    let mut codex_flavor = opencode.clone();
    codex_flavor.kind = pb::AgentKind::Codex as i32;
    assert!(invalid(&codex_flavor), "the flavor is for ACP only");
    let mut other = entry("x");
    other.flavor = "gemini".into();
    assert!(invalid(&other));
}

#[test]
fn e56_the_name() {
    let mut agent = entry("x");
    agent.name = "é".repeat(AGENT_NAME_MAX);
    check_entry(&agent).expect("at the limit, counted in characters");
    agent.name = "é".repeat(AGENT_NAME_MAX + 1);
    assert!(invalid(&agent));
    agent.name = String::new();
    assert!(invalid(&agent));
    agent.name = "Two\nlines".into();
    assert!(invalid(&agent));
    agent.name = "Tab\there".into();
    assert!(invalid(&agent));
}

#[test]
fn e56_the_command_holds_no_path_of_the_host() {
    let with = |command: &[&str]| {
        let mut agent = entry("x");
        agent.command = command.iter().map(|part| part.to_string()).collect();
        agent
    };
    check_entry(&with(&["gemini", "--acp", "a/b"])).expect("a / inside a later entry is no path");
    for bad in [
        &[][..],
        &[""],
        &["/usr/bin/gemini"],
        &["bin/gemini"],
        &["~/gemini"],
        &["gemini", "/etc/x"],
        &["gemini", "~/x"],
    ] {
        assert!(invalid(&with(bad)), "{bad:?}");
    }
}

#[test]
fn e56_the_command_at_its_limits() {
    let mut agent = entry("x");
    agent.command = vec!["gemini".to_string(); AGENT_ARGS_MAX];
    check_entry(&agent).expect("AGENT_ARGS_MAX entries");
    agent.command.push("one-more".into());
    assert!(invalid(&agent));
    agent.command = vec!["gemini".into(), "a".repeat(AGENT_ARG_MAX_BYTES)];
    check_entry(&agent).expect("an entry of AGENT_ARG_MAX_BYTES");
    agent.command = vec!["gemini".into(), "a".repeat(AGENT_ARG_MAX_BYTES + 1)];
    assert!(invalid(&agent));
}

#[test]
fn e56_a_variable_that_looks_like_a_key_is_refused() {
    for name in [
        "API_KEY",
        "OPENAI_API_KEY",
        "github_token",
        "Token",
        "MY_SECRET",
        "MyPassword",
        "KEY",
    ] {
        let mut agent = entry("x");
        agent.env = vec![env(name, "x")];
        assert!(invalid(&agent), "{name}");
    }
    for name in ["KEYBOARD", "TOKENIZER", "SECRETS_DIR", "MONKEY_MODE"] {
        let mut agent = entry("x");
        agent.env = vec![env(name, "x")];
        check_entry(&agent).unwrap_or_else(|error| panic!("{name}: {error}"));
    }
}

#[test]
fn e56_a_variable_that_the_engine_sets_is_refused() {
    for name in [
        "CLAUDE_CONFIG_DIR",
        "CODEX_HOME",
        "OPENCODE_CONFIG_CONTENT",
        "BASTION_ROOT",
        "BASTION_",
        // Every name that starts with one of the five (3.1, S5c review).
        "CODEX_",
        "CODEX_SANDBOX",
        "CLAUDE_CONFIG",
        "CLAUDE_CONFIGX",
        "OPENCODE_CONFIG",
        "OPENCODE_CONFIG_DIR",
        "XDG_",
        "XDG_CONFIG_HOME",
        "XDG_DATA_HOME",
        "XDG_STATE_HOME",
        // And one whole name.
        "HOME",
    ] {
        let mut agent = entry("x");
        agent.env = vec![env(name, "x")];
        assert!(invalid(&agent), "{name}");
    }
    // `OPENCODE_CONFIG` would load a workspace file that 5.10 never checks.
    let mut local = entry("x");
    local.env = vec![env("OPENCODE_CONFIG", "opencode.local.json")];
    assert!(invalid(&local), "OPENCODE_CONFIG=opencode.local.json");
    // Names that only look alike are kept: another start, another case,
    // a longer whole name.
    for name in [
        "CODEX",
        "MY_CODEX_HOME",
        "CLAUDE_CODE_X",
        "OPENCODE_X",
        "codex_home",
        "HOMEDIR",
        "xdg_data_home",
        "Xdg_Data_Home",
        "MY_XDG_DATA_HOME",
        "XDG",
    ] {
        let mut agent = entry("x");
        agent.env = vec![env(name, "x")];
        check_entry(&agent).unwrap_or_else(|error| panic!("{name}: {error}"));
    }
}

#[test]
fn e56_the_names_and_values_of_variables() {
    for bad in ["", "1A", "A-B", "A B", "A=B", "É"] {
        let mut agent = entry("x");
        agent.env = vec![env(bad, "x")];
        assert!(invalid(&agent), "{bad:?}");
    }
    for bad_value in ["/Users/owner/x", "~/x"] {
        let mut agent = entry("x");
        agent.env = vec![env("MODE", bad_value)];
        assert!(invalid(&agent), "{bad_value}");
    }
    let mut twice = entry("x");
    twice.env = vec![env("MODE", "1"), env("MODE", "2")];
    assert!(invalid(&twice));
    let mut fine = entry("x");
    fine.env = vec![env("_mode", "a/b"), env("Mode2", "")];
    check_entry(&fine).expect("a / inside a value is no path at its start");
}

#[test]
fn e56_the_variables_at_their_limits() {
    let mut agent = entry("x");
    agent.env = (0..AGENT_ENV_MAX).map(|n| env(&format!("V{n}"), "x")).collect();
    check_entry(&agent).expect("AGENT_ENV_MAX variables");
    agent.env.push(env("ONE_MORE", "x"));
    assert!(invalid(&agent));
    agent.env = vec![env(&"N".repeat(AGENT_ENV_NAME_MAX), "x")];
    check_entry(&agent).expect("a name of AGENT_ENV_NAME_MAX");
    agent.env = vec![env(&"N".repeat(AGENT_ENV_NAME_MAX + 1), "x")];
    assert!(invalid(&agent));
    agent.env = vec![env("V", &"v".repeat(AGENT_ENV_VALUE_MAX_BYTES))];
    check_entry(&agent).expect("a value of AGENT_ENV_VALUE_MAX_BYTES");
    agent.env = vec![env("V", &"v".repeat(AGENT_ENV_VALUE_MAX_BYTES + 1))];
    assert!(invalid(&agent));
}

#[test]
fn e56_an_error_names_the_variable_and_never_its_value() {
    let mut agent = entry("x");
    agent.env = vec![env("MODE", "/Users/owner/secret-place")];
    let text = check_entry(&agent).expect_err("a path").to_string();
    assert!(text.contains("MODE"), "{text}");
    assert!(!text.contains("secret-place"), "{text}");
}

// ------------------------------------------------------------ 17.1

#[test]
fn e56_the_model_provider() {
    let mut codex = entry("x");
    codex.kind = pb::AgentKind::Codex as i32;
    codex.model_provider = Some(provider(vec!["m".into()]));
    check_entry(&codex).expect("Codex can have one");
    let mut opencode = entry("x");
    opencode.flavor = "opencode".into();
    opencode.model_provider = Some(provider(vec!["m".into()]));
    check_entry(&opencode).expect("OpenCode can have one");
    let mut plain = entry("x");
    plain.model_provider = Some(provider(vec!["m".into()]));
    assert!(invalid(&plain), "a plain ACP agent has none");
    let mut claude = entry("x");
    claude.kind = pb::AgentKind::Claude as i32;
    claude.model_provider = Some(provider(vec!["m".into()]));
    assert!(invalid(&claude));
    for (name, good) in [
        ("local", true),
        ("my_provider.v2-a", true),
        ("", false),
        ("a b", false),
        ("a/b", false),
        (&*"p".repeat(AGENT_ID_MAX), true),
        (&*"p".repeat(AGENT_ID_MAX + 1), false),
    ] {
        let mut agent = codex.clone();
        agent.model_provider = Some(pb::ModelProvider {
            provider: name.into(),
            models: vec!["m".into()],
        });
        assert_eq!(check_entry(&agent).is_ok(), good, "{name:?}");
    }
}

#[test]
fn e56_the_models_of_a_provider_at_their_limits() {
    let mut agent = entry("x");
    agent.kind = pb::AgentKind::Codex as i32;
    agent.model_provider = Some(provider((0..AGENT_MODELS_MAX).map(|n| format!("m{n}")).collect()));
    check_entry(&agent).expect("AGENT_MODELS_MAX models");
    agent.model_provider = Some(provider((0..=AGENT_MODELS_MAX).map(|n| format!("m{n}")).collect()));
    assert!(invalid(&agent));
    agent.model_provider = Some(provider(Vec::new()));
    assert!(invalid(&agent), "at least one model");
    agent.model_provider = Some(provider(vec!["m".repeat(EVENT_NAME_MAX_BYTES)]));
    check_entry(&agent).expect("a name of EVENT_NAME_MAX_BYTES");
    agent.model_provider = Some(provider(vec!["m".repeat(EVENT_NAME_MAX_BYTES + 1)]));
    assert!(invalid(&agent));
    agent.model_provider = Some(provider(vec![String::new()]));
    assert!(invalid(&agent));
}

// ------------------------------------------------------------ AGENT_ENTRY_MAX_BYTES

#[test]
fn e56_the_encoded_entry_at_its_limit() {
    // Variables of the largest value, until the entry is just at the limit.
    let mut agent = entry("x");
    agent.env.clear();
    let mut n = 0;
    while agent.encoded_len() + AGENT_ENV_VALUE_MAX_BYTES + 16 < AGENT_ENTRY_MAX_BYTES {
        agent.env.push(env(&format!("V{n}"), &"v".repeat(AGENT_ENV_VALUE_MAX_BYTES)));
        n += 1;
    }
    let room = AGENT_ENTRY_MAX_BYTES - agent.encoded_len();
    // One more variable whose value fills the room: name `W` (1 byte), the
    // tags and the lengths of the message take the rest.
    let mut value_len = room;
    loop {
        let mut trial = agent.clone();
        trial.env.push(env("W", &"w".repeat(value_len)));
        if trial.encoded_len() <= AGENT_ENTRY_MAX_BYTES {
            agent = trial;
            break;
        }
        value_len -= 1;
    }
    assert_eq!(
        agent.encoded_len(),
        AGENT_ENTRY_MAX_BYTES,
        "the test builds an entry of exactly the limit"
    );
    check_entry(&agent).expect("exactly AGENT_ENTRY_MAX_BYTES");
    agent.name.push('x');
    assert!(agent.encoded_len() > AGENT_ENTRY_MAX_BYTES);
    assert!(matches!(check_entry(&agent), Err(StoreError::Full(_))));
}
