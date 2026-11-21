//! Card E901. Search in the files of a workspace: `search_files`
//! (CONTRACTS-9.md sections 1 and 2).
//!
//! **Who calls.** The engine (`review.rs`) finds the workspace, checks that
//! it is `READY`, and calls `search_files` with the folder of the workspace,
//! the row of its project and the environment of the project.
//!
//! **Two ways to find the lines.** A project of kind `GIT`: one run of
//! `git grep`, whose output is read as it comes (2.1). A project of kind
//! `FOLDER`: the files of one walk of `list_files` (`walk_folder`), each
//! opened with the rules of `read_file` and scanned off the runtime (2.2). Both give each line to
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
    BINARY_SNIFF_BYTES, FILE_LIST_MAX, FILE_READ_MAX_BYTES, SEARCH_COUNT_MAX, SEARCH_LINE_MAX_BYTES, SEARCH_LINE_SCAN_MAX_BYTES,
    SEARCH_LINES_MAX, SEARCH_QUERY_MAX_BYTES, SEARCH_QUERY_MIN_CHARS, SEARCH_RESULT_BYTES, SEARCH_TIMEOUT, TOOL_DRAIN,
    TOOL_OUTPUT_MAX_BYTES, TOOL_TIMEOUT,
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
///    `git grep` (2.1).
/// 4. The counts, the lines that fit, and `complete` false when the count
///    stopped at `SEARCH_COUNT_MAX` matching lines or at `SEARCH_TIMEOUT`.
pub async fn search_files(
    tools: &Tools,
    workspace: &Path,
    project: &ProjectRow,
    env: &Env,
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
        search_folder(workspace, project, query, stop).await?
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
        // A repository's own config can set `grep.column`, which adds a
        // field to each record.
        "--no-column",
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
    // Git folds the case of ASCII letters only when its character type is
    // not UTF-8 (decision 5 of CONTRACTS-9.md); give it one for this run.
    let mut env_with: Vec<(String, String)> = env.to_vec();
    if !env.iter().any(|(key, _)| key == "LC_ALL" || key == "LC_CTYPE")
        && let Some(locale) = utf8_locale().await
    {
        env_with.push(("LC_CTYPE".to_string(), locale.to_string()));
    }
    let mut child = tools::command(&tools.git, &args, workspace, &env_with)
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

/// The UTF-8 character type of this host, found once with `locale -a`
/// (`None`: the host lists none, or the listing failed, and git keeps the
/// locale it has).
async fn utf8_locale() -> Option<&'static str> {
    static FOUND: tokio::sync::OnceCell<Option<String>> = tokio::sync::OnceCell::const_new();
    FOUND
        .get_or_init(|| async {
            let run = tokio::process::Command::new("locale")
                .arg("-a")
                .stdin(Stdio::null())
                .stderr(Stdio::null())
                .kill_on_drop(true)
                .output();
            let output = match tokio::time::timeout(TOOL_TIMEOUT, run).await {
                Err(_) => {
                    warn!("locale -a ran past {TOOL_TIMEOUT:?}: git grep keeps its locale");
                    return None;
                }
                Ok(Ok(output)) if output.status.success() => output,
                Ok(Ok(output)) => {
                    warn!("locale -a ended with {:?}: git grep keeps its locale", output.status.code());
                    return None;
                }
                Ok(Err(error)) => {
                    warn!("locale -a did not run: {error}: git grep keeps its locale");
                    return None;
                }
            };
            pick_utf8_locale(&String::from_utf8_lossy(&output.stdout), cfg!(target_os = "macos"))
        })
        .await
        .as_deref()
}

/// The locale to use out of the lines of `locale -a`. macOS: `UTF-8`, else
/// `en_US.UTF-8`. Elsewhere: `C.UTF-8`, else `en_US.UTF-8`, else the first
/// name that ends in `.UTF-8` or `.utf8`.
fn pick_utf8_locale(listing: &str, macos: bool) -> Option<String> {
    let names: Vec<&str> = listing.lines().map(str::trim).collect();
    let wanted: &[&str] = if macos {
        &["UTF-8", "en_US.UTF-8"]
    } else {
        &["C.UTF-8", "en_US.UTF-8"]
    };
    if let Some(name) = wanted.iter().find(|name| names.contains(name)) {
        return Some((*name).to_string());
    }
    if macos {
        return None;
    }
    names
        .into_iter()
        .find(|name| {
            let lower = name.to_ascii_lowercase();
            lower.ends_with(".utf-8") || lower.ends_with(".utf8")
        })
        .map(str::to_string)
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

/// 2.2: no git runs. The files are those of one walk of `list_files`
/// (`walk_folder`, at most `FILE_LIST_MAX`), sorted in the byte order of
/// their paths as `list_files` sorts them. The walk and the scan run off
/// the runtime.
async fn search_folder(workspace: &Path, project: &ProjectRow, query: &str, stop: Stop) -> Result<Found, EngineError> {
    let (workspace, project, needle) = (workspace.to_path_buf(), project.clone(), Needle::new(query));
    tokio::task::spawn_blocking(move || {
        let mut items = Vec::new();
        let (mut skipped, mut cut) = (0, false);
        files::walk_folder(&workspace, b"", &project, &mut items, &mut skipped, &mut cut, FILE_LIST_MAX);
        items.sort_by(|a, b| a.path.cmp(&b.path));
        // The walk lists only paths that are UTF-8 (1.1 rule 4).
        let paths: Vec<String> = items.into_iter().filter_map(|item| String::from_utf8(item.path).ok()).collect();
        let mut found = Found::new();
        scan_files(&workspace, &project, &needle, &paths, &mut found, stop);
        found
    })
    .await
    .map_err(|error| EngineError::internal("the search", error))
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

#[cfg(test)]
mod tests {
    use std::path::PathBuf;
    use std::time::Duration;

    use super::*;

    #[test]
    fn e902_the_locale_is_picked_by_host() {
        let list = "C\nPOSIX\nde_DE.utf8\nen_US.UTF-8\nC.UTF-8\n";
        assert_eq!(pick_utf8_locale(list, false).as_deref(), Some("C.UTF-8"));
        assert_eq!(
            pick_utf8_locale("C\nen_US.UTF-8\nde_DE.utf8\n", false).as_deref(),
            Some("en_US.UTF-8")
        );
        assert_eq!(pick_utf8_locale("C\nPOSIX\nde_DE.utf8\n", false).as_deref(), Some("de_DE.utf8"));
        assert_eq!(pick_utf8_locale("C\nPOSIX\n", false), None);
        assert_eq!(pick_utf8_locale("C\nUTF-8\nen_US.UTF-8\n", true).as_deref(), Some("UTF-8"));
        assert_eq!(pick_utf8_locale("C\nen_US.UTF-8\n", true).as_deref(), Some("en_US.UTF-8"));
        assert_eq!(pick_utf8_locale("C\nde_DE.UTF-8\n", true), None);
    }

    fn ranges(query: &str, text: &str) -> Vec<(usize, usize)> {
        Needle::new(query).find(text)
    }

    fn stop(count_max: usize, timeout: Duration) -> Stop {
        Stop {
            count_max,
            deadline: Instant::now() + timeout,
        }
    }

    /// The plain search of rule 1.1.5, one start after the other, that the
    /// table search must agree with.
    fn plain(query: &str, text: &str) -> Vec<(usize, usize)> {
        let keys: Vec<u32> = query.chars().map(key).collect();
        let chars: Vec<(usize, char)> = text.char_indices().collect();
        let mut out = Vec::new();
        let mut i = 0;
        while i + keys.len() <= chars.len() {
            if chars[i..i + keys.len()].iter().map(|&(_, c)| key(c)).eq(keys.iter().copied()) {
                let (at, c) = chars[i + keys.len() - 1];
                out.push((chars[i].0, at + c.len_utf8()));
                i += keys.len();
            } else {
                i += 1;
            }
        }
        out
    }

    #[test]
    fn e901_unit_a_character_matches_by_its_one_lowercase_and_a_longer_one_only_itself() {
        assert_eq!(ranges("ab", "xAbyaBzAB"), [(1, 3), (4, 6), (7, 9)]);
        // Not overlapping: the next match starts after the end of the one before.
        assert_eq!(ranges("aa", "aaaaa"), [(0, 2), (2, 4)]);
        assert_eq!(ranges("abab", "abababab"), [(0, 4), (4, 8)]);
        assert_eq!(ranges("aab", "aaab aab"), [(1, 4), (5, 8)]);
        // `İ` lowercases to two characters: it matches only itself.
        assert_eq!(ranges("İx", "ix İx IX"), [(3, 6)]);
        assert_eq!(ranges("ix", "İx"), []);
        assert_eq!(ranges("İ", "i İ I"), [(2, 4)]);
        // `ẞ` lowercases to `ß`: a range of 8 bytes for a query of 7.
        assert_eq!(ranges("straße", "STRAẞE"), [(0, 8)]);
        assert_eq!(ranges("ÉCLAIR", "un éclair"), [(3, 10)]);
        // Bytes, not characters: a match after an emoji.
        assert_eq!(ranges("needle", "é ß 🙂 NEEDLE"), [(11, 17)]);
        assert_eq!(ranges("ab", ""), []);
    }

    #[test]
    fn e901_unit_the_table_search_finds_what_a_plain_search_finds() {
        let letters = ['a', 'A', 'b', 'é', 'É', 'İ', 'i'];
        let words = |length: u32| {
            (0..letters.len().pow(length)).map(move |mut n| {
                let mut word = String::new();
                for _ in 0..length {
                    word.push(letters[n % letters.len()]);
                    n /= letters.len();
                }
                word
            })
        };
        for query in (1..=3).flat_map(words) {
            for text in (0..=4).flat_map(words) {
                assert_eq!(ranges(&query, &text), plain(&query, &text), "{query:?} in {text:?}");
            }
        }
    }

    #[test]
    fn e901_unit_a_cut_never_splits_a_character() {
        let text = "aé🙂b".as_bytes();
        assert_eq!(char_floor(text, 0), 0);
        assert_eq!(char_floor(text, 1), 1);
        assert_eq!(char_floor(text, 2), 1, "inside é");
        assert_eq!(char_floor(text, 3), 3);
        for at in 4..=6 {
            assert_eq!(char_floor(text, at), 3, "inside the emoji at {at}");
        }
        assert_eq!(char_floor(text, 7), 7);
        assert_eq!(char_floor(text, 100), text.len());
    }

    /// Each record of a whole output, as `feed` gives them.
    fn records(output: &[u8], step: usize) -> Vec<(Vec<u8>, Vec<u8>, Vec<u8>)> {
        let mut records = Records::default();
        let mut got = Vec::new();
        for chunk in output.chunks(step) {
            assert!(records.feed(chunk, &mut |path, number, text| {
                got.push((path.to_vec(), number.to_vec(), text.to_vec()));
                true
            }));
        }
        got
    }

    #[test]
    fn e901_unit_the_output_of_git_is_read_as_it_comes() {
        let long = vec![b'x'; SEARCH_LINE_SCAN_MAX_BYTES + 10];
        let mut output = b"a.txt\x001\x00foo\nnew\nline\x0012\x00Foo\r\n".to_vec();
        output.extend_from_slice(b"long\x007\x00");
        output.extend_from_slice(&long);
        output.extend_from_slice(b"\r\nc\x003\x00a\x00nul\n");
        let want = vec![
            (b"a.txt".to_vec(), b"1".to_vec(), b"foo".to_vec()),
            // A path can hold a line end; a `\r` before the `\n` goes.
            (b"new\nline".to_vec(), b"12".to_vec(), b"Foo".to_vec()),
            // The end of a long line is not kept, its `\r` with it.
            (b"long".to_vec(), b"7".to_vec(), long[..SEARCH_LINE_SCAN_MAX_BYTES + 1].to_vec()),
            // A text can hold a NUL (after the first bytes of its file).
            (b"c".to_vec(), b"3".to_vec(), b"a\x00nul".to_vec()),
        ];
        for step in [1, 2, 3, 7, 64, output.len()] {
            assert_eq!(records(&output, step), want, "chunks of {step}");
        }
        // A record that the output cuts is never given.
        assert_eq!(records(b"a\x001\x00no end", 4), []);
        // `each` stops the reading.
        let mut records = Records::default();
        let mut seen = 0;
        assert!(!records.feed(b"a\x001\x00x\nb\x002\x00y\n", &mut |_, _, _| {
            seen += 1;
            false
        }));
        assert_eq!(seen, 1);
    }

    #[test]
    fn e901_unit_the_count_stops_one_line_after_its_limit() {
        let needle = Needle::new("ab");
        let mut found = Found::new();
        for number in 1..=3 {
            assert!(found.line(&needle, "f", number, b"ab AB", 3));
        }
        assert!(found.line(&needle, "f", 4, b"no match", 3), "a line with no match does not count");
        assert!(!found.line(&needle, "g", 5, b"ab", 3));
        let results = &found.results;
        assert_eq!((results.line_count, results.match_count, results.file_count), (3, 6, 1));
        assert!(!results.complete);
    }

    #[test]
    fn e901_unit_the_bytes_of_the_list_are_those_that_prost_encodes() {
        let needle = Needle::new("ab");
        let mut found = Found::new();
        let mut number = 0;
        for path in ["a", "b/long/path/of/a/file.txt", "c"] {
            for repeat in [1, 300, 600] {
                number += 1;
                assert!(found.line(&needle, path, number, "ab ".repeat(repeat).as_bytes(), usize::MAX));
                let encoded = pb::SearchResults {
                    files: found.results.files.clone(),
                    ..Default::default()
                }
                .encoded_len();
                assert_eq!(found.closed_bytes + field_len(found.last_bytes), encoded, "{path} {repeat}");
            }
        }
        assert_eq!(found.lines, 9);
        let long = &found.results.files[0].lines[2];
        assert_eq!(long.text.len(), SEARCH_LINE_MAX_BYTES);
        assert!(long.cut);
        assert_eq!(long.ranges.len(), 333, "only the matches that end inside the cut text");
    }

    #[test]
    fn e901_unit_the_list_stops_at_the_first_line_that_does_not_fit() {
        let needle = Needle::new("ab");
        let mut found = Found::new();
        for number in 1..=SEARCH_LINES_MAX as u32 + 5 {
            assert!(found.line(&needle, "f", number, b"ab", usize::MAX));
        }
        assert_eq!(found.lines, SEARCH_LINES_MAX);
        assert_eq!(found.results.line_count, SEARCH_LINES_MAX as u32 + 5);
        assert!(found.results.complete, "the list stopped, not the count");
    }

    /// A stand-in for git in `dir`: it starts a `sleep` that keeps the
    /// output open (its pid in `child`), writes its own pid to `pid`, prints
    /// the file `out`, and waits.
    fn stand_in(dir: &Path, output: &[u8]) -> Tools {
        use std::os::unix::fs::PermissionsExt;
        std::fs::write(dir.join("out"), output).expect("the output");
        let git = dir.join("git");
        let script = "#!/bin/sh\nsleep 300 &\necho $! > child\necho $$ > pid\ncat out\nwait\n";
        std::fs::write(&git, script).expect("the script");
        std::fs::set_permissions(&git, std::fs::Permissions::from_mode(0o755)).expect("mode");
        Tools {
            git,
            gh: PathBuf::from("/nonexistent/gh"),
        }
    }

    /// The process whose pid is in `file` is gone: killed, and reaped.
    async fn gone(file: &Path) {
        let pid: i32 = std::fs::read_to_string(file).expect("a pid").trim().parse().expect("a number");
        let pid = rustix::process::Pid::from_raw(pid).expect("a pid");
        for _ in 0..200 {
            if rustix::process::test_kill_process(pid).is_err() {
                return;
            }
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
        panic!("the process {pid:?} lived on, or stays a zombie");
    }

    #[tokio::test]
    async fn e901_unit_git_is_stopped_at_the_deadline_with_what_it_started() {
        let dir = tempfile::tempdir().expect("temp dir");
        let tools = stand_in(dir.path(), b"a.txt\x001\x00ab\n");
        let started = Instant::now();
        let found = search_git(&tools, dir.path(), &[], "ab", stop(100, Duration::from_secs(3)))
            .await
            .expect("what was read until then");
        assert!(started.elapsed() < Duration::from_secs(10), "{:?}", started.elapsed());
        assert!(!found.results.complete);
        assert_eq!(found.results.line_count, 1);
        assert_eq!(found.results.files[0].path, "a.txt");
        gone(&dir.path().join("pid")).await;
        gone(&dir.path().join("child")).await;
    }

    #[tokio::test]
    async fn e901_unit_git_is_stopped_at_the_count() {
        let dir = tempfile::tempdir().expect("temp dir");
        let output: Vec<u8> = (1..=5).flat_map(|n| format!("a.txt\x00{n}\x00ab\n").into_bytes()).collect();
        let tools = stand_in(dir.path(), &output);
        let started = Instant::now();
        let found = search_git(&tools, dir.path(), &[], "ab", stop(2, SEARCH_TIMEOUT))
            .await
            .expect("the first lines");
        assert!(started.elapsed() < Duration::from_secs(5), "{:?}", started.elapsed());
        assert!(!found.results.complete);
        assert_eq!((found.results.line_count, found.lines), (2, 2));
        gone(&dir.path().join("pid")).await;
        gone(&dir.path().join("child")).await;
    }

    #[tokio::test]
    async fn e901_unit_a_failure_of_git_has_the_fixed_text_and_no_match_is_no_failure() {
        use std::os::unix::fs::PermissionsExt;
        let dir = tempfile::tempdir().expect("temp dir");
        let git = dir.path().join("git");
        let tools = Tools {
            git: git.clone(),
            gh: PathBuf::from("/nonexistent/gh"),
        };
        let run = async |script: &str| {
            std::fs::write(&git, format!("#!/bin/sh\n{script}\n")).expect("the script");
            std::fs::set_permissions(&git, std::fs::Permissions::from_mode(0o755)).expect("mode");
            search_git(&tools, dir.path(), &[], "ab", stop(100, SEARCH_TIMEOUT)).await
        };
        let error = run("echo 'fatal: /Users/someone/secret' >&2; exit 128")
            .await
            .err()
            .expect("a failure");
        assert_eq!((error.code, error.message.as_str()), (ErrorCode::ToolFailed, SEARCH_FAILED));
        let error = run("printf 'a\\0001\\000ab\\n'; exit 1").await.err().expect("status 1 with output");
        assert_eq!(error.message, SEARCH_FAILED);
        let none = run("exit 1").await.expect("no match");
        assert_eq!(none.results, Found::new().results);
        assert!(none.results.complete);
        let missing = Tools {
            git: dir.path().join("no-git"),
            gh: PathBuf::from("/nonexistent/gh"),
        };
        let error = search_git(&missing, dir.path(), &[], "ab", stop(100, SEARCH_TIMEOUT))
            .await
            .err()
            .expect("no git");
        assert_eq!(error.message, SEARCH_FAILED);
    }

    #[test]
    fn e901_unit_the_scan_of_a_folder_stops_at_the_deadline() {
        let dir = tempfile::tempdir().expect("temp dir");
        std::fs::write(dir.path().join("a.txt"), "ab\n").expect("a file");
        let project = ProjectRow {
            project_id: String::new(),
            name: "notes".into(),
            organization_id: String::new(),
            kind: pb::ProjectKind::Folder,
            origin_url: String::new(),
            main_path: dir.path().to_string_lossy().into_owned(),
            settings: pb::ProjectSettings::default(),
            branch_prefix: String::new(),
            created_ms: 1,
        };
        let needle = Needle::new("ab");
        let paths = ["a.txt".to_string()];
        let mut found = Found::new();
        assert!(scan_files(
            dir.path(),
            &project,
            &needle,
            &paths,
            &mut found,
            stop(100, SEARCH_TIMEOUT)
        ));
        assert_eq!((found.results.line_count, found.results.complete), (1, true));
        let mut late = Found::new();
        assert!(!scan_files(
            dir.path(),
            &project,
            &needle,
            &paths,
            &mut late,
            stop(100, Duration::ZERO)
        ));
        assert_eq!((late.results.line_count, late.results.complete), (0, false));
    }
}
