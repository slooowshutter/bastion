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
//! (`opencode_config`, and `opencode_tools_config` with the tools of part
//! 4, card E417), **and `opencode_config_plain` line by line: it is a
//! security gate** (5.10).
//!
//! Pure: no I/O, no clock, no log. Nothing here panics, for any value and
//! any bytes.

use crate::hub::SERVER_NAME;
use crate::rpc::{self, Dialect};
use crate::tools::Family;
use bastion_core::limits::{
    ACP_PROTOCOL_VERSION, MODEL_LIST_BYTES, MODEL_LIST_MAX, PROJECT_CONFIG_FILE_MAX_BYTES, SUBAGENTS_ARG_MAX_BYTES,
};
use bastion_protocol::pb;
use bastion_store::SubAgentRow;
use serde_json::{Map, Value, json};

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

/// `OPENCODE_CONFIG_CONTENT` with the tools of part 4 (CONTRACTS-4.md
/// 10.5, 12.4), as `opencode_tools_config` makes it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ToolsConfig {
    /// The value of the variable: compact JSON on one line.
    pub content: String,
    /// The sub-agent entries were above `SUBAGENTS_ARG_MAX_BYTES`, so none
    /// of them is in `content` (12.4): the chat gets the notice of 12.3.
    pub subagents_cut: bool,
    /// The names of the sub-agent entries in `content`, in their order.
    pub subagents: Vec<String>,
    /// Each entry of the member `agent` of `content`, in its order, with
    /// the rules of its `permission` in their order: what `debug agent`
    /// must end with for that agent (7.1).
    pub agents: Vec<(String, Vec<PermissionRule>)>,
}

/// `{"jsonrpc":"2.0","id":<id>,"method":"initialize","params":{"protocolVersion":1,"clientCapabilities":{"fs":{"readTextFile":false,"writeTextFile":false},"terminal":false},"clientInfo":{"name":"bastion","title":"Bastion","version":<version>}}}`
/// (7.2 step 1). `protocolVersion` is `ACP_PROTOCOL_VERSION`.
pub fn initialize(id: u64, version: &str) -> Vec<u8> {
    let params = json!({
        "protocolVersion": ACP_PROTOCOL_VERSION,
        "clientCapabilities": {
            "fs": {"readTextFile": false, "writeTextFile": false},
            "terminal": false,
        },
        "clientInfo": {"name": "bastion", "title": "Bastion", "version": version},
    });
    rpc::request(Dialect::V2, id, "initialize", Some(params))
}

/// The stdio entry of the hub (section 14):
/// `{"name":"bastion","command":<tool>,"args":["--root",<root>,"mcp","--chat",<chat_id>],"env":[]}`.
pub fn hub_server(tool: &str, root: &str, chat_id: &str) -> Value {
    json!({
        "name": SERVER_NAME,
        "command": tool,
        "args": ["--root", root, "mcp", "--chat", chat_id],
        "env": [],
    })
}

/// `session/new` with `params` = `cwd`, `mcpServers` (the list as given:
/// the engine gives `[hub_server(…)]`) (7.2 step 2).
pub fn session_new(id: u64, cwd: &str, mcp_servers: &[Value]) -> Vec<u8> {
    let params = json!({"cwd": cwd, "mcpServers": mcp_servers});
    rpc::request(Dialect::V2, id, "session/new", Some(params))
}

/// `session/resume` with `params` = `sessionId`, `cwd`, `mcpServers` (7.5).
pub fn session_resume(id: u64, session_id: &str, cwd: &str, mcp_servers: &[Value]) -> Vec<u8> {
    let params = json!({"sessionId": session_id, "cwd": cwd, "mcpServers": mcp_servers});
    rpc::request(Dialect::V2, id, "session/resume", Some(params))
}

/// `session/load` with `params` = `sessionId`, `cwd`, `mcpServers` (7.5).
pub fn session_load(id: u64, session_id: &str, cwd: &str, mcp_servers: &[Value]) -> Vec<u8> {
    let params = json!({"sessionId": session_id, "cwd": cwd, "mcpServers": mcp_servers});
    rpc::request(Dialect::V2, id, "session/load", Some(params))
}

/// `session/set_config_option` with `params` = `sessionId`, `configId`,
/// `value` (7.2 step 3, 11.3).
pub fn set_config_option(id: u64, session_id: &str, config_id: &str, value: &str) -> Vec<u8> {
    let params = json!({"sessionId": session_id, "configId": config_id, "value": value});
    rpc::request(Dialect::V2, id, "session/set_config_option", Some(params))
}

/// `session/prompt` with `params` = `sessionId`, `prompt` (the blocks in
/// their order) (7.3).
pub fn session_prompt(id: u64, session_id: &str, blocks: &[Block<'_>]) -> Vec<u8> {
    let prompt: Vec<Value> = blocks
        .iter()
        .map(|block| match block {
            Block::Text(text) => json!({"type": "text", "text": text}),
            Block::Image { mime_type, data } => json!({"type": "image", "mimeType": mime_type, "data": data}),
        })
        .collect();
    let params = json!({"sessionId": session_id, "prompt": prompt});
    rpc::request(Dialect::V2, id, "session/prompt", Some(params))
}

/// The first text block of the first `session/prompt` of a new native
/// session of a plain ACP agent (15.3): `<bastion>\n<instruction>\n</bastion>`.
pub fn instruction_text(instruction: &str) -> String {
    format!("<bastion>\n{instruction}\n</bastion>")
}

/// The notification `{"jsonrpc":"2.0","method":"session/cancel","params":{"sessionId":…}}` (7.4).
pub fn session_cancel(session_id: &str) -> Vec<u8> {
    rpc::notification(Dialect::V2, "session/cancel", Some(json!({"sessionId": session_id})))
}

/// The answer to `session/request_permission` with a choice (9.3):
/// `{"jsonrpc":"2.0","id":<id>,"result":{"outcome":{"outcome":"selected","optionId":<option_id>}}}`.
pub fn permission_selected(id: &Value, option_id: &str) -> Vec<u8> {
    rpc::result(Dialect::V2, id, json!({"outcome": {"outcome": "selected", "optionId": option_id}}))
}

/// The answer `{"jsonrpc":"2.0","id":<id>,"result":{"outcome":{"outcome":"cancelled"}}}`:
/// at an interrupt (7.4), and the "Deny" of a request with no usable
/// choice (9.3).
pub fn permission_cancelled(id: &Value) -> Vec<u8> {
    rpc::result(Dialect::V2, id, json!({"outcome": {"outcome": "cancelled"}}))
}

/// The answer to an agent request that the engine does not support (7.6):
/// `{"jsonrpc":"2.0","id":<id>,"error":{"code":-32601,"message":"not supported by this host"}}`.
pub fn not_supported(id: &Value) -> Vec<u8> {
    rpc::error(Dialect::V2, id, -32601, "not supported by this host")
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
/// The same text as `opencode_tools_config` with no tool off and no
/// sub-agent.
pub fn opencode_config(config: &OpencodeConfig<'_>) -> String {
    opencode_tools_config(config, &[], &[]).content
}

/// The value of `OPENCODE_CONFIG_CONTENT` with the tools of part 4
/// (CONTRACTS-4.md 10.5, 12.4; card E417): the one of `opencode_config`,
/// and
///
/// - in the top-level `permission` and in the `permission` of each entry
///   of `agent`: `"<tool>":"deny"` for each built-in tool of OpenCode
///   (10.3) that `off` names, after `bash` and `edit` (an `OFF` `bash` or
///   `edit` is `deny` in place of `ask`). A name that 10.3 does not list
///   adds nothing;
/// - in `agent`, one entry for each row of `subagents` (12.4):
///   `{"mode":"subagent","description":…,"prompt":…,"model":…,"permission":…}`,
///   `model` left out when empty, its `permission` as above with `deny`
///   also for each built-in tool of 10.3 that its `tools` does not hold
///   (when `tools` is not empty). It takes the place of an entry with the
///   same name: ours wins in a Bastion chat.
///
/// When the whole environment string with the sub-agent entries,
/// `OPENCODE_CONFIG_CONTENT=<content>`, is above `SUBAGENTS_ARG_MAX_BYTES`
/// (12.3: one string of the environment, under Linux's `MAX_ARG_STRLEN`),
/// every entry is left out and `subagents_cut` is true. `serde_json` writes the
/// keys of every object sorted: `bash`, then `edit`, then the other names
/// of 10.3, which all sort after `edit`, so each `deny` comes after the
/// two `ask` rules of part 5.
pub fn opencode_tools_config(config: &OpencodeConfig<'_>, off: &[String], subagents: &[SubAgentRow]) -> ToolsConfig {
    opencode_mode_config(config, off, subagents, pb::ApprovalMode::Ask, config.servers)
}

/// `opencode_tools_config` for an approval mode (CONTRACTS-12.md 9.6), with
/// `{"enabled":false}` in `mcp` for each name of `servers_off` only: the
/// engine gives every name of `config.servers` in `ASK` (7.1), and in
/// `AUTO` those that the owner turned off in Bastion (CONTRACTS-12.md 9.4),
/// so his other servers start. `ASK` (and `UNSPECIFIED`, which the engine
/// never starts a process in) with every name: exactly
/// `opencode_tools_config`. `AUTO`: no `ask` in any `permission` object
/// (only the `deny` of the tools that are off, 10.5 and 12.4). The rest is
/// the same.
pub fn opencode_mode_config(
    config: &OpencodeConfig<'_>,
    off: &[String],
    subagents: &[SubAgentRow],
    mode: pb::ApprovalMode,
    servers_off: &[String],
) -> ToolsConfig {
    let ask = mode != pb::ApprovalMode::Auto;
    let builtins = Family::OpenCode.builtins();
    let off: Vec<&str> = builtins
        .iter()
        .copied()
        .filter(|tool| off.iter().any(|name| name == tool))
        .collect();
    let permission = permission_of(&off, ask);
    let mut agent = Map::new();
    let names = config.agents.iter().map(String::as_str).chain(BUILT_IN_AGENTS.iter().copied());
    for name in names {
        agent
            .entry(name.to_string())
            .or_insert_with(|| json!({"permission": permission.clone()}));
    }
    let mut entries: Map<String, Value> = Map::new();
    for row in subagents {
        let deny: Vec<&str> = builtins
            .iter()
            .copied()
            .filter(|tool| off.contains(tool) || (!row.tools.is_empty() && !row.tools.iter().any(|name| name == tool)))
            .collect();
        let mut entry = Map::new();
        entry.insert("mode".to_string(), json!("subagent"));
        entry.insert("description".to_string(), json!(row.description));
        entry.insert("prompt".to_string(), json!(row.prompt));
        if !row.model.is_empty() {
            entry.insert("model".to_string(), json!(row.model));
        }
        entry.insert("permission".to_string(), permission_of(&deny, ask));
        entries.insert(row.name.clone(), Value::Object(entry));
    }
    let mut mcp = Map::new();
    for name in servers_off {
        mcp.insert(name.clone(), json!({"enabled": false}));
    }
    let content_of = |agent: &Map<String, Value>| {
        json!({
            "permission": permission,
            "agent": Value::Object(agent.clone()),
            "instructions": [config.instruction_file],
            "mcp": Value::Object(mcp.clone()),
        })
        .to_string()
    };
    let mut with_entries = agent.clone();
    with_entries.extend(entries.clone());
    let content = content_of(&with_entries);
    // The kernel sees `OPENCODE_CONFIG_CONTENT=<content>` as one string.
    let subagents_cut = !entries.is_empty() && CONFIG_VARIABLE.len() + 1 + content.len() > SUBAGENTS_ARG_MAX_BYTES;
    let (content, agent, subagents) = match subagents_cut {
        true => (content_of(&agent), agent, Vec::new()),
        false => (content, with_entries, entries.keys().cloned().collect()),
    };
    let agents = agent
        .iter()
        .map(|(name, entry)| (name.clone(), rules_of(entry.get("permission"))))
        .collect();
    ToolsConfig {
        content,
        subagents_cut,
        subagents,
        agents,
    }
}

/// The `permission` object of one entry of the variable: with `ask`,
/// `bash` and `edit` `ask` (7.1); and `deny` for each name of `deny`
/// (10.5, 12.4), which takes the place of an `ask`.
fn permission_of(deny: &[&str], ask: bool) -> Value {
    let mut permission = Map::new();
    if ask {
        for name in ["bash", "edit"] {
            let action = if deny.contains(&name) { "deny" } else { "ask" };
            permission.insert(name.to_string(), json!(action));
        }
    }
    for name in deny {
        permission.insert((*name).to_string(), json!("deny"));
    }
    Value::Object(permission)
}

/// The rules of a `permission` object of the variable, in its order.
fn rules_of(permission: Option<&Value>) -> Vec<PermissionRule> {
    permission
        .and_then(Value::as_object)
        .map(|object| {
            object
                .iter()
                .map(|(name, action)| PermissionRule {
                    permission: name.clone(),
                    action: action.as_str().unwrap_or_default().to_string(),
                })
                .collect()
        })
        .unwrap_or_default()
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
    let value: Value = serde_json::from_slice(output).ok()?;
    let object = value.as_object()?;
    let servers = keys_of(object.get("mcp"));
    let agents = keys_of(object.get("agent"));
    let agent_object = object.get("agent").and_then(Value::as_object);
    let mut wildcard_agents = Vec::new();
    for name in &agents {
        let permission = agent_object
            .and_then(|agents| agents.get(name))
            .and_then(|agent| agent.get("permission"));
        if has_wildcard_key(permission) {
            wildcard_agents.push(name.clone());
        }
    }
    let top_wildcard = has_wildcard_key(object.get("permission")) || has_wildcard_key(object.get("tools"));
    Some(ConfigNames {
        servers,
        agents,
        wildcard_agents,
        top_wildcard,
    })
}

/// The keys of a JSON object, in their order; empty for another value.
fn keys_of(value: Option<&Value>) -> Vec<String> {
    value
        .and_then(Value::as_object)
        .map(|object| object.keys().cloned().collect())
        .unwrap_or_default()
}

/// True when the value is an object with a key that holds `*` or `?`.
fn has_wildcard_key(value: Option<&Value>) -> bool {
    value
        .and_then(Value::as_object)
        .map(|object| object.keys().any(|key| key.contains('*') || key.contains('?')))
        .unwrap_or(false)
}

/// The agents that need `opencode debug agent <name>` before a start
/// (7.1): with `top_wildcard`, every name of `agents` and of
/// `BUILT_IN_AGENTS`, each once, in that order; else `wildcard_agents`.
pub fn agents_to_check(names: &ConfigNames) -> Vec<String> {
    if !names.top_wildcard {
        return names.wildcard_agents.clone();
    }
    let mut out = Vec::new();
    let all = names.agents.iter().map(String::as_str).chain(BUILT_IN_AGENTS.iter().copied());
    for name in all {
        if !out.iter().any(|seen: &String| seen.as_str() == name) {
            out.push(name.to_string());
        }
    }
    out
}

/// `agents_to_check`, with the sub-agent entries of the variable (12.4:
/// the wildcard check of 7.1 runs for them too): with `top_wildcard`, also
/// each name of `tools.subagents` that is not in the list yet, after the
/// others. A sub-agent with the name of an agent of the owner whose rules
/// have a wildcard is in the list already.
pub fn agents_to_check_with(names: &ConfigNames, tools: &ToolsConfig) -> Vec<String> {
    let mut out = agents_to_check(names);
    if names.top_wildcard {
        for name in &tools.subagents {
            if !out.contains(name) {
                out.push(name.clone());
            }
        }
    }
    out
}

/// True when a permission pattern matches a name: `*` matches any run of
/// characters (also none), `?` matches one character, every other
/// character matches itself (with its case).
pub fn pattern_matches(pattern: &str, name: &str) -> bool {
    let pattern: Vec<char> = pattern.chars().collect();
    let name: Vec<char> = name.chars().collect();
    let (mut p, mut n) = (0usize, 0usize);
    let (mut star, mut star_name) = (None, 0usize);
    while n < name.len() {
        if p < pattern.len() && (pattern[p] == '?' || pattern[p] == name[n]) {
            p += 1;
            n += 1;
        } else if p < pattern.len() && pattern[p] == '*' {
            star = Some(p);
            star_name = n;
            p += 1;
        } else if let Some(star) = star {
            p = star + 1;
            star_name += 1;
            n = star_name;
        } else {
            return false;
        }
    }
    while p < pattern.len() && pattern[p] == '*' {
        p += 1;
    }
    p == pattern.len()
}

/// The rule of 7.1 on the rules of one agent, in their order: the last
/// rule whose `permission` pattern matches `bash` has the action `ask`,
/// and the last that matches `edit` has the action `ask`. False when no
/// rule matches one of them. **The output of `debug agent` is in no
/// recording**: reading these rules out of it is not in this card (the
/// lead adds the recording and that parse, card E60).
pub fn last_rules_ask(rules: &[PermissionRule]) -> bool {
    let mut bash = None;
    let mut edit = None;
    for rule in rules {
        if pattern_matches(&rule.permission, "bash") {
            bash = Some(rule.action.as_str());
        }
        if pattern_matches(&rule.permission, "edit") {
            edit = Some(rule.action.as_str());
        }
    }
    bash == Some("ask") && edit == Some("ask")
}

/// The option of a category (`model`, `thought_level`, `mode`) in a
/// `configOptions` list (7.2, 11.2): the first entry whose `category` is
/// that text. `None` when there is none or `options` is not a list.
pub fn config_option(options: &Value, category: &str) -> Option<ConfigOption> {
    let entries = options.as_array()?;
    for entry in entries {
        if entry.get("category").and_then(Value::as_str) != Some(category) {
            continue;
        }
        let id = entry.get("id").and_then(Value::as_str).unwrap_or_default().to_string();
        let current = entry.get("currentValue").and_then(Value::as_str).unwrap_or_default().to_string();
        let mut values = Vec::new();
        if let Some(list) = entry.get("options").and_then(Value::as_array) {
            for option in list {
                if let Some(value) = option.get("value").and_then(Value::as_str) {
                    let name = option.get("name").and_then(Value::as_str).unwrap_or(value).to_string();
                    values.push((value.to_string(), name));
                }
            }
        }
        return Some(ConfigOption { id, current, values });
    }
    None
}

/// The `models` answer of `list_models` for an ACP chat (11.2), from the
/// newest `configOptions`: the models are the values of the option of the
/// category `model` (`id` = value, `name` = name, `is_default` false), at
/// most `MODEL_LIST_MAX` and `MODEL_LIST_BYTES` of encoded `ModelChoice`
/// (then `cut`); `efforts` the values of the option of the category
/// `thought_level`, or none.
pub fn config_models(options: &Value) -> pb::ModelList {
    let mut list = pb::ModelList::default();
    if let Some(model) = config_option(options, "model") {
        let mut used = 0usize;
        for (id, name) in &model.values {
            if list.models.len() >= MODEL_LIST_MAX {
                break;
            }
            let choice = pb::ModelChoice {
                id: id.clone(),
                name: name.clone(),
                is_default: false,
                note: String::new(),
            };
            let bytes = prost::Message::encoded_len(&choice);
            if used + bytes > MODEL_LIST_BYTES {
                break;
            }
            used += bytes;
            list.models.push(choice);
        }
        list.cut = list.models.len() < model.values.len();
    }
    if let Some(effort) = config_option(options, "thought_level") {
        list.efforts = effort.values.into_iter().map(|(value, _)| value).collect();
    }
    list
}

/// True when the bytes of one of `opencode.json`, `opencode.jsonc`,
/// `.opencode/opencode.json`, `.opencode/opencode.jsonc` are plain (5.10
/// rule 2): at most `PROJECT_CONFIG_FILE_MAX_BYTES` bytes, read by
/// `serde_json` as one JSON object (so a comment, a trailing comma, a BOM
/// are not plain), whose keys are only `$schema`, `model` and
/// `small_model`, each with a text value that holds no `{`. An empty
/// object is plain. A `{` in one of the three texts is not plain: OpenCode
/// puts the value of a variable or the bytes of a file in place of
/// `{env:…}` and `{file:…}`, so a file of the workspace could bring a
/// secret of the owner into the name of a model. And the bytes hold no `{`
/// but the one that opens the object: OpenCode replaces those words in the
/// raw text before it parses, so a repeated key (`serde_json` keeps the
/// last) could hide one from the check of the values. The walk of
/// `.opencode/` (only this file and a regular `.gitignore`) is the lead's
/// (card E60).
pub fn opencode_config_plain(bytes: &[u8]) -> bool {
    if bytes.len() as u64 > PROJECT_CONFIG_FILE_MAX_BYTES || bytes.iter().filter(|byte| **byte == b'{').count() > 1 {
        return false;
    }
    let Ok(value) = serde_json::from_slice::<Value>(bytes) else {
        return false;
    };
    let Some(object) = value.as_object() else {
        return false;
    };
    object.iter().all(|(key, value)| {
        matches!(key.as_str(), "$schema" | "model" | "small_model") && value.as_str().is_some_and(|text| !text.contains('{'))
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn e55_opencode_config_lists_a_built_in_agent_once() {
        let agents = vec!["build".to_string()];
        let value = opencode_config(&OpencodeConfig {
            servers: &[],
            agents: &agents,
            instruction_file: "/i.md",
        });
        let parsed: Value = serde_json::from_str(&value).expect("JSON");
        let listed = parsed["agent"].as_object().expect("agent");
        assert_eq!(listed.len(), BUILT_IN_AGENTS.len());
        assert_eq!(listed["build"], json!({"permission": {"bash": "ask", "edit": "ask"}}));
    }

    #[test]
    fn e55_a_server_name_with_a_quote_and_a_dot_is_a_json_key() {
        let servers = vec!["a\"b.c".to_string()];
        let value = opencode_config(&OpencodeConfig {
            servers: &servers,
            agents: &[],
            instruction_file: "/i.md",
        });
        let parsed: Value = serde_json::from_str(&value).expect("JSON");
        assert_eq!(parsed["mcp"]["a\"b.c"], json!({"enabled": false}));
    }

    #[test]
    fn e55_pattern_matches_stars_and_questions() {
        assert!(pattern_matches("*", ""));
        assert!(pattern_matches("*", "anything"));
        assert!(pattern_matches("b?sh", "bash"));
        assert!(pattern_matches("ba*h*", "bash"));
        assert!(!pattern_matches("b?sh", "bsh"));
        assert!(!pattern_matches("ba*h*", "bas"));
    }

    #[test]
    fn e55_parse_config_names_reads_one_object_only() {
        let padded = b"  \n\t{\"agent\":{\"a\":{}}}\r\n";
        let names = parse_config_names(padded).expect("one object");
        assert_eq!(names.agents, ["a"]);
        assert_eq!(parse_config_names(b"{\"a\":1} {\"b\":2}"), None);
    }

    #[test]
    fn e55_opencode_config_plain_rejects_a_non_text_and_a_bom() {
        assert!(!opencode_config_plain(br#"{"model":5}"#));
        assert!(opencode_config_plain(b"{}"));
        assert!(!opencode_config_plain(b"\xEF\xBB\xBF{}"));
    }

    #[test]
    fn e55_a_repeated_key_cannot_hide_a_brace_from_the_check() {
        // `serde_json` sees "b" and "}", OpenCode replaces both words first.
        assert!(!opencode_config_plain(
            br#"{"small_model":"x/{env:SECRET}{file:a","small_model":"b","$schema":"}"}"#
        ));
        assert!(!opencode_config_plain(br#"{"model":"{env:SECRET}","model":"x/y"}"#));
        assert!(opencode_config_plain(
            br#"{"model":"x/y","small_model":"x/z","$schema":"https://opencode.ai/config.json"}"#
        ));
    }

    #[test]
    fn e55_opencode_config_plain_rejects_a_brace_in_a_text() {
        assert!(!opencode_config_plain(br#"{"model":"{env:HOME}"}"#));
        assert!(!opencode_config_plain(br#"{"small_model":"{file:./a}"}"#));
        assert!(!opencode_config_plain(br#"{"$schema":"x{"}"#));
        assert!(opencode_config_plain(br#"{"model":"anthropic/claude-sonnet-5.5"}"#));
    }
}
