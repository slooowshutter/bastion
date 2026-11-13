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
        if header.epoch != self.epoch {
            return Advance::WrongEpoch;
        }
        if header.offset == self.offset {
            self.offset = self.offset.saturating_add(payload_len as u64);
            return Advance::Applied;
        }
        if header.offset.checked_add(payload_len as u64).is_some_and(|end| end <= self.offset) {
            return Advance::Duplicate;
        }
        Advance::Gap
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
        if self.seq.checked_add(1) == Some(seq) {
            self.seq = seq;
            Advance::Applied
        } else if seq <= self.seq {
            Advance::Duplicate
        } else {
            Advance::Gap
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn header(epoch: u32, offset: u64) -> TerminalHeader {
        TerminalHeader {
            flags: 0,
            stream: 1,
            epoch,
            offset,
        }
    }

    #[test]
    fn e02_term_cursor_at_the_u64_top_does_not_overflow() {
        let mut cursor = TermCursor {
            epoch: 1,
            offset: u64::MAX - 5,
        };
        assert_eq!(cursor.accept(&header(1, u64::MAX - 5), 100), Advance::Applied);
        assert_eq!(cursor.offset, u64::MAX, "saturates, never wraps");
        assert_eq!(
            cursor.accept(&header(1, u64::MAX - 100), 50),
            Advance::Duplicate,
            "a frame that ends below the saturated cursor"
        );
        assert_eq!(cursor.offset, u64::MAX, "Duplicate does not move the cursor");
    }

    #[test]
    fn e02_term_cursor_duplicate_addition_does_not_overflow() {
        let mut cursor = TermCursor { epoch: 1, offset: 5 };
        assert_eq!(
            cursor.accept(&header(1, u64::MAX - 1), 100),
            Advance::Gap,
            "an offset near the top with a payload is not a duplicate"
        );
        assert_eq!(cursor.offset, 5);
    }

    #[test]
    fn e02_seq_cursor_at_the_u64_top_is_not_applied() {
        let mut cursor = SeqCursor { seq: u64::MAX };
        assert_eq!(cursor.accept(u64::MAX), Advance::Duplicate);
        assert_eq!(cursor.seq, u64::MAX);
    }
}
