//! Card E55. What the engine writes to an ACP agent and what it reads from
//! OpenCode's own commands, as pure functions (CONTRACTS-5.md 7.1 to 7.6,
//! 9.3, 11.2, 14, 15.3, and 5.10 for OpenCode).
//!
//! The conversation of the lead (card E60) calls these and decides when;
//! this file decides only the bytes. Every line is built with `crate::rpc`
//! (`Dialect::V2`): no other code writes JSON-RPC. The order of the keys
//! inside `params` and `result` is free (4.3 rule 2).
//!
//! **The lead reads every variable that this file builds one by one**
//! (`opencode_config`), **and `opencode_config_plain` line by line: it is
//! a security gate** (5.10).
//!
//! Pure: no I/O, no clock, no log. Nothing here panics, for any value and
//! any bytes.

use pitwall_protocol::not_built;
use pitwall_protocol::pb;
use serde_json::Value;

/// The variable that carries the settings of a chat to OpenCode (7.1).
pub const CONFIG_VARIABLE: &str = "OPENCODE_CONFIG_CONTENT";

/// The four agents of OpenCode that every config has (7.1).
pub const BUILT_IN_AGENTS: [&str; 4] = ["build", "plan", "general", "explore"];

/// One block of a `session/prompt` (7.3).
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Block<'a> {
    /// `{"type":"text","text":<text>}`. An attachment that is not sent as a
    /// picture is a text block with its relative path.
    Text(&'a str),
    /// `{"type":"image","mimeType":<mime_type>,"data":<data>}`, `data` the
    /// base64 of the file (no recording holds one: section 23). The caller
    /// adds the text block with the relative path after it.
    Image { mime_type: &'a str, data: &'a str },
}

/// What `OPENCODE_CONFIG_CONTENT` of a chat of the flavor `opencode` holds
/// (7.1).
#[derive(Debug, Clone)]
pub struct OpencodeConfig<'a> {
    /// The names of the owner's MCP servers (`ConfigNames::servers`).
    pub servers: &'a [String],
    /// The names of the agents of the owner's config (`ConfigNames::agents`).
    pub agents: &'a [String],
    /// The absolute path of `<root>/state/chats/<chat_id>/instruction.md`.
    pub instruction_file: &'a str,
}

/// What the engine reads of the output of `opencode debug config` (7.1).
/// Nothing else of the output is kept: it also holds the owner's providers.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct ConfigNames {
    /// The keys of the member `mcp`, in their order.
    pub servers: Vec<String>,
    /// The keys of the member `agent`, in their order.
    pub agents: Vec<String>,
    /// The agents of `agents` whose `permission` object has a key with `*`
    /// or `?`, in their order.
    pub wildcard_agents: Vec<String>,
    /// The top-level `permission` object, or its old form `tools`, has a
    /// key with `*` or `?`.
    pub top_wildcard: bool,
}

/// One config option of an ACP session (7.2, 11.2), as the engine reads it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ConfigOption {
    /// `id`: what `session/set_config_option` takes as `configId`.
    pub id: String,
    /// `currentValue`, empty when it is not a text.
    pub current: String,
    /// The `value` of each entry of `options` whose `value` is a text, in
    /// their order, with its `name` (the value again when it has none).
    pub values: Vec<(String, String)>,
}

/// One permission rule of an OpenCode agent: the permission it is about
/// (`bash`, `edit`, or a pattern of them) and its action (`allow`, `ask`,
/// `deny`).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PermissionRule {
    pub permission: String,
    pub action: String,
}

/// `{"jsonrpc":"2.0","id":<id>,"method":"initialize","params":{"protocolVersion":1,"clientCapabilities":{"fs":{"readTextFile":false,"writeTextFile":false},"terminal":false},"clientInfo":{"name":"pitwall","title":"Pitwall","version":<version>}}}`
/// (7.2 step 1). `protocolVersion` is `ACP_PROTOCOL_VERSION`.
pub fn initialize(id: u64, version: &str) -> Vec<u8> {
    let _ = (id, version);
    not_built("E55")
}

/// The stdio entry of the hub (section 14):
/// `{"name":"pitwall","command":<tool>,"args":["--root",<root>,"mcp","--chat",<chat_id>],"env":[]}`.
pub fn hub_server(tool: &str, root: &str, chat_id: &str) -> Value {
    let _ = (tool, root, chat_id);
    not_built("E55")
}

/// `session/new` with `params` = `cwd`, `mcpServers` (the list as given:
/// the engine gives `[hub_server(…)]`) (7.2 step 2).
pub fn session_new(id: u64, cwd: &str, mcp_servers: &[Value]) -> Vec<u8> {
    let _ = (id, cwd, mcp_servers);
    not_built("E55")
}

/// `session/resume` with `params` = `sessionId`, `cwd`, `mcpServers` (7.5).
pub fn session_resume(id: u64, session_id: &str, cwd: &str, mcp_servers: &[Value]) -> Vec<u8> {
    let _ = (id, session_id, cwd, mcp_servers);
    not_built("E55")
}

/// `session/load` with `params` = `sessionId`, `cwd`, `mcpServers` (7.5).
pub fn session_load(id: u64, session_id: &str, cwd: &str, mcp_servers: &[Value]) -> Vec<u8> {
    let _ = (id, session_id, cwd, mcp_servers);
    not_built("E55")
}

/// `session/set_config_option` with `params` = `sessionId`, `configId`,
/// `value` (7.2 step 3, 11.3).
pub fn set_config_option(id: u64, session_id: &str, config_id: &str, value: &str) -> Vec<u8> {
    let _ = (id, session_id, config_id, value);
    not_built("E55")
}

/// `session/prompt` with `params` = `sessionId`, `prompt` (the blocks in
/// their order) (7.3).
pub fn session_prompt(id: u64, session_id: &str, blocks: &[Block<'_>]) -> Vec<u8> {
    let _ = (id, session_id, blocks);
    not_built("E55")
}

/// The first text block of the first `session/prompt` of a new native
/// session of a plain ACP agent (15.3): `<pitwall>\n<instruction>\n</pitwall>`.
pub fn instruction_text(instruction: &str) -> String {
    let _ = instruction;
    not_built("E55")
}

/// The notification `{"jsonrpc":"2.0","method":"session/cancel","params":{"sessionId":…}}` (7.4).
pub fn session_cancel(session_id: &str) -> Vec<u8> {
    let _ = session_id;
    not_built("E55")
}

/// The answer to `session/request_permission` with a choice (9.3):
/// `{"jsonrpc":"2.0","id":<id>,"result":{"outcome":{"outcome":"selected","optionId":<option_id>}}}`.
pub fn permission_selected(id: &Value, option_id: &str) -> Vec<u8> {
    let _ = (id, option_id);
    not_built("E55")
}

/// The answer `{"jsonrpc":"2.0","id":<id>,"result":{"outcome":{"outcome":"cancelled"}}}`:
/// at an interrupt (7.4), and the "Deny" of a request with no usable
/// choice (9.3).
pub fn permission_cancelled(id: &Value) -> Vec<u8> {
    let _ = id;
    not_built("E55")
}

/// The answer to an agent request that the engine does not support (7.6):
/// `{"jsonrpc":"2.0","id":<id>,"error":{"code":-32601,"message":"not supported by this host"}}`.
pub fn not_supported(id: &Value) -> Vec<u8> {
    let _ = id;
    not_built("E55")
}

/// The value of `OPENCODE_CONFIG_CONTENT` (7.1), compact JSON on one line:
///
/// ```text
/// {"agent":{"<name>":{"permission":{"bash":"ask","edit":"ask"}},…},"instructions":["<instruction_file>"],"mcp":{"<server>":{"enabled":false},…},"permission":{"bash":"ask","edit":"ask"}}
/// ```
///
/// `agent` has one entry for each name of `config.agents` and of
/// `BUILT_IN_AGENTS`, each name once. `mcp` has one entry for each name of
/// `config.servers` (an empty object with none). A name of any form is a
/// JSON key. The keys of every object in `serde_json`'s order (sorted):
/// `bash` before `edit` in each `permission`, which is the order of 7.1.
pub fn opencode_config(config: &OpencodeConfig<'_>) -> String {
    let _ = config;
    not_built("E55")
}

/// What the engine reads of the output of `opencode debug config` (7.1):
/// the output, with the white space around it taken off, must be one JSON
/// object, else `None` (the start fails). Then: `servers` = the keys of
/// the object `mcp` (none when it is missing or not an object); `agents` =
/// the keys of the object `agent`; `wildcard_agents` = the agents whose
/// `permission` is an object with a key that holds `*` or `?`;
/// `top_wildcard` = the top-level `permission` or `tools` is an object
/// with such a key.
pub fn parse_config_names(output: &[u8]) -> Option<ConfigNames> {
    let _ = output;
    not_built("E55")
}

/// The agents that need `opencode debug agent <name>` before a start
/// (7.1): with `top_wildcard`, every name of `agents` and of
/// `BUILT_IN_AGENTS`, each once, in that order; else `wildcard_agents`.
pub fn agents_to_check(names: &ConfigNames) -> Vec<String> {
    let _ = names;
    not_built("E55")
}

/// True when a permission pattern matches a name: `*` matches any run of
/// characters (also none), `?` matches one character, every other
/// character matches itself (with its case).
pub fn pattern_matches(pattern: &str, name: &str) -> bool {
    let _ = (pattern, name);
    not_built("E55")
}

/// The rule of 7.1 on the rules of one agent, in their order: the last
/// rule whose `permission` pattern matches `bash` has the action `ask`,
/// and the last that matches `edit` has the action `ask`. False when no
/// rule matches one of them. **The output of `debug agent` is in no
/// recording**: reading these rules out of it is not in this card (the
/// lead adds the recording and that parse, card E60).
pub fn last_rules_ask(rules: &[PermissionRule]) -> bool {
    let _ = rules;
    not_built("E55")
}

/// The option of a category (`model`, `thought_level`, `mode`) in a
/// `configOptions` list (7.2, 11.2): the first entry whose `category` is
/// that text. `None` when there is none or `options` is not a list.
pub fn config_option(options: &Value, category: &str) -> Option<ConfigOption> {
    let _ = (options, category);
    not_built("E55")
}

/// The `models` answer of `list_models` for an ACP chat (11.2), from the
/// newest `configOptions`: the models are the values of the option of the
/// category `model` (`id` = value, `name` = name, `is_default` false), at
/// most `MODEL_LIST_MAX` and `MODEL_LIST_BYTES` of encoded `ModelChoice`
/// (then `cut`); `efforts` the values of the option of the category
/// `thought_level`, or none.
pub fn config_models(options: &Value) -> pb::ModelList {
    let _ = options;
    not_built("E55")
}

/// True when the bytes of one of `opencode.json`, `opencode.jsonc`,
/// `.opencode/opencode.json`, `.opencode/opencode.jsonc` are plain (5.10
/// rule 2): at most `PROJECT_CONFIG_FILE_MAX_BYTES` bytes, read by
/// `serde_json` as one JSON object (so a comment, a trailing comma, a BOM
/// are not plain), whose keys are only `$schema`, `model` and
/// `small_model`, each with a text value. An empty object is plain. The
/// walk of `.opencode/` (only this file and a regular `.gitignore`) is the
/// lead's (card E60).
pub fn opencode_config_plain(bytes: &[u8]) -> bool {
    let _ = bytes;
    not_built("E55")
}
