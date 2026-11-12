//! Card E29 (lead). The Keeper: a small process that keeps one duplicate of
//! each PTY master, so that a terminal lives through a restart of the engine
//! (ARCHITECTURE.md section 4.2, CONTRACTS-2.md section 8). This file has the
//! server (the role `keeper` of `pitwalld`) and the client inside the engine.
//!
//! The wire, on a Unix socket. Numbers are big-endian:
//!
//! ```text
//! request:   "PWK" 0x01 | op (1 byte) | id length (1 byte) | id bytes
//! response:  "PWK" 0x01 | status (1 byte) | count (2 bytes) | count times (id length (1 byte) | id bytes)
//! ```
//!
//! A descriptor travels as `SCM_RIGHTS` with the first byte of a `put`
//! request and of an `ok` response to `take`. The Keeper never reads or
//! writes a descriptor that it holds.

use std::collections::BTreeMap;
use std::io::{self, IoSlice, IoSliceMut};
use std::mem::MaybeUninit;
use std::os::fd::{AsFd, BorrowedFd, OwnedFd};
use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};

use pitwall_core::limits::{KEEPER_ID_MAX, KEEPER_MAX, KEEPER_WAIT};
use rustix::net::{
    RecvAncillaryBuffer, RecvAncillaryMessage, RecvFlags, SendAncillaryBuffer, SendAncillaryMessage, SendFlags, recvmsg, sendmsg,
};
use tokio::io::Interest;
use tokio::net::{UnixListener, UnixStream};

const MAGIC: &[u8; 3] = b"PWK";
const VERSION: u8 = 1;

const OP_PUT: u8 = 1;
const OP_TAKE: u8 = 2;
const OP_DROP: u8 = 3;
const OP_LIST: u8 = 4;

/// The status byte of a response.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Status {
    Ok = 0,
    Missing = 1,
    Bad = 2,
    Full = 3,
}

impl Status {
    fn from_byte(byte: u8) -> Option<Status> {
        [Status::Ok, Status::Missing, Status::Bad, Status::Full]
            .into_iter()
            .find(|status| *status as u8 == byte)
    }
}

#[derive(Debug, thiserror::Error)]
pub enum KeeperError {
    #[error("the Keeper: {0}")]
    Io(#[from] io::Error),
    #[error("the Keeper gave no answer in {} seconds", KEEPER_WAIT.as_secs())]
    Timeout,
    /// The Keeper answered with a status that is not `ok`.
    #[error("the Keeper answered {0:?}")]
    Refused(Status),
    #[error("the Keeper broke its protocol: {0}")]
    Protocol(String),
}

// ------------------------------------------------------------------ the wire

/// Reads into `buf` and collects every descriptor that came with the bytes.
/// 0: the peer closed.
async fn receive(stream: &UnixStream, buf: &mut [u8], fds: &mut Vec<OwnedFd>) -> io::Result<usize> {
    loop {
        stream.readable().await?;
        let result = stream.try_io(Interest::READABLE, || {
            let mut space = [MaybeUninit::uninit(); rustix::cmsg_space!(ScmRights(4))];
            let mut ancillary = RecvAncillaryBuffer::new(&mut space);
            let got = recvmsg(stream, &mut [IoSliceMut::new(buf)], &mut ancillary, RecvFlags::empty())?;
            for message in ancillary.drain() {
                if let RecvAncillaryMessage::ScmRights(list) = message {
                    for fd in list {
                        // A descriptor from another process has no
                        // close-on-exec on macOS: a child would get it.
                        rustix::io::fcntl_setfd(&fd, rustix::io::FdFlags::CLOEXEC)?;
                        fds.push(fd);
                    }
                }
            }
            Ok(got.bytes)
        });
        match result {
            Err(error) if error.kind() == io::ErrorKind::WouldBlock => continue,
            other => return other,
        }
    }
}

/// Fills `buf`. `Ok(false)`: the peer closed before the first byte.
async fn receive_exact(stream: &UnixStream, buf: &mut [u8], fds: &mut Vec<OwnedFd>) -> io::Result<bool> {
    let mut filled = 0;
    while filled < buf.len() {
        match receive(stream, &mut buf[filled..], fds).await? {
            0 if filled == 0 => return Ok(false),
            0 => {
                return Err(io::Error::new(
                    io::ErrorKind::UnexpectedEof,
                    "the peer closed in the middle of a message",
                ));
            }
            n => filled += n,
        }
    }
    Ok(true)
}

/// Writes all of `bytes`. The descriptor goes with the first byte.
async fn send(stream: &UnixStream, bytes: &[u8], fd: Option<BorrowedFd<'_>>) -> io::Result<()> {
    let mut sent = 0;
    while sent < bytes.len() {
        stream.writable().await?;
        let with_fd = if sent == 0 { fd } else { None };
        let result = stream.try_io(Interest::WRITABLE, || {
            let mut space = [MaybeUninit::uninit(); rustix::cmsg_space!(ScmRights(1))];
            let mut ancillary = SendAncillaryBuffer::new(&mut space);
            let fds = with_fd.map(|fd| [fd]);
            if let Some(fds) = &fds {
                ancillary.push(SendAncillaryMessage::ScmRights(fds));
            }
            Ok(sendmsg(
                stream,
                &[IoSlice::new(&bytes[sent..])],
                &mut ancillary,
                SendFlags::empty(),
            )?)
        });
        match result {
            Ok(n) => sent += n,
            Err(error) if error.kind() == io::ErrorKind::WouldBlock => continue,
            Err(error) => return Err(error),
        }
    }
    Ok(())
}

fn response(status: Status, ids: &[String]) -> Vec<u8> {
    let mut out = Vec::with_capacity(7);
    out.extend_from_slice(MAGIC);
    out.push(VERSION);
    out.push(status as u8);
    out.extend_from_slice(&(ids.len() as u16).to_be_bytes());
    for id in ids {
        out.push(id.len() as u8);
        out.extend_from_slice(id.as_bytes());
    }
    out
}

// ---------------------------------------------------------------- the server

type Held = Arc<Mutex<BTreeMap<String, OwnedFd>>>;

/// Serves the Keeper on `listener` until `stop` ends. Then every descriptor
/// is closed. Each connection is a task of its own, and a request is handled
/// with the table locked, so the requests of all connections run one at a time.
pub async fn serve(listener: UnixListener, stop: impl std::future::Future<Output = ()>) {
    let held: Held = Arc::default();
    // The tasks of the connections end with the Keeper: a client must see
    // its connection close, or it would think that its terminals are held.
    let mut connections = tokio::task::JoinSet::new();
    tokio::pin!(stop);
    loop {
        tokio::select! {
            _ = &mut stop => break,
            // Only to forget the tasks that ended.
            Some(_) = connections.join_next() => {}
            accepted = listener.accept() => match accepted {
                Ok((stream, _)) => {
                    let held = held.clone();
                    connections.spawn(async move {
                        if let Err(error) = connection(stream, held).await {
                            tracing::warn!(%error, "a connection of the Keeper ended with an error");
                        }
                    });
                }
                Err(error) => {
                    tracing::warn!(%error, "the Keeper could not accept a connection");
                    // Out of descriptors, for one: do not spin.
                    tokio::time::sleep(std::time::Duration::from_millis(100)).await;
                }
            },
        }
    }
    connections.shutdown().await;
    let count = held.lock().map(|mut held| std::mem::take(&mut *held).len()).unwrap_or(0);
    tracing::info!(count, "the Keeper stops and closes what it held");
}

/// One connection: requests one after the other, until the peer closes.
async fn connection(stream: UnixStream, held: Held) -> io::Result<()> {
    loop {
        let mut fds: Vec<OwnedFd> = Vec::new();
        let mut first = [0u8; 1];
        // Between two requests a connection may be quiet for as long as its
        // engine runs. From the first byte of a request on, the rest has
        // `KEEPER_WAIT`: one slow client never holds a descriptor table open.
        if !receive_exact(&stream, &mut first, &mut fds).await? {
            return Ok(());
        }
        let rest = async {
            let mut head = [0u8; 5];
            receive_exact(&stream, &mut head, &mut fds).await?;
            let mut id = vec![0u8; usize::from(head[4])];
            receive_exact(&stream, &mut id, &mut fds).await?;
            io::Result::Ok((head, id))
        };
        let Ok(read) = tokio::time::timeout(KEEPER_WAIT, rest).await else {
            tracing::warn!("a request to the Keeper was not whole in time. The connection is closed");
            return Ok(());
        };
        let (head, id) = read?;
        if first[0] != MAGIC[0] || head[..2] != MAGIC[1..] {
            // Not our protocol at all: no answer.
            return Ok(());
        }
        if head[2] != VERSION {
            send(&stream, &response(Status::Bad, &[]), None).await?;
            return Ok(());
        }
        let op = head[3];
        let id = String::from_utf8(id).ok().filter(|id| id.len() <= KEEPER_ID_MAX);
        let mut taken: Option<OwnedFd> = None;
        let answer = {
            let Ok(mut held) = held.lock() else {
                return Err(io::Error::other("the table of the Keeper is poisoned"));
            };
            match (op, id.as_deref()) {
                (OP_LIST, Some("")) if fds.is_empty() => {
                    let ids: Vec<String> = held.keys().cloned().collect();
                    response(Status::Ok, &ids)
                }
                (OP_PUT, Some(id)) if !id.is_empty() && fds.len() == 1 => {
                    if held.len() >= KEEPER_MAX && !held.contains_key(id) {
                        response(Status::Full, &[])
                    } else {
                        // The old descriptor of this ID is closed here.
                        held.insert(id.to_string(), fds.remove(0));
                        response(Status::Ok, &[])
                    }
                }
                (OP_TAKE, Some(id)) if !id.is_empty() && fds.is_empty() => match held.get(id) {
                    // A duplicate for the answer: the Keeper keeps its own.
                    Some(fd) => match fd.try_clone() {
                        Ok(copy) => {
                            taken = Some(copy);
                            response(Status::Ok, &[])
                        }
                        Err(error) => {
                            tracing::warn!(%error, id, "the Keeper could not duplicate a descriptor");
                            response(Status::Missing, &[])
                        }
                    },
                    None => response(Status::Missing, &[]),
                },
                (OP_DROP, Some(id)) if !id.is_empty() && fds.is_empty() => {
                    held.remove(id);
                    response(Status::Ok, &[])
                }
                _ => response(Status::Bad, &[]),
            }
        };
        // Every descriptor that came and was not kept is closed here.
        drop(fds);
        send(&stream, &answer, taken.as_ref().map(|fd| fd.as_fd())).await?;
    }
}

// ---------------------------------------------------------------- the client

/// The connection of an engine to its Keeper. One request at a time.
pub struct KeeperClient {
    stream: tokio::sync::Mutex<UnixStream>,
    /// Set when an exchange broke in the middle. The answer of that request
    /// can still arrive, and the next request would read it as its own: so
    /// this connection is never used again.
    dead: AtomicBool,
}

impl KeeperClient {
    /// Connects to the socket. An error when no Keeper answers in `KEEPER_WAIT`.
    pub async fn connect(socket: &Path) -> Result<KeeperClient, KeeperError> {
        let stream = tokio::time::timeout(KEEPER_WAIT, UnixStream::connect(socket))
            .await
            .map_err(|_| KeeperError::Timeout)??;
        let client = KeeperClient {
            stream: tokio::sync::Mutex::new(stream),
            dead: AtomicBool::new(false),
        };
        // A socket file with no Keeper behind it connects on some systems
        // and then says nothing: ask once.
        client.list().await?;
        Ok(client)
    }

    /// Gives the Keeper a duplicate of `fd` under `id`. A second `put` of an
    /// ID replaces the first.
    pub async fn put(&self, id: &str, fd: BorrowedFd<'_>) -> Result<(), KeeperError> {
        self.ask(OP_PUT, id, Some(fd)).await.map(|_| ())
    }

    /// A duplicate of the descriptor of `id`. `None`: the Keeper has none.
    pub async fn take(&self, id: &str) -> Result<Option<OwnedFd>, KeeperError> {
        match self.ask(OP_TAKE, id, None).await {
            Ok((_, Some(fd))) => Ok(Some(fd)),
            Ok((_, None)) => Err(KeeperError::Protocol("an ok answer to take with no descriptor".into())),
            Err(KeeperError::Refused(Status::Missing)) => Ok(None),
            Err(error) => Err(error),
        }
    }

    /// The Keeper closes its descriptor of `id`. No error when it has none.
    pub async fn drop_id(&self, id: &str) -> Result<(), KeeperError> {
        self.ask(OP_DROP, id, None).await.map(|_| ())
    }

    /// The IDs that the Keeper holds, in the order of their bytes.
    pub async fn list(&self) -> Result<Vec<String>, KeeperError> {
        self.ask(OP_LIST, "", None).await.map(|(ids, _)| ids)
    }

    /// True while the Keeper has not closed this connection, and no
    /// exchange on it broke.
    pub async fn is_alive(&self) -> bool {
        self.list().await.is_ok()
    }

    async fn ask(&self, op: u8, id: &str, fd: Option<BorrowedFd<'_>>) -> Result<(Vec<String>, Option<OwnedFd>), KeeperError> {
        if id.len() > usize::from(u8::MAX) {
            return Err(KeeperError::Refused(Status::Bad));
        }
        let stream = self.stream.lock().await;
        if self.dead.load(Ordering::Relaxed) {
            return Err(KeeperError::Io(io::Error::new(
                io::ErrorKind::BrokenPipe,
                "an exchange before this one broke on this connection",
            )));
        }
        let exchange = async {
            let mut request = Vec::with_capacity(6 + id.len());
            request.extend_from_slice(MAGIC);
            request.extend_from_slice(&[VERSION, op, id.len() as u8]);
            request.extend_from_slice(id.as_bytes());
            send(&stream, &request, fd).await?;

            let mut fds: Vec<OwnedFd> = Vec::new();
            let mut head = [0u8; 7];
            if !receive_exact(&stream, &mut head, &mut fds).await? {
                return Err(KeeperError::Io(io::Error::new(
                    io::ErrorKind::UnexpectedEof,
                    "the Keeper closed the connection",
                )));
            }
            if &head[..3] != MAGIC || head[3] != VERSION {
                return Err(KeeperError::Protocol("an answer that does not start with PWK 1".into()));
            }
            let status = Status::from_byte(head[4]).ok_or_else(|| KeeperError::Protocol(format!("the status {}", head[4])))?;
            let count = u16::from_be_bytes([head[5], head[6]]);
            let mut ids = Vec::with_capacity(usize::from(count));
            for _ in 0..count {
                let mut length = [0u8; 1];
                receive_exact(&stream, &mut length, &mut fds).await?;
                let mut id = vec![0u8; usize::from(length[0])];
                receive_exact(&stream, &mut id, &mut fds).await?;
                ids.push(String::from_utf8(id).map_err(|_| KeeperError::Protocol("an ID that is not text".into()))?);
            }
            if status != Status::Ok {
                return Err(KeeperError::Refused(status));
            }
            Ok((ids, fds.into_iter().next()))
        };
        let result = tokio::time::timeout(KEEPER_WAIT, exchange)
            .await
            .unwrap_or(Err(KeeperError::Timeout));
        // `Refused` is a whole answer: the connection is still in step.
        if matches!(result, Err(KeeperError::Timeout | KeeperError::Io(_) | KeeperError::Protocol(_))) {
            self.dead.store(true, Ordering::Relaxed);
        }
        result
    }
}
