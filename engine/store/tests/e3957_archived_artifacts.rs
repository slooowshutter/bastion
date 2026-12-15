use bastion_protocol::ids::new_id;
use bastion_protocol::pb::{ProjectKind, ReadWorkspaceArtifact, SaveArtifact, Workspace, WorkspaceState, change_saved_artifact::Action};
use bastion_store::{FIRST_ORGANIZATION_ID, ProjectRow, Result, Store, StoreError};
use sha2::{Digest, Sha256};

const CONTENT: &str = "<h1>Crème brûlée</h1>";

fn workspace(store: &Store) -> Result<Workspace> {
    let project_id = new_id();
    store.insert_project(&ProjectRow {
        project_id: project_id.clone(),
        organization_id: FIRST_ORGANIZATION_ID.into(),
        name: project_id.clone(),
        kind: ProjectKind::Git,
        main_path: format!("/{project_id}"),
        origin_url: String::new(),
        settings: Default::default(),
        branch_prefix: String::new(),
        created_ms: 1,
        chief: false,
    })?;
    let space = Workspace {
        workspace_id: new_id(),
        project_id,
        state: WorkspaceState::Ready as i32,
        created_ms: 2,
        ..Default::default()
    };
    store.insert_workspace(&space)?;
    Ok(space)
}

fn page(space: &Workspace, name: &str) -> SaveArtifact {
    SaveArtifact {
        source: Some(ReadWorkspaceArtifact {
            workspace_id: space.workspace_id.clone(),
            workspace_created_ms: space.created_ms,
            path: format!(".context/artifacts/{name}.html"),
        }),
        revision: Sha256::digest(CONTENT)
            .iter()
            .map(|b| format!("{b:02x}"))
            .collect::<Vec<_>>()
            .concat(),
    }
}

#[test]
fn e3957_only_the_reviewed_archive_can_supply_a_new_copy() -> Result<()> {
    let store = Store::open_in_memory(1)?;
    let mut space = workspace(&store)?;
    let reviewed = page(&space, "dessert");
    let refused = |source: &SaveArtifact, ms| {
        assert!(matches!(
            store.keep_archived_artifact("", source, ms, CONTENT, 10),
            Err(StoreError::Refused(_))
        ));
    };
    refused(&reviewed, 0);
    refused(&reviewed, 3);
    space.state = WorkspaceState::Archived as i32;
    store.update_workspace(&space)?;
    refused(&reviewed, 0);
    space.archived_ms = 4;
    store.update_workspace(&space)?;
    refused(&reviewed, 3);
    let mut replacement = space.clone();
    replacement.created_ms += 1;
    refused(&page(&replacement, "dessert"), 4);
    replacement.workspace_id = new_id();
    refused(&page(&replacement, "dessert"), 4);
    assert!(matches!(
        store.change_saved_artifact("", &Action::Save(reviewed.clone()), Some(CONTENT), 10),
        Err(StoreError::Refused(_))
    ));
    space.moved_ms = 5;
    store.update_workspace(&space)?;
    refused(&reviewed, 4);
    space.moved_ms = 0;
    space.state = WorkspaceState::Restoring as i32;
    store.update_workspace(&space)?;
    refused(&reviewed, 4);
    assert_eq!(store.saved_artifacts()?, Default::default());
    Ok(())
}

#[test]
fn e3957_archive_copies_share_the_saved_revision_read_removal_and_workspace_cleanup() -> Result<()> {
    let store = Store::open_in_memory(1)?;
    let mut space = workspace(&store)?;
    space.state = WorkspaceState::Archived as i32;
    space.archived_ms = 3;
    store.update_workspace(&space)?;
    let first = page(&space, "dessert");
    let second = page(&space, "recipe");
    let saved = store.keep_archived_artifact("", &first, 3, CONTENT, 4)?;
    assert_eq!(saved.entries.len(), 1);
    let copy = &saved.entries[0];
    assert_eq!(copy.source, first.source);
    assert_eq!(copy.revision, first.revision);
    assert_eq!(copy.bytes, CONTENT.len() as u64);
    assert_eq!(store.saved_artifact_text(copy)?, CONTENT);
    assert!(matches!(
        store.keep_archived_artifact("", &second, 3, CONTENT, 5),
        Err(StoreError::Refused(_))
    ));
    assert!(matches!(
        store.keep_archived_artifact(&saved.revision, &first, 3, CONTENT, 5),
        Err(StoreError::Refused(_))
    ));
    assert_eq!(store.saved_artifacts()?, saved);
    let both = store.keep_archived_artifact(&saved.revision, &second, 3, CONTENT, 6)?;
    assert_eq!(both.entries[0].source, second.source);
    assert_eq!(both.entries[1], *copy);
    let one = store.change_saved_artifact(&both.revision, &Action::Remove(copy.clone()), None, 7)?;
    assert_eq!(one.entries, both.entries[..1]);
    assert!(store.saved_artifact_text(copy).is_err());
    let key = format!("artifacts.content:{}:{}", space.workspace_id, one.entries[0].saved_id);
    assert_eq!(store.engine_value(&key)?.as_deref(), Some(CONTENT));
    store.delete_workspace_rows(&space.workspace_id, &new_id(), 8)?;
    let empty = store.saved_artifacts()?;
    assert_ne!(empty.revision, one.revision);
    assert!(empty.entries.is_empty() && store.engine_value(&key)?.is_none());
    Ok(())
}
