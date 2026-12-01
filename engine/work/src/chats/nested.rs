//! Card E59 (the lead). A git repository that a Codex agent made inside a
//! workspace (CONTRACTS-5.md 5.7 rule 8): the two lists at the start and
//! at the end of a turn, the notice with "Remove it", and
//! `remove_nested_repo`.
//!
//! Every path goes to git as a name, never as a pattern (section 16 rule
//! 6): the lists are read with `-z`, and `git rm` gets
//! `--literal-pathspecs` from the git helper (`tools::command`).

use std::collections::BTreeSet;
use std::ffi::OsStr;
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::PermissionsExt;
use std::path::{Component, Path, PathBuf};

use bastion_agent::Source;
use bastion_agent::notes;
use bastion_core::EngineError;
use bastion_core::limits::TOOL_TIMEOUT;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;

use super::{Chat, State};
use crate::engine::{Engine, failed, now_ms, workspace_folder};
use crate::tools::{run, run_to_file};

/// The text of the notice of 5.7 rule 8, before the path.
const MADE: &str = "The agent made a git repository inside this workspace: ";

/// The repositories inside a workspace that the engine sees (5.7 rule 8).
#[derive(Debug, Default, Clone, PartialEq, Eq)]
pub(crate) struct NestedRepos {
    /// The gitlink entries of the index (mode 160000).
    gitlinks: BTreeSet<String>,
    /// The folders that git reports as untracked and that hold a `.git`
    /// entry, with no `/` at their end.
    untracked: BTreeSet<String>,
}

/// The lists that the engine keeps of a workspace (E59 checker, finding
/// 3): the last good lists, and whether the end of a turn listed them. A
/// list that fails must not hide a repository for good: while an end list
/// did not succeed, the start of a turn takes these in place of its own.
#[derive(Debug, Default, Clone, PartialEq, Eq)]
pub(crate) struct KeptRepos {
    last: NestedRepos,
    /// The newest end of a turn listed the repositories.
    settled: bool,
}

/// The start of a turn (5.7 rule 8): the lists of now when the last end of
/// a turn listed them too (and they are kept); the kept lists when an end
/// list failed since (the repositories made in that turn are still new),
/// or when the lists of now cannot be read. `None` with neither.
fn start_lists(kept: Option<&KeptRepos>, now: Option<NestedRepos>) -> (Option<NestedRepos>, Option<KeptRepos>) {
    match (kept, now) {
        (Some(kept), _) if !kept.settled => (Some(kept.last.clone()), None),
        (_, Some(now)) => (Some(now.clone()), Some(KeptRepos { last: now, settled: true })),
        (Some(kept), None) => (Some(kept.last.clone()), None),
        (None, None) => (None, None),
    }
}

impl NestedRepos {
    /// The paths of `now` that the same list of `self` did not hold,
    /// sorted, each once.
    fn new_in(&self, now: &NestedRepos) -> Vec<String> {
        let mut new: BTreeSet<String> = now.gitlinks.difference(&self.gitlinks).cloned().collect();
        new.extend(now.untracked.difference(&self.untracked).cloned());
        new.into_iter().collect()
    }
}

/// A path of the lists as text. Git prints the names as bytes; a name that
/// is not UTF-8 cannot be a `subject`, and is left out with a line in the
/// log.
fn text_of(path: &[u8]) -> Option<String> {
    match std::str::from_utf8(path) {
        Ok(text) => Some(text.to_string()),
        Err(_) => {
            tracing::warn!(path = %String::from_utf8_lossy(path), "a git repository inside a workspace has a name that is not UTF-8: it is not reported");
            None
        }
    }
}

/// The gitlinks of a `git ls-files -s -z`: `<mode> <id> <stage>\t<path>`,
/// each record ended by a NUL.
fn gitlinks_of(listed: &[u8]) -> BTreeSet<String> {
    listed
        .split(|byte| *byte == 0)
        .filter(|record| record.starts_with(b"160000 "))
        .filter_map(|record| record.iter().position(|byte| *byte == b'\t').map(|tab| &record[tab + 1..]))
        .filter_map(text_of)
        .collect()
}

/// The repositories of a `git ls-files --others --exclude-standard
/// --directory -z` in `folder`: each entry that ends with `/` and holds a
/// `.git` entry (a folder, a file or a link: it is not followed).
fn untracked_of(folder: &Path, listed: &[u8]) -> BTreeSet<String> {
    listed
        .split(|byte| *byte == 0)
        .filter_map(|entry| entry.strip_suffix(b"/"))
        .filter(|entry| std::fs::symlink_metadata(folder.join(OsStr::from_bytes(entry)).join(".git")).is_ok())
        .filter_map(text_of)
        .collect()
}

/// The parts of a relative path of a notice, or `None` when it leaves the
/// workspace: empty, absolute, with `.` or `..`, or with a NUL.
fn parts_of(path: &str) -> Option<Vec<&OsStr>> {
    if path.is_empty() || path.contains('\0') {
        return None;
    }
    let parts: Option<Vec<&OsStr>> = Path::new(path)
        .components()
        .map(|part| match part {
            Component::Normal(name) => Some(name),
            _ => None,
        })
        .collect();
    parts.filter(|parts| !parts.is_empty())
}

/// Resolves a path in the workspace part by part, at the click (5.7 rule
/// 8): a part that is a link is `INVALID_ARGUMENT`, a part that is not
/// there `NOT_FOUND`, and the last one must be a folder.
fn resolve(folder: &Path, parts: &[&OsStr]) -> Result<PathBuf, EngineError> {
    let mut here = folder.to_path_buf();
    for part in parts {
        here.push(part);
        let meta = match std::fs::symlink_metadata(&here) {
            Ok(meta) => meta,
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
                return Err(EngineError::not_found("no such folder in the workspace"));
            }
            Err(error) => return Err(EngineError::internal("a folder of the workspace", error)),
        };
        if meta.file_type().is_symlink() {
            return Err(EngineError::invalid("a part of this path is a link"));
        }
    }
    if !std::fs::symlink_metadata(&here).is_ok_and(|meta| meta.is_dir()) {
        return Err(EngineError::not_found("no such folder in the workspace"));
    }
    Ok(here)
}

/// Copies `from` to the new `to`, a link as a link, for a move across two
/// disks. Not async.
fn copy_tree(from: &Path, to: &Path) -> std::io::Result<()> {
    let meta = std::fs::symlink_metadata(from)?;
    if meta.file_type().is_symlink() {
        return std::os::unix::fs::symlink(std::fs::read_link(from)?, to);
    }
    if meta.is_dir() {
        std::fs::create_dir(to)?;
        for entry in std::fs::read_dir(from)? {
            let entry = entry?;
            copy_tree(&entry.path(), &to.join(entry.file_name()))?;
        }
        return std::fs::set_permissions(to, meta.permissions());
    }
    if meta.is_file() {
        std::fs::copy(from, to)?;
        return Ok(());
    }
    // A FIFO or a socket: there is nothing to copy, and nothing of it runs.
    Ok(())
}

/// Moves the folder `from` into the trash of its workspace (5.7 rule 8):
/// `<trash>/<ms>-<n>/repository`, with `<n>` from 1 (the name of the
/// folder is no part of the path), its `.git` renamed `git-removed` before
/// the move, and `origin.txt` beside it with `path`. Every folder of the
/// trash has the mode 0700. Not async. The answer is the new place of the
/// folder. A move that fails leaves the folder where it was, no longer a
/// repository: the owner asked for its removal, and the button is offered
/// again.
fn move_to_trash(from: &Path, trash: &Path, path: &str) -> std::io::Result<PathBuf> {
    std::fs::create_dir_all(trash)?;
    if let Some(parent) = trash.parent() {
        std::fs::set_permissions(parent, std::fs::Permissions::from_mode(0o700))?;
    }
    std::fs::set_permissions(trash, std::fs::Permissions::from_mode(0o700))?;
    let ms = now_ms();
    let mut n = 1u32;
    let place = loop {
        let place = trash.join(format!("{ms}-{n}"));
        match std::fs::create_dir(&place) {
            Ok(()) => break place,
            Err(error) if error.kind() == std::io::ErrorKind::AlreadyExists => n += 1,
            Err(error) => return Err(error),
        }
    };
    std::fs::set_permissions(&place, std::fs::Permissions::from_mode(0o700))?;
    // A shell prompt in the trash runs nothing of it. Before the move: a
    // crash between the two leaves no live `.git` in the trash (E59
    // checker, finding 13).
    if std::fs::symlink_metadata(from.join(".git")).is_ok() {
        std::fs::rename(from.join(".git"), from.join("git-removed"))?;
    }
    let moved = place.join("repository");
    match std::fs::rename(from, &moved) {
        Ok(()) => {}
        Err(error) if error.raw_os_error() == Some(rustix::io::Errno::XDEV.raw_os_error()) => {
            copy_tree(from, &moved)?;
            std::fs::remove_dir_all(from)?;
        }
        Err(error) => return Err(error),
    }
    std::fs::write(place.join("origin.txt"), format!("{path}\n"))?;
    Ok(moved)
}

impl Engine {
    /// The two lists of 5.7 rule 8 for a workspace of a git project:
    /// `git ls-files -s -z` (the gitlinks) and `git ls-files --others
    /// --exclude-standard --directory -z` (the untracked folders with a
    /// `.git` entry). `None` for a project of another kind. The lists go
    /// through a file of `state/tmp`: a list of a large index is longer
    /// than the output that `run` keeps.
    pub(super) async fn nested_repos(&self, workspace_id: &str) -> Result<Option<NestedRepos>, EngineError> {
        let workspace = self.workspace(workspace_id)?;
        let project = self.project(&workspace.project_id)?;
        if project.kind != pb::ProjectKind::Git {
            return Ok(None);
        }
        let folder = workspace_folder(self.paths(), &project, &workspace);
        let (tools, env) = (self.tools()?, self.project_env(&project)?);
        let scratch = self.paths().tmp();
        tokio::fs::create_dir_all(&scratch)
            .await
            .map_err(|error| EngineError::internal("the folder state/tmp", error))?;
        let list = scratch.join(format!("nested-{}", new_id()));
        let read = async {
            let mut lists = Vec::new();
            for args in [
                &["ls-files", "-s", "-z"][..],
                &["ls-files", "--others", "--exclude-standard", "--directory", "-z"][..],
            ] {
                run_to_file(&tools.git, args, &folder, &env, TOOL_TIMEOUT, &list)
                    .await?
                    .ok("git ls-files")?;
                lists.push(
                    tokio::fs::read(&list)
                        .await
                        .map_err(|error| EngineError::internal("a list of git", error))?,
                );
                let _ = tokio::fs::remove_file(&list).await;
            }
            Ok::<_, EngineError>(lists)
        };
        let lists = read.await;
        let _ = tokio::fs::remove_file(&list).await;
        let lists = lists?;
        let folder_for_check = folder.clone();
        let untracked = lists[1].clone();
        let untracked = tokio::task::spawn_blocking(move || untracked_of(&folder_for_check, &untracked))
            .await
            .map_err(|error| EngineError::internal("the list of untracked repositories", error))?;
        Ok(Some(NestedRepos {
            gitlinks: gitlinks_of(&lists[0]),
            untracked,
        }))
    }

    /// The two lists of the start of a turn of a Codex chat (5.7 rule 8),
    /// by `start_lists`: a list that fails, or an end of a turn whose lists
    /// failed, leaves the last good lists of the workspace as the start.
    pub(super) async fn nested_start(&self, chat: &Chat) -> Option<NestedRepos> {
        let now = match self.nested_repos(&chat.workspace_id).await {
            Ok(None) => return None,
            Ok(Some(now)) => Some(now),
            Err(error) => {
                tracing::warn!(%error, chat = %chat.chat_id, "the git repositories inside a workspace could not be listed at the start of a turn: the last good lists count");
                None
            }
        };
        let Ok(mut kept) = self.chats().nested.lock() else {
            tracing::error!("the kept lists of the repositories: their lock is poisoned");
            return now;
        };
        let (start, keep) = start_lists(kept.get(&chat.workspace_id), now);
        if let Some(keep) = keep {
            kept.insert(chat.workspace_id.clone(), keep);
        }
        start
    }

    /// Keeps the lists of a workspace after the end of a turn: `now` when
    /// they were read, else `start` as the last good lists, not settled.
    fn keep_nested(&self, workspace_id: &str, last: NestedRepos, settled: bool) {
        match self.chats().nested.lock() {
            Ok(mut kept) => {
                kept.insert(workspace_id.to_string(), KeptRepos { last, settled });
            }
            Err(_) => tracing::error!("the kept lists of the repositories: their lock is poisoned"),
        }
    }

    /// The end of a turn of a Codex chat (5.7 rule 8): each repository
    /// that `start` did not hold gets a notice with the level `warning`,
    /// the action `nested_repo` and the path as `subject`, and its path
    /// joins `workspace.nested_reported`. A list that cannot be read is in
    /// the log and reports nothing now: `start` stays the start of the next
    /// turn, until an end list succeeds (E59 checker, finding 3).
    pub(super) async fn report_nested(&self, chat: &Chat, st: &mut State, start: &NestedRepos) {
        let now = match self.nested_repos(&chat.workspace_id).await {
            Ok(Some(now)) => now,
            Ok(None) => return,
            Err(error) => {
                self.keep_nested(&chat.workspace_id, start.clone(), false);
                return tracing::warn!(%error, chat = %chat.chat_id, "the git repositories inside a workspace could not be listed at the end of a turn: they are listed again at the end of the next one");
            }
        };
        self.keep_nested(&chat.workspace_id, now.clone(), true);
        let new = start.new_in(&now);
        if new.is_empty() {
            return;
        }
        for path in &new {
            let note = notes::notice_action(pb::NoticeLevel::Warning, &format!("{MADE}{path}"), "nested_repo", path);
            if let Err(error) = self.record(chat, st, Source::Engine, &note) {
                tracing::error!(%error, chat = %chat.chat_id, "the notice of a git repository inside a workspace could not be written");
            }
        }
        let kept = self.store(|s| {
            let mut reported = s.nested_reported(&chat.workspace_id)?;
            for path in new {
                if !reported.contains(&path) {
                    reported.push(path);
                }
            }
            s.set_nested_reported(&chat.workspace_id, &reported)
        });
        if let Err(error) = kept {
            tracing::error!(%error, chat = %chat.chat_id, "the reported git repositories of a workspace could not be kept");
        }
    }

    /// `remove_nested_repo { workspace_id, path }` (section 2, 5.7 rule 8).
    /// `NOT_FOUND` for a workspace or a folder that is not there;
    /// `INVALID_ARGUMENT` for a path that leaves the workspace, that has a
    /// link as a part, or that `workspace.nested_reported` does not hold;
    /// `FAILED_PRECONDITION` while a turn of a chat of that workspace runs.
    /// Else the gitlink leaves the index (`git --literal-pathspecs rm
    /// --cached -f -- <path>`), the folder moves to
    /// `<root>/state/trash/<workspace_id>/<ms>-<n>/` with its `.git` renamed
    /// `git-removed`, and `origin.txt` beside it holds the path. It runs
    /// beside the other commands; its result is not stored.
    pub(crate) async fn remove_nested_repo(&self, remove: pb::RemoveNestedRepo) -> Result<(), EngineError> {
        let workspace = self.workspace(&remove.workspace_id)?;
        let path = remove.path;
        let parts = parts_of(&path).ok_or_else(|| EngineError::invalid("this path leaves the workspace"))?;
        if !self.store(|s| s.nested_reported(&workspace.workspace_id))?.contains(&path) {
            return Err(EngineError::invalid(
                "this path is not a git repository that the engine reported in this workspace",
            ));
        }
        if !self.running_chats_of(&workspace.workspace_id).is_empty() {
            return Err(failed(ErrorCode::FailedPrecondition, "a turn of a chat of this workspace runs"));
        }
        let project = self.project(&workspace.project_id)?;
        let folder = workspace_folder(self.paths(), &project, &workspace);
        // No checkpoint of this workspace between the index and the move.
        let line = self.checkpoint_line(&workspace.workspace_id);
        let _one_at_a_time = line.lock().await;
        if !self.running_chats_of(&workspace.workspace_id).is_empty() {
            return Err(failed(ErrorCode::FailedPrecondition, "a turn of a chat of this workspace runs"));
        }
        // Again in the line: a click that came at the same moment moved it
        // already, and took it out of the list first (E59 checker, finding
        // 13). That is the answer of a path that the list does not hold,
        // never `NOT_FOUND` for a folder that the engine moved itself.
        if !self.store(|s| s.nested_reported(&workspace.workspace_id))?.contains(&path) {
            return Err(EngineError::invalid(
                "this path is not a git repository that the engine reported in this workspace",
            ));
        }
        // Again at the click: a later turn can have swapped a part for a link.
        let resolved = {
            let (folder, parts) = (folder.clone(), parts.iter().map(|part| part.to_os_string()).collect::<Vec<_>>());
            tokio::task::spawn_blocking(move || resolve(&folder, &parts.iter().map(|part| part.as_os_str()).collect::<Vec<_>>()))
                .await
                .map_err(|error| EngineError::internal("the path of a repository", error))??
        };
        if project.kind == pb::ProjectKind::Git {
            let (tools, env) = (self.tools()?, self.project_env(&project)?);
            let listed = run(&tools.git, &["ls-files", "-s", "-z", "--", &path], &folder, &env, TOOL_TIMEOUT)
                .await?
                .ok("git ls-files -s")?;
            if gitlinks_of(listed.stdout.as_bytes()).contains(&path) {
                run(
                    &tools.git,
                    &["rm", "--cached", "-f", "-q", "--", &path],
                    &folder,
                    &env,
                    TOOL_TIMEOUT,
                )
                .await?
                .ok("git rm --cached")?;
            }
        }
        // Out of the list before the folder goes: at no moment is the
        // folder gone while the list still offers it, so the button never
        // answers NOT_FOUND for a repository that it removed (E59 checker,
        // finding 13). A move that fails puts it back.
        let reported = |keep: bool| {
            self.store(|s| {
                let mut reported = s.nested_reported(&workspace.workspace_id)?;
                reported.retain(|reported| *reported != path);
                if keep {
                    reported.push(path.clone());
                }
                s.set_nested_reported(&workspace.workspace_id, &reported)
            })
        };
        reported(false)?;
        let trash = self.paths().state().join("trash").join(&workspace.workspace_id);
        let origin = path.clone();
        let moved = tokio::task::spawn_blocking(move || move_to_trash(&resolved, &trash, &origin))
            .await
            .map_err(|error| EngineError::internal("the move of a repository", error))
            .and_then(|moved| {
                moved.map_err(|error| {
                    tracing::error!(%error, "a git repository of a workspace could not be moved to the trash");
                    failed(
                        ErrorCode::ToolFailed,
                        "the folder could not be moved to the trash. The log of the engine has the cause",
                    )
                })
            });
        let moved = match moved {
            Ok(moved) => moved,
            Err(error) => {
                if let Err(kept) = reported(true) {
                    tracing::error!(error = %kept, "a repository whose move failed could not be offered again");
                }
                return Err(error);
            }
        };
        tracing::info!(workspace = %workspace.workspace_id, to = %moved.display(), "a git repository inside a workspace went to the trash");
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn e59_the_lists_read_names_and_never_patterns() {
        let listed = b"100644 aaaa 0\tsrc/main.rs\x00160000 bbbb 0\tsub\x00160000 cccc 0\t*\x00160000 dddd 0\t:x y\x00";
        let links = gitlinks_of(listed);
        assert_eq!(links.into_iter().collect::<Vec<_>>(), ["*", ":x y", "sub"]);
        let dir = tempfile::tempdir().expect("temp dir");
        std::fs::create_dir_all(dir.path().join("inner/.git")).expect("a repository");
        std::fs::create_dir_all(dir.path().join("plain")).expect("a folder");
        std::fs::write(dir.path().join("gitfile"), "x").expect("a file");
        let others = untracked_of(dir.path(), b"inner/\0plain/\0gitfile\0");
        assert_eq!(others.into_iter().collect::<Vec<_>>(), ["inner"]);
    }

    #[test]
    fn e59_only_a_repository_that_was_not_there_is_new() {
        let start = NestedRepos {
            gitlinks: ["kept".to_string()].into(),
            untracked: ["old".to_string()].into(),
        };
        let now = NestedRepos {
            gitlinks: ["kept".to_string(), "old".to_string()].into(),
            untracked: ["old".to_string(), "fresh".to_string()].into(),
        };
        // `old` was untracked and is a gitlink now: the agent staged it.
        assert_eq!(start.new_in(&now), ["fresh", "old"]);
        assert!(now.new_in(&now).is_empty());
    }

    #[test]
    fn e61_a_list_that_failed_leaves_the_last_good_lists_as_the_start() {
        let lists = |gitlinks: &[&str]| NestedRepos {
            gitlinks: gitlinks.iter().map(|path| path.to_string()).collect(),
            untracked: BTreeSet::new(),
        };
        // The first turn: the lists of now, kept.
        let (start, keep) = start_lists(None, Some(lists(&["a"])));
        assert_eq!(start, Some(lists(&["a"])));
        let kept = keep.expect("kept");
        assert!(kept.settled);
        // A start whose lists fail: the last good ones.
        assert_eq!(start_lists(Some(&kept), None), (Some(lists(&["a"])), None));
        // An end that failed: the next start takes the kept lists, not
        // the ones of now, which hold the repository of that turn.
        let unsettled = KeptRepos {
            last: lists(&["a"]),
            settled: false,
        };
        let (start, keep) = start_lists(Some(&unsettled), Some(lists(&["a", "new"])));
        assert_eq!(start, Some(lists(&["a"])));
        assert!(keep.is_none(), "kept until an end list succeeds");
        assert_eq!(start_lists(None, None), (None, None));
    }

    #[test]
    fn e59_a_path_that_leaves_the_workspace() {
        for bad in ["", "/etc", "../x", "a/../b", "./a", "a\0b"] {
            assert!(parts_of(bad).is_none(), "{bad:?}");
        }
        assert_eq!(parts_of("a/b").map(|parts| parts.len()), Some(2));
    }

    #[test]
    fn e59_a_link_in_the_path_is_refused_at_the_click() {
        let dir = tempfile::tempdir().expect("temp dir");
        std::fs::create_dir_all(dir.path().join("real/sub")).expect("folders");
        std::os::unix::fs::symlink(dir.path().join("real"), dir.path().join("link")).expect("link");
        fn parts(path: &str) -> Vec<&OsStr> {
            parts_of(path).expect("parts")
        }
        assert_eq!(
            resolve(dir.path(), &parts("link/sub")).map_err(|error| error.code),
            Err(ErrorCode::InvalidArgument)
        );
        assert_eq!(
            resolve(dir.path(), &parts("real/none")).map_err(|error| error.code),
            Err(ErrorCode::NotFound)
        );
        assert!(resolve(dir.path(), &parts("real/sub")).is_ok());
    }

    #[test]
    fn e59_the_trash_holds_the_folder_its_origin_and_no_git() {
        let dir = tempfile::tempdir().expect("temp dir");
        let from = dir.path().join("w/sub");
        std::fs::create_dir_all(from.join(".git")).expect("a repository");
        std::fs::write(from.join("a.txt"), "a").expect("a file");
        let trash = dir.path().join("trash/ws");
        let moved = move_to_trash(&from, &trash, "sub").expect("moved");
        assert!(!from.exists());
        assert!(moved.join("git-removed").is_dir() && !moved.join(".git").exists());
        assert_eq!(
            std::fs::read_to_string(moved.with_file_name("origin.txt")).expect("origin"),
            "sub\n"
        );
        let mode = std::fs::metadata(moved.parent().expect("place"))
            .expect("meta")
            .permissions()
            .mode();
        assert_eq!(mode & 0o777, 0o700);
        // A second one in the same millisecond gets its own place.
        std::fs::create_dir_all(&from).expect("again");
        let again = move_to_trash(&from, &trash, "sub").expect("moved again");
        assert_ne!(again, moved);
    }
}
