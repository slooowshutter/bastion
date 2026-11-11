//! Card E2. Positions in a log stream. CONTRACTS.md section 6, rule 4.

use crate::frame::TerminalHeader;

/// What a viewer does with the next piece of a stream.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Advance {
    /// The piece is the next one. The cursor moved.
    Applied,
    /// The viewer already holds all of it. Drop it. The cursor did not move.
    Duplicate,
    /// A part is missing, or the piece overlaps the cursor. The stream stops
    /// until the viewer subscribes again. The cursor did not move.
    Gap,
    /// The piece belongs to another epoch. Drop it. The cursor did not move.
    WrongEpoch,
}

/// The place of a viewer in the bytes of one terminal.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct TermCursor {
    pub epoch: u32,
    /// Offset of the next byte that the viewer needs.
    pub offset: u64,
}

impl TermCursor {
    /// Judges an output frame (no `FLAG_INPUT`, no `FLAG_SNAPSHOT`) of
    /// `payload_len` bytes.
    ///
    /// - other epoch: `WrongEpoch`
    /// - `header.offset == self.offset`: `Applied`, and `offset` grows by
    ///   `payload_len`
    /// - `header.offset + payload_len <= self.offset`: `Duplicate`
    /// - anything else: `Gap`
    pub fn accept(&mut self, header: &TerminalHeader, payload_len: usize) -> Advance {
        let _ = (header, payload_len);
        crate::not_built("E2")
    }
}

/// The place of a viewer in an event stream (`host`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct SeqCursor {
    /// The last sequence number that the viewer applied.
    pub seq: u64,
}

impl SeqCursor {
    /// Judges the event with number `seq`: `self.seq + 1` is `Applied` (and
    /// the cursor moves), a lower or equal number is `Duplicate`, a higher
    /// number is `Gap`.
    pub fn accept(&mut self, seq: u64) -> Advance {
        let _ = seq;
        crate::not_built("E2")
    }
}
