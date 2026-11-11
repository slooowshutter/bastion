//! Acceptance tests of card E23: what the engine asks of git, against the
//! real `git` in temp repositories. CONTRACTS-2.md sections 3.2, 6 and 9.

mod common;

use std::path::PathBuf;

use common::{git, git_env, repo, tools, with_origin, write};
use pitwall_protocol::pb::{ErrorCode, ProjectKind};
use pitwall_work::git as g;

struct Fixture {
    _dir: tempfile::TempDir,
    main: PathBuf,
    origin: PathBuf,
    top: PathBuf,
    tools: pitwall_work::tools::Tools,
}

fn fixture() -> Fixture {
    let dir = tempfile::tempdir().expect("temp dir");
    let top = std::fs::canonicalize(dir.path()).expect("resolve");
    let (main, origin) = (top.join("main"), top.join("origin.git"));
    repo(&main);
    with_origin(&main, &origin);
    let tools = tools(&top, "exit 1");
    Fixture {
        _dir: dir,
        main,
        origin,
        top,
        tools,
    }
}

#[tokio::test]
async fn e23_the_kind_the_origin_and_the_branch_of_a_folder() {
    let f = fixture();
    let env = git_env();
    assert_eq!(g::kind_of(&f.main), ProjectKind::Git);
    assert_eq!(g::kind_of(&f.top), ProjectKind::Folder);
    assert_eq!(
        g::origin_url(&f.tools, &f.main, &env).await.expect("origin"),
        f.origin.to_str().expect("utf-8")
    );
    assert_eq!(g::head_branch(&f.tools, &f.main, &env).await.expect("branch"), "main");
    git(&f.main, &["checkout", "-q", "-b", "develop"]);
    assert_eq!(g::head_branch(&f.tools, &f.main, &env).await.expect("branch"), "develop");
    git(&f.main, &["checkout", "-q", "--detach"]);
    assert_eq!(g::head_branch(&f.tools, &f.main, &env).await.expect("no branch"), "main");

    let alone = f.top.join("alone");
    repo(&alone);
    assert_eq!(g::origin_url(&f.tools, &alone, &env).await.expect("no origin"), "");
    assert_eq!(
        g::common_dir(&f.tools, &f.main, &env).await.expect("common dir"),
        f.main.join(".git")
    );
}

#[tokio::test]
async fn e23_a_worktree_is_added_on_a_new_branch_and_removed() {
    let f = fixture();
    let env = git_env();
    let folder = f.top.join("w/one");
    assert!(!g::branch_taken(&f.tools, &f.main, "caracas", &env).await.expect("free"));
    g::worktree_add(&f.tools, &f.main, &folder, "caracas", "origin/main", false, &env)
        .await
        .expect("add");
    assert!(folder.join("README.md").is_file());
    assert_eq!(git(&folder, &["branch", "--show-current"]).trim(), "caracas");
    assert!(g::branch_taken(&f.tools, &f.main, "caracas", &env).await.expect("taken"));
    // A worktree is a kind of git folder too: its `.git` is a file.
    assert_eq!(g::kind_of(&folder), ProjectKind::Git);
    // The common git folder of a worktree is the one of the main folder.
    assert_eq!(
        g::common_dir(&f.tools, &folder, &env).await.expect("common dir"),
        f.main.join(".git")
    );
    // Relative paths: the link file of the worktree holds no absolute path.
    assert!(
        !std::fs::read_to_string(folder.join(".git"))
            .expect("the link file")
            .contains(f.top.to_str().expect("utf-8"))
    );

    // The same branch again is an error of the tool. A retry replaces it.
    let second = f.top.join("w/two");
    let error = g::worktree_add(&f.tools, &f.main, &second, "caracas", "origin/main", false, &env)
        .await
        .expect_err("the branch exists");
    assert_eq!(error.code, ErrorCode::ToolFailed);
    write(&folder.join("left-over"), "from the failed try\n");
    g::worktree_add(&f.tools, &f.main, &folder, "caracas", "origin/main", true, &env)
        .await
        .expect("a retry");
    assert!(folder.join("README.md").is_file() && !folder.join("left-over").exists());

    g::worktree_remove(&f.tools, &f.main, &folder, &env).await.expect("remove");
    assert!(!folder.exists());
    assert!(!git(&f.main, &["worktree", "list"]).contains("w/one"));
    assert!(g::branch_taken(&f.tools, &f.main, "caracas", &env).await.expect("the branch stays"));
    g::worktree_remove(&f.tools, &f.main, &folder, &env)
        .await
        .expect("a second remove is no error");
    // A folder that git does not know is removed from the disk.
    write(&second.join("junk"), "x");
    g::worktree_remove(&f.tools, &f.main, &second, &env).await.expect("a plain folder");
    assert!(!second.exists());
}

#[tokio::test]
async fn e23_a_branch_of_origin_counts_as_taken_and_a_fetch_brings_it() {
    let f = fixture();
    let env = git_env();
    // Another clone pushes a branch to origin.
    let other = f.top.join("other");
    git(&f.top, &["clone", "-q", f.origin.to_str().expect("utf-8"), "other"]);
    git(&other, &["checkout", "-q", "-b", "lisbon"]);
    write(&other.join("new.txt"), "x\n");
    git(&other, &["add", "new.txt"]);
    git(&other, &["commit", "-q", "-m", "second"]);
    git(&other, &["push", "-q", "origin", "lisbon"]);

    assert!(!g::branch_taken(&f.tools, &f.main, "lisbon", &env).await.expect("not fetched yet"));
    assert_eq!(g::commit_of(&f.tools, &f.main, "origin/lisbon", &env).await.expect("unknown"), None);
    g::fetch(&f.tools, &f.main, "lisbon", &env).await.expect("fetch");
    assert!(g::branch_taken(&f.tools, &f.main, "lisbon", &env).await.expect("on origin"));
    let commit = g::commit_of(&f.tools, &f.main, "origin/lisbon", &env)
        .await
        .expect("known")
        .expect("a commit");
    assert_eq!(commit, git(&other, &["rev-parse", "HEAD"]).trim());
    let error = g::fetch(&f.tools, &f.main, "no-such-branch", &env)
        .await
        .expect_err("nothing to fetch");
    assert_eq!(error.code, ErrorCode::ToolFailed);
}

#[tokio::test]
async fn e23_tracked_paths_behind_ahead_and_a_changed_file() {
    let f = fixture();
    let env = git_env();
    write(&f.main.join("src/a b.rs"), "x\n");
    write(&f.main.join("naïve.txt"), "x\n");
    git(&f.main, &["add", "."]);
    git(&f.main, &["commit", "-q", "-m", "more"]);
    write(&f.main.join("untracked.txt"), "x\n");
    let tracked = g::tracked(&f.tools, &f.main, &env).await.expect("tracked");
    assert_eq!(tracked.into_iter().collect::<Vec<_>>(), ["README.md", "naïve.txt", "src/a b.rs"]);

    // One commit ahead of origin/main, none behind.
    assert_eq!(g::behind_ahead(&f.tools, &f.main, "main", &env).await.expect("numbers"), (0, 1));
    git(&f.main, &["push", "-q", "origin", "main"]);
    git(&f.main, &["reset", "-q", "--hard", "HEAD~1"]);
    assert_eq!(g::behind_ahead(&f.tools, &f.main, "main", &env).await.expect("numbers"), (1, 0));
    assert_eq!(
        g::behind_ahead(&f.tools, &f.main, "no-such-base", &env).await.expect("no base"),
        (0, 0)
    );

    assert!(!g::is_changed(&f.tools, &f.main, "README.md", &env).await.expect("clean"));
    write(&f.main.join("README.md"), "changed\n");
    assert!(g::is_changed(&f.tools, &f.main, "README.md", &env).await.expect("changed"));
    write(&f.main.join("pitwall.json"), "{}\n");
    assert!(
        g::is_changed(&f.tools, &f.main, "pitwall.json", &env)
            .await
            .expect("not tracked yet")
    );
}
