//! Acceptance tests of card E717: `set_push_key`, `read_key` and the two key
//! files of Apple (CONTRACTS-7.md 7.5, 12.4, 13). The keys are made by `ring` in
//! the test: a P-256 key in the PEM form of the `.p8` file of Apple, and
//! keys of other kinds that must be refused.

use std::os::unix::fs::PermissionsExt;
use std::path::Path;

use base64::Engine as _;
use bastion_core::Paths;
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use bastion_term::registry::Caller;
use bastion_work::push_key::{IDS_FILE, KEY_FILE, KeyFileError, LOCAL_ONLY, NOT_A_KEY, read_key, set_push_key};
use ring::rand::SystemRandom;
use ring::signature::{
    ECDSA_P256_SHA256_FIXED, ECDSA_P256_SHA256_FIXED_SIGNING, ECDSA_P384_SHA384_FIXED_SIGNING, EcdsaKeyPair, Ed25519KeyPair, KeyPair,
    UnparsedPublicKey,
};

const KEY_ID: &str = "ABCDE12345";
const TEAM_ID: &str = "TEAM123456";

/// The PEM form of a PKCS#8 document, as the `.p8` file of Apple.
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
        peer_pid: None,
    }
}

fn set(key_pem: &str, key_id: &str, team_id: &str) -> pb::SetPushKey {
    pb::SetPushKey {
        key_pem: key_pem.into(),
        key_id: key_id.into(),
        team_id: team_id.into(),
    }
}

fn root() -> (tempfile::TempDir, Paths) {
    let dir = tempfile::tempdir().expect("temp dir");
    let paths = Paths::new(dir.path());
    (dir, paths)
}

fn mode(path: &Path) -> u32 {
    std::fs::metadata(path).expect("the file").permissions().mode() & 0o777
}

/// The names of the files in the state folder, sorted.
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

fn refused(result: Result<(), bastion_core::EngineError>, code: ErrorCode, key: &str) -> String {
    let error = result.expect_err("refused");
    assert_eq!(error.code, code, "{}", error.message);
    // The key is a secret: never in an error text (13).
    for line in key.lines().filter(|line| line.len() > 8 && !line.starts_with("-----")) {
        assert!(!error.message.contains(line), "the key is in the error: {}", error.message);
    }
    error.message
}

/// 7.5: only on the local socket; from a device, nothing changes.
#[test]
fn e717_set_push_key_local_only() {
    let (_dir, paths) = root();
    let key = p256_pem();
    let device = Caller {
        device_id: "11111111-2222-4333-8444-555555555555".into(),
        local: false,
        connection: 2,
        peer_pid: None,
    };
    let message = refused(
        set_push_key(&paths, &device, &set(&key, KEY_ID, TEAM_ID)),
        ErrorCode::FailedPrecondition,
        &key,
    );
    assert_eq!(message, LOCAL_ONLY);
    assert_eq!(LOCAL_ONLY, "Use the tool on the host.");
    assert!(state_files(&paths).is_empty());
    // Not even the removal.
    set_push_key(&paths, &local(), &set(&key, KEY_ID, TEAM_ID)).expect("from the tool");
    let message = refused(set_push_key(&paths, &device, &set("", "", "")), ErrorCode::FailedPrecondition, &key);
    assert_eq!(message, LOCAL_ONLY);
    assert_eq!(state_files(&paths), [IDS_FILE, KEY_FILE]);
}

/// 7.5, 12.4: the two files in the state folder, mode 0600, with the text
/// of the key as given and the IDs as compact JSON; written to a new file
/// and renamed, so nothing else is left; a second key replaces both.
#[test]
fn e717_key_files_mode() {
    let (_dir, paths) = root();
    assert_eq!((KEY_FILE, IDS_FILE), ("apns_key.p8", "apns.json"));
    let key = p256_pem();
    set_push_key(&paths, &local(), &set(&key, KEY_ID, TEAM_ID)).expect("written");
    let key_file = paths.state().join("apns_key.p8");
    let ids_file = paths.state().join("apns.json");
    assert_eq!(std::fs::read_to_string(&key_file).expect("the key file"), key);
    assert_eq!(
        std::fs::read_to_string(&ids_file).expect("the IDs file"),
        r#"{"key_id":"ABCDE12345","team_id":"TEAM123456"}"#
    );
    assert_eq!(mode(&key_file), 0o600);
    assert_eq!(mode(&ids_file), 0o600);
    assert_eq!(state_files(&paths), ["apns.json", "apns_key.p8"], "no file left beside them");

    let other = p256_pem();
    set_push_key(&paths, &local(), &set(&other, "ZZZZZ99999", "0000000000")).expect("replaced");
    assert_eq!(std::fs::read_to_string(&key_file).expect("the key file"), other);
    assert_eq!(
        std::fs::read_to_string(&ids_file).expect("the IDs file"),
        r#"{"key_id":"ZZZZZ99999","team_id":"0000000000"}"#
    );
    assert_eq!(mode(&key_file), 0o600);
    assert_eq!(state_files(&paths), ["apns.json", "apns_key.p8"]);
}

/// 7.5: a key that is not a PKCS#8 P-256 key that `ring` reads, and IDs
/// that are not 10 characters of A-Z 0-9, are refused, and no file changes.
#[test]
fn e717_bad_key_refused() {
    let (_dir, paths) = root();
    let good = p256_pem();
    set_push_key(&paths, &local(), &set(&good, KEY_ID, TEAM_ID)).expect("a good key first");
    let before = std::fs::read(paths.state().join(KEY_FILE)).expect("the key file");

    let rng = SystemRandom::new();
    let p384 = pem(EcdsaKeyPair::generate_pkcs8(&ECDSA_P384_SHA384_FIXED_SIGNING, &rng)
        .expect("P-384")
        .as_ref());
    let ed25519 = pem(Ed25519KeyPair::generate_pkcs8(&rng).expect("Ed25519").as_ref());
    let body_only = good
        .lines()
        .filter(|line| !line.starts_with("-----"))
        .collect::<Vec<_>>()
        .join("\n");
    assert!(good.contains("\nMIG"), "a PKCS#8 document starts with a SEQUENCE");
    let broken = good.replacen("\nMIG", "\nXIG", 1);
    let public = "-----BEGIN PUBLIC KEY-----\nMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE\n-----END PUBLIC KEY-----\n";
    for (what, key) in [
        ("a P-384 key", p384.as_str()),
        ("an Ed25519 key", ed25519.as_str()),
        ("base64 with no PEM lines", body_only.as_str()),
        ("a broken PEM", broken.as_str()),
        ("a public key", public),
        ("text", "not a key"),
    ] {
        let message = refused(
            set_push_key(&paths, &local(), &set(key, KEY_ID, TEAM_ID)),
            ErrorCode::InvalidArgument,
            key,
        );
        assert_eq!(message, NOT_A_KEY, "{what}");
    }
    assert_eq!(NOT_A_KEY, "This is not a push key of Apple.");
    for (key_id, team_id) in [
        ("ABCDE1234", TEAM_ID),
        ("ABCDE123456", TEAM_ID),
        ("abcde12345", TEAM_ID),
        ("ABCDE-1234", TEAM_ID),
        ("", TEAM_ID),
        (KEY_ID, "TEAM12345"),
        (KEY_ID, "TEAM1234567"),
        (KEY_ID, "team123456"),
        (KEY_ID, "TEAM 23456"),
        (KEY_ID, ""),
    ] {
        refused(
            set_push_key(&paths, &local(), &set(&good, key_id, team_id)),
            ErrorCode::InvalidArgument,
            &good,
        );
    }
    assert_eq!(
        std::fs::read(paths.state().join(KEY_FILE)).expect("the key file"),
        before,
        "unchanged"
    );
    assert_eq!(
        std::fs::read_to_string(paths.state().join(IDS_FILE)).expect("the IDs file"),
        r#"{"key_id":"ABCDE12345","team_id":"TEAM123456"}"#
    );
    assert_eq!(state_files(&paths), ["apns.json", "apns_key.p8"]);
}

/// 7.5: an empty key removes both files (push is off), also when there are
/// none, whatever the IDs.
#[test]
fn e717_empty_key_removes() {
    let (_dir, paths) = root();
    set_push_key(&paths, &local(), &set("", "", "")).expect("nothing to remove");
    set_push_key(&paths, &local(), &set(&p256_pem(), KEY_ID, TEAM_ID)).expect("written");
    std::fs::write(paths.state().join("devices.json"), b"{\"version\":1,\"devices\":[]}").expect("another file");
    set_push_key(&paths, &local(), &set("", "bad id", "")).expect("removed");
    assert_eq!(state_files(&paths), ["devices.json"], "only the two files go");
    set_push_key(&paths, &local(), &set("", "", "")).expect("again: safe to repeat");
}

/// A P-256 key: its PEM text and its public key.
fn p256_pair() -> (String, Vec<u8>) {
    let rng = SystemRandom::new();
    let der = EcdsaKeyPair::generate_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, &rng).expect("a P-256 key");
    let pair = EcdsaKeyPair::from_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, der.as_ref(), &rng).expect("reads");
    (pem(der.as_ref()), pair.public_key().as_ref().to_vec())
}

/// No line of the key in `text`.
fn holds_no_key(text: &str, key: &str) {
    for line in key.lines().filter(|line| line.len() > 8 && !line.starts_with("-----")) {
        assert!(!text.contains(line), "the key is in: {text}");
    }
}

/// 7.5: what `set_push_key` wrote, `read_key` reads: the same IDs, and a key
/// that signs as the key that was given (ES256, 64 bytes).
#[test]
fn e717_read_key_round_trip() {
    let (_dir, paths) = root();
    let (key, public) = p256_pair();
    set_push_key(&paths, &local(), &set(&key, KEY_ID, TEAM_ID)).expect("written");
    let read = read_key(&paths.state()).expect("the files read").expect("a key");
    assert_eq!((read.key_id(), read.team_id()), (KEY_ID, TEAM_ID));
    let signature = read.sign(b"header.claims").expect("a signature");
    assert_eq!(signature.len(), 64, "the fixed form of P-256");
    UnparsedPublicKey::new(&ECDSA_P256_SHA256_FIXED, &public)
        .verify(b"header.claims", &signature)
        .expect("signed with the key that was given");
}

/// 7.5: no file is no key; one file alone, a key that does not parse and IDs
/// that do not parse are each an error whose text holds no line of the key.
#[test]
fn e717_read_key_missing_and_broken() {
    let (_dir, paths) = root();
    let state = paths.state();
    assert!(matches!(read_key(&state), Ok(None)), "no folder");
    std::fs::create_dir_all(&state).expect("the folder");
    assert!(matches!(read_key(&state), Ok(None)), "no file");

    let key = p256_pem();
    let ids = format!(r#"{{"key_id":"{KEY_ID}","team_id":"{TEAM_ID}"}}"#);
    let write = |key_text: Option<&str>, ids_text: Option<&str>| {
        for (name, text) in [(KEY_FILE, key_text), (IDS_FILE, ids_text)] {
            let path = state.join(name);
            match text {
                Some(text) => std::fs::write(&path, text).expect("a file"),
                None => {
                    let _ = std::fs::remove_file(&path);
                }
            }
        }
    };
    let broken = key.replacen("\nMIG", "\nXIG", 1);
    let rng = SystemRandom::new();
    let p384 = pem(EcdsaKeyPair::generate_pkcs8(&ECDSA_P384_SHA384_FIXED_SIGNING, &rng)
        .expect("P-384")
        .as_ref());
    let cases: Vec<(&str, Option<&str>, Option<String>, KeyFileError)> = vec![
        ("the key alone", Some(&key), None, KeyFileError::Missing { file: IDS_FILE }),
        ("the IDs alone", None, Some(ids.clone()), KeyFileError::Missing { file: KEY_FILE }),
        ("a broken PEM", Some(&broken), Some(ids.clone()), KeyFileError::NotAKey),
        ("a P-384 key", Some(&p384), Some(ids.clone()), KeyFileError::NotAKey),
        ("IDs that are not JSON", Some(&key), Some("{ half".into()), KeyFileError::BadIds),
        (
            "a key ID of 9",
            Some(&key),
            Some(format!(r#"{{"key_id":"ABCDE1234","team_id":"{TEAM_ID}"}}"#)),
            KeyFileError::BadIds,
        ),
        (
            "no team ID",
            Some(&key),
            Some(format!(r#"{{"key_id":"{KEY_ID}"}}"#)),
            KeyFileError::BadIds,
        ),
    ];
    for (what, key_text, ids_text, want) in cases {
        write(key_text, ids_text.as_deref());
        match read_key(&state) {
            Err(error) => {
                assert_eq!(error, want, "{what}");
                holds_no_key(&error.to_string(), &key);
                holds_no_key(&format!("{error:?}"), &key);
            }
            Ok(got) => panic!("{what}: {got:?}"),
        }
    }
    // A key file that cannot be read (a folder in its place).
    write(None, Some(&ids));
    std::fs::create_dir(state.join(KEY_FILE)).expect("a folder");
    assert!(
        matches!(read_key(&state), Err(KeyFileError::Unreadable { file: KEY_FILE, .. })),
        "a key file that cannot be read"
    );
}

/// 7.5, 13: the `Debug` of a key shows its IDs and no line of the key.
#[test]
fn e717_key_not_in_debug() {
    let (_dir, paths) = root();
    let key = p256_pem();
    set_push_key(&paths, &local(), &set(&key, KEY_ID, TEAM_ID)).expect("written");
    let read = read_key(&paths.state()).expect("the files read").expect("a key");
    let text = format!("{read:?} {read:#?}");
    assert!(text.contains(KEY_ID) && text.contains(TEAM_ID), "{text}");
    holds_no_key(&text, &key);
}

/// 7.5: each file is written to a new file and renamed over the old one, not
/// written in place: a hard link to the old file keeps the old text. The
/// state folder that `set_push_key` makes has mode 0700.
#[test]
fn e717_files_replaced_by_rename() {
    let (dir, paths) = root();
    let first = p256_pem();
    set_push_key(&paths, &local(), &set(&first, KEY_ID, TEAM_ID)).expect("written");
    assert_eq!(mode(&paths.state()), 0o700, "the state folder that it made");
    let old_key = dir.path().join("old_key");
    let old_ids = dir.path().join("old_ids");
    std::fs::hard_link(paths.state().join(KEY_FILE), &old_key).expect("a link to the key file");
    std::fs::hard_link(paths.state().join(IDS_FILE), &old_ids).expect("a link to the IDs file");
    let second = p256_pem();
    set_push_key(&paths, &local(), &set(&second, "ZZZZZ99999", TEAM_ID)).expect("replaced");
    assert_eq!(
        std::fs::read_to_string(&old_key).expect("the old key"),
        first,
        "renamed, not written in place"
    );
    assert_eq!(
        std::fs::read_to_string(&old_ids).expect("the old IDs"),
        format!(r#"{{"key_id":"{KEY_ID}","team_id":"{TEAM_ID}"}}"#)
    );
    assert_eq!(std::fs::read_to_string(paths.state().join(KEY_FILE)).expect("the key"), second);
    assert_eq!(mode(&paths.state().join(KEY_FILE)), 0o600);
}
