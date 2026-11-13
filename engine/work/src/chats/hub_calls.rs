//! Card E411 (lead). The calls of the hub that wait (CONTRACTS-4.md 5.3):
//! an engine question, a call of an outside server, a nested run, a device
//! request. A call is known by its key `(Caller.connection, JSON-RPC id)`.
//!
//! **Every call that waits ends** when one of these comes first: a
//! `notifications/cancelled` of the agent for its key (`cancel`), the end of
//! the turn of the chat or `interrupt_chat` or a stop of its process
//! (`end_chat`), the end of the `pitwall mcp` connection (`end_connection`).
//! A cancel for a key that no call holds yet is kept (the last
//! `HUB_CALLS_MAX` keys of each connection): such a call does not run.

use pitwall_core::not_built;
use serde_json::Value;

/// The calls that wait, of every connection.
pub(crate) struct HubCalls {
    _private: (),
}

impl HubCalls {
    pub(crate) fn new() -> HubCalls {
        HubCalls { _private: () }
    }

    /// Registers the call of `id` on `connection` for `chat_id`. `None`: the
    /// key was cancelled before; the call does not run and gets no reply.
    pub(crate) fn register(&self, connection: u64, id: &Value, chat_id: &str) -> Option<CallGuard> {
        let _ = (connection, id, chat_id);
        not_built("E411")
    }

    /// `notifications/cancelled` for this key: the call ends; a key that no
    /// call holds yet is kept as cancelled.
    pub(crate) fn cancel(&self, connection: u64, id: &Value) {
        let _ = (connection, id);
        not_built("E411")
    }

    /// The turn of the chat ended, it was interrupted, or its process
    /// stopped: every call of the chat ends.
    #[allow(dead_code)] // Called from `chats.rs` by card E411.
    pub(crate) fn end_chat(&self, chat_id: &str) {
        let _ = chat_id;
        not_built("E411")
    }

    /// The connection ended: every call of it ends, and its kept keys go.
    #[allow(dead_code)] // `hub_connection_closed` calls it from card E411.
    pub(crate) fn end_connection(&self, connection: u64) {
        let _ = connection;
        not_built("E411")
    }
}

/// One call that waits. Dropping it removes its key.
pub(crate) struct CallGuard {
    _private: (),
}

impl CallGuard {
    /// Returns when the call ends by one of the ways above.
    #[allow(dead_code)] // Awaited by the cards E410, E411, E414 and E415b.
    pub(crate) async fn ended(&self) {
        not_built("E411")
    }

    /// The chat of the call.
    #[allow(dead_code)] // Read by the cards E411, E414 and E415b.
    pub(crate) fn chat_id(&self) -> &str {
        not_built("E411")
    }
}
