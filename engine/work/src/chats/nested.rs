//! Card E59 (the lead). A git repository that a Codex agent made inside a
//! workspace (CONTRACTS-5.md 5.7 rule 8): "Remove it".

use pitwall_core::EngineError;
use pitwall_protocol::not_built;
use pitwall_protocol::pb;

use crate::engine::Engine;

impl Engine {
    /// `remove_nested_repo { workspace_id, path }` (section 2, 5.7 rule 8).
    /// `NOT_FOUND` for a workspace or a folder that is not there;
    /// `INVALID_ARGUMENT` for a path that leaves the workspace, that has a
    /// link as a part, or that `workspace.nested_reported` does not hold;
    /// `FAILED_PRECONDITION` while a turn of a chat of that workspace runs.
    /// Else the gitlink leaves the index (`git --literal-pathspecs rm
    /// --cached -f -- <path>`), the folder moves to
    /// `<root>/state/trash/<workspace_id>/<ms>-<n>/` with its `.git` renamed
    /// `git-removed`, and `origin.txt` beside it holds the path. It runs
    /// beside the other commands; its result is not stored.
    pub(crate) async fn remove_nested_repo(&self, remove: pb::RemoveNestedRepo) -> Result<(), EngineError> {
        let _ = remove;
        not_built("E59")
    }
}
