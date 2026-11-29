//! Card E1203. The table `agent_approval_mode`: the approval mode of each
//! agent entry (CONTRACTS-12.md 9.6). Migration `0012_part12_modes.sql`
//! makes it. No row is `AUTO`.
//!
//! The store does not check that the agent entry exists: the engine does
//! (`set_approval_mode` answers `NOT_FOUND`).

use std::collections::HashMap;

use bastion_protocol::pb;
use rusqlite::{OptionalExtension, params};

use crate::{Result, Store, StoreError};

impl Store {
    /// The mode of an agent entry: its row, else `AUTO`.
    pub fn approval_mode(&self, agent: &str) -> Result<pb::ApprovalMode> {
        let text: Option<String> = self
            .conn
            .query_row("SELECT mode FROM agent_approval_mode WHERE agent = ?1", [agent], |row| row.get(0))
            .optional()?;
        text.map_or(Ok(pb::ApprovalMode::Auto), |text| mode_of(&text))
    }

    /// Every row: the mode of each agent entry that has one.
    pub fn approval_modes(&self) -> Result<HashMap<String, pb::ApprovalMode>> {
        let mut statement = self.conn.prepare("SELECT agent, mode FROM agent_approval_mode")?;
        let rows = statement.query_map([], |row| Ok((row.get::<_, String>(0)?, row.get::<_, String>(1)?)))?;
        let mut modes = HashMap::new();
        for row in rows {
            let (agent, text) = row?;
            modes.insert(agent, mode_of(&text)?);
        }
        Ok(modes)
    }

    /// Writes the mode of an agent entry, in the place of its row if any.
    /// `UNSPECIFIED` is `Invalid`.
    pub fn set_approval_mode(&self, agent: &str, mode: pb::ApprovalMode, changed_ms: u64) -> Result<()> {
        let text = match mode {
            pb::ApprovalMode::Auto => "auto",
            pb::ApprovalMode::Ask => "ask",
            pb::ApprovalMode::Unspecified => return Err(StoreError::Invalid("an approval mode is AUTO or ASK".to_string())),
        };
        let changed_ms = i64::try_from(changed_ms).map_err(|_| StoreError::Invalid(format!("changed_ms does not fit: {changed_ms}")))?;
        self.conn.execute(
            "INSERT INTO agent_approval_mode (agent, mode, changed_ms) VALUES (?1, ?2, ?3)
             ON CONFLICT (agent) DO UPDATE SET mode = excluded.mode, changed_ms = excluded.changed_ms",
            params![agent, text, changed_ms],
        )?;
        Ok(())
    }
}

/// The mode of a stored text. The `CHECK` of the table allows only these two.
fn mode_of(text: &str) -> Result<pb::ApprovalMode> {
    match text {
        "auto" => Ok(pb::ApprovalMode::Auto),
        "ask" => Ok(pb::ApprovalMode::Ask),
        other => Err(StoreError::Corrupt(format!("the approval mode {other:?}"))),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn store() -> Store {
        Store::open_in_memory(1_000).expect("store in memory")
    }

    #[test]
    fn e1203_no_row_is_auto() {
        let store = store();
        assert_eq!(store.approval_mode("codex").expect("mode"), pb::ApprovalMode::Auto);
        assert!(store.approval_modes().expect("modes").is_empty());
    }

    #[test]
    fn e1203_a_mode_is_written_and_replaced() {
        let store = store();
        store.set_approval_mode("codex", pb::ApprovalMode::Ask, 2_000).expect("ask");
        assert_eq!(store.approval_mode("codex").expect("mode"), pb::ApprovalMode::Ask);
        assert_eq!(store.approval_mode("opencode").expect("mode"), pb::ApprovalMode::Auto);
        store.set_approval_mode("codex", pb::ApprovalMode::Auto, 3_000).expect("auto");
        assert_eq!(store.approval_mode("codex").expect("mode"), pb::ApprovalMode::Auto);
        store.set_approval_mode("opencode", pb::ApprovalMode::Ask, 4_000).expect("ask");
        let modes = store.approval_modes().expect("modes");
        assert_eq!(modes.len(), 2);
        assert_eq!(modes["codex"], pb::ApprovalMode::Auto);
        assert_eq!(modes["opencode"], pb::ApprovalMode::Ask);
    }

    #[test]
    fn e1203_unspecified_is_refused() {
        let store = store();
        assert!(matches!(
            store.set_approval_mode("codex", pb::ApprovalMode::Unspecified, 2_000),
            Err(StoreError::Invalid(_))
        ));
        assert!(store.approval_modes().expect("modes").is_empty());
    }
}
