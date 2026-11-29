//! Acceptance tests of card E707a: the host dot and the rule of a
//! notification (CONTRACTS-7.md 7.1), and `HostDots`, which feeds the rule
//! from what the engine makes. Time is an `Instant` that the test moves.
//!
//! `s7d_rule_table_covers_every_case` is of the shared change S7d: it checks
//! the file `tests/fixtures/notify/rule.json` itself, and passes now.

use std::time::{Duration, Instant};

use bastion_core::limits::NOTIFY_MIN_GAP;
use bastion_protocol::pb;
use bastion_protocol::pb::agent_event::Body as EventBody;
use bastion_protocol::pb::host_event::Event;
use bastion_work::push::{Dot, HostDots, Notification, NotifyKind, host_dot, rule};

const DOTS: [&str; 5] = ["needsYou", "working", "error", "unread", "idle"];
const KINDS: [&str; 3] = ["needsYou", "finished", "failed"];

fn table() -> Vec<serde_json::Value> {
    let path = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/fixtures/notify/rule.json");
    let text = std::fs::read_to_string(path).expect("the table of the rule");
    match serde_json::from_str(&text).expect("JSON") {
        serde_json::Value::Array(rows) => rows,
        other => panic!("not a list: {other}"),
    }
}

fn chat(chat_id: &str, workspace_id: &str, state: pb::SessionState, pending: u32, last_seq: u64) -> pb::Chat {
    pb::Chat {
        chat_id: chat_id.into(),
        workspace_id: workspace_id.into(),
        agent: "claude".into(),
        account: "a".into(),
        title: "Secret title of the chat".into(),
        state: state as i32,
        pending_approvals: pending,
        last_seq,
        ..Default::default()
    }
}

fn workspace(workspace_id: &str, name: &str) -> pb::Workspace {
    pb::Workspace {
        workspace_id: workspace_id.into(),
        name: name.into(),
        ..Default::default()
    }
}

fn snapshot(workspaces: Vec<pb::Workspace>, chats: Vec<pb::Chat>) -> pb::HostSnapshot {
    pb::HostSnapshot {
        workspaces,
        chats,
        ..Default::default()
    }
}

fn event(seq: u64, body: EventBody) -> pb::AgentEvent {
    pb::AgentEvent {
        seq,
        ts_ms: 1_000 + seq,
        turn_id: "turn".into(),
        body: Some(body),
        ..Default::default()
    }
}

fn turn_completed(seq: u64, status: pb::TurnStatus, category: &str) -> pb::AgentEvent {
    event(
        seq,
        EventBody::TurnCompleted(pb::TurnCompleted {
            status: status as i32,
            error_category: category.into(),
            ..Default::default()
        }),
    )
}

fn approval(seq: u64, request_id: &str, tool: &str, options: &[pb::ApprovalOption], choices: &[pb::ApprovalOption]) -> pb::AgentEvent {
    event(
        seq,
        EventBody::ApprovalRequested(pb::ApprovalRequested {
            request_id: request_id.into(),
            tool_name: tool.into(),
            title: "rm -rf /secret".into(),
            input_json: r#"{"command":"rm -rf /secret"}"#.into(),
            options: options.iter().map(|o| *o as i32).collect(),
            choices: choices
                .iter()
                .enumerate()
                .map(|(i, kind)| pb::ApprovalChoice {
                    id: format!("choice-{i}"),
                    label: format!("Choice {i}"),
                    kind: *kind as i32,
                })
                .collect(),
            ..Default::default()
        }),
    )
}

fn resolved(seq: u64, request_id: &str) -> pb::AgentEvent {
    event(
        seq,
        EventBody::ApprovalResolved(pb::ApprovalResolved {
            request_id: request_id.into(),
            outcome: pb::ApprovalOutcome::Deny as i32,
            by: pb::ApprovalBy::User as i32,
        }),
    )
}

fn upsert(chat: pb::Chat) -> Event {
    Event::ChatUpserted(chat)
}

fn notification(chat_id: &str, workspace_name: &str, kind: NotifyKind, tool: &str, deny: &str) -> Option<Notification> {
    Some(Notification {
        chat_id: chat_id.into(),
        workspace_name: workspace_name.into(),
        kind,
        tool_name: tool.into(),
        deny_request_id: deny.into(),
    })
}

const ALLOW_DENY: [pb::ApprovalOption; 2] = [pb::ApprovalOption::AllowOnce, pb::ApprovalOption::Deny];

/// The table of 7.1 has one row for every case: each `before` (none, or
/// each of the five dots), each `after`, and each of `on_screen`, `active`
/// and `gap_ok`, exactly once; and each row says what a sentence of 7.1
/// says. It checks the file, not a rule of the code: it passes now.
#[test]
fn s7d_rule_table_covers_every_case() {
    let rows = table();
    assert_eq!(rows.len(), 6 * 5 * 2 * 2 * 2, "every case once");
    let mut seen = std::collections::HashSet::new();
    let mut notified = 0;
    for row in &rows {
        let object = row.as_object().expect("a row is an object");
        let mut keys: Vec<&str> = object.keys().map(String::as_str).collect();
        keys.sort_unstable();
        assert_eq!(keys, ["active", "after", "before", "expect", "gap_ok", "on_screen"], "{row}");
        let before = row["before"].as_str();
        assert!(row["before"].is_null() || before.is_some_and(|d| DOTS.contains(&d)), "{row}");
        let after = row["after"].as_str().expect("after");
        assert!(DOTS.contains(&after), "{row}");
        let on_screen = row["on_screen"].as_bool().expect("on_screen");
        let active = row["active"].as_bool().expect("active");
        let gap_ok = row["gap_ok"].as_bool().expect("gap_ok");
        let expect = row["expect"].as_str();
        assert!(row["expect"].is_null() || expect.is_some_and(|k| KINDS.contains(&k)), "{row}");
        assert!(seen.insert((before, after, on_screen, active, gap_ok)), "twice: {row}");

        let looks = on_screen && active;
        let wanted = match (before, after) {
            // No "before": the first state, or a chat not known.
            (None, _) => None,
            (Some(b), a) if b == a => None,
            _ if looks || !gap_ok => None,
            (_, "needsYou") => Some("needsYou"),
            (Some("working"), "unread") => Some("finished"),
            (Some("working"), "error") => Some("failed"),
            _ => None,
        };
        assert_eq!(expect, wanted, "{row}");
        notified += usize::from(expect.is_some());
    }
    // To needsYou from four dots, in three cases where the owner does not
    // look; finished and failed in those three cases too.
    assert_eq!(notified, 4 * 3 + 3 + 3);
}

/// 7.1: the rule of the host is the table, row for row (the Swift rule runs
/// the same file in `a31_rule_vectors`).
#[test]
fn e707a_rule_vectors() {
    for row in table() {
        let before = row["before"].as_str().map(|name| Dot::from_name(name).expect("a dot"));
        let after = Dot::from_name(row["after"].as_str().expect("after")).expect("a dot");
        let got = rule(
            before,
            after,
            row["on_screen"].as_bool().expect("on_screen"),
            row["active"].as_bool().expect("active"),
            row["gap_ok"].as_bool().expect("gap_ok"),
        );
        let expect = row["expect"].as_str().map(|name| NotifyKind::from_name(name).expect("a kind"));
        assert_eq!(got, expect, "{row}");
    }
}

/// The names of `AgentDot` and of `ChatNotification.Kind`, both ways.
#[test]
fn e707a_names() {
    let dots = [Dot::NeedsYou, Dot::Working, Dot::Error, Dot::Unread, Dot::Idle];
    for (dot, name) in dots.into_iter().zip(DOTS) {
        assert_eq!(dot.name(), name);
        assert_eq!(Dot::from_name(name), Some(dot));
    }
    let kinds = [NotifyKind::NeedsYou, NotifyKind::Finished, NotifyKind::Failed];
    for (kind, name) in kinds.into_iter().zip(KINDS) {
        assert_eq!(kind.name(), name);
        assert_eq!(NotifyKind::from_name(name), Some(kind));
    }
    for other in ["", "NeedsYou", "needsyou", "done", "idle "] {
        assert_eq!(Dot::from_name(other), None, "{other:?}");
        assert_eq!(NotifyKind::from_name(other), None, "{other:?}");
    }
}

/// 7.1: the host dot of each state, with and without approvals and a failed
/// last turn.
#[test]
fn e707a_host_dot() {
    use pb::SessionState as S;
    let cases = [
        // needsYou first: an approval, REQUIRES_ACTION, LIMIT_WAIT.
        (S::Idle, 1, false, Dot::NeedsYou),
        (S::Running, 2, true, Dot::NeedsYou),
        (S::RequiresAction, 0, false, Dot::NeedsYou),
        (S::LimitWait, 0, true, Dot::NeedsYou),
        // Then working.
        (S::Starting, 0, false, Dot::Working),
        (S::Running, 0, true, Dot::Working),
        (S::Compacting, 0, true, Dot::Working),
        // Then error for a failed last turn.
        (S::Idle, 0, true, Dot::Error),
        (S::Exited, 0, true, Dot::Error),
        (S::Unspecified, 0, true, Dot::Error),
        // Else unread: every end of work counts as unread.
        (S::Idle, 0, false, Dot::Unread),
        (S::Exited, 0, false, Dot::Unread),
        (S::Unspecified, 0, false, Dot::Unread),
    ];
    for (state, pending, failed, dot) in cases {
        assert_eq!(
            host_dot(&chat("c", "w", state, pending, 0), failed),
            dot,
            "{state:?} {pending} {failed}"
        );
    }
}

/// 7.1: a start has no "before": the state of the snapshot gives nothing,
/// and a chat that was not known gives nothing for its first state. The
/// next change of a known chat does.
#[test]
fn e707a_first_state_pushes_nothing() {
    let t0 = Instant::now();
    let mut dots = HostDots::new(&snapshot(
        vec![workspace("w", "caracas")],
        vec![
            chat("c1", "w", pb::SessionState::RequiresAction, 1, 3),
            chat("c2", "w", pb::SessionState::Running, 0, 5),
        ],
    ));
    // The same state again: no change.
    assert_eq!(
        dots.host_event(&upsert(chat("c1", "w", pb::SessionState::RequiresAction, 1, 3)), t0),
        None
    );
    // A chat that the start did not know: its first state has no before.
    assert_eq!(
        dots.host_event(&upsert(chat("c3", "w", pb::SessionState::RequiresAction, 1, 0)), t0),
        None
    );
    assert_eq!(dots.host_event(&upsert(chat("c3", "w", pb::SessionState::Running, 0, 0)), t0), None);
    assert_eq!(
        dots.host_event(&upsert(chat("c3", "w", pb::SessionState::RequiresAction, 0, 0)), t0),
        notification("c3", "caracas", NotifyKind::NeedsYou, "", "")
    );
    // A chat of the snapshot that ends its turn: finished.
    assert_eq!(
        dots.host_event(&upsert(chat("c2", "w", pb::SessionState::Idle, 0, 5)), t0),
        notification("c2", "caracas", NotifyKind::Finished, "", "")
    );
}

/// 7.1: the last turn ended FAILED (also when the process ended inside a
/// turn): error, and so "failed". A turn that ended well: "finished".
#[test]
fn e707a_failed_turn_is_error() {
    let t0 = Instant::now();
    let later = |s: u64| t0 + NOTIFY_MIN_GAP * 2 * s as u32;
    let mut dots = HostDots::new(&snapshot(
        vec![workspace("w", "lima")],
        vec![chat("c", "w", pb::SessionState::Running, 0, 3)],
    ));
    assert_eq!(
        dots.session_event("c", &turn_completed(4, pb::TurnStatus::Failed, "agent"), t0),
        None
    );
    assert_eq!(
        dots.host_event(&upsert(chat("c", "w", pb::SessionState::Idle, 0, 4)), t0),
        notification("c", "lima", NotifyKind::Failed, "", "")
    );
    // A new turn that ends well.
    assert_eq!(
        dots.session_event("c", &event(5, EventBody::TurnStarted(pb::TurnStarted::default())), later(1)),
        None
    );
    assert_eq!(
        dots.host_event(&upsert(chat("c", "w", pb::SessionState::Running, 0, 5)), later(1)),
        None
    );
    assert_eq!(
        dots.session_event("c", &turn_completed(6, pb::TurnStatus::Completed, ""), later(1)),
        None
    );
    assert_eq!(
        dots.host_event(&upsert(chat("c", "w", pb::SessionState::Idle, 0, 6)), later(1)),
        notification("c", "lima", NotifyKind::Finished, "", "")
    );
    // An interrupted turn is no failure.
    assert_eq!(
        dots.host_event(&upsert(chat("c", "w", pb::SessionState::Running, 0, 6)), later(2)),
        None
    );
    assert_eq!(
        dots.session_event("c", &turn_completed(7, pb::TurnStatus::Interrupted, ""), later(2)),
        None
    );
    assert_eq!(
        dots.host_event(&upsert(chat("c", "w", pb::SessionState::Idle, 0, 7)), later(2)),
        notification("c", "lima", NotifyKind::Finished, "", "")
    );
    // The process ends inside a turn: the engine writes a FAILED turn.
    assert_eq!(
        dots.host_event(&upsert(chat("c", "w", pb::SessionState::Running, 0, 7)), later(3)),
        None
    );
    assert_eq!(
        dots.session_event("c", &turn_completed(8, pb::TurnStatus::Failed, "process_exit"), later(3)),
        None
    );
    assert_eq!(
        dots.host_event(&upsert(chat("c", "w", pb::SessionState::Exited, 0, 8)), later(3)),
        notification("c", "lima", NotifyKind::Failed, "", "")
    );
    // From error to unread (an idle chat whose next turn never ran): none.
    assert_eq!(
        dots.session_event("c", &turn_completed(9, pb::TurnStatus::Completed, ""), later(4)),
        None
    );
    assert_eq!(
        dots.host_event(&upsert(chat("c", "w", pb::SessionState::Idle, 0, 9)), later(4)),
        None
    );
}

/// 7.1 with two streams: the upsert that ends a turn can be read before the
/// `turn_completed` that the engine sent first. It waits for the session
/// events up to its `last_seq`, so a failed turn is never "finished".
#[test]
fn e707a_upsert_waits_for_its_session_events() {
    let t0 = Instant::now();
    let mut dots = HostDots::new(&snapshot(
        vec![workspace("w", "quito")],
        vec![
            chat("c", "w", pb::SessionState::Running, 0, 7),
            chat("d", "w", pb::SessionState::Running, 0, 2),
        ],
    ));
    assert_eq!(dots.host_event(&upsert(chat("c", "w", pb::SessionState::Idle, 0, 9)), t0), None);
    let item = event(8, EventBody::ItemCompleted(pb::ItemCompleted::default()));
    assert_eq!(dots.session_event("c", &item, t0), None);
    assert_eq!(
        dots.session_event("c", &turn_completed(9, pb::TurnStatus::Failed, "agent"), t0),
        notification("c", "quito", NotifyKind::Failed, "", "")
    );
    // A transient event (seq 0) moves nothing.
    assert_eq!(dots.host_event(&upsert(chat("d", "w", pb::SessionState::Idle, 0, 3)), t0), None);
    let transient = event(0, EventBody::ItemDelta(pb::ItemDelta::default()));
    assert_eq!(dots.session_event("d", &transient, t0), None);
    assert_eq!(
        dots.session_event("d", &turn_completed(3, pb::TurnStatus::Completed, ""), t0),
        notification("d", "quito", NotifyKind::Finished, "", "")
    );
}

/// 7.1: at most one notification for a chat in `NOTIFY_MIN_GAP`, counted
/// from the last one; at the gap exactly, one again. A change in the gap
/// still moves the dot.
#[test]
fn e707a_gap_per_chat() {
    let t0 = Instant::now();
    let mut dots = HostDots::new(&snapshot(
        vec![workspace("w", "oslo")],
        vec![
            chat("c", "w", pb::SessionState::Running, 0, 1),
            chat("d", "w", pb::SessionState::Running, 0, 1),
        ],
    ));
    let needs = |state| upsert(chat("c", "w", state, 0, 1));
    assert_eq!(
        dots.host_event(&needs(pb::SessionState::RequiresAction), t0),
        notification("c", "oslo", NotifyKind::NeedsYou, "", "")
    );
    assert_eq!(dots.host_event(&needs(pb::SessionState::Running), t0), None);
    let just_before = t0 + NOTIFY_MIN_GAP - Duration::from_millis(1);
    assert_eq!(dots.host_event(&needs(pb::SessionState::RequiresAction), just_before), None);
    // Another chat has its own gap.
    assert_eq!(
        dots.host_event(&upsert(chat("d", "w", pb::SessionState::LimitWait, 0, 1)), just_before),
        notification("d", "oslo", NotifyKind::NeedsYou, "", "")
    );
    // The suppressed change moved the dot: needsYou again is no change.
    assert_eq!(dots.host_event(&needs(pb::SessionState::RequiresAction), t0 + NOTIFY_MIN_GAP), None);
    assert_eq!(dots.host_event(&needs(pb::SessionState::Running), t0 + NOTIFY_MIN_GAP), None);
    assert_eq!(
        dots.host_event(&needs(pb::SessionState::RequiresAction), t0 + NOTIFY_MIN_GAP),
        notification("c", "oslo", NotifyKind::NeedsYou, "", "")
    );
}

/// 7.3: a needsYou names the tool of the oldest approval that waits, and its
/// request ID only when that approval offers DENY (in `options`, or a choice
/// of kind DENY).
#[test]
fn e707a_approval_of_needs_you() {
    use pb::ApprovalOption as O;
    let t0 = Instant::now();
    let step = |n: u32| t0 + NOTIFY_MIN_GAP * n;
    let mut dots = HostDots::new(&snapshot(
        vec![workspace("w", "bogota")],
        vec![chat("c", "w", pb::SessionState::Running, 0, 1)],
    ));
    assert_eq!(dots.session_event("c", &approval(2, "req-1", "Bash", &ALLOW_DENY, &[]), t0), None);
    assert_eq!(dots.session_event("c", &approval(3, "req-2", "Edit", &ALLOW_DENY, &[]), t0), None);
    assert_eq!(
        dots.host_event(&upsert(chat("c", "w", pb::SessionState::RequiresAction, 2, 3)), t0),
        notification("c", "bogota", NotifyKind::NeedsYou, "Bash", "req-1")
    );
    // The oldest is answered: the next one is the oldest.
    assert_eq!(dots.session_event("c", &resolved(4, "req-1"), step(1)), None);
    assert_eq!(
        dots.host_event(&upsert(chat("c", "w", pb::SessionState::Running, 1, 4)), step(1)),
        None
    );
    assert_eq!(dots.session_event("c", &resolved(5, "req-2"), step(1)), None);
    assert_eq!(
        dots.host_event(&upsert(chat("c", "w", pb::SessionState::Running, 0, 5)), step(1)),
        None
    );
    // DENY as a choice of the agent.
    assert_eq!(
        dots.session_event("c", &approval(6, "req-3", "Read", &[], &[O::AllowOnce, O::Deny]), step(2)),
        None
    );
    assert_eq!(
        dots.host_event(&upsert(chat("c", "w", pb::SessionState::RequiresAction, 1, 6)), step(2)),
        notification("c", "bogota", NotifyKind::NeedsYou, "Read", "req-3")
    );
    assert_eq!(dots.session_event("c", &resolved(7, "req-3"), step(3)), None);
    assert_eq!(
        dots.host_event(&upsert(chat("c", "w", pb::SessionState::Running, 0, 7)), step(3)),
        None
    );
    // No DENY (DENY_AND_STOP is not DENY): the tool, and no request ID.
    assert_eq!(
        dots.session_event(
            "c",
            &approval(8, "req-4", "Write", &[O::AllowOnce, O::DenyAndStop], &[O::AllowSession]),
            step(4)
        ),
        None
    );
    assert_eq!(
        dots.host_event(&upsert(chat("c", "w", pb::SessionState::RequiresAction, 1, 8)), step(4)),
        notification("c", "bogota", NotifyKind::NeedsYou, "Write", "")
    );
    assert_eq!(dots.session_event("c", &resolved(9, "req-4"), step(5)), None);
    assert_eq!(
        dots.host_event(&upsert(chat("c", "w", pb::SessionState::Running, 0, 9)), step(5)),
        None
    );
    // A limit: needsYou with no approval.
    assert_eq!(
        dots.host_event(&upsert(chat("c", "w", pb::SessionState::LimitWait, 0, 9)), step(6)),
        notification("c", "bogota", NotifyKind::NeedsYou, "", "")
    );
}

/// A reset of the session stream (a first subscribe, or one after a lag)
/// gives the approvals that wait and the position.
#[test]
fn e707a_session_reset_gives_the_approvals() {
    let t0 = Instant::now();
    let mut dots = HostDots::new(&snapshot(
        vec![workspace("w", "rome")],
        vec![chat("c", "w", pb::SessionState::Running, 0, 2)],
    ));
    // The upsert is ahead of what was seen: it waits for the reset.
    assert_eq!(
        dots.host_event(&upsert(chat("c", "w", pb::SessionState::RequiresAction, 1, 10)), t0),
        None
    );
    let reset = pb::SessionReset {
        seq: 10,
        chat: Some(chat("c", "w", pb::SessionState::RequiresAction, 1, 10)),
        pending_approvals: vec![approval(9, "req-9", "Bash", &ALLOW_DENY, &[])],
        ..Default::default()
    };
    assert_eq!(
        dots.session_reset("c", &reset, t0),
        notification("c", "rome", NotifyKind::NeedsYou, "Bash", "req-9")
    );
}

/// The workspace name comes from the `host` stream, and follows its
/// changes; a chat that is removed is forgotten.
#[test]
fn e707a_workspace_name_and_removed_chat() {
    let t0 = Instant::now();
    let mut dots = HostDots::new(&snapshot(
        vec![workspace("w", "")],
        vec![
            chat("c", "w", pb::SessionState::Running, 0, 1),
            chat("x", "gone", pb::SessionState::Running, 0, 1),
        ],
    ));
    assert_eq!(
        dots.host_event(&upsert(chat("c", "w", pb::SessionState::RequiresAction, 0, 1)), t0),
        notification("c", "", NotifyKind::NeedsYou, "", "")
    );
    assert_eq!(dots.host_event(&Event::WorkspaceUpserted(workspace("w", "dakar")), t0), None);
    assert_eq!(dots.host_event(&upsert(chat("c", "w", pb::SessionState::Running, 0, 1)), t0), None);
    assert_eq!(
        dots.host_event(&upsert(chat("c", "w", pb::SessionState::Idle, 0, 1)), t0 + NOTIFY_MIN_GAP),
        notification("c", "dakar", NotifyKind::Finished, "", "")
    );
    // A chat of a workspace that the host does not know: an empty name.
    assert_eq!(
        dots.host_event(&upsert(chat("x", "gone", pb::SessionState::Idle, 0, 1)), t0),
        notification("x", "", NotifyKind::Finished, "", "")
    );
    // Removed, then seen again: no before.
    assert_eq!(dots.host_event(&Event::ChatRemoved(pb::Removed { id: "c".into() }), t0), None);
    assert_eq!(
        dots.host_event(
            &upsert(chat("c", "w", pb::SessionState::RequiresAction, 0, 1)),
            t0 + NOTIFY_MIN_GAP * 3
        ),
        None
    );
}

/// 7.3: `r` and `category` come from the oldest approval that waits, and only
/// when that one offers DENY. A newer approval that offers DENY gives no `r`:
/// "Deny" must act on the request whose tool the push names.
#[test]
fn e707a_oldest_approval_without_deny_gives_no_r() {
    use pb::ApprovalOption as O;
    let t0 = Instant::now();
    let mut dots = HostDots::new(&snapshot(
        vec![workspace("w", "accra")],
        vec![chat("c", "w", pb::SessionState::Running, 0, 1)],
    ));
    assert_eq!(
        dots.session_event("c", &approval(2, "req-a", "Write", &[O::AllowOnce], &[]), t0),
        None
    );
    assert_eq!(dots.session_event("c", &approval(3, "req-b", "Bash", &ALLOW_DENY, &[]), t0), None);
    assert_eq!(
        dots.host_event(&upsert(chat("c", "w", pb::SessionState::RequiresAction, 2, 3)), t0),
        notification("c", "accra", NotifyKind::NeedsYou, "Write", "")
    );
}

/// A reset of the session stream replaces the approvals that wait: one known
/// before and not in the reset is gone.
#[test]
fn e707a_session_reset_replaces_the_approvals() {
    let t0 = Instant::now();
    let mut dots = HostDots::new(&snapshot(
        vec![workspace("w", "lagos")],
        vec![chat("c", "w", pb::SessionState::Running, 0, 1)],
    ));
    assert_eq!(dots.session_event("c", &approval(2, "req-1", "Read", &ALLOW_DENY, &[]), t0), None);
    let reset = pb::SessionReset {
        seq: 4,
        chat: Some(chat("c", "w", pb::SessionState::Running, 1, 4)),
        pending_approvals: vec![approval(4, "req-2", "Bash", &ALLOW_DENY, &[])],
        ..Default::default()
    };
    assert_eq!(dots.session_reset("c", &reset, t0), None);
    assert_eq!(
        dots.host_event(&upsert(chat("c", "w", pb::SessionState::RequiresAction, 1, 4)), t0),
        notification("c", "lagos", NotifyKind::NeedsYou, "Bash", "req-2")
    );
}

/// 7.1 with two streams: of two upserts that both wait for their session
/// events, the newest is kept. An `Idle` at 9 then a `Running` at 11 give no
/// "finished" when the events reach 11: the chat runs again.
#[test]
fn e707a_newest_waiting_upsert_is_kept() {
    let t0 = Instant::now();
    let mut dots = HostDots::new(&snapshot(
        vec![workspace("w", "cairo")],
        vec![chat("c", "w", pb::SessionState::Running, 0, 7)],
    ));
    assert_eq!(dots.host_event(&upsert(chat("c", "w", pb::SessionState::Idle, 0, 9)), t0), None);
    assert_eq!(dots.host_event(&upsert(chat("c", "w", pb::SessionState::Running, 0, 11)), t0), None);
    let item = |seq| event(seq, EventBody::ItemCompleted(pb::ItemCompleted::default()));
    assert_eq!(dots.session_event("c", &item(8), t0), None);
    assert_eq!(dots.session_event("c", &turn_completed(9, pb::TurnStatus::Completed, ""), t0), None);
    assert_eq!(
        dots.session_event("c", &event(10, EventBody::TurnStarted(pb::TurnStarted::default())), t0),
        None
    );
    assert_eq!(dots.session_event("c", &item(11), t0), None);
    // Still working: the next end of the turn is "finished".
    assert_eq!(
        dots.session_event("c", &turn_completed(12, pb::TurnStatus::Completed, ""), t0),
        None
    );
    assert_eq!(
        dots.host_event(&upsert(chat("c", "w", pb::SessionState::Idle, 0, 12)), t0),
        notification("c", "cairo", NotifyKind::Finished, "", "")
    );
}

/// `workspace_removed` forgets the name: a later notification of a chat of
/// that workspace has an empty name.
#[test]
fn e707a_workspace_removed_forgets_the_name() {
    let t0 = Instant::now();
    let mut dots = HostDots::new(&snapshot(
        vec![workspace("w", "nairobi")],
        vec![chat("c", "w", pb::SessionState::Running, 0, 1)],
    ));
    assert_eq!(dots.host_event(&Event::WorkspaceRemoved(pb::Removed { id: "w".into() }), t0), None);
    assert_eq!(
        dots.host_event(&upsert(chat("c", "w", pb::SessionState::Idle, 0, 1)), t0),
        notification("c", "", NotifyKind::Finished, "", "")
    );
}
