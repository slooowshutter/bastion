//! Card E1802. The table `ask`: every Build it, with what it became
//! (CONTRACTS-18.md sections 5 and 9), and the reads of `x_post`, `x_media`
//! and `idea` that a Build it needs, with this file's own SQL: card E1801
//! owns the writes of the posts and is built at the same time. Migration
//! `0025_part18.sql` makes the tables.
//!
//! The day of a post or an idea is read here, in the time zone of the host
//! (SQLite `localtime`, as `find_ideas` does), as `dd mm yyyy`.

use bastion_core::limits::ASKS_LIST_MAX;
use bastion_protocol::pb;
use rusqlite::{OptionalExtension, params};

use crate::{Result, Store, StoreError};

/// The columns of an ask, in the order of `read_ask`. `effort` is stored for
/// the chat of the ask, and `pb::Ask` does not carry it.
const COLUMNS: &str =
    "ask_id, door, source_id, source_title, project_id, agent, model, note, device_id, created_ms, state, problem, workspace_id, chat_id";

/// A post of X, as a Build it reads it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BuildPost {
    /// `{"data": …, "includes": …}` as X sent it (CONTRACTS-18.md 4.2).
    pub json: String,
    pub author_username: String,
    pub author_name: String,
    /// The day it was posted on the clock of the host, `dd mm yyyy`. Empty
    /// when the JSON does not parse or has no `data.created_at` that SQLite
    /// reads.
    pub day: String,
}

/// One medium of a post, as a Build it reads it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BuildMedium {
    pub media_key: String,
    /// `photo`, `video` or `animated_gif`.
    pub kind: String,
    /// `waiting`, `stored`, `too_large` or `failed`.
    pub state: String,
    /// Its name under `state/x-media/`. Empty until it is stored.
    pub file: String,
}

impl Store {
    /// Stores a new ask, with the effort of its chat. False: an ask with
    /// this `ask_id` is stored already, and nothing changes. `device_name`
    /// is not stored: it comes from the devices file.
    pub fn insert_ask(&self, ask: &pb::Ask, effort: &str) -> Result<bool> {
        let tx = self.conn.unchecked_transaction()?;
        let inserted = tx.execute(
            &format!(
                "INSERT INTO ask ({COLUMNS}, effort) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15)
                 ON CONFLICT (ask_id) DO NOTHING"
            ),
            params![
                ask.ask_id,
                ask.door,
                ask.source_id,
                ask.source_title,
                ask.project_id,
                ask.agent,
                ask.model,
                ask.note,
                ask.device_id,
                ask.created_ms,
                ask.state,
                ask.problem,
                ask.workspace_id,
                ask.chat_id,
                effort
            ],
        )?;
        // The build read its source before checking the project. Serialize
        // this check with deletion, keeping duplicate ask IDs idempotent.
        if inserted == 1 && ask.door == "idea" && ask.state == "starting" {
            self.check_idea_not_deleted(&ask.source_id)?;
        }
        tx.commit()?;
        Ok(inserted == 1)
    }

    /// The stored ask `ask_id`, with an empty `device_name`. `None`: no
    /// such ask.
    pub fn ask(&self, ask_id: &str) -> Result<Option<pb::Ask>> {
        Ok(self
            .conn
            .query_row(&format!("SELECT {COLUMNS} FROM ask WHERE ask_id = ?1"), [ask_id], read_ask)
            .optional()?)
    }

    /// Writes what an ask became: its `state`, `problem`, `workspace_id`
    /// and `chat_id`. `StoreError::NotFound` when it is not stored.
    pub fn update_ask(&self, ask: &pb::Ask) -> Result<()> {
        let changed = self.conn.execute(
            "UPDATE ask SET state = ?2, problem = ?3, workspace_id = ?4, chat_id = ?5 WHERE ask_id = ?1",
            params![ask.ask_id, ask.state, ask.problem, ask.workspace_id, ask.chat_id],
        )?;
        if changed == 0 {
            return Err(StoreError::NotFound(format!("ask {}", ask.ask_id)));
        }
        Ok(())
    }

    /// The asks, newest first by `created_ms`, then by `ask_id`; at most
    /// `ASKS_LIST_MAX`. Each with an empty `device_name`.
    pub fn list_asks(&self) -> Result<Vec<pb::Ask>> {
        let mut statement = self
            .conn
            .prepare(&format!("SELECT {COLUMNS} FROM ask ORDER BY created_ms DESC, ask_id DESC LIMIT ?1"))?;
        Ok(statement
            .query_map([ASKS_LIST_MAX as i64], read_ask)?
            .collect::<std::result::Result<Vec<_>, _>>()?)
    }

    /// Marks `failed` with `problem` every ask `starting` whose ID is not in
    /// `running`. Each write holds only while the ask is still `starting`.
    /// The number of asks marked.
    pub fn fail_starting_asks(&self, running: &[String], problem: &str) -> Result<usize> {
        let starting: Vec<String> = self
            .conn
            .prepare("SELECT ask_id FROM ask WHERE state = 'starting'")?
            .query_map([], |row| row.get(0))?
            .collect::<std::result::Result<_, _>>()?;
        let mut marked = 0;
        for ask_id in starting.iter().filter(|ask_id| !running.contains(ask_id)) {
            marked += self.conn.execute(
                "UPDATE ask SET state = 'failed', problem = ?2 WHERE ask_id = ?1 AND state = 'starting'",
                params![ask_id, problem],
            )?;
        }
        Ok(marked)
    }

    /// The post `post_id` of `x_post`, with the day of its
    /// `data.created_at`. `None`: no such post.
    pub fn build_post(&self, post_id: &str) -> Result<Option<BuildPost>> {
        Ok(self
            .conn
            .query_row(
                // `json_extract` fails on a JSON that does not parse: such a
                // post is read with no day, and the engine reads its JSON.
                "SELECT json, author_username, author_name,
                    CASE WHEN json_valid(json)
                        THEN COALESCE(strftime('%d %m %Y', json_extract(json, '$.data.created_at'), 'localtime'), '')
                        ELSE '' END
                 FROM x_post WHERE post_id = ?1",
                [post_id],
                |row| {
                    Ok(BuildPost {
                        json: row.get(0)?,
                        author_username: row.get(1)?,
                        author_name: row.get(2)?,
                        day: row.get(3)?,
                    })
                },
            )
            .optional()?)
    }

    /// The media of the post `post_id`, in their order in the post.
    pub fn build_media(&self, post_id: &str) -> Result<Vec<BuildMedium>> {
        let mut statement = self
            .conn
            .prepare("SELECT media_key, kind, state, file FROM x_media WHERE post_id = ?1 ORDER BY place, media_key")?;
        Ok(statement
            .query_map([post_id], |row| {
                Ok(BuildMedium {
                    media_key: row.get(0)?,
                    kind: row.get(1)?,
                    state: row.get(2)?,
                    file: row.get(3)?,
                })
            })?
            .collect::<std::result::Result<Vec<_>, _>>()?)
    }

    /// The day the idea `idea_id` was made on the clock of the host,
    /// `dd mm yyyy`. `None`: no such idea.
    pub fn idea_day(&self, idea_id: &str) -> Result<Option<String>> {
        Ok(self
            .conn
            .query_row(
                "SELECT strftime('%d %m %Y', created_ms / 1000, 'unixepoch', 'localtime') FROM idea WHERE idea_id = ?1",
                [idea_id],
                |row| row.get(0),
            )
            .optional()?)
    }
}

/// One row of `COLUMNS` as an ask.
fn read_ask(row: &rusqlite::Row<'_>) -> rusqlite::Result<pb::Ask> {
    Ok(pb::Ask {
        ask_id: row.get(0)?,
        door: row.get(1)?,
        source_id: row.get(2)?,
        source_title: row.get(3)?,
        project_id: row.get(4)?,
        agent: row.get(5)?,
        model: row.get(6)?,
        note: row.get(7)?,
        device_id: row.get(8)?,
        device_name: String::new(),
        created_ms: row.get(9)?,
        state: row.get(10)?,
        problem: row.get(11)?,
        workspace_id: row.get(12)?,
        chat_id: row.get(13)?,
    })
}
