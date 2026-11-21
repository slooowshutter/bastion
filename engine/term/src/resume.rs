//! Card E7 (lead). Stream resume for a terminal. CONTRACTS.md section 6.
//!
//! A subscription has no queue. Its sender holds one offset, waits for the
//! end of the log to move, reads the log from its offset and sends what it
//! read. So a byte is only sent after it is in the log (rule 2), nothing can
//! fall between the answer and the live flow (rule 1), and a slow viewer
//! costs no memory.

use pitwall_core::limits::{MAX_TERMINAL_PAYLOAD, RESUME_WINDOW_BYTES};
use pitwall_core::{EngineError, limits};
use pitwall_protocol::frame::{self, FLAG_SNAPSHOT, TerminalHeader};
use pitwall_protocol::{message, pb};

use crate::bytelog::LogError;
use crate::session::TerminalSession;

/// The answer to a subscribe, before any byte is sent.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ResumePlan {
    /// The viewer holds every byte up to `offset`.
    Current { epoch: u32, offset: u64 },
    /// The viewer gets the bytes from `from` to `to`, then the live bytes.
    Delta { epoch: u32, from: u64, to: u64 },
    /// The viewer drops its copy, takes `snapshot`, and goes on at `offset`.
    Reset {
        reason: pb::ResetReason,
        epoch: u32,
        offset: u64,
        cols: u16,
        rows: u16,
        snapshot: Vec<u8>,
    },
}

/// Decides the answer for a viewer at `position`, by the table of
/// CONTRACTS.md section 6.2.
pub async fn plan(session: &TerminalSession, position: Option<pb::Position>) -> Result<ResumePlan, EngineError> {
    let reader = session.log();
    let epoch = reader.epoch();
    let end = reader.end();
    let reason = match position {
        None => pb::ResetReason::First,
        Some(p) if p.epoch != epoch => pb::ResetReason::NewEpoch,
        Some(p) if p.at > end => pb::ResetReason::Ahead,
        Some(p) if p.at == end => return Ok(ResumePlan::Current { epoch, offset: end }),
        Some(p) if end - p.at > RESUME_WINDOW_BYTES => pb::ResetReason::TooFarBehind,
        Some(p) if !reader.is_whole(p.at) => pb::ResetReason::Gap,
        Some(p) => {
            return Ok(ResumePlan::Delta {
                epoch,
                from: p.at,
                to: end,
            });
        }
    };
    reset(session, reason).await
}

async fn reset(session: &TerminalSession, reason: pb::ResetReason) -> Result<ResumePlan, EngineError> {
    let snapshot = session.snapshot().await?;
    Ok(ResumePlan::Reset {
        reason,
        epoch: snapshot.epoch,
        offset: snapshot.offset,
        cols: snapshot.cols,
        rows: snapshot.rows,
        snapshot: snapshot.bytes,
    })
}

/// Serves one subscription until `send` fails or the terminal is stopped (it
/// then returns `Ok` after the last byte of the log): first the
/// resume answer, then the bytes of the log as terminal frames, in order, as
/// they are written. `send` gets whole frames (CONTRACTS.md section 2). When
/// the viewer falls out of the resume window, it gets a new `resume_reset`.
pub async fn serve<S, F>(session: TerminalSession, handle: u16, position: Option<pb::Position>, mut send: S) -> Result<(), EngineError>
where
    S: FnMut(Vec<u8>) -> F + Send,
    F: Future<Output = Result<(), EngineError>> + Send,
{
    let reader = session.log();
    let mut end_changes = session.end();
    let mut closed = session.closed();
    let mut next = plan(&session, position).await?;
    let mut buf = vec![0u8; MAX_TERMINAL_PAYLOAD];
    loop {
        let (epoch, mut at) = announce(&session, handle, next, &mut send).await?;
        let announced_at = at;
        // Follow the log from `at`.
        let reason = 'follow: loop {
            let end = *end_changes.borrow_and_update();
            while at < end {
                if end - at > limits::RESUME_WINDOW_BYTES {
                    break 'follow pb::ResetReason::TooFarBehind;
                }
                // The read runs on a blocking thread: a cold log on a slow
                // disk holds up only this viewer. The buffer goes there and
                // comes back.
                let read = {
                    let reader = reader.clone();
                    let mut chunk = std::mem::take(&mut buf);
                    tokio::task::spawn_blocking(move || {
                        let read = reader.read(at, &mut chunk);
                        (chunk, read)
                    })
                    .await
                };
                let (chunk, read) = read.map_err(|error| EngineError::internal("reading the terminal log", error))?;
                buf = chunk;
                match read {
                    Ok(0) => break,
                    Ok(n) => {
                        let header = TerminalHeader {
                            flags: 0,
                            stream: handle,
                            epoch,
                            offset: at,
                        };
                        send(terminal_frame(header, &buf[..n])?).await?;
                        at += n as u64;
                    }
                    Err(LogError::Gap { .. }) => break 'follow pb::ResetReason::Gap,
                    Err(error) => {
                        return Err(EngineError::internal("reading the terminal log", error));
                    }
                }
            }
            // Everything up to `end` is sent. After a stop, nothing more will come.
            if *closed.borrow_and_update() && *end_changes.borrow() == end {
                return Ok(());
            }
            tokio::select! {
                changed = end_changes.changed() => if changed.is_err() {
                    return Ok(());
                },
                changed = closed.changed() => if changed.is_err() {
                    return Ok(());
                },
            }
        };
        // A reset whose own offset cannot be followed would bring the next
        // reset at once, without end. A snapshot is never that far behind
        // (`SNAPSHOT_HEAD_BYTES`), so this is a fault of the engine: the
        // stream ends with it, and the viewer hears why.
        if at == announced_at {
            return Err(EngineError::internal(
                "the stream of a terminal",
                "a snapshot is behind the part of the log that can be read",
            ));
        }
        next = reset(&session, reason).await?;
    }
}

/// Sends the resume answer of `plan`, and the snapshot when it has one.
/// Returns the epoch and the offset where the log bytes go on.
async fn announce<S, F>(session: &TerminalSession, handle: u16, plan: ResumePlan, send: &mut S) -> Result<(u32, u64), EngineError>
where
    S: FnMut(Vec<u8>) -> F + Send,
    F: Future<Output = Result<(), EngineError>> + Send,
{
    let handle32 = u32::from(handle);
    match plan {
        ResumePlan::Current { epoch, offset } => {
            send(host_frame(pb::host_message::Body::ResumeCurrent(pb::ResumeCurrent {
                handle: handle32,
            }))?)
            .await?;
            Ok((epoch, offset))
        }
        ResumePlan::Delta { epoch, from, to } => {
            send(host_frame(pb::host_message::Body::ResumeDelta(pb::ResumeDelta {
                handle: handle32,
                epoch,
                from,
                to,
            }))?)
            .await?;
            Ok((epoch, from))
        }
        ResumePlan::Reset {
            reason,
            epoch,
            offset,
            cols,
            rows,
            snapshot,
        } => {
            let terminal = pb::TerminalReset {
                offset,
                cols: u32::from(cols),
                rows: u32::from(rows),
                snapshot_bytes: snapshot.len() as u64,
            };
            let message = pb::ResumeReset {
                handle: handle32,
                epoch,
                reason: reason as i32,
                state: Some(pb::resume_reset::State::Terminal(terminal)),
            };
            send(host_frame(pb::host_message::Body::ResumeReset(message))?).await?;
            let mut sent = 0u64;
            for chunk in snapshot.chunks(MAX_TERMINAL_PAYLOAD) {
                let header = TerminalHeader {
                    flags: FLAG_SNAPSHOT,
                    stream: handle,
                    epoch,
                    offset: sent,
                };
                send(terminal_frame(header, chunk)?).await?;
                sent += chunk.len() as u64;
            }
            // A full-screen program draws again, so the viewer is exact even
            // where the snapshot is not (ARCHITECTURE.md section 6, item 6).
            session.redraw().await;
            Ok((epoch, offset))
        }
    }
}

fn host_frame(body: pb::host_message::Body) -> Result<Vec<u8>, EngineError> {
    message::encode_host(&pb::HostMessage { body: Some(body) }).map_err(|e| EngineError::internal("encoding a resume answer", e))
}

fn terminal_frame(header: TerminalHeader, payload: &[u8]) -> Result<Vec<u8>, EngineError> {
    let mut out = Vec::with_capacity(frame::HEADER_LEN + payload.len());
    frame::encode_terminal(header, payload, &mut out).map_err(|e| EngineError::internal("encoding a terminal frame", e))?;
    Ok(out)
}
