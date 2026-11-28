//! Cards E7 and E8 (lead). A client of the protocol in Rust. The `bastion`
//! tool and the conformance tests use it. The Mac app has its own in Swift.

use std::collections::VecDeque;
use std::path::Path;

use bastion_core::limits;
use bastion_protocol::frame::{self, FLAG_INPUT, TerminalHeader};
use bastion_protocol::ids::{StreamName, new_id};
use bastion_protocol::message::{HostFrame, decode_host, encode_client};
use bastion_protocol::pb::client_message::Body as FromClient;
use bastion_protocol::pb::host_message::Body as FromHost;
use bastion_protocol::pb::{self};
use bastion_protocol::{PROTOCOL_VERSION, PROTOCOL_VERSION_MIN};
use bytes::Bytes;
use futures_util::{SinkExt, StreamExt};
use tokio::sync::mpsc;
use tokio_tungstenite::tungstenite::Message;

use crate::carrier::{CarrierError, CarrierRx, CarrierTx};
use crate::local;

/// What `hello` needs.
#[derive(Debug, Clone)]
pub struct Credentials {
    pub device_id: String,
    pub token: String,
    pub build: String,
}

#[derive(Debug, thiserror::Error)]
pub enum ClientError {
    #[error(transparent)]
    Carrier(#[from] CarrierError),
    /// The host answered `hello` with `reject`. For `UPDATE_REQUIRED` from a
    /// host of protocol 2 or later, `protocol_min` and `protocol_max` of the
    /// reject are the range of the host (0 from a host of protocol 1).
    #[error("the host refused the connection: {0:?}")]
    Rejected(pb::Reject),
    #[error("the host broke the protocol: {0}")]
    Protocol(String),
    #[error("the connection closed")]
    Closed,
}

/// One thing that a host sent.
// As for `HostFrame`: it lives for one step, so no box.
#[allow(clippy::large_enum_variant)]
#[derive(Debug, PartialEq)]
pub enum Incoming {
    Message(pb::HostMessage),
    /// A terminal frame, `FLAG_SNAPSHOT` or plain output.
    Output {
        header: TerminalHeader,
        payload: Vec<u8>,
    },
}

/// A connection after a good handshake.
pub struct Client {
    welcome: pb::Welcome,
    incoming: mpsc::Receiver<Result<Bytes, CarrierError>>,
    outgoing: mpsc::Sender<Bytes>,
    /// What arrived while `command` or `ping` waited for its answer.
    kept: VecDeque<Incoming>,
}

impl Client {
    /// Connects to the local socket of an engine and does the handshake.
    pub async fn connect_local(socket: &Path, credentials: &Credentials) -> Result<Client, ClientError> {
        let (rx, tx) = local::connect(socket).await.map_err(CarrierError::Io)?;
        Client::over(rx, tx, credentials).await
    }

    /// Connects to `ws://<host>:<port>/v1/socket` and does the handshake.
    pub async fn connect_ws(url: &str, credentials: &Credentials) -> Result<Client, ClientError> {
        let (rx, tx) = dial_ws(url).await?;
        Client::over(rx, tx, credentials).await
    }

    /// Does the handshake on a carrier that is open.
    pub async fn over<R: CarrierRx, T: CarrierTx>(rx: R, tx: T, credentials: &Credentials) -> Result<Client, ClientError> {
        let (incoming, outgoing) = pump(rx, tx);
        let mut client = Client {
            welcome: pb::Welcome::default(),
            incoming,
            outgoing,
            kept: VecDeque::new(),
        };
        client
            .send(FromClient::Hello(pb::Hello {
                protocol: PROTOCOL_VERSION,
                protocol_min: PROTOCOL_VERSION_MIN,
                build: credentials.build.clone(),
                device_id: credentials.device_id.clone(),
                token: credentials.token.clone(),
                session_id: new_id(),
                resume: Vec::new(),
                client_nonce: Vec::new(),
                // This client answers no `speed_probe` (CONTRACTS-8.md 20.3).
                echoes: false,
            }))
            .await?;
        let first = tokio::time::timeout(limits::HANDSHAKE_TIMEOUT, client.read())
            .await
            .map_err(|_| ClientError::Protocol("no answer to hello in time".to_string()))??;
        match first {
            Some(Incoming::Message(pb::HostMessage {
                body: Some(FromHost::Welcome(welcome)),
            })) => {
                // A version that this client does not speak is a bad
                // handshake (CONTRACTS-7.md 2.2, the client, rule 1).
                if !(PROTOCOL_VERSION_MIN..=PROTOCOL_VERSION).contains(&welcome.protocol) {
                    return Err(ClientError::Protocol(format!(
                        "the host chose protocol {}, this client speaks {PROTOCOL_VERSION_MIN} to {PROTOCOL_VERSION}",
                        welcome.protocol
                    )));
                }
                client.welcome = welcome;
                Ok(client)
            }
            Some(Incoming::Message(pb::HostMessage {
                body: Some(FromHost::Reject(reject)),
            })) => Err(ClientError::Rejected(reject)),
            Some(other) => Err(ClientError::Protocol(format!("the answer to hello was {other:?}"))),
            None => Err(ClientError::Closed),
        }
    }

    /// The `welcome` of the host. Its `protocol` is the version of this
    /// connection for its whole life.
    pub fn welcome(&self) -> &pb::Welcome {
        &self.welcome
    }

    /// Sends a command with a new ID and waits for its result. Everything
    /// else that arrives in between is kept for `next`.
    pub async fn command(&mut self, body: pb::command::Body) -> Result<pb::CommandResult, ClientError> {
        let command_id = new_id();
        self.send(FromClient::Command(pb::Command {
            command_id: command_id.clone(),
            body: Some(body),
        }))
        .await?;
        loop {
            // The host closes a client that sends nothing for `PING_TIMEOUT`,
            // and a command can take longer than that (a clone, an archive):
            // a ping goes out each `PING_INTERVAL` of the wait.
            let read = match tokio::time::timeout(limits::PING_INTERVAL, self.read()).await {
                Ok(read) => read,
                Err(_) => {
                    let nonce = rand::random::<u64>();
                    self.send(FromClient::Ping(pb::Ping { nonce })).await?;
                    continue;
                }
            };
            match read?.ok_or(ClientError::Closed)? {
                Incoming::Message(pb::HostMessage {
                    body: Some(FromHost::CommandResult(result)),
                }) if result.command_id == command_id => {
                    return Ok(result);
                }
                // The answer to a ping of this wait: nobody waits for it.
                Incoming::Message(pb::HostMessage {
                    body: Some(FromHost::Pong(_)),
                }) => {}
                other => self.kept.push_back(other),
            }
        }
    }

    /// Sends `subscribe`. The answer comes through `next`.
    pub async fn subscribe(&mut self, handle: u16, stream: &StreamName, position: Option<pb::Position>) -> Result<(), ClientError> {
        self.send(FromClient::Subscribe(pb::Subscribe {
            handle: u32::from(handle),
            stream: stream.to_string(),
            position,
        }))
        .await
    }

    /// Sends `unsubscribe`.
    pub async fn unsubscribe(&mut self, handle: u16) -> Result<(), ClientError> {
        self.send(FromClient::Unsubscribe(pb::Unsubscribe { handle: u32::from(handle) }))
            .await
    }

    /// Sends input for a terminal stream, in frames of at most
    /// `MAX_TERMINAL_PAYLOAD` bytes.
    pub async fn input(&mut self, handle: u16, epoch: u32, bytes: &[u8]) -> Result<(), ClientError> {
        for chunk in bytes.chunks(frame::MAX_TERMINAL_PAYLOAD) {
            let mut out = Vec::with_capacity(frame::HEADER_LEN + chunk.len());
            frame::encode_terminal(
                TerminalHeader {
                    flags: FLAG_INPUT,
                    stream: handle,
                    epoch,
                    offset: 0,
                },
                chunk,
                &mut out,
            )
            .map_err(|e| ClientError::Protocol(e.to_string()))?;
            self.send_frame(out).await?;
        }
        Ok(())
    }

    /// Sends a ping and waits for its pong. Everything else that arrives in
    /// between is kept for `next`.
    pub async fn ping(&mut self) -> Result<pb::Pong, ClientError> {
        let nonce = rand::random::<u64>();
        self.send(FromClient::Ping(pb::Ping { nonce })).await?;
        loop {
            match self.read().await?.ok_or(ClientError::Closed)? {
                Incoming::Message(pb::HostMessage {
                    body: Some(FromHost::Pong(pong)),
                }) if pong.nonce == nonce => return Ok(pong),
                other => self.kept.push_back(other),
            }
        }
    }

    /// The next thing from the host. `Ok(None)`: the host closed.
    pub async fn next(&mut self) -> Result<Option<Incoming>, ClientError> {
        match self.kept.pop_front() {
            Some(kept) => Ok(Some(kept)),
            None => self.read().await,
        }
    }

    /// Sends any frame as it is. For tests that send a bad one.
    pub async fn send_frame(&mut self, frame: Vec<u8>) -> Result<(), ClientError> {
        self.outgoing.send(Bytes::from(frame)).await.map_err(|_| ClientError::Closed)
    }

    /// Closes the connection.
    pub async fn close(self) {
        // Dropping the queue ends the writer task, which closes the carrier.
        drop(self.outgoing);
    }

    async fn send(&mut self, body: FromClient) -> Result<(), ClientError> {
        let frame = encode_client(&pb::ClientMessage { body: Some(body) }).map_err(|e| ClientError::Protocol(e.to_string()))?;
        self.send_frame(frame).await
    }

    async fn read(&mut self) -> Result<Option<Incoming>, ClientError> {
        let Some(frame) = self.incoming.recv().await else {
            return Ok(None);
        };
        match decode_host(&frame?).map_err(|e| ClientError::Protocol(e.to_string()))? {
            HostFrame::Message(message) => Ok(Some(Incoming::Message(message))),
            HostFrame::Output { header, payload } => Ok(Some(Incoming::Output {
                header,
                payload: payload.to_vec(),
            })),
        }
    }
}

/// Runs a carrier in two tasks, so that `Client` needs no type parameter.
fn pump<R: CarrierRx, T: CarrierTx>(mut rx: R, mut tx: T) -> (mpsc::Receiver<Result<Bytes, CarrierError>>, mpsc::Sender<Bytes>) {
    let (in_tx, in_rx) = mpsc::channel(64);
    let (out_tx, mut out_rx) = mpsc::channel::<Bytes>(64);
    tokio::spawn(async move {
        loop {
            let item = match rx.recv().await {
                Ok(Some(frame)) => Ok(frame),
                Ok(None) => break,
                Err(error) => Err(error),
            };
            let failed = item.is_err();
            if in_tx.send(item).await.is_err() || failed {
                break;
            }
        }
    });
    tokio::spawn(async move {
        while let Some(frame) = out_rx.recv().await {
            if tx.send(frame).await.is_err() {
                break;
            }
        }
        tx.close().await;
    });
    (in_rx, out_tx)
}

type ClientSocket = tokio_tungstenite::WebSocketStream<tokio_tungstenite::MaybeTlsStream<tokio::net::TcpStream>>;

/// The receiving half of a WebSocket to a host.
pub struct WsClientRx {
    stream: futures_util::stream::SplitStream<ClientSocket>,
}

/// The sending half of a WebSocket to a host.
pub struct WsClientTx {
    sink: futures_util::stream::SplitSink<ClientSocket, Message>,
}

/// Opens the WebSocket of a host with no handshake. `Client::connect_ws` and
/// the conformance tests use it.
pub async fn dial_ws(url: &str) -> Result<(WsClientRx, WsClientTx), CarrierError> {
    let (socket, _) = tokio_tungstenite::connect_async(url)
        .await
        .map_err(|e| CarrierError::Io(std::io::Error::other(e)))?;
    let (sink, stream) = socket.split();
    Ok((WsClientRx { stream }, WsClientTx { sink }))
}

impl CarrierRx for WsClientRx {
    async fn recv(&mut self) -> Result<Option<Bytes>, CarrierError> {
        loop {
            match self.stream.next().await {
                None | Some(Ok(Message::Close(_))) => return Ok(None),
                Some(Ok(Message::Binary(frame))) => return Ok(Some(frame)),
                Some(Ok(Message::Text(_))) => {
                    return Err(CarrierError::BadFrame("a WebSocket text message".to_string()));
                }
                Some(Ok(_)) => {}
                Some(Err(error)) => return Err(CarrierError::Io(std::io::Error::other(error))),
            }
        }
    }
}

impl CarrierTx for WsClientTx {
    async fn send(&mut self, frame: Bytes) -> Result<(), CarrierError> {
        self.sink
            .send(Message::Binary(frame))
            .await
            .map_err(|e| CarrierError::Io(std::io::Error::other(e)))
    }

    async fn close(&mut self) {
        let _ = self.sink.close().await;
    }
}

#[cfg(test)]
mod tests {
    use bastion_protocol::message::{ClientFrame, decode_client, encode_host};

    use super::*;

    /// A host of one answer: it reads the `hello`, sends `answer`, and gives
    /// the `hello` back.
    async fn against(answer: FromHost) -> (Result<Client, ClientError>, pb::Hello) {
        let (ours, theirs) = tokio::net::UnixStream::pair().expect("a socket pair");
        let (rx, tx) = local::split(ours);
        let (mut host_rx, mut host_tx) = local::split(theirs);
        let host = tokio::spawn(async move {
            let first = host_rx.recv().await.expect("a frame").expect("not closed");
            let hello = match decode_client(&first).expect("decodes") {
                ClientFrame::Message(pb::ClientMessage {
                    body: Some(FromClient::Hello(hello)),
                }) => hello,
                other => panic!("not a hello: {other:?}"),
            };
            let frame = encode_host(&pb::HostMessage { body: Some(answer) }).expect("encodes");
            host_tx.send(Bytes::from(frame)).await.expect("send");
            (hello, host_rx, host_tx)
        });
        let credentials = Credentials {
            device_id: new_id(),
            token: "t".into(),
            build: "b".into(),
        };
        let client = Client::over(rx, tx, &credentials).await;
        let (hello, _rx, _tx) = host.await.expect("the host task");
        (client, hello)
    }

    #[tokio::test]
    async fn e702_unit_the_client_sends_its_range_and_checks_the_welcome() {
        for protocol in 0..=3 {
            let welcome = pb::Welcome {
                protocol,
                ..Default::default()
            };
            let (client, hello) = against(FromHost::Welcome(welcome)).await;
            assert_eq!((hello.protocol, hello.protocol_min), (2, 1), "the range 1 to 2");
            assert!(hello.client_nonce.is_empty(), "no keys before their card");
            match (protocol, client) {
                (1 | 2, Ok(client)) => assert_eq!(client.welcome().protocol, protocol),
                (0 | 3, Err(ClientError::Protocol(_))) => {}
                (_, other) => panic!("welcome {protocol}: {:?}", other.map(|c| c.welcome().clone())),
            }
        }
    }

    #[tokio::test]
    async fn e702_unit_the_client_gives_the_range_of_a_reject() {
        // A host of protocol 1 sends no range.
        let old = pb::Reject {
            code: pb::RejectCode::UpdateRequired as i32,
            ..Default::default()
        };
        let new = pb::Reject {
            protocol_min: 3,
            protocol_max: 4,
            ..old.clone()
        };
        for (reject, range) in [(old, (0, 0)), (new, (3, 4))] {
            match against(FromHost::Reject(reject)).await.0 {
                Err(ClientError::Rejected(reject)) => assert_eq!((reject.protocol_min, reject.protocol_max), range),
                other => panic!("not a reject: {:?}", other.map(|c| c.welcome().clone())),
            }
        }
    }
}
