//! Tests of card E11 (lead): the binary `bastiond` and the command line of
//! the tool `bastion`, as two real processes. CONTRACTS.md sections 9 and 11.
//! The conformance suite also runs against the binary: `scripts/gate.sh`
//! starts `e08_conformance` with `BASTION_ENGINE`.

use std::os::unix::fs::PermissionsExt;
use std::path::Path;
use std::process::{Child, Command, Output, Stdio};
use std::time::{Duration, Instant};

use bastion_core::{BUILD, Paths};
use bastion_net::client::{Client, ClientError, Credentials};
use bastion_protocol::pb::RejectCode;

const ENGINE: &str = env!("CARGO_BIN_EXE_bastiond");
const TOOL: &str = env!("CARGO_BIN_EXE_bastion");

/// One engine on its own root. It is killed when the test ends.
struct Engine {
    child: Option<Child>,
    root: tempfile::TempDir,
}

impl Engine {
    fn start() -> Engine {
        let root = tempfile::Builder::new().prefix("pw").tempdir_in("/tmp").expect("temp dir in /tmp");
        let mut engine = Engine { child: None, root };
        engine.run();
        engine
    }

    /// Starts `bastiond` on the root and waits until it is ready.
    fn run(&mut self) {
        let child = Command::new(ENGINE)
            .args(["--role", "local", "--name", "Test Host", "--root"])
            .arg(self.root.path())
            .env("SHELL", "/bin/sh")
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .expect("bastiond starts");
        self.child = Some(child);
        let started = Instant::now();
        // The engine answers when it is ready: `term list` works.
        while !self.tool(&["term", "list"]).status.success() {
            assert!(
                started.elapsed() < Duration::from_secs(10),
                "the engine was not ready in 10 seconds"
            );
            std::thread::sleep(Duration::from_millis(20));
        }
    }

    fn paths(&self) -> Paths {
        Paths::new(self.root.path())
    }

    fn pid(&self) -> u32 {
        self.child.as_ref().expect("an engine runs").id()
    }

    /// Runs `bastion --root <root> <args>`.
    fn tool(&self, args: &[&str]) -> Output {
        Command::new(TOOL)
            .arg("--root")
            .arg(self.root.path())
            .args(args)
            .output()
            .expect("the tool runs")
    }

    /// Runs the tool, wants status 0, and gives what it printed.
    fn ok(&self, args: &[&str]) -> String {
        let output = self.tool(args);
        assert!(
            output.status.success(),
            "bastion {args:?} failed: {}",
            String::from_utf8_lossy(&output.stderr)
        );
        String::from_utf8(output.stdout).expect("utf-8")
    }

    /// Sends a signal and waits for the end of the engine. Gives its status.
    fn stop_with(&mut self, signal: &str) -> std::process::ExitStatus {
        let mut child = self.child.take().expect("an engine runs");
        let sent = Command::new("kill")
            .args([signal, &child.id().to_string()])
            .status()
            .expect("kill runs");
        assert!(sent.success());
        let started = Instant::now();
        loop {
            if let Some(status) = child.try_wait().expect("wait") {
                return status;
            }
            assert!(started.elapsed() < Duration::from_secs(20), "the engine did not stop in 20 seconds");
            std::thread::sleep(Duration::from_millis(20));
        }
    }

    /// Waits until the screen of a terminal shows `text`.
    fn wait_for_text(&self, terminal: &str, text: &str) -> String {
        let started = Instant::now();
        loop {
            let screen = self.ok(&["term", "read", terminal]);
            if screen.contains(text) {
                return screen;
            }
            assert!(
                started.elapsed() < Duration::from_secs(10),
                "no {text:?} on the screen in 10 seconds: {screen}"
            );
            std::thread::sleep(Duration::from_millis(50));
        }
    }
}

impl Drop for Engine {
    fn drop(&mut self) {
        if let Some(mut child) = self.child.take() {
            let _ = child.kill();
            let _ = child.wait();
        }
    }
}

fn mode(path: &Path) -> u32 {
    std::fs::metadata(path)
        .unwrap_or_else(|e| panic!("{}: {e}", path.display()))
        .permissions()
        .mode()
        & 0o777
}

/// One line on stderr that starts with the name of the program.
fn assert_error_line(output: &Output, program: &str) {
    assert!(!output.status.success(), "the status is 0");
    let text = String::from_utf8_lossy(&output.stderr);
    assert!(text.starts_with(&format!("{program}: ")), "stderr: {text}");
    assert_eq!(text.trim_end().lines().count(), 1, "more than one line: {text}");
}

#[test]
fn e11_build_prints_the_build_string() {
    let output = Command::new(ENGINE).arg("--build").output().expect("bastiond runs");
    assert!(output.status.success());
    assert_eq!(String::from_utf8_lossy(&output.stdout), format!("{BUILD}\n"));
}

#[test]
fn e11_a_wrong_command_line_is_one_error_line() {
    assert_error_line(
        &Command::new(ENGINE)
            .args(["--role", "bogus", "--root", "/tmp/x"])
            .output()
            .expect("runs"),
        "bastiond",
    );
    assert_error_line(&Command::new(ENGINE).args(["--role", "local"]).output().expect("runs"), "bastiond");
    assert_error_line(&Command::new(TOOL).args(["term", "bogus"]).output().expect("runs"), "bastion");
    // No engine on this root.
    let dir = tempfile::tempdir().expect("temp dir");
    let output = Command::new(TOOL)
        .arg("--root")
        .arg(dir.path())
        .args(["term", "list"])
        .output()
        .expect("runs");
    assert_error_line(&output, "bastion");
}

#[test]
fn e11_the_role_local_has_private_files_and_no_tcp_listener() {
    let engine = Engine::start();
    let paths = engine.paths();
    assert_eq!(mode(&paths.state()), 0o700);
    for file in [
        paths.devices_file(),
        paths.store(),
        paths.cli_token(),
        paths.socket(),
        paths.log_file(),
    ] {
        assert_eq!(mode(&file), 0o600, "{}", file.display());
    }
    // `lsof` lists the internet sockets of the engine: there is none.
    let lsof = Command::new("lsof")
        .args(["-nP", "-a", "-i", "-p", &engine.pid().to_string()])
        .output()
        .expect("lsof runs");
    let sockets = String::from_utf8_lossy(&lsof.stdout);
    assert!(sockets.trim().is_empty(), "the role local has an internet socket:\n{sockets}");
}

#[test]
fn e11_a_second_engine_on_the_same_root_does_not_start() {
    let engine = Engine::start();
    let second = Command::new(ENGINE)
        .args(["--role", "local", "--root"])
        .arg(engine.root.path())
        .output()
        .expect("bastiond runs");
    assert_error_line(&second, "bastiond");
    assert!(String::from_utf8_lossy(&second.stderr).contains("another engine"));
    // The first engine still works, and still has its socket.
    engine.ok(&["term", "list"]);
}

#[test]
fn e11_the_tool_drives_a_terminal() {
    let engine = Engine::start();
    let id = engine.ok(&["term", "open", "--folder", "/tmp"]).trim().to_string();
    assert_eq!(id.len(), 36, "an ID: {id}");
    let list = engine.ok(&["term", "list"]);
    assert!(list.contains(&id) && list.contains("running") && list.contains("/tmp"), "{list}");

    // The ID by its start.
    engine.ok(&["term", "input", &id[..8], "echo tool-$((6*7))"]);
    let screen = engine.wait_for_text(&id, "tool-42");
    assert!(!screen.contains('\x1b'), "the screen is plain text: {screen:?}");

    // A second terminal: a start that fits both is an error that names both.
    let other = engine.ok(&["term", "open"]).trim().to_string();
    let both = engine.tool(&["term", "read", ""]);
    assert_error_line(&both, "bastion");
    let text = String::from_utf8_lossy(&both.stderr);
    assert!(text.contains(&id) && text.contains(&other), "{text}");
    assert_error_line(&engine.tool(&["term", "read", "zzzz"]), "bastion");

    engine.ok(&["term", "close", &id]);
    engine.ok(&["term", "close", &other]);
    assert_eq!(engine.ok(&["term", "list"]), "");
    assert_error_line(&engine.tool(&["term", "close", &id]), "bastion");
}

#[test]
fn e11_the_planned_stop_and_the_terminals_after_a_restart() {
    let mut engine = Engine::start();
    let id = engine.ok(&["term", "open", "--folder", "/tmp"]).trim().to_string();
    engine.ok(&["term", "input", &id, "echo before-$((1+1))"]);
    engine.wait_for_text(&id, "before-2");

    for signal in ["-TERM", "-INT"] {
        let status = engine.stop_with(signal);
        assert_eq!(status.code(), Some(0), "the planned stop ends with status 0 after {signal}");
        assert!(!engine.paths().socket().exists(), "the socket is removed");
        assert_error_line(&engine.tool(&["term", "list"]), "bastion");
        engine.run();
    }

    // The terminal is there again, with a new process, after two restarts.
    let list = engine.ok(&["term", "list"]);
    assert!(list.contains(&id) && list.contains("running"), "{list}");
    // From part 2 the state is in the store (CONTRACTS-2.md section 2).
    let store = bastion_store::Store::open_read_only(&engine.paths().store()).expect("the store");
    assert_eq!(store.engine_value("starts").expect("read"), Some("3".to_string()));
    let rows = store.terminals().expect("rows");
    assert_eq!(rows.len(), 1);
    assert_eq!((rows[0].terminal_id.as_str(), rows[0].restarts), (id.as_str(), 2));
    // The screen from before the restart is still there, and the new shell works.
    engine.wait_for_text(&id, "before-2");
    engine.ok(&["term", "input", &id, "echo after-$((2+2))"]);
    engine.wait_for_text(&id, "after-4");
}

#[tokio::test]
async fn e11_token_new_and_revoke() {
    let engine = Engine::start();
    let printed = engine.ok(&["token", "new", "My phone"]);
    let lines: Vec<&str> = printed.lines().collect();
    assert_eq!(lines.len(), 2, "{printed}");
    let device = lines[0].strip_prefix("device ").expect("the first line is the device");
    let token = lines[1].strip_prefix("token ").expect("the second line is the token");
    let credentials = Credentials {
        device_id: device.to_string(),
        token: token.to_string(),
        build: BUILD.to_string(),
    };
    let socket = engine.paths().socket();
    let mut client = Client::connect_local(&socket, &credentials).await.expect("the new device gets in");
    client.ping().await.expect("pong");

    // A new token for the same device: the old one stops to work.
    let again = engine.ok(&["token", "new", "My phone", "--device", device]);
    assert!(again.starts_with(&format!("device {device}\ntoken ")), "{again}");
    assert!(matches!(
        Client::connect_local(&socket, &credentials).await,
        Err(ClientError::Rejected(reject)) if reject.code == RejectCode::UnknownDevice as i32
    ));

    engine.ok(&["token", "revoke", device]);
    let new_token = again.lines().nth(1).and_then(|l| l.strip_prefix("token ")).expect("token");
    let credentials = Credentials {
        token: new_token.to_string(),
        ..credentials
    };
    assert!(matches!(
        Client::connect_local(&socket, &credentials).await,
        Err(ClientError::Rejected(reject)) if reject.code == RejectCode::Revoked as i32
    ));
    assert_error_line(&engine.tool(&["token", "revoke", "no-such-device"]), "bastion");
    // The device of the tool itself is not for people.
    let cli = bastion_net::devices::CLI_DEVICE_ID;
    assert_error_line(&engine.tool(&["token", "new", "x", "--device", cli]), "bastion");
    assert_error_line(&engine.tool(&["token", "revoke", cli]), "bastion");
    engine.ok(&["term", "list"]);
}

#[test]
fn e11_with_parent_the_engine_ends_when_its_standard_input_closes() {
    let root = tempfile::Builder::new().prefix("pw").tempdir_in("/tmp").expect("temp dir in /tmp");
    let paths = Paths::new(root.path());
    let mut child = Command::new(ENGINE)
        .args(["--role", "local", "--with-parent", "--root"])
        .arg(root.path())
        .env("SHELL", "/bin/sh")
        .stdin(Stdio::piped())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .expect("bastiond starts");
    let tool = |args: &[&str]| {
        Command::new(TOOL)
            .arg("--root")
            .arg(root.path())
            .args(args)
            .output()
            .expect("the tool runs")
    };
    let started = Instant::now();
    while !tool(&["term", "list"]).status.success() {
        assert!(
            started.elapsed() < Duration::from_secs(10),
            "the engine was not ready in 10 seconds"
        );
        std::thread::sleep(Duration::from_millis(20));
    }
    assert!(tool(&["term", "open"]).status.success());
    // The engine runs for as long as the other end is held.
    std::thread::sleep(Duration::from_millis(500));
    assert!(
        child.try_wait().expect("wait").is_none(),
        "the engine ended while its parent still held the input"
    );

    // The parent lets go, as a crash of the app would: the planned stop.
    drop(child.stdin.take());
    let started = Instant::now();
    let status = loop {
        if let Some(status) = child.try_wait().expect("wait") {
            break status;
        }
        if started.elapsed() > Duration::from_secs(20) {
            let _ = child.kill();
            panic!("the engine lived on after its standard input closed");
        }
        std::thread::sleep(Duration::from_millis(20));
    };
    assert_eq!(status.code(), Some(0));
    assert!(!paths.socket().exists(), "the socket is removed");
}

/// `term attach` on a real pseudo terminal: the shell is live, and the
/// detach key ends the tool at once, with no further key.
#[tokio::test(flavor = "multi_thread")]
async fn e11_attach_shows_a_live_terminal_and_ends_on_the_detach_key() {
    use bastion_term::pty::{ExitStatus, Pty, SpawnSpec};

    let engine = Engine::start();
    let id = engine.ok(&["term", "open", "--folder", "/tmp"]).trim().to_string();
    let spec = SpawnSpec {
        argv: vec![
            TOOL.to_string(),
            "--root".to_string(),
            engine.root.path().display().to_string(),
            "term".to_string(),
            "attach".to_string(),
            id[..8].to_string(),
        ],
        cwd: "/tmp".into(),
        env: vec![("TERM".to_string(), "xterm-256color".to_string())],
        cols: 100,
        rows: 30,
    };
    let (mut reader, mut writer, mut control) = Pty::spawn(&spec).expect("the tool starts on a terminal").split();

    // Reads what the tool shows until `text` is there.
    async fn until(reader: &mut bastion_term::pty::PtyReader, seen: &mut String, text: &str) {
        let mut buf = [0u8; 4096];
        let read = async {
            while !seen.contains(text) {
                let n = reader.read(&mut buf).await.expect("read");
                assert!(n > 0, "the tool ended before {text:?}: {seen}");
                seen.push_str(&String::from_utf8_lossy(&buf[..n]));
            }
        };
        if tokio::time::timeout(Duration::from_secs(10), read).await.is_err() {
            panic!("no {text:?} in 10 seconds: {seen}");
        }
    }

    let mut seen = String::new();
    // The prompt of the shell, from the snapshot.
    until(&mut reader, &mut seen, "$").await;
    writer.write_all(b"echo attach-$((20+22))\r").await.expect("keys");
    until(&mut reader, &mut seen, "attach-42").await;
    // The terminal of the engine took the size of this one.
    let listed = engine.ok(&["term", "list"]);
    assert!(listed.contains("100x30"), "{listed}");

    writer.write_all(&[bastion_cli::attach::DETACH_KEY]).await.expect("the detach key");
    let status = tokio::time::timeout(Duration::from_secs(5), control.wait())
        .await
        .expect("the tool ends in 5 seconds after the detach key, with no further key")
        .expect("status");
    assert_eq!(status, ExitStatus::Code(0));
    // The terminal lives on in the engine.
    assert!(engine.ok(&["term", "list"]).contains("running"));
}
