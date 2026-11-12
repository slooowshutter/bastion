//! Tests of card E38 (lead): checkpoints with the real `git`
//! (CONTRACTS-3.md section 10, ARCHITECTURE.md section 22.4).

mod common;

use std::path::{Path, PathBuf};

use common::{git, git_env, repo, write};
use pitwall_core::limits::CHECKPOINT_FILE_MAX_BYTES;
use pitwall_protocol::pb::{CheckpointKind, ErrorCode};
use pitwall_work::checkpoint::{restore, take};
use pitwall_work::tools::Tools;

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

    async fn take(&self, kind: CheckpointKind) -> pitwall_work::checkpoint::Taken {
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
    let commit = git(&w.main, &["rev-parse", &format!("refs/pitwall/cp/{WS}/1")]);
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
            "Pitwall <pitwall@localhost>\npitwall checkpoint 1 before_prompt\n\nbranch: caracas\nturn: turn-1\nskipped: [[\"big.bin\","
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
        .filter(|entry| entry.file_name().to_string_lossy().starts_with("pitwall-"))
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
