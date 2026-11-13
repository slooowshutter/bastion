//! Card E411 (lead). The engine asks the owner before an outside tool or
//! `run_agent` runs (CONTRACTS-4.md section 9).
//!
//! The question is the note `hub_approval` in the journal of the chat
//! (`request_id` `hub-<UUID v4>`, `tool_name` `mcp__pitwall__<hub name>`,
//! `title` `<server name>: <tool name as the server gave it>` or `Run another
//! agent`, `description`, `input`, `server`). The decoder makes
//! `approval_requested` from it with the options `ALLOW_ONCE`,
//! `ALLOW_ALWAYS` and `DENY`. The answer writes the note `approval` and no
//! line to the agent.

use pitwall_agent::hub::CallOutcome;
use pitwall_agent::tools::HubTool;
use pitwall_core::{EngineError, not_built};
use pitwall_protocol::pb;
use serde_json::Value;

use crate::chats::hub_calls::CallGuard;
use crate::engine::Engine;

/// What the question gave.
#[allow(dead_code)] // Made by `ask` from card E411.
pub(crate) enum Asked {
    /// `ALLOW_ONCE` or `ALLOW_ALWAYS` (which wrote the row `always` at the
    /// scope of the row that decided the state, the workspace row when there
    /// is one, else the organization; then `ToolMemory`, `tools_changed` and
    /// the hook `Engine::tools_changed`, 9 rule 3): the call runs.
    Run,
    /// `DENY`, or no answer in `HUB_APPROVAL_WAIT`: this outcome is the reply.
    Reply(CallOutcome),
    /// The call ended by one of the ways of 5.3 (the note `approval` with
    /// `CANCELLED` by `AGENT`): no reply is written.
    Ended,
}

/// Asks the question of `tool` with `arguments` in the chat, and waits for
/// its answer, at most `HUB_APPROVAL_WAIT` (from `Waits`), or until
/// `guard.ended()`. No answer in time: the note `approval` with `EXPIRED` by
/// `TIME_LIMIT`, and the reply "Nobody answered in <n> minutes. The tool did
/// not run.". `DENY`: "The owner denied this tool call." and, when the
/// message is not empty, a line end and the message.
pub(crate) async fn ask(engine: &Engine, chat_id: &str, tool: &HubTool, arguments: &Value, guard: &CallGuard) -> Asked {
    let _ = (engine, chat_id, tool, arguments, guard);
    not_built("E411")
}

/// `answer_approval` of a request whose ID starts with `hub-` (9 rule 3).
/// A request that does not wait: `done`, nothing changes. `ALLOW_SESSION`, or
/// a `choice_id`: `INVALID_ARGUMENT`.
#[allow(dead_code)] // `answer_approval` of `chats.rs` calls it from card E411.
pub(crate) async fn answer_engine_question(engine: &Engine, answer: &pb::AnswerApproval) -> Result<(), EngineError> {
    let _ = (engine, answer);
    not_built("E411")
}
