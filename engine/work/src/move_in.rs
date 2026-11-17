//! Card E808a. The target of a move: `move_in_begin` (CONTRACTS-8.md 7.7),
//! with the checks of the names of a manifest, the lacks, the project and
//! its organization, and a stale move. `move_in_finish` checks the lacks
//! again with `lacks` (card E809a, 7.8 step 1).
//!
//! The names of a manifest come from another host: every ID, file name,
//! hash, branch, name, origin and need is checked before anything is stored
//! or looked up (CONTRACTS-8.md section 11).

use pitwall_core::EngineError;
use pitwall_protocol::not_built;
use pitwall_protocol::pb;
use pitwall_store::ProjectRow;

use crate::engine::Engine;

/// The start of the text of a refused name (7.7 step 2), followed by the
/// name of the field of the manifest.
pub const REFUSED_NAME: &str = "the manifest holds a value that this host refuses: ";
/// The text of a manifest that differs from the stored one for a known
/// `move_id` (7.7 step 1).
pub const OTHER_MANIFEST: &str = "this move is open here with another manifest";

/// Where the project of a move comes from on this host (7.7, "The project
/// and its organization"), in the order of the rule.
#[derive(Debug, Clone, PartialEq)]
pub enum ProjectSource {
    /// A project here: the project of the `MOVED` row of the workspace, the
    /// project that the owner chose, or the one whose normalized origin
    /// equals the manifest's. The workspace takes its organization.
    Existing(Box<ProjectRow>),
    /// A clone of the GitHub origin with the login of `organization_id`
    /// (`will_clone`).
    Clone,
    /// No origin: a project made from the bundle.
    FromBundle,
}

/// What the checks of 7.7 step 3 found.
#[derive(Debug, Clone, PartialEq)]
pub struct Lacks {
    /// Each failing check, one entry with its kind and the text of the table
    /// of 7.7, in the order of the table.
    pub lacks: Vec<pb::MoveLack>,
    pub project: Option<ProjectSource>,
    /// The organization that takes the workspace: that of an existing
    /// project, else `organization_id` of the call.
    pub organization_id: String,
    /// The workspace is here as `MOVED` (step 6 of 7.8 keeps its old copy).
    pub replaces_old_copy: bool,
    /// Free bytes on the volume of the root.
    pub free_bytes: u64,
}

/// Which call checks the lacks.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LackCall<'a> {
    /// `move_in_begin`: `DISK` asks for 3 × `manifest.bytes` +
    /// `MOVE_DISK_SPARE_BYTES`.
    Begin,
    /// Step 1 of `move_in_finish` for this `move_id`: `DISK` asks for 2 ×
    /// `manifest.bytes` + `MOVE_DISK_SPARE_BYTES`, and `WORKSPACE` and
    /// `BRANCH` leave out this move's own row and branch (7.8 step 1).
    Finish(&'a str),
}

/// The normalized origin of 7.7: trimmed; one trailing `/` and then one
/// trailing `.git` dropped; `git@<host>:<path>` and
/// `ssh://[<user>@]<host>[:<port>]/<path>` become `<host>/<path>`;
/// `https://`, `http://` and `git://` drop the scheme and any `<user>@`; the
/// host in lower case, and for `github.com` the path too. Two origins match
/// when their normalized texts are equal. An empty origin gives "".
pub fn normalized_origin(origin: &str) -> String {
    let _ = origin;
    not_built("E808a")
}

/// The names of 7.7 step 2. `head` is true for a call with `check_only`: then
/// `move_id`, `checkpoint_n`, `checkpoint_commit`, `head_commit`,
/// `checkpoint_max` and `files` must be empty or 0 and are not checked
/// further. `INVALID_ARGUMENT` `REFUSED_NAME` followed by the name of the
/// first field that fails, as the schema names it (for example `branch`,
/// `files`, `needs`, `organization_id`), unless all hold:
/// `move_id`, `workspace_id`, `source_host_id`, every entry of `chat_ids` and
/// a non-empty `organization_id` pass `is_valid_id`; each `files[].name` is
/// one of the five of 7.4, at most once each, and each `sha256` is 64
/// lower-case hex characters; `checkpoint_commit` and `head_commit` are 40
/// or 64 lower-case hex characters; `checkpoint_n` is 1 or more and at most
/// `checkpoint_max`; `branch` and `base_branch` pass the branch rule of
/// CONTRACTS-2.md 3.1 (`git check-ref-format --branch` is the caller's, with
/// the tools); `project_name` the project-name rule and `name` the
/// workspace-name rule there; `origin_url` is empty, or at most 2,048 bytes
/// with no space and no control character, not starting with `-`, and starts
/// with `https://`, `http://`, `ssh://`, `git://` or is
/// `<user>@<host>:<path>`; each `needs` entry has an `agent_id` of the rule
/// of CONTRACTS-5.md 3.1 and an `account` that is `a`, `provider:<p>` with
/// `<p>` of the provider rule there, or an account name of `check_name` of
/// `update_organization` that is not `.` or `..`.
pub fn check_manifest(manifest: &pb::MoveManifest, organization_id: &str, head: bool) -> Result<(), EngineError> {
    let _ = (manifest, organization_id, head);
    not_built("E808a")
}

impl Engine {
    /// `move_in_begin` (7.7), in this order: 1. a known `move_id` (a row of
    /// the side `in`): another manifest is `INVALID_ARGUMENT`
    /// `OTHER_MANIFEST`, else the answer is its `state` (`OPEN` with
    /// `files[].received`, `FINISHING` with the `step` of its intent and the
    /// `error` of the workspace row, `FINISHED`, `CANCELLED`) and nothing
    /// more is checked; 2. `check_manifest` (and `git check-ref-format
    /// --branch` of both branches); 3. `lacks`; 4. an open `in` move of the
    /// same workspace with another `move_id` that has not begun step 5 of
    /// `move_in_finish` is cancelled first (7.9, `move_cancel_in`), one that
    /// has gives the lack `WORKSPACE`; 5. with no lack and no `check_only`:
    /// the row (side `in`, the manifest, `organization_id`, `project_id`),
    /// the folder `state/moves/<move_id>/` (mode 0700), and each file of the
    /// manifest with `received` 0. With `check_only`, or with a lack, nothing
    /// is stored and `move_id` is empty. `will_clone`, `replaces_old_copy`
    /// and `free_bytes` come from the lacks.
    pub(crate) async fn move_in_begin(&self, ask: pb::MoveInBegin) -> Result<pb::MoveInStatus, EngineError> {
        let _ = ask;
        not_built("E808a")
    }

    /// The lacks of 7.7 step 3, all of them, each with its kind and its
    /// fixed text (the table of 7.7, with `<host>` the name of this host),
    /// and the project and organization of the rule of 7.7. Nothing changes.
    /// `call` says which call asks (begin, or step 1 of a finish).
    // Called by `move_in_finish` (card E809a, step 1) too.
    #[allow(dead_code)]
    pub(crate) async fn lacks(
        &self,
        manifest: &pb::MoveManifest,
        organization_id: &str,
        project_id: &str,
        call: LackCall<'_>,
    ) -> Result<Lacks, EngineError> {
        let _ = (manifest, organization_id, project_id, call);
        not_built("E808a")
    }
}
