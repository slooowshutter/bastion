//! Acceptance tests of card E27: `list_repos` and `clone_project`.
//! CONTRACTS-2.md sections 3.1 and 5.1. `gh` is a script that clones from a
//! local folder: no test talks to GitHub. They need the cards of E26.

mod common;

use common::{git_env, repo, world};
use bastion_core::limits::REPO_LIST_MAX;
use bastion_protocol::pb::ErrorCode;
use bastion_work::add_clone::{clone_project, list_repos};

/// A `gh` that knows `repo list` and `repo clone`. It clones
/// `<top>/remotes/<owner>/<name>` and writes its arguments and the two
/// variables of the login to `<top>/gh.log`.
fn gh_script(top: &std::path::Path) -> String {
    format!(
        r#"echo "$* | $GH_CONFIG_DIR | $GIT_CONFIG_GLOBAL" >> "{top}/gh.log"
case "$1 $2" in
  "repo list")
    echo '[{{"nameWithOwner":"acme/alpha","description":"The first","isPrivate":true}},{{"nameWithOwner":"acme/beta","description":"","isPrivate":false}}]'
    ;;
  "repo clone")
    [ -d "{top}/remotes/$3" ] || {{ echo "GraphQL: Could not resolve to a Repository with the name '$3'." >&2; mkdir -p "$4/.git"; exit 1; }}
    git clone -q "{top}/remotes/$3" "$4"
    ;;
  *) echo "unexpected: $*" >&2; exit 9 ;;
esac"#,
        top = top.display()
    )
}

fn login_env(top: &std::path::Path) -> Vec<(String, String)> {
    let mut env = git_env();
    env.push(("GH_CONFIG_DIR".into(), top.join("login").display().to_string()));
    env.retain(|(key, _)| key != "GIT_CONFIG_GLOBAL");
    env.push(("GIT_CONFIG_GLOBAL".into(), top.join("login/gitconfig").display().to_string()));
    env
}

#[tokio::test]
async fn e27_the_repositories_of_a_login() {
    let mut w = world("exit 1");
    w.context.tools = common::tools(&w.top, &gh_script(&w.top));
    let repos = list_repos(&w.context.tools, &login_env(&w.top), &w.top, "", &|name| name == "acme/beta")
        .await
        .expect("list");
    assert_eq!(repos.len(), 2);
    assert_eq!(
        (
            repos[0].name_with_owner.as_str(),
            repos[0].description.as_str(),
            repos[0].private,
            repos[0].is_project
        ),
        ("acme/alpha", "The first", true, false)
    );
    assert_eq!(
        (repos[1].name_with_owner.as_str(), repos[1].private, repos[1].is_project),
        ("acme/beta", false, true)
    );
    let log = std::fs::read_to_string(w.top.join("gh.log")).expect("the log of the script");
    assert!(
        log.starts_with(&format!(
            "repo list --limit {REPO_LIST_MAX} --json nameWithOwner,description,isPrivate | {} | ",
            w.top.join("login").display()
        )),
        "{log}"
    );

    // With an owner: a GitHub organization, before the options.
    list_repos(&w.context.tools, &login_env(&w.top), &w.top, "acme-corp", &|_| false)
        .await
        .expect("list");
    let log = std::fs::read_to_string(w.top.join("gh.log")).expect("log");
    assert!(
        log.lines()
            .last()
            .expect("a line")
            .starts_with(&format!("repo list acme-corp --limit {REPO_LIST_MAX} --json ")),
        "{log}"
    );
    for bad in ["-x", "a/b", "a b", "..", "--limit"] {
        let error = list_repos(&w.context.tools, &login_env(&w.top), &w.top, bad, &|_| false)
            .await
            .expect_err(bad);
        assert_eq!(error.code, ErrorCode::InvalidArgument, "{bad:?}");
    }

    w.context.tools = common::tools(&w.top, "echo 'HTTP 401: Bad credentials' >&2; exit 1");
    assert_eq!(
        list_repos(&w.context.tools, &login_env(&w.top), &w.top, "", &|_| false)
            .await
            .expect_err("gh failed")
            .code,
        ErrorCode::ToolFailed
    );
    w.context.tools = common::tools(&w.top, "echo 'not json'");
    assert_eq!(
        list_repos(&w.context.tools, &login_env(&w.top), &w.top, "", &|_| false)
            .await
            .expect_err("not JSON")
            .code,
        ErrorCode::ToolFailed
    );
}

#[tokio::test]
async fn e27_a_clone_lands_in_the_projects_folder_and_is_registered() {
    let mut w = world("exit 1");
    w.context.tools = common::tools(&w.top, &gh_script(&w.top));
    repo(&w.top.join("remotes/acme/alpha"));
    assert!(!w.projects.exists(), "the projects folder is made by the first clone");
    let row = clone_project(&w.context, &login_env(&w.top), "acme/alpha", &w.projects, "")
        .await
        .expect("clone");
    assert_eq!(row.name, "alpha");
    assert_eq!(row.main_path, w.projects.join("alpha").to_str().expect("utf-8"));
    assert!(w.projects.join("alpha/README.md").is_file());
    assert_eq!(row.origin_url, w.top.join("remotes/acme/alpha").to_str().expect("utf-8"));
    assert!(
        w.context
            .store
            .lock()
            .expect("lock")
            .project(&row.project_id)
            .expect("read")
            .is_some()
    );
    let log = std::fs::read_to_string(w.top.join("gh.log")).expect("log");
    assert!(
        log.contains(&format!(
            "repo clone acme/alpha {} | {} | {}",
            w.projects.join("alpha").display(),
            w.top.join("login").display(),
            w.top.join("login/gitconfig").display()
        )),
        "{log}"
    );

    // The folder exists now: a second clone touches nothing.
    let error = clone_project(&w.context, &login_env(&w.top), "acme/alpha", &w.projects, "")
        .await
        .expect_err("exists");
    assert_eq!(error.code, ErrorCode::AlreadyExists);
    assert!(w.projects.join("alpha/README.md").is_file());
}

#[tokio::test]
async fn e27_a_clone_that_fails_leaves_no_folder_and_no_project() {
    let mut w = world("exit 1");
    w.context.tools = common::tools(&w.top, &gh_script(&w.top));
    let error = clone_project(&w.context, &login_env(&w.top), "acme/missing", &w.projects, "")
        .await
        .expect_err("no such repository");
    assert_eq!(error.code, ErrorCode::ToolFailed);
    assert!(
        error.message.contains("Could not resolve"),
        "the words of gh are in the error: {}",
        error.message
    );
    assert!(!w.projects.join("missing").exists(), "the folder that the clone began is removed");
    assert!(w.context.store.lock().expect("lock").projects().expect("list").is_empty());

    for bad in [
        "alpha",
        "acme/",
        "/alpha",
        "acme/al pha",
        "acme/alpha/extra",
        "acme/../alpha",
        "-x/alpha",
        "",
    ] {
        let error = clone_project(&w.context, &login_env(&w.top), bad, &w.projects, "")
            .await
            .expect_err(bad);
        assert_eq!(error.code, ErrorCode::InvalidArgument, "{bad:?}");
    }
}

#[tokio::test]
async fn e27_a_folder_that_would_be_refused_is_never_cloned_into() {
    let mut w = world("exit 1");
    w.context.tools = common::tools(&w.top, &gh_script(&w.top));
    repo(&w.top.join("remotes/acme/alpha"));
    // The projects folder is in Documents, and iCloud syncs Documents.
    w.context.documents_synced = true;
    let projects = w.top.join("home/Documents/Code");
    let error = clone_project(&w.context, &login_env(&w.top), "acme/alpha", &projects, "")
        .await
        .expect_err("iCloud");
    assert_eq!(error.code, ErrorCode::FailedPrecondition);
    assert!(!projects.join("alpha").exists());
    assert!(!w.top.join("gh.log").exists(), "gh ran before the folder was checked");
    // An organization that does not exist: the same, before the disk is touched.
    w.context.documents_synced = false;
    let error = clone_project(
        &w.context,
        &login_env(&w.top),
        "acme/alpha",
        &w.projects,
        "00000000-0000-4000-8000-00000000dead",
    )
    .await
    .expect_err("no organization");
    assert_eq!(error.code, ErrorCode::NotFound);
    assert!(!w.projects.join("alpha").exists() && !w.top.join("gh.log").exists());
}

#[tokio::test]
async fn e27_two_clones_at_the_same_time_never_remove_each_other() {
    let mut w = world("exit 1");
    // This gh waits a moment, so that the two clones overlap.
    let script = format!("sleep 1\n{}", gh_script(&w.top));
    w.context.tools = common::tools(&w.top, &script);
    repo(&w.top.join("remotes/acme/alpha"));
    let env = login_env(&w.top);
    let (first, second) = tokio::join!(
        clone_project(&w.context, &env, "acme/alpha", &w.projects, ""),
        clone_project(&w.context, &env, "acme/alpha", &w.projects, "")
    );
    let results = [first, second];
    assert_eq!(results.iter().filter(|r| r.is_ok()).count(), 1, "exactly one clone wins");
    let lost = results.iter().find_map(|r| r.as_ref().err()).expect("one lost");
    assert_eq!(lost.code, ErrorCode::AlreadyExists);
    assert!(
        w.projects.join("alpha/README.md").is_file(),
        "the clone of the winner is still there"
    );
    assert_eq!(w.context.store.lock().expect("lock").projects().expect("list").len(), 1);
}
