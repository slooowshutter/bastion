//! Card E715 (lead). Pairing on the wire, host side: a first frame
//! `pair_request`, its answers, and the connection of the asker while it
//! waits. CONTRACTS-7.md sections 4.3 and 4.4, with the book of
//! `pairing.rs` and the bytes of `keys.rs`.

use std::time::{SystemTime, UNIX_EPOCH};

use pitwall_core::EngineError;
use pitwall_core::limits::{AUTH_NONCE_BYTES, PAIR_PROOF_BYTES, PING_TIMEOUT};
use pitwall_protocol::ids::is_valid_id;
use pitwall_protocol::message::{ClientFrame, decode_client};
use pitwall_protocol::pb;
use pitwall_protocol::pb::client_message::Body as FromClient;
use pitwall_protocol::pb::host_message::Body as FromHost;
use pitwall_protocol::pb::{ErrorCode, RejectCode};
use pitwall_term::registry::Registry;
use tokio::sync::oneshot::error::TryRecvError;
use tokio::time::Instant;

use crate::carrier::{CarrierError, CarrierRx};
use crate::conn::{Host, Outbox, PeerInfo, Via, bad_frame, send};
use crate::devices::{CLI_DEVICE_ID, DeviceStore};
use crate::keys;
use crate::pairing::{Ask, AskAnswer, Claim, PendingParts, WaitEnd, Waiter, check_device_name};

/// The answer of 4.3 steps 7 and 8, of a request with no peer address, and
/// of a request whose step 6 cannot be answered.
const REFUSED: &str = "Pairing refused.";

/// The reason in the log when a blocking step of this connection panicked.
/// The peer gets no text: the connection ends with the plain close.
const STEP_FAILED: &str = "a blocking step of the pairing failed";

/// The `goodbye` text when the host key cannot be loaded. The cause goes to
/// the log only: the peer proved nothing.
const HOST_KEY_FAILED: &str = "the host key cannot be loaded";

/// Serves a connection whose first frame is `pair_request`, on a connection
/// whose version is 2 (`conn.rs` checked step 1, 2.2), until it ends. `Ok`
/// with a reason for the log: the connection ends with no `goodbye`. `Err`:
/// `conn.rs` sends it as a `goodbye` and closes.
///
/// 4.3, in this order:
/// 2. `via` is `Local`: `reject` `PAIR_REFUSED` "Pair on the tailnet.".
/// 3. The fields, each with its own `reject` `PAIR_REFUSED` and the message of
///    4.3 step 3, in the order of that step: `device_id` (`is_valid_id`),
///    `name`, `kind` (`PHONE` or `MAC`), `public_key`
///    (`keys::is_valid_public_key`), `client_nonce` (`AUTH_NONCE_BYTES`),
///    `proof` (`PAIR_PROOF_BYTES`). The name follows the name rule of section
///    1, the same list of scalars as the phone, in the same order: empty
///    ("The name is empty."), then the first forbidden scalar ("The name
///    can't hold U+XXXX.", 4 to 6 upper-case hex digits), then longer than
///    `DEVICE_NAME_MAX` scalars ("The name is longer than 40 characters.").
///    The list is written out in the code; there is no Unicode table and no
///    Unicode version to pick. `tests/fixtures/keys/names.json` holds the
///    answer for each name. The device ID of the tool (`CLI_DEVICE_ID`) is
///    refused as a device ID that cannot be used ("The device ID is not a
///    lower-case UUID v4."). A field error is not a try: the book is not
///    called.
/// 4. to 9. `PairBook::request` with `paired_already` = `devices.json`
///    holds `device_id` (`DeviceStore::list`; a file that cannot be read:
///    `reject` `PAIR_REFUSED` "Pairing refused.", logged with the cause, and
///    no call of the book), `peer.address` as the peer,
///    `peer.machine`, and `PendingParts` from `host.registry.host_id()`,
///    `host.name` and the host key (`keys::host_key`). `peer.address` is
///    `None` (a carrier with no address, never the WebSocket of `ws.rs`):
///    `reject` `PAIR_REFUSED` "Pairing refused.", with no call of the book
///    (no try), and one `warn` line that says the request had no address.
///    `Refused`: that `reject` `PAIR_REFUSED`. `Kept`: the `pair_pending`,
///    then the signed `pair_result`, then close. `Waiting`: the
///    `pair_pending`, then the table of 4.4.
///
/// 4.4, while it waits: `ping` gets `pong`; `pair_cancel` goes to
/// `PairBook::cancel` with its ticket (true: one `info` line "pairing
/// canceled by the device" with the offer ID and the device ID, then the
/// outcome comes through the waiter; false: when an end of the offer came
/// first, its signed `pair_result` as below, else `Err` `BAD_FRAME`); any
/// other frame: `Err` `BAD_FRAME`; no frame for `PING_TIMEOUT`: close. When the
/// waiter gives `WaitEnd::Outcome`, the host sends `pair_result { outcome,
/// signature }` (the pair result input of 3.3 signed with the host key) and
/// closes; `WaitEnd::Replaced`: close with no message. `host.stopping`
/// turns true: close. A panic of a blocking step: close with no message,
/// logged.
///
/// `PairBook::disconnected` with the ticket is called by a drop guard (a
/// private struct whose `Drop` calls it) made right after the book answers
/// `Waiting`, and disarmed only by `WaitEnd::Replaced`. So every other end
/// clears `connected`: the carrier closes, a bad frame, the time, the engine
/// stops, and also a panic, an abort or a cancellation of this future (D75:
/// "Allow" never stores a device that no phone holds).
///
/// Every call of the book that takes its lock runs in
/// `tokio::task::spawn_blocking` (`pairing.rs`); the drop guard hands its
/// call to a blocking thread when a runtime is there (no await is possible
/// in `Drop`), and calls it in place when none is.
pub(crate) async fn serve<R: CarrierRx>(
    rx: &mut R,
    outbox: &Outbox,
    request: pb::PairRequest,
    peer: &PeerInfo,
    via: Via,
    host: &Host,
) -> Result<&'static str, EngineError> {
    // Step 2.
    if via == Via::Local {
        refuse(outbox, "Pair on the tailnet.").await;
        return Ok("rejected: pairing on the local socket");
    }
    // Step 3.
    let kind = match check_fields(&request) {
        Ok(kind) => kind,
        Err(message) => {
            refuse(outbox, &message).await;
            return Ok("rejected: a field of the pairing request");
        }
    };
    let Some(address) = peer.address else {
        tracing::warn!(peer = %peer.name, "a pairing request with no peer address is refused");
        refuse(outbox, REFUSED).await;
        return Ok("rejected: a pairing request with no peer address");
    };
    let ask = Ask {
        claim: Claim {
            device_id: request.device_id,
            public_key: request.public_key,
            client_nonce: request.client_nonce,
            proof: request.proof,
        },
        name: request.name,
        kind,
        machine: peer.machine.clone(),
        peer: address,
    };
    // Steps 4 to 9. The host key may be read from its file on first use,
    // `list` reads `devices.json`, and the book takes its lock: all of it
    // blocks.
    let (devices, registry, host_name) = (host.devices.clone(), host.registry.clone(), host.name.clone());
    let asked = ask.clone();
    let answer = match tokio::task::spawn_blocking(move || ask_book(&devices, &registry, host_name, &asked)).await {
        Ok(answer) => answer?,
        Err(cause) => return Ok(step_failed(&cause)),
    };
    match answer {
        Answer::Refused(message) => {
            refuse(outbox, &message).await;
            Ok("rejected: pairing refused")
        }
        Answer::Kept { pending, outcome } => {
            send(outbox, FromHost::PairPending(pending.clone())).await?;
            send_result(outbox, host, &ask.claim, &pending, outcome).await?;
            Ok("pairing outcome sent again")
        }
        Answer::Waiting { pending, wait, guard } => {
            send(outbox, FromHost::PairPending(pending.clone())).await?;
            wait_for_end(rx, outbox, host, &ask.claim, &pending, wait, guard).await
        }
    }
}

/// What the blocking step gives back to the connection.
enum Answer {
    Refused(String),
    Kept {
        pending: pb::PairPending,
        outcome: pb::PairOutcome,
    },
    Waiting {
        pending: pb::PairPending,
        wait: Waiter,
        guard: Guard,
    },
}

/// The blocking part of steps 4 to 9: the host key, step 6's lookup, and the
/// book. The guard is made here, right after `Waiting`, so that it exists
/// even when the future of the connection is dropped while it waits on this
/// step: the runtime then drops the result, and the guard with it.
fn ask_book(devices: &DeviceStore, registry: &Registry, host_name: String, ask: &Ask) -> Result<Answer, EngineError> {
    let host_key = keys::host_key(devices).map_err(|error| {
        tracing::error!(%error, "the host key cannot be loaded, a pairing request is refused");
        EngineError::new(ErrorCode::Internal, HOST_KEY_FAILED)
    })?;
    let parts = PendingParts {
        host_id: registry.host_id(),
        host_name,
        host_key: host_key.public_key(),
    };
    let paired_already = match devices.list() {
        Ok(entries) => entries.iter().any(|entry| entry.device_id == ask.claim.device_id),
        Err(error) => {
            // Step 6 cannot be answered: fail closed.
            tracing::error!(%error, "the device file cannot be read, a pairing request is refused");
            return Ok(Answer::Refused(REFUSED.into()));
        }
    };
    let book = devices.pair_book();
    let answer = match book.request(book.now(), ask, paired_already, &parts, registry) {
        AskAnswer::Refused { message } => Answer::Refused(message),
        AskAnswer::Kept { pending, outcome } => Answer::Kept { pending, outcome },
        AskAnswer::Waiting { pending, ticket, wait } => Answer::Waiting {
            pending,
            wait,
            guard: Guard {
                devices: devices.clone(),
                registry: registry.clone(),
                ticket,
                armed: true,
            },
        },
    };
    #[cfg(test)]
    tests::fault_after_book(&ask.name);
    Ok(answer)
}

/// The log line and the reason of a blocking step that did not finish. Its
/// panic text stays out of the log and away from the peer: it may hold
/// anything.
fn step_failed(cause: &tokio::task::JoinError) -> &'static str {
    tracing::error!(panicked = cause.is_panic(), "{STEP_FAILED}, the connection closes");
    STEP_FAILED
}

/// Tells the book that the connection of `ticket` went away, by whatever
/// path it ends (4.4), unless a redial took its place.
struct Guard {
    devices: DeviceStore,
    registry: Registry,
    ticket: u64,
    armed: bool,
}

impl Drop for Guard {
    fn drop(&mut self) {
        if !self.armed {
            return;
        }
        let (devices, registry, ticket) = (self.devices.clone(), self.registry.clone(), self.ticket);
        let tell = move || {
            let book = devices.pair_book();
            book.disconnected(book.now(), ticket, &registry);
        };
        // The lock of the book may wait on "Allow", which holds it across the
        // file lock and the write of `devices.json`: never on an async worker.
        match tokio::runtime::Handle::try_current() {
            Ok(runtime) => drop(runtime.spawn_blocking(tell)),
            Err(_) => tell(),
        }
    }
}

/// The table of 4.4 for the connection of the asker, until it ends.
async fn wait_for_end<R: CarrierRx>(
    rx: &mut R,
    outbox: &Outbox,
    host: &Host,
    claim: &Claim,
    pending: &pb::PairPending,
    mut wait: Waiter,
    mut guard: Guard,
) -> Result<&'static str, EngineError> {
    let mut stopping = host.stopping.clone();
    if *stopping.borrow_and_update() {
        return Ok("the engine stops");
    }
    // Only a frame of the asker moves the deadline.
    let mut deadline = Instant::now() + PING_TIMEOUT;
    loop {
        let frame = tokio::select! {
            // The end of the offer wins over a frame that came at the same time.
            biased;
            end = &mut wait => return ended(end.ok(), outbox, host, claim, pending, &mut guard).await,
            changed = stopping.changed() => {
                if changed.is_err() || *stopping.borrow_and_update() {
                    return Ok("the engine stops");
                }
                continue;
            }
            () = tokio::time::sleep_until(deadline) => return Ok("no frame from the asker for the ping timeout"),
            received = rx.recv() => match received {
                Ok(None) => return Ok("closed by the client"),
                Ok(Some(frame)) => frame,
                Err(CarrierError::BadFrame(cause)) => return Err(bad_frame(cause)),
                Err(error) => {
                    tracing::info!(%error, "the carrier of a waiting asker failed");
                    return Ok("the carrier failed");
                }
            },
        };
        deadline = Instant::now() + PING_TIMEOUT;
        match decode_client(&frame).map_err(bad_frame)? {
            ClientFrame::Message(pb::ClientMessage {
                body: Some(FromClient::Ping(ping)),
            }) => {
                let pong = pb::Pong {
                    nonce: ping.nonce,
                    host_time_ms: now_ms(),
                };
                send(outbox, FromHost::Pong(pong)).await?;
            }
            ClientFrame::Message(pb::ClientMessage {
                body: Some(FromClient::PairCancel(cancel)),
            }) => {
                let (devices, registry, ticket) = (host.devices.clone(), host.registry.clone(), guard.ticket);
                let device_id = claim.device_id.clone();
                let step = tokio::task::spawn_blocking(move || {
                    let offer_id = offer_of(&registry, &device_id);
                    let book = devices.pair_book();
                    (book.cancel(book.now(), ticket, &cancel.proof, &registry), offer_id)
                })
                .await;
                let (canceled, offer_id) = match step {
                    Ok(answer) => answer,
                    Err(cause) => return Ok(step_failed(&cause)),
                };
                if !canceled {
                    // An end that came first woke the waiter before `cancel`
                    // returned (the book wakes it before it answers): the
                    // phone gets that signed outcome, never a bad frame.
                    return match wait.try_recv() {
                        Ok(end) => ended(Some(end), outbox, host, claim, pending, &mut guard).await,
                        Err(TryRecvError::Closed) => ended(None, outbox, host, claim, pending, &mut guard).await,
                        Err(TryRecvError::Empty) => Err(bad_frame("a pair_cancel whose proof does not verify")),
                    };
                }
                tracing::info!(offer_id, device_id = %claim.device_id, "pairing canceled by the device");
                // The outcome comes through the waiter.
            }
            _ => return Err(bad_frame("only ping and pair_cancel while the asker waits")),
        }
    }
}

/// The end of the wait: `None` when the book forgot the offer.
async fn ended(
    end: Option<WaitEnd>,
    outbox: &Outbox,
    host: &Host,
    claim: &Claim,
    pending: &pb::PairPending,
    guard: &mut Guard,
) -> Result<&'static str, EngineError> {
    match end {
        Some(WaitEnd::Outcome(outcome)) => {
            send_result(outbox, host, claim, pending, outcome).await?;
            Ok("pairing outcome sent")
        }
        Some(WaitEnd::Replaced) => {
            guard.armed = false;
            Ok("a redial of the asker took the place of this connection")
        }
        None => Ok("the pairing book forgot the offer"),
    }
}

/// The offer ID of the live offer whose asker is `device_id`, for the log.
/// `publish` with no change reads the part of the snapshot that holds the
/// offer, with no copy of the terminals.
fn offer_of(registry: &Registry, device_id: &str) -> String {
    let mut offer_id = String::new();
    registry.publish(|snapshot| {
        if let Some(offer) = &snapshot.pair_offer
            && offer.asker.as_ref().is_some_and(|asker| asker.device_id == device_id)
        {
            offer_id.clone_from(&offer.offer_id);
        }
        None
    });
    offer_id
}

/// Sends `pair_result { outcome, signature }`: the pair result input of 3.3
/// for this claim and `pending`, signed with the host key (4.4).
async fn send_result(
    outbox: &Outbox,
    host: &Host,
    claim: &Claim,
    pending: &pb::PairPending,
    outcome: pb::PairOutcome,
) -> Result<(), EngineError> {
    // `ask_book` loaded the key, so this only reads the slot.
    let host_key = keys::host_key(&host.devices).map_err(|error| {
        tracing::error!(%error, "the host key cannot be loaded, a pairing result is not sent");
        EngineError::new(ErrorCode::Internal, HOST_KEY_FAILED)
    })?;
    let input = keys::result_input(
        &pending.host_id,
        &claim.device_id,
        &claim.public_key,
        &claim.client_nonce,
        &pending.host_nonce,
        outcome as i32,
    )
    .map_err(|cause| EngineError::internal("the pairing result", cause))?;
    let result = pb::PairResult {
        outcome: outcome as i32,
        signature: host_key.sign(&input)?.to_vec(),
    };
    send(outbox, FromHost::PairResult(result)).await
}

/// Sends `reject` `PAIR_REFUSED` with `message`. The connection ends after
/// it in every case, so a send that fails is only logged.
async fn refuse(outbox: &Outbox, message: &str) {
    let reject = pb::Reject {
        code: RejectCode::PairRefused as i32,
        message: message.into(),
        ..Default::default()
    };
    if let Err(error) = send(outbox, FromHost::Reject(reject)).await {
        tracing::info!(%error, "the reject of a pairing request could not be sent");
    }
}

/// 4.3 step 3: the kind when every field passes, else the message that
/// names the first field that fails, in the order of that step.
fn check_fields(request: &pb::PairRequest) -> Result<pb::DeviceKind, String> {
    // The ID of the tool is no ID that a device can pair with.
    if !is_valid_id(&request.device_id) || request.device_id == CLI_DEVICE_ID {
        return Err("The device ID is not a lower-case UUID v4.".into());
    }
    check_device_name(&request.name)?;
    let kind = match pb::DeviceKind::try_from(request.kind) {
        Ok(kind @ (pb::DeviceKind::Phone | pb::DeviceKind::Mac)) => kind,
        _ => return Err("The kind is not known.".into()),
    };
    if !keys::is_valid_public_key(&request.public_key) {
        return Err("The public key is not a P-256 key.".into());
    }
    if request.client_nonce.len() != AUTH_NONCE_BYTES {
        return Err(format!("The nonce is not {AUTH_NONCE_BYTES} bytes."));
    }
    if request.proof.len() != PAIR_PROOF_BYTES {
        return Err(format!("The proof is not {PAIR_PROOF_BYTES} bytes."));
    }
    Ok(kind)
}

fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| u64::try_from(d.as_millis()).unwrap_or(u64::MAX))
        .unwrap_or(0)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::net::IpAddr;
    use std::os::unix::fs::PermissionsExt;
    use std::sync::Arc;
    use std::sync::atomic::{AtomicU64, Ordering};
    use std::time::Duration;

    use bytes::Bytes;
    use pitwall_core::Paths;
    use pitwall_core::limits::DEVICE_NAME_MAX;
    use pitwall_protocol::ids::new_id;
    use pitwall_protocol::message::{HostFrame, decode_host, encode_client};
    use pitwall_term::registry::RegistryOptions;
    use ring::rand::SystemRandom;
    use ring::signature::{ECDSA_P256_SHA256_FIXED_SIGNING, EcdsaKeyPair, KeyPair};
    use tokio::sync::{mpsc, watch};

    use crate::pairing::NewOffer;

    /// A name that makes `ask_book` panic right after the book answered.
    const FAULT_NAME: &str = "fault after the book";

    /// The fault of `e715_panic_of_the_blocking_step`.
    pub(super) fn fault_after_book(name: &str) {
        if name == FAULT_NAME {
            panic!("a fault of the test");
        }
    }

    const PATIENCE: Duration = Duration::from_secs(10);

    fn public_key() -> Vec<u8> {
        let rng = SystemRandom::new();
        let pkcs8 = EcdsaKeyPair::generate_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, &rng).expect("a key");
        let pair = EcdsaKeyPair::from_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, pkcs8.as_ref(), &rng).expect("parses");
        pair.public_key().as_ref().to_vec()
    }

    fn good() -> pb::PairRequest {
        pb::PairRequest {
            protocol: 2,
            protocol_min: 2,
            device_id: new_id(),
            name: "Phone".into(),
            kind: pb::DeviceKind::Phone as i32,
            public_key: public_key(),
            client_nonce: vec![1; AUTH_NONCE_BYTES],
            proof: vec![2; PAIR_PROOF_BYTES],
            ..Default::default()
        }
    }

    /// A phone that knows how to make its proofs.
    struct Phone {
        device_id: String,
        name: String,
        public_key: Vec<u8>,
        client_nonce: Vec<u8>,
    }

    impl Phone {
        fn new(name: &str) -> Phone {
            Phone {
                device_id: new_id(),
                name: name.into(),
                public_key: public_key(),
                client_nonce: keys::nonce().to_vec(),
            }
        }

        fn request(&self, code: &str) -> pb::PairRequest {
            let kind = pb::DeviceKind::Phone as i32;
            let input = keys::request_input(&self.device_id, kind, &self.public_key, &self.client_nonce, &self.name).expect("an input");
            pb::PairRequest {
                protocol: 2,
                protocol_min: 2,
                device_id: self.device_id.clone(),
                name: self.name.clone(),
                kind,
                public_key: self.public_key.clone(),
                client_nonce: self.client_nonce.clone(),
                proof: keys::hmac(&keys::pair_key(code), &input).to_vec(),
                ..Default::default()
            }
        }

        fn cancel_proof(&self, code: &str, pending: &pb::PairPending) -> Vec<u8> {
            let input = keys::cancel_input(&pending.host_id, &self.device_id, &self.client_nonce, &pending.host_nonce).expect("an input");
            keys::hmac(&keys::pair_key(code), &input).to_vec()
        }

        fn result_holds(&self, host_key: &[u8], pending: &pb::PairPending, result: &pb::PairResult) -> bool {
            let input = keys::result_input(
                &pending.host_id,
                &self.device_id,
                &self.public_key,
                &self.client_nonce,
                &pending.host_nonce,
                result.outcome,
            )
            .expect("an input");
            keys::verify(host_key, &input, &result.signature)
        }
    }

    struct ChanRx(mpsc::Receiver<Bytes>);

    impl CarrierRx for ChanRx {
        async fn recv(&mut self) -> Result<Option<Bytes>, CarrierError> {
            Ok(self.0.recv().await)
        }
    }

    /// A host with no listener: each connection is `serve` on channels.
    struct Wire {
        dir: tempfile::TempDir,
        host: Host,
        _stop: watch::Sender<bool>,
    }

    impl Wire {
        async fn new() -> Wire {
            let dir = tempfile::Builder::new().prefix("pw715u").tempdir_in("/tmp").expect("temp dir");
            let mut options = RegistryOptions::new(Paths::new(dir.path()));
            options.shell = vec!["/bin/sh".into()];
            let registry = Registry::load(options).await.expect("the registry loads");
            let state = dir.path().join("state");
            std::fs::create_dir_all(&state).expect("state");
            std::fs::set_permissions(&state, std::fs::Permissions::from_mode(0o700)).expect("mode");
            let devices = DeviceStore::open(&state.join("devices.json")).expect("store");
            devices.pair_book().set_addresses(vec!["100.64.0.1:7433".parse().expect("v4")]);
            let (stop, stopping) = watch::channel(false);
            let host = Host {
                name: "Mac".into(),
                build: "test".into(),
                devices,
                registry,
                stopping,
            };
            Wire { dir, host, _stop: stop }
        }

        fn state(&self) -> std::path::PathBuf {
            self.dir.path().join("state")
        }

        fn book(&self) -> &crate::pairing::PairBook {
            self.host.devices.pair_book()
        }

        fn begin(&self) -> NewOffer {
            self.book().begin(self.book().now(), "test", &self.host.registry)
        }

        /// The clock of the book, moved by the test.
        fn fixed_clock(&self) -> Arc<AtomicU64> {
            let time = Arc::new(AtomicU64::new(1_800_000_000_000));
            let read = time.clone();
            self.book().set_clock(Arc::new(move || read.load(Ordering::SeqCst)));
            time
        }

        fn host_key(&self) -> Vec<u8> {
            keys::host_key(&self.host.devices).expect("the host key").public_key()
        }

        fn asker(&self) -> Option<pb::PairAsker> {
            self.host.registry.subscribe_host().snapshot.pair_offer.and_then(|o| o.asker)
        }

        fn connect(&self, request: pb::PairRequest, address: Option<&str>) -> Conn {
            let (to_host, rx) = mpsc::channel(16);
            let (outbox, from_host) = mpsc::channel(16);
            let peer = PeerInfo {
                name: "test peer".into(),
                address: address.map(|a| a.parse::<IpAddr>().expect("an IP")),
                machine: "marcs-iphone".into(),
            };
            let host = self.host.clone();
            let task = tokio::spawn(async move {
                let mut rx = ChanRx(rx);
                serve(&mut rx, &outbox, request, &peer, Via::Tailnet, &host).await
            });
            Conn { to_host, from_host, task }
        }
    }

    struct Conn {
        to_host: mpsc::Sender<Bytes>,
        from_host: mpsc::Receiver<Bytes>,
        task: tokio::task::JoinHandle<Result<&'static str, EngineError>>,
    }

    impl Conn {
        async fn send(&self, body: FromClient) {
            let frame = encode_client(&pb::ClientMessage { body: Some(body) }).expect("a frame");
            self.to_host.send(Bytes::from(frame)).await.expect("the host reads");
        }

        /// The next message of the host; `None` when the host closed.
        async fn message(&mut self) -> Option<FromHost> {
            let frame = tokio::time::timeout(PATIENCE, self.from_host.recv()).await.expect("in time")?;
            match decode_host(&frame).expect("a host frame") {
                HostFrame::Message(message) => message.body,
                _ => panic!("not a message"),
            }
        }

        async fn end(self) -> Result<&'static str, EngineError> {
            tokio::time::timeout(PATIENCE, self.task).await.expect("in time").expect("no panic")
        }
    }

    fn pending_of(message: Option<FromHost>) -> pb::PairPending {
        match message {
            Some(FromHost::PairPending(pending)) => pending,
            other => panic!("not a pair_pending: {other:?}"),
        }
    }

    fn result_of(message: Option<FromHost>) -> pb::PairResult {
        match message {
            Some(FromHost::PairResult(result)) => result,
            other => panic!("not a pair_result: {other:?}"),
        }
    }

    fn reject_of(message: Option<FromHost>) -> String {
        match message {
            Some(FromHost::Reject(reject)) => {
                assert_eq!(reject.code, RejectCode::PairRefused as i32);
                reject.message
            }
            other => panic!("not a reject: {other:?}"),
        }
    }

    async fn until(what: &str, holds: impl Fn() -> bool) {
        for _ in 0..500 {
            if holds() {
                return;
            }
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
        panic!("never: {what}");
    }

    /// The log of this thread, with the level of each line.
    #[derive(Clone, Default)]
    struct Capture(Arc<std::sync::Mutex<String>>);

    struct Line(String);

    impl tracing::field::Visit for Line {
        fn record_debug(&mut self, field: &tracing::field::Field, value: &dyn std::fmt::Debug) {
            self.0.push_str(&format!(" {}={:?}", field.name(), value));
        }
    }

    impl tracing::Subscriber for Capture {
        fn enabled(&self, _: &tracing::Metadata<'_>) -> bool {
            true
        }
        fn new_span(&self, _: &tracing::span::Attributes<'_>) -> tracing::span::Id {
            tracing::span::Id::from_u64(1)
        }
        fn record(&self, _: &tracing::span::Id, _: &tracing::span::Record<'_>) {}
        fn record_follows_from(&self, _: &tracing::span::Id, _: &tracing::span::Id) {}
        fn event(&self, event: &tracing::Event<'_>) {
            let mut line = Line(event.metadata().level().to_string());
            event.record(&mut line);
            self.0.lock().unwrap_or_else(|p| p.into_inner()).push_str(&(line.0 + "\n"));
        }
        fn enter(&self, _: &tracing::span::Id) {}
        fn exit(&self, _: &tracing::span::Id) {}
    }

    impl Capture {
        fn text(&self) -> String {
            self.0.lock().unwrap_or_else(|p| p.into_inner()).clone()
        }
    }

    fn ask_of(phone: &Phone, code: &str) -> Ask {
        let request = phone.request(code);
        Ask {
            claim: Claim {
                device_id: request.device_id,
                public_key: request.public_key,
                client_nonce: request.client_nonce,
                proof: request.proof,
            },
            name: request.name,
            kind: pb::DeviceKind::Phone,
            machine: String::new(),
            peer: "100.64.0.7".parse().expect("an IP"),
        }
    }

    #[test]
    fn e715_fields_pass_at_their_limits() {
        assert_eq!(check_fields(&good()), Ok(pb::DeviceKind::Phone));
        let mac = pb::PairRequest {
            kind: pb::DeviceKind::Mac as i32,
            name: "a".repeat(DEVICE_NAME_MAX),
            ..good()
        };
        assert_eq!(check_fields(&mac), Ok(pb::DeviceKind::Mac));
    }

    #[test]
    fn e715_each_field_one_past_its_limit() {
        let cases = [
            (
                pb::PairRequest {
                    device_id: String::new(),
                    ..good()
                },
                "The device ID is not a lower-case UUID v4.".to_string(),
            ),
            (
                pb::PairRequest {
                    name: "a".repeat(DEVICE_NAME_MAX + 1),
                    ..good()
                },
                format!("The name is longer than {DEVICE_NAME_MAX} characters."),
            ),
            (pb::PairRequest { kind: -1, ..good() }, "The kind is not known.".into()),
            (
                pb::PairRequest {
                    public_key: Vec::new(),
                    ..good()
                },
                "The public key is not a P-256 key.".into(),
            ),
            (
                pb::PairRequest {
                    client_nonce: vec![1; AUTH_NONCE_BYTES + 1],
                    ..good()
                },
                format!("The nonce is not {AUTH_NONCE_BYTES} bytes."),
            ),
            (
                pb::PairRequest {
                    proof: Vec::new(),
                    ..good()
                },
                format!("The proof is not {PAIR_PROOF_BYTES} bytes."),
            ),
        ];
        for (request, message) in cases {
            assert_eq!(check_fields(&request), Err(message));
        }
    }

    /// 4.3 step 3 checks the fields in its order: the name before the kind,
    /// the key before the nonce.
    #[test]
    fn e715_fields_in_the_order_of_the_step() {
        let empty_name_no_kind = pb::PairRequest {
            name: String::new(),
            kind: pb::DeviceKind::Unspecified as i32,
            ..good()
        };
        assert_eq!(check_fields(&empty_name_no_kind), Err("The name is empty.".into()));
        let mut short_key = good().public_key;
        short_key.truncate(64);
        let short_key_short_nonce = pb::PairRequest {
            public_key: short_key,
            client_nonce: vec![1; AUTH_NONCE_BYTES - 1],
            ..good()
        };
        assert_eq!(
            check_fields(&short_key_short_nonce),
            Err("The public key is not a P-256 key.".into())
        );
    }

    /// The ID of the tool is a field error, not a try.
    #[test]
    fn e715_tool_device_id_is_a_field_error() {
        let tool = pb::PairRequest {
            device_id: CLI_DEVICE_ID.into(),
            ..good()
        };
        assert_eq!(check_fields(&tool), Err("The device ID is not a lower-case UUID v4.".into()));
    }

    #[test]
    fn e715_name_rule_scalars() {
        assert_eq!(check_device_name("a\u{0}"), Err("The name can't hold U+0000.".into()));
        assert_eq!(check_device_name("\u{7F}"), Err("The name can't hold U+007F.".into()));
        assert_eq!(check_device_name("\u{E007F}"), Err("The name can't hold U+E007F.".into()));
        assert_eq!(check_device_name("a\u{200C}\u{200D}b"), Ok(()));
        assert_eq!(check_device_name("\u{A0}\u{1F600}"), Ok(()));
        // "host" alone is a name, not the answer of an empty clean name.
        assert_eq!(check_device_name("host"), Ok(()));
        assert_eq!(check_device_name(""), Err("The name is empty.".into()));
    }

    #[test]
    fn e715_messages_hold_no_field_value() {
        let request = pb::PairRequest {
            proof: vec![0xAB; PAIR_PROOF_BYTES + 1],
            ..good()
        };
        let message = check_fields(&request).expect_err("refused");
        assert!(!message.contains("ab") && !message.contains("AB"));
    }

    /// The guard tells the book on drop, on a blocking thread in a runtime,
    /// and not when disarmed.
    #[tokio::test]
    async fn e715_guard_clears_connected() {
        let wire = Wire::new().await;
        let offer = wire.begin();
        let ask = ask_of(&Phone::new("Phone"), &offer.code);
        let connected = || wire.asker().map(|a| a.connected);
        let guard = match ask_book(&wire.host.devices, &wire.host.registry, "Mac".into(), &ask).expect("an answer") {
            Answer::Waiting { guard, .. } => guard,
            _ => panic!("not waiting"),
        };
        assert_eq!(connected(), Some(true));
        drop(guard);
        until("the drop told the book", || connected() == Some(false)).await;
        let mut guard = match ask_book(&wire.host.devices, &wire.host.registry, "Mac".into(), &ask).expect("an answer") {
            Answer::Waiting { guard, .. } => guard,
            _ => panic!("not waiting"),
        };
        assert_eq!(connected(), Some(true), "a redial");
        guard.armed = false;
        drop(guard);
        tokio::time::sleep(Duration::from_millis(100)).await;
        assert_eq!(connected(), Some(true), "a disarmed guard tells nothing");
    }

    /// With no runtime, the guard tells the book in place.
    #[test]
    fn e715_guard_with_no_runtime() {
        let runtime = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .expect("a runtime");
        let (wire, guard) = runtime.block_on(async {
            let wire = Wire::new().await;
            let offer = wire.begin();
            let ask = ask_of(&Phone::new("Phone"), &offer.code);
            match ask_book(&wire.host.devices, &wire.host.registry, "Mac".into(), &ask).expect("an answer") {
                Answer::Waiting { guard, .. } => (wire, guard),
                _ => panic!("not waiting"),
            }
        });
        assert_eq!(wire.asker().map(|a| a.connected), Some(true));
        drop(guard);
        assert_eq!(wire.asker().map(|a| a.connected), Some(false), "told in place");
    }

    /// Finding 2: while "Allow" holds the lock of the book, the drop of the
    /// guard does not wait for it on the async thread.
    #[tokio::test(flavor = "current_thread")]
    async fn e715_guard_drop_does_not_wait_on_the_book() {
        let wire = Wire::new().await;
        let offer = wire.begin();
        let phone = Phone::new("Phone");
        let ask = ask_of(&phone, &offer.code);
        let guard = match ask_book(&wire.host.devices, &wire.host.registry, "Mac".into(), &ask).expect("an answer") {
            Answer::Waiting { guard, .. } => guard,
            _ => panic!("not waiting"),
        };
        let (held_tx, held) = std::sync::mpsc::channel::<()>();
        let (release, release_rx) = std::sync::mpsc::channel::<()>();
        let (devices, registry, offer_id) = (wire.host.devices.clone(), wire.host.registry.clone(), offer.offer_id.clone());
        let device_id = phone.device_id.clone();
        let allow = std::thread::spawn(move || {
            let book = devices.pair_book();
            book.allow(
                book.now(),
                &offer_id,
                &device_id,
                |_| {
                    let _ = held_tx.send(());
                    let _ = release_rx.recv();
                    Err(EngineError::new(ErrorCode::Internal, "the write of the test fails"))
                },
                &registry,
            )
        });
        held.recv_timeout(PATIENCE).expect("allow holds the book");
        // Released from another thread, so a drop that waits fails the test
        // and does not hang it.
        let releaser = std::thread::spawn(move || {
            std::thread::sleep(Duration::from_secs(1));
            let _ = release.send(());
        });
        let start = std::time::Instant::now();
        drop(guard);
        assert!(start.elapsed() < Duration::from_millis(500), "the drop waited on the book");
        releaser.join().expect("no panic");
        assert!(allow.join().expect("no panic").is_err(), "the write failed, the offer stays");
        until("the drop told the book", || wire.asker().map(|a| a.connected) == Some(false)).await;
    }

    /// Finding 1: a `pair_cancel` that meets an offer that just ran out gets
    /// the signed `EXPIRED`, not `BAD_FRAME`.
    #[tokio::test]
    async fn e715_cancel_at_expiry_gets_the_result() {
        let wire = Wire::new().await;
        let clock = wire.fixed_clock();
        let offer = wire.begin();
        let phone = Phone::new("Phone");
        let mut conn = wire.connect(phone.request(&offer.code), Some("100.64.0.7"));
        let pending = pending_of(conn.message().await);
        clock.store(offer.expires_ms, Ordering::SeqCst);
        conn.send(FromClient::PairCancel(pb::PairCancel {
            proof: phone.cancel_proof(&offer.code, &pending),
        }))
        .await;
        let result = result_of(conn.message().await);
        assert_eq!(result.outcome, pb::PairOutcome::Expired as i32);
        assert!(phone.result_holds(&wire.host_key(), &pending, &result));
        assert!(conn.message().await.is_none(), "then the close");
        assert_eq!(conn.end().await.ok(), Some("pairing outcome sent"));
    }

    /// A wrong cancel with no end of the offer is still a bad frame.
    #[tokio::test]
    async fn e715_wrong_cancel_is_a_bad_frame() {
        let wire = Wire::new().await;
        let offer = wire.begin();
        let phone = Phone::new("Phone");
        let mut conn = wire.connect(phone.request(&offer.code), Some("100.64.0.7"));
        pending_of(conn.message().await);
        conn.send(FromClient::PairCancel(pb::PairCancel {
            proof: vec![0; PAIR_PROOF_BYTES],
        }))
        .await;
        assert!(conn.message().await.is_none());
        let error = conn.end().await.expect_err("a goodbye");
        assert_eq!(error.code, ErrorCode::BadFrame);
        until("not connected", || wire.asker().map(|a| a.connected) == Some(false)).await;
    }

    /// The kept path sends the kept outcome: after "Deny", each redial gets
    /// the same `pair_pending` and a signed `DENIED`.
    #[tokio::test]
    async fn e715_redial_after_deny_gets_denied() {
        let wire = Wire::new().await;
        let offer = wire.begin();
        let phone = Phone::new("Phone");
        let mut conn = wire.connect(phone.request(&offer.code), Some("100.64.0.7"));
        let pending = pending_of(conn.message().await);
        let book = wire.book();
        book.deny(book.now(), &offer.offer_id, &phone.device_id, &wire.host.registry)
            .expect("denied");
        let result = result_of(conn.message().await);
        assert_eq!(result.outcome, pb::PairOutcome::Denied as i32);
        for _ in 0..2 {
            let mut redial = wire.connect(phone.request(&offer.code), Some("100.64.0.7"));
            let again = pending_of(redial.message().await);
            assert_eq!(
                pb::PairPending { host_time_ms: 0, ..again },
                pb::PairPending {
                    host_time_ms: 0,
                    ..pending.clone()
                }
            );
            let result = result_of(redial.message().await);
            assert_eq!(result.outcome, pb::PairOutcome::Denied as i32);
            assert!(phone.result_holds(&wire.host_key(), &pending, &result));
            assert!(redial.message().await.is_none());
        }
    }

    /// Section B of the check: the proof binds the device ID and the nonce.
    #[tokio::test]
    async fn e715_proof_binds_device_id_and_nonce() {
        let wire = Wire::new().await;
        let offer = wire.begin();
        let phone = Phone::new("Phone");
        let good = phone.request(&offer.code);
        let changed = [
            pb::PairRequest {
                device_id: new_id(),
                ..good.clone()
            },
            pb::PairRequest {
                client_nonce: keys::nonce().to_vec(),
                ..good.clone()
            },
        ];
        for (request, address) in changed.into_iter().zip(["100.64.0.7", "100.64.0.8"]) {
            let mut conn = wire.connect(request, Some(address));
            assert_eq!(reject_of(conn.message().await), REFUSED);
            assert!(conn.message().await.is_none());
            assert!(wire.asker().is_none(), "no asker");
        }
        let mut conn = wire.connect(good, Some("100.64.0.9"));
        pending_of(conn.message().await);
    }

    /// Item 3: a panic of the blocking step closes with no message, and the
    /// asker that the book made is not left connected.
    #[tokio::test]
    async fn e715_panic_of_the_blocking_step() {
        let wire = Wire::new().await;
        let offer = wire.begin();
        let phone = Phone::new(FAULT_NAME);
        let mut conn = wire.connect(phone.request(&offer.code), Some("100.64.0.7"));
        assert!(conn.message().await.is_none(), "the peer gets nothing");
        assert_eq!(conn.end().await.ok(), Some(STEP_FAILED));
        until("not connected", || wire.asker().map(|a| a.connected) == Some(false)).await;
    }

    /// Item 6: step 6 cannot be answered: refused, logged, no asker.
    #[tokio::test(flavor = "current_thread")]
    async fn e715_unreadable_devices_file_refuses() {
        let wire = Wire::new().await;
        let offer = wire.begin();
        std::fs::write(wire.state().join("devices.json"), "not json").expect("a broken file");
        let phone = Phone::new("Phone");
        let mut conn = wire.connect(phone.request(&offer.code), Some("100.64.0.7"));
        assert_eq!(reject_of(conn.message().await), REFUSED);
        assert!(conn.message().await.is_none());
        assert!(wire.asker().is_none(), "no asker");
        let log = Capture::default();
        let _guard = tracing::subscriber::set_default(log.clone());
        let answer = ask_book(&wire.host.devices, &wire.host.registry, "Mac".into(), &ask_of(&phone, &offer.code));
        assert!(matches!(answer, Ok(Answer::Refused(ref message)) if message == REFUSED));
        let text = log.text();
        assert!(
            text.lines()
                .any(|l| l.starts_with("ERROR") && l.contains("the device file cannot be read") && l.contains("parse")),
            "{text}"
        );
        assert!(!text.contains(&offer.code), "{text}");
        assert!(wire.asker().is_none(), "no asker");
    }

    /// A host key that does not load: `goodbye` `INTERNAL` with a fixed
    /// text, the cause in the log only, no key bytes, no asker.
    #[tokio::test(flavor = "current_thread")]
    async fn e715_host_key_that_does_not_load() {
        let wire = Wire::new().await;
        let offer = wire.begin();
        let secret = b"KEYBYTES-0123456789";
        std::fs::write(keys::key_file(&wire.state()), secret).expect("a broken key file");
        let phone = Phone::new("Phone");
        let mut conn = wire.connect(phone.request(&offer.code), Some("100.64.0.7"));
        assert!(conn.message().await.is_none());
        let error = conn.end().await.expect_err("a goodbye");
        assert_eq!((error.code, error.message.as_str()), (ErrorCode::Internal, HOST_KEY_FAILED));
        assert!(wire.asker().is_none(), "no asker");
        let log = Capture::default();
        let _guard = tracing::subscriber::set_default(log.clone());
        let answer = ask_book(&wire.host.devices, &wire.host.registry, "Mac".into(), &ask_of(&phone, &offer.code));
        assert!(matches!(answer, Err(ref e) if e.message == HOST_KEY_FAILED));
        let text = log.text();
        assert!(
            text.lines()
                .any(|l| l.starts_with("ERROR") && l.contains("the host key cannot be loaded")),
            "{text}"
        );
        assert!(!text.contains("KEYBYTES") && !text.contains(&hex::encode(secret)), "{text}");
        assert!(wire.asker().is_none(), "no asker");
    }

    /// A request with no peer address: one `warn` line, no code in the log.
    #[tokio::test(flavor = "current_thread")]
    async fn e715_no_address_warns_once() {
        let log = Capture::default();
        let _guard = tracing::subscriber::set_default(log.clone());
        let wire = Wire::new().await;
        let offer = wire.begin();
        let mut conn = wire.connect(Phone::new("Phone").request(&offer.code), None);
        assert_eq!(reject_of(conn.message().await), REFUSED);
        assert!(conn.message().await.is_none());
        conn.end().await.expect("no goodbye");
        let text = log.text();
        let lines: Vec<&str> = text.lines().filter(|l| l.contains("no peer address")).collect();
        assert_eq!(lines.len(), 1, "{text}");
        assert!(lines[0].starts_with("WARN"), "{text}");
        assert!(!text.contains(&offer.code), "{text}");
    }
}
