//! Acceptance tests of card E18: terminals, stored command results and the
//! move from the state file. CONTRACTS-2.md section 2, CONTRACTS.md 8.1.

use bastion_protocol::ids::new_id;
use bastion_store::{Store, TerminalRow};

const DAY_MS: u64 = 86_400_000;
const TTL_MS: u64 = 7 * DAY_MS;

fn store() -> Store {
    Store::open_in_memory(1_000).expect("open")
}

fn terminal(created_ms: u64) -> TerminalRow {
    TerminalRow {
        terminal_id: new_id(),
        workspace_id: String::new(),
        name: String::new(),
        folder: "~/code".into(),
        folder_private: false,
        git_login_id: String::new(),
        cols: 120,
        rows: 40,
        created_ms,
        restarts: 0,
        running: true,
        pid: 0,
        pid_start: 0,
    }
}

#[test]
fn e18_terminals_are_put_listed_and_removed() {
    let store = store();
    let first = terminal(3_000);
    let second = TerminalRow {
        workspace_id: new_id(),
        name: "Setup".into(),
        folder: "/Users/someone/picked".into(),
        folder_private: true,
        git_login_id: new_id(),
        pid: 4_242,
        pid_start: 1_794_400_000_123_456,
        ..terminal(2_000)
    };
    store.put_terminal(&first).expect("first");
    store.put_terminal(&second).expect("second");
    assert_eq!(store.terminals().expect("list"), [second.clone(), first.clone()]);

    let later = TerminalRow {
        cols: 1_000,
        rows: 2,
        restarts: 3,
        running: false,
        ..first.clone()
    };
    store.put_terminal(&later).expect("replace");
    assert_eq!(store.terminals().expect("list"), [second.clone(), later]);

    store.remove_terminal(&first.terminal_id).expect("remove");
    store.remove_terminal(&first.terminal_id).expect("a second remove is no error");
    assert_eq!(store.terminals().expect("list"), [second]);
}

#[test]
fn e18_a_stored_result_is_kept_for_its_time_and_never_replaced() {
    let store = store();
    let id = new_id();
    assert_eq!(store.stored_result(&id, 10, TTL_MS).expect("read"), None);
    store.store_result(&id, 1_000, &[1, 2, 3]).expect("store");
    store.store_result(&id, 2_000, &[9, 9]).expect("a second store keeps the first");
    assert_eq!(
        store.stored_result(&id, 1_000 + TTL_MS, TTL_MS).expect("at the limit"),
        Some(vec![1, 2, 3])
    );
    assert_eq!(store.stored_result(&id, 1_001 + TTL_MS, TTL_MS).expect("past the limit"), None);

    let young = new_id();
    store.store_result(&young, 5 * DAY_MS, &[]).expect("an empty result");
    assert_eq!(store.prune_results(1_001 + TTL_MS, TTL_MS).expect("prune"), 1);
    assert_eq!(store.prune_results(1_001 + TTL_MS, TTL_MS).expect("prune again"), 0);
    assert_eq!(store.stored_result(&young, 6 * DAY_MS, TTL_MS).expect("read"), Some(vec![]));
}

#[test]
fn e18_the_state_of_part_1_moves_in_one_time() {
    let dir = tempfile::tempdir().expect("temp dir");
    let path = dir.path().join("bastion.db");
    let store = Store::open(&path, 1_000).expect("open");
    let terminals = [terminal(2_000), terminal(3_000)];
    let results = [(new_id(), 4_000u64, vec![7u8, 8]), (new_id(), 5_000, vec![])];
    assert!(store.import_state("host-1", 12, &terminals, &results).expect("import"));
    assert_eq!(store.terminals().expect("list"), terminals);
    assert_eq!(store.stored_result(&results[0].0, 4_000, TTL_MS).expect("read"), Some(vec![7, 8]));
    assert_eq!(store.stored_result(&results[1].0, 5_000, TTL_MS).expect("read"), Some(vec![]));

    // A second import changes nothing: the store has a host ID.
    assert!(!store.import_state("host-2", 1, &[terminal(9_000)], &[]).expect("import again"));
    assert_eq!(store.terminals().expect("list").len(), 2);
    drop(store);

    // `host_id` and `starts` are in the table `engine`, as text.
    let read = |key: &str| {
        let output = std::process::Command::new("sqlite3")
            .arg(&path)
            .arg(format!("SELECT value FROM engine WHERE key = '{key}'"))
            .output()
            .expect("the sqlite3 program of the system");
        String::from_utf8(output.stdout).expect("utf-8").trim().to_string()
    };
    assert_eq!(read("host_id"), "host-1");
    assert_eq!(read("starts"), "12");
}
