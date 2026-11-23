//! Card E1202. The table `agent_server_choice`: the servers that the owner
//! turned off or back on in Bastion, for each agent entry, for every
//! account of it (CONTRACTS-12.md 9.4): a chat can move to another account
//! by itself, and a server turned off stays off there. Migration
//! `0011_part12_servers.sql` makes it; its `account` column is always
//! written `""`.
//!
//! The checks of a name are the engine's; the store keeps what it is given.

use std::collections::BTreeMap;

use rusqlite::params;

use crate::{Result, Store, StoreError};

impl Store {
    /// Writes the choice for one server of an agent entry: `off` true when
    /// the owner turned it off, false when he turned it back on. A row
    /// turned back on is kept (9.4): the start of a chat turns it on again
    /// in a folder where the agent saved it off.
    pub fn set_server_choice(&self, agent: &str, server: &str, off: bool, now_ms: u64) -> Result<()> {
        let changed_ms = i64::try_from(now_ms).map_err(|_| StoreError::Invalid(format!("changed_ms does not fit: {now_ms}")))?;
        self.conn.execute(
            "INSERT INTO agent_server_choice (agent, account, server, off, changed_ms) VALUES (?1, '', ?2, ?3, ?4)
             ON CONFLICT (agent, account, server) DO UPDATE SET off = excluded.off, changed_ms = excluded.changed_ms",
            params![agent, server, off, changed_ms],
        )?;
        Ok(())
    }

    /// Every choice of an agent entry, by server name: each name once, with
    /// `true` when it is off. A row written for one account before 9.4 held
    /// for every account still counts: the newest row of a name wins, and
    /// of two rows of the same moment the one that is off.
    pub fn server_choices(&self, agent: &str) -> Result<Vec<(String, bool)>> {
        let mut statement = self
            .conn
            .prepare("SELECT server, off FROM agent_server_choice WHERE agent = ?1 ORDER BY server, changed_ms, off")?;
        let rows = statement.query_map(params![agent], |row| Ok((row.get::<_, String>(0)?, row.get::<_, bool>(1)?)))?;
        let mut choices = BTreeMap::new();
        for row in rows {
            let (server, off) = row?;
            choices.insert(server, off);
        }
        Ok(choices.into_iter().collect())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Since card E1203c a choice holds for every account of the agent
    /// (9.4): the account is no key any more.
    #[test]
    fn e1202_a_choice_is_kept_for_each_agent_account_and_server() {
        let store = Store::open_in_memory(1_000).expect("store");
        store.set_server_choice("claude", "pencil", true, 2_000).expect("off");
        store.set_server_choice("claude", "gmail", true, 2_000).expect("off");
        store.set_server_choice("codex", "pencil", true, 2_000).expect("off");
        // Turned back on: the row stays, with `off` false.
        store.set_server_choice("claude", "pencil", false, 3_000).expect("on");
        assert_eq!(
            store.server_choices("claude").expect("read"),
            vec![("gmail".to_string(), true), ("pencil".to_string(), false)]
        );
        assert_eq!(store.server_choices("codex").expect("read"), vec![("pencil".to_string(), true)]);
        assert!(store.server_choices("opencode").expect("read").is_empty());
    }

    /// CONTRACTS-12.md 9.4 (card E1203c): one row for every account, whose
    /// `account` is `""`.
    #[test]
    fn e1203_a_choice_is_written_for_every_account() {
        let store = Store::open_in_memory(1_000).expect("store");
        store.set_server_choice("claude", "pencil", true, 2_000).expect("off");
        store.set_server_choice("claude", "pencil", false, 3_000).expect("on");
        let rows: Vec<(String, bool)> = store
            .conn
            .prepare("SELECT account, off FROM agent_server_choice")
            .expect("prepare")
            .query_map([], |row| Ok((row.get(0)?, row.get(1)?)))
            .expect("query")
            .collect::<rusqlite::Result<_>>()
            .expect("rows");
        assert_eq!(rows, vec![(String::new(), false)]);
    }

    /// A row of one account, written before 9.4 held for every account,
    /// still counts for the agent: the newest row of a name wins, and of
    /// two of the same moment the one that is off.
    #[test]
    fn e1203_a_row_of_one_account_still_counts_and_the_newest_wins() {
        let store = Store::open_in_memory(1_000).expect("store");
        let old = |account: &str, server: &str, off: bool, changed_ms: i64| {
            store
                .conn
                .execute(
                    "INSERT INTO agent_server_choice (agent, account, server, off, changed_ms) VALUES ('claude', ?1, ?2, ?3, ?4)",
                    params![account, server, off, changed_ms],
                )
                .expect("an old row");
        };
        old("b", "pencil", true, 2_000);
        old("c", "notion", true, 2_000);
        old("a", "gmail", false, 2_000);
        old("b", "gmail", true, 2_000);
        assert_eq!(
            store.server_choices("claude").expect("read"),
            vec![
                ("gmail".to_string(), true),
                ("notion".to_string(), true),
                ("pencil".to_string(), true)
            ]
        );
        store.set_server_choice("claude", "pencil", false, 3_000).expect("on");
        assert_eq!(
            store.server_choices("claude").expect("read")[2],
            ("pencil".to_string(), false),
            "the newest wins"
        );
    }
}
