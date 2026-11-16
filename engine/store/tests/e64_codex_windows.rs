//! Acceptance tests of card E64: the standard windows of Codex
//! (CONTRACTS-5.md 12.2, the two rows that part 5 adds to the table of
//! CONTRACTS-6.md 10.2), alone and in `limit_history`.

use pitwall_protocol::pb;
use pitwall_store::usage_query::{codex_standard_window, standard_window};
use pitwall_store::{LimitSampleRow, Store, UsageRows};

#[test]
fn e64_the_two_codex_rows() {
    for (native, standard) in [
        ("codex:primary:300", "session"),
        ("codex:secondary:300", "session"),
        ("codex:primary:10080", "weekly_all"),
        ("codex:secondary:10080", "weekly_all"),
        // Any other name stays as it is.
        ("codex:primary:60", "codex:primary:60"),
        ("codex:primary", "codex:primary"),
        ("codex:third:300", "codex:third:300"),
        ("codex:primary:300:x", "codex:primary:300:x"),
        ("codex:primary:+300", "codex:primary:+300"),
        ("codex:primary: 300", "codex:primary: 300"),
        ("codex:Primary:300", "codex:Primary:300"),
        ("codex:", "codex:"),
        ("codex::300", "codex::300"),
    ] {
        assert_eq!(codex_standard_window(native), standard, "{native:?}");
        assert_eq!(standard_window(native), standard, "{native:?}: through standard_window");
    }
}

#[test]
fn e64_a_window_of_another_limit_id_stays_native() {
    // `<limitId>:<slot>:<minutes>` with another limit ID: not the table's.
    assert_eq!(standard_window("other:primary:300"), "other:primary:300");
    assert_eq!(standard_window("Codex:primary:300"), "Codex:primary:300");
    // The rows of Claude are unchanged.
    assert_eq!(standard_window("five_hour"), "session");
    assert_eq!(codex_standard_window("codex:secondary:10080"), "weekly_all");
}

#[test]
fn e64_limit_history_names_the_codex_windows() {
    let store = Store::open_in_memory(1).expect("open");
    let sample = |agent: &str, window: &str| LimitSampleRow {
        ts_ms: 1_000,
        account: "a".into(),
        agent: agent.into(),
        window: window.into(),
        used_percent: Some(1.0),
        resets_at_ms: Some(2_000),
        status: "allowed".into(),
        source: "event".into(),
        trigger: "event".into(),
        chat_id: None,
        turn_id: None,
    };
    store
        .insert_usage(&UsageRows {
            limits: vec![
                sample("codex", "codex:primary:300"),
                sample("codex", "codex:secondary:10080"),
                sample("claude", "five_hour"),
            ],
            ..Default::default()
        })
        .expect("insert");
    let history = store
        .limit_history(&pb::LimitHistory {
            from_ms: 0,
            to_ms: u64::MAX,
            account: "a".into(),
            bucket_ms: 0,
        })
        .expect("the samples");
    let seen: Vec<(&str, &str, &str)> = history
        .samples
        .iter()
        .map(|s| (s.agent.as_str(), s.window.as_str(), s.standard_window.as_str()))
        .collect();
    let mut seen = seen;
    seen.sort();
    assert_eq!(
        seen,
        [
            ("claude", "five_hour", "session"),
            ("codex", "codex:primary:300", "session"),
            ("codex", "codex:secondary:10080", "weekly_all"),
        ],
        "both kinds of the account a, each sample with its kind (12.3)"
    );
}
