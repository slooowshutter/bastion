//! The lead's. The tables `chat`, `chat_turn`, `chat_prompt` and
//! `checkpoint` (CONTRACTS-3.md sections 3.1, 9 and 10).
//!
//! A `ChatRow` holds what the store keeps of a chat. The state of its
//! session and its pending approvals live in the engine, not here. A place
//! in the journal of a chat is a segment and an offset: "at or after a
//! place" means a later segment, or the same segment and the same or a
//! higher offset.

use bastion_protocol::pb;
use rusqlite::{OptionalExtension, params};

use crate::{Result, Store, StoreError};

pub(crate) const FAILURE_PREFIX: &str = "failure_set_aside:";

/// One row of `chat`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ChatRow {
    pub chat_id: String,
    pub workspace_id: String,
    /// `claude` in part 3.
    pub agent: String,
    /// The alias of the account, for example `a`.
    pub account: String,
    pub title: String,
    /// Empty: the default of the agent.
    pub model: String,
    pub effort: String,
    /// Empty until the first `init` frame of the agent.
    pub native_session_id: String,
    /// The sequence number of the newest stored event. 0: none yet.
    pub last_seq: u64,
    /// How many times the journal lost its end at an open (section 6.5).
    pub cuts: u32,
    pub created_ms: u64,
    /// The time of the newest record of the journal.
    pub active_ms: u64,
}

/// One row of `chat_turn`: where a turn starts in the journal of its chat.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ChatTurnRow {
    pub chat_id: String,
    /// From 1.
    pub turn_no: u32,
    pub turn_id: String,
    /// The sequence number of the first stored event of the turn.
    pub first_seq: u64,
    /// The place of the `turn` note.
    pub segment: u32,
    pub offset: u64,
    pub decoder_version: u32,
    /// The state of the decoder before the `turn` note.
    pub decoder_state: String,
}

/// One row of `chat_prompt`: a prompt that the engine accepted.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ChatPromptRow {
    pub chat_id: String,
    pub prompt_id: String,
    /// `Accepted`, `Delivered` or `Cancelled`.
    pub state: pb::PromptState,
    /// The place of the `prompt` note.
    pub segment: u32,
    pub offset: u64,
    pub accepted_ms: u64,
    /// Part 30 (CONTRACTS-30.md 2.1): who wrote the prompt. Empty: the
    /// owner. `chief` or `bastion` else.
    pub author: String,
}

/// One row of `checkpoint`.
#[derive(Debug, Clone, PartialEq)]
pub struct CheckpointRow {
    pub workspace_id: String,
    /// From 1.
    pub n: u32,
    pub commit_id: String,
    /// The commit that `HEAD` named when the checkpoint was made.
    pub head_id: String,
    pub branch: String,
    pub kind: pb::CheckpointKind,
    /// Empty: a checkpoint of no turn.
    pub turn_id: String,
    pub created_ms: u64,
    pub skipped: Vec<pb::SkippedFile>,
}

/// The capabilities of a chat of kind `claude`, in the order of the table of
/// CONTRACTS-5.md 3.6. A chat row of part 3 gets them (section 21 rule 3).
/// `model_list` since 25 Nov 2026: the host holds Claude's model list.
pub const CLAUDE_CAPABILITIES: [&str; 6] = ["images", "model_list", "effort", "deny_message", "account", "limits"];

/// A list of texts as the JSON text of its column.
pub(crate) fn list_text(list: &[String]) -> String {
    serde_json::Value::from(list.to_vec()).to_string()
}

/// The JSON list of texts of a column. `Corrupt`, naming the column, for
/// anything else.
pub(crate) fn list_of(text: &str, column: &str) -> Result<Vec<String>> {
    serde_json::from_str(text).map_err(|error| StoreError::Corrupt(format!("{column} is no list of texts: {error}")))
}

const CHAT_COLUMNS: &str = "chat_id, workspace_id, agent, account, title, model, effort, \
     native_session_id, last_seq, cuts, created_ms, active_ms";

const PROMPT_COLUMNS: &str = "chat_id, prompt_id, state, segment, \"offset\", accepted_ms, author";

const TURN_COLUMNS: &str = "chat_id, turn_no, turn_id, first_seq, segment, \"offset\", decoder_version, decoder_state";

const CHECKPOINT_COLUMNS: &str = "workspace_id, n, commit_id, head_id, branch, kind, turn_id, created_ms, skipped";

fn u64_of(value: i64, column: &str) -> Result<u64> {
    u64::try_from(value).map_err(|_| StoreError::Corrupt(format!("{column} does not fit a u64: {value}")))
}

fn u32_of(value: i64, column: &str) -> Result<u32> {
    u32::try_from(value).map_err(|_| StoreError::Corrupt(format!("{column} does not fit a u32: {value}")))
}

fn i64_of(value: u64, what: &str) -> Result<i64> {
    i64::try_from(value).map_err(|_| StoreError::Corrupt(format!("{what} does not fit an integer: {value}")))
}

/// `Exists` for a primary key that is taken, `NotFound` for a row that the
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

fn chat_of(row: &rusqlite::Row<'_>) -> Result<ChatRow> {
    let last_seq: i64 = row.get("last_seq")?;
    let cuts: i64 = row.get("cuts")?;
    let created_ms: i64 = row.get("created_ms")?;
    let active_ms: i64 = row.get("active_ms")?;
    Ok(ChatRow {
        chat_id: row.get("chat_id")?,
        workspace_id: row.get("workspace_id")?,
        agent: row.get("agent")?,
        account: row.get("account")?,
        title: row.get("title")?,
        model: row.get("model")?,
        effort: row.get("effort")?,
        native_session_id: row.get("native_session_id")?,
        last_seq: u64_of(last_seq, "last_seq")?,
        cuts: u32_of(cuts, "cuts")?,
        created_ms: u64_of(created_ms, "created_ms")?,
        active_ms: u64_of(active_ms, "active_ms")?,
    })
}

fn turn_of(row: &rusqlite::Row<'_>) -> Result<ChatTurnRow> {
    let turn_no: i64 = row.get("turn_no")?;
    let first_seq: i64 = row.get("first_seq")?;
    let segment: i64 = row.get("segment")?;
    let offset: i64 = row.get("offset")?;
    let decoder_version: i64 = row.get("decoder_version")?;
    Ok(ChatTurnRow {
        chat_id: row.get("chat_id")?,
        turn_no: u32_of(turn_no, "turn_no")?,
        turn_id: row.get("turn_id")?,
        first_seq: u64_of(first_seq, "first_seq")?,
        segment: u32_of(segment, "segment")?,
        offset: u64_of(offset, "offset")?,
        decoder_version: u32_of(decoder_version, "decoder_version")?,
        decoder_state: row.get("decoder_state")?,
    })
}

/// The word of a prompt state in the column `chat_prompt.state`.
fn prompt_state_text(state: pb::PromptState) -> Result<&'static str> {
    match state {
        pb::PromptState::Accepted => Ok("accepted"),
        pb::PromptState::Delivered => Ok("delivered"),
        pb::PromptState::Cancelled => Ok("cancelled"),
        pb::PromptState::Unspecified => Err(StoreError::Corrupt("a prompt needs a state".to_string())),
    }
}

fn prompt_of(row: &rusqlite::Row<'_>) -> Result<ChatPromptRow> {
    let state: String = row.get("state")?;
    let segment: i64 = row.get("segment")?;
    let offset: i64 = row.get("offset")?;
    let accepted_ms: i64 = row.get("accepted_ms")?;
    let state = match state.as_str() {
        "accepted" => pb::PromptState::Accepted,
        "delivered" => pb::PromptState::Delivered,
        "cancelled" => pb::PromptState::Cancelled,
        other => return Err(StoreError::Corrupt(format!("state is no prompt state: {other}"))),
    };
    Ok(ChatPromptRow {
        chat_id: row.get("chat_id")?,
        prompt_id: row.get("prompt_id")?,
        state,
        segment: u32_of(segment, "segment")?,
        offset: u64_of(offset, "offset")?,
        accepted_ms: u64_of(accepted_ms, "accepted_ms")?,
        author: row.get("author")?,
    })
}

/// The column `skipped`: a JSON array of `{"path": text, "bytes": number}`.
fn skipped_text(skipped: &[pb::SkippedFile]) -> String {
    let list: Vec<serde_json::Value> = skipped
        .iter()
        .map(|file| serde_json::json!({ "path": file.path, "bytes": file.bytes }))
        .collect();
    serde_json::Value::Array(list).to_string()
}

fn skipped_of(text: &str) -> Result<Vec<pb::SkippedFile>> {
    let corrupt = |what: &str| StoreError::Corrupt(format!("skipped: {what}"));
    let value: serde_json::Value = serde_json::from_str(text).map_err(|error| corrupt(&error.to_string()))?;
    let list = value.as_array().ok_or_else(|| corrupt("not a list"))?;
    list.iter()
        .map(|entry| {
            let path = entry.get("path").and_then(|path| path.as_str());
            let bytes = entry.get("bytes").and_then(|bytes| bytes.as_u64());
            match (path, bytes) {
                (Some(path), Some(bytes)) => Ok(pb::SkippedFile {
                    path: path.to_string(),
                    bytes,
                }),
                _ => Err(corrupt("an entry with no path or no bytes")),
            }
        })
        .collect()
}

fn checkpoint_of(row: &rusqlite::Row<'_>) -> Result<CheckpointRow> {
    let n: i64 = row.get("n")?;
    let kind: i64 = row.get("kind")?;
    let created_ms: i64 = row.get("created_ms")?;
    let skipped: String = row.get("skipped")?;
    let kind = i32::try_from(kind)
        .ok()
        .and_then(|kind| pb::CheckpointKind::try_from(kind).ok())
        .ok_or_else(|| StoreError::Corrupt(format!("kind is no checkpoint kind: {kind}")))?;
    Ok(CheckpointRow {
        workspace_id: row.get("workspace_id")?,
        n: u32_of(n, "n")?,
        commit_id: row.get("commit_id")?,
        head_id: row.get("head_id")?,
        branch: row.get("branch")?,
        kind,
        turn_id: row.get("turn_id")?,
        created_ms: u64_of(created_ms, "created_ms")?,
        skipped: skipped_of(&skipped)?,
    })
}

impl Store {
    fn failure_identity(&self, chat: &ChatRow, turn_no: u32, outcome: &pb::ChatTurnOutcome) -> Result<Option<String>> {
        let Some(turn) = self.newest_chat_turn(&chat.chat_id)? else {
            return Ok(None);
        };
        if turn_no == 0
            || turn.turn_no != turn_no
            || !bastion_protocol::ids::is_valid_id(&turn.turn_id)
            || outcome.status() != pb::TurnStatus::Failed
            || outcome.completed_ms < chat.created_ms
            || outcome.completed_ms > chat.active_ms
            || outcome.seq <= turn.first_seq
            || outcome.seq > chat.last_seq
        {
            return Ok(None);
        }
        Ok(Some(format!(
            "{}:{}:{}:{}:{}:{}",
            chat.workspace_id, chat.created_ms, chat.cuts, turn.turn_id, outcome.seq, outcome.completed_ms
        )))
    }

    /// The matching turn must still be the last one after any journal repair.
    pub fn failure_is_set_aside(&self, chat: &ChatRow, turn_no: u32, outcome: &pb::ChatTurnOutcome) -> Result<bool> {
        let Some(value) = self.engine_value(&format!("{FAILURE_PREFIX}{}", chat.chat_id))? else {
            return Ok(false);
        };
        Ok(self.failure_identity(chat, turn_no, outcome)?.as_ref() == Some(&value))
    }

    /// Called only under the chat lock, with the host's own completed turn.
    pub fn set_failure_aside(&self, chat: &ChatRow, turn_no: u32, outcome: &pb::ChatTurnOutcome) -> Result<()> {
        let tx = rusqlite::Transaction::new_unchecked(self.conn(), rusqlite::TransactionBehavior::Immediate)?;
        let workspace = self
            .workspace(&chat.workspace_id)?
            .ok_or_else(|| StoreError::NotFound(chat.workspace_id.clone()))?;
        if workspace.state() != pb::WorkspaceState::Ready
            || workspace.archived_ms != 0
            || workspace.error.is_some()
            || !workspace.move_id.is_empty()
            || workspace.moved_ms != 0
            || !workspace.moved_to_host_id.is_empty()
            || self.project(&workspace.project_id)?.is_none_or(|project| project.chief)
            || self.chat(&chat.chat_id)?.as_ref() != Some(chat)
            || !self.parent_chat_id(&chat.chat_id)?.is_empty()
        {
            return Err(StoreError::Refused("the chat or its workspace changed".into()));
        }
        let value = self
            .failure_identity(chat, turn_no, outcome)?
            .ok_or_else(|| StoreError::Refused("the last turn changed".into()))?;
        let key = format!("{FAILURE_PREFIX}{}", chat.chat_id);
        if self.engine_value(&key)?.as_ref() == Some(&value) {
            return Err(StoreError::Refused("this failure was already set aside".into()));
        }
        self.set_engine_value(&key, &value)?;
        tx.commit()?;
        Ok(())
    }

    /// Every chat, in the order of `created_ms`, then of the ID.
    pub fn chats(&self) -> Result<Vec<ChatRow>> {
        let sql = format!("SELECT {CHAT_COLUMNS} FROM chat ORDER BY created_ms, chat_id");
        let mut stmt = self.conn().prepare(&sql)?;
        stmt.query_and_then([], chat_of)?.collect()
    }

    /// The chats of one workspace, in the same order.
    pub fn chats_of(&self, workspace_id: &str) -> Result<Vec<ChatRow>> {
        let sql = format!("SELECT {CHAT_COLUMNS} FROM chat WHERE workspace_id = ?1 ORDER BY created_ms, chat_id");
        let mut stmt = self.conn().prepare(&sql)?;
        stmt.query_and_then(params![workspace_id], chat_of)?.collect()
    }

    pub fn chat(&self, chat_id: &str) -> Result<Option<ChatRow>> {
        let sql = format!("SELECT {CHAT_COLUMNS} FROM chat WHERE chat_id = ?1");
        let mut stmt = self.conn().prepare(&sql)?;
        let mut rows = stmt.query(params![chat_id])?;
        match rows.next()? {
            Some(row) => Ok(Some(chat_of(row)?)),
            None => Ok(None),
        }
    }

    /// `Exists` for an ID that is taken, `NotFound` for no such workspace.
    pub fn insert_chat(&self, chat: &ChatRow) -> Result<()> {
        self.conn()
            .execute(
                "INSERT INTO chat (chat_id, workspace_id, agent, account, title, model, effort, \
                 native_session_id, last_seq, cuts, created_ms, active_ms) \
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12)",
                params![
                    chat.chat_id,
                    chat.workspace_id,
                    chat.agent,
                    chat.account,
                    chat.title,
                    chat.model,
                    chat.effort,
                    chat.native_session_id,
                    i64_of(chat.last_seq, "last_seq")?,
                    i64::from(chat.cuts),
                    i64_of(chat.created_ms, "created_ms")?,
                    i64_of(chat.active_ms, "active_ms")?,
                ],
            )
            .map_err(|error| write_error(error, &chat.chat_id, &chat.workspace_id))?;
        Ok(())
    }

    /// Replaces every column except the ID, the workspace, the agent and
    /// `created_ms`. `NotFound` for no such chat.
    pub fn update_chat(&self, chat: &ChatRow) -> Result<()> {
        // Cached: it runs at every change of the state of a chat.
        let changed = self
            .conn()
            .prepare_cached(
                "UPDATE chat SET account = ?1, title = ?2, model = ?3, effort = ?4, native_session_id = ?5, \
                 last_seq = ?6, cuts = ?7, active_ms = ?8 WHERE chat_id = ?9",
            )?
            .execute(params![
                chat.account,
                chat.title,
                chat.model,
                chat.effort,
                chat.native_session_id,
                i64_of(chat.last_seq, "last_seq")?,
                i64::from(chat.cuts),
                i64_of(chat.active_ms, "active_ms")?,
                chat.chat_id,
            ])?;
        if changed == 0 {
            return Err(StoreError::NotFound(chat.chat_id.clone()));
        }
        Ok(())
    }

    /// The capabilities of a chat (CONTRACTS-5.md 3.6), in their order.
    /// `NotFound` for no such chat.
    pub fn chat_capabilities(&self, chat_id: &str) -> Result<Vec<String>> {
        let text: Option<String> = self
            .conn()
            .query_row("SELECT capabilities FROM chat WHERE chat_id = ?1", params![chat_id], |row| {
                row.get(0)
            })
            .optional()?;
        list_of(&text.ok_or_else(|| StoreError::NotFound(chat_id.to_string()))?, "capabilities")
    }

    /// To-do 23: the chat's own choice of the continue at a reset: `on`,
    /// `off`, or empty (its organization's). `NotFound` for no such chat.
    // ponytail: a column of its own, not in `ChatRow` (49 places build one);
    // a move to another host does not take it, and the chat follows its
    // organization there.
    pub fn chat_continue_at_reset(&self, chat_id: &str) -> Result<String> {
        self.conn()
            .query_row("SELECT continue_at_reset FROM chat WHERE chat_id = ?1", params![chat_id], |row| {
                row.get(0)
            })
            .optional()?
            .ok_or_else(|| StoreError::NotFound(chat_id.to_string()))
    }

    /// Sets that choice. `NotFound` for no such chat.
    pub fn set_chat_continue_at_reset(&self, chat_id: &str, value: &str) -> Result<()> {
        let changed = self
            .conn()
            .execute("UPDATE chat SET continue_at_reset = ?1 WHERE chat_id = ?2", params![value, chat_id])?;
        if changed == 0 {
            return Err(StoreError::NotFound(chat_id.to_string()));
        }
        Ok(())
    }

    /// Replaces the capabilities of a chat. `NotFound` for no such chat.
    pub fn set_chat_capabilities(&self, chat_id: &str, capabilities: &[String]) -> Result<()> {
        let changed = self.conn().execute(
            "UPDATE chat SET capabilities = ?1 WHERE chat_id = ?2",
            params![list_text(capabilities), chat_id],
        )?;
        if changed == 0 {
            return Err(StoreError::NotFound(chat_id.to_string()));
        }
        Ok(())
    }

    /// `Exists` for a turn number that the chat has already, `NotFound` for
    /// no such chat.
    pub fn insert_chat_turn(&self, turn: &ChatTurnRow) -> Result<()> {
        self.conn()
            .prepare_cached(
                "INSERT INTO chat_turn (chat_id, turn_no, turn_id, first_seq, segment, \"offset\", \
                 decoder_version, decoder_state) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)",
            )?
            .execute(params![
                turn.chat_id,
                i64::from(turn.turn_no),
                turn.turn_id,
                i64_of(turn.first_seq, "first_seq")?,
                i64::from(turn.segment),
                i64_of(turn.offset, "offset")?,
                i64::from(turn.decoder_version),
                turn.decoder_state,
            ])
            .map_err(|error| write_error(error, &format!("turn {} of chat {}", turn.turn_no, turn.chat_id), &turn.chat_id))?;
        Ok(())
    }

    /// The turn of a chat with the highest number. `None`: the chat has no
    /// turn yet, or does not exist.
    pub fn newest_chat_turn(&self, chat_id: &str) -> Result<Option<ChatTurnRow>> {
        let sql = format!("SELECT {TURN_COLUMNS} FROM chat_turn WHERE chat_id = ?1 ORDER BY turn_no DESC LIMIT 1");
        let mut stmt = self.conn().prepare(&sql)?;
        let mut rows = stmt.query(params![chat_id])?;
        match rows.next()? {
            Some(row) => Ok(Some(turn_of(row)?)),
            None => Ok(None),
        }
    }

    /// The turns of a chat with a number from `first` to `last`, both
    /// included, in the order of the number. A number that the chat does not
    /// have gives no row.
    pub fn chat_turns(&self, chat_id: &str, first: u32, last: u32) -> Result<Vec<ChatTurnRow>> {
        let sql = format!("SELECT {TURN_COLUMNS} FROM chat_turn WHERE chat_id = ?1 AND turn_no BETWEEN ?2 AND ?3 ORDER BY turn_no");
        let mut stmt = self.conn().prepare(&sql)?;
        stmt.query_and_then(params![chat_id, i64::from(first), i64::from(last)], turn_of)?
            .collect()
    }

    /// The turn of a chat that holds the event `seq`: the one with the
    /// highest `first_seq` at or below it. `None`: the event is before the
    /// first turn (CONTRACTS-3.md section 9 rule 1), or the chat has none.
    pub fn chat_turn_of_seq(&self, chat_id: &str, seq: u64) -> Result<Option<ChatTurnRow>> {
        let sql = format!("SELECT {TURN_COLUMNS} FROM chat_turn WHERE chat_id = ?1 AND first_seq <= ?2 ORDER BY turn_no DESC LIMIT 1");
        let mut stmt = self.conn().prepare(&sql)?;
        let mut rows = stmt.query(params![chat_id, i64_of(seq, "seq")?])?;
        match rows.next()? {
            Some(row) => Ok(Some(turn_of(row)?)),
            None => Ok(None),
        }
    }

    /// The one turn with this ID in the chat and the next turn's first
    /// sequence, if any. The index is unique by number, not by turn ID.
    pub fn unique_chat_turn(&self, chat_id: &str, turn_id: &str) -> Result<Option<(ChatTurnRow, Option<u64>)>> {
        let sql = format!(
            "SELECT {TURN_COLUMNS}, (SELECT first_seq FROM chat_turn AS n \
                WHERE n.chat_id = t.chat_id AND n.turn_no > t.turn_no ORDER BY n.turn_no LIMIT 1) AS next_seq \
             FROM chat_turn AS t WHERE chat_id = ?1 AND turn_id = ?2"
        );
        let mut stmt = self.conn().prepare(&sql)?;
        let mut rows = stmt.query(params![chat_id, turn_id])?;
        let Some(row) = rows.next()? else { return Ok(None) };
        let turn = turn_of(row)?;
        let next = row.get::<_, Option<i64>>("next_seq")?.map(|n| u64_of(n, "first_seq")).transpose()?;
        if rows.next()?.is_some() {
            return Ok(None);
        }
        Ok(Some((turn, next)))
    }

    /// Removes the turns of a chat whose `turn` note is at or after this
    /// place, and returns how many went (section 6.5, step 1).
    pub fn delete_chat_turns_from(&self, chat_id: &str, segment: u32, offset: u64) -> Result<usize> {
        Ok(self.conn().execute(
            "DELETE FROM chat_turn WHERE chat_id = ?1 AND (segment > ?2 OR (segment = ?2 AND \"offset\" >= ?3))",
            params![chat_id, i64::from(segment), i64_of(offset, "offset")?],
        )?)
    }

    /// Removes every turn of a chat, and returns how many went (section
    /// 6.5, step 2).
    pub fn delete_chat_turns(&self, chat_id: &str) -> Result<usize> {
        Ok(self.conn().execute("DELETE FROM chat_turn WHERE chat_id = ?1", params![chat_id])?)
    }

    /// `Exists` for a prompt ID that the chat has already, `NotFound` for no
    /// such chat. `Corrupt` for the state `Unspecified`.
    pub fn insert_chat_prompt(&self, prompt: &ChatPromptRow) -> Result<()> {
        self.conn()
            .prepare_cached(
                "INSERT INTO chat_prompt (chat_id, prompt_id, state, segment, \"offset\", accepted_ms, author) \
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
            )?
            .execute(params![
                prompt.chat_id,
                prompt.prompt_id,
                prompt_state_text(prompt.state)?,
                i64::from(prompt.segment),
                i64_of(prompt.offset, "offset")?,
                i64_of(prompt.accepted_ms, "accepted_ms")?,
                prompt.author,
            ])
            .map_err(|error| {
                write_error(
                    error,
                    &format!("prompt {} of chat {}", prompt.prompt_id, prompt.chat_id),
                    &prompt.chat_id,
                )
            })?;
        Ok(())
    }

    /// `NotFound` for no such prompt. `Corrupt` for the state `Unspecified`.
    pub fn set_chat_prompt_state(&self, chat_id: &str, prompt_id: &str, state: pb::PromptState) -> Result<()> {
        let changed = self
            .conn()
            .prepare_cached("UPDATE chat_prompt SET state = ?3 WHERE chat_id = ?1 AND prompt_id = ?2")?
            .execute(params![chat_id, prompt_id, prompt_state_text(state)?])?;
        if changed == 0 {
            return Err(StoreError::NotFound(format!("prompt {prompt_id} of chat {chat_id}")));
        }
        Ok(())
    }

    pub fn chat_prompt(&self, chat_id: &str, prompt_id: &str) -> Result<Option<ChatPromptRow>> {
        let sql = format!("SELECT {PROMPT_COLUMNS} FROM chat_prompt WHERE chat_id = ?1 AND prompt_id = ?2");
        let mut stmt = self.conn().prepare(&sql)?;
        let mut rows = stmt.query(params![chat_id, prompt_id])?;
        match rows.next()? {
            Some(row) => Ok(Some(prompt_of(row)?)),
            None => Ok(None),
        }
    }

    /// The first prompt of the first chat of a workspace that has one, nested
    /// chats left out (CONTRACTS-2.md 6.7 rule 6). `None`: no chat of the
    /// workspace has a prompt.
    pub fn first_workspace_prompt(&self, workspace_id: &str) -> Result<Option<ChatPromptRow>> {
        let sql = format!(
            "SELECT {PROMPT_COLUMNS} FROM chat_prompt WHERE chat_id = (SELECT chat_id FROM chat \
             WHERE workspace_id = ?1 AND parent_chat_id = '' \
             AND EXISTS (SELECT 1 FROM chat_prompt AS p WHERE p.chat_id = chat.chat_id) \
             ORDER BY created_ms, chat_id LIMIT 1) ORDER BY segment, \"offset\" LIMIT 1"
        );
        self.conn()
            .query_row(&sql, params![workspace_id], |row| Ok(prompt_of(row)))
            .optional()?
            .transpose()
    }

    /// The queue of a chat: its prompts with the state `Accepted`, in the
    /// order of their places.
    pub fn accepted_chat_prompts(&self, chat_id: &str) -> Result<Vec<ChatPromptRow>> {
        let sql = format!(
            "SELECT {PROMPT_COLUMNS} FROM chat_prompt WHERE chat_id = ?1 AND state = 'accepted' \
             ORDER BY segment, \"offset\""
        );
        let mut stmt = self.conn().prepare(&sql)?;
        stmt.query_and_then(params![chat_id], prompt_of)?.collect()
    }

    /// Removes the prompts of a chat, of every state, whose `prompt` note is
    /// at or after this place, and returns how many went (section 6.5, step 1).
    pub fn delete_chat_prompts_from(&self, chat_id: &str, segment: u32, offset: u64) -> Result<usize> {
        Ok(self.conn().execute(
            "DELETE FROM chat_prompt WHERE chat_id = ?1 AND (segment > ?2 OR (segment = ?2 AND \"offset\" >= ?3))",
            params![chat_id, i64::from(segment), i64_of(offset, "offset")?],
        )?)
    }

    /// Writes the row and sets `workspace.checkpoint_seq` to the number,
    /// when the number is higher, in one transaction. `Exists` for a number
    /// that the workspace has already, `NotFound` for no such workspace.
    /// `Corrupt` for the kind `Unspecified`.
    pub fn insert_checkpoint(&self, checkpoint: &CheckpointRow) -> Result<()> {
        if checkpoint.kind == pb::CheckpointKind::Unspecified {
            return Err(StoreError::Corrupt("a checkpoint needs a kind".to_string()));
        }
        let tx = self.conn().unchecked_transaction()?;
        tx.execute(
            "INSERT INTO checkpoint (workspace_id, n, commit_id, head_id, branch, kind, turn_id, created_ms, skipped) \
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9)",
            params![
                checkpoint.workspace_id,
                i64::from(checkpoint.n),
                checkpoint.commit_id,
                checkpoint.head_id,
                checkpoint.branch,
                checkpoint.kind as i32,
                checkpoint.turn_id,
                i64_of(checkpoint.created_ms, "created_ms")?,
                skipped_text(&checkpoint.skipped),
            ],
        )
        .map_err(|error| {
            write_error(
                error,
                &format!("checkpoint {} of workspace {}", checkpoint.n, checkpoint.workspace_id),
                &checkpoint.workspace_id,
            )
        })?;
        tx.execute(
            "UPDATE workspace SET checkpoint_seq = max(checkpoint_seq, ?2) WHERE workspace_id = ?1",
            params![checkpoint.workspace_id, i64::from(checkpoint.n)],
        )?;
        tx.commit()?;
        Ok(())
    }

    /// `workspace.checkpoint_seq`: the highest checkpoint number that the
    /// workspace ever had. 0: none. `NotFound` for no such workspace.
    pub fn checkpoint_seq(&self, workspace_id: &str) -> Result<u32> {
        let seq: Option<i64> = self
            .conn()
            .query_row(
                "SELECT checkpoint_seq FROM workspace WHERE workspace_id = ?1",
                params![workspace_id],
                |row| row.get(0),
            )
            .optional()?;
        match seq {
            Some(seq) => u32_of(seq, "checkpoint_seq"),
            None => Err(StoreError::NotFound(workspace_id.to_string())),
        }
    }

    pub fn checkpoint(&self, workspace_id: &str, n: u32) -> Result<Option<CheckpointRow>> {
        let sql = format!("SELECT {CHECKPOINT_COLUMNS} FROM checkpoint WHERE workspace_id = ?1 AND n = ?2");
        let mut stmt = self.conn().prepare(&sql)?;
        let mut rows = stmt.query(params![workspace_id, i64::from(n)])?;
        match rows.next()? {
            Some(row) => Ok(Some(checkpoint_of(row)?)),
            None => Ok(None),
        }
    }

    /// The highest checkpoint number of a workspace. 0: it has none.
    pub fn highest_checkpoint(&self, workspace_id: &str) -> Result<u32> {
        let highest: Option<i64> = self
            .conn()
            .query_row(
                "SELECT max(n) FROM checkpoint WHERE workspace_id = ?1",
                params![workspace_id],
                |row| row.get(0),
            )
            .optional()?
            .flatten();
        u32_of(highest.unwrap_or(0), "n")
    }

    /// The checkpoints of a workspace, the newest first, at most `limit`.
    pub fn checkpoints_of(&self, workspace_id: &str, limit: usize) -> Result<Vec<CheckpointRow>> {
        let limit = i64::try_from(limit).unwrap_or(i64::MAX);
        let sql = format!("SELECT {CHECKPOINT_COLUMNS} FROM checkpoint WHERE workspace_id = ?1 ORDER BY n DESC LIMIT ?2");
        let mut stmt = self.conn().prepare(&sql)?;
        stmt.query_and_then(params![workspace_id, limit], checkpoint_of)?.collect()
    }
}

#[cfg(test)]
mod tests {
    use bastion_protocol::ids::new_id;

    use super::*;
    use crate::FIRST_ORGANIZATION_ID;

    /// A store with one project and two workspaces, made with plain SQL so
    /// that these tests need no other table file.
    fn store_with_workspaces() -> (Store, String, String) {
        let store = Store::open_in_memory(1_000).expect("open");
        let project_id = new_id();
        store
            .conn()
            .execute(
                "INSERT INTO project (project_id, name, organization_id, kind, main_path, base_branch, \
                 copy_list, shared_folders, rebuildable, created_ms) \
                 VALUES (?1, 'alpha', ?2, 'git', '/x/alpha', 'main', '[]', '[]', '[]', 1)",
                params![project_id, FIRST_ORGANIZATION_ID],
            )
            .expect("project");
        let mut ids = Vec::new();
        for created_ms in [1, 2] {
            let workspace_id = new_id();
            store
                .conn()
                .execute(
                    "INSERT INTO workspace (workspace_id, project_id, state, created_ms) VALUES (?1, ?2, 3, ?3)",
                    params![workspace_id, project_id, created_ms],
                )
                .expect("workspace");
            ids.push(workspace_id);
        }
        (store, ids.remove(0), ids.remove(0))
    }

    fn chat(workspace_id: &str, created_ms: u64) -> ChatRow {
        ChatRow {
            chat_id: new_id(),
            workspace_id: workspace_id.into(),
            agent: "claude".into(),
            account: "a".into(),
            title: String::new(),
            model: String::new(),
            effort: String::new(),
            native_session_id: String::new(),
            last_seq: 0,
            cuts: 0,
            created_ms,
            active_ms: created_ms,
        }
    }

    fn turn(chat_id: &str, turn_no: u32) -> ChatTurnRow {
        ChatTurnRow {
            chat_id: chat_id.into(),
            turn_no,
            turn_id: new_id(),
            first_seq: u64::from(turn_no) * 10,
            segment: 1,
            offset: u64::from(turn_no) * 1_000,
            decoder_version: 1,
            decoder_state: format!("{{\"turn\":{turn_no}}}"),
        }
    }

    fn checkpoint(workspace_id: &str, n: u32) -> CheckpointRow {
        CheckpointRow {
            workspace_id: workspace_id.into(),
            n,
            commit_id: format!("{n:040x}"),
            head_id: "a".repeat(40),
            branch: "caracas".into(),
            kind: pb::CheckpointKind::TurnEnd,
            turn_id: new_id(),
            created_ms: 5_000 + u64::from(n),
            skipped: vec![],
        }
    }

    #[test]
    fn e4142_marks_only_the_exact_turn_and_deletes_only_that_workspaces_marks() -> Result<()> {
        let (store, a, b) = store_with_workspaces();
        let failure = pb::ChatTurnOutcome {
            seq: 12,
            status: pb::TurnStatus::Failed as i32,
            completed_ms: 20,
            duration_ms: None,
        };
        let mut ids = Vec::new();
        for space in [&a, &b] {
            let mut row = chat(space, 10);
            row.last_seq = 15;
            row.active_ms = 25;
            store.insert_chat(&row)?;
            store.insert_chat_turn(&turn(&row.chat_id, 1))?;
            assert!(store.set_failure_aside(&row, 1, &failure).is_err());
            store.conn().execute(
                "UPDATE workspace SET state = ?1 WHERE workspace_id = ?2",
                params![pb::WorkspaceState::Ready as i32, space],
            )?;
            store.set_failure_aside(&row, 1, &failure)?;
            assert!(store.set_failure_aside(&row, 1, &failure).is_err());
            assert!(store.failure_is_set_aside(&row, 1, &failure)?);
            assert!(!store.failure_is_set_aside(&row, 2, &failure)?);
            assert!(!store.failure_is_set_aside(
                &row,
                1,
                &pb::ChatTurnOutcome {
                    completed_ms: 21,
                    ..failure
                }
            )?);
            row.cuts += 1;
            assert!(!store.failure_is_set_aside(&row, 1, &failure)?);
            assert!(store.set_failure_aside(&row, 1, &failure).is_err());
            ids.push(format!("{FAILURE_PREFIX}{}", row.chat_id));
        }
        store.delete_workspace_rows(&a, &new_id(), 30)?;
        assert!(store.engine_value(&ids[0])?.is_none());
        assert!(store.engine_value(&ids[1])?.is_some());
        Ok(())
    }

    #[test]
    fn p30_a_chat_round_trips_and_lists_by_workspace() {
        let (store, first, second) = store_with_workspaces();
        let later = chat(&first, 30);
        let sooner = ChatRow {
            title: "Fix the \"login\" page — é".into(),
            model: "opus".into(),
            effort: "high".into(),
            native_session_id: "66dba76d-7a2d-48fb-84c5-82aeb625231a".into(),
            last_seq: 77,
            cuts: 3,
            active_ms: 99,
            ..chat(&first, 20)
        };
        let other = chat(&second, 10);
        for one in [&later, &sooner, &other] {
            store.insert_chat(one).expect("insert");
        }
        assert_eq!(store.chat(&sooner.chat_id).expect("one"), Some(sooner.clone()));
        assert_eq!(store.chat(&new_id()).expect("none"), None);
        assert_eq!(store.chats_of(&first).expect("of the first"), [sooner.clone(), later.clone()]);
        assert_eq!(store.chats_of(&second).expect("of the second"), std::slice::from_ref(&other));
        assert_eq!(store.chats_of(&new_id()).expect("of none"), []);
        assert_eq!(store.chats().expect("all"), [other, sooner, later]);
    }

    #[test]
    fn p30_insert_chat_names_what_is_wrong() {
        let (store, first, _) = store_with_workspaces();
        let one = chat(&first, 1);
        store.insert_chat(&one).expect("insert");
        assert!(matches!(store.insert_chat(&one), Err(StoreError::Exists(id)) if id == one.chat_id));
        let orphan = chat(&new_id(), 2);
        assert!(matches!(store.insert_chat(&orphan), Err(StoreError::NotFound(id)) if id == orphan.workspace_id));
        assert_eq!(store.chats().expect("all").len(), 1);
    }

    #[test]
    fn p30_update_chat_changes_what_it_may_and_nothing_else() {
        let (store, first, second) = store_with_workspaces();
        let one = chat(&first, 1);
        store.insert_chat(&one).expect("insert");
        let changed = ChatRow {
            account: "b".into(),
            title: "A title".into(),
            model: "sonnet".into(),
            effort: "low".into(),
            native_session_id: "s".into(),
            last_seq: 12,
            cuts: 1,
            active_ms: 500,
            ..one.clone()
        };
        // These three never change.
        let asked = ChatRow {
            workspace_id: second,
            agent: "codex".into(),
            created_ms: 77,
            ..changed.clone()
        };
        store.update_chat(&asked).expect("update");
        assert_eq!(store.chat(&one.chat_id).expect("read"), Some(changed));
        assert!(matches!(store.update_chat(&chat(&first, 1)), Err(StoreError::NotFound(_))));
    }

    #[test]
    fn p30_a_workspace_with_a_chat_cannot_be_removed() {
        let (store, first, second) = store_with_workspaces();
        store.insert_chat(&chat(&first, 1)).expect("insert");
        assert!(store.remove_workspace(&first).is_err(), "ON DELETE RESTRICT");
        assert!(store.workspace(&first).expect("read").is_some());
        store.remove_workspace(&second).expect("a workspace with no chat goes");
    }

    #[test]
    fn p30_chat_turns_newest_and_range() {
        let (store, first, _) = store_with_workspaces();
        let one = chat(&first, 1);
        let other = chat(&first, 2);
        store.insert_chat(&one).expect("insert");
        store.insert_chat(&other).expect("insert");
        assert_eq!(store.newest_chat_turn(&one.chat_id).expect("none yet"), None);

        let turns: Vec<ChatTurnRow> = (1..=5).map(|turn_no| turn(&one.chat_id, turn_no)).collect();
        for row in &turns {
            store.insert_chat_turn(row).expect("insert");
        }
        let of_other = ChatTurnRow {
            first_seq: u64::MAX >> 1,
            offset: u64::MAX >> 1,
            ..turn(&other.chat_id, 9)
        };
        store.insert_chat_turn(&of_other).expect("insert");

        assert_eq!(store.newest_chat_turn(&one.chat_id).expect("newest"), Some(turns[4].clone()));
        assert_eq!(store.newest_chat_turn(&other.chat_id).expect("newest"), Some(of_other));
        assert_eq!(store.chat_turns(&one.chat_id, 2, 4).expect("range"), turns[1..4]);
        assert_eq!(store.chat_turns(&one.chat_id, 5, 50).expect("past the end"), turns[4..]);
        assert_eq!(store.chat_turns(&one.chat_id, 0, 1).expect("from 0"), turns[..1]);
        assert_eq!(store.chat_turns(&one.chat_id, 4, 2).expect("an empty range"), []);
        assert_eq!(store.chat_turns(&one.chat_id, 6, 9).expect("no such turns"), []);

        assert!(matches!(store.insert_chat_turn(&turn(&one.chat_id, 3)), Err(StoreError::Exists(_))));
        assert!(matches!(store.insert_chat_turn(&turn(&new_id(), 1)), Err(StoreError::NotFound(_))));
    }

    #[test]
    fn p30_chat_turns_at_or_after_a_place_go_and_all_of_a_chat_go() {
        let (store, first, _) = store_with_workspaces();
        let one = chat(&first, 1);
        let other = chat(&first, 2);
        store.insert_chat(&one).expect("insert");
        store.insert_chat(&other).expect("insert");
        // Places: (1, 100), (1, 200), (2, 0), (2, 50).
        let places = [(1, 100), (1, 200), (2, 0), (2, 50)];
        for (index, (segment, offset)) in places.iter().enumerate() {
            let row = ChatTurnRow {
                segment: *segment,
                offset: *offset,
                ..turn(&one.chat_id, index as u32 + 1)
            };
            store.insert_chat_turn(&row).expect("insert");
        }
        store.insert_chat_turn(&turn(&other.chat_id, 1)).expect("insert");
        let left = |store: &Store| -> Vec<u32> {
            store
                .chat_turns(&one.chat_id, 0, 99)
                .expect("list")
                .iter()
                .map(|row| row.turn_no)
                .collect()
        };

        assert_eq!(store.delete_chat_turns_from(&one.chat_id, 2, 51).expect("after the end"), 0);
        assert_eq!(left(&store), [1, 2, 3, 4]);
        assert_eq!(store.delete_chat_turns_from(&one.chat_id, 2, 50).expect("at the last"), 1);
        assert_eq!(left(&store), [1, 2, 3]);
        assert_eq!(store.delete_chat_turns_from(&one.chat_id, 1, 101).expect("inside segment 1"), 2);
        assert_eq!(left(&store), [1]);
        assert_eq!(store.chat_turns(&other.chat_id, 0, 99).expect("the other chat").len(), 1);

        assert_eq!(store.delete_chat_turns(&one.chat_id).expect("all"), 1);
        assert!(left(&store).is_empty());
        assert_eq!(store.delete_chat_turns(&one.chat_id).expect("none left"), 0);
        assert_eq!(store.chat_turns(&other.chat_id, 0, 99).expect("the other chat").len(), 1);
    }

    fn prompt(chat_id: &str, segment: u32, offset: u64) -> ChatPromptRow {
        ChatPromptRow {
            chat_id: chat_id.into(),
            prompt_id: new_id(),
            state: pb::PromptState::Accepted,
            segment,
            offset,
            accepted_ms: 7_000 + offset,
            author: String::new(),
        }
    }

    #[test]
    fn p30_chat_prompts_the_queue_is_the_accepted_ones_in_the_order_of_their_places() {
        let (store, first, _) = store_with_workspaces();
        let one = chat(&first, 1);
        let other = chat(&first, 2);
        store.insert_chat(&one).expect("insert");
        store.insert_chat(&other).expect("insert");
        // Written in another order than their places.
        let rows = [
            prompt(&one.chat_id, 2, 10),
            prompt(&one.chat_id, 1, 900),
            prompt(&one.chat_id, 1, 30),
            prompt(&one.chat_id, 10, 0),
        ];
        for row in &rows {
            store.insert_chat_prompt(row).expect("insert");
        }
        store.insert_chat_prompt(&prompt(&other.chat_id, 1, 0)).expect("insert");

        assert_eq!(
            store.chat_prompt(&one.chat_id, &rows[0].prompt_id).expect("one"),
            Some(rows[0].clone())
        );
        assert_eq!(
            store.chat_prompt(&other.chat_id, &rows[0].prompt_id).expect("of another chat"),
            None
        );
        let queue = |store: &Store| -> Vec<(u32, u64)> {
            store
                .accepted_chat_prompts(&one.chat_id)
                .expect("queue")
                .iter()
                .map(|row| (row.segment, row.offset))
                .collect()
        };
        assert_eq!(queue(&store), [(1, 30), (1, 900), (2, 10), (10, 0)]);

        store
            .set_chat_prompt_state(&one.chat_id, &rows[1].prompt_id, pb::PromptState::Delivered)
            .expect("delivered");
        store
            .set_chat_prompt_state(&one.chat_id, &rows[0].prompt_id, pb::PromptState::Cancelled)
            .expect("cancelled");
        assert_eq!(queue(&store), [(1, 30), (10, 0)]);
        let delivered = store.chat_prompt(&one.chat_id, &rows[1].prompt_id).expect("read").expect("there");
        assert_eq!(delivered.state, pb::PromptState::Delivered);
        assert_eq!(delivered.accepted_ms, rows[1].accepted_ms);

        assert!(matches!(store.insert_chat_prompt(&rows[2]), Err(StoreError::Exists(_))));
        assert!(matches!(
            store.insert_chat_prompt(&prompt(&new_id(), 1, 0)),
            Err(StoreError::NotFound(_))
        ));
        assert!(matches!(
            store.set_chat_prompt_state(&one.chat_id, &new_id(), pb::PromptState::Delivered),
            Err(StoreError::NotFound(_))
        ));
        assert!(matches!(
            store.set_chat_prompt_state(&one.chat_id, &rows[2].prompt_id, pb::PromptState::Unspecified),
            Err(StoreError::Corrupt(_))
        ));
        let no_state = ChatPromptRow {
            state: pb::PromptState::Unspecified,
            ..prompt(&one.chat_id, 3, 0)
        };
        assert!(matches!(store.insert_chat_prompt(&no_state), Err(StoreError::Corrupt(_))));

        // A journal that lost its end: the prompts at or after the new end go, of every state.
        assert_eq!(store.delete_chat_prompts_from(&one.chat_id, 1, 900).expect("cut"), 3);
        assert_eq!(queue(&store), [(1, 30)]);
        assert_eq!(store.chat_prompt(&one.chat_id, &rows[1].prompt_id).expect("gone"), None);
        assert_eq!(store.accepted_chat_prompts(&other.chat_id).expect("the other chat").len(), 1);
    }

    #[test]
    fn p30_checkpoints_highest_and_newest_first() {
        let (store, first, second) = store_with_workspaces();
        assert_eq!(store.highest_checkpoint(&first).expect("none"), 0);
        assert_eq!(store.checkpoint_seq(&first).expect("none"), 0);
        assert_eq!(store.checkpoints_of(&first, 10).expect("none"), []);

        let with_skipped = CheckpointRow {
            kind: pb::CheckpointKind::BeforePrompt,
            turn_id: String::new(),
            skipped: vec![
                pb::SkippedFile {
                    path: "data/big \"one\".bin".into(),
                    bytes: 20_000_000,
                },
                pb::SkippedFile {
                    path: "…".into(),
                    bytes: 3,
                },
            ],
            ..checkpoint(&first, 1)
        };
        let rows = [
            with_skipped.clone(),
            checkpoint(&first, 2),
            CheckpointRow {
                kind: pb::CheckpointKind::BeforeRestore,
                ..checkpoint(&first, 3)
            },
        ];
        for row in &rows {
            store.insert_checkpoint(row).expect("insert");
        }
        store.insert_checkpoint(&checkpoint(&second, 7)).expect("insert");

        assert_eq!(store.checkpoint(&first, 1).expect("one"), Some(with_skipped));
        assert_eq!(store.checkpoint(&first, 4).expect("none"), None);
        assert_eq!(store.highest_checkpoint(&first).expect("highest"), 3);
        assert_eq!(store.highest_checkpoint(&second).expect("highest"), 7);
        assert_eq!(store.checkpoint_seq(&first).expect("the column of the workspace"), 3);
        assert_eq!(store.checkpoint_seq(&second).expect("the column of the workspace"), 7);
        assert!(matches!(store.checkpoint_seq(&new_id()), Err(StoreError::NotFound(_))));
        let newest_first: Vec<u32> = store.checkpoints_of(&first, 10).expect("list").iter().map(|row| row.n).collect();
        assert_eq!(newest_first, [3, 2, 1]);
        assert_eq!(store.checkpoints_of(&first, 2).expect("limit"), [rows[2].clone(), rows[1].clone()]);
        assert_eq!(store.checkpoints_of(&first, 0).expect("limit 0"), []);

        assert!(matches!(
            store.insert_checkpoint(&checkpoint(&first, 2)),
            Err(StoreError::Exists(_))
        ));
        assert!(matches!(
            store.insert_checkpoint(&checkpoint(&new_id(), 1)),
            Err(StoreError::NotFound(_))
        ));
        let no_kind = CheckpointRow {
            kind: pb::CheckpointKind::Unspecified,
            ..checkpoint(&first, 9)
        };
        assert!(matches!(store.insert_checkpoint(&no_kind), Err(StoreError::Corrupt(_))));
    }

    #[test]
    fn p30_a_checkpoint_row_that_was_changed_by_hand_is_corrupt() {
        let (store, first, _) = store_with_workspaces();
        store.insert_checkpoint(&checkpoint(&first, 1)).expect("insert");
        store
            .conn()
            .execute("UPDATE checkpoint SET skipped = 'not json'", [])
            .expect("by hand");
        assert!(matches!(store.checkpoint(&first, 1), Err(StoreError::Corrupt(_))));
        store
            .conn()
            .execute("UPDATE checkpoint SET skipped = '[]', kind = 99", [])
            .expect("by hand");
        assert!(matches!(store.checkpoints_of(&first, 5), Err(StoreError::Corrupt(_))));
    }

    #[test]
    fn p30_the_rows_of_a_workspace_that_goes() {
        let (store, first, _) = store_with_workspaces();
        store.insert_checkpoint(&checkpoint(&first, 1)).expect("insert");
        store.remove_workspace(&first).expect("its checkpoints go with it");
        assert_eq!(store.highest_checkpoint(&first).expect("none"), 0);
    }

    #[test]
    fn e37_the_turn_of_a_sequence_number() {
        let (store, first, _) = store_with_workspaces();
        let one = chat(&first, 1);
        store.insert_chat(&one).expect("insert");
        // The turns start at the numbers 10, 20 and 30.
        let turns: Vec<ChatTurnRow> = (1..=3).map(|turn_no| turn(&one.chat_id, turn_no)).collect();
        for row in &turns {
            store.insert_chat_turn(row).expect("insert");
        }
        let of = |seq| store.chat_turn_of_seq(&one.chat_id, seq).expect("read");
        assert_eq!(of(9), None, "before the first turn");
        assert_eq!(of(10), Some(turns[0].clone()));
        assert_eq!(of(19), Some(turns[0].clone()));
        assert_eq!(of(20), Some(turns[1].clone()));
        assert_eq!(of(1_000), Some(turns[2].clone()));
        assert_eq!(store.chat_turn_of_seq(&new_id(), 50).expect("no such chat"), None);
    }
}
