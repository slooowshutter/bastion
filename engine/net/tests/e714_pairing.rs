//! Acceptance tests of card E714: the pairing book (CONTRACTS-7.md 4.2 to
//! 4.4, 12.3). The book is driven directly, with a clock that the test
//! gives, and the events are read from the `host` stream of a registry.

#[path = "support/p7.rs"]
mod p7;

use p7::{Events, MACHINE, PHONE_NAME, Phone, T0, TTL_MS, input, vectors};
use pitwall_net::pairing::{Ask, AskAnswer, Asker, NewOffer, PairBook, PendingParts, WaitEnd, Waiter};
use pitwall_protocol::pb::host_event::Event;
use pitwall_protocol::pb::{self, DeviceKind, ErrorCode, PairOutcome};
use pitwall_term::registry::Registry;
use prost::Message;

const MAC: &str = "6f1d2c3b-4a59-4e8f-9d7c-1b2a3c4d5e6f";
const A: &str = "100.64.0.7";
const B: &str = "fd7a:115c:a1e0::7";
const C: &str = "100.64.0.8";

struct Book {
    _dir: tempfile::TempDir,
    registry: Registry,
    book: PairBook,
    events: Events,
}

impl Book {
    async fn new() -> Book {
        let dir = tempfile::Builder::new().prefix("pw714").tempdir_in("/tmp").expect("temp dir");
        let registry = p7::registry_in(dir.path()).await;
        let book = PairBook::new();
        book.set_addresses(vec![
            "100.64.0.1:7433".parse().expect("v4"),
            "[fd7a:115c:a1e0::1]:7433".parse().expect("v6"),
        ]);
        let events = Events(registry.subscribe_host().events);
        Book {
            _dir: dir,
            registry,
            book,
            events,
        }
    }

    fn parts(&self) -> PendingParts {
        PendingParts {
            host_id: self.registry.host_id(),
            host_name: p7::HOST_NAME.into(),
            host_key: vectors().host.public,
        }
    }

    fn begin(&self, now: u64) -> NewOffer {
        self.book.begin(now, MAC, &self.registry)
    }

    fn request(&self, now: u64, ask: &Ask) -> AskAnswer {
        self.book.request(now, ask, false, &self.parts(), &self.registry)
    }

    /// A request that must get the wait of an asker.
    fn waiting(&self, now: u64, ask: &Ask) -> (pb::PairPending, u64, Waiter) {
        match self.request(now, ask) {
            AskAnswer::Waiting { pending, ticket, wait } => (pending, ticket, wait),
            other => panic!("not waiting: {other:?}"),
        }
    }

    fn snapshot_offer(&self) -> Option<pb::PairOfferInfo> {
        self.registry.subscribe_host().snapshot.pair_offer
    }
}

fn refused(answer: AskAnswer) -> String {
    match answer {
        AskAnswer::Refused { message } => message,
        other => panic!("not refused: {other:?}"),
    }
}

/// A request with the right claim fields and a proof that does not hold.
fn wrong(phone: &Phone, peer: &str) -> Ask {
    let mut ask = phone.ask("000000000000", peer);
    ask.claim.proof[0] ^= 1;
    ask
}

fn outcome_of(wait: &mut Waiter) -> Option<WaitEnd> {
    wait.try_recv().ok()
}

fn ended(offer_id: &str, outcome: PairOutcome) -> Event {
    Event::PairOfferEnded(pb::PairOfferEnded {
        offer_id: offer_id.into(),
        outcome: outcome as i32,
    })
}

fn asker_info(phone: &Phone, asked_ms: u64, connected: bool) -> pb::PairAsker {
    pb::PairAsker {
        device_id: phone.device_id.clone(),
        name: phone.name.clone(),
        kind: phone.kind,
        machine: MACHINE.into(),
        asked_ms,
        connected,
    }
}

/// 4.2: a new offer, its event and the snapshot; a second one replaces it.
#[tokio::test]
async fn e714_offer_replaces() {
    let mut b = Book::new().await;
    let first = b.begin(T0);
    assert!(pitwall_protocol::ids::is_valid_id(&first.offer_id));
    assert_eq!(first.expires_ms, T0 + TTL_MS);
    assert_eq!(pitwall_net::keys::read_code(&first.code).as_deref(), Some(first.code.as_str()));
    let info = pb::PairOfferInfo {
        offer_id: first.offer_id.clone(),
        expires_ms: T0 + TTL_MS,
        created_by: MAC.into(),
        asker: None,
    };
    assert_eq!(b.events.drain(), vec![Event::PairOfferUpserted(info.clone())]);
    assert_eq!(b.snapshot_offer(), Some(info));
    assert_eq!(b.book.next_expiry(), Some(T0 + TTL_MS));

    // An asker on the first offer gets CANCELED when a new offer replaces it.
    let phone = Phone::new(PHONE_NAME);
    let (pending, _, mut wait) = b.waiting(T0 + 1, &phone.ask(&first.code, A));
    b.events.drain();
    let second = b.begin(T0 + 2);
    assert_ne!(second.offer_id, first.offer_id);
    assert_ne!(second.code, first.code);
    assert_eq!(
        b.events.drain(),
        vec![
            ended(&first.offer_id, PairOutcome::Replaced),
            Event::PairOfferUpserted(pb::PairOfferInfo {
                offer_id: second.offer_id.clone(),
                expires_ms: T0 + 2 + TTL_MS,
                created_by: MAC.into(),
                asker: None,
            }),
        ]
    );
    assert_eq!(outcome_of(&mut wait), Some(WaitEnd::Outcome(PairOutcome::Canceled)));
    // The outcome sent is kept for the claim.
    match b.request(T0 + 3, &phone.ask(&first.code, A)) {
        AskAnswer::Kept { pending: again, outcome } => {
            assert_eq!(outcome, PairOutcome::Canceled);
            assert_eq!(
                pb::PairPending { host_time_ms: 0, ..again },
                pb::PairPending {
                    host_time_ms: 0,
                    ..pending
                }
            );
        }
        other => panic!("not kept: {other:?}"),
    }
}

/// 4.3 step 9: the first good proof makes the asker, with the exact
/// `pair_pending`, its proof and its event.
#[tokio::test]
async fn e714_claim_once() {
    let mut b = Book::new().await;
    let offer = b.begin(T0);
    b.events.drain();
    let phone = Phone::new(PHONE_NAME);
    let (pending, _, mut wait) = b.waiting(T0 + 5, &phone.ask(&offer.code, A));
    assert_eq!(pending.host_id, b.registry.host_id());
    assert_eq!(pending.host_name, p7::HOST_NAME);
    assert_eq!(pending.host_key, vectors().host.public);
    assert_eq!(pending.host_nonce.len(), 32);
    assert_eq!(
        pending.addresses,
        vec![vec![100, 64, 0, 1], p7::ip_bytes("fd7a:115c:a1e0::1".parse().expect("v6"))]
    );
    assert_eq!(pending.host_time_ms, T0 + 5);
    assert_eq!(pending.expires_ms, offer.expires_ms);
    assert_eq!(pending.protocol, 2);
    assert!(
        phone.pending_holds(&offer.code, &pending),
        "the pending proof holds with the pair key"
    );
    assert_eq!(
        b.events.drain(),
        vec![Event::PairOfferUpserted(pb::PairOfferInfo {
            offer_id: offer.offer_id.clone(),
            expires_ms: offer.expires_ms,
            created_by: MAC.into(),
            asker: Some(asker_info(&phone, T0 + 5, true)),
        })]
    );
    assert!(outcome_of(&mut wait).is_none(), "it waits");
    // Another device with a wrong proof changes nothing.
    let other = Phone::new("Other");
    assert_eq!(refused(b.request(T0 + 6, &wrong(&other, B))), "Pairing refused.");
    assert!(b.events.drain().is_empty());
    assert_eq!(b.snapshot_offer().and_then(|o| o.asker), Some(asker_info(&phone, T0 + 5, true)));
    // A long host name is cut to DEVICE_NAME_MAX characters, and the proof covers the cut name.
    let long = Book::new().await;
    let offer = long.begin(T0);
    let parts = PendingParts {
        host_name: "\u{1F600}".repeat(50),
        ..long.parts()
    };
    match long.book.request(T0, &phone.ask(&offer.code, A), false, &parts, &long.registry) {
        AskAnswer::Waiting { pending, .. } => {
            assert_eq!(pending.host_name, "\u{1F600}".repeat(40));
            assert!(phone.pending_holds(&offer.code, &pending));
        }
        other => panic!("not waiting: {other:?}"),
    }
}

/// 4.3 step 8: a wrong proof is refused with the same text as no offer, and
/// counts; the right code still works after it.
#[tokio::test]
async fn e714_wrong_proof_counts() {
    let mut b = Book::new().await;
    let phone = Phone::new(PHONE_NAME);
    let no_offer = refused(b.request(T0, &phone.ask("K7QDM2XR9FTP", A)));
    assert_eq!(no_offer, "Pairing refused.");
    let offer = b.begin(T0);
    b.events.drain();
    assert_eq!(refused(b.request(T0 + 1, &wrong(&phone, A))), no_offer, "the same answer");
    assert_eq!(refused(b.request(T0 + 2, &wrong(&phone, A))), no_offer);
    assert!(b.events.drain().is_empty(), "a wrong try publishes nothing");
    assert!(b.snapshot_offer().is_some(), "two tries do not end the offer");
    let (pending, _, _wait) = b.waiting(T0 + 3, &phone.ask(&offer.code, A));
    assert!(phone.pending_holds(&offer.code, &pending), "the right code after two wrong ones");
}

/// 4.3 step 8: `PAIR_TRIES_MAX` counted tries end the offer as `TRIES_USED`.
#[tokio::test]
async fn e714_tries_end_offer() {
    let mut b = Book::new().await;
    let offer = b.begin(T0);
    b.events.drain();
    let phone = Phone::new(PHONE_NAME);
    for peer in [A, A, B, B] {
        refused(b.request(T0 + 1, &wrong(&phone, peer)));
    }
    assert!(b.events.drain().is_empty(), "four tries keep the offer");
    refused(b.request(T0 + 2, &wrong(&phone, C)));
    assert_eq!(b.events.drain(), vec![ended(&offer.offer_id, PairOutcome::TriesUsed)]);
    assert_eq!(b.snapshot_offer(), None);
    assert_eq!(b.book.next_expiry(), None);
    assert_eq!(
        refused(b.request(T0 + 3, &phone.ask(&offer.code, A))),
        "Pairing refused.",
        "the code is dead"
    );
}

/// 4.3 step 8: one address counts at most `PAIR_TRIES_PER_PEER_MAX` tries.
#[tokio::test]
async fn e714_tries_counted_per_peer() {
    let mut b = Book::new().await;
    let offer = b.begin(T0);
    b.events.drain();
    let phone = Phone::new(PHONE_NAME);
    for _ in 0..10 {
        assert_eq!(refused(b.request(T0 + 1, &wrong(&phone, A))), "Pairing refused.");
    }
    refused(b.request(T0 + 1, &wrong(&phone, B)));
    refused(b.request(T0 + 1, &wrong(&phone, B)));
    refused(b.request(T0 + 1, &wrong(&phone, B)));
    assert!(b.events.drain().is_empty(), "A counts 2 and B counts 2: 4");
    assert!(b.snapshot_offer().is_some());
    // A person who mistyped twice still gets in from the same address.
    let (_, _, _wait) = b.waiting(T0 + 2, &phone.ask(&offer.code, A));
    // Another offer: the fifth counted try, from a third address, ends it.
    let offer = b.begin(T0 + 3);
    b.events.drain();
    for peer in [A, A, A, B, B, B, C] {
        refused(b.request(T0 + 4, &wrong(&phone, peer)));
    }
    assert_eq!(b.events.drain(), vec![ended(&offer.offer_id, PairOutcome::TriesUsed)]);
}

/// 4.3 step 7: an offer with an asker counts no try.
#[tokio::test]
async fn e714_claimed_offer_ignores_tries() {
    let mut b = Book::new().await;
    let offer = b.begin(T0);
    let phone = Phone::new(PHONE_NAME);
    let (_, _, mut wait) = b.waiting(T0 + 1, &phone.ask(&offer.code, A));
    b.events.drain();
    for i in 0..20u8 {
        let other = Phone::new("Other");
        let peer = format!("100.64.1.{i}");
        assert_eq!(refused(b.request(T0 + 2, &wrong(&other, &peer))), "Pairing refused.");
    }
    assert!(b.events.drain().is_empty());
    assert_eq!(b.snapshot_offer().and_then(|o| o.asker), Some(asker_info(&phone, T0 + 1, true)));
    assert!(outcome_of(&mut wait).is_none());
}

/// 4.3 step 7: a second device with a good proof ends the offer as
/// `CONTESTED`; the asker gets `CANCELED`; the late device is refused.
#[tokio::test]
async fn e714_second_good_proof_contests() {
    let mut b = Book::new().await;
    let offer = b.begin(T0);
    let phone = Phone::new(PHONE_NAME);
    let (pending, _, mut wait) = b.waiting(T0 + 1, &phone.ask(&offer.code, A));
    b.events.drain();
    let second = Phone::new("Second");
    assert_eq!(refused(b.request(T0 + 2, &second.ask(&offer.code, B))), "Pairing refused.");
    assert_eq!(b.events.drain(), vec![ended(&offer.offer_id, PairOutcome::Contested)]);
    assert_eq!(outcome_of(&mut wait), Some(WaitEnd::Outcome(PairOutcome::Canceled)));
    assert_eq!(b.snapshot_offer(), None);
    match b.request(T0 + 3, &phone.ask(&offer.code, A)) {
        AskAnswer::Kept { pending: again, outcome } => {
            assert_eq!(outcome, PairOutcome::Canceled, "the phone has no row for CONTESTED");
            assert_eq!(again.host_nonce, pending.host_nonce);
        }
        other => panic!("not kept: {other:?}"),
    }
    assert_eq!(refused(b.request(T0 + 4, &second.ask(&offer.code, B))), "Pairing refused.");
}

/// 4.3 step 5 and 4.4: a redial with the claim of the asker gets the same
/// `pair_pending` and takes the place of the older connection; `connected`
/// follows the connection of the asker.
#[tokio::test]
async fn e714_redial_same_claim() {
    let mut b = Book::new().await;
    let offer = b.begin(T0);
    let phone = Phone::new(PHONE_NAME);
    let ask = phone.ask(&offer.code, A);
    let (first, ticket1, mut wait1) = b.waiting(T0 + 1, &ask);
    b.events.drain();
    let (second, ticket2, mut wait2) = b.waiting(T0 + 9, &ask);
    assert_ne!(ticket1, ticket2);
    assert_eq!(second.host_time_ms, T0 + 9);
    assert_eq!(
        pb::PairPending { host_time_ms: 0, ..second },
        pb::PairPending {
            host_time_ms: 0,
            ..first.clone()
        }
    );
    assert_eq!(outcome_of(&mut wait1), Some(WaitEnd::Replaced));
    assert!(b.events.drain().is_empty(), "connected stayed true: nothing to publish");
    // The end of the replaced connection changes nothing.
    b.book.disconnected(T0 + 10, ticket1, &b.registry);
    assert!(b.events.drain().is_empty());
    // The end of the asker's connection does.
    b.book.disconnected(T0 + 11, ticket2, &b.registry);
    let info = pb::PairOfferInfo {
        offer_id: offer.offer_id.clone(),
        expires_ms: offer.expires_ms,
        created_by: MAC.into(),
        asker: Some(asker_info(&phone, T0 + 1, false)),
    };
    assert_eq!(b.events.drain(), vec![Event::PairOfferUpserted(info.clone())]);
    assert_eq!(b.snapshot_offer(), Some(info));
    assert!(outcome_of(&mut wait2).is_none());
    // A redial brings it back.
    let (_, _, _wait3) = b.waiting(T0 + 12, &ask);
    assert_eq!(b.events.drain().len(), 1, "connected true is published");
    assert_eq!(b.snapshot_offer().and_then(|o| o.asker), Some(asker_info(&phone, T0 + 1, true)));
    // The same device ID with another nonce is another claim: refused, the offer has an asker.
    let mut other_claim = Phone::new(PHONE_NAME);
    other_claim.device_id = phone.device_id.clone();
    assert_eq!(refused(b.request(T0 + 13, &wrong(&other_claim, A))), "Pairing refused.");
}

/// 4.4: an ended offer keeps the outcome of its asker; a redial gets the same
/// `pair_pending` and the outcome, before the check of `devices.json`.
#[tokio::test]
async fn e714_outcome_kept() {
    let mut b = Book::new().await;
    let offer = b.begin(T0);
    let phone = Phone::new(PHONE_NAME);
    let (pending, _, mut wait) = b.waiting(T0 + 1, &phone.ask(&offer.code, A));
    b.events.drain();
    let stored = std::cell::Cell::new(false);
    let asker = b
        .book
        .allow(
            T0 + 2,
            &offer.offer_id,
            &phone.device_id,
            |asker: &Asker| {
                assert_eq!(asker.claim, phone.claim(&offer.code));
                // The asker learns nothing before the write is done.
                assert!(outcome_of(&mut wait).is_none(), "the waiter is empty while the device is stored");
                stored.set(true);
                Ok(())
            },
            &b.registry,
        )
        .expect("allowed");
    assert!(stored.get());
    assert_eq!(asker.name, PHONE_NAME);
    assert_eq!(asker.kind, DeviceKind::Phone);
    assert_eq!(asker.machine, MACHINE);
    assert_eq!(outcome_of(&mut wait), Some(WaitEnd::Outcome(PairOutcome::Allowed)));
    assert_eq!(b.events.drain(), vec![ended(&offer.offer_id, PairOutcome::Allowed)]);
    assert_eq!(b.snapshot_offer(), None);
    // The device is in devices.json now: the kept outcome still comes first (step 4 before step 6).
    match b.book.request(T0 + 3, &phone.ask(&offer.code, A), true, &b.parts(), &b.registry) {
        AskAnswer::Kept { pending: again, outcome } => {
            assert_eq!(outcome, PairOutcome::Allowed);
            assert_eq!(again.host_time_ms, T0 + 3);
            assert_eq!(
                pb::PairPending { host_time_ms: 0, ..again },
                pb::PairPending {
                    host_time_ms: 0,
                    ..pending
                }
            );
        }
        other => panic!("not kept: {other:?}"),
    }
    // Another claim of the same device is not kept.
    let mut other = Phone::new(PHONE_NAME);
    other.device_id = phone.device_id.clone();
    assert_eq!(
        refused(b.book.request(T0 + 4, &other.ask(&offer.code, A), true, &b.parts(), &b.registry)),
        "This device ID is paired already."
    );
    // DENY keeps DENIED.
    let offer = b.begin(T0 + 5);
    let denied = Phone::new("Denied");
    let (_, _, mut wait) = b.waiting(T0 + 6, &denied.ask(&offer.code, B));
    b.book
        .deny(T0 + 7, &offer.offer_id, &denied.device_id, &b.registry)
        .expect("denied");
    assert_eq!(outcome_of(&mut wait), Some(WaitEnd::Outcome(PairOutcome::Denied)));
    assert!(matches!(
        b.request(T0 + 8, &denied.ask(&offer.code, B)),
        AskAnswer::Kept {
            outcome: PairOutcome::Denied,
            ..
        }
    ));
}

/// 4.4: a kept outcome lives `PAIR_OFFER_TTL` after the end of its offer.
#[tokio::test]
async fn e714_outcome_dropped_after_ttl() {
    let b = Book::new().await;
    let offer = b.begin(T0);
    let phone = Phone::new(PHONE_NAME);
    let (_, _, _wait) = b.waiting(T0 + 1, &phone.ask(&offer.code, A));
    let end = T0 + 2;
    b.book.deny(end, &offer.offer_id, &phone.device_id, &b.registry).expect("denied");
    assert!(matches!(
        b.request(end + TTL_MS - 1, &phone.ask(&offer.code, A)),
        AskAnswer::Kept { .. }
    ));
    assert_eq!(refused(b.request(end + TTL_MS, &phone.ask(&offer.code, A))), "Pairing refused.");
    assert_eq!(
        refused(b.request(end + 1, &phone.ask(&offer.code, A))),
        "Pairing refused.",
        "dropped for good"
    );
}

/// 3.1: each call first ends an offer whose `expires_ms` passed; `expire`
/// does it alone; an asker gets `EXPIRED` and its outcome is kept.
#[tokio::test]
async fn e714_lazy_expiry() {
    let mut b = Book::new().await;
    let offer = b.begin(T0);
    let phone = Phone::new(PHONE_NAME);
    let (_, _, _wait) = b.waiting(T0 + TTL_MS - 1, &phone.ask(&offer.code, A));
    b.events.drain();
    // A call at `expires_ms` ends it first, then answers.
    let late = Phone::new("Late");
    assert_eq!(refused(b.request(T0 + TTL_MS, &late.ask(&offer.code, B))), "Pairing refused.");
    assert_eq!(b.events.drain(), vec![ended(&offer.offer_id, PairOutcome::Expired)]);
    assert_eq!(b.book.next_expiry(), None);

    let offer = b.begin(T0 + TTL_MS);
    let (_, _, mut wait) = b.waiting(T0 + TTL_MS, &phone.ask(&offer.code, A));
    b.events.drain();
    b.book.expire(T0 + 2 * TTL_MS - 1, &b.registry);
    assert!(b.events.drain().is_empty(), "not yet");
    b.book.expire(T0 + 2 * TTL_MS, &b.registry);
    assert_eq!(b.events.drain(), vec![ended(&offer.offer_id, PairOutcome::Expired)]);
    assert_eq!(outcome_of(&mut wait), Some(WaitEnd::Outcome(PairOutcome::Expired)));
    assert!(matches!(
        b.request(T0 + 2 * TTL_MS + 1, &phone.ask(&offer.code, A)),
        AskAnswer::Kept {
            outcome: PairOutcome::Expired,
            ..
        }
    ));
    // `allow` and `deny` expire first too.
    let offer = b.begin(T0 + 3 * TTL_MS);
    let (_, _, _w) = b.waiting(T0 + 3 * TTL_MS, &phone_again(&offer.code));
    let error = b
        .book
        .deny(T0 + 4 * TTL_MS, &offer.offer_id, &phone_id(), &b.registry)
        .expect_err("expired");
    assert_eq!(error.code, ErrorCode::NotFound);
}

fn phone_again(code: &str) -> Ask {
    let mut phone = Phone::new("Again");
    phone.device_id = phone_id();
    phone.ask(code, C)
}

fn phone_id() -> String {
    "1c2d3e4f-5a6b-4c7d-8e9f-0a1b2c3d4e5f".into()
}

/// 4.5: no event, no snapshot of the book holds the code or the pair key.
#[tokio::test]
async fn e714_no_code_in_events() {
    let mut b = Book::new().await;
    let mut codes = Vec::new();
    let phone = Phone::new(PHONE_NAME);
    for round in 0..3u64 {
        let offer = b.begin(T0 + round);
        codes.push(offer.code.clone());
        let (_, ticket, _wait) = b.waiting(T0 + round, &phone_named(&offer.code, round));
        b.book.disconnected(T0 + round, ticket, &b.registry);
        let snapshot = b.registry.subscribe_host().snapshot;
        let bytes = snapshot.encode_to_vec();
        assert_secret_free(&bytes, &offer.code);
    }
    b.book.end_pairing(T0 + 10, "not-the-offer", &b.registry);
    let events = b.events.drain();
    assert!(events.len() >= 9, "offers, askers, ends: {events:?}");
    for event in events {
        let bytes = pb::HostEvent {
            handle: 1,
            seq: 1,
            event: Some(event),
        }
        .encode_to_vec();
        for code in &codes {
            assert_secret_free(&bytes, code);
        }
    }
    let _ = phone;
}

fn phone_named(code: &str, round: u64) -> Ask {
    Phone::new(&format!("Phone {round}")).ask(code, A)
}

fn assert_secret_free(bytes: &[u8], code: &str) {
    let has = |needle: &[u8]| bytes.windows(needle.len()).any(|w| w == needle);
    assert!(!has(code.as_bytes()), "the code is in a frame");
    assert!(!has(p7::grouped(code).as_bytes()), "the grouped code is in a frame");
    assert!(!has(&p7::pair_key(code)), "the pair key is in a frame");
    assert!(
        !has(hex::encode(p7::pair_key(code)).as_bytes()),
        "the pair key in hex is in a frame"
    );
}

/// 4.5: the checks of `allow`, under the lock of the book.
#[tokio::test]
async fn e714_allow_checks() {
    let mut b = Book::new().await;
    let never = |_: &Asker| -> Result<(), pitwall_core::EngineError> { panic!("the store must not run") };
    let not_found = "No phone asks on this code now.";
    let error = b.book.allow(T0, "nothing", &phone_id(), never, &b.registry).expect_err("no offer");
    assert_eq!((error.code, error.message.as_str()), (ErrorCode::NotFound, not_found));
    let offer = b.begin(T0);
    let error = b
        .book
        .allow(T0, &offer.offer_id, &phone_id(), never, &b.registry)
        .expect_err("no asker");
    assert_eq!((error.code, error.message.as_str()), (ErrorCode::NotFound, not_found));
    let phone = Phone::new(PHONE_NAME);
    let (_, ticket, mut wait) = b.waiting(T0 + 1, &phone.ask(&offer.code, A));
    let error = b
        .book
        .allow(T0 + 2, &pitwall_protocol::ids::new_id(), &phone.device_id, never, &b.registry)
        .expect_err("another offer");
    assert_eq!(error.code, ErrorCode::NotFound);
    let error = b
        .book
        .allow(T0 + 2, &offer.offer_id, &phone_id(), never, &b.registry)
        .expect_err("another device");
    assert_eq!(error.code, ErrorCode::NotFound);
    // A store that fails leaves the offer and its asker.
    b.events.drain();
    let error = b
        .book
        .allow(
            T0 + 3,
            &offer.offer_id,
            &phone.device_id,
            |_| {
                Err(pitwall_core::EngineError::internal(
                    "the device file cannot be written",
                    "disk full",
                ))
            },
            &b.registry,
        )
        .expect_err("the write failed");
    assert_eq!(error.code, ErrorCode::Internal);
    assert_eq!(error.message, "the device file cannot be written: disk full");
    assert!(b.events.drain().is_empty());
    assert!(outcome_of(&mut wait).is_none());
    // Not connected: refused, and the offer stays.
    b.book.disconnected(T0 + 4, ticket, &b.registry);
    b.events.drain();
    let error = b
        .book
        .allow(T0 + 5, &offer.offer_id, &phone.device_id, never, &b.registry)
        .expect_err("not connected");
    assert_eq!(error.code, ErrorCode::FailedPrecondition);
    assert_eq!(
        error.message,
        "Marc\u{2019}s iPhone is not connected now. Open Pitwall on Marc\u{2019}s iPhone to allow it."
    );
    assert!(b.events.drain().is_empty());
    assert_eq!(b.snapshot_offer().and_then(|o| o.asker), Some(asker_info(&phone, T0 + 1, false)));
    // DENY works while not connected.
    b.book.deny(T0 + 6, &offer.offer_id, &phone.device_id, &b.registry).expect("denied");
    assert_eq!(b.events.drain(), vec![ended(&offer.offer_id, PairOutcome::Denied)]);
    // A second answer finds nothing.
    let error = b
        .book
        .deny(T0 + 7, &offer.offer_id, &phone.device_id, &b.registry)
        .expect_err("answered");
    assert_eq!((error.code, error.message.as_str()), (ErrorCode::NotFound, not_found));
}

/// 4.4: `pair_cancel` ends the offer only with the cancel proof, on the
/// connection of the asker.
#[tokio::test]
async fn e714_cancel() {
    let mut b = Book::new().await;
    let offer = b.begin(T0);
    let phone = Phone::new(PHONE_NAME);
    let ask = phone.ask(&offer.code, A);
    let (pending, ticket1, _wait1) = b.waiting(T0 + 1, &ask);
    let (_, ticket2, mut wait2) = b.waiting(T0 + 2, &ask);
    b.events.drain();
    let proof = phone.cancel_proof(&offer.code, &pending);
    let mut bad = proof.clone();
    bad[0] ^= 1;
    assert!(!b.book.cancel(T0 + 3, ticket2, &bad, &b.registry), "a proof that does not hold");
    assert!(
        !b.book.cancel(T0 + 3, ticket1, &proof, &b.registry),
        "a connection that was replaced"
    );
    assert!(!b.book.cancel(T0 + 3, ticket2, &proof[..31], &b.registry), "a short proof");
    assert!(b.events.drain().is_empty());
    assert!(b.book.cancel(T0 + 4, ticket2, &proof, &b.registry));
    assert_eq!(b.events.drain(), vec![ended(&offer.offer_id, PairOutcome::Canceled)]);
    assert_eq!(outcome_of(&mut wait2), Some(WaitEnd::Outcome(PairOutcome::Canceled)));
    assert_eq!(
        input::cancel(&pending.host_id, &phone.device_id, &phone.client_nonce, &pending.host_nonce).len(),
        22 + 36 + 36 + 64
    );
}

/// 4.2: `end_pairing` ends only the offer that it names; an offer with no
/// asker keeps no outcome.
#[tokio::test]
async fn e714_end_pairing() {
    let mut b = Book::new().await;
    let offer = b.begin(T0);
    b.events.drain();
    b.book.end_pairing(T0 + 1, &pitwall_protocol::ids::new_id(), &b.registry);
    assert!(b.events.drain().is_empty());
    assert!(b.snapshot_offer().is_some());
    b.book.end_pairing(T0 + 2, &offer.offer_id, &b.registry);
    assert_eq!(b.events.drain(), vec![ended(&offer.offer_id, PairOutcome::Canceled)]);
    assert_eq!(b.snapshot_offer(), None);
    b.book.end_pairing(T0 + 3, &offer.offer_id, &b.registry);
    assert!(b.events.drain().is_empty(), "an ended offer ends once");
}

/// 4.3 step 6: a device ID that `devices.json` holds is refused, and it is
/// not a try.
#[tokio::test]
async fn e714_paired_already() {
    let mut b = Book::new().await;
    let offer = b.begin(T0);
    b.events.drain();
    let phone = Phone::new(PHONE_NAME);
    for _ in 0..8 {
        let answer = b.book.request(T0 + 1, &wrong(&phone, A), true, &b.parts(), &b.registry);
        assert_eq!(refused(answer), "This device ID is paired already.");
    }
    let answer = b.book.request(T0 + 1, &phone.ask(&offer.code, A), true, &b.parts(), &b.registry);
    assert_eq!(refused(answer), "This device ID is paired already.");
    assert!(b.events.drain().is_empty(), "no try counted, no asker");
    assert!(b.snapshot_offer().is_some_and(|o| o.asker.is_none()));
}

/// 4.3 steps 7 and 8: the log lines of the book, each with the offer ID and
/// the address; "no longer count" once for each address and offer.
#[tokio::test]
async fn e714_log_lines() {
    p7::capture_log();
    let b = Book::new().await;
    let offer = b.begin(T0);
    let phone = Phone::new(PHONE_NAME);
    let line_count = |text: &str, offer_id: &str, peer: &str| {
        p7::log_lines()
            .lines()
            .filter(|l| l.contains(text) && l.contains(offer_id) && l.contains(peer))
            .count()
    };
    for _ in 0..5 {
        refused(b.request(T0 + 1, &wrong(&phone, "100.64.3.1")));
    }
    assert_eq!(
        line_count("pairing tries of this address no longer count", &offer.offer_id, "100.64.3.1"),
        1,
        "one line for the address on this offer:\n{}",
        p7::log_lines()
    );
    for peer in ["100.64.3.2", "100.64.3.2", "100.64.3.3"] {
        refused(b.request(T0 + 1, &wrong(&phone, peer)));
    }
    assert_eq!(
        line_count("pairing offer ended after failed tries", &offer.offer_id, "100.64.3.3"),
        1,
        "{}",
        p7::log_lines()
    );
    let offer = b.begin(T0 + 2);
    let (_, _, _wait) = b.waiting(T0 + 3, &phone.ask(&offer.code, "100.64.3.4"));
    let second = Phone::new("Second");
    refused(b.request(T0 + 4, &second.ask(&offer.code, "100.64.3.5")));
    assert_eq!(
        line_count("pairing offer contested", &offer.offer_id, "100.64.3.5"),
        1,
        "{}",
        p7::log_lines()
    );
    let log = p7::log_lines();
    let key = hex::encode(p7::pair_key(&offer.code));
    for secret in [offer.code.clone(), p7::grouped(&offer.code), key.clone(), key.to_uppercase()] {
        assert!(!log.contains(&secret), "a secret in the log: {secret}");
    }
}
