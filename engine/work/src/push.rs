//! Card E707a. The host dot of a chat and the rule of a notification
//! (CONTRACTS-7.md 7.1), and the task that follows the chats of the engine
//! and hands each notification to `push_rows::deliver` (7.3).
//!
//! The rule is the one of `NotifyRule.notifications` in PitwallKit
//! (CONTRACTS-6.md 8): `tests/fixtures/notify/rule.json` holds its table, and
//! `e707a_rule_vectors` runs `rule` over it, as `a31_rule_vectors` runs the
//! Swift rule. Time comes in as an `Instant` that the caller reads, so a test
//! moves it.

use std::time::Instant;

use pitwall_protocol::not_built;
use pitwall_protocol::pb;
use pitwall_protocol::pb::host_event::Event;

use crate::engine::Engine;

/// The dot of a chat, as `AgentDot` of PitwallKit names it. The host gives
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
        not_built("E707a")
    }

    /// The dot of a name of `name`. Any other text: `None`.
    pub fn from_name(_name: &str) -> Option<Dot> {
        not_built("E707a")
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
        not_built("E707a")
    }

    /// The kind of a name of `name`. Any other text: `None`.
    pub fn from_name(_name: &str) -> Option<NotifyKind> {
        not_built("E707a")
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
    /// known yet) and for the other kinds.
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
pub fn host_dot(_chat: &pb::Chat, _last_turn_failed: bool) -> Dot {
    not_built("E707a")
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
pub fn rule(_before: Option<Dot>, _after: Dot, _on_screen: bool, _active: bool, _gap_ok: bool) -> Option<NotifyKind> {
    not_built("E707a")
}

/// The view of the host of every chat (7.1): the dot of each chat, the
/// approvals that wait, the name of each workspace, and when each chat had
/// its last notification. It is fed what the engine makes, in the order in
/// which the engine makes it, and gives the notifications of the rule. The
/// host cannot know what the owner saw: `rule` is called with `on_screen`
/// and `active` false (the presence of 7.4 is applied by `push_rows`), and
/// `gap_ok` from the time of the last notification of the chat.
pub struct HostDots {
    _private: (),
}

impl HostDots {
    /// The first state: every chat and workspace of `snapshot` (the `host`
    /// snapshot that the task takes at the start). Each chat gets its host
    /// dot (with no failed turn known), and counts as seen on its session
    /// stream up to its `last_seq`. This state is the "before" of the next
    /// change; it gives no notification itself (7.1: "a start of the engine
    /// has no before").
    pub fn new(_snapshot: &pb::HostSnapshot) -> HostDots {
        not_built("E707a")
    }

    /// One event of the `host` stream at `now`.
    ///
    /// - `chat_upserted`: when its `last_seq` is at most the highest `seq`
    ///   that `session_event` or `session_reset` gave for the chat (or
    ///   `new`), the chat takes its new dot now, and the answer is what
    ///   `rule` gives for the dot before and the new one. Else the chat
    ///   waits for its session events (the engine sends a `turn_completed`
    ///   on the session stream before the `chat_upserted` that follows it,
    ///   and the two streams are read apart): the newest such upsert is kept,
    ///   the answer is `None`, and the `session_event` that reaches its
    ///   `last_seq` applies it. A chat that was not known has no dot before:
    ///   it gives none.
    /// - `chat_removed`: the chat is forgotten.
    /// - `workspace_upserted`: the name of the workspace, for later
    ///   notifications. `workspace_removed`: forgotten.
    /// - Any other event: `None`.
    ///
    /// A notification records `now` as the last of its chat: the next one
    /// for that chat needs `now + NOTIFY_MIN_GAP` (`gap_ok`).
    pub fn host_event(&mut self, _event: &Event, _now: Instant) -> Option<Notification> {
        not_built("E707a")
    }

    /// The reset of a subscription to `session:<chat_id>` (a first
    /// subscribe, or one again after a lag) at `now`: its
    /// `pending_approvals` become the approvals that wait, in their order,
    /// and its `seq` the highest seen. A kept upsert that this reaches is
    /// applied, as in `session_event`.
    pub fn session_reset(&mut self, _chat_id: &str, _reset: &pb::SessionReset, _now: Instant) -> Option<Notification> {
        not_built("E707a")
    }

    /// One event of `session:<chat_id>` at `now`. A stored event (`seq`
    /// above 0) raises the highest seen `seq`. `approval_requested` adds an
    /// approval that waits, at the end; `approval_resolved` removes the one
    /// with its `request_id`; `turn_completed` sets the failed mark of the
    /// chat to `status == FAILED` (the mark is what `host_dot` gets). Then,
    /// when the kept upsert of the chat is reached, it is applied as in
    /// `host_event`, and its notification is the answer. Else `None`.
    pub fn session_event(&mut self, _chat_id: &str, _event: &pb::AgentEvent, _now: Instant) -> Option<Notification> {
        not_built("E707a")
    }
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
///    `Instant::now()`. It drops the `replay` receiver of each subscription
///    at once: it needs no stored event of before (the reset gives the
///    approvals that wait and the position), and the reader of the journal
///    then stops at the first event that it would hand over. A lag of a stream is a new subscription
///    and a reset, never an end of the task.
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
pub fn start(_engine: &Engine) {}
