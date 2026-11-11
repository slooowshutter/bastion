//! Card E26. `open_project`: a folder of the host becomes a project
//! (CONTRACTS-2.md sections 3.2, 5.1 and 5.4).

// The stubs do not use their arguments. Card E26 removes this line.
#![allow(unused_variables)]
use std::path::{Path, PathBuf};

use pitwall_core::{EngineError, not_built};
use pitwall_store::ProjectRow;

use crate::SharedStore;
use crate::tools::Tools;

/// What the three ways to add a project share.
#[derive(Clone)]
pub struct AddContext {
    pub store: SharedStore,
    pub tools: Tools,
    /// The root of the engine. A main folder inside it is refused.
    pub root: PathBuf,
    /// The home folder of the host user, for the iCloud check.
    pub home: PathBuf,
    /// The two Finder settings of 5.4.
    pub documents_synced: bool,
    pub desktop_synced: bool,
    pub now_ms: u64,
}

/// Registers `folder` as a project and returns its row.
///
/// 1. Resolve the folder (`std::fs::canonicalize`). `NOT_FOUND` when it
///    is not a folder.
/// 2. Refuse a folder inside the root of the engine, and one that iCloud
///    syncs (`crate::folders::icloud_refusal`): `FAILED_PRECONDITION`.
/// 3. `ALREADY_EXISTS` when a project has this main folder.
/// 4. The organization: `organization_id`, or the first one of the store
///    when it is empty. `NOT_FOUND` when it does not exist.
/// 5. The kind (`crate::git::kind_of`). For a git folder: the origin and
///    the branch of `HEAD`, with `env` for git.
/// 6. The settings: `crate::project_file::defaults` with that branch
///    ("main" for a plain folder). When `pitwall.json` is `Good`, its
///    values, with the branch of `HEAD` where the file names none.
/// 7. The name is the name of the folder. When a project has that name
///    (without case), the name gets " 2", " 3", ... until it is free.
/// 8. Insert the row. For kind `Folder`, also insert its one workspace:
///    state READY, the name of the project, no branch, no port block.
pub async fn open_project(
    context: &AddContext,
    folder: &Path,
    organization_id: &str,
    env: &crate::git::Env,
) -> Result<ProjectRow, EngineError> {
    not_built("E26")
}
