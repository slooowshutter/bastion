//! Card E43. The diff of a workspace: what its branch and its uncommitted
//! work change against the base (CONTRACTS-6.md section 4.1 and 4.2).
//!
//! **Two trees.** Every diff here is between two git objects: the merge
//! base (a commit) and the worktree tree (CONTRACTS-6.md section 1), which
//! `crate::checkpoint::worktree_tree` makes. So untracked files, renames
//! and deletions come out of one `git diff` of two trees. Nothing here
//! looks at the index or at the files of the worktree.
//!
//! **Who calls.** The engine (`review.rs`, the lead) finds the workspace,
//! checks that it is `READY` and that its project is of kind `GIT`, makes
//! the worktree tree under the line of the workspace, and calls a function
//! here. It hides the message of a `TOOL_FAILED` of `worktree_tree`.
//!
//! **Errors hold nothing that git printed** (CONTRACTS-6.md section 2): a
//! git command that fails is `TOOL_FAILED` with `DIFF_FAILED`, exactly, and
//! what git printed goes to the log with `tracing::warn!`. The engine calls
//! `workspace_diff`, which gives the error of git as it is: the engine
//! tells the app its cause (CONTRACTS-17.md 2.2 rule 3, `review.rs`).

use std::path::Path;

use bastion_core::EngineError;
use bastion_core::limits::{DIFF_FILE_MAX_BYTES, DIFF_FILES_MAX, DIFF_LIST_BYTES, TOOL_TIMEOUT};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use prost::Message;
use tokio::io::AsyncReadExt;

use crate::checkpoint::WorktreeTree;
use crate::git::Env;
use crate::tools::{ToolRun, Tools, run, run_to_file, run_via_file};

/// The message of `TOOL_FAILED` when a git command of a diff failed.
pub const DIFF_FAILED: &str = "git could not make the diff";

/// A `TOOL_FAILED` with `DIFF_FAILED`, and the cause in the log only: what a
/// tool printed (or a path of the host) never goes to the client.
fn diff_failed(cause: impl std::fmt::Display) -> EngineError {
    tracing::warn!(cause = %cause, "a git command of the diff failed");
    EngineError::new(ErrorCode::ToolFailed, DIFF_FAILED)
}

/// An error of the functions that give the error of git as it is, as the
/// public ones give it: a failure of git or of the engine is
/// `diff_failed`, a refusal stays as it is.
fn hidden(error: EngineError) -> EngineError {
    match error.code {
        ErrorCode::ToolFailed | ErrorCode::Internal => diff_failed(error),
        _ => error,
    }
}

/// A git command that ended with a status that is not 0, as `ToolRun::ok`
/// writes it, with all that git printed on stderr: the log keeps it whole.
fn git_failed(what: &str, outcome: &ToolRun) -> EngineError {
    let status = outcome.status.map_or("signal".to_string(), |status| status.to_string());
    EngineError::new(
        ErrorCode::ToolFailed,
        format!("{what} failed with status {status}: {}", outcome.stderr.trim()),
    )
}

/// The `FAILED_PRECONDITION` of 4.1 rule 2, 3 and 4.
fn no_common(name: &str) -> EngineError {
    EngineError::new(
        ErrorCode::FailedPrecondition,
        format!("the branch has no common commit with {name}"),
    )
}

/// The local base branch: its name and `refs/heads/<base>`, or the error of
/// 4.1 rule 2 when that ref is not there. The error of git as it is.
async fn local_base(place: Place<'_>) -> Result<(String, String), EngineError> {
    let name = place.base_branch.to_string();
    let full_ref = format!("refs/heads/{}", place.base_branch);
    match crate::git::commit_of(place.tools, place.worktree, &full_ref, place.env).await? {
        Some(_) => Ok((name, full_ref)),
        None => Err(no_common(&name)),
    }
}

/// What the engine knows of a workspace for a diff.
#[derive(Debug, Clone, Copy)]
pub struct Place<'a> {
    /// `tools.git` is the program.
    pub tools: &'a Tools,
    /// The worktree of the workspace: every git command runs in it.
    pub worktree: &'a Path,
    /// For every git run.
    pub env: &'a Env,
    /// `settings.base_branch` of the project, for example `main`.
    pub base_branch: &'a str,
    /// False: the project has no origin.
    pub has_origin: bool,
    /// A folder that exists, for the output of git. A file there is named
    /// `bastion-diff-<new uuid>` (`bastion_protocol::ids::new_id`) and is
    /// removed before the function returns, in every case.
    pub tmp: &'a Path,
}

/// The base of a workspace and the merge base of its branch with it
/// (CONTRACTS-6.md section 1 and 4.1 rule 1).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Base {
    /// The name of the base, as the app shows it: `origin/main` or `main`.
    pub name: String,
    /// The commit ID of `git merge-base <name> HEAD`, the full ID.
    pub merge_base: String,
}

/// The base and the merge base of the worktree (4.1 rule 1).
///
/// 1. **The base.** With `place.has_origin` true, and when
///    `git rev-parse --verify --quiet refs/remotes/origin/<base_branch>^{commit}`
///    finds a commit (`crate::git::commit_of` does this): the name is
///    `origin/<base_branch>`. Else the name is `<base_branch>`, the local
///    branch, looked for as `refs/heads/<base_branch>^{commit}`.
/// 2. That ref does not exist: `FAILED_PRECONDITION` with the message
///    `the branch has no common commit with <name>`, exactly.
/// 3. A `HEAD` with no commit (`commit_of` of `HEAD` is `None`): the same
///    `FAILED_PRECONDITION` with the same message. (Git ends with the
///    status 128 there, not 1: look before the merge base.)
/// 4. **The merge base**: `git merge-base <full ref of the base> HEAD`,
///    run in `place.worktree`. Status 0: the ID that it printed, trimmed.
///    Status 1 (no common commit, unrelated histories): the same
///    `FAILED_PRECONDITION` with the same message.
/// 5. Any other failure of git: `TOOL_FAILED` with `DIFF_FAILED`. That is
///    so for every `Err` of `commit_of`, `run` and `run_to_file` in this
///    file, and for an output file that cannot be read: their messages
///    hold what git printed or a path of the host. Never pass one on to a
///    client: log it, and answer `DIFF_FAILED` (`hidden`).
pub async fn base_of(place: Place<'_>) -> Result<Base, EngineError> {
    base(place).await.map_err(hidden)
}

/// `base_of`, with the error of git as it is.
async fn base(place: Place<'_>) -> Result<Base, EngineError> {
    let (name, full_ref) = if place.has_origin {
        let origin_ref = format!("refs/remotes/origin/{}", place.base_branch);
        match crate::git::commit_of(place.tools, place.worktree, &origin_ref, place.env).await? {
            Some(_) => (format!("origin/{}", place.base_branch), origin_ref),
            None => local_base(place).await?,
        }
    } else {
        local_base(place).await?
    };
    // Git ends with status 128 for a `HEAD` with no commit, not 1: look at
    // `HEAD` before the merge base.
    if crate::git::commit_of(place.tools, place.worktree, "HEAD", place.env)
        .await?
        .is_none()
    {
        return Err(no_common(&name));
    }
    let outcome = run(
        &place.tools.git,
        &["merge-base", &full_ref, "HEAD"],
        place.worktree,
        place.env,
        TOOL_TIMEOUT,
    )
    .await?;
    match outcome.status {
        Some(0) => Ok(Base {
            name,
            merge_base: outcome.stdout.trim().to_string(),
        }),
        Some(1) => Err(no_common(&name)),
        _ => Err(git_failed("git merge-base", &outcome)),
    }
}

/// Reads the output of `git diff --raw --numstat -z -M` of two trees
/// (4.1 rule 3). Pure, and it never fails and never panics.
///
/// The output holds every raw record first, then every numstat record. In
/// this text `\0` is one NUL byte and `\t` one tab.
///
/// - **A raw record** starts with `:` and is
///   `:<old mode> <new mode> <old id> <new id> <letter>[score]\0<path>\0`.
///   When the letter is `R` or `C` two paths follow the first NUL:
///   `…<letter><score>\0<old path>\0<new path>\0`. The IDs can be short.
///   The letter is the first character of the fifth field.
/// - **A numstat record** is `<added>\t<removed>\t<path>\0`: the path is
///   everything after the second tab, and can hold a tab itself. For a rename
///   or a copy the path is empty and two paths follow:
///   `<added>\t<removed>\t\0<old path>\0<new path>\0`. A binary file has
///   `-` for both counts.
///
/// For example a rename of `a.txt` to `b.txt` with no change gives
/// `:100644 100644 422c2b7 422c2b7 R100\0a.txt\0b.txt\0` and later
/// `0\t0\t\0a.txt\0b.txt\0`.
///
/// One entry for each raw record, in the order of the raw records:
///
/// - `path` is the path of the record, and the new path of a rename or a
///   copy. Bytes that are not UTF-8 are replaced
///   (`String::from_utf8_lossy`).
/// - `status`: `A` is `ADDED`, `M` `MODIFIED`, `D` `DELETED`, `R` `RENAMED`,
///   `T` `TYPE_CHANGED`, `C` (a copy) `ADDED`. Any other letter:
///   `DIFF_STATUS_UNSPECIFIED`.
/// - `old_path` is set only for `R`: the old path. It is empty for `C`.
/// - `added` and `removed` come from the numstat record of the same path
///   (the new path of a rename). Counts of `-`: both are `None` and
///   `binary` is true. With no numstat record for the path: both `None`
///   and `binary` false.
///
/// A record that cannot be read ends the reading: the entries read so far
/// are the answer, and the record adds none. Such a record is: a raw
/// record with fewer than five fields or with an empty fifth field; a path
/// that is missing, or that has no NUL after it, at the end of the input;
/// a count that is not only ASCII digits and not `-`, or that does not fit
/// a `u32`; a `-` for one count only. A numstat record of a path that no
/// raw record has is skipped, and the reading goes on. Empty input gives
/// no entry.
pub fn parse_raw_numstat(bytes: &[u8]) -> Vec<pb::DiffEntry> {
    let mut entries: Vec<pb::DiffEntry> = Vec::new();
    let mut pos = 0usize;
    // Every raw record first. A record that cannot be read ends the reading.
    while pos < bytes.len() && bytes.get(pos) == Some(&b':') {
        match read_raw_record(bytes, pos) {
            Some((entry, next)) => {
                entries.push(entry);
                pos = next;
            }
            None => return entries,
        }
    }
    // Then every numstat record. A record that cannot be read ends the
    // reading; a record of a path that no raw record has is skipped.
    while pos < bytes.len() {
        match read_numstat_record(bytes, pos) {
            Some((path, added, removed, binary, next)) => {
                if let Some(entry) = entries.iter_mut().find(|entry| entry.path.as_bytes() == path.as_bytes()) {
                    entry.added = added;
                    entry.removed = removed;
                    entry.binary = binary;
                }
                pos = next;
            }
            None => break,
        }
    }
    entries
}

/// The status letter of a raw record, by 4.1 rule 3.
fn diff_status(letter: u8) -> pb::DiffStatus {
    match letter {
        b'A' => pb::DiffStatus::Added,
        b'M' => pb::DiffStatus::Modified,
        b'D' => pb::DiffStatus::Deleted,
        b'R' => pb::DiffStatus::Renamed,
        b'T' => pb::DiffStatus::TypeChanged,
        b'C' => pb::DiffStatus::Added,
        _ => pb::DiffStatus::Unspecified,
    }
}

/// The place of the next NUL from `from`, or `None` at or past the end.
fn nul_after(bytes: &[u8], from: usize) -> Option<usize> {
    if from > bytes.len() {
        return None;
    }
    bytes[from..].iter().position(|byte| *byte == 0).map(|at| at + from)
}

/// One raw record at `pos`: the entry and the place after it, or `None` when
/// the record cannot be read.
fn read_raw_record(bytes: &[u8], pos: usize) -> Option<(pb::DiffEntry, usize)> {
    let header_end = nul_after(bytes, pos)?;
    let header = bytes.get(pos + 1..header_end)?;
    let mut fields = header.split(|byte| *byte == b' ');
    let _old_mode = fields.next()?;
    let _new_mode = fields.next()?;
    let _old_id = fields.next()?;
    let _new_id = fields.next()?;
    let status_field = fields.next()?;
    let letter = *status_field.first()?;
    let status = diff_status(letter);
    let after_header = header_end + 1;
    let (old_path, path, next) = if letter == b'R' || letter == b'C' {
        let old_nul = nul_after(bytes, after_header)?;
        let new_nul = nul_after(bytes, old_nul + 1)?;
        let old = &bytes[after_header..old_nul];
        let new = &bytes[old_nul + 1..new_nul];
        let old_path = if letter == b'R' {
            String::from_utf8_lossy(old).into_owned()
        } else {
            String::new()
        };
        (old_path, String::from_utf8_lossy(new).into_owned(), new_nul + 1)
    } else {
        let path_nul = nul_after(bytes, after_header)?;
        (
            String::new(),
            String::from_utf8_lossy(&bytes[after_header..path_nul]).into_owned(),
            path_nul + 1,
        )
    };
    Some((
        pb::DiffEntry {
            path,
            old_path,
            status: status as i32,
            added: None,
            removed: None,
            binary: false,
        },
        next,
    ))
}

/// One numstat record: `(path, added, removed, binary, next)`.
type NumstatRecord = (String, Option<u32>, Option<u32>, bool, usize);

/// One numstat record at `pos`, or `None` when the record cannot be read.
fn read_numstat_record(bytes: &[u8], pos: usize) -> Option<NumstatRecord> {
    let tab = bytes.get(pos..)?.iter().position(|byte| *byte == b'\t')? + pos;
    let added_text = bytes.get(pos..tab)?;
    let second = bytes.get(tab + 1..)?.iter().position(|byte| *byte == b'\t')? + tab + 1;
    let removed_text = bytes.get(tab + 1..second)?;
    let start = second + 1;
    // A rename or a copy has an empty path here and two paths after it. The
    // counts are of its new path.
    let (path_bytes, next) = if bytes.get(start) == Some(&0) {
        let old_nul = nul_after(bytes, start + 1)?;
        let new_nul = nul_after(bytes, old_nul + 1)?;
        (bytes.get(old_nul + 1..new_nul)?, new_nul + 1)
    } else {
        let path_nul = nul_after(bytes, start)?;
        (bytes.get(start..path_nul)?, path_nul + 1)
    };
    let (added, removed, binary) = match (added_text, removed_text) {
        (b"-", b"-") => (None, None, true),
        (b"-", _) | (_, b"-") => return None,
        (added_text, removed_text) => (Some(digits_u32(added_text)?), Some(digits_u32(removed_text)?), false),
    };
    Some((String::from_utf8_lossy(path_bytes).into_owned(), added, removed, binary, next))
}

/// A count of a numstat record: only ASCII digits, and it fits a `u32`.
fn digits_u32(text: &[u8]) -> Option<u32> {
    if text.is_empty() || !text.iter().all(u8::is_ascii_digit) {
        return None;
    }
    let mut value: u32 = 0;
    for byte in text {
        value = value.checked_mul(10)?.checked_add(u32::from(byte - b'0'))?;
    }
    Some(value)
}

/// `diff_workspace` (4.1): the files that the workspace changes against
/// its base.
///
/// `tree` is the worktree tree of now (the caller made it).
///
/// 1. `base_of(place)`: its error is returned.
/// 2. In `place.worktree`, with `run_via_file` (the output can be long, with
///    no limit) and
///    `TOOL_TIMEOUT`:
///    `git -c core.quotePath=false diff --raw --numstat -z -M --no-ext-diff --no-textconv --src-prefix=a/ --dst-prefix=b/ <merge base> <tree.tree_id>`.
/// 3. `parse_raw_numstat` of the output gives the files. They are sorted by
///    the bytes of `path`.
/// 4. `added` and `removed` of the answer are the sums of the counts of
///    **all** files (a file with no count adds 0), also of those that the
///    cut of rule 5 leaves out.
/// 5. `files` holds the first files of that order: at most
///    `DIFF_FILES_MAX`, and as long as the sum of
///    `prost::Message::encoded_len` of the entries stays at or below
///    `DIFF_LIST_BYTES`. The first file is always taken. `cut` is true when
///    a file was left out.
/// 6. `base` is `Base.name`, `merge_base` is `Base.merge_base`, and
///    `skipped` is `tree.skipped` as it is (the files above
///    `CHECKPOINT_FILE_MAX_BYTES` that are not in the tree: they are not
///    changes).
///
/// A workspace with no change gives no file, 0 and 0, and `cut` false.
pub async fn diff_workspace(place: Place<'_>, tree: &WorktreeTree) -> Result<pb::WorkspaceDiff, EngineError> {
    workspace_diff(place, tree).await.map_err(hidden)
}

/// `diff_workspace`, with the error of git as it is: a git command that
/// ended with a status that is not 0 is `TOOL_FAILED` with
/// "<what> failed with status <n>: <all of its stderr>", as `ToolRun::ok`
/// writes it. For the engine, which tells the app the cause.
pub(crate) async fn workspace_diff(place: Place<'_>, tree: &WorktreeTree) -> Result<pb::WorkspaceDiff, EngineError> {
    let base = base(place).await?;
    let args = [
        "-c",
        "core.quotePath=false",
        "diff",
        "--raw",
        "--numstat",
        "-z",
        "-M",
        "--no-ext-diff",
        "--no-textconv",
        "--src-prefix=a/",
        "--dst-prefix=b/",
        &base.merge_base,
        &tree.tree_id,
    ];
    let out = place.tmp.join(format!("bastion-diff-{}", new_id()));
    let (outcome, bytes) = run_via_file(&place.tools.git, &args, place.worktree, place.env, TOOL_TIMEOUT, &out).await?;
    if !outcome.success() {
        return Err(git_failed("git diff", &outcome));
    }

    let mut entries = parse_raw_numstat(&bytes);
    entries.sort_by(|left, right| left.path.as_bytes().cmp(right.path.as_bytes()));
    let added: u64 = entries.iter().map(|entry| u64::from(entry.added.unwrap_or(0))).sum();
    let removed: u64 = entries.iter().map(|entry| u64::from(entry.removed.unwrap_or(0))).sum();

    let mut files: Vec<pb::DiffEntry> = Vec::new();
    let mut used = 0usize;
    let mut cut = false;
    for entry in entries {
        if files.len() >= DIFF_FILES_MAX {
            cut = true;
            break;
        }
        let size = entry.encoded_len();
        if !files.is_empty() && used + size > DIFF_LIST_BYTES {
            cut = true;
            break;
        }
        used += size;
        files.push(entry);
    }

    Ok(pb::WorkspaceDiff {
        base: base.name,
        merge_base: base.merge_base,
        files,
        added,
        removed,
        skipped: tree.skipped.clone(),
        cut,
    })
}

/// `diff_file` (4.2): the unified diff of one file of `diff_workspace`.
///
/// `tree_id` is the worktree tree of now (the caller made it).
///
/// 1. `crate::files::check_path(path)`, and `check_path(old_path)` when
///    `old_path` is not empty: an error is returned (`INVALID_ARGUMENT`).
///    Only the text rule: the file can be deleted in the worktree, so
///    nothing is looked up on the disk.
/// 2. `base_of(place)`: its error is returned.
/// 3. In `place.worktree`, with `run_to_file` and `TOOL_TIMEOUT`:
///    `git -c core.quotePath=false --literal-pathspecs diff --no-color --no-ext-diff --no-textconv --src-prefix=a/ --dst-prefix=b/ -U3 -M <merge base> <tree_id> -- [<old_path>] <path>`.
///    `old_path` is an argument of its own before `path`, and is left out
///    when it is empty. Without it git prints a renamed file as a new one.
/// 4. **A binary file**: when the bytes that rule 6 reads have a line that
///    starts with `Binary files ` and no line that starts with `@@`, the
///    text is empty and `cut` is false.
/// 5. **The text**: the output with every byte sequence that is not UTF-8
///    replaced (`String::from_utf8_lossy`). When it has more than
///    `DIFF_FILE_MAX_BYTES` bytes it is cut after the last line end (`\n`)
///    among its first `DIFF_FILE_MAX_BYTES` bytes (the text keeps that
///    line end), and `cut` is true. With no
///    line end there, it is cut at the last character boundary at or below
///    the limit. The cut comes after the replacement, so `text` never has
///    more than `DIFF_FILE_MAX_BYTES` bytes.
/// 6. The output is never read whole into memory when it is long: of the
///    file, read at most `DIFF_FILE_MAX_BYTES` plus 4 bytes. That is enough
///    to know the text and `cut`.
/// 7. A path that the diff does not hold gives an empty text, `cut` false,
///    and no error. `path` of the answer is `path` as it came. A `path`
///    that names a folder gives the diffs of the files below it, one after
///    the other: the app sends paths of `diff_workspace` only.
pub async fn diff_file(place: Place<'_>, tree_id: &str, path: &str, old_path: &str) -> Result<pb::FileDiff, EngineError> {
    crate::files::check_path(path)?;
    if !old_path.is_empty() {
        crate::files::check_path(old_path)?;
    }
    let base = base_of(place).await?;
    let out = place.tmp.join(format!("bastion-diff-{}", new_id()));
    let mut args: Vec<&str> = vec![
        "-c",
        "core.quotePath=false",
        "--literal-pathspecs",
        "diff",
        "--no-color",
        "--no-ext-diff",
        "--no-textconv",
        "--src-prefix=a/",
        "--dst-prefix=b/",
        "-U3",
        "-M",
        &base.merge_base,
        tree_id,
        "--",
    ];
    if !old_path.is_empty() {
        args.push(old_path);
    }
    args.push(path);
    // To a file, of which only the head is read: the diff of one file can
    // be far longer than anything kept in memory.
    let result = run_to_file(&place.tools.git, &args, place.worktree, place.env, TOOL_TIMEOUT, &out).await;
    let read = read_head(&out).await;
    if let Err(error) = tokio::fs::remove_file(&out).await
        && error.kind() != std::io::ErrorKind::NotFound
    {
        tracing::warn!(%error, "the output file of a diff could not be removed");
    }

    let outcome = match result {
        Ok(outcome) => outcome,
        Err(error) => return Err(diff_failed(error)),
    };
    if !outcome.success() {
        return Err(diff_failed(format!(
            "git diff ended with status {:?}: {}",
            outcome.status, outcome.stderr
        )));
    }
    let bytes = match read {
        Ok(bytes) => bytes,
        Err(error) => return Err(diff_failed(error)),
    };

    if is_binary(&bytes) {
        return Ok(pb::FileDiff {
            path: path.to_string(),
            text: String::new(),
            cut: false,
        });
    }
    let (text, cut) = cut_text(String::from_utf8_lossy(&bytes).into_owned());
    Ok(pb::FileDiff {
        path: path.to_string(),
        text,
        cut,
    })
}

/// The first `DIFF_FILE_MAX_BYTES` plus 4 bytes of a file. That is enough to
/// know the text and `cut` of 4.2 rule 5 and 6.
async fn read_head(path: &Path) -> Result<Vec<u8>, EngineError> {
    let file = tokio::fs::File::open(path).await.map_err(diff_failed)?;
    let mut bytes = Vec::new();
    file.take(DIFF_FILE_MAX_BYTES as u64 + 4)
        .read_to_end(&mut bytes)
        .await
        .map_err(diff_failed)?;
    Ok(bytes)
}

/// 4.2 rule 4: a line that starts with `Binary files ` and no line that
/// starts with `@@`.
fn is_binary(bytes: &[u8]) -> bool {
    let mut binary = false;
    for line in bytes.split(|byte| *byte == b'\n') {
        if line.starts_with(b"@@") {
            return false;
        }
        if line.starts_with(b"Binary files ") {
            binary = true;
        }
    }
    binary
}

/// 4.2 rule 5: the cut of the text, after the replacement of the bytes that
/// are not UTF-8. The second item is `cut`.
fn cut_text(mut text: String) -> (String, bool) {
    if text.len() <= DIFF_FILE_MAX_BYTES {
        return (text, false);
    }
    let head = &text.as_bytes()[..DIFF_FILE_MAX_BYTES];
    match head.iter().rposition(|byte| *byte == b'\n') {
        Some(at) => text.truncate(at + 1),
        None => {
            bastion_core::text::shorten(&mut text, DIFF_FILE_MAX_BYTES);
        }
    }
    (text, true)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn e43_a_text_at_the_limit_is_not_cut() {
        let text = "a".repeat(DIFF_FILE_MAX_BYTES);
        assert_eq!(text.len(), DIFF_FILE_MAX_BYTES);
        let (cut, was_cut) = cut_text(text.clone());
        assert_eq!(cut, text);
        assert!(!was_cut);
    }

    #[test]
    fn e43_one_byte_more_is_cut_after_the_last_line_end() {
        let mut text = "a".repeat(DIFF_FILE_MAX_BYTES - 1);
        text.push('\n');
        text.push('b');
        assert!(text.len() > DIFF_FILE_MAX_BYTES);
        let (cut, was_cut) = cut_text(text);
        assert!(was_cut);
        assert_eq!(cut.len(), DIFF_FILE_MAX_BYTES);
        assert!(cut.ends_with('\n'), "the cut keeps the line end");
    }

    #[test]
    fn e43_with_no_line_end_the_cut_is_at_a_character_boundary() {
        // A character of 3 bytes sits across the limit.
        let mut text = "a".repeat(DIFF_FILE_MAX_BYTES - 1);
        text.push('\u{20ac}');
        text.push_str("tail");
        let (cut, was_cut) = cut_text(text);
        assert!(was_cut);
        assert_eq!(cut.len(), DIFF_FILE_MAX_BYTES - 1, "the character is left out whole");
        assert!(cut.chars().all(|character| character == 'a'));
    }

    #[test]
    fn e43_a_rename_with_a_one_digit_score_is_read() {
        let output = b":100644 100644 1111111 2222222 R5\0old.txt\0new.txt\0";
        assert_eq!(
            parse_raw_numstat(output),
            [pb::DiffEntry {
                path: "new.txt".into(),
                old_path: "old.txt".into(),
                status: pb::DiffStatus::Renamed as i32,
                added: None,
                removed: None,
                binary: false,
            }]
        );
    }

    #[test]
    fn e43_counts_bigger_than_u32_end_the_reading() {
        let output = b":100644 100644 1111111 2222222 M\0a.txt\x0099999999999999999999\t1\ta.txt\0";
        let read = parse_raw_numstat(output);
        assert_eq!(read.len(), 1);
        assert_eq!(read[0].added, None);
        assert_eq!(read[0].removed, None);
        assert!(!read[0].binary);
    }

    #[test]
    fn e43_a_binary_line_with_a_hunk_is_not_binary() {
        let with_hunk = b"diff --git a/x b/x\nBinary files a/x and b/x differ\n@@ -1 +1 @@\n-a\n+b\n";
        assert!(!is_binary(with_hunk));
        let binary_only = b"diff --git a/x b/x\nBinary files a/x and b/x differ\n";
        assert!(is_binary(binary_only));
    }
}
