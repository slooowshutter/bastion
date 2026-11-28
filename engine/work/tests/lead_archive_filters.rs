//! Review of 13 Nov 2026, finding 3, outside a card: a filter that changes
//! the bytes of a file and keeps its size never makes an archive lose them.

mod common;

use std::path::PathBuf;

use bastion_protocol::pb;
use bastion_protocol::pb::LostWhy;
use common::archive_world::{archive, choices, picture, preview, project, restore};
use common::engine_world::EngineWorld;
use common::{git, write};

/// A project and a workspace with no work in it yet.
async fn plain(w: &EngineWorld) -> (pb::Workspace, PathBuf, PathBuf) {
    let project = project(w).await;
    let workspace = w.workspace(&project.project_id).await;
    let folder = w.folder(&workspace.workspace_id);
    (workspace, folder, w.main("alpha"))
}

// Review finding 3.
#[tokio::test(flavor = "multi_thread")]
async fn lead_archive_keeps_bytes_that_a_same_size_filter_changes() {
    let w = EngineWorld::new("exit 1").await;
    let (workspace, folder, main) = plain(&w).await;
    let id = workspace.workspace_id.clone();
    for (name, clean, smudge) in [
        // Upper case in the repository, nothing on the way back.
        ("upper", "tr a-z A-Z", "cat"),
        // Reversible: rot13 both ways.
        ("rot", "tr a-z n-za-m", "tr a-z n-za-m"),
        // A checkout filter that fails: git writes the bytes of the repository.
        ("broken", "tr a-z A-Z", "false"),
    ] {
        git(&main, &["config", &format!("filter.{name}.clean"), clean]);
        git(&main, &["config", &format!("filter.{name}.smudge"), smudge]);
    }
    write(
        &folder.join(".gitattributes"),
        "*.up filter=upper\n*.rot filter=rot\n*.broken filter=broken\n",
    );
    write(&folder.join("tracked.up"), "wxyz\n");
    git(&folder, &["add", ".gitattributes", "tracked.up"]);
    git(&folder, &["commit", "-q", "-m", "filters"]);
    for name in ["notes.up", "notes.rot", "notes.broken", "plain.txt"] {
        write(&folder.join(name), "abcd\n");
    }
    let before = picture(&folder);

    let seen = preview(&w, &id).await.expect("the preview");
    let changed: Vec<&str> = seen
        .lost
        .iter()
        .filter(|entry| entry.why == LostWhy::ChangedBytes as i32)
        .map(|entry| entry.path.as_str())
        .collect();
    // Each filtered file has the size of its blob; a file with no filter is not named.
    assert_eq!(changed, ["notes.broken", "notes.rot", "notes.up", "tracked.up"]);
    archive(&w, &id, choices(&seen, &[])).await.expect("the archive");
    restore(&w, &id).await.expect("the restore");
    assert_eq!(picture(&folder), before, "the bytes of the owner came back");
    w.registry.shutdown().await;
}
