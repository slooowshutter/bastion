//! Card E56. The two commands of the registry of agents, `upsert_agent`
//! and `remove_agent` (CONTRACTS-5.md section 2, 3.1, 3.2), on top of the
//! table of `pitwall_store::agents`, and the registry in the `host`
//! snapshot (`HostSnapshot.agents`, the events `agent_upserted` and
//! `agent_removed`).
//!
//! The lead joined both commands to the engine (`engine.rs`). Neither
//! command's result is stored, and neither runs beside the others
//! (section 2): both are short calls of the store.

use pitwall_core::EngineError;
use pitwall_protocol::not_built;
use pitwall_protocol::pb;

use crate::engine::Engine;

impl Engine {
    /// `upsert_agent { agent }` (section 2). `INVALID_ARGUMENT` with no
    /// `agent`. Else `Store::upsert_agent` with the time of now, then the
    /// entry as stored goes into `HostSnapshot.agents` (it replaces the
    /// entry with the same `agent_id`, or comes last) with the event
    /// `agent_upserted`, and is the result. An error of the store is the
    /// error of the command, with nothing published.
    pub(crate) async fn upsert_agent(&self, upsert: pb::UpsertAgent) -> Result<pb::Agent, EngineError> {
        let _ = upsert;
        not_built("E56")
    }

    /// `remove_agent { agent_id }` (section 2). `Store::remove_agent`, then
    /// the entry leaves `HostSnapshot.agents` with the event `agent_removed`
    /// (`Removed.id` = the `agent_id`). An error of the store is the error
    /// of the command, with nothing published.
    pub(crate) async fn remove_agent(&self, remove: pb::RemoveAgent) -> Result<(), EngineError> {
        let _ = remove;
        not_built("E56")
    }

    /// At each start of the engine (3.2): `Store::add_built_in_agents`,
    /// then every entry (`Store::agents`) into `HostSnapshot.agents`, with
    /// no event (the snapshot of a start). An error of the store fails the
    /// start of the engine, as every other read of the store at a start.
    /// The lead does not call it yet: the card adds the one call (see its
    /// text).
    #[allow(dead_code)] // The card adds its call, and takes this line out.
    pub(crate) fn publish_agents(&self) -> Result<(), EngineError> {
        not_built("E56")
    }
}
