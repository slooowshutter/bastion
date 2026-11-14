//! Cards E7 and E8 (lead). One connection of a client, on any carrier:
//! the handshake, the pings, the subscriptions and the commands.
//! CONTRACTS.md section 4.

use std::collections::{HashMap, HashSet};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use bytes::Bytes;
use pitwall_core::{EngineError, limits};
use pitwall_protocol::frame;
use pitwall_protocol::ids::StreamName;
use pitwall_protocol::message::{ClientFrame, decode_client, encode_host};
use pitwall_protocol::pb::client_message::Body as FromClient;
use pitwall_protocol::pb::host_message::Body as FromHost;
use pitwall_protocol::pb::{self, ErrorCode};
use pitwall_term::registry::{Caller, Registry};
use pitwall_term::resume;
use pitwall_term::session::TerminalSession;
use tokio::sync::{broadcast, mpsc, oneshot, watch};
use tokio::task::JoinHandle;

use crate::carrier::{CarrierError, CarrierRx, CarrierTx};
use crate::devices::{CLI_DEVICE_ID, DeviceCheck, DeviceStore};
use crate::version::{self, Choice, HostNumbers};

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
type Outbox = mpsc::Sender<Bytes>;

struct Subscription {
    task: JoinHandle<()>,
    /// Set for a `term:` stream: where input of this handle goes.
    session: Option<TerminalSession>,
}

/// Serves one connection until it ends: waits for `hello`, answers `welcome`
/// or `reject`, then handles pings, subscribes, commands and input frames.
/// `peer` names the other side in the log.
pub async fn serve<R: CarrierRx, T: CarrierTx>(mut rx: R, tx: T, peer: String, via: Via, host: Host) {
    let (outbox, queue) = mpsc::channel::<Bytes>(64);
    let mut writer = tokio::spawn(write_loop(tx, queue));
    let mut subscriptions = Subscriptions::default();
    // Commands run one at a time, in the order of their arrival, in a task of
    // their own: a slow command holds up neither the pings nor the order.
    let (commands, waiting) = mpsc::channel::<pb::Command>(COMMAND_QUEUE);
    // The caller and the version of the connection are known after a good
    // `hello`; no command comes before it.
    let (caller_tx, caller_rx) = oneshot::channel::<(Caller, u32)>();
    tokio::spawn(command_loop(host.registry.clone(), caller_rx, waiting, outbox.clone()));

    let end = run(&mut rx, &outbox, &commands, &peer, via, host, &mut subscriptions, caller_tx).await;
    for (_, subscription) in subscriptions.live.drain() {
        subscription.task.abort();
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
    registry: Registry,
    caller: oneshot::Receiver<(Caller, u32)>,
    mut waiting: mpsc::Receiver<pb::Command>,
    outbox: Outbox,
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
            send_result(&outbox, refused).await;
            continue;
        }
        // The commands of part 2 belong to the engine above the registry
        // (CONTRACTS-2.md section 5). One that may take long (a clone of
        // half an hour) runs beside the later commands of this connection.
        let result = match registry.upper().filter(|upper| upper.takes(&command, local)) {
            Some(upper) if upper.beside(&command) => {
                let (outbox, caller) = (outbox.clone(), caller.clone());
                tokio::spawn(async move {
                    let result = upper.execute_from(command, &caller).await;
                    send_result(&outbox, result).await;
                });
                continue;
            }
            Some(upper) => upper.execute_from(command, &caller).await,
            None => registry.execute(command).await,
        };
        send_result(&outbox, result).await;
    }
    if let Some(upper) = registry.upper() {
        upper.connection_closed(&caller);
    }
}

/// Sends the result of a command. One that fits in no message frame is
/// answered with an error for that command: a client must not wait for ever
/// for a result that cannot come.
async fn send_result(outbox: &Outbox, result: pb::CommandResult) {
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
// The handshake hands the caller to the command loop: one argument more
// than the lint allows, and no struct would be clearer.
#[allow(clippy::too_many_arguments)]
async fn run<R: CarrierRx>(
    rx: &mut R,
    outbox: &Outbox,
    commands: &mpsc::Sender<pb::Command>,
    peer: &str,
    via: Via,
    mut host: Host,
    subscriptions: &mut Subscriptions,
    caller_tx: oneshot::Sender<(Caller, u32)>,
) -> Result<&'static str, EngineError> {
    // The handshake (CONTRACTS.md sections 4.1 and 4.2).
    let first = match tokio::time::timeout(limits::HANDSHAKE_TIMEOUT, rx.recv()).await {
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
    if pairing.is_some() {
        // S7b replaces this line with the call of `pair_wire.rs` (card E715).
        return Err(bad_frame("the first frame must be hello"));
    }
    if !hello.client_nonce.is_empty() {
        // S7b replaces this line with the call of `keyed.rs` (card E705).
        return Err(bad_frame("the first frame must be hello"));
    }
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
        DeviceCheck::Ok => {}
        DeviceCheck::Unknown => {
            let _ = send(outbox, reject(pb::RejectCode::UnknownDevice, "unknown device or wrong token")).await;
            return Ok("rejected: unknown device");
        }
        DeviceCheck::Revoked => {
            let _ = send(outbox, reject(pb::RejectCode::Revoked, "this device was revoked")).await;
            return Ok("rejected: revoked");
        }
    }
    if hello.build != host.build {
        // The build is information, not a check (CONTRACTS-7.md 2.1 rule 2).
        tracing::info!(
            peer,
            client_build = hello.build,
            host_build = host.build,
            "the client has another build"
        );
    }
    tracing::info!(
        peer,
        device = hello.device_id,
        session = hello.session_id,
        version,
        "connection ready"
    );
    let caller = Caller {
        device_id: hello.device_id.clone(),
        local: via == Via::Local,
        connection: NEXT_CONNECTION.fetch_add(1, Ordering::Relaxed),
    };
    // The command loop ends at once when it is gone, and then nothing waits.
    let _ = caller_tx.send((caller.clone(), version));
    send(outbox, FromHost::Welcome(welcome(&host, version))).await?;
    for subscribe in hello.resume {
        subscribe_to(subscribe, &host, &caller, version, outbox, subscriptions).await?;
    }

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
                Some(FromClient::Subscribe(subscribe)) => subscribe_to(subscribe, &host, &caller, version, outbox, subscriptions).await?,
                Some(FromClient::Unsubscribe(unsubscribe)) => {
                    if let Some(subscription) = u16::try_from(unsubscribe.handle).ok().and_then(|h| subscriptions.live.remove(&h)) {
                        subscription.task.abort();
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
        },
        StreamName::Device => Subscription {
            task: tokio::spawn(device_stream(host.registry.clone(), caller.clone(), handle, outbox.clone())),
            session: None,
        },
        StreamName::Git(id) => Subscription {
            task: tokio::spawn(git_stream(host.registry.clone(), id, handle, outbox.clone())),
            session: None,
        },
        StreamName::Session(id) => Subscription {
            task: tokio::spawn(session_stream(
                host.registry.clone(),
                id,
                handle,
                subscribe.position,
                outbox.clone(),
            )),
            session: None,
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
                Ok((seq, event)) => {
                    let Some(seq) = numbers.number(seq, &event) else {
                        continue;
                    };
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
async fn git_stream(registry: Registry, workspace_id: String, handle: u16, outbox: Outbox) {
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
    let state = states.borrow_and_update().clone();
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
        let state = states.borrow_and_update().clone();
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
/// has no position. When the upper engine ends the events, the device tool
/// is off for this device.
async fn device_stream(registry: Registry, caller: Caller, handle: u16, outbox: Outbox) {
    let handle = u32::from(handle);
    let ended = |error: EngineError| {
        FromHost::StreamError(pb::StreamError {
            handle,
            error: Some(error.to_pb()),
            ended: true,
        })
    };
    let watched = match registry.upper() {
        Some(upper) => upper.watch_device(&caller).await,
        None => Err(EngineError::new(ErrorCode::FailedPrecondition, "no device stream on this engine")),
    };
    let mut subscription = match watched {
        Ok(subscription) => subscription,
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
    let off = EngineError::new(ErrorCode::FailedPrecondition, "The device tool is off for this device.");
    let _ = send(&outbox, ended(off)).await;
}

/// The `session:` stream of one subscriber (CONTRACTS-3.md section 11.2):
/// a reset or `resume_current`, the stored events that it does not hold,
/// then each event as it comes.
async fn session_stream(registry: Registry, chat_id: String, handle: u16, mut position: Option<pb::Position>, outbox: Outbox) {
    let handle = u32::from(handle);
    let ended = |error: EngineError| {
        FromHost::StreamError(pb::StreamError {
            handle,
            error: Some(error.to_pb()),
            ended: true,
        })
    };
    let event = |event: pb::AgentEvent| {
        FromHost::SessionEvent(pb::SessionEvent {
            handle,
            event: Some(event),
        })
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
            Some((reason, state)) => FromHost::ResumeReset(pb::ResumeReset {
                handle,
                epoch: subscription.epoch,
                reason: reason as i32,
                state: Some(pb::resume_reset::State::Session(state)),
            }),
            None => FromHost::ResumeCurrent(pb::ResumeCurrent { handle }),
        };
        if !deliver(first).await {
            return;
        }
        while let Some(stored) = subscription.replay.recv().await {
            let sent = match stored {
                Ok(stored) => deliver(event(stored)).await,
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
            if !deliver(event(open)).await {
                return;
            }
        }
        loop {
            match subscription.events.recv().await {
                Ok(live) => {
                    if !deliver(event(live)).await {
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
        os: pitwall_core::OS.to_string(),
        arch: pitwall_core::ARCH.to_string(),
        // "keeper": the terminals of this engine live through its restart
        // (CONTRACTS-2.md section 8.1).
        features: ["terminals"]
            .into_iter()
            .chain(host.registry.has_keeper_now().then_some("keeper"))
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

async fn send(outbox: &Outbox, body: FromHost) -> Result<(), EngineError> {
    let frame = encode_host(&pb::HostMessage { body: Some(body) }).map_err(|e| EngineError::internal("encoding a message", e))?;
    outbox.send(Bytes::from(frame)).await.map_err(|_| closed())
}

/// The carrier is gone. Nobody is left to tell.
fn closed() -> EngineError {
    EngineError::new(ErrorCode::Internal, "the connection is closed")
}

fn bad_frame(cause: impl std::fmt::Display) -> EngineError {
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
