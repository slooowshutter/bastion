//! Card E28. `create_project`: a new folder with git, a first commit and,
//! with a login, a GitHub repository (CONTRACTS-2.md sections 3.1 and 5.1).

// The stubs do not use their arguments. Card E28 removes this line.
#![allow(unused_variables)]
use std::path::Path;

use pitwall_core::{EngineError, not_built};
use pitwall_store::ProjectRow;

use crate::add_open::AddContext;

/// What `create_project` gives back.
#[derive(Debug, Clone, PartialEq)]
pub struct Created {
    pub project: ProjectRow,
    /// Set when the local project was made and GitHub refused the
    /// repository: what `gh` said. The project is registered with no origin.
    pub github_error: Option<String>,
}

/// Makes `<projects_folder>/<name>` and registers it.
///
/// - `INVALID_ARGUMENT` for a name that breaks the rule of a project
///   folder name (3.1).
/// - `ALREADY_EXISTS` when the folder exists. Nothing is touched.
/// - `git init -b main`, the file `README.md` with the one line
///   `# <name>` and a line end, `git add README.md`, and a commit with the
///   message "First commit". git runs with `env`.
/// - With `login_env`: `gh repo create <name> --source . --push` with
///   `--private` or `--public`, in the new folder, with that environment.
///   When it fails, the local folder stays and `github_error` is set.
/// - Then `crate::add_open::open_project`.
/// - When a step before `gh` fails, the new folder is removed.
pub async fn create_project(
    context: &AddContext,
    name: &str,
    login_env: Option<&crate::git::Env>,
    private: bool,
    projects_folder: &Path,
    organization_id: &str,
    env: &crate::git::Env,
) -> Result<Created, EngineError> {
    not_built("E28")
}
