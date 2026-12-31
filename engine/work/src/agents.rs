//! Card E56. The two commands of the registry of agents, `upsert_agent`
//! and `remove_agent` (CONTRACTS-5.md section 2, 3.1, 3.2), on top of the
//! table of `bastion_store::agents`, and the registry in the `host`
//! snapshot (`HostSnapshot.agents`, the events `agent_upserted` and
//! `agent_removed`).
//!
//! The lead joined both commands to the engine (`engine.rs`). Neither
//! command's result is stored, and neither runs beside the others
//! (section 2): both are short calls of the store.

use bastion_core::EngineError;
use bastion_protocol::pb;

use crate::engine::{Engine, now_ms};

impl Engine {
    /// `upsert_agent { agent }` (section 2). `INVALID_ARGUMENT` with no
    /// `agent`. Else `Store::upsert_agent` with the time of now, then the
    /// entry as stored goes into `HostSnapshot.agents` (it replaces the
    /// entry with the same `agent_id`, or comes last) with the event
    /// `agent_upserted`, and is the result. An error of the store is the
    /// error of the command, with nothing published.
    pub(crate) async fn upsert_agent(&self, upsert: pb::UpsertAgent) -> Result<pb::Agent, EngineError> {
        let agent = upsert.agent.ok_or_else(|| EngineError::invalid("upsert_agent needs an agent"))?;
        // Part 30 (CONTRACTS-30.md 4.3): an entry that a thread of Chief
        // runs on keeps a family, so its built-in tools stay off.
        self.refuse_thread_entry(&agent)?;
        let (stored, revoked) = self.store(|s| {
            let approved = s.approval_mode(&agent.agent_id)? == pb::ApprovalMode::ApproveAll;
            let stored = s.upsert_agent(&agent, now_ms())?;
            let revoked = approved && s.approval_mode(&agent.agent_id)? != pb::ApprovalMode::ApproveAll;
            Ok((stored, revoked))
        })?;
        self.tool_agents_changed().await;
        if revoked {
            self.restart_for_tools("", "").await;
        }
        self.registry().publish(|snapshot| {
            crate::engine::upsert(&mut snapshot.agents, &stored, |old| old.agent_id == stored.agent_id);
            Some(pb::host_event::Event::AgentUpserted(stored.clone()))
        });
        Ok(stored)
    }

    /// `remove_agent { agent_id }` (section 2). `Store::remove_agent`, then
    /// the entry leaves `HostSnapshot.agents` with the event `agent_removed`
    /// (`Removed.id` = the `agent_id`). An error of the store is the error
    /// of the command, with nothing published.
    pub(crate) async fn remove_agent(&self, remove: pb::RemoveAgent) -> Result<(), EngineError> {
        self.store(|s| s.remove_agent(&remove.agent_id))?;
        self.tool_agents_changed().await;
        self.registry().publish(|snapshot| {
            snapshot.agents.retain(|old| old.agent_id != remove.agent_id);
            Some(pb::host_event::Event::AgentRemoved(pb::Removed {
                id: remove.agent_id.clone(),
            }))
        });
        Ok(())
    }

    /// At each start of the engine (3.2): `Store::add_built_in_agents`,
    /// then every entry (`Store::agents`) into `HostSnapshot.agents`, with
    /// no event (the snapshot of a start). An error of the store fails the
    /// start of the engine, as every other read of the store at a start.
    pub(crate) fn publish_agents(&self) -> Result<(), EngineError> {
        // The memory of the tools reads the entries when it loads.
        self.store(|s| s.add_built_in_agents(now_ms()))?;
        let agents = self.store(|s| s.agents())?;
        self.registry().publish(|snapshot| {
            snapshot.agents = agents;
            None
        });
        Ok(())
    }

    /// The agents that `run_agent` lists and takes follow the registry
    /// (CONTRACTS-4.md 13.1): the memory of the tools gets the entries of
    /// now. It is loaded first, or its load that runs is waited for, so a
    /// change during that load lands. The read and the set are one store
    /// call: two changes at once never leave the older list. A store that
    /// fails leaves the list it had.
    async fn tool_agents_changed(&self) {
        let memory = match self.tool_memory().await {
            Ok(memory) => memory,
            Err(error) => {
                tracing::error!(%error, "the agents of run_agent were not read again");
                return;
            }
        };
        let read = self.store(|s| {
            memory.set_agents(run_agent_names(&s.agents()?));
            Ok(())
        });
        if let Err(error) = read {
            tracing::error!(%error, "the agents of run_agent were not read again");
        }
    }
}

/// The agents of `run_agent` (CONTRACTS-4.md 13.1): the ID and the name of
/// each entry of the registry, in its order.
pub(crate) fn run_agent_names(agents: &[pb::Agent]) -> Vec<(String, String)> {
    agents.iter().map(|agent| (agent.agent_id.clone(), agent.name.clone())).collect()
}
