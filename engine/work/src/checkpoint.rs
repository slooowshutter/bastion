//! Card E38 (lead). Checkpoints of a workspace: a commit that no branch
//! points at, under `refs/pitwall/cp/<workspace_id>/<n>` (ARCHITECTURE.md
//! section 22.4, CONTRACTS-3.md section 10). This file is the git part. The
//! caller keeps the rows of the store, and lets one checkpoint or restore
//! of a workspace run at a time.

use std::path::{Path, PathBuf};

use pitwall_core::EngineError;
use pitwall_core::limits::{CHECKPOINT_FILE_MAX_BYTES, CHECKPOINT_SKIPPED_MAX, TOOL_TIMEOUT};
use pitwall_protocol::ids::new_id;
use pitwall_protocol::pb;
use pitwall_protocol::pb::ErrorCode;

use crate::git::Env;
use crate::tools::{Tools, run, run_to_file};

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
/// made, and the answer is that one with `made` false.
pub async fn take(
    tools: &Tools,
    worktree: &Path,
    env: &Env,
    workspace_id: &str,
    kind: pb::CheckpointKind,
    turn_id: &str,
    known_n: u32,
) -> Result<Taken, EngineError> {
    let head_id = commit_of(tools, worktree, env, "HEAD")
        .await?
        .ok_or_else(|| failed(ErrorCode::FailedPrecondition, "the workspace has no commit yet"))?;
    let branch = run(&tools.git, &["symbolic-ref", "--short", "-q", "HEAD"], worktree, env, TOOL_TIMEOUT)
        .await?
        .stdout
        .trim()
        .to_string();
    let git_dir = PathBuf::from(git(tools, worktree, env, &["rev-parse", "--absolute-git-dir"]).await?);
    let scratch = Scratch::new(&git_dir);

    // Everything below works on an index of its own.
    let mut own: Vec<(String, String)> = env.to_vec();
    own.push(("GIT_INDEX_FILE".to_string(), scratch.index.to_string_lossy().into_owned()));
    git(tools, worktree, &own, &["read-tree", "HEAD"]).await?;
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
    let (mut keep, mut skipped, mut more) = (Vec::new(), Vec::new(), 0u64);
    for path in listed.split(|byte| *byte == 0).filter(|path| !path.is_empty()) {
        let text = String::from_utf8_lossy(path);
        // A file that went away since the list is not an error.
        let Ok(meta) = std::fs::symlink_metadata(worktree.join(text.as_ref())) else {
            continue;
        };
        if meta.len() > CHECKPOINT_FILE_MAX_BYTES {
            if skipped.len() < CHECKPOINT_SKIPPED_MAX {
                skipped.push(pb::SkippedFile {
                    path: text.into_owned(),
                    bytes: meta.len(),
                });
            } else {
                more += 1;
            }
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

    let before = highest_ref(tools, worktree, env, workspace_id).await?;
    let before_commit = match before {
        0 => None,
        n => commit_of(tools, worktree, env, &ref_of(workspace_id, n)).await?,
    };
    if let Some(commit) = &before_commit {
        let same_tree = git(tools, worktree, env, &["rev-parse", &format!("{commit}^{{tree}}")]).await? == tree;
        let same_head = commit_of(tools, worktree, env, &format!("{commit}^1")).await?.as_deref() == Some(&head_id);
        if same_tree && same_head {
            return Ok(Taken {
                n: before,
                commit_id: commit.clone(),
                head_id,
                branch,
                skipped,
                made: false,
            });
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
    Ok(Taken {
        n,
        commit_id,
        head_id,
        branch,
        skipped,
        made: true,
    })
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
/// name the branch that the checkpoint recorded.
pub async fn restore(tools: &Tools, worktree: &Path, env: &Env, workspace_id: &str, n: u32, known_n: u32) -> Result<Taken, EngineError> {
    let commit = commit_of(tools, worktree, env, &ref_of(workspace_id, n))
        .await?
        .ok_or_else(|| failed(ErrorCode::NotFound, format!("no checkpoint {n}")))?;
    let head_then = commit_of(tools, worktree, env, &format!("{commit}^1"))
        .await?
        .ok_or_else(|| EngineError::internal("a checkpoint", "it has no parent"))?;
    let body = git(tools, worktree, env, &["log", "-1", "--format=%B", &commit]).await?;
    let branch_then = body.lines().find_map(|line| line.strip_prefix("branch: ")).unwrap_or("").trim();
    let saved = take(tools, worktree, env, workspace_id, pb::CheckpointKind::BeforeRestore, "", known_n).await?;
    if saved.branch != branch_then {
        return Err(failed(
            ErrorCode::FailedPrecondition,
            format!(
                "the checkpoint is of the branch \"{branch_then}\" and the workspace is on \"{}\"",
                saved.branch
            ),
        ));
    }
    // 1. The index becomes the present state, untracked files included, so
    //    that git knows every file that it may have to remove.
    git(tools, worktree, env, &["read-tree", &format!("{}^{{tree}}", saved.commit_id)]).await?;
    // 2. The files become the tree of the checkpoint.
    git(tools, worktree, env, &["read-tree", "--reset", "-u", &format!("{commit}^{{tree}}")]).await?;
    // 3. The branch and the index go to the `HEAD` of then. The files stay.
    git(tools, worktree, env, &["reset", "-q", &head_then]).await?;
    Ok(saved)
}
