//! Acceptance tests of card E3004 for the phone (CONTRACTS-30.md section 7
//! rule 6): a workspace at "Chief steers" does not notify the phone at the
//! end of each turn nor for a question that Chief answers, an item of Chief
//! does, and the permissions of its agents and the questions that Chief may
//! not answer notify as before. Through `HostDots`, which feeds the rule of
//! a notification from what the engine makes (CONTRACTS-7.md 7.1); time is
//! an `Instant` that the test moves. The payload that the phone gets is
//! `push_rows::payload` of the notification.

use std::time::{Duration, Instant};

use bastion_core::limits::NOTIFY_MIN_GAP;
use bastion_protocol::pb;
use bastion_protocol::pb::agent_event::Body as EventBody;
use bastion_protocol::pb::host_event::Event;
use bastion_work::push::{HostDots, Notification, NotifyKind};
use bastion_work::push_rows::payload;

use pb::SessionState::{Idle, RequiresAction, Running};

fn chat(chat_id: &str, workspace_id: &str, state: pb::SessionState, pending: u32, last_seq: u64) -> pb::Chat {
    pb::Chat {
        chat_id: chat_id.into(),
        workspace_id: workspace_id.into(),
        agent: "claude".into(),
        title: "Secret title of the chat".into(),
        state: state as i32,
        pending_approvals: pending,
        last_seq,
        ..Default::default()
    }
}

fn workspace(workspace_id: &str, name: &str, level: pb::WorkspaceLevel) -> pb::Workspace {
    pb::Workspace {
        workspace_id: workspace_id.into(),
        name: name.into(),
        level: level as i32,
        chief_thread_id: "thread".into(),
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

fn turn_completed(seq: u64, status: pb::TurnStatus) -> pb::AgentEvent {
    event(
        seq,
        EventBody::TurnCompleted(pb::TurnCompleted {
            status: status as i32,
            ..Default::default()
        }),
    )
}

fn asks(seq: u64, request_id: &str, tool: &str) -> pb::AgentEvent {
    event(
        seq,
        EventBody::ApprovalRequested(pb::ApprovalRequested {
            request_id: request_id.into(),
            tool_name: tool.into(),
            options: vec![pb::ApprovalOption::AllowOnce as i32, pb::ApprovalOption::Deny as i32],
            ..Default::default()
        }),
    )
}

fn upsert(chat: pb::Chat) -> Event {
    Event::ChatUpserted(chat)
}

fn note(chat_id: &str, title: &str, kind: NotifyKind, tool: &str, deny: &str) -> Option<Notification> {
    Some(Notification {
        chat_id: chat_id.into(),
        workspace_name: title.into(),
        kind,
        tool_name: tool.into(),
        deny_request_id: deny.into(),
    })
}

fn item(item_id: &str, title: &str, kind: pb::ChiefItemKind) -> pb::ChiefItem {
    pb::ChiefItem {
        item_id: item_id.into(),
        thread_id: "thread".into(),
        kind: kind as i32,
        workspace_id: "steered".into(),
        title: title.into(),
        body: "A body that no push holds.".into(),
        created_ms: 5_000,
        ..Default::default()
    }
}

/// Chief's own workspace with one thread, a workspace at "Chief steers"
/// and one that the owner steers, each with one idle chat.
fn host() -> (HostDots, Instant) {
    use pb::WorkspaceLevel::{ChiefSteers, YouSteer};
    let snapshot = pb::HostSnapshot {
        workspaces: vec![
            workspace("home", "Chief", YouSteer),
            workspace("steered", "beijing", ChiefSteers),
            workspace("kept", "oslo", YouSteer),
        ],
        chats: vec![
            chat("thread", "home", Idle, 0, 10),
            chat("s", "steered", Idle, 0, 10),
            chat("k", "kept", Idle, 0, 10),
        ],
        ..Default::default()
    };
    (HostDots::new(&snapshot), Instant::now())
}

/// One whole turn of `chat_id` that ends with `status`: the upsert of its
/// start, its end on the session stream, the upsert of its end.
fn turn(dots: &mut HostDots, chat_id: &str, workspace_id: &str, seq: u64, status: pb::TurnStatus, at: Instant) -> Option<Notification> {
    let started = dots.host_event(&upsert(chat(chat_id, workspace_id, Running, 0, seq)), at);
    assert_eq!(started, None, "a start is no notification");
    assert_eq!(dots.session_event(chat_id, &turn_completed(seq + 1, status), at), None);
    dots.host_event(&upsert(chat(chat_id, workspace_id, Idle, 0, seq + 1)), at)
}

#[test]
fn e3004_a_turn_of_a_steered_workspace_does_not_notify_the_phone() {
    let (mut dots, t0) = host();
    // The workspace that the owner steers: as before part 30.
    assert_eq!(
        turn(&mut dots, "k", "kept", 10, pb::TurnStatus::Completed, t0),
        note("k", "oslo", NotifyKind::Finished, "", "")
    );
    // At "Chief steers": the end of a turn, and a failed one, send nothing.
    assert_eq!(turn(&mut dots, "s", "steered", 10, pb::TurnStatus::Completed, t0), None);
    let later = t0 + NOTIFY_MIN_GAP;
    assert_eq!(turn(&mut dots, "s", "steered", 12, pb::TurnStatus::Failed, later), None);
    // No gap began for it: a permission right after still reaches the phone.
    let at = later + Duration::from_secs(1);
    assert_eq!(dots.host_event(&upsert(chat("s", "steered", Running, 0, 14)), at), None);
    assert_eq!(dots.session_event("s", &asks(15, "r1", "Bash"), at), None);
    assert_eq!(
        dots.host_event(&upsert(chat("s", "steered", RequiresAction, 1, 15)), at),
        note("s", "beijing", NotifyKind::NeedsYou, "Bash", "r1"),
        "a permission of its agent notifies as before"
    );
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

/// The questions of section 5.3 (`AskUserQuestion`, `ExitPlanMode`) of a
/// Claude agent of a workspace at "Chief steers" are Chief's to answer: the
/// agent waits for Chief, and the phone hears nothing. A permission, and the
/// same question anywhere else or of an agent that is not Claude, notify as
/// before (section 7 rule 6).
#[test]
fn e3004_a_question_that_chief_answers_does_not_notify_the_phone() {
    let (mut dots, t0) = host();
    // A question, and then a second one in the same turn: silence.
    assert_eq!(dots.host_event(&upsert(chat("s", "steered", Running, 0, 10)), t0), None);
    assert_eq!(dots.session_event("s", &asks(11, "q1", "AskUserQuestion"), t0), None);
    assert_eq!(dots.host_event(&upsert(chat("s", "steered", RequiresAction, 1, 11)), t0), None);
    assert_eq!(dots.session_event("s", &asks(12, "q2", "ExitPlanMode"), t0), None);
    assert_eq!(dots.host_event(&upsert(chat("s", "steered", RequiresAction, 2, 12)), t0), None);
    // A permission while they wait is the owner's: it is the one named.
    assert_eq!(dots.session_event("s", &asks(13, "p1", "Bash"), t0), None);
    assert_eq!(
        dots.host_event(&upsert(chat("s", "steered", RequiresAction, 3, 13)), t0),
        note("s", "beijing", NotifyKind::NeedsYou, "Bash", "p1")
    );
    // He answers it, Chief answers the questions, the turn ends: nothing
    // more, even after the gap.
    let later = t0 + NOTIFY_MIN_GAP;
    assert_eq!(dots.session_event("s", &resolved(14, "p1"), later), None);
    assert_eq!(dots.host_event(&upsert(chat("s", "steered", RequiresAction, 2, 14)), later), None);
    for (seq, request_id) in [(15, "q1"), (16, "q2")] {
        assert_eq!(dots.session_event("s", &resolved(seq, request_id), later), None);
    }
    assert_eq!(dots.host_event(&upsert(chat("s", "steered", Running, 0, 16)), later), None);
    assert_eq!(dots.session_event("s", &turn_completed(17, pb::TurnStatus::Completed), later), None);
    assert_eq!(dots.host_event(&upsert(chat("s", "steered", Idle, 0, 17)), later), None);

    // The same question in the workspace that the owner steers: as before.
    assert_eq!(dots.host_event(&upsert(chat("k", "kept", Running, 0, 10)), t0), None);
    assert_eq!(dots.session_event("k", &asks(11, "q3", "AskUserQuestion"), t0), None);
    assert_eq!(
        dots.host_event(&upsert(chat("k", "kept", RequiresAction, 1, 11)), t0),
        note("k", "oslo", NotifyKind::NeedsYou, "AskUserQuestion", "q3")
    );
}

/// Chief answers the questions of a Claude agent only (5.3): the same tool
/// asked by an agent of another kind is the owner's, at "Chief steers" too.
/// The kind of an entry comes with the snapshot and with `agent_upserted`.
#[test]
fn e3004_a_question_that_chief_may_not_answer_notifies_as_before() {
    let acp = pb::Agent {
        agent_id: "acp".into(),
        kind: pb::AgentKind::Acp as i32,
        ..Default::default()
    };
    let of = |chat_id: &str, agent: &str, state: pb::SessionState, pending: u32, last_seq: u64| pb::Chat {
        agent: agent.into(),
        ..chat(chat_id, "steered", state, pending, last_seq)
    };
    let snapshot = pb::HostSnapshot {
        workspaces: vec![workspace("steered", "beijing", pb::WorkspaceLevel::ChiefSteers)],
        chats: vec![of("a", "acp", Idle, 0, 10), of("n", "new", Idle, 0, 10)],
        agents: vec![acp],
        ..Default::default()
    };
    let mut dots = HostDots::new(&snapshot);
    let t0 = Instant::now();
    assert_eq!(dots.host_event(&upsert(of("a", "acp", Running, 0, 10)), t0), None);
    assert_eq!(dots.session_event("a", &asks(11, "q1", "AskUserQuestion"), t0), None);
    assert_eq!(
        dots.host_event(&upsert(of("a", "acp", RequiresAction, 1, 11)), t0),
        note("a", "beijing", NotifyKind::NeedsYou, "AskUserQuestion", "q1")
    );
    // An entry that the snapshot did not have is read as Claude's, until
    // its kind comes.
    let added = pb::Agent {
        agent_id: "new".into(),
        kind: pb::AgentKind::Codex as i32,
        ..Default::default()
    };
    assert_eq!(dots.host_event(&Event::AgentUpserted(added), t0), None);
    assert_eq!(dots.host_event(&upsert(of("n", "new", Running, 0, 10)), t0), None);
    assert_eq!(dots.session_event("n", &asks(11, "q2", "ExitPlanMode"), t0), None);
    assert_eq!(
        dots.host_event(&upsert(of("n", "new", RequiresAction, 1, 11)), t0),
        note("n", "beijing", NotifyKind::NeedsYou, "ExitPlanMode", "q2")
    );
    // Removed, it is Claude's again: its next question waits for Chief.
    let later = t0 + NOTIFY_MIN_GAP;
    let gone = Event::AgentRemoved(pb::Removed { id: "new".into() });
    assert_eq!(dots.host_event(&gone, later), None);
    assert_eq!(dots.session_event("n", &resolved(12, "q2"), later), None);
    assert_eq!(dots.host_event(&upsert(of("n", "new", Running, 0, 12)), later), None);
    assert_eq!(dots.session_event("n", &asks(13, "q3", "ExitPlanMode"), later), None);
    assert_eq!(dots.host_event(&upsert(of("n", "new", RequiresAction, 1, 13)), later), None);
}

#[test]
fn e3004_the_owner_takes_a_workspace_back_and_its_turns_notify_again() {
    let (mut dots, t0) = host();
    assert_eq!(turn(&mut dots, "s", "steered", 10, pb::TurnStatus::Completed, t0), None);
    // The owner takes it back: its level comes with the workspace.
    let back = Event::WorkspaceUpserted(workspace("steered", "beijing", pb::WorkspaceLevel::YouSteer));
    assert_eq!(dots.host_event(&back, t0), None);
    assert_eq!(
        turn(&mut dots, "s", "steered", 12, pb::TurnStatus::Completed, t0),
        note("s", "beijing", NotifyKind::Finished, "", "")
    );
    // And hands the other one over: it goes silent.
    let handed = Event::WorkspaceUpserted(workspace("kept", "oslo", pb::WorkspaceLevel::ChiefSteers));
    assert_eq!(dots.host_event(&handed, t0), None);
    assert_eq!(turn(&mut dots, "k", "kept", 10, pb::TurnStatus::Completed, t0), None);
    // "Chief drafts" is not handed over: its turns notify.
    let drafts = Event::WorkspaceUpserted(workspace("kept", "oslo", pb::WorkspaceLevel::ChiefDrafts));
    assert_eq!(dots.host_event(&drafts, t0), None);
    let later = t0 + NOTIFY_MIN_GAP;
    assert_eq!(
        turn(&mut dots, "k", "kept", 12, pb::TurnStatus::Failed, later),
        note("k", "oslo", NotifyKind::Failed, "", "")
    );
}

#[test]
fn e3004_an_item_of_chief_notifies_the_phone_with_its_title() {
    let (mut dots, t0) = host();
    let question = item("i1", "Which color for the button?", pb::ChiefItemKind::Question);
    let told = dots.host_event(&Event::ChiefItemUpserted(question.clone()), t0);
    assert_eq!(told, note("thread", "Which color for the button?", NotifyKind::NeedsYou, "", ""));
    // The push of part 7: the title of the item, "Needs you", and the chat
    // of the thread for the phone to open. Nothing of the body.
    let body: serde_json::Value = serde_json::from_str(&payload("host-1", &told.expect("a notification"))).expect("JSON");
    assert_eq!(
        body,
        serde_json::json!({
            "aps": {
                "alert": { "title": "Which color for the button?", "body": "Needs you" },
                "sound": "default",
                "thread-id": "thread",
            },
            "pw": { "v": 1, "h": "host-1", "c": "thread", "k": "needsYou" },
        })
    );
    // Published again while it is open (a result whose body was replaced): once is enough.
    assert_eq!(
        dots.host_event(&Event::ChiefItemUpserted(question.clone()), t0 + NOTIFY_MIN_GAP),
        None
    );
    // Its answer is no notification, and forgets it.
    let answered = pb::ChiefItem {
        choice_id: "1".into(),
        answered_ms: 9_000,
        ..question.clone()
    };
    assert_eq!(dots.host_event(&Event::ChiefItemUpserted(answered), t0 + NOTIFY_MIN_GAP), None);

    // A result, of a workspace whose turns were silent: the name of the
    // workspace is its title.
    let later = t0 + NOTIFY_MIN_GAP * 2;
    assert_eq!(turn(&mut dots, "s", "steered", 10, pb::TurnStatus::Completed, later), None);
    let result = item("i2", "beijing", pb::ChiefItemKind::Result);
    assert_eq!(
        dots.host_event(&Event::ChiefItemUpserted(result), later),
        note("thread", "beijing", NotifyKind::NeedsYou, "", "")
    );
    // An item of a thread that is not known has no chat to open.
    let lost = pb::ChiefItem {
        thread_id: "gone".into(),
        ..item("i3", "Lost", pb::ChiefItemKind::Question)
    };
    assert_eq!(dots.host_event(&Event::ChiefItemUpserted(lost), later + NOTIFY_MIN_GAP), None);
}

#[test]
fn e3004_the_items_that_are_open_at_a_start_notify_nobody() {
    let old = item("i1", "Which color?", pb::ChiefItemKind::Question);
    let snapshot = pb::HostSnapshot {
        workspaces: vec![workspace("home", "Chief", pb::WorkspaceLevel::YouSteer)],
        chats: vec![chat("thread", "home", Idle, 0, 10)],
        chief_items: vec![old.clone()],
        ..Default::default()
    };
    let mut dots = HostDots::new(&snapshot);
    let t0 = Instant::now();
    // As a chat at a start: what was open before has no "before".
    assert_eq!(dots.host_event(&Event::ChiefItemUpserted(old), t0), None);
    let new = item("i2", "Which size?", pb::ChiefItemKind::Question);
    assert_eq!(
        dots.host_event(&Event::ChiefItemUpserted(new), t0),
        note("thread", "Which size?", NotifyKind::NeedsYou, "", "")
    );
}
