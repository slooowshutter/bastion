//! Card E1501: the store of part 15 (CONTRACTS-15.md 2.1, 2.2) on a real
//! SQLite store: the migration of a store of part 11, an edit and its
//! photos, the unplaced cleanup with a fake clock, and the lists and reads
//! that carry the photos with no bytes.

use bastion_core::limits::{IDEA_LIST_BYTES, IDEA_PHOTO_UNPLACED_MS, IDEA_PHOTOS_MAX};
use bastion_protocol::pb;
use bastion_store::{SCHEMA_VERSION, Store, StoreError};
use prost::Message;
use rusqlite::Connection;

const IDEA: &str = "0b6c3a52-9d4e-4f1a-8c2b-7e5d6f8a9b01";
const OTHER: &str = "0b6c3a52-9d4e-4f1a-8c2b-7e5d6f8a9b02";
const TALK: &str = "0b6c3a52-9d4e-4f1a-8c2b-7e5d6f8a9b03";

/// A fixed "now" of the fake clock: 23 Nov 2026.
const NOW: u64 = 1_795_400_000_000;

fn photo_id(n: usize) -> String {
    format!("0b6c3a52-9d4e-4f1a-8c2b-7e5d6f8a9c{n:02}")
}

/// A JPEG of `size` bytes, for the store: only its first bytes look like one.
fn jpeg(size: usize) -> Vec<u8> {
    let mut data = vec![0xFF, 0xD8, 0xFF, 0xE0];
    data.resize(size, 0x5A);
    data
}

fn put(photo_id: &str, idea_id: &str, size: usize) -> pb::PutIdeaPhoto {
    pb::PutIdeaPhoto {
        photo_id: photo_id.into(),
        idea_id: idea_id.into(),
        media_type: "image/jpeg".into(),
        width: 640,
        height: 480,
        data: jpeg(size),
    }
}

/// An idea as the engine gives it to the store, its photos by their ID.
fn idea(idea_id: &str, source: &str, edited_ms: i64, url: &str, photos: &[&str]) -> pb::Idea {
    pb::Idea {
        idea_id: idea_id.into(),
        title: "A walk app".into(),
        body: "The points.".into(),
        summary: String::new(),
        transcript: String::new(),
        source: source.into(),
        created_ms: 1_000,
        device_id: "phone".into(),
        talk_id: String::new(),
        edited_ms,
        url: url.into(),
        photos: photos
            .iter()
            .map(|photo_id| pb::IdeaPhoto {
                photo_id: photo_id.to_string(),
                ..Default::default()
            })
            .collect(),
    }
}

fn ids(photos: &[pb::IdeaPhoto]) -> Vec<String> {
    photos.iter().map(|photo| photo.photo_id.clone()).collect()
}

fn saved_ms(store_path: &std::path::Path, idea_id: &str) -> i64 {
    let conn = Connection::open(store_path).expect("raw");
    conn.query_row("SELECT saved_ms FROM idea WHERE idea_id = ?1", [idea_id], |row| row.get(0))
        .expect("saved_ms")
}

/// A store of part 11 (the nine files) with ideas of each kind: one of
/// version 1 (a transcript of its own), one typed, one said in a talk.
/// It moves to version 10: every row and its talk stay, the new columns are
/// at their defaults, and a `shared` idea saved after reads back `shared`,
/// stored as `typed` with `shared` 1 (CONTRACTS-15.md 2.1, 2.2).
#[test]
fn e1501_a_store_of_part_11_moves_to_10_and_keeps_every_idea() {
    // The files of version 9, in the order of `MIGRATIONS`.
    const PART_11: [&str; 9] = [
        include_str!("../../migrations/0001_part2.sql"),
        include_str!("../../migrations/0002_part3.sql"),
        include_str!("../../migrations/0003_part6.sql"),
        include_str!("../../migrations/0004_part5.sql"),
        include_str!("../../migrations/0005_part4.sql"),
        include_str!("../../migrations/0007_part7.sql"),
        include_str!("../../migrations/0006_part8.sql"),
        include_str!("../../migrations/0008_part10.sql"),
        include_str!("../../migrations/0009_part11.sql"),
    ];
    let dir = tempfile::tempdir().expect("temp dir");
    let path = dir.path().join("bastion.db");
    let conn = Connection::open(&path).expect("raw");
    conn.execute_batch("PRAGMA foreign_keys = ON;").expect("keys");
    for sql in PART_11 {
        conn.execute_batch(sql).expect("a file of before");
    }
    conn.pragma_update(None, "user_version", 9).expect("set");
    conn.execute_batch(&format!(
        "INSERT INTO talk (talk_id, device_id, started_ms, title) VALUES ('{TALK}', 'phone', 30, 'Walks');
         INSERT INTO talk_part (talk_id, part, conversation_id, device_id, started_ms, ended_ms, end_reason, summary)
           VALUES ('{TALK}', 1, 'conv', 'phone', 30, 40, 'stopped', '');
         INSERT INTO talk_line (talk_id, seq, part, who, text, at_ms) VALUES ('{TALK}', 1, 1, 'owner', 'a walk app', 31);
         INSERT INTO talk_line (talk_id, seq, part, who, text, at_ms) VALUES ('{TALK}', 2, 1, 'agent', 'why?', 32);
         INSERT INTO idea (idea_id, title, body, summary, transcript, source, created_ms, device_id, saved_ms)
           VALUES ('old', 'An old idea', 'b', 's', 'Owner: hi', 'voice', 5, 'phone', 6);
         INSERT INTO idea (idea_id, title, body, summary, transcript, source, created_ms, device_id, saved_ms)
           VALUES ('typed', 'A typed idea', 'body', '', '', 'typed', 10, 'mac', 11);
         INSERT INTO idea (idea_id, title, body, summary, transcript, source, created_ms, device_id, saved_ms, talk_id)
           VALUES ('said', 'A said idea', 'points', 'short', '', 'voice', 35, 'phone', 36, '{TALK}');"
    ))
    .expect("ideas of part 11");
    drop(conn);

    let store = Store::open(&path, 2).expect("open");
    assert_eq!(store.version().expect("version"), SCHEMA_VERSION);
    // Part 12 merged after part 15: its four migrations run after 0014, and
    // part 18's after them, then part 17's.
    assert_eq!(SCHEMA_VERSION, 20);
    let read = |idea_id: &str| store.idea(idea_id).expect("read").expect("there");
    let old = read("old");
    assert_eq!(
        (old.title.as_str(), old.body.as_str(), old.summary.as_str(), old.transcript.as_str()),
        ("An old idea", "b", "s", "Owner: hi")
    );
    assert_eq!(
        (old.source.as_str(), old.created_ms, old.device_id.as_str(), old.talk_id.as_str()),
        ("voice", 5, "phone", "")
    );
    let typed = read("typed");
    assert_eq!(
        (
            typed.title.as_str(),
            typed.body.as_str(),
            typed.source.as_str(),
            typed.created_ms,
            typed.device_id.as_str()
        ),
        ("A typed idea", "body", "typed", 10, "mac")
    );
    let said = read("said");
    assert_eq!((said.talk_id.as_str(), said.summary.as_str()), (TALK, "short"));
    assert_eq!(
        said.transcript, "Owner: a walk app\nAgent: why?",
        "the transcript is still the talk's"
    );
    for idea in [&old, &typed, &said] {
        assert_eq!(
            (idea.edited_ms, idea.url.as_str(), idea.photos.len()),
            (0, "", 0),
            "{}",
            idea.idea_id
        );
    }
    assert_eq!(saved_ms(&path, "old"), 6);
    assert_eq!(saved_ms(&path, "said"), 36);
    assert_eq!(store.ideas_of_talk(TALK).expect("of the talk").len(), 1);
    assert_eq!(store.list_ideas().expect("list").len(), 3);
    drop(store);

    // The schema of 2.1: the three columns added at the end, the new table.
    let conn = Connection::open(&path).expect("raw");
    conn.execute_batch("PRAGMA foreign_keys = ON;").expect("keys");
    let mut statement = conn
        .prepare("SELECT name FROM pragma_table_info('idea') ORDER BY cid")
        .expect("columns");
    let columns: Vec<String> = statement
        .query_map([], |row| row.get(0))
        .expect("read")
        .collect::<Result<_, _>>()
        .expect("columns");
    drop(statement);
    assert_eq!(
        columns,
        [
            "idea_id",
            "title",
            "body",
            "summary",
            "transcript",
            "source",
            "created_ms",
            "device_id",
            "saved_ms",
            "talk_id",
            "edited_ms",
            "url",
            "shared"
        ]
    );
    let defaults: Vec<(String, i64, String, i64)> = conn
        .prepare("SELECT idea_id, edited_ms, url, shared FROM idea ORDER BY idea_id")
        .expect("the new columns")
        .query_map([], |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?, row.get(3)?)))
        .expect("read")
        .collect::<Result<_, _>>()
        .expect("rows");
    let row = |id: &str| (id.to_string(), 0, String::new(), 0);
    assert_eq!(defaults, [row("old"), row("said"), row("typed")]);
    let index_of = |name: &str| -> String {
        conn.query_row(
            "SELECT tbl_name FROM sqlite_schema WHERE type = 'index' AND name = ?1",
            [name],
            |row| row.get(0),
        )
        .unwrap_or_else(|error| panic!("the index {name}: {error}"))
    };
    assert_eq!(index_of("idea_by_created"), "idea");
    assert_eq!(index_of("idea_by_talk"), "idea");
    assert_eq!(index_of("idea_photo_by_idea"), "idea_photo");
    assert_eq!(index_of("idea_photo_unplaced"), "idea_photo");
    // The key of `talk_id` holds, the check of `source` is the one of part 10, and `shared` is 0 or 1.
    let insert = "INSERT INTO idea (idea_id, title, body, summary, transcript, source, created_ms, device_id, saved_ms, talk_id)
                  VALUES (?1, 't', '', '', '', ?2, 1, 'd', 1, ?3)";
    assert!(
        conn.execute(insert, rusqlite::params!["x", "voice", "no-such-talk"]).is_err(),
        "the key of talk_id"
    );
    assert!(
        conn.execute(insert, rusqlite::params!["y", "spoken", None::<String>]).is_err(),
        "the check of source"
    );
    assert!(
        conn.execute(insert, rusqlite::params!["z", "shared", None::<String>]).is_err(),
        "the check of source has no third word"
    );
    assert!(
        conn.execute("UPDATE idea SET shared = 2 WHERE idea_id = 'typed'", []).is_err(),
        "the check of shared"
    );
    let photo = "INSERT INTO idea_photo (photo_id, idea_id, place, media_type, width, height, data, device_id, saved_ms)
                 VALUES ('p', 'i', NULL, ?1, 1, 1, x'FFD8FF', 'd', 1)";
    assert!(conn.execute(photo, ["image/png"]).is_err(), "the check of media_type");
    drop(conn);

    // A shared idea saved after reads back `shared` from every read.
    let store = Store::open(&path, 3).expect("open again");
    assert_eq!(store.version().expect("version"), SCHEMA_VERSION);
    let mut shared = idea(IDEA, "shared", 0, "https://x.com/a", &[]);
    shared.talk_id = TALK.into();
    let saved = store.save_idea(&shared, 50).expect("a shared idea");
    assert_eq!((saved.source.as_str(), saved.url.as_str()), ("shared", "https://x.com/a"));
    assert_eq!(store.idea(IDEA).expect("read").expect("there").source, "shared");
    let list = store.list_ideas().expect("list");
    assert_eq!(list.len(), 4);
    assert_eq!(list.iter().find(|idea| idea.idea_id == IDEA).expect("listed").source, "shared");
    assert_eq!(store.find_ideas("x.com", 100).expect("find")[0].idea.source, "shared");
    let of_talk = store.ideas_of_talk(TALK).expect("of the talk");
    assert_eq!(
        of_talk.iter().find(|idea| idea.idea_id == IDEA).expect("of the talk").source,
        "shared"
    );
    // An edit keeps the mark.
    let mut edit = idea(IDEA, "shared", 9, "https://x.com/b", &[]);
    edit.title = "Edited".into();
    assert_eq!(store.save_idea(&edit, 60).expect("an edit").source, "shared");
    drop(store);
    let conn = Connection::open(&path).expect("raw");
    let (source, mark): (String, i64) = conn
        .query_row("SELECT source, shared FROM idea WHERE idea_id = ?1", [IDEA], |row| {
            Ok((row.get(0)?, row.get(1)?))
        })
        .expect("the row");
    assert_eq!((source.as_str(), mark), ("typed", 1), "stored as typed with shared 1");
}

/// A new idea with photos; an edit of an idea of a talk changes its title,
/// body, link, `edited_ms` and photos (one removed, one added, the order
/// changed), and nothing else.
#[test]
fn e1501_an_edit_changes_the_title_body_link_and_photos_and_nothing_else() {
    let dir = tempfile::tempdir().expect("temp dir");
    let path = dir.path().join("bastion.db");
    let store = Store::open(&path, 1).expect("open");
    store.start_talk_part(TALK, "phone", 10).expect("a talk");
    store.add_talk_line(TALK, 1, "owner", "a walk app", 11).expect("a line");
    let [a, b, c, d] = [photo_id(0), photo_id(1), photo_id(2), photo_id(3)];
    for photo in [&a, &b, &c] {
        store.put_idea_photo(&put(photo, IDEA, 100), "phone", NOW).expect("a photo");
    }
    let mut first = idea(IDEA, "voice", 0, "", &[&a, &b, &c]);
    first.summary = "In short.".into();
    first.talk_id = TALK.into();
    let saved = store.save_idea(&first, NOW).expect("save");
    assert_eq!(ids(&saved.photos), [a.clone(), b.clone(), c.clone()]);
    assert_eq!(saved.photos[0].bytes, 100);
    assert_eq!(saved.transcript, "Owner: a walk app");

    // The edit, from another device: c goes, d comes, the order changes.
    store.put_idea_photo(&put(&d, IDEA, 200), "mac", NOW + 5).expect("a new photo");
    let mut edit = idea(IDEA, "voice", 7_000, "https://example.com/walk", &[&d, &b, &a]);
    edit.title = "A walking app".into();
    edit.body = "Better points.".into();
    edit.summary = "Another summary".into();
    edit.transcript = "Owner: another".into();
    edit.created_ms = 99;
    edit.device_id = "mac".into();
    let edited = store.save_idea(&edit, NOW + 10).expect("the edit");
    assert_eq!(
        (edited.title.as_str(), edited.body.as_str(), edited.url.as_str(), edited.edited_ms),
        ("A walking app", "Better points.", "https://example.com/walk", 7_000)
    );
    assert_eq!(ids(&edited.photos), [d.clone(), b.clone(), a.clone()]);
    assert_eq!(edited.photos[0].bytes, 200);
    // What an edit leaves as it was.
    assert_eq!(
        (
            edited.summary.as_str(),
            edited.transcript.as_str(),
            edited.source.as_str(),
            edited.created_ms,
            edited.device_id.as_str(),
            edited.talk_id.as_str()
        ),
        ("In short.", "Owner: a walk app", "voice", 1_000, "phone", TALK)
    );
    assert_eq!(saved_ms(&path, IDEA), NOW as i64);
    // The photo that the edit left out is gone, bytes and all.
    assert_eq!(store.idea_photo_data(&c).expect("read"), None);
    assert_eq!(store.idea_photo_data(&a).expect("read").expect("there").data, jpeg(100));
    assert_eq!(store.idea(IDEA).expect("read").expect("there"), edited);
}

/// An edit never changes the source: a stored `shared` idea edited with the
/// source `typed` stays `shared`, and a stored `voice` idea edited with the
/// source `shared` stays `voice` with no mark (CONTRACTS-15.md 2.2).
#[test]
fn e1501_an_edit_keeps_the_source_and_the_shared_mark() {
    let dir = tempfile::tempdir().expect("temp dir");
    let path = dir.path().join("bastion.db");
    let store = Store::open(&path, 1).expect("open");
    store
        .save_idea(&idea(IDEA, "shared", 0, "https://x.com/a", &[]), NOW)
        .expect("a shared idea");
    store.save_idea(&idea(OTHER, "voice", 0, "", &[]), NOW).expect("a voice idea");

    let mut edit = idea(IDEA, "typed", 10, "https://x.com/b", &[]);
    edit.title = "Edited".into();
    let edited = store.save_idea(&edit, NOW + 1).expect("an edit");
    assert_eq!((edited.title.as_str(), edited.source.as_str()), ("Edited", "shared"));
    let mut edit = idea(OTHER, "shared", 10, "https://x.com/c", &[]);
    edit.title = "Edited".into();
    let edited = store.save_idea(&edit, NOW + 1).expect("an edit");
    assert_eq!((edited.title.as_str(), edited.source.as_str()), ("Edited", "voice"));

    let conn = Connection::open(&path).expect("raw");
    let row = |idea_id: &str| -> (String, i64) {
        conn.query_row("SELECT source, shared FROM idea WHERE idea_id = ?1", [idea_id], |row| {
            Ok((row.get(0)?, row.get(1)?))
        })
        .expect("the row")
    };
    assert_eq!(row(IDEA), ("typed".to_string(), 1));
    assert_eq!(row(OTHER), ("voice".to_string(), 0));
}

/// An older edit, an equal one and a retry change nothing: the answer is
/// the stored idea.
#[test]
fn e1501_an_older_edit_and_a_retry_change_nothing() {
    let store = Store::open_in_memory(1).expect("store");
    let [a, b] = [photo_id(0), photo_id(1)];
    store.put_idea_photo(&put(&a, IDEA, 10), "phone", NOW).expect("a");
    store.put_idea_photo(&put(&b, IDEA, 10), "phone", NOW).expect("b");
    let stored = store
        .save_idea(&idea(IDEA, "typed", 5_000, "https://a.example", &[&a, &b]), NOW)
        .expect("save");

    let mut retry = idea(IDEA, "typed", 5_000, "https://a.example", &[&a, &b]);
    assert_eq!(store.save_idea(&retry, NOW + 1).expect("a retry"), stored);
    retry.title = "Same time, other title".into();
    retry.photos.truncate(1);
    assert_eq!(store.save_idea(&retry, NOW + 2).expect("an equal edit"), stored);
    let mut older = idea(IDEA, "typed", 4_999, "", &[&b]);
    older.title = "Older".into();
    assert_eq!(store.save_idea(&older, NOW + 3).expect("an older edit"), stored);
    assert!(store.idea_photo_data(&a).expect("read").is_some(), "no photo was removed");

    // A newer edit drops b; then an older one that lists b comes late: the
    // stored idea, before the look at the photos (CONTRACTS-15.md section 3).
    let newer = store
        .save_idea(&idea(IDEA, "typed", 6_000, "", &[&a]), NOW + 4)
        .expect("a newer edit");
    assert_eq!(store.idea_photo_data(&b).expect("read"), None);
    let late = idea(IDEA, "typed", 5_500, "", &[&a, &b]);
    assert_eq!(store.save_idea(&late, NOW + 5).expect("the stored idea, not a refusal"), newer);
}

/// A listed photo that is not on this host, or is a photo of another
/// idea: `Refused` with the text of section 3, and nothing changes, not
/// even the places of the photos that are there.
#[test]
fn e1501_a_photo_not_sent_refuses_the_save_and_changes_nothing() {
    let store = Store::open_in_memory(1).expect("store");
    let [a, b, other] = [photo_id(0), photo_id(1), photo_id(2)];
    store.put_idea_photo(&put(&a, IDEA, 10), "phone", NOW).expect("a");
    store
        .put_idea_photo(&put(&other, OTHER, 10), "phone", NOW)
        .expect("of another idea");
    let stored = store.save_idea(&idea(IDEA, "typed", 0, "", &[&a]), NOW).expect("save");
    // Sent for the edit, after the save.
    store.put_idea_photo(&put(&b, IDEA, 10), "phone", NOW).expect("b");

    let missing = photo_id(9);
    for listed in [missing.clone(), other.clone()] {
        let edit = idea(IDEA, "typed", 1_000, "", &[&b, &listed]);
        match store.save_idea(&edit, NOW) {
            Err(StoreError::Refused(text)) => assert_eq!(text, format!("Photo {listed} is not on this host. Send it first.")),
            other => panic!("refused: {other:?}"),
        }
        assert_eq!(store.idea(IDEA).expect("read").expect("there"), stored);
        assert!(store.idea_photo_data(&b).expect("read").is_some(), "b stays, with no place");
    }
    // A new idea is not written either.
    assert!(matches!(
        store.save_idea(&idea(OTHER, "typed", 0, "", &[&missing]), NOW),
        Err(StoreError::Refused(_))
    ));
    assert_eq!(store.idea(OTHER).expect("read"), None);
}

/// `put_idea_photo`: a retry answers the stored photo; the same ID for
/// another idea is `Invalid`; `2 × IDEA_PHOTOS_MAX` photos of an idea,
/// placed or not, are `Full`.
#[test]
fn e1501_put_idea_photo_retries_and_limits() {
    let store = Store::open_in_memory(1).expect("store");
    let first = store.put_idea_photo(&put(&photo_id(0), IDEA, 100), "phone", NOW).expect("put");
    assert_eq!(
        first,
        pb::IdeaPhoto {
            photo_id: photo_id(0),
            media_type: "image/jpeg".into(),
            width: 640,
            height: 480,
            bytes: 100,
        }
    );
    let mut again = put(&photo_id(0), IDEA, 300);
    again.width = 10;
    assert_eq!(store.put_idea_photo(&again, "mac", NOW + 1).expect("a retry"), first);
    assert_eq!(store.idea_photo_data(&photo_id(0)).expect("read").expect("there").data, jpeg(100));
    match store.put_idea_photo(&put(&photo_id(0), OTHER, 100), "phone", NOW) {
        Err(StoreError::Invalid(text)) => assert!(text.starts_with("photo_id"), "{text}"),
        other => panic!("invalid: {other:?}"),
    }

    // Ten placed and ten waiting: the next one is refused, a retry is not.
    let placed: Vec<String> = (0..IDEA_PHOTOS_MAX).map(photo_id).collect();
    for photo in &placed[1..] {
        store.put_idea_photo(&put(photo, IDEA, 10), "phone", NOW).expect("put");
    }
    let listed: Vec<&str> = placed.iter().map(String::as_str).collect();
    store.save_idea(&idea(IDEA, "typed", 0, "", &listed), NOW).expect("save");
    for n in IDEA_PHOTOS_MAX..2 * IDEA_PHOTOS_MAX {
        store.put_idea_photo(&put(&photo_id(n), IDEA, 10), "phone", NOW).expect("waiting");
    }
    match store.put_idea_photo(&put(&photo_id(99), IDEA, 10), "phone", NOW) {
        Err(StoreError::Full(text)) => assert_eq!(text, "This idea has too many photos waiting."),
        other => panic!("full: {other:?}"),
    }
    assert!(store.put_idea_photo(&put(&photo_id(3), IDEA, 10), "phone", NOW).is_ok());
    assert!(
        store.put_idea_photo(&put(&photo_id(99), OTHER, 10), "phone", NOW).is_ok(),
        "another idea has room"
    );
}

/// The cleanup of 2.2 with a fake clock: at each `put_idea_photo`, a photo
/// with no place saved more than `IDEA_PHOTO_UNPLACED_MS` ago goes; a
/// placed one and a younger one stay. Nothing else cleans.
#[test]
fn e1501_the_unplaced_cleanup_runs_at_each_put_with_the_clock_given() {
    let store = Store::open_in_memory(1).expect("store");
    let week = IDEA_PHOTO_UNPLACED_MS;
    let (old, edge, young, placed) = (photo_id(0), photo_id(1), photo_id(2), photo_id(3));
    store.put_idea_photo(&put(&old, IDEA, 10), "phone", NOW - week - 1).expect("old");
    store
        .put_idea_photo(&put(&placed, OTHER, 10), "phone", NOW - week - 1)
        .expect("placed");
    store
        .save_idea(&idea(OTHER, "typed", 0, "", &[&placed]), NOW - week)
        .expect("placed");
    store.put_idea_photo(&put(&edge, IDEA, 10), "phone", NOW - week).expect("edge");
    store.put_idea_photo(&put(&young, IDEA, 10), "phone", NOW - 1).expect("young");
    let there = |photo: &str| store.idea_photo_data(photo).expect("read").is_some();

    // A save, a list and a read clean nothing.
    store.save_idea(&idea(TALK, "typed", 0, "", &[]), NOW).expect("save");
    store.list_ideas().expect("list");
    store.idea(OTHER).expect("read");
    assert!(there(&old));

    store.put_idea_photo(&put(&photo_id(4), OTHER, 10), "phone", NOW).expect("put now");
    assert!(!there(&old), "older than the limit");
    assert!(there(&edge), "exactly at the limit");
    assert!(there(&young));
    assert!(there(&placed), "a placed photo is never cleaned");
    // A retry of a photo that was cleaned stores it again.
    store.put_idea_photo(&put(&old, IDEA, 10), "phone", NOW).expect("again");
    assert!(there(&old));
}

/// `list_ideas`, `idea` and `find_ideas` carry the placed photos in their
/// order with their size and no bytes; a photo that waits is not shown.
#[test]
fn e1501_the_list_and_the_read_carry_photos_with_no_bytes() {
    let store = Store::open_in_memory(1).expect("store");
    let [a, b, waiting] = [photo_id(0), photo_id(1), photo_id(2)];
    store.put_idea_photo(&put(&a, IDEA, 1_000), "phone", NOW).expect("a");
    store.put_idea_photo(&put(&b, IDEA, 2_000), "phone", NOW).expect("b");
    store
        .save_idea(&idea(IDEA, "shared", 0, "https://x.com/a", &[&b, &a]), NOW)
        .expect("save");
    store
        .put_idea_photo(&put(&waiting, IDEA, 3_000), "phone", NOW + 1)
        .expect("waiting");
    let expected = vec![
        pb::IdeaPhoto {
            photo_id: b.clone(),
            media_type: "image/jpeg".into(),
            width: 640,
            height: 480,
            bytes: 2_000,
        },
        pb::IdeaPhoto {
            photo_id: a.clone(),
            media_type: "image/jpeg".into(),
            width: 640,
            height: 480,
            bytes: 1_000,
        },
    ];
    let listed = store.list_ideas().expect("list");
    assert_eq!(listed[0].photos, expected);
    assert!(listed[0].encoded_len() < 1_000, "no bytes in the list: {}", listed[0].encoded_len());
    assert_eq!(store.idea(IDEA).expect("read").expect("there").photos, expected);
    let found = store.find_ideas("walk", NOW as i64).expect("find");
    assert_eq!(found[0].idea.photos, expected);
    // The bytes come one photo at a time.
    let data = store.idea_photo_data(&waiting).expect("read").expect("a waiting photo");
    assert_eq!(
        (data.photo_id.as_str(), data.media_type.as_str(), data.data.len()),
        (waiting.as_str(), "image/jpeg", 3_000)
    );
    assert_eq!(store.idea_photo_data(&photo_id(9)).expect("read"), None);
}

/// `IDEA_LIST_BYTES` counts the photos of each idea: with ten photos each,
/// fewer ideas fit than with none, and the list is within the budget.
#[test]
fn e1501_the_list_counts_the_photos_in_its_bytes() {
    let store = Store::open_in_memory(1).expect("store");
    let body = "x".repeat(16_000);
    for n in 0..60usize {
        let idea_id = format!("0b6c3a52-9d4e-4f1a-8c2b-7e5d6f8a{n:04}");
        let photos: Vec<String> = (0..IDEA_PHOTOS_MAX)
            .map(|p| format!("0b6c3a52-9d4e-4f1a-8c2b-7e5d{n:04}{p:04}"))
            .collect();
        for photo in &photos {
            store.put_idea_photo(&put(photo, &idea_id, 64), "phone", NOW).expect("put");
        }
        let listed: Vec<&str> = photos.iter().map(String::as_str).collect();
        let mut big = idea(&idea_id, "typed", 0, "", &listed);
        big.body = body.clone();
        big.created_ms = n as i64 + 1;
        store.save_idea(&big, NOW).expect("save");
    }
    let list = store.list_ideas().expect("list");
    assert!(list.iter().all(|idea| idea.photos.len() == IDEA_PHOTOS_MAX));
    let encoded = pb::IdeaList { ideas: list.clone() }.encoded_len();
    assert!(encoded <= IDEA_LIST_BYTES, "{encoded}");
    // One more idea, with its photos, would have passed the budget.
    let mut more = list.clone();
    let mut next = store
        .idea(&format!("0b6c3a52-9d4e-4f1a-8c2b-7e5d6f8a{:04}", 59 - list.len()))
        .expect("read")
        .expect("there");
    next.transcript.clear();
    more.push(next);
    assert!(pb::IdeaList { ideas: more }.encoded_len() > IDEA_LIST_BYTES);
    // Without their photos, one more idea would have fitted: the photos counted.
    let bare: Vec<pb::Idea> = list
        .iter()
        .cloned()
        .chain(std::iter::once(list[0].clone()))
        .map(|idea| pb::Idea {
            photos: Vec::new(),
            ..idea
        })
        .collect();
    assert!(pb::IdeaList { ideas: bare }.encoded_len() <= IDEA_LIST_BYTES);
}

/// The tool `find_ideas` of the voice agent also finds the query in the
/// link of an idea, ignoring case (CONTRACTS-15.md 2.2).
#[test]
fn e1501_find_ideas_finds_the_query_in_the_link() {
    let store = Store::open_in_memory(1).expect("store");
    let mut linked = idea(IDEA, "shared", 0, "https://x.com/Owner/status/1", &[]);
    linked.title = "A post".into();
    linked.body = String::new();
    store.save_idea(&linked, NOW).expect("save");
    let mut plain = idea(OTHER, "typed", 0, "", &[]);
    plain.created_ms = 2_000;
    store.save_idea(&plain, NOW).expect("save");
    let found = |query: &str| -> Vec<String> {
        store
            .find_ideas(query, NOW as i64)
            .expect("find")
            .into_iter()
            .map(|found| found.idea.idea_id)
            .collect()
    };
    assert_eq!(found("x.com/owner"), [IDEA]);
    assert_eq!(found(" STATUS "), [IDEA]);
    assert_eq!(found("walk"), [OTHER]);
    assert_eq!(found("https"), [IDEA]);
    let one = store.find_ideas("x.com", NOW as i64).expect("find");
    assert_eq!(one[0].idea.url, "https://x.com/Owner/status/1");
}
