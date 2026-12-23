//! Card E23. What the engine asks of `git` (CONTRACTS-2.md sections 3.2,
//! 6.1 to 6.5 and 9). Every function runs `tools.git` through
//! `crate::tools::run` with `TOOL_TIMEOUT` and the given environment, and
//! turns a status that is not 0 into `TOOL_FAILED`, unless its comment
//! says what else the status means.

use std::collections::BTreeSet;
use std::path::{Path, PathBuf};

use bastion_core::EngineError;
use bastion_core::limits::TOOL_TIMEOUT;
use bastion_protocol::pb;

use crate::tools::{Tools, run, run_to_vec};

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
pub(crate) fn strip_credentials(url: &str) -> String {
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
    // Whole: `run` keeps only the end of a long list.
    let (outcome, listed) = run_to_vec(&tools.git, &["ls-files", "-z"], worktree, env, TOOL_TIMEOUT).await?;
    outcome.ok("git ls-files")?;
    Ok(listed
        .split(|byte| *byte == 0)
        .filter(|path| !path.is_empty())
        .map(|path| String::from_utf8_lossy(path).into_owned())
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
        let listing = worktree_list(tools, main, env).await?;
        // Only a worktree of ours on exactly this branch may be replaced.
        create = !worktree_on_branch(&listing, folder, branch);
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

/// `git worktree list --porcelain`, whole: a project with hundreds of
/// workspaces lists more than `run` keeps.
pub(crate) async fn worktree_list(tools: &Tools, main: &Path, env: &Env) -> Result<String, EngineError> {
    let (done, listed) = run_to_vec(&tools.git, &["worktree", "list", "--porcelain"], main, env, TOOL_TIMEOUT).await?;
    done.ok("git worktree list")?;
    Ok(String::from_utf8_lossy(&listed).into_owned())
}

/// `git worktree remove --force <folder>` when git knows the folder, then
/// `git worktree prune`. A folder that git does not know and that exists
/// on disk is removed from the disk. No error when nothing is there.
pub async fn worktree_remove(tools: &Tools, main: &Path, folder: &Path, env: &Env) -> Result<(), EngineError> {
    if worktree_known(&worktree_list(tools, main, env).await?, folder) {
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
    crate::helpers::remove_any(folder).map_err(|error| EngineError::internal("remove the folder of a worktree", error))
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
pub async fn uncommitted(tools: &Tools, worktree: &Path, env: &Env) -> Result<u32, EngineError> {
    // Whole: `run` keeps only the end of a long list, and a worktree with
    // thousands of changed files would be counted short.
    let (outcome, listed) = run_to_vec(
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
    )
    .await?;
    outcome.ok("git status")?;
    // Each record ends with a NUL, and a path holds none.
    let records = listed.iter().filter(|byte| **byte == 0).count();
    Ok(u32::try_from(records).unwrap_or(u32::MAX))
}

/// Part 22 (CONTRACTS-22.md 3.2), card E2201: `(added, removed)`, the lines
/// that the worktree adds and removes against the merge base of `HEAD` and
/// the base, `refs/remotes/origin/<base>`, or `refs/heads/<base>` when the
/// project has no origin. One run of
/// `git diff --numstat -z -M --no-ext-diff --no-textconv --merge-base <base ref> --`
/// (with several merge bases, `git merge-base` picks one and the diff runs
/// against it):
/// the commits of the branch and the changes not committed, of the files
/// that git tracks, so an untracked file counts no line, and a binary file
/// none either. `TOOL_FAILED` when the base or a merge base is missing.
///
/// As `uncommitted`, it runs every `GIT_STATE_INTERVAL` with no click: no
/// file monitor, no external diff and no text conversion that the
/// repository names runs. A clean filter of `.gitattributes` can still run.
pub async fn lines_changed(tools: &Tools, worktree: &Path, base: &str, has_origin: bool, env: &Env) -> Result<(u32, u32), EngineError> {
    let base_ref = if has_origin {
        format!("refs/remotes/origin/{base}")
    } else {
        format!("refs/heads/{base}")
    };
    // `--merge-base` finds the base in the same process: one git run more
    // for each look, not two.
    let listed = match numstat(tools, worktree, env, &["--merge-base", &base_ref]).await {
        Ok(listed) => listed,
        // A criss-cross history (the base merged the branch, and the branch
        // the base) has two best merge bases, and `--merge-base` refuses it.
        // `git merge-base` picks one, as the contract counts (3.2 rule 1).
        // Only after that failure: a missing base fails both, and the
        // first cause is the one given.
        Err(first) => match merge_base(tools, worktree, env, &base_ref).await {
            Some(merge_base) => numstat(tools, worktree, env, &[&merge_base]).await?,
            None => return Err(first),
        },
    };
    let (added, removed) =
        sum_numstat(&listed).ok_or_else(|| EngineError::internal("git diff --numstat", "a record that cannot be read"))?;
    Ok((u32::try_from(added).unwrap_or(u32::MAX), u32::try_from(removed).unwrap_or(u32::MAX)))
}

/// `git diff --numstat -z` of the worktree against `against`, as
/// `lines_changed` runs it. The output is one record for each changed file,
/// never the diff itself, and `run_to_vec` caps it.
async fn numstat(tools: &Tools, worktree: &Path, env: &Env, against: &[&str]) -> Result<Vec<u8>, EngineError> {
    let mut args = vec![
        "-c",
        "core.fsmonitor=",
        "--no-optional-locks",
        "diff",
        "--numstat",
        "-z",
        "-M",
        "--no-ext-diff",
        "--no-textconv",
    ];
    args.extend_from_slice(against);
    args.push("--");
    let (outcome, listed) = run_to_vec(&tools.git, &args, worktree, env, TOOL_TIMEOUT).await?;
    outcome.ok("git diff --numstat")?;
    Ok(listed)
}

/// One merge base of `HEAD` and `base_ref` (`git merge-base` picks one when
/// there are several), or `None` when there is none or git fails.
async fn merge_base(tools: &Tools, worktree: &Path, env: &Env, base_ref: &str) -> Option<String> {
    let (outcome, out) = run_to_vec(&tools.git, &["merge-base", "HEAD", base_ref], worktree, env, TOOL_TIMEOUT)
        .await
        .ok()?;
    outcome.ok("git merge-base").ok()?;
    let hash = std::str::from_utf8(&out).ok()?.trim();
    (!hash.is_empty() && hash.bytes().all(|byte| byte.is_ascii_hexdigit())).then(|| hash.to_string())
}

/// Only the first two tabs delimit fields. Binary files have two dashes.
pub(crate) fn numstat_record(record: &[u8]) -> Option<(u64, u64, &[u8])> {
    let mut parts = record.splitn(3, |byte| *byte == b'\t');
    let (plus, minus, path) = (parts.next()?, parts.next()?, parts.next()?);
    if plus == b"-" && minus == b"-" {
        return Some((0, 0, path));
    }
    let count = |text: &[u8]| {
        if !text.iter().all(u8::is_ascii_digit) {
            return None;
        }
        std::str::from_utf8(text).ok()?.parse::<u64>().ok()
    };
    Some((count(plus)?, count(minus)?, path))
}

/// The sums of the two counts of the records of `git diff --numstat -z`.
/// A record is `<added>\t<removed>\t<path>\0`, and the path can hold a tab
/// or a newline; a rename or a copy has an empty path, and its two paths
/// follow, each with its NUL. A binary file has `-` for both counts and
/// counts nothing. `None` for a record that cannot be read.
fn sum_numstat(listed: &[u8]) -> Option<(u64, u64)> {
    let mut sum = (0u64, 0u64);
    // Every record ends with a NUL: an output with no NUL at its end was cut.
    let Some(records) = listed.strip_suffix(b"\0") else {
        return listed.is_empty().then_some(sum);
    };
    let mut fields = records.split(|byte| *byte == 0);
    while let Some(record) = fields.next() {
        let (plus, minus, path) = numstat_record(record)?;
        if path.is_empty() {
            fields.next()?;
            fields.next()?;
        }
        sum.0 = sum.0.saturating_add(plus);
        sum.1 = sum.1.saturating_add(minus);
    }
    Some(sum)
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
        repo(&main);
        std::fs::write(main.join("README.md"), "# test\n").expect("write");
        std::fs::write(main.join(".gitignore"), "build/\n").expect("write");
        git(&main, &["add", "README.md", ".gitignore"]);
        git(&main, &["commit", "-q", "-m", "first"]);
        assert_eq!(uncommitted(&tools(), &main, &env()).await.expect("clean"), 0);

        // One changed file, two untracked files in a new folder (each
        // counts), one with a newline in its name, and an ignored one.
        std::fs::write(main.join("README.md"), "# changed\n").expect("write");
        std::fs::create_dir_all(main.join("new")).expect("folder");
        std::fs::write(main.join("new/a.txt"), "a").expect("write");
        std::fs::write(main.join("new/b\nc.txt"), "b").expect("write");
        std::fs::create_dir_all(main.join("build")).expect("folder");
        std::fs::write(main.join("build/out.o"), "o").expect("write");
        assert_eq!(uncommitted(&tools(), &main, &env()).await.expect("changed"), 3);

        // A file monitor that the repository names never runs. The
        // control, a plain `git status`, shows that the plant works.
        let outside = tempfile::tempdir().expect("temp dir");
        let marker = outside.path().join("monitor-ran");
        let monitor = outside.path().join("monitor.sh");
        std::fs::write(&monitor, format!("#!/bin/sh\ntouch '{}'\nexit 1\n", marker.display())).expect("write");
        std::fs::set_permissions(&monitor, std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("chmod");
        git(&main, &["config", "core.fsmonitor", monitor.to_str().expect("utf-8")]);
        assert_eq!(uncommitted(&tools(), &main, &env()).await.expect("changed"), 3);
        assert!(!marker.exists(), "the file monitor ran");
        git(&main, &["status"]);
        assert!(marker.exists(), "the control ran no file monitor: the plant does not work");
    }

    /// An output longer than what `run` keeps is counted to its end.
    #[tokio::test]
    async fn e44c_uncommitted_counts_an_output_longer_than_a_tool_keeps() {
        let dir = tempfile::tempdir().expect("temp dir");
        let main = std::fs::canonicalize(dir.path()).expect("resolve");
        repo(&main);
        // Each record is longer than its name: together they pass the limit.
        let name = "x".repeat(100);
        let many = bastion_core::limits::TOOL_OUTPUT_MAX_BYTES / name.len() + 1;
        std::fs::create_dir_all(main.join("many")).expect("folder");
        for index in 0..many {
            std::fs::write(main.join(format!("many/{index}-{name}")), "").expect("write");
        }
        let counted = uncommitted(&tools(), &main, &env()).await.expect("counted");
        assert_eq!(usize::try_from(counted).expect("fits"), many);
    }

    /// The records of `--numstat -z`: a path with a tab or a newline, a
    /// rename (two paths after it), a binary file; and what cannot be read.
    #[test]
    fn e2201_numstat_records_are_summed_by_their_two_counts() {
        assert_eq!(sum_numstat(b""), Some((0, 0)));
        let listed = [
            &b"2\t1\tREADME.md\0"[..],
            b"-\t-\tbin.dat\0",
            b"3\t0\tline\nbreak\t.txt\0",
            b"0\t4\t\0old.txt\0new\t.txt\0",
        ]
        .concat();
        assert_eq!(sum_numstat(&listed), Some((5, 5)));
        // A path that is only digits is a path, not a count.
        assert_eq!(sum_numstat(b"1\t1\t7\0"), Some((1, 1)));
        for bad in [
            &b"2\t1\tREADME.md"[..],
            b"2\t1\0",
            b"2\tx\tREADME.md\0",
            b"-\t1\tREADME.md\0",
            b"1\t1\t\0old.txt\0",
            b"\0",
        ] {
            assert_eq!(sum_numstat(bad), None, "{:?}", String::from_utf8_lossy(bad));
        }
    }

    /// CONTRACTS-22.md 3.2 rule 1 with no origin: against the local base.
    /// The commits of the branch and the changes not committed, staged or
    /// not, are summed; a rename counts its changed lines only; a binary
    /// file and an untracked file count none; a name with a tab and a
    /// newline is one record.
    #[tokio::test]
    async fn e2201_lines_changed_against_the_local_base() {
        let dir = tempfile::tempdir().expect("temp dir");
        let main = std::fs::canonicalize(dir.path()).expect("resolve");
        repo(&main);
        std::fs::write(main.join("README.md"), "a\nb\nc\n").expect("write");
        let fifty: String = (1..=50).map(|line| format!("line {line}\n")).collect();
        std::fs::write(main.join("big.txt"), &fifty).expect("write");
        git(&main, &["add", "."]);
        git(&main, &["commit", "-q", "-m", "first"]);
        let (tools, env) = (tools(), env());
        let counted = || lines_changed(&tools, &main, "main", false, &env);
        assert_eq!(counted().await.expect("at its base"), (0, 0));

        git(&main, &["checkout", "-q", "-b", "ana/caracas"]);
        std::fs::write(main.join("README.md"), "a\nb\nc\nd\n").expect("write");
        git(&main, &["commit", "-q", "-am", "d"]);
        git(&main, &["mv", "big.txt", "big\tmoved.txt"]);
        std::fs::write(main.join("big\tmoved.txt"), format!("{fifty}line 51\n")).expect("write");
        std::fs::write(main.join("README.md"), "a\nB\nc\nd\n").expect("write");
        std::fs::write(main.join("new\nline.txt"), "one\ntwo\n").expect("write");
        std::fs::write(main.join("bin.dat"), [0u8, 1, 2, 0, 3]).expect("write");
        git(&main, &["add", "new\nline.txt", "bin.dat"]);
        std::fs::write(main.join("untracked.txt"), "x\ny\nz\n").expect("write");
        // README: +1 (d), then +1 -1 (b to B); the rename: +1; the new file: +2.
        assert_eq!(counted().await.expect("counted"), (5, 1));

        // A base that does not exist is a failure, not a zero.
        let error = lines_changed(&tools, &main, "main", true, &env).await.expect_err("no origin/main");
        assert_eq!(error.code, pb::ErrorCode::ToolFailed);
    }
}
