//! Card E1803. The Vault (CONTRACTS-18.md section 2): every key Bastion
//! needs, kept on the host, never sent back.
//!
//! X's Client ID and the keys of the owner's live in `state/vault.json`
//! (`Paths::vault_file`), mode 0600, written as the voice file is
//! (`voice::write_state_file`):
//! `{"keys":[{"key_id":…,"name":…,"value":…,"set_ms":…}]}`. The ElevenLabs
//! row is a view on `state/voice.json` (`voice::vault_view`), so `voice.rs`
//! keeps reading its own file.
//!
//! A value is a `Secret` in memory: never logged, never in an error, never
//! in an answer, which holds its masked text only.

mod original;
mod pools;
pub(crate) use pools::provider::save_provider;

pub(crate) use pools::{
    check_locked_primary, guard_primary, has_voice_backups, key_refused, keys_for_voice_file, legacy_speech_keys, matches_value,
    ordered_keys, ordered_keys_locked, retire_labels,
};

use std::path::{Path, PathBuf};
use std::sync::{Mutex, MutexGuard};

use bastion_core::limits::{VAULT_KEYS_MAX, VAULT_MASK_MIN_CHARS, VAULT_NAME_MAX_BYTES, VAULT_VALUE_MAX_BYTES};
use bastion_core::{EngineError, Paths, Secret};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use serde::{Deserialize, Deserializer, Serialize, Serializer};

use crate::engine::{Engine, now_ms};
use crate::voice;

/// The built-in rows (2.1), each with its name and its use.
const X: &str = "x_client_id";
const X_NAME: &str = "X";
const ELEVENLABS: &str = "elevenlabs";
const ELEVENLABS_NAME: &str = "ElevenLabs";

/// The `INVALID_ARGUMENT`, `ALREADY_EXISTS`, `LIMIT_EXCEEDED` and
/// `NOT_FOUND` texts of 2.2.
const EMPTY: &str = "This key is empty.";
const TOO_LONG: &str = "This key is too long.";
const BAD_CHARACTER: &str = "This key has a character that cannot be in a key.";
const NO_NAME: &str = "Give the key a name.";
const NAME_TOO_LONG: &str = "This name is too long.";
const NAME_TAKEN: &str = "A key with this name is in the Vault.";
const FULL: &str = "The Vault is full.";
const NOT_IN_VAULT: &str = "This key is not in the Vault.";

/// What hides a value in its masked text.
const DOTS: &str = "••••";

/// One look at `vault.json` at a time in this process, so that a read, its
/// change and its write are one step.
static ONE: Mutex<()> = Mutex::new(());

/// The form of `vault.json`.
#[derive(Default, Serialize, Deserialize)]
struct VaultFile {
    keys: Vec<StoredKey>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pools: Vec<pools::Pool>,
}

/// One key of `vault.json`: X's Client ID, or a key of the owner's.
#[derive(Clone, Serialize, Deserialize, PartialEq)]
struct StoredKey {
    key_id: String,
    name: String,
    #[serde(serialize_with = "expose", deserialize_with = "secret")]
    value: Secret,
    set_ms: i64,
}

impl Engine {
    /// `list_vault` (2.2).
    pub(crate) async fn list_vault(&self) -> Result<pb::Vault, EngineError> {
        let paths = self.paths().clone();
        blocking("list_vault", move || listed(&paths)).await
    }

    /// `set_vault_key` (2.2). Approver only: the guard checked it. A Client
    /// ID of X other than the stored one signs X out.
    pub(crate) async fn set_vault_key(&self, set: pb::SetVaultKey) -> Result<pb::Vault, EngineError> {
        let paths = self.paths().clone();
        let (vault, signs_out) = blocking("set_vault_key", move || set_key(&paths, &set)).await?;
        if signs_out {
            self.sign_out_for_vault().await;
        }
        Ok(vault)
    }

    /// `remove_vault_key` (2.2). Approver only: the guard checked it. The
    /// Client ID of X removed signs X out.
    pub(crate) async fn remove_vault_key(&self, remove: pb::RemoveVaultKey) -> Result<pb::Vault, EngineError> {
        let paths = self.paths().clone();
        let (vault, signs_out) = blocking("remove_vault_key", move || remove_key(&paths, &remove.key_id)).await?;
        if signs_out {
            self.sign_out_for_vault().await;
        }
        Ok(vault)
    }

    /// The value of one key of `vault.json`, for the other modules of the
    /// engine (E1801 reads `x_client_id`). None when not set or when the
    /// file cannot be read.
    // ponytail: unused until E1801 calls it.
    #[allow(dead_code)]
    pub(crate) fn vault_value(&self, key_id: &str) -> Option<Secret> {
        value_of(self.paths(), key_id)
    }

    /// The value of the owner's key named `name`, case folded: the voice
    /// agent of part 23 reads "Azure Speech" (CONTRACTS-23.md 1.2). None when
    /// there is no such key or the file cannot be read.
    pub(crate) fn vault_value_named(&self, name: &str) -> Option<Secret> {
        let _one = lock();
        let vault = read(self.paths()).ok()?;
        let folded = name.to_lowercase();
        vault
            .keys
            .into_iter()
            .find(|key| is_owners(key) && key.name.to_lowercase() == folded)
            .map(|key| key.value)
    }
}

/// `work` off the async threads.
async fn blocking<T: Send + 'static>(what: &str, work: impl FnOnce() -> Result<T, EngineError> + Send + 'static) -> Result<T, EngineError> {
    tokio::task::spawn_blocking(work)
        .await
        .map_err(|error| EngineError::internal(what, error))?
}

pub(crate) fn lock() -> MutexGuard<'static, ()> {
    // A panic of another call holds no state to fear: each call reads the file again.
    ONE.lock().unwrap_or_else(std::sync::PoisonError::into_inner)
}

/// `vault_value`: the stored value of `key_id`.
fn value_of(paths: &Paths, key_id: &str) -> Option<Secret> {
    let _one = lock();
    let vault = read(paths).ok()?;
    vault.keys.into_iter().find(|key| key.key_id == key_id).map(|key| key.value)
}

fn checked_value(set: &pb::SetVaultKey) -> Result<&str, EngineError> {
    let value = set.value.trim();
    if value.is_empty() {
        return Err(EngineError::invalid(EMPTY));
    }
    if value.len() > VAULT_VALUE_MAX_BYTES {
        return Err(EngineError::invalid(TOO_LONG));
    }
    // ElevenLabs sends this value in a header (CONTRACTS-10.md section 4).
    if value.chars().any(char::is_control) || (set.key_id == ELEVENLABS && !voice::is_token(value)) {
        return Err(EngineError::invalid(BAD_CHARACTER));
    }
    Ok(value)
}

/// `set_vault_key` (2.2): the Vault after the change, and true when X is to
/// be signed out.
fn set_key(paths: &Paths, set: &pb::SetVaultKey) -> Result<(pb::Vault, bool), EngineError> {
    let value = checked_value(set)?;
    // The ElevenLabs row never waits on `vault.json`, which does not hold it.
    if set.key_id == ELEVENLABS {
        {
            let _guard = guard_primary(paths, ELEVENLABS, "", value)?;
            voice::set_key_from_vault(paths, Some(value))?;
        }
        return Ok((listed(paths)?, false));
    }
    let _one = lock();
    let mut vault = read(paths)?;
    let current = pools::Primaries::read(paths, &mut vault);
    vault.check_input(&current, if set.key_id == X { "" } else { set.name.trim() }, value)?;
    let mut signs_out = false;
    match set.key_id.as_str() {
        X => {
            signs_out = !vault.keys.iter().any(|key| key.key_id == X && key.value.expose() == value);
            vault.keys.retain(|key| key.key_id != X);
            vault.keys.push(stored(X, X_NAME, value));
        }
        "" => {
            let name = checked_name(&vault, &set.name, "")?;
            if pools::stored_count(&vault) >= VAULT_KEYS_MAX {
                return Err(EngineError::new(ErrorCode::LimitExceeded, FULL));
            }
            vault.keys.push(stored(&new_id(), name, value));
        }
        key_id => {
            let Some(index) = vault.keys.iter().position(|key| key.key_id == key_id) else {
                return Err(EngineError::not_found(NOT_IN_VAULT));
            };
            pools::edit_pool(&vault, key_id, "")?;
            let name = match set.name.trim() {
                "" => vault.keys[index].name.clone(),
                _ => checked_name(&vault, &set.name, key_id)?.to_string(),
            };
            pools::check_owner_primary(&vault, key_id, &name, value)?;
            replace_key(&mut vault.keys[index], &name, value)?;
        }
    }
    write(paths, &vault)?;
    Ok((answer(paths, &mut vault)?, signs_out))
}

/// `remove_vault_key` (2.2): the Vault after the change, and true when X is
/// to be signed out.
fn remove_key(paths: &Paths, key_id: &str) -> Result<(pb::Vault, bool), EngineError> {
    // Voice goes off first: a `vault.json` that cannot be read never keeps it on.
    if key_id == ELEVENLABS {
        {
            let _guard = lock();
            voice::set_key_from_vault(paths, None)?;
        }
        return Ok((listed(paths)?, false));
    }
    let _one = lock();
    let mut vault = read(paths)?;
    pools::Primaries::read(paths, &mut vault);
    let Some(index) = vault.keys.iter().position(|key| key.key_id == key_id) else {
        // A built-in row that is not set: nothing changes.
        if key_id == X {
            return Ok((answer(paths, &mut vault)?, false));
        }
        return Err(EngineError::not_found(NOT_IN_VAULT));
    };
    if key_id != X {
        pools::edit_pool(&vault, key_id, "")?;
    }
    // A caller of the original single-key command cannot confirm unseen alternatives.
    if pools::has_backups(&vault, key_id) {
        return Err(EngineError::new(
            ErrorCode::FailedPrecondition,
            "This key has alternatives. Refresh the Vault in an updated Mac app and confirm the entire list.",
        ));
    }
    vault.keys.remove(index);
    vault.pools.retain(|pool| pool.provider_id != key_id);
    write(paths, &vault)?;
    Ok((answer(paths, &mut vault)?, key_id == X))
}

/// The name of a key of the owner's, trimmed: 1 to `VAULT_NAME_MAX_BYTES`
/// bytes, and not the name of another row of the Vault (the built-in ones
/// too), case folded. `key_id`: the key it names, empty for a new one.
fn checked_name<'a>(vault: &VaultFile, name: &'a str, key_id: &str) -> Result<&'a str, EngineError> {
    let name = name.trim();
    if name.is_empty() {
        return Err(EngineError::invalid(NO_NAME));
    }
    if name.len() > VAULT_NAME_MAX_BYTES {
        return Err(EngineError::invalid(NAME_TOO_LONG));
    }
    let folded = name.to_lowercase();
    let others = vault.keys.iter().filter(|key| key.key_id != key_id).map(|key| key.name.as_str());
    if [X_NAME, ELEVENLABS_NAME]
        .into_iter()
        .chain(others)
        .any(|other| other.to_lowercase() == folded)
    {
        return Err(EngineError::new(ErrorCode::AlreadyExists, NAME_TAKEN));
    }
    Ok(name)
}

/// A key set now.
fn stored(key_id: &str, name: &str, value: &str) -> StoredKey {
    StoredKey {
        key_id: key_id.to_string(),
        name: name.to_string(),
        value: Secret::new(value.to_string()),
        set_ms: now_ms() as i64,
    }
}

// Two distinct values can have the same mask. A replacement must invalidate
// the old confirmation even if the clock stood still or moved backwards.
pub(crate) fn key_set_ms(now: i64, previous: Option<i64>) -> Result<i64, EngineError> {
    let Some(previous) = previous else { return Ok(now) };
    let next = previous
        .checked_add(1)
        .ok_or_else(|| EngineError::invalid("Invalid key timestamp."))?;
    Ok(now.max(next))
}

fn replace_key(key: &mut StoredKey, name: &str, value: &str) -> Result<(), EngineError> {
    let mut next = stored(&key.key_id, name, value);
    next.set_ms = key_set_ms(next.set_ms, Some(key.set_ms))?;
    *key = next;
    Ok(())
}

/// True for a key of the owner's, not a built-in row.
fn is_owners(key: &StoredKey) -> bool {
    key.key_id != X && key.key_id != ELEVENLABS
}

/// `list_vault`: the Vault as it is on the disk.
fn listed(paths: &Paths) -> Result<pb::Vault, EngineError> {
    let _one = lock();
    answer(paths, &mut read(paths)?)
}

/// The Vault as every command answers it (2.2): the built-in rows first,
/// set or not (X, then ElevenLabs), then the keys of the owner's in the
/// order they were added.
fn answer(paths: &Paths, vault: &mut VaultFile) -> Result<pb::Vault, EngineError> {
    let current = pools::Primaries::read(paths, vault);
    let x = vault.keys.iter().find(|key| key.key_id == X).map(|key| (&key.value, key.set_ms));
    let voice = current.original(ELEVENLABS, "").map(|key| (&key.value, key.set_ms));
    let mut keys = vec![
        row(X, X_NAME, "Bookmarks from X", x, true),
        row(ELEVENLABS, ELEVENLABS_NAME, "Talk, the voice agent", voice, true),
    ];
    keys.extend(
        vault
            .keys
            .iter()
            .filter(|key| is_owners(key))
            .map(|key| row(&key.key_id, &key.name, "Added by you", Some((&key.value, key.set_ms)), false)),
    );
    let (pools, inactive_pools) = current.listed(vault);
    Ok(pb::Vault {
        keys,
        pools,
        inactive_pools,
        checked_provider_edits: true,
        checked_order: true,
        checked_original_edits: true,
    })
}

fn row(key_id: &str, name: &str, use_: &str, value: Option<(&Secret, i64)>, builtin: bool) -> pb::VaultKey {
    pb::VaultKey {
        key_id: key_id.to_string(),
        name: name.to_string(),
        r#use: use_.to_string(),
        masked: value.map(|(value, _)| masked(value)).unwrap_or_default(),
        set_ms: value.map_or(0, |(_, set_ms)| set_ms),
        builtin,
    }
}

/// The masked text of a value (2.2): `DOTS` alone when it has fewer than
/// 16 characters, else its first 4 characters, `DOTS`, and its last 4.
/// `masked` of a text, for the keys of part 23 (CONTRACTS-23.md 1.2).
pub(crate) fn masked_text(value: &str) -> String {
    masked(&Secret::new(value.to_string()))
}

fn masked(value: &Secret) -> String {
    let chars: Vec<char> = value.expose().chars().collect();
    match chars.len() {
        0 => String::new(),
        1..VAULT_MASK_MIN_CHARS => DOTS.to_string(),
        n => format!(
            "{}{DOTS}{}",
            chars[..4].iter().collect::<String>(),
            chars[n - 4..].iter().collect::<String>()
        ),
    }
}

/// A broken Vault must not pass a check for the absence of saved alternatives.
fn parsed(paths: &Paths) -> Result<Option<VaultFile>, EngineError> {
    let file = paths.vault_file();
    let bytes = match std::fs::read(&file) {
        Ok(bytes) => bytes,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(Some(VaultFile::default())),
        Err(error) => return Err(EngineError::internal(&format!("cannot read {}", file.display()), error)),
    };
    // The error of serde may quote what it read: it is dropped.
    Ok(serde_json::from_slice(&bytes).ok())
}

/// Move an unreadable format aside without printing its contents (2.1).
fn read(paths: &Paths) -> Result<VaultFile, EngineError> {
    if let Some(vault) = parsed(paths)? {
        return Ok(vault);
    }
    let file = paths.vault_file();
    let aside = aside_path(&paths.state(), now_ms());
    std::fs::rename(&file, &aside).map_err(|error| EngineError::internal(&format!("cannot move {} aside", file.display()), error))?;
    tracing::error!(
        file = %file.display(),
        aside = %aside.display(),
        "the Vault file does not parse: it is moved aside and the Vault starts empty"
    );
    Ok(VaultFile::default())
}

/// Where a broken `vault.json` goes, in `state`: `vault.json.broken-<ms>`,
/// or `vault.json.broken-<ms>-<n>` from 2 on when that name is taken, so an
/// earlier broken file is never replaced. Called under `ONE`.
fn aside_path(state: &Path, stamp: u64) -> PathBuf {
    let mut aside = state.join(format!("vault.json.broken-{stamp}"));
    let mut n = 1;
    while std::fs::symlink_metadata(&aside).is_ok() {
        n += 1;
        aside = state.join(format!("vault.json.broken-{stamp}-{n}"));
    }
    aside
}

fn write(paths: &Paths, vault: &VaultFile) -> Result<(), EngineError> {
    let bytes = serde_json::to_vec(vault).map_err(|error| EngineError::internal("cannot write the Vault", error))?;
    voice::write_state_file(paths, &paths.vault_file(), &bytes)
}

fn expose<S: Serializer>(value: &Secret, serializer: S) -> Result<S::Ok, S::Error> {
    serializer.serialize_str(value.expose())
}

fn secret<'de, D: Deserializer<'de>>(deserializer: D) -> Result<Secret, D::Error> {
    String::deserialize(deserializer).map(Secret::new)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A stand-in, not the form of a real key.
    const VALUE: &str = "test-vault-value-0001";

    fn set(key_id: &str, name: &str, value: &str) -> pb::SetVaultKey {
        pb::SetVaultKey {
            key_id: key_id.into(),
            name: name.into(),
            value: value.into(),
        }
    }

    #[test]
    fn e1803_a_value_under_16_characters_is_masked_whole() {
        let masked = |value: &str| masked(&Secret::new(value.to_string()));
        assert_eq!(masked(""), "");
        assert_eq!(masked("a"), "••••");
        assert_eq!(masked("123456789"), "••••");
        assert_eq!(masked("123456789012345"), "••••");
        assert_eq!(masked("1234567890123456"), "1234••••3456");
        assert_eq!(masked("sk_live_51Hc7c1e"), "sk_l••••7c1e");
        // Characters, not bytes.
        assert_eq!(masked(&"é".repeat(15)), "••••");
        assert_eq!(masked(&"é".repeat(16)), "éééé••••éééé");
    }

    #[test]
    fn e1803_a_broken_vault_file_never_replaces_an_earlier_one() {
        let dir = tempfile::tempdir().expect("temp dir");
        let state = dir.path();
        assert_eq!(aside_path(state, 5), state.join("vault.json.broken-5"));
        std::fs::write(state.join("vault.json.broken-5"), "first").expect("write");
        assert_eq!(aside_path(state, 5), state.join("vault.json.broken-5-2"));
        std::fs::write(state.join("vault.json.broken-5-2"), "second").expect("write");
        assert_eq!(aside_path(state, 5), state.join("vault.json.broken-5-3"));
        assert_eq!(aside_path(state, 6), state.join("vault.json.broken-6"));
    }

    #[test]
    fn e1803_vault_value_reads_what_set_vault_key_writes() {
        let dir = tempfile::tempdir().expect("temp dir");
        let paths = Paths::new(dir.path());
        assert_eq!(value_of(&paths, X), None);
        set_key(&paths, &set(X, "", &format!("  {VALUE}\n"))).expect("set");
        assert_eq!(value_of(&paths, X).as_ref().map(Secret::expose), Some(VALUE));
        let (vault, _) = set_key(&paths, &set("", "Vercel", "test-vercel-token")).expect("add");
        let added = &vault.keys[2].key_id;
        assert_eq!(value_of(&paths, added).as_ref().map(Secret::expose), Some("test-vercel-token"));
        // The ElevenLabs key is not in `vault.json`, and an unknown key is none.
        assert_eq!(value_of(&paths, ELEVENLABS), None);
        assert_eq!(value_of(&paths, &new_id()), None);
        remove_key(&paths, X).expect("remove");
        assert_eq!(value_of(&paths, X), None);
    }

    #[test]
    fn e1803_a_client_id_of_x_that_changes_or_goes_signs_x_out() {
        let dir = tempfile::tempdir().expect("temp dir");
        let paths = Paths::new(dir.path());
        let signs_out = |set: pb::SetVaultKey| set_key(&paths, &set).expect("set").1;
        assert!(signs_out(set(X, "", "client-one")), "a first Client ID");
        assert!(!signs_out(set(X, "", " client-one ")), "the same one");
        assert!(signs_out(set(X, "", "client-two")), "another one");
        // Other rows never sign X out.
        assert!(!signs_out(set("", "OpenAI", "test-openai-key")));
        let removes = |key_id: &str| remove_key(&paths, key_id).expect("remove").1;
        assert!(!removes(ELEVENLABS));
        assert!(removes(X), "the Client ID removed");
        assert!(!removes(X), "nothing to remove");
    }

    #[test]
    fn e1803_the_elevenlabs_key_needs_the_agent_of_the_voice_file() {
        let dir = tempfile::tempdir().expect("temp dir");
        let paths = Paths::new(dir.path());
        let error = set_key(&paths, &set(ELEVENLABS, "", "test-voice-key")).expect_err("no voice file");
        assert_eq!(
            (error.code, error.message.as_str()),
            (ErrorCode::FailedPrecondition, voice::NO_AGENT)
        );
        assert!(!paths.voice_file().exists());
        // A voice file with no agent: the same.
        std::fs::create_dir_all(paths.state()).expect("state");
        std::fs::write(paths.voice_file(), r#"{"api_key":"test-voice-key"}"#).expect("write");
        let error = set_key(&paths, &set(ELEVENLABS, "", "other-voice-key")).expect_err("no agent");
        assert_eq!(error.message, voice::NO_AGENT);
        assert!(!paths.vault_file().exists(), "the Vault file is not written for this row");
    }
}
