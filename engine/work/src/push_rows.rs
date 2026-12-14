//! Card E707b. Push rows, the commands `register_push`, `remove_push` and
//! `set_presence`, the presence of each connection, the choice of the
//! devices that get a push, and its payload (CONTRACTS-7.md 7.3, 7.4, 12.2,
//! 12.3).
//!
//! The rows are in the SQLite store (`bastion_store::push`), the presence in
//! memory only (`PushState`). The sender to Apple is `apns::ApnsSender`
//! (card E708); a test gives its own `PushSender`.
//!
//! The store lock. `SharedStore` is a std `Mutex`. A panic while a thread
//! holds it poisons it, and from then on every store call of the whole
//! engine (`Engine::store`) answers `INTERNAL` "its lock is poisoned" until
//! someone clears it. So the code of this card takes the lock only in
//! `locked`, around one store call, and never across its own logic, a
//! `send` or an `await`. The engine clears a poisoned lock after a command
//! of push that panicked (`Engine::push_command`), and the task of push
//! after a `deliver` that panicked (`push::start`).
//!
//! The devices file. The rows that go are chosen from one read of
//! `DeviceStore::list`, never from `DeviceStore::is_keyed`: `is_keyed`
//! answers false when the file cannot be read, and one bad read (a file
//! half written, edited by hand, or written by an older tool) must never
//! remove every row. A device "may have pushes" when the list holds a keyed
//! entry (`keyed`) of its ID and no entry of its ID is `revoked`. The same
//! read decides whose presence counts: a connection of the local socket
//! always, any other only while the list holds an entry of its device and no
//! entry of it is `revoked` (a revoked phone whose socket is still open holds
//! no push back).

use std::collections::{HashMap, HashSet};
use std::future::Future;
use std::sync::{Mutex, MutexGuard};
use std::time::Instant;

use bastion_core::EngineError;
use bastion_core::limits::{APNS_PAYLOAD_MAX_BYTES, NOTIFY_MIN_GAP, PUSH_BODY_MAX, PUSH_TITLE_MAX, PUSH_TOKEN_MAX_CHARS, PUSH_TOPIC_MAX};
use bastion_net::devices::{DeviceEntry, DeviceStore};
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use bastion_store::PushTargetRow;
use bastion_store::push::{BadPushRow, token_in_log};
use bastion_store::{SharedStore, Store, StoreError};
use bastion_term::registry::Caller;

use crate::helpers::lock;
use crate::push::{Notification, NotifyKind};

mod alerts;
mod reviews;

#[derive(Clone, Copy)]
enum Delivery<'a> {
    Chat(&'a Notification),
    Review(&'a reviews::Review, &'a (dyn Fn() -> bool + Sync)),
}

impl<'a> From<&'a Notification> for Delivery<'a> {
    fn from(note: &'a Notification) -> Self {
        Self::Chat(note)
    }
}

/// The error of `register_push` and `remove_push` from a caller that is not
/// a keyed device on the WebSocket (7.3), as a `FAILED_PRECONDITION`.
pub const NOT_A_PHONE: &str = "Push is for a paired phone.";

/// One push to one device, as `deliver` hands it to the sender (7.3).
/// No `Debug` that shows the token: see the `Debug` below.
#[derive(Clone, PartialEq, Eq)]
pub struct Push {
    /// The device of the row, for the log and for the removal of its row.
    pub device_id: String,
    /// The device token of the row: the last part of the URL.
    pub token: String,
    /// `SANDBOX` or `PRODUCTION`: which address of Apple.
    pub environment: pb::PushEnvironment,
    /// `apns-topic`: the topic of the row.
    pub topic: String,
    /// `apns-collapse-id`: `<chat_id>:<kind>`, the identifier of 7.2.
    pub collapse_id: String,
    /// The body of 7.3, compact JSON (`payload`), at most
    /// `APNS_PAYLOAD_MAX_BYTES`.
    pub payload: String,
}

impl std::fmt::Debug for Push {
    /// A log line names a token by its first 8 characters only (7.3).
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Push")
            .field("device_id", &self.device_id)
            .field("token", &format_args!("{}", token_in_log(&self.token)))
            .field("environment", &self.environment)
            .field("topic", &self.topic)
            .field("collapse_id", &self.collapse_id)
            .finish_non_exhaustive()
    }
}

/// What Apple answered to one push that it took (7.3, "Answers").
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum PushAnswer {
    /// 200.
    Sent,
    /// 410, or 400 with the reason `BadDeviceToken`: the token is gone, and
    /// `deliver` removes the row (if it still holds that token).
    Gone,
}

/// A push that did not go (7.3, "Answers"). The sender writes the one log
/// line of each case; the text never holds a key, a token of Apple or a
/// whole device token.
#[derive(Debug, Clone, PartialEq, Eq, thiserror::Error)]
pub enum PushError {
    /// No key of Apple, or one that does not parse: push is off, nothing is
    /// sent.
    #[error("push is off: no key of Apple")]
    NoKey,
    /// A 403 other than `ExpiredProviderToken`, or a second
    /// `ExpiredProviderToken` after the token was made again: no push goes
    /// until the key changes. `reason` is Apple's.
    #[error("Apple refused the push key: {reason}")]
    KeyRefused { reason: String },
    /// Any other answer of Apple: its status and its `reason` (empty when
    /// the body has none).
    #[error("Apple answered {status}: {reason}")]
    Refused { status: u16, reason: String },
    /// No answer: `curl` did not start, ended with a status of exit that is
    /// not 0, wrote what does not read as an answer, or took more than
    /// `APNS_TIMEOUT`. For a status of exit, the text holds only that status
    /// as `(<n>)` and the host of the URL, never the rest of standard error
    /// (`ApnsSender::send`).
    #[error("no answer of Apple: {0}")]
    Connection(String),
}

/// The sender of one push (7.3, "The code"). `ApnsSender` is the one of the
/// engine; a test gives a fake.
pub trait PushSender: Send + Sync {
    fn send(&self, push: Push) -> impl Future<Output = Result<PushAnswer, PushError>> + Send;
}

/// What push keeps in memory only (12.3): the presence of each open
/// connection (7.4), and when each device last got a push for each chat
/// (7.3 rule 4). A restart forgets it. Made once with the engine.
#[derive(Default)]
pub struct PushState {
    /// Standalone, in-memory senders do not belong to a host folder.
    alerts_folder: Option<std::path::PathBuf>,
    alert_changes: Mutex<()>,
    /// Held for a few map operations only, never across an `await`.
    inner: Mutex<Inner>,
}

#[derive(Default)]
struct Inner {
    /// The last `set_presence` of each open connection, by its number.
    presence: HashMap<u64, Presence>,
    reviews: HashMap<String, reviews::Review>,
    /// When `(device_id, chat_id)` last got a push. An entry older than
    /// `NOTIFY_MIN_GAP` is dropped at the next `deliver`.
    last_push: HashMap<(String, String), Instant>,
}

struct Presence {
    device_id: String,
    /// A connection of the local socket: its presence always counts.
    local: bool,
    active: bool,
    chat_id: String,
}

impl Presence {
    /// Active, and of a device whose presence counts (the head of this
    /// file): the local socket, or a device that `standing` holds.
    fn counts(&self, standing: &HashSet<&str>) -> bool {
        self.active && (self.local || standing.contains(self.device_id.as_str()))
    }
}

impl PushState {
    /// The maps hold no invariant that a panic could break half way, so a
    /// poisoned lock is used as it is: a hook of every connection must never
    /// panic.
    fn inner(&self) -> MutexGuard<'_, Inner> {
        lock(&self.inner)
    }
}

impl Inner {
    /// 7.3 rule 2: a connection, of any device whose presence counts, is
    /// active with that chat. An empty chat is no chat.
    fn chat_in_front(&self, chat_id: &str, standing: &HashSet<&str>) -> bool {
        self.presence
            .values()
            .any(|presence| presence.counts(standing) && !presence.chat_id.is_empty() && presence.chat_id == chat_id)
    }

    /// 7.3 rule 3: the device has an open connection that is active.
    fn device_active(&self, device_id: &str, standing: &HashSet<&str>) -> bool {
        self.presence
            .values()
            .any(|presence| presence.counts(standing) && presence.device_id == device_id)
    }

    /// Rules 2, 3 and 4 for one device at `now`. When it may get the push,
    /// its turn is taken at `now` (rule 4) in the same lock, so two
    /// deliveries at once never both send to it; `give_back` returns the
    /// turn when Apple did not take the push.
    fn take_turn(&mut self, device_id: &str, chat_id: &str, now: Instant, standing: &HashSet<&str>) -> bool {
        if self.chat_in_front(chat_id, standing) || self.device_active(device_id, standing) {
            return false;
        }
        let key = (device_id.to_string(), chat_id.to_string());
        if let Some(last) = self.last_push.get(&key)
            && now.saturating_duration_since(*last) < NOTIFY_MIN_GAP
        {
            return false;
        }
        self.last_push.insert(key, now);
        true
    }

    /// The push of the turn taken at `now` did not reach Apple: the device
    /// got nothing, so it has no gap (the notes of the second round, point
    /// 4). A turn taken since by another delivery (another time) stays. The
    /// entry before the turn was over its gap, so it needs no return.
    fn give_back(&mut self, device_id: &str, chat_id: &str, now: Instant) {
        let key = (device_id.to_string(), chat_id.to_string());
        if self.last_push.get(&key) == Some(&now) {
            self.last_push.remove(&key);
        }
    }
}

/// `register_push` (7.3), from `caller`, at `now_ms`:
///
/// 1. `caller` must be a keyed device on the WebSocket: not `local`, and
///    `devices.is_keyed(caller.device_id)`. Else `FAILED_PRECONDITION`
///    `NOT_A_PHONE`.
/// 2. `token`: an even count of 2 to `PUSH_TOKEN_MAX_CHARS` characters of
///    `0-9 a-f`; `environment` `SANDBOX` or `PRODUCTION`; `topic` 1 to
///    `PUSH_TOPIC_MAX` characters of `A-Z a-z 0-9 . -`. Else
///    `INVALID_ARGUMENT`, whose text names the field and never holds its
///    value.
/// 3. Writes the row of `caller.device_id` in place of the one before, with
///    `updated_ms` = `now_ms`. An error of the store is `INTERNAL`.
pub fn register_push(
    store: &SharedStore,
    devices: &DeviceStore,
    caller: &Caller,
    register: &pb::RegisterPush,
    now_ms: u64,
) -> Result<(), EngineError> {
    check_phone(devices, caller)?;
    let token = &register.token;
    if token.len() < 2
        || token.len() > PUSH_TOKEN_MAX_CHARS
        || !token.len().is_multiple_of(2)
        || !token.bytes().all(|byte| matches!(byte, b'0'..=b'9' | b'a'..=b'f'))
    {
        return Err(EngineError::invalid(format!(
            "The push token must be an even count of 2 to {PUSH_TOKEN_MAX_CHARS} lower-case hex characters."
        )));
    }
    let environment = match pb::PushEnvironment::try_from(register.environment) {
        Ok(environment @ (pb::PushEnvironment::Sandbox | pb::PushEnvironment::Production)) => environment,
        _ => return Err(EngineError::invalid("The push environment must be SANDBOX or PRODUCTION.")),
    };
    let topic = &register.topic;
    if topic.is_empty()
        || topic.len() > PUSH_TOPIC_MAX
        || !topic
            .bytes()
            .all(|byte| byte.is_ascii_alphanumeric() || byte == b'.' || byte == b'-')
    {
        return Err(EngineError::invalid(format!(
            "The push topic must be 1 to {PUSH_TOPIC_MAX} characters of A-Z a-z 0-9 . -."
        )));
    }
    let row = PushTargetRow {
        device_id: caller.device_id.clone(),
        token: token.clone(),
        environment,
        topic: topic.clone(),
        updated_ms: now_ms,
    };
    locked(store, |store| store.put_push_target(&row)).map_err(as_internal)?;
    tracing::info!(device_id = %caller.device_id, token = %token_in_log(token), "a push token was registered");
    Ok(())
}

/// 7.3: `register_push` and `remove_push` only from a keyed device on the
/// WebSocket.
fn check_phone(devices: &DeviceStore, caller: &Caller) -> Result<(), EngineError> {
    if caller.local || !devices.is_keyed(&caller.device_id) {
        return Err(EngineError::new(ErrorCode::FailedPrecondition, NOT_A_PHONE));
    }
    Ok(())
}

/// The doc of `register_push`: an error of the store is `INTERNAL`, whatever
/// its kind, and keeps its cause.
fn as_internal(error: EngineError) -> EngineError {
    if error.code == ErrorCode::Internal {
        error
    } else {
        EngineError::internal("the push rows", error.message)
    }
}

/// `remove_push` (7.3): the same check of `caller` as `register_push`
/// (`FAILED_PRECONDITION` `NOT_A_PHONE`), then removes the row of
/// `caller.device_id`. No row: `Ok` too. Safe to repeat.
pub fn remove_push(store: &SharedStore, devices: &DeviceStore, caller: &Caller) -> Result<(), EngineError> {
    check_phone(devices, caller)?;
    locked(store, |store| store.remove_push_target(&caller.device_id)).map_err(as_internal)?;
    tracing::info!(device_id = %caller.device_id, "the push token was removed");
    Ok(())
}

/// `set_presence` (7.4), from any caller: keeps `active` and `chat_id` for
/// the connection `caller.connection`, in place of the one before, with the
/// device `caller.device_id`. It never fails (the result is `done`). A
/// caller with the connection 0 (a call of `Upper::execute`, which has no
/// connection) changes nothing: no `connection_closed` would ever end its
/// presence.
pub fn set_presence(state: &PushState, caller: &Caller, presence: &pb::SetPresence) {
    if caller.connection == 0 {
        return;
    }
    state.inner().presence.insert(
        caller.connection,
        Presence {
            device_id: caller.device_id.clone(),
            local: caller.local,
            active: presence.active,
            chat_id: presence.chat_id.clone(),
        },
    );
}

/// The connection of `caller` ended (`Upper::connection_closed`): its
/// presence is forgotten (7.4). A hook on the path of every connection
/// (CONTRACTS-7.md 15.2): until card E707b it does nothing.
pub fn connection_closed(state: &PushState, caller: &Caller) {
    state.inner().presence.remove(&caller.connection);
}

/// At each start of the engine (12.2): reads `devices.list()` once, then
/// removes each row whose device may not have pushes (see the head of this
/// file: revoked, gone from `devices.json`, or made a token device again).
/// A devices file that cannot be read or does not parse removes nothing:
/// the answer is that error (the engine logs it with its cause). An error of
/// the store is the error too. Each store call takes the lock alone
/// (`locked`). A hook on the path of every start (CONTRACTS-7.md 15.2):
/// until card E707b it does nothing.
///
/// A row is removed only while it still holds the token that was read (as
/// for a token that Apple says is gone), and a row that cannot be read is
/// logged with its device and removed (`forget_bad_row`); the others are
/// read and kept (the notes of the second round, points 2 and 7).
pub fn forget_push_of_revoked(store: &SharedStore, devices: &DeviceStore) -> Result<(), EngineError> {
    let allowed = may_have_pushes(&devices.list()?);
    let (rows, bad) = locked(store, |store| store.read_push_targets())?;
    for bad in &bad {
        forget_bad_row(store, bad);
    }
    for row in rows.iter().filter(|row| !allowed.contains(&row.device_id)) {
        forget_row(store, row)?;
    }
    Ok(())
}

/// Removes the row of a device that may no longer have pushes, only while
/// it holds the token that was read: a device paired again meanwhile keeps
/// the token that it registered since.
fn forget_row(store: &SharedStore, row: &PushTargetRow) -> Result<(), EngineError> {
    if locked(store, |store| store.remove_push_token(&row.device_id, &row.token))? {
        tracing::info!(device_id = %row.device_id, "the push row of a device that may no longer have pushes was removed");
    }
    Ok(())
}

/// A row that cannot be read: one error line that names its device, and
/// the row is removed (the phone registers again at its next connection).
/// An error of the removal is logged with its cause.
fn forget_bad_row(store: &SharedStore, bad: &BadPushRow) {
    tracing::error!(device_id = %bad.device_id, error = %bad.error, "a push row cannot be read: it is skipped and removed");
    if let Err(error) = locked(store, |store| store.remove_bad_push_target(bad)) {
        tracing::error!(device_id = %bad.device_id, %error, "a push row that cannot be read could not be removed");
    }
}

/// The devices whose presence counts (the head of this file): an entry of
/// the ID, and no entry of the ID that is revoked.
fn standing(entries: &[DeviceEntry]) -> HashSet<&str> {
    let revoked: HashSet<&str> = entries
        .iter()
        .filter(|entry| entry.revoked)
        .map(|entry| entry.device_id.as_str())
        .collect();
    entries
        .iter()
        .map(|entry| entry.device_id.as_str())
        .filter(|device_id| !revoked.contains(device_id))
        .collect()
}

/// The devices that may have pushes (the head of this file): a keyed entry
/// of the ID, and no entry of the ID that is revoked.
fn may_have_pushes(entries: &[DeviceEntry]) -> HashSet<String> {
    let standing = standing(entries);
    entries
        .iter()
        .filter(|entry| entry.keyed && standing.contains(entry.device_id.as_str()))
        .map(|entry| entry.device_id.clone())
        .collect()
}

/// The body of 7.3 for `notification` of the host `host_id`, as compact
/// JSON with its keys in this order:
///
/// ```json
/// {"aps":{"alert":{"title":"<workspace>","body":"<line>"},"sound":"default","thread-id":"<chat_id>","category":"PW_DENY_ONLY"},
///  "pw":{"v":1,"h":"<host_id>","c":"<chat_id>","k":"needsYou","r":"<request_id>"}}
/// ```
///
/// - `title`: the workspace name, "New workspace" when empty, cut to
///   `PUSH_TITLE_MAX` characters (Unicode scalar values) with "…" when cut:
///   a cut title is its first `PUSH_TITLE_MAX - 1` characters and "…", so it
///   never has more than `PUSH_TITLE_MAX`.
/// - `body`: `NeedsYou` "Asks to use <tool_name>" ("Needs you" with no
///   tool), `Finished` "Finished", `Failed` "Failed"; cut the same way to
///   `PUSH_BODY_MAX`.
/// - `category` and `r` only when `deny_request_id` is not empty. When the
///   body with them would be above `APNS_PAYLOAD_MAX_BYTES` (a very long
///   request ID), both are left out: the phone then opens the app.
/// - Nothing else: no chat title, prompt, command or output (D13).
///
/// The notes of the second round (point 8), as 7.2 says for a local
/// notification: every character of the general category Cc is removed
/// from the workspace name and the tool name before the cut; a name with
/// nothing left is an empty name. Also: `category` and `r` only for
/// `NeedsYou` (7.3), whatever `deny_request_id` holds.
pub fn payload(host_id: &str, notification: &Notification) -> String {
    let name = without_controls(&notification.workspace_name);
    let title = if name.is_empty() { "New workspace" } else { name.as_str() };
    let tool = without_controls(&notification.tool_name);
    let body = match notification.kind {
        NotifyKind::NeedsYou if tool.is_empty() => "Needs you".to_string(),
        NotifyKind::NeedsYou => format!("Asks to use {tool}"),
        NotifyKind::Finished => "Finished".to_string(),
        NotifyKind::Failed => "Failed".to_string(),
    };
    let aps = format!(
        r#"{{"aps":{{"alert":{{"title":{},"body":{}}},"sound":"default","thread-id":{}"#,
        json(&cut(title, PUSH_TITLE_MAX)),
        json(&cut(&body, PUSH_BODY_MAX)),
        json(&notification.chat_id),
    );
    let pw = format!(
        r#""pw":{{"v":1,"h":{},"c":{},"k":{}"#,
        json(host_id),
        json(&notification.chat_id),
        json(notification.kind.name()),
    );
    if notification.kind == NotifyKind::NeedsYou && !notification.deny_request_id.is_empty() {
        let with = format!(
            r#"{aps},"category":"PW_DENY_ONLY"}},{pw},"r":{}}}}}"#,
            json(&notification.deny_request_id)
        );
        if with.len() <= APNS_PAYLOAD_MAX_BYTES {
            return with;
        }
    }
    format!("{aps}}},{pw}}}}}")
}

/// `text` with no character of the general category Cc
/// (`char::is_control`).
fn without_controls(text: &str) -> String {
    text.chars().filter(|c| !c.is_control()).collect()
}

/// A JSON string of `text`, with its quotes.
fn json(text: &str) -> String {
    serde_json::Value::from(text).to_string()
}

/// `text` cut at a character boundary to `max` characters, the "…"
/// included, when it has more.
fn cut(text: &str, max: usize) -> String {
    if text.chars().count() <= max {
        return text.to_string();
    }
    let mut out: String = text.chars().take(max.saturating_sub(1)).collect();
    out.push('\u{2026}');
    out
}

/// Sends `notification` (7.3, "When") at `now`. First it reads the rows
/// (`push_targets`) and `devices.list()`, each once. When either fails, the
/// error is logged with its cause, and nothing is sent and nothing removed:
/// a devices file that cannot be read never removes a row. Then for each
/// row, in the order of `push_targets`:
///
/// 1. A device that may not have pushes (the head of this file: revoked,
///    gone, a token device): its row is removed, and no push.
/// 2. When any connection, of any device, has the presence `active` with
///    the chat of the notification: nobody gets it; nothing is sent at all.
/// 3. A device with an open connection whose presence is `active` (any
///    chat): no push to it.
/// 4. A device that got a push for this chat less than `NOTIFY_MIN_GAP`
///    before `now`: no push to it.
///
/// Every other device gets one `Push` with the `payload` of `host_id`, the
/// `collapse_id` `<chat_id>:<kind name>`, and the token, environment and
/// topic of its row, one after the other. A device counts as having got the
/// push (rule 4) only when the sender answers `Sent`: Apple took it. Any
/// other end (`Gone`, an error: no key, refused, no answer, a time limit)
/// gives that device no gap (the notes of the second round, point 4).
/// `Gone` removes the row with `remove_push_token` (only while it holds
/// that token). An error of `send` is logged by the sender. An error of a
/// later store call (a removal) is logged with its cause, and the others go
/// on. The store and the devices file are read on a blocking thread; the
/// store lock is taken for each store call alone (`locked`), never across a
/// `send`, so a `send` that is slow or that registers a new token meanwhile
/// never waits for this function.
///
/// Also, from the notes of the second round: `now` is the time of the
/// notification that the rule recorded, so the gap of a chat (`push.rs`)
/// and the gap of a device run on one clock (point 1); rule 1 removes a row
/// only while it still holds the token that was read (point 2); the
/// presence of a device that is revoked or gone holds nothing back (point
/// 6, the head of this file); a row that cannot be read is logged with its
/// device and removed, and the other rows go on (point 7).
pub async fn deliver<S: PushSender>(
    sender: &S,
    state: &PushState,
    store: &SharedStore,
    devices: &DeviceStore,
    host_id: &str,
    notification: &Notification,
    now: Instant,
) {
    send_to_phones(sender, state, store, devices, host_id, Delivery::Chat(notification), now).await;
}

async fn send_to_phones<S: PushSender>(
    sender: &S,
    state: &PushState,
    store: &SharedStore,
    devices: &DeviceStore,
    host_id: &str,
    notification: Delivery<'_>,
    now: Instant,
) {
    let (read_store, read_devices) = (store.clone(), devices.clone());
    let read = blocking(store, "the push rows", move || {
        let (rows, bad) = locked(&read_store, |store| store.read_push_targets())?;
        let entries = read_devices.list()?;
        Ok((rows, bad, entries))
    })
    .await;
    let (rows, bad, entries) = match read {
        Ok(read) => read,
        Err(error) => {
            tracing::error!(%error, "no push was sent: the push rows or the devices file could not be read");
            return;
        }
    };
    for bad in bad {
        let remover = store.clone();
        if let Err(error) = blocking(store, "a push row", move || {
            forget_bad_row(&remover, &bad);
            Ok(())
        })
        .await
        {
            tracing::error!(%error, "a push row that cannot be read could not be removed");
        }
    }
    deliver_read(sender, state, store, host_id, notification, now, rows, &entries).await;
}

/// `deliver` after its read: `rows` and `entries` are what it read.
#[allow(clippy::too_many_arguments)] // The arguments of `deliver`, and what it read.
async fn deliver_read<'a, S: PushSender>(
    sender: &S,
    state: &PushState,
    store: &SharedStore,
    host_id: &str,
    notification: impl Into<Delivery<'a>>,
    now: Instant,
    rows: Vec<PushTargetRow>,
    entries: &[DeviceEntry],
) {
    // Rule 1: the word of a file that was read removes the row.
    let allowed = may_have_pushes(entries);
    let standing = standing(entries);
    let (kept, gone): (Vec<PushTargetRow>, Vec<PushTargetRow>) = rows.into_iter().partition(|row| allowed.contains(&row.device_id));
    for row in gone {
        let (remover, device_id) = (store.clone(), row.device_id.clone());
        if let Err(error) = blocking(store, "a push row", move || forget_row(&remover, &row)).await {
            tracing::error!(%device_id, %error, "a push row could not be removed");
        }
    }

    // Rules 2 to 4, for each device just before its push, so a presence
    // that comes meanwhile still counts.
    state
        .inner()
        .last_push
        .retain(|_, last| now.saturating_duration_since(*last) < NOTIFY_MIN_GAP);
    let delivery = notification.into();
    let (body, key, collapse_id) = match delivery {
        Delivery::Chat(note) => (
            payload(host_id, note),
            note.chat_id.clone(),
            format!("{}:{}", note.chat_id, note.kind.name()),
        ),
        Delivery::Review(review, _) => (review.payload(), review.thread(), review.thread()),
    };
    for row in kept {
        let permitted = match delivery {
            Delivery::Chat(note) => state.permits_alert(store, &row.device_id, note.kind).await,
            Delivery::Review(review, current) => state.permits_review(store, &row.device_id, review.ready()).await && current(),
        };
        if !permitted || !state.inner().take_turn(&row.device_id, &key, now, &standing) {
            continue;
        }
        let push = Push {
            device_id: row.device_id.clone(),
            token: row.token.clone(),
            environment: row.environment,
            topic: row.topic,
            collapse_id: collapse_id.clone(),
            payload: body.clone(),
        };
        let answer = sender.send(push).await;
        if answer != Ok(PushAnswer::Sent) {
            state.inner().give_back(&row.device_id, &key, now);
        }
        match answer {
            Ok(PushAnswer::Sent) => {}
            Ok(PushAnswer::Gone) => {
                let (remover, device_id, token) = (store.clone(), row.device_id.clone(), row.token.clone());
                let removed = blocking(store, "a push row", move || {
                    locked(&remover, |store| store.remove_push_token(&device_id, &token))
                })
                .await;
                let token = token_in_log(&row.token);
                match removed {
                    Ok(true) => {
                        tracing::info!(device_id = %row.device_id, %token, "Apple says the push token is gone: its row was removed")
                    }
                    Ok(false) => {
                        tracing::info!(device_id = %row.device_id, %token, "Apple says the push token is gone: the device has a newer one")
                    }
                    Err(error) => tracing::error!(device_id = %row.device_id, %error, "the push row of a gone token could not be removed"),
                }
            }
            // The sender wrote the line of its cause; here only that the
            // device gets no gap.
            Err(error) => tracing::debug!(device_id = %row.device_id, %error, "the push did not go: the device has no gap"),
        }
    }
}

/// Runs `call` on a blocking thread. A panic there is that error, with its
/// cause; the store lock that it may have poisoned is cleared (the reason is
/// at `Engine::push_command`), so that one fault never stops every store
/// call of the engine.
async fn blocking<T: Send + 'static>(
    store: &SharedStore,
    what: &str,
    call: impl FnOnce() -> Result<T, EngineError> + Send + 'static,
) -> Result<T, EngineError> {
    match tokio::task::spawn_blocking(call).await {
        Ok(result) => result,
        Err(error) => {
            store.clear_poison();
            Err(EngineError::internal(what, error))
        }
    }
}

/// One store call under the store lock, and the lock is let go at once. The
/// only place where the code of this card takes the lock (see the head of
/// this file). A poisoned lock is `INTERNAL`; an error of the store is
/// turned into an `EngineError` with its cause.
fn locked<T>(store: &SharedStore, call: impl FnOnce(&Store) -> Result<T, StoreError>) -> Result<T, EngineError> {
    let store = store
        .lock()
        .map_err(|_| EngineError::internal("the store", "its lock is poisoned"))?;
    Ok(call(&store)?)
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;
    use std::time::Duration;

    use bastion_net::devices::{CLI_DEVICE_ID, PairedDevice};
    use bastion_protocol::ids::new_id;

    use super::*;

    struct World {
        _dir: tempfile::TempDir,
        file: std::path::PathBuf,
        store: SharedStore,
        devices: DeviceStore,
        state: PushState,
    }

    fn world() -> World {
        let dir = tempfile::tempdir().expect("temp dir");
        let file = dir.path().join("state/devices.json");
        let devices = DeviceStore::open(&file).expect("the devices");
        World {
            _dir: dir,
            file,
            store: Arc::new(std::sync::Mutex::new(Store::open_in_memory(1).expect("the store"))),
            devices,
            state: PushState::default(),
        }
    }

    impl World {
        fn phone(&self) -> String {
            let device_id = new_id();
            self.devices
                .store_paired(&PairedDevice {
                    device_id: device_id.clone(),
                    name: "phone".into(),
                    kind: pb::DeviceKind::Phone,
                    public_key: [vec![4u8], vec![7u8; 64]].concat(),
                    paired_ms: 1,
                    approved_by: CLI_DEVICE_ID.into(),
                })
                .expect("a keyed device");
            device_id
        }

        fn registered(&self, token: &str) -> String {
            let device_id = self.phone();
            register_push(&self.store, &self.devices, &ws(&device_id, 0), &register(token), 1).expect("registered");
            device_id
        }

        fn rows(&self) -> Vec<PushTargetRow> {
            self.store.lock().expect("lock").push_targets().expect("rows")
        }

        /// Poisons the store lock, as a panic of another task would.
        fn poison(&self) {
            let store = self.store.clone();
            let joined = std::thread::spawn(move || {
                let _held = store.lock();
                panic!("a fault while the store lock is held");
            })
            .join();
            assert!(joined.is_err(), "the thread panicked");
            assert!(self.store.is_poisoned());
        }

        async fn deliver(&self, sender: &Recorder, note: &Notification, now: Instant) -> Vec<String> {
            deliver(sender, &self.state, &self.store, &self.devices, "h", note, now).await;
            let mut got: Vec<String> = sender.0.lock().expect("lock").drain(..).map(|push| push.device_id).collect();
            got.sort();
            got
        }
    }

    #[derive(Default)]
    struct Recorder(std::sync::Mutex<Vec<Push>>);

    impl PushSender for Recorder {
        fn send(&self, push: Push) -> impl Future<Output = Result<PushAnswer, PushError>> + Send {
            self.0.lock().expect("lock").push(push);
            // A real sender waits for Apple: let another delivery run meanwhile.
            async {
                tokio::task::yield_now().await;
                Ok(PushAnswer::Sent)
            }
        }
    }

    fn ws(device_id: &str, connection: u64) -> Caller {
        Caller {
            device_id: device_id.into(),
            local: false,
            connection,
            peer_pid: None,
        }
    }

    fn register(token: &str) -> pb::RegisterPush {
        pb::RegisterPush {
            token: token.into(),
            environment: pb::PushEnvironment::Sandbox as i32,
            topic: "com.marclamy.bastion".into(),
        }
    }

    fn presence(active: bool, chat_id: &str) -> pb::SetPresence {
        pb::SetPresence {
            active,
            chat_id: chat_id.into(),
        }
    }

    fn note(chat_id: &str, kind: NotifyKind) -> Notification {
        Notification {
            chat_id: chat_id.into(),
            workspace_name: "w".into(),
            kind,
            tool_name: String::new(),
            deny_request_id: String::new(),
        }
    }

    fn token(n: u8) -> String {
        format!("{n:02x}").repeat(32)
    }

    fn sorted(mut ids: Vec<String>) -> Vec<String> {
        ids.sort();
        ids
    }

    /// The token at its limits: odd counts at and past the limit, and the
    /// even count one step past it.
    #[test]
    fn e707b_token_limits() {
        let world = world();
        let phone = world.phone();
        let try_token = |token: String| register_push(&world.store, &world.devices, &ws(&phone, 1), &register(&token), 1);
        try_token("a".repeat(PUSH_TOKEN_MAX_CHARS)).expect("at the limit");
        try_token("ab".into()).expect("the shortest");
        for bad in [
            "a".repeat(PUSH_TOKEN_MAX_CHARS - 1),
            "a".repeat(PUSH_TOKEN_MAX_CHARS + 1),
            "a".repeat(PUSH_TOKEN_MAX_CHARS + 2),
            "\u{e9}a".into(),
        ] {
            let error = try_token(bad.clone()).expect_err("refused");
            assert_eq!(error.code, ErrorCode::InvalidArgument);
            assert!(!error.message.contains(&bad), "{}", error.message);
        }
        assert_eq!(world.rows()[0].token, "ab");
    }

    /// The topic at its limit, one past it, and a character outside ASCII
    /// whose bytes would count as one past the limit.
    #[test]
    fn e707b_topic_limits() {
        let world = world();
        let phone = world.phone();
        let try_topic = |topic: String| {
            register_push(
                &world.store,
                &world.devices,
                &ws(&phone, 1),
                &pb::RegisterPush { topic, ..register("ab") },
                1,
            )
        };
        try_topic("A".repeat(PUSH_TOPIC_MAX)).expect("at the limit");
        for bad in [
            "a".repeat(PUSH_TOPIC_MAX + 1),
            format!("{}\u{e9}", "a".repeat(PUSH_TOPIC_MAX - 2)),
            "a+b".into(),
        ] {
            let error = try_topic(bad).expect_err("refused");
            assert_eq!(error.code, ErrorCode::InvalidArgument);
            assert!(error.message.contains("topic"), "{}", error.message);
        }
    }

    /// The environment: each number outside the two values is refused.
    #[test]
    fn e707b_environment_numbers() {
        let world = world();
        let phone = world.phone();
        for (number, good) in [(-1, false), (0, false), (1, true), (2, true), (3, false)] {
            let result = register_push(
                &world.store,
                &world.devices,
                &ws(&phone, 1),
                &pb::RegisterPush {
                    environment: number,
                    ..register("ab")
                },
                1,
            );
            match result {
                Ok(()) => assert!(good, "{number} accepted"),
                Err(error) => {
                    assert!(!good, "{number}: {error:?}");
                    assert_eq!(error.code, ErrorCode::InvalidArgument);
                }
            }
        }
        assert_eq!(world.rows()[0].environment, pb::PushEnvironment::Production);
    }

    /// The check of the caller comes before the check of the fields: a
    /// caller that is not a phone learns nothing of them.
    #[test]
    fn e707b_caller_checked_first() {
        let world = world();
        let error = register_push(&world.store, &world.devices, &ws(&new_id(), 1), &register("x"), 1).expect_err("refused");
        assert_eq!(error.code, ErrorCode::FailedPrecondition);
        assert_eq!(error.message, NOT_A_PHONE);
    }

    /// An error of the store is `INTERNAL`, for both commands, and a devices
    /// file that cannot be read refuses the caller.
    #[test]
    fn e707b_store_error_is_internal() {
        let world = world();
        let phone = world.phone();
        world.poison();
        let error = register_push(&world.store, &world.devices, &ws(&phone, 1), &register("ab"), 1).expect_err("poisoned");
        assert_eq!(error.code, ErrorCode::Internal);
        let error = remove_push(&world.store, &world.devices, &ws(&phone, 1)).expect_err("poisoned");
        assert_eq!(error.code, ErrorCode::Internal);
        world.store.clear_poison();

        std::fs::write(&world.file, "{ half").expect("a broken file");
        let error = register_push(&world.store, &world.devices, &ws(&phone, 1), &register("ab"), 1).expect_err("unread");
        assert_eq!(error.code, ErrorCode::FailedPrecondition);
    }

    /// `as_internal` keeps the cause and makes any other code `INTERNAL`.
    #[test]
    fn e707b_as_internal_keeps_the_cause() {
        let error = as_internal(EngineError::invalid("the cause"));
        assert_eq!(error.code, ErrorCode::Internal);
        assert!(error.message.contains("the cause"), "{}", error.message);
        let error = as_internal(EngineError::internal("a", "b"));
        assert_eq!(error, EngineError::internal("a", "b"));
    }

    /// The rule of the head of the file: a keyed entry, and no revoked entry
    /// of the same ID.
    #[test]
    fn e707b_may_have_pushes() {
        let entry = |device_id: &str, keyed: bool, revoked: bool| DeviceEntry {
            device_id: device_id.into(),
            name: String::new(),
            keyed,
            kind: pb::DeviceKind::Phone,
            paired_ms: 0,
            approved_by: String::new(),
            revoked,
        };
        let allowed = may_have_pushes(&[
            entry("keyed", true, false),
            entry("token", false, false),
            entry("revoked", true, true),
            entry("twice", true, false),
            entry("twice", false, true),
        ]);
        assert_eq!(allowed, HashSet::from(["keyed".to_string()]));
    }

    /// `cut` at the limit and one past it, with characters of several bytes.
    #[test]
    fn e707b_cut_limits() {
        assert_eq!(cut("\u{1f600}\u{1f600}\u{1f600}", 3), "\u{1f600}\u{1f600}\u{1f600}");
        assert_eq!(cut("\u{1f600}\u{1f600}\u{1f600}\u{1f600}", 3), "\u{1f600}\u{1f600}\u{2026}");
        assert_eq!(cut("", 1), "");
        assert_eq!(cut("ab", 1), "\u{2026}");
    }

    /// The body of `NeedsYou` past the limit by one character, the title of
    /// "New workspace", and a request ID on another kind (never a category).
    #[test]
    fn e707b_payload_edges() {
        let mut finished = note("c", NotifyKind::Finished);
        finished.deny_request_id = "r1".into();
        finished.tool_name = "Bash".into();
        let text = payload("h", &finished);
        assert!(
            !text.contains("PW_DENY_ONLY") && !text.contains("\"r\"") && !text.contains("Bash"),
            "{text}"
        );

        let mut needs = note("c", NotifyKind::NeedsYou);
        needs.tool_name = "t".repeat(PUSH_BODY_MAX - "Asks to use ".len() + 1);
        let parsed: serde_json::Value = serde_json::from_str(&payload("h", &needs)).expect("JSON");
        let body = parsed["aps"]["alert"]["body"].as_str().expect("a body");
        assert_eq!(body.chars().count(), PUSH_BODY_MAX);
        assert!(body.ends_with('\u{2026}'));
    }

    /// The request ID is kept while the whole payload is at most
    /// `APNS_PAYLOAD_MAX_BYTES`, and dropped one byte past it.
    #[test]
    fn e707b_payload_byte_limit() {
        let mut needs = note("c", NotifyKind::NeedsYou);
        needs.deny_request_id = "r".into();
        let base = payload("h", &needs).len();
        needs.deny_request_id = "r".repeat(1 + APNS_PAYLOAD_MAX_BYTES - base);
        let text = payload("h", &needs);
        assert_eq!(text.len(), APNS_PAYLOAD_MAX_BYTES);
        assert!(text.contains("PW_DENY_ONLY"));
        needs.deny_request_id.push('r');
        let text = payload("h", &needs);
        assert!(text.len() <= APNS_PAYLOAD_MAX_BYTES);
        assert!(!text.contains("PW_DENY_ONLY") && !text.contains("\"r\""), "{}", text.len());
    }

    /// Notes, point 8: no character of the general category Cc in the title
    /// or the body, removed before the cut; a name of controls alone is an
    /// empty name.
    #[test]
    fn e707b_payload_removes_controls() {
        let fields = |name: &str, tool: &str| {
            let mut needs = note("c", NotifyKind::NeedsYou);
            needs.workspace_name = name.into();
            needs.tool_name = tool.into();
            let parsed: serde_json::Value = serde_json::from_str(&payload("h", &needs)).expect("JSON");
            (
                parsed["aps"]["alert"]["title"].as_str().expect("a title").to_string(),
                parsed["aps"]["alert"]["body"].as_str().expect("a body").to_string(),
            )
        };
        assert_eq!(
            fields("a\nb\u{1}\u{7f}\u{9f}", "\u{1b}[31mBash\r"),
            ("ab".to_string(), "Asks to use [31mBash".to_string())
        );
        assert_eq!(fields("\n\t", "\u{0}"), ("New workspace".to_string(), "Needs you".to_string()));
        // Not a control: kept (a format character, and a line separator).
        assert_eq!(fields("a\u{200b}b\u{2028}", "t").0, "a\u{200b}b\u{2028}");
        // Removed before the cut: a name at the limit with controls is not cut.
        let at_limit = format!("{}\n\n", "x".repeat(PUSH_TITLE_MAX));
        assert_eq!(fields(&at_limit, "t").0, "x".repeat(PUSH_TITLE_MAX));
    }

    /// A push's `Debug` names its token by its first 8 characters only.
    #[test]
    fn e707b_push_debug_hides_the_token() {
        let push = Push {
            device_id: "d".into(),
            token: token(0xcd),
            environment: pb::PushEnvironment::Sandbox,
            topic: "t".into(),
            collapse_id: "c:failed".into(),
            payload: "{}".into(),
        };
        let text = format!("{push:?}");
        assert!(text.contains("cdcdcdcd") && !text.contains(&token(0xcd)[..9]), "{text}");
        // Notes, point 3: a short token is shown by its length alone.
        let short = Push {
            token: "0f".into(),
            ..push
        };
        let text = format!("{short:?}");
        assert!(text.contains("(2 characters)") && !text.contains("0f"), "{text}");
    }

    /// An active presence with no chat holds back the pushes of that device
    /// (rule 3) and no chat of the others (rule 2).
    #[tokio::test]
    async fn e707b_presence_with_no_chat() {
        let world = world();
        let (a, b) = (world.registered(&token(1)), world.registered(&token(2)));
        let recorder = Recorder::default();
        set_presence(&world.state, &ws(&a, 1), &presence(true, ""));
        let mut empty = note("c", NotifyKind::Failed);
        empty.chat_id = String::new();
        assert_eq!(world.deliver(&recorder, &empty, Instant::now()).await, vec![b]);
    }

    /// A closed connection that never sent a presence, and one closed
    /// twice, change nothing and never panic; the presence of another
    /// connection of the same device stays.
    #[tokio::test]
    async fn e707b_connection_closed_is_per_connection() {
        let world = world();
        let (a, b) = (world.registered(&token(1)), world.registered(&token(2)));
        let recorder = Recorder::default();
        set_presence(&world.state, &ws(&a, 1), &presence(true, "x"));
        connection_closed(&world.state, &ws(&a, 9));
        connection_closed(&world.state, &ws(&a, 2));
        connection_closed(&world.state, &ws(&a, 2));
        assert_eq!(
            world.deliver(&recorder, &note("c", NotifyKind::Failed), Instant::now()).await,
            vec![b]
        );
        connection_closed(&world.state, &ws(&a, 0));
        assert!(
            world
                .deliver(&recorder, &note("x", NotifyKind::Failed), Instant::now())
                .await
                .is_empty()
        );
    }

    /// A poisoned lock of the push state is used as it is: the hooks and
    /// `deliver` go on.
    #[tokio::test]
    async fn e707b_poisoned_state_still_serves() {
        let world = Arc::new(world());
        let a = world.registered(&token(1));
        let poisoner = world.clone();
        let joined = std::thread::spawn(move || {
            let _held = poisoner.state.inner.lock();
            panic!("a fault while the push state is held");
        })
        .join();
        assert!(joined.is_err(), "the thread panicked");
        assert!(world.state.inner.is_poisoned());
        set_presence(&world.state, &ws(&a, 1), &presence(true, "c"));
        let recorder = Recorder::default();
        assert!(
            world
                .deliver(&recorder, &note("c", NotifyKind::Failed), Instant::now())
                .await
                .is_empty()
        );
        connection_closed(&world.state, &ws(&a, 1));
        assert_eq!(
            world.deliver(&recorder, &note("c", NotifyKind::Failed), Instant::now()).await,
            vec![a]
        );
    }

    /// A store that cannot be read sends nothing and removes nothing, not
    /// even the row of a revoked device.
    #[tokio::test]
    async fn e707b_unreadable_store_sends_nothing() {
        let world = world();
        let a = world.registered(&token(1));
        world.devices.revoke(&a).expect("revoke");
        let _b = world.registered(&token(2));
        world.poison();
        let recorder = Recorder::default();
        assert!(
            world
                .deliver(&recorder, &note("c", NotifyKind::Failed), Instant::now())
                .await
                .is_empty()
        );
        world.store.clear_poison();
        assert_eq!(world.rows().len(), 2, "no row removed");
    }

    /// The start: a store that cannot be read is the error, and removes
    /// nothing.
    #[test]
    fn e707b_forget_with_a_store_error() {
        let world = world();
        let a = world.registered(&token(1));
        world.devices.revoke(&a).expect("revoke");
        world.poison();
        let error = forget_push_of_revoked(&world.store, &world.devices).expect_err("poisoned");
        assert_eq!(error.code, ErrorCode::Internal);
        world.store.clear_poison();
        assert_eq!(world.rows().len(), 1);
        forget_push_of_revoked(&world.store, &world.devices).expect("now");
        assert!(world.rows().is_empty());
    }

    /// Rule 4 at its limit: one push in `NOTIFY_MIN_GAP`, the next at the
    /// end of the gap; and the memory of old pushes is dropped once their
    /// gap is over.
    #[tokio::test]
    async fn e707b_gap_limit_and_memory() {
        let world = world();
        let a = world.registered(&token(1));
        let recorder = Recorder::default();
        let t0 = Instant::now();
        for chat in ["c1", "c2", "c3"] {
            assert_eq!(world.deliver(&recorder, &note(chat, NotifyKind::Failed), t0).await, vec![a.clone()]);
        }
        assert_eq!(world.state.inner().last_push.len(), 3);
        let late = t0 + NOTIFY_MIN_GAP - Duration::from_nanos(1);
        assert!(world.deliver(&recorder, &note("c1", NotifyKind::Failed), late).await.is_empty());
        assert_eq!(world.state.inner().last_push.len(), 3);
        let end = t0 + NOTIFY_MIN_GAP;
        assert_eq!(world.deliver(&recorder, &note("c1", NotifyKind::Failed), end).await, vec![a]);
        assert_eq!(world.state.inner().last_push.len(), 1, "only the push at the end is kept");
    }

    /// Two deliveries of one chat at once: each device gets one push.
    #[tokio::test(flavor = "multi_thread", worker_threads = 4)]
    async fn e707b_two_deliveries_at_once() {
        let world = world();
        let ids = sorted((1..=4).map(|n| world.registered(&token(n))).collect());
        let recorder = Recorder::default();
        let now = Instant::now();
        let failed = note("c", NotifyKind::Failed);
        let one = deliver(&recorder, &world.state, &world.store, &world.devices, "h", &failed, now);
        let two = deliver(&recorder, &world.state, &world.store, &world.devices, "h", &failed, now);
        tokio::join!(one, two);
        let got = sorted(recorder.0.lock().expect("lock").drain(..).map(|push| push.device_id).collect());
        assert_eq!(got, ids);
    }

    /// A presence that comes while a delivery sends still holds back the
    /// devices that come after it.
    #[tokio::test]
    async fn e707b_presence_during_delivery() {
        struct Shower<'a> {
            state: &'a PushState,
            sent: std::sync::Mutex<Vec<String>>,
        }
        impl PushSender for Shower<'_> {
            fn send(&self, push: Push) -> impl Future<Output = Result<PushAnswer, PushError>> + Send {
                set_presence(self.state, &ws(&push.device_id, 5), &presence(true, "c"));
                self.sent.lock().expect("lock").push(push.device_id);
                async { Ok(PushAnswer::Sent) }
            }
        }
        let world = world();
        let _ids: Vec<String> = (1..=3).map(|n| world.registered(&token(n))).collect();
        let shower = Shower {
            state: &world.state,
            sent: std::sync::Mutex::new(Vec::new()),
        };
        deliver(
            &shower,
            &world.state,
            &world.store,
            &world.devices,
            "h",
            &note("c", NotifyKind::Failed),
            Instant::now(),
        )
        .await;
        assert_eq!(shower.sent.lock().expect("lock").len(), 1);
    }

    /// A sender that answers the error or the answer of its token, else
    /// `Sent`, and records each device that it was handed.
    #[derive(Default)]
    struct Answers {
        sent: std::sync::Mutex<Vec<String>>,
        answers: Vec<(String, Result<PushAnswer, PushError>)>,
    }

    impl PushSender for Answers {
        fn send(&self, push: Push) -> impl Future<Output = Result<PushAnswer, PushError>> + Send {
            let answer = self
                .answers
                .iter()
                .find(|(token, _)| *token == push.token)
                .map_or(Ok(PushAnswer::Sent), |(_, answer)| answer.clone());
            self.sent.lock().expect("lock").push(push.device_id);
            async move { answer }
        }
    }

    impl Answers {
        fn take(&self) -> Vec<String> {
            sorted(self.sent.lock().expect("lock").drain(..).collect())
        }
    }

    /// Notes, point 4: a send that Apple did not take gives the device no
    /// gap: it gets the next push of the chat at once; a device that Apple
    /// took a push for waits for its gap.
    #[tokio::test]
    async fn e707b_failed_send_starts_no_gap() {
        let first = world();
        let (a, b) = (first.registered(&token(1)), first.registered(&token(2)));
        let sender = Answers {
            answers: vec![(token(1), Err(PushError::Connection("timed out".into())))],
            ..Default::default()
        };
        let t0 = Instant::now();
        let failed = note("c", NotifyKind::Failed);
        deliver(&sender, &first.state, &first.store, &first.devices, "h", &failed, t0).await;
        assert_eq!(sender.take(), sorted(vec![a.clone(), b.clone()]));
        let later = t0 + Duration::from_secs(1);
        deliver(&sender, &first.state, &first.store, &first.devices, "h", &failed, later).await;
        assert_eq!(sender.take(), vec![a.clone()], "only the device that got nothing");

        // Each other answer that is not `Sent` is the same.
        for answer in [
            Err(PushError::NoKey),
            Err(PushError::KeyRefused { reason: "x".into() }),
            Err(PushError::Refused {
                status: 500,
                reason: String::new(),
            }),
        ] {
            let world = world();
            let a = world.registered(&token(1));
            let sender = Answers {
                answers: vec![(token(1), answer)],
                ..Default::default()
            };
            deliver(&sender, &world.state, &world.store, &world.devices, "h", &failed, t0).await;
            deliver(&sender, &world.state, &world.store, &world.devices, "h", &failed, later).await;
            assert_eq!(sender.take(), vec![a.clone(), a]);
        }
    }

    /// Notes, point 4: two deliveries of one chat at once still give each
    /// device one push, whatever the order of their reads (both start after
    /// the read, so their sends interleave at each `await`).
    #[tokio::test]
    async fn e707b_two_deliveries_after_the_read() {
        let world = world();
        let ids = sorted((1..=4).map(|n| world.registered(&token(n))).collect());
        let entries = world.devices.list().expect("the list");
        let recorder = Recorder::default();
        let now = Instant::now();
        let failed = note("c", NotifyKind::Failed);
        let one = deliver_read(&recorder, &world.state, &world.store, "h", &failed, now, world.rows(), &entries);
        let two = deliver_read(&recorder, &world.state, &world.store, "h", &failed, now, world.rows(), &entries);
        tokio::join!(one, two);
        let got = sorted(recorder.0.lock().expect("lock").drain(..).map(|push| push.device_id).collect());
        assert_eq!(got, ids);
    }

    /// Notes, point 2: rule 1 removes a row only while it holds the token
    /// that was read. The phone was revoked when the rows were read, then
    /// paired again with the same ID and registered a new token before the
    /// removal: its new row stays, through `deliver` and at a start.
    #[tokio::test]
    async fn e707b_rule_1_removes_by_token() {
        let world = world();
        let phone = world.registered(&token(1));
        world.devices.revoke(&phone).expect("revoke");
        let entries = world.devices.list().expect("the list");
        let read = world.rows();
        let newer = PushTargetRow {
            token: token(2),
            ..read[0].clone()
        };
        world.store.lock().expect("lock").put_push_target(&newer).expect("a new token");
        let recorder = Recorder::default();
        deliver_read(
            &recorder,
            &world.state,
            &world.store,
            "h",
            &note("c", NotifyKind::Failed),
            Instant::now(),
            read.clone(),
            &entries,
        )
        .await;
        assert!(recorder.0.lock().expect("lock").is_empty(), "no push to a revoked device");
        assert_eq!(world.rows(), vec![newer.clone()]);
        forget_row(&world.store, &read[0]).expect("at a start");
        assert_eq!(world.rows(), vec![newer]);
        // The row that still holds the token that was read goes.
        deliver_read(
            &recorder,
            &world.state,
            &world.store,
            "h",
            &note("c", NotifyKind::Failed),
            Instant::now(),
            world.rows(),
            &entries,
        )
        .await;
        assert!(world.rows().is_empty());
    }

    /// Notes, point 5: a connection of the local socket has a number of its
    /// own, and its presence counts (the Mac app), whatever its device ID.
    #[tokio::test]
    async fn e707b_presence_of_the_local_socket_counts() {
        let world = world();
        let a = world.registered(&token(1));
        let recorder = Recorder::default();
        let mac_app = Caller {
            device_id: CLI_DEVICE_ID.into(),
            local: true,
            connection: 3,
            peer_pid: None,
        };
        set_presence(&world.state, &mac_app, &presence(true, "c"));
        assert!(
            world
                .deliver(&recorder, &note("c", NotifyKind::Failed), Instant::now())
                .await
                .is_empty()
        );
        assert_eq!(
            world.deliver(&recorder, &note("d", NotifyKind::Failed), Instant::now()).await,
            vec![a.clone()]
        );
        connection_closed(&world.state, &mac_app);
        assert_eq!(
            world.deliver(&recorder, &note("c", NotifyKind::Failed), Instant::now()).await,
            vec![a]
        );
    }

    /// Notes, point 6: the presence of a device that is revoked or gone
    /// from the devices file holds no push back; that of a device of the
    /// file does.
    #[tokio::test]
    async fn e707b_presence_of_a_revoked_device_does_not_count() {
        let world = world();
        let a = world.registered(&token(1));
        let mac = new_id();
        world.devices.issue(&mac, "MacBook").expect("a token device");
        let recorder = Recorder::default();
        set_presence(&world.state, &ws(&mac, 2), &presence(true, "c"));
        set_presence(&world.state, &ws(&new_id(), 3), &presence(true, "d"));
        assert!(
            world
                .deliver(&recorder, &note("c", NotifyKind::Failed), Instant::now())
                .await
                .is_empty(),
            "the Mac of the file shows c"
        );
        assert_eq!(
            world.deliver(&recorder, &note("d", NotifyKind::Failed), Instant::now()).await,
            vec![a.clone()],
            "a device gone from the file"
        );
        world.devices.revoke(&mac).expect("revoke");
        assert_eq!(
            world.deliver(&recorder, &note("c", NotifyKind::Failed), Instant::now()).await,
            vec![a.clone()],
            "a revoked device"
        );
        // Rule 3 too: a revoked phone that is active holds nothing back.
        let b = world.registered(&token(2));
        set_presence(&world.state, &ws(&b, 4), &presence(true, ""));
        world.devices.revoke(&b).expect("revoke");
        assert_eq!(
            world.deliver(&recorder, &note("e", NotifyKind::Failed), Instant::now()).await,
            vec![a]
        );
    }

    /// Notes, point 7: a row that cannot be read (written by hand, past the
    /// checks of the schema) is skipped and removed, at a push and at a
    /// start, and the other phones get their push. The store is a file, so
    /// that `sqlite3` can write the bad row beside the engine's connection.
    #[tokio::test]
    async fn e707b_bad_row_stops_no_push() {
        let mut world = world();
        let path = world._dir.path().join("store.db");
        world.store = Arc::new(std::sync::Mutex::new(Store::open(&path, 1).expect("the store")));
        let a = world.registered(&token(1));
        let bad_row = || {
            let output = std::process::Command::new("/usr/bin/sqlite3")
                .arg(&path)
                .arg(format!(
                    "PRAGMA ignore_check_constraints = ON; INSERT INTO push_target VALUES ('bad-device', '{}', 'staging', 't', 1);",
                    token(2)
                ))
                .output()
                .expect("sqlite3 runs");
            assert!(output.status.success(), "{}", String::from_utf8_lossy(&output.stderr));
        };
        let bad_count = |world: &World| world.store.lock().expect("lock").read_push_targets().expect("read").1.len();
        bad_row();
        assert_eq!(bad_count(&world), 1);
        let recorder = Recorder::default();
        assert_eq!(
            world.deliver(&recorder, &note("c", NotifyKind::Failed), Instant::now()).await,
            vec![a.clone()]
        );
        assert_eq!(bad_count(&world), 0, "removed at the push");
        assert_eq!(world.rows().len(), 1);

        bad_row();
        forget_push_of_revoked(&world.store, &world.devices).expect("the start goes on");
        assert_eq!(bad_count(&world), 0, "removed at the start");
        assert_eq!(world.rows().len(), 1);
    }

    fn alert_world() -> World {
        let mut host = world();
        host.state = PushState::for_host(host._dir.path().join("state"));
        host
    }

    fn mute(revision: &str, needs: bool, finished: bool, failed: bool) -> pb::ChangePhoneAlerts {
        pb::ChangePhoneAlerts {
            expected_revision: revision.into(),
            mute_needs_you: Some(needs),
            mute_finished: Some(finished),
            mute_failed: Some(failed),
        }
    }

    #[test]
    fn e3720_choices_require_a_current_key_and_complete_revision_checked_values() -> Result<(), Box<dyn std::error::Error>> {
        let host = alert_world();
        let a = host.phone();
        let b = host.phone();
        let caller = ws(&a, 1);
        let read = |who: &Caller, change| host.state.phone_alerts(&host.devices, who, change);
        assert_eq!(read(&caller, None)?, pb::PhoneAlerts::default());
        let mut local = caller.clone();
        local.local = true;
        for denied in [local, ws(&a, 0), ws(CLI_DEVICE_ID, 4), ws(&new_id(), 1)] {
            assert!(read(&denied, None).is_err());
            assert!(read(&denied, Some(mute("", false, false, false))).is_err());
        }
        let mut incomplete = mute("", true, false, true);
        incomplete.mute_finished = None;
        assert!(read(&caller, Some(incomplete)).is_err());
        let saved = read(&caller, Some(mute("", true, false, true)))?;
        assert!(saved.mute_needs_you && saved.mute_failed && !saved.mute_finished);
        assert!(bastion_protocol::ids::is_valid_id(&saved.revision));
        assert!(read(&caller, Some(mute("", false, true, false))).is_err());
        assert_eq!(read(&ws(&b, 2), None)?, pb::PhoneAlerts::default());
        let restart = PushState::for_host(host._dir.path().join("state"));
        assert_eq!(restart.phone_alerts(&host.devices, &caller, None)?, saved);
        host.devices.revoke(&a)?;
        assert!(read(&caller, None).is_err());
        assert!(read(&caller, Some(mute(&saved.revision, false, true, false))).is_err());
        Ok(())
    }

    #[test]
    fn e3720_mute_applies_to_one_device_before_the_gap_and_survives_token_rotation() -> Result<(), Box<dyn std::error::Error>> {
        let host = alert_world();
        let a = host.registered(&token(1));
        let b = host.registered(&token(2));
        let sender = Recorder::default();
        let now = Instant::now();
        let phone = ws(&a, 1);
        let both = sorted(vec![a.clone(), b.clone()]);
        let runtime = tokio::runtime::Builder::new_current_thread().enable_all().build()?;
        let deliver = |chat: &str, kind| runtime.block_on(host.deliver(&sender, &note(chat, kind), now));
        let saved = host.state.phone_alerts(&host.devices, &phone, Some(mute("", true, true, false)))?;
        register_push(&host.store, &host.devices, &phone, &register(&token(3)), 2)?;
        assert_eq!(deliver("a", NotifyKind::NeedsYou), vec![b.clone()]);
        assert_eq!(deliver("b", NotifyKind::Finished), vec![b.clone()]);
        assert_eq!(deliver("a", NotifyKind::Failed), vec![a.clone()]);
        assert_eq!(deliver("c", NotifyKind::Failed), both);
        host.state
            .phone_alerts(&host.devices, &phone, Some(mute(&saved.revision, false, false, true)))?;
        assert_eq!(deliver("d", NotifyKind::Failed), vec![b.clone()]);
        assert_eq!(deliver("d", NotifyKind::Finished), vec![a.clone()]);
        assert_eq!(deliver("e", NotifyKind::NeedsYou), both);
        set_presence(&host.state, &phone, &presence(true, "f"));
        assert!(deliver("f", NotifyKind::Finished).is_empty());
        assert_eq!(deliver("g", NotifyKind::Finished), vec![b]);
        Ok(())
    }

    #[test]
    fn e3720_corruption_isolated_and_never_replaced_or_followed() -> Result<(), Box<dyn std::error::Error>> {
        use std::fs;
        use std::os::unix::fs::{PermissionsExt, symlink};

        let host = alert_world();
        let a = host.registered(&token(1));
        let b = host.registered(&token(2));
        let caller = ws(&a, 1);
        let write = |revision: &str| {
            host.state
                .phone_alerts(&host.devices, &caller, Some(mute(revision, true, true, true)))
        };
        let saved = write("")?;
        let path = host.file.with_file_name(format!("phone-alerts-{a}.pb"));
        let target = path.with_extension("other");
        assert_eq!(fs::metadata(&path)?.permissions().mode() & 0o777, 0o600);
        fs::set_permissions(&path, fs::Permissions::from_mode(0o644))?;
        assert!(write(&saved.revision).is_err());
        fs::set_permissions(&path, fs::Permissions::from_mode(0o600))?;
        fs::hard_link(&path, &target)?;
        assert!(write(&saved.revision).is_err());
        fs::remove_file(&path)?;
        symlink(&target, &path)?;
        assert!(write(&saved.revision).is_err());
        fs::remove_file(&path)?;
        let mut bytes = fs::read(&target)?;
        bytes.push(0);
        fs::rename(&target, &path)?;
        fs::write(&path, &bytes)?;
        assert!(write(&saved.revision).is_err());
        assert_eq!(fs::read(&path)?, bytes);
        fs::write(&path, [])?;
        assert!(write("").is_err());
        let runtime = tokio::runtime::Builder::new_current_thread().enable_all().build()?;
        let sender = Recorder::default();
        let received = runtime.block_on(host.deliver(&sender, &note("a", NotifyKind::NeedsYou), Instant::now()));
        assert_eq!(received, vec![b]);
        assert_eq!(host.rows().len(), 2);
        Ok(())
    }

    #[test]
    fn e3720_two_writers_cannot_accept_the_same_revision() -> Result<(), Box<dyn std::error::Error>> {
        let host = Arc::new(alert_world());
        let a = host.phone();
        let runtime = tokio::runtime::Builder::new_current_thread().enable_all().build()?;
        let launch = |setting| {
            let host = host.clone();
            let caller = ws(&a, 1);
            runtime.spawn_blocking(move || {
                host.state
                    .phone_alerts(&host.devices, &caller, Some(mute("", false, setting, false)))
            })
        };
        let first = launch(true);
        let second = launch(false);
        let (left, right) = runtime.block_on(async { tokio::join!(first, second) });
        let (left, right) = (left?, right?);
        assert_ne!(left.is_ok(), right.is_ok());
        let actual = host.state.phone_alerts(&host.devices, &ws(&a, 1), None)?;
        assert_eq!(actual, left.or(right)?);
        Ok(())
    }

    #[test]
    fn e3739_review_choices_are_opt_in_independent_and_only_for_the_live_phone() -> Result<(), Box<dyn std::error::Error>> {
        let host = alert_world();
        let a = host.phone();
        let b = host.phone();
        let first = ws(&a, 1);
        let mut local = first.clone();
        local.local = true;
        let change = pb::ChangeReviewAlerts {
            expected_revision: String::new(),
            ready_to_merge: Some(true),
            merged: Some(false),
        };
        let request = |caller: &Caller, update| host.state.review_alerts(&host.devices, caller, update);
        for denied in [local, ws(&a, 0), ws(CLI_DEVICE_ID, 4), ws(&new_id(), 1)] {
            assert!(request(&denied, None).is_err());
            assert!(request(&denied, Some(change.clone())).is_err());
        }
        let incomplete = pb::ChangeReviewAlerts {
            merged: None,
            ..change.clone()
        };
        assert!(request(&first, Some(incomplete)).is_err());
        assert_eq!(request(&first, None)?, pb::ReviewAlerts::default());
        let alerts = host.state.phone_alerts(&host.devices, &first, Some(mute("", false, true, true)))?;
        let saved = request(&first, Some(change.clone()))?;
        assert!(saved.ready_to_merge && !saved.merged);
        assert!(bastion_protocol::ids::is_valid_id(&saved.revision));
        assert!(request(&first, Some(change)).is_err());
        assert_eq!(request(&ws(&b, 2), None)?, pb::ReviewAlerts::default());
        let next = pb::ChangeReviewAlerts {
            expected_revision: saved.revision.clone(),
            ready_to_merge: Some(false),
            merged: Some(true),
        };
        let restart = PushState::for_host(host._dir.path().join("state"));
        assert_eq!(restart.review_alerts(&host.devices, &first, None)?, saved);
        let updated = request(&first, Some(next.clone()))?;
        assert_ne!(saved.revision, updated.revision);
        assert!(updated.merged && !updated.ready_to_merge);
        assert_eq!(request(&first, None)?, updated);
        assert_eq!(host.state.phone_alerts(&host.devices, &first, None)?, alerts);
        host.devices.revoke(&a)?;
        assert!(request(&first, None).is_err());
        assert!(
            request(
                &first,
                Some(pb::ChangeReviewAlerts {
                    expected_revision: updated.revision,
                    ..next
                })
            )
            .is_err()
        );
        Ok(())
    }

    #[test]
    fn e3739_untrusted_files_are_neither_read_nor_replaced() -> Result<(), Box<dyn std::error::Error>> {
        use std::os::unix::fs::{PermissionsExt, symlink};
        let host = alert_world();
        let id = host.phone();
        let caller = ws(&id, 1);
        let path = host._dir.path().join("state").join(format!("review-alerts-{id}.pb"));
        let other = host._dir.path().join("other");
        let change = pb::ChangeReviewAlerts {
            expected_revision: String::new(),
            ready_to_merge: Some(true),
            merged: Some(true),
        };
        let request = |update| host.state.review_alerts(&host.devices, &caller, update);
        let saved = request(Some(change.clone()))?;
        let valid = std::fs::read(&path)?;
        assert_eq!(std::fs::metadata(&path)?.permissions().mode() & 0o777, 0o600);
        let again = pb::ChangeReviewAlerts {
            expected_revision: saved.revision,
            ..change
        };
        let refuses = || {
            assert!(request(None).is_err());
            assert!(request(Some(again.clone())).is_err());
        };
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o644))?;
        refuses();
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600))?;
        std::fs::hard_link(&path, &other)?;
        refuses();
        std::fs::remove_file(&path)?;
        symlink(&other, &path)?;
        refuses();
        assert_eq!(std::fs::read(&other)?, valid);
        std::fs::remove_file(&path)?;
        for invalid in [Vec::new(), vec![0xff], [valid.as_slice(), &[0u8]].concat()] {
            std::fs::write(&path, &invalid)?;
            std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600))?;
            refuses();
            assert_eq!(std::fs::read(&path)?, invalid);
        }
        Ok(())
    }

    fn review_snapshot() -> pb::HostSnapshot {
        let project_id = new_id();
        pb::HostSnapshot {
            projects: vec![pb::Project {
                project_id: project_id.clone(),
                origin_url: "git@github.com:private-team/secret-name.git".to_owned(),
                created_ms: 1,
                kind: pb::ProjectKind::Git as i32,
                ..Default::default()
            }],
            workspaces: vec![pb::Workspace {
                workspace_id: new_id(),
                project_id,
                name: "private-name".to_owned(),
                state: pb::WorkspaceState::Ready as i32,
                created_ms: 2,
                branch: "private-branch".to_owned(),
                ..Default::default()
            }],
            ..Default::default()
        }
    }

    fn review_progress(snapshot: &pb::HostSnapshot, stage: pb::WorkspaceStage, updated_ms: u64) -> pb::WorkspaceProgress {
        let review = pb::PullRequest {
            number: 9,
            url: "https://github.com/private-team/secret-name/pull/9".to_owned(),
            state: if stage == pb::WorkspaceStage::Merged {
                pb::PullRequestState::Merged
            } else {
                pb::PullRequestState::Open
            } as i32,
            review_decision: if stage == pb::WorkspaceStage::InReview {
                "REVIEW_REQUIRED"
            } else {
                "APPROVED"
            }
            .to_owned(),
            merge_state: "CLEAN".to_owned(),
            ..Default::default()
        };
        let row = crate::progress::progress(&crate::progress::Facts {
            workspace: snapshot.workspaces[0].clone(),
            git: Some(pb::GitState {
                pull_request: Some(review),
                ..Default::default()
            }),
            now_ms: updated_ms,
            ..Default::default()
        });
        assert_eq!(row.stage(), stage);
        row
    }

    #[test]
    fn e3740_only_a_verified_transition_of_the_same_review_can_send_an_alert() {
        use pb::WorkspaceStage::{InReview, Merged, ReadyToMerge};
        let state = PushState::default();
        let mut snapshot = review_snapshot();
        let first = review_progress(&snapshot, InReview, 10);
        let ready = review_progress(&snapshot, ReadyToMerge, 11);
        let merged = review_progress(&snapshot, Merged, 12);
        assert!(state.review_changed(&snapshot, &ready).is_none());
        assert!(state.review_changed(&snapshot, &first).is_none());
        snapshot.workspace_progress = vec![first.clone()];
        assert!(state.review_changed(&snapshot, &ready).is_some());
        snapshot.workspace_progress = vec![ready.clone()];
        assert!(state.review_changed(&snapshot, &ready).is_none());
        assert!(state.review_changed(&snapshot, &merged).is_some());
        snapshot.workspace_progress = vec![merged.clone()];
        assert!(state.review_changed(&snapshot, &merged).is_none());
        let reset = |snapshot: &mut pb::HostSnapshot| {
            assert!(state.review_changed(snapshot, &first).is_none());
            snapshot.workspace_progress = vec![first.clone()];
        };
        for edit in [
            |row: &mut pb::WorkspaceProgress| row.updated_ms = 9,
            |row: &mut pb::WorkspaceProgress| row.left.push(row.left[0].clone()),
            |row: &mut pb::WorkspaceProgress| row.left.retain(|step| step.id != "merge"),
            |row: &mut pb::WorkspaceProgress| row.left[0].state = pb::LeftState::NotDone as i32,
            |row: &mut pb::WorkspaceProgress| {
                for step in &mut row.left {
                    step.url = step.url.replace("pull/9", "pull/10");
                }
            },
            |row: &mut pb::WorkspaceProgress| {
                for step in &mut row.left {
                    step.url = step.url.replace("github.com", "github.com.example");
                }
            },
        ] {
            reset(&mut snapshot);
            let mut invalid = ready.clone();
            edit(&mut invalid);
            assert!(state.review_changed(&snapshot, &invalid).is_none());
        }

        for edit in [
            |host: &mut pb::HostSnapshot| host.workspaces[0].branch.push('2'),
            |host: &mut pb::HostSnapshot| host.workspaces[0].created_ms += 1,
            |host: &mut pb::HostSnapshot| host.workspaces[0].move_id = new_id(),
            |host: &mut pb::HostSnapshot| host.workspaces[0].state = pb::WorkspaceState::Archived as i32,
            |host: &mut pb::HostSnapshot| host.projects[0].chief = true,
            |host: &mut pb::HostSnapshot| host.projects[0].origin_url = "https://github.com/different/repo".to_owned(),
            |host: &mut pb::HostSnapshot| host.projects.push(host.projects[0].clone()),
            |host: &mut pb::HostSnapshot| host.workspace_progress.push(host.workspace_progress[0].clone()),
        ] {
            reset(&mut snapshot);
            let mut changed = snapshot.clone();
            edit(&mut changed);
            assert!(state.review_changed(&changed, &ready).is_none());
        }
        reset(&mut snapshot);
        state.forget_review(&ready.workspace_id);
        assert!(state.review_changed(&snapshot, &ready).is_none());
        reset(&mut snapshot);
        assert!(state.review_changed(&snapshot, &merged).is_some());
    }

    #[test]
    fn e3740_reviews_need_consent_at_delivery_and_never_own_a_chat_gap() -> Result<(), Box<dyn std::error::Error>> {
        use pb::WorkspaceStage::{InReview, Merged, ReadyToMerge};
        let host = alert_world();
        let a = host.registered(&token(1));
        let b = host.registered(&token(2));
        let phone = ws(&a, 1);
        let mut snapshot = review_snapshot();
        let first = review_progress(&snapshot, InReview, 10);
        let ready = review_progress(&snapshot, ReadyToMerge, 11);
        let merged = review_progress(&snapshot, Merged, 12);
        assert!(host.state.review_changed(&snapshot, &first).is_none());
        snapshot.workspace_progress = vec![first];
        let event = host.state.review_changed(&snapshot, &ready).ok_or("no ready event")?;
        snapshot.workspace_progress = vec![ready];
        let last = host.state.review_changed(&snapshot, &merged).ok_or("no merged event")?;
        let now = Instant::now();
        let runtime = tokio::runtime::Builder::new_current_thread().enable_all().build()?;
        let recorder = Recorder::default();
        let send = |review: &reviews::Review, current: bool, at| {
            runtime.block_on(send_to_phones(
                &recorder,
                &host.state,
                &host.store,
                &host.devices,
                "owner",
                Delivery::Review(review, &|| current),
                at,
            ));
            std::mem::take(&mut *lock(&recorder.0))
        };
        assert!(send(&event, true, now).is_empty());
        let allow = pb::ChangeReviewAlerts {
            expected_revision: String::new(),
            ready_to_merge: Some(true),
            merged: Some(false),
        };
        let saved = host.state.review_alerts(&host.devices, &phone, Some(allow.clone()))?;
        set_presence(&host.state, &phone, &presence(true, ""));
        assert!(send(&event, true, now).is_empty());
        set_presence(&host.state, &phone, &presence(false, ""));
        assert!(send(&event, false, now).is_empty());
        let delivered = send(&event, true, now);
        assert_eq!(delivered.len(), 1);
        assert_eq!(delivered[0].device_id, a);
        assert_eq!(delivered[0].collapse_id, event.thread());
        let body: serde_json::Value = serde_json::from_str(&delivered[0].payload)?;
        assert_eq!(
            body,
            serde_json::json!({
                "aps": {"alert":{"title":"Bastion", "body":"A pull request is ready to merge."}, "sound":"default", "thread-id":event.thread()},
                "pw": {"v":2,"k":"readyToMerge"}
            })
        );

        assert!(send(&event, true, now).is_empty());
        assert!(send(&last, true, now).is_empty());
        assert_eq!(
            runtime.block_on(host.deliver(&recorder, &note(&snapshot.workspaces[0].workspace_id, NotifyKind::Finished), now)),
            sorted(vec![a.clone(), b])
        );
        host.state.review_alerts(
            &host.devices,
            &phone,
            Some(pb::ChangeReviewAlerts {
                expected_revision: saved.revision,
                merged: Some(true),
                ..allow
            }),
        )?;
        let sent = send(&last, true, now);
        assert_eq!(sent.len(), 1);
        assert_eq!(sent[0].device_id, a);
        assert!(sent[0].payload.contains("was merged."));
        host.devices.revoke(&a)?;
        assert!(send(&last, true, now + NOTIFY_MIN_GAP).is_empty());
        assert!(host.rows().iter().all(|row| row.device_id != a));
        Ok(())
    }
}
