//! Card E809c. Step 6 of `move_in_finish`: a workspace comes back to a host
//! that holds it as `MOVED` (CONTRACTS-8.md 7.11, D7). Nothing of the old
//! copy is lost: what a checkpoint keeps is in the checkpoint of point 2,
//! the rest in `state/moves/<move_id>/old-copy/`, which only the owner
//! removes.

use pitwall_core::EngineError;
use pitwall_protocol::not_built;

use crate::engine::Engine;
use crate::move_finish::Finishing;

impl Engine {
    /// The old copy of `finishing.workspace`, after the branch check of step
    /// 4 and the row of step 5 (7.11):
    /// 1. `forget_chats_of` the workspace: the engine stops holding the chats
    ///    of the old copy;
    /// 2. a checkpoint of the old copy of the kind `BEFORE_MOVE_IN`
    ///    (`checkpoint::take_after`, `last` the highest number of the rows
    ///    here and of `rows.json`, with its commit), so its number is above
    ///    every number of the package; its row is written to the store now,
    ///    and step 8 keeps it;
    /// 3. the lost entries of the old copy (CONTRACTS-6.md 7.3, rebuildable
    ///    folders left out), its `.context/` and the journals of its chats
    ///    to `old-copy/` (`moves::move_into`, `Conflict::Beside`);
    ///    `modules/`, `logs/` and `refs/` of its git folder to
    ///    `old-copy/git/`;
    /// 4. `git worktree remove --force` and `git worktree prune`, as an
    ///    archive removes a worktree (`drop_worktree`).
    ///
    /// Each point can run again: a worktree that is gone skips 2 to 4.
    // Called by `move_build` (card E809b, step 6) once that card is built.
    #[allow(dead_code)]
    pub(crate) async fn keep_old_copy(&self, finishing: &Finishing) -> Result<(), EngineError> {
        let _ = finishing;
        not_built("E809c")
    }
}
