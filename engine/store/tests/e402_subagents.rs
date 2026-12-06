//! Acceptance tests of card E402: the tables `subagent` and `device_tool`,
//! and the column `chat.parent_chat_id` (CONTRACTS-4.md sections 4.2 rules 5
//! to 7, 12.1, 12.2 and 14.2).

use std::collections::HashMap;

use bastion_protocol::pb;
use bastion_store::{ChatRow, DeviceToolRow, ProjectRow, Store, StoreError, SubAgentRow};

/// An organization whose ID sorts after the ID of the first organization.
const WORK: &str = "11111111-0000-4000-8000-000000000011";

fn store() -> Store {
    Store::open_in_memory(1_000).expect("open")
}

/// The first organization of the store, and the organization Work.
fn store_with_organizations() -> (Store, String) {
    let store = store();
    store
        .insert_organization(&pb::Organization {
            organization_id: WORK.into(),
            name: "Work".into(),
            created_ms: 2_000,
            ..Default::default()
        })
        .expect("an organization");
    let first = store.first_organization_id().expect("the first organization");
    (store, first)
}

fn subagent(subagent_id: &str, organization_id: &str, family: &str, name: &str) -> SubAgentRow {
    SubAgentRow {
        subagent_id: subagent_id.into(),
        organization_id: organization_id.into(),
        name: name.into(),
        family: family.into(),
        description: format!("Reviews code as {name}."),
        prompt: format!("You are {name}.\nSay \"why\" \\ briefly."),
        model: String::new(),
        tools: vec!["Read".into(), "Grep".into()],
        updated_ms: 3_000,
    }
}

fn without_prompt(row: &SubAgentRow) -> SubAgentRow {
    SubAgentRow {
        prompt: String::new(),
        ..row.clone()
    }
}

fn device(device_id: &str, name: &str) -> DeviceToolRow {
    DeviceToolRow {
        device_id: device_id.into(),
        name: name.into(),
        paired_ms: 4_000,
        seen_ms: 0,
    }
}

/// A store with one project, one workspace and the given chats in it.
fn store_with_chats(chat_ids: &[&str]) -> Store {
    let store = store();
    let organization_id = store.first_organization_id().expect("the first organization");
    store
        .insert_project(&ProjectRow {
            project_id: "project-1".into(),
            name: "app".into(),
            organization_id,
            kind: pb::ProjectKind::Git,
            origin_url: String::new(),
            main_path: "/tmp/app".into(),
            settings: pb::ProjectSettings {
                base_branch: "main".into(),
                ..Default::default()
            },
            branch_prefix: String::new(),
            created_ms: 1,
            chief: false,
        })
        .expect("a project");
    store
        .insert_workspace(&pb::Workspace {
            workspace_id: "ws-1".into(),
            project_id: "project-1".into(),
            name: "caracas".into(),
            state: pb::WorkspaceState::Ready as i32,
            created_ms: 2,
            ..Default::default()
        })
        .expect("a workspace");
    for chat_id in chat_ids {
        store
            .insert_chat(&ChatRow {
                chat_id: (*chat_id).into(),
                workspace_id: "ws-1".into(),
                agent: "claude".into(),
                account: "a".into(),
                title: String::new(),
                model: String::new(),
                effort: String::new(),
                native_session_id: String::new(),
                last_seq: 0,
                cuts: 0,
                created_ms: 3,
                active_ms: 3,
            })
            .expect("a chat");
    }
    store
}

#[test]
fn e402_subagent_roundtrip() {
    let (store, first) = store_with_organizations();
    let mut row = subagent("sub-1", &first, "claude", "reviewer");
    row.model = "claude-opus-4-1".into();
    store.upsert_subagent(&row).expect("insert");
    assert_eq!(store.subagent("sub-1").expect("read"), Some(row.clone()));
    assert_eq!(store.subagent("sub-9").expect("no row"), None);

    // A second upsert replaces the row; an empty `tools` list (all of them) comes back empty.
    let mut changed = row.clone();
    changed.description = "Reviews code, line by line.".into();
    changed.prompt = "A new prompt.".into();
    changed.model = String::new();
    changed.tools = Vec::new();
    changed.updated_ms = 9_000;
    store.upsert_subagent(&changed).expect("replace");
    assert_eq!(store.subagent("sub-1").expect("read"), Some(changed));

    // An organization that does not exist.
    assert!(matches!(
        store.upsert_subagent(&subagent("sub-2", "no-such-organization", "claude", "tester")),
        Err(StoreError::NotFound(_))
    ));
    assert_eq!(store.subagent("sub-2").expect("read"), None);

    store.remove_subagent("sub-1").expect("remove");
    assert_eq!(store.subagent("sub-1").expect("read"), None);
    assert!(matches!(store.remove_subagent("sub-1"), Err(StoreError::NotFound(_))));
}

#[test]
fn e402_subagent_unique_per_family() {
    let (store, first) = store_with_organizations();
    store
        .upsert_subagent(&subagent("sub-1", &first, "claude", "reviewer"))
        .expect("the first");
    assert!(matches!(
        store.upsert_subagent(&subagent("sub-2", &first, "claude", "reviewer")),
        Err(StoreError::Exists(_))
    ));
    assert_eq!(store.subagent("sub-2").expect("read"), None);
    // The same name in another family, or in another organization: fine.
    store
        .upsert_subagent(&subagent("sub-3", &first, "opencode", "reviewer"))
        .expect("another family");
    store
        .upsert_subagent(&subagent("sub-4", WORK, "claude", "reviewer"))
        .expect("another organization");
    // Its own name again: fine. A rename onto the name of another: refused.
    store
        .upsert_subagent(&subagent("sub-1", &first, "claude", "reviewer"))
        .expect("its own name");
    store
        .upsert_subagent(&subagent("sub-5", &first, "claude", "tester"))
        .expect("another name");
    assert!(matches!(
        store.upsert_subagent(&subagent("sub-5", &first, "claude", "reviewer")),
        Err(StoreError::Exists(_))
    ));
    assert_eq!(
        store.subagent("sub-5").expect("read").map(|row| row.name),
        Some("tester".to_string())
    );
}

#[test]
fn e402_list_without_prompt() {
    let (store, first) = store_with_organizations();
    let rows = [
        subagent("sub-1", WORK, "claude", "alpha"),
        subagent("sub-2", &first, "opencode", "beta"),
        subagent("sub-3", &first, "claude", "zeta"),
        subagent("sub-4", &first, "claude", "alpha"),
    ];
    for row in &rows {
        store.upsert_subagent(row).expect("a sub-agent");
    }
    // By organization, family, then name; every field but the prompt.
    let expected: Vec<SubAgentRow> = [&rows[3], &rows[2], &rows[1], &rows[0]].map(without_prompt).into();
    assert_eq!(store.subagents().expect("the list"), expected);
    // The prompt is still in the store.
    assert_eq!(store.subagent("sub-3").expect("read"), Some(rows[2].clone()));
}

#[test]
fn e402_subagents_of_with_prompts() {
    let (store, first) = store_with_organizations();
    let rows = [
        subagent("sub-1", &first, "claude", "zeta"),
        subagent("sub-2", &first, "claude", "alpha"),
        subagent("sub-3", &first, "opencode", "beta"),
        subagent("sub-4", WORK, "claude", "gamma"),
    ];
    for row in &rows {
        store.upsert_subagent(row).expect("a sub-agent");
    }
    assert_eq!(
        store.subagents_of(&first, "claude").expect("claude"),
        [rows[1].clone(), rows[0].clone()]
    );
    assert_eq!(store.subagents_of(&first, "opencode").expect("opencode"), [rows[2].clone()]);
    assert_eq!(store.subagents_of(WORK, "claude").expect("work"), [rows[3].clone()]);
    assert_eq!(store.subagents_of(WORK, "opencode").expect("none"), Vec::<SubAgentRow>::new());
}

#[test]
fn e402_count_subagents() {
    let (store, first) = store_with_organizations();
    assert_eq!(store.count_subagents(&first, "claude").expect("none"), 0);
    for (id, organization_id, family, name) in [
        ("sub-1", first.as_str(), "claude", "a"),
        ("sub-2", first.as_str(), "claude", "b"),
        ("sub-3", first.as_str(), "opencode", "a"),
        ("sub-4", WORK, "claude", "a"),
    ] {
        store
            .upsert_subagent(&subagent(id, organization_id, family, name))
            .expect("a sub-agent");
    }
    assert_eq!(store.count_subagents(&first, "claude").expect("count"), 2);
    assert_eq!(store.count_subagents(&first, "opencode").expect("count"), 1);
    assert_eq!(store.count_subagents(WORK, "claude").expect("count"), 1);
    assert_eq!(store.count_subagents(WORK, "opencode").expect("count"), 0);
    // A replace does not count twice; a remove counts down.
    store.upsert_subagent(&subagent("sub-1", &first, "claude", "c")).expect("replace");
    assert_eq!(store.count_subagents(&first, "claude").expect("count"), 2);
    store.remove_subagent("sub-2").expect("remove");
    assert_eq!(store.count_subagents(&first, "claude").expect("count"), 1);
}

#[test]
fn e402_device_name_unique_with_no_case() {
    let store = store();
    store.upsert_device_tool(&device("dev-1", "Marc's Mac")).expect("the first");
    assert!(matches!(
        store.upsert_device_tool(&device("dev-2", "MARC'S MAC")),
        Err(StoreError::Exists(_))
    ));
    assert_eq!(store.device_tools().expect("the list"), [device("dev-1", "Marc's Mac")]);

    // Its own name in another case: fine (registering again updates the name).
    store.upsert_device_tool(&device("dev-1", "marc's mac")).expect("its own name");
    store.upsert_device_tool(&device("dev-2", "Studio")).expect("another name");
    assert_eq!(
        store.device_tools().expect("the list"),
        [device("dev-1", "marc's mac"), device("dev-2", "Studio")]
    );
}

#[test]
fn e402_device_seen() {
    let store = store();
    store.upsert_device_tool(&device("dev-1", "Mac")).expect("a device");
    assert_eq!(store.device_tools().expect("the list")[0].seen_ms, 0);
    store.set_device_seen("dev-1", 9_000).expect("seen");
    let mut seen = device("dev-1", "Mac");
    seen.seen_ms = 9_000;
    assert_eq!(store.device_tools().expect("the list"), [seen]);
    assert!(matches!(store.set_device_seen("dev-9", 9_000), Err(StoreError::NotFound(_))));
}

#[test]
fn e402_remove_device_tool() {
    let store = store();
    store.upsert_device_tool(&device("dev-1", "Mac")).expect("a device");
    store.upsert_device_tool(&device("dev-2", "Studio")).expect("a device");
    assert!(store.remove_device_tool("dev-1").expect("remove"));
    assert!(!store.remove_device_tool("dev-1").expect("no row"));
    assert_eq!(store.device_tools().expect("the list"), [device("dev-2", "Studio")]);
    // The name is free again.
    store
        .upsert_device_tool(&device("dev-3", "MAC"))
        .expect("the name of a removed device");
}

#[test]
fn e402_parent_chat_id_written_once() {
    let store = store_with_chats(&["chat-parent", "chat-child", "chat-other"]);
    assert_eq!(store.parent_chat_id("chat-child").expect("a chat of the owner"), "");
    store.set_parent_chat_id("chat-child", "chat-parent").expect("the first write");
    assert_eq!(store.parent_chat_id("chat-child").expect("read"), "chat-parent");
    // The same value again: Ok. Another value: refused, and the first stays.
    store.set_parent_chat_id("chat-child", "chat-parent").expect("the same value");
    assert!(matches!(
        store.set_parent_chat_id("chat-child", "chat-other"),
        Err(StoreError::Refused(_))
    ));
    assert_eq!(store.parent_chat_id("chat-child").expect("read"), "chat-parent");
    assert_eq!(store.parent_chat_id("chat-parent").expect("read"), "");
    // The chat row reads as before.
    assert!(store.chat("chat-child").expect("read").is_some());

    assert!(matches!(store.parent_chat_id("chat-gone"), Err(StoreError::NotFound(_))));
    assert!(matches!(
        store.set_parent_chat_id("chat-gone", "chat-parent"),
        Err(StoreError::NotFound(_))
    ));
}

#[test]
fn e402_parent_chat_ids_only_with_parent() {
    let store = store_with_chats(&["chat-parent", "chat-child", "chat-grandchild", "chat-other"]);
    assert_eq!(store.parent_chat_ids().expect("none yet"), HashMap::new());
    store.set_parent_chat_id("chat-child", "chat-parent").expect("child");
    store.set_parent_chat_id("chat-grandchild", "chat-child").expect("grandchild");
    let expected: HashMap<String, String> = [
        ("chat-child".to_string(), "chat-parent".to_string()),
        ("chat-grandchild".to_string(), "chat-child".to_string()),
    ]
    .into();
    assert_eq!(store.parent_chat_ids().expect("the map"), expected);
}
