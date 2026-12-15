//! Real archive and restore with a page that nobody saved before archiving.
mod common;

use bastion_core::limits::{FILE_LIST_PAGE, FILE_LIST_PAGE_BYTES, FILE_READ_MAX_BYTES};
use bastion_protocol::pb::{self, change_saved_artifact::Action, command::Body, command_result::Result as Outcome};
use bastion_work::files::revision;
use common::archive_world::{archive_keeping_all, kept, restore};
use common::engine_world::EngineWorld;
use std::fs;
use std::os::unix::fs::symlink;
use tokio::runtime::Builder;

type TestResult = Result<(), Box<dyn std::error::Error>>;

fn target(workspace: &pb::Workspace) -> pb::ListArchivedArtifacts {
    pb::ListArchivedArtifacts {
        workspace_id: workspace.workspace_id.clone(),
        workspace_created_ms: workspace.created_ms,
        archived_ms: workspace.archived_ms,
    }
}

fn read(archive: &pb::ListArchivedArtifacts, name: &str) -> pb::ReadArchivedArtifact {
    pb::ReadArchivedArtifact {
        source: Some(pb::ReadWorkspaceArtifact {
            workspace_id: archive.workspace_id.clone(),
            workspace_created_ms: archive.workspace_created_ms,
            path: format!(".context/artifacts/{name}"),
        }),
        archived_ms: archive.archived_ms,
    }
}

fn save(read: &pb::ReadArchivedArtifact, digest: &str, expected: &str) -> Body {
    Body::SaveArchivedArtifact(pb::SaveArchivedArtifact {
        page: Some(pb::SaveArtifact {
            source: read.source.clone(),
            revision: digest.into(),
        }),
        archived_ms: read.archived_ms,
        expected_revision: expected.into(),
    })
}

#[test]
fn e3957_choose_a_page_after_archiving_and_keep_only_the_reviewed_version() -> TestResult {
    let rt = Builder::new_current_thread().enable_all().build()?;
    let world = rt.block_on(EngineWorld::new("exit 1"));
    let project = rt.block_on(world.project("web", ""));
    let live = rt.block_on(world.workspace(&project.project_id));
    let id = &live.workspace_id;
    let original = world.folder(id).join(".context/artifacts");
    fs::create_dir_all(&original)?;
    let bytes = "<h1>A page · π</h1>".as_bytes();
    fs::write(original.join("one.html"), bytes)?;
    let run = |body| rt.block_on(world.run(body));
    assert!(run(Body::ListArchivedArtifacts(target(&live))).is_err());
    let archived = rt.block_on(archive_keeping_all(&world, id));
    let archive = target(&archived);
    let list = Body::ListArchivedArtifacts(archive.clone());
    let Ok(Outcome::ArchivedArtifacts(names)) = run(list.clone()) else {
        return Err("no archive index".into());
    };
    assert_eq!(names.archive.as_ref(), Some(&archive));
    assert_eq!(names.paths, [".context/artifacts/one.html"]);
    assert!(!names.incomplete && !original.exists());
    let ask = read(&archive, "one.html");
    let request = Body::ReadArchivedArtifact(ask.clone());
    let Ok(Outcome::File(page)) = run(request.clone()) else {
        return Err("no page".into());
    };
    assert!(page.text && !page.binary && page.data == bytes);
    assert_eq!(page.path, names.paths[0]);
    assert_eq!(page.revision, revision(bytes));
    assert_eq!(page.bytes, bytes.len() as u64);
    assert!(run(Body::ReadWorkspaceArtifact(ask.source.clone().ok_or("missing source")?)).is_err());

    let path = kept(&world, id).join("context/artifacts/one.html");
    let keep = save(&ask, &page.revision, "");
    fs::write(&path, "different")?;
    assert!(run(keep.clone()).is_err());
    fs::write(&path, bytes)?;
    assert!(run(save(&ask, &page.revision, "stale")).is_err());

    for stale in [
        pb::ListArchivedArtifacts {
            workspace_created_ms: archive.workspace_created_ms + 1,
            ..archive.clone()
        },
        pb::ListArchivedArtifacts {
            archived_ms: archive.archived_ms + 1,
            ..archive.clone()
        },
        pb::ListArchivedArtifacts {
            archived_ms: 0,
            ..archive.clone()
        },
        pb::ListArchivedArtifacts {
            workspace_id: "../other".into(),
            ..archive.clone()
        },
    ] {
        let wrong = read(&stale, "one.html");
        assert!(run(Body::ListArchivedArtifacts(stale)).is_err());
        assert!(run(Body::ReadArchivedArtifact(wrong.clone())).is_err());
        assert!(run(save(&wrong, &page.revision, "")).is_err());
    }
    let Ok(Outcome::SavedArtifacts(saved)) = run(keep.clone()) else {
        return Err("no saved page".into());
    };
    assert_eq!(saved.entries.len(), 1);
    let entry = saved.entries[0].clone();
    assert_eq!(entry.source, ask.source);
    assert_eq!(entry.revision, page.revision);
    assert!(run(keep.clone()).is_err());
    assert_eq!(fs::read(&path)?, bytes);
    assert!(!original.exists());
    rt.block_on(restore(&world, id)).map_err(|_| "restore failed")?;
    assert_eq!(fs::read(original.join("one.html"))?, bytes);
    for command in [list, request, keep] {
        assert!(run(command).is_err());
    }
    fs::write(original.join("one.html"), "new version")?;
    let Ok(Outcome::File(copy)) = run(Body::ReadSavedArtifact(pb::ReadSavedArtifact {
        saved: Some(entry.clone()),
    })) else {
        return Err("no saved copy".into());
    };
    assert_eq!(copy, page);
    let Ok(Outcome::SavedArtifacts(final_list)) = run(Body::ChangeSavedArtifact(pb::ChangeSavedArtifact {
        expected_revision: saved.revision,
        action: Some(Action::Remove(entry)),
    })) else {
        return Err("cannot remove".into());
    };
    assert!(final_list.entries.is_empty());
    assert_eq!(fs::read(original.join("one.html"))?, b"new version");
    Ok(())
}

#[test]
fn e3957_archive_walk_is_bounded_and_no_component_can_redirect_a_read() -> TestResult {
    let rt = Builder::new_current_thread().enable_all().build()?;
    let world = rt.block_on(EngineWorld::new("exit 1"));
    let folder = world.main("archive");
    fs::create_dir_all(folder.join(".context/artifacts"))?;
    let project = rt.block_on(world.open(&folder));
    let mut row = world.only_workspace(&project.project_id);
    row.state = pb::WorkspaceState::Archived as i32;
    row.archived_ms = row.created_ms;
    world.store.lock().map_err(|_| "store lock")?.update_workspace(&row)?;
    let target = target(&row);
    let run = |body| rt.block_on(world.run(body));
    let list = || run(Body::ListArchivedArtifacts(target.clone()));
    let file = |name| run(Body::ReadArchivedArtifact(read(&target, name)));
    let context = kept(&world, &row.workspace_id).join("context");
    let pages = context.join("artifacts");
    let outside = folder.join(".context/artifacts/A.html");
    fs::write(&outside, "live")?;
    assert!(matches!(list(),Ok(Outcome::ArchivedArtifacts(names)) if names.paths.is_empty() && !names.incomplete));
    assert!(file("A.html").is_err());
    assert!(!pages.exists());
    fs::create_dir_all(&pages)?;

    for name in ["z.html", "A.html", "notes.md", ".html", "bad\nname.html"] {
        fs::write(pages.join(name), "archive")?;
    }
    fs::write(pages.join("bad.html"), [0xff])?;
    fs::write(pages.join("empty.html"), "")?;
    fs::File::create(pages.join("large.html"))?.set_len(FILE_READ_MAX_BYTES + 1)?;
    fs::create_dir(pages.join("dir.html"))?;
    symlink(&outside, pages.join("link.html"))?;
    fs::hard_link(&outside, pages.join("hard.html"))?;
    let Ok(Outcome::ArchivedArtifacts(names)) = list() else {
        return Err("list failed".into());
    };
    assert!(names.incomplete);
    // Invalid UTF-8 is discovered only at read time. Listing does not open bodies.
    assert_eq!(
        names.paths,
        [
            ".context/artifacts/A.html",
            ".context/artifacts/bad.html",
            ".context/artifacts/z.html"
        ]
    );
    for name in [
        "../A.html",
        "nested/A.html",
        "bad\nname.html",
        "link.html",
        "hard.html",
        "dir.html",
        "empty.html",
        "bad.html",
        "large.html",
        ".html",
        "notes.md",
    ] {
        assert!(file(name).is_err());
    }
    fs::remove_file(pages.join("hard.html"))?;
    let real = context.with_file_name("original");
    fs::rename(&context, &real)?;
    symlink(folder.join(".context"), &context)?;
    assert!(file("A.html").is_err() && list().is_err());
    assert_eq!(fs::read(outside)?, b"live");
    fs::remove_file(&context)?;
    fs::create_dir_all(&pages)?;
    let prefix = "a".repeat(FILE_LIST_PAGE_BYTES / FILE_LIST_PAGE);
    for index in 0..FILE_LIST_PAGE {
        fs::write(pages.join(format!("{prefix}{index}.html")), b"1")?;
    }
    assert!(list().is_err());
    fs::rename(&pages, context.join("long"))?;
    fs::create_dir(&pages)?;
    for index in 0..FILE_LIST_PAGE {
        fs::write(pages.join(format!("{index}.html")), b"1")?;
    }
    assert!(matches!(list(),Ok(Outcome::ArchivedArtifacts(names)) if names.paths.len()==FILE_LIST_PAGE && !names.incomplete));
    fs::write(pages.join("one-more.html"), b"1")?;
    assert!(list().is_err());
    Ok(())
}
