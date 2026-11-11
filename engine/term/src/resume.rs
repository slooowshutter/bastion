//! Card E7 (lead). Stream resume for a terminal. CONTRACTS.md section 6.

use pitwall_core::{EngineError, not_built};
use pitwall_protocol::pb;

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

/// Decides the answer for a viewer at `position` (stream rules 1 and 3,
/// CONTRACTS.md section 6.2).
pub async fn plan(
    session: &TerminalSession,
    position: Option<pb::Position>,
) -> Result<ResumePlan, EngineError> {
    let _ = (session, position);
    not_built("E7")
}

/// Serves one subscription until `send` fails or the session ends: first the
/// resume answer, then the bytes of the log as terminal frames, in order, as
/// they are written. `send` gets whole frames (CONTRACTS.md section 2). When
/// the viewer falls out of the resume window, it gets a new `resume_reset`.
pub async fn serve<S, F>(
    session: TerminalSession,
    handle: u16,
    position: Option<pb::Position>,
    send: S,
) -> Result<(), EngineError>
where
    S: FnMut(Vec<u8>) -> F + Send,
    F: Future<Output = Result<(), EngineError>> + Send,
{
    let _ = (session, handle, position, send);
    not_built("E7")
}
