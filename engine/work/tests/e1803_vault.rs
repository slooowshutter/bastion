//! Card E1803: the Vault through a real engine (CONTRACTS-18.md section 2).
//! No call leaves this Mac: what the ElevenLabs row does to a running voice
//! agent is seen by a server on this Mac in the place of ElevenLabs.

mod common;
mod support;

use std::os::unix::fs::PermissionsExt;

use bastion_core::limits::{VAULT_KEYS_MAX, VAULT_NAME_MAX_BYTES, VAULT_VALUE_MAX_BYTES};
use bastion_net::devices::{DeviceStore, PairedDevice};
use bastion_protocol::ids::{is_valid_id, new_id};
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_term::registry::Caller;
use bastion_work::talk::TalkSetup;
use serde_json::{Value, json};
use support::http::{HttpServer, Reply};
use support::{P4World, app, cli, connection, local_app, log_capture, log_text};

const EMPTY: &str = "This key is empty.";
const TOO_LONG: &str = "This key is too long.";
const BAD_CHARACTER: &str = "This key has a character that cannot be in a key.";
const NO_NAME: &str = "Give the key a name.";
const NAME_TOO_LONG: &str = "This name is too long.";
const NAME_TAKEN: &str = "A key with this name is in the Vault.";
const FULL: &str = "The Vault is full.";
const NOT_IN_VAULT: &str = "This key is not in the Vault.";
const NOT_ON_A_MAC: &str = "Do this from Bastion on a Mac.";
const NO_AGENT: &str = "Voice has no agent on this host yet. Run: bastion voice key --agent <agent_id>";
const VOICE_OFF: &str = "Voice is off on this host. Run: bastion voice key";

/// The Mac app: a token device of the host's `devices.json` (CONTRACTS-8.md
/// 3.2, an approver that is not `cli`), here over the tailnet.
fn mac(w: &P4World) -> Caller {
    let device_id = new_id();
    DeviceStore::open(&w.paths().devices_file())
        .expect("the devices")
        .issue(&device_id, "MacBook")
        .expect("a token device");
    Caller {
        device_id,
        local: false,
        connection: connection(),
        peer_pid: None,
    }
}

/// A paired iPhone: a keyed device of `devices.json` (CONTRACTS-7.md 12.1),
/// not an approver.
fn phone(w: &P4World) -> Caller {
    let device_id = new_id();
    DeviceStore::open(&w.paths().devices_file())
        .expect("the devices")
        .store_paired(&PairedDevice {
            device_id: device_id.clone(),
            name: "Marc\u{2019}s iPhone".into(),
            kind: pb::DeviceKind::Phone,
            public_key: [vec![4u8], vec![7u8; 64]].concat(),
            paired_ms: 1_794_400_000_000,
            approved_by: bastion_net::devices::CLI_DEVICE_ID.into(),
        })
        .expect("a keyed device");
    Caller {
        device_id,
        local: false,
        connection: connection(),
        peer_pid: None,
    }
}

fn set(key_id: &str, name: &str, value: &str) -> Body {
    Body::SetVaultKey(pb::SetVaultKey {
        key_id: key_id.into(),
        name: name.into(),
        value: value.into(),
    })
}

fn remove(key_id: &str) -> Body {
    Body::RemoveVaultKey(pb::RemoveVaultKey { key_id: key_id.into() })
}

fn list() -> Body {
    Body::ListVault(pb::ListVault {})
}

async fn vault(w: &P4World, caller: &Caller, body: Body) -> pb::Vault {
    match w.exec(caller, body).await {
        Ok(Outcome::Vault(vault)) => vault,
        other => panic!("a vault: {other:?}"),
    }
}

/// A refusal as (code, text).
async fn refusal(w: &P4World, caller: &Caller, body: Body) -> (ErrorCode, String) {
    let error = w.refused(caller, body).await;
    (ErrorCode::try_from(error.code).expect("a code"), error.message)
}

fn row<'a>(vault: &'a pb::Vault, key_id: &str) -> &'a pb::VaultKey {
    vault.keys.iter().find(|key| key.key_id == key_id).expect("the row")
}

fn ids(vault: &pb::Vault) -> Vec<&str> {
    vault.keys.iter().map(|key| key.key_id.as_str()).collect()
}

fn now_ms() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .expect("after 1970")
        .as_millis() as i64
}

fn vault_json(w: &P4World) -> Value {
    serde_json::from_slice(&std::fs::read(w.paths().vault_file()).expect("vault.json")).expect("JSON")
}

/// The voice file that the tool writes: `bastion voice key --agent agent_test`.
async fn voice_key_by_the_tool(w: &P4World, api_key: &str) {
    let body = Body::SetVoiceKey(pb::SetVoiceKey {
        api_key: api_key.into(),
        agent_id: "agent_test".into(),
    });
    assert!(matches!(w.exec(&cli(), body).await, Ok(Outcome::Done(_))), "the first voice key");
}

/// 2.2, `list_vault`: the two built-in rows first, set or not, then the
/// keys of the owner's in the order they were added, masked. Any device but
/// `cli`.
#[tokio::test(flavor = "multi_thread")]
async fn e1803_list_vault_shows_the_built_in_rows_first_then_the_owners_keys_in_order() {
    let w = P4World::new().await;
    let (mac, phone) = (mac(&w), phone(&w));
    let empty = vault(&w, &phone, list()).await;
    assert_eq!(
        empty.keys,
        [
            pb::VaultKey {
                key_id: "x_client_id".into(),
                name: "X".into(),
                r#use: "Bookmarks from X".into(),
                masked: String::new(),
                set_ms: 0,
                builtin: true,
            },
            pb::VaultKey {
                key_id: "elevenlabs".into(),
                name: "ElevenLabs".into(),
                r#use: "Talk, the voice agent".into(),
                masked: String::new(),
                set_ms: 0,
                builtin: true,
            },
        ]
    );

    let before = now_ms();
    let mut added = Vec::new();
    for (name, value) in [
        ("Vercel", "test-vercel-token-Hq8x"),
        ("GitHub", "github_pat_test_Q2mZ"),
        // 15 characters: masked whole.
        ("Supabase", "sbp_test_0d4e15"),
    ] {
        let answer = vault(&w, &mac, set("", name, value)).await;
        added.push(answer.keys.last().expect("the new key").key_id.clone());
    }
    // X set last is still first.
    vault(&w, &mac, set("x_client_id", "", "test-x-client-id-0123")).await;
    let listed = vault(&w, &phone, list()).await;
    let mut order = vec!["x_client_id", "elevenlabs"];
    order.extend(added.iter().map(String::as_str));
    assert_eq!(ids(&listed), order);
    let shown: Vec<(&str, &str, &str, bool)> = listed
        .keys
        .iter()
        .map(|key| (key.name.as_str(), key.r#use.as_str(), key.masked.as_str(), key.builtin))
        .collect();
    assert_eq!(
        shown,
        [
            ("X", "Bookmarks from X", "test••••0123", true),
            ("ElevenLabs", "Talk, the voice agent", "", true),
            ("Vercel", "Added by you", "test••••Hq8x", false),
            ("GitHub", "Added by you", "gith••••Q2mZ", false),
            ("Supabase", "Added by you", "••••", false),
        ]
    );
    let after = now_ms();
    for key in listed.keys.iter().filter(|key| key.key_id != "elevenlabs") {
        assert!((before..=after).contains(&key.set_ms), "{}: {}", key.name, key.set_ms);
    }
    assert_eq!(row(&listed, "elevenlabs").set_ms, 0);
    // The Mac lists it the same.
    assert_eq!(vault(&w, &mac, list()).await, listed);
}

/// 2.1, the row `x_client_id`: kept in `state/vault.json`, in the shape that
/// `vault_value` reads for E1801; a `name` sent with it is ignored.
#[tokio::test(flavor = "multi_thread")]
async fn e1803_the_client_id_of_x_is_kept_in_vault_json() {
    let w = P4World::new().await;
    let mac = mac(&w);
    let answer = vault(&w, &mac, set("x_client_id", "Not a name", "  test-x-client-id\n")).await;
    let x = row(&answer, "x_client_id");
    assert_eq!((x.name.as_str(), x.masked.as_str()), ("X", "test••••t-id"));
    let file = vault_json(&w);
    assert_eq!(
        file,
        json!({"keys": [{"key_id": "x_client_id", "name": "X", "value": "test-x-client-id", "set_ms": x.set_ms}]})
    );
    // Replaced, it stays one entry.
    let answer = vault(&w, &mac, set("x_client_id", "", "test-x-client-id-2")).await;
    assert_eq!(vault_json(&w)["keys"].as_array().expect("keys").len(), 1);
    assert_eq!(vault_json(&w)["keys"][0]["value"], "test-x-client-id-2");
    assert_eq!(row(&answer, "x_client_id").masked, "test••••id-2");
    // The voice file is not touched by it.
    assert!(!w.paths().voice_file().exists());
}

/// 2.1, the row `elevenlabs`: a view on `state/voice.json`, set and removed
/// with the writer of `set_voice_key` and the same effect on the running
/// voice agent, from an approver over the tailnet too (the approver rule
/// replaces `LOCAL_ONLY`). `set_voice_key` keeps its own rules.
#[tokio::test(flavor = "multi_thread")]
async fn e1803_the_elevenlabs_row_is_a_view_on_voice_json() {
    let w = P4World::new().await;
    let (mac, phone) = (mac(&w), phone(&w));
    let elevenlabs = HttpServer::start(|_| Reply::json(&json!({"voices": []}))).await;
    w.engine.set_talk_setup(TalkSetup {
        api: elevenlabs.origin(),
        loopback: true,
        ..TalkSetup::default()
    });
    let key_sent = || {
        let requests = elevenlabs.requests();
        let last = requests.last().expect("a call to ElevenLabs");
        last.header("xi-api-key").expect("the key header").to_string()
    };

    // With no voice file the Vault has no agent to keep: nothing is written.
    let refused = refusal(&w, &mac, set("elevenlabs", "", "test-voice-key-one")).await;
    assert_eq!(refused, (ErrorCode::FailedPrecondition, NO_AGENT.to_string()));
    assert!(!w.paths().voice_file().exists());

    // The tool sets the first key and the agent: the row shows it.
    voice_key_by_the_tool(&w, "test-voice-key-one").await;
    let file = w.paths().voice_file();
    let written = std::fs::metadata(&file).expect("voice.json").modified().expect("mtime");
    let written_ms = written.duration_since(std::time::UNIX_EPOCH).expect("after 1970").as_millis() as i64;
    let listed = vault(&w, &phone, list()).await;
    let voice = row(&listed, "elevenlabs");
    assert_eq!((voice.masked.as_str(), voice.set_ms), ("test••••-one", written_ms));
    assert!(matches!(
        w.exec(&phone, Body::ListVoices(pb::ListVoices {})).await,
        Ok(Outcome::Voices(_))
    ));
    assert_eq!(key_sent(), "test-voice-key-one");

    // The Vault replaces the key and keeps the agent, in a file of mode 0600.
    let answer = vault(&w, &mac, set("elevenlabs", "ignored", " test-voice-key-two\n")).await;
    assert_eq!(row(&answer, "elevenlabs").masked, "test••••-two");
    let stored: Value = serde_json::from_slice(&std::fs::read(&file).expect("voice.json")).expect("JSON");
    assert_eq!(stored, json!({"api_key": "test-voice-key-two", "agent_id": "agent_test"}));
    assert_eq!(std::fs::metadata(&file).expect("voice.json").permissions().mode() & 0o777, 0o600);
    assert!(!w.paths().vault_file().exists(), "the row is not in vault.json");
    // The running engine sends the new key at once.
    assert!(matches!(
        w.exec(&phone, Body::ListVoices(pb::ListVoices {})).await,
        Ok(Outcome::Voices(_))
    ));
    assert_eq!(key_sent(), "test-voice-key-two");

    // A key ElevenLabs cannot get in a header is refused, and nothing changes.
    for value in ["test voice key", "test-clé"] {
        let refused = refusal(&w, &mac, set("elevenlabs", "", value)).await;
        assert_eq!(refused, (ErrorCode::InvalidArgument, BAD_CHARACTER.to_string()), "{value}");
    }
    assert_eq!(
        stored,
        serde_json::from_slice::<Value>(&std::fs::read(&file).expect("voice.json")).expect("JSON")
    );

    // `set_voice_key` keeps its own rules: the tool cannot change the key,
    // a device over the tailnet cannot set it.
    let tool = Body::SetVoiceKey(pb::SetVoiceKey {
        api_key: "test-voice-key-three".into(),
        agent_id: "agent_test".into(),
    });
    let refused = refusal(&w, &cli(), tool.clone()).await;
    assert_eq!(refused.0, ErrorCode::FailedPrecondition);
    assert!(refused.1.starts_with("A voice key is set."), "{}", refused.1);
    assert_eq!(
        refusal(&w, &mac, tool).await,
        (ErrorCode::FailedPrecondition, "Use the tool on the host.".to_string())
    );

    // Removed from the Vault: voice is off, as with no key.
    let answer = vault(&w, &mac, remove("elevenlabs")).await;
    assert_eq!(
        (row(&answer, "elevenlabs").masked.as_str(), row(&answer, "elevenlabs").set_ms),
        ("", 0)
    );
    assert!(!file.exists());
    for body in [Body::StartVoice(pb::StartVoice {}), Body::ListVoices(pb::ListVoices {})] {
        assert_eq!(refusal(&w, &phone, body).await, (ErrorCode::NotFound, VOICE_OFF.to_string()));
    }
    // Removing it again changes nothing; the tool may set a first key again.
    assert_eq!(vault(&w, &mac, remove("elevenlabs")).await, answer);
    voice_key_by_the_tool(&w, "test-voice-key-four").await;
}

/// 2.1, a key of the owner's: a new UUID in lower case, its name, "Added by
/// you", in `state/vault.json`.
#[tokio::test(flavor = "multi_thread")]
async fn e1803_a_key_of_the_owners_gets_a_uuid_its_name_and_its_use() {
    let w = P4World::new().await;
    let mac = mac(&w);
    let answer = vault(&w, &mac, set("", "  OpenRouter \n", "sk-or-v1-test-91ab")).await;
    assert_eq!(answer.keys.len(), 3);
    let key = &answer.keys[2];
    assert!(is_valid_id(&key.key_id), "{}", key.key_id);
    assert_eq!(
        (key.name.as_str(), key.r#use.as_str(), key.masked.as_str(), key.builtin),
        ("OpenRouter", "Added by you", "sk-o••••91ab", false)
    );
    assert_eq!(
        vault_json(&w),
        json!({"keys": [{"key_id": key.key_id, "name": "OpenRouter", "value": "sk-or-v1-test-91ab", "set_ms": key.set_ms}]})
    );
    // Each new key has a UUID of its own.
    let second = vault(&w, &mac, set("", "OpenAI", "test-openai-key")).await;
    assert_ne!(second.keys[3].key_id, key.key_id);
}

/// 2.2, `set_vault_key`: the rules of the value, of the name, of a full
/// Vault, of a replaced key and of an unknown one. A refusal changes nothing.
#[tokio::test(flavor = "multi_thread")]
async fn e1803_set_vault_key_checks_the_value_and_the_name() {
    let w = P4World::new().await;
    let mac = mac(&w);
    let vercel = vault(&w, &mac, set("", "Vercel", "test-vercel-token")).await.keys[2].clone();
    let file = std::fs::read(w.paths().vault_file()).expect("vault.json");

    // The value, for every kind of row.
    let longest = "v".repeat(VAULT_VALUE_MAX_BYTES);
    for key_id in ["x_client_id", "elevenlabs", "", vercel.key_id.as_str()] {
        for (value, text) in [
            ("", EMPTY),
            (" \r\n \n", EMPTY),
            (&format!("{longest}v"), TOO_LONG),
            ("ab\u{7}cd", BAD_CHARACTER),
            ("ab\tcd", BAD_CHARACTER),
            ("ab\ncd", BAD_CHARACTER),
            ("ab\u{85}cd", BAD_CHARACTER),
        ] {
            let refused = refusal(&w, &mac, set(key_id, "Name", value)).await;
            assert_eq!(refused, (ErrorCode::InvalidArgument, text.to_string()), "{key_id:?} {value:?}");
        }
    }
    // A new key: its name.
    let too_long_name = "n".repeat(VAULT_NAME_MAX_BYTES + 1);
    for (name, code, text) in [
        ("", ErrorCode::InvalidArgument, NO_NAME),
        ("  \n", ErrorCode::InvalidArgument, NO_NAME),
        (too_long_name.as_str(), ErrorCode::InvalidArgument, NAME_TOO_LONG),
        ("vercel", ErrorCode::AlreadyExists, NAME_TAKEN),
        (" VERCEL ", ErrorCode::AlreadyExists, NAME_TAKEN),
        ("x", ErrorCode::AlreadyExists, NAME_TAKEN),
        ("elevenLabs", ErrorCode::AlreadyExists, NAME_TAKEN),
    ] {
        let refused = refusal(&w, &mac, set("", name, "test-value")).await;
        assert_eq!(refused, (code, text.to_string()), "{name:?}");
    }
    // An unknown key, a UUID or not.
    for key_id in [new_id(), "not-a-key".to_string()] {
        let refused = refusal(&w, &mac, set(&key_id, "", "test-value")).await;
        assert_eq!(refused, (ErrorCode::NotFound, NOT_IN_VAULT.to_string()));
    }
    assert_eq!(std::fs::read(w.paths().vault_file()).expect("vault.json"), file, "nothing changed");

    // At the edges: the longest value after trimming, the longest name.
    let longest_name = "n".repeat(VAULT_NAME_MAX_BYTES);
    let answer = vault(&w, &mac, set("", &format!(" {longest_name} "), &format!(" \r\n{longest} \n"))).await;
    let edge = answer.keys.last().expect("the new key").clone();
    assert_eq!((edge.name.as_str(), edge.masked.as_str()), (longest_name.as_str(), "vvvv••••vvvv"));
    assert_eq!(vault_json(&w)["keys"][1]["value"], longest.as_str());

    // A stored key: its value replaced, its name kept when none is sent.
    let answer = vault(&w, &mac, set(&vercel.key_id, "", "test-vercel-token-two")).await;
    let replaced = row(&answer, &vercel.key_id);
    assert_eq!((replaced.name.as_str(), replaced.masked.as_str()), ("Vercel", "test••••-two"));
    assert!(replaced.set_ms >= vercel.set_ms);
    // Its name replaced when one is sent: its own name in another case is
    // fine, another key's is not.
    let answer = vault(&w, &mac, set(&vercel.key_id, " VERCEL ", "test-vercel-token-two")).await;
    assert_eq!(row(&answer, &vercel.key_id).name, "VERCEL");
    let refused = refusal(&w, &mac, set(&vercel.key_id, &longest_name.to_uppercase(), "test-value")).await;
    assert_eq!(refused, (ErrorCode::AlreadyExists, NAME_TAKEN.to_string()));
    assert_eq!(
        refusal(&w, &mac, set(&vercel.key_id, &too_long_name, "test-value")).await,
        (ErrorCode::InvalidArgument, NAME_TOO_LONG.to_string())
    );
    // The order of the keys stays the order they were added.
    let listed = vault(&w, &mac, list()).await;
    assert_eq!(ids(&listed)[2..], [vercel.key_id.as_str(), edge.key_id.as_str()]);

    // A full Vault: `VAULT_KEYS_MAX` keys of the owner's, the built-in rows not counted.
    for n in listed.keys.len() - 2..VAULT_KEYS_MAX {
        vault(&w, &mac, set("", &format!("Key {n}"), "test-value")).await;
    }
    let refused = refusal(&w, &mac, set("", "One more", "test-value")).await;
    assert_eq!(refused, (ErrorCode::LimitExceeded, FULL.to_string()));
    let full = vault(&w, &mac, set("x_client_id", "", "test-x-client-id")).await;
    assert_eq!(full.keys.len(), VAULT_KEYS_MAX + 2);
    vault(&w, &mac, set(&vercel.key_id, "", "test-vercel-token-three")).await;
}

/// 2.2, `remove_vault_key`: a built-in row is cleared, a key of the
/// owner's removed, an unknown one `NOT_FOUND`; what is not set changes
/// nothing.
#[tokio::test(flavor = "multi_thread")]
async fn e1803_remove_vault_key_clears_a_built_in_row_and_removes_a_key() {
    let w = P4World::new().await;
    let mac = mac(&w);
    // Nothing set: the answer is the Vault, and no file is made.
    let empty = vault(&w, &mac, list()).await;
    for key_id in ["x_client_id", "elevenlabs"] {
        assert_eq!(vault(&w, &mac, remove(key_id)).await, empty);
    }
    assert!(!w.paths().vault_file().exists());

    vault(&w, &mac, set("x_client_id", "", "test-x-client-id")).await;
    let mut added = Vec::new();
    for name in ["One", "Two", "Three"] {
        added.push(
            vault(&w, &mac, set("", name, "test-value"))
                .await
                .keys
                .last()
                .expect("added")
                .key_id
                .clone(),
        );
    }
    let answer = vault(&w, &mac, remove("x_client_id")).await;
    assert_eq!(
        (row(&answer, "x_client_id").masked.as_str(), row(&answer, "x_client_id").set_ms),
        ("", 0)
    );
    let answer = vault(&w, &mac, remove(&added[1])).await;
    assert_eq!(ids(&answer), ["x_client_id", "elevenlabs", added[0].as_str(), added[2].as_str()]);
    let keys: Vec<Value> = vault_json(&w)["keys"].as_array().expect("keys").clone();
    let stored: Vec<&str> = keys.iter().map(|key| key["key_id"].as_str().expect("an ID")).collect();
    assert_eq!(stored, [added[0].as_str(), added[2].as_str()]);

    for key_id in [added[1].clone(), new_id(), String::new()] {
        let refused = refusal(&w, &mac, remove(&key_id)).await;
        assert_eq!(refused, (ErrorCode::NotFound, NOT_IN_VAULT.to_string()), "{key_id:?}");
    }
    assert_eq!(vault(&w, &mac, remove("x_client_id")).await, answer);
}

/// 2.1: `vault.json` is a new file of mode 0600, renamed; no new file is
/// left beside it, and the state folder keeps its mode.
#[tokio::test(flavor = "multi_thread")]
async fn e1803_vault_json_has_mode_0600_and_no_new_file_is_left() {
    let w = P4World::new().await;
    let mac = mac(&w);
    let state = w.paths().state();
    let state_mode = std::fs::metadata(&state).expect("state").permissions().mode() & 0o777;
    let names = || -> Vec<String> {
        std::fs::read_dir(&state)
            .expect("list")
            .map(|entry| entry.expect("entry").file_name().to_string_lossy().into_owned())
            .filter(|name| name.starts_with("vault"))
            .collect()
    };
    for (key_id, name) in [("x_client_id", ""), ("", "Vercel")] {
        vault(&w, &mac, set(key_id, name, "test-value-0600")).await;
        let mode = std::fs::metadata(w.paths().vault_file()).expect("vault.json").permissions().mode() & 0o777;
        assert_eq!(mode, 0o600);
        assert_eq!(names(), ["vault.json"]);
    }
    vault(&w, &mac, remove("x_client_id")).await;
    assert_eq!(names(), ["vault.json"]);
    assert_eq!(std::fs::metadata(&state).expect("state").permissions().mode() & 0o777, state_mode);
}

/// 2.1: a file that does not parse is moved aside as
/// `vault.json.broken-<ms>` (`-<n>` added when that name is taken, so an
/// earlier one is never replaced), the log names it and never holds a byte
/// of it, and the Vault starts empty.
#[tokio::test(flavor = "multi_thread")]
async fn e1803_a_broken_vault_file_is_moved_aside_and_the_vault_starts_empty() {
    log_capture();
    let w = P4World::new().await;
    let mac = mac(&w);
    let marker = format!("test-broken-{}", new_id());
    let state = w.paths().state();
    let broken = || -> Vec<std::path::PathBuf> {
        std::fs::read_dir(&state)
            .expect("list")
            .map(|entry| entry.expect("entry").path())
            .filter(|path| {
                path.file_name()
                    .is_some_and(|name| name.to_string_lossy().starts_with("vault.json.broken-"))
            })
            .collect()
    };
    let wrong_shape = json!({"keys": [{"key_id": "x_client_id", "value": marker}]}).to_string();
    let mut texts = vec![format!(r#"{{"keys":[{{"value":"{marker}""#), wrong_shape];
    // Several in a row, most in the same ms.
    texts.extend((0..4).map(|n| format!("{marker} broken {n}")));
    let before = now_ms();
    for (n, text) in texts.iter().enumerate() {
        std::fs::write(w.paths().vault_file(), text).expect("write");
        let listed = vault(&w, &mac, list()).await;
        assert!(listed.keys.iter().all(|key| key.masked.is_empty()), "{listed:?}");
        assert_eq!(listed.keys.len(), 2);
        assert!(!w.paths().vault_file().exists());
        assert_eq!(broken().len(), n + 1);
    }
    let after = now_ms();
    let aside = broken();
    let mut kept: Vec<String> = aside.iter().map(|path| std::fs::read_to_string(path).expect("read")).collect();
    kept.sort();
    let mut written = texts.clone();
    written.sort();
    assert_eq!(kept, written, "each file kept as it was, none replaced");
    for path in &aside {
        let name = path.file_name().expect("a name").to_string_lossy().into_owned();
        let ms: i64 = name["vault.json.broken-".len()..]
            .split('-')
            .next()
            .expect("ms")
            .parse()
            .expect("a number");
        assert!((before..=after).contains(&ms), "{name}");
        assert!(log_text().contains(&path.display().to_string()), "the log names {name}");
    }
    assert!(!log_text().contains(&marker), "no byte of the file in the log");
    // The Vault works again from empty.
    let answer = vault(&w, &mac, set("x_client_id", "", "test-x-client-id")).await;
    assert_eq!(row(&answer, "x_client_id").masked, "test••••t-id");
    assert_eq!(vault_json(&w)["keys"][0]["value"], "test-x-client-id");
}

/// 2.2: the ElevenLabs row never waits on `vault.json`: a broken one is
/// moved aside as for any command, and one that cannot be read at all
/// leaves its error in the answer while voice is still set or turned off.
#[tokio::test(flavor = "multi_thread")]
async fn e1803_voice_is_set_and_turned_off_whatever_vault_json_holds() {
    let w = P4World::new().await;
    let mac = mac(&w);
    voice_key_by_the_tool(&w, "test-voice-key-one").await;
    let file = w.paths().voice_file();

    std::fs::write(w.paths().vault_file(), "not JSON").expect("write");
    let answer = vault(&w, &mac, remove("elevenlabs")).await;
    assert_eq!(row(&answer, "elevenlabs").masked, "");
    assert!(!file.exists(), "voice is off");

    // A `vault.json` that cannot be read (a folder in its place).
    voice_key_by_the_tool(&w, "test-voice-key-one").await;
    std::fs::create_dir(w.paths().vault_file()).expect("a folder");
    let refused = refusal(&w, &mac, set("elevenlabs", "", "test-voice-key-two")).await;
    assert_eq!(refused.0, ErrorCode::Internal);
    assert!(refused.1.starts_with("cannot read "), "{}", refused.1);
    let stored: Value = serde_json::from_slice(&std::fs::read(&file).expect("voice.json")).expect("JSON");
    assert_eq!(stored["api_key"], "test-voice-key-two", "the key is set all the same");
    let refused = refusal(&w, &mac, remove("elevenlabs")).await;
    assert_eq!(refused.0, ErrorCode::Internal);
    assert!(!file.exists(), "voice is off all the same");
}

/// 2.1: a value is never in an answer, in an error (its text or its debug
/// print), or in the log.
#[tokio::test(flavor = "multi_thread")]
async fn e1803_a_value_is_never_in_an_answer_an_error_or_the_log() {
    log_capture();
    let w = P4World::new().await;
    let mac = mac(&w);
    let marker = format!("test-marker-{}", new_id());
    voice_key_by_the_tool(&w, "test-voice-key").await;
    let added = vault(&w, &mac, set("", "Marker", &marker)).await.keys[2].key_id.clone();
    let too_long = marker.repeat(VAULT_VALUE_MAX_BYTES / marker.len() + 1);
    let mut asked = vec![
        set("x_client_id", "", &marker),
        set("elevenlabs", "", &marker),
        set(&added, "", &marker),
        list(),
        // Refusals of commands that hold the value.
        set("", "Marker", &marker),
        set("", "", &marker),
        set(&new_id(), "", &marker),
        set("elevenlabs", "", &format!("{marker} with a space")),
        set("", "Other", &format!("{marker}\u{7}")),
        set("", "Other", &too_long),
        remove(&added),
        remove("elevenlabs"),
        remove("x_client_id"),
    ]
    .into_iter()
    .map(|body| (mac.clone(), body))
    .collect::<Vec<_>>();
    // Refused by the guard.
    asked.push((cli(), set("", "Other", &marker)));
    asked.push((app(), set("", "Other", &marker)));
    for (caller, body) in asked {
        let outcome = w.exec(&caller, body).await;
        if let Err(error) = &outcome {
            assert!(!error.message.contains(&marker), "{}", error.message);
        }
        let printed = format!("{outcome:?}");
        assert!(!printed.contains(&marker), "{printed}");
    }
    assert!(!log_text().contains(&marker), "the value is not in the log");
}

/// 2.1: the debug print of the command `set_vault_key` holds the length of
/// the value, never the value, as the one of `set_mcp_secret` does
/// (CONTRACTS-4.md section 3).
#[test]
fn e1803_the_debug_print_of_set_vault_key_hides_the_value() {
    let marker = format!("test-marker-{}", new_id());
    let command = pb::Command {
        command_id: new_id(),
        body: Some(set("", "Marker", &marker)),
    };
    let printed = format!("{command:?}");
    assert!(printed.contains("Marker"), "{printed}");
    assert!(!printed.contains(&marker), "{printed}");
}

/// The approver rule: `cli` is refused the three commands, and nothing is
/// written.
#[tokio::test(flavor = "multi_thread")]
async fn e1803_cli_is_refused_the_three_commands() {
    let w = P4World::new().await;
    for body in [
        list(),
        set("x_client_id", "", "test-x-client-id"),
        set("", "Name", "test-value"),
        remove("x_client_id"),
    ] {
        let refused = refusal(&w, &cli(), body.clone()).await;
        assert_eq!(refused, (ErrorCode::FailedPrecondition, "Use the app.".to_string()), "{body:?}");
    }
    assert!(!w.paths().vault_file().exists());
}

/// The approver rule: a phone lists the Vault and may neither set nor
/// remove a key; neither may a device that is not an approver on the local
/// socket. The Mac app, a token device, may on both ways in.
#[tokio::test(flavor = "multi_thread")]
async fn e1803_a_phone_lists_the_vault_and_may_not_change_it() {
    let w = P4World::new().await;
    let mac = mac(&w);
    vault(&w, &mac, set("x_client_id", "", "test-x-client-id")).await;
    let phone = phone(&w);
    let listed = vault(&w, &phone, list()).await;
    assert_eq!(row(&listed, "x_client_id").masked, "test••••t-id");
    for caller in [phone, app(), local_app()] {
        for body in [
            set("x_client_id", "", "other-x-client-id"),
            set("", "Name", "test-value"),
            remove("x_client_id"),
        ] {
            let refused = refusal(&w, &caller, body.clone()).await;
            assert_eq!(refused, (ErrorCode::FailedPrecondition, NOT_ON_A_MAC.to_string()), "{body:?}");
        }
    }
    assert_eq!(vault(&w, &mac, list()).await, listed, "nothing changed");
    // The Mac app on the local socket.
    let local_mac = Caller {
        local: true,
        connection: connection(),
        ..mac
    };
    let answer = vault(&w, &local_mac, set("", "Name", "test-value")).await;
    assert_eq!(answer.keys.len(), 3);
    vault(&w, &local_mac, remove("x_client_id")).await;
}

#[test]
fn e1803_the_three_commands_need_protocol_2() {
    for body in [list(), set("", "", ""), remove("")] {
        let command = pb::Command {
            command_id: new_id(),
            body: Some(body),
        };
        let error = bastion_net::version::check_command(1, &command).expect_err("version 1");
        assert_eq!(
            (error.code, error.message.as_str()),
            (ErrorCode::InvalidArgument, "This command needs protocol 2.")
        );
        assert!(bastion_net::version::check_command(2, &command).is_ok());
    }
}
