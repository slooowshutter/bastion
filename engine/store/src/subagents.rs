//! Card E402. The tables `subagent` and `device_tool` of migration 0005, and
//! the column `chat.parent_chat_id` (CONTRACTS-4.md sections 4.1 and 4.2,
//! rules 5 to 7).
//!
//! `ChatRow` gets no field for the parent (4.2 rule 7): the column is read
//! and written only here.

use std::collections::HashMap;

use pitwall_core::not_built;

use crate::{Result, Store};

/// One row of `subagent` (12.1).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SubAgentRow {
    pub subagent_id: String,
    pub organization_id: String,
    pub name: String,
    /// `claude` or `opencode`.
    pub family: String,
    pub description: String,
    /// Empty in the rows of `subagents()` (12.2).
    pub prompt: String,
    /// Empty: the model of the chat.
    pub model: String,
    /// Built-in tool names of its family. Empty: all of them (4.2 rule 5).
    pub tools: Vec<String>,
    pub updated_ms: u64,
}

/// One row of `device_tool` (14.2).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DeviceToolRow {
    /// The device ID of its connection (`Caller.device_id`).
    pub device_id: String,
    /// Unique with no case.
    pub name: String,
    pub paired_ms: u64,
    /// The last time it held or lost its `device` stream. 0: never.
    pub seen_ms: u64,
}

impl Store {
    /// Every sub-agent with an empty prompt (the prompt is not read), by organization,
    /// family, then name.
    pub fn subagents(&self) -> Result<Vec<SubAgentRow>> {
        not_built("E402")
    }

    /// The sub-agents of one organization and family, with their prompts, by name.
    pub fn subagents_of(&self, organization_id: &str, family: &str) -> Result<Vec<SubAgentRow>> {
        let _ = (organization_id, family);
        not_built("E402")
    }

    /// One sub-agent with its prompt. `None` when no row has that ID.
    pub fn subagent(&self, subagent_id: &str) -> Result<Option<SubAgentRow>> {
        let _ = subagent_id;
        not_built("E402")
    }

    /// The number of sub-agents of one organization and family.
    pub fn count_subagents(&self, organization_id: &str, family: &str) -> Result<usize> {
        let _ = (organization_id, family);
        not_built("E402")
    }

    /// Insert or replace. `Exists` for a name that another sub-agent of the organization and
    /// family has; `NotFound` for an organization that does not exist.
    pub fn upsert_subagent(&self, row: &SubAgentRow) -> Result<()> {
        let _ = row;
        not_built("E402")
    }

    /// `NotFound` when no row has that ID.
    pub fn remove_subagent(&self, subagent_id: &str) -> Result<()> {
        let _ = subagent_id;
        not_built("E402")
    }

    /// Every device, by name with no case.
    pub fn device_tools(&self) -> Result<Vec<DeviceToolRow>> {
        not_built("E402")
    }

    /// Insert or replace. `Exists` for a name of another device (with no case).
    pub fn upsert_device_tool(&self, row: &DeviceToolRow) -> Result<()> {
        let _ = row;
        not_built("E402")
    }

    /// True when a row was removed.
    pub fn remove_device_tool(&self, device_id: &str) -> Result<bool> {
        let _ = device_id;
        not_built("E402")
    }

    /// Writes `seen_ms` of a device (4.2 rule 6). `NotFound` when no row has that ID.
    pub fn set_device_seen(&self, device_id: &str, seen_ms: u64) -> Result<()> {
        let _ = (device_id, seen_ms);
        not_built("E402")
    }

    /// The parent of a chat; `''` for a chat of the owner. `NotFound` for no chat.
    pub fn parent_chat_id(&self, chat_id: &str) -> Result<String> {
        let _ = chat_id;
        not_built("E402")
    }

    /// Chat ID → parent chat ID, only for the chats with a parent.
    pub fn parent_chat_ids(&self) -> Result<HashMap<String, String>> {
        not_built("E402")
    }

    /// Writes only when the column is ''. The same value again: Ok. Another value: `Refused`.
    /// `NotFound` for no chat.
    pub fn set_parent_chat_id(&self, chat_id: &str, parent_chat_id: &str) -> Result<()> {
        let _ = (chat_id, parent_chat_id);
        not_built("E402")
    }
}
