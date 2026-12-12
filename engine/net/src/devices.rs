//! Card E8 (lead). The devices that may connect, and their tokens.
//! CONTRACTS.md section 11.2. From part 7, card E704: keyed devices in the
//! same file (CONTRACTS-7.md 12.1). The two slots of part 7 (the host key and
//! the pairing book, 3.1) are of the shared change S1.

use std::io::Write;
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::sync::{Arc, OnceLock};

use bastion_core::EngineError;
use bastion_core::limits::P256_PUBLIC_KEY_BYTES;
use bastion_protocol::pb::{self, ErrorCode};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use subtle::ConstantTimeEq;

use crate::keys::HostKey;
use crate::links::Links;
use crate::pairing::PairBook;

/// The device of the tool `bastion` (CONTRACTS.md section 9.1). It works on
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
    /// The four keys of a keyed device (CONTRACTS-7.md 12.1). A token device
    /// has none of them, and they are left out of its entry so that it stays
    /// byte for byte what the code before part 7 wrote.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    kind: Option<String>,
    /// `"04"` and 128 lower-case hex characters.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    public_key: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    paired_ms: Option<u64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    approved_by: Option<String>,
}

impl Device {
    fn keyed(&self) -> bool {
        self.public_key.is_some()
    }

    fn kind(&self) -> pb::DeviceKind {
        match self.kind.as_deref() {
            Some(KIND_PHONE) => pb::DeviceKind::Phone,
            Some(KIND_MAC) => pb::DeviceKind::Mac,
            _ => pb::DeviceKind::Unspecified,
        }
    }
}

/// Decodes a key of the file: `P256_PUBLIC_KEY_BYTES`, SEC1 uncompressed,
/// as `store_paired` writes it. The error says why, for the log.
fn decode_key(text: &str) -> Result<Vec<u8>, String> {
    match hex::decode(text) {
        Ok(bytes) if bytes.len() == P256_PUBLIC_KEY_BYTES && bytes.first() == Some(&0x04) => Ok(bytes),
        Ok(bytes) => Err(format!("{} bytes, not {P256_PUBLIC_KEY_BYTES} starting with 0x04", bytes.len())),
        Err(error) => Err(format!("not hex: {error}")),
    }
}

const KIND_PHONE: &str = "phone";
const KIND_MAC: &str = "mac";

/// The key that `key_of` gives for a keyed entry whose key is broken. No
/// SEC1 point starts with 0x00 at this length, so no signature verifies
/// against it, and it is not empty, so the entry is never read as a token
/// device (an approver, 4.5).
const BROKEN_KEY: [u8; P256_PUBLIC_KEY_BYTES] = [0; P256_PUBLIC_KEY_BYTES];

/// A key in the file form that `key_of` decodes when the ID has no key, so a
/// known and an unknown ID cost the same work.
const DUMMY_KEY_HEX: &str =
    "0400000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000";

/// What `find` reads of one device ID.
struct Found {
    device: KeyedDevice,
    /// A keyed entry whose key does not decode.
    broken: bool,
}

/// One device of `devices.json`, as `list` gives it (CONTRACTS-7.md 8.2,
/// `bastion token list`).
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
    /// Part 20 (CONTRACTS-8.md 20.3): the connections over the tailnet and
    /// the tests of their links.
    links: Arc<Links>,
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
            links: Arc::default(),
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

    /// The tailnet links of this engine (part 20, CONTRACTS-8.md section 20).
    pub fn links(&self) -> &Arc<Links> {
        &self.links
    }

    /// Every device of the file, in the order of the file (for `bastion
    /// token list`, CONTRACTS-7.md 8.2). A file that cannot be read or does
    /// not parse is an error.
    pub fn list(&self) -> Result<Vec<DeviceEntry>, EngineError> {
        Ok(self
            .read()?
            .devices
            .iter()
            .map(|d| DeviceEntry {
                device_id: d.device_id.clone(),
                name: d.name.clone(),
                keyed: d.keyed(),
                kind: d.kind(),
                paired_ms: d.paired_ms.unwrap_or(0),
                approved_by: d.approved_by.clone().unwrap_or_default(),
                revoked: d.revoked,
            })
            .collect())
    }

    /// True when `device_id` is a keyed device of the file that is not
    /// revoked (for `register_push`, CONTRACTS-7.md 7.3). A file that cannot
    /// be read is false, and the cause goes to the log.
    pub fn is_keyed(&self, device_id: &str) -> bool {
        self.find(device_id)
            .is_some_and(|f| !f.device.revoked && !f.broken && !f.device.public_key.is_empty())
    }

    /// True when `device_id` is a token device that may approve a pairing
    /// (CONTRACTS-7.md 4.4, 4.5; `pair_answer` uses it, the local socket is
    /// the other approver): the file knows it, and every entry of the ID is
    /// not revoked, has no key, and has a token hash of the right form (64
    /// lower-case hex characters, as `issue` writes it). A keyed device
    /// (with a broken key too), a revoked device, an unknown device, an entry
    /// with an empty or broken token hash, and a file that cannot be read
    /// (logged) are false: the check fails closed.
    pub fn is_approver(&self, device_id: &str) -> bool {
        let file = match self.read() {
            Ok(file) => file,
            Err(error) => {
                tracing::error!(%error, "the device file cannot be read, no device approves");
                return false;
            }
        };
        let token_form = |hash: &str| hash.len() == 64 && hash.bytes().all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f'));
        // Look at every device, as `check` does, so the time does not show which ID exists.
        let mut matched = false;
        let mut fails = false;
        for device in &file.devices {
            let same = bool::from(device.device_id.as_bytes().ct_eq(device_id.as_bytes()));
            let good = !device.revoked && device.public_key.is_none() && token_form(&device.token_sha256);
            matched |= same;
            fails |= same & !good;
        }
        matched & !fails
    }

    /// The entry of `device_id` for the keyed handshake (CONTRACTS-7.md 3.2
    /// host step 6): `Some` for every device of the file, keyed or token
    /// (a token device has an empty key), with its revoked mark; `None` when
    /// the file has no such device. A file that cannot be read is `None`, and
    /// the cause goes to the log. It reads the file at each call, as `check`.
    ///
    /// A keyed entry whose key does not decode (logged) is a keyed device
    /// that nobody can use: its key is `P256_PUBLIC_KEY_BYTES` zero bytes,
    /// which no signature verifies against, never the empty key of a token
    /// device. When the file holds the ID more than once, one revoked entry
    /// makes the device revoked, and a keyed entry wins over a token entry.
    pub fn key_of(&self, device_id: &str) -> Option<KeyedDevice> {
        self.find(device_id).map(|f| f.device)
    }

    /// The lookup of `key_of` and `is_keyed`.
    fn find(&self, device_id: &str) -> Option<Found> {
        let file = match self.read() {
            Ok(file) => file,
            Err(error) => {
                tracing::error!(%error, "the device file cannot be read, every keyed device is refused");
                return None;
            }
        };
        // Look at every device, as `check` does, so the time does not show which ID exists.
        let mut matched = false;
        let mut revoked = false;
        let mut key = None;
        for device in &file.devices {
            let same = bool::from(device.device_id.as_bytes().ct_eq(device_id.as_bytes()));
            matched |= same;
            revoked |= same & device.revoked;
            if same && device.public_key.is_some() {
                key = device.public_key.as_deref();
            }
        }
        // One decode in every case, for the same reason.
        let decoded = decode_key(key.unwrap_or(DUMMY_KEY_HEX));
        if !matched {
            return None;
        }
        let (public_key, broken) = match (key, decoded) {
            (None, _) => (Vec::new(), false),
            (Some(_), Ok(bytes)) => (bytes, false),
            (Some(_), Err(error)) => {
                tracing::error!(%device_id, %error, "the key of a device in the device file is broken, the device is refused");
                (BROKEN_KEY.to_vec(), true)
            }
        };
        Some(Found {
            device: KeyedDevice { public_key, revoked },
            broken,
        })
    }

    /// Adds a keyed device to the file (CONTRACTS-7.md 12.1), under the
    /// lock of `devices.lock`: `token_sha256` empty, `revoked` false, and
    /// `kind` (`"phone"` or `"mac"`), `public_key` (`"04"` and 128 lower-case
    /// hex characters), `paired_ms` and `approved_by`. Every entry with the
    /// same ID is replaced, so the file holds one entry for it. A revoked
    /// entry is replaced too, and the new one is not revoked: the pairing is
    /// the owner's act ("Allow", 4.5), and one `info` line says that a
    /// revoked device was paired again. A device ID that is not valid or is
    /// `CLI_DEVICE_ID`, a kind that is not `PHONE` or `MAC`, or a key that is
    /// not 65 bytes is `INVALID_ARGUMENT`; a write that fails is `INTERNAL`
    /// with its cause. A token device written before keeps its four fields
    /// byte for byte, and a later `issue` or `revoke` keeps the four keys of
    /// a keyed device.
    pub fn store_paired(&self, device: &PairedDevice) -> Result<(), EngineError> {
        if !bastion_protocol::ids::is_valid_id(&device.device_id) {
            return Err(EngineError::invalid(format!("not a device ID: {}", device.device_id)));
        }
        // The tool's ID has its own rules in `conn.rs` and `fwd.rs`; a phone must not carry it.
        if device.device_id == CLI_DEVICE_ID {
            return Err(EngineError::invalid("the device ID of the tool is not a paired device"));
        }
        let kind = match device.kind {
            pb::DeviceKind::Phone => KIND_PHONE,
            pb::DeviceKind::Mac => KIND_MAC,
            pb::DeviceKind::Unspecified => return Err(EngineError::invalid("a paired device is a phone or a Mac")),
        };
        // 12.1 writes the key as "04" and 128 hex characters: SEC1 uncompressed only.
        if device.public_key.len() != P256_PUBLIC_KEY_BYTES || device.public_key.first() != Some(&0x04) {
            return Err(EngineError::invalid(format!(
                "a device key is {P256_PUBLIC_KEY_BYTES} bytes, SEC1 uncompressed"
            )));
        }
        let entry = Device {
            device_id: device.device_id.clone(),
            name: device.name.clone(),
            token_sha256: String::new(),
            revoked: false,
            kind: Some(kind.to_string()),
            public_key: Some(hex::encode(&device.public_key)),
            paired_ms: Some(device.paired_ms),
            approved_by: Some(device.approved_by.clone()),
        };
        let mut was_revoked = false;
        self.change(|file| {
            was_revoked = file.devices.iter().any(|d| d.device_id == entry.device_id && d.revoked);
            file.devices.retain(|d| d.device_id != entry.device_id);
            file.devices.push(entry);
            Ok(())
        })?;
        if was_revoked {
            tracing::info!(device_id = %device.device_id, "a revoked device was paired again");
        }
        Ok(())
    }

    /// Adds a device, or gives a new token to a device that exists (which
    /// also takes a revoked mark away), and returns the new token: 32 random
    /// bytes as 64 hex characters. This is the only moment when the token is
    /// visible.
    pub fn issue(&self, device_id: &str, name: &str) -> Result<String, EngineError> {
        if !bastion_protocol::ids::is_valid_id(device_id) {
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
                kind: None,
                public_key: None,
                paired_ms: None,
                approved_by: None,
            });
            Ok(())
        })?;
        Ok(token)
    }

    /// Marks a device as revoked. `NOT_FOUND` for an unknown device.
    pub fn revoke(&self, device_id: &str) -> Result<(), EngineError> {
        self.change(|file| {
            // Every entry of the ID, so no reader finds one that is still open.
            let mut found = false;
            for device in file.devices.iter_mut().filter(|d| d.device_id == device_id) {
                device.revoked = true;
                found = true;
            }
            if found {
                Ok(())
            } else {
                Err(EngineError::not_found(format!("no device {device_id}")))
            }
        })
    }

    /// Reads the file, changes it and writes it, under a lock on
    /// `devices.lock`. The engine and the tool `bastion token` are two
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
    /// `bastion token` works on a running engine. A file that cannot be read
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
                } else if bool::from(same_token) && result != DeviceCheck::Revoked {
                    // One revoked entry of the ID revokes the device, wherever it is.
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
        std::fs::rename(&temp, &self.file).map_err(io)?;
        // The new name must survive a power loss: a revoke must stay revoked.
        match self.file.parent() {
            Some(folder) => std::fs::File::open(folder).and_then(|opened| opened.sync_all()).map_err(io),
            None => Ok(()),
        }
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

        // A second store on the same file sees the device: a running engine sees `bastion token new`.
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

    /// A file as the code before part 7 writes it, kept as bytes.
    const TODAY: &str = "{\n  \"version\": 1,\n  \"devices\": [\n    {\n      \"device_id\": \"0b9f1c5e-6a1d-4c58-9d0e-2f6f3a7b8c91\",\n      \"name\": \"laptop\",\n      \"token_sha256\": \"d2156048f56bec5e2f950d1aacf670965a44b9151e2958f330351c4c5c5de606\",\n      \"revoked\": false\n    }\n  ]\n}";
    const TODAY_TOKEN: &str = "a token of today";

    fn key() -> Vec<u8> {
        let mut key = vec![0x04];
        key.extend((1..=64).map(|b: u8| b));
        key
    }

    fn paired(device_id: &str) -> PairedDevice {
        PairedDevice {
            device_id: device_id.to_string(),
            name: "phone".into(),
            kind: pb::DeviceKind::Phone,
            public_key: key(),
            paired_ms: 7,
            approved_by: CLI_DEVICE_ID.into(),
        }
    }

    #[test]
    fn e704_file_of_today_reads_checks_and_revokes() {
        let dir = tempfile::tempdir().expect("temp dir");
        let file = dir.path().join("devices.json");
        std::fs::write(&file, TODAY).expect("write");
        let store = DeviceStore::open(&file).expect("open");
        assert_eq!(store.check(DEVICE, TODAY_TOKEN), DeviceCheck::Ok);
        assert_eq!(
            store.key_of(DEVICE),
            Some(KeyedDevice {
                public_key: Vec::new(),
                revoked: false
            })
        );
        assert!(!store.is_keyed(DEVICE));

        // A keyed device beside it leaves its entry byte for byte.
        store.store_paired(&paired(OTHER)).expect("stored");
        let text = std::fs::read_to_string(&file).expect("read");
        let block = &TODAY[TODAY.find("    {").expect("block")..TODAY.find("\n  ]").expect("end")];
        assert!(text.contains(block), "the entry of today changed: {text}");
        assert_eq!(store.check(DEVICE, TODAY_TOKEN), DeviceCheck::Ok);

        // Without keyed devices, a change writes the file of today again.
        let dir2 = tempfile::tempdir().expect("temp dir");
        let file2 = dir2.path().join("devices.json");
        std::fs::write(&file2, TODAY).expect("write");
        let store2 = DeviceStore::open(&file2).expect("open");
        store2.revoke(DEVICE).expect("revoke");
        assert_eq!(
            std::fs::read_to_string(&file2).expect("read"),
            TODAY.replace("\"revoked\": false", "\"revoked\": true")
        );
        assert_eq!(store2.check(DEVICE, TODAY_TOKEN), DeviceCheck::Revoked);
    }

    #[test]
    fn e704_key_length_at_and_past_the_limit() {
        let dir = tempfile::tempdir().expect("temp dir");
        let store = DeviceStore::open(&dir.path().join("devices.json")).expect("open");
        let mut long = key();
        long.push(0);
        let mut short = key();
        short.pop();
        let mut compressed = key();
        compressed[0] = 0x02;
        for (bad, what) in [
            (long, "66 bytes"),
            (short, "64 bytes"),
            (compressed, "not 0x04"),
            (Vec::new(), "empty"),
        ] {
            let device = PairedDevice {
                public_key: bad,
                ..paired(OTHER)
            };
            assert_eq!(
                store.store_paired(&device).expect_err(what).code,
                ErrorCode::InvalidArgument,
                "{what}"
            );
        }
        assert!(store.list().expect("list").is_empty());
        store.store_paired(&paired(OTHER)).expect("65 bytes");
        assert_eq!(store.key_of(OTHER).map(|d| d.public_key), Some(key()));
        assert!(store.is_keyed(OTHER));
    }

    #[test]
    fn e704_refusals_write_nothing() {
        let dir = tempfile::tempdir().expect("temp dir");
        let file = dir.path().join("devices.json");
        let store = DeviceStore::open(&file).expect("open");
        let bad_id = PairedDevice {
            device_id: DEVICE.to_uppercase(),
            ..paired(DEVICE)
        };
        assert_eq!(
            store.store_paired(&bad_id).expect_err("upper case").code,
            ErrorCode::InvalidArgument
        );
        let no_kind = PairedDevice {
            kind: pb::DeviceKind::Unspecified,
            ..paired(DEVICE)
        };
        assert_eq!(store.store_paired(&no_kind).expect_err("no kind").code, ErrorCode::InvalidArgument);
        assert!(!file.exists(), "a refusal writes nothing");
    }

    #[test]
    fn e704_write_that_fails_is_internal() {
        let dir = tempfile::tempdir().expect("temp dir");
        let file = dir.path().join("devices.json");
        let store = DeviceStore::open(&file).expect("open");
        std::fs::create_dir(dir.path().join("devices.json.tmp")).expect("a folder in the way");
        assert_eq!(store.store_paired(&paired(DEVICE)).expect_err("write").code, ErrorCode::Internal);
        assert!(!file.exists());
    }

    #[test]
    fn e704_unreadable_file_knows_nobody() {
        let dir = tempfile::tempdir().expect("temp dir");
        let file = dir.path().join("devices.json");
        let store = DeviceStore::open(&file).expect("open");
        store.store_paired(&paired(DEVICE)).expect("stored");
        std::fs::write(&file, b"{ not json").expect("write");
        assert_eq!(store.key_of(DEVICE), None);
        assert!(!store.is_keyed(DEVICE));
        assert!(store.list().is_err());
        assert_eq!(
            store.store_paired(&paired(OTHER)).expect_err("does not parse").code,
            ErrorCode::Internal
        );
        assert_eq!(std::fs::read(&file).expect("read"), b"{ not json", "not replaced");
    }

    /// The approver rule of E716 (`pair_answer.rs`), word for word.
    fn approver(store: &DeviceStore, device_id: &str) -> bool {
        store.key_of(device_id).is_some_and(|d| !d.revoked && d.public_key.is_empty())
    }

    #[test]
    fn e704_broken_key_is_a_keyed_device_nobody_uses() {
        let dir = tempfile::tempdir().expect("temp dir");
        let file = dir.path().join("devices.json");
        let store = DeviceStore::open(&file).expect("open");
        store.store_paired(&paired(DEVICE)).expect("stored");
        let text = std::fs::read_to_string(&file).expect("read");
        let mut not_04 = key();
        not_04[0] = 0x02;
        let mut long = key();
        long.push(0);
        for (broken, what) in [
            (String::new(), "empty"),
            ("04".to_string(), "too short"),
            ("04zz".to_string(), "not hex"),
            (hex::encode(&long), "66 bytes"),
            (hex::encode(&not_04), "65 bytes, not 0x04"),
        ] {
            std::fs::write(&file, text.replace(&hex::encode(key()), &broken)).expect("write");
            let found = store.key_of(DEVICE).expect(what);
            assert_eq!(found.public_key, BROKEN_KEY.to_vec(), "{what}");
            assert!(!found.public_key.is_empty(), "{what}: never a token device");
            assert!(!found.revoked, "{what}");
            assert!(!approver(&store, DEVICE), "{what}: never an approver");
            assert!(!store.is_keyed(DEVICE), "{what}");
            assert!(store.list().expect("list")[0].keyed, "{what}: list shows a keyed device");
        }
        // No SEC1 point starts with 0x00, so no signature verifies against it.
        assert_eq!(BROKEN_KEY[0], 0x00);
    }

    #[test]
    fn e704_duplicate_id_revoke_holds() {
        let dir = tempfile::tempdir().expect("temp dir");
        let file = dir.path().join("devices.json");
        let store = DeviceStore::open(&file).expect("open");
        store.store_paired(&paired(DEVICE)).expect("stored");
        let mut second = key();
        second[64] = 0xff;
        let one = file_json(&file);
        let mut entry2 = one["devices"][0].clone();
        entry2["public_key"] = hex::encode(&second).into();
        let mut two = one.clone();
        two["devices"].as_array_mut().expect("array").push(entry2);
        std::fs::write(&file, two.to_string()).expect("write");

        store.revoke(DEVICE).expect("revoke");
        assert_eq!(store.key_of(DEVICE).map(|d| d.revoked), Some(true));
        assert!(!store.is_keyed(DEVICE));
        let marks: Vec<_> = file_json(&file)["devices"]
            .as_array()
            .expect("array")
            .iter()
            .map(|d| d["revoked"].clone())
            .collect();
        assert_eq!(marks, [true, true], "a revoke marks every entry of the ID");

        // A revoked keyed entry, then a token entry of the same ID.
        let token = store.issue(OTHER, "laptop").expect("issue");
        let mut mixed = file_json(&file);
        let mut token_entry = mixed["devices"][2].clone();
        token_entry["device_id"] = DEVICE.into();
        mixed["devices"] = serde_json::json!([mixed["devices"][0], token_entry]);
        std::fs::write(&file, mixed.to_string()).expect("write");
        assert_eq!(store.key_of(DEVICE).map(|d| d.revoked), Some(true));
        assert!(!approver(&store, DEVICE));
        assert_eq!(store.check(DEVICE, &token), DeviceCheck::Revoked, "the token entry is revoked too");

        // A keyed entry and a token entry, none revoked: a keyed device, never an approver.
        mixed["devices"][0]["revoked"] = false.into();
        std::fs::write(&file, mixed.to_string()).expect("write");
        assert_eq!(store.key_of(DEVICE).map(|d| d.public_key), Some(key()));
        assert!(!approver(&store, DEVICE));

        // `store_paired` leaves one entry for the ID.
        store.store_paired(&paired(DEVICE)).expect("stored");
        assert_eq!(file_json(&file)["devices"].as_array().expect("array").len(), 1);
    }

    #[test]
    fn e704_store_paired_over_a_revoked_device() {
        let dir = tempfile::tempdir().expect("temp dir");
        let file = dir.path().join("devices.json");
        let store = DeviceStore::open(&file).expect("open");
        store.store_paired(&paired(DEVICE)).expect("stored");
        store.revoke(DEVICE).expect("revoke");
        store.issue(OTHER, "laptop").expect("issue");
        store.revoke(OTHER).expect("revoke");
        for id in [DEVICE, OTHER] {
            store.store_paired(&paired(id)).expect("paired again");
            assert_eq!(
                store.key_of(id),
                Some(KeyedDevice {
                    public_key: key(),
                    revoked: false
                }),
                "the owner's new pairing is a new device"
            );
            assert!(store.is_keyed(id));
        }
        assert_eq!(store.list().expect("list").len(), 2);
    }

    #[test]
    fn e704_store_paired_refuses_the_tool_id() {
        let dir = tempfile::tempdir().expect("temp dir");
        let file = dir.path().join("devices.json");
        let store = DeviceStore::open(&file).expect("open");
        assert_eq!(
            store.store_paired(&paired(CLI_DEVICE_ID)).expect_err("tool").code,
            ErrorCode::InvalidArgument
        );
        assert!(!file.exists());
    }

    #[test]
    fn e704_concurrent_writers_lose_nothing() {
        let dir = tempfile::tempdir().expect("temp dir");
        let file = dir.path().join("devices.json");
        let threads: Vec<_> = (0..8)
            .map(|t| {
                let file = file.clone();
                std::thread::spawn(move || {
                    // A store of its own, as a second process has.
                    let store = DeviceStore::open(&file).expect("open");
                    for i in 0..25 {
                        let id = format!("00000000-0000-4000-8000-{:012x}", t * 100 + i);
                        if i % 2 == 0 {
                            store.store_paired(&paired(&id)).expect("stored");
                        } else {
                            store.issue(&id, "laptop").expect("issued");
                        }
                    }
                })
            })
            .collect();
        for thread in threads {
            thread.join().expect("a writer");
        }
        assert_eq!(DeviceStore::open(&file).expect("open").list().expect("list").len(), 200);
    }

    #[test]
    fn e704_list_keyed_comes_from_the_key() {
        let dir = tempfile::tempdir().expect("temp dir");
        let file = dir.path().join("devices.json");
        let store = DeviceStore::open(&file).expect("open");
        store.store_paired(&paired(DEVICE)).expect("stored");
        store.issue(OTHER, "laptop").expect("issue");
        let mut json = file_json(&file);
        json["devices"][0].as_object_mut().expect("entry").remove("kind");
        json["devices"][1]["kind"] = "phone".into();
        std::fs::write(&file, json.to_string()).expect("write");
        let list = store.list().expect("list");
        assert!(list[0].keyed, "a key and no kind");
        assert!(!list[1].keyed, "a kind and no key");
    }

    #[test]
    fn e704_dummy_key_costs_a_real_decode() {
        assert_eq!(DUMMY_KEY_HEX.len(), 2 * P256_PUBLIC_KEY_BYTES);
        assert!(decode_key(DUMMY_KEY_HEX).is_ok());
    }

    fn file_json(file: &Path) -> serde_json::Value {
        serde_json::from_slice(&std::fs::read(file).expect("read")).expect("json")
    }

    #[test]
    fn e704_unknown_kind_in_the_file_lists_unspecified() {
        let dir = tempfile::tempdir().expect("temp dir");
        let file = dir.path().join("devices.json");
        let store = DeviceStore::open(&file).expect("open");
        store.store_paired(&paired(DEVICE)).expect("stored");
        let text = std::fs::read_to_string(&file).expect("read");
        std::fs::write(&file, text.replace("\"phone\"", "\"watch\"")).expect("write");
        assert_eq!(store.list().expect("list")[0].kind, pb::DeviceKind::Unspecified);
    }

    /// A store whose file holds `entries` as they are.
    fn store_with(entries: serde_json::Value) -> (tempfile::TempDir, DeviceStore) {
        let dir = tempfile::tempdir().expect("temp dir");
        let file = dir.path().join("devices.json");
        let json = serde_json::json!({ "version": 1, "devices": entries });
        std::fs::write(&file, json.to_string()).expect("write");
        let store = DeviceStore::open(&file).expect("open");
        (dir, store)
    }

    fn token_entry(device_id: &str, hash: &str) -> serde_json::Value {
        serde_json::json!({ "device_id": device_id, "name": "laptop", "token_sha256": hash, "revoked": false })
    }

    const HASH: &str = "d2156048f56bec5e2f950d1aacf670965a44b9151e2958f330351c4c5c5de606";

    #[test]
    fn e716_token_device_is_an_approver() {
        let dir = tempfile::tempdir().expect("temp dir");
        let store = DeviceStore::open(&dir.path().join("devices.json")).expect("open");
        store.issue(DEVICE, "laptop").expect("issue");
        assert!(store.is_approver(DEVICE));
        assert!(!store.is_approver(OTHER), "unknown");
        assert!(!store.is_approver(""), "empty ID");
        store.revoke(DEVICE).expect("revoke");
        assert!(!store.is_approver(DEVICE), "revoked");
    }

    #[test]
    fn e716_keyed_device_is_no_approver() {
        let dir = tempfile::tempdir().expect("temp dir");
        let file = dir.path().join("devices.json");
        let store = DeviceStore::open(&file).expect("open");
        store.store_paired(&paired(DEVICE)).expect("stored");
        assert!(!store.is_approver(DEVICE), "keyed");
        // A keyed entry with a token hash and a broken key.
        let mut json = file_json(&file);
        json["devices"][0]["token_sha256"] = HASH.into();
        json["devices"][0]["public_key"] = "04zz".into();
        std::fs::write(&file, json.to_string()).expect("write");
        assert!(!store.is_approver(DEVICE), "broken key");
        json["devices"][0]["public_key"] = "".into();
        std::fs::write(&file, json.to_string()).expect("write");
        assert!(!store.is_approver(DEVICE), "empty key");
    }

    #[test]
    fn e716_token_hash_form_at_its_limit_and_one_past() {
        let short = &HASH[..63];
        let long = format!("{HASH}0");
        let upper = HASH.to_uppercase();
        let not_hex = format!("{}g", &HASH[..63]);
        assert!(store_with(serde_json::json!([token_entry(DEVICE, HASH)])).1.is_approver(DEVICE));
        for (hash, what) in [
            ("", "empty"),
            (short, "63"),
            (long.as_str(), "65"),
            (upper.as_str(), "upper case"),
            (not_hex.as_str(), "not hex"),
        ] {
            let (_dir, store) = store_with(serde_json::json!([token_entry(DEVICE, hash)]));
            assert!(!store.is_approver(DEVICE), "{what}");
        }
    }

    #[test]
    fn e716_any_failing_entry_of_the_id_is_no_approver() {
        let mut revoked = token_entry(DEVICE, HASH);
        revoked["revoked"] = true.into();
        let mut keyed = token_entry(DEVICE, HASH);
        keyed["public_key"] = hex::encode(key()).into();
        for (bad, what) in [(revoked, "revoked"), (keyed, "keyed"), (token_entry(DEVICE, ""), "empty hash")] {
            for entries in [
                serde_json::json!([token_entry(DEVICE, HASH), bad.clone()]),
                serde_json::json!([bad.clone(), token_entry(DEVICE, HASH)]),
            ] {
                let (_dir, store) = store_with(entries);
                assert!(!store.is_approver(DEVICE), "{what}");
            }
        }
        // A failing entry of another ID does not matter.
        let (_dir, store) = store_with(serde_json::json!([token_entry(OTHER, ""), token_entry(DEVICE, HASH)]));
        assert!(store.is_approver(DEVICE));
    }

    #[test]
    fn e716_unreadable_file_has_no_approver() {
        let (dir, store) = store_with(serde_json::json!([token_entry(DEVICE, HASH)]));
        std::fs::write(dir.path().join("devices.json"), b"{ not json").expect("write");
        assert!(!store.is_approver(DEVICE));
    }
}
