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

use std::path::Path;

use pitwall_core::limits::{EVENT_TEXT_MAX_BYTES, HUB_RESULT_MAX_BYTES};
use serde_json::{Value, json};

use crate::tools::{HubTool, HubToolKind};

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
const WORKSPACE_INFO: &str = "workspace_info";

/// The description of `workspace_info` in `tools/list`.
const WORKSPACE_INFO_DESCRIPTION: &str =
    "Where this chat works: the project, the branch and its base, the port block, the shared folders and the host.";

/// The MCP versions that the hub speaks. `initialize` answers with the one
/// of the request when it is one of these.
const PROTOCOL_VERSIONS: [&str; 4] = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"];

/// The version that `initialize` answers with for any other request.
const PROTOCOL_VERSION_DEFAULT: &str = "2025-06-18";

/// The text of a tool that is off and holds no `why` of its own (5.3).
const OFF_TEXT: &str = "This tool is off in Pitwall.";

/// The value of `--allowedTools`: `mcp__pitwall`. The whole hub: the engine
/// or the device asks before each call that changes something
/// (CONTRACTS-4.md 5.4).
pub fn allowed_tools() -> String {
    // The lead wrote this and `mcp_config`: the start of a chat needs them before E40.
    format!("mcp__{SERVER_NAME}")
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
///      `{"name":"workspace_info","description":<WORKSPACE_INFO_DESCRIPTION>,"inputSchema":{"type":"object","properties":{}},"annotations":{"readOnlyHint":true}}`.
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
    let Ok(request) = serde_json::from_str::<Value>(message) else {
        return Some(error_reply(Value::Null, -32700, "parse error"));
    };
    let Some(object) = request.as_object() else {
        return Some(error_reply(Value::Null, -32600, "invalid request"));
    };
    let Some(method) = object.get("method").and_then(Value::as_str) else {
        return Some(error_reply(Value::Null, -32600, "invalid request"));
    };
    // No member `id`: a notification, for every method. `"id":null` is a request.
    let id = object.get("id")?.clone();

    let reply = match method {
        "initialize" => {
            let asked = object
                .get("params")
                .and_then(|params| params.get("protocolVersion"))
                .and_then(Value::as_str);
            let version = match asked {
                Some(version) if PROTOCOL_VERSIONS.contains(&version) => version,
                _ => PROTOCOL_VERSION_DEFAULT,
            };
            json!({
                "jsonrpc": "2.0",
                "id": id,
                "result": {
                    "protocolVersion": version,
                    "capabilities": {"tools": {}},
                    "serverInfo": {"name": SERVER_NAME, "version": ctx.engine_build},
                },
            })
        }
        "ping" => json!({"jsonrpc": "2.0", "id": id, "result": {}}),
        "tools/list" => json!({
            "jsonrpc": "2.0",
            "id": id,
            "result": {
                "tools": [{
                    "name": WORKSPACE_INFO,
                    "description": WORKSPACE_INFO_DESCRIPTION,
                    "inputSchema": {"type": "object", "properties": {}},
                    // Codex asks before a tool with no `readOnlyHint` (CONTRACTS-5.md 14).
                    "annotations": {"readOnlyHint": true},
                }],
            },
        }),
        "tools/call" => {
            let asked = object.get("params").and_then(|params| params.get("name")).and_then(Value::as_str);
            match asked {
                Some(name) if name == WORKSPACE_INFO => json!({
                    "jsonrpc": "2.0",
                    "id": id,
                    "result": {
                        "content": [{"type": "text", "text": workspace_text(ctx)}],
                        "isError": false,
                    },
                }),
                other => error_json(id, -32602, &format!("unknown tool {}", other.unwrap_or(""))),
            }
        }
        _ => error_json(id, -32601, "method not found"),
    };
    Some(reply.to_string())
}

/// What `step` makes of one JSON-RPC message of an agent (CONTRACTS-4.md 5.3).
#[derive(Debug, Clone, PartialEq)]
pub enum HubStep {
    /// The hub answers at once. `None` for a notification: the engine then
    /// sends an empty `reply`.
    Reply(Option<String>),
    /// A `tools/call` of an offered tool that the engine runs: an outside
    /// tool, `run_agent` or `device_run`. `id` is the JSON-RPC `id` exactly as
    /// it came; `arguments` is `params.arguments`, an empty object when it is
    /// missing.
    Call { id: Value, tool: HubTool, arguments: Value },
    /// `notifications/cancelled` with `params.requestId`, as it came.
    Cancel { request_id: Value },
}

/// The outcome of a call that the engine ran, for `call_reply`.
#[derive(Debug, Clone, PartialEq)]
pub enum CallOutcome {
    /// The `result` of an outside server, passed as it came (6.5 rule 4).
    Result(Value),
    /// A text for the agent.
    Text { text: String, is_error: bool },
    /// A JSON-RPC error of the server (6.5 rule 5).
    ServerError { server: String, code: i64, message: String },
}

/// Answers one JSON-RPC message of an agent with the hub tools of its chat
/// (CONTRACTS-4.md 5.2, 5.3). Pure, as `handle`: no clock, no log, never a
/// panic. `tools` is the list of `tools::offered_hub_tools`, `offered` false
/// ones included.
///
/// - Every method other than `tools/list`, `tools/call` and
///   `notifications/cancelled` gives `Reply` with what `handle` gives
///   (CONTRACTS-3.md 16.2): the steps 1 to 3 of `handle`, `initialize`,
///   `ping`, -32601.
/// - `tools/list`: `Reply` with `{"tools":[…]}`, each tool of `tools` with
///   `offered` true, in their order, as
///   `{"name":<hub_name>,"description":<description>,"inputSchema":<input_schema>}`,
///   and with `"annotations":{"readOnlyHint":true}` only for a tool with
///   `read_only` true: a tool that only reads (5.2). Codex runs a tool with
///   that hint with no question of its own, so a tool that can change
///   something never says it (CONTRACTS-5.md section 23, finding 33). No
///   `nextCursor`.
/// - `tools/call` (a request, with `id`): `params.arguments` that is present
///   and not an object: the error -32602 `arguments must be an object`. Then
///   by `params.name`:
///   - `workspace_info` (offered): `Reply` with what `handle` gives.
///   - another tool of `tools` with `offered` true: `Call` with the `id`, the
///     tool, and the arguments (an empty object when missing).
///   - a tool of `tools` with `offered` false: `Reply` with the result
///     `{"content":[{"type":"text","text":<its why, or "This tool is off in Pitwall.">}],"isError":true}`.
///   - any other name: the error -32602 `unknown tool <name>`.
/// - `notifications/cancelled` with `params.requestId`: `Cancel` with that
///   value. With no `requestId`: `Reply(None)`.
pub fn step(message: &str, ctx: &HubContext, tools: &[HubTool]) -> HubStep {
    let Ok(request) = serde_json::from_str::<Value>(message) else {
        return HubStep::Reply(Some(error_reply(Value::Null, -32700, "parse error")));
    };
    let Some(object) = request.as_object() else {
        return HubStep::Reply(Some(error_reply(Value::Null, -32600, "invalid request")));
    };
    let Some(method) = object.get("method").and_then(Value::as_str) else {
        return HubStep::Reply(Some(error_reply(Value::Null, -32600, "invalid request")));
    };

    // A cancel is a notification: it is answered before the `id` of step 3.
    if method == "notifications/cancelled" {
        return match object.get("params").and_then(|params| params.get("requestId")) {
            Some(request_id) => HubStep::Cancel {
                request_id: request_id.clone(),
            },
            None => HubStep::Reply(None),
        };
    }

    // Every other method with no `id` is a notification: no reply (step 3 of `handle`).
    let Some(id) = object.get("id") else {
        return HubStep::Reply(None);
    };
    let id = id.clone();

    match method {
        "tools/list" => {
            let listed: Vec<Value> = tools
                .iter()
                .filter(|tool| tool.offered)
                .map(|tool| {
                    let mut listed = json!({
                        "name": tool.hub_name,
                        "description": tool.description,
                        "inputSchema": tool.input_schema,
                    });
                    if tool.read_only {
                        listed["annotations"] = json!({"readOnlyHint": true});
                    }
                    listed
                })
                .collect();
            HubStep::Reply(Some(json!({"jsonrpc": "2.0", "id": id, "result": {"tools": listed}}).to_string()))
        }
        "tools/call" => {
            let params = object.get("params");
            let arguments = params.and_then(|params| params.get("arguments"));
            if let Some(arguments) = arguments
                && !arguments.is_object()
            {
                return HubStep::Reply(Some(error_reply(id, -32602, "arguments must be an object")));
            }
            let name = params.and_then(|params| params.get("name")).and_then(Value::as_str).unwrap_or("");
            match tools.iter().find(|tool| tool.hub_name == name) {
                Some(tool) if !tool.offered => {
                    let why = if tool.why.is_empty() { OFF_TEXT } else { tool.why.as_str() };
                    HubStep::Reply(Some(
                        json!({
                            "jsonrpc": "2.0",
                            "id": id,
                            "result": {
                                "content": [{"type": "text", "text": why}],
                                "isError": true,
                            },
                        })
                        .to_string(),
                    ))
                }
                Some(tool) if tool.kind == HubToolKind::WorkspaceInfo => HubStep::Reply(handle(message, ctx)),
                Some(tool) => HubStep::Call {
                    id,
                    tool: tool.clone(),
                    arguments: arguments.cloned().unwrap_or_else(|| json!({})),
                },
                None => HubStep::Reply(Some(error_reply(id, -32602, &format!("unknown tool {name}")))),
            }
        }
        _ => HubStep::Reply(handle(message, ctx)),
    }
}

/// The reply line of a call that the engine ran, for the JSON-RPC `id` as it
/// came. One JSON object on one line.
///
/// - `Result(value)`: `{"jsonrpc":"2.0","id":<id>,"result":<value>}` when the
///   whole line fits in `HUB_RESULT_MAX_BYTES`. Else the text blocks of
///   `content` are kept in order until the budget, the last one cut at a
///   character border, the other blocks and `structuredContent` dropped, and
///   one text block `[Pitwall cut this result: <n> bytes left out]` added;
///   `isError` stays (6.5 rule 4).
/// - `Text { text, is_error }`: the result
///   `{"content":[{"type":"text","text":<text>}],"isError":<is_error>}`.
/// - `ServerError { server, code, message }`: the result with `isError` true
///   and the text `<server> answered with error <code>: <message>`, the
///   message cut at `EVENT_TEXT_MAX_BYTES` (6.5 rule 5).
pub fn call_reply(id: &Value, outcome: &CallOutcome) -> String {
    match outcome {
        CallOutcome::Result(value) => cut_result(id, value),
        CallOutcome::Text { text, is_error } => json!({
            "jsonrpc": "2.0",
            "id": id,
            "result": {
                "content": [{"type": "text", "text": text}],
                "isError": is_error,
            },
        })
        .to_string(),
        CallOutcome::ServerError { server, code, message } => {
            let message = truncate(message, EVENT_TEXT_MAX_BYTES);
            json!({
                "jsonrpc": "2.0",
                "id": id,
                "result": {
                    "content": [{"type": "text", "text": format!("{server} answered with error {code}: {message}")}],
                    "isError": true,
                },
            })
            .to_string()
        }
    }
}

/// The whole line of a result, or the cut line of 6.5 rule 4 when it does not fit.
fn cut_result(id: &Value, value: &Value) -> String {
    let full = json!({"jsonrpc": "2.0", "id": id, "result": value}).to_string();
    if full.len() <= HUB_RESULT_MAX_BYTES {
        return full;
    }
    let texts = text_blocks(value);
    let total: usize = texts.iter().map(|text| text.len()).sum();
    let is_error = value.get("isError").cloned().unwrap_or(json!(false));
    let dropped = dropped_bytes(value);

    // Feasible at 0; keep as much of the text blocks as the budget allows.
    let mut lo = 0usize;
    let mut hi = total;
    let mut best: Option<String> = None;
    while lo <= hi {
        let mid = lo + (hi - lo) / 2;
        let (line, _) = cut_result_line(id, &texts, mid, &is_error, dropped);
        if line.len() <= HUB_RESULT_MAX_BYTES {
            best = Some(line);
            lo = mid + 1;
        } else if mid == 0 {
            break;
        } else {
            hi = mid - 1;
        }
    }
    best.unwrap_or_else(|| cut_result_line(id, &texts, 0, &is_error, dropped).0)
}

/// The JSON bytes of what a cut always drops: every block of `content` that
/// is not a text block, and `structuredContent` (6.5 rule 4).
fn dropped_bytes(value: &Value) -> usize {
    let blocks: usize = value
        .get("content")
        .and_then(Value::as_array)
        .map(|blocks| {
            blocks
                .iter()
                .filter(|block| {
                    block.get("type").and_then(Value::as_str) != Some("text") || !block.get("text").is_some_and(Value::is_string)
                })
                .map(|block| block.to_string().len())
                .sum()
        })
        .unwrap_or(0);
    blocks + value.get("structuredContent").map_or(0, |structured| structured.to_string().len())
}

/// The text blocks of a `tools/call` result, in order.
fn text_blocks(value: &Value) -> Vec<&str> {
    value
        .get("content")
        .and_then(Value::as_array)
        .map(|blocks| {
            blocks
                .iter()
                .filter(|block| block.get("type").and_then(Value::as_str) == Some("text"))
                .filter_map(|block| block.get("text").and_then(Value::as_str))
                .collect()
        })
        .unwrap_or_default()
}

/// A line with the text blocks kept up to `keep` bytes, then the cut line.
/// `dropped`: the bytes of the blocks that are not text, always left out.
fn cut_result_line(id: &Value, texts: &[&str], keep: usize, is_error: &Value, dropped: usize) -> (String, usize) {
    let mut content: Vec<Value> = Vec::new();
    let mut remaining = keep;
    let mut used = 0usize;
    for text in texts {
        if remaining >= text.len() {
            content.push(json!({"type": "text", "text": text}));
            remaining -= text.len();
            used += text.len();
        } else {
            let part = truncate(text, remaining);
            if !part.is_empty() {
                content.push(json!({"type": "text", "text": part}));
                used += part.len();
            }
            break;
        }
    }
    let total: usize = texts.iter().map(|text| text.len()).sum();
    content.push(json!({"type": "text", "text": cut_line_text(total - used + dropped)}));
    let line = json!({
        "jsonrpc": "2.0",
        "id": id,
        "result": {"content": content, "isError": is_error},
    })
    .to_string();
    (line, used)
}

/// The text of the block that says how much of a cut result was left out.
fn cut_line_text(left_out: usize) -> String {
    format!("[Pitwall cut this result: {left_out} bytes left out]")
}

/// The first `max_bytes` bytes of `text`, never inside a character.
fn truncate(text: &str, max_bytes: usize) -> &str {
    if text.len() <= max_bytes {
        return text;
    }
    let mut end = max_bytes;
    while !text.is_char_boundary(end) {
        end -= 1;
    }
    &text[..end]
}

/// One JSON-RPC error object.
fn error_json(id: Value, code: i64, message: &str) -> Value {
    json!({"jsonrpc": "2.0", "id": id, "error": {"code": code, "message": message}})
}

/// One JSON-RPC error, as the text of a reply.
fn error_reply(id: Value, code: i64, message: &str) -> String {
    error_json(id, code, message).to_string()
}

/// The text of the tool `workspace_info` (section 16.4).
fn workspace_text(ctx: &HubContext) -> String {
    let mut lines = vec![
        format!("project: {}", ctx.project),
        format!("host: {}", ctx.host),
        format!("folder: {}", ctx.folder),
    ];
    if !ctx.branch.is_empty() {
        lines.push(format!("branch: {}, made from {}", ctx.branch, ctx.start_ref));
    }
    if let Some(port) = ctx.port {
        // In `u32`, so no sum overflows; a block of 0 or 1 ends at the port.
        let last = u32::from(port) + u32::from(ctx.port_block.saturating_sub(1));
        lines.push(format!("ports: {port} to {last}"));
    }
    if !ctx.shared.is_empty() {
        lines.push(format!("shared folders: {}", ctx.shared.join(", ")));
    }
    lines.push("attachments: .context/attachments/".to_string());
    lines.join("\n")
}

#[cfg(test)]
mod tests {
    use super::*;

    fn context() -> HubContext {
        HubContext {
            engine_build: "0.1.0+test".into(),
            project: "Pitwall".into(),
            host: "Mac of the owner".into(),
            folder: "/Users/owner/pitwall/workspaces/caracas".into(),
            branch: "caracas".into(),
            start_ref: "origin/main".into(),
            port: Some(3_000),
            port_block: 10,
            shared: vec!["data".into(), "var/cache".into()],
        }
    }

    fn reply_in(message: &str, ctx: &HubContext) -> Value {
        let text = handle(message, ctx).expect("a reply");
        serde_json::from_str(&text).expect("valid JSON")
    }

    #[test]
    fn e40_initialize_with_an_unknown_version_answers_the_default() {
        let request = json!({
            "jsonrpc": "2.0",
            "id": 1,
            "method": "initialize",
            "params": {"protocolVersion": "2099-01-01"},
        });
        let value = reply_in(&request.to_string(), &context());
        assert_eq!(value["result"]["protocolVersion"], PROTOCOL_VERSION_DEFAULT);
        assert_eq!(value["result"]["serverInfo"]["version"], "0.1.0+test");
    }

    #[test]
    fn e40_a_numeric_id_and_a_text_id_come_back_as_they_came() {
        for id in [json!(41), json!("a-text-id")] {
            let request = json!({"jsonrpc": "2.0", "id": id, "method": "ping"});
            let value = reply_in(&request.to_string(), &context());
            assert_eq!(value["id"], id, "{id}");
        }
    }

    #[test]
    fn e40_tools_call_with_no_arguments_works() {
        let request = json!({
            "jsonrpc": "2.0",
            "id": 3,
            "method": "tools/call",
            "params": {"name": "workspace_info"},
        });
        let value = reply_in(&request.to_string(), &context());
        assert_eq!(value["result"]["isError"], false);
        assert!(
            value["result"]["content"][0]["text"]
                .as_str()
                .expect("a text")
                .contains("project: Pitwall")
        );
    }

    #[test]
    fn e40_workspace_info_leaves_out_the_lines_a_plain_folder_does_not_have() {
        let mut bare = context();
        bare.branch.clear();
        bare.port = None;
        bare.shared.clear();
        let text = workspace_text(&bare);
        assert_eq!(
            text,
            "project: Pitwall\nhost: Mac of the owner\n\
             folder: /Users/owner/pitwall/workspaces/caracas\nattachments: .context/attachments/"
        );
        assert!(!text.contains("branch:"));
        assert!(!text.contains("ports:"));
        assert!(!text.contains("shared folders:"));
    }

    #[test]
    fn e404_at_the_budget_is_not_cut() {
        let id = json!(7);
        let line_len = |text: &str| {
            json!({"jsonrpc": "2.0", "id": 7, "result": {"content": [{"type": "text", "text": text}], "isError": false}})
                .to_string()
                .len()
        };
        let room = HUB_RESULT_MAX_BYTES - line_len("");
        let at = "x".repeat(room);
        assert_eq!(line_len(&at), HUB_RESULT_MAX_BYTES);
        let value = json!({"content": [{"type": "text", "text": at}], "isError": false});
        let text = call_reply(&id, &CallOutcome::Result(value.clone()));
        assert_eq!(text.len(), HUB_RESULT_MAX_BYTES);
        assert_eq!(
            serde_json::from_str::<Value>(&text).expect("valid JSON"),
            json!({"jsonrpc": "2.0", "id": 7, "result": value})
        );
    }

    /// F1E (finding 18): a dropped image and `structuredContent` count in
    /// the bytes left out. The old count held text only and said 0.
    #[test]
    fn e404_cut_counts_the_blocks_that_are_not_text() {
        let image = json!({"type": "image", "data": "A".repeat(300_000), "mimeType": "image/png"});
        let structured = json!({"rows": "r".repeat(1_000)});
        let value = json!({
            "content": [{"type": "text", "text": "short"}, image.clone()],
            "structuredContent": structured.clone(),
            "isError": false,
        });
        let text = call_reply(&json!(1), &CallOutcome::Result(value));
        let line = serde_json::from_str::<Value>(&text).expect("valid JSON");
        let content = line["result"]["content"].as_array().expect("content");
        assert_eq!(content[0]["text"], "short");
        let expected = image.to_string().len() + structured.to_string().len();
        assert_eq!(content[1]["text"], format!("[Pitwall cut this result: {expected} bytes left out]"));
    }

    #[test]
    fn e404_cut_falls_at_a_character_border() {
        let id = json!("multi");
        let second = "é".repeat(HUB_RESULT_MAX_BYTES);
        let text = call_reply(
            &id,
            &CallOutcome::Result(json!({"content": [{"type": "text", "text": second}], "isError": false})),
        );
        assert!(text.len() <= HUB_RESULT_MAX_BYTES, "{}", text.len());
        let value = serde_json::from_str::<Value>(&text).expect("valid JSON");
        let content = value["result"]["content"].as_array().expect("content");
        assert_eq!(content.len(), 2, "{content:?}");
        let kept = content[0]["text"].as_str().expect("a text");
        assert!(second.starts_with(kept) && kept.len() < second.len());
        // Every kept byte is a whole `é`: the cut never splits one.
        assert!(kept.chars().all(|character| character == 'é'));
        assert_eq!(kept.len() % 2, 0);
    }

    #[test]
    fn e404_a_text_id_and_a_null_id_come_back_as_they_came() {
        for id in [json!("a-text-id"), Value::Null] {
            let text = call_reply(
                &id,
                &CallOutcome::Text {
                    text: "hi".into(),
                    is_error: false,
                },
            );
            let value = serde_json::from_str::<Value>(&text).expect("valid JSON");
            assert_eq!(value["id"], id, "{id}");
        }
    }
}
