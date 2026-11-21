//! Card E714 (lead). The pairing book: the offer, the claim of the asker,
//! the failed tries of the offer and of each peer address, a contested
//! offer, the kept outcomes, expiry, and the listen addresses.
//! CONTRACTS-7.md sections 4.2 to 4.4, 3.1 and 12.3.
//!
//! The book lives in memory only, in an `Arc` of `DeviceStore`
//! (`DeviceStore::pair_book`). It holds no `Registry`: each method that
//! publishes takes `&Registry` and publishes `pair_offer_upserted` and
//! `pair_offer_ended` through `Registry::publish`, which also sets
//! `HostSnapshot.pair_offer` (unset when no offer lives) in the same step
//! (4.5). No event, no snapshot and no log line holds the code or the pair
//! key.
//!
//! Time comes from outside: every method that reads the time takes `now`
//! (milliseconds since 1970 on the clock of the host), and the callers take
//! it from `PairBook::now`, whose clock a test replaces (`set_clock`). Expiry
//! is lazy: each method that takes `now` first ends the offer when its
//! `expires_ms` is not above `now` (`EXPIRED`), and drops the kept outcomes
//! whose offer ended `PAIR_OFFER_TTL` or more before `now`. Besides, the task
//! of `pair_answer.rs` calls `expire` at `next_expiry`.
//!
//! One `std::sync::Mutex` guards the offer and the kept outcomes. Every
//! method takes it for its whole step and never holds it across an await
//! (none is async). `allow` holds it across the write of `devices.json`, so
//! no other end of the offer happens in between (4.5, D74). So a call of the
//! book can wait on a file lock: async callers (`pair_wire.rs`,
//! `pair_answer.rs` and its expiry task) make every call that takes the lock
//! inside `tokio::task::spawn_blocking`, with clones of the `DeviceStore` and
//! the `Registry` (AGENTS rule 9). `now`, `set_clock`, `changed`,
//! `set_addresses`, `listen_addresses`, `addresses` and `claim_expiry_task`
//! take no lock of the offer and may be called from async code.
//!
//! A lock found poisoned (a panic while it was held) is taken back with
//! `into_inner`, as `set_addresses` does.
//!
//! **When an offer ends** with an outcome (4.4): (1) when it has an asker,
//! the waiter of the asker's connection, if one is open, gets
//! `WaitEnd::Outcome` with the outcome to send (`CANCELED` in place of
//! `REPLACED` and `CONTESTED`), and the book keeps the outcome: the claim,
//! the `pair_pending` that it sent, and the outcome sent, for
//! `PAIR_OFFER_TTL` after the end; (2) it publishes `pair_offer_ended {
//! offer_id, outcome }` with the outcome as it is, and clears
//! `HostSnapshot.pair_offer`; (3) it forgets the pair key. An offer with no
//! asker ends the same way, with no waiter and no kept outcome.

use std::collections::{HashMap, HashSet};
use std::net::{IpAddr, SocketAddr};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{SystemTime, UNIX_EPOCH};

use pitwall_core::EngineError;
use pitwall_core::limits::{DEVICE_NAME_MAX, PAIR_ADDRESSES_MAX, PAIR_OFFER_TTL, PAIR_TRIES_MAX, PAIR_TRIES_PER_PEER_MAX};
use pitwall_protocol::ids::new_id;
use pitwall_protocol::pb;
use pitwall_protocol::pb::host_event::Event;
use pitwall_term::registry::Registry;
use subtle::ConstantTimeEq;
use tokio::sync::{Notify, oneshot};

use crate::keys;

const REFUSED: &str = "Pairing refused.";
const PAIRED_ALREADY: &str = "This device ID is paired already.";
const NO_ASKER: &str = "No phone asks on this code now.";

/// The key of the request proof when no offer lives (4.3 step 7): only the
/// cost of the check matters, so any fixed value does.
const DUMMY_KEY: [u8; 32] = [0x5a; 32];

/// `PAIR_OFFER_TTL` in milliseconds.
fn ttl_ms() -> u64 {
    u64::try_from(PAIR_OFFER_TTL.as_millis()).unwrap_or(u64::MAX)
}

/// The live offer. The pair key lives here only, and goes with the offer.
struct Offer {
    offer_id: String,
    pair_key: [u8; 32],
    expires_ms: u64,
    created_by: String,
    tries: u32,
    peer_tries: HashMap<IpAddr, u32>,
    /// Peers whose "no longer count" line was written for this offer.
    peers_told: HashSet<IpAddr>,
    asker: Option<Live>,
}

/// The asker of the live offer, with its first `pair_pending` and the wait
/// of its connection.
struct Live {
    asker: Asker,
    pending: pb::PairPending,
    ticket: u64,
    waiter: Option<oneshot::Sender<WaitEnd>>,
}

/// The outcome sent to the asker of an ended offer (4.4).
struct Kept {
    claim: Claim,
    pending: pb::PairPending,
    outcome: pb::PairOutcome,
    ended_ms: u64,
}

/// What a step of the book has to say outside: events and wakes, sent in
/// their order after the lock of the book is released.
enum Out {
    Event(Box<Event>),
    Wake(oneshot::Sender<WaitEnd>, WaitEnd),
}

#[derive(Default)]
struct State {
    offer: Option<Offer>,
    kept: Vec<Kept>,
    next_ticket: u64,
    outbox: Vec<Out>,
    /// `next_expiry` may have moved since the last flush.
    moved: bool,
}

impl State {
    fn ticket(&mut self) -> u64 {
        self.next_ticket += 1;
        self.next_ticket
    }

    /// The lazy expiry (3.1).
    fn expire(&mut self, now: u64) {
        if self.offer.as_ref().is_some_and(|o| o.expires_ms <= now) {
            self.end(now, pb::PairOutcome::Expired);
        }
        let ttl = ttl_ms();
        self.kept.retain(|k| now < k.ended_ms.saturating_add(ttl));
    }

    /// Ends the live offer with `outcome` (4.4): the waiter gets the outcome
    /// to send, the outcome is kept, the end is published, the pair key goes.
    fn end(&mut self, now: u64, outcome: pb::PairOutcome) {
        let Some(mut offer) = self.offer.take() else {
            return;
        };
        if let Some(live) = offer.asker.take() {
            let sent = match outcome {
                pb::PairOutcome::Replaced | pb::PairOutcome::Contested => pb::PairOutcome::Canceled,
                other => other,
            };
            if let Some(waiter) = live.waiter {
                self.outbox.push(Out::Wake(waiter, WaitEnd::Outcome(sent)));
            }
            self.kept.push(Kept {
                claim: live.asker.claim,
                pending: live.pending,
                outcome: sent,
                ended_ms: now,
            });
        }
        self.outbox.push(Out::Event(Box::new(Event::PairOfferEnded(pb::PairOfferEnded {
            offer_id: offer.offer_id.clone(),
            outcome: outcome as i32,
        }))));
        // Best effort only: `take` moved the key, so this clears the moved
        // copy, and the compiler may drop the write. The workspace has no
        // crate for a sure wipe, and rule 4 allows none. The key is gone from
        // the book all the same (4.4 (3)).
        offer.pair_key.fill(0);
        self.moved = true;
    }

    /// Publishes the live offer as it is now.
    fn upserted(&mut self) {
        if let Some(offer) = &self.offer {
            let info = info_of(offer);
            self.outbox.push(Out::Event(Box::new(Event::PairOfferUpserted(info))));
        }
    }
}

fn info_of(offer: &Offer) -> pb::PairOfferInfo {
    pb::PairOfferInfo {
        offer_id: offer.offer_id.clone(),
        expires_ms: offer.expires_ms,
        created_by: offer.created_by.clone(),
        asker: offer.asker.as_ref().map(|live| pb::PairAsker {
            device_id: live.asker.claim.device_id.clone(),
            name: live.asker.name.clone(),
            kind: live.asker.kind as i32,
            machine: live.asker.machine.clone(),
            asked_ms: live.asker.asked_ms,
            connected: live.asker.connected,
        }),
    }
}

/// The four fields of two claims are equal, compared in constant time.
fn same_claim(a: &Claim, b: &Claim) -> bool {
    let same = a.device_id.as_bytes().ct_eq(b.device_id.as_bytes())
        & a.public_key.ct_eq(&b.public_key)
        & a.client_nonce.ct_eq(&b.client_nonce)
        & a.proof.ct_eq(&b.proof);
    same.into()
}

#[cfg(test)]
thread_local! {
    /// The calls of `request_holds` on this thread (tests count them, to
    /// see that "no offer" pays the same HMAC as a wrong proof).
    static HOLDS_CALLS: std::cell::Cell<u32> = const { std::cell::Cell::new(0) };
}

/// True when the request proof of `ask` holds with `pair_key`. Fields that
/// do not make an input (pair_wire.rs checked them) do not hold.
fn request_holds(pair_key: &[u8; 32], ask: &Ask) -> bool {
    #[cfg(test)]
    HOLDS_CALLS.with(|calls| calls.set(calls.get() + 1));
    let claim = &ask.claim;
    match keys::request_input(&claim.device_id, ask.kind as i32, &claim.public_key, &claim.client_nonce, &ask.name) {
        Ok(input) => keys::hmac_verify(pair_key, &input, &claim.proof),
        Err(cause) => {
            tracing::debug!(error = %cause, "a pairing request whose fields make no proof input");
            false
        }
    }
}

fn not_found() -> EngineError {
    EngineError::not_found(NO_ASKER)
}

/// A scalar that the name rule forbids (CONTRACTS-7.md section 1, "Name
/// rule"). U+200C and U+200D are allowed. Public for `pitwall machine`,
/// which cleans what a machine prints with it (CONTRACTS-8.md 4.1 rule 5).
pub fn forbidden(c: char) -> bool {
    matches!(
        u32::from(c),
        0x00..=0x1F
            | 0x7F..=0x9F
            | 0xAD
            | 0x61C
            | 0x180E
            | 0x200B
            | 0x200E
            | 0x200F
            | 0x2028..=0x202E
            | 0x2060..=0x2064
            | 0x2066..=0x206F
            | 0xFEFF
            | 0xFFF9..=0xFFFB
            | 0xE0001
            | 0xE0020..=0xE007F
    )
}

/// The host name of `pair_pending` (section 1, "Name rule"; 4.3 step 9): the
/// forbidden scalars taken out, cut to `DEVICE_NAME_MAX` characters, and
/// `host` when nothing is left. `pair_answer` uses it for the host name of
/// the pair link (5.1), so the rule is written once.
pub fn clean_host_name(name: &str) -> String {
    let clean: String = name.chars().filter(|&c| !forbidden(c)).take(DEVICE_NAME_MAX).collect();
    if clean.is_empty() { "host".into() } else { clean }
}

/// The check of a device name by the name rule (section 1, "Name rule"; 4.3
/// step 3), in the order of the rule: empty ("The name is empty."), then the
/// first forbidden scalar ("The name can't hold U+XXXX.", 4 to 6 upper-case
/// hex digits), then longer than `DEVICE_NAME_MAX` characters ("The name is
/// longer than <DEVICE_NAME_MAX> characters."). `Ok` when the name passes.
/// Public for `pitwall machine install --device-name` (CONTRACTS-8.md 4.2,
/// `PW_NAME`).
pub fn check_device_name(name: &str) -> Result<(), String> {
    if name.is_empty() {
        return Err("The name is empty.".into());
    }
    if let Some(bad) = name.chars().find(|&c| forbidden(c)) {
        return Err(format!("The name can't hold U+{:04X}.", u32::from(bad)));
    }
    if name.chars().count() > DEVICE_NAME_MAX {
        return Err(format!("The name is longer than {DEVICE_NAME_MAX} characters."));
    }
    Ok(())
}

const REDACTED: &str = "<redacted>";

/// The fields of a `pair_pending` that hold no secret: no `host_nonce`, no
/// `proof`.
struct PendingDebug<'a>(&'a pb::PairPending);

impl std::fmt::Debug for PendingDebug<'_> {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("PairPending")
            .field("host_id", &self.0.host_id)
            .field("host_name", &self.0.host_name)
            .field("host_time_ms", &self.0.host_time_ms)
            .field("expires_ms", &self.0.expires_ms)
            .field("host_nonce", &REDACTED)
            .field("proof", &REDACTED)
            .finish_non_exhaustive()
    }
}

/// A clock: milliseconds since 1970.
pub type Clock = Arc<dyn Fn() -> u64 + Send + Sync>;

/// The claim of a request (4.3): its `device_id`, `public_key`,
/// `client_nonce` and `proof`, compared byte for byte.
#[derive(Clone, PartialEq, Eq)]
pub struct Claim {
    pub device_id: String,
    pub public_key: Vec<u8>,
    pub client_nonce: Vec<u8>,
    pub proof: Vec<u8>,
}

/// Shows no nonce and no proof: the proof allows an offline search of the
/// code.
impl std::fmt::Debug for Claim {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Claim")
            .field("device_id", &self.device_id)
            .field("public_key", &self.public_key)
            .field("client_nonce", &REDACTED)
            .field("proof", &REDACTED)
            .finish()
    }
}

/// A `pair_request` whose fields passed 4.3 step 3, as `pair_wire.rs` gives
/// it to the book.
#[derive(Debug, Clone)]
pub struct Ask {
    pub claim: Claim,
    pub name: String,
    /// `PHONE` or `MAC`.
    pub kind: pb::DeviceKind,
    /// `PeerIdentity::machine_name` of the peer; empty when not known.
    pub machine: String,
    /// The address of the peer: the key of the tries of each peer (4.3 step 8).
    pub peer: IpAddr,
}

/// What the book needs from the host to make a `pair_pending` (4.3 step 9).
/// The addresses are the book's own (`addresses`).
#[derive(Debug, Clone)]
pub struct PendingParts {
    pub host_id: String,
    /// The host name. The book cuts it to `DEVICE_NAME_MAX` characters.
    pub host_name: String,
    /// The public host key: `P256_PUBLIC_KEY_BYTES`.
    pub host_key: Vec<u8>,
}

/// The device that proved the code of the live offer (4.3 step 9).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Asker {
    pub claim: Claim,
    pub name: String,
    pub kind: pb::DeviceKind,
    pub machine: String,
    pub asked_ms: u64,
    /// A connection of this device waits on the host now.
    pub connected: bool,
}

/// What `begin` made. The code goes only into the answer of `begin_pairing`.
#[derive(Clone, PartialEq, Eq)]
pub struct NewOffer {
    pub offer_id: String,
    /// `PAIR_CODE_CHARS` characters of Crockford base32, upper case, no dash.
    pub code: String,
    pub expires_ms: u64,
}

/// Shows no code.
impl std::fmt::Debug for NewOffer {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("NewOffer")
            .field("offer_id", &self.offer_id)
            .field("code", &REDACTED)
            .field("expires_ms", &self.expires_ms)
            .finish()
    }
}

/// How the wait of an asker's connection ends.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum WaitEnd {
    /// The offer ended: send `pair_result` with this outcome (already
    /// `CANCELED` in place of `REPLACED` and `CONTESTED`), signed, and close.
    Outcome(pb::PairOutcome),
    /// A redial with the same claim took the place of this connection (4.3
    /// step 5): close with no message, and do not call `disconnected`.
    Replaced,
}

/// The wait of one asker's connection. A sender dropped with no value means
/// that the book forgot the offer: the connection closes with no message.
pub type Waiter = oneshot::Receiver<WaitEnd>;

/// The answer of the book to a request (4.3 steps 4 to 9).
pub enum AskAnswer {
    /// Step 4, a kept outcome has this claim: send `pending` (every field as
    /// the first time, `host_time_ms` of `now`), then `pair_result` with
    /// `outcome`, signed, and close.
    Kept {
        pending: pb::PairPending,
        outcome: pb::PairOutcome,
    },
    /// Step 5 (the asker redials: the older connection got
    /// `WaitEnd::Replaced`, `pending` is the first one with `host_time_ms`
    /// of `now`) or step 9 (a new asker: a new `host_nonce` and the pending
    /// proof). Send `pending`, then serve the table of 4.4 with `ticket`
    /// until `wait` ends.
    Waiting {
        pending: pb::PairPending,
        ticket: u64,
        wait: Waiter,
    },
    /// Steps 6, 7 and 8: `reject` `PAIR_REFUSED` with this `message`
    /// ("This device ID is paired already." or "Pairing refused."), close.
    Refused { message: String },
}

/// Shows no `host_nonce` and no proof of the `pair_pending`.
impl std::fmt::Debug for AskAnswer {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            AskAnswer::Kept { pending, outcome } => f
                .debug_struct("Kept")
                .field("pending", &PendingDebug(pending))
                .field("outcome", outcome)
                .finish(),
            AskAnswer::Waiting { pending, ticket, wait } => f
                .debug_struct("Waiting")
                .field("pending", &PendingDebug(pending))
                .field("ticket", ticket)
                .field("wait", wait)
                .finish(),
            AskAnswer::Refused { message } => f.debug_struct("Refused").field("message", message).finish(),
        }
    }
}

/// The pairing book of one engine (CONTRACTS-7.md 12.3). At most one offer.
pub struct PairBook {
    /// The listen addresses that `ws.rs` gave (3.1).
    listen: Mutex<Vec<SocketAddr>>,
    clock: Mutex<Clock>,
    /// Woken at each change that moves `next_expiry`, and by `set_clock`.
    changed: Notify,
    /// The expiry task of `pair_answer.rs` was started for this book.
    expiry_started: AtomicBool,
    /// The offer, the kept outcomes and the outbox.
    state: Mutex<State>,
    /// Keeps the outbox in its order when two steps flush at once. Taken
    /// before `state`, never while `state` is held.
    flushing: Mutex<()>,
    _private: (),
}

impl std::fmt::Debug for PairBook {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("PairBook")
    }
}

impl Default for PairBook {
    fn default() -> PairBook {
        PairBook::new()
    }
}

impl PairBook {
    /// An empty book: no offer, no kept outcome, no address, the clock of
    /// the system.
    pub fn new() -> PairBook {
        PairBook {
            listen: Mutex::new(Vec::new()),
            clock: Mutex::new(Arc::new(system_now)),
            changed: Notify::new(),
            expiry_started: AtomicBool::new(false),
            state: Mutex::new(State::default()),
            flushing: Mutex::new(()),
            _private: (),
        }
    }

    /// Replaces the clock (tests), and wakes the expiry task so that it reads
    /// the new time.
    pub fn set_clock(&self, clock: Clock) {
        *self.clock.lock().unwrap_or_else(|poisoned| poisoned.into_inner()) = clock;
        self.changed.notify_waiters();
        self.changed.notify_one();
    }

    /// The time of the clock of the book: milliseconds since 1970.
    pub fn now(&self) -> u64 {
        let clock = self.clock.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).clone();
        clock()
    }

    /// Woken when the time of `next_expiry` may have moved: a new offer, an
    /// end, a new clock. The expiry task of `pair_answer.rs` waits on it
    /// when it has nothing to wait for.
    pub fn changed(&self) -> &Notify {
        &self.changed
    }

    /// True on the first call for this book, false on every later call: the
    /// caller that gets true starts the expiry task of `pair_answer.rs`. The
    /// book belongs to one engine (one `DeviceStore` and its clones), so each
    /// engine, and each test host, starts its own task once.
    pub fn claim_expiry_task(&self) -> bool {
        !self.expiry_started.swap(true, Ordering::SeqCst)
    }

    /// The hook of `ws.rs` (3.1, 15.2): keeps the addresses that a listener
    /// bound, in place of the ones before. `ws::serve` calls it with the
    /// addresses of `bind`, each loopback listener of tests with its own.
    pub fn set_addresses(&self, addresses: Vec<SocketAddr>) {
        *self.listen.lock().unwrap_or_else(|poisoned| poisoned.into_inner()) = addresses;
    }

    /// The listen addresses as `set_addresses` got them, with their ports
    /// (for the link of 4.2 step 3).
    pub fn listen_addresses(&self) -> Vec<SocketAddr> {
        self.listen.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).clone()
    }

    /// The IPs of the listen addresses, without duplicates, in their order,
    /// at most `PAIR_ADDRESSES_MAX` (the first ones): the `addresses` of
    /// `pair_pending` and `key_challenge` (3.1). Empty: no listener, so no
    /// offer can be made.
    pub fn addresses(&self) -> Vec<IpAddr> {
        let mut ips: Vec<IpAddr> = Vec::new();
        for address in self.listen_addresses() {
            if !ips.contains(&address.ip()) && ips.len() < PAIR_ADDRESSES_MAX {
                ips.push(address.ip());
            }
        }
        ips
    }

    /// Makes a new offer (4.2 steps 1 to 3): `offer_id` (`new_id()`), the
    /// code (`keys::new_code`), `expires_ms` = `now` + `PAIR_OFFER_TTL`, no
    /// tries, `created_by`, and the pair key. The offer that lived before, if
    /// any, ends first as `REPLACED`. Publishes `pair_offer_upserted` with the
    /// new offer and no asker. The caller checks the approver and the
    /// addresses first, and logs "pairing offer made".
    pub fn begin(&self, now: u64, created_by: &str, registry: &Registry) -> NewOffer {
        let code = keys::new_code();
        let new = NewOffer {
            offer_id: new_id(),
            expires_ms: now.saturating_add(ttl_ms()),
            code,
        };
        {
            let mut state = self.lock();
            state.expire(now);
            state.end(now, pb::PairOutcome::Replaced);
            state.offer = Some(Offer {
                offer_id: new.offer_id.clone(),
                pair_key: keys::pair_key(&new.code),
                expires_ms: new.expires_ms,
                created_by: created_by.to_string(),
                tries: 0,
                peer_tries: HashMap::new(),
                peers_told: HashSet::new(),
                asker: None,
            });
            state.moved = true;
            state.upserted();
        }
        self.flush(registry);
        new
    }

    /// `end_pairing` (4.2): when the live offer has this `offer_id`, it ends
    /// as `CANCELED`. Nothing happens otherwise.
    pub fn end_pairing(&self, now: u64, offer_id: &str, registry: &Registry) {
        {
            let mut state = self.lock();
            state.expire(now);
            if state.offer.as_ref().is_some_and(|o| o.offer_id == offer_id) {
                state.end(now, pb::PairOutcome::Canceled);
            }
        }
        self.flush(registry);
    }

    /// `answer_pair` `ALLOW` (4.5), all under the lock of the book: the live
    /// offer must have `offer_id` and an asker with `device_id`, else
    /// `NOT_FOUND` "No phone asks on this code now."; the asker must be
    /// connected, else `FAILED_PRECONDITION` "<name> is not connected now.
    /// Open Pitwall on <name> to allow it." and the offer stays. Then it
    /// calls `store` with the asker (the write of `devices.json`): an error
    /// of `store` is returned as it is, and the offer and its asker stay as
    /// they were. Else the offer ends as `ALLOWED`, and the asker is
    /// returned. The caller runs this in `spawn_blocking`.
    ///
    /// `store` runs under the lock of the book, so it must call no method of
    /// the book (that would wait on itself for ever): it uses the `now` of
    /// this call for `paired_ms`.
    pub fn allow(
        &self,
        now: u64,
        offer_id: &str,
        device_id: &str,
        store: impl FnOnce(&Asker) -> Result<(), EngineError>,
        registry: &Registry,
    ) -> Result<Asker, EngineError> {
        let answer = {
            let mut state = self.lock();
            state.expire(now);
            Self::allow_locked(&mut state, now, offer_id, device_id, store)
        };
        // On every path: an expiry found above is published and woken too.
        self.flush(registry);
        answer
    }

    /// The checks, the write and the end of `allow`, under the lock of the
    /// book.
    fn allow_locked(
        state: &mut State,
        now: u64,
        offer_id: &str,
        device_id: &str,
        store: impl FnOnce(&Asker) -> Result<(), EngineError>,
    ) -> Result<Asker, EngineError> {
        let asker = Self::asker_of(state, offer_id, device_id)?;
        if !asker.connected {
            return Err(EngineError::new(
                pb::ErrorCode::FailedPrecondition,
                format!(
                    "{name} is not connected now. Open Pitwall on {name} to allow it.",
                    name = asker.name
                ),
            ));
        }
        // The write runs under the lock, so no other end comes between it
        // and the end as ALLOWED (4.5).
        store(&asker)?;
        state.end(now, pb::PairOutcome::Allowed);
        Ok(asker)
    }

    /// `answer_pair` `DENY` (4.5): the live offer must have `offer_id` and
    /// an asker with `device_id`, else `NOT_FOUND` "No phone asks on this
    /// code now.". The offer ends as `DENIED`, connected or not, and the
    /// asker is returned.
    pub fn deny(&self, now: u64, offer_id: &str, device_id: &str, registry: &Registry) -> Result<Asker, EngineError> {
        let answer = {
            let mut state = self.lock();
            state.expire(now);
            let asker = Self::asker_of(&state, offer_id, device_id);
            if asker.is_ok() {
                state.end(now, pb::PairOutcome::Denied);
            }
            asker
        };
        self.flush(registry);
        answer
    }

    /// A `pair_request` whose fields passed (4.3 steps 4 to 9, in that
    /// order). `paired_already`: `devices.json` holds `ask.claim.device_id`
    /// (step 6, which comes after steps 4 and 5).
    ///
    /// - Step 4: a kept outcome with this claim: `Kept`.
    /// - Step 5: the live offer's asker has this claim: the older waiter gets
    ///   `WaitEnd::Replaced`; `connected` is true, published when it changes;
    ///   `Waiting` with the first `pair_pending`.
    /// - Step 6: `Refused` "This device ID is paired already.". Not a try.
    /// - Step 7: no live offer: the request proof is computed with a fixed
    ///   dummy key (the cost of step 8), `Refused` "Pairing refused.", not a
    ///   try. The live offer has an asker with another claim: the proof is
    ///   checked with the pair key; not verified: the same `Refused`, not a
    ///   try; verified: the offer ends as `CONTESTED`, one `warn` line
    ///   "pairing offer contested" with the offer ID and `ask.peer`, and the
    ///   same `Refused`.
    /// - Step 8: the proof does not verify with the pair key: `Refused`
    ///   "Pairing refused.". When `ask.peer` has fewer than
    ///   `PAIR_TRIES_PER_PEER_MAX` failed tries on this offer, the count of
    ///   the peer and of the offer grow by 1; else nothing counts, and the
    ///   first such try of a peer on an offer writes one `info` line
    ///   "pairing tries of this address no longer count" with the offer ID
    ///   and the peer. When the count of the offer reaches `PAIR_TRIES_MAX`,
    ///   the offer ends as `TRIES_USED`, with one `warn` line "pairing offer
    ///   ended after failed tries" with the offer ID and the peer.
    /// - Step 9: the proof verifies: the offer gets its asker (`asked_ms`
    ///   `now`, `connected` true), the book makes `host_nonce`
    ///   (`keys::nonce`) and the `pair_pending` (`host_name` cut to
    ///   `DEVICE_NAME_MAX` characters, `addresses` of `addresses()` in
    ///   their frame form, `host_time_ms` `now`, `expires_ms` of the offer,
    ///   `proof` the pending proof, `protocol` 2), publishes
    ///   `pair_offer_upserted` with the asker, and answers `Waiting`.
    pub fn request(&self, now: u64, ask: &Ask, paired_already: bool, parts: &PendingParts, registry: &Registry) -> AskAnswer {
        let addresses: Vec<Vec<u8>> = self.addresses().into_iter().map(keys::address_bytes).collect();
        let answer = {
            let mut state = self.lock();
            state.expire(now);
            Self::request_locked(&mut state, now, ask, paired_already, parts, addresses)
        };
        self.flush(registry);
        answer
    }

    /// Steps 4 to 9 of `request`, under the lock of the book.
    fn request_locked(
        state: &mut State,
        now: u64,
        ask: &Ask,
        paired_already: bool,
        parts: &PendingParts,
        addresses: Vec<Vec<u8>>,
    ) -> AskAnswer {
        let refused = || AskAnswer::Refused { message: REFUSED.into() };
        // Step 4.
        if let Some(kept) = state.kept.iter().find(|k| same_claim(&k.claim, &ask.claim)) {
            return AskAnswer::Kept {
                pending: pb::PairPending {
                    host_time_ms: now,
                    ..kept.pending.clone()
                },
                outcome: kept.outcome,
            };
        }
        // Step 5.
        let ticket = state.ticket();
        if let Some(live) = state
            .offer
            .as_mut()
            .and_then(|o| o.asker.as_mut())
            .filter(|live| same_claim(&live.asker.claim, &ask.claim))
        {
            let (sender, wait) = oneshot::channel();
            let older = live.waiter.replace(sender);
            live.ticket = ticket;
            let pending = pb::PairPending {
                host_time_ms: now,
                ..live.pending.clone()
            };
            let changed = !live.asker.connected;
            live.asker.connected = true;
            if let Some(older) = older {
                state.outbox.push(Out::Wake(older, WaitEnd::Replaced));
            }
            if changed {
                state.upserted();
            }
            return AskAnswer::Waiting { pending, ticket, wait };
        }
        // Step 6.
        if paired_already {
            return AskAnswer::Refused {
                message: PAIRED_ALREADY.into(),
            };
        }
        // Step 7.
        let Some(offer) = state.offer.as_mut() else {
            // The same cost as step 8, so that "no offer" cannot be told
            // from "wrong code" by the time.
            let _ = request_holds(&DUMMY_KEY, ask);
            return refused();
        };
        let holds = request_holds(&offer.pair_key, ask);
        if offer.asker.is_some() {
            if holds {
                tracing::warn!(offer_id = %offer.offer_id, peer = %ask.peer, "pairing offer contested");
                state.end(now, pb::PairOutcome::Contested);
            }
            return refused();
        }
        // Step 8.
        if !holds {
            // An IPv4-mapped IPv6 address is the same peer as its IPv4 address.
            let peer = ask.peer.to_canonical();
            let peer_tries = offer.peer_tries.entry(peer).or_insert(0);
            if *peer_tries < PAIR_TRIES_PER_PEER_MAX {
                *peer_tries += 1;
                offer.tries += 1;
            } else if offer.peers_told.insert(peer) {
                tracing::info!(offer_id = %offer.offer_id, peer = %peer, "pairing tries of this address no longer count");
            }
            if offer.tries >= PAIR_TRIES_MAX {
                tracing::warn!(offer_id = %offer.offer_id, peer = %peer, "pairing offer ended after failed tries");
                state.end(now, pb::PairOutcome::TriesUsed);
            }
            return refused();
        }
        // Step 9.
        let host_nonce = keys::nonce();
        let host_name = clean_host_name(&parts.host_name);
        let fields = keys::PendingFields {
            host_id: &parts.host_id,
            host_key: &parts.host_key,
            device_id: &ask.claim.device_id,
            device_key: &ask.claim.public_key,
            client_nonce: &ask.claim.client_nonce,
            host_nonce: &host_nonce,
            expires_ms: offer.expires_ms,
            addresses: &addresses,
            host_name: &host_name,
        };
        let proof = match keys::pending_input(&fields) {
            Ok(input) => keys::hmac(&offer.pair_key, &input).to_vec(),
            Err(cause) => {
                // The host's own parts (no address, a bad host key) make no
                // pending proof: the device cannot be served, the offer stays.
                tracing::error!(offer_id = %offer.offer_id, error = %cause, "a pairing request could not be answered");
                return refused();
            }
        };
        let pending = pb::PairPending {
            host_id: parts.host_id.clone(),
            host_name,
            host_key: parts.host_key.clone(),
            host_nonce: host_nonce.to_vec(),
            addresses,
            host_time_ms: now,
            expires_ms: offer.expires_ms,
            proof,
            protocol: pitwall_protocol::PROTOCOL_VERSION,
        };
        let (sender, wait) = oneshot::channel();
        offer.asker = Some(Live {
            asker: Asker {
                claim: ask.claim.clone(),
                name: ask.name.clone(),
                kind: ask.kind,
                machine: ask.machine.clone(),
                asked_ms: now,
                connected: true,
            },
            pending: pending.clone(),
            ticket,
            waiter: Some(sender),
        });
        state.upserted();
        AskAnswer::Waiting { pending, ticket, wait }
    }

    /// A `pair_cancel` on the connection of `ticket` (4.4): true when
    /// `ticket` is the connection of the live offer's asker and `proof` is
    /// the cancel proof (3.3) with the pair key; the offer then ends as
    /// `CANCELED` (its waiter gets the outcome, as for every end). False
    /// otherwise, and nothing changes: the caller says `goodbye` `BAD_FRAME`.
    /// The book writes no log line for it: `pair_wire.rs` logs "pairing
    /// canceled by the device" (4.5).
    pub fn cancel(&self, now: u64, ticket: u64, proof: &[u8], registry: &Registry) -> bool {
        let canceled = {
            let mut state = self.lock();
            state.expire(now);
            let holds = state.offer.as_ref().is_some_and(|offer| {
                offer.asker.as_ref().is_some_and(|live| {
                    live.ticket == ticket
                        && match keys::cancel_input(
                            &live.pending.host_id,
                            &live.asker.claim.device_id,
                            &live.asker.claim.client_nonce,
                            &live.pending.host_nonce,
                        ) {
                            Ok(input) => keys::hmac_verify(&offer.pair_key, &input, proof),
                            Err(cause) => {
                                tracing::error!(error = %cause, "the cancel proof input of the asker could not be built");
                                false
                            }
                        }
                })
            });
            if holds {
                state.end(now, pb::PairOutcome::Canceled);
            }
            holds
        };
        self.flush(registry);
        canceled
    }

    /// The connection of `ticket` ended by any cause but `WaitEnd::Replaced`
    /// (4.4): when it is still the connection of the live offer's asker,
    /// `connected` becomes false, published with `pair_offer_upserted`. The
    /// offer stays. Any other ticket changes nothing.
    pub fn disconnected(&self, now: u64, ticket: u64, registry: &Registry) {
        {
            let mut state = self.lock();
            state.expire(now);
            if let Some(live) = state
                .offer
                .as_mut()
                .and_then(|o| o.asker.as_mut())
                .filter(|live| live.ticket == ticket && live.asker.connected)
            {
                live.asker.connected = false;
                live.waiter = None;
                state.upserted();
            }
        }
        self.flush(registry);
    }

    /// The lazy expiry, on its own: the offer ends as `EXPIRED` when its
    /// `expires_ms` is not above `now`, and kept outcomes that ended
    /// `PAIR_OFFER_TTL` or more before `now` are dropped: at exactly
    /// `PAIR_OFFER_TTL` after its end, not one millisecond later (3.1 says
    /// "older than"; the book counts the instant of the TTL as older, and
    /// `e714_outcome_dropped_after_ttl` asserts it).
    pub fn expire(&self, now: u64, registry: &Registry) {
        self.lock().expire(now);
        self.flush(registry);
    }

    /// The `expires_ms` of the live offer, or `None` when none lives.
    pub fn next_expiry(&self) -> Option<u64> {
        self.lock().offer.as_ref().map(|o| o.expires_ms)
    }

    fn lock(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(|poisoned| poisoned.into_inner())
    }

    /// The asker of the live offer when the offer has `offer_id` and the
    /// asker `device_id` (4.5).
    fn asker_of(state: &State, offer_id: &str, device_id: &str) -> Result<Asker, EngineError> {
        state
            .offer
            .as_ref()
            .filter(|o| o.offer_id == offer_id)
            .and_then(|o| o.asker.as_ref())
            .filter(|live| live.asker.claim.device_id == device_id)
            .map(|live| live.asker.clone())
            .ok_or_else(not_found)
    }

    /// Sends what the steps put in the outbox, in its order, with the lock
    /// of the book released: each event through `Registry::publish`, which
    /// sets `HostSnapshot.pair_offer` in the same step, and each wake.
    fn flush(&self, registry: &Registry) {
        let _order = self.flushing.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        let (outbox, moved) = {
            let mut state = self.lock();
            (std::mem::take(&mut state.outbox), std::mem::take(&mut state.moved))
        };
        for out in outbox {
            match out {
                Out::Event(event) => registry.publish(|snapshot| {
                    snapshot.pair_offer = match event.as_ref() {
                        Event::PairOfferUpserted(info) => Some(info.clone()),
                        _ => None,
                    };
                    Some(*event)
                }),
                Out::Wake(waiter, end) => {
                    if waiter.send(end).is_err() {
                        tracing::debug!("the connection of the asker closed before the end of its wait");
                    }
                }
            }
        }
        if moved {
            self.changed.notify_waiters();
            self.changed.notify_one();
        }
    }
}

fn system_now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

#[cfg(test)]
mod tests {
    use super::*;
    use pitwall_core::Paths;
    use pitwall_term::registry::RegistryOptions;
    use tokio::sync::broadcast;

    const T0: u64 = 1_794_400_000_000;
    const MAC: &str = "6f1d2c3b-4a59-4e8f-9d7c-1b2a3c4d5e6f";

    struct Fixture {
        _dir: tempfile::TempDir,
        registry: Registry,
        book: PairBook,
        events: broadcast::Receiver<(u64, Event)>,
    }

    impl Fixture {
        async fn new() -> Fixture {
            let dir = tempfile::Builder::new().prefix("pw714u").tempdir_in("/tmp").expect("temp dir");
            let mut options = RegistryOptions::new(Paths::new(dir.path()));
            options.shell = vec!["/bin/sh".into()];
            let registry = Registry::load(options).await.expect("the registry loads");
            let book = PairBook::new();
            book.set_addresses(vec!["100.64.0.1:7433".parse().expect("v4")]);
            let events = registry.subscribe_host().events;
            Fixture {
                _dir: dir,
                registry,
                book,
                events,
            }
        }

        fn drain(&mut self) -> Vec<Event> {
            let mut out = Vec::new();
            while let Ok((_, event)) = self.events.try_recv() {
                out.push(event);
            }
            out
        }

        fn parts(&self) -> PendingParts {
            let mut host_key = vec![4u8; 65];
            host_key[1] = 9;
            PendingParts {
                host_id: self.registry.host_id(),
                host_name: "Mac".into(),
                host_key,
            }
        }

        fn request(&self, now: u64, ask: &Ask) -> AskAnswer {
            self.book.request(now, ask, false, &self.parts(), &self.registry)
        }

        fn tries(&self) -> Option<u32> {
            self.book.lock().offer.as_ref().map(|o| o.tries)
        }
    }

    /// An ask whose proof holds for `code`; `flip` makes it wrong.
    fn ask(code: &str, peer: &str, flip: bool) -> Ask {
        let device_id = new_id();
        let public_key = vec![4u8; 65];
        let client_nonce = vec![7u8; 32];
        let input = keys::request_input(&device_id, pb::DeviceKind::Phone as i32, &public_key, &client_nonce, "Phone").expect("an input");
        let mut proof = keys::hmac(&keys::pair_key(code), &input).to_vec();
        if flip {
            proof[0] ^= 1;
        }
        Ask {
            claim: Claim {
                device_id,
                public_key,
                client_nonce,
                proof,
            },
            name: "Phone".into(),
            kind: pb::DeviceKind::Phone,
            machine: String::new(),
            peer: peer.parse().expect("an IP"),
        }
    }

    fn is_refused(answer: &AskAnswer) -> bool {
        matches!(answer, AskAnswer::Refused { message } if message == REFUSED)
    }

    #[tokio::test]
    async fn e714_begin_after_expiry_ends_expired_not_replaced() {
        let mut f = Fixture::new().await;
        let first = f.book.begin(T0, MAC, &f.registry);
        f.drain();
        let second = f.book.begin(T0 + ttl_ms(), MAC, &f.registry);
        let events = f.drain();
        assert_eq!(events.len(), 2);
        assert_eq!(
            events[0],
            Event::PairOfferEnded(pb::PairOfferEnded {
                offer_id: first.offer_id,
                outcome: pb::PairOutcome::Expired as i32,
            })
        );
        assert!(matches!(&events[1], Event::PairOfferUpserted(info) if info.offer_id == second.offer_id));
    }

    #[tokio::test]
    async fn e714_offer_without_asker_keeps_no_outcome() {
        let f = Fixture::new().await;
        let offer = f.book.begin(T0, MAC, &f.registry);
        f.book.end_pairing(T0 + 1, &offer.offer_id, &f.registry);
        assert!(f.book.lock().kept.is_empty());
        assert_eq!(f.book.next_expiry(), None);
        assert_eq!(f.registry.subscribe_host().snapshot.pair_offer, None);
    }

    #[tokio::test]
    async fn e714_cancel_refuses_without_asker() {
        let mut f = Fixture::new().await;
        assert!(!f.book.cancel(T0, 1, &[0u8; 32], &f.registry), "no offer");
        let offer = f.book.begin(T0, MAC, &f.registry);
        assert!(!f.book.cancel(T0, 1, &[0u8; 32], &f.registry), "no asker");
        let (ticket, pending) = match f.request(T0 + 1, &ask(&offer.code, "100.64.0.7", false)) {
            AskAnswer::Waiting { ticket, pending, .. } => (ticket, pending),
            other => panic!("not waiting: {other:?}"),
        };
        f.drain();
        assert!(!f.book.cancel(T0 + 2, ticket + 1, &pending.proof, &f.registry), "another ticket");
        assert!(f.drain().is_empty());
        assert!(f.book.next_expiry().is_some());
    }

    #[tokio::test]
    async fn e714_no_address_makes_no_asker() {
        let mut f = Fixture::new().await;
        let offer = f.book.begin(T0, MAC, &f.registry);
        f.book.set_addresses(Vec::new());
        f.drain();
        assert!(is_refused(&f.request(T0 + 1, &ask(&offer.code, "100.64.0.7", false))));
        assert!(f.drain().is_empty());
        assert_eq!(f.tries(), Some(0), "a good proof is not a try");
        assert!(f.book.lock().offer.as_ref().is_some_and(|o| o.asker.is_none()));
    }

    #[tokio::test]
    async fn e714_tries_at_each_limit() {
        let f = Fixture::new().await;
        let offer = f.book.begin(T0, MAC, &f.registry);
        let code = offer.code;
        for _ in 0..PAIR_TRIES_PER_PEER_MAX {
            assert!(is_refused(&f.request(T0, &ask(&code, "100.64.0.7", true))));
        }
        assert_eq!(
            f.tries(),
            Some(PAIR_TRIES_PER_PEER_MAX),
            "each try of the peer counts up to its limit"
        );
        assert!(is_refused(&f.request(T0, &ask(&code, "100.64.0.7", true))));
        assert_eq!(
            f.tries(),
            Some(PAIR_TRIES_PER_PEER_MAX),
            "one past the limit of the peer does not count"
        );
        let mut peer = 10;
        while f.tries().is_some_and(|t| t + 1 < PAIR_TRIES_MAX) {
            assert!(is_refused(&f.request(T0, &ask(&code, &format!("100.64.0.{peer}"), true))));
            peer += 1;
        }
        assert_eq!(f.tries(), Some(PAIR_TRIES_MAX - 1), "one below the limit keeps the offer");
        assert!(is_refused(&f.request(T0, &ask(&code, "100.64.9.9", true))));
        assert_eq!(f.tries(), None, "the limit ends the offer");
    }

    #[tokio::test]
    async fn e714_disconnected_publishes_once() {
        let mut f = Fixture::new().await;
        let offer = f.book.begin(T0, MAC, &f.registry);
        let ticket = match f.request(T0 + 1, &ask(&offer.code, "100.64.0.7", false)) {
            AskAnswer::Waiting { ticket, .. } => ticket,
            other => panic!("not waiting: {other:?}"),
        };
        f.drain();
        f.book.disconnected(T0 + 2, ticket, &f.registry);
        assert_eq!(f.drain().len(), 1);
        f.book.disconnected(T0 + 3, ticket, &f.registry);
        assert!(f.drain().is_empty(), "connected was false already");
        f.book.disconnected(T0 + 3, ticket + 7, &f.registry);
        assert!(f.drain().is_empty(), "another ticket");
    }

    #[tokio::test]
    async fn e714_deny_needs_the_named_offer_and_asker() {
        let mut f = Fixture::new().await;
        let offer = f.book.begin(T0, MAC, &f.registry);
        let error = f.book.deny(T0, &offer.offer_id, MAC, &f.registry).expect_err("no asker");
        assert_eq!((error.code, error.message.as_str()), (pb::ErrorCode::NotFound, NO_ASKER));
        let phone = ask(&offer.code, "100.64.0.7", false);
        assert!(matches!(f.request(T0 + 1, &phone), AskAnswer::Waiting { .. }));
        f.drain();
        let error = f
            .book
            .deny(T0 + 2, &new_id(), &phone.claim.device_id, &f.registry)
            .expect_err("another offer");
        assert_eq!(error.code, pb::ErrorCode::NotFound);
        let error = f.book.deny(T0 + 2, &offer.offer_id, MAC, &f.registry).expect_err("another device");
        assert_eq!(error.code, pb::ErrorCode::NotFound);
        assert!(f.drain().is_empty(), "the offer stays");
    }

    #[tokio::test]
    async fn e714_kept_outcome_dropped_by_expire_at_ttl() {
        let f = Fixture::new().await;
        let offer = f.book.begin(T0, MAC, &f.registry);
        let phone = ask(&offer.code, "100.64.0.7", false);
        assert!(matches!(f.request(T0, &phone), AskAnswer::Waiting { .. }));
        f.book.end_pairing(T0 + 1, &offer.offer_id, &f.registry);
        f.book.expire(T0 + 1 + ttl_ms() - 1, &f.registry);
        assert_eq!(f.book.lock().kept.len(), 1);
        f.book.expire(T0 + 1 + ttl_ms(), &f.registry);
        assert!(f.book.lock().kept.is_empty());
    }

    #[test]
    fn e714_addresses_unique_and_at_most_the_limit() {
        let book = PairBook::new();
        assert!(book.addresses().is_empty());
        let mut listen: Vec<SocketAddr> = vec!["100.64.0.1:1".parse().expect("v4"), "100.64.0.1:2".parse().expect("v4")];
        listen.extend((2..=PAIR_ADDRESSES_MAX + 2).map(|i| SocketAddr::from(([100, 64, 0, i as u8], 7433))));
        book.set_addresses(listen);
        let ips = book.addresses();
        assert_eq!(ips.len(), PAIR_ADDRESSES_MAX);
        assert_eq!(ips[0], "100.64.0.1".parse::<IpAddr>().expect("v4"));
        assert_eq!(ips[1], "100.64.0.2".parse::<IpAddr>().expect("v4"));
    }

    #[test]
    fn e714_expiry_task_claimed_once() {
        let book = PairBook::new();
        assert!(book.claim_expiry_task());
        assert!(!book.claim_expiry_task());
    }

    impl Fixture {
        fn waiting(&self, now: u64, ask: &Ask) -> (pb::PairPending, u64, Waiter) {
            match self.request(now, ask) {
                AskAnswer::Waiting { pending, ticket, wait } => (pending, ticket, wait),
                other => panic!("not waiting: {other:?}"),
            }
        }

        fn ended(&mut self, outcome: pb::PairOutcome) -> bool {
            matches!(self.drain().first(), Some(Event::PairOfferEnded(e)) if e.outcome == outcome as i32)
        }

        /// Takes the permit that an earlier notify left, so that the next
        /// wait sees only a new one.
        async fn settle_changed(&self) {
            let _ = tokio::time::timeout(std::time::Duration::from_millis(10), self.book.changed().notified()).await;
        }
    }

    fn cancel_proof(code: &str, ask: &Ask, pending: &pb::PairPending) -> Vec<u8> {
        let input =
            keys::cancel_input(&pending.host_id, &ask.claim.device_id, &ask.claim.client_nonce, &pending.host_nonce).expect("an input");
        keys::hmac(&keys::pair_key(code), &input).to_vec()
    }

    fn pending_holds(code: &str, ask: &Ask, pending: &pb::PairPending) -> bool {
        let input = keys::pending_input(&keys::PendingFields {
            host_id: &pending.host_id,
            host_key: &pending.host_key,
            device_id: &ask.claim.device_id,
            device_key: &ask.claim.public_key,
            client_nonce: &ask.claim.client_nonce,
            host_nonce: &pending.host_nonce,
            expires_ms: pending.expires_ms,
            addresses: &pending.addresses,
            host_name: &pending.host_name,
        })
        .expect("an input");
        keys::hmac_verify(&keys::pair_key(code), &input, &pending.proof)
    }

    #[tokio::test]
    async fn e714_allow_at_expiry_publishes_and_wakes() {
        let mut f = Fixture::new().await;
        let offer = f.book.begin(T0, MAC, &f.registry);
        let phone = ask(&offer.code, "100.64.0.7", false);
        let (_, _, mut wait) = f.waiting(T0 + 1, &phone);
        f.drain();
        f.settle_changed().await;
        let error = {
            let notified = f.book.changed().notified();
            tokio::pin!(notified);
            notified.as_mut().enable();
            let error = f
                .book
                .allow(offer.expires_ms, &offer.offer_id, &phone.claim.device_id, |_| Ok(()), &f.registry)
                .expect_err("expired");
            tokio::time::timeout(std::time::Duration::from_secs(1), notified)
                .await
                .expect("the expiry task is woken");
            error
        };
        assert_eq!((error.code, error.message.as_str()), (pb::ErrorCode::NotFound, NO_ASKER));
        assert_eq!(
            f.drain(),
            vec![Event::PairOfferEnded(pb::PairOfferEnded {
                offer_id: offer.offer_id.clone(),
                outcome: pb::PairOutcome::Expired as i32,
            })]
        );
        assert_eq!(wait.try_recv().ok(), Some(WaitEnd::Outcome(pb::PairOutcome::Expired)));
        assert_eq!(f.registry.subscribe_host().snapshot.pair_offer, None);
        assert_eq!(f.book.next_expiry(), None);
    }

    #[tokio::test]
    async fn e714_allow_after_expiry_stores_nothing() {
        let mut f = Fixture::new().await;
        let offer = f.book.begin(T0, MAC, &f.registry);
        let phone = ask(&offer.code, "100.64.0.7", false);
        let (_, _, mut wait) = f.waiting(T0 + 1, &phone);
        f.drain();
        let never = |_: &Asker| -> Result<(), EngineError> { panic!("the store must not run") };
        let error = f
            .book
            .allow(offer.expires_ms, &offer.offer_id, &phone.claim.device_id, never, &f.registry)
            .expect_err("expired");
        assert_eq!(error.code, pb::ErrorCode::NotFound);
        assert!(f.ended(pb::PairOutcome::Expired));
        assert_eq!(wait.try_recv().ok(), Some(WaitEnd::Outcome(pb::PairOutcome::Expired)));
    }

    #[tokio::test]
    async fn e714_each_call_at_expiry_ends_expired() {
        let mut f = Fixture::new().await;
        for call in ["cancel", "disconnected", "end_pairing"] {
            let offer = f.book.begin(T0, MAC, &f.registry);
            let phone = ask(&offer.code, "100.64.0.7", false);
            let (pending, ticket, mut wait) = f.waiting(T0 + 1, &phone);
            f.drain();
            let at = offer.expires_ms;
            match call {
                "cancel" => {
                    let proof = cancel_proof(&offer.code, &phone, &pending);
                    assert!(!f.book.cancel(at, ticket, &proof, &f.registry), "the offer expired first");
                }
                "disconnected" => f.book.disconnected(at, ticket, &f.registry),
                _ => f.book.end_pairing(at, &offer.offer_id, &f.registry),
            }
            assert!(f.ended(pb::PairOutcome::Expired), "{call} ends the offer as EXPIRED");
            assert_eq!(wait.try_recv().ok(), Some(WaitEnd::Outcome(pb::PairOutcome::Expired)), "{call}");
        }
    }

    #[tokio::test]
    async fn e714_claim_needs_every_field() {
        let mut f = Fixture::new().await;
        let offer = f.book.begin(T0, MAC, &f.registry);
        let phone = ask(&offer.code, "100.64.0.7", false);
        let (_, _, mut wait) = f.waiting(T0 + 1, &phone);
        let mut nonce = phone.clone();
        nonce.claim.client_nonce[0] ^= 1;
        let mut key = phone.clone();
        key.claim.public_key[1] ^= 1;
        f.drain();
        for other in [&nonce, &key] {
            assert!(is_refused(&f.request(T0 + 2, other)), "not a redial");
            assert!(wait.try_recv().is_err(), "the waiter stays");
        }
        assert!(f.drain().is_empty());
        f.book.end_pairing(T0 + 3, &offer.offer_id, &f.registry);
        assert!(matches!(f.request(T0 + 4, &phone), AskAnswer::Kept { .. }));
        for other in [&nonce, &key] {
            assert!(is_refused(&f.request(T0 + 4, other)), "not kept");
        }
    }

    #[tokio::test]
    async fn e714_allow_holds_the_book() {
        let mut f = Fixture::new().await;
        let offer = f.book.begin(T0, MAC, &f.registry);
        let phone = ask(&offer.code, "100.64.0.7", false);
        let (pending, ticket, _wait) = f.waiting(T0 + 1, &phone);
        let proof = cancel_proof(&offer.code, &phone, &pending);
        f.drain();
        let stored = AtomicBool::new(false);
        let (go, gone) = std::sync::mpsc::channel::<()>();
        let (book, registry, stored_ref, proof_ref) = (&f.book, &f.registry, &stored, &proof);
        std::thread::scope(|scope| {
            let other = scope.spawn(move || {
                gone.recv().ok()?;
                let canceled = book.cancel(T0 + 3, ticket, proof_ref, registry);
                let stored_first = stored_ref.load(Ordering::SeqCst);
                book.disconnected(T0 + 3, ticket, registry);
                book.expire(T0 + 3, registry);
                Some((canceled, stored_first))
            });
            book.allow(
                T0 + 2,
                &offer.offer_id,
                &phone.claim.device_id,
                |_| {
                    go.send(()).map_err(|e| EngineError::internal("the other thread is gone", e))?;
                    std::thread::sleep(std::time::Duration::from_millis(200));
                    stored_ref.store(true, Ordering::SeqCst);
                    Ok(())
                },
                registry,
            )
            .expect("allowed");
            assert_eq!(
                other.join().expect("the thread ends"),
                Some((false, true)),
                "the other calls wait for the end of allow"
            );
        });
        let events = f.drain();
        assert_eq!(events.len(), 1);
        assert!(matches!(&events[0], Event::PairOfferEnded(e) if e.outcome == pb::PairOutcome::Allowed as i32));
    }

    #[tokio::test]
    async fn e714_end_notifies_changed() {
        let f = Fixture::new().await;
        let offer = f.book.begin(T0, MAC, &f.registry);
        f.settle_changed().await;
        let notified = f.book.changed().notified();
        tokio::pin!(notified);
        notified.as_mut().enable();
        f.book.end_pairing(T0 + 1, &offer.offer_id, &f.registry);
        tokio::time::timeout(std::time::Duration::from_secs(1), notified)
            .await
            .expect("the end wakes the expiry task");
    }

    #[tokio::test]
    async fn e714_no_offer_pays_the_hmac() {
        let f = Fixture::new().await;
        let calls = || HOLDS_CALLS.with(|c| c.get());
        let before = calls();
        assert!(is_refused(&f.request(T0, &ask("K7QDM2XR9FTP", "100.64.0.7", false))));
        assert_eq!(calls() - before, 1, "no offer: one HMAC");
        let offer = f.book.begin(T0, MAC, &f.registry);
        let before = calls();
        assert!(is_refused(&f.request(T0, &ask(&offer.code, "100.64.0.7", true))));
        assert_eq!(calls() - before, 1, "a wrong proof: one HMAC");
    }

    #[tokio::test]
    async fn e714_host_name_rule() {
        let f = Fixture::new().await;
        let cases = [
            ("\u{200B}\u{FEFF}\u{7}".to_string(), "host".to_string()),
            ("Ma\u{200B}c\u{200D}".to_string(), "Mac\u{200D}".to_string()),
            (format!("{}\u{2066}{}", "a".repeat(20), "a".repeat(21)), "a".repeat(DEVICE_NAME_MAX)),
        ];
        for (name, want) in cases {
            let offer = f.book.begin(T0, MAC, &f.registry);
            let phone = ask(&offer.code, "100.64.0.7", false);
            let parts = PendingParts {
                host_name: name,
                ..f.parts()
            };
            match f.book.request(T0 + 1, &phone, false, &parts, &f.registry) {
                AskAnswer::Waiting { pending, .. } => {
                    assert_eq!(pending.host_name, want);
                    assert!(pending_holds(&offer.code, &phone, &pending), "the proof covers the clean name");
                }
                other => panic!("not waiting: {other:?}"),
            }
        }
    }

    #[test]
    fn e714_forbidden_scalars_at_their_edges() {
        for c in [
            '\u{0}',
            '\u{1F}',
            '\u{7F}',
            '\u{9F}',
            '\u{AD}',
            '\u{2028}',
            '\u{202E}',
            '\u{2064}',
            '\u{206F}',
            '\u{FFFB}',
            '\u{E0001}',
            '\u{E007F}',
        ] {
            assert!(forbidden(c), "{:X}", u32::from(c));
        }
        for c in [
            ' ',
            '\u{A0}',
            '\u{200C}',
            '\u{200D}',
            '\u{2065}',
            '\u{2070}',
            '\u{FFFC}',
            '\u{E0002}',
            '\u{E0080}',
        ] {
            assert!(!forbidden(c), "{:X}", u32::from(c));
        }
    }

    #[tokio::test]
    async fn e714_mapped_peer_counts_as_ipv4() {
        let f = Fixture::new().await;
        let offer = f.book.begin(T0, MAC, &f.registry);
        for peer in ["100.64.0.7", "100.64.0.7", "::ffff:100.64.0.7", "::ffff:100.64.0.7"] {
            assert!(is_refused(&f.request(T0, &ask(&offer.code, peer, true))));
        }
        assert_eq!(f.tries(), Some(PAIR_TRIES_PER_PEER_MAX), "one peer");
        assert!(is_refused(&f.request(T0, &ask(&offer.code, "100.64.0.8", true))));
        assert_eq!(f.tries(), Some(PAIR_TRIES_PER_PEER_MAX + 1));
    }

    #[tokio::test]
    async fn e714_debug_shows_no_secret() {
        let f = Fixture::new().await;
        let offer = f.book.begin(T0, MAC, &f.registry);
        assert!(!format!("{offer:?}").contains(&offer.code));
        let phone = ask(&offer.code, "100.64.0.7", false);
        let answer = f.request(T0 + 1, &phone);
        let AskAnswer::Waiting { pending, .. } = &answer else {
            panic!("not waiting: {answer:?}");
        };
        let asker = Asker {
            claim: phone.claim.clone(),
            name: phone.name.clone(),
            kind: phone.kind,
            machine: String::new(),
            asked_ms: T0,
            connected: true,
        };
        let secrets = [
            format!("{:?}", phone.claim.proof),
            format!("{:?}", phone.claim.client_nonce),
            format!("{:?}", pending.proof),
            format!("{:?}", pending.host_nonce),
        ];
        for text in [format!("{phone:?}"), format!("{asker:?}"), format!("{answer:?}")] {
            assert!(text.contains(REDACTED), "{text}");
            for secret in &secrets {
                assert!(!text.contains(secret.as_str()), "a secret in {text}");
            }
        }
    }
}
