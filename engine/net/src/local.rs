//! Card E9. The local socket carrier: frames as records (`record.rs` of the
//! protocol crate) on a Unix socket. CONTRACTS.md sections 2.3 and 11.3.

use std::io;
use std::path::Path;

use bytes::Bytes;
use pitwall_core::not_built;
use tokio::net::UnixStream;

use crate::carrier::{CarrierError, CarrierRx, CarrierTx};

/// The receiving half of a local socket.
pub struct LocalRx {
    _private: (),
}

/// The sending half of a local socket.
pub struct LocalTx {
    _private: (),
}

/// Makes the two halves of a connected socket. Both sides use it.
pub fn split(stream: UnixStream) -> (LocalRx, LocalTx) {
    let _ = stream;
    not_built("E9")
}

impl CarrierRx for LocalRx {
    /// Reads one record. `recv` can be dropped while it waits and called
    /// again: no byte is lost (it is cancel safe). The end of the stream
    /// between two records is `Ok(None)`. The end inside a record is an `Io`
    /// error. A length of 0 or over `MAX_MESSAGE_FRAME` is `BadFrame`, known
    /// after 4 bytes.
    async fn recv(&mut self) -> Result<Option<Bytes>, CarrierError> {
        not_built("E9")
    }
}

impl CarrierTx for LocalTx {
    /// Writes one record. An empty frame and a frame over `MAX_MESSAGE_FRAME`
    /// are `BadFrame`, and nothing is written for them. After `close`, the
    /// error is `Closed`.
    async fn send(&mut self, frame: Bytes) -> Result<(), CarrierError> {
        let _ = frame;
        not_built("E9")
    }

    /// Flushes, then shuts down the writing side, so that the peer reads the
    /// end of the stream after the last record.
    async fn close(&mut self) {
        not_built("E9")
    }
}

/// A listening local socket.
pub struct LocalListener {
    _private: (),
}

impl LocalListener {
    /// Listens on `path`.
    ///
    /// - A path longer than `MAX_SOCKET_PATH` bytes is an error that names
    ///   the path and the limit.
    /// - The folder of the socket is made when it is missing, with mode 0700.
    /// - When a file is at `path`: if something answers a connect, the error
    ///   is `AddrInUse`. If nothing answers, the stale file is removed.
    /// - The socket file gets mode 0600 before `bind` returns.
    pub fn bind(path: &Path) -> io::Result<LocalListener> {
        let _ = path;
        not_built("E9")
    }

    /// Waits for the next connection.
    pub async fn accept(&self) -> io::Result<(LocalRx, LocalTx)> {
        not_built("E9")
    }
}

impl Drop for LocalListener {
    /// Removes the socket file.
    fn drop(&mut self) {
        // Card E9 writes this. A Step 0 stub must not panic in drop.
    }
}

/// Connects to the local socket at `path`.
pub async fn connect(path: &Path) -> io::Result<(LocalRx, LocalTx)> {
    let _ = path;
    not_built("E9")
}
