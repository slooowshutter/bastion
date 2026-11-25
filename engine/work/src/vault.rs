//! Card E1603. The Vault (CONTRACTS-16.md section 2): every key Bastion
//! needs, kept on the host in `state/vault.json` (and the ElevenLabs row as a
//! view on `state/voice.json`), never sent back. The lead's stubs: E1603
//! writes the bodies.

use pitwall_core::{EngineError, Secret};
use pitwall_protocol::pb;

use crate::engine::Engine;

/// The answer of a command whose card is not built yet.
fn not_built(what: &str) -> EngineError {
    EngineError::internal(what, "not built yet (card E1603)")
}

impl Engine {
    /// `list_vault` (2.2).
    pub(crate) async fn list_vault(&self) -> Result<pb::Vault, EngineError> {
        Err(not_built("list_vault"))
    }

    /// `set_vault_key` (2.2). Approver only: the guard checked it.
    pub(crate) async fn set_vault_key(&self, set: pb::SetVaultKey) -> Result<pb::Vault, EngineError> {
        let _ = set;
        Err(not_built("set_vault_key"))
    }

    /// `remove_vault_key` (2.2). Approver only: the guard checked it.
    pub(crate) async fn remove_vault_key(&self, remove: pb::RemoveVaultKey) -> Result<pb::Vault, EngineError> {
        let _ = remove;
        Err(not_built("remove_vault_key"))
    }

    /// The value of one key, for the other modules of the engine (E1601
    /// reads `x_client_id`). None when not set.
    // ponytail: unused until the other card of part 16 calls it.
    #[allow(dead_code)]
    pub(crate) fn vault_value(&self, key_id: &str) -> Option<Secret> {
        let _ = key_id;
        None
    }
}
