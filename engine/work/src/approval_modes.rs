//! Card E1103. The approval mode of each agent (CONTRACTS-11.md 9.6).

use pitwall_core::EngineError;
use pitwall_protocol::not_built;
use pitwall_protocol::pb;

use crate::engine::Engine;

impl Engine {
    /// `list_approval_modes` (9.6): every agent entry of the host with its
    /// mode; no row is `AUTO`.
    pub(crate) fn list_approval_modes(&self) -> Result<pb::ApprovalModes, EngineError> {
        not_built("E1103")
    }

    /// `set_approval_mode` (9.6), then `tools_changed` for every
    /// organization.
    pub(crate) fn set_approval_mode(&self, set: pb::SetApprovalMode) -> Result<pb::ApprovalModes, EngineError> {
        let _ = set;
        not_built("E1103")
    }

    /// The mode of one agent entry at the start of its process: `AUTO` when
    /// no row. The lead wires the call in the start paths.
    // The lead wires the call after E1101 merges (CONTRACTS-11.md 9.6).
    #[allow(dead_code)]
    pub(crate) fn approval_mode(&self, agent: &str) -> Result<pb::ApprovalMode, EngineError> {
        let _ = agent;
        not_built("E1103")
    }
}
