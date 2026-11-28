//! Review of 13 Nov 2026, finding 4, outside a card: the checkpoint of an
//! archive reads every file that the owner marked `--skip-worktree` or
//! `--assume-unchanged`.

mod common;

use bastion_protocol::pb::CheckpointKind;
use bastion_work::checkpoint::take;
use common::{git, git_env, repo, write};

// Review finding 4. More marked files than one command line held, each
// with an edit of the same size, so that no size gives it away.
#[tokio::test(flavor = "multi_thread")]
async fn lead_the_checkpoint_of_an_archive_reads_every_marked_file() {
    let dir = tempfile::tempdir().expect("temp dir");
    let top = std::fs::canonicalize(dir.path()).expect("resolve");
    let main = top.join("main");
    repo(&main);
    let names: Vec<String> = (0..150).map(|k| format!("marked/f{k:03}.txt")).collect();
    for name in &names {
        write(&main.join(name), "before\n");
    }
    git(&main, &["add", "."]);
    git(&main, &["commit", "-q", "-m", "files"]);
    let tree = top.join("w");
    git(&main, &["worktree", "add", "-q", "-b", "ws", tree.to_str().expect("utf-8")]);
    let (skipped, assumed) = names.split_at(names.len() / 2);
    for (flag, some) in [("--skip-worktree", skipped), ("--assume-unchanged", assumed)] {
        let mut args = vec!["update-index", flag, "--"];
        args.extend(some.iter().map(String::as_str));
        git(&tree, &args);
    }
    for name in &names {
        write(&tree.join(name), "after!\n");
    }
    let marks_before = git(&tree, &["ls-files", "-v", "marked"]);

    let tools = common::tools(&top, "exit 1");
    let workspace_id = "22222222-2222-4222-8222-222222222222";
    let taken = take(&tools, &tree, &git_env(), workspace_id, CheckpointKind::BeforeArchive, "", 0)
        .await
        .expect("the checkpoint");
    let stale: Vec<&String> = names
        .iter()
        .filter(|name| git(&tree, &["show", &format!("{}:{name}", taken.commit_id)]) != "after!\n")
        .collect();
    assert!(
        stale.is_empty(),
        "the checkpoint holds the old bytes of {} files: {stale:?}",
        stale.len()
    );
    assert_eq!(
        git(&tree, &["ls-files", "-v", "marked"]),
        marks_before,
        "the marks of the owner's index stay"
    );
}
