//! Acceptance tests of card E35: the three usage tables. CONTRACTS-3.md
//! section 9, rules 3 and 4, and ARCHITECTURE.md section 21.

use pitwall_store::{LimitSampleRow, Store, StoreError, ToolCallRow, UsageRows, UsageTurnRow};

fn store() -> Store {
    Store::open_in_memory(1_000).expect("open")
}

fn turn(chat_id: &str, turn_id: &str, model: &str, ts_ms: u64) -> UsageTurnRow {
    UsageTurnRow {
        chat_id: chat_id.into(),
        turn_id: turn_id.into(),
        model: model.into(),
        ts_ms,
        organization_id: "00000000-0000-4000-8000-000000000001".into(),
        workspace_id: "workspace-1".into(),
        agent: "claude".into(),
        agent_version: "2.1.322".into(),
        account: "a".into(),
        subagent_of: None,
        input_new: Some(1_176),
        cache_read: Some(15_594),
        cache_write: Some(4_623),
        output: Some(18),
        reasoning: None,
        cost_reported_usd: Some(0.0012071400000000002),
        duration_ms: Some(3_288),
        status: "completed".into(),
        segment: 1,
        offset: 40_960,
    }
}

fn tool(chat_id: &str, item_id: &str, ts_ms: u64) -> ToolCallRow {
    ToolCallRow {
        chat_id: chat_id.into(),
        turn_id: "turn-1".into(),
        item_id: item_id.into(),
        ts_ms,
        tool: "Write".into(),
        source: "builtin".into(),
        duration_ms: Some(33),
        status: "completed".into(),
        approval: Some("allow_once".into()),
        input_bytes: 72,
        output_bytes: 130,
    }
}

fn sample(chat_id: Option<&str>, window: &str, ts_ms: u64) -> LimitSampleRow {
    LimitSampleRow {
        ts_ms,
        account: "a".into(),
        agent: "claude".into(),
        window: window.into(),
        used_percent: Some(53.0),
        resets_at_ms: Some(1_794_780_000_000),
        status: "allowed".into(),
        source: "event".into(),
        trigger: "event".into(),
        chat_id: chat_id.map(str::to_string),
        turn_id: chat_id.map(|_| "turn-1".to_string()),
    }
}

/// Rows of the chat: two models of one turn, two tool calls, two windows.
fn rows_of(chat_id: &str) -> UsageRows {
    UsageRows {
        turns: vec![
            turn(chat_id, "turn-1", "claude-haiku-5-5", 5_000),
            turn(chat_id, "turn-1", "claude-sonnet-5-5", 5_000),
        ],
        tools: vec![tool(chat_id, "toolu_1", 4_000), tool(chat_id, "toolu_2", 4_500)],
        limits: vec![sample(Some(chat_id), "seven_day", 3_000), sample(Some(chat_id), "five_hour", 3_000)],
    }
}

fn read(store: &Store, chat_id: &str) -> UsageRows {
    UsageRows {
        turns: store.usage_turns_of(chat_id).expect("turns"),
        tools: store.tool_calls_of(chat_id).expect("tools"),
        limits: store.limit_samples_of(chat_id).expect("limits"),
    }
}

fn counts(store: &Store, chat_id: &str) -> (usize, usize, usize) {
    let rows = read(store, chat_id);
    (rows.turns.len(), rows.tools.len(), rows.limits.len())
}

#[test]
fn e35_every_column_round_trips_and_null_is_not_0() {
    let store = store();
    let full = UsageTurnRow {
        subagent_of: Some("toolu_parent".into()),
        reasoning: Some(7),
        ..turn("chat-1", "turn-1", "claude-haiku-5-5", 5_000)
    };
    // Nothing reported, and a reported 0: two different rows.
    let nothing = UsageTurnRow {
        agent_version: String::new(),
        input_new: None,
        cache_read: None,
        cache_write: None,
        output: None,
        reasoning: None,
        cost_reported_usd: None,
        duration_ms: None,
        status: "failed".into(),
        ..turn("chat-1", "turn-2", "claude-haiku-5-5", 6_000)
    };
    let zeros = UsageTurnRow {
        input_new: Some(0),
        cache_read: Some(0),
        cache_write: Some(0),
        output: Some(0),
        reasoning: Some(0),
        cost_reported_usd: Some(0.0),
        duration_ms: Some(0),
        status: "interrupted".into(),
        segment: 3,
        offset: 0,
        ..turn("chat-1", "turn-3", "<an odd \"model\"> é", 7_000)
    };
    let plain_tool = tool("chat-1", "toolu_1", 4_000);
    let bare_tool = ToolCallRow {
        tool: "mcp__github__create_issue".into(),
        source: "mcp:github".into(),
        duration_ms: None,
        status: "cancelled".into(),
        approval: None,
        input_bytes: 0,
        output_bytes: 0,
        ..tool("chat-1", "toolu_2", 4_500)
    };
    let zero_tool = ToolCallRow {
        duration_ms: Some(0),
        status: "declined".into(),
        approval: Some("deny".into()),
        ..tool("chat-1", "toolu_3", 4_600)
    };
    let full_sample = sample(Some("chat-1"), "seven_day", 3_000);
    let bare_sample = LimitSampleRow {
        used_percent: None,
        resets_at_ms: None,
        turn_id: None,
        ..sample(Some("chat-1"), "five_hour", 3_100)
    };
    let zero_sample = LimitSampleRow {
        used_percent: Some(0.0),
        status: "rejected".into(),
        ..sample(Some("chat-1"), "a_new_window", 3_200)
    };
    let rows = UsageRows {
        turns: vec![full, nothing.clone(), zeros.clone()],
        tools: vec![plain_tool, bare_tool.clone(), zero_tool],
        limits: vec![full_sample, bare_sample.clone(), zero_sample],
    };
    store.insert_usage(&rows).expect("insert");
    let back = read(&store, "chat-1");
    assert_eq!(back, rows);
    assert_ne!(back.turns[1].input_new, back.turns[2].input_new);
    assert_eq!(back.turns[1], nothing);
    assert_eq!(back.turns[2], zeros);
    assert_eq!(back.tools[1], bare_tool);
    assert_eq!(back.limits[1], bare_sample);
}

#[test]
fn e35_a_value_that_is_not_set_is_null_in_the_table() {
    let dir = tempfile::tempdir().expect("temp dir");
    let path = dir.path().join("pitwall.db");
    let store = Store::open(&path, 1_000).expect("open");
    let nothing = UsageTurnRow {
        input_new: None,
        cache_read: Some(0),
        cost_reported_usd: None,
        duration_ms: None,
        ..turn("chat-1", "turn-1", "claude-haiku-5-5", 5_000)
    };
    let rows = UsageRows {
        turns: vec![nothing],
        tools: vec![ToolCallRow {
            duration_ms: None,
            approval: None,
            ..tool("chat-1", "toolu_1", 4_000)
        }],
        limits: vec![LimitSampleRow {
            used_percent: None,
            resets_at_ms: None,
            ..sample(None, "seven_day", 3_000)
        }],
    };
    store.insert_usage(&rows).expect("insert");
    drop(store);

    // The file, read with no code of the card.
    let conn = rusqlite::Connection::open(&path).expect("raw");
    let nulls = |sql: &str| -> i64 { conn.query_row(sql, [], |row| row.get(0)).expect(sql) };
    assert_eq!(
        nulls(
            "SELECT count(*) FROM usage_turn WHERE input_new IS NULL AND cache_read = 0 AND subagent_of IS NULL \
             AND reasoning IS NULL AND cost_reported_usd IS NULL AND duration_ms IS NULL AND output = 18"
        ),
        1
    );
    assert_eq!(
        nulls("SELECT count(*) FROM tool_call WHERE duration_ms IS NULL AND approval IS NULL"),
        1
    );
    assert_eq!(
        nulls(
            "SELECT count(*) FROM limit_sample WHERE used_percent IS NULL AND resets_at_ms IS NULL \
             AND chat_id IS NULL AND turn_id IS NULL AND \"trigger\" = 'event' AND \"window\" = 'seven_day'"
        ),
        1
    );
}

#[test]
fn e35_the_same_rows_a_second_time_change_nothing() {
    let store = store();
    let rows = rows_of("chat-1");
    store.insert_usage(&rows).expect("insert");
    store.insert_usage(&rows).expect("the same rows again are no error");
    assert_eq!(read(&store, "chat-1"), sorted(rows.clone()));

    // A row with a key that is there already is left as it is, and the new rows beside it are written.
    let mut changed = rows_of("chat-1");
    changed.turns[0].input_new = Some(999_999);
    changed.turns[0].status = "failed".into();
    changed.tools[0].status = "failed".into();
    changed.limits[0].used_percent = Some(99.0);
    changed.turns.push(turn("chat-1", "turn-2", "claude-haiku-5-5", 6_000));
    changed.tools.push(tool("chat-1", "toolu_3", 6_000));
    changed.limits.push(sample(Some("chat-1"), "seven_day", 6_000));
    store.insert_usage(&changed).expect("insert");
    let back = read(&store, "chat-1");
    assert_eq!((back.turns.len(), back.tools.len(), back.limits.len()), (3, 3, 3));
    let old = sorted(rows);
    assert_eq!(back.turns[..2], old.turns[..]);
    assert_eq!(back.tools[..2], old.tools[..]);
    assert_eq!(back.limits[..2], old.limits[..]);
}

/// The rows in the order that the list functions give.
fn sorted(mut rows: UsageRows) -> UsageRows {
    rows.turns
        .sort_by(|a, b| (a.ts_ms, &a.turn_id, &a.model).cmp(&(b.ts_ms, &b.turn_id, &b.model)));
    rows.tools.sort_by(|a, b| (a.ts_ms, &a.item_id).cmp(&(b.ts_ms, &b.item_id)));
    rows.limits
        .sort_by(|a, b| (a.ts_ms, &a.window, &a.source).cmp(&(b.ts_ms, &b.window, &b.source)));
    rows
}

#[test]
fn e35_the_lists_are_in_the_order_of_time() {
    let store = store();
    let rows = UsageRows {
        turns: vec![
            turn("chat-1", "turn-b", "sonnet", 9_000),
            turn("chat-1", "turn-b", "haiku", 9_000),
            turn("chat-1", "turn-a", "haiku", 9_000),
            turn("chat-1", "turn-z", "haiku", 1_000),
        ],
        tools: vec![
            tool("chat-1", "toolu_b", 500),
            tool("chat-1", "toolu_a", 500),
            tool("chat-1", "toolu_z", 100),
        ],
        limits: vec![
            sample(Some("chat-1"), "seven_day", 700),
            sample(Some("chat-1"), "five_hour", 700),
            LimitSampleRow {
                source: "a_probe".into(),
                ..sample(Some("chat-1"), "seven_day", 700)
            },
            sample(Some("chat-1"), "seven_day", 50),
        ],
    };
    store.insert_usage(&rows).expect("insert");
    let back = read(&store, "chat-1");
    let turns: Vec<(u64, &str, &str)> = back
        .turns
        .iter()
        .map(|row| (row.ts_ms, row.turn_id.as_str(), row.model.as_str()))
        .collect();
    assert_eq!(
        turns,
        [
            (1_000, "turn-z", "haiku"),
            (9_000, "turn-a", "haiku"),
            (9_000, "turn-b", "haiku"),
            (9_000, "turn-b", "sonnet")
        ]
    );
    let tools: Vec<&str> = back.tools.iter().map(|row| row.item_id.as_str()).collect();
    assert_eq!(tools, ["toolu_z", "toolu_a", "toolu_b"]);
    let limits: Vec<(u64, &str, &str)> = back
        .limits
        .iter()
        .map(|row| (row.ts_ms, row.window.as_str(), row.source.as_str()))
        .collect();
    assert_eq!(
        limits,
        [
            (50, "seven_day", "event"),
            (700, "five_hour", "event"),
            (700, "seven_day", "a_probe"),
            (700, "seven_day", "event")
        ]
    );
    assert_eq!(back, sorted(rows));
}

#[test]
fn e35_the_delete_of_one_chat_leaves_the_other_and_the_samples_of_no_chat() {
    let store = store();
    store.insert_usage(&rows_of("chat-1")).expect("insert");
    // The samples of the second chat are of another account: a sample has no chat in its key.
    let mut second = rows_of("chat-2");
    for row in &mut second.limits {
        row.account = "b".into();
    }
    store.insert_usage(&second).expect("insert");
    let no_chat = UsageRows {
        limits: vec![LimitSampleRow {
            account: "c".into(),
            ..sample(None, "seven_day", 3_000)
        }],
        ..Default::default()
    };
    store.insert_usage(&no_chat).expect("insert");
    assert_eq!(counts(&store, "chat-1"), (2, 2, 2));
    assert_eq!(counts(&store, "chat-2"), (2, 2, 2));

    store.delete_usage_of_chat("chat-1").expect("delete");
    assert_eq!(counts(&store, "chat-1"), (0, 0, 0));
    assert_eq!(read(&store, "chat-2"), sorted(second));
    store.delete_usage_of_chat("chat-1").expect("a chat with no row is no error");
    store
        .delete_usage_of_chat("no-such-chat")
        .expect("a chat that never was is no error");
    assert_eq!(counts(&store, "chat-2"), (2, 2, 2));

    // The rows can be written again: that is the rebuild.
    store.insert_usage(&rows_of("chat-1")).expect("insert again");
    assert_eq!(read(&store, "chat-1"), sorted(rows_of("chat-1")));

    // The sample of no chat is still there: the same key again changes nothing, so it is in the table.
    let mut same_key = no_chat.clone();
    same_key.limits[0].chat_id = Some("chat-9".into());
    store.insert_usage(&same_key).expect("insert");
    assert_eq!(counts(&store, "chat-9"), (0, 0, 0), "the row of no chat was kept");
}

#[test]
fn e35_a_number_that_does_not_fit_writes_no_row_at_all() {
    let store = store();
    let mut rows = rows_of("chat-1");
    rows.tools[1].output_bytes = u64::MAX;
    assert!(matches!(store.insert_usage(&rows), Err(StoreError::Corrupt(_))));
    assert_eq!(counts(&store, "chat-1"), (0, 0, 0), "one transaction");

    let mut rows = rows_of("chat-1");
    rows.turns[1].input_new = Some(u64::MAX);
    assert!(matches!(store.insert_usage(&rows), Err(StoreError::Corrupt(_))));
    let mut rows = rows_of("chat-1");
    rows.limits[0].ts_ms = u64::MAX;
    assert!(matches!(store.insert_usage(&rows), Err(StoreError::Corrupt(_))));
    assert_eq!(counts(&store, "chat-1"), (0, 0, 0));

    store.insert_usage(&UsageRows::default()).expect("no rows are no error");
}

#[test]
fn e35_the_tables_have_the_columns_of_the_contract_and_none_for_content() {
    let dir = tempfile::tempdir().expect("temp dir");
    let path = dir.path().join("pitwall.db");
    let store = Store::open(&path, 1_000).expect("open");
    // The card writes and reads these columns: a round trip first.
    store.insert_usage(&rows_of("chat-1")).expect("insert");
    assert_eq!(counts(&store, "chat-1"), (2, 2, 2));
    drop(store);

    let conn = rusqlite::Connection::open(&path).expect("raw");
    let columns = |table: &str| -> Vec<String> {
        let mut stmt = conn
            .prepare("SELECT name FROM pragma_table_info(?1) ORDER BY cid")
            .expect("prepare");
        let names = stmt.query_map([table], |row| row.get(0)).expect("query");
        names.map(|name| name.expect("a name")).collect()
    };
    assert_eq!(
        columns("usage_turn"),
        [
            "chat_id",
            "turn_id",
            "model",
            "ts_ms",
            "organization_id",
            "workspace_id",
            "agent",
            "agent_version",
            "account",
            "subagent_of",
            "input_new",
            "cache_read",
            "cache_write",
            "output",
            "reasoning",
            "cost_reported_usd",
            "duration_ms",
            "status",
            "segment",
            "offset"
        ]
    );
    assert_eq!(
        columns("tool_call"),
        [
            "chat_id",
            "turn_id",
            "item_id",
            "ts_ms",
            "tool",
            "source",
            "duration_ms",
            "status",
            "approval",
            "input_bytes",
            "output_bytes"
        ]
    );
    assert_eq!(
        columns("limit_sample"),
        [
            "ts_ms",
            "account",
            "agent",
            "window",
            "used_percent",
            "resets_at_ms",
            "status",
            "source",
            "trigger",
            "chat_id",
            "turn_id"
        ]
    );
}
