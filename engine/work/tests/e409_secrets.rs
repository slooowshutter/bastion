//! Card E409: the protected store of the secrets of outside servers
//! (CONTRACTS-4.md 7.1 to 7.3, 7.4 rules 5 and 6, section 17).

use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};

use pitwall_core::{EngineError, Paths};
use pitwall_protocol::pb;
use pitwall_work::secrets::{Secret, SecretError, SecretStore};

const CORRUPT_TEXT: &str = "The secrets file of the engine does not parse. Run `pitwall doctor` on the host.";

/// A root with its `state/` folder, as an engine has it.
fn root() -> (tempfile::TempDir, Paths) {
    let dir = tempfile::tempdir().expect("temp dir");
    let paths = Paths::new(dir.path());
    std::fs::create_dir_all(paths.state()).expect("state folder");
    (dir, paths)
}

fn folder(paths: &Paths) -> PathBuf {
    paths.state().join("secrets")
}

fn file(paths: &Paths) -> PathBuf {
    folder(paths).join("secrets.json")
}

fn mode(path: &Path) -> u32 {
    std::fs::metadata(path).expect("metadata").permissions().mode() & 0o777
}

fn secret(value: &str) -> Secret {
    Secret::new(value.to_string())
}

/// A value that no other text of the test holds.
fn marker() -> String {
    let nanos = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .expect("clock")
        .as_nanos();
    format!("mk-{}-{nanos:x}", std::process::id())
}

async fn value_of(store: &SecretStore, server_id: &str, slot: &str) -> Option<String> {
    store
        .get(server_id, slot)
        .await
        .expect("get")
        .map(|secret| secret.expose().to_string())
}

fn sorted(mut slots: Vec<String>) -> Vec<String> {
    slots.sort();
    slots
}

#[tokio::test]
async fn e409_file_roundtrip() {
    let (_dir, paths) = root();
    let store = SecretStore::open(&paths).await.expect("open");
    store.put("srv-1", "env:TOKEN", &secret("value-one")).await.expect("put env");
    store.put("srv-1", "header", &secret("value-two")).await.expect("put header");
    store
        .put("srv-2", "oauth", &secret("{\"access_token\":\"t\"}"))
        .await
        .expect("put oauth");
    // A second put of the same slot replaces the value.
    store
        .put("srv-1", "header", &secret("value-three"))
        .await
        .expect("put header again");

    assert_eq!(value_of(&store, "srv-1", "env:TOKEN").await.as_deref(), Some("value-one"));
    assert_eq!(value_of(&store, "srv-1", "header").await.as_deref(), Some("value-three"));
    assert_eq!(value_of(&store, "srv-1", "oauth").await, None);

    // The form of the file (7.1).
    let text = std::fs::read_to_string(file(&paths)).expect("read the file");
    let json: serde_json::Value = serde_json::from_str(&text).expect("the file is JSON");
    assert_eq!(
        json,
        serde_json::json!({
            "version": 1,
            "secrets": {
                "srv-1/env:TOKEN": "value-one",
                "srv-1/header": "value-three",
                "srv-2/oauth": "{\"access_token\":\"t\"}",
            }
        })
    );

    // A new store on the same root reads the file again.
    let again = SecretStore::open(&paths).await.expect("open again");
    assert!(!again.is_corrupt());
    assert_eq!(value_of(&again, "srv-1", "env:TOKEN").await.as_deref(), Some("value-one"));
    assert_eq!(value_of(&again, "srv-1", "header").await.as_deref(), Some("value-three"));
    assert_eq!(
        value_of(&again, "srv-2", "oauth").await.as_deref(),
        Some("{\"access_token\":\"t\"}")
    );
    assert_eq!(sorted(again.slots("srv-1")), vec!["env:TOKEN".to_string(), "header".to_string()]);
}

#[tokio::test]
async fn e409_file_mode_is_0600() {
    let (_dir, paths) = root();
    let store = SecretStore::open(&paths).await.expect("open");
    store.put("srv-1", "header", &secret("v1")).await.expect("put");
    assert_eq!(mode(&file(&paths)), 0o600);
    assert!(!folder(&paths).join("secrets.json.new").exists());

    // A second write replaces the file: still 0600, still no `.new` left.
    store.put("srv-1", "env:A", &secret("v2")).await.expect("put again");
    assert_eq!(mode(&file(&paths)), 0o600);
    assert!(!folder(&paths).join("secrets.json.new").exists());
    store.remove("srv-1", "env:A").await.expect("remove");
    assert_eq!(mode(&file(&paths)), 0o600);
    assert!(!folder(&paths).join("secrets.json.new").exists());
}

#[tokio::test]
async fn e409_folder_mode_is_0700() {
    // A missing folder is made with 0700.
    let (_dir, paths) = root();
    let store = SecretStore::open(&paths).await.expect("open");
    assert!(folder(&paths).is_dir());
    assert_eq!(mode(&folder(&paths)), 0o700);
    store.put("srv-1", "header", &secret("v")).await.expect("put");
    assert_eq!(mode(&folder(&paths)), 0o700);

    // A folder of another mode is set to 0700 by `open`.
    let (_dir2, paths2) = root();
    std::fs::create_dir(folder(&paths2)).expect("make the folder");
    std::fs::set_permissions(folder(&paths2), std::fs::Permissions::from_mode(0o755)).expect("chmod 0755");
    assert_eq!(mode(&folder(&paths2)), 0o755);
    let store2 = SecretStore::open(&paths2).await.expect("open over 0755");
    assert_eq!(mode(&folder(&paths2)), 0o700);
    store2.put("srv-1", "header", &secret("v")).await.expect("put");
    assert_eq!(mode(&folder(&paths2)), 0o700);
    assert_eq!(mode(&file(&paths2)), 0o600);
}

#[tokio::test]
async fn e409_remove_server_removes_every_slot() {
    let (_dir, paths) = root();
    let store = SecretStore::open(&paths).await.expect("open");
    store.put("srv-1", "env:A", &secret("a")).await.expect("put");
    store.put("srv-1", "env:B", &secret("b")).await.expect("put");
    store.put("srv-1", "header", &secret("h")).await.expect("put");
    store.put("srv-10", "header", &secret("other")).await.expect("put");
    store.put("srv-2", "oauth", &secret("o")).await.expect("put");

    store.remove_server("srv-1").await.expect("remove_server");
    assert!(store.slots("srv-1").is_empty());
    assert_eq!(value_of(&store, "srv-1", "env:A").await, None);
    assert_eq!(value_of(&store, "srv-1", "env:B").await, None);
    assert_eq!(value_of(&store, "srv-1", "header").await, None);
    // A server whose ID starts with the same text keeps its slots.
    assert_eq!(store.slots("srv-10"), vec!["header".to_string()]);
    assert_eq!(store.slots("srv-2"), vec!["oauth".to_string()]);

    // A server with no slot: Ok.
    store.remove_server("srv-none").await.expect("remove_server of nothing");
    // One slot; a slot with no value: Ok.
    store.remove("srv-2", "oauth").await.expect("remove");
    store.remove("srv-2", "oauth").await.expect("remove again");
    assert!(store.slots("srv-2").is_empty());

    // The file says the same.
    let again = SecretStore::open(&paths).await.expect("open again");
    assert!(again.slots("srv-1").is_empty());
    assert!(again.slots("srv-2").is_empty());
    assert_eq!(value_of(&again, "srv-10", "header").await.as_deref(), Some("other"));
    let json: serde_json::Value = serde_json::from_str(&std::fs::read_to_string(file(&paths)).expect("read")).expect("JSON");
    assert_eq!(json, serde_json::json!({"version": 1, "secrets": {"srv-10/header": "other"}}));
}

#[tokio::test]
async fn e409_slots_from_memory() {
    let (_dir, paths) = root();
    let store = SecretStore::open(&paths).await.expect("open");
    assert!(store.slots("srv-1").is_empty());
    store.put("srv-1", "header", &secret("h")).await.expect("put");
    store.put("srv-1", "env:TOKEN", &secret("t")).await.expect("put");
    store.put("srv-1", "oauth-client", &secret("c")).await.expect("put");
    store.put("srv-11", "env:X", &secret("x")).await.expect("put");
    assert_eq!(
        sorted(store.slots("srv-1")),
        vec!["env:TOKEN".to_string(), "header".to_string(), "oauth-client".to_string()]
    );
    assert_eq!(store.slots("srv-11"), vec!["env:X".to_string()]);
    assert!(store.slots("srv").is_empty());

    // From memory: the file going away changes nothing that the store holds.
    std::fs::remove_file(file(&paths)).expect("remove the file");
    assert_eq!(
        sorted(store.slots("srv-1")),
        vec!["env:TOKEN".to_string(), "header".to_string(), "oauth-client".to_string()]
    );
    assert_eq!(value_of(&store, "srv-1", "header").await.as_deref(), Some("h"));

    store.remove("srv-1", "header").await.expect("remove");
    assert_eq!(
        sorted(store.slots("srv-1")),
        vec!["env:TOKEN".to_string(), "oauth-client".to_string()]
    );
}

#[tokio::test]
async fn e409_no_file_is_empty() {
    let (_dir, paths) = root();
    let store = SecretStore::open(&paths).await.expect("open");
    assert!(!store.is_corrupt());
    assert!(store.slots("srv-1").is_empty());
    assert_eq!(value_of(&store, "srv-1", "header").await, None);

    // A folder that exists with no file is empty too.
    assert!(!file(&paths).exists());
    let again = SecretStore::open(&paths).await.expect("open again");
    assert!(!again.is_corrupt());
    assert!(again.slots("srv-1").is_empty());
    // And it takes writes.
    again.put("srv-1", "header", &secret("h")).await.expect("put");
    assert_eq!(again.slots("srv-1"), vec!["header".to_string()]);
}

#[tokio::test]
async fn e409_corrupt_file_refuses_writes() {
    let (_dir, paths) = root();
    std::fs::create_dir(folder(&paths)).expect("make the folder");
    std::fs::set_permissions(folder(&paths), std::fs::Permissions::from_mode(0o700)).expect("chmod");
    std::fs::write(file(&paths), b"{").expect("write a bad file");
    std::fs::set_permissions(file(&paths), std::fs::Permissions::from_mode(0o600)).expect("chmod");

    let store = SecretStore::open(&paths).await.expect("a bad file still opens");
    assert!(store.is_corrupt());
    assert!(store.slots("srv-1").is_empty());
    assert_eq!(value_of(&store, "srv-1", "header").await, None);

    let put = store.put("srv-1", "header", &secret("h")).await;
    assert!(matches!(put, Err(SecretError::Corrupt)), "put: {put:?}");
    let remove = store.remove("srv-1", "header").await;
    assert!(matches!(remove, Err(SecretError::Corrupt)), "remove: {remove:?}");
    let remove_server = store.remove_server("srv-1").await;
    assert!(
        matches!(remove_server, Err(SecretError::Corrupt)),
        "remove_server: {remove_server:?}"
    );
    assert!(store.slots("srv-1").is_empty());

    // The file is never replaced.
    assert_eq!(std::fs::read(file(&paths)).expect("read"), b"{");
    assert!(!folder(&paths).join("secrets.json.new").exists());

    // The text that the commands give (7.3, section 2).
    assert_eq!(SecretError::Corrupt.to_string(), CORRUPT_TEXT);
    let error = EngineError::from(SecretError::Corrupt);
    assert_eq!(error.code, pb::ErrorCode::FailedPrecondition);
    assert_eq!(error.message, CORRUPT_TEXT);

    // A new store on the same file is corrupt again.
    let again = SecretStore::open(&paths).await.expect("open again");
    assert!(again.is_corrupt());
    assert_eq!(std::fs::read(file(&paths)).expect("read"), b"{");
}

#[tokio::test]
async fn e409_secret_debug_hides() {
    let value = marker();
    let (_dir, paths) = root();
    let store = SecretStore::open(&paths).await.expect("open");
    store.put("srv-1", "header", &Secret::new(value.clone())).await.expect("put");
    let got = store.get("srv-1", "header").await.expect("get");
    assert_eq!(got.as_ref().map(Secret::expose), Some(value.as_str()));
    assert!(!format!("{got:?}").contains(&value));
    assert!(!format!("{:?}", Secret::new(value.clone())).contains(&value));

    // An error of the file, made by a write that cannot make its new file.
    std::fs::set_permissions(folder(&paths), std::fs::Permissions::from_mode(0o500)).expect("chmod 0500");
    let failed = store.put("srv-1", "env:TOKEN", &Secret::new(value.clone())).await;
    std::fs::set_permissions(folder(&paths), std::fs::Permissions::from_mode(0o700)).expect("chmod back");
    let io = failed.expect_err("a write in a folder that cannot be written fails");
    assert!(matches!(io, SecretError::Io(_)), "{io:?}");
    assert!(!format!("{io:?}").contains(&value));
    assert!(!io.to_string().contains(&value));
    let engine = EngineError::from(io);
    assert_eq!(engine.code, pb::ErrorCode::Internal);
    assert!(!engine.message.contains(&value));
    assert!(!format!("{engine:?}").contains(&value));

    let corrupt = SecretError::Corrupt;
    assert!(!format!("{corrupt:?}").contains(&value));
    assert!(!corrupt.to_string().contains(&value));
}
