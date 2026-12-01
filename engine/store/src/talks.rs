//! Card E1101. The tables `talk`, `talk_part` and `talk_line`: every talk
//! with the voice agent, in parts, and every line of it as it is said
//! (CONTRACTS-11.md 2.1, section 5). Migration `0009_part11.sql` makes them.
//!
//! A talk has parts: the first starts with it, each resume adds the next.
//! `seq` goes on across the parts, so the lines read as one text. A part
//! that runs has `ended_ms` 0 and `end_reason` ''; `end_reason` holds the
//! names of 2.1 (`stopped`, `agent`, …), a `TalkPart` the enum.

use bastion_core::limits::{TALK_FIRST_LINE_MAX_BYTES, TALK_LINES_MAX, TALK_LIST_BYTES, TALK_LIST_MAX};
use bastion_protocol::pb;
use bastion_protocol::pb::TalkEndReason;
use rusqlite::{OptionalExtension, params};

use crate::{Result, Store, StoreError};

/// A part that ended with a conversation of ElevenLabs and has no summary
/// yet: the start of the engine asks for it again (3.6).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PartToSummarize {
    pub talk_id: String,
    pub part: u32,
    pub conversation_id: String,
}

/// The columns of a part, in the order of `read_part`.
const PART_COLUMNS: &str = "part, conversation_id, device_id, started_ms, ended_ms, end_reason, summary";

/// The columns of a talk `t` with its counts, in the order of `read_head`.
/// `?2` is `now_ms`: a part that runs counts until then.
const HEAD_COLUMNS: &str = "t.talk_id, t.device_id, t.started_ms, t.title,
    COALESCE((SELECT text FROM talk_line l WHERE l.talk_id = t.talk_id AND l.who = 'owner' ORDER BY seq LIMIT 1), ''),
    (SELECT COUNT(*) FROM idea i WHERE i.talk_id = t.talk_id),
    (SELECT COALESCE(SUM(MAX(CASE WHEN p.end_reason = '' THEN ?2 ELSE p.ended_ms END - p.started_ms, 0)), 0)
       FROM talk_part p WHERE p.talk_id = t.talk_id)";

impl Store {
    /// Starts the next part of `talk_id` for `device_id` at `now_ms`, and
    /// answers its number: a new `talk_id` gets its row (no title yet) and
    /// part 1, a stored one part n+1 (3.2 step 3). One transaction.
    pub fn start_talk_part(&self, talk_id: &str, device_id: &str, now_ms: i64) -> Result<u32> {
        let tx = self.conn().unchecked_transaction()?;
        tx.execute(
            "INSERT INTO talk (talk_id, device_id, started_ms, title) VALUES (?1, ?2, ?3, '') ON CONFLICT (talk_id) DO NOTHING",
            params![talk_id, device_id, now_ms],
        )?;
        let part: u32 = tx.query_row(
            "SELECT COALESCE(MAX(part), 0) + 1 FROM talk_part WHERE talk_id = ?1",
            [talk_id],
            |row| row.get(0),
        )?;
        tx.execute(
            "INSERT INTO talk_part (talk_id, part, conversation_id, device_id, started_ms, ended_ms, end_reason, summary)
             VALUES (?1, ?2, '', ?3, ?4, 0, '', '')",
            params![talk_id, part, device_id, now_ms],
        )?;
        tx.commit()?;
        Ok(part)
    }

    /// The `conversation_id` that ElevenLabs gave a part.
    pub fn set_talk_conversation(&self, talk_id: &str, part: u32, conversation_id: &str) -> Result<()> {
        let changed = self.conn.execute(
            "UPDATE talk_part SET conversation_id = ?3 WHERE talk_id = ?1 AND part = ?2",
            params![talk_id, part, conversation_id],
        )?;
        if changed == 0 {
            return Err(StoreError::NotFound(format!("part {part} of talk {talk_id}")));
        }
        Ok(())
    }

    /// Adds a line of `who` (`owner` or `agent`) to a part, with the next
    /// `seq` of the talk, as given (the engine trims and cuts it). `None`:
    /// the talk holds `TALK_LINES_MAX` lines already, and nothing is stored.
    pub fn add_talk_line(&self, talk_id: &str, part: u32, who: &str, text: &str, at_ms: i64) -> Result<Option<pb::TalkLine>> {
        let tx = self.conn().unchecked_transaction()?;
        // Cached, as the insert: a talk adds a line each time someone speaks.
        let (count, seq): (i64, u32) = tx
            .prepare_cached("SELECT COUNT(*), COALESCE(MAX(seq), 0) + 1 FROM talk_line WHERE talk_id = ?1")?
            .query_row([talk_id], |row| Ok((row.get(0)?, row.get(1)?)))?;
        if count >= TALK_LINES_MAX as i64 {
            return Ok(None);
        }
        tx.prepare_cached("INSERT INTO talk_line (talk_id, seq, part, who, text, at_ms) VALUES (?1, ?2, ?3, ?4, ?5, ?6)")?
            .execute(params![talk_id, seq, part, who, text, at_ms])?;
        tx.commit()?;
        Ok(Some(pb::TalkLine {
            seq,
            who: who.to_string(),
            text: text.to_string(),
            at_ms,
            part,
        }))
    }

    /// `agent_response_correction` (3.3): the last `agent` line of the part
    /// whose text is `original` gets `corrected`, and keeps its `seq`.
    /// `None`: no such line, and nothing changed. The find and the change
    /// are one transaction.
    pub fn correct_talk_line(&self, talk_id: &str, part: u32, original: &str, corrected: &str) -> Result<Option<pb::TalkLine>> {
        let tx = self.conn.unchecked_transaction()?;
        let found = tx
            .query_row(
                "SELECT seq, at_ms FROM talk_line WHERE talk_id = ?1 AND part = ?2 AND who = 'agent' AND text = ?3
                 ORDER BY seq DESC LIMIT 1",
                params![talk_id, part, original],
                |row| Ok((row.get::<_, u32>(0)?, row.get::<_, i64>(1)?)),
            )
            .optional()?;
        let Some((seq, at_ms)) = found else { return Ok(None) };
        tx.execute(
            "UPDATE talk_line SET text = ?3 WHERE talk_id = ?1 AND seq = ?2",
            params![talk_id, seq, corrected],
        )?;
        tx.commit()?;
        Ok(Some(pb::TalkLine {
            seq,
            who: "agent".to_string(),
            text: corrected.to_string(),
            at_ms,
            part,
        }))
    }

    /// Ends a part that runs with `reason` at `ended_ms`. False: it had
    /// ended already, and nothing changed: an end is written once (3.5).
    /// `StoreError::Invalid` for `UNSPECIFIED`.
    pub fn end_talk_part(&self, talk_id: &str, part: u32, ended_ms: i64, reason: TalkEndReason) -> Result<bool> {
        if reason == TalkEndReason::Unspecified {
            return Err(StoreError::Invalid("a part ends with a reason".to_string()));
        }
        let changed = self.conn.execute(
            "UPDATE talk_part SET ended_ms = ?3, end_reason = ?4 WHERE talk_id = ?1 AND part = ?2 AND end_reason = ''",
            params![talk_id, part, ended_ms, reason_name(reason)],
        )?;
        Ok(changed == 1)
    }

    /// The start of the engine (2.1): every part that still runs ends
    /// `engine_stopped`, at the `at_ms` of its last line, else at its own
    /// start. Answers how many ended.
    pub fn end_running_talk_parts(&self) -> Result<usize> {
        Ok(self.conn.execute(
            "UPDATE talk_part SET end_reason = 'engine_stopped',
                ended_ms = COALESCE(
                  (SELECT MAX(at_ms) FROM talk_line l WHERE l.talk_id = talk_part.talk_id AND l.part = talk_part.part),
                  started_ms)
             WHERE end_reason = ''",
            [],
        )?)
    }

    /// The title and summary of a part from ElevenLabs (3.6): the summary
    /// goes in the part, the title in the talk while the talk has none, so
    /// a talk keeps the title of its first part.
    pub fn set_talk_summary(&self, talk_id: &str, part: u32, title: &str, summary: &str) -> Result<()> {
        let tx = self.conn().unchecked_transaction()?;
        tx.execute(
            "UPDATE talk_part SET summary = ?3 WHERE talk_id = ?1 AND part = ?2",
            params![talk_id, part, summary],
        )?;
        tx.execute(
            "UPDATE talk SET title = ?2 WHERE talk_id = ?1 AND title = ''",
            params![talk_id, title],
        )?;
        tx.commit()?;
        Ok(())
    }

    /// The parts that ended at `since_ms` or later with a conversation and
    /// no summary, oldest first (3.6, at the start of the engine).
    pub fn talk_parts_to_summarize(&self, since_ms: i64) -> Result<Vec<PartToSummarize>> {
        let mut statement = self.conn.prepare(
            "SELECT talk_id, part, conversation_id FROM talk_part
             WHERE end_reason != '' AND ended_ms >= ?1 AND conversation_id != '' AND summary = ''
             ORDER BY ended_ms, talk_id, part",
        )?;
        let rows = statement.query_map([since_ms], |row| {
            Ok(PartToSummarize {
                talk_id: row.get(0)?,
                part: row.get(1)?,
                conversation_id: row.get(2)?,
            })
        })?;
        Ok(rows.collect::<std::result::Result<Vec<_>, _>>()?)
    }

    /// Every line of a talk, in `seq` order.
    pub fn talk_lines(&self, talk_id: &str) -> Result<Vec<pb::TalkLine>> {
        let mut statement = self
            .conn
            .prepare("SELECT seq, who, text, at_ms, part FROM talk_line WHERE talk_id = ?1 ORDER BY seq")?;
        let rows = statement.query_map([talk_id], |row| {
            Ok(pb::TalkLine {
                seq: row.get(0)?,
                who: row.get(1)?,
                text: row.get(2)?,
                at_ms: row.get(3)?,
                part: row.get(4)?,
            })
        })?;
        Ok(rows.collect::<std::result::Result<Vec<_>, _>>()?)
    }

    /// `list_talks` (section 5): newest first by the start of the last part
    /// (a resumed talk comes to the top), then by `talk_id`. Each with its
    /// last part only and no lines and ideas. At most `TALK_LIST_MAX`, and
    /// the list stops at the first talk that would take the encoded `talks`
    /// above `TALK_LIST_BYTES`. A part that runs counts until `now_ms`.
    pub fn list_talks(&self, now_ms: i64) -> Result<Vec<pb::Talk>> {
        // One query for every talk with its counts and its last part. The
        // columns of the part come after the `HEAD_LEN` of the talk.
        let mut statement = self.conn.prepare(&format!(
            "SELECT {HEAD_COLUMNS},
                lp.part, lp.conversation_id, lp.device_id, lp.started_ms, lp.ended_ms, lp.end_reason, lp.summary
             FROM (SELECT talk_id, (SELECT MAX(started_ms) FROM talk_part p WHERE p.talk_id = talk.talk_id) AS last_start
                   FROM talk ORDER BY last_start DESC, talk_id DESC LIMIT ?1) AS listed
             JOIN talk t ON t.talk_id = listed.talk_id
             LEFT JOIN talk_part lp ON lp.talk_id = t.talk_id
               AND lp.part = (SELECT MAX(part) FROM talk_part m WHERE m.talk_id = t.talk_id)
             ORDER BY listed.last_start DESC, t.talk_id DESC"
        ))?;
        let mut rows = statement.query(params![TALK_LIST_MAX as i64, now_ms])?;
        let (mut talks, mut bytes) = (Vec::new(), 0usize);
        while let Some(row) = rows.next()? {
            let mut talk = read_head(row)?;
            if row.get::<_, Option<u32>>(HEAD_LEN)?.is_some() {
                talk.parts.push(read_part(row, HEAD_LEN)??);
            }
            // What the talk adds to the encoded `TalkList`: its tag, its length and its bytes.
            let adds = prost::encoding::message::encoded_len(1, &talk);
            if bytes + adds > TALK_LIST_BYTES {
                break;
            }
            bytes += adds;
            talks.push(talk);
        }
        Ok(talks)
    }

    /// `read_talk` (section 5): the whole talk, its parts in order, its
    /// lines in `seq` order and its ideas oldest first, each with no
    /// transcript. A part that runs counts until `now_ms`. `None`: no such
    /// talk.
    pub fn read_talk(&self, talk_id: &str, now_ms: i64) -> Result<Option<pb::Talk>> {
        let Some(mut talk) = self.talk_head(talk_id, now_ms)? else {
            return Ok(None);
        };
        talk.parts = self.talk_parts(talk_id)?;
        talk.lines = self.talk_lines(talk_id)?;
        talk.ideas = self.ideas_of_talk(talk_id)?;
        Ok(Some(talk))
    }

    /// The talk with its counts, and no parts, lines or ideas.
    fn talk_head(&self, talk_id: &str, now_ms: i64) -> Result<Option<pb::Talk>> {
        Ok(self
            .conn
            .query_row(
                &format!("SELECT {HEAD_COLUMNS} FROM talk t WHERE t.talk_id = ?1"),
                params![talk_id, now_ms],
                read_head,
            )
            .optional()?)
    }

    /// The parts of a talk in order.
    fn talk_parts(&self, talk_id: &str) -> Result<Vec<pb::TalkPart>> {
        let mut statement = self
            .conn
            .prepare(&format!("SELECT {PART_COLUMNS} FROM talk_part WHERE talk_id = ?1 ORDER BY part"))?;
        let rows = statement
            .query_map([talk_id], |row| read_part(row, 0))?
            .collect::<std::result::Result<Vec<_>, _>>()?;
        rows.into_iter().collect()
    }
}

/// One line as the transcript of an idea and the context of a resume say
/// it: `Owner: …` or `Agent: …` (2.2, 3.7).
pub fn said(line: &pb::TalkLine) -> String {
    let who = if line.who == "owner" { "Owner" } else { "Agent" };
    format!("{who}: {}", line.text)
}

/// How many columns `HEAD_COLUMNS` has.
const HEAD_LEN: usize = 7;

/// One row of `HEAD_COLUMNS`: a talk with no parts, lines or ideas.
fn read_head(row: &rusqlite::Row<'_>) -> rusqlite::Result<pb::Talk> {
    let first_line: String = row.get(4)?;
    Ok(pb::Talk {
        talk_id: row.get(0)?,
        device_id: row.get(1)?,
        started_ms: row.get(2)?,
        title: row.get(3)?,
        first_line: first_line[..first_line.floor_char_boundary(TALK_FIRST_LINE_MAX_BYTES)].to_string(),
        idea_count: row.get(5)?,
        length_ms: row.get(6)?,
        ..Default::default()
    })
}

/// The columns of `PART_COLUMNS` from column `at` on. A reason that 2.1
/// does not name is `StoreError::Corrupt`.
fn read_part(row: &rusqlite::Row<'_>, at: usize) -> rusqlite::Result<Result<pb::TalkPart>> {
    let name: String = row.get(at + 5)?;
    let part = pb::TalkPart {
        part: row.get(at)?,
        conversation_id: row.get(at + 1)?,
        device_id: row.get(at + 2)?,
        started_ms: row.get(at + 3)?,
        ended_ms: row.get(at + 4)?,
        end_reason: 0,
        summary: row.get(at + 6)?,
    };
    Ok(match reason_of(&name) {
        Some(reason) => Ok(pb::TalkPart {
            end_reason: reason as i32,
            ..part
        }),
        None => Err(StoreError::Corrupt(format!("the end reason {name:?} of a talk part"))),
    })
}

/// The name of 2.1 of a reason; '' while the part runs.
fn reason_name(reason: TalkEndReason) -> &'static str {
    match reason {
        TalkEndReason::Unspecified => "",
        TalkEndReason::Stopped => "stopped",
        TalkEndReason::Agent => "agent",
        TalkEndReason::PhoneLost => "phone_lost",
        TalkEndReason::ElevenlabsLost => "elevenlabs_lost",
        TalkEndReason::Replaced => "replaced",
        TalkEndReason::EngineStopped => "engine_stopped",
        TalkEndReason::Failed => "failed",
    }
}

fn reason_of(name: &str) -> Option<TalkEndReason> {
    use TalkEndReason as R;
    [
        R::Unspecified,
        R::Stopped,
        R::Agent,
        R::PhoneLost,
        R::ElevenlabsLost,
        R::Replaced,
        R::EngineStopped,
        R::Failed,
    ]
    .into_iter()
    .find(|reason| reason_name(*reason) == name)
}

#[cfg(test)]
mod tests {
    use super::*;

    const TALK: &str = "0b6c3a52-9d4e-4f1a-8c2b-7e5d6f8a9b01";

    #[test]
    fn e1101_every_reason_has_its_name_and_back() {
        for value in 0..8 {
            let reason = TalkEndReason::try_from(value).expect("a reason");
            assert_eq!(reason_of(reason_name(reason)), Some(reason));
        }
        assert_eq!(reason_of("lost"), None);
    }

    /// The list reads every talk with its last part in one query, and gives
    /// what a read of each talk gave: the same talks in the same order,
    /// with the same counts and the same last part.
    #[test]
    fn e1101_the_list_in_one_query_is_the_list_of_one_query_per_talk() {
        let store = Store::open_in_memory(1).expect("store");
        let talk = |n: u8| format!("0b6c3a52-9d4e-4f1a-8c2b-7e5d6f8a9b{n:02}");
        // Talk 1: two parts, the second still runs, with lines and an idea.
        store.start_talk_part(&talk(1), "phone", 1_000).expect("part");
        store.add_talk_line(&talk(1), 1, "agent", "Hello.", 1_100).expect("line");
        store.add_talk_line(&talk(1), 1, "owner", "A first idea.", 1_200).expect("line");
        store.end_talk_part(&talk(1), 1, 2_000, TalkEndReason::Stopped).expect("end");
        store.start_talk_part(&talk(1), "mac", 5_000).expect("resume");
        store
            .save_idea(
                &pb::Idea {
                    idea_id: "i1".into(),
                    title: "An idea".into(),
                    source: "voice".into(),
                    talk_id: talk(1),
                    ..Default::default()
                },
                1,
            )
            .expect("idea");
        // Talks 2 and 3 start at the same time, so the ID orders them.
        for n in [2, 3] {
            store.start_talk_part(&talk(n), "phone", 3_000).expect("part");
            store.end_talk_part(&talk(n), 1, 3_500, TalkEndReason::Agent).expect("end");
        }
        store.set_talk_summary(&talk(3), 1, "A title", "A summary").expect("summary");
        // Talk 4: a row with no part.
        store
            .conn
            .execute(
                "INSERT INTO talk (talk_id, device_id, started_ms, title) VALUES (?1, 'phone', 9, '')",
                [talk(4)],
            )
            .expect("a talk with no part");

        let mut statement = store
            .conn
            .prepare(
                "SELECT talk_id FROM talk t
                 ORDER BY (SELECT MAX(started_ms) FROM talk_part p WHERE p.talk_id = t.talk_id) DESC, talk_id DESC",
            )
            .expect("prepare");
        let one_by_one: Vec<pb::Talk> = statement
            .query_map([], |row| row.get::<_, String>(0))
            .expect("ids")
            .map(|talk_id| {
                let talk_id = talk_id.expect("id");
                let mut talk = store.talk_head(&talk_id, 6_000).expect("head").expect("there");
                talk.parts = store.talk_parts(&talk_id).expect("parts").pop().into_iter().collect();
                talk
            })
            .collect();
        let ids: Vec<&str> = one_by_one.iter().map(|talk| talk.talk_id.as_str()).collect();
        assert_eq!(ids, [talk(1), talk(3), talk(2), talk(4)]);
        assert_eq!((one_by_one[0].idea_count, one_by_one[0].length_ms), (1, 1_000 + 1_000));
        assert_eq!(store.list_talks(6_000).expect("list"), one_by_one);
    }

    #[test]
    fn e1101_a_part_ends_once_and_a_running_part_counts_until_now() {
        let store = Store::open_in_memory(1).expect("store");
        assert_eq!(store.start_talk_part(TALK, "phone", 1_000).expect("part 1"), 1);
        assert!(store.end_talk_part(TALK, 1, 4_000, TalkEndReason::Stopped).expect("end"));
        assert!(!store.end_talk_part(TALK, 1, 9_000, TalkEndReason::PhoneLost).expect("again"));
        assert!(store.end_talk_part(TALK, 1, 9_000, TalkEndReason::Unspecified).is_err());
        assert_eq!(store.start_talk_part(TALK, "phone", 10_000).expect("part 2"), 2);
        let talk = store.read_talk(TALK, 12_500).expect("read").expect("there");
        assert_eq!(talk.length_ms, 3_000 + 2_500);
        assert_eq!(talk.parts[0].end_reason, TalkEndReason::Stopped as i32);
        assert_eq!((talk.parts[1].ended_ms, talk.parts[1].end_reason), (0, 0));
    }
}
