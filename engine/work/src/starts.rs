//! Card E1101. The starts of the chats (CONTRACTS-11.md section 4): the
//! command `list_chat_starts`. The table is `chat_start` (migration
//! `0009_part11.sql`).

use pitwall_core::EngineError;
use pitwall_protocol::not_built;
use pitwall_protocol::pb;

use crate::engine::Engine;

impl Engine {
    /// `list_chat_starts` (4.2): the starts of one chat, or of every chat of
    /// the host when `chat_id` is empty, newest first by `started_ms`, then
    /// `start_id`, at most `limit` (0 or above `CHAT_STARTS_LIST_MAX`:
    /// `CHAT_STARTS_LIST_MAX`). An unknown chat: `NOT_FOUND`.
    pub(crate) fn list_chat_starts(&self, list: &pb::ListChatStarts) -> Result<pb::ChatStarts, EngineError> {
        let _ = list;
        not_built("E1101")
    }
}
