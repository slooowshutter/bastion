//! Card E414 (lead). The hub tool `run_agent` (CONTRACTS-4.md section 13):
//! another agent of Pitwall in the same workspace on one task, as a nested
//! chat, and its last answer as the result.
//!
//! One level only (a nested chat gets "A nested chat cannot start another
//! agent."), one nested run at a time for a workspace (the lock
//! `run_locks` of the engine, given back on every path), a wait of at most
//! `RUN_AGENT_MAX` (from `Waits`) for the end of the first turn of the
//! nested chat, counted from the answer of the question.

use pitwall_agent::hub::CallOutcome;
use pitwall_core::not_built;
use pitwall_protocol::pb;
use serde_json::Value;

use crate::chats::hub_calls::CallGuard;
use crate::engine::Engine;

impl Engine {
    /// Runs one call of `run_agent` of `chat` (13.2 rules 2 to 10). `None`:
    /// the call ended by one of the ways of 5.3 (the nested chat is
    /// interrupted, and no reply is written).
    pub(crate) async fn run_agent(&self, chat: &pb::Chat, arguments: Value, guard: &CallGuard) -> Option<CallOutcome> {
        let _ = (chat, arguments, guard);
        not_built("E414")
    }
}
