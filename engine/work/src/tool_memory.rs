//! Card E420. `ToolMemory`: the memory copy of what the hub reads at each
//! `tools/list` and `tools/call` (CONTRACTS-4.md 4.2 rule 8): the servers
//! with their state, their `mcp_tool` rows, the `tool_state` rows, the
//! devices, the agents of the registry, and the last built-in list of each
//! chat (10.3) with the `agent_tools` rows.
//!
//! It is loaded at its first use (`Engine::tool_memory`, which also gives
//! it the agents). Each card that writes one of these rows gets
//! `self.tool_memory().await?` first, then, inside one `self.store(|s| …)`,
//! writes the store and calls the method here for the same change: the
//! memory never shows a row that the store does not hold. One
//! `std::sync::RwLock` around the whole state; no lock is held across an
//! `.await`. `input_for` never reads SQLite.

use pitwall_agent::tools::{ChatToolsInput, Family};
use pitwall_core::not_built;
use pitwall_protocol::pb;
use pitwall_store::{McpServerRow, McpToolRow, Store, StoreError, ToolStateRow};

/// What `input_for` needs to know of a chat.
#[derive(Debug, Clone, PartialEq)]
pub struct ChatFacts {
    pub chat_id: String,
    pub organization_id: String,
    pub workspace_id: String,
    pub family: Option<Family>,
    /// The chat has a parent (`run_agent` made it).
    pub nested: bool,
}

/// The memory copy of the tools of the host.
pub struct ToolMemory {
    _private: (),
}

impl ToolMemory {
    /// Reads the servers, their tools, the tool states, the devices and the `agent_tools` rows.
    /// A server starts in the state `OFF` when it is not enabled, else `CONNECTING`.
    pub fn load(store: &Store) -> Result<ToolMemory, StoreError> {
        let _ = store;
        not_built("E420")
    }

    /// A server was made or changed (its row, not its state). A rename also
    /// renames the hub names of its tools and its keys: the writer then calls
    /// `set_tools` and `set_tool_states` too, in the same store closure.
    pub fn set_server(&self, row: McpServerRow) {
        let _ = row;
        not_built("E420")
    }

    /// The state of a server changed.
    pub fn set_server_state(&self, server_id: &str, state: pb::McpServerState) {
        let _ = (server_id, state);
        not_built("E420")
    }

    /// A server and its tools are gone. Its keys go with `set_tool_states`.
    pub fn remove_server(&self, server_id: &str) {
        let _ = server_id;
        not_built("E420")
    }

    /// The tools of a server, as `replace_mcp_tools` wrote them.
    pub fn set_tools(&self, server_id: &str, tools: Vec<McpToolRow>) {
        let _ = (server_id, tools);
        not_built("E420")
    }

    /// One row of the tool profile. `None`: the row is gone (`INHERIT`).
    pub fn set_tool_state(&self, organization_id: &str, workspace_id: &str, key: &str, state: Option<pb::ToolState>) {
        let _ = (organization_id, workspace_id, key, state);
        not_built("E420")
    }

    /// Every row of the tool profile, as `Store::tool_states` reads it now:
    /// replaces all the tool states of the memory. For a change that
    /// touches many keys: a rename or a remove of a server, a reset of its
    /// `always` rows (6.1), tools that left the list of a server (5.1 rule 4).
    pub fn set_tool_states(&self, rows: Vec<ToolStateRow>) {
        let _ = rows;
        not_built("E420")
    }

    /// Every row of the tool profile of a workspace is gone.
    pub fn remove_workspace(&self, workspace_id: &str) {
        let _ = workspace_id;
        not_built("E420")
    }

    /// The devices: name, connected; by name with no case.
    pub fn set_devices(&self, devices: Vec<(String, bool)>) {
        let _ = devices;
        not_built("E420")
    }

    /// The last built-in list of a chat (10.3), and the `agent_tools` row of its family.
    pub fn set_chat_builtins(&self, chat_id: &str, family: Family, tools: Vec<String>) {
        let _ = (chat_id, family, tools);
        not_built("E420")
    }

    /// The registry of agents: id, name.
    pub fn set_agents(&self, agents: Vec<(String, String)>) {
        let _ = agents;
        not_built("E420")
    }

    /// Every field of `ChatToolsInput` for this chat (10.4). `outside` is `family == Some(Claude)` (5.2).
    /// `builtins` of a Claude chat: the list of its last `session_started`, else the
    /// `agent_tools` row of `claude`, else `None`; Codex and OpenCode: `Family::builtins()`.
    /// `workspace` holds only the rows of this workspace, `organization` only those of its
    /// organization.
    pub fn input_for(&self, chat: &ChatFacts) -> ChatToolsInput {
        let _ = chat;
        not_built("E420")
    }

    /// The sorted hub names that `tools/list` offers the chat: a part of the digest of 10.6.
    pub fn offered_names(&self, chat: &ChatFacts) -> Vec<String> {
        let _ = chat;
        not_built("E420")
    }
}
