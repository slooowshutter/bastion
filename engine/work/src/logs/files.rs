//! The files of the logs on disk (CONTRACTS-12.md 10.1): their kinds, the
//! `id` of an entry, the list, clear and delete, the cut of the retention
//! and the read. Every function here blocks: the engine calls them on a
//! blocking thread.
//!
//! A chat journal, a terminal log and the database are listed for their
//! size only: no function here writes them, whatever the `id`. A log, a
//! debug file, a chat folder or `state/chats` that is a link is never
//! followed, and a file is opened only when it is the regular file checked,
//! with one name (10.2).

use std::borrow::Cow;
use std::cmp::Reverse;
use std::collections::HashSet;
use std::fs::{File, Metadata, OpenOptions};
use std::io::{self, BufRead, BufReader, Read, Seek, SeekFrom};
use std::os::unix::fs::{MetadataExt, OpenOptionsExt};
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use bastion_core::limits::{DEBUG_FILES_KEPT, LOG_MASK_CONTEXT_BYTES, LOG_READ_MAX_BYTES, LOG_WRITING_WINDOW};
use bastion_core::{EngineError, Paths};
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use rustix::fs::OFlags;
use rustix::io::Errno;

use super::redact;

use crate::helpers::lock;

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
    KeeperErr,
    KeeperOut,
    KeeperLog,
    ClaudeDebug,
    TerminalLog,
    ChatJournal,
    Database,
}

impl Kind {
    const ALL: [Kind; 10] = [
        Kind::EngineLog,
        Kind::EngineErr,
        Kind::EngineOut,
        Kind::KeeperErr,
        Kind::KeeperOut,
        Kind::KeeperLog,
        Kind::ClaudeDebug,
        Kind::TerminalLog,
        Kind::ChatJournal,
        Kind::Database,
    ];

    /// The logs of the engine, the Keeper and their services: cleared, kept
    /// by size.
    pub(super) const LOGS: [Kind; 6] = [
        Kind::EngineLog,
        Kind::EngineErr,
        Kind::EngineOut,
        Kind::KeeperErr,
        Kind::KeeperOut,
        Kind::KeeperLog,
    ];

    pub(super) fn name(self) -> &'static str {
        match self {
            Kind::EngineLog => "engine_log",
            Kind::EngineErr => "engine_err",
            Kind::EngineOut => "engine_out",
            Kind::KeeperErr => "keeper_err",
            Kind::KeeperOut => "keeper_out",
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

    /// The kind whose `keep_mb` a log follows. The Keeper's raw output has no
    /// setting of its own: it is kept as `engine_log` (10.1).
    pub(super) fn kept_as(self) -> Kind {
        match self {
            Kind::KeeperErr | Kind::KeeperOut => Kind::EngineLog,
            kind => kind,
        }
    }

    /// Why this kind is not cleared (`clear`) or deleted, with the reason
    /// of 10.1. `None`: allowed.
    pub(super) fn refusal(self, clear: bool) -> Option<&'static str> {
        match self {
            Kind::EngineLog | Kind::EngineErr | Kind::EngineOut | Kind::KeeperErr | Kind::KeeperOut | Kind::KeeperLog if clear => None,
            Kind::EngineLog | Kind::EngineErr | Kind::EngineOut | Kind::KeeperErr | Kind::KeeperOut | Kind::KeeperLog => {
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

/// The files of a kind that is files of the state folder; none for a kind
/// of a chat or a terminal.
pub(super) fn files_of(paths: &Paths, kind: Kind) -> Vec<PathBuf> {
    // The services write their raw output beside the logs: `deploy/` on a
    // host, `LocalService.swift` for the Mac's own engine.
    let mac_engine = |end: &str| paths.state().join(format!("com.marclamy.bastion.local.{end}"));
    match kind {
        Kind::EngineLog => vec![paths.log_file()],
        Kind::EngineErr => vec![paths.log_file().with_extension("err.log"), mac_engine("err.log")],
        Kind::EngineOut => vec![paths.log_file().with_extension("out.log"), mac_engine("out.log")],
        Kind::KeeperErr => vec![paths.keeper_log().with_extension("err.log"), mac_engine("keeper.err.log")],
        Kind::KeeperOut => vec![paths.keeper_log().with_extension("out.log"), mac_engine("keeper.out.log")],
        Kind::KeeperLog => vec![paths.keeper_log()],
        Kind::Database => vec![paths.store()],
        Kind::ClaudeDebug | Kind::TerminalLog | Kind::ChatJournal => Vec::new(),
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
    let files = files_of(paths, kind);
    if !files.is_empty() {
        return files
            .into_iter()
            .find(|path| under_root(paths, path).is_some_and(|expected| expected == rel))
            .map(|path| Entry {
                kind,
                path,
                chat_id: String::new(),
            })
            .ok_or_else(bad);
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

/// One step of a listing. A file or a folder that is not there gives
/// nothing; another error is logged with its cause, and gives nothing.
fn listed<T>(result: io::Result<T>, path: &Path) -> Option<T> {
    match result {
        Ok(value) => Some(value),
        Err(error) if error.kind() == io::ErrorKind::NotFound => None,
        Err(error) => {
            tracing::warn!(%error, path = %path.display(), "a file of the logs could not be listed");
            None
        }
    }
}

/// The regular files of a folder, with their names.
fn files_in(folder: &Path) -> Vec<(String, Metadata)> {
    let Some(entries) = listed(std::fs::read_dir(folder), folder) else {
        return Vec::new();
    };
    entries
        .filter_map(|entry| {
            let entry = listed(entry, folder)?;
            let path = entry.path();
            // `file_type` does not follow a link: a link is never counted.
            if !listed(entry.file_type(), &path)?.is_file() {
                return None;
            }
            let name = entry.file_name().into_string().ok()?;
            Some((name, listed(entry.metadata(), &path)?))
        })
        .collect()
}

/// The folders of a folder whose names are IDs. A folder that is itself a
/// link has none: `state/chats` linked elsewhere is never read (10.2).
fn id_folders(folder: &Path) -> Vec<String> {
    let Some(meta) = listed(std::fs::symlink_metadata(folder), folder) else {
        return Vec::new();
    };
    if meta.file_type().is_symlink() {
        tracing::warn!(folder = %folder.display(), "a folder of the logs is a link: it is not followed");
        return Vec::new();
    }
    let Some(entries) = listed(std::fs::read_dir(folder), folder) else {
        return Vec::new();
    };
    entries
        .filter_map(|entry| {
            let entry = listed(entry, folder)?;
            let name = entry.file_name().into_string().ok()?;
            (listed(entry.file_type(), &entry.path())?.is_dir() && is_id(&name)).then_some(name)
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
        for path in files_of(paths, kind) {
            let Some(meta) = listed(std::fs::symlink_metadata(&path), &path) else {
                continue;
            };
            if !meta.is_file() {
                continue;
            }
            let mut group = Group::default();
            group.add(&meta);
            let wal = path.with_extension("db-wal");
            if kind == Kind::Database
                && let Some(wal) = listed(std::fs::symlink_metadata(&wal), &wal)
                && wal.is_file()
            {
                group.add(&wal);
            }
            push(kind, &path, &group, "");
        }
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

fn a_link() -> EngineError {
    EngineError::invalid("This log is a link: Bastion does not follow it.")
}

fn a_hard_link() -> EngineError {
    EngineError::invalid("This log is a hard link, another name of a file: Bastion does not open it.")
}

/// Refused when a link takes `path` out of the root.
fn inside_root(paths: &Paths, path: &Path) -> Result<(), EngineError> {
    let real = std::fs::canonicalize(path).map_err(|error| match error.kind() {
        io::ErrorKind::NotFound => gone(),
        _ => EngineError::internal("a log", error),
    })?;
    let root = std::fs::canonicalize(paths.root()).map_err(|error| EngineError::internal("the root", error))?;
    if !real.starts_with(&root) {
        return Err(EngineError::invalid("This log is outside the root of the engine."));
    }
    Ok(())
}

/// What `path` itself is: a link is refused, never followed.
fn not_a_link(path: &Path) -> Result<Metadata, EngineError> {
    match std::fs::symlink_metadata(path) {
        Ok(meta) if meta.file_type().is_symlink() => Err(a_link()),
        Ok(meta) => Ok(meta),
        Err(error) if error.kind() == io::ErrorKind::NotFound => Err(gone()),
        Err(error) => Err(EngineError::internal("a log", error)),
    }
}

/// The regular file at `path`, no link, with one name: what it is, for the
/// file opened to match.
fn one_file(path: &Path) -> Result<Metadata, EngineError> {
    let meta = not_a_link(path)?;
    if !meta.is_file() {
        return Err(gone());
    }
    // Checked before any open too: closing a descriptor of the database,
    // through another name, would drop the locks SQLite holds on it here.
    if meta.nlink() != 1 {
        return Err(a_hard_link());
    }
    Ok(meta)
}

/// The folder of a chat, checked: neither `state/chats` nor the chat's
/// folder is a link (10.2), so a chat folder linked to a terminal's is
/// never read or emptied as a chat's.
fn chat_folder(paths: &Paths, chat_id: &str) -> Result<PathBuf, EngineError> {
    let folder = paths.chat(chat_id);
    for path in [paths.chats(), folder.clone()] {
        if !not_a_link(&path)?.is_dir() {
            return Err(gone());
        }
    }
    inside_root(paths, &folder)?;
    Ok(folder)
}

/// The file of a log or of a debug entry, checked: inside the root, no link
/// from `state/chats` down to it, and one name.
fn entry_file(paths: &Paths, entry: &Entry) -> Result<Metadata, EngineError> {
    if entry.kind == Kind::ClaudeDebug {
        chat_folder(paths, &entry.chat_id)?;
    }
    let meta = one_file(&entry.path)?;
    inside_root(paths, &entry.path)?;
    Ok(meta)
}

/// Opens with no-follow the file that `checked` describes, and only it: the
/// file opened must be a regular file with one name and the same device and
/// inode. A folder swapped for a link since the check is caught here.
fn open_checked(path: &Path, checked: &Metadata, options: &mut OpenOptions) -> Result<File, EngineError> {
    let file = options
        .custom_flags(OFlags::NOFOLLOW.bits() as i32)
        .open(path)
        .map_err(|error| match error.kind() {
            io::ErrorKind::NotFound => gone(),
            _ if Errno::from_io_error(&error) == Some(Errno::LOOP) => a_link(),
            _ => EngineError::internal("a log", error),
        })?;
    let opened = file.metadata().map_err(|error| EngineError::internal("a log", error))?;
    if !opened.is_file() || (opened.dev(), opened.ino()) != (checked.dev(), checked.ino()) {
        return Err(a_link());
    }
    if opened.nlink() != 1 {
        return Err(a_hard_link());
    }
    Ok(file)
}

/// `log_file_action`: clears (`clear`) or deletes the files of an entry,
/// only where 10.1 allows it; else `FAILED_PRECONDITION` with its reason,
/// before anything is touched. `running`: the chats whose Claude process
/// runs. The bytes that went.
pub(super) fn act(paths: &Paths, entry: &Entry, clear: bool, running: &HashSet<String>) -> Result<u64, EngineError> {
    if let Some(reason) = entry.kind.refusal(clear) {
        return Err(EngineError::new(ErrorCode::FailedPrecondition, reason));
    }
    let _one = lock(&ONE_AT_A_TIME);
    if clear {
        empty(paths, entry)
    } else {
        delete_debug_files(paths, &entry.chat_id, running.contains(&entry.chat_id))
    }
}

/// Empties a log in place, so a writer that holds it open (in append mode)
/// goes on at its new end: never an unlink. The size it had.
fn empty(paths: &Paths, entry: &Entry) -> Result<u64, EngineError> {
    let checked = entry_file(paths, entry)?;
    // No `create`, no `truncate` flag: only the file checked, emptied by `set_len`.
    let file = open_checked(&entry.path, &checked, OpenOptions::new().write(true))?;
    let size = file
        .metadata()
        .map_err(|error| EngineError::internal("the log to clear", error))?
        .len();
    file.set_len(0).map_err(|error| EngineError::internal("the log to clear", error))?;
    Ok(size)
}

/// The Claude debug files of a chat folder, the newest first.
fn debug_files(folder: &Path) -> Vec<(u64, String, Metadata)> {
    let mut files: Vec<(u64, String, Metadata)> = files_in(folder)
        .into_iter()
        .filter_map(|(name, meta)| Some((debug_number(&name)?, name, meta)))
        .collect();
    files.sort_by_key(|(n, _, _)| Reverse(*n));
    files
}

/// Deletes the Claude debug files of a chat (its entry groups them). Only
/// `claude-<n>.txt` files: never a journal segment. While the chat's Claude
/// runs (`runs`), its newest file is the one it writes: that one stays.
/// The bytes of the files removed; `NOT_FOUND` when there was none.
fn delete_debug_files(paths: &Paths, chat_id: &str, runs: bool) -> Result<u64, EngineError> {
    let folder = chat_folder(paths, chat_id)?;
    let files = debug_files(&folder);
    let (mut count, mut bytes) = (0, 0);
    for (_, name, meta) in files.iter().skip(usize::from(runs)) {
        match std::fs::remove_file(folder.join(name)) {
            Ok(()) => {
                count += 1;
                bytes += meta.len();
            }
            // Its start removed it first (section 3).
            Err(error) if error.kind() == io::ErrorKind::NotFound => {}
            Err(error) => return Err(EngineError::internal("a Claude debug file", error)),
        }
    }
    if count == 0 && runs && !files.is_empty() {
        return Err(EngineError::new(
            ErrorCode::FailedPrecondition,
            "This chat's Claude runs and writes its newest debug file: that one stays until the chat stops.",
        ));
    }
    if count == 0 {
        return Err(gone());
    }
    Ok(bytes)
}

/// The offset just after the first line end at or after `at`. `at` > 0.
fn line_end_from(file: &File, at: u64) -> io::Result<Option<u64>> {
    // From the byte before: when it ends a line, `at` starts the next one.
    let mut pos = at - 1;
    let mut reader = BufReader::new(file);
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

/// One of the logs above `limit` bytes loses its oldest half, again while
/// it is above, at a line end, in place: the newer part is copied to the
/// start and the file is cut to it. Its writers append, so they go on at the
/// new end. What a writer adds while the cut ends (two system calls) can be
/// lost: for a writer of whole lines, as the engine's log, a whole line,
/// never a part, so no line is cut or mixed with another; a writer that
/// writes a line in pieces can lose the end of one. A crash between the copy
/// and the cut leaves the part kept twice, at the start and after it. The
/// file is opened with no-follow and only when it is the regular file
/// checked, with one name (10.2). The size before and after, `None` when
/// nothing was cut; `NOT_FOUND` when there is no such file.
pub(super) fn cut_oldest(path: &Path, limit: u64) -> Result<Option<(u64, u64)>, EngineError> {
    let _one = lock(&ONE_AT_A_TIME);
    let checked = one_file(path)?;
    if limit == 0 || checked.len() <= limit {
        return Ok(None);
    }
    let failed = |error: io::Error| EngineError::internal("the log to cut", error);
    let mut reader = open_checked(path, &checked, OpenOptions::new().read(true))?;
    let size = reader.metadata().map_err(failed)?.len();
    let mut keep = size;
    while keep > limit {
        keep /= 2;
    }
    let Some(cut) = line_end_from(&reader, size - keep).map_err(failed)? else {
        tracing::warn!(
            bytes = size,
            "a log above its limit has no line end in its newer part: it is not cut"
        );
        return Ok(None);
    };
    reader.seek(SeekFrom::Start(cut)).map_err(failed)?;
    // Not in append mode: this one writes at the start.
    let mut writer = open_checked(path, &checked, OpenOptions::new().write(true))?;
    let (mut from, mut to) = (cut, 0u64);
    loop {
        let end = writer.metadata().map_err(failed)?.len();
        if end < from {
            // Emptied by someone else meanwhile: what is there is theirs.
            return Ok(None);
        }
        if end == from {
            break;
        }
        let copied = io::copy(&mut (&mut reader).take(end - from), &mut writer).map_err(failed)?;
        to += copied;
        from += copied;
    }
    writer.set_len(to).map_err(failed)?;
    Ok(Some((size, to)))
}

/// The Claude debug files that the retention removes: past the newest
/// `DEBUG_FILES_KEPT` of each chat, or older than `keep_days` (0: no age).
/// The newest file of a chat in `running` (its Claude process runs) stays,
/// whatever its age: its Claude writes it. The bytes of each file deleted.
pub(super) fn sweep_debug_files(paths: &Paths, keep_days: u32, now: SystemTime, running: &HashSet<String>) -> Vec<u64> {
    let _one = lock(&ONE_AT_A_TIME);
    let oldest = (keep_days > 0).then(|| now.checked_sub(DAY * keep_days)).flatten();
    let mut deleted = Vec::new();
    for chat in id_folders(&paths.chats()) {
        let folder = paths.chat(&chat);
        let runs = running.contains(&chat);
        for (index, (_, name, meta)) in debug_files(&folder).into_iter().enumerate() {
            let old = oldest.is_some_and(|oldest| meta.modified().is_ok_and(|modified| modified < oldest));
            if (index < DEBUG_FILES_KEPT && !old) || (index == 0 && runs) {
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
/// from `offset`, and the size now. A log is read as it is, but for its
/// bare tokens, masked in place (`read_at`). A Claude debug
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
    let checked = entry_file(paths, entry)?;
    let file = open_checked(&entry.path, &checked, OpenOptions::new().read(true))?;
    let read = if entry.kind == Kind::ClaudeDebug {
        read_redacted(&file, offset)
    } else {
        read_at(&file, offset)
    };
    read.map_err(|error| EngineError::internal("the log to read", error))
}

/// A log, from `offset`, with each bare token masked in place (the log is
/// sent to paired devices): the offsets stay those of the file. The chunk
/// is judged with `LOG_MASK_CONTEXT_BYTES` of the file on each side, so a
/// token cut by its edge is found. The end of a last line with no line end
/// yet that could still grow into a token (`redact::open_end`) is held
/// back, and the size ends before it, until more of it is written.
fn read_at(file: &File, offset: u64) -> io::Result<(Vec<u8>, u64)> {
    let mut size = file.metadata()?.len();
    let start = offset.saturating_sub(LOG_MASK_CONTEXT_BYTES as u64);
    let mut reader = file;
    reader.seek(SeekFrom::Start(start))?;
    let mut window = Vec::new();
    let before = (offset - start) as usize;
    reader
        .take((before + LOG_READ_MAX_BYTES + LOG_MASK_CONTEXT_BYTES) as u64)
        .read_to_end(&mut window)?;
    redact::mask(&mut window);
    let mut end = window.len();
    if start + window.len() as u64 >= size {
        let line = window.iter().rposition(|&b| b == b'\n').map_or(0, |at| at + 1);
        if let Some(open) = redact::open_end(&window[line..]) {
            end = line + open;
            // Never below the offset asked: a reader that is past the held
            // end already waits there.
            size = (start + end as u64).max(offset.min(size));
        }
    }
    let from = before.min(end);
    let to = (from + LOG_READ_MAX_BYTES).min(end);
    Ok((window[from..to].to_vec(), size))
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

    /// `act` and `sweep_debug_files` as the first tests of E1204 call them:
    /// no chat's Claude runs.
    fn act(paths: &Paths, entry: &Entry, clear: bool) -> Result<u64, EngineError> {
        super::act(paths, entry, clear, &HashSet::new())
    }

    fn sweep_debug_files(paths: &Paths, keep_days: u32, now: SystemTime) -> Vec<u64> {
        super::sweep_debug_files(paths, keep_days, now, &HashSet::new())
    }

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
        let entry = parse_id(&paths, "engine_log:state/bastiond.log").expect("the engine log");
        assert_eq!((entry.kind, entry.path), (Kind::EngineLog, paths.log_file()));
        let entry = parse_id(&paths, "engine_err:state/bastiond.err.log").expect("the service's errors");
        assert_eq!(entry.path, paths.state().join("bastiond.err.log"));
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
            "engine_log:state/../state/bastiond.log",
            "engine_log:state/keeper.log",
            "engine_log:/etc/passwd",
            "database:state/bastion.db-wal",
            "nothing:state/bastiond.log",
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
            ("database:state/bastion.db", true),
            ("database:state/bastion.db", false),
            ("engine_log:state/bastiond.log", false),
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
        let entry = parse_id(&paths, "engine_log:state/bastiond.log").expect("parses");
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
                "engine_log:state/bastiond.log",
                "claude_debug:state/chats/c1/claude-10.txt",
                "terminal_log:state/terminals/t1",
                "chat_journal:state/chats/c1",
                "database:state/bastion.db",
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
        let entry = parse_id(&paths, "engine_log:state/bastiond.log").expect("entry");
        assert_eq!(read(&paths, &entry, 4).expect("read"), (b"456789".to_vec(), 10));
    }

    /// Fix wave "work", item 4: the log of the engine is sent with each bare
    /// token masked in place, also when a chunk starts or ends inside it;
    /// its offsets and size stay those of the file.
    #[test]
    fn fix_work_a_token_in_the_engine_log_is_masked_in_every_chunk() {
        let (_dir, paths) = root();
        let token = "ghp_aBcDeFgHiJkLmNoPqRsTuVwXyZ0123456789";
        let filler = "x".repeat(LOG_READ_MAX_BYTES - 10);
        let text = format!("{filler} token {token} after\n");
        std::fs::write(paths.log_file(), &text).expect("write");
        let entry = parse_id(&paths, "engine_log:state/bastiond.log").expect("entry");
        let (first, size) = read(&paths, &entry, 0).expect("read");
        assert_eq!((first.len(), size), (LOG_READ_MAX_BYTES, text.len() as u64));
        let (rest, _) = read(&paths, &entry, first.len() as u64).expect("read");
        let whole = [first, rest].concat();
        let masked = format!("{filler} token ghp_{} after\n", "*".repeat(36));
        assert_eq!(String::from_utf8(whole).expect("text"), masked);
        // A chunk that starts inside the token.
        let inside = (LOG_READ_MAX_BYTES + 10) as u64;
        let (tail, _) = read(&paths, &entry, inside).expect("read");
        assert_eq!(tail, masked.as_bytes()[inside as usize..]);
    }

    /// The lead's finding 7: a token that is being written is not sent in
    /// clear before its end comes. The old code sent `ghp_aBcDeFgH`, too
    /// short then to be a token, as it was.
    #[test]
    fn fix_agents_engine_a_token_being_written_is_held_back() {
        let (_dir, paths) = root();
        let entry = parse_id(&paths, "engine_log:state/bastiond.log").expect("entry");
        for (part, sent) in [
            ("line one\npushed ghp_aBcDeFgH", "line one\npushed "),
            ("line one\nAuthorization: Bearer 12", "line one\nAuthorization: "),
            ("line one\nfrom https://bob:hun", "line one\nfrom "),
            ("line one\nhalf a mark gh", "line one\nhalf a mark "),
        ] {
            std::fs::write(paths.log_file(), part).expect("write");
            assert_eq!(
                read(&paths, &entry, 0).expect("read"),
                (sent.as_bytes().to_vec(), sent.len() as u64),
                "{part}"
            );
        }
        let token = "ghp_aBcDeFgHiJkLmNoPqRsTuVwXyZ0123456789";
        std::fs::write(paths.log_file(), format!("line one\npushed {token}\n")).expect("write");
        let (rest, size) = read(&paths, &entry, 9).expect("read");
        assert_eq!(String::from_utf8(rest).expect("text"), format!("pushed ghp_{}\n", "*".repeat(36)));
        assert_eq!(size, 9 + 7 + token.len() as u64 + 1);
        // The check of wave 2: an offset inside the held end gets nothing,
        // and a size that is not below it.
        std::fs::write(paths.log_file(), "line one\npushed ghp_aBcDeFgH").expect("write");
        assert_eq!(read(&paths, &entry, 20).expect("read"), (Vec::new(), 20));
        // A last line with no mark of a token is sent as it is.
        std::fs::write(paths.log_file(), "line one\nprogress 50%").expect("write");
        assert_eq!(read(&paths, &entry, 0).expect("read").0, b"line one\nprogress 50%");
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
        let entry = parse_id(&paths, "engine_log:state/bastiond.log").expect("parses");
        assert_eq!(act(&paths, &entry, true).expect_err("a link").code, ErrorCode::InvalidArgument);
        assert_eq!(read(&paths, &entry, 0).expect_err("a link").code, ErrorCode::InvalidArgument);
        let entry = parse_id(&paths, "claude_debug:state/chats/c1/claude-1.txt").expect("parses");
        assert_eq!(read(&paths, &entry, 0).expect_err("a link").code, ErrorCode::InvalidArgument);
        let entry = parse_id(&paths, "claude_debug:state/chats/c2/claude-1.txt").expect("parses");
        assert_eq!(act(&paths, &entry, false).expect_err("a link").code, ErrorCode::InvalidArgument);
        // Nor is a file read through a chat folder that is a link (the probe of the review).
        assert_eq!(read(&paths, &entry, 0).expect_err("a link").code, ErrorCode::InvalidArgument);
        assert_eq!(std::fs::read_to_string(paths.store()).expect("db"), "the database");
        assert_eq!(
            std::fs::read_to_string(paths.terminal("t1").join("claude-1.txt")).expect("kept"),
            "kept"
        );
        // `state/chats` itself a link: no action, no read, no list, no sweep through it.
        let elsewhere = paths.state().join("elsewhere");
        std::fs::create_dir_all(elsewhere.join("c3")).expect("folder");
        for n in 1..=5 {
            std::fs::write(elsewhere.join("c3").join(format!("claude-{n}.txt")), "kept").expect("file");
        }
        std::fs::rename(paths.chats(), paths.state().join("chats-before")).expect("aside");
        std::os::unix::fs::symlink(&elsewhere, paths.chats()).expect("link");
        let entry = parse_id(&paths, "claude_debug:state/chats/c3/claude-5.txt").expect("parses");
        assert_eq!(read(&paths, &entry, 0).expect_err("a link").code, ErrorCode::InvalidArgument);
        assert_eq!(act(&paths, &entry, false).expect_err("a link").code, ErrorCode::InvalidArgument);
        assert!(list(&paths, 0).iter().all(|file| file.kind != "claude_debug"));
        assert!(sweep_debug_files(&paths, 1, SystemTime::now() + DAY * 30).is_empty());
        assert_eq!(files_in(&elsewhere.join("c3")).len(), 5);
    }

    #[test]
    fn e1204_a_log_that_is_a_hard_link_of_the_database_is_never_cleared_cut_or_read() {
        let (_dir, paths) = root();
        let db = lines(0, 1000);
        std::fs::write(paths.store(), &db).expect("db");
        std::fs::hard_link(paths.store(), paths.log_file()).expect("hard link");
        let entry = parse_id(&paths, "engine_log:state/bastiond.log").expect("parses");
        assert_eq!(act(&paths, &entry, true).expect_err("a hard link").code, ErrorCode::InvalidArgument);
        assert_eq!(read(&paths, &entry, 0).expect_err("a hard link").code, ErrorCode::InvalidArgument);
        let error = cut_oldest(&paths.log_file(), db.len() as u64 / 4).expect_err("a hard link");
        assert_eq!(error.code, ErrorCode::InvalidArgument);
        assert_eq!(std::fs::read_to_string(paths.store()).expect("db"), db);
        // A link is refused by the cut too.
        std::fs::remove_file(paths.log_file()).expect("unlink");
        std::os::unix::fs::symlink(paths.store(), paths.log_file()).expect("link");
        assert_eq!(
            cut_oldest(&paths.log_file(), 1).expect_err("a link").code,
            ErrorCode::InvalidArgument
        );
        assert_eq!(std::fs::read_to_string(paths.store()).expect("db"), db);
        // No file: nothing to cut.
        std::fs::remove_file(paths.log_file()).expect("unlink");
        assert_eq!(cut_oldest(&paths.log_file(), 1).expect_err("none").code, ErrorCode::NotFound);
    }

    #[test]
    fn e1204_the_file_opened_must_be_the_file_checked() {
        let (_dir, paths) = root();
        std::fs::write(paths.log_file(), "the log\n").expect("log");
        std::fs::write(paths.store(), "the database").expect("db");
        let checked = one_file(&paths.log_file()).expect("checked");
        // The path now names another file (a folder swapped for a link would do the same).
        let error = open_checked(&paths.store(), &checked, OpenOptions::new().write(true)).expect_err("another file");
        assert_eq!(error.code, ErrorCode::InvalidArgument);
        assert!(open_checked(&paths.log_file(), &checked, OpenOptions::new().read(true)).is_ok());
        assert_eq!(std::fs::read_to_string(paths.store()).expect("db"), "the database");
    }

    #[test]
    fn e1204_the_service_output_of_the_mac_engine_and_of_the_keeper_are_listed_and_cleared() {
        let (_dir, paths) = root();
        for name in [
            "com.marclamy.bastion.local.err.log",
            "com.marclamy.bastion.local.out.log",
            "bastiond.out.log",
            "keeper.err.log",
            "keeper.out.log",
            "keeper.log",
        ] {
            std::fs::write(paths.state().join(name), "a line\n").expect("log");
        }
        let ids: Vec<String> = list(&paths, 0).into_iter().map(|file| file.id).collect();
        assert_eq!(
            ids,
            [
                "engine_err:state/com.marclamy.bastion.local.err.log",
                "engine_out:state/com.marclamy.bastion.local.out.log",
                "engine_out:state/bastiond.out.log",
                "keeper_err:state/keeper.err.log",
                "keeper_out:state/keeper.out.log",
                "keeper_log:state/keeper.log",
            ]
        );
        assert!(list(&paths, 0).iter().all(|file| file.clearable && !file.deletable));
        for id in ids {
            let entry = parse_id(&paths, &id).expect(&id);
            assert_eq!(read(&paths, &entry, 0).expect("read").0, b"a line\n", "{id}");
            assert_eq!(act(&paths, &entry, true).expect("cleared"), 7, "{id}");
            assert_eq!(std::fs::metadata(&entry.path).expect("kept").len(), 0, "{id}");
        }
        // The Keeper's raw output is kept by the retention of engine_log; it has none of its own.
        assert_eq!(Kind::KeeperErr.kept_as(), Kind::EngineLog);
        assert_eq!(Kind::KeeperOut.kept_as(), Kind::EngineLog);
        assert_eq!(Kind::EngineOut.kept_as(), Kind::EngineOut);
        for bad in ["keeper_err:state/keeper.out.log", "engine_err:state/keeper.err.log"] {
            assert_eq!(parse_id(&paths, bad).expect_err(bad).code, ErrorCode::InvalidArgument);
        }
    }

    #[test]
    fn e1204_the_newest_debug_file_of_a_chat_whose_claude_runs_is_never_deleted() {
        let (_dir, paths) = root();
        let chat = paths.chat("c1");
        std::fs::create_dir_all(&chat).expect("chat");
        for n in 1..=3 {
            std::fs::write(chat.join(format!("claude-{n}.txt")), "x".repeat(n)).expect("debug");
        }
        let running: HashSet<String> = ["c1".to_string()].into();
        let entry = parse_id(&paths, "claude_debug:state/chats/c1/claude-3.txt").expect("entry");
        // Only what really went is counted: 1 + 2 bytes, not the 3 of the newest.
        assert_eq!(super::act(&paths, &entry, false, &running).expect("deleted"), 3);
        let names: Vec<String> = files_in(&chat).into_iter().map(|(name, _)| name).collect();
        assert_eq!(names, ["claude-3.txt"]);
        // Nothing else to delete: refused, and the file stays.
        let error = super::act(&paths, &entry, false, &running).expect_err("it runs");
        assert_eq!(error.code, ErrorCode::FailedPrecondition);
        assert!(chat.join("claude-3.txt").exists());
        // The age retention keeps it too, while the chat runs.
        let later = SystemTime::now() + DAY * 30;
        assert!(super::sweep_debug_files(&paths, 14, later, &running).is_empty());
        assert!(chat.join("claude-3.txt").exists());
        // Once it stopped, it goes.
        assert_eq!(super::sweep_debug_files(&paths, 14, later, &HashSet::new()), [3]);
        assert!(!chat.join("claude-3.txt").exists());
    }

    #[test]
    fn e1204_only_logs_and_debug_files_are_read() {
        let (_dir, paths) = root();
        std::fs::write(paths.store(), "db").expect("db");
        let entry = parse_id(&paths, "database:state/bastion.db").expect("entry");
        assert_eq!(read(&paths, &entry, 0).expect_err("refused").code, ErrorCode::FailedPrecondition);
        let entry = parse_id(&paths, "engine_log:state/bastiond.log").expect("entry");
        assert_eq!(read(&paths, &entry, 0).expect_err("missing").code, ErrorCode::NotFound);
    }
}
