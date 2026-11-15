//! Card E705 (lead). The keyed handshake on the wire, host side: the host
//! proves itself first over a fresh nonce of the device, then the device
//! proves itself with its key. CONTRACTS-7.md section 3.2 (the host), with
//! the bytes of 3.3 (`keys.rs`) and the device entries of 12.1
//! (`DeviceStore::key_of`).

use pitwall_core::EngineError;
use pitwall_core::limits::{AUTH_NONCE_BYTES, MAX_HELLO_BYTES};
use pitwall_protocol::ids::is_valid_id;
use pitwall_protocol::message::{ClientFrame, decode_client};
use pitwall_protocol::pb;
use pitwall_protocol::pb::client_message::Body as FromClient;
use pitwall_protocol::pb::host_message::Body as FromHost;
use pitwall_protocol::pb::{ErrorCode, RejectCode};

use crate::carrier::{CarrierError, CarrierRx};
use crate::conn::{Host, Outbox, Via, bad_frame, send};
use crate::devices::DeviceStore;
use crate::keys::{self, HostKey};

/// How a keyed handshake ends, when the host does not end it with a
/// `goodbye` (that is the `Err` of `handshake`).
// Card E705 makes both variants; `conn.rs` reads them.
#[allow(dead_code)]
#[derive(Debug)]
pub(crate) enum KeyedEnd {
    /// The device proved itself. `conn.rs` sends `welcome` (version 2), then
    /// handles `resume` as `hello.resume`, with `Caller.device_id` =
    /// `device_id` (3.2 host step 7).
    Proven { device_id: String, resume: Vec<pb::Subscribe> },
    /// The connection ends with no `goodbye`: a `reject` was sent, or no
    /// frame came in time. The text is for the log.
    Closed(&'static str),
}

/// The device ID of the dummy input (the note at the end of 3.5): the
/// builders of 3.3 refuse an ID that is not a lower-case UUID.
const DUMMY_ID: &str = "00000000-0000-4000-8000-000000000000";

/// What step 6 decides for one `key_proof`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Verdict {
    Proven,
    Unknown,
    Revoked,
}

/// The host side of 3.2, for a first frame `hello` with `client_nonce` set,
/// on a connection whose version is 2 (`conn.rs` checked step 1, 2.2).
///
/// 2. `client_nonce` not `AUTH_NONCE_BYTES` long, or `device_id`, `token` or
///    `resume` not empty: `Err` `BAD_FRAME`.
/// 3. `via` is `Local`: `reject` `UNKNOWN_DEVICE` "A keyed device connects on
///    the tailnet only." (no signature), `Closed`.
/// 4. A fresh `host_nonce` (`keys::nonce`); `key_challenge { host_id,
///    host_key, host_nonce, addresses, signature }` with the host key of
///    `keys::host_key(&host.devices)`, the addresses of
///    `host.devices.pair_book().addresses()` in their frame form, and the
///    signature of the host proof input.
/// 5. The next frame must be `key_proof`, at most `MAX_HELLO_BYTES` long,
///    else `Err` `BAD_FRAME`. No frame before `deadline` (the open of the
///    carrier plus `HANDSHAKE_TIMEOUT`): `Closed` with no message (CONTRACTS.md
///    4.2 `silent`). The carrier closed: `Closed`.
/// 6. The device of `key_proof.device_id` (`DeviceStore::key_of`, only when
///    the ID passes `is_valid_id`). The signature of the device proof input
///    (with the host's own key) is verified in every case, against a fixed
///    dummy key when the ID is not valid, the device is unknown or has no
///    key. Revoked (a keyed or a token device): `reject` `REVOKED`, whatever
///    the signature (D26: a revoked ID may show). An ID that is
///    not valid, an unknown device, a token device, or a signature that does
///    not verify: `reject` `UNKNOWN_DEVICE`. Each of these two rejects carries
///    `signature`: the reject input of 3.3 for this `client_nonce`,
///    `host_nonce` and code, signed with the host key. Then `Closed`.
/// 7. `Proven`.
///
/// A host key that cannot be loaded ends the connection with `Err`
/// `INTERNAL` and its cause.
pub(crate) async fn handshake<R: CarrierRx>(
    rx: &mut R,
    outbox: &Outbox,
    hello: pb::Hello,
    via: Via,
    host: &Host,
    deadline: tokio::time::Instant,
) -> Result<KeyedEnd, EngineError> {
    // Step 2.
    if hello.client_nonce.len() != AUTH_NONCE_BYTES {
        return Err(bad_frame(format!(
            "the client nonce of a keyed hello must be {AUTH_NONCE_BYTES} bytes"
        )));
    }
    if !hello.device_id.is_empty() || !hello.token.is_empty() || !hello.resume.is_empty() {
        return Err(bad_frame("a keyed hello has no device ID, no token and no resume"));
    }
    // Step 3.
    if via == Via::Local {
        let reject = pb::Reject {
            code: RejectCode::UnknownDevice as i32,
            message: "A keyed device connects on the tailnet only.".into(),
            ..Default::default()
        };
        if let Err(error) = send(outbox, FromHost::Reject(reject)).await {
            tracing::info!(%error, "the reject of a keyed hello on the local socket could not be sent");
        }
        return Ok(KeyedEnd::Closed("rejected: a keyed hello on the local socket"));
    }
    // Step 4: the host proves itself before it asks anything of the device.
    let host_key = load_host_key(&host.devices).await?;
    let host_id = host.registry.host_id();
    let host_nonce = keys::nonce();
    let addresses: Vec<Vec<u8>> = host.devices.pair_book().addresses().into_iter().map(keys::address_bytes).collect();
    let signed = keys::host_proof_input(&host_id, &hello.client_nonce, &host_nonce, &addresses)
        .map_err(|cause| EngineError::internal("the host proof", cause))?;
    let challenge = pb::KeyChallenge {
        host_id: host_id.clone(),
        host_key: host_key.public_key(),
        host_nonce: host_nonce.to_vec(),
        addresses,
        signature: host_key.sign(&signed)?.to_vec(),
    };
    send(outbox, FromHost::KeyChallenge(challenge)).await?;
    // Step 5.
    let frame = match tokio::time::timeout_at(deadline, rx.recv()).await {
        Err(_) => return Ok(KeyedEnd::Closed("no key_proof in time")),
        Ok(Ok(None)) => return Ok(KeyedEnd::Closed("closed before key_proof")),
        Ok(Ok(Some(frame))) => frame,
        Ok(Err(CarrierError::BadFrame(cause))) => return Err(bad_frame(cause)),
        Ok(Err(error)) => {
            tracing::info!(%error, "the carrier failed before key_proof");
            return Ok(KeyedEnd::Closed("the carrier failed"));
        }
    };
    if frame.len() > MAX_HELLO_BYTES {
        return Err(bad_frame("key_proof is too large"));
    }
    let proof = match decode_client(&frame) {
        Ok(ClientFrame::Message(pb::ClientMessage {
            body: Some(FromClient::KeyProof(proof)),
        })) => proof,
        Ok(_) => return Err(bad_frame("the frame after key_challenge must be key_proof")),
        Err(error) => return Err(bad_frame(error)),
    };
    // Step 6.
    let valid = is_valid_id(&proof.device_id);
    let input_id = if valid { proof.device_id.as_str() } else { DUMMY_ID };
    let host_public = host_key.public_key();
    let input = keys::device_proof_input(&host_id, &host_public, input_id, &hello.client_nonce, &host_nonce)
        .map_err(|cause| EngineError::internal("the device proof", cause))?;
    let devices = host.devices.clone();
    let device_id = proof.device_id.clone();
    let signature = proof.signature;
    // `key_of` reads `devices.json`: a blocking read.
    let verdict =
        tokio::task::spawn_blocking(move || check_device(&devices, valid.then_some(device_id.as_str()), &host_public, &input, &signature))
            .await
            .map_err(|cause| EngineError::internal("the check of a device", cause))?;
    let code = match verdict {
        Verdict::Proven => {
            tracing::info!(device = proof.device_id, "keyed device proven");
            return Ok(KeyedEnd::Proven {
                device_id: proof.device_id,
                resume: proof.resume,
            });
        }
        Verdict::Unknown => RejectCode::UnknownDevice,
        Verdict::Revoked => RejectCode::Revoked,
    };
    let signed = keys::reject_input(&host_id, &hello.client_nonce, &host_nonce, code as i32)
        .map_err(|cause| EngineError::internal("the reject", cause))?;
    let (message, reason) = match code {
        RejectCode::Revoked => ("this device was revoked", "rejected: revoked"),
        _ => ("unknown device", "rejected: unknown device"),
    };
    let reject = pb::Reject {
        code: code as i32,
        message: message.into(),
        signature: host_key.sign(&signed)?.to_vec(),
        ..Default::default()
    };
    if let Err(error) = send(outbox, FromHost::Reject(reject)).await {
        tracing::info!(%error, "the reject of a key_proof could not be sent");
    }
    Ok(KeyedEnd::Closed(reason))
}

/// The host key of `devices`. Its first use reads or makes the key file, so
/// it runs in `spawn_blocking`; later ones only read the slot. The peer has
/// proved nothing yet, so it gets a fixed text: the cause (a path, a parse
/// error) goes to the log only.
async fn load_host_key(devices: &DeviceStore) -> Result<&HostKey, EngineError> {
    let first = if devices.host_key_slot().get().is_none() {
        let store = devices.clone();
        match tokio::task::spawn_blocking(move || keys::load_at_start(&store)).await {
            Ok(loaded) => loaded,
            Err(cause) => Err(EngineError::internal("loading the host key", cause)),
        }
    } else {
        Ok(())
    };
    first.and_then(|()| keys::host_key(devices)).map_err(|error| {
        tracing::error!(%error, "the host key cannot be loaded, a keyed hello is refused");
        EngineError::new(ErrorCode::Internal, HOST_KEY_FAILED)
    })
}

/// The `goodbye` text when the host key cannot be loaded.
const HOST_KEY_FAILED: &str = "the host key cannot be loaded";

/// One verification of a signature in step 6. Tests count the calls against
/// a point of the curve (`ring` refuses any other key before the ECDSA work):
/// each branch must do exactly one, so the time does not show which ID exists.
fn verify_once(public_key: &[u8], input: &[u8], signature: &[u8]) -> bool {
    #[cfg(test)]
    if keys::is_valid_public_key(public_key) {
        tests::VERIFIES.with(|count| count.set(count.get() + 1));
    }
    keys::verify(public_key, input, signature)
}

/// Step 6 for one device. `device_id` is `None` for an ID that is not valid.
/// `dummy_key` is the host's own public key: a point of the curve whose
/// private key never signs a device proof, so a check against it never
/// proves anybody. When there is no usable device key (an invalid ID, an
/// unknown or token device, a stored key that is broken or off the curve),
/// the signature is verified against it, so every case does one point check
/// and one verification and the time does not show which ID exists.
fn check_device(devices: &DeviceStore, device_id: Option<&str>, dummy_key: &[u8], input: &[u8], signature: &[u8]) -> Verdict {
    let entry = device_id.and_then(|id| devices.key_of(id));
    let stored = entry.as_ref().map(|d| d.public_key.as_slice()).filter(|key| !key.is_empty());
    let usable = match stored {
        Some(key) if keys::is_valid_public_key(key) => Some(key),
        _ => {
            // The same point check on the dummy, for the time only.
            std::hint::black_box(keys::is_valid_public_key(dummy_key));
            None
        }
    };
    let verified = verify_once(usable.unwrap_or(dummy_key), input, signature);
    match entry {
        Some(device) if device.revoked => Verdict::Revoked,
        Some(_) if usable.is_some() && verified => Verdict::Proven,
        _ => Verdict::Unknown,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    thread_local! {
        /// The verifications of `verify_once` against a point, on this thread.
        pub(super) static VERIFIES: Cell<u32> = const { Cell::new(0) };
    }

    use bytes::Bytes;
    use pitwall_core::Paths;
    use pitwall_protocol::ids::new_id;
    use pitwall_protocol::message::{HostFrame, decode_host, encode_client};
    use pitwall_term::registry::{Registry, RegistryOptions};
    use ring::rand::SystemRandom;
    use ring::signature::{ECDSA_P256_SHA256_FIXED_SIGNING, EcdsaKeyPair, KeyPair};
    use std::cell::Cell;
    use std::sync::Arc;
    use std::sync::atomic::{AtomicBool, Ordering};
    use std::time::Duration;
    use tokio::sync::{mpsc, watch};

    use crate::devices::{CLI_DEVICE_ID, PairedDevice};

    type Fed = Result<Option<Bytes>, CarrierError>;

    /// A carrier fed by the test.
    struct Feed(mpsc::Receiver<Fed>);

    impl CarrierRx for Feed {
        async fn recv(&mut self) -> Fed {
            self.0.recv().await.unwrap_or(Ok(None))
        }
    }

    struct Bench {
        _dir: tempfile::TempDir,
        host: Host,
        _stop: watch::Sender<bool>,
    }

    async fn bench() -> Bench {
        let dir = tempfile::tempdir().expect("temp dir");
        let state = dir.path().join("state");
        std::fs::create_dir_all(&state).expect("state");
        let devices = DeviceStore::open(&state.join("devices.json")).expect("store");
        devices.pair_book().set_addresses(vec!["100.64.0.1:7433".parse().expect("address")]);
        let registry = Registry::load(RegistryOptions::new(Paths::new(dir.path())))
            .await
            .expect("registry");
        let (stop, stopping) = watch::channel(false);
        let host = Host {
            name: "host".into(),
            build: "build".into(),
            devices,
            registry,
            stopping,
        };
        Bench {
            _dir: dir,
            host,
            _stop: stop,
        }
    }

    fn device_key() -> (EcdsaKeyPair, Vec<u8>) {
        let rng = SystemRandom::new();
        let pkcs8 = EcdsaKeyPair::generate_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, &rng).expect("key");
        let pair = EcdsaKeyPair::from_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, pkcs8.as_ref(), &rng).expect("parses");
        let public = pair.public_key().as_ref().to_vec();
        (pair, public)
    }

    fn sign(pair: &EcdsaKeyPair, input: &[u8]) -> Vec<u8> {
        pair.sign(&SystemRandom::new(), input).expect("signs").as_ref().to_vec()
    }

    fn paired(device_id: &str, public_key: &[u8]) -> PairedDevice {
        PairedDevice {
            device_id: device_id.into(),
            name: "phone".into(),
            kind: pb::DeviceKind::Phone,
            public_key: public_key.to_vec(),
            paired_ms: 1,
            approved_by: CLI_DEVICE_ID.into(),
        }
    }

    fn keyed_hello() -> pb::Hello {
        pb::Hello {
            protocol: 2,
            protocol_min: 2,
            client_nonce: vec![5; AUTH_NONCE_BYTES],
            ..Default::default()
        }
    }

    fn message(frame: Bytes) -> FromHost {
        match decode_host(&frame).expect("decodes") {
            HostFrame::Message(pb::HostMessage { body: Some(body) }) => body,
            _ => panic!("not a message"),
        }
    }

    fn key_proof(proof: pb::KeyProof) -> Bytes {
        let message = pb::ClientMessage {
            body: Some(FromClient::KeyProof(proof)),
        };
        Bytes::from(encode_client(&message).expect("encodes"))
    }

    fn later() -> tokio::time::Instant {
        tokio::time::Instant::now() + std::time::Duration::from_secs(10)
    }

    /// Runs a handshake with `frames` fed after the challenge; gives its end
    /// and every message that the host sent.
    async fn run(
        bench: &Bench,
        hello: pb::Hello,
        via: Via,
        frames: Vec<Fed>,
        deadline: tokio::time::Instant,
    ) -> (Result<KeyedEnd, EngineError>, Vec<FromHost>) {
        let (feed, rx) = mpsc::channel(8);
        for frame in frames {
            feed.send(frame).await.expect("fed");
        }
        // Held so that the carrier stays open when no frame is fed.
        let _feed = feed;
        let (outbox, mut queue) = mpsc::channel(8);
        let end = handshake(&mut Feed(rx), &outbox, hello, via, &bench.host, deadline).await;
        drop(outbox);
        let mut sent = Vec::new();
        while let Some(frame) = queue.recv().await {
            sent.push(message(frame));
        }
        (end, sent)
    }

    #[tokio::test]
    async fn e705_hello_fields_refused_one_by_one() {
        let bench = bench().await;
        let mut hellos = Vec::new();
        for len in [0, AUTH_NONCE_BYTES - 1, AUTH_NONCE_BYTES + 1] {
            hellos.push(pb::Hello {
                client_nonce: vec![1; len],
                ..keyed_hello()
            });
        }
        hellos.push(pb::Hello {
            token: "t".into(),
            ..keyed_hello()
        });
        hellos.push(pb::Hello {
            device_id: new_id(),
            ..keyed_hello()
        });
        for hello in hellos {
            // On the local socket too: step 2 comes before step 3.
            let (end, sent) = run(&bench, hello, Via::Local, Vec::new(), later()).await;
            assert_eq!(end.expect_err("bad frame").code, pb::ErrorCode::BadFrame);
            assert!(sent.is_empty());
        }
    }

    #[tokio::test]
    async fn e705_carrier_ends_after_challenge() {
        let bench = bench().await;
        let cases: [(Fed, &str); 2] = [
            (Ok(None), "closed before key_proof"),
            (Err(CarrierError::Closed), "the carrier failed"),
        ];
        for (frame, reason) in cases {
            let (end, sent) = run(&bench, keyed_hello(), Via::Tailnet, vec![frame], later()).await;
            assert!(matches!(end, Ok(KeyedEnd::Closed(r)) if r == reason), "{reason}");
            assert!(matches!(sent.as_slice(), [FromHost::KeyChallenge(_)]), "the challenge comes first");
        }
        let bad = Err(CarrierError::BadFrame("junk".into()));
        let (end, _) = run(&bench, keyed_hello(), Via::Tailnet, vec![bad], later()).await;
        assert_eq!(end.expect_err("bad frame").code, pb::ErrorCode::BadFrame);
        let junk = Ok(Some(Bytes::from_static(&[0xff; 9])));
        let (end, _) = run(&bench, keyed_hello(), Via::Tailnet, vec![junk], later()).await;
        assert_eq!(end.expect_err("bad frame").code, pb::ErrorCode::BadFrame);
    }

    #[tokio::test]
    async fn e705_deadline_passed_closes_with_no_message() {
        let bench = bench().await;
        let (end, sent) = run(&bench, keyed_hello(), Via::Tailnet, Vec::new(), tokio::time::Instant::now()).await;
        assert!(matches!(end, Ok(KeyedEnd::Closed("no key_proof in time"))));
        assert!(matches!(sent.as_slice(), [FromHost::KeyChallenge(_)]), "only the challenge");
    }

    #[tokio::test]
    async fn e705_no_listen_address_is_internal() {
        let bench = bench().await;
        bench.host.devices.pair_book().set_addresses(Vec::new());
        let (end, sent) = run(&bench, keyed_hello(), Via::Tailnet, Vec::new(), later()).await;
        assert_eq!(end.expect_err("internal").code, pb::ErrorCode::Internal);
        assert!(sent.is_empty());
    }

    /// Runs a handshake on the tailnet and answers its challenge with a
    /// `key_proof` for `device_id`, signed by `signer` over the device proof
    /// input; gives the end and the messages sent after the challenge.
    async fn prove(
        bench: &Bench,
        device_id: &str,
        signer: impl FnOnce(&[u8]) -> Vec<u8>,
    ) -> (Result<KeyedEnd, EngineError>, Vec<FromHost>) {
        // A proof needs the fresh host nonce: it is fed once the challenge is out.
        let (feed, rx) = mpsc::channel(1);
        let (outbox, mut queue) = mpsc::channel(8);
        let host = bench.host.clone();
        let running = tokio::spawn(async move { handshake(&mut Feed(rx), &outbox, keyed_hello(), Via::Tailnet, &host, later()).await });
        let challenge = match message(queue.recv().await.expect("challenge")) {
            FromHost::KeyChallenge(challenge) => challenge,
            _ => panic!("not a challenge"),
        };
        let input = keys::device_proof_input(
            &challenge.host_id,
            &challenge.host_key,
            device_id,
            &[5; AUTH_NONCE_BYTES],
            &challenge.host_nonce,
        )
        .expect("input");
        let proof = key_proof(pb::KeyProof {
            device_id: device_id.into(),
            signature: signer(&input),
            resume: Vec::new(),
        });
        feed.send(Ok(Some(proof))).await.expect("fed");
        let end = running.await.expect("runs");
        let mut sent = Vec::new();
        while let Some(frame) = queue.recv().await {
            sent.push(message(frame));
        }
        (end, sent)
    }

    fn rejected(sent: &[FromHost]) -> RejectCode {
        match sent {
            [FromHost::Reject(reject)] => {
                assert!(!reject.signature.is_empty(), "a reject of step 6 is signed");
                reject.code()
            }
            _ => panic!("not one reject"),
        }
    }

    /// The generator of P-256, the dummy key of the first round. Its private
    /// key is 1, so anyone can sign for it.
    const GENERATOR: [u8; 65] = [
        0x04, 0x6b, 0x17, 0xd1, 0xf2, 0xe1, 0x2c, 0x42, 0x47, 0xf8, 0xbc, 0xe6, 0xe5, 0x63, 0xa4, 0x40, 0xf2, 0x77, 0x03, 0x7d, 0x81, 0x2d,
        0xeb, 0x33, 0xa0, 0xf4, 0xa1, 0x39, 0x45, 0xd8, 0x98, 0xc2, 0x96, 0x4f, 0xe3, 0x42, 0xe2, 0xfe, 0x1a, 0x7f, 0x9b, 0x8e, 0xe7, 0xeb,
        0x4a, 0x7c, 0x0f, 0x9e, 0x16, 0x2b, 0xce, 0x33, 0x57, 0x6b, 0x31, 0x5e, 0xce, 0xcb, 0xb6, 0x40, 0x68, 0x37, 0xbf, 0x51, 0xf5,
    ];

    fn key_one() -> EcdsaKeyPair {
        let mut one = [0u8; 32];
        one[31] = 1;
        EcdsaKeyPair::from_private_key_and_public_key(&ECDSA_P256_SHA256_FIXED_SIGNING, &one, &GENERATOR, &SystemRandom::new())
            .expect("the key 1")
    }

    /// A keyed device whose stored key is `hex` in the file, which
    /// `store_paired` would refuse.
    fn store_raw_key(devices: &DeviceStore, device_id: &str, hex_key: &str) {
        let (_, public) = device_key();
        devices.store_paired(&paired(device_id, &public)).expect("stored");
        let file = devices.file().to_path_buf();
        let text = std::fs::read_to_string(&file).expect("read");
        std::fs::write(&file, text.replace(&hex::encode(&public), hex_key)).expect("write");
    }

    /// 0x04 then x = 0, y = 0: the right form, not a point of the curve.
    fn off_curve() -> String {
        format!("04{}", "00".repeat(64))
    }

    #[tokio::test]
    async fn e705_proven_and_a_proof_one_past_the_limit() {
        let bench = bench().await;
        let (pair, public) = device_key();
        let device_id = new_id();
        bench.host.devices.store_paired(&paired(&device_id, &public)).expect("stored");
        let (end, sent) = prove(&bench, &device_id, |input| sign(&pair, input)).await;
        assert!(matches!(end, Ok(KeyedEnd::Proven { device_id: ref id, .. }) if *id == device_id));
        assert!(sent.is_empty(), "conn.rs sends welcome");
        // One byte over the limit is refused before it is decoded.
        let big = Bytes::from(vec![0u8; MAX_HELLO_BYTES + 1]);
        let (end, _) = run(&bench, keyed_hello(), Via::Tailnet, vec![Ok(Some(big))], later()).await;
        assert_eq!(end.expect_err("bad frame").code, pb::ErrorCode::BadFrame);
    }

    #[tokio::test]
    async fn e705_token_device_signed_with_the_key_1_is_unknown() {
        let bench = bench().await;
        let token = new_id();
        bench.host.devices.issue(&token, "mac").expect("issued");
        let (end, sent) = prove(&bench, &token, |input| sign(&key_one(), input)).await;
        assert!(matches!(end, Ok(KeyedEnd::Closed(_))));
        assert_eq!(rejected(&sent), RejectCode::UnknownDevice);
    }

    #[tokio::test]
    async fn e705_revoked_token_device_signed_with_the_key_1_is_revoked() {
        let bench = bench().await;
        let token = new_id();
        bench.host.devices.issue(&token, "mac").expect("issued");
        bench.host.devices.revoke(&token).expect("revoked");
        let (end, sent) = prove(&bench, &token, |input| sign(&key_one(), input)).await;
        assert!(matches!(end, Ok(KeyedEnd::Closed(_))));
        assert_eq!(rejected(&sent), RejectCode::Revoked);
    }

    /// A signature that verifies against the dummy (the host key) never
    /// proves a device with no usable key: this fails if the guard on a
    /// usable device key is taken away.
    #[tokio::test]
    async fn e705_signature_by_the_dummy_key_never_counts() {
        let bench = bench().await;
        let devices = &bench.host.devices;
        let token = new_id();
        devices.issue(&token, "mac").expect("issued");
        let broken = new_id();
        store_raw_key(devices, &broken, &"zz".repeat(65));
        let bent = new_id();
        store_raw_key(devices, &bent, &off_curve());
        let host_key = keys::host_key(devices).expect("host key");
        for device_id in [&token, &broken, &bent] {
            let (end, sent) = prove(&bench, device_id, |input| host_key.sign(input).expect("signs").to_vec()).await;
            assert!(matches!(end, Ok(KeyedEnd::Closed(_))), "{device_id}");
            assert_eq!(rejected(&sent), RejectCode::UnknownDevice, "{device_id}");
        }
        let dummy = host_key.public_key();
        let input = b"input".to_vec();
        let by_dummy = host_key.sign(&input).expect("signs").to_vec();
        assert!(keys::verify(&dummy, &input, &by_dummy));
        for device_id in [
            Some(token.as_str()),
            Some(broken.as_str()),
            Some(bent.as_str()),
            Some(DUMMY_ID),
            None,
        ] {
            assert_eq!(
                check_device(devices, device_id, &dummy, &input, &by_dummy),
                Verdict::Unknown,
                "{device_id:?}"
            );
        }
    }

    #[tokio::test]
    async fn e705_check_device_branches_verify_once() {
        let bench = bench().await;
        let devices = &bench.host.devices;
        let dummy = keys::host_key(devices).expect("host key").public_key();
        let (pair, public) = device_key();
        let keyed = new_id();
        devices.store_paired(&paired(&keyed, &public)).expect("stored");
        let revoked = new_id();
        devices.store_paired(&paired(&revoked, &public)).expect("stored");
        devices.revoke(&revoked).expect("revoked");
        let token = new_id();
        devices.issue(&token, "mac").expect("issued");
        let broken = new_id();
        store_raw_key(devices, &broken, &"zz".repeat(65));
        let bent = new_id();
        store_raw_key(devices, &bent, &off_curve());
        let unknown = new_id();
        let input = b"input".to_vec();
        let good = sign(&pair, &input);
        type Case<'a> = (Option<&'a str>, &'a [u8], &'a [u8], Verdict);
        let cases: [Case; 11] = [
            (Some(&keyed), &input, &good, Verdict::Proven),
            (Some(&keyed), b"other", &good, Verdict::Unknown),
            (Some(&keyed), &input, &good[..63], Verdict::Unknown),
            (Some(&revoked), &input, &good, Verdict::Revoked),
            (Some(&revoked), &input, &[], Verdict::Revoked),
            (Some(&token), &input, &good, Verdict::Unknown),
            (Some(&broken), &input, &good, Verdict::Unknown),
            (Some(&bent), &input, &good, Verdict::Unknown),
            (Some(&unknown), &input, &good, Verdict::Unknown),
            (Some(DUMMY_ID), &input, &good, Verdict::Unknown),
            (None, &input, &good, Verdict::Unknown),
        ];
        for (device_id, input, signature, verdict) in cases {
            VERIFIES.with(|count| count.set(0));
            assert_eq!(check_device(devices, device_id, &dummy, input, signature), verdict, "{device_id:?}");
            assert_eq!(VERIFIES.with(Cell::get), 1, "one full verification for {device_id:?}");
        }
    }

    #[test]
    fn e705_dummy_id_is_valid() {
        assert!(is_valid_id(DUMMY_ID), "the builders of 3.3 take it");
    }

    #[tokio::test]
    async fn e705_host_key_failure_tells_the_peer_nothing() {
        let bench = bench().await;
        let file = keys::key_file(bench.host.devices.file().parent().expect("state"));
        std::fs::write(&file, b"not a key").expect("write");
        let (end, sent) = run(&bench, keyed_hello(), Via::Tailnet, Vec::new(), later()).await;
        let error = end.expect_err("internal");
        assert_eq!(error.code, pb::ErrorCode::Internal);
        assert_eq!(
            error.message, HOST_KEY_FAILED,
            "no cause and no path for a peer that proved nothing"
        );
        assert!(sent.is_empty(), "no challenge");
    }

    #[tokio::test]
    async fn e705_reject_to_a_closed_outbox_still_closes() {
        let bench = bench().await;
        let (_feed, rx) = mpsc::channel::<Fed>(1);
        let (outbox, queue) = mpsc::channel(8);
        drop(queue);
        let end = handshake(&mut Feed(rx), &outbox, keyed_hello(), Via::Local, &bench.host, later()).await;
        assert!(matches!(end, Ok(KeyedEnd::Closed(_))));
    }

    /// Puts `name` of the state folder on a FIFO whose writer waits a second,
    /// runs a handshake on a one-thread runtime beside a 10 ms ticker, and
    /// gives the time it took and the longest gap of the ticker.
    fn slow_file(name: &str) -> (Duration, Duration) {
        let runtime = tokio::runtime::Builder::new_current_thread().enable_all().build().expect("runtime");
        runtime.block_on(async {
            let bench = bench().await;
            let state = bench.host.devices.file().parent().expect("state").to_path_buf();
            let content = if name == keys::HOST_KEY_FILE {
                let rng = SystemRandom::new();
                EcdsaKeyPair::generate_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, &rng)
                    .expect("key")
                    .as_ref()
                    .to_vec()
            } else {
                keys::load_at_start(&bench.host.devices).expect("host key");
                br#"{"version":1,"devices":[]}"#.to_vec()
            };
            let fifo = state.join(name);
            let made = std::process::Command::new("mkfifo").arg(&fifo).status().expect("mkfifo");
            assert!(made.success());
            // Never joined: it ends once the handshake opens the FIFO.
            std::thread::spawn(move || {
                std::thread::sleep(Duration::from_secs(1));
                let mut writer = std::fs::OpenOptions::new().write(true).open(&fifo).expect("open");
                std::io::Write::write_all(&mut writer, &content).expect("write");
            });
            let done = Arc::new(AtomicBool::new(false));
            let ticking = done.clone();
            let ticker = tokio::spawn(async move {
                let mut last = std::time::Instant::now();
                let mut worst = Duration::ZERO;
                while !ticking.load(Ordering::Relaxed) {
                    tokio::time::sleep(Duration::from_millis(10)).await;
                    let now = std::time::Instant::now();
                    worst = worst.max(now - last);
                    last = now;
                }
                worst
            });
            let proof = key_proof(pb::KeyProof {
                device_id: new_id(),
                signature: vec![0; 64],
                resume: Vec::new(),
            });
            // The ticker must have started before the handshake may block.
            tokio::time::sleep(Duration::from_millis(30)).await;
            let start = std::time::Instant::now();
            let (end, _) = run(&bench, keyed_hello(), Via::Tailnet, vec![Ok(Some(proof))], later()).await;
            let took = start.elapsed();
            assert!(matches!(end, Ok(KeyedEnd::Closed(_))), "{name}");
            done.store(true, Ordering::Relaxed);
            (took, ticker.await.expect("ticker"))
        })
    }

    #[test]
    fn e705_slow_files_never_block_the_runtime() {
        for name in [keys::HOST_KEY_FILE, "devices.json"] {
            let (took, worst) = slow_file(name);
            assert!(took >= Duration::from_millis(900), "{name}: the FIFO was read");
            assert!(worst < Duration::from_millis(500), "{name}: the ticker stopped for {worst:?}");
        }
    }
}
