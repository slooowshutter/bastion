//! Tests of card E30 (lead): the real `pitwalld` with its Keeper, as two
//! processes. A planned stop and a `kill -9` of the engine, with a shell
//! that prints. CONTRACTS-2.md sections 8.3 and 8.4. Test 5 of
//! ARCHITECTURE.md section 16 runs the same under launchd, 20 times each
//! (`tests/keeper/test5.sh`).

use std::path::Path;
use std::process::{Child, Command, Output, Stdio};
use std::time::{Duration, Instant};

use pitwall_core::Paths;

const ENGINE: &str = env!("CARGO_BIN_EXE_pitwalld");
const TOOL: &str = env!("CARGO_BIN_EXE_pitwall");

/// Kills what a test started, also when the test fails.
struct Reaper(Vec<Child>);

impl Drop for Reaper {
    fn drop(&mut self) {
        for child in &mut self.0 {
            let _ = child.kill();
            let _ = child.wait();
        }
    }
}

fn start(role: &str, root: &Path) -> Child {
    Command::new(ENGINE)
        .args(["--role", role, "--name", "E30 test", "--root"])
        .arg(root)
        .env("SHELL", "/bin/sh")
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .expect("pitwalld starts")
}

fn tool(root: &Path, args: &[&str]) -> Output {
    Command::new(TOOL)
        .arg("--root")
        .arg(root)
        .args(args)
        .output()
        .expect("the tool runs")
}

fn ok(root: &Path, args: &[&str]) -> String {
    let output = tool(root, args);
    assert!(
        output.status.success(),
        "pitwall {args:?}: {}",
        String::from_utf8_lossy(&output.stderr)
    );
    String::from_utf8(output.stdout).expect("utf-8")
}

fn wait_until(what: &str, mut ready: impl FnMut() -> bool) {
    let started = Instant::now();
    while !ready() {
        assert!(started.elapsed() < Duration::from_secs(30), "not in 30 seconds: {what}");
        std::thread::sleep(Duration::from_millis(20));
    }
}

fn engine_ready(root: &Path) {
    wait_until("the engine answers", || tool(root, &["term", "list"]).status.success());
}

fn signal(child: &Child, name: &str) {
    assert!(
        Command::new("kill")
            .args([name, &child.id().to_string()])
            .status()
            .expect("kill")
            .success()
    );
}

/// The process of the one terminal, from the store.
fn shell_of(root: &Path) -> (u32, u64) {
    let store = pitwall_store::Store::open_read_only(&Paths::new(root).store()).expect("the store");
    let rows = store.terminals().expect("rows");
    assert_eq!(rows.len(), 1, "{rows:?}");
    (rows[0].pid, rows[0].pid_start)
}

fn alive(process: (u32, u64)) -> bool {
    pitwall_term::procinfo::start_time(process.0).ok() == Some(process.1)
}

#[test]
fn e30_a_restart_of_the_engine_stops_no_terminal() {
    let root = tempfile::Builder::new().prefix("pw").tempdir_in("/tmp").expect("temp dir");
    let root = root.path();
    let mut reaper = Reaper(Vec::new());
    reaper.0.push(start("keeper", root));
    wait_until("the socket of the Keeper", || Paths::new(root).keeper_socket().exists());
    let mut engine = start("local", root);
    engine_ready(root);
    let doctor = ok(root, &["doctor"]);
    assert!(doctor.contains("engine"), "{doctor}");

    let id = ok(root, &["term", "open", "--folder", "/tmp"]).trim().to_string();
    ok(root, &["term", "input", &id, "MARK=kept; echo before-$((40+2))"]);
    wait_until("the first output", || ok(root, &["term", "read", &id]).contains("before-42"));
    let shell = shell_of(root);
    assert!(alive(shell));

    // 1. Three planned stops: SIGTERM, status 0, and the shell is untouched.
    for round in 0..3 {
        signal(&engine, "-TERM");
        let status = engine.wait().expect("wait");
        assert!(status.success(), "round {round}: the planned stop ended with {status}");
        assert!(alive(shell), "round {round}: the planned stop ended the shell");
        engine = start("local", root);
        engine_ready(root);
        let list = ok(root, &["term", "list"]);
        assert!(list.contains(&id) && list.contains("running"), "round {round}: {list}");
    }
    ok(root, &["term", "input", &id, "echo planned-$MARK"]);
    wait_until("the same shell answers after the planned stops", || {
        ok(root, &["term", "read", &id]).contains("planned-kept")
    });
    let screen = ok(root, &["term", "read", &id]);
    assert!(
        screen.contains("before-42") && !screen.contains("restarted"),
        "no mark after a planned stop: {screen}"
    );

    // 2. Three crashes: kill -9. The shell lives, and the place is marked.
    for round in 0..3 {
        signal(&engine, "-KILL");
        engine.wait().expect("wait");
        assert!(alive(shell), "round {round}: the crash of the engine ended the shell");
        engine = start("local", root);
        engine_ready(root);
    }
    ok(root, &["term", "input", &id, "echo crashed-$MARK"]);
    wait_until("the same shell answers after the crashes", || {
        ok(root, &["term", "read", &id]).contains("crashed-kept")
    });
    let screen = ok(root, &["term", "read", &id]);
    assert!(
        screen.contains("engine restarted: output may be missing here"),
        "the mark of a crash: {screen}"
    );
    assert_eq!(shell_of(root), shell, "the same process through six restarts");

    // 3. A shell that ends while the engine is down.
    signal(&engine, "-TERM");
    engine.wait().expect("wait");
    assert!(
        Command::new("kill")
            .args(["-9", &shell.0.to_string()])
            .status()
            .expect("kill")
            .success()
    );
    engine = start("local", root);
    engine_ready(root);
    wait_until("the terminal shows as ended", || ok(root, &["term", "list"]).contains("exited"));

    // 4. After the close, the Keeper holds nothing.
    ok(root, &["term", "close", &id]);
    let socket = Paths::new(root).keeper_socket();
    let held = tokio::runtime::Runtime::new().expect("runtime").block_on(async {
        let keeper = pitwall_term::keeper::KeeperClient::connect(&socket).await.expect("the Keeper");
        keeper.list().await.expect("list")
    });
    assert!(held.is_empty(), "{held:?}");
    signal(&engine, "-TERM");
    assert!(engine.wait().expect("wait").success());
}
