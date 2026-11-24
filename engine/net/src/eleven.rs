//! Card E1101. The socket of ElevenLabs' Agents WebSocket, which the host
//! opens for each part of a talk (CONTRACTS-11.md 3.2 to 3.5), and the JSON
//! messages that a talk reads and writes on it.
//!
//! The socket is `tokio-tungstenite` over the TCP and TLS of `mcp_http`
//! (rustls, the roots of the system). The messages are those that card
//! A1001 checked against ElevenLabs' docs and its clients on 21 Nov 2026:
//! each message of the agent's side is `{"type": "<name>", "<name>_event":
//! {…}}`; the mic chunk is the one message with no `type`.
//!
//! Nothing here logs or puts in an error a frame, an address or a key: the
//! signed address lets anyone talk to the agent until it expires, and the
//! frames hold the talk. Writes go through a task of their own, so a reader
//! of the socket never waits for a write. A socket that is half dead (a
//! write failed, or nothing came for `SILENT_MAX`) reads as lost, so a part
//! never runs on, and bills, with no agent behind it.

use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::Duration;

use base64::Engine as _;
use base64::engine::general_purpose::STANDARD;
use futures_util::stream::SplitStream;
use futures_util::{Sink, SinkExt, StreamExt};
use pitwall_core::limits::TALK_AUDIO_QUEUE;
use serde_json::{Map, Value, json};
use tokio::sync::{mpsc, oneshot};
use tokio::task::JoinHandle;
use tokio::time::Instant;
use tokio_tungstenite::WebSocketStream;
use tokio_tungstenite::tungstenite::protocol::CloseFrame;
use tokio_tungstenite::tungstenite::protocol::frame::coding::CloseCode;
use tokio_tungstenite::tungstenite::{Error as WsError, Message};

use crate::mcp_http::{self, Io};

/// ElevenLabs pings every few seconds. A minute of nothing: the socket is dead.
const SILENT_MAX: Duration = Duration::from_secs(60);

/// The socket could not be opened. `cause` is for the log: it holds no
/// address query, no key and no frame.
#[derive(Debug, thiserror::Error)]
#[error("ElevenLabs could not be reached: {cause}")]
pub struct Unreachable {
    pub cause: String,
}

/// One open socket to the agent.
pub struct Agent {
    incoming: SplitStream<WebSocketStream<Io>>,
    outgoing: mpsc::UnboundedSender<Out>,
    /// The pieces of the mic that wait for the writer.
    audio: Arc<AtomicUsize>,
    writer: JoinHandle<()>,
    /// Why a write failed. `None` once the writer ended with no failure.
    write_failed: Option<oneshot::Receiver<String>>,
    /// When the last frame came. It outlives a `next` that is cancelled.
    heard_at: Instant,
    /// `SILENT_MAX`; a test sets it short.
    silent_max: Duration,
}

/// Sends to the agent from another task than the reader. Never waits.
#[derive(Clone)]
pub struct AgentSender {
    outgoing: mpsc::UnboundedSender<Out>,
}

impl AgentSender {
    pub fn send(&self, message: ToAgent<'_>) {
        // A socket that is gone shows on the reading side.
        let _ = self.outgoing.send(Out::Text(message.json()));
    }
}

/// What the writer task sends.
enum Out {
    Text(String),
    /// A piece of the mic: counted in `Agent::audio`.
    Audio(String),
    /// A normal close (1000), the last.
    Close,
}

/// What came on the socket.
#[derive(Debug, PartialEq)]
pub enum Received {
    Message(FromAgent),
    /// ElevenLabs closed with a normal close (1000), also after `end_call`.
    Closed,
    /// ElevenLabs closed with another code and its reason, for example
    /// 3000 "The AI agent you are trying to reach is not available." when
    /// the credits ran out (CONTRACTS-11.md 3.2). A close reason is at most
    /// 123 bytes and holds no frame of the talk.
    Refused {
        code: u16,
        reason: String,
    },
    /// The socket ended any other way, or a frame was not JSON. Why, for
    /// the log: it holds no frame.
    Lost(String),
}

/// One message of the agent's side (CONTRACTS-11.md 3.3).
#[derive(PartialEq)]
pub enum FromAgent {
    /// `conversation_initiation_metadata`. A format that is missing is
    /// `pcm_16000`, as the official clients take it.
    Started {
        conversation_id: String,
        agent_output: String,
        user_input: String,
    },
    /// `audio`: a piece of the agent's speech, decoded.
    Audio { event_id: u64, pcm: Vec<u8> },
    /// `interruption`: the owner spoke over the agent.
    Interruption { event_id: u64 },
    /// `user_transcript`: what the owner said, once his turn is final.
    UserTranscript(String),
    /// `agent_response`: what the agent says in one turn.
    AgentResponse(String),
    /// `agent_response_correction`: the owner cut the agent off.
    Correction { original: String, corrected: String },
    /// `ping`: answered at once with `pong`.
    Ping { event_id: u64 },
    /// `client_tool_call`: answered with `client_tool_result`.
    ToolCall {
        call_id: String,
        name: String,
        parameters: Map<String, Value>,
    },
    /// Any other type, or one of these with a field missing: ignored.
    Other,
}

/// Only the kind: the fields hold the talk.
impl std::fmt::Debug for FromAgent {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        let kind = match self {
            FromAgent::Started { .. } => "Started",
            FromAgent::Audio { .. } => "Audio",
            FromAgent::Interruption { .. } => "Interruption",
            FromAgent::UserTranscript(_) => "UserTranscript",
            FromAgent::AgentResponse(_) => "AgentResponse",
            FromAgent::Correction { .. } => "Correction",
            FromAgent::Ping { .. } => "Ping",
            FromAgent::ToolCall { .. } => "ToolCall",
            FromAgent::Other => "Other",
        };
        f.write_str(kind)
    }
}

/// One message of the host's side, but the mic (`Agent::audio`).
pub enum ToAgent<'a> {
    /// The first message (3.2 step 5): the voice of the stored settings,
    /// and the two dynamic variables of `deploy/voice-agent/agent.json`
    /// (card EV2). ElevenLabs puts them in the agent's first line and in its
    /// prompt; a variable needs no override that the agent allows, which
    /// `first_message` did not get on 22 Nov (CONTRACTS-11.md 3.7).
    Start {
        voice_id: &'a str,
        /// `{{opening}}`: the agent's first line.
        opening: &'a str,
        /// `{{resume}}`: the earlier talk on a resume, empty on a first part.
        resume: &'a str,
    },
    Pong {
        event_id: u64,
    },
    ToolResult {
        call_id: &'a str,
        result: &'a str,
        is_error: bool,
    },
    /// What the agent gets as context and does not answer (3.7). Since
    /// card EV2 a resume gives the earlier talk in `Start`, from the start.
    Context(&'a str),
}

impl ToAgent<'_> {
    /// The text frame of this message.
    pub fn json(&self) -> String {
        match self {
            ToAgent::Start { voice_id, opening, resume } => json!({
                "type": "conversation_initiation_client_data",
                "conversation_config_override": {"tts": {"voice_id": voice_id}},
                "dynamic_variables": {"opening": opening, "resume": resume},
            }),
            ToAgent::Pong { event_id } => json!({"type": "pong", "event_id": event_id}),
            ToAgent::ToolResult { call_id, result, is_error } => {
                json!({"type": "client_tool_result", "tool_call_id": call_id, "result": result, "is_error": is_error})
            }
            ToAgent::Context(text) => json!({"type": "contextual_update", "text": text}),
        }
        .to_string()
    }
}

/// Opens the socket of `signed_url` (`wss://`, or `ws://` on this Mac when
/// `loopback`: a test), within `wait` for the connect and again for the
/// handshake.
pub async fn connect(signed_url: &str, loopback: bool, wait: Duration) -> Result<Agent, Unreachable> {
    let unreachable = |cause: String| Unreachable { cause };
    // `mcp_http` knows the URL rule and the TLS of `https` and `http`.
    let as_http = match (signed_url.strip_prefix("wss://"), signed_url.strip_prefix("ws://")) {
        (Some(rest), _) => format!("https://{rest}"),
        (None, Some(rest)) => format!("http://{rest}"),
        (None, None) => return Err(unreachable("the signed address is not a WebSocket address".to_string())),
    };
    // `HttpError` holds the origin and the path, never the query.
    let io = mcp_http::open_stream(&as_http, loopback, wait)
        .await
        .map_err(|error| unreachable(format!("{error:?}")))?;
    let (socket, _) = match tokio::time::timeout(wait, tokio_tungstenite::client_async(signed_url, io)).await {
        Err(_) => return Err(unreachable("the WebSocket handshake took too long".to_string())),
        Ok(Err(error)) => return Err(unreachable(ws_cause(&error))),
        Ok(Ok(opened)) => opened,
    };
    let (sink, incoming) = socket.split();
    let (outgoing, queue) = mpsc::unbounded_channel();
    let audio = Arc::new(AtomicUsize::new(0));
    let (failed, write_failed) = oneshot::channel();
    let writer = tokio::spawn(write(sink, queue, audio.clone(), failed));
    Ok(Agent {
        incoming,
        outgoing,
        audio,
        writer,
        write_failed: Some(write_failed),
        heard_at: Instant::now(),
        silent_max: SILENT_MAX,
    })
}

/// What `Agent::next` waited for.
enum Step {
    Frame(Option<Result<Message, WsError>>),
    /// `SILENT_MAX` with no frame.
    Silent,
    /// The writer ended: why a write failed, or `Err` when it ended well.
    WriterEnded(Result<String, oneshot::error::RecvError>),
}

impl Agent {
    /// The next message of the agent, or the end of the socket. Frames that
    /// are no message (a WebSocket ping) are passed over. A failed write,
    /// or `SILENT_MAX` with no frame, is a lost socket. Cancel-safe.
    pub async fn next(&mut self) -> Received {
        loop {
            let (incoming, write_failed) = (&mut self.incoming, &mut self.write_failed);
            let step = tokio::select! {
                frame = tokio::time::timeout_at(self.heard_at + self.silent_max, incoming.next()) => {
                    frame.map_or(Step::Silent, Step::Frame)
                }
                ended = async {
                    match write_failed.as_mut() {
                        Some(failed) => failed.await,
                        None => std::future::pending().await,
                    }
                } => Step::WriterEnded(ended),
            };
            let frame = match step {
                Step::Silent => return Received::Lost(format!("no frame for {:?}", self.silent_max)),
                Step::WriterEnded(Ok(cause)) => return Received::Lost(format!("a write failed: {cause}")),
                Step::WriterEnded(Err(_)) => {
                    self.write_failed = None;
                    continue;
                }
                Step::Frame(None) => return Received::Lost("the socket ended with no close".to_string()),
                Step::Frame(Some(Err(error))) => return Received::Lost(ws_cause(&error)),
                Step::Frame(Some(Ok(frame))) => frame,
            };
            self.heard_at = Instant::now();
            let parsed = match &frame {
                Message::Text(text) => serde_json::from_slice::<Value>(text.as_bytes()),
                Message::Binary(bytes) => serde_json::from_slice::<Value>(bytes),
                Message::Close(close) => return closed(close.as_ref()),
                _ => continue,
            };
            return match parsed {
                Ok(value) => Received::Message(FromAgent::of(&value)),
                Err(_) => Received::Lost("a frame that is not JSON".to_string()),
            };
        }
    }

    /// Sends a message. Never waits: the writer task sends it.
    pub fn send(&self, message: ToAgent<'_>) {
        self.sender().send(message);
    }

    /// A sender for another task, in the same order as `send`.
    pub fn sender(&self) -> AgentSender {
        AgentSender {
            outgoing: self.outgoing.clone(),
        }
    }

    /// Sends a piece of the mic as `{"user_audio_chunk": "<base64>"}`.
    /// Never waits. False: `TALK_AUDIO_QUEUE` pieces wait for the socket
    /// already, and this one is dropped.
    pub fn audio(&self, pcm: &[u8]) -> bool {
        if self.audio.fetch_add(1, Ordering::AcqRel) >= TALK_AUDIO_QUEUE {
            self.audio.fetch_sub(1, Ordering::AcqRel);
            return false;
        }
        let chunk = json!({"user_audio_chunk": STANDARD.encode(pcm)}).to_string();
        if self.outgoing.send(Out::Audio(chunk)).is_err() {
            self.audio.fetch_sub(1, Ordering::AcqRel);
        }
        true
    }

    /// A normal close (1000) after what waits, within `wait`; then the
    /// socket is gone.
    pub async fn close(mut self, wait: Duration) {
        let _ = self.outgoing.send(Out::Close);
        if tokio::time::timeout(wait, &mut self.writer).await.is_err() {
            self.writer.abort();
            tracing::warn!(?wait, "the socket of ElevenLabs did not close in time, it is cut");
        }
    }
}

/// Sends what the agent gets, in order, until a close or a failed write.
/// A failed write before the close says why through `failed`, which the
/// reader turns into a lost socket.
async fn write<S>(mut sink: S, mut queue: mpsc::UnboundedReceiver<Out>, audio: Arc<AtomicUsize>, failed: oneshot::Sender<String>)
where
    S: Sink<Message, Error = WsError> + Unpin,
{
    while let Some(out) = queue.recv().await {
        let (message, last) = match out {
            Out::Text(text) => (Message::text(text), false),
            Out::Audio(text) => {
                audio.fetch_sub(1, Ordering::AcqRel);
                (Message::text(text), false)
            }
            Out::Close => {
                let frame = CloseFrame {
                    code: CloseCode::Normal,
                    reason: "".into(),
                };
                (Message::Close(Some(frame)), true)
            }
        };
        if let Err(error) = sink.send(message).await {
            // The close after ElevenLabs closed fails too: nothing is lost then.
            if !last {
                let _ = failed.send(ws_cause(&error));
            }
            return;
        }
        if last {
            return;
        }
    }
}

/// A close frame of ElevenLabs: 1000 is its normal close, any other code a
/// refusal, with the code and the reason that it gave.
fn closed(close: Option<&CloseFrame>) -> Received {
    match close {
        Some(frame) if frame.code == CloseCode::Normal => Received::Closed,
        Some(frame) => Received::Refused {
            code: u16::from(frame.code),
            reason: frame.reason.as_str().trim().to_string(),
        },
        None => Received::Lost("closed with no code".to_string()),
    }
}

/// The cause of a socket error for the log. An HTTP refusal of the
/// handshake gives its status only, never its body or the address.
fn ws_cause(error: &WsError) -> String {
    match error {
        WsError::Http(response) => format!("the handshake was refused with HTTP {}", response.status().as_u16()),
        other => other.to_string(),
    }
}

impl FromAgent {
    /// One JSON message of ElevenLabs.
    pub fn of(message: &Value) -> FromAgent {
        let event = |key: &str| message.get(key).and_then(Value::as_object);
        let text = |event: &Map<String, Value>, key: &str| event.get(key).and_then(Value::as_str).map(str::to_string);
        let parsed = match message.get("type").and_then(Value::as_str) {
            Some("conversation_initiation_metadata") => event("conversation_initiation_metadata_event").map(|event| {
                let format = |key: &str| text(event, key).unwrap_or_else(|| "pcm_16000".to_string());
                FromAgent::Started {
                    conversation_id: text(event, "conversation_id").unwrap_or_default(),
                    agent_output: format("agent_output_audio_format"),
                    user_input: format("user_input_audio_format"),
                }
            }),
            Some("audio") => event("audio_event").and_then(|event| {
                let pcm = STANDARD.decode(text(event, "audio_base_64")?).ok()?;
                Some(FromAgent::Audio {
                    event_id: number(event.get("event_id")),
                    pcm,
                })
            }),
            Some("interruption") => event("interruption_event").map(|event| FromAgent::Interruption {
                event_id: number(event.get("event_id")),
            }),
            Some("user_transcript") => event("user_transcription_event")
                .and_then(|event| text(event, "user_transcript"))
                .map(FromAgent::UserTranscript),
            Some("agent_response") => event("agent_response_event")
                .and_then(|event| text(event, "agent_response"))
                .map(FromAgent::AgentResponse),
            Some("agent_response_correction") => event("agent_response_correction_event").and_then(|event| {
                Some(FromAgent::Correction {
                    original: text(event, "original_agent_response")?,
                    corrected: text(event, "corrected_agent_response")?,
                })
            }),
            Some("ping") => event("ping_event").map(|event| FromAgent::Ping {
                event_id: number(event.get("event_id")),
            }),
            Some("client_tool_call") => event("client_tool_call").and_then(|event| {
                Some(FromAgent::ToolCall {
                    call_id: text(event, "tool_call_id")?,
                    name: text(event, "tool_name")?,
                    parameters: event.get("parameters").and_then(Value::as_object).cloned().unwrap_or_default(),
                })
            }),
            _ => None,
        };
        parsed.unwrap_or(FromAgent::Other)
    }
}

/// An `event_id`: a number, or a number in a text; else 0.
fn number(value: Option<&Value>) -> u64 {
    match value {
        Some(Value::Number(number)) => number.as_u64().unwrap_or(0),
        Some(Value::String(text)) => text.parse().unwrap_or(0),
        _ => 0,
    }
}

#[cfg(test)]
mod tests {
    use tokio::net::TcpListener;
    use tokio_tungstenite::tungstenite::protocol::frame::coding::CloseCode;

    use super::*;

    const WAIT: Duration = Duration::from_secs(10);

    #[test]
    fn e1101_each_message_of_the_agent_is_read() {
        let of = |text: &str| FromAgent::of(&serde_json::from_str(text).expect("JSON"));
        assert_eq!(
            of(
                r#"{"type":"conversation_initiation_metadata","conversation_initiation_metadata_event":{"conversation_id":"conv_1","agent_output_audio_format":"pcm_16000","user_input_audio_format":"pcm_44100"}}"#
            ),
            FromAgent::Started {
                conversation_id: "conv_1".into(),
                agent_output: "pcm_16000".into(),
                user_input: "pcm_44100".into()
            }
        );
        assert_eq!(
            of(r#"{"type":"conversation_initiation_metadata","conversation_initiation_metadata_event":{}}"#),
            FromAgent::Started {
                conversation_id: String::new(),
                agent_output: "pcm_16000".into(),
                user_input: "pcm_16000".into()
            }
        );
        assert_eq!(
            of(r#"{"type":"audio","audio_event":{"audio_base_64":"AAEC","event_id":7}}"#),
            FromAgent::Audio {
                event_id: 7,
                pcm: vec![0, 1, 2]
            }
        );
        assert_eq!(of(r#"{"type":"audio","audio_event":{"audio_base_64":"!!"}}"#), FromAgent::Other);
        assert_eq!(
            of(r#"{"type":"interruption","interruption_event":{"event_id":"9"}}"#),
            FromAgent::Interruption { event_id: 9 }
        );
        assert_eq!(
            of(r#"{"type":"user_transcript","user_transcription_event":{"user_transcript":"a test line"}}"#),
            FromAgent::UserTranscript("a test line".into())
        );
        assert_eq!(
            of(r#"{"type":"agent_response","agent_response_event":{"agent_response":"a test answer"}}"#),
            FromAgent::AgentResponse("a test answer".into())
        );
        assert_eq!(
            of(
                r#"{"type":"agent_response_correction","agent_response_correction_event":{"original_agent_response":"a b","corrected_agent_response":"a"}}"#
            ),
            FromAgent::Correction {
                original: "a b".into(),
                corrected: "a".into()
            }
        );
        assert_eq!(
            of(r#"{"type":"ping","ping_event":{"event_id":3,"ping_ms":40}}"#),
            FromAgent::Ping { event_id: 3 }
        );
        let call = of(
            r#"{"type":"client_tool_call","client_tool_call":{"tool_name":"find_ideas","tool_call_id":"call_1","parameters":{"query":"walk"}}}"#,
        );
        let FromAgent::ToolCall { call_id, name, parameters } = call else {
            panic!("a tool call: {call:?}");
        };
        assert_eq!(
            (call_id.as_str(), name.as_str(), &parameters["query"]),
            ("call_1", "find_ideas", &json!("walk"))
        );
        assert_eq!(of(r#"{"type":"vad_score","vad_score_event":{"vad_score":0.5}}"#), FromAgent::Other);
        assert_eq!(of(r#"[1, 2]"#), FromAgent::Other);
        assert_eq!(format!("{:?}", FromAgent::UserTranscript("a secret".into())), "UserTranscript");
    }

    #[test]
    fn e1101_each_message_of_the_host_is_written() {
        let value = |message: ToAgent<'_>| serde_json::from_str::<Value>(&message.json()).expect("JSON");
        assert_eq!(
            value(ToAgent::Start {
                voice_id: "voice_a",
                opening: "Hi.",
                resume: ""
            }),
            json!({
                "type": "conversation_initiation_client_data",
                "conversation_config_override": {"tts": {"voice_id": "voice_a"}},
                "dynamic_variables": {"opening": "Hi.", "resume": ""}
            })
        );
        assert_eq!(value(ToAgent::Pong { event_id: 4 }), json!({"type": "pong", "event_id": 4}));
        assert_eq!(
            value(ToAgent::ToolResult {
                call_id: "c",
                result: "Saved.",
                is_error: false
            }),
            json!({"type": "client_tool_result", "tool_call_id": "c", "result": "Saved.", "is_error": false})
        );
        assert_eq!(value(ToAgent::Context("x")), json!({"type": "contextual_update", "text": "x"}));
    }

    /// A socket of a test server on this Mac: what it reads, and its close.
    #[tokio::test]
    async fn e1101_the_socket_sends_reads_and_closes() {
        let listener = TcpListener::bind("127.0.0.1:0").await.expect("bind");
        let port = listener.local_addr().expect("address").port();
        let server = tokio::spawn(async move {
            let (tcp, _) = listener.accept().await.expect("accept");
            let mut socket = tokio_tungstenite::accept_async(tcp).await.expect("handshake");
            let mut seen = Vec::new();
            for _ in 0..2 {
                match socket.next().await {
                    Some(Ok(Message::Text(text))) => seen.push(serde_json::from_str::<Value>(text.as_str()).expect("JSON")),
                    other => panic!("{other:?}"),
                }
            }
            socket
                .send(Message::text(r#"{"type":"ping","ping_event":{"event_id":1}}"#))
                .await
                .expect("send");
            socket.send(Message::text("not json")).await.expect("send");
            // The host's own close.
            let close = socket.next().await;
            (seen, close)
        });
        let address = format!("ws://127.0.0.1:{port}/v1/convai/conversation?agent_id=a&conversation_signature=s");
        let mut agent = connect(&address, true, WAIT).await.expect("open");
        agent.send(ToAgent::Start {
            voice_id: "v",
            opening: "Hi.",
            resume: "",
        });
        assert!(agent.audio(&[1, 2, 3]));
        assert_eq!(agent.next().await, Received::Message(FromAgent::Ping { event_id: 1 }));
        assert_eq!(agent.next().await, Received::Lost("a frame that is not JSON".into()));
        agent.close(WAIT).await;
        let (seen, close) = server.await.expect("the server");
        assert_eq!(seen[0]["type"], "conversation_initiation_client_data");
        assert_eq!(seen[1], json!({"user_audio_chunk": "AQID"}));
        match close {
            Some(Ok(Message::Close(Some(frame)))) => assert_eq!(frame.code, CloseCode::Normal),
            other => panic!("a normal close: {other:?}"),
        }

        // A `ws://` address is for a test on this Mac only.
        let refused = connect(&address, false, WAIT).await.err().expect("refused");
        assert!(!refused.cause.contains("conversation_signature"), "{refused}");
        let refused = connect("https://example.test/x", true, WAIT).await.err().expect("refused");
        assert!(refused.cause.contains("not a WebSocket"));
    }

    /// A server that answers the handshake and then says nothing, and the
    /// agent's socket to it.
    async fn silent_agent() -> (Agent, tokio::task::JoinHandle<()>) {
        let listener = TcpListener::bind("127.0.0.1:0").await.expect("bind");
        let port = listener.local_addr().expect("address").port();
        let server = tokio::spawn(async move {
            let (tcp, _) = listener.accept().await.expect("accept");
            let mut socket = tokio_tungstenite::accept_async(tcp).await.expect("handshake");
            // One ping after a while, then nothing until the client goes.
            tokio::time::sleep(Duration::from_millis(150)).await;
            let _ = socket.send(Message::text(r#"{"type":"ping","ping_event":{"event_id":2}}"#)).await;
            while socket.next().await.is_some() {}
        });
        let address = format!("ws://127.0.0.1:{port}/v1/convai/conversation");
        (connect(&address, true, WAIT).await.expect("open"), server)
    }

    #[tokio::test]
    async fn e1101_a_silent_socket_is_lost() {
        let (mut agent, _server) = silent_agent().await;
        agent.silent_max = Duration::from_millis(400);
        let started = Instant::now();
        assert_eq!(agent.next().await, Received::Message(FromAgent::Ping { event_id: 2 }));
        // A `next` that is cancelled does not move the time of the last frame.
        let cancelled = tokio::time::timeout(Duration::from_millis(100), agent.next()).await;
        assert!(cancelled.is_err());
        match agent.next().await {
            Received::Lost(cause) => assert!(cause.starts_with("no frame for"), "{cause}"),
            other => panic!("lost: {other:?}"),
        }
        // Counted from the ping, not from the open (400 ms).
        let waited = started.elapsed();
        assert!(
            waited >= Duration::from_millis(500) && waited < Duration::from_secs(5),
            "{waited:?}"
        );
    }

    #[tokio::test]
    async fn e1101_a_failed_write_loses_the_socket() {
        // The writer: a write that fails says why, and the writer ends.
        let failing = Box::pin(futures_util::sink::unfold((), |(), _message: Message| async {
            Err::<(), WsError>(WsError::ConnectionClosed)
        }));
        let (queue, taken) = mpsc::unbounded_channel();
        let (failed, write_failed) = oneshot::channel();
        queue.send(Out::Text("{}".into())).expect("queued");
        write(failing, taken, Arc::new(AtomicUsize::new(0)), failed).await;
        let cause = write_failed.await.expect("a cause");
        assert!(cause.contains("closed"), "{cause}");

        // The reader: that cause ends the socket at once, a quiet writer end does not.
        let (mut agent, _server) = silent_agent().await;
        let (quiet, ended_well) = oneshot::channel::<String>();
        drop(quiet);
        agent.write_failed = Some(ended_well);
        assert_eq!(agent.next().await, Received::Message(FromAgent::Ping { event_id: 2 }));
        let (failed, write_failed) = oneshot::channel();
        agent.write_failed = Some(write_failed);
        failed.send("broken pipe".into()).expect("sent");
        assert_eq!(agent.next().await, Received::Lost("a write failed: broken pipe".into()));
    }

    #[test]
    fn e1101_a_close_of_the_agent_is_normal_only_with_1000() {
        let frame = |code: CloseCode| CloseFrame {
            code,
            reason: "why".into(),
        };
        assert_eq!(closed(Some(&frame(CloseCode::Normal))), Received::Closed);
        assert_eq!(
            closed(Some(&frame(CloseCode::Policy))),
            Received::Refused {
                code: 1008,
                reason: "why".into()
            }
        );
        assert!(matches!(closed(None), Received::Lost(_)));
    }
}
