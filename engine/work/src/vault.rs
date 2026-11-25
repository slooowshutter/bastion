//! Card E1803. The Vault (CONTRACTS-18.md section 2): every key Bastion
//! needs, kept on the host in `state/vault.json` (and the ElevenLabs row as a
//! view on `state/voice.json`), never sent back. The lead's stubs: E1803
//! writes the bodies.

use pitwall_core::{EngineError, Secret};
use pitwall_protocol::pb;

use crate::engine::Engine;

/// The answer of a command whose card is not built yet.
fn not_built(what: &str) -> EngineError {
    EngineError::internal(what, "not built yet (card E1803)")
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

    /// The value of one key of `state/vault.json`, for the other modules of
    /// the engine (E1801 reads `x_client_id`). None when not set or when the
    /// file cannot be read. Written by the lead so that E1801 does not wait
    /// for E1803; E1803 keeps it reading the file it writes.
    // ponytail: unused until E1801 calls it.
    #[allow(dead_code)]
    pub(crate) fn vault_value(&self, key_id: &str) -> Option<Secret> {
        let text = std::fs::read_to_string(self.paths().state().join("vault.json")).ok()?;
        let file: serde_json::Value = serde_json::from_str(&text).ok()?;
        file["keys"].as_array()?.iter().find(|key| key["key_id"] == key_id)?["value"]
            .as_str()
            .filter(|value| !value.is_empty())
            .map(|value| Secret::new(value.to_owned()))
    }
}
