//! Card E1203. The approval mode of each agent (CONTRACTS-12.md 9.6).

use pitwall_core::EngineError;
use pitwall_protocol::pb;

use crate::engine::{Engine, now_ms};

impl Engine {
    /// `list_approval_modes` (9.6): every agent entry of the host with its
    /// mode; no row is `AUTO`.
    pub(crate) fn list_approval_modes(&self) -> Result<pb::ApprovalModes, EngineError> {
        let (agents, modes) = self.store(|s| Ok((s.agents()?, s.approval_modes()?)))?;
        Ok(pb::ApprovalModes {
            modes: agents
                .into_iter()
                .map(|agent| {
                    let mode = modes.get(&agent.agent_id).copied().unwrap_or(pb::ApprovalMode::Auto);
                    pb::AgentApprovalMode {
                        agent: agent.agent_id,
                        mode: mode as i32,
                    }
                })
                .collect(),
        })
    }

    /// `set_approval_mode` (9.6), then `tools_changed` for every
    /// organization.
    pub(crate) fn set_approval_mode(&self, set: pb::SetApprovalMode) -> Result<pb::ApprovalModes, EngineError> {
        let mode = match pb::ApprovalMode::try_from(set.mode) {
            Ok(mode @ (pb::ApprovalMode::Auto | pb::ApprovalMode::Ask)) => mode,
            _ => return Err(EngineError::invalid("an approval mode is AUTO or ASK")),
        };
        self.store(|s| {
            if s.agent(&set.agent)?.is_none() {
                return Err(pitwall_store::StoreError::NotFound(format!("no agent {}", set.agent)));
            }
            s.set_approval_mode(&set.agent, mode, now_ms())
        })?;
        tracing::info!(agent = %set.agent, mode = mode.as_str_name(), "the approval mode of an agent changed");
        // The mode is in the digest of each process (`ToolStart::mode`):
        // every live process of that agent stops, an idle one at once.
        self.tools_changed("", "");
        self.list_approval_modes()
    }

    /// The mode of one agent entry: `AUTO` when no row. Read once for each
    /// start of a process, into `ToolStart::mode` (`tool_start_of`), so the
    /// start of every kind and its digest hold the same mode; and by the hub
    /// at each call of an outside tool.
    pub(crate) fn approval_mode(&self, agent: &str) -> Result<pb::ApprovalMode, EngineError> {
        self.store(|s| s.approval_mode(agent))
    }
}
