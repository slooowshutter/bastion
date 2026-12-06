//! Tests of card E62 (lead): the sandbox profile of a Codex process
//! (CONTRACTS-5.md 5.7), against a real linked worktree.
//!
//! The repository of each test is under the target folder of the card,
//! never under `/tmp` or `$TMPDIR` (5.7 rule 4): there every path is
//! writable or none is.
//!
//! The suite test `tests/codex-stream/test_profile.py` gets its profile
//! from `e62_suite_profile`: with `BASTION_E62_PROFILE_OUT` set it writes
//! the three values of `sandbox_profile` there as a JSON list. Without it,
//! that test does nothing.

mod common;

use std::path::{Path, PathBuf};

use bastion_protocol::pb;
use bastion_store::ProjectRow;
use bastion_work::codex_profile::{GitFolders, filesystem_table, git_folders, profile_args, sandbox_profile, shared_folders};
use bastion_work::tools::Tools;
use common::{git, git_env, repo, write};

/// A folder under the target folder of the card: outside every temp folder.
fn card_dir() -> tempfile::TempDir {
    let place = Path::new(env!("CARGO_TARGET_TMPDIR"));
    std::fs::create_dir_all(place).expect("the target folder");
    let dir = tempfile::Builder::new().prefix("e62-").tempdir_in(place).expect("a folder");
    let real = std::fs::canonicalize(dir.path()).expect("resolve");
    let mut temps = vec![PathBuf::from("/tmp"), PathBuf::from("/private/tmp")];
    if let Ok(tmpdir) = std::env::var("TMPDIR") {
        temps.push(PathBuf::from(&tmpdir));
        if let Ok(real_tmpdir) = std::fs::canonicalize(&tmpdir) {
            temps.push(real_tmpdir);
        }
    }
    for temp in temps {
        assert!(
            !real.starts_with(&temp),
            "{} is under the temp folder {}",
            real.display(),
            temp.display()
        );
    }
    dir
}

fn project(kind: pb::ProjectKind, main: &Path, shared: &[&str]) -> ProjectRow {
    ProjectRow {
        project_id: "p".to_string(),
        name: "p".to_string(),
        organization_id: String::new(),
        kind,
        origin_url: String::new(),
        main_path: main.to_string_lossy().into_owned(),
        settings: pb::ProjectSettings {
            base_branch: "main".to_string(),
            shared_folders: shared.iter().map(|entry| entry.to_string()).collect(),
            ..Default::default()
        },
        branch_prefix: String::new(),
        created_ms: 0,
        chief: false,
    }
}

/// A main clone with a linked worktree `w` and the shared folder `data`
/// (the real folder in the main folder, a link in the worktree).
struct World {
    _dir: tempfile::TempDir,
    top: PathBuf,
    main: PathBuf,
    tree: PathBuf,
    tools: Tools,
}

impl World {
    fn new() -> World {
        let dir = card_dir();
        let top = std::fs::canonicalize(dir.path()).expect("resolve");
        let main = top.join("main");
        repo(&main);
        let tree = top.join("w");
        git(&main, &["worktree", "add", "-q", "-b", "caracas", tree.to_str().expect("utf-8")]);
        std::fs::create_dir_all(main.join("data")).expect("shared");
        std::os::unix::fs::symlink(main.join("data"), tree.join("data")).expect("link");
        World {
            tools: common::tools(&top, "exit 1"),
            _dir: dir,
            top,
            main,
            tree,
        }
    }

    /// What `git rev-parse` of the worktree says, made canonical.
    fn rev_parse(&self, args: &[&str]) -> PathBuf {
        let said = git(&self.tree, args);
        std::fs::canonicalize(said.trim()).expect("resolve")
    }
}

/// The entries of an inline table of the profile, in their order: each key
/// and its value. The keys and the values are JSON strings, except the one
/// nested table of `:project_roots`.
fn entries(table: &str) -> Vec<(String, String)> {
    let inner = table
        .strip_prefix('{')
        .and_then(|rest| rest.strip_suffix('}'))
        .expect("an inline table");
    let mut out = Vec::new();
    let mut rest = inner.trim_start();
    while !rest.is_empty() {
        let mut stream = serde_json::Deserializer::from_str(rest).into_iter::<String>();
        let key = stream.next().expect("a key").expect("a JSON string");
        rest = rest[stream.byte_offset()..].trim_start();
        rest = rest.strip_prefix('=').expect("an =").trim_start();
        let value = if let Some(nested) = rest.strip_prefix('{') {
            let end = nested.find('}').expect("the end of the nested table");
            let value = format!("{{{}}}", &nested[..end]);
            rest = &nested[end + 1..];
            value
        } else {
            let mut stream = serde_json::Deserializer::from_str(rest).into_iter::<String>();
            let value = stream.next().expect("a value").expect("a JSON string");
            rest = &rest[stream.byte_offset()..];
            value
        };
        out.push((key, value));
        rest = rest.trim_start();
        rest = rest.strip_prefix(',').unwrap_or(rest).trim_start();
    }
    out
}

fn path_key(path: &Path, suffix: &str) -> String {
    format!("{}{suffix}", path.display())
}

#[tokio::test(flavor = "multi_thread")]
async fn e62_every_path_of_the_profile_is_the_one_that_git_gives() {
    let w = World::new();
    let row = project(pb::ProjectKind::Git, &w.main, &["data", "later"]);
    let [filesystem, network, default] = sandbox_profile(&w.tools, &git_env(), &w.tree, &row).await.expect("the profile");
    assert_eq!(network, "permissions.bastion.network.enabled=false");
    assert_eq!(default, "default_permissions=\"bastion\"");
    for value in [&filesystem, &network, &default] {
        assert!(!value.contains('\n'), "one line: {value}");
    }
    let table = filesystem.strip_prefix("permissions.bastion.filesystem=").expect("the key");
    let found = entries(table);

    let git_dir = w.rev_parse(&["rev-parse", "--absolute-git-dir"]);
    let common = w.rev_parse(&["rev-parse", "--path-format=absolute", "--git-common-dir"]);
    assert_eq!(git_dir, w.main.join(".git/worktrees/w"));
    assert_eq!(common, w.main.join(".git"));
    let real_data = std::fs::canonicalize(w.main.join("data")).expect("resolve");
    let want: Vec<(String, &str)> = vec![
        (":minimal".to_string(), "read"),
        (":root".to_string(), "read"),
        (":project_roots".to_string(), "{\".\" = \"write\"}"),
        (":tmpdir".to_string(), "write"),
        (path_key(&git_dir, ""), "write"),
        (path_key(&git_dir, "/commondir"), "read"),
        (path_key(&git_dir, "/gitdir"), "read"),
        (path_key(&git_dir, "/config.worktree"), "read"),
        (path_key(&git_dir, "/hooks"), "read"),
        (path_key(&git_dir, "/info"), "read"),
        (path_key(&common, "/objects"), "write"),
        (path_key(&common, "/refs"), "write"),
        (path_key(&common, "/logs"), "write"),
        (path_key(&common, "/refs/bastion"), "read"),
        (path_key(&common, "/packed-refs"), "write"),
        (path_key(&common, "/packed-refs.lock"), "write"),
        (path_key(&common, "/packed-refs.new"), "write"),
        (path_key(&real_data, ""), "write"),
        // A shared folder that is not made yet is given all the same.
        (path_key(&std::fs::canonicalize(&w.main).expect("resolve"), "/later"), "write"),
    ];
    let want: Vec<(String, String)> = want.into_iter().map(|(key, value)| (key, value.to_string())).collect();
    assert_eq!(found, want);
    // `<common>` itself, its config and its hooks are never in it.
    for never in ["", "/config", "/hooks", "/info", "/worktrees"] {
        let key = path_key(&common, never);
        assert!(!found.iter().any(|(path, _)| *path == key), "{key} must not be in the profile");
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e62_the_folders_of_the_profile_have_no_link_in_their_path() {
    let w = World::new();
    // The same worktree and main folder, reached through links.
    let via = w.top.join("via");
    std::os::unix::fs::symlink(&w.top, &via).expect("link");
    let folders = git_folders(&w.tools, &via.join("w"), &git_env()).await.expect("the folders");
    assert_eq!(
        folders,
        GitFolders {
            git_dir: w.main.join(".git/worktrees/w"),
            common: w.main.join(".git"),
        }
    );
    let shared = shared_folders(&via.join("main"), &["data".to_string(), "data".to_string()]).expect("shared");
    assert_eq!(shared, [w.main.join("data")], "canonical, and each folder once");
}

/// A link planted inside a nested shared entry (`data/x`), to a folder
/// outside the project: left out of the profile. So are an entry with `..`,
/// one that is the main folder, and one below a link that leads nowhere.
#[tokio::test(flavor = "multi_thread")]
async fn e62_a_shared_folder_outside_the_project_is_left_out() {
    let w = World::new();
    let outside = w.top.join("home-of-the-owner");
    std::fs::create_dir_all(&outside).expect("outside");
    std::os::unix::fs::symlink(&outside, w.main.join("data/x")).expect("link");
    std::os::unix::fs::symlink(w.top.join("not-made"), w.main.join("data/nowhere")).expect("link");
    let entries: Vec<String> = [
        "data",
        "data/x",
        "data/x/deeper",
        "../home-of-the-owner",
        ".",
        "",
        "data/nowhere/y",
        "data/later",
    ]
    .iter()
    .map(|entry| entry.to_string())
    .collect();
    let shared = shared_folders(&w.main, &entries).expect("shared");
    assert_eq!(shared, [w.main.join("data"), w.main.join("data/later")]);

    let row = project(pb::ProjectKind::Git, &w.main, &["data", "data/x"]);
    let [filesystem, _, _] = sandbox_profile(&w.tools, &git_env(), &w.tree, &row).await.expect("the profile");
    assert!(!filesystem.contains("home-of-the-owner"), "{filesystem}");
    let found = entries_of_profile(&filesystem);
    assert_eq!(found.last(), Some(&(path_key(&w.main.join("data"), ""), "write".to_string())));
}

fn entries_of_profile(filesystem: &str) -> Vec<(String, String)> {
    entries(filesystem.strip_prefix("permissions.bastion.filesystem=").expect("the key"))
}

#[tokio::test(flavor = "multi_thread")]
async fn e62_a_folder_project_gets_the_first_four_entries_only() {
    let dir = card_dir();
    let folder = std::fs::canonicalize(dir.path()).expect("resolve").join("plain");
    // Even when the folder is a git repository by itself (5.7 rule 3).
    repo(&folder);
    let row = project(pb::ProjectKind::Folder, &folder, &["data"]);
    let tools = common::tools(dir.path(), "exit 1");
    let [filesystem, _, _] = sandbox_profile(&tools, &git_env(), &folder, &row).await.expect("the profile");
    let found = entries(filesystem.strip_prefix("permissions.bastion.filesystem=").expect("the key"));
    let keys: Vec<&str> = found.iter().map(|(key, _)| key.as_str()).collect();
    assert_eq!(keys, [":minimal", ":root", ":project_roots", ":tmpdir"]);
}

#[tokio::test(flavor = "multi_thread")]
async fn e62_a_main_checkout_gets_no_profile() {
    let w = World::new();
    let row = project(pb::ProjectKind::Git, &w.main, &[]);
    let error = sandbox_profile(&w.tools, &git_env(), &w.main, &row)
        .await
        .expect_err("not a linked worktree");
    assert_eq!(error.code, pb::ErrorCode::FailedPrecondition);
}

#[test]
fn e62_the_table_is_a_value_that_needs_no_git() {
    let git = GitFolders {
        git_dir: PathBuf::from("/r/.git/worktrees/w"),
        common: PathBuf::from("/r/.git"),
    };
    let table = filesystem_table(Some(&git), &[PathBuf::from("/r/data")]).expect("the table");
    let found = entries(&table);
    assert_eq!(found.len(), 18);
    assert_eq!(found[13], ("/r/.git/refs/bastion".to_string(), "read".to_string()));
    assert_eq!(found[17], ("/r/data".to_string(), "write".to_string()));
    assert_eq!(profile_args(&table)[0], format!("permissions.bastion.filesystem={table}"));
}

/// Writes the profile of a worktree for the suite test, when it asks.
/// `BASTION_E62_PROFILE_OUT`: the file to write; `BASTION_E62_WORKSPACE`:
/// the worktree; `BASTION_E62_SHARED`: the shared folders of the project,
/// one for each line (optional); `BASTION_E62_KIND`: `git` or `folder`.
/// The main folder is the one of the worktree (`folder`: the worktree).
#[tokio::test(flavor = "multi_thread")]
async fn e62_suite_profile() {
    let (Ok(out), Ok(tree)) = (std::env::var("BASTION_E62_PROFILE_OUT"), std::env::var("BASTION_E62_WORKSPACE")) else {
        return;
    };
    let tree = PathBuf::from(tree);
    let shared = std::env::var("BASTION_E62_SHARED").unwrap_or_default();
    let shared: Vec<&str> = shared.lines().filter(|line| !line.is_empty()).collect();
    let folder_kind = std::env::var("BASTION_E62_KIND").is_ok_and(|kind| kind == "folder");
    let (kind, main) = if folder_kind {
        (pb::ProjectKind::Folder, tree.clone())
    } else {
        let common = PathBuf::from(git(&tree, &["rev-parse", "--path-format=absolute", "--git-common-dir"]).trim());
        (pb::ProjectKind::Git, common.parent().expect("the main folder").to_path_buf())
    };
    let scratch = tempfile::tempdir().expect("temp dir");
    let tools = common::tools(scratch.path(), "exit 1");
    let profile = sandbox_profile(&tools, &git_env(), &tree, &project(kind, &main, &shared))
        .await
        .expect("the profile");
    write(Path::new(&out), &serde_json::to_string(&profile).expect("JSON"));
}

/// An agent plants links in a shared entry to the common git folder and to
/// its hooks, and the owner later lists them as shared folders: neither
/// gets into the profile (5.7 rule 1), and the rest of the table stays.
#[tokio::test(flavor = "multi_thread")]
async fn e62_a_shared_folder_in_the_git_folder_is_left_out() {
    let w = World::new();
    std::os::unix::fs::symlink(w.main.join(".git"), w.main.join("data/later")).expect("link");
    std::os::unix::fs::symlink(w.main.join(".git/hooks"), w.main.join("data/hooks")).expect("link");
    let listed: Vec<String> = ["data", "data/later", "data/hooks", "data/later/info", ".git", ".git/hooks"]
        .iter()
        .map(|entry| entry.to_string())
        .collect();
    let shared = shared_folders(&w.main, &listed).expect("shared");
    assert_eq!(shared, [w.main.join("data")]);

    let row = project(pb::ProjectKind::Git, &w.main, &["data", "data/later", "data/hooks"]);
    let [filesystem, _, _] = sandbox_profile(&w.tools, &git_env(), &w.tree, &row).await.expect("the profile");
    let found = entries_of_profile(&filesystem);
    let common = w.main.join(".git");
    for never in ["", "/hooks"] {
        let key = path_key(&common, never);
        assert!(!found.iter().any(|(path, _)| *path == key), "{key} is in the profile");
    }
    assert_eq!(found.len(), 18, "{filesystem}");
    assert_eq!(found.last(), Some(&(path_key(&w.main.join("data"), ""), "write".to_string())));
}

/// A project whose common git folder has another name than `.git` (made
/// with `--separate-git-dir`, inside the main folder): a shared folder that
/// leads to it, or to the git folder of the worktree inside it, is left out
/// all the same.
#[tokio::test(flavor = "multi_thread")]
async fn e62_a_shared_folder_in_a_git_folder_of_another_name_is_left_out() {
    let dir = card_dir();
    let top = std::fs::canonicalize(dir.path()).expect("resolve");
    let main = top.join("main");
    let store = main.join("gitstore");
    std::fs::create_dir_all(&main).expect("main");
    git(
        &main,
        &["init", "-q", "-b", "main", "--separate-git-dir", store.to_str().expect("utf-8")],
    );
    write(&main.join("README.md"), "# test\n");
    git(&main, &["add", "README.md"]);
    git(&main, &["commit", "-q", "-m", "first"]);
    let tree = top.join("w");
    git(&main, &["worktree", "add", "-q", "-b", "caracas", tree.to_str().expect("utf-8")]);
    std::fs::create_dir_all(main.join("data")).expect("shared");
    std::os::unix::fs::symlink(&store, main.join("data/store")).expect("link");
    std::os::unix::fs::symlink(store.join("worktrees/w"), main.join("data/wt")).expect("link");
    let tools = common::tools(&top, "exit 1");

    let row = project(pb::ProjectKind::Git, &main, &["data", "data/store", "data/wt", "gitstore/hooks"]);
    let [filesystem, _, _] = sandbox_profile(&tools, &git_env(), &tree, &row).await.expect("the profile");
    let found = entries_of_profile(&filesystem);
    assert_eq!(found[4], (path_key(&store.join("worktrees/w"), ""), "write".to_string()));
    for never in ["", "/hooks", "/config"] {
        let key = path_key(&store, never);
        assert!(!found.iter().any(|(path, _)| *path == key), "{key} is in the profile");
    }
    assert_eq!(found.len(), 18, "{filesystem}");
    assert_eq!(found.last(), Some(&(path_key(&main.join("data"), ""), "write".to_string())));
}
