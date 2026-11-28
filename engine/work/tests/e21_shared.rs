//! Acceptance tests of card E21: shared folders, `.context` and the exclude
//! file. CONTRACTS-2.md sections 6.1 and 6.5.

mod common;

use std::collections::BTreeSet;
use std::path::PathBuf;

use common::write;
use bastion_protocol::pb::ErrorCode;
use bastion_work::shared::{add_exclude_line, link_shared, make_context};

fn folders() -> (tempfile::TempDir, PathBuf, PathBuf, PathBuf) {
    let dir = tempfile::tempdir().expect("temp dir");
    // The resolved path, so that a link target can be compared.
    let top = std::fs::canonicalize(dir.path()).expect("resolve");
    let (main, worktree) = (top.join("main"), top.join("w"));
    std::fs::create_dir_all(&main).expect("main");
    std::fs::create_dir_all(&worktree).expect("worktree");
    let exclude = main.join(".git/info/exclude");
    (dir, main, worktree, exclude)
}

#[test]
fn e21_the_exclude_file_gets_each_line_one_time() {
    let (_dir, _main, _worktree, exclude) = folders();
    assert!(
        add_exclude_line(&exclude, ".context/").expect("add"),
        "the file and its folder are made"
    );
    assert_eq!(std::fs::read_to_string(&exclude).expect("read"), ".context/\n");
    assert!(!add_exclude_line(&exclude, ".context/").expect("add again"));
    assert!(add_exclude_line(&exclude, "/data").expect("add"));
    assert_eq!(std::fs::read_to_string(&exclude).expect("read"), ".context/\n/data\n");

    // The lines of the person stay, and a last line with no line end gets one.
    write(&exclude, "# my own\n*.log\n/data-old");
    assert!(add_exclude_line(&exclude, "/data").expect("add"), "/data-old is another line");
    assert_eq!(
        std::fs::read_to_string(&exclude).expect("read"),
        "# my own\n*.log\n/data-old\n/data\n"
    );
    assert!(!exclude.with_file_name("exclude.tmp").exists());
    let left: Vec<_> = std::fs::read_dir(exclude.parent().expect("folder"))
        .expect("list")
        .flatten()
        .map(|e| e.file_name())
        .collect();
    assert_eq!(left.len(), 1, "no temp file stays: {left:?}");
}

#[test]
fn e21_a_shared_folder_is_made_linked_and_excluded() {
    let (_dir, main, worktree, exclude) = folders();
    let tracked = BTreeSet::from(["README.md".to_string(), "database/schema.sql".to_string()]);
    link_shared(&main, &worktree, "data", &tracked, &exclude).expect("link");
    assert!(main.join("data").is_dir(), "the real folder is made in the main folder");
    let link = worktree.join("data");
    assert!(std::fs::symlink_metadata(&link).expect("link").file_type().is_symlink());
    assert_eq!(std::fs::read_link(&link).expect("target"), main.join("data"));
    assert_eq!(std::fs::read_to_string(&exclude).expect("read"), "/data\n");

    // A file written through the link is in the main folder.
    write(&link.join("big.bin"), "x");
    assert!(main.join("data/big.bin").is_file());
    // A second call changes nothing.
    link_shared(&main, &worktree, "data", &tracked, &exclude).expect("again");
    assert_eq!(std::fs::read_to_string(&exclude).expect("read"), "/data\n");
    assert!(main.join("data/big.bin").is_file());

    // A deeper entry: the folders above the link are made.
    link_shared(&main, &worktree, "var/cache", &tracked, &exclude).expect("deep");
    assert_eq!(
        std::fs::read_link(worktree.join("var/cache")).expect("target"),
        main.join("var/cache")
    );
    assert!(std::fs::read_to_string(&exclude).expect("read").ends_with("/var/cache\n"));
}

#[test]
fn e21_a_path_that_git_tracks_is_refused() {
    let (_dir, main, worktree, exclude) = folders();
    for tracked in ["data", "data/seed.sql", "data/deep/file"] {
        let error = link_shared(&main, &worktree, "data", &BTreeSet::from([tracked.to_string()]), &exclude).expect_err(tracked);
        assert_eq!(error.code, ErrorCode::FailedPrecondition);
        assert!(error.message.contains("data"), "{}", error.message);
    }
    assert!(
        !worktree.join("data").exists() && !exclude.exists(),
        "nothing is made for a refused entry"
    );
    // "database" is not under "data".
    link_shared(&main, &worktree, "data", &BTreeSet::from(["database/x".to_string()]), &exclude).expect("another folder");
}

#[test]
fn e21_what_is_in_the_way_is_handled_with_care() {
    let (_dir, main, worktree, exclude) = folders();
    let none = BTreeSet::new();
    // An empty real folder in the worktree gives way to the link.
    std::fs::create_dir_all(worktree.join("empty")).expect("folder");
    link_shared(&main, &worktree, "empty", &none, &exclude).expect("an empty folder");
    assert!(
        std::fs::symlink_metadata(worktree.join("empty"))
            .expect("link")
            .file_type()
            .is_symlink()
    );
    // A folder with something in it is never removed.
    write(&worktree.join("full/file"), "work\n");
    let error = link_shared(&main, &worktree, "full", &none, &exclude).expect_err("a folder with a file");
    assert_eq!(error.code, ErrorCode::FailedPrecondition);
    assert!(worktree.join("full/file").is_file());
    // A plain file at the place of the real folder.
    write(&main.join("plain"), "a file\n");
    let error = link_shared(&main, &worktree, "plain", &none, &exclude).expect_err("a file in the main folder");
    assert_eq!(error.code, ErrorCode::FailedPrecondition);
}

#[test]
fn e21_the_context_folder_is_made_and_excluded() {
    let (_dir, _main, worktree, exclude) = folders();
    make_context(&worktree, &exclude).expect("make");
    assert!(worktree.join(".context").is_dir());
    assert_eq!(std::fs::read_to_string(&exclude).expect("read"), ".context/\n");
    write(&worktree.join(".context/notes.md"), "keep\n");
    make_context(&worktree, &exclude).expect("again");
    assert!(worktree.join(".context/notes.md").is_file());
    assert_eq!(std::fs::read_to_string(&exclude).expect("read"), ".context/\n");
}
