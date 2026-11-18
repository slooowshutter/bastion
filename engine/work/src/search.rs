//! Card E901. Search in the files of a workspace: `search_files`
//! (CONTRACTS-9.md sections 1 and 2).
//!
//! **Who calls.** The engine (`review.rs`) finds the workspace, checks that
//! it is `READY`, and calls `search_files` with the folder of the workspace,
//! the row of its project and the environment of the project.
//!
//! **Two ways to find the lines.** A project of kind `GIT`: one run of
//! `git grep`, whose output is read as it comes (2.1). A project of kind
//! `FOLDER`: the files that `list_files` gives, each opened with the rules
//! of `read_file` and scanned off the runtime (2.2). Both give each line to
//! `Found`, which finds its matches by rule 1.1.5, counts them, and keeps
//! the lines that fit (1.1.3).
//!
//! **Errors hold no path of the host.** What git printed, and the cause of
//! a file that could not be read, go to the log only.

use std::io::Read;
use std::path::Path;
use std::process::Stdio;
use std::time::Instant;

use pitwall_core::EngineError;
use pitwall_core::limits::{
    BINARY_SNIFF_BYTES, FILE_READ_MAX_BYTES, SEARCH_COUNT_MAX, SEARCH_LINE_MAX_BYTES, SEARCH_LINE_SCAN_MAX_BYTES, SEARCH_LINES_MAX,
    SEARCH_QUERY_MAX_BYTES, SEARCH_QUERY_MIN_CHARS, SEARCH_RESULT_BYTES, SEARCH_TIMEOUT, TOOL_DRAIN, TOOL_OUTPUT_MAX_BYTES,
};
use pitwall_protocol::pb;
use pitwall_protocol::pb::ErrorCode;
use pitwall_store::ProjectRow;
use prost::Message;
use tokio::io::AsyncReadExt;
use tokio::process::{Child, ChildStderr};
use tracing::warn;

use crate::files;
use crate::git::Env;
use crate::tools::{self, Tools};

/// The message of `TOOL_FAILED` when `git grep` failed (2.1). What git
/// printed goes to the log only (CONTRACTS-6.md section 2).
const SEARCH_FAILED: &str = "git could not search";

/// `search_files` (CONTRACTS-9.md 1.1): every line of the workspace that
/// holds `query`, as plain text with no regard to case.
///
/// 1. `query` above `SEARCH_QUERY_MAX_BYTES`, or with a control character
///    (`char::is_control`: NUL, `\n`, `\r` and the others):
///    `INVALID_ARGUMENT`.
/// 2. Trimmed at both ends, fewer than `SEARCH_QUERY_MIN_CHARS` characters:
///    an empty result with `complete` true, and nothing runs.
/// 3. A project of kind `FOLDER`: the walk and the scan of 2.2. Any other:
///    `git grep` (2.1). `tmp` is the folder that `list_files` wants.
/// 4. The counts, the lines that fit, and `complete` false when the count
///    stopped at `SEARCH_COUNT_MAX` matching lines or at `SEARCH_TIMEOUT`.
pub async fn search_files(
    tools: &Tools,
    workspace: &Path,
    project: &ProjectRow,
    env: &Env,
    tmp: &Path,
    query: &str,
) -> Result<pb::SearchResults, EngineError> {
    if query.len() > SEARCH_QUERY_MAX_BYTES {
        return Err(EngineError::invalid("the search text is too long"));
    }
    if query.chars().any(char::is_control) {
        return Err(EngineError::invalid("the search text holds a line end or a control character"));
    }
    let query = query.trim();
    if query.chars().count() < SEARCH_QUERY_MIN_CHARS {
        return Ok(Found::new().results);
    }
    let stop = Stop {
        count_max: SEARCH_COUNT_MAX,
        deadline: Instant::now() + SEARCH_TIMEOUT,
    };
    let found = if project.kind == pb::ProjectKind::Folder {
        search_folder(tools, workspace, project, env, tmp, query, stop).await?
    } else {
        search_git(tools, workspace, env, query, stop).await?
    };
    Ok(found.results)
}

/// Where a search stops before its end, and says so with `complete` false.
/// A search uses `SEARCH_COUNT_MAX` and `SEARCH_TIMEOUT`; a test passes
/// smaller ones.
#[derive(Debug, Clone, Copy)]
struct Stop {
    /// Matching lines that are counted. One more stops the search.
    count_max: usize,
    deadline: Instant,
}

// ------------------------------------------------------------ 1.1.5 matching

/// The key of a character by rule 1.1.5: its lowercase when that is one
/// character; else the character itself, marked so that it equals only
/// itself (`İ`, whose lowercase is `i` and a dot above). Two characters
/// match when their keys are equal.
fn key(c: char) -> u32 {
    if c.is_ascii() {
        return u32::from(c.to_ascii_lowercase());
    }
    let mut lower = c.to_lowercase();
    match (lower.next(), lower.next()) {
        (Some(one), None) => u32::from(one),
        // A `char` is below 2^21: the mark cannot be a key of another.
        _ => u32::from(c) | 1 << 31,
    }
}

/// The query as rule 1.1.5 compares it: one key for each character, and
/// the table of a Knuth-Morris-Pratt search, so that a line of
/// `SEARCH_LINE_SCAN_MAX_BYTES` takes one pass, whatever the query.
#[derive(Debug, Clone)]
struct Needle {
    keys: Vec<u32>,
    /// `back[i]`: the length of the longest part of `keys[..=i]` that is
    /// both a start and an end of it, and shorter than it.
    back: Vec<usize>,
}

impl Needle {
    fn new(query: &str) -> Needle {
        let keys: Vec<u32> = query.chars().map(key).collect();
        let mut back = vec![0; keys.len()];
        let mut k = 0;
        for i in 1..keys.len() {
            while k > 0 && keys[i] != keys[k] {
                k = back[k - 1];
            }
            if keys[i] == keys[k] {
                k += 1;
            }
            back[i] = k;
        }
        Needle { keys, back }
    }

    /// The matches in `text`, as ranges of bytes: in order, not
    /// overlapping (the next starts after the end of the one before, as
    /// the web's `indexOf(needle, from + needle.length)`), each covering
    /// whole characters.
    fn find(&self, text: &str) -> Vec<(usize, usize)> {
        let m = self.keys.len();
        let mut ranges = Vec::new();
        if m == 0 {
            return ranges;
        }
        // The starts of the last `m` characters: where a match begins.
        let mut starts = vec![0usize; m];
        let mut k = 0;
        for (i, (at, c)) in text.char_indices().enumerate() {
            starts[i % m] = at;
            let key = key(c);
            while k > 0 && key != self.keys[k] {
                k = self.back[k - 1];
            }
            if key == self.keys[k] {
                k += 1;
            }
            if k == m {
                ranges.push((starts[(i + 1) % m], at + c.len_utf8()));
                k = 0;
            }
        }
        ranges
    }
}

/// `at`, or up to 3 bytes less, so that a cut of `bytes` there splits no
/// character of UTF-8 (a byte `10xxxxxx` only continues a character).
fn char_floor(bytes: &[u8], at: usize) -> usize {
    if at >= bytes.len() {
        return bytes.len();
    }
    let mut cut = at;
    while cut > at.saturating_sub(3) && bytes[cut] & 0xC0 == 0x80 {
        cut -= 1;
    }
    cut
}

/// The length of a field of tag 1 to 15 that holds `len` bytes: the tag,
/// the length, the bytes.
fn field_len(len: usize) -> usize {
    1 + prost::length_delimiter_len(len) + len
}

// ------------------------------------------------- 1.1.3 counts and budgets

/// What a search found: the counts, and the lines that fit (1.1.3). The
/// lines come in path and line order, one file after the other.
struct Found {
    results: pb::SearchResults,
    /// A line did not fit: no line is added after it.
    full: bool,
    /// Lines in `results.files`.
    lines: usize,
    /// Encoded bytes of the files before the last one, each as a field of
    /// `files`.
    closed_bytes: usize,
    /// Encoded bytes of the last file, as a message.
    last_bytes: usize,
    /// The path of the last file with a match, to count the files.
    last_path: String,
}

impl Found {
    fn new() -> Found {
        Found {
            results: pb::SearchResults {
                complete: true,
                ..Default::default()
            },
            full: false,
            lines: 0,
            closed_bytes: 0,
            last_bytes: 0,
            last_path: String::new(),
        }
    }

    /// One line of the file `path`, number `number`. `raw` is its bytes
    /// without the line end; only the first `SEARCH_LINE_SCAN_MAX_BYTES` of
    /// them are scanned, so a caller can keep one byte more and drop the
    /// rest (1.1 rule 6). A line with a match is counted, and added when
    /// it fits. False when the count stops: `count_max` matching lines were
    /// counted, and this is one more.
    fn line(&mut self, needle: &Needle, path: &str, number: u32, raw: &[u8], count_max: usize) -> bool {
        let scanned = &raw[..char_floor(raw, SEARCH_LINE_SCAN_MAX_BYTES)];
        // A line that is not UTF-8 is read with U+FFFD in place of each
        // bad byte: `text` is a string, and the ranges are in its bytes.
        let text = String::from_utf8_lossy(scanned);
        let ranges = needle.find(&text);
        if ranges.is_empty() {
            return true;
        }
        if self.results.line_count as usize >= count_max {
            self.results.complete = false;
            return false;
        }
        self.results.line_count += 1;
        self.results.match_count = self.results.match_count.saturating_add(ranges.len() as u32);
        if self.last_path != path {
            self.results.file_count += 1;
            self.last_path = path.to_string();
        }
        if !self.full {
            self.add(path, number, &text, raw.len() > scanned.len(), &ranges);
        }
        true
    }

    /// Adds a line to `files`, or stops the list when it would pass
    /// `SEARCH_LINES_MAX` lines or `SEARCH_RESULT_BYTES` of encoded `files`.
    fn add(&mut self, path: &str, number: u32, line: &str, longer: bool, ranges: &[(usize, usize)]) {
        if self.lines >= SEARCH_LINES_MAX {
            self.full = true;
            return;
        }
        let end = line.floor_char_boundary(SEARCH_LINE_MAX_BYTES);
        let entry = pb::SearchLine {
            line: number,
            text: line[..end].to_string(),
            ranges: ranges
                .iter()
                .take_while(|(_, stop)| *stop <= end)
                .map(|&(start, stop)| pb::SearchRange {
                    start: start as u32,
                    end: stop as u32,
                })
                .collect(),
            cut: longer || end < line.len(),
        };
        let files = &mut self.results.files;
        let same = files.last().is_some_and(|file| file.path == path);
        let (closed, last) = if same {
            (self.closed_bytes, self.last_bytes + field_len(entry.encoded_len()))
        } else {
            let closed = self.closed_bytes + if files.is_empty() { 0 } else { field_len(self.last_bytes) };
            (closed, field_len(path.len()) + field_len(entry.encoded_len()))
        };
        if closed + field_len(last) > SEARCH_RESULT_BYTES {
            self.full = true;
            return;
        }
        if !same {
            files.push(pb::SearchFile {
                path: path.to_string(),
                lines: Vec::new(),
            });
        }
        if let Some(file) = files.last_mut() {
            file.lines.push(entry);
        }
        (self.closed_bytes, self.last_bytes) = (closed, last);
        self.lines += 1;
    }
}

// --------------------------------------------------------------- 2.1 git

/// The output of `git grep -n -z`, read as it comes: each record is
/// `<path>\0<line number>\0<text>\n`. The path cannot hold a NUL, and the
/// text cannot hold a `\n`. Only the first `SEARCH_LINE_SCAN_MAX_BYTES + 1`
/// bytes of a text are kept: the rest of a long line is never scanned.
#[derive(Default)]
struct Records {
    /// 0: in the path, 1: in the line number, 2: in the text.
    field: u8,
    path: Vec<u8>,
    number: Vec<u8>,
    text: Vec<u8>,
    /// Bytes of the text were not kept.
    dropped: bool,
}

impl Records {
    /// Reads the next bytes of the output, and gives each whole record to
    /// `each`: its path, its line number and its text without the line end
    /// (a `\r` before the `\n` too). False when `each` said to stop.
    fn feed(&mut self, mut bytes: &[u8], each: &mut impl FnMut(&[u8], &[u8], &[u8]) -> bool) -> bool {
        while !bytes.is_empty() {
            let end = if self.field < 2 { 0 } else { b'\n' };
            let (part, done) = match bytes.iter().position(|&byte| byte == end) {
                Some(at) => (&bytes[..at], Some(at + 1)),
                None => (bytes, None),
            };
            match self.field {
                0 => self.path.extend_from_slice(part),
                1 => self.number.extend_from_slice(part),
                _ => {
                    let room = (SEARCH_LINE_SCAN_MAX_BYTES + 1).saturating_sub(self.text.len());
                    self.dropped |= part.len() > room;
                    self.text.extend_from_slice(&part[..part.len().min(room)]);
                }
            }
            let Some(next) = done else {
                return true;
            };
            bytes = &bytes[next..];
            if self.field < 2 {
                self.field += 1;
                continue;
            }
            if !self.dropped && self.text.last() == Some(&b'\r') {
                self.text.pop();
            }
            let go_on = each(&self.path, &self.number, &self.text);
            *self = Records::default();
            if !go_on {
                return false;
            }
        }
        true
    }
}

/// 2.1: one run of `git grep` in the folder of the workspace, with the
/// environment of the project, as `list_files` runs git. Its output is
/// read as it comes, and each line goes to `Found` by rule 1.1.5. At the
/// count or at the deadline git and what it started are stopped, and what
/// was read is the answer, with `complete` false.
///
/// Git gives the files in the byte order of their paths, and the lines of
/// each in order: the result needs that order, and does not sort.
async fn search_git(tools: &Tools, workspace: &Path, env: &Env, query: &str, stop: Stop) -> Result<Found, EngineError> {
    let args = [
        "-c",
        "core.quotePath=false",
        "grep",
        "--no-color",
        "-I",
        "-n",
        "-z",
        "-i",
        "-F",
        "--untracked",
        "--exclude-standard",
        "--no-recurse-submodules",
        "-e",
        query,
        "--",
    ];
    let mut child = tools::command(&tools.git, &args, workspace, env)
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        // Its own group, so that a stop also ends what it started, as
        // `tools::run` does at its time limit.
        .process_group(0)
        .kill_on_drop(true)
        .spawn()
        .map_err(|error| search_failed(format!("git grep did not start: {error}")))?;
    let said = tokio::spawn(read_said(child.stderr.take()));
    let deadline = tokio::time::Instant::from_std(stop.deadline);
    let needle = Needle::new(query);
    let mut found = Found::new();
    let status = match read_records(&mut child, &needle, &mut found, stop).await {
        Ok(Reading::End { output }) => match tokio::time::timeout_at(deadline, child.wait()).await {
            Ok(Ok(status)) => Some((status, output)),
            Ok(Err(error)) => {
                stop_child(&mut child).await;
                said.abort();
                return Err(search_failed(error));
            }
            Err(_) => None,
        },
        Ok(Reading::Stopped) => None,
        Err(error) => {
            stop_child(&mut child).await;
            said.abort();
            return Err(search_failed(error));
        }
    };
    let Some((status, output)) = status else {
        // The count or the time stopped the search before git ended.
        stop_child(&mut child).await;
        said.abort();
        found.results.complete = false;
        return Ok(found);
    };
    match status.code() {
        Some(0) => Ok(found),
        // No line holds the text.
        Some(1) if !output => Ok(found),
        code => {
            let said = match tokio::time::timeout(TOOL_DRAIN, said).await {
                Ok(Ok(said)) => said,
                _ => String::new(),
            };
            Err(search_failed(format!("git grep ended with {code:?}: {}", said.trim())))
        }
    }
}

/// How the reading of the output of git ended.
enum Reading {
    /// The end of the output. `output`: git printed something.
    End { output: bool },
    /// The count or the deadline stopped the reading first.
    Stopped,
}

/// Reads the output of git to its end, into `found`.
async fn read_records(child: &mut Child, needle: &Needle, found: &mut Found, stop: Stop) -> Result<Reading, std::io::Error> {
    let Some(mut stdout) = child.stdout.take() else {
        return Err(std::io::Error::other("git grep has no output pipe"));
    };
    let deadline = tokio::time::Instant::from_std(stop.deadline);
    let mut records = Records::default();
    let mut buf = vec![0u8; 64 * 1024];
    let mut output = false;
    let mut each = |path: &[u8], number: &[u8], text: &[u8]| {
        // 1.1 rule 4: a path that is not UTF-8 is left out, and not counted.
        let Ok(path) = std::str::from_utf8(path) else {
            return true;
        };
        let Some(number) = std::str::from_utf8(number).ok().and_then(|number| number.parse::<u32>().ok()) else {
            warn!("git grep gave a line with no number: it is left out");
            return true;
        };
        found.line(needle, path, number, text, stop.count_max)
    };
    loop {
        let read = match tokio::time::timeout_at(deadline, stdout.read(&mut buf)).await {
            Ok(read) => read?,
            Err(_) => return Ok(Reading::Stopped),
        };
        if read == 0 {
            return Ok(Reading::End { output });
        }
        output = true;
        if !records.feed(&buf[..read], &mut each) {
            return Ok(Reading::Stopped);
        }
    }
}

/// Stops git and what it started: a kill of its whole group, as
/// `tools::run` does at its time limit. Then waits for it, so that no
/// zombie stays.
async fn stop_child(child: &mut Child) {
    if let Some(group) = child.id().and_then(|pid| rustix::process::Pid::from_raw(pid as i32))
        && let Err(error) = rustix::process::kill_process_group(group, rustix::process::Signal::KILL)
    {
        warn!(%error, "git grep could not be stopped");
    }
    if let Err(error) = child.wait().await {
        warn!(%error, "the end of git grep could not be read");
    }
}

/// What git printed on its error pipe, read to the end so that git never
/// waits on a full pipe. The last `TOOL_OUTPUT_MAX_BYTES` are kept, for
/// the log.
async fn read_said(pipe: Option<ChildStderr>) -> String {
    let Some(mut pipe) = pipe else {
        return String::new();
    };
    let mut said = Vec::new();
    let mut buf = [0u8; 4096];
    loop {
        match pipe.read(&mut buf).await {
            Ok(0) => break,
            Ok(read) => {
                said.extend_from_slice(&buf[..read]);
                if said.len() > 2 * TOOL_OUTPUT_MAX_BYTES {
                    said.drain(..said.len() - TOOL_OUTPUT_MAX_BYTES);
                }
            }
            Err(error) => {
                warn!(%error, "what git grep printed could not be read");
                break;
            }
        }
    }
    String::from_utf8_lossy(&said[said.len().saturating_sub(TOOL_OUTPUT_MAX_BYTES)..]).into_owned()
}

/// `TOOL_FAILED` with the fixed text; the cause goes to the log.
fn search_failed(cause: impl std::fmt::Display) -> EngineError {
    warn!(%cause, "the search failed");
    EngineError::new(ErrorCode::ToolFailed, SEARCH_FAILED)
}

// ------------------------------------------------------------ 2.2 a folder

/// 2.2: no git runs. The files are those that `list_files` gives for the
/// project, page after page, in path order. The files of each page are
/// scanned off the runtime.
async fn search_folder(
    tools: &Tools,
    workspace: &Path,
    project: &ProjectRow,
    env: &Env,
    tmp: &Path,
    query: &str,
    stop: Stop,
) -> Result<Found, EngineError> {
    let needle = Needle::new(query);
    let deadline = tokio::time::Instant::from_std(stop.deadline);
    let mut found = Found::new();
    let mut after = String::new();
    loop {
        let Ok(page) = tokio::time::timeout_at(deadline, files::list_files(tools, workspace, project, env, tmp, &after)).await else {
            found.results.complete = false;
            return Ok(found);
        };
        let page = page?;
        let paths: Vec<String> = page
            .entries
            .iter()
            .filter(|entry| entry.kind == pb::FileKind::File as i32)
            .map(|entry| entry.path.clone())
            .collect();
        let (place, row, needle) = (workspace.to_path_buf(), project.clone(), needle.clone());
        let (back, go_on) = tokio::task::spawn_blocking(move || {
            let go_on = scan_files(&place, &row, &needle, &paths, &mut found, stop);
            (found, go_on)
        })
        .await
        .map_err(|error| EngineError::internal("the search", error))?;
        found = back;
        match page.entries.last() {
            Some(last) if go_on && page.more => after = last.path.clone(),
            _ => return Ok(found),
        }
    }
}

/// Scans the files `paths`, in order, into `found`. False when the search
/// stops: at the count, or at the deadline (then `complete` is false).
fn scan_files(workspace: &Path, project: &ProjectRow, needle: &Needle, paths: &[String], found: &mut Found, stop: Stop) -> bool {
    for path in paths {
        if Instant::now() >= stop.deadline {
            found.results.complete = false;
            return false;
        }
        let bytes = match read_text(workspace, project, path) {
            Ok(Some(bytes)) => bytes,
            Ok(None) => continue,
            Err(error) => {
                warn!(%error, path, "a file was not searched");
                continue;
            }
        };
        for (index, line) in bytes.split(|&byte| byte == b'\n').enumerate() {
            let line = line.strip_suffix(b"\r").unwrap_or(line);
            if !found.line(needle, path, index as u32 + 1, line, stop.count_max) {
                return false;
            }
        }
    }
    true
}

/// The bytes of one file of the walk, opened with the rules of `read_file`
/// (CONTRACTS-6.md 3.1: the path rule, `O_NOFOLLOW`, the inode check).
/// `None`: not searched, because it is not a plain file, is above
/// `FILE_READ_MAX_BYTES`, or holds a NUL in its first `BINARY_SNIFF_BYTES`.
fn read_text(workspace: &Path, project: &ProjectRow, path: &str) -> Result<Option<Vec<u8>>, EngineError> {
    let place = files::resolve(workspace, project, path)?;
    let seen = std::fs::symlink_metadata(&place).map_err(|error| EngineError::internal("a file of the search", error))?;
    if !seen.file_type().is_file() || seen.len() > FILE_READ_MAX_BYTES {
        return Ok(None);
    }
    let file = files::open_checked(&place, &seen)?;
    let mut bytes = Vec::new();
    file.take(FILE_READ_MAX_BYTES + 1)
        .read_to_end(&mut bytes)
        .map_err(|error| EngineError::internal("a file of the search", error))?;
    if bytes.len() as u64 > FILE_READ_MAX_BYTES || bytes.iter().take(BINARY_SNIFF_BYTES).any(|&byte| byte == 0) {
        return Ok(None);
    }
    Ok(Some(bytes))
}
