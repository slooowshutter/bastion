//! Only temporary workspaces and local fixture pages.
mod common;

use bastion_core::limits::FILE_READ_MAX_BYTES;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb::{self, command::Body, command_result::Result as Outcome};
use common::engine_world::EngineWorld;
use std::fs;
use std::os::unix::fs::symlink;
use tokio::runtime::Builder;

type TestResult = Result<(), Box<dyn std::error::Error>>;

#[test]
fn e3937_reads_the_exact_page_for_this_workspace_without_storing_or_replaying_it() -> TestResult {
    let rt = Builder::new_current_thread().enable_all().build()?;
    let world = rt.block_on(EngineWorld::new("exit 1"));
    let folder = world.main("pages");
    fs::create_dir_all(&folder)?;
    let project = rt.block_on(world.open(&folder));
    let workspace = world.only_workspace(&project.project_id);
    let id = new_id();
    let mut ask = pb::ReadWorkspaceArtifact {
        workspace_id: workspace.workspace_id.clone(),
        workspace_created_ms: workspace.created_ms,
        path: ".context/artifacts/Pläne.html".to_owned(),
    };
    let run = |ask: &pb::ReadWorkspaceArtifact| rt.block_on(world.run_with(&id, Body::ReadWorkspaceArtifact(ask.clone())));
    let page = folder.join(&ask.path);
    let at = folder.join(".context/artifacts");
    assert!(run(&ask).is_err());
    assert!(!at.exists());
    fs::create_dir_all(&at)?;
    for bytes in ["<p>First</p>".as_bytes(), "Δ".as_bytes(), &vec![b'a'; FILE_READ_MAX_BYTES as usize]] {
        fs::write(&page, bytes)?;
        let result = run(&ask).map_err(|error| error.message)?;
        let Outcome::File(file) = result else {
            return Err("wrong outcome".into());
        };
        assert_eq!(file.path, ask.path);
        assert!(file.text && !file.binary && !file.written);
        assert_eq!((file.offset, file.mode, file.bytes), (0, 0, bytes.len() as u64));
        assert_eq!(file.revision, bastion_work::files::revision(bytes));
        assert!(file.data == bytes);
    }
    assert!(world.store.lock().map_err(|_| "store lock")?.stored_result(&id, 0, 0)?.is_none());
    ask.workspace_created_ms += 1;
    assert!(run(&ask).is_err());
    ask.workspace_created_ms = workspace.created_ms;
    world.set_state(&ask.workspace_id, pb::WorkspaceState::Archived);
    assert!(run(&ask).is_err());
    rt.block_on(world.registry.shutdown());
    Ok(())
}

#[test]
fn e3937_rejects_ambiguous_names_links_partial_and_binary_files_without_revealing_their_contents() -> TestResult {
    let rt = Builder::new_current_thread().enable_all().build()?;
    let world = rt.block_on(EngineWorld::new("exit 1"));
    let folder = world.main("pages");
    fs::create_dir_all(&folder)?;
    let project = rt.block_on(world.open(&folder));
    let workspace = world.only_workspace(&project.project_id);
    let refused = |path: &str| {
        let target = pb::ReadWorkspaceArtifact {
            workspace_id: workspace.workspace_id.clone(),
            workspace_created_ms: workspace.created_ms,
            path: path.into(),
        };
        let Err(error) = rt.block_on(world.run(Body::ReadWorkspaceArtifact(target))) else {
            return false;
        };
        !error.message.contains("private") && !error.message.contains("unpublished")
    };
    let path = ".context/artifacts/private.html";
    let at = folder.join(".context/artifacts");
    let page = folder.join(path);
    let other = folder.join("private.html");
    fs::create_dir_all(&at)?;
    fs::write(&other, "unpublished")?;
    for name in [
        "private.html",
        ".context/artifacts/private.txt",
        ".context/artifacts/.html",
        ".context/artifacts/private\\name.html",
        ".context/artifacts/private\u{202e}.html",
        ".context/artifacts/private\nname.html",
        ".context/artifacts/nested/private.html",
        ".context/artifacts/../../private.html",
        ".context/artifacts//private.html",
        "/.context/artifacts/private.html",
    ] {
        if let Some(leaf) = name.strip_prefix(".context/artifacts/").filter(|leaf| !leaf.contains('/')) {
            fs::write(at.join(leaf), "unpublished")?;
        }
        assert!(refused(name));
    }
    for data in [
        &b""[..],
        b"unpublished\0",
        b"unpublished\xff",
        &vec![b'a'; FILE_READ_MAX_BYTES as usize + 1],
    ] {
        fs::write(&page, data)?;
        assert!(refused(path));
    }
    fs::remove_file(&page)?;
    symlink(&other, &page)?;
    assert!(refused(path));
    fs::remove_file(&page)?;
    fs::hard_link(&other, &page)?;
    assert!(refused(path));
    fs::remove_file(&page)?;
    fs::create_dir(&page)?;
    assert!(refused(path));
    fs::remove_dir(&page)?;
    fs::write(&page, "unpublished")?;
    let moved = folder.join("moved");
    fs::rename(&at, &moved)?;
    symlink(&moved, &at)?;
    assert!(refused(path));
    fs::remove_file(&at)?;
    fs::rename(&moved, &at)?;
    let context = folder.join(".context");
    fs::rename(&context, &moved)?;
    symlink(&moved, &context)?;
    assert!(refused(path));
    rt.block_on(world.registry.shutdown());
    Ok(())
}
