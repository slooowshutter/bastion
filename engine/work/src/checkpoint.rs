//! Card E38 (lead). Checkpoints of a workspace: a commit that no branch
//! points at, under `refs/pitwall/cp/<workspace_id>/<n>` (ARCHITECTURE.md
//! section 22.4, CONTRACTS-3.md section 10). This file is the git part. The
//! caller keeps the rows of the store, and lets one checkpoint or restore
//! of a workspace run at a time.

use std::collections::HashSet;
use std::ffi::OsStr;
use std::os::unix::ffi::OsStrExt;
use std::path::{Path, PathBuf};
use std::process::Stdio;

use pitwall_core::EngineError;
use pitwall_core::limits::{CHECKPOINT_FILE_MAX_BYTES, CHECKPOINT_SKIPPED_MAX, TOOL_TIMEOUT};
use pitwall_protocol::ids::new_id;
use pitwall_protocol::pb;
use pitwall_protocol::pb::ErrorCode;

use crate::git::Env;
use crate::tools::{ToolRun, Tools, run, run_to_file};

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
    format!("refs/pitwall/cp/{workspace_id}/{n}")
}

fn index_ref_of(workspace_id: &str, n: u32) -> String {
    format!("refs/pitwall/cp/{workspace_id}/index-{n}")
}

/// One git command in the worktree. Status not 0 is `TOOL_FAILED`.
async fn git(tools: &Tools, worktree: &Path, env: &Env, args: &[&str]) -> Result<String, EngineError> {
    let what = format!("git {}", args.first().copied().unwrap_or(""));
    Ok(run(&tools.git, args, worktree, env, TOOL_TIMEOUT)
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
    use tokio::io::AsyncWriteExt;
    let what = format!("git {}", args.first().copied().unwrap_or(""));
    let mut child = tokio::process::Command::new(&tools.git)
        .args(args)
        .current_dir(worktree)
        .envs(env.iter().map(|(key, value)| (key.as_str(), value.as_str())))
        .env("GIT_TERMINAL_PROMPT", "0")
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

/// The highest checkpoint number that has a ref. 0: none.
async fn highest_ref(tools: &Tools, worktree: &Path, env: &Env, workspace_id: &str) -> Result<u32, EngineError> {
    let prefix = format!("refs/pitwall/cp/{workspace_id}/");
    let refs = git(tools, worktree, env, &["for-each-ref", "--format=%(refname)", &prefix]).await?;
    Ok(refs
        .lines()
        .filter_map(|name| name.strip_prefix(&prefix)?.parse::<u32>().ok())
        .max()
        .unwrap_or(0))
}

/// The files of the temp folder of one checkpoint. Removed at the drop, in
/// every case.
struct Scratch {
    index: PathBuf,
    list: PathBuf,
    keep: PathBuf,
}

/// The name starts of the files of a `Scratch`.
const SCRATCH: [&str; 3] = ["pitwall-index-", "pitwall-list-", "pitwall-keep-"];

/// Removes the scratch files that an engine left in the git folder when it
/// was killed in a checkpoint. The caller holds the line of the workspace,
/// so none of them is in use.
fn sweep(git_dir: &Path) {
    let Ok(entries) = std::fs::read_dir(git_dir) else { return };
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

impl Scratch {
    fn new(git_dir: &Path) -> Scratch {
        let id = new_id();
        Scratch {
            index: git_dir.join(format!("pitwall-index-{id}")),
            list: git_dir.join(format!("pitwall-list-{id}")),
            keep: git_dir.join(format!("pitwall-keep-{id}")),
        }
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
/// also the owner's index must equal the one kept beside it, if one is
/// (`keep_index`).
///
/// A folder that is a git repository of its own with no commit yet cannot
/// be a link entry: it is in `skipped`, with the size 0.
pub async fn take(
    tools: &Tools,
    worktree: &Path,
    env: &Env,
    workspace_id: &str,
    kind: pb::CheckpointKind,
    turn_id: &str,
    known_n: u32,
) -> Result<Taken, EngineError> {
    Ok(take_all(tools, worktree, env, workspace_id, kind, turn_id, known_n).await?.0)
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
    let now = tree_now(tools, worktree, env, false).await?;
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
    let now = tree_now(tools, worktree, env, true).await?;
    Ok((now.tree, now.left_out))
}

/// `HEAD` of the worktree at the moment of checkpoint `n`: the first
/// parent of its commit. `None`: no such checkpoint. `folder` is any
/// folder of the project.
pub async fn head_of(tools: &Tools, folder: &Path, env: &Env, workspace_id: &str, n: u32) -> Result<Option<String>, EngineError> {
    commit_of(tools, folder, env, &format!("{}^1", ref_of(workspace_id, n))).await
}

/// The files of checkpoint `n` into a worktree that was made new on the
/// branch of the workspace, for the restore of an archive (CONTRACTS-6.md
/// 7.5 step 3). The last two commands of a restore (CONTRACTS-3.md 10.7):
/// the first of the three makes the index the present state, and the index
/// of a new worktree is that already. After it the branch and the index
/// are at the `HEAD` that `n` recorded, and the files are those of the
/// checkpoint: the work is back as work that is not committed and not
/// staged. It can run a second time.
///
/// `NOT_FOUND`: no such checkpoint.
pub async fn checkout(tools: &Tools, worktree: &Path, env: &Env, workspace_id: &str, n: u32) -> Result<(), EngineError> {
    let commit = commit_of(tools, worktree, env, &ref_of(workspace_id, n))
        .await?
        .ok_or_else(|| failed(ErrorCode::NotFound, format!("no checkpoint {n}")))?;
    let head_then = commit_of(tools, worktree, env, &format!("{commit}^1"))
        .await?
        .ok_or_else(|| EngineError::internal("a checkpoint", "it has no parent"))?;
    let both = async {
        git(tools, worktree, env, &["read-tree", "--reset", "-u", &format!("{commit}^{{tree}}")]).await?;
        git(tools, worktree, env, &["reset", "-q", &head_then]).await
    };
    if let Err(first) = both.await {
        if let Err(error) = git(tools, worktree, env, &["read-tree", "HEAD"]).await {
            tracing::warn!(%error, "the index could not be put back after a restore of an archive that failed");
        }
        return Err(first);
    }
    Ok(())
}

/// Removes every checkpoint ref of a workspace (`refs/pitwall/cp/<id>/*`),
/// for `delete_workspace` (CONTRACTS-6.md 7.6). `main` is the main folder
/// of the project. No ref there is no error. The commits go at the next
/// `git gc` of the owner. No other ref is touched.
pub async fn remove_refs(tools: &Tools, main: &Path, env: &Env, workspace_id: &str) -> Result<(), EngineError> {
    let prefix = format!("refs/pitwall/cp/{workspace_id}/");
    let refs = git(tools, main, env, &["for-each-ref", "--format=%(refname)", &prefix]).await?;
    for name in refs.lines().filter(|name| name.starts_with(&prefix)) {
        git(tools, main, env, &["update-ref", "-d", name]).await?;
    }
    Ok(())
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

/// The tree of the worktree as it is now, written with an index of its
/// own. `take_all` and `worktree_tree` share it.
///
/// `whole`: for an archive, whose worktree goes after it. A file that the
/// owner marked `--skip-worktree` or `--assume-unchanged` is then read as
/// every other file: the mark is cleared in the index of this tree only.
async fn tree_now(tools: &Tools, worktree: &Path, env: &Env, whole: bool) -> Result<TreeNow, EngineError> {
    let head_id = commit_of(tools, worktree, env, "HEAD")
        .await?
        .ok_or_else(|| failed(ErrorCode::FailedPrecondition, "the workspace has no commit yet"))?;
    let git_dir = PathBuf::from(git(tools, worktree, env, &["rev-parse", "--absolute-git-dir"]).await?);
    sweep(&git_dir);
    let scratch = Scratch::new(&git_dir);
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
    if whole {
        unmark(tools, worktree, &own, &scratch.list).await?;
    }
    git(tools, worktree, &own, &["add", "-u"]).await?;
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

/// Clears `--skip-worktree` and `--assume-unchanged` in the index that
/// `own` names (never the owner's), for each marked path that is on the
/// disk: `add -u` then reads the file. `list` is a scratch file.
async fn unmark(tools: &Tools, worktree: &Path, own: &Env, list: &Path) -> Result<(), EngineError> {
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
        .filter(|path| std::fs::symlink_metadata(worktree.join(OsStr::from_bytes(path))).is_ok())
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
/// `refs/pitwall/cp/<workspace_id>/index-<n>`, beside checkpoint `n`: a
/// commit whose tree is the index. Work comes back unstaged after an
/// archive (CONTRACTS-6.md 7.5), but the bytes that only the index held
/// (a staged version that was edited again, a staged file that was removed
/// from the folder) stay in the repository until the workspace is deleted.
/// The owner's index is read through a copy, and never written. A ref that
/// is there stays, and is never replaced: when it holds another index than
/// the one of now, that is an error, and nothing is kept (`take` gives an
/// archive a new number in that case).
///
/// An error of any step is returned: the caller removes nothing then. An
/// index with a conflict in it has no tree, so it is such an error.
pub async fn keep_index(tools: &Tools, worktree: &Path, env: &Env, workspace_id: &str, n: u32) -> Result<(), EngineError> {
    // No index: nothing is staged.
    let Some(tree) = index_tree(tools, worktree, env).await? else {
        return Ok(());
    };
    let name = index_ref_of(workspace_id, n);
    if let Some(kept) = commit_of(tools, worktree, env, &name).await? {
        if git(tools, worktree, env, &["rev-parse", &format!("{kept}^{{tree}}")]).await? == tree {
            return Ok(());
        }
        return Err(EngineError::internal(
            "the index of the owner",
            format!("it changed since it was kept beside checkpoint {n}"),
        ));
    }
    let head = git(tools, worktree, env, &["rev-parse", "HEAD"]).await?;
    let mut author: Vec<(String, String)> = env.to_vec();
    for key in ["GIT_AUTHOR_NAME", "GIT_COMMITTER_NAME"] {
        author.push((key.to_string(), "Pitwall".to_string()));
    }
    for key in ["GIT_AUTHOR_EMAIL", "GIT_COMMITTER_EMAIL"] {
        author.push((key.to_string(), "pitwall@localhost".to_string()));
    }
    let message = format!("pitwall index of checkpoint {n}");
    let commit = git(
        tools,
        worktree,
        &author,
        &["-c", "commit.gpgsign=false", "commit-tree", &tree, "-p", &head, "-m", &message],
    )
    .await?;
    // The old value of all zeros: the ref must be new.
    let zero = "0".repeat(commit.len());
    git(tools, worktree, env, &["update-ref", &name, &commit, &zero]).await?;
    Ok(())
}

/// The tree of what the owner's index holds now, written through a copy
/// of it: the owner's index is never written. `None`: no index, so nothing
/// is staged.
async fn index_tree(tools: &Tools, worktree: &Path, env: &Env) -> Result<Option<String>, EngineError> {
    let git_dir = PathBuf::from(git(tools, worktree, env, &["rev-parse", "--absolute-git-dir"]).await?);
    let scratch = Scratch::new(&git_dir);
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
    let kept = git(tools, worktree, env, &["rev-parse", &format!("{kept}^{{tree}}")]).await?;
    Ok(index_tree(tools, worktree, env).await?.is_none_or(|now| now == kept))
}

/// `take`, and the path of every entry that was left out, as git printed
/// it: `Taken.skipped` holds at most `CHECKPOINT_SKIPPED_MAX` of them.
async fn take_all(
    tools: &Tools,
    worktree: &Path,
    env: &Env,
    workspace_id: &str,
    kind: pb::CheckpointKind,
    turn_id: &str,
    known_n: u32,
) -> Result<(Taken, Vec<Vec<u8>>), EngineError> {
    let TreeNow {
        head_id,
        tree,
        skipped,
        left_out,
    } = tree_now(tools, worktree, env, kind == pb::CheckpointKind::BeforeArchive).await?;
    let branch = run(&tools.git, &["symbolic-ref", "--short", "-q", "HEAD"], worktree, env, TOOL_TIMEOUT)
        .await?
        .stdout
        .trim()
        .to_string();

    let before = highest_ref(tools, worktree, env, workspace_id).await?;
    let before_commit = match before {
        0 => None,
        n => commit_of(tools, worktree, env, &ref_of(workspace_id, n)).await?,
    };
    if let Some(commit) = &before_commit {
        let same_tree = git(tools, worktree, env, &["rev-parse", &format!("{commit}^{{tree}}")]).await? == tree;
        let same_head = commit_of(tools, worktree, env, &format!("{commit}^1")).await?.as_deref() == Some(&head_id);
        // An archive keeps the owner's index beside its checkpoint, and a
        // kept index is never replaced: another staged version needs a
        // number of its own, or no ref would hold it (review finding 1).
        let archive = kind == pb::CheckpointKind::BeforeArchive;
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

    let n = before.max(known_n) + 1;
    let skipped_json = serde_json::to_string(&skipped.iter().map(|s| (&s.path, s.bytes)).collect::<Vec<_>>())
        .map_err(|error| EngineError::internal("the skipped list", error))?;
    let message = format!(
        "pitwall checkpoint {n} {}\n\nbranch: {branch}\nturn: {turn_id}\nskipped: {skipped_json}",
        kind.as_str_name().trim_start_matches("CHECKPOINT_KIND_").to_lowercase()
    );
    let mut args = vec!["-c", "commit.gpgsign=false", "commit-tree", &tree, "-p", &head_id];
    if let Some(commit) = &before_commit {
        args.extend(["-p", commit]);
    }
    args.extend(["-m", &message]);
    let mut author: Vec<(String, String)> = env.to_vec();
    for key in ["GIT_AUTHOR_NAME", "GIT_COMMITTER_NAME"] {
        author.push((key.to_string(), "Pitwall".to_string()));
    }
    for key in ["GIT_AUTHOR_EMAIL", "GIT_COMMITTER_EMAIL"] {
        author.push((key.to_string(), "pitwall@localhost".to_string()));
    }
    let commit_id = git(tools, worktree, &author, &args).await?;
    // The old value of all zeros: the ref must be new.
    let zero = "0".repeat(commit_id.len());
    git(tools, worktree, env, &["update-ref", &ref_of(workspace_id, n), &commit_id, &zero]).await?;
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
    let git_dir = PathBuf::from(git(tools, worktree, env, &["rev-parse", "--absolute-git-dir"]).await?);
    let scratch = Scratch::new(&git_dir);
    run_to_file(
        &tools.git,
        &["ls-tree", "-r", "-z", "--name-only", commit],
        worktree,
        env,
        TOOL_TIMEOUT,
        &scratch.list,
    )
    .await?
    .ok("git ls-tree")?;
    let listed = tokio::fs::read(&scratch.list)
        .await
        .map_err(|error| EngineError::internal("the list of files of a checkpoint", error))?;
    let files: HashSet<&[u8]> = listed.split(|byte| *byte == 0).collect();
    let held = left_out.iter().find(|path| match path.strip_suffix(b"/") {
        // A repository of its own: the checkpoint has it as a link entry,
        // or it has files below that path.
        Some(folder) => files.contains(folder) || files.iter().any(|file| file.starts_with(path)),
        None => files.contains(path.as_slice()),
    });
    Ok(held.map(|path| String::from_utf8_lossy(path).into_owned()))
}

/// Puts the files and the branch back to checkpoint `n`. First it takes a
/// `BEFORE_RESTORE` checkpoint of the present state, which is the answer: a
/// restore to that one undoes this restore.
///
/// After it: the branch is at the `HEAD` that `n` recorded, the index is
/// the tree of that `HEAD`, and the files are those of the checkpoint. A
/// file that the present state holds and `n` does not is removed. Ignored
/// files and skipped files are not touched.
///
/// `NOT_FOUND`: no such checkpoint. `FAILED_PRECONDITION`: `HEAD` does not
/// name the branch that the checkpoint recorded, or the checkpoint holds a
/// file that is now too big for a checkpoint (the restore would replace it,
/// and `BEFORE_RESTORE` has no copy). Then no file changed.
///
/// When a step after the first one fails, the index goes back to the tree
/// of `HEAD`, so that the owner does not find every file staged.
pub async fn restore(tools: &Tools, worktree: &Path, env: &Env, workspace_id: &str, n: u32, known_n: u32) -> Result<Taken, EngineError> {
    let commit = commit_of(tools, worktree, env, &ref_of(workspace_id, n))
        .await?
        .ok_or_else(|| failed(ErrorCode::NotFound, format!("no checkpoint {n}")))?;
    let head_then = commit_of(tools, worktree, env, &format!("{commit}^1"))
        .await?
        .ok_or_else(|| EngineError::internal("a checkpoint", "it has no parent"))?;
    let body = git(tools, worktree, env, &["log", "-1", "--format=%B", &commit]).await?;
    let branch_then = body.lines().find_map(|line| line.strip_prefix("branch: ")).unwrap_or("").trim();
    let (saved, left_out) = take_all(tools, worktree, env, workspace_id, pb::CheckpointKind::BeforeRestore, "", known_n).await?;
    if saved.branch != branch_then {
        return Err(failed(
            ErrorCode::FailedPrecondition,
            format!(
                "the checkpoint is of the branch \"{branch_then}\" and the workspace is on \"{}\"",
                saved.branch
            ),
        ));
    }
    if let Some(path) = held_by(tools, worktree, env, &commit, &left_out).await? {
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
    let rest = async {
        // 2. The files become the tree of the checkpoint.
        git(tools, worktree, env, &["read-tree", "--reset", "-u", &format!("{commit}^{{tree}}")]).await?;
        // 3. The branch and the index go to the `HEAD` of then. The files stay.
        git(tools, worktree, env, &["reset", "-q", &head_then]).await
    };
    if let Err(first) = rest.await {
        // The index is the present state with every file staged. That is
        // not what the owner had: back to the tree of `HEAD`.
        if let Err(error) = git(tools, worktree, env, &["read-tree", "HEAD"]).await {
            tracing::warn!(%error, "the index could not be put back after a restore that failed");
        }
        return Err(first);
    }
    Ok(saved)
}

#[cfg(test)]
mod tests {
    use std::process::Command;

    use super::*;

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
}
