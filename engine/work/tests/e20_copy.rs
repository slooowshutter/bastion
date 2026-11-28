//! Acceptance tests of card E20: the copy list. CONTRACTS-2.md section 6.1.

mod common;

use std::collections::BTreeSet;
use std::os::unix::fs::PermissionsExt;
use std::path::Path;

use common::write;
use bastion_core::limits::{COPY_FILE_MAX_BYTES, COPY_FILES_MAX};
use bastion_protocol::pb::ErrorCode;
use bastion_work::copy::{CopyOptions, REBUILDABLE_DEFAULT, copy_files, matches};

fn options(patterns: &[&str]) -> CopyOptions {
    CopyOptions {
        patterns: patterns.iter().map(|p| p.to_string()).collect(),
        skip_names: REBUILDABLE_DEFAULT.iter().map(|n| n.to_string()).collect(),
        ..Default::default()
    }
}

fn two_folders() -> (tempfile::TempDir, std::path::PathBuf, std::path::PathBuf) {
    let dir = tempfile::tempdir().expect("temp dir");
    let (main, worktree) = (dir.path().join("main"), dir.path().join("w"));
    std::fs::create_dir_all(&main).expect("main");
    std::fs::create_dir_all(&worktree).expect("worktree");
    (dir, main, worktree)
}

fn text(path: &Path) -> String {
    std::fs::read_to_string(path).unwrap_or_else(|error| panic!("{}: {error}", path.display()))
}

#[test]
fn e20_patterns_match_as_the_contract_says() {
    // No slash in the pattern: the file name, in any folder.
    assert!(matches(".env*", ".env"));
    assert!(matches(".env*", ".env.local"));
    assert!(matches(".env*", "apps/web/.env.production"));
    assert!(!matches(".env*", "env"));
    assert!(!matches(".env*", "apps/.envrc/file"));
    // A slash: the whole path, from the top.
    assert!(matches("config/local.json", "config/local.json"));
    assert!(!matches("config/local.json", "apps/config/local.json"));
    assert!(matches("config/*.json", "config/a.json"));
    assert!(!matches("config/*.json", "config/sub/a.json"), "* does not cross a slash");
    assert!(matches("a?c", "abc"));
    assert!(!matches("a?c", "ac"));
    assert!(!matches("a?c", "a/c"));
    // Nothing else is special.
    assert!(matches("a[b].txt", "a[b].txt"));
    assert!(!matches("a[b].txt", "ab.txt"));
    assert!(matches("*", "anything.at.all"));
    assert!(matches("naïve-*", "naïve-日本"));
}

#[test]
fn e20_files_are_copied_to_the_same_place_with_their_mode() {
    let (_dir, main, worktree) = two_folders();
    write(&main.join(".env"), "A=1\n");
    write(&main.join("apps/web/.env.local"), "B=2\n");
    write(&main.join("config/local.json"), "{}\n");
    write(&main.join("src/main.rs"), "fn main() {}\n");
    std::fs::set_permissions(main.join(".env"), std::fs::Permissions::from_mode(0o600)).expect("mode");
    let report = copy_files(&main, &worktree, &options(&[".env*", "config/local.json"])).expect("copy");
    assert_eq!(report.copied, [".env", "apps/web/.env.local", "config/local.json"]);
    assert!(report.too_big.is_empty());
    assert_eq!(text(&worktree.join(".env")), "A=1\n");
    assert_eq!(text(&worktree.join("apps/web/.env.local")), "B=2\n");
    assert_eq!(
        std::fs::metadata(worktree.join(".env")).expect("file").permissions().mode() & 0o777,
        0o600
    );
    assert!(!worktree.join("src").exists());
}

#[test]
fn e20_a_tracked_file_and_a_file_that_is_there_stay() {
    let (_dir, main, worktree) = two_folders();
    write(&main.join(".env"), "master\n");
    write(&main.join(".env.example"), "master example\n");
    write(&main.join(".env.local"), "master local\n");
    write(&worktree.join(".env.example"), "from git\n");
    write(&worktree.join(".env.local"), "my own\n");
    let mut opts = options(&[".env*"]);
    opts.tracked = BTreeSet::from([".env.example".to_string()]);
    let report = copy_files(&main, &worktree, &opts).expect("copy");
    assert_eq!(report.copied, [".env"]);
    assert_eq!(text(&worktree.join(".env.example")), "from git\n");
    assert_eq!(text(&worktree.join(".env.local")), "my own\n");

    // "Copy again" replaces what is there, and still never a tracked file.
    opts.replace = true;
    let report = copy_files(&main, &worktree, &opts).expect("copy again");
    assert_eq!(report.copied, [".env", ".env.local"]);
    assert_eq!(text(&worktree.join(".env.local")), "master local\n");
    assert_eq!(
        std::fs::read_dir(&worktree).expect("list").count(),
        3,
        "no temp file of a copy stays"
    );
    assert_eq!(text(&worktree.join(".env.example")), "from git\n");
}

#[test]
fn e20_the_search_stays_out_of_git_shared_and_rebuildable_folders() {
    let (_dir, main, worktree) = two_folders();
    for path in [
        ".git/.env",
        "node_modules/pkg/.env",
        "apps/web/node_modules/.env",
        "data/.env",
        "apps/data/.env",
        "dist/.env",
        "ok/.env",
    ] {
        write(&main.join(path), "x\n");
    }
    let mut opts = options(&[".env*"]);
    opts.shared_folders = vec!["data".to_string()];
    opts.skip_names.push("dist".to_string());
    let report = copy_files(&main, &worktree, &opts).expect("copy");
    // `data` is a shared folder at the top only. `apps/data` is a plain folder.
    assert_eq!(report.copied, ["apps/data/.env", "ok/.env"]);
}

#[test]
fn e20_a_link_is_never_copied_and_never_followed() {
    let (dir, main, worktree) = two_folders();
    let outside = dir.path().join("outside");
    write(&outside.join(".env"), "secret of another place\n");
    write(&outside.join("file"), "x\n");
    std::os::unix::fs::symlink(outside.join("file"), main.join(".env.link")).expect("a link to a file");
    std::os::unix::fs::symlink(&outside, main.join("linked")).expect("a link to a folder");
    write(&main.join(".env"), "A=1\n");
    let report = copy_files(&main, &worktree, &options(&[".env*"])).expect("copy");
    assert_eq!(report.copied, [".env"]);
    assert!(!worktree.join(".env.link").exists() && !worktree.join("linked").exists());
}

/// Found by the checker of P2.0: a setup command can make `.env` of a
/// workspace a link to the master file. A copy through that link emptied the
/// master.
#[test]
fn e20_a_link_in_the_worktree_is_never_written_through() {
    let (dir, main, worktree) = two_folders();
    write(&main.join(".env"), "the master\n");
    write(&main.join(".env.local"), "local master\n");
    write(&main.join(".env.other"), "other master\n");
    write(&main.join(".env.dir"), "x\n");
    let elsewhere = dir.path().join("elsewhere.txt");
    write(&elsewhere, "not ours\n");
    std::os::unix::fs::symlink(main.join(".env"), worktree.join(".env")).expect("a link to the master");
    std::os::unix::fs::symlink(&elsewhere, worktree.join(".env.local")).expect("a link to another file");
    std::os::unix::fs::symlink(dir.path().join("nothing-here"), worktree.join(".env.other")).expect("a broken link");
    std::fs::create_dir_all(worktree.join(".env.dir")).expect("a folder in the way");
    for replace in [false, true] {
        let mut opts = options(&[".env*"]);
        opts.replace = replace;
        let report = copy_files(&main, &worktree, &opts).expect("copy");
        assert!(report.copied.is_empty(), "replace {replace}: {:?}", report.copied);
        assert_eq!(report.left_alone, [".env", ".env.dir", ".env.local", ".env.other"]);
        assert_eq!(
            text(&main.join(".env")),
            "the master\n",
            "the master file was written through the link"
        );
        assert_eq!(text(&elsewhere), "not ours\n");
        assert!(!dir.path().join("nothing-here").exists(), "a file was made through a broken link");
        assert!(
            std::fs::symlink_metadata(worktree.join(".env"))
                .expect("there")
                .file_type()
                .is_symlink()
        );
    }
}

#[test]
fn e20_a_file_over_the_limit_is_left_out_and_named() {
    let (_dir, main, worktree) = two_folders();
    let big = std::fs::File::create(main.join(".env.big")).expect("create");
    big.set_len(COPY_FILE_MAX_BYTES + 1).expect("a sparse file");
    let at_limit = std::fs::File::create(main.join(".env.limit")).expect("create");
    at_limit.set_len(COPY_FILE_MAX_BYTES).expect("a sparse file");
    let report = copy_files(&main, &worktree, &options(&[".env*"])).expect("copy");
    assert_eq!(report.copied, [".env.limit"]);
    assert_eq!(report.too_big, [".env.big"]);
    assert!(!worktree.join(".env.big").exists());
}

#[test]
fn e20_too_many_files_copy_nothing() {
    let (_dir, main, worktree) = two_folders();
    for index in 0..=COPY_FILES_MAX {
        write(&main.join(format!("many/{index}.cfg")), "x");
    }
    let error = copy_files(&main, &worktree, &options(&["*.cfg"])).expect_err("over the limit");
    assert_eq!(error.code, ErrorCode::LimitExceeded);
    assert!(!worktree.join("many").exists(), "nothing is copied when the limit is passed");
    std::fs::remove_file(main.join("many/0.cfg")).expect("remove one");
    assert_eq!(
        copy_files(&main, &worktree, &options(&["*.cfg"]))
            .expect("at the limit")
            .copied
            .len(),
        COPY_FILES_MAX
    );
}
