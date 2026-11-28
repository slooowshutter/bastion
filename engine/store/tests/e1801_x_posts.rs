//! Card E1801: the tables of the posts bookmarked on X, their media and
//! folders (CONTRACTS-18.md sections 4 and 9), on a real SQLite store.

use pitwall_protocol::pb;
use pitwall_store::Store;
use pitwall_store::x_posts::{XMediaFile, XMediaRow, XPostRow};

fn store() -> Store {
    Store::open_in_memory(1_000).expect("store")
}

fn medium(post_id: &str, media_key: &str) -> XMediaRow {
    XMediaRow {
        post_id: post_id.into(),
        media_key: media_key.into(),
        kind: "photo".into(),
        url: format!("https://pbs.twimg.com/media/{media_key}.jpg"),
        preview_url: String::new(),
    }
}

/// A post whose JSON holds `filler` bytes of text.
fn post(post_id: &str, seq: i64, filler: usize, media: &[&str]) -> XPostRow {
    XPostRow {
        post_id: post_id.into(),
        seq,
        json: format!(r#"{{"data":{{"id":"{post_id}","text":"{}"}}}}"#, "a".repeat(filler)),
        author_username: "ann".into(),
        author_name: "Ann".into(),
        text: "a".repeat(filler),
        saved_ms: 5_000 + seq,
        media: media.iter().map(|key| medium(post_id, key)).collect(),
    }
}

fn ids(posts: &[pb::XPost]) -> Vec<&str> {
    posts.iter().map(|post| post.post_id.as_str()).collect()
}

#[test]
fn e1801_a_post_is_written_once_with_its_media_waiting() {
    let s = store();
    assert_eq!((s.x_post_count().expect("count"), s.x_top_seq().expect("top")), (0, None));
    assert!(s.add_x_post(&post("100", 7, 10, &["3_1", "7_2"])).expect("add"));
    assert!(s.has_x_post("100").expect("has"));
    assert!(!s.has_x_post("101").expect("has"));

    // The same post again, from another sync: nothing changes.
    let mut again = post("100", 9, 20, &["3_9"]);
    again.text = "changed".into();
    assert!(!s.add_x_post(&again).expect("add again"));
    assert_eq!((s.x_post_count().expect("count"), s.x_top_seq().expect("top")), (1, Some(7)));

    let (posts, more) = s.list_x_posts(0, "", 1_000_000).expect("list");
    assert!(!more);
    assert_eq!(posts.len(), 1);
    let listed = &posts[0];
    assert_eq!((listed.post_id.as_str(), listed.seq, listed.saved_ms), ("100", 7, 5_007));
    assert_eq!(listed.json, post("100", 7, 10, &[]).json);
    let media: Vec<(&str, &str, u64)> = listed
        .media
        .iter()
        .map(|m| (m.media_key.as_str(), m.state.as_str(), m.bytes))
        .collect();
    assert_eq!(media, [("3_1", "waiting", 0), ("7_2", "waiting", 0)]);
}

#[test]
fn e1801_the_list_pages_by_seq_under_its_byte_limit() {
    let s = store();
    for (n, seq) in [(1, 10), (2, 30), (3, 20), (4, 40), (5, 50)] {
        s.add_x_post(&post(&format!("10{n}"), seq, 1_000, &[])).expect("add");
    }
    // Each post takes a little over 1,000 bytes: two fit in 2,500.
    let (first, more) = s.list_x_posts(0, "", 2_500).expect("first page");
    assert_eq!((ids(&first), more), (vec!["105", "104"], true));
    let (second, more) = s.list_x_posts(first[1].seq, "", 2_500).expect("second page");
    assert_eq!((ids(&second), more), (vec!["102", "103"], true));
    let (last, more) = s.list_x_posts(second[1].seq, "", 2_500).expect("last page");
    assert_eq!((ids(&last), more), (vec!["101"], false));

    // A post above the limit alone still comes, so a list always moves on.
    let (one, more) = s.list_x_posts(0, "", 10).expect("tiny limit");
    assert_eq!((ids(&one), more), (vec!["105"], true));
}

#[test]
fn e1801_folders_are_kept_renamed_removed_and_counted() {
    let s = store();
    s.add_x_post(&post("100", 1, 5, &[])).expect("add");
    s.add_x_post(&post("101", 2, 5, &[])).expect("add");
    s.set_x_folders(&[("f2".into(), "Rust".into()), ("f1".into(), "apps".into())])
        .expect("folders");
    assert!(!s.x_folder_has_links("f1").expect("links"));
    // A link before its post (4.4 step 3) is kept and does not count yet.
    s.link_x_posts("f1", &["101".into(), "100".into(), "999".into()]).expect("link");
    s.link_x_posts("f2", &["100".into()]).expect("link");
    s.link_x_posts("f2", &["100".into()]).expect("a link that exists");
    assert!(s.x_folder_has_links("f1").expect("links"));
    assert!(s.x_folder_has_post("f1", "999").expect("link"));
    assert!(!s.x_folder_has_post("f2", "101").expect("no link"));

    let folders = s.x_folders().expect("folders");
    let counted: Vec<(&str, &str, u32)> = folders.iter().map(|f| (f.folder_id.as_str(), f.name.as_str(), f.count)).collect();
    assert_eq!(counted, [("f1", "apps", 2), ("f2", "Rust", 1)]);

    let (in_f2, _) = s.list_x_posts(0, "f2", 1_000_000).expect("f2");
    assert_eq!(ids(&in_f2), ["100"]);
    assert_eq!(in_f2[0].folder_ids, ["f1", "f2"]);

    // The post comes: its link counts.
    s.add_x_post(&post("999", 3, 5, &[])).expect("add");
    assert_eq!(s.x_folders().expect("folders")[0].count, 3);

    // f1 is renamed, f2 is no longer listed: it goes with its links.
    s.set_x_folders(&[("f1".into(), "Apps".into())]).expect("folders");
    let folders = s.x_folders().expect("folders");
    assert_eq!(
        folders.iter().map(|f| (f.folder_id.as_str(), f.name.as_str())).collect::<Vec<_>>(),
        [("f1", "Apps")]
    );
    assert!(!s.x_folder_has_links("f2").expect("links"));
    let (in_f2, _) = s.list_x_posts(0, "f2", 1_000_000).expect("f2");
    assert!(in_f2.is_empty());
}

#[test]
fn e1801_media_move_from_waiting_to_their_end() {
    let s = store();
    s.add_x_post(&post("100", 1, 5, &["3_1", "3_2"])).expect("add");
    s.add_x_post(&post("200", 2, 5, &["3_3", "3_4"])).expect("add");
    // The newest post first, each post's media in their order.
    let waiting: Vec<String> = s.waiting_x_media().expect("waiting").into_iter().map(|m| m.media_key).collect();
    assert_eq!(waiting, ["3_3", "3_4", "3_1", "3_2"]);
    assert_eq!(s.waiting_x_media().expect("waiting")[0], medium("200", "3_3"));

    let file = XMediaFile {
        file: "3_3.jpg".into(),
        preview_file: String::new(),
        bytes: 1_234,
    };
    s.x_media_stored("200", "3_3", &file).expect("stored");
    s.x_media_too_large("200", "3_4").expect("too large");
    s.x_media_failed("100", "3_1").expect("failed");
    // Three tries over three syncs, then `failed`.
    for state in ["waiting", "waiting", "failed"] {
        s.x_media_try_failed("100", "3_2").expect("a try");
        let (posts, _) = s.list_x_posts(0, "", 1_000_000).expect("list");
        assert_eq!(posts[1].media[1].state, state);
    }
    assert!(s.waiting_x_media().expect("waiting").is_empty());

    let (posts, _) = s.list_x_posts(0, "", 1_000_000).expect("list");
    let states: Vec<(&str, &str, u64)> = posts
        .iter()
        .flat_map(|p| p.media.iter().map(|m| (m.media_key.as_str(), m.state.as_str(), m.bytes)))
        .collect();
    assert_eq!(
        states,
        [
            ("3_3", "stored", 1_234),
            ("3_4", "too_large", 0),
            ("3_1", "failed", 0),
            ("3_2", "failed", 0)
        ]
    );
    assert_eq!(s.x_media_file("3_3").expect("file"), Some(file));
    assert_eq!(s.x_media_file("3_4").expect("not stored"), None);
    assert_eq!(s.x_media_file("nope").expect("unknown"), None);
}
