//! Card E5 (lead). The screen model of one terminal. CONTRACTS.md sections
//! 7.4 to 7.6.
//!
//! It takes the raw output of the PTY and gives three things: the bytes for
//! the log (with terminal queries blanked out), the answers to those queries
//! for the PTY, and on request a snapshot.

use pitwall_core::not_built;

/// The result of `Screen::process`.
#[derive(Debug, Default, PartialEq, Eq)]
pub struct Processed {
    /// What goes to the log. Bytes come out in the order they went in, and
    /// each query is replaced by NUL bytes of the same length. Bytes of an
    /// unfinished sequence at the end are held back and come later.
    pub log: Vec<u8>,
    /// The answers to the queries. They go to the input of the PTY.
    pub replies: Vec<u8>,
}

/// A snapshot: bytes that bring a terminal view in its start state to the
/// state of this screen.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Snapshot {
    pub bytes: Vec<u8>,
    pub cols: u16,
    pub rows: u16,
    /// Bytes that `process` gave to the log but that are not in the snapshot
    /// yet, because their sequence is not finished. A viewer of this snapshot
    /// continues at `end of the log - behind`.
    pub behind: usize,
}

/// The screen model.
pub struct Screen {
    _private: (),
}

impl Screen {
    pub fn new(cols: u16, rows: u16) -> Screen {
        let _ = (cols, rows);
        not_built("E5")
    }

    /// Takes raw output of the PTY.
    pub fn process(&mut self, raw: &[u8]) -> Processed {
        let _ = raw;
        not_built("E5")
    }

    /// Gives up the wait for the rest of an unfinished sequence and returns
    /// the held bytes for the log. The session calls it when `SEQUENCE_HOLD`
    /// passed with no new output.
    pub fn release_held(&mut self) -> Vec<u8> {
        not_built("E5")
    }

    pub fn resize(&mut self, cols: u16, rows: u16) {
        let _ = (cols, rows);
        not_built("E5")
    }

    /// The snapshot of the current state.
    pub fn snapshot(&mut self) -> Snapshot {
        not_built("E5")
    }

    /// The window title that the program set.
    pub fn title(&self) -> &str {
        not_built("E5")
    }
}
