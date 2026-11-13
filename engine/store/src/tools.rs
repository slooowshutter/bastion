//! Card E401. The tables `mcp_server`, `mcp_tool`, `tool_state` and
//! `agent_tools` of migration 0005 (CONTRACTS-4.md sections 4.1 and 4.2).
//!
//! JSON columns (`command`, `env_names`, `tools`) are written and read with
//! `serde_json`. `transport` and `auth` are the lower-case names of the enums
//! without their prefix (`stdio`, `http`; `none`, `header`, `oauth`), and
//! `state` is `on`, `off` or `always`. No column holds a secret.

use pitwall_core::not_built;

use crate::{Result, Store};

/// One row of `mcp_server`: one outside MCP server of this host (6.1).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct McpServerRow {
    pub server_id: String,
    pub name: String,
    /// `stdio` or `http`.
    pub transport: String,
    /// stdio: the program and its arguments.
    pub command: Vec<String>,
    /// stdio: the names of the environment variables; their values are secrets.
    pub env_names: Vec<String>,
    pub url: String,
    /// `none`, `header` or `oauth`.
    pub auth: String,
    pub header_name: String,
    pub enabled: bool,
    /// The issuer and the redirect URI of the OAuth client of the last login (8.1 rule 5).
    pub oauth_issuer: String,
    pub oauth_redirect_uri: String,
    pub created_ms: u64,
}

/// One row of `mcp_tool`: one tool of the last `tools/list` of a server (4.2 rule 2).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct McpToolRow {
    pub server_id: String,
    /// From 0: the place in the list of the server.
    pub position: u32,
    /// The name that the server gave.
    pub tool: String,
    /// The hub name (5.1). `None`: the tool is left out of the hub (5.1 rule 4).
    pub hub_name: Option<String>,
    pub description: String,
    /// The JSON of `inputSchema`, as the server gave it.
    pub input_schema: String,
    /// The `readOnlyHint` that the server gave. Shown only (5.2).
    pub read_only: bool,
    pub listed_ms: u64,
}

/// One row of `tool_state`: one entry of the tool profile (10.1, 10.2).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ToolStateRow {
    pub organization_id: String,
    /// `''` for the row of the organization.
    pub workspace_id: String,
    pub key: String,
    /// `on`, `off` or `always`.
    pub state: String,
    pub changed_ms: u64,
}

impl Store {
    /// Every server, by name.
    pub fn mcp_servers(&self) -> Result<Vec<McpServerRow>> {
        not_built("E401")
    }

    /// One server. `None` when no row has that ID.
    pub fn mcp_server(&self, server_id: &str) -> Result<Option<McpServerRow>> {
        let _ = server_id;
        not_built("E401")
    }

    /// Insert or replace. A new name renames the keys `server:<old>` and `hub:<old>__…` and the
    /// `hub_name` of its tools, in the same transaction. `reset_always`: every `always` row of
    /// `hub:<name>__…` becomes `on` (6.1); the answer is the organizations whose rows changed.
    /// A name of another server is `StoreError::Exists`. "Starts with `hub:<name>__`" is a
    /// compare of the prefix (`substr(key, 1, length(?1)) = ?1`), never a `LIKE`: in `LIKE`
    /// `_` matches any character, so `hub:gh__%` would also match a key of the server `ghes`.
    pub fn upsert_mcp_server(&self, row: &McpServerRow, reset_always: bool, now_ms: u64) -> Result<Vec<String>> {
        let _ = (row, reset_always, now_ms);
        not_built("E401")
    }

    /// `NotFound`. Its tools go by cascade; its keys in the same transaction (4.2 rule 3):
    /// every row whose key is `server:<name>` or starts with `hub:<name>__`.
    pub fn remove_mcp_server(&self, server_id: &str) -> Result<()> {
        let _ = server_id;
        not_built("E401")
    }

    /// Writes the columns `oauth_issuer` and `oauth_redirect_uri` of a server (8.3 rule 4).
    /// `NotFound` when no row has that ID.
    pub fn set_oauth_client(&self, server_id: &str, issuer: &str, redirect_uri: &str) -> Result<()> {
        let _ = (server_id, issuer, redirect_uri);
        not_built("E401")
    }

    /// Every tool of every server, by server_id, then position.
    pub fn mcp_tools(&self) -> Result<Vec<McpToolRow>> {
        not_built("E401")
    }

    /// Replaces the tools of one server in one transaction: the old rows go, the new ones
    /// are written in order with `position` from 0 (4.2 rule 2). A hub name of the old rows
    /// that no new row has: every `always` row of its key `hub:<hub name>` becomes `on` in
    /// the same transaction, so an "Always" never passes to a later tool (5.1 rule 4).
    pub fn replace_mcp_tools(&self, server_id: &str, tools: &[McpToolRow]) -> Result<()> {
        let _ = (server_id, tools);
        not_built("E401")
    }

    /// Every row of `tool_state`. A state other than `on`, `off`, `always` is `StoreError::Corrupt`.
    pub fn tool_states(&self) -> Result<Vec<ToolStateRow>> {
        not_built("E401")
    }

    /// Insert or replace one row of the tool profile.
    pub fn set_tool_state(&self, row: &ToolStateRow) -> Result<()> {
        let _ = row;
        not_built("E401")
    }

    /// Removes one row (`INHERIT`, 4.2 rule 3). No row: Ok.
    pub fn remove_tool_state(&self, organization_id: &str, workspace_id: &str, key: &str) -> Result<()> {
        let _ = (organization_id, workspace_id, key);
        not_built("E401")
    }

    /// The tools that the family reported last (10.3). `None`: no row.
    pub fn agent_tools(&self, family: &str) -> Result<Option<Vec<String>>> {
        let _ = family;
        not_built("E401")
    }

    /// Insert or replace the row of a family (4.2 rule 4).
    pub fn set_agent_tools(&self, family: &str, tools: &[String], now_ms: u64) -> Result<()> {
        let _ = (family, tools, now_ms);
        not_built("E401")
    }
}
