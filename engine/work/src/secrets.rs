//! Card E409 (lead). The protected store of the secrets of outside MCP
//! servers (CONTRACTS-4.md section 7): a file of mode 0600 in a folder of
//! mode 0700 in the state folder of the engine, on every host.
//!
//! | What | Value |
//! |---|---|
//! | The folder | `<root>/state/secrets/`, mode 0700. Made by `open` when it is missing; a folder with another mode is set to 0700, and that is logged |
//! | The file | `<root>/state/secrets/secrets.json`, mode 0600 |
//! | Its form | `{"version":1,"secrets":{"<server_id>/<slot>":"<value>",…}}` |
//! | A write | The whole file goes to `secrets.json.new` in the same folder, made with mode 0600 from its creation (never a `chmod` after), written, synced, then renamed over `secrets.json`; then the folder is synced. One write at a time |
//!
//! Every file call runs in `tokio::task::spawn_blocking`. No error, no log
//! line and no `Debug` holds a value. The file is not a boundary against an
//! agent of the same user (7.1).

use pitwall_core::{EngineError, Paths, not_built};
use pitwall_protocol::pb::ErrorCode;

pub use pitwall_core::Secret;

/// The secrets of every outside server, in memory and in the file.
pub struct SecretStore {
    _private: (),
}

impl SecretStore {
    /// Makes `state/secrets/` (mode 0700) when it is missing, and reads
    /// `secrets.json` into memory; no file is an empty store. A file that
    /// does not parse: the store opens anyway, logs `SecretError::Corrupt`,
    /// keeps the file as it is, holds no secret (each server that needs one
    /// is `FAILED` with "A secret is missing: <slot>."), and refuses every
    /// later `put`, `remove` and `remove_server` with `SecretError::Corrupt`,
    /// so a write never replaces a file that held secrets. Only an error of
    /// the folder itself (it cannot be made or set to 0700) is an `Err`.
    pub async fn open(paths: &Paths) -> Result<SecretStore, SecretError> {
        let _ = paths;
        not_built("E409")
    }

    /// Writes one slot of a server (the whole file, as the table above says).
    pub async fn put(&self, server_id: &str, slot: &str, value: &Secret) -> Result<(), SecretError> {
        let _ = (server_id, slot, value);
        not_built("E409")
    }

    /// One slot of a server, from memory. `None`: no value.
    pub async fn get(&self, server_id: &str, slot: &str) -> Result<Option<Secret>, SecretError> {
        let _ = (server_id, slot);
        not_built("E409")
    }

    /// Removes one slot. No value: Ok.
    pub async fn remove(&self, server_id: &str, slot: &str) -> Result<(), SecretError> {
        let _ = (server_id, slot);
        not_built("E409")
    }

    /// Every slot of the server.
    pub async fn remove_server(&self, server_id: &str) -> Result<(), SecretError> {
        let _ = server_id;
        not_built("E409")
    }

    /// The slots of the server that hold a value, from memory: `McpServer.secrets_set`.
    pub fn slots(&self, server_id: &str) -> Vec<String> {
        let _ = server_id;
        not_built("E409")
    }

    /// True when the file did not parse at `open`.
    pub fn is_corrupt(&self) -> bool {
        not_built("E409")
    }
}

/// An error of the protected store. Never holds a value.
#[derive(Debug, thiserror::Error)]
pub enum SecretError {
    #[error("the secrets file: {0}")]
    Io(#[from] std::io::Error),
    #[error("The secrets file of the engine does not parse. Run `pitwall doctor` on the host.")]
    Corrupt,
}

impl From<SecretError> for EngineError {
    /// `Corrupt` → `FAILED_PRECONDITION` with its fixed text; `Io` → `INTERNAL` with the cause.
    fn from(error: SecretError) -> EngineError {
        let _ = (error, ErrorCode::Internal);
        not_built("E409")
    }
}
