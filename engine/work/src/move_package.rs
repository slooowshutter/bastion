//! Card E806b. The package of a move on the source (CONTRACTS-8.md 7.3 step
//! 4, 7.4): `repo.bundle`, `worktree.pack`, `chats.pack`, `shared.pack`,
//! `rows.json` and `lost.json` in `state/moves/<move_id>/`, and the
//! manifest that describes them.
//!
//! The types of `rows.json` and `lost.json` below are the skeleton's (S8b):
//! the target reads with them (cards E807b, E809a, E809d), so the card
//! writes the functions and keeps the types as they are.

use std::path::Path;

use pitwall_core::EngineError;
use pitwall_protocol::not_built;
use pitwall_protocol::pb;
use serde::{Deserialize, Serialize};

use crate::engine::Engine;

/// The files of a package, in the order of the manifest (7.4). `shared.pack`
/// is there only with `include_shared`.
pub const REPO_BUNDLE: &str = "repo.bundle";
pub const WORKTREE_PACK: &str = "worktree.pack";
pub const CHATS_PACK: &str = "chats.pack";
pub const SHARED_PACK: &str = "shared.pack";
pub const ROWS_JSON: &str = "rows.json";
pub const PACKAGE_FILES: [&str; 5] = [REPO_BUNDLE, WORKTREE_PACK, CHATS_PACK, SHARED_PACK, ROWS_JSON];
/// Not in the manifest: it stays on the source after the move (7.4, 7.12).
pub const LOST_JSON: &str = "lost.json";

/// `MoveManifest.version` of this build (7.7, the lack `VERSION`).
pub const MANIFEST_VERSION: u32 = 1;

/// The text of a package above the limit (7.3 step 4), followed by the
/// limit in GB (`max_bytes / 2^30`, rounded down) and ` GB`.
pub const TOO_LARGE: &str = "the package is larger than ";
/// The text of a git or disk error while the package is made (7.3 step 4).
pub const NOT_MADE: &str = "the package could not be made. The log of the engine has the cause.";

/// `rows.json` (7.4): `{"version":1,"workspace":{…},"chats":[…],"checkpoints":[…]}`.
/// At most `MOVE_ROWS_MAX_BYTES`. The keys are the column names.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct MoveRows {
    /// 1.
    pub version: u32,
    pub workspace: MoveWorkspaceRow,
    pub chats: Vec<MoveChatRow>,
    pub checkpoints: Vec<MoveCheckpointRow>,
}

/// The columns of the `workspace` row that travel (7.4).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct MoveWorkspaceRow {
    pub name: String,
    pub branch: String,
    pub start_ref: String,
    pub created_ms: u64,
    pub checkpoint_seq: u32,
}

/// Every column of one `chat` row (7.4, 8.1).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct MoveChatRow {
    pub chat_id: String,
    pub workspace_id: String,
    pub agent: String,
    pub account: String,
    pub title: String,
    pub model: String,
    pub effort: String,
    pub native_session_id: String,
    pub last_seq: u64,
    pub cuts: u32,
    pub created_ms: u64,
    pub active_ms: u64,
    pub capabilities: Vec<String>,
    pub parent_chat_id: String,
}

/// Every column of one `checkpoint` row (7.4).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct MoveCheckpointRow {
    pub workspace_id: String,
    pub n: u32,
    pub commit_id: String,
    pub head_id: String,
    pub branch: String,
    /// The number of `pb::CheckpointKind`.
    pub kind: i32,
    pub turn_id: String,
    pub created_ms: u64,
    pub skipped: Vec<MoveSkipped>,
}

/// One entry of the column `skipped` of a checkpoint.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct MoveSkipped {
    pub path: String,
    pub bytes: u64,
}

/// `lost.json` (7.4): every entry of the whole lost list of the worktree
/// when the package was made, which "Remove the old copy" compares with
/// (7.12, card E809d).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct LostRecord {
    /// As `lost::Lost::path`: relative to the worktree, a folder ends with `/`.
    pub path: String,
    /// The number of `pb::LostWhy`.
    pub kind: i32,
    pub bytes: u64,
    /// The modification time of the entry on the disk, in milliseconds
    /// since 1970 (`symlink_metadata`, no link followed). 0 when it could
    /// not be read.
    pub modified_ms: u64,
}

/// What `make_package` makes.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PackageRequest {
    /// The ID of the move: the folder `state/moves/<move_id>/`.
    pub move_id: String,
    pub workspace_id: String,
    /// The shared folders that travel: entries of `shared_folders` of the
    /// project (the caller checked them, 7.3).
    pub include_shared: Vec<String>,
    /// The bundle holds the whole history (7.4, `repo.bundle`).
    pub full_bundle: bool,
    /// The checkpoint of step 3 (kind `BEFORE_MOVE`), whose row is in the
    /// store: `checkpoint_n` and `checkpoint_commit` of the manifest.
    pub checkpoint_n: u32,
}

/// The head of the manifest of a workspace (7.1, 7.2): `version`
/// (`MANIFEST_VERSION`), `source_host_id` (the host ID of this engine),
/// `workspace_id`, `name`, `branch`, `start_ref`, `project_name`,
/// `origin_url` (as `Project.origin_url`), `base_branch`,
/// `organization_id`, `organization_name`, `needs` (one entry for each
/// distinct agent and account of the chats of the workspace, sorted) and
/// `chat_ids` (sorted). Every other field is empty or 0: `bytes` is the
/// preview's (card E806a). `NOT_FOUND` for no such workspace. Nothing
/// changes.
pub async fn manifest_head(engine: &Engine, workspace_id: &str) -> Result<pb::MoveManifest, EngineError> {
    let _ = (engine, workspace_id);
    not_built("E806b")
}

/// `make_package_within` with `MOVE_PACKAGE_MAX_BYTES`.
pub async fn make_package(engine: &Engine, request: &PackageRequest) -> Result<pb::MoveManifest, EngineError> {
    let _ = (engine, request);
    not_built("E806b")
}

/// Makes the package of 7.4 in `state/moves/<move_id>/` (made with mode
/// 0700; a file there from an earlier run is made again) and answers its
/// manifest: the head of `manifest_head`, `move_id`, `checkpoint_n`, its
/// `checkpoint_commit`, `head_commit` (the commit of the branch now),
/// `checkpoint_max` (the highest checkpoint number in `rows.json`), and
/// `files` with each file's `bytes` and `sha256` (64 lower-case hex) in the
/// order of `PACKAGE_FILES`, `bytes` their sum.
///
/// - `repo.bundle`: `git bundle create <file> --stdin` in the main folder,
///   with the environment of the project, fed revisions only:
///   `refs/heads/<branch>`; every ref that `git for-each-ref
///   --format=%(refname) refs/pitwall/cp/<workspace_id>/` lists; with no
///   origin or with `full_bundle`, `refs/heads/<base branch>` when it
///   exists; else one line `^<object>` for each object name of `git
///   for-each-ref --format=%(objectname) refs/remotes/origin/`. When git
///   refuses an empty bundle, it is made again with no `^` line.
/// - `worktree.pack` (`PackKind::Worktree`): each file of the copy list in
///   the worktree, `.context/` whole, and the entries of the kinds
///   `TOO_LARGE` and `CHANGED_BYTES` of the whole lost list (`lost_of`,
///   never a page).
/// - `chats.pack` (`PackKind::Chats`): `move_chats_out::chats_out`.
/// - `shared.pack` (`PackKind::Shared`), only with `include_shared`: each
///   entry as `<entry>/…`, from `<main folder>/<entry>`.
/// - `rows.json`: `MoveRows` of the workspace, its chats and its
///   checkpoints, `serde_json`; above `MOVE_ROWS_MAX_BYTES` it is
///   `LIMIT_EXCEEDED`.
/// - `lost.json`: a JSON array of `LostRecord`, one for each entry of the
///   whole lost list. Not in `files`.
///
/// The sum of the files above `max_bytes`: `LIMIT_EXCEEDED` `TOO_LARGE` and
/// the limit. A git or disk error: `TOOL_FAILED` `NOT_MADE`, the cause in
/// the log. Nothing is removed on an error: the caller goes back to `READY`
/// (card E806a). The packs are written on blocking threads.
pub async fn make_package_within(engine: &Engine, request: &PackageRequest, max_bytes: u64) -> Result<pb::MoveManifest, EngineError> {
    let _ = (engine, request, max_bytes);
    not_built("E806b")
}

/// The SHA-256 of a file, 64 lower-case hex characters, read in chunks.
/// Blocking. The target checks each file of a package with it (7.8 step 1).
pub fn file_sha256(path: &Path) -> Result<String, EngineError> {
    let _ = path;
    not_built("E806b")
}
