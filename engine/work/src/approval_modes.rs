//! Card E1203. The approval mode of each agent (CONTRACTS-12.md 9.6).

use std::collections::HashSet;

use pitwall_core::EngineError;
use pitwall_protocol::pb;

use crate::engine::{Engine, now_ms};
use crate::tool_memory::ChatFacts;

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

    /// `set_approval_mode` (9.6), then the hook of `tools_changed` for
    /// every organization. It answers only after that hook marked every
    /// live process whose digest changed stale (card E1203c), so a prompt
    /// sent right after the answer never goes to a process of the old mode.
    pub(crate) async fn set_approval_mode(&self, set: pb::SetApprovalMode) -> Result<pb::ApprovalModes, EngineError> {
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
        self.restart_for_tools("", "").await;
        self.list_approval_modes()
    }

    /// The mode that the chat `chat_id` of the agent entry `agent` runs in
    /// (9.6): the mode of that entry; for a nested chat (`run_agent`,
    /// CONTRACTS-4.md section 13) the stricter of it and the mode of its
    /// caller, so an `ASK` caller never starts an `AUTO` chat. Read at each
    /// start of a process into `ToolStart::mode`, before each prompt
    /// (`wants_new_tools`), and by the hub at each call of an outside tool.
    /// A caller whose chat is gone counts as `ASK`.
    pub(crate) fn chat_approval_mode(&self, chat_id: &str, agent: &str) -> Result<pb::ApprovalMode, EngineError> {
        self.store(|s| {
            let mut mode = s.approval_mode(agent)?;
            let mut seen = HashSet::from([chat_id.to_string()]);
            let mut parent = s.parent_chat_id(chat_id)?;
            // `ASK` is the stricter: once there, no caller changes it.
            while mode == pb::ApprovalMode::Auto && !parent.is_empty() && seen.insert(parent.clone()) {
                let Some(caller) = s.chat(&parent)? else {
                    return Ok(pb::ApprovalMode::Ask);
                };
                mode = s.approval_mode(&caller.agent)?;
                parent = s.parent_chat_id(&parent)?;
            }
            Ok(mode)
        })
    }

    /// True when an outside tool in state `ON` of the chat runs with no
    /// question of the engine (9.6, the hub): its agent is of one of the
    /// three known families (`facts.family`; a plain ACP agent keeps the
    /// engine's question) and the chat runs in `AUTO`. A mode that cannot
    /// be read asks: the cause is logged.
    pub(crate) fn runs_unasked(&self, facts: &ChatFacts, agent: &str) -> bool {
        if facts.family.is_none() {
            return false;
        }
        match self.chat_approval_mode(&facts.chat_id, agent) {
            Ok(mode) => mode == pb::ApprovalMode::Auto,
            Err(error) => {
                tracing::error!(%error, chat = %facts.chat_id, "the approval mode of a chat could not be read: the engine asks");
                false
            }
        }
    }
}
