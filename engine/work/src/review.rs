//! The lead's wiring of the commands of part 6 that a builder card does:
//! the files (card E42), the diff (card E43), the pushes and the pull
//! requests (card E44). CONTRACTS-6.md sections 2 to 5. And the search of
//! the files (card E901, CONTRACTS-9.md). This file finds the workspace,
//! checks its state and its project, and calls the card.

use std::os::unix::fs::DirBuilderExt;
use std::path::{Path, PathBuf};

use bastion_core::EngineError;
use bastion_core::limits::GIT_CAUSE_MAX_BYTES;
use bastion_protocol::ids::is_valid_id;
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_store::ProjectRow;

use crate::engine::{Engine, check_folder_access, failed, workspace_env, workspace_folder};
use crate::project_file::check_branch_name;
use crate::pulls::checked_merge;
use crate::{diff, files, git, pulls, search, shared};

pub(crate) mod activity;
mod artifacts;
mod commits;
mod workspace_check;
mod workspace_run;

/// The cause of a git failure that the app is told (CONTRACTS-17.md 2.2
/// rule 3): the last line that is not empty of what git printed, with the
/// worktree folder written as "the workspace" and the home folder as `~`,
/// cut to `GIT_CAUSE_MAX_BYTES` at a character boundary. `None` when the
/// error holds nothing that git printed: a time limit, a git that did not
/// start, a refusal or an error of the engine.
///
/// A git command that ends with a status that is not 0 gives
/// `TOOL_FAILED` with "<what> failed with status <n>: <what it printed>"
/// (`ToolRun::ok`, and `diff.rs`, which keeps all of stderr there).
pub(crate) fn git_cause(error: &EngineError, worktree: &Path, home: &Path) -> Option<String> {
    if error.code != ErrorCode::ToolFailed {
        return None;
    }
    let (_, after) = error.message.split_once(" failed with status ")?;
    let (_, said) = after.split_once(": ")?;
    let line = said.lines().map(str::trim).rfind(|line| !line.is_empty())?;
    let mut cause = line.to_string();
    // The worktree first: it can be inside the home folder. A folder with
    // no parent ("/" or an empty path) would replace every slash or every
    // gap.
    for (folder, name) in [(worktree, "the workspace"), (home, "~")] {
        if folder.parent().is_some() {
            cause = cause.replace(folder.to_string_lossy().as_ref(), name);
        }
    }
    cause.truncate(cause.floor_char_boundary(GIT_CAUSE_MAX_BYTES));
    Some(cause)
}

/// The git folder of the main clone of a workspace's project, found with
/// no git run: the `.git` file of the worktree names
/// `<git folder>/worktrees/<name>` (`git worktree add`). Else
/// `<main folder>/.git`. The file is read only when it is a plain file: an
/// agent can put a pipe there, whose read would wait for ever.
async fn main_git_folder(worktree: &Path, project: &ProjectRow) -> PathBuf {
    let dot_git = worktree.join(".git");
    let named = match tokio::fs::symlink_metadata(&dot_git).await {
        Ok(meta) if meta.is_file() => tokio::fs::read_to_string(&dot_git).await.ok(),
        _ => None,
    };
    named
        .as_deref()
        .and_then(|text| text.trim().strip_prefix("gitdir:"))
        .map(|own| worktree.join(own.trim()))
        .and_then(|own| {
            let worktrees = own.parent()?;
            let common = worktrees.parent()?;
            (worktrees.file_name()? == "worktrees").then(|| common.to_path_buf())
        })
        .unwrap_or_else(|| Path::new(&project.main_path).join(".git"))
}

/// A workspace that a command of part 6 works on.
struct Ready {
    workspace: pb::Workspace,
    project: ProjectRow,
    /// The worktree, or the main folder of a plain folder.
    folder: PathBuf,
}

/// A workspace of a GitHub project, ready for a command of 5.7.
struct OnGithub {
    ready: Ready,
    login: String,
    repo: String,
    env: Vec<(String, String)>,
    tmp: PathBuf,
}

impl OnGithub {
    fn place<'a>(&'a self, tools: &'a crate::tools::Tools) -> pulls::Place<'a> {
        pulls::Place {
            tools,
            worktree: &self.ready.folder,
            env: &self.env,
            repo: &self.repo,
            branch: &self.ready.workspace.branch,
            base_branch: &self.ready.project.settings.base_branch,
            tmp: &self.tmp,
        }
    }
}

fn same_workspace(workspace: &pb::Workspace, target: &pb::PullMergeTarget) -> bool {
    workspace.workspace_id == target.workspace_id
        && workspace.created_ms == target.workspace_created_ms
        && workspace.project_id == target.project_id
        && workspace.branch == target.branch
        && workspace.state == pb::WorkspaceState::Ready as i32
        && workspace.archived_ms == 0
        && workspace.moved_ms == 0
        && workspace.moved_to_host_id.is_empty()
        && workspace.move_id.is_empty()
}

fn same_project(project: &ProjectRow, target: &pb::PullMergeTarget) -> bool {
    !project.chief
        && project.kind == pb::ProjectKind::Git
        && project.project_id == target.project_id
        && project.created_ms == target.project_created_ms
        && project.organization_id == target.organization_id
        && pulls::github_repo(&project.origin_url).as_deref() == Some(target.repo.as_str())
}

fn merge_changed() -> EngineError {
    failed(ErrorCode::FailedPrecondition, checked_merge::CHANGED)
}

impl Engine {
    /// The workspace, when it is `READY` (the table of CONTRACTS-6.md
    /// section 2). `NOT_FOUND` for no such workspace.
    fn ready(&self, workspace_id: &str) -> Result<Ready, EngineError> {
        let workspace = self.workspace(workspace_id)?;
        if workspace.state != pb::WorkspaceState::Ready as i32 {
            return Err(failed(ErrorCode::FailedPrecondition, "this workspace is not ready"));
        }
        let project = self.project(&workspace.project_id)?;
        let folder = workspace_folder(self.paths(), &project, &workspace);
        Ok(Ready {
            workspace,
            project,
            folder,
        })
    }

    /// As `ready`, for a command that needs a branch: a project of kind
    /// `FOLDER` is refused.
    fn ready_git(&self, workspace_id: &str) -> Result<Ready, EngineError> {
        let ready = self.ready(workspace_id)?;
        if ready.project.kind != pb::ProjectKind::Git {
            return Err(failed(ErrorCode::FailedPrecondition, "a plain folder has no branch"));
        }
        Ok(ready)
    }

    /// Before git runs in a workspace of a git project: a look at its
    /// worktree folder, then at the git folder of its project's main clone,
    /// with `check_folder_access` (CONTRACTS-17.md 2.2 rule 1). A folder
    /// that macOS holds back then ends the command within
    /// `FOLDER_ACCESS_WAIT`, with a text that says where to allow bastiond,
    /// where git would wait `TOOL_TIMEOUT` for each command (bug 7). The
    /// caller looks before it waits for the line of the workspace.
    pub(crate) async fn look_before_git(&self, worktree: &Path, project: &ProjectRow) -> Result<(), EngineError> {
        let home = &self.inner.options.home;
        check_folder_access(worktree, home).await?;
        check_folder_access(&main_git_folder(worktree, project).await, home).await
    }

    /// `state/tmp`, made when it is missing (mode 0700: a body of a pull
    /// request passes through it).
    pub(crate) fn tmp_folder(&self) -> Result<PathBuf, EngineError> {
        let tmp = self.paths().tmp();
        std::fs::DirBuilder::new()
            .recursive(true)
            .mode(0o700)
            .create(&tmp)
            .map_err(|error| EngineError::internal("the folder state/tmp", error))?;
        Ok(tmp)
    }

    // ------------------------------------------------------- files (E42)

    pub(crate) async fn list_files(&self, list: pb::ListFiles) -> Result<pb::FileList, EngineError> {
        let ready = self.ready(&list.workspace_id)?;
        let env = self.project_env(&ready.project)?;
        files::list_files(self.tools()?, &ready.folder, &ready.project, &env, &self.tmp_folder()?, &list.after).await
    }

    pub(crate) async fn read_file(&self, read: pb::ReadFile) -> Result<pb::FileContent, EngineError> {
        let ready = self.ready(&read.workspace_id)?;
        files::read_file(&ready.folder, &ready.project, &read).await
    }

    /// The result is stored for the `command_id` (`Engine::is_stored`): a
    /// client that sends the same write again after a cut gets the first
    /// answer, not a conflict with its own write (3.4 rule 7).
    pub(crate) async fn write_file(&self, write: pb::WriteFile) -> Result<pb::FileContent, EngineError> {
        let ready = self.ready(&write.workspace_id)?;
        // Part 30 (CONTRACTS-30.md 4.2): nothing is written where Chief reads.
        crate::chief::home::refuse_own(&ready.project)?;
        if ready.project.kind == pb::ProjectKind::Git {
            self.exclude_write_files(&ready.project).await;
        }
        files::write_file(&ready.folder, &ready.project, &write).await
    }

    /// Git ignores the temporary file of a write, also one that a crash
    /// left (3.4 rule 3, and CONTRACTS-2.md 6.5).
    // ponytail: one git run and one read of the exclude file for each
    // write. A set of the projects that have the line, if a save ever
    // feels slow.
    async fn exclude_write_files(&self, project: &ProjectRow) {
        let added = async {
            let env = self.project_env(project)?;
            let common = git::common_dir(self.tools()?, Path::new(&project.main_path), &env).await?;
            shared::add_exclude_line(&common.join("info/exclude"), files::WRITE_EXCLUDE)
        };
        // The write goes on: a leftover that git shows is better than a
        // file that cannot be saved.
        if let Err(error) = added.await {
            tracing::warn!(%error, project = %project.name, "the exclude file could not get the line of the write files");
        }
    }

    // ----------------------------------------------------- search (E901)

    /// Refused unless the workspace is `READY`, as `list_files`
    /// (CONTRACTS-9.md section 1).
    pub(crate) async fn search_files(&self, search: pb::SearchFiles) -> Result<pb::SearchResults, EngineError> {
        let ready = self.ready(&search.workspace_id)?;
        let env = self.project_env(&ready.project)?;
        search::search_files(self.tools()?, &ready.folder, &ready.project, &env, &search.query).await
    }

    // -------------------------------------------------------- diff (E43)

    /// The worktree tree of now, with an error that holds nothing of what
    /// git printed.
    async fn tree_for_diff(&self, ready: &Ready) -> Result<crate::checkpoint::WorktreeTree, EngineError> {
        self.worktree_tree(&ready.workspace, &ready.project)
            .await
            .map_err(|error| match error.code {
                ErrorCode::ToolFailed | ErrorCode::Internal => {
                    tracing::warn!(%error, workspace = %ready.workspace.workspace_id, "the worktree tree could not be made");
                    failed(ErrorCode::ToolFailed, diff::DIFF_FAILED)
                }
                _ => error,
            })
    }

    /// A failure of git in `diff_workspace`: `TOOL_FAILED` with
    /// `DIFF_FAILED`, then ": " and the cause that git gave, when it gave
    /// one (CONTRACTS-17.md 2.2 rule 3). The whole error goes to the log.
    fn diff_failed_with_cause(&self, error: EngineError, ready: &Ready) -> EngineError {
        match error.code {
            ErrorCode::ToolFailed | ErrorCode::Internal => {
                tracing::warn!(%error, workspace = %ready.workspace.workspace_id, "a git command of the diff failed");
                let text = match git_cause(&error, &ready.folder, &self.inner.options.home) {
                    Some(cause) => format!("{}: {cause}", diff::DIFF_FAILED),
                    None => diff::DIFF_FAILED.to_string(),
                };
                failed(ErrorCode::ToolFailed, text)
            }
            _ => error,
        }
    }

    pub(crate) async fn diff_workspace(&self, ask: pb::DiffWorkspace) -> Result<pb::WorkspaceDiff, EngineError> {
        let ready = self.ready_git(&ask.workspace_id)?;
        // Before the wait for the line of the workspace, which a checkpoint
        // that waits for macOS can hold (CONTRACTS-17.md 2.2 rule 2).
        self.look_before_git(&ready.folder, &ready.project).await?;
        let tree = self
            .worktree_tree(&ready.workspace, &ready.project)
            .await
            .map_err(|error| self.diff_failed_with_cause(error, &ready))?;
        let env = self.project_env(&ready.project)?;
        let place = diff::Place {
            tools: self.tools()?,
            worktree: &ready.folder,
            env: &env,
            base_branch: &ready.project.settings.base_branch,
            has_origin: !ready.project.origin_url.is_empty(),
            tmp: &self.tmp_folder()?,
        };
        diff::workspace_diff(place, &tree)
            .await
            .map_err(|error| self.diff_failed_with_cause(error, &ready))
    }

    pub(crate) async fn diff_file(&self, ask: pb::DiffFile) -> Result<pb::FileDiff, EngineError> {
        let ready = self.ready_git(&ask.workspace_id)?;
        // The cheap refusal first: a bad path makes no tree.
        files::check_path(&ask.path)?;
        if !ask.old_path.is_empty() {
            files::check_path(&ask.old_path)?;
        }
        let tree = self.tree_for_diff(&ready).await?;
        let env = self.project_env(&ready.project)?;
        let place = diff::Place {
            tools: self.tools()?,
            worktree: &ready.folder,
            env: &env,
            base_branch: &ready.project.settings.base_branch,
            has_origin: !ready.project.origin_url.is_empty(),
            tmp: &self.tmp_folder()?,
        };
        diff::diff_file(place, &tree.tree_id, &ask.path, &ask.old_path).await
    }

    // ------------------------------------- pushes and pull requests (E44)

    /// What 5.1 asks of a workspace before a push: a GitHub origin and a
    /// login. Resolve both the environment and its login from the same observation.
    fn on_github(&self, workspace_id: &str) -> Result<OnGithub, EngineError> {
        let ready = self.ready_git(workspace_id)?;
        let repo = pulls::github_repo(&ready.project.origin_url)
            .ok_or_else(|| failed(ErrorCode::FailedPrecondition, "this project has no GitHub origin"))?;
        // `git push origin :` would push every branch that origin has.
        if ready.workspace.branch.is_empty() {
            return Err(failed(ErrorCode::FailedPrecondition, "this workspace has no branch"));
        }
        let login = self.login_of(&ready.project.organization_id)?;
        if login.is_empty() {
            return Err(failed(
                ErrorCode::FailedPrecondition,
                "the organization of this project has no GitHub login",
            ));
        }
        let env = workspace_env(self.paths(), &ready.project, &ready.workspace, &login);
        Ok(OnGithub {
            ready,
            login,
            repo,
            env,
            tmp: self.paths().tmp(),
        })
    }

    // Keep the existing commands' temporary-folder precondition. Preparing a
    // checked merge reads its answer in memory without creating a folder.
    fn github_command(&self, workspace_id: &str) -> Result<OnGithub, EngineError> {
        let on = self.on_github(workspace_id)?;
        self.tmp_folder()?;
        Ok(on)
    }

    /// Gives `pull_request` when the branch has an open one, else `done`.
    pub(crate) async fn push_branch(&self, push: pb::PushBranch) -> Result<Outcome, EngineError> {
        let on = self.github_command(&push.workspace_id)?;
        let pull_request = pulls::push_branch(on.place(self.tools()?), push.force).await?;
        self.inner.activity.pushed(&on.ready);
        self.pushed(&on.ready.project.project_id, &on.ready.workspace.branch, pull_request.as_ref());
        Ok(match pull_request {
            Some(pull_request) => Outcome::PullRequest(pull_request),
            None => Outcome::Done(pb::Done {}),
        })
    }

    pub(crate) async fn create_pull_request(&self, create: pb::CreatePullRequest) -> Result<pb::PullRequest, EngineError> {
        let on = self.github_command(&create.workspace_id)?;
        let made = pulls::create(on.place(self.tools()?), None, &create.title, &create.body, create.draft, |number| {
            self.inner.activity.opened(&on.ready, number);
        })
        .await;
        // The push of step 2 can have worked when a later step failed.
        self.pushed(&on.ready.project.project_id, &on.ready.workspace.branch, made.as_ref().ok());
        made
    }

    // ------------------------------- merge and details (CONTRACTS-6.md 5.7)

    /// 5.7.1. The `git:` streams show the merged pull request at once.
    pub(crate) async fn merge_pull_request(&self, merge: pb::MergePullRequest) -> Result<pb::PullRequest, EngineError> {
        let on = self.github_command(&merge.workspace_id)?;
        let merged = pulls::merge_pull_request(on.place(self.tools()?), merge.method).await?;
        self.pushed(&on.ready.project.project_id, &on.ready.workspace.branch, Some(&merged));
        Ok(merged)
    }

    /// Recheck the whole binding under a single store lock. Publishing under
    /// that lock keeps a replaced workspace from inheriting this readback.
    async fn current_merge(
        &self,
        target: &pb::PullMergeTarget,
        publish: Option<(pb::PullRequest, Vec<pb::CheckTiming>)>,
    ) -> Result<(), EngineError> {
        let target = target.clone();
        self.store_blocking(move |engine| {
            let current = engine.store(|store| {
                if !store
                    .workspace(&target.workspace_id)?
                    .is_some_and(|row| same_workspace(&row, &target))
                    || !store.project(&target.project_id)?.is_some_and(|row| same_project(&row, &target))
                    || !store
                        .organization(&target.organization_id)?
                        .is_some_and(|row| row.git_login_id == target.git_login_id)
                    || store.git_login(&target.git_login_id)?.is_none()
                {
                    return Ok(false);
                }
                if let Some((pull, timings)) = publish {
                    engine.record_pull(&target.project_id, &target.branch, Some(&pull), timings, false);
                }
                Ok(true)
            })?;
            if !current {
                return Err(merge_changed());
            }
            Ok(())
        })
        .await
    }

    async fn verify_merge(
        &self,
        ask: pb::PreparePullMerge,
        approved: Option<&pb::PullMergeTarget>,
    ) -> Result<(OnGithub, pb::PullMergeTarget), EngineError> {
        if !is_valid_id(&ask.workspace_id) || ask.workspace_created_ms == 0 || ask.number == 0 {
            return Err(EngineError::invalid("Choose a workspace and an open pull request."));
        }
        let id = ask.workspace_id.clone();
        let on = self.store_blocking(move |engine| engine.on_github(&id)).await?;
        let project = &on.ready.project;
        let workspace = &on.ready.workspace;
        let mut target = approved.cloned().unwrap_or_else(|| pb::PullMergeTarget {
            workspace_id: ask.workspace_id,
            workspace_created_ms: ask.workspace_created_ms,
            project_id: project.project_id.clone(),
            project_created_ms: project.created_ms,
            organization_id: project.organization_id.clone(),
            git_login_id: on.login.clone(),
            repo: on.repo.clone(),
            branch: workspace.branch.clone(),
            number: ask.number,
            ..Default::default()
        });
        if !same_workspace(workspace, &target)
            || !same_project(project, &target)
            || on.login != target.git_login_id
            || !is_valid_id(&target.git_login_id)
            || !is_valid_id(&target.organization_id)
            || !is_valid_id(&target.project_id)
            || target.project_created_ms == 0
            || check_branch_name(&target.branch).is_err()
        {
            return Err(merge_changed());
        }
        (target.base, target.head) = checked_merge::verify(on.place(self.tools()?), target.number).await?;
        if approved.is_some_and(|expected| *expected != target) {
            return Err(merge_changed());
        }
        self.current_merge(&target, None).await?;
        Ok((on, target))
    }

    pub(crate) async fn prepare_pull_merge(&self, ask: pb::PreparePullMerge) -> Result<pb::PullMergeTarget, EngineError> {
        Ok(self.verify_merge(ask, None).await?.1)
    }

    pub(crate) async fn confirm_pull_merge(&self, ask: pb::ConfirmPullMerge) -> Result<pb::PullRequest, EngineError> {
        let flag = pulls::merge_flag(ask.method).ok_or_else(|| EngineError::invalid("the merge method is missing"))?;
        let target = ask.target.ok_or_else(|| EngineError::invalid("Review the pull request first."))?;
        if check_branch_name(&target.base).is_err() || !pulls::valid_head(&target.head) {
            return Err(EngineError::invalid("Review the pull request first."));
        }
        let request = pb::PreparePullMerge {
            workspace_id: target.workspace_id.clone(),
            workspace_created_ms: target.workspace_created_ms,
            number: target.number,
        };
        let (on, _) = self.verify_merge(request, Some(&target)).await?;
        let (pull, timings) = checked_merge::merge(on.place(self.tools()?), &target, flag).await?;
        self.current_merge(&target, Some((pull.clone(), timings)))
            .await
            .map_err(checked_merge::uncertain)?;
        Ok(pull)
    }

    /// 5.7.2. What it read goes to the `git:` streams too: it is fresh.
    pub(crate) async fn read_pull_request(&self, read: pb::ReadPullRequest) -> Result<pb::PullRequestDetails, EngineError> {
        let on = self.github_command(&read.workspace_id)?;
        let (details, timings) = pulls::read_with_timings(on.place(self.tools()?)).await?;
        self.observed_pull(
            &on.ready.project.project_id,
            &on.ready.workspace.branch,
            details.pull_request.as_ref(),
            timings,
        );
        Ok(details)
    }

    /// 5.7.3. Gives `pull_request`, or `done` when the branch has none.
    // ponytail: `observed_pull` keeps the last round's review when this read gives
    // none; a review that GitHub dropped shows until the next round, at
    // most `PR_INTERVAL` later.
    pub(crate) async fn refresh_pull_request(&self, refresh: pb::RefreshPullRequest) -> Result<Outcome, EngineError> {
        let on = self.github_command(&refresh.workspace_id)?;
        let (pull_request, timings) = pulls::refresh_with_timings(on.place(self.tools()?)).await?;
        self.observed_pull(
            &on.ready.project.project_id,
            &on.ready.workspace.branch,
            pull_request.as_ref(),
            timings,
        );
        Ok(match pull_request {
            Some(pull_request) => Outcome::PullRequest(pull_request),
            None => Outcome::Done(pb::Done {}),
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tool_failed(message: &str) -> EngineError {
        EngineError::new(ErrorCode::ToolFailed, message)
    }

    #[test]
    fn e1701_the_cause_is_the_last_line_that_git_printed() {
        let (worktree, home) = (Path::new("/Users/ana/pw/w/7f3a"), Path::new("/Users/ana"));
        let cause = |message: &str| git_cause(&tool_failed(message), worktree, home);
        // `ToolRun::ok` with one line, and with several and blank ones.
        assert_eq!(
            cause("git write-tree failed with status 128: fatal: not a git repository").as_deref(),
            Some("fatal: not a git repository")
        );
        assert_eq!(
            cause("git -c failed with status 1: warning: one\n\nerror: two: three\n  \n").as_deref(),
            Some("error: two: three")
        );
        assert_eq!(cause("git add failed with status signal: killed").as_deref(), Some("killed"));
        // Nothing that git printed: no cause.
        assert_eq!(cause("git add failed with status 1: "), None);
        assert_eq!(cause("git add did not end in 120 seconds"), None);
        assert_eq!(cause("git did not start: No such file or directory (os error 2)"), None);
        let refused = EngineError::new(ErrorCode::FailedPrecondition, "a failed with status 1: b");
        assert_eq!(git_cause(&refused, worktree, home), None);
    }

    #[test]
    fn e1701_the_cause_names_the_workspace_and_the_home_folder_and_no_path_of_the_host() {
        let (worktree, home) = (Path::new("/Users/ana/pw/w/7f3a"), Path::new("/Users/ana"));
        let message = "git add failed with status 128: fatal: Unable to create '/Users/ana/Documents/Code/demo/.git/worktrees/7f3a/index.lock': File exists. (in /Users/ana/pw/w/7f3a/src)";
        assert_eq!(
            git_cause(&tool_failed(message), worktree, home).as_deref(),
            Some("fatal: Unable to create '~/Documents/Code/demo/.git/worktrees/7f3a/index.lock': File exists. (in the workspace/src)")
        );
        // A home folder of "/" or none replaces nothing.
        let said = "git add failed with status 1: fatal: /a/b";
        for home in [Path::new("/"), Path::new("")] {
            assert_eq!(git_cause(&tool_failed(said), Path::new(""), home).as_deref(), Some("fatal: /a/b"));
        }
    }

    #[test]
    fn e1701_the_cause_is_cut_at_a_character_boundary() {
        let line = format!("fatal: {}", "\u{e9}".repeat(400));
        let message = format!("git diff failed with status 128: {line}");
        let cause = git_cause(&tool_failed(&message), Path::new("/w"), Path::new("/h")).expect("a cause");
        // "fatal: " is 7 bytes, each "é" 2: 146 of them fit.
        assert_eq!(cause.len(), 299);
        assert!(line.starts_with(&cause));
        let short = format!("git diff failed with status 128: {}", "x".repeat(GIT_CAUSE_MAX_BYTES));
        let cause = git_cause(&tool_failed(&short), Path::new("/w"), Path::new("/h")).expect("a cause");
        assert_eq!(cause.len(), GIT_CAUSE_MAX_BYTES);
    }

    #[tokio::test]
    async fn e1701_the_git_folder_of_the_main_clone_is_read_from_the_worktree() {
        let dir = tempfile::tempdir().expect("temp dir");
        let worktree = dir.path().join("w");
        std::fs::create_dir_all(&worktree).expect("folder");
        let project = ProjectRow {
            project_id: "p".to_string(),
            name: "demo".to_string(),
            organization_id: "o".to_string(),
            kind: pb::ProjectKind::Git,
            origin_url: String::new(),
            main_path: "/Users/ana/Documents/Code/demo".to_string(),
            settings: pb::ProjectSettings::default(),
            branch_prefix: String::new(),
            created_ms: 1,
            chief: false,
        };
        let fallback = PathBuf::from("/Users/ana/Documents/Code/demo/.git");
        // No `.git`, and a `.git` folder: the main folder's.
        assert_eq!(main_git_folder(&worktree, &project).await, fallback);
        std::fs::create_dir_all(worktree.join(".git")).expect("folder");
        assert_eq!(main_git_folder(&worktree, &project).await, fallback);
        std::fs::remove_dir(worktree.join(".git")).expect("remove");
        // The file of `git worktree add`, also of a main clone that is a
        // worktree itself, and a relative one.
        let cases = [
            ("gitdir: /x/demo/.git/worktrees/7f3a\n", PathBuf::from("/x/demo/.git")),
            ("gitdir: /x/repo.git/worktrees/w2", PathBuf::from("/x/repo.git")),
            ("gitdir: ../main/.git/worktrees/w", worktree.join("../main/.git")),
            ("gitdir: /x/demo/.git/modules/sub", fallback.clone()),
            ("not a gitdir line", fallback.clone()),
        ];
        for (text, found) in cases {
            std::fs::write(worktree.join(".git"), text).expect("write");
            assert_eq!(main_git_folder(&worktree, &project).await, found, "{text}");
        }
        // A pipe, whose read would wait for a writer, is not read.
        std::fs::remove_file(worktree.join(".git")).expect("remove");
        let made = std::process::Command::new("mkfifo")
            .arg(worktree.join(".git"))
            .status()
            .expect("mkfifo runs");
        assert!(made.success());
        let found = tokio::time::timeout(std::time::Duration::from_secs(5), main_git_folder(&worktree, &project)).await;
        assert_eq!(found.expect("no wait for a writer"), fallback);
    }
}
