//! Card E23. What the engine asks of `git` (CONTRACTS-2.md sections 3.2,
//! 6.1 to 6.5 and 9). Every function runs `tools.git` through
//! `crate::tools::run` with `TOOL_TIMEOUT` and the given environment, and
//! turns a status that is not 0 into `TOOL_FAILED`, unless its comment
//! says what else the status means.

// The stubs do not use their arguments. Card E23 removes this line.
#![allow(unused_variables)]
use std::collections::BTreeSet;
use std::path::{Path, PathBuf};

use pitwall_core::{EngineError, not_built};
use pitwall_protocol::pb;

use crate::tools::Tools;

/// The environment of a tool run: pairs of a name and a value.
pub type Env = [(String, String)];

/// `Git` when `folder` holds an entry `.git` (a folder or a file), else
/// `Folder`. Looks at the disk only.
pub fn kind_of(folder: &Path) -> pb::ProjectKind {
    not_built("E23")
}

/// `git remote get-url origin`. An empty text when there is no origin. The
/// user and the password of an address are taken out: for
/// `https://user:token@github.com/a/b` the answer is `https://github.com/a/b`.
/// The engine never keeps them.
pub async fn origin_url(tools: &Tools, main: &Path, env: &Env) -> Result<String, EngineError> {
    not_built("E23")
}

/// The branch that `HEAD` names (`git symbolic-ref --short HEAD`), or
/// "main" when it names none.
pub async fn head_branch(tools: &Tools, main: &Path, env: &Env) -> Result<String, EngineError> {
    not_built("E23")
}

/// The common git folder as an absolute path:
/// `git rev-parse --path-format=absolute --git-common-dir`.
pub async fn common_dir(tools: &Tools, folder: &Path, env: &Env) -> Result<PathBuf, EngineError> {
    not_built("E23")
}

/// Every path that git tracks in this worktree (`git ls-files -z`).
pub async fn tracked(tools: &Tools, worktree: &Path, env: &Env) -> Result<BTreeSet<String>, EngineError> {
    not_built("E23")
}

/// True when `refs/heads/<branch>` or `refs/remotes/origin/<branch>`
/// exists in the clone.
pub async fn branch_taken(tools: &Tools, main: &Path, branch: &str, env: &Env) -> Result<bool, EngineError> {
    not_built("E23")
}

/// The commit ID of a revision, or `None` when git does not know it
/// (`git rev-parse --verify --quiet <rev>^{commit}`).
pub async fn commit_of(tools: &Tools, folder: &Path, rev: &str, env: &Env) -> Result<Option<String>, EngineError> {
    not_built("E23")
}

/// `git fetch origin -- <what>`. The `--` matters: without it a `what` that
/// starts with `-` would be an option of git, and `--upload-pack=<command>`
/// runs a command.
pub async fn fetch(tools: &Tools, main: &Path, what: &str, env: &Env) -> Result<(), EngineError> {
    not_built("E23")
}

/// `git worktree add -b <branch> <folder> <start_ref>` in the main folder.
///
/// With `again` (a retry of a step that failed): look at
/// `git worktree list --porcelain`. Only when git has a worktree at `folder`
/// whose line `branch` is `refs/heads/<branch>`, the failed try made both:
/// then `worktree_remove` it and add with `-B`. In every other case: remove a
/// folder that is on the disk at `folder` (`worktree_remove`), and add with
/// `-b` as the first time. So a branch of that name that holds work of the
/// owner is never moved: git refuses, and the answer is `TOOL_FAILED`.
pub async fn worktree_add(
    tools: &Tools,
    main: &Path,
    folder: &Path,
    branch: &str,
    start_ref: &str,
    again: bool,
    env: &Env,
) -> Result<(), EngineError> {
    not_built("E23")
}

/// `git worktree remove --force <folder>` when git knows the folder, then
/// `git worktree prune`. A folder that git does not know and that exists
/// on disk is removed from the disk. No error when nothing is there.
pub async fn worktree_remove(tools: &Tools, main: &Path, folder: &Path, env: &Env) -> Result<(), EngineError> {
    not_built("E23")
}

/// `(behind, ahead)` of `HEAD` of the worktree against `origin/<base>`:
/// `git rev-list --left-right --count origin/<base>...HEAD`. `(0, 0)`
/// when `origin/<base>` does not exist.
pub async fn behind_ahead(tools: &Tools, worktree: &Path, base: &str, env: &Env) -> Result<(u32, u32), EngineError> {
    not_built("E23")
}

/// True when `git status --porcelain --ignored -- <path>` prints a line:
/// the file has a change that is not committed, git does not track it, or
/// git ignores it.
pub async fn is_changed(tools: &Tools, main: &Path, path: &str, env: &Env) -> Result<bool, EngineError> {
    not_built("E23")
}
