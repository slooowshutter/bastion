//! Card E709: an old client on the new host (CONTRACTS-7.md 6.3, the tests
//! `e709_old_client_to_new_host` and `e709_new_host_to_old_client`).
//!
//! The engine of today runs the setup of 6.2, but its client is the recorded
//! session of protocol 1: the client frames of `session.jsonl` are written to
//! the carrier as they are, each after the host frames that came before it in
//! the recording arrived. The IDs that the host makes are mapped from the
//! recorded value to the live one, the token is the one that the test issues
//! for the recorded device, and the terminal positions come from the live
//! offsets. Only the volatile things of 6.3 differ.
//!
//! The client is not `bastion_net::client::Client`: that speaks protocol 2.
//! The frames go to the carrier directly.

mod common;
mod support;

#[path = "support/record_claude.rs"]
mod record_claude;

use std::collections::{HashMap, HashSet};
use std::future::Future;
use std::net::SocketAddr;
use std::path::Path;
use std::time::{Duration, Instant};

use base64::Engine as _;
use base64::engine::general_purpose::STANDARD as BASE64;
use bastion_core::{BUILD, limits};
use bastion_net::carrier::{CarrierRx, CarrierTx};
use bastion_net::client::{WsClientRx, WsClientTx, dial_ws};
use bastion_net::conn::Host;
use bastion_net::devices::DeviceStore;
use bastion_net::ws::{self, PeerIdentity};
use bastion_protocol::frame::{self, FLAG_INPUT, FLAG_SNAPSHOT, KIND_MESSAGE, TerminalHeader};
use bastion_protocol::ids::{is_valid_id, new_id};
use bastion_protocol::message::{ClientFrame, HostFrame, decode_client, decode_host, encode_client, encode_host};
use bastion_protocol::pb;
use bastion_protocol::pb::agent_event::Body as EventBody;
use bastion_protocol::pb::client_message::Body as FromClient;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::host_event::Event as HostChange;
use bastion_protocol::pb::host_message::Body as FromHost;
use bastion_protocol::pb::resume_reset::State as ResetState;
use bastion_protocol::record::encode_record;
use prost::bytes::Bytes;
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use support::P4World;
use tokio::sync::watch;

/// The frozen folder of protocol 1 (CONTRACTS-7.md 6.1).
const FROZEN: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/fixtures/protocol/v1");
/// The folder of the repository, where `scripts/proto-compat.py` lives.
const REPO: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../..");

/// How much earlier than the idle limit of the host a wait ends, so that a
/// failure names the frame that did not come (the trap of the card).
const LIMIT: Duration = limits::PING_TIMEOUT.saturating_sub(Duration::from_secs(2));

/// How long the replay goes on reading after the last recorded frame of a
/// connection, waiting for the host to fall quiet. A frame that the host had
/// queued behind the last recorded one is read in this time; a frame that
/// comes after it (a new event the recording does not have) is what the first
/// test must see. It is short on purpose: it is not a wait for a frame, it is
/// the quiet that says the connection is drained.
const QUIET: Duration = Duration::from_millis(300);

/// The handles of the three streams. The recording subscribes `host` first,
/// then the terminal, then the chat, and the replay keeps the same numbers.
const TERM: u16 = 2;

/// The end of the prompt of `/bin/sh`, printed before the shell takes input.
/// The first input waits for it: a shell that is not at its prompt can lose
/// the input and then print no output.
const PROMPT: &str = "sh-3.2$";

/// Every peer of the loopback listener is the owner (the recorder does the
/// same).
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

/// One line of `session.jsonl`, as 6.1 writes it.
#[derive(Debug, Clone)]
struct Line {
    n: u64,
    conn: u32,
    dir: Dir,
    frame: Vec<u8>,
}

/// Reads the frozen session and checks its form for this test.
fn parse_session(text: &str) -> Vec<Line> {
    let mut lines = Vec::new();
    for (index, raw) in text.lines().enumerate() {
        let value: Value = serde_json::from_str(raw).unwrap_or_else(|e| panic!("line {}: not JSON: {e}", index + 1));
        let n = value["n"].as_u64().unwrap_or_else(|| panic!("line {}: n", index + 1));
        assert_eq!(n, index as u64 + 1, "n goes from 1 in steps of 1");
        let conn = value["conn"].as_u64().unwrap_or_else(|| panic!("line {n}: conn"));
        let dir = match value["dir"].as_str() {
            Some("client") => Dir::Client,
            Some("host") => Dir::Host,
            other => panic!("line {n}: dir {other:?}"),
        };
        let encoded = value["frame"].as_str().unwrap_or_else(|| panic!("line {n}: frame"));
        let frame = BASE64.decode(encoded).unwrap_or_else(|e| panic!("line {n}: base64: {e}"));
        lines.push(Line {
            n,
            conn: conn as u32,
            dir,
            frame,
        });
    }
    assert!(!lines.is_empty(), "a session with no frame");
    lines
}

async fn frozen_session() -> Vec<Line> {
    let path = Path::new(FROZEN).join("session.jsonl");
    let text = tokio::fs::read(&path).await.unwrap_or_else(|e| panic!("{}: {e}", path.display()));
    parse_session(&String::from_utf8_lossy(&text))
}

/// A recorded frame, decoded for its direction.
#[allow(clippy::large_enum_variant)]
enum RFrame {
    Client(pb::ClientMessage),
    Input(TerminalHeader, Vec<u8>),
    Host(pb::HostMessage),
    Output(TerminalHeader, Vec<u8>),
}

fn decode_recorded(line: &Line) -> RFrame {
    match line.dir {
        Dir::Client => match decode_client(&line.frame) {
            Ok(ClientFrame::Message(message)) => RFrame::Client(message),
            Ok(ClientFrame::Input { header, payload }) => RFrame::Input(header, payload.to_vec()),
            Err(error) => panic!("frame {}: not a client frame: {error}", line.n),
        },
        Dir::Host => match decode_host(&line.frame) {
            Ok(HostFrame::Message(message)) => RFrame::Host(message),
            Ok(HostFrame::Output { header, payload }) => RFrame::Output(header, payload.to_vec()),
            Err(error) => panic!("frame {}: not a host frame: {error}", line.n),
        },
    }
}

fn first_hello_device(lines: &[Line]) -> String {
    for line in lines {
        if let RFrame::Client(message) = decode_recorded(line)
            && let Some(FromClient::Hello(hello)) = &message.body
        {
            return hello.device_id.clone();
        }
    }
    panic!("the recording holds no hello");
}

// -------------------------------------------------- the mapping of a replay

/// The IDs that the host makes, from the recorded value to the live one
/// (CONTRACTS-7.md 6.3, "The mapping of a replay"). The first value wins, so
/// one recorded ID keeps one live name.
#[derive(Default)]
struct IdMap {
    names: HashMap<String, String>,
}

impl IdMap {
    fn set(&mut self, recorded: &str, live: &str) {
        if recorded.is_empty() || live.is_empty() {
            return;
        }
        self.names.entry(recorded.to_string()).or_insert_with(|| live.to_string());
    }

    /// The live value of a recorded ID that a client frame carries.
    fn live(&self, recorded: &str) -> String {
        self.names
            .get(recorded)
            .cloned()
            .unwrap_or_else(|| panic!("the run mapped no live ID for {recorded}"))
    }
}

/// Where a connection left the terminal and the chat: the epoch and the
/// offset of the terminal, the epoch and the last stored `seq` of the chat.
#[derive(Clone, Copy)]
struct Positions {
    term: (u32, u64),
    session: (u32, u64),
}

/// Reads one live host frame and records the IDs that it carries, paired by
/// the place they hold with the recorded frame of the same kind.
fn map_pair(recorded: &pb::HostMessage, live: &pb::HostMessage, map: &mut IdMap) {
    match (recorded.body.as_ref(), live.body.as_ref()) {
        (Some(FromHost::ResumeReset(a)), Some(FromHost::ResumeReset(b))) => {
            if let (Some(ResetState::Host(ha)), Some(ResetState::Host(hb))) = (a.state.as_ref(), b.state.as_ref())
                && let (Some(sa), Some(sb)) = (ha.snapshot.as_ref(), hb.snapshot.as_ref())
            {
                for (x, y) in sa.terminals.iter().zip(&sb.terminals) {
                    map.set(&x.terminal_id, &y.terminal_id);
                }
                for (x, y) in sa.workspaces.iter().zip(&sb.workspaces) {
                    map.set(&x.workspace_id, &y.workspace_id);
                }
                for (x, y) in sa.chats.iter().zip(&sb.chats) {
                    map.set(&x.chat_id, &y.chat_id);
                }
            }
            if let (Some(ResetState::Session(sa)), Some(ResetState::Session(sb))) = (a.state.as_ref(), b.state.as_ref())
                && let (Some(ca), Some(cb)) = (sa.chat.as_ref(), sb.chat.as_ref())
            {
                map.set(&ca.chat_id, &cb.chat_id);
            }
        }
        (Some(FromHost::HostEvent(a)), Some(FromHost::HostEvent(b))) => match (a.event.as_ref(), b.event.as_ref()) {
            (Some(HostChange::TerminalUpserted(x)), Some(HostChange::TerminalUpserted(y))) => {
                map.set(&x.terminal_id, &y.terminal_id);
                map.set(&x.workspace_id, &y.workspace_id);
            }
            (Some(HostChange::TerminalRemoved(x)), Some(HostChange::TerminalRemoved(y))) => {
                map.set(&x.terminal_id, &y.terminal_id);
            }
            (Some(HostChange::ChatUpserted(x)), Some(HostChange::ChatUpserted(y))) => {
                map.set(&x.chat_id, &y.chat_id);
                map.set(&x.workspace_id, &y.workspace_id);
            }
            _ => {}
        },
        (Some(FromHost::SessionEvent(a)), Some(FromHost::SessionEvent(b))) => {
            if let (Some(EventBody::ApprovalRequested(x)), Some(EventBody::ApprovalRequested(y))) = (
                a.event.as_ref().and_then(|event| event.body.as_ref()),
                b.event.as_ref().and_then(|event| event.body.as_ref()),
            ) {
                map.set(&x.request_id, &y.request_id);
            }
        }
        (Some(FromHost::CommandResult(a)), Some(FromHost::CommandResult(b))) => match (a.result.as_ref(), b.result.as_ref()) {
            (Some(Outcome::Terminal(x)), Some(Outcome::Terminal(y))) => {
                map.set(&x.terminal_id, &y.terminal_id);
                map.set(&x.workspace_id, &y.workspace_id);
            }
            (Some(Outcome::Chat(x)), Some(Outcome::Chat(y))) => {
                map.set(&x.chat_id, &y.chat_id);
                map.set(&x.workspace_id, &y.workspace_id);
            }
            (Some(Outcome::Prompt(x)), Some(Outcome::Prompt(y))) => {
                map.set(&x.prompt_id, &y.prompt_id);
            }
            _ => {}
        },
        _ => {}
    }
}

fn map_stream(name: &str, map: &IdMap) -> String {
    if let Some(id) = name.strip_prefix("term:") {
        format!("term:{}", map.live(id))
    } else if let Some(id) = name.strip_prefix("session:") {
        format!("session:{}", map.live(id))
    } else {
        name.to_string()
    }
}

/// The recorded client frame with the client IDs as recorded, the host IDs of
/// the live run, the token of the device that the test issued, and the live
/// terminal positions when the subscribe carries a position.
fn map_client(mut message: pb::ClientMessage, map: &IdMap, token: &str, positions: Option<&Positions>) -> pb::ClientMessage {
    match message.body.as_mut() {
        Some(FromClient::Hello(hello)) => hello.token = token.to_string(),
        Some(FromClient::Subscribe(subscribe)) => {
            subscribe.stream = map_stream(&subscribe.stream, map);
            if subscribe.position.is_some()
                && let Some(p) = positions
            {
                if subscribe.stream.starts_with("term:") {
                    subscribe.position = Some(pb::Position {
                        epoch: p.term.0,
                        at: p.term.1,
                    });
                } else if subscribe.stream.starts_with("session:") {
                    subscribe.position = Some(pb::Position {
                        epoch: p.session.0,
                        at: p.session.1,
                    });
                }
            }
        }
        Some(FromClient::Command(command)) => match command.body.as_mut() {
            Some(Body::OpenTerminal(open)) => open.workspace_id = map.live(&open.workspace_id),
            Some(Body::CreateChat(create)) => create.workspace_id = map.live(&create.workspace_id),
            Some(Body::ResizeTerminal(resize)) => resize.terminal_id = map.live(&resize.terminal_id),
            Some(Body::CloseTerminal(close)) => close.terminal_id = map.live(&close.terminal_id),
            Some(Body::SendPrompt(send)) => send.chat_id = map.live(&send.chat_id),
            Some(Body::AnswerApproval(answer)) => {
                answer.chat_id = map.live(&answer.chat_id);
                answer.request_id = map.live(&answer.request_id);
            }
            _ => {}
        },
        _ => {}
    }
    message
}

// ------------------------------------------------------------ the raw client

/// A connection whose frames go to the carrier directly. Host frames are kept
/// in the order the client read them.
struct Raw {
    rx: WsClientRx,
    tx: WsClientTx,
    got: Vec<Bytes>,
}

impl Raw {
    async fn connect(address: SocketAddr) -> Raw {
        let url = format!("ws://{address}{}", ws::SOCKET_PATH);
        let (rx, tx) = within("the dial of the WebSocket", LIMIT, dial_ws(&url))
            .await
            .expect("the WebSocket of the engine opens");
        Raw { rx, tx, got: Vec::new() }
    }

    async fn send(&mut self, frame: Vec<u8>) {
        within("the send of a replay frame", LIMIT, self.tx.send(Bytes::from(frame)))
            .await
            .expect("a frame of the replay is sent");
    }

    async fn close(&mut self) {
        within("the close of the connection", LIMIT, self.tx.close()).await;
    }

    /// Reads until the `target`-th host message of `key` arrived. The order of
    /// two kinds in the live run need not be the one of the recording: a
    /// frame that was read before another still counts. Its failure names the
    /// frame that did not come.
    async fn wait_nth(&mut self, what: &str, key: &str, target: usize) -> pb::HostMessage {
        let deadline = Instant::now() + LIMIT;
        loop {
            let mut seen = 0;
            for frame in &self.got {
                if let Ok(HostFrame::Message(message)) = decode_host(frame)
                    && key_of(&message) == key
                {
                    seen += 1;
                    if seen == target {
                        return message;
                    }
                }
            }
            self.recv_until(deadline, what).await;
        }
    }

    /// Reads until the resume answer of `handle` arrived, of any of the three
    /// kinds. A late redraw can make the host answer `resume_delta` where the
    /// recording holds `resume_current`: the client waits for the answer,
    /// not for one of its three spellings.
    async fn wait_resume(&mut self, handle: u32, what: &str) -> pb::HostMessage {
        let deadline = Instant::now() + LIMIT;
        loop {
            for frame in &self.got {
                if let Ok(HostFrame::Message(message)) = decode_host(frame)
                    && resume_handle(&message) == Some(handle)
                {
                    return message;
                }
            }
            self.recv_until(deadline, what).await;
        }
    }

    /// Reads until the terminal screen (its snapshot and its log together)
    /// holds `text`. Its failure names the frame that did not come.
    async fn wait_terminal(&mut self, what: &str, stream: u16, text: &str) {
        let deadline = Instant::now() + LIMIT;
        loop {
            let mut screen = terminal_bytes(&self.got, stream, true);
            screen.extend_from_slice(&terminal_bytes(&self.got, stream, false));
            if String::from_utf8_lossy(&screen).contains(text) {
                return;
            }
            self.recv_until(deadline, what).await;
        }
    }

    /// Reads for a short, named quiet time after the last recorded frame, so
    /// that every frame the host had queued behind it is seen (the trap of
    /// the card, finding 1). No frame comes: the connection is drained.
    async fn drain(&mut self) {
        loop {
            match tokio::time::timeout(QUIET, self.rx.recv()).await {
                Ok(Ok(Some(frame))) => self.got.push(frame),
                _ => return,
            }
        }
    }

    async fn recv_until(&mut self, deadline: Instant, what: &str) {
        let left = deadline.saturating_duration_since(Instant::now());
        match tokio::time::timeout(left, self.rx.recv()).await {
            Ok(Ok(Some(frame))) => self.got.push(frame),
            Ok(Ok(None)) => panic!("the host closed while the run waited for {what}"),
            Ok(Err(error)) => panic!("the connection failed while the run waited for {what}: {error}"),
            Err(_) => panic!("no {what} within {LIMIT:?}"),
        }
    }
}

/// Runs `future` within `limit`, or fails with the name of what it did.
async fn within<F: Future>(what: &str, limit: Duration, future: F) -> F::Output {
    match tokio::time::timeout(limit, future).await {
        Ok(output) => output,
        Err(_) => panic!("no end of {what} within {limit:?}"),
    }
}

// ------------------------------------------------ the arms and the waits

fn change_arm(event: Option<&HostChange>) -> &'static str {
    match event {
        Some(HostChange::TerminalUpserted(_)) => "terminalUpserted",
        Some(HostChange::TerminalRemoved(_)) => "terminalRemoved",
        Some(HostChange::OrganizationUpserted(_)) => "organizationUpserted",
        Some(HostChange::GitLoginUpserted(_)) => "gitLoginUpserted",
        Some(HostChange::ProjectUpserted(_)) => "projectUpserted",
        Some(HostChange::ProjectRemoved(_)) => "projectRemoved",
        Some(HostChange::WorkspaceUpserted(_)) => "workspaceUpserted",
        Some(HostChange::WorkspaceRemoved(_)) => "workspaceRemoved",
        Some(HostChange::ChatUpserted(_)) => "chatUpserted",
        Some(HostChange::ChatRemoved(_)) => "chatRemoved",
        Some(HostChange::WorkspacePorts(_)) => "workspacePorts",
        Some(HostChange::AgentUpserted(_)) => "agentUpserted",
        Some(HostChange::AgentRemoved(_)) => "agentRemoved",
        Some(HostChange::McpServerUpserted(_)) => "mcpServerUpserted",
        Some(HostChange::McpServerRemoved(_)) => "mcpServerRemoved",
        Some(HostChange::SubagentUpserted(_)) => "subagentUpserted",
        Some(HostChange::SubagentRemoved(_)) => "subagentRemoved",
        Some(HostChange::DeviceUpserted(_)) => "deviceUpserted",
        Some(HostChange::DeviceRemoved(_)) => "deviceRemoved",
        Some(HostChange::ToolsChanged(_)) => "toolsChanged",
        Some(HostChange::PairOfferUpserted(_)) => "pairOfferUpserted",
        Some(HostChange::PairOfferEnded(_)) => "pairOfferEnded",
        Some(HostChange::CommandSteps(_)) => "commandSteps",
        Some(HostChange::WorkspaceProgressUpserted(_)) => "workspaceProgressUpserted",
        Some(HostChange::PhoneUpserted(_)) => "phoneUpserted",
        Some(HostChange::PhoneRemoved(_)) => "phoneRemoved",
        Some(HostChange::WorkspaceGroupUpserted(_)) => "workspaceGroupUpserted",
        Some(HostChange::WorkspaceGroupRemoved(_)) => "workspaceGroupRemoved",
        Some(HostChange::ChiefActionUpserted(_)) => "chiefActionUpserted",
        Some(HostChange::ChiefItemUpserted(_)) => "chiefItemUpserted",
        Some(HostChange::PlanUpserted(_)) => "planUpserted",
        None => "",
    }
}

fn event_arm(event: Option<&pb::AgentEvent>) -> &'static str {
    match event.and_then(|event| event.body.as_ref()) {
        Some(pb::agent_event::Body::SessionStarted(_)) => "sessionStarted",
        Some(pb::agent_event::Body::SessionState(_)) => "sessionState",
        Some(pb::agent_event::Body::TurnStarted(_)) => "turnStarted",
        Some(pb::agent_event::Body::Prompt(_)) => "prompt",
        Some(pb::agent_event::Body::ItemStarted(_)) => "itemStarted",
        Some(pb::agent_event::Body::ItemDelta(_)) => "itemDelta",
        Some(pb::agent_event::Body::ItemUpdated(_)) => "itemUpdated",
        Some(pb::agent_event::Body::ItemCompleted(_)) => "itemCompleted",
        Some(pb::agent_event::Body::ApprovalRequested(_)) => "approvalRequested",
        Some(pb::agent_event::Body::ApprovalResolved(_)) => "approvalResolved",
        Some(pb::agent_event::Body::UsageUpdated(_)) => "usageUpdated",
        Some(pb::agent_event::Body::RatelimitUpdated(_)) => "ratelimitUpdated",
        Some(pb::agent_event::Body::Notice(_)) => "notice",
        Some(pb::agent_event::Body::TurnCompleted(_)) => "turnCompleted",
        Some(pb::agent_event::Body::SessionExited(_)) => "sessionExited",
        Some(pb::agent_event::Body::Checkpoint(_)) => "checkpoint",
        Some(pb::agent_event::Body::Raw(_)) => "raw",
        Some(pb::agent_event::Body::NestedRun(_)) => "nestedRun",
        Some(pb::agent_event::Body::StartSteps(_)) => "startSteps",
        Some(pb::agent_event::Body::ApiRetry(_)) => "apiRetry",
        None => "",
    }
}

fn error_arm(code: i32) -> String {
    match pb::ErrorCode::try_from(code) {
        Ok(code) => code
            .as_str_name()
            .strip_prefix("ERROR_CODE_")
            .unwrap_or(code.as_str_name())
            .to_ascii_lowercase(),
        Err(_) => code.to_string(),
    }
}

/// The arm of a command result, with the code of an error. The arm and the
/// code are what the old client reads (finding 2): two results with the same
/// command ID and a different arm are not the same.
fn result_arm(result: Option<&Outcome>) -> String {
    match result {
        Some(Outcome::Error(error)) => format!("error.{}", error_arm(error.code)),
        Some(Outcome::Terminal(_)) => "terminal".to_string(),
        Some(Outcome::Chat(_)) => "chat".to_string(),
        Some(Outcome::Prompt(_)) => "prompt".to_string(),
        Some(Outcome::Done(_)) => "done".to_string(),
        _ => "other".to_string(),
    }
}

/// The handle of a resume answer, of any of the three kinds.
fn resume_handle(message: &pb::HostMessage) -> Option<u32> {
    match message.body.as_ref()? {
        FromHost::ResumeReset(reset) => Some(reset.handle),
        FromHost::ResumeCurrent(reset) => Some(reset.handle),
        FromHost::ResumeDelta(reset) => Some(reset.handle),
        _ => None,
    }
}

/// True for a resume answer: the wait accepts any of the three kinds.
fn is_resume(message: &pb::HostMessage) -> bool {
    resume_handle(message).is_some()
}

/// The transient events (seq 0) and the `terminal_upserted` with the state
/// EXITED are not waited for: nothing after them depends on them, and the
/// engine does not promise the EXITED upsert (6.3). They are still read, and
/// the comparison leaves the EXITED out only after the terminal was closed.
fn skip_wait(message: &pb::HostMessage) -> bool {
    match message.body.as_ref() {
        Some(FromHost::HostEvent(event)) => {
            matches!(event.event.as_ref(), Some(HostChange::TerminalUpserted(info)) if info.state == pb::TerminalState::Exited as i32)
        }
        Some(FromHost::SessionEvent(event)) => event.event.as_ref().is_some_and(|agent| agent.seq == 0),
        _ => false,
    }
}

/// The kind of a host frame, as the waits count it: the arm, on its handle,
/// with a command ID for a command result. Two `terminal_upserted` on one
/// handle share one key, and the nth wait takes the nth frame. An EXITED
/// upsert is keyed apart, so it can never satisfy the wait for the upsert
/// that a resize makes (finding 9).
fn key_of(message: &pb::HostMessage) -> String {
    match message.body.as_ref() {
        Some(FromHost::Welcome(_)) => "welcome".to_string(),
        Some(FromHost::ResumeReset(reset)) => format!("resumeReset:{}", reset.handle),
        Some(FromHost::ResumeCurrent(reset)) => format!("resumeCurrent:{}", reset.handle),
        Some(FromHost::ResumeDelta(reset)) => format!("resumeDelta:{}", reset.handle),
        Some(FromHost::CommandResult(result)) => format!("commandResult.{}:{}", result_arm(result.result.as_ref()), result.command_id),
        Some(FromHost::HostEvent(event)) => format!("hostEvent.{}:{}", host_event_key(event.event.as_ref()), event.handle),
        Some(FromHost::SessionEvent(event)) => format!("sessionEvent.{}:{}", event_arm(event.event.as_ref()), event.handle),
        Some(FromHost::Pong(_)) => "pong".to_string(),
        Some(FromHost::StreamError(error)) => format!("streamError:{}", error.handle),
        _ => "a host frame".to_string(),
    }
}

/// Names a host frame for the text of a failed wait.
fn describe(message: &pb::HostMessage) -> String {
    match message.body.as_ref() {
        Some(FromHost::Welcome(_)) => "welcome".to_string(),
        Some(FromHost::ResumeReset(reset)) => format!("resumeReset on handle {}", reset.handle),
        Some(FromHost::ResumeCurrent(reset)) => format!("resumeCurrent on handle {}", reset.handle),
        Some(FromHost::ResumeDelta(reset)) => format!("resumeDelta on handle {}", reset.handle),
        Some(FromHost::CommandResult(result)) => {
            format!("commandResult.{} for {}", result_arm(result.result.as_ref()), result.command_id)
        }
        Some(FromHost::HostEvent(event)) => format!("hostEvent.{} on handle {}", host_event_key(event.event.as_ref()), event.handle),
        Some(FromHost::SessionEvent(event)) => format!("sessionEvent.{} on handle {}", event_arm(event.event.as_ref()), event.handle),
        Some(FromHost::Pong(_)) => "pong".to_string(),
        Some(FromHost::StreamError(error)) => format!("streamError on handle {}", error.handle),
        _ => "a host frame".to_string(),
    }
}

/// The arm of a host event, with `.exited` for the terminal upsert that says
/// the terminal ended. Kept apart from the running upsert.
fn host_event_key(event: Option<&HostChange>) -> String {
    match event {
        Some(HostChange::TerminalUpserted(info)) if info.state == pb::TerminalState::Exited as i32 => "terminalUpserted.exited".to_string(),
        other => change_arm(other).to_string(),
    }
}

// ------------------------------------------------------------------ the drive

fn terminal_bytes(got: &[Bytes], stream: u16, snapshot: bool) -> Vec<u8> {
    let mut bytes = Vec::new();
    for frame in got {
        if let Ok(HostFrame::Output { header, payload }) = decode_host(frame)
            && header.stream == stream
            && (header.flags & FLAG_SNAPSHOT != 0) == snapshot
        {
            bytes.extend_from_slice(payload);
        }
    }
    bytes
}

/// The end of a connection: the terminal at the end of its last log frame,
/// the chat at its last stored `seq`, each in the epoch of its reset. Both
/// come from the live frames that the replay saw. A connection with no reset
/// (a resume) has none.
fn end_positions(got: &[Bytes]) -> Option<Positions> {
    let mut term: Option<(u32, u32, u64)> = None;
    let mut session: Option<(u32, u32, u64)> = None;
    for frame in got {
        if let Ok(HostFrame::Message(message)) = decode_host(frame) {
            match message.body.as_ref() {
                Some(FromHost::ResumeReset(reset)) => match reset.state.as_ref() {
                    Some(ResetState::Terminal(t)) => term = Some((reset.handle, reset.epoch, t.offset)),
                    Some(ResetState::Session(s)) => session = Some((reset.handle, reset.epoch, s.seq)),
                    _ => {}
                },
                Some(FromHost::SessionEvent(event)) => {
                    if let Some((handle, _, seq)) = session.as_mut()
                        && event.handle == *handle
                        && let Some(agent) = event.event.as_ref()
                        && agent.seq > *seq
                    {
                        *seq = agent.seq;
                    }
                }
                _ => {}
            }
        }
        if let Ok(HostFrame::Output { header, payload }) = decode_host(frame)
            && let Some((handle, epoch, at)) = term.as_mut()
            && u32::from(header.stream) == *handle
            && header.flags & FLAG_SNAPSHOT == 0
            && header.epoch == *epoch
        {
            *at = (*at).max(header.offset + payload.len() as u64);
        }
    }
    let (_, term_epoch, term_at) = term?;
    let (_, session_epoch, session_seq) = session?;
    Some(Positions {
        term: (term_epoch, term_at),
        session: (session_epoch, session_seq),
    })
}

/// The line that the output of an `echo` input must hold, on its own line:
/// the tty echo of the typed command holds the text too, so a match needs the
/// line ends that only the command's output has (finding 5).
fn output_marker(payload: &[u8]) -> Option<String> {
    let text = String::from_utf8_lossy(payload);
    let command = text.strip_suffix('\r')?.strip_prefix("echo ")?;
    Some(format!("\r\n{command}\r\n"))
}

/// What one connection of the replay made.
struct Driven {
    /// Where the connection left the terminal and the chat.
    positions: Positions,
    /// The live frames in the order of the recording, with the live bytes:
    /// the client frames the test wrote (IDs of a client as recorded, IDs of
    /// the host live) and the host frames it read. The terminal frames are
    /// appended at the end. This is what a client of protocol 1 would hold.
    lines: Vec<Line>,
    /// The live IDs of the terminals that the replay closed on this
    /// connection, so the comparison can leave out an EXITED upsert only
    /// after its `close_terminal`.
    closed: HashSet<String>,
}

/// Sends the recorded client frames of one connection in order, each after
/// the host frames that came before it in the recording arrived (by arm and
/// stream, not by bytes and not by the count of terminal frames).
async fn drive(client: &mut Raw, lines: &[Line], map: &mut IdMap, token: &str, positions: Option<&Positions>) -> Driven {
    let conn = lines.first().map(|line| line.conn).expect("a connection");
    let first = positions.is_none();
    let mut term_epoch = positions.map(|p| p.term.0).unwrap_or(0);
    let mut counts: HashMap<String, usize> = HashMap::new();
    let mut expect_output: Option<String> = None;
    let mut closed: HashSet<String> = HashSet::new();
    let mut live_lines: Vec<Line> = Vec::new();
    for line in lines {
        match decode_recorded(line) {
            RFrame::Client(message) => {
                let mapped = map_client(message, map, token, positions);
                if let Some(FromClient::Command(command)) = &mapped.body
                    && let Some(Body::CloseTerminal(close)) = &command.body
                {
                    closed.insert(close.terminal_id.clone());
                }
                let bytes = encode_client(&mapped).expect("a recorded client frame encodes");
                client.send(bytes.clone()).await;
                live_lines.push(Line {
                    n: line.n,
                    conn,
                    dir: Dir::Client,
                    frame: bytes,
                });
            }
            RFrame::Input(header, payload) => {
                // A shell that is not at its prompt can lose the input.
                if first {
                    client
                        .wait_terminal(&format!("the prompt of the shell (frame {})", line.n), header.stream, PROMPT)
                        .await;
                }
                let live = TerminalHeader {
                    flags: FLAG_INPUT,
                    stream: header.stream,
                    epoch: term_epoch,
                    offset: 0,
                };
                let mut bytes = Vec::new();
                frame::encode_terminal(live, &payload, &mut bytes).expect("an input frame encodes");
                client.send(bytes.clone()).await;
                live_lines.push(Line {
                    n: line.n,
                    conn,
                    dir: Dir::Client,
                    frame: bytes,
                });
                expect_output = output_marker(&payload);
            }
            RFrame::Host(message) => {
                if skip_wait(&message) {
                    continue;
                }
                let live = if is_resume(&message) {
                    let handle = resume_handle(&message).expect("a resume answer has a handle");
                    client
                        .wait_resume(handle, &format!("{} (frame {})", describe(&message), line.n))
                        .await
                } else {
                    let key = key_of(&message);
                    let seen = counts.entry(key.clone()).or_insert(0);
                    *seen += 1;
                    let target = *seen;
                    let what = format!("{} (frame {})", describe(&message), line.n);
                    client.wait_nth(&what, &key, target).await
                };
                if let Some(FromHost::ResumeReset(reset)) = live.body.as_ref()
                    && let Some(ResetState::Terminal(_)) = reset.state.as_ref()
                {
                    term_epoch = reset.epoch;
                }
                map_pair(&message, &live, map);
                let bytes = encode_host(&live).expect("a live host frame encodes");
                live_lines.push(Line {
                    n: line.n,
                    conn,
                    dir: Dir::Host,
                    frame: bytes,
                });
            }
            RFrame::Output(header, _payload) => {
                // No wait on bytes: after an input, wait for the line that the
                // command prints. After `close_terminal` nothing is promised,
                // so nothing is waited for.
                if header.flags & FLAG_SNAPSHOT == 0
                    && let Some(marker) = expect_output.take()
                {
                    client
                        .wait_terminal(&format!("the output {marker:?} (frame {})", line.n), header.stream, &marker)
                        .await;
                }
            }
        }
    }
    // Every frame the host had queued behind the last recorded one (finding 1).
    client.drain().await;
    // The live terminal frames of this connection, for the state of a client.
    // Their payload is volatile; only their stream and their kind matter here.
    for frame in &client.got {
        if let Ok(HostFrame::Output { .. }) = decode_host(frame) {
            live_lines.push(Line {
                n: 0,
                conn,
                dir: Dir::Host,
                frame: frame.to_vec(),
            });
        }
    }
    let positions = end_positions(&client.got).unwrap_or_else(|| {
        positions.copied().unwrap_or(Positions {
            term: (term_epoch, 0),
            session: (0, 0),
        })
    });
    Driven {
        positions,
        lines: live_lines,
        closed,
    }
}

// ------------------------------------------------------------------ the tests

/// What one run of the replay made.
struct Run {
    conn1: Vec<Bytes>,
    conn2: Vec<Bytes>,
    all: Vec<Bytes>,
    map: IdMap,
    /// The live session in the order of the recording, for the state of a
    /// client of protocol 1.
    live: Vec<Line>,
    /// The live IDs of the terminals that the replay closed.
    closed: HashSet<String>,
    /// The temp root of the run, in each of its spellings.
    roots: Vec<String>,
}

/// Runs the setup of 6.2 and drives the recorded session against the engine
/// of today.
async fn run_replay() -> Run {
    let w = within("the world of the run", LIMIT, P4World::new()).await;
    tokio::task::block_in_place(|| w.claude(record_claude::RECORD_CLAUDE));
    let _workspace = within("the workspace of the run", LIMIT, w.workspace("record")).await;

    let devices = tokio::task::block_in_place(|| DeviceStore::open(&w.paths().devices_file())).expect("the device store");
    let (stopping, stopped) = watch::channel(false);
    let host = Host {
        name: "Test Host".into(),
        build: BUILD.into(),
        devices: devices.clone(),
        registry: w.registry.clone(),
        stopping: stopped,
    };
    let address = within("the loopback listener", LIMIT, ws::listen_on_loopback_for_tests(Owner, host))
        .await
        .expect("the loopback listener");

    let lines = frozen_session().await;
    let device_id = first_hello_device(&lines);
    let token = tokio::task::block_in_place(|| devices.issue(&device_id, "E709 replay")).expect("a token for the recorded device");

    let conn1_lines: Vec<Line> = lines.iter().filter(|line| line.conn == 1).cloned().collect();
    let conn2_lines: Vec<Line> = lines.iter().filter(|line| line.conn == 2).cloned().collect();

    let mut map = IdMap::default();
    let mut c1 = Raw::connect(address).await;
    let driven1 = drive(&mut c1, &conn1_lines, &mut map, &token, None).await;
    c1.close().await;

    let mut c2 = Raw::connect(address).await;
    let driven2 = drive(&mut c2, &conn2_lines, &mut map, &token, Some(&driven1.positions)).await;
    c2.close().await;

    let mut all = c1.got.clone();
    all.extend(c2.got.iter().cloned());
    let mut live = driven1.lines;
    live.extend(driven2.lines);
    let mut closed = driven1.closed;
    closed.extend(driven2.closed);

    within("the stop of the engine", LIMIT, w.stop()).await;
    drop(stopping);
    let top = w.top.display().to_string();
    let mut roots = vec![top.clone()];
    if let Some(short) = top.strip_prefix("/private") {
        roots.push(short.to_string());
    }
    Run {
        conn1: c1.got,
        conn2: c2.got,
        all,
        map,
        live,
        closed,
        roots,
    }
}

/// One host frame of a run, as the comparison sees it: the handle it belongs
/// to and its arm path, for example `hostEvent.chatUpserted`.
#[derive(Debug, Clone, PartialEq, Eq)]
struct KindEntry {
    handle: Option<u32>,
    kind: String,
}

/// The entry of a host message, or `None` for a frame that the comparison
/// leaves out: a message with no handle, a transient event, and the
/// `terminal_upserted` with the state EXITED after `close_terminal`. An
/// EXITED upsert that comes before any close is a frame the recording does
/// not hold.
fn host_kind(message: &pb::HostMessage, closed: &HashSet<String>) -> Option<KindEntry> {
    let (handle, kind) = match message.body.as_ref()? {
        FromHost::ResumeReset(reset) => (reset.handle, "resumeReset".to_string()),
        FromHost::ResumeCurrent(reset) => (reset.handle, "resumeCurrent".to_string()),
        FromHost::ResumeDelta(reset) => (reset.handle, "resumeDelta".to_string()),
        FromHost::HostEvent(event) => {
            if let Some(HostChange::TerminalUpserted(info)) = event.event.as_ref()
                && info.state == pb::TerminalState::Exited as i32
            {
                if closed.contains(&info.terminal_id) {
                    return None;
                }
                (event.handle, "hostEvent.terminalUpserted.exited".to_string())
            } else {
                (event.handle, format!("hostEvent.{}", change_arm(event.event.as_ref())))
            }
        }
        FromHost::SessionEvent(event) => {
            if event.event.as_ref().is_some_and(|agent| agent.seq == 0) {
                return None;
            }
            (event.handle, format!("sessionEvent.{}", event_arm(event.event.as_ref())))
        }
        FromHost::StreamError(error) => (error.handle, "streamError".to_string()),
        _ => return None,
    };
    Some(KindEntry {
        handle: Some(handle),
        kind,
    })
}

fn recorded_kinds(lines: &[Line]) -> Vec<KindEntry> {
    let mut closed: HashSet<String> = HashSet::new();
    let mut out = Vec::new();
    for line in lines {
        match decode_recorded(line) {
            RFrame::Client(message) => {
                if let Some(FromClient::Command(command)) = &message.body
                    && let Some(Body::CloseTerminal(close)) = &command.body
                {
                    closed.insert(close.terminal_id.clone());
                }
            }
            RFrame::Host(message) => {
                if let Some(entry) = host_kind(&message, &closed) {
                    out.push(entry);
                }
            }
            _ => {}
        }
    }
    out
}

fn live_kinds(got: &[Bytes], closed: &HashSet<String>) -> Vec<KindEntry> {
    got.iter()
        .filter_map(|frame| match decode_host(frame) {
            Ok(HostFrame::Message(message)) => host_kind(&message, closed),
            _ => None,
        })
        .collect()
}

/// The comparison of 6.3: for each handle, the list of message kinds equals
/// the recorded one. The text of a failure names the frame that differs.
fn compare_kinds(recorded: &[KindEntry], live: &[KindEntry]) -> Result<(), String> {
    let groups = |list: &[KindEntry]| -> Vec<(u32, Vec<String>)> {
        let mut groups: Vec<(u32, Vec<String>)> = Vec::new();
        for entry in list {
            if let Some(handle) = entry.handle {
                match groups.iter_mut().find(|(h, _)| *h == handle) {
                    Some((_, kinds)) => kinds.push(entry.kind.clone()),
                    None => groups.push((handle, vec![entry.kind.clone()])),
                }
            }
        }
        groups
    };
    let recorded = groups(recorded);
    let live = groups(live);
    for (handle, expected) in &recorded {
        let Some((_, actual)) = live.iter().find(|(h, _)| h == handle) else {
            return Err(format!("handle {handle}: the live run sent none of its {} frames", expected.len()));
        };
        for index in 0..expected.len().max(actual.len()) {
            let want = expected.get(index);
            let got = actual.get(index);
            if want != got {
                return Err(format!(
                    "frame {} of handle {handle}: the recording holds {want:?}, the live run sent {got:?}",
                    index + 1
                ));
            }
        }
    }
    for (handle, _) in &live {
        if !recorded.iter().any(|(h, _)| h == handle) {
            return Err(format!(
                "handle {handle}: the live run sent frames that the recording does not hold"
            ));
        }
    }
    Ok(())
}

/// The stored `session` events of a connection, in order.
fn session_events(got: &[Bytes]) -> Vec<pb::AgentEvent> {
    got.iter()
        .filter_map(|frame| match decode_host(frame) {
            Ok(HostFrame::Message(pb::HostMessage {
                body: Some(FromHost::SessionEvent(event)),
            })) => event.event,
            _ => None,
        })
        .filter(|event| event.seq > 0)
        .collect()
}

fn recorded_session_events(lines: &[Line], conn: u32) -> Vec<pb::AgentEvent> {
    lines
        .iter()
        .filter(|line| line.conn == conn)
        .filter_map(|line| match decode_recorded(line) {
            RFrame::Host(pb::HostMessage {
                body: Some(FromHost::SessionEvent(event)),
            }) => event.event,
            _ => None,
        })
        .filter(|event| event.seq > 0)
        .collect()
}

/// CONTRACTS-12.md, "Protocol rules": a host of part 12 sends the stored
/// `start_steps` of a Claude start to a client of protocol 1 as a `raw`
/// event, right before the first answer of the agent, with its own number.
/// The recording is older: the events after it have one number more.
fn with_start_steps(mut events: Vec<pb::AgentEvent>) -> Vec<pb::AgentEvent> {
    let started = events
        .iter()
        .position(|event| matches!(event.body, Some(EventBody::SessionStarted(_))))
        .expect("the recording holds session_started");
    let at = started
        + events[started..]
            .iter()
            .position(|event| matches!(event.body, Some(EventBody::ItemCompleted(_))))
            .expect("the recording holds the first answer");
    let seq = events[at].seq;
    events[at..].iter_mut().for_each(|event| event.seq += 1);
    let raw = pb::AgentEvent {
        seq,
        raw_ref: Some(pb::RecordRef { segment: 1, offset: 0 }),
        body: Some(EventBody::Raw(pb::RawEvent {
            native_type: "start_steps".to_string(),
        })),
        ..Default::default()
    };
    events.insert(at, raw);
    events
}

/// `with_start_steps` for the kinds of a connection: `sessionEvent.raw`
/// before the first `sessionEvent.itemCompleted` after `sessionStarted`.
fn with_start_steps_kind(mut kinds: Vec<KindEntry>) -> Vec<KindEntry> {
    let Some(started) = kinds.iter().position(|entry| entry.kind == "sessionEvent.sessionStarted") else {
        return kinds;
    };
    let Some(after) = kinds[started..].iter().position(|entry| entry.kind == "sessionEvent.itemCompleted") else {
        return kinds;
    };
    let handle = kinds[started].handle;
    kinds.insert(
        started + after,
        KindEntry {
            handle,
            kind: "sessionEvent.raw".to_string(),
        },
    );
    kinds
}

/// The volatile parts of a stored event, replaced (6.3): the time, the
/// journal offset, the turn ID (made by the host) and the duration of a turn.
fn normalize_event(mut event: pb::AgentEvent) -> pb::AgentEvent {
    event.ts_ms = 0;
    event.turn_id.clear();
    if let Some(raw) = event.raw_ref.as_mut() {
        raw.offset = 0;
    }
    if let Some(EventBody::TurnCompleted(turn)) = event.body.as_mut() {
        turn.duration_ms = Some(0);
    }
    event
}

/// Every `host_event` of handle 1 grows by 1 from the `seq` of its snapshot.
fn check_host_seq(got: &[Bytes]) {
    let mut snapshot: Option<u64> = None;
    let mut events: Vec<u64> = Vec::new();
    for frame in got {
        if let Ok(HostFrame::Message(message)) = decode_host(frame) {
            match message.body.as_ref() {
                Some(FromHost::ResumeReset(reset)) if reset.handle == 1 => {
                    if let Some(ResetState::Host(host)) = reset.state.as_ref() {
                        snapshot = Some(host.seq);
                    }
                }
                Some(FromHost::HostEvent(event)) if event.handle == 1 => events.push(event.seq),
                _ => {}
            }
        }
    }
    let base = snapshot.expect("the host stream had a snapshot");
    for (index, seq) in events.iter().enumerate() {
        assert_eq!(*seq, base + 1 + index as u64, "the host events grow by 1 from the snapshot");
    }
}

/// The log frames of the terminal follow each other with no gap and no
/// overlap, from the offset of the first reset.
fn check_contiguous(got: &[Bytes]) {
    let mut next: Option<u64> = None;
    let mut handle: Option<u16> = None;
    for frame in got {
        if let Ok(HostFrame::Message(message)) = decode_host(frame)
            && next.is_none()
            && let Some(FromHost::ResumeReset(reset)) = message.body.as_ref()
            && let Some(ResetState::Terminal(term)) = reset.state.as_ref()
        {
            handle = Some(reset.handle as u16);
            next = Some(term.offset);
        }
        if let Ok(HostFrame::Output { header, payload }) = decode_host(frame)
            && Some(header.stream) == handle
            && header.flags & FLAG_SNAPSHOT == 0
        {
            let expected = next.unwrap_or_else(|| panic!("log bytes before the terminal reset"));
            assert_eq!(header.offset, expected, "the terminal offset follows the last frame");
            next = Some(expected + payload.len() as u64);
        }
    }
    assert!(next.is_some(), "the run made no terminal reset");
}

// ------------------------------------------- the state of an old client

/// The names of the IDs of a session: `<id:N>`, N in the order of the first
/// use of the ID. An ID is what `is_valid_id` takes; the message frames of
/// both directions are read in order, each in the order of its bytes, which
/// is the order of its fields. The rule is written in the README.md of the
/// frozen folder.
struct Names(HashMap<String, usize>);

impl Names {
    fn of(lines: &[Line]) -> Names {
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
        Names(ids)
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

fn digest_of(bytes: &[u8]) -> Value {
    json!({ "bytes": bytes.len(), "sha256": sha256(bytes) })
}

/// The state of a client of protocol 1 from a session, by the rules of
/// `tests/fixtures/protocol/v1/README.md`: each `host` reset replaces the
/// state, each `host_event` changes it, the `item_completed` events of the
/// `session:` stream make the entries of the chat, and the payloads of the
/// terminal frames make one digest of the snapshot bytes and one of the log
/// bytes of each terminal. This is the copy of the function of
/// `e701_record.rs`; `e709_the_state_copy_matches_the_frozen_files` proves it
/// over the frozen session.
fn expected_state(lines: &[Line], roots: &[String]) -> Value {
    let ids = Names::of(lines);
    let plain = |text: &str| {
        roots
            .iter()
            .fold(text.to_string(), |text, root| text.replace(root.as_str(), "<root>"))
    };
    let mut terminals: Vec<(String, u32, u32, bool)> = Vec::new();
    let mut workspaces: Vec<pb::Workspace> = Vec::new();
    let mut chats: Vec<pb::Chat> = Vec::new();
    let mut entries: HashMap<String, Vec<(String, String, String)>> = HashMap::new();
    let mut streams: HashMap<(u32, u32), String> = HashMap::new();
    let mut bytes: Vec<(String, Vec<u8>, Vec<u8>)> = Vec::new();
    for line in lines {
        match decode_recorded(line) {
            RFrame::Client(pb::ClientMessage {
                body: Some(FromClient::Subscribe(subscribe)),
            }) => {
                streams.insert((line.conn, subscribe.handle), subscribe.stream);
            }
            RFrame::Host(pb::HostMessage {
                body: Some(FromHost::ResumeReset(reset)),
            }) => {
                if let Some(ResetState::Host(pb::HostReset {
                    snapshot: Some(snapshot), ..
                })) = reset.state
                {
                    let removed: Vec<(String, u32, u32, bool)> = terminals.drain(..).filter(|t| t.3).collect();
                    terminals = snapshot
                        .terminals
                        .iter()
                        .map(|t| (t.terminal_id.clone(), t.cols, t.rows, false))
                        .collect();
                    for gone in removed {
                        if !terminals.iter().any(|t| t.0 == gone.0) {
                            terminals.push(gone);
                        }
                    }
                    workspaces = snapshot.workspaces;
                    chats = snapshot.chats;
                }
            }
            RFrame::Host(pb::HostMessage {
                body: Some(FromHost::HostEvent(pb::HostEvent { event: Some(change), .. })),
            }) => match change {
                HostChange::TerminalUpserted(info) => {
                    let entry = (info.terminal_id.clone(), info.cols, info.rows, false);
                    match terminals.iter_mut().find(|t| t.0 == info.terminal_id) {
                        Some(known) => *known = entry,
                        None => terminals.push(entry),
                    }
                }
                HostChange::TerminalRemoved(removed) => {
                    if let Some(known) = terminals.iter_mut().find(|t| t.0 == removed.terminal_id) {
                        known.3 = true;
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
            RFrame::Host(pb::HostMessage {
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
            RFrame::Output(header, payload) => {
                let Some(stream) = streams.get(&(line.conn, u32::from(header.stream))) else {
                    panic!("frame {}: terminal bytes on a handle with no subscribe", line.n)
                };
                let Some(terminal_id) = stream.strip_prefix("term:") else {
                    panic!("frame {}: terminal bytes on {stream}", line.n)
                };
                let index = match bytes.iter().position(|t| t.0 == terminal_id) {
                    Some(index) => index,
                    None => {
                        bytes.push((terminal_id.to_string(), Vec::new(), Vec::new()));
                        bytes.len() - 1
                    }
                };
                let entry = &mut bytes[index];
                if header.flags & FLAG_SNAPSHOT != 0 {
                    entry.1.extend_from_slice(&payload);
                } else {
                    entry.2.extend_from_slice(&payload);
                }
            }
            _ => {}
        }
    }
    let terminals: Vec<Value> = terminals
        .iter()
        .map(|t| {
            json!({
                "terminal_id": ids.name(&t.0),
                "cols": t.1,
                "rows": t.2,
                "state": if t.3 { "removed" } else { "open" },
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
                "terminal_id": ids.name(&t.0),
                "snapshot": digest_of(&t.1),
                "log": digest_of(&t.2),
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

/// The state of a client of protocol 1 of a live run, against the frozen
/// `expected-client.json`. The payload of a terminal frame is volatile (6.3),
/// so only the presence of snapshot and log bytes is compared; all the rest
/// is compared in full.
fn compare_state(live: &Value, frozen: &Value) {
    for key in ["terminals", "workspaces", "chats"] {
        assert_eq!(live[key], frozen[key], "the {key} of a client of protocol 1");
    }
    let live_bytes = live["terminal_bytes"].as_array().expect("the terminal bytes of the run");
    let frozen_bytes = frozen["terminal_bytes"].as_array().expect("the terminal bytes of the recording");
    assert_eq!(live_bytes.len(), frozen_bytes.len(), "the terminals with bytes");
    for (live, frozen) in live_bytes.iter().zip(frozen_bytes) {
        assert_eq!(live["terminal_id"], frozen["terminal_id"], "the terminal with bytes");
        for part in ["snapshot", "log"] {
            let had = frozen[part]["bytes"].as_u64().expect("the recorded byte count") > 0;
            let has = live[part]["bytes"].as_u64().expect("the live byte count") > 0;
            assert_eq!(
                has, had,
                "the terminal {} has {part} bytes where the recording has them",
                live["terminal_id"]
            );
        }
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e709_old_client_to_new_host() {
    let lines = frozen_session().await;
    let run = run_replay().await;

    // `welcome.protocol` is 1, on both connections.
    for (index, live) in [&run.conn1, &run.conn2].iter().enumerate() {
        let protocol = live
            .iter()
            .find_map(|frame| match decode_host(frame) {
                Ok(HostFrame::Message(pb::HostMessage {
                    body: Some(FromHost::Welcome(welcome)),
                })) => Some(welcome.protocol),
                _ => None,
            })
            .unwrap_or_else(|| panic!("connection {} had no welcome", index + 1));
        assert_eq!(protocol, 1, "connection {}: welcome.protocol", index + 1);
    }

    // For each handle, the list of message kinds equals the recorded one.
    for (index, live) in [&run.conn1, &run.conn2].iter().enumerate() {
        let conn = index as u32 + 1;
        let recorded: Vec<Line> = lines.iter().filter(|line| line.conn == conn).cloned().collect();
        let want = with_start_steps_kind(recorded_kinds(&recorded));
        let got = live_kinds(live, &run.closed);
        assert!(
            want.len() >= 5,
            "connection {conn}: the recording holds {} compared frames",
            want.len()
        );
        if conn == 1 {
            for kind in ["hostEvent.chatUpserted", "sessionEvent.itemCompleted"] {
                assert!(want.iter().any(|entry| entry.kind == kind), "the recording holds {kind}");
                assert!(got.iter().any(|entry| entry.kind == kind), "the live run sent {kind}");
            }
        }
        if let Err(error) = compare_kinds(&want, &got) {
            panic!("connection {conn}: {error}");
        }
    }

    // The stored session events equal the recorded ones after normalization.
    let want: Vec<pb::AgentEvent> = with_start_steps(recorded_session_events(&lines, 1).into_iter().map(normalize_event).collect());
    let got: Vec<pb::AgentEvent> = session_events(&run.conn1).into_iter().map(normalize_event).collect();
    assert_eq!(got, want, "the stored session events equal the recorded ones");

    // The host events grow by 1 from the snapshot, on both connections.
    check_host_seq(&run.conn1);
    check_host_seq(&run.conn2);

    // The terminal offsets are contiguous and the output holds `bastion-v1`.
    check_contiguous(&run.all);
    let output = terminal_bytes(&run.all, TERM, false);
    assert!(
        String::from_utf8_lossy(&output).contains("\r\nbastion-v1\r\n"),
        "the terminal output holds bastion-v1 on its own line"
    );
    assert!(!run.map.names.is_empty(), "the replay mapped the host IDs");

    // An old client ends in the state of `expected-client.json`.
    let frozen_text = tokio::fs::read(Path::new(FROZEN).join("expected-client.json"))
        .await
        .expect("the frozen state of a client");
    let frozen: Value = serde_json::from_slice(&frozen_text).expect("the frozen state is JSON");
    let live = expected_state(&run.live, &run.roots);
    compare_state(&live, &frozen);

    // A client of one connection alone ends in the state that the recorded
    // frames of that connection give. The comparison above is taken over both
    // connections, and the snapshot of connection 2 would hide a wrong event
    // of connection 1 (finding 3, mutation 22).
    for conn in [1u32, 2] {
        let recorded: Vec<Line> = lines.iter().filter(|line| line.conn == conn).cloned().collect();
        let live: Vec<Line> = run.live.iter().filter(|line| line.conn == conn).cloned().collect();
        let want = expected_state(&recorded, &[]);
        let got = expected_state(&live, &run.roots);
        compare_state(&got, &want);
    }
}

/// Every host frame of a run, as records (CONTRACTS.md 2.3), must decode with
/// the schema of protocol 1. This test runs its own replay: the two runs are
/// then independent, but each writes every frame of its run, so every host
/// frame of a replay reaches the script (finding 7).
#[tokio::test(flavor = "multi_thread")]
async fn e709_new_host_to_old_client() {
    let run = run_replay().await;
    assert!(run.all.len() >= 20, "the run sent {} host frames", run.all.len());
    let dir = tempfile::Builder::new().prefix("pw-e709-").tempdir().expect("a temp folder");
    let file = dir.path().join("host.records");
    let mut bytes = Vec::new();
    for frame in &run.all {
        encode_record(frame, &mut bytes).expect("a host frame is a record");
    }
    tokio::fs::write(&file, &bytes).await.expect("the records file");

    let schema = Path::new(REPO).join("tests/fixtures/protocol/v1/bastion.proto");
    let script = Path::new(REPO).join("scripts/proto-compat.py");
    let mut command = tokio::process::Command::new("python3");
    command
        .arg(&script)
        .arg("frames")
        .arg("--schema")
        .arg(&schema)
        .arg("--from")
        .arg("host")
        .arg(&file)
        .kill_on_drop(true);
    let output = within("the schema check of proto-compat.py", LIMIT, command.output())
        .await
        .expect("python3 runs");
    assert!(
        output.status.success(),
        "proto-compat.py frames --from host failed:\n{}",
        String::from_utf8_lossy(&output.stderr)
    );
}

#[tokio::test]
async fn e709_the_replay_notices_a_wrong_host() {
    let lines = frozen_session().await;
    let recorded: Vec<Line> = lines.iter().filter(|line| line.conn == 1).cloned().collect();
    let want = recorded_kinds(&recorded);
    assert!(compare_kinds(&want, &want).is_ok(), "the same list passes");

    let mut live = want.clone();
    let index = live
        .iter()
        .position(|entry| entry.kind.starts_with("hostEvent."))
        .expect("the recording holds a host event");
    live[index].kind = "hostEvent.workspaceRemoved".to_string();
    let error = compare_kinds(&want, &live).expect_err("a wrong host is noticed");
    assert!(
        error.contains("hostEvent.workspaceRemoved") && error.contains("frame"),
        "the text names the frame: {error}"
    );
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn e709_a_command_result_is_keyed_by_its_arm_and_command() {
        let message = pb::HostMessage {
            body: Some(FromHost::CommandResult(pb::CommandResult {
                command_id: "c1".into(),
                result: Some(Outcome::Done(pb::Done {})),
            })),
        };
        assert_eq!(key_of(&message), "commandResult.done:c1");
        assert_eq!(describe(&message), "commandResult.done for c1");
    }

    #[test]
    fn e709_an_error_result_names_its_code() {
        let message = pb::HostMessage {
            body: Some(FromHost::CommandResult(pb::CommandResult {
                command_id: "c1".into(),
                result: Some(Outcome::Error(pb::Error {
                    code: pb::ErrorCode::NotFound as i32,
                    ..Default::default()
                })),
            })),
        };
        assert_eq!(key_of(&message), "commandResult.error.not_found:c1");
    }

    #[test]
    fn e709_the_exited_terminal_is_left_out_only_after_close() {
        let message = pb::HostMessage {
            body: Some(FromHost::HostEvent(pb::HostEvent {
                handle: 1,
                seq: 13,
                event: Some(HostChange::TerminalUpserted(pb::TerminalInfo {
                    terminal_id: "t".into(),
                    state: pb::TerminalState::Exited as i32,
                    ..Default::default()
                })),
            })),
        };
        let closed: HashSet<String> = ["t".to_string()].into_iter().collect();
        assert!(host_kind(&message, &closed).is_none(), "after the close it is left out");
        let open: HashSet<String> = HashSet::new();
        let entry = host_kind(&message, &open).expect("before the close it is a frame the recording does not hold");
        assert_eq!(entry.kind, "hostEvent.terminalUpserted.exited");
    }

    #[test]
    fn e709_a_stream_name_is_mapped_by_its_id() {
        let mut map = IdMap::default();
        map.set("recorded", "live");
        assert_eq!(map_stream("term:recorded", &map), "term:live");
        assert_eq!(map_stream("session:recorded", &map), "session:live");
        assert_eq!(map_stream("host", &map), "host");
    }

    #[test]
    fn e709_an_echo_waits_for_the_line_the_command_prints() {
        assert_eq!(output_marker(b"echo bastion-v1\r"), Some("\r\nbastion-v1\r\n".to_string()));
        assert_eq!(
            output_marker(b"echo bastion-v1-again\r"),
            Some("\r\nbastion-v1-again\r\n".to_string())
        );
        assert_eq!(output_marker(b"ls\r"), None);
    }

    #[test]
    fn e709_the_resume_wait_accepts_the_three_kinds() {
        let reset = pb::HostMessage {
            body: Some(FromHost::ResumeReset(pb::ResumeReset {
                handle: 3,
                ..Default::default()
            })),
        };
        let current = pb::HostMessage {
            body: Some(FromHost::ResumeCurrent(pb::ResumeCurrent { handle: 3 })),
        };
        let delta = pb::HostMessage {
            body: Some(FromHost::ResumeDelta(pb::ResumeDelta {
                handle: 3,
                ..Default::default()
            })),
        };
        for message in [&reset, &current, &delta] {
            assert!(is_resume(message), "a resume answer");
            assert_eq!(resume_handle(message), Some(3));
        }
        let welcome = pb::HostMessage {
            body: Some(FromHost::Welcome(pb::Welcome::default())),
        };
        assert!(!is_resume(&welcome));
    }

    /// The copy of the state of a client, over the frozen `session.jsonl`,
    /// gives the frozen `expected-client.json` byte for byte. Without this, a
    /// copy that drifts from the rules would prove nothing.
    #[test]
    fn e709_the_state_copy_matches_the_frozen_files() {
        let text = std::fs::read(Path::new(FROZEN).join("session.jsonl")).expect("the frozen session");
        let lines = parse_session(&String::from_utf8_lossy(&text));
        let rebuilt = serde_json::to_string_pretty(&expected_state(&lines, &[])).expect("JSON") + "\n";
        let frozen = std::fs::read(Path::new(FROZEN).join("expected-client.json")).expect("the frozen state");
        assert_eq!(rebuilt, String::from_utf8_lossy(&frozen), "the state copy matches the frozen files");
    }
}
