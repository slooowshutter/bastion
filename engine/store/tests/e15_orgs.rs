//! Acceptance tests of card E15: the engine values, organizations with their
//! accounts, and GitHub logins. CONTRACTS-2.md section 2.

use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_store::{FIRST_ORGANIZATION, GitLoginRow, Store, StoreError};

fn store() -> Store {
    Store::open_in_memory(1_000).expect("open")
}

fn organization(name: &str, created_ms: u64) -> pb::Organization {
    pb::Organization {
        organization_id: new_id(),
        name: name.into(),
        created_ms,
        ..Default::default()
    }
}

fn account(agent: &str, name: &str) -> pb::AgentAccount {
    pb::AgentAccount {
        account_id: new_id(),
        agent: agent.into(),
        name: name.into(),
    }
}

#[test]
fn e15_engine_values_and_the_start_count() {
    let store = store();
    assert_eq!(store.engine_value("host_id").expect("read"), None);
    store.set_engine_value("host_id", "abc").expect("set");
    store.set_engine_value("host_id", "def").expect("set again");
    assert_eq!(store.engine_value("host_id").expect("read"), Some("def".to_string()));
    assert_eq!(store.count_start().expect("first"), 1);
    assert_eq!(store.count_start().expect("second"), 2);
    assert_eq!(store.engine_value("starts").expect("read"), Some("2".to_string()));
}

#[test]
fn e15_a_new_store_has_the_first_organization() {
    let store = store();
    let all = store.organizations().expect("list");
    assert_eq!(all.len(), 1);
    assert_eq!(all[0].name, FIRST_ORGANIZATION);
    assert_eq!(all[0].created_ms, 1_000);
    assert_eq!(all[0].git_login_id, "");
    assert_eq!(store.first_organization().expect("first"), all[0]);
    assert_eq!(store.organization(&all[0].organization_id).expect("one"), Some(all[0].clone()));
    assert_eq!(store.organization(&new_id()).expect("none"), None);
}

#[test]
fn e15_organizations_keep_their_order_and_their_accounts() {
    let store = store();
    let mut work = organization("Work", 3_000);
    work.accounts = vec![
        account("claude", "Claude a"),
        account("claude", "Claude b"),
        account("codex", "Codex"),
    ];
    work.git_name = "Marc".into();
    work.git_email = "marc@example.com".into();
    let side = organization("Side", 2_000);
    store.insert_organization(&work).expect("work");
    store.insert_organization(&side).expect("side");
    let names: Vec<String> = store.organizations().expect("list").into_iter().map(|o| o.name).collect();
    assert_eq!(names, [FIRST_ORGANIZATION, "Side", "Work"]);
    assert_eq!(store.organization(&work.organization_id).expect("read"), Some(work.clone()));

    // An update replaces the list of accounts, in its new order.
    work.accounts = vec![work.accounts[1].clone(), work.accounts[0].clone()];
    work.name = "Work 2".into();
    let created = work.created_ms;
    work.created_ms = 9; // An update never changes the creation time.
    store.update_organization(&work).expect("update");
    work.created_ms = created;
    assert_eq!(store.organization(&work.organization_id).expect("read"), Some(work));
}

#[test]
fn e15_names_are_unique_without_case() {
    let store = store();
    let work = organization("Work", 2_000);
    store.insert_organization(&work).expect("work");
    assert!(matches!(
        store.insert_organization(&organization("WORK", 3_000)),
        Err(StoreError::Exists(_))
    ));
    assert!(matches!(store.insert_organization(&work), Err(StoreError::Exists(_))));
    // A rename to the name of another organization is refused. To its own name: fine.
    let mut first = store.first_organization().expect("first");
    first.name = "work".into();
    assert!(matches!(store.update_organization(&first), Err(StoreError::Exists(_))));
    let mut same = work.clone();
    same.name = "WORK".into();
    store.update_organization(&same).expect("its own name in another case");
    assert!(matches!(
        store.update_organization(&organization("Nobody", 1)),
        Err(StoreError::NotFound(_))
    ));
}

#[test]
fn e15_logins_and_the_organizations_that_use_them() {
    let store = store();
    let login = GitLoginRow {
        git_login_id: new_id(),
        name: "personal".into(),
        created_ms: 5_000,
    };
    let second = GitLoginRow {
        git_login_id: new_id(),
        name: "work".into(),
        created_ms: 4_000,
    };
    store.insert_git_login(&login).expect("insert");
    store.insert_git_login(&second).expect("insert");
    assert_eq!(store.git_logins().expect("list"), [second.clone(), login.clone()]);
    assert_eq!(store.git_login(&login.git_login_id).expect("one"), Some(login.clone()));
    assert_eq!(store.git_login(&new_id()).expect("none"), None);
    let twin = GitLoginRow {
        git_login_id: new_id(),
        name: "Personal".into(),
        created_ms: 1,
    };
    assert!(matches!(store.insert_git_login(&twin), Err(StoreError::Exists(_))));

    // An organization points at a login that exists, or at none.
    let mut work = organization("Work", 2_000);
    work.git_login_id = new_id();
    assert!(matches!(store.insert_organization(&work), Err(StoreError::NotFound(_))));
    work.git_login_id = login.git_login_id.clone();
    store.insert_organization(&work).expect("with a login");
    let mut first = store.first_organization().expect("first");
    first.git_login_id = login.git_login_id.clone();
    store.update_organization(&first).expect("the same login for two organizations");
    let users: Vec<String> = store
        .organizations_of_login(&login.git_login_id)
        .expect("users")
        .into_iter()
        .map(|o| o.name)
        .collect();
    assert_eq!(users, [FIRST_ORGANIZATION, "Work"]);
    assert!(store.organizations_of_login(&second.git_login_id).expect("users").is_empty());

    // Back to no login.
    first.git_login_id.clear();
    store.update_organization(&first).expect("no login");
    assert_eq!(store.first_organization().expect("first").git_login_id, "");
    first.git_login_id = new_id();
    assert!(matches!(store.update_organization(&first), Err(StoreError::NotFound(_))));
}

#[test]
fn e15_everything_is_still_there_after_a_reopen() {
    let dir = tempfile::tempdir().expect("temp dir");
    let path = dir.path().join("bastion.db");
    let mut work = organization("Work", 2_000);
    work.accounts = vec![account("claude", "Claude a")];
    {
        let store = Store::open(&path, 1_000).expect("open");
        store.insert_organization(&work).expect("insert");
        store.set_engine_value("host_id", "h").expect("set");
    }
    let store = Store::open(&path, 9_000).expect("open again");
    assert_eq!(store.organization(&work.organization_id).expect("read"), Some(work));
    assert_eq!(store.engine_value("host_id").expect("read"), Some("h".to_string()));
    assert_eq!(store.organizations().expect("list").len(), 2);
}
