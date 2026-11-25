//! Card E53. What the engine writes to `codex app-server`, as pure
//! functions: the arguments of the process (CONTRACTS-5.md 5.1, 5.9), the
//! lines of the handshake, a prompt, an interrupt and a resume (5.2 to
//! 5.5), the requests of a side process (5.8, 11.1, 12.3), and the answers
//! to an approval (9.2) and to a request that the engine does not support
//! (5.8).
//!
//! The conversation of the lead (card E59) calls these and decides when;
//! this file decides only the bytes. Every line is built with `crate::rpc`
//! (`Dialect::Bare`): no other code writes JSON-RPC. The order of the keys
//! inside `params` is free (4.3 rule 2).
//!
//! **The lead reads every flag and every variable of this file one by one
//! as command-line data**: the arguments go to the process as a list,
//! never through a shell, and every value that comes from data (a path, a
//! name of a server, a provider) is written as a JSON string, which is a
//! TOML basic string (5.1).
//!
//! Pure: no I/O, no clock, no log. Nothing here panics.

use crate::rpc::{self, Dialect};
use crate::tools::Family;
use pitwall_core::limits::HUB_CALL_MAX;
use pitwall_protocol::pb;
use serde_json::{Value, json};

/// The compact JSON text of a value, with U+007F (DEL) written as
/// `\u007f`: `serde_json` escapes a `"`, a `\` and the control characters
/// below 0x20, so no line end survives, but it leaves a DEL raw, and TOML
/// refuses a raw DEL in a basic string (5.1). Every value of a `-c` flag
/// goes through this.
fn json_text(value: &Value) -> String {
    value.to_string().replace('\u{7f}', "\\u007f")
}

/// The compact JSON text of one string value (5.1). `json_text` writes a
/// DEL as `\u007f`.
fn json_string(text: &str) -> String {
    json_text(&Value::String(text.to_string()))
}

/// One `-c`, `<key>=<value>` pair, as two entries of the argument list.
fn push_flag(result: &mut Vec<String>, key: &str, value: &str) {
    result.push("-c".to_string());
    result.push(format!("{key}={value}"));
}

/// How the profile may touch one path (5.7).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Access {
    Read,
    Write,
}

/// One entry of the filesystem table of the profile `pitwall`, after the
/// four fixed ones (5.7): an absolute path and its access. Card E62 builds
/// the list (`sandbox_profile`); this file only writes it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ProfileEntry {
    pub path: String,
    pub access: Access,
}

/// What the command line of a chat process is made of (5.1).
#[derive(Debug, Clone)]
pub struct ChatArgs<'a> {
    /// `command[1..]` of the agent entry: the rest of its command.
    pub rest: &'a [String],
    /// The names of the MCP servers of the owner's config, from
    /// `config/read` (5.8 rule 2), in their order.
    pub owner_servers: &'a [String],
    /// The absolute path of the `pitwall` tool (the hub, section 14).
    pub tool: &'a str,
    /// The root of the engine.
    pub root: &'a str,
    pub chat_id: &'a str,
    /// The entries of the profile after the four fixed ones, in their order.
    pub profile: &'a [ProfileEntry],
    /// The provider of the entry (17.2). Empty: none.
    pub model_provider: &'a str,
}

/// Why the arguments of a chat process cannot be written (5.8 rules 2 and
/// 4). The start then fails with the notice of that rule.
#[derive(Debug, Clone, PartialEq, Eq, thiserror::Error)]
pub enum ArgsError {
    /// A server of the owner is named `pitwall` (5.8 rule 2).
    #[error("an MCP server of the owner's Codex config is named pitwall")]
    HubName,
    /// A server name that a bare TOML key cannot hold (5.8 rule 4).
    #[error("the MCP server {0} has a name that cannot be turned off")]
    ServerName(String),
}

/// The kind of an approval request of Codex (9.2).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ApprovalKind {
    /// `item/commandExecution/requestApproval`.
    Command,
    /// `item/fileChange/requestApproval`.
    FileChange,
    /// `mcpServer/elicitation/request` with `_meta.codex_approval_kind`
    /// `mcp_tool_call`.
    McpTool,
}

/// The kind of an approval request of the agent (9.2), from its method and
/// its params: `item/commandExecution/requestApproval`,
/// `item/fileChange/requestApproval`, and `mcpServer/elicitation/request`
/// with the `mode` `form` and `_meta.codex_approval_kind` `mcp_tool_call`
/// (5.8). `None` for every other request: one of "the others" of 5.8,
/// also an elicitation of another mode with that `_meta`.
pub fn approval_kind(request: &Value) -> Option<ApprovalKind> {
    let params = request.get("params").unwrap_or(&Value::Null);
    match request.get("method").and_then(Value::as_str)? {
        "item/commandExecution/requestApproval" => Some(ApprovalKind::Command),
        "item/fileChange/requestApproval" => Some(ApprovalKind::FileChange),
        "mcpServer/elicitation/request"
            if params.get("mode").and_then(Value::as_str) == Some("form")
                && params
                    .get("_meta")
                    .and_then(|meta| meta.get("codex_approval_kind"))
                    .and_then(Value::as_str)
                    == Some("mcp_tool_call") =>
        {
            Some(ApprovalKind::McpTool)
        }
        _ => None,
    }
}

/// One block of the `input` of `turn/start` (5.3).
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Input<'a> {
    /// A text of the owner: `{"type":"text","text":<text>}`.
    Text(&'a str),
    /// A picture of the four media types, at most
    /// `ATTACHMENT_IMAGE_MAX_BYTES`: `{"type":"localImage","path":<absolute>}`
    /// followed by `{"type":"text","text":<relative>}` (the path relative
    /// to the workspace). `localImage` is in the schema, in no recording.
    Picture { absolute: &'a str, relative: &'a str },
    /// Any other attachment: `{"type":"text","text":<relative>}`.
    File { relative: &'a str },
}

/// True when `name` can be written as a bare TOML key in
/// `mcp_servers.<name>.enabled=false`: 1 or more characters, each an ASCII
/// letter, an ASCII digit, `_` or `-` (5.8 rule 4).
pub fn server_name_ok(name: &str) -> bool {
    !name.is_empty()
        && name
            .bytes()
            .all(|byte| byte.is_ascii_alphanumeric() || byte == b'_' || byte == b'-')
}

/// True when Codex can take `path` as a key of the filesystem table: it
/// holds none of `*`, `?`, `[`, `]`. Codex 0.153.4 reads such a key as a
/// pattern and allows a pattern only `deny`, so one such key stops the whole
/// config from loading (5.7, lead decision of the review of 14 Nov). The
/// caller refuses the start instead.
pub fn profile_path_ok(path: &str) -> bool {
    !path.contains(['*', '?', '[', ']'])
}

/// The filesystem table of the profile, on one line (5.1, 5.7). Exactly:
///
/// ```text
/// {":minimal" = "read", ":root" = "read", ":project_roots" = {"." = "write"}, ":tmpdir" = "write", "<path>" = "<access>", …}
/// ```
///
/// The four fixed entries first, then each entry of `profile` in its order.
/// Each key is the path as a JSON string (`serde_json`), then ` = `, then
/// `"read"` or `"write"`; the entries are joined with `, `; no line end.
/// With an empty `profile` the table ends after `":tmpdir" = "write"`
/// (a project of kind `FOLDER`, 5.7 rule 3). Each path passes
/// `profile_path_ok`: the caller checks it.
pub fn filesystem_table(profile: &[ProfileEntry]) -> String {
    let mut table = String::from(r#"{":minimal" = "read", ":root" = "read", ":project_roots" = {"." = "write"}, ":tmpdir" = "write""#);
    for entry in profile {
        table.push_str(", ");
        table.push_str(&json_string(&entry.path));
        table.push_str(match entry.access {
            Access::Read => " = \"read\"",
            Access::Write => " = \"write\"",
        });
    }
    table.push('}');
    table
}

/// The arguments of a chat process after the program as part 5 wrote them
/// (5.1); the engine starts a process with `chat_args_with_tools`, which
/// adds the flags of part 4 after entry 8. Each an entry of the list (a
/// `-c` and its value are two entries), in this order:
///
/// 1. each entry of `args.rest`;
/// 2. `app-server`;
/// 3. `-c`, `notify=[]`;
/// 4. `-c`, `features.multi_agent=false`;
/// 5. `-c`, `features.apps=false`, `-c`, `features.plugins=false`;
/// 6. for each name of `args.owner_servers` in its order:
///    `-c`, `mcp_servers.<name>.enabled=false`;
/// 7. `-c`, `mcp_servers.pitwall.command=<tool as a JSON string>`;
/// 8. `-c`, `mcp_servers.pitwall.args=<["--root",<root>,"mcp","--chat",<chat_id>] as compact JSON>`;
/// 9. `-c`, `permissions.pitwall.filesystem=<filesystem_table(args.profile)>`;
/// 10. `-c`, `permissions.pitwall.network.enabled=false`;
/// 11. `-c`, `default_permissions="pitwall"`;
/// 12. with a model provider: `-c`, `model_provider=<provider as a JSON string>`.
///
/// No model and no effort (5.1: they go in the protocol). `HubName` when
/// an owner server is named `pitwall`; else `ServerName` for the first
/// name that `server_name_ok` refuses.
pub fn chat_args(args: &ChatArgs<'_>) -> Result<Vec<String>, ArgsError> {
    build_chat_args(args, &[])
}

/// `chat_args` with the flags of part 4 (CONTRACTS-4.md 22.6, card E417)
/// right after the two `mcp_servers.pitwall` flags (entries 7 and 8):
/// `tool_flags(off)`. The same errors as `chat_args`.
pub fn chat_args_with_tools(args: &ChatArgs<'_>, off: &[String]) -> Result<Vec<String>, ArgsError> {
    build_chat_args(args, &tool_flags(off))
}

/// The flags of part 4, each `-c` and its `<key>=<value>` as two entries:
/// `-c`, `mcp_servers.pitwall.tool_timeout_sec=<HUB_CALL_MAX in seconds>`
/// (CONTRACTS-4.md 5.4: a call of the hub can wait for a card and then for
/// a nested turn, and Codex stops an MCP call after 60 seconds by
/// default), then for each built-in tool of Codex (10.3) that `off` names,
/// in the order of 10.3, its flags of 10.5 (`off_flags`). A name of `off`
/// that 10.3 does not list adds nothing. Each value is TOML written with
/// `serde_json` (5.1).
pub fn tool_flags(off: &[String]) -> Vec<String> {
    let mut result = Vec::new();
    push_flag(
        &mut result,
        "mcp_servers.pitwall.tool_timeout_sec",
        &json_text(&json!(HUB_CALL_MAX.as_secs())),
    );
    for tool in Family::Codex.builtins().iter().filter(|tool| off.iter().any(|name| name == *tool)) {
        for (key, value) in off_flags(tool) {
            push_flag(&mut result, key, &json_text(&value));
        }
    }
    result
}

/// The `-c` keys and values that turn off one built-in tool of Codex
/// (CONTRACTS-4.md 10.5), in the order of 10.5. None for `apply_patch`: no
/// flag turns it off, and it is locked (10.2 rule 4).
fn off_flags(tool: &str) -> Vec<(&'static str, Value)> {
    let off = |keys: &[&'static str]| -> Vec<(&'static str, Value)> { keys.iter().map(|key| (*key, json!(false))).collect() };
    match tool {
        // `unified_exec` gives the model a second command tool, `exec_command`.
        "shell" => off(&["features.shell_tool", "features.unified_exec"]),
        "web_search" => vec![("web_search", json!("disabled"))],
        "view_image" => off(&["features.view_image"]),
        "image_generation" => off(&["features.image_generation"]),
        "browser_use" => off(&[
            "features.browser_use",
            "features.browser_use_external",
            "features.browser_use_full_cdp_access",
            "features.in_app_browser",
        ]),
        "computer_use" => off(&["features.computer_use"]),
        "sleep_tool" => off(&["features.sleep_tool"]),
        "tool_suggest" => off(&["features.tool_suggest"]),
        _ => Vec::new(),
    }
}

/// The arguments of `chat_args`, with `part4` (whole `-c` pairs) after
/// entry 8.
fn build_chat_args(args: &ChatArgs<'_>, part4: &[String]) -> Result<Vec<String>, ArgsError> {
    if args.owner_servers.iter().any(|name| name == "pitwall") {
        return Err(ArgsError::HubName);
    }
    if let Some(bad) = args.owner_servers.iter().find(|name| !server_name_ok(name)) {
        return Err(ArgsError::ServerName(bad.clone()));
    }
    let mut result: Vec<String> = args.rest.to_vec();
    result.push("app-server".to_string());
    push_flag(&mut result, "notify", "[]");
    push_flag(&mut result, "features.multi_agent", "false");
    push_flag(&mut result, "features.apps", "false");
    push_flag(&mut result, "features.plugins", "false");
    for name in args.owner_servers {
        push_flag(&mut result, &format!("mcp_servers.{name}.enabled"), "false");
    }
    push_flag(&mut result, "mcp_servers.pitwall.command", &json_string(args.tool));
    push_flag(
        &mut result,
        "mcp_servers.pitwall.args",
        &json_text(&json!(["--root", args.root, "mcp", "--chat", args.chat_id])),
    );
    result.extend_from_slice(part4);
    push_flag(&mut result, "permissions.pitwall.filesystem", &filesystem_table(args.profile));
    push_flag(&mut result, "permissions.pitwall.network.enabled", "false");
    push_flag(&mut result, "default_permissions", &json_string("pitwall"));
    if !args.model_provider.is_empty() {
        push_flag(&mut result, "model_provider", &json_string(args.model_provider));
    }
    Ok(result)
}

/// The arguments of a side process after the program (5.9): each entry of
/// `rest`, `app-server`, `-c`, `notify=[]`, `-c`, `features.apps=false`,
/// `-c`, `features.plugins=false`, and with a model provider (not empty)
/// `-c`, `model_provider=<provider as a JSON string>`.
pub fn side_args(rest: &[String], model_provider: &str) -> Vec<String> {
    let mut result: Vec<String> = rest.to_vec();
    result.push("app-server".to_string());
    push_flag(&mut result, "notify", "[]");
    push_flag(&mut result, "features.apps", "false");
    push_flag(&mut result, "features.plugins", "false");
    if !model_provider.is_empty() {
        push_flag(&mut result, "model_provider", &json_string(model_provider));
    }
    result
}

/// `{"id":<id>,"method":"initialize","params":{"clientInfo":{"name":"pitwall","title":"Pitwall","version":<version>}}}`
/// (5.2 step 1). `version` is the build of the engine.
pub fn initialize(id: u64, version: &str) -> Vec<u8> {
    rpc::request(
        Dialect::Bare,
        id,
        "initialize",
        Some(json!({"clientInfo": {"name": "pitwall", "title": "Pitwall", "version": version}})),
    )
}

/// `{"method":"initialized"}` (5.2 step 2).
pub fn initialized() -> Vec<u8> {
    rpc::notification(Dialect::Bare, "initialized", None)
}

/// `thread/start` (5.2 step 3) of the mode `ASK`: `thread_start_with_mode`
/// with `ApprovalMode::Ask`.
pub fn thread_start(id: u64, cwd: &str, model: &str, developer_instructions: &str) -> Vec<u8> {
    thread_start_with_mode(id, cwd, model, developer_instructions, pb::ApprovalMode::Ask)
}

/// `thread/start` (5.2 step 3): `params` = `cwd`, `model` (only when
/// `model` is not empty), `approvalPolicy` of the mode (`approval_policy`,
/// CONTRACTS-12.md 9.6), `developerInstructions`. Never `sandbox`,
/// `baseInstructions` or `ephemeral`.
pub fn thread_start_with_mode(id: u64, cwd: &str, model: &str, developer_instructions: &str, mode: pb::ApprovalMode) -> Vec<u8> {
    let mut params = json!({
        "cwd": cwd,
        "approvalPolicy": approval_policy(mode),
        "developerInstructions": developer_instructions,
    });
    if !model.is_empty() {
        params["model"] = json!(model);
    }
    rpc::request(Dialect::Bare, id, "thread/start", Some(params))
}

/// `thread/resume` (5.5) of the mode `ASK`: `thread_resume_with_mode` with
/// `ApprovalMode::Ask`.
pub fn thread_resume(id: u64, thread_id: &str, cwd: &str, model: &str, developer_instructions: &str) -> Vec<u8> {
    thread_resume_with_mode(id, thread_id, cwd, model, developer_instructions, pb::ApprovalMode::Ask)
}

/// `thread/resume` (5.5): `params` = `threadId`, `excludeTurns` true,
/// `cwd`, `model` (only when not empty), `approvalPolicy` of the mode
/// (`approval_policy`), `developerInstructions`.
pub fn thread_resume_with_mode(
    id: u64,
    thread_id: &str,
    cwd: &str,
    model: &str,
    developer_instructions: &str,
    mode: pb::ApprovalMode,
) -> Vec<u8> {
    let mut params = json!({
        "threadId": thread_id,
        "excludeTurns": true,
        "cwd": cwd,
        "approvalPolicy": approval_policy(mode),
        "developerInstructions": developer_instructions,
    });
    if !model.is_empty() {
        params["model"] = json!(model);
    }
    rpc::request(Dialect::Bare, id, "thread/resume", Some(params))
}

/// The `approvalPolicy` of a mode (CONTRACTS-12.md 9.6): `"never"` for
/// `AUTO`, `"on-request"` for `ASK`. The engine never starts a process in
/// `UNSPECIFIED`; should one come here, Codex asks.
pub fn approval_policy(mode: pb::ApprovalMode) -> &'static str {
    match mode {
        pb::ApprovalMode::Auto => "never",
        pb::ApprovalMode::Ask | pb::ApprovalMode::Unspecified => "on-request",
    }
}

/// `turn/start` (5.3): `params` = `threadId`, `input` (the blocks of
/// `Input` in their order), `model` and `effort` each only when not empty.
/// Never `sandboxPolicy`, `approvalPolicy` or `cwd`.
pub fn turn_start(id: u64, thread_id: &str, input: &[Input<'_>], model: &str, effort: &str) -> Vec<u8> {
    let blocks: Vec<Value> = input
        .iter()
        .flat_map(|block| match block {
            Input::Text(text) => vec![json!({"type": "text", "text": text})],
            Input::Picture { absolute, relative } => vec![
                json!({"type": "localImage", "path": absolute}),
                json!({"type": "text", "text": relative}),
            ],
            Input::File { relative } => vec![json!({"type": "text", "text": relative})],
        })
        .collect();
    let mut params = json!({"threadId": thread_id, "input": blocks});
    if !model.is_empty() {
        params["model"] = json!(model);
    }
    if !effort.is_empty() {
        params["effort"] = json!(effort);
    }
    rpc::request(Dialect::Bare, id, "turn/start", Some(params))
}

/// `{"id":<id>,"method":"turn/interrupt","params":{"threadId":…,"turnId":<native turn>}}` (5.4).
pub fn turn_interrupt(id: u64, thread_id: &str, turn_id: &str) -> Vec<u8> {
    rpc::request(
        Dialect::Bare,
        id,
        "turn/interrupt",
        Some(json!({"threadId": thread_id, "turnId": turn_id})),
    )
}

/// `{"id":<id>,"method":"config/read","params":{"includeLayers":false}}` (5.8 rule 2).
pub fn config_read(id: u64) -> Vec<u8> {
    rpc::request(Dialect::Bare, id, "config/read", Some(json!({"includeLayers": false})))
}

/// `{"id":<id>,"method":"account/rateLimits/read"}`, with no `params` (12.3).
pub fn rate_limits_read(id: u64) -> Vec<u8> {
    rpc::request(Dialect::Bare, id, "account/rateLimits/read", None)
}

/// `model/list` (11.1): `params` = `{"includeHidden":false}`, and with a
/// cursor `{"includeHidden":false,"cursor":<cursor>}`.
pub fn model_list(id: u64, cursor: Option<&str>) -> Vec<u8> {
    let mut params = json!({"includeHidden": false});
    if let Some(cursor) = cursor {
        params["cursor"] = json!(cursor);
    }
    rpc::request(Dialect::Bare, id, "model/list", Some(params))
}

/// The answer to an approval request (9.2). `id` is the JSON `id` of the
/// agent's request, written back as it came. The decision of the owner:
/// `ALLOW_ONCE` is `accept`, `DENY` is `decline`, `DENY_AND_STOP` is
/// `cancel`. For a command and a file change:
/// `{"id":<id>,"result":{"decision":<d>}}`. For an MCP tool:
/// `{"id":<id>,"result":{"action":"accept","content":{}}}`, and with no
/// `content` for `decline` and `cancel`. `None` for another decision
/// (`ALLOW_SESSION`, `UNSPECIFIED`): the caller answers the command with
/// `INVALID_ARGUMENT`.
pub fn approval_answer(id: &Value, kind: ApprovalKind, decision: pb::ApprovalOption) -> Option<Vec<u8>> {
    let action = match decision {
        pb::ApprovalOption::AllowOnce => "accept",
        pb::ApprovalOption::Deny => "decline",
        pb::ApprovalOption::DenyAndStop => "cancel",
        _ => return None,
    };
    let result = match kind {
        ApprovalKind::Command | ApprovalKind::FileChange => json!({"decision": action}),
        ApprovalKind::McpTool => {
            if matches!(decision, pb::ApprovalOption::AllowOnce) {
                json!({"action": "accept", "content": {}})
            } else {
                json!({"action": action})
            }
        }
    };
    Some(rpc::result(Dialect::Bare, id, result))
}

/// The answer to an agent request that the engine does not support (5.8):
/// `{"id":<id>,"error":{"code":-32601,"message":"not supported by this host"}}`.
pub fn not_supported(id: &Value) -> Vec<u8> {
    rpc::error(Dialect::Bare, id, -32601, "not supported by this host")
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn parsed(line: &[u8]) -> Value {
        serde_json::from_slice(line).expect("a JSON line")
    }

    #[test]
    fn e53_a_path_with_a_quote_a_backslash_and_a_space_is_a_json_string() {
        let path = "/w/a \"b\"\\c d";
        let table = filesystem_table(&[ProfileEntry {
            path: path.to_string(),
            access: Access::Read,
        }]);
        let key = table
            .strip_prefix(r#"{":minimal" = "read", ":root" = "read", ":project_roots" = {"." = "write"}, ":tmpdir" = "write", "#)
            .expect("the fixed entries")
            .strip_suffix(r#" = "read"}"#)
            .expect("the end");
        let read_back: String = serde_json::from_str(key).expect("a JSON string");
        assert_eq!(read_back, path);

        let chat = chat_args(&ChatArgs {
            rest: &[],
            owner_servers: &[],
            tool: "/t",
            root: path,
            chat_id: "c",
            profile: &[],
            model_provider: "",
        })
        .expect("arguments");
        let args = chat
            .iter()
            .find_map(|arg| arg.strip_prefix("mcp_servers.pitwall.args="))
            .expect("the arguments flag");
        let list: Value = serde_json::from_str(args).expect("a JSON list");
        assert_eq!(list[1], json!(path));
    }

    #[test]
    fn e53_chat_args_with_a_model_provider_ends_with_the_provider() {
        let chat = chat_args(&ChatArgs {
            rest: &[],
            owner_servers: &[],
            tool: "/t",
            root: "/r",
            chat_id: "c",
            profile: &[],
            model_provider: "local-2",
        })
        .expect("arguments");
        assert_eq!(chat[chat.len() - 2], "-c");
        assert_eq!(chat[chat.len() - 1], r#"model_provider="local-2""#);
    }

    #[test]
    fn e53_server_name_ok_refuses_what_a_bare_key_cannot_hold() {
        for bad in ["", "a.b", "a b", "é"] {
            assert!(!server_name_ok(bad), "{bad:?}");
        }
        assert!(server_name_ok("a-b_2"));
    }

    #[test]
    fn e53_turn_start_with_a_picture_writes_the_image_then_the_relative_text() {
        let line = turn_start(
            3,
            "t",
            &[Input::Picture {
                absolute: "/w/a.png",
                relative: ".context/a.png",
            }],
            "",
            "",
        );
        let value = parsed(&line);
        assert_eq!(
            value["params"]["input"],
            json!([
                {"type": "localImage", "path": "/w/a.png"},
                {"type": "text", "text": ".context/a.png"}
            ])
        );
    }

    #[test]
    fn e53_approval_answer_gives_none_for_allow_session() {
        assert_eq!(
            approval_answer(&json!(0), ApprovalKind::Command, pb::ApprovalOption::AllowSession),
            None
        );
        assert_eq!(
            approval_answer(&json!(0), ApprovalKind::McpTool, pb::ApprovalOption::AllowSession),
            None
        );
    }

    /// Every `-c` value of one chat with a DEL in each data field: no raw
    /// DEL survives, and each flag reads back to the same text (5.1).
    #[test]
    fn e53_a_del_in_a_flag_is_written_as_the_toml_escape() {
        let del = '\u{7f}';
        let tool = format!("/t{del}");
        let root = format!("/r{del}");
        let chat_id = format!("c{del}");
        let path = format!("/w{del}");
        let provider = format!("p{del}");
        let profile = [ProfileEntry {
            path: path.clone(),
            access: Access::Write,
        }];
        let args = chat_args(&ChatArgs {
            rest: &[],
            owner_servers: &[],
            tool: &tool,
            root: &root,
            chat_id: &chat_id,
            profile: &profile,
            model_provider: &provider,
        })
        .expect("arguments");
        for arg in &args {
            assert!(!arg.contains(del), "a raw DEL in {arg:?}");
        }
        let flag = |key: &str| -> &str {
            args.iter()
                .find_map(|arg| arg.strip_prefix(key))
                .unwrap_or_else(|| panic!("the flag {key}"))
        };

        let command = flag("mcp_servers.pitwall.command=");
        assert!(command.contains(r"\u007f"), "{command}");
        assert_eq!(serde_json::from_str::<String>(command).expect("a JSON string"), tool);

        let list = flag("mcp_servers.pitwall.args=");
        assert!(list.contains(r"\u007f"), "{list}");
        let list: Value = serde_json::from_str(list).expect("a JSON list");
        assert_eq!(list[1], json!(root));
        assert_eq!(list[4], json!(chat_id));

        let table = flag("permissions.pitwall.filesystem=");
        assert!(table.contains(r"\u007f"), "{table}");
        let key = table
            .strip_prefix(r#"{":minimal" = "read", ":root" = "read", ":project_roots" = {"." = "write"}, ":tmpdir" = "write", "#)
            .and_then(|rest| rest.strip_suffix(r#" = "write"}"#))
            .expect("the profile entry");
        assert_eq!(serde_json::from_str::<String>(key).expect("a JSON string"), path);

        let provider_flag = flag("model_provider=");
        assert!(provider_flag.contains(r"\u007f"), "{provider_flag}");
        assert_eq!(serde_json::from_str::<String>(provider_flag).expect("a JSON string"), provider);
    }

    #[test]
    fn e53_a_value_without_del_is_written_as_before() {
        assert_eq!(json_string("plain"), r#""plain""#);
        assert_eq!(
            json_text(&json!(["--root", "/r", "mcp", "--chat", "c-1"])),
            r#"["--root","/r","mcp","--chat","c-1"]"#
        );
    }
}
