//! Acceptance tests of card E17: workspaces, port blocks and intents.
//! CONTRACTS-2.md sections 2, 6.1 (step 6) and 10.

use bastion_core::limits::{PORT_BLOCK, PORT_FIRST, PORT_LAST};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb::{self, ErrorCode, WorkspaceState, WorkspaceStep};
use bastion_store::{Store, StoreError};

/// A store in a file with one project, made with the `sqlite3` program of
/// the system, so that this card does not need the code of card E16.
fn store_with_project() -> (tempfile::TempDir, Store, String) {
    let dir = tempfile::tempdir().expect("temp dir");
    let path = dir.path().join("bastion.db");
    let store = Store::open(&path, 1_000).expect("open");
    let project_id = new_id();
    let sql = format!(
        "INSERT INTO project (project_id, name, organization_id, kind, main_path, base_branch, copy_list, shared_folders, rebuildable, created_ms)
         VALUES ('{project_id}', 'alpha', '{}', 'git', '/x/alpha', 'main', '[]', '[]', '[]', 1)",
        store.first_organization_id().expect("organization")
    );
    let done = std::process::Command::new("sqlite3")
        .arg(&path)
        .arg(sql)
        .status()
        .expect("the sqlite3 program of the system");
    assert!(done.success());
    (dir, store, project_id)
}

fn workspace(project_id: &str, created_ms: u64) -> pb::Workspace {
    pb::Workspace {
        workspace_id: new_id(),
        project_id: project_id.into(),
        state: WorkspaceState::Creating as i32,
        step: WorkspaceStep::Name as i32,
        created_ms,
        ..Default::default()
    }
}

#[test]
fn e17_a_workspace_round_trips_with_every_field() {
    let (_dir, store, project_id) = store_with_project();
    let first = workspace(&project_id, 3_000);
    let second = workspace(&project_id, 2_000);
    store.insert_workspace(&first).expect("first");
    store.insert_workspace(&second).expect("second");
    assert_eq!(store.workspaces().expect("list"), [second.clone(), first.clone()]);
    assert_eq!(store.workspaces_of(&project_id).expect("of the project").len(), 2);
    assert!(store.workspaces_of(&new_id()).expect("of another").is_empty());
    assert_eq!(store.workspace(&new_id()).expect("none"), None);
    assert!(matches!(store.insert_workspace(&first), Err(StoreError::Exists(_))));
    assert!(matches!(
        store.insert_workspace(&workspace(&new_id(), 1)),
        Err(StoreError::NotFound(_))
    ));

    let failed = pb::Workspace {
        name: "caracas-2".into(),
        branch: "marc/caracas-2".into(),
        start_ref: "origin/main".into(),
        state: WorkspaceState::Failed as i32,
        step: WorkspaceStep::Shared as i32,
        error: Some(pb::Error {
            code: ErrorCode::FailedPrecondition as i32,
            message: "git tracks data/".into(),
        }),
        setup_terminal_id: new_id(),
        ..first.clone()
    };
    // An update never changes the project or the creation time.
    let asked = pb::Workspace {
        project_id: new_id(),
        created_ms: 5,
        ..failed.clone()
    };
    store.update_workspace(&asked).expect("update");
    assert_eq!(store.workspace(&first.workspace_id).expect("read"), Some(failed.clone()));
    assert_eq!(store.count_workspaces_in(WorkspaceState::Failed).expect("count"), 1);
    assert_eq!(store.count_workspaces_in(WorkspaceState::Creating).expect("count"), 1);

    // Ready again: the error is gone.
    let ready = pb::Workspace {
        state: WorkspaceState::Ready as i32,
        step: WorkspaceStep::Unspecified as i32,
        error: None,
        ..failed
    };
    store.update_workspace(&ready).expect("update");
    assert_eq!(store.workspace(&first.workspace_id).expect("read"), Some(ready));

    assert!(matches!(
        store.update_workspace(&workspace(&project_id, 1)),
        Err(StoreError::NotFound(_))
    ));
    store.remove_workspace(&second.workspace_id).expect("remove");
    assert!(matches!(store.remove_workspace(&second.workspace_id), Err(StoreError::NotFound(_))));
    assert_eq!(store.workspaces().expect("list").len(), 1);
}

#[test]
fn e17_port_blocks_are_the_lowest_free_ones() {
    let (_dir, store, project_id) = store_with_project();
    let all: Vec<pb::Workspace> = (0..4).map(|i| workspace(&project_id, 2_000 + i)).collect();
    for one in &all {
        store.insert_workspace(one).expect("insert");
    }
    assert_eq!(store.take_port_block(&all[0].workspace_id).expect("first"), PORT_FIRST);
    assert_eq!(
        store.take_port_block(&all[1].workspace_id).expect("second"),
        PORT_FIRST + PORT_BLOCK
    );
    assert_eq!(
        store.take_port_block(&all[2].workspace_id).expect("third"),
        PORT_FIRST + 2 * PORT_BLOCK
    );
    // The block is in the row, and a second call gives the same one.
    assert_eq!(
        store.workspace(&all[1].workspace_id).expect("read").expect("there").port_base,
        PORT_FIRST + PORT_BLOCK
    );
    assert_eq!(store.take_port_block(&all[1].workspace_id).expect("again"), PORT_FIRST + PORT_BLOCK);

    // A workspace that is removed frees its block, and so does an archived one.
    store.remove_workspace(&all[0].workspace_id).expect("remove");
    let mut archived = store.workspace(&all[1].workspace_id).expect("read").expect("there");
    archived.state = WorkspaceState::Archived as i32;
    store.update_workspace(&archived).expect("archive");
    assert_eq!(store.take_port_block(&all[3].workspace_id).expect("the lowest free"), PORT_FIRST);
    let fifth = workspace(&project_id, 9_000);
    store.insert_workspace(&fifth).expect("insert");
    assert_eq!(
        store.take_port_block(&fifth.workspace_id).expect("the block of the archived one"),
        PORT_FIRST + PORT_BLOCK
    );
    assert!(matches!(store.take_port_block(&new_id()), Err(StoreError::NotFound(_))));
}

#[test]
fn e17_no_block_passes_the_last_port() {
    let (_dir, store, project_id) = store_with_project();
    // The last block that fits, taken by hand.
    let last_base = PORT_FIRST + ((PORT_LAST + 1 - PORT_FIRST) / PORT_BLOCK - 1) * PORT_BLOCK;
    assert!(last_base + PORT_BLOCK - 1 <= PORT_LAST && last_base + 2 * PORT_BLOCK - 1 > PORT_LAST);
    let blocks = (last_base - PORT_FIRST) / PORT_BLOCK + 1;
    let mut ids = Vec::new();
    for i in 0..blocks {
        let one = workspace(&project_id, 2_000 + u64::from(i));
        store.insert_workspace(&one).expect("insert");
        ids.push(one.workspace_id);
    }
    for (i, id) in ids.iter().enumerate() {
        assert_eq!(store.take_port_block(id).expect("a block"), PORT_FIRST + i as u32 * PORT_BLOCK);
    }
    let one_more = workspace(&project_id, 99_000);
    store.insert_workspace(&one_more).expect("insert");
    assert!(matches!(store.take_port_block(&one_more.workspace_id), Err(StoreError::Full(_))));
    assert_eq!(store.workspace(&one_more.workspace_id).expect("read").expect("there").port_base, 0);
}

#[test]
fn e17_intents_open_step_and_close() {
    let (_dir, store, _project_id) = store_with_project();
    let subject = new_id();
    let first = store.open_intent("create_workspace", &subject, 2_000).expect("open");
    let second = store.open_intent("create_workspace", &new_id(), 1_000).expect("open");
    assert_ne!(first, second);
    store.set_intent_step(&first, 4).expect("step");
    let open = store.open_intents().expect("list");
    assert_eq!(
        open.iter().map(|i| i.intent_id.as_str()).collect::<Vec<_>>(),
        [second.as_str(), first.as_str()]
    );
    assert_eq!(
        (
            open[1].kind.as_str(),
            open[1].subject_id.as_str(),
            open[1].step,
            open[1].created_ms,
            open[1].done_ms
        ),
        ("create_workspace", subject.as_str(), 4, 2_000, None)
    );

    store.close_intent(&first, 5_000).expect("close");
    store.close_intent(&first, 6_000).expect("close again");
    let open = store.open_intents().expect("list");
    assert_eq!(open.len(), 1);
    assert_eq!(open[0].intent_id, second);
    assert!(matches!(store.set_intent_step(&new_id(), 1), Err(StoreError::NotFound(_))));
    assert!(matches!(store.close_intent(&new_id(), 1), Err(StoreError::NotFound(_))));
}
