//! Card E1804: the owner's marks on a post from X, read and its category
//! (CONTRACTS-18.md section 11), on a real SQLite store: the filters with a
//! folder and with paging, and the counts.

use bastion_protocol::pb;
use bastion_store::Store;
use bastion_store::x_posts::XPostRow;

/// A post whose JSON holds `filler` bytes of text.
fn post(post_id: &str, seq: i64, filler: usize) -> XPostRow {
    XPostRow {
        post_id: post_id.into(),
        seq,
        json: format!(r#"{{"data":{{"id":"{post_id}","text":"{}"}}}}"#, "a".repeat(filler)),
        author_username: "ann".into(),
        author_name: "Ann".into(),
        text: String::new(),
        saved_ms: 5_000 + seq,
        media: Vec::new(),
    }
}

fn ids(posts: &[pb::XPost]) -> Vec<&str> {
    posts.iter().map(|post| post.post_id.as_str()).collect()
}

/// Posts 1 to 6 (6 newest); 2, 4 and 6 are in "Rust", 4 and 6 are read, 1 to 4 are in the folder f.
fn marked() -> Store {
    let s = Store::open_in_memory(1_000).expect("store");
    for n in 1..=6 {
        assert!(s.add_x_post(&post(&n.to_string(), n, 1_000)).expect("add"));
    }
    for id in ["2", "4", "6"] {
        assert!(s.set_x_post_category(id, "Rust").expect("filed"));
    }
    for id in ["4", "6"] {
        assert!(s.mark_x_post_read(id, true, 9_000).expect("read"));
    }
    s.set_x_folders(&[("f".into(), "Folder".into())]).expect("folders");
    s.link_x_posts("f", &["1".into(), "2".into(), "3".into(), "4".into()])
        .expect("links");
    s
}

#[test]
fn e1804_the_filters_alone_together_and_with_a_folder() {
    let s = marked();
    let list = |folder: &str, category: &str, unread: bool| {
        let (posts, more) = s.list_x_posts_filtered(0, folder, category, unread, 1_000_000).expect("list");
        assert!(!more);
        ids(&posts).into_iter().map(str::to_string).collect::<Vec<_>>()
    };
    assert_eq!(list("", "", false), ["6", "5", "4", "3", "2", "1"]);
    assert_eq!(list("", "", true), ["5", "3", "2", "1"]);
    assert_eq!(list("", "rUST", false), ["6", "4", "2"]);
    assert_eq!(list("", "Rust", true), ["2"]);
    assert_eq!(list("f", "Rust", false), ["4", "2"]);
    assert_eq!(list("f", "", true), ["3", "2", "1"]);
    assert_eq!(list("f", "Rust", true), ["2"]);
    assert!(list("", "Go", false).is_empty());
    // The old call is every post.
    assert_eq!(
        ids(&s.list_x_posts(0, "", 1_000_000).expect("list").0),
        ["6", "5", "4", "3", "2", "1"]
    );
}

#[test]
fn e1804_a_filtered_list_pages_by_seq() {
    let s = marked();
    // About 1,100 bytes a post: two fit in 2,500.
    let (first, more) = s.list_x_posts_filtered(0, "", "", true, 2_500).expect("first");
    assert_eq!((ids(&first), more), (vec!["5", "3"], true));
    let (second, more) = s.list_x_posts_filtered(first[1].seq, "", "", true, 2_500).expect("second");
    assert_eq!((ids(&second), more), (vec!["2", "1"], false));
}

#[test]
fn e1804_the_marks_and_the_counts() {
    let s = marked();
    let post = s.x_post("4").expect("read").expect("there");
    assert_eq!((post.read_ms, post.category.as_str()), (9_000, "Rust"));
    // Read again keeps the first time; unread is 0.
    assert!(s.mark_x_post_read("4", true, 12_000).expect("again"));
    assert_eq!(s.x_post("4").expect("read").expect("there").read_ms, 9_000);
    assert!(s.mark_x_post_read("4", false, 12_000).expect("unread"));
    assert_eq!(s.x_post("4").expect("read").expect("there").read_ms, 0);

    assert!(s.set_x_post_category("1", "apps").expect("filed"));
    let counts: Vec<(String, u32, u32)> = s
        .x_categories()
        .expect("categories")
        .into_iter()
        .map(|c| (c.name, c.count, c.unread))
        .collect();
    assert_eq!(counts, [("apps".to_string(), 1, 1), ("Rust".to_string(), 3, 2)]);
    assert_eq!(s.x_unread_count().expect("unread"), 5);

    // No such post: nothing changes, and the answer says so.
    assert!(!s.mark_x_post_read("9", true, 1).expect("none"));
    assert!(!s.set_x_post_category("9", "Rust").expect("none"));
    assert!(s.x_post("9").expect("read").is_none());
}
