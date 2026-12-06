//! Card E31 (lead). The steps of `create_workspace`, their order, their
//! intent, the retry and the discard (CONTRACTS-2.md section 6).
//!
//! Card E1702: every step writes its lines into the "Setup" terminal of the
//! workspace, which opens when the worktree folder exists (CONTRACTS-17.md
//! 3.3).

use std::collections::HashSet;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::{Duration, Instant};

use bastion_core::{EngineError, limits};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::host_event::Event;
use bastion_protocol::pb::{ErrorCode, WorkspaceState, WorkspaceStep};
use bastion_store::{ProjectRow, StoreError};
use bastion_term::registry::OpenSpec;
use bastion_term::session::{State, TerminalSession};
use tokio::sync::Mutex as AsyncMutex;

use crate::copy::{self, CopyReport};
use crate::engine::{Engine, copy_step, failed, now_ms, workspace_env};
use crate::move_in::host_name;
use crate::{git, names, project_file, shared};

/// The terminal where a new workspace shows its steps and runs its setup
/// command.
const SETUP_TERMINAL: &str = "Setup";

/// A list of copied files names at most this many, then "and <n> more"
/// (CONTRACTS-17.md 3.3).
const NAMES_SHOWN: usize = 5;

// The theme's ANSI colors (3.3): dim for the prompt and the details, green
// for a tick, red for a cross, bold for a group.
const DIM: &str = "\x1b[2m";
const BOLD: &str = "\x1b[1m";
const GREEN: &str = "\x1b[32m";
const RED: &str = "\x1b[31m";
const RESET: &str = "\x1b[0m";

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

/// The lines that a new workspace writes into its "Setup" terminal
/// (CONTRACTS-17.md 3.3). They wait here until the terminal is open.
struct SetupLog {
    began: Instant,
    lines: String,
    group: Option<&'static str>,
    headed: bool,
    terminal: Option<(String, TerminalSession)>,
    /// The `BASTION_PORT` of the shell of `terminal`: the port block of the
    /// workspace when that shell was opened or found.
    port: u32,
    /// The lines written into `terminal` by these steps, for a terminal that
    /// takes its place.
    shown: String,
    /// The terminal was looked for or opened once.
    tried: bool,
}

impl SetupLog {
    fn new() -> SetupLog {
        SetupLog {
            began: Instant::now(),
            lines: String::new(),
            group: None,
            headed: false,
            terminal: None,
            port: 0,
            shown: String::new(),
            tried: false,
        }
    }

    /// "bastion ❯ new workspace lusaka · charlot · from main", and a blank
    /// line. A retry has a blank line before it too, under the try before.
    fn header(&mut self, again: bool, name: &str, from: &str) {
        let what = if again { "retry workspace" } else { "new workspace" };
        if again {
            self.lines.push_str("\r\n");
        }
        let (name, machine, from) = (plain(name), plain(&host_name()), plain(from));
        self.lines
            .push_str(&format!("{DIM}bastion ❯{RESET} {what} {name} · {machine} · from {from}\r\n\r\n"));
        self.headed = true;
    }

    fn group(&mut self, name: &'static str) {
        if self.group != Some(name) {
            self.group = Some(name);
            self.lines.push_str(&format!("{BOLD}▶ {name}{RESET}\r\n"));
        }
    }

    /// "✔ <text> (<detail>)". No detail: no brackets.
    fn ok(&mut self, text: &str, detail: &str) {
        self.lines.push_str(&format!("  {GREEN}✔{RESET} {}", plain(text)));
        if !detail.is_empty() {
            self.lines.push_str(&format!(" {DIM}({}){RESET}", plain(detail)));
        }
        self.lines.push_str("\r\n");
    }

    /// "✕ <what>: <cause>": the first line of the cause, and the others
    /// dim under it.
    fn failed(&mut self, what: &str, cause: &str) {
        let mut lines = cause.lines().map(str::trim_end).filter(|line| !line.is_empty());
        let first = lines.next().unwrap_or_default();
        self.lines
            .push_str(&format!("  {RED}✕{RESET} {}: {}\r\n", plain(what), plain(first)));
        for line in lines {
            self.detail(line);
        }
    }

    fn detail(&mut self, text: &str) {
        self.lines.push_str(&format!("    {DIM}{}{RESET}\r\n", plain(text)));
    }

    fn copied(&mut self, report: &CopyReport) {
        match report.copied.len() {
            0 => self.ok("nothing to copy", ""),
            1 => self.ok(&format!("copied {}", names(&report.copied)), "1 file"),
            count => self.ok(&format!("copied {}", names(&report.copied)), &format!("{count} files")),
        }
        if !report.too_big.is_empty() {
            self.detail(&format!("left out, over the size limit: {}", names(&report.too_big)));
        }
        if !report.left_alone.is_empty() {
            self.detail(&format!(
                "left alone, not a plain file in the workspace: {}",
                names(&report.left_alone)
            ));
        }
    }

    fn ready(&mut self) {
        let took = seconds(self.began.elapsed());
        self.lines.push_str(&format!("{GREEN}✔{RESET} Ready in {took}\r\n"));
    }

    /// Writes the lines that wait, when the terminal is open.
    async fn flush(&mut self) {
        let Some((terminal_id, session)) = &self.terminal else {
            return;
        };
        if self.lines.is_empty() {
            return;
        }
        // The reset first: the shell may have left its colors on.
        let lines = format!("{RESET}{}", std::mem::take(&mut self.lines));
        match session.note(lines.as_bytes()).await {
            Ok(()) => self.shown.push_str(&lines),
            Err(error) => {
                tracing::warn!(%error, %terminal_id, "the lines of a new workspace could not be written into its Setup terminal")
            }
        }
    }
}

/// The first `NAMES_SHOWN` names, and how many more.
fn names(all: &[String]) -> String {
    let shown = all.iter().take(NAMES_SHOWN).map(String::as_str).collect::<Vec<_>>().join(", ");
    match all.len().saturating_sub(NAMES_SHOWN) {
        0 => shown,
        more => format!("{shown} and {more} more"),
    }
}

/// Seconds with one decimal: "1.2s".
fn seconds(time: Duration) -> String {
    format!("{:.1}s", time.as_secs_f64())
}

/// A text with no control character, so that a name or a cause never moves
/// the cursor or changes the colors.
fn plain(text: &str) -> String {
    text.chars().map(|c| if c.is_control() { ' ' } else { c }).collect()
}

/// The step as the app says it (`WorkStore.stepText`), for a line that fails.
fn step_text(step: WorkspaceStep) -> &'static str {
    match step {
        WorkspaceStep::Name => "Picking a name",
        WorkspaceStep::Worktree => "Making the worktree",
        WorkspaceStep::Copy => "Copying files",
        WorkspaceStep::Shared => "Linking shared folders",
        WorkspaceStep::Context => "Making .context",
        WorkspaceStep::Ports => "Taking ports",
        WorkspaceStep::Setup => "Starting setup",
        _ => "Working",
    }
}

fn group_of(step: WorkspaceStep) -> &'static str {
    match step {
        WorkspaceStep::Name | WorkspaceStep::Worktree => "Worktree",
        WorkspaceStep::Setup => "Setup",
        _ => "Files",
    }
}

/// A full commit ID, as the start of a pull request is.
fn is_commit(reference: &str) -> bool {
    reference.len() >= 40 && reference.bytes().all(|byte| byte.is_ascii_hexdigit())
}

fn short(commit: &str) -> &str {
    commit.get(..7).unwrap_or(commit)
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
        // Part 30 (CONTRACTS-30.md 4.2): never for Chief's own project.
        crate::chief::home::refuse_own(&project)?;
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
            group_id: create.group_id,
            ..Default::default()
        };
        // CONTRACTS-2.md 6.8: the group is checked under the same lock as
        // the write, so a removal of the group cannot pass in between.
        self.store(|s| {
            if !workspace.group_id.is_empty() && s.workspace_group(&workspace.group_id)?.is_none() {
                return Err(StoreError::NotFound(format!("workspace group {}", workspace.group_id)));
            }
            s.insert_workspace(&workspace)
        })?;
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
        // What the workspace starts from, said before the step WORKTREE
        // turns it into a ref.
        let from = self.shown_start(&project, &workspace.start_ref);
        let mut log = SetupLog::new();
        for step in STEPS.into_iter().filter(|step| *step as i32 >= first) {
            workspace.step = step as i32;
            self.store(|s| s.update_workspace(&workspace))?;
            self.store(|s| s.set_intent_step(intent, step as u32))?;
            self.publish_workspace(&workspace);
            // A retry from a step after WORKTREE: the folder is there.
            if step as i32 > WorkspaceStep::Worktree as i32 {
                self.open_log(&project, &mut workspace, &mut log).await;
            }
            if step != WorkspaceStep::Name && !log.headed {
                log.header(again, &workspace.name, &from);
            }
            if step != WorkspaceStep::Name && step != WorkspaceStep::Setup {
                log.group(group_of(step));
            }
            // Only the step that failed is "again": the ones after it run
            // for the first time.
            let again = again && step as i32 == first;
            let done = async {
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
                        workspace.start_ref = self.find_start(&project, &workspace, &env, &mut log).await?;
                        self.store(|s| s.update_workspace(&workspace))?;
                        std::fs::create_dir_all(self.paths().workspaces())
                            .map_err(|error| EngineError::internal("the folder of the workspaces", error))?;
                        let took = Instant::now();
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
                        let at = match git::commit_of(self.tools()?, &worktree, "HEAD", &env).await {
                            Ok(Some(commit)) => format!(" at {}", short(&commit)),
                            Ok(None) => String::new(),
                            Err(error) => {
                                tracing::warn!(%error, "the commit of a new worktree could not be read for its Setup terminal");
                                String::new()
                            }
                        };
                        let start = if is_commit(&workspace.start_ref) {
                            &from
                        } else {
                            &workspace.start_ref
                        };
                        log.ok(&format!("branch {} from {start}{at}", workspace.branch), &seconds(took.elapsed()));
                    }
                    WorkspaceStep::Copy => {
                        let report = self.copy_listed(&project, &worktree).await?;
                        log.copied(&report);
                    }
                    WorkspaceStep::Shared => {
                        let tracked = git::tracked(self.tools()?, &worktree, &env).await?;
                        let exclude = git::common_dir(self.tools()?, &main, &env).await?.join("info/exclude");
                        for entry in &project.settings.shared_folders {
                            shared::link_shared(&main, &worktree, entry, &tracked, &exclude)?;
                            log.ok(&format!("linked {entry} to the main folder"), "");
                        }
                    }
                    WorkspaceStep::Context => {
                        let exclude = git::common_dir(self.tools()?, &main, &env).await?.join("info/exclude");
                        shared::make_context(&worktree, &exclude)?;
                        log.ok("made .context", "");
                    }
                    WorkspaceStep::Ports => {
                        let start = crate::ports::port_block_start(self.paths())?;
                        let base = self.store(|s| s.take_port_block_from(&workspace.workspace_id, start))?;
                        workspace.port_base = base;
                        let last = base + limits::PORT_BLOCK - 1;
                        log.ok(&format!("ports {base} to {last}"), &format!("BASTION_PORT={base}"));
                    }
                    WorkspaceStep::Setup => self.setup_step(&project, &mut workspace, &mut log).await?,
                    _ => {}
                }
                Ok::<(), EngineError>(())
            }
            .await;
            if let Err(error) = done {
                // The terminal stays open, with the cause in it.
                log.group(group_of(step));
                log.failed(step_text(step), &error.message);
                log.flush().await;
                return Err(error);
            }
            // The worktree folder exists from here: the terminal opens, and
            // the lines of the steps before go into it at once.
            if step == WorkspaceStep::Worktree {
                self.open_log(&project, &mut workspace, &mut log).await;
            }
            log.flush().await;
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

    /// The ref that the worktree is made from (6.3). A fetch writes its line.
    async fn find_start(
        &self,
        project: &ProjectRow,
        workspace: &pb::Workspace,
        env: &git::Env,
        log: &mut SetupLog,
    ) -> Result<String, EngineError> {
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
            let what = format!("pull/{number}/head");
            let took = Instant::now();
            git::fetch(tools, main, &what, env).await?;
            log.ok(&format!("git fetch origin {what}"), &seconds(took.elapsed()));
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
        if has_origin {
            let took = Instant::now();
            match git::fetch(tools, main, &branch, env).await {
                Ok(()) => log.ok(&format!("git fetch origin {branch}"), &seconds(took.elapsed())),
                // A fetch that fails is no error when the start is in the clone
                // already: the workspace starts from what this host has.
                Err(error) => {
                    tracing::warn!(%error, "the fetch for a new workspace failed. It starts from what the clone has");
                    log.failed(&format!("git fetch origin {branch}"), &error.message);
                    log.detail("The workspace starts from what this machine has.");
                }
            }
        }
        match git::commit_of(tools, main, &start, env).await? {
            Some(_) => Ok(start),
            None => Err(EngineError::not_found(format!("the start {start} does not exist"))),
        }
    }

    /// What a workspace starts from, for people: "main", "pull request 12",
    /// the branch of the other workspace, or the ref of a try before.
    fn shown_start(&self, project: &ProjectRow, start_ref: &str) -> String {
        match start_ref.split_once(':') {
            _ if start_ref.is_empty() => project.settings.base_branch.clone(),
            Some(("branch" | "existing", name)) => name.to_string(),
            Some(("pr", number)) => format!("pull request {number}"),
            Some(("ws", id)) => match self.workspace(id) {
                Ok(other) => other.branch,
                // The step WORKTREE fails on it, and says so.
                Err(error) => {
                    tracing::debug!(%error, "the workspace that a new one starts from is not there");
                    "another workspace".to_string()
                }
            },
            _ if is_commit(start_ref) => short(start_ref).to_string(),
            _ => start_ref.to_string(),
        }
    }

    /// Gives the lines of a new workspace their terminal, once. A terminal
    /// that does not open costs the lines only: for a setup command the
    /// step SETUP opens one again, and fails as it did before.
    async fn open_log(&self, project: &ProjectRow, workspace: &mut pb::Workspace, log: &mut SetupLog) {
        if log.tried {
            return;
        }
        log.tried = true;
        match self.setup_terminal(project, workspace).await {
            Ok(terminal) => {
                log.terminal = Some(terminal);
                log.port = workspace.port_base;
            }
            Err(error) => tracing::warn!(
                %error,
                workspace_id = %workspace.workspace_id,
                "the Setup terminal of a new workspace did not open. Its steps show in no terminal"
            ),
        }
    }

    /// The "Setup" terminal of a workspace whose process runs, the newest
    /// one, else a new one in its worktree (`open_setup_terminal`).
    async fn setup_terminal(&self, project: &ProjectRow, workspace: &mut pb::Workspace) -> Result<(String, TerminalSession), EngineError> {
        let mut named: Vec<pb::TerminalInfo> = self
            .registry()
            .host_snapshot()
            .terminals
            .into_iter()
            .filter(|terminal| terminal.workspace_id == workspace.workspace_id && terminal.name == SETUP_TERMINAL)
            .collect();
        named.sort_by_key(|terminal| std::cmp::Reverse(terminal.created_ms));
        for terminal in named {
            if let Some(session) = self.registry().session(&terminal.terminal_id)
                && session.status().borrow().state != State::Exited
            {
                return Ok((terminal.terminal_id, session));
            }
        }
        self.open_setup_terminal(project, workspace).await
    }

    /// A new "Setup" terminal in the worktree of a workspace. It takes the
    /// port block first, so that its shell has `BASTION_PORT` for the setup
    /// command; the step PORTS then gets that same block. When the settings
    /// of the engine give no block, the shell has 0 and the step PORTS fails
    /// on it as before.
    async fn open_setup_terminal(
        &self,
        project: &ProjectRow,
        workspace: &mut pb::Workspace,
    ) -> Result<(String, TerminalSession), EngineError> {
        if workspace.port_base == 0 {
            let id = workspace.workspace_id.clone();
            match crate::ports::port_block_start(self.paths()).and_then(|start| self.store(|s| s.take_port_block_from(&id, start))) {
                Ok(base) => workspace.port_base = base,
                Err(error) => {
                    tracing::info!(%error, workspace_id = %id, "no port block for the Setup terminal. The step PORTS tries again")
                }
            }
        }
        let login = self.login_of(&project.organization_id)?;
        let terminal = self
            .registry()
            .open(OpenSpec {
                cwd: self.paths().workspace(&workspace.workspace_id),
                env: workspace_env(self.paths(), project, workspace, &login),
                name: SETUP_TERMINAL.to_string(),
                workspace_id: workspace.workspace_id.clone(),
                ..OpenSpec::default()
            })
            .await?;
        let session = self
            .registry()
            .session(&terminal.terminal_id)
            .ok_or_else(|| EngineError::internal("the Setup terminal", "it is gone"))?;
        Ok((terminal.terminal_id, session))
    }

    /// The step SETUP of a new workspace. No setup command: "Ready in".
    /// Else the command is typed into the Setup terminal, whose ID goes
    /// into the row then, as `setup` does. A retry never types it a second
    /// time into a terminal that is there.
    async fn setup_step(&self, project: &ProjectRow, workspace: &mut pb::Workspace, log: &mut SetupLog) -> Result<(), EngineError> {
        let command = project.settings.setup_command.trim();
        if command.is_empty() {
            log.ready();
            return Ok(());
        }
        if !workspace.setup_terminal_id.is_empty() && self.registry().session(&workspace.setup_terminal_id).is_some() {
            return Ok(());
        }
        log.group(group_of(WorkspaceStep::Setup));
        // A command that the owner did not approve on this host (it came
        // with a clone, or a teammate changed it in `bastion.json`) is typed
        // and NOT entered: the owner reads it in the Setup tab and presses
        // Return himself. A repository must not run a command here unseen.
        let approved = self.store(|s| s.approved_setup(&project.project_id))? == command;
        if !approved {
            log.detail("This setup command is new on this machine. Read it, then press Return to run it.");
        }
        let (terminal_id, session) = match log.terminal.clone() {
            Some(terminal) if log.port == workspace.port_base => terminal,
            // Its shell started before the workspace had its port block (it
            // could not be taken then), so its `BASTION_PORT` is 0: the
            // command runs in a new Setup terminal, under the same lines.
            Some((stale, _)) => {
                let opened = self.open_setup_terminal(project, workspace).await?;
                self.registry().close(&stale).await;
                log.lines.insert_str(0, &std::mem::take(&mut log.shown));
                opened
            }
            None => self.setup_terminal(project, workspace).await?,
        };
        log.terminal = Some((terminal_id.clone(), session.clone()));
        log.port = workspace.port_base;
        workspace.setup_terminal_id = terminal_id;
        self.store(|s| s.update_workspace(workspace))?;
        // The lines before the command, so that the shell echoes it under them.
        log.flush().await;
        // Typed into the login shell, as the owner would: he sees it run.
        let typed = if approved { format!("{command}\n") } else { command.to_string() };
        let epoch = session.status().borrow().epoch;
        session.input(epoch, typed.as_bytes()).await
    }

    /// The step COPY as `copy_step` does it, with its report: the lines of
    /// the Setup terminal name the files that were copied.
    async fn copy_listed(&self, project: &ProjectRow, worktree: &Path) -> Result<CopyReport, EngineError> {
        let env = self.project_env(project)?;
        let tracked = git::tracked(self.tools()?, worktree, &env).await?;
        let options = copy::CopyOptions {
            patterns: project.settings.copy_list.clone(),
            skip_names: copy::REBUILDABLE_DEFAULT
                .iter()
                .map(|name| name.to_string())
                .chain(project.settings.rebuildable.iter().cloned())
                .collect(),
            shared_folders: project.settings.shared_folders.clone(),
            tracked,
            replace: false,
        };
        let (main, worktree) = (PathBuf::from(&project.main_path), worktree.to_path_buf());
        // `copy_files` logs each file that it leaves out.
        tokio::task::spawn_blocking(move || copy::copy_files(&main, &worktree, &options))
            .await
            .map_err(|error| EngineError::internal("the copy step", error))?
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
                name: SETUP_TERMINAL.to_string(),
                workspace_id: workspace.workspace_id.clone(),
                ..OpenSpec::default()
            })
            .await?;
        workspace.setup_terminal_id = terminal.terminal_id.clone();
        self.store(|s| s.update_workspace(workspace))?;
        // Typed into the login shell, as the owner would: he sees it run.
        // A command that the owner did not approve on this host (it came
        // with a clone, or a teammate changed it in `bastion.json`) is typed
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
        // Part 30 (CONTRACTS-30.md 4.2): never for Chief's own project.
        crate::chief::home::refuse_own(&self.project(&workspace.project_id)?)?;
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
            // Part 17 (CONTRACTS-17.md 6.1): its progress goes with it.
            snapshot.workspace_progress.retain(|old| old.workspace_id != workspace_id);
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

#[cfg(test)]
mod tests {
    use super::*;

    fn report(copied: &[&str]) -> CopyReport {
        CopyReport {
            copied: copied.iter().map(|name| name.to_string()).collect(),
            ..CopyReport::default()
        }
    }

    #[test]
    fn e1702_unit_a_long_list_of_copied_files_shows_five_names_and_how_many_more() {
        let mut log = SetupLog::new();
        log.copied(&report(&["a", "b", "c", "d", "e"]));
        log.copied(&report(&["a", "b", "c", "d", "e", "f", "g"]));
        log.copied(&report(&[]));
        assert_eq!(
            log.lines,
            format!(
                "  {GREEN}✔{RESET} copied a, b, c, d, e {DIM}(5 files){RESET}\r\n\
                 \x20 {GREEN}✔{RESET} copied a, b, c, d, e and 2 more {DIM}(7 files){RESET}\r\n\
                 \x20 {GREEN}✔{RESET} nothing to copy\r\n"
            )
        );
    }

    #[test]
    fn e1702_unit_a_cause_on_lines_shows_its_first_line_and_the_rest_dim_under_it() {
        let mut log = SetupLog::new();
        log.failed("Taking ports", "first\n\nsecond  \nthird");
        assert_eq!(
            log.lines,
            format!("  {RED}✕{RESET} Taking ports: first\r\n    {DIM}second{RESET}\r\n    {DIM}third{RESET}\r\n")
        );
    }

    #[test]
    fn e1702_unit_a_name_never_brings_a_control_character_into_the_terminal() {
        assert_eq!(plain("a\x1b[2Jb\r\nc\x07\u{9b}d"), "a [2Jb  c  d");
        let mut log = SetupLog::new();
        log.copied(&report(&["bad\x1b]0;title\x07.env"]));
        assert!(!log.lines.contains("\x1b]") && !log.lines.contains('\x07'), "{:?}", log.lines);
    }

    #[test]
    fn e1702_unit_times_have_one_decimal_and_a_start_says_where_it_is_from() {
        assert_eq!(seconds(Duration::from_millis(1_249)), "1.2s");
        assert_eq!(seconds(Duration::from_millis(41_850)), "41.9s");
        assert_eq!(seconds(Duration::ZERO), "0.0s");
        assert!(is_commit(&"cb08615".repeat(6)[..40]));
        assert!(!is_commit("origin/main") && !is_commit("cb08615"));
        assert_eq!(short("cb08615aa"), "cb08615");
        assert_eq!(names(&[]), "");
    }
}
