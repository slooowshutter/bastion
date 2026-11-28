//! Acceptance tests of card E28: `create_project`. CONTRACTS-2.md sections
//! 3.1 and 5.1. `gh` is a script. They need the cards of E26.

mod common;

use common::{git, git_env, world};
use bastion_protocol::pb::{ErrorCode, ProjectKind};
use bastion_work::add_create::create_project;

/// A `gh` that makes a bare repository at `<top>/github/<name>.git`, adds it
/// as origin and pushes, as `gh repo create --source . --push` does.
fn gh_script(top: &std::path::Path) -> String {
    format!(
        r#"echo "$* | $PWD | $GH_CONFIG_DIR" >> "{top}/gh.log"
[ "$1 $2" = "repo create" ] || {{ echo "unexpected: $*" >&2; exit 9; }}
name="$3"
[ "$name" = "taken" ] && {{ echo "GraphQL: Name already exists on this account (createRepository)" >&2; exit 1; }}
git init -q --bare -b main "{top}/github/$name.git" && git remote add origin "{top}/github/$name.git" && git push -q -u origin main"#,
        top = top.display()
    )
}

#[tokio::test]
async fn e28_a_new_project_with_no_login_is_a_folder_with_git_and_one_commit() {
    let w = world("echo 'gh must not run' >&2; exit 9");
    let created = create_project(&w.context, "alpha", None, true, &w.projects, "", &git_env())
        .await
        .expect("create");
    let main = w.projects.join("alpha");
    assert_eq!(created.github_error, None);
    assert_eq!(
        (
            created.project.name.as_str(),
            created.project.kind,
            created.project.origin_url.as_str()
        ),
        ("alpha", ProjectKind::Git, "")
    );
    assert_eq!(created.project.settings.base_branch, "main");
    assert_eq!(std::fs::read_to_string(main.join("README.md")).expect("read"), "# alpha\n");
    assert_eq!(git(&main, &["branch", "--show-current"]).trim(), "main");
    assert_eq!(git(&main, &["log", "--format=%s"]).trim(), "First commit");
    assert_eq!(git(&main, &["status", "--porcelain"]).trim(), "");
    assert!(
        w.context
            .store
            .lock()
            .expect("lock")
            .project(&created.project.project_id)
            .expect("read")
            .is_some()
    );
}

#[tokio::test]
async fn e28_with_a_login_the_repository_is_made_and_pushed() {
    let mut w = world("exit 1");
    w.context.tools = common::tools(&w.top, &gh_script(&w.top));
    let mut login = git_env();
    login.push(("GH_CONFIG_DIR".into(), w.top.join("login").display().to_string()));
    for (name, private, flag) in [("alpha", true, "--private"), ("beta", false, "--public")] {
        let created = create_project(&w.context, name, Some(&login), private, &w.projects, "", &git_env())
            .await
            .expect("create");
        assert_eq!(created.github_error, None);
        assert_eq!(
            created.project.origin_url,
            w.top.join(format!("github/{name}.git")).to_str().expect("utf-8")
        );
        let pushed = git(&w.top.join(format!("github/{name}.git")), &["log", "--format=%s", "main"]);
        assert_eq!(pushed.trim(), "First commit");
        let log = std::fs::read_to_string(w.top.join("gh.log")).expect("log");
        let line = log.lines().last().expect("a line");
        assert_eq!(
            line,
            format!(
                "repo create {name} --source . --push {flag} | {} | {}",
                w.projects.join(name).display(),
                w.top.join("login").display()
            )
        );
    }
}

#[tokio::test]
async fn e28_when_github_refuses_the_local_project_stays() {
    let mut w = world("exit 1");
    w.context.tools = common::tools(&w.top, &gh_script(&w.top));
    let created = create_project(&w.context, "taken", Some(&git_env()), true, &w.projects, "", &git_env())
        .await
        .expect("the local part worked");
    let reason = created.github_error.expect("what gh said");
    assert!(reason.contains("Name already exists"), "{reason}");
    assert_eq!(created.project.origin_url, "");
    assert!(w.projects.join("taken/README.md").is_file());
    assert_eq!(w.context.store.lock().expect("lock").projects().expect("list").len(), 1);
}

#[tokio::test]
async fn e28_what_is_refused_touches_nothing() {
    let w = world("exit 1");
    for bad in ["", ".", "..", ".hidden", "-x", "a/b", "a b", "naïve", &"a".repeat(65)] {
        let error = create_project(&w.context, bad, None, true, &w.projects, "", &git_env())
            .await
            .expect_err(bad);
        assert_eq!(error.code, ErrorCode::InvalidArgument, "{bad:?}");
    }
    assert!(!w.projects.exists() || std::fs::read_dir(&w.projects).expect("list").count() == 0);

    std::fs::create_dir_all(w.projects.join("there")).expect("folder");
    std::fs::write(w.projects.join("there/mine.txt"), "x").expect("write");
    let error = create_project(&w.context, "there", None, true, &w.projects, "", &git_env())
        .await
        .expect_err("exists");
    assert_eq!(error.code, ErrorCode::AlreadyExists);
    assert!(w.projects.join("there/mine.txt").is_file() && !w.projects.join("there/.git").exists());

    // git that fails: the new folder is removed.
    let mut broken = w.context.clone();
    broken.tools.git = w.top.join("no-such-git");
    let error = create_project(&broken, "gone", None, true, &w.projects, "", &git_env())
        .await
        .expect_err("git cannot run");
    assert_eq!(error.code, ErrorCode::ToolFailed);
    assert!(!w.projects.join("gone").exists());
}

#[tokio::test]
async fn e28_a_folder_that_would_be_refused_is_never_made() {
    let mut w = world("echo 'gh must not run' >&2; exit 9");
    w.context.documents_synced = true;
    let projects = w.top.join("home/Documents/Code");
    let error = create_project(&w.context, "alpha", None, true, &projects, "", &git_env())
        .await
        .expect_err("iCloud");
    assert_eq!(error.code, ErrorCode::FailedPrecondition);
    assert!(!projects.join("alpha").exists());
    w.context.documents_synced = false;
    let error = create_project(
        &w.context,
        "alpha",
        None,
        true,
        &w.projects,
        "00000000-0000-4000-8000-00000000dead",
        &git_env(),
    )
    .await
    .expect_err("no organization");
    assert_eq!(error.code, ErrorCode::NotFound);
    assert!(!w.projects.join("alpha").exists());
}
