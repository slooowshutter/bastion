//! Card E807b. The chats of a move on the target (CONTRACTS-8.md 8.1 to
//! 8.5, 7.8 steps 2 and 12): `rows.json` read, the journals and the files of
//! the agents put under this host's own paths, each chat loaded in the
//! running engine, and the notice of a new session.
//!
//! The rules of the folders of an agent are those of `chats/accounts.rs`
//! (`config_folder`, `encoded_folder`, `codex_folder`), as on the source
//! (card E807a): never a second copy.

use std::collections::{HashMap, HashSet};
use std::fs::{DirBuilder, File, OpenOptions};
use std::io::{self, ErrorKind, Read};
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};

use pitwall_agent::journal::{self, Journal, JournalError};
use pitwall_agent::{RecordRef, Source, notes};
use pitwall_core::limits::MOVE_ROWS_MAX_BYTES;
use pitwall_core::{EngineError, Paths};
use pitwall_protocol::ids::is_valid_id;
use pitwall_protocol::pb;
use pitwall_protocol::pb::ErrorCode;
use serde_json::Value;

use crate::chats::accounts::{account_folder, codex_folder, config_folder, encoded_folder};
use crate::engine::{Engine, now_ms};
use crate::move_chats_out::session_id_ok;
use crate::move_pack::DAMAGED;
use crate::move_package::{MoveChatRow, MoveRows};
use crate::moves::{Conflict, MoveError, move_into};

/// The text of the notice of 8.5 (CONTRACTS-5.md 5.5).
pub const NEW_SESSION: &str = "A new session of the agent starts here. The agent does not remember the turns above.";

/// The three folders of `chats.pack` (7.4, card E807a).
const JOURNAL: &str = "journal";
const CLAUDE: &str = "claude";
const CODEX: &str = "codex";

/// Reads `rows.json` of a package whole, on the calling thread (blocking):
/// at most `MOVE_ROWS_MAX_BYTES` (a larger file is not read past the limit
/// and is `FAILED_PRECONDITION` `move_pack::DAMAGED`), JSON of `MoveRows`
/// with `version` 1 (else `DAMAGED` too). The cause goes to the log. The
/// checks of 7.8 step 2 against the manifest are the caller's (card E809a).
pub fn read_rows(path: &Path) -> Result<MoveRows, EngineError> {
    let mut bytes = Vec::new();
    File::open(path)
        .and_then(|file| file.take(MOVE_ROWS_MAX_BYTES + 1).read_to_end(&mut bytes))
        .map_err(|error| damaged(format!("rows.json could not be read: {error}")))?;
    if bytes.len() as u64 > MOVE_ROWS_MAX_BYTES {
        return Err(damaged(format!("rows.json is above {MOVE_ROWS_MAX_BYTES} bytes")));
    }
    let rows: MoveRows = serde_json::from_slice(&bytes).map_err(|error| damaged(format!("rows.json: {error}")))?;
    if rows.version != 1 {
        return Err(damaged(format!("rows.json of version {}", rows.version)));
    }
    Ok(rows)
}

/// Step 12 of 7.8: the chats of `rows` for the workspace `workspace` (whose
/// row and chat rows step 8 wrote), from `unpacked`, the folder of the
/// unpacked `chats.pack` (`state/moves/<move_id>/unpacked/chats.pack/`).
/// First every path under `claude/` and `codex/` (and `journal/`) is
/// checked; then, for each chat of `rows.chats`, in order:
/// 1. `journal/<chat_id>/…` to `state/chats/<chat_id>/` (folder 0700, files
///    0600), in place of what is there (`moves::move_into`,
///    `Conflict::Replace`: the journal of this chat on this host is the
///    package's);
/// 2. `claude/<chat_id>/…` (8.3 rule 3): under the account folder of the
///    chat on this host, in the projects folder encoded from the real path
///    of this host's own worktree `<root>/w/<workspace_id>`: the transcript
///    as a new file and a rename (it replaces an older copy), the side
///    folder the same way, `memory/` with `Conflict::Beside`;
///    `codex/<chat_id>/<yyyy>/<mm>/<dd>/<file>` (8.4): only parts of 4, 2
///    and 2 digits and a name that ends with `-<native_session_id>.jsonl`,
///    to the same relative path under `sessions/` of the `CODEX_HOME` of the
///    account, as a new file and a rename; anything else under `claude/` or
///    `codex/` is refused as `DAMAGED` before anything is written;
/// 3. a chat whose session did not travel (a chat of an entry other than
///    `claude` and `codex`, or no agent file for it in the pack): the note
///    `notice` (level `info`) with `NEW_SESSION` at the end of its journal,
///    unless the journal says so already (a notice with no `process` note
///    after it, the rule of the open), then `native_session_id` cleared in
///    its row. The notice comes before the open, so the open reads and
///    counts it as any record;
/// 4. `Engine::load_one_chat`: the open of CONTRACTS-3.md 6.5 makes the
///    rows of `chat_turn` and `chat_prompt` from the journal.
///
/// `load_one_chat` puts each chat on the `host` stream. Each part can run
/// again (a crash in the middle, then the next `move_in_finish`): the
/// transcript, the side folder and the Codex file are copied, so the package
/// keeps them until step 14; the journal and `memory/` are moved, and a
/// second run has nothing of them to do.
///
/// Also refused as `DAMAGED` before anything is written: a chat whose row
/// here is of another workspace, and a chat of `claude` or `codex` whose
/// `native_session_id` is the session ID of a chat of another workspace here
/// (7.8 step 2, lead, 18 Nov: the session files of an account share one
/// folder).
pub async fn place_chats(engine: &Engine, workspace: &pb::Workspace, unpacked: &Path, rows: &MoveRows) -> Result<(), EngineError> {
    let paths = engine.paths().clone();
    let id = &workspace.workspace_id;
    let mut foreign = HashSet::new();
    let mut workspace_of = HashMap::new();
    for row in engine.store(|s| s.chats())? {
        if row.workspace_id != *id && !row.native_session_id.is_empty() {
            foreign.insert(row.native_session_id.to_ascii_lowercase());
        }
        workspace_of.insert(row.chat_id, row.workspace_id);
    }
    for chat in &rows.chats {
        match workspace_of.get(&chat.chat_id) {
            Some(here) if here == id => {}
            Some(_) => return Err(damaged(format!("the chat {} is of another workspace here", chat.chat_id))),
            None => {
                return Err(EngineError::internal(
                    "a moved chat",
                    format!("no row of the chat {}", chat.chat_id),
                ));
            }
        }
    }
    let mut labels = HashMap::new();
    for agent in [CLAUDE, CODEX] {
        if let Some(entry) = engine.store(|s| s.agent(agent))? {
            labels.insert(agent.to_string(), entry.name);
        }
    }
    let here = Here {
        home: engine.inner.options.home.clone(),
        worktree: paths.workspace(id),
        workspace_id: id.clone(),
        foreign,
        labels,
    };
    let (from, checked_rows) = (unpacked.to_path_buf(), rows.clone());
    let chats = blocking(move || check(&from, &here, &checked_rows)).await?;
    for chat in chats {
        let (paths, from) = (paths.clone(), unpacked.to_path_buf());
        let (chat_id, travelled) = (chat.chat_id.clone(), chat.session.is_some());
        let cut = blocking(move || place_files(&paths, &from, &chat)).await?;
        let mut row = engine
            .store(|s| s.chat(&chat_id))?
            .ok_or_else(|| EngineError::internal("a moved chat", format!("no row of the chat {chat_id}")))?;
        let cleared = !travelled && !row.native_session_id.is_empty();
        if cleared {
            row.native_session_id.clear();
        }
        // The open of the notice cut a torn end: the open of the load cannot
        // see it any more, so it counts here (CONTRACTS-3.md 6.5 step 1).
        if cut {
            row.cuts += 1;
        }
        if cleared || cut {
            engine.store(|s| s.update_chat(&row))?;
        }
        engine.load_one_chat(row).await?;
    }
    Ok(())
}

/// What `check` needs of this host.
struct Here {
    home: PathBuf,
    worktree: PathBuf,
    workspace_id: String,
    /// The session IDs of the chats of other workspaces here, in lower
    /// case: on a volume that does not tell case apart (macOS), `ABC.jsonl`
    /// is the file `abc.jsonl`.
    foreign: HashSet<String>,
    /// The names of the agent entries `claude` and `codex`, for the text of
    /// the lack `ACCOUNT`.
    labels: HashMap<String, String>,
}

/// What the package holds for one chat, checked.
#[derive(Debug)]
struct ChatFiles {
    chat_id: String,
    /// The files of its agent session. `None`: its session did not travel
    /// (8.5).
    session: Option<Session>,
}

#[derive(Debug)]
enum Session {
    /// 8.3: from `claude/<chat_id>/` into the projects folder of this host.
    Claude {
        from: PathBuf,
        projects: PathBuf,
        session: String,
        /// The side folder `<session>/` is in the package.
        side: bool,
    },
    /// 8.4: the session file, and its place under `sessions/` of the
    /// `CODEX_HOME` of the account.
    Codex { from: PathBuf, to: PathBuf },
}

/// `FAILED_PRECONDITION` `DAMAGED`. The cause goes to the log only.
fn damaged(why: impl std::fmt::Display) -> EngineError {
    tracing::error!(%why, "the chats of a package were refused");
    EngineError::new(ErrorCode::FailedPrecondition, DAMAGED)
}

fn disk(what: &str, path: &Path) -> impl FnOnce(io::Error) -> EngineError {
    let what = format!("{what} {}", path.display());
    move |error| EngineError::internal(&what, error)
}

fn moved(error: MoveError) -> EngineError {
    EngineError::internal("a file of a moved chat", error)
}

fn journal_failed(error: JournalError) -> EngineError {
    EngineError::internal("the journal of a moved chat", error)
}

async fn blocking<T: Send + 'static>(work: impl FnOnce() -> Result<T, EngineError> + Send + 'static) -> Result<T, EngineError> {
    tokio::task::spawn_blocking(work)
        .await
        .map_err(|error| EngineError::internal("the chats of a move", error))?
}

/// The entries of a folder with their kinds, no link followed. A folder
/// that is not there has none (a pack of no chat, or a part of the package
/// that a run before moved away).
fn entries(folder: &Path) -> Result<Vec<(String, std::fs::FileType)>, EngineError> {
    let read = match std::fs::read_dir(folder) {
        Ok(read) => read,
        Err(error) if error.kind() == ErrorKind::NotFound => return Ok(Vec::new()),
        Err(error) => return Err(disk("read the folder", folder)(error)),
    };
    let mut found = Vec::new();
    for entry in read {
        let entry = entry.map_err(disk("read the folder", folder))?;
        let kind = entry.file_type().map_err(disk("read the folder", folder))?;
        let name = entry
            .file_name()
            .into_string()
            .map_err(|name| damaged(format!("a name that is not UTF-8 in {}: {name:?}", folder.display())))?;
        found.push((name, kind));
    }
    Ok(found)
}

/// Every entry below `folder` is a file or a folder: nothing else is ever
/// written under the folders of an agent.
fn plain_tree(folder: &Path) -> Result<(), EngineError> {
    for (name, kind) in entries(folder)? {
        if kind.is_dir() {
            plain_tree(&folder.join(&name))?;
        } else if !kind.is_file() {
            return Err(damaged(format!("{} is not a file or a folder", folder.join(&name).display())));
        }
    }
    Ok(())
}

/// The checks of every path of `chats.pack` before anything is written
/// (8.3, 8.4, section 11), and what each chat of `rows` brings, in order.
/// Blocking.
fn check(unpacked: &Path, here: &Here, rows: &MoveRows) -> Result<Vec<ChatFiles>, EngineError> {
    let mut chats: HashMap<&str, &MoveChatRow> = HashMap::new();
    for chat in &rows.chats {
        if !is_valid_id(&chat.chat_id) || chat.workspace_id != here.workspace_id || chats.insert(&chat.chat_id, chat).is_some() {
            return Err(damaged(format!("a chat row that is not of this workspace: {:?}", chat.chat_id)));
        }
        if [CLAUDE, CODEX].contains(&chat.agent.as_str()) && here.foreign.contains(&chat.native_session_id.to_ascii_lowercase()) {
            return Err(damaged(format!(
                "the chat {} has the session of a chat of another workspace",
                chat.chat_id
            )));
        }
    }
    let mut journals = Vec::new();
    let mut claude: HashMap<String, (PathBuf, bool)> = HashMap::new();
    let mut codex: HashMap<String, (PathBuf, PathBuf)> = HashMap::new();
    for (top, kind) in entries(unpacked)? {
        if !kind.is_dir() || ![JOURNAL, CLAUDE, CODEX].contains(&top.as_str()) {
            return Err(damaged(format!("chats.pack holds {top}")));
        }
        for (chat_id, kind) in entries(&unpacked.join(&top))? {
            let Some(chat) = chats.get(chat_id.as_str()).filter(|_| kind.is_dir()) else {
                return Err(damaged(format!("{top}/{chat_id} is not a folder of a chat of rows.json")));
            };
            let folder = unpacked.join(&top).join(&chat_id);
            // Only the entries `claude` and `codex` carry session files (8.5).
            let session_ok = session_id_ok(&chat.agent, &chat.native_session_id);
            match top.as_str() {
                JOURNAL => journals.push(folder),
                CLAUDE if chat.agent == CLAUDE && session_ok => {
                    let side = claude_parts(&folder, &chat.native_session_id)?;
                    claude.insert(chat_id, (folder, side));
                }
                CODEX if chat.agent == CODEX && session_ok => {
                    let relative = codex_file(&folder, &chat.native_session_id)?;
                    codex.insert(chat_id, (folder, relative));
                }
                _ => return Err(damaged(format!("{top}/{chat_id} for a chat of the entry {:?}", chat.agent))),
            }
        }
    }
    for folder in journals {
        for (name, kind) in entries(&folder)? {
            let segment = name.len() == 10 && name.ends_with(".seg") && name.bytes().take(6).all(|byte| byte.is_ascii_digit());
            if !segment || !kind.is_file() {
                return Err(damaged(format!("{} is not a segment of a journal", folder.join(&name).display())));
            }
        }
    }

    // The projects folder of Claude on this host: from the real path of its
    // own worktree (8.3 rule 1), made once and only when a transcript came.
    let mut encoded: Option<String> = None;
    let mut out = Vec::with_capacity(rows.chats.len());
    for chat in &rows.chats {
        let session = if let Some((from, side)) = claude.remove(&chat.chat_id) {
            let folder = match chat.account.as_str() {
                "a" => Some(config_folder(&here.home, "a")),
                account => account_folder(&here.home, CLAUDE, account),
            };
            let folder = account_home(chat, folder, here)?;
            let encoded = match &encoded {
                Some(encoded) => encoded,
                None => {
                    let worktree = &here.worktree;
                    let real = std::fs::canonicalize(worktree).map_err(disk("the real path of the worktree", worktree))?;
                    encoded.insert(encoded_folder(&real))
                }
            };
            Some(Session::Claude {
                from,
                projects: folder.join("projects").join(encoded),
                session: chat.native_session_id.clone(),
                side,
            })
        } else if let Some((from, relative)) = codex.remove(&chat.chat_id) {
            let folder = account_home(chat, codex_folder(&here.home, &chat.account), here)?;
            Some(Session::Codex {
                from: from.join(&relative),
                to: folder.join("sessions").join(relative),
            })
        } else {
            None
        };
        out.push(ChatFiles {
            chat_id: chat.chat_id.clone(),
            session,
        });
    }
    Ok(out)
}

/// The config folder of the account of a chat whose session travelled: a
/// name that names no folder here (`..`, a `/`, `provider:`) is a package
/// that no source makes; a folder that is not there is
/// `FAILED_PRECONDITION` with the text of the lack `ACCOUNT` (7.7): it was
/// there at step 1, and went away since.
fn account_home(chat: &MoveChatRow, folder: Option<PathBuf>, here: &Here) -> Result<PathBuf, EngineError> {
    let Some(folder) = folder else {
        return Err(damaged(format!("agent files for the account {:?} of {}", chat.account, chat.agent)));
    };
    if !folder.is_dir() {
        let (label, host) = (here.labels.get(&chat.agent).unwrap_or(&chat.agent), host_name());
        return Err(EngineError::new(
            ErrorCode::FailedPrecondition,
            format!(
                "The account {} of {label} has no folder on {host}: log in to it in a terminal of {host} first.",
                chat.account
            ),
        ));
    }
    Ok(folder)
}

/// The name of this host for people, as the lacks of 7.7 name it
/// (`move_in.rs`, where it is private): the name of the computer without
/// the `.local` of macOS.
fn host_name() -> String {
    let name = rustix::system::uname().nodename().to_string_lossy().into_owned();
    let name = name.strip_suffix(".local").unwrap_or(&name);
    if name.is_empty() {
        "Pitwall host".to_string()
    } else {
        name.to_string()
    }
}

/// 8.3 rule 2 as the target reads it: under `claude/<chat_id>/` only the
/// transcript `<session>.jsonl` (a file, always there), the side folder
/// `<session>/` and `memory/`, both holding files and folders only. True
/// when the side folder is there.
fn claude_parts(folder: &Path, session: &str) -> Result<bool, EngineError> {
    let transcript = format!("{session}.jsonl");
    let (mut has_transcript, mut side) = (false, false);
    for (name, kind) in entries(folder)? {
        if name == transcript && kind.is_file() {
            has_transcript = true;
        } else if (name == session || name == "memory") && kind.is_dir() {
            plain_tree(&folder.join(&name))?;
            side |= name == session;
        } else {
            return Err(damaged(format!(
                "{} is not a file of a Claude session",
                folder.join(&name).display()
            )));
        }
    }
    if !has_transcript {
        return Err(damaged(format!("{} holds no transcript", folder.display())));
    }
    Ok(side)
}

/// 8.4 as the target reads it: under `codex/<chat_id>/` exactly one file,
/// at `<4 digits>/<2 digits>/<2 digits>/<name ending with
/// -<session>.jsonl>`, and nothing else. Its path below `folder`.
fn codex_file(folder: &Path, session: &str) -> Result<PathBuf, EngineError> {
    let end = format!("-{session}.jsonl");
    let mut found = Vec::new();
    let mut level = vec![PathBuf::new()];
    for digits in [4, 2, 2] {
        let mut next = Vec::new();
        for parent in level {
            for (name, kind) in entries(&folder.join(&parent))? {
                if !(kind.is_dir() && name.len() == digits && name.bytes().all(|byte| byte.is_ascii_digit())) {
                    return Err(damaged(format!(
                        "{} is not a date folder of Codex",
                        folder.join(&parent).join(&name).display()
                    )));
                }
                next.push(parent.join(&name));
            }
        }
        level = next;
    }
    for day in level {
        for (name, kind) in entries(&folder.join(&day))? {
            if !(kind.is_file() && name.ends_with(&end)) {
                return Err(damaged(format!(
                    "{} is not the session file of the chat",
                    folder.join(&day).join(&name).display()
                )));
            }
            found.push(day.join(&name));
        }
    }
    match <[PathBuf; 1]>::try_from(found) {
        Ok([file]) => Ok(file),
        Err(found) => Err(damaged(format!("{} holds {} session files", folder.display(), found.len()))),
    }
}

/// Steps 1 to 3 of `place_chats` for one checked chat, on the disk. True
/// when the open of the notice cut a torn end of the journal. Blocking.
fn place_files(paths: &Paths, unpacked: &Path, chat: &ChatFiles) -> Result<bool, EngineError> {
    let journal = paths.chat(&chat.chat_id);
    move_into(&unpacked.join(JOURNAL).join(&chat.chat_id), &journal, Conflict::Replace).map_err(moved)?;
    private_journal(&journal)?;
    match &chat.session {
        Some(Session::Claude {
            from,
            projects,
            session,
            side,
        }) => {
            std::fs::create_dir_all(projects).map_err(disk("make the folder", projects))?;
            let transcript = format!("{session}.jsonl");
            replace_file(&from.join(&transcript), &projects.join(&transcript))?;
            if *side {
                replace_folder(&from.join(session), &projects.join(session))?;
            }
            // Nothing of this host's memory is written over (8.3 rule 3).
            move_into(&from.join("memory"), &projects.join("memory"), Conflict::Beside).map_err(moved)?;
        }
        Some(Session::Codex { from, to }) => {
            if let Some(folder) = to.parent() {
                std::fs::create_dir_all(folder).map_err(disk("make the folder", folder))?;
            }
            replace_file(from, to)?;
        }
        None => return new_session_notice(&journal),
    }
    Ok(false)
}

/// The modes of a journal (8.1): the folder 0700, its files 0600, whatever
/// modes the package gave them.
fn private_journal(folder: &Path) -> Result<(), EngineError> {
    match std::fs::symlink_metadata(folder) {
        Ok(meta) if meta.is_dir() => {}
        Ok(_) => {
            return Err(EngineError::internal(
                "the journal of a moved chat",
                format!("{} is no folder", folder.display()),
            ));
        }
        Err(error) if error.kind() == ErrorKind::NotFound => return Ok(()),
        Err(error) => return Err(disk("look at", folder)(error)),
    }
    let mode = |path: &Path, mode: u32| {
        std::fs::set_permissions(path, std::fs::Permissions::from_mode(mode)).map_err(disk("set the mode of", path))
    };
    mode(folder, 0o700)?;
    for (name, kind) in entries(folder)? {
        if kind.is_file() {
            mode(&folder.join(name), 0o600)?;
        }
    }
    Ok(())
}

/// 8.5: the notice of a new session at the end of the journal, synced.
/// Nothing when the journal says it already: a notice with this text and no
/// `process` note after it, as the open reads it (a run before wrote it).
/// That is read first, so the journal of a chat that a run before loaded is
/// never opened a second time. True when the open cut a torn end.
fn new_session_notice(folder: &Path) -> Result<bool, EngineError> {
    if folder.is_dir() && said_already(folder)? {
        return Ok(false);
    }
    let mut journal = Journal::open(folder).map_err(journal_failed)?;
    journal
        .append(Source::Engine, now_ms(), &notes::notice(pb::NoticeLevel::Info, NEW_SESSION))
        .map_err(journal_failed)?;
    journal.sync().map_err(journal_failed)?;
    Ok(journal.cut_at_open() != 0)
}

/// The journal holds the notice of a new session with no `process` note
/// after it.
fn said_already(folder: &Path) -> Result<bool, EngineError> {
    let mut said = false;
    for record in journal::read(folder, RecordRef { segment: 1, offset: 0 }).map_err(journal_failed)? {
        let record = record.map_err(journal_failed)?;
        if record.source != Source::Engine {
            continue;
        }
        let note: Value = serde_json::from_slice(&record.payload).unwrap_or(Value::Null);
        match note["pitwall"].as_str() {
            Some("notice") if note["text"].as_str() == Some(NEW_SESSION) => said = true,
            Some("process") => said = false,
            _ => {}
        }
    }
    Ok(said)
}

/// `<prefix><name>` beside `path`.
fn beside(path: &Path, prefix: &str) -> PathBuf {
    let mut name = std::ffi::OsString::from(prefix);
    name.push(path.file_name().unwrap_or_default());
    path.with_file_name(name)
}

/// Removes a file, a link or a folder with what it holds. Nothing there is
/// fine.
fn remove(path: &Path) -> Result<(), EngineError> {
    let removed = match std::fs::symlink_metadata(path) {
        Ok(meta) if meta.is_dir() => std::fs::remove_dir_all(path),
        Ok(_) => std::fs::remove_file(path),
        Err(error) => Err(error),
    };
    match removed {
        Err(error) if error.kind() != ErrorKind::NotFound => Err(disk("remove", path)(error)),
        _ => Ok(()),
    }
}

/// Removes what a copy that failed left, and gives the error of the copy.
fn undo(made: &Path, error: EngineError) -> EngineError {
    if let Err(undo) = remove(made) {
        tracing::error!(%undo, "a half-made copy of a moved chat stays");
    }
    error
}

/// A new file with the bytes of `from`, mode 0600, synced. `to` must not be
/// there, and is never a link that is followed.
fn copy_new(from: &Path, to: &Path) -> Result<(), EngineError> {
    let mut source = File::open(from).map_err(disk("read", from))?;
    let mut file = OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(to)
        .map_err(disk("make", to))?;
    io::copy(&mut source, &mut file).map_err(disk("write", to))?;
    file.sync_all().map_err(disk("sync", to))
}

/// A copy of the folder `from` (files and folders only, as checked) as the
/// new folder `to`.
fn copy_folder(from: &Path, to: &Path) -> Result<(), EngineError> {
    DirBuilder::new().mode(0o700).create(to).map_err(disk("make the folder", to))?;
    for (name, kind) in entries(from)? {
        let (source, target) = (from.join(&name), to.join(&name));
        if kind.is_dir() {
            copy_folder(&source, &target)?;
        } else {
            copy_new(&source, &target)?;
        }
    }
    Ok(())
}

/// The file `from` at `to` as a new file beside it and a rename over it: an
/// older copy is replaced in one step (CONTRACTS-6.md 9.1). The new file of
/// a run before that stopped is removed first.
fn replace_file(from: &Path, to: &Path) -> Result<(), EngineError> {
    let new = beside(to, ".pitwall-copy-");
    remove(&new)?;
    copy_new(from, &new).map_err(|error| undo(&new, error))?;
    std::fs::rename(&new, to).map_err(|error| undo(&new, disk("rename over", to)(error)))
}

/// The folder `from` at `to` the same way: a new folder beside it, the old
/// one aside (a folder with files is not renamed over), the new one in its
/// place, then the old one removed.
fn replace_folder(from: &Path, to: &Path) -> Result<(), EngineError> {
    let (new, old) = (beside(to, ".pitwall-copy-"), beside(to, ".pitwall-old-"));
    remove(&new)?;
    remove(&old)?;
    copy_folder(from, &new).map_err(|error| undo(&new, error))?;
    let had_old = match std::fs::rename(to, &old) {
        Ok(()) => true,
        Err(error) if error.kind() == ErrorKind::NotFound => false,
        Err(error) => return Err(undo(&new, disk("put aside", to)(error))),
    };
    std::fs::rename(&new, to).map_err(disk("rename to", to))?;
    if had_old {
        remove(&old)?;
    }
    Ok(())
}

// The tests that place chats need a whole engine with a workspace, as the
// acceptance tests do: they load their helpers too, as a private module.
#[cfg(test)]
#[allow(clippy::duplicate_mod)]
#[path = "../tests/common/mod.rs"]
mod world;

#[cfg(test)]
mod tests {
    use std::collections::BTreeMap;

    use pitwall_protocol::ids::new_id;
    use pitwall_store::ChatRow;

    use super::world::engine_world::EngineWorld;
    use super::world::write;
    use super::*;
    use crate::move_package::MoveWorkspaceRow;

    const SESSION: &str = "5c8e4a0e-6b0f-4b7e-9d3c-2a1f0e9d8c7b";
    const CODEX_ID: &str = "01a1d054-29c4-76b3-ae9f-7d7e6775e80c";

    /// A target engine with one workspace, the account folders `.claude`
    /// and `.codex`, and the folder of an unpacked `chats.pack`.
    struct Target {
        w: EngineWorld,
        project_id: String,
        workspace: pb::Workspace,
        unpacked: PathBuf,
    }

    impl Target {
        async fn new() -> Target {
            let w = EngineWorld::new("exit 0").await;
            let project = w.project("demo", "").await;
            let workspace = w.workspace(&project.project_id).await;
            for account in [".claude", ".codex"] {
                std::fs::create_dir_all(w.top.join("home").join(account)).expect("an account folder");
            }
            let unpacked = w.top.join("root/state/moves").join(new_id()).join("unpacked/chats.pack");
            std::fs::create_dir_all(&unpacked).expect("the unpacked pack");
            Target {
                w,
                project_id: project.project_id,
                workspace,
                unpacked,
            }
        }

        fn home(&self) -> PathBuf {
            self.w.top.join("home")
        }

        fn projects(&self) -> PathBuf {
            let real = std::fs::canonicalize(self.w.folder(&self.workspace.workspace_id)).expect("the worktree");
            self.home().join(".claude/projects").join(encoded_folder(&real))
        }

        /// A chat of this workspace with an empty journal in the pack.
        fn chat(&self, agent: &str, account: &str, session: &str) -> MoveChatRow {
            let chat = MoveChatRow {
                chat_id: new_id(),
                workspace_id: self.workspace.workspace_id.clone(),
                agent: agent.to_string(),
                account: account.to_string(),
                title: String::new(),
                model: String::new(),
                effort: String::new(),
                native_session_id: session.to_string(),
                last_seq: 0,
                cuts: 0,
                created_ms: 1_000,
                active_ms: 2_000,
                capabilities: Vec::new(),
                parent_chat_id: String::new(),
            };
            Journal::open(&self.unpacked.join(JOURNAL).join(&chat.chat_id)).expect("a journal");
            chat
        }

        /// `rows.json` of `chats`, with their rows written as step 8 does.
        fn rows(&self, chats: Vec<MoveChatRow>) -> MoveRows {
            let store = self.w.store.lock().expect("lock");
            for chat in &chats {
                store
                    .insert_chat(&ChatRow {
                        chat_id: chat.chat_id.clone(),
                        workspace_id: chat.workspace_id.clone(),
                        agent: chat.agent.clone(),
                        account: chat.account.clone(),
                        title: chat.title.clone(),
                        model: chat.model.clone(),
                        effort: chat.effort.clone(),
                        native_session_id: chat.native_session_id.clone(),
                        last_seq: chat.last_seq,
                        cuts: chat.cuts,
                        created_ms: chat.created_ms,
                        active_ms: chat.active_ms,
                    })
                    .expect("a chat row");
            }
            MoveRows {
                version: 1,
                workspace: MoveWorkspaceRow {
                    name: self.workspace.name.clone(),
                    branch: self.workspace.branch.clone(),
                    start_ref: self.workspace.start_ref.clone(),
                    created_ms: self.workspace.created_ms,
                    checkpoint_seq: 0,
                },
                chats,
                checkpoints: Vec::new(),
            }
        }

        async fn place(&self, rows: &MoveRows) -> Result<(), EngineError> {
            place_chats(&self.w.engine, &self.workspace, &self.unpacked, rows).await
        }

        fn row(&self, chat_id: &str) -> ChatRow {
            self.w.store.lock().expect("lock").chat(chat_id).expect("read").expect("the row")
        }
    }

    fn refused(placed: Result<(), EngineError>, what: &str) {
        match placed {
            Err(error) => assert_eq!(
                (error.code, error.message.as_str()),
                (ErrorCode::FailedPrecondition, DAMAGED),
                "{what}"
            ),
            Ok(()) => panic!("{what}: placed"),
        }
    }

    /// Every file below `folder` with its bytes, by its relative path.
    fn files(folder: &Path) -> BTreeMap<String, Vec<u8>> {
        fn walk(top: &Path, folder: &Path, out: &mut BTreeMap<String, Vec<u8>>) {
            for entry in std::fs::read_dir(folder).expect("read the folder") {
                let path = entry.expect("entry").path();
                let relative = path.strip_prefix(top).expect("below").to_string_lossy().into_owned();
                if path.symlink_metadata().expect("look").is_dir() {
                    out.insert(format!("{relative}/"), Vec::new());
                    walk(top, &path, out);
                } else {
                    out.insert(relative, std::fs::read(&path).expect("read"));
                }
            }
        }
        let mut out = BTreeMap::new();
        walk(folder, folder, &mut out);
        out
    }

    /// The files of the account folders of the agents, by their path below
    /// the home folder (the rest of it is the project, which the engine
    /// reads at its own times).
    fn agent_files(t: &Target) -> BTreeMap<String, Vec<u8>> {
        let mut out = BTreeMap::new();
        for account in [".claude", ".codex"] {
            for (path, bytes) in files(&t.home().join(account)) {
                out.insert(format!("{account}/{path}"), bytes);
            }
        }
        out
    }

    /// The names in a folder.
    fn names(folder: &Path) -> Vec<String> {
        let mut names: Vec<String> = std::fs::read_dir(folder)
            .expect("read the folder")
            .map(|entry| entry.expect("entry").file_name().to_string_lossy().into_owned())
            .collect();
        names.sort();
        names
    }

    /// The notices of a new session in the journal of a chat of this host.
    fn new_session_notices(t: &Target, chat_id: &str) -> usize {
        journal::read(&t.w.top.join("root/state/chats").join(chat_id), RecordRef { segment: 1, offset: 0 })
            .expect("the journal")
            .map(|record| record.expect("a record"))
            .filter(|record| {
                let note: Value = serde_json::from_slice(&record.payload).unwrap_or(Value::Null);
                record.source == Source::Engine && note["pitwall"] == "notice" && note["text"] == NEW_SESSION
            })
            .count()
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e807b_claude_folder_of_chat_not_in_rows() {
        let t = Target::new().await;
        let chat = t.chat("claude", "a", SESSION);
        write(
            &t.unpacked.join(CLAUDE).join(new_id()).join(format!("{SESSION}.jsonl")),
            "a transcript of no chat\n",
        );
        let rows = t.rows(vec![chat.clone()]);
        refused(t.place(&rows).await, "claude/<chat_id>/ of a chat that is not in rows.json");
        assert!(!t.home().join(".claude/projects").exists(), "nothing under the account");
        assert!(!t.w.top.join("root/state/chats").join(&chat.chat_id).exists(), "no journal placed");
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e807b_codex_session_file_that_is_a_folder() {
        let t = Target::new().await;
        let chat = t.chat("codex", "a", CODEX_ID);
        let file = format!("rollout-2026-11-17T10-00-00-{CODEX_ID}.jsonl");
        let folder = t.unpacked.join(CODEX).join(&chat.chat_id).join("2026/11/17").join(&file);
        write(&folder.join("inside.jsonl"), "x\n");
        let rows = t.rows(vec![chat.clone()]);
        refused(t.place(&rows).await, "a session file that is a folder");
        assert!(!t.home().join(".codex/sessions").exists(), "nothing under the account");

        // Empty, too: the source never makes a folder with that name.
        std::fs::remove_file(folder.join("inside.jsonl")).expect("remove");
        refused(t.place(&rows).await, "an empty folder with the name of a session file");
        assert!(!t.home().join(".codex/sessions").exists(), "nothing under the account");
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e807b_transcript_with_another_name() {
        let other = "11111111-2222-4333-8444-555555555555";
        for name in [
            format!("{other}.jsonl"),
            format!("{SESSION}.json"),
            format!("{SESSION}.jsonl.bak"),
            SESSION.to_string(),
        ] {
            let t = Target::new().await;
            let chat = t.chat("claude", "a", SESSION);
            write(&t.unpacked.join(CLAUDE).join(&chat.chat_id).join(&name), "a transcript\n");
            let rows = t.rows(vec![chat.clone()]);
            refused(t.place(&rows).await, &name);
            assert!(!t.home().join(".claude/projects").exists(), "{name}: nothing under the account");
            assert!(
                !t.w.top.join("root/state/chats").join(&chat.chat_id).exists(),
                "{name}: no journal placed"
            );
        }
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e807b_account_dot_dot_writes_nothing_outside_home() {
        for (agent, session, file) in [
            ("claude", SESSION, format!("{SESSION}.jsonl")),
            ("codex", CODEX_ID, format!("2026/11/17/rollout-x-{CODEX_ID}.jsonl")),
        ] {
            let t = Target::new().await;
            let chat = t.chat(agent, "..", session);
            write(&t.unpacked.join(agent).join(&chat.chat_id).join(&file), "a session\n");
            let rows = t.rows(vec![chat.clone()]);
            let (top, home, accounts) = (names(&t.w.top), names(&t.home()), agent_files(&t));
            refused(t.place(&rows).await, agent);
            assert_eq!(names(&t.w.top), top, "{agent}: nothing written beside the home folder");
            assert_eq!(names(&t.home()), home, "{agent}: no new account folder");
            assert_eq!(agent_files(&t), accounts, "{agent}: nothing written in the account folders");
        }
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e807b_place_twice_same_files_one_notice() {
        let t = Target::new().await;
        let projects = t.projects();
        write(&projects.join("memory/MEMORY.md"), "what the target remembers\n");
        let claude = t.chat("claude", "a", SESSION);
        // A journal of one record, with modes that a package may bring.
        let packed = t.unpacked.join(JOURNAL).join(&claude.chat_id);
        let mut journal = Journal::open(&packed).expect("the journal");
        journal
            .append(Source::Engine, 1_500, &notes::notice(pb::NoticeLevel::Info, "from the source"))
            .expect("a record");
        journal.sync().expect("sync");
        let set_mode = |path: &Path, mode: u32| std::fs::set_permissions(path, std::fs::Permissions::from_mode(mode)).expect("mode");
        set_mode(&packed, 0o755);
        set_mode(&packed.join("000001.seg"), 0o644);
        let from = t.unpacked.join(CLAUDE).join(&claude.chat_id);
        write(&from.join(format!("{SESSION}.jsonl")), "the transcript\n");
        write(&from.join(SESSION).join("tool-results/r1.txt"), "a result\n");
        write(&from.join("memory/MEMORY.md"), "what the source remembers\n");
        let codex = t.chat("codex", "a", CODEX_ID);
        let session_file = format!("2026/11/17/rollout-2026-11-17T10-00-00-{CODEX_ID}.jsonl");
        write(&t.unpacked.join(CODEX).join(&codex.chat_id).join(&session_file), "the rollout\n");
        let opencode = t.chat("opencode", "a", "ses_4b1f2c");
        let rows = t.rows(vec![claude.clone(), codex.clone(), opencode.clone()]);

        t.place(&rows).await.expect("the first run");
        let placed = t.w.top.join("root/state/chats").join(&claude.chat_id);
        let mode = |path: &Path| std::fs::metadata(path).expect("look").permissions().mode() & 0o777;
        assert_eq!(
            (mode(&placed), mode(&placed.join("000001.seg"))),
            (0o700, 0o600),
            "the modes of a journal"
        );
        let (home, chats) = (agent_files(&t), files(&t.w.top.join("root/state/chats")));
        assert_eq!(home[&format!(".codex/sessions/{session_file}")], b"the rollout\n");
        let kept: Vec<&String> = home.keys().filter(|path| path.contains("MEMORY.md.pitwall-kept-")).collect();
        assert_eq!(kept.len(), 1, "the package's memory beside the target's: {kept:?}");
        assert!(
            home.keys()
                .all(|path| !path.contains(".pitwall-copy-") && !path.contains(".pitwall-old-")),
            "no half-made file: {:?}",
            home.keys()
        );

        t.place(&rows).await.expect("the second run");
        assert_eq!(agent_files(&t), home, "the same files of the agents");
        assert_eq!(files(&t.w.top.join("root/state/chats")), chats, "the same journals");
        assert_eq!(new_session_notices(&t, &opencode.chat_id), 1, "no second notice");
        for chat in [&claude, &codex] {
            assert_eq!(new_session_notices(&t, &chat.chat_id), 0, "{}: its session travelled", chat.agent);
            assert_eq!(t.row(&chat.chat_id).native_session_id, chat.native_session_id);
        }
        assert_eq!(t.row(&opencode.chat_id).native_session_id, "");
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e807b_session_of_another_workspace_refused() {
        for (agent, session, file) in [
            ("claude", SESSION, format!("{SESSION}.jsonl")),
            (
                "codex",
                CODEX_ID,
                format!("2026/11/17/rollout-2026-11-17T10-00-00-{CODEX_ID}.jsonl"),
            ),
        ] {
            let t = Target::new().await;
            // A chat of another workspace of this host, with that session.
            let other = t.w.workspace(&t.project_id).await;
            let mut theirs = t.chat(agent, "a", session);
            theirs.workspace_id = other.workspace_id.clone();
            // Its journal is not of this package.
            std::fs::remove_dir_all(t.unpacked.join(JOURNAL).join(&theirs.chat_id)).expect("remove");
            t.rows(vec![theirs]);
            let chat = t.chat(agent, "a", session);
            write(&t.unpacked.join(agent).join(&chat.chat_id).join(&file), "a forged session\n");
            let rows = t.rows(vec![chat.clone()]);
            let accounts = agent_files(&t);
            refused(t.place(&rows).await, agent);
            assert_eq!(agent_files(&t), accounts, "{agent}: nothing written in the account folders");
            assert!(
                !t.w.top.join("root/state/chats").join(&chat.chat_id).exists(),
                "{agent}: no journal placed"
            );
        }
    }

    /// The same rule with no regard to case: the IDs are ASCII, and on the
    /// volume of macOS `<ID>.jsonl` and `<id>.jsonl` are one file.
    #[tokio::test(flavor = "multi_thread")]
    async fn e807b_session_of_another_workspace_any_case_refused() {
        for (agent, theirs_id, ours_id) in [
            ("claude", SESSION.to_string(), SESSION.to_uppercase()),
            ("codex", CODEX_ID.to_string(), CODEX_ID.to_uppercase()),
            ("codex", CODEX_ID.to_uppercase(), CODEX_ID.to_string()),
        ] {
            let t = Target::new().await;
            let other = t.w.workspace(&t.project_id).await;
            let mut theirs = t.chat(agent, "a", &theirs_id);
            theirs.workspace_id = other.workspace_id.clone();
            std::fs::remove_dir_all(t.unpacked.join(JOURNAL).join(&theirs.chat_id)).expect("remove");
            t.rows(vec![theirs]);
            let chat = t.chat(agent, "a", &ours_id);
            let file = match agent {
                "claude" => format!("{ours_id}.jsonl"),
                _ => format!("2026/11/17/rollout-2026-11-17T10-00-00-{ours_id}.jsonl"),
            };
            write(&t.unpacked.join(agent).join(&chat.chat_id).join(&file), "a forged session\n");
            let rows = t.rows(vec![chat.clone()]);
            let accounts = agent_files(&t);
            refused(t.place(&rows).await, &format!("{agent} {ours_id} against {theirs_id}"));
            assert_eq!(
                agent_files(&t),
                accounts,
                "{agent} {ours_id}: nothing written in the account folders"
            );
        }
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e807b_links_refused() {
        let file = format!("rollout-2026-11-17T10-00-00-{CODEX_ID}.jsonl");
        for (agent, session, link, real) in [
            ("claude", SESSION, format!("{SESSION}.jsonl"), None),
            ("claude", SESSION, "memory/MEMORY.md".to_string(), Some(format!("{SESSION}.jsonl"))),
            ("claude", SESSION, format!("{SESSION}/subagents"), Some(format!("{SESSION}.jsonl"))),
            ("codex", CODEX_ID, format!("2026/11/17/{file}"), None),
            ("codex", CODEX_ID, "2026/11".to_string(), None),
        ] {
            let t = Target::new().await;
            let chat = t.chat(agent, "a", session);
            let folder = t.unpacked.join(agent).join(&chat.chat_id);
            if let Some(real) = &real {
                write(&folder.join(real), "a session\n");
            }
            let elsewhere = t.w.top.join("elsewhere");
            write(&elsewhere.join("17").join(&file), "not of the package\n");
            let at = folder.join(&link);
            std::fs::create_dir_all(at.parent().expect("a parent")).expect("folders");
            std::os::unix::fs::symlink(&elsewhere, &at).expect("a link");
            let rows = t.rows(vec![chat.clone()]);
            let accounts = agent_files(&t);
            refused(t.place(&rows).await, &link);
            assert_eq!(agent_files(&t), accounts, "{link}: nothing written in the account folders");
            assert!(
                !t.w.top.join("root/state/chats").join(&chat.chat_id).exists(),
                "{link}: no journal placed"
            );
        }
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e807b_missing_account_folder_writes_nothing() {
        let t = Target::new().await;
        let chat = t.chat("codex", "b", CODEX_ID);
        let file = format!("2026/11/17/rollout-2026-11-17T10-00-00-{CODEX_ID}.jsonl");
        write(&t.unpacked.join(CODEX).join(&chat.chat_id).join(&file), "the rollout\n");
        let rows = t.rows(vec![chat.clone()]);
        let error = t.place(&rows).await.expect_err("no folder of the account b");
        assert_eq!(error.code, ErrorCode::FailedPrecondition);
        assert!(
            error.message.starts_with("The account b of ")
                && error.message.contains(" has no folder on ")
                && error.message.contains(": log in to it in a terminal of ")
                && error.message.ends_with(" first."),
            "the text of the lack ACCOUNT: {}",
            error.message
        );
        assert!(!t.home().join(".codex-b").exists(), "no account folder made");
        assert!(!t.home().join(".codex/sessions").exists(), "nothing under another account");
        assert!(!t.w.top.join("root/state/chats").join(&chat.chat_id).exists(), "no journal placed");
    }

    #[test]
    fn e807b_journal_names_checked() {
        let dir = tempfile::tempdir().expect("temp dir");
        let chat_id = new_id();
        let rows = MoveRows {
            version: 1,
            workspace: MoveWorkspaceRow {
                name: "frost".into(),
                branch: "pw/frost".into(),
                start_ref: "main".into(),
                created_ms: 1,
                checkpoint_seq: 0,
            },
            chats: vec![MoveChatRow {
                chat_id: chat_id.clone(),
                workspace_id: "ws".into(),
                agent: "opencode".into(),
                account: "a".into(),
                title: String::new(),
                model: String::new(),
                effort: String::new(),
                native_session_id: String::new(),
                last_seq: 0,
                cuts: 0,
                created_ms: 1,
                active_ms: 1,
                capabilities: Vec::new(),
                parent_chat_id: String::new(),
            }],
            checkpoints: Vec::new(),
        };
        let mut case = 0;
        let mut check_with = |path: &str| {
            case += 1;
            let unpacked = dir.path().join(format!("unpacked-{case}"));
            write(&unpacked.join(path), "x");
            let here = Here {
                home: dir.path().to_path_buf(),
                worktree: dir.path().to_path_buf(),
                workspace_id: "ws".to_string(),
                foreign: HashSet::new(),
                labels: HashMap::new(),
            };
            check(&unpacked, &here, &rows)
        };
        let journal = format!("{JOURNAL}/{chat_id}");
        let chats = check_with(&format!("{journal}/000001.seg")).expect("a segment");
        assert!(chats[0].session.is_none(), "an OpenCode chat carries its journal only");
        for bad in [
            format!("{journal}/notes.txt"),
            format!("{journal}/1.seg"),
            format!("{journal}/000001.seg/x"),
            format!("{JOURNAL}/{}/000001.seg", new_id()),
            format!("other/{chat_id}/x"),
            format!("{CLAUDE}/{chat_id}/x.jsonl"),
        ] {
            match check_with(&bad) {
                Err(error) => assert_eq!(
                    (error.code, error.message.as_str()),
                    (ErrorCode::FailedPrecondition, DAMAGED),
                    "{bad}"
                ),
                Ok(_) => panic!("{bad}: taken"),
            }
        }
    }
}
