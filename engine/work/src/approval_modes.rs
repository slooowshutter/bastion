//! Card E1203. The approval mode of each agent (CONTRACTS-12.md 9.6).

use std::collections::HashSet;

use bastion_core::EngineError;
use bastion_protocol::pb;

use crate::chats::family_of;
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
                        supports_approve_all: family_of(&agent).is_some(),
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
            Ok(mode @ (pb::ApprovalMode::Auto | pb::ApprovalMode::Ask | pb::ApprovalMode::ApproveAll)) => mode,
            _ => return Err(EngineError::invalid("unknown approval mode")),
        };
        self.store(|s| {
            let Some(agent) = s.agent(&set.agent)? else {
                return Err(bastion_store::StoreError::NotFound(format!("no agent {}", set.agent)));
            };
            if mode == pb::ApprovalMode::ApproveAll && family_of(&agent).is_none() {
                return Err(bastion_store::StoreError::Refused("This agent manages its own permissions.".into()));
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
            while mode.is_automatic() && !parent.is_empty() {
                if !seen.insert(parent.clone()) {
                    return Ok(pb::ApprovalMode::Ask);
                }
                let Some(caller) = s.chat(&parent)? else {
                    return Ok(pb::ApprovalMode::Ask);
                };
                // Approve all requires every ancestor to have opted in.
                let caller_mode = s.approval_mode(&caller.agent)?;
                if caller_mode != pb::ApprovalMode::ApproveAll {
                    mode = caller_mode;
                }
                parent = s.parent_chat_id(&parent)?;
            }
            Ok(mode)
        })
    }

    /// Unknown families and failed lookups keep the hub's question.
    pub(crate) fn hub_approval_mode(&self, facts: &ChatFacts, agent: &str) -> pb::ApprovalMode {
        if facts.family.is_none() {
            return pb::ApprovalMode::Ask;
        }
        match self.chat_approval_mode(&facts.chat_id, agent) {
            Ok(mode) => mode,
            Err(error) => {
                tracing::error!(%error, chat = %facts.chat_id, "the approval mode of a chat could not be read: the engine asks");
                pb::ApprovalMode::Ask
            }
        }
    }
}
