//! Test 17 of ARCHITECTURE.md section 16, by hand (it makes 50,000 files and
//! measures time, so it is not in the gate): `tests/checkpoint/test17.sh`.
//!
//! In a repository of 50,000 files a checkpoint takes under 300 ms and
//! leaves `git status`, the index and the branch unchanged. Restore gives
//! the exact files back, with a deleted file and a new file. A 20 MiB file
//! that is not in git is skipped and listed.

mod common;

use std::time::{Duration, Instant};

use common::{git, git_env, repo, write};
use pitwall_protocol::pb::CheckpointKind;
use pitwall_work::checkpoint::{restore, take};

const WS: &str = "11111111-1111-4111-8111-111111111111";

#[tokio::test(flavor = "multi_thread")]
#[ignore = "by hand: tests/checkpoint/test17.sh (50,000 files, a time limit)"]
async fn lead_test17_a_checkpoint_of_50000_files() {
    let dir = tempfile::tempdir().expect("temp dir");
    let top = std::fs::canonicalize(dir.path()).expect("resolve");
    let main = top.join("main");
    repo(&main);
    for n in 0..50_000 {
        write(&main.join(format!("src/{}/{}/f{n}.txt", n % 50, n % 1000)), &format!("file {n}\n"));
    }
    git(&main, &["add", "."]);
    git(&main, &["commit", "-q", "-m", "50,000 files"]);
    let tree = top.join("w");
    git(&main, &["worktree", "add", "-q", "-b", "caracas", tree.to_str().expect("utf-8")]);
    let tools = common::tools(&top, "exit 1");
    let env = git_env();

    // The owner's work: a change, a deletion, a new file, and a big file outside git.
    write(&tree.join("src/1/1/f1.txt"), "changed\n");
    std::fs::remove_file(tree.join("src/2/2/f2.txt")).expect("delete");
    write(&tree.join("new.txt"), "new\n");
    std::fs::write(tree.join("big.bin"), vec![7u8; 20 * 1024 * 1024]).expect("big");
    let status = git(&tree, &["status", "--porcelain"]);
    let index = std::fs::read(git(&tree, &["rev-parse", "--git-path", "index"]).trim().to_string()).ok();
    let index_path = tree.join(git(&tree, &["rev-parse", "--git-path", "index"]).trim());
    let index_before = std::fs::read(&index_path).expect("the index");
    let _ = index;

    let mut times = Vec::new();
    let mut last = None;
    for round in 0..5 {
        // Each round changes one file, so each makes a new checkpoint.
        write(&tree.join("round.txt"), &format!("{round}\n"));
        let started = Instant::now();
        let taken = take(&tools, &tree, &env, WS, CheckpointKind::BeforePrompt, "turn", last.unwrap_or(0))
            .await
            .expect("a checkpoint");
        times.push(started.elapsed());
        assert!(taken.made);
        last = Some(taken.n);
    }
    times.sort();
    let median = times[times.len() / 2];
    println!("checkpoint of 50,000 files: {:?} (median of 5: {median:?})", times);

    write(&tree.join("round.txt"), "4\n");
    assert_eq!(git(&tree, &["status", "--porcelain"]).replace(" M round.txt\n", "").replace("?? round.txt\n", ""), status.replace("?? round.txt\n", ""));
    assert_eq!(std::fs::read(&index_path).expect("the index"), index_before, "the index of the owner did not change");
    assert_eq!(git(&tree, &["branch", "--show-current"]).trim(), "caracas");

    let n = last.expect("a checkpoint");
    let skipped = git(&tree, &["log", "-1", "--format=%B", &format!("refs/pitwall/cp/{WS}/{n}")]);
    assert!(skipped.contains("big.bin"), "the 20 MiB file is listed as skipped: {skipped}");

    // Restore: the files of checkpoint n after more changes.
    write(&tree.join("src/3/3/f3.txt"), "later\n");
    write(&tree.join("later.txt"), "later\n");
    restore(&tools, &tree, &env, WS, n, n).await.expect("a restore");
    assert_eq!(std::fs::read_to_string(tree.join("src/1/1/f1.txt")).expect("f1"), "changed\n");
    assert!(!tree.join("src/2/2/f2.txt").exists(), "the deleted file stays deleted");
    assert_eq!(std::fs::read_to_string(tree.join("new.txt")).expect("new"), "new\n");
    assert_eq!(std::fs::read_to_string(tree.join("src/3/3/f3.txt")).expect("f3"), "file 3\n");
    assert!(!tree.join("later.txt").exists(), "a file made after the checkpoint is gone");
    assert!(tree.join("big.bin").exists(), "a skipped file is not touched");

    assert!(median < Duration::from_millis(300), "test 17: the median checkpoint took {median:?}, the limit is 300 ms");
}
