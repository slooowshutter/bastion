//! Local branch history for the workspace Feed. Never pass a project environment
//! or a client-supplied revision to Git.

use super::{Engine, EngineError, ErrorCode, Path, Ready, check_folder_access, failed, git, pb};
use crate::helpers::{blocking, field_len};
use crate::project_file::check_branch_name;
use crate::tools::{Tools, run_to_vec};
use bastion_core::limits::{PR_TITLE_MAX, TOOL_TIMEOUT, TOOL_WHOLE_OUTPUT_MAX_BYTES, USAGE_REPORT_BYTES, USAGE_ROWS_MAX};
use bastion_protocol::ids::is_valid_id;
use prost::Message;
use std::collections::HashSet;
use std::os::unix::fs::MetadataExt;
use tokio::fs;

fn changed() -> EngineError {
    failed(
        ErrorCode::FailedPrecondition,
        "The workspace or its branch changed. Check the current workspace.",
    )
}

fn unreadable() -> EngineError {
    failed(ErrorCode::ToolFailed, "Git could not read the local branch history.")
}

fn malformed() -> EngineError {
    failed(ErrorCode::ToolFailed, "Git returned incomplete or invalid branch history.")
}

pub(super) fn check_target(ask: &pb::ReadBranchCommits) -> Result<(), EngineError> {
    if !is_valid_id(&ask.workspace_id)
        || !is_valid_id(&ask.project_id)
        || ask.workspace_created_ms == 0
        || check_branch_name(&ask.branch).is_err()
        || check_branch_name(&ask.base_branch).is_err()
    {
        return Err(EngineError::invalid("Choose a workspace and its current branch."));
    }
    Ok(())
}

impl Engine {
    pub(super) async fn history_workspace(&self, ask: &pb::ReadBranchCommits) -> Result<Ready, EngineError> {
        let ask = ask.clone();
        self.store_blocking(move |engine| {
            let ready = engine.ready_git(&ask.workspace_id).map_err(|_| changed())?;
            let row = &ready.workspace;
            if row.workspace_id != ask.workspace_id
                || row.project_id != ask.project_id
                || ready.project.project_id != ask.project_id
                || ready.project.chief
                || row.branch != ask.branch
                || row.created_ms != ask.workspace_created_ms
                || row.archived_ms != 0
                || row.moved_ms != 0
                || !row.move_id.is_empty()
                || !row.moved_to_host_id.is_empty()
                || ready.project.settings.base_branch != ask.base_branch
            {
                return Err(changed());
            }
            Ok(ready)
        })
        .await
    }

    pub(super) async fn branch_source(&self, ready: &Ready) -> Result<Source, EngineError> {
        check_folder_access(&ready.folder, &self.inner.options.home).await?;
        check_folder_access(Path::new(&ready.project.main_path), &self.inner.options.home).await?;
        regular(&ready.folder.join(".git")).await?;
        self.look_before_git(&ready.folder, &ready.project).await?;
        Source::read(self.tools().map_err(|_| unreadable())?, ready).await
    }

    pub(crate) async fn read_branch_commits(&self, ask: pb::ReadBranchCommits) -> Result<pb::BranchCommits, EngineError> {
        check_target(&ask)?;
        let ready = self.history_workspace(&ask).await?;
        let before = self.branch_source(&ready).await?;
        let tools = self.tools().map_err(|_| unreadable())?;
        let main = Path::new(&ready.project.main_path);
        let common = local(tools, main, &["merge-base", &before.head, &before.base]).await?;
        let empty = oid(line(&common)?)? == before.head;
        let log = local(
            tools,
            main,
            &[
                "log",
                "--topo-order",
                "--diff-merges=first-parent",
                "--no-decorate",
                "--no-notes",
                "--no-show-signature",
                "--no-color",
                "--no-textconv",
                "--no-ext-diff",
                "--no-renames",
                "--encoding=none",
                "--numstat",
                "-z",
                "--format=tformat:%H%x00%ct%x00%s",
                &format!("--max-count={}", USAGE_ROWS_MAX + 1),
                &format!("{}..{}", before.base, before.head),
                "--",
            ],
        )
        .await?;
        if empty != log.is_empty() {
            return Err(malformed());
        }
        let result = pb::BranchCommits {
            target: Some(ask.clone()),
            head: before.head.clone(),
            base: before.base.clone(),
            remote_base: !ready.project.origin_url.is_empty(),
            ..Default::default()
        };
        let result = blocking(move || {
            let mut result = result;
            parse(&log, &mut result)?;
            Ok(result)
        })
        .await?;
        if Source::read(tools, &ready).await? != before || self.history_workspace(&ask).await?.project != ready.project {
            return Err(changed());
        }
        Ok(result)
    }
}

pub(super) fn local_env() -> [(String, String); 5] {
    [
        ("GIT_CONFIG_GLOBAL".into(), "/dev/null".into()),
        ("GIT_CONFIG_NOSYSTEM".into(), "1".into()),
        ("GIT_NO_LAZY_FETCH".into(), "1".into()),
        ("GIT_ALLOW_PROTOCOL".into(), String::new()),
        ("GIT_GRAFT_FILE".into(), "/dev/null".into()),
    ]
}

async fn local(tools: &Tools, cwd: &Path, args: &[&str]) -> Result<Vec<u8>, EngineError> {
    let env = local_env();
    let mut command = vec!["--no-optional-locks", "-c", "core.fsmonitor=", "-c", "core.hooksPath=/dev/null"];
    command.extend_from_slice(args);
    let (ran, bytes) = run_to_vec(&tools.git, &command, cwd, &env, TOOL_TIMEOUT).await.map_err(|error| {
        if error.code == ErrorCode::LimitExceeded {
            failed(ErrorCode::LimitExceeded, "The Git history output was too large.")
        } else {
            unreadable()
        }
    })?;
    if !ran.success() {
        return Err(unreadable());
    }
    Ok(bytes)
}

/// Tracking refs can survive an origin change. The worktree can also have
/// its own Git configuration, so verify both views before a reviewed Run.
pub(super) async fn check_run_origin(tools: &Tools, ready: &Ready) -> Result<(), EngineError> {
    let expected = &ready.project.origin_url;
    for cwd in [Path::new(&ready.project.main_path), &ready.folder] {
        if expected.is_empty() {
            let names = local(tools, cwd, &["remote"]).await?;
            if !names.is_empty()
                && line(&names)?
                    .split('\n')
                    .any(|name| name.is_empty() || name == "origin" || name.chars().any(line_control))
            {
                return Err(changed());
            }
        } else {
            let output = local(tools, cwd, &["remote", "get-url", "--all", "origin"]).await?;
            let url = line(&output)?;
            // A second URL or an embedded newline makes the target ambiguous.
            if url.trim() != url || url.chars().any(line_control) || git::strip_credentials(url) != *expected {
                return Err(changed());
            }
        }
    }
    Ok(())
}

async fn regular(path: &Path) -> Result<(), EngineError> {
    let meta = fs::symlink_metadata(path).await.map_err(|_| changed())?;
    if !meta.is_file() || meta.len() > TOOL_WHOLE_OUTPUT_MAX_BYTES as u64 {
        return Err(changed());
    }
    Ok(())
}

pub(super) async fn directory(path: &Path) -> Result<(u64, u64), EngineError> {
    let meta = fs::symlink_metadata(path).await.map_err(|_| changed())?;
    if !meta.is_dir() {
        return Err(changed());
    }
    Ok((meta.dev(), meta.ino()))
}

fn line(bytes: &[u8]) -> Result<&str, EngineError> {
    let text = std::str::from_utf8(bytes).map_err(|_| malformed())?;
    text.strip_suffix('\n').ok_or_else(malformed)
}

pub(super) fn oid(text: &str) -> Result<&str, EngineError> {
    if !matches!(text.len(), 40 | 64) || !text.bytes().all(|b| b.is_ascii_hexdigit() && !b.is_ascii_uppercase()) {
        return Err(malformed());
    }
    Ok(text)
}

#[derive(PartialEq)]
pub(super) struct Source {
    folder: (u64, u64),
    common: (u64, u64),
    admin: (u64, u64),
    head: String,
    base: String,
}

impl Source {
    pub(super) fn matches(&self, check: &pb::CheckWorkspaceCommand) -> bool {
        self.head == check.head && self.base == check.base
    }

    async fn read(tools: &Tools, ready: &Ready) -> Result<Self, EngineError> {
        let main = Path::new(&ready.project.main_path);
        let worktree = &ready.folder;
        let folder = directory(worktree).await?;
        let root = fs::canonicalize(worktree).await.map_err(|_| changed())?;
        let main_root = fs::canonicalize(main).await.map_err(|_| changed())?;
        let info = local(
            tools,
            main,
            &[
                "rev-parse",
                "--path-format=absolute",
                "--show-toplevel",
                "--git-common-dir",
                "--is-shallow-repository",
            ],
        )
        .await?;
        let mut fields = line(&info)?.split('\n');
        let top = Path::new(fields.next().ok_or_else(malformed)?);
        let common = Path::new(fields.next().ok_or_else(malformed)?);
        if top != main_root || top == root || !common.is_absolute() || fields.next() != Some("false") || fields.next().is_some() {
            return Err(changed());
        }

        // Check the two directions of the worktree registration before trusting
        // its symbolic HEAD. A different repository can have the same branch.
        let marker = root.join(".git");
        regular(&marker).await?;
        let link = fs::read(&marker).await.map_err(|_| changed())?;
        let name = line(&link)?.strip_prefix("gitdir: ").ok_or_else(changed)?;
        let own = fs::canonicalize(root.join(name)).await.map_err(|_| changed())?;
        if own.parent() != Some(common.join("worktrees").as_path()) {
            return Err(changed());
        }
        for (file, expected) in [("gitdir", marker), ("commondir", common.to_path_buf())] {
            let path = own.join(file);
            regular(&path).await?;
            let data = fs::read(path).await.map_err(|_| changed())?;
            if fs::canonicalize(own.join(line(&data)?)).await.map_err(|_| changed())? != expected {
                return Err(changed());
            }
        }
        let branch = format!("refs/heads/{}", ready.workspace.branch);
        let symbolic = local(tools, worktree, &["symbolic-ref", "--quiet", "--no-recurse", "HEAD"]).await?;
        if line(&symbolic)? != branch {
            return Err(changed());
        }
        let remote = !ready.project.origin_url.is_empty();
        let names = local(tools, main, &["remote"]).await?;
        if names.split(|b| *b == b'\n').any(|name| name == b"origin") != remote {
            return Err(changed());
        }
        let prefix = if remote { "refs/remotes/origin" } else { "refs/heads" };
        let base = format!("{prefix}/{}", ready.project.settings.base_branch);
        let refs = local(tools, main, &["show-ref", "--verify", "--hash", &branch, &base]).await?;
        let mut ids = line(&refs)?.split('\n');
        let head = oid(ids.next().ok_or_else(malformed)?)?;
        let base = oid(ids.next().ok_or_else(malformed)?)?;
        if ids.next().is_some() || head.len() != base.len() {
            return Err(malformed());
        }
        Ok(Self {
            folder,
            common: directory(common).await?,
            admin: directory(&own).await?,
            head: head.into(),
            base: base.into(),
        })
    }
}

pub(super) fn line_control(c: char) -> bool {
    c.is_control() || matches!(c, '\u{061c}' | '\u{200e}' | '\u{200f}' | '\u{2028}'..='\u{202e}' | '\u{2066}'..='\u{2069}')
}

fn subject(bytes: &[u8]) -> (String, bool) {
    let Ok(raw) = std::str::from_utf8(bytes) else {
        return (String::new(), true);
    };
    if raw.is_empty() || raw.chars().any(line_control) {
        return (String::new(), true);
    }
    let mut value = crate::logs::redact::hide(raw);
    let cut = bastion_core::text::shorten(&mut value, PR_TITLE_MAX);
    (value, cut)
}

fn parse(log: &[u8], result: &mut pb::BranchCommits) -> Result<(), EngineError> {
    if log.is_empty() {
        return Ok(());
    }
    let mut fields = log.strip_suffix(b"\0").ok_or_else(malformed)?.split(|b| *b == 0).peekable();
    let mut seen = HashSet::new();
    let mut size = result.encoded_len();
    while let Some(hash) = fields.next() {
        let sha = oid(std::str::from_utf8(hash).map_err(|_| malformed())?)?;
        if sha.len() != result.head.len() || (seen.is_empty() && sha != result.head) || sha == result.base || !seen.insert(sha) {
            return Err(malformed());
        }
        let stamp = fields.next().ok_or_else(malformed)?;
        let committed_ms = std::str::from_utf8(stamp)
            .ok()
            .filter(|s| s.bytes().all(|b| b.is_ascii_digit()))
            .and_then(|s| s.parse::<u64>().ok())
            .and_then(|n| n.checked_mul(1000))
            .filter(|n| *n > 0)
            .ok_or_else(malformed)?;
        let (subject, subject_cut) = subject(fields.next().ok_or_else(malformed)?);
        let mut row = pb::BranchCommit {
            sha: sha.into(),
            committed_ms,
            subject,
            subject_cut,
            ..Default::default()
        };
        while let Some(record) = fields.next_if(|field| field.contains(&b'\t')) {
            let record = if row.files == 0 {
                record.strip_prefix(b"\n").ok_or_else(malformed)?
            } else {
                record
            };
            let (added, removed, path) = git::numstat_record(record).ok_or_else(malformed)?;
            if path.is_empty() {
                return Err(malformed());
            }
            row.files = row.files.checked_add(1).ok_or_else(malformed)?;
            row.lines_added = row.lines_added.checked_add(added).ok_or_else(malformed)?;
            row.lines_removed = row.lines_removed.checked_add(removed).ok_or_else(malformed)?;
        }
        size += field_len(row.encoded_len());
        if result.commits.len() >= USAGE_ROWS_MAX || size > USAGE_REPORT_BYTES {
            result.cut = true;
        } else {
            result.commits.push(row);
        }
    }
    // The cut flag itself is part of the serialized reply.
    if result.cut && result.encoded_len() > USAGE_REPORT_BYTES {
        result.commits.pop();
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn report() -> pb::BranchCommits {
        pb::BranchCommits {
            head: format!("{:040x}", 1),
            base: "f".repeat(40),
            ..Default::default()
        }
    }

    #[test]
    fn e3823_rejects_truncation_ambiguous_commits_and_invalid_counts() {
        let head = report().head;
        let header = format!("{head}\0{}\0End\0", 1);
        for invalid in [
            format!("{head}\0"),
            format!("{head}\0-1\0End\0"),
            format!("{head}\0{}\0End\0", u64::MAX),
            format!("{header}{header}"),
            format!("{header}\n1\t0\tfile"),
            format!("{header}\n1\t-\tfile\0"),
            format!("{header}\n+1\t2\tfile\0"),
            format!("{header}\n1\t2\t\0"),
            format!("{header}\n{}\t1\tfile\x001\t1\tother\0", u64::MAX),
        ] {
            assert!(parse(invalid.as_bytes(), &mut report()).is_err());
        }
    }

    #[test]
    fn e3823_redacts_before_cutting_and_omits_unsafe_subjects() {
        let generated = bastion_protocol::ids::new_id();
        let label = format!("{} Bearer {}", "x".repeat(PR_TITLE_MAX - " Bearer test".len()), generated);
        let (masked, cut) = subject(label.as_bytes());
        assert!(cut && masked.ends_with("****"));
        let (short, cut) = subject("界".repeat(PR_TITLE_MAX).as_bytes());
        assert!(cut && !short.is_empty() && short.len() <= PR_TITLE_MAX);
        for rejected in [b"bad\xff".as_slice(), b"private\tlabel", "allow\u{202e}".as_bytes()] {
            assert_eq!(subject(rejected), (String::new(), true));
        }
    }

    #[test]
    fn e3823_returns_a_bounded_prefix_with_the_cut_flag() -> Result<(), EngineError> {
        for label in ["x".to_owned(), "x".repeat(PR_TITLE_MAX)] {
            let mut result = report();
            let records: String = (1..=USAGE_ROWS_MAX + 1).map(|i| format!("{i:040x}\0{}\0{label}\0", 1)).collect();
            parse(records.as_bytes(), &mut result)?;
            assert!(result.cut && !result.commits.is_empty());
            assert!(result.encoded_len() <= USAGE_REPORT_BYTES);
            if label == "x" {
                assert_eq!(result.commits.len(), USAGE_ROWS_MAX);
            } else {
                assert!(result.commits.len() < USAGE_ROWS_MAX);
            }
        }
        Ok(())
    }
}
