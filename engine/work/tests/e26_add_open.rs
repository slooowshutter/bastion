//! Acceptance tests of card E26: `open_project`. CONTRACTS-2.md sections
//! 3.2, 5.1 and 5.4. They need the store cards E15, E16 and E17, the project
//! file (E22), git (E23) and folders (E24).

mod common;

use bastion_protocol::pb::{ErrorCode, ProjectKind, WorkspaceState};
use bastion_work::add_open::{check_main_folder, open_project};
use common::{git, git_env, repo, with_origin, world, write};

#[tokio::test]
async fn e26_a_git_folder_becomes_a_project_with_its_defaults() {
    let w = world("exit 1");
    let main = w.top.join("home/Code/alpha");
    repo(&main);
    with_origin(&main, &w.top.join("origin.git"));
    git(&main, &["checkout", "-q", "-b", "develop"]);
    let row = open_project(&w.context, &main, "", &git_env()).await.expect("open");
    assert_eq!(row.name, "alpha");
    assert_eq!(row.kind, ProjectKind::Git);
    assert_eq!(row.main_path, main.to_str().expect("utf-8"));
    assert_eq!(row.origin_url, w.top.join("origin.git").to_str().expect("utf-8"));
    assert_eq!(row.settings.base_branch, "develop", "the branch of HEAD when the project is added");
    assert_eq!(row.settings.copy_list, [".env*"]);
    assert_eq!(row.created_ms, 5_000);
    let store = w.context.store.lock().expect("lock");
    assert_eq!(row.organization_id, store.first_organization_id().expect("first"));
    assert_eq!(store.project(&row.project_id).expect("read"), Some(row.clone()));
    assert!(
        store.workspaces_of(&row.project_id).expect("list").is_empty(),
        "a git project starts with no workspace"
    );
}

#[tokio::test]
async fn e26_a_plain_folder_gets_its_one_workspace() {
    let w = world("exit 1");
    let main = w.top.join("home/notes");
    write(&main.join("todo.txt"), "x\n");
    let row = open_project(&w.context, &main, "", &git_env()).await.expect("open");
    assert_eq!(row.kind, ProjectKind::Folder);
    assert_eq!((row.origin_url.as_str(), row.settings.base_branch.as_str()), ("", "main"));
    assert!(!main.join(".git").exists(), "the engine adds no git");
    let store = w.context.store.lock().expect("lock");
    let workspaces = store.workspaces_of(&row.project_id).expect("list");
    assert_eq!(workspaces.len(), 1);
    let only = &workspaces[0];
    assert_eq!(
        (only.name.as_str(), only.branch.as_str(), only.port_base, only.state),
        ("notes", "", 0, WorkspaceState::Ready as i32)
    );
}

#[tokio::test]
async fn e26_the_project_file_gives_the_settings() {
    let w = world("exit 1");
    let main = w.top.join("home/Code/beta");
    repo(&main);
    write(
        &main.join("bastion.json"),
        r#"{"copyList": ["a.env"], "sharedFolders": ["data"], "setupCommand": "make"}"#,
    );
    let row = open_project(&w.context, &main, "", &git_env()).await.expect("open");
    assert_eq!(row.settings.copy_list, ["a.env"]);
    assert_eq!(row.settings.shared_folders, ["data"]);
    assert_eq!(row.settings.setup_command, "make");
    assert_eq!(row.settings.base_branch, "main", "the file names no branch: the branch of HEAD");

    // A broken file does not stop the project: it gets the defaults.
    let broken = w.top.join("home/Code/gamma");
    repo(&broken);
    write(&broken.join("bastion.json"), "{ not json");
    let row = open_project(&w.context, &broken, "", &git_env()).await.expect("open");
    assert_eq!(row.settings.copy_list, [".env*"]);
}

#[tokio::test]
async fn e26_what_is_refused() {
    let w = world("exit 1");
    let env = git_env();
    let main = w.top.join("home/Code/alpha");
    repo(&main);
    let first = open_project(&w.context, &main, "", &env).await.expect("open");

    let code = |result: Result<_, bastion_core::EngineError>| result.map(|_: bastion_store::ProjectRow| ()).expect_err("refused").code;
    assert_eq!(code(open_project(&w.context, &main, "", &env).await), ErrorCode::AlreadyExists);
    // The same folder through a link is the same folder.
    std::os::unix::fs::symlink(&main, w.top.join("link")).expect("link");
    assert_eq!(
        code(open_project(&w.context, &w.top.join("link"), "", &env).await),
        ErrorCode::AlreadyExists
    );
    assert_eq!(
        code(open_project(&w.context, &w.top.join("gone"), "", &env).await),
        ErrorCode::NotFound
    );
    write(&w.top.join("file"), "x");
    assert_eq!(
        code(open_project(&w.context, &w.top.join("file"), "", &env).await),
        ErrorCode::NotFound
    );
    let inside = w.context.root.join("w/some-workspace");
    std::fs::create_dir_all(&inside).expect("folder");
    assert_eq!(
        code(open_project(&w.context, &inside, "", &env).await),
        ErrorCode::FailedPrecondition
    );
    assert_eq!(
        code(open_project(&w.context, &w.context.root, "", &env).await),
        ErrorCode::FailedPrecondition
    );
    let other = w.top.join("home/Code/other");
    repo(&other);
    assert_eq!(
        code(open_project(&w.context, &other, "00000000-0000-4000-8000-000000000000", &env).await),
        ErrorCode::NotFound
    );

    // iCloud: Documents is synced on this host.
    let mut synced = w.context.clone();
    synced.documents_synced = true;
    let in_documents = w.top.join("home/Documents/Code/delta");
    repo(&in_documents);
    let error = open_project(&synced, &in_documents, "", &env).await.expect_err("iCloud");
    assert_eq!(error.code, ErrorCode::FailedPrecondition);
    open_project(&w.context, &in_documents, "", &env)
        .await
        .expect("with the setting off, the same folder is fine");

    // A second folder with the same name gets a number.
    let twin = w.top.join("home/Other/alpha");
    repo(&twin);
    let second = open_project(&w.context, &twin, &first.organization_id, &env).await.expect("open");
    assert_eq!(second.name, "alpha 2");
}

#[test]
fn e26_the_rules_of_a_main_folder_hold_for_a_folder_that_is_not_there_yet() {
    let w = world("exit 1");
    // Clone and create ask before they make the folder.
    check_main_folder(&w.context, &w.projects.join("not-yet")).expect("a new folder in the projects folder");
    check_main_folder(&w.context, &w.top.join("a/b/c/not-yet")).expect("no part of it exists");
    assert_eq!(
        check_main_folder(&w.context, &w.context.root.join("w/x"))
            .expect_err("inside the root")
            .code,
        ErrorCode::FailedPrecondition
    );
    assert_eq!(
        check_main_folder(&w.context, &w.context.root).expect_err("the root").code,
        ErrorCode::FailedPrecondition
    );
    let mut synced = w.context.clone();
    synced.documents_synced = true;
    let error = check_main_folder(&synced, &w.top.join("home/Documents/Code/not-yet")).expect_err("iCloud");
    assert_eq!(error.code, ErrorCode::FailedPrecondition);
    assert!(error.message.contains("Desktop & Documents"), "{}", error.message);
    // A link into the root is the root.
    std::os::unix::fs::symlink(&w.context.root, w.top.join("sneaky")).expect("link");
    assert_eq!(
        check_main_folder(&w.context, &w.top.join("sneaky/w/x"))
            .expect_err("through a link")
            .code,
        ErrorCode::FailedPrecondition
    );
}

#[tokio::test]
async fn e26_a_long_folder_name_is_cut() {
    let w = world("exit 1");
    let long = "n".repeat(80);
    let main = w.top.join("home").join(&long);
    write(&main.join("file"), "x");
    let row = open_project(&w.context, &main, "", &git_env()).await.expect("open");
    assert_eq!(row.name, "n".repeat(64));
    let twin = w.top.join("other").join(&long);
    write(&twin.join("file"), "x");
    let second = open_project(&w.context, &twin, "", &git_env()).await.expect("open");
    assert_eq!(
        second.name,
        format!("{} 2", "n".repeat(62)),
        "the number fits inside the 64 characters"
    );
}
