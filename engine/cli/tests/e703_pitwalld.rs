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
    let engine = start(root.path());
    // The test waits for the exit itself, and reads stderr while it waits.
    // The limit only catches an engine that never stops: 60 seconds holds on
    // a machine that is busy compiling (the exit takes well under a second).
    let pid = engine.id();
    let (done, exited) = std::sync::mpsc::channel();
    std::thread::spawn(move || {
        let _ = done.send(engine.wait_with_output());
    });
    let output = match exited.recv_timeout(Duration::from_secs(60)) {
        Ok(output) => output.expect("wait"),
        Err(_) => {
            let _ = Command::new("/bin/kill").args(["-9", &pid.to_string()]).status();
            panic!("pitwalld did not stop on a host key file that does not parse");
        }
    };
    assert!(!output.status.success());
    let stderr = String::from_utf8_lossy(&output.stderr);
    assert!(stderr.contains("pitwalld: the host key file does not parse: "), "{stderr}");
    assert!(
        stderr.contains(". Move it away to make a new key; every paired phone must then pair again."),
        "{stderr}"
    );
    assert_eq!(std::fs::read(&file).expect("read"), b"garbage", "the file is not replaced");
}
