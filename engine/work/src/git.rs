//! Card E23. What the engine asks of `git` (CONTRACTS-2.md sections 3.2,
//! 6.1 to 6.5 and 9). Every function runs `tools.git` through
//! `crate::tools::run` with `TOOL_TIMEOUT` and the given environment, and
//! turns a status that is not 0 into `TOOL_FAILED`, unless its comment
//! says what else the status means.

use std::collections::BTreeSet;
use std::path::{Path, PathBuf};

use pitwall_core::EngineError;
use pitwall_core::limits::TOOL_TIMEOUT;
use pitwall_protocol::ids::new_id;
use pitwall_protocol::pb;

use crate::tools::{Tools, run, run_to_file};

/// The environment of a tool run: pairs of a name and a value.
pub type Env = [(String, String)];

/// `Git` when `folder` holds an entry `.git` (a folder or a file), else
/// `Folder`. Looks at the disk only.
pub fn kind_of(folder: &Path) -> pb::ProjectKind {
    match std::fs::symlink_metadata(folder.join(".git")) {
        Ok(_) => pb::ProjectKind::Git,
        Err(_) => pb::ProjectKind::Folder,
    }
}

/// Takes the user and the password out of an address that `git` printed.
/// Only `http://` and `https://` carry one: `ssh://git@github.com/a/b` and
/// `git@github.com:a/b` stay as they are.
fn strip_credentials(url: &str) -> String {
    for scheme in ["http://", "https://"] {
        let Some(rest) = url.strip_prefix(scheme) else {
            continue;
        };
        let Some(at) = rest.find('@') else {
            return url.to_string();
        };
        let slash = rest.find('/').unwrap_or(rest.len());
        if at < slash {
            return format!("{scheme}{}", &rest[at + 1..]);
        }
        return url.to_string();
    }
    url.to_string()
}

/// `git remote get-url origin`. An empty text when there is no origin. The
/// user and the password of an address are taken out: for
/// `https://user:token@github.com/a/b` the answer is `https://github.com/a/b`.
/// The engine never keeps them.
pub async fn origin_url(tools: &Tools, main: &Path, env: &Env) -> Result<String, EngineError> {
    let outcome = run(&tools.git, &["remote", "get-url", "origin"], main, env, TOOL_TIMEOUT).await?;
    if !outcome.success() {
        return Ok(String::new());
    }
    Ok(strip_credentials(outcome.stdout.trim()))
}

/// The branch that `HEAD` names (`git symbolic-ref --short HEAD`), or
/// "main" when it names none.
pub async fn head_branch(tools: &Tools, main: &Path, env: &Env) -> Result<String, EngineError> {
    let outcome = run(&tools.git, &["symbolic-ref", "--short", "-q", "HEAD"], main, env, TOOL_TIMEOUT).await?;
    if outcome.success() {
        Ok(outcome.stdout.trim().to_string())
    } else {
        Ok("main".to_string())
    }
}

/// The common git folder as an absolute path:
/// `git rev-parse --path-format=absolute --git-common-dir`.
pub async fn common_dir(tools: &Tools, folder: &Path, env: &Env) -> Result<PathBuf, EngineError> {
    let outcome = run(
        &tools.git,
        &["rev-parse", "--path-format=absolute", "--git-common-dir"],
        folder,
        env,
        TOOL_TIMEOUT,
    )
    .await?
    .ok("git rev-parse --git-common-dir")?;
    let path = PathBuf::from(outcome.stdout.trim());
    tokio::fs::canonicalize(&path)
        .await
        .map_err(|error| EngineError::internal("the common git folder", error))
}

/// Every path that git tracks in this worktree (`git ls-files -z`).
pub async fn tracked(tools: &Tools, worktree: &Path, env: &Env) -> Result<BTreeSet<String>, EngineError> {
    let outcome = run(&tools.git, &["ls-files", "-z"], worktree, env, TOOL_TIMEOUT)
        .await?
        .ok("git ls-files")?;
    Ok(outcome
        .stdout
        .split('\0')
        .filter(|path| !path.is_empty())
        .map(str::to_string)
        .collect())
}

/// True when `refs/heads/<branch>` or `refs/remotes/origin/<branch>`
/// exists in the clone.
pub async fn branch_taken(tools: &Tools, main: &Path, branch: &str, env: &Env) -> Result<bool, EngineError> {
    for full in [format!("refs/heads/{branch}"), format!("refs/remotes/origin/{branch}")] {
        let outcome = run(&tools.git, &["show-ref", "--verify", "--quiet", &full], main, env, TOOL_TIMEOUT).await?;
        // Status 1 is "does not exist". Any other not-0 status is a failure.
        if outcome.status == Some(1) {
            continue;
        }
        outcome.ok(&format!("git show-ref --verify {full}"))?;
        return Ok(true);
    }
    Ok(false)
}

/// The commit ID of a revision, or `None` when git does not know it
/// (`git rev-parse --verify --quiet <rev>^{commit}`).
pub async fn commit_of(tools: &Tools, folder: &Path, rev: &str, env: &Env) -> Result<Option<String>, EngineError> {
    let target = format!("{rev}^{{commit}}");
    let outcome = run(
        &tools.git,
        &["rev-parse", "--verify", "--quiet", &target],
        folder,
        env,
        TOOL_TIMEOUT,
    )
    .await?;
    // `--verify --quiet` says status 1 and nothing when it knows no such commit.
    if outcome.status == Some(1) {
        return Ok(None);
    }
    let outcome = outcome.ok(&format!("git rev-parse --verify {rev}"))?;
    Ok(Some(outcome.stdout.trim().to_string()))
}

/// `git fetch origin -- <what>`. The `--` matters: without it a `what` that
/// starts with `-` would be an option of git, and `--upload-pack=<command>`
/// runs a command.
pub async fn fetch(tools: &Tools, main: &Path, what: &str, env: &Env) -> Result<(), EngineError> {
    run(&tools.git, &["fetch", "origin", "--", what], main, env, TOOL_TIMEOUT)
        .await?
        .ok("git fetch origin")?;
    Ok(())
}

/// True when `porcelain` (the output of `git worktree list --porcelain`)
/// has a block whose `worktree` path resolves to `folder`.
fn worktree_known(porcelain: &str, folder: &Path) -> bool {
    let Some(want) = std::fs::canonicalize(folder).ok() else {
        return false;
    };
    porcelain.split("\n\n").any(|block| {
        block
            .lines()
            .filter_map(|line| line.strip_prefix("worktree "))
            .any(|path| std::fs::canonicalize(path).ok() == Some(want.clone()))
    })
}

/// True when a block of `porcelain` has the path of `folder` AND exactly the
/// line `branch refs/heads/<branch>`.
fn worktree_on_branch(porcelain: &str, folder: &Path, branch: &str) -> bool {
    let Some(want) = std::fs::canonicalize(folder).ok() else {
        return false;
    };
    let target = format!("refs/heads/{branch}");
    porcelain.split("\n\n").any(|block| {
        let mut path = None;
        let mut on_branch = false;
        for line in block.lines() {
            if let Some(found) = line.strip_prefix("worktree ") {
                path = Some(found);
            } else if let Some(found) = line.strip_prefix("branch ") {
                on_branch = found == target;
            }
        }
        on_branch && path.is_some_and(|path| std::fs::canonicalize(path).ok() == Some(want.clone()))
    })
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
    let mut create = true;
    if again {
        let listing = run(&tools.git, &["worktree", "list", "--porcelain"], main, env, TOOL_TIMEOUT)
            .await?
            .ok("git worktree list")?;
        // Only a worktree of ours on exactly this branch may be replaced.
        create = !worktree_on_branch(&listing.stdout, folder, branch);
        worktree_remove(tools, main, folder, env).await?;
    }
    let flag = if create { "-b" } else { "-B" };
    let folder_text = folder.to_string_lossy();
    run(
        &tools.git,
        &["worktree", "add", flag, branch, folder_text.as_ref(), start_ref],
        main,
        env,
        TOOL_TIMEOUT,
    )
    .await?
    .ok("git worktree add")?;
    Ok(())
}

/// `git worktree remove --force <folder>` when git knows the folder, then
/// `git worktree prune`. A folder that git does not know and that exists
/// on disk is removed from the disk. No error when nothing is there.
pub async fn worktree_remove(tools: &Tools, main: &Path, folder: &Path, env: &Env) -> Result<(), EngineError> {
    let listing = run(&tools.git, &["worktree", "list", "--porcelain"], main, env, TOOL_TIMEOUT)
        .await?
        .ok("git worktree list")?;
    if worktree_known(&listing.stdout, folder) {
        let folder_text = folder.to_string_lossy();
        run(
            &tools.git,
            &["worktree", "remove", "--force", folder_text.as_ref()],
            main,
            env,
            TOOL_TIMEOUT,
        )
        .await?
        .ok("git worktree remove")?;
    }
    run(&tools.git, &["worktree", "prune"], main, env, TOOL_TIMEOUT)
        .await?
        .ok("git worktree prune")?;
    if let Ok(metadata) = std::fs::symlink_metadata(folder) {
        let removed = if metadata.is_dir() {
            std::fs::remove_dir_all(folder)
        } else {
            std::fs::remove_file(folder)
        };
        removed.map_err(|error| EngineError::internal("remove the folder of a worktree", error))?;
    }
    Ok(())
}

/// `(behind, ahead)` of `HEAD` of the worktree against `origin/<base>`:
/// `git rev-list --left-right --count origin/<base>...HEAD`. `(0, 0)`
/// when `origin/<base>` does not exist.
pub async fn behind_ahead(tools: &Tools, worktree: &Path, base: &str, env: &Env) -> Result<(u32, u32), EngineError> {
    let range = format!("origin/{base}...HEAD");
    let outcome = run(
        &tools.git,
        &["rev-list", "--left-right", "--count", &range],
        worktree,
        env,
        TOOL_TIMEOUT,
    )
    .await?;
    if !outcome.success() {
        return Ok((0, 0));
    }
    let mut numbers = outcome.stdout.split_whitespace();
    let behind = numbers
        .next()
        .and_then(|value| value.parse::<u32>().ok())
        .ok_or_else(|| EngineError::internal("git rev-list --count", "no behind number"))?;
    let ahead = numbers
        .next()
        .and_then(|value| value.parse::<u32>().ok())
        .ok_or_else(|| EngineError::internal("git rev-list --count", "no ahead number"))?;
    Ok((behind, ahead))
}

/// The commits of `HEAD` of the worktree that `origin/<branch>` does not
/// have: `git rev-list --count origin/<branch>..HEAD` (CONTRACTS-6.md
/// 5.4). With no such ref, the count of `<base>..HEAD`, where the base is
/// `origin/<base>`, and the local branch `<base>` when that one does not
/// exist either. 0 when no base exists.
pub async fn unpushed(tools: &Tools, worktree: &Path, branch: &str, base: &str, env: &Env) -> Result<u32, EngineError> {
    let ranges = [
        format!("refs/remotes/origin/{branch}..HEAD"),
        format!("refs/remotes/origin/{base}..HEAD"),
        format!("refs/heads/{base}..HEAD"),
    ];
    // A workspace with no branch (a plain `HEAD`) has no `origin/<branch>`.
    let first = if branch.is_empty() { 1 } else { 0 };
    for range in &ranges[first..] {
        let outcome = run(&tools.git, &["rev-list", "--count", range], worktree, env, TOOL_TIMEOUT).await?;
        if outcome.success() {
            return outcome
                .stdout
                .trim()
                .parse::<u32>()
                .map_err(|error| EngineError::internal("git rev-list --count", error));
        }
    }
    Ok(0)
}

/// The files of the worktree that git names as changed, untracked ones
/// included (CONTRACTS-6.md 5.6 rule 3): the records of
/// `git status --porcelain=v1 -z --untracked-files=all --no-renames`, so a
/// rename is two records and a path with a newline is one.
///
/// It runs every `GIT_STATE_INTERVAL` with no click, so it runs no program
/// that the config of the repository names: no file monitor and no hook,
/// as the listings of `chats/project_config.rs`. A clean filter of
/// `.gitattributes` can still run, as in the `git status` of `files.rs`.
///
/// The output goes to a new file in `tmp`, a folder that exists, removed in
/// every case: `run` keeps only the last `TOOL_OUTPUT_MAX_BYTES`, so a
/// worktree with thousands of changed files would be counted short.
pub async fn uncommitted(tools: &Tools, worktree: &Path, env: &Env, tmp: &Path) -> Result<u32, EngineError> {
    let out = tmp.join(format!("pitwall-status-{}", new_id()));
    let counted = async {
        run_to_file(
            &tools.git,
            &[
                "-c",
                "core.fsmonitor=",
                "-c",
                "core.hooksPath=/dev/null",
                "--no-optional-locks",
                "status",
                "--porcelain=v1",
                "-z",
                "--untracked-files=all",
                "--no-renames",
            ],
            worktree,
            env,
            TOOL_TIMEOUT,
            &out,
        )
        .await?
        .ok("git status")?;
        let bytes = tokio::fs::read(&out)
            .await
            .map_err(|error| EngineError::internal("the output of git status", error))?;
        // Each record ends with a NUL, and a path holds none.
        Ok::<_, EngineError>(bytes.iter().filter(|byte| **byte == 0).count())
    }
    .await;
    if let Err(error) = tokio::fs::remove_file(&out).await
        && error.kind() != std::io::ErrorKind::NotFound
    {
        tracing::warn!(%error, "the output file of git status could not be removed");
    }
    Ok(u32::try_from(counted?).unwrap_or(u32::MAX))
}

/// True when `git status --porcelain --ignored -- <path>` prints a line:
/// the file has a change that is not committed, git does not track it, or
/// git ignores it.
pub async fn is_changed(tools: &Tools, main: &Path, path: &str, env: &Env) -> Result<bool, EngineError> {
    let outcome = run(
        &tools.git,
        &["status", "--porcelain", "--ignored", "--", path],
        main,
        env,
        TOOL_TIMEOUT,
    )
    .await?
    .ok("git status")?;
    Ok(!outcome.stdout.trim().is_empty())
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

    fn tools() -> Tools {
        Tools {
            git: git_program(),
            gh: PathBuf::from("/no/such/gh"),
        }
    }

    fn env() -> Vec<(String, String)> {
        [
            ("GIT_CONFIG_GLOBAL", "/dev/null"),
            ("GIT_CONFIG_NOSYSTEM", "1"),
            ("GIT_AUTHOR_NAME", "Test"),
            ("GIT_AUTHOR_EMAIL", "test@example.com"),
            ("GIT_COMMITTER_NAME", "Test"),
            ("GIT_COMMITTER_EMAIL", "test@example.com"),
        ]
        .into_iter()
        .map(|(key, value)| (key.to_string(), value.to_string()))
        .collect()
    }

    fn git(folder: &Path, args: &[&str]) {
        let output = Command::new(git_program())
            .args(args)
            .current_dir(folder)
            .envs(env())
            .output()
            .expect("git runs");
        assert!(output.status.success(), "git {args:?}: {}", String::from_utf8_lossy(&output.stderr));
    }

    fn repo(folder: &Path) {
        std::fs::create_dir_all(folder).expect("folder");
        git(folder, &["init", "-q", "-b", "main"]);
    }

    #[tokio::test]
    async fn e23_tracked_in_a_repository_with_no_commit_is_empty() {
        let dir = tempfile::tempdir().expect("temp dir");
        let main = std::fs::canonicalize(dir.path()).expect("resolve");
        repo(&main);
        let tracked = tracked(&tools(), &main, &env()).await.expect("tracked");
        assert!(tracked.is_empty(), "{tracked:?}");
    }

    #[tokio::test]
    async fn e23_worktree_add_with_a_start_ref_that_does_not_exist_fails_and_leaves_no_folder() {
        let dir = tempfile::tempdir().expect("temp dir");
        let main = std::fs::canonicalize(dir.path()).expect("resolve");
        repo(&main);
        std::fs::write(main.join("README.md"), "# test\n").expect("write");
        git(&main, &["add", "README.md"]);
        git(&main, &["commit", "-q", "-m", "first"]);
        let folder = main.join("w/one");
        let error = worktree_add(&tools(), &main, &folder, "caracas", "origin/main", false, &env())
            .await
            .expect_err("no such start");
        assert_eq!(error.code, pb::ErrorCode::ToolFailed);
        assert!(!folder.exists(), "the failed add left a folder");
    }

    #[tokio::test]
    async fn e23_common_dir_from_a_folder_inside_the_main_folder_is_the_main_one() {
        let dir = tempfile::tempdir().expect("temp dir");
        let main = std::fs::canonicalize(dir.path()).expect("resolve");
        repo(&main);
        let inside = main.join("deep/er");
        std::fs::create_dir_all(&inside).expect("folders");
        assert_eq!(common_dir(&tools(), &inside, &env()).await.expect("common dir"), main.join(".git"));
    }

    #[tokio::test]
    async fn e44c_uncommitted_counts_each_changed_and_untracked_file() {
        let dir = tempfile::tempdir().expect("temp dir");
        let main = std::fs::canonicalize(dir.path()).expect("resolve");
        let tmp = tempfile::tempdir().expect("temp dir");
        repo(&main);
        std::fs::write(main.join("README.md"), "# test\n").expect("write");
        std::fs::write(main.join(".gitignore"), "build/\n").expect("write");
        git(&main, &["add", "README.md", ".gitignore"]);
        git(&main, &["commit", "-q", "-m", "first"]);
        assert_eq!(uncommitted(&tools(), &main, &env(), tmp.path()).await.expect("clean"), 0);

        // One changed file, two untracked files in a new folder (each
        // counts), one with a newline in its name, and an ignored one.
        std::fs::write(main.join("README.md"), "# changed\n").expect("write");
        std::fs::create_dir_all(main.join("new")).expect("folder");
        std::fs::write(main.join("new/a.txt"), "a").expect("write");
        std::fs::write(main.join("new/b\nc.txt"), "b").expect("write");
        std::fs::create_dir_all(main.join("build")).expect("folder");
        std::fs::write(main.join("build/out.o"), "o").expect("write");
        assert_eq!(uncommitted(&tools(), &main, &env(), tmp.path()).await.expect("changed"), 3);

        // A file monitor that the repository names never runs. The
        // control, a plain `git status`, shows that the plant works.
        let outside = tempfile::tempdir().expect("temp dir");
        let marker = outside.path().join("monitor-ran");
        let monitor = outside.path().join("monitor.sh");
        std::fs::write(&monitor, format!("#!/bin/sh\ntouch '{}'\nexit 1\n", marker.display())).expect("write");
        std::fs::set_permissions(&monitor, std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("chmod");
        git(&main, &["config", "core.fsmonitor", monitor.to_str().expect("utf-8")]);
        assert_eq!(uncommitted(&tools(), &main, &env(), tmp.path()).await.expect("changed"), 3);
        assert!(!marker.exists(), "the file monitor ran");
        git(&main, &["status"]);
        assert!(marker.exists(), "the control ran no file monitor: the plant does not work");
        assert!(
            std::fs::read_dir(tmp.path()).expect("tmp").next().is_none(),
            "an output file was left"
        );
    }

    /// An output longer than what `run` keeps is counted to its end.
    #[tokio::test]
    async fn e44c_uncommitted_counts_an_output_longer_than_a_tool_keeps() {
        let dir = tempfile::tempdir().expect("temp dir");
        let main = std::fs::canonicalize(dir.path()).expect("resolve");
        let tmp = tempfile::tempdir().expect("temp dir");
        repo(&main);
        // Each record is longer than its name: together they pass the limit.
        let name = "x".repeat(100);
        let many = pitwall_core::limits::TOOL_OUTPUT_MAX_BYTES / name.len() + 1;
        std::fs::create_dir_all(main.join("many")).expect("folder");
        for index in 0..many {
            std::fs::write(main.join(format!("many/{index}-{name}")), "").expect("write");
        }
        let counted = uncommitted(&tools(), &main, &env(), tmp.path()).await.expect("counted");
        assert_eq!(usize::try_from(counted).expect("fits"), many);
        assert!(
            std::fs::read_dir(tmp.path()).expect("tmp").next().is_none(),
            "an output file was left"
        );
    }
}
