//! Acceptance tests of card E704: keyed devices in `devices.json`
//! (CONTRACTS-7.md 12.1): the entries, `list`, `is_keyed`, `key_of` and
//! `store_paired`, beside the token devices of today.

#[path = "support/p7.rs"]
mod p7;

use p7::{DeviceKey, Phone, T0, vectors};
use pitwall_net::devices::{DeviceCheck, DeviceEntry, DeviceStore, KeyedDevice, PairedDevice};
use pitwall_protocol::pb::{DeviceKind, ErrorCode};
use serde_json::json;

const TOKEN_DEVICE: &str = "0b9f1c5e-6a1d-4c58-9d0e-2f6f3a7b8c91";
const APPROVER: &str = "00000000-0000-4000-8000-00000000c11d";

fn file_json(store_file: &std::path::Path) -> serde_json::Value {
    serde_json::from_slice(&std::fs::read(store_file).expect("the file")).expect("JSON")
}

fn entry<'a>(file: &'a serde_json::Value, device_id: &str) -> &'a serde_json::Value {
    file["devices"]
        .as_array()
        .expect("devices")
        .iter()
        .find(|d| d["device_id"] == device_id)
        .unwrap_or_else(|| panic!("no entry {device_id} in {file}"))
}

fn phone_device() -> PairedDevice {
    let v = vectors();
    PairedDevice {
        device_id: v.device_id.clone(),
        name: v.name.clone(),
        kind: DeviceKind::Phone,
        public_key: v.device.public.clone(),
        paired_ms: T0,
        approved_by: APPROVER.to_string(),
    }
}

/// 12.1: a token device written by the code of today keeps its four fields,
/// and its token, through every change of a keyed device; and `issue` and
/// `revoke` of a token device keep the four keys of a keyed device.
#[test]
fn e704_token_device_survives() {
    let dir = tempfile::tempdir().expect("temp dir");
    let file = dir.path().join("state/devices.json");
    let today = DeviceStore::open(&file).expect("open");
    let token = today.issue(TOKEN_DEVICE, "laptop").expect("a token device");
    let before = entry(&file_json(&file), TOKEN_DEVICE).clone();
    assert_eq!(
        before.as_object().expect("an object").keys().collect::<Vec<_>>(),
        ["device_id", "name", "revoked", "token_sha256"]
    );

    let store = DeviceStore::open(&file).expect("open");
    store.store_paired(&phone_device()).expect("stored");
    assert_eq!(entry(&file_json(&file), TOKEN_DEVICE), &before, "the token device is unchanged");
    assert_eq!(store.check(TOKEN_DEVICE, &token), DeviceCheck::Ok);
    assert_eq!(file_json(&file)["version"], 1, "the file stays version 1");

    // A change of a token device keeps the keyed one whole.
    let other = p7::random_bytes(4);
    let other_id = pitwall_protocol::ids::new_id();
    store.issue(&other_id, &hex::encode(other)).expect("another token device");
    store.revoke(TOKEN_DEVICE).expect("revoke");
    let keyed = entry(&file_json(&file), &vectors().device_id).clone();
    for key in ["kind", "public_key", "paired_ms", "approved_by"] {
        assert!(keyed.get(key).is_some(), "{key} was dropped: {keyed}");
    }
    assert_eq!(store.check(TOKEN_DEVICE, &token), DeviceCheck::Revoked);
}

/// 12.1: the exact entry of a keyed device, read back by another store.
#[test]
fn e704_keyed_entry_round_trip() {
    let dir = tempfile::tempdir().expect("temp dir");
    let file = dir.path().join("state/devices.json");
    let store = DeviceStore::open(&file).expect("open");
    let device = phone_device();
    store.store_paired(&device).expect("stored");
    let v = vectors();
    assert_eq!(
        entry(&file_json(&file), &v.device_id),
        &json!({
            "device_id": v.device_id,
            "name": "Marc\u{2019}s iPhone",
            "token_sha256": "",
            "revoked": false,
            "kind": "phone",
            "public_key": hex::encode(&v.device.public),
            "paired_ms": T0,
            "approved_by": APPROVER,
        })
    );
    assert!(hex::encode(&v.device.public).starts_with("04"));
    assert_eq!(
        std::fs::metadata(&file)
            .map(|m| std::os::unix::fs::PermissionsExt::mode(&m.permissions()) & 0o777)
            .ok(),
        Some(0o600)
    );

    let second = DeviceStore::open(&file).expect("another store reads it");
    assert_eq!(
        second.key_of(&v.device_id),
        Some(KeyedDevice {
            public_key: v.device.public.clone(),
            revoked: false,
        })
    );
    // No token matches the empty digest: a keyed device never passes the token check.
    assert_eq!(second.check(&v.device_id, ""), DeviceCheck::Unknown);
    assert_eq!(second.check(&v.device_id, "anything"), DeviceCheck::Unknown);

    // Kind MAC is "mac"; the same ID replaces its entry.
    let mac = PairedDevice {
        kind: DeviceKind::Mac,
        name: "Studio".into(),
        ..device
    };
    store.store_paired(&mac).expect("replaced");
    let json = file_json(&file);
    assert_eq!(json["devices"].as_array().expect("devices").len(), 1, "one entry for one ID");
    assert_eq!(entry(&json, &v.device_id)["kind"], "mac");
    assert_eq!(entry(&json, &v.device_id)["name"], "Studio");

    store.revoke(&v.device_id).expect("revoke a keyed device");
    assert_eq!(
        second.key_of(&v.device_id),
        Some(KeyedDevice {
            public_key: v.device.public.clone(),
            revoked: true,
        })
    );
}

/// 8.2, `token list`: every device in the order of the file.
#[test]
fn e704_list() {
    let dir = tempfile::tempdir().expect("temp dir");
    let file = dir.path().join("state/devices.json");
    let store = DeviceStore::open(&file).expect("open");
    assert_eq!(store.list().expect("an empty list"), Vec::<DeviceEntry>::new());
    store.issue(TOKEN_DEVICE, "laptop").expect("a token device");
    store.store_paired(&phone_device()).expect("stored");
    let other = Phone::new("iPad");
    store
        .store_paired(&PairedDevice {
            kind: DeviceKind::Mac,
            ..other.paired(TOKEN_DEVICE, T0 + 5)
        })
        .expect("stored");
    store.revoke(&other.device_id).expect("revoke");
    let v = vectors();
    assert_eq!(
        store.list().expect("the list"),
        vec![
            DeviceEntry {
                device_id: TOKEN_DEVICE.into(),
                name: "laptop".into(),
                keyed: false,
                kind: DeviceKind::Unspecified,
                paired_ms: 0,
                approved_by: String::new(),
                revoked: false,
            },
            DeviceEntry {
                device_id: v.device_id.clone(),
                name: v.name.clone(),
                keyed: true,
                kind: DeviceKind::Phone,
                paired_ms: T0,
                approved_by: APPROVER.into(),
                revoked: false,
            },
            DeviceEntry {
                device_id: other.device_id.clone(),
                name: "iPad".into(),
                keyed: true,
                kind: DeviceKind::Mac,
                paired_ms: T0 + 5,
                approved_by: TOKEN_DEVICE.into(),
                revoked: true,
            },
        ]
    );
    std::fs::write(&file, b"{ not json").expect("write");
    assert!(store.list().is_err(), "a file that does not parse is an error");
}

/// 7.3: `is_keyed` is true only for a keyed device that is not revoked.
#[test]
fn e704_is_keyed() {
    let dir = tempfile::tempdir().expect("temp dir");
    let file = dir.path().join("state/devices.json");
    let store = DeviceStore::open(&file).expect("open");
    store.issue(TOKEN_DEVICE, "laptop").expect("a token device");
    store.store_paired(&phone_device()).expect("stored");
    let v = vectors();
    assert!(store.is_keyed(&v.device_id));
    assert!(!store.is_keyed(TOKEN_DEVICE), "a token device");
    assert!(!store.is_keyed(&pitwall_protocol::ids::new_id()), "an unknown device");
    assert!(!store.is_keyed(""), "no device");
    store.revoke(&v.device_id).expect("revoke");
    assert!(!store.is_keyed(&v.device_id), "a revoked device");
    std::fs::write(&file, b"{ not json").expect("write");
    assert!(!store.is_keyed(&v.device_id), "a file that does not parse knows nobody");
}

/// 3.2 host step 6: `key_of` gives every device of the file with its mark,
/// and nothing for an unknown device.
#[test]
fn e704_key_of() {
    let dir = tempfile::tempdir().expect("temp dir");
    let store = DeviceStore::open(&dir.path().join("devices.json")).expect("open");
    store.issue(TOKEN_DEVICE, "laptop").expect("a token device");
    assert_eq!(
        store.key_of(TOKEN_DEVICE),
        Some(KeyedDevice {
            public_key: Vec::new(),
            revoked: false
        }),
        "a token device has no key"
    );
    store.revoke(TOKEN_DEVICE).expect("revoke");
    assert_eq!(
        store.key_of(TOKEN_DEVICE),
        Some(KeyedDevice {
            public_key: Vec::new(),
            revoked: true
        })
    );
    assert_eq!(store.key_of(&pitwall_protocol::ids::new_id()), None);
    assert_eq!(store.key_of("not-an-id"), None);
}

/// 12.1: what `store_paired` refuses, and `token new` of a keyed device.
#[test]
fn e704_store_paired_checks() {
    let dir = tempfile::tempdir().expect("temp dir");
    let file = dir.path().join("devices.json");
    let store = DeviceStore::open(&file).expect("open");
    let invalid = |device: PairedDevice, what: &str| {
        let error = store.store_paired(&device).expect_err(what);
        assert_eq!(error.code, ErrorCode::InvalidArgument, "{what}");
    };
    invalid(
        PairedDevice {
            device_id: "not-an-id".into(),
            ..phone_device()
        },
        "a bad ID",
    );
    invalid(
        PairedDevice {
            kind: DeviceKind::Unspecified,
            ..phone_device()
        },
        "no kind",
    );
    invalid(
        PairedDevice {
            public_key: DeviceKey::generate().public[..64].to_vec(),
            ..phone_device()
        },
        "a key of 64 bytes",
    );
    assert!(!file.exists() || store.list().expect("list").is_empty(), "nothing was written");

    // `pitwall token new --device <id>` of a keyed device makes it a token device.
    store.store_paired(&phone_device()).expect("stored");
    let v = vectors();
    let token = store.issue(&v.device_id, "now a token device").expect("issue");
    assert!(!store.is_keyed(&v.device_id));
    assert_eq!(store.check(&v.device_id, &token), DeviceCheck::Ok);
    let json = file_json(&file);
    let replaced = entry(&json, &v.device_id);
    assert!(replaced.get("public_key").is_none(), "no key left: {replaced}");
}
