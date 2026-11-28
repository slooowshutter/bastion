//! Tests of card E30 (lead): the real `bastiond` with its Keeper, as two
//! processes. A planned stop and a `kill -9` of the engine, with a shell
//! that prints. CONTRACTS-2.md sections 8.3 and 8.4. Test 5 of
//! ARCHITECTURE.md section 16 runs the same under launchd, 20 times each
//! (`tests/keeper/test5.sh`).

use std::path::Path;
use std::process::{Child, Command, Output, Stdio};
use std::time::{Duration, Instant};

use bastion_core::Paths;

const ENGINE: &str = env!("CARGO_BIN_EXE_bastiond");
const TOOL: &str = env!("CARGO_BIN_EXE_bastion");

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
        .expect("bastiond starts")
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
        "bastion {args:?}: {}",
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
    let store = bastion_store::Store::open_read_only(&Paths::new(root).store()).expect("the store");
    let rows = store.terminals().expect("rows");
    assert_eq!(rows.len(), 1, "{rows:?}");
    (rows[0].pid, rows[0].pid_start)
}

fn alive(process: (u32, u64)) -> bool {
    bastion_term::procinfo::start_time(process.0).ok() == Some(process.1)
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
    // Not `ok`: doctor also looks for `gh`, which a sandbox can hide. This
    // test is about the engine.
    let doctor = String::from_utf8_lossy(&tool(root, &["doctor"]).stdout).into_owned();
    assert!(
        doctor.lines().any(|line| line.starts_with("ok") && line.contains("engine")),
        "{doctor}"
    );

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
        let keeper = bastion_term::keeper::KeeperClient::connect(&socket).await.expect("the Keeper");
        keeper.list().await.expect("list")
    });
    assert!(held.is_empty(), "{held:?}");
    signal(&engine, "-TERM");
    assert!(engine.wait().expect("wait").success());
}

/// Found by the checker of part 2: `bastion workspace git <id> --fetched`
/// waited for a fetch that never comes, for a project with no origin.
#[test]
fn e30_workspace_git_fetched_ends_for_a_project_with_no_origin() {
    let dir = tempfile::Builder::new().prefix("pw").tempdir_in("/tmp").expect("temp dir");
    let top = std::fs::canonicalize(dir.path()).expect("resolve");
    let (root, main, bin) = (top.join("root"), top.join("alpha"), top.join("bin"));
    for folder in [&root, &main, &bin] {
        std::fs::create_dir_all(folder).expect("folder");
    }
    // The engine wants a `gh` in its PATH. This test never runs it.
    std::fs::write(bin.join("gh"), "#!/bin/sh\nexit 1\n").expect("script");
    std::fs::set_permissions(bin.join("gh"), std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("mode");
    let git = |args: &[&str]| {
        let done = Command::new("git")
            .args(["-c", "user.name=Test", "-c", "user.email=test@example.com"])
            .args(args)
            .current_dir(&main)
            .output()
            .expect("git runs");
        assert!(done.status.success(), "git {args:?}: {}", String::from_utf8_lossy(&done.stderr));
    };
    git(&["init", "-q", "-b", "main"]);
    std::fs::write(main.join("README.md"), "# alpha\n").expect("write");
    git(&["add", "."]);
    git(&["commit", "-q", "-m", "first"]);

    let path = format!("{}:{}", bin.display(), std::env::var("PATH").unwrap_or_default());
    let engine = Command::new(ENGINE)
        .args(["--role", "local", "--name", "E30 test", "--root"])
        .arg(&root)
        .env("SHELL", "/bin/sh")
        .env("PATH", path)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .expect("bastiond starts");
    let _reaper = Reaper(vec![engine]);
    engine_ready(&root);
    let project = ok(&root, &["project", "open", main.to_str().expect("utf-8")]);
    let workspace = ok(&root, &["workspace", "create", project.trim()]);
    let workspace = workspace.trim();
    wait_until("the workspace is ready", || ok(&root, &["workspace", "list"]).contains(" ready "));

    let mut asked = Command::new(TOOL)
        .arg("--root")
        .arg(&root)
        .args(["workspace", "git", workspace, "--fetched"])
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .expect("the tool runs");
    let started = Instant::now();
    while asked.try_wait().expect("wait").is_none() {
        if started.elapsed() > Duration::from_secs(10) {
            let _ = asked.kill();
            let _ = asked.wait();
            panic!("workspace git --fetched did not end in 10 seconds for a project with no origin");
        }
        std::thread::sleep(Duration::from_millis(20));
    }
    let output = asked.wait_with_output().expect("output");
    assert!(output.status.success(), "{}", String::from_utf8_lossy(&output.stderr));
    let said = String::from_utf8(output.stdout).expect("utf-8");
    assert!(said.contains("behind 0  ahead 0"), "{said}");
}
