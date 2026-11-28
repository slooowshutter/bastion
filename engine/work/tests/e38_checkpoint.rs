//! Tests of card E38 (lead): checkpoints with the real `git`
//! (CONTRACTS-3.md section 10, ARCHITECTURE.md section 22.4).

mod common;

use std::path::{Path, PathBuf};

use common::{git, git_env, repo, write};
use bastion_core::limits::CHECKPOINT_FILE_MAX_BYTES;
use bastion_protocol::pb::{CheckpointKind, ErrorCode};
use bastion_work::checkpoint::{restore, take};
use bastion_work::tools::Tools;

const WS: &str = "11111111-1111-4111-8111-111111111111";

/// A main clone and a worktree of it on the branch `caracas`, as a
/// workspace is: `.context/` and `data` are in the exclude file.
struct World {
    _dir: tempfile::TempDir,
    tools: Tools,
    main: PathBuf,
    tree: PathBuf,
}

impl World {
    fn new() -> World {
        let dir = tempfile::tempdir().expect("temp dir");
        let top = std::fs::canonicalize(dir.path()).expect("resolve");
        let main = top.join("main");
        repo(&main);
        write(&main.join(".gitignore"), "*.log\n");
        write(&main.join("src/a.txt"), "a1\n");
        write(&main.join("src/b.txt"), "b1\n");
        git(&main, &["add", "."]);
        git(&main, &["commit", "-q", "-m", "files"]);
        write(&main.join(".git/info/exclude"), "/data\n.context/\n");
        let tree = top.join("w");
        git(&main, &["worktree", "add", "-q", "-b", "caracas", tree.to_str().expect("utf-8")]);
        std::fs::create_dir_all(main.join("data")).expect("shared");
        std::os::unix::fs::symlink(main.join("data"), tree.join("data")).expect("link");
        write(&tree.join(".context/notes.md"), "notes\n");
        World {
            tools: common::tools(&top, "exit 1"),
            _dir: dir,
            main,
            tree,
        }
    }

    async fn take(&self, kind: CheckpointKind) -> bastion_work::checkpoint::Taken {
        take(&self.tools, &self.tree, &git_env(), WS, kind, "turn-1", 0)
            .await
            .expect("a checkpoint")
    }

    fn files_of(&self, commit: &str) -> Vec<String> {
        git(&self.tree, &["ls-tree", "-r", "--name-only", commit])
            .lines()
            .map(str::to_string)
            .collect()
    }
}

fn read(path: &Path) -> String {
    std::fs::read_to_string(path).expect("read")
}

#[tokio::test(flavor = "multi_thread")]
async fn e38_a_checkpoint_holds_the_work_and_changes_nothing_of_the_owner() {
    let w = World::new();
    write(&w.tree.join("src/a.txt"), "a2\n");
    write(&w.tree.join("staged.txt"), "staged\n");
    git(&w.tree, &["add", "staged.txt"]);
    write(&w.tree.join("new/untracked.txt"), "new\n");
    write(&w.tree.join("build.log"), "ignored\n");
    std::fs::remove_file(w.tree.join("src/b.txt")).expect("delete");
    let big = std::fs::File::create(w.tree.join("big.bin")).expect("big");
    big.set_len(CHECKPOINT_FILE_MAX_BYTES + 1).expect("size");
    let status = git(&w.tree, &["status", "--porcelain"]);
    let head = git(&w.tree, &["rev-parse", "HEAD"]);

    let taken = w.take(CheckpointKind::BeforePrompt).await;
    assert!(taken.made);
    assert_eq!(
        (taken.n, taken.branch.as_str(), taken.head_id.as_str()),
        (1, "caracas", head.trim())
    );
    assert_eq!(taken.skipped.len(), 1);
    assert_eq!(
        (taken.skipped[0].path.as_str(), taken.skipped[0].bytes),
        ("big.bin", CHECKPOINT_FILE_MAX_BYTES + 1)
    );
    // The ref is in the git folder of the project, and its commit has HEAD as its parent.
    let commit = git(&w.main, &["rev-parse", &format!("refs/bastion/cp/{WS}/1")]);
    assert_eq!(commit.trim(), taken.commit_id);
    assert_eq!(git(&w.tree, &["rev-parse", &format!("{}^1", taken.commit_id)]), head);
    // Inside: the changed file, the staged one, the untracked one. Not the
    // deleted one, the ignored one, the big one, `.context` or the link.
    assert_eq!(
        w.files_of(&taken.commit_id),
        [".gitignore", "README.md", "new/untracked.txt", "src/a.txt", "staged.txt"]
    );
    assert_eq!(git(&w.tree, &["show", &format!("{}:src/a.txt", taken.commit_id)]), "a2\n");
    let message = git(&w.tree, &["log", "-1", "--format=%an <%ae>%n%B", &taken.commit_id]);
    assert!(
        message.starts_with(
            "Bastion <bastion@localhost>\nbastion checkpoint 1 before_prompt\n\nbranch: caracas\nturn: turn-1\nskipped: [[\"big.bin\","
        ),
        "{message}"
    );
    // Nothing of the owner changed: status, HEAD, branch, and no temp file stays.
    assert_eq!(git(&w.tree, &["status", "--porcelain"]), status);
    assert_eq!(git(&w.tree, &["rev-parse", "HEAD"]), head);
    assert_eq!(git(&w.tree, &["branch", "--show-current"]).trim(), "caracas");
    let git_dir = PathBuf::from(git(&w.tree, &["rev-parse", "--absolute-git-dir"]).trim());
    let left: Vec<_> = std::fs::read_dir(&git_dir)
        .expect("git dir")
        .flatten()
        .filter(|entry| entry.file_name().to_string_lossy().starts_with("bastion-"))
        .collect();
    assert!(left.is_empty(), "{left:?}");
}

#[tokio::test(flavor = "multi_thread")]
async fn e38_no_change_makes_no_checkpoint_and_a_change_makes_the_next_one() {
    let w = World::new();
    write(&w.tree.join("src/a.txt"), "a2\n");
    let first = w.take(CheckpointKind::BeforePrompt).await;
    let again = w.take(CheckpointKind::TurnEnd).await;
    assert!(!again.made);
    assert_eq!((again.n, &again.commit_id), (1, &first.commit_id));

    write(&w.tree.join("src/a.txt"), "a3\n");
    let second = w.take(CheckpointKind::TurnEnd).await;
    assert!(second.made);
    assert_eq!(second.n, 2);
    // The second parent is the checkpoint before.
    assert_eq!(
        git(&w.tree, &["rev-parse", &format!("{}^2", second.commit_id)]).trim(),
        first.commit_id
    );

    // A commit with the same files is a change: HEAD moved.
    git(&w.tree, &["commit", "-q", "-am", "by the agent"]);
    let third = w.take(CheckpointKind::TurnEnd).await;
    assert_eq!((third.made, third.n), (true, 3));

    // The store knows a higher number (a ref was lost): the next one is above both.
    write(&w.tree.join("src/a.txt"), "a4\n");
    let high = take(&w.tools, &w.tree, &git_env(), WS, CheckpointKind::TurnEnd, "", 9)
        .await
        .expect("a checkpoint");
    assert_eq!(high.n, 10);
}

#[tokio::test(flavor = "multi_thread")]
async fn e38_a_restore_puts_the_files_and_the_branch_back_and_can_be_undone() {
    let w = World::new();
    write(&w.tree.join("src/a.txt"), "a2\n");
    write(&w.tree.join("keep-untracked.txt"), "u1\n");
    let then = w.take(CheckpointKind::BeforePrompt).await;
    let head_then = git(&w.tree, &["rev-parse", "HEAD"]);

    // The agent works: a change, a new file, a deleted file, and a commit.
    write(&w.tree.join("src/a.txt"), "a3\n");
    write(&w.tree.join("made/by-agent.txt"), "x\n");
    std::fs::remove_file(w.tree.join("src/b.txt")).expect("delete");
    git(&w.tree, &["add", "-A"]);
    git(&w.tree, &["commit", "-q", "-m", "by the agent"]);
    let agent_commit = git(&w.tree, &["rev-parse", "HEAD"]);
    write(&w.tree.join("after-commit.txt"), "y\n");
    write(&w.tree.join("keep-untracked.txt"), "u2\n");
    write(&w.tree.join("build.log"), "ignored\n");

    let saved = restore(&w.tools, &w.tree, &git_env(), WS, then.n, 0).await.expect("restore");
    assert_eq!(saved.n, 2, "the state before the restore is a checkpoint");
    // The files are those of the checkpoint.
    assert_eq!(read(&w.tree.join("src/a.txt")), "a2\n");
    assert_eq!(read(&w.tree.join("src/b.txt")), "b1\n");
    assert_eq!(read(&w.tree.join("keep-untracked.txt")), "u1\n");
    assert!(!w.tree.join("made/by-agent.txt").exists());
    assert!(!w.tree.join("after-commit.txt").exists());
    // Ignored files, `.context` and the shared link are not touched.
    assert_eq!(read(&w.tree.join("build.log")), "ignored\n");
    assert_eq!(read(&w.tree.join(".context/notes.md")), "notes\n");
    assert!(w.tree.join("data").is_symlink());
    // The branch is back, and git sees the work as it was then: one changed
    // file and one untracked file.
    assert_eq!(git(&w.tree, &["rev-parse", "HEAD"]), head_then);
    assert_eq!(git(&w.tree, &["branch", "--show-current"]).trim(), "caracas");
    assert_eq!(git(&w.tree, &["status", "--porcelain"]), " M src/a.txt\n?? keep-untracked.txt\n");
    // The commit of the agent stays reachable through the saved checkpoint.
    assert_eq!(git(&w.tree, &["rev-parse", &format!("{}^1", saved.commit_id)]), agent_commit);

    // A restore to the saved one undoes the restore.
    let undo = restore(&w.tools, &w.tree, &git_env(), WS, saved.n, 0).await.expect("undo");
    assert_eq!(undo.n, 3);
    assert_eq!(git(&w.tree, &["rev-parse", "HEAD"]), agent_commit);
    assert_eq!(read(&w.tree.join("src/a.txt")), "a3\n");
    assert!(!w.tree.join("src/b.txt").exists());
    assert_eq!(read(&w.tree.join("made/by-agent.txt")), "x\n");
    assert_eq!(read(&w.tree.join("after-commit.txt")), "y\n");
    assert_eq!(read(&w.tree.join("keep-untracked.txt")), "u2\n");
    // As before the restore: the commit of the agent tracks `keep-untracked.txt` (its `add -A`).
    assert_eq!(
        git(&w.tree, &["status", "--porcelain"]),
        " M keep-untracked.txt\n?? after-commit.txt\n"
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn e38_a_restore_is_refused_on_another_branch_and_for_no_checkpoint() {
    let w = World::new();
    write(&w.tree.join("src/a.txt"), "a2\n");
    let then = w.take(CheckpointKind::BeforePrompt).await;
    let error = restore(&w.tools, &w.tree, &git_env(), WS, 7, 0).await.expect_err("no checkpoint 7");
    assert_eq!(error.code, ErrorCode::NotFound);

    git(&w.tree, &["stash", "-q"]);
    git(&w.tree, &["checkout", "-q", "-b", "other"]);
    write(&w.tree.join("src/a.txt"), "on the other branch\n");
    let error = restore(&w.tools, &w.tree, &git_env(), WS, then.n, 0)
        .await
        .expect_err("another branch");
    assert_eq!(error.code, ErrorCode::FailedPrecondition);
    // Nothing moved.
    assert_eq!(git(&w.tree, &["branch", "--show-current"]).trim(), "other");
    assert_eq!(read(&w.tree.join("src/a.txt")), "on the other branch\n");
}

#[tokio::test(flavor = "multi_thread")]
async fn e38_many_untracked_files_are_all_inside() {
    // The list of untracked files is longer than what the engine keeps of
    // the output of a tool.
    let w = World::new();
    for n in 0..3000 {
        write(&w.tree.join(format!("many/a-rather-long-file-name-number-{n:05}.txt")), "x\n");
    }
    let taken = w.take(CheckpointKind::BeforePrompt).await;
    assert_eq!(w.files_of(&taken.commit_id).len(), 3000 + 4);
}

#[tokio::test(flavor = "multi_thread")]
async fn e38_a_restore_is_refused_when_it_would_replace_a_file_that_is_too_big_now() {
    let w = World::new();
    write(&w.tree.join("grows.bin"), "small\n");
    write(&w.tree.join("src/a.txt"), "a2\n");
    let then = w.take(CheckpointKind::BeforePrompt).await;
    // The file is now above the limit: no checkpoint can hold it.
    let file = std::fs::OpenOptions::new()
        .write(true)
        .open(w.tree.join("grows.bin"))
        .expect("open");
    file.set_len(CHECKPOINT_FILE_MAX_BYTES + 1).expect("grow");
    write(&w.tree.join("src/a.txt"), "a3\n");
    let status = git(&w.tree, &["status", "--porcelain"]);

    let error = restore(&w.tools, &w.tree, &git_env(), WS, then.n, 0)
        .await
        .expect_err("the restore would replace the big file by the old one, with no copy");
    assert_eq!(error.code, ErrorCode::FailedPrecondition);
    assert!(error.message.contains("grows.bin"), "{}", error.message);
    assert!(!error.message.contains(w.tree.to_str().expect("utf-8")), "{}", error.message);
    // No file changed, and git sees what it saw before.
    assert_eq!(
        std::fs::metadata(w.tree.join("grows.bin")).expect("the file").len(),
        CHECKPOINT_FILE_MAX_BYTES + 1
    );
    assert_eq!(read(&w.tree.join("src/a.txt")), "a3\n");
    assert_eq!(git(&w.tree, &["status", "--porcelain"]), status);

    // With the file moved away, the restore works.
    std::fs::rename(w.tree.join("grows.bin"), w.main.join("../grows.bin")).expect("move");
    restore(&w.tools, &w.tree, &git_env(), WS, then.n, 0).await.expect("restore");
    assert_eq!(read(&w.tree.join("grows.bin")), "small\n");
    assert_eq!(read(&w.tree.join("src/a.txt")), "a2\n");
}

#[tokio::test(flavor = "multi_thread")]
async fn e38_a_nested_repository_with_no_commit_is_skipped() {
    let w = World::new();
    std::fs::create_dir_all(w.tree.join("vendor/new")).expect("folder");
    git(&w.tree.join("vendor/new"), &["init", "-q"]);
    write(&w.tree.join("vendor/new/file.txt"), "inside\n");
    write(&w.tree.join("beside.txt"), "beside\n");
    let taken = take(&w.tools, &w.tree, &git_env(), WS, CheckpointKind::BeforePrompt, "", 0)
        .await
        .expect("a repository with no commit does not fail the checkpoint");
    let skipped: Vec<(&str, u64)> = taken.skipped.iter().map(|file| (file.path.as_str(), file.bytes)).collect();
    assert_eq!(skipped, [("vendor/new/", 0)]);
    let files = w.files_of(&taken.commit_id);
    assert!(files.contains(&"beside.txt".to_string()));
    assert!(files.iter().all(|file| !file.starts_with("vendor/")), "{files:?}");

    // With a commit, it is a link entry, as before.
    git(&w.tree.join("vendor/new"), &["add", "."]);
    git(&w.tree.join("vendor/new"), &["commit", "-q", "-m", "first"]);
    let linked = w.take(CheckpointKind::TurnEnd).await;
    assert!(linked.skipped.is_empty());
    assert!(
        git(&w.tree, &["ls-tree", "-r", &linked.commit_id, "vendor/new"]).starts_with("160000 commit"),
        "a link entry"
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn e38_a_file_name_that_is_not_utf8_is_inside() {
    use std::os::unix::ffi::OsStrExt;
    let w = World::new();
    let name = std::ffi::OsStr::from_bytes(b"caf\xe9.txt");
    if let Err(error) = std::fs::write(w.tree.join(name), "latin 1\n") {
        // The file system of a Mac takes no such name: nothing to check there.
        println!("this file system takes no name that is not UTF-8: {error}");
        return;
    }
    let taken = w.take(CheckpointKind::BeforePrompt).await;
    let listed = std::process::Command::new("git")
        .args(["ls-tree", "-r", "-z", "--name-only", &taken.commit_id])
        .current_dir(&w.tree)
        .output()
        .expect("git runs");
    assert!(
        listed.stdout.split(|byte| *byte == 0).any(|path| path == b"caf\xe9.txt"),
        "the file is in the checkpoint"
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn e38_files_that_a_killed_engine_left_in_the_git_folder_are_removed() {
    let w = World::new();
    let git_dir = PathBuf::from(git(&w.tree, &["rev-parse", "--absolute-git-dir"]).trim());
    let left = [
        "bastion-index-old",
        "bastion-index-old.lock",
        "bastion-list-old",
        "bastion-keep-old",
    ];
    for name in left {
        write(&git_dir.join(name), "left by a kill\n");
    }
    write(&git_dir.join("bastion-other"), "not of a checkpoint\n");
    write(&w.tree.join("new.txt"), "new\n");
    w.take(CheckpointKind::BeforePrompt).await;
    let still: Vec<String> = std::fs::read_dir(&git_dir)
        .expect("the git folder")
        .flatten()
        .map(|entry| entry.file_name().to_string_lossy().into_owned())
        .filter(|name| name.starts_with("bastion-"))
        .collect();
    assert_eq!(still, ["bastion-other"]);
}

#[tokio::test(flavor = "multi_thread")]
async fn e38_a_restore_that_fails_in_its_middle_leaves_the_index_of_the_owner() {
    use std::os::unix::fs::PermissionsExt;
    let w = World::new();
    write(&w.tree.join("src/a.txt"), "a2\n");
    let then = w.take(CheckpointKind::BeforePrompt).await;
    write(&w.tree.join("src/a.txt"), "a3\n");
    write(&w.tree.join("new.txt"), "new\n");
    assert_eq!(git(&w.tree, &["diff", "--cached", "--name-only"]), "", "the owner staged nothing");
    // No file of `src` can be replaced: the second step of the restore fails.
    std::fs::set_permissions(w.tree.join("src"), std::fs::Permissions::from_mode(0o555)).expect("mode");
    let failed = restore(&w.tools, &w.tree, &git_env(), WS, then.n, 0).await;
    std::fs::set_permissions(w.tree.join("src"), std::fs::Permissions::from_mode(0o755)).expect("mode");
    let error = failed.expect_err("git cannot write the file");
    assert_eq!(error.code, ErrorCode::ToolFailed);
    assert!(
        error.message.starts_with("git read-tree failed"),
        "the first error: {}",
        error.message
    );
    // The index is the tree of `HEAD` again, not the files of before the restore.
    assert_eq!(git(&w.tree, &["diff", "--cached", "--name-only"]), "");
    assert_eq!(git(&w.tree, &["branch", "--show-current"]).trim(), "caracas");
}
