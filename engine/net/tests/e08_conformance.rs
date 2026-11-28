//! The conformance suite of card E8 (lead): what a host must do on a
//! connection, whatever the carrier. CONTRACTS.md sections 4, 6.2 and 11.
//! Each case runs two times: on the local socket and on the WebSocket.
//!
//! With `BASTION_ENGINE=<path of bastiond>` the cases run against that binary
//! (card E11), which the test starts with the role `local`. Only the cases
//! of the local socket can run then: `cargo test ... local_socket::`.

use std::net::SocketAddr;
use std::path::PathBuf;
use std::time::Duration;

use bytes::Bytes;
use bastion_core::{Paths, limits};
use bastion_net::carrier::{CarrierError, CarrierRx, CarrierTx};
use bastion_net::client::{self, Client, ClientError, Credentials, Incoming, WsClientRx, WsClientTx};
use bastion_net::conn::{self, Host, Via};
use bastion_net::devices::{CLI_DEVICE_ID, DeviceStore};
use bastion_net::local::{self, LocalListener, LocalRx, LocalTx};
use bastion_net::ws::{self, PeerIdentity};
use bastion_protocol::frame::{FLAG_SNAPSHOT, MAX_MESSAGE_FRAME};
use bastion_protocol::ids::{StreamName, is_valid_id, new_id};
use bastion_protocol::message::{HostFrame, decode_host, encode_client};
use bastion_protocol::pb::client_message::Body as FromClient;
use bastion_protocol::pb::command::Body as Command;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::host_event::Event;
use bastion_protocol::pb::host_message::Body as FromHost;
use bastion_protocol::pb::{self, ErrorCode, RejectCode, ResetReason};
use bastion_term::registry::{Registry, RegistryOptions};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::sync::watch;

const PATIENCE: Duration = Duration::from_secs(40);
const BUILD: &str = bastion_core::BUILD;

/// The carrier of a case.
#[derive(Debug, Clone, Copy, PartialEq)]
enum Wire {
    Local,
    Ws,
}

/// Says "owner" or "not the owner" for every peer.
struct Fixed(bool);

impl PeerIdentity for Fixed {
    async fn is_owner(&self, _peer: SocketAddr) -> bool {
        self.0
    }
}

/// An engine for one test: a registry, a device, and both listeners.
struct TestHost {
    _dir: tempfile::TempDir,
    socket: PathBuf,
    ws: SocketAddr,
    devices: DeviceStore,
    host_id: String,
    engine: Engine,
    credentials: Credentials,
}

/// Where the engine of a test runs.
enum Engine {
    Inside {
        registry: Registry,
        stopping: watch::Sender<bool>,
    },
    /// The binary `bastiond`, as a child process.
    Binary(std::process::Child),
}

impl Drop for TestHost {
    fn drop(&mut self) {
        if let Engine::Binary(child) = &mut self.engine {
            let _ = child.kill();
            let _ = child.wait();
        }
    }
}

impl TestHost {
    async fn start() -> TestHost {
        TestHost::start_with_owner(true).await
    }

    async fn start_with_owner(owner: bool) -> TestHost {
        let dir = tempfile::Builder::new().prefix("pw").tempdir_in("/tmp").expect("temp dir in /tmp");
        let paths = Paths::new(dir.path());
        if let Some(binary) = std::env::var_os("BASTION_ENGINE") {
            return TestHost::start_binary(dir, paths, binary).await;
        }
        let mut options = RegistryOptions::new(paths.clone());
        options.shell = vec!["/bin/sh".into()];
        options.session.step_wait = Duration::from_millis(300);
        let registry = Registry::load(options).await.expect("the registry loads");
        let devices = DeviceStore::open(&paths.devices_file()).expect("the device store");
        let device_id = new_id();
        let token = devices.issue(&device_id, "test device").expect("a token");
        let (stopping, stopped) = watch::channel(false);
        let host = Host {
            name: "Test Host".into(),
            build: BUILD.into(),
            devices: devices.clone(),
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
        let ws = ws::listen_on_loopback_for_tests(Fixed(owner), host)
            .await
            .expect("the test listener");
        TestHost {
            _dir: dir,
            socket,
            ws,
            devices,
            host_id: registry.host_id(),
            engine: Engine::Inside { registry, stopping },
            credentials: Credentials {
                device_id,
                token,
                build: BUILD.into(),
            },
        }
    }

    /// Starts the binary `bastiond` on a new root and waits for its socket.
    async fn start_binary(dir: tempfile::TempDir, paths: Paths, binary: std::ffi::OsString) -> TestHost {
        let mut child = std::process::Command::new(&binary)
            .args(["--role", "local", "--name", "Test Host", "--root"])
            .arg(dir.path())
            .env("SHELL", "/bin/sh")
            // An engine that a failed test leaves behind must not hold the
            // output of the test run open.
            .stdin(std::process::Stdio::null())
            .stdout(std::process::Stdio::null())
            .stderr(std::process::Stdio::null())
            .spawn()
            .unwrap_or_else(|error| panic!("{binary:?} does not start: {error}"));
        let socket = paths.socket();
        let started = tokio::time::Instant::now();
        // From part 2 the host ID is in the store (CONTRACTS-2.md section
        // 2). An engine that answers on its socket has written it.
        let host_id = || {
            bastion_store::Store::open_read_only(&paths.store())
                .ok()
                .and_then(|store| store.engine_value("host_id").ok().flatten())
        };
        while !(socket.exists() && paths.store().exists() && host_id().is_some()) {
            if started.elapsed() >= Duration::from_secs(10) {
                // A case that gives up stops its engine: under load, engines
                // left behind made every later case too slow (33 of them in
                // one gate run).
                let _ = child.kill();
                let _ = child.wait();
                panic!("the engine was not ready in 10 seconds");
            }
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
        let devices = DeviceStore::open(&paths.devices_file()).expect("the device store");
        let device_id = new_id();
        let token = devices.issue(&device_id, "test device").expect("a token");
        let state = serde_json::json!({ "host_id": host_id().expect("the host ID of the store") });
        TestHost {
            _dir: dir,
            socket,
            // No WebSocket: the role `local` has none.
            ws: SocketAddr::from(([0, 0, 0, 0], 0)),
            devices,
            host_id: state["host_id"].as_str().expect("host_id").to_string(),
            engine: Engine::Binary(child),
            credentials: Credentials {
                device_id,
                token,
                build: BUILD.into(),
            },
        }
    }

    /// Tells the engine to stop in the planned way.
    fn stop(&self) {
        match &self.engine {
            Engine::Inside { stopping, .. } => stopping.send(true).expect("the engine stops"),
            Engine::Binary(child) => {
                let status = std::process::Command::new("kill")
                    .args(["-TERM", &child.id().to_string()])
                    .status()
                    .expect("kill runs");
                assert!(status.success());
            }
        }
    }

    fn url(&self) -> String {
        format!("ws://{}{}", self.ws, ws::SOCKET_PATH)
    }

    async fn connect_as(&self, wire: Wire, credentials: &Credentials) -> Result<Client, ClientError> {
        match wire {
            Wire::Local => Client::connect_local(&self.socket, credentials).await,
            Wire::Ws => Client::connect_ws(&self.url(), credentials).await,
        }
    }

    async fn connect(&self, wire: Wire) -> Client {
        self.connect_as(wire, &self.credentials).await.expect("the handshake works")
    }

    /// A carrier with no handshake, for what a good client never does.
    async fn raw(&self, wire: Wire) -> Raw {
        match wire {
            Wire::Local => {
                let (rx, tx) = local::connect(&self.socket).await.expect("connect");
                Raw::Local(rx, tx)
            }
            Wire::Ws => {
                let (rx, tx) = client::dial_ws(&self.url()).await.expect("connect");
                Raw::Ws(rx, tx)
            }
        }
    }

    fn hello(&self) -> pb::Hello {
        pb::Hello {
            protocol: 1,
            build: BUILD.into(),
            device_id: self.credentials.device_id.clone(),
            token: self.credentials.token.clone(),
            session_id: new_id(),
            resume: Vec::new(),
            ..Default::default()
        }
    }
}

enum Raw {
    Local(LocalRx, LocalTx),
    Ws(WsClientRx, WsClientTx),
}

impl Raw {
    async fn send(&mut self, frame: Vec<u8>) -> Result<(), CarrierError> {
        match self {
            Raw::Local(_, tx) => tx.send(Bytes::from(frame)).await,
            Raw::Ws(_, tx) => tx.send(Bytes::from(frame)).await,
        }
    }

    async fn send_message(&mut self, body: FromClient) {
        let frame = encode_client(&pb::ClientMessage { body: Some(body) }).expect("encodes");
        self.send(frame).await.expect("send");
    }

    /// The next message. `None`: the host closed, in the normal way or not.
    async fn message(&mut self, within: Duration) -> Option<FromHost> {
        let received = match self {
            Raw::Local(rx, _) => tokio::time::timeout(within, rx.recv()).await,
            Raw::Ws(rx, _) => tokio::time::timeout(within, rx.recv()).await,
        };
        match received.unwrap_or_else(|_| panic!("the host sent nothing and did not close in {within:?}")) {
            Ok(Some(frame)) => match decode_host(&frame).expect("a frame of the host decodes") {
                HostFrame::Message(message) => message.body,
                HostFrame::Output { .. } => panic!("output before a subscribe"),
            },
            Ok(None) | Err(_) => None,
        }
    }
}

async fn next_message(client: &mut Client) -> FromHost {
    loop {
        match tokio::time::timeout(PATIENCE, client.next())
            .await
            .expect("a message in time")
            .expect("no error")
            .expect("the host stays")
        {
            Incoming::Message(pb::HostMessage { body: Some(body) }) => return body,
            Incoming::Message(_) => panic!("a message with no body"),
            Incoming::Output { .. } => {}
        }
    }
}

fn terminal_of(result: pb::CommandResult) -> pb::TerminalInfo {
    match result.result {
        Some(Outcome::Terminal(info)) => info,
        other => panic!("not a terminal: {other:?}"),
    }
}

async fn open(client: &mut Client) -> pb::TerminalInfo {
    terminal_of(
        client
            .command(Command::OpenTerminal(pb::OpenTerminal {
                folder: "/tmp".into(),
                cols: 80,
                rows: 24,
                ..Default::default()
            }))
            .await
            .expect("open"),
    )
}

/// What a viewer of one terminal stream holds.
#[derive(Default)]
struct Stream {
    epoch: u32,
    offset: u64,
    snapshot: Vec<u8>,
    bytes: Vec<u8>,
    answers: Vec<String>,
    errors: Vec<(ErrorCode, bool)>,
}

impl Stream {
    fn text(&self) -> String {
        String::from_utf8_lossy(&[self.snapshot.clone(), self.bytes.clone()].concat()).to_string()
    }

    /// Reads until `done` says so. Messages of other handles are dropped.
    async fn read(&mut self, client: &mut Client, handle: u16, mut done: impl FnMut(&Stream) -> bool) {
        while !done(self) {
            let incoming = tokio::time::timeout(PATIENCE, client.next())
                .await
                .expect("the stream goes on")
                .expect("no error")
                .expect("the host stays");
            match incoming {
                Incoming::Output { header, payload } if header.stream == handle => {
                    if header.flags & FLAG_SNAPSHOT != 0 {
                        assert_eq!(header.offset, self.snapshot.len() as u64, "snapshot parts in order");
                        self.snapshot.extend(payload);
                    } else {
                        assert_eq!(
                            (header.epoch, header.offset),
                            (self.epoch, self.offset),
                            "output continues where the viewer is"
                        );
                        self.offset += payload.len() as u64;
                        self.bytes.extend(payload);
                    }
                }
                Incoming::Message(pb::HostMessage { body: Some(body) }) => match body {
                    FromHost::ResumeCurrent(m) if m.handle == u32::from(handle) => self.answers.push("current".into()),
                    FromHost::ResumeDelta(m) if m.handle == u32::from(handle) => {
                        assert_eq!((m.epoch, m.from), (self.epoch, self.offset));
                        self.answers.push("delta".into());
                    }
                    FromHost::ResumeReset(m) if m.handle == u32::from(handle) => {
                        let Some(pb::resume_reset::State::Terminal(terminal)) = m.state else {
                            panic!("not a terminal reset")
                        };
                        self.answers
                            .push(format!("reset {:?}", ResetReason::try_from(m.reason).expect("a reason")));
                        (self.epoch, self.offset) = (m.epoch, terminal.offset);
                        self.snapshot.clear();
                        self.bytes.clear();
                    }
                    FromHost::StreamError(m) if m.handle == u32::from(handle) => {
                        self.errors
                            .push((ErrorCode::try_from(m.error.expect("an error").code).expect("a code"), m.ended));
                    }
                    _ => {}
                },
                _ => {}
            }
        }
    }
}

mod cases {
    use super::*;

    pub async fn welcome(wire: Wire) {
        let host = TestHost::start().await;
        let client = host.connect(wire).await;
        let welcome = client.welcome();
        assert!(is_valid_id(&welcome.host_id));
        assert_eq!(welcome.host_id, host.host_id);
        assert_eq!(
            (welcome.build.as_str(), welcome.host_name.as_str(), welcome.protocol),
            (BUILD, "Test Host", 2)
        );
        assert!(welcome.os == "macos" || welcome.os == "linux");
        assert!(welcome.arch == "arm64" || welcome.arch == "x86_64");
        assert_eq!(welcome.features, ["terminals", "move"]);
        assert!(welcome.host_time_ms > 1_700_000_000_000);
        let l = welcome.limits.expect("limits");
        assert_eq!(
            (l.max_terminal_frame_bytes, l.max_message_bytes, l.ping_interval_ms),
            (65_536, 1_048_576, 10_000)
        );
        assert_eq!(
            (l.resume_window_bytes, l.snapshot_lines, l.output_window_ms, l.input_max_age_ms),
            (33_554_432, 5_000, 5, 2_000)
        );
    }

    async fn rejected(wire: Wire, change: impl FnOnce(&TestHost, &mut Credentials), code: RejectCode) {
        let host = TestHost::start().await;
        let mut credentials = host.credentials.clone();
        change(&host, &mut credentials);
        match host.connect_as(wire, &credentials).await {
            Err(ClientError::Rejected(reject)) => {
                assert_eq!(reject.code, code as i32);
                assert!(!reject.message.is_empty());
                assert_eq!(reject.host_build, if code == RejectCode::UpdateRequired { BUILD } else { "" });
            }
            Err(other) => panic!("not a reject: {other}"),
            Ok(_) => panic!("the host took a client that it must refuse"),
        }
    }

    pub async fn build_differs_is_accepted(wire: Wire) {
        // The build is information, not a check (CONTRACTS-7.md 2.1 rule 2).
        let host = TestHost::start().await;
        let mut credentials = host.credentials.clone();
        credentials.build = "another-build".into();
        let client = host.connect_as(wire, &credentials).await.expect("another build is taken");
        assert_eq!((client.welcome().build.as_str(), client.welcome().protocol), (BUILD, 2));
    }

    pub async fn reject_protocol(wire: Wire) {
        let host = TestHost::start().await;
        let mut raw = host.raw(wire).await;
        raw.send_message(FromClient::Hello(pb::Hello {
            protocol: 3,
            protocol_min: 3,
            ..host.hello()
        }))
        .await;
        match raw.message(PATIENCE).await {
            Some(FromHost::Reject(reject)) => assert_eq!(
                (reject.code, reject.host_build.as_str(), reject.protocol_min, reject.protocol_max),
                (RejectCode::UpdateRequired as i32, BUILD, 1, 2)
            ),
            other => panic!("not a reject: {other:?}"),
        }
        assert!(raw.message(PATIENCE).await.is_none(), "the host closes after a reject");
    }

    pub async fn reject_unknown_device(wire: Wire) {
        rejected(wire, |_, c| c.device_id = new_id(), RejectCode::UnknownDevice).await;
    }

    pub async fn reject_wrong_token(wire: Wire) {
        // The same answer as for an unknown device: the host does not say which devices exist.
        rejected(wire, |_, c| c.token = "0".repeat(64), RejectCode::UnknownDevice).await;
    }

    pub async fn reject_revoked(wire: Wire) {
        rejected(
            wire,
            |host, c| host.devices.revoke(&c.device_id).expect("revoke"),
            RejectCode::Revoked,
        )
        .await;
    }

    pub async fn reject_not_hello(wire: Wire) {
        let host = TestHost::start().await;
        let mut raw = host.raw(wire).await;
        raw.send_message(FromClient::Ping(pb::Ping { nonce: 1 })).await;
        match raw.message(PATIENCE).await {
            Some(FromHost::Goodbye(goodbye)) => assert_eq!(goodbye.error.expect("an error").code, ErrorCode::BadFrame as i32),
            other => panic!("not a goodbye: {other:?}"),
        }
        assert!(raw.message(PATIENCE).await.is_none(), "the host closes");
    }

    pub async fn reject_silent(wire: Wire) {
        let host = TestHost::start().await;
        let mut raw = host.raw(wire).await;
        let started = std::time::Instant::now();
        assert!(
            raw.message(limits::HANDSHAKE_TIMEOUT + Duration::from_secs(8)).await.is_none(),
            "the host closes a silent client with no message"
        );
        assert!(
            started.elapsed() >= limits::HANDSHAKE_TIMEOUT - Duration::from_secs(1),
            "the host closed too early: {:?}",
            started.elapsed()
        );
    }

    pub async fn reject_too_large(wire: Wire) {
        let host = TestHost::start().await;
        // Before the handshake.
        let mut raw = host.raw(wire).await;
        let _ = raw.send(vec![0x01; MAX_MESSAGE_FRAME + 1]).await;
        match raw.message(PATIENCE).await {
            None => {}
            Some(FromHost::Goodbye(goodbye)) => assert_eq!(goodbye.error.expect("an error").code, ErrorCode::BadFrame as i32),
            other => panic!("the host must close after a frame over 1 MiB: {other:?}"),
        }
        // After the handshake.
        let mut client = host.connect(wire).await;
        let _ = client.send_frame(vec![0x01; MAX_MESSAGE_FRAME + 1]).await;
        loop {
            match tokio::time::timeout(PATIENCE, client.next())
                .await
                .expect("the host closes in time")
            {
                Ok(None) | Err(_) => break,
                Ok(Some(Incoming::Message(pb::HostMessage {
                    body: Some(FromHost::Goodbye(goodbye)),
                }))) => {
                    assert_eq!(goodbye.error.expect("an error").code, ErrorCode::BadFrame as i32);
                }
                Ok(Some(other)) => panic!("not a close: {other:?}"),
            }
        }
        // The host itself is fine.
        host.connect(wire).await.ping().await.expect("the host still answers");
    }

    pub async fn ping_and_second_hello(wire: Wire) {
        let host = TestHost::start().await;
        let mut client = host.connect(wire).await;
        let pong = client.ping().await.expect("pong");
        assert!(pong.host_time_ms > 1_700_000_000_000);
        // A second hello is a bad frame.
        let hello = encode_client(&pb::ClientMessage {
            body: Some(FromClient::Hello(host.hello())),
        })
        .expect("encodes");
        client.send_frame(hello).await.expect("send");
        match next_message(&mut client).await {
            FromHost::Goodbye(goodbye) => assert_eq!(goodbye.error.expect("an error").code, ErrorCode::BadFrame as i32),
            other => panic!("not a goodbye: {other:?}"),
        }
    }

    pub async fn ping_timeout(wire: Wire) {
        let host = TestHost::start().await;
        let mut client = host.connect(wire).await;
        let started = std::time::Instant::now();
        let wait = limits::PING_TIMEOUT + Duration::from_secs(8);
        match tokio::time::timeout(wait, client.next())
            .await
            .expect("the host closes a client that sends nothing")
            .expect("no error")
        {
            Some(Incoming::Message(pb::HostMessage {
                body: Some(FromHost::Goodbye(goodbye)),
            })) => {
                assert_eq!(goodbye.error.expect("an error").code, ErrorCode::PingTimeout as i32);
            }
            other => panic!("not a goodbye: {other:?}"),
        }
        assert!(
            started.elapsed() >= limits::PING_TIMEOUT - Duration::from_secs(1),
            "too early: {:?}",
            started.elapsed()
        );
    }

    pub async fn a_terminal_end_to_end(wire: Wire) {
        let host = TestHost::start().await;
        let mut client = host.connect(wire).await;
        let terminal = open(&mut client).await;
        let name = StreamName::Terminal(terminal.terminal_id.clone());

        client.subscribe(3, &name, None).await.expect("subscribe");
        let mut stream = Stream::default();
        stream.read(&mut client, 3, |s| !s.answers.is_empty()).await;
        assert_eq!(stream.answers, ["reset First"]);
        assert_eq!(stream.epoch, terminal.epoch);

        client.input(3, stream.epoch, b"echo conformance-$((6*7))\n").await.expect("input");
        stream.read(&mut client, 3, |s| s.text().contains("conformance-42")).await;

        // Input for another epoch: dropped, with a notice, and the stream goes on.
        client.input(3, stream.epoch + 1, b"echo must-not-run\n").await.expect("send");
        stream.read(&mut client, 3, |s| !s.errors.is_empty()).await;
        assert_eq!(stream.errors, [(ErrorCode::StaleEpoch, false)]);
        client.input(3, stream.epoch, b"echo still-here\n").await.expect("input");
        stream.read(&mut client, 3, |s| s.text().contains("still-here")).await;
        assert!(
            !stream.text().contains("must-not-run\r\nmust-not-run"),
            "stale input ran: {}",
            stream.text()
        );

        // A second connection resumes where the first one was: it gets the exact bytes.
        client.input(3, stream.epoch, b"echo before-the-cut\n").await.expect("input");
        stream.read(&mut client, 3, |s| s.text().contains("before-the-cut\r\n")).await;
        let (epoch, cut) = (stream.epoch, stream.offset);
        client.close().await;

        let mut writer = host.connect(wire).await;
        writer.subscribe(9, &name, None).await.expect("subscribe");
        let mut other = Stream::default();
        other.read(&mut writer, 9, |s| !s.answers.is_empty()).await;
        writer.input(9, epoch, b"echo while-away\n").await.expect("input");
        other.read(&mut writer, 9, |s| s.text().contains("while-away\r\n")).await;

        let mut back = host.connect(wire).await;
        back.subscribe(4, &name, Some(pb::Position { epoch, at: cut }))
            .await
            .expect("subscribe");
        stream.answers.clear();
        stream.read(&mut back, 4, |s| s.text().contains("while-away\r\n")).await;
        assert_eq!(
            stream.answers,
            ["delta"],
            "a viewer that was away gets the missing bytes, not a snapshot"
        );

        // Close: every subscription gets the rest, then NOT_FOUND with ended.
        let closed = back
            .command(Command::CloseTerminal(pb::CloseTerminal {
                terminal_id: terminal.terminal_id.clone(),
            }))
            .await
            .expect("close");
        assert!(matches!(closed.result, Some(Outcome::Done(_))));
        stream.read(&mut back, 4, |s| s.errors.last().is_some_and(|e| e.1)).await;
        assert_eq!(stream.errors.last(), Some(&(ErrorCode::NotFound, true)));
    }

    pub async fn subscribe_rules(wire: Wire) {
        let host = TestHost::start().await;
        let mut client = host.connect(wire).await;
        let terminal = open(&mut client).await;
        let name = StreamName::Terminal(terminal.terminal_id.clone());

        async fn refused(client: &mut Client, handle: u32, stream: &str) -> (ErrorCode, bool) {
            let frame = encode_client(&pb::ClientMessage {
                body: Some(FromClient::Subscribe(pb::Subscribe {
                    handle,
                    stream: stream.into(),
                    position: None,
                })),
            })
            .expect("encodes");
            client.send_frame(frame).await.expect("send");
            loop {
                if let FromHost::StreamError(error) = next_message(client).await
                    && error.handle == handle
                {
                    return (
                        ErrorCode::try_from(error.error.expect("an error").code).expect("a code"),
                        error.ended,
                    );
                }
            }
        }
        let term = name.to_string();
        assert_eq!(refused(&mut client, 0, &term).await, (ErrorCode::InvalidArgument, true), "handle 0");
        assert_eq!(
            refused(&mut client, 65_536, &term).await,
            (ErrorCode::InvalidArgument, true),
            "a handle over 65535"
        );
        assert_eq!(
            refused(&mut client, 11, "term:not-an-id").await,
            (ErrorCode::InvalidArgument, true),
            "a bad stream name"
        );
        assert_eq!(
            refused(&mut client, 12, "fs:x").await,
            (ErrorCode::InvalidArgument, true),
            "an unknown family"
        );
        assert_eq!(
            refused(&mut client, 13, &format!("term:{}", new_id())).await,
            (ErrorCode::NotFound, true),
            "no such terminal"
        );

        // A handle is used one time in a connection, also after an unsubscribe.
        client.subscribe(20, &name, None).await.expect("subscribe");
        let mut stream = Stream::default();
        stream.read(&mut client, 20, |s| !s.answers.is_empty()).await;
        assert_eq!(
            refused(&mut client, 20, &term).await,
            (ErrorCode::InvalidArgument, true),
            "a handle in use"
        );
        client.unsubscribe(20).await.expect("unsubscribe");
        assert_eq!(
            refused(&mut client, 20, &term).await,
            (ErrorCode::InvalidArgument, true),
            "a handle that was used before"
        );
        // A new handle works.
        client.subscribe(21, &name, None).await.expect("subscribe");
        let mut again = Stream::default();
        again.read(&mut client, 21, |s| !s.answers.is_empty()).await;
        assert_eq!(again.answers, ["reset First"]);
    }

    pub async fn host_stream_and_commands(wire: Wire) {
        let host = TestHost::start().await;
        let mut client = host.connect(wire).await;
        client.subscribe(1, &StreamName::Host, None).await.expect("subscribe");
        let (epoch, mut seq) = match next_message(&mut client).await {
            FromHost::ResumeReset(reset) => {
                assert_eq!((reset.handle, reset.reason), (1, ResetReason::SnapshotOnly as i32));
                let Some(pb::resume_reset::State::Host(state)) = reset.state else {
                    panic!("not a host reset")
                };
                assert!(state.snapshot.expect("a snapshot").terminals.is_empty());
                (reset.epoch, state.seq)
            }
            other => panic!("not a reset: {other:?}"),
        };
        assert_eq!(epoch, 1, "the first start of this engine");

        // The same command ID two times: one terminal, the same result.
        let command = pb::Command {
            command_id: new_id(),
            body: Some(Command::OpenTerminal(pb::OpenTerminal {
                folder: "/tmp".into(),
                cols: 90,
                rows: 30,
                ..Default::default()
            })),
        };
        let frame = encode_client(&pb::ClientMessage {
            body: Some(FromClient::Command(command.clone())),
        })
        .expect("encodes");
        client.send_frame(frame.clone()).await.expect("send");
        client.send_frame(frame).await.expect("send");
        let mut results = Vec::new();
        let mut upserted = None;
        while results.len() < 2 || upserted.is_none() {
            match next_message(&mut client).await {
                FromHost::CommandResult(result) if result.command_id == command.command_id => results.push(result),
                FromHost::HostEvent(event) => {
                    assert_eq!((event.handle, event.seq), (1, seq + 1), "host events count up by 1");
                    seq = event.seq;
                    if let Some(Event::TerminalUpserted(info)) = event.event
                        && info.state == pb::TerminalState::Running as i32
                    {
                        upserted = Some(info);
                    }
                }
                _ => {}
            }
        }
        assert_eq!(results[0], results[1]);
        let terminal = terminal_of(results[0].clone());
        assert_eq!(upserted.expect("an event").terminal_id, terminal.terminal_id);

        let listed = client.command(Command::ListTerminals(pb::ListTerminals {})).await.expect("list");
        match listed.result {
            Some(Outcome::Terminals(list)) => assert_eq!(list.terminals.len(), 1, "the repeated open made no second terminal"),
            other => panic!("not a list: {other:?}"),
        }

        client
            .command(Command::CloseTerminal(pb::CloseTerminal {
                terminal_id: terminal.terminal_id.clone(),
            }))
            .await
            .expect("close");
        loop {
            if let FromHost::HostEvent(event) = next_message(&mut client).await {
                assert_eq!(event.seq, seq + 1);
                seq = event.seq;
                if matches!(&event.event, Some(Event::TerminalRemoved(removed)) if removed.terminal_id == terminal.terminal_id) {
                    break;
                }
            }
        }

        // A second subscriber starts from a snapshot of now.
        let mut late = host.connect(wire).await;
        late.subscribe(1, &StreamName::Host, None).await.expect("subscribe");
        match next_message(&mut late).await {
            FromHost::ResumeReset(reset) => {
                let Some(pb::resume_reset::State::Host(state)) = reset.state else {
                    panic!("not a host reset")
                };
                assert!(state.seq >= seq);
                assert!(state.snapshot.expect("a snapshot").terminals.is_empty());
            }
            other => panic!("not a reset: {other:?}"),
        }
    }

    pub async fn goodbye_when_the_engine_stops(wire: Wire) {
        let host = TestHost::start().await;
        let mut client = host.connect(wire).await;
        client.ping().await.expect("pong");
        host.stop();
        match next_message(&mut client).await {
            FromHost::Goodbye(goodbye) => assert_eq!(goodbye.error.expect("an error").code, ErrorCode::ShuttingDown as i32),
            other => panic!("not a goodbye: {other:?}"),
        }
        assert!(
            tokio::time::timeout(PATIENCE, client.next())
                .await
                .expect("the host closes")
                .expect("no error")
                .is_none()
        );
    }

    pub async fn reject_a_large_first_frame(wire: Wire) {
        // A hello with 100 KiB of text: a valid message, over MAX_HELLO_BYTES.
        let host = TestHost::start().await;
        let mut raw = host.raw(wire).await;
        raw.send_message(FromClient::Hello(pb::Hello {
            protocol: 1,
            build: BUILD.into(),
            device_id: host.credentials.device_id.clone(),
            token: host.credentials.token.clone(),
            session_id: "x".repeat(100 * 1024),
            resume: Vec::new(),
            ..Default::default()
        }))
        .await;
        match raw.message(PATIENCE).await {
            Some(FromHost::Goodbye(goodbye)) => assert_eq!(goodbye.error.expect("an error").code, ErrorCode::BadFrame as i32),
            other => panic!("not a goodbye: {other:?}"),
        }
        assert!(raw.message(PATIENCE).await.is_none(), "the host closes");
    }

    pub async fn a_client_that_does_not_read_is_cut_off(wire: Wire) {
        let host = TestHost::start().await;
        let mut client = host.connect(wire).await;
        let terminal = open(&mut client).await;
        client
            .subscribe(5, &StreamName::Terminal(terminal.terminal_id.clone()), None)
            .await
            .expect("subscribe");
        let mut stream = Stream::default();
        stream.read(&mut client, 5, |s| s.epoch != 0).await;
        // Output without end.
        client.input(5, stream.epoch, b"yes\r").await.expect("input");

        // The client now reads nothing, but it still sends its pings: the
        // 25 seconds without a frame never come. The host must cut it off
        // all the same, when it has taken no frame for the ping timeout. The
        // client sees that as a ping that cannot be sent any more.
        let ping = || {
            encode_client(&pb::ClientMessage {
                body: Some(FromClient::Ping(pb::Ping { nonce: 7 })),
            })
            .expect("encodes")
        };
        // Under load the buffers between the two sides fill slowly, and the
        // 25 seconds start only when they are full.
        let patience = limits::PING_TIMEOUT + Duration::from_secs(65);
        let started = std::time::Instant::now();
        loop {
            if let Ok(Err(_)) = tokio::time::timeout(Duration::from_secs(1), client.send_frame(ping())).await {
                break;
            }
            assert!(
                started.elapsed() < patience,
                "the host still holds a client that did not read for {patience:?}"
            );
            tokio::time::sleep(Duration::from_secs(1)).await;
        }
        // What waits in the buffers has an end.
        let ended = tokio::time::timeout(Duration::from_secs(20), async { while let Ok(Some(_)) = client.next().await {} }).await;
        assert!(ended.is_ok(), "the stream of a cut connection has no end");

        // The engine itself is fine: a new connection works and closes the terminal.
        let mut second = host.connect(wire).await;
        second
            .command(Command::CloseTerminal(pb::CloseTerminal {
                terminal_id: terminal.terminal_id,
            }))
            .await
            .expect("close");
    }

    pub async fn commands_run_in_the_order_of_their_arrival(wire: Wire) {
        let host = TestHost::start().await;
        let mut client = host.connect(wire).await;
        let terminal = open(&mut client).await;
        let resize = |cols: u32, rows: u32| {
            encode_client(&pb::ClientMessage {
                body: Some(FromClient::Command(pb::Command {
                    command_id: new_id(),
                    body: Some(Command::ResizeTerminal(pb::ResizeTerminal {
                        terminal_id: terminal.terminal_id.clone(),
                        cols,
                        rows,
                    })),
                })),
            })
            .expect("encodes")
        };
        for round in 0..40u32 {
            // Two commands back to back, with no wait for the first result.
            let last = (100 + round, 30 + round % 10);
            client.send_frame(resize(90, 25)).await.expect("send");
            client.send_frame(resize(last.0, last.1)).await.expect("send");
            let listed = client.command(Command::ListTerminals(pb::ListTerminals {})).await.expect("list");
            let Some(Outcome::Terminals(list)) = listed.result else {
                panic!("not a list: {listed:?}");
            };
            assert_eq!(
                (list.terminals[0].cols, list.terminals[0].rows),
                last,
                "round {round}: the size of the second resize stays"
            );
        }
        client
            .command(Command::CloseTerminal(pb::CloseTerminal {
                terminal_id: terminal.terminal_id.clone(),
            }))
            .await
            .expect("close");
    }

    pub async fn the_cli_device_works_on_the_local_socket_only(wire: Wire) {
        let host = TestHost::start().await;
        let token = host.devices.issue(CLI_DEVICE_ID, "cli").expect("a token");
        let credentials = Credentials {
            device_id: CLI_DEVICE_ID.into(),
            token,
            build: BUILD.into(),
        };
        match (wire, host.connect_as(wire, &credentials).await) {
            (Wire::Local, Ok(_)) => {}
            (Wire::Ws, Err(ClientError::Rejected(reject))) => assert_eq!(reject.code, RejectCode::UnknownDevice as i32),
            (_, Ok(_)) => panic!("the cli device got in over the WebSocket"),
            (_, Err(error)) => panic!("the cli device was refused on the local socket: {error}"),
        }
    }
}

macro_rules! on_both_carriers {
    ($($name:ident => $case:ident),* $(,)?) => {
        mod local_socket {
            $( #[tokio::test(flavor = "multi_thread")] async fn $name() { super::cases::$case(super::Wire::Local).await } )*
        }
        mod websocket {
            $( #[tokio::test(flavor = "multi_thread")] async fn $name() { super::cases::$case(super::Wire::Ws).await } )*
        }
    };
}

on_both_carriers! {
    conf_welcome => welcome,
    conf_reject_silent => reject_silent,
    conf_reject_not_hello => reject_not_hello,
    conf_reject_protocol => reject_protocol,
    conf_build_differs_is_accepted => build_differs_is_accepted,
    conf_reject_unknown_device => reject_unknown_device,
    conf_reject_wrong_token => reject_wrong_token,
    conf_reject_revoked => reject_revoked,
    conf_reject_too_large => reject_too_large,
    conf_ping_and_second_hello => ping_and_second_hello,
    conf_ping_timeout => ping_timeout,
    conf_a_terminal_end_to_end => a_terminal_end_to_end,
    conf_subscribe_rules => subscribe_rules,
    conf_host_stream_and_commands => host_stream_and_commands,
    conf_goodbye_when_the_engine_stops => goodbye_when_the_engine_stops,
    conf_the_cli_device_works_on_the_local_socket_only => the_cli_device_works_on_the_local_socket_only,
    conf_reject_a_large_first_frame => reject_a_large_first_frame,
    conf_a_client_that_does_not_read_is_cut_off => a_client_that_does_not_read_is_cut_off,
    conf_commands_run_in_the_order_of_their_arrival => commands_run_in_the_order_of_their_arrival,
}

/// A terminal that was closed is let go, also when a connection that watched
/// it stays open and never says `unsubscribe`.
#[tokio::test(flavor = "multi_thread")]
async fn e08_a_closed_terminal_is_not_held_by_the_connection_that_watched_it() {
    let host = TestHost::start().await;
    let Engine::Inside { registry, .. } = &host.engine else {
        panic!("this test needs the engine inside the test");
    };
    let mut client = host.connect(Wire::Local).await;
    let terminal = open(&mut client).await;
    client
        .subscribe(3, &StreamName::Terminal(terminal.terminal_id.clone()), None)
        .await
        .expect("subscribe");
    let mut stream = Stream::default();
    stream.read(&mut client, 3, |s| s.epoch != 0).await;
    let session = registry.session(&terminal.terminal_id).expect("the session");
    client
        .command(Command::CloseTerminal(pb::CloseTerminal {
            terminal_id: terminal.terminal_id.clone(),
        }))
        .await
        .expect("close");
    stream.read(&mut client, 3, |s| s.errors.iter().any(|(_, ended)| *ended)).await;
    // The connection lives on. Only this test still holds the session.
    let started = std::time::Instant::now();
    while session.holders() > 1 {
        assert!(
            started.elapsed() < Duration::from_secs(10),
            "{} handles of a closed terminal are left",
            session.holders()
        );
        client.ping().await.expect("pong");
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
}

/// A peer that opens a TCP connection and sends nothing, or half a request,
/// is closed after the time of the handshake. No check has run for it yet.
#[tokio::test(flavor = "multi_thread")]
async fn e08_a_silent_tcp_peer_is_closed() {
    let host = TestHost::start().await;
    for first_bytes in ["", "GET /v1/socket HTT"] {
        let mut stream = tokio::net::TcpStream::connect(host.ws).await.expect("connect");
        stream.write_all(first_bytes.as_bytes()).await.expect("write");
        let started = std::time::Instant::now();
        let mut rest = Vec::new();
        let closed = tokio::time::timeout(limits::HANDSHAKE_TIMEOUT + Duration::from_secs(8), stream.read_to_end(&mut rest)).await;
        assert!(closed.is_ok(), "the host keeps a peer that sent {first_bytes:?} and then nothing");
        assert!(
            started.elapsed() >= limits::HANDSHAKE_TIMEOUT - Duration::from_secs(1),
            "closed too early: {:?}",
            started.elapsed()
        );
    }
}

// ---- The checks of the WebSocket listener (CONTRACTS.md section 11.1).

/// Sends one HTTP request by hand and returns the status line.
async fn http_status(address: SocketAddr, request: String) -> String {
    let mut stream = tokio::net::TcpStream::connect(address).await.expect("connect");
    stream.write_all(request.as_bytes()).await.expect("write");
    let mut answer = vec![0u8; 256];
    let n = tokio::time::timeout(PATIENCE, stream.read(&mut answer))
        .await
        .expect("an answer in time")
        .expect("read");
    String::from_utf8_lossy(&answer[..n]).lines().next().unwrap_or("").to_string()
}

fn upgrade_request(address: SocketAddr, path: &str, host: &str, extra: &str) -> String {
    let _ = address;
    format!(
        "GET {path} HTTP/1.1\r\nHost: {host}\r\nConnection: Upgrade\r\nUpgrade: websocket\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n{extra}\r\n"
    )
}

#[tokio::test(flavor = "multi_thread")]
async fn e08_a_good_upgrade_request_is_taken() {
    let host = TestHost::start().await;
    let status = http_status(host.ws, upgrade_request(host.ws, ws::SOCKET_PATH, &host.ws.to_string(), "")).await;
    assert!(
        status.contains("101"),
        "the control case must pass, so that the next tests prove something: {status}"
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn e08_a_request_with_origin_is_refused() {
    let host = TestHost::start().await;
    for origin in ["https://evil.example", "http://localhost:3000", "null"] {
        let status = http_status(
            host.ws,
            upgrade_request(host.ws, ws::SOCKET_PATH, &host.ws.to_string(), &format!("Origin: {origin}\r\n")),
        )
        .await;
        assert!(status.contains("403"), "Origin {origin}: {status}");
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e08_a_wrong_host_header_is_refused() {
    let host = TestHost::start().await;
    for name in [
        "evil.example",
        "evil.example:7433",
        "localhost",
        &format!("localhost:{}", host.ws.port()),
        "",
    ] {
        let status = http_status(host.ws, upgrade_request(host.ws, ws::SOCKET_PATH, name, "")).await;
        assert!(status.contains("403") || status.contains("400"), "Host {name:?}: {status}");
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e08_another_path_is_not_found() {
    let host = TestHost::start().await;
    for path in ["/", "/v1", "/v1/socket/x", "/v2/socket"] {
        let status = http_status(host.ws, upgrade_request(host.ws, path, &host.ws.to_string(), "")).await;
        assert!(status.contains("404"), "path {path}: {status}");
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e08_a_peer_that_is_not_the_owner_is_refused() {
    let host = TestHost::start_with_owner(false).await;
    let status = http_status(host.ws, upgrade_request(host.ws, ws::SOCKET_PATH, &host.ws.to_string(), "")).await;
    assert!(status.contains("403"), "{status}");
    assert!(
        matches!(
            Client::connect_ws(&host.url(), &host.credentials).await,
            Err(ClientError::Carrier(_))
        ),
        "no handshake for a stranger"
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn e08_no_listener_outside_the_tailnet() {
    let host = TestHost::start().await;
    let Engine::Inside { registry, stopping } = &host.engine else {
        panic!("this test needs the engine inside the test");
    };
    let make_host = || Host {
        name: "x".into(),
        build: BUILD.into(),
        devices: host.devices.clone(),
        registry: registry.clone(),
        stopping: stopping.subscribe(),
    };
    for address in ["0.0.0.0:0", "127.0.0.1:0", "[::]:0", "[::1]:0", "192.168.1.10:0", "100.128.0.1:0"] {
        let address: SocketAddr = address.parse().expect("an address");
        let error = tokio::time::timeout(PATIENCE, ws::listen(&[address], vec![], Fixed(true), make_host()))
            .await
            .expect("listen returns at once for a bad address")
            .expect_err("an address outside the tailnet");
        assert_eq!(error.code, ErrorCode::InvalidArgument, "{address}");
    }
    // One bad address among good ones: nothing listens.
    let mixed: Vec<SocketAddr> = vec![
        "100.64.0.1:7433".parse().expect("an address"),
        "0.0.0.0:7433".parse().expect("an address"),
    ];
    let error = ws::listen(&mixed, vec![], Fixed(true), make_host())
        .await
        .expect_err("a bad address in the list");
    assert_eq!(error.code, ErrorCode::InvalidArgument);
    assert!(
        ws::listen(&[], vec![], Fixed(true), make_host()).await.is_err(),
        "no address at all"
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn e08_a_text_message_closes_the_connection() {
    use futures_util::{SinkExt, StreamExt};
    use tokio_tungstenite::tungstenite::Message;
    let host = TestHost::start().await;
    let (mut socket, _) = tokio_tungstenite::connect_async(host.url()).await.expect("connect");
    socket.send(Message::Text("hello".into())).await.expect("send");
    loop {
        match tokio::time::timeout(PATIENCE, socket.next())
            .await
            .expect("the host answers in time")
        {
            None | Some(Err(_)) | Some(Ok(Message::Close(_))) => break,
            Some(Ok(Message::Binary(frame))) => match decode_host(&frame).expect("decodes") {
                HostFrame::Message(pb::HostMessage {
                    body: Some(FromHost::Goodbye(goodbye)),
                }) => {
                    assert_eq!(goodbye.error.expect("an error").code, ErrorCode::BadFrame as i32);
                }
                other => panic!("not a goodbye: {other:?}"),
            },
            Some(Ok(_)) => {}
        }
    }
}

/// An engine above the registry whose refresh of the projects waits until
/// the test lets it go, and then publishes one project.
struct SlowRefresh(std::sync::Arc<tokio::sync::Notify>, Registry);

impl bastion_term::registry::Upper for SlowRefresh {
    fn takes(&self, _command: &pb::Command, _local: bool) -> bool {
        false
    }

    fn beside(&self, _command: &pb::Command) -> bool {
        false
    }

    fn execute(&self, command: pb::Command, _local: bool) -> std::pin::Pin<Box<dyn Future<Output = pb::CommandResult> + Send>> {
        Box::pin(async move {
            pb::CommandResult {
                command_id: command.command_id,
                result: None,
            }
        })
    }

    fn refresh(&self) -> std::pin::Pin<Box<dyn Future<Output = ()> + Send>> {
        let (go, registry) = (self.0.clone(), self.1.clone());
        Box::pin(async move {
            go.notified().await;
            registry.publish(|snapshot| {
                let project = pb::Project {
                    project_id: "p1".into(),
                    ..Default::default()
                };
                snapshot.projects.push(project.clone());
                Some(pb::host_event::Event::ProjectUpserted(project))
            });
        })
    }

    fn watch_git(
        &self,
        _workspace_id: String,
    ) -> std::pin::Pin<Box<dyn Future<Output = Result<watch::Receiver<pb::GitState>, bastion_core::EngineError>> + Send>> {
        Box::pin(async { Err(bastion_core::EngineError::not_found("no git here")) })
    }
}

/// Found by the checker of part 2: every `host` subscribe waited for
/// `git status` of every project before its snapshot. The snapshot comes
/// first now, and what the refresh finds comes as events.
#[tokio::test(flavor = "multi_thread")]
async fn e08_the_host_snapshot_does_not_wait_for_the_refresh_of_the_projects() {
    let host = TestHost::start().await;
    let Engine::Inside { registry, .. } = &host.engine else {
        // The binary has its own engine above the registry.
        return;
    };
    let go = std::sync::Arc::new(tokio::sync::Notify::new());
    registry.set_upper(std::sync::Arc::new(SlowRefresh(go.clone(), registry.clone())));
    let mut client = Client::connect_local(&host.socket, &host.credentials).await.expect("connect");
    client.subscribe(1, &StreamName::Host, None).await.expect("subscribe");
    let first = tokio::time::timeout(Duration::from_secs(3), client.next())
        .await
        .expect("the snapshot comes while the refresh still runs");
    let Ok(Some(Incoming::Message(pb::HostMessage {
        body: Some(FromHost::ResumeReset(reset)),
    }))) = first
    else {
        panic!("not a reset")
    };
    let Some(pb::resume_reset::State::Host(state)) = reset.state else {
        panic!("not a host reset")
    };
    assert!(state.snapshot.expect("a snapshot").projects.is_empty());
    // The refresh ends: what it found arrives as an event.
    go.notify_one();
    let FromHost::HostEvent(event) = next_message(&mut client).await else {
        panic!("not an event")
    };
    assert_eq!(event.seq, state.seq + 1);
    assert!(matches!(event.event, Some(pb::host_event::Event::ProjectUpserted(project)) if project.project_id == "p1"));
}
