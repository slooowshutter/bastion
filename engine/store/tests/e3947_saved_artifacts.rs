use bastion_core::limits::FILE_LIST_PAGE_BYTES;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb::{ProjectKind, ReadWorkspaceArtifact, SaveArtifact, Workspace, WorkspaceState, change_saved_artifact::Action};
use bastion_store::{FIRST_ORGANIZATION_ID, ProjectRow, Store, StoreError};
use sha2::{Digest, Sha256};

type TestResult = Result<(), Box<dyn std::error::Error>>;

fn ready(store: &Store) -> Result<Workspace, StoreError> {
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
    let row = Workspace {
        workspace_id: new_id(),
        project_id,
        state: WorkspaceState::Ready as i32,
        created_ms: 2,
        ..Default::default()
    };
    store.insert_workspace(&row)?;
    Ok(row)
}

fn save(space: &Workspace, name: &str, content: &str) -> Action {
    Action::Save(SaveArtifact {
        source: Some(ReadWorkspaceArtifact {
            workspace_id: space.workspace_id.clone(),
            workspace_created_ms: space.created_ms,
            path: format!(".context/artifacts/{name}.html"),
        }),
        revision: Sha256::digest(content)
            .iter()
            .map(|b| format!("{b:02x}"))
            .collect::<Vec<_>>()
            .concat(),
    })
}

#[test]
fn e3947_archive_keeps_the_copy_and_both_deletion_paths_remove_only_that_workspaces_pages() -> TestResult {
    let store = Store::open_in_memory(1)?;
    let first = ready(&store)?;
    let mut second = ready(&store)?;
    let before = store.change_saved_artifact("", &save(&first, "same", "one"), Some("one"), 10)?;
    let both = store.change_saved_artifact(&before.revision, &save(&second, "same", "two"), Some("two"), 20)?;
    assert_eq!(both.entries.len(), 2);
    assert_eq!(store.saved_artifact_text(&both.entries[0])?, "two");
    assert_eq!(store.saved_artifact_text(&both.entries[1])?, "one");
    assert!(
        store
            .change_saved_artifact(&before.revision, &Action::Remove(before.entries[0].clone()), None, 25)
            .is_err()
    );
    let body = |space: &Workspace, index: usize| {
        store.engine_value(&format!(
            "artifacts.content:{}:{}",
            space.workspace_id, both.entries[index].saved_id
        ))
    };
    store.remove_workspace(&first.workspace_id)?;
    let after = store.saved_artifacts()?;
    assert_eq!(after.entries, both.entries[..1]);
    assert!(body(&first, 1)?.is_none() && body(&second, 0)?.is_some());
    assert_ne!(after.revision, both.revision);
    second.state = WorkspaceState::Archived as i32;
    second.archived_ms = 30;
    store.update_workspace(&second)?;
    assert_eq!(store.saved_artifact_text(&after.entries[0])?, "two");
    store.delete_workspace_rows(&second.workspace_id, &new_id(), 40)?;
    let empty = store.saved_artifacts()?;
    assert!(empty.entries.is_empty() && body(&second, 0)?.is_none());
    assert_ne!(empty.revision, after.revision);
    Ok(())
}

#[test]
fn e3947_refuse_oversize_stale_or_corrupt_records_without_an_unreported_write() -> TestResult {
    let store = Store::open_in_memory(1)?;
    let mut row = ready(&store)?;
    let long = save(&row, &"a".repeat(FILE_LIST_PAGE_BYTES), "doc");
    assert!(matches!(
        store.change_saved_artifact("", &long, Some("doc"), 5),
        Err(StoreError::Full(_))
    ));
    assert_eq!(store.saved_artifacts()?, Default::default());
    let action = save(&row, "first", "doc");
    row.created_ms += 1;
    assert!(
        store
            .change_saved_artifact("", &save(&row, "first", "doc"), Some("doc"), 5)
            .is_err()
    );
    let first = store.change_saved_artifact("", &action, Some("doc"), 6)?;
    assert!(store.change_saved_artifact(&first.revision, &action, Some("doc"), 7).is_err());
    let entry = &first.entries[0];
    let id = format!("{}:{}", row.workspace_id, entry.saved_id);
    store.set_engine_value(&format!("artifacts.content:{id}"), "malformed")?;
    assert_eq!(store.saved_artifacts()?, first);
    assert!(store.saved_artifact_text(entry).is_err());
    store.set_engine_value(&format!("artifacts.saved:{id}"), "incomplete")?;
    assert!(store.saved_artifacts().is_err());
    assert!(store.saved_artifact_text(entry).is_err());
    Ok(())
}
