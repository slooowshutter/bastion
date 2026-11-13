//! Card E60 (the lead). `list_models` (CONTRACTS-5.md section 11): the
//! models and efforts that a chat can choose, for each kind.

use pitwall_core::EngineError;
use pitwall_protocol::not_built;
use pitwall_protocol::pb;

use crate::engine::Engine;

impl Engine {
    /// `list_models { chat_id }` (section 2, 11). `NOT_FOUND` for a chat
    /// that is not there; `FAILED_PRECONDITION` for a chat of the kind
    /// `claude`, and when the agent gave no list (the message says why).
    /// Codex: a side process (11.1, `codex::side::model_list`), or the
    /// models of the model provider (`codex::side::provider_models`). ACP:
    /// the newest `configOptions` of the chat, with a process started for
    /// it when there is none (11.2, `acp::wire::config_models`). It runs
    /// beside the other commands; its result is not stored.
    pub(crate) async fn list_models(&self, list: pb::ListModels) -> Result<pb::ModelList, EngineError> {
        let _ = list;
        not_built("E60")
    }
}
