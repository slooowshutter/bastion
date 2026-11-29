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
//! `Source`, `RecordRef` and `Record` are the lead's. The rest is card E33.

use std::fs::{DirBuilder, File, OpenOptions, Permissions};
use std::io::{BufReader, Read, Seek, SeekFrom, Write};
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};

use bastion_core::limits::{JOURNAL_RECORD_HEAD, JOURNAL_RECORD_MAX_BYTES, JOURNAL_SEGMENT_MAX_BYTES};
use bastion_protocol::pb;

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
    /// A write failed before, and its bytes could not be removed from the
    /// file: the journal takes no record until it is opened again.
    #[error("the journal failed in a write before, and takes no record until the engine starts again")]
    Failed,
}

/// The CRC-32 of IEEE 802.3, the one of zlib and of PNG: the polynomial
/// 0xEDB88320 (reflected), the start value 0xFFFFFFFF, and the result
/// inverted. `crc32(b"123456789")` is `0xCBF4_3926`, and `crc32(b"")` is 0.
pub fn crc32(bytes: &[u8]) -> u32 {
    !crc32_update(0xFFFF_FFFF, bytes)
}

/// The 256 entries of the reflected CRC-32, made once at compile time.
const fn crc32_table() -> [u32; 256] {
    let mut table = [0u32; 256];
    let mut index = 0;
    while index < 256 {
        let mut crc = index as u32;
        let mut bit = 0;
        while bit < 8 {
            crc = if crc & 1 == 1 { (crc >> 1) ^ 0xEDB8_8320 } else { crc >> 1 };
            bit += 1;
        }
        table[index] = crc;
        index += 1;
    }
    table
}

static CRC32_TABLE: [u32; 256] = crc32_table();

/// The CRC-32 of the bytes, going on from the state `crc` (its own start is
/// `0xFFFF_FFFF`, and the caller inverts the result).
fn crc32_update(mut crc: u32, bytes: &[u8]) -> u32 {
    for &byte in bytes {
        crc = (crc >> 8) ^ CRC32_TABLE[((crc ^ u32::from(byte)) & 0xFF) as usize];
    }
    crc
}

/// The CRC of one record: the source byte, the eight bytes of the time and
/// the payload, in that order. The length field is not covered.
fn crc32_record(source: u8, ts_ms: &[u8; 8], payload: &[u8]) -> u32 {
    let mut crc = crc32_update(0xFFFF_FFFF, &[source]);
    crc = crc32_update(crc, ts_ms);
    crc = crc32_update(crc, payload);
    !crc
}

/// One segment file name, six ASCII digits and `.seg`. `None` for a file
/// that is not a segment at all; `Err` for a name that ends with `.seg` and
/// is not six digits before it.
fn parse_segment_name(name: &str) -> Result<Option<u32>, ()> {
    let Some(stem) = name.strip_suffix(".seg") else {
        return Ok(None);
    };
    if stem.len() != 6 || !stem.bytes().all(|byte| byte.is_ascii_digit()) {
        return Err(());
    }
    stem.parse::<u32>().map(Some).map_err(|_| ())
}

/// The path of one segment of the journal in `dir`.
fn segment_path(dir: &Path, segment: u32) -> PathBuf {
    dir.join(format!("{segment:06}.seg"))
}

/// The `Io` error of a call: `what` is the call and the path.
fn io_error(what: &str, path: &Path, source: std::io::Error) -> JournalError {
    JournalError::Io {
        what: format!("{what} {}", path.display()),
        source,
    }
}

/// The segment numbers in `dir`, in order. A `.seg` file whose name is not
/// six digits is `Corrupt`; every other file is not looked at.
fn scan_names(dir: &Path) -> Result<Vec<u32>, JournalError> {
    let mut numbers = Vec::new();
    let entries = std::fs::read_dir(dir).map_err(|error| io_error("read_dir", dir, error))?;
    for entry in entries {
        let entry = entry.map_err(|error| io_error("read_dir", dir, error))?;
        let name = entry.file_name();
        let name = name.to_string_lossy();
        match parse_segment_name(&name) {
            Ok(Some(number)) => numbers.push(number),
            Ok(None) => {}
            Err(()) => {
                return Err(JournalError::Corrupt {
                    segment: 0,
                    offset: 0,
                    what: format!("the segment file {name:?} is not six digits and .seg"),
                });
            }
        }
    }
    numbers.sort_unstable();
    numbers.dedup();
    Ok(numbers)
}

/// Makes the folder of the journal, with the folders above it, mode 0700.
fn make_dir(dir: &Path) -> Result<(), JournalError> {
    let mut builder = DirBuilder::new();
    builder.recursive(true).mode(0o700);
    builder.create(dir).map_err(|error| io_error("create_dir_all", dir, error))?;
    // The mode of `DirBuilder` passes through the umask and does not change a
    // folder that exists, so the last folder is set here.
    std::fs::set_permissions(dir, Permissions::from_mode(0o700)).map_err(|error| io_error("set_permissions", dir, error))
}

/// Fills `buf` from `reader`, short only at the end of the file.
fn fill<R: Read>(reader: &mut R, buf: &mut [u8]) -> std::io::Result<usize> {
    let mut filled = 0;
    while filled < buf.len() {
        match reader.read(&mut buf[filled..]) {
            Ok(0) => break,
            Ok(count) => filled += count,
            Err(error) if error.kind() == std::io::ErrorKind::Interrupted => {}
            Err(error) => return Err(error),
        }
    }
    Ok(filled)
}

/// What one step of a read found.
enum One {
    /// A whole record: where it is, who made it and its payload.
    Record {
        source: Source,
        ts_ms: u64,
        payload: Vec<u8>,
        consumed: u64,
    },
    /// The file ended exactly at a record border.
    Eof,
    /// A record that is short, has a length of 0 or above the limit, has a
    /// source byte that is no `Source`, or has a wrong CRC.
    Bad,
}

/// Reads one record from `reader`. The length field is checked before a
/// buffer for the payload is made.
fn read_one<R: Read>(reader: &mut R) -> std::io::Result<One> {
    let mut head = [0u8; JOURNAL_RECORD_HEAD];
    let read = fill(reader, &mut head)?;
    if read == 0 {
        return Ok(One::Eof);
    }
    if read < JOURNAL_RECORD_HEAD {
        return Ok(One::Bad);
    }
    let length = u32::from_le_bytes([head[0], head[1], head[2], head[3]]) as usize;
    if length == 0 || length > JOURNAL_RECORD_MAX_BYTES {
        return Ok(One::Bad);
    }
    let Some(source) = Source::from_byte(head[4]) else {
        return Ok(One::Bad);
    };
    let mut payload = vec![0u8; length];
    if fill(reader, &mut payload)? < length {
        return Ok(One::Bad);
    }
    let ts_ms = u64::from_le_bytes([head[5], head[6], head[7], head[8], head[9], head[10], head[11], head[12]]);
    let covered = u32::from_le_bytes([head[13], head[14], head[15], head[16]]);
    if crc32_record(source.byte(), &ts_ms.to_le_bytes(), &payload) != covered {
        return Ok(One::Bad);
    }
    Ok(One::Record {
        source,
        ts_ms,
        payload,
        consumed: (JOURNAL_RECORD_HEAD + length) as u64,
    })
}

/// The outcome of reading a segment to its first bad record.
enum Scan {
    /// Every record was good; the value is the end offset.
    Clean(u64),
    /// The first bad record starts at the value.
    Bad(u64),
}

/// Reads a segment from its start to its first bad record or its end.
fn scan<R: Read>(reader: &mut R) -> std::io::Result<Scan> {
    let mut offset = 0u64;
    loop {
        match read_one(reader)? {
            One::Eof => return Ok(Scan::Clean(offset)),
            One::Bad => return Ok(Scan::Bad(offset)),
            One::Record { consumed, .. } => offset += consumed,
        }
    }
}

/// The open journal of one chat, for the one writer.
#[derive(Debug)]
pub struct Journal {
    /// The folder of the chat.
    dir: PathBuf,
    /// A segment that holds this many bytes or more is full.
    segment_max: u64,
    /// The newest segment. 1 in an empty journal.
    segment: u32,
    /// Where the next record goes in the newest segment.
    offset: u64,
    /// The newest segment, open for append, or `None` when there is no file
    /// yet or a roll has closed it and no record has opened the new one.
    file: Option<File>,
    /// A segment file was made since the last `sync`.
    made_segment: bool,
    /// How many bytes `open` cut from the newest segment. Stays the same.
    cut: u64,
    /// A write failed, and its bytes could not be removed. Nobody knows
    /// what the file holds after `offset`, so no record may follow.
    failed: bool,
    /// For a test: the next write puts this many bytes into the file, and
    /// then the disk says no.
    #[cfg(test)]
    break_write_after: Option<usize>,
}

impl Journal {
    /// Opens the journal in the folder `dir`, with `JOURNAL_SEGMENT_MAX_BYTES`
    /// as the size at which a segment is full. Everything else as `open_with`.
    pub fn open(dir: &Path) -> Result<Journal, JournalError> {
        Journal::open_with(dir, JOURNAL_SEGMENT_MAX_BYTES)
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
        make_dir(dir)?;
        let segments = scan_names(dir)?;
        let Some(&segment) = segments.last() else {
            return Ok(Journal {
                dir: dir.to_path_buf(),
                segment_max,
                segment: 1,
                offset: 0,
                file: None,
                made_segment: false,
                cut: 0,
                failed: false,
                #[cfg(test)]
                break_write_after: None,
            });
        };
        let path = segment_path(dir, segment);
        let file = OpenOptions::new()
            .read(true)
            .append(true)
            .open(&path)
            .map_err(|error| io_error("open", &path, error))?;
        let (offset, cut) = {
            let mut reader = BufReader::new(&file);
            match scan(&mut reader).map_err(|error| io_error("read", &path, error))? {
                Scan::Clean(end) => (end, 0),
                Scan::Bad(start) => {
                    let total = file.metadata().map_err(|error| io_error("metadata", &path, error))?.len();
                    file.set_len(start).map_err(|error| io_error("set_len", &path, error))?;
                    let cut = total - start;
                    tracing::warn!(path = %path.display(), bytes = cut, "the journal cut a torn tail of the newest segment");
                    (start, cut)
                }
            }
        };
        Ok(Journal {
            dir: dir.to_path_buf(),
            segment_max,
            segment,
            offset,
            file: Some(file),
            made_segment: false,
            cut,
            failed: false,
            #[cfg(test)]
            break_write_after: None,
        })
    }

    /// How many bytes the open cut from the end of the newest segment. 0:
    /// nothing was cut. The value stays the same for the life of this
    /// `Journal`: the session manager reads it one time (section 6.5).
    pub fn cut_at_open(&self) -> u64 {
        self.cut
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
    ///
    /// A write that fails can leave a part of the record. The file is cut
    /// back to `end`, so the next record is at the place that it gets. When
    /// the cut fails too, this and every later `append` and `sync` answer
    /// `Failed`: the next `open` cuts the torn end.
    pub fn append(&mut self, source: Source, ts_ms: u64, payload: &[u8]) -> Result<RecordRef, JournalError> {
        if payload.is_empty() {
            return Err(JournalError::Empty);
        }
        if payload.len() > JOURNAL_RECORD_MAX_BYTES {
            return Err(JournalError::TooLarge { bytes: payload.len() });
        }
        if self.failed {
            return Err(JournalError::Failed);
        }

        // The roll is at the start: `end` gives the next segment as soon as
        // the newest one is full, also before the file exists.
        if self.offset >= self.segment_max {
            if let Some(file) = &self.file {
                let path = segment_path(&self.dir, self.segment);
                file.sync_all().map_err(|error| io_error("sync_all", &path, error))?;
            }
            self.segment += 1;
            self.offset = 0;
            self.file = None;
        }

        let at = RecordRef {
            segment: self.segment,
            offset: self.offset,
        };

        if self.file.is_none() {
            let path = segment_path(&self.dir, self.segment);
            let file = OpenOptions::new()
                .append(true)
                .create(true)
                .mode(0o600)
                .open(&path)
                .map_err(|error| io_error("open", &path, error))?;
            self.file = Some(file);
            self.made_segment = true;
        }

        let mut buffer = Vec::with_capacity(JOURNAL_RECORD_HEAD + payload.len());
        buffer.extend_from_slice(&(payload.len() as u32).to_le_bytes());
        buffer.push(source.byte());
        let time = ts_ms.to_le_bytes();
        buffer.extend_from_slice(&time);
        buffer.extend_from_slice(&crc32_record(source.byte(), &time, payload).to_le_bytes());
        buffer.extend_from_slice(payload);

        let path = segment_path(&self.dir, self.segment);
        let Some(file) = self.file.as_mut() else {
            return Err(io_error("write", &path, std::io::Error::other("no open segment")));
        };
        #[cfg(test)]
        let broken = self.break_write_after.take();
        #[cfg(not(test))]
        let broken: Option<usize> = None;
        let written = match broken {
            Some(bytes) => file
                .write_all(&buffer[..bytes.min(buffer.len())])
                .and(Err(std::io::Error::other("the disk said no in the middle of a write"))),
            None => file.write_all(&buffer),
        };
        if let Err(error) = written {
            // A part of the record can be in the file. The next record must
            // start at `offset`, where the places of the store point.
            if let Err(undo) = file.set_len(self.offset) {
                tracing::error!(path = %path.display(), error = %undo, "the journal could not remove the bytes of a failed write");
                self.failed = true;
            }
            return Err(io_error("write", &path, error));
        }
        self.offset += (JOURNAL_RECORD_HEAD + payload.len()) as u64;
        Ok(at)
    }

    /// Calls `fsync` for the newest segment and, when a segment file was
    /// made since the last `sync`, for the folder. A journal with no record
    /// yet has nothing to do and answers `Ok`.
    pub fn sync(&mut self) -> Result<(), JournalError> {
        if self.failed {
            return Err(JournalError::Failed);
        }
        if let Some(file) = &self.file {
            let path = segment_path(&self.dir, self.segment);
            file.sync_all().map_err(|error| io_error("sync_all", &path, error))?;
        }
        if self.made_segment {
            let dir = File::open(&self.dir).map_err(|error| io_error("open", &self.dir, error))?;
            dir.sync_all().map_err(|error| io_error("sync_all", &self.dir, error))?;
            self.made_segment = false;
        }
        Ok(())
    }

    /// Where the next record goes. In a journal with no record: segment 1,
    /// offset 0. When the newest segment is full: the next segment, offset
    /// 0, also before that file exists.
    pub fn end(&self) -> RecordRef {
        if self.offset >= self.segment_max {
            RecordRef {
                segment: self.segment + 1,
                offset: 0,
            }
        } else {
            RecordRef {
                segment: self.segment,
                offset: self.offset,
            }
        }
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
    let segments = scan_names(dir)?;
    let mut reader = Reader {
        dir: dir.to_path_buf(),
        newest: segments.last().copied().unwrap_or(0),
        segments,
        index: 0,
        offset: 0,
        file: None,
        done: false,
    };
    if reader.segments.is_empty() || from.segment > reader.newest {
        reader.done = true;
        return Ok(reader);
    }
    let index = reader.segments.partition_point(|&number| number < from.segment);
    match reader.segments.get(index) {
        Some(&number) => {
            reader.index = index;
            reader.offset = if number == from.segment { from.offset } else { 0 };
        }
        None => reader.done = true,
    }
    Ok(reader)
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
    /// The folder of the journal.
    dir: PathBuf,
    /// The segments that the call of `read` saw, in order.
    segments: Vec<u32>,
    /// The highest segment of that list.
    newest: u32,
    /// The segment the reader is reading now.
    index: usize,
    /// Where the next record starts in that segment.
    offset: u64,
    /// The open segment, when the reader reached it.
    file: Option<BufReader<File>>,
    /// After the end or an error.
    done: bool,
}

impl Iterator for Reader {
    type Item = Result<Record, JournalError>;

    fn next(&mut self) -> Option<Self::Item> {
        loop {
            if self.done {
                return None;
            }
            let Some(&segment) = self.segments.get(self.index) else {
                self.done = true;
                return None;
            };
            if self.file.is_none() {
                let path = segment_path(&self.dir, segment);
                match File::open(&path) {
                    Ok(mut file) => {
                        if self.offset != 0
                            && let Err(error) = file.seek(SeekFrom::Start(self.offset))
                        {
                            self.done = true;
                            return Some(Err(io_error("seek", &path, error)));
                        }
                        self.file = Some(BufReader::new(file));
                    }
                    Err(error) => {
                        self.done = true;
                        return Some(Err(io_error("open", &path, error)));
                    }
                }
            }
            let is_newest = segment == self.newest;
            let start = self.offset;
            let outcome = match self.file.as_mut() {
                Some(file) => read_one(file),
                None => {
                    self.done = true;
                    return None;
                }
            };
            match outcome {
                Ok(One::Record {
                    source,
                    ts_ms,
                    payload,
                    consumed,
                }) => {
                    self.offset = start + consumed;
                    return Some(Ok(Record {
                        source,
                        ts_ms,
                        payload,
                        at: RecordRef { segment, offset: start },
                    }));
                }
                Ok(One::Eof) => {
                    self.file = None;
                    self.index += 1;
                    self.offset = 0;
                }
                Ok(One::Bad) => {
                    self.done = true;
                    if is_newest {
                        return None;
                    }
                    return Some(Err(JournalError::Corrupt {
                        segment,
                        offset: start,
                        what: "a record that is short or wrong".to_string(),
                    }));
                }
                Err(error) => {
                    self.done = true;
                    let path = segment_path(&self.dir, segment);
                    return Some(Err(io_error("read", &path, error)));
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::{Journal, JournalError, RecordRef, Source, read};
    use std::fs;
    use std::path::{Path, PathBuf};

    fn place() -> (tempfile::TempDir, PathBuf) {
        let temp = tempfile::tempdir().expect("temp dir");
        let dir = temp.path().join("chats").join("e33");
        (temp, dir)
    }

    fn segment(dir: &Path, number: u32) -> PathBuf {
        dir.join(format!("{number:06}.seg"))
    }

    fn at(segment: u32, offset: u64) -> RecordRef {
        RecordRef { segment, offset }
    }

    /// The payloads of every record that `read` finds.
    fn gathered(dir: &Path, from: RecordRef) -> Vec<Vec<u8>> {
        read(dir, from)
            .expect("read")
            .map(|result| result.unwrap_or_else(|error| panic!("a good record, not {error}")))
            .map(|record| record.payload)
            .collect()
    }

    #[test]
    fn e33_open_of_a_newest_segment_of_0_bytes() {
        let (_temp, dir) = place();
        fs::create_dir_all(&dir).expect("the folder");
        fs::write(segment(&dir, 1), b"").expect("an empty newest segment");

        let journal = Journal::open(&dir).expect("open");
        assert_eq!(journal.end(), at(1, 0));
        assert_eq!(journal.cut_at_open(), 0);
        assert_eq!(gathered(&dir, at(1, 0)), Vec::<Vec<u8>>::new());
    }

    #[test]
    fn e33_a_gap_of_a_segment_number_is_read_over() {
        // The contract does not name a folder with a gap. This journal reads
        // the segments that are there, in order, and reads over a missing one.
        let (_temp, dir) = place();
        let mut journal = Journal::open_with(&dir, 18).expect("open");
        for value in [b"a", b"b", b"c"] {
            journal.append(Source::Agent, 1, value).expect("append");
        }
        drop(journal);
        fs::remove_file(segment(&dir, 2)).expect("the middle segment");

        assert_eq!(gathered(&dir, at(1, 0)), [b"a".to_vec(), b"c".to_vec()], "segments 1 and 3, no 2");
        // A start in the missing segment goes to the first segment after it.
        assert_eq!(gathered(&dir, at(2, 0)), [b"c".to_vec()]);
    }

    #[test]
    fn e33_read_from_inside_a_record_of_an_older_segment_is_corrupt() {
        let (_temp, dir) = place();
        let mut journal = Journal::open_with(&dir, 18).expect("open");
        journal.append(Source::Agent, 1, b"a").expect("append");
        journal.append(Source::Agent, 2, b"b").expect("append");
        drop(journal);

        // Offset 4 of segment 1 is inside the head of its record: the length
        // field there is wrong and the source byte is 0, so it is Corrupt.
        let mut reader = read(&dir, at(1, 4)).expect("read");
        match reader.next() {
            Some(Err(JournalError::Corrupt { segment, offset, .. })) => {
                assert_eq!((segment, offset), (1, 4));
            }
            other => panic!("a Corrupt record, not {other:?}"),
        }
        assert!(reader.next().is_none(), "nothing after an error");
    }

    #[test]
    fn e33_sync_after_a_roll_does_not_fail_when_the_old_segment_is_closed() {
        let (_temp, dir) = place();
        let mut journal = Journal::open_with(&dir, 18).expect("open");
        journal.append(Source::Agent, 1, b"a").expect("append");
        // This append rolls: it fsyncs the old segment and starts segment 2.
        journal.append(Source::Agent, 2, b"b").expect("append");
        assert_eq!(journal.end(), at(3, 0));
        journal.sync().expect("sync after a roll");
        journal.sync().expect("sync again");
    }

    #[test]
    fn e33_a_write_that_fails_in_its_middle_leaves_no_byte() {
        let (_temp, dir) = place();
        let mut journal = Journal::open(&dir).expect("open");
        journal.append(Source::Agent, 1, b"a").expect("append");
        let end = journal.end();
        journal.break_write_after = Some(5);
        assert!(matches!(journal.append(Source::Agent, 2, b"lost"), Err(JournalError::Io { .. })));
        assert_eq!(journal.end(), end, "the end stays");
        assert_eq!(
            fs::metadata(segment(&dir, 1)).expect("the file").len(),
            end.offset,
            "its bytes are gone"
        );
        // The next record is at the place that `append` returns.
        assert_eq!(journal.append(Source::Agent, 3, b"c").expect("append"), end);
        journal.sync().expect("sync");
        assert_eq!(gathered(&dir, at(1, 0)), [b"a".to_vec(), b"c".to_vec()]);
        assert_eq!(gathered(&dir, end), [b"c".to_vec()]);
    }

    #[test]
    fn e33_a_journal_whose_bytes_cannot_be_removed_takes_no_record_any_more() {
        let (_temp, dir) = place();
        let mut journal = Journal::open(&dir).expect("open");
        journal.append(Source::Agent, 1, b"a").expect("append");
        // A file that takes no write and no cut.
        let good = journal.file.replace(fs::File::open(segment(&dir, 1)).expect("read only"));
        assert!(matches!(journal.append(Source::Agent, 2, b"lost"), Err(JournalError::Io { .. })));
        // Also when the disk works again: nobody knows what the file holds.
        journal.file = good;
        assert!(matches!(journal.append(Source::Agent, 3, b"c"), Err(JournalError::Failed)));
        assert!(matches!(journal.sync(), Err(JournalError::Failed)));
        assert_eq!(gathered(&dir, at(1, 0)), [b"a".to_vec()]);
    }

    #[test]
    fn e33_a_first_folder_that_exists_is_still_set_to_0700() {
        use std::os::unix::fs::PermissionsExt;
        let (_temp, dir) = place();
        fs::create_dir_all(&dir).expect("the folder");
        fs::set_permissions(&dir, fs::Permissions::from_mode(0o755)).expect("a loose mode");
        let _journal = Journal::open(&dir).expect("open");
        assert_eq!(fs::metadata(&dir).expect("metadata").permissions().mode() & 0o777, 0o700);
    }
}
