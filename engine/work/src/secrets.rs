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

use std::collections::BTreeMap;
use std::io::Write;
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::sync::Arc;

use pitwall_core::{EngineError, Paths};
use pitwall_protocol::pb::ErrorCode;

pub use pitwall_core::Secret;

const FOLDER_MODE: u32 = 0o700;
const FILE_MODE: u32 = 0o600;
const FILE_NAME: &str = "secrets.json";
const NEW_NAME: &str = "secrets.json.new";
const VERSION: u32 = 1;

/// The secrets of every outside server, in memory and in the file.
pub struct SecretStore {
    folder: PathBuf,
    corrupt: bool,
    /// Keyed `<server_id>/<slot>`, as in the file.
    memory: Arc<std::sync::Mutex<BTreeMap<String, Secret>>>,
    /// One write at a time: each write starts from the memory that the last one
    /// left. Held by the blocking work itself, so a `put` whose future is dropped
    /// still keeps the next write out until its own write is done.
    write: Arc<std::sync::Mutex<()>>,
}

/// The form of the file (7.1).
#[derive(serde::Deserialize)]
struct FileForm {
    version: u32,
    secrets: BTreeMap<String, String>,
}

impl SecretStore {
    /// Makes `state/secrets/` (mode 0700) when it is missing, and reads
    /// `secrets.json` into memory; no file is an empty store. A file that
    /// does not parse: the store opens anyway, logs `SecretError::Corrupt`,
    /// keeps the file as it is, holds no secret (each server that needs one
    /// is `FAILED` with "A secret is missing: <slot>."), and refuses every
    /// later `put`, `remove` and `remove_server` with `SecretError::Corrupt`,
    /// so a write never replaces a file that held secrets. A write also
    /// reads the file first, and refuses the same way when it no longer
    /// parses (it changed after `open`). Only an error of
    /// the folder itself (it cannot be made or set to 0700) is an `Err`.
    pub async fn open(paths: &Paths) -> Result<SecretStore, SecretError> {
        let folder = paths.state().join("secrets");
        let path = folder.clone();
        let read = blocking(move || {
            make_folder(&path)?;
            match std::fs::read(path.join(FILE_NAME)) {
                Ok(bytes) => Ok(Some(bytes)),
                Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(None),
                Err(error) => Err(error),
            }
        })
        .await?;
        let (secrets, corrupt) = match read {
            None => (BTreeMap::new(), false),
            Some(bytes) => match parse(&bytes) {
                Some(secrets) => (secrets, false),
                None => {
                    tracing::error!(file = %folder.join(FILE_NAME).display(), "{}", SecretError::Corrupt);
                    (BTreeMap::new(), true)
                }
            },
        };
        Ok(SecretStore {
            folder,
            corrupt,
            memory: Arc::new(std::sync::Mutex::new(secrets)),
            write: Arc::new(std::sync::Mutex::new(())),
        })
    }

    /// Writes one slot of a server (the whole file, as the table above says).
    pub async fn put(&self, server_id: &str, slot: &str, value: &Secret) -> Result<(), SecretError> {
        let key = key(server_id, slot);
        let value = value.clone();
        self.change(move |secrets| {
            secrets.insert(key, value);
        })
        .await
    }

    /// One slot of a server, from memory. `None`: no value.
    pub async fn get(&self, server_id: &str, slot: &str) -> Result<Option<Secret>, SecretError> {
        Ok(self.memory().get(&key(server_id, slot)).cloned())
    }

    /// Removes one slot. No value: Ok.
    pub async fn remove(&self, server_id: &str, slot: &str) -> Result<(), SecretError> {
        let key = key(server_id, slot);
        self.change(move |secrets| {
            secrets.remove(&key);
        })
        .await
    }

    /// Every slot of the server.
    pub async fn remove_server(&self, server_id: &str) -> Result<(), SecretError> {
        let prefix = key(server_id, "");
        self.change(move |secrets| secrets.retain(|key, _| !key.starts_with(&prefix))).await
    }

    /// The slots of the server that hold a value, from memory: `McpServer.secrets_set`.
    pub fn slots(&self, server_id: &str) -> Vec<String> {
        let prefix = key(server_id, "");
        self.memory()
            .keys()
            .filter_map(|key| key.strip_prefix(&prefix))
            .map(str::to_string)
            .collect()
    }

    /// True when the file did not parse at `open`.
    pub fn is_corrupt(&self) -> bool {
        self.corrupt
    }

    fn memory(&self) -> std::sync::MutexGuard<'_, BTreeMap<String, Secret>> {
        lock(&self.memory)
    }

    /// In one blocking task, under the write lock: applies `edit` to a copy of
    /// the memory, writes the whole file, and keeps the copy once the file was
    /// renamed. Dropping the future cannot split this work.
    async fn change(&self, edit: impl FnOnce(&mut BTreeMap<String, Secret>) + Send + 'static) -> Result<(), SecretError> {
        if self.corrupt {
            return Err(SecretError::Corrupt);
        }
        let (write, memory, folder) = (self.write.clone(), self.memory.clone(), self.folder.clone());
        let synced = blocking(move || {
            let _one_write = lock(&write);
            // The store opens at the start of the engine (21.4): a file that was
            // made unreadable since then is kept as it is too.
            match std::fs::read(folder.join(FILE_NAME)) {
                Ok(bytes) if parse(&bytes).is_none() => return Ok(None),
                Ok(_) => {}
                Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
                Err(error) => return Err(error),
            }
            let mut secrets = lock(&memory).clone();
            edit(&mut secrets);
            let synced = write_file(&folder, &encode(&secrets)?)?;
            *lock(&memory) = secrets;
            Ok(Some(synced))
        })
        .await?;
        let Some(synced) = synced else {
            return Err(SecretError::Corrupt);
        };
        if let Err(error) = &synced {
            tracing::error!(%error, "the secrets folder was not synced after a write");
        }
        Ok(synced?)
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
        let code = match error {
            SecretError::Corrupt => ErrorCode::FailedPrecondition,
            SecretError::Io(_) => ErrorCode::Internal,
        };
        EngineError::new(code, error.to_string())
    }
}

/// A panic while a lock was held cannot leave its value half changed: the map
/// is only replaced whole, and `()` holds nothing.
fn lock<T>(mutex: &std::sync::Mutex<T>) -> std::sync::MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(std::sync::PoisonError::into_inner)
}

fn key(server_id: &str, slot: &str) -> String {
    format!("{server_id}/{slot}")
}

/// The secrets of a file, or `None` when it does not have the form of 7.1.
fn parse(bytes: &[u8]) -> Option<BTreeMap<String, Secret>> {
    match serde_json::from_slice::<FileForm>(bytes) {
        Ok(form) if form.version == VERSION => Some(form.secrets.into_iter().map(|(key, value)| (key, Secret::new(value))).collect()),
        Ok(form) => {
            tracing::error!(
                version = form.version,
                "the secrets file has a version that this build does not know"
            );
            None
        }
        Err(error) => {
            // Only the place: the text of a serde error can quote a value.
            tracing::error!(
                line = error.line(),
                column = error.column(),
                "the secrets file is not JSON of its form"
            );
            None
        }
    }
}

fn encode(secrets: &BTreeMap<String, Secret>) -> std::io::Result<Vec<u8>> {
    let secrets: BTreeMap<&str, &str> = secrets.iter().map(|(key, value)| (key.as_str(), value.expose())).collect();
    serde_json::to_vec(&serde_json::json!({ "version": VERSION, "secrets": secrets }))
        .map_err(|error| std::io::Error::other(format!("encode: {:?}", error.classify())))
}

/// Makes the folder with mode 0700, or sets it to 0700. A symbolic link is
/// refused, as `pitwall doctor` refuses it: its target may be anywhere.
fn make_folder(folder: &Path) -> std::io::Result<()> {
    std::fs::DirBuilder::new().recursive(true).mode(FOLDER_MODE).create(folder)?;
    let meta = std::fs::symlink_metadata(folder)?;
    if meta.file_type().is_symlink() {
        return Err(std::io::Error::other(format!(
            "{} is a symbolic link, not a folder",
            folder.display()
        )));
    }
    if !meta.is_dir() {
        return Err(std::io::Error::other(format!("{} is not a folder", folder.display())));
    }
    let mode = meta.permissions().mode() & 0o777;
    if mode != FOLDER_MODE {
        tracing::warn!(folder = %folder.display(), "the secrets folder had mode {mode:04o}; set to 0700");
        std::fs::set_permissions(folder, std::fs::Permissions::from_mode(FOLDER_MODE))?;
    }
    Ok(())
}

/// Writes `secrets.json.new` (0600 from its creation), syncs it and renames
/// it over `secrets.json`. The outer `Err`: the old file is whole. The inner
/// one: the new file is in place, and the folder was not synced.
fn write_file(folder: &Path, bytes: &[u8]) -> std::io::Result<std::io::Result<()>> {
    let new = folder.join(NEW_NAME);
    // A `.new` left by a crash may have another mode: never write into it.
    match std::fs::remove_file(&new) {
        Err(error) if error.kind() != std::io::ErrorKind::NotFound => return Err(error),
        _ => {}
    }
    let written = (|| {
        let mut file = std::fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(FILE_MODE)
            .open(&new)?;
        file.write_all(bytes)?;
        file.sync_all()?;
        std::fs::rename(&new, folder.join(FILE_NAME))
    })();
    if let Err(error) = written {
        if let Err(cleanup) = std::fs::remove_file(&new)
            && cleanup.kind() != std::io::ErrorKind::NotFound
        {
            tracing::warn!(error = %cleanup, "the secrets file .new could not be removed after a failed write");
        }
        return Err(error);
    }
    Ok(std::fs::File::open(folder).and_then(|dir| dir.sync_all()))
}

async fn blocking<T: Send + 'static>(work: impl FnOnce() -> std::io::Result<T> + Send + 'static) -> Result<T, SecretError> {
    match tokio::task::spawn_blocking(work).await {
        Ok(result) => Ok(result?),
        Err(error) => Err(SecretError::Io(std::io::Error::other(format!("the file task: {error}")))),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn root() -> (tempfile::TempDir, Paths) {
        let dir = tempfile::tempdir().expect("temp dir");
        let paths = Paths::new(dir.path());
        std::fs::create_dir_all(paths.state()).expect("state folder");
        (dir, paths)
    }

    #[tokio::test(flavor = "multi_thread", worker_threads = 4)]
    async fn e409_two_writes_at_once_both_stay() {
        let (_dir, paths) = root();
        let store = std::sync::Arc::new(SecretStore::open(&paths).await.expect("open"));
        for round in 0..20 {
            let (a, b) = (format!("env:A{round}"), format!("env:B{round}"));
            let (one, two) = (store.clone(), store.clone());
            let first = tokio::spawn(async move { one.put("srv-1", &a, &Secret::new("a".into())).await });
            let second = tokio::spawn(async move { two.put("srv-1", &b, &Secret::new("b".into())).await });
            first.await.expect("task").expect("put a");
            second.await.expect("task").expect("put b");
        }
        assert_eq!(store.slots("srv-1").len(), 40);
        let again = SecretStore::open(&paths).await.expect("open again");
        assert_eq!(again.slots("srv-1").len(), 40);
    }

    #[tokio::test]
    async fn e409_failed_write_leaves_the_old_file_whole() {
        let (_dir, paths) = root();
        let store = SecretStore::open(&paths).await.expect("open");
        store.put("srv-1", "header", &Secret::new("old".into())).await.expect("put");
        let file = paths.state().join("secrets").join(FILE_NAME);
        let before = std::fs::read(&file).expect("read");

        // A folder where `secrets.json.new` goes: the write fails before the rename.
        let new = paths.state().join("secrets").join(NEW_NAME);
        std::fs::create_dir(&new).expect("block the new file");
        let failed = store.put("srv-1", "header", &Secret::new("new".into())).await;
        assert!(matches!(failed, Err(SecretError::Io(_))), "{failed:?}");
        assert_eq!(std::fs::read(&file).expect("read"), before);
        let held = store.get("srv-1", "header").await.expect("get");
        assert_eq!(held.as_ref().map(Secret::expose), Some("old"));

        std::fs::remove_dir(&new).expect("unblock");
        store.put("srv-1", "header", &Secret::new("new".into())).await.expect("put after");
        let again = SecretStore::open(&paths).await.expect("open again");
        let held = again.get("srv-1", "header").await.expect("get");
        assert_eq!(held.as_ref().map(Secret::expose), Some("new"));
    }

    #[tokio::test]
    async fn e409_stale_new_file_is_not_reused() {
        let (_dir, paths) = root();
        let store = SecretStore::open(&paths).await.expect("open");
        let new = paths.state().join("secrets").join(NEW_NAME);
        std::fs::write(&new, b"stale").expect("stale");
        std::fs::set_permissions(&new, std::fs::Permissions::from_mode(0o644)).expect("chmod");
        store.put("srv-1", "header", &Secret::new("v".into())).await.expect("put");
        let file = paths.state().join("secrets").join(FILE_NAME);
        assert_eq!(std::fs::metadata(&file).expect("meta").permissions().mode() & 0o777, 0o600);
        assert!(!new.exists());
    }

    /// F1E (finding 5): a `put` whose future is dropped mid-write does not
    /// let the next write run beside it. The old lock dropped with the
    /// future, the two writes shared `secrets.json.new`, and the second
    /// `put` failed with `NotFound` in most rounds.
    #[tokio::test(flavor = "multi_thread", worker_threads = 4)]
    async fn e409_dropped_put_does_not_split_the_next_write() {
        let (_dir, paths) = root();
        let store = std::sync::Arc::new(SecretStore::open(&paths).await.expect("open"));
        let big = Secret::new("v".repeat(16 * 1024));
        for slot in 0..120 {
            store.put("srv-1", &format!("env:S{slot}"), &big).await.expect("fill");
        }
        // The time of one whole write: each abort lands at another point of it.
        let started = std::time::Instant::now();
        store.put("srv-1", "env:S0", &big).await.expect("time one write");
        let whole = started.elapsed();
        for round in 0..60u32 {
            let first = store.clone();
            let value = big.clone();
            let cancelled = tokio::spawn(async move { first.put("srv-1", "env:CUT", &value).await });
            tokio::time::sleep(whole * (round % 20) / 20).await;
            cancelled.abort();
            store
                .put("srv-1", &format!("env:N{round}"), &Secret::new("n".into()))
                .await
                .unwrap_or_else(|error| panic!("round {round}: {error}"));
        }
        let again = SecretStore::open(&paths).await.expect("open again");
        assert!(!again.is_corrupt());
        for round in 0..60 {
            assert!(again.get("srv-1", &format!("env:N{round}")).await.expect("get").is_some());
        }
    }

    /// F1E (finding 16): the store refuses a symbolic link, as the doctor
    /// does. The old store followed it and set the target to 0700.
    #[tokio::test]
    async fn e409_symlink_folder_is_refused() {
        let (dir, paths) = root();
        let target = dir.path().join("elsewhere");
        std::fs::create_dir(&target).expect("target");
        std::fs::set_permissions(&target, std::fs::Permissions::from_mode(0o755)).expect("chmod");
        std::os::unix::fs::symlink(&target, paths.state().join("secrets")).expect("link");
        let opened = SecretStore::open(&paths).await;
        assert!(matches!(opened, Err(SecretError::Io(_))), "{:?}", opened.err());
        assert_eq!(
            std::fs::metadata(&target).expect("meta").permissions().mode() & 0o777,
            0o755,
            "the target is not touched"
        );
    }

    #[test]
    fn e409_parse_needs_the_form() {
        assert!(parse(br#"{"version":1,"secrets":{}}"#).is_some());
        assert!(parse(br#"{"version":2,"secrets":{}}"#).is_none());
        assert!(parse(br#"{"version":1,"secrets":{"a/b":1}}"#).is_none());
        assert!(parse(b"{").is_none());
    }
}
