//! Card E9. The local socket carrier: frames as records (`record.rs` of the
//! protocol crate) on a Unix socket. CONTRACTS.md sections 2.3 and 11.3.

use std::fs::DirBuilder;
use std::io;
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::{DirBuilderExt, PermissionsExt};
use std::path::{Path, PathBuf};

use bastion_core::limits::{MAX_MESSAGE_FRAME, MAX_SOCKET_PATH};
use bastion_protocol::record::{RECORD_PREFIX_LEN, decode_record, encode_record};
use bytes::{Buf, Bytes, BytesMut};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::unix::{OwnedReadHalf, OwnedWriteHalf};
use tokio::net::{UnixListener, UnixStream};

use bastion_term::procinfo;
use bastion_term::pty::ProcessIdentity;

use crate::carrier::{CarrierError, CarrierRx, CarrierTx};

/// The receiving half of a local socket.
pub struct LocalRx {
    stream: OwnedReadHalf,
    /// Bytes read from the socket but not yet taken as a whole record. It
    /// lives across `recv` calls, so a dropped `recv` loses nothing.
    buf: BytesMut,
    /// The process at the other end, for a connection that `accept` took
    /// (CONTRACTS-30.md 4.3). `None` on the side that connected, and when
    /// the system did not tell.
    peer: Option<ProcessIdentity>,
}

/// The sending half of a local socket.
pub struct LocalTx {
    stream: OwnedWriteHalf,
    /// Set by `close`, so that a later `send` is `Closed`.
    closed: bool,
}

/// Makes the two halves of a connected socket. Both sides use it.
pub fn split(stream: UnixStream) -> (LocalRx, LocalTx) {
    let (read, write) = stream.into_split();
    (
        LocalRx {
            stream: read,
            buf: BytesMut::new(),
            peer: None,
        },
        LocalTx {
            stream: write,
            closed: false,
        },
    )
}

/// The process at the other end of `stream`, as the system knows it from
/// the `connect`: `LOCAL_PEEREPID` on macOS, `SO_PEERCRED` on Linux, both
/// through tokio (`UnixStream::peer_cred`), with its start time read now,
/// while it still connects: a pid that a later process takes is then not
/// it. `None`, with the cause in the log, when the system does not tell
/// (the peer already closed, on macOS) or the process is gone.
fn peer_of(stream: &UnixStream) -> Option<ProcessIdentity> {
    match stream.peer_cred() {
        Ok(credentials) => match credentials.pid().and_then(|pid| u32::try_from(pid).ok()) {
            // A read of the kernel's table of processes, no disk.
            Some(pid) => match procinfo::start_time(pid) {
                Ok(start_time) => Some(ProcessIdentity { pid, start_time }),
                Err(error) => {
                    tracing::warn!(%error, pid, "the process at the other end of a connection of the local socket is gone");
                    None
                }
            },
            None => {
                tracing::warn!("the system gave no process for a connection of the local socket");
                None
            }
        },
        Err(error) => {
            tracing::warn!(%error, "the process at the other end of a connection of the local socket is not known");
            None
        }
    }
}

impl CarrierRx for LocalRx {
    /// Reads one record. `recv` can be dropped while it waits and called
    /// again: no byte is lost (it is cancel safe). The end of the stream
    /// between two records is `Ok(None)`. The end inside a record is an `Io`
    /// error. A length of 0 or over `MAX_MESSAGE_FRAME` is `BadFrame`, known
    /// after 4 bytes.
    async fn recv(&mut self) -> Result<Option<Bytes>, CarrierError> {
        loop {
            match decode_record(&self.buf) {
                Ok(Some((frame, used))) => {
                    let frame = Bytes::copy_from_slice(frame);
                    self.buf.advance(used);
                    return Ok(Some(frame));
                }
                // Known after the 4 bytes of the prefix, before the frame.
                Err(error) => return Err(CarrierError::BadFrame(error.to_string())),
                Ok(None) => {}
            }
            // `read_buf` is cancel safe: a dropped future keeps the bytes it
            // already put in `buf`.
            let read = self.stream.read_buf(&mut self.buf).await.map_err(CarrierError::Io)?;
            if read == 0 {
                if self.buf.is_empty() {
                    return Ok(None);
                }
                return Err(CarrierError::Io(io::Error::new(
                    io::ErrorKind::UnexpectedEof,
                    "the stream ended inside a record",
                )));
            }
        }
    }

    /// The process at the other end of a connection that `accept` took.
    fn peer(&self) -> Option<ProcessIdentity> {
        self.peer
    }
}

impl CarrierTx for LocalTx {
    /// Writes one record. An empty frame and a frame over `MAX_MESSAGE_FRAME`
    /// are `BadFrame`, and nothing is written for them. After `close`, the
    /// error is `Closed`.
    async fn send(&mut self, frame: Bytes) -> Result<(), CarrierError> {
        if self.closed {
            return Err(CarrierError::Closed);
        }
        if frame.is_empty() {
            return Err(CarrierError::BadFrame("an empty frame".to_string()));
        }
        if frame.len() > MAX_MESSAGE_FRAME {
            return Err(CarrierError::BadFrame(format!(
                "a frame of {} bytes is over the limit of {MAX_MESSAGE_FRAME}",
                frame.len()
            )));
        }
        // One buffer, one `write_all`: the record is whole on the wire.
        let mut record = Vec::with_capacity(RECORD_PREFIX_LEN + frame.len());
        encode_record(&frame, &mut record).map_err(|e| CarrierError::BadFrame(e.to_string()))?;
        self.stream.write_all(&record).await.map_err(CarrierError::Io)
    }

    /// Flushes, then shuts down the writing side, so that the peer reads the
    /// end of the stream after the last record.
    async fn close(&mut self) {
        if self.closed {
            return;
        }
        self.closed = true;
        // The peer can be gone already. Then there is nobody to end for.
        if let Err(error) = self.stream.flush().await {
            tracing::debug!(%error, "flush of the local socket failed");
        }
        if let Err(error) = self.stream.shutdown().await {
            tracing::debug!(%error, "shutdown of the local socket failed");
        }
    }
}

/// A listening local socket.
pub struct LocalListener {
    listener: UnixListener,
    path: PathBuf,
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
        let len = path.as_os_str().as_bytes().len();
        if len > MAX_SOCKET_PATH {
            return Err(io::Error::new(
                io::ErrorKind::InvalidInput,
                format!(
                    "the socket path {} is {len} bytes, over the limit of {MAX_SOCKET_PATH}",
                    path.display()
                ),
            ));
        }
        if let Some(parent) = path.parent()
            && !parent.as_os_str().is_empty()
            && !parent.exists()
        {
            DirBuilder::new().recursive(true).mode(0o700).create(parent)?;
        }
        if path.exists() {
            match std::os::unix::net::UnixStream::connect(path) {
                // Something answers: another engine is on this socket.
                Ok(alive) => {
                    drop(alive);
                    return Err(io::Error::new(
                        io::ErrorKind::AddrInUse,
                        format!("the socket {} is in use", path.display()),
                    ));
                }
                // Nothing answers: the file is stale.
                Err(_) => std::fs::remove_file(path)?,
            }
        }
        let listener = UnixListener::bind(path)?;
        std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o600))?;
        Ok(LocalListener {
            listener,
            path: path.to_path_buf(),
        })
    }

    /// Waits for the next connection. Its receiving half knows the process
    /// at the other end (`CarrierRx::peer_pid`), read here, before any frame.
    pub async fn accept(&self) -> io::Result<(LocalRx, LocalTx)> {
        let (stream, _address) = self.listener.accept().await?;
        let peer = peer_of(&stream);
        let (mut rx, tx) = split(stream);
        rx.peer = peer;
        Ok((rx, tx))
    }
}

impl Drop for LocalListener {
    /// Removes the socket file.
    fn drop(&mut self) {
        match std::fs::remove_file(&self.path) {
            Ok(()) => {}
            Err(error) if error.kind() == io::ErrorKind::NotFound => {}
            Err(error) => tracing::warn!(%error, path = %self.path.display(), "could not remove the socket file"),
        }
    }
}

/// Connects to the local socket at `path`.
pub async fn connect(path: &Path) -> io::Result<(LocalRx, LocalTx)> {
    let stream = UnixStream::connect(path).await?;
    Ok(split(stream))
}

#[cfg(test)]
mod tests {
    use super::*;
    use rand::RngExt;

    fn short_dir() -> tempfile::TempDir {
        tempfile::Builder::new().prefix("pw").tempdir_in("/tmp").expect("temp dir in /tmp")
    }

    #[tokio::test]
    async fn e09_two_hundred_frames_of_random_sizes_in_a_row() {
        let dir = short_dir();
        let path = dir.path().join("state").join("bastiond.sock");
        let listener = LocalListener::bind(&path).expect("bind");
        let (accepted, connected) = tokio::join!(listener.accept(), connect(&path));
        let (mut server_rx, _server_tx) = accepted.expect("accept");
        let (_client_rx, mut client_tx) = connected.expect("connect");

        let mut rng = rand::rng();
        let frames: Vec<Bytes> = (0..200)
            .map(|_| {
                let len = rng.random_range(1..=16_384);
                let mut bytes = vec![0u8; len];
                rng.fill(&mut bytes[..]);
                Bytes::from(bytes)
            })
            .collect();
        let expected = frames.clone();
        let sender = tokio::spawn(async move {
            for frame in frames {
                client_tx.send(frame).await.expect("send");
            }
        });
        for want in &expected {
            assert_eq!(server_rx.recv().await.expect("recv").as_ref(), Some(want));
        }
        sender.await.expect("sender task");
    }

    #[tokio::test]
    async fn e09_two_connections_on_one_listener_at_the_same_time() {
        let dir = short_dir();
        let path = dir.path().join("state").join("bastiond.sock");
        let listener = LocalListener::bind(&path).expect("bind");

        let one = tokio::join!(listener.accept(), connect(&path));
        let two = tokio::join!(listener.accept(), connect(&path));
        let ((server_a_rx, mut server_a_tx), (_client_a_rx, mut client_a_tx)) = (one.0.expect("accept a"), one.1.expect("connect a"));
        let ((server_b_rx, mut server_b_tx), (_client_b_rx, mut client_b_tx)) = (two.0.expect("accept b"), two.1.expect("connect b"));
        let mut server_a_rx = server_a_rx;
        let mut server_b_rx = server_b_rx;

        client_a_tx.send(Bytes::from_static(b"\x01a")).await.expect("send a");
        client_b_tx.send(Bytes::from_static(b"\x01b")).await.expect("send b");
        assert_eq!(server_a_rx.recv().await.expect("recv a"), Some(Bytes::from_static(b"\x01a")));
        assert_eq!(server_b_rx.recv().await.expect("recv b"), Some(Bytes::from_static(b"\x01b")));

        server_a_tx.send(Bytes::from_static(b"\x01back a")).await.expect("send back a");
        server_b_tx.send(Bytes::from_static(b"\x01back b")).await.expect("send back b");
    }
}
