//! Card E28. `create_project`: a new folder with git, a first commit and,
//! with a login, a GitHub repository (CONTRACTS-2.md sections 3.1 and 5.1).

use std::path::Path;
use std::sync::MutexGuard;

use bastion_core::EngineError;
use bastion_core::limits::TOOL_TIMEOUT;
use bastion_protocol::pb;
use bastion_store::{ProjectRow, Store};

use crate::SharedStore;
use crate::add_open::{AddContext, check_main_folder, open_project};
use crate::git::Env;
use crate::tools::run;

/// What `create_project` gives back.
#[derive(Debug, Clone, PartialEq)]
pub struct Created {
    pub project: ProjectRow,
    /// Set when the local project was made and `gh repo create` failed: what
    /// `gh` said.
    pub github_error: Option<String>,
}

/// Makes `<projects_folder>/<name>` and registers it. In this order:
///
/// 1. `INVALID_ARGUMENT` for a name that breaks the rule of a project
///    folder name (3.1).
/// 2. The organization exists (`NOT_FOUND`), and
///    `crate::add_open::check_main_folder` allows the target folder.
/// 3. The projects folder is made when it is missing. Then the target
///    folder is made with ONE call that fails when something is there
///    (`std::fs::create_dir`): `ALREADY_EXISTS`, and nothing is touched.
/// 4. `git init -q -b main`, the file `README.md` with the one line
///    `# <name>` and a line end, `git add README.md`, and a commit with the
///    message "First commit". git runs with `env`. When one of them fails,
///    the folder of step 3 is removed.
/// 5. With `login_env`: `gh repo create <name> --source . --push` with
///    `--private` or `--public`, in the new folder, with that environment.
///    When it fails, the local folder stays and `github_error` is set.
/// 6. `open_project`. The origin of the project is what git says then: none
///    when `gh` made no repository, the new one when only the push failed.
///    When `open_project` fails, the folder of step 3 is removed.
pub async fn create_project(
    context: &AddContext,
    name: &str,
    login_env: Option<&crate::git::Env>,
    private: bool,
    projects_folder: &Path,
    organization_id: &str,
    env: &crate::git::Env,
) -> Result<Created, EngineError> {
    // 1. The name.
    if !valid_name(name) {
        return Err(EngineError::invalid(format!("{name:?} is not a project folder name")));
    }

    // 2. The organization and the rules of the target folder.
    let target = projects_folder.join(name);
    let organization_id = organization(context, organization_id)?;
    check_main_folder(context, &target)?;

    // 3. The projects folder, then the target with ONE call. From here the
    //    target is ours, and any later failure removes it.
    std::fs::create_dir_all(projects_folder).map_err(|error| EngineError::internal("create the projects folder", error))?;
    std::fs::create_dir(&target).map_err(|error| {
        if error.kind() == std::io::ErrorKind::AlreadyExists {
            EngineError::new(
                pb::ErrorCode::AlreadyExists,
                format!("the folder {} is already there", target.display()),
            )
        } else {
            EngineError::internal("create the project folder", error)
        }
    })?;

    // 4. git and the first commit.
    if let Err(error) = make_repository(context, &target, name, env).await {
        remove_folder(&target);
        return Err(error);
    }

    // 5. The GitHub repository with a login. A failure is kept, not returned:
    //    the local project stays.
    let github_error = match login_env {
        Some(login) => create_repository(context, &target, name, login, private).await,
        None => None,
    };

    // 6. Register the project.
    let project = match open_project(context, &target, &organization_id, env).await {
        Ok(project) => project,
        Err(error) => {
            remove_folder(&target);
            return Err(error);
        }
    };

    Ok(Created { project, github_error })
}

/// The rule of CONTRACTS-2.md 3.1 for a project folder name: 1 to 64
/// characters of `[A-Za-z0-9._-]`, not `.` or `..`, and not starting with a
/// dot or a hyphen.
fn valid_name(name: &str) -> bool {
    if name.is_empty() || name.chars().count() > 64 {
        return false;
    }
    if name == "." || name == ".." {
        return false;
    }
    if name.starts_with('.') || name.starts_with('-') {
        return false;
    }
    name.chars().all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | '-'))
}

/// The ID of the organization: `organization_id`, or the first one of the
/// store when it is empty. `NOT_FOUND` when it does not exist.
fn organization(context: &AddContext, organization_id: &str) -> Result<String, EngineError> {
    let guard = lock(&context.store)?;
    if organization_id.is_empty() {
        return guard.first_organization_id().map_err(EngineError::from);
    }
    if guard.organization(organization_id).map_err(EngineError::from)?.is_none() {
        return Err(EngineError::not_found(format!("no organization {organization_id}")));
    }
    Ok(organization_id.to_string())
}

/// `git init`, the `README.md` with one line, `git add` and the first commit,
/// each its own run in `target` with `env`.
async fn make_repository(context: &AddContext, target: &Path, name: &str, env: &Env) -> Result<(), EngineError> {
    run(&context.tools.git, &["init", "-q", "-b", "main"], target, env, TOOL_TIMEOUT)
        .await?
        .ok("git init")?;
    std::fs::write(target.join("README.md"), format!("# {name}\n")).map_err(|error| EngineError::internal("write README.md", error))?;
    run(&context.tools.git, &["add", "README.md"], target, env, TOOL_TIMEOUT)
        .await?
        .ok("git add README.md")?;
    run(
        &context.tools.git,
        &["commit", "-q", "-m", "First commit"],
        target,
        env,
        TOOL_TIMEOUT,
    )
    .await?
    .ok("git commit")?;
    Ok(())
}

/// `gh repo create <name> --source . --push` with `--private` or `--public`,
/// in `target` with the environment of the login. `Some` holds what `gh`
/// said when it failed.
async fn create_repository(context: &AddContext, target: &Path, name: &str, login: &Env, private: bool) -> Option<String> {
    let visibility = if private { "--private" } else { "--public" };
    let args = ["repo", "create", name, "--source", ".", "--push", visibility];
    match run(&context.tools.gh, &args, target, login, TOOL_TIMEOUT).await {
        Ok(outcome) => outcome.ok("gh repo create").err().map(|error| error.message),
        Err(error) => Some(error.message),
    }
}

/// Removes the folder that this call made in step 3. A failure is logged, not
/// dropped.
fn remove_folder(folder: &Path) {
    if let Err(error) = std::fs::remove_dir_all(folder) {
        tracing::warn!(%error, folder = %folder.display(), "the new project folder could not be removed");
    }
}

/// Locks the store for one call. A poisoned lock is `INTERNAL`.
fn lock(store: &SharedStore) -> Result<MutexGuard<'_, Store>, EngineError> {
    store
        .lock()
        .map_err(|_| EngineError::new(pb::ErrorCode::Internal, "the store lock is poisoned"))
}

#[cfg(test)]
mod tests {
    use std::os::unix::fs::PermissionsExt;
    use std::path::{Path, PathBuf};
    use std::process::Command;
    use std::sync::{Arc, Mutex};

    use super::*;
    use crate::tools::Tools;

    fn git_env() -> Vec<(String, String)> {
        [
            ("GIT_CONFIG_GLOBAL", "/dev/null"),
            ("GIT_CONFIG_NOSYSTEM", "1"),
            ("GIT_AUTHOR_NAME", "Test"),
            ("GIT_AUTHOR_EMAIL", "test@example.com"),
            ("GIT_COMMITTER_NAME", "Test"),
            ("GIT_COMMITTER_EMAIL", "test@example.com"),
        ]
        .into_iter()
        .map(|(key, value)| (key.to_string(), value.to_string()))
        .collect()
    }

    fn git_program() -> PathBuf {
        ["/usr/bin/git", "/opt/homebrew/bin/git", "/usr/local/bin/git"]
            .iter()
            .map(PathBuf::from)
            .find(|path| path.is_file())
            .expect("git is installed")
    }

    fn git(folder: &Path, args: &[&str]) -> String {
        let output = Command::new(git_program())
            .args(args)
            .current_dir(folder)
            .envs(git_env())
            .output()
            .expect("git runs");
        assert!(output.status.success(), "git {args:?}: {}", String::from_utf8_lossy(&output.stderr));
        String::from_utf8_lossy(&output.stdout).to_string()
    }

    fn world(gh: &str) -> (tempfile::TempDir, AddContext, PathBuf) {
        let dir = tempfile::tempdir().expect("temp dir");
        let top = std::fs::canonicalize(dir.path()).expect("resolve");
        let (root, home) = (top.join("root"), top.join("home"));
        for folder in [&root, &home] {
            std::fs::create_dir_all(folder).expect("folder");
        }
        let store = Store::open_in_memory(1_000).expect("store");
        let gh_path = top.join("fake-gh");
        std::fs::write(&gh_path, format!("#!/bin/sh\n{gh}\n")).expect("script");
        std::fs::set_permissions(&gh_path, std::fs::Permissions::from_mode(0o755)).expect("mode");
        let context = AddContext {
            store: Arc::new(Mutex::new(store)),
            tools: Tools {
                git: git_program(),
                gh: gh_path,
            },
            root,
            home,
            documents_synced: false,
            desktop_synced: false,
            now_ms: 5_000,
        };
        (dir, context, top)
    }

    #[tokio::test]
    async fn e28_a_name_of_exactly_64_characters_is_a_project() {
        let (_dir, context, top) = world("exit 1");
        let name = "a".repeat(64);
        let created = create_project(&context, &name, None, true, &top.join("home/Code"), "", &git_env())
            .await
            .expect("create");
        assert_eq!(created.project.name, name);
        assert!(top.join("home/Code").join(&name).join(".git").exists());
    }

    #[tokio::test]
    async fn e28_the_first_commit_has_exactly_one_file() {
        let (_dir, context, top) = world("exit 1");
        create_project(&context, "alpha", None, true, &top.join("home/Code"), "", &git_env())
            .await
            .expect("create");
        let main = top.join("home/Code/alpha");
        assert_eq!(git(&main, &["ls-tree", "--name-only", "HEAD"]).trim(), "README.md");
        assert_eq!(git(&main, &["log", "--format=%H"]).trim().lines().count(), 1);
    }

    #[tokio::test]
    async fn e28_when_open_project_fails_the_new_folder_is_removed() {
        let (_dir, context, top) = world("exit 1");
        let projects = top.join("home/Code");
        std::fs::create_dir_all(&projects).expect("projects");
        let target = projects.join("alpha");
        let main_path = std::fs::canonicalize(&projects)
            .expect("resolve")
            .join("alpha")
            .to_str()
            .expect("utf-8")
            .to_string();
        {
            let guard = lock(&context.store).expect("lock");
            guard
                .insert_project(&ProjectRow {
                    project_id: "p1".to_string(),
                    name: "alpha".to_string(),
                    organization_id: guard.first_organization_id().expect("org"),
                    kind: pb::ProjectKind::Git,
                    origin_url: String::new(),
                    main_path,
                    settings: crate::project_file::defaults("main"),
                    branch_prefix: String::new(),
                    created_ms: 1,
                    chief: false,
                })
                .expect("insert");
        }
        let error = create_project(&context, "alpha", None, true, &projects, "", &git_env())
            .await
            .expect_err("open_project fails");
        assert_eq!(error.code, pb::ErrorCode::AlreadyExists);
        assert!(!target.exists(), "the new folder was removed");
    }

    #[tokio::test]
    async fn e28_an_organization_that_does_not_exist_leaves_no_folder() {
        let (_dir, context, top) = world("exit 1");
        let projects = top.join("home/Code");
        let error = create_project(
            &context,
            "alpha",
            None,
            true,
            &projects,
            "00000000-0000-4000-8000-00000000dead",
            &git_env(),
        )
        .await
        .expect_err("no organization");
        assert_eq!(error.code, pb::ErrorCode::NotFound);
        assert!(!projects.join("alpha").exists());
    }
}
