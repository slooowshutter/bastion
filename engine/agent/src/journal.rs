//! Card E33. The journal of one chat: every frame of the agent, every line
//! that the engine wrote to it and every note of the engine, in segment
//! files (CONTRACTS-3.md section 2).
//!
//! ```text
//! <dir>/              mode 0700. `Paths::chat(chat_id)`
//!   000001.seg        mode 0600. The first segment
//!   000002.seg
//! ```
//!
//! A segment is a sequence of records with no header. One record:
//!
//! ```text
//! offset  size  field
//! 0       4     length N of the payload, u32 little endian
//! 4       1     source: 1 agent, 2 sent, 3 engine
//! 5       8     time, milliseconds since 1970, u64 little endian
//! 13      4     CRC-32 of the bytes 4 to 12 and of the payload, u32 little endian
//! 17      N     the payload
//! ```
//!
//! This file is not async: it only touches the disk, with short blocking
//! calls, and its caller decides on which thread they run. One process
//! writes a journal, and it opens it one time. A second `open` of the same
//! folder is a fault of the caller and is not detected. The journal never
//! looks into a payload, and it has no delete.
//!
//! `Source`, `RecordRef` and `Record` are the lead's and are complete. Every
//! body with `not_built("E33")` is the card's.

// The stubs do not use their arguments. Card E33 removes this line.
#![allow(unused_variables)]

use std::path::Path;

use pitwall_core::not_built;
use pitwall_protocol::pb;

/// Who made a record. The number is the byte in the record head.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Source {
    /// A line that the agent process printed on stdout.
    Agent = 1,
    /// A line that the engine wrote to the stdin of the agent process.
    Sent = 2,
    /// A note of the engine (CONTRACTS-3.md section 4).
    Engine = 3,
}

impl Source {
    /// The byte of the record head.
    pub fn byte(self) -> u8 {
        self as u8
    }

    /// `None` for a byte that is no source.
    pub fn from_byte(byte: u8) -> Option<Source> {
        match byte {
            1 => Some(Source::Agent),
            2 => Some(Source::Sent),
            3 => Some(Source::Engine),
            _ => None,
        }
    }
}

/// The place of a record in the journal of its chat.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct RecordRef {
    /// The number of the segment file, from 1.
    pub segment: u32,
    /// The offset of the record head in its segment.
    pub offset: u64,
}

impl From<RecordRef> for pb::RecordRef {
    fn from(at: RecordRef) -> pb::RecordRef {
        pb::RecordRef {
            segment: at.segment,
            offset: at.offset,
        }
    }
}

impl From<pb::RecordRef> for RecordRef {
    fn from(at: pb::RecordRef) -> RecordRef {
        RecordRef {
            segment: at.segment,
            offset: at.offset,
        }
    }
}

/// One record that was read back.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Record {
    pub source: Source,
    pub ts_ms: u64,
    pub payload: Vec<u8>,
    /// Where the record is.
    pub at: RecordRef,
}

#[derive(Debug, thiserror::Error)]
pub enum JournalError {
    /// The disk said no. `what` names the call and the path.
    #[error("the journal: {what}: {source}")]
    Io {
        what: String,
        #[source]
        source: std::io::Error,
    },
    /// A record that is short or wrong where no torn tail can be: in a
    /// segment that is not the newest one. Or a file in the folder whose
    /// name ends with `.seg` and is not six digits before it: then `segment`
    /// and `offset` are 0.
    #[error("the journal is damaged in segment {segment} at offset {offset}: {what}")]
    Corrupt { segment: u32, offset: u64, what: String },
    /// A payload above `JOURNAL_RECORD_MAX_BYTES`.
    #[error("a record of {bytes} bytes is above the limit of a journal record")]
    TooLarge { bytes: usize },
    /// A payload of 0 bytes.
    #[error("a record needs a payload")]
    Empty,
}

/// The CRC-32 of IEEE 802.3, the one of zlib and of PNG: the polynomial
/// 0xEDB88320 (reflected), the start value 0xFFFFFFFF, and the result
/// inverted. `crc32(b"123456789")` is `0xCBF4_3926`, and `crc32(b"")` is 0.
pub fn crc32(bytes: &[u8]) -> u32 {
    not_built("E33")
}

/// The open journal of one chat, for the one writer.
#[derive(Debug)]
pub struct Journal {
    _private: (),
}

impl Journal {
    /// Opens the journal in the folder `dir`, with `JOURNAL_SEGMENT_MAX_BYTES`
    /// as the size at which a segment is full. Everything else as `open_with`.
    pub fn open(dir: &Path) -> Result<Journal, JournalError> {
        not_built("E33")
    }

    /// Opens the journal in the folder `dir`. A segment that holds
    /// `segment_max` bytes or more is full.
    ///
    /// - A folder that does not exist is made, with the folders above it,
    ///   and gets the mode 0700.
    /// - A file whose name ends with `.seg` and is not six digits before it
    ///   (`000001.seg`) is `Corrupt`, and nothing is changed. Other files of
    ///   the folder are not looked at.
    /// - The newest segment (the highest number) is read from its start. At
    ///   the first record that is short (the file ends inside its head or
    ///   inside its payload), has a length of 0 or above
    ///   `JOURNAL_RECORD_MAX_BYTES`, has a source byte that is no `Source`,
    ///   or has a wrong CRC, the file is cut at the start of that record,
    ///   and a warning is logged (`tracing::warn!`) with the path and the
    ///   count of bytes that were cut. The records before it stay.
    /// - Older segments are not read and never changed.
    /// - A folder with no segment is an empty journal: `end` is segment 1,
    ///   offset 0. No file is made before the first `append`.
    pub fn open_with(dir: &Path, segment_max: u64) -> Result<Journal, JournalError> {
        not_built("E33")
    }

    /// How many bytes the open cut from the end of the newest segment. 0:
    /// nothing was cut. The value stays the same for the life of this
    /// `Journal`: the session manager reads it one time (section 6.5).
    pub fn cut_at_open(&self) -> u64 {
        not_built("E33")
    }

    /// Writes one record at `end` and returns that place.
    ///
    /// The head and the payload go to the file in one `write` call, so a
    /// crash leaves a whole record or a torn tail that the next `open` cuts.
    /// When the newest segment is full, the journal calls `fsync` on it and
    /// the record starts the next segment: so a segment can pass the limit
    /// by one record, and a record is never split. A new segment file gets
    /// the mode 0600. No other `fsync` here.
    ///
    /// `Empty` for a payload of 0 bytes and `TooLarge` for one above
    /// `JOURNAL_RECORD_MAX_BYTES`: then nothing is written and `end` stays.
    pub fn append(&mut self, source: Source, ts_ms: u64, payload: &[u8]) -> Result<RecordRef, JournalError> {
        not_built("E33")
    }

    /// Calls `fsync` for the newest segment and, when a segment file was
    /// made since the last `sync`, for the folder. A journal with no record
    /// yet has nothing to do and answers `Ok`.
    pub fn sync(&mut self) -> Result<(), JournalError> {
        not_built("E33")
    }

    /// Where the next record goes. In a journal with no record: segment 1,
    /// offset 0. When the newest segment is full: the next segment, offset
    /// 0, also before that file exists.
    pub fn end(&self) -> RecordRef {
        not_built("E33")
    }
}

/// Reads the journal in the folder `dir` from the record at `from` to its
/// end, in order, across segments. It never changes a file and never makes
/// one, and it needs no open `Journal`.
///
/// - `from` is a place that `append` or `end` returned. A `from` at the end
///   of the journal, in a segment after the newest one, or in a folder with
///   no segment, gives a reader with no record. A folder that does not exist
///   is `Io`.
/// - A file name of a wrong form is `Corrupt`, as in `open_with`.
/// - The files are read as the reader goes: this call reads no record yet.
pub fn read(dir: &Path, from: RecordRef) -> Result<Reader, JournalError> {
    not_built("E33")
}

/// The records of one `read`. After an `Err` it gives `None`.
///
/// - A record that is short or wrong (as `open_with` lists it) in a segment
///   that is not the newest one gives `Err(Corrupt)` with the number of the
///   segment and the offset of that record.
/// - In the newest segment, the reader ends with `None` before the first
///   such record: that is the torn tail that the next `open` cuts, or a
///   record that the writer writes at this moment.
/// - A segment that ends exactly after a record is followed by the first
///   record of the next segment.
#[derive(Debug)]
pub struct Reader {
    _private: (),
}

impl Iterator for Reader {
    type Item = Result<Record, JournalError>;

    fn next(&mut self) -> Option<Self::Item> {
        not_built("E33")
    }
}
