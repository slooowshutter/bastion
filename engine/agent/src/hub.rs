//! Card E40. The tool hub: the MCP server of the engine, as a pure function
//! of one JSON-RPC message (CONTRACTS-3.md section 16).
//!
//! The agent starts `bastion mcp --chat <chat_id>` as a stdio MCP server.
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

use bastion_core::limits::{EVENT_TEXT_MAX_BYTES, FEEDBACK_DETAILS_MAX_BYTES, FEEDBACK_TITLE_MAX_BYTES, HUB_RESULT_MAX_BYTES};
use bastion_core::text;
use bastion_protocol::pb;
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

/// The name of the hub, written once: `SERVER_NAME` and the two forms of
/// the name of a hub tool are made of it at compile time.
macro_rules! hub_name {
    () => {
        "bastion"
    };
}

/// The name of the MCP server of the hub. The agent names its tools
/// `mcp__bastion__<tool>`.
pub const SERVER_NAME: &str = hub_name!();

/// What Claude and Codex call a hub tool: `mcp__bastion__<tool>`.
pub const MCP_TOOL_PREFIX: &str = concat!("mcp__", hub_name!(), "__");

/// What OpenCode calls a hub tool: `bastion_<tool>` (CONTRACTS-4.md 10.4
/// rule 2).
pub const OPENCODE_TOOL_PREFIX: &str = concat!(hub_name!(), "_");

/// The one tool of part 3 (section 16.4).
const WORKSPACE_INFO: &str = "workspace_info";

/// The description of `workspace_info` in `tools/list`.
const WORKSPACE_INFO_DESCRIPTION: &str =
    "Where this chat works: the project, the branch and its base, the port block, the shared folders and the host.";

/// The engine tool of part 10 (CONTRACTS-10.md section 3), beside
/// `workspace_info` in every chat.
pub const SEND_FEEDBACK: &str = "send_feedback";

/// The engine tool of part 26 (CONTRACTS-26.md section 6): live queries and
/// control of paired iPhones registered with Phone Bridge.
pub const PHONE_TOOL: &str = "phone";

/// The description of `send_feedback` in `tools/list`.
const SEND_FEEDBACK_DESCRIPTION: &str = "Send feedback to the owner of Bastion: a tool you needed and did not have, a screen, tool or flow that got in your way, or an error. Write what you tried, what happened and what you expected. Never paste a secret, a token or a password.";

/// The answer of a `send_feedback` that was stored.
pub const FEEDBACK_SAVED: &str = "Feedback saved. The owner reads it on the Feedback page.";

/// The tool error of a `send_feedback` past `FEEDBACK_PER_HOUR`.
pub const FEEDBACK_TOO_MUCH: &str = "Too much feedback from this chat. Try again in an hour.";

/// The MCP versions that the hub speaks. `initialize` answers with the one
/// of the request when it is one of these.
const PROTOCOL_VERSIONS: [&str; 4] = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"];

/// The version that `initialize` answers with for any other request.
const PROTOCOL_VERSION_DEFAULT: &str = "2025-06-18";

/// The text of a tool that is off and holds no `why` of its own (5.3).
const OFF_TEXT: &str = "This tool is off in Bastion.";

/// The value of `--allowedTools`: `mcp__bastion`. The whole hub: the engine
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
/// {"mcpServers":{"bastion":{"type":"stdio","command":"<tool>","args":["--root","<root>","mcp","--chat","<chat_id>"]}}}
/// ```
///
/// `bastion` is `SERVER_NAME`. `<tool>` and `<root>` are the two paths as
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
///      `{"protocolVersion":<version>,"capabilities":{"tools":{}},"serverInfo":{"name":"bastion","version":<ctx.engine_build>}}`.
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

/// The hub tool `send_feedback` (CONTRACTS-10.md section 3): offered, and
/// never asked about. The engine puts it right after `workspace_info` in the
/// tools of every chat (`hub_call`), outside `tools::offered_hub_tools`,
/// whose lists the tools panel and the tests of part 4 hold as they are.
///
/// `read_only` is true, so `tools/list` gives it `readOnlyHint`: that is how
/// a Codex chat runs a hub tool with no question of its own (CONTRACTS-4.md
/// 5.2), and section 3 allows it with no approval wherever `workspace_info`
/// is. It writes only a row for the owner to read, never a file of the
/// workspace or anything outside the engine.
/// One registered iPhone as `phone_tool` describes it to agents (CONTRACTS-26.md).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PhoneSummary {
    pub name: String,
    pub connected: bool,
    pub capabilities: Vec<String>,
}

/// The `phone` hub tool (CONTRACTS-26.md section 6), added whenever at least
/// one iPhone is registered with Phone Bridge on this host.
pub fn phone_tool(phones: &[PhoneSummary]) -> HubTool {
    let mut description = String::from(
        "Query or control native apps on a paired iPhone (Bastion Phone Bridge). \
         Use source=\"capabilities\" action=\"list\" to inspect phones and actions. \
         Sources & actions: \
         reminders (list_lists, list, create, complete, update, delete); \
         calendar (list_calendars, list_events, create_event, update_event, delete_event); \
         health (summary, workouts, sleep, samples, write_sample); \
         photos (list_albums, search [from, to, near_lat, near_lon, radius_m, album, screenshots_only, favorites_only, media_type, text_query, limit], get_photo [id, max_dimension, ocr, classify], favorite, create_album); \
         contacts (search, get, list, create); \
         home (list, set_characteristic, run_scene); \
         motion (pedometer, activity); \
         location (current, visits); \
         music (now_playing, search_library, playlists, control); \
         focus (status). \
         Phones: ",
    );
    let parts: Vec<String> = phones
        .iter()
        .map(|p| {
            let status = if p.connected { "connected" } else { "offline" };
            if p.capabilities.is_empty() {
                format!("{} ({status}, no apps enabled)", p.name)
            } else {
                format!("{} ({status}: {})", p.name, p.capabilities.join(", "))
            }
        })
        .collect();
    description.push_str(&parts.join("; "));
    description.push('.');
    HubTool {
        hub_name: PHONE_TOOL.to_string(),
        description,
        input_schema: json!({
            "type": "object",
            "properties": {
                "phone": {
                    "type": "string",
                    "description": "Name of the paired iPhone. Optional when only one phone is registered or connected."
                },
                "source": {
                    "type": "string",
                    "enum": ["capabilities", "reminders", "calendar", "health", "photos", "contacts", "home", "motion", "location", "music", "focus"],
                    "description": "Which iPhone app or sensor to query/control."
                },
                "action": {
                    "type": "string",
                    "description": "Action to run on the source (e.g. list, create, search, get_photo, summary, workouts, sleep, current, status)."
                },
                "params": {
                    "type": "object",
                    "description": "Action-specific parameters as a JSON object."
                },
                "timeout_s": {
                    "type": "integer",
                    "minimum": 1,
                    "maximum": 120,
                    "description": "Optional timeout in seconds (default 30, max 120)."
                }
            },
            "required": ["source", "action"]
        }),
        kind: HubToolKind::Phone,
        offered: true,
        why: String::new(),
        asks: false,
        read_only: false,
    }
}

pub fn send_feedback_tool() -> HubTool {
    HubTool {
        hub_name: SEND_FEEDBACK.to_string(),
        description: SEND_FEEDBACK_DESCRIPTION.to_string(),
        input_schema: json!({
            "type": "object",
            "properties": {
                "kind": {"type": "string", "enum": ["missing_tool", "bad_design", "error"]},
                "title": {"type": "string", "description": "One line."},
                "details": {"type": "string"},
            },
            "required": ["kind", "title", "details"],
        }),
        kind: HubToolKind::SendFeedback,
        offered: true,
        why: String::new(),
        asks: false,
        read_only: true,
    }
}

/// The arguments of one `send_feedback`, checked.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FeedbackArguments {
    /// Never `UNSPECIFIED`.
    pub kind: pb::FeedbackKind,
    /// Trimmed, 1 to `FEEDBACK_TITLE_MAX_BYTES` bytes.
    pub title: String,
    /// At most `FEEDBACK_DETAILS_MAX_BYTES` bytes, as it came.
    pub details: String,
}

/// Checks the arguments of a `send_feedback` call (CONTRACTS-10.md section
/// 3). `Err` holds the reason, the text of the tool error (`isError` true):
/// `kind` is not one of the three names, `title` is not a text or is empty
/// after the trim or longer than `FEEDBACK_TITLE_MAX_BYTES`, `details` is not
/// a text or is longer than `FEEDBACK_DETAILS_MAX_BYTES`.
pub fn feedback_arguments(arguments: &Value) -> Result<FeedbackArguments, String> {
    let text = |name: &str| arguments.get(name).and_then(Value::as_str);
    let kind = match text("kind") {
        Some("missing_tool") => pb::FeedbackKind::MissingTool,
        Some("bad_design") => pb::FeedbackKind::BadDesign,
        Some("error") => pb::FeedbackKind::Error,
        _ => return Err("kind must be missing_tool, bad_design or error.".to_string()),
    };
    let title = text("title").unwrap_or("").trim();
    if title.is_empty() || title.len() > FEEDBACK_TITLE_MAX_BYTES {
        return Err(format!("title must be a text of 1 to {FEEDBACK_TITLE_MAX_BYTES} bytes."));
    }
    let Some(details) = text("details") else {
        return Err("details must be a text.".to_string());
    };
    if details.len() > FEEDBACK_DETAILS_MAX_BYTES {
        return Err(format!("details must be at most {FEEDBACK_DETAILS_MAX_BYTES} bytes."));
    }
    Ok(FeedbackArguments {
        kind,
        title: title.to_string(),
        details: details.to_string(),
    })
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
///     `{"content":[{"type":"text","text":<its why, or "This tool is off in Bastion.">}],"isError":true}`.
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
///   one text block `[Bastion cut this result: <n> bytes left out]` added;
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
            let message = text::head(message, EVENT_TEXT_MAX_BYTES);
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
            let part = text::head(text, remaining);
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
    format!("[Bastion cut this result: {left_out} bytes left out]")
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
            project: "Bastion".into(),
            host: "Mac of the owner".into(),
            folder: "/Users/owner/bastion/workspaces/caracas".into(),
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
                .contains("project: Bastion")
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
            "project: Bastion\nhost: Mac of the owner\n\
             folder: /Users/owner/bastion/workspaces/caracas\nattachments: .context/attachments/"
        );
        assert!(!text.contains("branch:"));
        assert!(!text.contains("ports:"));
        assert!(!text.contains("shared folders:"));
    }

    #[test]
    fn e1001_send_feedback_is_listed_with_its_schema_and_runs_in_the_engine() {
        let tools = [send_feedback_tool()];
        let list = serde_json::from_str::<Value>(
            &match step(r#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#, &context(), &tools) {
                HubStep::Reply(Some(text)) => text,
                other => panic!("{other:?}"),
            },
        )
        .expect("JSON");
        assert_eq!(
            list["result"]["tools"][0],
            json!({
                "name": "send_feedback",
                "description": SEND_FEEDBACK_DESCRIPTION,
                "inputSchema": {"type":"object","properties":{"kind":{"type":"string","enum":["missing_tool","bad_design","error"]},"title":{"type":"string","description":"One line."},"details":{"type":"string"}},"required":["kind","title","details"]},
                "annotations": {"readOnlyHint": true},
            })
        );
        let call = r#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"send_feedback","arguments":{"kind":"error"}}}"#;
        match step(call, &context(), &tools) {
            HubStep::Call { tool, arguments, .. } => {
                assert_eq!(tool.kind, HubToolKind::SendFeedback);
                assert!(!tool.asks);
                assert_eq!(arguments, json!({"kind": "error"}));
            }
            other => panic!("{other:?}"),
        }
    }

    #[test]
    fn e1001_feedback_arguments_are_checked() {
        let good =
            feedback_arguments(&json!({"kind": "bad_design", "title": "  The diff is slow \n", "details": ""})).expect("good arguments");
        assert_eq!(
            good,
            FeedbackArguments {
                kind: pb::FeedbackKind::BadDesign,
                title: "The diff is slow".into(),
                details: String::new(),
            }
        );
        let at_most = "t".repeat(FEEDBACK_TITLE_MAX_BYTES);
        assert!(feedback_arguments(&json!({"kind": "error", "title": at_most, "details": "d"})).is_ok());
        for (arguments, reason) in [
            (json!({"title": "t", "details": "d"}), "kind must be"),
            (json!({"kind": "praise", "title": "t", "details": "d"}), "kind must be"),
            (json!({"kind": "error", "title": "   ", "details": "d"}), "title must be"),
            (json!({"kind": "error", "details": "d"}), "title must be"),
            (
                json!({"kind": "error", "title": "t".repeat(FEEDBACK_TITLE_MAX_BYTES + 1), "details": "d"}),
                "title must be",
            ),
            (json!({"kind": "error", "title": "t"}), "details must be a text"),
            (json!({"kind": "error", "title": "t", "details": 3}), "details must be a text"),
            (
                json!({"kind": "error", "title": "t", "details": "d".repeat(FEEDBACK_DETAILS_MAX_BYTES + 1)}),
                "details must be at most",
            ),
        ] {
            let error = feedback_arguments(&arguments).expect_err("refused");
            assert!(error.starts_with(reason), "{arguments}: {error}");
        }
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
        assert_eq!(content[1]["text"], format!("[Bastion cut this result: {expected} bytes left out]"));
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
