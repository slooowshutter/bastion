//! Card E15. The tables `engine`, `organization`, `agent_account` and
//! `git_login` (CONTRACTS-2.md section 2, and 3.1 for the names).
//!
//! A name is unique without case: the schema says so, and a clash is
//! `StoreError::Exists` with the name in its text. This file checks no other
//! rule of a name: the command handlers do that.

use rusqlite::OptionalExtension;
use rusqlite::ffi;

use bastion_protocol::pb;

use crate::{Result, Store, StoreError};

/// One row of `git_login`. Whether the login works is not stored: `gh` knows.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct GitLoginRow {
    pub git_login_id: String,
    pub name: String,
    pub created_ms: u64,
}

/// A stored `created_ms` that does not fit `u64` cannot come from this code.
fn ms_to_u64(value: i64) -> Result<u64> {
    u64::try_from(value).map_err(|_| StoreError::Corrupt(format!("a time in the store is not valid: {value}")))
}

/// The other side: a `u64` time that does not fit the `INTEGER` column.
fn ms_to_i64(value: u64) -> Result<i64> {
    i64::try_from(value).map_err(|_| StoreError::Corrupt(format!("a time does not fit the store: {value}")))
}

/// The column of a unique or primary key clash, from what SQLite says.
fn unique_column(error: &rusqlite::Error) -> Option<&str> {
    match error {
        rusqlite::Error::SqliteFailure(code, Some(message))
            if matches!(
                code.extended_code,
                ffi::SQLITE_CONSTRAINT_UNIQUE | ffi::SQLITE_CONSTRAINT_PRIMARYKEY
            ) =>
        {
            message.rsplit('.').next()
        }
        _ => None,
    }
}

fn is_foreign_key(error: &rusqlite::Error) -> bool {
    matches!(error, rusqlite::Error::SqliteFailure(code, _) if code.extended_code == ffi::SQLITE_CONSTRAINT_FOREIGNKEY)
}

/// Turns a write error into the error of the contract. `exists` names every
/// unique value of the write as (column, value); `foreign` is the thing that a
/// foreign key points at, when the write has one.
fn write_error(error: rusqlite::Error, exists: &[(&str, &str)], foreign: Option<(&str, &str)>) -> StoreError {
    if is_foreign_key(&error)
        && let Some((what, value)) = foreign
    {
        return StoreError::NotFound(format!("no such {what}: {value}"));
    }
    if let Some(column) = unique_column(&error) {
        let value = exists
            .iter()
            .find(|(name, _)| *name == column)
            .or_else(|| exists.first())
            .map(|(_, value)| *value)
            .unwrap_or("");
        return StoreError::Exists(format!("{value} is taken"));
    }
    StoreError::Sql(error)
}

impl Store {
    /// A value of the table `engine`, for example `host_id`.
    pub fn engine_value(&self, key: &str) -> Result<Option<String>> {
        Ok(self
            .conn()
            .query_row("SELECT value FROM engine WHERE key = ?1", [key], |row| row.get(0))
            .optional()?)
    }

    /// Sets a value of the table `engine`, new or not.
    pub fn set_engine_value(&self, key: &str, value: &str) -> Result<()> {
        self.conn().execute(
            "INSERT INTO engine (key, value) VALUES (?1, ?2)
             ON CONFLICT (key) DO UPDATE SET value = excluded.value",
            [key, value],
        )?;
        Ok(())
    }

    /// Adds 1 to the value `starts` (a missing one counts as 0) and returns
    /// the new number, in one transaction.
    pub fn count_start(&self) -> Result<u64> {
        let tx = self.conn().unchecked_transaction()?;
        let current: Option<String> = tx
            .query_row("SELECT value FROM engine WHERE key = 'starts'", [], |row| row.get(0))
            .optional()?;
        let starts = match current {
            Some(text) => text
                .parse::<u64>()
                .map_err(|_| StoreError::Corrupt(format!("the value of starts is not a number: {text}")))?,
            None => 0,
        };
        let next = starts
            .checked_add(1)
            .ok_or_else(|| StoreError::Corrupt("the value of starts is too big".into()))?;
        tx.execute(
            "INSERT INTO engine (key, value) VALUES ('starts', ?1)
             ON CONFLICT (key) DO UPDATE SET value = excluded.value",
            [next.to_string()],
        )?;
        tx.commit()?;
        Ok(next)
    }

    /// Every organization with its accounts in the order of `position`. The
    /// organizations are in the order of `created_ms`, then of their ID.
    pub fn organizations(&self) -> Result<Vec<pb::Organization>> {
        let mut stmt = self.conn().prepare(
            "SELECT organization_id, name, git_login_id, git_name, git_email, created_ms, account_change, continue_at_reset
             FROM organization ORDER BY created_ms, organization_id",
        )?;
        let rows = stmt.query_map([], |row| {
            Ok((
                row.get::<_, String>(0)?,
                row.get::<_, String>(1)?,
                row.get::<_, Option<String>>(2)?,
                row.get::<_, String>(3)?,
                row.get::<_, String>(4)?,
                row.get::<_, i64>(5)?,
                row.get::<_, String>(6)?,
                row.get::<_, String>(7)?,
            ))
        })?;
        let mut organizations = Vec::new();
        for row in rows {
            let (organization_id, name, git_login_id, git_name, git_email, created_ms, account_change, continue_at_reset) = row?;
            let mut organization = pb::Organization {
                organization_id,
                name,
                git_login_id: git_login_id.unwrap_or_default(),
                git_name,
                git_email,
                accounts: Vec::new(),
                created_ms: ms_to_u64(created_ms)?,
                account_change,
                continue_at_reset,
            };
            organization.accounts = self.orgs_accounts_of(&organization.organization_id)?;
            organizations.push(organization);
        }
        Ok(organizations)
    }

    /// `None` when there is none with that ID.
    pub fn organization(&self, organization_id: &str) -> Result<Option<pb::Organization>> {
        let row = self
            .conn()
            .query_row(
                "SELECT organization_id, name, git_login_id, git_name, git_email, created_ms, account_change, continue_at_reset
                 FROM organization WHERE organization_id = ?1",
                [organization_id],
                |row| {
                    Ok((
                        row.get::<_, String>(0)?,
                        row.get::<_, String>(1)?,
                        row.get::<_, Option<String>>(2)?,
                        row.get::<_, String>(3)?,
                        row.get::<_, String>(4)?,
                        row.get::<_, i64>(5)?,
                        row.get::<_, String>(6)?,
                        row.get::<_, String>(7)?,
                    ))
                },
            )
            .optional()?;
        let Some((organization_id, name, git_login_id, git_name, git_email, created_ms, account_change, continue_at_reset)) = row else {
            return Ok(None);
        };
        let mut organization = pb::Organization {
            organization_id,
            name,
            git_login_id: git_login_id.unwrap_or_default(),
            git_name,
            git_email,
            accounts: Vec::new(),
            created_ms: ms_to_u64(created_ms)?,
            account_change,
            continue_at_reset,
        };
        organization.accounts = self.orgs_accounts_of(&organization.organization_id)?;
        Ok(Some(organization))
    }

    /// The first one of `organizations()`. A store always has one.
    pub fn first_organization(&self) -> Result<pb::Organization> {
        self.organizations()?
            .into_iter()
            .next()
            .ok_or_else(|| StoreError::NotFound("no organization".into()))
    }

    /// A new organization, with its accounts. `account_change` is stored as
    /// it is given: `manual`, or `automatic`, or empty, which means
    /// `automatic` too (CONTRACTS-6.md 9.2). A row from before part 6 reads
    /// as `automatic`. `Exists` when the ID or the
    /// name is taken. `NotFound` when `git_login_id` is not empty and names
    /// no login. An empty `git_login_id` is stored as NULL.
    pub fn insert_organization(&self, organization: &pb::Organization) -> Result<()> {
        let tx = self.conn().unchecked_transaction()?;
        let login = if organization.git_login_id.is_empty() {
            None
        } else {
            Some(organization.git_login_id.as_str())
        };
        tx.execute(
            "INSERT INTO organization
             (organization_id, name, git_login_id, git_name, git_email, created_ms, account_change, continue_at_reset)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)",
            rusqlite::params![
                organization.organization_id,
                organization.name,
                login,
                organization.git_name,
                organization.git_email,
                ms_to_i64(organization.created_ms)?,
                organization.account_change,
                organization.continue_at_reset,
            ],
        )
        .map_err(|error| {
            write_error(
                error,
                &[("organization_id", &organization.organization_id), ("name", &organization.name)],
                Some(("git login", &organization.git_login_id)),
            )
        })?;
        self.orgs_insert_accounts(&tx, organization)?;
        tx.commit()?;
        Ok(())
    }

    /// Replaces the name, the login, the git identity, `account_change` and
    /// `continue_at_reset` (as they are given) and the whole list of
    /// accounts (their `position` is their place in the list), in one
    /// transaction. `created_ms` stays. `NotFound` for no such organization
    /// or login, `Exists` for a name that another organization has.
    pub fn update_organization(&self, organization: &pb::Organization) -> Result<()> {
        self.update_organization_and_mode(organization, None)
    }

    /// An explicit Claude preference can change both the account order
    /// and the mode for new chats. Commit both or neither.
    pub fn update_organization_and_mode(&self, organization: &pb::Organization, mode: Option<(&str, &str)>) -> Result<()> {
        let tx = self.conn().unchecked_transaction()?;
        let login = if organization.git_login_id.is_empty() {
            None
        } else {
            Some(organization.git_login_id.as_str())
        };
        let changed = tx
            .execute(
                "UPDATE organization
                 SET name = ?2, git_login_id = ?3, git_name = ?4, git_email = ?5, account_change = ?6,
                     continue_at_reset = ?7
                 WHERE organization_id = ?1",
                rusqlite::params![
                    organization.organization_id,
                    organization.name,
                    login,
                    organization.git_name,
                    organization.git_email,
                    organization.account_change,
                    organization.continue_at_reset,
                ],
            )
            .map_err(|error| {
                write_error(
                    error,
                    &[("name", &organization.name)],
                    Some(("git login", &organization.git_login_id)),
                )
            })?;
        if changed == 0 {
            return Err(StoreError::NotFound(format!(
                "no such organization: {}",
                organization.organization_id
            )));
        }
        tx.execute(
            "DELETE FROM agent_account WHERE organization_id = ?1",
            [&organization.organization_id],
        )?;
        self.orgs_insert_accounts(&tx, organization)?;
        if let Some((key, value)) = mode {
            self.set_engine_value(key, value)?;
        }
        tx.commit()?;
        Ok(())
    }

    /// Update the limit policy without replacing the organization's account rows.
    pub fn set_account_change(&self, id: &str, previous: &str, value: &str) -> Result<()> {
        if !matches!(value, "manual" | "automatic") {
            return Err(StoreError::Invalid("choose automatic or manual".into()));
        }
        let changed = self.conn().execute(
            "UPDATE organization SET account_change = ?3 WHERE organization_id = ?1 AND account_change = ?2",
            [id, previous, value],
        )?;
        if changed != 1 {
            return Err(StoreError::Refused("the limit setting changed, review it again".into()));
        }
        Ok(())
    }

    /// Keep each chat's own choice and all unrelated organization edits.
    pub fn set_reset_default(&self, id: &str, previous: &str, value: &str) -> Result<()> {
        if !matches!(value, "on" | "off") || !matches!(previous, "" | "on" | "off") {
            return Err(StoreError::Invalid("choose on or off".into()));
        }
        let changed = self.conn().execute(
            "UPDATE organization SET continue_at_reset = ?3 WHERE organization_id = ?1 AND continue_at_reset = ?2",
            [id, previous, value],
        )?;
        if changed != 1 {
            return Err(StoreError::Refused("the restart default changed, review it again".into()));
        }
        Ok(())
    }

    /// Every login, in the order of `created_ms`, then of the ID.
    pub fn git_logins(&self) -> Result<Vec<GitLoginRow>> {
        let mut stmt = self
            .conn()
            .prepare("SELECT git_login_id, name, created_ms FROM git_login ORDER BY created_ms, git_login_id")?;
        let rows = stmt.query_map([], |row| {
            Ok((row.get::<_, String>(0)?, row.get::<_, String>(1)?, row.get::<_, i64>(2)?))
        })?;
        let mut logins = Vec::new();
        for row in rows {
            let (git_login_id, name, created_ms) = row?;
            logins.push(GitLoginRow {
                git_login_id,
                name,
                created_ms: ms_to_u64(created_ms)?,
            });
        }
        Ok(logins)
    }

    pub fn git_login(&self, git_login_id: &str) -> Result<Option<GitLoginRow>> {
        let row = self
            .conn()
            .query_row(
                "SELECT git_login_id, name, created_ms FROM git_login WHERE git_login_id = ?1",
                [git_login_id],
                |row| Ok((row.get::<_, String>(0)?, row.get::<_, String>(1)?, row.get::<_, i64>(2)?)),
            )
            .optional()?;
        match row {
            Some((git_login_id, name, created_ms)) => Ok(Some(GitLoginRow {
                git_login_id,
                name,
                created_ms: ms_to_u64(created_ms)?,
            })),
            None => Ok(None),
        }
    }

    /// `Exists` when the ID or the name is taken.
    pub fn insert_git_login(&self, login: &GitLoginRow) -> Result<()> {
        self.conn()
            .execute(
                "INSERT INTO git_login (git_login_id, name, created_ms) VALUES (?1, ?2, ?3)",
                rusqlite::params![login.git_login_id, login.name, ms_to_i64(login.created_ms)?],
            )
            .map_err(|error| write_error(error, &[("git_login_id", &login.git_login_id), ("name", &login.name)], None))?;
        Ok(())
    }

    /// Removes a login that was never used: the one whose terminal did not
    /// open. No error when it is not there.
    pub fn remove_git_login(&self, git_login_id: &str) -> Result<()> {
        self.conn()
            .execute("DELETE FROM git_login WHERE git_login_id = ?1", [git_login_id])?;
        Ok(())
    }

    /// The organizations that use this login, in the order of `organizations()`.
    pub fn organizations_of_login(&self, git_login_id: &str) -> Result<Vec<pb::Organization>> {
        Ok(self
            .organizations()?
            .into_iter()
            .filter(|organization| organization.git_login_id == git_login_id)
            .collect())
    }

    /// The accounts of one organization, in the order of `position`.
    fn orgs_accounts_of(&self, organization_id: &str) -> Result<Vec<pb::AgentAccount>> {
        let mut stmt = self.conn().prepare(
            "SELECT account_id, agent, name FROM agent_account
             WHERE organization_id = ?1 ORDER BY position",
        )?;
        let rows = stmt.query_map([organization_id], |row| {
            Ok(pb::AgentAccount {
                account_id: row.get(0)?,
                agent: row.get(1)?,
                name: row.get(2)?,
            })
        })?;
        let mut accounts = Vec::new();
        for row in rows {
            accounts.push(row?);
        }
        Ok(accounts)
    }

    /// Writes the accounts of an organization with their place as `position`.
    fn orgs_insert_accounts(&self, tx: &rusqlite::Transaction<'_>, organization: &pb::Organization) -> Result<()> {
        for (position, account) in organization.accounts.iter().enumerate() {
            let position = i64::try_from(position).map_err(|_| StoreError::Corrupt("an account has too high a position".into()))?;
            tx.execute(
                "INSERT INTO agent_account (account_id, organization_id, agent, name, position)
                 VALUES (?1, ?2, ?3, ?4, ?5)",
                rusqlite::params![
                    account.account_id,
                    organization.organization_id,
                    account.agent,
                    account.name,
                    position,
                ],
            )
            .map_err(|error| write_error(error, &[("account_id", &account.account_id)], None))?;
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use bastion_protocol::ids::new_id;

    fn store() -> Store {
        Store::open_in_memory(1_000).expect("open")
    }

    fn organization(name: &str) -> pb::Organization {
        pb::Organization {
            organization_id: new_id(),
            name: name.into(),
            ..Default::default()
        }
    }

    fn account(name: &str) -> pb::AgentAccount {
        pb::AgentAccount {
            account_id: new_id(),
            agent: "claude".into(),
            name: name.into(),
        }
    }

    #[test]
    fn e15_an_organization_with_no_account() {
        let store = store();
        let work = organization("Work");
        store.insert_organization(&work).expect("insert");
        assert_eq!(store.organization(&work.organization_id).expect("read"), Some(work));
    }

    #[test]
    fn e15_an_update_that_empties_the_list_of_accounts() {
        let store = store();
        let mut work = organization("Work");
        work.accounts = vec![account("Claude a"), account("Claude b")];
        store.insert_organization(&work).expect("insert");
        work.accounts.clear();
        store.update_organization(&work).expect("update");
        assert!(
            store
                .organization(&work.organization_id)
                .expect("read")
                .expect("one")
                .accounts
                .is_empty()
        );
    }

    #[test]
    fn e15_two_accounts_swap_their_places_in_one_update() {
        let store = store();
        let mut work = organization("Work");
        work.accounts = vec![account("First"), account("Second")];
        store.insert_organization(&work).expect("insert");
        work.accounts.swap(0, 1);
        store.update_organization(&work).expect("update");
        assert_eq!(store.organization(&work.organization_id).expect("read"), Some(work));
    }

    #[test]
    fn e15_count_start_of_a_text_that_is_not_a_number_is_corrupt() {
        let store = store();
        store.set_engine_value("starts", "many").expect("set");
        assert!(matches!(store.count_start(), Err(StoreError::Corrupt(_))));
    }

    #[test]
    fn e4509_a_failed_mode_reset_also_rolls_back_account_order() -> Result<()> {
        let store = store();
        let mut original = organization("Studio");
        original.accounts = vec![account("First"), account("Second")];
        store.insert_organization(&original)?;
        let mut moved = original.clone();
        moved.accounts.swap(0, 1);
        store.set_engine_value("choice", "original")?;
        store.conn().execute_batch(
            "CREATE TEMP TRIGGER reject_mode BEFORE UPDATE ON engine WHEN NEW.key = 'choice'
             BEGIN SELECT RAISE(ABORT, 'mode write failed'); END;",
        )?;
        let result = store.update_organization_and_mode(&moved, Some(("choice", "ordered")));
        assert!(matches!(result, Err(StoreError::Sql(_))));
        assert_eq!(store.organization(&original.organization_id)?, Some(original));
        assert_eq!(store.engine_value("choice")?.as_deref(), Some("original"));
        Ok(())
    }
}
