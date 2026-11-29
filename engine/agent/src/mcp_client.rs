//! Card E406. The MCP client of the engine, over a transport of whole
//! JSON-RPC messages (CONTRACTS-4.md sections 6.2 rules 5 and 6, 6.4 rules 1,
//! 2 and 5, 6.5 rules 1, 3 and 5).
//!
//! One reader task owns the transport and routes each answer to its call by
//! `id`. The engine numbers its own requests from 1 for each connection. The
//! client offers no capability: a `ping` of the server gets `{}`, any other
//! request of the server gets -32601. The arguments and the result of a call
//! are never logged.

use std::collections::HashMap;
use std::future::Future;
use std::sync::atomic::{AtomicBool, AtomicI64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use bastion_core::limits::{MCP_MESSAGE_MAX_BYTES, MCP_SERVER_TOOLS_MAX};
use serde_json::{Value, json};
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio::sync::{mpsc, oneshot};

/// The server speaks JSON-RPC 2.0.
const JSONRPC: &str = "2.0";
/// The one protocol version that this client speaks (6.4 rule 1).
const PROTOCOL_VERSION: &str = "2025-06-18";
/// Messages that wait to go out. Enough for the calls of every chat.
const OUTGOING_CAP: usize = 64;
/// Events that wait to be read. A reader that is not drained must not block.
const EVENTS_CAP: usize = 64;
/// The method of a notification of the client.
const CANCELLED: &str = "notifications/cancelled";
/// The event that the server sends when its tool list changes (6.4 rule 5).
const TOOLS_CHANGED: &str = "notifications/tools/list_changed";

/// Carries whole JSON-RPC messages. `send` returns when the message is handed over, never when
/// its answer comes; answers and requests of the server come through `recv`.
pub trait McpTransport: Send + 'static {
    fn send(&mut self, message: String) -> impl Future<Output = Result<(), McpClientError>> + Send;
    /// `Ok(None)`: the connection ended.
    fn recv(&mut self) -> impl Future<Output = Result<Option<String>, McpClientError>> + Send;
}

/// The stdio transport (6.2 rule 5): one message for each line, both ways. A
/// line above `MCP_MESSAGE_MAX_BYTES` is read to its end and dropped, and is
/// `McpClientError::TooLarge`. A private writer task owns stdin, so `send`
/// only hands the line over and reading never waits for a write: a server
/// that writes a large line before it reads its stdin cannot block the client.
pub struct StdioTransport {
    /// Until the first `send`, which starts the writer task with it.
    stdin: Option<tokio::process::ChildStdin>,
    writer: Option<mpsc::Sender<Vec<u8>>>,
    reader: BufReader<tokio::process::ChildStdout>,
    /// The bytes of the line that is being read, kept in `self` so a cancelled
    /// `recv` loses nothing.
    line: Vec<u8>,
    /// True while a line above the limit is read to its end and dropped.
    over: bool,
    _private: (),
}

impl StdioTransport {
    /// Over the pipes of a server process that the engine started.
    pub fn new(stdin: tokio::process::ChildStdin, stdout: tokio::process::ChildStdout) -> StdioTransport {
        StdioTransport {
            stdin: Some(stdin),
            writer: None,
            reader: BufReader::new(stdout),
            line: Vec::new(),
            over: false,
            _private: (),
        }
    }
}

impl McpTransport for StdioTransport {
    #[allow(clippy::manual_async_fn)]
    fn send(&mut self, message: String) -> impl Future<Output = Result<(), McpClientError>> + Send {
        async move {
            let mut bytes = message.into_bytes();
            if !bytes.ends_with(b"\n") {
                bytes.push(b'\n');
            }
            if let Some(stdin) = self.stdin.take() {
                let (writer, lines) = mpsc::channel(OUTGOING_CAP);
                tokio::spawn(write_lines(stdin, lines));
                self.writer = Some(writer);
            }
            let writer = self.writer.as_ref().ok_or(McpClientError::Closed)?;
            writer
                .send(bytes)
                .await
                .map_err(|_| McpClientError::Transport("the stdin of the server is closed".into()))
        }
    }

    #[allow(clippy::manual_async_fn)]
    fn recv(&mut self) -> impl Future<Output = Result<Option<String>, McpClientError>> + Send {
        async move {
            loop {
                let chunk = self
                    .reader
                    .fill_buf()
                    .await
                    .map_err(|error| McpClientError::Transport(error.to_string()))?;
                if chunk.is_empty() {
                    // The connection ended. A partial line is the last message.
                    if self.over {
                        self.over = false;
                        return Err(McpClientError::TooLarge);
                    }
                    if self.line.is_empty() {
                        return Ok(None);
                    }
                    let line = std::mem::take(&mut self.line);
                    return Ok(Some(String::from_utf8_lossy(&line).into_owned()));
                }
                match chunk.iter().position(|&byte| byte == b'\n') {
                    Some(end) => {
                        if self.over {
                            self.over = false;
                            self.reader.consume(end + 1);
                            return Err(McpClientError::TooLarge);
                        }
                        if self.line.len() + end > MCP_MESSAGE_MAX_BYTES {
                            self.line.clear();
                            self.reader.consume(end + 1);
                            return Err(McpClientError::TooLarge);
                        }
                        self.line.extend_from_slice(&chunk[..end]);
                        self.reader.consume(end + 1);
                        let line = std::mem::take(&mut self.line);
                        return Ok(Some(String::from_utf8_lossy(&line).into_owned()));
                    }
                    None => {
                        let len = chunk.len();
                        if !self.over {
                            if self.line.len() + len > MCP_MESSAGE_MAX_BYTES {
                                self.over = true;
                                self.line.clear();
                            } else {
                                self.line.extend_from_slice(chunk);
                            }
                        }
                        self.reader.consume(len);
                    }
                }
            }
        }
    }
}

/// The writer task of a `StdioTransport`. It ends, and closes stdin, when the
/// transport is dropped or a write fails.
async fn write_lines(mut stdin: tokio::process::ChildStdin, mut lines: mpsc::Receiver<Vec<u8>>) {
    while let Some(line) = lines.recv().await {
        let written = match stdin.write_all(&line).await {
            Ok(()) => stdin.flush().await,
            Err(error) => Err(error),
        };
        if let Err(error) = written {
            tracing::warn!(%error, "a line to the stdin of a server was not written");
            return;
        }
    }
}

/// One tool of a `tools/list` of a server.
#[derive(Debug, Clone, PartialEq)]
pub struct ServerTool {
    pub name: String,
    pub description: String,
    /// `inputSchema` as the server gave it.
    pub input_schema: serde_json::Value,
    /// `annotations.readOnlyHint` of the server; false when missing.
    pub read_only: bool,
}

/// Why a request of the client failed.
#[derive(Debug, thiserror::Error)]
pub enum McpClientError {
    #[error("the server did not answer in time")]
    Timeout,
    #[error("the server did not speak MCP: {0}")]
    NotMcp(String),
    #[error("the connection ended")]
    Closed,
    #[error("a message above the limit")]
    TooLarge,
    #[error("{0}")]
    Transport(String),
}

/// The answer that the reader task hands to a waiting call.
enum Answer {
    /// The `result` of the server.
    Result(Value),
    /// The JSON-RPC error of the server.
    Error(i64, String),
    /// The answer was not valid, or the connection failed.
    Failed(McpClientError),
}

/// Why every waiting call is failed at once.
#[derive(Clone, Copy)]
enum Failure {
    Closed,
    TooLarge,
}

impl Failure {
    fn error(self) -> McpClientError {
        match self {
            Failure::Closed => McpClientError::Closed,
            Failure::TooLarge => McpClientError::TooLarge,
        }
    }
}

/// What the client sends to the reader task.
enum Outgoing {
    Message(String),
    /// The client ends the connection.
    Close,
}

/// The state that the client and the reader task share. It holds no transport,
/// so the reader task ends when the last client is dropped.
struct Shared {
    /// One sender for each request that waits, by its `id`.
    pending: Mutex<HashMap<i64, oneshot::Sender<Answer>>>,
    events: mpsc::Sender<ServerEvent>,
    closed: AtomicBool,
}

/// The inside of a `McpClient`.
struct Inner {
    shared: Arc<Shared>,
    outgoing: mpsc::Sender<Outgoing>,
    next_id: AtomicI64,
}

/// A connection to one outside server, shared by every chat (6.2 rule 6).
#[derive(Clone)]
pub struct McpClient {
    inner: Arc<Inner>,
    _private: (),
}

/// What the server tells outside an answer.
pub enum ServerEvent {
    /// `notifications/tools/list_changed` (6.4 rule 5).
    ToolsChanged,
    /// The connection ended.
    Closed,
}

/// Removes the entry of a call that is done, or sends `notifications/cancelled`
/// for a call that is dropped before its answer.
struct PendingGuard {
    inner: Arc<Inner>,
    id: i64,
    /// False: the call got its answer, and nothing is sent.
    armed: bool,
}

impl Drop for PendingGuard {
    fn drop(&mut self) {
        if let Ok(mut pending) = self.inner.shared.pending.lock() {
            pending.remove(&self.id);
        }
        if self.armed {
            let message = json!({
                "jsonrpc": JSONRPC,
                "method": CANCELLED,
                "params": {"requestId": self.id},
            })
            .to_string();
            if self.inner.outgoing.try_send(Outgoing::Message(message)).is_err() {
                tracing::warn!(id = self.id, "a cancelled notification was dropped");
            }
        }
    }
}

impl McpClient {
    /// The handshake of 6.4 rule 1 within `wait` for each answer, then the list. One reader task.
    /// `initialize` sends exactly
    /// `{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"bastion","version":<version>}}`,
    /// then `notifications/initialized`, then `tools/list` page by page (`cursor`) until no
    /// `nextCursor`, at most `MCP_SERVER_TOOLS_MAX` tools (the rest is dropped and logged).
    pub async fn start<T: McpTransport>(
        transport: T,
        version: &str,
        wait: Duration,
    ) -> Result<(McpClient, Vec<ServerTool>, tokio::sync::mpsc::Receiver<ServerEvent>), McpClientError> {
        let (outgoing, outgoing_rx) = mpsc::channel(OUTGOING_CAP);
        let (events, events_rx) = mpsc::channel(EVENTS_CAP);
        let shared = Arc::new(Shared {
            pending: Mutex::new(HashMap::new()),
            events,
            closed: AtomicBool::new(false),
        });
        let reader = tokio::spawn(reader_loop(transport, shared.clone(), outgoing_rx));
        let client = McpClient {
            inner: Arc::new(Inner {
                shared,
                outgoing,
                next_id: AtomicI64::new(0),
            }),
            _private: (),
        };

        let result = client.handshake(version, wait).await;
        match result {
            Ok(tools) => Ok((client, tools, events_rx)),
            Err(error) => {
                reader.abort();
                Err(error)
            }
        }
    }

    async fn handshake(&self, version: &str, wait: Duration) -> Result<Vec<ServerTool>, McpClientError> {
        let params = json!({
            "protocolVersion": PROTOCOL_VERSION,
            "capabilities": {},
            "clientInfo": {"name": "bastion", "version": version},
        });
        match self.request("initialize", params, wait).await? {
            Ok(_) => {}
            Err((code, message)) => {
                return Err(McpClientError::NotMcp(format!("initialize answered with error {code}: {message}")));
            }
        }
        let initialized = json!({"jsonrpc": JSONRPC, "method": "notifications/initialized"}).to_string();
        self.inner
            .outgoing
            .send(Outgoing::Message(initialized))
            .await
            .map_err(|_| McpClientError::Closed)?;
        self.list_tools(wait).await
    }

    /// `tools/list` again, page by page, each page within `wait` (6.4 rule 5).
    pub async fn list_tools(&self, wait: Duration) -> Result<Vec<ServerTool>, McpClientError> {
        let mut tools: Vec<ServerTool> = Vec::new();
        let mut cursor: Option<String> = None;
        loop {
            if tools.len() >= MCP_SERVER_TOOLS_MAX {
                tracing::warn!("the server gave more than the tool limit; the rest is dropped");
                break;
            }
            let params = match &cursor {
                Some(cursor) => json!({"cursor": cursor}),
                None => json!({}),
            };
            let result = match self.request("tools/list", params, wait).await? {
                Ok(result) => result,
                Err((code, message)) => {
                    return Err(McpClientError::NotMcp(format!("tools/list answered with error {code}: {message}")));
                }
            };
            let page = result.get("tools").and_then(Value::as_array).cloned().unwrap_or_default();
            for entry in &page {
                if tools.len() >= MCP_SERVER_TOOLS_MAX {
                    tracing::warn!("the server gave more than the tool limit; the rest is dropped");
                    break;
                }
                match parse_tool(entry) {
                    Some(tool) => tools.push(tool),
                    None => tracing::warn!("a tool of the server is not valid and is dropped"),
                }
            }
            match result.get("nextCursor").and_then(Value::as_str) {
                Some(next) if tools.len() < MCP_SERVER_TOOLS_MAX => cursor = Some(next.to_string()),
                _ => break,
            }
        }
        Ok(tools)
    }

    /// `tools/call` with `name` = `tool` and `arguments` (6.5 rule 1). `Ok(Ok(result))`: the
    /// `result` of the server; `Ok(Err((code, message)))`: its JSON-RPC error. No answer within
    /// `wait`: `notifications/cancelled` goes to the server and the answer is `Timeout`.
    /// Dropping the future before the answer sends `notifications/cancelled` for it.
    pub async fn call(
        &self,
        tool: &str,
        arguments: serde_json::Value,
        wait: Duration,
    ) -> Result<Result<serde_json::Value, (i64, String)>, McpClientError> {
        let params = json!({"name": tool, "arguments": arguments});
        self.request("tools/call", params, wait).await
    }

    /// Ends the connection: every call that waits fails with `Closed`.
    pub async fn close(&self) {
        self.inner.shared.closed.store(true, Ordering::SeqCst);
        let _ = self.inner.outgoing.send(Outgoing::Close).await;
    }

    /// One request: it registers its `id`, sends the message and waits for the
    /// answer within `wait`.
    async fn request(&self, method: &str, params: Value, wait: Duration) -> Result<Result<Value, (i64, String)>, McpClientError> {
        if self.inner.shared.closed.load(Ordering::SeqCst) {
            return Err(McpClientError::Closed);
        }
        let id = self.inner.next_id.fetch_add(1, Ordering::Relaxed) + 1;
        let message = json!({"jsonrpc": JSONRPC, "id": id, "method": method, "params": params}).to_string();
        let (sender, receiver) = oneshot::channel();
        {
            let mut pending = self
                .inner
                .shared
                .pending
                .lock()
                .map_err(|_| McpClientError::Transport("the pending map is poisoned".into()))?;
            pending.insert(id, sender);
        }
        let mut guard = PendingGuard {
            inner: self.inner.clone(),
            id,
            armed: true,
        };
        // 6.5 rule 3: `wait` holds for the hand-over and the answer both, so a
        // full queue cannot hold a call past its limit.
        let mut sent = false;
        let exchange = async {
            if self.inner.outgoing.send(Outgoing::Message(message)).await.is_err() {
                return None;
            }
            sent = true;
            Some(receiver.await)
        };
        let outcome = tokio::time::timeout(wait, exchange).await;
        // A request that never went out needs no `notifications/cancelled`.
        guard.armed = sent;
        let outcome = match outcome {
            Ok(Some(answer)) => Ok(answer),
            Ok(None) => return Err(McpClientError::Closed),
            Err(elapsed) => Err(elapsed),
        };
        match outcome {
            Ok(Ok(Answer::Result(result))) => {
                guard.armed = false;
                Ok(Ok(result))
            }
            Ok(Ok(Answer::Error(code, message))) => {
                guard.armed = false;
                Ok(Err((code, message)))
            }
            Ok(Ok(Answer::Failed(error))) => {
                guard.armed = false;
                Err(error)
            }
            Ok(Err(_)) => {
                guard.armed = false;
                Err(McpClientError::Closed)
            }
            Err(_) => Err(McpClientError::Timeout),
        }
    }
}

/// One tool of a `tools/list` line, or `None` when the line is not a tool.
fn parse_tool(value: &Value) -> Option<ServerTool> {
    let name = value.get("name")?.as_str()?.to_string();
    let description = value.get("description").and_then(Value::as_str).unwrap_or_default().to_string();
    let input_schema = value.get("inputSchema").cloned().unwrap_or(Value::Null);
    let read_only = value
        .get("annotations")
        .and_then(|annotations| annotations.get("readOnlyHint"))
        .and_then(Value::as_bool)
        .unwrap_or(false);
    Some(ServerTool {
        name,
        description,
        input_schema,
        read_only,
    })
}

/// The one task that owns the transport: it sends what the client queued,
/// answers the requests of the server and routes each answer to its call by
/// `id`.
async fn reader_loop<T: McpTransport>(mut transport: T, shared: Arc<Shared>, mut outgoing: mpsc::Receiver<Outgoing>) {
    loop {
        tokio::select! {
            incoming = transport.recv() => {
                match incoming {
                    Ok(Some(line)) => {
                        if handle_incoming(&mut transport, &shared, &line).await.is_err() {
                            break;
                        }
                    }
                    Ok(None) => break,
                    Err(McpClientError::TooLarge) => {
                        // The dropped line answered one of the calls that wait; without its id,
                        // every call that waits fails.
                        fail_all(&shared, Failure::TooLarge);
                    }
                    Err(_) => break,
                }
            }
            queued = outgoing.recv() => {
                match queued {
                    Some(Outgoing::Message(message)) => {
                        if transport.send(message).await.is_err() {
                            break;
                        }
                    }
                    Some(Outgoing::Close) | None => break,
                }
            }
        }
    }
    shared.closed.store(true, Ordering::SeqCst);
    fail_all(&shared, Failure::Closed);
    if shared.events.try_send(ServerEvent::Closed).is_err() {
        tracing::warn!("the closed event was dropped");
    }
}

/// Reads one message of the server. Never logs the arguments or the result.
async fn handle_incoming<T: McpTransport>(transport: &mut T, shared: &Shared, line: &str) -> Result<(), McpClientError> {
    let message: Value = match serde_json::from_str(line) {
        Ok(message) => message,
        Err(error) => {
            tracing::warn!(%error, "a line of the server is not JSON");
            return Ok(());
        }
    };
    let method = message.get("method").and_then(Value::as_str);
    match method {
        Some(method) => {
            if let Some(id) = message.get("id") {
                answer_request(transport, method, id).await?;
            } else if method == TOOLS_CHANGED && shared.events.try_send(ServerEvent::ToolsChanged).is_err() {
                tracing::warn!("the tools/list_changed event was dropped");
            }
            Ok(())
        }
        None => {
            route_answer(shared, &message);
            Ok(())
        }
    }
}

/// Answers a request of the server: `ping` gets `{}`, any other gets -32601
/// (6.4 rule 2).
async fn answer_request<T: McpTransport>(transport: &mut T, method: &str, id: &Value) -> Result<(), McpClientError> {
    let response = if method == "ping" {
        json!({"jsonrpc": JSONRPC, "id": id, "result": {}})
    } else {
        json!({
            "jsonrpc": JSONRPC,
            "id": id,
            "error": {"code": -32601, "message": "Method not found"},
        })
    };
    transport.send(response.to_string()).await
}

/// Hands the answer to the call that waits for `id`, or drops it.
fn route_answer(shared: &Shared, message: &Value) {
    let Some(id) = message.get("id").and_then(Value::as_i64) else {
        tracing::warn!("an answer of the server has no id that a call waits for");
        return;
    };
    let sender = {
        let mut pending = match shared.pending.lock() {
            Ok(pending) => pending,
            Err(_) => return,
        };
        pending.remove(&id)
    };
    let Some(sender) = sender else {
        tracing::warn!(id, "an answer of the server has no call that waits for it");
        return;
    };
    let answer = if message.get("result").is_some() && message.get("error").is_some() {
        Answer::Failed(McpClientError::NotMcp("an answer with both result and error".into()))
    } else if let Some(result) = message.get("result") {
        Answer::Result(result.clone())
    } else if let Some(error) = message.get("error") {
        let code = error.get("code").and_then(Value::as_i64).unwrap_or(0);
        let text = error.get("message").and_then(Value::as_str).unwrap_or_default().to_string();
        Answer::Error(code, text)
    } else {
        Answer::Failed(McpClientError::NotMcp("an answer with neither result nor error".into()))
    };
    let _ = sender.send(answer);
}

/// Fails every call that waits with `failure`.
fn fail_all(shared: &Shared, failure: Failure) {
    let mut pending = match shared.pending.lock() {
        Ok(pending) => pending,
        Err(_) => return,
    };
    for (_, sender) in pending.drain() {
        let _ = sender.send(Answer::Failed(failure.error()));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn e406_answer_without_waiter_is_dropped() {
        let shared = Shared {
            pending: Mutex::new(HashMap::new()),
            events: mpsc::channel(EVENTS_CAP).0,
            closed: AtomicBool::new(false),
        };
        // No call waits; an answer with an id must not panic and must be dropped.
        route_answer(&shared, &json!({"jsonrpc": JSONRPC, "id": 7, "result": {"ok": true}}));
        assert!(shared.pending.lock().unwrap().is_empty());
    }

    #[tokio::test]
    async fn e406_answer_with_result_and_error_fails_the_call() {
        let (events, _events_rx) = mpsc::channel(EVENTS_CAP);
        let shared = Shared {
            pending: Mutex::new(HashMap::new()),
            events,
            closed: AtomicBool::new(false),
        };
        let (sender, receiver) = oneshot::channel();
        shared.pending.lock().unwrap().insert(3, sender);
        route_answer(
            &shared,
            &json!({"jsonrpc": JSONRPC, "id": 3, "result": {}, "error": {"code": -1, "message": "x"}}),
        );
        let answer = receiver.await.expect("an answer");
        assert!(matches!(answer, Answer::Failed(McpClientError::NotMcp(_))));
    }

    #[tokio::test]
    async fn e406_notification_of_the_server_is_an_event() {
        let (events, mut events_rx) = mpsc::channel(EVENTS_CAP);
        let shared = Shared {
            pending: Mutex::new(HashMap::new()),
            events,
            closed: AtomicBool::new(false),
        };
        let mut transport = RecordingTransport::default();
        let line = json!({"jsonrpc": JSONRPC, "method": TOOLS_CHANGED}).to_string();
        handle_incoming(&mut transport, &shared, &line).await.expect("handle");
        let event = events_rx.recv().await;
        assert!(matches!(event, Some(ServerEvent::ToolsChanged)));
        assert!(transport.sent.lock().unwrap().is_empty(), "a notification is not answered");
    }

    #[tokio::test]
    async fn e406_server_request_gets_an_answer() {
        let (events, _events_rx) = mpsc::channel(EVENTS_CAP);
        let shared = Shared {
            pending: Mutex::new(HashMap::new()),
            events,
            closed: AtomicBool::new(false),
        };
        let mut transport = RecordingTransport::default();
        let line = json!({"jsonrpc": JSONRPC, "id": "s-1", "method": "ping", "params": {}}).to_string();
        handle_incoming(&mut transport, &shared, &line).await.expect("handle");
        let sent = transport.sent.lock().unwrap();
        assert_eq!(sent.len(), 1);
        assert_eq!(
            serde_json::from_str::<Value>(&sent[0]).unwrap(),
            json!({"jsonrpc": JSONRPC, "id": "s-1", "result": {}})
        );
    }

    /// A transport that answers the handshake, then never finishes the send of
    /// a `tools/call`, like a server that stops reading its stdin.
    struct StuckTransport {
        replies: mpsc::UnboundedSender<String>,
        incoming: mpsc::UnboundedReceiver<String>,
    }

    impl McpTransport for StuckTransport {
        #[allow(clippy::manual_async_fn)]
        fn send(&mut self, message: String) -> impl Future<Output = Result<(), McpClientError>> + Send {
            async move {
                let value: Value = serde_json::from_str(&message).unwrap();
                let id = value["id"].clone();
                match value["method"].as_str() {
                    Some("initialize") => {
                        let _ = self.replies.send(json!({"jsonrpc": JSONRPC, "id": id, "result": {}}).to_string());
                    }
                    Some("tools/list") => {
                        let _ = self
                            .replies
                            .send(json!({"jsonrpc": JSONRPC, "id": id, "result": {"tools": []}}).to_string());
                    }
                    Some("tools/call") => std::future::pending::<()>().await,
                    _ => {}
                }
                Ok(())
            }
        }

        #[allow(clippy::manual_async_fn)]
        fn recv(&mut self) -> impl Future<Output = Result<Option<String>, McpClientError>> + Send {
            async move { Ok(self.incoming.recv().await) }
        }
    }

    /// F1E (finding 7): with a send that never ends, every call still ends at
    /// its limit. The old code put no limit on the hand-over, so once the
    /// queue was full a call waited for ever.
    #[tokio::test]
    async fn e406_call_with_a_stuck_send_ends_at_its_limit() {
        let (replies, incoming) = mpsc::unbounded_channel();
        let transport = StuckTransport { replies, incoming };
        let (client, _tools, _events) = McpClient::start(transport, "test", Duration::from_secs(5))
            .await
            .expect("the handshake");
        let wait = Duration::from_millis(50);
        let calls: Vec<_> = (0..OUTGOING_CAP * 2)
            .map(|_| {
                let client = client.clone();
                tokio::spawn(async move { client.call("t", json!({}), wait).await })
            })
            .collect();
        let all = async {
            let mut results = Vec::new();
            for call in calls {
                results.push(call.await.expect("the call task"));
            }
            results
        };
        let results = tokio::time::timeout(Duration::from_secs(3), all)
            .await
            .expect("every call ends at its limit");
        assert!(results.iter().all(|result| matches!(result, Err(McpClientError::Timeout))));
    }

    /// A transport that records what the client sends.
    #[derive(Default)]
    struct RecordingTransport {
        sent: Arc<Mutex<Vec<String>>>,
    }

    impl McpTransport for RecordingTransport {
        #[allow(clippy::manual_async_fn)]
        fn send(&mut self, message: String) -> impl Future<Output = Result<(), McpClientError>> + Send {
            async move {
                self.sent.lock().unwrap().push(message);
                Ok(())
            }
        }

        #[allow(clippy::manual_async_fn)]
        fn recv(&mut self) -> impl Future<Output = Result<Option<String>, McpClientError>> + Send {
            async move { Ok(None) }
        }
    }
}
