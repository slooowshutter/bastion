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
//! - A segment file is flushed to disk when it is full, and the open one by
//!   `close_clean`.
//!
//! A last line of `meta` with no line end is a write that a crash cut off.
//! `open` cuts the file back to the end of its last whole line. Any other
//! line that does not parse is damage: `open` returns `LogError::Corrupt`.

use std::fs::{self, File, OpenOptions};
use std::io::{self, Read, Seek, SeekFrom, Write};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, MutexGuard};

use bastion_core::limits;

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

/// The epoch after `epoch`. A `meta` file with the largest number is damage:
/// no terminal starts four thousand million processes.
fn next_epoch(epoch: u32) -> Result<u32, LogError> {
    epoch
        .checked_add(1)
        .ok_or_else(|| LogError::Corrupt("the epoch number is at its limit".to_string()))
}

/// The result of `ByteLog::open`.
pub struct Opened {
    pub log: ByteLog,
    /// True when the folder had no log before.
    pub created: bool,
    /// True when the log existed and its last stop was clean.
    pub clean: bool,
}

/// The state that a reader and the writer share: it is published by the
/// writer after the bytes are on disk.
struct Shared {
    dir: PathBuf,
    epoch: u32,
    end: u64,
    /// Removed ranges, sorted by their first offset. A later `gap` line with
    /// the same `from` replaced the earlier one when `open` read `meta`.
    gaps: Vec<(u64, u64)>,
    limits: LogLimits,
}

/// The writer of one log. One per terminal.
pub struct ByteLog {
    shared: Arc<Mutex<Shared>>,
    dir: PathBuf,
    limits: LogLimits,
    meta: File,
    end: u64,
    /// The open segment file. `None` until the first byte of a segment is
    /// written, so that an empty log leaves no empty file behind.
    file: Option<File>,
    /// The offset of the first byte of the open segment.
    seg_start: u64,
    /// The UTC day of the last `day` record, or `u64::MAX` when there is none.
    day: u64,
    /// The offset of the last `day` record.
    day_start: u64,
    /// The `to` of the current day's gap, once the daily limit removed bytes.
    /// The gap of the current day: whole segments, from its first byte to
    /// the byte after its last.
    day_gap: Option<(u64, u64)>,
}

/// A reader of one log. Cheap to clone. Sees every byte once `append`
/// returned.
#[derive(Clone)]
pub struct LogReader {
    shared: Arc<Mutex<Shared>>,
}

fn lock(shared: &Arc<Mutex<Shared>>) -> Result<MutexGuard<'_, Shared>, LogError> {
    shared
        .lock()
        .map_err(|_| LogError::Io(io::Error::other("the log lock was poisoned")))
}

/// The path of the segment whose first byte is at `start`.
fn seg_path(dir: &Path, start: u64) -> PathBuf {
    dir.join(format!("{start:020}.seg"))
}

/// The start offsets of every segment file in `dir`, sorted.
fn segment_starts(dir: &Path) -> Result<Vec<u64>, LogError> {
    let mut starts = Vec::new();
    for entry in fs::read_dir(dir)? {
        let entry = entry?;
        let name = entry.file_name();
        let name = name.to_string_lossy();
        if let Some(stem) = name.strip_suffix(".seg")
            && let Ok(start) = stem.parse::<u64>()
        {
            starts.push(start);
        }
    }
    starts.sort_unstable();
    Ok(starts)
}

/// The end of the log, from the segment files alone: the start offset of the
/// last segment plus the length of that file.
fn end_of_files(dir: &Path) -> Result<u64, LogError> {
    match segment_starts(dir)?.last() {
        Some(&last) => Ok(last + fs::metadata(seg_path(dir, last))?.len()),
        None => Ok(0),
    }
}

/// Adds a gap, or replaces the `to` of an earlier gap with the same `from`.
fn set_gap(gaps: &mut Vec<(u64, u64)>, from: u64, to: u64) {
    match gaps.iter_mut().find(|g| g.0 == from) {
        Some(gap) => gap.1 = to,
        None => gaps.push((from, to)),
    }
}

/// Writes one whole record line with a single `write_all`.
fn write_meta_line(meta: &mut File, line: &str) -> Result<(), LogError> {
    let mut text = String::with_capacity(line.len() + 1);
    text.push_str(line);
    text.push('\n');
    meta.write_all(text.as_bytes())?;
    Ok(())
}

fn corrupt(line: &str) -> LogError {
    LogError::Corrupt(line.to_string())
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
        fs::create_dir_all(dir)?;
        let meta_path = dir.join("meta");
        let existed = meta_path.exists();
        let raw = if existed { fs::read(&meta_path)? } else { Vec::new() };

        // A last line with no line end is a write a crash cut off: cut the
        // file back to the end of its last whole line.
        let mut valid_len = raw.len();
        if valid_len > 0 && raw[valid_len - 1] != b'\n' {
            valid_len = match raw.iter().rposition(|&b| b == b'\n') {
                Some(at) => at + 1,
                None => 0,
            };
        }

        let mut meta = OpenOptions::new().read(true).append(true).create(true).open(&meta_path)?;
        if valid_len < raw.len() {
            meta.set_len(valid_len as u64)?;
        }

        let text = std::str::from_utf8(&raw[..valid_len]).map_err(|_| LogError::Corrupt("meta is not text".to_string()))?;

        let mut epoch_n: u32 = 0;
        let mut last_line: Option<&str> = None;
        let mut gaps: Vec<(u64, u64)> = Vec::new();
        let mut day_rec: Option<(u64, u64)> = None;
        for line in text.lines() {
            if line.is_empty() {
                continue;
            }
            last_line = Some(line);
            let mut parts = line.split_whitespace();
            let kind = parts.next().ok_or_else(|| corrupt(line))?;
            match kind {
                "epoch" => {
                    epoch_n = parts.next().ok_or_else(|| corrupt(line))?.parse().map_err(|_| corrupt(line))?;
                    let _offset: u64 = parts.next().ok_or_else(|| corrupt(line))?.parse().map_err(|_| corrupt(line))?;
                    parts.next().ok_or_else(|| corrupt(line))?;
                }
                "day" => {
                    let day: u64 = parts.next().ok_or_else(|| corrupt(line))?.parse().map_err(|_| corrupt(line))?;
                    let offset: u64 = parts.next().ok_or_else(|| corrupt(line))?.parse().map_err(|_| corrupt(line))?;
                    day_rec = Some((day, offset));
                }
                "gap" => {
                    let from: u64 = parts.next().ok_or_else(|| corrupt(line))?.parse().map_err(|_| corrupt(line))?;
                    let to: u64 = parts.next().ok_or_else(|| corrupt(line))?.parse().map_err(|_| corrupt(line))?;
                    set_gap(&mut gaps, from, to);
                }
                "open" => {}
                "clean" => {
                    let _offset: u64 = parts.next().ok_or_else(|| corrupt(line))?.parse().map_err(|_| corrupt(line))?;
                }
                _ => return Err(corrupt(line)),
            }
        }
        gaps.sort_unstable();

        let end = end_of_files(dir)?;
        let clean = last_line == Some(format!("clean {end}").as_str());

        let epoch = if !existed {
            1
        } else if clean {
            epoch_n.max(1)
        } else {
            next_epoch(epoch_n)?
        };

        if !existed {
            write_meta_line(&mut meta, "epoch 1 0 new")?;
        } else if !clean {
            write_meta_line(&mut meta, &format!("epoch {epoch} {end} crash"))?;
        }
        // `open` is always the last record, so a later crash is seen.
        write_meta_line(&mut meta, "open")?;
        meta.sync_all()?;

        let (day, day_start) = day_rec.unwrap_or((u64::MAX, 0));
        // The gap of the current day is the last one that starts in it.
        let day_gap = if day == u64::MAX {
            None
        } else {
            gaps.iter().rfind(|g| g.0 >= day_start).copied()
        };

        let seg = limits.segment_bytes;
        let mut seg_start = end;
        let file = if end != 0 && end % seg != 0 {
            seg_start = (end / seg) * seg;
            Some(OpenOptions::new().append(true).open(seg_path(dir, seg_start))?)
        } else {
            None
        };

        let shared = Arc::new(Mutex::new(Shared {
            dir: dir.to_path_buf(),
            epoch,
            end,
            gaps,
            limits,
        }));
        let log = ByteLog {
            shared,
            dir: dir.to_path_buf(),
            limits,
            meta,
            end,
            file,
            seg_start,
            day,
            day_start,
            day_gap,
        };
        Ok(Opened {
            log,
            created: !existed,
            clean,
        })
    }

    /// The current epoch. The first one is 1.
    pub fn epoch(&self) -> u32 {
        self.shared.lock().map(|s| s.epoch).unwrap_or(0)
    }

    /// The offset of the next byte.
    pub fn end(&self) -> u64 {
        self.end
    }

    /// Starts a new epoch at the end, with the record `epoch <n> <end> new`,
    /// and returns it. For a new process on an old terminal. It flushes
    /// `meta` to disk before it returns.
    pub fn begin_epoch(&mut self) -> Result<u32, LogError> {
        let epoch = next_epoch(lock(&self.shared)?.epoch)?;
        write_meta_line(&mut self.meta, &format!("epoch {epoch} {} new", self.end))?;
        self.meta.sync_all()?;
        lock(&self.shared)?.epoch = epoch;
        Ok(epoch)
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
        let start = self.end;
        if bytes.is_empty() {
            return Ok(start);
        }

        let day = now_unix_s / 86_400;
        if day != self.day {
            write_meta_line(&mut self.meta, &format!("day {day} {}", self.end))?;
            self.day = day;
            self.day_start = self.end;
            self.day_gap = None;
        }

        self.write_bytes(bytes)?;
        self.enforce_day_limit()?;
        Ok(start)
    }

    /// A reader of this log.
    pub fn reader(&self) -> LogReader {
        LogReader {
            shared: self.shared.clone(),
        }
    }

    /// The clean stop: flushes the files to disk and appends the record
    /// `clean <end>`.
    pub fn close_clean(mut self) -> Result<(), LogError> {
        if let Some(file) = self.file.as_ref() {
            file.sync_all()?;
        }
        self.meta.sync_all()?;
        write_meta_line(&mut self.meta, &format!("clean {}", self.end))?;
        self.meta.sync_all()?;
        Ok(())
    }

    /// Writes `bytes`, splitting them at segment borders. The shared end is
    /// published only after the bytes of each chunk are in the file.
    fn write_bytes(&mut self, bytes: &[u8]) -> Result<(), LogError> {
        let mut rest = bytes;
        while !rest.is_empty() {
            let pos = self.end - self.seg_start;
            if pos == self.limits.segment_bytes {
                self.seg_start = self.end;
                if let Some(file) = self.file.take() {
                    file.sync_all()?;
                }
                continue;
            }
            let space = self.limits.segment_bytes - pos;
            let n = std::cmp::min(space, rest.len() as u64) as usize;
            {
                let file = self.segment_file()?;
                file.write_all(&rest[..n])?;
            }
            self.end += n as u64;
            rest = &rest[n..];
            lock(&self.shared)?.end = self.end;
        }
        Ok(())
    }

    /// The open segment file, made on the first byte of its segment.
    fn segment_file(&mut self) -> Result<&mut File, LogError> {
        if self.file.is_none() {
            let file = OpenOptions::new()
                .create(true)
                .append(true)
                .open(seg_path(&self.dir, self.seg_start))?;
            self.file = Some(file);
        }
        match self.file.as_mut() {
            Some(file) => Ok(file),
            None => Err(LogError::Io(io::Error::other("the open segment file is missing"))),
        }
    }

    /// Removes whole segment files in the middle of the day, keeping the
    /// first and the last half of `day_limit_bytes`, and records the gap.
    /// Over the daily limit, whole segments between the first half and the
    /// last half of the limit go. The gap is exactly those segments, so its
    /// record is written one time for each segment that goes, and a reader
    /// finds every byte outside the gap on disk.
    fn enforce_day_limit(&mut self) -> Result<(), LogError> {
        let limit = self.limits.day_limit_bytes;
        let seg = self.limits.segment_bytes;
        if limit == 0 || seg == 0 || self.end - self.day_start <= limit {
            return Ok(());
        }
        let half = limit / 2;
        // The first segment that starts at or after the end of the first half.
        let first = (self.day_start + half).div_ceil(seg) * seg;
        // Segments that end at or before the start of the last half can go.
        let keep_from = ((self.end - half) / seg) * seg;
        let (from, done) = self.day_gap.unwrap_or((first, first));
        if keep_from <= done {
            return Ok(());
        }
        // The record first, on disk, then the files.
        write_meta_line(&mut self.meta, &format!("gap {from} {keep_from}"))?;
        self.meta.sync_all()?;
        set_gap(&mut lock(&self.shared)?.gaps, from, keep_from);
        self.day_gap = Some((from, keep_from));
        let mut start = done;
        while start < keep_from {
            match fs::remove_file(seg_path(&self.dir, start)) {
                Ok(()) => tracing::debug!(start, "log segment removed by the daily limit"),
                Err(error) if error.kind() == io::ErrorKind::NotFound => {}
                Err(error) => return Err(error.into()),
            }
            start += seg;
        }
        Ok(())
    }
}

impl LogReader {
    /// The current epoch of the log.
    pub fn epoch(&self) -> u32 {
        self.shared.lock().map(|s| s.epoch).unwrap_or(0)
    }

    /// The offset of the next byte that `append` will write.
    pub fn end(&self) -> u64 {
        self.shared.lock().map(|s| s.end).unwrap_or(0)
    }

    /// Reads bytes that start at offset `from` into `buf` and returns how
    /// many. It can return fewer than `buf.len()`: it stops at the end of a
    /// segment and before a gap. `Ok(0)` when `from` is the end or past it.
    /// `LogError::Gap` when the byte at `from` was removed.
    pub fn read(&self, from: u64, buf: &mut [u8]) -> Result<usize, LogError> {
        // Decide under the lock, read the file without it: a slow disk must
        // not hold up the writer.
        let (path, at, n) = {
            let shared = lock(&self.shared)?;
            if from >= shared.end {
                return Ok(0);
            }
            if let Some(gap) = shared.gaps.iter().find(|g| g.0 <= from && from < g.1) {
                return Err(LogError::Gap { resume_at: gap.1 });
            }
            let seg = shared.limits.segment_bytes;
            let seg_start = (from / seg) * seg;
            let mut limit = (buf.len() as u64).min(shared.end - from).min(seg_start + seg - from);
            if let Some(gap) = shared.gaps.iter().find(|g| g.0 > from) {
                limit = limit.min(gap.0 - from);
            }
            (seg_path(&shared.dir, seg_start), from - seg_start, limit as usize)
        };
        if n == 0 {
            return Ok(0);
        }
        let mut file = match File::open(&path) {
            Ok(file) => file,
            // The daily limit removed the segment between the check and now.
            Err(error) if error.kind() == io::ErrorKind::NotFound => {
                let shared = lock(&self.shared)?;
                return match shared.gaps.iter().find(|g| g.0 <= from && from < g.1) {
                    Some(gap) => Err(LogError::Gap { resume_at: gap.1 }),
                    None => Err(error.into()),
                };
            }
            Err(error) => return Err(error.into()),
        };
        file.seek(SeekFrom::Start(at))?;
        let mut total = 0;
        while total < n {
            let got = file.read(&mut buf[total..n])?;
            if got == 0 {
                break;
            }
            total += got;
        }
        Ok(total)
    }

    /// True when every byte from `from` to the end is in the log: no gap
    /// starts or lies in that range.
    pub fn is_whole(&self, from: u64) -> bool {
        match self.shared.lock() {
            Ok(shared) => !shared.gaps.iter().any(|g| g.1 > from && g.0 < shared.end),
            Err(_) => false,
        }
    }
}

#[cfg(test)]
mod tests {
    use std::path::Path;

    use super::{ByteLog, LogError, LogLimits};

    const DAY: u64 = 86_400;
    /// 11 Nov 2026, 00:00:10 UTC.
    const NOW: u64 = 20_768 * DAY + 10;

    fn small() -> LogLimits {
        LogLimits {
            segment_bytes: 100,
            day_limit_bytes: 1_000,
        }
    }

    fn pattern(from: u64, len: usize) -> Vec<u8> {
        (from..from + len as u64).map(|i| (i % 251) as u8).collect()
    }

    fn meta(dir: &Path) -> String {
        std::fs::read_to_string(dir.join("meta")).expect("the meta file")
    }

    fn read_all(reader: &super::LogReader, from: u64, to: u64) -> Vec<u8> {
        let mut out = Vec::new();
        let mut at = from;
        while at < to {
            let mut buf = vec![0u8; (to - at) as usize];
            let n = reader.read(at, &mut buf).expect("read");
            assert!(n > 0, "read returned 0 at {at}");
            out.extend_from_slice(&buf[..n]);
            at += n as u64;
        }
        out
    }

    #[test]
    fn e04_one_append_crosses_two_segment_borders() {
        let dir = tempfile::tempdir().expect("temp dir");
        let mut log = ByteLog::open(dir.path(), small()).expect("open").log;
        let data = pattern(0, 250);
        assert_eq!(log.append(&data, NOW).expect("one big append"), 0);
        assert_eq!(log.end(), 250);
        assert_eq!(read_all(&log.reader(), 0, 250), data);

        let mut names: Vec<String> = std::fs::read_dir(dir.path())
            .expect("read dir")
            .map(|e| e.expect("entry").file_name().into_string().expect("utf-8"))
            .filter(|n| n.ends_with(".seg"))
            .collect();
        names.sort();
        assert_eq!(
            names,
            ["00000000000000000000.seg", "00000000000000000100.seg", "00000000000000000200.seg",]
        );
    }

    #[test]
    fn e04_a_day_change_inside_a_segment_writes_its_own_record() {
        let dir = tempfile::tempdir().expect("temp dir");
        let mut log = ByteLog::open(dir.path(), small()).expect("open").log;
        log.append(&pattern(0, 150), NOW).expect("day one");
        log.append(&pattern(150, 100), NOW + DAY).expect("day two");
        log.append(&pattern(250, 100), NOW + DAY).expect("still day two");

        let text = meta(dir.path());
        assert!(text.lines().any(|l| l == format!("day {} 150", NOW / DAY + 1)), "meta: {text:?}");
        assert!(log.reader().is_whole(0), "900 bytes in two days: nothing was removed");
        assert_eq!(read_all(&log.reader(), 0, 350), pattern(0, 350));
    }

    #[test]
    fn e04_a_reopen_after_the_limit_removed_segments_keeps_the_gap() {
        let dir = tempfile::tempdir().expect("temp dir");
        let mut log = ByteLog::open(dir.path(), small()).expect("open").log;
        for at in (0..3_000).step_by(100) {
            log.append(&pattern(at, 100), NOW).expect("append");
        }
        let mut buf = [0u8; 10];
        let resume_at = match log.reader().read(1_000, &mut buf) {
            Err(LogError::Gap { resume_at }) => resume_at,
            other => panic!("expected a gap, got {other:?}"),
        };
        log.close_clean().expect("clean stop");

        let log = ByteLog::open(dir.path(), small()).expect("open again").log;
        let reader = log.reader();
        assert_eq!(reader.end(), 3_000, "the removed bytes still count");
        match reader.read(1_000, &mut buf) {
            Err(LogError::Gap { resume_at: after }) => assert_eq!(after, resume_at),
            other => panic!("the gap must survive, got {other:?}"),
        }
        assert_eq!(read_all(&reader, 0, 500), pattern(0, 500), "the first half of the day stays");
        assert_eq!(read_all(&reader, 2_500, 3_000), pattern(2_500, 500), "the last half stays");
        assert!(!reader.is_whole(0));
    }

    #[test]
    fn e04_a_line_cut_off_in_the_middle_is_removed_like_a_corrupt_last_line() {
        let dir = tempfile::tempdir().expect("temp dir");
        let mut log = ByteLog::open(dir.path(), small()).expect("open").log;
        log.append(&pattern(0, 50), NOW).expect("append");
        log.close_clean().expect("clean stop");

        // If this partial line were parsed, it would be corrupt. It is a
        // write a crash cut off, so `open` removes it and goes on.
        let path = dir.path().join("meta");
        let mut text = std::fs::read_to_string(&path).expect("meta");
        text.push_str("epoch not a number");
        std::fs::write(&path, &text).expect("write");

        let opened = ByteLog::open(dir.path(), small()).expect("a cut line is not damage");
        assert!(opened.clean, "the whole line before the cut was a clean stop");
        let mut log = opened.log;
        assert_eq!(log.end(), 50);
        log.append(b"more", NOW).expect("append");
        let text = meta(dir.path());
        assert!(!text.contains("epoch not a number"), "meta: {text:?}");
        log.close_clean().expect("clean stop");
        ByteLog::open(dir.path(), small()).expect("open again");
    }
}
