//! Card E707a. The host dot of a chat and the rule of a notification
//! (CONTRACTS-7.md 7.1), and the task that follows the chats of the engine
//! and hands each notification to `push_rows::deliver` (7.3).
//!
//! The rule is the one of `NotifyRule.notifications` in BastionKit
//! (CONTRACTS-6.md 8): `tests/fixtures/notify/rule.json` holds its table, and
//! `e707a_rule_vectors` runs `rule` over it, as `a31_rule_vectors` runs the
//! Swift rule. Time comes in as an `Instant` that the caller reads, so a test
//! moves it.

use std::collections::{HashMap, HashSet, VecDeque};
use std::future::Future;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, Instant};

use tokio::sync::{broadcast, mpsc};
use tokio::task::{AbortHandle, JoinSet};

use bastion_agent::decode::AgentKind;
use bastion_core::limits::{APNS_TIMEOUT, CHIEF_QUESTION_WAIT, NOTIFY_MIN_GAP, SESSION_SUBSCRIBER_QUEUE};
use bastion_net::devices::DeviceStore;
use bastion_protocol::pb;
use bastion_protocol::pb::agent_event::Body as EventBody;
use bastion_protocol::pb::host_event::Event;

use crate::apns::{ApnsSender, ApnsUrls};
use crate::engine::Engine;
use crate::push_rows::{Push, PushAnswer, PushError, PushSender};

/// The dot of a chat, as `AgentDot` of BastionKit names it. The host gives
/// only the first four (7.1: "else `unread`"); `Idle` is here for the table
/// of the rule, which the phone and the Mac share.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Dot {
    NeedsYou,
    Working,
    Error,
    Unread,
    Idle,
}

impl Dot {
    /// The name of `AgentDot` and of `rule.json`: `needsYou`, `working`,
    /// `error`, `unread`, `idle`.
    pub fn name(self) -> &'static str {
        match self {
            Dot::NeedsYou => "needsYou",
            Dot::Working => "working",
            Dot::Error => "error",
            Dot::Unread => "unread",
            Dot::Idle => "idle",
        }
    }

    /// The dot of a name of `name`. Any other text: `None`.
    pub fn from_name(name: &str) -> Option<Dot> {
        Some(match name {
            "needsYou" => Dot::NeedsYou,
            "working" => Dot::Working,
            "error" => Dot::Error,
            "unread" => Dot::Unread,
            "idle" => Dot::Idle,
            _ => return None,
        })
    }
}

/// The kind of a notification (7.3: `k` of the payload, and the second half
/// of `apns-collapse-id`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum NotifyKind {
    NeedsYou,
    Finished,
    Failed,
}

impl NotifyKind {
    /// `needsYou`, `finished` or `failed`: the name of `ChatNotification.Kind`
    /// and of `rule.json`.
    pub fn name(self) -> &'static str {
        match self {
            NotifyKind::NeedsYou => "needsYou",
            NotifyKind::Finished => "finished",
            NotifyKind::Failed => "failed",
        }
    }

    /// The kind of a name of `name`. Any other text: `None`.
    pub fn from_name(name: &str) -> Option<NotifyKind> {
        Some(match name {
            "needsYou" => NotifyKind::NeedsYou,
            "finished" => NotifyKind::Finished,
            "failed" => NotifyKind::Failed,
            _ => return None,
        })
    }
}

/// One notification of the host for one chat: what `push_rows` needs to
/// choose the devices and to make the payload of 7.3, and nothing more.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Notification {
    pub chat_id: String,
    /// The name of the workspace of the chat as the host knows it. Empty
    /// when it has none yet (the payload then says "New workspace").
    pub workspace_name: String,
    pub kind: NotifyKind,
    /// `NeedsYou` only: the `tool_name` of the oldest approval that waits.
    /// Empty when none waits (a limit, or `REQUIRES_ACTION` with no request
    /// known yet) and for the other kinds. In a workspace at "Chief steers",
    /// the oldest one that the owner answers: a question that Chief answers
    /// is not his until it waited `CHIEF_QUESTION_WAIT` (CONTRACTS-30.md
    /// section 7 rule 6).
    pub tool_name: String,
    /// `NeedsYou` only: the `request_id` of that same oldest approval, when
    /// it offers `DENY` (`APPROVAL_OPTION_DENY` in `options`, or a choice
    /// whose kind is `APPROVAL_OPTION_DENY`). Empty otherwise. The payload
    /// then gets `category` `PW_DENY_ONLY` and `r` (7.3).
    pub deny_request_id: String,
}

/// The host dot of one chat (7.1): `NeedsYou` when `pending_approvals` is
/// above 0 or the state is `REQUIRES_ACTION` or `LIMIT_WAIT`; else
/// `Working` for `STARTING`, `RUNNING` or `COMPACTING`; else `Error` when
/// `last_turn_failed` (the last `turn_completed` of the chat had the status
/// `FAILED`, which is also what the engine writes when the process ended
/// inside a turn); else `Unread`. Never `Idle`.
pub fn host_dot(chat: &pb::Chat, last_turn_failed: bool) -> Dot {
    use pb::SessionState as S;
    let state = chat.state;
    if chat.pending_approvals > 0 || state == S::RequiresAction as i32 || state == S::LimitWait as i32 {
        Dot::NeedsYou
    } else if state == S::Starting as i32 || state == S::Running as i32 || state == S::Compacting as i32 {
        Dot::Working
    } else if last_turn_failed {
        Dot::Error
    } else {
        Dot::Unread
    }
}

/// The rule of 7.1 for one chat, the same as `NotifyRule.notifications`
/// (CONTRACTS-6.md 8) with no title and no body:
///
/// 1. `before` is `None` (no "before": the first state after a start, or a
///    chat that was not known): none.
/// 2. `before` equal to `after`: none.
/// 3. `on_screen` and `active` both true (the owner looks at it): none.
/// 4. `gap_ok` false (a notification for this chat less than
///    `NOTIFY_MIN_GAP` ago): none.
/// 5. To `NeedsYou` from any other dot: `NeedsYou`. From `Working` to
///    `Unread`: `Finished`. From `Working` to `Error`: `Failed`. Any other
///    change: none.
///
/// Each row of `rule.json` is one call: `{before, after, on_screen, active,
/// gap_ok, expect}`.
pub fn rule(before: Option<Dot>, after: Dot, on_screen: bool, active: bool, gap_ok: bool) -> Option<NotifyKind> {
    let before = before?;
    if before == after {
        return None;
    }
    if on_screen && active {
        return None;
    }
    if !gap_ok {
        return None;
    }
    match after {
        Dot::NeedsYou => Some(NotifyKind::NeedsYou),
        Dot::Unread if before == Dot::Working => Some(NotifyKind::Finished),
        Dot::Error if before == Dot::Working => Some(NotifyKind::Failed),
        _ => None,
    }
}

/// One approval that waits, in the order in which it was requested (7.3:
/// the oldest one is the one that a `needsYou` names).
struct Approval {
    tool_name: String,
    request_id: String,
    deny: bool,
    /// Part 30 (CONTRACTS-30.md section 7 rule 6): `CHIEF_QUESTION_WAIT`
    /// after it was asked. From then on a question that Chief may answer is
    /// the owner's too.
    owners_from: Instant,
}

/// True when the request offers `DENY`, in `options` or as a choice kind
/// (7.3).
fn offers_deny(request: &pb::ApprovalRequested) -> bool {
    let deny = pb::ApprovalOption::Deny as i32;
    request.options.contains(&deny) || request.choices.iter().any(|choice| choice.kind == deny)
}

/// One approval of a `session_reset` or an `approval_requested` event,
/// which is the owner's from `owners_from` when Chief may answer it.
fn waiting_approval(event: &pb::AgentEvent, owners_from: Instant) -> Option<Approval> {
    match &event.body {
        Some(EventBody::ApprovalRequested(request)) => Some(Approval {
            tool_name: request.tool_name.clone(),
            request_id: request.request_id.clone(),
            deny: offers_deny(request),
            owners_from,
        }),
        _ => None,
    }
}

/// The upserts of one chat that wait for their session events, and the ends
/// of turns that `HostDots` remembers for upserts that come late, at most
/// this many each. The `host` stream runs ahead of a `session:` stream by a
/// few upserts for each turn (start, approvals, end), so 64 holds many whole
/// turns; past it the oldest upsert is folded into the dot at once (it moves
/// the dot and gives no notification, as it would when a newer one waits),
/// and the oldest end becomes the mark of the turns before.
const WAITING_UPSERTS_MAX: usize = 64;

/// What `HostDots` keeps of one chat.
#[derive(Default)]
struct ChatDot {
    /// `None`: the chat is not known yet, so it has no "before".
    dot: Option<Dot>,
    /// The workspace of the chat, from its last upsert (7.1 rule 4).
    workspace_id: String,
    /// The failed mark of the turns before the oldest of `ends`.
    failed: bool,
    /// The ends of turns that the session stream gave, oldest first: the
    /// `seq` of the event, whether it was a failure (a `FAILED` turn, or
    /// an agent that ended before its first turn completed), and whether a
    /// prompt of the engine (author `bastion`) started the turn. An upsert
    /// takes the marks of the last end at or below its `last_seq`, so an
    /// upsert that is read after the session events of a later turn still
    /// gets the marks of its own turn.
    ends: VecDeque<(u64, bool, bool)>,
    /// Part 30: a prompt of the engine (author `bastion`: in a thread of
    /// Chief, a wake) started the turn that runs.
    by_engine: bool,
    /// A process of the agent started and no turn of it completed yet
    /// (7.1 rule 2).
    fresh: bool,
    /// The approvals that wait, in their order.
    approvals: Vec<Approval>,
    /// The highest `seq` given by `session_event` or `session_reset`, or the
    /// `last_seq` that `new` gave the chat.
    seen_seq: u64,
    /// The upserts whose `last_seq` is ahead of `seen_seq`, in the order of
    /// the `host` stream.
    waiting: VecDeque<pb::Chat>,
    /// When the chat got its last notification.
    last_notify: Option<Instant>,
    /// The `last_notify` before that one, for `not_shown`.
    gap_before: Option<Instant>,
    /// A change to `NeedsYou` fell inside the gap: when to look again
    /// (7.1 rule 1).
    due: Option<Instant>,
    /// Part 30 (CONTRACTS-30.md section 7 rule 6): the ID and title of an
    /// item of this thread of Chief whose notification fell inside the gap. It
    /// goes at `due`; a newer one takes its place.
    item: Option<(String, String)>,
    /// Part 30: the agent entry of the chat, from its last upsert: its kind
    /// says which requests are questions that Chief may answer (5.3).
    agent: String,
    /// Part 30 (CONTRACTS-30.md section 7 rule 6): the chat needs an answer,
    /// but only to questions that Chief answers and that have not waited
    /// `CHIEF_QUESTION_WAIT` yet: its dot is `Working`.
    held: bool,
    /// The upsert that gave the dot, or the chat of the snapshot: the chat
    /// takes it again when what it waits for changes with no new upsert (a
    /// question that waited long enough, a workspace taken back from Chief,
    /// the approvals of a reset).
    last: Option<pb::Chat>,
}

impl ChatDot {
    /// The first state of a chat of a snapshot: its dot, and its session
    /// stream seen up to its `last_seq`.
    fn first(chat: &pb::Chat) -> ChatDot {
        ChatDot {
            dot: Some(host_dot(chat, false)),
            workspace_id: chat.workspace_id.clone(),
            agent: chat.agent.clone(),
            fresh: chat.state == pb::SessionState::Starting as i32,
            seen_seq: chat.last_seq,
            last: Some(chat.clone()),
            ..Default::default()
        }
    }

    /// Part 30: while the chat waits for Chief, when its oldest question
    /// becomes the owner's too (CONTRACTS-30.md section 7 rule 6). `None`
    /// while an upsert waits: that one moves the chat first.
    fn owners_from(&self) -> Option<Instant> {
        if !self.held || !self.waiting.is_empty() {
            return None;
        }
        self.approvals.iter().map(|approval| approval.owners_from).min()
    }

    /// The failed mark for an upsert at `seq`.
    fn failed_at(&self, seq: u64) -> bool {
        self.ends
            .iter()
            .rev()
            .find(|(end, _, _)| *end <= seq)
            .map_or(self.failed, |(_, failed, _)| *failed)
    }

    /// Part 30: true when a prompt of the engine started the turn whose end
    /// an upsert at `seq` shows.
    fn by_engine_at(&self, seq: u64) -> bool {
        self.ends
            .iter()
            .rev()
            .find(|(end, _, _)| *end <= seq)
            .is_some_and(|(_, _, by_engine)| *by_engine)
    }

    /// One end of a turn at `seq`. An end that is not above the newest one
    /// is a repeat (a replay after a lag): `ends` stays sorted.
    fn end(&mut self, seq: u64, failed: bool) {
        if self.ends.back().is_some_and(|(last, _, _)| seq <= *last) {
            return;
        }
        self.ends.push_back((seq, failed, self.by_engine));
        if self.ends.len() > WAITING_UPSERTS_MAX
            && let Some((_, oldest, _)) = self.ends.pop_front()
        {
            self.failed = oldest;
        }
    }

    fn gap_ok(&self, now: Instant) -> bool {
        self.last_notify
            .is_none_or(|last| now.saturating_duration_since(last) >= NOTIFY_MIN_GAP)
    }
}

/// What `HostDots` keeps of one workspace.
struct WorkspaceView {
    name: String,
    /// Part 30: the threads of Chief are the chats of the workspace of a
    /// project with `chief` (`HostDots::chiefs`).
    project_id: String,
    /// Being archived, or archived (and so maybe being deleted): its chats
    /// send nothing (7.1 rule 4).
    closing: bool,
    /// Part 30 (CONTRACTS-30.md section 7 rule 6): at "Chief steers". The
    /// end of a turn of its chats sends nothing, nor a question of their
    /// agents that Chief answers: Chief hears of both, and brings the owner
    /// an item.
    steered: bool,
}

impl WorkspaceView {
    fn of(workspace: &pb::Workspace) -> WorkspaceView {
        use pb::WorkspaceState as W;
        WorkspaceView {
            name: workspace.name.clone(),
            project_id: workspace.project_id.clone(),
            closing: workspace.state == W::Archiving as i32 || workspace.state == W::Archived as i32,
            steered: crate::chief::level_of(workspace) == pb::WorkspaceLevel::ChiefSteers,
        }
    }
}

/// The view of the host of every chat (7.1): the dot of each chat, the
/// approvals that wait, the name of each workspace, and when each chat had
/// its last notification. It is fed what the engine makes, in the order in
/// which the engine makes it, and gives the notifications of the rule. The
/// host cannot know what the owner saw: `rule` is called with `on_screen`
/// and `active` false (the presence of 7.4 is applied by `push_rows`), and
/// `gap_ok` from the time of the last notification of the chat.
///
/// The rules decided after the check of E707a (7.1): a change to `NeedsYou`
/// that the gap hides is kept, and the task asks for it when the gap ends
/// (rule 1); a notification that `deliver` did not hand to any device does
/// not start the gap (rule 3, through the task); a chat of a workspace that
/// is being archived or is archived gives none (rule 4).
///
/// Part 30 (CONTRACTS-30.md section 7 rule 6): a chat of a workspace at
/// "Chief steers" gives no `Finished` and no `Failed`. Its agent waits for
/// Chief, not for the owner, while every request that waits is a question
/// that Chief may answer (`chief::is_question`, 5.3): for the phone the chat
/// is then `Working`. A permission, and a question that Chief may not
/// answer, give `NeedsYou` as before, and the notification names the oldest
/// of those. A question that Chief may answer and that still waits
/// `CHIEF_QUESTION_WAIT` after it was asked is the owner's too: the chat
/// gives the `NeedsYou` of any question then, once, with no new event (the
/// task wakes for it, as for the end of a gap). The wait counts from the
/// time of the request on the host's clock: a question that comes on the
/// session stream is asked as it comes, and one of a reset (a start of the
/// engine, a lag) was asked at its `ts_ms`. A workspace that the owner
/// takes back from Chief gives that `NeedsYou` at once. An item of Chief
/// that is new and open gives one `NeedsYou` for the chat of its thread,
/// with the title of the item in the place of the name of the workspace, by
/// the gap of that chat.
pub struct HostDots {
    chats: HashMap<String, ChatDot>,
    workspaces: HashMap<String, WorkspaceView>,
    /// The open items of Chief that are known: one that is published again
    /// (a result whose body was replaced) notifies no second time.
    items: HashSet<String>,
    /// Part 30: the kind of each agent entry, by its ID.
    agents: HashMap<String, AgentKind>,
    /// Part 30: the IDs of the projects with `chief` (Chief's own).
    chiefs: HashSet<String>,
    _private: (),
}

/// The IDs of Chief's projects among `projects`.
fn chief_projects(projects: &[pb::Project]) -> HashSet<String> {
    projects
        .iter()
        .filter(|project| project.chief)
        .map(|project| project.project_id.clone())
        .collect()
}

/// The kinds of the agent entries of a snapshot, by their IDs. An entry
/// with no kind is left out, and so read as Claude's (`HostDots::kind_of`).
fn agent_kinds(agents: &[pb::Agent]) -> HashMap<String, AgentKind> {
    let known = agents
        .iter()
        .filter_map(|agent| AgentKind::from_pb(agent.kind()).map(|kind| (agent.agent_id.clone(), kind)));
    known.collect()
}

impl HostDots {
    /// The first state: every chat and workspace of `snapshot` (the `host`
    /// snapshot that the task takes at the start). Each chat gets its host
    /// dot (with no failed turn known), and counts as seen on its session
    /// stream up to its `last_seq`. This state is the "before" of the next
    /// change; it gives no notification itself (7.1: "a start of the engine
    /// has no before").
    pub fn new(snapshot: &pb::HostSnapshot) -> HostDots {
        let workspaces = snapshot
            .workspaces
            .iter()
            .map(|workspace| (workspace.workspace_id.clone(), WorkspaceView::of(workspace)))
            .collect();
        let chats = snapshot
            .chats
            .iter()
            .map(|chat| (chat.chat_id.clone(), ChatDot::first(chat)))
            .collect();
        HostDots {
            chats,
            workspaces,
            // As the chats: what is open at the start has no before.
            items: snapshot.chief_items.iter().map(|item| item.item_id.clone()).collect(),
            agents: agent_kinds(&snapshot.agents),
            chiefs: chief_projects(&snapshot.projects),
            _private: (),
        }
    }

    /// One event of the `host` stream at `now`.
    ///
    /// - `chat_upserted`: when its `last_seq` is at most the highest `seq`
    ///   that `session_event` or `session_reset` gave for the chat (or
    ///   `new`), the chat takes its new dot now, and the answer is what
    ///   `rule` gives for the dot before and the new one. Else the chat
    ///   waits for its session events (the engine sends a `turn_completed`
    ///   on the session stream before the `chat_upserted` that follows it,
    ///   and the two streams are read apart): the upsert is kept, in order
    ///   behind the others that wait (at most `WAITING_UPSERTS_MAX`; past it
    ///   the oldest is folded into the dot), the answer is `None`, and the
    ///   `session_event` that reaches its `last_seq` applies it. Each kept
    ///   upsert moves the dot in its turn, so no passage through `Working`
    ///   is lost; one that is reached while a newer one still waits gives no
    ///   notification (the `host` stream already said that the chat moved
    ///   on), so of `Idle` then `Running` no "finished" comes. A chat that
    ///   was not known has no dot before: it gives none.
    /// - An upsert whose `last_seq` is below what the session stream gave
    ///   (it comes late) takes the failed mark of its own turn; and when its
    ///   dot is `NeedsYou` for an approval while the session stream says
    ///   that no approval waits any more, it is old news and is skipped.
    /// - `chat_removed`: the chat is forgotten.
    /// - `workspace_upserted`: the name, the state and the level of the
    ///   workspace, for later notifications. One that is no longer at "Chief
    ///   steers" makes each of its chats that waits for Chief due at `now`
    ///   (part 30). `workspace_removed`: forgotten.
    /// - `chief_item_upserted` (part 30): an open item that was not known
    ///   gives a `NeedsYou` for the chat of its thread, whose
    ///   `workspace_name` is the title of the item; inside the gap of that
    ///   chat it waits for the end of the gap, as a change to `NeedsYou`
    ///   does. An item that has its answer is forgotten.
    /// - `agent_upserted`, `agent_removed` (part 30): the kind of the entry,
    ///   for the questions that Chief may answer.
    /// - Any other event: `None`.
    ///
    /// A notification records `now` as the last of its chat: the next one
    /// for that chat needs `now + NOTIFY_MIN_GAP` (`gap_ok`). A change to
    /// `NeedsYou` that only the gap holds back waits for the end of the gap
    /// (7.1 rule 1). A chat of a workspace that is being archived or is
    /// archived gets no notification (7.1 rule 4); its dot still moves.
    pub fn host_event(&mut self, event: &Event, now: Instant) -> Option<Notification> {
        match event {
            Event::ChatUpserted(chat) => self.chat_upserted(chat, now),
            Event::ChatRemoved(removed) => {
                self.chats.remove(&removed.id);
                None
            }
            Event::WorkspaceUpserted(workspace) => {
                let view = WorkspaceView::of(workspace);
                // Part 30 (CONTRACTS-30.md section 7 rule 6): taken back
                // from Chief, a question that waits for him is the owner's
                // at once.
                if !view.steered {
                    let of_it = self.chats.values_mut().filter(|state| state.workspace_id == workspace.workspace_id);
                    for state in of_it.filter(|state| state.held) {
                        state.due = Some(now);
                    }
                }
                self.workspaces.insert(workspace.workspace_id.clone(), view);
                None
            }
            Event::WorkspaceRemoved(removed) => {
                self.workspaces.remove(&removed.id);
                None
            }
            Event::ChiefItemUpserted(item) => self.item_upserted(item, now),
            Event::AgentUpserted(agent) => {
                self.agents.remove(&agent.agent_id);
                self.agents.extend(agent_kinds(std::slice::from_ref(agent)));
                None
            }
            Event::AgentRemoved(removed) => {
                self.agents.remove(&removed.id);
                None
            }
            Event::ProjectUpserted(project) => {
                match project.chief {
                    true => self.chiefs.insert(project.project_id.clone()),
                    false => self.chiefs.remove(&project.project_id),
                };
                None
            }
            Event::ProjectRemoved(removed) => {
                self.chiefs.remove(&removed.id);
                None
            }
            _ => None,
        }
    }

    /// The reset of a subscription to `session:<chat_id>` (a first
    /// subscribe, or one again after a lag) at `now`: its
    /// `pending_approvals` become the approvals that wait, in their order.
    /// The highest seen `seq` becomes at least its `seq` and the `last_seq`
    /// of its `chat`: the live events come after that one, so an upsert that
    /// waits for an event of the lag (a "needs you" while the agent waits)
    /// is applied now, as in `session_event`. A chat that is not known (it
    /// was removed) is not made again: `None`.
    ///
    /// Part 30: a question of the reset is the owner's `CHIEF_QUESTION_WAIT`
    /// after its `ts_ms`, on the host's clock, so a start of the engine does
    /// not count its wait again from zero. A chat of a workspace at "Chief
    /// steers" (or one that waited for Chief) with no upsert waiting takes
    /// its last upsert again: the approvals of the reset say whether it
    /// waits for Chief, which the snapshot of a start could not say.
    pub fn session_reset(&mut self, chat_id: &str, reset: &pb::SessionReset, now: Instant) -> Option<Notification> {
        let steered = self.steered(&self.chats.get(chat_id)?.workspace_id);
        let state = self.chats.get_mut(chat_id)?;
        let position = reset.chat.as_ref().map_or(0, |chat| chat.last_seq);
        state.seen_seq = state.seen_seq.max(reset.seq).max(position);
        let wall = crate::engine::now_ms();
        let waiting = reset.pending_approvals.iter().filter_map(|event| {
            let age = Duration::from_millis(wall.saturating_sub(event.ts_ms));
            waiting_approval(event, now + CHIEF_QUESTION_WAIT.saturating_sub(age))
        });
        state.approvals = waiting.collect();
        if reset
            .chat
            .as_ref()
            .is_some_and(|chat| chat.state == pb::SessionState::Starting as i32)
        {
            state.fresh = true;
        }
        if state.waiting.is_empty()
            && (steered || state.held)
            && let Some(last) = state.last.clone()
        {
            return self.take(chat_id, &last, now, true);
        }
        self.reach(chat_id, now)
    }

    /// One event of `session:<chat_id>` at `now`. A stored event (`seq`
    /// above 0) raises the highest seen `seq`. `approval_requested` adds an
    /// approval that waits, at the end, asked at `now` (part 30: the owner's
    /// at `now + CHIEF_QUESTION_WAIT` when Chief may answer it);
    /// `approval_resolved` removes the one
    /// with its `request_id`; `turn_completed` sets the failed mark of the
    /// chat to `status == FAILED` (the mark is what `host_dot` gets). A
    /// `session_state` of `STARTING` starts a process; a `session_exited`
    /// of a process none of whose turns completed sets the failed mark too
    /// (7.1 rule 2: it did not start, or crashed, before its first turn).
    /// Then, when kept upserts of the chat are reached, they are applied as
    /// in `host_event`, and the notification of the last is the answer.
    /// Else `None`. A chat that is not known (it was removed) is not made
    /// again: `None`.
    pub fn session_event(&mut self, chat_id: &str, event: &pb::AgentEvent, now: Instant) -> Option<Notification> {
        let state = self.chats.get_mut(chat_id)?;
        if event.seq > 0 {
            state.seen_seq = state.seen_seq.max(event.seq);
        }
        match &event.body {
            Some(EventBody::ApprovalRequested(_)) => {
                if let Some(approval) = waiting_approval(event, now + CHIEF_QUESTION_WAIT) {
                    state.approvals.push(approval);
                }
            }
            Some(EventBody::ApprovalResolved(resolved)) => {
                state.approvals.retain(|approval| approval.request_id != resolved.request_id);
            }
            // Part 30: the prompt that a turn starts with, and who wrote it.
            Some(EventBody::Prompt(prompt)) if prompt.state == pb::PromptState::Delivered as i32 => {
                state.by_engine = prompt.author == crate::chief::AUTHOR_BASTION;
            }
            Some(EventBody::TurnCompleted(done)) => {
                state.fresh = false;
                state.end(event.seq, done.status == pb::TurnStatus::Failed as i32);
            }
            Some(EventBody::SessionState(changed)) if changed.state == pb::SessionState::Starting as i32 => {
                state.fresh = true;
            }
            Some(EventBody::SessionExited(_)) if state.fresh => {
                state.fresh = false;
                state.end(event.seq, true);
            }
            _ => {}
        }
        self.reach(chat_id, now)
    }

    /// The `host` stream lagged, and `snapshot` is that of a new
    /// subscription (8 of the check of E707a): the workspaces (and the
    /// agent entries, part 30) are those of the snapshot, a chat that is not
    /// in it is forgotten, a chat that is
    /// new gets its first state (no before), and each known chat takes the
    /// chat of the snapshot as an upsert. So what the streams said before
    /// (the approvals, the failed marks, the gap, a "needs you" that waits
    /// for the gap) stays, and a change that the lag hid gives its
    /// notification.
    fn resync(&mut self, snapshot: &pb::HostSnapshot, now: Instant) -> Vec<Notification> {
        self.workspaces = snapshot
            .workspaces
            .iter()
            .map(|workspace| (workspace.workspace_id.clone(), WorkspaceView::of(workspace)))
            .collect();
        self.agents = agent_kinds(&snapshot.agents);
        self.chiefs = chief_projects(&snapshot.projects);
        let kept: HashSet<&str> = snapshot.chats.iter().map(|chat| chat.chat_id.as_str()).collect();
        self.chats.retain(|chat_id, _| kept.contains(chat_id.as_str()));
        let mut notifications = Vec::new();
        for chat in &snapshot.chats {
            if self.chats.contains_key(&chat.chat_id) {
                notifications.extend(self.chat_upserted(chat, now));
            } else {
                self.chats.insert(chat.chat_id.clone(), ChatDot::first(chat));
            }
        }
        // Part 30: an item that the lag hid gives its notification, and one
        // that is no longer open is forgotten.
        let open: HashSet<&str> = snapshot.chief_items.iter().map(|item| item.item_id.as_str()).collect();
        self.items.retain(|item_id| open.contains(item_id.as_str()));
        for state in self.chats.values_mut() {
            if state.item.as_ref().is_some_and(|(id, _)| !open.contains(id.as_str())) {
                state.item = None;
                if state.dot != Some(Dot::NeedsYou) {
                    state.due = None;
                }
            }
        }
        for item in &snapshot.chief_items {
            notifications.extend(self.item_upserted(item, now));
        }
        notifications
    }

    /// When the task must look again at a chat whose change to `NeedsYou`,
    /// or whose item of Chief, fell inside the gap: the earliest such time,
    /// if any (7.1 rule 1). Part 30: or at a chat that waits for Chief, when
    /// its oldest question becomes the owner's.
    fn next_due(&self) -> Option<Instant> {
        let times = self
            .chats
            .values()
            .flat_map(|state| state.due.into_iter().chain(state.owners_from()));
        times.min()
    }

    /// At `now`, each chat whose gap ended with a change to `NeedsYou` kept:
    /// a `NeedsYou` notification when the chat still needs the owner (and
    /// its workspace is not being archived), else nothing. Part 30: a chat
    /// that waits for Chief takes its last upsert again at `now`, so a
    /// question that waited `CHIEF_QUESTION_WAIT`, or of a workspace taken
    /// back, gives the `NeedsYou` of any question. In the order of the chat
    /// IDs.
    fn due(&mut self, now: Instant) -> Vec<Notification> {
        let mut ready: Vec<String> = self
            .chats
            .iter()
            .filter(|(_, state)| state.due.into_iter().chain(state.owners_from()).any(|due| due <= now))
            .map(|(chat_id, _)| chat_id.clone())
            .collect();
        ready.sort_unstable();
        let mut notifications = Vec::new();
        for chat_id in ready {
            let held = self.chats.get(&chat_id).filter(|state| state.held && state.waiting.is_empty());
            if let Some(last) = held.and_then(|state| state.last.clone())
                && let Some(notification) = self.take(&chat_id, &last, now, true)
            {
                notifications.push(notification);
                continue;
            }
            let Some(state) = self.chats.get_mut(&chat_id) else {
                continue;
            };
            if !state.due.is_some_and(|due| due <= now) {
                continue;
            }
            state.due = None;
            // Part 30: an item that waited for the gap is the "needs you"
            // of its thread, only while still open.
            if let Some((item_id, title)) = state.item.take()
                && self.items.contains(&item_id)
            {
                notifications.extend(self.notify_item(&chat_id, title, now));
                continue;
            }
            let workspace_id = state.workspace_id.clone();
            if state.dot == Some(Dot::NeedsYou) && !self.closing(&workspace_id) {
                notifications.extend(self.notify(&chat_id, NotifyKind::NeedsYou, now));
            }
        }
        notifications
    }

    /// The notification of `chat_id` made at `at` was not handed to any
    /// device (`deliver` sent nothing: a device shows that chat in front,
    /// 7.3 rule 2): it does not start the gap (7.1 rule 3). The gap of the
    /// notification before counts again, and a "needs you" that waits for
    /// the gap waits for that one. A later notification of the chat
    /// (another `at`) changes nothing.
    fn not_shown(&mut self, chat_id: &str, at: Instant) {
        let Some(state) = self.chats.get_mut(chat_id) else {
            return;
        };
        if state.last_notify != Some(at) {
            return;
        }
        state.last_notify = state.gap_before.take();
        if state.due.is_some() {
            state.due = Some(state.last_notify.map_or(at, |last| last + NOTIFY_MIN_GAP));
        }
    }

    /// True when the workspace is being archived or is archived.
    fn closing(&self, workspace_id: &str) -> bool {
        self.workspaces.get(workspace_id).is_some_and(|workspace| workspace.closing)
    }

    /// True when the workspace is at "Chief steers" (part 30).
    fn steered(&self, workspace_id: &str) -> bool {
        self.workspaces.get(workspace_id).is_some_and(|workspace| workspace.steered)
    }

    /// True for the workspace of Chief's project: its chats are threads.
    fn holds_threads(&self, workspace_id: &str) -> bool {
        self.workspaces
            .get(workspace_id)
            .is_some_and(|workspace| self.chiefs.contains(&workspace.project_id))
    }

    /// The kind of an agent entry (part 30). One that is not known is
    /// Claude's, as `answer_question` reads it.
    fn kind_of(&self, agent: &str) -> AgentKind {
        self.agents.get(agent).copied().unwrap_or(AgentKind::Claude)
    }

    /// One `chief_item_upserted` (CONTRACTS-30.md section 7 rule 6). See
    /// `host_event`. The chat of the thread must be known: an item of a
    /// thread that is gone has no chat to open, and gives none.
    fn item_upserted(&mut self, item: &pb::ChiefItem, now: Instant) -> Option<Notification> {
        if item.answered_ms != 0 {
            self.items.remove(&item.item_id);
            if let Some(state) = self.chats.get_mut(&item.thread_id)
                && state.item.as_ref().is_some_and(|(id, _)| id == &item.item_id)
            {
                state.item = None;
                if state.dot != Some(Dot::NeedsYou) {
                    state.due = None;
                }
            }
            return None;
        }
        let state = self.chats.get_mut(&item.thread_id)?;
        if !self.items.insert(item.item_id.clone()) {
            return None;
        }
        if !state.gap_ok(now) {
            state.item = Some((item.item_id.clone(), item.title.clone()));
            state.due = state.last_notify.map(|last| last + NOTIFY_MIN_GAP);
            return None;
        }
        self.notify_item(&item.thread_id, item.title.clone(), now)
    }

    /// Records the notification of an item of Chief for the chat of its
    /// thread at `now`, and makes it: a `NeedsYou` with the title of the
    /// item, and no approval.
    fn notify_item(&mut self, chat_id: &str, title: String, now: Instant) -> Option<Notification> {
        let state = self.chats.get_mut(chat_id)?;
        state.gap_before = state.last_notify.replace(now);
        Some(Notification {
            chat_id: chat_id.to_string(),
            workspace_name: title,
            kind: NotifyKind::NeedsYou,
            tool_name: String::new(),
            deny_request_id: String::new(),
        })
    }

    /// One `chat_upserted`. See `host_event`.
    fn chat_upserted(&mut self, chat: &pb::Chat, now: Instant) -> Option<Notification> {
        let state = self.chats.entry(chat.chat_id.clone()).or_default();
        let folded = if state.waiting.len() >= WAITING_UPSERTS_MAX {
            state.waiting.pop_front()
        } else {
            None
        };
        state.waiting.push_back(chat.clone());
        if let Some(oldest) = folded {
            tracing::debug!(
                chat_id = chat.chat_id,
                "too many upserts wait for their session events: the oldest is folded"
            );
            self.take(&chat.chat_id, &oldest, now, false);
        }
        self.reach(&chat.chat_id, now)
    }

    /// Applies, in order, the kept upserts of `chat_id` that its session
    /// events reached. Only the last one, when no other waits behind it, may
    /// give a notification. See `session_event`.
    fn reach(&mut self, chat_id: &str, now: Instant) -> Option<Notification> {
        let mut answer = None;
        loop {
            let (chat, last) = {
                let state = self.chats.get_mut(chat_id)?;
                let seen = state.seen_seq;
                if !state.waiting.front().is_some_and(|front| front.last_seq <= seen) {
                    return answer;
                }
                let Some(chat) = state.waiting.pop_front() else {
                    return answer;
                };
                (chat, state.waiting.is_empty())
            };
            answer = self.take(chat_id, &chat, now, last);
        }
    }

    /// Takes the new dot of `chat`, and when `notify`, gives the rule answer
    /// and records the notification, or keeps a change to `NeedsYou` that
    /// the gap holds back. `chat_id` is known. A chat of a workspace at
    /// "Chief steers" gives no `Finished` and no `Failed`, and is `Working`
    /// while only questions that Chief answers wait, none of them for
    /// `CHIEF_QUESTION_WAIT` at `now` (part 30). Nor does a turn of a thread
    /// that a wake started: each one follows the end of a turn of such a
    /// workspace, and Chief brings the owner an item when he is needed.
    fn take(&mut self, chat_id: &str, chat: &pb::Chat, now: Instant, notify: bool) -> Option<Notification> {
        let closing = self.closing(&chat.workspace_id);
        let steered = self.steered(&chat.workspace_id);
        let thread = self.holds_threads(&chat.workspace_id);
        let agent_kind = self.kind_of(&chat.agent);
        let kind = {
            let state = self.chats.get_mut(chat_id)?;
            let late = chat.last_seq < state.seen_seq;
            let mut dot = host_dot(chat, state.failed_at(chat.last_seq));
            let limit_wait = chat.state == pb::SessionState::LimitWait as i32;
            let answered = dot == Dot::NeedsYou && state.approvals.is_empty() && !limit_wait;
            if late && answered {
                return None;
            }
            // Part 30 (CONTRACTS-30.md section 7 rule 6): the agent waits for
            // Chief, who answers its questions in the owner's place, until
            // one of them waited too long.
            let chiefs = |approval: &Approval| approval.owners_from > now && crate::chief::is_question(agent_kind, &approval.tool_name);
            state.held =
                steered && dot == Dot::NeedsYou && !limit_wait && !state.approvals.is_empty() && state.approvals.iter().all(chiefs);
            if state.held {
                dot = Dot::Working;
            }
            let before = state.dot;
            state.dot = Some(dot);
            state.workspace_id = chat.workspace_id.clone();
            state.agent = chat.agent.clone();
            state.last = Some(chat.clone());
            if !notify || closing {
                return None;
            }
            let woken = thread && state.by_engine_at(chat.last_seq);
            match rule(before, dot, false, false, state.gap_ok(now)) {
                // Part 30 (CONTRACTS-30.md section 7 rule 6): the end of a
                // turn of a workspace at "Chief steers", and of a wake that
                // it gave Chief, notifies nobody.
                Some(NotifyKind::Finished | NotifyKind::Failed) if steered || woken => return None,
                Some(kind) => kind,
                None => {
                    if rule(before, dot, false, false, true) == Some(NotifyKind::NeedsYou) {
                        state.due = state.last_notify.map(|last| last + NOTIFY_MIN_GAP);
                    }
                    return None;
                }
            }
        };
        self.notify(chat_id, kind, now)
    }

    /// Records a notification of `kind` for `chat_id` at `now` and makes
    /// it: a `NeedsYou` names the oldest approval that waits, and in a
    /// workspace at "Chief steers" the oldest one that is not a question
    /// that Chief answers, or that waited `CHIEF_QUESTION_WAIT` (part 30).
    fn notify(&mut self, chat_id: &str, kind: NotifyKind, now: Instant) -> Option<Notification> {
        let (steered, agent_kind) = {
            let state = self.chats.get(chat_id)?;
            (self.steered(&state.workspace_id), self.kind_of(&state.agent))
        };
        let state = self.chats.get_mut(chat_id)?;
        state.gap_before = state.last_notify.replace(now);
        state.due = None;
        state.item = None;
        let chiefs =
            |approval: &&Approval| steered && approval.owners_from > now && crate::chief::is_question(agent_kind, &approval.tool_name);
        let owners = state.approvals.iter().find(|approval| !chiefs(approval));
        let (tool_name, deny_request_id) = match owners {
            Some(approval) if kind == NotifyKind::NeedsYou => (
                approval.tool_name.clone(),
                if approval.deny {
                    approval.request_id.clone()
                } else {
                    String::new()
                },
            ),
            _ => (String::new(), String::new()),
        };
        let workspace_name = self
            .workspaces
            .get(&state.workspace_id)
            .map(|workspace| workspace.name.clone())
            .unwrap_or_default();
        Some(Notification {
            chat_id: chat_id.to_string(),
            workspace_name,
            kind,
            tool_name,
            deny_request_id,
        })
    }
}

/// One message of a follower of a `session:<chat_id>` stream to the task of
/// push.
enum SessionMessage {
    Reset { chat_id: String, reset: pb::SessionReset },
    Event { chat_id: String, event: pb::AgentEvent },
}

/// True for the events that set a turn mark of `HostDots`.
fn turn_mark(event: &pb::AgentEvent) -> bool {
    matches!(
        event.body,
        Some(EventBody::TurnCompleted(_) | EventBody::Prompt(_) | EventBody::SessionState(_) | EventBody::SessionExited(_))
    )
}

/// Follows `session:<chat_id>` and forwards its reset and its stored events
/// to the task of push; a transient event (`seq` 0) moves nothing of
/// `HostDots`, so it stays here. A lag is a new subscription with a reset,
/// never an end (7.1). The first `replay` is dropped at once: the reset
/// gives the approvals that wait and the position. After a lag the replay
/// gives the turn ends that the lag hid (not the approvals, which the reset
/// has), and they come before the reset. The handle ends the follower when
/// the chat is removed.
fn follow_chat(engine: &Engine, chat_id: &str, tx: &mpsc::Sender<SessionMessage>) -> AbortHandle {
    let engine = engine.clone();
    let chat_id = chat_id.to_string();
    let tx = tx.clone();
    let follower = tokio::spawn(async move {
        let mut lagged = false;
        loop {
            let subscription = match engine.watch_session(&chat_id, None, lagged).await {
                Ok(subscription) => subscription,
                Err(error) => {
                    tracing::warn!(%error, chat_id, "the session of a chat could not be watched for push");
                    return;
                }
            };
            let mut replay = subscription.replay;
            if lagged {
                // The lag hid turn ends and prompts: their marks must be
                // known before the reset raises the position past them.
                while let Some(stored) = replay.recv().await {
                    match stored {
                        Ok(event) if turn_mark(&event) => {
                            let message = SessionMessage::Event {
                                chat_id: chat_id.clone(),
                                event,
                            };
                            if tx.send(message).await.is_err() {
                                return;
                            }
                        }
                        Ok(_) => {}
                        Err(error) => {
                            tracing::warn!(%error, chat_id, "the replay of a chat could not be read for push");
                            break;
                        }
                    }
                }
            }
            drop(replay);
            if let Some((_reason, reset)) = subscription.reset {
                let message = SessionMessage::Reset {
                    chat_id: chat_id.clone(),
                    reset,
                };
                if tx.send(message).await.is_err() {
                    return;
                }
            }
            let mut events = subscription.events;
            loop {
                match events.recv().await {
                    Ok(event) if event.seq == 0 => {}
                    Ok(event) => {
                        let message = SessionMessage::Event {
                            chat_id: chat_id.clone(),
                            event,
                        };
                        if tx.send(message).await.is_err() {
                            return;
                        }
                    }
                    Err(broadcast::error::RecvError::Lagged(_)) => {
                        lagged = true;
                        break;
                    }
                    Err(broadcast::error::RecvError::Closed) => return,
                }
            }
        }
    });
    follower.abort_handle()
}

/// Follows `chat_id`, unless a follower of it runs. One that ended (its
/// `watch_session` failed, or the events of its chat closed) is replaced,
/// so a later event of the chat follows it again and its pushes go on.
fn follow(followers: &mut HashMap<String, AbortHandle>, engine: &Engine, chat_id: &str, tx: &mpsc::Sender<SessionMessage>) {
    if !followers.get(chat_id).is_some_and(|follower| !follower.is_finished()) {
        followers.insert(chat_id.to_string(), follow_chat(engine, chat_id, tx));
    }
}

/// The sender of the engine, seen by `deliver`, that remembers whether
/// Apple took a push of this notification (the sender answered `Sent`).
/// A notification that no device was shown, for any reason (a device shows
/// the chat in front, no row, every device in its own gap, or every send
/// failed), does not start the gap (7.1 rule 3, and the lead's reading of
/// it in the notes of the second round of E707b, point 4).
struct Counted<'a, S> {
    sender: &'a S,
    sent: AtomicBool,
}

impl<S: PushSender> PushSender for Counted<'_, S> {
    async fn send(&self, push: Push) -> Result<PushAnswer, PushError> {
        let answer = self.sender.send(push).await;
        if answer == Ok(PushAnswer::Sent) {
            self.sent.store(true, Ordering::SeqCst);
        }
        answer
    }
}

/// One notification made at `at` to `push_rows::deliver` through `Counted`:
/// true when Apple took a push of it. `deliver` takes `at` as its `now`, so
/// the gap of the chat (`HostDots`) and the gap of each device run on one
/// clock (the notes of the second round of E707b, point 1): a delivery that
/// runs late never makes a held "needs you" fall inside the gap of a device.
async fn deliver_counted<S: PushSender>(
    sender: &S,
    state: &crate::push_rows::PushState,
    store: &bastion_store::SharedStore,
    devices: &DeviceStore,
    host_id: &str,
    notification: &Notification,
    at: Instant,
) -> bool {
    let counted = Counted {
        sender,
        sent: AtomicBool::new(false),
    };
    crate::push_rows::deliver(&counted, state, store, devices, host_id, notification, at).await;
    counted.sent.load(Ordering::SeqCst)
}

/// `Inner::push_watches_host` is true while the task holds its
/// subscription to the `host` stream, and false again when the watch ends
/// by any path: a return, an abort or a panic.
struct HostWatch<'a>(&'a AtomicBool);

impl<'a> HostWatch<'a> {
    fn hold(flag: &'a AtomicBool) -> HostWatch<'a> {
        flag.store(true, Ordering::SeqCst);
        HostWatch(flag)
    }
}

impl Drop for HostWatch<'_> {
    fn drop(&mut self) {
        self.0.store(false, Ordering::SeqCst);
    }
}

/// The clock of the task of push: what `HostDots` gets as `now`, and the
/// wait for the end of a gap (7.1 rule 1). The engine's is the clock of the
/// system; a test gives one that it moves, so the task has no wait of its
/// own that a test cannot drive.
trait Clock: Send + Sync {
    fn now(&self) -> Instant;
    /// Ends when the clock is at `at` or later.
    fn sleep_until(&self, at: Instant) -> impl Future<Output = ()> + Send;
}

/// The clock of the system.
struct SystemClock;

impl Clock for SystemClock {
    fn now(&self) -> Instant {
        Instant::now()
    }

    fn sleep_until(&self, at: Instant) -> impl Future<Output = ()> + Send {
        tokio::time::sleep_until(tokio::time::Instant::from_std(at))
    }
}

/// Waits until `due` on `clock`; with none, for ever.
async fn wait_until<C: Clock>(clock: &C, due: Option<Instant>) {
    match due {
        Some(due) => clock.sleep_until(due).await,
        None => std::future::pending().await,
    }
}

/// What a delivery task gives back: the chat, the time of its notification,
/// and whether a push was handed to the sender.
type Delivered = (String, Instant, bool);

/// Hands one notification made at `at` to `deliver`, with that `at`, on its
/// own task (7.3), so a slow `curl` never holds the stream.
fn hand<D, F>(deliver: &D, deliveries: &mut JoinSet<Delivered>, notification: Notification, at: Instant)
where
    D: Fn(Notification, Instant) -> F,
    F: Future<Output = bool> + Send + 'static,
{
    let chat_id = notification.chat_id.clone();
    let delivery = deliver(notification, at);
    deliveries.spawn(async move { (chat_id, at, delivery.await) });
}

/// Starts push (7.3) beside the engine, and returns at once. Called once by
/// `Engine::start_with`, after the engine is set above the registry. A hook
/// of the start (CONTRACTS-7.md 15.2): until card E707a it does nothing.
///
/// It spawns one task and does nothing else on the caller's path, so no
/// fault of push ever stops a start; a panic in the task ends that task
/// only. The task:
///
/// 1. Makes the sender: `ApnsSender::new(ApnsUrls::apple(), <state
///    folder>, "/usr/bin/curl", APNS_TIMEOUT)`, puts it into the slot of
///    the engine (`Inner::apns`) first, and only then calls its `load_key`
///    on a blocking thread (the info line "Push is off: no key of Apple."
///    comes from there). In this order a `set_push_key` that comes at any
///    time is never lost: before the slot is set, this `load_key` reads the
///    new files; after, `set_push_key` finds the sender and calls `load_key`
///    again (7.5).
/// 2. Subscribes to the `host` stream (`Registry::subscribe_host`), sets
///    `Inner::push_watches_host` to true while it holds that subscription,
///    makes `HostDots::new` of its snapshot, and for each chat follows
///    `session:<chat_id>` through the engine's `watch_session` (with no
///    position: a reset first), feeding `session_reset` and
///    `session_event`, and the host events to `host_event`, with
///    `Instant::now()`. It drops the `replay` receiver of a first
///    subscription at once (the reset gives the approvals that wait and the
///    position); after a lag it forwards the turn ends of the replay first.
///    A lag of a stream is a new subscription and a reset, never an end of
///    the task.
/// 3. Hands each notification to `push_rows::deliver`, with the push state
///    of the engine, the store, the devices file and the host ID, on its own
///    task, so a slow `curl` never holds the stream. When that task ends
///    with a panic, the task of push logs it with its cause and clears the
///    poison of the store lock (`SharedStore::clear_poison`; see
///    `Engine::push_command` for why that is sound).
///
/// The task of push is no viewer (S7d read every caller of `watch_session`
/// and of the counts of subscribers):
///
/// - `watch_session` takes the chat lock for a moment, reads the store and
///   subscribes to the broadcast of the chat's events. Nothing in the engine
///   reads how many subscribe to that broadcast. The idle stop of an agent
///   (`chats::idle_watcher`) looks at the queue and the idle time of the
///   process only, so a follower never keeps an agent alive nor stops the
///   idle stop. The host has no "read" mark of a chat (unread is a dot of
///   the client), so a follower marks nothing as read.
/// - `subscribe_host` counts: `Registry::host_watchers` is the number of
///   its subscribers, and `ports::watch` scans the ports of every workspace
///   while it is above 0. So the task sets `Inner::push_watches_host`, and
///   `ports::watch` reads `Engine::host_clients`, which leaves the task of
///   push out. That is the seam that this card uses; it needs no change of
///   `ports.rs` or `engine.rs`.
///
/// The engine keeps the handle of that task in a second task, which waits
/// for its end: an end by a panic or an error is one `error` line with its
/// cause, saying that pushes are off until the engine starts again (an end
/// of the `host` stream is the engine's own stop, and says nothing).
pub fn start(engine: &Engine) {
    let (urls, curl) = apple();
    let task = tokio::spawn(push_task(engine.clone(), urls, curl));
    tokio::spawn(report_end(task));
}

/// Apple's two addresses and `/usr/bin/curl` (7.3). A test of this module
/// gives the fake's in their place, for the engines that it starts on its
/// own thread.
fn apple() -> (ApnsUrls, PathBuf) {
    #[cfg(test)]
    if let Some(given) = tests::APPLE.with(|given| given.borrow().clone()) {
        return given;
    }
    (ApnsUrls::apple(), PathBuf::from("/usr/bin/curl"))
}

/// Waits for the end of the task of push, and logs an end by a panic or an
/// error: from then on no push goes, and the owner learns why.
async fn report_end(task: tokio::task::JoinHandle<Result<(), String>>) {
    let cause = match task.await {
        Ok(Ok(())) => return,
        Ok(Err(cause)) => cause,
        Err(error) if error.is_cancelled() => return,
        Err(error) => error.to_string(),
    };
    tracing::error!(%cause, "push stopped: pushes are off until the engine starts again");
}

/// The body of the task of `start`. An `Err` is why it stopped.
async fn push_task(engine: Engine, urls: ApnsUrls, curl: PathBuf) -> Result<(), String> {
    // 1. The sender, into the slot first, then its key on a blocking thread.
    let sender = ApnsSender::new(urls, engine.paths().state(), curl, APNS_TIMEOUT);
    if engine.inner.apns.set(sender).is_err() {
        tracing::warn!("push was started twice: the sender of the first start stays");
    }
    let keyed = engine.clone();
    let loaded = tokio::task::spawn_blocking(move || {
        if let Some(sender) = keyed.inner.apns.get() {
            sender.load_key();
        }
    })
    .await;
    if let Err(error) = loaded {
        tracing::error!(%error, "the push key of Apple could not be read");
    }

    // The devices file, before the streams: when it cannot be read, push
    // stays off and the task never holds the `host` stream.
    let devices_file = engine.paths().devices_file();
    let devices = match tokio::task::spawn_blocking(move || DeviceStore::open(&devices_file)).await {
        Ok(Ok(devices)) => devices,
        Ok(Err(error)) => return Err(format!("the devices file could not be read: {error}")),
        Err(error) => return Err(format!("the devices file could not be read: {error}")),
    };

    // 2 and 3. The streams, and each notification to `deliver`.
    let deliverer = engine.clone();
    let deliver = move |notification: Notification, at: Instant| {
        let engine = deliverer.clone();
        let devices = devices.clone();
        async move {
            let Some(sender) = engine.inner.apns.get() else {
                return false;
            };
            let store = engine.inner.options.store.clone();
            let host_id = engine.registry().host_id();
            deliver_counted(sender, &engine.inner.push, &store, &devices, &host_id, &notification, at).await
        }
    };
    watch(&engine, &engine.inner.push_watches_host, &SystemClock, deliver).await;
    Ok(())
}

/// Steps 2 and 3 of `start`: follows the `host` stream and the session
/// stream of each chat into `HostDots`, wakes at the end of a gap that
/// holds a "needs you" back (7.1 rule 1), and hands each notification to
/// `deliver` with the time of the notification, whose future answers
/// whether Apple took a push of it (when not, the notification does not
/// start the gap, 7.1 rule 3).
/// `watching` is true while the subscription to the `host` stream is held.
/// `clock` gives every `now` and the wait for the end of a gap. A follower
/// of a chat that is removed ends; one that ended by itself starts again at
/// the next event of its chat (`follow`). It returns only when the `host`
/// stream closes.
async fn watch<C, D, F>(engine: &Engine, watching: &AtomicBool, clock: &C, deliver: D)
where
    C: Clock,
    D: Fn(Notification, Instant) -> F,
    F: Future<Output = bool> + Send + 'static,
{
    let host = engine.registry().subscribe_host();
    let _watching = HostWatch::hold(watching);
    let mut dots = HostDots::new(&host.snapshot);
    let (session_tx, mut session_rx) = mpsc::channel::<SessionMessage>(SESSION_SUBSCRIBER_QUEUE);
    let mut followers: HashMap<String, AbortHandle> = HashMap::new();
    for chat in &host.snapshot.chats {
        follow(&mut followers, engine, &chat.chat_id, &session_tx);
    }
    let mut host_events = host.events;
    let mut deliveries: JoinSet<Delivered> = JoinSet::new();
    loop {
        let due = dots.next_due();
        tokio::select! {
            received = host_events.recv() => match received {
                Ok((_seq, event)) => {
                    match &event {
                        Event::ChatUpserted(chat) => follow(&mut followers, engine, &chat.chat_id, &session_tx),
                        Event::ChatRemoved(removed) => {
                            if let Some(follower) = followers.remove(&removed.id) {
                                follower.abort();
                            }
                        }
                        _ => {}
                    }
                    let at = clock.now();
                    if let Some(notification) = dots.host_event(&event, at) {
                        hand(&deliver, &mut deliveries, notification, at);
                    }
                }
                Err(broadcast::error::RecvError::Lagged(_)) => {
                    let again = engine.registry().subscribe_host();
                    let kept: HashSet<&str> = again.snapshot.chats.iter().map(|chat| chat.chat_id.as_str()).collect();
                    followers.retain(|chat_id, follower| {
                        let keep = kept.contains(chat_id.as_str());
                        if !keep {
                            follower.abort();
                        }
                        keep
                    });
                    for chat in &again.snapshot.chats {
                        follow(&mut followers, engine, &chat.chat_id, &session_tx);
                    }
                    let at = clock.now();
                    for notification in dots.resync(&again.snapshot, at) {
                        hand(&deliver, &mut deliveries, notification, at);
                    }
                    host_events = again.events;
                }
                Err(broadcast::error::RecvError::Closed) => return,
            },
            message = session_rx.recv() => {
                let at = clock.now();
                let notification = match message {
                    Some(SessionMessage::Reset { chat_id, reset }) => dots.session_reset(&chat_id, &reset, at),
                    Some(SessionMessage::Event { chat_id, event }) => dots.session_event(&chat_id, &event, at),
                    None => None,
                };
                if let Some(notification) = notification {
                    hand(&deliver, &mut deliveries, notification, at);
                }
            }
            () = wait_until(clock, due) => {
                let at = clock.now();
                for notification in dots.due(at) {
                    hand(&deliver, &mut deliveries, notification, at);
                }
            }
            Some(joined) = deliveries.join_next(), if !deliveries.is_empty() => match joined {
                Ok((_, _, true)) => {}
                Ok((chat_id, at, false)) => dots.not_shown(&chat_id, at),
                // Logged with its cause there; nobody waits for an answer.
                Err(error) => {
                    engine.task_panicked("a delivery of push", error);
                }
            },
        }
    }
}

#[cfg(test)]
mod tests {
    use std::time::Duration;

    use super::*;

    fn snapshot(workspaces: Vec<pb::Workspace>, chats: Vec<pb::Chat>) -> pb::HostSnapshot {
        pb::HostSnapshot {
            workspaces,
            chats,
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

    fn chat(chat_id: &str, state: pb::SessionState, pending: u32, last_seq: u64) -> pb::Chat {
        pb::Chat {
            chat_id: chat_id.into(),
            workspace_id: "w".into(),
            state: state as i32,
            pending_approvals: pending,
            last_seq,
            ..Default::default()
        }
    }

    fn upsert(chat: pb::Chat) -> Event {
        Event::ChatUpserted(chat)
    }

    /// Every branch of the rule that refuses: no before, no change, the
    /// owner looks, and a gap that is not ok.
    #[test]
    fn e707a_rule_refusals() {
        assert_eq!(rule(None, Dot::NeedsYou, false, false, true), None);
        assert_eq!(rule(Some(Dot::Working), Dot::Working, false, false, true), None);
        assert_eq!(rule(Some(Dot::Working), Dot::NeedsYou, true, true, true), None);
        assert_eq!(
            rule(Some(Dot::Working), Dot::NeedsYou, true, false, true),
            Some(NotifyKind::NeedsYou)
        );
        assert_eq!(rule(Some(Dot::Working), Dot::NeedsYou, false, false, false), None);
        // A change that is neither to needsYou nor from working.
        assert_eq!(rule(Some(Dot::Error), Dot::Unread, false, false, true), None);
        assert_eq!(rule(Some(Dot::Unread), Dot::Error, false, false, true), None);
    }

    /// The rule at the three dots that it gives, and the text of a name.
    #[test]
    fn e707a_rule_gives_three_kinds() {
        assert_eq!(
            rule(Some(Dot::Working), Dot::NeedsYou, false, false, true),
            Some(NotifyKind::NeedsYou)
        );
        assert_eq!(
            rule(Some(Dot::Working), Dot::Unread, false, false, true),
            Some(NotifyKind::Finished)
        );
        assert_eq!(rule(Some(Dot::Working), Dot::Error, false, false, true), Some(NotifyKind::Failed));
    }

    /// `from_name` holds only the five names and the three names.
    #[test]
    fn e707a_names_reject_other_text() {
        for other in ["", "NeedsYou", "needsyou", "done", "idle ", "finished "] {
            assert_eq!(Dot::from_name(other), None, "{other:?}");
            assert_eq!(NotifyKind::from_name(other), None, "{other:?}");
        }
    }

    /// The limit `NOTIFY_MIN_GAP`: one millisecond before it no notification,
    /// at it and one millisecond after it one.
    #[test]
    fn e707a_gap_at_its_limit() {
        let t0 = Instant::now();
        let mut dots = HostDots::new(&snapshot(
            vec![workspace("w", "oslo")],
            vec![chat("c", pb::SessionState::Running, 0, 1)],
        ));
        assert_eq!(
            dots.host_event(&upsert(chat("c", pb::SessionState::RequiresAction, 0, 1)), t0),
            Some(Notification {
                chat_id: "c".into(),
                workspace_name: "oslo".into(),
                kind: NotifyKind::NeedsYou,
                tool_name: String::new(),
                deny_request_id: String::new(),
            })
        );
        assert_eq!(dots.host_event(&upsert(chat("c", pb::SessionState::Running, 0, 1)), t0), None);
        assert_eq!(
            dots.host_event(
                &upsert(chat("c", pb::SessionState::RequiresAction, 0, 1)),
                t0 + NOTIFY_MIN_GAP - Duration::from_millis(1)
            ),
            None
        );
        assert_eq!(dots.host_event(&upsert(chat("c", pb::SessionState::Running, 0, 1)), t0), None);
        assert_eq!(
            dots.host_event(&upsert(chat("c", pb::SessionState::RequiresAction, 0, 1)), t0 + NOTIFY_MIN_GAP),
            Some(Notification {
                chat_id: "c".into(),
                workspace_name: "oslo".into(),
                kind: NotifyKind::NeedsYou,
                tool_name: String::new(),
                deny_request_id: String::new(),
            })
        );
        assert_eq!(dots.host_event(&upsert(chat("c", pb::SessionState::Running, 0, 1)), t0), None);
        assert_eq!(
            dots.host_event(
                &upsert(chat("c", pb::SessionState::RequiresAction, 0, 1)),
                t0 + NOTIFY_MIN_GAP * 2 + Duration::from_millis(1)
            ),
            Some(Notification {
                chat_id: "c".into(),
                workspace_name: "oslo".into(),
                kind: NotifyKind::NeedsYou,
                tool_name: String::new(),
                deny_request_id: String::new(),
            })
        );
    }

    /// A `needsYou` from an approval whose only DENY is a choice kind names
    /// the request; a missing workspace name stays empty.
    #[test]
    fn e707a_needs_you_from_a_choice_deny() {
        let t0 = Instant::now();
        let mut dots = HostDots::new(&snapshot(
            vec![workspace("w", "rome")],
            vec![chat("c", pb::SessionState::Running, 0, 1)],
        ));
        let approval = pb::AgentEvent {
            seq: 2,
            body: Some(EventBody::ApprovalRequested(pb::ApprovalRequested {
                request_id: "req-1".into(),
                tool_name: "Bash".into(),
                options: vec![pb::ApprovalOption::AllowOnce as i32],
                choices: vec![pb::ApprovalChoice {
                    id: "c0".into(),
                    label: "Deny".into(),
                    kind: pb::ApprovalOption::Deny as i32,
                }],
                ..Default::default()
            })),
            ..Default::default()
        };
        assert_eq!(dots.session_event("c", &approval, t0), None);
        assert_eq!(
            dots.host_event(&upsert(chat("c", pb::SessionState::RequiresAction, 1, 2)), t0),
            Some(Notification {
                chat_id: "c".into(),
                workspace_name: "rome".into(),
                kind: NotifyKind::NeedsYou,
                tool_name: "Bash".into(),
                deny_request_id: "req-1".into(),
            })
        );
        // A chat whose state ends its work gives "finished" with no approval.
        assert_eq!(dots.host_event(&upsert(chat("c", pb::SessionState::Running, 0, 2)), t0), None);
        assert_eq!(
            dots.host_event(&upsert(chat("c", pb::SessionState::Idle, 0, 2)), t0 + NOTIFY_MIN_GAP),
            Some(Notification {
                chat_id: "c".into(),
                workspace_name: "rome".into(),
                kind: NotifyKind::Finished,
                tool_name: String::new(),
                deny_request_id: String::new(),
            })
        );
    }

    // ---------------------------------------------- the round after the check

    use pb::SessionState as S;

    const SECOND: Duration = Duration::from_secs(1);

    fn stored(seq: u64, body: EventBody) -> pb::AgentEvent {
        pb::AgentEvent {
            seq,
            body: Some(body),
            ..Default::default()
        }
    }

    fn asks(seq: u64, request_id: &str, tool: &str) -> pb::AgentEvent {
        stored(
            seq,
            EventBody::ApprovalRequested(pb::ApprovalRequested {
                request_id: request_id.into(),
                tool_name: tool.into(),
                options: vec![pb::ApprovalOption::AllowOnce as i32, pb::ApprovalOption::Deny as i32],
                ..Default::default()
            }),
        )
    }

    fn answered(seq: u64, request_id: &str) -> pb::AgentEvent {
        stored(
            seq,
            EventBody::ApprovalResolved(pb::ApprovalResolved {
                request_id: request_id.into(),
                ..Default::default()
            }),
        )
    }

    fn turn_end(seq: u64, status: pb::TurnStatus) -> pb::AgentEvent {
        stored(
            seq,
            EventBody::TurnCompleted(pb::TurnCompleted {
                status: status as i32,
                ..Default::default()
            }),
        )
    }

    fn turn_start(seq: u64) -> pb::AgentEvent {
        stored(seq, EventBody::TurnStarted(pb::TurnStarted::default()))
    }

    fn state_is(seq: u64, state: S) -> pb::AgentEvent {
        stored(seq, EventBody::SessionState(pb::SessionStateChanged { state: state as i32 }))
    }

    fn exit(seq: u64, reason: &str) -> pb::AgentEvent {
        stored(
            seq,
            EventBody::SessionExited(pb::SessionExited {
                reason: reason.into(),
                ..Default::default()
            }),
        )
    }

    fn workspace_in(workspace_id: &str, name: &str, state: pb::WorkspaceState) -> pb::Workspace {
        pb::Workspace {
            workspace_id: workspace_id.into(),
            name: name.into(),
            state: state as i32,
            ..Default::default()
        }
    }

    fn note(chat_id: &str, name: &str, kind: NotifyKind, tool: &str, deny: &str) -> Notification {
        Notification {
            chat_id: chat_id.into(),
            workspace_name: name.into(),
            kind,
            tool_name: tool.into(),
            deny_request_id: deny.into(),
        }
    }

    fn one_chat(state: S, last_seq: u64) -> HostDots {
        HostDots::new(&snapshot(vec![workspace("w", "oslo")], vec![chat("c", state, 0, last_seq)]))
    }

    /// Review finding: a wake of a thread of Chief follows the end of a turn
    /// of a workspace at "Chief steers", which notifies nobody: the end of
    /// the wake does not either. A turn of the owner's prompt there does.
    #[test]
    fn e3004_the_turn_of_a_wake_in_a_thread_gives_no_finished() {
        let delivered = |seq: u64, author: &str| {
            let prompt = pb::PromptEvent {
                prompt_id: format!("p{seq}"),
                state: pb::PromptState::Delivered as i32,
                author: author.into(),
                ..Default::default()
            };
            stored(seq, EventBody::Prompt(prompt))
        };
        let thread_of = pb::Workspace {
            project_id: "chief".into(),
            ..workspace("w", "Chief")
        };
        let mut first = snapshot(vec![thread_of], vec![chat("c", S::Running, 0, 0)]);
        first.projects = vec![pb::Project {
            project_id: "chief".into(),
            chief: true,
            ..Default::default()
        }];
        let mut dots = HostDots::new(&first);
        let t0 = Instant::now();
        dots.session_event("c", &delivered(1, crate::chief::AUTHOR_BASTION), t0);
        dots.session_event("c", &turn_end(2, pb::TurnStatus::Completed), t0);
        assert_eq!(dots.host_event(&upsert(chat("c", S::Idle, 0, 2)), t0), None, "a wake");
        dots.host_event(&upsert(chat("c", S::Running, 0, 2)), t0);
        dots.session_event("c", &delivered(3, ""), t0);
        dots.session_event("c", &turn_end(4, pb::TurnStatus::Completed), t0);
        assert_eq!(
            dots.host_event(&upsert(chat("c", S::Idle, 0, 4)), t0),
            Some(note("c", "Chief", NotifyKind::Finished, "", "")),
            "the owner's prompt"
        );
    }

    /// 7.1 rule 1: a second approval inside the gap is sent when the gap
    /// ends, with its own tool; one that is answered before the end is not;
    /// a "finished" inside the gap is dropped, and a "needs you" right after
    /// a "finished" waits for the end of that gap.
    #[test]
    fn e707a_needs_you_in_the_gap_is_sent_when_it_ends() {
        let t0 = Instant::now();
        let mut dots = one_chat(S::Running, 1);
        assert_eq!(dots.session_event("c", &asks(2, "req-1", "Bash"), t0), None);
        assert_eq!(
            dots.host_event(&upsert(chat("c", S::RequiresAction, 1, 2)), t0),
            Some(note("c", "oslo", NotifyKind::NeedsYou, "Bash", "req-1"))
        );
        // Denied from the lock screen; the agent asks again 20 seconds later.
        assert_eq!(dots.session_event("c", &answered(3, "req-1"), t0 + SECOND), None);
        assert_eq!(dots.host_event(&upsert(chat("c", S::Running, 0, 3)), t0 + SECOND), None);
        assert_eq!(dots.session_event("c", &asks(4, "req-2", "Edit"), t0 + SECOND * 20), None);
        assert_eq!(dots.host_event(&upsert(chat("c", S::RequiresAction, 1, 4)), t0 + SECOND * 20), None);
        assert_eq!(dots.next_due(), Some(t0 + NOTIFY_MIN_GAP));
        assert_eq!(dots.due(t0 + NOTIFY_MIN_GAP - Duration::from_millis(1)), Vec::new());
        assert_eq!(
            dots.due(t0 + NOTIFY_MIN_GAP),
            vec![note("c", "oslo", NotifyKind::NeedsYou, "Edit", "req-2")]
        );
        assert_eq!(dots.next_due(), None);

        // That one started a gap: a third approval waits for its end, and
        // is answered before it: nothing.
        let t1 = t0 + NOTIFY_MIN_GAP;
        dots.session_event("c", &answered(5, "req-2"), t1);
        dots.host_event(&upsert(chat("c", S::Running, 0, 5)), t1);
        dots.session_event("c", &asks(6, "req-3", "Read"), t1 + SECOND);
        assert_eq!(dots.host_event(&upsert(chat("c", S::RequiresAction, 1, 6)), t1 + SECOND), None);
        dots.session_event("c", &answered(7, "req-3"), t1 + SECOND * 2);
        dots.host_event(&upsert(chat("c", S::Running, 0, 7)), t1 + SECOND * 2);
        assert_eq!(dots.due(t1 + NOTIFY_MIN_GAP), Vec::new());

        // A "finished", then a "needs you" 5 seconds later (a queued prompt
        // that asks at once): the "needs you" comes at the end of the gap.
        let t2 = t1 + NOTIFY_MIN_GAP * 2;
        dots.session_event("c", &turn_end(8, pb::TurnStatus::Completed), t2);
        assert_eq!(
            dots.host_event(&upsert(chat("c", S::Idle, 0, 8)), t2),
            Some(note("c", "oslo", NotifyKind::Finished, "", ""))
        );
        dots.session_event("c", &turn_start(9), t2 + SECOND);
        dots.host_event(&upsert(chat("c", S::Running, 0, 9)), t2 + SECOND);
        dots.session_event("c", &asks(10, "req-4", "Bash"), t2 + SECOND * 5);
        assert_eq!(dots.host_event(&upsert(chat("c", S::RequiresAction, 1, 10)), t2 + SECOND * 5), None);
        assert_eq!(
            dots.due(t2 + NOTIFY_MIN_GAP),
            vec![note("c", "oslo", NotifyKind::NeedsYou, "Bash", "req-4")]
        );

        // A "finished" inside the gap is dropped: nothing waits for it.
        let t3 = t2 + NOTIFY_MIN_GAP;
        dots.session_event("c", &answered(11, "req-4"), t3);
        dots.host_event(&upsert(chat("c", S::Running, 0, 11)), t3);
        dots.session_event("c", &turn_end(12, pb::TurnStatus::Completed), t3 + SECOND);
        assert_eq!(dots.host_event(&upsert(chat("c", S::Idle, 0, 12)), t3 + SECOND), None);
        assert_eq!(dots.next_due(), None);
    }

    /// CONTRACTS-30.md section 7 rule 6: an item of Chief that comes inside
    /// the gap of the chat of its thread is not lost to the gap of a device
    /// (7.3 rule 4): it waits, and goes when the gap ends.
    #[test]
    fn e3004_an_item_inside_the_gap_of_its_thread_goes_when_the_gap_ends() {
        let item = |item_id: &str, title: &str| {
            Event::ChiefItemUpserted(pb::ChiefItem {
                item_id: item_id.into(),
                thread_id: "c".into(),
                kind: pb::ChiefItemKind::Question as i32,
                title: title.into(),
                created_ms: 5_000,
                ..Default::default()
            })
        };
        let mut dots = one_chat(S::Running, 0);
        let t0 = Instant::now();
        // The turn of the thread ends: "Finished" for the chat of Chief.
        assert_eq!(dots.session_event("c", &turn_end(1, pb::TurnStatus::Completed), t0), None);
        assert_eq!(
            dots.host_event(&upsert(chat("c", S::Idle, 0, 1)), t0),
            Some(note("c", "oslo", NotifyKind::Finished, "", ""))
        );
        // Two items inside the gap: none goes yet, and the task is to look
        // again at the end of the gap.
        let soon = t0 + Duration::from_secs(10);
        assert_eq!(dots.host_event(&item("i1", "Which color?"), soon), None);
        assert_eq!(dots.host_event(&item("i2", "Which size?"), soon + Duration::from_secs(5)), None);
        assert_eq!(dots.next_due(), Some(t0 + NOTIFY_MIN_GAP));
        assert!(dots.due(t0 + NOTIFY_MIN_GAP - Duration::from_millis(1)).is_empty());
        // At its end: one "needs you" for the thread, with the title of the
        // newest item that waited.
        let end = t0 + NOTIFY_MIN_GAP;
        assert_eq!(dots.due(end), [note("c", "Which size?", NotifyKind::NeedsYou, "", "")]);
        assert_eq!(dots.next_due(), None);
        assert!(dots.due(end + NOTIFY_MIN_GAP).is_empty(), "once");
        // That notification began a gap of its own.
        assert_eq!(dots.host_event(&item("i3", "Which font?"), end + Duration::from_secs(1)), None);
        assert_eq!(dots.next_due(), Some(end + NOTIFY_MIN_GAP));
        // One that no device was shown starts no gap (7.1 rule 3): the item
        // that waits goes by the gap before.
        let mut dots = one_chat(S::Idle, 0);
        assert_eq!(
            dots.host_event(&item("i1", "Which color?"), t0),
            Some(note("c", "Which color?", NotifyKind::NeedsYou, "", ""))
        );
        dots.not_shown("c", t0);
        assert_eq!(
            dots.host_event(&item("i2", "Which size?"), t0 + Duration::from_secs(1)),
            Some(note("c", "Which size?", NotifyKind::NeedsYou, "", ""))
        );
        // After a lag of the host stream, an item that the lag hid notifies
        // and one that is known does not.
        let again = pb::HostSnapshot {
            chief_items: vec![
                pb::ChiefItem {
                    item_id: "i2".into(),
                    thread_id: "c".into(),
                    title: "Which size?".into(),
                    ..Default::default()
                },
                pb::ChiefItem {
                    item_id: "i9".into(),
                    thread_id: "c".into(),
                    title: "Which font?".into(),
                    ..Default::default()
                },
            ],
            ..snapshot(vec![workspace("w", "oslo")], vec![chat("c", S::Idle, 0, 0)])
        };
        let late = t0 + NOTIFY_MIN_GAP * 3;
        assert_eq!(dots.resync(&again, late), [note("c", "Which font?", NotifyKind::NeedsYou, "", "")]);
    }

    /// 7.1 rule 2: an agent that ends before its first turn completes (it
    /// crashed, or was stopped, while it started) is "failed", never
    /// "finished"; a process whose turn completed and that ends while idle
    /// marks nothing.
    #[test]
    fn e707a_agent_that_ends_before_its_first_turn_is_failed() {
        let t0 = Instant::now();
        let later = |n: u32| t0 + NOTIFY_MIN_GAP * n;
        let mut dots = one_chat(S::Idle, 1);
        dots.session_event("c", &state_is(2, S::Starting), t0);
        assert_eq!(dots.host_event(&upsert(chat("c", S::Starting, 0, 2)), t0), None);
        assert_eq!(dots.host_event(&upsert(chat("c", S::Exited, 0, 4)), t0), None);
        dots.session_event("c", &exit(3, "crashed"), t0);
        assert_eq!(
            dots.session_event("c", &state_is(4, S::Exited), t0),
            Some(note("c", "oslo", NotifyKind::Failed, "", ""))
        );

        // A process whose first turn completes, then ends while idle.
        dots.session_event("c", &state_is(5, S::Starting), later(1));
        dots.host_event(&upsert(chat("c", S::Starting, 0, 5)), later(1));
        dots.session_event("c", &turn_start(6), later(1));
        dots.host_event(&upsert(chat("c", S::Running, 0, 6)), later(1));
        dots.session_event("c", &turn_end(7, pb::TurnStatus::Completed), later(1));
        assert_eq!(
            dots.host_event(&upsert(chat("c", S::Idle, 0, 7)), later(1)),
            Some(note("c", "oslo", NotifyKind::Finished, "", ""))
        );
        dots.session_event("c", &exit(8, "idle"), later(2));
        dots.session_event("c", &state_is(9, S::Exited), later(2));
        assert_eq!(dots.host_event(&upsert(chat("c", S::Exited, 0, 9)), later(2)), None);
        assert_eq!(dots.chats.get("c").and_then(|state| state.dot), Some(Dot::Unread));

        // A chat that the start found starting, and that is stopped.
        let mut dots = one_chat(S::Starting, 3);
        dots.session_event("c", &exit(4, "stopped"), t0);
        dots.session_event("c", &state_is(5, S::Exited), t0);
        assert_eq!(
            dots.host_event(&upsert(chat("c", S::Exited, 0, 5)), t0),
            Some(note("c", "oslo", NotifyKind::Failed, "", ""))
        );
    }

    /// 7.1 rule 3: a notification that no device was shown starts no gap;
    /// the gap of the one before counts again, also for a "needs you" that
    /// waits. A later notification is not touched by an older `at`.
    #[test]
    fn e707a_notification_not_shown_starts_no_gap() {
        let t0 = Instant::now();
        let mut dots = one_chat(S::Running, 1);
        let needs = |state| upsert(chat("c", state, 0, 1));
        let needs_you = Some(note("c", "oslo", NotifyKind::NeedsYou, "", ""));
        assert_eq!(dots.host_event(&needs(S::RequiresAction), t0), needs_you);
        dots.not_shown("c", t0);
        dots.host_event(&needs(S::Running), t0);
        let t1 = t0 + SECOND;
        assert_eq!(dots.host_event(&needs(S::RequiresAction), t1), needs_you);
        // An `at` that is not the last one changes nothing.
        dots.not_shown("c", t0);
        dots.host_event(&needs(S::Running), t1);
        assert_eq!(dots.host_event(&needs(S::RequiresAction), t1 + SECOND), None);
        assert_eq!(dots.next_due(), Some(t1 + NOTIFY_MIN_GAP));
        // The one at t1 was not shown either: no gap at all, so the "needs
        // you" that waits is due at once.
        dots.not_shown("c", t1);
        assert_eq!(dots.next_due(), Some(t1));
        assert_eq!(dots.due(t1 + SECOND * 2), vec![note("c", "oslo", NotifyKind::NeedsYou, "", "")]);
        // A chat that is not known: nothing happens.
        dots.not_shown("nobody", t1);
    }

    /// 7.1 rule 4: a chat of a workspace that is being archived or is
    /// archived gives nothing, also at the end of a gap; its dot still
    /// moves, and when the workspace is ready again its chats notify again.
    #[test]
    fn e707a_archived_workspace_sends_nothing() {
        use pb::WorkspaceState as W;
        let t0 = Instant::now();
        let later = |n: u32| t0 + NOTIFY_MIN_GAP * n;
        let mut dots = HostDots::new(&snapshot(
            vec![workspace_in("w", "oslo", W::Ready)],
            vec![chat("c", S::Running, 0, 1)],
        ));
        let state = |state| upsert(chat("c", state, 0, 1));
        let ws = |state| Event::WorkspaceUpserted(workspace_in("w", "oslo", state));
        assert_eq!(dots.host_event(&ws(W::Archiving), t0), None);
        assert_eq!(dots.host_event(&state(S::Idle), t0), None);
        assert_eq!(dots.chats.get("c").and_then(|chat| chat.dot), Some(Dot::Unread));
        dots.host_event(&ws(W::Archived), t0);
        dots.host_event(&state(S::Running), t0);
        assert_eq!(dots.host_event(&state(S::RequiresAction), t0), None);
        assert_eq!(dots.next_due(), None);

        // Back to ready (an archive that moved nothing).
        dots.host_event(&ws(W::Ready), later(1));
        dots.host_event(&state(S::Running), later(1));
        assert_eq!(
            dots.host_event(&state(S::Idle), later(1)),
            Some(note("c", "oslo", NotifyKind::Finished, "", ""))
        );
        // A "needs you" that waits for the gap, and the archive starts.
        dots.host_event(&state(S::Running), later(1));
        assert_eq!(dots.host_event(&state(S::RequiresAction), later(1) + SECOND), None);
        dots.host_event(&ws(W::Archiving), later(1) + SECOND * 2);
        assert_eq!(dots.due(later(2)), Vec::new());
    }

    /// Finding 2: the `host` stream ahead of the session stream by a whole
    /// turn loses no end of a turn: `Running` then `Idle` that both wait
    /// give the "failed" (or "finished") of that turn.
    #[test]
    fn e707a_host_ahead_by_a_turn_loses_no_end() {
        let t0 = Instant::now();
        for (status, kind) in [
            (pb::TurnStatus::Failed, NotifyKind::Failed),
            (pb::TurnStatus::Completed, NotifyKind::Finished),
        ] {
            let mut dots = one_chat(S::Idle, 0);
            assert_eq!(dots.host_event(&upsert(chat("c", S::Running, 0, 1)), t0), None);
            assert_eq!(dots.host_event(&upsert(chat("c", S::Idle, 0, 2)), t0), None);
            assert_eq!(dots.session_event("c", &turn_start(1), t0), None);
            assert_eq!(
                dots.session_event("c", &turn_end(2, status), t0),
                Some(note("c", "oslo", kind, "", ""))
            );
        }
    }

    /// The limit `WAITING_UPSERTS_MAX`: at it every upsert waits; one past
    /// it folds the oldest into the dot at once (never dropped). The ends of
    /// turns that are remembered have the same limit: one past it makes the
    /// oldest the mark of the turns before.
    #[test]
    fn e707a_waiting_upserts_at_their_limit() {
        let t0 = Instant::now();
        let mut dots = one_chat(S::Idle, 0);
        let max = WAITING_UPSERTS_MAX as u64;
        for seq in 1..=max {
            assert_eq!(dots.host_event(&upsert(chat("c", S::Running, 0, seq)), t0), None);
        }
        let state = |dots: &HostDots| dots.chats.get("c").map(|state| (state.dot, state.waiting.len()));
        assert_eq!(state(&dots), Some((Some(Dot::Unread), WAITING_UPSERTS_MAX)));
        assert_eq!(dots.host_event(&upsert(chat("c", S::Idle, 0, max + 1)), t0), None);
        assert_eq!(state(&dots), Some((Some(Dot::Working), WAITING_UPSERTS_MAX)));
        for seq in 1..=max {
            assert_eq!(dots.session_event("c", &turn_start(seq), t0), None);
        }
        assert_eq!(
            dots.session_event("c", &turn_end(max + 1, pb::TurnStatus::Failed), t0),
            Some(note("c", "oslo", NotifyKind::Failed, "", ""))
        );
        assert_eq!(state(&dots), Some((Some(Dot::Error), 0)));

        let mut ends = ChatDot::default();
        ends.end(1, true);
        for seq in 2..=max {
            ends.end(seq, false);
        }
        assert_eq!(
            (ends.ends.len(), ends.failed, ends.failed_at(1)),
            (WAITING_UPSERTS_MAX, false, true)
        );
        ends.end(max + 1, false);
        assert_eq!((ends.ends.len(), ends.failed, ends.failed_at(1)), (WAITING_UPSERTS_MAX, true, true));
        assert!(!ends.failed_at(max + 1));
    }

    /// Finding 5: after a lag of the session stream, the reset raises the
    /// position to the `last_seq` of its chat (its `seq` is the origin of
    /// the replay, many events back), so a "needs you" that came during the
    /// lag is applied at once.
    #[test]
    fn e707a_reset_after_a_lag_reaches_the_live_position() {
        let t0 = Instant::now();
        let mut dots = one_chat(S::Running, 3);
        assert_eq!(dots.host_event(&upsert(chat("c", S::RequiresAction, 1, 13)), t0), None);
        let reset = pb::SessionReset {
            seq: 0,
            chat: Some(chat("c", S::RequiresAction, 1, 13)),
            pending_approvals: vec![asks(12, "req-7", "Bash")],
            ..Default::default()
        };
        assert_eq!(
            dots.session_reset("c", &reset, t0),
            Some(note("c", "oslo", NotifyKind::NeedsYou, "Bash", "req-7"))
        );
    }

    /// A lag hides the end of a failed turn: the follower sends the turn
    /// ends of the replay before the reset, so the end takes its own mark. An
    /// end of an older turn that the replay repeats changes nothing.
    #[test]
    fn bug_lagged_turn_end_keeps_its_failed_mark() {
        let t0 = Instant::now();
        let mut dots = one_chat(S::Running, 4);
        dots.session_event("c", &turn_end(5, pb::TurnStatus::Completed), t0);
        assert_eq!(
            dots.host_event(&upsert(chat("c", S::Idle, 0, 5)), t0),
            Some(note("c", "oslo", NotifyKind::Finished, "", ""))
        );
        let t1 = t0 + NOTIFY_MIN_GAP;
        dots.session_event("c", &turn_start(6), t1);
        assert_eq!(dots.host_event(&upsert(chat("c", S::Running, 0, 6)), t1), None);
        assert_eq!(dots.host_event(&upsert(chat("c", S::Idle, 0, 9)), t1), None);
        dots.session_event("c", &turn_end(5, pb::TurnStatus::Completed), t1);
        assert_eq!(
            dots.session_event("c", &turn_end(9, pb::TurnStatus::Failed), t1),
            Some(note("c", "oslo", NotifyKind::Failed, "", ""))
        );
        let mut ends = ChatDot::default();
        ends.end(10, true);
        ends.end(5, false);
        assert_eq!((ends.failed_at(10), ends.ends.len()), (true, 1));
    }

    /// Finding 6: an upsert that comes after the session stream said that
    /// its approval was answered sends no "needs you"; one that comes late
    /// while a newer approval still waits names that one. A late upsert of
    /// an end takes the failed mark of its own turn, not of a later one.
    #[test]
    fn e707a_late_upsert_is_checked_against_the_session_stream() {
        let t0 = Instant::now();
        let mut dots = one_chat(S::Idle, 0);
        dots.session_event("c", &turn_start(1), t0);
        assert_eq!(dots.host_event(&upsert(chat("c", S::Running, 0, 1)), t0), None);
        dots.session_event("c", &asks(2, "req-1", "Bash"), t0);
        dots.session_event("c", &answered(3, "req-1"), t0);
        assert_eq!(dots.host_event(&upsert(chat("c", S::RequiresAction, 1, 2)), t0), None);
        assert_eq!(dots.host_event(&upsert(chat("c", S::Running, 0, 3)), t0), None);

        dots.session_event("c", &asks(4, "req-2", "Edit"), t0);
        dots.session_event("c", &answered(5, "req-2"), t0);
        dots.session_event("c", &asks(6, "req-3", "Read"), t0);
        assert_eq!(
            dots.host_event(&upsert(chat("c", S::RequiresAction, 1, 4)), t0),
            Some(note("c", "oslo", NotifyKind::NeedsYou, "Read", "req-3"))
        );

        let mut dots = one_chat(S::Running, 4);
        dots.session_event("c", &turn_end(5, pb::TurnStatus::Completed), t0);
        dots.session_event("c", &turn_start(6), t0);
        dots.session_event("c", &turn_end(7, pb::TurnStatus::Failed), t0);
        assert_eq!(
            dots.host_event(&upsert(chat("c", S::Idle, 0, 5)), t0),
            Some(note("c", "oslo", NotifyKind::Finished, "", ""))
        );
    }

    /// Finding 10: a session event or reset that comes after `chat_removed`
    /// does not make the chat again.
    #[test]
    fn e707a_removed_chat_is_not_made_again() {
        let t0 = Instant::now();
        let mut dots = one_chat(S::Running, 1);
        dots.host_event(&Event::ChatRemoved(pb::Removed { id: "c".into() }), t0);
        assert_eq!(dots.session_event("c", &asks(2, "req-1", "Bash"), t0), None);
        let reset = pb::SessionReset {
            seq: 2,
            ..Default::default()
        };
        assert_eq!(dots.session_reset("c", &reset, t0), None);
        assert!(dots.chats.is_empty());
    }

    /// Finding 8: a lag of the `host` stream keeps what the streams said
    /// (the approvals, the gap), gives the change that the lag hid, forgets
    /// a chat that is gone, and takes a new chat with no before.
    #[test]
    fn e707a_host_lag_keeps_what_the_streams_said() {
        let t0 = Instant::now();
        let mut dots = HostDots::new(&snapshot(
            vec![workspace("w", "oslo")],
            vec![chat("c", S::Running, 0, 1), chat("x", S::Running, 0, 1)],
        ));
        dots.session_event("c", &asks(2, "req-1", "Bash"), t0);
        let after_lag = snapshot(
            vec![workspace("w", "lima")],
            vec![chat("c", S::RequiresAction, 1, 2), chat("y", S::RequiresAction, 0, 0)],
        );
        assert_eq!(
            dots.resync(&after_lag, t0),
            vec![note("c", "lima", NotifyKind::NeedsYou, "Bash", "req-1")]
        );
        assert!(!dots.chats.contains_key("x"));
        assert_eq!(dots.chats.get("y").and_then(|chat| chat.dot), Some(Dot::NeedsYou));

        // The gap of that notification holds across a second lag.
        dots.session_event("c", &answered(3, "req-1"), t0);
        dots.host_event(&upsert(chat("c", S::Running, 0, 3)), t0);
        dots.session_event("c", &asks(4, "req-2", "Edit"), t0 + SECOND);
        let again = snapshot(vec![workspace("w", "lima")], vec![chat("c", S::RequiresAction, 1, 4)]);
        assert_eq!(dots.resync(&again, t0 + SECOND), Vec::new());
        assert_eq!(dots.next_due(), Some(t0 + NOTIFY_MIN_GAP));
    }

    // ----------------------------------------- card E3009, a question that waits

    const MS: Duration = Duration::from_millis(1);

    /// The workspace `w` at "Chief steers", or taken back by the owner.
    fn steered_as(level: pb::WorkspaceLevel) -> pb::Workspace {
        pb::Workspace {
            level: level as i32,
            chief_thread_id: "thread".into(),
            ..workspace("w", "oslo")
        }
    }

    /// The chat `c` of `w` at "Chief steers", whose Claude agent asks the
    /// question `q1` at `asked`: Chief answers it, and the phone hears
    /// nothing (E3004).
    fn waits_for_chief(asked: Instant) -> HostDots {
        let snapshot = snapshot(vec![steered_as(pb::WorkspaceLevel::ChiefSteers)], vec![chat("c", S::Running, 0, 1)]);
        let mut dots = HostDots::new(&snapshot);
        assert_eq!(dots.session_event("c", &asks(2, "q1", "AskUserQuestion"), asked), None);
        assert_eq!(dots.host_event(&upsert(chat("c", S::RequiresAction, 1, 2)), asked), None);
        dots
    }

    /// CONTRACTS-30.md section 7 rule 6: a question that Chief may answer
    /// and that still waits `CHIEF_QUESTION_WAIT` after it was asked
    /// notifies as any question does, with no event of the chat, and once.
    #[test]
    fn e3009_a_question_that_chief_leaves_waiting_reaches_the_phone_once() {
        let t0 = Instant::now();
        let mut dots = waits_for_chief(t0);
        assert_eq!(dots.next_due(), Some(t0 + CHIEF_QUESTION_WAIT));
        assert!(dots.due(t0 + CHIEF_QUESTION_WAIT - MS).is_empty());
        // The push of any question: its tool, and DENY from the lock screen.
        let late = t0 + CHIEF_QUESTION_WAIT;
        assert_eq!(dots.due(late), [note("c", "oslo", NotifyKind::NeedsYou, "AskUserQuestion", "q1")]);
        assert_eq!(dots.next_due(), None);
        assert!(dots.due(late + CHIEF_QUESTION_WAIT).is_empty(), "once");
        // A second question while the first one waits: the chat needs the
        // owner already, and its wait gives nothing either.
        let later = late + NOTIFY_MIN_GAP;
        assert_eq!(dots.session_event("c", &asks(3, "q2", "ExitPlanMode"), later), None);
        assert_eq!(dots.host_event(&upsert(chat("c", S::RequiresAction, 2, 3)), later), None);
        assert_eq!(dots.next_due(), None);
        assert!(dots.due(later + CHIEF_QUESTION_WAIT).is_empty());
        // Chief answers both at last; the end of the turn tells nobody.
        let t1 = later + CHIEF_QUESTION_WAIT;
        assert_eq!(dots.session_event("c", &answered(4, "q1"), t1), None);
        assert_eq!(dots.session_event("c", &answered(5, "q2"), t1), None);
        assert_eq!(dots.host_event(&upsert(chat("c", S::Running, 0, 5)), t1), None);
        assert_eq!(dots.session_event("c", &turn_end(6, pb::TurnStatus::Completed), t1), None);
        assert_eq!(dots.host_event(&upsert(chat("c", S::Idle, 0, 6)), t1), None);
        // A new question waits for Chief the whole wait again.
        let t2 = t1 + SECOND;
        assert_eq!(dots.host_event(&upsert(chat("c", S::Running, 0, 6)), t2), None);
        assert_eq!(dots.session_event("c", &asks(7, "q3", "AskUserQuestion"), t2), None);
        assert_eq!(dots.host_event(&upsert(chat("c", S::RequiresAction, 1, 7)), t2), None);
        assert_eq!(dots.next_due(), Some(t2 + CHIEF_QUESTION_WAIT));
        assert_eq!(
            dots.due(t2 + CHIEF_QUESTION_WAIT),
            [note("c", "oslo", NotifyKind::NeedsYou, "AskUserQuestion", "q3")]
        );
        // An upsert that comes past the wait, before the task looked, gives
        // the same push itself.
        let mut dots = waits_for_chief(t0);
        assert_eq!(
            dots.host_event(&upsert(chat("c", S::RequiresAction, 1, 2)), late),
            Some(note("c", "oslo", NotifyKind::NeedsYou, "AskUserQuestion", "q1"))
        );
        assert!(dots.due(late).is_empty(), "once");
    }

    /// A question that Chief answers before the end of its wait reaches
    /// nobody, also when the upsert of its answer is late. Each question
    /// counts its own wait.
    #[test]
    fn e3009_a_question_that_chief_answers_in_time_reaches_nobody() {
        let t0 = Instant::now();
        let mut dots = waits_for_chief(t0);
        let end = t0 + CHIEF_QUESTION_WAIT;
        assert_eq!(dots.session_event("c", &answered(3, "q1"), end - MS), None);
        assert_eq!(dots.next_due(), None, "nothing waits");
        assert!(dots.due(end).is_empty());
        assert_eq!(dots.host_event(&upsert(chat("c", S::Running, 0, 3)), end), None);
        assert!(dots.due(end + CHIEF_QUESTION_WAIT).is_empty());

        // Two questions: Chief answers the first in time, and leaves the
        // second one waiting.
        let mut dots = waits_for_chief(t0);
        let second = t0 + CHIEF_QUESTION_WAIT / 2;
        assert_eq!(dots.session_event("c", &asks(3, "q2", "ExitPlanMode"), second), None);
        assert_eq!(dots.host_event(&upsert(chat("c", S::RequiresAction, 2, 3)), second), None);
        assert_eq!(dots.next_due(), Some(end));
        assert_eq!(dots.session_event("c", &answered(4, "q1"), end - MS), None);
        assert_eq!(dots.host_event(&upsert(chat("c", S::RequiresAction, 1, 4)), end - MS), None);
        assert_eq!(dots.next_due(), Some(second + CHIEF_QUESTION_WAIT));
        assert!(dots.due(end).is_empty());
        assert_eq!(
            dots.due(second + CHIEF_QUESTION_WAIT),
            [note("c", "oslo", NotifyKind::NeedsYou, "ExitPlanMode", "q2")]
        );
    }

    /// A workspace that the owner takes back while a question waits for
    /// Chief: the push of any question at once, by the gap of the chat
    /// (E3004's note 5).
    #[test]
    fn e3009_a_workspace_taken_back_before_the_wait_tells_the_phone_at_once() {
        let t0 = Instant::now();
        let mut dots = waits_for_chief(t0);
        let back = |level| Event::WorkspaceUpserted(steered_as(level));
        // Its name changes, it stays at "Chief steers": nothing moves.
        assert_eq!(dots.host_event(&back(pb::WorkspaceLevel::ChiefSteers), t0 + SECOND), None);
        assert_eq!(dots.next_due(), Some(t0 + CHIEF_QUESTION_WAIT));
        let at = t0 + SECOND * 60;
        assert_eq!(dots.host_event(&back(pb::WorkspaceLevel::YouSteer), at), None);
        assert_eq!(dots.next_due(), Some(at));
        assert_eq!(dots.due(at), [note("c", "oslo", NotifyKind::NeedsYou, "AskUserQuestion", "q1")]);
        assert_eq!(dots.next_due(), None);
        assert!(dots.due(t0 + CHIEF_QUESTION_WAIT).is_empty(), "once");

        // Taken back inside the gap of a permission that he answered: the
        // question goes when that gap ends.
        let mut dots = waits_for_chief(t0);
        assert_eq!(dots.session_event("c", &asks(3, "p1", "Bash"), t0), None);
        assert_eq!(
            dots.host_event(&upsert(chat("c", S::RequiresAction, 2, 3)), t0),
            Some(note("c", "oslo", NotifyKind::NeedsYou, "Bash", "p1"))
        );
        assert_eq!(dots.session_event("c", &answered(4, "p1"), t0 + SECOND), None);
        assert_eq!(dots.host_event(&upsert(chat("c", S::RequiresAction, 1, 4)), t0 + SECOND), None);
        let at = t0 + SECOND * 10;
        assert_eq!(dots.host_event(&back(pb::WorkspaceLevel::ChiefDrafts), at), None);
        assert!(dots.due(at).is_empty(), "inside the gap");
        assert_eq!(dots.next_due(), Some(t0 + NOTIFY_MIN_GAP));
        assert_eq!(
            dots.due(t0 + NOTIFY_MIN_GAP),
            [note("c", "oslo", NotifyKind::NeedsYou, "AskUserQuestion", "q1")]
        );
    }

    /// After a restart of the engine the wait counts from the time of the
    /// request on the host's clock, as the pending approval of the reset
    /// says, and not again from zero.
    #[test]
    fn e3009_after_a_restart_the_wait_counts_from_the_question() {
        let waiting = chat("c", S::RequiresAction, 1, 2);
        let snapshot = snapshot(vec![steered_as(pb::WorkspaceLevel::ChiefSteers)], vec![waiting.clone()]);
        let mut dots = HostDots::new(&snapshot);
        let t0 = Instant::now();
        let before = Duration::from_secs(4 * 60);
        let ts_ms = crate::engine::now_ms() - before.as_millis() as u64;
        let reset = pb::SessionReset {
            seq: 2,
            chat: Some(waiting),
            pending_approvals: vec![pb::AgentEvent {
                ts_ms,
                ..asks(2, "q1", "AskUserQuestion")
            }],
            ..Default::default()
        };
        assert_eq!(dots.session_reset("c", &reset, t0), None, "Chief answers it");
        // The two clocks are read a moment apart: at most that moment early.
        let end = t0 + CHIEF_QUESTION_WAIT - before;
        let due = dots.next_due().expect("the end of the wait");
        assert!(due <= end && due + SECOND > end, "{due:?} for {end:?}");
        assert!(dots.due(end - SECOND).is_empty());
        assert_eq!(dots.due(end), [note("c", "oslo", NotifyKind::NeedsYou, "AskUserQuestion", "q1")]);
        assert!(dots.due(end + CHIEF_QUESTION_WAIT).is_empty(), "once");
    }

    /// Finding 4: the flag of the `host` watch goes back to false when the
    /// watch ends, by a return and by a panic.
    #[test]
    fn e707a_host_watch_flag_falls_back_on_every_path() {
        let flag = AtomicBool::new(false);
        {
            let _watch = HostWatch::hold(&flag);
            assert!(flag.load(Ordering::SeqCst));
        }
        assert!(!flag.load(Ordering::SeqCst));
        let caught = std::panic::catch_unwind(|| {
            let _watch = HostWatch::hold(&flag);
            panic!("a fault while the task watches");
        });
        assert!(caught.is_err());
        assert!(!flag.load(Ordering::SeqCst));
    }

    /// A sender that answers `Sent` and counts nothing itself.
    struct Answers;

    impl PushSender for Answers {
        async fn send(&self, _push: Push) -> Result<PushAnswer, PushError> {
            Ok(PushAnswer::Sent)
        }
    }

    /// Rule 3 through the task: `Counted` says whether `deliver` handed it a
    /// push, and passes the answer of the sender through.
    #[tokio::test]
    async fn e707a_counted_sender_says_whether_a_push_went() {
        let counted = Counted {
            sender: &Answers,
            sent: AtomicBool::new(false),
        };
        assert!(!counted.sent.load(Ordering::SeqCst));
        let push = Push {
            device_id: "d".into(),
            token: "ab".into(),
            environment: pb::PushEnvironment::Sandbox,
            topic: "com.marclamy.bastion".into(),
            collapse_id: "c:finished".into(),
            payload: "{}".into(),
        };
        assert_eq!(counted.send(push).await, Ok(PushAnswer::Sent));
        assert!(counted.sent.load(Ordering::SeqCst));
    }

    /// A sender that gives the same answer to every push.
    struct Answering(Result<PushAnswer, PushError>);

    impl PushSender for Answering {
        async fn send(&self, _push: Push) -> Result<PushAnswer, PushError> {
            self.0.clone()
        }
    }

    /// The notes of the second round of E707b, point 4: `Counted` says that
    /// a push was shown only when Apple took it (`Sent`); a token that is
    /// gone, no key, a refusal or no answer is not shown, and the answer
    /// passes through.
    #[tokio::test]
    async fn e707b_counted_counts_only_what_apple_took() {
        for (answer, took) in [
            (Ok(PushAnswer::Sent), true),
            (Ok(PushAnswer::Gone), false),
            (Err(PushError::NoKey), false),
            (
                Err(PushError::KeyRefused {
                    reason: "InvalidProviderToken".into(),
                }),
                false,
            ),
            (
                Err(PushError::Refused {
                    status: 500,
                    reason: String::new(),
                }),
                false,
            ),
            (Err(PushError::Connection("timed out".into())), false),
        ] {
            let sender = Answering(answer.clone());
            let counted = Counted {
                sender: &sender,
                sent: AtomicBool::new(false),
            };
            let push = Push {
                device_id: "d".into(),
                token: "ab".repeat(32),
                environment: pb::PushEnvironment::Sandbox,
                topic: "com.marclamy.bastion".into(),
                collapse_id: "c:failed".into(),
                payload: "{}".into(),
            };
            assert_eq!(counted.send(push).await, answer);
            assert_eq!(counted.sent.load(Ordering::SeqCst), took, "{answer:?}");
        }
    }

    // ------------------------------------------------- the task, on an engine

    use std::sync::{Arc, Mutex};

    /// A sender that records the device of each push, and answers `Sent`.
    #[derive(Default)]
    struct Kept(Mutex<Vec<String>>);

    impl PushSender for Kept {
        async fn send(&self, push: Push) -> Result<PushAnswer, PushError> {
            if let Ok(mut kept) = self.0.lock() {
                kept.push(push.device_id);
            }
            Ok(PushAnswer::Sent)
        }
    }

    impl Kept {
        /// Waits up to 5 seconds until `count` pushes went.
        async fn reach(&self, count: usize) -> bool {
            for _ in 0..500 {
                if self.0.lock().map(|kept| kept.len()).unwrap_or(0) >= count {
                    return true;
                }
                tokio::time::sleep(Duration::from_millis(10)).await;
            }
            false
        }

        fn count(&self) -> usize {
            self.0.lock().map(|kept| kept.len()).unwrap_or(0)
        }
    }

    /// The notes of the second round of E707b, point 1 (finding 1 of its
    /// check): the gap of the chat and the gap of the device run on one
    /// clock. The first delivery starts late (the clock has moved on); the
    /// "needs you" that the gap of the chat held comes at the end of that
    /// gap, and the phone gets it: the device's gap counts from the time of
    /// the notification, not from when its delivery ran.
    #[tokio::test]
    async fn e707b_one_clock_for_the_two_gaps() {
        let (dir, engine) = test_engine().await;
        ready_workspace(&engine);
        publish_chat(&engine, chat("c", S::Running, 0, 0));
        let devices = DeviceStore::open(&dir.path().join("phone/devices.json")).expect("the devices");
        let phone = bastion_protocol::ids::new_id();
        devices
            .store_paired(&bastion_net::devices::PairedDevice {
                device_id: phone.clone(),
                name: "phone".into(),
                kind: pb::DeviceKind::Phone,
                public_key: [vec![4u8], vec![7u8; 64]].concat(),
                paired_ms: 1,
                approved_by: bastion_net::devices::CLI_DEVICE_ID.into(),
            })
            .expect("a keyed device");
        let store: bastion_store::SharedStore = Arc::new(Mutex::new(bastion_store::Store::open_in_memory(1).expect("the store")));
        crate::push_rows::register_push(
            &store,
            &devices,
            &bastion_term::registry::Caller {
                device_id: phone.clone(),
                local: false,
                connection: 1,
                peer_pid: None,
            },
            &pb::RegisterPush {
                token: "ab".repeat(32),
                environment: pb::PushEnvironment::Production as i32,
                topic: "com.marclamy.bastion".into(),
            },
            1,
        )
        .expect("registered");
        let state = Arc::new(crate::push_rows::PushState::default());
        let sender = Arc::new(Kept::default());
        let flag = Arc::new(AtomicBool::new(false));
        let clock = Arc::new(TestClock::at(Instant::now()));
        let t0 = clock.now();
        let late = Duration::from_millis(10);
        let calls = Arc::new(std::sync::atomic::AtomicUsize::new(0));
        let deliver = {
            let (clock, state, store, devices, sender) = (clock.clone(), state.clone(), store.clone(), devices.clone(), sender.clone());
            move |notification: Notification, at: Instant| {
                let (clock, state, store, devices, sender) = (clock.clone(), state.clone(), store.clone(), devices.clone(), sender.clone());
                let first = calls.fetch_add(1, Ordering::SeqCst) == 0;
                async move {
                    if first {
                        clock.sleep_until(at + late).await;
                    }
                    deliver_counted(&*sender, &state, &store, &devices, "h", &notification, at).await
                }
            }
        };
        let task = {
            let (engine, flag, clock) = (engine.clone(), flag.clone(), clock.clone());
            tokio::spawn(async move { watch(&engine, &flag, &*clock, deliver).await })
        };
        for _ in 0..500 {
            if flag.load(Ordering::SeqCst) {
                break;
            }
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
        assert!(flag.load(Ordering::SeqCst), "the task holds the host stream");

        publish_chat(&engine, chat("c", S::RequiresAction, 0, 0));
        tokio::time::sleep(Duration::from_millis(100)).await;
        clock.set(t0 + late);
        assert!(sender.reach(1).await, "the first push went, late");
        publish_chat(&engine, chat("c", S::Running, 0, 0));
        clock.set(t0 + SECOND * 20);
        publish_chat(&engine, chat("c", S::RequiresAction, 0, 0));
        tokio::time::sleep(Duration::from_millis(100)).await;
        assert_eq!(sender.count(), 1, "held by the gap of the chat");
        clock.set(t0 + NOTIFY_MIN_GAP);
        assert!(sender.reach(2).await, "the held needs you reached the phone");
        assert_eq!(*sender.0.lock().expect("lock"), vec![phone.clone(), phone]);
        task.abort();
    }

    /// A clock that the test moves.
    struct TestClock(tokio::sync::watch::Sender<Instant>);

    impl TestClock {
        fn at(now: Instant) -> TestClock {
            TestClock(tokio::sync::watch::Sender::new(now))
        }

        fn set(&self, now: Instant) {
            self.0.send_replace(now);
        }
    }

    impl Clock for TestClock {
        fn now(&self) -> Instant {
            *self.0.borrow()
        }

        fn sleep_until(&self, at: Instant) -> impl Future<Output = ()> + Send {
            let mut moved = self.0.subscribe();
            async move {
                let reached = moved.wait_for(|now| *now >= at).await.is_ok();
                if !reached {
                    std::future::pending::<()>().await;
                }
            }
        }
    }

    /// An engine of a temp root with no network, as the tests of S7d make
    /// it. Its own task of push runs, with no key and no push row, so it
    /// sends nothing; these tests watch a task of their own.
    async fn test_engine() -> (tempfile::TempDir, Engine) {
        let dir = tempfile::Builder::new().prefix("pw707a").tempdir_in("/tmp").expect("temp dir");
        let paths = bastion_core::Paths::new(dir.path().join("root"));
        std::fs::create_dir_all(dir.path().join("root/state")).expect("state");
        let store: bastion_store::SharedStore = Arc::new(Mutex::new(bastion_store::Store::open(&paths.store(), 1_000).expect("store")));
        let mut options = bastion_term::registry::RegistryOptions::new(paths.clone());
        options.shell = vec!["/bin/sh".into()];
        options.store = Some(store.clone());
        let registry = bastion_term::registry::Registry::load(options).await.expect("the registry");
        let engine = Engine::start(crate::engine::EngineOptions {
            paths,
            store,
            registry,
            tools: Err(bastion_core::EngineError::not_found("no tools in this test")),
            home: dir.path().join("home"),
            documents_synced: false,
            desktop_synced: false,
        })
        .await
        .expect("the engine");
        (dir, engine)
    }

    fn publish_workspace(engine: &Engine, workspace: pb::Workspace) {
        engine.registry().publish(|snapshot| {
            snapshot.workspaces.retain(|old| old.workspace_id != workspace.workspace_id);
            snapshot.workspaces.push(workspace.clone());
            Some(Event::WorkspaceUpserted(workspace))
        });
    }

    fn publish_chat(engine: &Engine, chat: pb::Chat) {
        engine.registry().publish(|snapshot| {
            snapshot.chats.retain(|old| old.chat_id != chat.chat_id);
            snapshot.chats.push(chat.clone());
            Some(Event::ChatUpserted(chat))
        });
    }

    /// What a test task of push gives: its flag, its clock, its
    /// notifications, and its handle.
    struct Watched {
        flag: Arc<AtomicBool>,
        clock: Arc<TestClock>,
        notes: mpsc::UnboundedReceiver<Notification>,
        task: tokio::task::JoinHandle<()>,
    }

    /// Starts `watch` on `engine` with a test clock; `shown` answers, call
    /// by call, whether the push went to a device (true once they run out);
    /// the first `panics` deliveries panic while they hold the store lock.
    async fn watched(engine: &Engine, shown: Vec<bool>, panics: usize) -> Watched {
        let flag = Arc::new(AtomicBool::new(false));
        let clock = Arc::new(TestClock::at(Instant::now()));
        let (tx, notes) = mpsc::unbounded_channel();
        let answers = Arc::new(Mutex::new(VecDeque::from(shown)));
        let calls = Arc::new(std::sync::atomic::AtomicUsize::new(0));
        let store = engine.inner.options.store.clone();
        let deliver = move |notification: Notification, _at: Instant| {
            let tx = tx.clone();
            let store = store.clone();
            let call = calls.fetch_add(1, Ordering::SeqCst);
            let shown = answers.lock().expect("answers").pop_front().unwrap_or(true);
            async move {
                let _ = tx.send(notification);
                if call < panics {
                    let _held = store.lock();
                    panic!("a fault of deliver while it holds the store lock");
                }
                shown
            }
        };
        let task = {
            let engine = engine.clone();
            let flag = flag.clone();
            let clock = clock.clone();
            tokio::spawn(async move { watch(&engine, &flag, &*clock, deliver).await })
        };
        for _ in 0..500 {
            if flag.load(Ordering::SeqCst) {
                break;
            }
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
        assert!(flag.load(Ordering::SeqCst), "the task holds the host stream");
        Watched { flag, clock, notes, task }
    }

    async fn next(notes: &mut mpsc::UnboundedReceiver<Notification>) -> Option<Notification> {
        tokio::time::timeout(Duration::from_secs(10), notes.recv()).await.ok().flatten()
    }

    async fn nothing(notes: &mut mpsc::UnboundedReceiver<Notification>) -> bool {
        tokio::time::timeout(Duration::from_millis(300), notes.recv()).await.is_err()
    }

    fn ready_workspace(engine: &Engine) {
        publish_workspace(engine, workspace_in("w", "oslo", pb::WorkspaceState::Ready));
    }

    /// CONTRACTS-30.md section 7 rule 6 at the level of the task: the end of
    /// a turn of a workspace at "Chief steers" notifies nobody, and an item
    /// that a card publishes (`publish_chief_item`) does.
    #[tokio::test]
    async fn e3004_task_tells_the_phone_of_an_item_and_not_of_a_steered_turn() {
        let (_dir, engine) = test_engine().await;
        let steered = pb::Workspace {
            level: pb::WorkspaceLevel::ChiefSteers as i32,
            chief_thread_id: "thread".into(),
            ..workspace_in("w", "oslo", pb::WorkspaceState::Ready)
        };
        publish_workspace(&engine, steered);
        publish_workspace(&engine, workspace_in("kept", "rome", pb::WorkspaceState::Ready));
        publish_workspace(&engine, workspace_in("home", "Chief", pb::WorkspaceState::Ready));
        let in_workspace = |chat_id: &str, workspace_id: &str, state: S| pb::Chat {
            workspace_id: workspace_id.into(),
            ..chat(chat_id, state, 0, 0)
        };
        publish_chat(&engine, in_workspace("c", "w", S::Running));
        publish_chat(&engine, in_workspace("k", "kept", S::Running));
        publish_chat(&engine, in_workspace("thread", "home", S::Idle));
        let mut watched = watched(&engine, Vec::new(), 0).await;
        // Both turns end, the steered one first: only the other is told.
        publish_chat(&engine, in_workspace("c", "w", S::Idle));
        publish_chat(&engine, in_workspace("k", "kept", S::Idle));
        assert_eq!(
            next(&mut watched.notes).await,
            Some(note("k", "rome", NotifyKind::Finished, "", ""))
        );
        // The result of the steered workspace: an item, with its title.
        let item = pb::ChiefItem {
            item_id: "i1".into(),
            thread_id: "thread".into(),
            kind: pb::ChiefItemKind::Result as i32,
            workspace_id: "w".into(),
            title: "oslo".into(),
            created_ms: 5_000,
            ..Default::default()
        };
        engine.publish_chief_item(&item).expect("published");
        assert_eq!(
            next(&mut watched.notes).await,
            Some(note("thread", "oslo", NotifyKind::NeedsYou, "", ""))
        );
        // Its answer is no notification.
        let answered = pb::ChiefItem {
            choice_id: "right".into(),
            answered_ms: 6_000,
            ..item
        };
        engine.publish_chief_item(&answered).expect("published");
        assert!(nothing(&mut watched.notes).await);
        watched.task.abort();
    }

    /// Finding 4 and fault T1 at the level of the task: the flag is true
    /// while the task holds the `host` stream, and false once it ends.
    #[tokio::test]
    async fn e707a_task_flag_follows_the_watch() {
        let (_dir, engine) = test_engine().await;
        let watched = watched(&engine, Vec::new(), 0).await;
        watched.task.abort();
        assert!(watched.task.await.is_err_and(|error| error.is_cancelled()));
        assert!(!watched.flag.load(Ordering::SeqCst));
    }

    /// Rule 1 at the level of the task (fault: no wake at the end of the
    /// gap): a "needs you" held back by the gap comes when the clock reaches
    /// its end, and not before.
    #[tokio::test]
    async fn e707a_task_sends_a_held_needs_you_when_the_gap_ends() {
        let (_dir, engine) = test_engine().await;
        ready_workspace(&engine);
        publish_chat(&engine, chat("c", S::Running, 0, 0));
        let mut watched = watched(&engine, Vec::new(), 0).await;
        let t0 = watched.clock.now();
        publish_chat(&engine, chat("c", S::RequiresAction, 0, 0));
        assert_eq!(
            next(&mut watched.notes).await,
            Some(note("c", "oslo", NotifyKind::NeedsYou, "", ""))
        );
        publish_chat(&engine, chat("c", S::Running, 0, 0));
        watched.clock.set(t0 + SECOND * 20);
        publish_chat(&engine, chat("c", S::RequiresAction, 0, 0));
        assert!(nothing(&mut watched.notes).await, "held by the gap");
        watched.clock.set(t0 + NOTIFY_MIN_GAP - Duration::from_millis(1));
        assert!(nothing(&mut watched.notes).await, "the gap is not over");
        watched.clock.set(t0 + NOTIFY_MIN_GAP);
        assert_eq!(
            next(&mut watched.notes).await,
            Some(note("c", "oslo", NotifyKind::NeedsYou, "", ""))
        );
        watched.task.abort();
    }

    /// Rule 3 at the level of the task (fault: the answer of `deliver` is
    /// not read): a notification that went to no device starts no gap.
    #[tokio::test]
    async fn e707a_task_notification_not_shown_starts_no_gap() {
        let (_dir, engine) = test_engine().await;
        ready_workspace(&engine);
        publish_chat(&engine, chat("c", S::Running, 0, 0));
        let mut watched = watched(&engine, vec![false], 0).await;
        publish_chat(&engine, chat("c", S::RequiresAction, 0, 0));
        assert_eq!(
            next(&mut watched.notes).await,
            Some(note("c", "oslo", NotifyKind::NeedsYou, "", ""))
        );
        // Let the task read the answer of that delivery first.
        tokio::time::sleep(Duration::from_millis(100)).await;
        publish_chat(&engine, chat("c", S::Running, 0, 0));
        publish_chat(&engine, chat("c", S::Idle, 0, 0));
        assert_eq!(
            next(&mut watched.notes).await,
            Some(note("c", "oslo", NotifyKind::Finished, "", ""))
        );
        // That one went: the next change is in its gap.
        publish_chat(&engine, chat("c", S::LimitWait, 0, 0));
        assert!(nothing(&mut watched.notes).await);
        watched.task.abort();
    }

    /// Finding 8 and fault T2: a lag of the `host` stream does not end the
    /// task, and the change that the lag hid gives its notification.
    #[tokio::test]
    async fn e707a_task_goes_on_after_a_lag_of_the_host_stream() {
        let (_dir, engine) = test_engine().await;
        ready_workspace(&engine);
        publish_chat(&engine, chat("c", S::Running, 0, 0));
        publish_chat(&engine, chat("d", S::Running, 0, 0));
        let mut watched = watched(&engine, Vec::new(), 0).await;
        // On this thread the task reads nothing until the test waits: more
        // events than the queue of the `host` stream make it lag.
        for _ in 0..1_100 {
            ready_workspace(&engine);
        }
        publish_chat(&engine, chat("c", S::RequiresAction, 0, 0));
        assert_eq!(
            next(&mut watched.notes).await,
            Some(note("c", "oslo", NotifyKind::NeedsYou, "", ""))
        );
        publish_chat(&engine, chat("d", S::LimitWait, 0, 0));
        assert_eq!(
            next(&mut watched.notes).await,
            Some(note("d", "oslo", NotifyKind::NeedsYou, "", ""))
        );
        assert!(watched.flag.load(Ordering::SeqCst));
        watched.task.abort();
    }

    /// Fault T6: a delivery that panics while it holds the store lock is
    /// logged, the poison of the store lock is cleared, and the task goes on.
    #[tokio::test]
    async fn e707a_task_clears_the_store_lock_after_a_panic_of_deliver() {
        let (_dir, engine) = test_engine().await;
        ready_workspace(&engine);
        publish_chat(&engine, chat("c", S::Running, 0, 0));
        publish_chat(&engine, chat("d", S::Running, 0, 0));
        let mut watched = watched(&engine, Vec::new(), 1).await;
        publish_chat(&engine, chat("c", S::RequiresAction, 0, 0));
        assert_eq!(
            next(&mut watched.notes).await,
            Some(note("c", "oslo", NotifyKind::NeedsYou, "", ""))
        );
        // One thread: the delivery has panicked by now, with the lock held.
        let store = engine.inner.options.store.clone();
        let mut cleared = false;
        for _ in 0..500 {
            if !store.is_poisoned() {
                cleared = true;
                break;
            }
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
        assert!(cleared, "the store lock serves again");
        publish_chat(&engine, chat("d", S::LimitWait, 0, 0));
        assert_eq!(
            next(&mut watched.notes).await,
            Some(note("d", "oslo", NotifyKind::NeedsYou, "", ""))
        );
        watched.task.abort();
    }

    /// A follower whose `watch_session` failed ends; the next event of its
    /// chat follows the chat again, so its pushes do not stop for good.
    #[tokio::test]
    async fn fix_net_a_failed_follower_is_started_again() {
        let (_dir, engine) = test_engine().await;
        let (tx, _rx) = mpsc::channel(1);
        let mut followers = HashMap::new();
        // The engine has no chat `c`: its `watch_session` fails.
        follow(&mut followers, &engine, "c", &tx);
        let first = followers["c"].id();
        for _ in 0..500 {
            if followers["c"].is_finished() {
                break;
            }
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
        assert!(followers["c"].is_finished(), "the follower ended");
        follow(&mut followers, &engine, "c", &tx);
        assert_ne!(followers["c"].id(), first, "a new follower");
    }

    // ------------------------------------------------------------- the model

    /// A small random generator (xorshift64*), so the model needs no crate
    /// and runs the same lists each time.
    struct Random(u64);

    impl Random {
        fn next(&mut self) -> u64 {
            self.0 ^= self.0 >> 12;
            self.0 ^= self.0 << 25;
            self.0 ^= self.0 >> 27;
            self.0.wrapping_mul(0x2545_f491_4f6c_dd1d)
        }

        fn below(&mut self, n: u64) -> u64 {
            self.next() % n
        }

        fn chance(&mut self, percent: u64) -> bool {
            self.below(100) < percent
        }
    }

    /// The table of 7.1, read from `rule.json`.
    type Table = HashMap<(Option<Dot>, Dot, bool, bool, bool), Option<NotifyKind>>;

    fn table() -> Table {
        let path = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/fixtures/notify/rule.json");
        let text = std::fs::read_to_string(path).expect("the table of the rule");
        let rows: Vec<serde_json::Value> = serde_json::from_str(&text).expect("a list");
        let mut table = Table::new();
        for row in rows {
            let dot = |key: &str| row[key].as_str().and_then(Dot::from_name);
            let flag = |key: &str| row[key].as_bool().expect("a flag");
            let after = dot("after").expect("after");
            let key = (dot("before"), after, flag("on_screen"), flag("active"), flag("gap_ok"));
            table.insert(key, row["expect"].as_str().and_then(NotifyKind::from_name));
        }
        table
    }

    /// One approval of the model: its request, its tool, and its DENY.
    #[derive(Clone)]
    struct Asked {
        request_id: String,
        tool: String,
        deny: bool,
    }

    /// One item that the engine makes, in its order, at a time (in
    /// milliseconds from the start).
    enum Item {
        Session(pb::AgentEvent),
        /// An upsert, with the dot that 7.1 gives it in the engine (the
        /// failed mark of the engine's own order).
        Upsert(pb::Chat, Dot),
        Workspace(bool),
    }

    /// The engine of one chat, as the contract and the agent notes describe
    /// it: each action writes its session events, then its upsert.
    struct Engine1 {
        seq: u64,
        state: S,
        asked: Vec<Asked>,
        fresh: bool,
        failed: bool,
        /// The approvals that wait after each `seq`.
        approvals_at: Vec<Vec<Asked>>,
        items: Vec<(u64, Item)>,
        time: u64,
        n: u32,
    }

    impl Engine1 {
        fn event(&mut self, body: EventBody) {
            self.seq += 1;
            match &body {
                EventBody::ApprovalResolved(done) => self.asked.retain(|asked| asked.request_id != done.request_id),
                EventBody::TurnCompleted(done) => {
                    self.fresh = false;
                    self.failed = done.status == pb::TurnStatus::Failed as i32;
                }
                EventBody::SessionState(changed) if changed.state == S::Starting as i32 => self.fresh = true,
                EventBody::SessionExited(_) if self.fresh => {
                    self.fresh = false;
                    self.failed = true;
                }
                _ => {}
            }
            self.approvals_at.push(self.asked.clone());
            let event = stored(self.seq, body);
            self.items.push((self.time, Item::Session(event)));
        }

        fn upsert(&mut self, state: S) {
            self.state = state;
            let chat = pb::Chat {
                chat_id: "c".into(),
                workspace_id: "w".into(),
                state: state as i32,
                pending_approvals: self.asked.len() as u32,
                last_seq: self.seq,
                ..Default::default()
            };
            // 7.1, written out from the contract rather than `host_dot`.
            let dot = if !self.asked.is_empty() || matches!(state, S::RequiresAction | S::LimitWait) {
                Dot::NeedsYou
            } else if matches!(state, S::Starting | S::Running | S::Compacting) {
                Dot::Working
            } else if self.failed {
                Dot::Error
            } else {
                Dot::Unread
            };
            self.items.push((self.time, Item::Upsert(chat, dot)));
        }

        /// One random action that the state allows.
        fn act(&mut self, random: &mut Random) {
            self.time += random.below(40_000);
            if random.chance(8) {
                self.items.push((self.time, Item::Workspace(random.chance(40))));
                return;
            }
            match self.state {
                S::Exited => {
                    self.event(EventBody::SessionState(pb::SessionStateChanged { state: S::Starting as i32 }));
                    self.upsert(S::Starting);
                }
                S::Starting if random.chance(30) => {
                    self.event(EventBody::SessionExited(pb::SessionExited {
                        reason: "crashed".into(),
                        ..Default::default()
                    }));
                    self.event(EventBody::SessionState(pb::SessionStateChanged { state: S::Exited as i32 }));
                    self.upsert(S::Exited);
                }
                S::Idle if random.chance(20) => {
                    self.event(EventBody::SessionExited(pb::SessionExited {
                        reason: "idle".into(),
                        ..Default::default()
                    }));
                    self.event(EventBody::SessionState(pb::SessionStateChanged { state: S::Exited as i32 }));
                    self.upsert(S::Exited);
                }
                S::Starting | S::Idle => {
                    self.event(EventBody::TurnStarted(pb::TurnStarted::default()));
                    self.upsert(S::Running);
                }
                S::LimitWait => {
                    self.event(EventBody::SessionState(pb::SessionStateChanged { state: S::Running as i32 }));
                    self.upsert(S::Running);
                }
                S::Running | S::RequiresAction if !self.asked.is_empty() && random.chance(60) => {
                    let index = random.below(self.asked.len() as u64) as usize;
                    let request_id = self.asked[index].request_id.clone();
                    self.event(EventBody::ApprovalResolved(pb::ApprovalResolved {
                        request_id,
                        ..Default::default()
                    }));
                    self.upsert(if self.asked.is_empty() { S::Running } else { S::RequiresAction });
                }
                S::Running | S::RequiresAction if random.chance(45) => {
                    self.n += 1;
                    let asked = Asked {
                        request_id: format!("req-{}", self.n),
                        tool: format!("Tool{}", self.n),
                        deny: random.chance(70),
                    };
                    let mut options = vec![pb::ApprovalOption::AllowOnce as i32];
                    if asked.deny {
                        options.push(pb::ApprovalOption::Deny as i32);
                    }
                    self.asked.push(asked.clone());
                    self.event(EventBody::ApprovalRequested(pb::ApprovalRequested {
                        request_id: asked.request_id,
                        tool_name: asked.tool,
                        options,
                        ..Default::default()
                    }));
                    self.upsert(S::RequiresAction);
                }
                S::Running if self.asked.is_empty() && random.chance(15) => {
                    self.event(EventBody::SessionState(pb::SessionStateChanged {
                        state: S::LimitWait as i32,
                    }));
                    self.upsert(S::LimitWait);
                }
                S::Running if self.asked.is_empty() && random.chance(15) => {
                    self.event(EventBody::TurnCompleted(pb::TurnCompleted {
                        status: pb::TurnStatus::Failed as i32,
                        error_category: "process_exit".into(),
                        ..Default::default()
                    }));
                    self.event(EventBody::SessionExited(pb::SessionExited {
                        reason: "crashed".into(),
                        ..Default::default()
                    }));
                    self.event(EventBody::SessionState(pb::SessionStateChanged { state: S::Exited as i32 }));
                    self.upsert(S::Exited);
                }
                S::Running if self.asked.is_empty() => {
                    let status = match random.below(3) {
                        0 => pb::TurnStatus::Failed,
                        1 => pb::TurnStatus::Interrupted,
                        _ => pb::TurnStatus::Completed,
                    };
                    self.event(EventBody::TurnCompleted(pb::TurnCompleted {
                        status: status as i32,
                        ..Default::default()
                    }));
                    self.upsert(S::Idle);
                }
                _ => {}
            }
        }
    }

    /// The model: what 7.1, its table and its four rules of after the check
    /// give for the items read in `order`, with each notification at its
    /// time. `shown(k)` says whether the k-th notification went to a device.
    /// The engine's dot of each upsert comes from the engine, not from what
    /// the reader learned; an upsert applies when the session stream has
    /// reached its `last_seq`; one that is reached while a newer one waits
    /// gives nothing; a late one of an approval that the session stream
    /// says is answered is skipped.
    fn model(table: &Table, engine: &Engine1, order: &[(Instant, usize)], shown: &dyn Fn(usize) -> bool) -> Vec<(Instant, Notification)> {
        let mut out = Vec::new();
        let mut dot = Some(Dot::Unread);
        let mut last: Option<Instant> = None;
        let mut due: Option<Instant> = None;
        let mut position = 0u64;
        let mut closing = false;
        let mut waiting: VecDeque<(pb::Chat, Dot)> = VecDeque::new();
        let give = |out: &mut Vec<(Instant, Notification)>, kind: NotifyKind, at: Instant, position: u64, last: &mut Option<Instant>| {
            let (tool, deny) = match engine.approvals_at.get(position as usize).and_then(|asked| asked.first()) {
                Some(asked) if kind == NotifyKind::NeedsYou => (
                    asked.tool.clone(),
                    if asked.deny { asked.request_id.clone() } else { String::new() },
                ),
                _ => (String::new(), String::new()),
            };
            if shown(out.len()) {
                *last = Some(at);
            }
            out.push((at, note("c", "oslo", kind, &tool, &deny)));
        };
        for &(at, index) in order {
            if let Some(when) = due.filter(|when| *when <= at) {
                due = None;
                if dot == Some(Dot::NeedsYou) && !closing {
                    give(&mut out, NotifyKind::NeedsYou, when, position, &mut last);
                }
            }
            match &engine.items[index].1 {
                Item::Workspace(archiving) => closing = *archiving,
                Item::Session(event) => position = event.seq,
                Item::Upsert(chat, after) => waiting.push_back((chat.clone(), *after)),
            }
            while waiting.front().is_some_and(|(chat, _)| chat.last_seq <= position) {
                let Some((chat, after)) = waiting.pop_front() else { break };
                let late = chat.last_seq < position;
                let answered = engine.approvals_at.get(position as usize).is_none_or(Vec::is_empty);
                if late && after == Dot::NeedsYou && answered && chat.state != S::LimitWait as i32 {
                    continue;
                }
                let before = dot.replace(after);
                if !waiting.is_empty() || closing {
                    continue;
                }
                let gap_ok = last.is_none_or(|last| at.saturating_duration_since(last) >= NOTIFY_MIN_GAP);
                match table.get(&(before, after, false, false, gap_ok)).copied().flatten() {
                    Some(kind) => {
                        due = None;
                        give(&mut out, kind, at, position, &mut last);
                    }
                    None if table.get(&(before, after, false, false, true)).copied().flatten() == Some(NotifyKind::NeedsYou) => {
                        due = last.map(|last| last + NOTIFY_MIN_GAP);
                    }
                    None => {}
                }
            }
        }
        if let Some(when) = due
            && dot == Some(Dot::NeedsYou)
            && !closing
        {
            give(&mut out, NotifyKind::NeedsYou, when, position, &mut last);
        }
        out
    }

    /// What the fold of the task does with one notification of the model test.
    type Hand<'a> = dyn FnMut(&mut HostDots, &mut Vec<(Instant, Notification)>, Instant, Notification) + 'a;

    /// The code: `HostDots` fed the items in `order`, with the fold of the
    /// task: before each item, the ends of gaps that are due (`next_due`,
    /// `due`), and after each notification `not_shown` when it went to no
    /// device.
    fn code(engine: &Engine1, order: &[(Instant, usize)], shown: &dyn Fn(usize) -> bool) -> Vec<(Instant, Notification)> {
        let mut dots = HostDots::new(&snapshot(
            vec![workspace_in("w", "oslo", pb::WorkspaceState::Ready)],
            vec![chat("c", S::Idle, 0, 0)],
        ));
        let mut out: Vec<(Instant, Notification)> = Vec::new();
        let mut hand = |dots: &mut HostDots, out: &mut Vec<(Instant, Notification)>, at: Instant, notification: Notification| {
            if !shown(out.len()) {
                dots.not_shown(&notification.chat_id, at);
            }
            out.push((at, notification));
        };
        let wake = |dots: &mut HostDots, out: &mut Vec<(Instant, Notification)>, until: Option<Instant>, hand: &mut Hand<'_>| {
            while let Some(when) = dots.next_due().filter(|when| until.is_none_or(|until| *when <= until)) {
                for notification in dots.due(when) {
                    hand(dots, out, when, notification);
                }
            }
        };
        for &(at, index) in order {
            wake(&mut dots, &mut out, Some(at), &mut hand);
            let notification = match &engine.items[index].1 {
                Item::Workspace(archiving) => {
                    let state = if *archiving {
                        pb::WorkspaceState::Archiving
                    } else {
                        pb::WorkspaceState::Ready
                    };
                    dots.host_event(&Event::WorkspaceUpserted(workspace_in("w", "oslo", state)), at)
                }
                Item::Session(event) => dots.session_event("c", event, at),
                Item::Upsert(chat, _) => dots.host_event(&upsert(chat.clone()), at),
            };
            if let Some(notification) = notification {
                hand(&mut dots, &mut out, at, notification);
            }
        }
        wake(&mut dots, &mut out, None, &mut hand);
        out
    }

    /// The checker's model as a test (12 of the check of E707a): 20,000
    /// random lists of one chat, each read once in the engine's order and
    /// once with the `host` and `session:` streams read apart, through
    /// `HostDots` and the fold of the task, against the model of the
    /// contract's table, with a fixed seed.
    #[test]
    fn e707a_model_of_random_lists() {
        let table = table();
        let mut random = Random(0x7071_e707_a5ee_d001);
        let t0 = Instant::now();
        let mut notified = 0usize;
        for list in 0..20_000 {
            let mut engine = Engine1 {
                seq: 0,
                state: S::Idle,
                asked: Vec::new(),
                fresh: false,
                failed: false,
                approvals_at: vec![Vec::new()],
                items: Vec::new(),
                time: 0,
                n: 0,
            };
            let length = 5 + random.below(40);
            for _ in 0..length {
                engine.act(&mut random);
            }
            let hidden = random.next();
            let shown = move |k: usize| (hidden >> (k % 64)) & 0b11 != 0;

            // The engine's order: each item at its time.
            let in_order: Vec<(Instant, usize)> = engine
                .items
                .iter()
                .enumerate()
                .map(|(index, (ms, _))| (t0 + Duration::from_millis(*ms), index))
                .collect();
            // The two streams read apart: a random merge that keeps the
            // order of each; an item read late is read at the time of the
            // item before it.
            let host_bias = 10 + random.below(80);
            let (mut host, mut session): (VecDeque<usize>, VecDeque<usize>) = (VecDeque::new(), VecDeque::new());
            for (index, (_, item)) in engine.items.iter().enumerate() {
                match item {
                    Item::Session(_) => session.push_back(index),
                    _ => host.push_back(index),
                }
            }
            let mut apart = Vec::new();
            let mut clock = t0;
            while !host.is_empty() || !session.is_empty() {
                let take_host = session.is_empty() || (!host.is_empty() && random.below(100) < host_bias);
                let Some(index) = (if take_host { host.pop_front() } else { session.pop_front() }) else {
                    break;
                };
                clock = clock.max(t0 + Duration::from_millis(engine.items[index].0));
                apart.push((clock, index));
            }

            for (name, order) in [("in order", &in_order), ("apart", &apart)] {
                let expected = model(&table, &engine, order, &shown);
                let got = code(&engine, order, &shown);
                if got != expected {
                    let items: Vec<String> = order
                        .iter()
                        .map(|(at, index)| {
                            let at = at.saturating_duration_since(t0).as_millis();
                            match &engine.items[*index].1 {
                                Item::Session(event) => format!("{at} session {} {:?}", event.seq, event.body),
                                Item::Upsert(chat, dot) => format!(
                                    "{at} upsert {:?} p{} @{} {dot:?}",
                                    S::try_from(chat.state),
                                    chat.pending_approvals,
                                    chat.last_seq
                                ),
                                Item::Workspace(archiving) => format!("{at} workspace archiving={archiving}"),
                            }
                        })
                        .collect();
                    panic!(
                        "list {list} ({name}) differs\nitems:\n{}\nmodel: {expected:?}\ncode: {got:?}",
                        items.join("\n")
                    );
                }
                notified += expected.len();
            }
        }
        // The lists reach the rule: many notifications, of each kind.
        assert!(notified > 20_000, "{notified}");
    }

    // ------------------------------------------- card E708, the second round

    thread_local! {
        /// The addresses and the curl that `start` gives the sender of an
        /// engine started on this thread (`apple`); none: Apple's.
        pub(super) static APPLE: std::cell::RefCell<Option<(ApnsUrls, PathBuf)>> = const { std::cell::RefCell::new(None) };
    }

    /// The error lines of `bastion_work`, kept by a subscriber of one thread.
    #[derive(Clone, Default)]
    struct Errors(Arc<Mutex<Vec<String>>>);

    struct Text(String);

    impl tracing::field::Visit for Text {
        fn record_debug(&mut self, field: &tracing::field::Field, value: &dyn std::fmt::Debug) {
            self.0.push_str(&format!(" {}={value:?}", field.name()));
        }
    }

    impl tracing::Subscriber for Errors {
        fn enabled(&self, _metadata: &tracing::Metadata<'_>) -> bool {
            true
        }
        fn new_span(&self, _span: &tracing::span::Attributes<'_>) -> tracing::span::Id {
            tracing::span::Id::from_u64(1)
        }
        fn record(&self, _span: &tracing::span::Id, _values: &tracing::span::Record<'_>) {}
        fn record_follows_from(&self, _span: &tracing::span::Id, _follows: &tracing::span::Id) {}
        fn event(&self, event: &tracing::Event<'_>) {
            let metadata = event.metadata();
            if *metadata.level() == tracing::Level::ERROR && metadata.target().starts_with("bastion_work") {
                let mut text = Text(String::new());
                event.record(&mut text);
                self.0.lock().expect("lock").push(text.0);
            }
        }
        fn enter(&self, _span: &tracing::span::Id) {}
        fn exit(&self, _span: &tracing::span::Id) {}
    }

    /// Point 5: the end of the task of push by a panic or an error is one
    /// error line with its cause; the engine's own stop says nothing.
    #[tokio::test]
    async fn e708_a_dead_push_task_says_so_in_the_log() {
        let errors = Errors::default();
        let _guard = tracing::subscriber::set_default(errors.clone());
        let take = || std::mem::take(&mut *errors.0.lock().expect("lock"));

        report_end(tokio::spawn(async {
            if std::hint::black_box(true) {
                panic!("a fault of the task of push");
            }
            Ok(())
        }))
        .await;
        let lines = take();
        assert_eq!(lines.len(), 1, "{lines:?}");
        assert!(
            lines[0].contains("pushes are off until the engine starts again") && lines[0].contains("a fault of the task of push"),
            "{lines:?}"
        );

        report_end(tokio::spawn(async { Err("the devices file could not be read: x".to_string()) })).await;
        let lines = take();
        assert_eq!(lines.len(), 1, "{lines:?}");
        assert!(lines[0].contains("the devices file could not be read"), "{lines:?}");

        report_end(tokio::spawn(async { Ok(()) })).await;
        let stopped = tokio::spawn(std::future::pending::<Result<(), String>>());
        stopped.abort();
        report_end(stopped).await;
        assert!(take().is_empty());
    }

    /// Point 8 (f): the task of push of a real engine, with the address of a
    /// loopback Apple and the real curl, sends the push of a chat that needs
    /// the owner to the phone of a push row.
    #[tokio::test]
    async fn e708_task_of_a_real_engine_reaches_the_sender() {
        use bastion_net::devices::{CLI_DEVICE_ID, PairedDevice};

        let apple = crate::apns::test_apple::Apple::start(200, "").await;
        let urls = ApnsUrls {
            production: apple.origin.clone(),
            sandbox: apple.origin.clone(),
        };
        APPLE.with(|given| *given.borrow_mut() = Some((urls, PathBuf::from("/usr/bin/curl"))));
        let (_dir, engine) = test_engine().await;
        APPLE.with(|given| given.borrow_mut().take());

        // A key, and a paired phone with a push row.
        crate::apns::test_apple::write_key(&engine.paths().state());
        let devices = DeviceStore::open(&engine.paths().devices_file()).expect("the devices");
        let device_id = bastion_protocol::ids::new_id();
        devices
            .store_paired(&PairedDevice {
                device_id: device_id.clone(),
                name: "Phone".into(),
                kind: pb::DeviceKind::Phone,
                public_key: [vec![4u8], vec![7u8; 64]].concat(),
                paired_ms: 1_794_400_000_000,
                approved_by: CLI_DEVICE_ID.into(),
            })
            .expect("a keyed device");
        let caller = bastion_term::registry::Caller {
            device_id,
            local: false,
            connection: 1,
            peer_pid: None,
        };
        let token = "5a".repeat(32);
        let register = pb::RegisterPush {
            token: token.clone(),
            environment: pb::PushEnvironment::Production as i32,
            topic: "com.marclamy.bastion".into(),
        };
        let store = engine.inner.options.store.clone();
        crate::push_rows::register_push(&store, &devices, &caller, &register, 1).expect("registered");

        // The task holds the `host` stream and its sender is in the slot;
        // `set_push_key` would make it read the key again, as here.
        for _ in 0..500 {
            if engine.inner.apns.get().is_some() && engine.inner.push_watches_host.load(Ordering::SeqCst) {
                break;
            }
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
        let sender = engine.inner.apns.get().expect("the sender of the task");
        sender.load_key();

        ready_workspace(&engine);
        publish_chat(&engine, chat("c", S::Running, 0, 0));
        tokio::time::sleep(Duration::from_millis(100)).await;
        publish_chat(&engine, chat("c", S::RequiresAction, 0, 0));
        for _ in 0..1_000 {
            if !apple.paths().is_empty() {
                break;
            }
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
        assert_eq!(apple.paths(), vec![format!("/3/device/{token}")]);
    }
}
