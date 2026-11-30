//! Acceptance tests of card E705: the keyed handshake on the wire, host side
//! (CONTRACTS-7.md 3.2), with the bytes of 3.3 built by hand and the
//! signatures checked with `ring`. The host key is the one of the vectors.

#[path = "support/p7.rs"]
mod p7;

use bastion_core::limits::{HANDSHAKE_TIMEOUT, MAX_HELLO_BYTES};
use bastion_net::devices::CLI_DEVICE_ID;
use bastion_protocol::ids::new_id;
use bastion_protocol::message::encode_client;
use bastion_protocol::pb::client_message::Body as FromClient;
use bastion_protocol::pb::command::Body as Command;
use bastion_protocol::pb::host_message::Body as FromHost;
use bastion_protocol::pb::{self, ErrorCode, RejectCode};
use p7::{BUILD, DeviceKey, Phone, Raw, T0, TestHost, goodbye_of, input, ip_bytes, random_bytes, reject_of, vectors, verifies};

fn keyed_hello(client_nonce: &[u8]) -> pb::Hello {
    pb::Hello {
        protocol: 2,
        protocol_min: 2,
        build: BUILD.into(),
        session_id: new_id(),
        client_nonce: client_nonce.to_vec(),
        ..Default::default()
    }
}

fn challenge_of(message: Option<FromHost>) -> pb::KeyChallenge {
    match message {
        Some(FromHost::KeyChallenge(challenge)) => challenge,
        other => panic!("not a key_challenge: {other:?}"),
    }
}

/// A keyed device of the host: a phone that the owner allowed. Its entry is
/// written by hand, in the form of 12.1.
fn paired(host: &TestHost) -> Phone {
    paired_with(host, false)
}

fn paired_with(host: &TestHost, revoked: bool) -> Phone {
    let phone = Phone::new(p7::PHONE_NAME);
    let file = host.paths.devices_file();
    let mut json: serde_json::Value = serde_json::from_slice(&std::fs::read(&file).expect("devices.json")).expect("JSON");
    json["devices"].as_array_mut().expect("devices").push(serde_json::json!({
        "device_id": phone.device_id,
        "name": phone.name,
        "token_sha256": "",
        "revoked": revoked,
        "kind": "phone",
        "public_key": hex::encode(&phone.key.public),
        "paired_ms": T0,
        "approved_by": CLI_DEVICE_ID,
    }));
    std::fs::write(&file, serde_json::to_vec_pretty(&json).expect("encodes")).expect("write");
    phone
}

/// Sends a keyed `hello` on the WebSocket and gives the challenge, after
/// checking it as a phone does (3.2 device rule 2).
async fn hello(host: &TestHost, client_nonce: &[u8]) -> (Raw, pb::KeyChallenge) {
    let mut raw = host.raw_ws().await;
    raw.send(FromClient::Hello(keyed_hello(client_nonce))).await;
    let challenge = challenge_of(raw.message().await);
    assert_eq!(challenge.host_id, host.registry.host_id());
    assert_eq!(challenge.host_key, vectors().host.public);
    assert_eq!(challenge.host_nonce.len(), 32);
    let signed = input::host_proof(&challenge.host_id, client_nonce, &challenge.host_nonce, &challenge.addresses);
    assert!(
        verifies(&vectors().host.public, &signed, &challenge.signature),
        "the host proof verifies"
    );
    (raw, challenge)
}

fn device_proof(key: &DeviceKey, host_key: &[u8], device_id: &str, client_nonce: &[u8], challenge: &pb::KeyChallenge) -> Vec<u8> {
    key.sign(&input::device_proof(
        &challenge.host_id,
        host_key,
        device_id,
        client_nonce,
        &challenge.host_nonce,
    ))
}

/// Wants a `reject` with `code`, signed over the reject bytes of this
/// handshake, then the end of the connection.
async fn signed_reject(raw: &mut Raw, code: RejectCode, client_nonce: &[u8], challenge: &pb::KeyChallenge) -> pb::Reject {
    let reject = reject_of(raw.message().await);
    assert_eq!(reject.code, code as i32, "{reject:?}");
    let bytes = input::reject(&challenge.host_id, client_nonce, &challenge.host_nonce, code as i32);
    assert!(verifies(&vectors().host.public, &bytes, &reject.signature), "the reject is signed");
    raw.closed_silently().await;
    reject
}

/// 3.2: the whole exchange; `welcome`, then the `resume` of `key_proof`, then
/// the connection serves as any other.
#[tokio::test(flavor = "multi_thread")]
async fn e705_keyed_handshake() {
    let host = TestHost::start().await;
    let phone = paired(&host);
    let nonce = random_bytes(32);
    let (mut raw, challenge) = hello(&host, &nonce).await;
    assert_eq!(
        challenge.addresses,
        vec![ip_bytes(host.ws.ip())],
        "the address of the loopback listener"
    );
    raw.send(FromClient::KeyProof(pb::KeyProof {
        device_id: phone.device_id.clone(),
        signature: device_proof(&phone.key, &challenge.host_key, &phone.device_id, &nonce, &challenge),
        resume: vec![pb::Subscribe {
            handle: 1,
            stream: "host".into(),
            position: None,
        }],
    }))
    .await;
    match raw.message().await {
        Some(FromHost::Welcome(welcome)) => {
            assert_eq!(welcome.protocol, 2);
            assert_eq!(welcome.host_id, host.registry.host_id());
            assert_eq!(welcome.host_name, p7::HOST_NAME);
        }
        other => panic!("not a welcome: {other:?}"),
    }
    match raw.message().await {
        Some(FromHost::ResumeReset(reset)) => assert_eq!(reset.handle, 1, "the resume of key_proof"),
        other => panic!("not the reset of the resume: {other:?}"),
    }
    raw.send(FromClient::Ping(pb::Ping { nonce: 9 })).await;
    loop {
        match raw.message().await {
            Some(FromHost::Pong(pong)) => {
                assert_eq!(pong.nonce, 9);
                break;
            }
            Some(FromHost::KeyChallenge(again)) => panic!("a second key_challenge: {again:?}"),
            Some(_) => {}
            None => panic!("the connection closed"),
        }
    }
    let id = new_id();
    raw.send(FromClient::Command(pb::Command {
        command_id: id.clone(),
        body: Some(Command::ListTerminals(pb::ListTerminals {})),
    }))
    .await;
    loop {
        match raw.message().await {
            Some(FromHost::CommandResult(result)) if result.command_id == id => {
                assert!(
                    matches!(result.result, Some(pb::command_result::Result::Terminals(_))),
                    "{result:?}"
                );
                break;
            }
            Some(_) => {}
            None => panic!("the connection closed"),
        }
    }
}

/// 3.1, 3.2 step 4: the challenge holds the listen addresses, without
/// duplicates, at most `PAIR_ADDRESSES_MAX`, under the signature.
#[tokio::test(flavor = "multi_thread")]
async fn e705_challenge_holds_addresses() {
    let host = TestHost::start().await;
    host.book().set_addresses(vec![
        "100.64.0.1:7433".parse().expect("v4"),
        "[fd7a:115c:a1e0::1]:7433".parse().expect("v6"),
        "100.64.0.1:9999".parse().expect("the same IP"),
    ]);
    let (_, challenge) = hello(&host, &random_bytes(32)).await;
    assert_eq!(
        challenge.addresses,
        vec![vec![100, 64, 0, 1], ip_bytes("fd7a:115c:a1e0::1".parse().expect("v6"))]
    );
    let ten = (1..=10).map(|i| format!("100.64.0.{i}:7433").parse().expect("v4")).collect();
    host.book().set_addresses(ten);
    let (_, challenge) = hello(&host, &random_bytes(32)).await;
    assert_eq!(challenge.addresses.len(), 8);
    assert_eq!(challenge.addresses[7], vec![100, 64, 0, 8], "the first eight");
}

/// 3.2: a recorded `key_proof` does not verify for a new `host_nonce`.
#[tokio::test(flavor = "multi_thread")]
async fn e705_replay_is_refused() {
    let host = TestHost::start().await;
    let phone = paired(&host);
    let nonce = random_bytes(32);
    let (mut first, challenge) = hello(&host, &nonce).await;
    let recorded = pb::KeyProof {
        device_id: phone.device_id.clone(),
        signature: device_proof(&phone.key, &challenge.host_key, &phone.device_id, &nonce, &challenge),
        resume: Vec::new(),
    };
    first.send(FromClient::KeyProof(recorded.clone())).await;
    assert!(matches!(first.message().await, Some(FromHost::Welcome(_))));
    // The same client nonce again gets a new host nonce.
    let (mut second, again) = hello(&host, &nonce).await;
    assert_ne!(again.host_nonce, challenge.host_nonce, "a host nonce is made for one connection");
    second.send(FromClient::KeyProof(recorded)).await;
    signed_reject(&mut second, RejectCode::UnknownDevice, &nonce, &again).await;
}

/// 3.2 step 6: a signature that does not verify is `UNKNOWN_DEVICE`, signed.
#[tokio::test(flavor = "multi_thread")]
async fn e705_bad_signature_is_unknown() {
    let host = TestHost::start().await;
    let phone = paired(&host);
    for signature in [random_bytes(64), random_bytes(63), Vec::new()] {
        let nonce = random_bytes(32);
        let (mut raw, challenge) = hello(&host, &nonce).await;
        raw.send(FromClient::KeyProof(pb::KeyProof {
            device_id: phone.device_id.clone(),
            signature,
            resume: Vec::new(),
        }))
        .await;
        signed_reject(&mut raw, RejectCode::UnknownDevice, &nonce, &challenge).await;
    }
    // Another device's key over the right bytes.
    let nonce = random_bytes(32);
    let (mut raw, challenge) = hello(&host, &nonce).await;
    let stranger = DeviceKey::generate();
    raw.send(FromClient::KeyProof(pb::KeyProof {
        device_id: phone.device_id.clone(),
        signature: device_proof(&stranger, &challenge.host_key, &phone.device_id, &nonce, &challenge),
        resume: Vec::new(),
    }))
    .await;
    signed_reject(&mut raw, RejectCode::UnknownDevice, &nonce, &challenge).await;
}

/// 3.3, D66: a device proof over another host key is `UNKNOWN_DEVICE`.
#[tokio::test(flavor = "multi_thread")]
async fn e705_proof_for_other_host_key_is_unknown() {
    let host = TestHost::start().await;
    let phone = paired(&host);
    let nonce = random_bytes(32);
    let (mut raw, challenge) = hello(&host, &nonce).await;
    let other_host = DeviceKey::generate();
    raw.send(FromClient::KeyProof(pb::KeyProof {
        device_id: phone.device_id.clone(),
        signature: device_proof(&phone.key, &other_host.public, &phone.device_id, &nonce, &challenge),
        resume: Vec::new(),
    }))
    .await;
    signed_reject(&mut raw, RejectCode::UnknownDevice, &nonce, &challenge).await;
}

/// 3.2 step 6: an ID that is not valid, an unknown device and a token device
/// all get the one answer `UNKNOWN_DEVICE`, signed.
#[tokio::test(flavor = "multi_thread")]
async fn e705_bad_device_id_is_unknown() {
    let host = TestHost::start().await;
    let phone = paired(&host);
    let ids = [
        "not-an-id".to_string(),
        phone.device_id.to_uppercase(),
        new_id(),
        host.mac.device_id.clone(),
        String::new(),
    ];
    for device_id in ids {
        let nonce = random_bytes(32);
        let (mut raw, challenge) = hello(&host, &nonce).await;
        raw.send(FromClient::KeyProof(pb::KeyProof {
            device_id: device_id.clone(),
            // A good signature of the phone's key for that ID, when the ID has the length of one.
            signature: if device_id.len() == 36 {
                device_proof(&phone.key, &challenge.host_key, &device_id, &nonce, &challenge)
            } else {
                random_bytes(64)
            },
            resume: Vec::new(),
        }))
        .await;
        signed_reject(&mut raw, RejectCode::UnknownDevice, &nonce, &challenge).await;
    }
}

/// 3.4: a revoked device gets `REVOKED`, signed, whatever its signature.
#[tokio::test(flavor = "multi_thread")]
async fn e705_revoked() {
    let host = TestHost::start().await;
    let phone = paired_with(&host, true);
    for good in [true, false] {
        let nonce = random_bytes(32);
        let (mut raw, challenge) = hello(&host, &nonce).await;
        let signature = if good {
            device_proof(&phone.key, &challenge.host_key, &phone.device_id, &nonce, &challenge)
        } else {
            random_bytes(64)
        };
        raw.send(FromClient::KeyProof(pb::KeyProof {
            device_id: phone.device_id.clone(),
            signature,
            resume: Vec::new(),
        }))
        .await;
        signed_reject(&mut raw, RejectCode::Revoked, &nonce, &challenge).await;
    }
}

/// 3.3: the signature of a reject covers the nonces of this handshake and
/// its code, and nothing else verifies with it.
#[tokio::test(flavor = "multi_thread")]
async fn e705_reject_is_signed() {
    let host = TestHost::start().await;
    let nonce = random_bytes(32);
    let (mut raw, challenge) = hello(&host, &nonce).await;
    raw.send(FromClient::KeyProof(pb::KeyProof {
        device_id: new_id(),
        signature: random_bytes(64),
        resume: Vec::new(),
    }))
    .await;
    let reject = signed_reject(&mut raw, RejectCode::UnknownDevice, &nonce, &challenge).await;
    assert_eq!(reject.signature.len(), 64);
    let public = vectors().host.public;
    let other_code = input::reject(&challenge.host_id, &nonce, &challenge.host_nonce, RejectCode::Revoked as i32);
    assert!(!verifies(&public, &other_code, &reject.signature), "another code");
    let other_nonce = input::reject(
        &challenge.host_id,
        &random_bytes(32),
        &challenge.host_nonce,
        RejectCode::UnknownDevice as i32,
    );
    assert!(!verifies(&public, &other_nonce, &reject.signature), "another client nonce");
}

/// 3.2 step 3: a keyed `hello` on the local socket is refused before any
/// challenge.
#[tokio::test(flavor = "multi_thread")]
async fn e705_keyed_on_local_refused() {
    let host = TestHost::start().await;
    paired(&host);
    let mut raw = host.raw_local().await;
    raw.send(FromClient::Hello(keyed_hello(&random_bytes(32)))).await;
    let reject = reject_of(raw.message().await);
    assert_eq!(reject.code, RejectCode::UnknownDevice as i32);
    assert_eq!(reject.message, "A keyed device connects on the tailnet only.");
    assert!(reject.signature.is_empty());
    raw.closed_silently().await;
}

/// 3.2 step 2: a keyed `hello` with a nonce of another length, or with a
/// device ID, a token or a resume, is a bad frame.
#[tokio::test(flavor = "multi_thread")]
async fn e705_bad_hello_is_bad_frame() {
    let host = TestHost::start().await;
    let subscribe = pb::Subscribe {
        handle: 1,
        stream: "host".into(),
        position: None,
    };
    let hellos = [
        keyed_hello(&random_bytes(31)),
        keyed_hello(&random_bytes(33)),
        pb::Hello {
            device_id: new_id(),
            ..keyed_hello(&random_bytes(32))
        },
        pb::Hello {
            token: "a".repeat(64),
            ..keyed_hello(&random_bytes(32))
        },
        pb::Hello {
            resume: vec![subscribe],
            ..keyed_hello(&random_bytes(32))
        },
    ];
    for hello in hellos {
        let mut raw = host.raw_ws().await;
        raw.send(FromClient::Hello(hello.clone())).await;
        assert_eq!(goodbye_of(raw.message().await).code, ErrorCode::BadFrame as i32, "{hello:?}");
        raw.closed_silently().await;
    }
    // The good one, for contrast: a challenge.
    hello(&host, &random_bytes(32)).await;
}

/// 3.2 step 5: after the challenge only `key_proof` is taken, and one of at
/// most `MAX_HELLO_BYTES`.
#[tokio::test(flavor = "multi_thread")]
async fn e705_wrong_second_frame_is_bad_frame() {
    let host = TestHost::start().await;
    let phone = paired(&host);
    for second in [
        FromClient::Ping(pb::Ping { nonce: 1 }),
        FromClient::Hello(keyed_hello(&random_bytes(32))),
        FromClient::PairCancel(pb::PairCancel { proof: random_bytes(32) }),
        FromClient::Command(pb::Command {
            command_id: new_id(),
            body: Some(Command::ListTerminals(pb::ListTerminals {})),
        }),
    ] {
        let (mut raw, _) = hello(&host, &random_bytes(32)).await;
        raw.send(second).await;
        assert_eq!(goodbye_of(raw.message().await).code, ErrorCode::BadFrame as i32);
        raw.closed_silently().await;
    }
    let nonce = random_bytes(32);
    let (mut raw, challenge) = hello(&host, &nonce).await;
    raw.send(FromClient::KeyProof(pb::KeyProof {
        device_id: phone.device_id.clone(),
        signature: device_proof(&phone.key, &challenge.host_key, &phone.device_id, &nonce, &challenge),
        resume: vec![pb::Subscribe {
            handle: 1,
            stream: "x".repeat(MAX_HELLO_BYTES),
            position: None,
        }],
    }))
    .await;
    assert_eq!(
        goodbye_of(raw.message().await).code,
        ErrorCode::BadFrame as i32,
        "a key_proof over the limit"
    );
    // A key_proof of exactly MAX_HELLO_BYTES is taken.
    let nonce = random_bytes(32);
    let (mut raw, challenge) = hello(&host, &nonce).await;
    let proof = |padding: usize| pb::ClientMessage {
        body: Some(FromClient::KeyProof(pb::KeyProof {
            device_id: phone.device_id.clone(),
            signature: device_proof(&phone.key, &challenge.host_key, &phone.device_id, &nonce, &challenge),
            resume: vec![pb::Subscribe {
                handle: 1,
                stream: "x".repeat(padding),
                position: None,
            }],
        })),
    };
    let mut padding = MAX_HELLO_BYTES - 200;
    let frame = loop {
        let frame = encode_client(&proof(padding)).expect("encodes");
        match frame.len().cmp(&MAX_HELLO_BYTES) {
            std::cmp::Ordering::Equal => break frame,
            std::cmp::Ordering::Less => padding += MAX_HELLO_BYTES - frame.len(),
            std::cmp::Ordering::Greater => padding -= frame.len() - MAX_HELLO_BYTES,
        }
    };
    raw.send_bytes(frame).await;
    assert!(
        matches!(raw.message().await, Some(FromHost::Welcome(_))),
        "a key_proof of exactly the limit gets welcome"
    );
}

/// 3.2 host step 6, D26: a revoked token device that sends a keyed `hello`
/// gets `REVOKED`, signed, whatever its signature.
#[tokio::test(flavor = "multi_thread")]
async fn e705_revoked_token_device_is_revoked() {
    let host = TestHost::start().await;
    host.devices.revoke(&host.mac.device_id).expect("revoked");
    let nonce = random_bytes(32);
    let (mut raw, challenge) = hello(&host, &nonce).await;
    let key = DeviceKey::generate();
    raw.send(FromClient::KeyProof(pb::KeyProof {
        device_id: host.mac.device_id.clone(),
        signature: device_proof(&key, &challenge.host_key, &host.mac.device_id, &nonce, &challenge),
        resume: Vec::new(),
    }))
    .await;
    signed_reject(&mut raw, RejectCode::Revoked, &nonce, &challenge).await;
}

/// 3.2 host step 5: no `key_proof` within `HANDSHAKE_TIMEOUT` of the open of
/// the carrier: the host closes with no message. Real time: the deadline is
/// the timer of the connection.
#[tokio::test(flavor = "multi_thread")]
async fn e705_no_proof_in_time_closes_silently() {
    let host = TestHost::start().await;
    let start = std::time::Instant::now();
    let (mut raw, _) = hello(&host, &random_bytes(32)).await;
    let next = raw.message_within(HANDSHAKE_TIMEOUT + p7::PATIENCE).await;
    assert!(next.is_none(), "a close with no message, not {next:?}");
    let waited = start.elapsed();
    assert!(
        waited + std::time::Duration::from_secs(1) >= HANDSHAKE_TIMEOUT,
        "not before the deadline: {waited:?}"
    );
    assert!(
        waited <= HANDSHAKE_TIMEOUT + std::time::Duration::from_secs(5),
        "at the deadline: {waited:?}"
    );
}
