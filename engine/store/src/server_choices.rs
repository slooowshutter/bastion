//! Card E1202. The table `agent_server_choice`: the servers that the owner
//! turned off or back on in Bastion, for each agent entry and account
//! (CONTRACTS-12.md 9.4). Migration `0011_part12_servers.sql` makes it.
//!
//! The checks of a name are the engine's; the store keeps what it is given.

use rusqlite::params;

use crate::{Result, Store, StoreError};

impl Store {
    /// Writes the choice for one server of an agent entry and an account:
    /// `off` true when the owner turned it off, false when he turned it back
    /// on. A row turned back on is kept (9.4): the start of a chat turns it on
    /// again in a folder where the agent saved it off.
    pub fn set_server_choice(&self, agent: &str, account: &str, server: &str, off: bool, now_ms: u64) -> Result<()> {
        let changed_ms = i64::try_from(now_ms).map_err(|_| StoreError::Invalid(format!("changed_ms does not fit: {now_ms}")))?;
        self.conn.execute(
            "INSERT INTO agent_server_choice (agent, account, server, off, changed_ms) VALUES (?1, ?2, ?3, ?4, ?5)
             ON CONFLICT (agent, account, server) DO UPDATE SET off = excluded.off, changed_ms = excluded.changed_ms",
            params![agent, account, server, off, changed_ms],
        )?;
        Ok(())
    }

    /// Every choice of an agent entry and an account, by server name: each
    /// name with `true` when it is off.
    pub fn server_choices(&self, agent: &str, account: &str) -> Result<Vec<(String, bool)>> {
        let mut statement = self
            .conn
            .prepare("SELECT server, off FROM agent_server_choice WHERE agent = ?1 AND account = ?2 ORDER BY server")?;
        let rows = statement.query_map(params![agent, account], |row| {
            Ok((row.get::<_, String>(0)?, row.get::<_, bool>(1)?))
        })?;
        Ok(rows.collect::<rusqlite::Result<Vec<_>>>()?)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn e1202_a_choice_is_kept_for_each_agent_account_and_server() {
        let store = Store::open_in_memory(1_000).expect("store");
        store.set_server_choice("claude", "a", "pencil", true, 2_000).expect("off");
        store.set_server_choice("claude", "a", "gmail", true, 2_000).expect("off");
        store.set_server_choice("claude", "b", "pencil", true, 2_000).expect("off");
        store.set_server_choice("codex", "a", "pencil", true, 2_000).expect("off");
        // Turned back on: the row stays, with `off` false.
        store.set_server_choice("claude", "a", "pencil", false, 3_000).expect("on");
        assert_eq!(
            store.server_choices("claude", "a").expect("read"),
            vec![("gmail".to_string(), true), ("pencil".to_string(), false)]
        );
        assert_eq!(
            store.server_choices("claude", "b").expect("read"),
            vec![("pencil".to_string(), true)]
        );
        assert_eq!(
            store.server_choices("codex", "a").expect("read"),
            vec![("pencil".to_string(), true)]
        );
        assert!(store.server_choices("opencode", "a").expect("read").is_empty());
    }
}
