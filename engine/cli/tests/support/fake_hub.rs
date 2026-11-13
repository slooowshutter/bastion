//! A fake engine for the tests of `pitwall mcp` (CONTRACTS-4.md 5.5 rule 8).
//!
//! It runs over an in-memory carrier: one end of `UnixStream::pair()` with
//! `pitwall_net::local::split`, the other end goes to `Client::over`. It
//! answers `hello` with `welcome`, each `ping` with `pong`, and each
//! `hub_call` after the delay and with the reply that the test gave for the
//! JSON-RPC method and `id` of its message, in any order. It records what
//! it got, with the time, so a test sees the pings and the order of calls.

use std::collections::HashMap;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use pitwall_core::limits::PING_INTERVAL;
use pitwall_net::carrier::{CarrierRx, CarrierTx};
use pitwall_net::client::{Client, Credentials};
use pitwall_net::local::split;
use pitwall_protocol::PROTOCOL_VERSION;
use pitwall_protocol::message::{ClientFrame, decode_client, encode_host};
use pitwall_protocol::pb;
use pitwall_protocol::pb::client_message::Body as FromClient;
use pitwall_protocol::pb::command::Body;
use pitwall_protocol::pb::command_result::Result as Outcome;
use pitwall_protocol::pb::host_message::Body as FromHost;
use serde_json::Value;
use tokio::net::UnixStream;
use tokio::sync::mpsc;

/// The build string of the fake: the client sends it, the fake gives it back.
const BUILD: &str = "fake-hub-build";

/// What the fake answers to one JSON-RPC method and `id`.
#[derive(Clone)]
struct Answer {
    delay: Duration,
    reply: String,
}

/// The answers that a test gives, for each JSON-RPC method and `id`.
#[derive(Default)]
pub struct Answers {
    by_key: HashMap<(String, String), Answer>,
}

impl Answers {
    pub fn new() -> Answers {
        Answers::default()
    }

    /// The `hub_call` whose message has this `method` and this `id`
    /// (`Value::Null` for a message with no `id`) gets `reply` after
    /// `delay`. An empty `reply` is the answer to a notification.
    pub fn on(mut self, method: &str, id: Value, delay: Duration, reply: &str) -> Answers {
        self.by_key.insert(
            (method.to_string(), id.to_string()),
            Answer {
                delay,
                reply: reply.to_string(),
            },
        );
        self
    }
}

/// One thing that the fake got or did.
#[derive(Debug, Clone)]
pub enum Seen {
    /// A `hub_call`. `method` is empty and `id` is null for a message that
    /// is not a JSON object.
    Call {
        chat_id: String,
        method: String,
        id: Value,
        message: String,
        at: Instant,
    },
    /// The fake sent the result of the `hub_call` of this method and `id`.
    Replied { method: String, id: Value, at: Instant },
    /// A `ping` frame.
    Ping { at: Instant },
    /// Anything else, for people.
    Other { what: String },
}

/// A running fake engine.
pub struct FakeHub {
    seen: Arc<Mutex<Vec<Seen>>>,
}

impl FakeHub {
    /// Starts the fake on one end of a socket pair and gives the client of
    /// the other end, after a good handshake.
    pub async fn start(answers: Answers) -> (FakeHub, Client) {
        let (ours, theirs) = UnixStream::pair().expect("a socket pair");
        let seen = Arc::new(Mutex::new(Vec::new()));
        tokio::spawn(serve(ours, Arc::new(answers), seen.clone()));
        let (rx, tx) = split(theirs);
        let credentials = Credentials {
            device_id: "00000000-0000-4000-8000-000000000001".to_string(),
            token: "fake-device-token".to_string(),
            build: BUILD.to_string(),
        };
        let client = Client::over(rx, tx, &credentials).await.expect("the handshake with the fake hub");
        (FakeHub { seen }, client)
    }

    /// Everything that the fake got or did, in order.
    pub fn seen(&self) -> Vec<Seen> {
        self.seen.lock().expect("the record of the fake").clone()
    }
}

fn record(seen: &Mutex<Vec<Seen>>, item: Seen) {
    seen.lock().expect("the record of the fake").push(item);
}

fn host_frame(body: FromHost) -> Vec<u8> {
    encode_host(&pb::HostMessage { body: Some(body) }).expect("a host frame")
}

/// The JSON-RPC method and `id` of a message.
fn key_of(message: &str) -> (String, Value) {
    match serde_json::from_str::<Value>(message) {
        Ok(Value::Object(object)) => (
            object.get("method").and_then(Value::as_str).unwrap_or_default().to_string(),
            object.get("id").cloned().unwrap_or(Value::Null),
        ),
        _ => (String::new(), Value::Null),
    }
}

async fn serve(stream: UnixStream, answers: Arc<Answers>, seen: Arc<Mutex<Vec<Seen>>>) {
    let (mut rx, mut tx) = split(stream);
    // One writer owns the carrier, so delayed answers never cut a frame.
    let (out, mut out_rx) = mpsc::channel::<Vec<u8>>(64);
    tokio::spawn(async move {
        while let Some(frame) = out_rx.recv().await {
            if tx.send(frame.into()).await.is_err() {
                break;
            }
        }
        tx.close().await;
    });
    let mut welcomed = false;
    while let Ok(Some(frame)) = rx.recv().await {
        let at = Instant::now();
        let message = match decode_client(&frame) {
            Ok(ClientFrame::Message(message)) => message,
            Ok(ClientFrame::Input { .. }) => {
                record(
                    &seen,
                    Seen::Other {
                        what: "terminal input".to_string(),
                    },
                );
                continue;
            }
            Err(error) => {
                record(
                    &seen,
                    Seen::Other {
                        what: format!("a bad frame: {error}"),
                    },
                );
                continue;
            }
        };
        match message.body {
            Some(FromClient::Hello(hello)) if !welcomed => {
                if hello.protocol != PROTOCOL_VERSION || hello.build != BUILD {
                    record(
                        &seen,
                        Seen::Other {
                            what: format!("a wrong hello: {hello:?}"),
                        },
                    );
                    return;
                }
                welcomed = true;
                let welcome = pb::Welcome {
                    host_id: "fake-hub".to_string(),
                    build: hello.build,
                    os: pitwall_core::OS.to_string(),
                    arch: pitwall_core::ARCH.to_string(),
                    limits: Some(pb::Limits {
                        ping_interval_ms: PING_INTERVAL.as_millis() as u32,
                        ..Default::default()
                    }),
                    host_name: "Fake hub".to_string(),
                    protocol: PROTOCOL_VERSION,
                    ..Default::default()
                };
                if out.send(host_frame(FromHost::Welcome(welcome))).await.is_err() {
                    return;
                }
            }
            Some(FromClient::Ping(ping)) => {
                record(&seen, Seen::Ping { at });
                let pong = pb::Pong {
                    nonce: ping.nonce,
                    host_time_ms: 0,
                };
                if out.send(host_frame(FromHost::Pong(pong))).await.is_err() {
                    return;
                }
            }
            Some(FromClient::Command(pb::Command {
                command_id,
                body: Some(Body::HubCall(call)),
            })) => {
                let (method, id) = key_of(&call.message);
                record(
                    &seen,
                    Seen::Call {
                        chat_id: call.chat_id,
                        method: method.clone(),
                        id: id.clone(),
                        message: call.message,
                        at,
                    },
                );
                let answer = answers.by_key.get(&(method.clone(), id.to_string())).cloned();
                let out = out.clone();
                let seen = seen.clone();
                tokio::spawn(async move {
                    let result = match answer {
                        Some(answer) => {
                            tokio::time::sleep(answer.delay).await;
                            Outcome::HubReply(pb::HubReply { reply: answer.reply })
                        }
                        None => Outcome::Error(pb::Error {
                            code: pb::ErrorCode::Internal as i32,
                            message: format!("the fake hub has no answer for the method {method:?} and the id {id}"),
                        }),
                    };
                    record(
                        &seen,
                        Seen::Replied {
                            method,
                            id,
                            at: Instant::now(),
                        },
                    );
                    let result = pb::CommandResult {
                        command_id,
                        result: Some(result),
                    };
                    // The client can be gone already: nobody waits then.
                    let _ = out.send(host_frame(FromHost::CommandResult(result))).await;
                });
            }
            other => record(
                &seen,
                Seen::Other {
                    what: format!("{other:?}"),
                },
            ),
        }
    }
}
