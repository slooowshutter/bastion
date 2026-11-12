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

// The stubs do not use their arguments. Card E42 removes this line, and the
// `dead_code` line of each constant below.
#![allow(unused_variables)]

use std::path::{Path, PathBuf};

use pitwall_core::{EngineError, not_built};
use pitwall_protocol::pb;
use pitwall_store::ProjectRow;

use crate::git::Env;
use crate::tools::Tools;

/// The start of the name of the temporary file of a write (3.4 rule 3).
/// The whole name is this plus a new UUID (`pitwall_protocol::ids::new_id`).
#[allow(dead_code)]
const WRITE_PREFIX: &str = ".pitwall-write-";

/// The line of the exclude file of a project that makes git ignore those
/// temporary files. The engine adds it before it calls `write_file`.
pub const WRITE_EXCLUDE: &str = ".pitwall-write-*";

/// The mode of a file that `write_file` makes with `create`.
#[allow(dead_code)]
const NEW_FILE_MODE: u32 = 0o644;

/// The mode of each folder that `write_file` makes with `create`.
#[allow(dead_code)]
const NEW_FOLDER_MODE: u32 = 0o755;

/// The message of `TOOL_FAILED` when a file or a folder cannot be read.
#[allow(dead_code)]
const READ_FAILED: &str = "the file could not be read on the host";

/// The message of `TOOL_FAILED` when a write failed.
#[allow(dead_code)]
const WRITE_FAILED: &str = "the file could not be written on the host";

/// The message of `TOOL_FAILED` when a git command of `list_files` failed.
#[allow(dead_code)]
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
    not_built("E42")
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
    not_built("E42")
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
    not_built("E42")
}

/// The revision of the bytes of a file (CONTRACTS-6.md section 1): their
/// SHA-256 (`sha2::Sha256`), as 64 hex characters in lower case. The bytes
/// are those of the disk: no git filter, no change of line ends.
///
/// The revision of no bytes is
/// `e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855`.
pub fn revision(bytes: &[u8]) -> String {
    not_built("E42")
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
    not_built("E42")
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
    not_built("E42")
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
    not_built("E42")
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
///      that appears there after this look is replaced by the rename of
///      step 5: that is the window of rule 5 of 3.4.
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
///    that one real folder. A rename never follows a link at the target:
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
    not_built("E42")
}
