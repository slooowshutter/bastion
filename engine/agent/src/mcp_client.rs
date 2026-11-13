//! Card E406. The MCP client of the engine, over a transport of whole
//! JSON-RPC messages (CONTRACTS-4.md sections 6.2 rules 5 and 6, 6.4 rules 1,
//! 2 and 5, 6.5 rules 1, 3 and 5).
//!
//! One reader task owns the transport and routes each answer to its call by
//! `id`. The engine numbers its own requests from 1 for each connection. The
//! client offers no capability: a `ping` of the server gets `{}`, any other
//! request of the server gets -32601. The arguments and the result of a call
//! are never logged.

use std::future::Future;
use std::time::Duration;

use pitwall_core::not_built;

/// Carries whole JSON-RPC messages. `send` returns when the message is handed over, never when
/// its answer comes; answers and requests of the server come through `recv`.
pub trait McpTransport: Send + 'static {
    fn send(&mut self, message: String) -> impl Future<Output = Result<(), McpClientError>> + Send;
    /// `Ok(None)`: the connection ended.
    fn recv(&mut self) -> impl Future<Output = Result<Option<String>, McpClientError>> + Send;
}

/// The stdio transport (6.2 rule 5): one message for each line, both ways. A
/// line above `MCP_MESSAGE_MAX_BYTES` is read to its end and dropped, and is
/// `McpClientError::TooLarge`.
pub struct StdioTransport {
    _private: (),
}

impl StdioTransport {
    /// Over the pipes of a server process that the engine started.
    pub fn new(stdin: tokio::process::ChildStdin, stdout: tokio::process::ChildStdout) -> StdioTransport {
        let _ = (stdin, stdout);
        not_built("E406")
    }
}

impl McpTransport for StdioTransport {
    #[allow(clippy::manual_async_fn)]
    fn send(&mut self, message: String) -> impl Future<Output = Result<(), McpClientError>> + Send {
        async move {
            let _ = message;
            not_built("E406")
        }
    }

    #[allow(clippy::manual_async_fn)]
    fn recv(&mut self) -> impl Future<Output = Result<Option<String>, McpClientError>> + Send {
        async move { not_built("E406") }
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

/// A connection to one outside server, shared by every chat (6.2 rule 6).
#[derive(Clone)]
pub struct McpClient {
    _private: (),
}

/// What the server tells outside an answer.
pub enum ServerEvent {
    /// `notifications/tools/list_changed` (6.4 rule 5).
    ToolsChanged,
    /// The connection ended.
    Closed,
}

impl McpClient {
    /// The handshake of 6.4 rule 1 within `wait` for each answer, then the list. One reader task.
    /// `initialize` sends exactly
    /// `{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"pitwall","version":<version>}}`,
    /// then `notifications/initialized`, then `tools/list` page by page (`cursor`) until no
    /// `nextCursor`, at most `MCP_SERVER_TOOLS_MAX` tools (the rest is dropped and logged).
    pub async fn start<T: McpTransport>(
        transport: T,
        version: &str,
        wait: Duration,
    ) -> Result<(McpClient, Vec<ServerTool>, tokio::sync::mpsc::Receiver<ServerEvent>), McpClientError> {
        let _ = (transport, version, wait);
        not_built("E406")
    }

    /// `tools/list` again, page by page, each page within `wait` (6.4 rule 5).
    pub async fn list_tools(&self, wait: Duration) -> Result<Vec<ServerTool>, McpClientError> {
        let _ = wait;
        not_built("E406")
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
        let _ = (tool, arguments, wait);
        not_built("E406")
    }

    /// Ends the connection: every call that waits fails with `Closed`.
    pub async fn close(&self) {
        not_built("E406")
    }
}
