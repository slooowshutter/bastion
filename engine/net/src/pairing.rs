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

use std::net::{IpAddr, SocketAddr};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{SystemTime, UNIX_EPOCH};

use pitwall_core::limits::PAIR_ADDRESSES_MAX;
use pitwall_core::{EngineError, not_built};
use pitwall_protocol::pb;
use pitwall_term::registry::Registry;
use tokio::sync::{Notify, oneshot};

/// A clock: milliseconds since 1970.
pub type Clock = Arc<dyn Fn() -> u64 + Send + Sync>;

/// The claim of a request (4.3): its `device_id`, `public_key`,
/// `client_nonce` and `proof`, compared byte for byte.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Claim {
    pub device_id: String,
    pub public_key: Vec<u8>,
    pub client_nonce: Vec<u8>,
    pub proof: Vec<u8>,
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
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct NewOffer {
    pub offer_id: String,
    /// `PAIR_CODE_CHARS` characters of Crockford base32, upper case, no dash.
    pub code: String,
    pub expires_ms: u64,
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
#[derive(Debug)]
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

/// The pairing book of one engine (CONTRACTS-7.md 12.3). At most one offer.
pub struct PairBook {
    /// The listen addresses that `ws.rs` gave (3.1).
    listen: Mutex<Vec<SocketAddr>>,
    clock: Mutex<Clock>,
    /// Woken at each change that moves `next_expiry`, and by `set_clock`.
    changed: Notify,
    /// The expiry task of `pair_answer.rs` was started for this book.
    expiry_started: AtomicBool,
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
        let _ = (now, created_by, registry);
        not_built("E714")
    }

    /// `end_pairing` (4.2): when the live offer has this `offer_id`, it ends
    /// as `CANCELED`. Nothing happens otherwise.
    pub fn end_pairing(&self, now: u64, offer_id: &str, registry: &Registry) {
        let _ = (now, offer_id, registry);
        not_built("E714")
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
        let _ = (now, offer_id, device_id, store, registry);
        not_built("E714")
    }

    /// `answer_pair` `DENY` (4.5): the live offer must have `offer_id` and
    /// an asker with `device_id`, else `NOT_FOUND` "No phone asks on this
    /// code now.". The offer ends as `DENIED`, connected or not, and the
    /// asker is returned.
    pub fn deny(&self, now: u64, offer_id: &str, device_id: &str, registry: &Registry) -> Result<Asker, EngineError> {
        let _ = (now, offer_id, device_id, registry);
        not_built("E714")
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
        let _ = (now, ask, paired_already, parts, registry);
        not_built("E714")
    }

    /// A `pair_cancel` on the connection of `ticket` (4.4): true when
    /// `ticket` is the connection of the live offer's asker and `proof` is
    /// the cancel proof (3.3) with the pair key; the offer then ends as
    /// `CANCELED` (its waiter gets the outcome, as for every end). False
    /// otherwise, and nothing changes: the caller says `goodbye` `BAD_FRAME`.
    /// The book writes no log line for it: `pair_wire.rs` logs "pairing
    /// canceled by the device" (4.5).
    pub fn cancel(&self, now: u64, ticket: u64, proof: &[u8], registry: &Registry) -> bool {
        let _ = (now, ticket, proof, registry);
        not_built("E714")
    }

    /// The connection of `ticket` ended by any cause but `WaitEnd::Replaced`
    /// (4.4): when it is still the connection of the live offer's asker,
    /// `connected` becomes false, published with `pair_offer_upserted`. The
    /// offer stays. Any other ticket changes nothing.
    pub fn disconnected(&self, now: u64, ticket: u64, registry: &Registry) {
        let _ = (now, ticket, registry);
        not_built("E714")
    }

    /// The lazy expiry, on its own: the offer ends as `EXPIRED` when its
    /// `expires_ms` is not above `now`, and kept outcomes that ended
    /// `PAIR_OFFER_TTL` or more before `now` are dropped: at exactly
    /// `PAIR_OFFER_TTL` after its end, not one millisecond later (3.1 says
    /// "older than"; the book counts the instant of the TTL as older, and
    /// `e714_outcome_dropped_after_ttl` asserts it).
    pub fn expire(&self, now: u64, registry: &Registry) {
        let _ = (now, registry);
        not_built("E714")
    }

    /// The `expires_ms` of the live offer, or `None` when none lives.
    pub fn next_expiry(&self) -> Option<u64> {
        not_built("E714")
    }
}

fn system_now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}
