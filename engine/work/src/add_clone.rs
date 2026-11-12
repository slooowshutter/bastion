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
    not_built("E27")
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
    not_built("E27")
}
