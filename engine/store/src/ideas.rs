//! Card E1001. The table `idea`: the ideas of the voice agent and the typed
//! ones (CONTRACTS-10.md 2.1, 2.2). Migration `0008_part10.sql` makes it.
//!
//! The checks of a new idea (its ID, its sizes, its source) are the
//! engine's; the store keeps what it is given, and the `CHECK` of `source`
//! refuses anything but `voice` and `typed` (and `shared`, below).
//!
//! Card E1101 (CONTRACTS-11.md 2.2, section 4): `idea.talk_id`, the talk an
//! idea was said in (NULL for a typed idea and every idea of version 1). An
//! idea of a talk has no transcript of its own: `idea` reads the talk's
//! lines in its place, so the talk is stored once. `find_ideas` is the tool
//! of the voice agent.
//!
//! Card E1501 (CONTRACTS-15.md 2.1, 2.2): an idea changes with an edit (a
//! newer `edited_ms`), has a link (`url`) and photos. The source `shared`
//! is stored as `typed` with the column `shared` 1, so the `CHECK` of part
//! 10 stays and a build of part 11 still reads the row; every read gives
//! `shared` back. A photo is a row of
//! `idea_photo`, sent before the save that lists it; `place` is its position
//! in the idea, NULL until a save lists it. The bytes of a photo are read by
//! `idea_photo_data` only: an idea carries its photos with their size, from
//! `length(data)`, which SQLite answers from the row's header.

use std::collections::HashMap;

use bastion_core::limits::{IDEA_LIST_BYTES, IDEA_LIST_MAX, IDEA_PHOTO_UNPLACED_MS, IDEA_PHOTOS_MAX};
use bastion_protocol::pb;
use rusqlite::{OptionalExtension, params};

use crate::{Result, Store, StoreError};

/// The columns of a whole idea, in the order of `read_idea`. A row marked
/// `shared` reads with the source `shared` (2.2).
const COLUMNS: &str = "idea_id, title, body, summary, transcript, CASE shared WHEN 1 THEN 'shared' ELSE source END,
    created_ms, device_id, COALESCE(talk_id, ''), edited_ms, url";

/// The columns of an idea in a list: the same, with an empty transcript.
const LISTED: &str = "idea_id, title, body, summary, '', CASE shared WHEN 1 THEN 'shared' ELSE source END,
    created_ms, device_id, COALESCE(talk_id, ''), edited_ms, url";

/// The cleanup of 2.2: the photos with no place saved before `?1`. The
/// partial index `idea_photo_unplaced` finds them with no read of a photo.
const CLEANUP: &str = "DELETE FROM idea_photo WHERE place IS NULL AND saved_ms < ?1";

fn deletion_key(id: &str) -> String {
    format!("idea.deleted:{id}")
}

/// The columns of a photo with no bytes, in the order of `read_photo`.
const PHOTO_COLUMNS: &str = "photo_id, media_type, width, height, length(data)";

/// The ideas that `find_ideas` gives at most (CONTRACTS-10.md 5.6).
const FOUND_MAX: i64 = 10;

/// One idea that `find_ideas` found, and when it was made, as the agent says
/// it: `Today at 14:05`, `Yesterday at 09:30`, or `Monday 17 November 2026`,
/// in the time zone of the host.
// Not `Eq`: `pb::Idea` holds `IdeaPhoto` messages since part 15, and prost
// derives no `Eq` for a message with a message field.
#[derive(Debug, Clone, PartialEq)]
pub struct FoundIdea {
    /// With no transcript.
    pub idea: pb::Idea,
    pub date: String,
}

impl Store {
    /// Old devices can retry both the idea and its photos after a long time offline.
    pub(crate) fn check_idea_not_deleted(&self, id: &str) -> Result<()> {
        if self.engine_value(&deletion_key(id))?.is_some() {
            return Err(StoreError::Refused("This idea was deleted.".into()));
        }
        Ok(())
    }

    /// Remove one saved revision. Build it needs its photos until its ask leaves 'starting'.
    pub fn delete_idea(&self, target: &pb::DeleteIdea) -> Result<()> {
        let id = &target.idea_id;
        if !bastion_protocol::ids::is_lower_uuid(id) || target.created_ms <= 0 || target.edited_ms < 0 {
            return Err(StoreError::Invalid("A saved idea ID and its revision are required.".into()));
        }
        let tx = rusqlite::Transaction::new_unchecked(self.conn(), rusqlite::TransactionBehavior::Immediate)?;
        let revision: Option<(i64, i64)> = tx
            .query_row("SELECT created_ms, edited_ms FROM idea WHERE idea_id = ?1", [id], |row| {
                Ok((row.get(0)?, row.get(1)?))
            })
            .optional()?;
        let revision = revision.ok_or_else(|| StoreError::NotFound("This idea is no longer available.".into()))?;
        if revision != (target.created_ms, target.edited_ms) {
            return Err(StoreError::Refused("This idea changed. Review it again before deleting it.".into()));
        }
        let starting: bool = tx.query_row(
            "SELECT EXISTS(SELECT 1 FROM ask WHERE door = 'idea' AND source_id = ?1 AND state = 'starting')",
            [id],
            |row| row.get(0),
        )?;
        if starting {
            return Err(StoreError::Refused(
                "A build is starting from this idea. Wait until it starts.".into(),
            ));
        }
        self.set_engine_value(&deletion_key(id), "1")?;
        tx.execute("DELETE FROM idea_photo WHERE idea_id = ?1", [id])?;
        tx.execute("DELETE FROM idea WHERE idea_id = ?1", [id])?;
        tx.commit()?;
        Ok(())
    }

    /// Saves `idea` and answers the idea as stored, with its photos
    /// (CONTRACTS-15.md section 3, the rules in their order).
    ///
    /// A stored `idea_id` whose `edited_ms` is not below `idea.edited_ms` (a
    /// retry, or an older edit that came late): nothing changes, and the
    /// answer is the stored idea, before any look at the photos. Else the
    /// photos are `idea.photos` by their `photo_id`, in their order; each
    /// must be stored with this `idea_id` (`put_idea_photo`), else
    /// `StoreError::Refused` with the text of section 3, and nothing changes.
    ///
    /// An `idea_id` that no idea has: the idea is written with `saved_ms`,
    /// the source `shared` as `typed` with `shared` 1. One that is stored:
    /// its `title`, `body`, `url` and `edited_ms` change, and nothing else of
    /// the row (2.2, "An edit"), its source and its mark included. Both give
    /// the listed photos their `place` 0, 1, 2… and delete the other photos
    /// of the idea, in the same transaction; a photo whose place stays is
    /// not written.
    pub fn save_idea(&self, idea: &pb::Idea, saved_ms: u64) -> Result<pb::Idea> {
        let saved_ms = i64::try_from(saved_ms).map_err(|_| StoreError::Invalid(format!("idea.saved_ms does not fit: {saved_ms}")))?;
        let tx = self.conn.unchecked_transaction()?;
        self.check_idea_not_deleted(&idea.idea_id)?;
        let stored: Option<i64> = tx
            .query_row("SELECT edited_ms FROM idea WHERE idea_id = ?1", [&idea.idea_id], |row| row.get(0))
            .optional()?;
        if stored.is_some_and(|stored| stored >= idea.edited_ms) {
            drop(tx);
            return self
                .idea(&idea.idea_id)?
                .ok_or_else(|| StoreError::Corrupt(format!("idea {} went during its save", idea.idea_id)));
        }
        for photo in &idea.photos {
            let there: bool = tx.query_row(
                "SELECT EXISTS (SELECT 1 FROM idea_photo WHERE photo_id = ?1 AND idea_id = ?2)",
                params![photo.photo_id, idea.idea_id],
                |row| row.get(0),
            )?;
            if !there {
                return Err(StoreError::Refused(format!(
                    "Photo {} is not on this host. Send it first.",
                    photo.photo_id
                )));
            }
        }
        if stored.is_none() {
            // The share sheet's mark: the `CHECK` of `source` knows two words.
            let (source, shared) = match idea.source.as_str() {
                "shared" => ("typed", 1),
                source => (source, 0),
            };
            tx.execute(
                "INSERT INTO idea (idea_id, title, body, summary, transcript, source, created_ms, device_id, saved_ms, talk_id,
                     edited_ms, url, shared)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, NULLIF(?10, ''), ?11, ?12, ?13)",
                params![
                    idea.idea_id,
                    idea.title,
                    idea.body,
                    idea.summary,
                    idea.transcript,
                    source,
                    idea.created_ms,
                    idea.device_id,
                    saved_ms,
                    idea.talk_id,
                    idea.edited_ms,
                    idea.url,
                    shared
                ],
            )?;
        } else {
            tx.execute(
                "UPDATE idea SET title = ?2, body = ?3, url = ?4, edited_ms = ?5 WHERE idea_id = ?1",
                params![idea.idea_id, idea.title, idea.body, idea.url, idea.edited_ms],
            )?;
        }
        // The photos that the list leaves out go. A listed photo is written
        // only when its place changes: an update rewrites the whole row, bytes and all.
        let listed = vec!["?"; idea.photos.len()].join(", ");
        tx.execute(
            &format!("DELETE FROM idea_photo WHERE idea_id = ? AND photo_id NOT IN ({listed})"),
            rusqlite::params_from_iter(std::iter::once(&idea.idea_id).chain(idea.photos.iter().map(|photo| &photo.photo_id))),
        )?;
        for (place, photo) in idea.photos.iter().enumerate() {
            tx.execute(
                "UPDATE idea_photo SET place = ?3 WHERE photo_id = ?1 AND idea_id = ?2 AND place IS NOT ?3",
                params![photo.photo_id, idea.idea_id, place as i64],
            )?;
        }
        tx.commit()?;
        self.idea(&idea.idea_id)?
            .ok_or_else(|| StoreError::Corrupt(format!("idea {} is not there after its save", idea.idea_id)))
    }

    /// The whole idea, its transcript included, with its photos (no bytes).
    /// The transcript of an idea of a talk is the talk's lines, one
    /// `Owner: …` or `Agent: …` for each, in `seq` order (CONTRACTS-11.md
    /// 2.2). `None`: no such idea.
    pub fn idea(&self, idea_id: &str) -> Result<Option<pb::Idea>> {
        let found = self
            .conn
            .query_row(&format!("SELECT {COLUMNS} FROM idea WHERE idea_id = ?1"), [idea_id], read_idea)
            .optional()?;
        let Some(mut idea) = found else { return Ok(None) };
        if !idea.talk_id.is_empty() {
            idea.transcript = self
                .talk_lines(&idea.talk_id)?
                .iter()
                .map(crate::talks::said)
                .collect::<Vec<_>>()
                .join("\n");
        }
        idea.photos = self.photos_of(idea_id)?;
        Ok(Some(idea))
    }

    /// The ideas of a talk, oldest first, each with an empty transcript and
    /// no photos (`read_talk`, and the titles that a resume gives the agent).
    pub fn ideas_of_talk(&self, talk_id: &str) -> Result<Vec<pb::Idea>> {
        let mut statement = self.conn.prepare(&format!(
            "SELECT {LISTED} FROM idea WHERE talk_id = ?1 ORDER BY created_ms, idea_id"
        ))?;
        Ok(statement
            .query_map([talk_id], read_idea)?
            .collect::<std::result::Result<Vec<_>, _>>()?)
    }

    /// The tool `find_ideas` of the voice agent (CONTRACTS-11.md section 4),
    /// over every idea of the host: `query` trimmed; empty gives the newest
    /// 10; else the ideas whose title, body, summary or link holds it
    /// (CONTRACTS-15.md 2.2), ignoring the case of ASCII letters (SQLite
    /// `lower()`), newest first, at most 10. Each with no transcript, with
    /// its photos (no bytes), and its date in the time zone of the host
    /// (SQLite `localtime`, so `TZ` counts), seen from `now_ms`.
    pub fn find_ideas(&self, query: &str, now_ms: i64) -> Result<Vec<FoundIdea>> {
        // `instr` and not `LIKE`: a `%` or `_` of the query is a character like any other.
        let mut statement = self.conn.prepare(&format!(
            "SELECT {LISTED},
                CASE date(created_ms / 1000, 'unixepoch', 'localtime')
                  WHEN date(?2 / 1000, 'unixepoch', 'localtime') THEN 0
                  WHEN date(?2 / 1000, 'unixepoch', 'localtime', '-1 day') THEN 1
                  ELSE 2 END,
                strftime('%H:%M %w %d %m %Y', created_ms / 1000, 'unixepoch', 'localtime')
             FROM idea
             WHERE ?1 = '' OR instr(lower(title), lower(?1)) > 0 OR instr(lower(body), lower(?1)) > 0
                OR instr(lower(summary), lower(?1)) > 0 OR instr(lower(url), lower(?1)) > 0
             ORDER BY created_ms DESC, idea_id DESC LIMIT ?3"
        ))?;
        let rows = statement.query_map(params![query.trim(), now_ms, FOUND_MAX], |row| {
            let day: i64 = row.get(11)?;
            let local: String = row.get(12)?;
            Ok((read_idea(row)?, day, local))
        })?;
        let mut found = Vec::new();
        for row in rows {
            let (idea, day, local) = row?;
            let date = spoken_date(day, &local).ok_or_else(|| StoreError::Corrupt(format!("the date of idea {}", idea.idea_id)))?;
            found.push(FoundIdea { idea, date });
        }
        if found.is_empty() {
            return Ok(found);
        }
        let listed = vec!["?"; found.len()].join(", ");
        let mut photos = self.photos_by_idea(&listed, rusqlite::params_from_iter(found.iter().map(|found| &found.idea.idea_id)))?;
        for found in &mut found {
            found.idea.photos = photos.remove(&found.idea.idea_id).unwrap_or_default();
        }
        Ok(found)
    }

    /// The ideas, newest first by `created_ms`, then by `idea_id`, each with
    /// an empty `transcript` and its photos (no bytes) (2.2). At most
    /// `IDEA_LIST_MAX`, and the list stops at the first idea that would take
    /// the encoded `ideas`, photos counted, above `IDEA_LIST_BYTES`: the rows
    /// after it are not read.
    pub fn list_ideas(&self) -> Result<Vec<pb::Idea>> {
        const NEWEST: &str = "SELECT idea_id FROM idea ORDER BY created_ms DESC, idea_id DESC LIMIT ?1";
        let mut photos = self.photos_by_idea(NEWEST, [IDEA_LIST_MAX as i64])?;
        let mut statement = self.conn.prepare(&format!(
            "SELECT {LISTED} FROM idea ORDER BY created_ms DESC, idea_id DESC LIMIT ?1"
        ))?;
        let mut rows = statement.query([IDEA_LIST_MAX as i64])?;
        let (mut ideas, mut bytes) = (Vec::new(), 0usize);
        while let Some(row) = rows.next()? {
            let mut idea = read_idea(row)?;
            idea.photos = photos.remove(&idea.idea_id).unwrap_or_default();
            // What the idea adds to the encoded `IdeaList`: its tag, its length and its bytes.
            let adds = prost::encoding::message::encoded_len(1, &idea);
            if bytes + adds > IDEA_LIST_BYTES {
                break;
            }
            bytes += adds;
            ideas.push(idea);
        }
        Ok(ideas)
    }

    /// Keeps one photo of `put_idea_photo` (CONTRACTS-15.md section 3) from
    /// the device `device_id` at `now_ms`, with no place until a save lists
    /// it, and answers it with no bytes. The idea need not exist yet.
    ///
    /// First, and kept whatever comes next, the cleanup of 2.2: one `DELETE`
    /// of every photo with no place saved more than `IDEA_PHOTO_UNPLACED_MS`
    /// before `now_ms`. Then a `photo_id` that is stored with this idea
    /// changes nothing and answers the stored photo (a retry); stored with
    /// another idea, `StoreError::Invalid`. An idea that holds
    /// `2 × IDEA_PHOTOS_MAX` photos, placed or not: `StoreError::Full`.
    pub fn put_idea_photo(&self, put: &pb::PutIdeaPhoto, device_id: &str, now_ms: u64) -> Result<pb::IdeaPhoto> {
        let now_ms = i64::try_from(now_ms).map_err(|_| StoreError::Invalid(format!("idea_photo.saved_ms does not fit: {now_ms}")))?;
        let bytes = u32::try_from(put.data.len()).map_err(|_| StoreError::Invalid("data is too large".to_string()))?;
        self.conn.execute(CLEANUP, [now_ms.saturating_sub(IDEA_PHOTO_UNPLACED_MS as i64)])?;
        let tx = self.conn.unchecked_transaction()?;
        self.check_idea_not_deleted(&put.idea_id)?;
        let stored = tx
            .query_row(
                &format!("SELECT {PHOTO_COLUMNS}, idea_id FROM idea_photo WHERE photo_id = ?1"),
                [&put.photo_id],
                |row| Ok((read_photo(row)?, row.get::<_, String>(5)?)),
            )
            .optional()?;
        if let Some((photo, idea_id)) = stored {
            if idea_id != put.idea_id {
                return Err(StoreError::Invalid(format!("photo_id {} is a photo of another idea", put.photo_id)));
            }
            return Ok(photo);
        }
        let held: i64 = tx.query_row("SELECT count(*) FROM idea_photo WHERE idea_id = ?1", [&put.idea_id], |row| {
            row.get(0)
        })?;
        if held >= 2 * IDEA_PHOTOS_MAX as i64 {
            return Err(StoreError::Full("This idea has too many photos waiting.".to_string()));
        }
        tx.execute(
            "INSERT INTO idea_photo (photo_id, idea_id, place, media_type, width, height, data, device_id, saved_ms)
             VALUES (?1, ?2, NULL, ?3, ?4, ?5, ?6, ?7, ?8)",
            params![
                put.photo_id,
                put.idea_id,
                put.media_type,
                put.width,
                put.height,
                put.data,
                device_id,
                now_ms
            ],
        )?;
        tx.commit()?;
        Ok(pb::IdeaPhoto {
            photo_id: put.photo_id.clone(),
            media_type: put.media_type.clone(),
            width: put.width,
            height: put.height,
            bytes,
        })
    }

    /// The bytes of one stored photo, placed or not (`read_idea_photo`).
    /// `None`: no such photo.
    pub fn idea_photo_data(&self, photo_id: &str) -> Result<Option<pb::IdeaPhotoData>> {
        Ok(self
            .conn
            .query_row(
                "SELECT photo_id, media_type, data FROM idea_photo WHERE photo_id = ?1",
                [photo_id],
                |row| {
                    Ok(pb::IdeaPhotoData {
                        photo_id: row.get(0)?,
                        media_type: row.get(1)?,
                        data: row.get(2)?,
                    })
                },
            )
            .optional()?)
    }

    /// The placed photos of the ideas whose IDs the SQL `ideas` gives, by
    /// idea, each in the order of `place`, with no bytes. One query for all
    /// of them, not one for each idea.
    fn photos_by_idea(&self, ideas: &str, params: impl rusqlite::Params) -> Result<HashMap<String, Vec<pb::IdeaPhoto>>> {
        let mut statement = self.conn.prepare(&format!(
            "SELECT {PHOTO_COLUMNS}, idea_id FROM idea_photo
             WHERE place IS NOT NULL AND idea_id IN ({ideas}) ORDER BY idea_id, place"
        ))?;
        let mut rows = statement.query(params)?;
        let mut photos: HashMap<String, Vec<pb::IdeaPhoto>> = HashMap::new();
        while let Some(row) = rows.next()? {
            photos.entry(row.get(5)?).or_default().push(read_photo(row)?);
        }
        Ok(photos)
    }

    /// The placed photos of an idea, in the order of `place`, with no bytes.
    fn photos_of(&self, idea_id: &str) -> Result<Vec<pb::IdeaPhoto>> {
        let mut statement = self.conn.prepare_cached(&format!(
            "SELECT {PHOTO_COLUMNS} FROM idea_photo WHERE idea_id = ?1 AND place IS NOT NULL ORDER BY place"
        ))?;
        Ok(statement
            .query_map([idea_id], read_photo)?
            .collect::<std::result::Result<Vec<_>, _>>()?)
    }
}

/// One row of `COLUMNS` (or `LISTED`) as an idea, with no photos.
fn read_idea(row: &rusqlite::Row<'_>) -> rusqlite::Result<pb::Idea> {
    Ok(pb::Idea {
        idea_id: row.get(0)?,
        title: row.get(1)?,
        body: row.get(2)?,
        summary: row.get(3)?,
        transcript: row.get(4)?,
        source: row.get(5)?,
        created_ms: row.get(6)?,
        device_id: row.get(7)?,
        talk_id: row.get(8)?,
        edited_ms: row.get(9)?,
        url: row.get(10)?,
        photos: Vec::new(),
    })
}

/// One row of `PHOTO_COLUMNS` as a photo.
fn read_photo(row: &rusqlite::Row<'_>) -> rusqlite::Result<pb::IdeaPhoto> {
    Ok(pb::IdeaPhoto {
        photo_id: row.get(0)?,
        media_type: row.get(1)?,
        width: row.get(2)?,
        height: row.get(3)?,
        bytes: row.get(4)?,
    })
}

/// The date of `find_ideas`: `day` 0 is today, 1 yesterday; `local` is
/// `HH:MM w dd mm yyyy` in the time zone of the host (`w` 0 is Sunday).
/// `None`: not that form.
fn spoken_date(day: i64, local: &str) -> Option<String> {
    const WEEKDAYS: [&str; 7] = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];
    const MONTHS: [&str; 12] = [
        "January",
        "February",
        "March",
        "April",
        "May",
        "June",
        "July",
        "August",
        "September",
        "October",
        "November",
        "December",
    ];
    let mut parts = local.split(' ');
    let (time, weekday, date, month, year) = (parts.next()?, parts.next()?, parts.next()?, parts.next()?, parts.next()?);
    Some(match day {
        0 => format!("Today at {time}"),
        1 => format!("Yesterday at {time}"),
        _ => format!(
            "{} {} {} {year}",
            WEEKDAYS.get(weekday.parse::<usize>().ok()?)?,
            date.parse::<u32>().ok()?,
            MONTHS.get(month.parse::<usize>().ok()?.checked_sub(1)?)?
        ),
    })
}

#[cfg(test)]
mod tests {
    use prost::Message;

    use super::*;

    fn idea(idea_id: &str, created_ms: i64) -> pb::Idea {
        pb::Idea {
            idea_id: idea_id.into(),
            title: format!("Idea {idea_id}"),
            body: "The points.".into(),
            summary: "Short.".into(),
            transcript: "Owner: hello\nAgent: hi".into(),
            source: "voice".into(),
            created_ms,
            device_id: "phone".into(),
            talk_id: String::new(),
            ..Default::default()
        }
    }

    #[test]
    fn e1001_a_second_save_of_the_same_id_changes_nothing() {
        let store = Store::open_in_memory(1).expect("store");
        let first = store.save_idea(&idea("a", 10), 100).expect("save");
        assert_eq!(first, idea("a", 10));
        let mut other = idea("a", 99);
        other.title = "Another title".into();
        assert_eq!(store.save_idea(&other, 200).expect("save again"), first);
        let saved: i64 = store
            .conn
            .query_row("SELECT saved_ms FROM idea WHERE idea_id = 'a'", [], |row| row.get(0))
            .expect("saved_ms");
        assert_eq!(saved, 100);
    }

    #[test]
    fn e1001_the_source_must_be_voice_or_typed() {
        let store = Store::open_in_memory(1).expect("store");
        let mut bad = idea("a", 10);
        bad.source = "spoken".into();
        assert!(matches!(store.save_idea(&bad, 1), Err(StoreError::Sql(_))));
        assert_eq!(store.idea("a").expect("read"), None);
    }

    #[test]
    fn e1001_the_list_is_newest_first_with_no_transcript() {
        let store = Store::open_in_memory(1).expect("store");
        for (id, created) in [("b", 20), ("a", 20), ("c", 30), ("d", 10)] {
            store.save_idea(&idea(id, created), 1).expect("save");
        }
        let list = store.list_ideas().expect("list");
        let ids: Vec<&str> = list.iter().map(|idea| idea.idea_id.as_str()).collect();
        assert_eq!(ids, ["c", "b", "a", "d"]);
        assert!(list.iter().all(|idea| idea.transcript.is_empty()));
        assert_eq!(store.idea("c").expect("read").expect("there").transcript, "Owner: hello\nAgent: hi");
    }

    #[test]
    fn e1001_the_list_stops_at_its_count_and_at_its_bytes() {
        let store = Store::open_in_memory(1).expect("store");
        for n in 0..IDEA_LIST_MAX + 5 {
            store.save_idea(&idea(&format!("{n:05}"), n as i64), 1).expect("save");
        }
        let list = store.list_ideas().expect("list");
        assert_eq!(list.len(), IDEA_LIST_MAX);
        assert_eq!(list[0].idea_id, format!("{:05}", IDEA_LIST_MAX + 4));

        // Big bodies: the list stops before the bytes pass the budget.
        let store = Store::open_in_memory(1).expect("store");
        let body = "x".repeat(16_000);
        for n in 0..60 {
            let mut big = idea(&format!("{n:03}"), n);
            big.body = body.clone();
            store.save_idea(&big, 1).expect("save");
        }
        let list = store.list_ideas().expect("list");
        let encoded = pb::IdeaList { ideas: list.clone() }.encoded_len();
        assert!(encoded <= IDEA_LIST_BYTES, "{encoded}");
        assert!(list.len() < 60 && !list.is_empty(), "{}", list.len());
        // One more idea would have passed the budget.
        let mut more = list.clone();
        let mut next = store.idea(&format!("{:03}", 59 - list.len())).expect("read").expect("there");
        next.transcript.clear();
        more.push(next);
        assert!(pb::IdeaList { ideas: more }.encoded_len() > IDEA_LIST_BYTES);
    }

    /// What a put keeps of its caller and its time, and the place that a
    /// save gives: none of them is in a read.
    #[test]
    fn e1501_a_photo_keeps_its_device_and_time_and_gets_its_place_at_the_save() {
        let store = Store::open_in_memory(1).expect("store");
        let put = |photo_id: &str| pb::PutIdeaPhoto {
            photo_id: photo_id.into(),
            idea_id: "i".into(),
            media_type: "image/jpeg".into(),
            width: 2,
            height: 3,
            data: vec![0xFF, 0xD8, 0xFF, 0],
        };
        let row = |photo_id: &str| -> (String, i64, Option<i64>) {
            store
                .conn
                .query_row(
                    "SELECT device_id, saved_ms, place FROM idea_photo WHERE photo_id = ?1",
                    [photo_id],
                    |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)),
                )
                .expect("the row")
        };
        store.put_idea_photo(&put("p1"), "phone", 500).expect("put");
        store.put_idea_photo(&put("p2"), "phone", 600).expect("put");
        assert_eq!(row("p1"), ("phone".to_string(), 500, None));
        store.put_idea_photo(&put("p1"), "mac", 700).expect("a retry");
        assert_eq!(row("p1"), ("phone".to_string(), 500, None), "a retry changes nothing");

        let mut listed = idea("i", 10);
        listed.photos = ["p2", "p1"]
            .map(|photo_id| pb::IdeaPhoto {
                photo_id: photo_id.into(),
                ..Default::default()
            })
            .to_vec();
        store.save_idea(&listed, 800).expect("save");
        assert_eq!(row("p2").2, Some(0));
        assert_eq!(row("p1").2, Some(1));
    }

    /// A save writes a photo row only when its place changes, since an
    /// update rewrites the bytes too: a title-only edit writes the idea
    /// alone. Counted with SQLite's `total_changes`.
    #[test]
    fn e1501_a_save_writes_only_the_photos_whose_place_changes() {
        let store = Store::open_in_memory(1).expect("store");
        let put = |photo_id: &str| pb::PutIdeaPhoto {
            photo_id: photo_id.into(),
            idea_id: "i".into(),
            media_type: "image/jpeg".into(),
            width: 2,
            height: 3,
            data: vec![0xFF, 0xD8, 0xFF, 0],
        };
        for photo_id in ["a", "b", "c"] {
            store.put_idea_photo(&put(photo_id), "phone", 500).expect("put");
        }
        let save = |edited_ms: i64, photos: &[&str]| {
            let mut idea = idea("i", 10);
            idea.edited_ms = edited_ms;
            idea.photos = photos
                .iter()
                .map(|photo_id| pb::IdeaPhoto {
                    photo_id: photo_id.to_string(),
                    ..Default::default()
                })
                .collect();
            let before = store.conn.total_changes();
            let saved = store.save_idea(&idea, 800).expect("save");
            (store.conn.total_changes() - before, saved)
        };
        let ids = |saved: &pb::Idea| saved.photos.iter().map(|photo| photo.photo_id.clone()).collect::<Vec<_>>();
        // The new idea and its three places.
        assert_eq!(save(0, &["a", "b", "c"]).0, 4);
        // A title-only edit: the idea row and no photo.
        assert_eq!(save(1, &["a", "b", "c"]).0, 1);
        // b and c swap: two places change.
        let (changes, saved) = save(2, &["a", "c", "b"]);
        assert_eq!((changes, ids(&saved)), (3, vec!["a".to_string(), "c".into(), "b".into()]));
        // c goes, b moves up: one delete, one place.
        let (changes, saved) = save(3, &["a", "b"]);
        assert_eq!((changes, ids(&saved)), (3, vec!["a".to_string(), "b".into()]));
        // None listed: both go.
        let (changes, saved) = save(4, &[]);
        assert_eq!((changes, saved.photos.len()), (3, 0));
    }

    /// The list and `find_ideas` read the photos of all their ideas in one
    /// query, and give what a read of each idea gives: the same ideas in the
    /// same order, each with its own placed photos in their order.
    #[test]
    fn e1501_the_list_and_find_give_each_idea_its_own_photos() {
        let store = Store::open_in_memory(1).expect("store");
        let put = |photo_id: &str, idea_id: &str| pb::PutIdeaPhoto {
            photo_id: photo_id.into(),
            idea_id: idea_id.into(),
            media_type: "image/jpeg".into(),
            width: 2,
            height: 3,
            data: vec![0xFF, 0xD8, 0xFF, 0],
        };
        let plan: [(&str, i64, &[&str]); 5] = [
            ("a", 10, &[]),
            ("b", 20, &["b1"]),
            ("c", 20, &["c3", "c1", "c2"]),
            ("d", 30, &["d1", "d2"]),
            ("e", 5, &[]),
        ];
        for (idea_id, created_ms, photos) in plan {
            for photo_id in photos {
                store.put_idea_photo(&put(photo_id, idea_id), "phone", 100).expect("put");
            }
            let mut saved = idea(idea_id, created_ms);
            saved.photos = photos
                .iter()
                .map(|photo_id| pb::IdeaPhoto {
                    photo_id: photo_id.to_string(),
                    ..Default::default()
                })
                .collect();
            store.save_idea(&saved, 100).expect("save");
        }
        // A photo that no save placed is in no list.
        store.put_idea_photo(&put("unplaced", "e"), "phone", 100).expect("put");

        // Each idea read alone, as the list gives it: no transcript.
        let one_by_one = |ids: &[&str]| -> Vec<pb::Idea> {
            ids.iter()
                .map(|idea_id| pb::Idea {
                    transcript: String::new(),
                    ..store.idea(idea_id).expect("read").expect("there")
                })
                .collect()
        };
        let expected = one_by_one(&["d", "c", "b", "a", "e"]);
        let photo_ids = |idea: &pb::Idea| idea.photos.iter().map(|photo| photo.photo_id.clone()).collect::<Vec<_>>();
        assert_eq!(photo_ids(&expected[1]), ["c3", "c1", "c2"]);
        assert_eq!(store.list_ideas().expect("list"), expected);
        let found = |query: &str| -> Vec<pb::Idea> {
            store
                .find_ideas(query, 100)
                .expect("find")
                .into_iter()
                .map(|found| found.idea)
                .collect()
        };
        assert_eq!(found("idea"), expected);
        assert_eq!(found("Idea c"), one_by_one(&["c"]));
        assert_eq!(found("no such idea"), []);
    }

    /// The cleanup finds the old unplaced photos through the partial index
    /// of 2.1, so it reads no row of a photo that stays.
    #[test]
    fn e1501_the_cleanup_uses_the_index_of_unplaced_photos() {
        let store = Store::open_in_memory(1).expect("store");
        let plan: Vec<String> = store
            .conn
            .prepare(&format!("EXPLAIN QUERY PLAN {CLEANUP}"))
            .expect("plan")
            .query_map([0], |row| row.get(3))
            .expect("rows")
            .collect::<rusqlite::Result<_>>()
            .expect("plan");
        assert!(plan.iter().any(|step| step.contains("USING INDEX idea_photo_unplaced")), "{plan:?}");
    }
}
