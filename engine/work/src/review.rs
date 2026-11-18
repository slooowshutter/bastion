//! The lead's wiring of the commands of part 6 that a builder card does:
//! the files (card E42), the diff (card E43), the pushes and the pull
//! requests (card E44). CONTRACTS-6.md sections 2 to 5. And the search of
//! the files (card E901, CONTRACTS-9.md). This file finds the workspace,
//! checks its state and its project, and calls the card.

use std::os::unix::fs::DirBuilderExt;
use std::path::{Path, PathBuf};

use pitwall_core::EngineError;
use pitwall_protocol::pb;
use pitwall_protocol::pb::ErrorCode;
use pitwall_protocol::pb::command_result::Result as Outcome;
use pitwall_store::ProjectRow;

use crate::engine::{Engine, failed, workspace_env, workspace_folder};
use crate::{diff, files, git, pulls, search, shared};

/// A workspace that a command of part 6 works on.
struct Ready {
    workspace: pb::Workspace,
    project: ProjectRow,
    /// The worktree, or the main folder of a plain folder.
    folder: PathBuf,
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
        search::search_files(
            self.tools()?,
            &ready.folder,
            &ready.project,
            &env,
            &self.tmp_folder()?,
            &search.query,
        )
        .await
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

    pub(crate) async fn diff_workspace(&self, ask: pb::DiffWorkspace) -> Result<pb::WorkspaceDiff, EngineError> {
        let ready = self.ready_git(&ask.workspace_id)?;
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
        diff::diff_workspace(place, &tree).await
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
    /// login. Gives `<owner>/<name>` and the environment of the workspace.
    fn github(&self, ready: &Ready) -> Result<(String, Vec<(String, String)>), EngineError> {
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
        Ok((repo, workspace_env(self.paths(), &ready.project, &ready.workspace, &login)))
    }

    /// Gives `pull_request` when the branch has an open one, else `done`.
    pub(crate) async fn push_branch(&self, push: pb::PushBranch) -> Result<Outcome, EngineError> {
        let ready = self.ready_git(&push.workspace_id)?;
        let (repo, env) = self.github(&ready)?;
        let place = pulls::Place {
            tools: self.tools()?,
            worktree: &ready.folder,
            env: &env,
            repo: &repo,
            branch: &ready.workspace.branch,
            base_branch: &ready.project.settings.base_branch,
            tmp: &self.tmp_folder()?,
        };
        let pull_request = pulls::push_branch(place, push.force).await?;
        self.pushed(&ready.project.project_id, &ready.workspace.branch, pull_request.as_ref());
        Ok(match pull_request {
            Some(pull_request) => Outcome::PullRequest(pull_request),
            None => Outcome::Done(pb::Done {}),
        })
    }

    pub(crate) async fn create_pull_request(&self, create: pb::CreatePullRequest) -> Result<pb::PullRequest, EngineError> {
        let ready = self.ready_git(&create.workspace_id)?;
        let (repo, env) = self.github(&ready)?;
        let place = pulls::Place {
            tools: self.tools()?,
            worktree: &ready.folder,
            env: &env,
            repo: &repo,
            branch: &ready.workspace.branch,
            base_branch: &ready.project.settings.base_branch,
            tmp: &self.tmp_folder()?,
        };
        let made = pulls::create_pull_request(place, &create.title, &create.body, create.draft).await;
        // The push of step 2 can have worked when a later step failed.
        self.pushed(&ready.project.project_id, &ready.workspace.branch, made.as_ref().ok());
        made
    }
}
