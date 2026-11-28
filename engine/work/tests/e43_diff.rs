//! Acceptance tests of card E43: the diff of a workspace
//! (CONTRACTS-6.md sections 4.1 and 4.2), with the real `git`.
//!
//! Most tests call `diff.rs` with a main clone that has a bare origin and a
//! worktree of it on the branch `caracas`. The worktree tree comes from the
//! lead's `checkpoint::worktree_tree`. The last tests go through a whole
//! engine.

mod common;

use std::path::{Path, PathBuf};
use std::process::Command;

use common::engine_world::EngineWorld;
use common::{git, git_env, repo, with_origin, write};
use bastion_core::EngineError;
use bastion_core::limits::{CHECKPOINT_FILE_MAX_BYTES, DIFF_FILE_MAX_BYTES, DIFF_FILES_MAX, DIFF_LIST_BYTES};
use bastion_protocol::pb;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::{DiffStatus, ErrorCode, WorkspaceState};
use bastion_work::checkpoint::{WorktreeTree, worktree_tree};
use bastion_work::diff::{Base, Place, base_of, diff_file, diff_workspace, parse_raw_numstat};
use bastion_work::tools::Tools;
use prost::Message;

struct World {
    _dir: tempfile::TempDir,
    tools: Tools,
    top: PathBuf,
    main: PathBuf,
    /// The worktree, on the branch `caracas`, made from `origin/main`.
    ws: PathBuf,
    tmp: PathBuf,
    env: Vec<(String, String)>,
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
        write(&main.join("old.txt"), "one\ntwo\nthree\n");
        std::fs::write(main.join("bin.dat"), b"\0\x01\x02").expect("write");
        git(&main, &["add", "."]);
        git(&main, &["commit", "-q", "-m", "files"]);
        with_origin(&main, &top.join("origin.git"));
        write(&main.join(".git/info/exclude"), ".context/\n");
        let ws = top.join("w");
        git(
            &main,
            &["worktree", "add", "-q", "-b", "caracas", ws.to_str().expect("utf-8"), "origin/main"],
        );
        let tmp = top.join("tmp");
        std::fs::create_dir_all(&tmp).expect("tmp");
        World {
            tools: common::tools(&top, "exit 1"),
            env: git_env(),
            _dir: dir,
            top,
            main,
            ws,
            tmp,
        }
    }

    fn place(&self) -> Place<'_> {
        Place {
            tools: &self.tools,
            worktree: &self.ws,
            env: &self.env,
            base_branch: "main",
            has_origin: true,
            tmp: &self.tmp,
        }
    }

    async fn tree(&self) -> WorktreeTree {
        worktree_tree(&self.tools, &self.ws, &self.env).await.expect("the worktree tree")
    }

    async fn diff(&self) -> pb::WorkspaceDiff {
        let tree = self.tree().await;
        let diff = diff_workspace(self.place(), &tree).await.expect("a diff");
        assert_eq!(names_in(&self.tmp), [""; 0], "diff_workspace left a file in tmp");
        diff
    }

    async fn file(&self, path: &str, old_path: &str) -> Result<pb::FileDiff, EngineError> {
        let tree = self.tree().await;
        let diff = diff_file(self.place(), &tree.tree_id, path, old_path).await;
        assert_eq!(names_in(&self.tmp), [""; 0], "diff_file left a file in tmp");
        diff
    }

    async fn text(&self, path: &str) -> String {
        let diff = self.file(path, "").await.expect("a diff");
        assert_eq!(diff.path, path);
        diff.text
    }

    fn head(&self) -> String {
        git(&self.ws, &["rev-parse", "HEAD"]).trim().to_string()
    }
}

fn names_in(folder: &Path) -> Vec<String> {
    let mut names: Vec<String> = std::fs::read_dir(folder)
        .expect("read the folder")
        .map(|entry| entry.expect("entry").file_name().to_string_lossy().into_owned())
        .collect();
    names.sort();
    names
}

fn changed(path: &str, status: DiffStatus, added: u32, removed: u32) -> pb::DiffEntry {
    pb::DiffEntry {
        path: path.into(),
        old_path: String::new(),
        status: status as i32,
        added: Some(added),
        removed: Some(removed),
        binary: false,
    }
}

fn binary(path: &str, status: DiffStatus) -> pb::DiffEntry {
    pb::DiffEntry {
        path: path.into(),
        old_path: String::new(),
        status: status as i32,
        added: None,
        removed: None,
        binary: true,
    }
}

fn renamed(old_path: &str, path: &str, added: u32, removed: u32) -> pb::DiffEntry {
    pb::DiffEntry {
        old_path: old_path.into(),
        ..changed(path, DiffStatus::Renamed, added, removed)
    }
}

// ------------------------------------------------------- the pure reader

#[test]
fn e43_the_example_of_the_contract_is_one_rename() {
    let output = b":100644 100644 422c2b7 422c2b7 R100\0a.txt\0b.txt\x000\t0\t\0a.txt\0b.txt\0";
    assert_eq!(parse_raw_numstat(output), [renamed("a.txt", "b.txt", 0, 0)]);
}

#[test]
fn e43_every_letter_of_a_real_output_is_read() {
    // What git 2.54 printed for a tree with every kind of change.
    let output = b":000000 100644 0000000 0cfbf08 A\0.env\0\
:000000 100644 0000000 beed599 A\0.gitignore\0\
:100644 100644 422c2b7 422c2b7 R100\0a.txt\0b.txt\0\
:100644 100644 bdc955b 350ed01 M\0bin.dat\0\
:100644 000000 587be6b 0000000 D\0del.txt\0\
:120000 100644 8d14cbf 17e3475 T\0link\0\
:100644 100755 28ce6a8 08bb233 M\0mod.txt\0\
:000000 100644 0000000 3e75765 A\0new.txt\0\
1\t0\t.env\0\
1\t0\t.gitignore\0\
0\t0\t\0a.txt\0b.txt\0\
-\t-\tbin.dat\0\
0\t1\tdel.txt\0\
1\t1\tlink\0\
1\t1\tmod.txt\0\
1\t0\tnew.txt\0";
    assert_eq!(
        parse_raw_numstat(output),
        [
            changed(".env", DiffStatus::Added, 1, 0),
            changed(".gitignore", DiffStatus::Added, 1, 0),
            renamed("a.txt", "b.txt", 0, 0),
            binary("bin.dat", DiffStatus::Modified),
            changed("del.txt", DiffStatus::Deleted, 0, 1),
            changed("link", DiffStatus::TypeChanged, 1, 1),
            changed("mod.txt", DiffStatus::Modified, 1, 1),
            changed("new.txt", DiffStatus::Added, 1, 0),
        ]
    );
}

#[test]
fn e43_the_reader_takes_odd_paths_copies_and_long_ids() {
    // A rename with a change, a copy, full IDs, and paths with a space, a
    // tab, a line end, a colon at the start and bytes that are not UTF-8.
    let id = "422c2b7ab3b3c668038da977e4e93a5fc623169c";
    let mut output = Vec::new();
    output.extend_from_slice(format!(":100644 100644 {id} {id} R087\0old name.txt\0new name.txt\0").as_bytes());
    output.extend_from_slice(b":100644 100644 1111111 2222222 C100\0src.txt\0copy.txt\0");
    output.extend_from_slice(b":000000 100644 0000000 3333333 A\0ta\tb\nline.txt\0");
    output.extend_from_slice(b":000000 100644 0000000 4444444 A\0:colon\0");
    output.extend_from_slice(b":000000 100644 0000000 5555555 A\0caf\xe9.txt\0");
    output.extend_from_slice(b":100644 100644 6666666 7777777 X\0odd-letter\0");
    output.extend_from_slice(b":100644 100644 8888888 9999999 M\0no-numstat\0");
    output.extend_from_slice(b"12\t3\t\0old name.txt\0new name.txt\0");
    output.extend_from_slice(b"0\t0\t\0src.txt\0copy.txt\0");
    output.extend_from_slice(b"1\t0\tta\tb\nline.txt\0");
    output.extend_from_slice(b"7\t0\t:colon\0");
    output.extend_from_slice(b"2\t0\tcaf\xe9.txt\0");
    output.extend_from_slice(b"4\t5\todd-letter\0");
    assert_eq!(
        parse_raw_numstat(&output),
        [
            renamed("old name.txt", "new name.txt", 12, 3),
            // A copy is a new file, with no old path.
            changed("copy.txt", DiffStatus::Added, 0, 0),
            changed("ta\tb\nline.txt", DiffStatus::Added, 1, 0),
            changed(":colon", DiffStatus::Added, 7, 0),
            changed("caf\u{fffd}.txt", DiffStatus::Added, 2, 0),
            changed("odd-letter", DiffStatus::Unspecified, 4, 5),
            pb::DiffEntry {
                added: None,
                removed: None,
                ..changed("no-numstat", DiffStatus::Modified, 0, 0)
            },
        ]
    );
}

#[test]
fn e43_the_reader_never_panics_and_keeps_what_it_read() {
    assert_eq!(parse_raw_numstat(b""), []);
    let good = b":100644 100644 1111111 2222222 M\0a.txt\0";
    let one = [pb::DiffEntry {
        added: None,
        removed: None,
        ..changed("a.txt", DiffStatus::Modified, 0, 0)
    }];
    // A second record that is cut, in every way.
    let tails: [&[u8]; 8] = [
        b":100644 100644",
        b":100644 100644 3333333 4444444 M",
        b":100644 100644 3333333 4444444 M\0",
        b":100644 100644 3333333 4444444 R100\0only-one-path\0",
        b":100644 100644 3333333\0b.txt\0",
        b":\0",
        b":::::\0\0\0",
        b":100644 100644 3333333 4444444 \0b.txt\0",
    ];
    for tail in tails {
        let mut output = good.to_vec();
        output.extend_from_slice(tail);
        assert_eq!(parse_raw_numstat(&output), one, "{:?}", String::from_utf8_lossy(tail));
    }
    // A numstat record that cannot be read ends the reading: the entry stays, with no count.
    for tail in [
        &b"x\ty\ta.txt\0"[..],
        b"1\t\0",
        b"1",
        b"\t\t\0",
        b"1\t2\t\0only-old\0",
        b"\xff\xfe\0",
    ] {
        let mut output = good.to_vec();
        output.extend_from_slice(tail);
        assert_eq!(parse_raw_numstat(&output), one, "{:?}", String::from_utf8_lossy(tail));
    }
    // Any bytes at all.
    for seed in 0..200u32 {
        let noise: Vec<u8> = (0..300u32)
            .map(
                |i| match (seed.wrapping_mul(2_654_435_761).wrapping_add(i.wrapping_mul(40_503)) >> 7) % 9 {
                    0 => 0,
                    1 => b':',
                    2 => b'\t',
                    3 => b' ',
                    4 => b'-',
                    5 => b'R',
                    6 => b'7',
                    7 => 0xff,
                    _ => b'a',
                },
            )
            .collect();
        let _ = parse_raw_numstat(&noise);
    }
}

// ---------------------------------------------------------- 4.1 the base

#[tokio::test(flavor = "multi_thread")]
async fn e43_the_base_is_origin_and_the_merge_base_is_where_the_branch_left_it() {
    let w = World::new();
    let start = w.head();
    assert_eq!(
        base_of(w.place()).await.expect("a base"),
        Base {
            name: "origin/main".into(),
            merge_base: start.clone(),
        }
    );
    // The branch gets a commit, and origin moves on: the merge base stays.
    write(&w.ws.join("src/a.txt"), "a1\na2\n");
    git(&w.ws, &["commit", "-q", "-am", "work"]);
    write(&w.main.join("other.txt"), "other\n");
    git(&w.main, &["add", "other.txt"]);
    git(&w.main, &["commit", "-q", "-m", "main moves"]);
    git(&w.main, &["push", "-q", "origin", "main"]);
    git(&w.main, &["fetch", "-q", "origin"]);
    assert_ne!(git(&w.main, &["rev-parse", "origin/main"]).trim(), start);
    assert_eq!(base_of(w.place()).await.expect("a base").merge_base, start);
}

#[tokio::test(flavor = "multi_thread")]
async fn e43_with_no_origin_ref_the_base_is_the_local_branch() {
    let w = World::new();
    let start = w.head();
    let local = Base {
        name: "main".into(),
        merge_base: start,
    };
    // A project with no origin.
    let no_origin = Place {
        has_origin: false,
        ..w.place()
    };
    assert_eq!(base_of(no_origin).await.expect("a base"), local);
    // A project with an origin whose ref is not there.
    git(&w.main, &["update-ref", "-d", "refs/remotes/origin/main"]);
    assert_eq!(base_of(w.place()).await.expect("a base"), local);
}

#[tokio::test(flavor = "multi_thread")]
async fn e43_no_base_and_no_common_commit_are_refused_with_the_text_of_the_contract() {
    let w = World::new();
    let missing = Place {
        base_branch: "release",
        ..w.place()
    };
    let error = base_of(missing).await.expect_err("no such branch");
    assert_eq!(error.code, ErrorCode::FailedPrecondition);
    assert_eq!(error.message, "the branch has no common commit with release");

    // A branch with a history of its own.
    git(&w.ws, &["checkout", "-q", "--orphan", "lonely"]);
    git(&w.ws, &["commit", "-q", "-m", "alone"]);
    let error = base_of(w.place()).await.expect_err("unrelated");
    assert_eq!(error.code, ErrorCode::FailedPrecondition);
    assert_eq!(error.message, "the branch has no common commit with origin/main");
    let tree = w.tree().await;
    let error = diff_workspace(w.place(), &tree).await.expect_err("unrelated");
    assert_eq!(error.code, ErrorCode::FailedPrecondition);
    let error = diff_file(w.place(), &tree.tree_id, "src/a.txt", "").await.expect_err("unrelated");
    assert_eq!(error.code, ErrorCode::FailedPrecondition);
    assert_eq!(error.message, "the branch has no common commit with origin/main");
}

// ------------------------------------------------------ 4.1 the whole diff

/// Committed work, staged work, work that is not staged, and files that git
/// does not track.
fn work(w: &World) {
    write(&w.ws.join("src/a.txt"), "a1\na2\n");
    git(&w.ws, &["commit", "-q", "-am", "work"]);
    std::fs::remove_file(w.ws.join("src/b.txt")).expect("delete");
    git(&w.ws, &["mv", "old.txt", "renamed.txt"]);
    std::fs::write(w.ws.join("bin.dat"), b"\0\x03\x04\x05").expect("write");
    write(&w.ws.join("staged.txt"), "staged\n");
    git(&w.ws, &["add", "staged.txt"]);
    write(&w.ws.join("new/untracked.txt"), "one\ntwo\n");
    write(&w.ws.join("build.log"), "ignored\n");
    write(&w.ws.join(".context/notes.md"), "notes\n");
}

#[tokio::test(flavor = "multi_thread")]
async fn e43_the_diff_holds_committed_staged_unstaged_and_untracked_work() {
    let w = World::new();
    let start = w.head();
    work(&w);
    let big = std::fs::File::create(w.ws.join("big.bin")).expect("big");
    big.set_len(CHECKPOINT_FILE_MAX_BYTES + 1).expect("size");
    let status = git(&w.ws, &["status", "--porcelain"]);

    let diff = w.diff().await;
    assert_eq!(
        diff,
        pb::WorkspaceDiff {
            base: "origin/main".into(),
            merge_base: start,
            files: vec![
                binary("bin.dat", DiffStatus::Modified),
                changed("new/untracked.txt", DiffStatus::Added, 2, 0),
                renamed("old.txt", "renamed.txt", 0, 0),
                changed("src/a.txt", DiffStatus::Modified, 1, 0),
                changed("src/b.txt", DiffStatus::Deleted, 0, 1),
                changed("staged.txt", DiffStatus::Added, 1, 0),
            ],
            added: 4,
            removed: 1,
            skipped: vec![pb::SkippedFile {
                path: "big.bin".into(),
                bytes: CHECKPOINT_FILE_MAX_BYTES + 1,
            }],
            cut: false,
        },
        "in path order; the ignored files and the big file are no changes"
    );
    // Nothing of the owner changed.
    assert_eq!(git(&w.ws, &["status", "--porcelain"]), status);
    assert_eq!(git(&w.ws, &["for-each-ref", "refs/bastion"]), "");
}

#[tokio::test(flavor = "multi_thread")]
async fn e43_a_workspace_with_no_change_has_an_empty_diff() {
    let w = World::new();
    let diff = w.diff().await;
    assert_eq!(
        diff,
        pb::WorkspaceDiff {
            base: "origin/main".into(),
            merge_base: w.head(),
            ..Default::default()
        }
    );
    // What origin got after the branch left is no change of the workspace.
    write(&w.main.join("other.txt"), "other\n");
    git(&w.main, &["add", "other.txt"]);
    git(&w.main, &["commit", "-q", "-m", "main moves"]);
    git(&w.main, &["push", "-q", "origin", "main"]);
    assert!(w.diff().await.files.is_empty());
}

#[tokio::test(flavor = "multi_thread")]
async fn e43_the_list_is_cut_at_diff_files_max_and_the_sums_count_every_file() {
    let w = World::new();
    let count = DIFF_FILES_MAX + 10;
    std::fs::create_dir_all(w.ws.join("many")).expect("folder");
    for i in 0..count {
        std::fs::write(w.ws.join(format!("many/f{i:05}")), b"line\n").expect("write");
    }
    let diff = w.diff().await;
    assert!(diff.cut);
    assert_eq!(diff.files.len(), DIFF_FILES_MAX);
    assert_eq!(diff.added, count as u64, "also the files after the cut");
    assert_eq!(diff.removed, 0);
    let expected: Vec<String> = (0..DIFF_FILES_MAX).map(|i| format!("many/f{i:05}")).collect();
    let paths: Vec<&str> = diff.files.iter().map(|f| f.path.as_str()).collect();
    assert_eq!(paths, expected, "the first ones in path order");
}

#[tokio::test(flavor = "multi_thread")]
async fn e43_the_list_stays_inside_the_byte_budget() {
    let w = World::new();
    let count = DIFF_FILES_MAX - 10;
    let folder = format!("long/{}", "d".repeat(200));
    std::fs::create_dir_all(w.ws.join(&folder)).expect("folder");
    for i in 0..count {
        std::fs::write(w.ws.join(format!("{folder}/{i:0>200}")), b"line\n").expect("write");
    }
    let diff = w.diff().await;
    let bytes: usize = diff.files.iter().map(Message::encoded_len).sum();
    assert!(diff.cut);
    assert!(diff.files.len() < count, "the bytes end the list, not the count");
    assert!(bytes <= DIFF_LIST_BYTES, "{bytes}");
    let one = diff.files[0].encoded_len();
    assert!(bytes + one > DIFF_LIST_BYTES, "the list is as full as the budget allows");
    assert_eq!(diff.added, count as u64);
}

#[tokio::test(flavor = "multi_thread")]
async fn e43_a_git_that_fails_is_a_fixed_text_and_leaves_nothing() {
    let mut w = World::new();
    work(&w);
    let tree = w.tree().await;
    // This git fails every `git -c …`, which is how both diffs start.
    let script = w.top.join("bad-git");
    let text = format!(
        "#!/bin/sh\nif [ \"$1\" = \"-c\" ]; then echo 'fatal: {}/secret' >&2; exit 128; fi\nexec '{}' \"$@\"\n",
        w.top.display(),
        w.tools.git.display()
    );
    std::fs::write(&script, text).expect("script");
    std::fs::set_permissions(&script, std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("mode");
    w.tools.git = script;

    let error = diff_workspace(w.place(), &tree).await.expect_err("git failed");
    assert_eq!(error.code, ErrorCode::ToolFailed);
    assert_eq!(error.message, "git could not make the diff");
    let error = diff_file(w.place(), &tree.tree_id, "src/a.txt", "").await.expect_err("git failed");
    assert_eq!(error.code, ErrorCode::ToolFailed);
    assert_eq!(error.message, "git could not make the diff");
    assert_eq!(names_in(&w.tmp), [""; 0]);
}

// -------------------------------------------------------- 4.2 diff_file

#[tokio::test(flavor = "multi_thread")]
async fn e43_the_diff_of_a_file_is_the_unified_diff_of_git() {
    let w = World::new();
    work(&w);

    let text = w.text("src/a.txt").await;
    assert!(text.starts_with("diff --git a/src/a.txt b/src/a.txt\nindex "), "{text}");
    assert!(
        text.ends_with(" 100644\n--- a/src/a.txt\n+++ b/src/a.txt\n@@ -1 +1,2 @@\n a1\n+a2\n"),
        "{text}"
    );
    // A file that git does not track is a new file.
    let text = w.text("new/untracked.txt").await;
    assert!(
        text.starts_with("diff --git a/new/untracked.txt b/new/untracked.txt\nnew file mode 100644\n"),
        "{text}"
    );
    assert!(
        text.ends_with("--- /dev/null\n+++ b/new/untracked.txt\n@@ -0,0 +1,2 @@\n+one\n+two\n"),
        "{text}"
    );
    // A deleted one.
    let text = w.text("src/b.txt").await;
    assert!(text.contains("deleted file mode 100644\n"), "{text}");
    assert!(text.ends_with("--- a/src/b.txt\n+++ /dev/null\n@@ -1 +0,0 @@\n-b1\n"), "{text}");
    // No color and no pager, whatever the terminal is.
    assert!(!text.contains('\u{1b}'));
}

#[tokio::test(flavor = "multi_thread")]
async fn e43_a_rename_needs_the_old_path() {
    let w = World::new();
    work(&w);
    write(&w.ws.join("renamed.txt"), "one\ntwo\nthree\nfour\n");
    let with_old = w.file("renamed.txt", "old.txt").await.expect("a diff");
    assert_eq!(with_old.path, "renamed.txt");
    assert!(
        with_old.text.contains("rename from old.txt\nrename to renamed.txt\n"),
        "{}",
        with_old.text
    );
    assert!(
        with_old.text.ends_with("@@ -1,3 +1,4 @@\n one\n two\n three\n+four\n"),
        "{}",
        with_old.text
    );
    // Without it git prints the file as a new one.
    let without = w.text("renamed.txt").await;
    assert!(without.contains("new file mode 100644\n"), "{without}");
    assert!(!without.contains("rename from"), "{without}");
}

#[tokio::test(flavor = "multi_thread")]
async fn e43_a_binary_file_and_a_path_with_no_change_have_an_empty_text() {
    let w = World::new();
    work(&w);
    for path in ["bin.dat", "README.md", "no/such/file.txt", "build.log"] {
        let diff = w.file(path, "").await.expect("a diff");
        assert_eq!(
            diff,
            pb::FileDiff {
                path: path.into(),
                text: String::new(),
                cut: false,
            },
            "{path}"
        );
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e43_the_path_is_taken_as_it_is_written_and_checked_by_the_path_rule() {
    let w = World::new();
    work(&w);
    write(&w.ws.join("src/[a].txt"), "brackets\n");
    // Not a pattern: `src/*.txt` and `src/[a].txt` name one file each.
    assert_eq!(w.text("src/*.txt").await, "");
    let text = w.text("src/[a].txt").await;
    assert!(text.ends_with("@@ -0,0 +1 @@\n+brackets\n"), "{text}");
    assert_eq!(w.text(":(glob)src/**").await, "");
    assert_eq!(w.text("-p").await, "");

    for path in [
        "",
        "/etc/hosts",
        "../main/README.md",
        "src/../README.md",
        ".git/config",
        ".GIT/config",
        "src//a.txt",
    ] {
        let error = w.file(path, "").await.expect_err(path);
        assert_eq!(error.code, ErrorCode::InvalidArgument, "{path:?}");
    }
    let error = w.file("renamed.txt", "../old.txt").await.expect_err("a bad old path");
    assert_eq!(error.code, ErrorCode::InvalidArgument);
}

#[tokio::test(flavor = "multi_thread")]
async fn e43_bytes_that_are_not_utf8_are_replaced() {
    let w = World::new();
    std::fs::write(w.ws.join("latin1.txt"), b"caf\xe9\n").expect("write");
    let text = w.text("latin1.txt").await;
    assert!(text.ends_with("@@ -0,0 +1 @@\n+caf\u{fffd}\n"), "{text}");
}

#[tokio::test(flavor = "multi_thread")]
async fn e43_a_long_diff_is_cut_at_a_line_end() {
    let w = World::new();
    let line = format!("{}\n", "x".repeat(99));
    let lines = DIFF_FILE_MAX_BYTES / 100 + 2_000;
    std::fs::write(w.ws.join("long.txt"), line.repeat(lines)).expect("write");
    let tree = w.tree().await;
    let diff = diff_file(w.place(), &tree.tree_id, "long.txt", "").await.expect("a diff");
    assert!(diff.cut);
    assert!(diff.text.len() <= DIFF_FILE_MAX_BYTES, "{}", diff.text.len());
    assert!(diff.text.ends_with('\n'), "cut at a line end");
    // It is the start of what git prints, cut after the last whole line that fits.
    let whole = Command::new("git")
        .args(["diff", "--no-color", "-U3"])
        .arg(git(&w.ws, &["merge-base", "origin/main", "HEAD"]).trim())
        .arg(&tree.tree_id)
        .args(["--", "long.txt"])
        .current_dir(&w.ws)
        .envs(git_env())
        .output()
        .expect("git runs");
    let whole = String::from_utf8(whole.stdout).expect("utf-8");
    assert!(whole.len() > DIFF_FILE_MAX_BYTES);
    assert!(whole.starts_with(&diff.text));
    assert!(diff.text.len() + 101 > DIFF_FILE_MAX_BYTES, "one more line would not fit");

    // A replaced byte takes 3 bytes: the cut comes after the replacement.
    let line: Vec<u8> = [vec![0xff; 99], vec![b'\n']].concat();
    std::fs::write(w.ws.join("odd.txt"), line.repeat(DIFF_FILE_MAX_BYTES / 200)).expect("write");
    let diff = w.file("odd.txt", "").await.expect("a diff");
    assert!(diff.cut);
    assert!(diff.text.len() <= DIFF_FILE_MAX_BYTES, "{}", diff.text.len());
    assert!(diff.text.ends_with("\u{fffd}\n"));

    // A diff at the limit or below it is whole.
    let small = w.file("src/a.txt", "").await.expect("a diff");
    assert!(!small.cut);
}

// ------------------------------------------------- through the engine

fn diff_body(workspace_id: &str) -> Body {
    Body::DiffWorkspace(pb::DiffWorkspace {
        workspace_id: workspace_id.into(),
    })
}

fn file_body(workspace_id: &str, path: &str) -> Body {
    Body::DiffFile(pb::DiffFile {
        workspace_id: workspace_id.into(),
        path: path.into(),
        old_path: String::new(),
    })
}

#[tokio::test(flavor = "multi_thread")]
async fn e43_the_engine_gives_the_diff_of_a_ready_workspace() {
    let w = EngineWorld::new("exit 1").await;
    let project = w.project("alpha", "").await;
    let workspace = w.workspace(&project.project_id).await;
    let id = &workspace.workspace_id;
    let folder = w.folder(id);
    let start = git(&folder, &["rev-parse", "HEAD"]).trim().to_string();
    write(&folder.join("README.md"), "# test\nmore\n");
    write(&folder.join("new.txt"), "new\n");
    write(&folder.join(".context/notes.md"), "notes\n");
    let status = git(&folder, &["status", "--porcelain"]);

    let Ok(Outcome::Diff(diff)) = w.run(diff_body(id)).await else {
        panic!("diff_workspace gave no diff");
    };
    assert_eq!(
        diff,
        pb::WorkspaceDiff {
            base: "origin/main".into(),
            merge_base: start,
            files: vec![
                changed("README.md", DiffStatus::Modified, 1, 0),
                changed("new.txt", DiffStatus::Added, 1, 0),
            ],
            added: 2,
            removed: 0,
            skipped: Vec::new(),
            cut: false,
        },
        ".context and the copy of the copy list are no changes"
    );
    let Ok(Outcome::FileDiff(file)) = w.run(file_body(id, "README.md")).await else {
        panic!("diff_file gave no diff");
    };
    assert!(file.text.ends_with("@@ -1 +1,2 @@\n # test\n+more\n"), "{}", file.text);
    let error = w.run(file_body(id, ".git/config")).await.expect_err("the path rule");
    assert_eq!(error.code, ErrorCode::InvalidArgument as i32);

    // Nothing stays: no file in state/tmp, no ref, and the same status.
    assert_eq!(w.tmp_files(), [""; 0]);
    assert_eq!(git(&folder, &["for-each-ref", "refs/bastion"]), "");
    assert_eq!(git(&folder, &["status", "--porcelain"]), status);
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn p60_the_engine_refuses_a_diff_of_a_plain_folder_and_of_a_workspace_that_is_not_ready() {
    let w = EngineWorld::new("exit 1").await;
    let folder = w.top.join("home/Code/notes");
    write(&folder.join("todo.md"), "- one\n");
    let plain = w.open(&folder).await;
    let only = w.only_workspace(&plain.project_id);
    for body in [diff_body(&only.workspace_id), file_body(&only.workspace_id, "todo.md")] {
        let error = w.run(body).await.expect_err("a plain folder has no diff");
        assert_eq!(error.code, ErrorCode::FailedPrecondition as i32);
    }

    let project = w.project("alpha", "").await;
    let workspace = w.workspace(&project.project_id).await;
    let id = &workspace.workspace_id;
    for state in [WorkspaceState::Archiving, WorkspaceState::Archived, WorkspaceState::Failed] {
        w.set_state(id, state);
        for body in [diff_body(id), file_body(id, "README.md")] {
            let error = w.run(body).await.expect_err("refused");
            assert_eq!(error.code, ErrorCode::FailedPrecondition as i32, "{state:?}");
        }
    }
    w.registry.shutdown().await;
}

// ------------------------------- proposed by the reference builder of E43

/// A `git` that fails one subcommand with status 128 and a path of the host.
fn git_failing(w: &mut World, subcommand: &str) {
    let script = w.top.join("bad-git");
    let text = format!(
        "#!/bin/sh\nif [ \"$1\" = \"{subcommand}\" ]; then echo 'fatal: {}/secret' >&2; exit 128; fi\nexec '{}' \"$@\"\n",
        w.top.display(),
        w.tools.git.display()
    );
    std::fs::write(&script, text).expect("script");
    std::fs::set_permissions(&script, std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("mode");
    w.tools.git = script;
}

#[tokio::test(flavor = "multi_thread")]
async fn e43_the_settings_of_the_owner_do_not_change_the_diff() {
    let w = World::new();
    // The base gets a file of nine lines with a name that is not ASCII.
    write(&w.main.join("caf\u{e9}.txt"), "1\n2\n3\n4\n5\n6\n7\n8\n9\n");
    git(&w.main, &["add", "."]);
    git(&w.main, &["commit", "-q", "-m", "nine lines"]);
    git(&w.main, &["push", "-q", "origin", "main"]);
    git(&w.ws, &["merge", "-q", "--ff-only", "origin/main"]);
    work(&w);
    write(&w.ws.join("renamed.txt"), "one\ntwo\nthree\nfour\n");
    let plain_list = w.diff().await;
    let plain_rename = w.file("renamed.txt", "old.txt").await.expect("a diff").text;
    write(&w.ws.join("caf\u{e9}.txt"), "1\n2\n3\n4\nfive\n6\n7\n8\n9\n");
    let plain_text = w.text("caf\u{e9}.txt").await;
    assert!(
        plain_text.starts_with("diff --git a/caf\u{e9}.txt b/caf\u{e9}.txt\n"),
        "{plain_text}"
    );
    assert!(
        plain_text.contains("@@ -2,7 +2,7 @@\n 2\n 3\n 4\n-5\n+five\n 6\n 7\n 8\n"),
        "{plain_text}"
    );

    let external = w.top.join("external-diff");
    std::fs::write(&external, "#!/bin/sh\necho EXTERNAL\n").expect("script");
    std::fs::set_permissions(&external, std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("mode");
    for (key, value) in [
        ("diff.renames", "false"),
        ("color.ui", "always"),
        ("color.diff", "always"),
        ("diff.noprefix", "true"),
        ("diff.mnemonicPrefix", "true"),
        ("diff.context", "1"),
        ("core.quotePath", "true"),
        ("diff.external", external.to_str().expect("utf-8")),
        ("diff.upper.textconv", "tr a-z A-Z <"),
    ] {
        git(&w.main, &["config", key, value]);
    }
    write(&w.main.join(".git/info/attributes"), "*.txt diff=upper\n");
    assert_eq!(w.text("caf\u{e9}.txt").await, plain_text);
    assert_eq!(w.file("renamed.txt", "old.txt").await.expect("a diff").text, plain_rename);
    write(&w.ws.join("caf\u{e9}.txt"), "1\n2\n3\n4\n5\n6\n7\n8\n9\n");
    assert_eq!(w.diff().await, plain_list);
}

#[tokio::test(flavor = "multi_thread")]
async fn e43_a_failure_of_git_in_the_base_is_the_fixed_text() {
    for subcommand in ["rev-parse", "merge-base"] {
        let mut w = World::new();
        let tree = w.tree().await;
        git_failing(&mut w, subcommand);
        let error = base_of(w.place()).await.expect_err("git failed");
        assert_eq!(error.code, ErrorCode::ToolFailed, "{subcommand}");
        assert_eq!(error.message, "git could not make the diff", "{subcommand}");
        let error = diff_workspace(w.place(), &tree).await.expect_err("git failed");
        assert_eq!(error.message, "git could not make the diff", "{subcommand}");
        let error = diff_file(w.place(), &tree.tree_id, "src/a.txt", "").await.expect_err("git failed");
        assert_eq!(error.message, "git could not make the diff", "{subcommand}");
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e43_a_head_with_no_commit_has_no_common_commit() {
    let w = World::new();
    git(&w.ws, &["checkout", "-q", "--orphan", "lonely"]);
    let error = base_of(w.place()).await.expect_err("no commit");
    assert_eq!(error.code, ErrorCode::FailedPrecondition);
    assert_eq!(error.message, "the branch has no common commit with origin/main");
}

#[test]
fn e43_a_record_that_cannot_be_read_adds_no_entry() {
    let good = b":100644 100644 1111111 2222222 M\0a.txt\0";
    let tails: [&[u8]; 7] = [
        b":100644 100644",
        b":100644 100644 3333333 4444444 M",
        b":100644 100644 3333333 4444444 M\0",
        b":100644 100644 3333333 4444444 R100\0only-one-path\0",
        b":100644 100644 3333333\0b.txt\0",
        b":\0",
        b":::::\0\0\0",
    ];
    for tail in tails {
        let mut output = good.to_vec();
        output.extend_from_slice(tail);
        assert_eq!(parse_raw_numstat(&output).len(), 1, "{:?}", String::from_utf8_lossy(tail));
    }
    // A numstat record of a path with no raw record changes nothing, and the reading goes on.
    let read = parse_raw_numstat(b":100644 100644 1111111 2222222 M\0a.txt\x009\t9\tother\x001\t2\ta.txt\0");
    assert_eq!(read, [changed("a.txt", DiffStatus::Modified, 1, 2)]);
}
