//! Acceptance tests of card E708: the sender to Apple (CONTRACTS-7.md 7.3):
//! the token of Apple, the arguments and the standard input of `curl`, and
//! what the host does with each answer. The key of Apple is made by `ring`
//! in the test and written in the two files of 7.5; the clock is one that
//! the test moves.
//!
//! Two kinds of `curl`: a script of the test that records its arguments and
//! its standard input and prints what the test set (so the exact bytes are
//! checked, with no network), and, in the tests named `e708_curl_`, the real
//! `/usr/bin/curl` against the fake of Apple (`support/fake_apns.rs`). A
//! builder's sandbox blocks `curl`, so its gate leaves the `e708_curl_` tests
//! out; the lead's gate runs them (decision D40).
//!
//! The key files are read by `push_key::read_key` of card E717: these tests
//! need E717 built (CONTRACTS-7.md 15.1: E708 needs E717). The log lines are
//! checked in `e708_logs.rs`, a test binary of its own.

#[path = "support/fake_apns.rs"]
mod fake_apns;

use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use base64::Engine as _;
use base64::engine::general_purpose::{STANDARD, URL_SAFE_NO_PAD};
use bastion_core::limits::{APNS_TIMEOUT, APNS_TOKEN_REFRESH, PUSH_EXPIRY};
use bastion_net::devices::{CLI_DEVICE_ID, DeviceStore, PairedDevice};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_store::{SharedStore, Store};
use bastion_term::registry::Caller;
use bastion_work::apns::{ApnsClock, ApnsSender, ApnsUrls, curl_args, curl_config, provider_token, read_answer};
use bastion_work::push::{Notification, NotifyKind};
use bastion_work::push_key::read_key;
use bastion_work::push_rows::{Push, PushAnswer, PushError, PushSender, PushState, deliver, register_push};
use fake_apns::FakeApns;
use ring::rand::SystemRandom;
use ring::signature::{ECDSA_P256_SHA256_FIXED, ECDSA_P256_SHA256_FIXED_SIGNING, EcdsaKeyPair, KeyPair, UnparsedPublicKey};

const KEY_ID: &str = "ABCDE12345";
const TEAM_ID: &str = "TEAM123456";
const TOPIC: &str = "com.marclamy.bastion";
/// A time of the clock of the tests: 2026-11-11.
const NOW: u64 = 1_794_400_000;

/// A key of Apple: its PEM text (the `.p8` file) and its public key.
struct AppleKey {
    pem: String,
    public: Vec<u8>,
}

fn apple_key() -> AppleKey {
    let rng = SystemRandom::new();
    let der = EcdsaKeyPair::generate_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, &rng).expect("a P-256 key");
    let pair = EcdsaKeyPair::from_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, der.as_ref(), &rng).expect("reads");
    let text = STANDARD.encode(der.as_ref());
    let lines: Vec<&str> = text
        .as_bytes()
        .chunks(64)
        .map(|line| std::str::from_utf8(line).expect("base64"))
        .collect();
    AppleKey {
        pem: format!("-----BEGIN PRIVATE KEY-----\n{}\n-----END PRIVATE KEY-----\n", lines.join("\n")),
        public: pair.public_key().as_ref().to_vec(),
    }
}

/// The two files of 7.5 in `dir`, as `set_push_key` writes them.
fn write_key(dir: &Path, key: &AppleKey) {
    std::fs::create_dir_all(dir).expect("the folder");
    let key_file = dir.join("apns_key.p8");
    let ids_file = dir.join("apns.json");
    std::fs::write(&key_file, &key.pem).expect("the key file");
    std::fs::write(&ids_file, format!(r#"{{"key_id":"{KEY_ID}","team_id":"{TEAM_ID}"}}"#)).expect("the IDs file");
    for file in [key_file, ids_file] {
        std::fs::set_permissions(file, std::fs::Permissions::from_mode(0o600)).expect("mode");
    }
}

/// Checks a token of Apple: the header and the claims, byte for byte, and
/// the signature with the public key. Returns its `iat`.
fn check_token(token: &str, public: &[u8]) -> u64 {
    let parts: Vec<&str> = token.split('.').collect();
    assert_eq!(parts.len(), 3, "{token}");
    for part in &parts {
        assert!(
            part.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_'),
            "base64url with no padding: {part}"
        );
    }
    let header = URL_SAFE_NO_PAD.decode(parts[0]).expect("the header");
    assert_eq!(header, format!(r#"{{"alg":"ES256","kid":"{KEY_ID}"}}"#).as_bytes());
    let claims = String::from_utf8(URL_SAFE_NO_PAD.decode(parts[1]).expect("the claims")).expect("UTF-8");
    let iat = claims
        .strip_prefix(&format!(r#"{{"iss":"{TEAM_ID}","iat":"#))
        .and_then(|rest| rest.strip_suffix('}'))
        .unwrap_or_else(|| panic!("the claims: {claims}"));
    let iat: u64 = iat.parse().expect("seconds");
    let signature = URL_SAFE_NO_PAD.decode(parts[2]).expect("the signature");
    assert_eq!(signature.len(), 64, "the fixed form of P-256");
    UnparsedPublicKey::new(&ECDSA_P256_SHA256_FIXED, public)
        .verify(format!("{}.{}", parts[0], parts[1]).as_bytes(), &signature)
        .expect("the signature holds");
    iat
}

/// A clock that the test moves, in seconds since 1970.
fn clock(start: u64) -> (Arc<AtomicU64>, ApnsClock) {
    let now = Arc::new(AtomicU64::new(start));
    let read = now.clone();
    (now, Arc::new(move || read.load(Ordering::SeqCst)))
}

fn device_token(n: u8) -> String {
    format!("{n:02x}").repeat(32)
}

fn push(token: &str, environment: pb::PushEnvironment) -> Push {
    let chat = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee";
    Push {
        device_id: "11111111-2222-4333-8444-555555555555".into(),
        token: token.into(),
        environment,
        topic: TOPIC.into(),
        collapse_id: format!("{chat}:needsYou"),
        payload: format!(
            r#"{{"aps":{{"alert":{{"title":"caracas","body":"Asks to use Bash"}},"sound":"default","thread-id":"{chat}","category":"PW_DENY_ONLY"}},"pw":{{"v":1,"h":"h","c":"{chat}","k":"needsYou","r":"req-1"}}}}"#
        ),
    }
}

fn urls(production: &str, sandbox: &str) -> ApnsUrls {
    ApnsUrls {
        production: production.into(),
        sandbox: sandbox.into(),
    }
}

/// A `curl` of the test: a script that records its arguments and its
/// standard input for each run (`args.<n>`, `stdin.<n>`), and prints
/// `reply.<n>`, else `reply`, else an empty body and 200; with the status of
/// exit of the file `exit`, and the text of `stderr` on its standard error.
struct FakeCurl {
    dir: tempfile::TempDir,
}

impl FakeCurl {
    fn new() -> FakeCurl {
        let dir = tempfile::Builder::new().prefix("pw708").tempdir_in("/tmp").expect("temp dir");
        let d = dir.path().display();
        let script = format!(
            r#"#!/bin/sh
d='{d}'
n=$(( $(cat "$d/count" 2>/dev/null || echo 0) + 1 ))
echo "$n" > "$d/count"
for a in "$@"; do printf '%s\n' "$a"; done > "$d/args.$n"
cat > "$d/stdin.$n"
if [ -f "$d/stderr" ]; then cat "$d/stderr" >&2; fi
if [ -f "$d/reply.$n" ]; then cat "$d/reply.$n"; elif [ -f "$d/reply" ]; then cat "$d/reply"; else printf '\n200'; fi
exit "$(cat "$d/exit" 2>/dev/null || echo 0)"
"#
        );
        let path = dir.path().join("fake-curl");
        std::fs::write(&path, script).expect("the script");
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o755)).expect("mode");
        FakeCurl { dir }
    }

    fn path(&self) -> PathBuf {
        self.dir.path().join("fake-curl")
    }

    /// The key folder of the sender, beside the script.
    fn keys(&self) -> PathBuf {
        self.dir.path().join("state")
    }

    /// What every run prints from now on: Apple's body, a line end, the status.
    fn reply(&self, body: &str, status: u16) {
        std::fs::write(self.dir.path().join("reply"), format!("{body}\n{status}")).expect("reply");
    }

    /// What run `n` (from 1) prints.
    fn reply_of(&self, n: usize, body: &str, status: u16) {
        std::fs::write(self.dir.path().join(format!("reply.{n}")), format!("{body}\n{status}")).expect("reply");
    }

    fn fail(&self, code: i32, stderr: &str) {
        std::fs::write(self.dir.path().join("exit"), code.to_string()).expect("exit");
        std::fs::write(self.dir.path().join("stderr"), stderr).expect("stderr");
    }

    fn runs(&self) -> usize {
        std::fs::read_to_string(self.dir.path().join("count"))
            .map(|text| text.trim().parse().expect("a count"))
            .unwrap_or(0)
    }

    fn args(&self, n: usize) -> Vec<String> {
        let text = std::fs::read_to_string(self.dir.path().join(format!("args.{n}"))).expect("the arguments");
        text.lines().map(str::to_string).collect()
    }

    fn stdin(&self, n: usize) -> String {
        std::fs::read_to_string(self.dir.path().join(format!("stdin.{n}"))).expect("the standard input")
    }

    /// The token of Apple of run `n`, from its config.
    fn bearer(&self, n: usize) -> String {
        bearer_of(&self.stdin(n))
    }
}

fn bearer_of(config: &str) -> String {
    config
        .lines()
        .find_map(|line| line.strip_prefix(r#"header = "authorization: bearer "#))
        .and_then(|rest| rest.strip_suffix('"'))
        .unwrap_or_else(|| panic!("no token of Apple in: {config}"))
        .to_string()
}

/// A sender with the script, a key, and the clock at `NOW`.
fn sender(curl: &FakeCurl, base: &str, key: Option<&AppleKey>) -> (ApnsSender, Arc<AtomicU64>) {
    if let Some(key) = key {
        write_key(&curl.keys(), key);
    }
    let (now, read) = clock(NOW);
    let sender = ApnsSender::new(urls(base, &format!("{base}/sandbox")), curl.keys(), curl.path(), APNS_TIMEOUT).with_clock(read);
    sender.load_key();
    (sender, now)
}

const BASE: &str = "http://apple.test";

/// 7.3: the two addresses of Apple.
#[test]
fn e708_apple_urls() {
    assert_eq!(
        ApnsUrls::apple(),
        urls("https://api.push.apple.com", "https://api.sandbox.push.apple.com")
    );
}

/// 7.3: the token of Apple: the header and the claims as base64url with no
/// padding, signed with ES256 in the fixed form of 64 bytes, with the key
/// that `read_key` read from the two files.
#[test]
fn e708_token_form() {
    let key = apple_key();
    let dir = tempfile::tempdir().expect("temp dir");
    write_key(dir.path(), &key);
    let read = read_key(dir.path()).expect("the files read").expect("a key");
    let token = provider_token(&read, NOW).expect("a token");
    assert_eq!(check_token(&token, &key.public), NOW);
    assert_eq!(
        check_token(&provider_token(&read, NOW + 61).expect("a token"), &key.public),
        NOW + 61
    );
}

/// 7.3: the arguments of `curl`, in their order, with `--http2` only for an
/// `https` URL. No URL, header or token among them.
#[test]
fn e708_arguments_hold_no_secret() {
    let plain: Vec<String> = [
        "-q",
        "--silent",
        "--show-error",
        "--config",
        "-",
        "--max-time",
        "10",
        "--write-out",
        "\\n%{http_code}",
    ]
    .map(String::from)
    .to_vec();
    assert_eq!(APNS_TIMEOUT, Duration::from_secs(10));
    assert_eq!(curl_args(false, APNS_TIMEOUT), plain);
    let mut https = plain.clone();
    https.push("--http2".into());
    assert_eq!(curl_args(true, APNS_TIMEOUT), https);
    assert_eq!(curl_args(false, Duration::from_secs(1))[6], "1");
}

/// 7.3: the config on the standard input of `curl`, line for line, with the
/// quoting of curl: a backslash before each `"` and each `\`.
#[test]
fn e708_config_quoting() {
    let token = device_token(0xab);
    let push = push(&token, pb::PushEnvironment::Production);
    let config = curl_config(BASE, "h.c.s", &push, NOW + 3_600);
    let body = push.payload.replace('\\', "\\\\").replace('"', "\\\"");
    assert_eq!(
        config,
        format!(
            "url = \"{BASE}/3/device/{token}\"\n\
             header = \"authorization: bearer h.c.s\"\n\
             header = \"apns-topic: com.marclamy.bastion\"\n\
             header = \"apns-push-type: alert\"\n\
             header = \"apns-priority: 10\"\n\
             header = \"apns-expiration: {}\"\n\
             header = \"apns-collapse-id: aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee:needsYou\"\n\
             data-raw = \"{body}\"\n",
            NOW + 3_600
        )
    );
    // A backslash and a quote: each gets a backslash before it.
    let mut odd = push.clone();
    odd.payload = r#"x"y\z"#.into();
    let config = curl_config(BASE, "t", &odd, 1);
    assert!(config.ends_with("data-raw = \"x\\\"y\\\\z\"\n"), "{config}");
    assert_eq!(config.lines().count(), 8, "no line end inside a value");
}

/// 7.3: the standard output of `curl`: the text after the last line end is
/// the status, the text before it the body, with its `reason`.
#[test]
fn e708_answer_reading() {
    assert_eq!(read_answer(b"\n200"), Some((200, String::new())));
    assert_eq!(
        read_answer(b"{\"reason\":\"BadDeviceToken\"}\n400"),
        Some((400, "BadDeviceToken".into()))
    );
    assert_eq!(
        read_answer(b"{\"reason\":\"Unregistered\",\"timestamp\":1}\n410"),
        Some((410, "Unregistered".into()))
    );
    assert_eq!(read_answer(b"line one\nline two\n500"), Some((500, String::new())));
    assert_eq!(read_answer(b"{\"other\":1}\n403"), Some((403, String::new())));
    for bad in [&b""[..], b"200", b"\n", b"\nabc", b"{}\n20x"] {
        assert_eq!(read_answer(bad), None, "{}", String::from_utf8_lossy(bad));
    }
}

/// 7.3: one run of `curl` for a push: its arguments are those of
/// `curl_args`, and everything else is on its standard input, as
/// `curl_config` writes it with a token of Apple of now and an expiration
/// of now + `PUSH_EXPIRY`.
#[tokio::test]
async fn e708_sender_runs_curl_with_config_on_stdin() {
    let curl = FakeCurl::new();
    let key = apple_key();
    let (sender, _now) = sender(&curl, BASE, Some(&key));
    let token = device_token(1);
    let push = push(&token, pb::PushEnvironment::Production);
    assert_eq!(sender.send(push.clone()).await, Ok(PushAnswer::Sent));
    assert_eq!(curl.runs(), 1);
    assert_eq!(curl.args(1), curl_args(false, APNS_TIMEOUT));
    let bearer = curl.bearer(1);
    assert_eq!(check_token(&bearer, &key.public), NOW);
    assert_eq!(curl.stdin(1), curl_config(BASE, &bearer, &push, NOW + PUSH_EXPIRY.as_secs()));
    let args = curl.args(1).join(" ");
    assert!(
        !args.contains(&token) && !args.contains(&bearer) && !args.contains("BEGIN"),
        "{args}"
    );

    // SANDBOX goes to the other address.
    let sandbox = self::push(&token, pb::PushEnvironment::Sandbox);
    assert_eq!(sender.send(sandbox).await, Ok(PushAnswer::Sent));
    assert!(
        curl.stdin(2).starts_with(&format!("url = \"{BASE}/sandbox/3/device/{token}\"\n")),
        "{}",
        curl.stdin(2)
    );
}

/// 7.3: `--http2` for an `https` address, so curl asks for `h2`.
#[tokio::test]
async fn e708_https_asks_for_http2() {
    let curl = FakeCurl::new();
    let (sender, _now) = sender(&curl, "https://apple.test", Some(&apple_key()));
    assert_eq!(
        sender.send(push(&device_token(1), pb::PushEnvironment::Production)).await,
        Ok(PushAnswer::Sent)
    );
    assert_eq!(curl.args(1), curl_args(true, APNS_TIMEOUT));
    assert_eq!(curl.args(1).last().map(String::as_str), Some("--http2"));
}

/// 7.3: the token of Apple is made again when it is `APNS_TOKEN_REFRESH`
/// old, and not before; the expiration follows the clock.
#[tokio::test]
async fn e708_token_made_again_after_refresh() {
    let curl = FakeCurl::new();
    let key = apple_key();
    let (sender, now) = sender(&curl, BASE, Some(&key));
    let one = push(&device_token(1), pb::PushEnvironment::Production);
    assert_eq!(sender.send(one.clone()).await, Ok(PushAnswer::Sent));
    let refresh = APNS_TOKEN_REFRESH.as_secs();
    now.store(NOW + refresh - 1, Ordering::SeqCst);
    assert_eq!(sender.send(one.clone()).await, Ok(PushAnswer::Sent));
    assert_eq!(curl.bearer(2), curl.bearer(1), "the same token before the refresh");
    assert!(
        curl.stdin(2)
            .contains(&format!("apns-expiration: {}\"", NOW + refresh - 1 + PUSH_EXPIRY.as_secs()))
    );
    now.store(NOW + refresh, Ordering::SeqCst);
    assert_eq!(sender.send(one).await, Ok(PushAnswer::Sent));
    assert_ne!(curl.bearer(3), curl.bearer(1));
    assert_eq!(check_token(&curl.bearer(3), &key.public), NOW + refresh);
}

/// 7.3, 7.5: with no key, or one that does not parse, nothing is sent and no
/// process runs; `load_key` after the files are written turns push on.
#[tokio::test]
async fn e708_no_key_sends_nothing() {
    let curl = FakeCurl::new();
    let one = push(&device_token(1), pb::PushEnvironment::Production);
    // Before any `load_key`: no key.
    let (read_now, read) = clock(NOW);
    drop(read_now);
    let fresh = ApnsSender::new(urls(BASE, BASE), curl.keys(), curl.path(), APNS_TIMEOUT).with_clock(read);
    assert_eq!(fresh.send(one.clone()).await, Err(PushError::NoKey));
    let (sender, _now) = sender(&curl, BASE, None);
    assert_eq!(sender.send(one.clone()).await, Err(PushError::NoKey));
    // A key file that does not parse.
    std::fs::create_dir_all(curl.keys()).expect("the folder");
    std::fs::write(curl.keys().join("apns_key.p8"), "not a key").expect("a bad key");
    std::fs::write(
        curl.keys().join("apns.json"),
        format!(r#"{{"key_id":"{KEY_ID}","team_id":"{TEAM_ID}"}}"#),
    )
    .expect("IDs");
    sender.load_key();
    assert_eq!(sender.send(one.clone()).await, Err(PushError::NoKey));
    // A good key with no IDs file.
    let key = apple_key();
    write_key(&curl.keys(), &key);
    std::fs::remove_file(curl.keys().join("apns.json")).expect("remove");
    sender.load_key();
    assert_eq!(sender.send(one.clone()).await, Err(PushError::NoKey));
    assert_eq!(curl.runs(), 0, "no process without a key");
    // Both files: push is on.
    write_key(&curl.keys(), &key);
    sender.load_key();
    assert_eq!(sender.send(one).await, Ok(PushAnswer::Sent));
    assert_eq!(curl.runs(), 1);
}

/// 7.3, "Answers": what each answer of Apple is for the host.
#[tokio::test]
async fn e708_answers() {
    let curl = FakeCurl::new();
    let (sender, _now) = sender(&curl, BASE, Some(&apple_key()));
    let one = push(&device_token(1), pb::PushEnvironment::Production);
    for (body, status, answer) in [
        ("", 200, Ok(PushAnswer::Sent)),
        (r#"{"reason":"Unregistered"}"#, 410, Ok(PushAnswer::Gone)),
        (r#"{"reason":"BadDeviceToken"}"#, 400, Ok(PushAnswer::Gone)),
        (
            r#"{"reason":"BadCollapseId"}"#,
            400,
            Err(PushError::Refused {
                status: 400,
                reason: "BadCollapseId".into(),
            }),
        ),
        (
            r#"{"reason":"TooManyRequests"}"#,
            429,
            Err(PushError::Refused {
                status: 429,
                reason: "TooManyRequests".into(),
            }),
        ),
        (
            "",
            500,
            Err(PushError::Refused {
                status: 500,
                reason: String::new(),
            }),
        ),
    ] {
        curl.reply(body, status);
        assert_eq!(sender.send(one.clone()).await, answer, "{status} {body}");
    }
    assert_eq!(curl.runs(), 6, "no retry");
    // An output that does not read.
    std::fs::write(curl.dir.path().join("reply"), "no status").expect("reply");
    assert!(matches!(sender.send(one.clone()).await, Err(PushError::Connection(_))));
    // A status of exit that is not 0: its number in brackets and the host,
    // never the rest of standard error.
    curl.fail(7, "curl: (7) Failed to connect to apple.test port 443 after 0 ms: REST-OF-THE-TEXT");
    match sender.send(one).await {
        Err(PushError::Connection(cause)) => {
            assert!(cause.contains("(7)") && cause.contains("apple.test"), "{cause}");
            assert!(!cause.contains("REST-OF-THE-TEXT"), "{cause}");
        }
        other => panic!("{other:?}"),
    }
}

/// 7.3: an expired token of Apple is made again once and the push is sent
/// once more; a second expiry is a refusal of the key.
#[tokio::test]
async fn e708_expired_token_made_again() {
    let curl = FakeCurl::new();
    let key = apple_key();
    let (sender, _now) = sender(&curl, BASE, Some(&key));
    let one = push(&device_token(1), pb::PushEnvironment::Production);
    curl.reply_of(1, r#"{"reason":"ExpiredProviderToken"}"#, 403);
    curl.reply_of(2, "", 200);
    assert_eq!(sender.send(one.clone()).await, Ok(PushAnswer::Sent));
    assert_eq!(curl.runs(), 2);
    assert_ne!(curl.bearer(2), curl.bearer(1), "a new token of Apple");
    check_token(&curl.bearer(2), &key.public);
    assert_eq!(curl.stdin(2), curl_config(BASE, &curl.bearer(2), &one, NOW + PUSH_EXPIRY.as_secs()));
    // The new token is kept for the next push.
    curl.reply_of(3, "", 200);
    assert_eq!(sender.send(one.clone()).await, Ok(PushAnswer::Sent));
    assert_eq!(curl.bearer(3), curl.bearer(2));

    // Expired twice: the key is refused, and nothing more runs.
    curl.reply_of(4, r#"{"reason":"ExpiredProviderToken"}"#, 403);
    curl.reply_of(5, r#"{"reason":"ExpiredProviderToken"}"#, 403);
    let refused = Err(PushError::KeyRefused {
        reason: "ExpiredProviderToken".into(),
    });
    assert_eq!(sender.send(one.clone()).await, refused);
    assert_eq!(curl.runs(), 5, "one retry only");
    assert_eq!(sender.send(one).await, refused);
    assert_eq!(curl.runs(), 5);
}

/// 7.3: any other 403 refuses the key: no push runs a process until the key
/// is read again.
#[tokio::test]
async fn e708_refused_key_stops() {
    let curl = FakeCurl::new();
    let (sender, _now) = sender(&curl, BASE, Some(&apple_key()));
    let one = push(&device_token(1), pb::PushEnvironment::Production);
    curl.reply(r#"{"reason":"InvalidProviderToken"}"#, 403);
    let refused = Err(PushError::KeyRefused {
        reason: "InvalidProviderToken".into(),
    });
    assert_eq!(sender.send(one.clone()).await, refused);
    assert_eq!(sender.send(push(&device_token(2), pb::PushEnvironment::Sandbox)).await, refused);
    assert_eq!(curl.runs(), 1, "no second run");
    // The owner gives a key again (`set_push_key`): the sender tries again.
    write_key(&curl.keys(), &apple_key());
    sender.load_key();
    curl.reply("", 200);
    assert_eq!(sender.send(one).await, Ok(PushAnswer::Sent));
    assert_eq!(curl.runs(), 2);
}

/// A sender of the real `/usr/bin/curl` to the fake of Apple.
fn real_sender(fake_origin: &str, keys: &Path, timeout: Duration) -> (ApnsSender, AppleKey) {
    let key = apple_key();
    write_key(keys, &key);
    let (_now, read) = clock(NOW);
    let sender = ApnsSender::new(
        urls(fake_origin, fake_origin),
        keys.to_path_buf(),
        PathBuf::from("/usr/bin/curl"),
        timeout,
    )
    .with_clock(read);
    sender.load_key();
    (sender, key)
}

/// 7.3 end to end: the real `curl` posts the push to the fake of Apple,
/// with the headers and the body of 7.3.
#[tokio::test]
async fn e708_curl_sends_to_fake() {
    let fake = FakeApns::start().await;
    let dir = tempfile::tempdir().expect("temp dir");
    let (sender, key) = real_sender(&fake.origin(), dir.path(), APNS_TIMEOUT);
    let token = device_token(0x5a);
    let one = push(&token, pb::PushEnvironment::Production);
    assert_eq!(sender.send(one.clone()).await, Ok(PushAnswer::Sent));
    let requests = fake.requests();
    assert_eq!(requests.len(), 1);
    let request = &requests[0];
    assert_eq!(request.method, "POST");
    assert_eq!(request.path, format!("/3/device/{token}"));
    assert_eq!(request.token(), Some(token.as_str()));
    let bearer = request
        .header("authorization")
        .and_then(|v| v.strip_prefix("bearer "))
        .expect("a bearer token");
    assert_eq!(check_token(bearer, &key.public), NOW);
    assert_eq!(request.header("apns-topic"), Some(TOPIC));
    assert_eq!(request.header("apns-push-type"), Some("alert"));
    assert_eq!(request.header("apns-priority"), Some("10"));
    assert_eq!(
        request.header("apns-expiration"),
        Some((NOW + PUSH_EXPIRY.as_secs()).to_string().as_str())
    );
    assert_eq!(request.header("apns-collapse-id"), Some(one.collapse_id.as_str()));
    assert_eq!(request.text(), one.payload);
}

/// 7.3: 410, and 400 `BadDeviceToken`, say that the token is gone; end to
/// end, `deliver` of card E707b with the real sender then removes the row,
/// and keeps the row of any other answer.
#[tokio::test]
async fn e708_curl_gone_token_removes_row() {
    let fake = FakeApns::start().await;
    let dir = tempfile::tempdir().expect("temp dir");
    let state = dir.path().join("state");
    let (sender, _key) = real_sender(&fake.origin(), &state, APNS_TIMEOUT);
    fake.answer(&device_token(1), 410, r#"{"reason":"Unregistered","timestamp":1794400000000}"#);
    fake.answer(&device_token(2), 400, r#"{"reason":"BadDeviceToken"}"#);
    fake.answer(&device_token(3), 400, r#"{"reason":"BadTopic"}"#);
    for n in [1, 2] {
        assert_eq!(
            sender.send(push(&device_token(n), pb::PushEnvironment::Production)).await,
            Ok(PushAnswer::Gone)
        );
    }
    assert_eq!(
        sender.send(push(&device_token(3), pb::PushEnvironment::Production)).await,
        Err(PushError::Refused {
            status: 400,
            reason: "BadTopic".into()
        })
    );

    // End to end: three paired phones with the three tokens.
    let store: SharedStore = Arc::new(Mutex::new(Store::open_in_memory(1).expect("the store")));
    let devices = DeviceStore::open(&state.join("devices.json")).expect("the devices");
    let mut phones = Vec::new();
    for n in 1..=3u8 {
        let device_id = new_id();
        devices
            .store_paired(&PairedDevice {
                device_id: device_id.clone(),
                name: format!("Phone {n}"),
                kind: pb::DeviceKind::Phone,
                public_key: [vec![4u8], vec![n; 64]].concat(),
                paired_ms: 1_794_400_000_000,
                approved_by: CLI_DEVICE_ID.into(),
            })
            .expect("a keyed device");
        let caller = Caller {
            device_id: device_id.clone(),
            local: false,
            connection: u64::from(n),
            peer_pid: None,
        };
        let register = pb::RegisterPush {
            token: device_token(n),
            environment: pb::PushEnvironment::Production as i32,
            topic: TOPIC.into(),
        };
        register_push(&store, &devices, &caller, &register, 1).expect("registered");
        phones.push(device_id);
    }
    let before = fake.requests().len();
    let notification = Notification {
        chat_id: "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee".into(),
        workspace_name: "caracas".into(),
        kind: NotifyKind::Finished,
        tool_name: String::new(),
        deny_request_id: String::new(),
    };
    deliver(&sender, &PushState::default(), &store, &devices, "h", &notification, Instant::now()).await;
    assert_eq!(fake.requests().len(), before + 3, "one push to each phone");
    let rows = store.lock().expect("lock").push_targets().expect("the rows");
    let left: Vec<&str> = rows.iter().map(|row| row.device_id.as_str()).collect();
    assert_eq!(left, vec![phones[2].as_str()], "the two gone tokens lost their rows");
}

/// 7.3: an expired token of Apple is made again and the push sent once more.
#[tokio::test]
async fn e708_curl_expired_token_made_again() {
    let fake = FakeApns::start().await;
    let dir = tempfile::tempdir().expect("temp dir");
    let (sender, key) = real_sender(&fake.origin(), dir.path(), APNS_TIMEOUT);
    let token = device_token(1);
    fake.answer(&token, 403, r#"{"reason":"ExpiredProviderToken"}"#);
    fake.answer(&token, 200, "");
    assert_eq!(
        sender.send(push(&token, pb::PushEnvironment::Production)).await,
        Ok(PushAnswer::Sent)
    );
    let requests = fake.requests();
    assert_eq!(requests.len(), 2);
    let bearers: Vec<&str> = requests.iter().map(|r| r.header("authorization").expect("a token")).collect();
    assert_ne!(bearers[0], bearers[1]);
    for bearer in bearers {
        check_token(bearer.strip_prefix("bearer ").expect("bearer"), &key.public);
    }
}

/// 7.3: a 403 that is not an expiry stops push until the key changes.
#[tokio::test]
async fn e708_curl_refused_key_stops() {
    let fake = FakeApns::start().await;
    let dir = tempfile::tempdir().expect("temp dir");
    let (sender, _key) = real_sender(&fake.origin(), dir.path(), APNS_TIMEOUT);
    fake.answer(&device_token(1), 403, r#"{"reason":"InvalidProviderToken"}"#);
    let refused = Err(PushError::KeyRefused {
        reason: "InvalidProviderToken".into(),
    });
    assert_eq!(sender.send(push(&device_token(1), pb::PushEnvironment::Production)).await, refused);
    assert_eq!(sender.send(push(&device_token(2), pb::PushEnvironment::Production)).await, refused);
    assert_eq!(fake.requests().len(), 1, "nothing more goes to Apple");
}

/// 7.3: no answer within the time of the sender (`--max-time`): a failed
/// connection, and the push is not sent again.
#[tokio::test]
async fn e708_curl_no_answer_in_time() {
    let silent = tokio::net::TcpListener::bind("127.0.0.1:0").await.expect("a test port");
    let origin = format!("http://127.0.0.1:{}", silent.local_addr().expect("its address").port());
    let held = tokio::spawn(async move {
        let mut open = Vec::new();
        while let Ok((stream, _)) = silent.accept().await {
            open.push(stream);
        }
    });
    let dir = tempfile::tempdir().expect("temp dir");
    let (sender, _key) = real_sender(&origin, dir.path(), Duration::from_secs(1));
    let started = std::time::Instant::now();
    assert!(matches!(
        sender.send(push(&device_token(1), pb::PushEnvironment::Production)).await,
        Err(PushError::Connection(_))
    ));
    assert!(started.elapsed() < Duration::from_secs(5), "{:?}", started.elapsed());
    held.abort();
}
