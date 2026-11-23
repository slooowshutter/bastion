//! Card E1001. The table `idea`: the ideas of the voice agent and the typed
//! ones (CONTRACTS-10.md 2.1, 2.2). Migration `0008_part10.sql` makes it.
//!
//! The checks of a new idea (its ID, its sizes, its source) are the
//! engine's; the store keeps what it is given, and the `CHECK` of `source`
//! refuses anything but `voice` and `typed`.
//!
//! Card E1101 (CONTRACTS-11.md 2.2, section 4): `idea.talk_id`, the talk an
//! idea was said in (NULL for a typed idea and every idea of version 1). An
//! idea of a talk has no transcript of its own: `idea` reads the talk's
//! lines in its place, so the talk is stored once. `find_ideas` is the tool
//! of the voice agent.

use pitwall_core::limits::{IDEA_LIST_BYTES, IDEA_LIST_MAX};
use pitwall_protocol::pb;
use rusqlite::{OptionalExtension, params};

use crate::{Result, Store, StoreError};

/// The columns of a whole idea, in the order of `read_idea`.
const COLUMNS: &str = "idea_id, title, body, summary, transcript, source, created_ms, device_id, COALESCE(talk_id, '')";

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
    /// Writes `idea` with `saved_ms` when no idea has its `idea_id`, and
    /// answers the idea as stored. An `idea_id` that is there already
    /// changes nothing and answers the stored idea: a retry of a device
    /// after a lost answer (2.2).
    pub fn save_idea(&self, idea: &pb::Idea, saved_ms: u64) -> Result<pb::Idea> {
        let saved_ms = i64::try_from(saved_ms).map_err(|_| StoreError::Invalid(format!("idea.saved_ms does not fit: {saved_ms}")))?;
        self.conn.execute(
            // Only a row with this ID is let be: `OR IGNORE` would also pass over the `CHECK` of `source`.
            "INSERT INTO idea (idea_id, title, body, summary, transcript, source, created_ms, device_id, saved_ms, talk_id)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, NULLIF(?10, '')) ON CONFLICT (idea_id) DO NOTHING",
            params![
                idea.idea_id,
                idea.title,
                idea.body,
                idea.summary,
                idea.transcript,
                idea.source,
                idea.created_ms,
                idea.device_id,
                saved_ms,
                idea.talk_id
            ],
        )?;
        self.idea(&idea.idea_id)?
            .ok_or_else(|| StoreError::Corrupt(format!("idea {} is not there after its save", idea.idea_id)))
    }

    /// The whole idea, its transcript included. The transcript of an idea
    /// of a talk is the talk's lines, one `Owner: …` or `Agent: …` for
    /// each, in `seq` order (CONTRACTS-11.md 2.2). `None`: no such idea.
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
        Ok(Some(idea))
    }

    /// The ideas of a talk, oldest first, each with an empty transcript
    /// (`read_talk`, and the titles that a resume gives the agent).
    pub fn ideas_of_talk(&self, talk_id: &str) -> Result<Vec<pb::Idea>> {
        let mut statement = self.conn.prepare(
            "SELECT idea_id, title, body, summary, '', source, created_ms, device_id, COALESCE(talk_id, '') FROM idea
             WHERE talk_id = ?1 ORDER BY created_ms, idea_id",
        )?;
        Ok(statement
            .query_map([talk_id], read_idea)?
            .collect::<std::result::Result<Vec<_>, _>>()?)
    }

    /// The tool `find_ideas` of the voice agent (CONTRACTS-11.md section 4),
    /// over every idea of the host: `query` trimmed; empty gives the newest
    /// 10; else the ideas whose title, body or summary holds it, ignoring
    /// the case of ASCII letters (SQLite `lower()`), newest first, at most
    /// 10. Each with no transcript, and its date in the time zone of the
    /// host (SQLite `localtime`, so `TZ` counts), seen from `now_ms`.
    pub fn find_ideas(&self, query: &str, now_ms: i64) -> Result<Vec<FoundIdea>> {
        // `instr` and not `LIKE`: a `%` or `_` of the query is a character like any other.
        let mut statement = self.conn.prepare(
            "SELECT idea_id, title, body, summary, '', source, created_ms, device_id, COALESCE(talk_id, ''),
                CASE date(created_ms / 1000, 'unixepoch', 'localtime')
                  WHEN date(?2 / 1000, 'unixepoch', 'localtime') THEN 0
                  WHEN date(?2 / 1000, 'unixepoch', 'localtime', '-1 day') THEN 1
                  ELSE 2 END,
                strftime('%H:%M %w %d %m %Y', created_ms / 1000, 'unixepoch', 'localtime')
             FROM idea
             WHERE ?1 = '' OR instr(lower(title), lower(?1)) > 0 OR instr(lower(body), lower(?1)) > 0
                OR instr(lower(summary), lower(?1)) > 0
             ORDER BY created_ms DESC, idea_id DESC LIMIT ?3",
        )?;
        let rows = statement.query_map(params![query.trim(), now_ms, FOUND_MAX], |row| {
            let day: i64 = row.get(9)?;
            let local: String = row.get(10)?;
            Ok((read_idea(row)?, day, local))
        })?;
        let mut found = Vec::new();
        for row in rows {
            let (idea, day, local) = row?;
            let date = spoken_date(day, &local).ok_or_else(|| StoreError::Corrupt(format!("the date of idea {}", idea.idea_id)))?;
            found.push(FoundIdea { idea, date });
        }
        Ok(found)
    }

    /// The ideas, newest first by `created_ms`, then by `idea_id`, each with
    /// an empty `transcript` (2.2). At most `IDEA_LIST_MAX`, and the list
    /// stops at the first idea that would take the encoded `ideas` above
    /// `IDEA_LIST_BYTES`: the rows after it are not read.
    pub fn list_ideas(&self) -> Result<Vec<pb::Idea>> {
        let mut statement = self.conn.prepare(
            "SELECT idea_id, title, body, summary, '', source, created_ms, device_id, COALESCE(talk_id, '') FROM idea
             ORDER BY created_ms DESC, idea_id DESC LIMIT ?1",
        )?;
        let mut rows = statement.query([IDEA_LIST_MAX as i64])?;
        let (mut ideas, mut bytes) = (Vec::new(), 0usize);
        while let Some(row) = rows.next()? {
            let idea = read_idea(row)?;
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
}

/// One row of `COLUMNS` as an idea.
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
        // Part 15: E1501 reads them (CONTRACTS-15.md 2.1).
        edited_ms: 0,
        url: String::new(),
        photos: Vec::new(),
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
}
