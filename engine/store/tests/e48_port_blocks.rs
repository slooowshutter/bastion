//! Card E48: the port blocks of two engines of one host. Each engine has
//! its own store, so the stores cannot see each other: they are told
//! different starts (`port_block_start` of `state/settings.json`).

use std::collections::HashSet;

use bastion_core::limits::{PORT_BLOCK, PORT_FIRST, PORT_LAST};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_store::{Store, StoreError};

/// A store in a file with one project (as `e17_workspaces.rs` makes it),
/// and a way to add a workspace to it.
fn store() -> ((tempfile::TempDir, Store), impl Fn(&Store) -> String) {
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
    let add = move |store: &Store| {
        let workspace = pb::Workspace {
            workspace_id: new_id(),
            project_id: project_id.clone(),
            state: pb::WorkspaceState::Ready as i32,
            created_ms: 1,
            ..Default::default()
        };
        store.insert_workspace(&workspace).expect("workspace");
        workspace.workspace_id
    };
    ((dir, store), add)
}

fn ports_of(base: u32) -> impl Iterator<Item = u32> {
    base..base + PORT_BLOCK
}

#[test]
fn e48_two_stores_with_different_starts_never_hand_out_the_same_port() {
    let ((_a, stable), add_stable) = store();
    let ((_b, test), add_test) = store();
    let (mut of_stable, mut of_test) = (HashSet::new(), HashSet::new());
    for _ in 0..200 {
        let id = add_stable(&stable);
        of_stable.extend(ports_of(stable.take_port_block_from(&id, PORT_FIRST).expect("a block")));
        let id = add_test(&test);
        of_test.extend(ports_of(test.take_port_block_from(&id, 45_000).expect("a block")));
    }
    assert_eq!((of_stable.len(), of_test.len()), (2_000, 2_000));
    assert!(of_stable.is_disjoint(&of_test));
    assert_eq!(of_test.iter().min(), Some(&45_000));
    // With the same start they would: this is what the start is for.
    let ((_c, other), add_other) = store();
    let id = add_other(&other);
    assert_eq!(other.take_port_block(&id).expect("a block"), PORT_FIRST);
}

#[test]
fn e48_a_block_never_shares_a_port_with_a_block_of_an_earlier_start() {
    let ((_dir, store), add) = store();
    let first = add(&store);
    assert_eq!(store.take_port_block_from(&first, 41_005).expect("a block"), 41_005);
    // The start changed: 41000 to 41009 would share five ports with it.
    let second = add(&store);
    assert_eq!(store.take_port_block_from(&second, 41_000).expect("a block"), 41_020);
    let third = add(&store);
    assert_eq!(store.take_port_block_from(&third, 41_000).expect("a block"), 41_030);
    // A workspace keeps the block that it has, whatever the start is now.
    assert_eq!(store.take_port_block_from(&first, 50_000).expect("its block"), 41_005);
}

#[test]
fn e48_a_start_where_no_block_fits_is_refused() {
    let ((_dir, store), add) = store();
    let id = add(&store);
    for start in [0, PORT_LAST - PORT_BLOCK + 2, PORT_LAST + 1, 70_000, u32::MAX] {
        assert!(
            matches!(store.take_port_block_from(&id, start), Err(StoreError::Invalid(_))),
            "start {start}"
        );
    }
    assert_eq!(
        store.take_port_block_from(&id, PORT_LAST - PORT_BLOCK + 1).expect("the last block"),
        PORT_LAST - PORT_BLOCK + 1
    );
}
