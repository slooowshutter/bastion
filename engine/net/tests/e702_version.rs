//! E702 (shared change S1, lead): the version range of CONTRACTS-7.md
//! section 2. A client of protocol 1 and a client of protocol 2 on one
//! host, on the local socket (the same handshake runs on the WebSocket).

use std::net::SocketAddr;
use std::path::PathBuf;
use std::time::Duration;

use bastion_core::Paths;
use bastion_net::carrier::{CarrierRx, CarrierTx};
use bastion_net::client::{self, Client, Credentials, Incoming, WsClientRx, WsClientTx};
use bastion_net::conn::{self, Host, Via};
use bastion_net::devices::DeviceStore;
use bastion_net::local::{self, LocalListener, LocalRx, LocalTx};
use bastion_net::version::{self, Choice};
use bastion_net::ws::{self, PeerIdentity};
use bastion_protocol::ids::{StreamName, new_id};
use bastion_protocol::message::{HostFrame, decode_host, encode_client};
use bastion_protocol::pb::client_message::Body as FromClient;
use bastion_protocol::pb::command::Body as Command;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::host_event::Event;
use bastion_protocol::pb::host_message::Body as FromHost;
use bastion_protocol::pb::{self, ErrorCode, RejectCode, ResetReason};
use bastion_protocol::{PROTOCOL_VERSION, PROTOCOL_VERSION_MIN};
use bastion_term::registry::{Registry, RegistryOptions};
use bytes::Bytes;
use tokio::sync::watch;

const PATIENCE: Duration = Duration::from_secs(20);
const BUILD: &str = bastion_core::BUILD;

/// The carrier of a case.
#[derive(Debug, Clone, Copy, PartialEq)]
enum Wire {
    Local,
    Ws,
}

/// Every peer is the owner (CONTRACTS.md 11.1 is not what these tests check).
struct Owner;

impl PeerIdentity for Owner {
    async fn is_owner(&self, _peer: SocketAddr) -> bool {
        true
    }
}

struct TestHost {
    _dir: tempfile::TempDir,
    _stopping: watch::Sender<bool>,
    socket: PathBuf,
    ws: SocketAddr,
    registry: Registry,
    credentials: Credentials,
}

impl TestHost {
    async fn start() -> TestHost {
        let dir = tempfile::Builder::new()
            .prefix("pw702")
            .tempdir_in("/tmp")
            .expect("temp dir in /tmp");
        let paths = Paths::new(dir.path());
        let mut options = RegistryOptions::new(paths.clone());
        options.shell = vec!["/bin/sh".into()];
        let registry = Registry::load(options).await.expect("the registry loads");
        let devices = DeviceStore::open(&paths.devices_file()).expect("the device store");
        let device_id = new_id();
        let token = devices.issue(&device_id, "test device").expect("a token");
        let (stopping, stopped) = watch::channel(false);
        let host = Host {
            name: "Test Host".into(),
            build: BUILD.into(),
            devices,
            registry: registry.clone(),
            stopping: stopped,
        };
        let socket = paths.socket();
        let listener = LocalListener::bind(&socket).expect("the local socket");
        let local_host = host.clone();
        tokio::spawn(async move {
            while let Ok((rx, tx)) = listener.accept().await {
                tokio::spawn(conn::serve(rx, tx, "local test client".into(), Via::Local, local_host.clone()));
            }
        });
        let ws = ws::listen_on_loopback_for_tests(Owner, host).await.expect("the test listener");
        TestHost {
            _dir: dir,
            _stopping: stopping,
            socket,
            ws,
            registry,
            credentials: Credentials {
                device_id,
                token,
                build: BUILD.into(),
            },
        }
    }

    /// The `hello` of a client of protocol 1 of another build: it has no
    /// `protocol_min` and no `client_nonce`.
    fn hello_v1(&self) -> pb::Hello {
        pb::Hello {
            protocol: 1,
            build: "an-old-build".into(),
            device_id: self.credentials.device_id.clone(),
            token: self.credentials.token.clone(),
            session_id: new_id(),
            ..Default::default()
        }
    }

    async fn raw(&self) -> Raw {
        self.raw_on(Wire::Local).await
    }

    async fn raw_on(&self, wire: Wire) -> Raw {
        match wire {
            Wire::Local => {
                let (rx, tx) = local::connect(&self.socket).await.expect("connect");
                Raw::Local(rx, tx)
            }
            Wire::Ws => {
                let url = format!("ws://{}{}", self.ws, ws::SOCKET_PATH);
                let (rx, tx) = client::dial_ws(&url).await.expect("connect");
                Raw::Ws(rx, tx)
            }
        }
    }

    /// A client of protocol 1, after its `welcome`.
    async fn v1(&self, resume: Vec<pb::Subscribe>) -> (Raw, pb::Welcome) {
        let mut raw = self.raw().await;
        raw.send(FromClient::Hello(pb::Hello { resume, ..self.hello_v1() })).await;
        match raw.message().await {
            Some(FromHost::Welcome(welcome)) => (raw, welcome),
            other => panic!("not a welcome: {other:?}"),
        }
    }

    async fn v2(&self) -> Client {
        Client::connect_local(&self.socket, &self.credentials)
            .await
            .expect("the handshake works")
    }

    /// Publishes one event with a change of the snapshot.
    fn publish(&self, event: Event) {
        self.registry.publish(|snapshot| {
            match &event {
                Event::PairOfferUpserted(offer) => snapshot.pair_offer = Some(offer.clone()),
                Event::PairOfferEnded(_) => snapshot.pair_offer = None,
                Event::ProjectUpserted(project) => snapshot.projects.push(project.clone()),
                _ => {}
            }
            Some(event)
        });
    }
}

/// A carrier with no client code: it speaks protocol 1, or sends what a good
/// client never sends.
enum Raw {
    Local(LocalRx, LocalTx),
    Ws(WsClientRx, WsClientTx),
}

impl Raw {
    async fn send(&mut self, body: FromClient) {
        let frame = encode_client(&pb::ClientMessage { body: Some(body) }).expect("encodes");
        self.send_bytes(frame).await;
    }

    async fn send_bytes(&mut self, frame: Vec<u8>) {
        let sent = match self {
            Raw::Local(_, tx) => tx.send(Bytes::from(frame)).await,
            Raw::Ws(_, tx) => tx.send(Bytes::from(frame)).await,
        };
        sent.expect("send");
    }

    /// The next message. `None`: the host closed.
    async fn message(&mut self) -> Option<FromHost> {
        loop {
            let received = match self {
                Raw::Local(rx, _) => tokio::time::timeout(PATIENCE, rx.recv()).await,
                Raw::Ws(rx, _) => tokio::time::timeout(PATIENCE, rx.recv()).await,
            }
            .expect("the host sent something or closed in time");
            match received {
                Ok(Some(frame)) => match decode_host(&frame).expect("a frame of the host decodes") {
                    HostFrame::Message(message) => return message.body,
                    HostFrame::Output { .. } => {}
                },
                Ok(None) | Err(_) => return None,
            }
        }
    }

    async fn command(&mut self, body: Command) -> pb::CommandResult {
        let command_id = new_id();
        self.send(FromClient::Command(pb::Command {
            command_id: command_id.clone(),
            body: Some(body),
        }))
        .await;
        loop {
            match self.message().await {
                Some(FromHost::CommandResult(result)) if result.command_id == command_id => return result,
                Some(_) => {}
                None => panic!("the host closed before the result"),
            }
        }
    }
}

fn project(id: &str) -> Event {
    Event::ProjectUpserted(pb::Project {
        project_id: id.into(),
        ..Default::default()
    })
}

fn offer() -> Event {
    Event::PairOfferUpserted(pb::PairOfferInfo {
        offer_id: new_id(),
        expires_ms: 1,
        created_by: new_id(),
        asker: None,
    })
}

fn offer_ended() -> Event {
    Event::PairOfferEnded(pb::PairOfferEnded {
        offer_id: new_id(),
        outcome: pb::PairOutcome::Canceled as i32,
    })
}

fn host_reset(body: Option<FromHost>, handle: u32) -> (u32, u64, pb::HostSnapshot) {
    match body {
        Some(FromHost::ResumeReset(reset)) => {
            assert_eq!((reset.handle, reset.reason), (handle, ResetReason::SnapshotOnly as i32));
            let Some(pb::resume_reset::State::Host(state)) = reset.state else {
                panic!("not a host reset")
            };
            (reset.epoch, state.seq, state.snapshot.expect("a snapshot"))
        }
        other => panic!("not a reset: {other:?}"),
    }
}

/// The next `host_event` of a client of protocol 2, as (seq, event).
async fn next_event(client: &mut Client) -> (u64, Event) {
    loop {
        let incoming = tokio::time::timeout(PATIENCE, client.next())
            .await
            .expect("an event in time")
            .expect("no error")
            .expect("the host stays");
        if let Incoming::Message(pb::HostMessage {
            body: Some(FromHost::HostEvent(event)),
        }) = incoming
        {
            return (event.seq, event.event.expect("an event"));
        }
    }
}

async fn next_raw_event(raw: &mut Raw) -> (u64, Event) {
    loop {
        match raw.message().await {
            Some(FromHost::HostEvent(event)) => return (event.seq, event.event.expect("an event")),
            Some(_) => {}
            None => panic!("the host closed"),
        }
    }
}

fn goodbye_code(body: Option<FromHost>) -> i32 {
    match body {
        Some(FromHost::Goodbye(goodbye)) => goodbye.error.expect("an error").code,
        other => panic!("not a goodbye: {other:?}"),
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e702_choose_version() {
    assert_eq!((PROTOCOL_VERSION, PROTOCOL_VERSION_MIN), (2, 1));
    // (protocol, protocol_min) of the client, and the choice (2.2).
    let cases = [
        ((1, 0), Choice::Speak(1)),
        ((1, 1), Choice::Speak(1)),
        ((2, 0), Choice::Speak(2)),
        ((2, 1), Choice::Speak(2)),
        ((2, 2), Choice::Speak(2)),
        ((3, 1), Choice::Speak(2)),
        ((3, 2), Choice::Speak(2)),
        ((3, 3), Choice::NoCommon),
        // 0 for `protocol_min` means the same as `protocol` (2.2 step 1).
        ((3, 0), Choice::NoCommon),
        ((4, 0), Choice::NoCommon),
        ((9, 4), Choice::NoCommon),
        ((0, 0), Choice::BadRange),
        ((0, 1), Choice::BadRange),
        ((1, 2), Choice::BadRange),
    ];
    for ((protocol, protocol_min), choice) in cases {
        assert_eq!(version::choose(protocol, protocol_min), choice, "{protocol} {protocol_min}");
    }

    let host = TestHost::start().await;
    // A client of protocol 1 with another build gets `welcome` with protocol 1.
    let (_v1, welcome) = host.v1(Vec::new()).await;
    assert_eq!((welcome.protocol, welcome.build.as_str()), (1, BUILD));
    // The tool and `bastion_net::client` speak 1 to 2: they get 2.
    let v2 = host.v2().await;
    assert_eq!(v2.welcome().protocol, 2);
    // A range that is not one: a bad frame.
    for (protocol, protocol_min) in [(0, 0), (1, 2)] {
        let mut raw = host.raw().await;
        raw.send(FromClient::Hello(pb::Hello {
            protocol,
            protocol_min,
            ..host.hello_v1()
        }))
        .await;
        assert_eq!(goodbye_code(raw.message().await), ErrorCode::BadFrame as i32);
        assert!(raw.message().await.is_none(), "the host closes");
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e702_reject_range_only_for_v2() {
    // A client that said 1 gets no range: version 1 has no such field.
    let old = version::reject(1, 0, "b");
    assert_eq!(
        (old.code, old.protocol_min, old.protocol_max),
        (RejectCode::UpdateRequired as i32, 0, 0)
    );
    assert_eq!(old.host_build, "b");
    assert!(old.signature.is_empty());
    // A client that said 2 or more gets the range of the host.
    let new = version::reject(4, 3, "b");
    assert_eq!((new.protocol_min, new.protocol_max), (1, 2));
    assert_eq!(new.message, "This client speaks protocol 3 to 4, this host 1 to 2.");
    let same = version::reject(3, 0, "b");
    assert_eq!((same.protocol_min, same.protocol_max), (1, 2));
    assert_eq!(same.message, "This client speaks protocol 3 to 3, this host 1 to 2.");

    // On the wire.
    let host = TestHost::start().await;
    let mut raw = host.raw().await;
    raw.send(FromClient::Hello(pb::Hello {
        protocol: 3,
        protocol_min: 3,
        ..host.hello_v1()
    }))
    .await;
    match raw.message().await {
        Some(FromHost::Reject(reject)) => assert_eq!(
            (reject.code, reject.host_build.as_str(), reject.protocol_min, reject.protocol_max),
            (RejectCode::UpdateRequired as i32, BUILD, 1, 2)
        ),
        other => panic!("not a reject: {other:?}"),
    }
    assert!(raw.message().await.is_none(), "the host closes after a reject");

    // The version comes before the device: a client with no token and no
    // version in common learns that it must update, not that it is unknown.
    let mut raw = host.raw().await;
    raw.send(FromClient::Hello(pb::Hello {
        protocol: 3,
        protocol_min: 3,
        device_id: String::new(),
        token: String::new(),
        ..host.hello_v1()
    }))
    .await;
    match raw.message().await {
        Some(FromHost::Reject(reject)) => assert_eq!(reject.code, RejectCode::UpdateRequired as i32),
        other => panic!("not a reject: {other:?}"),
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e702_v1_host_stream_renumbers() {
    let host = TestHost::start().await;
    // An offer lives before anyone subscribes.
    host.publish(offer());
    let (mut v1, _) = host.v1(Vec::new()).await;
    v1.send(FromClient::Subscribe(pb::Subscribe {
        handle: 1,
        stream: StreamName::Host.to_string(),
        position: None,
    }))
    .await;
    let (epoch, seq1, snapshot1) = host_reset(v1.message().await, 1);
    assert!(snapshot1.pair_offer.is_none(), "no offer in a snapshot of version 1");
    let mut v2 = host.v2().await;
    v2.subscribe(1, &StreamName::Host, None).await.expect("subscribe");
    let first = tokio::time::timeout(PATIENCE, v2.next()).await.expect("in time").expect("no error");
    let Some(Incoming::Message(pb::HostMessage { body })) = first else {
        panic!("not a message: {first:?}")
    };
    let (_, seq2, snapshot2) = host_reset(body, 1);
    assert!(snapshot2.pair_offer.is_some(), "version 2 sees the offer");
    assert_eq!(seq1, seq2);

    for event in [offer_ended(), project("a"), offer(), offer_ended(), project("b"), offer()] {
        host.publish(event);
    }
    // Version 2: every event, with the numbers of the engine.
    let mut kinds = Vec::new();
    for n in 1..=6 {
        let (seq, event) = next_event(&mut v2).await;
        assert_eq!(seq, seq2 + n);
        kinds.push(matches!(event, Event::ProjectUpserted(_)));
    }
    assert_eq!(kinds, [false, true, false, false, true, false]);
    // Version 1: the two projects only, numbered with no gap.
    for (n, id) in [(1, "a"), (2, "b")] {
        let (seq, event) = next_raw_event(&mut v1).await;
        assert_eq!(seq, seq1 + n, "the numbers of version 1 grow by 1");
        assert!(matches!(event, Event::ProjectUpserted(p) if p.project_id == id));
    }
    // Each connection counts its own events: one more event moves both by 1.
    host.publish(project("c"));
    assert_eq!(next_event(&mut v2).await.0, seq2 + 7);
    assert_eq!(next_raw_event(&mut v1).await.0, seq1 + 3);

    // A resume of version 1 sends its own number back. The `host` stream
    // reads no position: a new snapshot, and a new count from its `seq`.
    let (mut back, _) = host
        .v1(vec![pb::Subscribe {
            handle: 2,
            stream: StreamName::Host.to_string(),
            position: Some(pb::Position { epoch, at: seq1 + 3 }),
        }])
        .await;
    let (_, seq3, snapshot3) = host_reset(back.message().await, 2);
    assert_eq!(seq3, seq2 + 7, "the snapshot holds the seq of the engine");
    assert!(snapshot3.pair_offer.is_none());
    assert_eq!(snapshot3.projects.len(), 3);
    host.publish(offer_ended());
    host.publish(project("d"));
    let (seq, event) = next_raw_event(&mut back).await;
    assert_eq!(seq, seq3 + 1, "after a resume the count starts from the snapshot");
    assert!(matches!(event, Event::ProjectUpserted(p) if p.project_id == "d"));
}

#[tokio::test(flavor = "multi_thread")]
async fn e702_v1_gets_nothing_new() {
    let host = TestHost::start().await;
    let (mut v1, welcome) = host.v1(Vec::new()).await;
    assert_eq!(welcome.protocol, 1);
    let new_commands = [
        Command::AnswerPair(pb::AnswerPair::default()),
        Command::RegisterPush(pb::RegisterPush::default()),
        Command::RemovePush(pb::RemovePush {}),
        Command::SetPresence(pb::SetPresence::default()),
        Command::SetPushKey(pb::SetPushKey::default()),
        Command::BeginPairing(pb::BeginPairing {}),
        Command::EndPairing(pb::EndPairing::default()),
    ];
    for command in new_commands.clone() {
        match v1.command(command.clone()).await.result {
            Some(Outcome::Error(error)) => {
                assert_eq!(error.code, ErrorCode::InvalidArgument as i32, "{command:?}");
                assert_eq!(error.message, "This command needs protocol 2.");
            }
            other => panic!("{command:?}: not an error: {other:?}"),
        }
    }
    // A command of version 1 still works, on the same connection.
    let listed = v1.command(Command::ListTerminals(pb::ListTerminals {})).await;
    assert!(matches!(listed.result, Some(Outcome::Terminals(_))), "{listed:?}");
    // On version 2 the same commands pass the version check.
    let mut v2 = host.v2().await;
    for command in new_commands {
        let result = v2.command(command.clone()).await.expect("a result");
        if let Some(Outcome::Error(error)) = result.result {
            assert_ne!(error.message, "This command needs protocol 2.", "{command:?}");
        }
    }
}

/// The answer to a first frame of part 7 that reaches a card (E705 or E715):
/// `want` once the card is built; until then the card's `not_built` ends the
/// connection with no message (CONTRACTS-7.md 15.2, row 1 of 4.6). Changed by
/// S7b (second round) so that the test stays true when the cards are built.
fn built_or_closed(got: Option<FromHost>, want: impl Fn(&FromHost) -> bool, case: &str) {
    match got {
        None => {}
        Some(message) => assert!(want(&message), "{case}: {message:?}"),
    }
}

fn is_reject(message: &FromHost, code: RejectCode, text: &str) -> bool {
    matches!(message, FromHost::Reject(r)
        if r.code == code as i32 && r.message == text && r.signature.is_empty())
}

/// On the local socket a `pair_request` gets `PAIR_REFUSED` and a keyed
/// `hello` `UNKNOWN_DEVICE`, after the version check (CONTRACTS-7.md 3.2
/// step 3, 4.3 step 2); after `welcome` the frames of part 7 are bad frames
/// for good (15.2).
#[tokio::test(flavor = "multi_thread")]
async fn e702_new_frames_are_bad_frames() {
    let host = TestHost::start().await;
    let request = pb::PairRequest {
        protocol: 2,
        protocol_min: 2,
        ..Default::default()
    };
    let keyed = pb::Hello {
        protocol: 2,
        protocol_min: 2,
        build: BUILD.into(),
        session_id: new_id(),
        client_nonce: vec![7; 32],
        ..Default::default()
    };
    let mut raw = host.raw().await;
    raw.send(FromClient::PairRequest(request.clone())).await;
    built_or_closed(
        raw.message().await,
        |m| is_reject(m, RejectCode::PairRefused, "Pair on the tailnet."),
        "a pair_request on the local socket",
    );
    assert!(raw.message().await.is_none(), "the host closes");
    let mut raw = host.raw().await;
    raw.send(FromClient::Hello(keyed)).await;
    built_or_closed(
        raw.message().await,
        |m| is_reject(m, RejectCode::UnknownDevice, "A keyed device connects on the tailnet only."),
        "a keyed hello on the local socket",
    );
    assert!(raw.message().await.is_none(), "the host closes");
    // The version comes first, for `pair_request` too.
    let mut raw = host.raw().await;
    raw.send(FromClient::PairRequest(pb::PairRequest {
        protocol: 3,
        protocol_min: 3,
        ..request.clone()
    }))
    .await;
    assert!(matches!(raw.message().await, Some(FromHost::Reject(r)) if r.protocol_max == 2));
    // `key_proof` and `pair_cancel` are no first frame.
    for first in [
        FromClient::KeyProof(pb::KeyProof::default()),
        FromClient::PairCancel(pb::PairCancel::default()),
    ] {
        let mut raw = host.raw().await;
        raw.send(first).await;
        assert_eq!(goodbye_code(raw.message().await), ErrorCode::BadFrame as i32);
    }
    // After `welcome`, on both versions.
    for after in [
        FromClient::PairRequest(request),
        FromClient::KeyProof(pb::KeyProof::default()),
        FromClient::PairCancel(pb::PairCancel::default()),
    ] {
        let (mut v1, _) = host.v1(Vec::new()).await;
        v1.send(after.clone()).await;
        assert_eq!(goodbye_code(v1.message().await), ErrorCode::BadFrame as i32);
        let mut v2 = host.v2().await;
        let frame = encode_client(&pb::ClientMessage { body: Some(after) }).expect("encodes");
        v2.send_frame(frame).await.expect("send");
        loop {
            match tokio::time::timeout(PATIENCE, v2.next()).await.expect("in time") {
                Ok(Some(Incoming::Message(pb::HostMessage {
                    body: Some(FromHost::Goodbye(goodbye)),
                }))) => {
                    assert_eq!(goodbye.error.expect("an error").code, ErrorCode::BadFrame as i32);
                    break;
                }
                Ok(Some(_)) => {}
                other => panic!("no goodbye: {other:?}"),
            }
        }
    }
}

/// What 2.2 says for one range, worked out from the versions that each side
/// speaks, not with `version::choose`.
#[derive(Debug, PartialEq)]
enum Expected {
    BadFrame,
    UpdateRequired { range: (u32, u32) },
    Welcome(u32),
}

fn expected(protocol: u32, protocol_min: u32) -> Expected {
    if protocol == 0 || protocol_min > protocol {
        return Expected::BadFrame;
    }
    let lowest = if protocol_min == 0 { protocol } else { protocol_min };
    let host = [1, 2];
    match (lowest..=protocol).filter(|v| host.contains(v)).max() {
        Some(version) => Expected::Welcome(version),
        None if protocol >= 2 => Expected::UpdateRequired { range: (1, 2) },
        None => Expected::UpdateRequired { range: (0, 0) },
    }
}

/// Every range from 0 to 4, on both carriers, with a good token and with
/// none (CONTRACTS-7.md 2.2).
#[tokio::test(flavor = "multi_thread")]
async fn e702_range_matrix_on_both_carriers() {
    let host = TestHost::start().await;
    for wire in [Wire::Local, Wire::Ws] {
        for protocol in 0..=4 {
            for protocol_min in 0..=4 {
                for token in [true, false] {
                    let case = format!("{wire:?} {protocol} {protocol_min} token {token}");
                    let mut hello = pb::Hello {
                        protocol,
                        protocol_min,
                        ..host.hello_v1()
                    };
                    if !token {
                        hello.token = String::new();
                    }
                    let mut raw = host.raw_on(wire).await;
                    raw.send(FromClient::Hello(hello)).await;
                    let answer = raw.message().await;
                    match (expected(protocol, protocol_min), answer) {
                        (Expected::BadFrame, Some(FromHost::Goodbye(goodbye))) => {
                            assert_eq!(goodbye.error.expect("an error").code, ErrorCode::BadFrame as i32, "{case}");
                        }
                        (Expected::UpdateRequired { range }, Some(FromHost::Reject(reject))) => {
                            assert_eq!(reject.code, RejectCode::UpdateRequired as i32, "{case}");
                            assert_eq!(reject.host_build, BUILD, "{case}");
                            assert_eq!((reject.protocol_min, reject.protocol_max), range, "{case}");
                            assert!(reject.signature.is_empty(), "{case}");
                            let lowest = if protocol_min == 0 { protocol } else { protocol_min };
                            assert_eq!(
                                reject.message,
                                format!("This client speaks protocol {lowest} to {protocol}, this host 1 to 2."),
                                "{case}"
                            );
                        }
                        (Expected::Welcome(version), Some(FromHost::Welcome(welcome))) if token => {
                            assert_eq!(welcome.protocol, version, "{case}");
                            continue;
                        }
                        (Expected::Welcome(_), Some(FromHost::Reject(reject))) if !token => {
                            // Byte for byte the reject of today.
                            let today = pb::Reject {
                                code: RejectCode::UnknownDevice as i32,
                                message: "unknown device or wrong token".into(),
                                ..Default::default()
                            };
                            assert_eq!(reject, today, "{case}");
                        }
                        (want, got) => panic!("{case}: wanted {want:?}, got {got:?}"),
                    }
                    assert!(raw.message().await.is_none(), "{case}: the host closes");
                }
            }
        }
    }
}

/// Pairing and a keyed `hello` exist from version 2 on: below it, the
/// host answers `reject` `UPDATE_REQUIRED` (CONTRACTS-7.md 3.2 and 4.3,
/// step 1); from 2 on the cards answer (E715: the local socket, then the
/// kind; E705: step 2, a keyed `hello` with a device ID is a bad frame).
#[tokio::test(flavor = "multi_thread")]
async fn e702_pairing_and_keys_need_version_2() {
    let host = TestHost::start().await;
    let request = |protocol| {
        FromClient::PairRequest(pb::PairRequest {
            protocol,
            build: BUILD.into(),
            device_id: new_id(),
            name: "phone".into(),
            client_nonce: vec![1; 32],
            ..Default::default()
        })
    };
    let keyed = |protocol| {
        FromClient::Hello(pb::Hello {
            protocol,
            build: BUILD.into(),
            device_id: new_id(),
            session_id: new_id(),
            client_nonce: vec![1; 32],
            ..Default::default()
        })
    };
    for wire in [Wire::Local, Wire::Ws] {
        for first in [request(1), keyed(1)] {
            let mut raw = host.raw_on(wire).await;
            raw.send(first.clone()).await;
            match raw.message().await {
                Some(FromHost::Reject(reject)) => {
                    assert_eq!(reject.code, RejectCode::UpdateRequired as i32, "{first:?}");
                    // A client that said 1 gets no range (2.4).
                    assert_eq!((reject.protocol_min, reject.protocol_max), (0, 0));
                }
                other => panic!("{wire:?} {first:?}: not a reject: {other:?}"),
            }
            assert!(raw.message().await.is_none(), "the host closes");
        }
        let refused = match wire {
            Wire::Local => "Pair on the tailnet.",
            Wire::Ws => "The kind is not known.",
        };
        let mut raw = host.raw_on(wire).await;
        raw.send(request(2)).await;
        built_or_closed(
            raw.message().await,
            |m| is_reject(m, RejectCode::PairRefused, refused),
            &format!("{wire:?} pair_request of version 2"),
        );
        assert!(raw.message().await.is_none(), "the host closes");
        // Step 2 comes before step 3; the message belongs to E705.
        let mut raw = host.raw_on(wire).await;
        raw.send(keyed(2)).await;
        built_or_closed(
            raw.message().await,
            |m| matches!(m, FromHost::Goodbye(g) if g.error.as_ref().map(|e| e.code) == Some(ErrorCode::BadFrame as i32)),
            &format!("{wire:?} keyed hello of version 2"),
        );
        assert!(raw.message().await.is_none(), "the host closes");
    }
}

/// Junk in the first frames that part 7 adds: no panic, no hang, a bad frame
/// or a reject, and the host serves the next client.
#[tokio::test(flavor = "multi_thread")]
async fn e702_garbage_first_frames() {
    let host = TestHost::start().await;
    let big = vec![0xAB; bastion_core::limits::MAX_HELLO_BYTES];
    let firsts = [
        FromClient::PairRequest(pb::PairRequest::default()),
        FromClient::PairRequest(pb::PairRequest {
            protocol: u32::MAX,
            protocol_min: u32::MAX,
            ..Default::default()
        }),
        FromClient::PairRequest(pb::PairRequest {
            protocol: 2,
            kind: 99,
            device_id: "not an id".into(),
            public_key: vec![0; 3],
            proof: vec![9; 5000],
            ..Default::default()
        }),
        FromClient::PairRequest(pb::PairRequest {
            protocol: 2,
            kind: -5,
            client_nonce: big.clone(),
            ..Default::default()
        }),
        FromClient::Hello(pb::Hello {
            protocol: 2,
            client_nonce: vec![1],
            ..Default::default()
        }),
        FromClient::Hello(pb::Hello {
            protocol: 2,
            client_nonce: vec![1; 30_000],
            device_id: "junk".into(),
            resume: vec![pb::Subscribe {
                handle: 0,
                stream: "host".into(),
                position: None,
            }],
            ..Default::default()
        }),
        FromClient::KeyProof(pb::KeyProof {
            device_id: new_id(),
            signature: vec![1; 64],
            resume: Vec::new(),
        }),
        FromClient::PairCancel(pb::PairCancel { proof: vec![1; 32] }),
    ];
    for wire in [Wire::Local, Wire::Ws] {
        for first in &firsts {
            let mut raw = host.raw_on(wire).await;
            raw.send(first.clone()).await;
            match raw.message().await {
                Some(FromHost::Goodbye(goodbye)) => {
                    assert_eq!(goodbye.error.expect("an error").code, ErrorCode::BadFrame as i32)
                }
                Some(FromHost::Reject(reject)) => assert!(
                    [RejectCode::UpdateRequired as i32, RejectCode::PairRefused as i32].contains(&reject.code),
                    "{wire:?}: {reject:?}"
                ),
                // A frame that reaches a card not built yet (15.2).
                None => {}
                other => panic!("{wire:?}: {other:?}"),
            }
            assert!(raw.message().await.is_none(), "the host closes");
        }
        // Bytes that are no message at all.
        let mut raw = host.raw_on(wire).await;
        raw.send_bytes(vec![0xFF; 40]).await;
        assert_eq!(goodbye_code(raw.message().await), ErrorCode::BadFrame as i32);
    }
    // The host is fine.
    assert_eq!(host.v2().await.welcome().protocol, 2);
}

/// The `host` stream of version 1 after `Lagged`: one more reset, never with
/// a number below the last one, and no gap and no offer after it.
#[tokio::test(flavor = "multi_thread")]
async fn e702_v1_host_stream_after_lag() {
    let host = TestHost::start().await;
    let (mut v1, _) = host.v1(Vec::new()).await;
    v1.send(FromClient::Subscribe(pb::Subscribe {
        handle: 1,
        stream: StreamName::Host.to_string(),
        position: None,
    }))
    .await;
    let (_, mut last, _) = host_reset(v1.message().await, 1);
    // The client reads nothing while the engine publishes far more than the
    // buffer of the `host` stream holds.
    for i in 0..3_000 {
        host.publish(match i % 3 {
            0 => offer(),
            1 => offer_ended(),
            _ => project(&format!("p{i:060}")),
        });
    }
    // Read until the reset of the lag.
    loop {
        match v1.message().await {
            Some(FromHost::ResumeReset(reset)) => {
                let (_, seq, snapshot) = host_reset(Some(FromHost::ResumeReset(reset)), 1);
                assert!(seq >= last, "a reset at {seq} after {last}");
                assert!(snapshot.pair_offer.is_none());
                last = seq;
                break;
            }
            Some(FromHost::HostEvent(event)) => {
                assert_eq!(event.seq, last + 1, "no gap");
                assert!(matches!(event.event, Some(Event::ProjectUpserted(_))), "version 1 got {event:?}");
                last = event.seq;
            }
            Some(_) => {}
            None => panic!("the host closed"),
        }
    }
    // After it, the count starts again from the seq of its snapshot.
    for event in [offer(), project("x"), offer_ended(), project("end")] {
        host.publish(event);
    }
    for id in ["x", "end"] {
        let (seq, event) = next_raw_event(&mut v1).await;
        assert_eq!(seq, last + 1, "no gap after the reset");
        assert!(matches!(event, Event::ProjectUpserted(p) if p.project_id == id));
        last = seq;
    }
}
