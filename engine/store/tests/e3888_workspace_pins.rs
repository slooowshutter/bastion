use bastion_protocol::ids::new_id;
use bastion_protocol::pb::{ProjectKind, SetWorkspacePin, Workspace, WorkspacePin, WorkspaceState};
use bastion_store::{FIRST_ORGANIZATION_ID, ProjectRow, Store, StoreError};

fn ready(store: &Store) -> Workspace {
    let project_id = new_id();
    store
        .insert_project(&ProjectRow {
            project_id: project_id.clone(),
            organization_id: FIRST_ORGANIZATION_ID.into(),
            name: "example".into(),
            kind: ProjectKind::Git,
            main_path: "/example".into(),
            origin_url: String::new(),
            settings: Default::default(),
            branch_prefix: String::new(),
            created_ms: 1,
            chief: false,
        })
        .expect("project");
    let workspace = Workspace {
        workspace_id: new_id(),
        project_id,
        state: WorkspaceState::Ready as i32,
        created_ms: 2,
        ..Default::default()
    };
    store.insert_workspace(&workspace).expect("workspace");
    workspace
}

fn set(workspace: &Workspace, pinned: bool) -> SetWorkspacePin {
    SetWorkspacePin {
        workspace_id: workspace.workspace_id.clone(),
        created_ms: workspace.created_ms,
        expected_changed_ms: workspace.pin.map_or(0, |pin| pin.changed_ms),
        pinned,
    }
}

#[test]
fn e3888_unpin_is_a_decision_and_revisions_survive_a_clock_rollback() {
    let store = Store::open_in_memory(1).expect("store");
    let space = ready(&store);
    let first = store.set_workspace_pin(&set(&space, false), 10).expect("unpin");
    assert_eq!(
        first.pin,
        Some(WorkspacePin {
            pinned: false,
            changed_ms: 10
        })
    );
    assert_eq!(store.set_workspace_pin(&set(&first, false), 12).expect("same"), first);
    let second = store.set_workspace_pin(&set(&first, true), 10).expect("pin");
    assert_eq!(
        second.pin,
        Some(WorkspacePin {
            pinned: true,
            changed_ms: 11
        })
    );
    let latest = store.set_workspace_pin(&set(&second, false), 3).expect("unpin");
    assert_eq!(
        latest.pin,
        Some(WorkspacePin {
            pinned: false,
            changed_ms: 12
        })
    );
    for stale in [&space, &first, &second] {
        assert!(matches!(
            store.set_workspace_pin(&set(stale, false), 20),
            Err(StoreError::Refused(_))
        ));
    }
    assert_eq!(store.workspaces_of(&space.project_id).expect("project"), [latest]);
}

#[test]
fn e3888_pin_survives_old_workspace_writes_archive_restore_and_reopen() {
    let dir = tempfile::tempdir().expect("folder");
    let path = dir.path().join("bastion.db");
    let store = Store::open(&path, 1).expect("store");
    let mut stale = ready(&store);
    let pinned = store.set_workspace_pin(&set(&stale, true), 20).expect("pin");
    for (state, archived_ms) in [
        (WorkspaceState::Archived, 30),
        (WorkspaceState::Ready, 30),
        (WorkspaceState::Moving, 0),
        (WorkspaceState::Moved, 0),
    ] {
        stale.state = state as i32;
        stale.archived_ms = archived_ms;
        store.update_workspace(&stale).expect("old copy");
        assert!(matches!(
            store.set_workspace_pin(&set(&pinned, false), 31),
            Err(StoreError::Refused(_))
        ));
    }
    stale.state = WorkspaceState::Ready as i32;
    store.update_workspace(&stale).expect("restore");
    let unpinned = store.set_workspace_pin(&set(&pinned, false), 40).expect("unpin");
    drop(store);
    let store = Store::open(&path, 50).expect("reopen");
    assert_eq!(store.workspaces().expect("all"), [unpinned]);
}

#[test]
fn e3888_both_deletions_clear_only_their_own_pin_and_insert_never_imports_one() {
    let store = Store::open_in_memory(1).expect("store");
    let space = ready(&store);
    let pinned = store.set_workspace_pin(&set(&space, true), 10).expect("pin");
    let mut from_elsewhere = pinned.clone();
    from_elsewhere.workspace_id = new_id();
    store.insert_workspace(&from_elsewhere).expect("insert");
    assert!(
        store
            .workspace(&from_elsewhere.workspace_id)
            .expect("read")
            .expect("row")
            .pin
            .is_none()
    );
    from_elsewhere.pin = None;
    let other = store.set_workspace_pin(&set(&from_elsewhere, true), 11).expect("other pin");
    store.remove_workspace(&space.workspace_id).expect("remove");
    store.insert_workspace(&pinned).expect("reuse");
    assert_eq!(store.workspace(&space.workspace_id).expect("clean"), Some(space.clone()));
    assert_eq!(store.workspace(&other.workspace_id).expect("other"), Some(other));
    store.set_workspace_pin(&set(&space, false), 12).expect("unpin");
    store.delete_workspace_rows(&space.workspace_id, "intent", 15).expect("delete");
    store.insert_workspace(&space).expect("reuse again");
    assert_eq!(store.workspace(&space.workspace_id).expect("clean"), Some(space));
}

#[test]
fn e3888_a_corrupt_pin_or_revision_overflow_cannot_be_overwritten() {
    let store = Store::open_in_memory(1).expect("store");
    let space = ready(&store);
    let key = format!("workspace_pin:{}", space.workspace_id);
    for value in ["bad", "[false,0]", "[true,-1]", "[false,1,2]", "[3,6]"] {
        store.set_engine_value(&key, value).expect("break pin");
        assert!(matches!(
            store.set_workspace_pin(&set(&space, true), 2),
            Err(StoreError::Corrupt(_))
        ));
        assert_eq!(store.engine_value(&key).expect("raw").as_deref(), Some(value));
    }
    let value = format!("[false,{}]", u64::MAX);
    store.set_engine_value(&key, &value).expect("last revision");
    let last = store.workspace(&space.workspace_id).expect("read").expect("row");
    assert!(matches!(store.set_workspace_pin(&set(&last, true), 2), Err(StoreError::Corrupt(_))));
    assert_eq!(store.workspace(&space.workspace_id).expect("unchanged"), Some(last));
}
