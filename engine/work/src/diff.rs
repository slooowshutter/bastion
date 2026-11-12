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
//! what git printed goes to the log with `tracing::warn!`.

// The stubs do not use their arguments. Card E43 removes this line.
#![allow(unused_variables)]

use std::path::Path;

use pitwall_core::{EngineError, not_built};
use pitwall_protocol::pb;

use crate::checkpoint::WorktreeTree;
use crate::git::Env;
use crate::tools::Tools;

/// The message of `TOOL_FAILED` when a git command of a diff failed.
pub const DIFF_FAILED: &str = "git could not make the diff";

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
    /// `pitwall-diff-<new uuid>` (`pitwall_protocol::ids::new_id`) and is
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
///    hold what git printed or a path of the host. Never pass one on with
///    `?`: log it, and answer `DIFF_FAILED`.
pub async fn base_of(place: Place<'_>) -> Result<Base, EngineError> {
    not_built("E43")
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
    not_built("E43")
}

/// `diff_workspace` (4.1): the files that the workspace changes against
/// its base.
///
/// `tree` is the worktree tree of now (the caller made it).
///
/// 1. `base_of(place)`: its error is returned.
/// 2. In `place.worktree`, with `run_to_file` (the output can be long) and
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
    not_built("E43")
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
    not_built("E43")
}
