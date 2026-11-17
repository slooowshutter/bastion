//! Card E809b. `move_in_finish` on the target, steps 6 to 14 (CONTRACTS-8.md
//! 7.8): step 6 is `keep_old_copy` (card E809c), then the branch, the rows,
//! the worktree, the files of the checkpoint and of the package, the chats
//! (`move_chats_in::place_chats`, card E807b), the setup command, `READY`.

use pitwall_core::EngineError;
use pitwall_protocol::not_built;
use pitwall_protocol::pb;

use crate::engine::Engine;
use crate::move_finish::Finishing;

impl Engine {
    /// Steps 6 to 14 of 7.8 for a move whose steps 1 to 5 are done, from
    /// `from` (6 to 14), each written to the intent `move_in` before it runs:
    /// 6. with `finishing.old_copy`, `keep_old_copy`;
    /// 7. the branch made at the head of step 4, or moved to it with `git
    ///    update-ref refs/heads/<branch> <head> <old>`;
    ///    `refs/pitwall/move/<move_id>/head` removed;
    /// 8. the rows, in one transaction: the workspace row gets its name (the
    ///    next free `-<n>` of CONTRACTS-2.md 6.2 when another workspace of the
    ///    project here has it), branch, `start_ref`, `created_ms`; the chat
    ///    rows of `rows.json` (replacing rows with the same ID); their
    ///    `chat_turn` and `chat_prompt` rows removed; the checkpoint rows of
    ///    the workspace replaced by those of `rows.json`, plus the row of
    ///    step 6 (kind `BEFORE_MOVE_IN`, above `checkpoint_max`);
    ///    `checkpoint_seq` the highest number; `used_name` gets the name; the
    ///    allowances of project config are NULL;
    /// 9. `git worktree add <root>/w/<workspace_id> <branch>`, the command of
    ///    CONTRACTS-6.md 7.5 step 2 with its texts;
    /// 10. `checkpoint::checkout` of `manifest.checkpoint_n`: the work is back
    ///    as uncommitted, unstaged work;
    /// 11. `worktree.pack` unpacked into the worktree with
    ///    `Conflict::Replace`; each folder of `shared.pack` into
    ///    `<main>/<entry>` when that is missing or an empty folder, else into
    ///    `state/moves/<move_id>/kept-shared/<entry>`; then the steps of
    ///    CONTRACTS-2.md 6.1 from `COPY` (the copy step skips a file that is
    ///    there), the shared links, `.context/`, the exclude file, a port
    ///    block;
    /// 12. `move_chats_in::place_chats`;
    /// 13. the setup command under CONTRACTS-2.md 6.1 step `SETUP`, only when
    ///    the owner approved it on this host;
    /// 14. `READY`, `move_id` cleared, the row `finished`,
    ///    `state/moves/<move_id>/` removed except `old-copy/` and
    ///    `kept-shared/`, the intent closed, the workspace published.
    ///
    /// The answer is the workspace, `READY`.
    // Called by `move_in_finish` (card E809a) once that card is built.
    #[allow(dead_code)]
    pub(crate) async fn move_build(&self, finishing: &mut Finishing, from: u32) -> Result<pb::Workspace, EngineError> {
        let _ = (finishing, from);
        not_built("E809b")
    }
}
