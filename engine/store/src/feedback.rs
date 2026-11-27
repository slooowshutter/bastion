//! Card E1001. The table `feedback`: what the agents of the chats send with
//! the hub tool `send_feedback` (CONTRACTS-10.md 2.1, 2.2, section 3).
//! Migration `0008_part10.sql` makes it.
//!
//! The columns `kind` and `state` hold the names of the schema
//! (`missing_tool`, `bad_design`, `error`; `new`, `accepted`, `dropped`);
//! a row holds the enums. `UNSPECIFIED` is never stored.

use pitwall_core::limits::{FEEDBACK_LIST_MAX, FEEDBACK_PER_HOUR};
use pitwall_protocol::pb;
use rusqlite::{OptionalExtension, params};

use crate::{Result, Store, StoreError};

/// The 60 minutes of `FEEDBACK_PER_HOUR` (CONTRACTS-10.md section 3), in
/// milliseconds.
const HOUR_MS: i64 = 3_600_000;

/// The columns of a feedback, in the order of `read_feedback`.
const COLUMNS: &str = "feedback_id, kind, title, details, state, chat_id, workspace_id, project_id, agent, model, created_ms";

impl Store {
    /// Adds `feedback`, unless its chat already sent `FEEDBACK_PER_HOUR` in
    /// the 60 minutes before its `created_ms`: then nothing is stored and
    /// the answer is false (section 3). The count and the write are one
    /// transaction, so two calls of one chat cannot both pass the count.
    /// `StoreError::Invalid` for a kind or a state `UNSPECIFIED`.
    pub fn add_feedback(&self, feedback: &pb::Feedback) -> Result<bool> {
        let kind = kind_name(feedback.kind())?;
        let state = state_name(feedback.state())?;
        let tx = self.conn.unchecked_transaction()?;
        let sent: i64 = tx.query_row(
            "SELECT COUNT(*) FROM feedback WHERE chat_id = ?1 AND created_ms > ?2",
            params![feedback.chat_id, feedback.created_ms.saturating_sub(HOUR_MS)],
            |row| row.get(0),
        )?;
        if sent >= FEEDBACK_PER_HOUR as i64 {
            return Ok(false);
        }
        tx.execute(
            "INSERT INTO feedback (feedback_id, kind, title, details, state, chat_id, workspace_id, project_id, agent, model, created_ms)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11)",
            params![
                feedback.feedback_id,
                kind,
                feedback.title,
                feedback.details,
                state,
                feedback.chat_id,
                feedback.workspace_id,
                feedback.project_id,
                feedback.agent,
                feedback.model,
                feedback.created_ms
            ],
        )?;
        tx.commit()?;
        Ok(true)
    }

    /// Every feedback, newest first by `created_ms`, then by `feedback_id`;
    /// at most `FEEDBACK_LIST_MAX`. A row with a kind or a state that the
    /// schema does not allow is `StoreError::Corrupt`.
    pub fn list_feedback(&self) -> Result<Vec<pb::Feedback>> {
        let mut statement = self.conn.prepare(&format!(
            "SELECT {COLUMNS} FROM feedback ORDER BY created_ms DESC, feedback_id DESC LIMIT ?1"
        ))?;
        let rows = statement
            .query_map([FEEDBACK_LIST_MAX as i64], read_feedback)?
            .collect::<std::result::Result<Vec<_>, _>>()?;
        rows.into_iter().collect()
    }

    /// One feedback. `None`: no such feedback.
    pub fn feedback(&self, feedback_id: &str) -> Result<Option<pb::Feedback>> {
        self.conn
            .query_row(
                &format!("SELECT {COLUMNS} FROM feedback WHERE feedback_id = ?1"),
                [feedback_id],
                read_feedback,
            )
            .optional()?
            .transpose()
    }

    /// Moves one feedback to `state`, from any state, and answers it.
    /// `StoreError::Invalid` for `UNSPECIFIED`, `StoreError::NotFound` for no
    /// such feedback.
    pub fn update_feedback(&self, feedback_id: &str, state: pb::FeedbackState) -> Result<pb::Feedback> {
        let name = state_name(state)?;
        let changed = self
            .conn
            .execute("UPDATE feedback SET state = ?2 WHERE feedback_id = ?1", params![feedback_id, name])?;
        if changed == 0 {
            return Err(StoreError::NotFound(format!("feedback {feedback_id}")));
        }
        self.feedback(feedback_id)?
            .ok_or_else(|| StoreError::NotFound(format!("feedback {feedback_id}")))
    }
}

/// The stored name of a kind.
fn kind_name(kind: pb::FeedbackKind) -> Result<&'static str> {
    match kind {
        pb::FeedbackKind::MissingTool => Ok("missing_tool"),
        pb::FeedbackKind::BadDesign => Ok("bad_design"),
        pb::FeedbackKind::Error => Ok("error"),
        pb::FeedbackKind::Unspecified => Err(StoreError::Invalid("a feedback kind is not UNSPECIFIED".into())),
    }
}

/// The stored name of a state.
fn state_name(state: pb::FeedbackState) -> Result<&'static str> {
    match state {
        pb::FeedbackState::New => Ok("new"),
        pb::FeedbackState::Accepted => Ok("accepted"),
        pb::FeedbackState::Dropped => Ok("dropped"),
        pb::FeedbackState::Unspecified => Err(StoreError::Invalid("a feedback state is not UNSPECIFIED".into())),
    }
}

/// One row of `COLUMNS`. The outer error is SQLite's; the inner one a value
/// that the schema does not allow.
fn read_feedback(row: &rusqlite::Row<'_>) -> rusqlite::Result<Result<pb::Feedback>> {
    let feedback_id: String = row.get(0)?;
    let kind: String = row.get(1)?;
    let state: String = row.get(4)?;
    let kind = match kind.as_str() {
        "missing_tool" => pb::FeedbackKind::MissingTool,
        "bad_design" => pb::FeedbackKind::BadDesign,
        "error" => pb::FeedbackKind::Error,
        other => return Ok(Err(StoreError::Corrupt(format!("feedback {feedback_id}: the kind {other}")))),
    };
    let state = match state.as_str() {
        "new" => pb::FeedbackState::New,
        "accepted" => pb::FeedbackState::Accepted,
        "dropped" => pb::FeedbackState::Dropped,
        other => return Ok(Err(StoreError::Corrupt(format!("feedback {feedback_id}: the state {other}")))),
    };
    Ok(Ok(pb::Feedback {
        feedback_id,
        kind: kind as i32,
        title: row.get(2)?,
        details: row.get(3)?,
        state: state as i32,
        chat_id: row.get(5)?,
        workspace_id: row.get(6)?,
        project_id: row.get(7)?,
        agent: row.get(8)?,
        model: row.get(9)?,
        created_ms: row.get(10)?,
    }))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn feedback(feedback_id: &str, chat_id: &str, created_ms: i64) -> pb::Feedback {
        pb::Feedback {
            feedback_id: feedback_id.into(),
            kind: pb::FeedbackKind::MissingTool as i32,
            title: "No tool to read a PDF".into(),
            details: "I tried to read the spec.".into(),
            state: pb::FeedbackState::New as i32,
            chat_id: chat_id.into(),
            workspace_id: "ws".into(),
            project_id: "p".into(),
            agent: "claude".into(),
            model: "opus".into(),
            created_ms,
        }
    }

    #[test]
    fn e1001_a_chat_sends_at_most_its_count_in_an_hour() {
        let store = Store::open_in_memory(1).expect("store");
        let start = 10 * HOUR_MS;
        for n in 0..FEEDBACK_PER_HOUR {
            assert!(
                store
                    .add_feedback(&feedback(&format!("f{n}"), "c1", start + n as i64))
                    .expect("add")
            );
        }
        let later = start + HOUR_MS - 1;
        assert!(!store.add_feedback(&feedback("over", "c1", later)).expect("add"));
        assert_eq!(store.feedback("over").expect("read"), None);
        // Another chat has its own count.
        assert!(store.add_feedback(&feedback("other", "c2", later)).expect("add"));
        // An hour after the first, that one no longer counts.
        assert!(store.add_feedback(&feedback("next", "c1", start + HOUR_MS)).expect("add"));
        assert!(!store.add_feedback(&feedback("again", "c1", start + HOUR_MS)).expect("add"));
    }

    #[test]
    fn e1001_the_list_is_newest_first_and_an_update_moves_the_state() {
        let store = Store::open_in_memory(1).expect("store");
        for (id, created) in [("a", 5), ("b", 7), ("c", 6)] {
            assert!(store.add_feedback(&feedback(id, id, created)).expect("add"));
        }
        let ids: Vec<String> = store.list_feedback().expect("list").into_iter().map(|f| f.feedback_id).collect();
        assert_eq!(ids, ["b", "c", "a"]);

        let accepted = store.update_feedback("c", pb::FeedbackState::Accepted).expect("update");
        assert_eq!(accepted.state(), pb::FeedbackState::Accepted);
        assert_eq!(accepted.title, "No tool to read a PDF");
        let back = store.update_feedback("c", pb::FeedbackState::New).expect("update");
        assert_eq!(back.state(), pb::FeedbackState::New);
        assert!(matches!(
            store.update_feedback("nope", pb::FeedbackState::Dropped),
            Err(StoreError::NotFound(_))
        ));
        assert!(matches!(
            store.update_feedback("c", pb::FeedbackState::Unspecified),
            Err(StoreError::Invalid(_))
        ));
    }
}
