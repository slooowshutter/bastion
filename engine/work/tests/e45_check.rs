//! The checker of card E45. Each test here shows work of the owner that an
//! archive followed by a restore does not give back, and that no entry of
//! the lost list named: the owner never chose to drop it. A test that
//! fails is a finding. `e45_check_a_stash_stays` passes: it is a check
//! that found nothing.

mod common;

use std::path::{Path, PathBuf};

use common::archive_world::{BIG, archive, archive_keeping_all, big_file, choices, picture, preview, project, restore};
use common::engine_world::EngineWorld;
use common::{git, write};
use pitwall_protocol::pb;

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

/// Finding 2. A tracked file that the owner marked `--skip-worktree` or
/// `--assume-unchanged` (the usual way to keep a local edit of a tracked
/// settings file out of `git status`): the checkpoint starts from the
/// index of the owner and does not read such a file, the lost list has no
/// entry for it, and step 7 removes the only copy of the edit.
#[tokio::test(flavor = "multi_thread")]
async fn e45_check_an_edit_of_a_file_that_git_was_told_to_skip_is_lost() {
    let w = EngineWorld::new("exit 1").await;
    let (workspace, folder, _) = plain(&w).await;
    let id = workspace.workspace_id.clone();
    git(&folder, &["update-index", "--skip-worktree", "run.sh"]);
    write(&folder.join("run.sh"), "#!/bin/sh\necho my local settings\n");
    git(&folder, &["update-index", "--assume-unchanged", "src/lib.rs"]);
    write(&folder.join("src/lib.rs"), "pub fn one() -> u32 {\n    42\n}\n");

    let seen = preview(&w, &id).await.expect("the preview");
    let named: Vec<&str> = seen.lost.iter().map(|entry| entry.path.as_str()).collect();
    archive(&w, &id, choices(&seen, &[])).await.expect("the archive");
    restore(&w, &id).await.expect("the restore");

    let back = (read(&folder.join("run.sh")), read(&folder.join("src/lib.rs")));
    assert!(
        back.0.contains("my local settings") && back.1.contains("42"),
        "the lost list named {named:?}, the owner dropped nothing, and the edits are gone: {back:?}"
    );
    w.registry.shutdown().await;
}

/// Finding 3. An untracked file above `CHECKPOINT_FILE_MAX_BYTES` in a
/// folder that git does NOT ignore, whose path has a part named like a
/// rebuild folder (`src/target/`, `venv`, `Pods`...): the checkpoint
/// leaves it out because it is too big, and `lost::entries` then drops its
/// entry because of the name. 7.3 lists that exception for `IGNORED` only.
/// Small files beside it are in the checkpoint: nothing says that the
/// folder is one that a build makes again.
#[tokio::test(flavor = "multi_thread")]
async fn e45_check_a_big_file_in_a_tracked_folder_named_target_is_lost() {
    let w = EngineWorld::new("exit 1").await;
    let (workspace, folder, _) = plain(&w).await;
    let id = workspace.workspace_id.clone();
    write(&folder.join("src/target/mod.rs"), "pub fn target() {}\n");
    git(&folder, &["add", "src/target/mod.rs"]);
    git(&folder, &["commit", "-q", "-m", "a module named target"]);
    big_file(&folder.join("src/target/model.bin"));
    assert!(git(&folder, &["status", "--porcelain"]).contains("?? src/target/model.bin"));

    let seen = preview(&w, &id).await.expect("the preview");
    let named: Vec<&str> = seen.lost.iter().map(|entry| entry.path.as_str()).collect();
    archive(&w, &id, choices(&seen, &[])).await.expect("the archive");
    restore(&w, &id).await.expect("the restore");

    let size = std::fs::metadata(folder.join("src/target/model.bin")).map(|meta| meta.len()).ok();
    assert_eq!(
        size,
        Some(BIG),
        "the lost list named {named:?}: the file of 11 MiB that git showed as untracked is gone"
    );
    w.registry.shutdown().await;
}

/// Finding 4. A folder whose `.git` is not a repository that git can read
/// (a clone that was interrupted, a repository whose `HEAD` is broken):
/// git walks into the folder but never into `.git`, so the content of that
/// `.git` is neither in the checkpoint nor in `git status`, and no entry
/// names it. The objects in it can be commits that are nowhere else.
#[tokio::test(flavor = "multi_thread")]
async fn e45_check_the_git_folder_of_a_broken_repository_is_lost() {
    let w = EngineWorld::new("exit 1").await;
    let (workspace, folder, _) = plain(&w).await;
    let id = workspace.workspace_id.clone();
    write(&folder.join("vendor/lib/code.c"), "int main(void) { return 0; }\n");
    git(&folder.join("vendor/lib"), &["init", "-q", "-b", "main"]);
    git(&folder.join("vendor/lib"), &["add", "."]);
    git(&folder.join("vendor/lib"), &["commit", "-q", "-m", "work that was never pushed"]);
    // What a crash in the middle of a write of `HEAD` leaves.
    std::fs::write(folder.join("vendor/lib/.git/HEAD"), "").expect("break HEAD");
    let before = picture(&folder);
    assert!(before.keys().any(|path| path.starts_with("vendor/lib/.git/objects/")));

    let seen = preview(&w, &id).await.expect("the preview");
    let named: Vec<&str> = seen.lost.iter().map(|entry| entry.path.as_str()).collect();
    archive(&w, &id, choices(&seen, &[])).await.expect("the archive");
    restore(&w, &id).await.expect("the restore");

    let after = picture(&folder);
    let gone: Vec<&String> = before.keys().filter(|path| !after.contains_key(*path)).collect();
    assert!(gone.is_empty(), "the lost list named {named:?}, and these files are gone: {gone:?}");
    w.registry.shutdown().await;
}

/// Finding 5. Commits that only the reflog of the worktree's `HEAD` or a
/// ref of the worktree (`refs/worktree/`, `refs/bisect/`) holds: step 7
/// removes `<git folder>/worktrees/<id>/` with `logs/HEAD` and those refs
/// (the writer saved `modules/` from there, nothing else). The commits
/// then hang on nothing and go at the next `git gc --prune`.
#[tokio::test(flavor = "multi_thread")]
async fn e45_check_commits_that_only_the_worktree_holds_are_lost() {
    let w = EngineWorld::new("exit 1").await;
    let (workspace, folder, main) = plain(&w).await;
    let id = workspace.workspace_id.clone();
    // An experiment on a detached HEAD, then back to the branch.
    git(&folder, &["checkout", "-q", "--detach"]);
    write(&folder.join("experiment.txt"), "an idea that I may want back\n");
    git(&folder, &["add", "experiment.txt"]);
    git(&folder, &["commit", "-q", "-m", "experiment"]);
    let in_reflog = git(&folder, &["rev-parse", "HEAD"]).trim().to_string();
    write(&folder.join("pinned.txt"), "kept under a ref of this worktree\n");
    git(&folder, &["add", "pinned.txt"]);
    git(&folder, &["commit", "-q", "-m", "pinned"]);
    let pinned = git(&folder, &["rev-parse", "HEAD"]).trim().to_string();
    git(&folder, &["update-ref", "refs/worktree/pinned", &pinned]);
    git(&folder, &["checkout", "-q", &workspace.branch]);
    let held = |commit: &str| git(&main, &["rev-list", "--all", "--reflog"]).lines().any(|line| line == commit);
    assert!(held(&in_reflog) && held(&pinned), "before the archive git holds both commits");

    archive_keeping_all(&w, &id).await;
    restore(&w, &id).await.expect("the restore");

    assert!(
        git(&folder, &["rev-parse", "-q", "--verify", "refs/worktree/pinned"]).trim() == pinned,
        "the ref of the worktree is gone"
    );
    assert!(
        held(&in_reflog),
        "no ref and no reflog holds the commit of the experiment any more: the next gc removes it"
    );
    w.registry.shutdown().await;
}

/// Finding 5, second half, apart so that each shows by itself: the reflog.
#[tokio::test(flavor = "multi_thread")]
async fn e45_check_the_reflog_of_the_worktree_is_lost() {
    let w = EngineWorld::new("exit 1").await;
    let (workspace, folder, main) = plain(&w).await;
    let id = workspace.workspace_id.clone();
    git(&folder, &["checkout", "-q", "--detach"]);
    write(&folder.join("experiment.txt"), "an idea that I may want back\n");
    git(&folder, &["add", "experiment.txt"]);
    git(&folder, &["commit", "-q", "-m", "experiment"]);
    let commit = git(&folder, &["rev-parse", "HEAD"]).trim().to_string();
    git(&folder, &["checkout", "-q", &workspace.branch]);
    let held = || git(&main, &["rev-list", "--all", "--reflog"]).lines().any(|line| line == commit);
    assert!(held());
    archive_keeping_all(&w, &id).await;
    restore(&w, &id).await.expect("the restore");
    assert!(
        held(),
        "no ref and no reflog holds the commit of the experiment any more: the next gc removes it"
    );
    w.registry.shutdown().await;
}

/// Finding 6. Content that only the index holds: a version that was
/// staged and then edited again, and a new file that was staged and then
/// removed from the folder. Decision 7 says that work comes back unstaged;
/// it does not say that the staged bytes are destroyed. The blobs hang on
/// nothing after the archive.
#[tokio::test(flavor = "multi_thread")]
async fn e45_check_content_that_only_the_index_holds_is_lost() {
    let w = EngineWorld::new("exit 1").await;
    let (workspace, folder, main) = plain(&w).await;
    let id = workspace.workspace_id.clone();
    write(
        &folder.join("src/lib.rs"),
        "pub fn one() -> u32 {\n    // the version that worked\n    7\n}\n",
    );
    git(&folder, &["add", "src/lib.rs"]);
    let staged = git(&folder, &["rev-parse", ":src/lib.rs"]).trim().to_string();
    write(
        &folder.join("src/lib.rs"),
        "pub fn one() -> u32 {\n    // a try on top of it\n    8\n}\n",
    );
    write(&folder.join("draft.md"), "staged, then removed from the folder by a mistake\n");
    git(&folder, &["add", "draft.md"]);
    let draft = git(&folder, &["rev-parse", ":draft.md"]).trim().to_string();
    std::fs::remove_file(folder.join("draft.md")).expect("remove");

    archive_keeping_all(&w, &id).await;
    restore(&w, &id).await.expect("the restore");

    assert!(
        read(&folder.join("src/lib.rs")).contains("a try on top"),
        "the file of the folder is back"
    );
    let reachable = git(&main, &["rev-list", "--all", "--reflog", "--objects"]);
    let index_now = git(&folder, &["ls-files", "-s"]);
    let held = |blob: &str| reachable.contains(blob) || index_now.contains(blob);
    assert!(
        held(&staged) && held(&draft),
        "the staged version of src/lib.rs (held: {}) and the staged draft.md (held: {}) hang on nothing: the next gc removes them",
        held(&staged),
        held(&draft)
    );
    w.registry.shutdown().await;
}

/// Finding 7. With `* text=auto` in `.gitattributes` (what GitHub
/// suggests) a file with CRLF line ends goes into the checkpoint with LF,
/// and comes back with LF: the bytes of the owner's file changed, with no
/// entry and no word.
#[tokio::test(flavor = "multi_thread")]
async fn e45_check_line_ends_come_back_as_they_were() {
    let w = EngineWorld::new("exit 1").await;
    let (workspace, folder, _) = plain(&w).await;
    let id = workspace.workspace_id.clone();
    write(&folder.join(".gitattributes"), "* text=auto\n");
    git(&folder, &["add", ".gitattributes"]);
    git(&folder, &["commit", "-q", "-m", "attributes"]);
    write(&folder.join("export.csv"), "a,b\r\n1,2\r\n");
    let before = picture(&folder);
    archive_keeping_all(&w, &id).await;
    restore(&w, &id).await.expect("the restore");
    assert_eq!(picture(&folder), before, "export.csv had 10 bytes with CRLF");
    w.registry.shutdown().await;
}

/// A check that found nothing: a stash made in the workspace is a ref of
/// the whole repository, and stays.
#[tokio::test(flavor = "multi_thread")]
async fn e45_check_a_stash_stays() {
    let w = EngineWorld::new("exit 1").await;
    let (workspace, folder, _) = plain(&w).await;
    let id = workspace.workspace_id.clone();
    write(&folder.join("src/lib.rs"), "pub fn one() -> u32 {\n    99\n}\n");
    git(&folder, &["stash", "push", "-q", "-m", "set aside"]);
    archive_keeping_all(&w, &id).await;
    restore(&w, &id).await.expect("the restore");
    assert!(git(&folder, &["stash", "list"]).contains("set aside"));
    git(&folder, &["stash", "pop", "-q"]);
    assert!(read(&folder.join("src/lib.rs")).contains("99"));
    w.registry.shutdown().await;
}

/// Finding 1. An archive that stopped at a step from 4 on waits in
/// `ARCHIVING` with an error, with the worktree in place, for as long as
/// the owner needs (7.1). Its checkpoint was made at step 3 and is never
/// made again. What the owner (or anything else) writes into the worktree
/// in between is in no checkpoint and, when a fresh worktree tree would
/// hold it, in no lost entry: the resend removes it at step 7. Here: an
/// edit of a tracked file and a new small file.
#[tokio::test(flavor = "multi_thread")]
async fn e45_check_work_done_while_an_archive_waits_with_an_error_is_lost() {
    let w = EngineWorld::new("exit 1").await;
    let (workspace, folder, _) = plain(&w).await;
    let id = workspace.workspace_id.clone();
    write(&folder.join(".env"), "SECRET=2\n");
    let seen = preview(&w, &id).await.expect("the preview");
    // A file where the folder of the archives must be: step 5 cannot keep anything.
    let archives = w.top.join("root/state/archive");
    write(&archives, "in the way\n");
    archive(&w, &id, choices(&seen, &[])).await.expect_err("step 5 fails");
    assert_eq!(
        w.stored_workspace(&id).state,
        pb::WorkspaceState::Archiving as i32,
        "the archive waits for the owner"
    );

    // The owner, in the folder that is still there, while the cause is looked for.
    write(
        &folder.join("src/lib.rs"),
        "pub fn one() -> u32 {\n    // fixed while the archive waited\n    3\n}\n",
    );
    write(&folder.join("notes/idea.txt"), "written while the archive waited\n");
    let before = picture(&folder);

    std::fs::remove_file(&archives).expect("remove");
    archive(&w, &id, Vec::new()).await.expect("the resend goes on");
    restore(&w, &id).await.expect("the restore");
    assert_eq!(picture(&folder), before, "what was written while the archive waited is gone");
    w.registry.shutdown().await;
}
