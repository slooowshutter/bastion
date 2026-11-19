//! Card E27. `list_repos` and `clone_project` (CONTRACTS-2.md sections
//! 3.1 and 5.1). `gh` does the work, with the environment of a login.

use std::path::Path;

use pitwall_core::EngineError;
use pitwall_core::limits::{CLONE_TIMEOUT, REPO_LIST_MAX, TOOL_TIMEOUT};
use pitwall_protocol::pb::{self, ErrorCode};
use pitwall_store::ProjectRow;

use crate::add_open::AddContext;
use crate::tools::{Tools, run};

/// True when `part` is one part of a repository name by the rule of 3.1:
/// 1 to 100 characters of `[A-Za-z0-9._-]`, not `.` or `..`, not starting
/// with `-`. An empty owner is fine for `list_repos` and checked elsewhere.
pub(crate) fn part_ok(part: &str) -> bool {
    let len = part.chars().count();
    if len == 0 || len > 100 {
        return false;
    }
    if part == "." || part == ".." || part.starts_with('-') {
        return false;
    }
    part.chars().all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | '-'))
}

/// The rule of 3.1 for a repository `owner/name`. `INVALID_ARGUMENT` when it
/// breaks. The caller gets the name (the part after the `/`).
fn check_repo(repo: &str) -> Result<&str, EngineError> {
    let mut parts = repo.split('/');
    let (Some(owner), Some(name), None) = (parts.next(), parts.next(), parts.next()) else {
        return Err(EngineError::invalid(format!(
            "the repository {repo:?} is not exactly two parts with one /"
        )));
    };
    if !part_ok(owner) || !part_ok(name) {
        return Err(EngineError::invalid(format!(
            "the repository {repo:?} has a part that breaks the rule of 3.1"
        )));
    }
    Ok(name)
}

/// The repositories that the login can clone:
/// `gh repo list [owner] --limit <REPO_LIST_MAX> --json nameWithOwner,description,isPrivate`,
/// in the order of `gh`. `owner` is left out when it is empty (the user of
/// the login). Else it must be one part of a repository name by the rule of
/// 3.1: `INVALID_ARGUMENT` when it is not. `is_project` gets "owner/name"
/// and says if a project of this host has that repository.
pub async fn list_repos(
    tools: &Tools,
    login_env: &crate::git::Env,
    cwd: &Path,
    owner: &str,
    is_project: &(dyn Fn(&str) -> bool + Sync),
) -> Result<Vec<pb::Repo>, EngineError> {
    if !owner.is_empty() && !part_ok(owner) {
        return Err(EngineError::invalid(format!(
            "the owner {owner:?} is not one part of a repository name"
        )));
    }
    let limit = REPO_LIST_MAX.to_string();
    let mut args = vec!["repo", "list"];
    if !owner.is_empty() {
        args.push(owner);
    }
    args.push("--limit");
    args.push(limit.as_str());
    args.push("--json");
    args.push("nameWithOwner,description,isPrivate");
    let outcome = run(&tools.gh, &args, cwd, login_env, TOOL_TIMEOUT).await?.ok("gh repo list")?;
    repos_of(&outcome.stdout, is_project)
}

/// The `Vec<Repo>` of the JSON answer of `gh repo list`. `TOOL_FAILED` with a
/// short reason when it does not parse. A missing `description` is empty.
fn repos_of(stdout: &str, is_project: &dyn Fn(&str) -> bool) -> Result<Vec<pb::Repo>, EngineError> {
    let value: serde_json::Value = serde_json::from_str(stdout)
        .map_err(|error| EngineError::new(ErrorCode::ToolFailed, format!("gh repo list gave no JSON: {error}")))?;
    let items = value
        .as_array()
        .ok_or_else(|| EngineError::new(ErrorCode::ToolFailed, "gh repo list gave JSON that is not a list"))?;
    let mut repos = Vec::with_capacity(items.len());
    for item in items {
        let object = item
            .as_object()
            .ok_or_else(|| EngineError::new(ErrorCode::ToolFailed, "an entry of gh repo list is not an object"))?;
        let name_with_owner = object
            .get("nameWithOwner")
            .and_then(|field| field.as_str())
            .ok_or_else(|| EngineError::new(ErrorCode::ToolFailed, "an entry of gh repo list has no nameWithOwner"))?
            .to_string();
        let description = object
            .get("description")
            .and_then(|field| field.as_str())
            .unwrap_or_default()
            .to_string();
        let private = object.get("isPrivate").and_then(|field| field.as_bool()).unwrap_or(false);
        let is_project = is_project(&name_with_owner);
        repos.push(pb::Repo {
            name_with_owner,
            description,
            private,
            is_project,
        });
    }
    Ok(repos)
}

/// Clones `repo` ("owner/name") into `<projects_folder>/<name>` and
/// registers it with `crate::add_open::open_project`. In this order:
///
/// 1. `INVALID_ARGUMENT` for a repo that breaks the rule of 3.1.
/// 2. The organization exists (`NOT_FOUND`), and
///    `crate::add_open::check_main_folder` allows the target folder. So a
///    clone of half an hour never lands in a place that is then refused.
/// 3. The projects folder is made when it is missing. Then the target
///    folder is made with ONE call that fails when something is there
///    (`std::fs::create_dir`): `ALREADY_EXISTS`, and nothing is touched. Two
///    clones of the same repository at the same time: one of them gets
///    `ALREADY_EXISTS` here, and it never removes the folder of the other.
/// 4. `gh repo clone <repo> <folder>` with `login_env` and `CLONE_TIMEOUT`.
/// 5. `open_project`.
/// 6. When step 4 or 5 fails: the folder that step 3 made is removed, and
///    the error is passed on (`TOOL_FAILED` for the clone).
pub async fn clone_project(
    context: &AddContext,
    login_env: &crate::git::Env,
    repo: &str,
    projects_folder: &Path,
    organization_id: &str,
) -> Result<ProjectRow, EngineError> {
    // 1. The repository text.
    let name = check_repo(repo)?;
    let target = projects_folder.join(name);

    // 2. The organization, then the rules of a main folder: before the disk
    // is touched and before `gh` runs.
    {
        let guard = context
            .store
            .lock()
            .map_err(|_| EngineError::new(ErrorCode::Internal, "the store lock is poisoned"))?;
        if organization_id.is_empty() {
            guard.first_organization_id().map_err(EngineError::from)?;
        } else if guard.organization(organization_id).map_err(EngineError::from)?.is_none() {
            return Err(EngineError::not_found(format!("no organization {organization_id}")));
        }
    }
    crate::add_open::check_main_folder(context, &target)?;

    // 3. The projects folder, then the target with ONE call.
    std::fs::create_dir_all(projects_folder).map_err(|error| EngineError::internal("make the projects folder", error))?;
    std::fs::create_dir(&target).map_err(|error| {
        if error.kind() == std::io::ErrorKind::AlreadyExists {
            EngineError::new(ErrorCode::AlreadyExists, format!("the folder {} already exists", target.display()))
        } else {
            EngineError::internal("make the folder of the clone", error)
        }
    })?;

    // 4. `gh repo clone <repo> <folder>` in the projects folder.
    let folder_text = target.to_string_lossy().into_owned();
    let outcome = match run(
        &context.tools.gh,
        &["repo", "clone", repo, folder_text.as_str()],
        projects_folder,
        login_env,
        CLONE_TIMEOUT,
    )
    .await
    {
        Ok(outcome) => outcome.ok("gh repo clone"),
        Err(error) => Err(error),
    };
    if let Err(error) = outcome {
        remove_target(&target);
        return Err(error);
    }

    // A clone that ended with status 0 must have left a git repository.
    if std::fs::symlink_metadata(target.join(".git")).is_err() {
        remove_target(&target);
        return Err(EngineError::new(
            ErrorCode::ToolFailed,
            format!("gh repo clone {repo} left no git repository in {}", target.display()),
        ));
    }

    // 5. Register the project.
    match crate::add_open::open_project(context, &target, organization_id, login_env).await {
        Ok(row) => Ok(row),
        Err(error) => {
            remove_target(&target);
            Err(error)
        }
    }
}

/// Removes the target folder that step 3 made. A failure is logged with its
/// cause, because the caller already has the real error in hand.
fn remove_target(target: &Path) {
    if let Err(error) = std::fs::remove_dir_all(target) {
        tracing::warn!(%error, folder = %target.display(), "the folder of a failed clone could not be removed");
    }
}

#[cfg(test)]
mod tests {
    use std::os::unix::fs::PermissionsExt;
    use std::path::PathBuf;
    use std::sync::{Arc, Mutex};

    use pitwall_store::Store;

    use super::*;

    fn git_program() -> PathBuf {
        ["/usr/bin/git", "/opt/homebrew/bin/git", "/usr/local/bin/git"]
            .iter()
            .map(PathBuf::from)
            .find(|path| path.is_file())
            .expect("git is installed")
    }

    fn login_env() -> Vec<(String, String)> {
        vec![("GH_CONFIG_DIR".to_string(), "/tmp/pitwall-e27".to_string())]
    }

    /// A shell script in the place of `gh`.
    fn fake_tools(folder: &Path, gh_script: &str) -> Tools {
        let gh = folder.join("fake-gh");
        std::fs::write(&gh, format!("#!/bin/sh\n{gh_script}\n")).expect("script");
        std::fs::set_permissions(&gh, std::fs::Permissions::from_mode(0o755)).expect("mode");
        Tools { git: git_program(), gh }
    }

    /// A store in memory, a root, a home folder and a projects folder under
    /// one temp folder.
    fn world(gh_script: &str) -> (tempfile::TempDir, PathBuf, AddContext, PathBuf) {
        let dir = tempfile::tempdir().expect("temp dir");
        let top = std::fs::canonicalize(dir.path()).expect("resolve");
        let root = top.join("root");
        let home = top.join("home");
        for folder in [&root, &home] {
            std::fs::create_dir_all(folder).expect("folder");
        }
        let projects = home.join("Code");
        let store = Store::open_in_memory(1_000).expect("store");
        let context = AddContext {
            store: Arc::new(Mutex::new(store)),
            tools: fake_tools(&top, gh_script),
            root,
            home,
            documents_synced: false,
            desktop_synced: false,
            now_ms: 5_000,
        };
        (dir, top, context, projects)
    }

    #[tokio::test]
    async fn e27_a_repository_with_no_description_key_gets_an_empty_description() {
        let dir = tempfile::tempdir().expect("temp dir");
        let top = std::fs::canonicalize(dir.path()).expect("resolve");
        let tools = fake_tools(&top, r#"echo '[{"nameWithOwner":"acme/alpha","isPrivate":true}]'"#);
        let repos = list_repos(&tools, &login_env(), &top, "", &|_| false).await.expect("list");
        assert_eq!(repos.len(), 1);
        assert_eq!(repos[0].name_with_owner, "acme/alpha");
        assert_eq!(repos[0].description, "");
        assert!(repos[0].private);
        assert!(!repos[0].is_project);
    }

    #[tokio::test]
    async fn e27_a_clone_that_leaves_an_empty_folder_is_an_error_and_the_folder_goes() {
        let (_dir, _top, context, projects) = world("exit 0");
        let error = clone_project(&context, &login_env(), "acme/alpha", &projects, "")
            .await
            .expect_err("an empty clone");
        assert_eq!(error.code, ErrorCode::ToolFailed);
        assert!(!projects.join("alpha").exists(), "the empty folder is removed");
        assert!(context.store.lock().expect("lock").projects().expect("list").is_empty());
    }

    #[tokio::test]
    async fn e27_a_projects_folder_that_is_a_file_is_an_error_and_removes_nothing() {
        let (_dir, top, context, _projects) = world("exit 0");
        let file = top.join("a-file");
        std::fs::write(&file, "not a folder").expect("write");
        let error = clone_project(&context, &login_env(), "acme/alpha", &file, "")
            .await
            .expect_err("a file");
        assert_eq!(error.code, ErrorCode::Internal);
        assert!(file.is_file(), "nothing is removed");
    }
}
