//! Acceptance tests of card E42: the files of a workspace
//! (CONTRACTS-6.md sections 3.1 to 3.4), with the real `git`.
//!
//! Most tests call `files.rs` with a main clone and a worktree of it, as a
//! workspace is: `data` is a shared folder (a link to `<main>/data`),
//! `.context/` and `data` are in the exclude file, and `.env*` is the copy
//! list. The last tests go through a whole engine.

mod common;

use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::{Duration, SystemTime};

use bastion_core::EngineError;
use bastion_core::limits::{
    BINARY_SNIFF_BYTES, FILE_LIST_PAGE, FILE_LIST_PAGE_BYTES, FILE_READ_MAX_BYTES, FILE_WRITE_MAX_BYTES, WRITE_LEFTOVER_AGE,
};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::{ErrorCode, FileGitState, FileKind, WorkspaceState};
use bastion_store::ProjectRow;
use bastion_work::files::{check_path, create_exclusive, git_state, list_files, open_checked, read_file, resolve, revision, write_file};
use bastion_work::tools::Tools;
use common::engine_world::EngineWorld;
use common::{git, git_env, repo, write};
use prost::Message;

const EMPTY_REVISION: &str = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855";
const ABC_REVISION: &str = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad";

/// A main clone and a worktree of it on the branch `caracas`.
struct World {
    _dir: tempfile::TempDir,
    tools: Tools,
    top: PathBuf,
    main: PathBuf,
    /// The folder of the workspace.
    ws: PathBuf,
    tmp: PathBuf,
    project: ProjectRow,
}

fn project_row(main: &Path, kind: pb::ProjectKind) -> ProjectRow {
    ProjectRow {
        project_id: "22222222-2222-4222-8222-222222222222".into(),
        name: "app".into(),
        organization_id: "00000000-0000-4000-8000-000000000001".into(),
        kind,
        origin_url: String::new(),
        main_path: main.to_str().expect("utf-8").into(),
        settings: pb::ProjectSettings {
            base_branch: "main".into(),
            copy_list: vec![".env*".into()],
            shared_folders: vec!["data".into()],
            setup_command: String::new(),
            rebuildable: vec!["dist".into()],
        },
        branch_prefix: String::new(),
        created_ms: 1,
        chief: false,
    }
}

impl World {
    fn new() -> World {
        let dir = tempfile::tempdir().expect("temp dir");
        let top = std::fs::canonicalize(dir.path()).expect("resolve");
        let main = top.join("main");
        repo(&main);
        write(&main.join(".gitignore"), "*.log\n.env*\n");
        write(&main.join("src/a.txt"), "a1\n");
        write(&main.join("src/b.txt"), "b1\n");
        git(&main, &["add", "."]);
        git(&main, &["commit", "-q", "-m", "files"]);
        write(&main.join(".git/info/exclude"), "/data\n.context/\n");
        let ws = top.join("w");
        git(&main, &["worktree", "add", "-q", "-b", "caracas", ws.to_str().expect("utf-8")]);
        std::fs::create_dir_all(main.join("data")).expect("shared");
        std::os::unix::fs::symlink(main.join("data"), ws.join("data")).expect("link");
        write(&ws.join(".context/notes.md"), "notes\n");
        let tmp = top.join("tmp");
        std::fs::create_dir_all(&tmp).expect("tmp");
        World {
            tools: common::tools(&top, "exit 1"),
            project: project_row(&main, pb::ProjectKind::Git),
            _dir: dir,
            top,
            main,
            ws,
            tmp,
        }
    }

    async fn list(&self, after: &str) -> pb::FileList {
        let list = list_files(&self.tools, &self.ws, &self.project, &git_env(), &self.tmp, after)
            .await
            .expect("a list");
        assert_eq!(names_in(&self.tmp), [""; 0], "list_files left a file in tmp");
        list
    }

    /// Every page, one after the other.
    async fn list_all(&self) -> Vec<pb::FileEntry> {
        let mut all = Vec::new();
        let mut after = String::new();
        loop {
            let page = self.list(&after).await;
            assert!(!page.entries.is_empty() || !page.more, "an empty page with more");
            all.extend(page.entries.iter().cloned());
            if !page.more {
                return all;
            }
            after = page.entries.last().expect("an entry").path.clone();
        }
    }

    async fn read(&self, path: &str, offset: u64, max_bytes: u32) -> Result<pb::FileContent, EngineError> {
        let read = pb::ReadFile {
            workspace_id: "33333333-3333-4333-8333-333333333333".into(),
            path: path.into(),
            offset,
            max_bytes,
        };
        read_file(&self.ws, &self.project, &read).await
    }

    async fn write(&self, path: &str, base_revision: &str, data: &[u8], create: bool) -> Result<pb::FileContent, EngineError> {
        let write = pb::WriteFile {
            workspace_id: "33333333-3333-4333-8333-333333333333".into(),
            path: path.into(),
            base_revision: base_revision.into(),
            data: data.to_vec(),
            create,
        };
        write_file(&self.ws, &self.project, &write).await
    }

    fn resolve(&self, path: &str) -> Result<PathBuf, EngineError> {
        resolve(&self.ws, &self.project, path)
    }

    fn size(&self, path: &str) -> u64 {
        std::fs::symlink_metadata(self.ws.join(path)).expect("metadata").len()
    }
}

fn entry(path: &str, kind: FileKind, state: FileGitState, bytes: u64) -> pb::FileEntry {
    pb::FileEntry {
        path: path.into(),
        kind: kind as i32,
        git: state as i32,
        bytes,
    }
}

fn file(path: &str, state: FileGitState, bytes: u64) -> pb::FileEntry {
    entry(path, FileKind::File, state, bytes)
}

/// The names in a folder, sorted.
fn names_in(folder: &Path) -> Vec<String> {
    let mut names: Vec<String> = std::fs::read_dir(folder)
        .expect("read the folder")
        .map(|entry| entry.expect("entry").file_name().to_string_lossy().into_owned())
        .collect();
    names.sort();
    names
}

fn mode_of(path: &Path) -> u32 {
    std::fs::symlink_metadata(path).expect("metadata").permissions().mode() & 0o7777
}

fn set_mode(path: &Path, mode: u32) {
    std::fs::set_permissions(path, std::fs::Permissions::from_mode(mode)).expect("mode");
}

fn link(target: impl AsRef<Path>, at: &Path) {
    std::os::unix::fs::symlink(target, at).expect("link");
}

fn code_of<T: std::fmt::Debug>(result: Result<T, EngineError>) -> ErrorCode {
    result.expect_err("an error").code
}

// ------------------------------------------------------------ 3.1 the path

/// The lead's `check_path`: it passes before the card is built.
#[test]
fn p60_check_path_refuses_every_path_that_3_1_names() {
    let refused = [
        "",
        "/",
        "/etc/hosts",
        "/a",
        "a//b",
        "a/",
        "a/b/",
        ".",
        "..",
        "./a",
        "a/.",
        "a/..",
        "a/../b",
        "../a",
        "a\0b",
        "a\nb",
        "a\tb",
        "a/\u{1b}[0m",
        "a\u{7f}",
        "a\u{85}b",
        ".git",
        ".git/config",
        ".GIT",
        ".GIT/config",
        ".Git/hooks/pre-push",
        "a/.git",
        "a/.gIt/b",
    ];
    for path in refused {
        let error = check_path(path).expect_err(path);
        assert_eq!(error.code, ErrorCode::InvalidArgument, "{path:?}");
    }
    let fine = [
        "a",
        "a/b.txt",
        ".gitignore",
        ".github/workflows/ci.yml",
        "a.git",
        ".gitx",
        "x.git/y",
        "..a",
        "a..",
        "...",
        "a b/c d.txt",
        "caf\u{e9}/\u{fc}.txt",
        "a\\b",
        "-n",
        ".env",
        ".context/notes.md",
    ];
    for path in fine {
        assert!(check_path(path).is_ok(), "{path:?}");
    }
}

#[test]
fn e42_resolve_gives_the_real_place_of_a_path_also_of_one_that_is_missing() {
    let w = World::new();
    assert_eq!(w.resolve("src/a.txt").expect("a file"), w.ws.join("src/a.txt"));
    assert_eq!(w.resolve("src").expect("a folder"), w.ws.join("src"));
    // Nothing there: the place that it would have.
    assert_eq!(w.resolve("new/deep/file.txt").expect("missing"), w.ws.join("new/deep/file.txt"));
    assert_eq!(w.resolve("src/none.txt").expect("missing"), w.ws.join("src/none.txt"));
    // A part that is a file: nothing is below it.
    assert_eq!(w.resolve("README.md/x").expect("below a file"), w.ws.join("README.md/x"));
    // The text rule comes first.
    assert_eq!(code_of(w.resolve(".GIT/config")), ErrorCode::InvalidArgument);
    assert_eq!(code_of(w.resolve("src/../README.md")), ErrorCode::InvalidArgument);
    assert_eq!(code_of(w.resolve("")), ErrorCode::InvalidArgument);
}

#[test]
fn e42_resolve_takes_a_folder_of_the_workspace_that_is_given_through_a_link() {
    let w = World::new();
    // The folder of the workspace itself is behind a link (`/tmp` on a Mac).
    let alias = w.top.join("alias");
    link(&w.ws, &alias);
    assert_eq!(
        resolve(&alias, &w.project, "src/a.txt").expect("through the alias"),
        w.ws.join("src/a.txt")
    );
}

#[test]
fn e42_a_link_inside_the_workspace_is_followed() {
    let w = World::new();
    link("src/a.txt", &w.ws.join("to-file"));
    link(w.ws.join("src"), &w.ws.join("to-folder"));
    link("to-folder", &w.ws.join("twice"));
    assert_eq!(w.resolve("to-file").expect("a link to a file"), w.ws.join("src/a.txt"));
    assert_eq!(
        w.resolve("to-folder/b.txt").expect("a link as a middle part"),
        w.ws.join("src/b.txt")
    );
    assert_eq!(w.resolve("twice/a.txt").expect("a link to a link"), w.ws.join("src/a.txt"));
    // A file that is missing behind a link to a folder.
    assert_eq!(w.resolve("to-folder/new.txt").expect("a new file"), w.ws.join("src/new.txt"));
}

#[test]
fn e42_a_link_out_of_the_workspace_is_not_found() {
    let w = World::new();
    write(&w.top.join("outside/secret.txt"), "secret\n");
    write(&w.main.join("main-only.txt"), "main\n");
    link(w.top.join("outside/secret.txt"), &w.ws.join("abs-file"));
    link("../outside/secret.txt", &w.ws.join("rel-file"));
    link(w.top.join("outside"), &w.ws.join("abs-folder"));
    link("/etc/hosts", &w.ws.join("hosts"));
    link(w.main.join("main-only.txt"), &w.ws.join("into-main"));
    link("nothing-here", &w.ws.join("dangling"));
    link("loop-b", &w.ws.join("loop-a"));
    link("loop-a", &w.ws.join("loop-b"));
    // A link in a folder, to the parent of the workspace.
    link("../..", &w.ws.join("src/up"));
    for path in [
        "abs-file",
        "rel-file",
        "abs-folder/secret.txt",
        "abs-folder",
        "abs-folder/new.txt",
        "hosts",
        "into-main",
        "dangling",
        "dangling/x",
        "loop-a",
        "src/up/outside/secret.txt",
    ] {
        let error = w.resolve(path).expect_err(path);
        assert_eq!(error.code, ErrorCode::NotFound, "{path}");
        let top = w.top.to_str().expect("utf-8");
        assert!(
            !error.message.contains(top) && !error.message.contains("/etc"),
            "a path of the host is in the message: {}",
            error.message
        );
    }
}

#[test]
fn e42_a_link_into_a_git_folder_is_not_found() {
    let w = World::new();
    // In a worktree `.git` is a file. A link to it, and to the git folder of main.
    link(".git", &w.ws.join("dot-git"));
    link(w.main.join(".git/config"), &w.ws.join("config"));
    assert_eq!(code_of(w.resolve("dot-git")), ErrorCode::NotFound);
    assert_eq!(code_of(w.resolve("config")), ErrorCode::NotFound);

    // A plain folder that holds a repository: the target is inside the
    // workspace, and below `.git`.
    let folder = w.top.join("plain");
    repo(&folder);
    link(".git/config", &folder.join("cfg"));
    link(folder.join(".git"), &folder.join("g"));
    let project = project_row(&folder, pb::ProjectKind::Folder);
    assert_eq!(code_of(resolve(&folder, &project, "cfg")), ErrorCode::NotFound);
    assert_eq!(code_of(resolve(&folder, &project, "g/config")), ErrorCode::NotFound);
    assert_eq!(resolve(&folder, &project, "README.md").expect("a file"), folder.join("README.md"));
}

#[test]
fn e42_the_link_of_a_shared_folder_is_followed_into_the_main_folder() {
    let w = World::new();
    write(&w.main.join("data/set.csv"), "1,2\n");
    write(&w.main.join("data/deep/more.csv"), "3\n");
    write(&w.top.join("outside/secret.txt"), "secret\n");
    assert_eq!(w.resolve("data/set.csv").expect("a shared file"), w.main.join("data/set.csv"));
    assert_eq!(w.resolve("data/deep/more.csv").expect("deeper"), w.main.join("data/deep/more.csv"));
    assert_eq!(w.resolve("data/new.csv").expect("a new one"), w.main.join("data/new.csv"));
    // A link of the workspace straight to a shared file.
    link(w.main.join("data/set.csv"), &w.ws.join("set"));
    assert_eq!(w.resolve("set").expect("a link to a shared file"), w.main.join("data/set.csv"));
    // A link inside the shared folder: to its own files yes, out of it no.
    link("set.csv", &w.main.join("data/same"));
    link(w.top.join("outside/secret.txt"), &w.main.join("data/out"));
    link("../main-only.txt", &w.main.join("data/up"));
    write(&w.main.join("main-only.txt"), "main\n");
    assert_eq!(w.resolve("data/same").expect("inside"), w.main.join("data/set.csv"));
    assert_eq!(code_of(w.resolve("data/out")), ErrorCode::NotFound);
    assert_eq!(code_of(w.resolve("data/up")), ErrorCode::NotFound);

    // A folder of main that is not a shared folder of the project.
    std::fs::create_dir_all(w.main.join("other")).expect("folder");
    write(&w.main.join("other/x.txt"), "x\n");
    link(w.main.join("other"), &w.ws.join("other"));
    assert_eq!(code_of(w.resolve("other/x.txt")), ErrorCode::NotFound);
}

#[test]
fn e42_the_revision_is_the_sha_256_in_lower_case_hex() {
    assert_eq!(revision(b""), EMPTY_REVISION);
    assert_eq!(revision(b"abc"), ABC_REVISION);
    // No change of line ends: the bytes of the disk.
    assert_ne!(revision(b"a\r\n"), revision(b"a\n"));
    let big = vec![0u8; 100_000];
    assert_eq!(revision(&big).len(), 64);
    assert!(revision(&big).chars().all(|c| c.is_ascii_digit() || ('a'..='f').contains(&c)));
}

// ------------------------------------------------------- 3.2 list_files

#[test]
fn e42_the_state_of_the_two_letters_of_git_status() {
    use FileGitState::*;
    let table = [
        ("??", Untracked),
        ("UU", Conflict),
        ("AU", Conflict),
        ("UD", Conflict),
        ("DU", Conflict),
        ("AA", Conflict),
        ("DD", Conflict),
        (".D", Deleted),
        ("MD", Deleted),
        ("AD", Deleted),
        (".M", Modified),
        ("MM", Modified),
        ("AM", Modified),
        (".T", Modified),
        ("RM", Modified),
        (".A", Added),
        ("A.", Added),
        ("D.", Deleted),
        ("M.", Modified),
        ("T.", Modified),
        ("R.", Renamed),
        ("C.", Renamed),
        ("..", Clean),
        ("", Clean),
        ("M", Clean),
        ("!!", Clean),
    ];
    for (xy, state) in table {
        assert_eq!(git_state(xy), state, "{xy:?}");
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e42_the_list_has_every_path_once_with_its_state_in_byte_order() {
    let w = World::new();
    write(&w.ws.join("src/a.txt"), "a2 is longer\n");
    std::fs::remove_file(w.ws.join("src/b.txt")).expect("delete");
    git(&w.ws, &["rm", "-q", "README.md"]);
    write(&w.ws.join("staged.txt"), "staged\n");
    git(&w.ws, &["add", "staged.txt"]);
    write(&w.ws.join("both.txt"), "one\n");
    git(&w.ws, &["add", "both.txt"]);
    write(&w.ws.join("both.txt"), "one and two\n");
    write(&w.ws.join("new/untracked.txt"), "new\n");
    write(&w.ws.join("intent.txt"), "later\n");
    git(&w.ws, &["add", "-N", "intent.txt"]);
    link("src/a.txt", &w.ws.join("ln"));
    git(&w.ws, &["add", "ln"]);
    write(&w.ws.join("Upper.txt"), "U\n");
    write(&w.ws.join("a b/c d.txt"), "spaces\n");
    git(&w.ws, &["add", "a b/c d.txt"]);
    write(&w.ws.join("a b/c d.txt"), "spaces, changed\n");
    // A link that git does not track, to a file outside: it is not followed.
    write(&w.top.join("outside/secret.txt"), "a secret that is long\n");
    link(w.top.join("outside/secret.txt"), &w.ws.join("ln2"));
    write(&w.ws.join("build.log"), "ignored\n");
    Command::new("mkfifo").arg(w.ws.join("pipe")).status().expect("mkfifo");

    let list = w.list("").await;
    use FileGitState::*;
    assert_eq!(
        list.entries,
        [
            file(".context/notes.md", Ignored, 6),
            file(".gitignore", Clean, 12),
            file("README.md", Deleted, 0),
            file("Upper.txt", Untracked, 2),
            file("a b/c d.txt", Modified, 16),
            file("both.txt", Modified, 12),
            file("intent.txt", Added, 6),
            entry("ln", FileKind::Link, Added, 0),
            entry("ln2", FileKind::Link, Untracked, 0),
            file("new/untracked.txt", Untracked, 4),
            file("src/a.txt", Modified, 13),
            file("src/b.txt", Deleted, 0),
            file("staged.txt", Added, 7),
        ],
        "the ignored file and the pipe are not listed; an upper case letter is before a lower case one"
    );
    assert!(!list.more);
    assert!(!list.cut);
    assert_eq!(list.skipped_names, 0);

    // `after` is the last path of the page before.
    let rest = w.list("new/untracked.txt").await;
    let paths: Vec<&str> = rest.entries.iter().map(|e| e.path.as_str()).collect();
    assert_eq!(paths, ["src/a.txt", "src/b.txt", "staged.txt"]);
    // A path that is not in the list works too, and one after the end.
    let rest = w.list("src/a.txt.bak").await;
    assert_eq!(rest.entries.first().map(|e| e.path.as_str()), Some("src/b.txt"));
    let none = w.list("zzz").await;
    assert!(none.entries.is_empty() && !none.more);
}

#[tokio::test(flavor = "multi_thread")]
async fn e42_a_path_in_conflict_is_one_entry() {
    let w = World::new();
    git(&w.ws, &["checkout", "-q", "-b", "other"]);
    write(&w.ws.join("src/a.txt"), "theirs\n");
    git(&w.ws, &["commit", "-q", "-am", "theirs"]);
    git(&w.ws, &["checkout", "-q", "caracas"]);
    write(&w.ws.join("src/a.txt"), "ours\n");
    git(&w.ws, &["commit", "-q", "-am", "ours"]);
    let merged = Command::new("git")
        .args(["merge", "other"])
        .current_dir(&w.ws)
        .envs(git_env())
        .output()
        .expect("git runs");
    assert!(!merged.status.success(), "the merge has a conflict");
    assert_eq!(git(&w.ws, &["ls-files", "-s", "src/a.txt"]).lines().count(), 3);

    let list = w.list("").await;
    let found: Vec<&pb::FileEntry> = list.entries.iter().filter(|e| e.path == "src/a.txt").collect();
    assert_eq!(found, [&file("src/a.txt", FileGitState::Conflict, w.size("src/a.txt"))]);
}

#[tokio::test(flavor = "multi_thread")]
async fn e42_a_repository_inside_is_one_entry_of_the_kind_submodule() {
    let w = World::new();
    // Not tracked, with a commit and with none.
    repo(&w.ws.join("nested"));
    write(&w.ws.join("nested/inner.txt"), "inner\n");
    std::fs::create_dir_all(w.ws.join("empty-repo")).expect("folder");
    git(&w.ws.join("empty-repo"), &["init", "-q"]);
    // Tracked, as a submodule entry of the index.
    repo(&w.ws.join("sub"));
    let added = Command::new("git")
        .args(["add", "sub"])
        .current_dir(&w.ws)
        .envs(git_env())
        .output()
        .expect("git runs");
    assert!(added.status.success());
    assert!(git(&w.ws, &["ls-files", "-s", "sub"]).starts_with("160000 "));

    let list = w.list("").await;
    let of = |path: &str| list.entries.iter().find(|e| e.path == path).cloned();
    assert_eq!(of("nested"), Some(entry("nested", FileKind::Submodule, FileGitState::Untracked, 0)));
    assert_eq!(
        of("empty-repo"),
        Some(entry("empty-repo", FileKind::Submodule, FileGitState::Untracked, 0))
    );
    assert_eq!(of("sub"), Some(entry("sub", FileKind::Submodule, FileGitState::Added, 0)));
    assert!(
        list.entries
            .iter()
            .all(|e| !e.path.ends_with('/') && !e.path.starts_with("nested/")),
        "{:?}",
        list.entries
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn e42_a_name_that_is_not_utf8_is_counted_and_not_listed() {
    let w = World::new();
    // Not every disk takes such a name, and the index does: a tracked path
    // with no file.
    let blob = git(&w.ws, &["rev-parse", "HEAD:src/a.txt"]);
    let mut cacheinfo = format!("100644,{},", blob.trim()).into_bytes();
    cacheinfo.extend_from_slice(b"caf\xe9.txt");
    let added = Command::new("git")
        .args(["update-index", "--add", "--cacheinfo"])
        .arg(std::ffi::OsStr::from_bytes(&cacheinfo))
        .current_dir(&w.ws)
        .envs(git_env())
        .output()
        .expect("git runs");
    assert!(added.status.success(), "{}", String::from_utf8_lossy(&added.stderr));

    let list = w.list("").await;
    assert_eq!(list.skipped_names, 1, "counted once, though both sources name it");
    assert!(list.entries.iter().all(|e| !e.path.starts_with("caf")), "{:?}", list.entries);
    assert!(list.entries.iter().any(|e| e.path == "src/a.txt"));
    // The count is of the whole tree, on every page.
    assert_eq!(w.list("src/a.txt").await.skipped_names, 1);
}

#[tokio::test(flavor = "multi_thread")]
async fn e42_the_roots_are_listed_though_git_ignores_them() {
    let w = World::new();
    write(&w.ws.join(".context/attachments/u1/shot.png"), "png!");
    write(&w.main.join("data/set.csv"), "1,2\n");
    write(&w.main.join("data/deep/more.csv"), "3\n");
    write(&w.ws.join(".env"), "SECRET=1\n");
    write(&w.ws.join(".env.local"), "LOCAL=22\n");
    write(&w.ws.join("src/.env.test"), "T=1\n");
    write(&w.ws.join("build.log"), "ignored and no root\n");
    // Links inside a root are not followed and not listed.
    write(&w.top.join("outside/secret.txt"), "secret\n");
    // A link with a name of the copy list is no file of the copy list.
    link(w.top.join("outside/secret.txt"), &w.ws.join(".env.link"));
    link(w.top.join("outside"), &w.ws.join(".context/out"));
    link(w.top.join("outside/secret.txt"), &w.main.join("data/out.txt"));

    let list = w.list("").await;
    use FileGitState::*;
    let ignored: Vec<pb::FileEntry> = list.entries.iter().filter(|e| e.git == Ignored as i32).cloned().collect();
    assert_eq!(
        ignored,
        [
            file(".context/attachments/u1/shot.png", Ignored, 4),
            file(".context/notes.md", Ignored, 6),
            file(".env", Ignored, 9),
            file(".env.local", Ignored, 9),
            file("data/deep/more.csv", Ignored, 2),
            file("data/set.csv", Ignored, 4),
            file("src/.env.test", Ignored, 4),
        ]
    );
    let paths: Vec<&str> = list.entries.iter().map(|e| e.path.as_str()).collect();
    let mut sorted = paths.clone();
    sorted.sort_by(|a, b| a.as_bytes().cmp(b.as_bytes()));
    assert_eq!(paths, sorted, "the roots are in the one order of the list");
    assert!(!paths.contains(&"build.log"));
    assert!(!paths.contains(&"data"), "the link of the shared folder is no entry");
    assert!(!list.cut);
}

#[tokio::test(flavor = "multi_thread")]
async fn e42_a_root_that_git_does_not_ignore_keeps_the_state_of_git() {
    let w = World::new();
    // This project forgot the exclude file, and it tracks a file of its copy list.
    write(&w.main.join(".git/info/exclude"), "");
    write(&w.ws.join(".env.example"), "A=\n");
    git(&w.ws, &["add", "-f", ".env.example"]);

    let list = w.list("").await;
    let of = |path: &str| list.entries.iter().find(|e| e.path == path).cloned();
    assert_eq!(of(".context/notes.md"), Some(file(".context/notes.md", FileGitState::Untracked, 6)));
    assert_eq!(of(".env.example"), Some(file(".env.example", FileGitState::Added, 3)));
    assert_eq!(list.entries.iter().filter(|e| e.path == ".context/notes.md").count(), 1);
}

#[tokio::test(flavor = "multi_thread")]
async fn e42_a_page_has_at_most_file_list_page_entries() {
    let w = World::new();
    let count = FILE_LIST_PAGE + 10;
    std::fs::create_dir_all(w.ws.join("many")).expect("folder");
    for i in 0..count {
        std::fs::write(w.ws.join(format!("many/f{i:05}")), b"x").expect("write");
    }
    let first = w.list("").await;
    assert_eq!(first.entries.len(), FILE_LIST_PAGE);
    assert!(first.more);
    let all = w.list_all().await;
    // 4 tracked files, the note, and the many.
    assert_eq!(all.len(), count + 5);
    let paths: Vec<&str> = all.iter().map(|e| e.path.as_str()).collect();
    let mut sorted = paths.clone();
    sorted.sort_by(|a, b| a.as_bytes().cmp(b.as_bytes()));
    sorted.dedup();
    assert_eq!(paths, sorted, "the pages follow each other with no path twice and none lost");
    assert_eq!(all.iter().filter(|e| e.path.starts_with("many/")).count(), count);
}

#[tokio::test(flavor = "multi_thread")]
async fn e42_a_page_stays_inside_the_byte_budget() {
    let w = World::new();
    let count = 4_200;
    std::fs::create_dir_all(w.ws.join("long")).expect("folder");
    for i in 0..count {
        std::fs::write(w.ws.join(format!("long/{i:0>200}")), b"x").expect("write");
    }
    let first = w.list("").await;
    let bytes: usize = first.entries.iter().map(Message::encoded_len).sum();
    assert!(first.more);
    assert!(first.entries.len() < FILE_LIST_PAGE, "the bytes end the page, not the count");
    assert!(bytes <= FILE_LIST_PAGE_BYTES, "{bytes}");
    let next = w.list(&first.entries.last().expect("an entry").path).await;
    let one_more = bytes + next.entries.first().expect("a next entry").encoded_len();
    assert!(one_more > FILE_LIST_PAGE_BYTES, "the page is as full as the budget allows");
    assert_eq!(w.list_all().await.len(), count + 5);
}

#[tokio::test(flavor = "multi_thread")]
async fn e42_a_git_that_fails_is_a_fixed_text_and_leaves_nothing() {
    let mut w = World::new();
    let script = w.top.join("bad-git");
    std::fs::write(
        &script,
        format!("#!/bin/sh\necho 'fatal: {}/secret' >&2\nexit 128\n", w.top.display()),
    )
    .expect("script");
    set_mode(&script, 0o755);
    w.tools.git = script;
    let error = list_files(&w.tools, &w.ws, &w.project, &git_env(), &w.tmp, "")
        .await
        .expect_err("git failed");
    assert_eq!(error.code, ErrorCode::ToolFailed);
    assert_eq!(error.message, "git could not list the files");
    assert_eq!(names_in(&w.tmp), [""; 0]);
}

#[tokio::test(flavor = "multi_thread")]
async fn e42_a_plain_folder_lists_its_files_with_no_git() {
    let mut w = World::new();
    let folder = w.top.join("notes");
    write(&folder.join("b.md"), "bb\n");
    write(&folder.join("a/one.md"), "1\n");
    write(&folder.join("a/Two.md"), "22\n");
    write(&folder.join(".git/config"), "[core]\n");
    // On a disk that tells the two apart, this is a folder of its own.
    write(&folder.join("a/.GIT/x"), "x\n");
    // A leftover of a write: no exclude file hides it in a plain folder.
    write(&folder.join("a/.bastion-write-left"), "half");
    write(&folder.join("node_modules/pkg/index.js"), "js\n");
    write(&folder.join("a/target/debug/out"), "out\n");
    write(&folder.join("a/dist/app.js"), "built\n");
    write(&folder.join(".env"), "S=1\n");
    write(&w.top.join("outside/secret.txt"), "secret\n");
    link(w.top.join("outside"), &folder.join("out"));
    link("b.md", &folder.join("b-link"));
    Command::new("mkfifo").arg(folder.join("pipe")).status().expect("mkfifo");
    let project = project_row(&folder, pb::ProjectKind::Folder);
    // No git runs: the program is not even there.
    w.tools.git = PathBuf::from("/no/such/git");

    let list = list_files(&w.tools, &folder, &project, &git_env(), &w.tmp, "")
        .await
        .expect("a list");
    use FileGitState::Clean;
    assert_eq!(
        list.entries,
        [
            file(".env", Clean, 4),
            file("a/Two.md", Clean, 3),
            file("a/one.md", Clean, 2),
            file("b.md", Clean, 3),
        ],
        "no .git, no rebuild folder at any depth, no rebuildable folder of the project, no link, no pipe"
    );
    assert!(!list.more && !list.cut);
    let rest = list_files(&w.tools, &folder, &project, &git_env(), &w.tmp, "a/Two.md")
        .await
        .expect("a list");
    let paths: Vec<&str> = rest.entries.iter().map(|e| e.path.as_str()).collect();
    assert_eq!(paths, ["a/one.md", "b.md"]);
}

// --------------------------------------------------------- 3.3 read_file

#[tokio::test(flavor = "multi_thread")]
async fn e42_read_gives_the_bytes_the_revision_and_the_mode() {
    let w = World::new();
    write(&w.ws.join("abc.txt"), "abc");
    set_mode(&w.ws.join("abc.txt"), 0o644);
    let read = w.read("abc.txt", 0, 1_000).await.expect("read");
    assert_eq!(
        read,
        pb::FileContent {
            path: "abc.txt".into(),
            revision: ABC_REVISION.into(),
            bytes: 3,
            offset: 0,
            data: b"abc".to_vec(),
            binary: false,
            mode: 0o644,
            text: true,
            written: false,
        }
    );
    // A part of it: the revision is of the whole file.
    let part = w.read("abc.txt", 1, 1).await.expect("read");
    assert_eq!((part.data.as_slice(), part.offset, part.bytes), (&b"b"[..], 1, 3));
    assert_eq!(part.revision, ABC_REVISION);
    // The cheap look: no data.
    let look = w.read("abc.txt", 0, 0).await.expect("read");
    assert!(look.data.is_empty());
    assert_eq!((look.revision.as_str(), look.bytes, look.text), (ABC_REVISION, 3, true));
    // An offset at the end and after it.
    assert!(w.read("abc.txt", 3, 10).await.expect("read").data.is_empty());
    let after = w.read("abc.txt", 99, 10).await.expect("read");
    assert!(after.data.is_empty());
    assert_eq!((after.offset, after.revision.as_str()), (99, ABC_REVISION));

    // An empty file is text. A script keeps its mode.
    write(&w.ws.join("empty"), "");
    let empty = w.read("empty", 0, 10).await.expect("read");
    assert_eq!(
        (empty.revision.as_str(), empty.bytes, empty.text, empty.binary),
        (EMPTY_REVISION, 0, true, false)
    );
    write(&w.ws.join("run.sh"), "#!/bin/sh\n");
    set_mode(&w.ws.join("run.sh"), 0o755);
    assert_eq!(w.read("run.sh", 0, 10).await.expect("read").mode, 0o755);
}

#[tokio::test(flavor = "multi_thread")]
async fn e42_read_says_binary_by_a_nul_in_the_first_bytes_and_text_by_utf8() {
    let w = World::new();
    let mut early = vec![b'a'; BINARY_SNIFF_BYTES + 100];
    early[BINARY_SNIFF_BYTES - 1] = 0;
    std::fs::write(w.ws.join("early.bin"), &early).expect("write");
    let mut late = vec![b'a'; BINARY_SNIFF_BYTES + 100];
    late[BINARY_SNIFF_BYTES] = 0;
    std::fs::write(w.ws.join("late.bin"), &late).expect("write");
    std::fs::write(w.ws.join("latin1.txt"), b"caf\xe9\n").expect("write");
    std::fs::write(w.ws.join("utf8.txt"), "caf\u{e9}\n").expect("write");

    let early = w.read("early.bin", 0, 0).await.expect("read");
    assert!(early.binary, "a NUL in the last of the first bytes");
    let late = w.read("late.bin", 0, 0).await.expect("read");
    assert!(!late.binary, "a NUL just after the first bytes");
    let latin1 = w.read("latin1.txt", 0, 100).await.expect("read");
    assert_eq!((latin1.text, latin1.binary), (false, false));
    assert_eq!(latin1.data, b"caf\xe9\n", "the bytes of the disk");
    assert_eq!(latin1.revision, revision(b"caf\xe9\n"));
    let utf8 = w.read("utf8.txt", 0, 100).await.expect("read");
    assert_eq!((utf8.text, utf8.binary), (true, false));
}

#[tokio::test(flavor = "multi_thread")]
async fn e42_a_file_above_the_read_limit_has_no_revision() {
    let w = World::new();
    let max = FILE_READ_MAX_BYTES as usize;
    let content: Vec<u8> = (0..max + 10).map(|i| b'a' + (i % 23) as u8).collect();
    std::fs::write(w.ws.join("at-limit.txt"), &content[..max]).expect("write");
    std::fs::write(w.ws.join("big.txt"), &content).expect("write");

    let at_limit = w.read("at-limit.txt", 0, u32::MAX).await.expect("read");
    assert_eq!(at_limit.revision, revision(&content[..max]));
    assert!(at_limit.text);
    assert_eq!(at_limit.data.len(), max);

    let big = w.read("big.txt", 0, u32::MAX).await.expect("read");
    assert_eq!(big.revision, "", "no revision: the file opens read-only");
    assert!(!big.text);
    assert!(!big.binary);
    assert_eq!(big.bytes, (max + 10) as u64);
    assert_eq!(big.data, &content[..max], "at most FILE_READ_MAX_BYTES of data");
    // The end of it, by the offset.
    let end = w.read("big.txt", max as u64, 100).await.expect("read");
    assert_eq!(end.data, &content[max..]);
    assert_eq!(end.offset, max as u64);
    let middle = w.read("big.txt", 5, 7).await.expect("read");
    assert_eq!(middle.data, &content[5..12]);
    // After its end: no data, no error. A NUL at its start: binary.
    assert!(w.read("big.txt", u64::MAX, 10).await.expect("read").data.is_empty());
    let mut zeros = content.clone();
    zeros[3] = 0;
    std::fs::write(w.ws.join("big.bin"), &zeros).expect("write");
    let big = w.read("big.bin", 0, 0).await.expect("read");
    assert_eq!((big.binary, big.revision.as_str()), (true, ""));
}

#[tokio::test(flavor = "multi_thread")]
async fn e42_read_refuses_what_is_not_a_plain_file() {
    let w = World::new();
    Command::new("mkfifo").arg(w.ws.join("pipe")).status().expect("mkfifo");
    write(&w.top.join("outside/secret.txt"), "secret\n");
    link(w.top.join("outside/secret.txt"), &w.ws.join("out"));
    assert_eq!(code_of(w.read("src", 0, 10).await), ErrorCode::FailedPrecondition);
    // An open of a pipe would wait for ever.
    let pipe = tokio::time::timeout(Duration::from_secs(20), w.read("pipe", 0, 10))
        .await
        .expect("the read of a pipe returns");
    assert_eq!(code_of(pipe), ErrorCode::FailedPrecondition);
    assert_eq!(code_of(w.read("none.txt", 0, 10).await), ErrorCode::NotFound);
    assert_eq!(code_of(w.read("README.md/x", 0, 10).await), ErrorCode::NotFound);
    assert_eq!(code_of(w.read("out", 0, 10).await), ErrorCode::NotFound);
    assert_eq!(code_of(w.read(".git", 0, 10).await), ErrorCode::InvalidArgument);
    assert_eq!(code_of(w.read("../main/README.md", 0, 10).await), ErrorCode::InvalidArgument);
    assert_eq!(code_of(w.read("/etc/hosts", 0, 10).await), ErrorCode::InvalidArgument);
}

#[tokio::test(flavor = "multi_thread")]
async fn e42_read_follows_the_allowed_links() {
    let w = World::new();
    write(&w.main.join("data/set.csv"), "1,2\n");
    link("src/a.txt", &w.ws.join("ln"));
    let shared = w.read("data/set.csv", 0, 100).await.expect("a shared file");
    assert_eq!((shared.data.as_slice(), shared.path.as_str()), (&b"1,2\n"[..], "data/set.csv"));
    let linked = w.read("ln", 0, 100).await.expect("a link inside");
    assert_eq!((linked.data.as_slice(), linked.path.as_str()), (&b"a1\n"[..], "ln"));
    let context = w.read(".context/notes.md", 0, 100).await.expect("a note");
    assert_eq!(context.data, b"notes\n");
}

// -------------------------------------------------------- 3.4 write_file

#[tokio::test(flavor = "multi_thread")]
async fn e42_a_write_with_the_revision_that_was_read_replaces_the_file() {
    let w = World::new();
    let target = w.ws.join("src/a.txt");
    set_mode(&target, 0o755);
    let read = w.read("src/a.txt", 0, 100).await.expect("read");
    let written = w.write("src/a.txt", &read.revision, b"new text\n", false).await.expect("write");
    assert_eq!(
        written,
        pb::FileContent {
            path: "src/a.txt".into(),
            revision: revision(b"new text\n"),
            bytes: 9,
            offset: 0,
            data: Vec::new(),
            binary: false,
            mode: 0o755,
            text: true,
            written: true,
        }
    );
    assert_eq!(std::fs::read(&target).expect("read"), b"new text\n");
    assert_eq!(mode_of(&target), 0o755, "the mode of the old file");
    assert_eq!(names_in(&w.ws.join("src")), ["a.txt", "b.txt"], "no temporary file stays");

    // The next write goes on from the new revision. No bytes is a write too.
    let emptied = w.write("src/a.txt", &written.revision, b"", false).await.expect("write");
    assert_eq!(
        (emptied.written, emptied.revision.as_str(), emptied.bytes),
        (true, EMPTY_REVISION, 0)
    );
    assert_eq!(std::fs::read(&target).expect("read"), b"");
    // Bytes that are no text.
    let binary = w.write("src/a.txt", EMPTY_REVISION, b"\0\xff", false).await.expect("write");
    assert_eq!((binary.written, binary.binary, binary.text), (true, true, false));
}

#[tokio::test(flavor = "multi_thread")]
async fn e42_a_write_with_an_old_revision_writes_nothing_and_says_the_revision_of_now() {
    let w = World::new();
    let target = w.ws.join("src/a.txt");
    // Git made the file with the umask of the one who runs the tests.
    set_mode(&target, 0o644);
    let read = w.read("src/a.txt", 0, 100).await.expect("read");
    // An agent writes the file in between.
    std::fs::write(&target, "the agent was here\n").expect("write");
    let answer = w.write("src/a.txt", &read.revision, b"mine\n", false).await.expect("an answer");
    assert_eq!(
        answer,
        pb::FileContent {
            path: "src/a.txt".into(),
            revision: revision(b"the agent was here\n"),
            bytes: 19,
            offset: 0,
            data: Vec::new(),
            binary: false,
            mode: 0o644,
            text: true,
            written: false,
        }
    );
    assert_eq!(std::fs::read(&target).expect("read"), b"the agent was here\n");
    assert_eq!(names_in(&w.ws.join("src")), ["a.txt", "b.txt"]);
    // "Keep mine": the same bytes with the new revision.
    let kept = w.write("src/a.txt", &answer.revision, b"mine\n", false).await.expect("write");
    assert!(kept.written);
    assert_eq!(std::fs::read(&target).expect("read"), b"mine\n");
}

#[tokio::test(flavor = "multi_thread")]
async fn e42_write_refuses_what_3_4_names_and_writes_nothing() {
    let w = World::new();
    let a = revision(b"a1\n");
    assert_eq!(code_of(w.write("src/a.txt", "", b"x", false).await), ErrorCode::InvalidArgument);
    let too_much = vec![b'x'; FILE_WRITE_MAX_BYTES + 1];
    assert_eq!(
        code_of(w.write("src/a.txt", &a, &too_much, false).await),
        ErrorCode::InvalidArgument
    );
    assert_eq!(
        code_of(w.write("big-new.txt", "", &too_much, true).await),
        ErrorCode::InvalidArgument
    );
    assert_eq!(code_of(w.write(".git", &a, b"x", false).await), ErrorCode::InvalidArgument);
    assert_eq!(code_of(w.write("a/../b", "", b"x", true).await), ErrorCode::InvalidArgument);
    assert_eq!(code_of(w.write("src/none.txt", &a, b"x", false).await), ErrorCode::NotFound);
    assert_eq!(code_of(w.write("src", &a, b"x", false).await), ErrorCode::FailedPrecondition);
    assert_eq!(std::fs::read(w.ws.join("src/a.txt")).expect("read"), b"a1\n");
    assert!(!w.ws.join("big-new.txt").exists() && !w.ws.join("b").exists());

    // A file above the read limit has no revision: no write.
    let big = vec![b'b'; FILE_READ_MAX_BYTES as usize + 1];
    std::fs::write(w.ws.join("big.txt"), &big).expect("write");
    assert_eq!(
        code_of(w.write("big.txt", &revision(&big), b"x", false).await),
        ErrorCode::FailedPrecondition
    );
    assert_eq!(std::fs::read(w.ws.join("big.txt")).expect("read").len(), big.len());
    // Exactly the write limit is fine.
    let most = vec![b'm'; FILE_WRITE_MAX_BYTES];
    assert!(w.write("src/a.txt", &a, &most, false).await.expect("write").written);
}

#[tokio::test(flavor = "multi_thread")]
async fn e42_create_makes_a_new_file_and_its_folders() {
    let w = World::new();
    let made = w.write("docs/api/new.md", "", b"# new\n", true).await.expect("create");
    assert_eq!(
        made,
        pb::FileContent {
            path: "docs/api/new.md".into(),
            revision: revision(b"# new\n"),
            bytes: 6,
            offset: 0,
            data: Vec::new(),
            binary: false,
            mode: 0o644,
            text: true,
            written: true,
        }
    );
    assert_eq!(std::fs::read(w.ws.join("docs/api/new.md")).expect("read"), b"# new\n");
    assert_eq!(mode_of(&w.ws.join("docs/api/new.md")), 0o644);
    assert_eq!(mode_of(&w.ws.join("docs")), 0o755);
    assert_eq!(mode_of(&w.ws.join("docs/api")), 0o755);
    assert_eq!(names_in(&w.ws.join("docs/api")), ["new.md"]);
    // A base revision is not read with `create`.
    assert!(w.write("top.txt", "not-a-revision", b"t", true).await.expect("create").written);
    // In a shared folder the file lands in the main folder.
    assert!(w.write("data/new.csv", "", b"9\n", true).await.expect("create").written);
    assert_eq!(std::fs::read(w.main.join("data/new.csv")).expect("read"), b"9\n");
    assert!(
        std::fs::symlink_metadata(w.ws.join("data"))
            .expect("the link")
            .file_type()
            .is_symlink()
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn e42_create_refuses_a_path_where_something_is_also_a_link() {
    let w = World::new();
    write(&w.top.join("outside/secret.txt"), "secret\n");
    link(w.top.join("outside/secret.txt"), &w.ws.join("out"));
    link(w.top.join("outside/not-yet.txt"), &w.ws.join("dangling"));
    link("src/a.txt", &w.ws.join("inside"));
    for path in ["src/a.txt", "src", "out", "dangling", "inside"] {
        assert_eq!(code_of(w.write(path, "", b"x", true).await), ErrorCode::AlreadyExists, "{path}");
    }
    assert_eq!(std::fs::read(w.top.join("outside/secret.txt")).expect("read"), b"secret\n");
    assert!(!w.top.join("outside/not-yet.txt").exists(), "nothing was written through the link");
    assert_eq!(std::fs::read(w.ws.join("src/a.txt")).expect("read"), b"a1\n");
    // A parent that is a file, and a parent behind a link out.
    assert_eq!(
        code_of(w.write("README.md/x.txt", "", b"x", true).await),
        ErrorCode::FailedPrecondition
    );
    link(w.top.join("outside"), &w.ws.join("out-folder"));
    assert_eq!(code_of(w.write("out-folder/x.txt", "", b"x", true).await), ErrorCode::NotFound);
    assert_eq!(names_in(&w.top.join("outside")), ["secret.txt"]);
}

#[tokio::test(flavor = "multi_thread")]
async fn e42_a_write_through_a_link_changes_the_real_file_and_keeps_the_link() {
    let w = World::new();
    write(&w.main.join("data/set.csv"), "1,2\n");
    link("src/a.txt", &w.ws.join("ln"));
    let written = w.write("ln", &revision(b"a1\n"), b"through\n", false).await.expect("write");
    assert!(written.written);
    assert!(
        std::fs::symlink_metadata(w.ws.join("ln"))
            .expect("the link")
            .file_type()
            .is_symlink()
    );
    assert_eq!(std::fs::read(w.ws.join("src/a.txt")).expect("read"), b"through\n");
    // The temporary file was beside the real file, and is gone.
    assert_eq!(names_in(&w.ws.join("src")), ["a.txt", "b.txt"]);

    let shared = w.write("data/set.csv", &revision(b"1,2\n"), b"3,4\n", false).await.expect("write");
    assert!(shared.written);
    assert_eq!(std::fs::read(w.main.join("data/set.csv")).expect("read"), b"3,4\n");
    assert_eq!(names_in(&w.main.join("data")), ["set.csv"]);

    // A link out: not found, and the file outside is as it was.
    write(&w.top.join("outside/secret.txt"), "secret\n");
    link(w.top.join("outside/secret.txt"), &w.ws.join("out"));
    assert_eq!(
        code_of(w.write("out", &revision(b"secret\n"), b"x", false).await),
        ErrorCode::NotFound
    );
    assert_eq!(std::fs::read(w.top.join("outside/secret.txt")).expect("read"), b"secret\n");
}

#[tokio::test(flavor = "multi_thread")]
async fn e42_a_write_removes_the_old_leftovers_of_its_folder_only() {
    let w = World::new();
    let aged = |path: &Path, age: Duration| {
        write(path, "half a write");
        let file = std::fs::File::options().write(true).open(path).expect("open");
        file.set_modified(SystemTime::now() - age).expect("set the time");
    };
    let old = WRITE_LEFTOVER_AGE + Duration::from_secs(120);
    let young = WRITE_LEFTOVER_AGE - Duration::from_secs(120);
    aged(&w.ws.join("src/.bastion-write-old"), old);
    aged(&w.ws.join("src/.bastion-write-young"), young);
    aged(&w.ws.join("src/old-notes.txt"), old);
    aged(&w.ws.join(".bastion-write-elsewhere"), old);
    std::fs::create_dir(w.ws.join("src/.bastion-write-folder")).expect("folder");

    let written = w.write("src/a.txt", &revision(b"a1\n"), b"a2\n", false).await.expect("write");
    assert!(written.written);
    assert_eq!(
        names_in(&w.ws.join("src")),
        [".bastion-write-folder", ".bastion-write-young", "a.txt", "b.txt", "old-notes.txt"],
        "only the old leftover is gone"
    );
    assert!(w.ws.join(".bastion-write-elsewhere").exists(), "another folder is not looked at");
}

// ------------------------------------------------- through the engine

const SETTINGS: &str = r#"{"copyList": [".env*"], "sharedFolders": ["data"]}"#;

fn list_body(workspace_id: &str) -> Body {
    Body::ListFiles(pb::ListFiles {
        workspace_id: workspace_id.into(),
        after: String::new(),
    })
}

fn read_body(workspace_id: &str, path: &str) -> Body {
    Body::ReadFile(pb::ReadFile {
        workspace_id: workspace_id.into(),
        path: path.into(),
        offset: 0,
        max_bytes: 10_000,
    })
}

fn write_body(workspace_id: &str, path: &str, base_revision: &str, data: &[u8]) -> Body {
    Body::WriteFile(pb::WriteFile {
        workspace_id: workspace_id.into(),
        path: path.into(),
        base_revision: base_revision.into(),
        data: data.to_vec(),
        create: false,
    })
}

#[tokio::test(flavor = "multi_thread")]
async fn e42_the_engine_lists_reads_and_writes_the_files_of_a_ready_workspace() {
    let w = EngineWorld::new("exit 1").await;
    let project = w.project("alpha", SETTINGS).await;
    let workspace = w.workspace(&project.project_id).await;
    let id = &workspace.workspace_id;
    let folder = w.folder(id);
    write(&w.main("alpha").join("data/set.csv"), "1,2\n");
    write(&folder.join(".context/notes.md"), "notes\n");

    let Ok(Outcome::Files(list)) = w.run(list_body(id)).await else {
        panic!("list_files gave no list");
    };
    let state_of = |path: &str| list.entries.iter().find(|e| e.path == path).map(|e| e.git);
    assert_eq!(state_of("README.md"), Some(FileGitState::Clean as i32));
    assert_eq!(state_of(".env"), Some(FileGitState::Ignored as i32), "the copy of the copy list");
    assert_eq!(state_of("data/set.csv"), Some(FileGitState::Ignored as i32));
    assert_eq!(state_of(".context/notes.md"), Some(FileGitState::Ignored as i32));

    let Ok(Outcome::File(read)) = w.run(read_body(id, "README.md")).await else {
        panic!("read_file gave no file");
    };
    assert_eq!(read.data, b"# test\n");
    let Ok(Outcome::File(written)) = w.run(write_body(id, "README.md", &read.revision, b"# mine\n")).await else {
        panic!("write_file gave no file");
    };
    assert!(written.written);
    assert_eq!(std::fs::read(folder.join("README.md")).expect("read"), b"# mine\n");
    // A write is a change of the owner: git shows it, and nothing else.
    assert_eq!(git(&folder, &["status", "--porcelain"]).trim(), "M README.md");
    assert_eq!(w.tmp_files(), [""; 0]);
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e42_a_write_that_is_sent_again_gets_the_first_answer() {
    let w = EngineWorld::new("exit 1").await;
    let project = w.project("alpha", SETTINGS).await;
    let workspace = w.workspace(&project.project_id).await;
    let id = &workspace.workspace_id;
    let folder = w.folder(id);
    let base = revision(b"# test\n");

    let command_id = new_id();
    let first = w.run_with(&command_id, write_body(id, "README.md", &base, b"# mine\n")).await;
    let Ok(Outcome::File(first)) = first else {
        panic!("write_file gave no file: {first:?}");
    };
    assert!(first.written);
    // The answer was lost on the way: the client sends the same command.
    let again = w.run_with(&command_id, write_body(id, "README.md", &base, b"# mine\n")).await;
    assert_eq!(again, Ok(Outcome::File(first.clone())), "not a conflict with its own write");
    assert_eq!(std::fs::read(folder.join("README.md")).expect("read"), b"# mine\n");

    // A new command with the old revision is a conflict.
    let Ok(Outcome::File(other)) = w.run(write_body(id, "README.md", &base, b"# other\n")).await else {
        panic!("write_file gave no file");
    };
    assert!(!other.written);
    assert_eq!(other.revision, first.revision);
    assert_eq!(std::fs::read(folder.join("README.md")).expect("read"), b"# mine\n");

    // Git ignores a temporary file that a crash left.
    let exclude = std::fs::read_to_string(w.main("alpha").join(".git/info/exclude")).expect("the exclude file");
    assert!(exclude.lines().any(|line| line == ".bastion-write-*"), "{exclude}");
    write(&folder.join(".bastion-write-left"), "half");
    assert_eq!(git(&folder, &["status", "--porcelain"]).trim(), "M README.md");
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e42_the_engine_refuses_a_workspace_that_is_not_ready() {
    let w = EngineWorld::new("exit 1").await;
    let project = w.project("alpha", SETTINGS).await;
    let workspace = w.workspace(&project.project_id).await;
    let id = &workspace.workspace_id;
    let base = revision(b"# test\n");
    for state in [
        WorkspaceState::Archiving,
        WorkspaceState::Archived,
        WorkspaceState::Restoring,
        WorkspaceState::Failed,
    ] {
        w.set_state(id, state);
        for body in [list_body(id), read_body(id, "README.md"), write_body(id, "README.md", &base, b"x")] {
            let error = w.run(body).await.expect_err("refused");
            assert_eq!(error.code, ErrorCode::FailedPrecondition as i32, "{state:?}");
        }
    }
    assert_eq!(std::fs::read(w.folder(id).join("README.md")).expect("read"), b"# test\n");
    let missing = new_id();
    for body in [list_body(&missing), read_body(&missing, "README.md")] {
        let error = w.run(body).await.expect_err("no such workspace");
        assert_eq!(error.code, ErrorCode::NotFound as i32);
    }
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e42_the_engine_serves_the_files_of_a_plain_folder() {
    let w = EngineWorld::new("exit 1").await;
    let folder = w.top.join("home/Code/notes");
    write(&folder.join("todo.md"), "- one\n");
    let project = w.open(&folder).await;
    assert_eq!(project.kind, pb::ProjectKind::Folder as i32);
    let workspace = w.only_workspace(&project.project_id);
    let id = &workspace.workspace_id;

    let Ok(Outcome::Files(list)) = w.run(list_body(id)).await else {
        panic!("list_files gave no list");
    };
    assert_eq!(list.entries, [file("todo.md", FileGitState::Clean, 6)]);
    let Ok(Outcome::File(written)) = w.run(write_body(id, "todo.md", &revision(b"- one\n"), b"- two\n")).await else {
        panic!("write_file gave no file");
    };
    assert!(written.written);
    assert_eq!(std::fs::read(folder.join("todo.md")).expect("read"), b"- two\n");
    w.registry.shutdown().await;
}

// ------------------------------------- 3.1 no race between check and use

#[tokio::test(flavor = "multi_thread")]
async fn e42_the_link_of_a_shared_folder_that_points_elsewhere_is_not_walked() {
    let w = World::new();
    // An agent replaced the link of the shared folder.
    write(&w.top.join("outside/secret.txt"), "secret\n");
    std::fs::remove_file(w.ws.join("data")).expect("the link");
    link(w.top.join("outside"), &w.ws.join("data"));
    let list = w.list("").await;
    assert!(list.entries.iter().all(|e| !e.path.starts_with("data/")), "{:?}", list.entries);
    // And a link into the git folder of a shared folder is not found.
    std::fs::remove_file(w.ws.join("data")).expect("the link");
    link(w.main.join("data"), &w.ws.join("data"));
    write(&w.main.join("data/.git/config"), "[core]\n");
    write(&w.main.join("data/set.csv"), "1\n");
    link(w.main.join("data/.git/config"), &w.ws.join("cfg"));
    assert_eq!(code_of(w.resolve("cfg")), ErrorCode::NotFound);
    let list = w.list("").await;
    let shared: Vec<&str> = list
        .entries
        .iter()
        .map(|e| e.path.as_str())
        .filter(|p| p.starts_with("data/"))
        .collect();
    assert_eq!(shared, ["data/set.csv"], "a walk does not enter a .git folder");
}

#[test]
fn e42_open_checked_gives_only_the_file_that_the_check_saw() {
    use std::io::Read;
    let w = World::new();
    let place = w.ws.join("src/a.txt");
    let seen = std::fs::symlink_metadata(&place).expect("the look");
    let mut text = String::new();
    open_checked(&place, &seen)
        .expect("the same file")
        .read_to_string(&mut text)
        .expect("read");
    assert_eq!(text, "a1\n");

    // Another file took the place: another inode.
    std::fs::rename(&place, w.ws.join("src/moved.txt")).expect("move");
    write(&place, "other\n");
    assert_eq!(code_of(open_checked(&place, &seen)), ErrorCode::NotFound);
    // A link took the place, also one to the very file that the check saw.
    write(&w.top.join("outside/secret.txt"), "secret\n");
    for target in [w.top.join("outside/secret.txt"), w.ws.join("src/moved.txt")] {
        std::fs::remove_file(&place).expect("remove");
        link(target, &place);
        assert_eq!(code_of(open_checked(&place, &seen)), ErrorCode::NotFound);
    }
    // Nothing is there.
    std::fs::remove_file(&place).expect("remove");
    assert_eq!(code_of(open_checked(&place, &seen)), ErrorCode::NotFound);
    // A pipe took the place: the open does not wait for a writer.
    Command::new("mkfifo").arg(&place).status().expect("mkfifo");
    let (done, waited) = std::sync::mpsc::channel();
    let (place_then, seen_then) = (place.clone(), seen.clone());
    std::thread::spawn(move || done.send(open_checked(&place_then, &seen_then).map(|_| ())));
    let opened = waited.recv_timeout(Duration::from_secs(20)).expect("the open of a pipe returns");
    assert_eq!(code_of(opened), ErrorCode::NotFound);
    // The file is back at its place: it is the one of the check again.
    std::fs::remove_file(&place).expect("remove");
    std::fs::rename(w.ws.join("src/moved.txt"), &place).expect("move back");
    assert!(open_checked(&place, &seen).is_ok());
}

#[test]
fn e42_create_exclusive_makes_a_new_file_and_never_writes_through_a_link() {
    use std::io::Write;
    let w = World::new();
    let place = w.ws.join("src/.bastion-write-test");
    let mut file = create_exclusive(&place, 0o640).expect("a new file");
    file.write_all(b"new").expect("write");
    drop(file);
    assert_eq!(std::fs::read(&place).expect("read"), b"new");
    assert_eq!(mode_of(&place), 0o640, "the mode that was asked for, whatever the umask is");
    assert_eq!(
        mode_of(&{
            let other = w.ws.join("src/.bastion-write-open");
            drop(create_exclusive(&other, 0o666).expect("a new file"));
            other
        }),
        0o666
    );

    // Something is there: a file, a link to a file outside, a link to nothing.
    write(&w.top.join("outside/secret.txt"), "secret\n");
    link(w.top.join("outside/secret.txt"), &w.ws.join("src/to-secret"));
    link(w.top.join("outside/not-yet.txt"), &w.ws.join("src/dangling"));
    for name in [".bastion-write-test", "to-secret", "dangling", "a.txt"] {
        let error = create_exclusive(&w.ws.join("src").join(name), 0o644).expect_err(name);
        assert_eq!(error.code, ErrorCode::AlreadyExists, "{name}");
    }
    assert_eq!(std::fs::read(w.top.join("outside/secret.txt")).expect("read"), b"secret\n");
    assert!(!w.top.join("outside/not-yet.txt").exists(), "nothing was made through the link");
    assert_eq!(std::fs::read(&place).expect("read"), b"new");
    // A folder that is missing.
    let error = create_exclusive(&w.ws.join("none/x"), 0o644).expect_err("no folder");
    assert_eq!(error.code, ErrorCode::ToolFailed);
    assert!(!error.message.contains(w.top.to_str().expect("utf-8")), "{}", error.message);
}

/// An agent swaps a file for a link to a file outside, again and again,
/// while the owner reads and writes it. Whatever the moment: no byte of the
/// file outside is read, and none is written.
#[tokio::test(flavor = "multi_thread")]
async fn e42_a_file_that_is_swapped_for_a_link_never_gives_or_takes_the_bytes_outside() {
    let w = World::new();
    let secret = w.top.join("outside/secret.txt");
    write(&secret, "the secret\n");
    let target = w.ws.join("swap.txt");
    write(&target, "inside\n");
    let inside = revision(b"inside\n");

    // A look that finds the link: not found, or not a plain file.
    let refused = |error: &EngineError| matches!(error.code, ErrorCode::NotFound | ErrorCode::FailedPrecondition);
    let stop = std::sync::Arc::new(std::sync::atomic::AtomicBool::new(false));
    let swapper = {
        let (stop, target, secret, spare) = (stop.clone(), target.clone(), secret.clone(), w.ws.join("swap.spare"));
        std::thread::spawn(move || {
            let mut swaps = 0u32;
            while !stop.load(std::sync::atomic::Ordering::SeqCst) {
                // A rename puts the link, and then a plain file, at the place in one step.
                let _ = std::fs::remove_file(&spare);
                std::os::unix::fs::symlink(&secret, &spare).expect("link");
                std::fs::rename(&spare, &target).expect("swap in the link");
                std::fs::write(&spare, "inside\n").expect("write");
                std::fs::rename(&spare, &target).expect("swap in the file");
                swaps += 1;
            }
            swaps
        })
    };
    let (mut reads, mut writes) = (0, 0);
    for round in 0..400 {
        match w.read("swap.txt", 0, 100).await {
            Ok(read) => {
                assert_eq!(read.data, b"inside\n", "bytes of the file outside were read");
                assert_eq!(read.revision, inside);
                reads += 1;
            }
            Err(error) => assert!(refused(&error), "{error}"),
        }
        if round % 4 == 0 {
            match w.write("swap.txt", &inside, b"inside\n", false).await {
                Ok(_) => writes += 1,
                Err(error) => assert!(refused(&error), "{error}"),
            }
        }
    }
    stop.store(true, std::sync::atomic::Ordering::SeqCst);
    let swaps = swapper.join().expect("the swapper");
    assert_eq!(
        std::fs::read(&secret).expect("read"),
        b"the secret\n",
        "the file outside was written"
    );
    assert!(swaps > 0 && reads + writes > 0, "{swaps} swaps, {reads} reads, {writes} writes");
}
