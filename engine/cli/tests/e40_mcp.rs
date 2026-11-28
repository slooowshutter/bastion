//! Acceptance tests of card E40: `bastion mcp`, the program side of the
//! tool hub (CONTRACTS-3.md section 16.1), against the real `bastiond`.
//!
//! `mcp::run` gets a connection to the engine, the lines of an agent as
//! bytes, and a buffer for its output. The chat is made with the tool
//! `bastion`, as in the test of card E37. `claude` is a stand-in script:
//! the real one never runs here, and no prompt is sent.
//!
//! These tests need the command `hub_call` in the engine (the lead's
//! wiring). Until then the engine answers `hub_call` with an error, and
//! each test that waits for a reply fails at that answer.

use std::path::{Path, PathBuf};
use std::process::{Child, Command, Output, Stdio};
use std::time::{Duration, Instant};

use bastion_cli::mcp::run;
use bastion_cli::tool::connect;
use bastion_core::Paths;
use bastion_core::limits::HUB_MESSAGE_MAX_BYTES;
use serde_json::{Value, json};

const ENGINE: &str = env!("CARGO_BIN_EXE_bastiond");
const TOOL: &str = env!("CARGO_BIN_EXE_bastion");
const REPLAY: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/claude-stream/replay_agent.py");

const INITIALIZE: &str = r#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"claude-code","version":"2.1.322"}}}"#;
const INITIALIZED: &str = r#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#;
const TOOLS_LIST: &str = r#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#;
const PING: &str = r#"{"jsonrpc":"2.0","id":3,"method":"ping"}"#;

/// What `run` writes for a line that is too large.
const TOO_LARGE: &str = r#"{"jsonrpc":"2.0","id":null,"error":{"code":-32600,"message":"message too large"}}"#;

/// An engine with one chat. The engine is killed when this is dropped,
/// also when the test fails.
struct World {
    engine: Child,
    root: PathBuf,
    chat: String,
    _dir: tempfile::TempDir,
}

impl Drop for World {
    fn drop(&mut self) {
        self.stop();
    }
}

impl World {
    fn stop(&mut self) {
        let _ = self.engine.kill();
        let _ = self.engine.wait();
    }
}

fn tool(top: &Path, args: &[&str]) -> Output {
    Command::new(TOOL)
        .arg("--root")
        .arg(top.join("root"))
        .args(args)
        .env("HOME", top.join("home"))
        .output()
        .expect("the tool runs")
}

fn ok(top: &Path, args: &[&str]) -> String {
    let output = tool(top, args);
    assert!(
        output.status.success(),
        "bastion {args:?}: {}",
        String::from_utf8_lossy(&output.stderr)
    );
    String::from_utf8(output.stdout).expect("utf-8")
}

/// Starts an engine with the role `local` on a root under a temp folder,
/// opens a plain folder as a project, and makes one chat in its workspace.
fn world() -> World {
    let dir = tempfile::Builder::new().prefix("pw-e40-").tempdir_in("/tmp").expect("temp dir");
    let top = std::fs::canonicalize(dir.path()).expect("resolve");
    let folder = top.join("home/Code/plain");
    for made in [top.join("root/state"), folder.clone()] {
        std::fs::create_dir_all(made).expect("folder");
    }
    std::fs::write(folder.join("notes.txt"), "plain\n").expect("file");
    let claude = top.join("claude");
    let script = format!(
        "#!/bin/sh\nif [ \"$1\" = --version ]; then echo '9.9.9 (stand-in)'; exit 0; fi\n\
         exec python3 '{REPLAY}' --fixture text \"$@\"\n"
    );
    std::fs::write(&claude, script).expect("script");
    std::fs::set_permissions(&claude, std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("mode");
    let settings = format!("{{\"claude_path\": \"{}\"}}", claude.display());
    std::fs::write(top.join("root/state/settings.json"), settings).expect("settings");

    let engine = Command::new(ENGINE)
        .args(["--role", "local", "--name", "E40 test", "--root"])
        .arg(top.join("root"))
        .env("SHELL", "/bin/sh")
        .env("HOME", top.join("home"))
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .expect("bastiond starts");
    let mut world = World {
        engine,
        root: top.join("root"),
        chat: String::new(),
        _dir: dir,
    };
    let started = Instant::now();
    while !tool(&top, &["term", "list"]).status.success() {
        assert!(started.elapsed() < Duration::from_secs(60), "the engine does not answer");
        std::thread::sleep(Duration::from_millis(30));
    }
    ok(&top, &["project", "open", folder.to_str().expect("utf-8")]);
    let workspace = ok(&top, &["workspace", "list"])
        .split_whitespace()
        .next()
        .unwrap_or_default()
        .to_string();
    world.chat = ok(&top, &["chat", "new", &workspace]).trim().to_string();
    world
}

/// Runs `mcp::run` for a chat with these bytes as the input of the agent,
/// on a new connection. Gives the result and what `run` wrote.
async fn carry(world: &World, chat: &str, input: &[u8]) -> (Result<(), String>, String) {
    let mut client = connect(&Paths::new(&world.root)).await.expect("a connection to the engine");
    let mut output: Vec<u8> = Vec::new();
    let result = tokio::time::timeout(Duration::from_secs(60), run(&mut client, chat, input, &mut output))
        .await
        .expect("run ends at the end of its input");
    (result, String::from_utf8(output).expect("utf-8"))
}

/// The lines of an output, each read as JSON. Every line ends with `\n`.
fn replies(output: &str) -> Vec<Value> {
    assert!(output.is_empty() || output.ends_with('\n'), "each reply ends its line: {output:?}");
    output
        .lines()
        .map(|line| serde_json::from_str(line).unwrap_or_else(|error| panic!("{line}: {error}")))
        .collect()
}

#[tokio::test(flavor = "multi_thread")]
async fn e40_initialize_and_tools_list_give_two_lines_in_order() {
    let world = world();
    let input = format!("{INITIALIZE}\n{TOOLS_LIST}\n");
    let (result, output) = carry(&world, &world.chat, input.as_bytes()).await;
    assert_eq!(result, Ok(()));
    let lines = replies(&output);
    assert_eq!(lines.len(), 2, "{output}");
    assert_eq!(lines[0]["jsonrpc"], "2.0");
    assert_eq!(lines[0]["id"], 1);
    assert_eq!(lines[0]["result"]["protocolVersion"], "2025-06-18");
    assert_eq!(lines[0]["result"]["capabilities"], json!({"tools": {}}));
    assert_eq!(lines[0]["result"]["serverInfo"]["name"], "bastion");
    assert_eq!(lines[1]["id"], 2);
    assert_eq!(lines[1]["result"]["tools"][0]["name"], "workspace_info");
}

#[tokio::test(flavor = "multi_thread")]
async fn e40_a_notification_gives_no_line() {
    let world = world();
    let (result, output) = carry(&world, &world.chat, format!("{INITIALIZED}\n").as_bytes()).await;
    assert_eq!(result, Ok(()));
    assert_eq!(output, "");

    // Between two requests, it leaves no gap and no empty line.
    let input = format!("{INITIALIZE}\n{INITIALIZED}\n{PING}\n");
    let (result, output) = carry(&world, &world.chat, input.as_bytes()).await;
    assert_eq!(result, Ok(()));
    let lines = replies(&output);
    assert_eq!(lines.len(), 2, "{output}");
    assert_eq!(lines[1], json!({"jsonrpc": "2.0", "id": 3, "result": {}}));
}

#[tokio::test(flavor = "multi_thread")]
async fn e40_the_end_of_the_input_ends_run_with_ok() {
    let world = world();
    // No input at all.
    let (result, output) = carry(&world, &world.chat, b"").await;
    assert_eq!(result, Ok(()));
    assert_eq!(output, "");

    // A last line with no line end is a line. An empty line, a line of
    // spaces and a `\r` before the line end are not part of a message.
    let input = format!("\n{PING}\r\n   \n\t\n{TOOLS_LIST}");
    let (result, output) = carry(&world, &world.chat, input.as_bytes()).await;
    assert_eq!(result, Ok(()));
    let lines = replies(&output);
    assert_eq!(lines.len(), 2, "{output}");
    assert_eq!(lines[0], json!({"jsonrpc": "2.0", "id": 3, "result": {}}));
    assert_eq!(lines[1]["id"], 2);
}

#[tokio::test(flavor = "multi_thread")]
async fn e40_a_line_above_the_limit_gets_an_error_line_and_the_next_line_works() {
    let world = world();
    // A valid request of one byte above the limit.
    let head = r#"{"jsonrpc":"2.0","id":9,"method":"ping","params":{"pad":""#;
    let tail = r#""}}"#;
    let pad = "x".repeat(HUB_MESSAGE_MAX_BYTES + 1 - head.len() - tail.len());
    let big = format!("{head}{pad}{tail}");
    assert_eq!(big.len(), HUB_MESSAGE_MAX_BYTES + 1);

    let input = format!("{big}\n{PING}\n");
    let (result, output) = carry(&world, &world.chat, input.as_bytes()).await;
    assert_eq!(result, Ok(()));
    assert_eq!(output.lines().next(), Some(TOO_LARGE), "the first line is the error of the program");
    let lines = replies(&output);
    assert_eq!(lines.len(), 2, "{} bytes of output", output.len());
    assert_eq!(
        lines[0],
        json!({"jsonrpc": "2.0", "id": null, "error": {"code": -32600, "message": "message too large"}})
    );
    assert_eq!(lines[1], json!({"jsonrpc": "2.0", "id": 3, "result": {}}));

    // A line of exactly the limit is sent: the hub answers it.
    let fits = format!("{head}{}{tail}", &pad[1..]);
    assert_eq!(fits.len(), HUB_MESSAGE_MAX_BYTES);
    let (result, output) = carry(&world, &world.chat, format!("{fits}\n").as_bytes()).await;
    assert_eq!(result, Ok(()));
    assert_eq!(replies(&output), [json!({"jsonrpc": "2.0", "id": 9, "result": {}})]);
}

#[tokio::test(flavor = "multi_thread")]
async fn e40_a_line_that_is_not_json_is_answered_by_the_hub() {
    let world = world();
    let (result, output) = carry(&world, &world.chat, format!("hello\n{PING}\n").as_bytes()).await;
    assert_eq!(result, Ok(()));
    let lines = replies(&output);
    assert_eq!(lines.len(), 2, "{output}");
    assert_eq!(lines[0]["id"], Value::Null);
    assert_eq!(lines[0]["error"]["code"], -32700);
    assert_eq!(lines[1]["id"], 3);
}

#[tokio::test(flavor = "multi_thread")]
async fn e40_an_error_of_the_engine_ends_run_with_its_cause() {
    let mut world = world();

    // A chat that the engine does not know: the command fails, and `run`
    // ends with the text of the engine. Nothing goes to the agent.
    let unknown = "99999999-9999-4999-8999-999999999999";
    let (result, output) = carry(&world, unknown, format!("{PING}\n{PING}\n").as_bytes()).await;
    let cause = result.expect_err("an unknown chat");
    assert!(!cause.is_empty());
    assert_eq!(output, "");

    // The engine goes away while `run` holds the connection.
    let mut client = connect(&Paths::new(&world.root)).await.expect("a connection to the engine");
    world.stop();
    let mut output: Vec<u8> = Vec::new();
    let result = tokio::time::timeout(
        Duration::from_secs(60),
        run(&mut client, &world.chat, format!("{PING}\n").as_bytes(), &mut output),
    )
    .await
    .expect("run ends when the engine is gone");
    let cause = result.expect_err("the engine closed the connection");
    assert!(!cause.is_empty());
    assert!(output.is_empty());
}
