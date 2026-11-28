//! Acceptance test of card E708: the log lines of the sender to Apple
//! (CONTRACTS-7.md 7.3, 7.5). A test binary of its own, because it installs
//! the one global `tracing` subscriber of the process: a small one written
//! here (no crate for it), which keeps every event and every span field of
//! `bastion_work`, from any thread.
//!
//! `curl` is a script of the test, as in `e708_apns.rs`. The key files are
//! read by `push_key::read_key`: this test needs card E717 built.

use std::fmt::Write as _;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};

use base64::Engine as _;
use base64::engine::general_purpose::STANDARD;
use bastion_core::limits::APNS_TIMEOUT;
use bastion_protocol::pb;
use bastion_work::apns::{ApnsSender, ApnsUrls};
use bastion_work::push_rows::{Push, PushError, PushSender};
use ring::rand::SystemRandom;
use ring::signature::{ECDSA_P256_SHA256_FIXED_SIGNING, EcdsaKeyPair};
use tracing::field::{Field, Visit};
use tracing::span::{Attributes, Id, Record};
use tracing::{Event, Level, Metadata, Subscriber};

const BASE: &str = "http://apple.test";

/// One line: its level (`None` for the fields of a span) and its text, the
/// fields as ` name=value`.
type Line = (Option<Level>, String);

#[derive(Clone, Default)]
struct Lines(Arc<Mutex<Vec<Line>>>);

impl Lines {
    fn take(&self) -> Vec<Line> {
        self.0.lock().expect("lock").drain(..).collect()
    }
}

struct Text(String);

impl Visit for Text {
    fn record_str(&mut self, field: &Field, value: &str) {
        let _ = write!(self.0, " {}={value}", field.name());
    }

    fn record_debug(&mut self, field: &Field, value: &dyn std::fmt::Debug) {
        let _ = write!(self.0, " {}={value:?}", field.name());
    }
}

fn ours(metadata: &Metadata<'_>) -> bool {
    metadata.target().starts_with("bastion_work")
}

impl Subscriber for Lines {
    fn enabled(&self, _metadata: &Metadata<'_>) -> bool {
        true
    }

    fn new_span(&self, span: &Attributes<'_>) -> Id {
        if ours(span.metadata()) {
            let mut text = Text(String::new());
            span.record(&mut text);
            self.0.lock().expect("lock").push((None, text.0));
        }
        Id::from_u64(1)
    }

    fn record(&self, _span: &Id, values: &Record<'_>) {
        let mut text = Text(String::new());
        values.record(&mut text);
        self.0.lock().expect("lock").push((None, text.0));
    }

    fn record_follows_from(&self, _span: &Id, _follows: &Id) {}

    fn event(&self, event: &Event<'_>) {
        if ours(event.metadata()) {
            let mut text = Text(String::new());
            event.record(&mut text);
            self.0.lock().expect("lock").push((Some(*event.metadata().level()), text.0));
        }
    }

    fn enter(&self, _span: &Id) {}

    fn exit(&self, _span: &Id) {}
}

fn of_level(lines: &[Line], level: Level) -> Vec<&str> {
    lines
        .iter()
        .filter(|(l, _)| *l == Some(level))
        .map(|(_, text)| text.as_str())
        .collect()
}

/// A key of Apple in the PEM form of its `.p8` file.
fn apple_pem() -> String {
    let der = EcdsaKeyPair::generate_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, &SystemRandom::new()).expect("a P-256 key");
    let text = STANDARD.encode(der.as_ref());
    let lines: Vec<&str> = text
        .as_bytes()
        .chunks(64)
        .map(|line| std::str::from_utf8(line).expect("base64"))
        .collect();
    format!("-----BEGIN PRIVATE KEY-----\n{}\n-----END PRIVATE KEY-----\n", lines.join("\n"))
}

fn write_key(dir: &Path, pem: &str) {
    std::fs::create_dir_all(dir).expect("the folder");
    std::fs::write(dir.join("apns_key.p8"), pem).expect("the key file");
    std::fs::write(dir.join("apns.json"), r#"{"key_id":"ABCDE12345","team_id":"TEAM123456"}"#).expect("the IDs file");
    for name in ["apns_key.p8", "apns.json"] {
        std::fs::set_permissions(dir.join(name), std::fs::Permissions::from_mode(0o600)).expect("mode");
    }
}

/// A `curl` of the test: it keeps its standard input of run `n` in
/// `stdin.<n>`, prints `reply`, writes `stderr` on its standard error, and
/// ends with the status of `exit`.
struct FakeCurl {
    dir: tempfile::TempDir,
}

impl FakeCurl {
    fn new() -> FakeCurl {
        let dir = tempfile::Builder::new().prefix("pw708l").tempdir_in("/tmp").expect("temp dir");
        let d = dir.path().display();
        let script = format!(
            r#"#!/bin/sh
d='{d}'
n=$(( $(cat "$d/count" 2>/dev/null || echo 0) + 1 ))
echo "$n" > "$d/count"
cat > "$d/stdin.$n"
if [ -f "$d/stderr" ]; then cat "$d/stderr" >&2; fi
if [ -f "$d/reply" ]; then cat "$d/reply"; else printf '\n200'; fi
exit "$(cat "$d/exit" 2>/dev/null || echo 0)"
"#
        );
        std::fs::write(dir.path().join("fake-curl"), script).expect("the script");
        std::fs::set_permissions(dir.path().join("fake-curl"), std::fs::Permissions::from_mode(0o755)).expect("mode");
        FakeCurl { dir }
    }

    fn path(&self) -> PathBuf {
        self.dir.path().join("fake-curl")
    }

    fn keys(&self) -> PathBuf {
        self.dir.path().join("state")
    }

    fn reply(&self, body: &str, status: u16) {
        std::fs::write(self.dir.path().join("reply"), format!("{body}\n{status}")).expect("reply");
    }

    fn fail(&self, code: i32, stderr: &str) {
        std::fs::write(self.dir.path().join("exit"), code.to_string()).expect("exit");
        std::fs::write(self.dir.path().join("stderr"), stderr).expect("stderr");
    }

    /// The token of Apple of the last run, from its config.
    fn last_bearer(&self) -> String {
        let count = std::fs::read_to_string(self.dir.path().join("count")).expect("a run");
        let config = std::fs::read_to_string(self.dir.path().join(format!("stdin.{}", count.trim()))).expect("the config");
        config
            .lines()
            .find_map(|line| line.strip_prefix(r#"header = "authorization: bearer "#))
            .and_then(|rest| rest.strip_suffix('"'))
            .expect("a token of Apple")
            .to_string()
    }
}

fn push(token: &str) -> Push {
    Push {
        device_id: "11111111-2222-4333-8444-555555555555".into(),
        token: token.into(),
        environment: pb::PushEnvironment::Production,
        topic: "com.marclamy.bastion".into(),
        collapse_id: "c:finished".into(),
        payload: r#"{"aps":{"alert":{"title":"w","body":"Finished"},"sound":"default","thread-id":"c"},"pw":{"v":1,"h":"h","c":"c","k":"finished"}}"#
            .into(),
    }
}

/// No line holds a secret: the whole device token, the token of Apple or its
/// signature, or a line of the key.
fn assert_no_secret(lines: &[Line], token: &str, bearer: &str, pem: &str) {
    let signature = bearer.rsplit('.').next().unwrap_or(bearer);
    for (_, text) in lines {
        assert!(!text.contains(token), "a whole device token in a log line: {text}");
        assert!(
            !text.contains(bearer) && !text.contains(signature),
            "the token of Apple in a log line: {text}"
        );
        for key_line in pem.lines().filter(|line| !line.starts_with("-----")) {
            assert!(!text.contains(key_line), "the key in a log line: {text}");
        }
    }
}

/// 7.3, 7.5: the one `info` line with no key (also for a key file that does
/// not parse, with no line of it); the one `warn` line of a refused key;
/// a `warn` line of a failed run with only the number of curl and the host;
/// and no secret in any line.
#[tokio::test]
async fn e708_log_lines() {
    let lines = Lines::default();
    tracing::subscriber::set_global_default(lines.clone()).expect("the only subscriber of this test binary");
    let curl = FakeCurl::new();
    let sender = ApnsSender::new(
        ApnsUrls {
            production: BASE.into(),
            sandbox: BASE.into(),
        },
        curl.keys(),
        curl.path(),
        APNS_TIMEOUT,
    );

    // No key: exactly one info line, with that message.
    lines.take();
    sender.load_key();
    let got = lines.take();
    let infos = of_level(&got, Level::INFO);
    assert_eq!(infos.len(), 1, "{got:?}");
    assert!(infos[0].contains("message=Push is off: no key of Apple."), "{got:?}");
    assert!(of_level(&got, Level::WARN).is_empty(), "{got:?}");

    // A key file that does not parse: the same line, and no line of it.
    let broken = apple_pem().replacen("\nMIG", "\nXIG", 1);
    write_key(&curl.keys(), &broken);
    sender.load_key();
    let got = lines.take();
    let infos = of_level(&got, Level::INFO);
    assert_eq!(infos.len(), 1, "{got:?}");
    assert!(infos[0].contains("message=Push is off: no key of Apple."), "{got:?}");
    assert_no_secret(&got, "no token", "no.token.yet", &broken);

    // A good key; 410 and 500: no secret in any line.
    let pem = apple_pem();
    write_key(&curl.keys(), &pem);
    sender.load_key();
    lines.take();
    let token = "5a".repeat(32);
    for (body, status) in [(r#"{"reason":"Unregistered"}"#, 410), ("", 500)] {
        curl.reply(body, status);
        let _ = sender.send(push(&token)).await;
        let got = lines.take();
        assert_no_secret(&got, &token, &curl.last_bearer(), &pem);
    }

    // A failed run: one warn line, with the number of curl and the host only.
    curl.fail(7, "curl: (7) Failed to connect to apple.test port 80 after 0 ms: REST-OF-THE-TEXT");
    let _ = sender.send(push(&token)).await;
    let got = lines.take();
    let warns = of_level(&got, Level::WARN);
    assert_eq!(warns.len(), 1, "{got:?}");
    assert!(warns[0].contains("(7)") && warns[0].contains("apple.test"), "{got:?}");
    assert!(got.iter().all(|(_, text)| !text.contains("REST-OF-THE-TEXT")), "{got:?}");
    assert_no_secret(&got, &token, &curl.last_bearer(), &pem);
    std::fs::remove_file(curl.dir.path().join("exit")).expect("exit");
    std::fs::remove_file(curl.dir.path().join("stderr")).expect("stderr");

    // A refused key: exactly one warn line, with the reason.
    curl.reply(r#"{"reason":"InvalidProviderToken"}"#, 403);
    assert_eq!(
        sender.send(push(&token)).await,
        Err(PushError::KeyRefused {
            reason: "InvalidProviderToken".into()
        })
    );
    let got = lines.take();
    let warns = of_level(&got, Level::WARN);
    assert_eq!(warns.len(), 1, "{got:?}");
    assert!(
        warns[0].contains("Apple refused the push key") && warns[0].contains("InvalidProviderToken"),
        "{got:?}"
    );
    assert_no_secret(&got, &token, &curl.last_bearer(), &pem);
}
