//! Card E1101: the tables of part 11 (CONTRACTS-11.md 2.1, 2.2, section 5)
//! and `find_ideas` (section 4), on a real SQLite store.

use bastion_core::limits::{TALK_FIRST_LINE_MAX_BYTES, TALK_LINES_MAX, TALK_LIST_BYTES};
use bastion_protocol::pb;
use bastion_protocol::pb::TalkEndReason;
use bastion_store::{PartToSummarize, Store};
use prost::Message;
use rusqlite::Connection;

const TALK: &str = "0b6c3a52-9d4e-4f1a-8c2b-7e5d6f8a9b01";
const OTHER: &str = "0b6c3a52-9d4e-4f1a-8c2b-7e5d6f8a9b02";

fn idea(idea_id: &str, created_ms: i64, talk_id: &str) -> pb::Idea {
    pb::Idea {
        idea_id: idea_id.into(),
        title: format!("Idea {idea_id}"),
        body: "The points.".into(),
        summary: "Short.".into(),
        transcript: String::new(),
        source: "voice".into(),
        created_ms,
        device_id: "phone".into(),
        talk_id: talk_id.into(),
        // Part 15 added fields to `Idea` (CONTRACTS-15.md): none matters here.
        ..Default::default()
    }
}

/// A store of part 10 (the eight files, with an idea of version 1) moves to
/// version 9: the idea keeps its transcript and has no talk, and the keys
/// between the new tables hold.
#[test]
fn e1101_a_store_of_part_10_moves_to_9_and_keys_hold() {
    // The files of version 8, in the order of `MIGRATIONS`.
    const PART_10: [&str; 8] = [
        include_str!("../../migrations/0001_part2.sql"),
        include_str!("../../migrations/0002_part3.sql"),
        include_str!("../../migrations/0003_part6.sql"),
        include_str!("../../migrations/0004_part5.sql"),
        include_str!("../../migrations/0005_part4.sql"),
        include_str!("../../migrations/0007_part7.sql"),
        include_str!("../../migrations/0006_part8.sql"),
        include_str!("../../migrations/0008_part10.sql"),
    ];
    let dir = tempfile::tempdir().expect("temp dir");
    let path = dir.path().join("bastion.db");
    let conn = Connection::open(&path).expect("raw");
    for sql in PART_10 {
        conn.execute_batch(sql).expect("a file of before");
    }
    conn.pragma_update(None, "user_version", 8).expect("set");
    conn.execute(
        "INSERT INTO idea (idea_id, title, body, summary, transcript, source, created_ms, device_id, saved_ms)
         VALUES ('old', 'An old idea', 'b', 's', 'Owner: hi', 'voice', 5, 'phone', 6)",
        [],
    )
    .expect("an idea of version 1");
    drop(conn);

    let store = Store::open(&path, 2).expect("open again");
    assert_eq!(store.version().expect("version"), bastion_store::SCHEMA_VERSION);
    let old = store.idea("old").expect("read").expect("there");
    assert_eq!((old.transcript.as_str(), old.talk_id.as_str()), ("Owner: hi", ""));

    // An idea cannot name a talk that does not exist, nor a line a part.
    assert!(store.save_idea(&idea("x", 1, TALK), 1).is_err(), "the key of idea.talk_id");
    store.start_talk_part(TALK, "phone", 10).expect("a talk");
    assert!(store.add_talk_line(TALK, 2, "owner", "hi", 11).is_err(), "the key of the part");
    assert!(store.add_talk_line(TALK, 1, "someone", "hi", 11).is_err(), "owner or agent");
    store.save_idea(&idea("x", 1, TALK), 1).expect("an idea of the talk");
}

#[test]
fn e1101_lines_go_on_across_parts_and_fill_the_transcript_of_an_idea() {
    let store = Store::open_in_memory(1).expect("store");
    assert_eq!(store.start_talk_part(TALK, "phone-a", 1_000).expect("part 1"), 1);
    let first = store
        .add_talk_line(TALK, 1, "owner", "a walk app", 1_100)
        .expect("add")
        .expect("stored");
    assert_eq!((first.seq, first.part), (1, 1));
    store.add_talk_line(TALK, 1, "agent", "why a walk?", 1_200).expect("add");
    store.save_idea(&idea("walk", 1_250, TALK), 1_250).expect("save");
    store.end_talk_part(TALK, 1, 1_300, TalkEndReason::Stopped).expect("end");

    // The resume: part 2 on another device, the next seq.
    assert_eq!(store.start_talk_part(TALK, "phone-b", 5_000).expect("part 2"), 2);
    let next = store
        .add_talk_line(TALK, 2, "owner", "and maps", 5_100)
        .expect("add")
        .expect("stored");
    assert_eq!((next.seq, next.part), (3, 2));

    let read = store.idea("walk").expect("read").expect("there");
    assert_eq!(read.transcript, "Owner: a walk app\nAgent: why a walk?\nOwner: and maps");
    assert_eq!(read.talk_id, TALK);
    // The list keeps the transcript empty and says the talk.
    let listed = store.list_ideas().expect("list");
    assert_eq!((listed[0].transcript.as_str(), listed[0].talk_id.as_str()), ("", TALK));

    let talk = store.read_talk(TALK, 9_000).expect("read").expect("there");
    assert_eq!((talk.device_id.as_str(), talk.started_ms), ("phone-a", 1_000));
    assert_eq!(
        talk.parts.iter().map(|p| (p.part, p.device_id.as_str())).collect::<Vec<_>>(),
        [(1, "phone-a"), (2, "phone-b")]
    );
    assert_eq!(talk.lines.iter().map(|l| l.seq).collect::<Vec<_>>(), [1, 2, 3]);
    assert_eq!(talk.ideas.len(), 1);
    assert!(talk.ideas[0].transcript.is_empty());
    assert_eq!((talk.idea_count, talk.first_line.as_str()), (1, "a walk app"));
    // 300 ms of part 1, and part 2 that runs until now.
    assert_eq!(talk.length_ms, 300 + 4_000);
    assert_eq!(store.read_talk(OTHER, 9_000).expect("read"), None);
}

#[test]
fn e1101_a_correction_changes_the_last_agent_line_with_that_text() {
    let store = Store::open_in_memory(1).expect("store");
    store.start_talk_part(TALK, "phone", 1).expect("part");
    store.add_talk_line(TALK, 1, "agent", "Sure.", 2).expect("add");
    store.add_talk_line(TALK, 1, "owner", "Sure.", 3).expect("add");
    store.add_talk_line(TALK, 1, "agent", "Sure.", 4).expect("add");
    let corrected = store
        .correct_talk_line(TALK, 1, "Sure.", "Sure, but")
        .expect("correct")
        .expect("found");
    assert_eq!((corrected.seq, corrected.at_ms, corrected.text.as_str()), (3, 4, "Sure, but"));
    let texts: Vec<String> = store.talk_lines(TALK).expect("lines").into_iter().map(|l| l.text).collect();
    assert_eq!(texts, ["Sure.", "Sure.", "Sure, but"]);
    assert_eq!(store.correct_talk_line(TALK, 1, "Never said.", "x").expect("correct"), None);
}

#[test]
fn e1101_a_talk_stores_at_most_its_lines_max() {
    let store = Store::open_in_memory(1).expect("store");
    store.start_talk_part(TALK, "phone", 1).expect("part");
    for n in 0..TALK_LINES_MAX {
        assert!(store.add_talk_line(TALK, 1, "owner", "x", n as i64).expect("add").is_some());
    }
    assert_eq!(store.add_talk_line(TALK, 1, "agent", "one more", 9).expect("add"), None);
    assert_eq!(store.talk_lines(TALK).expect("lines").len(), TALK_LINES_MAX);
}

#[test]
fn e1101_a_start_of_the_engine_ends_the_parts_that_run() {
    let store = Store::open_in_memory(1).expect("store");
    store.start_talk_part(TALK, "phone", 1_000).expect("part");
    store.add_talk_line(TALK, 1, "owner", "hi", 1_500).expect("add");
    store.add_talk_line(TALK, 1, "agent", "hello", 1_700).expect("add");
    store.start_talk_part(OTHER, "phone", 3_000).expect("a part with no line");
    assert_eq!(store.end_running_talk_parts().expect("end"), 2);
    let ended = |talk_id: &str| {
        let part = store.read_talk(talk_id, 9_999).expect("read").expect("there").parts[0].clone();
        (part.ended_ms, part.end_reason)
    };
    assert_eq!(ended(TALK), (1_700, TalkEndReason::EngineStopped as i32));
    assert_eq!(ended(OTHER), (3_000, TalkEndReason::EngineStopped as i32));
    assert_eq!(store.end_running_talk_parts().expect("again"), 0);
}

#[test]
fn e1101_the_title_is_the_first_one_and_each_part_has_its_summary() {
    let store = Store::open_in_memory(1).expect("store");
    store.start_talk_part(TALK, "phone", 1_000).expect("part 1");
    store.set_talk_conversation(TALK, 1, "conv_one").expect("conversation");
    store.end_talk_part(TALK, 1, 2_000, TalkEndReason::Agent).expect("end");
    store.start_talk_part(TALK, "phone", 3_000).expect("part 2");
    store.set_talk_conversation(TALK, 2, "conv_two").expect("conversation");
    store.end_talk_part(TALK, 2, 4_000, TalkEndReason::Stopped).expect("end");
    // A part that ended before the day asked, and one with no conversation.
    store.start_talk_part(OTHER, "phone", 100).expect("other");
    store.end_talk_part(OTHER, 1, 200, TalkEndReason::Failed).expect("end");

    let wanted = |since: i64| store.talk_parts_to_summarize(since).expect("parts");
    let part = |part: u32, conversation_id: &str| PartToSummarize {
        talk_id: TALK.into(),
        part,
        conversation_id: conversation_id.into(),
    };
    assert_eq!(wanted(0), [part(1, "conv_one"), part(2, "conv_two")]);
    assert_eq!(wanted(3_000), [part(2, "conv_two")]);

    store.set_talk_summary(TALK, 2, "Second title", "Part two.").expect("summary");
    store.set_talk_summary(TALK, 1, "First title", "Part one.").expect("summary");
    let talk = store.read_talk(TALK, 9_999).expect("read").expect("there");
    assert_eq!(talk.title, "Second title", "the first title that came stays");
    assert_eq!(
        talk.parts.iter().map(|p| p.summary.as_str()).collect::<Vec<_>>(),
        ["Part one.", "Part two."]
    );
    assert_eq!(wanted(0), []);
}

#[test]
fn e1101_the_list_puts_a_resumed_talk_on_top_with_its_last_part() {
    let store = Store::open_in_memory(1).expect("store");
    store.start_talk_part(TALK, "phone", 1_000).expect("old talk");
    store.add_talk_line(TALK, 1, "agent", "Hello.", 1_050).expect("add");
    store
        .add_talk_line(TALK, 1, "owner", &"é".repeat(TALK_FIRST_LINE_MAX_BYTES), 1_100)
        .expect("add");
    store.end_talk_part(TALK, 1, 2_000, TalkEndReason::Stopped).expect("end");
    store.start_talk_part(OTHER, "phone", 5_000).expect("newer talk");
    store.end_talk_part(OTHER, 1, 6_000, TalkEndReason::Agent).expect("end");
    let order = |store: &Store| -> Vec<String> { store.list_talks(9_000).expect("list").into_iter().map(|t| t.talk_id).collect() };
    assert_eq!(order(&store), [OTHER, TALK]);

    // A resume of the old talk brings it to the top.
    store.start_talk_part(TALK, "phone", 7_000).expect("resume");
    assert_eq!(order(&store), [TALK, OTHER]);
    let listed = store.list_talks(9_000).expect("list").remove(0);
    assert_eq!(listed.parts.len(), 1);
    assert_eq!((listed.parts[0].part, listed.parts[0].ended_ms), (2, 0));
    assert!(listed.lines.is_empty() && listed.ideas.is_empty());
    // The first owner line, cut at a character boundary.
    assert_eq!(listed.first_line, "é".repeat(TALK_FIRST_LINE_MAX_BYTES / 2));
    assert_eq!(listed.length_ms, 1_000 + 2_000);
}

#[test]
fn e1101_the_list_stops_at_its_bytes() {
    let store = Store::open_in_memory(1).expect("store");
    let summary = "s".repeat(16_000);
    for n in 0..60 {
        let talk_id = format!("{n:03}");
        store.start_talk_part(&talk_id, "phone", n).expect("talk");
        store.set_talk_conversation(&talk_id, 1, "conv").expect("conversation");
        store.end_talk_part(&talk_id, 1, n + 1, TalkEndReason::Stopped).expect("end");
        store.set_talk_summary(&talk_id, 1, "t", &summary).expect("summary");
    }
    let list = store.list_talks(100).expect("list");
    let encoded = pb::TalkList { talks: list.clone() }.encoded_len();
    assert!(encoded <= TALK_LIST_BYTES, "{encoded}");
    assert!(!list.is_empty() && list.len() < 60, "{}", list.len());
    assert_eq!(list[0].talk_id, "059");
}

#[test]
fn e1101_voice_settings_are_one_row_and_the_last_write_wins() {
    let store = Store::open_in_memory(1).expect("store");
    assert_eq!(store.voice_settings().expect("read"), None);
    store.set_voice_settings("little", "voice_a", "Ava", 1).expect("set");
    let last = store.set_voice_settings("most", "voice_b", "Bo", 2).expect("set again");
    assert_eq!(store.voice_settings().expect("read"), Some(last.clone()));
    assert_eq!((last.music.as_str(), last.voice_name.as_str(), last.stored), ("most", "Bo", true));
    assert!(store.set_voice_settings("loud", "voice_b", "Bo", 3).is_err(), "the check of music");
}

/// `find_ideas` with `TZ` set to UTC+3: the test runs itself again in a
/// process of its own with `TZ` in its environment, so SQLite's `localtime`
/// reads it from the start and nothing changes the environment of a running
/// process.
#[test]
fn e1101_find_ideas_dates_in_the_time_zone_of_the_host() {
    const CHILD: &str = "BASTION_E1101_TZ_CHILD";
    if std::env::var_os(CHILD).is_none() {
        let output = std::process::Command::new(std::env::current_exe().expect("this test"))
            .args(["e1101_find_ideas_dates_in_the_time_zone_of_the_host", "--exact", "--nocapture"])
            .env(CHILD, "1")
            .env("TZ", "XYZ-3")
            .output()
            .expect("the test runs again");
        let stdout = String::from_utf8_lossy(&output.stdout);
        assert!(output.status.success(), "{stdout}{}", String::from_utf8_lossy(&output.stderr));
        assert!(stdout.contains("1 passed"), "the test ran in the child: {stdout}");
        return;
    }
    let store = Store::open_in_memory(1).expect("store");
    // Now is Wednesday 18 November 2026 01:30 at UTC+3 (22:30 UTC on the 17th).
    let now = 1_794_954_600_000;
    let save = |id: &str, created_ms: i64, title: &str, body: &str, summary: &str| {
        let mut idea = idea(id, created_ms, "");
        idea.source = "typed".into();
        (idea.title, idea.body, idea.summary) = (title.into(), body.into(), summary.into());
        store.save_idea(&idea, 1).expect("save");
    };
    save("a", 1_794_951_000_000, "Walk APP", "", "");
    save("b", 1_794_945_600_000, "Maps", "a walk app for maps", "");
    save("c", 1_794_861_000_000, "Shoes", "", "Shoes for the WALK.");
    save("d", 1_794_864_600_000, "50% off", "", "");
    let found = |query: &str| -> Vec<(String, String)> {
        store
            .find_ideas(query, now)
            .expect("find")
            .into_iter()
            .map(|found| (found.idea.idea_id, found.date))
            .collect()
    };
    let pair = |id: &str, date: &str| (id.to_string(), date.to_string());
    assert_eq!(
        found("  walk "),
        [
            pair("a", "Today at 00:30"),
            pair("b", "Yesterday at 23:00"),
            pair("c", "Monday 16 November 2026")
        ]
    );
    assert_eq!(
        found(""),
        [
            pair("a", "Today at 00:30"),
            pair("b", "Yesterday at 23:00"),
            pair("d", "Yesterday at 00:30"),
            pair("c", "Monday 16 November 2026")
        ]
    );
    // A `%` is a character, not a wildcard.
    assert_eq!(found("%"), [pair("d", "Yesterday at 00:30")]);
    assert_eq!(found("nothing like it"), []);
    // At most ten.
    for n in 0..12 {
        save(&format!("n{n:02}"), now - n, "Many", "", "");
    }
    assert_eq!(found("many").len(), 10);
}
