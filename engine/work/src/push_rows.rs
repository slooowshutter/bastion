//! Card E707b. Push rows, the commands `register_push`, `remove_push` and
//! `set_presence`, the presence of each connection, the choice of the
//! devices that get a push, and its payload (CONTRACTS-7.md 7.3, 7.4, 12.2,
//! 12.3).
//!
//! The rows are in the SQLite store (`pitwall_store::push`), the presence in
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
//! entry (`keyed`) of its ID and no entry of its ID is `revoked`.

use std::future::Future;
use std::time::Instant;

use pitwall_core::EngineError;
use pitwall_net::devices::DeviceStore;
use pitwall_protocol::not_built;
use pitwall_protocol::pb;
use pitwall_store::{SharedStore, Store, StoreError};
use pitwall_term::registry::Caller;

use crate::push::Notification;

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
        let token: String = self.token.chars().take(8).collect();
        f.debug_struct("Push")
            .field("device_id", &self.device_id)
            .field("token", &format_args!("{token}…"))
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
    _private: (),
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
    _store: &SharedStore,
    _devices: &DeviceStore,
    _caller: &Caller,
    _register: &pb::RegisterPush,
    _now_ms: u64,
) -> Result<(), EngineError> {
    not_built("E707b")
}

/// `remove_push` (7.3): the same check of `caller` as `register_push`
/// (`FAILED_PRECONDITION` `NOT_A_PHONE`), then removes the row of
/// `caller.device_id`. No row: `Ok` too. Safe to repeat.
pub fn remove_push(_store: &SharedStore, _devices: &DeviceStore, _caller: &Caller) -> Result<(), EngineError> {
    not_built("E707b")
}

/// `set_presence` (7.4), from any caller: keeps `active` and `chat_id` for
/// the connection `caller.connection`, in place of the one before, with the
/// device `caller.device_id`. It never fails (the result is `done`). A
/// caller with the connection 0 (a call of `Upper::execute`, which has no
/// connection) changes nothing: no `connection_closed` would ever end its
/// presence.
pub fn set_presence(_state: &PushState, _caller: &Caller, _presence: &pb::SetPresence) {
    not_built("E707b")
}

/// The connection of `caller` ended (`Upper::connection_closed`): its
/// presence is forgotten (7.4). A hook on the path of every connection
/// (CONTRACTS-7.md 15.2): until card E707b it does nothing.
pub fn connection_closed(_state: &PushState, _caller: &Caller) {}

/// At each start of the engine (12.2): reads `devices.list()` once, then
/// removes each row whose device may not have pushes (see the head of this
/// file: revoked, gone from `devices.json`, or made a token device again).
/// A devices file that cannot be read or does not parse removes nothing:
/// the answer is that error (the engine logs it with its cause). An error of
/// the store is the error too. Each store call takes the lock alone
/// (`locked`). A hook on the path of every start (CONTRACTS-7.md 15.2):
/// until card E707b it does nothing.
pub fn forget_push_of_revoked(_store: &SharedStore, _devices: &DeviceStore) -> Result<(), EngineError> {
    Ok(())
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
pub fn payload(_host_id: &str, _notification: &Notification) -> String {
    not_built("E707b")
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
/// push (rule 4) when `send` was called for it. `Gone` removes the row with
/// `remove_push_token` (only while it holds that token). An error of `send`
/// is logged by the sender: it changes nothing here. An error of a later
/// store call (a removal) is logged with its cause, and the others go on.
/// The store and the devices file are read on a blocking thread; the store
/// lock is taken for each store call alone (`locked`), never across a
/// `send`, so a `send` that is slow or that registers a new token meanwhile
/// never waits for this function.
pub async fn deliver<S: PushSender>(
    _sender: &S,
    _state: &PushState,
    _store: &SharedStore,
    _devices: &DeviceStore,
    _host_id: &str,
    _notification: &Notification,
    _now: Instant,
) {
    not_built("E707b")
}

/// One store call under the store lock, and the lock is let go at once. The
/// only place where the code of this card takes the lock (see the head of
/// this file). A poisoned lock is `INTERNAL`; an error of the store is
/// turned into an `EngineError` with its cause.
#[allow(dead_code)] // The bodies of card E707b use it; that card removes this line.
fn locked<T>(store: &SharedStore, call: impl FnOnce(&Store) -> Result<T, StoreError>) -> Result<T, EngineError> {
    let store = store
        .lock()
        .map_err(|_| EngineError::internal("the store", "its lock is poisoned"))?;
    Ok(call(&store)?)
}
