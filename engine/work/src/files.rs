//! Card E42. The files of a workspace for the owner: the list, one read and
//! one write, and the rule of a path (CONTRACTS-6.md section 3.1 to 3.4).
//!
//! **Who calls.** The engine (`review.rs`, the lead) finds the workspace,
//! checks that it is `READY`, and calls a function here with the folder of
//! the workspace and the row of its project. For `write_file` it adds the
//! line `.pitwall-write-*` to the exclude file of the project first, and it
//! stores the result for the `command_id`. Nothing here reads the store.
//!
//! **No state in memory.** Each call reads the disk again.
//!
//! **The folder of the workspace** is the worktree of a project of kind
//! `GIT`, and the main folder of a project of kind `FOLDER`. A path of a
//! client is relative to it, with `/` between its parts.
//!
//! **Errors hold no path of the host.** A message here is a fixed text or
//! names only the path that the client sent. The text of a system error
//! and what git printed go to the log with `tracing::warn!`.
//!
//! **No race between the check of a path and its use** (CONTRACTS-6.md
//! 3.1, from the security review of the skeleton). An agent runs in the
//! same folder and can swap a file for a link between the moment when the
//! engine looks at a path and the moment when it opens it. So no function
//! here opens a path of a client with `std::fs::File::open`, `read`,
//! `write`, `OpenOptions` or `tokio::fs`: every open of a file that exists
//! goes through `open_checked`, and every new file through
//! `create_exclusive`. Both never follow a link at the last part.
//!
//! `check_path` is the lead's and is written. Every other function is a
//! stub of card E42.
//!
//! `check_path`, `resolve`, `revision` and `git_state` are not async: they
//! are pure, or they only look at the disk. The three commands are async:
//! they use `tokio::fs`, or `tokio::task::spawn_blocking` around the
//! blocking parts. No blocking call in an async function.

use std::collections::{BTreeMap, HashSet};
use std::ffi::OsStr;
use std::io::{Read, Seek, SeekFrom, Write};
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::{MetadataExt, PermissionsExt};
use std::path::{Path, PathBuf};

use pitwall_core::EngineError;
use pitwall_core::limits::{
    BINARY_SNIFF_BYTES, FILE_LIST_MAX, FILE_LIST_PAGE, FILE_LIST_PAGE_BYTES, FILE_READ_MAX_BYTES, FILE_WRITE_MAX_BYTES, REBUILD_FOLDERS,
    TOOL_TIMEOUT, WRITE_LEFTOVER_AGE,
};
use pitwall_protocol::ids::new_id;
use pitwall_protocol::pb;
use pitwall_protocol::pb::ErrorCode;
use pitwall_store::ProjectRow;
use prost::Message;
use sha2::{Digest, Sha256};
use tracing::warn;

use crate::copy::matches;
use crate::git::Env;
use crate::tools::{Tools, run_to_file};

/// The start of the name of the temporary file of a write (3.4 rule 3).
/// The whole name is this plus a new UUID (`pitwall_protocol::ids::new_id`).
const WRITE_PREFIX: &str = ".pitwall-write-";

/// The line of the exclude file of a project that makes git ignore those
/// temporary files. The engine adds it before it calls `write_file`.
pub const WRITE_EXCLUDE: &str = ".pitwall-write-*";

/// The mode of a file that `write_file` makes with `create`.
const NEW_FILE_MODE: u32 = 0o644;

/// The mode of each folder that `write_file` makes with `create`.
const NEW_FOLDER_MODE: u32 = 0o755;

/// The message of `TOOL_FAILED` when a file or a folder cannot be read.
const READ_FAILED: &str = "the file could not be read on the host";

/// The message of `TOOL_FAILED` when a write failed.
const WRITE_FAILED: &str = "the file could not be written on the host";

/// The message of `TOOL_FAILED` when a git command of `list_files` failed.
const LIST_FAILED: &str = "git could not list the files";

/// The text rule of a path (3.1). Pure: it does not look at the disk.
///
/// `path` is split at each `/`. It is refused with `INVALID_ARGUMENT` when:
///
/// - it is empty;
/// - it starts with `/` (absolute);
/// - one of its parts is empty (`a//b`, and a `/` at the end: `a/`);
/// - one of its parts is `.` or `..`;
/// - it holds a control character (`char::is_control`: NUL, U+0001 to
///   U+001F, U+007F, U+0080 to U+009F);
/// - one of its parts equals `.git` with no regard to the case of ASCII
///   letters (`.git`, `.GIT`, `.Git`: the disk of a Mac does not tell them
///   apart). `.gitignore` and `a.git` are fine: only the whole part counts.
///
/// Every other path is `Ok`. A `\` is a plain character. (A path that is
/// not UTF-8 cannot arrive: the schema has a string.)
///
/// The lead's, and written: `diff_file` of card E43 needs it too.
pub fn check_path(path: &str) -> Result<(), EngineError> {
    let refuse = |why: &str| Err(EngineError::invalid(format!("the path {why}")));
    if path.is_empty() {
        return refuse("is empty");
    }
    if path.starts_with('/') {
        return refuse("is absolute: a path is relative to the folder of the workspace");
    }
    if path.chars().any(char::is_control) {
        return refuse("holds a control character");
    }
    for part in path.split('/') {
        match part {
            "" => return refuse("has an empty part"),
            "." | ".." => return refuse("has a part that is . or .."),
            part if part.eq_ignore_ascii_case(".git") => return refuse("goes into the git folder"),
            _ => {}
        }
    }
    Ok(())
}

/// The path rule of 3.1: the real place on the disk that a path of a client
/// names, or would name. Not async: it only looks at the disk.
///
/// `workspace` is the folder of the workspace. `project.main_path` and
/// `project.settings.shared_folders` give the shared folders.
///
/// 1. `check_path(path)`: its error is returned.
/// 2. **The allowed roots**: `std::fs::canonicalize(workspace)` (when this
///    fails: `NOT_FOUND`), and `canonicalize(<main_path>/<shared>)` for each
///    entry of `shared_folders`. A shared folder that does not resolve is
///    left out.
/// 3. The walk starts at the first root. For each part of `path`, in
///    order, `next` is the place so far joined with the part, and
///    `std::fs::symlink_metadata(next)` says what is there:
///    - **Nothing** (the error kind `NotFound` or `NotADirectory`): the
///      walk ends. The answer is `next` joined with every part that is
///      left, as they are. Nothing exists below a place that is missing,
///      so no link can be there.
///    - **A link**: its target is read (`read_link`), made absolute from
///      the folder that holds the link, and resolved with `canonicalize`.
///      When one of the two fails (a link to nothing, a loop):
///      `NOT_FOUND`. The link is followed only when, for one of the
///      allowed roots, the resolved target is that root or is inside it
///      (compared part by part, `Path::starts_with`) **and** no part of
///      the resolved target below that root equals `.git` with no regard
///      to case. Then the walk goes on from the resolved target. Any other
///      link: `NOT_FOUND`.
///    - **Anything else** (a folder, a file, a FIFO, a socket, a device):
///      the walk goes on from `next`.
///    - Any other error of `symlink_metadata`: `TOOL_FAILED` with
///      `READ_FAILED`, the cause in the log.
/// 4. The answer is the place after the last part. A link at the last part
///    is followed by the same rule, so the answer is never a link.
///
/// The answer can name nothing (a new file) or something that is not a
/// plain file: the caller looks with `symlink_metadata`. It is always
/// inside an allowed root. The message of `NOT_FOUND` never holds the
/// target of a link.
pub fn resolve(workspace: &Path, project: &ProjectRow, path: &str) -> Result<PathBuf, EngineError> {
    check_path(path)?;
    let workspace_root = std::fs::canonicalize(workspace).map_err(|error| {
        warn!(%error, "the folder of the workspace could not be resolved");
        EngineError::not_found("the folder of the workspace is not there")
    })?;
    let mut roots = vec![workspace_root];
    for shared in &project.settings.shared_folders {
        if let Ok(root) = std::fs::canonicalize(Path::new(&project.main_path).join(shared)) {
            roots.push(root);
        }
    }
    let not_found = || EngineError::not_found("the path is not inside the workspace");
    let parts: Vec<&str> = path.split('/').collect();
    let mut current = roots[0].clone();
    let mut index = 0;
    while index < parts.len() {
        let next = current.join(parts[index]);
        match std::fs::symlink_metadata(&next) {
            Ok(metadata) if metadata.file_type().is_symlink() => {
                let link = std::fs::read_link(&next).map_err(|error| {
                    warn!(%error, "a link could not be read");
                    not_found()
                })?;
                let absolute = if link.is_absolute() { link } else { current.join(link) };
                let resolved = std::fs::canonicalize(&absolute).map_err(|error| {
                    warn!(%error, "a link could not be resolved");
                    not_found()
                })?;
                if !path_allowed(&roots, &resolved) {
                    return Err(not_found());
                }
                current = resolved;
                index += 1;
            }
            Ok(_) => {
                current = next;
                index += 1;
            }
            Err(error) if matches!(error.kind(), std::io::ErrorKind::NotFound | std::io::ErrorKind::NotADirectory) => {
                let mut answer = next;
                for part in &parts[index + 1..] {
                    answer = answer.join(part);
                }
                return Ok(answer);
            }
            Err(error) => {
                warn!(%error, "a path could not be looked at");
                return Err(EngineError::new(ErrorCode::ToolFailed, READ_FAILED));
            }
        }
    }
    Ok(current)
}

/// True when `target` is one of `roots`, or is inside one of them with no
/// `.git` part below that root. Both sides are real places (`canonicalize`).
fn path_allowed(roots: &[PathBuf], target: &Path) -> bool {
    roots.iter().any(|root| {
        if target == root {
            return true;
        }
        match target.strip_prefix(root) {
            Ok(rest) => rest
                .components()
                .all(|part| !part.as_os_str().to_str().is_some_and(|name| name.eq_ignore_ascii_case(".git"))),
            Err(_) => false,
        }
    })
}

/// Opens, to read, the plain file that a check found at `place`, and makes
/// sure that it is still that file (3.1, "no race"). Not async.
///
/// `place` is an answer of `resolve` (a real place, after links). `seen` is
/// what `symlink_metadata(place)` gave when the caller checked that it is
/// a plain file.
///
/// 1. `rustix::fs::open(place, OFlags::RDONLY | OFlags::NOFOLLOW |
///    OFlags::NONBLOCK | OFlags::CLOEXEC, Mode::empty())`. `NOFOLLOW`: a
///    link that took the place of the file is not followed (the open
///    fails). `NONBLOCK`: a FIFO that took its place does not make the
///    open wait.
/// 2. The open fails with `LOOP` (a link is there now), `NOENT` or
///    `NOTDIR`: `NOT_FOUND`. Any other failure: `TOOL_FAILED` with
///    `READ_FAILED`, the cause in the log.
/// 3. `rustix::fs::fstat` of the open file. Its device (`st_dev`) and its
///    inode (`st_ino`) must equal `seen.dev()` and `seen.ino()`
///    (`std::os::unix::fs::MetadataExt`), and it must be a plain file. Else
///    `NOT_FOUND`: another file is at the place now.
/// 4. The answer is the open file (`std::fs::File::from` of the owned
///    file descriptor: no `unsafe`). The caller reads from it, and takes
///    the size and the mode from `file.metadata()`, never from the path
///    again.
pub fn open_checked(place: &Path, seen: &std::fs::Metadata) -> Result<std::fs::File, EngineError> {
    let opened = rustix::fs::open(
        place,
        rustix::fs::OFlags::RDONLY | rustix::fs::OFlags::NOFOLLOW | rustix::fs::OFlags::NONBLOCK | rustix::fs::OFlags::CLOEXEC,
        rustix::fs::Mode::empty(),
    );
    let not_found = || EngineError::not_found("the file is not there");
    let fd = match opened {
        Ok(fd) => fd,
        Err(rustix::io::Errno::LOOP | rustix::io::Errno::NOENT | rustix::io::Errno::NOTDIR) => return Err(not_found()),
        Err(error) => return Err(read_failed(error)),
    };
    let stat = rustix::fs::fstat(&fd).map_err(read_failed)?;
    let plain = rustix::fs::FileType::from_raw_mode(stat.st_mode).is_file();
    if stat.st_dev as u64 != seen.dev() || stat.st_ino != seen.ino() || !plain {
        return Err(not_found());
    }
    Ok(std::fs::File::from(fd))
}

/// Makes a new file at `place` with the permission bits `mode`, open to
/// write (3.1, "no race"; 3.4 rule 3). Not async.
///
/// `rustix::fs::open(place, OFlags::WRONLY | OFlags::CREATE | OFlags::EXCL |
/// OFlags::NOFOLLOW | OFlags::CLOEXEC, Mode::from_raw_mode(0o600))`, then
/// `set_permissions` on the open file to `mode` (so the umask of the
/// engine does not change it, and nobody reads half a write of a private
/// file before that).
///
/// Anything at `place`, also a link, also a link to nothing: the error of
/// the open (`EXIST`) is `ALREADY_EXISTS`, and nothing is written through
/// the link. Any other failure: `TOOL_FAILED` with `WRITE_FAILED`, the
/// cause in the log; a file that this call made is removed.
pub fn create_exclusive(place: &Path, mode: u32) -> Result<std::fs::File, EngineError> {
    let opened = rustix::fs::open(
        place,
        rustix::fs::OFlags::WRONLY
            | rustix::fs::OFlags::CREATE
            | rustix::fs::OFlags::EXCL
            | rustix::fs::OFlags::NOFOLLOW
            | rustix::fs::OFlags::CLOEXEC,
        rustix::fs::Mode::from_raw_mode(0o600),
    );
    let file = match opened {
        Ok(fd) => std::fs::File::from(fd),
        Err(rustix::io::Errno::EXIST) => {
            return Err(EngineError::new(ErrorCode::AlreadyExists, "something is already at the path"));
        }
        Err(error) => return Err(write_failed(error)),
    };
    if let Err(error) = file.set_permissions(std::fs::Permissions::from_mode(mode)) {
        drop(file);
        if let Err(remove_error) = std::fs::remove_file(place) {
            warn!(%remove_error, "a new file could not be removed after a failure");
        }
        return Err(write_failed(error));
    }
    Ok(file)
}

/// The revision of the bytes of a file (CONTRACTS-6.md section 1): their
/// SHA-256 (`sha2::Sha256`), as 64 hex characters in lower case. The bytes
/// are those of the disk: no git filter, no change of line ends.
///
/// The revision of no bytes is
/// `e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855`.
pub fn revision(bytes: &[u8]) -> String {
    const HEX: &[u8; 16] = b"0123456789abcdef";
    let digest = Sha256::digest(bytes);
    let mut text = String::with_capacity(64);
    for byte in digest {
        text.push(HEX[(byte >> 4) as usize] as char);
        text.push(HEX[(byte & 0x0f) as usize] as char);
    }
    text
}

/// The state of a path from the two letters `XY` of one record of
/// `git status --porcelain=v2` (3.2 rule 3). `X` is the index, `Y` the
/// worktree; a `.` is "no change". Pure. The rules, the first that fits:
///
/// 1. `xy` is `??`: `UNTRACKED`.
/// 2. `U` is one of the two letters, or `xy` is `AA` or `DD`: `CONFLICT`.
/// 3. `Y` is `D`: `DELETED`. `Y` is `M` or `T`: `MODIFIED`. `Y` is `A` (a
///    file added with `git add -N`): `ADDED`.
/// 4. `X` is `A`: `ADDED`. `X` is `D`: `DELETED`. `X` is `M` or `T`:
///    `MODIFIED`. `X` is `R` or `C`: `RENAMED`.
/// 5. Anything else, also a text that does not have two characters:
///    `CLEAN`.
///
/// So `.M` and `MM` are `MODIFIED`, `AM` is `MODIFIED` (the worktree letter
/// is first), `A.` is `ADDED`, `D.` and `.D` are `DELETED`, `UU`, `AU` and
/// `DD` are `CONFLICT`.
pub fn git_state(xy: &str) -> pb::FileGitState {
    use pb::FileGitState as State;
    let bytes = xy.as_bytes();
    if bytes.len() != 2 {
        return State::Clean;
    }
    let (x, y) = (bytes[0], bytes[1]);
    if x == b'?' && y == b'?' {
        return State::Untracked;
    }
    if x == b'U' || y == b'U' || (x == b'A' && y == b'A') || (x == b'D' && y == b'D') {
        return State::Conflict;
    }
    match y {
        b'D' => return State::Deleted,
        b'M' | b'T' => return State::Modified,
        b'A' => return State::Added,
        _ => {}
    }
    match x {
        b'A' => State::Added,
        b'D' => State::Deleted,
        b'M' | b'T' => State::Modified,
        b'R' | b'C' => State::Renamed,
        _ => State::Clean,
    }
}

/// One path of a list, before its kind and its size are known.
#[derive(Clone)]
pub(crate) struct Item {
    /// The bytes of the relative path, with `/`.
    pub(crate) path: Vec<u8>,
    /// `None`: an untracked path; `symlink_metadata` decides its kind.
    kind: Option<pb::FileKind>,
    git: pb::FileGitState,
    /// `None`: a plain file whose size only the page needs.
    bytes: Option<u64>,
}

/// `list_files` (3.2): one page of the tree of a workspace.
///
/// `tools.git` is the program. `env` goes to every git run. Each of the
/// three git lists below can be long: run them with
/// `crate::tools::run_to_file` and `TOOL_TIMEOUT`. `tmp` is a folder that
/// exists, for the output files: name them `pitwall-files-<new uuid>`
/// (`pitwall_protocol::ids::new_id`) and remove them before the function
/// returns, in every case. `after` is the last path of the page before, and empty
/// for the first page. It is compared as bytes and not checked.
///
/// # A project of kind `GIT`
///
/// Every git command runs in `workspace`.
///
/// 1. **The first source**:
///    `git ls-files -s --cached --others --exclude-standard -z`. The output
///    is a list of records, each ended by a NUL. A record that starts with
///    6 digits, a space, a hex object ID, a space, one digit and a tab is a
///    **tracked** record `<mode> <object> <stage>\t<path>` (the ID is one
///    or more hex digits; a file that git does not track and whose name
///    looks like such a record is read as one, and that is accepted): mode
///    `120000` is the kind `LINK`, `160000` is `SUBMODULE`, any other is
///    `FILE`.
///    Every other record is the bare path of an **untracked** entry: a
///    path that ends with `/` is a folder that is a git repository of its
///    own, and is one entry of the kind `SUBMODULE` whose path has no `/`
///    at its end (`nested/` gives `nested`); for any other one
///    `symlink_metadata` gives the kind: a link is `LINK` (it is not
///    followed), a plain file is `FILE`, and an entry that is neither, or
///    that is gone, is not listed. Look only at the untracked paths that
///    the page needs (to fill it, and to know `more`): never at every path
///    of a big tree.
/// 2. **The second source**:
///    `git --no-optional-locks status --porcelain=v2 -z --untracked-files=all --no-renames`
///    (`--no-optional-locks` is an option of `git`, before `status`: the
///    app asks for this list again and again while an agent runs git in
///    the same worktree, and a status that takes the lock of the index
///    would make that git fail). Its records, each ended by a NUL:
///    - `1 <XY> <sub> <mH> <mI> <mW> <hH> <hI> <path>`: the path is what
///      follows the 8th space.
///    - `u <XY> <sub> <m1> <m2> <m3> <mW> <h1> <h2> <h3> <path>`: the path
///      is what follows the 10th space. The state is `CONFLICT`.
///    - `? <path>`: the state is `UNTRACKED`. A `/` at the end is removed.
///    - A record that starts with `#` or `!`, and any other: skipped.
///
///    The state of a `1` record is `git_state(XY)`. A path with a `?`
///    record and another record (a file taken out of the index with
///    `git rm --cached` and kept on the disk) is `UNTRACKED`.
///
///    The git helper adds `--ignore-submodules=all` (CONTRACTS-5.md section
///    16 rule 6): git never walks into a nested repository for this list.
///    So a gitlink whose inner `HEAD` moved, or whose inner work tree has
///    changes, shows `CLEAN`: nothing inside it is read. That also hides
///    the staged state of a gitlink, so a gitlink gets that one from a
///    fourth run that reads no work tree (`staged_gitlinks`): a gitlink
///    whose index entry differs from `HEAD`'s gets `ADDED`, `DELETED` or
///    `MODIFIED`, as `git_state` gives it.
/// 3. **The paths** are those of both sources together: a file deleted
///    with `git rm` is in the second source only, and is an entry of the
///    kind `FILE`. Each path is listed once (git lists a path in conflict
///    three times: the kind is that of its first record). A path that the
///    second source does not name has the state `CLEAN`.
/// 4. **The roots** (rule 2 of 3.2), listed though git ignores them. Each
///    entry has the kind `FILE` and the state `IGNORED`. A path that the
///    two sources gave already keeps the entry of the sources.
///    - Every plain file under `<workspace>/.context`, at any depth.
///    - Every plain file under `<workspace>/<shared>` for each entry of
///      `project.settings.shared_folders`, in their order. `<shared>` in
///      the worktree is a link to `<main_path>/<shared>`: this one link is
///      followed, and only when `resolve(workspace, project, <shared>)`
///      allows it. The paths of the entries start with `<shared>/`.
///      A `<shared>` that `resolve` refuses (a link to another place) is
///      not walked at all.
///    - `.context` is walked only when `symlink_metadata` says that it is
///      a folder: one that is a link is not walked.
///    - The walk of both: `read_dir` and `symlink_metadata`. A folder is
///      entered, except one whose name equals `.git` with no regard to
///      case. A link is never followed and is not listed. A FIFO, a socket
///      and a device are not listed. A folder that cannot be read is
///      skipped, with a line in the log. The names of one folder are taken
///      in byte order. The walk stops when all roots together gave
///      `FILE_LIST_MAX` entries: `cut` of the answer is true when a file
///      was left out for that.
///    - The files of the copy list: one more run,
///      `git ls-files --others --ignored --exclude-standard --directory -z`.
///      Each record that does not end with `/`, that matches a pattern of
///      `project.settings.copy_list` (`crate::copy::matches(pattern, path)`)
///      and that is a plain file (`symlink_metadata`: a link is not) is an
///      entry. They do not count for `FILE_LIST_MAX`. A record that is not
///      UTF-8 matches no pattern, and is not counted in `skipped_names`.
/// 5. **Names.** A path that is not valid UTF-8 is not listed.
///    `skipped_names` is the count of such paths, each counted once, of the
///    two sources and the walks, in the whole tree (not only in this
///    page). In a walk, each file below a folder with such a name counts.
///    A path that `check_path` would refuse (a name with a tab) is listed
///    all the same: a read of it is refused.
/// 6. **The order and the page.** The entries are sorted by the bytes of
///    their paths. The page holds the entries whose path is after `after`
///    in that order (all of them when `after` is empty), from the first:
///    at most `FILE_LIST_PAGE` entries, and as long as the sum of
///    `prost::Message::encoded_len` of the entries of the page stays at or
///    below `FILE_LIST_PAGE_BYTES`. The first entry of a page is always
///    taken. `more` is true when an entry after the last one of the page
///    exists.
/// 7. **`bytes`** of an entry is the size that `symlink_metadata` gives
///    for `<workspace>/<path>`. It is 0 for the kinds `LINK` and
///    `SUBMODULE`, and for a file that is not there (the state `DELETED`:
///    it is listed, so that the tree shows it). Only the entries of the
///    page need it.
///
/// A git command that does not start, does not end in time or ends with a
/// status that is not 0: `TOOL_FAILED` with `LIST_FAILED`, the cause in the
/// log. A file of `tmp` that cannot be read: the same.
///
/// # A project of kind `FOLDER`
///
/// No git runs (rule 6 of 3.2). The entries are every plain file under
/// `workspace`, at any depth, with the kind `FILE`, the state `CLEAN` and
/// its size. The walk is the one of the roots above (links not followed
/// and not listed, names in byte order), and it does not enter a folder
/// whose name equals `.git` with no regard to case, is one of
/// `pitwall_core::limits::REBUILD_FOLDERS`, or is an entry of
/// `project.settings.rebuildable` that has no `/` (an entry with a `/` is
/// compared with the whole relative path of the folder). A plain file
/// whose name starts with `WRITE_PREFIX` is not listed: no exclude file
/// hides it here. The walk stops at `FILE_LIST_MAX` entries: `cut` is true
/// when a file was left out for that. Rules 5 and 6 hold. Each page walks
/// the folder again.
pub async fn list_files(
    tools: &Tools,
    workspace: &Path,
    project: &ProjectRow,
    env: &Env,
    tmp: &Path,
    after: &str,
) -> Result<pb::FileList, EngineError> {
    if project.kind == pb::ProjectKind::Folder {
        return list_folder(workspace, project, after).await;
    }
    list_git(tools, workspace, project, env, tmp, after).await
}

/// A page of a project of kind `FOLDER`: the walk runs off the runtime.
async fn list_folder(workspace: &Path, project: &ProjectRow, after: &str) -> Result<pb::FileList, EngineError> {
    let workspace = workspace.to_path_buf();
    let project = project.clone();
    let after = after.to_string();
    tokio::task::spawn_blocking(move || {
        let mut items = Vec::new();
        let mut skipped = 0u32;
        let mut cut = false;
        walk_folder(&workspace, b"", &project, &mut items, &mut skipped, &mut cut, FILE_LIST_MAX);
        items.sort_by(|a, b| a.path.cmp(&b.path));
        Ok(make_page(items, &workspace, &after, skipped, cut))
    })
    .await
    .map_err(|error| EngineError::internal("the file list", error))?
}

/// A page of a project of kind `GIT`: four git runs, then the parse and
/// the walks off the runtime. The output files go away in every case.
async fn list_git(
    tools: &Tools,
    workspace: &Path,
    project: &ProjectRow,
    env: &Env,
    tmp: &Path,
    after: &str,
) -> Result<pb::FileList, EngineError> {
    let files = [
        tmp.join(format!("pitwall-files-{}", new_id())),
        tmp.join(format!("pitwall-files-{}", new_id())),
        tmp.join(format!("pitwall-files-{}", new_id())),
        tmp.join(format!("pitwall-files-{}", new_id())),
    ];
    let result = gather_git(tools, workspace, project, env, &files, after).await;
    for path in &files {
        if let Err(error) = std::fs::remove_file(path)
            && error.kind() != std::io::ErrorKind::NotFound
        {
            warn!(%error, "a temporary file of the list could not be removed");
        }
    }
    result
}

/// The four git lists, their output read, then `build_git_list`.
async fn gather_git(
    tools: &Tools,
    workspace: &Path,
    project: &ProjectRow,
    env: &Env,
    files: &[PathBuf; 4],
    after: &str,
) -> Result<pb::FileList, EngineError> {
    run_list(
        tools,
        &["ls-files", "-s", "--cached", "--others", "--exclude-standard", "-z"],
        workspace,
        env,
        &files[0],
    )
    .await?;
    run_list(
        tools,
        &[
            "--no-optional-locks",
            "status",
            "--porcelain=v2",
            "-z",
            "--untracked-files=all",
            "--no-renames",
        ],
        workspace,
        env,
        &files[1],
    )
    .await?;
    run_list(
        tools,
        &["ls-files", "--others", "--ignored", "--exclude-standard", "--directory", "-z"],
        workspace,
        env,
        &files[2],
    )
    .await?;
    let staged_links = staged_gitlinks(tools, workspace, env, &files[3]).await?;
    let first = read_output(&files[0]).await?;
    let second = read_output(&files[1]).await?;
    let copies = read_output(&files[2]).await?;
    let workspace = workspace.to_path_buf();
    let project = project.clone();
    let after = after.to_string();
    tokio::task::spawn_blocking(move || build_git_list(&workspace, &project, &first, &second, &copies, staged_links.as_deref(), &after))
        .await
        .map_err(|error| EngineError::internal("the file list", error))?
}

/// The tree of `HEAD`, for the staged state of the gitlinks (CONTRACTS-5.md
/// section 16 rule 6). `git status` runs with `--ignore-submodules=all`, so
/// that it never walks into a nested repository, and that also hides a
/// gitlink that is staged. So the gitlinks of the index (the first list)
/// are compared with those of `git ls-tree -r -z --full-tree HEAD`, which
/// reads no work tree. `None`: the worktree has no commit yet, so each
/// gitlink of the index is added.
async fn staged_gitlinks(tools: &Tools, workspace: &Path, env: &Env, out: &Path) -> Result<Option<Vec<u8>>, EngineError> {
    let args = ["ls-tree", "-r", "-z", "--full-tree", "HEAD"];
    let outcome = run_to_file(&tools.git, &args, workspace, env, TOOL_TIMEOUT, out)
        .await
        .map_err(list_failed)?;
    if outcome.success() {
        return read_output(out).await.map(Some);
    }
    match crate::git::commit_of(tools, workspace, "HEAD", env).await {
        Ok(None) => Ok(None),
        Ok(Some(_)) => Err(list_failed(format!(
            "git ls-tree ended with {:?}: {}",
            outcome.status,
            outcome.stderr.trim()
        ))),
        Err(error) => Err(list_failed(error)),
    }
}

/// The mode, the object ID and the path of each record of `git ls-files -s
/// -z` (`<mode> <id> <stage>\t<path>`, stage 0 only: a conflict has its
/// state from `git status`) or of `git ls-tree -r -z` (`<mode> <type>
/// <id>\t<path>`). The bare paths of untracked files are left out.
fn entries_of(listed: &[u8], tree: bool) -> BTreeMap<&[u8], (&[u8], &[u8])> {
    let mut out = BTreeMap::new();
    for record in listed.split(|&byte| byte == 0) {
        let Some(tab) = record.iter().position(|&byte| byte == b'\t') else {
            continue;
        };
        let fields: Vec<&[u8]> = record[..tab].split(|&byte| byte == b' ').collect();
        if fields.len() != 3 {
            continue;
        }
        let (mode, id) = if tree {
            (fields[0], fields[2])
        } else {
            if !is_tracked_record(&fields) || fields[2] != b"0" {
                continue;
            }
            (fields[0], fields[1])
        };
        out.insert(&record[tab + 1..], (mode, id));
    }
    out
}

/// The paths of `git ls-files -s -z` records of a stage other than 0.
fn conflicted_paths(listed: &[u8]) -> std::collections::BTreeSet<&[u8]> {
    listed
        .split(|&byte| byte == 0)
        .filter_map(|record| {
            let tab = record.iter().position(|&byte| byte == b'\t')?;
            let fields: Vec<&[u8]> = record[..tab].split(|&byte| byte == b' ').collect();
            (fields.len() == 3 && fields[2] != b"0").then(|| &record[tab + 1..])
        })
        .collect()
}

/// The states of the gitlinks: the index (`first`, the `git ls-files -s`
/// list) against the tree of `HEAD` (`head`, see `staged_gitlinks`). A path
/// that is a gitlink on one side only, or on both with another commit, is
/// added, deleted, or modified. `None`: no commit yet, and every gitlink of
/// the index is added.
fn parse_staged_gitlinks(first: &[u8], head: Option<&[u8]>, map: &mut BTreeMap<Vec<u8>, Item>) {
    const LINK: &[u8] = b"160000";
    let index = entries_of(first, false);
    let Some(head) = head else {
        for (path, _) in index.iter().filter(|(_, (mode, _))| *mode == LINK) {
            set_state(map, path, git_state("A."), false);
        }
        return;
    };
    let head = entries_of(head, true);
    for (path, (_, id)) in index.iter().filter(|(_, (mode, _))| *mode == LINK) {
        let state = match head.get(path) {
            None => "A.",
            Some((then, then_id)) if *then == LINK && then_id == id => continue,
            Some((then, _)) if *then == LINK => "M.",
            Some(_) => "T.",
        };
        set_state(map, path, git_state(state), false);
    }
    // A path in conflict has only stages 1 to 3: it keeps the state that
    // `git status` gave it, never `DELETED`.
    let in_conflict = conflicted_paths(first);
    for (path, _) in head
        .iter()
        .filter(|(path, (mode, _))| *mode == LINK && !in_conflict.contains(*path))
    {
        let state = match index.get(path) {
            None => "D.",
            Some((now, _)) if *now == LINK => continue,
            Some(_) => "T.",
        };
        set_state(map, path, git_state(state), false);
    }
}

/// One git list, to a file. A command that does not start, does not end in
/// time or ends with a status that is not 0: `LIST_FAILED`, the cause in
/// the log.
async fn run_list(tools: &Tools, args: &[&str], workspace: &Path, env: &Env, out: &Path) -> Result<(), EngineError> {
    let outcome = run_to_file(&tools.git, args, workspace, env, TOOL_TIMEOUT, out)
        .await
        .map_err(list_failed)?;
    if !outcome.success() {
        return Err(list_failed(format!(
            "git ended with {:?}: {}",
            outcome.status,
            outcome.stderr.trim()
        )));
    }
    Ok(())
}

/// The bytes of the output of one git list.
async fn read_output(path: &Path) -> Result<Vec<u8>, EngineError> {
    tokio::fs::read(path).await.map_err(list_failed)
}

/// The paths of both sources, the roots and the copy list, then one page.
fn build_git_list(
    workspace: &Path,
    project: &ProjectRow,
    first: &[u8],
    second: &[u8],
    copies: &[u8],
    staged_links: Option<&[u8]>,
    after: &str,
) -> Result<pb::FileList, EngineError> {
    let mut map: BTreeMap<Vec<u8>, Item> = BTreeMap::new();
    let mut skipped: HashSet<Vec<u8>> = HashSet::new();
    for record in first.split(|&byte| byte == 0) {
        parse_source1(record, &mut map, &mut skipped);
    }
    for record in second.split(|&byte| byte == 0) {
        parse_status(record, false, &mut map);
    }
    parse_staged_gitlinks(first, staged_links, &mut map);
    for record in second.split(|&byte| byte == 0) {
        parse_status(record, true, &mut map);
    }
    let cut = walk_roots(workspace, project, &mut map, &mut skipped, FILE_LIST_MAX);
    parse_copies(workspace, project, copies, &mut map);
    let items: Vec<Item> = map.into_values().collect();
    Ok(make_page(items, workspace, after, skipped.len() as u32, cut))
}

/// One record of `git ls-files -s`: a tracked record, or a bare untracked
/// path. A path that is not valid UTF-8 goes into `skipped`.
fn parse_source1(record: &[u8], map: &mut BTreeMap<Vec<u8>, Item>, skipped: &mut HashSet<Vec<u8>>) {
    if record.is_empty() {
        return;
    }
    let mut tracked = None;
    if let Some(tab) = record.iter().position(|&byte| byte == b'\t') {
        let fields: Vec<&[u8]> = record[..tab].split(|&byte| byte == b' ').collect();
        if fields.len() == 3 && is_tracked_record(&fields) {
            tracked = Some((kind_of_mode(fields[0]), record[tab + 1..].to_vec()));
        }
    }
    let (kind, path) = match tracked {
        Some((kind, path)) => (Some(kind), path),
        None => {
            let mut path = record.to_vec();
            let kind = if path.ends_with(b"/") {
                path.pop();
                Some(pb::FileKind::Submodule)
            } else {
                None
            };
            (kind, path)
        }
    };
    match std::str::from_utf8(&path) {
        Ok(_) => {}
        Err(_) => {
            skipped.insert(path.clone());
        }
    }
    let bytes = match kind {
        Some(pb::FileKind::Link | pb::FileKind::Submodule) => Some(0),
        _ => None,
    };
    map.entry(path.clone()).or_insert_with(|| Item {
        path,
        kind,
        git: pb::FileGitState::Clean,
        bytes,
    });
}

/// True when the three fields before the tab are `mode object stage` with
/// the shape of a tracked record.
fn is_tracked_record(fields: &[&[u8]]) -> bool {
    fields[0].len() == 6
        && fields[0].iter().all(u8::is_ascii_digit)
        && !fields[1].is_empty()
        && fields[1].iter().all(u8::is_ascii_hexdigit)
        && fields[2].len() == 1
        && fields[2][0].is_ascii_digit()
}

/// The kind that the mode of a tracked record names.
fn kind_of_mode(mode: &[u8]) -> pb::FileKind {
    match mode {
        b"120000" => pb::FileKind::Link,
        b"160000" => pb::FileKind::Submodule,
        _ => pb::FileKind::File,
    }
}

/// One record of `git status --porcelain=v2`. `untracked_pass` runs the `?`
/// records after the others, so that a `?` path wins.
fn parse_status(record: &[u8], untracked_pass: bool, map: &mut BTreeMap<Vec<u8>, Item>) {
    if !untracked_pass {
        if record.starts_with(b"1 ")
            && let Some(rest) = after_nth_space(record, 8)
        {
            let xy = std::str::from_utf8(&record[2..4]).unwrap_or("");
            set_state(map, rest, git_state(xy), false);
        } else if record.starts_with(b"u ")
            && let Some(rest) = after_nth_space(record, 10)
        {
            set_state(map, rest, pb::FileGitState::Conflict, false);
        }
    } else if record.starts_with(b"? ") {
        let rest = &record[2..];
        let rest = if rest.ends_with(b"/") { &rest[..rest.len() - 1] } else { rest };
        set_state(map, rest, pb::FileGitState::Untracked, true);
    }
}

/// The path that follows the `n`th space of a record.
fn after_nth_space(record: &[u8], n: usize) -> Option<&[u8]> {
    let mut seen = 0usize;
    for (index, &byte) in record.iter().enumerate() {
        if byte == b' ' {
            seen += 1;
            if seen == n {
                return Some(&record[index + 1..]);
            }
        }
    }
    None
}

/// Writes the state of one path of `git status`. A path that is not there
/// yet is made an entry: `FILE` for a `1` or a `u` record, an untracked
/// one for a `?` record.
fn set_state(map: &mut BTreeMap<Vec<u8>, Item>, path: &[u8], state: pb::FileGitState, untracked: bool) {
    if let Some(item) = map.get_mut(path) {
        if untracked || item.git != pb::FileGitState::Untracked {
            item.git = state;
        }
        return;
    }
    let path = path.to_vec();
    let kind = if untracked { None } else { Some(pb::FileKind::File) };
    map.insert(
        path.clone(),
        Item {
            path,
            kind,
            git: state,
            bytes: None,
        },
    );
}

/// The roots of 3.2 rule 4: `.context` and every shared folder, then the
/// copy list. Answers whether the walk hit its limit.
fn walk_roots(
    workspace: &Path,
    project: &ProjectRow,
    map: &mut BTreeMap<Vec<u8>, Item>,
    skipped: &mut HashSet<Vec<u8>>,
    limit: usize,
) -> bool {
    let mut count = 0usize;
    let mut cut = false;
    let context = workspace.join(".context");
    if std::fs::symlink_metadata(&context).is_ok_and(|metadata| metadata.is_dir()) {
        walk_root_dir(&context, b".context/", map, skipped, &mut count, &mut cut, limit);
    }
    for shared in &project.settings.shared_folders {
        if cut {
            break;
        }
        match resolve(workspace, project, shared) {
            Ok(real) => {
                let prefix = format!("{shared}/");
                walk_root_dir(&real, prefix.as_bytes(), map, skipped, &mut count, &mut cut, limit);
            }
            Err(error) => {
                warn!(%error, shared, "a shared folder was not walked");
            }
        }
    }
    cut
}

/// One folder of the roots. A link is never followed and is not listed. The
/// names are taken in byte order. The walk stops at `limit` files.
fn walk_root_dir(
    dir: &Path,
    prefix: &[u8],
    map: &mut BTreeMap<Vec<u8>, Item>,
    skipped: &mut HashSet<Vec<u8>>,
    count: &mut usize,
    cut: &mut bool,
    limit: usize,
) {
    if *cut {
        return;
    }
    let entries = match std::fs::read_dir(dir) {
        Ok(entries) => entries,
        Err(error) => {
            warn!(%error, "a folder of the roots could not be read");
            return;
        }
    };
    let mut names: Vec<(Vec<u8>, PathBuf)> = Vec::new();
    for entry in entries {
        match entry {
            Ok(entry) => names.push((entry.file_name().as_bytes().to_vec(), entry.path())),
            Err(error) => warn!(%error, "an entry of the roots could not be read"),
        }
    }
    names.sort_by(|a, b| a.0.cmp(&b.0));
    for (name, path) in names {
        if *cut {
            return;
        }
        let metadata = match std::fs::symlink_metadata(&path) {
            Ok(metadata) => metadata,
            Err(error) => {
                warn!(%error, "an entry of the roots could not be looked at");
                continue;
            }
        };
        let file_type = metadata.file_type();
        if file_type.is_dir() {
            if name.eq_ignore_ascii_case(b".git") {
                continue;
            }
            let mut child = prefix.to_vec();
            child.extend_from_slice(&name);
            child.push(b'/');
            walk_root_dir(&path, &child, map, skipped, count, cut, limit);
        } else if file_type.is_file() {
            if *count >= limit {
                *cut = true;
                return;
            }
            let mut relative = prefix.to_vec();
            relative.extend_from_slice(&name);
            *count += 1;
            if std::str::from_utf8(&relative).is_err() {
                skipped.insert(relative);
                continue;
            }
            map.entry(relative.clone()).or_insert_with(|| Item {
                path: relative,
                kind: Some(pb::FileKind::File),
                git: pb::FileGitState::Ignored,
                bytes: Some(metadata.len()),
            });
        }
    }
}

/// One folder of a project of kind `FOLDER`. `.git`, the rebuild folders
/// and the `rebuildable` entries of the project are not entered; a link, a
/// FIFO, a socket and a device are not listed; a leftover write file is not
/// listed. The walk stops at `limit` files.
pub(crate) fn walk_folder(
    dir: &Path,
    prefix: &[u8],
    project: &ProjectRow,
    items: &mut Vec<Item>,
    skipped: &mut u32,
    cut: &mut bool,
    limit: usize,
) {
    if *cut {
        return;
    }
    let entries = match std::fs::read_dir(dir) {
        Ok(entries) => entries,
        Err(error) => {
            warn!(%error, "a folder could not be read");
            return;
        }
    };
    let mut names: Vec<(Vec<u8>, PathBuf)> = Vec::new();
    for entry in entries {
        match entry {
            Ok(entry) => names.push((entry.file_name().as_bytes().to_vec(), entry.path())),
            Err(error) => warn!(%error, "an entry could not be read"),
        }
    }
    names.sort_by(|a, b| a.0.cmp(&b.0));
    for (name, path) in names {
        if *cut {
            return;
        }
        let metadata = match std::fs::symlink_metadata(&path) {
            Ok(metadata) => metadata,
            Err(error) => {
                warn!(%error, "an entry could not be looked at");
                continue;
            }
        };
        let file_type = metadata.file_type();
        if file_type.is_dir() {
            if name.eq_ignore_ascii_case(b".git") || REBUILD_FOLDERS.iter().any(|folder| name.as_slice() == folder.as_bytes()) {
                continue;
            }
            let mut relative = prefix.to_vec();
            relative.extend_from_slice(&name);
            let rebuild = project.settings.rebuildable.iter().any(|entry| {
                if entry.contains('/') {
                    relative.as_slice() == entry.as_bytes()
                } else {
                    name.as_slice() == entry.as_bytes()
                }
            });
            if rebuild {
                continue;
            }
            let mut child = relative;
            child.push(b'/');
            walk_folder(&path, &child, project, items, skipped, cut, limit);
        } else if file_type.is_file() {
            if name.starts_with(WRITE_PREFIX.as_bytes()) {
                continue;
            }
            if items.len() >= limit {
                *cut = true;
                return;
            }
            let mut relative = prefix.to_vec();
            relative.extend_from_slice(&name);
            match String::from_utf8(relative.clone()) {
                Ok(_) => items.push(Item {
                    path: relative,
                    kind: Some(pb::FileKind::File),
                    git: pb::FileGitState::Clean,
                    bytes: Some(metadata.len()),
                }),
                Err(_) => *skipped += 1,
            }
        }
    }
}

/// The files of the copy list (`project.settings.copy_list`): a plain file
/// that git ignores and a pattern picks. A record that is not UTF-8 matches
/// no pattern and is not counted in `skipped_names`.
fn parse_copies(workspace: &Path, project: &ProjectRow, records: &[u8], map: &mut BTreeMap<Vec<u8>, Item>) {
    for record in records.split(|&byte| byte == 0) {
        if record.is_empty() || record.ends_with(b"/") {
            continue;
        }
        let Ok(path) = std::str::from_utf8(record) else {
            continue;
        };
        if !project.settings.copy_list.iter().any(|pattern| matches(pattern, path)) {
            continue;
        }
        let metadata = match std::fs::symlink_metadata(workspace.join(OsStr::from_bytes(record))) {
            Ok(metadata) => metadata,
            Err(_) => continue,
        };
        if !metadata.file_type().is_file() {
            continue;
        }
        let path = record.to_vec();
        map.entry(path.clone()).or_insert_with(|| Item {
            path,
            kind: Some(pb::FileKind::File),
            git: pb::FileGitState::Ignored,
            bytes: Some(metadata.len()),
        });
    }
}

/// The kind and the size of one item, for the page. An untracked item is
/// looked at now; an entry that is neither a plain file nor a link is not
/// listed.
fn resolve_kind_bytes(workspace: &Path, item: &Item) -> Option<(pb::FileKind, u64)> {
    match item.kind {
        Some(kind) => {
            let bytes = match item.bytes {
                Some(bytes) => bytes,
                None => std::fs::symlink_metadata(workspace.join(OsStr::from_bytes(&item.path)))
                    .map(|metadata| metadata.len())
                    .unwrap_or(0),
            };
            Some((kind, bytes))
        }
        None => {
            let full = workspace.join(OsStr::from_bytes(&item.path));
            match std::fs::symlink_metadata(&full) {
                Ok(metadata) if metadata.file_type().is_symlink() => Some((pb::FileKind::Link, 0)),
                Ok(metadata) if metadata.file_type().is_file() => Some((pb::FileKind::File, metadata.len())),
                _ => None,
            }
        }
    }
}

/// One page of `items`, sorted by path bytes: at most `FILE_LIST_PAGE`
/// entries and `FILE_LIST_PAGE_BYTES` of encoded entries.
fn make_page(items: Vec<Item>, workspace: &Path, after: &str, skipped_names: u32, cut: bool) -> pb::FileList {
    let after_bytes = after.as_bytes();
    let mut entries: Vec<pb::FileEntry> = Vec::new();
    let mut sum = 0usize;
    let mut more = false;
    for item in items {
        if item.path.as_slice() <= after_bytes {
            continue;
        }
        let Ok(path) = String::from_utf8(item.path.clone()) else {
            continue;
        };
        let Some((kind, bytes)) = resolve_kind_bytes(workspace, &item) else {
            continue;
        };
        let entry = pb::FileEntry {
            path,
            kind: kind as i32,
            git: item.git as i32,
            bytes,
        };
        let length = entry.encoded_len();
        if entries.is_empty() {
            sum = length;
            entries.push(entry);
            continue;
        }
        if entries.len() >= FILE_LIST_PAGE || sum + length > FILE_LIST_PAGE_BYTES {
            more = true;
            break;
        }
        sum += length;
        entries.push(entry);
    }
    pb::FileList {
        entries,
        more,
        cut,
        skipped_names,
    }
}

/// `read_file` (3.3): the bytes of one file, with its revision.
/// `read.workspace_id` is not read here.
///
/// 1. `resolve(workspace, project, &read.path)`: its error is returned.
/// 2. `symlink_metadata` of that place. Nothing there (the error kind
///    `NotFound` or `NotADirectory`): `NOT_FOUND`. Any other error:
///    `TOOL_FAILED` with `READ_FAILED`. Not a plain file (a folder, a
///    FIFO, a socket, a device): `FAILED_PRECONDITION`. A FIFO is never
///    opened: an open would wait for ever.
/// 3. `open_checked(place, &metadata of step 2)`: its error is returned.
///    Everything below reads the open file, and its size and mode come
///    from the metadata of the open file.
/// 4. **A file of at most `FILE_READ_MAX_BYTES`**: all of it is read.
///    `bytes` is the count of bytes read, `revision` is `revision(all)`,
///    `text` is true when all of it is valid UTF-8 (an empty file is
///    text), `binary` is true when its first `BINARY_SNIFF_BYTES` bytes
///    hold a NUL. `data` is the part from `read.offset`, at most
///    `min(read.max_bytes, FILE_READ_MAX_BYTES)` bytes. An offset at or
///    after the end gives no data, and is no error. `max_bytes` 0 gives no
///    data: a cheap look at the revision.
/// 5. **A bigger file** (by the size of step 3, or when the read finds more
///    than `FILE_READ_MAX_BYTES` bytes): it is never read whole. `revision`
///    is empty, `text` is false, `bytes` is its size, `binary` comes from
///    its first `BINARY_SNIFF_BYTES` bytes, and `data` is at most
///    `min(read.max_bytes, FILE_READ_MAX_BYTES)` bytes from `read.offset`
///    (a seek). An offset at or after the end gives no data here too.
/// 6. The rest of the answer: `path` is `read.path` as it came, `offset` is
///    `read.offset`, `mode` is the permission bits of the file (its mode
///    and `0o7777`), `written` is false.
///
/// An open or a read that fails: `TOOL_FAILED` with `READ_FAILED`, the
/// cause in the log.
pub async fn read_file(workspace: &Path, project: &ProjectRow, read: &pb::ReadFile) -> Result<pb::FileContent, EngineError> {
    let workspace = workspace.to_path_buf();
    let project = project.clone();
    let read = read.clone();
    tokio::task::spawn_blocking(move || read_blocking(&workspace, &project, &read))
        .await
        .map_err(|error| EngineError::internal("read_file", error))?
}

/// The disk work of `read_file`, off the runtime.
fn read_blocking(workspace: &Path, project: &ProjectRow, read: &pb::ReadFile) -> Result<pb::FileContent, EngineError> {
    let place = resolve(workspace, project, &read.path)?;
    let seen = match std::fs::symlink_metadata(&place) {
        Ok(metadata) => metadata,
        Err(error) if matches!(error.kind(), std::io::ErrorKind::NotFound | std::io::ErrorKind::NotADirectory) => {
            return Err(EngineError::not_found("the file is not there"));
        }
        Err(error) => return Err(read_failed(error)),
    };
    if !seen.file_type().is_file() {
        return Err(EngineError::new(ErrorCode::FailedPrecondition, "the path is not a plain file"));
    }
    let mut file = open_checked(&place, &seen)?;
    let metadata = file.metadata().map_err(read_failed)?;
    let mode = metadata.permissions().mode() & 0o7777;
    let size = metadata.len();
    let mut all = Vec::new();
    let mut big = size > FILE_READ_MAX_BYTES;
    let mut observed = size;
    if !big {
        let (bytes, overflow) = read_bounded(&mut file).map_err(read_failed)?;
        all = bytes;
        if overflow {
            observed = all.len() as u64;
            big = true;
            all.clear();
        }
    }
    let binary = if big {
        file.seek(SeekFrom::Start(0)).map_err(read_failed)?;
        let mut sniff = Vec::new();
        std::io::Read::by_ref(&mut file)
            .take(BINARY_SNIFF_BYTES as u64)
            .read_to_end(&mut sniff)
            .map_err(read_failed)?;
        sniff.contains(&0)
    } else {
        all.iter().take(BINARY_SNIFF_BYTES).any(|&byte| byte == 0)
    };
    let limit = read.max_bytes.min(FILE_READ_MAX_BYTES as u32) as usize;
    let data = if big {
        let mut data = Vec::new();
        if read.offset < observed {
            file.seek(SeekFrom::Start(read.offset)).map_err(read_failed)?;
            std::io::Read::by_ref(&mut file)
                .take(limit as u64)
                .read_to_end(&mut data)
                .map_err(read_failed)?;
        }
        data
    } else {
        let start = (read.offset as usize).min(all.len());
        let end = (start + limit).min(all.len());
        all[start..end].to_vec()
    };
    let (revision, text, bytes) = if big {
        (String::new(), false, observed)
    } else {
        (revision(&all), std::str::from_utf8(&all).is_ok(), all.len() as u64)
    };
    Ok(pb::FileContent {
        path: read.path.clone(),
        revision,
        bytes,
        offset: read.offset,
        data,
        binary,
        mode,
        text,
        written: false,
    })
}

/// Reads the whole file, and says when the read found more than
/// `FILE_READ_MAX_BYTES` bytes even though the look said less.
fn read_bounded(file: &mut std::fs::File) -> std::io::Result<(Vec<u8>, bool)> {
    let mut all = Vec::new();
    std::io::Read::by_ref(file).take(FILE_READ_MAX_BYTES + 1).read_to_end(&mut all)?;
    let overflow = all.len() as u64 > FILE_READ_MAX_BYTES;
    Ok((all, overflow))
}

/// `write_file` (3.4): replaces the bytes of one file, or makes a new one.
/// `write.workspace_id` is not read here. No checkpoint and no note in a
/// chat: the write is a change of the owner.
///
/// 1. `write.data` has more than `FILE_WRITE_MAX_BYTES` bytes:
///    `INVALID_ARGUMENT`. `check_path(&write.path)`: its error is returned.
///    Both before anything on the disk.
/// 2. **With `create` false:**
///    - `write.base_revision` is empty: `INVALID_ARGUMENT`.
///    - `resolve(workspace, project, &write.path)` gives the target.
///      Nothing there (as in `read_file`): `NOT_FOUND`. Not a plain file: `FAILED_PRECONDITION`.
///      A file of more than `FILE_READ_MAX_BYTES`: `FAILED_PRECONDITION`
///      (it has no revision, so no write is possible).
///    - The file is opened with `open_checked` (its error is returned),
///      read, and its revision of now is computed (a read
///      that fails: `TOOL_FAILED` with `READ_FAILED`; a file that the read
///      finds bigger than `FILE_READ_MAX_BYTES`: `FAILED_PRECONDITION`).
///      When the revision is not `write.base_revision`: **nothing is
///      written**, and the answer is `Ok` with `written` false, `path` as
///      it came, `revision` the one of now, `bytes` the size of now,
///      `binary`, `text` and `mode` of the file of now, `offset` 0 and no
///      `data`.
/// 3. **With `create` true** (`base_revision` is not read):
///    - The parent: `resolve` of the path without its last part gives the
///      real folder; for a path of one part it is the resolved folder of
///      the workspace. The target is that folder joined with the last
///      part.
///    - `symlink_metadata` of the target finds anything, also a folder,
///      also a link, also a link to nothing: `ALREADY_EXISTS`. A file
///      that appears there after this look is never replaced: the rename
///      of step 5 does not replace for a new file (`create_atomic`), and
///      the answer is `ALREADY_EXISTS` too.
///    - The folders of the parent that are missing are made, each with
///      the mode `NEW_FOLDER_MODE` (set it after the folder is made: the
///      umask of the engine must not change it). A part of the parent that
///      exists and is not a folder: `FAILED_PRECONDITION`.
/// 4. **Leftovers.** In the folder of the target, each plain file whose
///    name starts with `WRITE_PREFIX` and whose modification time is more
///    than `WRITE_LEFTOVER_AGE` before now is removed. A younger one
///    stays: another write can be using it. A failure here is a line in
///    the log, not an error.
/// 5. **The write.** A new file `<folder of the target>/<WRITE_PREFIX><uuid>`
///    (the real folder, after links; `pitwall_protocol::ids::new_id`), made
///    with `create_exclusive` with the mode of the old file (its permission
///    bits, from the open file of step 2), or `NEW_FILE_MODE` for a new
///    one. It gets `write.data`, then `sync_all` (the `fsync`), then
///    `std::fs::rename` of that temporary name over the target, both in
///    that one real folder; for a new file a rename that never replaces
///    (`publish_new`). A rename never follows a link at the target:
///    a link that took its place is replaced, not written through. On any
///    failure the temporary file is removed, and the error is `TOOL_FAILED`
///    with `WRITE_FAILED`, the cause in the log. The rename replaces the
///    old file as a whole: a file that cannot be written (mode 0444) is
///    replaced too, and a hard link to the old file keeps the old bytes.
///    That is accepted.
/// 6. **The answer** of a write: `path` is `write.path` as it came,
///    `written` true, `revision` is `revision(&write.data)`, `bytes` is the
///    length of `write.data`, `offset` 0, no `data`, `binary` and `text`
///    computed from `write.data` as `read_file` computes them, `mode` the
///    mode that the file now has.
///
/// Between the check of step 2 and the rename another writer can change
/// the file. The window is a few milliseconds, and that is accepted
/// (rule 5 of 3.4): no lock.
pub async fn write_file(workspace: &Path, project: &ProjectRow, write: &pb::WriteFile) -> Result<pb::FileContent, EngineError> {
    let workspace = workspace.to_path_buf();
    let project = project.clone();
    let write = write.clone();
    tokio::task::spawn_blocking(move || write_blocking(&workspace, &project, &write))
        .await
        .map_err(|error| EngineError::internal("write_file", error))?
}

/// The disk work of `write_file`, off the runtime.
fn write_blocking(workspace: &Path, project: &ProjectRow, write: &pb::WriteFile) -> Result<pb::FileContent, EngineError> {
    if write.data.len() > FILE_WRITE_MAX_BYTES {
        return Err(EngineError::invalid("the data is over the write limit"));
    }
    check_path(&write.path)?;
    if write.create {
        let (folder, target) = create_place(workspace, project, &write.path)?;
        remove_leftovers(&folder);
        create_atomic(&folder, &target, &write.data)?;
        return Ok(write_answer(write, NEW_FILE_MODE));
    }
    if write.base_revision.is_empty() {
        return Err(EngineError::invalid("a write needs the revision that was read"));
    }
    let target = resolve(workspace, project, &write.path)?;
    let seen = match std::fs::symlink_metadata(&target) {
        Ok(metadata) => metadata,
        Err(error) if matches!(error.kind(), std::io::ErrorKind::NotFound | std::io::ErrorKind::NotADirectory) => {
            return Err(EngineError::not_found("the file is not there"));
        }
        Err(error) => return Err(read_failed(error)),
    };
    if !seen.file_type().is_file() {
        return Err(EngineError::new(ErrorCode::FailedPrecondition, "the path is not a plain file"));
    }
    if seen.len() > FILE_READ_MAX_BYTES {
        return Err(EngineError::new(
            ErrorCode::FailedPrecondition,
            "the file has no revision to write against",
        ));
    }
    let mut file = open_checked(&target, &seen)?;
    let metadata = file.metadata().map_err(read_failed)?;
    let mode = metadata.permissions().mode() & 0o7777;
    let (all, overflow) = read_bounded(&mut file).map_err(read_failed)?;
    if overflow {
        return Err(EngineError::new(
            ErrorCode::FailedPrecondition,
            "the file has no revision to write against",
        ));
    }
    let now = revision(&all);
    if now != write.base_revision {
        let binary = all.iter().take(BINARY_SNIFF_BYTES).any(|&byte| byte == 0);
        return Ok(pb::FileContent {
            path: write.path.clone(),
            revision: now,
            bytes: all.len() as u64,
            offset: 0,
            data: Vec::new(),
            binary,
            mode,
            text: std::str::from_utf8(&all).is_ok(),
            written: false,
        });
    }
    let folder = target
        .parent()
        .map(Path::to_path_buf)
        .ok_or_else(|| EngineError::internal("the folder of a file", "no parent"))?;
    remove_leftovers(&folder);
    write_atomic(&folder, &target, mode, &write.data)?;
    Ok(write_answer(write, mode))
}

/// The real folder and the target of a `create` write. `ALREADY_EXISTS`
/// when anything is at the target; `FAILED_PRECONDITION` when a part of
/// the parent that exists is not a folder.
fn create_place(workspace: &Path, project: &ProjectRow, path: &str) -> Result<(PathBuf, PathBuf), EngineError> {
    let (parent, name) = match path.rsplit_once('/') {
        Some((parent, name)) => (Some(parent), name),
        None => (None, path),
    };
    let folder = match parent {
        Some(parent) => resolve(workspace, project, parent)?,
        None => std::fs::canonicalize(workspace).map_err(|error| {
            warn!(%error, "the folder of the workspace could not be resolved");
            EngineError::not_found("the folder of the workspace is not there")
        })?,
    };
    let target = folder.join(name);
    match std::fs::symlink_metadata(&target) {
        Ok(_) => {
            return Err(EngineError::new(ErrorCode::AlreadyExists, "something is already at the path"));
        }
        Err(error) if matches!(error.kind(), std::io::ErrorKind::NotFound | std::io::ErrorKind::NotADirectory) => {}
        Err(error) => return Err(write_failed(error)),
    }
    ensure_dirs(&folder)?;
    Ok((folder, target))
}

/// Makes the folders of `folder` that are missing, each `NEW_FOLDER_MODE`.
/// A part that exists and is not a folder is `FAILED_PRECONDITION`.
fn ensure_dirs(folder: &Path) -> Result<(), EngineError> {
    let mut missing: Vec<PathBuf> = Vec::new();
    let mut current = folder.to_path_buf();
    loop {
        match std::fs::symlink_metadata(&current) {
            Ok(metadata) => {
                if !metadata.is_dir() {
                    return Err(EngineError::new(
                        ErrorCode::FailedPrecondition,
                        "a part of the path is not a folder",
                    ));
                }
                break;
            }
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
                missing.push(current.clone());
                match current.parent() {
                    Some(parent) => current = parent.to_path_buf(),
                    None => break,
                }
            }
            Err(error) if error.kind() == std::io::ErrorKind::NotADirectory => {
                return Err(EngineError::new(
                    ErrorCode::FailedPrecondition,
                    "a part of the path is not a folder",
                ));
            }
            Err(error) => return Err(write_failed(error)),
        }
    }
    for dir in missing.iter().rev() {
        match std::fs::create_dir(dir) {
            Ok(()) => {
                if let Err(error) = std::fs::set_permissions(dir, std::fs::Permissions::from_mode(NEW_FOLDER_MODE)) {
                    warn!(%error, "a new folder could not get its mode");
                }
            }
            Err(error) if error.kind() == std::io::ErrorKind::AlreadyExists => {}
            Err(error) => return Err(write_failed(error)),
        }
    }
    Ok(())
}

/// Removes the plain files of `folder` whose name starts with
/// `WRITE_PREFIX` and whose time is older than `WRITE_LEFTOVER_AGE`. A
/// failure is a line in the log.
fn remove_leftovers(folder: &Path) {
    let entries = match std::fs::read_dir(folder) {
        Ok(entries) => entries,
        Err(_) => return,
    };
    let now = std::time::SystemTime::now();
    for entry in entries.flatten() {
        if !entry.file_name().as_bytes().starts_with(WRITE_PREFIX.as_bytes()) {
            continue;
        }
        let metadata = match std::fs::symlink_metadata(entry.path()) {
            Ok(metadata) => metadata,
            Err(_) => continue,
        };
        if !metadata.file_type().is_file() {
            continue;
        }
        let modified = match metadata.modified() {
            Ok(modified) => modified,
            Err(_) => continue,
        };
        if now.duration_since(modified).is_ok_and(|age| age > WRITE_LEFTOVER_AGE)
            && let Err(error) = std::fs::remove_file(entry.path())
        {
            warn!(%error, "a leftover write file could not be removed");
        }
    }
}

/// Writes `data` to a new file beside `target` and renames it over
/// `target`, both in `folder`. On any failure the temporary file is
/// removed.
fn write_atomic(folder: &Path, target: &Path, mode: u32, data: &[u8]) -> Result<(), EngineError> {
    let temp = write_temp(folder, mode, data)?;
    if let Err(error) = std::fs::rename(&temp, target) {
        let _ = std::fs::remove_file(&temp);
        return Err(write_failed(error));
    }
    Ok(())
}

/// As `write_atomic` for a new file (3.4 rule 2): the temporary file
/// takes the name `target` only while nothing is there, in one step, so a
/// file that another writer made after the look of `create_place` is never
/// replaced: `ALREADY_EXISTS` (review finding 10).
fn create_atomic(folder: &Path, target: &Path, data: &[u8]) -> Result<(), EngineError> {
    let temp = write_temp(folder, NEW_FILE_MODE, data)?;
    if let Err(error) = publish_new(&temp, target) {
        let _ = std::fs::remove_file(&temp);
        if error.kind() == std::io::ErrorKind::AlreadyExists {
            return Err(EngineError::new(ErrorCode::AlreadyExists, "something is already at the path"));
        }
        return Err(write_failed(error));
    }
    Ok(())
}

/// Gives the file `temp` the name `target` when nothing is at `target`:
/// a rename that never replaces (`renameat2` with `RENAME_NOREPLACE`,
/// `renameatx_np` with `RENAME_EXCL` on a Mac). A disk with no such rename
/// gets a hard link, which never replaces either, and then the temporary
/// name goes. Anything at `target`, also a link: `AlreadyExists`.
fn publish_new(temp: &Path, target: &Path) -> std::io::Result<()> {
    use rustix::fs::{CWD, RenameFlags, renameat_with};
    use rustix::io::Errno;
    match renameat_with(CWD, temp, CWD, target, RenameFlags::NOREPLACE) {
        Ok(()) => Ok(()),
        Err(Errno::INVAL | Errno::NOSYS | Errno::NOTSUP) => {
            std::fs::hard_link(temp, target)?;
            // A leftover is ignored by git, and a later write removes it.
            if let Err(error) = std::fs::remove_file(temp) {
                warn!(%error, "the temporary name of a new file could not be removed");
            }
            Ok(())
        }
        Err(error) => Err(error.into()),
    }
}

/// A new temporary file in `folder` with `data`, synced to the disk. On a
/// failure it is removed.
fn write_temp(folder: &Path, mode: u32, data: &[u8]) -> Result<PathBuf, EngineError> {
    let temp = folder.join(format!("{WRITE_PREFIX}{}", new_id()));
    let mut file = create_exclusive(&temp, mode)?;
    let written = (|| -> std::io::Result<()> {
        file.write_all(data)?;
        file.sync_all()
    })();
    drop(file);
    if let Err(error) = written {
        let _ = std::fs::remove_file(&temp);
        return Err(write_failed(error));
    }
    Ok(temp)
}

/// The answer of a write that was made: the revision of `write.data`.
fn write_answer(write: &pb::WriteFile, mode: u32) -> pb::FileContent {
    let binary = write.data.iter().take(BINARY_SNIFF_BYTES).any(|&byte| byte == 0);
    pb::FileContent {
        path: write.path.clone(),
        revision: revision(&write.data),
        bytes: write.data.len() as u64,
        offset: 0,
        data: Vec::new(),
        binary,
        mode,
        text: std::str::from_utf8(&write.data).is_ok(),
        written: true,
    }
}

/// `TOOL_FAILED` with `READ_FAILED`, and the cause in the log.
fn read_failed(cause: impl std::fmt::Display) -> EngineError {
    warn!(error = %cause, "a file could not be read");
    EngineError::new(ErrorCode::ToolFailed, READ_FAILED)
}

/// `TOOL_FAILED` with `WRITE_FAILED`, and the cause in the log.
fn write_failed(cause: impl std::fmt::Display) -> EngineError {
    warn!(error = %cause, "a file could not be written");
    EngineError::new(ErrorCode::ToolFailed, WRITE_FAILED)
}

/// `TOOL_FAILED` with `LIST_FAILED`, and the cause in the log.
fn list_failed(cause: impl std::fmt::Display) -> EngineError {
    warn!(error = %cause, "git could not list the files");
    EngineError::new(ErrorCode::ToolFailed, LIST_FAILED)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn e62_a_gitlink_in_conflict_keeps_the_state_of_git_status() {
        let id = "1111111111111111111111111111111111111111";
        let first: Vec<u8> = [1, 2, 3]
            .iter()
            .flat_map(|stage| format!("160000 {id} {stage}\tsub\0").into_bytes())
            .collect();
        let head = format!("160000 commit {id}\tsub\0").into_bytes();
        let mut map = BTreeMap::new();
        map.insert(
            b"sub".to_vec(),
            Item {
                path: b"sub".to_vec(),
                kind: Some(pb::FileKind::File),
                git: pb::FileGitState::Conflict,
                bytes: None,
            },
        );
        parse_staged_gitlinks(&first, Some(&head), &mut map);
        assert_eq!(map[b"sub".as_slice()].git, pb::FileGitState::Conflict);
    }

    fn temp() -> tempfile::TempDir {
        tempfile::tempdir().expect("temp dir")
    }

    fn write(path: &Path, bytes: &[u8]) {
        if let Some(parent) = path.parent() {
            std::fs::create_dir_all(parent).expect("folders");
        }
        std::fs::write(path, bytes).expect("write");
    }

    #[test]
    fn e42_the_walk_of_the_roots_stops_at_its_limit_and_says_cut() {
        let dir = temp();
        let root = dir.path().join("context");
        write(&root.join("a"), b"a");
        write(&root.join("b"), b"b");
        write(&root.join("c"), b"c");
        let mut map = BTreeMap::new();
        let mut skipped = HashSet::new();
        let mut count = 0usize;
        let mut cut = false;
        walk_root_dir(&root, b"context/", &mut map, &mut skipped, &mut count, &mut cut, 2);
        assert!(cut, "a file was left out");
        assert_eq!(map.len(), 2, "at most the limit is walked");
        assert_eq!(count, 2);
    }

    #[test]
    fn e42_source1_tells_a_tracked_record_from_an_untracked_one() {
        let mut map = BTreeMap::new();
        let mut skipped = HashSet::new();
        parse_source1(
            b"100644 0123456789abcdef0123456789abcdef01234567 0\tsrc/a.txt",
            &mut map,
            &mut skipped,
        );
        parse_source1(b"120000 0123456789abcdef0123456789abcdef01234567 0\tln", &mut map, &mut skipped);
        parse_source1(b"160000 0123456789abcdef0123456789abcdef01234567 0\tsub", &mut map, &mut skipped);
        parse_source1(b"loose.txt", &mut map, &mut skipped);
        parse_source1(b"a\tb.txt", &mut map, &mut skipped);
        assert_eq!(
            map.get(b"src/a.txt".as_slice()).map(|item| item.kind),
            Some(Some(pb::FileKind::File))
        );
        assert_eq!(map.get(b"ln".as_slice()).map(|item| item.kind), Some(Some(pb::FileKind::Link)));
        assert_eq!(map.get(b"ln".as_slice()).and_then(|item| item.bytes), Some(0));
        assert_eq!(
            map.get(b"sub".as_slice()).map(|item| item.kind),
            Some(Some(pb::FileKind::Submodule))
        );
        assert_eq!(map.get(b"loose.txt".as_slice()).map(|item| item.kind), Some(None));
        assert_eq!(
            map.get(b"a\tb.txt".as_slice()).map(|item| item.kind),
            Some(None),
            "a tab in a name is no tracked record"
        );
        assert_eq!(
            map.get(b"a".as_slice()).map(|item| item.kind),
            None,
            "the head before the tab is not a path"
        );
    }

    #[test]
    fn e42_a_tracked_or_a_conflict_record_gives_its_path_when_the_path_holds_a_space() {
        let mut map = BTreeMap::new();
        let one = b"1 MM N... 100644 100644 100644 abcdef abcdef a b/c d.txt";
        parse_status(one, false, &mut map);
        let conflict = b"u UU N... 100644 100644 100644 100644 abcdef abcdef abcdef dir/a b.txt";
        parse_status(conflict, false, &mut map);
        assert_eq!(
            map.get(b"a b/c d.txt".as_slice()).map(|item| item.git),
            Some(pb::FileGitState::Modified)
        );
        assert_eq!(
            map.get(b"dir/a b.txt".as_slice()).map(|item| item.git),
            Some(pb::FileGitState::Conflict)
        );
    }

    #[test]
    fn e42_a_file_that_grows_over_the_read_limit_gives_no_revision() {
        let dir = temp();
        let path = dir.path().join("grow.txt");
        std::fs::write(&path, b"start\n").expect("write");
        let mut file = std::fs::File::open(&path).expect("open");
        // The file grows between the look and the read.
        let grown = vec![b'x'; FILE_READ_MAX_BYTES as usize + 1];
        let mut append = std::fs::OpenOptions::new().append(true).open(&path).expect("append");
        append.write_all(&grown).expect("grow");
        drop(append);
        let (all, overflow) = read_bounded(&mut file).expect("read");
        assert!(overflow, "the read finds more than FILE_READ_MAX_BYTES bytes");
        assert!(all.len() as u64 > FILE_READ_MAX_BYTES);
        assert!(
            revision(&all).len() == 64,
            "the bytes are there, but read_file makes no revision of them"
        );
    }

    #[test]
    fn e42_write_removes_its_temporary_file_when_the_rename_fails() {
        let dir = temp();
        let folder = dir.path().join("work");
        std::fs::create_dir_all(&folder).expect("folder");
        // The target is a folder that appeared at the place.
        let target = folder.join("target");
        std::fs::create_dir_all(&target).expect("target folder");
        let error = write_atomic(&folder, &target, 0o644, b"data").expect_err("the rename fails");
        assert_eq!(error.code, ErrorCode::ToolFailed);
        let left: Vec<String> = std::fs::read_dir(&folder)
            .expect("read")
            .map(|entry| entry.expect("entry").file_name().to_string_lossy().into_owned())
            .filter(|name| name.starts_with(WRITE_PREFIX))
            .collect();
        assert!(left.is_empty(), "a temporary file stayed: {left:?}");
    }

    // Review finding 10.
    #[test]
    fn lead_create_never_replaces_a_file_that_appeared_after_the_look() {
        let dir = temp();
        let folder = dir.path().join("work");
        std::fs::create_dir_all(&folder).expect("folder");
        // Another writer made the file after `create_place` found nothing there.
        let target = folder.join("new.txt");
        write(&target, b"theirs");
        let error = create_atomic(&folder, &target, b"mine").expect_err("the file is there");
        assert_eq!(error.code, ErrorCode::AlreadyExists);
        assert_eq!(std::fs::read(&target).expect("read"), b"theirs");
        // A link to nothing is something too, and nothing goes through it.
        let link = folder.join("link.txt");
        std::os::unix::fs::symlink(folder.join("nowhere"), &link).expect("link");
        let error = create_atomic(&folder, &link, b"mine").expect_err("a link is there");
        assert_eq!(error.code, ErrorCode::AlreadyExists);
        assert!(!folder.join("nowhere").exists());
        // With nothing there the file is made, with the mode of a new file.
        let fresh = folder.join("fresh.txt");
        create_atomic(&folder, &fresh, b"mine").expect("made");
        assert_eq!(std::fs::read(&fresh).expect("read"), b"mine");
        let mode = std::fs::metadata(&fresh).expect("meta").permissions().mode() & 0o7777;
        assert_eq!(mode, NEW_FILE_MODE);
        let left: Vec<String> = std::fs::read_dir(&folder)
            .expect("read")
            .map(|entry| entry.expect("entry").file_name().to_string_lossy().into_owned())
            .filter(|name| name.starts_with(WRITE_PREFIX))
            .collect();
        assert!(left.is_empty(), "a temporary file stayed: {left:?}");
    }
}
