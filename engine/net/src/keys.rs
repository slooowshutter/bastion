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
use std::path::{Path, PathBuf};

use pitwall_core::limits::{AUTH_NONCE_BYTES, P256_SIGNATURE_BYTES, PAIR_PROOF_BYTES};
use pitwall_core::{EngineError, not_built};

use crate::devices::DeviceStore;

/// The name of the host key file in `<root>/state/` (CONTRACTS-7.md 12.4).
pub const HOST_KEY_FILE: &str = "host_key.p8";

/// The host key file of a state folder: `<state>/host_key.p8`.
pub fn key_file(state: &Path) -> PathBuf {
    state.join(HOST_KEY_FILE)
}

/// The P-256 key pair of this engine (CONTRACTS-7.md 3.1), read from the
/// PKCS#8 DER bytes of `host_key.p8`. Opaque: the private half never leaves
/// it, and its `Debug` shows nothing of it.
pub struct HostKey {
    _private: (),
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
        let _ = pkcs8;
        not_built("E703")
    }

    /// The public key: `P256_PUBLIC_KEY_BYTES`, SEC1 uncompressed.
    pub fn public_key(&self) -> Vec<u8> {
        not_built("E703")
    }

    /// Signs `message` (ECDSA P-256, SHA-256, a fresh random nonce from the
    /// system's generator): `r ‖ s`, `P256_SIGNATURE_BYTES`. A failure of
    /// `ring` is `INTERNAL` with its cause.
    pub fn sign(&self, message: &[u8]) -> Result<[u8; P256_SIGNATURE_BYTES], EngineError> {
        let _ = message;
        not_built("E703")
    }

    /// `fingerprint(&self.public_key())`.
    pub fn fingerprint(&self) -> String {
        not_built("E703")
    }
}

/// The hook of the start of `pitwalld` (CONTRACTS-7.md 3.1, 15.2): loads
/// `key_file(<folder of devices.json>)`, or makes it when it is missing
/// (`EcdsaKeyPair::generate_pkcs8`, written to a new file of mode 0600 in a
/// folder of mode 0700, then renamed), and puts the key into
/// `devices.host_key_slot()`. A file that does not parse is an error whose
/// message is "the host key file does not parse: <cause>. Move it away to
/// make a new key; every paired phone must then pair again.", and the file
/// is left as it is: the engine never replaces it by itself. `pitwalld`
/// prints "pitwalld: " and that message, and stops.
///
/// Until card E703 is built this hook does nothing, so the engine starts.
pub fn load_at_start(devices: &DeviceStore) -> Result<(), EngineError> {
    let _ = devices;
    Ok(())
}

/// The host key of this engine (CONTRACTS-7.md 3.1). When the slot of
/// `devices` is empty (a test, or an engine that did not call
/// `load_at_start`), it loads or makes the file as `load_at_start` does and
/// fills the slot first; each later call gives the same key with no file
/// read. Errors as `load_at_start`.
pub fn host_key(devices: &DeviceStore) -> Result<&HostKey, EngineError> {
    // Where the key lives, and the folder of its file.
    let _ = (devices.host_key_slot(), devices.file());
    not_built("E703")
}

/// A new code (CONTRACTS-7.md 4.2): 8 bytes from the system's generator as a
/// big-endian `u64`, then `code_of` of it.
pub fn new_code() -> String {
    not_built("E703")
}

/// The low 60 bits of `bits` as `PAIR_CODE_CHARS` digits of base 32, most
/// significant first, with the Crockford alphabet
/// `0123456789ABCDEFGHJKMNPQRSTVWXYZ`. The top 4 bits are not used.
pub fn code_of(bits: u64) -> String {
    let _ = bits;
    not_built("E703")
}

/// The reading rule of CONTRACTS-7.md 4.2: upper case; every `-` and space
/// removed; `O` becomes `0`, `I` and `L` become `1`. `None` when the result
/// is not `PAIR_CODE_CHARS` characters of the alphabet.
pub fn read_code(text: &str) -> Option<String> {
    let _ = text;
    not_built("E703")
}

/// The pair key (3.3): SHA-256 of `"pitwall-v2-pair-key"` ‖ the ASCII bytes
/// of `code` (a code as `read_code` gives it). Never sent, never logged.
pub fn pair_key(code: &str) -> [u8; 32] {
    let _ = code;
    not_built("E703")
}

/// HMAC-SHA256 of `input` with the pair key: `PAIR_PROOF_BYTES`.
pub fn hmac(pair_key: &[u8; 32], input: &[u8]) -> [u8; PAIR_PROOF_BYTES] {
    let _ = (pair_key, input);
    not_built("E703")
}

/// True when `tag` is the HMAC of `input` with the pair key, checked in
/// constant time (`ring::hmac::verify`). A tag of another length is false.
pub fn hmac_verify(pair_key: &[u8; 32], input: &[u8], tag: &[u8]) -> bool {
    let _ = (pair_key, input, tag);
    not_built("E703")
}

/// True when `signature` (`r ‖ s`) of `input` verifies with `public_key`
/// (`ECDSA_P256_SHA256_FIXED`). A key or a signature of another length, or a
/// key that is not a point of the curve, is false.
pub fn verify(public_key: &[u8], input: &[u8], signature: &[u8]) -> bool {
    let _ = (public_key, input, signature);
    not_built("E703")
}

/// True when `key` is `P256_PUBLIC_KEY_BYTES` long, starts with `0x04` and
/// is a point of the curve P-256.
pub fn is_valid_public_key(key: &[u8]) -> bool {
    let _ = key;
    not_built("E703")
}

/// Lower-case hex of the SHA-256 of a public key: 64 characters (section 1).
pub fn fingerprint(public_key: &[u8]) -> String {
    let _ = public_key;
    not_built("E703")
}

/// `AUTH_NONCE_BYTES` random bytes from the system's generator, for one use.
pub fn nonce() -> [u8; AUTH_NONCE_BYTES] {
    not_built("E703")
}

/// An address as a frame holds it (`KeyChallenge.addresses`,
/// `PairPending.addresses`): 4 bytes for IPv4, 16 for IPv6, network order.
pub fn address_bytes(address: std::net::IpAddr) -> Vec<u8> {
    let _ = address;
    not_built("E703")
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
// that is not 36 bytes, a key that is not 65, a nonce that is not 32, 0 or
// more than `PAIR_ADDRESSES_MAX` addresses, an address that is not 4 or 16
// bytes, a name of 0 or more than `DEVICE_NAME_MAX` characters, a number (a
// kind, an outcome, a code) outside 0 to 255.

/// The request proof input: `"pitwall-v2-pair-request"` ‖ device_id ‖ kind
/// (1) ‖ device key ‖ client_nonce ‖ `N(name)`.
pub fn request_input(device_id: &str, kind: i32, device_key: &[u8], client_nonce: &[u8], name: &str) -> Result<Vec<u8>, EngineError> {
    let _ = (device_id, kind, device_key, client_nonce, name);
    not_built("E703")
}

/// The pending proof input: `"pitwall-v2-pair-pending"` ‖ host_id ‖ host key
/// ‖ device_id ‖ device key ‖ client_nonce ‖ host_nonce ‖ expires_ms (8) ‖
/// `A` ‖ `N(host_name)`.
pub fn pending_input(fields: &PendingFields<'_>) -> Result<Vec<u8>, EngineError> {
    let _ = fields;
    not_built("E703")
}

/// The cancel proof input: `"pitwall-v2-pair-cancel"` ‖ host_id ‖ device_id
/// ‖ client_nonce ‖ host_nonce.
pub fn cancel_input(host_id: &str, device_id: &str, client_nonce: &[u8], host_nonce: &[u8]) -> Result<Vec<u8>, EngineError> {
    let _ = (host_id, device_id, client_nonce, host_nonce);
    not_built("E703")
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
    let _ = (host_id, device_id, device_key, client_nonce, host_nonce, outcome);
    not_built("E703")
}

/// The host proof input: `"pitwall-v2-host-proof"` ‖ host_id ‖ client_nonce
/// ‖ host_nonce ‖ `A`.
pub fn host_proof_input(host_id: &str, client_nonce: &[u8], host_nonce: &[u8], addresses: &[Vec<u8>]) -> Result<Vec<u8>, EngineError> {
    let _ = (host_id, client_nonce, host_nonce, addresses);
    not_built("E703")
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
    let _ = (host_id, host_key, device_id, client_nonce, host_nonce);
    not_built("E703")
}

/// The reject input: `"pitwall-v2-reject"` ‖ host_id ‖ client_nonce ‖
/// host_nonce ‖ code (1: the number of the `RejectCode` value).
pub fn reject_input(host_id: &str, client_nonce: &[u8], host_nonce: &[u8], code: i32) -> Result<Vec<u8>, EngineError> {
    let _ = (host_id, client_nonce, host_nonce, code);
    not_built("E703")
}
