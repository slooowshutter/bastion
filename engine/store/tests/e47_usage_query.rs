//! Acceptance tests of card E47: `usage_query` and `limit_history`
//! (CONTRACTS-6.md section 10), on a store that each test fills by hand.

use bastion_core::limits::{LIMIT_REPORT_BYTES, USAGE_REPORT_BYTES, USAGE_ROWS_MAX};
use bastion_protocol::pb;
use bastion_protocol::pb::UsageKey;
use bastion_store::usage_query::{UNKNOWN_WORKSPACE, standard_window};
use bastion_store::{ChatRow, LimitSampleRow, ProjectRow, Store, StoreError, ToolCallRow, UsageRows, UsageTurnRow};
use prost::Message;

/// Thursday 12 November 2026, 09:30:00 UTC.
const T: u64 = 1_794_475_800_000;
const MINUTE: u64 = 60_000;
const HOUR: u64 = 3_600_000;
const DAY: u64 = 86_400_000;

fn store() -> Store {
    Store::open_in_memory(1_000).expect("open")
}

/// One model of one turn that ended at `ts_ms` and took one second.
fn turn(chat_id: &str, turn_id: &str, model: &str, ts_ms: u64) -> UsageTurnRow {
    UsageTurnRow {
        chat_id: chat_id.into(),
        turn_id: turn_id.into(),
        model: model.into(),
        ts_ms,
        organization_id: "org-1".into(),
        workspace_id: "ws-1".into(),
        agent: "claude".into(),
        agent_version: "2.1.322".into(),
        account: "a".into(),
        subagent_of: None,
        input_new: Some(10),
        cache_read: Some(20),
        cache_write: Some(30),
        output: Some(40),
        reasoning: None,
        cost_reported_usd: Some(0.25),
        duration_ms: Some(1_000),
        status: "completed".into(),
        segment: 1,
        offset: 10,
    }
}

fn tool(chat_id: &str, item_id: &str, name: &str, ts_ms: u64) -> ToolCallRow {
    ToolCallRow {
        chat_id: chat_id.into(),
        turn_id: "turn-1".into(),
        item_id: item_id.into(),
        ts_ms,
        tool: name.into(),
        source: "builtin".into(),
        duration_ms: Some(100),
        status: "completed".into(),
        approval: None,
        input_bytes: 10,
        output_bytes: 20,
    }
}

fn sample(ts_ms: u64, account: &str, window: &str, percent: f64) -> LimitSampleRow {
    LimitSampleRow {
        ts_ms,
        account: account.into(),
        agent: "claude".into(),
        window: window.into(),
        used_percent: Some(percent),
        resets_at_ms: Some(ts_ms + HOUR),
        status: "allowed".into(),
        source: "event".into(),
        trigger: "event".into(),
        chat_id: None,
        turn_id: None,
    }
}

fn with_turns(turns: Vec<UsageTurnRow>) -> Store {
    let store = store();
    store
        .insert_usage(&UsageRows {
            turns,
            ..Default::default()
        })
        .expect("insert");
    store
}

fn with_samples(limits: Vec<LimitSampleRow>) -> Store {
    let store = store();
    store
        .insert_usage(&UsageRows {
            limits,
            ..Default::default()
        })
        .expect("insert");
    store
}

/// A query of every row, grouped by `group_by`, in UTC.
fn query(group_by: &[UsageKey]) -> pb::UsageQuery {
    pb::UsageQuery {
        from_ms: 0,
        to_ms: u64::MAX,
        group_by: group_by.iter().map(|key| *key as i32).collect(),
        filter: Vec::new(),
        utc_offset_minutes: 0,
    }
}

fn only(key: UsageKey, values: &[&str]) -> pb::UsageFilter {
    pb::UsageFilter {
        key: key as i32,
        values: values.iter().map(|value| value.to_string()).collect(),
    }
}

fn rows(store: &Store, query: &pb::UsageQuery) -> Vec<pb::UsageRow> {
    let report = store.usage_query(query).expect("a report");
    assert!(!report.cut);
    report.rows
}

/// The keys of each row, joined with `|`, and its count of turns.
fn keys_and_turns(store: &Store, query: &pb::UsageQuery) -> Vec<(String, u64)> {
    rows(store, query).iter().map(|row| (row.keys.join("|"), row.turns)).collect()
}

fn sum(value: u64, reported: u64) -> Option<pb::UsageSum> {
    Some(pb::UsageSum { value, reported })
}

fn pairs(list: &[(&str, u64)]) -> Vec<(String, u64)> {
    list.iter().map(|(keys, turns)| (keys.to_string(), *turns)).collect()
}

// ------------------------------------------------------------ the windows

#[test]
fn e47_the_standard_window_of_each_native_name() {
    let table = [
        ("five_hour", "session"),
        ("Current session", "session"),
        ("seven_day", "weekly_all"),
        ("Current week (all models)", "weekly_all"),
        ("seven_day_opus", "weekly_opus"),
        ("seven_day_sonnet", "weekly_sonnet"),
        ("seven_day_Fable", "weekly_fable"),
        ("seven_day_oauth_apps", "weekly_oauth_apps"),
        ("Current week (Fable)", "weekly_fable"),
        ("Current week (Sonnet only)", "weekly_sonnet only"),
        // Any other name stays as it is.
        ("Current week", "Current week"),
        ("Current week ()", "Current week ()"),
        ("seven_day_", "seven_day_"),
        ("opus_daily", "opus_daily"),
        ("Five_hour", "Five_hour"),
        ("current session", "current session"),
        ("Current week (Fable) extra", "Current week (Fable) extra"),
        ("", ""),
    ];
    for (native, standard) in table {
        assert_eq!(standard_window(native), standard, "{native:?}");
    }
}

// ------------------------------------------------------ usage_query: turns

#[test]
fn e47_one_group_has_the_sums_of_its_rows() {
    // One turn with two models, and a turn of another chat with nothing reported.
    let mut second_model = turn("chat-1", "turn-1", "haiku", T);
    second_model.input_new = None;
    second_model.reasoning = Some(7);
    second_model.cost_reported_usd = Some(0.5);
    let mut silent = turn("chat-2", "turn-1", "fable", T + DAY);
    (silent.input_new, silent.cache_read, silent.cache_write, silent.output) = (None, None, None, None);
    (silent.cost_reported_usd, silent.duration_ms) = (None, None);
    let store = with_turns(vec![turn("chat-1", "turn-1", "fable", T), second_model, silent]);

    assert_eq!(
        rows(&store, &query(&[])),
        [pb::UsageRow {
            keys: Vec::new(),
            turns: 2,
            // Only one row of the three reports `input_new`.
            input_new: sum(10, 1),
            cache_read: sum(40, 2),
            cache_write: sum(60, 2),
            output: sum(80, 2),
            reasoning: sum(7, 1),
            cost_reported_usd: 0.75,
            // The second of the turn with two models counts one time.
            duration_ms: 1_000,
            calls: 0,
            failures: 0,
            output_bytes: 0,
            shared_turns: 0,
            ts_ms: 0,
            chat_id: String::new(),
            turn_id: String::new(),
        }]
    );
    // By model, the turn with two models is in two rows, each with its second.
    let by_model = rows(&store, &query(&[UsageKey::Model]));
    let seen: Vec<(String, u64, u64, Option<pb::UsageSum>)> = by_model
        .iter()
        .map(|row| (row.keys.join("|"), row.turns, row.duration_ms, row.input_new))
        .collect();
    assert_eq!(
        seen,
        [
            ("fable".to_string(), 2, 1_000, sum(10, 1)),
            ("haiku".to_string(), 1, 1_000, sum(0, 0))
        ],
        "a sum with nothing reported is set, with 0 and 0"
    );
    // The same turn with two durations: the longer one, one time.
    let mut longer = turn("chat-3", "turn-1", "haiku", T);
    longer.duration_ms = Some(4_000);
    let store = with_turns(vec![turn("chat-3", "turn-1", "fable", T), longer]);
    assert_eq!(rows(&store, &query(&[]))[0].duration_ms, 4_000);
}

#[test]
fn e47_no_row_gives_no_group() {
    let empty = store();
    assert_eq!(empty.usage_query(&query(&[])).expect("a report"), pb::UsageReport::default());
    assert_eq!(
        empty.usage_query(&query(&[UsageKey::Day])).expect("a report"),
        pb::UsageReport::default()
    );
    assert_eq!(
        empty.usage_query(&query(&[UsageKey::Tool])).expect("a report"),
        pb::UsageReport::default()
    );
}

#[test]
fn e47_the_time_keys_are_in_the_zone_of_the_client() {
    // 09:30 UTC on Thursday 12 November, and 00:30 UTC on Friday 13.
    let store = with_turns(vec![
        turn("chat-1", "turn-1", "fable", T),
        turn("chat-1", "turn-2", "fable", T + 15 * HOUR),
    ]);
    let at = |key: UsageKey, offset: i32| {
        let mut ask = query(&[key]);
        ask.utc_offset_minutes = offset;
        keys_and_turns(&store, &ask)
    };
    assert_eq!(at(UsageKey::Day, 0), pairs(&[("2026-11-12", 1), ("2026-11-13", 1)]));
    // One hour west of UTC both are on the 12th.
    assert_eq!(at(UsageKey::Day, -60), pairs(&[("2026-11-12", 2)]));
    // 15 hours east the first one is on the 13th too.
    assert_eq!(at(UsageKey::Day, 15 * 60), pairs(&[("2026-11-13", 2)]));
    assert_eq!(at(UsageKey::DayHour, 0), pairs(&[("2026-11-12 09", 1), ("2026-11-13 00", 1)]));
    assert_eq!(at(UsageKey::DayHour, 330), pairs(&[("2026-11-12 15", 1), ("2026-11-13 06", 1)]));
    assert_eq!(at(UsageKey::Hour, 0), pairs(&[("00", 1), ("09", 1)]));
    assert_eq!(at(UsageKey::Hour, -9 * 60 - 30), pairs(&[("00", 1), ("15", 1)]));
    // Thursday is 4, Friday is 5; Monday is 1 and Sunday is 7.
    assert_eq!(at(UsageKey::Weekday, 0), pairs(&[("4", 1), ("5", 1)]));
    assert_eq!(at(UsageKey::Weekday, -60), pairs(&[("4", 2)]));
    let week = with_turns(vec![
        turn("chat-1", "sunday", "fable", T + 3 * DAY),
        turn("chat-1", "monday", "fable", T + 4 * DAY),
    ]);
    assert_eq!(keys_and_turns(&week, &query(&[UsageKey::Weekday])), pairs(&[("1", 1), ("7", 1)]));
}

#[test]
fn e47_each_key_of_a_turn_has_its_value_and_the_rows_are_in_the_order_of_the_keys() {
    let mut other = turn("chat-2", "turn-9", "haiku", T + MINUTE);
    other.organization_id = "org-2".into();
    other.workspace_id = "ws-2".into();
    other.agent = "codex".into();
    other.account = "b".into();
    let store = with_turns(vec![
        turn("chat-1", "turn-1", "fable", T),
        turn("chat-1", "turn-2", "fable", T + 2 * MINUTE),
        other,
    ]);
    let by = |key: UsageKey| keys_and_turns(&store, &query(&[key]));
    assert_eq!(by(UsageKey::Agent), pairs(&[("claude", 2), ("codex", 1)]));
    assert_eq!(by(UsageKey::Account), pairs(&[("a", 2), ("b", 1)]));
    assert_eq!(by(UsageKey::Model), pairs(&[("fable", 2), ("haiku", 1)]));
    assert_eq!(by(UsageKey::Organization), pairs(&[("org-1", 2), ("org-2", 1)]));
    assert_eq!(by(UsageKey::Workspace), pairs(&[("ws-1", 2), ("ws-2", 1)]));
    assert_eq!(by(UsageKey::Chat), pairs(&[("chat-1", 2), ("chat-2", 1)]));
    assert_eq!(
        by(UsageKey::Turn),
        pairs(&[("chat-1/turn-1", 1), ("chat-1/turn-2", 1), ("chat-2/turn-9", 1)])
    );
    // Two keys: the values in the order of `group_by`, the rows sorted by them.
    assert_eq!(
        keys_and_turns(&store, &query(&[UsageKey::Model, UsageKey::Chat])),
        pairs(&[("fable|chat-1", 2), ("haiku|chat-2", 1)])
    );
    assert_eq!(
        keys_and_turns(&store, &query(&[UsageKey::Chat, UsageKey::Day, UsageKey::Account])),
        pairs(&[("chat-1|2026-11-12|a", 2), ("chat-2|2026-11-12|b", 1)])
    );
    // The order is of bytes: an upper case letter is before a lower case one.
    let mut upper = turn("chat-3", "turn-1", "Zeta", T);
    upper.account = "a".into();
    let store = with_turns(vec![turn("chat-1", "turn-1", "alpha", T), upper]);
    assert_eq!(by_model(&store), ["Zeta", "alpha"]);
}

fn by_model(store: &Store) -> Vec<String> {
    rows(store, &query(&[UsageKey::Model]))
        .iter()
        .map(|row| row.keys.join("|"))
        .collect()
}

#[test]
fn e47_a_row_of_one_turn_says_when_it_ended_and_which_turn_it_is() {
    let mut second_model = turn("chat-1", "turn-1", "haiku", T);
    second_model.duration_ms = Some(3_000);
    let store = with_turns(vec![
        turn("chat-1", "turn-1", "fable", T),
        second_model,
        turn("chat-2", "turn-5", "fable", T + MINUTE),
    ]);
    let by_turn = rows(&store, &query(&[UsageKey::Turn]));
    let seen: Vec<(&str, u64, &str, &str, u64, u64)> = by_turn
        .iter()
        .map(|row| {
            (
                row.keys[0].as_str(),
                row.ts_ms,
                row.chat_id.as_str(),
                row.turn_id.as_str(),
                row.turns,
                row.duration_ms,
            )
        })
        .collect();
    assert_eq!(
        seen,
        [
            ("chat-1/turn-1", T, "chat-1", "turn-1", 1, 3_000),
            ("chat-2/turn-5", T + MINUTE, "chat-2", "turn-5", 1, 1_000),
        ]
    );
    // With the model too: one row for each model of the turn, each with the turn.
    let by_both = rows(&store, &query(&[UsageKey::Turn, UsageKey::Model]));
    assert_eq!(by_both.len(), 3);
    assert!(
        by_both
            .iter()
            .all(|row| row.ts_ms >= T && !row.chat_id.is_empty() && !row.turn_id.is_empty())
    );
    // Without the key `TURN` the three fields are not set.
    let by_chat = rows(&store, &query(&[UsageKey::Chat]));
    assert!(
        by_chat
            .iter()
            .all(|row| row.ts_ms == 0 && row.chat_id.is_empty() && row.turn_id.is_empty())
    );
}

#[test]
fn e47_the_range_takes_from_and_leaves_out_to() {
    let store = with_turns(vec![
        turn("chat-1", "before", "fable", T - 1),
        turn("chat-1", "first", "fable", T),
        turn("chat-1", "last", "fable", T + HOUR - 1),
        turn("chat-1", "after", "fable", T + HOUR),
    ]);
    let range = |from_ms: u64, to_ms: u64| {
        let mut ask = query(&[UsageKey::Turn]);
        (ask.from_ms, ask.to_ms) = (from_ms, to_ms);
        let found: Vec<String> = rows(&store, &ask).iter().map(|row| row.turn_id.clone()).collect();
        found
    };
    assert_eq!(range(T, T + HOUR), ["first", "last"]);
    assert_eq!(range(0, T), ["before"]);
    assert_eq!(range(T + HOUR, u64::MAX), ["after"]);
    assert_eq!(range(0, u64::MAX).len(), 4);
    // An empty range, and one that is the wrong way round: no row, no error.
    assert_eq!(range(T, T), [""; 0]);
    assert_eq!(range(T + HOUR, T), [""; 0]);
    assert_eq!(range(u64::MAX, u64::MAX), [""; 0]);
}

#[test]
fn e47_filters_are_joined_with_and_and_their_values_with_or() {
    let mut on_b = turn("chat-2", "turn-1", "haiku", T + DAY);
    on_b.account = "b".into();
    let mut third = turn("chat-3", "turn-1", "opus", T + 2 * DAY);
    third.workspace_id = "ws-2".into();
    let store = with_turns(vec![turn("chat-1", "turn-1", "fable", T), on_b, third]);
    let filtered = |filter: Vec<pb::UsageFilter>| {
        let mut ask = query(&[UsageKey::Chat]);
        ask.filter = filter;
        let found: Vec<String> = rows(&store, &ask).iter().map(|row| row.keys[0].clone()).collect();
        found
    };
    assert_eq!(filtered(vec![only(UsageKey::Model, &["fable"])]), ["chat-1"]);
    assert_eq!(
        filtered(vec![only(UsageKey::Model, &["fable", "opus", "none"])]),
        ["chat-1", "chat-3"]
    );
    assert_eq!(
        filtered(vec![
            only(UsageKey::Model, &["fable", "opus"]),
            only(UsageKey::Workspace, &["ws-2"])
        ]),
        ["chat-3"]
    );
    assert_eq!(
        filtered(vec![only(UsageKey::Model, &["fable"]), only(UsageKey::Account, &["b"])]),
        [""; 0]
    );
    // A time key filters by its value in the zone of the query.
    assert_eq!(filtered(vec![only(UsageKey::Day, &["2026-11-13"])]), ["chat-2"]);
    assert_eq!(filtered(vec![only(UsageKey::Weekday, &["4", "6"])]), ["chat-1", "chat-3"]);
    assert_eq!(filtered(vec![only(UsageKey::Turn, &["chat-2/turn-1"])]), ["chat-2"]);
    // A filter with no value lets nothing pass. A value is taken as it is.
    assert_eq!(filtered(vec![only(UsageKey::Model, &[])]), [""; 0]);
    assert_eq!(filtered(vec![only(UsageKey::Model, &["fab%"])]), [""; 0]);
    assert_eq!(filtered(vec![only(UsageKey::Model, &["fable' OR '1'='1"])]), [""; 0]);
}

#[test]
fn e47_a_turn_is_shared_when_a_turn_of_another_chat_on_the_same_account_overlaps_it() {
    let span = |chat: &str, id: &str, end: u64, duration: Option<u64>| {
        let mut row = turn(chat, id, "fable", end);
        row.duration_ms = duration;
        row
    };
    let mut on_b = span("chat-b", "other-account", T + 500, Some(10_000));
    on_b.account = "b".into();
    let mut codex = span("chat-x", "other-agent", T + 500, Some(10_000));
    codex.agent = "codex".into();
    let store = with_turns(vec![
        // chat-1 works from T to T+1000, chat-2 from T+500 to T+1500.
        span("chat-1", "overlaps", T + 1_000, Some(1_000)),
        span("chat-2", "overlaps", T + 1_500, Some(1_000)),
        // A turn of chat-1 itself at the same time shares nothing with chat-1.
        span("chat-1", "own", T + 900, Some(100)),
        // Another account, and another agent with the same account name.
        on_b,
        codex,
        // Far away: alone.
        span("chat-3", "alone", T + HOUR, Some(1_000)),
        // The end of one is the start of the next: one moment in common.
        span("chat-4", "touches-a", T + 2 * HOUR, Some(1_000)),
        span("chat-5", "touches-b", T + 2 * HOUR + 1_000, Some(1_000)),
        // One millisecond apart: not shared.
        span("chat-6", "apart-a", T + 3 * HOUR, Some(1_000)),
        span("chat-7", "apart-b", T + 3 * HOUR + 1_001, Some(1_000)),
        // No duration: one moment, inside a long turn of another chat.
        span("chat-8", "moment", T + 4 * HOUR, None),
        span("chat-9", "long", T + 4 * HOUR + 60_000, Some(120_000)),
        // Two turns of one chat at the same time, and no other chat: not shared.
        span("chat-10", "same-chat-a", T + 5 * HOUR, Some(1_000)),
        span("chat-10", "same-chat-b", T + 5 * HOUR + 500, Some(1_000)),
    ]);
    let shared: Vec<(String, u64)> = rows(&store, &query(&[UsageKey::Turn]))
        .iter()
        .map(|row| (row.keys[0].clone(), row.shared_turns))
        .collect();
    assert_eq!(
        shared,
        pairs(&[
            ("chat-1/overlaps", 1),
            ("chat-1/own", 1),
            ("chat-10/same-chat-a", 0),
            ("chat-10/same-chat-b", 0),
            ("chat-2/overlaps", 1),
            ("chat-3/alone", 0),
            ("chat-4/touches-a", 1),
            ("chat-5/touches-b", 1),
            ("chat-6/apart-a", 0),
            ("chat-7/apart-b", 0),
            ("chat-8/moment", 1),
            ("chat-9/long", 1),
            ("chat-b/other-account", 0),
            ("chat-x/other-agent", 0),
        ]),
        "chat-1/own overlaps the turn of chat-2, not its own chat"
    );
    // A group counts its shared turns.
    let total = &rows(&store, &query(&[]))[0];
    assert_eq!((total.turns, total.shared_turns), (14, 7));
    // The other turn counts also when the range and the filters leave it out.
    let mut narrow = query(&[UsageKey::Chat]);
    (narrow.from_ms, narrow.to_ms) = (T, T + 1_001);
    narrow.filter = vec![only(UsageKey::Chat, &["chat-1"])];
    let found = rows(&store, &narrow);
    assert_eq!(found.len(), 1);
    assert_eq!((found[0].turns, found[0].shared_turns), (2, 2));
}

// ------------------------------------------------------ usage_query: tools

/// A store with one project, one workspace and the chat `chat-1` in it.
fn store_with_chat(workspace_id: &str) -> Store {
    let store = store();
    let organization_id = store.first_organization_id().expect("the first organization");
    store
        .insert_project(&ProjectRow {
            project_id: "project-1".into(),
            name: "app".into(),
            organization_id,
            kind: pb::ProjectKind::Git,
            origin_url: String::new(),
            main_path: "/tmp/app".into(),
            settings: pb::ProjectSettings {
                base_branch: "main".into(),
                ..Default::default()
            },
            branch_prefix: String::new(),
            created_ms: 1,
            chief: false,
        })
        .expect("a project");
    store
        .insert_workspace(&pb::Workspace {
            workspace_id: workspace_id.into(),
            project_id: "project-1".into(),
            name: "caracas".into(),
            state: pb::WorkspaceState::Ready as i32,
            created_ms: 2,
            ..Default::default()
        })
        .expect("a workspace");
    store
        .insert_chat(&ChatRow {
            chat_id: "chat-1".into(),
            workspace_id: workspace_id.into(),
            agent: "claude".into(),
            account: "a".into(),
            title: String::new(),
            model: String::new(),
            effort: String::new(),
            native_session_id: String::new(),
            last_seq: 0,
            cuts: 0,
            created_ms: 3,
            active_ms: 3,
        })
        .expect("a chat");
    store
}

#[test]
fn e47_a_query_with_tool_or_source_reads_the_tool_calls() {
    let mut failed = tool("chat-1", "item-2", "Bash", T + MINUTE);
    failed.status = "failed".into();
    failed.duration_ms = None;
    failed.output_bytes = 300;
    let mut declined = tool("chat-1", "item-3", "Bash", T + 2 * MINUTE);
    declined.status = "declined".into();
    let mut mcp = tool("chat-gone", "item-4", "search", T + DAY);
    mcp.source = "mcp:bastion".into();
    let store = store_with_chat("ws-1");
    store
        .insert_usage(&UsageRows {
            // A turn at the same time: a query of tools does not read it.
            turns: vec![turn("chat-1", "turn-1", "fable", T)],
            tools: vec![tool("chat-1", "item-1", "Write", T), failed, declined, mcp],
            limits: Vec::new(),
        })
        .expect("insert");

    assert_eq!(
        rows(&store, &query(&[UsageKey::Tool])),
        [
            pb::UsageRow {
                keys: vec!["Bash".into()],
                calls: 2,
                // `declined` is no failure.
                failures: 1,
                duration_ms: 100,
                output_bytes: 320,
                ..Default::default()
            },
            pb::UsageRow {
                keys: vec!["Write".into()],
                calls: 1,
                duration_ms: 100,
                output_bytes: 20,
                ..Default::default()
            },
            pb::UsageRow {
                keys: vec!["search".into()],
                calls: 1,
                duration_ms: 100,
                output_bytes: 20,
                ..Default::default()
            },
        ],
        "no turns and no sums of tokens in a row of tools"
    );
    let calls =
        |ask: &pb::UsageQuery| -> Vec<(String, u64)> { rows(&store, ask).iter().map(|row| (row.keys.join("|"), row.calls)).collect() };
    assert_eq!(calls(&query(&[UsageKey::Source])), pairs(&[("builtin", 3), ("mcp:bastion", 1)]));
    assert_eq!(
        calls(&query(&[UsageKey::Source, UsageKey::Day])),
        pairs(&[("builtin|2026-11-12", 3), ("mcp:bastion|2026-11-13", 1)])
    );
    // The workspace comes from the row of the chat. A chat that is gone: unknown.
    assert_eq!(UNKNOWN_WORKSPACE, "unknown");
    assert_eq!(
        calls(&query(&[UsageKey::Tool, UsageKey::Workspace, UsageKey::Chat])),
        pairs(&[("Bash|ws-1|chat-1", 2), ("Write|ws-1|chat-1", 1), ("search|unknown|chat-gone", 1)])
    );
    // A filter on TOOL makes a query of tools, whatever the groups are.
    let mut by_day = query(&[UsageKey::Day]);
    by_day.filter = vec![only(UsageKey::Tool, &["Bash", "search"])];
    assert_eq!(calls(&by_day), pairs(&[("2026-11-12", 2), ("2026-11-13", 1)]));
    let mut in_workspace = query(&[UsageKey::Hour]);
    in_workspace.filter = vec![
        only(UsageKey::Source, &["builtin"]),
        only(UsageKey::Workspace, &["unknown", "ws-1"]),
    ];
    assert_eq!(calls(&in_workspace), pairs(&[("09", 3)]));
    // And with no TOOL and no SOURCE the same keys read the turns.
    let turns = rows(&store, &query(&[UsageKey::Day]));
    assert_eq!((turns.len(), turns[0].turns, turns[0].calls), (1, 1, 0));
}

#[test]
fn e47_what_the_contract_does_not_allow_is_invalid() {
    let store = with_turns(vec![turn("chat-1", "turn-1", "fable", T)]);
    let invalid = |ask: pb::UsageQuery| {
        assert!(
            matches!(store.usage_query(&ask), Err(StoreError::Invalid(_))),
            "{ask:?} was not refused"
        );
    };
    // A query of tools with a key that only a turn has.
    for key in [
        UsageKey::Agent,
        UsageKey::Account,
        UsageKey::Model,
        UsageKey::Organization,
        UsageKey::Turn,
    ] {
        invalid(query(&[UsageKey::Tool, key]));
        invalid(query(&[key, UsageKey::Source]));
        let mut filtered = query(&[UsageKey::Tool]);
        filtered.filter = vec![only(key, &["x"])];
        invalid(filtered);
        let mut grouped = query(&[key]);
        grouped.filter = vec![only(UsageKey::Source, &["builtin"])];
        invalid(grouped);
    }
    // A key that is none.
    invalid(query(&[UsageKey::Unspecified]));
    let mut unknown = query(&[UsageKey::Day]);
    unknown.group_by.push(99);
    invalid(unknown);
    let mut filtered = query(&[UsageKey::Day]);
    filtered.filter = vec![only(UsageKey::Unspecified, &["x"])];
    invalid(filtered);
    let mut filtered = query(&[UsageKey::Day]);
    filtered.filter = vec![pb::UsageFilter {
        key: -1,
        values: vec!["x".into()],
    }];
    invalid(filtered);
    // The error is an INVALID_ARGUMENT for the client.
    let error: bastion_core::EngineError = store.usage_query(&query(&[UsageKey::Unspecified])).expect_err("refused").into();
    assert_eq!(error.code, pb::ErrorCode::InvalidArgument);
    // The keys that both families have are fine in both.
    for key in [
        UsageKey::Day,
        UsageKey::DayHour,
        UsageKey::Hour,
        UsageKey::Weekday,
        UsageKey::Workspace,
        UsageKey::Chat,
    ] {
        assert!(store.usage_query(&query(&[key])).is_ok(), "{key:?}");
        assert!(store.usage_query(&query(&[key, UsageKey::Tool])).is_ok(), "{key:?}");
    }
}

// ------------------------------------------------- usage_query: the cut

#[test]
fn e47_a_report_has_at_most_usage_rows_max_rows() {
    let count = USAGE_ROWS_MAX + 10;
    let turns = (0..count).map(|i| turn(&format!("c{i:05}"), "t", "fable", T + i as u64)).collect();
    let store = with_turns(turns);
    let report = store.usage_query(&query(&[UsageKey::Chat])).expect("a report");
    assert!(report.cut);
    assert_eq!(report.rows.len(), USAGE_ROWS_MAX);
    assert_eq!(report.rows[0].keys, ["c00000"]);
    assert_eq!(report.rows[USAGE_ROWS_MAX - 1].keys, [format!("c{:05}", USAGE_ROWS_MAX - 1)]);
    // Fewer groups: the whole report.
    let report = store.usage_query(&query(&[UsageKey::Model])).expect("a report");
    assert!(!report.cut);
    assert_eq!(report.rows[0].turns, count as u64);
}

#[test]
fn e47_a_report_stays_inside_the_byte_budget() {
    // Long IDs: the bytes end the report before the count of rows does.
    let count = USAGE_ROWS_MAX - 500;
    let chat = "c".repeat(60);
    let turns = (0..count)
        .map(|i| turn(&chat, &format!("{i:0>60}"), "fable", T + i as u64))
        .collect();
    let store = with_turns(turns);
    let report = store.usage_query(&query(&[UsageKey::Turn])).expect("a report");
    let bytes: usize = report.rows.iter().map(Message::encoded_len).sum();
    assert!(report.cut);
    assert!(report.rows.len() < count);
    assert!(bytes <= USAGE_REPORT_BYTES, "{bytes}");
    assert!(
        bytes + report.rows[0].encoded_len() > USAGE_REPORT_BYTES,
        "the report is as full as the budget allows"
    );
    assert_eq!(report.rows[0].turn_id, format!("{:0>60}", 0));
}

// --------------------------------------------------------- limit_history

fn history(account: &str, bucket_ms: u64) -> pb::LimitHistory {
    pb::LimitHistory {
        from_ms: 0,
        to_ms: u64::MAX,
        account: account.into(),
        bucket_ms,
    }
}

/// `ts_ms`, account, window and source of each sample.
fn seen(samples: &[pb::LimitSample]) -> Vec<(u64, &str, &str, &str)> {
    samples
        .iter()
        .map(|s| (s.ts_ms, s.account.as_str(), s.window.as_str(), s.source.as_str()))
        .collect()
}

#[test]
fn e47_the_limit_history_is_oldest_first_with_the_standard_window() {
    let mut probe = sample(T, "a", "Current week (Fable)", 15.0);
    probe.source = "probe".into();
    probe.trigger = "turn_start".into();
    probe.chat_id = Some("chat-1".into());
    probe.turn_id = Some("turn-1".into());
    let mut unknown = sample(T + MINUTE, "b", "five_hour", 0.0);
    unknown.used_percent = None;
    unknown.resets_at_ms = None;
    unknown.status = "rejected".into();
    let store = with_samples(vec![
        sample(T + MINUTE, "a", "seven_day", 61.5),
        unknown,
        sample(T, "b", "five_hour", 9.0),
        probe,
        sample(T, "a", "five_hour", 3.0),
    ]);
    let all = store.limit_history(&history("", 0)).expect("the samples");
    assert!(!all.cut);
    assert_eq!(
        all.samples,
        [
            pb::LimitSample {
                ts_ms: T,
                account: "a".into(),
                agent: "claude".into(),
                window: "Current week (Fable)".into(),
                used_percent: Some(15.0),
                resets_at_ms: T + HOUR,
                status: "allowed".into(),
                source: "probe".into(),
                trigger: "turn_start".into(),
                standard_window: "weekly_fable".into(),
                chat_id: "chat-1".into(),
                turn_id: "turn-1".into(),
            },
            pb::LimitSample {
                ts_ms: T,
                account: "a".into(),
                agent: "claude".into(),
                window: "five_hour".into(),
                used_percent: Some(3.0),
                resets_at_ms: T + HOUR,
                status: "allowed".into(),
                source: "event".into(),
                trigger: "event".into(),
                standard_window: "session".into(),
                chat_id: String::new(),
                turn_id: String::new(),
            },
            pb::LimitSample {
                ts_ms: T,
                account: "b".into(),
                agent: "claude".into(),
                window: "five_hour".into(),
                used_percent: Some(9.0),
                resets_at_ms: T + HOUR,
                status: "allowed".into(),
                source: "event".into(),
                trigger: "event".into(),
                standard_window: "session".into(),
                chat_id: String::new(),
                turn_id: String::new(),
            },
            pb::LimitSample {
                ts_ms: T + MINUTE,
                account: "a".into(),
                agent: "claude".into(),
                window: "seven_day".into(),
                used_percent: Some(61.5),
                resets_at_ms: T + MINUTE + HOUR,
                status: "allowed".into(),
                source: "event".into(),
                trigger: "event".into(),
                standard_window: "weekly_all".into(),
                chat_id: String::new(),
                turn_id: String::new(),
            },
            // Nothing known: no percent, and 0 for the reset.
            pb::LimitSample {
                ts_ms: T + MINUTE,
                account: "b".into(),
                agent: "claude".into(),
                window: "five_hour".into(),
                used_percent: None,
                resets_at_ms: 0,
                status: "rejected".into(),
                source: "event".into(),
                trigger: "event".into(),
                standard_window: "session".into(),
                chat_id: String::new(),
                turn_id: String::new(),
            },
        ],
        "by time, then account, agent, window and source, as bytes"
    );
    // One account, and a range that takes `from` and leaves out `to`.
    let of_b = store.limit_history(&history("b", 0)).expect("the samples");
    assert_eq!(
        seen(&of_b.samples),
        [(T, "b", "five_hour", "event"), (T + MINUTE, "b", "five_hour", "event")]
    );
    assert!(store.limit_history(&history("B", 0)).expect("the samples").samples.is_empty());
    let mut first_minute = history("", 0);
    (first_minute.from_ms, first_minute.to_ms) = (T, T + MINUTE);
    assert_eq!(store.limit_history(&first_minute).expect("the samples").samples.len(), 3);
    (first_minute.from_ms, first_minute.to_ms) = (T + 1, T + MINUTE + 1);
    assert_eq!(store.limit_history(&first_minute).expect("the samples").samples.len(), 2);
    (first_minute.from_ms, first_minute.to_ms) = (T + MINUTE, T);
    assert_eq!(
        store.limit_history(&first_minute).expect("the samples"),
        pb::LimitSamples::default()
    );
}

#[test]
fn e47_a_bucket_keeps_the_newest_sample_of_each_window_of_each_account() {
    let mut probe = sample(T + 40 * MINUTE, "a", "five_hour", 50.0);
    probe.source = "probe".into();
    let mut codex = sample(T + 5 * MINUTE, "a", "five_hour", 1.0);
    codex.agent = "codex".into();
    let store = with_samples(vec![
        // The hour that starts at 09:00 UTC: three samples of one window of account a.
        sample(T, "a", "five_hour", 10.0),
        sample(T + 10 * MINUTE, "a", "five_hour", 20.0),
        sample(T + 29 * MINUTE, "a", "five_hour", 30.0),
        // Another window, another account and another agent in the same hour.
        sample(T + MINUTE, "a", "seven_day", 5.0),
        sample(T + 2 * MINUTE, "b", "five_hour", 7.0),
        codex,
        // The next hour: two sources at the same moment.
        sample(T + 40 * MINUTE, "a", "five_hour", 40.0),
        probe,
    ]);
    let hourly = store.limit_history(&history("", HOUR)).expect("the samples");
    assert_eq!(
        seen(&hourly.samples),
        [
            (T + MINUTE, "a", "seven_day", "event"),
            (T + 2 * MINUTE, "b", "five_hour", "event"),
            (T + 5 * MINUTE, "a", "five_hour", "event"),
            (T + 29 * MINUTE, "a", "five_hour", "event"),
            // Of two sources at one moment: the last one in byte order.
            (T + 40 * MINUTE, "a", "five_hour", "probe"),
        ]
    );
    assert_eq!(hourly.samples[2].agent, "codex");
    assert_eq!(hourly.samples[4].used_percent, Some(50.0));
    // A bucket of a day holds both hours. No bucket: every sample.
    let daily = store.limit_history(&history("a", DAY)).expect("the samples");
    assert_eq!(
        seen(&daily.samples),
        [
            (T + MINUTE, "a", "seven_day", "event"),
            (T + 5 * MINUTE, "a", "five_hour", "event"),
            (T + 40 * MINUTE, "a", "five_hour", "probe"),
        ]
    );
    assert_eq!(store.limit_history(&history("", 0)).expect("the samples").samples.len(), 8);
}

#[test]
fn e47_the_limit_history_is_never_cut_inside_one_moment() {
    // 1,000 moments, each with 12 windows.
    let mut limits = Vec::new();
    for moment in 0..1_000u64 {
        for window in 0..12 {
            limits.push(sample(T + moment * MINUTE, "a", &format!("window_{window:02}"), 1.0));
        }
    }
    let total = limits.len();
    let store = with_samples(limits);

    let mut ask = history("", 0);
    let mut all = Vec::new();
    let mut pages = 0;
    loop {
        let page = store.limit_history(&ask).expect("the samples");
        let bytes: usize = page.samples.iter().map(Message::encoded_len).sum();
        assert!(bytes <= LIMIT_REPORT_BYTES, "{bytes}");
        assert_eq!(page.samples.len() % 12, 0, "a moment is whole or not there");
        pages += 1;
        let last = page.samples.last().expect("a sample").ts_ms;
        all.extend(page.samples);
        if !page.cut {
            break;
        }
        // The next moment would not fit.
        let one_moment = 12 * all[0].encoded_len();
        assert!(bytes + one_moment > LIMIT_REPORT_BYTES, "the page is as full as the budget allows");
        ask.from_ms = last + 1;
    }
    assert!(pages > 1, "the samples fit in one page: the test needs more of them");
    assert_eq!(all.len(), total, "the pages together are every sample, each one time");
    assert!(all.windows(2).all(|pair| pair[0].ts_ms <= pair[1].ts_ms));
}
