//! Cards E7 and E8 (lead). One connection of a client, on any carrier:
//! the handshake, the pings, the subscriptions and the commands.
//! CONTRACTS.md section 4.

use std::collections::{HashMap, HashSet};
use std::net::IpAddr;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use bastion_core::{EngineError, limits};
use bastion_protocol::commands::Answerer;
use bastion_protocol::frame;
use bastion_protocol::ids::StreamName;
use bastion_protocol::message::{ClientFrame, decode_client, encode_host};
use bastion_protocol::pb::client_message::Body as FromClient;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::host_message::Body as FromHost;
use bastion_protocol::pb::{self, ErrorCode};
use bastion_term::registry::{Caller, Registry, TalkEvents, TalkInput, TalkLetGo, TalkOut};
use bastion_term::resume;
use bastion_term::session::TerminalSession;
use bytes::Bytes;
use futures_util::FutureExt;
use tokio::sync::{broadcast, mpsc, oneshot, watch};
use tokio::task::JoinHandle;

use crate::carrier::{CarrierError, CarrierRx, CarrierTx};
use crate::devices::{CLI_DEVICE_ID, DeviceCheck, DeviceStore};
use crate::keyed::{self, KeyedEnd};
use crate::version::{self, Choice, HostNumbers};
use crate::{pair_answer, pair_wire};

/// What every connection of one engine shares.
#[derive(Clone)]
pub struct Host {
    /// Name of the host for people.
    pub name: String,
    /// The build string of this engine. A client of another build is taken,
    /// with a line in the log (CONTRACTS-7.md 2.1 rule 2).
    pub build: String,
    pub devices: DeviceStore,
    pub registry: Registry,
    /// Turns true when the engine stops. Each connection then says goodbye.
    pub stopping: watch::Receiver<bool>,
}

/// The carrier of a connection. Some rules differ.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Via {
    /// The local socket.
    Local,
    /// The WebSocket on the tailnet. The device `cli` is refused here.
    Tailnet,
}

/// The subscriptions of one connection.
#[derive(Default)]
struct Subscriptions {
    live: HashMap<u16, Subscription>,
    /// Every handle that this connection ever used. A handle is used one
    /// time, so that late frames of an old subscription cannot be taken for
    /// frames of a new one (CONTRACTS.md section 6.2).
    used: HashSet<u16>,
    /// Input came for a handle with no terminal subscription, and the log
    /// has its line about it.
    stray_input: bool,
}

/// Frames that wait for the carrier. A sender that waits here slows only its
/// own connection.
pub(crate) type Outbox = mpsc::Sender<Bytes>;

/// Who is at the other end of a connection, as the carrier knows it.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct PeerInfo {
    /// Names the peer in the log.
    pub name: String,
    /// The IP address of the peer on the WebSocket. `None` on the local
    /// socket. The tries of a pairing count for each address (CONTRACTS-7.md
    /// 4.3 step 8).
    pub address: Option<IpAddr>,
    /// The Tailscale name of the machine of the peer
    /// (`PeerIdentity::machine_name`); empty when not known (CONTRACTS-7.md
    /// 4.3 step 9).
    pub machine: String,
}

struct Subscription {
    task: JoinHandle<()>,
    /// Set for a `term:` stream: where input of this handle goes.
    session: Option<TerminalSession>,
    /// Set for a `talk:` stream: where `talk_audio` of this handle goes.
    talk: Option<TalkLink>,
}

/// The connection's hold on a talk that runs in the upper engine
/// (CONTRACTS-11.md 3.1). The talk owns its end; this says why the
/// connection let go: `unsubscribe` is Stop, the end of the connection is a
/// lost phone, or the engine stopping. After `unsubscribe` the phone gets no
/// `ended`: it took Stop as the end.
struct TalkLink {
    mic: mpsc::Sender<Vec<u8>>,
    let_go: oneshot::Sender<TalkLetGo>,
}

impl Subscription {
    /// Ends the subscription; a talk learns why before its handle goes.
    fn end(self, why: Option<TalkLetGo>) {
        if let (Some(talk), Some(why)) = (self.talk, why) {
            let _ = talk.let_go.send(why);
        }
        self.task.abort();
    }
}

/// Serves one connection until it ends: waits for `hello`, answers `welcome`
/// or `reject`, then handles pings, subscribes, commands and input frames.
/// `peer` names the other side in the log. It is `serve_from` with no address
/// and an empty machine name.
pub async fn serve<R: CarrierRx, T: CarrierTx>(rx: R, tx: T, peer: String, via: Via, host: Host) {
    let peer = PeerInfo {
        name: peer,
        address: None,
        machine: String::new(),
    };
    serve_from(rx, tx, peer, via, host).await
}

/// `serve`, with what the carrier knows of the peer: its address and its
/// machine name (CONTRACTS-7.md 15.2). A first frame `pair_request` goes to
/// `pair_wire.rs`, a keyed `hello` to `keyed.rs` (CONTRACTS-7.md 4.3, 3.2).
pub async fn serve_from<R: CarrierRx, T: CarrierTx>(mut rx: R, tx: T, peer_info: PeerInfo, via: Via, host: Host) {
    let opened = tokio::time::Instant::now();
    let peer = peer_info.name.clone();
    let (outbox, queue) = mpsc::channel::<Bytes>(64);
    let mut writer = tokio::spawn(write_loop(tx, queue));
    let mut subscriptions = Subscriptions::default();
    // Commands run one at a time, in the order of their arrival, in a task of
    // their own: a slow command holds up neither the pings nor the order.
    let (commands, waiting) = mpsc::channel::<pb::Command>(COMMAND_QUEUE);
    // The caller and the version of the connection are known after a good
    // `hello`; no command comes before it.
    let (caller_tx, caller_rx) = oneshot::channel::<(Caller, u32)>();
    tokio::spawn(command_loop(host.clone(), caller_rx, waiting, outbox.downgrade()));

    let start = Start {
        opened,
        peer: &peer_info,
        via,
    };
    let end = run(&mut rx, &outbox, &commands, start, host, &mut subscriptions, caller_tx).await;
    // A talk of this connection ends with it: as `engine_stopped` when the
    // engine stops, else the phone is lost (CONTRACTS-11.md 3.5).
    let engine_stops = matches!(&end, Err(error) if error.code == ErrorCode::ShuttingDown);
    for (_, subscription) in subscriptions.live.drain() {
        subscription.end(engine_stops.then_some(TalkLetGo::EngineStopped));
    }
    // The commands that wait still run, but nobody waits for their results.
    drop(commands);
    match end {
        Ok(reason) => tracing::info!(peer, reason, "connection closed"),
        Err(error) => {
            tracing::info!(peer, %error, "connection closed by the host");
            let goodbye = FromHost::Goodbye(pb::Goodbye {
                error: Some(error.to_pb()),
            });
            // A peer that does not read keeps the queue full. It gets no goodbye.
            let _ = tokio::time::timeout(LAST_WORDS, send(&outbox, goodbye)).await;
        }
    }
    // The writer sends what is still in the queue, then closes the carrier.
    // A peer that does not read is cut off: dropping the carrier closes it.
    drop(outbox);
    if tokio::time::timeout(LAST_WORDS, &mut writer).await.is_err() {
        writer.abort();
        tracing::info!(peer, "the peer did not read, the connection is cut");
    }
}

/// How long the end of a connection waits for a peer that does not read.
pub(crate) const LAST_WORDS: Duration = Duration::from_secs(2);

/// How many commands of one connection may wait for the one that runs.
const COMMAND_QUEUE: usize = 256;

/// How a connection began: when, from whom, on which carrier.
struct Start<'a> {
    /// The open of the carrier: `HANDSHAKE_TIMEOUT` counts from here.
    opened: tokio::time::Instant,
    peer: &'a PeerInfo,
    via: Via,
}

/// The number of the next connection after a good `hello` (`Caller.connection`).
static NEXT_CONNECTION: AtomicU64 = AtomicU64::new(1);

async fn write_loop<T: CarrierTx>(mut tx: T, mut queue: mpsc::Receiver<Bytes>) {
    while let Some(frame) = queue.recv().await {
        // A peer that takes no frame for the time of the ping timeout does
        // not read any more. Ending here closes the queue, and that ends the
        // connection, also when its loop waits for room in the queue.
        match tokio::time::timeout(limits::PING_TIMEOUT, tx.send(frame)).await {
            Ok(Ok(())) => {}
            Ok(Err(_)) | Err(_) => break,
        }
    }
    let _ = tokio::time::timeout(LAST_WORDS, tx.close()).await;
}

/// Runs the commands of one connection in the order of their arrival. At
/// the end, the upper engine learns that the connection is gone.
async fn command_loop(
    host: Host,
    caller: oneshot::Receiver<(Caller, u32)>,
    mut waiting: mpsc::Receiver<pb::Command>,
    outbox: mpsc::WeakSender<Bytes>,
) {
    // No good `hello`: the connection never took a command.
    let Ok((caller, version)) = caller.await else { return };
    let local = caller.local;
    while let Some(command) = waiting.recv().await {
        if let Err(error) = version::check_command(version, &command) {
            let refused = pb::CommandResult {
                command_id: command.command_id,
                result: Some(pb::command_result::Result::Error(error.to_pb())),
            };
            send_result(&outbox, refused, version).await;
            continue;
        }
        // Part 20 (CONTRACTS-8.md 20.1): only the connections know which
        // device is connected from where. A test runs beside.
        if matches!(command.body, Some(Body::ReadTailnet(_) | Body::TestLink(_))) {
            let (links, devices, outbox, caller) = (host.devices.links().clone(), host.devices.clone(), outbox.clone(), caller.clone());
            tokio::spawn(async move {
                let result = links.execute(command, &caller, &devices).await;
                send_result(&outbox, result, version).await;
            });
            continue;
        }
        // The commands of an approver run here, before the upper engine
        // (CONTRACTS-7.md 8.1).
        if command
            .body
            .as_ref()
            .map(Body::rule)
            .is_some_and(|rule| rule.answerer == Answerer::Connection)
        {
            let command_id = command.command_id.clone();
            let result = match guarded(pair_answer::execute(command, &caller, &host.name, &host.devices, &host.registry)).await {
                Ok(result) => result,
                Err(cause) => pb::CommandResult {
                    command_id,
                    result: Some(pb::command_result::Result::Error(
                        EngineError::internal("this command failed", cause).to_pb(),
                    )),
                },
            };
            send_result(&outbox, result, version).await;
            continue;
        }
        let registry = &host.registry;
        // The commands of part 2 belong to the engine above the registry
        // (CONTRACTS-2.md section 5). One that may take long (a clone of
        // half an hour) runs beside the later commands of this connection.
        let result = match registry.upper().filter(|upper| upper.takes(&command, local)) {
            Some(upper) if upper.beside(&command) => {
                let (outbox, caller) = (outbox.clone(), caller.clone());
                tokio::spawn(async move {
                    let result = upper.execute_from(command, &caller).await;
                    send_result(&outbox, result, version).await;
                });
                continue;
            }
            Some(upper) => upper.execute_from(command, &caller).await,
            None => registry.execute(command).await,
        };
        send_result(&outbox, result, version).await;
    }
    if let Some(upper) = host.registry.upper() {
        upper.connection_closed(&caller);
    }
}

/// Sends the result of a command, as the version of the connection has it
/// (CONTRACTS-8.md 3.3). One that fits in no message frame is answered with
/// an error for that command: a client must not wait for ever for a result
/// that cannot come.
async fn send_result(outbox: &mpsc::WeakSender<Bytes>, mut result: pb::CommandResult, version: u32) {
    // The connection is over when no sender is left: nobody waits for the result.
    let Some(outbox) = &outbox.upgrade() else { return };
    version::rewrite_result(version, &mut result);
    let command_id = result.command_id.clone();
    match send(outbox, FromHost::CommandResult(result)).await {
        Ok(()) => {}
        Err(error) if error == closed() => {}
        Err(error) => {
            tracing::error!(%error, command = %command_id, "the result of a command could not be sent");
            let error = EngineError::internal("the result of the command", "it is too large for one message");
            let failed = pb::CommandResult {
                command_id,
                result: Some(pb::command_result::Result::Error(error.to_pb())),
            };
            let _ = send(outbox, FromHost::CommandResult(failed)).await;
        }
    }
}

/// `Ok` with a reason for the log: the connection ends with no goodbye.
/// `Err`: the host ends it, and says why in a `goodbye`.
async fn run<R: CarrierRx>(
    rx: &mut R,
    outbox: &Outbox,
    commands: &mpsc::Sender<pb::Command>,
    start: Start<'_>,
    mut host: Host,
    subscriptions: &mut Subscriptions,
    caller_tx: oneshot::Sender<(Caller, u32)>,
) -> Result<&'static str, EngineError> {
    let (peer, via) = (start.peer.name.as_str(), start.via);
    // The handshake (CONTRACTS.md sections 4.1 and 4.2).
    let first = match tokio::time::timeout_at(start.opened + limits::HANDSHAKE_TIMEOUT, rx.recv()).await {
        Err(_) => return Ok("no hello in time"),
        Ok(Ok(None)) => return Ok("closed before hello"),
        Ok(Ok(Some(frame))) => frame,
        Ok(Err(error)) => return received_error(error),
    };
    // Before the token is checked, a peer gets little memory: a real hello
    // is a few hundred bytes.
    if first.len() > limits::MAX_HELLO_BYTES {
        return Err(bad_frame("the first frame is too large for a hello"));
    }
    // The first frame is `hello` or, from part 7, `pair_request`
    // (CONTRACTS-7.md 4.3). Both carry the version range of the client.
    let (hello, pairing) = match decode_client(&first) {
        Ok(ClientFrame::Message(pb::ClientMessage {
            body: Some(FromClient::Hello(hello)),
        })) => (hello, None),
        Ok(ClientFrame::Message(pb::ClientMessage {
            body: Some(FromClient::PairRequest(request)),
        })) => (pb::Hello::default(), Some(request)),
        Ok(_) => return Err(bad_frame("the first frame must be hello")),
        Err(error) => return Err(bad_frame(error)),
    };
    let (protocol, protocol_min) = match &pairing {
        Some(request) => (request.protocol, request.protocol_min),
        None => (hello.protocol, hello.protocol_min),
    };
    // The version comes before any check of the device (CONTRACTS-7.md 2.2).
    let version = match version::choose(protocol, protocol_min) {
        Choice::Speak(version) => version,
        Choice::BadRange => return Err(bad_frame("the version range of the client is not valid")),
        Choice::NoCommon => {
            let reject = version::reject(protocol, protocol_min, &host.build);
            let _ = send(outbox, FromHost::Reject(reject)).await;
            return Ok("rejected: no protocol version in common");
        }
    };
    // Pairing and a keyed `hello` exist from version 2 on (CONTRACTS-7.md 3.2
    // and 4.3, step 1): below it, nothing new may go out.
    if (pairing.is_some() || !hello.client_nonce.is_empty()) && version < 2 {
        let reject = version::reject(protocol, protocol_min, &host.build);
        let _ = send(outbox, FromHost::Reject(reject)).await;
        return Ok("rejected: pairing and keys need protocol 2");
    }
    if let Some(request) = pairing {
        return guarded(pair_wire::serve(rx, outbox, request, start.peer, via, &host))
            .await
            .unwrap_or(Ok(PANICKED));
    }
    // A keyed `hello` proves its device in `keyed.rs`; a token `hello` is
    // checked here.
    let (device_id, resume) = if !hello.client_nonce.is_empty() {
        let deadline = start.opened + limits::HANDSHAKE_TIMEOUT;
        let keyed = guarded(keyed::handshake(rx, outbox, hello.clone(), via, &host, deadline)).await;
        match keyed.unwrap_or(Ok(KeyedEnd::Closed(PANICKED)))? {
            KeyedEnd::Proven { device_id, resume } => (device_id, resume),
            KeyedEnd::Closed(reason) => return Ok(reason),
        }
    } else {
        match token_check(&hello, via, &host, outbox).await {
            Some(reason) => return Ok(reason),
            None => (hello.device_id.clone(), hello.resume.clone()),
        }
    };
    if hello.build != host.build {
        // The build is information, not a check (CONTRACTS-7.md 2.1 rule 2).
        tracing::info!(
            peer,
            client_build = hello.build,
            host_build = host.build,
            "the client has another build"
        );
    }
    // CONTRACTS-30.md 4.3: a caller of the local socket names the process at
    // its other end. One with none would look like a caller that the engine
    // makes itself, which the tool hub trusts: it is not served.
    let peer_pid = match via {
        Via::Local => match rx.peer() {
            Some(peer) => Some(peer),
            None => return Ok("the process at the other end of the local socket is not known"),
        },
        Via::Tailnet => None,
    };
    tracing::info!(
        peer,
        device = device_id,
        session = hello.session_id,
        version,
        ?peer_pid,
        "connection ready"
    );
    let caller = Caller {
        device_id,
        local: via == Via::Local,
        connection: NEXT_CONNECTION.fetch_add(1, Ordering::Relaxed),
        peer_pid,
    };
    // The command loop ends at once when it is gone, and then nothing waits.
    let _ = caller_tx.send((caller.clone(), version));
    send(outbox, FromHost::Welcome(welcome(&host, version))).await?;
    // Part 20 (CONTRACTS-8.md 20.3): a device over the tailnet can have its
    // link tested, with probes when its `hello` asked for them. After the
    // `welcome`: a probe before it would break the handshake of the app.
    let _joined = match (via, start.peer.address) {
        (Via::Tailnet, Some(address)) => {
            let echoes = hello.echoes && version >= 2;
            Some(
                host.devices
                    .links()
                    .join(caller.connection, address, &caller.device_id, echoes, outbox),
            )
        }
        _ => None,
    };
    for subscribe in resume {
        subscribe_to(subscribe, &host, &caller, version, outbox, subscriptions).await?;
    }
    serve_ready(rx, outbox, commands, peer, &mut host, &caller, version, subscriptions).await
}

/// The log reason of a pairing or a keyed `hello` whose part of the engine
/// panicked. The socket closes with no message: a phone that pairs keeps its
/// request (row 1 of 4.6, as 15.2 says for a part not built yet), and a keyed
/// device dials again. A `goodbye` would make the phone forget the request.
const PANICKED: &str = "a part of the connection panicked";

/// Runs a part of a connection that a card of part 7 fills. A panic there
/// (a body that is not built yet, or a fault) ends this one connection or
/// this one command, never the host: the panic message is in the log with
/// its cause, and the caller answers with an error.
async fn guarded<F: Future>(part: F) -> Result<F::Output, String> {
    std::panic::AssertUnwindSafe(part).catch_unwind().await.map_err(|panic| {
        let cause = panic
            .downcast_ref::<String>()
            .cloned()
            .or_else(|| panic.downcast_ref::<&str>().map(|text| text.to_string()))
            .unwrap_or_else(|| "a panic".to_string());
        tracing::error!(cause, "a part of a connection panicked");
        cause
    })
}

/// The token check of a `hello` (CONTRACTS.md 4.1 step 3). `None`: the
/// device may connect. `Some`: a `reject` was sent, with the reason for the
/// log.
async fn token_check(hello: &pb::Hello, via: Via, host: &Host, outbox: &Outbox) -> Option<&'static str> {
    let reject = |code: pb::RejectCode, message: &str| {
        FromHost::Reject(pb::Reject {
            code: code as i32,
            message: message.to_string(),
            ..Default::default()
        })
    };
    let check = if via == Via::Tailnet && hello.device_id == CLI_DEVICE_ID {
        DeviceCheck::Unknown
    } else {
        host.devices.check(&hello.device_id, &hello.token)
    };
    match check {
        DeviceCheck::Ok => None,
        DeviceCheck::Unknown => {
            let _ = send(outbox, reject(pb::RejectCode::UnknownDevice, "unknown device or wrong token")).await;
            Some("rejected: unknown device")
        }
        DeviceCheck::Revoked => {
            let _ = send(outbox, reject(pb::RejectCode::Revoked, "this device was revoked")).await;
            Some("rejected: revoked")
        }
    }
}

/// The connection after `welcome`: pings, subscribes, commands and input
/// frames, until it ends.
// The loop needs the whole state of the connection: one argument more than
// the lint allows, and no struct would be clearer.
#[allow(clippy::too_many_arguments)]
async fn serve_ready<R: CarrierRx>(
    rx: &mut R,
    outbox: &Outbox,
    commands: &mpsc::Sender<pb::Command>,
    peer: &str,
    host: &mut Host,
    caller: &Caller,
    version: u32,
    subscriptions: &mut Subscriptions,
) -> Result<&'static str, EngineError> {
    loop {
        let frame = tokio::select! {
            received = tokio::time::timeout(limits::PING_TIMEOUT, rx.recv()) => match received {
                Err(_) => return Err(EngineError::new(ErrorCode::PingTimeout, "no frame for two ping intervals")),
                Ok(Ok(None)) => return Ok("closed by the client"),
                Ok(Ok(Some(frame))) => frame,
                Ok(Err(error)) => return received_error(error),
            },
            changed = host.stopping.changed() => {
                if changed.is_err() || *host.stopping.borrow() {
                    return Err(EngineError::new(ErrorCode::ShuttingDown, "the engine stops"));
                }
                continue;
            }
        };
        // A subscription whose sender ended (the terminal was closed) must
        // not keep the terminal alive for as long as this connection lives.
        subscriptions.live.retain(|_, subscription| !subscription.task.is_finished());
        match decode_client(&frame).map_err(bad_frame)? {
            ClientFrame::Input { header, payload } => {
                let Some(session) = subscriptions.live.get(&header.stream).and_then(|s| s.session.clone()) else {
                    // One line for each connection, not one for each key.
                    if !std::mem::replace(&mut subscriptions.stray_input, true) {
                        tracing::info!(
                            peer,
                            handle = header.stream,
                            "input for a handle with no terminal subscription, dropped"
                        );
                    }
                    continue;
                };
                if let Err(error) = session.input(header.epoch, payload).await {
                    let notice = pb::StreamError {
                        handle: u32::from(header.stream),
                        error: Some(error.to_pb()),
                        ended: false,
                    };
                    send(outbox, FromHost::StreamError(notice)).await?;
                }
            }
            ClientFrame::Message(message) => match message.body {
                Some(FromClient::Ping(ping)) => {
                    send(
                        outbox,
                        FromHost::Pong(pb::Pong {
                            nonce: ping.nonce,
                            host_time_ms: now_ms(),
                        }),
                    )
                    .await?
                }
                Some(FromClient::Subscribe(subscribe)) => subscribe_to(subscribe, host, caller, version, outbox, subscriptions).await?,
                Some(FromClient::Unsubscribe(unsubscribe)) => {
                    if let Some(subscription) = u16::try_from(unsubscribe.handle).ok().and_then(|h| subscriptions.live.remove(&h)) {
                        subscription.end(Some(TalkLetGo::Stopped));
                    }
                }
                Some(FromClient::Command(command)) => {
                    if commands.try_send(command).is_err() {
                        return Err(bad_frame("too many commands wait on this connection"));
                    }
                }
                Some(FromClient::Hello(_)) => return Err(bad_frame("a second hello")),
                // Frames of a handshake of part 7: never after `welcome`
                // (CONTRACTS-7.md 15.2).
                Some(FromClient::PairRequest(_) | FromClient::KeyProof(_) | FromClient::PairCancel(_)) => {
                    return Err(bad_frame("a frame of a handshake after welcome"));
                }
                // Part 11 (CONTRACTS-11.md 3.3): to the talk of its handle.
                // An unknown handle drops it, and so does a full queue: this
                // loop never waits for a talk.
                Some(FromClient::TalkAudio(audio)) => {
                    let talk = u16::try_from(audio.handle)
                        .ok()
                        .and_then(|handle| subscriptions.live.get(&handle))
                        .and_then(|subscription| subscription.talk.as_ref());
                    if let Some(talk) = talk {
                        let _ = talk.mic.try_send(audio.pcm);
                    }
                }
                // Part 20 (CONTRACTS-8.md 20.3): to the test that waits for it.
                Some(FromClient::SpeedEcho(echo)) => host.devices.links().echoed(caller.connection, echo.id),
                None => return Err(bad_frame("a message with no body")),
            },
        }
    }
}

/// Handles one `subscribe` (CONTRACTS.md sections 6.2 and 6.4).
async fn subscribe_to(
    subscribe: pb::Subscribe,
    host: &Host,
    caller: &Caller,
    version: u32,
    outbox: &Outbox,
    subscriptions: &mut Subscriptions,
) -> Result<(), EngineError> {
    let refuse = |error: EngineError| {
        FromHost::StreamError(pb::StreamError {
            handle: subscribe.handle,
            error: Some(error.to_pb()),
            ended: true,
        })
    };
    let handle = match u16::try_from(subscribe.handle) {
        Ok(handle) if handle != 0 => handle,
        _ => {
            return send(outbox, refuse(EngineError::invalid("a handle is 1 to 65535"))).await;
        }
    };
    if !subscriptions.used.insert(handle) {
        return send(
            outbox,
            refuse(EngineError::invalid("this handle was used before in this connection")),
        )
        .await;
    }
    let Some(stream) = StreamName::parse(&subscribe.stream) else {
        return send(
            outbox,
            refuse(EngineError::invalid(format!("not a stream name: {}", subscribe.stream))),
        )
        .await;
    };
    let subscription = match stream {
        StreamName::Host => Subscription {
            task: tokio::spawn(host_stream(host.registry.clone(), handle, version, outbox.clone())),
            session: None,
            talk: None,
        },
        StreamName::Device => Subscription {
            task: tokio::spawn(device_stream(host.registry.clone(), caller.clone(), handle, outbox.clone())),
            session: None,
            talk: None,
        },
        StreamName::Phone => {
            if version < 2 {
                return send(outbox, refuse(EngineError::invalid("This command needs protocol 2."))).await;
            }
            Subscription {
                task: tokio::spawn(phone_stream(host.registry.clone(), caller.clone(), handle, outbox.clone())),
                session: None,
                talk: None,
            }
        }
        StreamName::Git(id) => Subscription {
            task: tokio::spawn(git_stream(host.registry.clone(), id, handle, version, outbox.clone())),
            session: None,
            talk: None,
        },
        StreamName::Session(id) => Subscription {
            task: tokio::spawn(session_stream(
                host.registry.clone(),
                id,
                handle,
                subscribe.position,
                version,
                outbox.clone(),
            )),
            session: None,
            talk: None,
        },
        StreamName::Terminal(id) => {
            let Some(session) = host.registry.session(&id) else {
                return send(outbox, refuse(EngineError::not_found(format!("no terminal {id}")))).await;
            };
            let (served, outbox) = (session.clone(), outbox.clone());
            let task = tokio::spawn(async move {
                let frames = outbox.clone();
                let result = resume::serve(served, handle, subscribe.position, move |frame: Vec<u8>| {
                    let frames = frames.clone();
                    async move { frames.send(Bytes::from(frame)).await.map_err(|_| closed()) }
                })
                .await;
                // `Ok`: the terminal was closed, and every byte of its log was sent.
                let error = match result {
                    Ok(()) => EngineError::not_found("the terminal is closed"),
                    Err(error) if error == closed() => return,
                    Err(error) => error,
                };
                let ended = pb::StreamError {
                    handle: u32::from(handle),
                    error: Some(error.to_pb()),
                    ended: true,
                };
                let _ = send(&outbox, FromHost::StreamError(ended)).await;
            });
            Subscription {
                task,
                session: Some(session),
                talk: None,
            }
        }
        // Part 11 (CONTRACTS-11.md 3.1): one part of a talk, from an app
        // device on protocol 2. The upper engine runs it. Part 28: a
        // dictation is the same to the connection.
        StreamName::Talk(_) | StreamName::Dictate(_) => {
            // An agent on the host can speak as `cli` (CONTRACTS-10.md 2.2).
            if caller.device_id == CLI_DEVICE_ID {
                return send(outbox, refuse(EngineError::new(ErrorCode::FailedPrecondition, "Use the app."))).await;
            }
            if version < 2 {
                return send(outbox, refuse(EngineError::invalid("This command needs protocol 2."))).await;
            }
            let Some(upper) = host.registry.upper() else {
                return send(outbox, refuse(EngineError::not_found("no talk on this engine"))).await;
            };
            let (mic, heard) = mpsc::channel(limits::TALK_AUDIO_QUEUE);
            let (let_go, letting_go) = oneshot::channel();
            let input = TalkInput {
                mic: heard,
                let_go: letting_go,
            };
            let events = match stream {
                StreamName::Dictate(id) => upper.dictate(caller, id, input),
                StreamName::Talk(talk_id) => upper.talk(caller, talk_id, input),
                _ => {
                    return send(
                        outbox,
                        refuse(EngineError::internal("a stream of a talk", "another stream came here")),
                    )
                    .await;
                }
            };
            Subscription {
                task: tokio::spawn(talk_stream(events, host.registry.epoch(), handle, outbox.clone())),
                session: None,
                talk: Some(TalkLink { mic, let_go }),
            }
        }
    };
    subscriptions.live.insert(handle, subscription);
    Ok(())
}

/// The `host` stream of one subscriber: a full snapshot, then each event,
/// numbered for the version of the connection (`HostNumbers`).
async fn host_stream(registry: Registry, handle: u16, version: u32, outbox: Outbox) {
    let handle = u32::from(handle);
    // Part 2: a project file that changed on disk counts from now on
    // (CONTRACTS-2.md section 4). The refresh runs `git status` for each
    // project, so the snapshot does not wait for it: what it finds comes
    // as events.
    if let Some(upper) = registry.upper() {
        tokio::spawn(upper.refresh());
    }
    loop {
        let mut subscription = registry.subscribe_host();
        let mut snapshot = subscription.snapshot;
        let mut numbers = HostNumbers::start(version, subscription.seq, &mut snapshot);
        let reset = pb::ResumeReset {
            handle,
            epoch: subscription.epoch,
            reason: pb::ResetReason::SnapshotOnly as i32,
            state: Some(pb::resume_reset::State::Host(pb::HostReset {
                seq: subscription.seq,
                snapshot: Some(snapshot),
            })),
        };
        if send(&outbox, FromHost::ResumeReset(reset)).await.is_err() {
            return;
        }
        loop {
            match subscription.events.recv().await {
                // An event that the snapshot already holds.
                Ok((seq, _)) if seq <= subscription.seq => {}
                Ok((seq, mut event)) => {
                    let Some(seq) = numbers.number(seq, &event) else {
                        continue;
                    };
                    version::rewrite_host_event(version, &mut event);
                    if send(
                        &outbox,
                        FromHost::HostEvent(pb::HostEvent {
                            handle,
                            seq,
                            event: Some(event),
                        }),
                    )
                    .await
                    .is_err()
                    {
                        return;
                    }
                }
                // This subscriber read too slowly and events are gone: start again from a snapshot.
                Err(broadcast::error::RecvError::Lagged(_)) => break,
                Err(broadcast::error::RecvError::Closed) => return,
            }
        }
    }
}

/// The `git:` stream of one subscriber: the state of now, then each new
/// state (CONTRACTS-2.md section 9).
async fn git_stream(registry: Registry, workspace_id: String, handle: u16, version: u32, outbox: Outbox) {
    let handle = u32::from(handle);
    let ended = |error: EngineError| {
        FromHost::StreamError(pb::StreamError {
            handle,
            error: Some(error.to_pb()),
            ended: true,
        })
    };
    let watched = match registry.upper() {
        Some(upper) => upper.watch_git(workspace_id.clone()).await,
        None => Err(EngineError::not_found(format!("no workspace {workspace_id}"))),
    };
    let mut states = match watched {
        Ok(states) => states,
        Err(error) => {
            let _ = send(&outbox, ended(error)).await;
            return;
        }
    };
    let mut seq = 0;
    let mut state = states.borrow_and_update().clone();
    version::rewrite_git_state(version, &mut state);
    let reset = pb::ResumeReset {
        handle,
        epoch: registry.epoch(),
        reason: pb::ResetReason::SnapshotOnly as i32,
        state: Some(pb::resume_reset::State::Git(pb::GitReset { seq, state: Some(state) })),
    };
    if send(&outbox, FromHost::ResumeReset(reset)).await.is_err() {
        return;
    }
    while states.changed().await.is_ok() {
        seq += 1;
        let mut state = states.borrow_and_update().clone();
        version::rewrite_git_state(version, &mut state);
        let event = pb::GitEvent {
            handle,
            seq,
            state: Some(state),
        };
        if send(&outbox, FromHost::GitEvent(event)).await.is_err() {
            return;
        }
    }
    let _ = send(&outbox, ended(EngineError::not_found("the workspace is gone"))).await;
}

/// The `device` stream of one subscriber (CONTRACTS-4.md section 2): a
/// reset with the requests that wait for this device, then each event. It
/// has no position. The upper engine ends the events when the device tool is
/// off for this device, and also when this subscriber was too slow for its
/// queue: the stream then asks again, and a device that still has the tool
/// gets a new reset with the truth on the same handle, as a slow subscriber
/// of a chat does (CONTRACTS-3.md 11.2 rule 6). A device that has it no more
/// gets the end "The device tool is off for this device.".
async fn device_stream(registry: Registry, caller: Caller, handle: u16, outbox: Outbox) {
    let handle = u32::from(handle);
    let ended = |error: EngineError| {
        FromHost::StreamError(pb::StreamError {
            handle,
            error: Some(error.to_pb()),
            ended: true,
        })
    };
    let mut again = false;
    loop {
        let watched = match registry.upper() {
            Some(upper) => upper.watch_device(&caller).await,
            None => Err(EngineError::new(ErrorCode::FailedPrecondition, "no device stream on this engine")),
        };
        let mut subscription = match watched {
            Ok(subscription) => subscription,
            // After an end of the events: the device turned the tool off (`unregister_device`).
            Err(error) if again && error.code == ErrorCode::FailedPrecondition => {
                tracing::info!(%error, "a device stream ends: the device tool is off");
                let off = EngineError::new(ErrorCode::FailedPrecondition, "The device tool is off for this device.");
                let _ = send(&outbox, ended(off)).await;
                return;
            }
            Err(error) => {
                let _ = send(&outbox, ended(error)).await;
                return;
            }
        };
        let reset = pb::ResumeReset {
            handle,
            epoch: registry.epoch(),
            reason: pb::ResetReason::SnapshotOnly as i32,
            state: Some(pb::resume_reset::State::Device(subscription.reset)),
        };
        if send(&outbox, FromHost::ResumeReset(reset)).await.is_err() {
            return;
        }
        while let Some(event) = subscription.events.recv().await {
            let event = pb::DeviceEvent {
                handle,
                event: Some(event),
            };
            if send(&outbox, FromHost::DeviceEvent(event)).await.is_err() {
                return;
            }
        }
        again = true;
    }
}

/// The `phone` stream of one paired phone (CONTRACTS-26.md section 4).
async fn phone_stream(registry: Registry, caller: Caller, handle: u16, outbox: Outbox) {
    let handle = u32::from(handle);
    let ended = |error: EngineError| {
        FromHost::StreamError(pb::StreamError {
            handle,
            error: Some(error.to_pb()),
            ended: true,
        })
    };
    let mut again = false;
    loop {
        let watched = match registry.upper() {
            Some(upper) => upper.watch_phone(&caller).await,
            None => Err(EngineError::new(ErrorCode::FailedPrecondition, "no phone stream on this engine")),
        };
        let mut subscription = match watched {
            Ok(subscription) => subscription,
            Err(error) if again && error.code == ErrorCode::FailedPrecondition => {
                tracing::info!(%error, "a phone stream ends: Phone Bridge is off");
                let off = EngineError::new(ErrorCode::FailedPrecondition, "Phone Bridge is off for this phone.");
                let _ = send(&outbox, ended(off)).await;
                return;
            }
            Err(error) => {
                let _ = send(&outbox, ended(error)).await;
                return;
            }
        };
        let reset = pb::ResumeReset {
            handle,
            epoch: registry.epoch(),
            reason: pb::ResetReason::SnapshotOnly as i32,
            state: Some(pb::resume_reset::State::Phone(subscription.reset)),
        };
        if send(&outbox, FromHost::ResumeReset(reset)).await.is_err() {
            return;
        }
        while let Some(event) = subscription.events.recv().await {
            let event = pb::PhoneEvent {
                handle,
                event: Some(event),
            };
            if send(&outbox, FromHost::PhoneEvent(event)).await.is_err() {
                return;
            }
        }
        again = true;
    }
}

/// The `talk:` stream of one subscriber (CONTRACTS-11.md 3.1): what the
/// talk gives for the phone, in order, until its end. It has no position.
async fn talk_stream(mut events: TalkEvents, epoch: u32, handle: u16, outbox: Outbox) {
    let handle = u32::from(handle);
    while let Some(out) = events.recv().await {
        let (body, last) = match out {
            TalkOut::Reset(reset) => (
                FromHost::ResumeReset(pb::ResumeReset {
                    handle,
                    epoch,
                    reason: pb::ResetReason::SnapshotOnly as i32,
                    state: Some(pb::resume_reset::State::Talk(reset)),
                }),
                false,
            ),
            TalkOut::Event(event) => {
                let last = matches!(event, pb::talk_event::Event::Ended(_));
                (
                    FromHost::TalkEvent(pb::TalkEvent {
                        handle,
                        event: Some(event),
                    }),
                    last,
                )
            }
            TalkOut::Refused(error) => (
                FromHost::StreamError(pb::StreamError {
                    handle,
                    error: Some(error.to_pb()),
                    ended: true,
                }),
                true,
            ),
        };
        if send(&outbox, body).await.is_err() || last {
            return;
        }
    }
}

/// The `session:` stream of one subscriber (CONTRACTS-3.md section 11.2):
/// a reset or `resume_current`, the stored events that it does not hold,
/// then each event as it comes. Each event is as the version of the
/// connection has it (CONTRACTS-8.md 3.3).
async fn session_stream(
    registry: Registry,
    chat_id: String,
    handle: u16,
    mut position: Option<pb::Position>,
    version: u32,
    outbox: Outbox,
) {
    let handle = u32::from(handle);
    let ended = |error: EngineError| {
        FromHost::StreamError(pb::StreamError {
            handle,
            error: Some(error.to_pb()),
            ended: true,
        })
    };
    // `None`: the version of the connection does not get this event.
    let event = |mut event: pb::AgentEvent| {
        let sent = version::rewrite_agent_event(version, &mut event);
        sent.then_some(FromHost::SessionEvent(pb::SessionEvent {
            handle,
            event: Some(event),
        }))
    };
    // Sends one message of the stream. False: the stream is over. A message
    // that fits in no frame ends it with an error: after a gap that the
    // client cannot see, nothing that follows would be right.
    let deliver = async |body: FromHost| match send(&outbox, body).await {
        Ok(()) => true,
        Err(error) if error == closed() => false,
        Err(error) => {
            tracing::error!(%error, chat = %chat_id, "a message of a session stream could not be sent: the stream ends");
            let error = EngineError::internal("the stream of the chat", "a message is too large for one frame");
            let _ = send(&outbox, ended(error)).await;
            false
        }
    };
    let mut lagged = false;
    loop {
        let subscribed = match registry.upper() {
            Some(upper) => upper.watch_session(chat_id.clone(), position.take(), lagged).await,
            None => Err(EngineError::not_found(format!("no chat {chat_id}"))),
        };
        let mut subscription = match subscribed {
            Ok(subscription) => subscription,
            Err(error) => {
                let _ = send(&outbox, ended(error)).await;
                return;
            }
        };
        let first = match subscription.reset {
            Some((reason, mut state)) => FromHost::ResumeReset(pb::ResumeReset {
                handle,
                epoch: subscription.epoch,
                reason: reason as i32,
                state: Some(pb::resume_reset::State::Session({
                    version::rewrite_session_reset(version, &mut state);
                    state
                })),
            }),
            None => FromHost::ResumeCurrent(pb::ResumeCurrent { handle }),
        };
        if !deliver(first).await {
            return;
        }
        while let Some(stored) = subscription.replay.recv().await {
            let sent = match stored {
                Ok(stored) => match event(stored) {
                    Some(body) => deliver(body).await,
                    None => true,
                },
                Err(error) => {
                    let _ = send(&outbox, ended(error)).await;
                    return;
                }
            };
            if !sent {
                return;
            }
        }
        for open in subscription.open {
            if let Some(body) = event(open)
                && !deliver(body).await
            {
                return;
            }
        }
        loop {
            match subscription.events.recv().await {
                Ok(live) => {
                    if let Some(body) = event(live)
                        && !deliver(body).await
                    {
                        return;
                    }
                }
                // This subscriber lost its place: a new reset (rule 6).
                Err(broadcast::error::RecvError::Lagged(_)) => break,
                Err(broadcast::error::RecvError::Closed) => return,
            }
        }
        lagged = true;
    }
}

fn welcome(host: &Host, version: u32) -> pb::Welcome {
    pb::Welcome {
        host_id: host.registry.host_id(),
        build: host.build.clone(),
        os: bastion_core::OS.to_string(),
        arch: bastion_core::ARCH.to_string(),
        // "keeper": the terminals of this engine live through its restart
        // (CONTRACTS-2.md section 8.1). "move": it takes the commands of a
        // move, which exist from protocol 2 on (CONTRACTS-8.md 3.3, 3.4).
        features: ["terminals"]
            .into_iter()
            .chain(host.registry.has_keeper_now().then_some("keeper"))
            .chain((version >= 2).then_some("move"))
            .map(str::to_string)
            .collect(),
        limits: Some(pb::Limits {
            max_terminal_frame_bytes: frame::MAX_TERMINAL_FRAME as u32,
            max_message_bytes: frame::MAX_MESSAGE_FRAME as u32,
            ping_interval_ms: limits::PING_INTERVAL.as_millis() as u32,
            resume_window_bytes: limits::RESUME_WINDOW_BYTES,
            snapshot_lines: limits::SNAPSHOT_LINES as u32,
            output_window_ms: limits::OUTPUT_WINDOW.as_millis() as u32,
            input_max_age_ms: limits::INPUT_MAX_AGE.as_millis() as u32,
        }),
        host_name: host.name.clone(),
        host_time_ms: now_ms(),
        protocol: version,
    }
}

/// Sends one message of the host on a connection.
pub(crate) async fn send(outbox: &Outbox, body: FromHost) -> Result<(), EngineError> {
    let frame = encode_host(&pb::HostMessage { body: Some(body) }).map_err(|e| EngineError::internal("encoding a message", e))?;
    outbox.send(Bytes::from(frame)).await.map_err(|_| closed())
}

/// The carrier is gone. Nobody is left to tell.
fn closed() -> EngineError {
    EngineError::new(ErrorCode::Internal, "the connection is closed")
}

pub(crate) fn bad_frame(cause: impl std::fmt::Display) -> EngineError {
    EngineError::new(ErrorCode::BadFrame, cause.to_string())
}

/// A carrier error on receive: a bad frame gets a goodbye, a dead carrier does not.
fn received_error(error: CarrierError) -> Result<&'static str, EngineError> {
    match error {
        CarrierError::BadFrame(cause) => Err(bad_frame(cause)),
        CarrierError::Io(_) | CarrierError::Closed => Ok("the carrier failed"),
    }
}

fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

#[cfg(test)]
mod s8_tests {
    //! Shared change S8 (CONTRACTS-8.md 3.3): what a client of version 1
    //! gets of part 8, beside one of version 2 on the same kind of host. The
    //! upper engine is a stand-in that answers with the values of part 8:
    //! these tests are about the wire, not about a move.

    use std::path::PathBuf;
    use std::pin::Pin;
    use std::sync::Arc;

    use bastion_core::Paths;
    use bastion_protocol::ids::new_id;
    use bastion_protocol::message::{HostFrame, decode_host, encode_client};
    use bastion_protocol::pb::agent_event::Body as EventBody;
    use bastion_protocol::pb::command_result::Result as Outcome;
    use bastion_protocol::pb::host_event::Event;
    use bastion_protocol::pb::{CheckpointKind, WorkspaceState, WorkspaceStep};
    use bastion_term::registry::{RegistryOptions, SessionSubscription, Upper};

    use super::*;
    use crate::carrier::{CarrierRx, CarrierTx};
    use crate::local::{self, LocalListener, LocalRx, LocalTx};

    const PATIENCE: Duration = Duration::from_secs(20);

    /// What the stand-in answers to a command that reaches it and that it
    /// has no value for: the commands of a move.
    const REACHED: &str = "the upper engine took this command";

    /// The checkpoint kinds that the stand-in sends: the two of part 8, and
    /// one of before, which no version changes.
    const KINDS: [CheckpointKind; 3] = [CheckpointKind::BeforeMove, CheckpointKind::BeforeMoveIn, CheckpointKind::TurnEnd];

    fn workspace(state: WorkspaceState, step: WorkspaceStep) -> pb::Workspace {
        pb::Workspace {
            workspace_id: new_id(),
            name: "caracas".into(),
            state: state as i32,
            step: step as i32,
            moved_to_host_id: new_id(),
            moved_ms: 1_794_400_000_000,
            came_from_host_id: new_id(),
            move_id: new_id(),
            ..Default::default()
        }
    }

    fn checkpoint_event(seq: u64, kind: CheckpointKind) -> pb::AgentEvent {
        pb::AgentEvent {
            seq,
            body: Some(EventBody::Checkpoint(pb::CheckpointEvent {
                n: 1,
                kind: kind as i32,
                ..Default::default()
            })),
            ..Default::default()
        }
    }

    fn checkpoint(kind: CheckpointKind) -> pb::Checkpoint {
        pb::Checkpoint {
            n: 1,
            kind: kind as i32,
            ..Default::default()
        }
    }

    fn move_commands() -> [Body; 8] {
        [
            Body::PreviewMove(pb::PreviewMove::default()),
            Body::MoveOutPrepare(pb::MoveOutPrepare::default()),
            Body::MoveRead(pb::MoveRead::default()),
            Body::MoveOutFinish(pb::MoveOutFinish::default()),
            Body::MoveCancel(pb::MoveCancel::default()),
            Body::MoveInBegin(pb::MoveInBegin::default()),
            Body::MoveWrite(pb::MoveWrite::default()),
            Body::MoveInFinish(pb::MoveInFinish::default()),
        ]
    }

    /// An upper engine that answers with the values of part 8: a workspace
    /// in `MOVING`, checkpoints and events of the kinds of a move, and one
    /// chat whose stream holds a stored, an open and a live event of them.
    struct PartEight {
        chat_id: String,
        live: broadcast::Sender<pb::AgentEvent>,
    }

    impl Upper for PartEight {
        fn takes(&self, command: &pb::Command, _local: bool) -> bool {
            command.body.is_some()
        }

        fn beside(&self, _command: &pb::Command) -> bool {
            false
        }

        fn execute(&self, command: pb::Command, _local: bool) -> Pin<Box<dyn Future<Output = pb::CommandResult> + Send>> {
            let result = match command.body {
                Some(Body::RetryWorkspace(_)) => Outcome::Workspace(workspace(WorkspaceState::Moving, WorkspaceStep::MoveOut)),
                Some(Body::ListCheckpoints(_)) => Outcome::Checkpoints(pb::CheckpointList {
                    checkpoints: KINDS.map(checkpoint).to_vec(),
                }),
                Some(Body::RestoreCheckpoint(_)) => Outcome::Checkpoint(checkpoint(CheckpointKind::BeforeMoveIn)),
                Some(Body::ReadEvents(_)) => Outcome::Events(pb::EventList {
                    events: (1..).zip(KINDS).map(|(seq, kind)| checkpoint_event(seq, kind)).collect(),
                    first_seq: 1,
                }),
                _ => Outcome::Error(EngineError::new(ErrorCode::FailedPrecondition, REACHED).to_pb()),
            };
            Box::pin(async move {
                pb::CommandResult {
                    command_id: command.command_id,
                    result: Some(result),
                }
            })
        }

        fn refresh(&self) -> Pin<Box<dyn Future<Output = ()> + Send>> {
            Box::pin(async {})
        }

        fn watch_git(
            &self,
            _workspace_id: String,
        ) -> Pin<Box<dyn Future<Output = Result<watch::Receiver<pb::GitState>, EngineError>> + Send>> {
            Box::pin(async { Err(EngineError::not_found("no git here")) })
        }

        fn watch_session(
            &self,
            chat_id: String,
            _position: Option<pb::Position>,
            _lagged: bool,
        ) -> Pin<Box<dyn Future<Output = Result<SessionSubscription, EngineError>> + Send>> {
            if chat_id != self.chat_id {
                return Box::pin(async move { Err(EngineError::not_found(format!("no chat {chat_id}"))) });
            }
            // One stored event, then the end of the replay.
            let (stored, replay) = mpsc::channel(1);
            let sent = stored.try_send(Ok(checkpoint_event(1, CheckpointKind::BeforeMove)));
            let subscription = SessionSubscription {
                epoch: 65_536,
                reset: Some((
                    pb::ResetReason::First,
                    pb::SessionReset {
                        chat: Some(pb::Chat {
                            chat_id,
                            last_seq: 1,
                            ..Default::default()
                        }),
                        ..Default::default()
                    },
                )),
                replay,
                open: vec![checkpoint_event(0, CheckpointKind::BeforeMoveIn)],
                events: self.live.subscribe(),
            };
            Box::pin(async move {
                sent.map_err(|error| EngineError::internal("the replay of a test", error))?;
                Ok(subscription)
            })
        }
    }

    struct TestHost {
        _dir: tempfile::TempDir,
        _stopping: watch::Sender<bool>,
        socket: PathBuf,
        registry: Registry,
        upper: Arc<PartEight>,
        device_id: String,
        token: String,
    }

    impl TestHost {
        /// A host on the local socket, with a workspace in `MOVING` and one
        /// in `MOVED` in its snapshot, and one token device.
        async fn start() -> TestHost {
            let dir = tempfile::Builder::new().prefix("pw-s8-").tempdir_in("/tmp").expect("temp dir");
            let paths = Paths::new(dir.path());
            let mut options = RegistryOptions::new(paths.clone());
            options.shell = vec!["/bin/sh".into()];
            let registry = Registry::load(options).await.expect("the registry");
            let upper = Arc::new(PartEight {
                chat_id: new_id(),
                live: broadcast::channel(16).0,
            });
            registry.set_upper(upper.clone());
            registry.publish(|snapshot| {
                snapshot.workspaces = vec![
                    workspace(WorkspaceState::Moving, WorkspaceStep::MoveOut),
                    workspace(WorkspaceState::Moved, WorkspaceStep::Unspecified),
                ];
                None
            });
            let devices = DeviceStore::open(&paths.devices_file()).expect("the devices");
            let device_id = new_id();
            let token = devices.issue(&device_id, "MacBook").expect("a token");
            let (stopping, stopped) = watch::channel(false);
            let host = Host {
                name: "Test Host".into(),
                build: bastion_core::BUILD.into(),
                devices,
                registry: registry.clone(),
                stopping: stopped,
            };
            let socket = paths.socket();
            let listener = LocalListener::bind(&socket).expect("the local socket");
            tokio::spawn(async move {
                while let Ok((rx, tx)) = listener.accept().await {
                    tokio::spawn(serve(rx, tx, "s8 test client".into(), Via::Local, host.clone()));
                }
            });
            TestHost {
                _dir: dir,
                _stopping: stopping,
                socket,
                registry,
                upper,
                device_id,
                token,
            }
        }
    }

    /// A client with no client code: a `hello` of version 1 has no
    /// `protocol_min`, as a client of before part 7 sends it.
    struct Raw {
        rx: LocalRx,
        tx: LocalTx,
    }

    impl Raw {
        async fn connect(host: &TestHost, version: u32) -> Raw {
            Raw::open(host, version).await.0
        }

        /// The connection and its `welcome`.
        async fn open(host: &TestHost, version: u32) -> (Raw, pb::Welcome) {
            let (rx, tx) = local::connect(&host.socket).await.expect("connect");
            let mut raw = Raw { rx, tx };
            raw.send(FromClient::Hello(pb::Hello {
                protocol: version,
                protocol_min: if version >= 2 { 1 } else { 0 },
                build: "another-build".into(),
                device_id: host.device_id.clone(),
                token: host.token.clone(),
                session_id: new_id(),
                ..Default::default()
            }))
            .await;
            match raw.message().await {
                FromHost::Welcome(welcome) => {
                    assert_eq!(welcome.protocol, version);
                    (raw, welcome)
                }
                other => panic!("not a welcome: {other:?}"),
            }
        }

        async fn send(&mut self, body: FromClient) {
            let frame = encode_client(&pb::ClientMessage { body: Some(body) }).expect("encodes");
            self.tx.send(Bytes::from(frame)).await.expect("send");
        }

        async fn message(&mut self) -> FromHost {
            loop {
                let frame = tokio::time::timeout(PATIENCE, self.rx.recv())
                    .await
                    .expect("the host sent something in time")
                    .expect("no error")
                    .expect("the host stays");
                match decode_host(&frame).expect("a frame of the host decodes") {
                    HostFrame::Message(message) => return message.body.expect("a message with a body"),
                    HostFrame::Output { .. } => {}
                }
            }
        }

        async fn command(&mut self, body: Body) -> Outcome {
            let command_id = new_id();
            self.send(FromClient::Command(pb::Command {
                command_id: command_id.clone(),
                body: Some(body),
            }))
            .await;
            loop {
                if let FromHost::CommandResult(result) = self.message().await
                    && result.command_id == command_id
                {
                    return result.result.expect("a result");
                }
            }
        }

        async fn subscribe(&mut self, handle: u32, stream: StreamName) {
            self.send(FromClient::Subscribe(pb::Subscribe {
                handle,
                stream: stream.to_string(),
                position: None,
            }))
            .await;
        }

        /// The checkpoint kind of the next event of a `session:` stream.
        async fn session_kind(&mut self) -> i32 {
            let event = match self.message().await {
                FromHost::SessionEvent(event) => event.event.expect("an event"),
                other => panic!("not a session event: {other:?}"),
            };
            match event.body {
                Some(EventBody::Checkpoint(checkpoint)) => checkpoint.kind,
                other => panic!("not a checkpoint event: {other:?}"),
            }
        }
    }

    /// What one client of `version` gets of the values of part 8.
    #[derive(Default)]
    struct Seen {
        /// From `retry_workspace`, then the two of the `host` snapshot, then
        /// a `workspace_upserted`.
        workspaces: Vec<pb::Workspace>,
        /// From `list_checkpoints`, `restore_checkpoint`, `read_events`,
        /// then a stored, an open and a live event of the `session:` stream.
        kinds: Vec<i32>,
        /// The answers to the eight commands of a move.
        moves: Vec<pb::Error>,
    }

    async fn seen(version: u32) -> Seen {
        let host = TestHost::start().await;
        let mut raw = Raw::connect(&host, version).await;
        let mut seen = Seen::default();
        for body in move_commands() {
            match raw.command(body).await {
                Outcome::Error(error) => seen.moves.push(error),
                other => panic!("not an error: {other:?}"),
            }
        }
        match raw.command(Body::RetryWorkspace(pb::RetryWorkspace::default())).await {
            Outcome::Workspace(workspace) => seen.workspaces.push(workspace),
            other => panic!("not a workspace: {other:?}"),
        }
        match raw.command(Body::ListCheckpoints(pb::ListCheckpoints::default())).await {
            Outcome::Checkpoints(list) => seen.kinds.extend(list.checkpoints.iter().map(|c| c.kind)),
            other => panic!("not checkpoints: {other:?}"),
        }
        match raw.command(Body::RestoreCheckpoint(pb::RestoreCheckpoint::default())).await {
            Outcome::Checkpoint(checkpoint) => seen.kinds.push(checkpoint.kind),
            other => panic!("not a checkpoint: {other:?}"),
        }
        match raw.command(Body::ReadEvents(pb::ReadEvents::default())).await {
            Outcome::Events(list) => seen.kinds.extend(list.events.iter().map(|event| match &event.body {
                Some(EventBody::Checkpoint(checkpoint)) => checkpoint.kind,
                other => panic!("not a checkpoint event: {other:?}"),
            })),
            other => panic!("not events: {other:?}"),
        }

        raw.subscribe(1, StreamName::Host).await;
        match raw.message().await {
            FromHost::ResumeReset(pb::ResumeReset {
                state: Some(pb::resume_reset::State::Host(reset)),
                ..
            }) => seen.workspaces.extend(reset.snapshot.expect("a snapshot").workspaces),
            other => panic!("not a host reset: {other:?}"),
        }
        let moving_in = workspace(WorkspaceState::Moving, WorkspaceStep::MoveIn);
        host.registry.publish(|_| Some(Event::WorkspaceUpserted(moving_in)));
        match raw.message().await {
            FromHost::HostEvent(pb::HostEvent {
                event: Some(Event::WorkspaceUpserted(workspace)),
                ..
            }) => seen.workspaces.push(workspace),
            other => panic!("not a workspace event: {other:?}"),
        }

        raw.subscribe(2, StreamName::Session(host.upper.chat_id.clone())).await;
        match raw.message().await {
            FromHost::ResumeReset(reset) => assert_eq!(reset.handle, 2),
            other => panic!("not a session reset: {other:?}"),
        }
        // The stored event, then the open one.
        for _ in 0..2 {
            let kind = raw.session_kind().await;
            seen.kinds.push(kind);
        }
        host.upper
            .live
            .send(checkpoint_event(2, CheckpointKind::BeforeMove))
            .expect("the stream listens");
        let kind = raw.session_kind().await;
        seen.kinds.push(kind);
        seen
    }

    fn states(workspaces: &[pb::Workspace]) -> Vec<(i32, i32)> {
        workspaces.iter().map(|w| (w.state, w.step)).collect()
    }

    /// `Welcome.features` has `move` on a connection of version 2, after
    /// the features of before, and not on version 1 (3.3, 3.4).
    #[tokio::test(flavor = "multi_thread")]
    async fn s8_welcome_has_move() {
        let host = TestHost::start().await;
        let (_new, welcome) = Raw::open(&host, 2).await;
        assert_eq!(welcome.features, ["terminals", "move"]);
        let (_old, welcome) = Raw::open(&host, 1).await;
        assert_eq!(welcome.features, ["terminals"]);
    }

    /// Version 1 gets no command, no field and no value of a move, and
    /// version 2 gets each of them (3.3).
    #[tokio::test(flavor = "multi_thread")]
    async fn s8_v1_gets_no_move() {
        let old = seen(1).await;
        assert_eq!(old.moves.len(), 8);
        for error in &old.moves {
            assert_eq!(
                (error.code, error.message.as_str()),
                (ErrorCode::InvalidArgument as i32, "This command needs protocol 2.")
            );
        }
        assert_eq!(old.workspaces.len(), 4);
        for workspace in &old.workspaces {
            let move_fields = (
                workspace.moved_to_host_id.as_str(),
                workspace.moved_ms,
                workspace.came_from_host_id.as_str(),
                workspace.move_id.as_str(),
            );
            assert_eq!(move_fields, ("", 0, "", ""), "{workspace:?}");
        }
        let kinds_of_part_8 = [CheckpointKind::BeforeMove as i32, CheckpointKind::BeforeMoveIn as i32];
        assert!(old.kinds.iter().all(|kind| !kinds_of_part_8.contains(kind)), "{:?}", old.kinds);

        // Version 2: each command of a move passes the version check and
        // reaches the upper engine; the fields are sent as they are.
        let new = seen(2).await;
        assert_eq!(new.moves.len(), 8);
        for error in &new.moves {
            assert_eq!(
                (error.code, error.message.as_str()),
                (ErrorCode::FailedPrecondition as i32, REACHED)
            );
        }
        assert_eq!(new.workspaces.len(), 4);
        for workspace in &new.workspaces {
            assert!(
                !workspace.moved_to_host_id.is_empty()
                    && workspace.moved_ms > 0
                    && !workspace.came_from_host_id.is_empty()
                    && !workspace.move_id.is_empty(),
                "{workspace:?}"
            );
        }
    }

    /// On version 1, `MOVING` is `ARCHIVING`, the steps of a move are
    /// `ARCHIVE`, and the two checkpoint kinds of a move are
    /// `BEFORE_ARCHIVE`, in snapshots, `host` events, command results and
    /// the `session:` stream; `MOVED` and the values of before stay. Version
    /// 2 gets every value as it is (3.3).
    #[tokio::test(flavor = "multi_thread")]
    async fn s8_v1_moving_is_archiving() {
        use CheckpointKind::{BeforeArchive, BeforeMove, BeforeMoveIn, TurnEnd};
        use WorkspaceState::{Archiving, Moved, Moving};
        use WorkspaceStep::{Archive, MoveIn, MoveOut, Unspecified};
        let pair = |state: WorkspaceState, step: WorkspaceStep| (state as i32, step as i32);
        let kinds = |kinds: &[CheckpointKind]| kinds.iter().map(|kind| *kind as i32).collect::<Vec<_>>();

        let old = seen(1).await;
        assert_eq!(
            states(&old.workspaces),
            [
                pair(Archiving, Archive),
                pair(Archiving, Archive),
                pair(Moved, Unspecified),
                pair(Archiving, Archive)
            ]
        );
        assert_eq!(
            old.kinds,
            kinds(&[
                BeforeArchive,
                BeforeArchive,
                TurnEnd,
                BeforeArchive,
                BeforeArchive,
                BeforeArchive,
                TurnEnd,
                BeforeArchive,
                BeforeArchive,
                BeforeArchive
            ])
        );

        let new = seen(2).await;
        assert_eq!(
            states(&new.workspaces),
            [
                pair(Moving, MoveOut),
                pair(Moving, MoveOut),
                pair(Moved, Unspecified),
                pair(Moving, MoveIn)
            ]
        );
        assert_eq!(
            new.kinds,
            kinds(&[
                BeforeMove,
                BeforeMoveIn,
                TurnEnd,
                BeforeMoveIn,
                BeforeMove,
                BeforeMoveIn,
                TurnEnd,
                BeforeMove,
                BeforeMoveIn,
                BeforeMove
            ])
        );
    }
}
