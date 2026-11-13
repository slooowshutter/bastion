//! Acceptance tests of card E64: every lookup of a limit is by the kind
//! and the account together (CONTRACTS-5.md 12.3, 13.1; CONTRACTS-6.md
//! 9.2).

use std::path::{Path, PathBuf};

use pitwall_core::limits::LIMIT_SAMPLE_FRESH;
use pitwall_protocol::pb;
use pitwall_store::LimitSampleRow;
use pitwall_work::chats::accounts::{account_folder, kind_accounts, kind_samples};

const NOW: u64 = 10_000_000_000;

fn sample(agent: &str, account: &str, window: &str, ts_ms: u64, percent: f64) -> LimitSampleRow {
    LimitSampleRow {
        ts_ms,
        account: account.into(),
        agent: agent.into(),
        window: window.into(),
        used_percent: Some(percent),
        resets_at_ms: None,
        status: if percent >= 100.0 { "limited" } else { "allowed" }.into(),
        source: "event".into(),
        trigger: "event".into(),
        chat_id: None,
        turn_id: None,
    }
}

fn windows(rows: &[LimitSampleRow]) -> Vec<(String, String, String)> {
    let mut seen: Vec<(String, String, String)> = rows
        .iter()
        .map(|row| (row.agent.clone(), row.account.clone(), row.window.clone()))
        .collect();
    seen.sort();
    seen
}

#[test]
fn e64_the_accounts_of_a_kind_in_their_order() {
    let account = |agent: &str, name: &str| pb::AgentAccount {
        account_id: format!("{agent}-{name}"),
        agent: agent.into(),
        name: name.into(),
    };
    let organization = pb::Organization {
        accounts: vec![
            account("claude", "a"),
            account("codex", "c"),
            account("claude", "b"),
            account("codex", "a"),
            account("acp", "a"),
        ],
        ..Default::default()
    };
    assert_eq!(kind_accounts(&organization, "claude"), ["a", "b"]);
    assert_eq!(kind_accounts(&organization, "codex"), ["c", "a"]);
    assert_eq!(kind_accounts(&organization, "acp"), ["a"]);
    assert!(
        kind_accounts(&organization, "opencode").is_empty(),
        "a kind, never the ID of an entry"
    );
    assert!(kind_accounts(&pb::Organization::default(), "codex").is_empty());
}

#[test]
fn e64_a_full_claude_a_never_counts_against_codex_a() {
    let samples = vec![
        sample("claude", "a", "five_hour", NOW - 1_000, 100.0),
        sample("codex", "a", "codex:primary:300", NOW - 1_000, 20.0),
        sample("codex", "a", "codex:secondary:10080", NOW - 1_000, 30.0),
        sample("codex", "b", "codex:primary:300", NOW - 1_000, 100.0),
    ];
    assert_eq!(
        windows(&kind_samples(samples.clone(), "codex", "a", NOW)),
        [
            ("codex".into(), "a".into(), "codex:primary:300".into()),
            ("codex".into(), "a".into(), "codex:secondary:10080".into()),
        ]
    );
    assert_eq!(
        windows(&kind_samples(samples.clone(), "claude", "a", NOW)),
        [("claude".into(), "a".into(), "five_hour".into())]
    );
    assert!(kind_samples(samples, "acp", "a", NOW).is_empty());
}

#[test]
fn e64_the_newest_fresh_sample_of_each_codex_window_counts() {
    let fresh_ms = LIMIT_SAMPLE_FRESH.as_millis() as u64;
    let samples = vec![
        // Two samples of the session window: the newer one counts.
        sample("codex", "a", "codex:primary:300", NOW - 5_000, 100.0),
        sample("codex", "a", "codex:primary:300", NOW - 1_000, 40.0),
        // A sample at the limit of LIMIT_SAMPLE_FRESH is not fresh; one
        // just inside it is.
        sample("codex", "a", "codex:secondary:10080", NOW - fresh_ms, 100.0),
        sample("codex", "a", "codex:secondary:60", NOW - fresh_ms + 1, 10.0),
    ];
    let kept = kind_samples(samples, "codex", "a", NOW);
    let mut seen: Vec<(String, u64)> = kept.iter().map(|row| (row.window.clone(), row.ts_ms)).collect();
    seen.sort();
    assert_eq!(
        seen,
        [
            ("codex:primary:300".to_string(), NOW - 1_000),
            ("codex:secondary:60".to_string(), NOW - fresh_ms + 1),
        ]
    );
}

#[test]
fn e64_the_config_folder_of_an_account_of_each_kind() {
    let home = Path::new("/Users/owner");
    assert_eq!(account_folder(home, "claude", "b"), Some(PathBuf::from("/Users/owner/.claude-b")));
    assert_eq!(account_folder(home, "codex", "b"), Some(PathBuf::from("/Users/owner/.codex-b")));
    for (kind, account) in [
        ("claude", "a"),
        ("codex", "a"),
        ("acp", "a"),
        ("acp", "b"),
        ("codex", "provider:local"),
        ("opencode", "b"),
        ("codex", "../x"),
        ("codex", "x/y"),
        ("codex", ".."),
        ("codex", "."),
    ] {
        assert_eq!(account_folder(home, kind, account), None, "{kind} {account}");
    }
}
