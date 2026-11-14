//! Card E410 (lead). The outside MCP servers of the host (CONTRACTS-4.md
//! section 6): their processes or connections, their states and retries,
//! their calls, and the six server commands of section 2.
//!
//! - A stdio server (6.2): `command[0]` and its arguments as process
//!   arguments, never a shell line; the environment is `HOME`, `USER`,
//!   `LOGNAME`, `SHELL`, `LANG`, `TMPDIR`, the `PATH` of the login shell, and
//!   each name of `env_names` with its secret; the folder
//!   `<root>/state/mcp/<server_id>/` (mode 0700); stderr to `stderr.log`
//!   there (mode 0600) with each secret replaced by `<secret>`, lines cut at
//!   `AGENT_STDERR_LINE_MAX`, moved to `stderr.log.1` at
//!   `MCP_STDERR_LOG_BYTES`; the stop sequence of an agent.
//! - An HTTP server (6.3): `pitwall_net::mcp_http::HttpTransport`, with the
//!   OAuth of `pitwall_net::oauth`.
//! - States (6.4): `OFF`, `CONNECTING`, `READY`, `NEEDS_LOGIN`, `FAILED`
//!   with a fixed text of section 18; retry from `FAILED` with `Retry`.
//! - The `PATH` of the login shell (6.2 rule 8) is a lazy item of
//!   `Servers`: computed once, at the first start of a stdio server, with
//!   the `HOME` of `EngineOptions.home`, and kept in memory.
//! - Each change: `self.tool_memory().await?` first; then, in one
//!   `self.store(|s| …)`, the store and the same change in `ToolMemory`
//!   (after a rename, a remove, a reset of `always` rows or a new tool list:
//!   `set_tool_states(s.tool_states()?)` too); then the event; then
//!   `self.tools_changed(..)` for a `tools_changed` event.
//!   The log names a server by its `name`, never its URL, command or
//!   environment.

use std::time::Duration;

use pitwall_agent::hub::CallOutcome;
use pitwall_core::{EngineError, not_built};
use pitwall_protocol::pb;
use serde_json::Value;

use crate::chats::hub_calls::CallGuard;
use crate::engine::Engine;

/// The running servers of the engine.
pub(crate) struct Servers {
    _private: (),
}

impl Servers {
    pub(crate) fn new() -> Servers {
        Servers { _private: () }
    }
}

/// The waits before a server is connected again (6.4 rule 4): `first`, then
/// doubled up to `max`. The engine passes `MCP_RETRY_FIRST` and
/// `MCP_RETRY_MAX`; a test passes milliseconds.
pub struct Retry {
    _private: (),
}

impl Retry {
    pub fn new(first: Duration, max: Duration) -> Retry {
        let _ = (first, max);
        not_built("E410")
    }

    /// The next wait: `first`, then each time twice the last, at most `max`.
    // The contract names it `next` (CONTRACTS-4.md 21.2); it never ends, so it is no iterator.
    #[allow(clippy::should_implement_trait)]
    pub fn next(&mut self) -> Duration {
        not_built("E410")
    }

    /// `READY` sets the wait back to `first`.
    pub fn reset(&mut self) {
        not_built("E410")
    }
}

impl Engine {
    /// `upsert_mcp_server` (6.1): the checks of the table of 6.1
    /// (`INVALID_ARGUMENT`), `ALREADY_EXISTS` for the name of another server,
    /// `LIMIT_EXCEEDED` above `MCP_SERVERS_MAX`, `FAILED_PRECONDITION` for a
    /// change of `transport`. A server that points elsewhere loses its
    /// secrets and its `always` rows (6.1). Answers at once with the state
    /// `CONNECTING` (or `OFF`); the connection runs after the answer.
    pub(crate) async fn upsert_mcp_server(&self, upsert: pb::UpsertMcpServer) -> Result<pb::McpServer, EngineError> {
        let _ = upsert;
        not_built("E410")
    }

    /// `remove_mcp_server`: stops it, removes its row, its tools, its keys,
    /// its secrets and its folder. `NOT_FOUND`.
    pub(crate) async fn remove_mcp_server(&self, server_id: &str) -> Result<(), EngineError> {
        let _ = server_id;
        not_built("E410")
    }

    /// `set_mcp_secret` (7.2): a slot that 7.2 does not allow for this
    /// server, a value above `SECRET_MAX_BYTES` or with a NUL:
    /// `INVALID_ARGUMENT`. An empty value removes the slot. A running server
    /// connects again.
    pub(crate) async fn set_mcp_secret(&self, set: pb::SetMcpSecret) -> Result<(), EngineError> {
        let _ = set;
        not_built("E410")
    }

    /// `begin_mcp_login` (8.1, 8.2): discovery, registration when needed (the
    /// new client kept in the flow only), and the flow.
    pub(crate) async fn begin_mcp_login(&self, begin: pb::BeginMcpLogin) -> Result<pb::McpLogin, EngineError> {
        let _ = begin;
        not_built("E410")
    }

    /// `finish_mcp_login` (8.3): the token into `oauth`, a new client into
    /// `oauth-client` and the two columns (store row, then secrets), then the
    /// server connects.
    pub(crate) async fn finish_mcp_login(&self, finish: pb::FinishMcpLogin) -> Result<pb::McpServer, EngineError> {
        let _ = finish;
        not_built("E410")
    }

    /// `reconnect_mcp_server`: connects at once. `FAILED_PRECONDITION` for a
    /// server that is off.
    pub(crate) async fn reconnect_mcp_server(&self, server_id: &str) -> Result<pb::McpServer, EngineError> {
        let _ = server_id;
        not_built("E410")
    }

    /// Connects each enabled server, beside the rest (6.4 rule 6).
    #[allow(dead_code)] // The start of card E419 calls it.
    pub(crate) fn start_mcp_servers(&self) {
        not_built("E410")
    }

    /// Stops every server (6.2 rule 7, 6.3 rule 3), before the agents stop.
    #[allow(dead_code)] // The stop of card E419 calls it.
    pub(crate) async fn stop_mcp_servers(&self) {
        not_built("E410")
    }

    /// One call of an outside tool (6.5), after the question. A server that
    /// is not `READY` gets no call: the text of 6.5 rule 2 (the hub offers
    /// its tools anyway, 10.4 rule 3). `None`: the call ended by one of the
    /// ways of 5.3 (`guard.ended()`); dropping the call of `McpClient` sends
    /// `notifications/cancelled` to the server.
    pub(crate) async fn call_outside_tool(&self, server: &str, tool: &str, arguments: Value, guard: &CallGuard) -> Option<CallOutcome> {
        let _ = (server, tool, arguments, guard);
        not_built("E410")
    }

    /// The servers for `HostSnapshot.mcp_servers`, by name.
    #[allow(dead_code)] // The snapshot of card E419 reads it.
    pub(crate) fn mcp_server_snapshot(&self) -> Vec<pb::McpServer> {
        not_built("E410")
    }
}
