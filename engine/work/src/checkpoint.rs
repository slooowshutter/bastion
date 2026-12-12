//! Card E38 (lead). Checkpoints of a workspace: a commit that no branch
//! points at, under `refs/bastion/cp/<workspace_id>/<n>` (ARCHITECTURE.md
//! section 22.4, CONTRACTS-3.md section 10). This file is the git part. The
//! caller keeps the rows of the store, and lets one checkpoint or restore
//! of a workspace run at a time.

use std::collections::HashSet;
use std::ffi::OsStr;
use std::os::unix::ffi::OsStrExt;
use std::path::{Path, PathBuf};
use std::process::Stdio;

use bastion_core::EngineError;
use bastion_core::limits::{CHECKPOINT_FILE_MAX_BYTES, CHECKPOINT_SKIPPED_MAX, TOOL_TIMEOUT};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;

use tracing::Instrument;

use crate::git::Env;
use crate::helpers::{Group, blocking, remove_any};
use crate::tools::{ToolRun, Tools, run, run_to_file, run_to_vec};

/// What `take` made or found.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Taken {
    pub n: u32,
    pub commit_id: String,
    /// `HEAD` of the worktree at that moment.
    pub head_id: String,
    /// Empty: `HEAD` named no branch.
    pub branch: String,
    /// Untracked files that are too big to be inside: path and size.
    pub skipped: Vec<pb::SkippedFile>,
    /// False: nothing changed since checkpoint `n`, and no new one was made.
    pub made: bool,
}

fn failed(code: ErrorCode, message: impl Into<String>) -> EngineError {
    EngineError::new(code, message)
}

fn ref_of(workspace_id: &str, n: u32) -> String {
    format!("refs/bastion/cp/{workspace_id}/{n}")
}

fn index_ref_of(workspace_id: &str, n: u32) -> String {
    format!("refs/bastion/cp/{workspace_id}/index-{n}")
}

/// One git command in the worktree. Status not 0 is `TOOL_FAILED`.
async fn git(tools: &Tools, worktree: &Path, env: &Env, args: &[&str]) -> Result<String, EngineError> {
    let what = format!("git {}", args.first().copied().unwrap_or(""));
    // A span for each git command: timed in the step `checkpoint` of a
    // start (CONTRACTS-12.md section 5).
    Ok(run(&tools.git, args, worktree, env, TOOL_TIMEOUT)
        .instrument(tracing::info_span!("git", command = %what))
        .await?
        .ok(&what)?
        .stdout
        .trim()
        .to_string())
}

/// One git command in the worktree that reads `input` on its standard
/// input, and the bytes that it printed on stdout. For a list of paths: a
/// name that is not UTF-8 cannot be an argument of `run`, and on a pipe its
/// bytes stay as they are. The environment, the time limit and the errors
/// are those of `run`; the command starts no other program.
pub(crate) async fn git_fed(tools: &Tools, worktree: &Path, env: &Env, args: &[&str], input: &[u8]) -> Result<Vec<u8>, EngineError> {
    let what = format!("git {}", args.first().copied().unwrap_or(""));
    let span = tracing::info_span!("git", command = %what);
    fed(tools, worktree, env, args, input, what).instrument(span).await
}

/// `git_fed` in its span.
async fn fed(tools: &Tools, worktree: &Path, env: &Env, args: &[&str], input: &[u8], what: String) -> Result<Vec<u8>, EngineError> {
    use tokio::io::AsyncWriteExt;
    // The one builder of the engine: its environment and argument rules.
    let mut child = crate::tools::command(&tools.git, args, worktree, env)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .kill_on_drop(true)
        .spawn()
        .map_err(|error| failed(ErrorCode::ToolFailed, format!("{what} did not start: {error}")))?;
    let mut stdin = child
        .stdin
        .take()
        .ok_or_else(|| EngineError::internal(&what, "no pipe for the input"))?;
    // Written while the output is read: a full pipe would stop git.
    let feed = async move {
        let written = stdin.write_all(input).await;
        drop(stdin);
        written
    };
    // At the time limit the future goes, and with it the process.
    let (written, output) = tokio::time::timeout(TOOL_TIMEOUT, async { tokio::join!(feed, child.wait_with_output()) })
        .await
        .map_err(|_| {
            failed(
                ErrorCode::ToolFailed,
                format!("{what} did not end in {} seconds", TOOL_TIMEOUT.as_secs()),
            )
        })?;
    let output = output.map_err(|error| failed(ErrorCode::ToolFailed, format!("{what}: {error}")))?;
    ToolRun {
        status: output.status.code(),
        stdout: String::new(),
        stderr: String::from_utf8_lossy(&output.stderr).into_owned(),
    }
    .ok(&what)?;
    // Git reads its input to the end: one that it did not get whole was
    // not done whole.
    written.map_err(|error| failed(ErrorCode::ToolFailed, format!("{what}: the input: {error}")))?;
    Ok(output.stdout)
}

/// The commit of a revision, or `None`.
async fn commit_of(tools: &Tools, worktree: &Path, env: &Env, rev: &str) -> Result<Option<String>, EngineError> {
    crate::git::commit_of(tools, worktree, rev, env).await
}

/// The tree of `commit`, or `None` when the commit or its tree is gone: the
/// agent can delete objects (5.7), and one checkpoint that lost its objects
/// must not stop the next ones.
async fn tree_of(tools: &Tools, worktree: &Path, env: &Env, commit: &str) -> Result<Option<String>, EngineError> {
    let target = format!("{commit}^{{tree}}");
    let outcome = run(
        &tools.git,
        &["rev-parse", "--verify", "--quiet", &target],
        worktree,
        env,
        TOOL_TIMEOUT,
    )
    .await?;
    if outcome.success() {
        return Ok(Some(outcome.stdout.trim().to_string()));
    }
    tracing::warn!(%commit, status = ?outcome.status, "the tree of a checkpoint commit cannot be read");
    Ok(None)
}

/// `git update-ref <name> <rest>`, and once more after the refs that stop
/// it are deleted: a ref at a folder of `name` or below it (`…/2/x` stops
/// `…/2`). The agent can write such a ref into `packed-refs` (5.7), so it is
/// never the engine's, and it must not stop every later checkpoint or an
/// archive (section 16 rule 5).
async fn update_ref(tools: &Tools, worktree: &Path, env: &Env, name: &str, rest: &[&str]) -> Result<(), EngineError> {
    let args: Vec<&str> = ["update-ref", "--no-deref", name].into_iter().chain(rest.iter().copied()).collect();
    let Err(first) = git(tools, worktree, env, &args).await else {
        return Ok(());
    };
    tracing::warn!(error = %first, %name, "a checkpoint ref could not be written: the refs in its way are deleted");
    let below = list_refs(tools, worktree, env, &format!("{name}/")).await?;
    let mut planted: Vec<String> = String::from_utf8_lossy(&below).lines().map(str::to_string).collect();
    let mut folder = name;
    while let Some((parent, _)) = folder.rsplit_once('/') {
        if parent == "refs" {
            break;
        }
        let there = run(
            &tools.git,
            &["show-ref", "--verify", "--quiet", parent],
            worktree,
            env,
            TOOL_TIMEOUT,
        )
        .await?;
        if there.success() {
            planted.push(parent.to_string());
        }
        folder = parent;
    }
    for planted in &planted {
        tracing::warn!(%planted, "a ref in the way of a checkpoint ref: deleted");
        git(tools, worktree, env, &["update-ref", "--no-deref", "-d", planted]).await?;
    }
    // A loose file with bad content is a broken ref: git lists it nowhere
    // and cannot delete it by name, so it is removed from the disk. Below
    // the name only a folder is in the way, above it only a file or a link.
    // The parents come first: a link at a parent is removed before any path
    // below it is looked at, so nothing outside the repository is followed.
    let root = worktree.join(git(tools, worktree, env, &["rev-parse", "--git-common-dir"]).await?);
    let name = name.to_string();
    blocking(move || {
        let parts: Vec<&Path> = Path::new(&name).ancestors().take_while(|part| *part != Path::new("refs")).collect();
        for part in parts.into_iter().rev() {
            let path = root.join(part);
            if std::fs::symlink_metadata(&path).is_ok_and(|meta| meta.is_dir() == (part == Path::new(&name))) {
                remove_any(&path).map_err(|error| EngineError::internal("a broken ref in the way of a checkpoint ref", error))?;
            }
        }
        Ok(())
    })
    .await?;
    git(tools, worktree, env, &args).await.map(|_| ())
}

/// The highest checkpoint number that has a ref. 0: none. For `take` and
/// `restore`, the functions of the old tests only: the engine never reads
/// a number from a ref name (CONTRACTS-5.md section 16 rule 5).
async fn highest_ref(tools: &Tools, worktree: &Path, env: &Env, workspace_id: &str) -> Result<u32, EngineError> {
    let prefix = format!("refs/bastion/cp/{workspace_id}/");
    let refs = list_refs(tools, worktree, env, &prefix).await?;
    Ok(String::from_utf8_lossy(&refs)
        .lines()
        .filter_map(|name| name.strip_prefix(&prefix)?.parse::<u32>().ok())
        .max()
        .unwrap_or(0))
}

/// The files of the temp folder of one checkpoint. Removed at the drop, in
/// every case. They are in `<gitdir>/info`, which the sandbox of Codex
/// keeps read-only (5.7 rule 1): git reads each one after the engine wrote
/// it, and in `<gitdir>` itself a process of the agent could swap it in
/// between (review of 14 Nov: a swapped list of pathspecs made `add -u`
/// walk into a gitlink and run its program).
struct Scratch {
    index: PathBuf,
    list: PathBuf,
    keep: PathBuf,
}

/// The name starts of the files of a `Scratch`.
const SCRATCH: [&str; 3] = ["bastion-index-", "bastion-list-", "bastion-keep-"];

/// Removes the scratch files that an engine left in the git folder when it
/// was killed in a checkpoint: in `<gitdir>/info`, and in `<gitdir>` where
/// an older engine put them. The caller holds the line of the workspace, so
/// none of them is in use.
fn sweep(git_dir: &Path) {
    let entries = [git_dir.to_path_buf(), scratch_folder(git_dir)]
        .into_iter()
        .filter_map(|folder| std::fs::read_dir(folder).ok())
        .flatten();
    for entry in entries.flatten() {
        let name = entry.file_name();
        let name = name.to_string_lossy();
        if SCRATCH.iter().any(|start| name.starts_with(start))
            && let Err(error) = std::fs::remove_file(entry.path())
        {
            tracing::warn!(%error, %name, "a file that an old checkpoint left could not be removed");
        }
    }
}

fn scratch_folder(git_dir: &Path) -> PathBuf {
    git_dir.join("info")
}

impl Scratch {
    async fn new(git_dir: &Path) -> Result<Scratch, EngineError> {
        let folder = scratch_folder(git_dir);
        tokio::fs::create_dir_all(&folder)
            .await
            .map_err(|error| EngineError::internal("the folder of the scratch files of a checkpoint", error))?;
        let id = new_id();
        Ok(Scratch {
            index: folder.join(format!("bastion-index-{id}")),
            list: folder.join(format!("bastion-list-{id}")),
            keep: folder.join(format!("bastion-keep-{id}")),
        })
    }
}

impl Drop for Scratch {
    fn drop(&mut self) {
        for path in [&self.index, &self.index.with_extension("lock"), &self.list, &self.keep] {
            let _ = std::fs::remove_file(path);
        }
    }
}

/// Makes checkpoint `n` of the worktree: `n` is one more than the highest
/// of the refs and `known_n` (the highest number of the store). The index,
/// the branch and `git status` of the owner do not change.
///
/// Inside: every change of a tracked file, and every file that git does not
/// track and does not ignore, of `CHECKPOINT_FILE_MAX_BYTES` or less. A
/// bigger one is in `skipped`. `.context/` and the shared folders are
/// ignored by the exclude file of the project (CONTRACTS-2.md 6.3), so they
/// are never inside.
///
/// When the tree and `HEAD` equal those of the highest checkpoint, none is
/// made, and the answer is that one with `made` false. For `BEFORE_ARCHIVE`
/// (and the two kinds of a move, CONTRACTS-8.md 7.3 step 3) also the
/// owner's index must equal the one kept beside it, if one is
/// (`keep_index`).
///
/// A folder that is a git repository of its own with no commit yet cannot
/// be a link entry: it is in `skipped`, with the size 0.
///
/// For the old tests only (E38, test 17), which have no store: the number
/// and the checkpoint before come from the refs. The engine never calls it:
/// it calls `take_after`, which takes both from the rows (CONTRACTS-5.md
/// section 16 rule 5). `FAILED_PRECONDITION`: a ref has the highest number.
#[doc(hidden)]
pub async fn take(
    tools: &Tools,
    worktree: &Path,
    env: &Env,
    workspace_id: &str,
    kind: pb::CheckpointKind,
    turn_id: &str,
    known_n: u32,
) -> Result<Taken, EngineError> {
    let last = last_by_ref(tools, worktree, env, workspace_id).await?;
    let next = next_n(highest_ref(tools, worktree, env, workspace_id).await?.max(known_n))?;
    Ok(take_all(tools, worktree, env, workspace_id, kind, turn_id, next, last).await?.0)
}

/// One more than `highest`. `FAILED_PRECONDITION` past the last number.
fn next_n(highest: u32) -> Result<u32, EngineError> {
    highest
        .checked_add(1)
        .ok_or_else(|| failed(ErrorCode::FailedPrecondition, "the workspace has no checkpoint number left"))
}

/// `take`, with the checkpoint before taken from the store: `last` is the
/// number and the commit of the highest row of the workspace (`None`: no
/// row). Its commit is the second parent of the new one, and a checkpoint
/// equal to it is not made. The number of the new one is one more than
/// that of `last`: the engine trusts its own record, and never reads a
/// number from a ref name (CONTRACTS-5.md section 16 rule 5). A ref that is
/// already at that number has no row, so it is not the engine's: it is
/// overwritten.
pub async fn take_after(
    tools: &Tools,
    worktree: &Path,
    env: &Env,
    workspace_id: &str,
    kind: pb::CheckpointKind,
    turn_id: &str,
    last: Option<(u32, &str)>,
) -> Result<Taken, EngineError> {
    let next = next_n(last.map_or(0, |(n, _)| n))?;
    let last = last.map(|(n, commit)| (n, commit.to_string()));
    Ok(take_all(tools, worktree, env, workspace_id, kind, turn_id, next, last).await?.0)
}

/// The highest checkpoint ref and its commit, for `take` and `restore`, the
/// functions of the old tests only. The engine never calls it: it resolves
/// a ref.
async fn last_by_ref(tools: &Tools, worktree: &Path, env: &Env, workspace_id: &str) -> Result<Option<(u32, String)>, EngineError> {
    match highest_ref(tools, worktree, env, workspace_id).await? {
        0 => Ok(None),
        n => Ok(commit_of(tools, worktree, env, &ref_of(workspace_id, n))
            .await?
            .map(|commit| (n, commit))),
    }
}

/// The worktree tree of CONTRACTS-6.md section 1: what `worktree_tree` gives.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct WorktreeTree {
    /// The ID of the git tree. No commit and no ref point at it.
    pub tree_id: String,
    /// Untracked files that are too big to be inside: path and size. At most
    /// `CHECKPOINT_SKIPPED_MAX`, then one entry with the path `…` whose
    /// `bytes` is the count of the rest.
    pub skipped: Vec<pb::SkippedFile>,
}

/// The git tree of the worktree as it is now, made as a checkpoint makes
/// it: every change of a tracked file, and every file that git does not
/// track and does not ignore, of `CHECKPOINT_FILE_MAX_BYTES` or less. No
/// commit and no ref are made. The index, the branch and `git status` of
/// the owner do not change.
///
/// The caller holds the line of the workspace (CONTRACTS-3.md 10.6): this
/// removes the scratch files that a killed checkpoint left, so it must not
/// run beside a checkpoint or a restore of the same workspace. In the
/// engine, call `Engine::worktree_tree`, which takes the line.
///
/// `FAILED_PRECONDITION`: the worktree has no commit yet. A git command
/// that fails: `TOOL_FAILED`, with what git printed (the caller hides it
/// from a client).
pub async fn worktree_tree(tools: &Tools, worktree: &Path, env: &Env) -> Result<WorktreeTree, EngineError> {
    let now = tree_now(tools, worktree, env, Unmark::None).await?;
    Ok(WorktreeTree {
        tree_id: now.tree,
        skipped: now.skipped,
    })
}

/// Like `worktree_tree`, clearing `--skip-worktree` and `--assume-unchanged`
/// on every marked index entry (including paths deleted on disk) in the
/// temporary index so tracked edits and deletions cannot be hidden.
pub async fn worktree_tree_unmarked(tools: &Tools, worktree: &Path, env: &Env) -> Result<WorktreeTree, EngineError> {
    let now = tree_now(tools, worktree, env, Unmark::All).await?;
    Ok(WorktreeTree {
        tree_id: now.tree,
        skipped: now.skipped,
    })
}

/// The worktree tree, and the path of every entry that was left out of it,
/// as git printed it: an untracked file that is too big, or a folder that
/// is a git repository with no commit (`sub/`). `WorktreeTree.skipped`
/// holds at most `CHECKPOINT_SKIPPED_MAX` of them: the lost list of an
/// archive needs them all (CONTRACTS-6.md 7.3). The caller holds the line
/// of the workspace, as for `worktree_tree`.
pub async fn worktree_tree_all(tools: &Tools, worktree: &Path, env: &Env) -> Result<(String, Vec<Vec<u8>>), EngineError> {
    let now = tree_now(tools, worktree, env, Unmark::Present).await?;
    Ok((now.tree, now.left_out))
}

/// `HEAD` of the worktree at the moment of checkpoint `n`, whose commit is
/// `commit_id` of its row: the first parent of that commit. `None`: the
/// commit is gone, or is not checkpoint `n` (`verify`). `folder` is any
/// folder of the project.
pub async fn head_of(tools: &Tools, folder: &Path, env: &Env, n: u32, commit_id: &str) -> Result<Option<String>, EngineError> {
    match verify(tools, folder, env, n, commit_id).await {
        Ok(()) => commit_of(tools, folder, env, &format!("{commit_id}^1")).await,
        Err(error) if error.code == ErrorCode::FailedPrecondition => Ok(None),
        Err(error) => Err(error),
    }
}

/// The files of checkpoint `n` (`commit_id` of its row) into a worktree
/// that was made new on the branch of the workspace, for the restore of an
/// archive (CONTRACTS-6.md 7.5 step 3). The last two commands of a restore
/// (CONTRACTS-3.md 10.7): the first of the three makes the index the
/// present state, and the index of a new worktree is that already. After it
/// the branch and the index are at the `HEAD` that `n` recorded, and the
/// files are those of the checkpoint: the work is back as work that is not
/// committed and not staged. It can run a second time.
///
/// First the commit is checked (`verify`) and its objects are hashed again
/// within `TOOL_TIMEOUT` (`check_objects_within`, CONTRACTS-5.md section 16
/// rule 5): `FAILED_PRECONDITION` when it is gone or damaged, and no file
/// changed.
pub async fn checkout(tools: &Tools, worktree: &Path, env: &Env, n: u32, commit_id: &str) -> Result<(), EngineError> {
    verify(tools, worktree, env, n, commit_id).await?;
    check_objects_within(tools, worktree, env, n, commit_id, TOOL_TIMEOUT).await?;
    let head_then = commit_of(tools, worktree, env, &format!("{commit_id}^1"))
        .await?
        .ok_or_else(|| EngineError::internal("a checkpoint", "it has no parent"))?;
    files_to(
        tools,
        worktree,
        env,
        commit_id,
        &head_then,
        "the index could not be put back after a restore of an archive that failed",
    )
    .await
}

/// The last two commands of a restore: the files become the tree of
/// `commit`, then the branch and the index go to `head_then` (the files
/// stay). The git helper adds `-c submodule.recurse=false` (CONTRACTS-5.md
/// section 16 rule 6). When one fails the index goes back to the tree of
/// `HEAD`, and the first error is returned; `warning` is logged when that
/// fails too.
async fn files_to(tools: &Tools, worktree: &Path, env: &Env, commit: &str, head_then: &str, warning: &str) -> Result<(), EngineError> {
    let both = async {
        git(tools, worktree, env, &["read-tree", "--reset", "-u", &format!("{commit}^{{tree}}")]).await?;
        git(tools, worktree, env, &["reset", "-q", head_then]).await
    };
    if let Err(first) = both.await {
        if let Err(error) = git(tools, worktree, env, &["read-tree", "HEAD"]).await {
            tracing::warn!(%error, "{warning}");
        }
        return Err(first);
    }
    Ok(())
}

/// Removes every checkpoint ref of a workspace (`refs/bastion/cp/<id>/*`),
/// for `delete_workspace` (CONTRACTS-6.md 7.6). `main` is the main folder
/// of the project. No ref there is no error. The commits go at the next
/// `git gc` of the owner. No other ref is touched: a checkpoint ref that an
/// agent made symbolic is removed itself, never the branch it points at.
pub async fn remove_refs(tools: &Tools, main: &Path, env: &Env, workspace_id: &str) -> Result<(), EngineError> {
    let prefix = format!("refs/bastion/cp/{workspace_id}/");
    let mut input = Vec::new();
    for name in list_refs(tools, main, env, &prefix).await?.split(|byte| *byte == b'\n') {
        if name.starts_with(prefix.as_bytes()) {
            input.extend_from_slice(b"delete ");
            input.extend_from_slice(name);
            input.push(b'\n');
        }
    }
    if input.is_empty() {
        return Ok(());
    }
    // One git for every ref: a workspace can have thousands.
    git_fed(tools, main, env, &["update-ref", "--no-deref", "--stdin"], &input)
        .await
        .map(|_| ())
}

/// One git command in the worktree and its whole stdout: `run` keeps only
/// the end of a long output.
async fn git_whole(tools: &Tools, folder: &Path, env: &Env, args: &[&str]) -> Result<Vec<u8>, EngineError> {
    let what = format!("git {}", args.first().copied().unwrap_or(""));
    let (done, out) = run_to_vec(&tools.git, args, folder, env, TOOL_TIMEOUT)
        .instrument(tracing::info_span!("git", command = %what))
        .await?;
    done.ok(&what)?;
    Ok(out)
}

/// `git for-each-ref --format=%(refname) <prefix>`, whole.
async fn list_refs(tools: &Tools, folder: &Path, env: &Env, prefix: &str) -> Result<Vec<u8>, EngineError> {
    git_whole(tools, folder, env, &["for-each-ref", "--format=%(refname)", prefix]).await
}

/// What `tree_now` made.
struct TreeNow {
    /// `HEAD` of the worktree.
    head_id: String,
    tree: String,
    skipped: Vec<pb::SkippedFile>,
    /// The path of every entry that was left out, as git printed it.
    left_out: Vec<Vec<u8>>,
}

/// How `tree_now` clears `--skip-worktree` and `--assume-unchanged` in its
/// temporary index before `git add -u`.
#[derive(Clone, Copy, PartialEq, Eq)]
enum Unmark {
    /// Leave index marks as-is (`worktree_tree`).
    None,
    /// Clear marks only on paths present on disk (`worktree_tree_all`,
    /// preserving sparse-checkout archives).
    Present,
    /// Clear marks on every marked path, including deleted ones
    /// (`worktree_tree_unmarked`, for reviewer change checks).
    All,
}

/// The tree of the worktree as it is now, written with an index of its
/// own. `take_all` and `worktree_tree` share it.
async fn tree_now(tools: &Tools, worktree: &Path, env: &Env, unmark_mode: Unmark) -> Result<TreeNow, EngineError> {
    let head_id = commit_of(tools, worktree, env, "HEAD")
        .await?
        .ok_or_else(|| failed(ErrorCode::FailedPrecondition, "the workspace has no commit yet"))?;
    let git_dir = PathBuf::from(git(tools, worktree, env, &["rev-parse", "--absolute-git-dir"]).await?);
    sweep(&git_dir);
    let scratch = Scratch::new(&git_dir).await?;
    // Everything below works on an index of its own. It starts as the
    // owner's index, which knows the size and time of each file: `add -u`
    // then reads only the files that changed (test 17: 50,000 files, 2.3 s
    // from `read-tree HEAD`, 0.55 s from this). A hard link, not a copy: git
    // trusts an entry by comparing the file's time with the time of the index
    // file, and a copy made now would make it trust a file changed in the
    // same second (checker, 12 Nov). Git never writes an index in place: it
    // writes a new file and renames it, so the owner's index never changes.
    let mut own: Vec<(String, String)> = env.to_vec();
    own.push(("GIT_INDEX_FILE".to_string(), scratch.index.to_string_lossy().into_owned()));
    match tokio::fs::hard_link(git_dir.join("index"), &scratch.index).await {
        Ok(()) => {}
        // No index yet, or a disk with no hard links: the slow way, which is right too.
        Err(error) => {
            if error.kind() != std::io::ErrorKind::NotFound {
                tracing::info!(%error, "the index of a worktree could not be linked: a checkpoint reads every file");
            }
            git(tools, worktree, &own, &["read-tree", "HEAD"]).await?;
        }
    }
    if unmark_mode != Unmark::None {
        unmark(tools, worktree, &own, &scratch.list, unmark_mode == Unmark::All).await?;
    }
    add_tracked(tools, worktree, &own, &scratch).await?;
    run_to_file(
        &tools.git,
        &["ls-files", "--others", "--exclude-standard", "-z"],
        worktree,
        &own,
        TOOL_TIMEOUT,
        &scratch.list,
    )
    .await?
    .ok("git ls-files --others")?;
    let listed = tokio::fs::read(&scratch.list)
        .await
        .map_err(|error| EngineError::internal("the list of untracked files", error))?;
    let (mut keep, mut skipped, mut more, mut left_out) = (Vec::new(), Vec::new(), 0u64, Vec::new());
    for path in listed.split(|byte| *byte == 0).filter(|path| !path.is_empty()) {
        // The name as bytes: git and the disk take one that is not UTF-8.
        let file = worktree.join(OsStr::from_bytes(path));
        // A file that went away since the list is not an error.
        let Ok(meta) = std::fs::symlink_metadata(&file) else {
            continue;
        };
        // A folder in this list is a git repository of its own. With no
        // commit yet, `git add` refuses it, and with it the whole list.
        let empty_repository = path.ends_with(b"/") && !matches!(commit_of(tools, &file, env, "HEAD").await, Ok(Some(_)));
        let bytes = if empty_repository { 0 } else { meta.len() };
        if empty_repository || bytes > CHECKPOINT_FILE_MAX_BYTES {
            if skipped.len() < CHECKPOINT_SKIPPED_MAX {
                skipped.push(pb::SkippedFile {
                    path: String::from_utf8_lossy(path).into_owned(),
                    bytes,
                });
            } else {
                more += 1;
            }
            left_out.push(path.to_vec());
            continue;
        }
        keep.extend_from_slice(path);
        keep.push(0);
    }
    if more > 0 {
        skipped.push(pb::SkippedFile {
            path: "…".to_string(),
            bytes: more,
        });
    }
    if !keep.is_empty() {
        tokio::fs::write(&scratch.keep, &keep)
            .await
            .map_err(|error| EngineError::internal("the list of files of a checkpoint", error))?;
        let from = format!("--pathspec-from-file={}", scratch.keep.display());
        // ponytail: a file that goes away between the list and this command
        // fails the checkpoint. The caller logs it and goes on.
        git(tools, worktree, &own, &["--literal-pathspecs", "add", &from, "--pathspec-file-nul"]).await?;
    }
    let tree = git(tools, worktree, &own, &["write-tree"]).await?;

    Ok(TreeNow {
        head_id,
        tree,
        skipped,
        left_out,
    })
}

/// The paths of the gitlink entries (mode 160000) of a `git ls-files -s -z`
/// output: `<mode> <id> <stage>\t<path>`, each record ended by a NUL.
fn gitlinks(listed: &[u8]) -> Vec<&[u8]> {
    listed
        .split(|byte| *byte == 0)
        .filter(|record| record.starts_with(b"160000 "))
        .filter_map(|record| {
            let tab = record.iter().position(|byte| *byte == b'\t')?;
            Some(&record[tab + 1..])
        })
        .collect()
}

/// `git add -u` on the index that `own` names, which never walks into a
/// gitlink (CONTRACTS-5.md section 16 rule 6): the gitlinks of that index
/// are read first with `git ls-files -s -z`, and each is left out with
/// `:(exclude,literal)<path>`. `literal`: the agent chooses the name, and a
/// folder named `*` must not exclude everything. The pathspecs go through
/// a file with NUL ends, so a name of any bytes and any count fit. This
/// one command runs without `--literal-pathspecs`, which refuses the magic
/// (`tools::add_update_excluding`, the only way to run it).
/// A gitlink entry stays as the index has it: it is not refreshed.
async fn add_tracked(tools: &Tools, worktree: &Path, own: &Env, scratch: &Scratch) -> Result<(), EngineError> {
    run_to_file(&tools.git, &["ls-files", "-s", "-z"], worktree, own, TOOL_TIMEOUT, &scratch.list)
        .await?
        .ok("git ls-files -s")?;
    let listed = tokio::fs::read(&scratch.list)
        .await
        .map_err(|error| EngineError::internal("the list of the index of a checkpoint", error))?;
    let links = gitlinks(&listed);
    if links.is_empty() {
        git(tools, worktree, own, &["add", "-u"]).await?;
        return Ok(());
    }
    let mut specs = b".\0".to_vec();
    for path in links {
        specs.extend_from_slice(b":(exclude,literal)");
        specs.extend_from_slice(path);
        specs.push(0);
    }
    tokio::fs::write(&scratch.keep, &specs)
        .await
        .map_err(|error| EngineError::internal("the pathspecs of a checkpoint", error))?;
    crate::tools::add_update_excluding(&tools.git, worktree, own, &scratch.keep, TOOL_TIMEOUT)
        .await?
        .ok("git add -u")?;
    Ok(())
}

/// Clears `--skip-worktree` and `--assume-unchanged` in the index that
/// `own` names (never the owner's), for each marked path that is on the
/// disk: `add -u` then reads the file. `list` is a scratch file.
async fn unmark(tools: &Tools, worktree: &Path, own: &Env, list: &Path, include_missing: bool) -> Result<(), EngineError> {
    run_to_file(&tools.git, &["ls-files", "-v", "-z"], worktree, own, TOOL_TIMEOUT, list)
        .await?
        .ok("git ls-files -v")?;
    let listed = tokio::fs::read(list)
        .await
        .map_err(|error| EngineError::internal("the list of marked files", error))?;
    // `S`: skip-worktree. A lower-case letter: assume-unchanged.
    let marked: Vec<&[u8]> = listed
        .split(|byte| *byte == 0)
        .filter(|record| record.len() > 2 && (record[0] == b'S' || record[0].is_ascii_lowercase()))
        .map(|record| &record[2..])
        .filter(|path| include_missing || std::fs::symlink_metadata(worktree.join(OsStr::from_bytes(path))).is_ok())
        .collect();
    clear_marks(tools, worktree, own, &marked).await
}

/// Clears both marks of `paths` in the index that `own` names. The names
/// go to git as bytes, each ended by a NUL, on its input: a name that is
/// not UTF-8 is cleared with the others, and never holds back the marks of
/// its neighbours (review finding 4). One command for each mark:
/// `update-index` applies only the first of two marks that it is given.
async fn clear_marks(tools: &Tools, worktree: &Path, own: &Env, paths: &[&[u8]]) -> Result<(), EngineError> {
    if paths.is_empty() {
        return Ok(());
    }
    let input: Vec<u8> = paths.iter().flat_map(|path| path.iter().copied().chain([0])).collect();
    for mark in ["--no-skip-worktree", "--no-assume-unchanged"] {
        git_fed(tools, worktree, own, &["update-index", mark, "-z", "--stdin"], &input).await?;
    }
    Ok(())
}

/// Keeps what the owner's index holds, under
/// `refs/bastion/cp/<workspace_id>/index-<n>`, beside checkpoint `n`: a
/// commit whose tree is the index. Work comes back unstaged after an
/// archive (CONTRACTS-6.md 7.5), but the bytes that only the index held
/// (a staged version that was edited again, a staged file that was removed
/// from the folder) stay in the repository until the workspace is deleted.
/// The owner's index is read through a copy, and never written. With no
/// index nothing is staged, and a ref that is there stays. The ref is not
/// trusted (an agent can write refs, CONTRACTS-5.md section 16 rule 5):
/// when it holds this index already, nothing is written; else the engine
/// writes its own commit over it, with the commit that the ref held as a
/// second parent. So a staged version kept before is never lost (review
/// finding 1 of 13 Nov), and a planted ref never stops an archive. The
/// write is a compare-and-swap on the value that was read.
///
/// An error of any step is returned: the caller removes nothing then. An
/// index with a conflict in it has no tree, so it is such an error.
pub async fn keep_index(tools: &Tools, worktree: &Path, env: &Env, workspace_id: &str, n: u32) -> Result<(), EngineError> {
    // No index: nothing is staged.
    let Some(tree) = index_tree(tools, worktree, env).await? else {
        return Ok(());
    };
    let name = index_ref_of(workspace_id, n);
    // The value of the ref as it is (any object), and its commit if it has one.
    let value = run(
        &tools.git,
        &["rev-parse", "--verify", "--quiet", &name],
        worktree,
        env,
        TOOL_TIMEOUT,
    )
    .await?;
    let old = value.success().then(|| value.stdout.trim().to_string());
    let kept = commit_of(tools, worktree, env, &name).await?;
    if let Some(kept) = &kept
        && tree_of(tools, worktree, env, kept).await?.as_deref() == Some(tree.as_str())
    {
        return Ok(());
    }
    let head = git(tools, worktree, env, &["rev-parse", "HEAD"]).await?;
    let mut author: Vec<(String, String)> = env.to_vec();
    for key in ["GIT_AUTHOR_NAME", "GIT_COMMITTER_NAME"] {
        author.push((key.to_string(), "Bastion".to_string()));
    }
    for key in ["GIT_AUTHOR_EMAIL", "GIT_COMMITTER_EMAIL"] {
        author.push((key.to_string(), "bastion@localhost".to_string()));
    }
    let message = format!("bastion index of checkpoint {n}");
    let mut args = vec!["-c", "commit.gpgsign=false", "commit-tree", &tree, "-p", &head];
    if let Some(kept) = &kept {
        args.extend(["-p", kept.as_str()]);
    }
    args.extend(["-m", &message]);
    let commit = git(tools, worktree, &author, &args).await?;
    // Compare-and-swap on the value read: all zeros when there was none.
    let old = old.unwrap_or_else(|| "0".repeat(commit.len()));
    update_ref(tools, worktree, env, &name, &[&commit, &old]).await
}

/// The tree of what the owner's index holds now, written through a copy
/// of it: the owner's index is never written. `None`: no index, so nothing
/// is staged.
async fn index_tree(tools: &Tools, worktree: &Path, env: &Env) -> Result<Option<String>, EngineError> {
    let git_dir = PathBuf::from(git(tools, worktree, env, &["rev-parse", "--absolute-git-dir"]).await?);
    let scratch = Scratch::new(&git_dir).await?;
    match tokio::fs::copy(git_dir.join("index"), &scratch.index).await {
        Ok(_) => {}
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(None),
        Err(error) => return Err(EngineError::internal("the copy of an index", error)),
    }
    let mut own: Vec<(String, String)> = env.to_vec();
    own.push(("GIT_INDEX_FILE".to_string(), scratch.index.to_string_lossy().into_owned()));
    Ok(Some(git(tools, worktree, &own, &["write-tree"]).await?))
}

/// True when checkpoint `n` can stand for the owner's index of now too:
/// no index is kept beside it yet, or the one kept is the same.
async fn index_fits(tools: &Tools, worktree: &Path, env: &Env, workspace_id: &str, n: u32) -> Result<bool, EngineError> {
    let Some(kept) = commit_of(tools, worktree, env, &index_ref_of(workspace_id, n)).await? else {
        return Ok(true);
    };
    let kept = tree_of(tools, worktree, env, &kept).await?;
    Ok(index_tree(tools, worktree, env).await?.is_none_or(|now| Some(now) == kept))
}

/// `take`, and the path of every entry that was left out, as git printed
/// it: `Taken.skipped` holds at most `CHECKPOINT_SKIPPED_MAX` of them.
/// `last` is the checkpoint before: its number and its commit. `next`: the
/// number of a new one.
#[allow(clippy::too_many_arguments)]
async fn take_all(
    tools: &Tools,
    worktree: &Path,
    env: &Env,
    workspace_id: &str,
    kind: pb::CheckpointKind,
    turn_id: &str,
    next: u32,
    last: Option<(u32, String)>,
) -> Result<(Taken, Vec<Vec<u8>>), EngineError> {
    // A move carries the work as an archive keeps it (CONTRACTS-8.md 7.3 step 3).
    let archive = matches!(
        kind,
        pb::CheckpointKind::BeforeArchive | pb::CheckpointKind::BeforeMove | pb::CheckpointKind::BeforeMoveIn
    );
    let TreeNow {
        head_id,
        tree,
        skipped,
        left_out,
    } = tree_now(
        tools,
        worktree,
        env,
        // A restore rewrites the marked files, so its checkpoint holds them too.
        if archive || kind == pb::CheckpointKind::BeforeRestore {
            Unmark::Present
        } else {
            Unmark::None
        },
    )
    .await?;
    let branch = run(&tools.git, &["symbolic-ref", "--short", "-q", "HEAD"], worktree, env, TOOL_TIMEOUT)
        .instrument(tracing::info_span!("git", command = "git symbolic-ref"))
        .await?
        .stdout
        .trim()
        .to_string();

    let (before, before_commit) = match last {
        Some((n, commit)) => (n, Some(commit)),
        None => (0, None),
    };
    // The commit of the newest row can be gone (the agent can delete
    // objects, 5.7): then the new checkpoint has none before it.
    let before_commit = match before_commit {
        Some(commit) if commit_of(tools, worktree, env, &commit).await?.is_none() => {
            tracing::warn!(n = before, %commit, "the commit of the newest checkpoint is gone: the next one does not name it");
            None
        }
        kept => kept,
    };
    if let Some(commit) = &before_commit {
        let same_tree = tree_of(tools, worktree, env, commit).await?.as_deref() == Some(tree.as_str());
        let same_head = commit_of(tools, worktree, env, &format!("{commit}^1")).await?.as_deref() == Some(&head_id);
        // An archive keeps the owner's index beside its checkpoint, and a
        // kept index is never replaced: another staged version needs a
        // number of its own, or no ref would hold it (review finding 1).
        if same_tree && same_head && (!archive || index_fits(tools, worktree, env, workspace_id, before).await?) {
            let found = Taken {
                n: before,
                commit_id: commit.clone(),
                head_id,
                branch,
                skipped,
                made: false,
            };
            return Ok((found, left_out));
        }
    }

    let n = next;
    let skipped_json = serde_json::to_string(&skipped.iter().map(|s| (&s.path, s.bytes)).collect::<Vec<_>>())
        .map_err(|error| EngineError::internal("the skipped list", error))?;
    let message = format!(
        "bastion checkpoint {n} {}\n\nbranch: {branch}\nturn: {turn_id}\nskipped: {skipped_json}",
        kind.as_str_name().trim_start_matches("CHECKPOINT_KIND_").to_lowercase()
    );
    let mut args = vec!["-c", "commit.gpgsign=false", "commit-tree", &tree, "-p", &head_id];
    if let Some(commit) = &before_commit {
        args.extend(["-p", commit]);
    }
    args.extend(["-m", &message]);
    let mut author: Vec<(String, String)> = env.to_vec();
    for key in ["GIT_AUTHOR_NAME", "GIT_COMMITTER_NAME"] {
        author.push((key.to_string(), "Bastion".to_string()));
    }
    for key in ["GIT_AUTHOR_EMAIL", "GIT_COMMITTER_EMAIL"] {
        author.push((key.to_string(), "bastion@localhost".to_string()));
    }
    let commit_id = git(tools, worktree, &author, &args).await?;
    // With no old value: a ref at this number has no row, so it is not ours.
    update_ref(tools, worktree, env, &ref_of(workspace_id, n), &[&commit_id]).await?;
    let made = Taken {
        n,
        commit_id,
        head_id,
        branch,
        skipped,
        made: true,
    };
    Ok((made, left_out))
}

/// The first of `left_out` that the tree of `commit` holds, as a file or
/// as a folder with files.
async fn held_by(tools: &Tools, worktree: &Path, env: &Env, commit: &str, left_out: &[Vec<u8>]) -> Result<Option<String>, EngineError> {
    if left_out.is_empty() {
        return Ok(None);
    }
    let (done, listed) = run_to_vec(
        &tools.git,
        &["ls-tree", "-r", "-z", "--name-only", commit],
        worktree,
        env,
        TOOL_TIMEOUT,
    )
    .await?;
    done.ok("git ls-tree")?;
    let files: HashSet<&[u8]> = listed.split(|byte| *byte == 0).collect();
    let held = left_out.iter().find(|path| match path.strip_suffix(b"/") {
        // A repository of its own: the checkpoint has it as a link entry,
        // or it has files below that path.
        Some(folder) => files.contains(folder) || files.iter().any(|file| file.starts_with(path)),
        None => files.contains(path.as_slice()),
    });
    Ok(held.map(|path| String::from_utf8_lossy(path).into_owned()))
}

/// Puts the files and the branch back to checkpoint `n`, for the old tests
/// only (E38, test 17), which have no store: the commit is the one that its
/// ref names, and the number and the checkpoint before come from the refs.
/// The engine never calls it: it calls `restore_row`, which takes both from
/// the rows (CONTRACTS-5.md section 16 rule 5). `NOT_FOUND`: no such ref.
/// The rest is `restore_row`.
#[doc(hidden)]
pub async fn restore(tools: &Tools, worktree: &Path, env: &Env, workspace_id: &str, n: u32, known_n: u32) -> Result<Taken, EngineError> {
    let commit = commit_of(tools, worktree, env, &ref_of(workspace_id, n))
        .await?
        .ok_or_else(|| failed(ErrorCode::NotFound, format!("no checkpoint {n}")))?;
    let last = last_by_ref(tools, worktree, env, workspace_id).await?;
    let next = next_n(highest_ref(tools, worktree, env, workspace_id).await?.max(known_n))?;
    restore_all(tools, worktree, env, workspace_id, n, &commit, next, last).await
}

/// Puts the files and the branch back to checkpoint `n`, whose commit is
/// `commit_id` of its row. `last` is the number and the commit of the
/// highest row of the workspace. First it takes a `BEFORE_RESTORE`
/// checkpoint of the present state, which is the answer: a restore to that
/// one undoes this restore.
///
/// After it: the branch is at the `HEAD` that `n` recorded, the index is
/// the tree of that `HEAD`, and the files are those of the checkpoint. A
/// file that the present state holds and `n` does not is removed. Ignored
/// files and skipped files are not touched. A gitlink is put back as the
/// checkpoint holds it, and no file of its folder is touched.
///
/// `FAILED_PRECONDITION`: the commit is gone or is not checkpoint `n`
/// (`verify`); `HEAD` does not name the branch that the checkpoint
/// recorded; or the checkpoint holds a file that is now too big for a
/// checkpoint (the restore would replace it, and `BEFORE_RESTORE` has no
/// copy). Then no file changed. The objects are not hashed here: the
/// caller runs `check_objects` first, as the owner chose.
///
/// When a step after the first one fails, the index goes back to the tree
/// of `HEAD`, so that the owner does not find every file staged.
pub async fn restore_row(
    tools: &Tools,
    worktree: &Path,
    env: &Env,
    workspace_id: &str,
    n: u32,
    commit_id: &str,
    last: Option<(u32, &str)>,
) -> Result<Taken, EngineError> {
    let next = next_n(last.map_or(0, |(n, _)| n))?;
    let last = last.map(|(n, commit)| (n, commit.to_string()));
    restore_all(tools, worktree, env, workspace_id, n, commit_id, next, last).await
}

#[allow(clippy::too_many_arguments)]
async fn restore_all(
    tools: &Tools,
    worktree: &Path,
    env: &Env,
    workspace_id: &str,
    n: u32,
    commit: &str,
    next: u32,
    last: Option<(u32, String)>,
) -> Result<Taken, EngineError> {
    verify(tools, worktree, env, n, commit).await?;
    let head_then = commit_of(tools, worktree, env, &format!("{commit}^1"))
        .await?
        .ok_or_else(|| EngineError::internal("a checkpoint", "it has no parent"))?;
    let body = git_whole(tools, worktree, env, &["log", "-1", "--format=%B", commit]).await?;
    let body = String::from_utf8_lossy(&body);
    let branch_then = body.lines().find_map(|line| line.strip_prefix("branch: ")).unwrap_or("").trim();
    let (saved, left_out) = take_all(
        tools,
        worktree,
        env,
        workspace_id,
        pb::CheckpointKind::BeforeRestore,
        "",
        next,
        last,
    )
    .await?;
    if saved.branch != branch_then {
        return Err(failed(
            ErrorCode::FailedPrecondition,
            format!(
                "the checkpoint is of the branch \"{branch_then}\" and the workspace is on \"{}\"",
                saved.branch
            ),
        ));
    }
    if let Some(path) = held_by(tools, worktree, env, commit, &left_out).await? {
        return Err(failed(
            ErrorCode::FailedPrecondition,
            format!(
                "\"{path}\" cannot be in a checkpoint now (it is too big, or it is a git repository with no commit), \
                 and checkpoint {n} holds an older one: the restore would replace it, and nothing keeps a copy. \
                 Move it out of the workspace, then restore again"
            ),
        ));
    }
    // 1. The index becomes the present state, untracked files included, so
    //    that git knows every file that it may have to remove.
    git(tools, worktree, env, &["read-tree", &format!("{}^{{tree}}", saved.commit_id)]).await?;
    // 2 and 3. The files become the tree of the checkpoint, the branch and
    // the index go to the `HEAD` of then.
    files_to(
        tools,
        worktree,
        env,
        commit,
        &head_then,
        "the index could not be put back after a restore that failed",
    )
    .await?;
    Ok(saved)
}

// ------------------------------------------- the record of a checkpoint

/// The answer when the commit of a row is not checkpoint `n` any more.
pub fn gone_text(n: u32) -> String {
    format!("Checkpoint {n} is gone from the repository. Choose another checkpoint.")
}

/// The answer when an object of checkpoint `n` is missing or has other bytes.
pub fn damaged_text(n: u32) -> String {
    format!("Checkpoint {n} is damaged in the repository. Choose another checkpoint.")
}

/// True when `message` (a commit as `git cat-file commit` prints it) has a
/// message whose first line is `bastion checkpoint <n> <kind>`.
fn is_checkpoint_message(commit: &str, n: u32) -> bool {
    let Some((_, message)) = commit.split_once("\n\n") else {
        return false;
    };
    let first = message.lines().next().unwrap_or("");
    first
        .strip_prefix(&format!("bastion checkpoint {n} "))
        .is_some_and(|kind| !kind.is_empty() && kind.bytes().all(|byte| byte.is_ascii_lowercase() || byte == b'_'))
}

/// Checks the commit of a row before it is used (CONTRACTS-5.md section 16
/// rule 5): the object exists, is a commit, and its message starts with
/// the line `bastion checkpoint <n> <kind>`. Else `FAILED_PRECONDITION`
/// with `gone_text`. Git runs with replace objects off (the git helper),
/// so the bytes are those of that name.
pub async fn verify(tools: &Tools, folder: &Path, env: &Env, n: u32, commit_id: &str) -> Result<(), EngineError> {
    let well_formed = !commit_id.is_empty() && commit_id.bytes().all(|byte| byte.is_ascii_hexdigit());
    if !well_formed {
        return Err(failed(ErrorCode::FailedPrecondition, gone_text(n)));
    }
    let kind = run(&tools.git, &["cat-file", "-t", commit_id], folder, env, TOOL_TIMEOUT).await?;
    if !kind.success() || kind.stdout.trim() != "commit" {
        return Err(failed(ErrorCode::FailedPrecondition, gone_text(n)));
    }
    let body = git_whole(tools, folder, env, &["cat-file", "commit", commit_id]).await?;
    if !is_checkpoint_message(&String::from_utf8_lossy(&body), n) {
        return Err(failed(ErrorCode::FailedPrecondition, gone_text(n)));
    }
    Ok(())
}

/// What `check_objects` found, when nothing is damaged.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Checked {
    /// Every object of the checkpoint has the bytes of its ID.
    Sound,
    /// The check did not end within its time: nothing is known.
    /// `estimated_ms` is about how long the whole check takes; 0: not known.
    Needed { estimated_ms: u64 },
}

/// The objects of checkpoint `n` (its commit, its trees and its blobs) are
/// read and hashed again (CONTRACTS-5.md section 16 rule 5):
/// `git rev-list --objects --no-object-names --no-walk <commit>` lists
/// them (a gitlink names no object of this repository and is not
/// followed), `git cat-file --batch` gives each one's type, size and
/// bytes, and the ID is computed from them with the hash of the repository
/// (`git rev-parse --show-object-format`).
///
/// `FAILED_PRECONDITION` with `damaged_text`: the list ended with a status
/// that is not 0 (a missing tree or blob cuts it), an object is missing, or
/// its bytes give another ID. What git printed on stderr is in the log.
///
/// `wait`: at most this long, from the start. Over it the process group of
/// each git command of the check is killed, and the answer is
/// `Checked::Needed`, with the time so far times the count of all objects
/// divided by the count that were hashed (0 when the list did not end or
/// nothing was hashed). A restore gives `CHECKPOINT_CHECK_WAIT`; the long
/// commands call `check_objects_within`.
pub async fn check_objects(
    tools: &Tools,
    folder: &Path,
    env: &Env,
    n: u32,
    commit_id: &str,
    wait: std::time::Duration,
) -> Result<Checked, EngineError> {
    let started = std::time::Instant::now();
    let total = std::sync::atomic::AtomicU64::new(0);
    let hashed = std::sync::atomic::AtomicU64::new(0);
    let work = hash_all(tools, folder, env, n, commit_id, &total, &hashed);
    match tokio::time::timeout(wait, work).await {
        Ok(done) => done.map(|()| Checked::Sound),
        // The future of the check is dropped: its `Group`s kill its processes.
        Err(_) => {
            let (total, hashed) = (total.into_inner(), hashed.into_inner());
            let so_far = u64::try_from(started.elapsed().as_millis()).unwrap_or(u64::MAX);
            let estimated_ms = so_far.saturating_mul(total).checked_div(hashed).unwrap_or(0);
            tracing::warn!(n, estimated_ms, "the check of the objects of a checkpoint did not end in its time");
            Ok(Checked::Needed { estimated_ms })
        }
    }
}

/// `check_objects` for the commands that have no `check_needed` answer: the
/// archive and the restore of a workspace (CONTRACTS-6.md section 7), whose
/// limit is the tool limit, and the check `FULL` of a restore. A check that
/// does not end in `wait` is `TOOL_FAILED` with that cause, and its
/// processes are killed.
pub async fn check_objects_within(
    tools: &Tools,
    folder: &Path,
    env: &Env,
    n: u32,
    commit_id: &str,
    wait: std::time::Duration,
) -> Result<(), EngineError> {
    match check_objects(tools, folder, env, n, commit_id, wait).await? {
        Checked::Sound => Ok(()),
        Checked::Needed { .. } => Err(failed(
            ErrorCode::ToolFailed,
            format!(
                "the check of the objects of checkpoint {n} did not end in {} seconds",
                wait.as_secs()
            ),
        )),
    }
}

/// A git command of a check: the git helper's process, in a group of its
/// own, with stderr kept.
fn check_command(tools: &Tools, folder: &Path, env: &Env, args: &[&str]) -> tokio::process::Command {
    let mut command = crate::tools::command(&tools.git, args, folder, env);
    command
        .stdout(std::process::Stdio::piped())
        .stderr(std::process::Stdio::piped())
        .process_group(0)
        .kill_on_drop(true);
    command
}

/// `check_command`, run to its end, and what it printed. The group of the
/// process is its own, so that the limit kills all of it.
async fn check_output(tools: &Tools, folder: &Path, env: &Env, args: &[&str]) -> Result<std::process::Output, EngineError> {
    let what = format!("git {}", args.first().copied().unwrap_or(""));
    let child = check_command(tools, folder, env, args)
        .spawn()
        .map_err(|error| failed(ErrorCode::ToolFailed, format!("{what} did not start: {error}")))?;
    let group = Group::of(&child);
    let output = child
        .wait_with_output()
        .await
        .map_err(|error| failed(ErrorCode::ToolFailed, format!("{what}: {error}")))?;
    group.ended();
    Ok(output)
}

/// The body of `check_objects`, with no limit of time. `total` gets the
/// count of the list, `hashed` counts up. The processes that this leaves
/// when it is dropped are killed with their groups.
async fn hash_all(
    tools: &Tools,
    folder: &Path,
    env: &Env,
    n: u32,
    commit_id: &str,
    total: &std::sync::atomic::AtomicU64,
    hashed: &std::sync::atomic::AtomicU64,
) -> Result<(), EngineError> {
    use std::sync::atomic::Ordering;
    use tokio::io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader};

    let damaged = || failed(ErrorCode::FailedPrecondition, damaged_text(n));
    let said = check_output(tools, folder, env, &["rev-parse", "--show-object-format"]).await?;
    if !said.status.success() {
        return Err(failed(
            ErrorCode::ToolFailed,
            format!(
                "git rev-parse --show-object-format failed with status {:?}: {}",
                said.status.code(),
                String::from_utf8_lossy(&said.stderr).trim()
            ),
        ));
    }
    let format = String::from_utf8_lossy(&said.stdout).trim().to_string();
    let sha256 = match format.as_str() {
        "sha1" => false,
        "sha256" => true,
        other => {
            return Err(EngineError::internal(
                "the check of a checkpoint",
                format!("the object format {other}"),
            ));
        }
    };
    let width = if sha256 { 64 } else { 40 };

    // 1. The list. It is read whole: its count is the base of the estimate.
    let listed = check_output(
        tools,
        folder,
        env,
        &["rev-list", "--objects", "--no-object-names", "--no-walk", commit_id],
    )
    .await?;
    if !listed.status.success() {
        let stderr = String::from_utf8_lossy(&listed.stderr);
        tracing::warn!(
            status = ?listed.status.code(),
            n,
            stderr = %stderr.trim(),
            "the list of the objects of a checkpoint failed: it is damaged"
        );
        return Err(damaged());
    }
    let text = String::from_utf8_lossy(&listed.stdout).into_owned();
    let ids: Vec<&str> = text.lines().map(str::trim).filter(|line| !line.is_empty()).collect();
    if ids
        .iter()
        .any(|id| id.len() != width || !id.bytes().all(|byte| byte.is_ascii_hexdigit()))
    {
        return Err(EngineError::internal(
            "the check of a checkpoint",
            "git rev-list printed a line that is no ID",
        ));
    }
    total.store(ids.len() as u64, Ordering::SeqCst);

    // 2. Each object, hashed from its type, its size and its bytes.
    let mut child = check_command(tools, folder, env, &["cat-file", "--batch"])
        .stdin(std::process::Stdio::piped())
        .spawn()
        .map_err(|error| failed(ErrorCode::ToolFailed, format!("git cat-file did not start: {error}")))?;
    let group = Group::of(&child);
    let (Some(mut input), Some(output), Some(mut errors)) = (child.stdin.take(), child.stdout.take(), child.stderr.take()) else {
        return Err(EngineError::internal("the check of a checkpoint", "git cat-file has no pipes"));
    };
    // Its stderr is read beside the rest, so that a failure is logged with
    // what git said up to then.
    let said: std::sync::Arc<std::sync::Mutex<Vec<u8>>> = std::sync::Arc::default();
    let reader_of_errors = {
        let said = said.clone();
        tokio::spawn(async move {
            let mut buf = [0u8; 4096];
            while let Ok(read) = errors.read(&mut buf).await {
                if read == 0 {
                    break;
                }
                if let Ok(mut said) = said.lock()
                    && said.len() < 64 * 1024
                {
                    said.extend_from_slice(&buf[..read]);
                }
            }
        })
    };
    let stderr_now = || match said.lock() {
        Ok(bytes) => String::from_utf8_lossy(&bytes).trim().to_string(),
        Err(_) => String::new(),
    };
    let mut asked = String::with_capacity(ids.len() * (width + 1));
    for id in &ids {
        asked.push_str(id);
        asked.push('\n');
    }
    // The questions are written beside the reading: both pipes have a size.
    let writer = tokio::spawn(async move {
        let written = input.write_all(asked.as_bytes()).await;
        drop(input);
        written
    });
    // The tasks end with the pipes, which end with the killed group.
    let _tasks = AbortOnDrop([writer.abort_handle(), reader_of_errors.abort_handle()]);
    let mut reader = BufReader::new(output);
    let mut head = String::new();
    let mut chunk = vec![0u8; 64 * 1024];
    let cut = |error: std::io::Error| EngineError::internal("the output of git cat-file", format!("{error}; git said: {}", stderr_now()));
    for id in &ids {
        head.clear();
        reader.read_line(&mut head).await.map_err(cut)?;
        let mut parts = head.trim_end_matches('\n').split(' ');
        let (Some(said), Some(kind), Some(size), None) = (parts.next(), parts.next(), parts.next(), parts.next()) else {
            // `<id> missing`, or the end of the output.
            tracing::warn!(n, object = %id, stderr = %stderr_now(), "an object of a checkpoint is missing");
            return Err(damaged());
        };
        let size: u64 = size
            .parse()
            .map_err(|error| EngineError::internal("the output of git cat-file", error))?;
        let mut hasher = ObjectHasher::new(sha256);
        hasher.update(format!("{kind} {size}\0").as_bytes());
        let mut left = size;
        while left > 0 {
            let take = usize::try_from(left.min(chunk.len() as u64)).unwrap_or(chunk.len());
            reader.read_exact(&mut chunk[..take]).await.map_err(cut)?;
            hasher.update(&chunk[..take]);
            left -= take as u64;
        }
        let mut end = [0u8; 1];
        reader.read_exact(&mut end).await.map_err(cut)?;
        if said != *id || hasher.hex() != *id {
            tracing::warn!(n, object = %id, "an object of a checkpoint has other bytes than its ID");
            return Err(damaged());
        }
        hashed.fetch_add(1, Ordering::SeqCst);
    }
    match writer.await {
        Ok(Ok(())) => {}
        Ok(Err(error)) => return Err(EngineError::internal("the input of git cat-file", error)),
        Err(error) => return Err(EngineError::internal("the input of git cat-file", error)),
    }
    let status = child.wait().await.map_err(|error| EngineError::internal("git cat-file", error))?;
    group.ended();
    if !status.success() {
        return Err(failed(
            ErrorCode::ToolFailed,
            format!("git cat-file --batch failed with status {:?}: {}", status.code(), stderr_now()),
        ));
    }
    Ok(())
}

/// Tasks that are stopped when the check that started them is dropped.
struct AbortOnDrop<const N: usize>([tokio::task::AbortHandle; N]);

impl<const N: usize> Drop for AbortOnDrop<N> {
    fn drop(&mut self) {
        for task in &self.0 {
            task.abort();
        }
    }
}

/// The hash of a git object: SHA-1 or SHA-256, by the format of the
/// repository. SHA-1 is git's own name of an object here, never a secret.
struct ObjectHasher(ring::digest::Context);

impl ObjectHasher {
    fn new(sha256: bool) -> ObjectHasher {
        let algorithm = if sha256 {
            &ring::digest::SHA256
        } else {
            &ring::digest::SHA1_FOR_LEGACY_USE_ONLY
        };
        ObjectHasher(ring::digest::Context::new(algorithm))
    }

    fn update(&mut self, bytes: &[u8]) {
        self.0.update(bytes);
    }

    fn hex(self) -> String {
        self.0.finish().as_ref().iter().map(|byte| format!("{byte:02x}")).collect()
    }
}

// ------------------------------------------------- the repair of the refs

/// Sets the checkpoint refs of a workspace back to its rows, at the end of
/// a turn (CONTRACTS-5.md section 16 rule 5). `rows` are the number and the
/// commit of every row of the workspace. Reads the refs under
/// `refs/bastion/cp/<workspace_id>/` once: a ref whose value is not the
/// commit of its row is set back to it, a ref with no row is deleted, and a
/// row whose ref is missing gets it again when its commit is still there.
/// The refs `index-<n>` of an archive are not checkpoints, and stay.
///
/// The answer is one line for each repair, for the log. A repair that git
/// refuses is a line too, with its cause: the others still run. The caller
/// holds the line of the workspace.
pub async fn repair_refs(
    tools: &Tools,
    folder: &Path,
    env: &Env,
    workspace_id: &str,
    rows: &[(u32, String)],
) -> Result<Vec<String>, EngineError> {
    let prefix = format!("refs/bastion/cp/{workspace_id}/");
    // Read whole: `run` keeps only the end of a long output.
    let listed = git_fed(
        tools,
        folder,
        env,
        &["for-each-ref", "--format=%(refname) %(objectname)", &prefix],
        &[],
    )
    .await?;
    let listed = String::from_utf8_lossy(&listed);
    let mut seen: HashSet<u32> = HashSet::new();
    let mut repairs = Vec::new();
    for line in listed.lines() {
        let Some((name, value)) = line.split_once(' ') else { continue };
        let rest = name.strip_prefix(&prefix).unwrap_or(name);
        // `parse` takes `+7` and `07`: only the name that the engine writes is ours.
        let Some(n) = rest.parse::<u32>().ok().filter(|n| name == ref_of(workspace_id, *n)) else {
            let index = rest.strip_prefix("index-").and_then(|k| k.parse::<u32>().ok());
            if index.is_some_and(|k| name == index_ref_of(workspace_id, k)) {
                continue;
            }
            // Not a name of the engine (`<n>/x` would stop checkpoint `n`).
            let done = git(tools, folder, env, &["update-ref", "--no-deref", "-d", name, value])
                .await
                .map(|_| format!("a ref that no checkpoint has, {name} at {value}: deleted"));
            repairs.push(done.unwrap_or_else(|error| format!("the ref {name} could not be deleted: {error}")));
            continue;
        };
        seen.insert(n);
        let done = match rows.iter().find(|(row_n, _)| *row_n == n) {
            Some((_, commit)) if commit == value => continue,
            Some((_, commit)) => git(tools, folder, env, &["update-ref", "--no-deref", name, commit])
                .await
                .map(|_| format!("the ref of checkpoint {n} was moved to {value}: set back to {commit}")),
            None => git(tools, folder, env, &["update-ref", "--no-deref", "-d", name, value])
                .await
                .map(|_| format!("a ref of checkpoint {n} with no row, at {value}: deleted")),
        };
        repairs.push(done.unwrap_or_else(|error| format!("the ref of checkpoint {n} could not be repaired: {error}")));
    }
    for (n, commit) in rows.iter().filter(|(n, _)| !seen.contains(n)) {
        let present = run(
            &tools.git,
            &["cat-file", "-e", &format!("{commit}^{{commit}}")],
            folder,
            env,
            TOOL_TIMEOUT,
        )
        .await;
        match present {
            Ok(present) if present.success() => {}
            Ok(_) => continue,
            Err(error) => {
                repairs.push(format!("the commit of checkpoint {n} could not be looked for: {error}"));
                continue;
            }
        }
        let zero = "0".repeat(commit.len());
        let done = git(
            tools,
            folder,
            env,
            &["update-ref", "--no-deref", &ref_of(workspace_id, *n), commit, &zero],
        )
        .await
        .map(|_| format!("the ref of checkpoint {n} was missing: made again at {commit}"));
        repairs.push(done.unwrap_or_else(|error| format!("the ref of checkpoint {n} could not be made again: {error}")));
    }
    Ok(repairs)
}

#[cfg(test)]
mod tests {
    use std::process::Command;

    use super::*;

    fn sha1_hex(bytes: &[u8]) -> String {
        let mut hasher = ObjectHasher::new(false);
        hasher.update(bytes);
        hasher.hex()
    }

    #[test]
    fn e62_sha1_gives_the_known_values() {
        assert_eq!(sha1_hex(b""), "da39a3ee5e6b4b0d3255bfef95601890afd80709");
        assert_eq!(sha1_hex(b"abc"), "a9993e364706816aba3e25717850c26c9cd0d89d");
        assert_eq!(
            sha1_hex(b"abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"),
            "84983e441c3bd26ebaae4aa1f95129e5e54670f1"
        );
        // The empty blob of git.
        assert_eq!(sha1_hex(b"blob 0\0"), "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391");
        // A long input, fed in odd pieces.
        let long = vec![b'a'; 1_000_000];
        let mut hasher = ObjectHasher::new(false);
        for piece in long.chunks(997) {
            hasher.update(piece);
        }
        assert_eq!(hasher.hex(), "34aa973cd4c4daa4f61eeb2bdbad27316534016f");
    }

    /// Fix wave "work", item 5: `ring` in the place of the hand-written
    /// SHA-1 gives git's IDs in both formats.
    #[test]
    fn fix_work_the_object_hasher_gives_the_ids_of_both_formats() {
        let mut sha256 = ObjectHasher::new(true);
        sha256.update(b"blob 0\0");
        assert_eq!(sha256.hex(), "473a0f4c3be8a93681a267e3b1e9a7dcda1185436fe141f7749120a303721813");
        assert_eq!(sha1_hex(b"blob 6\0hello\n"), "ce013625030ba8dba906f756967f9e9ca394464a");
    }

    #[test]
    fn e62_the_gitlinks_of_an_index_list_are_read_by_mode() {
        let listed = [
            &b"100644 aaaa 0\tsrc/a.txt"[..],
            b"160000 bbbb 0\tsub",
            b"160000 cccc 0\t*",
            b"100755 dddd 0\trun.sh",
            b"160000 eeee 0\t:x y",
            b"",
        ]
        .join(&0u8);
        let listed = listed.as_slice();
        assert_eq!(gitlinks(listed), [&b"sub"[..], b"*", b":x y"]);
        assert!(gitlinks(b"").is_empty());
    }

    #[test]
    fn e62_only_the_first_line_of_the_engine_names_a_checkpoint() {
        let commit = "tree t\nparent p\nauthor A\ncommitter C\n\nbastion checkpoint 3 turn_end\n\nbranch: x\n";
        assert!(is_checkpoint_message(commit, 3));
        assert!(!is_checkpoint_message(commit, 4));
        assert!(!is_checkpoint_message("tree t\n\nbastion checkpoint 3 \n", 3));
        assert!(!is_checkpoint_message(
            "tree t\n\nsomething else\nbastion checkpoint 3 turn_end\n",
            3
        ));
        assert!(!is_checkpoint_message("tree t\n", 3));
    }

    fn git_program() -> PathBuf {
        ["/usr/bin/git", "/opt/homebrew/bin/git", "/usr/local/bin/git"]
            .iter()
            .map(PathBuf::from)
            .find(|path| path.is_file())
            .expect("git is installed")
    }

    fn env() -> Vec<(String, String)> {
        [("GIT_CONFIG_GLOBAL", "/dev/null"), ("GIT_CONFIG_NOSYSTEM", "1")]
            .into_iter()
            .map(|(key, value)| (key.to_string(), value.to_string()))
            .collect()
    }

    fn git_bytes(folder: &Path, args: &[&OsStr]) -> Vec<u8> {
        let output = Command::new(git_program())
            .args(args)
            .current_dir(folder)
            .envs(env())
            .output()
            .expect("git runs");
        assert!(output.status.success(), "git {args:?}: {}", String::from_utf8_lossy(&output.stderr));
        output.stdout
    }

    // Review finding 4. A Mac takes no name that is not UTF-8 on its disk,
    // but an index takes one: the marks of such a name and of its
    // neighbour are both cleared, the name passed to git as its bytes.
    #[tokio::test]
    async fn lead_a_marked_name_that_is_not_utf8_is_cleared_with_its_neighbour() {
        let dir = tempfile::tempdir().expect("temp dir");
        let folder = dir.path();
        git_bytes(folder, &[OsStr::new("init"), OsStr::new("-q")]);
        std::fs::write(folder.join("plain.txt"), "x\n").expect("write");
        let blob = git_bytes(folder, &[OsStr::new("hash-object"), OsStr::new("-w"), OsStr::new("plain.txt")]);
        let blob = String::from_utf8(blob).expect("hex");
        let odd = OsStr::from_bytes(b"caf\xe9.txt");
        for name in [odd, OsStr::new("plain.txt")] {
            let add = ["update-index", "--add", "--cacheinfo", "100644", blob.trim()].map(OsStr::new);
            git_bytes(folder, &[&add[..], &[name]].concat());
        }
        for mark in ["--skip-worktree", "--assume-unchanged"] {
            git_bytes(
                folder,
                &[OsStr::new("update-index"), OsStr::new(mark), odd, OsStr::new("plain.txt")],
            );
        }
        let listed = || git_bytes(folder, &[OsStr::new("ls-files"), OsStr::new("-v"), OsStr::new("-z")]);
        assert_eq!(listed(), b"s caf\xe9.txt\0s plain.txt\0", "both marks on both");

        let tools = Tools {
            git: git_program(),
            gh: PathBuf::from("/no/such/gh"),
        };
        clear_marks(&tools, folder, &env(), &[b"caf\xe9.txt", b"plain.txt"])
            .await
            .expect("the marks are cleared");
        assert_eq!(listed(), b"H caf\xe9.txt\0H plain.txt\0");
    }

    // Shared change S8 (CONTRACTS-8.md 7.3 step 3): the two checkpoint kinds
    // of a move read the files that the owner marked `--skip-worktree` or
    // `--assume-unchanged`, as `BEFORE_ARCHIVE` does, and the marks of the
    // owner's index stay. A kind of a turn does not read them.
    #[tokio::test]
    async fn s8_move_kinds_keep_flags() {
        let dir = tempfile::tempdir().expect("temp dir");
        let folder = &std::fs::canonicalize(dir.path()).expect("resolve");
        let git = |args: &[&str]| {
            let args: Vec<&OsStr> = args.iter().map(OsStr::new).collect();
            String::from_utf8(git_bytes(folder, &args)).expect("utf-8")
        };
        let names = ["skipped.txt", "assumed.txt"];
        git(&["init", "-q", "-b", "main"]);
        for name in names {
            std::fs::write(folder.join(name), "before\n").expect("write");
        }
        git(&["add", "."]);
        let identity = ["-c", "user.name=Test", "-c", "user.email=test@example.com"];
        git(&[&identity[..], &["commit", "-q", "-m", "files"]].concat());
        git(&["update-index", "--skip-worktree", "skipped.txt"]);
        git(&["update-index", "--assume-unchanged", "assumed.txt"]);
        for name in names {
            std::fs::write(folder.join(name), "after!\n").expect("write");
        }
        let marks = git(&["ls-files", "-v"]);
        assert_eq!(marks, "h assumed.txt\nS skipped.txt\n");

        let tools = Tools {
            git: git_program(),
            gh: PathBuf::from("/no/such/gh"),
        };
        let kinds = [
            (pb::CheckpointKind::BeforeMove, "after!\n"),
            (pb::CheckpointKind::BeforeMoveIn, "after!\n"),
            (pb::CheckpointKind::TurnEnd, "before\n"),
        ];
        for (n, (kind, bytes)) in kinds.into_iter().enumerate() {
            // A workspace of its own for each, so no checkpoint stands for another.
            let workspace_id = format!("22222222-2222-4222-8222-22222222222{n}");
            let taken = take(&tools, folder, &env(), &workspace_id, kind, "", 0)
                .await
                .expect("the checkpoint");
            assert!(taken.made, "{kind:?}");
            for name in names {
                assert_eq!(git(&["show", &format!("{}:{name}", taken.commit_id)]), bytes, "{kind:?} {name}");
            }
            assert_eq!(git(&["ls-files", "-v"]), marks, "{kind:?}: the marks of the owner stay");
        }
    }

    // A restore replaces a marked file with the checkpoint's bytes, so the
    // `BEFORE_RESTORE` checkpoint must hold the owner's edit of it.
    #[tokio::test]
    async fn bug_restore_loses_edit_of_marked_file() {
        let dir = tempfile::tempdir().expect("temp dir");
        let folder = &std::fs::canonicalize(dir.path()).expect("resolve");
        let git = |args: &[&str]| {
            let args: Vec<&OsStr> = args.iter().map(OsStr::new).collect();
            String::from_utf8(git_bytes(folder, &args)).expect("utf-8")
        };
        let names = ["skipped.txt", "assumed.txt"];
        git(&["init", "-q", "-b", "main"]);
        for name in names {
            std::fs::write(folder.join(name), "before\n").expect("write");
        }
        git(&["add", "."]);
        git(&[
            "-c",
            "user.name=Test",
            "-c",
            "user.email=test@example.com",
            "commit",
            "-q",
            "-m",
            "files",
        ]);
        git(&["update-index", "--skip-worktree", "skipped.txt"]);
        git(&["update-index", "--assume-unchanged", "assumed.txt"]);
        for name in names {
            std::fs::write(folder.join(name), "after!\n").expect("write");
        }
        let workspace_id = "44444444-4444-4444-8444-444444444444";
        let tools = git_tools();
        take(&tools, folder, &env(), workspace_id, pb::CheckpointKind::TurnEnd, "", 0)
            .await
            .expect("the checkpoint");
        let saved = restore(&tools, folder, &env(), workspace_id, 1, 1).await.expect("the restore");
        for name in names {
            assert_eq!(git(&["show", &format!("{}:{name}", saved.commit_id)]), "after!\n", "{name}");
        }
    }

    /// A repo with one commit on `main` and the checkpoint ref `<ws>/2`
    /// made symbolic to `refs/heads/main`, as any agent can make it.
    fn repo_with_a_symbolic_checkpoint_ref(folder: &Path, workspace_id: &str) -> (impl Fn(&[&str]) -> String, String) {
        let folder = folder.to_path_buf();
        let git = move |args: &[&str]| {
            let args: Vec<&OsStr> = args.iter().map(OsStr::new).collect();
            String::from_utf8(git_bytes(&folder, &args)).expect("utf-8")
        };
        git(&["init", "-q", "-b", "main"]);
        git(&[
            "-c",
            "user.name=T",
            "-c",
            "user.email=t@example.com",
            "commit",
            "-q",
            "--allow-empty",
            "-m",
            "one",
        ]);
        let main = git(&["rev-parse", "refs/heads/main"]).trim().to_string();
        git(&["symbolic-ref", &format!("refs/bastion/cp/{workspace_id}/2"), "refs/heads/main"]);
        (git, main)
    }

    fn git_tools() -> Tools {
        Tools {
            git: git_program(),
            gh: PathBuf::from("/no/such/gh"),
        }
    }

    // `verify` reads the whole commit: a long skipped list must not cut off
    // the line that names the checkpoint.
    #[tokio::test]
    async fn bug_verify_reads_only_the_tail_of_a_long_commit() {
        let dir = tempfile::tempdir().expect("temp dir");
        let folder = dir.path();
        let git = |args: &[&str]| {
            let args: Vec<&OsStr> = args.iter().map(OsStr::new).collect();
            String::from_utf8(git_bytes(folder, &args)).expect("utf-8")
        };
        git(&["init", "-q", "-b", "main"]);
        let tree = git(&["hash-object", "-t", "tree", "-w", "/dev/null"]);
        let message = format!(
            "bastion checkpoint 1 turn_end\n\nbranch: main\nturn: \nskipped: {}",
            "x".repeat(70_000)
        );
        let ident = ["-c", "user.name=T", "-c", "user.email=t@example.com"];
        let commit = git(&[&ident[..], &["commit-tree", tree.trim(), "-m", &message]].concat());
        verify(&git_tools(), folder, &env(), 1, commit.trim())
            .await
            .expect("a checkpoint commit");
    }

    // A loose file with bad content below the ref name is a broken ref that
    // git lists nowhere, and it must not stop the checkpoint.
    #[tokio::test]
    async fn bug_broken_loose_ref_below_a_checkpoint_ref_stops_it() {
        let dir = tempfile::tempdir().expect("temp dir");
        let workspace_id = "55555555-5555-4555-8555-555555555555";
        let (git, main) = repo_with_a_symbolic_checkpoint_ref(dir.path(), workspace_id);
        git(&["symbolic-ref", "--delete", &format!("refs/bastion/cp/{workspace_id}/2")]);
        let broken = dir.path().join(format!(".git/refs/bastion/cp/{workspace_id}/1"));
        std::fs::create_dir_all(&broken).expect("folder");
        std::fs::write(broken.join("x"), "garbage\n").expect("write");
        let taken = take_after(
            &git_tools(),
            dir.path(),
            &env(),
            workspace_id,
            pb::CheckpointKind::TurnEnd,
            "",
            None,
        )
        .await
        .expect("the checkpoint");
        assert_eq!(taken.n, 1);
        assert_eq!(
            git(&["rev-parse", &format!("refs/bastion/cp/{workspace_id}/1")]).trim(),
            taken.commit_id
        );
        assert_eq!(git(&["rev-parse", "refs/heads/main"]).trim(), main);
    }

    // A link at a parent of the ref name is removed itself: the folder it
    // points at, outside the repository, is never entered.
    #[tokio::test]
    async fn bug_broken_loose_ref_pass_never_follows_a_link_at_a_parent() {
        let dir = tempfile::tempdir().expect("temp dir");
        let workspace_id = "66666666-6666-4666-8666-666666666666";
        let (git, _main) = repo_with_a_symbolic_checkpoint_ref(dir.path(), workspace_id);
        git(&["symbolic-ref", "--delete", &format!("refs/bastion/cp/{workspace_id}/2")]);
        let outside = tempfile::tempdir().expect("temp dir");
        std::fs::create_dir_all(outside.path().join("1")).expect("folder");
        std::fs::write(outside.path().join("1/keep"), "mine\n").expect("write");
        let parent = dir.path().join(format!(".git/refs/bastion/cp/{workspace_id}"));
        std::fs::create_dir_all(parent.parent().expect("parent")).expect("folder");
        std::os::unix::fs::symlink(outside.path(), &parent).expect("link");
        let taken = take_after(
            &git_tools(),
            dir.path(),
            &env(),
            workspace_id,
            pb::CheckpointKind::TurnEnd,
            "",
            None,
        )
        .await
        .expect("the checkpoint");
        assert_eq!(taken.n, 1);
        assert_eq!(std::fs::read_to_string(outside.path().join("1/keep")).expect("kept"), "mine\n");
    }

    /// The lead's finding 1: a symbolic checkpoint ref is removed itself;
    /// the branch it points at stays. The old `update-ref --stdin` deleted
    /// `main`.
    #[tokio::test]
    async fn fix_agents_engine_removing_the_refs_never_follows_a_symbolic_ref() {
        let dir = tempfile::tempdir().expect("temp dir");
        let workspace_id = "33333333-3333-4333-8333-333333333333";
        let (git, main) = repo_with_a_symbolic_checkpoint_ref(dir.path(), workspace_id);
        remove_refs(&git_tools(), dir.path(), &env(), workspace_id).await.expect("removed");
        assert_eq!(
            git(&["for-each-ref", "--format=%(refname) %(objectname)"]),
            format!("refs/heads/main {main}\n")
        );
    }

    /// The same for the repair of the refs: a symbolic ref that is not a
    /// checkpoint of a row is deleted itself, and one of a row is set back
    /// itself, never the branch it points at.
    #[tokio::test]
    async fn fix_agents_engine_the_repair_of_the_refs_never_follows_a_symbolic_ref() {
        let dir = tempfile::tempdir().expect("temp dir");
        let workspace_id = "33333333-3333-4333-8333-333333333333";
        let (git, main) = repo_with_a_symbolic_checkpoint_ref(dir.path(), workspace_id);
        repair_refs(&git_tools(), dir.path(), &env(), workspace_id, &[])
            .await
            .expect("repaired");
        assert_eq!(
            git(&["for-each-ref", "--format=%(refname) %(objectname)"]),
            format!("refs/heads/main {main}\n")
        );

        let other = git(&[
            "-c",
            "user.name=T",
            "-c",
            "user.email=t@example.com",
            "commit-tree",
            "-m",
            "two",
            &format!("{main}^{{tree}}"),
        ]);
        let other = other.trim().to_string();
        git(&["symbolic-ref", &format!("refs/bastion/cp/{workspace_id}/2"), "refs/heads/main"]);
        repair_refs(&git_tools(), dir.path(), &env(), workspace_id, &[(2, other.clone())])
            .await
            .expect("repaired");
        assert_eq!(git(&["rev-parse", "refs/heads/main"]).trim(), main, "the branch stays");
        assert_eq!(git(&["rev-parse", &format!("refs/bastion/cp/{workspace_id}/2")]).trim(), other);
    }
}
