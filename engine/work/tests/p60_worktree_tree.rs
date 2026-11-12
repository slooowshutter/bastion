//! Tests of the lead's `checkpoint::worktree_tree` (CONTRACTS-6.md section
//! 1): the tree of a worktree as a checkpoint makes it, with no commit and
//! no ref. With the real `git`.

mod common;

use common::{git, git_env, repo, write};
use pitwall_core::limits::CHECKPOINT_FILE_MAX_BYTES;
use pitwall_protocol::pb::{CheckpointKind, ErrorCode};
use pitwall_work::checkpoint::{take, worktree_tree};

const WS: &str = "11111111-1111-4111-8111-111111111111";

#[tokio::test(flavor = "multi_thread")]
async fn p60_the_worktree_tree_holds_the_work_and_makes_no_commit_and_no_ref() {
    let dir = tempfile::tempdir().expect("temp dir");
    let top = std::fs::canonicalize(dir.path()).expect("resolve");
    let main = top.join("main");
    repo(&main);
    write(&main.join(".gitignore"), "*.log\n");
    write(&main.join("src/a.txt"), "a1\n");
    write(&main.join("src/b.txt"), "b1\n");
    git(&main, &["add", "."]);
    git(&main, &["commit", "-q", "-m", "files"]);
    write(&main.join(".git/info/exclude"), ".context/\n");
    let tree = top.join("w");
    git(&main, &["worktree", "add", "-q", "-b", "caracas", tree.to_str().expect("utf-8")]);
    let tools = common::tools(&top, "exit 1");

    write(&tree.join("src/a.txt"), "a2\n");
    write(&tree.join("staged.txt"), "staged\n");
    git(&tree, &["add", "staged.txt"]);
    write(&tree.join("new/untracked.txt"), "new\n");
    write(&tree.join("build.log"), "ignored\n");
    write(&tree.join(".context/notes.md"), "notes\n");
    std::fs::remove_file(tree.join("src/b.txt")).expect("delete");
    let big = std::fs::File::create(tree.join("big.bin")).expect("big");
    big.set_len(CHECKPOINT_FILE_MAX_BYTES + 1).expect("size");
    let status = git(&tree, &["status", "--porcelain"]);
    let staged = git(&tree, &["diff", "--cached", "--name-only"]);
    let objects = git(&tree, &["rev-list", "--all"]);

    let made = worktree_tree(&tools, &tree, &git_env()).await.expect("a tree");
    let files: Vec<String> = git(&tree, &["ls-tree", "-r", "--name-only", &made.tree_id])
        .lines()
        .map(str::to_string)
        .collect();
    assert_eq!(
        files,
        [".gitignore", "README.md", "new/untracked.txt", "src/a.txt", "staged.txt"],
        "the change, the staged file and the untracked file are inside; the deleted, the ignored and the big one are not"
    );
    assert_eq!(git(&tree, &["show", &format!("{}:src/a.txt", made.tree_id)]), "a2\n");
    assert_eq!(git(&tree, &["cat-file", "-t", &made.tree_id]).trim(), "tree");
    assert_eq!(made.skipped.len(), 1);
    assert_eq!(
        (made.skipped[0].path.as_str(), made.skipped[0].bytes),
        ("big.bin", CHECKPOINT_FILE_MAX_BYTES + 1)
    );

    // Nothing of the owner changed, and nothing points at the tree.
    assert_eq!(git(&tree, &["status", "--porcelain"]), status);
    assert_eq!(git(&tree, &["diff", "--cached", "--name-only"]), staged);
    assert_eq!(git(&tree, &["for-each-ref", "refs/pitwall"]), "", "no ref");
    assert_eq!(git(&tree, &["rev-list", "--all"]), objects, "no commit");
    let git_dir = std::path::PathBuf::from(git(&tree, &["rev-parse", "--absolute-git-dir"]).trim());
    let left: Vec<String> = std::fs::read_dir(&git_dir)
        .expect("the git folder")
        .map(|entry| entry.expect("entry").file_name().to_string_lossy().into_owned())
        .filter(|name| name.starts_with("pitwall-"))
        .collect();
    assert!(left.is_empty(), "scratch files stayed: {left:?}");

    // The same tree a second time, and the tree of a checkpoint made now.
    let again = worktree_tree(&tools, &tree, &git_env()).await.expect("a tree");
    assert_eq!(again, made);
    let taken = take(&tools, &tree, &git_env(), WS, CheckpointKind::BeforePrompt, "turn-1", 0)
        .await
        .expect("a checkpoint");
    assert_eq!(
        git(&tree, &["rev-parse", &format!("{}^{{tree}}", taken.commit_id)]).trim(),
        made.tree_id
    );
    assert_eq!(taken.skipped, made.skipped);
}

#[tokio::test(flavor = "multi_thread")]
async fn p60_a_worktree_with_no_commit_has_no_worktree_tree() {
    let dir = tempfile::tempdir().expect("temp dir");
    let top = std::fs::canonicalize(dir.path()).expect("resolve");
    let empty = top.join("empty");
    std::fs::create_dir_all(&empty).expect("folder");
    git(&empty, &["init", "-q", "-b", "main"]);
    write(&empty.join("a.txt"), "a\n");
    let tools = common::tools(&top, "exit 1");
    let error = worktree_tree(&tools, &empty, &git_env()).await.expect_err("no commit");
    assert_eq!(error.code, ErrorCode::FailedPrecondition);
}
