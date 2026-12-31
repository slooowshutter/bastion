//! Card E403. The tools of a chat, as pure functions (CONTRACTS-4.md
//! sections 5.1, 5.2, 10 and 13.2 rule 3): the hub names of the tools of an
//! outside server, the keys of the tool profile, the list of the tools panel
//! (`chat_tools`) and the hub tools of a chat (`offered_hub_tools`).
//!
//! Pure: no clock, no file, no log. `ChatToolsInput` holds everything; the
//! engine fills it from `ToolMemory` (card E420).

use std::collections::{BTreeSet, HashMap, HashSet};
use std::fmt::Write as _;

use bastion_core::limits::{
    CHAT_TOOLS_MAX_BYTES, DEVICE_RUN_DEFAULT_TIMEOUT, DEVICE_RUN_MAX_TIMEOUT, HUB_DESCRIPTION_MAX_BYTES, HUB_NAME_MAX, HUB_TOOLS_MAX,
    MCP_TOOL_SCHEMA_MAX_BYTES, SUBAGENT_MODEL_MAX_BYTES, TOOL_DESCRIPTION_SHOW_BYTES, TOOL_KEY_MAX_BYTES,
};
use bastion_core::text;
use bastion_protocol::pb;
use bastion_store::McpToolRow;
use prost::Message;
use serde_json::{Value, json};
use sha2::{Digest, Sha256};

use crate::decode::AgentKind;
use crate::hub::{MCP_TOOL_PREFIX, OPENCODE_TOOL_PREFIX};

/// The count of hex characters of the hash in a cut hub name (5.1 step 3).
const HASH_HEX: usize = 8;

/// One built-in tool of a family (10.3, 10.5): its name, its kind in the
/// events, and the `-c` flags (key and TOML value) that turn it off, in the
/// order of 10.5. Only Codex has such flags: Claude and OpenCode turn a
/// tool off by its name.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct BuiltinTool {
    pub name: &'static str,
    pub kind: pb::ToolKind,
    pub off: &'static [(&'static str, &'static str)],
}

/// A tool with no flag of its own.
const fn tool(name: &'static str, kind: pb::ToolKind) -> BuiltinTool {
    BuiltinTool { name, kind, off: &[] }
}

/// The tools of Claude whose kind the decoder knows by name; a name that
/// starts with `mcp__` is `MCP`, any other `OTHER`. Not its list of 10.3:
/// Claude reports that itself.
const CLAUDE_TOOLS: &[BuiltinTool] = &[
    tool("Read", pb::ToolKind::Read),
    tool("NotebookRead", pb::ToolKind::Read),
    tool("Write", pb::ToolKind::Edit),
    tool("Edit", pb::ToolKind::Edit),
    tool("MultiEdit", pb::ToolKind::Edit),
    tool("NotebookEdit", pb::ToolKind::Edit),
    tool("Glob", pb::ToolKind::Search),
    tool("Grep", pb::ToolKind::Search),
    tool("ToolSearch", pb::ToolKind::Search),
    tool("Bash", pb::ToolKind::Execute),
    tool("BashOutput", pb::ToolKind::Execute),
    tool("KillShell", pb::ToolKind::Execute),
    tool("WebFetch", pb::ToolKind::Fetch),
    tool("WebSearch", pb::ToolKind::Fetch),
    tool("Task", pb::ToolKind::Agent),
    tool("Agent", pb::ToolKind::Agent),
    tool("AskUserQuestion", pb::ToolKind::Question),
    tool("ExitPlanMode", pb::ToolKind::PlanExit),
];

/// A `-c` value that turns a feature off.
const OFF: &str = "false";

/// 10.3, the fixed list of Codex, with the flags of 10.5. The decoder
/// names a command `shell` and a file change `apply_patch`.
const CODEX_TOOLS: [BuiltinTool; 9] = [
    BuiltinTool {
        name: "shell",
        kind: pb::ToolKind::Execute,
        // `unified_exec` gives the model a second command tool, `exec_command`.
        off: &[("features.shell_tool", OFF), ("features.unified_exec", OFF)],
    },
    // No flag turns it off, and it is locked (10.2 rule 4).
    tool("apply_patch", pb::ToolKind::Edit),
    BuiltinTool {
        name: "web_search",
        kind: pb::ToolKind::Fetch,
        off: &[("web_search", "\"disabled\"")],
    },
    BuiltinTool {
        name: "view_image",
        kind: pb::ToolKind::Read,
        off: &[("features.view_image", OFF)],
    },
    BuiltinTool {
        name: "image_generation",
        kind: pb::ToolKind::Other,
        off: &[("features.image_generation", OFF)],
    },
    BuiltinTool {
        name: "browser_use",
        kind: pb::ToolKind::Other,
        off: &[
            ("features.browser_use", OFF),
            ("features.browser_use_external", OFF),
            ("features.browser_use_full_cdp_access", OFF),
            ("features.in_app_browser", OFF),
        ],
    },
    BuiltinTool {
        name: "computer_use",
        kind: pb::ToolKind::Other,
        off: &[("features.computer_use", OFF)],
    },
    BuiltinTool {
        name: "sleep_tool",
        kind: pb::ToolKind::Other,
        off: &[("features.sleep_tool", OFF)],
    },
    BuiltinTool {
        name: "tool_suggest",
        kind: pb::ToolKind::Other,
        off: &[("features.tool_suggest", OFF)],
    },
];

/// The tool of a Codex command (`commandExecution`).
pub const CODEX_SHELL: &BuiltinTool = &CODEX_TOOLS[0];
/// The tool of a Codex file change (`fileChange`).
pub const CODEX_APPLY_PATCH: &BuiltinTool = &CODEX_TOOLS[1];

/// The names of `CODEX_TOOLS`, in their order.
const CODEX_BUILTINS: [&str; 9] = names(CODEX_TOOLS);

/// The names of a list of tools.
const fn names<const N: usize>(tools: [BuiltinTool; N]) -> [&'static str; N] {
    let mut names = [""; N];
    let mut place = 0;
    while place < N {
        names[place] = tools[place].name;
        place += 1;
    }
    names
}

/// 10.3, the fixed list of OpenCode.
const OPENCODE_BUILTINS: &[&str] = &[
    "bash",
    "read",
    "edit",
    "glob",
    "grep",
    "webfetch",
    "task",
    "todowrite",
    "websearch",
    "lsp",
    "skill",
];

/// The description of the engine tool `workspace_info` in `tools/list`.
const WORKSPACE_INFO_DESCRIPTION: &str =
    "Where this chat works: the project, the branch and its base, the port block, the shared folders and the host.";

// Section 18, the fixed `why` texts of a row and of a hub tool.
const WHY_NOT_CONNECTED: &str = "The server is not connected.";
const WHY_SERVER_OFF: &str = "The server is off.";
const WHY_CLASH: &str = "Its name clashes with another tool of this server.";
const WHY_NO_NAME: &str = "It has no name.";
const WHY_SCHEMA_LARGE: &str = "Its input schema is too large.";
const WHY_SCHEMA_INVALID: &str = "Its input schema is not valid.";
const WHY_TOO_MANY: &str = "Too many tools: turn some off.";
const WHY_NESTED: &str = "A nested chat cannot start another agent.";
const WHY_NOT_YET: &str = "Bastion does not give this tool to this agent yet.";
const WHY_TOOL_OFF: &str = "This tool is off in Bastion.";

/// Which list of built-in tools a chat has (CONTRACTS-4.md section 1).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Family {
    Claude,
    Codex,
    OpenCode,
}

/// Every family.
const FAMILIES: [Family; 3] = [Family::Claude, Family::Codex, Family::OpenCode];

impl Family {
    /// `claude` → Claude; `codex` → Codex; `acp` with the flavor `opencode` → OpenCode; else None.
    /// The row of the kind in `decode::AGENTS` says it.
    pub fn of(kind: &str, flavor: &str) -> Option<Family> {
        AgentKind::from_name(kind)?.family(flavor)
    }

    /// "claude", "codex", "opencode".
    pub fn name(self) -> &'static str {
        match self {
            Family::Claude => "claude",
            Family::Codex => "codex",
            Family::OpenCode => "opencode",
        }
    }

    /// The family of a name of `name`. `None` for any other text.
    pub fn from_name(name: &str) -> Option<Family> {
        FAMILIES.into_iter().find(|family| family.name() == name)
    }

    /// The names of the agent's own sub-agents: a sub-agent of the owner
    /// may not take one (CONTRACTS-4.md 12.1). Empty for Codex.
    pub fn builtin_agents(self) -> &'static [&'static str] {
        match self {
            Family::Claude => &["claude", "explore", "general-purpose", "plan", "statusline-setup", "web-fetch"],
            Family::Codex => &[],
            Family::OpenCode => &crate::acp::wire::BUILT_IN_AGENTS,
        }
    }

    /// The fixed lists of 10.3 (Codex, OpenCode). Empty for Claude.
    pub fn builtins(self) -> &'static [&'static str] {
        match self {
            Family::Claude => &[],
            Family::Codex => &CODEX_BUILTINS,
            Family::OpenCode => OPENCODE_BUILTINS,
        }
    }

    /// The tools of the family whose kind (and for Codex, flags) the engine
    /// knows by name. None for OpenCode: an ACP frame gives the kind of
    /// each call, and OpenCode turns a tool off by its name.
    pub fn tools(self) -> &'static [BuiltinTool] {
        match self {
            Family::Claude => CLAUDE_TOOLS,
            Family::Codex => &CODEX_TOOLS,
            Family::OpenCode => &[],
        }
    }

    /// The tool of this name in `tools`.
    pub fn tool(self, name: &str) -> Option<&'static BuiltinTool> {
        self.tools().iter().find(|tool| tool.name == name)
    }

    /// What the agent calls a hub tool: `mcp__bastion__<hub>` for Claude and
    /// Codex, `bastion_<hub>` for OpenCode (10.4 rule 2).
    pub fn hub_tool_name(self, hub: &str) -> String {
        match self {
            Family::OpenCode => format!("{OPENCODE_TOOL_PREFIX}{hub}"),
            Family::Claude | Family::Codex => format!("{MCP_TOOL_PREFIX}{hub}"),
        }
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
    let cleaned: String = tool
        .chars()
        .map(|c| {
            if c.is_ascii_alphanumeric() || c == '_' || c == '-' {
                c
            } else {
                '_'
            }
        })
        .collect();
    if cleaned.is_empty() {
        return None;
    }
    let joined = format!("{server}__{cleaned}");
    // The server name and the cleaned tool are ASCII, so characters are bytes here.
    let candidate = if joined.chars().count() > HUB_NAME_MAX || taken.contains(&joined) {
        let head: String = joined.chars().take(HUB_NAME_MAX - 1 - HASH_HEX).collect();
        format!("{head}_{}", hash8(tool))
    } else {
        joined
    };
    if taken.contains(&candidate) { None } else { Some(candidate) }
}

/// The hub names of the whole list of a server, in its order (5.1 rule 4).
/// `before` maps a tool name (as the server gave it) to its old hub name:
/// each such tool keeps its old name first, then the other tools take theirs
/// in the order of the list with `hub_name`.
pub fn assign_hub_names(server: &str, tools: &[String], before: &HashMap<String, String>) -> Vec<Option<String>> {
    let mut taken: HashSet<String> = HashSet::new();
    let mut names: Vec<Option<String>> = vec![None; tools.len()];

    // Rule 4: a tool that had a row keeps its old hub name first.
    for (place, tool) in tools.iter().enumerate() {
        if let Some(old) = before.get(tool) {
            names[place] = Some(old.clone());
            taken.insert(old.clone());
        }
    }
    // Then the others, in the order of the list.
    for (place, tool) in tools.iter().enumerate() {
        if before.contains_key(tool) {
            continue;
        }
        let name = hub_name(server, tool, &taken);
        if let Some(name) = &name {
            taken.insert(name.clone());
        }
        names[place] = name;
    }
    names
}

/// 10.1; None for a key that does not parse (above `TOOL_KEY_MAX_BYTES`, an
/// unknown family, a `builtin:` name with a character other than `A-Z`,
/// `a-z`, `0-9`, `_` and `-`, an empty name).
pub fn parse_key(key: &str) -> Option<ToolKey> {
    if key.len() > TOOL_KEY_MAX_BYTES {
        return None;
    }
    if let Some(rest) = key.strip_prefix("builtin:") {
        let (family, name) = rest.split_once(':')?;
        let family = Family::from_name(family)?;
        if !valid_name(name) {
            return None;
        }
        return Some(ToolKey::Builtin {
            family,
            name: name.to_string(),
        });
    }
    if let Some(name) = key.strip_prefix("hub:") {
        return (!name.is_empty()).then(|| ToolKey::Hub(name.to_string()));
    }
    if let Some(name) = key.strip_prefix("server:") {
        return (!name.is_empty()).then(|| ToolKey::Server(name.to_string()));
    }
    None
}

/// 13.2 rule 3: empty, or 1 to SUBAGENT_MODEL_MAX_BYTES, no space, no control character, not starting with '-'.
pub fn is_model_name(model: &str) -> bool {
    if model.is_empty() {
        return true;
    }
    if model.len() > SUBAGENT_MODEL_MAX_BYTES || model.starts_with('-') {
        return false;
    }
    model.chars().all(|c| c != ' ' && !c.is_control())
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
    /// 5.2: false for a family other than `claude` until E417; true for every chat since.
    pub outside: bool,
}

/// A tool of Chief (CONTRACTS-30.md sections 5, 7 and 8), and the tool of a
/// reviewer of a plan (8.6). The engine offers them only to a thread of
/// Chief, and `ReviewVerdict` only to the chat of a review step that runs.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum ChiefTool {
    // 5.1, reading.
    Overview,
    ReadWorkspace,
    ReadChat,
    ReadDiff,
    // 5.2, acting.
    Send,
    StartWorkspace,
    StartChat,
    StopChat,
    OpenPullRequest,
    PushBranch,
    MergePullRequest,
    ArchiveWorkspace,
    SaveIdea,
    // 5.3, a question of an agent.
    AnswerQuestion,
    // Section 7, items on "Needs you".
    AskOwner,
    ReportResult,
    // 8.1, plans.
    ProposePlan,
    ChangePlan,
    ReadPlan,
    StartPlan,
    StopPlan,
    // 8.6, the verdict of a reviewer.
    ReviewVerdict,
}

impl ChiefTool {
    /// Every tool, in the order of the contract.
    pub const ALL: [ChiefTool; 22] = [
        ChiefTool::Overview,
        ChiefTool::ReadWorkspace,
        ChiefTool::ReadChat,
        ChiefTool::ReadDiff,
        ChiefTool::Send,
        ChiefTool::StartWorkspace,
        ChiefTool::StartChat,
        ChiefTool::StopChat,
        ChiefTool::OpenPullRequest,
        ChiefTool::PushBranch,
        ChiefTool::MergePullRequest,
        ChiefTool::ArchiveWorkspace,
        ChiefTool::SaveIdea,
        ChiefTool::AnswerQuestion,
        ChiefTool::AskOwner,
        ChiefTool::ReportResult,
        ChiefTool::ProposePlan,
        ChiefTool::ChangePlan,
        ChiefTool::ReadPlan,
        ChiefTool::StartPlan,
        ChiefTool::StopPlan,
        ChiefTool::ReviewVerdict,
    ];

    /// Its hub name: an agent calls `mcp__bastion__<name>`.
    pub const fn name(self) -> &'static str {
        match self {
            ChiefTool::Overview => "overview",
            ChiefTool::ReadWorkspace => "read_workspace",
            ChiefTool::ReadChat => "read_chat",
            ChiefTool::ReadDiff => "read_diff",
            ChiefTool::Send => "send",
            ChiefTool::StartWorkspace => "start_workspace",
            ChiefTool::StartChat => "start_chat",
            ChiefTool::StopChat => "stop_chat",
            ChiefTool::OpenPullRequest => "open_pull_request",
            ChiefTool::PushBranch => "push_branch",
            ChiefTool::MergePullRequest => "merge_pull_request",
            ChiefTool::ArchiveWorkspace => "archive_workspace",
            ChiefTool::SaveIdea => "save_idea",
            ChiefTool::AnswerQuestion => "answer_question",
            ChiefTool::AskOwner => "ask_owner",
            ChiefTool::ReportResult => "report_result",
            ChiefTool::ProposePlan => "propose_plan",
            ChiefTool::ChangePlan => "change_plan",
            ChiefTool::ReadPlan => "read_plan",
            ChiefTool::StartPlan => "start_plan",
            ChiefTool::StopPlan => "stop_plan",
            ChiefTool::ReviewVerdict => "review_verdict",
        }
    }
}

/// What a hub tool is.
#[derive(Debug, Clone, PartialEq)]
pub enum HubToolKind {
    WorkspaceInfo,
    RunAgent,
    DeviceRun,
    /// Part 10 (CONTRACTS-10.md section 3): `hub::send_feedback_tool`.
    SendFeedback,
    /// Part 26 (CONTRACTS-26.md section 6): `hub::phone_tool`.
    Phone,
    /// A tool of an outside server: its server name, and the tool name as the server gave it.
    Outside {
        server: String,
        tool: String,
    },
    /// Part 30 (CONTRACTS-30.md section 5): a tool of Chief, or the verdict
    /// of a reviewer. Never in `offered_hub_tools`: the engine adds them for
    /// a thread and for a reviewer (`Engine::chief_tools`).
    Chief(ChiefTool),
    /// Offered only to an assigned worker while its own turn runs.
    WorkerReport,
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
    /// It only reads, so `tools/list` gives it `"annotations":{"readOnlyHint":true}` (5.2):
    /// `workspace_info`, and an outside tool whose own server said `readOnlyHint` true
    /// (`mcp_tool.read_only`). False for `run_agent`, `device_run` and every other outside
    /// tool: Codex runs a tool with that hint with no question of its own (CONTRACTS-5.md
    /// section 23, finding 33).
    pub read_only: bool,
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
    let mut rows: Vec<pb::ToolEntry> = Vec::new();

    // Rule 1, part 1: the built-in tools, then the agent MCP tools by server, then name.
    if let Some(family) = input.family {
        let empty: [String; 0] = [];
        let list: &[String] = input.builtins.as_deref().unwrap_or(&empty);
        let mut plain: Vec<String> = Vec::new();
        let mut mcp: Vec<(String, String)> = Vec::new();
        for name in list {
            if name.starts_with(MCP_TOOL_PREFIX) || !valid_name(name) {
                continue;
            }
            if name.starts_with("mcp__") {
                mcp.push((mcp_server_of(name), name.clone()));
            } else {
                plain.push(name.clone());
            }
        }

        // 10.3: for Claude only, the names of OFF rows that are not in the list
        // are added at the end (the lists of Codex and OpenCode are fixed).
        let known: HashSet<&str> = list.iter().map(String::as_str).collect();
        let mut extra_plain: BTreeSet<String> = BTreeSet::new();
        let mut extra_mcp: BTreeSet<(String, String)> = BTreeSet::new();
        let off_rows = input.organization.iter().chain(input.workspace.iter());
        for (key, state) in off_rows.filter(|_| family == Family::Claude) {
            if *state != pb::ToolState::Off {
                continue;
            }
            let Some(ToolKey::Builtin { family: key_family, name }) = parse_key(key) else {
                continue;
            };
            if key_family != family || known.contains(name.as_str()) || name.starts_with(MCP_TOOL_PREFIX) {
                continue;
            }
            if name.starts_with("mcp__") {
                extra_mcp.insert((mcp_server_of(&name), name));
            } else {
                extra_plain.insert(name);
            }
        }

        for name in plain.iter().chain(extra_plain.iter()) {
            rows.push(builtin_row(input, family, name, pb::ToolOrigin::BuiltIn, ""));
        }
        let mut all_mcp: Vec<(String, String)> = mcp.into_iter().chain(extra_mcp).collect();
        all_mcp.sort();
        for (server, name) in all_mcp {
            rows.push(builtin_row(input, family, &name, pb::ToolOrigin::AgentMcp, &server));
        }
    }

    // Rule 1, part 2: the engine tools, then the outside tools. `offered` and
    // `why` come from the hub tools, so the two lists count the same budget
    // (10.4 rule 3); the panel lays the connection of a server over them.
    let hub = HubVerdicts::of(input);

    let (offered, why) = hub.verdict("workspace_info");
    rows.push(engine_entry(
        input,
        input.family,
        "workspace_info",
        WORKSPACE_INFO_DESCRIPTION,
        true,
        false,
        offered,
        why,
    ));

    let (state, _) = state_of(input, "hub:run_agent");
    let (offered, why) = hub.verdict("run_agent");
    rows.push(engine_entry(
        input,
        input.family,
        "run_agent",
        &run_agent_description(&input.agents),
        false,
        state == pb::ToolState::On,
        offered,
        why,
    ));

    if !input.devices.is_empty() {
        let (offered, why) = hub.verdict("device_run");
        rows.push(engine_entry(
            input,
            input.family,
            "device_run",
            &device_run_description(&input.devices),
            false,
            false,
            offered,
            why,
        ));
    }

    let mut servers: Vec<&ServerFacts> = input.servers.iter().collect();
    servers.sort_by(|a, b| a.name.cmp(&b.name));
    for server in servers {
        let server_key = format!("server:{}", server.name);
        if input.organization.contains_key(&server_key) || input.workspace.contains_key(&server_key) {
            rows.push(server_entry(input, server));
        }
        for tool_row in &server.tools {
            rows.push(outside_entry(input, server, tool_row, &hub));
        }
    }

    let mut list = pb::ChatTools {
        chat_id: input.chat_id.clone(),
        tools: rows,
        builtin_known: input.builtins.is_some(),
        cut: false,
    };
    while list.encoded_len() > CHAT_TOOLS_MAX_BYTES && !list.tools.is_empty() {
        list.tools.pop();
        list.cut = true;
    }
    list
}

/// Every hub tool of the chat in the order of 5.2, `offered` false ones included (a call of
/// one is refused with its `why`); a tool whose state is OFF is in the list with `offered` false
/// and `why` "This tool is off in Bastion.". `HUB_TOOLS_MAX` counts the offered ones.
/// The connection of a server does not count (10.4 rule 3): a tool of a server that is
/// `CONNECTING`, `NEEDS_LOGIN` or `FAILED` is offered, and its call gets the text of 6.5
/// rule 2; only a server that is `OFF` (not enabled) is not offered ("The server is off.").
/// So the hub names of the digest (10.6) change only with what the owner changed or a new
/// tool list.
pub fn offered_hub_tools(input: &ChatToolsInput) -> Vec<HubTool> {
    let mut tools: Vec<HubTool> = Vec::new();
    let mut offered_count = 0usize;

    let (state, _) = state_of(input, "hub:workspace_info");
    let (offered, why) = if state == pb::ToolState::Off {
        (false, WHY_TOOL_OFF.to_string())
    } else {
        apply_budget(true, String::new(), &mut offered_count)
    };
    tools.push(HubTool {
        hub_name: "workspace_info".to_string(),
        description: WORKSPACE_INFO_DESCRIPTION.to_string(),
        input_schema: workspace_info_schema(),
        kind: HubToolKind::WorkspaceInfo,
        offered,
        why,
        asks: false,
        read_only: true,
    });

    let (state, _) = state_of(input, "hub:run_agent");
    let (mut offered, mut why) = if state == pb::ToolState::Off {
        (false, WHY_TOOL_OFF.to_string())
    } else {
        (true, String::new())
    };
    if offered && input.nested {
        offered = false;
        why = WHY_NESTED.to_string();
    }
    if offered && !input.outside {
        offered = false;
        why = WHY_NOT_YET.to_string();
    }
    let (offered, why) = apply_budget(offered, why, &mut offered_count);
    tools.push(HubTool {
        hub_name: "run_agent".to_string(),
        description: run_agent_description(&input.agents),
        input_schema: run_agent_schema(),
        kind: HubToolKind::RunAgent,
        offered,
        why,
        asks: state == pb::ToolState::On,
        read_only: false,
    });

    if !input.devices.is_empty() {
        let (state, _) = state_of(input, "hub:device_run");
        let (offered, why) = if state == pb::ToolState::Off {
            (false, WHY_TOOL_OFF.to_string())
        } else {
            apply_budget(true, String::new(), &mut offered_count)
        };
        tools.push(HubTool {
            hub_name: "device_run".to_string(),
            description: device_run_description(&input.devices),
            input_schema: device_run_schema(),
            kind: HubToolKind::DeviceRun,
            offered,
            why,
            asks: false,
            read_only: false,
        });
    }

    let mut servers: Vec<&ServerFacts> = input.servers.iter().collect();
    servers.sort_by(|a, b| a.name.cmp(&b.name));
    for server in servers {
        for tool_row in &server.tools {
            let Some(hub) = &tool_row.hub_name else {
                continue;
            };
            let (state, _) = outside_state(input, &server.name, hub);
            let (schema_ok, schema_large, value) = schema_parts(&tool_row.input_schema);
            // 5.2, 10.4 rule 3: the connection of a server does not count here.
            let (offered, why) = match server_reason_hub(server.state) {
                Some(reason) => (false, reason.to_string()),
                None if state == pb::ToolState::Off => (false, WHY_TOOL_OFF.to_string()),
                None if !input.outside => (false, WHY_NOT_YET.to_string()),
                None if schema_large => (false, WHY_SCHEMA_LARGE.to_string()),
                None if !schema_ok => (false, WHY_SCHEMA_INVALID.to_string()),
                None => (true, String::new()),
            };
            let (offered, why) = apply_budget(offered, why, &mut offered_count);
            let whole = format!("[{}] {}", server.name, tool_row.description);
            tools.push(HubTool {
                hub_name: hub.clone(),
                description: text::head(&whole, HUB_DESCRIPTION_MAX_BYTES).to_string(),
                input_schema: if schema_ok { value } else { Value::Null },
                kind: HubToolKind::Outside {
                    server: server.name.clone(),
                    tool: tool_row.tool.clone(),
                },
                offered,
                why,
                asks: state == pb::ToolState::On,
                read_only: tool_row.read_only,
            });
        }
    }
    tools
}

// ------------------------------------------------------------------ helpers

/// `offered` and `why` of each hub tool of the chat, by hub name, as
/// `offered_hub_tools` gives them.
struct HubVerdicts(HashMap<String, (bool, String)>);

impl HubVerdicts {
    fn of(input: &ChatToolsInput) -> HubVerdicts {
        let verdicts = offered_hub_tools(input)
            .into_iter()
            .map(|tool| (tool.hub_name, (tool.offered, tool.why)))
            .collect();
        HubVerdicts(verdicts)
    }

    /// The verdict of the panel: a tool turned off shows its state, not a `why`.
    fn verdict(&self, hub: &str) -> (bool, String) {
        match self.0.get(hub) {
            Some((_, why)) if why == WHY_TOOL_OFF => (false, String::new()),
            Some((offered, why)) => (*offered, why.clone()),
            None => (false, String::new()),
        }
    }
}

/// The first `HASH_HEX` hex characters (lower case) of the SHA-256 of `tool`.
fn hash8(tool: &str) -> String {
    let digest = Sha256::digest(tool.as_bytes());
    let mut out = String::with_capacity(HASH_HEX);
    for byte in digest.iter().take(HASH_HEX / 2) {
        let _ = write!(out, "{byte:02x}");
    }
    out
}

/// 10.1: a name of `A-Z`, `a-z`, `0-9`, `_` and `-`, 1 or more characters.
fn valid_name(name: &str) -> bool {
    !name.is_empty() && name.chars().all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '-')
}

/// The server of an agent MCP name `mcp__<server>__<tool>`.
fn mcp_server_of(name: &str) -> String {
    let rest = name.strip_prefix("mcp__").unwrap_or(name);
    match rest.split_once("__") {
        Some((server, _)) => server.to_string(),
        None => rest.to_string(),
    }
}

/// What the agent calls a hub tool (`Family::hub_tool_name`); a chat with
/// no family uses the name of Claude and Codex.
fn tool_name(family: Option<Family>, hub: &str) -> String {
    family.unwrap_or(Family::Claude).hub_tool_name(hub)
}

/// 10.2: the row of the workspace, else the row of the organization, else `ON`.
fn state_of(input: &ChatToolsInput, key: &str) -> (pb::ToolState, pb::ToolScope) {
    if let Some(state) = input.workspace.get(key) {
        return (*state, pb::ToolScope::Workspace);
    }
    if let Some(state) = input.organization.get(key) {
        return (*state, pb::ToolScope::Organization);
    }
    (pb::ToolState::On, pb::ToolScope::Default)
}

/// 10.2 rule 2: an outside tool, with the state of its server in front.
fn outside_state(input: &ChatToolsInput, server: &str, hub: &str) -> (pb::ToolState, pb::ToolScope) {
    let (server_state, server_scope) = state_of(input, &format!("server:{server}"));
    if server_state == pb::ToolState::Off {
        (pb::ToolState::Off, server_scope)
    } else {
        state_of(input, &format!("hub:{hub}"))
    }
}

/// `true` for a state that the agent gets.
fn is_on(state: pb::ToolState) -> bool {
    matches!(state, pb::ToolState::On | pb::ToolState::Always)
}

/// The text of a server that is not `READY`, or None (5.2, the panel).
fn server_reason(state: pb::McpServerState) -> Option<&'static str> {
    match state {
        pb::McpServerState::Ready => None,
        pb::McpServerState::Off => Some(WHY_SERVER_OFF),
        pb::McpServerState::Unspecified | pb::McpServerState::Connecting | pb::McpServerState::NeedsLogin | pb::McpServerState::Failed => {
            Some(WHY_NOT_CONNECTED)
        }
    }
}

/// The text of a server that is `OFF`, or None (5.2, the hub): the connection
/// of a server does not count, only `enabled` false.
fn server_reason_hub(state: pb::McpServerState) -> Option<&'static str> {
    match state {
        pb::McpServerState::Off => Some(WHY_SERVER_OFF),
        _ => None,
    }
}

/// The parsed input schema: (a JSON object, above the size limit, its value).
fn schema_parts(raw: &str) -> (bool, bool, Value) {
    let large = raw.len() > MCP_TOOL_SCHEMA_MAX_BYTES;
    match serde_json::from_str::<Value>(raw) {
        Ok(value) if value.is_object() => (true, large, value),
        _ => (false, large, Value::Null),
    }
}

/// 5.2: at most `HUB_TOOLS_MAX` offered hub tools. The ones over are not offered.
fn apply_budget(offered: bool, why: String, count: &mut usize) -> (bool, String) {
    if !offered {
        return (offered, why);
    }
    if *count >= HUB_TOOLS_MAX {
        return (false, WHY_TOO_MANY.to_string());
    }
    *count += 1;
    (offered, why)
}

/// 13.1: the description of `run_agent`, with the registry of the host.
fn run_agent_description(agents: &[(String, String)]) -> String {
    let list: Vec<String> = agents.iter().map(|(id, name)| format!("{id} ({name})")).collect();
    format!(
        "Run another coding agent of Bastion in this workspace on one task, and get its last answer. \
         It works in the same files. Agents: {}",
        list.join(", ")
    )
}

/// 14.3: the description of `device_run`, with the devices of the host.
fn device_run_description(devices: &[(String, bool)]) -> String {
    let list: Vec<String> = devices
        .iter()
        .map(|(name, connected)| format!("{name} ({})", if *connected { "connected" } else { "not connected" }))
        .collect();
    format!(
        "Run one shell command on another Mac of the owner. The owner approves it on that Mac. \
         Devices: {}",
        list.join(", ")
    )
}

/// 13.1: the input schema of `run_agent`.
fn run_agent_schema() -> Value {
    json!({
        "type": "object",
        "properties": {
            "agent": {"type": "string", "description": "The ID of an agent, for example \"opencode\"."},
            "model": {"type": "string", "description": "A model of that agent. Leave it out for its default."},
            "task": {"type": "string", "description": "What the agent must do."},
        },
        "required": ["agent", "task"],
    })
}

/// 14.3: the input schema of `device_run`.
fn device_run_schema() -> Value {
    json!({
        "type": "object",
        "properties": {
            "device": {"type": "string"},
            "command": {"type": "string", "description": "Run by the login shell of that Mac."},
            "cwd": {"type": "string", "description": "A folder of that Mac. Leave it out for the home folder."},
            "timeout": {
                "type": "integer",
                "minimum": 1,
                "maximum": DEVICE_RUN_MAX_TIMEOUT.as_secs(),
                "description": format!("Seconds. Default {}.", DEVICE_RUN_DEFAULT_TIMEOUT.as_secs()),
            },
        },
        "required": ["device", "command"],
    })
}

/// The input schema of `workspace_info`.
fn workspace_info_schema() -> Value {
    json!({"type": "object", "properties": {}})
}

/// One row of a built-in or an agent MCP tool.
fn builtin_row(input: &ChatToolsInput, family: Family, name: &str, origin: pb::ToolOrigin, server: &str) -> pb::ToolEntry {
    let key = format!("builtin:{}:{}", family.name(), name);
    let (state, scope) = state_of(input, &key);
    pb::ToolEntry {
        key: key.clone(),
        name: name.to_string(),
        origin: origin as i32,
        server: server.to_string(),
        description: String::new(),
        state: state as i32,
        scope: scope as i32,
        locked: family == Family::Codex && name == CODEX_APPLY_PATCH.name,
        asks: false,
        offered: true,
        why: String::new(),
        next_prompt: true,
    }
}

/// One row of an engine tool (`workspace_info`, `run_agent`, `device_run`).
#[allow(clippy::too_many_arguments)]
fn engine_entry(
    input: &ChatToolsInput,
    family: Option<Family>,
    hub: &str,
    description: &str,
    locked: bool,
    asks: bool,
    offered: bool,
    why: String,
) -> pb::ToolEntry {
    let key = format!("hub:{hub}");
    let (state, scope) = state_of(input, &key);
    pb::ToolEntry {
        key,
        name: tool_name(family, hub),
        origin: pb::ToolOrigin::Engine as i32,
        server: String::new(),
        description: text::head(description, TOOL_DESCRIPTION_SHOW_BYTES).to_string(),
        state: state as i32,
        scope: scope as i32,
        locked,
        asks,
        offered,
        why,
        next_prompt: is_on(state),
    }
}

/// One row of the `server:<name>` entry of an outside server.
fn server_entry(input: &ChatToolsInput, server: &ServerFacts) -> pb::ToolEntry {
    let key = format!("server:{}", server.name);
    let (state, scope) = state_of(input, &key);
    let (offered, why) = match server_reason(server.state) {
        Some(reason) => (false, reason.to_string()),
        None => (true, String::new()),
    };
    pb::ToolEntry {
        key,
        name: server.name.clone(),
        origin: pb::ToolOrigin::Outside as i32,
        server: server.name.clone(),
        description: String::new(),
        state: state as i32,
        scope: scope as i32,
        locked: false,
        asks: false,
        offered,
        why,
        next_prompt: is_on(state),
    }
}

/// One row of an outside tool (`mcp_tool`), in the panel.
fn outside_entry(input: &ChatToolsInput, server: &ServerFacts, tool_row: &McpToolRow, hub_verdicts: &HubVerdicts) -> pb::ToolEntry {
    let Some(hub) = &tool_row.hub_name else {
        // 5.1 rule 4: left out of the hub. No key, locked, with its why.
        return pb::ToolEntry {
            key: String::new(),
            name: tool_row.tool.clone(),
            origin: pb::ToolOrigin::Outside as i32,
            server: server.name.clone(),
            description: text::head(&tool_row.description, TOOL_DESCRIPTION_SHOW_BYTES).to_string(),
            state: pb::ToolState::On as i32,
            scope: pb::ToolScope::Default as i32,
            locked: true,
            asks: false,
            offered: false,
            why: if tool_row.tool.is_empty() { WHY_NO_NAME } else { WHY_CLASH }.to_string(),
            next_prompt: false,
        };
    };

    let key = format!("hub:{hub}");
    let (state, scope) = outside_state(input, &server.name, hub);
    // The only difference with the hub: the connection of the server (10.4 rule 3).
    let (offered, why) = match server_reason(server.state) {
        Some(reason) => (false, reason.to_string()),
        None => hub_verdicts.verdict(hub),
    };
    pb::ToolEntry {
        key,
        name: tool_name(input.family, hub),
        origin: pb::ToolOrigin::Outside as i32,
        server: server.name.clone(),
        description: text::head(&tool_row.description, TOOL_DESCRIPTION_SHOW_BYTES).to_string(),
        state: state as i32,
        scope: scope as i32,
        locked: false,
        asks: state == pb::ToolState::On,
        offered,
        why,
        next_prompt: is_on(state),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn row(tool: &str, hub: Option<&str>) -> McpToolRow {
        McpToolRow {
            server_id: "6f1c2d3e-0000-4000-8000-000000000001".into(),
            position: 0,
            tool: tool.into(),
            hub_name: hub.map(str::to_string),
            description: String::new(),
            input_schema: r#"{"type":"object"}"#.into(),
            read_only: false,
            listed_ms: 0,
        }
    }

    fn ready(name: &str, tools: Vec<McpToolRow>) -> ServerFacts {
        ServerFacts {
            name: name.into(),
            state: pb::McpServerState::Ready,
            tools,
        }
    }

    #[test]
    fn e403_hub_name_three_hundred_accented_is_cut() {
        let tool = "é".repeat(300);
        let joined = format!("notion__{}", "_".repeat(300));
        let head: String = joined.chars().take(HUB_NAME_MAX - 1 - HASH_HEX).collect();
        let expected = format!("{head}_{}", hash8(&tool));
        let name = hub_name("notion", &tool, &HashSet::new()).expect("a cut name");
        assert_eq!(name, expected);
        assert_eq!(name.len(), HUB_NAME_MAX);
        assert!(name.is_ascii());
    }

    #[test]
    fn e403_hub_name_exactly_fifty_is_not_cut() {
        let server = "a".repeat(24);
        let tool = "b".repeat(HUB_NAME_MAX - server.len() - "__".len());
        let joined = format!("{server}__{tool}");
        assert_eq!(joined.chars().count(), HUB_NAME_MAX);
        assert_eq!(hub_name(&server, &tool, &HashSet::new()), Some(joined));
    }

    #[test]
    fn e403_workspace_off_wins_over_organization_always() {
        let mut input = ChatToolsInput {
            chat_id: "chat-1".into(),
            family: Some(Family::Claude),
            builtins: Some(vec!["Bash".into()]),
            outside: true,
            ..ChatToolsInput::default()
        };
        input.servers = vec![ready("notion", vec![row("search", Some("notion__search"))])];
        input.organization.insert("hub:notion__search".into(), pb::ToolState::Always);
        input.workspace.insert("hub:notion__search".into(), pb::ToolState::Off);

        let list = chat_tools(&input);
        let entry = list.tools.iter().find(|row| row.key == "hub:notion__search").expect("the row");
        assert_eq!(entry.state(), pb::ToolState::Off);
        assert_eq!(entry.scope(), pb::ToolScope::Workspace);
    }

    #[test]
    fn e403_plain_acp_has_only_hub_rows() {
        let mut input = ChatToolsInput {
            chat_id: "chat-1".into(),
            family: None,
            builtins: None,
            outside: true,
            ..ChatToolsInput::default()
        };
        input.servers = vec![ready("notion", vec![row("search", Some("notion__search"))])];
        input.devices = vec![("Mac mini".into(), true)];

        let list = chat_tools(&input);
        assert!(!list.builtin_known);
        assert!(!list.tools.is_empty());
        assert!(list.tools.iter().all(|row| row.key.starts_with("hub:")));
        assert!(
            list.tools
                .iter()
                .all(|row| row.origin() != pb::ToolOrigin::BuiltIn && row.origin() != pb::ToolOrigin::AgentMcp)
        );
    }

    fn server_in(name: &str, state: pb::McpServerState, tools: &[String]) -> ServerFacts {
        let rows = tools.iter().map(|tool| row(tool, Some(&format!("{name}__{tool}")))).collect();
        ServerFacts {
            name: name.into(),
            state,
            tools: rows,
        }
    }

    /// F1E (finding 8A): a server that is not `READY` uses the budget in the
    /// hub, so it uses it in the panel too. The old panel showed the last
    /// three tools of `b` as offered, and the hub refused them.
    #[test]
    fn e403_panel_and_hub_count_one_budget() {
        let half = HUB_TOOLS_MAX / 2;
        let a: Vec<String> = (0..half).map(|n| format!("t{n:03}")).collect();
        let b: Vec<String> = (0..=half).map(|n| format!("t{n:03}")).collect();
        let mut input = ChatToolsInput {
            chat_id: "chat-1".into(),
            family: Some(Family::Claude),
            builtins: Some(Vec::new()),
            outside: true,
            ..ChatToolsInput::default()
        };
        input.servers = vec![
            server_in("a", pb::McpServerState::Connecting, &a),
            server_in("b", pb::McpServerState::Ready, &b),
        ];
        let hub = offered_hub_tools(&input);
        let list = chat_tools(&input);
        for tool in hub.iter().filter(|tool| tool.hub_name.starts_with("b__")) {
            let row = list
                .tools
                .iter()
                .find(|row| row.key == format!("hub:{}", tool.hub_name))
                .expect("the row");
            assert_eq!(
                (row.offered, row.why.as_str()),
                (tool.offered, tool.why.as_str()),
                "{}",
                tool.hub_name
            );
        }
        assert!(hub.iter().any(|tool| tool.why == WHY_TOO_MANY), "the case passes the budget");
        let row = list.tools.iter().find(|row| row.key == "hub:a__t000").expect("a row of a");
        assert_eq!((row.offered, row.why.as_str()), (false, WHY_NOT_CONNECTED));
    }

    /// F1E (finding 18): OFF rows of a fixed list are not added (10.3 adds
    /// them for Claude only), and a hub tool of Claude is never a built-in row.
    #[test]
    fn e403_off_rows_are_added_for_claude_only() {
        let mut input = ChatToolsInput {
            chat_id: "chat-1".into(),
            family: Some(Family::Codex),
            builtins: Some(CODEX_BUILTINS.iter().map(|name| name.to_string()).collect()),
            outside: true,
            ..ChatToolsInput::default()
        };
        input.organization.insert("builtin:codex:gone".into(), pb::ToolState::Off);
        let list = chat_tools(&input);
        assert!(list.tools.iter().all(|row| row.key != "builtin:codex:gone"));

        input.family = Some(Family::Claude);
        input.builtins = Some(vec!["Bash".into()]);
        input.organization.insert("builtin:claude:Gone".into(), pb::ToolState::Off);
        input
            .organization
            .insert("builtin:claude:mcp__bastion__notion__search".into(), pb::ToolState::Off);
        let list = chat_tools(&input);
        let keys: Vec<&str> = list.tools.iter().map(|row| row.key.as_str()).collect();
        assert!(keys.contains(&"builtin:claude:Gone"));
        assert!(!keys.contains(&"builtin:claude:mcp__bastion__notion__search"));
    }

    #[test]
    fn e403_key_of_the_maximum_size_parses() {
        let key = format!("hub:{}", "a".repeat(TOOL_KEY_MAX_BYTES - "hub:".len()));
        assert_eq!(key.len(), TOOL_KEY_MAX_BYTES);
        assert!(parse_key(&key).is_some());
        let past = format!("{key}a");
        assert_eq!(parse_key(&past), None);
    }
}

#[cfg(test)]
mod table_tests {
    use super::*;
    use pb::ToolKind::{Agent, Edit, Execute, Fetch, PlanExit, Question, Read, Search};

    #[test]
    fn agent_the_kinds_of_the_tools_of_claude_by_name() {
        let kinds = [
            ("Read", Read),
            ("NotebookRead", Read),
            ("Write", Edit),
            ("Edit", Edit),
            ("MultiEdit", Edit),
            ("NotebookEdit", Edit),
            ("Glob", Search),
            ("Grep", Search),
            ("ToolSearch", Search),
            ("Bash", Execute),
            ("BashOutput", Execute),
            ("KillShell", Execute),
            ("WebFetch", Fetch),
            ("WebSearch", Fetch),
            ("Task", Agent),
            ("Agent", Agent),
            ("AskUserQuestion", Question),
            ("ExitPlanMode", PlanExit),
        ];
        for (name, kind) in kinds {
            assert_eq!(Family::Claude.tool(name).map(|tool| tool.kind), Some(kind), "{name}");
        }
        assert_eq!(Family::Claude.tools().len(), kinds.len());
        assert!(Family::Claude.tool("mcp__x__y").is_none());
        assert!(Family::Claude.builtins().is_empty(), "Claude reports its own list");
    }

    #[test]
    fn agent_the_tools_of_codex_are_its_fixed_list() {
        let names: Vec<&str> = Family::Codex.tools().iter().map(|tool| tool.name).collect();
        assert_eq!(Family::Codex.builtins(), names);
        assert_eq!((CODEX_SHELL.name, CODEX_SHELL.kind), ("shell", Execute));
        assert_eq!((CODEX_APPLY_PATCH.name, CODEX_APPLY_PATCH.kind), ("apply_patch", Edit));
        assert!(CODEX_APPLY_PATCH.off.is_empty(), "nothing turns it off");
        assert!(Family::OpenCode.tools().is_empty());
    }

    /// CONTRACTS-30.md sections 5, 7 and 8: one variant for each tool, with
    /// the name of its table.
    #[test]
    fn s3001_every_tool_of_chief_has_its_name() {
        let names: Vec<&str> = ChiefTool::ALL.iter().map(|tool| tool.name()).collect();
        assert_eq!(
            names,
            [
                // 5.1
                "overview",
                "read_workspace",
                "read_chat",
                "read_diff",
                // 5.2
                "send",
                "start_workspace",
                "start_chat",
                "stop_chat",
                "open_pull_request",
                "push_branch",
                "merge_pull_request",
                "archive_workspace",
                "save_idea",
                // 5.3
                "answer_question",
                // 7
                "ask_owner",
                "report_result",
                // 8.1
                "propose_plan",
                "change_plan",
                "read_plan",
                "start_plan",
                "stop_plan",
                // 8.6
                "review_verdict",
            ]
        );
        let unique: HashSet<&str> = names.iter().copied().collect();
        assert_eq!(unique.len(), ChiefTool::ALL.len());
        // None takes the name of a hub tool that exists, and each is a hub
        // name as 10.1 allows it.
        for name in names {
            assert!(
                !["workspace_info", "run_agent", "device_run", "send_feedback"].contains(&name),
                "{name}"
            );
            assert!(valid_name(name) && name.len() <= HUB_NAME_MAX, "{name}");
        }
        // The engine adds them: `offered_hub_tools` never lists one.
        let input = ChatToolsInput {
            chat_id: "chat-1".into(),
            family: Some(Family::Claude),
            outside: true,
            ..ChatToolsInput::default()
        };
        assert!(
            offered_hub_tools(&input)
                .iter()
                .all(|tool| !matches!(tool.kind, HubToolKind::Chief(_)))
        );
    }

    #[test]
    fn agent_a_family_by_its_name_and_the_names_of_its_hub_tools() {
        for family in FAMILIES {
            assert_eq!(Family::from_name(family.name()), Some(family));
        }
        assert_eq!(Family::from_name("acp"), None);
        assert_eq!(Family::Claude.hub_tool_name("x"), "mcp__bastion__x");
        assert_eq!(Family::Codex.hub_tool_name("x"), "mcp__bastion__x");
        assert_eq!(Family::OpenCode.hub_tool_name("x"), "bastion_x");
    }
}
