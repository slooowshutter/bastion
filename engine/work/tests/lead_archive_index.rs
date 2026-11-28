//! Review of 13 Nov 2026, findings 1 and 2, outside a card: an archive
//! keeps each version that only the owner's index holds under a ref, and
//! removes nothing when it cannot.

mod common;

use std::path::{Path, PathBuf};

use common::archive_world::{archive, archive_columns, archive_keeping_all, choices, preview, project, restore};
use common::engine_world::EngineWorld;
use common::{git, write};
use bastion_protocol::pb;
use bastion_protocol::pb::{ErrorCode, WorkspaceState};

/// A project and a workspace with no work in it yet.
async fn plain(w: &EngineWorld) -> (pb::Workspace, PathBuf, PathBuf) {
    let project = project(w).await;
    let workspace = w.workspace(&project.project_id).await;
    let folder = w.folder(&workspace.workspace_id);
    (workspace, folder, w.main("alpha"))
}

fn read(path: &Path) -> String {
    std::fs::read_to_string(path).unwrap_or_else(|error| format!("<{error}>"))
}

/// Every object that a ref of the repository holds.
fn held(main: &Path) -> String {
    git(main, &["rev-list", "--all", "--objects"])
}

// Review finding 1.
#[tokio::test(flavor = "multi_thread")]
async fn lead_archive_keeps_each_staged_version() {
    let w = EngineWorld::new("exit 1").await;
    let (workspace, folder, main) = plain(&w).await;
    let id = workspace.workspace_id.clone();
    let in_folder = "pub fn one() -> u32 {\n    // what the folder holds\n    5\n}\n";
    let mut staged = Vec::new();
    // Two archives with the same files and the same `HEAD`, each with
    // another version that only the index holds.
    for version in ["first", "second"] {
        write(
            &folder.join("src/lib.rs"),
            &format!("pub fn one() -> u32 {{\n    // the {version} staged version\n    6\n}}\n"),
        );
        git(&folder, &["add", "src/lib.rs"]);
        staged.push(git(&folder, &["rev-parse", ":src/lib.rs"]).trim().to_string());
        write(&folder.join("src/lib.rs"), in_folder);
        archive_keeping_all(&w, &id).await;
        restore(&w, &id).await.expect("the restore");
        assert_eq!(read(&folder.join("src/lib.rs")), in_folder);
    }
    let held = held(&main);
    for (blob, version) in staged.iter().zip(["first", "second"]) {
        assert!(
            held.contains(blob.as_str()),
            "the {version} staged version hangs on no ref: the next gc removes it"
        );
    }
    w.registry.shutdown().await;
}

// Review finding 2.
#[tokio::test(flavor = "multi_thread")]
async fn lead_archive_stops_when_the_index_backup_fails() {
    let w = EngineWorld::new("exit 1").await;
    let (workspace, folder, main) = plain(&w).await;
    let id = workspace.workspace_id.clone();
    // A file where the folder of the archives must be: step 5 cannot keep
    // the changed `.env`, and the archive waits after its checkpoint.
    write(&folder.join(".env"), "SECRET=2\n");
    let seen = preview(&w, &id).await.expect("the preview");
    let archives = w.top.join("root/state/archive");
    write(&archives, "in the way\n");
    archive(&w, &id, choices(&seen, &[])).await.expect_err("step 5 fails");
    let n = archive_columns(&w, &id).0;
    assert!(n > 0, "step 3 took a checkpoint");

    // While the archive waits, the owner stages a version and edits the file again.
    write(&folder.join("src/lib.rs"), "pub fn one() -> u32 {\n    // staged only\n    7\n}\n");
    git(&folder, &["add", "src/lib.rs"]);
    let staged = git(&folder, &["rev-parse", ":src/lib.rs"]).trim().to_string();
    let in_folder = "pub fn one() -> u32 {\n    // in the folder\n    8\n}\n";
    write(&folder.join("src/lib.rs"), in_folder);
    // The ref that must keep that index beside the checkpoint of step 7 cannot be written.
    let lock = main.join(format!(".git/refs/bastion/cp/{id}/index-{}.lock", n + 1));
    write(&lock, "");
    std::fs::remove_file(&archives).expect("remove");

    archive(&w, &id, Vec::new())
        .await
        .expect_err("the index could not be kept: nothing may be removed");
    assert_eq!(w.stored_workspace(&id).state, WorkspaceState::Archiving as i32);
    assert!(folder.join(".git").exists(), "the worktree is in place");
    assert_eq!(read(&folder.join("src/lib.rs")), in_folder);
    assert_eq!(
        git(&folder, &["rev-parse", ":src/lib.rs"]).trim(),
        staged,
        "the owner's index is in place"
    );

    // Once the ref can be written, the resend ends the archive, and a ref holds the staged version.
    std::fs::remove_file(&lock).expect("unlock");
    archive(&w, &id, Vec::new()).await.expect("the resend");
    restore(&w, &id).await.expect("the restore");
    assert_eq!(read(&folder.join("src/lib.rs")), in_folder);
    assert!(held(&main).contains(&staged), "the staged version hangs on no ref");
    w.registry.shutdown().await;
}

// Review finding 2: an index with a conflict in it has no tree to keep, so
// the archive refuses it before anything, as it refuses a merge.
#[tokio::test(flavor = "multi_thread")]
async fn lead_an_index_with_a_conflict_is_refused_before_the_archive() {
    let w = EngineWorld::new("exit 1").await;
    let (workspace, folder, _) = plain(&w).await;
    let id = workspace.workspace_id.clone();
    write(&folder.join("src/lib.rs"), "pub fn one() -> u32 {\n    3\n}\n");
    git(&folder, &["stash"]);
    write(&folder.join("src/lib.rs"), "pub fn one() -> u32 {\n    4\n}\n");
    git(&folder, &["commit", "-qam", "four"]);
    // `stash pop` leaves the conflict in the index, and no mark in the git folder.
    let popped = std::process::Command::new("git")
        .args(["stash", "pop"])
        .current_dir(&folder)
        .envs(common::git_env())
        .output()
        .expect("git runs");
    assert!(!popped.status.success(), "the pop conflicts");
    assert!(!git(&folder, &["ls-files", "--unmerged"]).is_empty());

    for answer in [preview(&w, &id).await.map(|_| ()), archive(&w, &id, Vec::new()).await.map(|_| ())] {
        let error = answer.expect_err("refused");
        assert_eq!(error.code, ErrorCode::FailedPrecondition as i32, "{error:?}");
        assert_eq!(error.message, "finish or abort the git operation first");
    }
    assert_eq!(w.stored_workspace(&id).state, WorkspaceState::Ready as i32);
    assert!(folder.join(".git").exists(), "the worktree is in place");
    w.registry.shutdown().await;
}
