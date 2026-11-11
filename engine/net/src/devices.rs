//! Card E8 (lead). The devices that may connect, and their tokens.
//! CONTRACTS.md section 11.2.

use std::path::Path;

use pitwall_core::{EngineError, not_built};

/// The result of a token check.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DeviceCheck {
    Ok,
    /// No such device, or a wrong token.
    Unknown,
    Revoked,
}

/// The file `state/devices.json`: for each device its ID, its name, the
/// SHA-256 of its token and a revoked mark. The token itself is never stored.
#[derive(Clone)]
pub struct DeviceStore {
    _private: (),
}

impl DeviceStore {
    /// Opens the store. A missing file is an empty store.
    pub fn open(file: &Path) -> Result<DeviceStore, EngineError> {
        let _ = file;
        not_built("E8")
    }

    /// Adds a device, or gives a new token to a device that exists, and
    /// returns the new token: 32 random bytes as 64 hex characters. This is
    /// the only moment when the token is visible.
    pub fn issue(&self, device_id: &str, name: &str) -> Result<String, EngineError> {
        let _ = (device_id, name);
        not_built("E8")
    }

    /// Marks a device as revoked. `NOT_FOUND` for an unknown device.
    pub fn revoke(&self, device_id: &str) -> Result<(), EngineError> {
        let _ = device_id;
        not_built("E8")
    }

    /// Checks a token in constant time. It reads the file again when the
    /// file changed, so `pitwall token` works on a running engine.
    pub fn check(&self, device_id: &str, token: &str) -> DeviceCheck {
        let _ = (device_id, token);
        not_built("E8")
    }
}
