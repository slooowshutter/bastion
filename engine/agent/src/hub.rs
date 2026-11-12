//! Card E40. The tool hub: the MCP server of the engine, as a pure function
//! of one JSON-RPC message (CONTRACTS-3.md section 16).
//!
//! The agent starts `pitwall mcp --chat <chat_id>` as a stdio MCP server.
//! That program carries each line to the engine as the command `hub_call`,
//! and the engine answers with `handle`. The engine (the lead) checks the
//! chat and the size of the message before it calls `handle`, and fills
//! `HubContext` for each call.
//!
//! Pure: no clock, no file, no log. `handle` never panics and never fails:
//! every bad input gives a JSON-RPC error message.
//!
//! Every reply is built with `serde_json::json!` and printed with
//! `serde_json::to_string`: one line, with no line end. A text is never
//! put into JSON by joining strings.

// The stubs do not use their arguments. Card E40 removes this line, and the
// `dead_code` line of each constant below.
#![allow(unused_variables)]

use std::path::Path;

use pitwall_core::not_built;

/// What the hub knows of the chat that calls it. The engine fills it for each call.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct HubContext {
    /// The build of the engine: `serverInfo.version` of `initialize`.
    pub engine_build: String,
    /// The name of the project.
    pub project: String,
    /// The name of the host.
    pub host: String,
    /// The folder of the workspace, a path of the host.
    pub folder: String,
    pub branch: String,
    pub start_ref: String,
    /// `None`: the workspace has no port.
    pub port: Option<u16>,
    /// How many ports the workspace has from `port` on (`PORT_BLOCK`).
    pub port_block: u16,
    /// Relative paths of the shared folders.
    pub shared: Vec<String>,
}

/// The name of the MCP server of the hub. The agent names its tools
/// `mcp__pitwall__<tool>`.
pub const SERVER_NAME: &str = "pitwall";

/// The one tool of part 3 (section 16.4).
#[allow(dead_code)]
const WORKSPACE_INFO: &str = "workspace_info";

/// The description of `workspace_info` in `tools/list`.
#[allow(dead_code)]
const WORKSPACE_INFO_DESCRIPTION: &str =
    "Where this chat works: the project, the branch and its base, the port block, the shared folders and the host.";

/// The MCP versions that the hub speaks. `initialize` answers with the one
/// of the request when it is one of these.
#[allow(dead_code)]
const PROTOCOL_VERSIONS: [&str; 4] = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"];

/// The version that `initialize` answers with for any other request.
#[allow(dead_code)]
const PROTOCOL_VERSION_DEFAULT: &str = "2025-06-18";

/// The hub tools that only read, for `--allowedTools`:
/// `mcp__pitwall__workspace_info`. One tool in part 3, so no separator.
pub fn allowed_tools() -> String {
    // The lead wrote this and `mcp_config`: the start of a chat needs them before E40.
    format!("mcp__{SERVER_NAME}__workspace_info")
}

/// The JSON of `--mcp-config` (section 16.3). Valid JSON for any path: it
/// is built with `serde_json::json!`, so a `"`, a `\` or a space in a path
/// is safe. One line. Its value is exactly:
///
/// ```text
/// {"mcpServers":{"pitwall":{"type":"stdio","command":"<tool>","args":["--root","<root>","mcp","--chat","<chat_id>"]}}}
/// ```
///
/// `pitwall` is `SERVER_NAME`. `<tool>` and `<root>` are the two paths as
/// text (`Path::to_string_lossy`). The five `args` are in this order. The
/// order of the keys of an object is free.
pub fn mcp_config(tool: &Path, root: &Path, chat_id: &str) -> String {
    serde_json::json!({
        "mcpServers": {
            SERVER_NAME: {
                "type": "stdio",
                "command": tool.to_string_lossy(),
                "args": ["--root", root.to_string_lossy(), "mcp", "--chat", chat_id],
            }
        }
    })
    .to_string()
}

/// Answers one JSON-RPC message of an agent (section 16.2). `None` for a
/// notification: the engine then sends an empty `reply`.
///
/// **What comes back.** Each reply is one JSON object on one line, with
/// `"jsonrpc":"2.0"`, the `id` of the request exactly as it came (a number
/// stays that number, a text stays that text, `null` stays `null`), and
/// either `result` or `error`. An `error` is
/// `{"code":<number>,"message":<text>}`.
///
/// **The steps**, in this order:
///
/// 1. `message` is not valid JSON: the error -32700 with the message
///    `parse error`, and `id` null.
/// 2. The JSON is not an object (an array, also a batch, a number, a text),
///    or the object has no `method` that is a text: the error -32600 with
///    the message `invalid request`, and `id` null, also when the object
///    has an `id`.
/// 3. The object has no member `id`: it is a notification. `None`, for
///    every method, known or not (`notifications/initialized`,
///    `notifications/cancelled`, and a `ping` or a `tools/call` with no
///    `id`). An object with `"id":null` is a request, and gets a reply.
/// 4. By `method`:
///    - `initialize`: the result
///      `{"protocolVersion":<version>,"capabilities":{"tools":{}},"serverInfo":{"name":"pitwall","version":<ctx.engine_build>}}`.
///      `<version>` is `params.protocolVersion` of the request when it is a
///      text and one of `PROTOCOL_VERSIONS`. Else (another text, no text, no
///      `params`) it is `PROTOCOL_VERSION_DEFAULT`.
///    - `ping`: the result `{}`.
///    - `tools/list`: the result `{"tools":[<tool>]}` with the one tool
///      `{"name":"workspace_info","description":<WORKSPACE_INFO_DESCRIPTION>,"inputSchema":{"type":"object","properties":{}}}`.
///      No `nextCursor`. `params` is not read.
///    - `tools/call` with `params.name` = `workspace_info`: the result
///      `{"content":[{"type":"text","text":<the text below>}],"isError":false}`.
///      `params.arguments` is not read: it can be missing, or hold anything.
///    - `tools/call` with any other `params.name`: the error -32602 with the
///      message `unknown tool <name>`. With no `params`, or a `name` that is
///      missing or not a text, `<name>` is empty: `unknown tool ` (with the
///      space).
///    - Any other method: the error -32601 with the message
///      `method not found`.
///
/// **The text of `workspace_info`** (section 16.4): these lines, joined with
/// `\n`, with no line end after the last one.
///
/// ```text
/// project: <ctx.project>
/// host: <ctx.host>
/// folder: <ctx.folder>
/// branch: <ctx.branch>, made from <ctx.start_ref>
/// ports: <port> to <port + port_block - 1>
/// shared folders: <ctx.shared joined with ", ">
/// attachments: .context/attachments/
/// ```
///
/// The `ports:` line is left out when `ctx.port` is `None`. The last port
/// is counted in `u32`, so no sum overflows; with a `port_block` of 0 or 1
/// it is `<port> to <port>`. The `shared folders:` line is left out when
/// `ctx.shared` is empty. The `branch:` line is left out when `ctx.branch`
/// is empty (a project that is a plain folder has no branch). Every other
/// line is always there.
///
/// `handle` does not check the size of `message`: the engine refuses a
/// message above `HUB_MESSAGE_MAX_BYTES` before it calls.
pub fn handle(message: &str, ctx: &HubContext) -> Option<String> {
    not_built("E40")
}
