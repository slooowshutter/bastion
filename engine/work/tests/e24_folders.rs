//! Acceptance tests of card E24: folder tokens, the folder list and the
//! iCloud check. CONTRACTS-2.md sections 5.2 and 5.4.

mod common;

use std::path::{Path, PathBuf};

use bastion_core::limits::{FOLDER_LIST_MAX, FOLDER_TOKENS_MAX};
use bastion_protocol::pb::ErrorCode;
use bastion_work::folders::{FolderTokens, icloud_refusal, list_folder};
use common::write;

fn top() -> (tempfile::TempDir, PathBuf) {
    let dir = tempfile::tempdir().expect("temp dir");
    let top = std::fs::canonicalize(dir.path()).expect("resolve");
    (dir, top)
}

#[test]
fn e24_a_token_is_random_stable_and_private_to_its_table() {
    let mut tokens = FolderTokens::new();
    assert!(tokens.is_empty());
    let a = tokens.token_for(Path::new("/Users/someone/Code"));
    let b = tokens.token_for(Path::new("/Users/someone/Code/alpha"));
    assert_eq!(a.len(), 64);
    assert!(a.bytes().all(|c| c.is_ascii_digit() || (b'a'..=b'f').contains(&c)));
    assert_ne!(a, b);
    assert!(!a.contains("someone"));
    assert_eq!(
        tokens.token_for(Path::new("/Users/someone/Code")),
        a,
        "the same folder, the same token"
    );
    assert_eq!(tokens.len(), 2);
    assert_eq!(tokens.folder_of(&a), Some(PathBuf::from("/Users/someone/Code")));
    assert_eq!(tokens.folder_of("not a token"), None);
    assert_eq!(tokens.folder_of(""), None);
    // Another table (another engine, or the same one after a restart) does not know it.
    let mut other = FolderTokens::new();
    assert_eq!(other.folder_of(&a), None);
    assert_ne!(other.token_for(Path::new("/Users/someone/Code")), a);
}

#[test]
fn e24_the_table_drops_its_oldest_entries() {
    let mut tokens = FolderTokens::new();
    let first = tokens.token_for(Path::new("/f/0"));
    let second = tokens.token_for(Path::new("/f/1"));
    for index in 2..FOLDER_TOKENS_MAX {
        tokens.token_for(&PathBuf::from(format!("/f/{index}")));
    }
    assert_eq!(tokens.len(), FOLDER_TOKENS_MAX);
    assert!(tokens.folder_of(&first).is_some());
    tokens.token_for(Path::new("/f/one-more"));
    assert_eq!(tokens.len(), FOLDER_TOKENS_MAX);
    assert_eq!(tokens.folder_of(&first), None, "the oldest is gone");
    assert!(tokens.folder_of(&second).is_some());
}

#[test]
fn e24_the_list_holds_folders_only_sorted_with_their_marks() {
    let (_dir, top) = top();
    let code = top.join("Code");
    for folder in ["beta", "Alpha", "gamma/.git", ".hidden", "delta"] {
        std::fs::create_dir_all(code.join(folder)).expect("folder");
    }
    write(&code.join("a-file.txt"), "x");
    write(&code.join("delta/.git"), "gitdir: elsewhere\n");
    std::os::unix::fs::symlink(code.join("beta"), code.join("link-to-beta")).expect("link");

    let mut tokens = FolderTokens::new();
    let project = code.join("beta");
    let list = list_folder(&mut tokens, &code, &|folder| folder == project).expect("list");
    let names: Vec<&str> = list.entries.iter().map(|e| e.name.as_str()).collect();
    assert_eq!(
        names,
        ["Alpha", "beta", "delta", "gamma", "link-to-beta"],
        "no file, no dot name, sorted without case"
    );
    let entry = |name: &str| list.entries.iter().find(|e| e.name == name).expect(name);
    assert!(entry("gamma").is_git && entry("delta").is_git && !entry("Alpha").is_git);
    assert!(entry("beta").is_project && !entry("gamma").is_project);

    // The crumbs are names, and no field holds a path.
    let expected: Vec<String> = code
        .components()
        .filter_map(|c| match c {
            std::path::Component::Normal(name) => Some(name.to_string_lossy().to_string()),
            _ => None,
        })
        .collect();
    assert_eq!(list.crumbs, expected);
    let top_text = top.to_str().expect("utf-8");
    assert!(!format!("{list:?}").contains(top_text), "an absolute path is in the answer");

    // Each token leads to its folder, the parent too.
    assert_eq!(tokens.folder_of(&list.folder_token), Some(code.clone()));
    assert_eq!(tokens.folder_of(&list.parent_token), Some(top.clone()));
    assert_eq!(tokens.folder_of(&entry("gamma").folder_token), Some(code.join("gamma")));
    // A link is listed, and its token is the path of the link itself.
    assert_eq!(
        tokens.folder_of(&entry("link-to-beta").folder_token),
        Some(code.join("link-to-beta"))
    );

    let root = list_folder(&mut tokens, Path::new("/"), &|_| false).expect("the top of the disk");
    assert!(root.crumbs.is_empty() && root.parent_token.is_empty());
}

#[test]
fn e24_errors_and_the_cut_of_a_long_list() {
    let (_dir, top) = top();
    let mut tokens = FolderTokens::new();
    assert_eq!(
        list_folder(&mut tokens, &top.join("gone"), &|_| false).expect_err("gone").code,
        ErrorCode::NotFound
    );
    write(&top.join("file"), "x");
    assert_eq!(
        list_folder(&mut tokens, &top.join("file"), &|_| false).expect_err("a file").code,
        ErrorCode::NotFound
    );

    let many = top.join("many");
    for index in 0..FOLDER_LIST_MAX + 5 {
        std::fs::create_dir_all(many.join(format!("d{index:05}"))).expect("folder");
    }
    let list = list_folder(&mut tokens, &many, &|_| false).expect("a long list is cut, never an error");
    assert_eq!(list.entries.len(), FOLDER_LIST_MAX);
    assert_eq!(list.entries[0].name, "d00000");
}

#[test]
fn e24_a_folder_that_icloud_syncs_is_refused_with_the_setting() {
    let home = Path::new("/Users/someone");
    let ok = |folder: &str, documents: bool, desktop: bool| icloud_refusal(Path::new(folder), home, documents, desktop);
    assert_eq!(ok("/Users/someone/Code/alpha", true, true), None);
    assert_eq!(
        ok("/Users/someone/Documents/Code/alpha", false, true),
        None,
        "Documents is not synced"
    );
    assert_eq!(
        ok("/Users/someone/Documents-old/alpha", true, true),
        None,
        "another folder with a similar name"
    );
    assert_eq!(
        ok("/Users/other/Documents/alpha", true, true),
        None,
        "the home folder of another user"
    );
    let refused = ok("/Users/someone/Documents/Code/alpha", true, false).expect("Documents is synced");
    assert!(refused.contains("Desktop & Documents"), "{refused}");
    assert!(ok("/Users/someone/Documents", true, false).is_some(), "the folder itself");
    assert!(ok("/Users/someone/Desktop/alpha", false, true).is_some());
    assert_eq!(ok("/Users/someone/Desktop/alpha", true, false), None);
    assert!(
        ok("/Users/someone/Library/Mobile Documents/com~apple~CloudDocs/alpha", false, false).is_some(),
        "iCloud Drive itself, whatever the settings say"
    );
}
