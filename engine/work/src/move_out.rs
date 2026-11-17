//! Card E806a. The source of a move: `preview_move` and `move_out_prepare`
//! (CONTRACTS-8.md 7.2, 7.3), and the way back to `READY`.
//!
//! As an archive (`archive.rs`, whose helpers `archivable`, `lost_of`,
//! `worktree_folder`, `crash_point` are `pub(crate)` for this file): one
//! command of a workspace at a time, an intent `move_out` whose step is
//! written before each step, and a step that can run again. `engine.rs`
//! runs each command as a task of its own (CONTRACTS-8.md 3.1). The package
//! of step 4 is `move_package::make_package` (card E806b).

use pitwall_core::EngineError;
use pitwall_protocol::not_built;
use pitwall_protocol::pb;

use crate::engine::Engine;

/// The texts of 7.3 that a client reads. The refusals of an archive keep
/// their own texts (CONTRACTS-6.md 7.2, `archivable`).
pub const QUEUED: &str = "a chat of this workspace has prompts in its queue: send or cancel them first";
/// Followed by the GB (`bytes / 10^9`, rounded up) and ` GB free to make the package`.
pub const DISK: &str = "this host needs ";
pub const NOT_SHARED: &str = "not a shared folder of this project";
pub const BAD_TARGET: &str = "the target host ID is not valid";
pub const CHECKPOINT_FAILED: &str = "the checkpoint failed: nothing moved";

impl Engine {
    /// `preview_move` (7.2): refused as `preview_archive` is (CONTRACTS-6.md
    /// 7.2, with the same texts: `archivable`), and in `MOVING` and `MOVED`
    /// (7.12). Nothing changes. `bytes`: the files that `worktree.pack` and
    /// `chats.pack` would hold, plus `git rev-list --objects --disk-usage` of
    /// the revisions of the bundle (7.4). `shared`: each shared folder of the
    /// project, its bytes and files (a walk with no link followed, cut at
    /// `MOVE_PACK_ENTRIES_MAX` files with `too_large`). `stays`: the lost
    /// entries of the kinds `IGNORED` and `NESTED_REPO`, with the limits and
    /// the `…` entry of CONTRACTS-6.md 7.3 (`lost::page`). `running_chats`,
    /// `live_terminals`: as `archive_preview`. `queued_chats`: chats with a
    /// prompt in their queue. `new_session_chats`:
    /// `move_chats_out::chats_out`. `head`: `move_package::manifest_head`
    /// with `bytes` set.
    pub(crate) async fn preview_move(&self, ask: pb::PreviewMove) -> Result<pb::MovePreview, EngineError> {
        let _ = ask;
        not_built("E806a")
    }

    /// `move_out_prepare` (7.3). Refused before any change, in this order:
    /// the refusals of an archive (`archivable`); a chat with a queued prompt
    /// (`QUEUED`); `target_host_id` not a valid ID, or the host ID of this
    /// engine (`INVALID_ARGUMENT` `BAD_TARGET`); an entry of
    /// `include_shared` that is not a shared folder of the project
    /// (`INVALID_ARGUMENT` `NOT_SHARED`); less free space on the volume of
    /// the root than the `bytes` of a preview made now plus
    /// `MOVE_DISK_SPARE_BYTES` (`FAILED_PRECONDITION` `DISK` …). A workspace
    /// in `MOVING` whose move is prepared (its `move` row has a manifest)
    /// answers that manifest again, and nothing changes.
    ///
    /// Steps, each written to the intent `move_out` (subject: the workspace)
    /// before it runs:
    /// 1. state `MOVING`, step `MOVE_OUT`, `move_id` a new ID, the `move`
    ///    row (side `out`, `include_shared`, `target_host_id`); every chat
    ///    stopped as an archive stops them (a turn that runs is interrupted;
    ///    pending approvals end), every process stopped;
    /// 2. every terminal of the workspace closed;
    /// 3. a checkpoint of the kind `BEFORE_MOVE`, with no note in any chat; a
    ///    failure goes back to `READY` with `TOOL_FAILED`
    ///    `CHECKPOINT_FAILED`;
    /// 4. `move_package::make_package`; its error goes back to `READY` with
    ///    that error;
    /// 5. the manifest stored in the row (`set_move_manifest`). The answer.
    ///
    /// The intent stays open: `move_out_finish` or `move_cancel` closes it
    /// (card E806c). The workspace is published at each change of state.
    pub(crate) async fn move_out_prepare(&self, ask: pb::MoveOutPrepare) -> Result<pb::MoveManifest, EngineError> {
        let _ = ask;
        not_built("E806a")
    }

    /// Back to `READY` from a move of this host as source that is not
    /// finished (7.3): `state/moves/<move_id>/` removed, the workspace
    /// `READY` with no step, no error and no `move_id`, the `move` row
    /// `cancelled`, the intent `move_out` of the workspace closed, the
    /// workspace published. The chats stay stopped. Each part can run
    /// again: a row that is cancelled already, a folder that is gone, an
    /// intent that is closed are no error. Used by step 3 and 4 above, by
    /// `move_cancel` on the source and by a start at steps 1 to 4 (card
    /// E806c). `NOT_FOUND` for no such move; `FAILED_PRECONDITION` `the move
    /// finished on this host` for a finished one.
    // Called by the cards E806a and E806c once they are built.
    #[allow(dead_code)]
    pub(crate) async fn move_out_back(&self, move_id: &str) -> Result<pb::Workspace, EngineError> {
        let _ = move_id;
        not_built("E806a")
    }
}
