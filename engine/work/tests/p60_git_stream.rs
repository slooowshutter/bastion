//! Tests of the lead's part of the `git:` stream of part 6
//! (CONTRACTS-6.md 5.4): the commits that are not pushed. They pass before
//! card E44 is built: a project whose origin is no GitHub repository is
//! never asked for its pull requests.

mod common;

use common::engine_world::EngineWorld;
use common::{git, git_env, repo, with_origin, write};
use bastion_term::registry::Upper;
use bastion_work::git::unpushed;

#[tokio::test(flavor = "multi_thread")]
async fn p60_unpushed_counts_against_the_branch_at_origin_and_else_against_the_base() {
    let dir = tempfile::tempdir().expect("temp dir");
    let top = std::fs::canonicalize(dir.path()).expect("resolve");
    let (main, ws) = (top.join("main"), top.join("w"));
    repo(&main);
    with_origin(&main, &top.join("origin.git"));
    git(
        &main,
        &["worktree", "add", "-q", "-b", "caracas", ws.to_str().expect("utf-8"), "origin/main"],
    );
    let tools = common::tools(&top, "exit 1");
    let env = git_env();
    let count = || unpushed(&tools, &ws, "caracas", "main", &env);
    let commit = |name: &str| {
        write(&ws.join(name), name);
        git(&ws, &["add", name]);
        git(&ws, &["commit", "-q", "-m", name]);
    };

    assert_eq!(count().await.expect("a count"), 0);
    commit("one.txt");
    commit("two.txt");
    // No `origin/caracas` yet: against `origin/main`.
    assert_eq!(count().await.expect("a count"), 2);
    git(&ws, &["push", "-q", "-u", "origin", "caracas:caracas"]);
    assert_eq!(count().await.expect("a count"), 0);
    commit("three.txt");
    assert_eq!(count().await.expect("a count"), 1);
    // Work that is not committed is not counted.
    write(&ws.join("draft.txt"), "draft");
    assert_eq!(count().await.expect("a count"), 1);

    // No origin at all: against the local base branch. No base: 0.
    let alone = top.join("alone");
    repo(&alone);
    git(&alone, &["checkout", "-q", "-b", "work"]);
    write(&alone.join("a.txt"), "a");
    git(&alone, &["add", "a.txt"]);
    git(&alone, &["commit", "-q", "-m", "a"]);
    assert_eq!(unpushed(&tools, &alone, "work", "main", &git_env()).await.expect("a count"), 1);
    assert_eq!(unpushed(&tools, &alone, "work", "release", &git_env()).await.expect("a count"), 0);
    // A plain `HEAD` has no branch at origin.
    assert_eq!(unpushed(&tools, &alone, "", "main", &git_env()).await.expect("a count"), 1);
}

#[tokio::test(flavor = "multi_thread")]
async fn p60_the_git_stream_of_a_project_that_is_not_on_github_asks_for_no_pull_request() {
    // A `gh` that leaves a mark when anything runs it for a pull request.
    let w = EngineWorld::new(r#"case "$1" in pr) touch "$(dirname "$0")/gh-ran-pr" ;; esac; exit 1"#).await;
    let project = w.project("alpha", "").await;
    let workspace = w.workspace(&project.project_id).await;
    let id = workspace.workspace_id.clone();
    let folder = w.folder(&id);
    write(&folder.join("one.txt"), "one");
    git(&folder, &["add", "one.txt"]);
    git(&folder, &["commit", "-q", "-m", "one"]);

    let mut states = w.engine.watch_git(id.clone()).await.expect("subscribe");
    let first = states.borrow_and_update().clone();
    assert_eq!((first.ahead, first.unpushed), (1, 1));
    assert_eq!((first.pull_request, first.pr_error.as_str()), (None, ""));
    // The fetch of the subscribe ends, and the state is looked at again.
    tokio::time::timeout(common::engine_world::PATIENCE, states.changed())
        .await
        .expect("an event after the fetch")
        .expect("open");
    let second = states.borrow_and_update().clone();
    assert!(second.fetched_ms > 0);
    assert_eq!((second.unpushed, second.pull_request, second.pr_error.as_str()), (1, None, ""));
    assert!(
        !w.top.join("gh-ran-pr").exists(),
        "gh was asked for the pull requests of a project that is not on GitHub"
    );
    w.registry.shutdown().await;
}
