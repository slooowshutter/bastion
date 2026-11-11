//! Card E4. The byte log of one terminal. CONTRACTS.md section 7.3.
//!
//! The log is a folder. Offsets count the raw bytes of the terminal since it
//! was made, and never start again.
//!
//! ```text
//! <dir>/meta                        text lines, one record each, only appended
//! <dir>/<offset>.seg                plain bytes. <offset> is the offset of the
//!                                   first byte, 20 decimal digits
//! ```
//!
//! Records of `meta`:
//!
//! ```text
//! epoch <n> <offset> new|clean|crash    epoch <n> starts at <offset>
//! day <unix day> <offset>               the first byte of a UTC day
//! gap <from> <to>                       the bytes from <from> to <to> (not
//!                                       included) were removed
//! open                                  an engine holds the log
//! clean <offset>                        clean stop at this end
//! ```
//!
//! A stop is clean only when `clean` is the last line and its offset is the
//! real end. `ByteLog::open` then keeps the epoch. In every other case of an
//! old log, `open` starts a new epoch with the word `crash`.
//!
//! What must be on disk, and when:
//!
//! - `open` and `begin_epoch` flush `meta` to disk (`sync_all`) before they
//!   return. The record `open` takes the clean-stop marker away, and that
//!   must be on disk before a byte of the new run is.
//! - A `gap` record is written before its segment files are deleted.
//! - Segment files are flushed to disk only by `close_clean`.
//!
//! A last line of `meta` with no line end is a write that a crash cut off.
//! `open` cuts the file back to the end of its last whole line. Any other
//! line that does not parse is damage: `open` returns `LogError::Corrupt`.

use std::io;
use std::path::Path;

use pitwall_core::{limits, not_built};

/// Sizes of the log. Tests use small ones.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct LogLimits {
    /// A segment file is closed when it holds this many bytes.
    pub segment_bytes: u64,
    /// At most this many bytes of one UTC day are kept, plus one segment.
    pub day_limit_bytes: u64,
}

impl Default for LogLimits {
    fn default() -> LogLimits {
        LogLimits {
            segment_bytes: limits::LOG_SEGMENT_BYTES,
            day_limit_bytes: limits::LOG_DAY_LIMIT_BYTES,
        }
    }
}

#[derive(Debug, thiserror::Error)]
pub enum LogError {
    #[error("log file: {0}")]
    Io(#[from] io::Error),
    /// The byte at the asked offset was removed. Bytes exist again from
    /// `resume_at`.
    #[error("the log has a gap, bytes start again at {resume_at}")]
    Gap { resume_at: u64 },
    #[error("the log is damaged: {0}")]
    Corrupt(String),
}

/// The result of `ByteLog::open`.
pub struct Opened {
    pub log: ByteLog,
    /// True when the folder had no log before.
    pub created: bool,
    /// True when the log existed and its last stop was clean.
    pub clean: bool,
}

/// The writer of one log. One per terminal.
pub struct ByteLog {
    _private: (),
}

/// A reader of one log. Cheap to clone. Sees every byte once `append`
/// returned.
#[derive(Clone)]
pub struct LogReader {
    _private: (),
}

impl ByteLog {
    /// Opens the log in `dir`, and makes the folder and an empty log when
    /// there is none.
    ///
    /// - New log: epoch 1 at offset 0, record `epoch 1 0 new`.
    /// - Old log, clean stop: the epoch stays.
    /// - Old log, no clean stop: a new epoch starts at the end, record
    ///   `epoch <n> <end> crash`.
    ///
    /// The end of an old log is the start offset of its last segment plus the
    /// length of that file. `open` appends the record `open`, so a later
    /// crash is seen, and flushes `meta` to disk before it returns.
    pub fn open(dir: &Path, limits: LogLimits) -> Result<Opened, LogError> {
        let _ = (dir, limits);
        not_built("E4")
    }

    /// The current epoch. The first one is 1.
    pub fn epoch(&self) -> u32 {
        not_built("E4")
    }

    /// The offset of the next byte.
    pub fn end(&self) -> u64 {
        not_built("E4")
    }

    /// Starts a new epoch at the end, with the record `epoch <n> <end> new`,
    /// and returns it. For a new process on an old terminal. It flushes
    /// `meta` to disk before it returns.
    pub fn begin_epoch(&mut self) -> Result<u32, LogError> {
        not_built("E4")
    }

    /// Appends `bytes` and returns the offset of the first one. When it
    /// returns, a reader sees the bytes. `now_unix_s` is the time in seconds
    /// since 1970 UTC, and decides the day of the daily limit.
    ///
    /// The daily limit: when the bytes of the current UTC day pass
    /// `day_limit_bytes`, whole segments in the middle of that day are
    /// deleted, so that the first half and the last half of the limit stay.
    /// One `gap` record covers the removed range of a day, and grows.
    pub fn append(&mut self, bytes: &[u8], now_unix_s: u64) -> Result<u64, LogError> {
        let _ = (bytes, now_unix_s);
        not_built("E4")
    }

    /// A reader of this log.
    pub fn reader(&self) -> LogReader {
        not_built("E4")
    }

    /// The clean stop: flushes the files to disk and appends the record
    /// `clean <end>`.
    pub fn close_clean(self) -> Result<(), LogError> {
        not_built("E4")
    }
}

impl LogReader {
    /// The current epoch of the log.
    pub fn epoch(&self) -> u32 {
        not_built("E4")
    }

    /// The offset of the next byte that `append` will write.
    pub fn end(&self) -> u64 {
        not_built("E4")
    }

    /// Reads bytes that start at offset `from` into `buf` and returns how
    /// many. It can return fewer than `buf.len()`: it stops at the end of a
    /// segment and before a gap. `Ok(0)` when `from` is the end or past it.
    /// `LogError::Gap` when the byte at `from` was removed.
    pub fn read(&self, from: u64, buf: &mut [u8]) -> Result<usize, LogError> {
        let _ = (from, buf);
        not_built("E4")
    }

    /// True when every byte from `from` to the end is in the log: no gap
    /// starts or lies in that range.
    pub fn is_whole(&self, from: u64) -> bool {
        let _ = from;
        not_built("E4")
    }
}
