//! Card E1001. The table `idea`: the ideas of the voice agent and the typed
//! ones (CONTRACTS-10.md 2.1, 2.2). Migration `0008_part10.sql` makes it.
//!
//! The checks of a new idea (its ID, its sizes, its source) are the
//! engine's; the store keeps what it is given, and the `CHECK` of `source`
//! refuses anything but `voice` and `typed`.

use pitwall_core::limits::{IDEA_LIST_BYTES, IDEA_LIST_MAX};
use pitwall_protocol::pb;
use rusqlite::{OptionalExtension, params};

use crate::{Result, Store, StoreError};

/// The columns of a whole idea, in the order of `read_idea`.
const COLUMNS: &str = "idea_id, title, body, summary, transcript, source, created_ms, device_id";

impl Store {
    /// Writes `idea` with `saved_ms` when no idea has its `idea_id`, and
    /// answers the idea as stored. An `idea_id` that is there already
    /// changes nothing and answers the stored idea: a retry of a device
    /// after a lost answer (2.2).
    pub fn save_idea(&self, idea: &pb::Idea, saved_ms: u64) -> Result<pb::Idea> {
        let saved_ms = i64::try_from(saved_ms).map_err(|_| StoreError::Invalid(format!("idea.saved_ms does not fit: {saved_ms}")))?;
        self.conn.execute(
            // Only a row with this ID is let be: `OR IGNORE` would also pass over the `CHECK` of `source`.
            "INSERT INTO idea (idea_id, title, body, summary, transcript, source, created_ms, device_id, saved_ms)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9) ON CONFLICT (idea_id) DO NOTHING",
            params![
                idea.idea_id,
                idea.title,
                idea.body,
                idea.summary,
                idea.transcript,
                idea.source,
                idea.created_ms,
                idea.device_id,
                saved_ms
            ],
        )?;
        self.idea(&idea.idea_id)?
            .ok_or_else(|| StoreError::Corrupt(format!("idea {} is not there after its save", idea.idea_id)))
    }

    /// The whole idea, its transcript included. `None`: no such idea.
    pub fn idea(&self, idea_id: &str) -> Result<Option<pb::Idea>> {
        Ok(self
            .conn
            .query_row(&format!("SELECT {COLUMNS} FROM idea WHERE idea_id = ?1"), [idea_id], read_idea)
            .optional()?)
    }

    /// The ideas, newest first by `created_ms`, then by `idea_id`, each with
    /// an empty `transcript` (2.2). At most `IDEA_LIST_MAX`, and the list
    /// stops at the first idea that would take the encoded `ideas` above
    /// `IDEA_LIST_BYTES`: the rows after it are not read.
    pub fn list_ideas(&self) -> Result<Vec<pb::Idea>> {
        let mut statement = self.conn.prepare(
            "SELECT idea_id, title, body, summary, '', source, created_ms, device_id FROM idea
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
        // Part 11: card E1101 reads `idea.talk_id`.
        talk_id: String::new(),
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
