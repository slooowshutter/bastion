//! Card E1802: the table `ask` and the reads of a Build it
//! (CONTRACTS-18.md sections 5 and 9) on a real SQLite store. The rows of
//! `x_post` and `x_media` are card E1801's: put here with plain SQL.

use pitwall_core::limits::ASKS_LIST_MAX;
use pitwall_protocol::pb;
use pitwall_store::asks::{BuildMedium, BuildPost};
use pitwall_store::{Store, StoreError};
use rusqlite::{Connection, params};

/// A store in a temp folder, and a second connection to it for the rows of
/// card E1801.
fn store() -> (tempfile::TempDir, Store, Connection) {
    let dir = tempfile::tempdir().expect("temp dir");
    let path = dir.path().join("pitwall.db");
    let store = Store::open(&path, 1_000).expect("store");
    let conn = Connection::open(&path).expect("a second connection");
    (dir, store, conn)
}

fn ask(ask_id: &str, created_ms: i64, state: &str) -> pb::Ask {
    pb::Ask {
        ask_id: ask_id.into(),
        door: "x_post".into(),
        source_id: "2124171199002345472".into(),
        source_title: "@samrivera: Claude Code hooks".into(),
        project_id: "project-1".into(),
        agent: "claude".into(),
        model: "opus".into(),
        note: "Make it so.".into(),
        device_id: "phone-1".into(),
        device_name: String::new(),
        created_ms,
        state: state.into(),
        problem: String::new(),
        workspace_id: String::new(),
        chat_id: String::new(),
    }
}

fn id(n: usize) -> String {
    format!("0b6c3a52-9d4e-4f1a-8c2b-{n:012}")
}

#[test]
fn e1802_an_ask_is_stored_once_and_changes_only_what_it_became() {
    let (_dir, store, conn) = store();
    let first = ask(&id(1), 5_000, "starting");
    assert!(store.insert_ask(&first, "high").expect("insert"));
    let effort: String = conn
        .query_row("SELECT effort FROM ask WHERE ask_id = ?1", [&first.ask_id], |row| row.get(0))
        .expect("the effort");
    assert_eq!(effort, "high");
    // The same ID again: nothing changes.
    let other = pb::Ask {
        note: "Another note.".into(),
        ..ask(&id(1), 9_000, "failed")
    };
    assert!(!store.insert_ask(&other, "low").expect("insert again"));
    assert_eq!(store.ask(&first.ask_id).expect("read"), Some(first.clone()));
    assert_eq!(store.ask(&id(2)).expect("read"), None);

    let became = pb::Ask {
        state: "started".into(),
        workspace_id: "w-1".into(),
        chat_id: "c-1".into(),
        // Not written: only what the ask became.
        note: "changed".into(),
        device_name: "not stored".into(),
        ..first.clone()
    };
    store.update_ask(&became).expect("update");
    assert_eq!(
        store.ask(&first.ask_id).expect("read"),
        Some(pb::Ask {
            state: "started".into(),
            workspace_id: "w-1".into(),
            chat_id: "c-1".into(),
            ..first
        })
    );
    assert!(matches!(store.update_ask(&ask(&id(3), 1, "failed")), Err(StoreError::NotFound(_))));
    // The schema holds the states and doors of section 9 only.
    assert!(store.insert_ask(&ask(&id(4), 1, "done"), "").is_err());
    let bad_door = pb::Ask {
        door: "email".into(),
        ..ask(&id(5), 1, "starting")
    };
    assert!(store.insert_ask(&bad_door, "").is_err());
}

#[test]
fn e1802_asks_are_listed_newest_first_at_most_asks_list_max() {
    let (_dir, store, _conn) = store();
    for n in 0..ASKS_LIST_MAX + 2 {
        // Two asks of each time: the larger ID first between them.
        store.insert_ask(&ask(&id(n), (n / 2) as i64, "started"), "").expect("insert");
    }
    let listed = store.list_asks().expect("list");
    assert_eq!(listed.len(), ASKS_LIST_MAX);
    let expected: Vec<String> = (2..ASKS_LIST_MAX + 2).rev().map(id).collect();
    let got: Vec<String> = listed.iter().map(|ask| ask.ask_id.clone()).collect();
    assert_eq!(got, expected);
}

#[test]
fn e1802_asks_left_starting_are_failed_unless_they_run() {
    let (_dir, store, _conn) = store();
    for (n, state) in [(1, "starting"), (2, "starting"), (3, "started"), (4, "failed"), (5, "starting")] {
        store.insert_ask(&ask(&id(n), n as i64, state), "").expect("insert");
    }
    let marked = store
        .fail_starting_asks(&[id(2), id(9)], "Bastion restarted before the work started.")
        .expect("fail");
    assert_eq!(marked, 2);
    let states: Vec<(String, String, String)> = store
        .list_asks()
        .expect("list")
        .into_iter()
        .map(|ask| (ask.ask_id, ask.state, ask.problem))
        .collect();
    let restarted = "Bastion restarted before the work started.".to_string();
    assert_eq!(
        states,
        [
            (id(5), "failed".into(), restarted.clone()),
            (id(4), "failed".into(), String::new()),
            (id(3), "started".into(), String::new()),
            (id(2), "starting".into(), String::new()),
            (id(1), "failed".into(), restarted),
        ]
    );
    assert_eq!(store.fail_starting_asks(&[id(2)], "again").expect("fail"), 0);
}

#[test]
fn e1802_a_build_reads_a_post_its_media_and_its_day() {
    let (_dir, store, conn) = store();
    // Noon UTC: the same day on the clock of any host.
    let json = r#"{"data": {"id": "21", "created_at": "2026-11-24T12:00:00.000Z", "text": "Café"}, "includes": {}}"#;
    for (post_id, seq, json) in [("21", 2, json), ("22", 1, r#"{"data": {"id": "22"}}"#)] {
        conn.execute(
            "INSERT INTO x_post (post_id, seq, json, author_username, author_name, text, saved_ms) VALUES (?1, ?2, ?3, 'sam', 'Sam Rivera', 'Café', 5)",
            params![post_id, seq, json],
        )
        .expect("a post");
    }
    assert_eq!(
        store.build_post("21").expect("read"),
        Some(BuildPost {
            json: json.into(),
            author_username: "sam".into(),
            author_name: "Sam Rivera".into(),
            day: "24 11 2026".into(),
        })
    );
    assert_eq!(store.build_post("22").expect("read").map(|post| post.day), Some(String::new()));
    assert_eq!(store.build_post("23").expect("read"), None);

    for (post_id, media_key, place, kind, state, file) in [
        ("21", "13_b", 1, "video", "stored", "13_b.mp4"),
        ("21", "3_a", 0, "photo", "waiting", ""),
        ("21", "16_c", 2, "animated_gif", "too_large", ""),
        ("22", "3_d", 0, "photo", "stored", "3_d.jpg"),
    ] {
        conn.execute(
            "INSERT INTO x_media (post_id, media_key, place, kind, url, state, file) VALUES (?1, ?2, ?3, ?4, 'https://pbs.twimg.com/m', ?5, ?6)",
            params![post_id, media_key, place, kind, state, file],
        )
        .expect("a medium");
    }
    let medium = |media_key: &str, kind: &str, state: &str, file: &str| BuildMedium {
        media_key: media_key.into(),
        kind: kind.into(),
        state: state.into(),
        file: file.into(),
    };
    assert_eq!(
        store.build_media("21").expect("media"),
        [
            medium("3_a", "photo", "waiting", ""),
            medium("13_b", "video", "stored", "13_b.mp4"),
            medium("16_c", "animated_gif", "too_large", ""),
        ]
    );
    assert!(store.build_media("23").expect("media").is_empty());
}

#[test]
fn e1802_the_day_of_an_idea_is_on_the_clock_of_the_host() {
    let (_dir, store, _conn) = store();
    let idea = pb::Idea {
        idea_id: id(1),
        title: "A walk app".into(),
        source: "typed".into(),
        // 5 Nov 2026 at noon UTC.
        created_ms: 1_793_880_000_000,
        ..Default::default()
    };
    store.save_idea(&idea, 1_000).expect("the idea");
    assert_eq!(store.idea_day(&id(1)).expect("read"), Some("05 11 2026".into()));
    assert_eq!(store.idea_day(&id(2)).expect("read"), None);
}

/// A stored JSON that does not parse makes `json_extract` fail: the read
/// gives the post with no day, so the engine reads the JSON on its own.
#[test]
fn e1802_a_post_whose_json_does_not_parse_is_read_with_no_day() {
    let (_dir, store, conn) = store();
    conn.execute(
        "INSERT INTO x_post (post_id, seq, json, author_username, author_name, text, saved_ms) VALUES ('31', 1, '{\"data\": ', 'sam', 'Sam', '', 5)",
        [],
    )
    .expect("a post");
    assert_eq!(
        store.build_post("31").expect("read"),
        Some(BuildPost {
            json: "{\"data\": ".into(),
            author_username: "sam".into(),
            author_name: "Sam".into(),
            day: String::new(),
        })
    );
}
