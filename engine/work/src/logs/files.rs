//! The files of the logs on disk (CONTRACTS-12.md 10.1): their kinds, the
//! `id` of an entry, the list, clear and delete, the cut of the retention
//! and the read. Every function here blocks: the engine calls them on a
//! blocking thread.
//!
//! A chat journal, a terminal log and the database are listed for their
//! size only: no function here writes them, whatever the `id`.

use std::borrow::Cow;
use std::fs::{File, Metadata, OpenOptions};
use std::io::{self, BufRead, BufReader, Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::time::{Duration, UNIX_EPOCH};

use pitwall_core::limits::{DEBUG_FILES_KEPT, LOG_READ_MAX_BYTES, LOG_WRITING_WINDOW};
use pitwall_core::{EngineError, Paths};
use pitwall_protocol::pb;
use pitwall_protocol::pb::ErrorCode;

use super::redact;

/// A clear, a delete and a cut of the same file at once could leave it
/// longer than its writer made it: one at a time in this process.
static ONE_AT_A_TIME: Mutex<()> = Mutex::new(());

const MB: u64 = 1024 * 1024;
const DAY: Duration = Duration::from_secs(24 * 3600);

/// The kinds of 10.1, in its order: the order of the list.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub(super) enum Kind {
    EngineLog,
    EngineErr,
    EngineOut,
    KeeperLog,
    ClaudeDebug,
    TerminalLog,
    ChatJournal,
    Database,
}

impl Kind {
    const ALL: [Kind; 8] = [
        Kind::EngineLog,
        Kind::EngineErr,
        Kind::EngineOut,
        Kind::KeeperLog,
        Kind::ClaudeDebug,
        Kind::TerminalLog,
        Kind::ChatJournal,
        Kind::Database,
    ];

    /// The four logs of the engine and its service: cleared, kept by size.
    pub(super) const LOGS: [Kind; 4] = [Kind::EngineLog, Kind::EngineErr, Kind::EngineOut, Kind::KeeperLog];

    pub(super) fn name(self) -> &'static str {
        match self {
            Kind::EngineLog => "engine_log",
            Kind::EngineErr => "engine_err",
            Kind::EngineOut => "engine_out",
            Kind::KeeperLog => "keeper_log",
            Kind::ClaudeDebug => "claude_debug",
            Kind::TerminalLog => "terminal_log",
            Kind::ChatJournal => "chat_journal",
            Kind::Database => "database",
        }
    }

    pub(super) fn named(name: &str) -> Option<Kind> {
        Kind::ALL.into_iter().find(|kind| kind.name() == name)
    }

    pub(super) fn is_log(self) -> bool {
        Kind::LOGS.contains(&self)
    }

    /// Why this kind is not cleared (`clear`) or deleted, with the reason
    /// of 10.1. `None`: allowed.
    pub(super) fn refusal(self, clear: bool) -> Option<&'static str> {
        match self {
            Kind::EngineLog | Kind::EngineErr | Kind::EngineOut | Kind::KeeperLog if clear => None,
            Kind::EngineLog | Kind::EngineErr | Kind::EngineOut | Kind::KeeperLog => {
                Some("A log of the engine is cleared, not deleted: its writer keeps it open.")
            }
            Kind::ClaudeDebug if clear => Some("A Claude debug file is deleted, not cleared."),
            Kind::ClaudeDebug => None,
            Kind::TerminalLog => Some("A terminal's history goes with its workspace: it is never deleted or cleared here."),
            Kind::ChatJournal => {
                Some("A chat goes with its workspace's archive: its journal is never deleted or cleared here, deleting it loses the chat.")
            }
            Kind::Database => Some("The database holds every chat and its history: it is never deleted or cleared here."),
        }
    }
}

/// The file of a kind that is one file.
pub(super) fn file_of(paths: &Paths, kind: Kind) -> Option<PathBuf> {
    match kind {
        Kind::EngineLog => Some(paths.log_file()),
        // The service writes these beside the engine's log (`deploy/`).
        Kind::EngineErr => Some(paths.log_file().with_extension("err.log")),
        Kind::EngineOut => Some(paths.log_file().with_extension("out.log")),
        Kind::KeeperLog => Some(paths.keeper_log()),
        Kind::Database => Some(paths.store()),
        Kind::ClaudeDebug | Kind::TerminalLog | Kind::ChatJournal => None,
    }
}

/// `<n>` of a Claude debug file `claude-<n>.txt` (section 3).
pub(super) fn debug_number(name: &str) -> Option<u64> {
    let digits = name.strip_prefix("claude-")?.strip_suffix(".txt")?;
    if digits.is_empty() || !digits.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    digits.parse().ok()
}

/// A chat ID or a terminal ID as a folder name: nothing that leaves its folder.
fn is_id(name: &str) -> bool {
    !name.is_empty() && name.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
}

/// The path under the root, with `/`.
fn under_root(paths: &Paths, path: &Path) -> Option<String> {
    path.strip_prefix(paths.root()).ok()?.to_str().map(str::to_string)
}

/// What an `id` names: its kind, its path, and its chat for a chat's entry.
#[derive(Debug, PartialEq, Eq)]
pub(super) struct Entry {
    pub kind: Kind,
    pub path: PathBuf,
    pub chat_id: String,
}

/// The entry of an `id`: `<kind>:<path under the root>`, as the list gives
/// it. Anything else is `INVALID_ARGUMENT`, and no part of the `id` can
/// leave its folder: an ID is letters, digits, `-` and `_`.
pub(super) fn parse_id(paths: &Paths, id: &str) -> Result<Entry, EngineError> {
    let bad = || EngineError::invalid("This is not the id of a log. List the logs again.");
    let (name, rel) = id.split_once(':').ok_or_else(bad)?;
    let kind = Kind::named(name).ok_or_else(bad)?;
    if let Some(path) = file_of(paths, kind) {
        return match under_root(paths, &path) {
            Some(expected) if expected == rel => Ok(Entry {
                kind,
                path,
                chat_id: String::new(),
            }),
            _ => Err(bad()),
        };
    }
    let folder = match kind {
        Kind::TerminalLog => paths.terminals(),
        _ => paths.chats(),
    };
    let prefix = under_root(paths, &folder).ok_or_else(bad)?;
    let rest = rel
        .strip_prefix(prefix.as_str())
        .and_then(|rest| rest.strip_prefix('/'))
        .ok_or_else(bad)?;
    match kind {
        Kind::ClaudeDebug => {
            let (chat, file) = rest.split_once('/').ok_or_else(bad)?;
            if !is_id(chat) || debug_number(file).is_none() {
                return Err(bad());
            }
            Ok(Entry {
                kind,
                path: paths.chat(chat).join(file),
                chat_id: chat.to_string(),
            })
        }
        Kind::ChatJournal if is_id(rest) => Ok(Entry {
            kind,
            path: paths.chat(rest),
            chat_id: rest.to_string(),
        }),
        Kind::TerminalLog if is_id(rest) => Ok(Entry {
            kind,
            path: paths.terminal(rest),
            chat_id: String::new(),
        }),
        _ => Err(bad()),
    }
}

fn modified_ms(meta: &Metadata) -> u64 {
    meta.modified()
        .ok()
        .and_then(|time| time.duration_since(UNIX_EPOCH).ok())
        .map_or(0, |since| since.as_millis() as u64)
}

/// The sum of a group of files.
#[derive(Default)]
struct Group {
    size: u64,
    modified_ms: u64,
    files: u32,
}

impl Group {
    fn add(&mut self, meta: &Metadata) {
        self.size += meta.len();
        self.modified_ms = self.modified_ms.max(modified_ms(meta));
        self.files += 1;
    }
}

/// The regular files of a folder, with their names. A folder that is not
/// there has none; another error is logged with its cause.
fn files_in(folder: &Path) -> Vec<(String, Metadata)> {
    let entries = match std::fs::read_dir(folder) {
        Ok(entries) => entries,
        Err(error) if error.kind() == io::ErrorKind::NotFound => return Vec::new(),
        Err(error) => {
            tracing::warn!(%error, folder = %folder.display(), "a folder of the logs could not be read");
            return Vec::new();
        }
    };
    entries
        .filter_map(|entry| {
            let entry = entry.ok()?;
            // `file_type` does not follow a link: a link is never counted.
            if !entry.file_type().ok()?.is_file() {
                return None;
            }
            let name = entry.file_name().into_string().ok()?;
            Some((name, entry.metadata().ok()?))
        })
        .collect()
}

/// The folders of a folder whose names are IDs.
fn id_folders(folder: &Path) -> Vec<String> {
    let entries = match std::fs::read_dir(folder) {
        Ok(entries) => entries,
        Err(error) if error.kind() == io::ErrorKind::NotFound => return Vec::new(),
        Err(error) => {
            tracing::warn!(%error, folder = %folder.display(), "a folder of the logs could not be read");
            return Vec::new();
        }
    };
    entries
        .filter_map(|entry| {
            let entry = entry.ok()?;
            let name = entry.file_name().into_string().ok()?;
            (entry.file_type().ok()?.is_dir() && is_id(&name)).then_some(name)
        })
        .collect()
}

fn log_file(paths: &Paths, kind: Kind, path: &Path, group: &Group, chat_id: &str, now_ms: u64) -> Option<pb::LogFile> {
    let rel = under_root(paths, path)?;
    Some(pb::LogFile {
        id: format!("{}:{rel}", kind.name()),
        kind: kind.name().to_string(),
        path: path.to_string_lossy().into_owned(),
        size: group.size,
        modified_ms: group.modified_ms,
        writing: now_ms.saturating_sub(group.modified_ms) < LOG_WRITING_WINDOW.as_millis() as u64,
        files: group.files,
        chat_id: chat_id.to_string(),
        deletable: kind.refusal(false).is_none(),
        clearable: kind.refusal(true).is_none(),
    })
}

/// Every entry of 10.1 that exists, by kind (in the order of 10.1), then
/// by path. A Claude debug entry is the chat's newest file and counts all
/// of them; a journal and a terminal log are their folder.
pub(super) fn list(paths: &Paths, now_ms: u64) -> Vec<pb::LogFile> {
    let mut list: Vec<(Kind, pb::LogFile)> = Vec::new();
    let mut push = |kind: Kind, path: &Path, group: &Group, chat_id: &str| {
        if let Some(file) = log_file(paths, kind, path, group, chat_id, now_ms) {
            list.push((kind, file));
        }
    };
    for kind in Kind::LOGS.into_iter().chain([Kind::Database]) {
        let Some(path) = file_of(paths, kind) else { continue };
        let Ok(meta) = std::fs::symlink_metadata(&path) else { continue };
        if !meta.is_file() {
            continue;
        }
        let mut group = Group::default();
        group.add(&meta);
        if kind == Kind::Database
            && let Ok(wal) = std::fs::symlink_metadata(path.with_extension("db-wal"))
            && wal.is_file()
        {
            group.add(&wal);
        }
        push(kind, &path, &group, "");
    }
    for chat in id_folders(&paths.chats()) {
        let folder = paths.chat(&chat);
        let (mut debug, mut journal, mut newest) = (Group::default(), Group::default(), None);
        for (name, meta) in files_in(&folder) {
            if let Some(n) = debug_number(&name) {
                debug.add(&meta);
                if newest.as_ref().is_none_or(|(m, _)| n > *m) {
                    newest = Some((n, name));
                }
            } else if name.ends_with(".seg") {
                journal.add(&meta);
            }
        }
        if let Some((_, name)) = newest {
            push(Kind::ClaudeDebug, &folder.join(name), &debug, &chat);
        }
        if journal.files > 0 {
            push(Kind::ChatJournal, &folder, &journal, &chat);
        }
    }
    for terminal in id_folders(&paths.terminals()) {
        let folder = paths.terminal(&terminal);
        let mut group = Group::default();
        for (_, meta) in files_in(&folder) {
            group.add(&meta);
        }
        push(Kind::TerminalLog, &folder, &group, "");
    }
    list.sort_by(|(a, x), (b, y)| (a, &x.path).cmp(&(b, &y.path)));
    list.into_iter().map(|(_, file)| file).collect()
}

/// The free bytes of the disk of the root, for this user.
pub(super) fn disk_free(paths: &Paths) -> Result<u64, EngineError> {
    rustix::fs::statvfs(paths.root())
        .map(|stat| stat.f_bavail.saturating_mul(stat.f_frsize))
        .map_err(|error| EngineError::internal("the free space of the root", error))
}

fn gone() -> EngineError {
    EngineError::not_found("This log is not there any more. List the logs again.")
}

/// The real path of `path`, refused when a link takes it out of the root.
fn inside_root(paths: &Paths, path: &Path) -> Result<PathBuf, EngineError> {
    let real = std::fs::canonicalize(path).map_err(|error| match error.kind() {
        io::ErrorKind::NotFound => gone(),
        _ => EngineError::internal("a log", error),
    })?;
    let root = std::fs::canonicalize(paths.root()).map_err(|error| EngineError::internal("the root", error))?;
    if !real.starts_with(&root) {
        return Err(EngineError::invalid("This log is outside the root of the engine."));
    }
    Ok(real)
}

/// The real path of the file (or the folder, `dir`) of an entry. The entry
/// itself is never a link, as the list never shows one: a log linked to the
/// database must not empty the database.
fn entry_path(paths: &Paths, path: &Path, dir: bool) -> Result<PathBuf, EngineError> {
    let real = inside_root(paths, path)?;
    match std::fs::symlink_metadata(path) {
        Ok(meta) if meta.file_type().is_symlink() => Err(EngineError::invalid("This log is a link: Bastion does not follow it.")),
        Ok(meta) if (dir && meta.is_dir()) || (!dir && meta.is_file()) => Ok(real),
        Ok(_) => Err(gone()),
        Err(error) if error.kind() == io::ErrorKind::NotFound => Err(gone()),
        Err(error) => Err(EngineError::internal("a log", error)),
    }
}

/// `log_file_action`: clears (`clear`) or deletes the files of an entry,
/// only where 10.1 allows it; else `FAILED_PRECONDITION` with its reason,
/// before anything is touched. The bytes that went.
pub(super) fn act(paths: &Paths, entry: &Entry, clear: bool) -> Result<u64, EngineError> {
    if let Some(reason) = entry.kind.refusal(clear) {
        return Err(EngineError::new(ErrorCode::FailedPrecondition, reason));
    }
    let _one = ONE_AT_A_TIME.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    if clear {
        empty(paths, &entry.path)
    } else {
        delete_debug_files(paths, &entry.chat_id)
    }
}

/// Empties a log in place, so a writer that holds it open (in append mode)
/// goes on at its new end: never an unlink. The size it had.
fn empty(paths: &Paths, path: &Path) -> Result<u64, EngineError> {
    let path = entry_path(paths, path, false)?;
    // No `create`, no `truncate` flag: only a file that is there, emptied by `set_len`.
    let file = OpenOptions::new()
        .write(true)
        .open(&path)
        .map_err(|error| EngineError::internal("the log to clear", error))?;
    let size = file
        .metadata()
        .map_err(|error| EngineError::internal("the log to clear", error))?
        .len();
    file.set_len(0).map_err(|error| EngineError::internal("the log to clear", error))?;
    Ok(size)
}

/// Deletes every Claude debug file of a chat (its entry groups them). Only
/// `claude-<n>.txt` files: never a journal segment. `NOT_FOUND` when there
/// was none.
fn delete_debug_files(paths: &Paths, chat_id: &str) -> Result<u64, EngineError> {
    let folder = entry_path(paths, &paths.chat(chat_id), true)?;
    let (mut count, mut bytes) = (0, 0);
    for (name, meta) in files_in(&folder) {
        if debug_number(&name).is_none() {
            continue;
        }
        match std::fs::remove_file(folder.join(&name)) {
            Ok(()) => {
                count += 1;
                bytes += meta.len();
            }
            // Its start removed it first (section 3).
            Err(error) if error.kind() == io::ErrorKind::NotFound => {}
            Err(error) => return Err(EngineError::internal("a Claude debug file", error)),
        }
    }
    if count == 0 {
        return Err(gone());
    }
    Ok(bytes)
}

/// The offset just after the first line end at or after `at`. `at` > 0.
fn line_end_from(path: &Path, at: u64) -> io::Result<Option<u64>> {
    // From the byte before: when it ends a line, `at` starts the next one.
    let mut pos = at - 1;
    let mut reader = BufReader::new(File::open(path)?);
    reader.seek(SeekFrom::Start(pos))?;
    loop {
        let buf = reader.fill_buf()?;
        if buf.is_empty() {
            return Ok(None);
        }
        if let Some(i) = buf.iter().position(|&b| b == b'\n') {
            return Ok(Some(pos + i as u64 + 1));
        }
        let n = buf.len();
        pos += n as u64;
        reader.consume(n);
    }
}

/// One of the four logs above `limit` bytes loses its oldest half, again
/// while it is above, at a line end, in place: the newer part is copied to
/// the start and the file is cut to it. Its writers append, so they go on at
/// the new end; a line written while the cut ends (two system calls) can be
/// lost, never mixed. The size before and after, `None` when nothing was cut.
pub(super) fn cut_oldest(path: &Path, limit: u64) -> io::Result<Option<(u64, u64)>> {
    let _one = ONE_AT_A_TIME.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    let meta = std::fs::symlink_metadata(path)?;
    let size = meta.len();
    if !meta.is_file() || limit == 0 || size <= limit {
        return Ok(None);
    }
    let mut keep = size;
    while keep > limit {
        keep /= 2;
    }
    let Some(cut) = line_end_from(path, size - keep)? else {
        tracing::warn!(
            bytes = size,
            "a log above its limit has no line end in its newer part: it is not cut"
        );
        return Ok(None);
    };
    let mut reader = File::open(path)?;
    reader.seek(SeekFrom::Start(cut))?;
    // Not in append mode: this one writes at the start.
    let mut writer = OpenOptions::new().write(true).open(path)?;
    let (mut from, mut to) = (cut, 0u64);
    loop {
        let end = writer.metadata()?.len();
        if end < from {
            // Emptied by someone else meanwhile: what is there is theirs.
            return Ok(None);
        }
        if end == from {
            break;
        }
        let copied = io::copy(&mut (&mut reader).take(end - from), &mut writer)?;
        to += copied;
        from += copied;
    }
    writer.set_len(to)?;
    Ok(Some((size, to)))
}

/// The Claude debug files that the retention removes: past the newest
/// `DEBUG_FILES_KEPT` of each chat, or older than `keep_days` (0: no age).
/// The bytes of each file deleted.
pub(super) fn sweep_debug_files(paths: &Paths, keep_days: u32, now: std::time::SystemTime) -> Vec<u64> {
    let _one = ONE_AT_A_TIME.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    let oldest = (keep_days > 0).then(|| now.checked_sub(DAY * keep_days)).flatten();
    let mut deleted = Vec::new();
    for chat in id_folders(&paths.chats()) {
        let folder = paths.chat(&chat);
        let mut files: Vec<(u64, String, Metadata)> = files_in(&folder)
            .into_iter()
            .filter_map(|(name, meta)| Some((debug_number(&name)?, name, meta)))
            .collect();
        files.sort_by_key(|(n, _, _)| std::cmp::Reverse(*n));
        for (index, (_, name, meta)) in files.into_iter().enumerate() {
            let old = oldest.is_some_and(|oldest| meta.modified().is_ok_and(|modified| modified < oldest));
            if index < DEBUG_FILES_KEPT && !old {
                continue;
            }
            match std::fs::remove_file(folder.join(&name)) {
                Ok(()) => deleted.push(meta.len()),
                Err(error) if error.kind() == io::ErrorKind::NotFound => {}
                Err(error) => tracing::warn!(%error, kind = Kind::ClaudeDebug.name(), "a Claude debug file could not be deleted"),
            }
        }
    }
    deleted
}

/// The limit of a log in bytes, from its `keep_mb`.
pub(super) fn limit_bytes(keep_mb: u32) -> u64 {
    u64::from(keep_mb) * MB
}

/// The read of a log or of a Claude debug file: at most `LOG_READ_MAX_BYTES`
/// from `offset`, and the size now. A log is read as it is. A Claude debug
/// file is read as its redacted text (10.2), and `offset` and the size count
/// the bytes of that text, not of the file: the redaction changes the length
/// of a line, and a reader that asks again from `offset` plus what it got,
/// up to the size (the app, CONTRACTS-12.md 10.5), must get the next line.
pub(super) fn read(paths: &Paths, entry: &Entry, offset: u64) -> Result<(Vec<u8>, u64), EngineError> {
    if !entry.kind.is_log() && entry.kind != Kind::ClaudeDebug {
        return Err(EngineError::new(
            ErrorCode::FailedPrecondition,
            "Only a log and a Claude debug file are read here.",
        ));
    }
    let path = entry_path(paths, &entry.path, false)?;
    let file = File::open(&path).map_err(|error| EngineError::internal("the log to read", error))?;
    let read = if entry.kind == Kind::ClaudeDebug {
        read_redacted(&file, offset)
    } else {
        read_at(&file, offset)
    };
    read.map_err(|error| EngineError::internal("the log to read", error))
}

fn read_at(file: &File, offset: u64) -> io::Result<(Vec<u8>, u64)> {
    let size = file.metadata()?.len();
    let mut reader = file;
    reader.seek(SeekFrom::Start(offset))?;
    let mut data = Vec::new();
    reader.take(LOG_READ_MAX_BYTES as u64).read_to_end(&mut data)?;
    Ok((data, size))
}

/// The redacted text of a Claude debug file from `offset`, and the size of
/// that whole text. The file is judged from its start, one whole line at a
/// time, so no line is judged in two halves; a line longer than one read is
/// `[redacted]`, and a last line with no line end yet is held back until it
/// ends. The chunk ends at a line end. It starts at one when `offset` is
/// where the last chunk ended; an `offset` inside a line (the app's jump to
/// the last `LOG_VIEW_MAX_BYTES`) gets the rest of that line, judged whole.
fn read_redacted(file: &File, offset: u64) -> io::Result<(Vec<u8>, u64)> {
    const LONG: &[u8] = b"[redacted]\n";
    let mut reader = BufReader::new(file);
    let (mut line, mut data, mut size, mut full) = (Vec::new(), Vec::new(), 0u64, false);
    loop {
        line.clear();
        (&mut reader).take(LOG_READ_MAX_BYTES as u64).read_until(b'\n', &mut line)?;
        let sent = if line.ends_with(b"\n") {
            redact::line(&line)
        } else if line.len() == LOG_READ_MAX_BYTES && skip_line(&mut reader)? {
            Cow::Borrowed(LONG)
        } else {
            return Ok((data, size));
        };
        let end = size + sent.len() as u64;
        if end > offset && !full {
            // `end > offset`: what is left out of this line is shorter than it.
            let rest = &sent[offset.saturating_sub(size) as usize..];
            full = data.len() + rest.len() > LOG_READ_MAX_BYTES;
            if !full {
                data.extend_from_slice(rest);
            }
        }
        size = end;
    }
}

/// Skips to just after the next line end; false when the file ends first.
fn skip_line(reader: &mut impl BufRead) -> io::Result<bool> {
    loop {
        let buf = reader.fill_buf()?;
        if buf.is_empty() {
            return Ok(false);
        }
        match buf.iter().position(|&b| b == b'\n') {
            Some(i) => {
                reader.consume(i + 1);
                return Ok(true);
            }
            None => {
                let n = buf.len();
                reader.consume(n);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use std::io::Write;

    use super::*;

    fn root() -> (tempfile::TempDir, Paths) {
        let dir = tempfile::tempdir().expect("temp dir");
        let paths = Paths::new(dir.path().join("root"));
        std::fs::create_dir_all(paths.state()).expect("state");
        (dir, paths)
    }

    fn append(path: &Path) -> File {
        OpenOptions::new().create(true).append(true).open(path).expect("open for append")
    }

    fn lines(from: usize, to: usize) -> String {
        (from..to).map(|n| format!("line {n:06} of the engine log\n")).collect()
    }

    #[test]
    fn e1204_an_id_names_only_an_entry_of_10_1_under_the_root() {
        let (_dir, paths) = root();
        let entry = parse_id(&paths, "engine_log:state/pitwalld.log").expect("the engine log");
        assert_eq!((entry.kind, entry.path), (Kind::EngineLog, paths.log_file()));
        let entry = parse_id(&paths, "engine_err:state/pitwalld.err.log").expect("the service's errors");
        assert_eq!(entry.path, paths.state().join("pitwalld.err.log"));
        let entry = parse_id(&paths, "claude_debug:state/chats/c-1/claude-12.txt").expect("a debug file");
        assert_eq!(
            (entry.path, entry.chat_id.as_str()),
            (paths.chat("c-1").join("claude-12.txt"), "c-1")
        );
        let entry = parse_id(&paths, "chat_journal:state/chats/c-1").expect("a journal");
        assert_eq!((entry.kind, entry.path), (Kind::ChatJournal, paths.chat("c-1")));
        let entry = parse_id(&paths, "terminal_log:state/terminals/t_2").expect("a terminal");
        assert_eq!(entry.path, paths.terminal("t_2"));
        for bad in [
            "",
            "engine_log",
            "engine_log:state/../state/pitwalld.log",
            "engine_log:state/keeper.log",
            "engine_log:/etc/passwd",
            "database:state/pitwall.db-wal",
            "nothing:state/pitwalld.log",
            "claude_debug:state/chats/../claude-1.txt",
            "claude_debug:state/chats/../../etc/claude-1.txt",
            "claude_debug:state/chats/c-1/000001.seg",
            "claude_debug:state/chats/c-1/claude-.txt",
            "claude_debug:state/chats/c-1/sub/claude-1.txt",
            "chat_journal:state/chats/..",
            "chat_journal:state/chats/.",
            "chat_journal:state/chats/",
            "chat_journal:state/chats/a/b",
            "terminal_log:state/chats/t1",
            "terminal_log:state/terminals/t1/../../..",
        ] {
            let error = parse_id(&paths, bad).expect_err(bad);
            assert_eq!(error.code, ErrorCode::InvalidArgument, "{bad}");
        }
    }

    #[test]
    fn e1204_journals_terminals_and_the_database_are_never_cleared_or_deleted() {
        let (_dir, paths) = root();
        let chat = paths.chat("c1");
        std::fs::create_dir_all(&chat).expect("chat folder");
        std::fs::write(chat.join("000001.seg"), "the chat").expect("journal");
        std::fs::write(chat.join("claude-1.txt"), "debug").expect("debug");
        std::fs::create_dir_all(paths.terminal("t1")).expect("terminal");
        std::fs::write(paths.terminal("t1").join("meta"), "meta").expect("meta");
        std::fs::write(paths.store(), "db").expect("db");
        std::fs::write(paths.log_file(), "log\n").expect("log");
        for (id, clear) in [
            ("chat_journal:state/chats/c1", true),
            ("chat_journal:state/chats/c1", false),
            ("terminal_log:state/terminals/t1", true),
            ("terminal_log:state/terminals/t1", false),
            ("database:state/pitwall.db", true),
            ("database:state/pitwall.db", false),
            ("engine_log:state/pitwalld.log", false),
            ("claude_debug:state/chats/c1/claude-1.txt", true),
        ] {
            let entry = parse_id(&paths, id).expect(id);
            let error = act(&paths, &entry, clear).expect_err(id);
            assert_eq!(error.code, ErrorCode::FailedPrecondition, "{id}");
        }
        assert_eq!(std::fs::read_to_string(chat.join("000001.seg")).expect("journal"), "the chat");
        assert_eq!(std::fs::read_to_string(chat.join("claude-1.txt")).expect("debug"), "debug");
        assert_eq!(std::fs::read_to_string(paths.store()).expect("db"), "db");
        assert_eq!(std::fs::read_to_string(paths.log_file()).expect("log"), "log\n");
        assert!(paths.terminal("t1").join("meta").exists());

        // Delete takes the debug files of the chat, and nothing else.
        std::fs::write(chat.join("claude-2.txt"), "debug 2").expect("debug");
        let entry = parse_id(&paths, "claude_debug:state/chats/c1/claude-2.txt").expect("debug");
        assert_eq!(act(&paths, &entry, false).expect("deleted"), 12);
        assert!(!chat.join("claude-1.txt").exists() && !chat.join("claude-2.txt").exists());
        assert_eq!(std::fs::read_to_string(chat.join("000001.seg")).expect("journal"), "the chat");
        assert_eq!(act(&paths, &entry, false).expect_err("gone").code, ErrorCode::NotFound);
    }

    #[test]
    fn e1204_a_link_out_of_the_root_is_refused() {
        let (dir, paths) = root();
        let outside = dir.path().join("outside");
        std::fs::create_dir_all(&outside).expect("outside");
        std::fs::write(outside.join("claude-1.txt"), "not ours").expect("file");
        std::fs::write(outside.join("secret.log"), "not ours").expect("file");
        std::fs::create_dir_all(paths.chats()).expect("chats");
        std::os::unix::fs::symlink(&outside, paths.chat("c1")).expect("link");
        std::os::unix::fs::symlink(outside.join("secret.log"), paths.log_file()).expect("link");
        let entry = parse_id(&paths, "claude_debug:state/chats/c1/claude-1.txt").expect("parses");
        assert_eq!(act(&paths, &entry, false).expect_err("outside").code, ErrorCode::InvalidArgument);
        assert_eq!(read(&paths, &entry, 0).expect_err("outside").code, ErrorCode::InvalidArgument);
        let entry = parse_id(&paths, "engine_log:state/pitwalld.log").expect("parses");
        assert_eq!(act(&paths, &entry, true).expect_err("outside").code, ErrorCode::InvalidArgument);
        assert_eq!(std::fs::read_to_string(outside.join("claude-1.txt")).expect("kept"), "not ours");
        assert_eq!(std::fs::read_to_string(outside.join("secret.log")).expect("kept"), "not ours");
        // A link is never listed either.
        assert!(list(&paths, 0).is_empty());
    }

    #[test]
    fn e1204_a_clear_empties_in_place_and_the_writer_goes_on_at_the_start() {
        let (_dir, paths) = root();
        let mut writer = append(&paths.keeper_log());
        writer.write_all(lines(0, 100).as_bytes()).expect("write");
        let before = std::fs::metadata(paths.keeper_log()).expect("meta");
        let entry = parse_id(&paths, "keeper_log:state/keeper.log").expect("keeper log");
        assert_eq!(act(&paths, &entry, true).expect("cleared"), before.len());
        writer.write_all(b"after the clear\n").expect("write");
        let after = std::fs::metadata(paths.keeper_log()).expect("meta");
        assert_eq!(std::fs::read_to_string(paths.keeper_log()).expect("read"), "after the clear\n");
        assert_eq!(
            std::os::unix::fs::MetadataExt::ino(&after),
            std::os::unix::fs::MetadataExt::ino(&before)
        );
    }

    #[test]
    fn e1204_the_cut_keeps_the_newest_half_at_a_line_end_and_the_writer_goes_on() {
        let (_dir, paths) = root();
        let path = paths.log_file();
        let mut writer = append(&path);
        let text = lines(0, 1000);
        writer.write_all(text.as_bytes()).expect("write");
        let size = text.len() as u64;
        // Above the limit: the oldest half goes, at a line end.
        let (before, after) = cut_oldest(&path, size - 1).expect("cut").expect("it was cut");
        assert_eq!(before, size);
        let kept = std::fs::read_to_string(&path).expect("read");
        assert_eq!(kept.len() as u64, after);
        assert!(text.ends_with(&kept), "the newest lines stay whole and in order");
        assert!(
            kept.starts_with("line ") && after <= size / 2 + 40 && after >= size / 2 - 40,
            "{after}"
        );
        // The writer that held the file open appends after what stays, with no hole.
        writer.write_all(b"written after the cut\n").expect("write");
        let now = std::fs::read(&path).expect("read");
        assert!(!now.contains(&0), "no zero bytes");
        assert_eq!(now, format!("{kept}written after the cut\n").as_bytes());
        // At or under the limit: nothing changes. No limit: nothing changes.
        assert_eq!(cut_oldest(&path, now.len() as u64).expect("cut"), None);
        assert_eq!(cut_oldest(&path, 0).expect("cut"), None);
    }

    #[test]
    fn e1204_a_log_far_above_its_limit_is_halved_until_it_fits() {
        let (_dir, paths) = root();
        let path = paths.log_file();
        let text = lines(0, 10_000);
        std::fs::write(&path, &text).expect("write");
        let limit = text.len() as u64 / 10;
        let (_, after) = cut_oldest(&path, limit).expect("cut").expect("it was cut");
        assert!(after <= limit && after > limit / 2 - 40, "{after} for {limit}");
        assert!(text.ends_with(&std::fs::read_to_string(&path).expect("read")));
        // No line end in the newer part: never a cut in the middle of a line.
        std::fs::write(&path, vec![b'x'; 1000]).expect("write");
        assert_eq!(cut_oldest(&path, 10).expect("cut"), None);
        assert_eq!(std::fs::metadata(&path).expect("meta").len(), 1000);
    }

    #[test]
    fn e1204_the_cut_while_a_writer_appends_leaves_only_whole_lines() {
        let (_dir, paths) = root();
        let path = paths.log_file();
        // A limit of 2000 lines: the writer fills it again and again while the cuts run.
        let limit = lines(0, 2_000).len() as u64;
        std::fs::write(&path, lines(0, 20_000)).expect("write");
        let writing = path.clone();
        let writer = std::thread::spawn(move || {
            let mut file = append(&writing);
            for n in 20_000..60_000 {
                file.write_all(lines(n, n + 1).as_bytes()).expect("write");
            }
        });
        // Cuts until one after the writer ended: the first one always cuts, as the file starts at ten times the limit.
        let mut cuts = 0;
        loop {
            let ended = writer.is_finished();
            cuts += usize::from(cut_oldest(&path, limit).expect("cut").is_some());
            if ended {
                break;
            }
        }
        writer.join().expect("the writer");
        assert!(cuts > 0);
        let text = std::fs::read_to_string(&path).expect("read");
        assert!(!text.is_empty() && text.ends_with('\n'));
        // Lines written while a cut ends (two system calls) can be lost; never one cut or mixed.
        let mut previous = None;
        for line in text.lines() {
            let n: usize = line
                .strip_prefix("line ")
                .and_then(|rest| rest.strip_suffix(" of the engine log"))
                .and_then(|n| n.parse().ok())
                .unwrap_or_else(|| panic!("a broken line: {line:?}"));
            assert!(previous.is_none_or(|p| n > p), "in order");
            previous = Some(n);
        }
        assert!(previous.is_some_and(|p| p >= 50_000), "the newest lines stay: {previous:?}");
    }

    #[test]
    fn e1204_the_list_groups_a_chat_and_a_terminal_and_sums_the_database() {
        let (_dir, paths) = root();
        std::fs::write(paths.log_file(), "12345").expect("log");
        std::fs::write(paths.store(), "db").expect("db");
        std::fs::write(paths.store().with_extension("db-wal"), "wal").expect("wal");
        let chat = paths.chat("c1");
        std::fs::create_dir_all(&chat).expect("chat");
        for (name, text) in [
            ("claude-9.txt", "nine"),
            ("claude-10.txt", "ten!!"),
            ("000001.seg", "a"),
            ("000002.seg", "bc"),
        ] {
            std::fs::write(chat.join(name), text).expect("file");
        }
        std::fs::create_dir_all(paths.terminal("t1")).expect("terminal");
        std::fs::write(paths.terminal("t1").join("meta"), "m").expect("meta");
        std::fs::write(paths.terminal("t1").join("00000000000000000000.seg"), "xyz").expect("seg");
        std::fs::create_dir_all(paths.chat("bad name")).expect("not an id");
        let now = modified_ms(&std::fs::metadata(paths.log_file()).expect("meta"));
        let listed = list(&paths, now);
        let ids: Vec<&str> = listed.iter().map(|file| file.id.as_str()).collect();
        assert_eq!(
            ids,
            [
                "engine_log:state/pitwalld.log",
                "claude_debug:state/chats/c1/claude-10.txt",
                "terminal_log:state/terminals/t1",
                "chat_journal:state/chats/c1",
                "database:state/pitwall.db",
            ]
        );
        let sizes: Vec<(u64, u32)> = listed.iter().map(|file| (file.size, file.files)).collect();
        assert_eq!(sizes, [(5, 1), (9, 2), (4, 2), (3, 2), (5, 2)]);
        assert_eq!(listed[1].chat_id, "c1");
        assert_eq!(listed[1].path, chat.join("claude-10.txt").to_string_lossy());
        assert!(listed.iter().all(|file| file.writing));
        let rights: Vec<(bool, bool)> = listed.iter().map(|file| (file.clearable, file.deletable)).collect();
        assert_eq!(
            rights,
            [(true, false), (false, true), (false, false), (false, false), (false, false)]
        );
        // Written more than `LOG_WRITING_WINDOW` ago (the files were all made within a second).
        let later = list(&paths, now + LOG_WRITING_WINDOW.as_millis() as u64 + 1_000);
        assert!(later.iter().all(|file| !file.writing));
    }

    #[test]
    fn e1204_the_retention_keeps_the_newest_debug_files_of_each_chat_and_drops_old_ones() {
        let (_dir, paths) = root();
        let chat = paths.chat("c1");
        std::fs::create_dir_all(&chat).expect("chat");
        for n in 1..=5 {
            std::fs::write(chat.join(format!("claude-{n}.txt")), "x".repeat(n)).expect("debug");
        }
        std::fs::write(chat.join("000001.seg"), "journal").expect("journal");
        let now = std::time::SystemTime::now();
        let mut deleted = sweep_debug_files(&paths, 14, now);
        deleted.sort();
        assert_eq!(deleted, [1, 2]);
        let mut left: Vec<String> = files_in(&chat).into_iter().map(|(name, _)| name).collect();
        left.sort();
        assert_eq!(left, ["000001.seg", "claude-3.txt", "claude-4.txt", "claude-5.txt"]);
        // Fifteen days later, all three are past 14 days; with no age limit, none.
        assert!(sweep_debug_files(&paths, 0, now + DAY * 15).is_empty());
        assert_eq!(sweep_debug_files(&paths, 14, now + DAY * 15).len(), 3);
        assert_eq!(std::fs::read_to_string(chat.join("000001.seg")).expect("journal"), "journal");
    }

    /// Reads the whole text the way the app does: from 0, each next read
    /// at the offset plus what came, up to the size of the first answer.
    /// The pieces, each at most one read and ending at a line end.
    fn read_all(paths: &Paths, entry: &Entry) -> Vec<Vec<u8>> {
        let (mut pieces, mut at) = (Vec::new(), 0u64);
        let (first, size) = read(paths, entry, 0).expect("read");
        let mut piece = first;
        loop {
            assert!(piece.len() <= LOG_READ_MAX_BYTES);
            if piece.is_empty() {
                assert_eq!(at, size, "the size is the size of the text");
                return pieces;
            }
            assert!(piece.ends_with(b"\n"), "a piece ends at a line end");
            at += piece.len() as u64;
            pieces.push(piece);
            if at >= size {
                assert_eq!(at, size, "the size is the size of the text");
                return pieces;
            }
            piece = read(paths, entry, at).expect("read").0;
        }
    }

    fn debug_file(paths: &Paths, text: &[u8]) -> Entry {
        let chat = paths.chat("c1");
        std::fs::create_dir_all(&chat).expect("chat");
        std::fs::write(chat.join("claude-1.txt"), text).expect("write");
        parse_id(paths, "claude_debug:state/chats/c1/claude-1.txt").expect("entry")
    }

    #[test]
    fn e1204_a_debug_file_is_read_as_its_redacted_text() {
        let (_dir, paths) = root();
        let first = "2026-11-22T18:43:07.773Z [DEBUG] Authorization: Bearer sk-1234567890\n";
        let second = "2026-11-22T18:43:07.774Z [DEBUG] MCP server \"x\": connected in 12ms\n";
        let third = "2026-11-22T18:43:07.775Z [DEBUG] options: {\"url\":\"u\",\"headers\":{\"X-Key\":\"v\"}}\n";
        let entry = debug_file(&paths, format!("{first}{second}{third}c partial line, no end yet").as_bytes());
        let (data, size) = read(&paths, &entry, 0).expect("read");
        let text = format!("2026-11-22T18:43:07.773Z [DEBUG] [redacted]\n{second}2026-11-22T18:43:07.775Z [DEBUG] [redacted]\n");
        // The last line has no end yet: it waits, so it is never judged in two halves.
        assert_eq!(String::from_utf8(data).expect("text"), text);
        // The offsets and the size are those of the redacted text, not of the file.
        assert_eq!(size, text.len() as u64);
        let second_at = text.find("2026-11-22T18:43:07.774Z").expect("second") as u64;
        let (data, _) = read(&paths, &entry, second_at).expect("read");
        assert_eq!(data, text.as_bytes()[second_at as usize..]);
        // From inside a line (the app's jump to its last 16 MiB): the rest of that line, judged whole.
        let (data, _) = read(&paths, &entry, 10).expect("read");
        assert_eq!(data, text.as_bytes()[10..]);
        // At and past the end: nothing.
        assert!(read(&paths, &entry, size).expect("read").0.is_empty());
        assert!(read(&paths, &entry, size + 10).expect("read").0.is_empty());
    }

    #[test]
    fn e1204_a_debug_chunk_ends_at_the_line_end_before_the_read_limit() {
        let (_dir, paths) = root();
        // Lines of 1000 bytes, redacted to 44, and kept: the read limit falls inside a line.
        let kept = format!("2026-11-22T18:43:07.773Z [DEBUG] {}\n", "k".repeat(1000 - 34));
        let secret = format!("2026-11-22T18:43:07.773Z [DEBUG] token {}\n", "s".repeat(1000 - 40));
        assert_eq!((kept.len(), secret.len()), (1000, 1000));
        let count = 3 * LOG_READ_MAX_BYTES / 2000 + 7;
        let entry = debug_file(&paths, format!("{kept}{secret}").repeat(count).as_bytes());
        let pieces = read_all(&paths, &entry);
        assert!(pieces.len() >= 2, "{} pieces", pieces.len());
        let red = "2026-11-22T18:43:07.773Z [DEBUG] [redacted]\n";
        let mut lines = 0;
        for (index, piece) in pieces.iter().enumerate() {
            let last = index + 1 == pieces.len();
            assert!(
                last || piece.len() > LOG_READ_MAX_BYTES - kept.len(),
                "a piece is as full as whole lines allow"
            );
            for line in String::from_utf8(piece.clone()).expect("text").split_inclusive('\n') {
                assert_eq!(line, if lines % 2 == 0 { kept.as_str() } else { red }, "line {lines} is whole");
                lines += 1;
            }
        }
        assert_eq!(lines, 2 * count);
        // A plain log is sent as it is, from the offset.
        std::fs::write(paths.log_file(), "0123456789").expect("log");
        let entry = parse_id(&paths, "engine_log:state/pitwalld.log").expect("entry");
        assert_eq!(read(&paths, &entry, 4).expect("read"), (b"456789".to_vec(), 10));
    }

    #[test]
    fn e1204_a_debug_line_longer_than_a_read_is_redacted_whole() {
        let (_dir, paths) = root();
        // No word of 10.2 in it: its length alone hides it, as it cannot be judged in one read.
        let long = format!("2026-11-22T18:43:07.773Z [DEBUG] {}\n", "s".repeat(LOG_READ_MAX_BYTES));
        let entry = debug_file(&paths, format!("{long}next line\n").as_bytes());
        let pieces = read_all(&paths, &entry);
        assert_eq!(pieces, [b"[redacted]\nnext line\n".to_vec()]);
        // One that has no end yet waits, as a short one does.
        let entry = debug_file(&paths, format!("first\n{}", "s".repeat(2 * LOG_READ_MAX_BYTES)).as_bytes());
        assert_eq!(read(&paths, &entry, 0).expect("read"), (b"first\n".to_vec(), 6));
    }

    #[test]
    fn e1204_a_link_inside_the_root_is_not_an_entry() {
        let (_dir, paths) = root();
        std::fs::write(paths.store(), "the database").expect("db");
        std::fs::create_dir_all(paths.terminal("t1")).expect("terminal");
        std::fs::write(paths.terminal("t1").join("claude-1.txt"), "kept").expect("file");
        std::fs::create_dir_all(paths.chat("c1")).expect("chat");
        std::os::unix::fs::symlink(paths.store(), paths.log_file()).expect("link");
        std::os::unix::fs::symlink(paths.store(), paths.chat("c1").join("claude-1.txt")).expect("link");
        std::os::unix::fs::symlink(paths.terminal("t1"), paths.chat("c2")).expect("link");
        let entry = parse_id(&paths, "engine_log:state/pitwalld.log").expect("parses");
        assert_eq!(act(&paths, &entry, true).expect_err("a link").code, ErrorCode::InvalidArgument);
        assert_eq!(read(&paths, &entry, 0).expect_err("a link").code, ErrorCode::InvalidArgument);
        let entry = parse_id(&paths, "claude_debug:state/chats/c1/claude-1.txt").expect("parses");
        assert_eq!(read(&paths, &entry, 0).expect_err("a link").code, ErrorCode::InvalidArgument);
        let entry = parse_id(&paths, "claude_debug:state/chats/c2/claude-1.txt").expect("parses");
        assert_eq!(act(&paths, &entry, false).expect_err("a link").code, ErrorCode::InvalidArgument);
        assert_eq!(std::fs::read_to_string(paths.store()).expect("db"), "the database");
        assert_eq!(
            std::fs::read_to_string(paths.terminal("t1").join("claude-1.txt")).expect("kept"),
            "kept"
        );
    }

    #[test]
    fn e1204_only_logs_and_debug_files_are_read() {
        let (_dir, paths) = root();
        std::fs::write(paths.store(), "db").expect("db");
        let entry = parse_id(&paths, "database:state/pitwall.db").expect("entry");
        assert_eq!(read(&paths, &entry, 0).expect_err("refused").code, ErrorCode::FailedPrecondition);
        let entry = parse_id(&paths, "engine_log:state/pitwalld.log").expect("entry");
        assert_eq!(read(&paths, &entry, 0).expect_err("missing").code, ErrorCode::NotFound);
    }
}
