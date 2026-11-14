//! Card E31 (lead). The engine above the registry: the commands of part 2
//! (CONTRACTS-2.md section 5), their stored results, and the events of
//! projects, workspaces, organizations and logins on the `host` stream.
//! `create.rs` has the steps of `create_workspace`. `chats.rs` (card E37)
//! has the chats of part 3 and their commands.

use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::time::Duration;

use pitwall_core::limits::FOLDER_ACCESS_WAIT;
use std::sync::{Arc, Mutex};

use pitwall_core::{EngineError, Paths, limits};
use pitwall_net::devices::CLI_DEVICE_ID;
use pitwall_protocol::ids::{is_valid_id, new_id};
use pitwall_protocol::pb;
use pitwall_protocol::pb::ErrorCode;
use pitwall_protocol::pb::command::Body;
use pitwall_protocol::pb::command_result::Result as Outcome;
use pitwall_protocol::pb::host_event::Event;
use pitwall_store::{GitLoginRow, ProjectRow, SharedStore, Store, StoreError, TerminalRow};
use pitwall_term::registry::{Caller, DeviceSubscription, OpenSpec, Registry, RestartPlace, Upper};
use pitwall_term::session::State as SessionState;
use prost::Message;
use tokio::sync::{Mutex as AsyncMutex, watch};

use crate::add_open::AddContext;
use crate::chats::hub_calls::HubCalls;
use crate::device_tool::DeviceTools;
use crate::folders::FolderTokens;
use crate::mcp_servers::Servers;
use crate::secrets::SecretStore;
use crate::tool_memory::ToolMemory;
use crate::tools::Tools;
use crate::{add_clone, add_create, add_open, copy, device_run, folders, git, logins, project_file};

/// What an engine is made of.
#[derive(Clone)]
pub struct EngineOptions {
    pub paths: Paths,
    pub store: SharedStore,
    pub registry: Registry,
    /// `None` when `git` or `gh` is not installed: the commands that need
    /// them then answer `NOT_FOUND` and say which.
    pub tools: Result<Tools, EngineError>,
    /// The home folder of the host user.
    pub home: PathBuf,
    /// The two Finder settings of CONTRACTS-2.md 5.4.
    pub documents_synced: bool,
    pub desktop_synced: bool,
}

/// The waits of part 4 (CONTRACTS-4.md 16.1). `Waits::default()` takes each
/// from `limits.rs`; a test passes short ones to `Engine::start_with_waits`.
#[derive(Debug, Clone)]
pub struct Waits {
    /// `HUB_APPROVAL_WAIT`: an engine question waits.
    pub hub_approval: Duration,
    /// `RUN_AGENT_MAX`: a nested run waits for its turn.
    pub run_agent: Duration,
    /// `DEVICE_APPROVAL_WAIT`: a device card waits.
    pub device_approval: Duration,
    /// `DEVICE_REPLY_MARGIN`: added to the host's wait for a device answer.
    pub device_reply_margin: Duration,
    /// `MCP_CONNECT_WAIT`: a connect, one answer of the handshake, one request of OAuth.
    pub mcp_connect: Duration,
    /// `MCP_CALL_MAX`: the answer to one `tools/call`.
    pub mcp_call: Duration,
    /// `MCP_RETRY_FIRST`: the first wait before a server is connected again.
    pub mcp_retry_first: Duration,
    /// `MCP_RETRY_MAX`: the longest wait before a server is connected again.
    pub mcp_retry_max: Duration,
    /// `OAUTH_LOGIN_WAIT`: a login flow.
    pub oauth_login: Duration,
}

impl Default for Waits {
    fn default() -> Waits {
        Waits {
            hub_approval: limits::HUB_APPROVAL_WAIT,
            run_agent: limits::RUN_AGENT_MAX,
            device_approval: limits::DEVICE_APPROVAL_WAIT,
            device_reply_margin: limits::DEVICE_REPLY_MARGIN,
            mcp_connect: limits::MCP_CONNECT_WAIT,
            mcp_call: limits::MCP_CALL_MAX,
            mcp_retry_first: limits::MCP_RETRY_FIRST,
            mcp_retry_max: limits::MCP_RETRY_MAX,
            oauth_login: limits::OAUTH_LOGIN_WAIT,
        }
    }
}

/// The role of the engine, as `pitwalld --role` says (CONTRACTS-4.md 14.5
/// rule 1). Not a field of `EngineOptions`: four tests that exist build it
/// with every field. `pitwalld` gives it to `Engine::start_with`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum EngineRole {
    /// The engine of a host (also every engine of a test that does not say).
    Host,
    /// The Local engine of the app on a Mac of the owner.
    Local,
}

/// What the engine knows about a login beside its row: `gh` says the rest.
#[derive(Debug, Clone, Default)]
struct LoginState {
    state: i32,
    account: String,
    terminal_id: String,
}

pub(crate) struct Inner {
    pub(crate) options: EngineOptions,
    tokens: Mutex<FolderTokens>,
    /// The commands that run now, by their ID: a second command with the
    /// same ID waits for the result of the first.
    running: Mutex<HashMap<String, watch::Receiver<Option<pb::CommandResult>>>>,
    /// One line for each project: the steps NAME and WORKTREE of its
    /// workspaces run one after the other, because git locks the repository.
    pub(crate) lines: Mutex<HashMap<String, Arc<AsyncMutex<()>>>>,
    logins: Mutex<HashMap<String, LoginState>>,
    pub(crate) git: crate::git_stream::GitWatch,
    /// Part 3: the chats and their agent processes.
    pub(crate) chats: crate::chats::Chats,
    /// Part 6: one line for each workspace, for its archive, its restore
    /// and its delete: one of them at a time.
    pub(crate) archive_lines: Mutex<HashMap<String, Arc<AsyncMutex<()>>>>,
    /// Where a test stops an archive, a restore or a delete, as a kill of
    /// the engine would.
    #[cfg(test)]
    pub(crate) crash: crate::archive::CrashHook,
    /// Part 6: the scans of the ports that listen.
    pub(crate) ports: crate::ports::Scans,
    /// Part 5: the statuses of `check_agent` that are kept (card E57).
    pub(crate) agent_status: crate::agent_check::StatusCache,
    /// Part 4: the role of the engine (14.5 rule 1).
    pub(crate) role: EngineRole,
    /// Part 4: the waits of the engine (CONTRACTS-4.md 16.1).
    pub(crate) waits: Waits,
    /// Part 4: the protected store, opened at its first use (`secrets`).
    pub(crate) secrets: tokio::sync::OnceCell<SecretStore>,
    /// Part 4: the memory copy of the tools, loaded at its first use (`tool_memory`).
    pub(crate) tool_memory: tokio::sync::OnceCell<ToolMemory>,
    /// Part 4: the calls of the hub that wait (5.3).
    pub(crate) hub_calls: HubCalls,
    /// Part 4: the engine questions that wait for the owner (section 9).
    pub(crate) questions: crate::chats::hub_approval::Questions,
    /// Part 4: the outside MCP servers (section 6).
    pub(crate) servers: Servers,
    /// Part 4: the devices of the device tool (section 14).
    pub(crate) devices: DeviceTools,
    /// Part 4: the workspaces where a nested run runs now (13.2 rule 4).
    pub(crate) run_locks: Mutex<HashSet<String>>,
}

/// The engine of part 2. Cheap to clone. All clones are the same engine.
#[derive(Clone)]
pub struct Engine {
    pub(crate) inner: Arc<Inner>,
}

/// macOS asks the owner, on the screen of the host, before a program may
/// read `~/Documents` (and other protected folders). A process that touches
/// such a folder waits until the click, with nothing on the screen of the
/// client: a clone into `~/Documents/Code` hung on the 14 (12 Nov). So a
/// command that reads or writes a folder of the owner looks at it first,
/// with a time limit, and fails with a text that says what to click. A
/// folder that does not exist yet is no problem here. The text holds no
/// path of the host (CONTRACTS-2.md 5.3).
pub(crate) async fn check_folder_access(folder: &Path) -> Result<(), EngineError> {
    let probe = folder.to_path_buf();
    let looked = tokio::time::timeout(
        FOLDER_ACCESS_WAIT,
        tokio::task::spawn_blocking(move || std::fs::read_dir(&probe).map(|_| ())),
    )
    .await;
    match looked {
        Ok(Ok(Ok(()))) => Ok(()),
        Ok(Ok(Err(error))) if error.kind() == std::io::ErrorKind::NotFound => Ok(()),
        Ok(Ok(Err(error))) if error.kind() == std::io::ErrorKind::PermissionDenied => Err(failed(
            ErrorCode::FailedPrecondition,
            "macOS does not let the engine read this folder. On the host: System Settings > Privacy & Security > Files and Folders, allow pitwalld",
        )),
        Ok(Ok(Err(error))) => Err(failed(
            ErrorCode::FailedPrecondition,
            format!("the folder cannot be read: {}", error.kind()),
        )),
        Ok(Err(error)) => Err(EngineError::internal("the look at a folder", error)),
        // The thread stays blocked until the owner answers macOS; that is accepted.
        Err(_) => Err(failed(
            ErrorCode::FailedPrecondition,
            "macOS asks on the screen of the host for access to this folder (Documents). Click Allow there, then try again",
        )),
    }
}

pub(crate) fn now_ms() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

pub(crate) fn failed(code: ErrorCode, message: impl Into<String>) -> EngineError {
    EngineError::new(code, message)
}

/// The rule of a name of an organization, a login or a project (3.1).
fn check_name(what: &str, name: &str) -> Result<String, EngineError> {
    let name = name.trim();
    let count = name.chars().count();
    if count == 0 || count > 64 || name.contains('/') || name.chars().any(char::is_control) {
        return Err(EngineError::invalid(format!(
            "the name of {what} must have 1 to 64 characters, with no / and no control character"
        )));
    }
    Ok(name.to_string())
}

/// The rule of a branch prefix (3.1).
fn check_branch_prefix(prefix: &str) -> Result<(), EngineError> {
    let fine = prefix.chars().count() <= 32
        && prefix
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | '/' | '-'))
        && !prefix.contains("..")
        && !prefix.starts_with('-')
        && !prefix.starts_with('/');
    if fine {
        Ok(())
    } else {
        Err(EngineError::invalid(
            "the branch prefix has at most 32 characters of A-Z a-z 0-9 . _ / -, with no .., and it does not start with - or /",
        ))
    }
}

/// True for an origin that is a path of the host: it is never sent (3.2).
fn is_host_path(origin: &str) -> bool {
    // `file:///Users/...` is a path of the host with a scheme before it.
    if origin.get(..7).is_some_and(|scheme| scheme.eq_ignore_ascii_case("file://")) {
        return true;
    }
    if origin.is_empty() || origin.contains("://") {
        return false;
    }
    // `git@github.com:a/b` has an `@` before its `:`.
    !matches!((origin.find('@'), origin.find(':')), (Some(at), Some(colon)) if at < colon)
}

/// "owner/name" of an origin at github.com, in lower case (5.2).
fn github_repo(origin: &str) -> Option<String> {
    crate::pulls::github_repo(origin).map(|repo| repo.to_lowercase())
}

/// The place and the variables of a terminal that starts again after an
/// engine start: a terminal of a workspace in its folder with its
/// environment, the terminal of a login with `GH_CONFIG_DIR`.
pub fn restart_place(store: SharedStore, paths: Paths, home: PathBuf) -> RestartPlace {
    Arc::new(move |row: &TerminalRow| {
        if !row.git_login_id.is_empty() {
            return Ok((home.clone(), logins::login_env(&paths.gh_login(&row.git_login_id))));
        }
        let store = store
            .lock()
            .map_err(|_| EngineError::internal("the store", "its lock is poisoned"))?;
        let workspace = store
            .workspace(&row.workspace_id)?
            .ok_or_else(|| EngineError::not_found("the workspace of the terminal is gone"))?;
        let project = store
            .project(&workspace.project_id)?
            .ok_or_else(|| EngineError::not_found("the project of the terminal is gone"))?;
        let organization = store.organization(&project.organization_id)?;
        let login = organization.map(|o| o.git_login_id).unwrap_or_default();
        Ok((
            workspace_folder(&paths, &project, &workspace),
            workspace_env(&paths, &project, &workspace, &login),
        ))
    })
}

/// The folder of a workspace: its worktree, or the main folder for the one
/// workspace of a plain folder.
pub(crate) fn workspace_folder(paths: &Paths, project: &ProjectRow, workspace: &pb::Workspace) -> PathBuf {
    match project.kind {
        pb::ProjectKind::Folder => PathBuf::from(&project.main_path),
        _ => paths.workspace(&workspace.workspace_id),
    }
}

/// The variables of every process of a workspace (CONTRACTS-2.md 3.4).
pub(crate) fn workspace_env(paths: &Paths, project: &ProjectRow, workspace: &pb::Workspace, git_login_id: &str) -> Vec<(String, String)> {
    let mut env = vec![
        ("PITWALL_WORKSPACE".to_string(), workspace.name.clone()),
        ("PITWALL_PROJECT_ROOT".to_string(), project.main_path.clone()),
    ];
    if project.kind == pb::ProjectKind::Git {
        env.push(("PITWALL_PORT".to_string(), workspace.port_base.to_string()));
        env.push(("PITWALL_BASE_BRANCH".to_string(), project.settings.base_branch.clone()));
    }
    env.extend(organization_env(paths, &project.organization_id, git_login_id));
    env
}

/// `GIT_CONFIG_GLOBAL` of an organization, and `GH_CONFIG_DIR` of its login.
pub(crate) fn organization_env(paths: &Paths, organization_id: &str, git_login_id: &str) -> Vec<(String, String)> {
    let mut env = vec![(
        "GIT_CONFIG_GLOBAL".to_string(),
        paths.gitconfig(organization_id).to_string_lossy().into_owned(),
    )];
    if !git_login_id.is_empty() {
        env.extend(logins::login_env(&paths.gh_login(git_login_id)));
    }
    env
}

/// The registry of agents for `run_agent` (CONTRACTS-4.md 13.1): id and
/// name. Before part 5 only `claude`; part 5 gives its registry here.
fn agents() -> Vec<(String, String)> {
    vec![("claude".to_string(), "Claude Code".to_string())]
}

fn done(_: ()) -> Outcome {
    Outcome::Done(pb::Done {})
}

fn upsert<T: Clone>(list: &mut Vec<T>, item: &T, same: impl Fn(&T) -> bool) {
    match list.iter_mut().find(|old| same(old)) {
        Some(old) => *old = item.clone(),
        None => list.push(item.clone()),
    }
}

impl Engine {
    /// Makes the engine, does the work of a start (CONTRACTS-2.md 6.6 and
    /// 7), and sets itself above the registry.
    /// The role is `Host`.
    pub async fn start(options: EngineOptions) -> Result<Engine, EngineError> {
        Engine::start_with(options, Waits::default(), EngineRole::Host).await
    }

    /// `start` with the waits of part 4 that a test sets short
    /// (CONTRACTS-4.md 16.1). The role is `Host`.
    #[doc(hidden)]
    pub async fn start_with_waits(options: EngineOptions, waits: Waits) -> Result<Engine, EngineError> {
        Engine::start_with(options, waits, EngineRole::Host).await
    }

    /// `start` with the waits and the role (CONTRACTS-4.md 14.5 rule 1, 16.1).
    /// `pitwalld` calls it with `Waits::default()` and its `--role`; a test
    /// with short waits and the role it checks. Card E419 adds the start of
    /// part 4 (21.4).
    pub async fn start_with(options: EngineOptions, waits: Waits, role: EngineRole) -> Result<Engine, EngineError> {
        let engine = Engine {
            inner: Arc::new(Inner {
                options,
                role,
                tokens: Mutex::new(FolderTokens::new()),
                running: Mutex::new(HashMap::new()),
                lines: Mutex::new(HashMap::new()),
                logins: Mutex::new(HashMap::new()),
                git: Default::default(),
                chats: Default::default(),
                archive_lines: Mutex::new(HashMap::new()),
                #[cfg(test)]
                crash: Default::default(),
                ports: Default::default(),
                agent_status: Default::default(),
                waits,
                secrets: tokio::sync::OnceCell::new(),
                tool_memory: tokio::sync::OnceCell::new(),
                hub_calls: HubCalls::new(),
                questions: Default::default(),
                servers: Servers::new(),
                devices: DeviceTools::new(),
                run_locks: Mutex::new(HashSet::new()),
            }),
        };
        // 1. A workspace that was being made when the engine stopped.
        let creating: Vec<pb::Workspace> = engine
            .store(|s| s.workspaces())?
            .into_iter()
            .filter(|w| w.state == pb::WorkspaceState::Creating as i32)
            .collect();
        for mut workspace in creating {
            workspace.state = pb::WorkspaceState::Failed as i32;
            workspace.error = Some(pb::Error {
                code: ErrorCode::Internal as i32,
                message: "the engine stopped during this step".to_string(),
            });
            engine.store(|s| s.update_workspace(&workspace))?;
        }
        // An archive, a restore or a delete that did not finish goes on
        // (CONTRACTS-6.md 7.1): the short part now, the long part beside
        // the start, when the engine is whole. Every other intent is of a
        // creation, which the owner tries again.
        let mut unfinished = Vec::new();
        for intent in engine.store(|s| s.open_intents())? {
            if crate::archive::is_archive_intent(&intent.kind) {
                unfinished.extend(engine.intent_at_start(intent).await);
            } else {
                engine.store(|s| s.close_intent(&intent.intent_id, now_ms()))?;
            }
        }
        // 2. Orphans are named, never removed.
        for orphan in engine.orphans()? {
            tracing::warn!(%orphan, "an orphan of a workspace. Nothing is deleted");
        }
        // 3. The git config of every organization.
        for organization in engine.store(|s| s.organizations())? {
            if let Err(error) = engine.write_gitconfig(&organization) {
                tracing::warn!(%error, organization = %organization.name, "the git config of an organization could not be written");
            }
        }
        // Part 3: every chat is read from its journal (CONTRACTS-3.md 6.5).
        engine.load_chats().await?;
        // Part 4: a device whose token was revoked loses its row before the
        // snapshot is made (14.2 rule 4). Card E415a writes it; until then it
        // does nothing.
        engine.forget_revoked_devices().await;
        // 4. The part of the `host` snapshot that the upper engine owns.
        engine.publish_everything().await?;
        engine.publish_agents()?;
        engine.inner.options.registry.set_upper(Arc::new(engine.clone()));
        // Part 4 (21.4), beside the rest: a slow server never holds the start.
        let starting = engine.clone();
        tokio::spawn(async move {
            match starting.secrets().await {
                // A `Corrupt` file was logged by `open`; the store holds no secret then (7.3).
                Ok(secrets) => {
                    // The snapshot was made before the store was open: its slots now.
                    starting.registry().publish(|snapshot| {
                        for server in &mut snapshot.mcp_servers {
                            server.secrets_set = secrets
                                .slots(&server.server_id)
                                .into_iter()
                                .filter(|slot| slot != "oauth-client")
                                .collect();
                        }
                        None
                    });
                }
                Err(error) => tracing::error!(%error, "the protected store was not opened"),
            }
            starting.start_mcp_servers();
        });
        for intent in unfinished {
            tokio::spawn(engine.clone().go_on(intent));
        }
        // Part 6: the ports of the workspaces, while a client watches.
        tokio::spawn(crate::ports::watch(Arc::downgrade(&engine.inner)));
        // The terminal of a login that lived through the restart, or got a
        // new shell: its end is still the sign to ask `gh` again.
        for row in engine.store(|s| s.terminals())? {
            if !row.git_login_id.is_empty() {
                engine.check_when_ended(&row.git_login_id, &row.terminal_id);
            }
        }
        // 5. Every login is asked if it works, beside the start.
        for login in engine.store(|s| s.git_logins())? {
            let engine = engine.clone();
            tokio::spawn(async move {
                if let Err(error) = engine.check_login(&login.git_login_id).await {
                    tracing::warn!(%error, login = %login.name, "a GitHub login could not be checked");
                }
            });
        }
        Ok(engine)
    }

    // ------------------------------------------------------------ helpers

    pub(crate) fn paths(&self) -> &Paths {
        &self.inner.options.paths
    }

    /// The protected store of part 4 (CONTRACTS-4.md section 7), opened at
    /// its first use, so no engine of an older test reaches it.
    pub(crate) async fn secrets(&self) -> Result<&SecretStore, EngineError> {
        self.inner
            .secrets
            .get_or_try_init(|| async { SecretStore::open(self.paths()).await.map_err(EngineError::from) })
            .await
    }

    /// The memory copy of the tools (CONTRACTS-4.md 4.2 rule 8), loaded
    /// under the store lock at its first use, with the agents of the
    /// registry. It takes the store lock: never call it inside
    /// `self.store(|s| …)`, get it before.
    pub(crate) async fn tool_memory(&self) -> Result<&ToolMemory, EngineError> {
        self.inner
            .tool_memory
            .get_or_try_init(|| async {
                let memory = self.store(ToolMemory::load)?;
                memory.set_agents(agents());
                Ok(memory)
            })
            .await
    }

    pub(crate) fn registry(&self) -> &Registry {
        &self.inner.options.registry
    }

    pub(crate) fn tools(&self) -> Result<&Tools, EngineError> {
        self.inner.options.tools.as_ref().map_err(Clone::clone)
    }

    /// One short call of the store, with the lock held for it only.
    pub(crate) fn store<T>(&self, call: impl FnOnce(&Store) -> Result<T, StoreError>) -> Result<T, EngineError> {
        let store = self
            .inner
            .options
            .store
            .lock()
            .map_err(|_| EngineError::internal("the store", "its lock is poisoned"))?;
        Ok(call(&store)?)
    }

    pub(crate) fn project(&self, project_id: &str) -> Result<ProjectRow, EngineError> {
        self.store(|s| s.project(project_id))?
            .ok_or_else(|| EngineError::not_found(format!("no project {project_id}")))
    }

    pub(crate) fn workspace(&self, workspace_id: &str) -> Result<pb::Workspace, EngineError> {
        self.store(|s| s.workspace(workspace_id))?
            .ok_or_else(|| EngineError::not_found(format!("no workspace {workspace_id}")))
    }

    /// The login of the organization of a project. Empty: none.
    pub(crate) fn login_of(&self, organization_id: &str) -> Result<String, EngineError> {
        Ok(self
            .store(|s| s.organization(organization_id))?
            .map(|o| o.git_login_id)
            .unwrap_or_default())
    }

    /// The environment of a tool that the engine runs for a project (section 7).
    pub(crate) fn project_env(&self, project: &ProjectRow) -> Result<Vec<(String, String)>, EngineError> {
        let login = self.login_of(&project.organization_id)?;
        Ok(organization_env(self.paths(), &project.organization_id, &login))
    }

    fn add_context(&self) -> Result<AddContext, EngineError> {
        Ok(AddContext {
            store: self.inner.options.store.clone(),
            tools: self.tools()?.clone(),
            root: self.paths().root().to_path_buf(),
            home: self.inner.options.home.clone(),
            documents_synced: self.inner.options.documents_synced,
            desktop_synced: self.inner.options.desktop_synced,
            now_ms: now_ms(),
        })
    }

    /// The projects folder of this host (CONTRACTS-2.md 5.1).
    fn projects_folder(&self) -> PathBuf {
        let named = std::fs::read(self.paths().settings_file())
            .ok()
            .and_then(|raw| serde_json::from_slice::<serde_json::Value>(&raw).ok())
            .and_then(|settings| settings["projects_folder"].as_str().map(PathBuf::from));
        if let Some(named) = named {
            return named;
        }
        let documents = self.inner.options.home.join("Documents/Code");
        if documents.is_dir() {
            documents
        } else {
            self.inner.options.home.join("Code")
        }
    }

    /// The projects folder, after a look with a time limit
    /// (`check_folder_access`).
    async fn checked_projects_folder(&self) -> Result<PathBuf, EngineError> {
        let folder = self.projects_folder();
        check_folder_access(&folder).await?;
        Ok(folder)
    }

    fn orphans(&self) -> Result<Vec<String>, EngineError> {
        self.store(|s| Ok(Engine::orphans_of(s, self.paths())))
    }

    /// The orphans of CONTRACTS-2.md 6.6: a folder in `w/` with no
    /// workspace, and a ready workspace of a git project with no folder.
    /// Also for `pitwall doctor`.
    pub fn orphans_of(store: &Store, paths: &Paths) -> Vec<String> {
        let workspaces = store.workspaces().unwrap_or_default();
        let mut found = Vec::new();
        if let Ok(entries) = std::fs::read_dir(paths.workspaces()) {
            for entry in entries.flatten() {
                let name = entry.file_name().to_string_lossy().into_owned();
                // A file, like the `.DS_Store` of the Finder, is no worktree.
                let is_folder = entry.file_type().is_ok_and(|kind| kind.is_dir());
                if is_folder && !workspaces.iter().any(|w| w.workspace_id == name) {
                    found.push(format!("the folder w/{name} has no workspace"));
                }
            }
        }
        // What an archive kept, with no workspace: a delete removes the
        // folder before the row, so only a store from a backup leaves one.
        if let Ok(entries) = std::fs::read_dir(paths.archives()) {
            for entry in entries.flatten() {
                let name = entry.file_name().to_string_lossy().into_owned();
                let is_folder = entry.file_type().is_ok_and(|kind| kind.is_dir());
                if is_folder && !workspaces.iter().any(|w| w.workspace_id == name) {
                    found.push(format!("the folder state/archive/{name} has no workspace"));
                }
            }
        }
        for workspace in &workspaces {
            let is_git = matches!(store.project(&workspace.project_id), Ok(Some(p)) if p.kind == pb::ProjectKind::Git);
            if is_git && workspace.state == pb::WorkspaceState::Ready as i32 && !paths.workspace(&workspace.workspace_id).is_dir() {
                found.push(format!("the workspace {} has no folder", workspace.name));
            }
        }
        found
    }

    // ------------------------------------------------- the `host` stream

    /// A project as a client sees it, with the state of its project file.
    pub(crate) async fn pb_project(&self, row: &ProjectRow) -> pb::Project {
        let main = Path::new(&row.main_path);
        let (source, error) = match project_file::read(main) {
            project_file::FileState::Missing => (pb::SettingsSource::Engine, String::new()),
            project_file::FileState::Broken(reason) => (pb::SettingsSource::FileBroken, reason),
            project_file::FileState::Good(_) => {
                let changed = match (row.kind, self.tools(), self.project_env(row)) {
                    (pb::ProjectKind::Git, Ok(tools), Ok(env)) => git::is_changed(tools, main, project_file::PROJECT_FILE, &env)
                        .await
                        .unwrap_or(false),
                    _ => false,
                };
                (
                    if changed {
                        pb::SettingsSource::FileChanged
                    } else {
                        pb::SettingsSource::File
                    },
                    String::new(),
                )
            }
        };
        pb::Project {
            project_id: row.project_id.clone(),
            name: row.name.clone(),
            organization_id: row.organization_id.clone(),
            kind: row.kind as i32,
            origin_url: if is_host_path(&row.origin_url) {
                String::new()
            } else {
                row.origin_url.clone()
            },
            settings: Some(row.settings.clone()),
            settings_source: source as i32,
            settings_error: error,
            branch_prefix: row.branch_prefix.clone(),
            created_ms: row.created_ms,
            folder_name: main.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default(),
            setup_approved: {
                let command = row.settings.setup_command.trim();
                command.is_empty()
                    || self
                        .store(|s| s.approved_setup(&row.project_id))
                        .is_ok_and(|approved| approved == command)
            },
        }
    }

    /// Reads the project file again and takes its values into the store
    /// (section 4, "When it is read"). Returns the row of now.
    pub(crate) async fn refresh_project(&self, mut row: ProjectRow) -> Result<ProjectRow, EngineError> {
        let main = Path::new(&row.main_path);
        if let project_file::FileState::Good(mut settings) = project_file::read(main) {
            if settings.base_branch.is_empty() {
                // The file names none: the branch that HEAD names now.
                settings.base_branch = match (row.kind, self.tools()) {
                    (pb::ProjectKind::Git, Ok(tools)) => git::head_branch(tools, main, &self.project_env(&row)?)
                        .await
                        .unwrap_or_else(|_| "main".to_string()),
                    _ => "main".to_string(),
                };
            }
            if settings != row.settings {
                row.settings = settings;
                self.store(|s| s.update_project(&row))?;
            }
        }
        Ok(row)
    }

    fn pb_login(&self, row: &GitLoginRow) -> pb::GitLogin {
        let state = self
            .inner
            .logins
            .lock()
            .map(|logins| logins.get(&row.git_login_id).cloned().unwrap_or_default())
            .unwrap_or_default();
        pb::GitLogin {
            git_login_id: row.git_login_id.clone(),
            name: row.name.clone(),
            state: if state.state == 0 {
                pb::GitLoginState::LoggedOut as i32
            } else {
                state.state
            },
            account: state.account,
            terminal_id: state.terminal_id,
        }
    }

    /// Fills the part 2 half of the snapshot from the store, with each
    /// project file read again. Only for a start: it replaces the lists, so
    /// nothing else may publish at the same time.
    pub async fn publish_everything(&self) -> Result<(), EngineError> {
        let organizations = self.store(|s| s.organizations())?;
        let logins: Vec<pb::GitLogin> = self.store(|s| s.git_logins())?.iter().map(|row| self.pb_login(row)).collect();
        let mut projects = Vec::new();
        for row in self.store(|s| s.projects())? {
            let row = self.refresh_project(row).await?;
            projects.push(self.pb_project(&row).await);
        }
        let workspaces = self.store(|s| s.workspaces())?;
        let chats = self.chats_for_snapshot().await?;
        // Part 4 (section 2): each list in its order.
        let mcp_servers = self.mcp_server_snapshot();
        let subagents = self.subagent_snapshot().await?;
        let devices = self.device_snapshot().await?;
        self.registry().publish(|snapshot| {
            snapshot.mcp_servers = mcp_servers;
            snapshot.subagents = subagents;
            snapshot.devices = devices;
            snapshot.chats = chats;
            snapshot.organizations = organizations;
            snapshot.git_logins = logins;
            snapshot.projects = projects;
            snapshot.workspaces = workspaces;
            None
        });
        Ok(())
    }

    /// A client subscribes to `host`: each project file is read again, and
    /// each project that changed gets its event. Nothing else of the
    /// snapshot is touched: the commands keep it right.
    async fn refresh_projects(&self) -> Result<(), EngineError> {
        for row in self.store(|s| s.projects())? {
            let id = row.project_id.clone();
            // `git status` below takes time, and a command can publish
            // this project in that time. So: what the snapshot holds now.
            let mut before = None;
            self.registry().publish(|snapshot| {
                before = snapshot.projects.iter().find(|old| old.project_id == id).cloned();
                None
            });
            let project = self.pb_project(&self.refresh_project(row).await?).await;
            self.registry().publish(|snapshot| {
                let old = snapshot.projects.iter_mut().find(|old| old.project_id == id)?;
                // Changed in between: a command published a newer state.
                // Not there: a command removed it, or adds it right now.
                if Some(&*old) != before.as_ref() || *old == project {
                    return None;
                }
                *old = project.clone();
                Some(Event::ProjectUpserted(project))
            });
        }
        Ok(())
    }

    pub(crate) async fn publish_project(&self, row: &ProjectRow) -> pb::Project {
        let project = self.pb_project(row).await;
        self.registry().publish(|snapshot| {
            upsert(&mut snapshot.projects, &project, |old| old.project_id == project.project_id);
            Some(Event::ProjectUpserted(project.clone()))
        });
        project
    }

    pub(crate) fn publish_workspace(&self, workspace: &pb::Workspace) {
        self.registry().publish(|snapshot| {
            upsert(&mut snapshot.workspaces, workspace, |old| {
                old.workspace_id == workspace.workspace_id
            });
            Some(Event::WorkspaceUpserted(workspace.clone()))
        });
    }

    fn publish_organization(&self, organization: &pb::Organization) {
        self.registry().publish(|snapshot| {
            upsert(&mut snapshot.organizations, organization, |old| {
                old.organization_id == organization.organization_id
            });
            Some(Event::OrganizationUpserted(organization.clone()))
        });
    }

    fn publish_login(&self, login: &pb::GitLogin) {
        self.registry().publish(|snapshot| {
            upsert(&mut snapshot.git_logins, login, |old| old.git_login_id == login.git_login_id);
            Some(Event::GitLoginUpserted(login.clone()))
        });
    }

    // ---------------------------------------------------------- commands

    /// The guards of part 4 (CONTRACTS-4.md section 2, "Where" and "Only the
    /// app changes the tools"; 14.5 rule 1). `execute_command` runs them
    /// before `run`, so before the arm of the command.
    /// The texts are fixed: no field of the command goes into them.
    fn guard(&self, body: &Body, caller: &Caller) -> Result<(), EngineError> {
        let cli = caller.device_id == CLI_DEVICE_ID;
        let refused = |text: &str| Err(EngineError::new(ErrorCode::FailedPrecondition, text));
        match body {
            // `pitwall chat allow` speaks as the device `cli`, and an agent on the host can run it.
            Body::UpsertMcpServer(_)
            | Body::RemoveMcpServer(_)
            | Body::SetMcpSecret(_)
            | Body::BeginMcpLogin(_)
            | Body::FinishMcpLogin(_)
            | Body::ReconnectMcpServer(_)
            | Body::SetToolState(_)
            | Body::UpsertSubagent(_)
            | Body::RemoveSubagent(_)
            // Part 5, by the same rule: an agent entry names the program that
            // the engine starts, and an allowed project config runs programs
            // outside the sandbox (CONTRACTS-5.md 3.1, 5.10; lead decision at
            // the merge of part 4).
            | Body::UpsertAgent(_)
            | Body::RemoveAgent(_)
            | Body::AllowProjectConfig(_)
                if cli =>
            {
                refused("Use the app.")
            }
            Body::AnswerApproval(answer) if cli && answer.request_id.starts_with("hub-") => refused("Use the app."),
            // A device is a Mac in front of the owner that reaches the host over the tailnet.
            Body::RegisterDevice(_) | Body::UnregisterDevice(_) | Body::AnswerDeviceRun(_) if caller.local || cli => {
                refused("the device tool is only for a device over the tailnet")
            }
            // Only the app shows the card, and it speaks to its Local engine on the local socket.
            Body::RunDeviceCommand(_) if self.inner.role == EngineRole::Host || !caller.local || cli => {
                refused("only the app runs a device command, on the local socket of its Local engine")
            }
            _ => Ok(()),
        }
    }

    async fn run(&self, body: Body, caller: &Caller) -> Result<Outcome, EngineError> {
        let local = caller.local;
        match body {
            Body::ListFolder(list) => {
                check_folder_access(&self.folder_of(&list.folder_token)?).await?;
                self.list_folder(&list.folder_token).map(Outcome::Folder)
            }
            Body::OpenProject(open) => {
                let folder = self.folder_of(&open.folder_token)?;
                check_folder_access(&folder).await?;
                let context = self.add_context()?;
                let env = organization_env(self.paths(), &self.organization_or_first(&open.organization_id)?, "");
                let row = add_open::open_project(&context, &folder, &open.organization_id, &env).await?;
                self.added(&row).await
            }
            Body::ListRepos(list) => {
                let env = self.logged_in_env(&list.git_login_id).await?;
                let origins: Vec<String> = self
                    .store(|s| s.projects())?
                    .iter()
                    .filter_map(|p| github_repo(&p.origin_url))
                    .collect();
                let repos = add_clone::list_repos(self.tools()?, &env, &self.inner.options.home, &list.owner, &|name| {
                    origins.contains(&name.to_lowercase())
                })
                .await?;
                Ok(Outcome::Repos(pb::RepoList { repos }))
            }
            Body::CloneProject(clone) => {
                let mut env = self.logged_in_env(&clone.git_login_id).await?;
                env.extend(organization_env(
                    self.paths(),
                    &self.organization_or_first(&clone.organization_id)?,
                    "",
                ));
                let row = add_clone::clone_project(
                    &self.add_context()?,
                    &env,
                    &clone.repo,
                    &self.checked_projects_folder().await?,
                    &clone.organization_id,
                )
                .await?;
                self.added(&row).await
            }
            Body::CreateProject(create) => {
                let login_env = if create.git_login_id.is_empty() {
                    None
                } else {
                    Some(self.logged_in_env(&create.git_login_id).await?)
                };
                let env = organization_env(
                    self.paths(),
                    &self.organization_or_first(&create.organization_id)?,
                    &create.git_login_id,
                );
                let created = add_create::create_project(
                    &self.add_context()?,
                    &create.name,
                    login_env.as_deref(),
                    create.private,
                    &self.checked_projects_folder().await?,
                    &create.organization_id,
                    &env,
                )
                .await?;
                let outcome = self.added(&created.project).await?;
                match created.github_error {
                    // The local project is there and registered. The owner must know that GitHub has none.
                    Some(reason) => Err(failed(
                        ErrorCode::ToolFailed,
                        format!("the project was made on this host, and GitHub did not take it: {reason}"),
                    )),
                    None => Ok(outcome),
                }
            }
            Body::UpdateProject(update) => self.update_project(update).await.map(Outcome::Project),
            Body::RemoveProject(remove) => self.remove_project(&remove.project_id).await.map(|()| Outcome::Done(pb::Done {})),
            Body::CreateWorkspace(create) => self.create_workspace(create).await.map(Outcome::Workspace),
            Body::RetryWorkspace(retry) => self.retry_workspace(&retry.workspace_id).await.map(Outcome::Workspace),
            Body::DiscardWorkspace(discard) => self
                .discard_workspace(&discard.workspace_id)
                .await
                .map(|()| Outcome::Done(pb::Done {})),
            Body::CopyAgain(copy) => self.copy_again(&copy.workspace_id).await.map(Outcome::Workspace),
            Body::CreateOrganization(create) => self.create_organization(create).map(Outcome::Organization),
            Body::UpdateOrganization(update) => self
                .update_organization(update.organization.unwrap_or_default())
                .map(Outcome::Organization),
            Body::CreateGitLogin(create) => self.create_git_login(&create.name).await.map(Outcome::GitLogin),
            Body::CheckGitLogin(check) => self.check_login(&check.git_login_id).await.map(Outcome::GitLogin),
            Body::OpenTerminal(open) => self.open_terminal(open, local).await.map(Outcome::Terminal),
            // Part 3 (CONTRACTS-3.md section 11.1).
            Body::CreateChat(create) => self.create_chat(create).await.map(Outcome::Chat),
            Body::UpdateChat(update) => self.update_chat(update).await.map(Outcome::Chat),
            Body::SendPrompt(send) => self.send_prompt(send).await.map(Outcome::Prompt),
            Body::CancelPrompt(cancel) => self.cancel_prompt(cancel).await.map(done),
            Body::InterruptChat(interrupt) => self.interrupt_chat(interrupt).await.map(done),
            Body::AnswerApproval(answer) => self.answer_approval(answer).await.map(done),
            Body::StopChat(stop) => self.stop_chat(&stop.chat_id).await.map(done),
            Body::RetryChat(retry) => self.retry_chat(&retry.chat_id).await.map(done),
            Body::ReadEvents(read) => self.read_events(read).await.map(Outcome::Events),
            Body::ListCheckpoints(list) => self.list_checkpoints(&list.workspace_id).map(Outcome::Checkpoints),
            Body::RestoreCheckpoint(restore) => self.restore_checkpoint_checked(restore).await,
            // The third version of CONTRACTS-3.md (sections 15 and 16).
            Body::UploadAttachment(part) => self.upload_attachment(part).await.map(Outcome::Upload),
            // The hub serves the agents of this host only: its replies hold
            // paths of the host (16.4), which no device may read.
            Body::HubCall(_) if !local => Err(failed(
                ErrorCode::FailedPrecondition,
                "the tool hub answers only on the local socket of the host",
            )),
            Body::HubCall(call) => self.hub_call(call, caller).await.map(Outcome::HubReply),
            // Part 6 (CONTRACTS-6.md section 2). `review.rs` has the wiring
            // of the cards E42, E43 and E44; card E47 is in the store.
            Body::ListFiles(list) => self.list_files(list).await.map(Outcome::Files),
            Body::ReadFile(read) => self.read_file(read).await.map(Outcome::File),
            Body::WriteFile(write) => self.write_file(write).await.map(Outcome::File),
            Body::DiffWorkspace(ask) => self.diff_workspace(ask).await.map(Outcome::Diff),
            Body::DiffFile(ask) => self.diff_file(ask).await.map(Outcome::FileDiff),
            Body::PushBranch(push) => self.push_branch(push).await,
            Body::CreatePullRequest(create) => self.create_pull_request(create).await.map(Outcome::PullRequest),
            Body::UsageQuery(query) => self.store(|s| s.usage_query(&query)).map(Outcome::UsageReport),
            Body::LimitHistory(query) => self.store(|s| s.limit_history(&query)).map(Outcome::LimitSamples),
            // Card E45: `archive.rs`.
            Body::PreviewArchive(ask) => self.preview_archive(ask).await.map(Outcome::ArchivePreview),
            Body::ArchiveWorkspace(ask) => self.archive_workspace(ask).await.map(Outcome::Workspace),
            Body::RestoreWorkspace(ask) => self.restore_workspace(ask).await.map(Outcome::Workspace),
            Body::DeleteWorkspace(ask) => self.delete_workspace(ask).await.map(done),
            // Part 5 (CONTRACTS-5.md section 2): each command to the one
            // function of the card that owns it.
            Body::UpsertAgent(upsert) => self.upsert_agent(upsert).await.map(Outcome::Agent),
            Body::RemoveAgent(remove) => self.remove_agent(remove).await.map(done),
            Body::CheckAgent(check) => self.check_agent(check).await.map(Outcome::AgentStatus),
            Body::OpenAgentLogin(open) => self.open_agent_login(open).await.map(Outcome::Terminal),
            Body::ReadProjectConfig(read) => self.read_project_config(read).await.map(Outcome::ProjectConfig),
            Body::AllowProjectConfig(allow) => self.allow_project_config(allow).await.map(done),
            Body::RemoveNestedRepo(remove) => self.remove_nested_repo(remove).await.map(done),
            Body::ListModels(list) => self.list_models(list).await.map(Outcome::Models),
            // Part 4 (CONTRACTS-4.md section 2). `guard` ran before these arms.
            Body::UpsertMcpServer(up) => self.upsert_mcp_server(up).await.map(Outcome::McpServer),
            Body::RemoveMcpServer(rm) => self.remove_mcp_server(&rm.server_id).await.map(done),
            Body::SetMcpSecret(set) => self.set_mcp_secret(set).await.map(done),
            Body::BeginMcpLogin(begin) => self.begin_mcp_login(begin).await.map(Outcome::McpLogin),
            Body::FinishMcpLogin(finish) => self.finish_mcp_login(finish).await.map(Outcome::McpServer),
            Body::ReconnectMcpServer(re) => self.reconnect_mcp_server(&re.server_id).await.map(Outcome::McpServer),
            Body::ListChatTools(list) => self.list_chat_tools(&list.chat_id).await.map(Outcome::ChatTools),
            Body::SetToolState(set) => self.set_tool_state(set).await.map(done),
            Body::UpsertSubagent(up) => self.upsert_subagent(up).await.map(Outcome::Subagent),
            Body::RemoveSubagent(rm) => self.remove_subagent(&rm.subagent_id).await.map(done),
            Body::ReadSubagent(read) => self.read_subagent(&read.subagent_id).await.map(Outcome::Subagent),
            Body::RegisterDevice(reg) => self.register_device(caller, reg).await.map(Outcome::Device),
            Body::UnregisterDevice(_) => self.unregister_device(caller).await.map(done),
            Body::AnswerDeviceRun(answer) => self.answer_device_run(caller, answer).await.map(done),
            Body::RunDeviceCommand(run) => device_run::run(&run, &self.inner.options.home).await.map(Outcome::DeviceRunResult),
            // Part 7 (CONTRACTS-7.md section 8): the cards of S7b fill these.
            Body::AnswerPair(_)
            | Body::RegisterPush(_)
            | Body::RemovePush(_)
            | Body::SetPresence(_)
            | Body::SetPushKey(_)
            | Body::BeginPairing(_)
            | Body::EndPairing(_) => Err(part7_later()),
            // The name only: a field of a command can hold a secret.
            other => Err(EngineError::internal(
                "a command",
                format!("{} is not a command of this engine", body_name(&other)),
            )),
        }
    }

    fn folder_of(&self, token: &str) -> Result<PathBuf, EngineError> {
        if token.is_empty() {
            return Ok(self.inner.options.home.clone());
        }
        let tokens = self
            .inner
            .tokens
            .lock()
            .map_err(|_| EngineError::internal("the folder tokens", "their lock is poisoned"))?;
        tokens
            .folder_of(token)
            .ok_or_else(|| EngineError::not_found("this folder token is not known to this engine. List the folder again"))
    }

    fn list_folder(&self, token: &str) -> Result<pb::FolderList, EngineError> {
        let folder = self.folder_of(token)?;
        let mains: Vec<PathBuf> = self
            .store(|s| s.projects())?
            .into_iter()
            .map(|p| PathBuf::from(p.main_path))
            .collect();
        let mut tokens = self
            .inner
            .tokens
            .lock()
            .map_err(|_| EngineError::internal("the folder tokens", "their lock is poisoned"))?;
        folders::list_folder(&mut tokens, &folder, &|entry| {
            std::fs::canonicalize(entry).is_ok_and(|resolved| mains.contains(&resolved))
        })
    }

    fn organization_or_first(&self, organization_id: &str) -> Result<String, EngineError> {
        if organization_id.is_empty() {
            self.store(|s| s.first_organization_id())
        } else {
            Ok(organization_id.to_string())
        }
    }

    /// The environment of a login that works: `GH_CONFIG_DIR`. `NOT_FOUND`
    /// for no such login, `FAILED_PRECONDITION` when it is logged out.
    async fn logged_in_env(&self, git_login_id: &str) -> Result<Vec<(String, String)>, EngineError> {
        self.store(|s| s.git_login(git_login_id))?
            .ok_or_else(|| EngineError::not_found(format!("no GitHub login {git_login_id}")))?;
        let folder = self.paths().gh_login(git_login_id);
        let (state, _) = logins::check(self.tools()?, &folder).await?;
        if state != pb::GitLoginState::LoggedIn {
            return Err(failed(
                ErrorCode::FailedPrecondition,
                "this GitHub login is logged out. Log in first, in its terminal",
            ));
        }
        Ok(logins::login_env(&folder))
    }

    /// After a project was added: its event, and the workspace of a plain folder.
    async fn added(&self, row: &ProjectRow) -> Result<Outcome, EngineError> {
        let project = self.publish_project(row).await;
        for workspace in self.store(|s| s.workspaces_of(&row.project_id))? {
            self.publish_workspace(&workspace);
        }
        Ok(Outcome::Project(project))
    }

    async fn update_project(&self, update: pb::UpdateProject) -> Result<pb::Project, EngineError> {
        let mut row = self.project(&update.project_id)?;
        row.name = check_name("a project", &update.name)?;
        check_branch_prefix(&update.branch_prefix)?;
        row.branch_prefix = update.branch_prefix;
        row.organization_id = self.organization_or_first(&update.organization_id)?;
        if self.store(|s| s.organization(&row.organization_id))?.is_none() {
            return Err(EngineError::not_found(format!("no organization {}", row.organization_id)));
        }
        // An approval is for the text that the owner saw: it must travel
        // in the same request. The text of the store could come from a file
        // that changed since he looked.
        if update.approve_setup && update.settings.is_none() {
            return Err(EngineError::invalid(
                "approve_setup needs the settings with the setup command that is approved",
            ));
        }
        // The store refuses a name that another project has. That must be
        // known before the project file is written. The store compares
        // without the case of A to Z (CONTRACTS-2.md section 2).
        let taken = self
            .store(|s| s.projects())?
            .iter()
            .any(|other| other.project_id != row.project_id && other.name.eq_ignore_ascii_case(&row.name));
        if taken {
            return Err(failed(
                ErrorCode::AlreadyExists,
                format!("a project has the name {} already", row.name),
            ));
        }
        let with_settings = update.settings.is_some();
        if let Some(settings) = update.settings {
            project_file::check_settings(&settings)?;
            project_file::check_branch_name(&settings.base_branch)?;
            // The file first: when it cannot be written (a broken file is
            // never written over), the store keeps the old values too.
            project_file::write(Path::new(&row.main_path), &settings)?;
            row.settings = settings;
        }
        self.store(|s| s.update_project(&row))?;
        if with_settings {
            // `approve_setup` is the tick of the owner: on approves exactly
            // this text, off takes a stored approval back (section 6.1,
            // step 7). An empty text approves nothing.
            let command = if update.approve_setup {
                row.settings.setup_command.trim()
            } else {
                ""
            };
            self.store(|s| s.approve_setup(&row.project_id, command))?;
        }
        Ok(self.publish_project(&row).await)
    }

    async fn remove_project(&self, project_id: &str) -> Result<(), EngineError> {
        let row = self.project(project_id)?;
        let workspaces = self.store(|s| s.workspaces_of(project_id))?;
        if row.kind == pb::ProjectKind::Git && !workspaces.is_empty() {
            return Err(failed(ErrorCode::FailedPrecondition, "this project still has workspaces"));
        }
        // The one workspace of a plain folder goes with it. No file is touched.
        for workspace in workspaces {
            for terminal in self.registry().terminals_of(&workspace.workspace_id) {
                self.registry().close(&terminal).await;
            }
            self.store(|s| s.remove_workspace(&workspace.workspace_id))?;
            self.registry().publish(|snapshot| {
                snapshot.workspaces.retain(|old| old.workspace_id != workspace.workspace_id);
                Some(Event::WorkspaceRemoved(pb::Removed {
                    id: workspace.workspace_id.clone(),
                }))
            });
        }
        self.store(|s| s.remove_project(project_id))?;
        self.registry().publish(|snapshot| {
            snapshot.projects.retain(|old| old.project_id != project_id);
            Some(Event::ProjectRemoved(pb::Removed {
                id: project_id.to_string(),
            }))
        });
        Ok(())
    }

    // ---------------------------------------- organizations and logins

    fn write_gitconfig(&self, organization: &pb::Organization) -> Result<(), EngineError> {
        let gh = if organization.git_login_id.is_empty() {
            None
        } else {
            self.tools().ok().map(|tools| tools.gh.clone())
        };
        let text = logins::gitconfig_text(
            &self.inner.options.home,
            &organization.git_name,
            &organization.git_email,
            gh.as_deref(),
        )?;
        logins::write_gitconfig(&self.paths().gitconfig(&organization.organization_id), &text)
    }

    fn create_organization(&self, create: pb::CreateOrganization) -> Result<pb::Organization, EngineError> {
        if !is_valid_id(&create.organization_id) {
            return Err(EngineError::invalid("the ID of an organization is a UUID of version 4"));
        }
        let organization = pb::Organization {
            organization_id: create.organization_id,
            name: check_name("an organization", &create.name)?,
            created_ms: now_ms(),
            ..Default::default()
        };
        self.store(|s| s.insert_organization(&organization))?;
        self.write_gitconfig(&organization)?;
        self.publish_organization(&organization);
        Ok(organization)
    }

    fn update_organization(&self, mut organization: pb::Organization) -> Result<pb::Organization, EngineError> {
        organization.name = check_name("an organization", &organization.name)?;
        for account in &organization.accounts {
            check_name("an account", &account.name)?;
            if !is_valid_id(&account.account_id) || !["claude", "codex", "acp"].contains(&account.agent.as_str()) {
                return Err(EngineError::invalid(
                    "an account has a UUID as its ID, and its agent is claude, codex or acp",
                ));
            }
        }
        if !["", "automatic", "manual"].contains(&organization.account_change.as_str()) {
            return Err(EngineError::invalid("account_change is automatic or manual"));
        }
        // The text of the git config says if the identity is fine, before anything is stored.
        logins::gitconfig_text(&self.inner.options.home, &organization.git_name, &organization.git_email, None)?;
        self.store(|s| s.update_organization(&organization))?;
        let organization = self
            .store(|s| s.organization(&organization.organization_id))?
            .ok_or_else(|| EngineError::not_found("the organization is gone"))?;
        self.write_gitconfig(&organization)?;
        self.publish_organization(&organization);
        Ok(organization)
    }

    async fn create_git_login(&self, name: &str) -> Result<pb::GitLogin, EngineError> {
        let row = GitLoginRow {
            git_login_id: new_id(),
            name: check_name("a GitHub login", name)?,
            created_ms: now_ms(),
        };
        self.store(|s| s.insert_git_login(&row))?;
        let folder = self.paths().gh_login(&row.git_login_id);
        let opened = async {
            logins::make_login_folder(&folder)?;
            // The owner types `gh auth login` in this terminal. It is the
            // flow of the vendor: the engine reads no token and writes none.
            self.registry()
                .open(OpenSpec {
                    cwd: self.inner.options.home.clone(),
                    env: logins::login_env(&folder),
                    name: "GitHub login".to_string(),
                    folder_private: true,
                    git_login_id: row.git_login_id.clone(),
                    ..OpenSpec::default()
                })
                .await
        };
        let terminal = match opened.await {
            Ok(terminal) => terminal,
            Err(error) => {
                // A login with no terminal is of no use, and its row would
                // hold the name: the row and the folder go again.
                if let Err(error) = self.store(|s| s.remove_git_login(&row.git_login_id)) {
                    tracing::warn!(%error, "the row of a login that did not start could not be removed");
                }
                if let Err(error) = tokio::fs::remove_dir_all(&folder).await
                    && error.kind() != std::io::ErrorKind::NotFound
                {
                    tracing::warn!(%error, "the folder of a login that did not start could not be removed");
                }
                return Err(error);
            }
        };
        self.check_when_ended(&row.git_login_id, &terminal.terminal_id);
        if let Ok(mut logins) = self.inner.logins.lock() {
            logins.insert(
                row.git_login_id.clone(),
                LoginState {
                    state: pb::GitLoginState::LoggedOut as i32,
                    account: String::new(),
                    terminal_id: terminal.terminal_id,
                },
            );
        }
        let login = self.pb_login(&row);
        self.publish_login(&login);
        Ok(login)
    }

    /// Asks `gh` again when the terminal of a login ends: the owner typed
    /// `gh auth login` there (CONTRACTS-2.md section 7).
    fn check_when_ended(&self, git_login_id: &str, terminal_id: &str) {
        let Some(session) = self.registry().session(terminal_id) else {
            return;
        };
        let (engine, git_login_id, mut status) = (self.clone(), git_login_id.to_string(), session.status());
        tokio::spawn(async move {
            // An error here: the terminal was closed. Then it ended too.
            let _ = status.wait_for(|status| status.state == SessionState::Exited).await;
            // A planned stop ends every terminal. That is no login.
            if engine.registry().is_shutting_down() {
                return;
            }
            if let Err(error) = engine.check_login(&git_login_id).await {
                tracing::warn!(%error, "a GitHub login could not be checked after its terminal ended");
            }
        });
    }

    pub(crate) async fn check_login(&self, git_login_id: &str) -> Result<pb::GitLogin, EngineError> {
        let row = self
            .store(|s| s.git_login(git_login_id))?
            .ok_or_else(|| EngineError::not_found(format!("no GitHub login {git_login_id}")))?;
        let (state, account) = logins::check(self.tools()?, &self.paths().gh_login(git_login_id)).await?;
        if let Ok(mut logins) = self.inner.logins.lock() {
            let entry = logins.entry(git_login_id.to_string()).or_default();
            entry.state = state as i32;
            entry.account = account;
        }
        let login = self.pb_login(&row);
        self.publish_login(&login);
        Ok(login)
    }

    // ------------------------------------------------------- terminals

    async fn open_terminal(&self, open: pb::OpenTerminal, local: bool) -> Result<pb::TerminalInfo, EngineError> {
        let named = [
            !open.folder.is_empty(),
            !open.workspace_id.is_empty(),
            !open.folder_token.is_empty(),
        ]
        .iter()
        .filter(|set| **set)
        .count();
        if named > 1 {
            return Err(EngineError::invalid("at most one of folder, workspace_id and folder_token"));
        }
        if !open.workspace_id.is_empty() {
            let workspace = self.workspace(&open.workspace_id)?;
            self.not_archived(&workspace)?;
            let project = self.project(&workspace.project_id)?;
            let has_folder = project.kind == pb::ProjectKind::Folder
                || workspace.state == pb::WorkspaceState::Ready as i32
                || (workspace.step > pb::WorkspaceStep::Worktree as i32 && self.paths().workspace(&workspace.workspace_id).is_dir());
            if !has_folder {
                return Err(failed(ErrorCode::FailedPrecondition, "this workspace has no folder yet"));
            }
            let login = self.login_of(&project.organization_id)?;
            return self
                .registry()
                .open(OpenSpec {
                    cwd: workspace_folder(self.paths(), &project, &workspace),
                    env: workspace_env(self.paths(), &project, &workspace, &login),
                    cols: open.cols,
                    rows: open.rows,
                    workspace_id: workspace.workspace_id,
                    ..OpenSpec::default()
                })
                .await;
        }
        if !open.folder_token.is_empty() {
            return self
                .registry()
                .open(OpenSpec {
                    cwd: self.folder_of(&open.folder_token)?,
                    cols: open.cols,
                    rows: open.rows,
                    folder_private: true,
                    ..OpenSpec::default()
                })
                .await;
        }
        // A typed path: only the tool on the local socket may send one.
        if !local && !open.folder.is_empty() {
            return Err(EngineError::invalid(
                "a client on the network names a folder by its token, not by its path",
            ));
        }
        let result = self
            .registry()
            .execute(pb::Command {
                command_id: new_id(),
                body: Some(Body::OpenTerminal(open)),
            })
            .await;
        match result.result {
            Some(Outcome::Terminal(info)) => Ok(info),
            Some(Outcome::Error(error)) => Err(EngineError::new(
                ErrorCode::try_from(error.code).unwrap_or(ErrorCode::Internal),
                error.message,
            )),
            other => Err(EngineError::internal("open_terminal", format!("the registry answered {other:?}"))),
        }
    }

    /// The commands whose result is stored for 7 days (section 5).
    fn is_stored(body: &Body) -> bool {
        matches!(
            body,
            Body::OpenProject(_)
                | Body::CloneProject(_)
                | Body::CreateProject(_)
                | Body::RemoveProject(_)
                | Body::CreateWorkspace(_)
                | Body::RetryWorkspace(_)
                | Body::DiscardWorkspace(_)
                | Body::CopyAgain(_)
                | Body::CreateOrganization(_)
                | Body::CreateGitLogin(_)
                | Body::OpenTerminal(_)
                | Body::CreateChat(_)
                | Body::RestoreCheckpoint(_)
                // Part 6 (the table of CONTRACTS-6.md section 2).
                | Body::WriteFile(_)
                | Body::PushBranch(_)
                | Body::CreatePullRequest(_)
                | Body::ArchiveWorkspace(_)
                | Body::RestoreWorkspace(_)
                | Body::DeleteWorkspace(_)
                // Part 5 (the table of CONTRACTS-5.md section 2).
                | Body::OpenAgentLogin(_)
                // Part 4 (the table of CONTRACTS-4.md section 2).
                | Body::FinishMcpLogin(_)
                | Body::RunDeviceCommand(_)
        )
    }

    async fn execute_command(&self, command: pb::Command, caller: &Caller) -> pb::CommandResult {
        let command_id = command.command_id.clone();
        let answer = |result: Result<Outcome, EngineError>| pb::CommandResult {
            command_id: command_id.clone(),
            result: Some(result.unwrap_or_else(|error| Outcome::Error(error.to_pb()))),
        };
        if !is_valid_id(&command_id) {
            return answer(Err(EngineError::invalid("the command ID is not a UUID of version 4")));
        }
        // As the registry does for the commands of part 1.
        if self.registry().is_shutting_down() || self.chats_stopping() {
            return answer(Err(EngineError::new(ErrorCode::ShuttingDown, "the engine stops")));
        }
        let Some(body) = command.body else {
            return answer(Err(EngineError::invalid("the command has no body")));
        };
        // Before the stored results too: a result of the app never goes to a caller that the guard refuses.
        if let Err(error) = self.guard(&body, caller) {
            return answer(Err(error));
        }
        let stored = Engine::is_stored(&body);
        let ttl = limits::COMMAND_RESULT_TTL.as_millis() as u64;
        let stored_result = || {
            if !stored {
                return None;
            }
            let bytes = self.store(|s| s.stored_result(&command_id, now_ms(), ttl)).ok()??;
            pb::CommandResult::decode(bytes.as_slice()).ok()
        };
        if let Some(result) = stored_result() {
            return result;
        }
        // A command with the ID of one that runs now waits for that one.
        let (done, waiting) = {
            let Ok(mut running) = self.inner.running.lock() else {
                return answer(Err(EngineError::internal("the commands", "their lock is poisoned")));
            };
            match running.get(&command_id) {
                Some(waiting) => (None, Some(waiting.clone())),
                None => {
                    let (done, waiting) = watch::channel(None);
                    running.insert(command_id.clone(), waiting);
                    (Some(done), None)
                }
            }
        };
        if let Some(mut waiting) = waiting {
            return match waiting.wait_for(Option::is_some).await {
                Ok(result) => result
                    .clone()
                    .unwrap_or_else(|| answer(Err(EngineError::internal("a command", "no result")))),
                Err(_) => answer(Err(EngineError::internal(
                    "a command",
                    "the first run of this ID ended with no result",
                ))),
            };
        }
        // A run with this ID can have ended between the look at the stored
        // results and the look at the running commands. It stored its
        // result before it left `running`, so the result is there now.
        let again = stored_result();
        let ran = again.is_none();
        let result = match again {
            Some(result) => result,
            None => answer(self.run(body, caller).await),
        };
        if ran
            && stored
            && let Err(error) = self.store(|s| s.store_result(&command_id, now_ms(), &result.encode_to_vec()))
        {
            tracing::error!(%error, "the result of a command could not be stored");
        }
        if let Some(done) = done {
            let _ = done.send(Some(result.clone()));
        }
        if let Ok(mut running) = self.inner.running.lock() {
            running.remove(&command_id);
        }
        result
    }
}

impl Upper for Engine {
    fn takes(&self, command: &pb::Command, _local: bool) -> bool {
        !matches!(
            command.body,
            Some(Body::ResizeTerminal(_)) | Some(Body::CloseTerminal(_)) | Some(Body::ListTerminals(_)) | None
        )
    }

    fn beside(&self, command: &pb::Command) -> bool {
        matches!(
            command.body,
            Some(Body::ListRepos(_))
                | Some(Body::CloneProject(_))
                | Some(Body::CreateProject(_))
                | Some(Body::CheckGitLogin(_))
                | Some(Body::CopyAgain(_))
                | Some(Body::DiscardWorkspace(_))
                | Some(Body::RestoreCheckpoint(_))
                // A process that does not listen takes seconds to stop.
                | Some(Body::StopChat(_))
                // Part 6 (the table of CONTRACTS-6.md section 2): git and
                // `gh` take their time, and a big query of the usage too.
                | Some(Body::ListFiles(_))
                | Some(Body::DiffWorkspace(_))
                | Some(Body::DiffFile(_))
                | Some(Body::PushBranch(_))
                | Some(Body::CreatePullRequest(_))
                | Some(Body::UsageQuery(_))
                | Some(Body::LimitHistory(_))
                // An archive waits for the agents to stop, and moves files.
                | Some(Body::PreviewArchive(_))
                | Some(Body::ArchiveWorkspace(_))
                | Some(Body::RestoreWorkspace(_))
                | Some(Body::DeleteWorkspace(_))
                // Part 5 (the table of CONTRACTS-5.md section 2): a program
                // of an agent, the files of a workspace, git, a side process.
                | Some(Body::CheckAgent(_))
                | Some(Body::ReadProjectConfig(_))
                | Some(Body::RemoveNestedRepo(_))
                | Some(Body::ListModels(_))
                // Part 4 (the "yes" rows of CONTRACTS-4.md section 2): a
                // call of the hub can wait many minutes, a login asks a
                // server, a device command runs.
                | Some(Body::HubCall(_))
                | Some(Body::RemoveMcpServer(_))
                | Some(Body::BeginMcpLogin(_))
                | Some(Body::FinishMcpLogin(_))
                | Some(Body::ReconnectMcpServer(_))
                | Some(Body::ListChatTools(_))
                | Some(Body::ReadSubagent(_))
                | Some(Body::RunDeviceCommand(_))
        )
    }

    fn execute(&self, command: pb::Command, local: bool) -> std::pin::Pin<Box<dyn std::future::Future<Output = pb::CommandResult> + Send>> {
        let caller = Caller {
            local,
            ..Default::default()
        };
        self.execute_from(command, &caller)
    }

    fn execute_from(
        &self,
        command: pb::Command,
        caller: &Caller,
    ) -> std::pin::Pin<Box<dyn std::future::Future<Output = pb::CommandResult> + Send>> {
        let (engine, caller) = (self.clone(), caller.clone());
        Box::pin(async move { engine.execute_command(command, &caller).await })
    }

    fn watch_device(
        &self,
        caller: &Caller,
    ) -> std::pin::Pin<Box<dyn std::future::Future<Output = Result<DeviceSubscription, EngineError>> + Send>> {
        let (engine, caller) = (self.clone(), caller.clone());
        Box::pin(async move { engine.watch_device(&caller).await })
    }

    fn connection_closed(&self, caller: &Caller) {
        self.hub_connection_closed(caller);
    }

    fn refresh(&self) -> std::pin::Pin<Box<dyn std::future::Future<Output = ()> + Send>> {
        let engine = self.clone();
        Box::pin(async move {
            if let Err(error) = engine.refresh_projects().await {
                tracing::warn!(%error, "the projects could not be read again for a new subscriber");
            }
            // The ports too: a new subscriber does not wait for the next
            // look of `PORT_SCAN_INTERVAL` to see them.
            if let Err(error) = engine.publish_ports().await {
                tracing::warn!(%error, "the ports could not be scanned for a new subscriber");
            }
        })
    }

    fn forward_target(
        &self,
        workspace_id: String,
        port: u16,
    ) -> std::pin::Pin<Box<dyn std::future::Future<Output = Result<Vec<std::net::SocketAddr>, EngineError>> + Send>> {
        let engine = self.clone();
        Box::pin(async move { engine.forward_target(&workspace_id, port).await })
    }

    fn watch_git(
        &self,
        workspace_id: String,
    ) -> std::pin::Pin<Box<dyn std::future::Future<Output = Result<watch::Receiver<pb::GitState>, EngineError>> + Send>> {
        let engine = self.clone();
        Box::pin(async move { engine.watch_git(&workspace_id).await })
    }

    fn watch_session(
        &self,
        chat_id: String,
        position: Option<pb::Position>,
        lagged: bool,
    ) -> std::pin::Pin<Box<dyn std::future::Future<Output = Result<pitwall_term::registry::SessionSubscription, EngineError>> + Send>> {
        let engine = self.clone();
        Box::pin(async move { engine.watch_session(&chat_id, position, lagged).await })
    }
}

/// The snake-case name of a command, for an error that must not hold a field
/// of the command (CONTRACTS-4.md 21.2: the value of `set_mcp_secret` is a
/// secret).
fn body_name(body: &Body) -> &'static str {
    match body {
        Body::OpenTerminal(_) => "open_terminal",
        Body::ResizeTerminal(_) => "resize_terminal",
        Body::CloseTerminal(_) => "close_terminal",
        Body::ListTerminals(_) => "list_terminals",
        Body::ListFolder(_) => "list_folder",
        Body::OpenProject(_) => "open_project",
        Body::ListRepos(_) => "list_repos",
        Body::CloneProject(_) => "clone_project",
        Body::CreateProject(_) => "create_project",
        Body::UpdateProject(_) => "update_project",
        Body::RemoveProject(_) => "remove_project",
        Body::CreateWorkspace(_) => "create_workspace",
        Body::RetryWorkspace(_) => "retry_workspace",
        Body::DiscardWorkspace(_) => "discard_workspace",
        Body::CopyAgain(_) => "copy_again",
        Body::CreateOrganization(_) => "create_organization",
        Body::UpdateOrganization(_) => "update_organization",
        Body::CreateGitLogin(_) => "create_git_login",
        Body::CheckGitLogin(_) => "check_git_login",
        Body::CreateChat(_) => "create_chat",
        Body::UpdateChat(_) => "update_chat",
        Body::SendPrompt(_) => "send_prompt",
        Body::CancelPrompt(_) => "cancel_prompt",
        Body::InterruptChat(_) => "interrupt_chat",
        Body::AnswerApproval(_) => "answer_approval",
        Body::StopChat(_) => "stop_chat",
        Body::RetryChat(_) => "retry_chat",
        Body::ReadEvents(_) => "read_events",
        Body::ListCheckpoints(_) => "list_checkpoints",
        Body::RestoreCheckpoint(_) => "restore_checkpoint",
        Body::UploadAttachment(_) => "upload_attachment",
        Body::HubCall(_) => "hub_call",
        Body::ListFiles(_) => "list_files",
        Body::ReadFile(_) => "read_file",
        Body::WriteFile(_) => "write_file",
        Body::DiffWorkspace(_) => "diff_workspace",
        Body::DiffFile(_) => "diff_file",
        Body::CreatePullRequest(_) => "create_pull_request",
        Body::PreviewArchive(_) => "preview_archive",
        Body::ArchiveWorkspace(_) => "archive_workspace",
        Body::RestoreWorkspace(_) => "restore_workspace",
        Body::DeleteWorkspace(_) => "delete_workspace",
        Body::UsageQuery(_) => "usage_query",
        Body::LimitHistory(_) => "limit_history",
        Body::PushBranch(_) => "push_branch",
        Body::UpsertAgent(_) => "upsert_agent",
        Body::RemoveAgent(_) => "remove_agent",
        Body::CheckAgent(_) => "check_agent",
        Body::OpenAgentLogin(_) => "open_agent_login",
        Body::ListModels(_) => "list_models",
        Body::AllowProjectConfig(_) => "allow_project_config",
        Body::RemoveNestedRepo(_) => "remove_nested_repo",
        Body::ReadProjectConfig(_) => "read_project_config",
        Body::UpsertMcpServer(_) => "upsert_mcp_server",
        Body::RemoveMcpServer(_) => "remove_mcp_server",
        Body::SetMcpSecret(_) => "set_mcp_secret",
        Body::BeginMcpLogin(_) => "begin_mcp_login",
        Body::FinishMcpLogin(_) => "finish_mcp_login",
        Body::ReconnectMcpServer(_) => "reconnect_mcp_server",
        Body::ListChatTools(_) => "list_chat_tools",
        Body::SetToolState(_) => "set_tool_state",
        Body::UpsertSubagent(_) => "upsert_subagent",
        Body::RemoveSubagent(_) => "remove_subagent",
        Body::ReadSubagent(_) => "read_subagent",
        Body::RegisterDevice(_) => "register_device",
        Body::UnregisterDevice(_) => "unregister_device",
        Body::AnswerDeviceRun(_) => "answer_device_run",
        Body::RunDeviceCommand(_) => "run_device_command",
        Body::AnswerPair(_) => "answer_pair",
        Body::RegisterPush(_) => "register_push",
        Body::RemovePush(_) => "remove_push",
        Body::SetPresence(_) => "set_presence",
        Body::SetPushKey(_) => "set_push_key",
        Body::BeginPairing(_) => "begin_pairing",
        Body::EndPairing(_) => "end_pairing",
    }
}

/// The answer to a command of part 7 until its card is built. S7b replaces
/// each use with the call of its card.
fn part7_later() -> EngineError {
    EngineError::invalid("not built yet")
}

/// The copy step of a workspace, for `create.rs` and `copy_again`.
pub(crate) async fn copy_step(engine: &Engine, project: &ProjectRow, worktree: &Path, replace: bool) -> Result<(), EngineError> {
    let env = engine.project_env(project)?;
    let tracked = git::tracked(engine.tools()?, worktree, &env).await?;
    let options = copy::CopyOptions {
        patterns: project.settings.copy_list.clone(),
        skip_names: copy::REBUILDABLE_DEFAULT
            .iter()
            .map(|name| name.to_string())
            .chain(project.settings.rebuildable.iter().cloned())
            .collect(),
        shared_folders: project.settings.shared_folders.clone(),
        tracked,
        replace,
    };
    let (main, worktree) = (PathBuf::from(&project.main_path), worktree.to_path_buf());
    let report = tokio::task::spawn_blocking(move || copy::copy_files(&main, &worktree, &options))
        .await
        .map_err(|error| EngineError::internal("the copy step", error))??;
    for path in &report.too_big {
        tracing::warn!(%path, "a file of the copy list is over the size limit and was left out");
    }
    for path in &report.left_alone {
        tracing::warn!(%path, "the workspace holds something that is not a plain file at a path of the copy list. Nothing was written there");
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    /// CONTRACTS-2.md 3.2: an origin that is a path of the host is never
    /// sent. `git clone file:///...` gives such an origin with a scheme.
    #[test]
    fn e31_a_file_origin_is_a_path_of_the_host() {
        assert!(is_host_path("file:///Users/ana/repos/alpha.git"));
        assert!(is_host_path("FILE:///Users/ana/repos/alpha.git"));
        assert!(is_host_path("/Users/ana/repos/alpha.git"));
        assert!(is_host_path("../alpha.git"));
        for sent in ["", "https://github.com/a/b", "ssh://git@github.com/a/b", "git@github.com:a/b.git"] {
            assert!(!is_host_path(sent), "{sent}");
        }
    }
}

#[cfg(test)]
mod folder_access_tests {
    use super::*;

    #[tokio::test]
    async fn lead_a_folder_that_reads_or_does_not_exist_passes_the_look() {
        let dir = tempfile::tempdir().expect("temp dir");
        check_folder_access(dir.path()).await.expect("a folder that reads");
        check_folder_access(&dir.path().join("missing"))
            .await
            .expect("a folder that does not exist yet");
        // A file in place of the folder: an error that names no path.
        let file = dir.path().join("file");
        std::fs::write(&file, "x").expect("file");
        let error = check_folder_access(&file).await.expect_err("not a folder");
        assert_eq!(error.code, ErrorCode::FailedPrecondition);
        assert!(!error.message.contains(dir.path().to_str().expect("utf-8")));
    }
}

#[cfg(test)]
mod part7_tests {
    use pitwall_net::client::{Client, Credentials};
    use pitwall_net::conn::{self, Host, Via};
    use pitwall_net::devices::DeviceStore;
    use pitwall_net::local::LocalListener;
    use pitwall_term::registry::RegistryOptions;

    use super::*;

    /// The seven commands of part 7 on a connection of version 2 pass the
    /// version check and reach this engine, which answers them
    /// `INVALID_ARGUMENT` until the cards of S7b (CONTRACTS-7.md 15.2).
    #[tokio::test(flavor = "multi_thread")]
    async fn e702_unit_new_commands_on_version_2_are_not_built_yet() {
        let dir = tempfile::Builder::new().prefix("pw702w").tempdir_in("/tmp").expect("temp dir");
        let paths = Paths::new(dir.path().join("root"));
        std::fs::create_dir_all(dir.path().join("root/state")).expect("state");
        let store: SharedStore = Arc::new(Mutex::new(Store::open(&paths.store(), 1_000).expect("store")));
        let mut options = RegistryOptions::new(paths.clone());
        options.shell = vec!["/bin/sh".into()];
        options.store = Some(store.clone());
        let registry = Registry::load(options).await.expect("the registry");
        let _engine = Engine::start(EngineOptions {
            paths: paths.clone(),
            store,
            registry: registry.clone(),
            tools: Err(EngineError::not_found("no tools in this test")),
            home: dir.path().join("home"),
            documents_synced: false,
            desktop_synced: false,
        })
        .await
        .expect("the engine");
        let devices = DeviceStore::open(&paths.devices_file()).expect("the device store");
        let device_id = new_id();
        let token = devices.issue(&device_id, "test device").expect("a token");
        let (_stopping, stopped) = watch::channel(false);
        let host = Host {
            name: "Test Host".into(),
            build: pitwall_core::BUILD.into(),
            devices,
            registry,
            stopping: stopped,
        };
        let listener = LocalListener::bind(&paths.socket()).expect("the local socket");
        tokio::spawn(async move {
            while let Ok((rx, tx)) = listener.accept().await {
                tokio::spawn(conn::serve(rx, tx, "test".into(), Via::Local, host.clone()));
            }
        });
        let credentials = Credentials {
            device_id,
            token,
            build: pitwall_core::BUILD.into(),
        };
        let mut client = Client::connect_local(&paths.socket(), &credentials).await.expect("the handshake");
        assert_eq!(client.welcome().protocol, 2);
        // The three pairing commands are answered in pitwall-net, before the
        // upper engine (S7b): the tests of E716 prove them. Here: the four of
        // the upper engine, until their cards are built.
        for body in [
            Body::RegisterPush(pb::RegisterPush::default()),
            Body::RemovePush(pb::RemovePush {}),
            Body::SetPresence(pb::SetPresence::default()),
            Body::SetPushKey(pb::SetPushKey::default()),
        ] {
            let name = body_name(&body);
            match client.command(body).await.expect("a result").result {
                Some(Outcome::Error(error)) => {
                    assert_eq!(error.code, ErrorCode::InvalidArgument as i32, "{name}");
                    assert_eq!(error.message, "not built yet", "{name}");
                }
                other => panic!("{name}: {other:?}"),
            }
        }
    }
}
