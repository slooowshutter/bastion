//! Tests of card S5e: migration 0004 and the new columns of the store
//! (CONTRACTS-5.md section 21).

use bastion_protocol::pb;
use bastion_store::chats::CLAUDE_CAPABILITIES;
use bastion_store::{ChatRow, SCHEMA_VERSION, Store, StoreError};
use rusqlite::Connection;

const PART2: &str = include_str!("../../migrations/0001_part2.sql");
const PART3: &str = include_str!("../../migrations/0002_part3.sql");
const PART6: &str = include_str!("../../migrations/0003_part6.sql");

/// A store as a build of part 6 left it: three files, a workspace, two chats.
fn store_of_version_3(path: &std::path::Path) {
    let conn = Connection::open(path).expect("raw");
    for sql in [PART2, PART3, PART6] {
        conn.execute_batch(sql).expect("a file of before");
    }
    conn.pragma_update(None, "user_version", 3).expect("set");
    conn.execute_batch(
        "INSERT INTO organization (organization_id, name, created_ms) VALUES ('o', 'Old', 5);
         INSERT INTO project (project_id, name, organization_id, kind, main_path, base_branch, copy_list,
             shared_folders, rebuildable, created_ms) VALUES ('p', 'app', 'o', 'git', '/x', 'main', '[]', '[]', '[]', 6);
         INSERT INTO workspace (workspace_id, project_id, name, state, created_ms) VALUES ('w', 'p', 'caracas', 2, 7);
         INSERT INTO chat (chat_id, workspace_id, agent, account, title, native_session_id, last_seq, created_ms, active_ms)
             VALUES ('c1', 'w', 'claude', 'a', 'Fix it', 'session-1', 12, 8, 9);
         INSERT INTO chat (chat_id, workspace_id, agent, account, created_ms, active_ms)
             VALUES ('c2', 'w', 'claude', 'b', 10, 10);",
    )
    .expect("rows of part 6");
}

fn claude_capabilities() -> Vec<String> {
    CLAUDE_CAPABILITIES.iter().map(|name| name.to_string()).collect()
}

#[test]
fn s5e_a_store_of_version_3_moves_to_4_and_its_chats_get_the_claude_capabilities() {
    let dir = tempfile::tempdir().expect("temp dir");
    let path = dir.path().join("bastion.db");
    store_of_version_3(&path);

    let store = Store::open(&path, 9_000).expect("open");
    assert_eq!(SCHEMA_VERSION, 22);
    assert_eq!(store.version().expect("version"), SCHEMA_VERSION);
    // The chats are kept as they were.
    let chat = store.chat("c1").expect("read").expect("the chat");
    assert_eq!(
        (
            chat.agent.as_str(),
            chat.title.as_str(),
            chat.native_session_id.as_str(),
            chat.last_seq
        ),
        ("claude", "Fix it", "session-1", 12)
    );
    assert_eq!(store.chats().expect("all").len(), 2);
    // Rule 3: each chat of before has the list of 3.6 for `claude`.
    assert_eq!(
        CLAUDE_CAPABILITIES,
        ["images", "model_list", "effort", "deny_message", "account", "limits"]
    );
    for chat_id in ["c1", "c2"] {
        assert_eq!(store.chat_capabilities(chat_id).expect("read"), claude_capabilities());
    }
    // The workspace has none of the new values.
    for kind in [pb::AgentKind::Codex, pb::AgentKind::Acp, pb::AgentKind::Claude] {
        assert_eq!(store.config_ok("w", kind).expect("read"), None);
    }
    assert!(store.nested_reported("w").expect("read").is_empty());
    drop(store);

    // A second start runs nothing again and changes no list.
    let store = Store::open(&path, 9_001).expect("open again");
    assert_eq!(store.version().expect("version"), SCHEMA_VERSION);
    store.set_chat_capabilities("c2", &[]).expect("write");
    drop(store);
    let store = Store::open(&path, 9_002).expect("open again");
    assert!(store.chat_capabilities("c2").expect("read").is_empty());
    assert_eq!(store.chat_capabilities("c1").expect("read"), claude_capabilities());
}

#[test]
fn s5e_the_table_agent_exists_and_is_empty() {
    let dir = tempfile::tempdir().expect("temp dir");
    let path = dir.path().join("bastion.db");
    drop(Store::open(&path, 1).expect("open"));
    let conn = Connection::open(&path).expect("raw");
    let (count, strict): (i64, i64) = conn
        .query_row(
            "SELECT (SELECT count(*) FROM agent), (SELECT strict FROM pragma_table_list WHERE name = 'agent')",
            [],
            |row| Ok((row.get(0)?, row.get(1)?)),
        )
        .expect("the table");
    assert_eq!((count, strict), (0, 1), "the built-in entries are card E56");
    let mut columns: Vec<String> = conn
        .prepare("SELECT name FROM pragma_table_info('agent')")
        .expect("columns")
        .query_map([], |row| row.get(0))
        .expect("columns")
        .map(|name| name.expect("a name"))
        .collect();
    columns.sort();
    assert_eq!(
        columns,
        [
            "agent_id",
            "built_in",
            "command",
            "created_ms",
            "env",
            "flavor",
            "kind",
            "models",
            "name",
            "position",
            "provider"
        ]
    );
}

/// A store with a project, a workspace `w` and a chat `c`, made through
/// the API of the store.
fn store_with_chat() -> Store {
    let store = Store::open_in_memory(1).expect("open");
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
    store
        .insert_chat(&ChatRow {
            chat_id: "c".into(),
            workspace_id: "w".into(),
            agent: "claude".into(),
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
    store
}

#[test]
fn s5e_the_capabilities_of_a_chat_are_written_and_read() {
    let store = store_with_chat();
    assert!(store.chat_capabilities("c").expect("read").is_empty(), "a new row has none");
    let list = vec!["model_list".to_string(), "effort".to_string()];
    store.set_chat_capabilities("c", &list).expect("write");
    assert_eq!(store.chat_capabilities("c").expect("read"), list);
    assert!(matches!(store.chat_capabilities("none"), Err(StoreError::NotFound(_))));
    assert!(matches!(store.set_chat_capabilities("none", &list), Err(StoreError::NotFound(_))));
}

#[test]
fn s5e_the_allowed_configs_and_the_reported_repositories_of_a_workspace() {
    let store = store_with_chat();
    let digest = "a".repeat(64);
    store.set_config_ok("w", pb::AgentKind::Codex, Some(&digest)).expect("write");
    assert_eq!(store.config_ok("w", pb::AgentKind::Codex).expect("read"), Some(digest.clone()));
    assert_eq!(
        store.config_ok("w", pb::AgentKind::Acp).expect("read"),
        None,
        "one column for each kind"
    );
    assert_eq!(store.config_ok("w", pb::AgentKind::Claude).expect("read"), None);
    store.set_config_ok("w", pb::AgentKind::Codex, None).expect("clear");
    assert_eq!(store.config_ok("w", pb::AgentKind::Codex).expect("read"), None);
    assert!(matches!(
        store.config_ok("w", pb::AgentKind::Unspecified),
        Err(StoreError::Invalid(_))
    ));
    assert!(matches!(
        store.config_ok("none", pb::AgentKind::Codex),
        Err(StoreError::NotFound(_))
    ));
    assert!(matches!(
        store.set_config_ok("none", pb::AgentKind::Claude, Some(&digest)),
        Err(StoreError::NotFound(_))
    ));

    let paths = vec!["sub".to_string(), "a/*".to_string(), ":colon é".to_string()];
    store.set_nested_reported("w", &paths).expect("write");
    assert_eq!(store.nested_reported("w").expect("read"), paths);
    assert!(matches!(store.nested_reported("none"), Err(StoreError::NotFound(_))));
    assert!(matches!(store.set_nested_reported("none", &paths), Err(StoreError::NotFound(_))));
    // The workspace itself reads as before.
    assert_eq!(store.workspace("w").expect("read").expect("it").name, "caracas");
}
