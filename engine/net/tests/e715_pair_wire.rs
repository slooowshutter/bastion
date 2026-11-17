//! Acceptance tests of card E715: pairing on the wire, host side
//! (CONTRACTS-7.md 4.3, 4.4), and `machine_name` of `TailscaleIdentity`.
//! The phone is a raw WebSocket client; the proofs are built by hand and the
//! signatures checked with `ring`. The host key is the one of the vectors.

#[path = "support/p7.rs"]
mod p7;

use std::net::SocketAddr;
use std::os::unix::fs::PermissionsExt;

use p7::{Events, MACHINE, PHONE_NAME, Phone, Raw, TestHost, goodbye_of, ip_bytes, pending_of, reject_of, result_of, vectors};
use pitwall_core::limits::{DEVICE_NAME_MAX, PING_TIMEOUT};
use pitwall_net::ws::{PeerIdentity, TailscaleIdentity};
use pitwall_protocol::pb::client_message::Body as FromClient;
use pitwall_protocol::pb::command::Body as Command;
use pitwall_protocol::pb::host_message::Body as FromHost;
use pitwall_protocol::pb::{self, DeviceKind, ErrorCode, PairDecision, PairOutcome, RejectCode};

/// Sends the request of `phone` on the WebSocket and wants a `pair_pending`
/// that passes every check of a phone (4.6).
async fn ask(host: &TestHost, phone: &Phone, code: &str) -> (Raw, pb::PairPending) {
    let mut raw = host.raw_ws().await;
    raw.send(FromClient::PairRequest(phone.request(code))).await;
    let pending = pending_of(raw.message().await);
    assert_eq!(pending.host_id, host.registry.host_id());
    assert_eq!(pending.host_key, vectors().host.public);
    assert_eq!(pending.host_nonce.len(), 32);
    assert_eq!(pending.protocol, 2);
    assert!(phone.pending_holds(code, &pending), "the pending proof holds");
    (raw, pending)
}

/// The Mac answers the asker.
async fn answer(host: &TestHost, offer_id: &str, device_id: &str, decision: PairDecision) -> pb::CommandResult {
    let mut mac = host.mac().await;
    mac.command(Command::AnswerPair(pb::AnswerPair {
        offer_id: offer_id.into(),
        device_id: device_id.into(),
        decision: decision as i32,
    }))
    .await
    .expect("a result")
}

fn is_done(result: &pb::CommandResult) -> bool {
    matches!(result.result, Some(pb::command_result::Result::Done(_)))
}

/// Waits until the asker of the offer shows `connected`.
async fn until_connected(events: &mut Events, connected: bool) -> pb::PairAsker {
    loop {
        if let Some(asker) = events.upserted().await.asker
            && asker.connected == connected
        {
            return asker;
        }
    }
}

/// 4.3 and 4.5: request, `pair_pending`, the asker on the Mac with its
/// machine, "Allow", a signed `ALLOWED`, the close, a stored device.
#[tokio::test(flavor = "multi_thread")]
async fn e715_pair_allow() {
    let host = TestHost::start().await;
    let offer = host.begin();
    let mut events = host.events();
    let phone = Phone::of_vectors(&vectors());
    let before = p7::now_ms();
    let (mut raw, pending) = ask(&host, &phone, &offer.code).await;
    assert_eq!(pending.host_name, p7::HOST_NAME);
    assert_eq!(pending.addresses, vec![ip_bytes(host.ws.ip())]);
    assert_eq!(pending.expires_ms, offer.expires_ms);
    assert!(pending.host_time_ms >= before && pending.host_time_ms <= p7::now_ms());
    let asker = until_connected(&mut events, true).await;
    assert_eq!(asker.device_id, phone.device_id);
    assert_eq!(asker.name, PHONE_NAME);
    assert_eq!(asker.kind, DeviceKind::Phone as i32);
    assert_eq!(asker.machine, MACHINE, "the machine name of the peer");
    assert!(is_done(
        &answer(&host, &offer.offer_id, &phone.device_id, PairDecision::Allow).await
    ));
    let result = result_of(raw.message().await);
    assert_eq!(result.outcome, PairOutcome::Allowed as i32);
    assert!(phone.result_holds(&pending, &result), "the result is signed with the host key");
    raw.closed_silently().await;
    let stored = host.devices.key_of(&phone.device_id).expect("stored");
    assert_eq!(stored.public_key, phone.key.public);
    assert_eq!(events.ended().await.outcome, PairOutcome::Allowed as i32);
}

/// 4.5: "Deny" gives a signed `DENIED`, and nothing is stored.
#[tokio::test(flavor = "multi_thread")]
async fn e715_pair_deny() {
    let host = TestHost::start().await;
    let offer = host.begin();
    let mut events = host.events();
    let phone = Phone::new(PHONE_NAME);
    let (mut raw, pending) = ask(&host, &phone, &offer.code).await;
    until_connected(&mut events, true).await;
    assert!(is_done(&answer(&host, &offer.offer_id, &phone.device_id, PairDecision::Deny).await));
    let result = result_of(raw.message().await);
    assert_eq!(result.outcome, PairOutcome::Denied as i32);
    assert!(phone.result_holds(&pending, &result));
    raw.closed_silently().await;
    assert_eq!(host.devices.key_of(&phone.device_id), None);
}

/// 4.3 step 5: the identical request on a second socket gets the identical
/// `pair_pending` and takes the place of the first socket, which closes with
/// no message; the result goes to the second.
#[tokio::test(flavor = "multi_thread")]
async fn e715_redial_same_pending() {
    let host = TestHost::start().await;
    let offer = host.begin();
    let phone = Phone::new(PHONE_NAME);
    let (mut first, pending) = ask(&host, &phone, &offer.code).await;
    let (mut second, again) = ask(&host, &phone, &offer.code).await;
    assert_eq!(
        pb::PairPending { host_time_ms: 0, ..again },
        pb::PairPending {
            host_time_ms: 0,
            ..pending.clone()
        }
    );
    first.closed_silently().await;
    assert!(
        host.offer().and_then(|o| o.asker).is_some_and(|a| a.connected),
        "the asker is still connected"
    );
    assert!(is_done(
        &answer(&host, &offer.offer_id, &phone.device_id, PairDecision::Allow).await
    ));
    let result = result_of(second.message().await);
    assert_eq!(result.outcome, PairOutcome::Allowed as i32);
    assert!(phone.result_holds(&pending, &result));
}

/// 4.3 step 4: after the end, a redial gets the same `pair_pending` and the
/// signed outcome, also when the device is stored already.
#[tokio::test(flavor = "multi_thread")]
async fn e715_redial_after_allow_gets_result() {
    let host = TestHost::start().await;
    let offer = host.begin();
    let phone = Phone::new(PHONE_NAME);
    let (mut raw, pending) = ask(&host, &phone, &offer.code).await;
    assert!(is_done(
        &answer(&host, &offer.offer_id, &phone.device_id, PairDecision::Allow).await
    ));
    // The phone missed it.
    let _ = raw.message().await;
    raw.close().await;
    let mut redial = host.raw_ws().await;
    redial.send(FromClient::PairRequest(phone.request(&offer.code))).await;
    let again = pending_of(redial.message().await);
    assert_eq!(
        pb::PairPending { host_time_ms: 0, ..again },
        pb::PairPending {
            host_time_ms: 0,
            ..pending.clone()
        }
    );
    let result = result_of(redial.message().await);
    assert_eq!(result.outcome, PairOutcome::Allowed as i32);
    assert!(phone.result_holds(&pending, &result));
    redial.closed_silently().await;
}

/// 4.3 steps 7 and 8: no offer and a wrong code give the same frame.
#[tokio::test(flavor = "multi_thread")]
async fn e715_no_offer_and_wrong_proof_alike() {
    let host = TestHost::start().await;
    let phone = Phone::new(PHONE_NAME);
    let mut raw = host.raw_ws().await;
    raw.send(FromClient::PairRequest(phone.request("K7QDM2XR9FTP"))).await;
    let no_offer = reject_of(raw.message().await);
    raw.closed_silently().await;
    assert_eq!(no_offer.code, RejectCode::PairRefused as i32);
    assert_eq!(no_offer.message, "Pairing refused.");
    let offer = host.begin();
    let wrong_code = if offer.code == "K7QDM2XR9FTP" {
        "000000000000"
    } else {
        "K7QDM2XR9FTP"
    };
    let mut raw = host.raw_ws().await;
    raw.send(FromClient::PairRequest(phone.request(wrong_code))).await;
    let wrong = reject_of(raw.message().await);
    raw.closed_silently().await;
    assert_eq!(wrong, no_offer, "one answer for both");
    assert!(host.offer().is_some_and(|o| o.asker.is_none()));
}

/// 3.1, 4.3 step 9: the addresses of the book, in order, under the proof;
/// the host name cut to `DEVICE_NAME_MAX` characters.
#[tokio::test(flavor = "multi_thread")]
async fn e715_pending_proof_and_addresses() {
    let host = TestHost::start().await;
    host.book().set_addresses(vec![
        host.ws,
        "100.64.0.1:7433".parse().expect("v4"),
        "[fd7a:115c:a1e0::1]:7433".parse().expect("v6"),
    ]);
    let offer = host.begin();
    let phone = Phone::new(PHONE_NAME);
    let (_raw, pending) = ask(&host, &phone, &offer.code).await;
    assert_eq!(
        pending.addresses,
        vec![
            vec![127, 0, 0, 1],
            vec![100, 64, 0, 1],
            ip_bytes("fd7a:115c:a1e0::1".parse().expect("v6"))
        ]
    );
    let long = TestHost::start_named(&"\u{1F600}".repeat(45)).await;
    let offer = long.begin();
    let (_raw, pending) = ask(&long, &phone, &offer.code).await;
    assert_eq!(pending.host_name, "\u{1F600}".repeat(40));
}

/// 4.3 step 2: no pairing on the local socket.
#[tokio::test(flavor = "multi_thread")]
async fn e715_pair_refused_on_local() {
    let host = TestHost::start().await;
    let offer = host.begin();
    let phone = Phone::new(PHONE_NAME);
    let mut raw = host.raw_local().await;
    raw.send(FromClient::PairRequest(phone.request(&offer.code))).await;
    let reject = reject_of(raw.message().await);
    assert_eq!(reject.code, RejectCode::PairRefused as i32);
    assert_eq!(reject.message, "Pair on the tailnet.");
    raw.closed_silently().await;
    assert!(host.offer().is_some_and(|o| o.asker.is_none()), "the offer is untouched");
}

/// 4.3 step 3: each field that breaks a rule has its own message, and is not
/// a try; each limit at its limit.
#[tokio::test(flavor = "multi_thread")]
async fn e715_field_error_is_refused() {
    let host = TestHost::start().await;
    let offer = host.begin();
    let phone = Phone::new(PHONE_NAME);
    let good = phone.request(&offer.code);
    let mut not_on_curve = vec![4u8];
    not_on_curve.extend([0u8; 64]);
    let cases: Vec<(pb::PairRequest, &str)> = vec![
        (
            pb::PairRequest {
                device_id: "ABC".into(),
                ..good.clone()
            },
            "The device ID is not a lower-case UUID v4.",
        ),
        (
            pb::PairRequest {
                device_id: phone.device_id.to_uppercase(),
                name: String::new(),
                ..good.clone()
            },
            "The device ID is not a lower-case UUID v4.",
        ),
        (
            pb::PairRequest {
                name: String::new(),
                ..good.clone()
            },
            "The name is empty.",
        ),
        (
            pb::PairRequest {
                name: "a".repeat(41),
                ..good.clone()
            },
            "The name is longer than 40 characters.",
        ),
        (
            pb::PairRequest {
                name: "Marc\u{200B}Phone".into(),
                ..good.clone()
            },
            "The name can't hold U+200B.",
        ),
        (
            pb::PairRequest {
                name: "Line\nbreak".into(),
                ..good.clone()
            },
            "The name can't hold U+000A.",
        ),
        (
            pb::PairRequest {
                name: "a\u{2028}b".into(),
                ..good.clone()
            },
            "The name can't hold U+2028.",
        ),
        (
            pb::PairRequest {
                name: "a\u{2029}b".into(),
                ..good.clone()
            },
            "The name can't hold U+2029.",
        ),
        (
            pb::PairRequest {
                name: "tag\u{E0001}".into(),
                ..good.clone()
            },
            "The name can't hold U+E0001.",
        ),
        (
            pb::PairRequest {
                kind: DeviceKind::Unspecified as i32,
                ..good.clone()
            },
            "The kind is not known.",
        ),
        (pb::PairRequest { kind: 3, ..good.clone() }, "The kind is not known."),
        (
            pb::PairRequest {
                public_key: phone.key.public[..64].to_vec(),
                ..good.clone()
            },
            "The public key is not a P-256 key.",
        ),
        (
            pb::PairRequest {
                public_key: not_on_curve,
                ..good.clone()
            },
            "The public key is not a P-256 key.",
        ),
        (
            pb::PairRequest {
                client_nonce: p7::random_bytes(31),
                ..good.clone()
            },
            "The nonce is not 32 bytes.",
        ),
        (
            pb::PairRequest {
                proof: p7::random_bytes(31),
                ..good.clone()
            },
            "The proof is not 32 bytes.",
        ),
        (
            pb::PairRequest {
                proof: p7::random_bytes(33),
                ..good.clone()
            },
            "The proof is not 32 bytes.",
        ),
    ];
    for (request, message) in cases {
        let mut raw = host.raw_ws().await;
        raw.send(FromClient::PairRequest(request)).await;
        let reject = reject_of(raw.message().await);
        assert_eq!((reject.code, reject.message.as_str()), (RejectCode::PairRefused as i32, message));
        raw.closed_silently().await;
    }
    // Sixteen refusals, none a try: the offer lives, and a name of 40
    // characters of 4 bytes each passes.
    let mut longest = Phone::new(&"\u{1F600}".repeat(40));
    longest.kind = DeviceKind::Mac as i32;
    let (_raw, _) = ask(&host, &longest, &offer.code).await;
    assert_eq!(
        host.offer().and_then(|o| o.asker).map(|a| (a.name, a.kind)),
        Some(("\u{1F600}".repeat(40), DeviceKind::Mac as i32))
    );
}

/// 4.3 step 6: a device ID that `devices.json` holds is refused.
#[tokio::test(flavor = "multi_thread")]
async fn e715_paired_already() {
    let host = TestHost::start().await;
    let offer = host.begin();
    let mut phone = Phone::new(PHONE_NAME);
    phone.device_id = host.mac.device_id.clone();
    let mut raw = host.raw_ws().await;
    raw.send(FromClient::PairRequest(phone.request(&offer.code))).await;
    let reject = reject_of(raw.message().await);
    assert_eq!(
        (reject.code, reject.message.as_str()),
        (RejectCode::PairRefused as i32, "This device ID is paired already.")
    );
    raw.closed_silently().await;
}

/// 4.4: every outcome that reaches the asker is signed, over its own number.
#[tokio::test(flavor = "multi_thread")]
async fn e715_result_is_signed() {
    let host = TestHost::start().await;
    let offer = host.begin();
    let phone = Phone::new(PHONE_NAME);
    let (mut raw, pending) = ask(&host, &phone, &offer.code).await;
    host.book().expire(offer.expires_ms, &host.registry);
    let result = result_of(raw.message().await);
    assert_eq!(result.outcome, PairOutcome::Expired as i32);
    assert!(phone.result_holds(&pending, &result));
    let forged = pb::PairResult {
        outcome: PairOutcome::Allowed as i32,
        ..result.clone()
    };
    assert!(!phone.result_holds(&pending, &forged), "the signature covers the outcome");
    raw.closed_silently().await;
    // A new offer replaces one with an asker: the asker gets CANCELED.
    let offer = host.begin();
    let other = Phone::new("Other");
    let (mut raw, pending) = ask(&host, &other, &offer.code).await;
    host.begin();
    let result = result_of(raw.message().await);
    assert_eq!(result.outcome, PairOutcome::Canceled as i32, "the phone has no row for REPLACED");
    assert!(other.result_holds(&pending, &result));
}

/// 4.4: `pair_cancel` with the cancel proof ends the offer as `CANCELED`.
#[tokio::test(flavor = "multi_thread")]
async fn e715_cancel_on_the_wire() {
    let host = TestHost::start().await;
    let offer = host.begin();
    let mut events = host.events();
    let phone = Phone::new(PHONE_NAME);
    let (mut raw, pending) = ask(&host, &phone, &offer.code).await;
    raw.send(FromClient::PairCancel(pb::PairCancel {
        proof: phone.cancel_proof(&offer.code, &pending),
    }))
    .await;
    let result = result_of(raw.message().await);
    assert_eq!(result.outcome, PairOutcome::Canceled as i32);
    assert!(phone.result_holds(&pending, &result));
    raw.closed_silently().await;
    assert_eq!(events.ended().await.outcome, PairOutcome::Canceled as i32);
}

/// 4.4: a cancel whose proof does not verify, or any other frame, is a bad
/// frame; the offer and its asker stay, not connected.
#[tokio::test(flavor = "multi_thread")]
async fn e715_bad_frame_while_waiting() {
    let host = TestHost::start().await;
    let offer = host.begin();
    let phone = Phone::new(PHONE_NAME);
    let others = [
        FromClient::PairCancel(pb::PairCancel {
            proof: p7::random_bytes(32),
        }),
        FromClient::Subscribe(pb::Subscribe {
            handle: 1,
            stream: "host".into(),
            position: None,
        }),
        FromClient::PairRequest(phone.request(&offer.code)),
    ];
    for other in others {
        let mut events = host.events();
        let (mut raw, _) = ask(&host, &phone, &offer.code).await;
        raw.send(FromClient::Ping(pb::Ping { nonce: 5 })).await;
        match raw.message().await {
            Some(FromHost::Pong(pong)) => assert_eq!(pong.nonce, 5),
            other => panic!("not a pong: {other:?}"),
        }
        raw.send(other).await;
        assert_eq!(goodbye_of(raw.message().await).code, ErrorCode::BadFrame as i32);
        raw.closed_silently().await;
        let asker = until_connected(&mut events, false).await;
        assert_eq!(asker.device_id, phone.device_id);
        assert_eq!(
            host.offer().and_then(|o| o.asker).map(|a| a.connected),
            Some(false),
            "the snapshot shows the asker not connected"
        );
        assert!(host.offer().is_some_and(|o| o.offer_id == offer.offer_id));
    }
}

/// 4.4: the end of the asker's socket publishes `connected` false; "Allow"
/// is then refused; a redial makes it true again.
#[tokio::test(flavor = "multi_thread")]
async fn e715_disconnect_publishes() {
    let host = TestHost::start().await;
    let offer = host.begin();
    let mut events = host.events();
    let phone = Phone::new(PHONE_NAME);
    let (mut raw, _) = ask(&host, &phone, &offer.code).await;
    until_connected(&mut events, true).await;
    raw.close().await;
    until_connected(&mut events, false).await;
    let refused = answer(&host, &offer.offer_id, &phone.device_id, PairDecision::Allow).await;
    match refused.result {
        Some(pb::command_result::Result::Error(error)) => assert_eq!(error.code, ErrorCode::FailedPrecondition as i32),
        other => panic!("not refused: {other:?}"),
    }
    let (_raw, _) = ask(&host, &phone, &offer.code).await;
    until_connected(&mut events, true).await;
}

/// 4.3 step 7: a second device with a good proof ends the offer; the asker
/// gets a signed `CANCELED`, the second device `PAIR_REFUSED`.
#[tokio::test(flavor = "multi_thread")]
async fn e715_contested_cancels_asker() {
    let host = TestHost::start().await;
    let offer = host.begin();
    let mut events = host.events();
    let phone = Phone::new(PHONE_NAME);
    let (mut raw, pending) = ask(&host, &phone, &offer.code).await;
    let second = Phone::new("Second");
    let mut late = host.raw_ws().await;
    late.send(FromClient::PairRequest(second.request(&offer.code))).await;
    let reject = reject_of(late.message().await);
    assert_eq!(
        (reject.code, reject.message.as_str()),
        (RejectCode::PairRefused as i32, "Pairing refused.")
    );
    let result = result_of(raw.message().await);
    assert_eq!(result.outcome, PairOutcome::Canceled as i32);
    assert!(phone.result_holds(&pending, &result));
    raw.closed_silently().await;
    assert_eq!(events.ended().await.outcome, PairOutcome::Contested as i32);
}

/// 4.4: the engine stops: the socket of the asker closes, and the asker is
/// no longer connected.
#[tokio::test(flavor = "multi_thread")]
async fn e715_engine_stops() {
    let host = TestHost::start().await;
    let offer = host.begin();
    let mut events = host.events();
    let phone = Phone::new(PHONE_NAME);
    let (mut raw, _) = ask(&host, &phone, &offer.code).await;
    until_connected(&mut events, true).await;
    host.stop();
    loop {
        match raw.message().await {
            None => break,
            Some(FromHost::Goodbye(_)) => {}
            Some(other) => panic!("not an end: {other:?}"),
        }
    }
    until_connected(&mut events, false).await;
    assert_eq!(
        host.offer().and_then(|o| o.asker).map(|a| a.connected),
        Some(false),
        "the snapshot shows the asker not connected"
    );
}

/// E715: `machine_name` answers from the cache of `is_owner`, with no second
/// run of `tailscale`.
#[tokio::test(flavor = "multi_thread")]
async fn e715_machine_name_cached() {
    let dir = tempfile::tempdir().expect("temp dir");
    let count = dir.path().join("runs");
    let script = dir.path().join("tailscale");
    std::fs::write(
        &script,
        format!(
            "#!/bin/sh\necho run >> '{}'\ncase \"$3\" in\n  100.64.0.9*) echo '{{\"UserProfile\":{{\"ID\":42}},\"Node\":{{\"Name\":\"marcs-iphone.tail1234.ts.net.\",\"Tags\":[]}}}}' ;;\n  *) echo '{{\"UserProfile\":{{\"ID\":7}},\"Node\":{{\"Name\":\"other.tail1234.ts.net.\"}}}}' ;;\nesac\n",
            count.display()
        ),
    )
    .expect("the script");
    std::fs::set_permissions(&script, std::fs::Permissions::from_mode(0o755)).expect("mode");
    let identity = TailscaleIdentity::with_program(script.display().to_string(), 42);
    let runs = || std::fs::read_to_string(&count).map(|t| t.lines().count()).unwrap_or(0);
    let phone: SocketAddr = "100.64.0.9:51000".parse().expect("an address");
    assert!(identity.is_owner(phone).await);
    assert_eq!(runs(), 1);
    assert_eq!(identity.machine_name(phone).await, "marcs-iphone");
    assert!(identity.is_owner(phone).await);
    assert_eq!(runs(), 1, "one run of tailscale for both answers");
    let stranger: SocketAddr = "100.64.0.10:51000".parse().expect("an address");
    assert_eq!(identity.machine_name(stranger).await, "", "not known: no run");
    assert_eq!(runs(), 1);
    assert!(!identity.is_owner(stranger).await);
    assert_eq!(runs(), 2);
}

/// The message of the name rule for one answer of `names.json`.
fn name_message(answer: &str) -> String {
    match answer {
        "ok" => "Pairing refused.".to_string(),
        "empty" => "The name is empty.".to_string(),
        "too long" => format!("The name is longer than {} characters.", DEVICE_NAME_MAX),
        forbidden => match forbidden.strip_prefix("forbidden ") {
            Some(scalar) => format!("The name can't hold {scalar}."),
            None => panic!("not an answer of names.json: {answer}"),
        },
    }
}

/// Section 1 "Name rule", 4.3 step 3: every name of `names.json` gets its
/// answer. A name that passes goes on to the book, which refuses it with no
/// offer ("Pairing refused."): so it passed step 3.
#[tokio::test(flavor = "multi_thread")]
async fn e715_name_rule_fixture() {
    let host = TestHost::start().await;
    for (name, answer) in p7::names() {
        let phone = Phone::new(&name);
        let mut raw = host.raw_ws().await;
        raw.send(FromClient::PairRequest(phone.request("K7QDM2XR9FTP"))).await;
        let reject = reject_of(raw.message().await);
        assert_eq!(
            (reject.code, reject.message.as_str()),
            (RejectCode::PairRefused as i32, name_message(&answer).as_str()),
            "the name {name:?}"
        );
        raw.closed_silently().await;
    }
}

/// Section 1 "Name rule": empty, then the first forbidden scalar, then too
/// long; U+200D is allowed.
#[tokio::test(flavor = "multi_thread")]
async fn e715_name_rule_order() {
    let host = TestHost::start().await;
    let cases = [
        (format!("{}\u{200B}", "a".repeat(41)), "The name can't hold U+200B."),
        (format!("{}\u{200D}", "a".repeat(41)), "The name is longer than 40 characters."),
        ("a\u{200E}b\u{200B}".to_string(), "The name can't hold U+200E."),
        (format!("{}\u{200D}", "a".repeat(39)), "Pairing refused."),
    ];
    for (name, message) in cases {
        let mut raw = host.raw_ws().await;
        raw.send(FromClient::PairRequest(Phone::new(&name).request("K7QDM2XR9FTP"))).await;
        let reject = reject_of(raw.message().await);
        assert_eq!(
            (reject.code, reject.message.as_str()),
            (RejectCode::PairRefused as i32, message),
            "{name:?}"
        );
        raw.closed_silently().await;
    }
}

/// Section 13: the request proof covers the name, the kind and the key. A
/// request with one of them changed after the proof was made is refused,
/// and no asker is kept.
#[tokio::test(flavor = "multi_thread")]
async fn e715_request_proof_binds_fields() {
    let host = TestHost::start().await;
    let offer = host.begin();
    let phone = Phone::new(PHONE_NAME);
    let good = phone.request(&offer.code);
    let changed = [
        pb::PairRequest {
            name: "Someone else".into(),
            ..good.clone()
        },
        pb::PairRequest {
            kind: DeviceKind::Mac as i32,
            ..good.clone()
        },
        pb::PairRequest {
            public_key: p7::DeviceKey::generate().public,
            ..good.clone()
        },
    ];
    for request in changed {
        let mut raw = host.raw_ws().await;
        raw.send(FromClient::PairRequest(request.clone())).await;
        let reject = reject_of(raw.message().await);
        assert_eq!(
            (reject.code, reject.message.as_str()),
            (RejectCode::PairRefused as i32, "Pairing refused."),
            "{request:?}"
        );
        raw.closed_silently().await;
        assert!(host.offer().is_some_and(|o| o.asker.is_none()), "no asker");
    }
    // The request as it was made still holds.
    let (_raw, _) = ask(&host, &phone, &offer.code).await;
}

/// 4.3 step 3: a field error is not a try. Sixteen of them, each from its
/// own address (so the cap of each address does not hide a count), leave the
/// offer alive.
#[tokio::test(flavor = "multi_thread")]
async fn e715_field_errors_are_no_try() {
    let host = TestHost::start().await;
    let offer = host.begin();
    let mut events = host.events();
    let phone = Phone::new(PHONE_NAME);
    let good = phone.request(&offer.code);
    for i in 0..16u8 {
        let mut raw = host.raw_from(Some(format!("100.64.1.{i}").parse().expect("an IP")));
        raw.send(FromClient::PairRequest(pb::PairRequest {
            client_nonce: p7::random_bytes(31),
            ..good.clone()
        }))
        .await;
        let reject = reject_of(raw.message().await);
        assert_eq!(reject.message, "The nonce is not 32 bytes.");
        raw.closed_silently().await;
    }
    assert!(
        events
            .drain()
            .iter()
            .all(|e| !matches!(e, pb::host_event::Event::PairOfferEnded(_))),
        "the offer did not end"
    );
    assert!(host.offer().is_some_and(|o| o.offer_id == offer.offer_id));
}

/// 4.3 step 8 on the wire: the tries count for the address of the peer that
/// the connection gives (`PeerInfo.address`), at most two for each.
#[tokio::test(flavor = "multi_thread")]
async fn e715_tries_counted_per_address_on_the_wire() {
    let host = TestHost::start().await;
    let offer = host.begin();
    let mut events = host.events();
    let wrong = if offer.code == "K7QDM2XR9FTP" {
        "000000000000"
    } else {
        "K7QDM2XR9FTP"
    };
    let try_from = async |address: &str| {
        let phone = Phone::new(PHONE_NAME);
        let mut raw = host.raw_from(Some(address.parse().expect("an IP")));
        raw.send(FromClient::PairRequest(phone.request(wrong))).await;
        let reject = reject_of(raw.message().await);
        assert_eq!(reject.message, "Pairing refused.");
        raw.closed_silently().await;
    };
    // A: three tries, two count. B: two count. Four counted: the offer lives.
    for address in ["100.64.0.7", "100.64.0.7", "100.64.0.7", "100.64.0.8", "100.64.0.8"] {
        try_from(address).await;
    }
    assert!(
        events
            .drain()
            .iter()
            .all(|e| !matches!(e, pb::host_event::Event::PairOfferEnded(_))),
        "four counted tries keep the offer"
    );
    // C: the fifth counted try ends it.
    try_from("100.64.0.9").await;
    assert_eq!(
        events.ended().await,
        pb::PairOfferEnded {
            offer_id: offer.offer_id,
            outcome: PairOutcome::TriesUsed as i32,
        }
    );
}

/// 4.3 step 8: a connection with no peer address cannot ask: "Pairing
/// refused.", no try, no asker.
#[tokio::test(flavor = "multi_thread")]
async fn e715_no_address_is_refused() {
    let host = TestHost::start().await;
    let offer = host.begin();
    let mut events = host.events();
    let phone = Phone::new(PHONE_NAME);
    for code in [
        offer.code.as_str(),
        "000000000000",
        "000000000001",
        "000000000002",
        "000000000003",
        "000000000004",
    ] {
        let mut raw = host.raw_from(None);
        raw.send(FromClient::PairRequest(phone.request(code))).await;
        let reject = reject_of(raw.message().await);
        assert_eq!(
            (reject.code, reject.message.as_str()),
            (RejectCode::PairRefused as i32, "Pairing refused.")
        );
        raw.closed_silently().await;
    }
    assert!(events.drain().is_empty(), "no asker, no end");
    assert!(host.offer().is_some_and(|o| o.asker.is_none()));
}

/// 4.4: no frame for `PING_TIMEOUT`: the host closes with no message; the
/// offer and its asker stay, not connected. Real time: the timer of the
/// connection is not the clock of the book.
#[tokio::test(flavor = "multi_thread")]
async fn e715_ping_timeout_closes() {
    let host = TestHost::start().await;
    let offer = host.begin();
    let mut events = host.events();
    let phone = Phone::new(PHONE_NAME);
    let (mut raw, _) = ask(&host, &phone, &offer.code).await;
    let start = std::time::Instant::now();
    let next = raw.message_within(PING_TIMEOUT + p7::PATIENCE).await;
    assert!(next.is_none(), "a close with no message, not {next:?}");
    assert!(
        start.elapsed() + std::time::Duration::from_secs(1) >= PING_TIMEOUT,
        "not before PING_TIMEOUT"
    );
    until_connected(&mut events, false).await;
    assert!(host.offer().is_some_and(|o| o.offer_id == offer.offer_id), "the offer stays");
}

/// 4.5: "pairing canceled by the device" for a cancel, and no code or pair
/// key in the log.
#[tokio::test(flavor = "multi_thread")]
async fn e715_cancel_log_line() {
    p7::capture_log();
    let host = TestHost::start().await;
    let offer = host.begin();
    let phone = Phone::new(PHONE_NAME);
    let (mut raw, pending) = ask(&host, &phone, &offer.code).await;
    raw.send(FromClient::PairCancel(pb::PairCancel {
        proof: phone.cancel_proof(&offer.code, &pending),
    }))
    .await;
    assert_eq!(result_of(raw.message().await).outcome, PairOutcome::Canceled as i32);
    raw.closed_silently().await;
    let log = p7::log_lines();
    assert!(
        log.lines()
            .any(|l| l.contains("pairing canceled by the device") && l.contains(&phone.device_id)),
        "the line of the cancel:\n{log}"
    );
    let key = hex::encode(p7::pair_key(&offer.code));
    for secret in [offer.code.clone(), p7::grouped(&offer.code), key.clone(), key.to_uppercase()] {
        assert!(!log.contains(&secret), "a secret in the log: {secret}");
    }
}
