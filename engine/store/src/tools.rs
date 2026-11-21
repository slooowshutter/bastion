//! Card E401. The tables `mcp_server`, `mcp_tool`, `tool_state` and
//! `agent_tools` of migration 0005 (CONTRACTS-4.md sections 4.1 and 4.2).
//!
//! JSON columns (`command`, `env_names`, `tools`) are written and read with
//! `serde_json`. `transport` and `auth` are the lower-case names of the enums
//! without their prefix (`stdio`, `http`; `none`, `header`, `oauth`), and
//! `state` is `on`, `off` or `always`. No column holds a secret.

use std::collections::HashSet;

use rusqlite::{OptionalExtension, TransactionBehavior, params};

use crate::{Result, Store, StoreError};

/// One row of `mcp_server`: one outside MCP server of this host (6.1).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct McpServerRow {
    pub server_id: String,
    pub name: String,
    /// `stdio` or `http`.
    pub transport: String,
    /// stdio: the program and its arguments.
    pub command: Vec<String>,
    /// stdio: the names of the environment variables; their values are secrets.
    pub env_names: Vec<String>,
    pub url: String,
    /// `none`, `header` or `oauth`.
    pub auth: String,
    pub header_name: String,
    pub enabled: bool,
    /// The issuer and the redirect URI of the OAuth client of the last login (8.1 rule 5).
    pub oauth_issuer: String,
    pub oauth_redirect_uri: String,
    pub created_ms: u64,
}

/// One row of `mcp_tool`: one tool of the last `tools/list` of a server (4.2 rule 2).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct McpToolRow {
    pub server_id: String,
    /// From 0: the place in the list of the server.
    pub position: u32,
    /// The name that the server gave.
    pub tool: String,
    /// The hub name (5.1). `None`: the tool is left out of the hub (5.1 rule 4).
    pub hub_name: Option<String>,
    pub description: String,
    /// The JSON of `inputSchema`, as the server gave it.
    pub input_schema: String,
    /// The `readOnlyHint` that the server gave. Shown only (5.2).
    pub read_only: bool,
    pub listed_ms: u64,
}

/// One row of `tool_state`: one entry of the tool profile (10.1, 10.2).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ToolStateRow {
    pub organization_id: String,
    /// `''` for the row of the organization.
    pub workspace_id: String,
    pub key: String,
    /// `on`, `off` or `always`.
    pub state: String,
    pub changed_ms: u64,
}

/// The columns of `mcp_server`, in the order of `server_row`.
const SERVER_COLUMNS: &str = "server_id, name, transport, command, env_names, url, auth, header_name, \
     enabled, oauth_issuer, oauth_redirect_uri, created_ms";

/// A stored time that does not fit a `u64` cannot come from this code.
fn time_of(value: i64, column: &str) -> Result<u64> {
    u64::try_from(value).map_err(|_| StoreError::Corrupt(format!("{column} does not fit a u64: {value}")))
}

/// A `u64` time that does not fit the `INTEGER` column.
fn time_column(value: u64, what: &str) -> Result<i64> {
    i64::try_from(value).map_err(|_| StoreError::Corrupt(format!("{what} does not fit an integer: {value}")))
}

/// Reads one row of `mcp_server`. A `command` or `env_names` that is no JSON
/// list of texts is `Corrupt`.
fn server_row(row: &rusqlite::Row<'_>) -> Result<McpServerRow> {
    let command: String = row.get("command")?;
    let env_names: String = row.get("env_names")?;
    let created_ms: i64 = row.get("created_ms")?;
    Ok(McpServerRow {
        server_id: row.get("server_id")?,
        name: row.get("name")?,
        transport: row.get("transport")?,
        command: crate::chats::list_of(&command, "command")?,
        env_names: crate::chats::list_of(&env_names, "env_names")?,
        url: row.get("url")?,
        auth: row.get("auth")?,
        header_name: row.get("header_name")?,
        enabled: row.get("enabled")?,
        oauth_issuer: row.get("oauth_issuer")?,
        oauth_redirect_uri: row.get("oauth_redirect_uri")?,
        created_ms: time_of(created_ms, "created_ms")?,
    })
}

/// Reads one row of `mcp_tool`.
fn tool_row(row: &rusqlite::Row<'_>) -> Result<McpToolRow> {
    let position: i64 = row.get("position")?;
    let position = u32::try_from(position).map_err(|_| StoreError::Corrupt(format!("position does not fit a u32: {position}")))?;
    let listed_ms: i64 = row.get("listed_ms")?;
    Ok(McpToolRow {
        server_id: row.get("server_id")?,
        position,
        tool: row.get("tool")?,
        hub_name: row.get("hub_name")?,
        description: row.get("description")?,
        input_schema: row.get("input_schema")?,
        read_only: row.get("read_only")?,
        listed_ms: time_of(listed_ms, "listed_ms")?,
    })
}

/// Reads one row of `tool_state`. A `state` that is not `on`, `off` or
/// `always` is `Corrupt`.
fn state_row(row: &rusqlite::Row<'_>) -> Result<ToolStateRow> {
    let state: String = row.get("state")?;
    if state != "on" && state != "off" && state != "always" {
        return Err(StoreError::Corrupt(format!("tool_state.state is not on, off or always: {state}")));
    }
    let changed_ms: i64 = row.get("changed_ms")?;
    Ok(ToolStateRow {
        organization_id: row.get("organization_id")?,
        workspace_id: row.get("workspace_id")?,
        key: row.get("key")?,
        state,
        changed_ms: time_of(changed_ms, "changed_ms")?,
    })
}

impl Store {
    /// Every server, by name.
    pub fn mcp_servers(&self) -> Result<Vec<McpServerRow>> {
        let sql = format!("SELECT {SERVER_COLUMNS} FROM mcp_server ORDER BY name");
        let mut stmt = self.conn().prepare(&sql)?;
        let mut rows = stmt.query([])?;
        let mut out = Vec::new();
        while let Some(row) = rows.next()? {
            out.push(server_row(row)?);
        }
        Ok(out)
    }

    /// One server. `None` when no row has that ID.
    pub fn mcp_server(&self, server_id: &str) -> Result<Option<McpServerRow>> {
        let sql = format!("SELECT {SERVER_COLUMNS} FROM mcp_server WHERE server_id = ?1");
        let mut stmt = self.conn().prepare(&sql)?;
        let mut rows = stmt.query(params![server_id])?;
        match rows.next()? {
            Some(row) => Ok(Some(server_row(row)?)),
            None => Ok(None),
        }
    }

    /// Insert or replace. A new name renames the keys `server:<old>` and `hub:<old>__…` and the
    /// `hub_name` of its tools, in the same transaction. `reset_always`: every `always` row of
    /// `hub:<name>__…` becomes `on` (6.1); the answer is the organizations whose rows changed.
    /// A name of another server is `StoreError::Exists`. "Starts with `hub:<name>__`" is a
    /// compare of the prefix (`substr(key, 1, length(?1)) = ?1`), never a `LIKE`: in `LIKE`
    /// `_` matches any character, so `hub:gh__%` would also match a key of the server `ghes`.
    pub fn upsert_mcp_server(&self, row: &McpServerRow, reset_always: bool, now_ms: u64) -> Result<Vec<String>> {
        let now = time_column(now_ms, "now_ms")?;
        let tx = rusqlite::Transaction::new_unchecked(self.conn(), TransactionBehavior::Immediate)?;
        let old_name: Option<String> = tx
            .query_row("SELECT name FROM mcp_server WHERE server_id = ?1", params![row.server_id], |row| {
                row.get(0)
            })
            .optional()?;
        tx.execute(
            "INSERT INTO mcp_server (server_id, name, transport, command, env_names, url, auth, header_name, \
             enabled, oauth_issuer, oauth_redirect_uri, created_ms) \
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12) \
             ON CONFLICT (server_id) DO UPDATE SET \
             name = excluded.name, transport = excluded.transport, command = excluded.command, \
             env_names = excluded.env_names, url = excluded.url, auth = excluded.auth, \
             header_name = excluded.header_name, enabled = excluded.enabled, \
             oauth_issuer = excluded.oauth_issuer, oauth_redirect_uri = excluded.oauth_redirect_uri, \
             created_ms = excluded.created_ms",
            params![
                row.server_id,
                row.name,
                row.transport,
                crate::chats::list_text(&row.command),
                crate::chats::list_text(&row.env_names),
                row.url,
                row.auth,
                row.header_name,
                row.enabled,
                row.oauth_issuer,
                row.oauth_redirect_uri,
                time_column(row.created_ms, "created_ms")?,
            ],
        )
        .map_err(|error| match error {
            rusqlite::Error::SqliteFailure(code, _) if code.extended_code == rusqlite::ffi::SQLITE_CONSTRAINT_UNIQUE => {
                StoreError::Exists(format!("a server is named {}", row.name))
            }
            other => StoreError::Sql(other),
        })?;

        // The name is the first part of every hub name and of every server key.
        if let Some(old_name) = old_name
            && old_name != row.name
        {
            let old_server = format!("server:{old_name}");
            let new_server = format!("server:{}", row.name);
            // A row may already hold a new key: it was written for a name that no
            // server had (the insert above proved the name free). The row of the
            // server that is renamed wins over it (`OR REPLACE`).
            tx.execute(
                "UPDATE OR REPLACE tool_state SET key = ?1 WHERE key = ?2",
                params![new_server, old_server],
            )?;
            let old_hub = format!("hub:{old_name}__");
            let new_hub = format!("hub:{}__", row.name);
            tx.execute(
                "UPDATE OR REPLACE tool_state SET key = ?1 || substr(key, length(?2) + 1) \
                 WHERE substr(key, 1, length(?2)) = ?2",
                params![new_hub, old_hub],
            )?;
            // A `hub_name` is `<server>__<cleaned>`, without the `hub:` of a key.
            let old_tool = format!("{old_name}__");
            let new_tool = format!("{}__", row.name);
            tx.execute(
                "UPDATE mcp_tool SET hub_name = ?1 || substr(hub_name, length(?2) + 1) \
                 WHERE server_id = ?3 AND hub_name IS NOT NULL AND substr(hub_name, 1, length(?2)) = ?2",
                params![new_tool, old_tool, row.server_id],
            )?;
        }

        let changed = if reset_always {
            let prefix = format!("hub:{}__", row.name);
            let organizations = {
                let mut stmt = tx.prepare(
                    "SELECT DISTINCT organization_id FROM tool_state \
                     WHERE state = 'always' AND substr(key, 1, length(?1)) = ?1",
                )?;
                let rows = stmt.query_map(params![prefix], |row| row.get::<_, String>(0))?;
                let mut organizations = Vec::new();
                for organization in rows {
                    organizations.push(organization?);
                }
                organizations
            };
            tx.execute(
                "UPDATE tool_state SET state = 'on', changed_ms = ?2 \
                 WHERE state = 'always' AND substr(key, 1, length(?1)) = ?1",
                params![prefix, now],
            )?;
            organizations
        } else {
            Vec::new()
        };
        tx.commit()?;
        Ok(changed)
    }

    /// `NotFound`. Its tools go by cascade; its keys in the same transaction (4.2 rule 3):
    /// every row whose key is `server:<name>` or starts with `hub:<name>__`.
    pub fn remove_mcp_server(&self, server_id: &str) -> Result<()> {
        let tx = rusqlite::Transaction::new_unchecked(self.conn(), TransactionBehavior::Immediate)?;
        let name: Option<String> = tx
            .query_row("SELECT name FROM mcp_server WHERE server_id = ?1", params![server_id], |row| {
                row.get(0)
            })
            .optional()?;
        let Some(name) = name else {
            return Err(StoreError::NotFound(format!("no such server: {server_id}")));
        };
        tx.execute("DELETE FROM mcp_server WHERE server_id = ?1", params![server_id])?;
        tx.execute("DELETE FROM tool_state WHERE key = ?1", params![format!("server:{name}")])?;
        tx.execute(
            "DELETE FROM tool_state WHERE substr(key, 1, length(?1)) = ?1",
            params![format!("hub:{name}__")],
        )?;
        tx.commit()?;
        Ok(())
    }

    /// Writes the columns `oauth_issuer` and `oauth_redirect_uri` of a server (8.3 rule 4).
    /// `NotFound` when no row has that ID.
    pub fn set_oauth_client(&self, server_id: &str, issuer: &str, redirect_uri: &str) -> Result<()> {
        let changed = self.conn().execute(
            "UPDATE mcp_server SET oauth_issuer = ?2, oauth_redirect_uri = ?3 WHERE server_id = ?1",
            params![server_id, issuer, redirect_uri],
        )?;
        if changed == 0 {
            return Err(StoreError::NotFound(format!("no such server: {server_id}")));
        }
        Ok(())
    }

    /// Every tool of every server, by server_id, then position.
    pub fn mcp_tools(&self) -> Result<Vec<McpToolRow>> {
        let mut stmt = self.conn().prepare(
            "SELECT server_id, position, tool, hub_name, description, input_schema, read_only, listed_ms \
             FROM mcp_tool ORDER BY server_id, position",
        )?;
        let mut rows = stmt.query([])?;
        let mut out = Vec::new();
        while let Some(row) = rows.next()? {
            out.push(tool_row(row)?);
        }
        Ok(out)
    }

    /// Replaces the tools of one server in one transaction: the old rows go, the new ones
    /// are written in order with `position` from 0 (4.2 rule 2). A hub name of the old rows
    /// that no new row gives to the same tool (it left the list, or another tool whose name
    /// cleans to the same took it): every `always` row of its key `hub:<hub name>` becomes
    /// `on` in the same transaction, so an "Always" never passes to a later tool (5.1 rule 4).
    pub fn replace_mcp_tools(&self, server_id: &str, tools: &[McpToolRow]) -> Result<()> {
        let tx = rusqlite::Transaction::new_unchecked(self.conn(), TransactionBehavior::Immediate)?;
        let old_pairs = {
            let mut stmt = tx.prepare("SELECT tool, hub_name FROM mcp_tool WHERE server_id = ?1 AND hub_name IS NOT NULL")?;
            let rows = stmt.query_map(params![server_id], |row| Ok((row.get::<_, String>(0)?, row.get::<_, String>(1)?)))?;
            let mut pairs = Vec::new();
            for pair in rows {
                pairs.push(pair?);
            }
            pairs
        };
        tx.execute("DELETE FROM mcp_tool WHERE server_id = ?1", params![server_id])?;
        for (position, tool) in tools.iter().enumerate() {
            let position = i64::try_from(position).map_err(|_| StoreError::Corrupt("a tool has too high a position".into()))?;
            tx.execute(
                "INSERT INTO mcp_tool (server_id, position, tool, hub_name, description, input_schema, \
                 read_only, listed_ms) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)",
                params![
                    server_id,
                    position,
                    tool.tool,
                    tool.hub_name,
                    tool.description,
                    tool.input_schema,
                    tool.read_only,
                    time_column(tool.listed_ms, "listed_ms")?,
                ],
            )?;
        }
        let new_pairs: HashSet<(&str, &str)> = tools
            .iter()
            .filter_map(|tool| tool.hub_name.as_deref().map(|hub_name| (tool.tool.as_str(), hub_name)))
            .collect();
        for (tool, old) in old_pairs {
            if !new_pairs.contains(&(tool.as_str(), old.as_str())) {
                tx.execute(
                    "UPDATE tool_state SET state = 'on' WHERE key = ?1 AND state = 'always'",
                    params![format!("hub:{old}")],
                )?;
            }
        }
        tx.commit()?;
        Ok(())
    }

    /// Every row of `tool_state`. A state other than `on`, `off`, `always` is `StoreError::Corrupt`.
    pub fn tool_states(&self) -> Result<Vec<ToolStateRow>> {
        let mut stmt = self.conn().prepare(
            "SELECT organization_id, workspace_id, key, state, changed_ms FROM tool_state \
             ORDER BY organization_id, workspace_id, key",
        )?;
        let mut rows = stmt.query([])?;
        let mut out = Vec::new();
        while let Some(row) = rows.next()? {
            out.push(state_row(row)?);
        }
        Ok(out)
    }

    /// Insert or replace one row of the tool profile.
    pub fn set_tool_state(&self, row: &ToolStateRow) -> Result<()> {
        self.conn().execute(
            "INSERT INTO tool_state (organization_id, workspace_id, key, state, changed_ms) \
             VALUES (?1, ?2, ?3, ?4, ?5) \
             ON CONFLICT (organization_id, workspace_id, key) DO UPDATE SET \
             state = excluded.state, changed_ms = excluded.changed_ms",
            params![
                row.organization_id,
                row.workspace_id,
                row.key,
                row.state,
                time_column(row.changed_ms, "changed_ms")?,
            ],
        )?;
        Ok(())
    }

    /// Removes one row (`INHERIT`, 4.2 rule 3). No row: Ok.
    pub fn remove_tool_state(&self, organization_id: &str, workspace_id: &str, key: &str) -> Result<()> {
        self.conn().execute(
            "DELETE FROM tool_state WHERE organization_id = ?1 AND workspace_id = ?2 AND key = ?3",
            params![organization_id, workspace_id, key],
        )?;
        Ok(())
    }

    /// The tools that the family reported last (10.3). `None`: no row.
    pub fn agent_tools(&self, family: &str) -> Result<Option<Vec<String>>> {
        let text: Option<String> = self
            .conn()
            .query_row("SELECT tools FROM agent_tools WHERE family = ?1", params![family], |row| row.get(0))
            .optional()?;
        match text {
            Some(text) => Ok(Some(crate::chats::list_of(&text, "tools")?)),
            None => Ok(None),
        }
    }

    /// Insert or replace the row of a family (4.2 rule 4).
    pub fn set_agent_tools(&self, family: &str, tools: &[String], now_ms: u64) -> Result<()> {
        self.conn().execute(
            "INSERT INTO agent_tools (family, tools, reported_ms) VALUES (?1, ?2, ?3) \
             ON CONFLICT (family) DO UPDATE SET tools = excluded.tools, reported_ms = excluded.reported_ms",
            params![family, crate::chats::list_text(tools), time_column(now_ms, "reported_ms")?],
        )?;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn store() -> Store {
        Store::open_in_memory(1_000).expect("open")
    }

    fn server(server_id: &str, name: &str) -> McpServerRow {
        McpServerRow {
            server_id: server_id.into(),
            name: name.into(),
            transport: "stdio".into(),
            command: vec!["npx".into()],
            env_names: Vec::new(),
            url: String::new(),
            auth: "none".into(),
            header_name: String::new(),
            enabled: true,
            oauth_issuer: String::new(),
            oauth_redirect_uri: String::new(),
            created_ms: 5_000,
        }
    }

    fn tool(server_id: &str, hub_name: &str) -> McpToolRow {
        McpToolRow {
            server_id: server_id.into(),
            position: 0,
            tool: hub_name.into(),
            hub_name: Some(hub_name.into()),
            description: String::new(),
            input_schema: "{}".into(),
            read_only: false,
            listed_ms: 7_000,
        }
    }

    fn entry(organization_id: &str, workspace_id: &str, key: &str, value: &str) -> (String, String, String, String) {
        (organization_id.into(), workspace_id.into(), key.into(), value.into())
    }

    fn states(store: &Store) -> Vec<(String, String, String, String)> {
        store
            .tool_states()
            .expect("the tool states")
            .into_iter()
            .map(|row| (row.organization_id, row.workspace_id, row.key, row.state))
            .collect()
    }

    #[test]
    fn e401_a_command_with_odd_characters_survives_the_round_trip() {
        let store = store();
        let mut row = server("aaaaaaaa-0000-4000-8000-000000000001", "notion");
        row.command = vec!["npx".into(), "a \"quoted\" \\ back slash".into(), "line one\nline two".into()];
        row.env_names = vec!["A_TOKEN".into()];
        store.upsert_mcp_server(&row, false, 5_000).expect("upsert");
        assert_eq!(store.mcp_server(&row.server_id).expect("read"), Some(row));
    }

    #[test]
    fn e401_a_state_outside_the_three_is_corrupt() {
        let store = store();
        let organization = store.first_organization_id().expect("an organization");
        // The schema checks the three values; turn the check off to write a row by hand.
        store
            .conn()
            .execute_batch("PRAGMA ignore_check_constraints = ON;")
            .expect("ignore the check");
        store
            .conn()
            .execute(
                "INSERT INTO tool_state (organization_id, workspace_id, key, state, changed_ms) \
                 VALUES (?1, '', 'server:notion', 'maybe', 1)",
                params![organization],
            )
            .expect("a hand-written row");
        assert!(matches!(store.tool_states(), Err(StoreError::Corrupt(_))));
    }

    #[test]
    fn e401_replacing_the_tools_of_one_server_leaves_another_alone() {
        let store = store();
        let notion = "aaaaaaaa-0000-4000-8000-000000000001";
        let other = "bbbbbbbb-0000-4000-8000-000000000002";
        store.upsert_mcp_server(&server(notion, "notion"), false, 5_000).expect("notion");
        store.upsert_mcp_server(&server(other, "other"), false, 5_000).expect("other");
        store.replace_mcp_tools(other, &[tool(other, "other__b")]).expect("tools of other");
        store
            .replace_mcp_tools(notion, &[tool(notion, "notion__a")])
            .expect("tools of notion");
        // A new list of notion removes only its own rows.
        store
            .replace_mcp_tools(notion, &[tool(notion, "notion__c")])
            .expect("the next list");
        let tools = store.mcp_tools().expect("the tools");
        assert_eq!(
            tools,
            [tool(notion, "notion__c"), tool(other, "other__b")],
            "the rows of other are untouched"
        );
    }

    fn always_row(organization: &str, key: &str) -> ToolStateRow {
        ToolStateRow {
            organization_id: organization.into(),
            workspace_id: String::new(),
            key: key.into(),
            state: "always".into(),
            changed_ms: 1,
        }
    }

    /// F1E (finding 17): the old tool `x.y` leaves and the new tool `x_y` gets
    /// its hub name. The old code kept the "Always", as the name stayed.
    #[test]
    fn e401_always_does_not_pass_to_another_tool_of_the_same_hub_name() {
        let store = store();
        let notion = "aaaaaaaa-0000-4000-8000-000000000001";
        store.upsert_mcp_server(&server(notion, "notion"), false, 5_000).expect("notion");
        let organization = store.first_organization_id().expect("an organization");
        let old = McpToolRow {
            tool: "x.y".into(),
            ..tool(notion, "notion__x_y")
        };
        let kept = tool(notion, "notion__k");
        store.replace_mcp_tools(notion, &[old, kept.clone()]).expect("the first list");
        store.set_tool_state(&always_row(&organization, "hub:notion__x_y")).expect("always");
        store.set_tool_state(&always_row(&organization, "hub:notion__k")).expect("always");

        let new = McpToolRow {
            tool: "x_y".into(),
            ..tool(notion, "notion__x_y")
        };
        store.replace_mcp_tools(notion, &[new, kept]).expect("the next list");
        assert_eq!(
            states(&store),
            vec![
                entry(&organization, "", "hub:notion__k", "always"),
                entry(&organization, "", "hub:notion__x_y", "on"),
            ]
        );
    }

    /// F1E (finding 18): a reset row gets the time of the reset. The old code
    /// dropped `now_ms`.
    #[test]
    fn e401_reset_always_sets_changed_ms() {
        let store = store();
        let notion = "aaaaaaaa-0000-4000-8000-000000000001";
        store.upsert_mcp_server(&server(notion, "notion"), false, 5_000).expect("notion");
        let organization = store.first_organization_id().expect("an organization");
        store.set_tool_state(&always_row(&organization, "hub:notion__a")).expect("always");
        store.upsert_mcp_server(&server(notion, "notion"), true, 9_000).expect("a reset");
        let rows = store.tool_states().expect("the states");
        assert_eq!(rows.len(), 1);
        assert_eq!((rows[0].state.as_str(), rows[0].changed_ms), ("on", 9_000));
    }

    /// F1E (finding 18): a rename onto a key that a row already holds (written
    /// for a name that no server had) keeps the row of the renamed server. The
    /// old code failed with a raw SQL error.
    #[test]
    fn e401_rename_onto_a_key_that_exists() {
        let store = store();
        let notion = "aaaaaaaa-0000-4000-8000-000000000001";
        store.upsert_mcp_server(&server(notion, "notion"), false, 5_000).expect("notion");
        let organization = store.first_organization_id().expect("an organization");
        let mut stale = always_row(&organization, "server:docs");
        stale.state = "off".into();
        store.set_tool_state(&stale).expect("a stale row");
        stale.key = "hub:docs__a".into();
        store.set_tool_state(&stale).expect("a stale row");
        let mut on = always_row(&organization, "server:notion");
        on.state = "on".into();
        store.set_tool_state(&on).expect("on");
        store.set_tool_state(&always_row(&organization, "hub:notion__a")).expect("always");

        store.upsert_mcp_server(&server(notion, "docs"), false, 9_000).expect("the rename");
        assert_eq!(
            states(&store),
            vec![
                entry(&organization, "", "hub:docs__a", "always"),
                entry(&organization, "", "server:docs", "on"),
            ]
        );
    }

    #[test]
    fn e401_reset_always_leaves_other_servers_and_off_rows() {
        let store = store();
        let notion = "aaaaaaaa-0000-4000-8000-000000000001";
        let other = "bbbbbbbb-0000-4000-8000-000000000002";
        store.upsert_mcp_server(&server(notion, "notion"), false, 5_000).expect("notion");
        store.upsert_mcp_server(&server(other, "other"), false, 5_000).expect("other");
        let organization = store.first_organization_id().expect("an organization");
        let mut always = ToolStateRow {
            organization_id: organization.clone(),
            workspace_id: String::new(),
            key: "hub:notion__a".into(),
            state: "always".into(),
            changed_ms: 1,
        };
        store.set_tool_state(&always).expect("always");
        always.key = "hub:notion__b".into();
        always.state = "off".into();
        store.set_tool_state(&always).expect("off");
        let mut other_always = always.clone();
        other_always.key = "hub:other__c".into();
        other_always.state = "always".into();
        store.set_tool_state(&other_always).expect("the other server");

        let reset = store.upsert_mcp_server(&server(notion, "notion"), true, 9_000).expect("a reset");
        assert_eq!(reset, vec![organization.clone()]);
        assert_eq!(
            states(&store),
            vec![
                entry(&organization, "", "hub:notion__a", "on"),
                entry(&organization, "", "hub:notion__b", "off"),
                entry(&organization, "", "hub:other__c", "always"),
            ]
        );
    }
}
