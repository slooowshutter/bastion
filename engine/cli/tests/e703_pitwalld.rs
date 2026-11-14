//! Acceptance tests of card E703 that need the engine: `pitwalld` loads or
//! makes the host key at its start, and stops on a key file that does not
//! parse (CONTRACTS-7.md 3.1).

use std::os::unix::fs::PermissionsExt;
use std::process::{Child, Command, Stdio};
use std::time::{Duration, Instant};

use pitwall_core::Paths;

const ENGINE: &str = env!("CARGO_BIN_EXE_pitwalld");
const TOOL: &str = env!("CARGO_BIN_EXE_pitwall");

fn start(root: &std::path::Path) -> Child {
    Command::new(ENGINE)
        .args(["--role", "local", "--name", "Test Host", "--root"])
        .arg(root)
        .env("SHELL", "/bin/sh")
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .spawn()
        .expect("pitwalld starts")
}

/// Waits until the engine of `root` answers the tool.
fn wait_ready(root: &std::path::Path) {
    let started = Instant::now();
    loop {
        let listed = Command::new(TOOL)
            .arg("--root")
            .arg(root)
            .args(["term", "list"])
            .output()
            .expect("the tool");
        if listed.status.success() {
            return;
        }
        assert!(
            started.elapsed() < Duration::from_secs(10),
            "the engine was not ready in 10 seconds"
        );
        std::thread::sleep(Duration::from_millis(20));
    }
}

fn stop(mut child: Child) {
    let _ = child.kill();
    let _ = child.wait();
}

/// 3.1: the first start makes `state/host_key.p8` (mode 0600); the next
/// start keeps it.
#[test]
fn e703_pitwalld_makes_and_keeps_key() {
    let root = tempfile::Builder::new()
        .prefix("pw703")
        .tempdir_in("/tmp")
        .expect("temp dir in /tmp");
    let file = Paths::new(root.path()).state().join("host_key.p8");
    let engine = start(root.path());
    wait_ready(root.path());
    let bytes = std::fs::read(&file).expect("the engine made the host key at its start");
    assert_eq!(std::fs::metadata(&file).expect("meta").permissions().mode() & 0o777, 0o600);
    stop(engine);
    let engine = start(root.path());
    wait_ready(root.path());
    assert_eq!(std::fs::read(&file).expect("the key file"), bytes, "the key is kept across a start");
    stop(engine);
}

/// 3.1, D25: a key file that does not parse stops the engine with the text
/// of the contract, and stays as it is.
#[test]
fn e703_pitwalld_stops_on_bad_key() {
    let root = tempfile::Builder::new()
        .prefix("pw703")
        .tempdir_in("/tmp")
        .expect("temp dir in /tmp");
    let paths = Paths::new(root.path());
    std::fs::create_dir_all(paths.state()).expect("state");
    std::fs::set_permissions(paths.state(), std::fs::Permissions::from_mode(0o700)).expect("mode");
    let file = paths.state().join("host_key.p8");
    std::fs::write(&file, b"garbage").expect("write");
    let mut engine = start(root.path());
    let started = Instant::now();
    let status = loop {
        if let Some(status) = engine.try_wait().expect("wait") {
            break status;
        }
        if started.elapsed() > Duration::from_secs(10) {
            stop(engine);
            panic!("pitwalld did not stop on a host key file that does not parse");
        }
        std::thread::sleep(Duration::from_millis(20));
    };
    assert!(!status.success());
    let mut stderr = String::new();
    std::io::Read::read_to_string(&mut engine.stderr.take().expect("stderr"), &mut stderr).expect("read");
    assert!(stderr.contains("pitwalld: the host key file does not parse: "), "{stderr}");
    assert!(
        stderr.contains(". Move it away to make a new key; every paired phone must then pair again."),
        "{stderr}"
    );
    assert_eq!(std::fs::read(&file).expect("read"), b"garbage", "the file is not replaced");
}
