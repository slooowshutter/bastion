//! Card E31 (lead). The steps of `create_workspace`, their order, their
//! intent, the retry and the discard (CONTRACTS-2.md section 6).

use std::collections::HashSet;
use std::path::Path;
use std::sync::Arc;

use pitwall_core::{EngineError, limits};
use pitwall_protocol::ids::new_id;
use pitwall_protocol::pb;
use pitwall_protocol::pb::host_event::Event;
use pitwall_protocol::pb::{ErrorCode, WorkspaceState, WorkspaceStep};
use pitwall_store::ProjectRow;
use pitwall_term::registry::OpenSpec;
use tokio::sync::Mutex as AsyncMutex;

use crate::engine::{Engine, copy_step, failed, now_ms, workspace_env};
use crate::{git, names, project_file, shared};

/// The steps in their order.
const STEPS: [WorkspaceStep; 7] = [
    WorkspaceStep::Name,
    WorkspaceStep::Worktree,
    WorkspaceStep::Copy,
    WorkspaceStep::Shared,
    WorkspaceStep::Context,
    WorkspaceStep::Ports,
    WorkspaceStep::Setup,
];

/// What a workspace starts from, kept in `start_ref` of its row until the
/// step WORKTREE turns it into a real ref: "", "branch:<name>", "pr:<n>" or
/// "ws:<workspace_id>". So a retry after a crash still knows it.
fn start_text(start: &Option<pb::create_workspace::Start>) -> String {
    match start {
        None => String::new(),
        Some(pb::create_workspace::Start::Branch(name)) => format!("branch:{name}"),
        Some(pb::create_workspace::Start::PullRequest(number)) => format!("pr:{number}"),
        Some(pb::create_workspace::Start::WorkspaceId(id)) => format!("ws:{id}"),
        // Card E49 (CONTRACTS-6.md section 13). `create_workspace` refuses it until then.
        Some(pb::create_workspace::Start::ExistingBranch(name)) => format!("existing:{name}"),
    }
}

impl Engine {
    /// The line of a project: one workspace at a time in NAME and
    /// WORKTREE, and a fetch of the `git:` stream waits in it too.
    pub(crate) fn line(&self, project_id: &str) -> Arc<AsyncMutex<()>> {
        match self.inner.lines.lock() {
            Ok(mut lines) => lines.entry(project_id.to_string()).or_default().clone(),
            // A poisoned map only costs the order, not the work.
            Err(_) => Arc::default(),
        }
    }

    pub(crate) async fn create_workspace(&self, create: pb::CreateWorkspace) -> Result<pb::Workspace, EngineError> {
        let project = self.project(&create.project_id)?;
        if project.kind != pb::ProjectKind::Git {
            return Err(failed(
                ErrorCode::FailedPrecondition,
                "a plain folder has one workspace, and it cannot get more",
            ));
        }
        match &create.start {
            Some(pb::create_workspace::Start::Branch(name)) => project_file::check_branch_name(name)?,
            Some(pb::create_workspace::Start::WorkspaceId(id)) => {
                let other = self.workspace(id)?;
                if other.project_id != project.project_id || other.branch.is_empty() {
                    return Err(EngineError::not_found("no workspace of this project with that ID and a branch"));
                }
            }
            // Card E49 (CONTRACTS-6.md section 13) builds this start.
            Some(pb::create_workspace::Start::ExistingBranch(_)) => {
                return Err(EngineError::internal(
                    "create_workspace",
                    "the start existing_branch is not built yet (card E49)",
                ));
            }
            _ => {}
        }
        if self.store(|s| s.count_workspaces_in(WorkspaceState::Creating))? >= limits::WORKSPACES_CREATING_MAX {
            return Err(failed(
                ErrorCode::LimitExceeded,
                "too many workspaces are being made at this moment",
            ));
        }
        let workspace = pb::Workspace {
            workspace_id: new_id(),
            project_id: project.project_id.clone(),
            start_ref: start_text(&create.start),
            state: WorkspaceState::Creating as i32,
            step: WorkspaceStep::Name as i32,
            created_ms: now_ms(),
            ..Default::default()
        };
        self.store(|s| s.insert_workspace(&workspace))?;
        self.begin(workspace.clone(), false)?;
        Ok(workspace)
    }

    pub(crate) async fn retry_workspace(&self, workspace_id: &str) -> Result<pb::Workspace, EngineError> {
        let mut workspace = self.workspace(workspace_id)?;
        if workspace.state != WorkspaceState::Failed as i32 {
            return Err(failed(
                ErrorCode::FailedPrecondition,
                "only a workspace that failed can be tried again",
            ));
        }
        workspace.state = WorkspaceState::Creating as i32;
        workspace.error = None;
        if workspace.step == WorkspaceStep::Unspecified as i32 {
            workspace.step = WorkspaceStep::Name as i32;
        }
        self.store(|s| s.update_workspace(&workspace))?;
        self.begin(workspace.clone(), true)?;
        Ok(workspace)
    }

    /// Writes the intent and starts the steps as a task of the engine.
    fn begin(&self, workspace: pb::Workspace, again: bool) -> Result<(), EngineError> {
        let intent = self.store(|s| s.open_intent("create_workspace", &workspace.workspace_id, now_ms()))?;
        self.publish_workspace(&workspace);
        let engine = self.clone();
        tokio::spawn(async move {
            let id = workspace.workspace_id.clone();
            let result = engine.steps(workspace, &intent, again).await;
            if let Err(error) = &result {
                tracing::warn!(%error, workspace_id = %id, "a workspace was not made");
                // The row keeps the step where it stopped.
                match engine.workspace(&id) {
                    Ok(mut failed_one) => {
                        failed_one.state = WorkspaceState::Failed as i32;
                        failed_one.error = Some(error.to_pb());
                        if let Err(store_error) = engine.store(|s| s.update_workspace(&failed_one)) {
                            tracing::error!(%store_error, "the failed state of a workspace could not be written");
                        }
                        engine.publish_workspace(&failed_one);
                    }
                    Err(gone) => tracing::warn!(%gone, "the workspace was removed while its steps ran"),
                }
            }
            if let Err(error) = engine.store(|s| s.close_intent(&intent, now_ms())) {
                tracing::error!(%error, "the intent of a workspace could not be closed");
            }
        });
        Ok(())
    }

    /// Runs the steps from the step of the row to the end.
    async fn steps(&self, mut workspace: pb::Workspace, intent: &str, again: bool) -> Result<(), EngineError> {
        // The settings of this moment: the project file is read again.
        let project = self.refresh_project(self.project(&workspace.project_id)?).await?;
        let main = Path::new(&project.main_path).to_path_buf();
        let worktree = self.paths().workspace(&workspace.workspace_id);
        let env = self.project_env(&project)?;
        let first = workspace.step;
        for step in STEPS.into_iter().filter(|step| *step as i32 >= first) {
            workspace.step = step as i32;
            self.store(|s| s.update_workspace(&workspace))?;
            self.store(|s| s.set_intent_step(intent, step as u32))?;
            self.publish_workspace(&workspace);
            // Only the step that failed is "again": the ones after it run
            // for the first time.
            let again = again && step as i32 == first;
            match step {
                WorkspaceStep::Name => {
                    let line = self.line(&project.project_id);
                    let _turn = line.lock().await;
                    if workspace.name.is_empty() {
                        let name = self.pick_name(&project, &env).await?;
                        workspace.branch = format!("{}{name}", project.branch_prefix);
                        workspace.name = name;
                        self.store(|s| s.use_name(&project.project_id, &workspace.name))?;
                        self.store(|s| s.update_workspace(&workspace))?;
                    }
                }
                WorkspaceStep::Worktree => {
                    let line = self.line(&project.project_id);
                    let _turn = line.lock().await;
                    workspace.start_ref = self.find_start(&project, &workspace, &env).await?;
                    self.store(|s| s.update_workspace(&workspace))?;
                    std::fs::create_dir_all(self.paths().workspaces())
                        .map_err(|error| EngineError::internal("the folder of the workspaces", error))?;
                    git::worktree_add(
                        self.tools()?,
                        &main,
                        &worktree,
                        &workspace.branch,
                        &workspace.start_ref,
                        again,
                        &env,
                    )
                    .await?;
                }
                WorkspaceStep::Copy => copy_step(self, &project, &worktree, false).await?,
                WorkspaceStep::Shared => {
                    let tracked = git::tracked(self.tools()?, &worktree, &env).await?;
                    let exclude = git::common_dir(self.tools()?, &main, &env).await?.join("info/exclude");
                    for entry in &project.settings.shared_folders {
                        shared::link_shared(&main, &worktree, entry, &tracked, &exclude)?;
                    }
                }
                WorkspaceStep::Context => {
                    let exclude = git::common_dir(self.tools()?, &main, &env).await?.join("info/exclude");
                    shared::make_context(&worktree, &exclude)?;
                }
                WorkspaceStep::Ports => {
                    let start = crate::ports::port_block_start(self.paths())?;
                    workspace.port_base = self.store(|s| s.take_port_block_from(&workspace.workspace_id, start))?;
                }
                WorkspaceStep::Setup => self.setup(&project, &mut workspace).await?,
                _ => {}
            }
        }
        workspace.state = WorkspaceState::Ready as i32;
        workspace.step = WorkspaceStep::Unspecified as i32;
        workspace.error = None;
        self.store(|s| s.update_workspace(&workspace))?;
        self.publish_workspace(&workspace);
        Ok(())
    }

    /// A city that the project never used and that no branch has (6.2).
    async fn pick_name(&self, project: &ProjectRow, env: &git::Env) -> Result<String, EngineError> {
        let main = Path::new(&project.main_path);
        // Names that a branch has: found one at a time, and remembered.
        let mut branch_taken: HashSet<String> = HashSet::new();
        // The same city is rolled again after a branch was in the way, so
        // that the next number of that city is tried, as the contract says.
        let mut city: Option<usize> = None;
        for _ in 0..limits::NAME_TRIES * limits::NAME_SUFFIX_MAX as usize {
            // The store can fail inside the closure of `pick_name`, which
            // cannot return an error: it is kept here and looked at after.
            let used_error = std::cell::RefCell::new(None);
            let name = {
                let mut roll = |sides: usize| *city.get_or_insert_with(|| rand::random_range(0..sides));
                let taken = |name: &str| {
                    branch_taken.contains(name)
                        || self.store(|s| s.name_used(&project.project_id, name)).unwrap_or_else(|error| {
                            *used_error.borrow_mut() = Some(error);
                            true
                        })
                };
                names::pick_name(&mut roll, &taken)
            };
            if let Some(error) = used_error.into_inner() {
                return Err(error);
            }
            let Some(name) = name else {
                // Every number of this city is taken: another city.
                city = None;
                continue;
            };
            if git::branch_taken(self.tools()?, main, &format!("{}{name}", project.branch_prefix), env).await? {
                branch_taken.insert(name);
                continue;
            }
            return Ok(name);
        }
        Err(EngineError::internal("the name of a workspace", "no free name was found"))
    }

    /// The ref that the worktree is made from (6.3).
    async fn find_start(&self, project: &ProjectRow, workspace: &pb::Workspace, env: &git::Env) -> Result<String, EngineError> {
        let tools = self.tools()?;
        let main = Path::new(&project.main_path);
        let has_origin = !git::origin_url(tools, main, env).await?.is_empty();
        let asked = workspace.start_ref.as_str();
        if let Some(id) = asked.strip_prefix("ws:") {
            return Ok(self.workspace(id)?.branch);
        }
        if let Some(number) = asked.strip_prefix("pr:") {
            if !has_origin {
                return Err(failed(
                    ErrorCode::FailedPrecondition,
                    "this project has no origin, so it has no pull request",
                ));
            }
            git::fetch(tools, main, &format!("pull/{number}/head"), env).await?;
            // Read while this workspace holds the line of its project: no
            // other fetch can change FETCH_HEAD in between.
            return git::commit_of(tools, main, "FETCH_HEAD", env)
                .await?
                .ok_or_else(|| EngineError::not_found(format!("the pull request {number} has no head")));
        }
        // A real ref from a try before this one stays as it is.
        let branch = match asked.strip_prefix("branch:") {
            Some(branch) => branch.to_string(),
            None if asked.is_empty() => project.settings.base_branch.clone(),
            None => return Ok(asked.to_string()),
        };
        project_file::check_branch_name(&branch)?;
        let start = if has_origin { format!("origin/{branch}") } else { branch.clone() };
        if has_origin && let Err(error) = git::fetch(tools, main, &branch, env).await {
            // A fetch that fails is no error when the start is in the clone
            // already: the workspace starts from what this host has.
            tracing::warn!(%error, "the fetch for a new workspace failed. It starts from what the clone has");
        }
        match git::commit_of(tools, main, &start, env).await? {
            Some(_) => Ok(start),
            None => Err(EngineError::not_found(format!("the start {start} does not exist"))),
        }
    }

    /// The step SETUP: a terminal "Setup" with the command typed into it. A
    /// retry never types the command into a terminal that is there.
    pub(crate) async fn setup(&self, project: &ProjectRow, workspace: &mut pb::Workspace) -> Result<(), EngineError> {
        if project.settings.setup_command.trim().is_empty() {
            return Ok(());
        }
        let there = !workspace.setup_terminal_id.is_empty() && self.registry().session(&workspace.setup_terminal_id).is_some();
        if there {
            return Ok(());
        }
        let login = self.login_of(&project.organization_id)?;
        let terminal = self
            .registry()
            .open(OpenSpec {
                cwd: self.paths().workspace(&workspace.workspace_id),
                env: workspace_env(self.paths(), project, workspace, &login),
                name: "Setup".to_string(),
                workspace_id: workspace.workspace_id.clone(),
                ..OpenSpec::default()
            })
            .await?;
        workspace.setup_terminal_id = terminal.terminal_id.clone();
        self.store(|s| s.update_workspace(workspace))?;
        // Typed into the login shell, as the owner would: he sees it run.
        // A command that the owner did not approve on this host (it came
        // with a clone, or a teammate changed it in `pitwall.json`) is typed
        // and NOT entered: the owner reads it in the Setup tab and presses
        // Return himself. A repository must not run a command here unseen.
        let command = project.settings.setup_command.trim();
        let approved = self.store(|s| s.approved_setup(&project.project_id))? == command;
        let typed = if approved { format!("{command}\n") } else { command.to_string() };
        let session = self
            .registry()
            .session(&terminal.terminal_id)
            .ok_or_else(|| EngineError::internal("the Setup terminal", "it is gone"))?;
        session.input(terminal.epoch, typed.as_bytes()).await
    }

    pub(crate) async fn discard_workspace(&self, workspace_id: &str) -> Result<(), EngineError> {
        let workspace = self.workspace(workspace_id)?;
        if workspace.state != WorkspaceState::Failed as i32 {
            return Err(failed(
                ErrorCode::FailedPrecondition,
                "only a workspace whose creation failed can be discarded",
            ));
        }
        let project = self.project(&workspace.project_id)?;
        for terminal in self.registry().terminals_of(workspace_id) {
            self.registry().close(&terminal).await;
        }
        let worktree = self.paths().workspace(workspace_id);
        let main = Path::new(&project.main_path);
        if main.is_dir() {
            let line = self.line(&project.project_id);
            let _turn = line.lock().await;
            git::worktree_remove(self.tools()?, main, &worktree, &self.project_env(&project)?).await?;
        } else if worktree.starts_with(self.paths().workspaces()) && worktree.is_dir() {
            // The main folder is gone, so git cannot run. The folder of the
            // workspace is the engine's own: it goes from the disk.
            tokio::fs::remove_dir_all(&worktree)
                .await
                .map_err(|error| EngineError::internal("the folder of the workspace", error))?;
        }
        // Before the store closure: the first load of the memory takes the store lock (4.2 rule 8).
        let memory = self.tool_memory().await?;
        self.store(|s| {
            s.remove_workspace(workspace_id)?;
            // Its tool profile went with the row (4.2 rule 3).
            memory.remove_workspace(workspace_id);
            Ok(())
        })?;
        self.registry().publish(|snapshot| {
            snapshot.workspaces.retain(|old| old.workspace_id != workspace_id);
            Some(Event::WorkspaceRemoved(pb::Removed {
                id: workspace_id.to_string(),
            }))
        });
        Ok(())
    }

    pub(crate) async fn copy_again(&self, workspace_id: &str) -> Result<pb::Workspace, EngineError> {
        let workspace = self.workspace(workspace_id)?;
        let project = self.refresh_project(self.project(&workspace.project_id)?).await?;
        if workspace.state != WorkspaceState::Ready as i32 || project.kind != pb::ProjectKind::Git {
            return Err(failed(
                ErrorCode::FailedPrecondition,
                "only a ready workspace of a git project has copies to make again",
            ));
        }
        copy_step(self, &project, &self.paths().workspace(workspace_id), true).await?;
        Ok(workspace)
    }
}
