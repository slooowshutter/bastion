//! Card E1802. Build it and Asks (CONTRACTS-18.md section 5): a post or an
//! idea becomes a workspace, its `.context/` files, an agent and its first
//! message; every such ask is listed. The table is `pitwall_store::asks`.
//! The lead's stubs: E1802 writes the bodies.

use pitwall_core::EngineError;
use pitwall_protocol::pb;
use pitwall_term::registry::Caller;

use crate::engine::Engine;

/// The answer of a command whose card is not built yet.
fn not_built(what: &str) -> EngineError {
    EngineError::internal(what, "not built yet (card E1802)")
}

impl Engine {
    /// `start_build` (5.1): the ask is stored and answered at once; the rest
    /// runs on the host after the answer.
    pub(crate) async fn start_build(&self, start: pb::StartBuild, caller: &Caller) -> Result<pb::Ask, EngineError> {
        let _ = (start, caller);
        Err(not_built("start_build"))
    }

    /// `list_asks` (5.4), newest first.
    pub(crate) async fn list_asks(&self) -> Result<pb::Asks, EngineError> {
        Err(not_built("list_asks"))
    }
}
