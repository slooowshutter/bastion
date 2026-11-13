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

use pitwall_protocol::not_built;
use pitwall_protocol::pb;
use serde_json::Value;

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
    let _ = name;
    not_built("E53")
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
/// (a project of kind `FOLDER`, 5.7 rule 3).
pub fn filesystem_table(profile: &[ProfileEntry]) -> String {
    let _ = profile;
    not_built("E53")
}

/// The arguments of a chat process after the program (5.1), each an entry
/// of the list (a `-c` and its value are two entries), in this order:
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
    let _ = args;
    not_built("E53")
}

/// The arguments of a side process after the program (5.9): each entry of
/// `rest`, `app-server`, `-c`, `notify=[]`, `-c`, `features.apps=false`,
/// `-c`, `features.plugins=false`, and with a model provider (not empty)
/// `-c`, `model_provider=<provider as a JSON string>`.
pub fn side_args(rest: &[String], model_provider: &str) -> Vec<String> {
    let _ = (rest, model_provider);
    not_built("E53")
}

/// `{"id":<id>,"method":"initialize","params":{"clientInfo":{"name":"pitwall","title":"Pitwall","version":<version>}}}`
/// (5.2 step 1). `version` is the build of the engine.
pub fn initialize(id: u64, version: &str) -> Vec<u8> {
    let _ = (id, version);
    not_built("E53")
}

/// `{"method":"initialized"}` (5.2 step 2).
pub fn initialized() -> Vec<u8> {
    not_built("E53")
}

/// `thread/start` (5.2 step 3): `params` = `cwd`, `model` (only when
/// `model` is not empty), `approvalPolicy` `"on-request"`,
/// `developerInstructions`. Never `sandbox`, `baseInstructions` or
/// `ephemeral`.
pub fn thread_start(id: u64, cwd: &str, model: &str, developer_instructions: &str) -> Vec<u8> {
    let _ = (id, cwd, model, developer_instructions);
    not_built("E53")
}

/// `thread/resume` (5.5): `params` = `threadId`, `excludeTurns` true,
/// `cwd`, `model` (only when not empty), `approvalPolicy` `"on-request"`,
/// `developerInstructions`.
pub fn thread_resume(id: u64, thread_id: &str, cwd: &str, model: &str, developer_instructions: &str) -> Vec<u8> {
    let _ = (id, thread_id, cwd, model, developer_instructions);
    not_built("E53")
}

/// `turn/start` (5.3): `params` = `threadId`, `input` (the blocks of
/// `Input` in their order), `model` and `effort` each only when not empty.
/// Never `sandboxPolicy`, `approvalPolicy` or `cwd`.
pub fn turn_start(id: u64, thread_id: &str, input: &[Input<'_>], model: &str, effort: &str) -> Vec<u8> {
    let _ = (id, thread_id, input, model, effort);
    not_built("E53")
}

/// `{"id":<id>,"method":"turn/interrupt","params":{"threadId":…,"turnId":<native turn>}}` (5.4).
pub fn turn_interrupt(id: u64, thread_id: &str, turn_id: &str) -> Vec<u8> {
    let _ = (id, thread_id, turn_id);
    not_built("E53")
}

/// `{"id":<id>,"method":"config/read","params":{"includeLayers":false}}` (5.8 rule 2).
pub fn config_read(id: u64) -> Vec<u8> {
    let _ = id;
    not_built("E53")
}

/// `{"id":<id>,"method":"account/rateLimits/read"}`, with no `params` (12.3).
pub fn rate_limits_read(id: u64) -> Vec<u8> {
    let _ = id;
    not_built("E53")
}

/// `model/list` (11.1): `params` = `{"includeHidden":false}`, and with a
/// cursor `{"includeHidden":false,"cursor":<cursor>}`.
pub fn model_list(id: u64, cursor: Option<&str>) -> Vec<u8> {
    let _ = (id, cursor);
    not_built("E53")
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
    let _ = (id, kind, decision);
    not_built("E53")
}

/// The answer to an agent request that the engine does not support (5.8):
/// `{"id":<id>,"error":{"code":-32601,"message":"not supported by this host"}}`.
pub fn not_supported(id: &Value) -> Vec<u8> {
    let _ = id;
    not_built("E53")
}
