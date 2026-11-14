//! Card E703 (lead). The host key and its slot, the code and the pair key,
//! and every HMAC and signed input of a pairing and of a keyed handshake.
//! CONTRACTS-7.md sections 3.1 and 3.3, and 4.2 for the code.
//!
//! The forms (3.1): a public key is SEC1 uncompressed, `P256_PUBLIC_KEY_BYTES`
//! (`0x04 ‖ X ‖ Y`); a signature is ECDSA P-256 with SHA-256 in the fixed form
//! `r ‖ s`, `P256_SIGNATURE_BYTES` (`ring::signature::ECDSA_P256_SHA256_FIXED`);
//! an HMAC is HMAC-SHA256, `PAIR_PROOF_BYTES` (`ring::hmac::HMAC_SHA256`,
//! checked with `ring::hmac::verify`). The inputs are those of the table of
//! 3.3, byte for byte; `tests/fixtures/keys/vectors.json` holds each one.

use std::fmt;
use std::io::Write;
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::sync::{Mutex, PoisonError};
use std::time::SystemTime;

use pitwall_core::EngineError;
use pitwall_core::limits::{
    AUTH_NONCE_BYTES, DEVICE_NAME_MAX, P256_PUBLIC_KEY_BYTES, P256_SIGNATURE_BYTES, PAIR_ADDRESSES_MAX, PAIR_CODE_CHARS, PAIR_PROOF_BYTES,
};
use pitwall_protocol::pb::ErrorCode;
use ring::rand::{SecureRandom, SystemRandom};
use ring::signature::{ECDSA_P256_SHA256_FIXED, ECDSA_P256_SHA256_FIXED_SIGNING, EcdsaKeyPair, KeyPair, UnparsedPublicKey};
use ring::{agreement, digest, hmac as ring_hmac};

use crate::devices::DeviceStore;

/// The name of the host key file in `<root>/state/` (CONTRACTS-7.md 12.4).
pub const HOST_KEY_FILE: &str = "host_key.p8";

/// The Crockford alphabet of a code (CONTRACTS-7.md 4.2).
const CODE_ALPHABET: &[u8; 32] = b"0123456789ABCDEFGHJKMNPQRSTVWXYZ";

/// The ID length of 3.3: the 36 ASCII bytes of a UUID.
const ID_BYTES: usize = 36;

/// The host key file of a state folder: `<state>/host_key.p8`.
pub fn key_file(state: &Path) -> PathBuf {
    state.join(HOST_KEY_FILE)
}

/// The P-256 key pair of this engine (CONTRACTS-7.md 3.1), read from the
/// PKCS#8 DER bytes of `host_key.p8`. Opaque: the private half never leaves
/// it, and its `Debug` shows nothing of it.
pub struct HostKey {
    _private: (),
    pair: EcdsaKeyPair,
}

impl fmt::Debug for HostKey {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("HostKey")
    }
}

impl HostKey {
    /// Reads PKCS#8 DER bytes of a P-256 key pair that holds its public key
    /// (the form that `ring::signature::EcdsaKeyPair::generate_pkcs8` writes
    /// and that `openssl pkcs8 -topk8 -nocrypt` writes from a key with a
    /// named curve), with `ECDSA_P256_SHA256_FIXED_SIGNING`. Bytes that
    /// `ring` refuses: `INTERNAL` with the cause of `ring`.
    pub fn from_pkcs8(pkcs8: &[u8]) -> Result<HostKey, EngineError> {
        parse_pkcs8(pkcs8).map_err(|cause| EngineError::internal("the key does not parse", cause))
    }

    /// The public key: `P256_PUBLIC_KEY_BYTES`, SEC1 uncompressed.
    pub fn public_key(&self) -> Vec<u8> {
        self.pair.public_key().as_ref().to_vec()
    }

    /// Signs `message` (ECDSA P-256, SHA-256, a fresh random nonce from the
    /// system's generator): `r ‖ s`, `P256_SIGNATURE_BYTES`. A failure of
    /// `ring` is `INTERNAL` with its cause.
    pub fn sign(&self, message: &[u8]) -> Result<[u8; P256_SIGNATURE_BYTES], EngineError> {
        let signature = self
            .pair
            .sign(&SystemRandom::new(), message)
            .map_err(|cause| EngineError::internal("signing with the host key", cause))?;
        signature
            .as_ref()
            .try_into()
            .map_err(|cause| EngineError::internal("the signature of the host key", cause))
    }

    /// `fingerprint(&self.public_key())`.
    pub fn fingerprint(&self) -> String {
        fingerprint(&self.public_key())
    }
}

/// The one place where `ring` reads a key pair: its error keeps the cause.
fn parse_pkcs8(pkcs8: &[u8]) -> Result<HostKey, ring::error::KeyRejected> {
    let pair = EcdsaKeyPair::from_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, pkcs8, &SystemRandom::new())?;
    Ok(HostKey { _private: (), pair })
}

/// The hook of the start of `pitwalld` (CONTRACTS-7.md 3.1, 15.2): loads
/// `key_file(<folder of devices.json>)`, or makes it when it is missing
/// (`EcdsaKeyPair::generate_pkcs8`, written to a new file of mode 0600 in a
/// folder of mode 0700, then linked to its name, which fails when the name
/// exists: the file that is there is then loaded), and puts the key into
/// `devices.host_key_slot()`. A file that does not parse is an error whose
/// message is "the host key file does not parse: <cause>. Move it away to
/// make a new key; every paired phone must then pair again.", and the file
/// is left as it is: the engine never replaces it by itself. `pitwalld`
/// prints "pitwalld: " and that message, and stops.
pub fn load_at_start(devices: &DeviceStore) -> Result<(), EngineError> {
    host_key(devices).map(|_| ())
}

/// The host key of this engine (CONTRACTS-7.md 3.1). When the slot of
/// `devices` is empty (a test, or an engine that did not call
/// `load_at_start`), it loads or makes the file as `load_at_start` does and
/// fills the slot first; each later call gives the same key with no file
/// read. Errors as `load_at_start`.
///
/// That first use does blocking work (file reads and writes, an fsync, the
/// making of a key) under a process-wide lock, so an async caller that may
/// come before `load_at_start` calls it through `tokio::task::spawn_blocking`.
/// Once the slot is filled, a call only reads it.
pub fn host_key(devices: &DeviceStore) -> Result<&HostKey, EngineError> {
    let slot = devices.host_key_slot();
    if let Some(key) = slot.get() {
        return Ok(key);
    }
    // One load at a time in this process, so two first uses never make two
    // keys: the second finds the slot filled, or the file made by the first.
    static LOADING: Mutex<()> = Mutex::new(());
    let _loading = LOADING.lock().unwrap_or_else(PoisonError::into_inner);
    if let Some(key) = slot.get() {
        return Ok(key);
    }
    let state = devices.file().parent().unwrap_or(Path::new(""));
    let key = load_or_make(state)?;
    Ok(slot.get_or_init(|| key))
}

/// Reads `<state>/host_key.p8`, or makes it when it is not there
/// (`NotFound`, and only then). Never replaces a file that is there (D25).
/// First removes the temp files that an earlier make left behind.
fn load_or_make(state: &Path) -> Result<HostKey, EngineError> {
    let file = key_file(state);
    remove_stale_temps(state, SystemTime::now());
    match std::fs::read(&file) {
        Ok(bytes) => loaded(state, &file, &bytes),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => make(state, &file),
        Err(error) => Err(reading(&file, error)),
    }
}

/// Reads a key file that is there. Any read error stops, `NotFound`
/// included: this is called when the name exists (it may be a dangling link).
fn load_existing(state: &Path, file: &Path) -> Result<HostKey, EngineError> {
    let bytes = std::fs::read(file).map_err(|error| reading(file, error))?;
    loaded(state, file, &bytes)
}

fn reading(file: &Path, error: std::io::Error) -> EngineError {
    EngineError::internal(&format!("reading {}", file.display()), error)
}

/// Parses the bytes of a key file, and warns when others can read or write
/// the file or its folder. The key is used anyway: `pitwall doctor` reports
/// the mode (E706), and a refusal would lock every paired phone out.
fn loaded(state: &Path, file: &Path, bytes: &[u8]) -> Result<HostKey, EngineError> {
    let key = parse_pkcs8(bytes).map_err(|cause| {
        EngineError::new(
            ErrorCode::Internal,
            format!("the host key file does not parse: {cause}. Move it away to make a new key; every paired phone must then pair again."),
        )
    })?;
    for path in [file, folder(state)] {
        match open_mode(path) {
            Ok(Some(mode)) => {
                tracing::warn!(path = %path.display(), mode = %format!("{mode:o}"), "others can read or write the host key")
            }
            Ok(None) => {}
            Err(error) => tracing::warn!(path = %path.display(), %error, "could not read the mode"),
        }
    }
    Ok(key)
}

/// The mode of `path` (links followed) when its group or others can read or
/// write it, else `None`.
fn open_mode(path: &Path) -> std::io::Result<Option<u32>> {
    let mode = std::fs::metadata(path)?.permissions().mode() & 0o777;
    Ok((mode & 0o066 != 0).then_some(mode))
}

/// The folder of `state` as a path that can be opened: `.` for an empty one.
fn folder(state: &Path) -> &Path {
    if state.as_os_str().is_empty() { Path::new(".") } else { state }
}

/// Makes a new key and puts it at `file` only when that name is free: a new
/// file of mode 0600, then a hard link to `file` (it fails when the name
/// exists, even as a dangling link), then the folder is synced. When the name
/// appeared in the meantime (another engine on this root won the race), the
/// file that is there is loaded instead, and the new key is dropped.
fn make(state: &Path, file: &Path) -> Result<HostKey, EngineError> {
    let pkcs8 = EcdsaKeyPair::generate_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, &SystemRandom::new())
        .map_err(|cause| EngineError::internal("making the host key", cause))?;
    let key = HostKey::from_pkcs8(pkcs8.as_ref())?;
    if !state.as_os_str().is_empty() {
        let io = |error| EngineError::internal(&format!("making {}", state.display()), error);
        std::fs::create_dir_all(state).map_err(io)?;
        std::fs::set_permissions(state, std::fs::Permissions::from_mode(0o700)).map_err(io)?;
    }
    let mut suffix = [0u8; TEMP_SUFFIX_BYTES];
    random_fill(&mut suffix);
    let temp = state.join(format!("{TEMP_PREFIX}{}{TEMP_SUFFIX}", hex::encode(suffix)));
    if let Err(error) = write_new(&temp, pkcs8.as_ref()) {
        // `AlreadyExists` here is another file of that name: not ours to remove.
        if error.kind() != std::io::ErrorKind::AlreadyExists {
            remove_temp(&temp);
        }
        return Err(EngineError::internal(&format!("writing {}", temp.display()), error));
    }
    let linked = std::fs::hard_link(&temp, file);
    remove_temp(&temp);
    match linked {
        Ok(()) => {}
        Err(error) if error.kind() == std::io::ErrorKind::AlreadyExists => {
            tracing::info!(path = %file.display(), "the host key file appeared while making one; loading it");
            return load_existing(state, file);
        }
        Err(error) => return Err(EngineError::internal(&format!("writing {}", file.display()), error)),
    }
    // The new name must survive a power loss before the key is used.
    let dir = folder(state);
    std::fs::File::open(dir)
        .and_then(|opened| opened.sync_all())
        .map_err(|error| EngineError::internal(&format!("syncing {}", dir.display()), error))?;
    tracing::info!(path = %file.display(), "host key made");
    Ok(key)
}

/// The temp file of `make`: `.host_key.p8.<16 lower-case hex>.tmp`.
const TEMP_PREFIX: &str = ".host_key.p8.";
const TEMP_SUFFIX: &str = ".tmp";
const TEMP_SUFFIX_BYTES: usize = 8;

fn is_temp_name(name: &str) -> bool {
    name.strip_prefix(TEMP_PREFIX)
        .and_then(|rest| rest.strip_suffix(TEMP_SUFFIX))
        .is_some_and(|hex| hex.len() == 2 * TEMP_SUFFIX_BYTES && hex.bytes().all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f')))
}

fn remove_temp(temp: &Path) {
    if let Err(error) = std::fs::remove_file(temp)
        && error.kind() != std::io::ErrorKind::NotFound
    {
        tracing::warn!(path = %temp.display(), %error, "could not remove a temporary host key file");
    }
}

/// Removes the temp files of `make` in `state` that are older than `start`:
/// a crash between the write and the link left them, and each holds a key
/// that nobody uses. A newer one may belong to another engine that is making
/// its key right now, so it stays.
fn remove_stale_temps(state: &Path, start: SystemTime) {
    let entries = match std::fs::read_dir(folder(state)) {
        Ok(entries) => entries,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return,
        Err(error) => {
            tracing::warn!(path = %folder(state).display(), %error, "could not list the state folder");
            return;
        }
    };
    for entry in entries {
        let entry = match entry {
            Ok(entry) => entry,
            Err(error) => {
                tracing::warn!(path = %folder(state).display(), %error, "could not list the state folder");
                continue;
            }
        };
        if !entry.file_name().to_str().is_some_and(is_temp_name) {
            continue;
        }
        let path = entry.path();
        match entry.metadata().and_then(|meta| meta.modified()) {
            Ok(modified) if modified < start => {
                remove_temp(&path);
                tracing::info!(path = %path.display(), "removed a temporary host key file left by an earlier start");
            }
            Ok(_) => {}
            Err(error) => tracing::warn!(path = %path.display(), %error, "could not read the time of a temporary host key file"),
        }
    }
}

fn write_new(path: &Path, bytes: &[u8]) -> std::io::Result<()> {
    let mut out = std::fs::OpenOptions::new().write(true).create_new(true).mode(0o600).open(path)?;
    out.write_all(bytes)?;
    out.sync_all()
}

/// Bytes from the system's generator. With no generator nothing here can be
/// made safely, so a failure stops the caller (it does not happen on macOS).
fn random_fill(bytes: &mut [u8]) {
    if let Err(cause) = SystemRandom::new().fill(bytes) {
        tracing::error!(error = %cause, "the system's random generator failed");
        panic!("the system's random generator failed: {cause}");
    }
}

/// A new code (CONTRACTS-7.md 4.2): 8 bytes from the system's generator as a
/// big-endian `u64`, then `code_of` of it.
pub fn new_code() -> String {
    let mut bytes = [0u8; 8];
    random_fill(&mut bytes);
    code_of(u64::from_be_bytes(bytes))
}

/// The low 60 bits of `bits` as `PAIR_CODE_CHARS` digits of base 32, most
/// significant first, with the Crockford alphabet
/// `0123456789ABCDEFGHJKMNPQRSTVWXYZ`. The top 4 bits are not used.
pub fn code_of(bits: u64) -> String {
    (0..PAIR_CODE_CHARS)
        .rev()
        .map(|digit| char::from(CODE_ALPHABET[((bits >> (5 * digit)) & 31) as usize]))
        .collect()
}

/// The reading rule of CONTRACTS-7.md 4.2: upper case; every `-` and space
/// removed; `O` becomes `0`, `I` and `L` become `1`. `None` when the result
/// is not `PAIR_CODE_CHARS` characters of the alphabet.
pub fn read_code(text: &str) -> Option<String> {
    let code: String = text
        .chars()
        .filter(|c| *c != '-' && *c != ' ')
        .map(|c| match c.to_ascii_uppercase() {
            'O' => '0',
            'I' | 'L' => '1',
            other => other,
        })
        .collect();
    let valid = code.chars().count() == PAIR_CODE_CHARS && code.bytes().all(|b| CODE_ALPHABET.contains(&b));
    valid.then_some(code)
}

/// The pair key (3.3): SHA-256 of `"pitwall-v2-pair-key"` ‖ the ASCII bytes
/// of `code` (a code as `read_code` gives it). Never sent, never logged.
pub fn pair_key(code: &str) -> [u8; 32] {
    let mut context = digest::Context::new(&digest::SHA256);
    context.update(b"pitwall-v2-pair-key");
    context.update(code.as_bytes());
    let mut key = [0u8; 32];
    key.copy_from_slice(context.finish().as_ref());
    key
}

/// HMAC-SHA256 of `input` with the pair key: `PAIR_PROOF_BYTES`.
pub fn hmac(pair_key: &[u8; 32], input: &[u8]) -> [u8; PAIR_PROOF_BYTES] {
    let tag = ring_hmac::sign(&ring_hmac::Key::new(ring_hmac::HMAC_SHA256, pair_key), input);
    let mut out = [0u8; PAIR_PROOF_BYTES];
    out.copy_from_slice(tag.as_ref());
    out
}

/// True when `tag` is the HMAC of `input` with the pair key, checked in
/// constant time (`ring::hmac::verify`). A tag of another length is false.
pub fn hmac_verify(pair_key: &[u8; 32], input: &[u8], tag: &[u8]) -> bool {
    tag.len() == PAIR_PROOF_BYTES && ring_hmac::verify(&ring_hmac::Key::new(ring_hmac::HMAC_SHA256, pair_key), input, tag).is_ok()
}

/// True when `signature` (`r ‖ s`) of `input` verifies with `public_key`
/// (`ECDSA_P256_SHA256_FIXED`). A key or a signature of another length, or a
/// key that is not a point of the curve, is false.
pub fn verify(public_key: &[u8], input: &[u8], signature: &[u8]) -> bool {
    public_key.len() == P256_PUBLIC_KEY_BYTES
        && signature.len() == P256_SIGNATURE_BYTES
        && UnparsedPublicKey::new(&ECDSA_P256_SHA256_FIXED, public_key)
            .verify(input, signature)
            .is_ok()
}

/// True when `key` is `P256_PUBLIC_KEY_BYTES` long, starts with `0x04` and
/// is a point of the curve P-256.
pub fn is_valid_public_key(key: &[u8]) -> bool {
    if key.len() != P256_PUBLIC_KEY_BYTES || key[0] != 0x04 {
        return false;
    }
    // `ring` has no point check of its own; an agreement with a throwaway
    // key runs it, and fails for a key that is not a point of the curve.
    let rng = SystemRandom::new();
    let Ok(mine) = agreement::EphemeralPrivateKey::generate(&agreement::ECDH_P256, &rng) else {
        tracing::error!("could not make a throwaway key to check a public key");
        return false;
    };
    agreement::agree_ephemeral(mine, &agreement::UnparsedPublicKey::new(&agreement::ECDH_P256, key), |_| ()).is_ok()
}

/// Lower-case hex of the SHA-256 of a public key: 64 characters (section 1).
pub fn fingerprint(public_key: &[u8]) -> String {
    hex::encode(digest::digest(&digest::SHA256, public_key))
}

/// `AUTH_NONCE_BYTES` random bytes from the system's generator, for one use.
pub fn nonce() -> [u8; AUTH_NONCE_BYTES] {
    let mut bytes = [0u8; AUTH_NONCE_BYTES];
    random_fill(&mut bytes);
    bytes
}

/// An address as a frame holds it (`KeyChallenge.addresses`,
/// `PairPending.addresses`): 4 bytes for IPv4, 16 for IPv6, network order.
pub fn address_bytes(address: std::net::IpAddr) -> Vec<u8> {
    match address {
        std::net::IpAddr::V4(v4) => v4.octets().to_vec(),
        std::net::IpAddr::V6(v6) => v6.octets().to_vec(),
    }
}

/// The fields of the pending proof input, in the order of 3.3.
#[derive(Debug, Clone, Copy)]
pub struct PendingFields<'a> {
    pub host_id: &'a str,
    pub host_key: &'a [u8],
    pub device_id: &'a str,
    pub device_key: &'a [u8],
    pub client_nonce: &'a [u8],
    pub host_nonce: &'a [u8],
    pub expires_ms: u64,
    /// As the frame holds them: 4 or 16 bytes each, 1 to `PAIR_ADDRESSES_MAX`.
    pub addresses: &'a [Vec<u8>],
    /// The host name as sent, after the host cut it (4.3 step 9).
    pub host_name: &'a str,
}

// Every builder below makes the bytes of one row of the table of 3.3: a
// concatenation with no separator; an ID is its 36 ASCII bytes; a key 65
// bytes; a nonce `AUTH_NONCE_BYTES`; a number big-endian; `A` the count byte
// then for each address its length byte and its bytes; `N(s)` the length byte
// of the UTF-8 bytes of `s` then those bytes. Each checks every length first
// and answers `INVALID_ARGUMENT` that names the field when one is wrong: an ID
// that is not the 36 bytes of a lower-case UUID, a key that is not 65, a nonce that is not 32, 0 or
// more than `PAIR_ADDRESSES_MAX` addresses, an address that is not 4 or 16
// bytes, a name of 0 or more than `DEVICE_NAME_MAX` characters, a number (a
// kind, an outcome, a code) outside 0 to 255.

/// The one builder of the inputs of 3.3. Each part checks its length first;
/// an error names the field and never holds its value.
struct Input(Vec<u8>);

impl Input {
    fn new(domain: &str) -> Input {
        Input(domain.as_bytes().to_vec())
    }

    fn fixed(mut self, field: &str, bytes: &[u8], len: usize) -> Result<Input, EngineError> {
        if bytes.len() != len {
            return Err(EngineError::invalid(format!("{field} must be {len} bytes, not {}", bytes.len())));
        }
        self.0.extend_from_slice(bytes);
        Ok(self)
    }

    /// 3.3: an ID is the 36 ASCII bytes of a lower-case UUID
    /// (`8-4-4-4-12` lower-case hex digits).
    fn id(self, field: &str, id: &str) -> Result<Input, EngineError> {
        let bytes = id.as_bytes();
        let uuid = bytes.iter().enumerate().all(|(i, b)| match i {
            8 | 13 | 18 | 23 => *b == b'-',
            _ => matches!(*b, b'0'..=b'9' | b'a'..=b'f'),
        });
        if bytes.len() == ID_BYTES && !uuid {
            return Err(EngineError::invalid(format!("{field} must be a lower-case UUID")));
        }
        self.fixed(field, bytes, ID_BYTES)
    }

    fn key(self, field: &str, key: &[u8]) -> Result<Input, EngineError> {
        self.fixed(field, key, P256_PUBLIC_KEY_BYTES)
    }

    fn nonce(self, field: &str, nonce: &[u8]) -> Result<Input, EngineError> {
        self.fixed(field, nonce, AUTH_NONCE_BYTES)
    }

    fn byte(mut self, field: &str, number: i32) -> Result<Input, EngineError> {
        let byte = u8::try_from(number).map_err(|_| EngineError::invalid(format!("{field} must be 0 to 255, not {number}")))?;
        self.0.push(byte);
        Ok(self)
    }

    fn number(mut self, number: u64) -> Input {
        self.0.extend_from_slice(&number.to_be_bytes());
        self
    }

    fn addresses(mut self, addresses: &[Vec<u8>]) -> Result<Input, EngineError> {
        if addresses.is_empty() || addresses.len() > PAIR_ADDRESSES_MAX {
            return Err(EngineError::invalid(format!(
                "addresses must be 1 to {PAIR_ADDRESSES_MAX}, not {}",
                addresses.len()
            )));
        }
        if let Some(bad) = addresses.iter().find(|a| a.len() != 4 && a.len() != 16) {
            return Err(EngineError::invalid(format!("an address must be 4 or 16 bytes, not {}", bad.len())));
        }
        // Both counts are checked above, so each fits its byte.
        self.0.push(addresses.len() as u8);
        for address in addresses {
            self.0.push(address.len() as u8);
            self.0.extend_from_slice(address);
        }
        Ok(self)
    }

    fn name(mut self, field: &str, name: &str) -> Result<Input, EngineError> {
        let chars = name.chars().count();
        if chars == 0 || chars > DEVICE_NAME_MAX {
            return Err(EngineError::invalid(format!(
                "{field} must be 1 to {DEVICE_NAME_MAX} characters, not {chars}"
            )));
        }
        // At most 4 bytes for each character: 160, so it fits its byte.
        let len = u8::try_from(name.len()).map_err(|_| EngineError::invalid(format!("{field} is too long")))?;
        self.0.push(len);
        self.0.extend_from_slice(name.as_bytes());
        Ok(self)
    }

    fn done(self) -> Result<Vec<u8>, EngineError> {
        Ok(self.0)
    }
}

/// The request proof input: `"pitwall-v2-pair-request"` ‖ device_id ‖ kind
/// (1) ‖ device key ‖ client_nonce ‖ `N(name)`.
pub fn request_input(device_id: &str, kind: i32, device_key: &[u8], client_nonce: &[u8], name: &str) -> Result<Vec<u8>, EngineError> {
    Input::new("pitwall-v2-pair-request")
        .id("device_id", device_id)?
        .byte("kind", kind)?
        .key("device key", device_key)?
        .nonce("client_nonce", client_nonce)?
        .name("name", name)?
        .done()
}

/// The pending proof input: `"pitwall-v2-pair-pending"` ‖ host_id ‖ host key
/// ‖ device_id ‖ device key ‖ client_nonce ‖ host_nonce ‖ expires_ms (8) ‖
/// `A` ‖ `N(host_name)`.
pub fn pending_input(fields: &PendingFields<'_>) -> Result<Vec<u8>, EngineError> {
    Input::new("pitwall-v2-pair-pending")
        .id("host_id", fields.host_id)?
        .key("host key", fields.host_key)?
        .id("device_id", fields.device_id)?
        .key("device key", fields.device_key)?
        .nonce("client_nonce", fields.client_nonce)?
        .nonce("host_nonce", fields.host_nonce)?
        .number(fields.expires_ms)
        .addresses(fields.addresses)?
        .name("host_name", fields.host_name)?
        .done()
}

/// The cancel proof input: `"pitwall-v2-pair-cancel"` ‖ host_id ‖ device_id
/// ‖ client_nonce ‖ host_nonce.
pub fn cancel_input(host_id: &str, device_id: &str, client_nonce: &[u8], host_nonce: &[u8]) -> Result<Vec<u8>, EngineError> {
    Input::new("pitwall-v2-pair-cancel")
        .id("host_id", host_id)?
        .id("device_id", device_id)?
        .nonce("client_nonce", client_nonce)?
        .nonce("host_nonce", host_nonce)?
        .done()
}

/// The pair result input: `"pitwall-v2-pair-result"` ‖ host_id ‖ device_id ‖
/// device key ‖ client_nonce ‖ host_nonce ‖ outcome (1: the number of the
/// `PairOutcome` value).
pub fn result_input(
    host_id: &str,
    device_id: &str,
    device_key: &[u8],
    client_nonce: &[u8],
    host_nonce: &[u8],
    outcome: i32,
) -> Result<Vec<u8>, EngineError> {
    Input::new("pitwall-v2-pair-result")
        .id("host_id", host_id)?
        .id("device_id", device_id)?
        .key("device key", device_key)?
        .nonce("client_nonce", client_nonce)?
        .nonce("host_nonce", host_nonce)?
        .byte("outcome", outcome)?
        .done()
}

/// The host proof input: `"pitwall-v2-host-proof"` ‖ host_id ‖ client_nonce
/// ‖ host_nonce ‖ `A`.
pub fn host_proof_input(host_id: &str, client_nonce: &[u8], host_nonce: &[u8], addresses: &[Vec<u8>]) -> Result<Vec<u8>, EngineError> {
    Input::new("pitwall-v2-host-proof")
        .id("host_id", host_id)?
        .nonce("client_nonce", client_nonce)?
        .nonce("host_nonce", host_nonce)?
        .addresses(addresses)?
        .done()
}

/// The device proof input: `"pitwall-v2-device-proof"` ‖ host_id ‖ host key
/// ‖ device_id ‖ client_nonce ‖ host_nonce.
pub fn device_proof_input(
    host_id: &str,
    host_key: &[u8],
    device_id: &str,
    client_nonce: &[u8],
    host_nonce: &[u8],
) -> Result<Vec<u8>, EngineError> {
    Input::new("pitwall-v2-device-proof")
        .id("host_id", host_id)?
        .key("host key", host_key)?
        .id("device_id", device_id)?
        .nonce("client_nonce", client_nonce)?
        .nonce("host_nonce", host_nonce)?
        .done()
}

/// The reject input: `"pitwall-v2-reject"` ‖ host_id ‖ client_nonce ‖
/// host_nonce ‖ code (1: the number of the `RejectCode` value).
pub fn reject_input(host_id: &str, client_nonce: &[u8], host_nonce: &[u8], code: i32) -> Result<Vec<u8>, EngineError> {
    Input::new("pitwall-v2-reject")
        .id("host_id", host_id)?
        .nonce("client_nonce", client_nonce)?
        .nonce("host_nonce", host_nonce)?
        .byte("code", code)?
        .done()
}

#[cfg(test)]
mod tests {
    use super::*;

    const ID: &str = "9c4e7a2b-1f3d-4b5a-8e6c-7d2f1a0b3c4e";

    fn key() -> Vec<u8> {
        let pkcs8 = EcdsaKeyPair::generate_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, &SystemRandom::new()).expect("a key");
        HostKey::from_pkcs8(pkcs8.as_ref()).expect("parses").public_key()
    }

    fn refused(result: Result<Vec<u8>, EngineError>, field: &str) {
        match result {
            Err(error) => {
                assert_eq!(error.code, ErrorCode::InvalidArgument, "{field}");
                assert!(error.message.contains(field), "{field}: {}", error.message);
            }
            Ok(bytes) => panic!("{field}: built {} bytes", bytes.len()),
        }
    }

    #[test]
    fn e703_each_field_refused_by_name() {
        let (k, n) = (key(), [7u8; AUTH_NONCE_BYTES]);
        let a = vec![vec![100, 64, 0, 1]];
        refused(request_input(ID, 1, &k, &n[..31], "x"), "client_nonce");
        refused(cancel_input(&ID[..35], ID, &n, &n), "host_id");
        refused(cancel_input(ID, &format!("{ID}0"), &n, &n), "device_id");
        refused(result_input(ID, ID, &k[..64], &n, &n, 1), "device key");
        refused(result_input(ID, ID, &k, &n, &n, -1), "outcome");
        refused(device_proof_input(ID, &k, ID, &n, &n[..1]), "host_nonce");
        refused(reject_input(ID, &n, &n, 256), "code");
        refused(request_input(ID, 256, &k, &n, "x"), "kind");
        refused(request_input(ID, 1, &k, &n, ""), "name");
        let fields = PendingFields {
            host_id: ID,
            host_key: &k,
            device_id: ID,
            device_key: &k,
            client_nonce: &n,
            host_nonce: &n,
            expires_ms: 1,
            addresses: &a,
            host_name: "",
        };
        refused(pending_input(&fields), "host_name");
        refused(
            pending_input(&PendingFields {
                addresses: &[],
                host_name: "h",
                ..fields
            }),
            "addresses",
        );
        refused(host_proof_input(ID, &n, &n, &[vec![0; 15]]), "address");
        refused(host_proof_input(ID, &n, &n, &[vec![0; 17]]), "address");
    }

    #[test]
    fn e703_limits_at_and_past() {
        let (k, n) = (key(), [7u8; AUTH_NONCE_BYTES]);
        assert_eq!(*reject_input(ID, &n, &n, 255).expect("255").last().expect("a byte"), 255);
        assert_eq!(*reject_input(ID, &n, &n, 0).expect("0").last().expect("a byte"), 0);
        refused(reject_input(ID, &n, &n, 256), "code");
        let name = "a".repeat(DEVICE_NAME_MAX);
        let built = request_input(ID, 1, &k, &n, &name).expect("40 characters");
        assert_eq!(built[built.len() - 41], 40);
        refused(request_input(ID, 1, &k, &n, &"a".repeat(DEVICE_NAME_MAX + 1)), "name");
        let mixed = vec![vec![1; 4], vec![2; 16]];
        let built = host_proof_input(ID, &n, &n, &mixed).expect("4 and 16 bytes");
        assert_eq!(&built[built.len() - 23..built.len() - 21], &[2, 4]);
        assert_eq!(built[built.len() - 17], 16);
        let max: Vec<Vec<u8>> = vec![vec![0; 16]; PAIR_ADDRESSES_MAX];
        assert!(host_proof_input(ID, &n, &n, &max).is_ok());
        refused(
            host_proof_input(ID, &n, &n, &vec![vec![0; 16]; PAIR_ADDRESSES_MAX + 1]),
            "addresses",
        );
    }

    #[test]
    fn e703_checks_refuse_wrong_lengths() {
        let good = pair_key("K7QDM2XR9FTP");
        let tag = hmac(&good, b"input");
        assert!(hmac_verify(&good, b"input", &tag));
        assert!(!hmac_verify(&good, b"input", &[tag.as_slice(), &[0]].concat()));
        assert!(!hmac_verify(&good, b"input", &[]));
        assert!(!hmac_verify(&pair_key("K7QDM2XR9FTQ"), b"input", &tag));
        assert!(!verify(&[], b"input", &[0; 64]));
        assert!(!verify(&key(), b"input", &[0; 65]));
        assert!(!verify(&key(), b"input", &[0; 64]));
        assert!(!is_valid_public_key(&[]));
        assert!(is_valid_public_key(&key()));
    }

    #[test]
    fn e703_code_round_trip() {
        assert_eq!(read_code(&code_of(0x0FFF_FFFF_FFFF_FFFF)).as_deref(), Some("ZZZZZZZZZZZZ"));
        assert_eq!(read_code("k7qd-m2xr-9ftp-"), Some("K7QDM2XR9FTP".to_string()));
        assert_eq!(read_code("K7QD\tM2XR9FTP"), None, "a tab is not removed");
        assert_eq!(read_code("\u{0131}7QDM2XR9FTP"), None, "only ASCII upper case");
    }

    #[test]
    fn e703_unreadable_key_file_is_not_a_parse_error() {
        let dir = tempfile::tempdir().expect("temp dir");
        // A folder in the place of the file: reading fails with its cause,
        // and nothing is made in its place.
        std::fs::create_dir(key_file(dir.path())).expect("a folder");
        let error = load_or_make(dir.path()).expect_err("cannot read");
        assert_eq!(error.code, ErrorCode::Internal);
        assert!(error.message.starts_with("reading "), "{}", error.message);
        assert!(key_file(dir.path()).is_dir());
    }

    #[test]
    fn e703_made_file_leaves_no_temp_and_debug_shows_nothing() {
        let dir = tempfile::tempdir().expect("temp dir");
        let state = dir.path().join("state");
        let key = load_or_make(&state).expect("made");
        let names: Vec<_> = std::fs::read_dir(&state)
            .expect("list")
            .map(|entry| entry.expect("entry").file_name())
            .collect();
        assert_eq!(names, vec![std::ffi::OsString::from(HOST_KEY_FILE)]);
        assert_eq!(format!("{key:?}"), "HostKey");
        assert_eq!(key.fingerprint().len(), 64);
    }

    fn new_pkcs8() -> Vec<u8> {
        EcdsaKeyPair::generate_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, &SystemRandom::new())
            .expect("a key")
            .as_ref()
            .to_vec()
    }

    fn names(dir: &Path) -> Vec<String> {
        let mut names: Vec<String> = std::fs::read_dir(dir)
            .expect("list")
            .map(|entry| entry.expect("entry").file_name().to_string_lossy().into_owned())
            .collect();
        names.sort();
        names
    }

    #[test]
    fn e703_ids_must_be_lower_case_uuids() {
        let (k, n) = (key(), [7u8; AUTH_NONCE_BYTES]);
        assert!(cancel_input(ID, ID, &n, &n).is_ok());
        refused(cancel_input(&ID.to_uppercase(), ID, &n, &n), "host_id");
        refused(cancel_input(ID, &"\u{e9}".repeat(18), &n, &n), "device_id");
        refused(cancel_input(ID, &"0".repeat(36), &n, &n), "device_id");
        refused(cancel_input(ID, &ID.replace('-', "0"), &n, &n), "device_id");
        refused(cancel_input(ID, &format!("-{}", &ID[1..]), &n, &n), "device_id");
        refused(cancel_input(ID, &ID.replacen('7', "g", 1), &n, &n), "device_id");
        refused(request_input(&ID.to_uppercase(), 1, &k, &n, "x"), "device_id");
        refused(reject_input(&ID.replacen('a', "A", 1), &n, &n, 1), "host_id");
    }

    #[test]
    fn e703_code_uses_every_character_at_every_position() {
        let mut seen = [[false; 32]; PAIR_CODE_CHARS];
        for _ in 0..1000 {
            let code = new_code();
            assert_eq!(read_code(&code).as_deref(), Some(code.as_str()));
            for (position, byte) in code.bytes().enumerate() {
                let index = CODE_ALPHABET.iter().position(|c| *c == byte).expect("in the alphabet");
                seen[position][index] = true;
            }
        }
        // A false failure has a chance of about 6e-12.
        for (position, row) in seen.iter().enumerate() {
            assert!(row.iter().all(|s| *s), "position {position} misses a character");
        }
    }

    #[test]
    fn e703_dangling_link_is_never_replaced() {
        let dir = tempfile::tempdir().expect("temp dir");
        let file = key_file(dir.path());
        std::os::unix::fs::symlink(dir.path().join("elsewhere.p8"), &file).expect("a link");
        let error = load_or_make(dir.path()).expect_err("a dangling link stops");
        assert!(error.message.starts_with("reading "), "{}", error.message);
        assert!(std::fs::symlink_metadata(&file).expect("meta").file_type().is_symlink());
        assert!(!dir.path().join("elsewhere.p8").exists());
        assert_eq!(names(dir.path()), vec![HOST_KEY_FILE.to_string()], "no temp file is left");
    }

    #[test]
    fn e703_file_that_appears_while_making_is_kept_and_loaded() {
        let dir = tempfile::tempdir().expect("temp dir");
        let file = key_file(dir.path());
        // Another engine made the file between the read and the link.
        let theirs = new_pkcs8();
        std::fs::write(&file, &theirs).expect("write");
        let key = make(dir.path(), &file).expect("loads the file that is there");
        assert_eq!(std::fs::read(&file).expect("read"), theirs, "the file is not changed");
        assert_eq!(key.public_key(), HostKey::from_pkcs8(&theirs).expect("parses").public_key());
        assert_eq!(names(dir.path()), vec![HOST_KEY_FILE.to_string()], "no temp file is left");
        // A file that appears and does not parse stops, and stays.
        std::fs::write(&file, b"garbage").expect("write");
        let error = make(dir.path(), &file).expect_err("does not parse");
        assert!(error.message.starts_with("the host key file does not parse: "), "{}", error.message);
        assert_eq!(std::fs::read(&file).expect("read"), b"garbage");
    }

    #[test]
    fn e703_unreadable_key_file_stops_and_stays() {
        let dir = tempfile::tempdir().expect("temp dir");
        let state = dir.path().join("state");
        std::fs::create_dir(&state).expect("state");
        let file = key_file(&state);
        let bytes = new_pkcs8();
        std::fs::write(&file, &bytes).expect("write");
        std::fs::set_permissions(&file, std::fs::Permissions::from_mode(0o000)).expect("mode");
        // A read error makes nothing: not even the folder mode is touched.
        std::fs::set_permissions(&state, std::fs::Permissions::from_mode(0o750)).expect("mode");
        let devices = DeviceStore::open(&state.join("devices.json")).expect("the store");
        let error = load_at_start(&devices).expect_err("a file that cannot be read stops");
        assert!(error.message.starts_with("reading "), "{}", error.message);
        assert_eq!(std::fs::metadata(&state).expect("meta").permissions().mode() & 0o777, 0o750);
        std::fs::set_permissions(&file, std::fs::Permissions::from_mode(0o600)).expect("mode");
        assert_eq!(std::fs::read(&file).expect("read"), bytes, "the file is not replaced");
        assert_eq!(names(&state), vec![HOST_KEY_FILE.to_string()]);
    }

    #[test]
    fn e703_open_modes_load_and_are_seen() {
        let dir = tempfile::tempdir().expect("temp dir");
        let state = dir.path().join("state");
        std::fs::create_dir(&state).expect("state");
        let file = key_file(&state);
        let bytes = new_pkcs8();
        std::fs::write(&file, &bytes).expect("write");
        std::fs::set_permissions(&file, std::fs::Permissions::from_mode(0o644)).expect("mode");
        std::fs::set_permissions(&state, std::fs::Permissions::from_mode(0o757)).expect("mode");
        assert_eq!(open_mode(&file).expect("mode"), Some(0o644));
        assert_eq!(open_mode(&state).expect("mode"), Some(0o757));
        let key = load_or_make(&state).expect("loads, with a warning");
        assert_eq!(key.public_key(), HostKey::from_pkcs8(&bytes).expect("parses").public_key());
        assert_eq!(std::fs::read(&file).expect("read"), bytes);
        std::fs::set_permissions(&file, std::fs::Permissions::from_mode(0o600)).expect("mode");
        std::fs::set_permissions(&state, std::fs::Permissions::from_mode(0o711)).expect("mode");
        assert_eq!(open_mode(&file).expect("mode"), None);
        assert_eq!(open_mode(&state).expect("mode"), None, "only read or write counts");
        std::fs::set_permissions(&file, std::fs::Permissions::from_mode(0o620)).expect("mode");
        assert_eq!(open_mode(&file).expect("mode"), Some(0o620));
    }

    #[test]
    fn e703_stale_temps_are_removed() {
        let dir = tempfile::tempdir().expect("temp dir");
        let now = SystemTime::now();
        let hour = std::time::Duration::from_secs(3600);
        let at = |name: &str, time: SystemTime| {
            let path = dir.path().join(name);
            std::fs::File::create(&path).expect("create").set_modified(time).expect("time");
        };
        at(".host_key.p8.0123456789abcdef.tmp", now - hour);
        at(".host_key.p8.fedcba9876543210.tmp", now + hour);
        at(".host_key.p8.AAAABBBBCCCCDDDD.tmp", now - hour);
        at(".host_key.p8.0123456789abcde.tmp", now - hour);
        at("other.tmp", now - hour);
        load_or_make(dir.path()).expect("made");
        assert_eq!(
            names(dir.path()),
            vec![
                ".host_key.p8.0123456789abcde.tmp".to_string(),
                ".host_key.p8.AAAABBBBCCCCDDDD.tmp".to_string(),
                ".host_key.p8.fedcba9876543210.tmp".to_string(),
                HOST_KEY_FILE.to_string(),
                "other.tmp".to_string(),
            ],
            "only an older temp file of this card's pattern goes"
        );
    }

    #[test]
    fn e703_failed_link_leaves_no_temp() {
        let dir = tempfile::tempdir().expect("temp dir");
        // The name cannot be linked: its folder does not exist.
        let error = make(dir.path(), &dir.path().join("missing").join(HOST_KEY_FILE)).expect_err("no folder");
        assert!(error.message.starts_with("writing "), "{}", error.message);
        assert!(names(dir.path()).is_empty(), "the temp file is removed");
    }

    #[test]
    fn e703_empty_state_is_the_current_folder() {
        assert_eq!(folder(Path::new("")), Path::new("."));
        assert_eq!(folder(Path::new("/a")), Path::new("/a"));
    }
}
