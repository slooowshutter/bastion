//! Card E807b. The chats of a move on the target (CONTRACTS-8.md 8.1 to
//! 8.5, 7.8 steps 2 and 12): `rows.json` read, the journals and the files of
//! the agents put under this host's own paths, each chat loaded in the
//! running engine, and the notice of a new session.
//!
//! The rules of the folders of an agent are those of `chats/accounts.rs`
//! (`config_folder`, `encoded_folder`, `codex_folder`), as on the source
//! (card E807a): never a second copy.

use std::path::Path;

use pitwall_core::EngineError;
use pitwall_protocol::not_built;
use pitwall_protocol::pb;

use crate::engine::Engine;
use crate::move_package::MoveRows;

/// The text of the notice of 8.5 (CONTRACTS-5.md 5.5).
pub const NEW_SESSION: &str = "A new session of the agent starts here. The agent does not remember the turns above.";

/// Reads `rows.json` of a package whole, on the calling thread (blocking):
/// at most `MOVE_ROWS_MAX_BYTES` (a larger file is not read past the limit
/// and is `FAILED_PRECONDITION` `move_pack::DAMAGED`), JSON of `MoveRows`
/// with `version` 1 (else `DAMAGED` too). The cause goes to the log. The
/// checks of 7.8 step 2 against the manifest are the caller's (card E809a).
pub fn read_rows(path: &Path) -> Result<MoveRows, EngineError> {
    let _ = path;
    not_built("E807b")
}

/// Step 12 of 7.8: the chats of `rows` for the workspace `workspace` (whose
/// row and chat rows step 8 wrote), from `unpacked`, the folder of the
/// unpacked `chats.pack` (`state/moves/<move_id>/unpacked/chats.pack/`).
/// For each chat of `rows.chats`, in order:
/// 1. `journal/<chat_id>/…` to `state/chats/<chat_id>/` (folder 0700, files
///    0600), in place of what is there (`moves::move_into`,
///    `Conflict::Replace`: the journal of this chat on this host is the
///    package's);
/// 2. `claude/<chat_id>/…` (8.3 rule 3): under the account folder of the
///    chat on this host, in the projects folder encoded from the real path
///    of this host's own worktree `<root>/w/<workspace_id>`: the transcript
///    as a new file and a rename (it replaces an older copy), the side
///    folder the same way, `memory/` with `Conflict::Beside`;
///    `codex/<chat_id>/<yyyy>/<mm>/<dd>/<file>` (8.4): only parts of 4, 2
///    and 2 digits and a name that ends with `-<native_session_id>.jsonl`,
///    to the same relative path under `sessions/` of the `CODEX_HOME` of the
///    account, as a new file and a rename; anything else under `claude/` or
///    `codex/` is refused as `DAMAGED` before anything is written;
/// 3. a chat whose session did not travel (an OpenCode chat, or no agent
///    file for it in the pack): `native_session_id` cleared in its row;
/// 4. `Engine::load_one_chat`: the open of CONTRACTS-3.md 6.5 makes the
///    rows of `chat_turn` and `chat_prompt` from the journal;
/// 5. for a chat of step 3, the note `notice` (level `info`) with
///    `NEW_SESSION` at the end of its journal.
///
/// Each part can run again (a crash in the middle, then the next
/// `move_in_finish`).
pub async fn place_chats(engine: &Engine, workspace: &pb::Workspace, unpacked: &Path, rows: &MoveRows) -> Result<(), EngineError> {
    let _ = (engine, workspace, unpacked, rows);
    not_built("E807b")
}
