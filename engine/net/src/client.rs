//! Cards E7 and E8 (lead). A client of the protocol in Rust. The `pitwall`
//! tool and the conformance tests use it. The Mac app has its own in Swift.

use std::path::Path;

use pitwall_core::not_built;
use pitwall_protocol::frame::TerminalHeader;
use pitwall_protocol::ids::StreamName;
use pitwall_protocol::pb;

use crate::carrier::CarrierError;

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
    /// The host answered `hello` with `reject`.
    #[error("the host refused the connection: {0:?}")]
    Rejected(pb::Reject),
    #[error("the host broke the protocol: {0}")]
    Protocol(String),
    #[error("the connection closed")]
    Closed,
}

/// One thing that a host sent.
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
    _private: (),
}

impl Client {
    /// Connects to the local socket of an engine and does the handshake.
    pub async fn connect_local(
        socket: &Path,
        credentials: &Credentials,
    ) -> Result<Client, ClientError> {
        let _ = (socket, credentials);
        not_built("E8")
    }

    /// Connects to `ws://<host>:<port>/v1/socket` and does the handshake.
    pub async fn connect_ws(url: &str, credentials: &Credentials) -> Result<Client, ClientError> {
        let _ = (url, credentials);
        not_built("E8")
    }

    /// The `welcome` of the host.
    pub fn welcome(&self) -> &pb::Welcome {
        not_built("E8")
    }

    /// Sends a command with a new ID and waits for its result. Everything
    /// else that arrives in between is kept for `next`.
    pub async fn command(
        &mut self,
        body: pb::command::Body,
    ) -> Result<pb::CommandResult, ClientError> {
        let _ = body;
        not_built("E8")
    }

    /// Sends `subscribe`. The answer comes through `next`.
    pub async fn subscribe(
        &mut self,
        handle: u16,
        stream: &StreamName,
        position: Option<pb::Position>,
    ) -> Result<(), ClientError> {
        let _ = (handle, stream, position);
        not_built("E8")
    }

    /// Sends `unsubscribe`.
    pub async fn unsubscribe(&mut self, handle: u16) -> Result<(), ClientError> {
        let _ = handle;
        not_built("E8")
    }

    /// Sends input for a terminal stream, in frames of at most
    /// `MAX_TERMINAL_PAYLOAD` bytes.
    pub async fn input(
        &mut self,
        handle: u16,
        epoch: u32,
        bytes: &[u8],
    ) -> Result<(), ClientError> {
        let _ = (handle, epoch, bytes);
        not_built("E8")
    }

    /// Sends a ping and waits for its pong. Everything else that arrives in
    /// between is kept for `next`.
    pub async fn ping(&mut self) -> Result<pb::Pong, ClientError> {
        not_built("E8")
    }

    /// The next thing from the host. `Ok(None)`: the host closed.
    pub async fn next(&mut self) -> Result<Option<Incoming>, ClientError> {
        not_built("E8")
    }

    /// Closes the connection.
    pub async fn close(self) {
        not_built("E8")
    }
}
