//! Acceptance tests of card E47, through a whole engine: `usage_query` and
//! `limit_history` are commands (CONTRACTS-6.md sections 2 and 10).
//! `engine/store/tests/e47_usage_query.rs` has the rules.

mod common;

use common::engine_world::EngineWorld;
use pitwall_protocol::pb;
use pitwall_protocol::pb::command::Body;
use pitwall_protocol::pb::command_result::Result as Outcome;
use pitwall_protocol::pb::{ErrorCode, UsageKey};
use pitwall_store::{LimitSampleRow, UsageRows, UsageTurnRow};

/// Thursday 12 November 2026, 09:30:00 UTC.
const T: u64 = 1_794_475_800_000;

fn usage(group_by: &[UsageKey]) -> Body {
    Body::UsageQuery(pb::UsageQuery {
        from_ms: 0,
        to_ms: u64::MAX,
        group_by: group_by.iter().map(|key| *key as i32).collect(),
        filter: Vec::new(),
        utc_offset_minutes: 60,
    })
}

#[tokio::test(flavor = "multi_thread")]
async fn e47_the_engine_answers_the_two_usage_commands() {
    let w = EngineWorld::new("exit 1").await;
    let rows = UsageRows {
        turns: vec![UsageTurnRow {
            chat_id: "chat-1".into(),
            turn_id: "turn-1".into(),
            model: "fable".into(),
            ts_ms: T,
            organization_id: "org-1".into(),
            workspace_id: "ws-1".into(),
            agent: "claude".into(),
            agent_version: "2.1.322".into(),
            account: "a".into(),
            subagent_of: None,
            input_new: Some(10),
            cache_read: None,
            cache_write: None,
            output: Some(40),
            reasoning: None,
            cost_reported_usd: None,
            duration_ms: Some(1_000),
            status: "completed".into(),
            segment: 1,
            offset: 10,
        }],
        tools: Vec::new(),
        limits: vec![LimitSampleRow {
            ts_ms: T,
            account: "a".into(),
            agent: "claude".into(),
            window: "five_hour".into(),
            used_percent: Some(12.5),
            resets_at_ms: None,
            status: "allowed".into(),
            source: "event".into(),
            trigger: "event".into(),
            chat_id: None,
            turn_id: None,
        }],
    };
    w.store.lock().expect("lock").insert_usage(&rows).expect("insert");

    // No workspace is named: the commands work with none at all.
    let Ok(Outcome::UsageReport(report)) = w.run(usage(&[UsageKey::DayHour, UsageKey::Model])).await else {
        panic!("usage_query gave no report");
    };
    assert!(!report.cut);
    assert_eq!(report.rows.len(), 1);
    assert_eq!(report.rows[0].keys, ["2026-11-12 10", "fable"], "one hour east of UTC");
    assert_eq!(report.rows[0].turns, 1);

    let error = w.run(usage(&[UsageKey::Tool, UsageKey::Model])).await.expect_err("refused");
    assert_eq!(error.code, ErrorCode::InvalidArgument as i32);

    let history = Body::LimitHistory(pb::LimitHistory {
        from_ms: 0,
        to_ms: u64::MAX,
        account: String::new(),
        bucket_ms: 0,
    });
    let Ok(Outcome::LimitSamples(samples)) = w.run(history).await else {
        panic!("limit_history gave no samples");
    };
    assert_eq!(samples.samples.len(), 1);
    assert_eq!(samples.samples[0].standard_window, "session");
    assert_eq!(samples.samples[0].used_percent, Some(12.5));
    w.registry.shutdown().await;
}
