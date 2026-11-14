//! Card E403. The tools of a chat, as pure functions (CONTRACTS-4.md
//! sections 5.1, 5.2, 10 and 13.2 rule 3): the hub names of the tools of an
//! outside server, the keys of the tool profile, the list of the tools panel
//! (`chat_tools`) and the hub tools of a chat (`offered_hub_tools`).
//!
//! Pure: no clock, no file, no log. `ChatToolsInput` holds everything; the
//! engine fills it from `ToolMemory` (card E420).

use std::collections::{HashMap, HashSet};

use pitwall_core::not_built;
use pitwall_protocol::pb;
use pitwall_store::McpToolRow;

/// Which list of built-in tools a chat has (CONTRACTS-4.md section 1).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Family {
    Claude,
    Codex,
    OpenCode,
}

impl Family {
    /// `claude` → Claude; `codex` → Codex; `acp` with the flavor `opencode` → OpenCode; else None.
    pub fn of(kind: &str, flavor: &str) -> Option<Family> {
        let _ = (kind, flavor);
        not_built("E403")
    }

    /// "claude", "codex", "opencode".
    pub fn name(self) -> &'static str {
        not_built("E403")
    }

    /// The fixed lists of 10.3 (Codex, OpenCode). Empty for Claude.
    pub fn builtins(self) -> &'static [&'static str] {
        not_built("E403")
    }
}

/// The hub name of one tool of a server (5.1 steps 1 to 4): the tool name
/// cleaned (each character that is not `A-Z`, `a-z`, `0-9`, `_` or `-`
/// becomes `_`), joined as `<server>__<cleaned>`, and cut above
/// `HUB_NAME_MAX` to its first 41 characters, `_`, and the first 8 hex
/// characters (lower case) of the SHA-256 of the tool name as the server gave
/// it. A name that is in `taken` gets the cut form even when it is short.
/// `None`: an empty name, or a cut form that is still taken.
pub fn hub_name(server: &str, tool: &str, taken: &HashSet<String>) -> Option<String> {
    let _ = (server, tool, taken);
    not_built("E403")
}

/// The hub names of the whole list of a server, in its order (5.1 rule 4).
/// `before` maps a tool name (as the server gave it) to its old hub name:
/// each such tool keeps its old name first, then the other tools take theirs
/// in the order of the list with `hub_name`.
pub fn assign_hub_names(server: &str, tools: &[String], before: &HashMap<String, String>) -> Vec<Option<String>> {
    let _ = (server, tools, before);
    not_built("E403")
}

/// 10.1; None for a key that does not parse (above `TOOL_KEY_MAX_BYTES`, an
/// unknown family, a `builtin:` name with a character other than `A-Z`,
/// `a-z`, `0-9`, `_` and `-`, an empty name).
pub fn parse_key(key: &str) -> Option<ToolKey> {
    let _ = key;
    not_built("E403")
}

/// 13.2 rule 3: empty, or 1 to SUBAGENT_MODEL_MAX_BYTES, no space, no control character, not starting with '-'.
pub fn is_model_name(model: &str) -> bool {
    let _ = model;
    not_built("E403")
}

/// A key of the tool profile (10.1).
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ToolKey {
    /// `builtin:<family>:<name>`.
    Builtin { family: Family, name: String },
    /// `hub:<hub name>`.
    Hub(String),
    /// `server:<server name>`.
    Server(String),
}

/// One outside server as `chat_tools` sees it.
#[derive(Debug, Clone, PartialEq)]
pub struct ServerFacts {
    pub name: String,
    pub state: pb::McpServerState,
    /// Its `mcp_tool` rows, in the order of its list.
    pub tools: Vec<McpToolRow>,
}

/// Everything that `chat_tools` and `offered_hub_tools` read (10.4).
#[derive(Debug, Clone, PartialEq, Default)]
pub struct ChatToolsInput {
    pub chat_id: String,
    pub family: Option<Family>,
    /// 10.3: the built-in list; None when the agent never reported (Claude) or has no family.
    pub builtins: Option<Vec<String>>,
    /// key → state of the organization rows
    pub organization: HashMap<String, pb::ToolState>,
    /// key → state of the workspace rows
    pub workspace: HashMap<String, pb::ToolState>,
    /// by name
    pub servers: Vec<ServerFacts>,
    /// name, connected; by name with no case
    pub devices: Vec<(String, bool)>,
    /// the registry: id, name
    pub agents: Vec<(String, String)>,
    pub nested: bool,
    /// 5.2: false for a family other than `claude` until E417.
    pub outside: bool,
}

/// What a hub tool is.
#[derive(Debug, Clone, PartialEq)]
pub enum HubToolKind {
    WorkspaceInfo,
    RunAgent,
    DeviceRun,
    /// A tool of an outside server: its server name, and the tool name as the server gave it.
    Outside {
        server: String,
        tool: String,
    },
}

/// One hub tool of a chat (5.3).
#[derive(Debug, Clone, PartialEq)]
pub struct HubTool {
    pub hub_name: String,
    /// For an outside tool: `[<server name>] ` and the description of the
    /// server, cut at `HUB_DESCRIPTION_MAX_BYTES` at a character border.
    pub description: String,
    pub input_schema: serde_json::Value,
    pub kind: HubToolKind,
    pub offered: bool,
    /// Why it is not offered (a text of section 18). Empty when offered.
    pub why: String,
    /// True for an outside tool or `run_agent` in state `ON`: the engine asks first (section 9).
    pub asks: bool,
}

/// The list of the tools panel of a chat (10.4): the rows in the order of
/// rule 1, each with its key, name, origin, server, description, state,
/// scope, `locked`, `asks`, `offered`, `why` and `next_prompt`; rows from the
/// end left out (and `cut` true) when the encoded list would pass
/// `CHAT_TOOLS_MAX_BYTES`; `builtin_known` false when `builtins` is None.
/// The tools of a server that is not `READY` have `offered` false with "The
/// server is not connected." (or "The server is off."), for the look only:
/// the hub still offers them (10.4 rule 3). A tool left out of the hub (no
/// hub name, 5.1 rule 4) has an empty `key`, `locked` true, `offered` false
/// and its `why`.
pub fn chat_tools(input: &ChatToolsInput) -> pb::ChatTools {
    let _ = input;
    not_built("E403")
}

/// Every hub tool of the chat in the order of 5.2, `offered` false ones included (a call of
/// one is refused with its `why`); a tool whose state is OFF is in the list with `offered` false
/// and `why` "This tool is off in Pitwall.". `HUB_TOOLS_MAX` counts the offered ones.
/// The connection of a server does not count (10.4 rule 3): a tool of a server that is
/// `CONNECTING`, `NEEDS_LOGIN` or `FAILED` is offered, and its call gets the text of 6.5
/// rule 2; only a server that is `OFF` (not enabled) is not offered ("The server is off.").
/// So the hub names of the digest (10.6) change only with what the owner changed or a new
/// tool list.
pub fn offered_hub_tools(input: &ChatToolsInput) -> Vec<HubTool> {
    let _ = input;
    not_built("E403")
}
