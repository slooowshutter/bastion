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

use std::collections::HashMap;
use std::sync::{PoisonError, RwLock, RwLockReadGuard, RwLockWriteGuard};

use bastion_agent::tools::{ChatToolsInput, Family, ServerFacts, offered_hub_tools};
use bastion_protocol::pb;
use bastion_store::{McpServerRow, McpToolRow, Store, StoreError, ToolStateRow};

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

/// One server with its state and its `mcp_tool` rows.
struct ServerState {
    row: McpServerRow,
    state: pb::McpServerState,
    tools: Vec<McpToolRow>,
}

/// The whole state behind the one lock.
#[derive(Default)]
struct Memory {
    servers: Vec<ServerState>,
    tool_states: Vec<ToolStateRow>,
    devices: Vec<(String, bool)>,
    agents: Vec<(String, String)>,
    /// The last built-in list of a chat (10.3), by chat ID.
    chat_builtins: HashMap<String, Vec<String>>,
    /// The `agent_tools` row of a family, by family name.
    family_builtins: HashMap<String, Vec<String>>,
}

/// The memory copy of the tools of the host.
pub struct ToolMemory {
    memory: RwLock<Memory>,
}

/// A poisoned lock only means that another thread panicked while it held it;
/// the state is still whole.
fn read(memory: &RwLock<Memory>) -> RwLockReadGuard<'_, Memory> {
    memory.read().unwrap_or_else(PoisonError::into_inner)
}

fn write(memory: &RwLock<Memory>) -> RwLockWriteGuard<'_, Memory> {
    memory.write().unwrap_or_else(PoisonError::into_inner)
}

impl ToolMemory {
    /// Reads the servers, their tools, the tool states, the devices and the `agent_tools` rows.
    /// A server starts in the state `OFF` when it is not enabled, else `CONNECTING`.
    pub fn load(store: &Store) -> Result<ToolMemory, StoreError> {
        let mut tools_by_server: HashMap<String, Vec<McpToolRow>> = HashMap::new();
        for tool in store.mcp_tools()? {
            tools_by_server.entry(tool.server_id.clone()).or_default().push(tool);
        }
        let mut servers = Vec::new();
        for row in store.mcp_servers()? {
            let state = if row.enabled {
                pb::McpServerState::Connecting
            } else {
                pb::McpServerState::Off
            };
            let tools = tools_by_server.remove(&row.server_id).unwrap_or_default();
            servers.push(ServerState { row, state, tools });
        }
        let mut family_builtins = HashMap::new();
        for family in [Family::Claude, Family::Codex, Family::OpenCode] {
            if let Some(tools) = store.agent_tools(family.name())? {
                family_builtins.insert(family.name().to_string(), tools);
            }
        }
        let devices = store.device_tools()?.into_iter().map(|row| (row.name, false)).collect();
        Ok(ToolMemory {
            memory: RwLock::new(Memory {
                servers,
                tool_states: store.tool_states()?,
                devices,
                agents: Vec::new(),
                chat_builtins: HashMap::new(),
                family_builtins,
            }),
        })
    }

    /// A server was made or changed (its row, not its state). A rename also
    /// renames the hub names of its tools and its keys: the writer then calls
    /// `set_tools` and `set_tool_states` too, in the same store closure.
    pub fn set_server(&self, row: McpServerRow) {
        let mut memory = write(&self.memory);
        if let Some(server) = memory.servers.iter_mut().find(|server| server.row.server_id == row.server_id) {
            server.row = row;
            return;
        }
        let state = if row.enabled {
            pb::McpServerState::Connecting
        } else {
            pb::McpServerState::Off
        };
        memory.servers.push(ServerState {
            row,
            state,
            tools: Vec::new(),
        });
    }

    /// The state of a server changed.
    pub fn set_server_state(&self, server_id: &str, state: pb::McpServerState) {
        let mut memory = write(&self.memory);
        if let Some(server) = memory.servers.iter_mut().find(|server| server.row.server_id == server_id) {
            server.state = state;
        }
    }

    /// A server and its tools are gone, and with them its rows of the tool
    /// profile: the key `server:<name>` and every key `hub:<name>__…`, at
    /// every scope.
    pub fn remove_server(&self, server_id: &str) {
        let mut memory = write(&self.memory);
        let Some(place) = memory.servers.iter().position(|server| server.row.server_id == server_id) else {
            return;
        };
        let removed = memory.servers.remove(place);
        let server = format!("server:{}", removed.row.name);
        let hub = format!("hub:{}__", removed.row.name);
        memory.tool_states.retain(|row| row.key != server && !row.key.starts_with(&hub));
    }

    /// The tools of a server, as `replace_mcp_tools` wrote them.
    pub fn set_tools(&self, server_id: &str, tools: Vec<McpToolRow>) {
        let mut memory = write(&self.memory);
        if let Some(server) = memory.servers.iter_mut().find(|server| server.row.server_id == server_id) {
            server.tools = tools;
        }
    }

    /// One row of the tool profile. `None`: the row is gone (`INHERIT`).
    pub fn set_tool_state(&self, organization_id: &str, workspace_id: &str, key: &str, state: Option<pb::ToolState>) {
        let mut memory = write(&self.memory);
        let place = memory
            .tool_states
            .iter()
            .position(|row| row.organization_id == organization_id && row.workspace_id == workspace_id && row.key == key);
        match state {
            Some(state) => match place {
                Some(place) => memory.tool_states[place].state = state_name(state).to_string(),
                None => memory.tool_states.push(ToolStateRow {
                    organization_id: organization_id.to_string(),
                    workspace_id: workspace_id.to_string(),
                    key: key.to_string(),
                    state: state_name(state).to_string(),
                    changed_ms: 0,
                }),
            },
            None => {
                if let Some(place) = place {
                    memory.tool_states.remove(place);
                }
            }
        }
    }

    /// Every row of the tool profile, as `Store::tool_states` reads it now:
    /// replaces all the tool states of the memory. For a change that
    /// touches many keys: a rename or a remove of a server, a reset of its
    /// `always` rows (6.1), tools that left the list of a server (5.1 rule 4).
    pub fn set_tool_states(&self, rows: Vec<ToolStateRow>) {
        write(&self.memory).tool_states = rows;
    }

    /// Every row of the tool profile of a workspace is gone.
    pub fn remove_workspace(&self, workspace_id: &str) {
        write(&self.memory).tool_states.retain(|row| row.workspace_id != workspace_id);
    }

    /// The devices: name, connected; by name with no case.
    pub fn set_devices(&self, devices: Vec<(String, bool)>) {
        write(&self.memory).devices = devices;
    }

    /// The last built-in list of a chat (10.3), and the `agent_tools` row of its family.
    pub fn set_chat_builtins(&self, chat_id: &str, family: Family, tools: Vec<String>) {
        let mut memory = write(&self.memory);
        memory.chat_builtins.insert(chat_id.to_string(), tools.clone());
        memory.family_builtins.insert(family.name().to_string(), tools);
    }

    /// The registry of agents: id, name.
    pub fn set_agents(&self, agents: Vec<(String, String)>) {
        write(&self.memory).agents = agents;
    }

    /// Every field of `ChatToolsInput` for this chat (10.4). `outside` is true (5.2): since card
    /// E417 the decoder of every kind reads the note `hub_approval`, so every chat gets the
    /// outside tools and `run_agent`. Each outside tool keeps the read-only mark of its server
    /// (`McpToolRow::read_only`), which gives its `readOnlyHint` in the hub (5.2).
    /// `builtins` of a Claude chat: the list of its last `session_started`, else the
    /// `agent_tools` row of `claude`, else `None`; Codex and OpenCode: `Family::builtins()`.
    /// `workspace` holds only the rows of this workspace, `organization` only those of its
    /// organization.
    pub fn input_for(&self, chat: &ChatFacts) -> ChatToolsInput {
        let memory = read(&self.memory);
        let organization = memory
            .tool_states
            .iter()
            .filter(|row| row.organization_id == chat.organization_id && row.workspace_id.is_empty())
            .filter_map(|row| state_of(&row.state).map(|state| (row.key.clone(), state)))
            .collect();
        let workspace = memory
            .tool_states
            .iter()
            .filter(|row| row.organization_id == chat.organization_id && row.workspace_id == chat.workspace_id)
            .filter_map(|row| state_of(&row.state).map(|state| (row.key.clone(), state)))
            .collect();
        let mut servers: Vec<ServerFacts> = memory
            .servers
            .iter()
            .map(|server| ServerFacts {
                name: server.row.name.clone(),
                state: server.state,
                tools: server.tools.clone(),
            })
            .collect();
        servers.sort_by(|a, b| a.name.cmp(&b.name));
        let builtins = match chat.family {
            Some(Family::Claude) => memory
                .chat_builtins
                .get(&chat.chat_id)
                .or_else(|| memory.family_builtins.get(Family::Claude.name()))
                .cloned(),
            Some(family) => Some(family.builtins().iter().map(|name| (*name).to_string()).collect()),
            None => None,
        };
        ChatToolsInput {
            chat_id: chat.chat_id.clone(),
            family: chat.family,
            builtins,
            organization,
            workspace,
            servers,
            devices: memory.devices.clone(),
            agents: memory.agents.clone(),
            nested: chat.nested,
            outside: true,
        }
    }

    /// The built-in tools of the chat's family that are `OFF` for the chat (10.2 rule 1: the
    /// row of its workspace, else the row of its organization), in the order of 10.3: what
    /// 10.5 turns off on the command line of Codex and in the config of OpenCode. Empty for
    /// Claude (its list is not fixed, card E413 reads it) and for no family.
    pub fn off_builtins(&self, chat: &ChatFacts) -> Vec<String> {
        let Some(family) = chat.family else {
            return Vec::new();
        };
        let memory = read(&self.memory);
        let state = |key: &str, workspace_id: &str| {
            memory
                .tool_states
                .iter()
                .find(|row| row.organization_id == chat.organization_id && row.workspace_id == workspace_id && row.key == key)
                .and_then(|row| state_of(&row.state))
        };
        family
            .builtins()
            .iter()
            .filter(|name| {
                let key = format!("builtin:{}:{name}", family.name());
                state(&key, &chat.workspace_id).or_else(|| state(&key, "")) == Some(pb::ToolState::Off)
            })
            .map(|name| (*name).to_string())
            .collect()
    }

    /// The sorted hub names that `tools/list` offers the chat: a part of the digest of 10.6.
    pub fn offered_names(&self, chat: &ChatFacts) -> Vec<String> {
        let mut names: Vec<String> = offered_hub_tools(&self.input_for(chat))
            .into_iter()
            .filter(|tool| tool.offered)
            .map(|tool| tool.hub_name)
            .collect();
        names.sort();
        names
    }

    /// The sorted hub names that `tools/list` offers the chat with `readOnlyHint` (5.2): the
    /// other part of the digest of 10.6. Codex reads the hint at its start and runs a tool that
    /// carries it with no question, so a mark that changes (a server lists its tool again with
    /// another hint, or another tool takes the hub name, 5.1 rule 4) restarts a live process.
    pub fn read_only_names(&self, chat: &ChatFacts) -> Vec<String> {
        let mut names: Vec<String> = offered_hub_tools(&self.input_for(chat))
            .into_iter()
            .filter(|tool| tool.offered && tool.read_only)
            .map(|tool| tool.hub_name)
            .collect();
        names.sort();
        names
    }
}

/// The stored name of a `ToolState` (`on`, `off`, `always`), as `ToolStateRow` holds it.
fn state_name(state: pb::ToolState) -> &'static str {
    match state {
        pb::ToolState::On => "on",
        pb::ToolState::Off => "off",
        pb::ToolState::Always => "always",
        pb::ToolState::Unspecified | pb::ToolState::Inherit => "on",
    }
}

/// The `ToolState` of a stored name. `None` for a name that is not one of the three
/// (the store refuses such a row, so this is never a change).
fn state_of(state: &str) -> Option<pb::ToolState> {
    match state {
        "on" => Some(pb::ToolState::On),
        "off" => Some(pb::ToolState::Off),
        "always" => Some(pb::ToolState::Always),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Arc;
    use std::sync::atomic::{AtomicBool, Ordering};
    use std::thread;

    fn store() -> Store {
        Store::open_in_memory(1_000).expect("store in memory")
    }

    fn server_row(server_id: &str, name: &str) -> McpServerRow {
        McpServerRow {
            server_id: server_id.to_string(),
            name: name.to_string(),
            transport: "stdio".to_string(),
            command: vec!["python3".to_string()],
            env_names: Vec::new(),
            url: String::new(),
            auth: "none".to_string(),
            header_name: String::new(),
            enabled: true,
            oauth_issuer: String::new(),
            oauth_redirect_uri: String::new(),
            created_ms: 1_000,
        }
    }

    fn tool_row(server_id: &str, name: &str, position: u32) -> McpToolRow {
        McpToolRow {
            server_id: server_id.to_string(),
            position,
            tool: name.to_string(),
            hub_name: Some(name.to_string()),
            description: String::new(),
            input_schema: r#"{"type":"object"}"#.to_string(),
            read_only: false,
            listed_ms: 1_000,
        }
    }

    fn facts() -> ChatFacts {
        ChatFacts {
            chat_id: "chat-1".to_string(),
            organization_id: "org-1".to_string(),
            workspace_id: "ws-1".to_string(),
            family: Some(Family::Claude),
            nested: false,
        }
    }

    /// Two threads read `input_for` while a third replaces the tools of a
    /// server: a reader sees one whole list, never half of one.
    #[test]
    fn e420_a_reader_never_sees_half_a_list() {
        let store = store();
        let memory = Arc::new(ToolMemory::load(&store).expect("load"));
        memory.set_server(server_row("s-alpha", "alpha"));
        memory.set_server_state("s-alpha", pb::McpServerState::Ready);
        let short: Vec<McpToolRow> = (0..3).map(|n| tool_row("s-alpha", &format!("t{n}"), n)).collect();
        let long: Vec<McpToolRow> = (0..6).map(|n| tool_row("s-alpha", &format!("t{n}"), n)).collect();
        memory.set_tools("s-alpha", short.clone());

        let stop = Arc::new(AtomicBool::new(false));
        let short_len = short.len();
        let long_len = long.len();
        let mut readers = Vec::new();
        for _ in 0..2 {
            let memory = memory.clone();
            let stop = stop.clone();
            readers.push(thread::spawn(move || {
                while !stop.load(Ordering::Relaxed) {
                    let input = memory.input_for(&facts());
                    let len = input.servers[0].tools.len();
                    assert!(len == short_len || len == long_len, "half a list: {len}");
                }
            }));
        }
        for round in 0..1_000 {
            let tools = if round % 2 == 0 { long.clone() } else { short.clone() };
            memory.set_tools("s-alpha", tools);
        }
        stop.store(true, Ordering::Relaxed);
        for reader in readers {
            reader.join().expect("reader");
        }
    }
}
