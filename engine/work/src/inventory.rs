//! Card E1102. What each agent loads (CONTRACTS-11.md 9.1 to 9.4): the
//! inventory session of Claude, the inventory of each agent, its actions,
//! the sign-in of an agent's server, and the servers turned off in Bastion.

use pitwall_core::EngineError;
use pitwall_protocol::not_built;
use pitwall_protocol::pb;
use pitwall_protocol::pb::command_result::Result as Outcome;

use crate::engine::Engine;

impl Engine {
    /// `list_agent_inventory` (9.2).
    pub(crate) async fn list_agent_inventory(&self, list: pb::ListAgentInventory) -> Result<pb::AgentInventory, EngineError> {
        let _ = list;
        not_built("E1102")
    }

    /// `agent_inventory_action` (9.3): `agent_inventory`, `agent_sign_in` for
    /// `sign_in`, or `mcp_server` for `give_to_every_agent`.
    pub(crate) async fn agent_inventory_action(&self, action: pb::AgentInventoryAction) -> Result<Outcome, EngineError> {
        let _ = action;
        not_built("E1102")
    }

    /// `finish_agent_sign_in` (9.3).
    pub(crate) async fn finish_agent_sign_in(&self, finish: pb::FinishAgentSignIn) -> Result<pb::AgentInventory, EngineError> {
        let _ = finish;
        not_built("E1102")
    }

    /// The owner's choices of 9.4 for one agent entry and account: each
    /// server name with `true` when it is off. The start of a chat applies
    /// them (Claude: `mcp_toggle` after `initialize`; Codex and OpenCode:
    /// their config). The lead wires the calls in the start paths.
    // The lead wires the call after E1101 merges (CONTRACTS-11.md 9.4).
    #[allow(dead_code)]
    pub(crate) fn server_choices(&self, agent: &str, account: &str) -> Result<Vec<(String, bool)>, EngineError> {
        let _ = (agent, account);
        not_built("E1102")
    }
}
