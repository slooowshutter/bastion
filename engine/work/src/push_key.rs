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
//!
//! The two files are both there or both gone, and always of one call of
//! `set_push_key`. The reader knows a pair belongs together by the order of
//! the writer, not by what the files hold (7.5 and the acceptance tests fix
//! the text of `IDS_FILE`, so it cannot hold a hash of the key): the writer
//! removes the old `IDS_FILE` before the new `KEY_FILE` takes its name, so at
//! every moment, a crash included, the folder holds the old pair, one file
//! alone (an error of the reader: push is off) or the new pair. One lock in
//! the process keeps a reader and the writers apart, so no read sees half of
//! a change and no two writes mix. The new files have a name of their own
//! for each call, and the leftovers of a crash (a copy of the key) are
//! removed by the next `set_push_key` and by each `read_key`, which the
//! engine calls at its start.

use std::ffi::OsStr;
use std::io::{Read, Write};
use std::os::unix::fs::{DirBuilderExt, MetadataExt, OpenOptionsExt};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Mutex, MutexGuard, PoisonError};

use base64::Engine as _;
use pitwall_core::{EngineError, Paths};
use pitwall_protocol::pb;
use pitwall_term::registry::Caller;
use ring::rand::SystemRandom;
use ring::signature::{ECDSA_P256_SHA256_FIXED_SIGNING, EcdsaKeyPair};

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
    pub fn sign(&self, message: &[u8]) -> Result<Vec<u8>, KeyFileError> {
        let rng = SystemRandom::new();
        let signature = self.pair.sign(&rng, message).map_err(|_| KeyFileError::Sign)?;
        Ok(signature.as_ref().to_vec())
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
    /// `path`, a file of the key or the state folder, has `mode`, which lets
    /// another user read or change the key: a file must give nothing to the
    /// group and to others, and the folder no write to them.
    #[error("{path} has mode {mode:04o}: another user can read or change the push key there")]
    Exposed { path: String, mode: u32 },
    /// `path`, a file of the key or the state folder, is a symbolic link: the
    /// key is read only from files of its own.
    #[error("{path} is a link: the push key is read only from a file of its own")]
    Link { path: String },
}

/// `set_push_key` (7.5), from `caller`:
///
/// 1. Not `caller.local`: `FAILED_PRECONDITION` `LOCAL_ONLY`, nothing
///    changes.
/// 2. An empty `key_pem`: removes both files (a missing one is fine) and the
///    new files that a crash left (see 4), and push is off. The IDs are not
///    looked at. A file that cannot be removed is `INTERNAL` with its cause.
/// 3. `key_pem` must be the PEM form (`-----BEGIN PRIVATE KEY-----`, base64,
///    `-----END PRIVATE KEY-----`) of a PKCS#8 key that
///    `ring::signature::EcdsaKeyPair::from_pkcs8` reads with
///    `ECDSA_P256_SHA256_FIXED_SIGNING` (the decoder that `read_key` uses
///    too); else `INVALID_ARGUMENT` `NOT_A_KEY`. `key_id` and `team_id` must
///    each be 10 characters of `A-Z 0-9`; else `INVALID_ARGUMENT` with a text
///    that names the field. A refused call changes no file.
/// 4. Removes the new files that a crash left, then writes `KEY_FILE` (the
///    bytes of `key_pem` as given) and `IDS_FILE`
///    (`{"key_id":"…","team_id":"…"}`, compact, in that order) in
///    `paths.state()` (made with mode 0700 when missing). Both go first to
///    new files in that folder, with a name of their own for this call,
///    created with mode 0600 (`OpenOptions::mode`) before a byte is written,
///    so the key is never on disk with a wider mode. Then the old `IDS_FILE`
///    is removed, the new key file is renamed to `KEY_FILE` and the new IDs
///    file to `IDS_FILE`, with a sync of the folder after each step: no
///    moment holds a key beside the IDs of another. A step that fails is
///    `INTERNAL` with its cause, and never with the key; the new files are
///    removed, and when the old pair was already touched both files are
///    removed too (push is off, never a mixed pair).
///
/// The caller then makes the sender read the files again (`load_key`).
pub fn set_push_key(paths: &Paths, caller: &Caller, set: &pb::SetPushKey) -> Result<(), EngineError> {
    set_with(paths, caller, set, &|_| Ok(()))
}

/// `set_push_key`, with `fault` called before each step of the write (a test
/// makes a step fail, or stops there as a crash would).
fn set_with(paths: &Paths, caller: &Caller, set: &pb::SetPushKey, fault: &dyn Fn(Step) -> std::io::Result<()>) -> Result<(), EngineError> {
    if !caller.local {
        return Err(EngineError::new(pb::ErrorCode::FailedPrecondition, LOCAL_ONLY));
    }
    let state = paths.state();
    if set.key_pem.is_empty() {
        let _held = hold();
        remove_new_files(&state)?;
        remove_if_there(&state.join(IDS_FILE))?;
        remove_if_there(&state.join(KEY_FILE))?;
        return sync_folder(&state).map_err(|error| EngineError::internal(&format!("cannot sync {}", state.display()), error));
    }
    // The key first, in the one decoder that `read_key` uses too.
    read_pair(set.key_pem.as_bytes()).ok_or_else(|| EngineError::invalid(NOT_A_KEY))?;
    if !is_key_id(&set.key_id) {
        return Err(EngineError::invalid(format!("key_id must be {}", ID_RULE)));
    }
    if !is_key_id(&set.team_id) {
        return Err(EngineError::invalid(format!("team_id must be {}", ID_RULE)));
    }
    let _held = hold();
    make_state(&state)?;
    remove_new_files(&state)?;
    let ids = format!(r#"{{"key_id":"{}","team_id":"{}"}}"#, set.key_id, set.team_id);
    write_pair(&state, set.key_pem.as_bytes(), ids.as_bytes(), fault)
}

/// Reads the two files of 7.5 in the folder `state` (the state folder;
/// `ApnsSender::load_key` gives its `key_dir`), as `set_push_key` writes
/// them. Blocking: it reads files.
///
/// First it removes the new files of `set_push_key` that a crash left (a
/// copy of the key); one that cannot be removed is a `warn` line with its
/// path and cause, and the read goes on.
///
/// - Neither file: `Ok(None)`, push is off.
/// - Both, and both parse: `Ok(Some(key))`, only when neither file is a
///   link, each gives nothing to the group and others (mode 0600 or less),
///   and the folder is no link and gives no write to the group and others.
///   Else `Link` or `Exposed`, which name the path (and the mode). These are
///   checked last, so a file that does not parse is named as such first.
/// - Only one: `Missing` with the name of the other. A file that cannot be
///   read, or is not a regular file: `Unreadable`. A key that the decoder of
///   `set_push_key` refuses: `NotAKey`. IDs that `set_push_key` would
///   refuse: `BadIds`.
///
/// Two files that are there belong to one call of `set_push_key`: see the
/// order of its writes (module doc). No error text holds a line of the key
/// (see `KeyFileError`).
pub fn read_key(state: &Path) -> Result<Option<ApnsKey>, KeyFileError> {
    let _held = hold();
    // The engine reads the key at its start: a copy that a crash left goes
    // here.
    if let Err(error) = remove_new_files(state) {
        tracing::warn!(error = %error.message, "a new file of the push key is left");
    }
    let key_path = state.join(KEY_FILE);
    let ids_path = state.join(IDS_FILE);
    match (present(&key_path, KEY_FILE)?, present(&ids_path, IDS_FILE)?) {
        (false, false) => Ok(None),
        (false, true) => Err(KeyFileError::Missing { file: KEY_FILE }),
        (true, false) => Err(KeyFileError::Missing { file: IDS_FILE }),
        (true, true) => {
            let (key_bytes, key_mode) = read_file(&key_path, KEY_FILE)?;
            let pair = read_pair(&key_bytes).ok_or(KeyFileError::NotAKey)?;
            let (ids_bytes, ids_mode) = read_file(&ids_path, IDS_FILE)?;
            let ids: serde_json::Value = serde_json::from_slice(&ids_bytes).map_err(|_| KeyFileError::BadIds)?;
            let field = |name: &str| ids.get(name).and_then(serde_json::Value::as_str).unwrap_or_default();
            let key_id = field("key_id").to_string();
            let team_id = field("team_id").to_string();
            if !is_key_id(&key_id) || !is_key_id(&team_id) {
                return Err(KeyFileError::BadIds);
            }
            private(&key_path, key_mode, FILE_OPEN_BITS)?;
            private(&ids_path, ids_mode, FILE_OPEN_BITS)?;
            let folder = std::fs::symlink_metadata(state).map_err(|error| KeyFileError::Unreadable {
                file: KEY_FILE,
                cause: format!("{}: {error}", state.display()),
            })?;
            if folder.file_type().is_symlink() {
                return Err(KeyFileError::Link {
                    path: state.display().to_string(),
                });
            }
            private(state, folder.mode(), FOLDER_OPEN_BITS)?;
            Ok(Some(ApnsKey { pair, key_id, team_id }))
        }
    }
}

/// The bits of a file of the key that let another user read or change it.
const FILE_OPEN_BITS: u32 = 0o077;

/// The bits of the state folder that let another user put a file there.
const FOLDER_OPEN_BITS: u32 = 0o022;

/// `Exposed` when `mode` has one of `open` (see `read_key`).
fn private(path: &Path, mode: u32, open: u32) -> Result<(), KeyFileError> {
    if mode & open == 0 {
        return Ok(());
    }
    Err(KeyFileError::Exposed {
        path: path.display().to_string(),
        mode: mode & 0o7777,
    })
}

/// One lock in the process for the two files: `set_push_key` holds it for
/// its whole write and `read_key` for its whole read (module doc). A panic
/// while it was held leaves the files as a crash would, which the order of
/// the writes covers, so a poisoned lock is taken as it is.
fn hold() -> MutexGuard<'static, ()> {
    static FILES: Mutex<()> = Mutex::new(());
    FILES.lock().unwrap_or_else(PoisonError::into_inner)
}

/// The steps of a write of the pair, in their order (`write_pair`).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Step {
    WriteKey,
    WriteIds,
    RemoveOldIds,
    PlaceKey,
    PlaceIds,
}

/// Writes the pair in `state` (see `set_push_key`, 4), with `fault` before
/// each step.
fn write_pair(state: &Path, key: &[u8], ids: &[u8], fault: &dyn Fn(Step) -> std::io::Result<()>) -> Result<(), EngineError> {
    let key_new = new_path(state, KEY_FILE);
    let ids_new = new_path(state, IDS_FILE);
    let written = fault(Step::WriteKey)
        .and_then(|()| write_new(&key_new, key))
        .and_then(|()| fault(Step::WriteIds))
        .and_then(|()| write_new(&ids_new, ids));
    if let Err(error) = written {
        // The old pair is untouched.
        remove_logged(&key_new);
        remove_logged(&ids_new);
        return Err(EngineError::internal(
            &format!("cannot write the push key in {}", state.display()),
            error,
        ));
    }
    if let Err(error) = put_in_place(state, &key_new, &ids_new, fault) {
        // The old pair is touched: both go, and push is off.
        for path in [key_new, ids_new, state.join(IDS_FILE), state.join(KEY_FILE)] {
            remove_logged(&path);
        }
        if let Err(error) = sync_folder(state) {
            tracing::warn!(folder = %state.display(), %error, "cannot sync the folder of the push key");
        }
        return Err(EngineError::internal(
            &format!("cannot put the push key in place in {}", state.display()),
            error,
        ));
    }
    Ok(())
}

/// The old `IDS_FILE` goes first, so the new key never stands beside it;
/// the new IDs come last. A sync of the folder after each step keeps that
/// order on the disk.
fn put_in_place(state: &Path, key_new: &Path, ids_new: &Path, fault: &dyn Fn(Step) -> std::io::Result<()>) -> std::io::Result<()> {
    fault(Step::RemoveOldIds)?;
    match std::fs::remove_file(state.join(IDS_FILE)) {
        Err(error) if error.kind() != std::io::ErrorKind::NotFound => return Err(error),
        _ => {}
    }
    sync_folder(state)?;
    fault(Step::PlaceKey)?;
    std::fs::rename(key_new, state.join(KEY_FILE))?;
    sync_folder(state)?;
    fault(Step::PlaceIds)?;
    std::fs::rename(ids_new, state.join(IDS_FILE))?;
    sync_folder(state)
}

/// The text that `set_push_key` and `read_key` name for a bad ID.
const ID_RULE: &str = "10 characters of A-Z 0-9";

/// True when `id` is exactly 10 characters of `A-Z 0-9`.
fn is_key_id(id: &str) -> bool {
    id.len() == 10 && id.bytes().all(|byte| byte.is_ascii_uppercase() || byte.is_ascii_digit())
}

/// The DER bytes of the PEM text of a PKCS#8 private key, or `None` when the
/// text is not that form. The armor is stripped by hand and the base64 is
/// decoded: no crate reads a PEM. It is the one decoder of what a key is.
fn decode_pem(bytes: &[u8]) -> Option<Vec<u8>> {
    const BEGIN: &str = "-----BEGIN PRIVATE KEY-----";
    const END: &str = "-----END PRIVATE KEY-----";
    let text = std::str::from_utf8(bytes).ok()?;
    let mut body = String::new();
    let mut inside = false;
    let mut began = false;
    for raw in text.lines() {
        let line = raw.trim_end_matches(['\r', ' ']);
        if line == BEGIN {
            if began || inside {
                return None;
            }
            began = true;
            inside = true;
        } else if line == END {
            if !inside {
                return None;
            }
            inside = false;
        } else if inside {
            body.push_str(line);
        } else if !line.is_empty() {
            return None;
        }
    }
    if !began || inside {
        return None;
    }
    base64::engine::general_purpose::STANDARD.decode(body.as_bytes()).ok()
}

/// The key pair that `ring` reads from the PEM text with the P-256 signing
/// algorithm, or `None`. The one place that says what a key of Apple is;
/// `set_push_key` and `read_key` both call it.
fn read_pair(bytes: &[u8]) -> Option<EcdsaKeyPair> {
    let der = decode_pem(bytes)?;
    EcdsaKeyPair::from_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, &der, &SystemRandom::new()).ok()
}

/// True when `path` is there, and `Link` when it is a link. `file` is its
/// name in an error. A `NotFound` is not an error: the file is not there.
fn present(path: &Path, file: &'static str) -> Result<bool, KeyFileError> {
    match std::fs::symlink_metadata(path) {
        Ok(metadata) if metadata.file_type().is_symlink() => Err(KeyFileError::Link {
            path: path.display().to_string(),
        }),
        Ok(_) => Ok(true),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(false),
        Err(error) => Err(KeyFileError::Unreadable {
            file,
            cause: error.to_string(),
        }),
    }
}

/// The bytes and the mode of the regular file `path`, opened with no follow
/// of a link and with no wait on a pipe, or `Unreadable` with `file` and the
/// cause.
fn read_file(path: &Path, file: &'static str) -> Result<(Vec<u8>, u32), KeyFileError> {
    let unreadable = |cause: String| KeyFileError::Unreadable { file, cause };
    let flags = rustix::fs::OFlags::RDONLY | rustix::fs::OFlags::NOFOLLOW | rustix::fs::OFlags::NONBLOCK | rustix::fs::OFlags::CLOEXEC;
    let fd =
        rustix::fs::open(path, flags, rustix::fs::Mode::empty()).map_err(|error| unreadable(std::io::Error::from(error).to_string()))?;
    let mut opened = std::fs::File::from(fd);
    let metadata = opened.metadata().map_err(|error| unreadable(error.to_string()))?;
    if !metadata.is_file() {
        return Err(unreadable("not a regular file".to_string()));
    }
    let mut bytes = Vec::new();
    opened.read_to_end(&mut bytes).map_err(|error| unreadable(error.to_string()))?;
    Ok((bytes, metadata.mode()))
}

/// Makes the state folder with mode 0700 when it is missing. An existing
/// folder keeps its mode.
fn make_state(state: &Path) -> Result<(), EngineError> {
    std::fs::DirBuilder::new()
        .recursive(true)
        .mode(0o700)
        .create(state)
        .map_err(|error| EngineError::internal(&format!("cannot make {}", state.display()), error))
}

/// Removes `path`, and a missing one is fine.
fn remove_if_there(path: &Path) -> Result<(), EngineError> {
    match std::fs::remove_file(path) {
        Ok(()) => Ok(()),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(()),
        Err(error) => Err(EngineError::internal(&format!("cannot remove {}", path.display()), error)),
    }
}

/// Removes `path` (a missing one is fine) after a step that failed; a
/// removal that fails too is a `warn` line with the path and its cause.
fn remove_logged(path: &Path) {
    match std::fs::remove_file(path) {
        Err(error) if error.kind() != std::io::ErrorKind::NotFound => {
            tracing::warn!(path = %path.display(), %error, "cannot remove a file of the push key");
        }
        _ => {}
    }
}

/// Writes `bytes` to the new file `path`, created with mode 0600 before a
/// byte is written, and syncs it. The error never holds a byte of `bytes`.
fn write_new(path: &Path, bytes: &[u8]) -> std::io::Result<()> {
    let mut file = std::fs::OpenOptions::new().write(true).create_new(true).mode(0o600).open(path)?;
    file.write_all(bytes)?;
    file.sync_all()
}

/// Syncs the folder `state`, so that its renames and removals are on the
/// disk in their order. No folder: nothing to sync.
fn sync_folder(state: &Path) -> std::io::Result<()> {
    match std::fs::File::open(state) {
        Ok(folder) => rustix::fs::fsync(&folder).map_err(std::io::Error::from),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(()),
        Err(error) => Err(error),
    }
}

/// A new file of this process for `file` in `state`, with a name of its own
/// for each call: `<file>.<pid>-<n>.new`.
fn new_path(state: &Path, file: &str) -> PathBuf {
    static CALLS: AtomicU64 = AtomicU64::new(0);
    let call = CALLS.fetch_add(1, Ordering::Relaxed);
    state.join(format!("{file}.{}-{call}.new", std::process::id()))
}

/// True for the name of a new file of `write_pair`, of this or of an earlier
/// build (`<file>.new`, `<file>.<pid>-<n>.new`).
fn is_new_file(name: &OsStr) -> bool {
    let Some(name) = name.to_str() else {
        return false;
    };
    name.ends_with(".new")
        && [KEY_FILE, IDS_FILE]
            .iter()
            .any(|file| name.strip_prefix(file).is_some_and(|rest| rest.starts_with('.')))
}

/// Removes every new file of `write_pair` in `state`: a crash left it, and
/// it may hold a copy of the key. No folder: nothing to remove. Called with
/// the lock held, so no write of this process is under way.
fn remove_new_files(state: &Path) -> Result<(), EngineError> {
    let entries = match std::fs::read_dir(state) {
        Ok(entries) => entries,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(()),
        Err(error) => return Err(EngineError::internal(&format!("cannot list {}", state.display()), error)),
    };
    for entry in entries {
        let entry = entry.map_err(|error| EngineError::internal(&format!("cannot list {}", state.display()), error))?;
        if is_new_file(&entry.file_name()) {
            remove_if_there(&entry.path())?;
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use ring::signature::EcdsaKeyPair;

    const KEY_ID: &str = "ABCDE12345";
    const TEAM_ID: &str = "TEAM123456";

    fn pem(der: &[u8]) -> String {
        let text = base64::engine::general_purpose::STANDARD.encode(der);
        let lines: Vec<&str> = text
            .as_bytes()
            .chunks(64)
            .map(|line| std::str::from_utf8(line).expect("base64"))
            .collect();
        format!("-----BEGIN PRIVATE KEY-----\n{}\n-----END PRIVATE KEY-----\n", lines.join("\n"))
    }

    fn p256_pem() -> String {
        let der = EcdsaKeyPair::generate_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, &SystemRandom::new()).expect("a P-256 key");
        pem(der.as_ref())
    }

    fn local() -> Caller {
        Caller {
            device_id: "00000000-0000-4000-8000-00000000c11d".into(),
            local: true,
            connection: 1,
        }
    }

    fn set(key_pem: &str, key_id: &str, team_id: &str) -> pb::SetPushKey {
        pb::SetPushKey {
            key_pem: key_pem.into(),
            key_id: key_id.into(),
            team_id: team_id.into(),
        }
    }

    /// 7.5: exactly 10 characters of `A-Z 0-9`, one past and one short each
    /// refused.
    #[test]
    fn e717_an_id_is_ten_characters_of_a_z_0_9() {
        assert!(is_key_id("ABCDE12345"));
        assert!(is_key_id("0000000000"));
        assert!(is_key_id("ZZZZZ99999"));
        for bad in ["ABCDE1234", "ABCDE123456", "abcde12345", "ABCDE-1234", "TEAM 23456", ""] {
            assert!(!is_key_id(bad), "{bad} is not 10 characters of A-Z 0-9");
        }
    }

    /// 7.5: the one decoder reads the armored PEM and refuses anything else.
    #[test]
    fn e717_the_decoder_refuses_what_is_not_the_pem_form() {
        let key = p256_pem();
        assert!(read_pair(key.as_bytes()).is_some(), "the armored P-256 key");
        let body_only = key.lines().filter(|line| !line.starts_with("-----")).collect::<Vec<_>>().join("\n");
        assert!(read_pair(body_only.as_bytes()).is_none(), "no armor");
        assert!(read_pair(b"not a key").is_none(), "text");
        assert!(
            read_pair(key.replacen("PRIVATE KEY", "PUBLIC KEY", 2).as_bytes()).is_none(),
            "another armor"
        );
        let broken = key.replacen("\nMIG", "\nXIG", 1);
        assert!(read_pair(broken.as_bytes()).is_none(), "a broken SEQUENCE");
        assert!(read_pair(format!("junk\n{key}").as_bytes()).is_none(), "text before the armor");
    }

    /// 7.5: no folder and no file are no key, not an error.
    #[test]
    fn e717_no_folder_and_no_file_are_no_key() {
        let dir = tempfile::tempdir().expect("temp dir");
        let state = dir.path().join("state");
        assert!(read_key(&state).expect("no folder").is_none());
        std::fs::create_dir_all(&state).expect("the folder");
        assert!(read_key(&state).expect("no file").is_none());
    }

    /// 7.5: an empty key with no folder succeeds: there is nothing to remove.
    #[test]
    fn e717_an_empty_key_with_no_folder_succeeds() {
        let dir = tempfile::tempdir().expect("temp dir");
        let paths = Paths::new(dir.path());
        set_push_key(&paths, &local(), &set("", "", "")).expect("nothing to remove");
        assert!(!paths.state().exists());
    }

    /// 7.5, 13: a bad ID names its field, and the key is never in the error.
    #[test]
    fn e717_a_bad_id_names_its_field_without_the_key() {
        let dir = tempfile::tempdir().expect("temp dir");
        let paths = Paths::new(dir.path());
        let key = p256_pem();
        let error = set_push_key(&paths, &local(), &set(&key, "bad id", TEAM_ID)).expect_err("a bad key ID");
        assert_eq!(error.code, pb::ErrorCode::InvalidArgument);
        assert!(error.message.contains("key_id"), "{}", error.message);
        let key = p256_pem();
        let error = set_push_key(&paths, &local(), &set(&key, KEY_ID, "bad id")).expect_err("a bad team ID");
        assert_eq!(error.code, pb::ErrorCode::InvalidArgument);
        assert!(error.message.contains("team_id"), "{}", error.message);
        assert!(!paths.state().exists(), "a refused call changes no file");
    }

    /// 7.5, rule 6: a write that cannot be made is `INTERNAL` with its cause
    /// and never a byte of the key.
    #[test]
    fn e717_a_write_that_cannot_be_made_is_internal_without_the_key() {
        let dir = tempfile::tempdir().expect("temp dir");
        let paths = Paths::new(dir.path());
        // `state` is a file: the folder cannot be made.
        std::fs::write(paths.state(), b"not a folder").expect("a file where the folder goes");
        let key = p256_pem();
        let error = set_push_key(&paths, &local(), &set(&key, KEY_ID, TEAM_ID)).expect_err("a write that fails");
        assert_eq!(error.code, pb::ErrorCode::Internal);
        for line in key.lines().filter(|line| line.len() > 8 && !line.starts_with("-----")) {
            assert!(!error.message.contains(line), "the key is in the error: {}", error.message);
        }
    }

    /// No line of the key in `text`.
    fn holds_no_key(text: &str, key: &str) {
        for line in key.lines().filter(|line| line.len() > 8 && !line.starts_with("-----")) {
            assert!(!text.contains(line), "the key is in: {text}");
        }
    }

    /// A P-256 key: its PEM text and its public key.
    fn p256_pair() -> (String, Vec<u8>) {
        use ring::signature::KeyPair;
        let rng = SystemRandom::new();
        let der = EcdsaKeyPair::generate_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, &rng).expect("a P-256 key");
        let pair = EcdsaKeyPair::from_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, der.as_ref(), &rng).expect("reads");
        (pem(der.as_ref()), pair.public_key().as_ref().to_vec())
    }

    /// The names in the state folder, sorted.
    fn state_files(paths: &Paths) -> Vec<String> {
        let mut names: Vec<String> = match std::fs::read_dir(paths.state()) {
            Ok(entries) => entries
                .map(|entry| entry.expect("an entry").file_name().to_string_lossy().into_owned())
                .collect(),
            Err(_) => Vec::new(),
        };
        names.sort();
        names
    }

    fn chmod(path: &Path, mode: u32) {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(path, std::fs::Permissions::from_mode(mode)).expect("chmod");
    }

    /// What `read_key` gives is push off, an error, or a key that signs as
    /// the key of its key ID in `known`: never a key beside the IDs of
    /// another. Returns the key ID of a key.
    fn never_mixed(state: &Path, known: &[(String, Vec<u8>)]) -> Option<String> {
        match read_key(state) {
            Ok(None) | Err(KeyFileError::Missing { .. }) => None,
            Ok(Some(key)) => {
                let (_, public) = known
                    .iter()
                    .find(|(id, _)| id == key.key_id())
                    .unwrap_or_else(|| panic!("an unknown key ID {}", key.key_id()));
                let signature = key.sign(b"header.claims").expect("a signature");
                ring::signature::UnparsedPublicKey::new(&ring::signature::ECDSA_P256_SHA256_FIXED, public)
                    .verify(b"header.claims", &signature)
                    .unwrap_or_else(|_| panic!("the key in the file is not the key of {}", key.key_id()));
                Some(key.key_id().to_string())
            }
            Err(error) => panic!("an error that is not of a crash: {error}"),
        }
    }

    /// The new files of `write_pair` in the state folder.
    fn new_files(paths: &Paths) -> Vec<String> {
        state_files(paths)
            .into_iter()
            .filter(|name| is_new_file(OsStr::new(name)))
            .collect()
    }

    const STEPS: [Step; 5] = [Step::WriteKey, Step::WriteIds, Step::RemoveOldIds, Step::PlaceKey, Step::PlaceIds];

    /// 7.5, the armor: one `BEGIN PRIVATE KEY` line, then one `END PRIVATE
    /// KEY` line, around a body that `ring` reads; any other label, a missing
    /// END or a second BEGIN is no key.
    #[test]
    fn e717_the_decoder_pins_the_armor() {
        let key = p256_pem();
        let cases = [
            ("no END line", key.replace("-----END PRIVATE KEY-----\n", "")),
            ("an EC PRIVATE KEY label", key.replace("PRIVATE KEY", "EC PRIVATE KEY")),
            ("BEGIN EC alone", key.replacen("BEGIN PRIVATE KEY", "BEGIN EC PRIVATE KEY", 1)),
            ("END PUBLIC KEY", key.replace("END PRIVATE KEY", "END PUBLIC KEY")),
            ("BEGIN PUBLIC KEY", key.replace("BEGIN PRIVATE KEY", "BEGIN PUBLIC KEY")),
            (
                "two BEGIN lines",
                key.replacen(
                    "-----BEGIN PRIVATE KEY-----\n",
                    "-----BEGIN PRIVATE KEY-----\n-----BEGIN PRIVATE KEY-----\n",
                    1,
                ),
            ),
            ("a second key after", format!("{key}{key}")),
            ("END before BEGIN", format!("-----END PRIVATE KEY-----\n{key}")),
        ];
        for (what, text) in cases {
            assert!(read_pair(text.as_bytes()).is_none(), "{what}");
        }
        assert!(read_pair(key.replace('\n', "\r\n").as_bytes()).is_some(), "CRLF line ends");
        assert!(read_pair(format!("{key}\n\n").as_bytes()).is_some(), "blank lines after");
    }

    /// Finding 4: each call has new files of its own names, and the names
    /// that the clean-up removes are those and the `.new` of round 1 only.
    #[test]
    fn e717_new_files_have_names_of_their_own() {
        let state = Path::new("/state");
        let first = new_path(state, KEY_FILE);
        let second = new_path(state, KEY_FILE);
        assert_ne!(first, second);
        assert_eq!(first.parent(), Some(state));
        for path in [&first, &second, &new_path(state, IDS_FILE)] {
            assert!(is_new_file(path.file_name().expect("a name")), "{}", path.display());
        }
        assert!(is_new_file(OsStr::new("apns_key.p8.new")));
        assert!(is_new_file(OsStr::new("apns.json.new")));
        for name in [
            KEY_FILE,
            IDS_FILE,
            "devices.json",
            "apns_key.p8new",
            "xapns.json.new",
            "apns.json.tmp",
            "host_key.p8.new",
        ] {
            assert!(!is_new_file(OsStr::new(name)), "{name}");
        }
    }

    /// Finding 1: a crash at any step of a write (no clean-up runs) leaves
    /// the old pair, one file alone, or the new pair, never a key beside the
    /// IDs of another; and the next read (the start of the engine) removes
    /// the copies that the crash left (finding 2).
    #[test]
    fn e717_a_crash_at_any_step_leaves_no_mixed_pair() {
        let (old_key, old_public) = p256_pair();
        let (new_key, new_public) = p256_pair();
        let known = [("AAAAA11111".to_string(), old_public), ("BBBBB22222".to_string(), new_public)];
        for step in STEPS {
            let dir = tempfile::tempdir().expect("temp dir");
            let paths = Paths::new(dir.path());
            set_push_key(&paths, &local(), &set(&old_key, "AAAAA11111", TEAM_ID)).expect("the old pair");
            let crash = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                set_with(&paths, &local(), &set(&new_key, "BBBBB22222", TEAM_ID), &|at| {
                    if at == step {
                        panic!("a crash before {at:?}");
                    }
                    Ok(())
                })
            }));
            assert!(crash.is_err(), "{step:?}: the crash happened");
            let got = never_mixed(&paths.state(), &known);
            if matches!(step, Step::WriteKey | Step::WriteIds | Step::RemoveOldIds) {
                assert_eq!(got.as_deref(), Some("AAAAA11111"), "{step:?}: the old pair is untouched");
            }
            assert!(new_files(&paths).is_empty(), "{step:?}: the read removed {:?}", new_files(&paths));
        }
    }

    /// Finding 1: a step that fails answers `INTERNAL` with no byte of the
    /// key, leaves no new file, and leaves the old pair (when nothing was
    /// touched yet) or neither file, never a mix.
    #[test]
    fn e717_a_step_that_fails_leaves_no_mixed_pair_and_no_copy() {
        let (old_key, old_public) = p256_pair();
        let (new_key, new_public) = p256_pair();
        let known = [("AAAAA11111".to_string(), old_public), ("BBBBB22222".to_string(), new_public)];
        for step in STEPS {
            let dir = tempfile::tempdir().expect("temp dir");
            let paths = Paths::new(dir.path());
            set_push_key(&paths, &local(), &set(&old_key, "AAAAA11111", TEAM_ID)).expect("the old pair");
            let error = set_with(&paths, &local(), &set(&new_key, "BBBBB22222", TEAM_ID), &|at| {
                if at == step {
                    return Err(std::io::Error::other("a step that fails"));
                }
                Ok(())
            })
            .expect_err("the step fails");
            assert_eq!(error.code, pb::ErrorCode::Internal, "{step:?}");
            assert!(
                error.message.contains("a step that fails"),
                "{step:?}: the cause: {}",
                error.message
            );
            holds_no_key(&error.message, &new_key);
            assert!(new_files(&paths).is_empty(), "{step:?}: a copy is left: {:?}", new_files(&paths));
            let got = never_mixed(&paths.state(), &known);
            match step {
                Step::WriteKey | Step::WriteIds => assert_eq!(got.as_deref(), Some("AAAAA11111"), "{step:?}"),
                _ => assert_eq!(state_files(&paths), Vec::<String>::new(), "{step:?}: both gone, push is off"),
            }
        }
    }

    /// Finding 3: a rename that the system refuses (a folder in the place of
    /// the key file) is `INTERNAL` with no byte of the key, and no new file
    /// is left.
    #[test]
    fn e717_a_rename_that_fails_leaves_no_copy() {
        let dir = tempfile::tempdir().expect("temp dir");
        let paths = Paths::new(dir.path());
        std::fs::create_dir_all(paths.state().join(KEY_FILE).join("inside")).expect("a folder in the place of the key");
        let key = p256_pem();
        let error = set_push_key(&paths, &local(), &set(&key, KEY_ID, TEAM_ID)).expect_err("the rename fails");
        assert_eq!(error.code, pb::ErrorCode::Internal);
        holds_no_key(&error.message, &key);
        assert_eq!(state_files(&paths), [KEY_FILE], "no new file and no IDs are left");
        assert!(!matches!(read_key(&paths.state()), Ok(Some(_))));
    }

    /// Finding 3: `push off` that cannot remove the files says so, and the
    /// files are still there.
    #[test]
    fn e717_push_off_that_cannot_remove_is_internal() {
        let dir = tempfile::tempdir().expect("temp dir");
        let paths = Paths::new(dir.path());
        set_push_key(&paths, &local(), &set(&p256_pem(), KEY_ID, TEAM_ID)).expect("written");
        chmod(&paths.state(), 0o500);
        let result = set_push_key(&paths, &local(), &set("", "", ""));
        chmod(&paths.state(), 0o700);
        let error = result.expect_err("the folder cannot be changed");
        assert_eq!(error.code, pb::ErrorCode::Internal);
        assert_eq!(state_files(&paths), [IDS_FILE, KEY_FILE]);
    }

    /// Finding 2: the new files that a crash left (a copy of the key) go at
    /// the next `set_push_key`, at `push off`, and at the next read (the
    /// start of the engine); another file of the folder stays.
    #[test]
    fn e717_new_files_that_a_crash_left_are_removed() {
        let dir = tempfile::tempdir().expect("temp dir");
        let paths = Paths::new(dir.path());
        let key = p256_pem();
        let plant = || {
            std::fs::create_dir_all(paths.state()).expect("the folder");
            for name in ["apns_key.p8.new", "apns.json.new", "apns_key.p8.1-2.new", "apns.json.1-2.new"] {
                std::fs::write(paths.state().join(name), &key).expect("a new file");
            }
            std::fs::write(paths.state().join("devices.json"), b"{}").expect("another file");
        };
        plant();
        set_push_key(&paths, &local(), &set(&key, KEY_ID, TEAM_ID)).expect("a key");
        assert_eq!(state_files(&paths), [IDS_FILE, KEY_FILE, "devices.json"], "at set_push_key");
        plant();
        set_push_key(&paths, &local(), &set("", "", "")).expect("push off");
        assert_eq!(state_files(&paths), ["devices.json"], "at push off");
        plant();
        assert!(read_key(&paths.state()).expect("no key").is_none());
        assert_eq!(state_files(&paths), ["devices.json"], "at the start of the engine");
    }

    /// Finding 3: a state folder that cannot be looked into is an error, not
    /// push off.
    #[test]
    fn e717_a_folder_that_cannot_be_read_is_not_push_off() {
        let dir = tempfile::tempdir().expect("temp dir");
        let paths = Paths::new(dir.path());
        set_push_key(&paths, &local(), &set(&p256_pem(), KEY_ID, TEAM_ID)).expect("written");
        chmod(&paths.state(), 0o000);
        let read = read_key(&paths.state());
        chmod(&paths.state(), 0o700);
        assert!(matches!(read, Err(KeyFileError::Unreadable { file: KEY_FILE, .. })), "{read:?}");
    }

    /// Finding 5: no key through a link, at either file or at the folder.
    #[test]
    fn e717_a_link_gives_no_key() {
        let dir = tempfile::tempdir().expect("temp dir");
        let paths = Paths::new(dir.path());
        let key = p256_pem();
        set_push_key(&paths, &local(), &set(&key, KEY_ID, TEAM_ID)).expect("written");
        let elsewhere = dir.path().join("elsewhere");
        std::fs::create_dir(&elsewhere).expect("a folder");
        for file in [KEY_FILE, IDS_FILE] {
            let target = elsewhere.join(file);
            std::fs::rename(paths.state().join(file), &target).expect("moved");
            std::os::unix::fs::symlink(&target, paths.state().join(file)).expect("a link");
            let read = read_key(&paths.state());
            let path = paths.state().join(file).display().to_string();
            assert_eq!(read.as_ref().err(), Some(&KeyFileError::Link { path }), "{file}");
            std::fs::remove_file(paths.state().join(file)).expect("the link goes");
            std::fs::rename(&target, paths.state().join(file)).expect("back");
        }
        assert!(read_key(&paths.state()).expect("the files").is_some());
        // The folder itself a link to a good folder.
        let linked = dir.path().join("linked");
        std::os::unix::fs::symlink(paths.state(), &linked).expect("a link to the folder");
        let read = read_key(&linked);
        assert_eq!(
            read.as_ref().err(),
            Some(&KeyFileError::Link {
                path: linked.display().to_string()
            })
        );
    }

    /// Finding 5: no key from a file that the group or others can read or
    /// write, or from a folder that they can write; the error names the path
    /// and the mode, and holds no byte of the key.
    #[test]
    fn e717_a_file_that_others_can_reach_gives_no_key() {
        let dir = tempfile::tempdir().expect("temp dir");
        let paths = Paths::new(dir.path());
        let key = p256_pem();
        set_push_key(&paths, &local(), &set(&key, KEY_ID, TEAM_ID)).expect("written");
        let state = paths.state();
        for (file, mode) in [
            (KEY_FILE, 0o644),
            (KEY_FILE, 0o640),
            (KEY_FILE, 0o604),
            (KEY_FILE, 0o602),
            (IDS_FILE, 0o660),
            (IDS_FILE, 0o606),
        ] {
            let path = state.join(file);
            chmod(&path, mode);
            let error = read_key(&state).expect_err("refused");
            chmod(&path, 0o600);
            assert_eq!(
                error,
                KeyFileError::Exposed {
                    path: path.display().to_string(),
                    mode
                }
            );
            let text = error.to_string();
            assert!(
                text.contains(&path.display().to_string()) && text.contains(&format!("{mode:04o}")),
                "{text}"
            );
            holds_no_key(&text, &key);
        }
        for mode in [0o777, 0o720, 0o702] {
            chmod(&state, mode);
            let error = read_key(&state).expect_err("refused");
            chmod(&state, 0o700);
            assert_eq!(
                error,
                KeyFileError::Exposed {
                    path: state.display().to_string(),
                    mode
                }
            );
        }
        for mode in [0o400, 0o600] {
            chmod(&state.join(KEY_FILE), mode);
            assert!(read_key(&state).expect("a private file").is_some(), "{mode:o}");
        }
        chmod(&state, 0o755);
        assert!(read_key(&state).expect("others may look into the folder").is_some());
    }

    /// Finding 4: sets from many threads at once, and reads among them,
    /// never give a key beside the IDs of another.
    #[test]
    fn e717_sets_at_once_never_mix() {
        let dir = tempfile::tempdir().expect("temp dir");
        let paths = Paths::new(dir.path());
        let keys: Vec<(String, String, Vec<u8>)> = (0..6)
            .map(|n| {
                let (key, public) = p256_pair();
                (format!("KEYID0000{n}"), key, public)
            })
            .collect();
        let known: Vec<(String, Vec<u8>)> = keys.iter().map(|(id, _, public)| (id.clone(), public.clone())).collect();
        let (first_id, first_key, _) = &keys[0];
        set_push_key(&paths, &local(), &set(first_key, first_id, TEAM_ID)).expect("a first pair");
        let writing = std::sync::atomic::AtomicBool::new(true);
        std::thread::scope(|scope| {
            let (paths, known, writing) = (&paths, &known, &writing);
            let writers: Vec<_> = keys
                .iter()
                .map(|(id, key, _)| {
                    scope.spawn(move || {
                        for _ in 0..15 {
                            set_push_key(paths, &local(), &set(key, id, TEAM_ID)).expect("a set");
                        }
                    })
                })
                .collect();
            let reader = scope.spawn(move || {
                // The lock keeps a read out of a write: each read, for as
                // long as the writes go on, sees a whole pair.
                while writing.load(Ordering::Relaxed) {
                    assert!(never_mixed(&paths.state(), known).is_some(), "a read saw half of a write");
                }
            });
            let written: Vec<_> = writers.into_iter().map(|writer| writer.join()).collect();
            writing.store(false, Ordering::Relaxed);
            reader.join().expect("the reader");
            assert!(written.iter().all(Result::is_ok), "a writer failed");
        });
        assert!(never_mixed(&paths.state(), &known).is_some());
        assert!(new_files(&paths).is_empty());
    }
}
