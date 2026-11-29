//! Acceptance tests of card E717 for the tool: `bastion push key <file>
//! --team <id> [--key-id <id>]` and `bastion push off` (CONTRACTS-7.md 7.5,
//! 8.2), against a real `bastiond` on a temp root. The key is the device key
//! of the test vectors (made by `openssl`, the form of Apple's `.p8` file).
//!
//! `s7d_push_entries_are_commands` is of the shared change S7d: the command
//! line knows the entries. It passes now.

use std::os::unix::fs::PermissionsExt;
use std::path::Path;
use std::process::{Child, Command, Output, Stdio};
use std::time::{Duration, Instant};

const ENGINE: &str = env!("CARGO_BIN_EXE_bastiond");
const TOOL: &str = env!("CARGO_BIN_EXE_bastion");
const KEY_ID: &str = "ABCDE12345";
const TEAM_ID: &str = "TEAM123456";

/// The PEM text of the device key of the vectors: a PKCS#8 P-256 key.
fn key_pem() -> String {
    let path = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/fixtures/keys/vectors.json");
    let vectors: serde_json::Value = serde_json::from_slice(&std::fs::read(path).expect("the vectors")).expect("JSON");
    let hex = vectors["device"]["pkcs8"].as_str().expect("pkcs8");
    let der: Vec<u8> = (0..hex.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&hex[i..i + 2], 16).expect("hex"))
        .collect();
    let text = base64(&der);
    let lines: Vec<&str> = text
        .as_bytes()
        .chunks(64)
        .map(|line| std::str::from_utf8(line).expect("ASCII"))
        .collect();
    format!("-----BEGIN PRIVATE KEY-----\n{}\n-----END PRIVATE KEY-----\n", lines.join("\n"))
}

/// Standard base64 with padding (no crate for it in this package).
fn base64(bytes: &[u8]) -> String {
    const TABLE: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::new();
    for chunk in bytes.chunks(3) {
        let n = (u32::from(chunk[0]) << 16) | (u32::from(*chunk.get(1).unwrap_or(&0)) << 8) | u32::from(*chunk.get(2).unwrap_or(&0));
        for i in 0..4 {
            if i <= chunk.len() {
                out.push(TABLE[((n >> (18 - 6 * i)) & 63) as usize] as char);
            } else {
                out.push('=');
            }
        }
    }
    out
}

/// One `bastiond --role local` on its own root, killed at the end.
struct Engine {
    child: Child,
    root: tempfile::TempDir,
}

impl Drop for Engine {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

impl Engine {
    fn start() -> Engine {
        let root = tempfile::Builder::new()
            .prefix("pw717")
            .tempdir_in("/tmp")
            .expect("temp dir in /tmp");
        let child = Command::new(ENGINE)
            .args(["--role", "local", "--name", "Test Host", "--root"])
            .arg(root.path())
            .env("SHELL", "/bin/sh")
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .expect("bastiond starts");
        let engine = Engine { child, root };
        let started = Instant::now();
        while !engine.tool(&["term", "list"]).status.success() {
            assert!(
                started.elapsed() < Duration::from_secs(10),
                "the engine was not ready in 10 seconds"
            );
            std::thread::sleep(Duration::from_millis(20));
        }
        engine
    }

    fn tool(&self, args: &[&str]) -> Output {
        Command::new(TOOL)
            .arg("--root")
            .arg(self.root.path())
            .args(args)
            .output()
            .expect("the tool runs")
    }

    fn ok(&self, args: &[&str]) {
        let output = self.tool(args);
        assert!(
            output.status.success(),
            "bastion {args:?}: {}",
            String::from_utf8_lossy(&output.stderr)
        );
        assert!(
            output.stdout.is_empty(),
            "prints nothing: {}",
            String::from_utf8_lossy(&output.stdout)
        );
    }

    /// Wants status 1 and one error line.
    fn fails(&self, args: &[&str]) -> String {
        let output = self.tool(args);
        assert_eq!(
            output.status.code(),
            Some(1),
            "bastion {args:?}: {}",
            String::from_utf8_lossy(&output.stderr)
        );
        let stderr = String::from_utf8_lossy(&output.stderr).into_owned();
        assert_eq!(stderr.lines().count(), 1, "{stderr}");
        stderr.trim_end().to_string()
    }

    fn state(&self, name: &str) -> std::path::PathBuf {
        self.root.path().join("state").join(name)
    }

    /// A key file in the root, outside the state folder.
    fn key_file(&self, name: &str, text: &str) -> String {
        let path = self.root.path().join(name);
        std::fs::write(&path, text).expect("the key file");
        path.display().to_string()
    }
}

fn mode(path: &Path) -> u32 {
    std::fs::metadata(path).expect("the file").permissions().mode() & 0o777
}

#[test]
fn s7d_push_entries_are_commands() {
    for args in [vec!["push", "--help"], vec!["push", "key", "--help"], vec!["push", "off", "--help"]] {
        let output = Command::new(TOOL).args(&args).output().expect("the tool runs");
        assert!(
            output.status.success(),
            "bastion {args:?}: {}",
            String::from_utf8_lossy(&output.stderr)
        );
    }
    // `push key` needs the file and the team.
    for args in [vec!["push", "key"], vec!["push", "key", "AuthKey_ABCDE12345.p8"]] {
        let output = Command::new(TOOL).args(&args).output().expect("the tool runs");
        assert_eq!(output.status.code(), Some(1), "bastion {args:?}");
    }
}

/// 7.5: the tool reads the file and gives the engine the key, the key ID of
/// the file name (or of `--key-id`) and the team: the engine writes the two
/// files, mode 0600.
#[test]
fn e717_push_key_reads_file() {
    let engine = Engine::start();
    let key = key_pem();
    let file = engine.key_file(&format!("AuthKey_{KEY_ID}.p8"), &key);
    engine.ok(&["push", "key", &file, "--team", TEAM_ID]);
    assert_eq!(std::fs::read_to_string(engine.state("apns_key.p8")).expect("the key file"), key);
    assert_eq!(
        std::fs::read_to_string(engine.state("apns.json")).expect("the IDs file"),
        format!(r#"{{"key_id":"{KEY_ID}","team_id":"{TEAM_ID}"}}"#)
    );
    assert_eq!(mode(&engine.state("apns_key.p8")), 0o600);
    assert_eq!(mode(&engine.state("apns.json")), 0o600);

    // `--key-id` wins over the name, and any name goes with it.
    let other = engine.key_file("key.p8", &key);
    engine.ok(&["push", "key", &other, "--team", TEAM_ID, "--key-id", "ZZZZZ99999"]);
    assert_eq!(
        std::fs::read_to_string(engine.state("apns.json")).expect("the IDs file"),
        format!(r#"{{"key_id":"ZZZZZ99999","team_id":"{TEAM_ID}"}}"#)
    );
}

/// 7.5: the errors of the tool, each in one line, and nothing written.
#[test]
fn e717_push_key_errors() {
    let engine = Engine::start();
    let key = key_pem();
    let unnamed = engine.key_file("key.p8", &key);
    assert_eq!(
        engine.fails(&["push", "key", &unnamed, "--team", TEAM_ID]),
        "bastion: the file name is not AuthKey_<KEY_ID>.p8: give --key-id"
    );
    let missing = engine.root.path().join(format!("AuthKey_{KEY_ID}.p8")).display().to_string();
    let line = engine.fails(&["push", "key", &missing, "--team", TEAM_ID]);
    assert!(line.starts_with(&format!("bastion: {missing}: ")), "{line}");
    let bad = engine.key_file(&format!("AuthKey_{KEY_ID}.p8"), "not a key");
    assert_eq!(
        engine.fails(&["push", "key", &bad, "--team", TEAM_ID]),
        "bastion: This is not a push key of Apple."
    );
    let good = engine.key_file("AuthKey_ABCDE12345.p8", &key);
    let line = engine.fails(&["push", "key", &good, "--team", "team"]);
    assert!(
        !line.contains("BEGIN") && !key.lines().nth(1).is_some_and(|l| line.contains(l)),
        "{line}"
    );
    assert!(!engine.state("apns_key.p8").exists());
    assert!(!engine.state("apns.json").exists());
}

/// 7.5: `push off` removes both files; again, it still succeeds.
#[test]
fn e717_push_off() {
    let engine = Engine::start();
    let file = engine.key_file(&format!("AuthKey_{KEY_ID}.p8"), &key_pem());
    engine.ok(&["push", "key", &file, "--team", TEAM_ID]);
    assert!(engine.state("apns_key.p8").exists());
    engine.ok(&["push", "off"]);
    assert!(!engine.state("apns_key.p8").exists());
    assert!(!engine.state("apns.json").exists());
    engine.ok(&["push", "off"]);
}
