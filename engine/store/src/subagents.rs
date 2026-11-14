//! Card E402. The tables `subagent` and `device_tool` of migration 0005, and
//! the column `chat.parent_chat_id` (CONTRACTS-4.md sections 4.1 and 4.2,
//! rules 5 to 7).
//!
//! `ChatRow` gets no field for the parent (4.2 rule 7): the column is read
//! and written only here.

use std::collections::HashMap;

use rusqlite::{OptionalExtension, params};

use crate::{ChatRow, Result, Store, StoreError};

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

/// Every column, for the reads that need the prompt.
const SUBAGENT_COLUMNS: &str = "subagent_id, organization_id, name, family, description, prompt, model, tools, updated_ms";

/// Without `prompt`, for the list of the snapshot (12.2): a prompt can be
/// long and is never read for a snapshot.
const SUBAGENT_LIST_COLUMNS: &str = "subagent_id, organization_id, name, family, description, model, tools, updated_ms";

const DEVICE_COLUMNS: &str = "device_id, name, paired_ms, seen_ms";

fn u64_of(value: i64, column: &str) -> Result<u64> {
    u64::try_from(value).map_err(|_| StoreError::Corrupt(format!("{column} does not fit a u64: {value}")))
}

fn i64_of(value: u64, what: &str) -> Result<i64> {
    i64::try_from(value).map_err(|_| StoreError::Corrupt(format!("{what} does not fit an integer: {value}")))
}

/// `Exists` for a unique value that is taken, `NotFound` for a row that the
/// new one points at and that is not there.
fn write_error(error: rusqlite::Error, taken: &str, parent: &str) -> StoreError {
    match &error {
        rusqlite::Error::SqliteFailure(code, _)
            if code.extended_code == rusqlite::ffi::SQLITE_CONSTRAINT_UNIQUE
                || code.extended_code == rusqlite::ffi::SQLITE_CONSTRAINT_PRIMARYKEY =>
        {
            StoreError::Exists(taken.to_string())
        }
        rusqlite::Error::SqliteFailure(code, _) if code.extended_code == rusqlite::ffi::SQLITE_CONSTRAINT_FOREIGNKEY => {
            StoreError::NotFound(parent.to_string())
        }
        _ => StoreError::Sql(error),
    }
}

fn subagent_of(row: &rusqlite::Row<'_>) -> Result<SubAgentRow> {
    let tools: String = row.get("tools")?;
    let updated_ms: i64 = row.get("updated_ms")?;
    Ok(SubAgentRow {
        subagent_id: row.get("subagent_id")?,
        organization_id: row.get("organization_id")?,
        name: row.get("name")?,
        family: row.get("family")?,
        description: row.get("description")?,
        prompt: row.get("prompt")?,
        model: row.get("model")?,
        tools: crate::chats::list_of(&tools, "tools")?,
        updated_ms: u64_of(updated_ms, "updated_ms")?,
    })
}

/// As `subagent_of`, but with no prompt: the column is not selected.
fn subagent_without_prompt_of(row: &rusqlite::Row<'_>) -> Result<SubAgentRow> {
    let tools: String = row.get("tools")?;
    let updated_ms: i64 = row.get("updated_ms")?;
    Ok(SubAgentRow {
        subagent_id: row.get("subagent_id")?,
        organization_id: row.get("organization_id")?,
        name: row.get("name")?,
        family: row.get("family")?,
        description: row.get("description")?,
        prompt: String::new(),
        model: row.get("model")?,
        tools: crate::chats::list_of(&tools, "tools")?,
        updated_ms: u64_of(updated_ms, "updated_ms")?,
    })
}

fn device_of(row: &rusqlite::Row<'_>) -> Result<DeviceToolRow> {
    let paired_ms: i64 = row.get("paired_ms")?;
    let seen_ms: i64 = row.get("seen_ms")?;
    Ok(DeviceToolRow {
        device_id: row.get("device_id")?,
        name: row.get("name")?,
        paired_ms: u64_of(paired_ms, "paired_ms")?,
        seen_ms: u64_of(seen_ms, "seen_ms")?,
    })
}

impl Store {
    /// Every sub-agent with an empty prompt (the prompt is not read), by organization,
    /// family, then name.
    pub fn subagents(&self) -> Result<Vec<SubAgentRow>> {
        let sql = format!("SELECT {SUBAGENT_LIST_COLUMNS} FROM subagent ORDER BY organization_id, family, name");
        let mut stmt = self.conn().prepare(&sql)?;
        let mut rows = stmt.query([])?;
        let mut out = Vec::new();
        while let Some(row) = rows.next()? {
            out.push(subagent_without_prompt_of(row)?);
        }
        Ok(out)
    }

    /// The sub-agents of one organization and family, with their prompts, by name.
    pub fn subagents_of(&self, organization_id: &str, family: &str) -> Result<Vec<SubAgentRow>> {
        let sql = format!("SELECT {SUBAGENT_COLUMNS} FROM subagent WHERE organization_id = ?1 AND family = ?2 ORDER BY name");
        let mut stmt = self.conn().prepare(&sql)?;
        let mut rows = stmt.query(params![organization_id, family])?;
        let mut out = Vec::new();
        while let Some(row) = rows.next()? {
            out.push(subagent_of(row)?);
        }
        Ok(out)
    }

    /// One sub-agent with its prompt. `None` when no row has that ID.
    pub fn subagent(&self, subagent_id: &str) -> Result<Option<SubAgentRow>> {
        let sql = format!("SELECT {SUBAGENT_COLUMNS} FROM subagent WHERE subagent_id = ?1");
        let mut stmt = self.conn().prepare(&sql)?;
        let mut rows = stmt.query(params![subagent_id])?;
        match rows.next()? {
            Some(row) => Ok(Some(subagent_of(row)?)),
            None => Ok(None),
        }
    }

    /// The number of sub-agents of one organization and family.
    pub fn count_subagents(&self, organization_id: &str, family: &str) -> Result<usize> {
        let count: i64 = self.conn().query_row(
            "SELECT count(*) FROM subagent WHERE organization_id = ?1 AND family = ?2",
            params![organization_id, family],
            |row| row.get(0),
        )?;
        usize::try_from(count).map_err(|_| StoreError::Corrupt(format!("the count does not fit: {count}")))
    }

    /// Insert or replace. `Exists` for a name that another sub-agent of the organization and
    /// family has; `NotFound` for an organization that does not exist.
    pub fn upsert_subagent(&self, row: &SubAgentRow) -> Result<()> {
        self.conn()
            .execute(
                "INSERT INTO subagent (subagent_id, organization_id, name, family, description, prompt, model, tools, updated_ms) \
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9) \
                 ON CONFLICT (subagent_id) DO UPDATE SET \
                 organization_id = excluded.organization_id, name = excluded.name, family = excluded.family, \
                 description = excluded.description, prompt = excluded.prompt, model = excluded.model, \
                 tools = excluded.tools, updated_ms = excluded.updated_ms",
                params![
                    row.subagent_id,
                    row.organization_id,
                    row.name,
                    row.family,
                    row.description,
                    row.prompt,
                    row.model,
                    crate::chats::list_text(&row.tools),
                    i64_of(row.updated_ms, "updated_ms")?,
                ],
            )
            .map_err(|error| write_error(error, &row.name, &row.organization_id))?;
        Ok(())
    }

    /// `NotFound` when no row has that ID.
    pub fn remove_subagent(&self, subagent_id: &str) -> Result<()> {
        let changed = self
            .conn()
            .execute("DELETE FROM subagent WHERE subagent_id = ?1", params![subagent_id])?;
        if changed == 0 {
            return Err(StoreError::NotFound(subagent_id.to_string()));
        }
        Ok(())
    }

    /// Every device, by name with no case.
    pub fn device_tools(&self) -> Result<Vec<DeviceToolRow>> {
        let sql = format!("SELECT {DEVICE_COLUMNS} FROM device_tool ORDER BY name COLLATE NOCASE");
        let mut stmt = self.conn().prepare(&sql)?;
        let mut rows = stmt.query([])?;
        let mut out = Vec::new();
        while let Some(row) = rows.next()? {
            out.push(device_of(row)?);
        }
        Ok(out)
    }

    /// Insert or replace. `Exists` for a name of another device (with no case).
    pub fn upsert_device_tool(&self, row: &DeviceToolRow) -> Result<()> {
        self.conn()
            .execute(
                "INSERT INTO device_tool (device_id, name, paired_ms, seen_ms) VALUES (?1, ?2, ?3, ?4) \
                 ON CONFLICT (device_id) DO UPDATE SET name = excluded.name, paired_ms = excluded.paired_ms, \
                 seen_ms = excluded.seen_ms",
                params![
                    row.device_id,
                    row.name,
                    i64_of(row.paired_ms, "paired_ms")?,
                    i64_of(row.seen_ms, "seen_ms")?,
                ],
            )
            .map_err(|error| write_error(error, &row.name, &row.device_id))?;
        Ok(())
    }

    /// True when a row was removed.
    pub fn remove_device_tool(&self, device_id: &str) -> Result<bool> {
        let changed = self
            .conn()
            .execute("DELETE FROM device_tool WHERE device_id = ?1", params![device_id])?;
        Ok(changed > 0)
    }

    /// Writes `seen_ms` of a device (4.2 rule 6). `NotFound` when no row has that ID.
    pub fn set_device_seen(&self, device_id: &str, seen_ms: u64) -> Result<()> {
        let changed = self.conn().execute(
            "UPDATE device_tool SET seen_ms = ?2 WHERE device_id = ?1",
            params![device_id, i64_of(seen_ms, "seen_ms")?],
        )?;
        if changed == 0 {
            return Err(StoreError::NotFound(device_id.to_string()));
        }
        Ok(())
    }

    /// The parent of a chat; `''` for a chat of the owner. `NotFound` for no chat.
    pub fn parent_chat_id(&self, chat_id: &str) -> Result<String> {
        let parent: Option<String> = self
            .conn()
            .query_row("SELECT parent_chat_id FROM chat WHERE chat_id = ?1", params![chat_id], |row| {
                row.get(0)
            })
            .optional()?;
        parent.ok_or_else(|| StoreError::NotFound(chat_id.to_string()))
    }

    /// Chat ID → parent chat ID, only for the chats with a parent.
    pub fn parent_chat_ids(&self) -> Result<HashMap<String, String>> {
        let mut stmt = self
            .conn()
            .prepare("SELECT chat_id, parent_chat_id FROM chat WHERE parent_chat_id <> ''")?;
        let mut rows = stmt.query([])?;
        let mut out = HashMap::new();
        while let Some(row) = rows.next()? {
            out.insert(row.get("chat_id")?, row.get("parent_chat_id")?);
        }
        Ok(out)
    }

    /// Writes only when the column is ''. The same value again: Ok. Another value: `Refused`.
    /// `NotFound` for no chat.
    pub fn set_parent_chat_id(&self, chat_id: &str, parent_chat_id: &str) -> Result<()> {
        let current: Option<String> = self
            .conn()
            .query_row("SELECT parent_chat_id FROM chat WHERE chat_id = ?1", params![chat_id], |row| {
                row.get(0)
            })
            .optional()?;
        let current = current.ok_or_else(|| StoreError::NotFound(chat_id.to_string()))?;
        if current == parent_chat_id {
            return Ok(());
        }
        if !current.is_empty() {
            return Err(StoreError::Refused(format!("the chat {chat_id} already has the parent {current}")));
        }
        self.conn().execute(
            "UPDATE chat SET parent_chat_id = ?2 WHERE chat_id = ?1 AND parent_chat_id = ''",
            params![chat_id, parent_chat_id],
        )?;
        Ok(())
    }

    /// `insert_chat`, then `set_parent_chat_id` when `parent_chat_id` is not
    /// empty, then `set_chat_capabilities`, in one transaction: a failed
    /// write leaves no chat. Reason: a nested chat left with no parent would
    /// be an owner's chat after a restart, and be offered `run_agent` (4.2
    /// rule 7).
    pub fn insert_chat_with(&self, chat: &ChatRow, parent_chat_id: &str, capabilities: &[String]) -> Result<()> {
        let tx = self.conn().unchecked_transaction()?;
        self.insert_chat(chat)?;
        if !parent_chat_id.is_empty() {
            self.set_parent_chat_id(&chat.chat_id, parent_chat_id)?;
        }
        self.set_chat_capabilities(&chat.chat_id, capabilities)?;
        tx.commit()?;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use pitwall_protocol::ids::new_id;

    use super::*;
    use crate::FIRST_ORGANIZATION_ID;

    fn store() -> Store {
        Store::open_in_memory(1_000).expect("open")
    }

    fn subagent(organization_id: &str, family: &str, name: &str, tools: Vec<String>) -> SubAgentRow {
        SubAgentRow {
            subagent_id: new_id(),
            organization_id: organization_id.into(),
            name: name.into(),
            family: family.into(),
            description: format!("Reviews code as {name}."),
            prompt: format!("You are {name}."),
            model: String::new(),
            tools,
            updated_ms: 1,
        }
    }

    fn device(device_id: &str, name: &str) -> DeviceToolRow {
        DeviceToolRow {
            device_id: device_id.into(),
            name: name.into(),
            paired_ms: 1,
            seen_ms: 0,
        }
    }

    #[test]
    fn e402_a_tools_list_of_64_names_round_trips_in_order() {
        let store = store();
        let tools: Vec<String> = (0..64).map(|index| format!("Tool{index}")).collect();
        let row = subagent(FIRST_ORGANIZATION_ID, "claude", "reviewer", tools.clone());
        store.upsert_subagent(&row).expect("insert");
        assert_eq!(store.subagent(&row.subagent_id).expect("read"), Some(row.clone()));
        assert_eq!(
            store.subagents_of(FIRST_ORGANIZATION_ID, "claude").expect("of"),
            std::slice::from_ref(&row)
        );
        // The list of the snapshot has the same tools and no prompt (12.2).
        let listed = store.subagents().expect("list");
        assert_eq!(listed.len(), 1);
        assert_eq!(listed[0].tools, tools);
        assert_eq!(listed[0].prompt, "");
    }

    #[test]
    fn e402_a_device_renamed_to_another_name_in_another_case_is_exists() {
        let store = store();
        store.upsert_device_tool(&device("dev-1", "Marc's Mac")).expect("the first");
        store.upsert_device_tool(&device("dev-2", "Studio")).expect("the second");
        assert!(matches!(
            store.upsert_device_tool(&device("dev-2", "MARC'S MAC")),
            Err(StoreError::Exists(_))
        ));
        // The refused write changed nothing.
        assert_eq!(
            store.device_tools().expect("the list"),
            [device("dev-1", "Marc's Mac"), device("dev-2", "Studio")]
        );
    }

    #[test]
    fn e402_the_devices_are_in_the_order_of_the_name_with_no_case() {
        let store = store();
        for (device_id, name) in [("a", "zulu"), ("b", "Alpha"), ("c", "mike"), ("d", "BRAVO")] {
            store.upsert_device_tool(&device(device_id, name)).expect("a device");
        }
        let names: Vec<String> = store.device_tools().expect("the list").into_iter().map(|row| row.name).collect();
        assert_eq!(names, ["Alpha", "BRAVO", "mike", "zulu"]);
    }

    /// Finding 23 of the second code check: a failed write of the
    /// capabilities leaves no chat, so no nested chat is left with no parent.
    #[test]
    fn e414_insert_chat_with_is_one_transaction() {
        let store = store();
        // No project and workspace are needed for this check.
        store.conn().execute_batch("PRAGMA foreign_keys = OFF;").expect("pragma");
        let chat = |chat_id: &str| ChatRow {
            chat_id: chat_id.into(),
            workspace_id: "ws-1".into(),
            agent: "claude".into(),
            account: "a".into(),
            title: String::new(),
            model: String::new(),
            effort: String::new(),
            native_session_id: String::new(),
            last_seq: 0,
            cuts: 0,
            created_ms: 3,
            active_ms: 3,
        };
        let capabilities = vec!["images".to_string()];
        store.insert_chat_with(&chat("parent"), "", &capabilities).expect("the parent");
        store.insert_chat_with(&chat("child"), "parent", &capabilities).expect("the child");
        assert_eq!(store.parent_chat_id("child").expect("read"), "parent");
        store
            .conn()
            .execute_batch(
                "CREATE TRIGGER fail_capabilities BEFORE UPDATE OF capabilities ON chat \
                 BEGIN SELECT RAISE(FAIL, 'the disk failed'); END;",
            )
            .expect("trigger");
        assert!(store.insert_chat_with(&chat("lost"), "parent", &capabilities).is_err());
        assert!(store.chat("lost").expect("read").is_none(), "a chat was left after a failed write");
        assert!(matches!(store.parent_chat_id("lost"), Err(StoreError::NotFound(_))));
    }
}
