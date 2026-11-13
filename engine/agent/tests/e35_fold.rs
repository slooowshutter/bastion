//! Acceptance tests of card E35: the fold from events to usage rows.
//! CONTRACTS-3.md section 9, rules 3 and 4, and ARCHITECTURE.md section 21.
//!
//! The events are made by hand here, so that this card needs no decoder.

use pitwall_agent::decode::AgentKind;
use pitwall_agent::usage::{FoldContext, fold};
use pitwall_protocol::pb;
use pitwall_protocol::pb::agent_event::Body;
use pitwall_store::{LimitSampleRow, ToolCallRow, UsageTurnRow};

const HAIKU: &str = "claude-haiku-5-5";
const SONNET: &str = "claude-sonnet-5-5";

fn context() -> FoldContext {
    FoldContext {
        chat_id: "chat-1".into(),
        organization_id: "org-1".into(),
        workspace_id: "workspace-1".into(),
        agent: "claude".into(),
        kind: AgentKind::Claude,
        agent_version: String::new(),
        account: "a".into(),
    }
}

/// A stored event: its place in the journal is segment 2, at an offset of 100 times its time.
fn event(ts_ms: u64, turn_id: &str, item_id: &str, body: Body) -> pb::AgentEvent {
    pb::AgentEvent {
        seq: ts_ms,
        ts_ms,
        turn_id: turn_id.into(),
        item_id: item_id.into(),
        raw_ref: Some(pb::RecordRef {
            segment: 2,
            offset: ts_ms * 100,
        }),
        body: Some(body),
    }
}

fn transient(mut event: pb::AgentEvent) -> pb::AgentEvent {
    event.seq = 0;
    event.raw_ref = None;
    event
}

fn session_started(ts_ms: u64, version: &str) -> pb::AgentEvent {
    event(
        ts_ms,
        "",
        "",
        Body::SessionStarted(pb::SessionStarted {
            native_session_id: "66dba76d-7a2d-48fb-84c5-82aeb625231a".into(),
            agent_version: version.into(),
            model: HAIKU.into(),
            ..Default::default()
        }),
    )
}

fn model_usage(model: &str, tokens: [Option<u64>; 4], cost: Option<f64>) -> pb::ModelUsage {
    pb::ModelUsage {
        model: model.into(),
        input_new: tokens[0],
        cache_read: tokens[1],
        cache_write: tokens[2],
        output: tokens[3],
        reasoning: None,
        cost_reported_usd: cost,
        context_window: Some(1_000_000),
    }
}

/// The `usage_updated` of a `result` frame.
fn turn_usage(ts_ms: u64, turn_id: &str, turn: Vec<pb::ModelUsage>) -> pb::AgentEvent {
    event(
        ts_ms,
        turn_id,
        "",
        Body::UsageUpdated(pb::UsageUpdated {
            context_used: None,
            model: String::new(),
            turn,
        }),
    )
}

/// The `usage_updated` of an `assistant` frame: the context size, and no amounts.
fn context_usage(ts_ms: u64, turn_id: &str) -> pb::AgentEvent {
    event(
        ts_ms,
        turn_id,
        "",
        Body::UsageUpdated(pb::UsageUpdated {
            context_used: Some(20_219),
            model: HAIKU.into(),
            turn: vec![],
        }),
    )
}

fn turn_completed(ts_ms: u64, turn_id: &str, status: pb::TurnStatus, duration_ms: Option<u64>) -> pb::AgentEvent {
    event(
        ts_ms,
        turn_id,
        "",
        Body::TurnCompleted(pb::TurnCompleted {
            status: status as i32,
            duration_ms,
            num_turns: Some(1),
            ..Default::default()
        }),
    )
}

fn tool_item(item_id: &str, name: &str, status: pb::ToolStatus, input_json: &str, output: &str) -> pb::Item {
    pb::Item {
        item_id: item_id.into(),
        kind: pb::ItemKind::ToolCall as i32,
        name: name.into(),
        tool_kind: pb::ToolKind::Other as i32,
        title: "a title that is content".into(),
        input_json: input_json.into(),
        status: status as i32,
        output: output.into(),
        ..Default::default()
    }
}

/// The `item_completed` of a tool call: with `RUNNING` its start, else its end.
fn tool(ts_ms: u64, turn_id: &str, item_id: &str, name: &str, status: pb::ToolStatus, input_json: &str, output: &str) -> pb::AgentEvent {
    event(
        ts_ms,
        turn_id,
        item_id,
        Body::ItemCompleted(pb::ItemCompleted {
            item: Some(tool_item(item_id, name, status, input_json, output)),
        }),
    )
}

fn approval_requested(ts_ms: u64, turn_id: &str, item_id: &str, request_id: &str) -> pb::AgentEvent {
    event(
        ts_ms,
        turn_id,
        item_id,
        Body::ApprovalRequested(pb::ApprovalRequested {
            request_id: request_id.into(),
            tool_name: "Write".into(),
            ..Default::default()
        }),
    )
}

fn approval_resolved(ts_ms: u64, turn_id: &str, request_id: &str, outcome: pb::ApprovalOutcome) -> pb::AgentEvent {
    event(
        ts_ms,
        turn_id,
        "",
        Body::ApprovalResolved(pb::ApprovalResolved {
            request_id: request_id.into(),
            outcome: outcome as i32,
            by: pb::ApprovalBy::User as i32,
        }),
    )
}

fn window(id: &str, used_percent: Option<f64>, resets_at_ms: u64, status: &str) -> pb::LimitWindow {
    pb::LimitWindow {
        id: id.into(),
        used_percent,
        resets_at_ms,
        status: status.into(),
    }
}

fn ratelimit(ts_ms: u64, turn_id: &str, windows: Vec<pb::LimitWindow>) -> pb::AgentEvent {
    event(
        ts_ms,
        turn_id,
        "",
        Body::RatelimitUpdated(pb::RateLimitUpdated {
            windows,
            source: "event".into(),
        }),
    )
}

/// A whole call with no approval.
fn call(start_ms: u64, end_ms: u64, item_id: &str, name: &str, status: pb::ToolStatus) -> [pb::AgentEvent; 2] {
    [
        tool(start_ms, "t1", item_id, name, pb::ToolStatus::Running, "{\"a\":1}", ""),
        tool(end_ms, "t1", item_id, name, status, "", "out"),
    ]
}

// ------------------------------------------------------------ usage_turn

#[test]
fn e35_a_turn_gives_one_row_for_each_model_and_null_is_not_0() {
    let events = [
        session_started(1_000, "2.1.322"),
        context_usage(1_100, "t1"),
        turn_usage(
            1_200,
            "t1",
            vec![
                model_usage(HAIKU, [Some(1_176), Some(15_594), Some(0), Some(18)], Some(0.0012071400000000002)),
                // What the agent did not report is not set. A reported 0 is 0.
                model_usage(SONNET, [Some(5), None, None, Some(0)], None),
            ],
        ),
        turn_completed(1_200, "t1", pb::TurnStatus::Completed, Some(3_288)),
    ];
    let rows = fold(&context(), &events);
    assert_eq!(rows.tools, []);
    assert_eq!(rows.limits, []);
    let common = UsageTurnRow {
        chat_id: "chat-1".into(),
        turn_id: "t1".into(),
        model: String::new(),
        ts_ms: 1_200,
        organization_id: "org-1".into(),
        workspace_id: "workspace-1".into(),
        agent: "claude".into(),
        agent_version: "2.1.322".into(),
        account: "a".into(),
        subagent_of: None,
        input_new: None,
        cache_read: None,
        cache_write: None,
        output: None,
        reasoning: None,
        cost_reported_usd: None,
        duration_ms: Some(3_288),
        status: "completed".into(),
        // The place of the event of the `result` frame.
        segment: 2,
        offset: 120_000,
    };
    assert_eq!(
        rows.turns,
        [
            UsageTurnRow {
                model: HAIKU.into(),
                input_new: Some(1_176),
                cache_read: Some(15_594),
                cache_write: Some(0),
                output: Some(18),
                cost_reported_usd: Some(0.0012071400000000002),
                ..common.clone()
            },
            UsageTurnRow {
                model: SONNET.into(),
                input_new: Some(5),
                output: Some(0),
                ..common
            },
        ]
    );
}

#[test]
fn e35_the_status_and_the_duration_come_from_turn_completed() {
    let cases = [
        (pb::TurnStatus::Completed, "completed"),
        (pb::TurnStatus::Interrupted, "interrupted"),
        (pb::TurnStatus::Failed, "failed"),
        (pb::TurnStatus::MaxTurns, "max_turns"),
    ];
    for (status, text) in cases {
        let events = [
            turn_usage(10, "t1", vec![model_usage(HAIKU, [Some(1); 4], Some(0.5))]),
            turn_completed(10, "t1", status, None),
        ];
        let rows = fold(&context(), &events);
        assert_eq!(rows.turns.len(), 1, "{text}");
        assert_eq!(rows.turns[0].status, text);
        assert_eq!(rows.turns[0].duration_ms, None, "a duration that is not set is not 0");
        assert_eq!(rows.turns[0].agent_version, "", "no version is known");
    }
}

#[test]
fn e35_a_turn_with_no_model_usage_gives_no_row() {
    // An interrupt before any answer: the usage event of the result has no entry.
    let no_entry = [
        context_usage(5, "t1"),
        turn_usage(10, "t1", vec![]),
        turn_completed(10, "t1", pb::TurnStatus::Interrupted, Some(40)),
    ];
    assert_eq!(fold(&context(), &no_entry).turns, []);

    // A turn that ended by the exit of the process: no usage event at all.
    let no_event = [context_usage(5, "t1"), turn_completed(10, "t1", pb::TurnStatus::Failed, None)];
    assert_eq!(fold(&context(), &no_event).turns, []);

    // The usage of one turn is not the usage of the next one.
    let two = [
        turn_usage(10, "t1", vec![model_usage(HAIKU, [Some(1); 4], None)]),
        turn_completed(10, "t1", pb::TurnStatus::Completed, Some(1)),
        turn_completed(20, "t2", pb::TurnStatus::Failed, None),
    ];
    let rows = fold(&context(), &two);
    assert_eq!(rows.turns.iter().map(|row| row.turn_id.as_str()).collect::<Vec<_>>(), ["t1"]);

    // Usage with no end of the turn in the list: no row yet.
    let open = [turn_usage(10, "t1", vec![model_usage(HAIKU, [Some(1); 4], None)])];
    assert_eq!(fold(&context(), &open).turns, []);

    // Events of no turn make no row.
    let outside = [
        turn_usage(10, "", vec![model_usage(HAIKU, [Some(1); 4], None)]),
        turn_completed(10, "", pb::TurnStatus::Completed, Some(1)),
    ];
    assert_eq!(fold(&context(), &outside).turns, []);
}

#[test]
fn e35_the_version_of_the_agent_is_the_one_of_the_newest_session_started() {
    let turn = |ts_ms: u64, turn_id: &str| {
        [
            turn_usage(ts_ms, turn_id, vec![model_usage(HAIKU, [Some(1); 4], None)]),
            turn_completed(ts_ms, turn_id, pb::TurnStatus::Completed, Some(1)),
        ]
    };
    let mut events = Vec::new();
    events.extend(turn(10, "t1"));
    events.push(session_started(20, "2.1.322"));
    events.extend(turn(30, "t2"));
    events.push(session_started(40, "2.2.0"));
    events.extend(turn(50, "t3"));

    let known = FoldContext {
        agent_version: "2.0.9".into(),
        ..context()
    };
    let versions: Vec<String> = fold(&known, &events).turns.into_iter().map(|row| row.agent_version).collect();
    assert_eq!(versions, ["2.0.9", "2.1.322", "2.2.0"]);
}

// ------------------------------------------------------------ tool_call

#[test]
fn e35_a_tool_call_gives_one_row_at_its_end() {
    let input = "{\"file_path\":\"/w/é.txt\"}";
    let output = "File created — done";
    let events = [
        tool(1_000, "t1", "toolu_1", "Write", pb::ToolStatus::Running, input, ""),
        tool(1_450, "t1", "toolu_1", "Write", pb::ToolStatus::Completed, "", output),
    ];
    let rows = fold(&context(), &events);
    assert_eq!(rows.turns, []);
    assert_eq!(
        rows.tools,
        [ToolCallRow {
            chat_id: "chat-1".into(),
            turn_id: "t1".into(),
            item_id: "toolu_1".into(),
            ts_ms: 1_450,
            tool: "Write".into(),
            source: "builtin".into(),
            duration_ms: Some(450),
            status: "completed".into(),
            approval: None,
            // Bytes, not characters.
            input_bytes: input.len() as u64,
            output_bytes: output.len() as u64,
        }]
    );
    assert_eq!((input.len(), output.len()), (25, 21));
}

#[test]
fn e35_the_status_of_a_tool_call_and_a_call_that_did_not_end() {
    let mut events = Vec::new();
    events.extend(call(10, 20, "toolu_1", "Bash", pb::ToolStatus::Completed));
    events.extend(call(30, 45, "toolu_2", "Bash", pb::ToolStatus::Failed));
    events.extend(call(50, 50, "toolu_3", "Bash", pb::ToolStatus::Declined));
    events.extend(call(60, 61, "toolu_4", "Bash", pb::ToolStatus::Cancelled));
    // A call that still runs at the end of the list.
    events.push(tool(70, "t1", "toolu_5", "Bash", pb::ToolStatus::Running, "{}", ""));
    // An update is no end.
    events.push(event(
        71,
        "t1",
        "toolu_5",
        Body::ItemUpdated(pb::ItemUpdated {
            item: Some(tool_item("toolu_5", "Bash", pb::ToolStatus::AwaitingApproval, "", "")),
        }),
    ));
    let rows = fold(&context(), &events);
    let seen: Vec<(&str, &str, Option<u64>)> = rows
        .tools
        .iter()
        .map(|row| (row.item_id.as_str(), row.status.as_str(), row.duration_ms))
        .collect();
    assert_eq!(
        seen,
        [
            ("toolu_1", "completed", Some(10)),
            ("toolu_2", "failed", Some(15)),
            ("toolu_3", "declined", Some(0)),
            ("toolu_4", "cancelled", Some(1)),
        ]
    );
}

#[test]
fn e35_a_tool_call_with_no_start_in_the_list_and_a_clock_that_went_back() {
    let events = [
        // No start: the duration is not known, and no input was seen.
        tool(100, "t1", "toolu_1", "Read", pb::ToolStatus::Completed, "", "text"),
        // The clock of the host went back between the start and the end.
        tool(300, "t1", "toolu_2", "Read", pb::ToolStatus::Running, "{}", ""),
        tool(250, "t1", "toolu_2", "Read", pb::ToolStatus::Completed, "", ""),
        // The end holds no name: the one of the start.
        tool(400, "t1", "toolu_3", "Grep", pb::ToolStatus::Running, "{}", ""),
        tool(410, "t1", "toolu_3", "", pb::ToolStatus::Cancelled, "", ""),
    ];
    let rows = fold(&context(), &events);
    let seen: Vec<(&str, &str, Option<u64>, u64, u64)> = rows
        .tools
        .iter()
        .map(|row| {
            (
                row.item_id.as_str(),
                row.tool.as_str(),
                row.duration_ms,
                row.input_bytes,
                row.output_bytes,
            )
        })
        .collect();
    assert_eq!(
        seen,
        [
            ("toolu_1", "Read", None, 0, 4),
            ("toolu_2", "Read", Some(0), 2, 0),
            ("toolu_3", "Grep", Some(10), 2, 0),
        ]
    );
}

#[test]
fn e35_the_source_of_a_tool() {
    let cases = [
        ("Write", "builtin"),
        ("Bash", "builtin"),
        ("mcp__github__create_issue", "mcp:github"),
        ("mcp__my_server__do__one__thing", "mcp:my_server"),
        ("mcp__pitwall-hub__list", "mcp:pitwall-hub"),
        // Not of the form mcp__<server>__<tool>.
        ("mcp__solo", "builtin"),
        ("mcp____tool", "builtin"),
        ("mcp__server__", "builtin"),
        ("mcp_github_x", "builtin"),
        ("Xmcp__a__b", "builtin"),
    ];
    let mut events = Vec::new();
    for (index, (name, _)) in cases.iter().enumerate() {
        let ts_ms = index as u64 * 10;
        events.extend(call(ts_ms, ts_ms + 1, &format!("toolu_{index}"), name, pb::ToolStatus::Completed));
    }
    let rows = fold(&context(), &events);
    let seen: Vec<(&str, &str)> = rows.tools.iter().map(|row| (row.tool.as_str(), row.source.as_str())).collect();
    assert_eq!(seen, cases);
}

#[test]
fn e35_the_approval_of_a_tool_call_for_each_outcome() {
    let cases = [
        (
            "toolu_1",
            Some(pb::ApprovalOutcome::AllowOnce),
            pb::ToolStatus::Completed,
            Some("allow_once"),
        ),
        ("toolu_2", Some(pb::ApprovalOutcome::Deny), pb::ToolStatus::Declined, Some("deny")),
        (
            "toolu_3",
            Some(pb::ApprovalOutcome::Expired),
            pb::ToolStatus::Cancelled,
            Some("expired"),
        ),
        (
            "toolu_4",
            Some(pb::ApprovalOutcome::Cancelled),
            pb::ToolStatus::Cancelled,
            Some("cancelled"),
        ),
        // Asked, and no answer in the list.
        ("toolu_5", None, pb::ToolStatus::Cancelled, None),
    ];
    let mut events = Vec::new();
    let mut ts_ms = 0;
    for (item_id, outcome, status, _) in &cases {
        let request_id = format!("request-of-{item_id}");
        ts_ms += 100;
        events.push(tool(ts_ms, "t1", item_id, "Write", pb::ToolStatus::Running, "{}", ""));
        events.push(approval_requested(ts_ms + 1, "t1", item_id, &request_id));
        if let Some(outcome) = outcome {
            events.push(approval_resolved(ts_ms + 2, "t1", &request_id, *outcome));
        }
        events.push(tool(ts_ms + 3, "t1", item_id, "Write", *status, "", ""));
    }
    // A call that asked for nothing, beside the others.
    events.extend(call(900, 901, "toolu_6", "Read", pb::ToolStatus::Completed));
    // An answer for a request that the list does not hold changes no row.
    events.push(approval_resolved(950, "t1", "request-of-nothing", pb::ApprovalOutcome::Deny));

    let rows = fold(&context(), &events);
    let seen: Vec<(&str, Option<&str>)> = rows
        .tools
        .iter()
        .map(|row| (row.item_id.as_str(), row.approval.as_deref()))
        .collect();
    assert_eq!(
        seen,
        [
            ("toolu_1", Some("allow_once")),
            ("toolu_2", Some("deny")),
            ("toolu_3", Some("expired")),
            ("toolu_4", Some("cancelled")),
            ("toolu_5", None),
            ("toolu_6", None),
        ]
    );
    for (row, (_, _, _, wanted)) in rows.tools.iter().zip(&cases) {
        assert_eq!(row.approval.as_deref(), *wanted);
    }
}

// ------------------------------------------------------------ limit_sample

#[test]
fn e35_each_window_of_a_rate_limit_event_is_one_sample() {
    let events = [
        ratelimit(
            2_539,
            "t1",
            vec![
                window("seven_day", Some(53.0), 1_794_780_000_000, "allowed"),
                window("a_new_window", Some(0.0), 0, "rejected"),
            ],
        ),
        // Outside a turn, with a window that reports no percent.
        ratelimit(9_000, "", vec![window("five_hour", None, 1_794_000_000_000, "allowed_warning")]),
    ];
    let rows = fold(&context(), &events);
    assert_eq!(rows.turns, []);
    assert_eq!(rows.tools, []);
    let sample = LimitSampleRow {
        ts_ms: 2_539,
        account: "a".into(),
        agent: "claude".into(),
        window: "seven_day".into(),
        used_percent: Some(53.0),
        resets_at_ms: Some(1_794_780_000_000),
        status: "allowed".into(),
        source: "event".into(),
        trigger: "event".into(),
        chat_id: Some("chat-1".into()),
        turn_id: Some("t1".into()),
    };
    assert_eq!(
        rows.limits,
        [
            sample.clone(),
            LimitSampleRow {
                window: "a_new_window".into(),
                // A reported 0 percent is 0. A reset time of 0 is "not reported".
                used_percent: Some(0.0),
                resets_at_ms: None,
                status: "rejected".into(),
                ..sample.clone()
            },
            LimitSampleRow {
                ts_ms: 9_000,
                window: "five_hour".into(),
                used_percent: None,
                resets_at_ms: Some(1_794_000_000_000),
                status: "allowed_warning".into(),
                turn_id: None,
                ..sample
            },
        ]
    );
}

// ------------------------------------------------------------ the whole fold

/// Two turns of one chat, with everything in them.
fn two_turns() -> (Vec<pb::AgentEvent>, Vec<pb::AgentEvent>) {
    let first = vec![
        session_started(1_000, "2.1.322"),
        ratelimit(1_010, "t1", vec![window("seven_day", Some(53.0), 1_794_780_000_000, "allowed")]),
        tool(
            1_020,
            "t1",
            "toolu_1",
            "Write",
            pb::ToolStatus::Running,
            "{\"file_path\":\"a\"}",
            "",
        ),
        approval_requested(1_030, "t1", "toolu_1", "r1"),
        approval_resolved(1_040, "t1", "r1", pb::ApprovalOutcome::AllowOnce),
        tool(1_050, "t1", "toolu_1", "Write", pb::ToolStatus::Completed, "", "ok"),
        turn_usage(
            1_060,
            "t1",
            vec![model_usage(HAIKU, [Some(10), Some(20), Some(30), Some(40)], Some(0.01))],
        ),
        turn_completed(1_060, "t1", pb::TurnStatus::Completed, Some(60)),
    ];
    let second = vec![
        session_started(2_000, "2.1.322"),
        tool(2_010, "t2", "toolu_2", "mcp__github__list", pb::ToolStatus::Running, "{}", ""),
        tool(2_020, "t2", "toolu_2", "mcp__github__list", pb::ToolStatus::Failed, "", "no"),
        ratelimit(2_030, "t2", vec![window("seven_day", Some(54.0), 1_794_780_000_000, "allowed")]),
        turn_usage(
            2_040,
            "t2",
            vec![
                model_usage(HAIKU, [Some(1), Some(2), Some(3), Some(4)], Some(0.001)),
                model_usage(SONNET, [Some(5), Some(6), Some(7), Some(8)], Some(0.5)),
            ],
        ),
        turn_completed(2_040, "t2", pb::TurnStatus::MaxTurns, Some(40)),
    ];
    (first, second)
}

#[test]
fn e35_a_fold_of_each_turn_gives_the_rows_of_a_fold_of_the_chat() {
    let (first, second) = two_turns();
    let all: Vec<pb::AgentEvent> = first.iter().chain(&second).cloned().collect();
    let whole = fold(&context(), &all);
    assert_eq!((whole.turns.len(), whole.tools.len(), whole.limits.len()), (3, 2, 2));

    let mut by_turn = fold(&context(), &first);
    let later = fold(&context(), &second);
    by_turn.turns.extend(later.turns);
    by_turn.tools.extend(later.tools);
    by_turn.limits.extend(later.limits);
    assert_eq!(by_turn, whole, "the live fold and the rebuild agree");

    // The rows of each table are in the order of their events.
    let turns: Vec<(&str, &str)> = whole.turns.iter().map(|row| (row.turn_id.as_str(), row.model.as_str())).collect();
    assert_eq!(turns, [("t1", HAIKU), ("t2", HAIKU), ("t2", SONNET)]);
    let tools: Vec<(&str, &str, &str)> = whole
        .tools
        .iter()
        .map(|row| (row.item_id.as_str(), row.source.as_str(), row.status.as_str()))
        .collect();
    assert_eq!(tools, [("toolu_1", "builtin", "completed"), ("toolu_2", "mcp:github", "failed")]);
    assert_eq!(whole.tools[0].approval.as_deref(), Some("allow_once"));
    assert_eq!(whole.limits.iter().map(|row| row.ts_ms).collect::<Vec<_>>(), [1_010, 2_030]);
    assert_eq!(whole.turns[2].status, "max_turns");

    // The fold is pure: the same events give the same rows.
    assert_eq!(fold(&context(), &all), whole);
    // And no events give no rows.
    let nothing = fold(&context(), &[]);
    assert_eq!((nothing.turns.len(), nothing.tools.len(), nothing.limits.len()), (0, 0, 0));
}

#[test]
fn e35_a_transient_event_makes_no_row() {
    let (first, _) = two_turns();
    let ghosts: Vec<pb::AgentEvent> = first.iter().cloned().map(transient).collect();
    let rows = fold(&context(), &ghosts);
    assert_eq!((rows.turns.len(), rows.tools.len(), rows.limits.len()), (0, 0, 0));

    // Transient events between the stored ones change nothing.
    let mut mixed = Vec::new();
    for event in &first {
        mixed.push(transient(tool(
            event.ts_ms,
            "t1",
            "toolu_9",
            "Bash",
            pb::ToolStatus::Completed,
            "",
            "",
        )));
        mixed.push(event.clone());
    }
    assert_eq!(fold(&context(), &mixed), fold(&context(), &first));
}

#[test]
fn e35_no_row_holds_content() {
    let secret = "SECRET-CONTENT-7f3a";
    let (mut events, second) = two_turns();
    events.extend(second);
    // Content in every place where an event can hold some.
    events.push(tool(
        3_000,
        "t3",
        "toolu_3",
        "Bash",
        pb::ToolStatus::Running,
        &format!("{{\"command\":\"echo {secret}\"}}"),
        "",
    ));
    events.push(event(
        3_005,
        "t3",
        "toolu_3",
        Body::ApprovalRequested(pb::ApprovalRequested {
            request_id: "r3".into(),
            tool_name: "Bash".into(),
            title: secret.into(),
            description: secret.into(),
            input_json: format!("{{\"command\":\"echo {secret}\"}}"),
            ..Default::default()
        }),
    ));
    events.push(tool(3_010, "t3", "toolu_3", "Bash", pb::ToolStatus::Completed, "", secret));
    events.push(event(
        3_020,
        "t3",
        "msg_1/0",
        Body::ItemCompleted(pb::ItemCompleted {
            item: Some(pb::Item {
                item_id: "msg_1/0".into(),
                kind: pb::ItemKind::AssistantText as i32,
                text: secret.into(),
                model: HAIKU.into(),
                ..Default::default()
            }),
        }),
    ));
    events.push(event(
        3_030,
        "t3",
        "",
        Body::Notice(pb::Notice {
            level: pb::NoticeLevel::Error as i32,
            text: secret.into(),
            ..Default::default()
        }),
    ));
    events.push(turn_usage(3_040, "t3", vec![model_usage(HAIKU, [Some(1); 4], None)]));
    events.push(event(
        3_040,
        "t3",
        "",
        Body::TurnCompleted(pb::TurnCompleted {
            status: pb::TurnStatus::Failed as i32,
            error_category: "agent".into(),
            error_message: secret.into(),
            ..Default::default()
        }),
    ));
    let rows = fold(&context(), &events);
    assert_eq!((rows.turns.len(), rows.tools.len()), (4, 3));
    let shown = format!("{rows:?}");
    assert!(!shown.contains(secret), "a row holds content: {shown}");
    assert!(!shown.contains("a title that is content"), "a row holds a title: {shown}");
    // An assistant text item is no tool call.
    assert!(rows.tools.iter().all(|row| row.item_id.starts_with("toolu_")));
}
