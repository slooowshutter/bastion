//! Exercise the real private app commands against a disposable workspace.
mod common;

use bastion_protocol::ids::new_id;
use bastion_protocol::pb::{self, change_saved_artifact::Action, command::Body, command_result::Result as Outcome};
use bastion_work::files::revision;
use common::engine_world::EngineWorld;
use std::fs;
use std::os::unix::fs::symlink;
use tokio::runtime::Builder;

type TestResult = Result<(), Box<dyn std::error::Error>>;

fn save(source: &pb::ReadWorkspaceArtifact, bytes: &[u8], expected: &str) -> Body {
    Body::ChangeSavedArtifact(pb::ChangeSavedArtifact {
        expected_revision: expected.into(),
        action: Some(Action::Save(pb::SaveArtifact {
            source: Some(source.clone()),
            revision: revision(bytes),
        })),
    })
}

fn remove(entry: &pb::SavedArtifact, expected: &str) -> Body {
    Body::ChangeSavedArtifact(pb::ChangeSavedArtifact {
        expected_revision: expected.into(),
        action: Some(Action::Remove(entry.clone())),
    })
}

fn read(entry: &pb::SavedArtifact) -> Body {
    Body::ReadSavedArtifact(pb::ReadSavedArtifact {
        saved: Some(entry.clone()),
    })
}

fn list(world: &EngineWorld, rt: &tokio::runtime::Runtime) -> Result<pb::SavedArtifacts, &'static str> {
    match rt.block_on(world.run(Body::ListSavedArtifacts(pb::ListSavedArtifacts {}))) {
        Ok(Outcome::SavedArtifacts(list)) => Ok(list),
        _ => Err("expected saved list"),
    }
}

#[test]
fn e3947_only_the_reviewed_bytes_remain_available_after_archive_until_explicit_removal() -> TestResult {
    let rt = Builder::new_current_thread().enable_all().build()?;
    let mut world = rt.block_on(EngineWorld::new("exit 1"));
    let folder = world.main("pages");
    fs::create_dir_all(&folder)?;
    let project = rt.block_on(world.open(&folder));
    let mut workspace = world.only_workspace(&project.project_id);
    let source = pb::ReadWorkspaceArtifact {
        workspace_id: workspace.workspace_id.clone(),
        workspace_created_ms: workspace.created_ms,
        path: ".context/artifacts/Pläne.html".into(),
    };
    fs::create_dir_all(folder.join(".context/artifacts"))?;
    let path = folder.join(&source.path);
    let bytes = "<h1>Original · Δ</h1>".as_bytes();
    let command = save(&source, bytes, "");
    fs::write(&path, "edited after preview")?;
    assert!(rt.block_on(world.run(command.clone())).is_err());
    let outside = folder.join("other");
    fs::write(&outside, bytes)?;
    fs::remove_file(&path)?;
    symlink(&outside, &path)?;
    assert!(rt.block_on(world.run(command.clone())).is_err());
    fs::remove_file(&path)?;
    fs::write(&path, bytes)?;
    assert_eq!(list(&world, &rt)?, pb::SavedArtifacts::default());
    let id = new_id();
    let Ok(Outcome::SavedArtifacts(saved)) = rt.block_on(world.run_with(&id, command.clone())) else {
        return Err("save was not acknowledged".into());
    };
    assert_eq!(saved, list(&world, &rt)?);
    assert!(!saved.revision.is_empty());
    assert_eq!(saved.entries.len(), 1);
    let entry = &saved.entries[0];
    assert_eq!(entry.source.as_ref(), Some(&source));
    assert_eq!(entry.revision, revision(bytes));
    assert_eq!(entry.bytes, bytes.len() as u64);
    assert!(entry.saved_ms > 0);
    assert!(world.store.lock().map_err(|_| "store lock")?.stored_result(&id, 0, 0)?.is_none());
    assert!(rt.block_on(world.run_with(&id, command.clone())).is_err());
    assert!(rt.block_on(world.run(save(&source, bytes, &saved.revision))).is_err());
    fs::write(&path, "new content")?;
    rt.block_on(world.restart(true));
    assert_eq!(saved, list(&world, &rt)?);

    // The saved read must not need a folder or archive extraction.
    fs::remove_file(&path)?;
    workspace.state = pb::WorkspaceState::Archived as i32;
    workspace.archived_ms = workspace.created_ms;
    world.store.lock().map_err(|_| "store lock")?.update_workspace(&workspace)?;
    assert!(rt.block_on(world.run(Body::ReadWorkspaceArtifact(source.clone()))).is_err());
    let Ok(Outcome::File(copy)) = rt.block_on(world.run_with(&id, read(entry))) else {
        return Err("saved page not available after archive".into());
    };
    assert!(copy.text && !copy.binary && copy.data == bytes);
    assert_eq!(copy.path, source.path);
    assert_eq!(copy.revision, entry.revision);
    let mut different = entry.clone();
    different.source.as_mut().ok_or("no source")?.workspace_id = new_id();
    assert!(rt.block_on(world.run_with(&id, read(&different))).is_err());
    assert!(rt.block_on(world.run(remove(&different, &saved.revision))).is_err());
    assert!(rt.block_on(world.run(remove(entry, ""))).is_err());
    let delete = remove(entry, &saved.revision);
    let Ok(Outcome::SavedArtifacts(after)) = rt.block_on(world.run_with(&id, delete.clone())) else {
        return Err("could not remove saved page".into());
    };
    assert!(after.entries.is_empty() && !after.revision.is_empty() && after.revision != saved.revision);
    assert!(rt.block_on(world.run_with(&id, read(entry))).is_err());
    assert!(rt.block_on(world.run_with(&id, delete)).is_err());
    assert!(rt.block_on(world.run(command)).is_err());
    assert_eq!(list(&world, &rt)?, after);
    assert!(!path.exists());
    assert!(world.store.lock().map_err(|_| "store lock")?.stored_result(&id, 0, 0)?.is_none());
    Ok(())
}
