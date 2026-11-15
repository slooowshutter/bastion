//! Card E717. The key of Apple (CONTRACTS-7.md 7.5): `set_push_key`, which
//! writes or removes its two files in the state folder, and `read_key`, the
//! one reader of those files.
//!
//! The key is a secret: it is never logged, never in an error text, never in
//! an argument of a process and never in a `Debug`. The sender
//! (`apns::ApnsSender::load_key`, card E708) reads the two files through
//! `read_key` and has no reader of its own, so the rule of what is a key is
//! written once: `set_push_key` and `read_key` share one private decoder of
//! the PEM text. Card E708 therefore needs this card merged first.

use std::path::Path;

use pitwall_core::{EngineError, Paths};
use pitwall_protocol::not_built;
use pitwall_protocol::pb;
use pitwall_term::registry::Caller;
use ring::signature::EcdsaKeyPair;

/// The file of the key in `<root>/state/` (12.4): the PEM text that Apple
/// gives, mode 0600.
pub const KEY_FILE: &str = "apns_key.p8";

/// The file of its IDs in `<root>/state/` (12.4):
/// `{"key_id":"<10>","team_id":"<10>"}`, mode 0600.
pub const IDS_FILE: &str = "apns.json";

/// The error of `set_push_key` from a caller that is not on the local
/// socket, as a `FAILED_PRECONDITION` (7.5).
pub const LOCAL_ONLY: &str = "Use the tool on the host.";

/// The error of `set_push_key` for a key that is not a PKCS#8 P-256 key that
/// `ring` reads, as an `INVALID_ARGUMENT` (7.5).
pub const NOT_A_KEY: &str = "This is not a push key of Apple.";

/// The key of Apple as `read_key` read it: the key pair and its two IDs.
/// Its `Debug` shows the IDs and never the key.
pub struct ApnsKey {
    /// Read from `KEY_FILE` with `ECDSA_P256_SHA256_FIXED_SIGNING`.
    #[allow(dead_code)] // `sign` reads it; card E717 removes this line.
    pair: EcdsaKeyPair,
    /// 10 characters of `A-Z 0-9`.
    key_id: String,
    /// 10 characters of `A-Z 0-9`.
    team_id: String,
}

impl ApnsKey {
    /// The key ID of `IDS_FILE`: the `kid` of the token of Apple (7.3).
    pub fn key_id(&self) -> &str {
        &self.key_id
    }

    /// The team ID of `IDS_FILE`: the `iss` of the token of Apple (7.3).
    pub fn team_id(&self) -> &str {
        &self.team_id
    }

    /// The 64 bytes of an ES256 signature of `message` (the fixed form of
    /// `ECDSA_P256_SHA256_FIXED_SIGNING`, with `ring`'s system random), for
    /// the token of Apple (7.3). A failure of `ring` is `KeyFileError::Sign`.
    pub fn sign(&self, _message: &[u8]) -> Result<Vec<u8>, KeyFileError> {
        not_built("E717")
    }
}

impl std::fmt::Debug for ApnsKey {
    /// The IDs only: the key is a secret (7.5).
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("ApnsKey")
            .field("key_id", &self.key_id)
            .field("team_id", &self.team_id)
            .finish_non_exhaustive()
    }
}

/// Why `read_key` found no key that works. The text names a file and what is
/// wrong with it, and never holds a byte of what the file holds.
#[derive(Debug, Clone, PartialEq, Eq, thiserror::Error)]
pub enum KeyFileError {
    /// One of the two files is there and the other, `file`, is missing.
    #[error("{file} is missing beside the other file of the push key")]
    Missing { file: &'static str },
    /// `file` is there and cannot be read. `cause` is the text of the
    /// error of the system (never what the file holds).
    #[error("{file} cannot be read: {cause}")]
    Unreadable { file: &'static str, cause: String },
    /// `KEY_FILE` is not the PEM text of a PKCS#8 key that
    /// `EcdsaKeyPair::from_pkcs8` reads with `ECDSA_P256_SHA256_FIXED_SIGNING`.
    #[error("{KEY_FILE} is not a push key of Apple")]
    NotAKey,
    /// `IDS_FILE` is not a JSON object whose `key_id` and `team_id` are each
    /// 10 characters of `A-Z 0-9`.
    #[error("{IDS_FILE} does not hold a key ID and a team ID of 10 characters of A-Z 0-9")]
    BadIds,
    /// `ring` could not sign.
    #[error("the push key could not sign")]
    Sign,
}

/// `set_push_key` (7.5), from `caller`:
///
/// 1. Not `caller.local`: `FAILED_PRECONDITION` `LOCAL_ONLY`, nothing
///    changes.
/// 2. An empty `key_pem`: removes both files (a missing one is fine), and
///    push is off. The IDs are not looked at.
/// 3. `key_pem` must be the PEM form (`-----BEGIN PRIVATE KEY-----`, base64,
///    `-----END PRIVATE KEY-----`) of a PKCS#8 key that
///    `ring::signature::EcdsaKeyPair::from_pkcs8` reads with
///    `ECDSA_P256_SHA256_FIXED_SIGNING` (the decoder that `read_key` uses
///    too); else `INVALID_ARGUMENT` `NOT_A_KEY`. `key_id` and `team_id` must
///    each be 10 characters of `A-Z 0-9`; else `INVALID_ARGUMENT` with a text
///    that names the field. A refused call changes no file.
/// 4. Writes `KEY_FILE` (the bytes of `key_pem` as given) and `IDS_FILE`
///    (`{"key_id":"…","team_id":"…"}`, compact, in that order) in
///    `paths.state()` (made with mode 0700 when missing). Each goes to a new
///    file in that folder, created with mode 0600 (`OpenOptions::mode`)
///    before a byte is written, so the key is never on disk with a wider
///    mode, and is then renamed over the old one. A write that fails is
///    `INTERNAL` with its cause, and never with the key; the new file is
///    removed.
///
/// The caller then makes the sender read the files again (`load_key`).
pub fn set_push_key(_paths: &Paths, _caller: &Caller, _set: &pb::SetPushKey) -> Result<(), EngineError> {
    not_built("E717")
}

/// Reads the two files of 7.5 in the folder `state` (the state folder;
/// `ApnsSender::load_key` gives its `key_dir`), as `set_push_key` writes
/// them. Blocking: it reads files.
///
/// - Neither file: `Ok(None)`, push is off.
/// - Both, and both parse: `Ok(Some(key))`.
/// - Only one: `Missing` with the name of the other. A file that cannot be
///   read: `Unreadable`. A key that the decoder of `set_push_key` refuses:
///   `NotAKey`. IDs that `set_push_key` would refuse: `BadIds`.
///
/// No error text holds a line of the key (see `KeyFileError`).
pub fn read_key(_state: &Path) -> Result<Option<ApnsKey>, KeyFileError> {
    not_built("E717")
}
