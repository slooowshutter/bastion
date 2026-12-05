//! Acceptance tests of card E716: `begin_pairing`, `end_pairing` and
//! `answer_pair`, the pair link and the expiry task (CONTRACTS-7.md 4.2,
//! 4.5, 5.1, 8.1). The commands go to `pair_answer::execute` as `conn.rs`
//! sends them; the asker is made in the book, as `pair_wire.rs` makes it.

#[path = "support/p7.rs"]
mod p7;

use std::os::fd::AsFd;
use std::sync::atomic::Ordering;

use bastion_net::devices::CLI_DEVICE_ID;
use bastion_net::pair_answer;
use bastion_net::pairing::{AskAnswer, WaitEnd, Waiter};
use bastion_protocol::pb::client_message::Body as FromClient;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::host_message::Body as FromHost;
use bastion_protocol::pb::{self, DeviceKind, ErrorCode, PairDecision, PairOutcome};
use bastion_term::registry::Caller;
use p7::{HOST_NAME, PATIENCE, PHONE_NAME, Phone, T0, TTL_MS, TestHost};

const A: &str = "127.0.0.1";

fn local_tool() -> Caller {
    Caller {
        device_id: CLI_DEVICE_ID.into(),
        local: true,
        connection: 1,
        peer_pid: None,
    }
}

fn token_device(host: &TestHost) -> Caller {
    Caller {
        device_id: host.mac.device_id.clone(),
        local: false,
        connection: 2,
        peer_pid: None,
    }
}

async fn run(host: &TestHost, caller: &Caller, body: Body) -> pb::CommandResult {
    run_with_id(host, caller, &bastion_protocol::ids::new_id(), body).await
}

async fn run_with_id(host: &TestHost, caller: &Caller, command_id: &str, body: Body) -> pb::CommandResult {
    let command = pb::Command {
        command_id: command_id.to_string(),
        body: Some(body),
    };
    let id = command.command_id.clone();
    let result = pair_answer::execute(command, caller, &host.host.name, &host.devices, &host.registry).await;
    assert_eq!(result.command_id, id, "the result has the ID of the command");
    result
}

fn offer_of(result: pb::CommandResult) -> pb::PairingOffer {
    match result.result {
        Some(Outcome::PairingOffer(offer)) => offer,
        other => panic!("not a pairing offer: {other:?}"),
    }
}

fn error_of(result: pb::CommandResult) -> (ErrorCode, String) {
    match result.result {
        Some(Outcome::Error(error)) => (ErrorCode::try_from(error.code).unwrap_or(ErrorCode::Unspecified), error.message),
        other => panic!("not an error: {other:?}"),
    }
}

fn is_done(result: &pb::CommandResult) -> bool {
    matches!(result.result, Some(Outcome::Done(_)))
}

fn answer(offer_id: &str, device_id: &str, decision: i32) -> Body {
    Body::AnswerPair(pb::AnswerPair {
        offer_id: offer_id.into(),
        device_id: device_id.into(),
        decision,
    })
}

/// An asker for the live offer, made in the book.
fn ask(host: &TestHost, phone: &Phone, code: &str) -> (pb::PairPending, u64, Waiter) {
    match host
        .book()
        .request(host.book().now(), &phone.ask(code, A), false, &host.parts(), &host.registry)
    {
        AskAnswer::Waiting { pending, ticket, wait } => (pending, ticket, wait),
        other => panic!("not waiting: {other:?}"),
    }
}

/// A keyed device of this host, as the caller of a command.
fn keyed_caller(host: &TestHost) -> Caller {
    let phone = Phone::new("Paired phone");
    host.devices.store_paired(&phone.paired(CLI_DEVICE_ID, T0)).expect("stored");
    Caller {
        device_id: phone.device_id,
        local: false,
        connection: 3,
        peer_pid: None,
    }
}

/// 4.5: an approver makes an offer: the local socket, or a token device; a
/// keyed device does not. A repeated `command_id` makes a new offer.
#[tokio::test(flavor = "multi_thread")]
async fn e716_begin_needs_approver() {
    let host = TestHost::start().await;
    host.fixed_clock();
    let mut events = host.events();
    let first = offer_of(run(&host, &local_tool(), Body::BeginPairing(pb::BeginPairing {})).await);
    assert_eq!(first.expires_ms, T0 + TTL_MS);
    assert_eq!(bastion_net::keys::read_code(&first.code).as_deref(), Some(first.code.as_str()));
    let info = events.upserted().await;
    assert_eq!(
        info,
        pb::PairOfferInfo {
            offer_id: first.offer_id.clone(),
            expires_ms: T0 + TTL_MS,
            created_by: CLI_DEVICE_ID.into(),
            asker: None,
        }
    );
    let second = offer_of(run(&host, &token_device(&host), Body::BeginPairing(pb::BeginPairing {})).await);
    assert_ne!(second.offer_id, first.offer_id, "a repeat makes a new offer in place of the first");
    assert_eq!(events.ended().await.outcome, PairOutcome::Replaced as i32);
    assert_eq!(events.upserted().await.created_by, host.mac.device_id);
    // 8.1: none of these commands is stored, so the same `command_id` twice
    // makes two offers.
    let id = bastion_protocol::ids::new_id();
    let once = offer_of(run_with_id(&host, &local_tool(), &id, Body::BeginPairing(pb::BeginPairing {})).await);
    let twice = offer_of(run_with_id(&host, &local_tool(), &id, Body::BeginPairing(pb::BeginPairing {})).await);
    assert_ne!(once.offer_id, twice.offer_id, "a repeated command_id makes a new offer");
    assert_ne!(once.offer_id, second.offer_id);
    let second = twice;

    let keyed = keyed_caller(&host);
    let refused = run(&host, &keyed, Body::BeginPairing(pb::BeginPairing {})).await;
    assert_eq!(
        error_of(refused),
        (ErrorCode::FailedPrecondition, "Add a phone from a Mac.".to_string())
    );
    assert_eq!(
        host.offer().map(|o| o.offer_id),
        Some(second.offer_id),
        "the offer of the Mac lives on"
    );
}

/// 4.5: a keyed device answers nothing and ends nothing.
#[tokio::test(flavor = "multi_thread")]
async fn e716_keyed_device_cannot_answer() {
    let host = TestHost::start().await;
    let offer = offer_of(run(&host, &local_tool(), Body::BeginPairing(pb::BeginPairing {})).await);
    let phone = Phone::new(PHONE_NAME);
    let (_, _, mut wait) = ask(&host, &phone, &offer.code);
    let keyed = keyed_caller(&host);
    let text = "Answer pairing requests on your Mac.".to_string();
    let ended = run(
        &host,
        &keyed,
        Body::EndPairing(pb::EndPairing {
            offer_id: offer.offer_id.clone(),
        }),
    )
    .await;
    assert_eq!(error_of(ended), (ErrorCode::FailedPrecondition, text.clone()));
    for decision in [PairDecision::Allow, PairDecision::Deny] {
        let answered = run(&host, &keyed, answer(&offer.offer_id, &phone.device_id, decision as i32)).await;
        assert_eq!(error_of(answered), (ErrorCode::FailedPrecondition, text.clone()));
    }
    assert!(host.offer().and_then(|o| o.asker).is_some(), "the offer and its asker live on");
    assert!(wait.try_recv().is_err());
    assert_eq!(host.devices.key_of(&phone.device_id), None);
}

/// 4.2: with no listen address, no offer.
#[tokio::test(flavor = "multi_thread")]
async fn e716_begin_without_listener_refused() {
    let host = TestHost::start().await;
    host.book().set_addresses(Vec::new());
    let mut events = host.events();
    let refused = run(&host, &local_tool(), Body::BeginPairing(pb::BeginPairing {})).await;
    assert_eq!(
        error_of(refused),
        (
            ErrorCode::FailedPrecondition,
            "Marc\u{2019}s Mac mini does not listen on the tailnet, so a phone cannot reach it.".to_string()
        )
    );
    assert!(events.drain().is_empty());
    assert_eq!(host.offer(), None);
}

/// 5.1: the link of the answer, exactly.
#[tokio::test(flavor = "multi_thread")]
async fn e716_link_form() {
    let host = TestHost::start().await;
    host.book().set_addresses(vec![
        "[fd7a:115c:a1e0::1]:7433".parse().expect("v6"),
        "100.64.0.1:7444".parse().expect("v4"),
    ]);
    let offer = offer_of(run(&host, &local_tool(), Body::BeginPairing(pb::BeginPairing {})).await);
    assert_eq!(
        offer.link,
        format!(
            "bastion://pair?v=1&host=100.64.0.1&port=7444&name=Marc%E2%80%99s%20Mac%20mini&code={}",
            offer.code
        )
    );
    host.book().set_addresses(vec!["[fd7a:115c:a1e0::1]:7433".parse().expect("v6")]);
    let offer = offer_of(run(&host, &local_tool(), Body::BeginPairing(pb::BeginPairing {})).await);
    assert_eq!(
        offer.link,
        format!(
            "bastion://pair?v=1&host=fd7a:115c:a1e0::1&port=7433&name=Marc%E2%80%99s%20Mac%20mini&code={}",
            offer.code
        )
    );
    // The pure function: the name cut to DEVICE_NAME_MAX characters.
    let listen = ["100.64.0.1:7433".parse().expect("v4")];
    let name = format!("{}xyz", "a".repeat(40));
    assert_eq!(
        pair_answer::pair_link(&listen, &name, "K7QDM2XR9FTP").as_deref(),
        Some(
            format!(
                "bastion://pair?v=1&host=100.64.0.1&port=7433&name={}&code=K7QDM2XR9FTP",
                "a".repeat(40)
            )
            .as_str()
        )
    );
    assert_eq!(pair_answer::pair_link(&[], HOST_NAME, "K7QDM2XR9FTP"), None);
    // The name rule (section 1): a forbidden scalar is removed, before the
    // cut; U+200C and U+200D stay.
    let name = format!("{}\u{200B}{}", "a".repeat(20), "a".repeat(20));
    assert_eq!(
        pair_answer::pair_link(&listen, &name, "K7QDM2XR9FTP").as_deref(),
        Some(
            format!(
                "bastion://pair?v=1&host=100.64.0.1&port=7433&name={}&code=K7QDM2XR9FTP",
                "a".repeat(40)
            )
            .as_str()
        )
    );
    let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}";
    assert_eq!(
        pair_answer::pair_link(&listen, &format!("Marc\u{FEFF}s\u{200C} {family}\n"), "K7QDM2XR9FTP").as_deref(),
        Some(
            "bastion://pair?v=1&host=100.64.0.1&port=7433\
             &name=Marcs%E2%80%8C%20%F0%9F%91%A8%E2%80%8D%F0%9F%91%A9%E2%80%8D%F0%9F%91%A7&code=K7QDM2XR9FTP"
        )
    );
    // The longest link fits PAIR_LINK_MAX_BYTES.
    let v6 = ["[fd7a:115c:a1e0:ab12:4843:cd96:6258:b240]:65535".parse().expect("v6")];
    let link = pair_answer::pair_link(&v6, &"\u{1F600}".repeat(41), "ZZZZZZZZZZZZ").expect("a link");
    assert!(link.len() <= bastion_core::limits::PAIR_LINK_MAX_BYTES, "{} bytes", link.len());
    assert_eq!(link.matches("%F0%9F%98%80").count(), 40);
    assert!(!link.contains(' '), "no space in a link");
    assert!(!link.contains('[') && !link.contains(']'), "no bracket in a link: {link}");
    assert!(link.contains("&host=fd7a:115c:a1e0:ab12:4843:cd96:6258:b240&port=65535&"), "{link}");
}

/// 4.5 `ALLOW`: the device is written to `devices.json`, then the offer ends
/// as `ALLOWED`.
#[tokio::test(flavor = "multi_thread")]
async fn e716_allow_stores_then_answers() {
    let host = TestHost::start().await;
    let clock = host.fixed_clock();
    let offer = offer_of(run(&host, &local_tool(), Body::BeginPairing(pb::BeginPairing {})).await);
    let phone = Phone::new(PHONE_NAME);
    let (_, _, wait) = ask(&host, &phone, &offer.code);
    clock.store(T0 + 77, Ordering::SeqCst);
    let mut events = host.events();
    let devices = host.devices.clone();
    let device_id = phone.device_id.clone();
    // When the asker learns ALLOWED, the device is stored already.
    let seen = tokio::spawn(async move {
        let end = wait.await.expect("an end");
        (end, devices.is_keyed(&device_id))
    });
    let result = run(
        &host,
        &local_tool(),
        answer(&offer.offer_id, &phone.device_id, PairDecision::Allow as i32),
    )
    .await;
    assert!(is_done(&result), "{result:?}");
    let (end, stored_before) = tokio::time::timeout(PATIENCE, seen).await.expect("in time").expect("the task");
    assert_eq!(end, WaitEnd::Outcome(PairOutcome::Allowed));
    assert!(stored_before, "stored before the asker learned it");
    assert_eq!(events.ended().await.outcome, PairOutcome::Allowed as i32);
    let entry = host
        .devices
        .list()
        .expect("the list")
        .into_iter()
        .find(|d| d.device_id == phone.device_id)
        .expect("stored");
    assert!(entry.keyed);
    assert_eq!(entry.name, PHONE_NAME);
    assert_eq!(entry.kind, DeviceKind::Phone);
    assert_eq!(entry.paired_ms, T0 + 77);
    assert_eq!(entry.approved_by, CLI_DEVICE_ID);
    assert_eq!(
        host.devices.key_of(&phone.device_id).map(|k| k.public_key),
        Some(phone.key.public.clone())
    );
    // A token device that allows is the approver of record.
    let offer = offer_of(run(&host, &token_device(&host), Body::BeginPairing(pb::BeginPairing {})).await);
    let other = Phone::new("Other");
    let (_, _, _wait) = ask(&host, &other, &offer.code);
    assert!(is_done(
        &run(
            &host,
            &token_device(&host),
            answer(&offer.offer_id, &other.device_id, PairDecision::Allow as i32)
        )
        .await
    ));
    let entry = host
        .devices
        .list()
        .expect("list")
        .into_iter()
        .find(|d| d.device_id == other.device_id)
        .expect("stored");
    assert_eq!(entry.approved_by, host.mac.device_id);
}

/// 4.5: a write of `devices.json` that fails answers `INTERNAL` with its
/// cause, and the offer and its asker stay.
#[tokio::test(flavor = "multi_thread")]
async fn e716_allow_write_fails_is_internal() {
    let host = TestHost::start().await;
    let offer = offer_of(run(&host, &local_tool(), Body::BeginPairing(pb::BeginPairing {})).await);
    let phone = Phone::new(PHONE_NAME);
    let (_, _, mut wait) = ask(&host, &phone, &offer.code);
    // The new file is written beside the old one, then renamed: a folder in its place fails the write.
    let blocker = host.paths.devices_file().with_extension("json.tmp");
    std::fs::create_dir_all(&blocker).expect("a folder in the way");
    let mut events = host.events();
    let result = run(
        &host,
        &local_tool(),
        answer(&offer.offer_id, &phone.device_id, PairDecision::Allow as i32),
    )
    .await;
    let (code, message) = error_of(result);
    assert_eq!(code, ErrorCode::Internal);
    assert!(message.contains("the device file cannot be written"), "{message}");
    assert!(events.drain().is_empty(), "nothing ended");
    assert!(wait.try_recv().is_err(), "the asker still waits");
    let asker = host.offer().and_then(|o| o.asker).expect("the asker stays");
    assert!(asker.connected);
    assert_eq!(host.devices.key_of(&phone.device_id), None);
    std::fs::remove_dir(&blocker).expect("remove the folder");
    let result = run(
        &host,
        &local_tool(),
        answer(&offer.offer_id, &phone.device_id, PairDecision::Allow as i32),
    )
    .await;
    assert!(is_done(&result), "{result:?}");
    assert!(host.devices.is_keyed(&phone.device_id));
}

/// 4.5 `DENY`: the offer ends as `DENIED`, nothing is stored.
#[tokio::test(flavor = "multi_thread")]
async fn e716_deny() {
    let host = TestHost::start().await;
    let offer = offer_of(run(&host, &local_tool(), Body::BeginPairing(pb::BeginPairing {})).await);
    let phone = Phone::new(PHONE_NAME);
    let (_, _, mut wait) = ask(&host, &phone, &offer.code);
    let mut events = host.events();
    let result = run(
        &host,
        &token_device(&host),
        answer(&offer.offer_id, &phone.device_id, PairDecision::Deny as i32),
    )
    .await;
    assert!(is_done(&result), "{result:?}");
    assert_eq!(wait.try_recv().ok(), Some(WaitEnd::Outcome(PairOutcome::Denied)));
    assert_eq!(events.ended().await.outcome, PairOutcome::Denied as i32);
    assert_eq!(host.devices.key_of(&phone.device_id), None);
    assert_eq!(host.offer(), None);
}

/// 4.2: `end_pairing` cancels the offer that it names, and answers `done` in
/// every case.
#[tokio::test(flavor = "multi_thread")]
async fn e716_end_pairing_cancels() {
    let host = TestHost::start().await;
    let offer = offer_of(run(&host, &local_tool(), Body::BeginPairing(pb::BeginPairing {})).await);
    let mut events = host.events();
    let other = run(
        &host,
        &local_tool(),
        Body::EndPairing(pb::EndPairing {
            offer_id: bastion_protocol::ids::new_id(),
        }),
    )
    .await;
    assert!(is_done(&other));
    assert!(host.offer().is_some(), "another offer ID ends nothing");
    let end = Body::EndPairing(pb::EndPairing {
        offer_id: offer.offer_id.clone(),
    });
    assert!(is_done(&run(&host, &token_device(&host), end.clone()).await));
    assert_eq!(
        events.ended().await,
        pb::PairOfferEnded {
            offer_id: offer.offer_id.clone(),
            outcome: PairOutcome::Canceled as i32,
        }
    );
    assert_eq!(host.offer(), None);
    assert!(is_done(&run(&host, &local_tool(), end).await), "done for an ended offer too");
    assert!(events.drain().is_empty());
}

/// 4.5: both IDs must name the live offer and its asker; a second answer
/// finds nothing.
#[tokio::test(flavor = "multi_thread")]
async fn e716_wrong_ids_not_found() {
    let host = TestHost::start().await;
    let not_found = (ErrorCode::NotFound, "No phone asks on this code now.".to_string());
    let phone = Phone::new(PHONE_NAME);
    let none = run(
        &host,
        &local_tool(),
        answer(&bastion_protocol::ids::new_id(), &phone.device_id, PairDecision::Allow as i32),
    )
    .await;
    assert_eq!(error_of(none), not_found, "no offer");
    let offer = offer_of(run(&host, &local_tool(), Body::BeginPairing(pb::BeginPairing {})).await);
    let no_asker = run(
        &host,
        &local_tool(),
        answer(&offer.offer_id, &phone.device_id, PairDecision::Deny as i32),
    )
    .await;
    assert_eq!(error_of(no_asker), not_found, "no asker");
    let (_, _, _wait) = ask(&host, &phone, &offer.code);
    let other_offer = run(
        &host,
        &local_tool(),
        answer(&bastion_protocol::ids::new_id(), &phone.device_id, PairDecision::Allow as i32),
    )
    .await;
    assert_eq!(error_of(other_offer), not_found);
    let other_device = run(
        &host,
        &local_tool(),
        answer(&offer.offer_id, &bastion_protocol::ids::new_id(), PairDecision::Allow as i32),
    )
    .await;
    assert_eq!(error_of(other_device), not_found);
    assert_eq!(host.devices.key_of(&phone.device_id), None);
    assert!(is_done(
        &run(
            &host,
            &local_tool(),
            answer(&offer.offer_id, &phone.device_id, PairDecision::Allow as i32)
        )
        .await
    ));
    let again = run(
        &host,
        &local_tool(),
        answer(&offer.offer_id, &phone.device_id, PairDecision::Deny as i32),
    )
    .await;
    assert_eq!(error_of(again), not_found, "the first answer counts");
}

/// 4.5: a decision that is not `ALLOW` or `DENY` is `INVALID_ARGUMENT`, and
/// the offer stays.
#[tokio::test(flavor = "multi_thread")]
async fn e716_bad_decision_invalid() {
    let host = TestHost::start().await;
    let offer = offer_of(run(&host, &local_tool(), Body::BeginPairing(pb::BeginPairing {})).await);
    let phone = Phone::new(PHONE_NAME);
    let (_, _, mut wait) = ask(&host, &phone, &offer.code);
    for decision in [PairDecision::Unspecified as i32, 7, -1] {
        let result = run(&host, &local_tool(), answer(&offer.offer_id, &phone.device_id, decision)).await;
        assert_eq!(error_of(result).0, ErrorCode::InvalidArgument, "decision {decision}");
    }
    assert!(wait.try_recv().is_err());
    assert!(host.offer().and_then(|o| o.asker).is_some());
}

/// 4.5, D74: an expiry and a `pair_cancel` that come while the write of
/// `devices.json` is held up end with `ALLOWED` and a stored device, or with
/// no stored device; never a stored device and another outcome.
#[tokio::test(flavor = "multi_thread")]
async fn e716_allow_is_atomic() {
    for round in 0..4 {
        let host = TestHost::start().await;
        let clock = host.fixed_clock();
        let offer = offer_of(run(&host, &local_tool(), Body::BeginPairing(pb::BeginPairing {})).await);
        let phone = Phone::new(PHONE_NAME);
        let (pending, ticket, wait) = ask(&host, &phone, &offer.code);
        let mut events = host.events();
        // Hold the lock of `devices.lock`: the write of ALLOW waits for it.
        let lock = std::fs::OpenOptions::new()
            .write(true)
            .create(true)
            .truncate(false)
            .open(host.paths.devices_file().with_extension("lock"))
            .expect("the lock file");
        rustix::fs::flock(lock.as_fd(), rustix::fs::FlockOperation::LockExclusive).expect("locked");
        let allow = {
            let (devices, registry, name) = (host.devices.clone(), host.registry.clone(), host.host.name.clone());
            let body = answer(&offer.offer_id, &phone.device_id, PairDecision::Allow as i32);
            tokio::spawn(async move {
                let command = pb::Command {
                    command_id: bastion_protocol::ids::new_id(),
                    body: Some(body),
                };
                pair_answer::execute(command, &local_tool(), &name, &devices, &registry).await
            })
        };
        // Give ALLOW the first turn in some rounds, none in others: every order must hold.
        if round % 2 == 0 {
            tokio::task::yield_now().await;
            tokio::time::sleep(std::time::Duration::from_millis(50)).await;
        }
        clock.store(T0 + TTL_MS + 1, Ordering::SeqCst);
        let expire = {
            let (devices, registry) = (host.devices.clone(), host.registry.clone());
            tokio::task::spawn_blocking(move || devices.pair_book().expire(T0 + TTL_MS + 1, &registry))
        };
        let cancel = {
            let (devices, registry) = (host.devices.clone(), host.registry.clone());
            let proof = phone.cancel_proof(&offer.code, &pending);
            tokio::task::spawn_blocking(move || devices.pair_book().cancel(T0 + 1, ticket, &proof, &registry))
        };
        rustix::fs::flock(lock.as_fd(), rustix::fs::FlockOperation::Unlock).expect("unlocked");
        let result = tokio::time::timeout(PATIENCE, allow).await.expect("in time").expect("the task");
        expire.await.expect("expire");
        cancel.await.expect("cancel");
        let end = tokio::time::timeout(PATIENCE, wait).await.expect("in time").expect("an end");
        let ended = events.ended().await;
        assert!(
            events
                .drain()
                .iter()
                .all(|e| !matches!(e, pb::host_event::Event::PairOfferEnded(_))),
            "one end only"
        );
        let stored = host.devices.is_keyed(&phone.device_id);
        if stored {
            assert!(is_done(&result), "round {round}: {result:?}");
            assert_eq!(end, WaitEnd::Outcome(PairOutcome::Allowed), "round {round}");
            assert_eq!(ended.outcome, PairOutcome::Allowed as i32, "round {round}");
        } else {
            assert_ne!(ended.outcome, PairOutcome::Allowed as i32, "round {round}");
            assert_eq!(error_of(result).0, ErrorCode::NotFound, "round {round}");
        }
    }
}

/// 4.4, D75: `ALLOW` while the asker is not connected is refused and the
/// offer stays; `DENY` then works.
#[tokio::test(flavor = "multi_thread")]
async fn e716_allow_needs_connected_asker() {
    let host = TestHost::start().await;
    let offer = offer_of(run(&host, &local_tool(), Body::BeginPairing(pb::BeginPairing {})).await);
    let phone = Phone::new(PHONE_NAME);
    let (_, ticket, _wait) = ask(&host, &phone, &offer.code);
    host.book().disconnected(host.book().now(), ticket, &host.registry);
    let mut events = host.events();
    let result = run(
        &host,
        &local_tool(),
        answer(&offer.offer_id, &phone.device_id, PairDecision::Allow as i32),
    )
    .await;
    assert_eq!(
        error_of(result),
        (
            ErrorCode::FailedPrecondition,
            "Marc\u{2019}s iPhone is not connected now. Open Bastion on Marc\u{2019}s iPhone to allow it.".to_string()
        )
    );
    assert!(events.drain().is_empty());
    assert_eq!(host.devices.key_of(&phone.device_id), None);
    let asker = host.offer().and_then(|o| o.asker).expect("the asker stays");
    assert!(!asker.connected);
    let result = run(
        &host,
        &local_tool(),
        answer(&offer.offer_id, &phone.device_id, PairDecision::Deny as i32),
    )
    .await;
    assert!(is_done(&result), "{result:?}");
    assert_eq!(events.ended().await.outcome, PairOutcome::Denied as i32);
    assert_eq!(host.offer(), None);
}

/// 3.1, D42: the expiry task ends an offer at its `expires_ms`, with no other
/// call. The clock of the book moves; nothing sleeps.
#[tokio::test(flavor = "multi_thread")]
async fn e716_expiry_task() {
    let host = TestHost::start().await;
    let clock = host.fixed_clock();
    let offer = offer_of(run(&host, &local_tool(), Body::BeginPairing(pb::BeginPairing {})).await);
    let phone = Phone::new(PHONE_NAME);
    let (_, _, wait) = ask(&host, &phone, &offer.code);
    let mut events = host.events();
    clock.store(T0 + TTL_MS, Ordering::SeqCst);
    // A new clock wakes the task, which reads the time again.
    let read = clock.clone();
    host.book().set_clock(std::sync::Arc::new(move || read.load(Ordering::SeqCst)));
    assert_eq!(
        events.ended().await,
        pb::PairOfferEnded {
            offer_id: offer.offer_id,
            outcome: PairOutcome::Expired as i32,
        }
    );
    let end = tokio::time::timeout(PATIENCE, wait).await.expect("in time").expect("an end");
    assert_eq!(end, WaitEnd::Outcome(PairOutcome::Expired));
    assert_eq!(host.offer(), None);
}

/// 8.1: on the wire, `conn.rs` sends the commands of an approver here,
/// before the upper engine.
#[tokio::test(flavor = "multi_thread")]
async fn e716_begin_on_the_wire() {
    let host = TestHost::start().await;
    let mut mac = host.mac().await;
    let result = mac.command(Body::BeginPairing(pb::BeginPairing {})).await.expect("a result");
    let offer = offer_of(result);
    assert!(
        offer
            .link
            .starts_with(&format!("bastion://pair?v=1&host=127.0.0.1&port={}&name=", host.ws.port()))
    );
    assert_eq!(
        host.offer().map(|o| (o.offer_id, o.created_by)),
        Some((offer.offer_id.clone(), host.mac.device_id.clone()))
    );
    let result = mac
        .command(Body::EndPairing(pb::EndPairing { offer_id: offer.offer_id }))
        .await
        .expect("a result");
    assert!(is_done(&result));
    assert_eq!(host.offer(), None);
}

/// 4.5, D30: a caller that is not an approver gets the texts of 4.5 for each
/// command, and the offer, its asker and the file stay as they were.
async fn assert_no_approver(host: &TestHost, caller: &Caller, offer: &pb::PairingOffer, phone: &Phone, wait: &mut Waiter) {
    let mut events = host.events();
    let begin = run(host, caller, Body::BeginPairing(pb::BeginPairing {})).await;
    assert_eq!(
        error_of(begin),
        (ErrorCode::FailedPrecondition, "Add a phone from a Mac.".to_string())
    );
    let text = "Answer pairing requests on your Mac.".to_string();
    let end = run(
        host,
        caller,
        Body::EndPairing(pb::EndPairing {
            offer_id: offer.offer_id.clone(),
        }),
    )
    .await;
    assert_eq!(error_of(end), (ErrorCode::FailedPrecondition, text.clone()));
    for decision in [PairDecision::Allow, PairDecision::Deny] {
        let answered = run(host, caller, answer(&offer.offer_id, &phone.device_id, decision as i32)).await;
        assert_eq!(error_of(answered), (ErrorCode::FailedPrecondition, text.clone()), "{decision:?}");
    }
    assert!(events.drain().is_empty(), "nothing was published");
    let live = host.offer().expect("the offer lives on");
    assert_eq!(live.offer_id, offer.offer_id, "the offer did not change");
    assert_eq!(live.asker.map(|a| a.device_id), Some(phone.device_id.clone()));
    assert!(wait.try_recv().is_err(), "the asker still waits");
}

/// 4.5, D30, section 13: a revoked keyed device whose connection is still
/// open (3.4) is no approver.
#[tokio::test(flavor = "multi_thread")]
async fn e716_revoked_keyed_device_cannot_answer() {
    let host = TestHost::start().await;
    let offer = offer_of(run(&host, &local_tool(), Body::BeginPairing(pb::BeginPairing {})).await);
    let phone = Phone::new(PHONE_NAME);
    let (_, _, mut wait) = ask(&host, &phone, &offer.code);
    let stolen = keyed_caller(&host);
    host.devices.revoke(&stolen.device_id).expect("revoked");
    assert_no_approver(&host, &stolen, &offer, &phone, &mut wait).await;
    assert_eq!(host.devices.key_of(&phone.device_id), None, "nothing stored");
}

/// 4.5: a revoked token device is no approver.
#[tokio::test(flavor = "multi_thread")]
async fn e716_revoked_token_device_cannot_answer() {
    let host = TestHost::start().await;
    let offer = offer_of(run(&host, &local_tool(), Body::BeginPairing(pb::BeginPairing {})).await);
    let phone = Phone::new(PHONE_NAME);
    let (_, _, mut wait) = ask(&host, &phone, &offer.code);
    host.devices.revoke(&host.mac.device_id).expect("revoked");
    assert_no_approver(&host, &token_device(&host), &offer, &phone, &mut wait).await;
}

/// 4.5: a device that the file does not know is no approver.
#[tokio::test(flavor = "multi_thread")]
async fn e716_unknown_device_cannot_answer() {
    let host = TestHost::start().await;
    let offer = offer_of(run(&host, &local_tool(), Body::BeginPairing(pb::BeginPairing {})).await);
    let phone = Phone::new(PHONE_NAME);
    let (_, _, mut wait) = ask(&host, &phone, &offer.code);
    let stranger = Caller {
        device_id: bastion_protocol::ids::new_id(),
        local: false,
        connection: 9,
        peer_pid: None,
    };
    assert_no_approver(&host, &stranger, &offer, &phone, &mut wait).await;
}

/// 4.5: when `devices.json` cannot be read, no device is an approver (the
/// check fails closed); the local socket still is.
#[tokio::test(flavor = "multi_thread")]
async fn e716_unreadable_devices_file_is_no_approver() {
    let host = TestHost::start().await;
    let offer = offer_of(run(&host, &local_tool(), Body::BeginPairing(pb::BeginPairing {})).await);
    let phone = Phone::new(PHONE_NAME);
    let (_, _, mut wait) = ask(&host, &phone, &offer.code);
    std::fs::write(host.paths.devices_file(), "{ not json").expect("a broken file");
    assert_no_approver(&host, &token_device(&host), &offer, &phone, &mut wait).await;
    let ended = run(
        &host,
        &local_tool(),
        Body::EndPairing(pb::EndPairing {
            offer_id: offer.offer_id.clone(),
        }),
    )
    .await;
    assert!(is_done(&ended), "the local socket is an approver: {ended:?}");
    assert_eq!(host.offer(), None);
}

/// 3.2 host step 7, 4.5: a connection that proved itself with a key carries
/// that device as its caller, so it is no approver. Needs E705 (the keyed
/// handshake) on the way to E716.
#[tokio::test(flavor = "multi_thread")]
async fn e716_keyed_connection_is_no_approver() {
    let host = TestHost::start().await;
    let phone = Phone::new("Paired phone");
    let file = host.paths.devices_file();
    let mut json: serde_json::Value = serde_json::from_slice(&std::fs::read(&file).expect("devices.json")).expect("JSON");
    json["devices"].as_array_mut().expect("devices").push(serde_json::json!({
        "device_id": phone.device_id,
        "name": phone.name,
        "token_sha256": "",
        "revoked": false,
        "kind": "phone",
        "public_key": hex::encode(&phone.key.public),
        "paired_ms": T0,
        "approved_by": CLI_DEVICE_ID,
    }));
    std::fs::write(&file, serde_json::to_vec_pretty(&json).expect("encodes")).expect("write");
    let mut raw = host.raw_ws().await;
    let nonce = p7::random_bytes(32);
    raw.send(FromClient::Hello(pb::Hello {
        protocol: 2,
        protocol_min: 2,
        build: p7::BUILD.into(),
        session_id: bastion_protocol::ids::new_id(),
        client_nonce: nonce.clone(),
        ..Default::default()
    }))
    .await;
    let challenge = match raw.message().await {
        Some(FromHost::KeyChallenge(challenge)) => challenge,
        other => panic!("not a key_challenge: {other:?}"),
    };
    let signed = p7::input::device_proof(
        &challenge.host_id,
        &challenge.host_key,
        &phone.device_id,
        &nonce,
        &challenge.host_nonce,
    );
    raw.send(FromClient::KeyProof(pb::KeyProof {
        device_id: phone.device_id.clone(),
        signature: phone.key.sign(&signed),
        resume: Vec::new(),
    }))
    .await;
    assert!(matches!(raw.message().await, Some(FromHost::Welcome(_))));
    let id = bastion_protocol::ids::new_id();
    raw.send(FromClient::Command(pb::Command {
        command_id: id.clone(),
        body: Some(Body::BeginPairing(pb::BeginPairing {})),
    }))
    .await;
    loop {
        match raw.message().await {
            Some(FromHost::CommandResult(result)) if result.command_id == id => {
                assert_eq!(
                    error_of(result),
                    (ErrorCode::FailedPrecondition, "Add a phone from a Mac.".to_string())
                );
                break;
            }
            Some(_) => {}
            None => panic!("the connection closed"),
        }
    }
    assert_eq!(host.offer(), None);
}

/// 4.5: a token device on the WebSocket is an approver on the wire.
#[tokio::test(flavor = "multi_thread")]
async fn e716_begin_from_token_device_on_websocket() {
    let host = TestHost::start().await;
    let url = format!("ws://{}{}", host.ws, bastion_net::ws::SOCKET_PATH);
    let mut mac = bastion_net::client::Client::connect_ws(&url, &host.mac)
        .await
        .expect("the token device connects on the WebSocket");
    let offer = offer_of(mac.command(Body::BeginPairing(pb::BeginPairing {})).await.expect("a result"));
    assert_eq!(
        host.offer().map(|o| (o.offer_id, o.created_by)),
        Some((offer.offer_id.clone(), host.mac.device_id.clone()))
    );
    let phone = Phone::new(PHONE_NAME);
    let (_, _, wait) = ask(&host, &phone, &offer.code);
    let result = mac
        .command(answer(&offer.offer_id, &phone.device_id, PairDecision::Deny as i32))
        .await
        .expect("a result");
    assert!(is_done(&result), "{result:?}");
    let end = tokio::time::timeout(PATIENCE, wait).await.expect("in time").expect("an end");
    assert_eq!(end, WaitEnd::Outcome(PairOutcome::Denied));
}

/// 4.2 step 4, 4.5: the log lines of an offer and of "Allow", and never the
/// code (plain or grouped), the pair key or the link.
#[tokio::test(flavor = "multi_thread")]
async fn e716_no_secret_in_log() {
    p7::capture_log();
    let host = TestHost::start().await;
    let offer = offer_of(run(&host, &local_tool(), Body::BeginPairing(pb::BeginPairing {})).await);
    let phone = Phone::new(PHONE_NAME);
    let (_, _, _wait) = ask(&host, &phone, &offer.code);
    let result = run(
        &host,
        &local_tool(),
        answer(&offer.offer_id, &phone.device_id, PairDecision::Allow as i32),
    )
    .await;
    assert!(is_done(&result), "{result:?}");
    let log = p7::log_lines();
    assert!(
        log.lines()
            .any(|l| l.contains("pairing offer made") && l.contains(&offer.offer_id) && l.contains(CLI_DEVICE_ID)),
        "the line of the offer, with its ID and created_by:\n{log}"
    );
    assert!(
        log.lines()
            .any(|l| l.contains("pairing allowed") && l.contains(&phone.device_id) && l.contains(PHONE_NAME) && l.contains(CLI_DEVICE_ID)),
        "the line of Allow, with the name, the device ID and the approver:\n{log}"
    );
    let key = p7::pair_key(&offer.code);
    for secret in [
        offer.code.clone(),
        p7::grouped(&offer.code),
        hex::encode(&key),
        hex::encode(&key).to_uppercase(),
        format!("{key:?}"),
        offer.link.clone(),
    ] {
        assert!(!log.contains(&secret), "a secret in the log: {secret}");
    }
}
