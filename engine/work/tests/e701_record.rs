//! Card E701: one real session of protocol 1, recorded and frozen as
//! `tests/fixtures/protocol/v1/` (CONTRACTS-7.md 6.1, 6.2 and the part
//! "Volatile" of 6.3).
//!
//! The recorder runs the real engine on a loopback listener and drives it
//! with `bastion_net::client::Client`. The client gets a carrier that writes
//! each frame to the session: a client frame when it is written, a host
//! frame when it is read. The other three tests read only the frozen files.

mod common;
mod support;

#[path = "support/record_claude.rs"]
mod record_claude;

use std::collections::{HashMap, HashSet};
use std::future::Future;
use std::net::SocketAddr;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use base64::Engine as _;
use base64::engine::general_purpose::STANDARD as BASE64;
use bastion_core::{BUILD, limits};
use bastion_net::carrier::{CarrierError, CarrierRx, CarrierTx};
use bastion_net::client::{Client, Credentials, Incoming, WsClientRx, WsClientTx, dial_ws};
use bastion_net::conn::Host;
use bastion_net::devices::DeviceStore;
use bastion_net::ws::{self, PeerIdentity};
use bastion_protocol::PROTOCOL_VERSION;
use bastion_protocol::frame::{FLAG_SNAPSHOT, KIND_MESSAGE, TerminalHeader};
use bastion_protocol::ids::{StreamName, is_valid_id, new_id};
use bastion_protocol::message::{ClientFrame, HostFrame, decode_client, decode_host, encode_client};
use bastion_protocol::pb;
use bastion_protocol::pb::agent_event::Body as EventBody;
use bastion_protocol::pb::client_message::Body as FromClient;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::host_event::Event as HostChange;
use bastion_protocol::pb::host_message::Body as FromHost;
use bastion_protocol::pb::resume_reset::State as ResetState;
use prost::bytes::Bytes;
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use support::P4World;
use tokio::sync::watch;

/// The frozen folder of protocol 1.
const FROZEN: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/fixtures/protocol/v1");

/// The schema of this commit, copied byte for byte into the frozen folder.
const PROTO: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../proto/bastion/v1/bastion.proto");

/// The folder of the repository, for `git rev-parse HEAD`.
const REPO: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../..");

/// The script of the stand-in `claude`, pinned with the frozen files: a
/// replay must run the same script.
const RECORD_CLAUDE: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/tests/support/record_claude.rs");

/// The SHA-256 of the three frozen files. They never change again.
const PROTO_SHA256: &str = "1ac4d92d9d53254c45bc3235fe7381c4c9a7387a49a24641d2be0a1906050156";
const SESSION_SHA256: &str = "7a83cc3a4df85b87b49ff3e04718d661120d83d2f451329c50805d57aa70fa2b";
const EXPECTED_SHA256: &str = "1d0717fee8c785bdeba860ac8af90d7f9e1394361c29eb5c06a96411bd8c8629";
const RECORD_CLAUDE_SHA256: &str = "bf895557b3a9a35b8501da612e0e1e27f02dfd2edf6e7d21d7b1f10407b342ad";

/// How much earlier than a limit of the host a wait of the recorder ends,
/// so that its panic names what did not come.
const MARGIN: Duration = Duration::from_secs(2);

/// How long the recorder waits for frames after its last client frame. The
/// host closes a client that sends nothing for `PING_TIMEOUT`; the recorder
/// sends no ping while it waits, because a ping would be a frame that
/// depends on timing.
const WAIT: Duration = limits::PING_TIMEOUT.saturating_sub(MARGIN);

/// How long the recorder waits for the result of a command. `Client::command`
/// sends a ping after each `PING_INTERVAL` of its wait: the recorder gives up
/// before that, so no ping reaches the recording.
const COMMAND_WAIT: Duration = limits::PING_INTERVAL.saturating_sub(MARGIN);

/// The handles of the three streams. BastionKit takes them in this order on
/// each connection: `host` first, then the terminal, then the chat.
const HOST: u16 = 1;
const TERM: u16 = 2;
const SESSION: u16 = 3;

/// What the shell prints for the input of each connection. The input echo
/// holds the same text after `echo `, so a match starts at a line end.
const FIRST_OUTPUT: &str = "\nbastion-v1";
const SECOND_OUTPUT: &str = "\nbastion-v1-again";

/// The end of the prompt of `/bin/sh`. The first input waits for it: input
/// that comes while the shell starts can be lost, and then no output comes.
const PROMPT: &str = "$";

/// The token that a recorded `hello` holds in place of the real one.
fn zero_token() -> String {
    "0".repeat(64)
}

/// Every peer of the loopback listener is the owner.
struct Owner;

impl PeerIdentity for Owner {
    async fn is_owner(&self, _peer: SocketAddr) -> bool {
        true
    }
}

// ------------------------------------------------------------- the session

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Dir {
    Client,
    Host,
}

impl Dir {
    fn name(self) -> &'static str {
        match self {
            Dir::Client => "client",
            Dir::Host => "host",
        }
    }
}

/// One line of `session.jsonl`.
#[derive(Debug, Clone)]
struct Line {
    n: u64,
    conn: u32,
    dir: Dir,
    at_ms: u64,
    frame: Vec<u8>,
}

impl Line {
    /// The exact form of CONTRACTS-7.md 6.1, keys in that order.
    fn to_json(&self) -> String {
        format!(
            "{{\"n\":{},\"conn\":{},\"dir\":\"{}\",\"at_ms\":{},\"frame\":\"{}\"}}",
            self.n,
            self.conn,
            self.dir.name(),
            self.at_ms,
            BASE64.encode(&self.frame)
        )
    }
}

/// Reads `session.jsonl` and checks its form (6.2): each line is an object
/// with exactly the five keys, `n` from 1 in steps of 1, `conn` from 1, a
/// known `dir`, and a frame that decodes for its direction.
fn parse_session(text: &str) -> Vec<Line> {
    let mut lines = Vec::new();
    for (index, raw) in text.lines().enumerate() {
        let value: Value = serde_json::from_str(raw).unwrap_or_else(|e| panic!("line {}: not JSON: {e}", index + 1));
        let object = value.as_object().unwrap_or_else(|| panic!("line {}: not an object", index + 1));
        let mut keys: Vec<&str> = object.keys().map(String::as_str).collect();
        keys.sort_unstable();
        assert_eq!(keys, ["at_ms", "conn", "dir", "frame", "n"], "line {}", index + 1);
        let n = value["n"].as_u64().unwrap_or_else(|| panic!("line {}: n", index + 1));
        assert_eq!(n, index as u64 + 1, "n goes from 1 in steps of 1");
        let conn = value["conn"].as_u64().unwrap_or_else(|| panic!("line {n}: conn"));
        assert!(conn >= 1, "line {n}: conn from 1");
        let dir = match value["dir"].as_str() {
            Some("client") => Dir::Client,
            Some("host") => Dir::Host,
            other => panic!("line {n}: dir {other:?}"),
        };
        let at_ms = value["at_ms"].as_u64().unwrap_or_else(|| panic!("line {n}: at_ms"));
        let encoded = value["frame"].as_str().unwrap_or_else(|| panic!("line {n}: frame"));
        let frame = BASE64.decode(encoded).unwrap_or_else(|e| panic!("line {n}: base64: {e}"));
        assert_eq!(BASE64.encode(&frame), encoded, "line {n}: standard base64 with padding");
        let line = Line {
            n,
            conn: conn as u32,
            dir,
            at_ms,
            frame,
        };
        decode(&line);
        assert_eq!(line.to_json(), raw, "line {n}: the exact form");
        lines.push(line);
    }
    assert!(!lines.is_empty(), "a session with no frame");
    lines
}

/// A frame of the session, decoded for its direction.
// A decoded frame lives for one check.
#[allow(clippy::large_enum_variant)]
#[derive(Debug)]
enum Frame {
    Client(pb::ClientMessage),
    Input(TerminalHeader, Vec<u8>),
    Host(pb::HostMessage),
    Output(TerminalHeader, Vec<u8>),
}

fn decode(line: &Line) -> Frame {
    match line.dir {
        Dir::Client => match decode_client(&line.frame) {
            Ok(ClientFrame::Message(message)) => Frame::Client(message),
            Ok(ClientFrame::Input { header, payload }) => Frame::Input(header, payload.to_vec()),
            Err(error) => panic!("frame {}: not a client frame: {error}", line.n),
        },
        Dir::Host => match decode_host(&line.frame) {
            Ok(HostFrame::Message(message)) => Frame::Host(message),
            Ok(HostFrame::Output { header, payload }) => Frame::Output(header, payload.to_vec()),
            Err(error) => panic!("frame {}: not a host frame: {error}", line.n),
        },
    }
}

// ------------------------------------------------------------ the recorder

/// The lines of the session, shared by the carriers of every connection.
#[derive(Clone)]
struct Recorder(Arc<Mutex<Book>>);

struct Book {
    start: Instant,
    lines: Vec<Line>,
    /// Connections that the recorder cut: what their reader still gets is
    /// not read by the client any more.
    cut: Vec<u32>,
    /// When each connection last wrote a frame: the idle limit of the host
    /// counts from there.
    last_sent: HashMap<u32, Instant>,
}

impl Recorder {
    fn new() -> Recorder {
        Recorder(Arc::new(Mutex::new(Book {
            start: Instant::now(),
            lines: Vec::new(),
            cut: Vec::new(),
            last_sent: HashMap::new(),
        })))
    }

    fn push(&self, conn: u32, dir: Dir, frame: Vec<u8>) {
        let mut book = self.0.lock().expect("the lock of the recorder");
        if book.cut.contains(&conn) {
            return;
        }
        if dir == Dir::Client {
            book.last_sent.insert(conn, Instant::now());
        }
        let line = Line {
            n: book.lines.len() as u64 + 1,
            conn,
            dir,
            at_ms: book.start.elapsed().as_millis() as u64,
            frame,
        };
        book.lines.push(line);
    }

    fn cut(&self, conn: u32) {
        self.0.lock().expect("the lock of the recorder").cut.push(conn);
    }

    fn lines(&self) -> Vec<Line> {
        self.0.lock().expect("the lock of the recorder").lines.clone()
    }

    /// When the wait of `conn` must end: `WAIT` after its last client frame.
    fn deadline(&self, conn: u32) -> Instant {
        let book = self.0.lock().expect("the lock of the recorder");
        book.last_sent.get(&conn).copied().unwrap_or(book.start) + WAIT
    }
}

/// The receiving half that the client gets: a host frame is recorded when
/// it is read.
struct RecordingRx {
    inner: WsClientRx,
    recorder: Recorder,
    conn: u32,
}

impl CarrierRx for RecordingRx {
    async fn recv(&mut self) -> Result<Option<Bytes>, CarrierError> {
        let got = self.inner.recv().await;
        if let Ok(Some(frame)) = &got {
            self.recorder.push(self.conn, Dir::Host, frame.to_vec());
        }
        got
    }
}

/// The sending half that the client gets: a client frame is recorded when
/// it is written, with no token in it.
struct RecordingTx {
    inner: WsClientTx,
    recorder: Recorder,
    conn: u32,
}

impl CarrierTx for RecordingTx {
    async fn send(&mut self, frame: Bytes) -> Result<(), CarrierError> {
        self.recorder.push(self.conn, Dir::Client, without_token(&frame));
        self.inner.send(frame).await
    }

    async fn close(&mut self) {
        self.inner.close().await;
    }
}

/// The frame as it is recorded: a `hello` gets the zero token, decoded and
/// encoded again. The engine gets the real one.
fn without_token(frame: &[u8]) -> Vec<u8> {
    match decode_client(frame) {
        Ok(ClientFrame::Message(mut message)) => {
            let Some(FromClient::Hello(hello)) = message.body.as_mut() else {
                return frame.to_vec();
            };
            hello.token = zero_token();
            encode_client(&message).expect("a hello encodes again")
        }
        // Anything else is recorded as it is; the check of the form names a bad one.
        _ => frame.to_vec(),
    }
}

/// One connection of the recorder, with every message and terminal frame
/// that the client took from it.
struct Conn {
    client: Client,
    got: Vec<Incoming>,
    recorder: Recorder,
    conn: u32,
}

/// Runs `future` within `limit`, or fails with the name of what it did.
async fn within<F: Future>(what: &str, limit: Duration, future: F) -> F::Output {
    match tokio::time::timeout(limit, future).await {
        Ok(output) => output,
        Err(_) => panic!("no end of {what} within {limit:?}"),
    }
}

impl Conn {
    async fn open(address: SocketAddr, credentials: &Credentials, recorder: &Recorder, conn: u32) -> Conn {
        let url = format!("ws://{address}{}", ws::SOCKET_PATH);
        let (rx, tx) = within("the dial of the WebSocket", WAIT, dial_ws(&url))
            .await
            .expect("the WebSocket of the engine opens");
        let rx = RecordingRx {
            inner: rx,
            recorder: recorder.clone(),
            conn,
        };
        let tx = RecordingTx {
            inner: tx,
            recorder: recorder.clone(),
            conn,
        };
        let client = within("welcome", WAIT, Client::over(rx, tx, credentials)).await.expect("welcome");
        assert_eq!(client.welcome().protocol, PROTOCOL_VERSION);
        Conn {
            client,
            got: Vec::new(),
            recorder: recorder.clone(),
            conn,
        }
    }

    /// Reads until `find` takes what came so far on this connection, at most
    /// until `WAIT` after the last client frame of the connection.
    async fn wait<T>(&mut self, what: &str, find: impl Fn(&[Incoming]) -> Option<T>) -> T {
        let deadline = self.recorder.deadline(self.conn);
        loop {
            if let Some(found) = find(&self.got) {
                return found;
            }
            let left = deadline.saturating_duration_since(Instant::now());
            match tokio::time::timeout(left, self.client.next()).await {
                Ok(Ok(Some(incoming))) => self.got.push(incoming),
                Ok(Ok(None)) => panic!("the host closed while the recorder waited for {what}"),
                Ok(Err(error)) => panic!("the connection failed while the recorder waited for {what}: {error}"),
                Err(_) => panic!("no {what} within {WAIT:?}"),
            }
        }
    }

    /// Sends one command and gives its result. An error fails the recording.
    async fn command(&mut self, what: &str, body: Body) -> Outcome {
        let result = within(what, COMMAND_WAIT, self.client.command(body))
            .await
            .unwrap_or_else(|error| panic!("{what}: {error}"));
        match result.result {
            Some(Outcome::Error(error)) => panic!("{what} failed: {error:?}"),
            Some(outcome) => outcome,
            None => panic!("{what}: a result with no body"),
        }
    }

    async fn subscribe(&mut self, handle: u16, stream: StreamName, position: Option<pb::Position>) {
        let what = format!("subscribe {stream}");
        within(&what, WAIT, self.client.subscribe(handle, &stream, position))
            .await
            .unwrap_or_else(|error| panic!("{what}: {error}"));
    }

    async fn input(&mut self, epoch: u32, bytes: &[u8]) {
        within("the send of the input", WAIT, self.client.input(TERM, epoch, bytes))
            .await
            .expect("the input is sent");
    }

    async fn close(self) {
        within("the close of the connection", WAIT, self.client.close()).await;
    }
}

fn messages(got: &[Incoming]) -> impl Iterator<Item = &FromHost> {
    got.iter().filter_map(|incoming| match incoming {
        Incoming::Message(pb::HostMessage { body: Some(body) }) => Some(body),
        _ => None,
    })
}

fn host_changes(got: &[Incoming]) -> impl Iterator<Item = &HostChange> {
    messages(got).filter_map(|body| match body {
        FromHost::HostEvent(pb::HostEvent { event: Some(event), .. }) => Some(event),
        _ => None,
    })
}

fn agent_events(got: &[Incoming], handle: u16) -> impl Iterator<Item = &EventBody> {
    messages(got).filter_map(move |body| match body {
        FromHost::SessionEvent(pb::SessionEvent {
            handle: h,
            event: Some(pb::AgentEvent { body: Some(event), .. }),
        }) if *h == u32::from(handle) => Some(event),
        _ => None,
    })
}

fn reset_of(got: &[Incoming], handle: u16) -> Option<&pb::ResumeReset> {
    messages(got).find_map(|body| match body {
        FromHost::ResumeReset(reset) if reset.handle == u32::from(handle) => Some(reset),
        _ => None,
    })
}

/// The epoch and the terminal reset of the first reset on `handle`.
fn terminal_reset(got: &[Incoming], handle: u16) -> Option<(u32, pb::TerminalReset)> {
    reset_of(got, handle).and_then(|reset| match &reset.state {
        Some(ResetState::Terminal(terminal)) => Some((reset.epoch, *terminal)),
        _ => None,
    })
}

/// The bytes of the terminal frames on `handle`: the snapshot or the log.
fn terminal_bytes(got: &[Incoming], handle: u16, snapshot: bool) -> Vec<u8> {
    let mut bytes = Vec::new();
    for incoming in got {
        if let Incoming::Output { header, payload } = incoming
            && header.stream == handle
            && (header.flags & FLAG_SNAPSHOT != 0) == snapshot
        {
            bytes.extend_from_slice(payload);
        }
    }
    bytes
}

fn holds(got: &[Incoming], handle: u16, text: &str) -> Option<()> {
    String::from_utf8_lossy(&terminal_bytes(got, handle, false))
        .contains(text)
        .then_some(())
}

fn upserted(got: &[Incoming], terminal_id: &str, fits: impl Fn(&pb::TerminalInfo) -> bool) -> Option<()> {
    host_changes(got)
        .any(|change| matches!(change, HostChange::TerminalUpserted(info) if info.terminal_id == terminal_id && fits(info)))
        .then_some(())
}

/// The epoch of a resume answer on `handle`, of any of the three kinds.
fn resume_answer(got: &[Incoming], handle: u16, epoch_before: u32) -> Option<u32> {
    let handle = u32::from(handle);
    messages(got).find_map(|body| match body {
        FromHost::ResumeCurrent(current) if current.handle == handle => Some(epoch_before),
        FromHost::ResumeDelta(delta) if delta.handle == handle => Some(delta.epoch),
        FromHost::ResumeReset(reset) if reset.handle == handle => Some(reset.epoch),
        _ => None,
    })
}

/// The positions that the client holds after connection 1, from the host
/// frames of that connection as they were recorded: the terminal at the end
/// of the last frame, the chat at the last stored event.
fn positions_after(lines: &[Line], conn: u32) -> (pb::Position, pb::Position) {
    let mut terminal: Option<pb::Position> = None;
    let mut session: Option<pb::Position> = None;
    for line in lines.iter().filter(|line| line.conn == conn && line.dir == Dir::Host) {
        match decode(line) {
            Frame::Host(pb::HostMessage {
                body: Some(FromHost::ResumeReset(reset)),
            }) if reset.handle == u32::from(TERM) => {
                if let Some(ResetState::Terminal(state)) = reset.state {
                    terminal = Some(pb::Position {
                        epoch: reset.epoch,
                        at: state.offset,
                    });
                }
            }
            Frame::Host(pb::HostMessage {
                body: Some(FromHost::ResumeReset(reset)),
            }) if reset.handle == u32::from(SESSION) => {
                if let Some(ResetState::Session(state)) = reset.state {
                    session = Some(pb::Position {
                        epoch: reset.epoch,
                        at: state.seq,
                    });
                }
            }
            Frame::Host(pb::HostMessage {
                body: Some(FromHost::SessionEvent(event)),
            }) if event.handle == u32::from(SESSION) => {
                let seq = event.event.map(|e| e.seq).unwrap_or_default();
                if let Some(position) = session.as_mut()
                    && seq > position.at
                {
                    position.at = seq;
                }
            }
            Frame::Output(header, payload) if header.stream == TERM && header.flags & FLAG_SNAPSHOT == 0 => {
                if let Some(position) = terminal.as_mut()
                    && header.epoch == position.epoch
                {
                    position.at = position.at.max(header.offset + payload.len() as u64);
                }
            }
            _ => {}
        }
    }
    (
        terminal.expect("connection 1 had a terminal reset"),
        session.expect("connection 1 had a session reset"),
    )
}

/// What one run of the recorder made.
struct Recording {
    lines: Vec<Line>,
    /// The temp root of the run, in each of its spellings.
    roots: Vec<String>,
}

/// Runs the session of CONTRACTS-7.md 6.2.
async fn record() -> Recording {
    let w = P4World::new().await;
    // The files of the stand-in and of the devices are small, but their
    // calls block: they run where the runtime allows it.
    tokio::task::block_in_place(|| w.claude(record_claude::RECORD_CLAUDE));
    let workspace = w.workspace("record").await;
    let workspace_id = workspace.workspace_id.clone();

    let devices = tokio::task::block_in_place(|| DeviceStore::open(&w.paths().devices_file())).expect("the device store");
    let (stopping, stopped) = watch::channel(false);
    let host = Host {
        name: "Test Host".into(),
        build: BUILD.into(),
        devices: devices.clone(),
        registry: w.registry.clone(),
        stopping: stopped,
    };
    let address = ws::listen_on_loopback_for_tests(Owner, host).await.expect("the loopback listener");
    let device_id = new_id();
    let token = tokio::task::block_in_place(|| devices.issue(&device_id, "E701 recorder")).expect("a token for the run");
    let credentials = Credentials {
        token,
        device_id,
        build: BUILD.into(),
    };
    let recorder = Recorder::new();

    // 1. Connection 1, and the `host` stream.
    let mut c = Conn::open(address, &credentials, &recorder, 1).await;
    c.subscribe(HOST, StreamName::Host, None).await;
    c.wait("the snapshot of host", |got| reset_of(got, HOST).map(|_| ())).await;

    // 2. A terminal.
    let open = Body::OpenTerminal(pb::OpenTerminal {
        workspace_id: workspace_id.clone(),
        cols: 80,
        rows: 24,
        ..Default::default()
    });
    let terminal_id = match c.command("open_terminal", open).await {
        Outcome::Terminal(info) => info.terminal_id,
        other => panic!("open_terminal: {other:?}"),
    };
    c.wait("terminal_upserted", |got| upserted(got, &terminal_id, |_| true)).await;
    c.subscribe(TERM, StreamName::Terminal(terminal_id.clone()), None).await;
    let (epoch, reset) = c.wait("the reset of the terminal", |got| terminal_reset(got, TERM)).await;
    c.wait("the snapshot frames", |got| {
        (terminal_bytes(got, TERM, true).len() as u64 >= reset.snapshot_bytes).then_some(())
    })
    .await;
    c.wait("the prompt of the shell", |got| {
        let mut screen = terminal_bytes(got, TERM, true);
        screen.extend(terminal_bytes(got, TERM, false));
        String::from_utf8_lossy(&screen).contains(PROMPT).then_some(())
    })
    .await;
    c.input(epoch, b"echo bastion-v1\r").await;
    c.wait("the output with bastion-v1", |got| holds(got, TERM, FIRST_OUTPUT)).await;
    let resize = Body::ResizeTerminal(pb::ResizeTerminal {
        terminal_id: terminal_id.clone(),
        cols: 100,
        rows: 30,
    });
    c.command("resize_terminal", resize).await;
    c.wait("terminal_upserted at 100 by 30", |got| {
        upserted(got, &terminal_id, |info| (info.cols, info.rows) == (100, 30))
    })
    .await;

    // 3. A chat, one turn, one approval.
    let create = Body::CreateChat(pb::CreateChat {
        workspace_id: workspace_id.clone(),
        ..Default::default()
    });
    let chat_id = match c.command("create_chat", create).await {
        Outcome::Chat(chat) => chat.chat_id,
        other => panic!("create_chat: {other:?}"),
    };
    c.subscribe(SESSION, StreamName::Session(chat_id.clone()), None).await;
    c.wait("the reset of the chat", |got| reset_of(got, SESSION).map(|_| ())).await;
    let send = Body::SendPrompt(pb::SendPrompt {
        steer: false,
        chat_id: chat_id.clone(),
        prompt_id: new_id(),
        blocks: vec![pb::PromptBlock {
            block: Some(pb::prompt_block::Block::Text("Write bastion-v1 into bastion-v1.txt.".into())),
        }],
    });
    match c.command("send_prompt", send).await {
        Outcome::Prompt(status) => assert_eq!(status.state, pb::PromptState::Accepted as i32, "send_prompt"),
        other => panic!("send_prompt: {other:?}"),
    }
    let request_id = c
        .wait("approval_requested", |got| {
            agent_events(got, SESSION).find_map(|event| match event {
                EventBody::ApprovalRequested(request) => Some(request.request_id.clone()),
                _ => None,
            })
        })
        .await;
    let answer = Body::AnswerApproval(pb::AnswerApproval {
        chat_id: chat_id.clone(),
        request_id,
        decision: pb::ApprovalOption::AllowOnce as i32,
        ..Default::default()
    });
    c.command("answer_approval", answer).await;
    c.wait("turn_completed", |got| {
        agent_events(got, SESSION)
            .any(|event| matches!(event, EventBody::TurnCompleted(_)))
            .then_some(())
    })
    .await;
    // The chat is idle on both streams before the ping, so the events of
    // the end of the turn are in connection 1 at every run.
    c.wait("the chat idle on both streams", |got| {
        let session =
            agent_events(got, SESSION).any(|event| matches!(event, EventBody::SessionState(s) if s.state == pb::SessionState::Idle as i32));
        let host = host_changes(got).any(|change| {
            matches!(change, HostChange::ChatUpserted(chat) if chat.chat_id == chat_id && chat.state == pb::SessionState::Idle as i32)
        });
        (session && host).then_some(())
    })
    .await;

    // 4. One ping, then the cut.
    within("the ping", WAIT, c.client.ping()).await.expect("a pong");
    recorder.cut(1);
    c.close().await;
    let (terminal_at, session_at) = positions_after(&recorder.lines(), 1);

    // 5. Connection 2, as BastionKit makes it.
    let mut c = Conn::open(address, &credentials, &recorder, 2).await;
    c.subscribe(HOST, StreamName::Host, None).await;
    c.subscribe(TERM, StreamName::Terminal(terminal_id.clone()), Some(terminal_at))
        .await;
    c.subscribe(SESSION, StreamName::Session(chat_id.clone()), Some(session_at)).await;
    c.wait("the snapshot of host", |got| reset_of(got, HOST).map(|_| ())).await;
    let epoch = c
        .wait("the resume answer of the terminal", |got| {
            resume_answer(got, TERM, terminal_at.epoch)
        })
        .await;
    c.wait("the resume answer of the chat", |got| resume_answer(got, SESSION, session_at.epoch))
        .await;
    c.input(epoch, b"echo bastion-v1-again\r").await;
    c.wait("the output with bastion-v1-again", |got| holds(got, TERM, SECOND_OUTPUT))
        .await;
    let close = Body::CloseTerminal(pb::CloseTerminal {
        terminal_id: terminal_id.clone(),
    });
    c.command("close_terminal", close).await;
    c.wait("terminal_removed", |got| {
        host_changes(got)
            .any(|change| matches!(change, HostChange::TerminalRemoved(removed) if removed.terminal_id == terminal_id))
            .then_some(())
    })
    .await;
    c.wait("the stream_error NOT_FOUND of the terminal", |got| {
        messages(got)
            .any(|body| {
                matches!(body, FromHost::StreamError(error) if error.handle == u32::from(TERM) && error.ended
                    && error.error.as_ref().is_some_and(|e| e.code == pb::ErrorCode::NotFound as i32))
            })
            .then_some(())
    })
    .await;
    recorder.cut(2);
    c.close().await;

    within("the stop of the engine", WAIT, w.stop()).await;
    drop(stopping);
    let top = w.top.display().to_string();
    let mut roots = vec![top.clone()];
    if let Some(short) = top.strip_prefix("/private") {
        roots.push(short.to_string());
    }
    Recording {
        lines: recorder.lines(),
        roots,
    }
}

// --------------------------------------------------- what a client holds

/// The names of the IDs of a session: `<id:N>`, N in the order of the first
/// use of the ID. An ID is what `is_valid_id` takes; the message frames of
/// both directions are read in order, each in the order of its bytes, which
/// is the order of its fields. The rule is written in the README.md of the
/// frozen folder.
struct Ids(HashMap<String, usize>);

impl Ids {
    fn of(lines: &[Line]) -> Ids {
        // Every ID has the length of the IDs that `new_id` makes.
        let width = new_id().len();
        let mut ids = HashMap::new();
        for line in lines.iter().filter(|line| line.frame.first() == Some(&KIND_MESSAGE)) {
            let mut at = 0;
            while at + width <= line.frame.len() {
                let window = &line.frame[at..at + width];
                if std::str::from_utf8(window).is_ok_and(is_valid_id) {
                    let next = ids.len() + 1;
                    ids.entry(String::from_utf8_lossy(window).into_owned()).or_insert(next);
                    at += width;
                } else {
                    at += 1;
                }
            }
        }
        Ids(ids)
    }

    fn name(&self, id: &str) -> String {
        match self.0.get(id) {
            Some(n) => format!("<id:{n}>"),
            None => panic!("an ID that the session never used: {id}"),
        }
    }
}

/// The short name of an enum value: `SESSION_STATE_IDLE` with `SESSION_STATE_`.
fn short(name: &str, prefix: &str) -> String {
    name.strip_prefix(prefix).unwrap_or(name).to_ascii_lowercase()
}

fn sha256(bytes: &[u8]) -> String {
    Sha256::digest(bytes).iter().map(|b| format!("{b:02x}")).collect()
}

struct TermEntry {
    id: String,
    cols: u32,
    rows: u32,
    removed: bool,
}

/// The bytes of the terminal frames of one terminal, of every connection
/// in order: the snapshot bytes apart from the log bytes.
struct TermBytes {
    id: String,
    snapshot: Vec<u8>,
    log: Vec<u8>,
}

fn digest_of(bytes: &[u8]) -> Value {
    json!({ "bytes": bytes.len(), "sha256": sha256(bytes) })
}

/// The chat entries of one item: its ID, its kind and its text.
type Entries = Vec<(String, String, String)>;

/// `expected-client.json`, from the host frames of the recording alone:
/// each `host` reset replaces the state, each `host_event` changes it, the
/// `item_completed` events of the `session:` stream make the entries of the
/// chat (one for each item, replaced by a later `item_completed` of the same
/// item), and the payloads of the terminal frames of each terminal make one
/// SHA-256 of its snapshot bytes and one of its log bytes. The rules are
/// written in the README.md of the frozen folder.
fn expected(lines: &[Line], roots: &[String]) -> Value {
    let ids = Ids::of(lines);
    let plain = |text: &str| {
        roots
            .iter()
            .fold(text.to_string(), |text, root| text.replace(root.as_str(), "<root>"))
    };
    let mut terminals: Vec<TermEntry> = Vec::new();
    let mut workspaces: Vec<pb::Workspace> = Vec::new();
    let mut chats: Vec<pb::Chat> = Vec::new();
    let mut entries: HashMap<String, Entries> = HashMap::new();
    let mut streams: HashMap<(u32, u32), String> = HashMap::new();
    let mut bytes: Vec<TermBytes> = Vec::new();
    for line in lines {
        match decode(line) {
            Frame::Client(pb::ClientMessage {
                body: Some(FromClient::Subscribe(subscribe)),
            }) => {
                streams.insert((line.conn, subscribe.handle), subscribe.stream);
            }
            Frame::Host(pb::HostMessage {
                body: Some(FromHost::ResumeReset(reset)),
            }) => {
                if let Some(ResetState::Host(pb::HostReset {
                    snapshot: Some(snapshot), ..
                })) = reset.state
                {
                    let removed: Vec<TermEntry> = terminals.drain(..).filter(|t| t.removed).collect();
                    terminals = snapshot
                        .terminals
                        .iter()
                        .map(|t| TermEntry {
                            id: t.terminal_id.clone(),
                            cols: t.cols,
                            rows: t.rows,
                            removed: false,
                        })
                        .collect();
                    for gone in removed {
                        if !terminals.iter().any(|t| t.id == gone.id) {
                            terminals.push(gone);
                        }
                    }
                    workspaces = snapshot.workspaces;
                    chats = snapshot.chats;
                }
            }
            Frame::Host(pb::HostMessage {
                body: Some(FromHost::HostEvent(pb::HostEvent { event: Some(change), .. })),
            }) => match change {
                HostChange::TerminalUpserted(info) => {
                    let entry = TermEntry {
                        id: info.terminal_id.clone(),
                        cols: info.cols,
                        rows: info.rows,
                        removed: false,
                    };
                    match terminals.iter_mut().find(|t| t.id == info.terminal_id) {
                        Some(known) => *known = entry,
                        None => terminals.push(entry),
                    }
                }
                HostChange::TerminalRemoved(removed) => {
                    if let Some(known) = terminals.iter_mut().find(|t| t.id == removed.terminal_id) {
                        known.removed = true;
                    }
                }
                HostChange::WorkspaceUpserted(workspace) => {
                    workspaces.retain(|w| w.workspace_id != workspace.workspace_id);
                    workspaces.push(workspace);
                }
                HostChange::WorkspaceRemoved(removed) => workspaces.retain(|w| w.workspace_id != removed.id),
                HostChange::ChatUpserted(chat) => match chats.iter_mut().find(|c| c.chat_id == chat.chat_id) {
                    Some(known) => *known = chat,
                    None => chats.push(chat),
                },
                HostChange::ChatRemoved(removed) => chats.retain(|c| c.chat_id != removed.id),
                _ => {}
            },
            Frame::Host(pb::HostMessage {
                body: Some(FromHost::SessionEvent(event)),
            }) => {
                let Some(stream) = streams.get(&(line.conn, event.handle)) else {
                    panic!("frame {}: an event on a handle with no subscribe", line.n)
                };
                let Some(chat_id) = stream.strip_prefix("session:") else {
                    panic!("frame {}: a session event on {stream}", line.n)
                };
                if let Some(pb::AgentEvent {
                    body: Some(EventBody::ItemCompleted(pb::ItemCompleted { item: Some(item) })),
                    ..
                }) = event.event
                {
                    let kind = pb::ItemKind::try_from(item.kind)
                        .map(|kind| short(kind.as_str_name(), "ITEM_KIND_"))
                        .unwrap_or_else(|_| item.kind.to_string());
                    let text = match pb::ItemKind::try_from(item.kind) {
                        Ok(pb::ItemKind::ToolCall) => item.name.clone(),
                        Ok(pb::ItemKind::UserMessage) => item
                            .blocks
                            .iter()
                            .filter_map(|block| match &block.block {
                                Some(pb::prompt_block::Block::Text(text)) => Some(text.as_str()),
                                _ => None,
                            })
                            .collect::<Vec<_>>()
                            .join("\n"),
                        _ => item.text.clone(),
                    };
                    let list = entries.entry(chat_id.to_string()).or_default();
                    let entry = (item.item_id.clone(), kind, plain(&text));
                    match list.iter_mut().find(|known| known.0 == item.item_id) {
                        Some(known) => *known = entry,
                        None => list.push(entry),
                    }
                }
            }
            Frame::Output(header, payload) => {
                let Some(stream) = streams.get(&(line.conn, u32::from(header.stream))) else {
                    panic!("frame {}: terminal bytes on a handle with no subscribe", line.n)
                };
                let Some(terminal_id) = stream.strip_prefix("term:") else {
                    panic!("frame {}: terminal bytes on {stream}", line.n)
                };
                let index = match bytes.iter().position(|t| t.id == terminal_id) {
                    Some(index) => index,
                    None => {
                        bytes.push(TermBytes {
                            id: terminal_id.to_string(),
                            snapshot: Vec::new(),
                            log: Vec::new(),
                        });
                        bytes.len() - 1
                    }
                };
                let entry = &mut bytes[index];
                if header.flags & FLAG_SNAPSHOT != 0 {
                    entry.snapshot.extend_from_slice(&payload);
                } else {
                    entry.log.extend_from_slice(&payload);
                }
            }
            _ => {}
        }
    }
    let terminals: Vec<Value> = terminals
        .iter()
        .map(|t| {
            json!({
                "terminal_id": ids.name(&t.id),
                "cols": t.cols,
                "rows": t.rows,
                "state": if t.removed { "removed" } else { "open" },
            })
        })
        .collect();
    let workspaces: Vec<Value> = workspaces
        .iter()
        .map(|w| {
            let state = pb::WorkspaceState::try_from(w.state).map(|s| short(s.as_str_name(), "WORKSPACE_STATE_"));
            json!({
                "workspace_id": ids.name(&w.workspace_id),
                "name": plain(&w.name),
                "state": state.unwrap_or_else(|_| w.state.to_string()),
            })
        })
        .collect();
    let chats: Vec<Value> = chats
        .iter()
        .map(|c| {
            let state = pb::SessionState::try_from(c.state).map(|s| short(s.as_str_name(), "SESSION_STATE_"));
            let list: Vec<Value> = entries
                .get(&c.chat_id)
                .map(|list| list.iter().map(|(_, kind, text)| json!([kind, text])).collect())
                .unwrap_or_default();
            json!({
                "chat_id": ids.name(&c.chat_id),
                "workspace_id": ids.name(&c.workspace_id),
                "title": plain(&c.title),
                "state": state.unwrap_or_else(|_| c.state.to_string()),
                "entries": list,
            })
        })
        .collect();
    let bytes: Vec<Value> = bytes
        .iter()
        .map(|t| {
            json!({
                "terminal_id": ids.name(&t.id),
                "snapshot": digest_of(&t.snapshot),
                "log": digest_of(&t.log),
            })
        })
        .collect();
    json!({
        "terminals": terminals,
        "workspaces": workspaces,
        "chats": chats,
        "terminal_bytes": bytes,
    })
}

// ------------------------------------------------------------- the files

fn read(path: &Path) -> Vec<u8> {
    std::fs::read(path).unwrap_or_else(|e| panic!("{}: {e}", path.display()))
}

/// `read`, for an async function.
async fn read_async(path: &Path) -> Vec<u8> {
    tokio::fs::read(path).await.unwrap_or_else(|e| panic!("{}: {e}", path.display()))
}

async fn write_file(path: &Path, bytes: &[u8]) {
    tokio::fs::write(path, bytes)
        .await
        .unwrap_or_else(|e| panic!("{}: {e}", path.display()));
}

/// The commit of this folder.
async fn head_commit() -> String {
    let run = tokio::process::Command::new("git")
        .args(["rev-parse", "HEAD"])
        .current_dir(REPO)
        .kill_on_drop(true)
        .output();
    let output = within("git rev-parse HEAD", WAIT, run).await.expect("git runs");
    assert!(
        output.status.success(),
        "git rev-parse HEAD: {}",
        String::from_utf8_lossy(&output.stderr)
    );
    let commit = String::from_utf8_lossy(&output.stdout).trim().to_string();
    assert!(is_commit(&commit), "not a commit: {commit}");
    commit
}

fn is_commit(text: &str) -> bool {
    text.len() == 40 && text.bytes().all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
}

/// `expected-client.json` of a session, as the file holds it.
fn expected_text(lines: &[Line], roots: &[String]) -> String {
    serde_json::to_string_pretty(&expected(lines, roots)).expect("JSON") + "\n"
}

/// The hashes of a manifest, each over the bytes of its file.
struct Hashes<'a> {
    proto: &'a [u8],
    session: &'a [u8],
    expected: &'a [u8],
    record_claude: &'a [u8],
}

/// `manifest.json`, as the file holds it.
fn manifest_text(protocol: u32, commit: &str, files: &Hashes, frames: usize) -> String {
    format!(
        "{{\"protocol\":{protocol},\"commit\":\"{commit}\",\"proto_sha256\":\"{}\",\"session_sha256\":\"{}\",\"expected_sha256\":\"{}\",\"record_claude_sha256\":\"{}\",\"frames\":{frames}}}\n",
        sha256(files.proto),
        sha256(files.session),
        sha256(files.expected),
        sha256(files.record_claude),
    )
}

/// Writes the four files of 6.1 into `folder`. A folder that holds a
/// manifest already holds a recording, which is never written over.
async fn write_files(folder: &Path, recording: &Recording) {
    let manifest_path = folder.join("manifest.json");
    let exists = tokio::fs::try_exists(&manifest_path)
        .await
        .unwrap_or_else(|e| panic!("{}: {e}", manifest_path.display()));
    assert!(!exists, "{} exists: a recording is never written over", manifest_path.display());
    tokio::fs::create_dir_all(folder)
        .await
        .unwrap_or_else(|e| panic!("{}: {e}", folder.display()));
    let proto = read_async(Path::new(PROTO)).await;
    let record_claude = read_async(Path::new(RECORD_CLAUDE)).await;
    let mut session = String::new();
    for line in &recording.lines {
        session.push_str(&line.to_json());
        session.push('\n');
    }
    let expected = expected_text(&recording.lines, &recording.roots);
    let hashes = Hashes {
        proto: &proto,
        session: session.as_bytes(),
        expected: expected.as_bytes(),
        record_claude: &record_claude,
    };
    let manifest = manifest_text(PROTOCOL_VERSION, &head_commit().await, &hashes, recording.lines.len());
    write_file(&folder.join("bastion.proto"), &proto).await;
    write_file(&folder.join("session.jsonl"), session.as_bytes()).await;
    write_file(&folder.join("expected-client.json"), expected.as_bytes()).await;
    write_file(&manifest_path, manifest.as_bytes()).await;
}

fn frozen(name: &str) -> PathBuf {
    Path::new(FROZEN).join(name)
}

fn frozen_session() -> Vec<Line> {
    parse_session(&String::from_utf8_lossy(&read(&frozen("session.jsonl"))))
}

// ----------------------------------------------------------- the checks

/// Fails when a `hello` holds a token that is not zeros, or when a line or
/// the bytes of its frame hold one of `needles`.
fn check_no_secret(lines: &[Line], needles: &[String]) {
    let mut hellos = 0;
    for line in lines {
        if let Frame::Client(pb::ClientMessage {
            body: Some(FromClient::Hello(hello)),
        }) = decode(line)
        {
            hellos += 1;
            assert_eq!(hello.token, zero_token(), "frame {}: the token of hello", line.n);
        }
        let json = line.to_json();
        let bytes = String::from_utf8_lossy(&line.frame);
        for needle in needles {
            assert!(!json.contains(needle.as_str()), "line {} holds {needle}", line.n);
            assert!(!bytes.contains(needle.as_str()), "frame {} holds {needle}", line.n);
        }
    }
    assert!(hellos >= 2, "one hello for each connection");
}

/// Fails when `text`, the file `name`, holds one of `needles`.
fn check_text_has_no_secret(name: &str, text: &str, needles: &[String]) {
    for needle in needles {
        assert!(!text.contains(needle.as_str()), "{name} holds {needle}");
    }
}

/// What every check of a leak looks for: the places of temp roots, the home
/// folder, the user and the host name of whoever runs the test. A needle of
/// fewer than 3 characters would match by chance and is left out.
async fn leak_needles() -> Vec<String> {
    let mut needles: Vec<String> = ["/tmp/", "/private/", "/var/folders/", "/Users/", "pw-p4-"]
        .iter()
        .map(|s| s.to_string())
        .collect();
    for name in ["HOME", "USER"] {
        if let Some(value) = std::env::var_os(name) {
            needles.push(value.to_string_lossy().into_owned());
        }
    }
    let run = tokio::process::Command::new("hostname").kill_on_drop(true).output();
    let output = within("hostname", WAIT, run).await.expect("hostname runs");
    assert!(output.status.success(), "hostname: {}", String::from_utf8_lossy(&output.stderr));
    let host = String::from_utf8_lossy(&output.stdout).trim().to_string();
    if let Some((short, _)) = host.split_once('.') {
        needles.push(short.to_string());
    }
    needles.push(host);
    needles.retain(|needle| needle.len() >= 3);
    needles
}

/// The five parts of 6.2 in a session, each with the numbers `n` of the
/// frames that hold it. The client frames are found in their order; each
/// answer that the recorder waited for is after its client frame and before
/// the next one; the other events are after their client frame, in the same
/// connection, in any order. At the end, every client frame and every host
/// frame that answers something must be one that the walk took.
struct Walk {
    lines: Vec<Line>,
    frames: Vec<Frame>,
    at: usize,
    parts: Vec<(&'static str, Vec<u64>)>,
    seen: HashSet<usize>,
}

impl Walk {
    fn new(lines: Vec<Line>) -> Walk {
        let frames = lines.iter().map(decode).collect();
        Walk {
            lines,
            frames,
            at: 0,
            parts: Vec::new(),
            seen: HashSet::new(),
        }
    }

    fn part(&mut self, name: &'static str) {
        self.parts.push((name, Vec::new()));
    }

    fn note(&mut self, index: usize) {
        self.seen.insert(index);
        let n = self.lines[index].n;
        if let Some((_, list)) = self.parts.last_mut()
            && !list.contains(&n)
        {
            list.push(n);
        }
    }

    /// The next client frame of `conn` that `pick` takes, after the last one.
    fn client<T>(&mut self, conn: u32, what: &str, pick: impl Fn(&Frame) -> Option<T>) -> (usize, T) {
        let start = self.at;
        for index in start..self.frames.len() {
            if self.lines[index].conn == conn
                && self.lines[index].dir == Dir::Client
                && let Some(found) = pick(&self.frames[index])
            {
                self.at = index + 1;
                self.note(index);
                return (index, found);
            }
        }
        panic!("connection {conn}: no {what} after frame {}", start)
    }

    /// The first host frame of `conn` after `after` that `pick` takes.
    fn host<T>(&mut self, conn: u32, after: usize, what: &str, pick: impl Fn(&Frame) -> Option<T>) -> (usize, T) {
        for index in after + 1..self.frames.len() {
            if self.lines[index].conn == conn
                && self.lines[index].dir == Dir::Host
                && let Some(found) = pick(&self.frames[index])
            {
                self.note(index);
                return (index, found);
            }
        }
        panic!("connection {conn}: no {what} after frame {}", self.lines[after].n)
    }

    /// The host terminal frames on `handle` after `after` until their bytes
    /// hold `text` (or reach `len` bytes, for a snapshot).
    fn output(&mut self, conn: u32, after: usize, handle: u16, snapshot: bool, done: impl Fn(&[u8]) -> bool) -> usize {
        let mut bytes = Vec::new();
        let mut last = after;
        while !done(&bytes) {
            let (index, payload) = self.host(conn, last, "terminal frames", |frame| match frame {
                Frame::Output(header, payload) if header.stream == handle && (header.flags & FLAG_SNAPSHOT != 0) == snapshot => {
                    Some(payload.clone())
                }
                _ => None,
            });
            bytes.extend_from_slice(&payload);
            last = index;
        }
        last
    }

    /// Fails on a frame that is not in the list of 6.2: a client frame that
    /// the walk did not take, or a host frame that is not a `host_event`, a
    /// `session_event` or terminal bytes and that the walk did not take (a
    /// `goodbye`, a second result, another `stream_error`).
    fn nothing_else(&self) {
        for (index, frame) in self.frames.iter().enumerate() {
            if self.seen.contains(&index) {
                continue;
            }
            let n = self.lines[index].n;
            match frame {
                Frame::Client(_) | Frame::Input(..) => panic!("frame {n}: a client frame outside the list: {frame:?}"),
                Frame::Host(pb::HostMessage {
                    body: Some(FromHost::HostEvent(_) | FromHost::SessionEvent(_)),
                })
                | Frame::Output(..) => {}
                Frame::Host(_) => panic!("frame {n}: a host frame outside the list: {frame:?}"),
            }
        }
    }

    fn before(&self, answer: usize, next: usize, what: &str) {
        assert!(
            answer < next,
            "{what} (frame {}) comes after the next client frame (frame {})",
            self.lines[answer].n,
            self.lines[next].n
        );
    }
}

fn client_body(frame: &Frame) -> Option<&FromClient> {
    match frame {
        Frame::Client(pb::ClientMessage { body: Some(body) }) => Some(body),
        _ => None,
    }
}

fn host_body(frame: &Frame) -> Option<&FromHost> {
    match frame {
        Frame::Host(pb::HostMessage { body: Some(body) }) => Some(body),
        _ => None,
    }
}

fn command_body(frame: &Frame) -> Option<(&str, &Body)> {
    match client_body(frame) {
        Some(FromClient::Command(pb::Command {
            command_id,
            body: Some(body),
        })) => Some((command_id.as_str(), body)),
        _ => None,
    }
}

fn result_of<'a>(frame: &'a Frame, command_id: &str) -> Option<&'a Outcome> {
    match host_body(frame) {
        Some(FromHost::CommandResult(pb::CommandResult {
            command_id: id,
            result: Some(result),
        })) if id == command_id => Some(result),
        _ => None,
    }
}

fn change(frame: &Frame) -> Option<&HostChange> {
    match host_body(frame) {
        Some(FromHost::HostEvent(pb::HostEvent { event: Some(event), .. })) => Some(event),
        _ => None,
    }
}

fn event_on(frame: &Frame, handle: u32) -> Option<&pb::AgentEvent> {
    match host_body(frame) {
        Some(FromHost::SessionEvent(pb::SessionEvent {
            handle: h,
            event: Some(event),
        })) if *h == handle => Some(event),
        _ => None,
    }
}

fn subscribe_to<'a>(frame: &'a Frame, stream: &str) -> Option<&'a pb::Subscribe> {
    match client_body(frame) {
        Some(FromClient::Subscribe(subscribe)) if subscribe.stream == stream => Some(subscribe),
        _ => None,
    }
}

fn reset_on(frame: &Frame, handle: u32) -> Option<&pb::ResumeReset> {
    match host_body(frame) {
        Some(FromHost::ResumeReset(reset)) if reset.handle == handle => Some(reset),
        _ => None,
    }
}

fn input_holding(frame: &Frame, text: &str) -> Option<u16> {
    match frame {
        Frame::Input(header, payload) if String::from_utf8_lossy(payload).contains(text) => Some(header.stream),
        _ => None,
    }
}

fn contains(bytes: &[u8], text: &str) -> bool {
    String::from_utf8_lossy(bytes).contains(text)
}

/// Checks the list of 6.2 in a session and gives the parts with their frames.
fn check_complete(lines: Vec<Line>) -> Vec<(&'static str, Vec<u64>)> {
    let mut walk = Walk::new(lines);

    walk.part("1. connection 1: hello, welcome, the host stream");
    let (hello, ()) = walk.client(1, "hello", |frame| match client_body(frame) {
        Some(FromClient::Hello(hello)) if hello.protocol == 1 && hello.resume.is_empty() => Some(()),
        _ => None,
    });
    let (welcome, ()) = walk.host(1, hello, "welcome", |frame| match host_body(frame) {
        Some(FromHost::Welcome(welcome)) if welcome.protocol == 1 => Some(()),
        _ => None,
    });
    let (sub, subscribe) = walk.client(1, "subscribe host", |frame| subscribe_to(frame, "host").cloned());
    walk.before(welcome, sub, "welcome");
    let host_handle = subscribe.handle;
    let (snapshot, ()) = walk.host(1, sub, "the snapshot of host", |frame| {
        reset_on(frame, host_handle)
            .filter(|reset| matches!(reset.state, Some(ResetState::Host(_))))
            .map(|_| ())
    });

    walk.part("2. a terminal: open, subscribe, input, output, resize");
    let (open, open_id) = walk.client(1, "open_terminal", |frame| match command_body(frame) {
        Some((id, Body::OpenTerminal(_))) => Some(id.to_string()),
        _ => None,
    });
    walk.before(snapshot, open, "the snapshot of host");
    let (opened, terminal_id) = walk.host(1, open, "the result of open_terminal", |frame| match result_of(frame, &open_id) {
        Some(Outcome::Terminal(info)) => Some(info.terminal_id.clone()),
        _ => None,
    });
    let (upsert, ()) = walk.host(1, open, "terminal_upserted", |frame| match change(frame) {
        Some(HostChange::TerminalUpserted(info)) if info.terminal_id == terminal_id => Some(()),
        _ => None,
    });
    let term_stream = format!("term:{terminal_id}");
    let (sub, subscribe) = walk.client(1, "subscribe term", |frame| subscribe_to(frame, &term_stream).cloned());
    walk.before(opened, sub, "the result of open_terminal");
    walk.before(upsert, sub, "terminal_upserted");
    assert!(subscribe.position.is_none(), "the first subscribe of the terminal has no position");
    let term_handle = subscribe.handle;
    let (reset_at, snapshot_bytes) = walk.host(1, sub, "the reset of the terminal", |frame| {
        reset_on(frame, term_handle).and_then(|reset| match &reset.state {
            Some(ResetState::Terminal(terminal)) => Some(terminal.snapshot_bytes),
            _ => None,
        })
    });
    let snapshot_end = walk.output(1, reset_at, term_handle as u16, true, |bytes| bytes.len() as u64 >= snapshot_bytes);
    let (input, handle) = walk.client(1, "the input echo bastion-v1", |frame| input_holding(frame, "echo bastion-v1"));
    assert_eq!(u32::from(handle), term_handle, "the input goes to the terminal stream");
    walk.before(snapshot_end, input, "the snapshot frames");
    let output = walk.output(1, input, term_handle as u16, false, |bytes| contains(bytes, FIRST_OUTPUT));
    let (resize, resize_id) = walk.client(1, "resize_terminal", |frame| match command_body(frame) {
        Some((id, Body::ResizeTerminal(r))) if (r.cols, r.rows) == (100, 30) && r.terminal_id == terminal_id => Some(id.to_string()),
        _ => None,
    });
    walk.before(output, resize, "the output with bastion-v1");
    let (resized, outcome) = walk.host(1, resize, "the result of resize_terminal", |frame| {
        result_of(frame, &resize_id).cloned()
    });
    assert!(!matches!(outcome, Outcome::Error(_)), "resize_terminal failed: {outcome:?}");
    let (resize_event, ()) = walk.host(1, resize, "terminal_upserted at 100 by 30", |frame| match change(frame) {
        Some(HostChange::TerminalUpserted(info)) if info.terminal_id == terminal_id && (info.cols, info.rows) == (100, 30) => Some(()),
        _ => None,
    });

    walk.part("3. a chat: create, subscribe, prompt, approval, turn");
    let (create, create_id) = walk.client(1, "create_chat", |frame| match command_body(frame) {
        Some((id, Body::CreateChat(_))) => Some(id.to_string()),
        _ => None,
    });
    walk.before(resized, create, "the result of resize_terminal");
    walk.before(resize_event, create, "terminal_upserted at 100 by 30");
    let (created, chat_id) = walk.host(1, create, "the result of create_chat", |frame| match result_of(frame, &create_id) {
        Some(Outcome::Chat(chat)) => Some(chat.chat_id.clone()),
        _ => None,
    });
    let session_stream = format!("session:{chat_id}");
    let (sub, subscribe) = walk.client(1, "subscribe session", |frame| subscribe_to(frame, &session_stream).cloned());
    walk.before(created, sub, "the result of create_chat");
    let session_handle = subscribe.handle;
    let (session_reset, ()) = walk.host(1, sub, "the reset of the chat", |frame| {
        reset_on(frame, session_handle)
            .filter(|reset| matches!(reset.state, Some(ResetState::Session(_))))
            .map(|_| ())
    });
    let (send, send_id) = walk.client(1, "send_prompt", |frame| match command_body(frame) {
        Some((id, Body::SendPrompt(prompt))) if prompt.chat_id == chat_id => Some(id.to_string()),
        _ => None,
    });
    walk.before(session_reset, send, "the reset of the chat");
    let (accepted, ()) = walk.host(1, send, "send_prompt ACCEPTED", |frame| match result_of(frame, &send_id) {
        Some(Outcome::Prompt(status)) if status.state == pb::PromptState::Accepted as i32 => Some(()),
        _ => None,
    });
    let in_turn = |name: &'static str, fits: fn(&pb::AgentEvent) -> bool| {
        move |frame: &Frame| event_on(frame, session_handle).filter(|event| fits(event)).map(|_| name)
    };
    let (started, _) = walk.host(
        1,
        send,
        "turn_started",
        in_turn("turn_started", |e| matches!(e.body, Some(EventBody::TurnStarted(_)))),
    );
    let (item_started, _) = walk.host(
        1,
        send,
        "a transient item_started",
        in_turn("item_started", |e| e.seq == 0 && matches!(e.body, Some(EventBody::ItemStarted(_)))),
    );
    let (item_delta, _) = walk.host(
        1,
        send,
        "a transient item_delta of text",
        in_turn("item_delta", |e| {
            e.seq == 0 && matches!(&e.body, Some(EventBody::ItemDelta(d)) if d.channel == pb::DeltaChannel::Text as i32)
        }),
    );
    let (requested, request_id) = walk.host(1, send, "approval_requested", |frame| {
        event_on(frame, session_handle).and_then(|event| match &event.body {
            Some(EventBody::ApprovalRequested(request)) => Some(request.request_id.clone()),
            _ => None,
        })
    });
    let (answer, answer_id) = walk.client(1, "answer_approval ALLOW_ONCE", |frame| match command_body(frame) {
        Some((id, Body::AnswerApproval(a))) if a.request_id == request_id && a.decision == pb::ApprovalOption::AllowOnce as i32 => {
            Some(id.to_string())
        }
        _ => None,
    });
    walk.before(accepted, answer, "send_prompt ACCEPTED");
    walk.before(started, answer, "turn_started");
    walk.before(item_started, answer, "the transient item_started");
    walk.before(item_delta, answer, "the transient item_delta of text");
    walk.before(requested, answer, "approval_requested");
    let (_, outcome) = walk.host(1, answer, "the result of answer_approval", |frame| {
        result_of(frame, &answer_id).cloned()
    });
    assert!(!matches!(outcome, Outcome::Error(_)), "answer_approval failed: {outcome:?}");
    let resolved = walk
        .host(1, answer, "approval_resolved ALLOW_ONCE", |frame| {
            event_on(frame, session_handle).and_then(|event| match &event.body {
                Some(EventBody::ApprovalResolved(r)) if r.outcome == pb::ApprovalOutcome::AllowOnce as i32 => Some(()),
                _ => None,
            })
        })
        .0;
    let completed = |kind: pb::ItemKind| {
        move |frame: &Frame| {
            event_on(frame, session_handle).and_then(|event| match &event.body {
                Some(EventBody::ItemCompleted(pb::ItemCompleted { item: Some(item) })) if item.kind == kind as i32 => Some(()),
                _ => None,
            })
        }
    };
    let tool = walk
        .host(1, answer, "item_completed of the tool call", completed(pb::ItemKind::ToolCall))
        .0;
    let text = walk
        .host(1, answer, "item_completed of the text", completed(pb::ItemKind::AssistantText))
        .0;
    let (turn_completed, _) = walk.host(
        1,
        answer,
        "turn_completed",
        in_turn("turn_completed", |e| matches!(e.body, Some(EventBody::TurnCompleted(_)))),
    );
    assert!(
        resolved < turn_completed && tool < turn_completed && text < turn_completed,
        "the turn completes last"
    );
    let (idle, _) = walk.host(
        1,
        answer,
        "session_state IDLE",
        in_turn(
            "session_state",
            |e| matches!(e.body, Some(EventBody::SessionState(s)) if s.state == pb::SessionState::Idle as i32),
        ),
    );
    // The `chat_upserted` of the end of the turn, not the one of `create_chat`.
    let (chat_upserted, ()) = walk.host(1, answer, "chat_upserted IDLE", |frame| match change(frame) {
        Some(HostChange::ChatUpserted(chat)) if chat.chat_id == chat_id && chat.state == pb::SessionState::Idle as i32 => Some(()),
        _ => None,
    });

    walk.part("4. one ping and its pong");
    let (ping, nonce) = walk.client(1, "ping", |frame| match client_body(frame) {
        Some(FromClient::Ping(ping)) => Some(ping.nonce),
        _ => None,
    });
    walk.before(turn_completed, ping, "turn_completed");
    walk.before(idle, ping, "session_state IDLE");
    walk.before(chat_upserted, ping, "chat_upserted IDLE");
    walk.host(1, ping, "pong", |frame| match host_body(frame) {
        Some(FromHost::Pong(pong)) if pong.nonce == nonce => Some(()),
        _ => None,
    });

    walk.part("5. connection 2: resume, input, close");
    let (hello, ()) = walk.client(2, "hello", |frame| match client_body(frame) {
        Some(FromClient::Hello(hello)) if hello.protocol == 1 && hello.resume.is_empty() => Some(()),
        _ => None,
    });
    walk.host(2, hello, "welcome", |frame| match host_body(frame) {
        Some(FromHost::Welcome(_)) => Some(()),
        _ => None,
    });
    let (sub_host, host2) = walk.client(2, "subscribe host", |frame| subscribe_to(frame, "host").map(|s| s.handle));
    let (sub_term, (term2, term_at)) = walk.client(2, "subscribe term with a position", |frame| {
        subscribe_to(frame, &term_stream).and_then(|s| s.position.map(|p| (s.handle, p)))
    });
    let (sub_chat, (chat2, chat_at)) = walk.client(2, "subscribe session with a position", |frame| {
        subscribe_to(frame, &session_stream).and_then(|s| s.position.map(|p| (s.handle, p)))
    });
    let (term_end, chat_end) = ends_of_connection(&walk, term_handle, session_handle);
    assert_eq!(term_at, term_end, "the terminal is resumed where connection 1 ended");
    assert_eq!(chat_at, chat_end, "the chat is resumed at the last seq of connection 1");
    let answer_on = |handle: u32| {
        move |frame: &Frame| match host_body(frame) {
            Some(FromHost::ResumeCurrent(r)) if r.handle == handle => Some(()),
            Some(FromHost::ResumeDelta(r)) if r.handle == handle => Some(()),
            Some(FromHost::ResumeReset(r)) if r.handle == handle => Some(()),
            _ => None,
        }
    };
    let host_answer = walk.host(2, sub_host, "the reset of host", answer_on(host2)).0;
    let term_answer = walk.host(2, sub_term, "the resume answer of the terminal", answer_on(term2)).0;
    let chat_answer = walk.host(2, sub_chat, "the resume answer of the chat", answer_on(chat2)).0;
    let (input, handle) = walk.client(2, "the input echo bastion-v1-again", |frame| {
        input_holding(frame, "echo bastion-v1-again")
    });
    assert_eq!(u32::from(handle), term2, "the input goes to the terminal stream");
    walk.before(host_answer, input, "the reset of host");
    walk.before(term_answer, input, "the resume answer of the terminal");
    walk.before(chat_answer, input, "the resume answer of the chat");
    let output = walk.output(2, input, term2 as u16, false, |bytes| contains(bytes, SECOND_OUTPUT));
    let (close, close_id) = walk.client(2, "close_terminal", |frame| match command_body(frame) {
        Some((id, Body::CloseTerminal(c))) if c.terminal_id == terminal_id => Some(id.to_string()),
        _ => None,
    });
    walk.before(output, close, "the output with bastion-v1-again");
    walk.host(2, close, "done of close_terminal", |frame| match result_of(frame, &close_id) {
        Some(Outcome::Done(_)) => Some(()),
        _ => None,
    });
    walk.host(2, close, "terminal_removed", |frame| match change(frame) {
        Some(HostChange::TerminalRemoved(removed)) if removed.terminal_id == terminal_id => Some(()),
        _ => None,
    });
    walk.host(2, close, "stream_error NOT_FOUND", |frame| match host_body(frame) {
        Some(FromHost::StreamError(error))
            if error.handle == term2 && error.ended && error.error.as_ref().is_some_and(|e| e.code == pb::ErrorCode::NotFound as i32) =>
        {
            Some(())
        }
        _ => None,
    });
    walk.nothing_else();
    contiguous(&walk, &[(1, term_handle), (2, term2)]);
    walk.parts
}

/// Where connection 1 left the terminal and the chat, read from its frames:
/// the end of its last log frame on the terminal, and the last stored `seq`
/// on the chat (of its reset when no event came), each in the epoch of its
/// reset.
fn ends_of_connection(walk: &Walk, term_handle: u32, session_handle: u32) -> (pb::Position, pb::Position) {
    let mut terminal = None;
    let mut session = None;
    for (line, frame) in walk.lines.iter().zip(&walk.frames).filter(|(line, _)| line.conn == 1) {
        match frame {
            Frame::Host(pb::HostMessage {
                body: Some(FromHost::ResumeReset(reset)),
            }) => match &reset.state {
                Some(ResetState::Terminal(state)) if reset.handle == term_handle => {
                    terminal = Some(pb::Position {
                        epoch: reset.epoch,
                        at: state.offset,
                    })
                }
                Some(ResetState::Session(state)) if reset.handle == session_handle => {
                    session = Some(pb::Position {
                        epoch: reset.epoch,
                        at: state.seq,
                    })
                }
                _ => {}
            },
            Frame::Output(header, payload) if u32::from(header.stream) == term_handle && header.flags & FLAG_SNAPSHOT == 0 => {
                let position = terminal
                    .as_mut()
                    .unwrap_or_else(|| panic!("frame {}: log bytes before the reset", line.n));
                position.at = header.offset + payload.len() as u64;
            }
            _ => {
                if let Some(event) = event_on(frame, session_handle).filter(|event| event.seq > 0) {
                    let position = session
                        .as_mut()
                        .unwrap_or_else(|| panic!("frame {}: an event before the reset", line.n));
                    position.at = event.seq;
                }
            }
        }
    }
    (
        terminal.expect("connection 1 had a terminal reset"),
        session.expect("connection 1 had a session reset"),
    )
}

/// The log frames of the terminal, on each `(conn, handle)` in turn, follow
/// each other with no gap and no overlap, from the offset of the first reset.
fn contiguous(walk: &Walk, handles: &[(u32, u32)]) {
    let mut next: Option<u64> = None;
    for (line, frame) in walk.lines.iter().zip(&walk.frames) {
        if next.is_none()
            && line.conn == handles[0].0
            && let Some(ResetState::Terminal(state)) = reset_on(frame, handles[0].1).and_then(|r| r.state.as_ref())
        {
            next = Some(state.offset);
        }
        if let Frame::Output(header, payload) = frame
            && header.flags & FLAG_SNAPSHOT == 0
            && handles.contains(&(line.conn, u32::from(header.stream)))
        {
            let expected = next.unwrap_or_else(|| panic!("frame {}: log bytes before the reset", line.n));
            assert_eq!(header.offset, expected, "frame {}: the offset follows the last frame", line.n);
            next = Some(expected + payload.len() as u64);
        }
    }
    assert!(next.is_some(), "no terminal reset");
}

// ------------------------------------------------------------- the tests

#[tokio::test(flavor = "multi_thread")]
async fn e701_record() {
    let recording = record().await;
    let (folder, _temp) = match std::env::var_os("BASTION_RECORD") {
        Some(folder) => (PathBuf::from(folder), None),
        None => {
            let temp = tempfile::Builder::new().prefix("pw-e701-").tempdir().expect("a temp folder");
            (temp.path().to_path_buf(), Some(temp))
        }
    };
    write_files(&folder, &recording).await;
    let lines = parse_session(&String::from_utf8_lossy(&read_async(&folder.join("session.jsonl")).await));
    assert_eq!(lines.len(), recording.lines.len());
    let mut needles = recording.roots.clone();
    needles.extend(leak_needles().await);
    check_no_secret(&lines, &needles);
    // The list of 6.2 is a list of protocol 1: a live run of a later
    // protocol sends another `hello`.
    if PROTOCOL_VERSION == 1 {
        check_complete(lines);
    }
}

#[test]
fn e701_frozen() {
    let proto = read(&frozen("bastion.proto"));
    let session = read(&frozen("session.jsonl"));
    let expected = read(&frozen("expected-client.json"));
    let record_claude = read(Path::new(RECORD_CLAUDE));
    assert_eq!(sha256(&proto), PROTO_SHA256, "bastion.proto changed");
    assert_eq!(sha256(&session), SESSION_SHA256, "session.jsonl changed");
    assert_eq!(sha256(&expected), EXPECTED_SHA256, "expected-client.json changed");
    assert_eq!(sha256(&record_claude), RECORD_CLAUDE_SHA256, "support/record_claude.rs changed");
    let manifest = read(&frozen("manifest.json"));
    let value: Value = serde_json::from_slice(&manifest).expect("manifest.json is JSON");
    let commit = value["commit"].as_str().unwrap_or_default();
    assert!(is_commit(commit), "the commit: {value}");
    let hashes = Hashes {
        proto: &proto,
        session: &session,
        expected: &expected,
        record_claude: &record_claude,
    };
    let frames = String::from_utf8_lossy(&session).lines().count();
    assert_eq!(
        String::from_utf8_lossy(&manifest),
        manifest_text(1, commit, &hashes, frames),
        "manifest.json agrees with the frozen files"
    );
}

#[test]
fn e701_expected_is_rebuilt_from_the_session() {
    // The frozen session holds no temp root, so no root is replaced.
    let rebuilt = expected_text(&frozen_session(), &[]);
    let frozen = String::from_utf8_lossy(&read(&frozen("expected-client.json"))).into_owned();
    assert_eq!(rebuilt, frozen, "expected-client.json is a function of session.jsonl alone");
}

#[test]
fn e701_session_is_complete() {
    let lines = frozen_session();
    let mut counts: Vec<((u32, &str), usize)> = Vec::new();
    for line in &lines {
        let key = (line.conn, line.dir.name());
        match counts.iter_mut().find(|(k, _)| *k == key) {
            Some((_, count)) => *count += 1,
            None => counts.push((key, 1)),
        }
    }
    for (part, mut frames) in check_complete(lines) {
        frames.sort_unstable();
        println!("{part}: {frames:?}");
    }
    for ((conn, dir), count) in counts {
        println!("connection {conn}, {dir}: {count} frames");
    }
}

#[tokio::test]
async fn e701_no_secret_is_recorded() {
    let needles = leak_needles().await;
    check_no_secret(&frozen_session(), &needles);
    for name in ["expected-client.json", "manifest.json"] {
        let text = String::from_utf8_lossy(&read_async(&frozen(name)).await).into_owned();
        check_text_has_no_secret(name, &text, &needles);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn e701_a_hello_is_recorded_with_the_zero_token() {
        let hello = pb::ClientMessage {
            body: Some(FromClient::Hello(pb::Hello {
                protocol: 1,
                token: "ab".repeat(32),
                device_id: new_id(),
                ..Default::default()
            })),
        };
        let frame = encode_client(&hello).expect("a frame");
        match decode_client(&without_token(&frame)) {
            Ok(ClientFrame::Message(pb::ClientMessage {
                body: Some(FromClient::Hello(recorded)),
            })) => assert_eq!(recorded.token, zero_token()),
            other => panic!("not a hello: {other:?}"),
        }
        let ping = encode_client(&pb::ClientMessage {
            body: Some(FromClient::Ping(pb::Ping { nonce: 7 })),
        })
        .expect("a frame");
        assert_eq!(without_token(&ping), ping, "any other frame stays as it is");
    }

    #[test]
    fn e701_ids_are_named_in_the_order_of_first_use() {
        let (a, b) = (new_id(), new_id());
        let frame = |text: &str| {
            let mut frame = vec![KIND_MESSAGE];
            frame.extend_from_slice(text.as_bytes());
            frame
        };
        let lines: Vec<Line> = [format!("{b} {a}"), format!("{a} x {b}")]
            .iter()
            .enumerate()
            .map(|(i, text)| Line {
                n: i as u64 + 1,
                conn: 1,
                dir: Dir::Host,
                at_ms: 0,
                frame: frame(text),
            })
            .collect();
        let ids = Ids::of(&lines);
        assert_eq!((ids.name(&b), ids.name(&a)), ("<id:1>".to_string(), "<id:2>".to_string()));
    }

    #[tokio::test]
    #[should_panic(expected = "a recording is never written over")]
    async fn e701_a_recording_is_never_written_over() {
        let temp = tempfile::Builder::new().prefix("pw-e701-").tempdir().expect("a temp folder");
        tokio::fs::write(temp.path().join("manifest.json"), b"{}")
            .await
            .expect("a manifest");
        let recording = Recording {
            lines: Vec::new(),
            roots: Vec::new(),
        };
        write_files(temp.path(), &recording).await;
    }

    #[test]
    #[should_panic(expected = "the offset follows the last frame")]
    fn e701_a_gap_in_the_terminal_is_found() {
        let mut lines = frozen_session();
        let logs: Vec<usize> = lines
            .iter()
            .enumerate()
            .filter(|(_, line)| matches!(decode(line), Frame::Output(header, _) if header.flags & FLAG_SNAPSHOT == 0))
            .map(|(index, _)| index)
            .collect();
        // A log frame in the middle: the end of each connection stays.
        lines.remove(logs[1]);
        check_complete(lines);
    }

    #[test]
    #[should_panic(expected = "a host frame outside the list")]
    fn e701_a_frame_outside_the_list_is_found() {
        let mut lines = frozen_session();
        let last = lines.iter().rposition(|line| line.conn == 1).expect("connection 1");
        let goodbye = pb::HostMessage {
            body: Some(FromHost::Goodbye(pb::Goodbye::default())),
        };
        lines.insert(
            last + 1,
            Line {
                n: 0,
                conn: 1,
                dir: Dir::Host,
                at_ms: 0,
                frame: bastion_protocol::message::encode_host(&goodbye).expect("a frame"),
            },
        );
        check_complete(lines);
    }

    #[test]
    fn e701_a_line_has_the_exact_form() {
        let line = Line {
            n: 1,
            conn: 1,
            dir: Dir::Client,
            at_ms: 0,
            frame: vec![1, 2, 3],
        };
        assert_eq!(line.to_json(), r#"{"n":1,"conn":1,"dir":"client","at_ms":0,"frame":"AQID"}"#);
    }
}
