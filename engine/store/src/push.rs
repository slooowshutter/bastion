//! Card E707b. The table `push_target`: the push token of each paired phone
//! (CONTRACTS-7.md 12.2, 7.3). Migration `0007_part7.sql` makes it.
//!
//! The column `environment` holds `sandbox` or `production`; the row holds
//! `pb::PushEnvironment::Sandbox` or `Production`. `UNSPECIFIED` is never
//! stored.

use pitwall_protocol::not_built;
use pitwall_protocol::pb;

use crate::{Result, Store};

/// One row of `push_target`: what the device `device_id` gave in its last
/// `register_push` (7.3). No `Debug` that shows the token: see below.
#[derive(Clone, PartialEq, Eq)]
pub struct PushTargetRow {
    pub device_id: String,
    /// The device token of Apple, lower-case hex, as the device sent it.
    pub token: String,
    /// `SANDBOX` or `PRODUCTION`.
    pub environment: pb::PushEnvironment,
    /// The bundle ID of the app, for example "dev.pitwall.phone".
    pub topic: String,
    /// When the row was written, milliseconds since 1970.
    pub updated_ms: u64,
}

impl std::fmt::Debug for PushTargetRow {
    /// A log line names a token by its first 8 characters only (7.3).
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        let token: String = self.token.chars().take(8).collect();
        f.debug_struct("PushTargetRow")
            .field("device_id", &self.device_id)
            .field("token", &format_args!("{token}…"))
            .field("environment", &self.environment)
            .field("topic", &self.topic)
            .field("updated_ms", &self.updated_ms)
            .finish()
    }
}

impl Store {
    /// Writes the row of `row.device_id`, in place of the one before
    /// (7.3: "in place of the one before"). `StoreError::Invalid` for the
    /// environment `UNSPECIFIED`, and nothing is written. The other checks
    /// of 7.3 (the form of the token and of the topic) are the caller's.
    pub fn put_push_target(&self, _row: &PushTargetRow) -> Result<()> {
        not_built("E707b")
    }

    /// Every row, in the order of `device_id`. A value of `environment` that
    /// is not `sandbox` or `production` is `StoreError::Corrupt`.
    pub fn push_targets(&self) -> Result<Vec<PushTargetRow>> {
        not_built("E707b")
    }

    /// Removes the row of the device. No row: `Ok`, nothing changes
    /// (`remove_push` is safe to repeat, 7.3).
    pub fn remove_push_target(&self, _device_id: &str) -> Result<()> {
        not_built("E707b")
    }

    /// Removes the row of the device only when it still holds `token`: the
    /// answer of Apple that a token is gone (7.3, "Answers") must not remove
    /// the newer token that the device registered while the push was on its
    /// way. Returns true when a row was removed.
    pub fn remove_push_token(&self, _device_id: &str, _token: &str) -> Result<bool> {
        not_built("E707b")
    }
}
