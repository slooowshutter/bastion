//! Acceptance tests of card E406: the MCP client over whole messages and the
//! stdio transport (CONTRACTS-4.md sections 6.2 rules 5 and 6, 6.4 rules 1, 2
//! and 5, 6.5 rules 1, 3 and 5, 16.1).
//!
//! Each test starts `tests/support/fake_mcp_server.py`, which writes every
//! line that it reads to a log file, so a test asserts what the client sent.

use std::path::PathBuf;
use std::pin::pin;
use std::process::Stdio;
use std::time::{Duration, Instant};

use bastion_agent::mcp_client::{McpClient, McpClientError, ServerEvent, ServerTool, StdioTransport};
use bastion_core::limits::{MCP_MESSAGE_MAX_BYTES, MCP_SERVER_TOOLS_MAX};
use serde_json::{Value, json};
use tokio::process::{Child, Command};
use tokio::sync::mpsc::Receiver;
use tokio::time::timeout;

/// The wait given to the client for an answer that comes at once.
const WAIT: Duration = Duration::from_secs(5);
/// The time limit of each step of a test, so a test never hangs.
const STEP: Duration = Duration::from_secs(20);

const SERVER: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/tests/support/fake_mcp_server.py");

/// A running fake server. The process is killed when this is dropped.
struct Server {
    _child: Child,
    log: PathBuf,
    _dir: tempfile::TempDir,
}

impl Server {
    /// Every line that the server read, parsed.
    async fn lines(&self) -> Vec<Value> {
        let text = tokio::fs::read_to_string(&self.log).await.unwrap_or_default();
        text.lines()
            .map(|line| serde_json::from_str(line).unwrap_or_else(|error| panic!("{line}: {error}")))
            .collect()
    }

    /// The lines that the server read with this `method`.
    async fn with_method(&self, method: &str) -> Vec<Value> {
        self.lines().await.into_iter().filter(|line| line["method"] == method).collect()
    }

    /// Waits until the server read a line that `found` accepts, and returns it.
    async fn wait_for(&self, what: &str, found: impl Fn(&Value) -> bool) -> Value {
        let deadline = Instant::now() + STEP;
        loop {
            if let Some(line) = self.lines().await.into_iter().find(|line| found(line)) {
                return line;
            }
            assert!(Instant::now() < deadline, "the server never read {what}: {:?}", self.lines().await);
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
    }
}

/// Starts the fake server with `args` and makes the stdio transport over its pipes.
fn spawn(args: &[String]) -> (Server, StdioTransport) {
    let dir = tempfile::tempdir().expect("a temp folder");
    let log = dir.path().join("server.log");
    let mut child = Command::new("python3")
        .arg(SERVER)
        .arg("--log")
        .arg(&log)
        .args(args)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::inherit())
        .kill_on_drop(true)
        .spawn()
        .expect("python3 starts the fake server");
    let stdin = child.stdin.take().expect("stdin is piped");
    let stdout = child.stdout.take().expect("stdout is piped");
    let transport = StdioTransport::new(stdin, stdout);
    (
        Server {
            _child: child,
            log,
            _dir: dir,
        },
        transport,
    )
}

/// Starts the fake server and the client over it.
async fn connect(args: &[&str]) -> (Server, McpClient, Vec<ServerTool>, Receiver<ServerEvent>) {
    let args: Vec<String> = args.iter().map(|arg| arg.to_string()).collect();
    let (server, transport) = spawn(&args);
    let (client, tools, events) = timeout(STEP, McpClient::start(transport, "test-build", WAIT))
        .await
        .expect("start within the time limit")
        .expect("the handshake succeeds");
    (server, client, tools, events)
}

/// Tool `i` of the fake server, as the client must read it.
fn expected_tool(i: usize) -> ServerTool {
    match i {
        0 => ServerTool {
            name: "echo".into(),
            description: "Echo the text.".into(),
            input_schema: json!({"type": "object", "properties": {"text": {"type": "string"}}}),
            read_only: true,
        },
        _ => ServerTool {
            name: format!("tool-{i}"),
            description: format!("Tool {i}."),
            input_schema: json!({"type": "object"}),
            read_only: false,
        },
    }
}

fn expected_tools(count: usize) -> Vec<ServerTool> {
    (0..count).map(expected_tool).collect()
}

/// The answer of the fake server to a call with the text `text`.
fn text_result(text: &str) -> Value {
    json!({"content": [{"type": "text", "text": text}], "isError": false})
}

/// The `cursor` of each `tools/list` that the server read, `None` for no cursor.
async fn cursors(server: &Server) -> Vec<Option<String>> {
    server
        .with_method("tools/list")
        .await
        .iter()
        .map(|line| line["params"]["cursor"].as_str().map(str::to_string))
        .collect()
}

/// A call through `client` within the time limit of a step.
async fn call(client: &McpClient, arguments: Value, wait: Duration) -> Result<Result<Value, (i64, String)>, McpClientError> {
    timeout(STEP, client.call("echo", arguments, wait))
        .await
        .expect("the call ends within the time limit")
}

#[tokio::test]
async fn e406_handshake_and_list() {
    let (server, _client, tools, _events) = connect(&["--tools", "3"]).await;

    // Missing annotations, readOnlyHint false and readOnlyHint true.
    assert_eq!(tools, expected_tools(3));

    let lines = server.lines().await;
    assert_eq!(lines.len(), 3, "initialize, notifications/initialized, tools/list: {lines:?}");
    assert_eq!(
        lines[0],
        json!({
            "jsonrpc": "2.0",
            "id": 1,
            "method": "initialize",
            "params": {
                "protocolVersion": "2025-06-18",
                "capabilities": {},
                "clientInfo": {"name": "bastion", "version": "test-build"}
            }
        })
    );
    assert_eq!(lines[1]["jsonrpc"], "2.0");
    assert_eq!(lines[1]["method"], "notifications/initialized");
    assert!(lines[1].get("id").is_none(), "a notification has no id: {}", lines[1]);
    assert_eq!(lines[2]["jsonrpc"], "2.0");
    assert_eq!(lines[2]["method"], "tools/list");
    assert_eq!(lines[2]["id"], 2, "the engine numbers its requests: {}", lines[2]);
    assert!(
        lines[2]["params"].get("cursor").is_none(),
        "the first page has no cursor: {}",
        lines[2]
    );
}

#[tokio::test]
async fn e406_list_with_pages() {
    let (server, client, tools, _events) = connect(&["--tools", "5", "--page-size", "2"]).await;

    assert_eq!(tools, expected_tools(5));
    let first = vec![None, Some("page-2".to_string()), Some("page-4".to_string())];
    assert_eq!(cursors(&server).await, first);

    // The list again (6.4 rule 5): page by page, without initialize.
    let again = timeout(STEP, client.list_tools(WAIT))
        .await
        .expect("list within the time limit")
        .expect("list");
    assert_eq!(again, expected_tools(5));
    let mut both = first.clone();
    both.extend(first);
    assert_eq!(cursors(&server).await, both);
    assert_eq!(server.with_method("initialize").await.len(), 1);

    // Every request has its own id.
    let mut ids: Vec<i64> = server
        .lines()
        .await
        .iter()
        .filter_map(|line| line.get("id").and_then(Value::as_i64))
        .collect();
    let count = ids.len();
    ids.sort_unstable();
    ids.dedup();
    assert_eq!(ids.len(), count, "no id two times");
}

#[tokio::test]
async fn e406_list_stops_at_the_max() {
    let above = (MCP_SERVER_TOOLS_MAX + 1).to_string();
    let (_server, client, tools, _events) = connect(&["--tools", &above, "--page-size", "50"]).await;
    assert_eq!(tools.len(), MCP_SERVER_TOOLS_MAX);
    assert_eq!(tools, expected_tools(MCP_SERVER_TOOLS_MAX), "the first tools are kept, in order");

    let again = timeout(STEP, client.list_tools(WAIT))
        .await
        .expect("list within the time limit")
        .expect("list");
    assert_eq!(again, expected_tools(MCP_SERVER_TOOLS_MAX));

    // At the limit, every tool is kept.
    let at = MCP_SERVER_TOOLS_MAX.to_string();
    let (_server, _client, tools, _events) = connect(&["--tools", &at, "--page-size", "50"]).await;
    assert_eq!(tools, expected_tools(MCP_SERVER_TOOLS_MAX));
}

#[tokio::test]
async fn e406_two_calls_at_once() {
    let (server, client, _tools, _events) = connect(&[]).await;
    let start = Instant::now();
    let slow = async {
        let result = call(&client, json!({"text": "slow", "delay_ms": 600}), WAIT).await;
        (result, Instant::now())
    };
    let fast = async {
        // The slow call goes first.
        tokio::time::sleep(Duration::from_millis(100)).await;
        let result = call(&client, json!({"text": "fast"}), WAIT).await;
        (result, Instant::now())
    };
    let ((slow_result, slow_done), (fast_result, fast_done)) = tokio::join!(slow, fast);

    assert_eq!(slow_result.expect("the slow call"), Ok(text_result("slow")));
    assert_eq!(fast_result.expect("the fast call"), Ok(text_result("fast")));
    assert!(fast_done < slow_done, "the fast call does not wait for the slow one");
    assert!(
        fast_done - start < Duration::from_millis(600),
        "the fast call came before the slow answer"
    );

    let calls = server.with_method("tools/call").await;
    assert_eq!(calls.len(), 2);
    assert_eq!(
        calls[0]["params"],
        json!({"name": "echo", "arguments": {"text": "slow", "delay_ms": 600}})
    );
    assert_eq!(calls[1]["params"], json!({"name": "echo", "arguments": {"text": "fast"}}));
    assert!(calls[0]["id"].is_i64() && calls[1]["id"].is_i64());
    assert_ne!(calls[0]["id"], calls[1]["id"]);
}

#[tokio::test]
async fn e406_call_time_limit_sends_cancelled() {
    let (server, client, _tools, _events) = connect(&[]).await;
    let start = Instant::now();
    let result = call(&client, json!({"delay_ms": 10_000}), Duration::from_millis(200)).await;
    assert!(matches!(result, Err(McpClientError::Timeout)), "{result:?}");
    let elapsed = start.elapsed();
    assert!(elapsed >= Duration::from_millis(200), "not before the wait: {elapsed:?}");
    assert!(elapsed < Duration::from_secs(5), "soon after the wait: {elapsed:?}");

    let calls = server.with_method("tools/call").await;
    assert_eq!(calls.len(), 1);
    let id = calls[0]["id"].clone();
    let cancelled = server
        .wait_for("notifications/cancelled", |line| line["method"] == "notifications/cancelled")
        .await;
    assert_eq!(cancelled["jsonrpc"], "2.0");
    assert_eq!(cancelled["params"]["requestId"], id, "{cancelled}");
    assert!(cancelled.get("id").is_none(), "a notification has no id: {cancelled}");

    // The connection goes on.
    let after = call(&client, json!({"text": "after"}), WAIT).await;
    assert_eq!(after.expect("a call after the time limit"), Ok(text_result("after")));
}

#[tokio::test]
async fn e406_dropped_call_sends_cancelled() {
    let (server, client, _tools, _events) = connect(&[]).await;
    {
        let mut pending = pin!(client.call("echo", json!({"delay_ms": 10_000}), STEP));
        let deadline = Instant::now() + STEP;
        // Poll the call until the server read it, then drop it.
        loop {
            tokio::select! {
                result = &mut pending => panic!("the call ended before its answer: {result:?}"),
                _ = tokio::time::sleep(Duration::from_millis(20)) => {}
            }
            if !server.with_method("tools/call").await.is_empty() {
                break;
            }
            assert!(Instant::now() < deadline, "the server never read the call");
        }
    }

    let id = server.with_method("tools/call").await[0]["id"].clone();
    let cancelled = server
        .wait_for("notifications/cancelled", |line| line["method"] == "notifications/cancelled")
        .await;
    assert_eq!(cancelled["params"]["requestId"], id, "{cancelled}");
    assert!(cancelled.get("id").is_none(), "a notification has no id: {cancelled}");

    let after = call(&client, json!({"text": "after"}), WAIT).await;
    assert_eq!(after.expect("a call after the drop"), Ok(text_result("after")));
}

#[tokio::test]
async fn e406_server_ping_is_answered() {
    // The server sends `ping` (id "s-1") and answers the call only after the client answered it.
    let (server, client, _tools, _events) = connect(&["--request-on-call", "ping"]).await;
    let result = call(&client, json!({"text": "after ping"}), WAIT).await;
    assert_eq!(result.expect("the call"), Ok(text_result("after ping")));

    let answer = server.wait_for("the answer to ping", |line| line["id"] == "s-1").await;
    assert_eq!(answer, json!({"jsonrpc": "2.0", "id": "s-1", "result": {}}));
}

#[tokio::test]
async fn e406_other_server_request_gets_method_not_found() {
    let (server, client, _tools, _events) = connect(&["--request-on-call", "roots/list"]).await;
    let result = call(&client, json!({"text": "after roots"}), WAIT).await;
    assert_eq!(result.expect("the call"), Ok(text_result("after roots")));

    let answer = server.wait_for("the answer to roots/list", |line| line["id"] == "s-1").await;
    assert_eq!(answer["jsonrpc"], "2.0");
    assert_eq!(answer["error"]["code"], -32601, "{answer}");
    assert!(answer["error"]["message"].is_string(), "{answer}");
    assert!(answer.get("result").is_none(), "{answer}");
}

#[tokio::test]
async fn e406_list_changed_is_reported() {
    let (_server, client, _tools, mut events) = connect(&["--list-changed-on-call"]).await;
    let result = call(&client, json!({"text": "changed"}), WAIT).await;
    assert_eq!(result.expect("the call"), Ok(text_result("changed")));

    let event = timeout(STEP, events.recv()).await.expect("an event within the time limit");
    assert!(
        matches!(event, Some(ServerEvent::ToolsChanged)),
        "tools/list_changed is ToolsChanged"
    );
}

#[tokio::test]
async fn e406_line_above_max_fails_the_call() {
    let (_server, client, _tools, _events) = connect(&[]).await;

    // A line of exactly the limit, without its line end, passes.
    let at = call(&client, json!({"answer_bytes": MCP_MESSAGE_MAX_BYTES}), STEP).await;
    match at {
        Ok(Ok(result)) => {
            let text = result["content"][0]["text"].as_str().unwrap_or_default();
            assert!(!text.is_empty() && text.bytes().all(|byte| byte == b'x'), "the text of the answer");
        }
        Ok(Err(error)) => panic!("a line at the limit passes: {error:?}"),
        Err(error) => panic!("a line at the limit passes: {error:?}"),
    }

    // One byte more fails the call.
    let above = call(&client, json!({"answer_bytes": MCP_MESSAGE_MAX_BYTES + 1}), STEP).await;
    match above {
        Err(McpClientError::TooLarge) => {}
        Ok(Ok(_)) => panic!("a line above the limit is TooLarge, not a result"),
        other => panic!("a line above the limit is TooLarge: {:?}", other.map(|r| r.map(|_| ()))),
    }
}

#[tokio::test]
async fn e406_process_end_fails_waiting_calls() {
    let (server, client, _tools, mut events) = connect(&[]).await;
    let waiting = async { call(&client, json!({"delay_ms": 10_000}), STEP).await };
    let ending = async {
        server.wait_for("the first call", |line| line["method"] == "tools/call").await;
        // The server ends at once, with no answer.
        call(&client, json!({"exit": true}), STEP).await
    };
    let (waiting, ending) = tokio::join!(waiting, ending);
    assert!(matches!(waiting, Err(McpClientError::Closed)), "{waiting:?}");
    assert!(matches!(ending, Err(McpClientError::Closed)), "{ending:?}");

    let event = timeout(STEP, events.recv()).await.expect("an event within the time limit");
    assert!(matches!(event, Some(ServerEvent::Closed)), "the end of the connection is Closed");

    let later = call(&client, json!({"text": "later"}), WAIT).await;
    assert!(matches!(later, Err(McpClientError::Closed)), "{later:?}");
}

#[tokio::test]
async fn e406_server_error_is_passed() {
    let (_server, client, _tools, _events) = connect(&[]).await;
    let result = call(&client, json!({"error": {"code": -32602, "message": "bad arguments"}}), WAIT).await;
    assert_eq!(result.expect("the call"), Err((-32602, "bad arguments".to_string())));
}

/// A server that, after its list, sleeps, then writes a line far above the
/// size of a pipe before it reads its stdin again.
const WRITES_BEFORE_IT_READS: &str = r#"
import json, sys, time
def send(m):
    sys.stdout.write(json.dumps(m) + "\n"); sys.stdout.flush()
for raw in sys.stdin:
    m = json.loads(raw)
    method, i = m.get("method"), m.get("id")
    if method == "initialize":
        send({"jsonrpc": "2.0", "id": i, "result": {"protocolVersion": "2025-06-18", "capabilities": {}, "serverInfo": {"name": "w", "version": "1"}}})
    elif method == "tools/list":
        send({"jsonrpc": "2.0", "id": i, "result": {"tools": []}})
        time.sleep(0.5)
        send({"jsonrpc": "2.0", "method": "notifications/message", "params": {"data": "y" * 300000}})
    elif method == "tools/call":
        send({"jsonrpc": "2.0", "id": i, "result": {"content": [], "isError": False}})
"#;

/// F1E (finding 7): the client reads while a large line waits to go out. The
/// old reader blocked in the write, the server blocked in its own write, and
/// the call ended with `Timeout`.
#[tokio::test]
async fn e406_large_line_out_does_not_block_reading() {
    let mut child = Command::new("python3")
        .arg("-c")
        .arg(WRITES_BEFORE_IT_READS)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::inherit())
        .kill_on_drop(true)
        .spawn()
        .expect("python3 starts the server");
    let stdin = child.stdin.take().expect("stdin is piped");
    let stdout = child.stdout.take().expect("stdout is piped");
    let (client, _tools, _events) = timeout(STEP, McpClient::start(StdioTransport::new(stdin, stdout), "test", WAIT))
        .await
        .expect("start within the time limit")
        .expect("the handshake succeeds");
    let result = call(&client, json!({"text": "z".repeat(300_000)}), Duration::from_secs(4)).await;
    assert!(matches!(result, Ok(Ok(_))), "{:?}", result.map(|r| r.map(|_| ())));
}
