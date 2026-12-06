//! The carrier: something that moves whole frames between two sides. Two
//! exist: the WebSocket (`ws.rs`) and the local socket (`local.rs`). The
//! connection loop (`conn.rs`) and the client (`client.rs`) work on any.

use bytes::Bytes;

#[derive(Debug, thiserror::Error)]
pub enum CarrierError {
    #[error("carrier input or output: {0}")]
    Io(#[from] std::io::Error),
    /// The other side sent something that is not a frame of CONTRACTS.md
    /// section 2: a record with a bad length, a WebSocket text message, a
    /// frame over the limit.
    #[error("bad frame from the peer: {0}")]
    BadFrame(String),
    #[error("the carrier is closed")]
    Closed,
}

/// The receiving half of a carrier.
pub trait CarrierRx: Send + 'static {
    /// The next frame. `Ok(None)`: the other side closed in the normal way.
    /// A frame over `MAX_MESSAGE_FRAME` is `BadFrame`, and it is refused
    /// before its bytes are read into memory.
    fn recv(&mut self) -> impl Future<Output = Result<Option<Bytes>, CarrierError>> + Send;

    /// The process at the other end, with its start time, when the carrier
    /// knows it: a connection of the local socket (CONTRACTS-30.md 4.3).
    /// `None` else.
    fn peer(&self) -> Option<bastion_term::pty::ProcessIdentity> {
        None
    }

    /// The pid of `peer`.
    fn peer_pid(&self) -> Option<u32> {
        self.peer().map(|peer| peer.pid)
    }
}

/// The sending half of a carrier.
pub trait CarrierTx: Send + 'static {
    /// Sends one frame, whole. It returns when the frame is handed to the
    /// system, and it waits when the other side reads slowly.
    fn send(&mut self, frame: Bytes) -> impl Future<Output = Result<(), CarrierError>> + Send;

    /// Sends what is still buffered and closes. After it, `send` fails with
    /// `Closed`.
    fn close(&mut self) -> impl Future<Output = ()> + Send;
}
