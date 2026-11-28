//! Card E1201. The starts of the chats (CONTRACTS-12.md section 4): the
//! command `list_chat_starts`. The table is `chat_start` (migration
//! `0010_part12.sql`).

use pitwall_core::EngineError;
use pitwall_core::limits::CHAT_STARTS_LIST_MAX;
use pitwall_protocol::pb;
use pitwall_store::ChatStartRow;
use prost::Message;

use crate::engine::Engine;

impl Engine {
    /// `list_chat_starts` (4.2): the starts of one chat, or of every chat of
    /// the host when `chat_id` is empty, newest first by `started_ms`, then
    /// `start_id`, at most `limit` (0 or above `CHAT_STARTS_LIST_MAX`:
    /// `CHAT_STARTS_LIST_MAX`). An unknown chat: `NOT_FOUND`.
    pub(crate) fn list_chat_starts(&self, list: &pb::ListChatStarts) -> Result<pb::ChatStarts, EngineError> {
        if !list.chat_id.is_empty() && self.store(|s| s.chat(&list.chat_id))?.is_none() {
            return Err(EngineError::not_found(format!("no chat {}", list.chat_id)));
        }
        let limit = match usize::try_from(list.limit).unwrap_or(usize::MAX) {
            0 => CHAT_STARTS_LIST_MAX,
            limit => limit.min(CHAT_STARTS_LIST_MAX),
        };
        let rows = self.store(|s| s.chat_starts(&list.chat_id, limit))?;
        Ok(pb::ChatStarts {
            starts: rows.into_iter().map(chat_start).collect(),
        })
    }
}

/// A row as the schema has it. Steps that do not decode are logged with
/// their cause, and the start is sent with none.
fn chat_start(row: ChatStartRow) -> pb::ChatStart {
    let steps = match pb::StartSteps::decode(row.steps.as_slice()) {
        Ok(steps) => Some(steps),
        Err(error) => {
            tracing::error!(%error, start = %row.start_id, "the steps of a stored start do not decode");
            None
        }
    };
    pb::ChatStart {
        chat_id: row.chat_id,
        workspace_id: row.workspace_id,
        account: row.account,
        agent: row.agent,
        agent_version: row.agent_version,
        host: row.host,
        outcome: row.outcome,
        steps,
    }
}
