//! Card E27. `list_repos` and `clone_project` (CONTRACTS-2.md sections
//! 3.1 and 5.1). `gh` does the work, with the environment of a login.

// The stubs do not use their arguments. Card E27 removes this line.
#![allow(unused_variables)]
use std::path::Path;

use pitwall_core::{EngineError, not_built};
use pitwall_protocol::pb;
use pitwall_store::ProjectRow;

use crate::add_open::AddContext;
use crate::tools::Tools;

/// The repositories that the login can clone:
/// `gh repo list --limit <REPO_LIST_MAX> --json nameWithOwner,description,isPrivate`,
/// in the order of `gh`. `is_project` gets "owner/name" and says if a
/// project of this host has that repository.
pub async fn list_repos(
    tools: &Tools,
    login_env: &crate::git::Env,
    cwd: &Path,
    is_project: &dyn Fn(&str) -> bool,
) -> Result<Vec<pb::Repo>, EngineError> {
    not_built("E27")
}

/// Clones `repo` ("owner/name") into `<projects_folder>/<name>` and
/// registers it with `crate::add_open::open_project`.
///
/// - `INVALID_ARGUMENT` for a repo that breaks the rule of 3.1.
/// - `ALREADY_EXISTS` when the folder exists. Nothing is touched.
/// - The projects folder is made when it is missing.
/// - `gh repo clone <repo> <folder>` with `login_env` and `CLONE_TIMEOUT`.
///   When it fails, the folder that the clone began is removed, and the
///   error is `TOOL_FAILED`.
pub async fn clone_project(
    context: &AddContext,
    login_env: &crate::git::Env,
    repo: &str,
    projects_folder: &Path,
    organization_id: &str,
) -> Result<ProjectRow, EngineError> {
    not_built("E27")
}
