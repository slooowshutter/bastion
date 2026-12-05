//! Card E713: one real session of protocol 2, recorded once and frozen as
//! `tests/fixtures/protocol/v2/` (CONTRACTS-7.md 6.1 to 6.3), in the form of
//! card E701 (`e701_record.rs` and `tests/fixtures/protocol/v1/`): the frames
//! as they were on the wire, so that the tools and a later replay read `v2/`
//! as they read `v1/`.
//!
//! The tests that run in the gate read the frozen files only:
//! `e713_frozen` (the files, the manifest, the decode with the frozen
//! schema, every proof and signature, no leak) and `e713_session_is_complete`
//! (every arm, field and enum value that protocol 2 added). The recorder is a
//! tool: `e713_record` records only when `BASTION_RECORD_V2` names a folder.
//! It then runs this test binary again with an environment that it chooses
//! (the prompt of the shell, `HOME`, `USER`, `PATH`), so that nothing of the
//! machine that records reaches a frame.

mod common;
mod support;

#[path = "support/record_claude.rs"]
mod record_claude;

use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};
use std::future::Future;
use std::net::{IpAddr, SocketAddr};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use base64::Engine as _;
use base64::engine::general_purpose::STANDARD as BASE64;
use bastion_core::{BUILD, limits};
use bastion_net::carrier::{CarrierRx, CarrierTx};
use bastion_net::client::dial_ws;
use bastion_net::conn::{self, Host, PeerInfo, Via};
use bastion_net::devices::DeviceStore;
use bastion_net::keys::{self, HostKey, PendingFields};
use bastion_net::local::{self, LocalListener};
use bastion_net::pairing::Clock;
use bastion_net::ws::{self, PeerIdentity};
use bastion_protocol::frame::{FLAG_INPUT, FLAG_SNAPSHOT, KIND_MESSAGE, TerminalHeader, encode_terminal};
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
use bastion_protocol::{PROTOCOL_VERSION, PROTOCOL_VERSION_MIN};
use prost::bytes::Bytes;
use ring::rand::SystemRandom;
use ring::signature::{ECDSA_P256_SHA256_FIXED_SIGNING, EcdsaKeyPair};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use support::P4World;
use tokio::sync::{Notify, mpsc, watch};

/// The frozen folder of protocol 2, and the one of protocol 1.
const FROZEN: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/fixtures/protocol/v2");
const FROZEN_V1: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/fixtures/protocol/v1");

/// The schema of this commit, copied byte for byte into the frozen folder.
const PROTO: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../proto/bastion/v1/bastion.proto");

/// The test keys of CONTRACTS-7.md 3.3: the host key and the key of the
/// phone that pairs and connects with its key.
const VECTORS: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/fixtures/keys/vectors.json");

/// The folder of the repository, for `git rev-parse HEAD`.
const REPO: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../..");

/// The script of the stand-in `claude`: the one of E701, pinned again with
/// the files of `v2/`.
const RECORD_CLAUDE: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/tests/support/record_claude.rs");

/// The SHA-256 of the frozen files. They never change again.
const PROTO_SHA256: &str = "7db550dbaa39d4c128ec89151cd5f4f1b9c32374ba426d96847709de63015340";
const SESSION_SHA256: &str = "13eee23bf2827b1f8e3993918f6ccc77249e9faccbfc43372ebdee179d6bd3bd";
const EXPECTED_SHA256: &str = "05e895c86d0b67e4ea7c9eaf22e4d2168457ee9fe1378b90b2cf2805fa0b350f";
const RECORD_CLAUDE_SHA256: &str = "bf895557b3a9a35b8501da612e0e1e27f02dfd2edf6e7d21d7b1f10407b342ad";

/// What protocol 2 added that the session does not hold, each with its
/// reason. The README.md of the frozen folder lists the same.
const NOT_RECORDED: &[(&str, &str)] = &[
    (
        "SetPushKey.key_pem",
        "the key of Apple's push service is a secret: a recording never holds one, and `set_push_key` is recorded with no key (push off)",
    ),
    (
        "SetPushKey.key_id",
        "the host takes it only beside a key (`key_pem`), which a recording never holds",
    ),
    (
        "SetPushKey.team_id",
        "the host takes it only beside a key (`key_pem`), which a recording never holds",
    ),
];

/// The folder that the recorder writes into. A name of its own, so that a
/// run of E701's recorder never writes there.
const RECORD_VAR: &str = "BASTION_RECORD_V2";

/// Set in the environment of the run that records (see `e713_record`).
const CHILD_VAR: &str = "BASTION_RECORD_V2_CHILD";

/// The environment of the run that records: every name in it is the
/// recorder's own. The shell of the terminal, the stand-in `claude` and the
/// engine get it.
const CHILD_ENV: &[(&str, &str)] = &[
    ("PATH", "/usr/bin:/bin:/usr/sbin:/sbin"),
    ("HOME", "/var/empty"),
    ("USER", "bastion"),
    ("LOGNAME", "bastion"),
    ("SHELL", "/bin/sh"),
    ("LANG", "en_US.UTF-8"),
    ("PS1", "bastion$ "),
];

/// How much earlier than a limit of the host a wait of the recorder ends,
/// so that its panic names what did not come.
const MARGIN: Duration = Duration::from_secs(2);

/// How long the recorder waits for a frame. The host closes a client that
/// sends nothing for `PING_TIMEOUT`.
const WAIT: Duration = limits::PING_TIMEOUT.saturating_sub(MARGIN);

/// After each step the recorder waits until no frame came for this long, so
/// that the frames of a step come before the next client frame.
const SETTLE: Duration = Duration::from_millis(400);

/// The handles of the three streams, in the order of BastionKit.
const HOST: u16 = 1;
const TERM: u16 = 2;
const SESSION: u16 = 3;

/// The input of each connection to the terminal, and what the shell prints
/// for it on a line of its own.
const FIRST_INPUT: &[u8] = b"echo bastion-v2\r";
const FIRST_OUTPUT: &str = "\r\nbastion-v2\r\n";
const SECOND_INPUT: &[u8] = b"echo bastion-v2-again\r";
const SECOND_OUTPUT: &str = "\r\nbastion-v2-again\r\n";

/// The end of the prompt of the shell (`PS1` of `CHILD_ENV`).
const PROMPT: &str = "$ ";

/// The names that the session holds: the recorder's own.
const HOST_NAME: &str = "Test Host";
const MACHINE: &str = "test-machine";

/// What the phone gives for push: a token of the right form, not of Apple.
const PUSH_TOKEN: &str = "00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff";
const PUSH_TOPIC: &str = "com.marclamy.bastion";

/// The addresses of the peers of the tries of a pairing: three, because the
/// host counts at most `PAIR_TRIES_PER_PEER_MAX` failed tries of an address.
const TRY_PEERS: [&str; 3] = ["100.64.0.11", "100.64.0.12", "100.64.0.13"];

/// The kind names of the terminal frames.
const TERMINAL_INPUT: &str = "terminal.input";
const TERMINAL_OUTPUT: &str = "terminal.output";
const TERMINAL_SNAPSHOT: &str = "terminal.snapshot";

/// What no frozen file may hold: the places of a home folder and of temp
/// folders, and the prefixes of the temp folders of the tests.
const LEAK_PATTERNS: &[&str] = &["/Users/", "/home/", "/tmp/", "/private/", "/var/folders/", "pw-p4-", "pw-e713-"];

/// The token that a recorded `hello` holds in place of the real one.
fn zero_token() -> String {
    "0".repeat(64)
}

/// Every peer of the loopback listener is the owner, on the machine named
/// `MACHINE`.
struct Owner;

impl PeerIdentity for Owner {
    async fn is_owner(&self, _peer: SocketAddr) -> bool {
        true
    }

    async fn machine_name(&self, _peer: SocketAddr) -> String {
        MACHINE.to_string()
    }
}

/// Runs `future` within `limit`, or fails with the name of what it did.
async fn within<F: Future>(what: &str, limit: Duration, future: F) -> F::Output {
    match tokio::time::timeout(limit, future).await {
        Ok(output) => output,
        Err(_) => panic!("no end of {what} within {limit:?}"),
    }
}

fn unhex(text: &str) -> Vec<u8> {
    assert!(text.len().is_multiple_of(2), "hex of an odd length");
    (0..text.len())
        .step_by(2)
        .map(|at| u8::from_str_radix(&text[at..at + 2], 16).unwrap_or_else(|e| panic!("not hex: {e}")))
        .collect()
}

/// The two key pairs of `tests/fixtures/keys/vectors.json`, and the device
/// ID of its phone.
struct Vectors {
    host_pkcs8: Vec<u8>,
    host_public: Vec<u8>,
    device_pkcs8: Vec<u8>,
    device_public: Vec<u8>,
    device_id: String,
}

fn vectors() -> Vectors {
    let value: Value = serde_json::from_slice(&read(Path::new(VECTORS))).expect("vectors.json is JSON");
    let hex = |path: [&str; 2]| unhex(value[path[0]][path[1]].as_str().unwrap_or_else(|| panic!("vectors.json: {path:?}")));
    Vectors {
        host_pkcs8: hex(["host", "pkcs8"]),
        host_public: hex(["host", "public"]),
        device_pkcs8: hex(["device", "pkcs8"]),
        device_public: hex(["device", "public"]),
        device_id: value["device_id"].as_str().expect("vectors.json: device_id").to_string(),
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
#[derive(Debug, Clone, PartialEq)]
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

fn changes(frames: &[Frame]) -> impl Iterator<Item = &HostChange> {
    frames.iter().filter_map(|frame| match host_body(frame) {
        Some(FromHost::HostEvent(pb::HostEvent { event: Some(event), .. })) => Some(event),
        _ => None,
    })
}

fn agent_events(frames: &[Frame], handle: u16) -> impl Iterator<Item = &EventBody> {
    frames.iter().filter_map(move |frame| match host_body(frame) {
        Some(FromHost::SessionEvent(pb::SessionEvent {
            handle: h,
            event: Some(pb::AgentEvent { body: Some(event), .. }),
        })) if *h == u32::from(handle) => Some(event),
        _ => None,
    })
}

fn reset_of(frames: &[Frame], handle: u16) -> Option<&pb::ResumeReset> {
    frames.iter().find_map(|frame| match host_body(frame) {
        Some(FromHost::ResumeReset(reset)) if reset.handle == u32::from(handle) => Some(reset),
        _ => None,
    })
}

/// The epoch and the terminal reset of the first reset on `handle`.
fn terminal_reset(frames: &[Frame], handle: u16) -> Option<(u32, pb::TerminalReset)> {
    reset_of(frames, handle).and_then(|reset| match &reset.state {
        Some(ResetState::Terminal(terminal)) => Some((reset.epoch, *terminal)),
        _ => None,
    })
}

/// The bytes of the terminal frames on `handle`: the snapshot or the log.
fn terminal_bytes(frames: &[Frame], handle: u16, snapshot: bool) -> Vec<u8> {
    let mut bytes = Vec::new();
    for frame in frames {
        if let Frame::Output(header, payload) = frame
            && header.stream == handle
            && (header.flags & FLAG_SNAPSHOT != 0) == snapshot
        {
            bytes.extend_from_slice(payload);
        }
    }
    bytes
}

/// True when the log on `handle` holds `marker`, and the prompt after it:
/// the shell printed all of its answer.
fn answered(frames: &[Frame], handle: u16, marker: &str) -> Option<()> {
    let log = String::from_utf8_lossy(&terminal_bytes(frames, handle, false)).into_owned();
    let at = log.find(marker)?;
    log[at + marker.len()..].contains(PROMPT).then_some(())
}

fn upserted(frames: &[Frame], terminal_id: &str, fits: impl Fn(&pb::TerminalInfo) -> bool) -> Option<()> {
    changes(frames)
        .any(|change| matches!(change, HostChange::TerminalUpserted(info) if info.terminal_id == terminal_id && fits(info)))
        .then_some(())
}

/// The epoch of a resume answer on `handle`, of any of the three kinds.
fn resume_answer(frames: &[Frame], handle: u16, epoch_before: u32) -> Option<u32> {
    let handle = u32::from(handle);
    frames.iter().find_map(|frame| match host_body(frame) {
        Some(FromHost::ResumeCurrent(current)) if current.handle == handle => Some(epoch_before),
        Some(FromHost::ResumeDelta(delta)) if delta.handle == handle => Some(delta.epoch),
        Some(FromHost::ResumeReset(reset)) if reset.handle == handle => Some(reset.epoch),
        _ => None,
    })
}

fn offer_upserted(frames: &[Frame], fits: impl Fn(&pb::PairOfferInfo) -> bool) -> Option<()> {
    changes(frames)
        .any(|change| matches!(change, HostChange::PairOfferUpserted(info) if fits(info)))
        .then_some(())
}

fn offer_ended(frames: &[Frame], offer_id: &str) -> Option<i32> {
    changes(frames).find_map(|change| match change {
        HostChange::PairOfferEnded(ended) if ended.offer_id == offer_id => Some(ended.outcome),
        _ => None,
    })
}

fn pending_of(frames: &[Frame]) -> Option<pb::PairPending> {
    frames.iter().find_map(|frame| match host_body(frame) {
        Some(FromHost::PairPending(pending)) => Some(pending.clone()),
        _ => None,
    })
}

fn result_of(frames: &[Frame]) -> Option<pb::PairResult> {
    frames.iter().find_map(|frame| match host_body(frame) {
        Some(FromHost::PairResult(result)) => Some(result.clone()),
        _ => None,
    })
}

fn reject_of(frames: &[Frame]) -> Option<pb::Reject> {
    frames.iter().find_map(|frame| match host_body(frame) {
        Some(FromHost::Reject(reject)) => Some(reject.clone()),
        _ => None,
    })
}

fn challenge_of(frames: &[Frame]) -> Option<pb::KeyChallenge> {
    frames.iter().find_map(|frame| match host_body(frame) {
        Some(FromHost::KeyChallenge(challenge)) => Some(challenge.clone()),
        _ => None,
    })
}

/// The positions that the client holds after `conn`, from the host frames
/// of that connection as they were read: the terminal at the end of the last
/// log frame, the chat at the last stored event.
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
        terminal.expect("the connection had a terminal reset"),
        session.expect("the connection had a session reset"),
    )
}

// ------------------------------------------------------------ the recorder

/// The lines of the session as they were read, shared by every connection.
#[derive(Clone)]
struct Recorder(Arc<Shared>);

struct Shared {
    book: Mutex<Book>,
    /// Woken at each new line and at each end of a connection.
    changed: Notify,
    start: std::time::Instant,
}

#[derive(Default)]
struct Book {
    lines: Vec<Line>,
    /// Connections that the recorder cut: what their reader still gets is
    /// not recorded.
    cut: HashSet<u32>,
    /// Connections that the host closed.
    ended: HashSet<u32>,
}

impl Recorder {
    fn new() -> Recorder {
        Recorder(Arc::new(Shared {
            book: Mutex::new(Book::default()),
            changed: Notify::new(),
            start: std::time::Instant::now(),
        }))
    }

    fn book(&self) -> std::sync::MutexGuard<'_, Book> {
        self.0.book.lock().expect("the lock of the recorder")
    }

    fn push(&self, conn: u32, dir: Dir, frame: Vec<u8>) {
        {
            let at_ms = self.0.start.elapsed().as_millis() as u64;
            let mut book = self.book();
            if book.cut.contains(&conn) {
                return;
            }
            let n = book.lines.len() as u64 + 1;
            book.lines.push(Line {
                n,
                conn,
                dir,
                at_ms,
                frame,
            });
        }
        self.0.changed.notify_waiters();
    }

    fn cut(&self, conn: u32) {
        self.book().cut.insert(conn);
    }

    fn end(&self, conn: u32) {
        self.book().ended.insert(conn);
        self.0.changed.notify_waiters();
    }

    fn lines(&self) -> Vec<Line> {
        self.book().lines.clone()
    }

    /// Waits until `find` takes the book, at most `WAIT`.
    async fn until<T>(&self, what: &str, find: impl Fn(&Book) -> Option<T>) -> T {
        let deadline = tokio::time::Instant::now() + WAIT;
        loop {
            let notified = self.0.changed.notified();
            tokio::pin!(notified);
            notified.as_mut().enable();
            let found = {
                let book = self.book();
                find(&book)
            };
            if let Some(found) = found {
                return found;
            }
            if tokio::time::timeout_at(deadline, notified).await.is_err() {
                panic!("no {what} within {WAIT:?}");
            }
        }
    }

    /// Waits until no frame came for `SETTLE`.
    async fn settle(&self) {
        loop {
            let count = self.book().lines.len();
            tokio::time::sleep(SETTLE).await;
            if self.book().lines.len() == count {
                return;
            }
        }
    }
}

/// The host frames of `conn` so far, decoded.
fn host_frames(book: &Book, conn: u32) -> Vec<Frame> {
    book.lines
        .iter()
        .filter(|line| line.conn == conn && line.dir == Dir::Host)
        .map(decode)
        .collect()
}

/// The frame as it is recorded: a `hello` with a token gets the zero token,
/// decoded and encoded again. The engine gets the real one. A keyed `hello`
/// has no token and stays as it is.
fn without_token(frame: &[u8]) -> Vec<u8> {
    match decode_client(frame) {
        Ok(ClientFrame::Message(mut message)) => {
            let Some(FromClient::Hello(hello)) = message.body.as_mut() else {
                return frame.to_vec();
            };
            if hello.token.is_empty() {
                return frame.to_vec();
            }
            hello.token = zero_token();
            encode_client(&message).expect("a hello encodes again")
        }
        // Anything else is recorded as it is; the check of the form names a bad one.
        _ => frame.to_vec(),
    }
}

/// One connection of the recorder. A task reads each host frame into the
/// recorder; another writes the client frames in their order.
struct Conn {
    recorder: Recorder,
    conn: u32,
    out: mpsc::Sender<Bytes>,
}

impl Conn {
    fn over<R: CarrierRx, T: CarrierTx>(mut rx: R, mut tx: T, recorder: &Recorder, conn: u32) -> Conn {
        let reader = recorder.clone();
        tokio::spawn(async move {
            loop {
                match rx.recv().await {
                    Ok(Some(frame)) => reader.push(conn, Dir::Host, frame.to_vec()),
                    Ok(None) => break,
                    Err(error) => {
                        eprintln!("connection {conn}: the reader stopped: {error}");
                        break;
                    }
                }
            }
            reader.end(conn);
        });
        let (out, mut queue) = mpsc::channel::<Bytes>(64);
        tokio::spawn(async move {
            while let Some(frame) = queue.recv().await {
                if let Err(error) = tx.send(frame).await {
                    eprintln!("connection {conn}: the writer stopped: {error}");
                    break;
                }
            }
            tx.close().await;
        });
        Conn {
            recorder: recorder.clone(),
            conn,
            out,
        }
    }

    async fn ws(address: SocketAddr, recorder: &Recorder, conn: u32) -> Conn {
        let url = format!("ws://{address}{}", ws::SOCKET_PATH);
        let (rx, tx) = within("the dial of the WebSocket", WAIT, dial_ws(&url))
            .await
            .expect("the WebSocket of the engine opens");
        Conn::over(rx, tx, recorder, conn)
    }

    async fn local(socket: &Path, recorder: &Recorder, conn: u32) -> Conn {
        let (rx, tx) = within("the dial of the local socket", WAIT, local::connect(socket))
            .await
            .expect("the local socket of the engine opens");
        Conn::over(rx, tx, recorder, conn)
    }

    /// A connection that the engine serves as one of its WebSocket on the
    /// tailnet, from the peer `address`, over a socket pair: the seam of the
    /// engine for a peer of another address (`conn::serve_from`). The frames
    /// are those of the WebSocket.
    fn from_peer(host: &Host, address: IpAddr, recorder: &Recorder, conn: u32) -> Conn {
        let (client, server) = tokio::net::UnixStream::pair().expect("a socket pair");
        let (rx, tx) = local::split(server);
        let peer = PeerInfo {
            name: format!("the recorder from {address}"),
            address: Some(address),
            machine: MACHINE.to_string(),
        };
        tokio::spawn(conn::serve_from(rx, tx, peer, Via::Tailnet, host.clone()));
        let (rx, tx) = local::split(client);
        Conn::over(rx, tx, recorder, conn)
    }

    async fn send(&self, body: FromClient) {
        let frame = encode_client(&pb::ClientMessage { body: Some(body) }).expect("a client frame");
        self.send_frame(frame).await;
    }

    async fn send_frame(&self, frame: Vec<u8>) {
        self.recorder.push(self.conn, Dir::Client, without_token(&frame));
        within("the send of a frame", WAIT, self.out.send(Bytes::from(frame)))
            .await
            .expect("the writer of the connection takes the frame");
    }

    /// Waits until `find` takes the host frames of this connection so far.
    async fn wait<T>(&self, what: &str, find: impl Fn(&[Frame]) -> Option<T>) -> T {
        let conn = self.conn;
        let what = format!("{what} on connection {conn}");
        self.recorder.until(&what, |book| find(&host_frames(book, conn))).await
    }

    /// Waits until the host closed this connection.
    async fn ended(&self, what: &str) {
        let conn = self.conn;
        let what = format!("the end of connection {conn} after {what}");
        self.recorder.until(&what, |book| book.ended.contains(&conn).then_some(())).await;
    }

    /// The `hello` of a token device, as `bastion_net::client::Client` makes
    /// it, and the `welcome`.
    async fn hello(&self, device_id: &str, token: &str) -> pb::Welcome {
        self.send(FromClient::Hello(token_hello(device_id, token))).await;
        self.welcome().await
    }

    async fn welcome(&self) -> pb::Welcome {
        let welcome = self
            .wait("welcome", |frames| {
                frames.iter().find_map(|frame| match host_body(frame) {
                    Some(FromHost::Welcome(welcome)) => Some(Ok(welcome.clone())),
                    Some(FromHost::Reject(reject)) => Some(Err(reject.clone())),
                    _ => None,
                })
            })
            .await
            .unwrap_or_else(|reject| panic!("the host refused the connection: {reject:?}"));
        assert_eq!(welcome.protocol, 2, "a connection of protocol 2");
        welcome
    }

    /// Sends one command and gives its result. An error fails the recording.
    async fn command(&self, what: &str, body: Body) -> Outcome {
        let command_id = new_id();
        self.send(FromClient::Command(pb::Command {
            command_id: command_id.clone(),
            body: Some(body),
        }))
        .await;
        let outcome = self
            .wait(&format!("the result of {what}"), |frames| {
                frames.iter().find_map(|frame| match host_body(frame) {
                    Some(FromHost::CommandResult(result)) if result.command_id == command_id => Some(result.result.clone()),
                    _ => None,
                })
            })
            .await;
        match outcome {
            Some(Outcome::Error(error)) => panic!("{what} failed: {error:?}"),
            Some(outcome) => outcome,
            None => panic!("{what}: a result with no body"),
        }
    }

    async fn done(&self, what: &str, body: Body) {
        match self.command(what, body).await {
            Outcome::Done(_) => {}
            other => panic!("{what}: {other:?}"),
        }
    }

    async fn subscribe(&self, handle: u16, stream: StreamName, position: Option<pb::Position>) {
        self.send(FromClient::Subscribe(pb::Subscribe {
            handle: u32::from(handle),
            stream: stream.to_string(),
            position,
        }))
        .await;
    }

    async fn input(&self, epoch: u32, bytes: &[u8]) {
        let mut frame = Vec::new();
        let header = TerminalHeader {
            flags: FLAG_INPUT,
            stream: TERM,
            epoch,
            offset: 0,
        };
        encode_terminal(header, bytes, &mut frame).expect("an input frame");
        self.send_frame(frame).await;
    }

    /// Ends the connection; nothing that comes after is recorded.
    fn close(self) {
        self.recorder.cut(self.conn);
        // Dropping the queue ends the writer, which closes the carrier.
        drop(self.out);
    }
}

fn token_hello(device_id: &str, token: &str) -> pb::Hello {
    pb::Hello {
        protocol: PROTOCOL_VERSION,
        protocol_min: PROTOCOL_VERSION_MIN,
        build: BUILD.into(),
        device_id: device_id.into(),
        token: token.into(),
        session_id: new_id(),
        resume: Vec::new(),
        client_nonce: Vec::new(),
        echoes: false,
    }
}

/// A device that pairs: its ID, its name, its kind, its key and the nonce of
/// its request. Every input and HMAC of 3.3 comes from `bastion_net::keys`,
/// the one place that builds them.
struct Phone {
    device_id: String,
    name: &'static str,
    kind: pb::DeviceKind,
    key: HostKey,
    public: Vec<u8>,
    client_nonce: Vec<u8>,
}

impl Phone {
    /// A device with a new key and a new ID.
    fn new(name: &'static str, kind: pb::DeviceKind) -> Phone {
        let pkcs8 = EcdsaKeyPair::generate_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, &SystemRandom::new()).expect("a device key");
        Phone::with_key(new_id(), name, kind, pkcs8.as_ref())
    }

    fn with_key(device_id: String, name: &'static str, kind: pb::DeviceKind, pkcs8: &[u8]) -> Phone {
        let key = HostKey::from_pkcs8(pkcs8).expect("the device key reads");
        let public = key.public_key();
        Phone {
            device_id,
            name,
            kind,
            key,
            public,
            client_nonce: keys::nonce().to_vec(),
        }
    }

    fn request(&self, code: &str) -> pb::PairRequest {
        let kind = self.kind as i32;
        let input = keys::request_input(&self.device_id, kind, &self.public, &self.client_nonce, self.name).expect("the request input");
        pb::PairRequest {
            protocol: PROTOCOL_VERSION,
            protocol_min: 2,
            build: BUILD.into(),
            device_id: self.device_id.clone(),
            name: self.name.into(),
            kind,
            public_key: self.public.clone(),
            client_nonce: self.client_nonce.clone(),
            proof: keys::hmac(&keys::pair_key(code), &input).to_vec(),
        }
    }

    fn cancel(&self, code: &str, pending: &pb::PairPending) -> pb::PairCancel {
        let input =
            keys::cancel_input(&pending.host_id, &self.device_id, &self.client_nonce, &pending.host_nonce).expect("the cancel input");
        pb::PairCancel {
            proof: keys::hmac(&keys::pair_key(code), &input).to_vec(),
        }
    }
}

/// The Mac makes an offer: its result, and its `pair_offer_upserted`.
async fn begin_pairing(mac: &Conn, recorder: &Recorder) -> pb::PairingOffer {
    let offer = match mac.command("begin_pairing", Body::BeginPairing(pb::BeginPairing {})).await {
        Outcome::PairingOffer(offer) => offer,
        // The result holds the code: only its arm is named.
        _ => panic!("begin_pairing: not a pairing_offer"),
    };
    mac.wait("pair_offer_upserted of a new offer", |frames| {
        offer_upserted(frames, |info| info.offer_id == offer.offer_id && info.asker.is_none())
    })
    .await;
    recorder.settle().await;
    offer
}

/// A device asks on the offer of `code` on a new connection: `pair_request`,
/// `pair_pending`, and the asker on the `host` stream of the Mac.
async fn ask(address: SocketAddr, recorder: &Recorder, conn: u32, mac: &Conn, phone: &Phone, code: &str) -> (Conn, pb::PairPending) {
    let wire = Conn::ws(address, recorder, conn).await;
    wire.send(FromClient::PairRequest(phone.request(code))).await;
    let pending = wire.wait("pair_pending", pending_of).await;
    mac.wait("pair_offer_upserted with the asker", |frames| {
        offer_upserted(frames, |info| {
            info.asker
                .as_ref()
                .is_some_and(|asker| asker.device_id == phone.device_id && asker.connected)
        })
    })
    .await;
    recorder.settle().await;
    (wire, pending)
}

/// The end of an asker's request: its `pair_result` with `outcome`, the
/// close by the host, and the `pair_offer_ended` of the offer on the Mac.
async fn ends(wire: Conn, mac: &Conn, recorder: &Recorder, offer_id: &str, result: pb::PairOutcome, ended: pb::PairOutcome) {
    let got = wire.wait("pair_result", result_of).await;
    assert_eq!(got.outcome, result as i32, "the outcome of the pairing");
    wire.ended("pair_result").await;
    let outcome = mac.wait("pair_offer_ended", |frames| offer_ended(frames, offer_id)).await;
    assert_eq!(outcome, ended as i32, "the end of the offer");
    recorder.settle().await;
    wire.close();
}

/// A request that the host refuses: `reject` `PAIR_REFUSED`, then the close.
async fn refused(wire: Conn, recorder: &Recorder) {
    let reject = wire.wait("reject", reject_of).await;
    assert_eq!(reject.code, pb::RejectCode::PairRefused as i32, "{reject:?}");
    wire.ended("reject").await;
    recorder.settle().await;
    wire.close();
}

/// A keyed `hello` of `phone`, the `key_challenge`, and the `key_proof`
/// with `resume`.
async fn keyed(wire: &Conn, phone: &Phone, resume: Vec<pb::Subscribe>, recorder: &Recorder) {
    let client_nonce = keys::nonce().to_vec();
    wire.send(FromClient::Hello(pb::Hello {
        protocol: PROTOCOL_VERSION,
        protocol_min: 2,
        build: BUILD.into(),
        session_id: new_id(),
        client_nonce: client_nonce.clone(),
        ..Default::default()
    }))
    .await;
    let challenge = wire.wait("key_challenge", challenge_of).await;
    recorder.settle().await;
    let device_proof = keys::device_proof_input(
        &challenge.host_id,
        &challenge.host_key,
        &phone.device_id,
        &client_nonce,
        &challenge.host_nonce,
    )
    .expect("the device proof input");
    wire.send(FromClient::KeyProof(pb::KeyProof {
        device_id: phone.device_id.clone(),
        signature: phone.key.sign(&device_proof).expect("the device proof").to_vec(),
        resume,
    }))
    .await;
}

/// The waits for the shell of `terminal_id`: it printed its prompt and then
/// nothing for `SETTLE`. Read on the engine, not on a stream: the snapshot
/// of the first subscribe then holds the prompt.
async fn shell_ready(w: &P4World, terminal_id: &str) {
    let session = w.registry.session(terminal_id).expect("the session of the terminal");
    let deadline = tokio::time::Instant::now() + WAIT;
    loop {
        let snapshot = session.snapshot().await.expect("a snapshot of the terminal");
        if String::from_utf8_lossy(&snapshot.bytes).contains(PROMPT.trim_end()) {
            break;
        }
        assert!(tokio::time::Instant::now() < deadline, "no prompt of the shell within {WAIT:?}");
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    let end = session.end();
    loop {
        let before = *end.borrow();
        tokio::time::sleep(SETTLE).await;
        if *end.borrow() == before {
            return;
        }
        assert!(tokio::time::Instant::now() < deadline, "the shell did not go quiet within {WAIT:?}");
    }
}

fn wall_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .expect("a clock after 1970")
        .as_millis() as u64
}

/// What one run of the recorder made.
struct Recording {
    lines: Vec<Line>,
    /// The temp root of the run, in each of its spellings.
    roots: Vec<String>,
}

/// Runs the session of protocol 2 (the README.md of `v2/` lists its parts).
async fn record() -> Recording {
    let w = P4World::new().await;
    let fixed = tokio::task::block_in_place(vectors);
    // The host key of the vectors, in place before the engine makes one.
    let key_file = keys::key_file(&w.paths().state());
    tokio::task::block_in_place(|| {
        use std::os::unix::fs::PermissionsExt;
        std::fs::write(&key_file, &fixed.host_pkcs8).expect("the host key file");
        std::fs::set_permissions(&key_file, std::fs::Permissions::from_mode(0o600)).expect("the mode of the host key file");
        w.claude(record_claude::RECORD_CLAUDE);
    });
    let workspace = w.workspace("record").await;
    let workspace_id = workspace.workspace_id.clone();

    let devices = tokio::task::block_in_place(|| DeviceStore::open(&w.paths().devices_file())).expect("the device store");
    // The clock of the pairing book: the wall clock, which the recorder
    // moves past the life of an offer to record an expiry.
    let skew = Arc::new(AtomicU64::new(0));
    let read_skew = skew.clone();
    let clock: Clock = Arc::new(move || wall_ms() + read_skew.load(Ordering::SeqCst));
    devices.pair_book().set_clock(clock.clone());
    let (stopping, stopped) = watch::channel(false);
    let host = Host {
        name: HOST_NAME.into(),
        build: BUILD.into(),
        devices: devices.clone(),
        registry: w.registry.clone(),
        stopping: stopped,
    };
    let address = ws::listen_on_loopback_for_tests(Owner, host.clone())
        .await
        .expect("the loopback listener");
    // The local socket, in a short folder of its own: the path of a socket
    // has a small limit.
    let socket_dir = tempfile::Builder::new()
        .prefix("pw-e713-")
        .tempdir_in("/tmp")
        .expect("a folder for the socket");
    let socket = socket_dir.path().join("bastiond.sock");
    let listener = LocalListener::bind(&socket).expect("the local socket");
    let local_host = host.clone();
    let accept = tokio::spawn(async move {
        while let Ok((rx, tx)) = listener.accept().await {
            tokio::spawn(conn::serve(rx, tx, "the recorder".into(), Via::Local, local_host.clone()));
        }
    });
    let mac_id = new_id();
    let token = tokio::task::block_in_place(|| devices.issue(&mac_id, "Test Desktop")).expect("a token for the run");
    let recorder = Recorder::new();
    let mut next_conn = 1u32;
    let mut conn_number = || {
        let n = next_conn;
        next_conn += 1;
        n
    };

    // 1. The Mac: hello of protocol 2, the `host` stream.
    let mac = Conn::ws(address, &recorder, conn_number()).await;
    mac.hello(&mac_id, &token).await;
    mac.subscribe(HOST, StreamName::Host, None).await;
    mac.wait("the snapshot of host", |frames| reset_of(frames, HOST).map(|_| ())).await;
    recorder.settle().await;

    // 2. A terminal.
    let open = Body::OpenTerminal(pb::OpenTerminal {
        workspace_id: workspace_id.clone(),
        cols: 80,
        rows: 24,
        ..Default::default()
    });
    let terminal_id = match mac.command("open_terminal", open).await {
        Outcome::Terminal(info) => info.terminal_id,
        other => panic!("open_terminal: {other:?}"),
    };
    mac.wait("terminal_upserted", |frames| upserted(frames, &terminal_id, |_| true))
        .await;
    shell_ready(&w, &terminal_id).await;
    recorder.settle().await;
    mac.subscribe(TERM, StreamName::Terminal(terminal_id.clone()), None).await;
    let (epoch, reset) = mac.wait("the reset of the terminal", |frames| terminal_reset(frames, TERM)).await;
    mac.wait("the snapshot frames", |frames| {
        (terminal_bytes(frames, TERM, true).len() as u64 >= reset.snapshot_bytes).then_some(())
    })
    .await;
    recorder.settle().await;
    mac.input(epoch, FIRST_INPUT).await;
    mac.wait("the output with bastion-v2", |frames| answered(frames, TERM, FIRST_OUTPUT))
        .await;
    recorder.settle().await;
    let resize = Body::ResizeTerminal(pb::ResizeTerminal {
        terminal_id: terminal_id.clone(),
        cols: 100,
        rows: 30,
    });
    mac.command("resize_terminal", resize).await;
    mac.wait("terminal_upserted at 100 by 30", |frames| {
        upserted(frames, &terminal_id, |info| (info.cols, info.rows) == (100, 30))
    })
    .await;
    recorder.settle().await;

    // 3. A chat, one turn, one approval.
    let create = Body::CreateChat(pb::CreateChat {
        workspace_id: workspace_id.clone(),
        ..Default::default()
    });
    let chat_id = match mac.command("create_chat", create).await {
        Outcome::Chat(chat) => chat.chat_id,
        other => panic!("create_chat: {other:?}"),
    };
    recorder.settle().await;
    mac.subscribe(SESSION, StreamName::Session(chat_id.clone()), None).await;
    mac.wait("the reset of the chat", |frames| reset_of(frames, SESSION).map(|_| ()))
        .await;
    recorder.settle().await;
    let send = Body::SendPrompt(pb::SendPrompt {
        steer: false,
        chat_id: chat_id.clone(),
        prompt_id: new_id(),
        blocks: vec![pb::PromptBlock {
            block: Some(pb::prompt_block::Block::Text("Write bastion-v1 into bastion-v1.txt.".into())),
        }],
    });
    match mac.command("send_prompt", send).await {
        Outcome::Prompt(status) => assert_eq!(status.state, pb::PromptState::Accepted as i32, "send_prompt"),
        other => panic!("send_prompt: {other:?}"),
    }
    let request_id = mac
        .wait("approval_requested", |frames| {
            agent_events(frames, SESSION).find_map(|event| match event {
                EventBody::ApprovalRequested(request) => Some(request.request_id.clone()),
                _ => None,
            })
        })
        .await;
    recorder.settle().await;
    let answer = Body::AnswerApproval(pb::AnswerApproval {
        chat_id: chat_id.clone(),
        request_id,
        decision: pb::ApprovalOption::AllowOnce as i32,
        ..Default::default()
    });
    mac.command("answer_approval", answer).await;
    mac.wait("the chat idle on both streams after turn_completed", |frames| {
        let completed = agent_events(frames, SESSION).any(|event| matches!(event, EventBody::TurnCompleted(_)));
        let session = agent_events(frames, SESSION)
            .any(|event| matches!(event, EventBody::SessionState(s) if s.state == pb::SessionState::Idle as i32));
        let host = changes(frames).any(|change| {
            matches!(change, HostChange::ChatUpserted(chat) if chat.chat_id == chat_id && chat.state == pb::SessionState::Idle as i32)
        });
        (completed && session && host).then_some(())
    })
    .await;
    recorder.settle().await;

    // 4. "Add a phone", once for each end of an offer.
    // 4a. The Mac ends its offer: CANCELED.
    let offer = begin_pairing(&mac, &recorder).await;
    let end = Body::EndPairing(pb::EndPairing {
        offer_id: offer.offer_id.clone(),
    });
    mac.done("end_pairing", end).await;
    mac.wait("pair_offer_ended of the ended offer", |frames| offer_ended(frames, &offer.offer_id))
        .await;
    recorder.settle().await;

    // 4b. The phone cancels its own request: CANCELED.
    let offer = begin_pairing(&mac, &recorder).await;
    let phone = Phone::new("Test Phone A", pb::DeviceKind::Phone);
    let (wire, pending) = ask(address, &recorder, conn_number(), &mac, &phone, &offer.code).await;
    wire.send(FromClient::PairCancel(phone.cancel(&offer.code, &pending))).await;
    let canceled = pb::PairOutcome::Canceled;
    ends(wire, &mac, &recorder, &offer.offer_id, canceled, canceled).await;

    // 4c. The phone with the key of the vectors; the Mac allows: ALLOWED.
    let offer = begin_pairing(&mac, &recorder).await;
    let paired = Phone::with_key(fixed.device_id.clone(), "Test Phone B", pb::DeviceKind::Phone, &fixed.device_pkcs8);
    let (wire, _) = ask(address, &recorder, conn_number(), &mac, &paired, &offer.code).await;
    let allow = Body::AnswerPair(pb::AnswerPair {
        offer_id: offer.offer_id.clone(),
        device_id: paired.device_id.clone(),
        decision: pb::PairDecision::Allow as i32,
    });
    mac.done("answer_pair ALLOW", allow).await;
    let allowed = pb::PairOutcome::Allowed;
    ends(wire, &mac, &recorder, &offer.offer_id, allowed, allowed).await;

    // 4d. A Mac asks; the Mac of the owner denies: DENIED.
    let offer = begin_pairing(&mac, &recorder).await;
    let laptop = Phone::new("Test Laptop", pb::DeviceKind::Mac);
    let (wire, _) = ask(address, &recorder, conn_number(), &mac, &laptop, &offer.code).await;
    let deny = Body::AnswerPair(pb::AnswerPair {
        offer_id: offer.offer_id.clone(),
        device_id: laptop.device_id.clone(),
        decision: pb::PairDecision::Deny as i32,
    });
    mac.done("answer_pair DENY", deny).await;
    let denied = pb::PairOutcome::Denied;
    ends(wire, &mac, &recorder, &offer.offer_id, denied, denied).await;

    // 4e. A second device proves the code while the first waits:
    // CONTESTED. The second is refused, the first gets CANCELED.
    let offer = begin_pairing(&mac, &recorder).await;
    let first = Phone::new("Test Phone C", pb::DeviceKind::Phone);
    let (wire, _) = ask(address, &recorder, conn_number(), &mac, &first, &offer.code).await;
    let second = Phone::new("Test Phone D", pb::DeviceKind::Phone);
    let other = Conn::ws(address, &recorder, conn_number()).await;
    other.send(FromClient::PairRequest(second.request(&offer.code))).await;
    refused(other, &recorder).await;
    ends(
        wire,
        &mac,
        &recorder,
        &offer.offer_id,
        pb::PairOutcome::Canceled,
        pb::PairOutcome::Contested,
    )
    .await;

    // 4f. Nobody answers before the end of the offer: EXPIRED. The clock of
    // the book moves past `PAIR_OFFER_TTL`; the new clock wakes its task.
    let offer = begin_pairing(&mac, &recorder).await;
    let late = Phone::new("Test Phone E", pb::DeviceKind::Phone);
    let (wire, _) = ask(address, &recorder, conn_number(), &mac, &late, &offer.code).await;
    skew.store(limits::PAIR_OFFER_TTL.as_millis() as u64 + 1_000, Ordering::SeqCst);
    devices.pair_book().set_clock(clock.clone());
    let expired = pb::PairOutcome::Expired;
    ends(wire, &mac, &recorder, &offer.offer_id, expired, expired).await;
    let old_code = offer.code;

    // 4g. Requests with the code of the offer before, from three addresses
    // on the tailnet, each refused, until the offer ends: TRIES_USED.
    let offer = begin_pairing(&mac, &recorder).await;
    let guesser = Phone::new("Test Phone F", pb::DeviceKind::Phone);
    let peers: Vec<IpAddr> = TRY_PEERS.iter().map(|ip| ip.parse().expect("an address")).collect();
    let tries = limits::PAIR_TRIES_MAX as usize;
    let per_peer = limits::PAIR_TRIES_PER_PEER_MAX as usize;
    assert!(peers.len() * per_peer >= tries, "enough addresses for the tries");
    for index in 0..tries {
        let wire = Conn::from_peer(&host, peers[index / per_peer], &recorder, conn_number());
        wire.send(FromClient::PairRequest(guesser.request(&old_code))).await;
        refused(wire, &recorder).await;
    }
    let outcome = mac
        .wait("pair_offer_ended after the tries", |frames| offer_ended(frames, &offer.offer_id))
        .await;
    assert_eq!(outcome, pb::PairOutcome::TriesUsed as i32);
    recorder.settle().await;

    // 5. The paired phone on a keyed connection, while an offer lives: its
    // `key_proof` resumes the `host` stream, whose snapshot holds the offer.
    let offer = begin_pairing(&mac, &recorder).await;
    let phone_wire = Conn::ws(address, &recorder, conn_number()).await;
    let resume = vec![pb::Subscribe {
        handle: u32::from(HOST),
        stream: StreamName::Host.to_string(),
        position: None,
    }];
    keyed(&phone_wire, &paired, resume, &recorder).await;
    phone_wire.welcome().await;
    phone_wire
        .wait("the snapshot of host with the offer", |frames| {
            reset_of(frames, HOST).and_then(|reset| match &reset.state {
                Some(ResetState::Host(pb::HostReset {
                    snapshot: Some(snapshot), ..
                })) => snapshot.pair_offer.as_ref().map(|_| ()),
                _ => None,
            })
        })
        .await;
    recorder.settle().await;
    let presence = Body::SetPresence(pb::SetPresence {
        active: true,
        chat_id: chat_id.clone(),
    });
    phone_wire.done("set_presence", presence).await;
    recorder.settle().await;
    for environment in [pb::PushEnvironment::Sandbox, pb::PushEnvironment::Production] {
        let register = Body::RegisterPush(pb::RegisterPush {
            token: PUSH_TOKEN.into(),
            environment: environment as i32,
            topic: PUSH_TOPIC.into(),
        });
        phone_wire.done("register_push", register).await;
        recorder.settle().await;
    }
    phone_wire.done("remove_push", Body::RemovePush(pb::RemovePush {})).await;
    recorder.settle().await;
    // A new offer takes the place of the one that lives: REPLACED. Then the
    // Mac ends the new one.
    let newer = match mac.command("begin_pairing", Body::BeginPairing(pb::BeginPairing {})).await {
        Outcome::PairingOffer(newer) => newer,
        _ => panic!("begin_pairing: not a pairing_offer"),
    };
    let outcome = mac
        .wait("pair_offer_ended REPLACED", |frames| offer_ended(frames, &offer.offer_id))
        .await;
    assert_eq!(outcome, pb::PairOutcome::Replaced as i32);
    recorder.settle().await;
    let end = Body::EndPairing(pb::EndPairing {
        offer_id: newer.offer_id.clone(),
    });
    mac.done("end_pairing", end).await;
    mac.wait("pair_offer_ended of the newer offer", |frames| offer_ended(frames, &newer.offer_id))
        .await;
    recorder.settle().await;
    phone_wire.close();

    // 6. The denied Mac with its key: the host does not know it, and says so
    // in a signed reject.
    let stranger = Conn::ws(address, &recorder, conn_number()).await;
    keyed(&stranger, &laptop, Vec::new(), &recorder).await;
    let reject = stranger.wait("the signed reject", reject_of).await;
    assert_eq!(reject.code, pb::RejectCode::UnknownDevice as i32, "{reject:?}");
    assert!(!reject.signature.is_empty(), "a signed reject");
    stranger.ended("the signed reject").await;
    recorder.settle().await;
    stranger.close();

    // 7. A client of protocol 3 only: UPDATE_REQUIRED with the range.
    let future = Conn::ws(address, &recorder, conn_number()).await;
    future
        .send(FromClient::Hello(pb::Hello {
            protocol: 3,
            protocol_min: 3,
            ..token_hello(&mac_id, &token)
        }))
        .await;
    let reject = future.wait("reject UPDATE_REQUIRED", reject_of).await;
    assert_eq!(reject.code, pb::RejectCode::UpdateRequired as i32, "{reject:?}");
    assert_eq!((reject.protocol_min, reject.protocol_max), (1, 2), "the range of the host");
    future.ended("reject UPDATE_REQUIRED").await;
    recorder.settle().await;
    future.close();

    // 8. The tool on the local socket: `set_push_key` with no key turns push
    // off, and holds no key to record.
    let tool = Conn::local(&socket, &recorder, conn_number()).await;
    tool.hello(&mac_id, &token).await;
    recorder.settle().await;
    tool.done("set_push_key", Body::SetPushKey(pb::SetPushKey::default())).await;
    recorder.settle().await;
    tool.close();

    // 9. One ping of the Mac and its pong, then the cut.
    mac.send(FromClient::Ping(pb::Ping { nonce: rand::random() })).await;
    mac.wait("pong", |frames| {
        frames
            .iter()
            .any(|frame| matches!(host_body(frame), Some(FromHost::Pong(_))))
            .then_some(())
    })
    .await;
    recorder.settle().await;
    let mac_conn = mac.conn;
    mac.close();
    let (terminal_at, session_at) = positions_after(&recorder.lines(), mac_conn);

    // 10. The Mac again, as BastionKit connects: resume, input, close.
    let mac = Conn::ws(address, &recorder, conn_number()).await;
    mac.hello(&mac_id, &token).await;
    mac.subscribe(HOST, StreamName::Host, None).await;
    mac.wait("the snapshot of host", |frames| reset_of(frames, HOST).map(|_| ())).await;
    mac.subscribe(TERM, StreamName::Terminal(terminal_id.clone()), Some(terminal_at))
        .await;
    let epoch = mac
        .wait("the resume answer of the terminal", |frames| {
            resume_answer(frames, TERM, terminal_at.epoch)
        })
        .await;
    mac.subscribe(SESSION, StreamName::Session(chat_id.clone()), Some(session_at)).await;
    mac.wait("the resume answer of the chat", |frames| {
        resume_answer(frames, SESSION, session_at.epoch)
    })
    .await;
    recorder.settle().await;
    mac.input(epoch, SECOND_INPUT).await;
    mac.wait("the output with bastion-v2-again", |frames| answered(frames, TERM, SECOND_OUTPUT))
        .await;
    recorder.settle().await;
    let close = Body::CloseTerminal(pb::CloseTerminal {
        terminal_id: terminal_id.clone(),
    });
    mac.command("close_terminal", close).await;
    mac.wait("terminal_removed and the stream_error NOT_FOUND", |frames| {
        let removed = changes(frames).any(|change| matches!(change, HostChange::TerminalRemoved(r) if r.terminal_id == terminal_id));
        let ended = frames.iter().any(|frame| {
            matches!(host_body(frame), Some(FromHost::StreamError(error)) if error.handle == u32::from(TERM) && error.ended
                && error.error.as_ref().is_some_and(|e| e.code == pb::ErrorCode::NotFound as i32))
        });
        (removed && ended).then_some(())
    })
    .await;
    recorder.settle().await;
    mac.close();

    accept.abort();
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

// -------------------------------------------------------------- the schema

/// One field of a message of the schema.
#[derive(Debug, Clone, PartialEq)]
struct FieldDef {
    name: String,
    /// A scalar type, an enum or a message, without its package.
    ty: String,
    oneof: Option<String>,
}

/// What the tests need of a `.proto` file: the fields of each message by
/// number, with their type and their `oneof`, and the values of each enum.
/// The schema of Bastion has no nested type, no map and no import (its own
/// rules), so a reading by lines is enough; a line of any other form stops
/// the reading with its number.
#[derive(Debug, Default)]
struct Schema {
    messages: HashMap<String, HashMap<u32, FieldDef>>,
    /// Each enum: its values by number.
    enums: HashMap<String, BTreeMap<i32, String>>,
}

enum Block {
    Message(String),
    Enum(String),
    Oneof(String),
}

/// The tokens of a statement `... = <number> [options];`: what is before the
/// `=`, and the number. `None` for a line of another form.
fn assignment(line: &str) -> Option<(Vec<&str>, i32)> {
    let body = line.strip_suffix(';')?;
    let body = match body.find('[') {
        Some(at) if body.ends_with(']') => &body[..at],
        Some(_) => return None,
        None => body,
    };
    let (left, number) = body.split_once('=')?;
    Some((left.split_whitespace().collect(), number.trim().parse().ok()?))
}

/// A line of the schema that the reader does not read.
fn schema_error(number: usize, raw: &str, why: &str) -> ! {
    panic!("the schema, line {number}: {why}: {raw}")
}

impl Schema {
    fn parse(text: &str) -> Schema {
        let mut schema = Schema::default();
        let mut stack: Vec<Block> = Vec::new();
        for (index, raw) in text.lines().enumerate() {
            let number = index + 1;
            let line = raw.split("//").next().unwrap_or_default().trim();
            if line.is_empty() {
                continue;
            }
            let words: Vec<&str> = line.split_whitespace().collect();
            match (words.as_slice(), stack.last()) {
                (["syntax" | "package" | "option", ..], _) if line.ends_with(';') => continue,
                (["reserved", ..], Some(Block::Message(_) | Block::Enum(_))) if line.ends_with(';') => continue,
                (["}"], Some(_)) => {
                    stack.pop();
                    continue;
                }
                (["message", name, "{}"], None) => {
                    schema.messages.entry(name.to_string()).or_default();
                    continue;
                }
                (["message", name, "{"], None) => {
                    schema.messages.entry(name.to_string()).or_default();
                    stack.push(Block::Message(name.to_string()));
                    continue;
                }
                (["enum", name, "{"], None) => {
                    schema.enums.entry(name.to_string()).or_default();
                    stack.push(Block::Enum(name.to_string()));
                    continue;
                }
                (["oneof", name, "{"], Some(Block::Message(_))) => {
                    stack.push(Block::Oneof(name.to_string()));
                    continue;
                }
                _ => {}
            }
            if words.first().is_some_and(|word| word.starts_with("map<")) {
                schema_error(number, raw, "a map field");
            }
            let Some((left, value)) = assignment(line) else {
                schema_error(number, raw, "a line that this reader does not know")
            };
            match (stack.as_slice(), left.as_slice()) {
                ([.., Block::Enum(name)], [value_name]) => {
                    if let Some(values) = schema.enums.get_mut(name) {
                        values.entry(value).or_insert_with(|| value_name.to_string());
                    }
                }
                ([.., Block::Message(message)], [ty, name] | ["repeated" | "optional", ty, name]) => {
                    if let Err(why) = schema.add_field(message, None, ty, name, value) {
                        schema_error(number, raw, why);
                    }
                }
                ([.., Block::Message(message), Block::Oneof(oneof)], [ty, name]) => {
                    if let Err(why) = schema.add_field(message, Some(oneof), ty, name, value) {
                        schema_error(number, raw, why);
                    }
                }
                _ => schema_error(number, raw, "a line that this reader does not know"),
            }
        }
        if !stack.is_empty() {
            panic!("the schema ends inside a block");
        }
        schema
    }

    fn add_field(&mut self, message: &str, oneof: Option<&str>, ty: &str, name: &str, number: i32) -> Result<(), &'static str> {
        let number = u32::try_from(number).map_err(|_| "a negative field number")?;
        let field = FieldDef {
            name: name.to_string(),
            ty: ty.rsplit('.').next().unwrap_or(ty).to_string(),
            oneof: oneof.map(str::to_string),
        };
        self.messages.entry(message.to_string()).or_default().insert(number, field);
        Ok(())
    }

    /// Every field: `Message.field`.
    fn fields(&self) -> BTreeSet<String> {
        let mut fields = BTreeSet::new();
        for (message, all) in &self.messages {
            for field in all.values() {
                fields.insert(format!("{message}.{}", field.name));
            }
        }
        fields
    }

    /// Every arm of a `oneof`: `Message.field`.
    fn arms(&self) -> BTreeSet<String> {
        let mut arms = BTreeSet::new();
        for (message, all) in &self.messages {
            for field in all.values().filter(|f| f.oneof.is_some()) {
                arms.insert(format!("{message}.{}", field.name));
            }
        }
        arms
    }

    /// Every enum value but the ones of number 0, which proto3 never puts
    /// on the wire: `Enum.VALUE_NAME`.
    fn enum_values(&self) -> BTreeSet<String> {
        let mut values = BTreeSet::new();
        for (name, all) in &self.enums {
            for value in all.iter().filter(|(number, _)| **number != 0).map(|(_, value)| value) {
                values.insert(format!("{name}.{value}"));
            }
        }
        values
    }
}

fn read_varint(data: &[u8], at: &mut usize) -> u64 {
    let mut value = 0u64;
    let mut shift = 0;
    loop {
        let byte = *data.get(*at).unwrap_or_else(|| panic!("a varint is cut at byte {at}"));
        *at += 1;
        value |= u64::from(byte & 0x7f) << shift;
        if byte & 0x80 == 0 {
            return value;
        }
        shift += 7;
        assert!(shift < 64, "a varint is too long");
    }
}

/// Reads the frames of a session with a schema, strictly: a field number
/// that the schema does not have, an enum number that its enum does not
/// have, or bytes that run past their end stop it with the place. It gives
/// the kinds of each frame: each field that it holds (`Message.field`, an
/// arm of a `oneof` too), each enum value (`Enum.VALUE`), and the kind of a
/// terminal frame.
struct Reader<'a> {
    schema: &'a Schema,
    kinds: BTreeSet<String>,
}

impl<'a> Reader<'a> {
    fn new(schema: &'a Schema) -> Reader<'a> {
        Reader {
            schema,
            kinds: BTreeSet::new(),
        }
    }

    fn frame(&mut self, line: &Line) -> BTreeSet<String> {
        if line.frame.first() == Some(&KIND_MESSAGE) {
            let envelope = match line.dir {
                Dir::Client => "ClientMessage",
                Dir::Host => "HostMessage",
            };
            self.message(&line.frame[1..], envelope, line.n);
        } else {
            let kind = match decode(line) {
                Frame::Input(header, payload) => {
                    assert!(
                        header.flags & FLAG_INPUT != 0 && header.offset == 0 && !payload.is_empty(),
                        "frame {}: an input frame of the form of CONTRACTS.md 2.2",
                        line.n
                    );
                    TERMINAL_INPUT
                }
                Frame::Output(header, _) if header.flags & FLAG_SNAPSHOT != 0 => TERMINAL_SNAPSHOT,
                Frame::Output(..) => TERMINAL_OUTPUT,
                other => panic!("frame {}: a terminal frame that decodes as {other:?}", line.n),
            };
            self.kinds.insert(kind.to_string());
        }
        std::mem::take(&mut self.kinds)
    }

    fn message(&mut self, data: &[u8], name: &str, n: u64) {
        let schema = self.schema;
        let fields = schema
            .messages
            .get(name)
            .unwrap_or_else(|| panic!("frame {n}: the schema has no message {name}"));
        let mut at = 0;
        while at < data.len() {
            let tag = read_varint(data, &mut at);
            let number = (tag >> 3) as u32;
            let field = fields
                .get(&number)
                .unwrap_or_else(|| panic!("frame {n}: {name} has no field {number} in the schema"));
            self.kinds.insert(format!("{name}.{}", field.name));
            let values = schema.enums.get(&field.ty);
            match tag & 7 {
                0 => {
                    let value = read_varint(data, &mut at);
                    if let Some(values) = values {
                        self.enum_value(&field.ty, values, value, n);
                    }
                }
                1 | 5 => {
                    at += if tag & 7 == 1 { 8 } else { 4 };
                    assert!(at <= data.len(), "frame {n}: {name}.{} is cut", field.name);
                }
                2 => {
                    let len = read_varint(data, &mut at) as usize;
                    let body = data
                        .get(at..at + len)
                        .unwrap_or_else(|| panic!("frame {n}: {name}.{} runs past the end", field.name));
                    at += len;
                    if schema.messages.contains_key(&field.ty) {
                        self.message(body, &field.ty, n);
                    } else if let Some(values) = values {
                        // A packed list of enum values.
                        let mut inner = 0;
                        while inner < body.len() {
                            let value = read_varint(body, &mut inner);
                            self.enum_value(&field.ty, values, value, n);
                        }
                    }
                }
                other => panic!("frame {n}: {name}.{}: the wire type {other} is not of proto3", field.name),
            }
        }
    }

    fn enum_value(&mut self, ty: &str, values: &BTreeMap<i32, String>, value: u64, n: u64) {
        // An enum is an int32 on the wire: a negative one is ten bytes long.
        let number = value as i64 as i32;
        let name = values
            .get(&number)
            .unwrap_or_else(|| panic!("frame {n}: {ty} has no value {number}"));
        self.kinds.insert(format!("{ty}.{name}"));
    }
}

/// The kinds that a session holds, each with the numbers `n` of its frames.
fn kinds_of(lines: &[Line], schema: &Schema) -> BTreeMap<String, Vec<u64>> {
    let mut reader = Reader::new(schema);
    let mut kinds: BTreeMap<String, Vec<u64>> = BTreeMap::new();
    for line in lines {
        for kind in reader.frame(line) {
            kinds.entry(kind).or_default().push(line.n);
        }
    }
    kinds
}

/// What protocol 2 added: every field (an arm of a `oneof` is a field) and
/// every enum value (but those of number 0) that the schema of protocol 2
/// has and the frozen schema of protocol 1 has not.
fn added_kinds(v1: &Schema, v2: &Schema) -> BTreeSet<String> {
    let mut added: BTreeSet<String> = v2.fields().difference(&v1.fields()).cloned().collect();
    added.extend(v2.enum_values().difference(&v1.enum_values()).cloned());
    added
}

/// The kinds that the session of protocol 2 must hold: every kind of frame
/// of the session of protocol 1 (each arm of a `oneof` and each terminal
/// frame that it holds), and all that protocol 2 added.
fn required_kinds(v1_lines: &[Line], v1: &Schema, v2: &Schema) -> BTreeSet<String> {
    let arms = v1.arms();
    let mut required: BTreeSet<String> = kinds_of(v1_lines, v1)
        .into_keys()
        .filter(|kind| arms.contains(kind) || kind.starts_with("terminal."))
        .collect();
    required.extend(added_kinds(v1, v2));
    required
}

/// Fails, with the name of each kind, when the session lacks a required
/// kind that `not_recorded` does not list, or when `not_recorded` lists a
/// kind that is recorded or not required. Gives the kinds of the session.
fn check_kinds(lines: &[Line], schema: &Schema, required: &BTreeSet<String>, not_recorded: &[(&str, &str)]) -> BTreeMap<String, Vec<u64>> {
    let have = kinds_of(lines, schema);
    let excused: BTreeSet<&str> = not_recorded.iter().map(|(kind, _)| *kind).collect();
    let missing: Vec<&String> = required
        .iter()
        .filter(|kind| !have.contains_key(*kind) && !excused.contains(kind.as_str()))
        .collect();
    assert!(missing.is_empty(), "the session lacks these kinds: {missing:?}");
    for kind in excused {
        assert!(!have.contains_key(kind), "{kind} is recorded, but listed as not recorded");
        assert!(required.contains(kind), "{kind} is listed as not recorded, but no rule asks for it");
    }
    have
}

/// The kinds that the README.md of the frozen folder lists as not recorded:
/// each line `- \`<kind>\`: <reason>` of its section "Kinds not recorded".
/// A reason runs on over the lines that follow, up to the next item.
fn readme_not_recorded(readme: &str) -> Vec<(String, String)> {
    let section = readme
        .split("\n## ")
        .find(|part| part.starts_with("Kinds not recorded"))
        .expect("the README has a section \"Kinds not recorded\"");
    let mut items: Vec<(String, String)> = Vec::new();
    for line in section.lines().skip(1) {
        if let Some(rest) = line.strip_prefix("- `") {
            let (kind, reason) = rest.split_once("`: ").expect("a line `- `kind`: reason`");
            items.push((kind.to_string(), reason.trim().to_string()));
        } else if let Some(last) = items.last_mut()
            && line.starts_with("  ")
        {
            last.1.push(' ');
            last.1.push_str(line.trim());
        }
    }
    items
}

// ------------------------------------------------------ the proofs checked

/// Checks every proof and signature of a session with the keys and codes
/// that the session itself shows (CONTRACTS-7.md 3.3):
///
/// - the request proof of each `pair_request`, with the code of an offer
///   (`pairing_offer`) before it: the offer that lives when a `pair_pending`
///   answers it, an older one for a refused request;
/// - the pending proof of each `pair_pending` and the cancel proof of each
///   `pair_cancel`, with the code of the request of their connection;
/// - the signature of each `pair_result`, with the `host_key` of the
///   `pair_pending` of its connection;
/// - the host proof of each `key_challenge`, with its `host_key`;
/// - the device proof of each `key_proof`, with the `public_key` that a
///   `pair_request` of that device shows;
/// - the signature of each signed `reject`, with the `host_key` of the
///   `key_challenge` of its connection.
///
/// Gives the count of each kind of check.
/// The session of `v2/` was recorded before the rename to Bastion (28 Nov
/// 2026, CONTRACTS-7.md 3.3): its proofs sign the domain strings of the old
/// name, which has the length of "bastion". The input of today, with the
/// first word of its domain string put back, is the input that was signed.
const RECORDED_WORD: &str = concat!("pit", "wall");

fn recorded(input: Vec<u8>) -> Vec<u8> {
    assert!(input.starts_with(b"bastion-v2-"), "an input starts with its domain string");
    [RECORDED_WORD.as_bytes(), &input[RECORDED_WORD.len()..]].concat()
}

/// `keys::pair_key` with the domain string of the recording.
fn recorded_pair_key(code: &str) -> [u8; 32] {
    use sha2::Digest as _;
    sha2::Sha256::new()
        .chain_update(format!("{RECORDED_WORD}-v2-pair-key{code}"))
        .finalize()
        .into()
}

fn check_proofs(lines: &[Line]) -> BTreeMap<&'static str, usize> {
    let frames: Vec<(&Line, Frame)> = lines.iter().map(|line| (line, decode(line))).collect();
    let mut device_keys: HashMap<String, Vec<u8>> = HashMap::new();
    for (_, frame) in &frames {
        if let Some(FromClient::PairRequest(request)) = client_body(frame) {
            device_keys.insert(request.device_id.clone(), request.public_key.clone());
        }
    }
    let mut counts: BTreeMap<&'static str, usize> = BTreeMap::new();
    let mut codes: Vec<String> = Vec::new();
    let mut requests: HashMap<u32, (pb::PairRequest, String)> = HashMap::new();
    let mut pendings: HashMap<u32, pb::PairPending> = HashMap::new();
    let mut nonces: HashMap<u32, Vec<u8>> = HashMap::new();
    let mut challenges: HashMap<u32, pb::KeyChallenge> = HashMap::new();
    for (line, frame) in &frames {
        let (n, conn) = (line.n, line.conn);
        if let Some(FromHost::CommandResult(pb::CommandResult {
            result: Some(Outcome::PairingOffer(offer)),
            ..
        })) = host_body(frame)
        {
            assert_eq!(
                keys::read_code(&offer.code).as_deref(),
                Some(offer.code.as_str()),
                "frame {n}: a code"
            );
            codes.push(offer.code.clone());
        }
        match client_body(frame) {
            Some(FromClient::PairRequest(request)) => {
                let input = keys::request_input(
                    &request.device_id,
                    request.kind,
                    &request.public_key,
                    &request.client_nonce,
                    &request.name,
                )
                .unwrap_or_else(|e| panic!("frame {n}: the request input: {e}"));
                let input = recorded(input);
                let code = codes
                    .iter()
                    .rev()
                    .find(|code| keys::hmac_verify(&recorded_pair_key(code), &input, &request.proof))
                    .unwrap_or_else(|| panic!("frame {n}: the proof of pair_request holds with no code before it"));
                requests.insert(conn, (request.clone(), code.clone()));
                *counts.entry("request proof").or_default() += 1;
            }
            Some(FromClient::PairCancel(cancel)) => {
                let (request, code) = requests.get(&conn).unwrap_or_else(|| panic!("frame {n}: a cancel with no request"));
                let pending = pendings
                    .get(&conn)
                    .unwrap_or_else(|| panic!("frame {n}: a cancel with no pair_pending"));
                let input = keys::cancel_input(&pending.host_id, &request.device_id, &request.client_nonce, &pending.host_nonce)
                    .unwrap_or_else(|e| panic!("frame {n}: the cancel input: {e}"));
                let input = recorded(input);
                assert!(
                    keys::hmac_verify(&recorded_pair_key(code), &input, &cancel.proof),
                    "frame {n}: the cancel proof holds"
                );
                *counts.entry("cancel proof").or_default() += 1;
            }
            Some(FromClient::Hello(hello)) if !hello.client_nonce.is_empty() => {
                nonces.insert(conn, hello.client_nonce.clone());
            }
            Some(FromClient::KeyProof(proof)) => {
                let challenge = challenges
                    .get(&conn)
                    .unwrap_or_else(|| panic!("frame {n}: a key_proof with no key_challenge"));
                let key = device_keys
                    .get(&proof.device_id)
                    .unwrap_or_else(|| panic!("frame {n}: no pair_request shows the key of the device"));
                let input = keys::device_proof_input(
                    &challenge.host_id,
                    &challenge.host_key,
                    &proof.device_id,
                    &nonces[&conn],
                    &challenge.host_nonce,
                )
                .unwrap_or_else(|e| panic!("frame {n}: the device proof input: {e}"));
                let input = recorded(input);
                assert!(keys::verify(key, &input, &proof.signature), "frame {n}: the device proof verifies");
                *counts.entry("device proof").or_default() += 1;
            }
            _ => {}
        }
        match host_body(frame) {
            Some(FromHost::PairPending(pending)) => {
                let (request, code) = requests
                    .get(&conn)
                    .unwrap_or_else(|| panic!("frame {n}: a pair_pending with no request"));
                assert_eq!(Some(code), codes.last(), "frame {n}: pair_pending answers the offer that lives");
                let input = keys::pending_input(&PendingFields {
                    host_id: &pending.host_id,
                    host_key: &pending.host_key,
                    device_id: &request.device_id,
                    device_key: &request.public_key,
                    client_nonce: &request.client_nonce,
                    host_nonce: &pending.host_nonce,
                    expires_ms: pending.expires_ms,
                    addresses: &pending.addresses,
                    host_name: &pending.host_name,
                })
                .unwrap_or_else(|e| panic!("frame {n}: the pending input: {e}"));
                let input = recorded(input);
                assert!(
                    keys::hmac_verify(&recorded_pair_key(code), &input, &pending.proof),
                    "frame {n}: the pending proof holds"
                );
                pendings.insert(conn, pending.clone());
                *counts.entry("pending proof").or_default() += 1;
            }
            Some(FromHost::PairResult(result)) => {
                let (request, _) = requests
                    .get(&conn)
                    .unwrap_or_else(|| panic!("frame {n}: a pair_result with no request"));
                let pending = pendings
                    .get(&conn)
                    .unwrap_or_else(|| panic!("frame {n}: a pair_result with no pair_pending"));
                let input = keys::result_input(
                    &pending.host_id,
                    &request.device_id,
                    &request.public_key,
                    &request.client_nonce,
                    &pending.host_nonce,
                    result.outcome,
                )
                .unwrap_or_else(|e| panic!("frame {n}: the result input: {e}"));
                let input = recorded(input);
                assert!(
                    keys::verify(&pending.host_key, &input, &result.signature),
                    "frame {n}: the pair_result is signed"
                );
                *counts.entry("result signature").or_default() += 1;
            }
            Some(FromHost::KeyChallenge(challenge)) => {
                let nonce = nonces
                    .get(&conn)
                    .unwrap_or_else(|| panic!("frame {n}: a key_challenge with no keyed hello"));
                let input = keys::host_proof_input(&challenge.host_id, nonce, &challenge.host_nonce, &challenge.addresses)
                    .unwrap_or_else(|e| panic!("frame {n}: the host proof input: {e}"));
                let input = recorded(input);
                assert!(
                    keys::verify(&challenge.host_key, &input, &challenge.signature),
                    "frame {n}: the host proof verifies"
                );
                challenges.insert(conn, challenge.clone());
                *counts.entry("host proof").or_default() += 1;
            }
            Some(FromHost::Reject(reject)) if !reject.signature.is_empty() => {
                let challenge = challenges
                    .get(&conn)
                    .unwrap_or_else(|| panic!("frame {n}: a signed reject with no key_challenge"));
                let input = keys::reject_input(&challenge.host_id, &nonces[&conn], &challenge.host_nonce, reject.code)
                    .unwrap_or_else(|e| panic!("frame {n}: the reject input: {e}"));
                let input = recorded(input);
                assert!(
                    keys::verify(&challenge.host_key, &input, &reject.signature),
                    "frame {n}: the reject is signed"
                );
                *counts.entry("reject signature").or_default() += 1;
            }
            _ => {}
        }
    }
    counts
}

/// Every `host_key` of the session is the host key of the vectors, and a
/// `pair_request` shows the device key of the vectors.
fn check_fixed_keys(lines: &[Line]) {
    let fixed = vectors();
    let mut device_seen = false;
    for line in lines {
        let frame = decode(line);
        match host_body(&frame) {
            Some(FromHost::KeyChallenge(c)) => assert_eq!(c.host_key, fixed.host_public, "frame {}: the host key", line.n),
            Some(FromHost::PairPending(p)) => assert_eq!(p.host_key, fixed.host_public, "frame {}: the host key", line.n),
            _ => {}
        }
        if let Some(FromClient::PairRequest(request)) = client_body(&frame) {
            device_seen |= request.public_key == fixed.device_public && request.device_id == fixed.device_id;
        }
    }
    assert!(device_seen, "a pair_request shows the device of the vectors");
}

// --------------------------------------------------- what a client holds

/// The names of the IDs of a session: `<id:N>`, N in the order of the first
/// use of the ID (the rule of the README.md of `v1/`).
struct Ids(HashMap<String, usize>);

impl Ids {
    fn of(lines: &[Line]) -> Ids {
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

/// `expected-client.json`, from the frames of the session alone, by the
/// rules of the README.md of `v1/` (the README.md of `v2/` says the same).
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
            Frame::Client(pb::ClientMessage {
                body: Some(FromClient::KeyProof(proof)),
            }) => {
                for subscribe in proof.resume {
                    streams.insert((line.conn, subscribe.handle), subscribe.stream);
                }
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

/// `session.jsonl`, as the file holds it.
fn session_text(lines: &[Line]) -> String {
    lines.iter().map(|line| line.to_json() + "\n").collect()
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

/// `manifest.json`, as the file holds it: the form of `v1/`.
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
    let session = session_text(&recording.lines);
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

fn frozen_schema() -> Schema {
    Schema::parse(&String::from_utf8_lossy(&read(&frozen("bastion.proto"))))
}

fn v1_session() -> Vec<Line> {
    parse_session(&String::from_utf8_lossy(&read(&Path::new(FROZEN_V1).join("session.jsonl"))))
}

fn v1_schema() -> Schema {
    Schema::parse(&String::from_utf8_lossy(&read(&Path::new(FROZEN_V1).join("bastion.proto"))))
}

// ----------------------------------------------------------- the checks

/// The first date `YYYY-MM-DD` of the years 1900 to 2099 in `text`.
fn date_in(text: &str) -> Option<&str> {
    let bytes = text.as_bytes();
    (0..bytes.len().saturating_sub(9)).find_map(|at| {
        let window = &bytes[at..at + 10];
        let digits = |range: std::ops::Range<usize>| window[range].iter().all(u8::is_ascii_digit);
        let date = (window.starts_with(b"19") || window.starts_with(b"20"))
            && digits(0..4)
            && window[4] == b'-'
            && digits(5..7)
            && window[7] == b'-'
            && digits(8..10);
        date.then(|| &text[at..at + 10])
    })
}

/// Fails when `text`, of `name`, holds a pattern of `LEAK_PATTERNS` or a
/// date.
fn check_no_leak(name: &str, text: &str) {
    for pattern in LEAK_PATTERNS {
        assert!(!text.contains(pattern), "{name} holds {pattern}");
    }
    if let Some(date) = date_in(text) {
        panic!("{name} holds the date {date}");
    }
}

/// Fails when a `hello` of a token device holds a token that is not zeros
/// (a keyed `hello` holds none), or when the text of a frame holds a leak.
fn check_session_has_no_leak(lines: &[Line]) {
    let mut hellos = 0;
    for line in lines {
        if let Frame::Client(pb::ClientMessage {
            body: Some(FromClient::Hello(hello)),
        }) = decode(line)
        {
            hellos += 1;
            if hello.client_nonce.is_empty() {
                assert_eq!(hello.token, zero_token(), "frame {}: the token of hello", line.n);
            } else {
                assert!(hello.token.is_empty(), "frame {}: a keyed hello holds no token", line.n);
            }
        }
        check_no_leak(&format!("frame {}", line.n), &String::from_utf8_lossy(&line.frame));
    }
    assert!(hellos >= 2, "one hello for each connection");
}

/// The checks of a session of protocol 2 beside its kinds: each `hello` of
/// a token device says the range 1 to 2 (one says 3 to 3, for the reject
/// with the range), a keyed one 2 to 2, a `pair_request` 2 to 2, and every
/// `welcome` and `pair_pending` says 2.
fn check_versions(lines: &[Line]) {
    let mut future = 0;
    for line in lines {
        match decode(line) {
            Frame::Client(pb::ClientMessage {
                body: Some(FromClient::Hello(hello)),
            }) => {
                let range = (hello.protocol, hello.protocol_min);
                if range == (3, 3) {
                    future += 1;
                } else {
                    let min = if hello.client_nonce.is_empty() { 1 } else { 2 };
                    assert_eq!(range, (2, min), "frame {}: the range of hello", line.n);
                }
            }
            Frame::Client(pb::ClientMessage {
                body: Some(FromClient::PairRequest(request)),
            }) => assert_eq!((request.protocol, request.protocol_min), (2, 2), "frame {}", line.n),
            Frame::Host(pb::HostMessage {
                body: Some(FromHost::Welcome(welcome)),
            }) => assert_eq!(welcome.protocol, 2, "frame {}: welcome", line.n),
            Frame::Host(pb::HostMessage {
                body: Some(FromHost::PairPending(pending)),
            }) => assert_eq!(pending.protocol, 2, "frame {}: pair_pending", line.n),
            _ => {}
        }
    }
    assert_eq!(future, 1, "one hello of protocol 3 only");
}

/// The kinds of check of `check_proofs`, each at least once in a session.
const PROOF_CHECKS: [&str; 7] = [
    "request proof",
    "pending proof",
    "cancel proof",
    "result signature",
    "host proof",
    "device proof",
    "reject signature",
];

/// What `e713_frozen` checks of a session, also on a new recording.
fn check_session(lines: &[Line], schema: &Schema) {
    kinds_of(lines, schema);
    check_versions(lines);
    check_session_has_no_leak(lines);
    check_fixed_keys(lines);
    let counts = check_proofs(lines);
    for check in PROOF_CHECKS {
        assert!(
            counts.get(check).is_some_and(|count| *count > 0),
            "no {check} in the session: {counts:?}"
        );
    }
}

/// The run that records, in an environment of the recorder's own names
/// (`CHILD_ENV`): this test binary, this test only.
async fn record_in_child(folder: &Path) {
    let program = std::env::current_exe().expect("the path of this test binary");
    let mut command = tokio::process::Command::new(program);
    command
        .args(["--exact", "e713_record", "--nocapture"])
        .env_clear()
        .envs(CHILD_ENV.iter().copied())
        .env(RECORD_VAR, folder)
        .env(CHILD_VAR, "1")
        .kill_on_drop(true);
    let status = within("the run that records", Duration::from_secs(600), command.status())
        .await
        .expect("the run that records starts");
    assert!(status.success(), "the run that records failed: {status}");
}

/// The names of the machine that recorded, which no frame may hold: the
/// home folder, the user and the host name. Checked only when a recording
/// is made, on the machine that made it.
async fn machine_names() -> Vec<String> {
    let mut names: Vec<String> = ["HOME", "USER"]
        .iter()
        .filter_map(|name| std::env::var_os(name).map(|value| value.to_string_lossy().into_owned()))
        .collect();
    let run = tokio::process::Command::new("hostname").kill_on_drop(true).output();
    let output = within("hostname", WAIT, run).await.expect("hostname runs");
    let host = String::from_utf8_lossy(&output.stdout).trim().to_string();
    if let Some((short, _)) = host.split_once('.') {
        names.push(short.to_string());
    }
    names.push(host);
    names.retain(|name| name.len() >= 3);
    names
}

// ------------------------------------------------------------- the tests

/// The tool that makes the frozen files: with `BASTION_RECORD_V2=<folder>`
/// it records the session once into that folder (a new folder: a recording
/// is never written over), and checks it as `e713_frozen` checks the frozen
/// one. With no variable it records nothing: the gate never records.
#[tokio::test(flavor = "multi_thread")]
async fn e713_record() {
    let Some(folder) = std::env::var_os(RECORD_VAR).map(PathBuf::from) else {
        println!("e713_record: set {RECORD_VAR}=<new folder> to record the session of protocol 2");
        return;
    };
    if std::env::var_os(CHILD_VAR).is_none() {
        record_in_child(&folder).await;
        // Here, in the environment of the machine: none of its names is in
        // a frame.
        let lines = parse_session(&String::from_utf8_lossy(&read_async(&folder.join("session.jsonl")).await));
        let names = machine_names().await;
        for line in &lines {
            let text = String::from_utf8_lossy(&line.frame);
            for name in &names {
                assert!(!text.contains(name.as_str()), "frame {} holds {name}", line.n);
            }
        }
        return;
    }
    let recording = record().await;
    write_files(&folder, &recording).await;
    let lines = parse_session(&String::from_utf8_lossy(&read_async(&folder.join("session.jsonl")).await));
    assert_eq!(lines, recording.lines);
    let schema = Schema::parse(&String::from_utf8_lossy(&read_async(&folder.join("bastion.proto")).await));
    // The checks read small files: they run where the runtime allows it.
    tokio::task::block_in_place(|| {
        check_session(&lines, &schema);
        let required = required_kinds(&v1_session(), &v1_schema(), &schema);
        check_kinds(&lines, &schema, &required, NOT_RECORDED);
    });
    for name in ["expected-client.json", "manifest.json"] {
        check_no_leak(name, &String::from_utf8_lossy(&read_async(&folder.join(name)).await));
    }
}

/// The frozen files: their hashes, the manifest, the expected state rebuilt
/// from the session, every frame read with the frozen schema, the versions,
/// the fixed keys, every proof and signature, and no leak in any file.
#[test]
fn e713_frozen() {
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
    let commit = value["commit"].as_str().unwrap_or_default().to_string();
    assert!(is_commit(&commit), "the commit: {value}");
    let hashes = Hashes {
        proto: &proto,
        session: &session,
        expected: &expected,
        record_claude: &record_claude,
    };
    let lines = frozen_session();
    assert_eq!(
        String::from_utf8_lossy(&manifest),
        manifest_text(2, &commit, &hashes, lines.len()),
        "manifest.json agrees with the frozen files"
    );
    // The frozen session holds no temp root, so no root is replaced.
    assert_eq!(
        expected_text(&lines, &[]),
        String::from_utf8_lossy(&expected),
        "expected-client.json is a function of session.jsonl alone"
    );
    check_session(&lines, &frozen_schema());
    for name in ["expected-client.json", "manifest.json", "README.md"] {
        check_no_leak(name, &String::from_utf8_lossy(&read(&frozen(name))));
    }
}

/// The frozen session holds every kind of frame that protocol 2 has: each
/// arm and terminal frame of the session of protocol 1, and every field and
/// enum value that the schema of protocol 2 added to the frozen schema of
/// protocol 1, less the kinds that the README lists as not recorded (with
/// `NOT_RECORDED`, the same list).
#[test]
fn e713_session_is_complete() {
    let lines = frozen_session();
    let schema = frozen_schema();
    let v1 = v1_schema();
    let required = required_kinds(&v1_session(), &v1, &schema);
    let readme = String::from_utf8_lossy(&read(&frozen("README.md"))).into_owned();
    let known: Vec<(String, String)> = NOT_RECORDED
        .iter()
        .map(|(kind, reason)| (kind.to_string(), reason.to_string()))
        .collect();
    assert_eq!(readme_not_recorded(&readme), known, "the README lists the kinds of NOT_RECORDED");
    let have = check_kinds(&lines, &schema, &required, NOT_RECORDED);
    for kind in added_kinds(&v1, &schema) {
        println!(
            "new in protocol 2: {kind}: frames {:?}",
            have.get(&kind).cloned().unwrap_or_default()
        );
    }
    let mut counts: BTreeMap<(u32, &str), usize> = BTreeMap::new();
    for line in &lines {
        *counts.entry((line.conn, line.dir.name())).or_default() += 1;
    }
    for ((conn, dir), count) in counts {
        println!("connection {conn}, {dir}: {count} frames");
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const SMALL: &str = r#"
syntax = "proto3";
package t.v1;
option swift_prefix = "T";

// A comment with message Fake { in it.
message Envelope {
  oneof body {
    Inner inner = 1; // a trailing comment
    Empty empty = 2;
  }
}

message Inner {
  reserved 9;
  repeated string names = 1 [deprecated = true];
  optional uint64 at_ms = 2;
  Colour colour = 3;
}

message Empty {}

enum Colour {
  COLOUR_UNSPECIFIED = 0;
  COLOUR_RED = 1;
}
"#;

    fn line(n: u64, conn: u32, dir: Dir, frame: Vec<u8>) -> Line {
        Line {
            n,
            conn,
            dir,
            at_ms: 0,
            frame,
        }
    }

    fn message_line(body: &[u8]) -> Line {
        let mut frame = vec![KIND_MESSAGE];
        frame.extend_from_slice(body);
        line(1, 1, Dir::Client, frame)
    }

    #[test]
    fn e713_schema_reads_fields_oneofs_enums_and_empty_messages() {
        let schema = Schema::parse(SMALL);
        let envelope = &schema.messages["Envelope"];
        assert_eq!(
            envelope[&1],
            FieldDef {
                name: "inner".into(),
                ty: "Inner".into(),
                oneof: Some("body".into())
            }
        );
        let inner = &schema.messages["Inner"];
        assert_eq!(inner.len(), 3, "reserved is no field: {inner:?}");
        assert_eq!((inner[&1].name.as_str(), inner[&1].ty.as_str()), ("names", "string"));
        assert_eq!(inner[&3].oneof, None);
        assert!(schema.messages["Empty"].is_empty());
        assert!(!schema.messages.contains_key("Fake"), "a comment is no message");
        assert_eq!(
            schema.enums["Colour"],
            BTreeMap::from([(0, "COLOUR_UNSPECIFIED".to_string()), (1, "COLOUR_RED".to_string())])
        );
        assert_eq!(schema.enum_values(), BTreeSet::from(["Colour.COLOUR_RED".to_string()]));
        assert_eq!(
            schema.arms(),
            BTreeSet::from(["Envelope.empty".to_string(), "Envelope.inner".to_string()])
        );
        assert_eq!(schema.fields().len(), 5);
    }

    #[test]
    fn e713_schema_refuses_what_it_does_not_read() {
        for (bad, why) in [
            ("message A {\n  map<string, int32> m = 1;\n}\n", "a map field"),
            ("message A {\n  message B {\n  }\n}\n", "does not know"),
            ("message A {\n  int32 a = 1 [\n    deprecated = true];\n}\n", "does not know"),
            ("message A {\n  int32 a = 1\n}\n", "does not know"),
            ("import \"other.proto\";\n", "does not know"),
            ("message A {\n", "ends inside a block"),
        ] {
            let result = std::panic::catch_unwind(|| Schema::parse(bad));
            let message = match result {
                Ok(_) => panic!("read: {bad}"),
                Err(payload) => payload
                    .downcast_ref::<String>()
                    .cloned()
                    .or_else(|| payload.downcast_ref::<&str>().map(|s| s.to_string()))
                    .unwrap_or_default(),
            };
            assert!(message.contains(why), "{bad}: {message}");
        }
    }

    #[test]
    fn e713_frozen_schemas_are_read_whole() {
        let v2 = frozen_schema();
        let v1 = v1_schema();
        assert!(
            v2.messages.len() > 200 && v2.enums.len() > 20,
            "{} {}",
            v2.messages.len(),
            v2.enums.len()
        );
        let added = added_kinds(&v1, &v2);
        for kind in [
            "ClientMessage.pair_request",
            "ClientMessage.key_proof",
            "ClientMessage.pair_cancel",
            "HostMessage.key_challenge",
            "Hello.protocol_min",
            "Hello.client_nonce",
            "Reject.signature",
            "Reject.protocol_min",
            "Reject.protocol_max",
            "HostSnapshot.pair_offer",
            "PairAsker.machine",
            "RejectCode.REJECT_CODE_PAIR_REFUSED",
            "PairOutcome.PAIR_OUTCOME_EXPIRED",
            "PairDecision.PAIR_DECISION_DENY",
            "PushEnvironment.PUSH_ENVIRONMENT_PRODUCTION",
            "DeviceKind.DEVICE_KIND_MAC",
            "Command.set_push_key",
            "SetPushKey.key_pem",
        ] {
            assert!(added.contains(kind), "{kind} is new in protocol 2");
        }
        assert!(
            !added.contains("PairOutcome.PAIR_OUTCOME_UNSPECIFIED"),
            "a value 0 is never on the wire"
        );
        assert!(!added.contains("Hello.protocol"), "a field of protocol 1 is not new");
    }

    #[test]
    fn e713_the_reader_names_fields_and_enum_values() {
        // The reader takes a client frame as a `ClientMessage`: the small
        // schema names its envelope so.
        let schema = Schema::parse(&SMALL.replace("message Envelope", "message ClientMessage"));
        // ClientMessage.inner { names: "a", colour: RED }
        let inner = [0x0a, 0x01, b'a', 0x18, 0x01];
        let mut body = vec![0x0a, inner.len() as u8];
        body.extend_from_slice(&inner);
        let kinds = Reader::new(&schema).frame(&message_line(&body));
        assert_eq!(
            kinds,
            BTreeSet::from([
                "ClientMessage.inner".to_string(),
                "Inner.names".to_string(),
                "Inner.colour".to_string(),
                "Colour.COLOUR_RED".to_string(),
            ])
        );
    }

    #[test]
    #[should_panic(expected = "has no field 7 in the schema")]
    fn e713_the_reader_stops_on_an_unknown_field() {
        let schema = frozen_schema();
        // ClientMessage field 7, a varint.
        Reader::new(&schema).frame(&message_line(&[0x38, 0x01]));
    }

    #[test]
    #[should_panic(expected = "has no value 99")]
    fn e713_the_reader_stops_on_an_unknown_enum_value() {
        let schema = frozen_schema();
        // ClientMessage.pair_request (10) { kind (6): 99 }
        Reader::new(&schema).frame(&message_line(&[0x52, 0x02, 0x30, 99]));
    }

    #[test]
    #[should_panic(expected = "runs past the end")]
    fn e713_the_reader_stops_on_a_cut_field() {
        let schema = frozen_schema();
        Reader::new(&schema).frame(&message_line(&[0x52, 0x09, 0x30]));
    }

    #[test]
    #[should_panic(expected = "ClientMessage.pair_cancel")]
    fn e713_a_missing_kind_is_named() {
        let schema = frozen_schema();
        let required = required_kinds(&v1_session(), &v1_schema(), &schema);
        let lines: Vec<Line> = frozen_session()
            .into_iter()
            .filter(|line| !matches!(client_body(&decode(line)), Some(FromClient::PairCancel(_))))
            .collect();
        check_kinds(&lines, &schema, &required, NOT_RECORDED);
    }

    #[test]
    #[should_panic(expected = "PairOutcome.PAIR_OUTCOME_EXPIRED")]
    fn e713_a_missing_enum_value_is_named() {
        let schema = frozen_schema();
        let required = required_kinds(&v1_session(), &v1_schema(), &schema);
        let lines: Vec<Line> = frozen_session()
            .into_iter()
            .filter(|line| {
                let frame = decode(line);
                let expired = |outcome: i32| outcome == pb::PairOutcome::Expired as i32;
                !match host_body(&frame) {
                    Some(FromHost::PairResult(result)) => expired(result.outcome),
                    Some(FromHost::HostEvent(pb::HostEvent {
                        event: Some(HostChange::PairOfferEnded(ended)),
                        ..
                    })) => expired(ended.outcome),
                    _ => false,
                }
            })
            .collect();
        check_kinds(&lines, &schema, &required, NOT_RECORDED);
    }

    #[test]
    #[should_panic(expected = "is recorded, but listed as not recorded")]
    fn e713_a_recorded_kind_cannot_be_excused() {
        let schema = frozen_schema();
        let required = required_kinds(&v1_session(), &v1_schema(), &schema);
        check_kinds(
            &frozen_session(),
            &schema,
            &required,
            &[NOT_RECORDED, &[("ClientMessage.pair_cancel", "a reason")]].concat(),
        );
    }

    #[test]
    #[should_panic(expected = "no rule asks for it")]
    fn e713_only_a_required_kind_can_be_excused() {
        let schema = frozen_schema();
        let required = required_kinds(&v1_session(), &v1_schema(), &schema);
        check_kinds(
            &frozen_session(),
            &schema,
            &required,
            &[NOT_RECORDED, &[("HostMessage.git_event", "a reason")]].concat(),
        );
    }

    /// Changes the first frame that `pick` takes, decoded and encoded again.
    fn tampered(pick: impl Fn(&mut FromClient) -> bool) -> Vec<Line> {
        let mut lines = frozen_session();
        for line in &mut lines {
            if let Frame::Client(mut message) = decode(line)
                && let Some(body) = message.body.as_mut()
                && pick(body)
            {
                line.frame = encode_client(&message).expect("a frame");
                return lines;
            }
        }
        panic!("no frame to change")
    }

    #[test]
    #[should_panic(expected = "holds with no code before it")]
    fn e713_a_wrong_request_proof_is_found() {
        check_proofs(&tampered(|body| match body {
            FromClient::PairRequest(request) => {
                request.proof[0] ^= 1;
                true
            }
            _ => false,
        }));
    }

    #[test]
    #[should_panic(expected = "the device proof verifies")]
    fn e713_a_wrong_device_proof_is_found() {
        check_proofs(&tampered(|body| match body {
            FromClient::KeyProof(proof) => {
                proof.signature[5] ^= 1;
                true
            }
            _ => false,
        }));
    }

    #[test]
    #[should_panic(expected = "the cancel proof holds")]
    fn e713_a_wrong_cancel_proof_is_found() {
        check_proofs(&tampered(|body| match body {
            FromClient::PairCancel(cancel) => {
                cancel.proof[0] ^= 1;
                true
            }
            _ => false,
        }));
    }

    #[test]
    fn e713_the_readme_list_is_read() {
        let readme =
            "# T\n\n## Kinds not recorded\n\n- `A.b`: one reason\n  that goes on.\n- `C.d`: two.\n\n## Next\n\n- `E.f`: not this.\n";
        assert_eq!(
            readme_not_recorded(readme),
            vec![
                ("A.b".to_string(), "one reason that goes on.".to_string()),
                ("C.d".to_string(), "two.".to_string())
            ]
        );
        assert!(readme_not_recorded("# T\n\n## Kinds not recorded\n\nNone.\n").is_empty());
    }

    #[test]
    fn e713_leaks_are_found_by_fixed_patterns() {
        assert_eq!(date_in("on 2026-11-16 at"), Some("2026-11-16"));
        assert_eq!(date_in("1999-01-01"), Some("1999-01-01"));
        assert_eq!(date_in("1794400000000 v2-again 202-11-16 3026-11-16"), None);
        for text in ["a /Users/x b", "in /tmp/pw-p4-1", "/private/var", "/var/folders/ab", "/home/x"] {
            assert!(std::panic::catch_unwind(|| check_no_leak("t", text)).is_err(), "{text}");
        }
        check_no_leak("t", "Test Host, test-machine, com.marclamy.bastion, claude");
    }

    #[test]
    fn e713_hellos_are_recorded_with_the_zero_token_and_keyed_ones_with_none() {
        let hello = |token: &str, client_nonce: Vec<u8>| {
            encode_client(&pb::ClientMessage {
                body: Some(FromClient::Hello(pb::Hello {
                    protocol: 2,
                    token: token.into(),
                    client_nonce,
                    ..Default::default()
                })),
            })
            .expect("a frame")
        };
        match decode_client(&without_token(&hello(&"ab".repeat(32), Vec::new()))) {
            Ok(ClientFrame::Message(pb::ClientMessage {
                body: Some(FromClient::Hello(recorded)),
            })) => assert_eq!(recorded.token, zero_token()),
            other => panic!("not a hello: {other:?}"),
        }
        let keyed = hello("", vec![1; 32]);
        assert_eq!(without_token(&keyed), keyed, "a keyed hello stays as it is");
    }

    #[tokio::test]
    #[should_panic(expected = "a recording is never written over")]
    async fn e713_a_recording_is_never_written_over() {
        let temp = tempfile::Builder::new().prefix("pw-e713-").tempdir().expect("a temp folder");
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
    fn e713_a_line_has_the_exact_form() {
        let line = line(1, 1, Dir::Client, vec![1, 2, 3]);
        assert_eq!(line.to_json(), r#"{"n":1,"conn":1,"dir":"client","at_ms":0,"frame":"AQID"}"#);
    }

    #[test]
    fn e713_the_vectors_are_read() {
        let fixed = vectors();
        let host = HostKey::from_pkcs8(&fixed.host_pkcs8).expect("the host key");
        assert_eq!(host.public_key(), fixed.host_public);
        let device = HostKey::from_pkcs8(&fixed.device_pkcs8).expect("the device key");
        assert_eq!(device.public_key(), fixed.device_public);
        assert!(is_valid_id(&fixed.device_id));
    }

    #[test]
    #[should_panic(expected = "a varint is cut")]
    fn e713_a_cut_varint_is_found() {
        read_varint(&[0x80], &mut 0);
    }
}
