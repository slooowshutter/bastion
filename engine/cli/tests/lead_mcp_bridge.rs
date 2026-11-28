//! Review findings 7 and 16: `bastion mcp`, the stdio MCP server of a chat
//! (CONTRACTS-3.md 16.1), as the real program against the real `bastiond`.
//! An agent keeps this process for its whole session: it can stay silent
//! for long, and a broken one can write a line with no end.

use std::path::{Path, PathBuf};
use std::process::{Child, Command, Output, Stdio};
use std::time::{Duration, Instant};

use bastion_core::limits::{HUB_MESSAGE_MAX_BYTES, PING_TIMEOUT};
use serde_json::Value;
use tokio::io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader, Lines};
use tokio::process::{ChildStderr, ChildStdin, ChildStdout};

const ENGINE: &str = env!("CARGO_BIN_EXE_bastiond");
const TOOL: &str = env!("CARGO_BIN_EXE_bastion");
const REPLAY: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/claude-stream/replay_agent.py");

const INITIALIZE: &str = r#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"claude-code","version":"2.1.322"}}}"#;
const INITIALIZED: &str = r#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#;
const PING: &str = r#"{"jsonrpc":"2.0","id":3,"method":"ping"}"#;
// Not a `tools/call`: those go side by side in part 4 (card E405). A
// `tools/list` still needs the engine connection, through the hub.
const TOOLS_LIST: &str = r#"{"jsonrpc":"2.0","id":4,"method":"tools/list"}"#;
const TOO_LARGE: &str = r#"{"jsonrpc":"2.0","id":null,"error":{"code":-32600,"message":"message too large"}}"#;

/// An engine with one chat, killed when this is dropped.
struct World {
    engine: Child,
    top: PathBuf,
    chat: String,
    _dir: tempfile::TempDir,
}

impl Drop for World {
    fn drop(&mut self) {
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

/// An engine with the role `local`, a plain folder as its project, and one
/// chat in its workspace. As in the tests of card E40.
fn world() -> World {
    let dir = tempfile::Builder::new().prefix("pw-mcp-").tempdir_in("/tmp").expect("temp dir");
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
        .args(["--role", "local", "--name", "MCP test", "--root"])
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
        top: top.clone(),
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

/// `bastion mcp --chat <chat>`, as an agent starts it.
struct Bridge {
    process: tokio::process::Child,
    input: Option<ChildStdin>,
    output: Lines<BufReader<ChildStdout>>,
    errors: ChildStderr,
}

impl Bridge {
    fn start(world: &World) -> Bridge {
        let mut process = tokio::process::Command::new(TOOL)
            .arg("--root")
            .arg(world.top.join("root"))
            .args(["mcp", "--chat", &world.chat])
            .env("HOME", world.top.join("home"))
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .kill_on_drop(true)
            .spawn()
            .expect("bastion mcp starts");
        Bridge {
            input: process.stdin.take(),
            output: BufReader::new(process.stdout.take().expect("stdout")).lines(),
            errors: process.stderr.take().expect("stderr"),
            process,
        }
    }

    async fn send(&mut self, bytes: &[u8]) {
        let input = self.input.as_mut().expect("the input is open");
        input.write_all(bytes).await.expect("the bridge takes its input");
        input.flush().await.expect("flush");
    }

    /// The next line of the bridge. When it ended instead, the test fails
    /// with what it said on stderr.
    async fn line(&mut self) -> String {
        let line = tokio::time::timeout(Duration::from_secs(30), self.output.next_line())
            .await
            .expect("a line in 30 seconds")
            .expect("the output reads");
        if let Some(line) = line {
            return line;
        }
        let mut said = String::new();
        let _ = self.errors.read_to_string(&mut said).await;
        let status = self.process.wait().await.expect("wait");
        panic!("the bridge ended with {status}: {said}");
    }

    async fn reply(&mut self) -> Value {
        let line = self.line().await;
        serde_json::from_str(&line).unwrap_or_else(|error| panic!("{line}: {error}"))
    }

    /// Closes the input, which ends the bridge with status 0.
    async fn end(mut self) {
        drop(self.input.take());
        let status = tokio::time::timeout(Duration::from_secs(30), self.process.wait())
            .await
            .expect("the bridge ends with its input")
            .expect("wait");
        assert!(status.success(), "{status}");
    }

    /// The resident memory of the bridge process, in KiB.
    fn resident_kib(&self) -> u64 {
        let pid = self.process.id().expect("the bridge runs").to_string();
        let ps = Command::new("ps").args(["-o", "rss=", "-p", &pid]).output().expect("ps runs");
        let text = String::from_utf8_lossy(&ps.stdout);
        text.trim().parse().unwrap_or_else(|error| panic!("ps said {text:?}: {error}"))
    }
}

/// Printable bytes that do not repeat inside a page, so that the memory of
/// the bridge cannot compress them away. No space and no line end.
fn noise(length: usize) -> Vec<u8> {
    let mut state: u64 = 0x9E37_79B9_7F4A_7C15;
    (0..length)
        .map(|_| {
            state ^= state << 13;
            state ^= state >> 7;
            state ^= state << 17;
            b'!' + (state % 94) as u8
        })
        .collect()
}

#[tokio::test(flavor = "multi_thread")]
async fn lead_an_idle_mcp_bridge_keeps_its_engine_connection_and_its_partial_line() {
    // Review finding 7: the engine closed the connection of a bridge that
    // waited for its stdin longer than PING_TIMEOUT.
    let world = world();
    let mut bridge = Bridge::start(&world);
    bridge.send(format!("{INITIALIZE}\n{INITIALIZED}\n").as_bytes()).await;
    let initialized = bridge.reply().await;
    assert_eq!(initialized["id"], 1, "{initialized}");

    // The agent thinks for longer than the engine waits for a silent
    // client, with half of its next line written: the pings of that wait
    // must keep the connection and lose no byte of the line.
    let (head, tail) = TOOLS_LIST.split_at(TOOLS_LIST.len() / 2);
    bridge.send(head.as_bytes()).await;
    tokio::time::sleep(PING_TIMEOUT + Duration::from_secs(2)).await;
    bridge.send(format!("{tail}\n").as_bytes()).await;
    let reply = bridge.reply().await;
    assert_eq!(reply["id"], 4, "{reply}");
    let tools = reply["result"]["tools"].as_array().cloned().unwrap_or_default();
    assert!(tools.iter().any(|tool| tool["name"] == "workspace_info"), "{reply}");
    bridge.end().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn lead_an_endless_mcp_line_is_not_held_in_memory_and_the_next_line_works() {
    // Review finding 16: the bridge held a line in memory up to its end
    // before it checked the limit.
    let world = world();
    let mut bridge = Bridge::start(&world);
    bridge.send(format!("{PING}\n").as_bytes()).await;
    assert_eq!(bridge.reply().await["id"], 3);
    let before = bridge.resident_kib();

    // 256 times the limit with no line end yet. Each write returns once the
    // bridge has taken all but a pipe buffer of it.
    let part = noise(HUB_MESSAGE_MAX_BYTES);
    for _ in 0..256 {
        bridge.send(&part).await;
    }
    let grown = bridge.resident_kib().saturating_sub(before);
    let bound = (16 * HUB_MESSAGE_MAX_BYTES / 1024) as u64;
    assert!(grown < bound, "the bridge grew by {grown} KiB for a line it does not send");

    // The end of that line: one error line for it, then the next request works.
    bridge.send(format!("\n{PING}\n").as_bytes()).await;
    assert_eq!(bridge.line().await, TOO_LARGE);
    assert_eq!(bridge.reply().await["id"], 3);
    bridge.end().await;
}
