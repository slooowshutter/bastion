//! Card E8 (lead). The devices that may connect, and their tokens.
//! CONTRACTS.md section 11.2. From part 7, card E704: keyed devices in the
//! same file (CONTRACTS-7.md 12.1). The two slots of part 7 (the host key and
//! the pairing book, 3.1) are of the shared change S1.

use std::io::Write;
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::sync::{Arc, OnceLock};

use pitwall_core::{EngineError, not_built};
use pitwall_protocol::pb::{self, ErrorCode};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use subtle::ConstantTimeEq;

use crate::keys::HostKey;
use crate::pairing::PairBook;

/// The device of the tool `pitwall` (CONTRACTS.md section 9.1). It works on
/// the local socket only.
pub const CLI_DEVICE_ID: &str = "00000000-0000-4000-8000-00000000c11d";

/// The result of a token check.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DeviceCheck {
    Ok,
    /// No such device, or a wrong token.
    Unknown,
    Revoked,
}

#[derive(Debug, Default, Serialize, Deserialize)]
struct File {
    version: u32,
    devices: Vec<Device>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
struct Device {
    device_id: String,
    name: String,
    /// Lower-case hex of the SHA-256 of the token.
    token_sha256: String,
    revoked: bool,
}

/// One device of `devices.json`, as `list` gives it (CONTRACTS-7.md 8.2,
/// `pitwall token list`).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DeviceEntry {
    pub device_id: String,
    pub name: String,
    /// True for a keyed device (a `public_key` in the file), false for a
    /// token device.
    pub keyed: bool,
    /// `UNSPECIFIED` for a token device.
    pub kind: pb::DeviceKind,
    /// 0 for a token device.
    pub paired_ms: u64,
    /// Empty for a token device.
    pub approved_by: String,
    pub revoked: bool,
}

/// What the keyed handshake reads of one device (CONTRACTS-7.md 3.2 host
/// step 6).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct KeyedDevice {
    /// `P256_PUBLIC_KEY_BYTES`. Empty for a token device.
    pub public_key: Vec<u8>,
    pub revoked: bool,
}

/// A device that the owner allowed (CONTRACTS-7.md 4.5), as `store_paired`
/// writes it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PairedDevice {
    pub device_id: String,
    pub name: String,
    /// `PHONE` or `MAC`.
    pub kind: pb::DeviceKind,
    /// `P256_PUBLIC_KEY_BYTES`, SEC1 uncompressed.
    pub public_key: Vec<u8>,
    pub paired_ms: u64,
    /// The device ID of the approver (`CLI_DEVICE_ID` for the tool).
    pub approved_by: String,
}

/// The file `state/devices.json`: for each device its ID, its name, the
/// SHA-256 of its token and a revoked mark. The token itself is never stored.
///
/// It also holds what part 7 keeps in memory beside the file (CONTRACTS-7.md
/// 3.1, 12.3): the slot of the host key and the pairing book, each in an
/// `Arc`, so every clone of a store shares them.
#[derive(Debug, Clone)]
pub struct DeviceStore {
    file: PathBuf,
    host_key: Arc<OnceLock<HostKey>>,
    pair_book: Arc<PairBook>,
}

impl DeviceStore {
    /// Opens the store. A missing file is an empty store. A file that does
    /// not parse is an error. Sync, with no task and no runtime: the tool
    /// opens a store with neither (CONTRACTS-7.md 3.1).
    pub fn open(file: &Path) -> Result<DeviceStore, EngineError> {
        let store = DeviceStore {
            file: file.to_path_buf(),
            host_key: Arc::new(OnceLock::new()),
            pair_book: Arc::new(PairBook::new()),
        };
        store.read()?;
        Ok(store)
    }

    /// The path of `devices.json`. The host key file is in the same folder
    /// (`keys::key_file`).
    pub(crate) fn file(&self) -> &Path {
        &self.file
    }

    /// The slot of the host key (CONTRACTS-7.md 3.1). Card E703 fills it
    /// (`keys::load_at_start`, `keys::host_key`); nothing else touches it.
    pub(crate) fn host_key_slot(&self) -> &OnceLock<HostKey> {
        &self.host_key
    }

    /// The pairing book of this engine (CONTRACTS-7.md 3.1, 12.3). Public
    /// only so that the acceptance tests outside the crate (E714, E716, E715,
    /// E706) reach the book of the store that a host serves with.
    #[doc(hidden)]
    pub fn pair_book(&self) -> &PairBook {
        &self.pair_book
    }

    /// Every device of the file, in the order of the file (for `pitwall
    /// token list`, CONTRACTS-7.md 8.2). A file that cannot be read or does
    /// not parse is an error.
    pub fn list(&self) -> Result<Vec<DeviceEntry>, EngineError> {
        not_built("E704")
    }

    /// True when `device_id` is a keyed device of the file that is not
    /// revoked (for `register_push`, CONTRACTS-7.md 7.3). A file that cannot
    /// be read is false, and the cause goes to the log.
    pub fn is_keyed(&self, device_id: &str) -> bool {
        let _ = device_id;
        not_built("E704")
    }

    /// The entry of `device_id` for the keyed handshake (CONTRACTS-7.md 3.2
    /// host step 6): `Some` for every device of the file, keyed or token
    /// (a token device has an empty key), with its revoked mark; `None` when
    /// the file has no such device. A file that cannot be read is `None`, and
    /// the cause goes to the log. It reads the file at each call, as `check`.
    pub fn key_of(&self, device_id: &str) -> Option<KeyedDevice> {
        let _ = device_id;
        not_built("E704")
    }

    /// Adds a keyed device to the file (CONTRACTS-7.md 12.1), under the
    /// lock of `devices.lock`: `token_sha256` empty, `revoked` false, and
    /// `kind` (`"phone"` or `"mac"`), `public_key` (`"04"` and 128 lower-case
    /// hex characters), `paired_ms` and `approved_by`. An entry with the same
    /// ID is replaced. A device ID that is not valid, a kind that is not
    /// `PHONE` or `MAC`, or a key that is not 65 bytes is `INVALID_ARGUMENT`;
    /// a write that fails is `INTERNAL` with its cause. A token device
    /// written before keeps its four fields byte for byte, and a later
    /// `issue` or `revoke` keeps the four keys of a keyed device.
    pub fn store_paired(&self, device: &PairedDevice) -> Result<(), EngineError> {
        let _ = device;
        not_built("E704")
    }

    /// Adds a device, or gives a new token to a device that exists (which
    /// also takes a revoked mark away), and returns the new token: 32 random
    /// bytes as 64 hex characters. This is the only moment when the token is
    /// visible.
    pub fn issue(&self, device_id: &str, name: &str) -> Result<String, EngineError> {
        if !pitwall_protocol::ids::is_valid_id(device_id) {
            return Err(EngineError::invalid(format!("not a device ID: {device_id}")));
        }
        let token = hex::encode(rand::random::<[u8; 32]>());
        self.change(|file| {
            file.devices.retain(|d| d.device_id != device_id);
            file.devices.push(Device {
                device_id: device_id.to_string(),
                name: name.to_string(),
                token_sha256: digest(&token),
                revoked: false,
            });
            Ok(())
        })?;
        Ok(token)
    }

    /// Marks a device as revoked. `NOT_FOUND` for an unknown device.
    pub fn revoke(&self, device_id: &str) -> Result<(), EngineError> {
        self.change(|file| {
            let device = file
                .devices
                .iter_mut()
                .find(|d| d.device_id == device_id)
                .ok_or_else(|| EngineError::not_found(format!("no device {device_id}")))?;
            device.revoked = true;
            Ok(())
        })
    }

    /// Reads the file, changes it and writes it, under a lock on
    /// `devices.lock`. The engine and the tool `pitwall token` are two
    /// processes that change this file: without the lock, one of two changes
    /// at the same moment is lost.
    fn change(&self, change: impl FnOnce(&mut File) -> Result<(), EngineError>) -> Result<(), EngineError> {
        let io = |error: std::io::Error| EngineError::new(ErrorCode::Internal, format!("the device file cannot be locked: {error}"));
        if let Some(folder) = self.file.parent() {
            std::fs::create_dir_all(folder).map_err(io)?;
            std::fs::set_permissions(folder, std::fs::Permissions::from_mode(0o700)).map_err(io)?;
        }
        let lock = std::fs::OpenOptions::new()
            .write(true)
            .create(true)
            .truncate(false)
            .mode(0o600)
            .open(self.file.with_extension("lock"))
            .map_err(io)?;
        // The lock ends when `lock` closes, at the end of this function.
        rustix::fs::flock(&lock, rustix::fs::FlockOperation::LockExclusive).map_err(|e| io(e.into()))?;
        let mut file = self.read()?;
        change(&mut file)?;
        self.write(&file)
    }

    /// Checks a token in constant time. It reads the file at each call, so
    /// `pitwall token` works on a running engine. A file that cannot be read
    /// refuses every device, and the cause goes to the log.
    // ponytail: one small file read for each handshake. Cache it by its
    // change time when handshakes become frequent.
    pub fn check(&self, device_id: &str, token: &str) -> DeviceCheck {
        let file = match self.read() {
            Ok(file) => file,
            Err(error) => {
                tracing::error!(%error, "the device file cannot be read, every device is refused");
                return DeviceCheck::Unknown;
            }
        };
        let given = digest(token);
        // Compare against every device, so the time does not show which ID exists.
        let mut result = DeviceCheck::Unknown;
        for device in &file.devices {
            let same_id = device.device_id.as_bytes().ct_eq(device_id.as_bytes());
            let same_token = device.token_sha256.as_bytes().ct_eq(given.as_bytes());
            if bool::from(same_id) {
                if device.revoked {
                    result = DeviceCheck::Revoked;
                } else if bool::from(same_token) {
                    result = DeviceCheck::Ok;
                }
            }
        }
        result
    }

    /// True when the file has an entry for the device, revoked or not. A
    /// file that cannot be read says true, so that a caller that removes
    /// what is unknown removes nothing on a read error; the cause goes to
    /// the log.
    pub fn known(&self, device_id: &str) -> bool {
        match self.read() {
            Ok(file) => file.devices.iter().any(|d| d.device_id == device_id),
            Err(error) => {
                tracing::error!(%error, "the device file cannot be read");
                true
            }
        }
    }

    fn read(&self) -> Result<File, EngineError> {
        match std::fs::read(&self.file) {
            Ok(bytes) => serde_json::from_slice(&bytes).map_err(|e| EngineError::internal("the device file does not parse", e)),
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(File {
                version: 1,
                devices: Vec::new(),
            }),
            Err(error) => Err(EngineError::internal("the device file cannot be read", error)),
        }
    }

    /// Writes a new file with mode 0600 beside the old one and renames it.
    /// The temp file is `devices.json.tmp` and keeps that name: the test
    /// `e716_allow_write_fails_is_internal` puts a folder there to make the
    /// write fail.
    fn write(&self, file: &File) -> Result<(), EngineError> {
        let io = |error: std::io::Error| EngineError::new(ErrorCode::Internal, format!("the device file cannot be written: {error}"));
        if let Some(folder) = self.file.parent() {
            std::fs::create_dir_all(folder).map_err(io)?;
            std::fs::set_permissions(folder, std::fs::Permissions::from_mode(0o700)).map_err(io)?;
        }
        let temp = self.file.with_extension("json.tmp");
        let bytes = serde_json::to_vec_pretty(file).map_err(|e| EngineError::internal("the device file cannot be encoded", e))?;
        let mut handle = std::fs::OpenOptions::new()
            .write(true)
            .create(true)
            .truncate(true)
            .mode(0o600)
            .open(&temp)
            .map_err(io)?;
        handle.write_all(&bytes).map_err(io)?;
        handle.sync_all().map_err(io)?;
        std::fs::rename(&temp, &self.file).map_err(io)
    }
}

fn digest(token: &str) -> String {
    hex::encode(Sha256::digest(token.as_bytes()))
}

#[cfg(test)]
mod tests {
    use super::*;

    const DEVICE: &str = "0b9f1c5e-6a1d-4c58-9d0e-2f6f3a7b8c91";
    const OTHER: &str = "7c2e9a4d-3b1f-4e6a-8c5d-9f0a1b2c3d4e";

    #[test]
    fn e08_issue_check_revoke() {
        let dir = tempfile::tempdir().expect("temp dir");
        let file = dir.path().join("state/devices.json");
        let store = DeviceStore::open(&file).expect("open");
        assert_eq!(store.check(DEVICE, "anything"), DeviceCheck::Unknown, "an empty store knows nobody");

        let token = store.issue(DEVICE, "laptop").expect("issue");
        assert_eq!(token.len(), 64);
        assert!(token.bytes().all(|b| b.is_ascii_hexdigit()));
        assert_eq!(store.check(DEVICE, &token), DeviceCheck::Ok);
        assert_eq!(store.check(DEVICE, "wrong"), DeviceCheck::Unknown);
        assert_eq!(store.check(DEVICE, ""), DeviceCheck::Unknown);
        assert_eq!(
            store.check(OTHER, &token),
            DeviceCheck::Unknown,
            "the right token of another device"
        );

        let text = std::fs::read_to_string(&file).expect("the file");
        assert!(!text.contains(&token), "the token itself must not be on disk");
        assert_eq!(std::fs::metadata(&file).expect("metadata").permissions().mode() & 0o777, 0o600);
        assert_eq!(
            std::fs::metadata(file.parent().expect("parent"))
                .expect("metadata")
                .permissions()
                .mode()
                & 0o777,
            0o700
        );

        // A second store on the same file sees the device: a running engine sees `pitwall token new`.
        let second = DeviceStore::open(&file).expect("open again");
        assert_eq!(second.check(DEVICE, &token), DeviceCheck::Ok);

        store.revoke(DEVICE).expect("revoke");
        assert_eq!(second.check(DEVICE, &token), DeviceCheck::Revoked);
        assert_eq!(
            second.check(DEVICE, "wrong"),
            DeviceCheck::Revoked,
            "a revoked device is revoked with any token"
        );
        assert_eq!(store.revoke(OTHER).expect_err("unknown device").code, ErrorCode::NotFound);

        // A new token brings the device back, and the old token is dead.
        let fresh = store.issue(DEVICE, "laptop").expect("issue again");
        assert_ne!(fresh, token);
        assert_eq!(store.check(DEVICE, &fresh), DeviceCheck::Ok);
        assert_eq!(store.check(DEVICE, &token), DeviceCheck::Unknown);
    }

    #[test]
    fn e415a_known_holds_revoked_devices_too() {
        let dir = tempfile::tempdir().expect("temp dir");
        let store = DeviceStore::open(&dir.path().join("devices.json")).expect("open");
        assert!(!store.known(DEVICE), "an empty store knows nobody");
        store.issue(DEVICE, "laptop").expect("issue");
        assert!(store.known(DEVICE));
        assert!(!store.known(OTHER));
        store.revoke(DEVICE).expect("revoke");
        assert!(store.known(DEVICE), "a revoked device is still in the file");
    }

    #[test]
    fn e08_bad_device_file_and_bad_id() {
        let dir = tempfile::tempdir().expect("temp dir");
        let file = dir.path().join("devices.json");
        std::fs::write(&file, b"{ not json").expect("write");
        assert!(DeviceStore::open(&file).is_err(), "a file that does not parse is an error");
        assert_eq!(std::fs::read(&file).expect("read"), b"{ not json", "and it is not replaced");

        let store = DeviceStore::open(&dir.path().join("other.json")).expect("open");
        assert_eq!(store.issue("not-an-id", "x").expect_err("bad ID").code, ErrorCode::InvalidArgument);
    }
}
