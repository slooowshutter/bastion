//! Card E1712. The table `test_answer`: the owner's answers to the test
//! items that an agent wrote in a workspace's `.context/review.json`
//! (CONTRACTS-17.md 7.4 rule 3, 7.5). Migration `0021_part17.sql` makes it.
//! An item with no row is OPEN, so OPEN is never stored.
//!
//! The rows of a workspace stay while it is archived and go when its row
//! goes (`remove_answers_of_gone_workspaces`).

use bastion_protocol::pb;
use rusqlite::params;

use crate::{Result, Store, StoreError};

/// One answer of the owner, as stored.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TestAnswerRow {
    pub workspace_id: String,
    pub item_id: String,
    /// WORKS, DOES_NOT_WORK or LATER.
    pub answer: pb::TestAnswer,
    /// The owner's note with DOES_NOT_WORK, else empty.
    pub note: String,
    /// The `title` and `url` of the item when it was answered: a WORKS
    /// answer holds while they stay the same.
    pub title: String,
    pub url: String,
    pub answered_ms: u64,
    /// With LATER: the item is hidden until then. Else 0.
    pub later_until_ms: u64,
}

impl Store {
    /// Every answer of a workspace, by item ID.
    pub fn test_answers(&self, workspace_id: &str) -> Result<Vec<TestAnswerRow>> {
        let mut statement = self.conn.prepare(
            "SELECT item_id, answer, note, title, url, answered_ms, later_until_ms
             FROM test_answer WHERE workspace_id = ?1 ORDER BY item_id",
        )?;
        let rows = statement.query_map([workspace_id], |row| {
            Ok((
                row.get::<_, String>(0)?,
                row.get::<_, i64>(1)?,
                row.get::<_, String>(2)?,
                row.get::<_, String>(3)?,
                row.get::<_, String>(4)?,
                row.get::<_, i64>(5)?,
                row.get::<_, i64>(6)?,
            ))
        })?;
        let mut answers = Vec::new();
        for row in rows {
            let (item_id, answer, note, title, url, answered_ms, later_until_ms) = row?;
            answers.push(TestAnswerRow {
                workspace_id: workspace_id.to_string(),
                answer: answer_of(answer)?,
                item_id,
                note,
                title,
                url,
                answered_ms: ms_of(answered_ms, "answered_ms")?,
                later_until_ms: ms_of(later_until_ms, "later_until_ms")?,
            });
        }
        Ok(answers)
    }

    /// Writes an answer in the place of the item's row, if any. OPEN and
    /// UNSPECIFIED are `Invalid`: OPEN is no row (`remove_test_answer`).
    pub fn set_test_answer(&self, row: &TestAnswerRow) -> Result<()> {
        if !matches!(
            row.answer,
            pb::TestAnswer::Works | pb::TestAnswer::DoesNotWork | pb::TestAnswer::Later
        ) {
            return Err(StoreError::Invalid(format!(
                "a stored answer is WORKS, DOES_NOT_WORK or LATER, not {:?}",
                row.answer
            )));
        }
        let ms = |value: u64, column: &str| {
            i64::try_from(value).map_err(|_| StoreError::Invalid(format!("test_answer.{column} does not fit: {value}")))
        };
        self.conn.execute(
            "INSERT INTO test_answer (workspace_id, item_id, answer, note, title, url, answered_ms, later_until_ms)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)
             ON CONFLICT (workspace_id, item_id) DO UPDATE SET
                 answer = excluded.answer, note = excluded.note, title = excluded.title, url = excluded.url,
                 answered_ms = excluded.answered_ms, later_until_ms = excluded.later_until_ms",
            params![
                row.workspace_id,
                row.item_id,
                row.answer as i32,
                row.note,
                row.title,
                row.url,
                ms(row.answered_ms, "answered_ms")?,
                ms(row.later_until_ms, "later_until_ms")?,
            ],
        )?;
        Ok(())
    }

    /// Takes the answer of an item back: the item is OPEN. No row is fine.
    pub fn remove_test_answer(&self, workspace_id: &str, item_id: &str) -> Result<()> {
        self.conn.execute(
            "DELETE FROM test_answer WHERE workspace_id = ?1 AND item_id = ?2",
            params![workspace_id, item_id],
        )?;
        Ok(())
    }

    /// Removes the answers of every workspace whose row is gone (a delete
    /// or a discard; an archived workspace keeps its row and its answers).
    /// The count of rows removed.
    pub fn remove_answers_of_gone_workspaces(&self) -> Result<usize> {
        Ok(self.conn.execute(
            "DELETE FROM test_answer WHERE workspace_id NOT IN (SELECT workspace_id FROM workspace)",
            [],
        )?)
    }
}

/// The answer of a stored number. Only the three of `set_test_answer` are written.
fn answer_of(value: i64) -> Result<pb::TestAnswer> {
    match i32::try_from(value).ok().and_then(|value| pb::TestAnswer::try_from(value).ok()) {
        Some(answer @ (pb::TestAnswer::Works | pb::TestAnswer::DoesNotWork | pb::TestAnswer::Later)) => Ok(answer),
        _ => Err(StoreError::Corrupt(format!("the test answer {value}"))),
    }
}

fn ms_of(value: i64, column: &str) -> Result<u64> {
    u64::try_from(value).map_err(|_| StoreError::Corrupt(format!("test_answer.{column} is below 0: {value}")))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn store() -> Store {
        Store::open_in_memory(1_000).expect("store in memory")
    }

    fn row(workspace_id: &str, item_id: &str, answer: pb::TestAnswer) -> TestAnswerRow {
        TestAnswerRow {
            workspace_id: workspace_id.to_string(),
            item_id: item_id.to_string(),
            answer,
            note: String::new(),
            title: "Test the sign-up form".to_string(),
            url: "/signup".to_string(),
            answered_ms: 2_000,
            later_until_ms: 0,
        }
    }

    fn workspace(store: &Store, workspace_id: &str) {
        store
            .conn
            .execute_batch(&format!(
                "INSERT INTO project (project_id, organization_id, name, kind, main_path, base_branch,
                                      copy_list, shared_folders, rebuildable, created_ms)
                 SELECT 'p', organization_id, 'alpha', 'git', '/x', 'main', '[]', '[]', '[]', 1
                 FROM organization LIMIT 1
                 ON CONFLICT DO NOTHING;
                 INSERT INTO workspace (workspace_id, project_id, name, state, created_ms)
                 VALUES ('{workspace_id}', 'p', '{workspace_id}', 2, 1);"
            ))
            .expect("a workspace");
    }

    #[test]
    fn e1712_no_row_is_open_and_an_answer_is_written_and_replaced() {
        let store = store();
        assert!(store.test_answers("w").expect("read").is_empty());
        store.set_test_answer(&row("w", "signup", pb::TestAnswer::Works)).expect("works");
        let mut broken = row("w", "signup", pb::TestAnswer::DoesNotWork);
        broken.note = "The button does nothing".to_string();
        broken.answered_ms = 3_000;
        store.set_test_answer(&broken).expect("does not work");
        let mut later = row("w", "login", pb::TestAnswer::Later);
        later.later_until_ms = 9_000;
        store.set_test_answer(&later).expect("later");
        store
            .set_test_answer(&row("v", "signup", pb::TestAnswer::Works))
            .expect("another workspace");
        assert_eq!(store.test_answers("w").expect("read"), [later, broken]);
        store.remove_test_answer("w", "signup").expect("take back");
        store.remove_test_answer("w", "never").expect("no row is fine");
        assert_eq!(store.test_answers("w").expect("read").len(), 1);
        assert_eq!(store.test_answers("v").expect("read").len(), 1);
    }

    #[test]
    fn e1712_open_and_unspecified_are_not_stored() {
        let store = store();
        for answer in [pb::TestAnswer::Open, pb::TestAnswer::Unspecified] {
            assert!(matches!(store.set_test_answer(&row("w", "x", answer)), Err(StoreError::Invalid(_))));
        }
        assert!(store.test_answers("w").expect("read").is_empty());
    }

    #[test]
    fn e1712_the_answers_of_a_gone_workspace_are_removed() {
        let store = store();
        workspace(&store, "kept");
        store.set_test_answer(&row("kept", "a", pb::TestAnswer::Works)).expect("kept");
        store.set_test_answer(&row("gone", "a", pb::TestAnswer::Works)).expect("gone");
        store.set_test_answer(&row("gone", "b", pb::TestAnswer::Later)).expect("gone");
        assert_eq!(store.remove_answers_of_gone_workspaces().expect("sweep"), 2);
        assert_eq!(store.test_answers("kept").expect("read").len(), 1);
        assert!(store.test_answers("gone").expect("read").is_empty());
    }
}
