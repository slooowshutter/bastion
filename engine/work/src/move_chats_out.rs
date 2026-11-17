//! Card E807a. The files of the chats of a workspace on the source of a
//! move: their entries of `chats.pack` (CONTRACTS-8.md 7.4, 8.1, 8.3, 8.4,
//! 8.5).
//!
//! Only the disk, and not async: the package (card E806b) calls it on a
//! blocking thread, and the preview (card E806a) for `new_session_chats`.
//! The rules of the folders of an agent are those of `chats/accounts.rs`
//! (`config_folder`, `encoded_folder`, `codex_folder`, `find_codex_session`):
//! use them, never a second copy.

use std::path::Path;

use pitwall_core::{EngineError, Paths};
use pitwall_protocol::not_built;
use pitwall_store::ChatRow;

use crate::move_pack::PackEntry;

/// What `chats.pack` carries of the chats of one workspace.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct ChatsOut {
    /// The entries, in the order of `chats` and, for one chat, journal
    /// first, then the files of its agent.
    pub entries: Vec<PackEntry>,
    /// The chats whose agent session does not travel (8.5): an OpenCode
    /// chat, a chat with no valid session ID, or a Claude or Codex chat whose
    /// session file is not found. Their next prompt on the target starts a
    /// new session. In the order of `chats`.
    pub new_session_chats: Vec<String>,
}

/// True when the session ID of a chat of `agent` may be part of a path
/// (8.3 rule 2, 8.4): for `claude`, 36 characters, each a hex digit or `-`;
/// for `codex`, a UUID in the form 8-4-4-4-12 (`chats::accounts::is_uuid`,
/// CONTRACTS-5.md 13.2 step 1). False for an empty ID and for any other
/// agent. The target checks `rows.json` with the same function (7.8 step 2).
pub fn session_id_ok(agent: &str, native_session_id: &str) -> bool {
    let _ = (agent, native_session_id);
    not_built("E807a")
}

/// The entries of `chats.pack` for `chats`, the chats of the workspace whose
/// worktree is `worktree` (its real path is used: on macOS `/tmp` is
/// `/private/tmp`). `home` is the home folder of the engine (the account
/// folders are under it), `paths` the root (the journals are under it).
///
/// For each chat:
/// - every segment of its journal, `state/chats/<chat_id>/<segment>`, as
///   `journal/<chat_id>/<segment>` (8.1);
/// - `claude`, with `session_id_ok`: in the account folder of the chat
///   (alias `a`: `<home>/.claude`, `<x>`: `<home>/.claude-<x>`), in
///   `projects/<encoded real worktree>/`: the transcript
///   `<native_session_id>.jsonl`, the folder `<native_session_id>/` beside
///   it when it exists, and the folder `memory/` of that projects folder
///   when it exists, as `claude/<chat_id>/<the same names>` (8.3 rule 2);
/// - `codex`, with `session_id_ok`: the session file of CONTRACTS-5.md 13.2
///   step 2 under the `CODEX_HOME` of the account, found by its name, as
///   `codex/<chat_id>/<yyyy>/<mm>/<dd>/<file name>` (8.4);
/// - any other agent (OpenCode, 8.5): the journal only.
///
/// A chat whose agent files do not travel is listed in
/// `new_session_chats`. A link anywhere among the agent files is left out
/// (`chats.pack` holds no link, 7.5); the pack writer leaves it out with a
/// log line too. A chat with no journal folder is an error
/// (`INTERNAL`): the store and the disk disagree.
pub fn chats_out(paths: &Paths, home: &Path, worktree: &Path, chats: &[ChatRow]) -> Result<ChatsOut, EngineError> {
    let _ = (paths, home, worktree, chats);
    not_built("E807a")
}
