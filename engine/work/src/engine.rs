//! Card E31 (lead). The engine above the registry: the commands of part 2
//! (CONTRACTS-2.md section 5), their stored results, and the events of
//! projects, workspaces, organizations and logins on the `host` stream.
//! `create.rs` has the steps of `create_workspace`. `chats.rs` (card E37)
//! has the chats of part 3 and their commands.

use std::collections::{BTreeMap, HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::time::Duration;

use bastion_core::limits::FOLDER_ACCESS_WAIT;
use std::sync::{Arc, Mutex};

use bastion_core::{EngineError, Paths, limits};
use bastion_net::devices::{CLI_DEVICE_ID, DeviceStore};
use bastion_protocol::commands::Answerer;
use bastion_protocol::ids::{is_valid_id, new_id};
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::host_event::Event;
use bastion_store::{GitLoginRow, IntentRow, ProjectRow, SharedStore, Store, StoreError, TerminalRow};
use bastion_term::registry::{
    Caller, DeviceSubscription, OpenSpec, PhoneSubscription, Registry, RestartPlace, TalkEvents, TalkInput, Upper,
};
use bastion_term::session::State as SessionState;
use prost::Message;
use tokio::sync::{Mutex as AsyncMutex, watch};

use crate::add_open::AddContext;
use crate::chats::hub_calls::HubCalls;
use crate::device_tool::DeviceTools;
use crate::folders::FolderTokens;
use crate::mcp_servers::Servers;
use crate::phone_tool::PhoneTools;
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

/// The role of the engine, as `bastiond --role` says (CONTRACTS-4.md 14.5
/// rule 1). Not a field of `EngineOptions`: four tests that exist build it
/// with every field. `bastiond` gives it to `Engine::start_with`.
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
    pub(crate) owner_memories: Mutex<()>,
    pub(crate) next_habit: std::sync::atomic::AtomicU64,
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
    /// Part 26: paired phones registered for Phone Bridge (CONTRACTS-26.md).
    pub(crate) phones: PhoneTools,
    /// Part 4: the workspaces where a nested run runs now (13.2 rule 4).
    pub(crate) run_locks: Mutex<HashSet<String>>,
    /// Part 7: what push keeps in memory (CONTRACTS-7.md 7.4, 12.3).
    pub(crate) push: crate::push_rows::PushState,
    /// Part 7: the sender to Apple, set once by the task of `push::start`;
    /// `set_push_key` makes it read the key again (7.5). Empty until then.
    pub(crate) apns: std::sync::OnceLock<crate::apns::ApnsSender>,
    /// Part 7: true while the task of `push::start` holds its subscription
    /// to the `host` stream. That task is no client: `host_clients` leaves
    /// it out, so `ports::watch` does not scan the ports for it.
    pub(crate) push_watches_host: std::sync::atomic::AtomicBool,
    /// Part 11: the part of a talk that runs on this host, and where talks
    /// reach ElevenLabs (CONTRACTS-11.md section 3, `talk.rs`).
    pub(crate) talks: crate::talk::Talks,
    /// Part 13: the finder's answers, the runs in progress and the sessions
    /// of the database browser (CONTRACTS-13.md 3.2, 3.3, 3.10).
    pub(crate) data: crate::data::Data,
    /// Part 17: the progress of each workspace and its loop (CONTRACTS-17.md 7.6).
    pub(crate) progress: crate::progress::ProgressWatch,
    pub(crate) activity: crate::review::activity::Recent,
    /// Part 19: the health of this machine, "Keep this Mac awake" and its
    /// restart (CONTRACTS-8.md section 19, `machine.rs`).
    pub(crate) machine: crate::machine::Machine,
    /// Cached model lists for Codex / OpenCode / Antigravity voice brains.
    pub(crate) voice_agents: crate::voice_providers::AgentBrainCache,
    /// A voice-agent edit can touch both the agent and dictation files.
    pub(crate) voice_agent_lock: Mutex<()>,
    pub(crate) speech_voices: Mutex<Option<crate::voice::SpeechVoices>>,
    /// Part 30: the events of Chief's cards, the lines that wait for each
    /// thread, and what each card keeps (CONTRACTS-30.md, `chief/`).
    pub(crate) chief: crate::chief::Chief,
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
/// path of the host (CONTRACTS-2.md 5.3). `home` is the home folder of the
/// engine: the text names `Documents`, `Desktop` and `Downloads` in it.
pub(crate) async fn check_folder_access(folder: &Path, home: &Path) -> Result<(), EngineError> {
    let probe = folder.to_path_buf();
    look_at_folder(&LOOKS, FOLDER_LOOKS, folder, home, move || std::fs::read_dir(&probe).map(|_| ())).await
}

/// What a look at a folder found: `None` while macOS holds it back.
type LookAnswer = Option<Result<(), std::io::ErrorKind>>;

/// A look at a folder whose thread has not returned yet.
#[derive(Clone)]
struct Look {
    id: u64,
    started: tokio::time::Instant,
    /// The end of the wait of the command that started the look.
    until: tokio::time::Instant,
    answer: watch::Receiver<LookAnswer>,
}

/// The looks of this process that have not ended. A thread that macOS
/// holds back stays blocked until macOS answers, so a command on a folder
/// joins its look and starts no thread, within limits (CONTRACTS-2.md 5.3b).
struct Looks {
    /// The newest look at each folder.
    by_folder: BTreeMap<PathBuf, Look>,
    /// Looks whose thread has not returned, also those a fresh look replaced.
    threads: usize,
    last_id: u64,
}

impl Looks {
    const fn new() -> Looks {
        Looks {
            by_folder: BTreeMap::new(),
            threads: 0,
            last_id: 0,
        }
    }
}

static LOOKS: Mutex<Looks> = Mutex::new(Looks::new());

/// The limits of the looks. A test gives shorter ones.
#[derive(Clone, Copy)]
struct LookLimits {
    wait: Duration,
    max_age: Duration,
    stuck_max: usize,
}

const FOLDER_LOOKS: LookLimits = LookLimits {
    wait: FOLDER_ACCESS_WAIT,
    max_age: limits::FOLDER_LOOK_MAX_AGE,
    stuck_max: limits::FOLDER_LOOKS_STUCK_MAX,
};

/// Held by the thread of a look. Dropped when the look returns (or panics):
/// the folder leaves the table, so the next command looks again, unless a
/// fresh look has replaced this one there.
struct Ending {
    table: &'static Mutex<Looks>,
    folder: PathBuf,
    id: u64,
    answer: watch::Sender<LookAnswer>,
}

impl Drop for Ending {
    fn drop(&mut self) {
        let mut looks = crate::helpers::lock(self.table);
        looks.threads = looks.threads.saturating_sub(1);
        if looks.by_folder.get(&self.folder).is_some_and(|look| look.id == self.id) {
            looks.by_folder.remove(&self.folder);
        }
    }
}

/// `check_folder_access` with the table, the limits and the look given.
async fn look_at_folder(
    table: &'static Mutex<Looks>,
    limits: LookLimits,
    folder: &Path,
    home: &Path,
    look: impl FnOnce() -> std::io::Result<()> + Send + 'static,
) -> Result<(), EngineError> {
    let (Look { until, mut answer, .. }, ending) = {
        let mut looks = crate::helpers::lock(table);
        let now = tokio::time::Instant::now();
        let joined = looks.by_folder.get(folder).filter(|waiting| {
            // macOS can keep a read blocked after the owner allowed bastiond:
            // past its wait and its age, a look is not joined, while the
            // threads that stay blocked are fewer than the limit.
            let aged = now >= waiting.until && now.duration_since(waiting.started) >= limits.max_age;
            !aged || looks.threads >= limits.stuck_max
        });
        match joined {
            Some(waiting) => (waiting.clone(), None),
            None => {
                let (sender, answer) = watch::channel(None);
                looks.last_id += 1;
                looks.threads += 1;
                let started = Look {
                    id: looks.last_id,
                    started: now,
                    until: now + limits.wait,
                    answer,
                };
                looks.by_folder.insert(folder.to_path_buf(), started.clone());
                let ending = Ending {
                    table,
                    folder: folder.to_path_buf(),
                    id: started.id,
                    answer: sender,
                };
                (started, Some(ending))
            }
        }
    };
    // Spawned after the lock is let go: `Ending` takes it when it drops.
    if let Some(ending) = ending {
        tokio::task::spawn_blocking(move || {
            let found = look().map_err(|error| error.kind());
            ending.answer.send_replace(Some(found));
        });
    }
    // A command that joined waits for the look until the same end: after
    // that end it has the same answer at once.
    let found = match tokio::time::timeout_at(until, answer.wait_for(Option::is_some)).await {
        Ok(seen) => seen.map(|seen| *seen),
        Err(_) => return Err(failed(ErrorCode::FailedPrecondition, held_back(folder, home))),
    };
    match found {
        Ok(Some(Ok(()) | Err(std::io::ErrorKind::NotFound))) => Ok(()),
        Ok(Some(Err(std::io::ErrorKind::PermissionDenied))) => Err(failed(
            ErrorCode::FailedPrecondition,
            "macOS does not let the engine read this folder. On the host: System Settings > Privacy & Security > Files and Folders, allow bastiond",
        )),
        Ok(Some(Err(kind))) => Err(failed(ErrorCode::FailedPrecondition, format!("the folder cannot be read: {kind}"))),
        // `wait_for` gives an answer that is there, or a closed channel: the
        // thread of the look panicked before it answered.
        Ok(None) => Err(EngineError::internal("the look at a folder", "it ended with no answer")),
        Err(closed) => Err(EngineError::internal("the look at a folder ended with no answer", closed)),
    }
}

/// The text when macOS holds a look back (CONTRACTS-2.md 5.3b). An engine
/// signed ad hoc is a new program for macOS after each deploy: the grant of
/// the one before does not hold, and macOS can hold the look back with no
/// question on the screen (20 Nov). So the text says both ways. It names a
/// folder that macOS protects as System Settings does, never by its path.
fn held_back(folder: &Path, home: &Path) -> String {
    let asked = ["Documents", "Desktop", "Downloads"]
        .into_iter()
        .find(|name| folder.starts_with(home.join(name)))
        .map_or_else(|| "this folder".to_string(), |name| format!("the {name} folder"));
    format!(
        "macOS may ask on the screen of the host for access to {asked}: click Allow there. If it asks nothing, allow bastiond on the host in System Settings > Privacy & Security > Files and Folders (or Full Disk Access). Then try again"
    )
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
pub(crate) fn check_name(what: &str, name: &str) -> Result<String, EngineError> {
    let name = name.trim();
    let count = name.chars().count();
    if count == 0 || count > limits::NAME_MAX_CHARS || name.contains('/') || name.chars().any(char::is_control) {
        return Err(EngineError::invalid(format!(
            "the name of {what} must have 1 to {} characters, with no / and no control character",
            limits::NAME_MAX_CHARS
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
pub(crate) fn is_host_path(origin: &str) -> bool {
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
        ("BASTION_WORKSPACE".to_string(), workspace.name.clone()),
        ("BASTION_PROJECT_ROOT".to_string(), project.main_path.clone()),
    ];
    if project.kind == pb::ProjectKind::Git {
        env.push(("BASTION_PORT".to_string(), workspace.port_base.to_string()));
        env.push(("BASTION_BASE_BRANCH".to_string(), project.settings.base_branch.clone()));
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

fn done(_: ()) -> Outcome {
    Outcome::Done(pb::Done {})
}

/// Puts `item` in the place of the first entry of `list` that is `same`, or
/// last when none is.
pub(crate) fn upsert<T: Clone>(list: &mut Vec<T>, item: &T, same: impl Fn(&T) -> bool) {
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
    /// `bastiond` calls it with `Waits::default()` and its `--role`; a test
    /// with short waits and the role it checks. Card E419 adds the start of
    /// part 4 (21.4).
    pub async fn start_with(options: EngineOptions, waits: Waits, role: EngineRole) -> Result<Engine, EngineError> {
        let push = crate::push_rows::PushState::for_host(options.paths.state());
        let engine = Engine {
            inner: Arc::new(Inner {
                options,
                role,
                tokens: Mutex::new(FolderTokens::new()),
                running: Mutex::new(HashMap::new()),
                owner_memories: Mutex::new(()),
                next_habit: std::sync::atomic::AtomicU64::new(0),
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
                phones: PhoneTools::new(),
                run_locks: Mutex::new(HashSet::new()),
                push,
                apns: std::sync::OnceLock::new(),
                push_watches_host: std::sync::atomic::AtomicBool::new(false),
                talks: Default::default(),
                data: Default::default(),
                progress: Default::default(),
                activity: Default::default(),
                machine: Default::default(),
                voice_agents: Default::default(),
                voice_agent_lock: Mutex::new(()),
                speech_voices: Mutex::new(None),
                chief: Default::default(),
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
        // the start, when the engine is whole. A move too, by its own rules
        // (CONTRACTS-8.md 7.10). Every other intent is of a creation, which
        // the owner tries again.
        let mut unfinished = Vec::new();
        let mut moves_on = Vec::new();
        for intent in engine.store(|s| s.open_intents())? {
            if crate::archive::is_archive_intent(&intent.kind) {
                unfinished.extend(engine.intent_at_start(intent).await);
            } else if is_move_intent(&intent.kind) {
                moves_on.extend(engine.move_intent_at_start(intent).await);
            } else {
                engine.store(|s| s.close_intent(&intent.intent_id, now_ms()))?;
            }
        }
        // 2. Orphans are named, never removed.
        for orphan in engine.orphans()? {
            tracing::warn!(%orphan, "an orphan of a workspace. Nothing is deleted");
        }
        // The login "GitHub on this machine" (CONTRACTS-17.md 4.1), before
        // the git config of the organizations that get it.
        if let Err(error) = engine.host_login().await {
            tracing::warn!(%error, "the GitHub login of this machine could not be offered");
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
        // snapshot is made (14.2 rule 4).
        engine.forget_revoked_devices().await;
        // Part 26 (CONTRACTS-26.md section 5): revoked phones lose their Phone Bridge row.
        engine.forget_revoked_phones().await;
        // Part 7 (CONTRACTS-7.md 12.2): the push rows of a device that is
        // revoked or gone. Card E707b writes it; until then it does nothing.
        engine.forget_push_of_revoked().await;
        // Part 11 (CONTRACTS-11.md 2.1, 3.6): a part of a talk that ran
        // when the engine stopped ends now; the parts of the last day with
        // no summary are asked again, beside the start.
        engine.talks_at_start()?;
        // 4. The part of the `host` snapshot that the upper engine owns.
        engine.publish_everything().await?;
        engine.publish_agents()?;
        engine.inner.options.registry.set_upper(Arc::new(engine.clone()));
        // Part 7 (7.3): push, beside the engine. It spawns its task and
        // returns; card E707a writes it, until then it does nothing.
        crate::push::start(&engine);
        // Part 4 (21.4), beside the rest: a slow server never holds the start.
        let starting = engine.clone();
        tokio::spawn(async move {
            match starting.secrets().await {
                // A `Corrupt` file was logged by `open`; the store holds no secret then (7.3).
                // The snapshot was made before the store was open: the slots now, with their events.
                Ok(_) => starting.publish_servers_with_slots().await,
                Err(error) => tracing::error!(%error, "the protected store was not opened"),
            }
            starting.start_mcp_servers();
        });
        for intent in unfinished {
            tokio::spawn(engine.clone().go_on(intent));
        }
        for intent in moves_on {
            tokio::spawn(engine.clone().go_on_move(intent));
        }
        // Part 6: the ports of the workspaces, while a client watches.
        tokio::spawn(crate::ports::watch(Arc::downgrade(&engine.inner)));
        crate::git_stream::watch_every_workspace(&engine);
        // Part 12 (CONTRACTS-12.md 10.2, 10.3), card E1204: the kept log level, and the retention of the logs.
        crate::logs::start(&engine);
        // Part 17 (CONTRACTS-17.md 7.6), card E1712: the progress of every workspace, beside the engine.
        crate::progress::start(&engine);
        // Part 19 (CONTRACTS-8.md 19.4), card E1903: "Keep this Mac awake" and the samples of the hot rule.
        crate::machine::start(&engine);
        crate::habits::start(&engine);
        // Part 30 (CONTRACTS-30.md 5.2 step 7, sections 6 and 8.5), card S3001: the held actions, the wakes and the plans go on.
        crate::chief::start(&engine);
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
        // CONTRACTS-2.md 6.7 rule 6: a workspace with no title yet gets one
        // from the first message of its first chat, beside the start.
        engine.title_workspaces_at_start();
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
                self.store(|s| {
                    let memory = ToolMemory::load(s)?;
                    memory.set_agents(crate::agents::run_agent_names(&s.agents()?));
                    Ok(memory)
                })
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

    /// A store call that can take long, on a blocking thread: the wait for
    /// the store lock and the query hold no async thread of the engine. A
    /// panic of the call clears the poison of the store lock
    /// (`task_panicked`), so later store calls still work.
    pub(crate) async fn store_blocking<T: Send + 'static>(
        &self,
        call: impl FnOnce(&Engine) -> Result<T, EngineError> + Send + 'static,
    ) -> Result<T, EngineError> {
        let engine = self.clone();
        match tokio::task::spawn_blocking(move || call(&engine)).await {
            Ok(result) => result,
            Err(error) => Err(self.task_panicked("a long store call", error)),
        }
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

    pub(crate) fn add_context(&self) -> Result<AddContext, EngineError> {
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
    pub(crate) fn projects_folder(&self) -> PathBuf {
        let named =
            crate::chats::engine_settings(self.paths()).and_then(|settings| settings["projects_folder"].as_str().map(PathBuf::from));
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
    pub(crate) async fn checked_projects_folder(&self) -> Result<PathBuf, EngineError> {
        let folder = self.projects_folder();
        check_folder_access(&folder, &self.inner.options.home).await?;
        Ok(folder)
    }

    fn orphans(&self) -> Result<Vec<String>, EngineError> {
        self.store(|s| Ok(Engine::orphans_of(s, self.paths())))
    }

    /// The orphans of CONTRACTS-2.md 6.6: a folder in `w/` with no
    /// workspace, and a ready workspace of a git project with no folder.
    /// Also for `bastion doctor`.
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
        let (state, file_pick) = project_file::read_with_icon(main);
        let (source, error) = match state {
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
            // Part 30 (CONTRACTS-30.md section 1).
            chief: row.chief,
            // Part 32 (CONTRACTS-32.md section 5): the icon that the store
            // keeps, and the path that the project file names.
            icon: Some(pb::ProjectIcon {
                file_pick,
                ..self.store(|s| s.project_icon(&row.project_id)).unwrap_or_else(|error| {
                    tracing::warn!(project = %row.project_id, %error, "the icon of the project could not be read");
                    pb::ProjectIcon::default()
                })
            }),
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
        let workspace_groups = self.store(|s| s.workspace_groups())?;
        let chats = self.chats_for_snapshot().await?;
        // Part 4 (section 2): each list in its order.
        let mcp_servers = self.mcp_server_snapshot();
        let subagents = self.subagent_snapshot().await?;
        let devices = self.device_snapshot().await?;
        let phones = self.phone_snapshot().await?;
        // Part 30 (CONTRACTS-30.md 2.3): what is open of Chief's.
        let chief = self.chief_snapshot()?;
        self.registry().publish(|snapshot| {
            snapshot.chief = chief.home;
            snapshot.chief_actions = chief.actions;
            snapshot.chief_items = chief.items;
            snapshot.plans = chief.plans;
            snapshot.mcp_servers = mcp_servers;
            snapshot.subagents = subagents;
            snapshot.devices = devices;
            snapshot.phones = phones;
            snapshot.chats = chats;
            snapshot.organizations = organizations;
            snapshot.git_logins = logins;
            snapshot.projects = projects;
            snapshot.workspaces = workspaces;
            snapshot.workspace_groups = workspace_groups;
            snapshot.supports_workspace_pins = true;
            snapshot.supports_idea_deletion = true;
            snapshot.supports_checked_chief_answers = true;
            snapshot.supports_chief_work = true;
            snapshot.supports_checked_server_copy = true;
            snapshot.supports_reviewed_vault_edits = true;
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
        self.publish_workspace_as(workspace, false);
    }

    /// `own_group`: the group of `workspace` is its new one (CONTRACTS-2.md
    /// 6.8). Else the group that the snapshot holds stays: only the group
    /// commands change it, and a long task (the steps, an archive, a move)
    /// publishes a copy that it read before.
    pub(crate) fn publish_workspace_as(&self, workspace: &pb::Workspace, own_group: bool) {
        // Part 30 (CONTRACTS-30.md section 3), card E3003: the read of the
        // level and the publish are one step, in the line of the publishes
        // of a workspace. Else a caller that read the level before
        // `set_workspace_level` could publish it after, and the apps would
        // show a level that the store no longer holds. The line is held for
        // these two calls only, never across an await, and no caller holds
        // the store or the registry when it comes here.
        let line = self.inner.chief.act.publish_line();
        let workspace = &self.with_stored_level(workspace);
        self.registry().publish(|snapshot| {
            let mut workspace = workspace.clone();
            if !own_group && let Some(old) = snapshot.workspaces.iter().find(|old| old.workspace_id == workspace.workspace_id) {
                workspace.group_id.clone_from(&old.group_id);
            }
            upsert(&mut snapshot.workspaces, &workspace, |old| {
                old.workspace_id == workspace.workspace_id
            });
            // Part 17 (CONTRACTS-17.md 7.6): an archived workspace has no progress.
            if !crate::progress::has_progress_state(&workspace) {
                snapshot.workspace_progress.retain(|old| old.workspace_id != workspace.workspace_id);
            }
            Some(Event::WorkspaceUpserted(workspace))
        });
        drop(line);
        // Part 17 (CONTRACTS-17.md 7.6): its `workspace_progress` follows.
        self.inner.progress.changed(&workspace.workspace_id);
        // Part 30 (CONTRACTS-30.md section 6): Chief's cards hear of it.
        self.chief_event(crate::chief::ChiefEvent::WorkspaceChanged {
            workspace_id: workspace.workspace_id.clone(),
        });
    }

    /// Part 30 (CONTRACTS-30.md section 3): a workspace as it is published,
    /// with the level, thread of Chief and pin that the store holds now.
    /// A step that read the workspace before an owner decision must not
    /// publish the previous value. A workspace with no row is as given.
    fn with_stored_level(&self, workspace: &pb::Workspace) -> pb::Workspace {
        let mut published = workspace.clone();
        match self.store(|s| s.workspace(&workspace.workspace_id)) {
            Ok(Some(stored)) => {
                published.level = stored.level;
                published.chief_thread_id = stored.chief_thread_id;
                published.pin = stored.pin;
            }
            Ok(None) => {}
            Err(error) => tracing::error!(%error, workspace = %workspace.workspace_id, "the level of a workspace could not be read"),
        }
        published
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
    /// app changes the tools"; 14.5 rule 1), and of part 8 (CONTRACTS-8.md
    /// 3.2). `execute_command` runs them before `run`, so before the arm of
    /// the command. `approver` is `DeviceStore::is_approver` of the caller,
    /// read before (`is_approver`) for a command of a move only. The
    /// commands that the device `cli` may not send are the rows `app_only`
    /// of `Body::rule`. The texts are fixed: no field of the command goes
    /// into them.
    fn guard(&self, body: &Body, caller: &Caller, approver: bool) -> Result<(), EngineError> {
        let cli = caller.device_id == CLI_DEVICE_ID;
        let rule = body.rule();
        let refused = |text: &str| Err(EngineError::new(ErrorCode::FailedPrecondition, text));
        match body {
            // An agent on the host speaks as `cli`.
            _ if cli && rule.app_only => refused("Use the app."),
            Body::ReadProjectPrompt(_) | Body::SetProjectPrompt(_) if !approver => {
                refused("Manage project instructions from Bastion on a Mac.")
            }
            Body::RunWorkspaceCommand(_) if !approver => refused("Run a workspace command from Bastion on a Mac."),
            Body::CheckWorkspaceCommand(_) if !approver => refused("Check a workspace from Bastion on a Mac."),
            Body::McpHeaderKeys(_) if !caller.local || !approver => refused("Manage header keys on the Mac that runs this server."),
            Body::CheckedChatAction(_) if self.touches_chief(body)? => refused("Open Chief to manage this chat."),
            Body::AnswerApproval(answer) if cli && answer.request_id.starts_with("hub-") => refused("Use the app."),
            // Part 30 (CONTRACTS-30.md section 3 rule 5 and 4.3): the command
            // line is not the owner for Chief, so no agent of a workspace
            // gives a thread an order, answers in it, stops it or makes one.
            _ if cli && self.touches_chief(body)? => refused("Use the app."),
            // A device is a Mac in front of the owner that reaches the host over the tailnet.
            Body::RegisterDevice(_) | Body::UnregisterDevice(_) | Body::AnswerDeviceRun(_) if caller.local || cli => {
                refused("the device tool is only for a device over the tailnet")
            }
            // Part 26: Phone Bridge commands are only from a paired phone over the network.
            Body::RegisterPhone(_) | Body::UnregisterPhone(_) | Body::AnswerPhoneQuery(_) if caller.local || cli => {
                refused("Phone Bridge is only for a paired phone over the network")
            }
            // Only the app shows the card, and it speaks to its Local engine on the local socket.
            Body::RunDeviceCommand(_) if self.inner.role == EngineRole::Host || !caller.local || cli => {
                refused("only the app runs a device command, on the local socket of its Local engine")
            }
            // Part 18 (CONTRACTS-18.md, "The approver rule"): the keys of the
            // Vault and the sign-in to X are the Mac app's; a phone lists and
            // syncs, never sets a key.
            Body::SetVaultKey(_)
            | Body::ChangeVaultPool(_)
            | Body::RemoveVaultKey(_)
            | Body::BeginXLogin(_)
            | Body::FinishXLogin(_)
            | Body::SignOutX(_)
            | Body::SetVoiceProvider(_)
            | Body::RemoveVoiceProvider(_)
                if !approver =>
            {
                refused("Do this from Bastion on a Mac.")
            }
            // A keyed device, or any device when the file cannot be read.
            _ if rule.needs_approver && !approver => refused("Move a workspace from a Mac."),
            _ => Ok(()),
        }
    }

    /// `DeviceStore::is_approver` of the caller (CONTRACTS-8.md 3.2), read
    /// off the async threads. It fails closed: a device file that cannot be
    /// read, or a read that did not end, is no approver, and the log says
    /// why.
    async fn is_approver(&self, caller: &Caller) -> bool {
        let (file, device_id) = (self.paths().devices_file(), caller.device_id.clone());
        let read = tokio::task::spawn_blocking(move || DeviceStore::open(&file).map(|devices| devices.is_approver(&device_id))).await;
        match read {
            Ok(Ok(approver)) => approver,
            Ok(Err(error)) => {
                tracing::error!(%error, "the device file cannot be read, no device moves a workspace");
                false
            }
            Err(error) => {
                tracing::error!(%error, "the read of the device file did not end, no device moves a workspace");
                false
            }
        }
    }

    async fn run(&self, body: Body, caller: &Caller, command_id: &str) -> Result<Outcome, EngineError> {
        let local = caller.local;
        match body {
            Body::ListFolder(list) => {
                check_folder_access(&self.folder_of(&list.folder_token)?, &self.inner.options.home).await?;
                self.list_folder(&list.folder_token).map(Outcome::Folder)
            }
            Body::OpenProject(open) => {
                let folder = self.folder_of(&open.folder_token)?;
                check_folder_access(&folder, &self.inner.options.home).await?;
                // Part 30 (CONTRACTS-30.md 4.2): never Chief's own folder.
                crate::chief::home::refuse_own_folder(self.paths(), &folder)?;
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
            Body::CloneProject(clone) => self.clone_project(command_id, clone).await,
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
            // Part 32 (CONTRACTS-32.md): `project_icons.rs`.
            Body::ListProjectIcons(list) => self.list_project_icons(list).await.map(Outcome::ProjectIcons),
            Body::ReadProjectIconFile(read) => self.read_project_icon_file(read).await.map(Outcome::ProjectIconFile),
            Body::SetProjectIcon(set) => self.set_project_icon(set).await.map(Outcome::Project),
            Body::RemoveProject(remove) => self.remove_project(&remove.project_id).await.map(|()| Outcome::Done(pb::Done {})),
            Body::CreateWorkspace(create) => self.create_workspace(create).await.map(Outcome::Workspace),
            Body::RetryWorkspace(retry) => self.retry_workspace(&retry.workspace_id).await.map(Outcome::Workspace),
            Body::RenameWorkspace(rename) => self.rename_workspace(rename).map(Outcome::Workspace),
            // CONTRACTS-2.md 6.8: `groups.rs`.
            Body::UpsertWorkspaceGroup(upsert) => self.upsert_workspace_group(upsert).map(Outcome::WorkspaceGroup),
            Body::RemoveWorkspaceGroup(remove) => self.remove_workspace_group(remove).map(done),
            Body::ReorderWorkspaceGroups(reorder) => self.reorder_workspace_groups(reorder).map(done),
            Body::SetWorkspaceGroup(set) => self.set_workspace_group(set).map(Outcome::Workspace),
            Body::SetWorkspacePin(set) => self.set_workspace_pin(set).map(Outcome::Workspace),
            Body::DiscardWorkspace(discard) => self
                .discard_workspace(&discard.workspace_id)
                .await
                .map(|()| Outcome::Done(pb::Done {})),
            Body::CopyAgain(copy) => self.copy_again(&copy.workspace_id).await.map(Outcome::Workspace),
            Body::CreateOrganization(create) => self.create_organization(create).map(Outcome::Organization),
            Body::UpdateOrganization(update) => self
                .update_organization(update.organization.unwrap_or_default())
                .map(Outcome::Organization),
            Body::PreferClaudeAccount(request) => self
                .store_blocking(move |engine| engine.prefer_claude_account(request))
                .await
                .map(Outcome::Organization),
            Body::ReadClaudeNewChatMode(target) => self
                .store_blocking(move |engine| engine.read_claude_new_chat_mode(target))
                .await
                .map(Outcome::ClaudeNewChatMode),
            Body::SetClaudeNewChatMode(request) => self
                .store_blocking(move |engine| engine.set_claude_new_chat_mode(request))
                .await
                .map(done),
            Body::ReadResetWindow(target) => self
                .store_blocking(move |engine| engine.read_reset_window(target))
                .await
                .map(Outcome::ResetWindow),
            Body::SetResetWindow(request) => self.store_blocking(move |engine| engine.set_reset_window(request)).await.map(done),
            Body::SetResetDefault(request) => self
                .store_blocking(move |engine| engine.set_reset_default(request))
                .await
                .map(Outcome::Organization),
            Body::SetAccountChange(request) => self
                .store_blocking(move |engine| engine.set_account_change(request))
                .await
                .map(Outcome::Organization),
            Body::CreateGitLogin(create) => self.create_git_login(&create.name).await.map(Outcome::GitLogin),
            Body::CheckGitLogin(check) => self.check_login(&check.git_login_id).await.map(Outcome::GitLogin),
            Body::OpenTerminal(open) => self.open_terminal(open, local).await.map(Outcome::Terminal),
            Body::RunWorkspaceCommand(ask) => self.run_workspace_command(ask).await.map(Outcome::Terminal),
            Body::CheckWorkspaceCommand(ask) => self.check_workspace_command(command_id, ask).await,
            // Part 3 (CONTRACTS-3.md section 11.1).
            Body::CreateChat(create) => self.create_user_chat(create).await.map(Outcome::Chat),
            Body::UpdateChat(update) => self.update_chat(update).await.map(Outcome::Chat),
            Body::SendPrompt(send) => {
                // Part 30 (CONTRACTS-30.md 2.1): a prompt of the command
                // line is stored as such, and is never the owner's word.
                let author = match caller.device_id == CLI_DEVICE_ID {
                    true => crate::chief::home::AUTHOR_CLI,
                    false => "",
                };
                self.send_prompt_as(send, author).await.map(Outcome::Prompt)
            }
            Body::CancelPrompt(cancel) => self.cancel_prompt(cancel).await.map(done),
            Body::SteerPrompt(steer) => self.steer_prompt(steer).await.map(Outcome::Prompt),
            Body::InterruptChat(interrupt) => self.interrupt_chat(interrupt).await.map(done),
            Body::CheckedChatAction(request) => self.checked_chat_action(request).await.map(done),
            Body::AnswerApproval(answer) => self.answer_approval(answer).await.map(done),
            Body::StopChat(stop) => self.stop_chat(&stop.chat_id).await.map(done),
            Body::RetryChat(retry) => self.retry_chat(&retry.chat_id).await.map(done),
            Body::ReadEvents(read) => self.read_events(read).await.map(Outcome::Events),
            Body::ReadRecentTools(target) => self
                .store_blocking(move |engine| engine.read_recent_tools(target))
                .await
                .map(Outcome::RecentTools),
            Body::ReadRecentTurns(target) => self
                .store_blocking(move |engine| engine.read_recent_turns(target))
                .await
                .map(Outcome::RecentTurns),
            Body::ReadProjectMerges(target) => self.read_project_merges(target).await.map(Outcome::ProjectMerges),
            Body::ReadChiefAnswers(target) => self.read_chief_answers(target).await.map(Outcome::ChiefAnswers),
            Body::ReadChatPreview(target) => self
                .store_blocking(move |engine| engine.read_chat_preview(target))
                .await
                .map(Outcome::ChatPreview),
            Body::ReadTurnPreview(target) => self
                .store_blocking(move |engine| engine.read_turn_preview(target))
                .await
                .map(Outcome::TurnPreview),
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
            Body::ReadWorkspaceArtifact(read) => self
                .store_blocking(move |engine| engine.workspace_artifact(read))
                .await
                .map(Outcome::File),
            Body::ListSavedArtifacts(_) => self.store_blocking(Engine::saved_artifacts).await.map(Outcome::SavedArtifacts),
            Body::ReadSavedArtifact(read) => self
                .store_blocking(move |engine| engine.saved_artifact(read))
                .await
                .map(Outcome::File),
            Body::ListArchivedArtifacts(archive) => self
                .store_blocking(move |engine| engine.archived_artifacts(archive))
                .await
                .map(Outcome::ArchivedArtifacts),
            Body::ReadArchivedArtifact(read) => self
                .store_blocking(move |engine| engine.archived_artifact(read))
                .await
                .map(Outcome::File),
            Body::ListRedisSources(list) => self.list_redis_sources(list).await.map(Outcome::RedisSources),
            Body::ScanRedis(scan) => self.scan_redis(scan).await.map(Outcome::RedisBatch),
            Body::ReadRedisKey(read) => self.read_redis_key(read).await.map(Outcome::RedisKey),
            Body::ReadRedisEntries(read) => self.read_redis_entries(read).await.map(Outcome::RedisEntries),
            Body::ReadRedisServer(read) => self.read_redis_server(read).await.map(Outcome::RedisServerFacts),
            Body::ReadRedisSlowLog(read) => self.read_redis_slow_log(read).await.map(Outcome::RedisSlowLog),
            Body::ReadRedisMetadata(read) => self.read_redis_metadata(read).await.map(Outcome::RedisMetadata),
            Body::ReadRedisStream(read) => self.read_redis_stream(read).await.map(Outcome::RedisStreamPage),
            Body::SaveArchivedArtifact(save) => self
                .store_blocking(move |engine| engine.save_archived_artifact(save))
                .await
                .map(Outcome::SavedArtifacts),
            Body::ChangeSavedArtifact(change) => self
                .store_blocking(move |engine| engine.change_saved_artifact(change))
                .await
                .map(Outcome::SavedArtifacts),
            Body::WriteFile(write) => self.write_file(write).await.map(Outcome::File),
            Body::DiffWorkspace(ask) => self.diff_workspace(ask).await.map(Outcome::Diff),
            Body::ReadBranchCommits(ask) => self.read_branch_commits(ask).await.map(Outcome::BranchCommits),
            Body::ReadWorkspaceActivity(ask) => self.read_workspace_activity(ask).await.map(Outcome::WorkspaceActivity),
            Body::DiffFile(ask) => self.diff_file(ask).await.map(Outcome::FileDiff),
            Body::PushBranch(push) => self.push_branch(push).await,
            Body::CreatePullRequest(create) => self.create_pull_request(create).await.map(Outcome::PullRequest),
            // CONTRACTS-6.md 5.7, card E44d: `review.rs`.
            Body::MergePullRequest(merge) => self.merge_pull_request(merge).await.map(Outcome::PullRequest),
            Body::PreparePullMerge(ask) => self.prepare_pull_merge(ask).await.map(Outcome::PullMergeTarget),
            Body::ConfirmPullMerge(ask) => self.confirm_pull_merge(ask).await.map(Outcome::PullRequest),
            Body::ReadPullRequest(read) => self.read_pull_request(read).await.map(Outcome::PullRequestDetails),
            Body::RefreshPullRequest(refresh) => self.refresh_pull_request(refresh).await,
            Body::UsageQuery(query) => self
                .store_blocking(move |engine| engine.store(|s| s.usage_query(&query)))
                .await
                .map(Outcome::UsageReport),
            Body::LimitHistory(query) => self
                .store_blocking(move |engine| engine.store(|s| s.limit_history(&query)))
                .await
                .map(Outcome::LimitSamples),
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
            Body::McpHeaderKeys(request) => self.mcp_header_keys(request).await.map(Outcome::McpHeaderList),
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
            // Part 26 (CONTRACTS-26.md section 4): Phone Bridge.
            Body::RegisterPhone(reg) => self.register_phone(caller, reg).await.map(Outcome::PhoneBridge),
            Body::UnregisterPhone(_) => self.unregister_phone(caller).await.map(done),
            Body::AnswerPhoneQuery(answer) => self.answer_phone_query(caller, answer).await.map(done),
            // Part 7 (CONTRACTS-7.md 8.1): the commands of push.
            Body::RegisterPush(_) | Body::RemovePush(_) | Body::SetPresence(_) | Body::SetPushKey(_) => {
                self.push_command(body, caller).await.map(done)
            }
            // Part 8 (CONTRACTS-8.md section 3). `guard` ran before these
            // arms. Each runs as a task of its own (3.1), in the file of its
            // card: `move_out.rs` (E806a), `move_out_end.rs` (E806c),
            // `move_in.rs` (E808a), `move_in_write.rs` (E808b),
            // `move_finish.rs` (E809a).
            Body::PreviewMove(_)
            | Body::MoveOutPrepare(_)
            | Body::MoveRead(_)
            | Body::MoveOutFinish(_)
            | Body::MoveCancel(_)
            | Body::MoveInBegin(_)
            | Body::MoveWrite(_)
            | Body::MoveInFinish(_) => self.move_task(body).await,
            // Search (CONTRACTS-9.md section 1).
            Body::SearchFiles(search) => self.search_files(search).await.map(Outcome::SearchResults),
            // Part 10 (CONTRACTS-10.md 2.2), card E1001: `ideas.rs` and `voice.rs`.
            Body::SaveIdea(save) => self.save_idea(save, caller).map(Outcome::Idea),
            Body::DeleteIdea(target) => self
                .store_blocking(move |engine| engine.store(|s| s.delete_idea(&target)))
                .await
                .map(done),
            Body::ListIdeas(_) => self.store_blocking(Engine::list_ideas).await.map(Outcome::Ideas),
            Body::ReadPhoneAlerts(_) => {
                let phone = caller.clone();
                self.store_blocking(move |engine| engine.read_phone_alerts(&phone))
                    .await
                    .map(Outcome::PhoneAlerts)
            }
            Body::ChangePhoneAlerts(change) => {
                let phone = caller.clone();
                self.store_blocking(move |engine| engine.change_phone_alerts(&phone, change))
                    .await
                    .map(done)
            }
            Body::ReadReviewAlerts(_) => {
                let phone = caller.clone();
                self.store_blocking(move |engine| engine.review_alerts(&phone, None))
                    .await
                    .map(Outcome::ReviewAlerts)
            }
            Body::ChangeReviewAlerts(change) => {
                let phone = caller.clone();
                self.store_blocking(move |engine| engine.review_alerts(&phone, Some(change)))
                    .await
                    .map(|_| done(()))
            }
            Body::ListHabits(_) => self.store_blocking(Engine::list_habits).await.map(Outcome::HabitBook),
            Body::ReadHabitActivity(read) => self
                .store_blocking(move |engine| engine.read_habit_activity(&read.expected_revision))
                .await
                .map(Outcome::HabitActivity),
            Body::ChangeHabit(change) => self.store_blocking(move |engine| engine.change_habit(change)).await.map(done),
            Body::ReadProjectPrompt(target) => self
                .store_blocking(move |engine| engine.read_project_prompt(target))
                .await
                .map(Outcome::ProjectPrompt),
            Body::SetProjectPrompt(change) => self.store_blocking(move |engine| engine.set_project_prompt(change)).await.map(done),
            Body::ListOwnerMemories(_) => self.store_blocking(Engine::list_owner_memories).await.map(Outcome::OwnerMemories),
            Body::ChangeOwnerMemory(change) => self
                .store_blocking(move |engine| engine.change_owner_memory(change))
                .await
                .map(done),
            Body::ReadIdea(read) => self.read_idea(&read.idea_id).map(Outcome::Idea),
            Body::PutIdeaPhoto(put) => self.put_idea_photo(put, caller).map(Outcome::IdeaPhoto),
            Body::ReadIdeaPhoto(read) => self.read_idea_photo(&read.photo_id).map(Outcome::IdeaPhotoData),
            Body::ListFeedback(_) => self.list_feedback().map(Outcome::FeedbackList),
            Body::UpdateFeedback(update) => self.update_feedback(update).map(Outcome::Feedback),
            Body::SetVoiceKey(set) => self.set_voice_key(set, caller).await.map(done),
            Body::StartVoice(_) => self.start_voice().await.map(Outcome::VoiceSession),
            // Part 11 (CONTRACTS-11.md section 5), card E1101: `talk.rs` and `voice.rs`.
            Body::ListTalks(_) => self.store_blocking(Engine::list_talks).await.map(Outcome::Talks),
            Body::ReadTalk(read) => self.read_talk(&read.talk_id).map(Outcome::Talk),
            Body::ReadVoiceSettings(_) => self.store_blocking(Engine::voice_settings).await.map(Outcome::VoiceSettings),
            Body::SetVoiceSettings(set) => self
                .store_blocking(move |engine| engine.set_voice_settings(set))
                .await
                .map(Outcome::VoiceSettings),
            Body::ReadVoiceAgent(_) => self.voice_agent_async().await.map(Outcome::VoiceAgent),
            Body::SetVoiceAgent(set) => self.set_voice_agent_async(set).await.map(Outcome::VoiceAgent),
            Body::ListVoiceProviders(_) => self.list_voice_providers().await.map(Outcome::VoiceProviders),
            Body::SetVoiceProvider(set) => self.set_voice_provider(set).await.map(Outcome::VoiceProviders),
            Body::RemoveVoiceProvider(remove) => self.remove_voice_provider(&remove.provider_id).await.map(Outcome::VoiceProviders),
            Body::PreviewVoice(preview) => self.preview_voice(&preview.voice_id).await.map(Outcome::VoicePreview),
            Body::ListVoices(_) => self.list_voices().await.map(Outcome::Voices),
            // Part 13 (CONTRACTS-13.md section 3), card E1301: `data/`.
            Body::ListDataConnections(list) => self.list_data_connections(list).await.map(Outcome::DataConnections),
            Body::ReadDataSchema(read) => self.read_data_schema(read).await.map(Outcome::DataSchema),
            Body::ReadDataStructure(read) => self.read_data_structure(read).await.map(Outcome::DataStructure),
            Body::ReadDataRows(read) => self.read_data_rows(read).await.map(Outcome::DataResult),
            Body::RunDataQuery(query) => self.run_data_query(query).await.map(Outcome::DataResult),
            Body::ReadDataCell(read) => self.read_data_cell(read).await.map(Outcome::DataResult),
            Body::StopDataRun(stop) => self.stop_data_run(stop).map(done),
            // Part 12 (CONTRACTS-12.md 4.2), card E1201: `starts.rs`.
            Body::ListChatStarts(list) => self.list_chat_starts(&list).map(Outcome::ChatStarts),
            // Part 12, wave 2 (CONTRACTS-12.md 9.2, 9.3), card E1202: `inventory.rs`.
            Body::ListAgentInventory(list) => self
                .list_agent_inventory(list, &caller.device_id)
                .await
                .map(Outcome::AgentInventory),
            Body::AgentInventoryAction(action) => self.agent_inventory_action(action).await,
            Body::CheckAgentServerCopy(request) => self
                .check_agent_server_copy(request, &caller.device_id)
                .await
                .map(Outcome::AgentServerCopy),
            Body::FinishAgentSignIn(finish) => self.finish_agent_sign_in(finish).await.map(Outcome::AgentInventory),
            // Part 12, wave 2 (CONTRACTS-12.md 9.6), card E1203: `approval_modes.rs`.
            Body::ListApprovalModes(_) => self.list_approval_modes().map(Outcome::ApprovalModes),
            Body::SetApprovalMode(set) => self.set_approval_mode(set).await.map(Outcome::ApprovalModes),
            // Part 12, wave 3 (CONTRACTS-12.md 10.2), card E1204: `logs.rs`.
            Body::ListLogFiles(_) => self.list_log_files().await.map(Outcome::LogFiles),
            Body::LogFileAction(action) => self.log_file_action(action).await.map(Outcome::LogFiles),
            Body::SetLogSettings(set) => self.set_log_settings(set).await.map(Outcome::LogFiles),
            Body::ReadLogFile(read) => self.read_log_file(read).await.map(Outcome::LogChunk),
            // Part 17, wave 2 (CONTRACTS-17.md 7.4), card E1712: `progress.rs`.
            Body::AnswerTestItem(answer) => self.answer_test_item(&answer).await.map(|()| Outcome::Done(pb::Done {})),
            Body::AnswerCurrentTest(answer) => self.answer_current_test(answer).await.map(done),
            Body::ReopenCurrentTest(check) => self.reopen_current_test(check).await.map(done),
            // Part 18 (CONTRACTS-18.md section 2), card E1803: `vault.rs`.
            Body::ChangeVaultPool(change) if matches!(change.action, Some(pb::change_vault_pool::Action::ConfigureElevenlabs(_))) => {
                self.configure_elevenlabs(change, caller).await.map(Outcome::Vault)
            }
            Body::ChangeVaultPool(change) if matches!(change.action, Some(pb::change_vault_pool::Action::RemoveOriginal(_))) => {
                self.remove_vault_original(change).await.map(Outcome::Vault)
            }
            Body::ChangeVaultPool(change) => self.change_vault_pool(change).await.map(Outcome::Vault),
            Body::ListVault(_) => self.list_vault().await.map(Outcome::Vault),
            Body::SetVaultKey(set) => self.set_vault_key(set).await.map(Outcome::Vault),
            Body::RemoveVaultKey(remove) => self.remove_vault_key(remove).await.map(Outcome::Vault),
            // Part 18 (CONTRACTS-18.md sections 3 and 4), card E1801: `x.rs`.
            Body::BeginXLogin(begin) => self.begin_x_login(begin).await.map(Outcome::XLogin),
            Body::FinishXLogin(finish) => self.finish_x_login(finish).await.map(Outcome::XAccount),
            Body::SignOutX(_) => self.sign_out_x().await.map(Outcome::XAccount),
            Body::ReadXAccount(_) => self.read_x_account().await.map(Outcome::XAccount),
            Body::SyncX(_) => self.sync_x().await.map(Outcome::XSync),
            Body::ListXPosts(list) => self.list_x_posts(list).await.map(Outcome::XPosts),
            Body::MarkXPost(mark) => self.mark_x_post(mark).await.map(Outcome::XPosts),
            Body::ReadXMedia(read) => self.read_x_media(read).await.map(Outcome::XMediaChunk),
            // Part 18 (CONTRACTS-18.md section 5), card E1802: `builds.rs`.
            Body::StartBuild(start) => self.start_build(start, caller).await.map(Outcome::Ask),
            Body::ListAsks(_) => self.list_asks().await.map(Outcome::Asks),
            // Part 19 (CONTRACTS-8.md section 19), card E1903: `machine.rs`.
            Body::ReadMachineHealth(_) => self.read_machine_health().await.map(Outcome::MachineHealth),
            Body::ReadMachineLoad(_) => self.read_machine_load().await.map(Outcome::MachineLoad),
            Body::ReadMachineFacts(_) => self.read_machine_facts().await.map(Outcome::MachineFacts),
            Body::SetKeepAwake(set) => self.set_keep_awake(set).await.map(Outcome::MachineHealth),
            Body::RestartMachine(ask) => self.restart_machine(ask).await.map(Outcome::MachineRestart),
            Body::CancelRestart(_) => Ok(Outcome::MachineRestart(self.cancel_restart())),
            // Part 21 (CONTRACTS-8.md section 21): `machine/access.rs`.
            Body::ReadAccess(_) => self.read_access().await.map(Outcome::Access),
            // Part 30 (CONTRACTS-30.md 2.3), card S3001: each command to the
            // function of the card that owns it, in `chief/`: `home.rs`
            // (E3001), `act.rs` (E3003), `wake.rs` (E3004), `plan.rs` (E3005).
            Body::OpenChief(_) => self.open_chief().await.map(Outcome::Chief),
            Body::SetWorkspaceLevel(set) => self.set_workspace_level(set).await.map(Outcome::Workspace),
            Body::DecideChiefAction(decide) => self.decide_chief_action(decide).await.map(Outcome::ChiefAction),
            Body::AnswerChiefItem(answer) => self.answer_chief_item(answer).await.map(Outcome::ChiefItem),
            Body::AnswerCurrentChiefItem(request) => self.answer_current_chief_item(request).await.map(Outcome::ChiefItem),
            Body::ReadPlan(read) => self.read_plan(read).await.map(Outcome::Plan),
            Body::ListPlans(_) => self.list_plans().await.map(Outcome::Plans),
            Body::ChangePlan(change) => self.change_plan(change).await.map(Outcome::Plan),
            Body::ReadChiefWork(target) => self.read_chief_work(target).await.map(Outcome::ChiefWork),
            Body::ChangeChiefRequest(change) => self.change_chief_request(change).await.map(Outcome::ChiefWork),
            Body::ChangeReportedPlan(edit) => self.change_reported_plan(edit).await.map(Outcome::Plan),
            Body::StartReportedPlan(start) => self.start_reported_plan(start).await.map(Outcome::Plan),
            Body::ResolveWorkerAttempt(resolution) => self.resolve_worker_attempt(resolution).await.map(Outcome::Plan),
            Body::StartPlan(start) => self.start_plan(start).await.map(Outcome::Plan),
            Body::StopPlan(stop) => self.stop_plan(stop).await.map(Outcome::Plan),
            // The connection layer answers these before the upper engine (8.1).
            Body::AnswerPair(_) | Body::BeginPairing(_) | Body::EndPairing(_) | Body::ReadTailnet(_) | Body::TestLink(_) => {
                Err(EngineError::internal(
                    "a command",
                    format!("{} is answered by the connection, not by this engine", body_name(&body)),
                ))
            }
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

    pub(crate) fn organization_or_first(&self, organization_id: &str) -> Result<String, EngineError> {
        if organization_id.is_empty() {
            self.store(|s| s.first_organization_id())
        } else {
            Ok(organization_id.to_string())
        }
    }

    /// The environment of a login that works: `GH_CONFIG_DIR`. `NOT_FOUND`
    /// for no such login, `FAILED_PRECONDITION` when it is logged out.
    pub(crate) async fn logged_in_env(&self, git_login_id: &str) -> Result<Vec<(String, String)>, EngineError> {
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

    /// `clone_project` with its steps on the `host` stream (CONTRACTS-17.md
    /// 3.2): `check` from the start (the login, the projects folder), then
    /// `clone` and `open`. The steps change no snapshot.
    async fn clone_project(&self, command_id: &str, clone: pb::CloneProject) -> Result<Outcome, EngineError> {
        let registry = self.registry().clone();
        let steps = add_clone::Steps::begin(
            command_id,
            &add_clone::CLONE_STEPS,
            &self.inner.options.home,
            Arc::new(move |steps| registry.publish(|_| Some(Event::CommandSteps(steps)))),
        );
        // `/opt/bastion/state/…` is a path of the host too.
        let root = self.paths().root();
        steps.hide(root, "the engine folder");
        if let Ok(resolved) = tokio::fs::canonicalize(root).await {
            steps.hide(&resolved, "the engine folder");
        }
        let result = async {
            let mut env = self.logged_in_env(&clone.git_login_id).await?;
            env.extend(organization_env(
                self.paths(),
                &self.organization_or_first(&clone.organization_id)?,
                "",
            ));
            let row = add_clone::clone_with_steps(
                &self.add_context()?,
                &env,
                &clone.repo,
                &self.checked_projects_folder().await?,
                &clone.organization_id,
                Some(&steps),
            )
            .await?;
            self.added(&row).await
        }
        .await;
        steps.end(&result);
        result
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
        // Part 30 (CONTRACTS-30.md 4.2): never for Chief's own project.
        crate::chief::home::refuse_own(&row)?;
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
        let approval = update.settings.is_some().then_some(update.approve_setup);
        if let Some(settings) = update.settings {
            project_file::check_settings(&settings)?;
            project_file::check_branch_name(&settings.base_branch)?;
            // The file first: when it cannot be written (a broken file is
            // never written over), the store keeps the old values too.
            project_file::write(Path::new(&row.main_path), &settings)?;
            row.settings = settings;
        }
        let (row, owner_changed) = self
            .store_blocking(move |engine| {
                let changed = engine.store(|s| s.update_project_with_approval(&row, approval))?;
                Ok((row, changed))
            })
            .await?;
        let project = self.publish_project(&row).await;
        if owner_changed {
            self.tools_changed(&row.organization_id, "");
        }
        Ok(project)
    }

    async fn remove_project(&self, project_id: &str) -> Result<(), EngineError> {
        let row = self.project(project_id)?;
        // Part 30 (CONTRACTS-30.md 4.2): never for Chief's own project.
        crate::chief::home::refuse_own(&row)?;
        let workspaces = self.store(|s| s.workspaces_of(project_id))?;
        if row.kind == pb::ProjectKind::Git && !workspaces.is_empty() {
            return Err(failed(ErrorCode::FailedPrecondition, "this project still has workspaces"));
        }
        // The one workspace of a plain folder goes with it. No file is touched.
        for workspace in workspaces {
            for terminal in self.registry().terminals_of(&workspace.workspace_id) {
                self.registry().close(&terminal).await;
            }
            // Before the store closure: the first load of the memory takes the store lock (4.2 rule 8).
            let memory = self.tool_memory().await?;
            self.store(|s| {
                s.remove_workspace(&workspace.workspace_id)?;
                // Its tool profile went with the row (4.2 rule 3).
                memory.remove_workspace(&workspace.workspace_id);
                Ok(())
            })?;
            self.registry().publish(|snapshot| {
                snapshot.workspaces.retain(|old| old.workspace_id != workspace.workspace_id);
                // Part 17 (CONTRACTS-17.md 6.1): its progress goes with it.
                snapshot.workspace_progress.retain(|old| old.workspace_id != workspace.workspace_id);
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

    fn set_reset_default(&self, request: pb::SetResetDefault) -> Result<pb::Organization, EngineError> {
        if !is_valid_id(&request.organization_id)
            || request.organization_name.trim().is_empty()
            || !matches!(request.expected_continue_at_reset.as_str(), "" | "on" | "off")
            || !matches!(request.continue_at_reset.as_str(), "on" | "off")
        {
            return Err(EngineError::invalid("choose an organization and turn automatic restart on or off"));
        }
        let updated = self.store(|store| {
            let mut org = store
                .organization(&request.organization_id)?
                .ok_or_else(|| StoreError::NotFound("the organization is gone".into()))?;
            if org.created_ms != request.created_ms
                || org.name != request.organization_name
                || org.continue_at_reset != request.expected_continue_at_reset
            {
                return Err(StoreError::Refused(
                    "the organization or restart default changed, review it again".into(),
                ));
            }
            if org.continue_at_reset != request.continue_at_reset {
                store.set_reset_default(&org.organization_id, &org.continue_at_reset, &request.continue_at_reset)?;
                org.continue_at_reset = request.continue_at_reset;
            }
            Ok(org)
        })?;
        self.publish_organization(&updated);
        Ok(updated)
    }

    fn set_account_change(&self, request: pb::SetAccountChange) -> Result<pb::Organization, EngineError> {
        if !is_valid_id(&request.organization_id)
            || request.organization_name.trim().is_empty()
            || !matches!(request.expected_account_change.as_str(), "" | "automatic" | "manual")
            || !matches!(request.account_change.as_str(), "automatic" | "manual")
        {
            return Err(EngineError::invalid("choose an organization and automatic or manual switching"));
        }
        let updated = self.store(|store| {
            let mut org = store
                .organization(&request.organization_id)?
                .ok_or_else(|| StoreError::NotFound("the organization is gone".into()))?;
            if org.created_ms != request.created_ms
                || org.name != request.organization_name
                || org.accounts != request.expected_accounts
                || org.account_change != request.expected_account_change
            {
                return Err(StoreError::Refused(
                    "the organization or switching order changed, review it again".into(),
                ));
            }
            let mut ids = HashSet::new();
            let mut names = HashSet::new();
            for account in &org.accounts {
                let name = account.name.trim().to_lowercase();
                if !is_valid_id(&account.account_id)
                    || !ids.insert(&account.account_id)
                    || bastion_agent::decode::AgentKind::from_name(&account.agent).is_none()
                    || name.is_empty()
                    || !names.insert((&account.agent, name))
                {
                    return Err(StoreError::Refused("the organization needs distinct, valid accounts".into()));
                }
            }
            if org.account_change != request.account_change {
                store.set_account_change(&org.organization_id, &org.account_change, &request.account_change)?;
                org.account_change = request.account_change;
            }
            Ok(org)
        })?;
        self.publish_organization(&updated);
        Ok(updated)
    }

    fn prefer_claude_account(&self, request: pb::PreferClaudeAccount) -> Result<pb::Organization, EngineError> {
        let updated = self.store(|store| crate::chats::new_chat_mode::prefer(store, request))?;
        self.publish_organization(&updated);
        Ok(updated)
    }

    fn update_organization(&self, mut organization: pb::Organization) -> Result<pb::Organization, EngineError> {
        organization.name = check_name("an organization", &organization.name)?;
        for account in &organization.accounts {
            check_name("an account", &account.name)?;
            if !is_valid_id(&account.account_id) || bastion_agent::decode::AgentKind::from_name(&account.agent).is_none() {
                return Err(EngineError::invalid(
                    "an account has a UUID as its ID, and its agent is claude, codex or acp",
                ));
            }
        }
        if !["", "automatic", "manual"].contains(&organization.account_change.as_str()) {
            return Err(EngineError::invalid("account_change is automatic or manual"));
        }
        if !["", "on", "off"].contains(&organization.continue_at_reset.as_str()) {
            return Err(EngineError::invalid("continue_at_reset is on or off"));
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

    /// The login "GitHub on this machine" (CONTRACTS-17.md 4.1): the host
    /// user's own `gh`, so a login that the machine has needs no new one.
    /// When `~/.config/gh` is a folder, its folder in `state/gh/` is a link
    /// to it and its row is there, and every organization with no login
    /// gets it, with its event. Made at each start; never removed.
    async fn host_login(&self) -> Result<(), EngineError> {
        let own = self.inner.options.home.join(".config/gh");
        if !logins::link_host_login(&own, &self.paths().gh_login(logins::HOST_LOGIN_ID)).await? {
            return Ok(());
        }
        if self.store(|s| s.git_login(logins::HOST_LOGIN_ID))?.is_none() {
            // A name is unique in any case of its letters (`NOCASE`): a
            // login of the owner can have this one already.
            let taken: Vec<String> = self.store(|s| s.git_logins())?.into_iter().map(|row| row.name).collect();
            let free = |name: &String| !taken.iter().any(|old| old.eq_ignore_ascii_case(name));
            let name = std::iter::once(logins::HOST_LOGIN_NAME.to_string())
                .chain((2..).map(|number| format!("{} ({number})", logins::HOST_LOGIN_NAME)))
                .find(free)
                .unwrap_or_else(|| logins::HOST_LOGIN_NAME.to_string());
            self.store(|s| {
                s.insert_git_login(&GitLoginRow {
                    git_login_id: logins::HOST_LOGIN_ID.to_string(),
                    name,
                    created_ms: now_ms(),
                })
            })?;
        }
        for mut organization in self.store(|s| s.organizations())? {
            if !organization.git_login_id.is_empty() {
                continue;
            }
            organization.git_login_id = logins::HOST_LOGIN_ID.to_string();
            match self.store(|s| s.update_organization(&organization)) {
                Ok(()) => self.publish_organization(&organization),
                Err(error) => {
                    tracing::warn!(%error, organization = %organization.name, "an organization did not get the GitHub login of this machine")
                }
            }
        }
        Ok(())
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
        body.rule().stored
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
        // Before the guard, off the async threads: it reads `devices.json`
        // (CONTRACTS-8.md 3.2).
        let approver = body.rule().needs_approver && self.is_approver(caller).await;
        // Before the stored results too: a result of the app never goes to a caller that the guard refuses.
        if let Err(error) = self.guard(&body, caller, approver) {
            return answer(Err(error));
        }
        // A private read, credential change or checked reopen belongs to this request alone. Never share it
        // with a concurrent caller that happens to supply the same command ID.
        if matches!(
            body,
            Body::McpHeaderKeys(_)
                | Body::SetMcpSecret(_)
                | Body::ListVault(_)
                | Body::SetVaultKey(_)
                | Body::RemoveVaultKey(_)
                | Body::ChangeVaultPool(_)
                | Body::ListVoiceProviders(_)
                | Body::SetVoiceProvider(_)
                | Body::RemoveVoiceProvider(_)
                | Body::ReadHabitActivity(_)
                | Body::ReadTurnPreview(_)
                | Body::ReadRecentTools(_)
                | Body::ReadRecentTurns(_)
                | Body::ReadProjectMerges(_)
                | Body::ReadChiefAnswers(_)
                | Body::ReadChiefWork(_)
                | Body::ChangeChiefRequest(_)
                | Body::ChangeReportedPlan(_)
                | Body::StartReportedPlan(_)
                | Body::ResolveWorkerAttempt(_)
                | Body::AnswerCurrentChiefItem(_)
                | Body::ReadWorkspaceActivity(_)
                | Body::CheckAgentServerCopy(_)
                | Body::ReadProjectPrompt(_)
                | Body::ReadClaudeNewChatMode(_)
                | Body::ReadResetWindow(_)
                | Body::ReopenCurrentTest(_)
                | Body::ReadChatPreview(_)
                | Body::ReadWorkspaceArtifact(_)
                | Body::PreparePullMerge(_)
                | Body::ListSavedArtifacts(_)
                | Body::ReadSavedArtifact(_)
                | Body::ChangeSavedArtifact(_)
                | Body::ListArchivedArtifacts(_)
                | Body::ReadArchivedArtifact(_)
                | Body::SaveArchivedArtifact(_)
                | Body::ListRedisSources(_)
                | Body::ScanRedis(_)
                | Body::ReadRedisKey(_)
                | Body::ReadRedisEntries(_)
                | Body::ReadRedisServer(_)
                | Body::ReadRedisSlowLog(_)
                | Body::ReadRedisMetadata(_)
                | Body::ReadRedisStream(_)
        ) {
            return answer(self.run(body, caller, &command_id).await);
        }
        // Check reserves a fixed unconfirmed result before starting its shell.
        // Join a live call first, then let Check claim or read its own result.
        let stored = Engine::is_stored(&body) && !matches!(body, Body::CheckWorkspaceCommand(_));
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
            None => answer(self.run(body, caller, &command_id).await),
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
        command.body.as_ref().is_some_and(|body| body.rule().answerer != Answerer::Registry)
    }

    fn beside(&self, command: &pb::Command) -> bool {
        command.body.as_ref().is_some_and(|body| body.rule().beside)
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

    fn watch_phone(
        &self,
        caller: &Caller,
    ) -> std::pin::Pin<Box<dyn std::future::Future<Output = Result<PhoneSubscription, EngineError>> + Send>> {
        let (engine, caller) = (self.clone(), caller.clone());
        Box::pin(async move { engine.watch_phone(&caller).await })
    }

    fn talk(&self, caller: &Caller, talk_id: String, input: TalkInput) -> TalkEvents {
        Engine::talk(self, &caller.device_id, talk_id, input)
    }

    fn dictate(&self, _caller: &Caller, id: String, input: TalkInput) -> TalkEvents {
        Engine::dictate(self, id, input)
    }

    fn connection_closed(&self, caller: &Caller) {
        self.hub_connection_closed(caller);
        // Part 7 (7.4): its presence goes with it.
        crate::push_rows::connection_closed(&self.inner.push, caller);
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
    ) -> std::pin::Pin<Box<dyn std::future::Future<Output = Result<bastion_term::registry::SessionSubscription, EngineError>> + Send>> {
        let engine = self.clone();
        Box::pin(async move { engine.watch_session(&chat_id, position, lagged).await })
    }
}

/// The kinds of the intents of a move (CONTRACTS-8.md 7.3, 7.8, 10.1).
pub(crate) const MOVE_OUT: &str = "move_out";
pub(crate) const MOVE_IN: &str = "move_in";

/// True for an intent of a move, which a start of the engine leaves to
/// the rules of CONTRACTS-8.md 7.10.
fn is_move_intent(kind: &str) -> bool {
    [MOVE_OUT, MOVE_IN].contains(&kind)
}

/// The snake-case name of a command, for an error that must not hold a field
/// of the command (CONTRACTS-4.md 21.2: the value of `set_mcp_secret` is a
/// secret).
fn body_name(body: &Body) -> &'static str {
    body.rule().name
}

impl Engine {
    /// Runs a command of push (CONTRACTS-7.md 8.1) on a blocking thread:
    /// each reads or writes the store or a file. A panic there (a body that
    /// is not built yet, or a fault) answers this one command with
    /// `INTERNAL` and its cause, and the connection serves on.
    ///
    /// What a panic does to the store lock: the lock is a std `Mutex`, so a
    /// panic while the card's code holds it poisons it, and every store call
    /// of the engine would then answer `INTERNAL` "its lock is poisoned"
    /// until a restart. So `task_panicked` clears the poison. The store is
    /// sound again: a rusqlite transaction rolls back when it is dropped
    /// while unwinding, and a single statement is atomic. Between the panic
    /// and the clear, another command can still get that `INTERNAL`. The
    /// cards keep that window rare: they take the lock only around one
    /// store call (`push_rows::locked`), never across their own logic.
    async fn push_command(&self, body: Body, caller: &Caller) -> Result<(), EngineError> {
        let (engine, caller) = (self.clone(), caller.clone());
        match tokio::task::spawn_blocking(move || engine.push_command_now(body, &caller)).await {
            Ok(result) => result,
            Err(error) => Err(self.task_panicked("a command of push", error)),
        }
    }

    /// The end of a task that panicked or was cancelled (a command of push
    /// or of a move, a long store call): one log line with the cause, the
    /// store lock cleared of its poison (see `push_command`), and the error
    /// to answer.
    pub(crate) fn task_panicked(&self, what: &str, error: tokio::task::JoinError) -> EngineError {
        let cause = match error.try_into_panic() {
            Ok(panic) => panic
                .downcast_ref::<String>()
                .cloned()
                .or_else(|| panic.downcast_ref::<&str>().map(|text| text.to_string()))
                .unwrap_or_else(|| "a panic".to_string()),
            Err(error) => error.to_string(),
        };
        tracing::error!(what, cause, "a task ended early");
        self.inner.options.store.clear_poison();
        EngineError::internal("this command failed", cause)
    }

    /// The arms of `push_command`, on a blocking thread.
    fn push_command_now(&self, body: Body, caller: &Caller) -> Result<(), EngineError> {
        let store = &self.inner.options.store;
        match body {
            Body::RegisterPush(register) => {
                let devices = DeviceStore::open(&self.paths().devices_file())?;
                crate::push_rows::register_push(store, &devices, caller, &register, now_ms())
            }
            Body::RemovePush(_) => {
                let devices = DeviceStore::open(&self.paths().devices_file())?;
                crate::push_rows::remove_push(store, &devices, caller)
            }
            Body::SetPresence(presence) => {
                crate::push_rows::set_presence(&self.inner.push, caller, &presence);
                Ok(())
            }
            Body::SetPushKey(set) => {
                crate::push_key::set_push_key(self.paths(), caller, &set)?;
                // From now on push uses the new key, or is off (7.5). Before
                // the task of push put its sender here, that task reads the
                // files itself after it did (`push::start`, step 1).
                if let Some(sender) = self.inner.apns.get() {
                    sender.load_key();
                }
                Ok(())
            }
            other => Err(EngineError::internal(
                "a command",
                format!("{} is not a command of push", body_name(&other)),
            )),
        }
    }

    /// At the start (CONTRACTS-7.md 12.2): `push_rows::forget_push_of_revoked`
    /// with the devices file, on a blocking thread. A failure, a panic
    /// included (whose poison of the store lock is cleared, see
    /// `push_command`), is logged with its cause and stops nothing.
    async fn forget_push_of_revoked(&self) {
        let (store, file) = (self.inner.options.store.clone(), self.paths().devices_file());
        let forgotten = tokio::task::spawn_blocking(move || {
            let devices = DeviceStore::open(&file)?;
            crate::push_rows::forget_push_of_revoked(&store, &devices)
        })
        .await;
        match forgotten {
            Ok(Ok(())) => {}
            Ok(Err(error)) => tracing::error!(%error, "the push rows of revoked devices could not be removed"),
            Err(error) => {
                let error = self.task_panicked("the push rows of revoked devices", error);
                tracing::error!(%error, "the push rows of revoked devices could not be removed");
            }
        }
    }

    /// How many clients watch the `host` stream: the subscribers of the
    /// registry, less the one of the task of push while it holds one
    /// (`push_watches_host`). `ports::watch` scans only while this is above
    /// 0, so push never makes the engine scan ports for nobody.
    pub(crate) fn host_clients(&self) -> usize {
        let push = usize::from(self.inner.push_watches_host.load(std::sync::atomic::Ordering::SeqCst));
        self.registry().host_watchers().saturating_sub(push)
    }

    // ---------------------------------------- part 8 at a start of the engine

    /// An intent of a move that a start of the engine finds (CONTRACTS-8.md
    /// 7.10), before the chats are read. The answer is the intent when the
    /// move goes on by itself: `go_on_move` runs it beside the start, once
    /// the engine is whole. The rules are those of the cards E806c
    /// (`move_out_end::intent_at_start`) and E809a
    /// (`move_finish::intent_at_start`). They run as a task of their own: a
    /// panic there (a card that is not built yet, or a fault) is logged with
    /// its cause, the intent stays open as it is, and the start goes on.
    /// Nothing is removed at a start.
    async fn move_intent_at_start(&self, intent: IntentRow) -> Option<IntentRow> {
        let (engine, kind, step) = (self.clone(), intent.kind.clone(), intent.step);
        let task = tokio::spawn(async move {
            if intent.kind == MOVE_OUT {
                crate::move_out_end::intent_at_start(&engine, intent).await
            } else {
                crate::move_finish::intent_at_start(&engine, intent).await
            }
        });
        match task.await {
            Ok(answer) => answer,
            Err(error) => {
                let error = self.task_panicked("the start rule of a move", error);
                tracing::error!(%error, kind, step, "a move that did not finish stays as it is");
                None
            }
        }
    }

    /// Goes on with a move that the engine was stopped in, from the step of
    /// its intent (CONTRACTS-8.md 7.10), beside the start (`Engine::start`
    /// spawns it).
    async fn go_on_move(self, intent: IntentRow) {
        if intent.kind == MOVE_OUT {
            crate::move_out_end::go_on(self, intent).await
        } else {
            crate::move_finish::go_on(self, intent).await
        }
    }

    /// Runs a command of a move as a task of its own (CONTRACTS-8.md 3.1): a
    /// client that goes away does not stop it between two steps. A panic of
    /// the task (a body of a card that is not built yet, or a fault) answers
    /// this one command with `INTERNAL` and its cause, and the connection
    /// serves on.
    async fn move_task(&self, body: Body) -> Result<Outcome, EngineError> {
        let engine = self.clone();
        match tokio::spawn(async move { engine.move_command(body).await }).await {
            Ok(result) => result,
            Err(error) => Err(self.task_panicked("a command of a move", error)),
        }
    }

    /// The arms of `move_task`, in its task.
    async fn move_command(&self, body: Body) -> Result<Outcome, EngineError> {
        match body {
            Body::PreviewMove(ask) => self.preview_move(ask).await.map(Outcome::MovePreview),
            Body::MoveOutPrepare(ask) => self.move_out_prepare(ask).await.map(Outcome::MoveManifest),
            Body::MoveRead(ask) => self.move_read(ask).await.map(Outcome::MoveChunk),
            Body::MoveOutFinish(ask) => self.move_out_finish(ask).await.map(Outcome::Workspace),
            Body::MoveCancel(ask) => self.move_cancel(ask).await.map(done),
            Body::MoveInBegin(ask) => self.move_in_begin(ask).await.map(Outcome::MoveInStatus),
            Body::MoveWrite(ask) => self.move_write(ask).await.map(Outcome::MoveWritten),
            Body::MoveInFinish(ask) => self.move_in_finish(ask).await.map(Outcome::Workspace),
            other => Err(EngineError::internal(
                "a command",
                format!("{} is not a command of a move", body_name(&other)),
            )),
        }
    }

    /// `move_cancel` (CONTRACTS-8.md 7.9) goes to the side of the move on
    /// this host: `move_cancel_out` (card E806c) or `move_cancel_in` (card
    /// E808b). An unknown `move_id`, or a text that is no ID: done.
    async fn move_cancel(&self, ask: pb::MoveCancel) -> Result<(), EngineError> {
        if !is_valid_id(&ask.move_id) {
            return Ok(());
        }
        match self.store(|s| s.move_row(&ask.move_id))? {
            None => Ok(()),
            Some(row) => match row.side {
                bastion_store::MoveSide::Out => self.move_cancel_out(&row).await,
                bastion_store::MoveSide::In => self.move_cancel_in(&row).await,
            },
        }
    }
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
        check_folder_access(dir.path(), dir.path()).await.expect("a folder that reads");
        check_folder_access(&dir.path().join("missing"), dir.path())
            .await
            .expect("a folder that does not exist yet");
        // A file in place of the folder: an error that names no path.
        let file = dir.path().join("file");
        std::fs::write(&file, "x").expect("file");
        let error = check_folder_access(&file, dir.path()).await.expect_err("not a folder");
        assert_eq!(error.code, ErrorCode::FailedPrecondition);
        assert!(!error.message.contains(dir.path().to_str().expect("utf-8")));
    }
}

/// Cards A978 and A978b: the text when macOS holds a look back, and the
/// looks a command joins or starts. Each test has its own table. The looks
/// are fakes that wait until the test lets them go, as macOS does until the
/// owner answers. No real folder is read.
#[cfg(test)]
mod a978_tests {
    use std::sync::atomic::{AtomicUsize, Ordering};
    use std::sync::mpsc;

    use super::*;

    const HOUR: Duration = Duration::from_secs(3_600);

    /// A look that counts its start, then waits until its sender sends or is
    /// dropped, and finds the folder readable.
    fn held_look(started: &Arc<AtomicUsize>) -> (mpsc::Sender<()>, impl FnOnce() -> std::io::Result<()> + Send + 'static) {
        let (release, released) = mpsc::channel::<()>();
        let started = started.clone();
        let look = move || {
            started.fetch_add(1, Ordering::SeqCst);
            // A dropped sender lets the look go too: the test is over.
            let _ = released.recv();
            Ok(())
        };
        (release, look)
    }

    fn newest(table: &Mutex<Looks>, folder: &Path) -> Option<Look> {
        crate::helpers::lock(table).by_folder.get(folder).cloned()
    }

    fn threads(table: &Mutex<Looks>) -> usize {
        crate::helpers::lock(table).threads
    }

    /// Waits until the thread of `look` has returned and its `Ending` has
    /// dropped: the channel closes after the table is changed.
    async fn ended(look: Look) {
        let mut answer = look.answer;
        let closed = tokio::time::timeout(Duration::from_secs(10), answer.wait_for(|_| false)).await;
        assert!(matches!(closed, Ok(Err(_))), "the thread of look {} did not end", look.id);
    }

    #[tokio::test]
    async fn a978_a_held_back_look_says_both_ways_and_names_the_protected_folder() {
        static TABLE: Mutex<Looks> = Mutex::new(Looks::new());
        let limits = LookLimits {
            wait: Duration::from_millis(50),
            max_age: HOUR,
            stuck_max: 100,
        };
        let home = PathBuf::from("/Users/a978-names");
        let started = Arc::new(AtomicUsize::new(0));
        let mut releases = Vec::new();
        let cases = [
            (home.join("Documents/Code"), "the Documents folder"),
            (home.join("Documents"), "the Documents folder"),
            (home.join("Desktop"), "the Desktop folder"),
            (home.join("Downloads/repos"), "the Downloads folder"),
            (home.join("Code"), "this folder"),
            (home.join("DocumentsOld"), "this folder"),
            (PathBuf::from("/Volumes/a978/Documents"), "this folder"),
        ];
        for (folder, named) in cases {
            let (release, look) = held_look(&started);
            releases.push(release);
            let error = look_at_folder(&TABLE, limits, &folder, &home, look)
                .await
                .expect_err("macOS holds the look back");
            assert_eq!(error.code, ErrorCode::FailedPrecondition, "{folder:?}");
            assert_eq!(
                error.message,
                format!(
                    "macOS may ask on the screen of the host for access to {named}: click Allow there. If it asks nothing, allow bastiond on the host in System Settings > Privacy & Security > Files and Folders (or Full Disk Access). Then try again"
                ),
                "{folder:?}"
            );
            assert!(
                !error.message.contains("/Users") && !error.message.contains("/Volumes"),
                "no path: {folder:?}"
            );
        }
        drop(releases);
    }

    #[tokio::test]
    async fn a978_two_commands_on_one_waiting_folder_start_one_look() {
        static TABLE: Mutex<Looks> = Mutex::new(Looks::new());
        let short = LookLimits {
            wait: Duration::from_millis(100),
            max_age: HOUR,
            stuck_max: 8,
        };
        let long = LookLimits {
            wait: Duration::from_secs(60),
            ..short
        };
        let home = PathBuf::from("/Users/a978-one-look");
        let folder = home.join("Documents/Code");
        let first_started = Arc::new(AtomicUsize::new(0));
        let never_started = Arc::new(AtomicUsize::new(0));

        // The first command waits its time, and its look stays blocked.
        let (release_first, look) = held_look(&first_started);
        let first = look_at_folder(&TABLE, short, &folder, &home, look).await.expect_err("held back");
        let one = newest(&TABLE, &folder).expect("look 1 waits");

        // A second command with a long wait has the same answer at once: it
        // joins the look of the first, which has waited out, and starts none.
        let (_never, look) = held_look(&never_started);
        let begun = std::time::Instant::now();
        let second = look_at_folder(&TABLE, long, &folder, &home, look).await.expect_err("held back");
        assert!(begun.elapsed() < Duration::from_secs(30), "at once: {:?}", begun.elapsed());
        assert_eq!(second.message, first.message);
        assert_eq!(threads(&TABLE), 1, "no second thread");
        assert_eq!(newest(&TABLE, &folder).map(|look| look.id), Some(one.id));

        // macOS answers: the look ends, and the folder leaves the table.
        release_first.send(()).expect("the look waits");
        ended(one).await;
        assert!(newest(&TABLE, &folder).is_none());
        assert_eq!(threads(&TABLE), 0);

        // The next command looks again. A command beside it joins that look
        // and gets its answer when macOS gives it. Each is polled once, in
        // this order, before the look is let go.
        let third_started = Arc::new(AtomicUsize::new(0));
        let (release_third, look) = held_look(&third_started);
        let (_never, unused) = held_look(&never_started);
        let mut third = std::pin::pin!(look_at_folder(&TABLE, long, &folder, &home, look));
        let mut fourth = std::pin::pin!(look_at_folder(&TABLE, long, &folder, &home, unused));
        assert!(tokio::time::timeout(Duration::ZERO, &mut third).await.is_err(), "the third waits");
        assert!(tokio::time::timeout(Duration::ZERO, &mut fourth).await.is_err(), "the fourth waits");
        assert_eq!(threads(&TABLE), 1, "one look for the two");
        release_third.send(()).expect("the look waits");
        let (third, fourth) = tokio::join!(third, fourth);
        third.expect("the folder reads");
        fourth.expect("the same answer");
        assert_eq!(third_started.load(Ordering::SeqCst), 1);
        assert_eq!(never_started.load(Ordering::SeqCst), 0, "a joined look never runs");
    }

    #[tokio::test]
    async fn a978b_past_its_age_a_look_is_not_joined_and_its_end_leaves_the_fresh_one() {
        static TABLE: Mutex<Looks> = Mutex::new(Looks::new());
        // No wait and no age: the next command already comes too late.
        let limits = LookLimits {
            wait: Duration::ZERO,
            max_age: Duration::ZERO,
            stuck_max: 8,
        };
        let home = PathBuf::from("/Users/a978b-age");
        let folder = home.join("Documents/Code");
        let started = Arc::new(AtomicUsize::new(0));

        let (release_one, look) = held_look(&started);
        look_at_folder(&TABLE, limits, &folder, &home, look).await.expect_err("held back");
        let one = newest(&TABLE, &folder).expect("look 1 waits");

        // The owner allowed bastiond, but macOS keeps look 1 blocked: a try
        // again starts look 2.
        let (release_two, look) = held_look(&started);
        look_at_folder(&TABLE, limits, &folder, &home, look).await.expect_err("held back");
        let two = newest(&TABLE, &folder).expect("look 2 waits");
        assert_ne!(two.id, one.id, "a fresh look");
        assert_eq!(threads(&TABLE), 2);

        // Look 1 ends at last: look 2 stays in the table.
        release_one.send(()).expect("look 1 waits");
        ended(one).await;
        assert_eq!(newest(&TABLE, &folder).map(|look| look.id), Some(two.id), "look 2 stays");
        assert_eq!(threads(&TABLE), 1);

        drop(release_two);
        ended(two).await;
        assert!(newest(&TABLE, &folder).is_none());
        assert_eq!(threads(&TABLE), 0);
    }

    #[tokio::test]
    async fn a978b_past_the_cap_a_command_joins_the_newest_look() {
        static TABLE: Mutex<Looks> = Mutex::new(Looks::new());
        let limits = LookLimits {
            wait: Duration::ZERO,
            max_age: Duration::ZERO,
            stuck_max: 2,
        };
        let home = PathBuf::from("/Users/a978b-cap");
        let folder = home.join("Documents/Code");
        let started = Arc::new(AtomicUsize::new(0));
        let mut releases = Vec::new();
        let mut looks = Vec::new();

        // Two blocked looks at one folder: the cap.
        for _ in 0..2 {
            let (release, look) = held_look(&started);
            releases.push(release);
            look_at_folder(&TABLE, limits, &folder, &home, look).await.expect_err("held back");
            looks.push(newest(&TABLE, &folder).expect("a look waits"));
        }
        assert_eq!(threads(&TABLE), 2);
        let newest_id = looks[1].id;

        // A third try joins the newest look and starts no thread.
        let (release, look) = held_look(&started);
        releases.push(release);
        let third = look_at_folder(&TABLE, limits, &folder, &home, look).await.expect_err("held back");
        assert_eq!(third.message, held_back(&folder, &home));
        assert_eq!(threads(&TABLE), 2, "no thread past the cap");
        assert_eq!(newest(&TABLE, &folder).map(|look| look.id), Some(newest_id));

        // A folder with no look still gets one.
        let other = home.join("Code");
        let (release, look) = held_look(&started);
        releases.push(release);
        look_at_folder(&TABLE, limits, &other, &home, look).await.expect_err("held back");
        looks.push(newest(&TABLE, &other).expect("a look at the other folder"));
        assert_eq!(threads(&TABLE), 3);

        drop(releases);
        for look in looks {
            ended(look).await;
        }
        assert_eq!(threads(&TABLE), 0);
    }
}

#[cfg(test)]
mod part7_tests {
    use bastion_net::client::{Client, Credentials};
    use bastion_net::conn::{self, Host, Via};
    use bastion_net::devices::DeviceStore;
    use bastion_net::local::LocalListener;
    use bastion_term::registry::RegistryOptions;

    use super::*;

    /// The four commands of push on a connection of version 2 pass the
    /// version check and reach this engine, which answers each of them, and
    /// the connection serves on (CONTRACTS-7.md 8.1, 15.2). S7d changed what
    /// this test asks: no longer the answer "not built yet", but an answer
    /// that holds before and after the cards E707b and E717. Before, each
    /// stops at `not_built` of its card, which the engine answers with
    /// `INTERNAL`; after, on the local socket, `register_push` and
    /// `remove_push` are `FAILED_PRECONDITION` (7.3), and `set_presence` and
    /// an empty `set_push_key` are `done` (7.4, 7.5). Never the refusal of
    /// version 1.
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
            build: bastion_core::BUILD.into(),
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
            build: bastion_core::BUILD.into(),
        };
        let mut client = Client::connect_local(&paths.socket(), &credentials).await.expect("the handshake");
        assert_eq!(client.welcome().protocol, 2);
        // The three pairing commands are answered in bastion-net, before the
        // upper engine (S7b): the tests of E716 prove them. Here: the four of
        // the upper engine, until their cards are built.
        for body in [
            Body::RegisterPush(pb::RegisterPush::default()),
            Body::RemovePush(pb::RemovePush {}),
            Body::SetPresence(pb::SetPresence::default()),
            Body::SetPushKey(pb::SetPushKey::default()),
        ] {
            let name = body_name(&body);
            let not_built = |error: &pb::Error| error.code == ErrorCode::Internal as i32 && error.message.contains("not built yet");
            match client.command(body).await.expect("a result").result {
                Some(Outcome::Done(_)) => assert!(matches!(name, "set_presence" | "set_push_key"), "{name}"),
                Some(Outcome::Error(error)) if not_built(&error) => {}
                Some(Outcome::Error(error)) if matches!(name, "register_push" | "remove_push") => {
                    assert_eq!(error.code, ErrorCode::FailedPrecondition as i32, "{name}");
                    assert_eq!(error.message, "Push is for a paired phone.", "{name}");
                }
                other => panic!("{name}: {other:?}"),
            }
        }
        // The connection serves on after them.
        match client
            .command(Body::ListTerminals(pb::ListTerminals {}))
            .await
            .expect("a result")
            .result
        {
            Some(Outcome::Terminals(_)) => {}
            other => panic!("list_terminals: {other:?}"),
        }
    }

    // ---------------------------------------------------------------- S7d
    //
    // The wiring of the four commands of push (CONTRACTS-7.md 8.1), the
    // hooks and the seams. Each test passes now and stays true when the
    // cards are built: an answer is either the `not_built` of the card that
    // the command must reach, or what the card answers once built, and the
    // effect of a built card is checked only when the answer says that it is
    // built.

    /// An engine of the upper part on a temp root, with no network.
    async fn s7d_engine(dir: &Path) -> (Engine, Paths, SharedStore) {
        let paths = Paths::new(dir.join("root"));
        std::fs::create_dir_all(dir.join("root/state")).expect("state");
        let store: SharedStore = Arc::new(Mutex::new(Store::open(&paths.store(), 1_000).expect("store")));
        let mut options = RegistryOptions::new(paths.clone());
        options.shell = vec!["/bin/sh".into()];
        options.store = Some(store.clone());
        let registry = Registry::load(options).await.expect("the registry");
        let engine = Engine::start(EngineOptions {
            paths: paths.clone(),
            store: store.clone(),
            registry,
            tools: Err(EngineError::not_found("no tools in this test")),
            home: dir.join("home"),
            documents_synced: false,
            desktop_synced: false,
        })
        .await
        .expect("the engine");
        (engine, paths, store)
    }

    fn s7d_command(body: Body) -> pb::Command {
        pb::Command {
            command_id: new_id(),
            body: Some(body),
        }
    }

    /// A keyed phone of `devices.json` (12.1).
    fn s7d_phone(devices: &DeviceStore) -> String {
        let device_id = new_id();
        devices
            .store_paired(&bastion_net::devices::PairedDevice {
                device_id: device_id.clone(),
                name: "Phone".into(),
                kind: pb::DeviceKind::Phone,
                public_key: [vec![4u8], vec![7u8; 64]].concat(),
                paired_ms: 1_794_400_000_000,
                approved_by: CLI_DEVICE_ID.into(),
            })
            .expect("a keyed device");
        device_id
    }

    /// The answer of the engine to `body` from `caller`: the `not_built` of
    /// `card` (false: the card is not built yet), or `want` (true: built).
    /// Anything else fails the test.
    async fn s7d_reaches(engine: &Engine, caller: &Caller, body: Body, card: &str, want: Result<(), (ErrorCode, &str)>) -> bool {
        let what = format!("{} from {caller:?}", body_name(&body));
        let got = match Upper::execute_from(engine, s7d_command(body), caller).await.result {
            Some(Outcome::Done(_)) => Ok(()),
            Some(Outcome::Error(error)) => Err(error),
            other => panic!("{what}: {other:?}"),
        };
        match (got, want) {
            (Err(error), _) if error.code == ErrorCode::Internal as i32 && error.message.contains("not built yet: card ") => {
                assert!(
                    error.message.contains(&format!("not built yet: card {card}")),
                    "{what} reached another card: {}",
                    error.message
                );
                false
            }
            (Ok(()), Ok(())) => true,
            (Err(error), Err((code, message))) => {
                assert_eq!((error.code, error.message.as_str()), (code as i32, message), "{what}");
                true
            }
            (got, want) => panic!("{what}: got {got:?}, want {want:?}"),
        }
    }

    /// 8.1: who may send each command of push, and on which carrier; each
    /// reaches its own card (E707b or E717), and the effect of a built card
    /// is in the store or the state folder of this engine.
    #[tokio::test(flavor = "multi_thread")]
    async fn s7d_unit_push_commands_reach_their_cards_by_caller() {
        let dir = tempfile::Builder::new().prefix("pw7d").tempdir_in("/tmp").expect("temp dir");
        let (engine, paths, store) = s7d_engine(dir.path()).await;
        let devices = DeviceStore::open(&paths.devices_file()).expect("the devices");
        let phone = s7d_phone(&devices);
        let revoked = s7d_phone(&devices);
        devices.revoke(&revoked).expect("revoke");
        let mac = new_id();
        devices.issue(&mac, "MacBook").expect("a token device");
        let caller = |device_id: &str, local: bool, connection: u64| Caller {
            device_id: device_id.to_string(),
            local,
            connection,
            peer_pid: None,
        };
        let tool = caller(CLI_DEVICE_ID, true, 1);
        let phone_on_local = caller(&phone, true, 2);
        let mac_on_ws = caller(&mac, false, 3);
        let revoked_on_ws = caller(&revoked, false, 4);
        let phone_on_ws = caller(&phone, false, 5);
        let not_a_phone = Err((ErrorCode::FailedPrecondition, crate::push_rows::NOT_A_PHONE));
        let local_only = Err((ErrorCode::FailedPrecondition, crate::push_key::LOCAL_ONLY));
        let token = "ab".repeat(32);
        let register = || {
            Body::RegisterPush(pb::RegisterPush {
                token: token.clone(),
                environment: pb::PushEnvironment::Production as i32,
                topic: "com.marclamy.bastion".into(),
            })
        };

        // register_push and remove_push: a keyed device on the WebSocket only.
        for who in [&tool, &phone_on_local, &mac_on_ws, &revoked_on_ws] {
            s7d_reaches(&engine, who, register(), "E707b", not_a_phone).await;
            s7d_reaches(&engine, who, Body::RemovePush(pb::RemovePush {}), "E707b", not_a_phone).await;
        }
        if s7d_reaches(&engine, &phone_on_ws, register(), "E707b", Ok(())).await {
            let rows = store.lock().expect("lock").push_targets().expect("the rows");
            assert_eq!(rows.len(), 1, "{rows:?}");
            assert_eq!(
                (rows[0].device_id.as_str(), rows[0].token.as_str()),
                (phone.as_str(), token.as_str())
            );
        }
        if s7d_reaches(&engine, &phone_on_ws, Body::RemovePush(pb::RemovePush {}), "E707b", Ok(())).await {
            assert!(store.lock().expect("lock").push_targets().expect("the rows").is_empty());
        }

        // set_presence: any device.
        for who in [&tool, &phone_on_local, &mac_on_ws, &phone_on_ws] {
            let presence = Body::SetPresence(pb::SetPresence {
                active: true,
                chat_id: String::new(),
            });
            s7d_reaches(&engine, who, presence, "E707b", Ok(())).await;
        }

        // set_push_key: the local socket only, in the state folder of this engine.
        for who in [&mac_on_ws, &phone_on_ws] {
            s7d_reaches(&engine, who, Body::SetPushKey(pb::SetPushKey::default()), "E717", local_only).await;
        }
        let der = ring::signature::EcdsaKeyPair::generate_pkcs8(
            &ring::signature::ECDSA_P256_SHA256_FIXED_SIGNING,
            &ring::rand::SystemRandom::new(),
        )
        .expect("a P-256 key");
        use base64::Engine as _;
        let text = base64::engine::general_purpose::STANDARD.encode(der.as_ref());
        let lines: Vec<String> = text
            .as_bytes()
            .chunks(64)
            .map(|line| String::from_utf8_lossy(line).into_owned())
            .collect();
        let key_pem = format!("-----BEGIN PRIVATE KEY-----\n{}\n-----END PRIVATE KEY-----\n", lines.join("\n"));
        let set = Body::SetPushKey(pb::SetPushKey {
            key_pem: key_pem.clone(),
            key_id: "ABCDE12345".into(),
            team_id: "TEAM123456".into(),
        });
        let key_file = paths.state().join(crate::push_key::KEY_FILE);
        if s7d_reaches(&engine, &tool, set, "E717", Ok(())).await {
            assert_eq!(std::fs::read_to_string(&key_file).expect("the key file"), key_pem);
            assert!(paths.state().join(crate::push_key::IDS_FILE).exists());
        }
        if s7d_reaches(&engine, &tool, Body::SetPushKey(pb::SetPushKey::default()), "E717", Ok(())).await {
            assert!(!key_file.exists(), "an empty key removes the files");
        }
    }

    /// 8.1: the four go to the upper engine on both carriers, none is stored
    /// for a repeated command ID, and the commands of today are routed as
    /// before.
    #[test]
    fn s7d_unit_push_commands_are_taken_and_not_stored() {
        let push = [
            Body::RegisterPush(pb::RegisterPush::default()),
            Body::RemovePush(pb::RemovePush {}),
            Body::SetPresence(pb::SetPresence::default()),
            Body::SetPushKey(pb::SetPushKey::default()),
        ];
        for body in push {
            assert!(!Engine::is_stored(&body), "{}", body_name(&body));
        }
        assert!(
            Engine::is_stored(&Body::CreateChat(pb::CreateChat::default())),
            "a command of today"
        );
    }

    /// 8.1: `Upper::takes` is true for the four on both carriers; a command
    /// of the registry stays the registry's.
    #[tokio::test(flavor = "multi_thread")]
    async fn s7d_unit_upper_takes_the_push_commands() {
        let dir = tempfile::Builder::new().prefix("pw7d").tempdir_in("/tmp").expect("temp dir");
        let (engine, _paths, _store) = s7d_engine(dir.path()).await;
        for body in [
            Body::RegisterPush(pb::RegisterPush::default()),
            Body::RemovePush(pb::RemovePush {}),
            Body::SetPresence(pb::SetPresence::default()),
            Body::SetPushKey(pb::SetPushKey::default()),
        ] {
            for local in [true, false] {
                assert!(Upper::takes(&engine, &s7d_command(body.clone()), local), "{}", body_name(&body));
            }
        }
        assert!(!Upper::takes(
            &engine,
            &s7d_command(Body::ListTerminals(pb::ListTerminals {})),
            true
        ));
    }

    /// 8.1: each of the four needs protocol 2. On a connection of version 1
    /// to this engine, each is refused, the connection serves on, and a
    /// command of today of the upper engine answers as it did.
    #[tokio::test(flavor = "multi_thread")]
    async fn s7d_unit_push_commands_need_version_2() {
        use bastion_net::carrier::{CarrierRx, CarrierTx};
        use bastion_protocol::message::{HostFrame, decode_host, encode_client};
        use bastion_protocol::pb::client_message::Body as FromClient;
        use bastion_protocol::pb::host_message::Body as FromHost;

        let dir = tempfile::Builder::new().prefix("pw7d").tempdir_in("/tmp").expect("temp dir");
        let (engine, paths, _store) = s7d_engine(dir.path()).await;
        let devices = DeviceStore::open(&paths.devices_file()).expect("the device store");
        let device_id = new_id();
        let token = devices.issue(&device_id, "an old Mac").expect("a token");
        let (_stopping, stopped) = watch::channel(false);
        let host = Host {
            name: "Test Host".into(),
            build: bastion_core::BUILD.into(),
            devices,
            registry: engine.registry().clone(),
            stopping: stopped,
        };
        let listener = LocalListener::bind(&paths.socket()).expect("the local socket");
        tokio::spawn(async move {
            while let Ok((rx, tx)) = listener.accept().await {
                tokio::spawn(conn::serve(rx, tx, "test".into(), Via::Local, host.clone()));
            }
        });
        let (mut rx, mut tx) = bastion_net::local::connect(&paths.socket()).await.expect("connect");
        let send = |body: FromClient| encode_client(&pb::ClientMessage { body: Some(body) }).expect("encodes");
        tx.send(
            send(FromClient::Hello(pb::Hello {
                protocol: 1,
                build: "an-old-build".into(),
                device_id,
                token,
                session_id: new_id(),
                ..Default::default()
            }))
            .into(),
        )
        .await
        .expect("hello");
        let patience = Duration::from_secs(20);
        // The next result of `command_id`, past any other message.
        async fn result_of(rx: &mut bastion_net::local::LocalRx, command_id: Option<&str>, patience: Duration) -> FromHost {
            loop {
                let frame = tokio::time::timeout(patience, rx.recv())
                    .await
                    .expect("in time")
                    .expect("a frame")
                    .expect("not closed");
                if let HostFrame::Message(message) = decode_host(&frame).expect("decodes") {
                    match (message.body, command_id) {
                        (Some(FromHost::CommandResult(result)), Some(id)) if result.command_id == id => {
                            return FromHost::CommandResult(result);
                        }
                        (Some(body), None) => return body,
                        _ => {}
                    }
                }
            }
        }
        match result_of(&mut rx, None, patience).await {
            FromHost::Welcome(welcome) => assert_eq!(welcome.protocol, 1),
            other => panic!("not a welcome: {other:?}"),
        }
        let mut ask = async |body: Body| {
            let command = s7d_command(body);
            let id = command.command_id.clone();
            tx.send(send(FromClient::Command(command)).into()).await.expect("send");
            match result_of(&mut rx, Some(&id), patience).await {
                FromHost::CommandResult(result) => result.result,
                other => panic!("{other:?}"),
            }
        };
        for body in [
            Body::RegisterPush(pb::RegisterPush::default()),
            Body::RemovePush(pb::RemovePush {}),
            Body::SetPresence(pb::SetPresence::default()),
            Body::SetPushKey(pb::SetPushKey::default()),
        ] {
            let name = body_name(&body);
            match ask(body).await {
                Some(Outcome::Error(error)) => {
                    assert_eq!(error.code, ErrorCode::InvalidArgument as i32, "{name}");
                    assert_eq!(error.message, "This command needs protocol 2.", "{name}");
                }
                other => panic!("{name}: {other:?}"),
            }
        }
        // A command of today of the upper engine, untouched.
        match ask(Body::ListCheckpoints(pb::ListCheckpoints { workspace_id: new_id() })).await {
            Some(Outcome::Error(error)) => assert_eq!(error.code, ErrorCode::NotFound as i32, "{error:?}"),
            other => panic!("list_checkpoints: {other:?}"),
        }
        match ask(Body::ListTerminals(pb::ListTerminals {})).await {
            Some(Outcome::Terminals(_)) => {}
            other => panic!("list_terminals: {other:?}"),
        }
    }

    /// 12.2: at each start the engine calls `forget_push_of_revoked`: once
    /// card E707b is built, the row of a revoked device is gone after
    /// `Engine::start`, and the row of a keyed phone stays. Until then the
    /// hook does nothing, and the start goes on.
    #[tokio::test(flavor = "multi_thread")]
    async fn s7d_unit_start_forgets_push_of_revoked() {
        let dir = tempfile::Builder::new().prefix("pw7d").tempdir_in("/tmp").expect("temp dir");
        let paths = Paths::new(dir.path().join("root"));
        std::fs::create_dir_all(paths.state()).expect("state");
        let devices = DeviceStore::open(&paths.devices_file()).expect("the devices");
        let (phone, revoked) = (s7d_phone(&devices), s7d_phone(&devices));
        devices.revoke(&revoked).expect("revoke");
        let row = |device_id: &str| bastion_store::PushTargetRow {
            device_id: device_id.to_string(),
            token: "ab".into(),
            environment: pb::PushEnvironment::Sandbox,
            topic: "com.marclamy.bastion".into(),
            updated_ms: 1,
        };
        // The rows go in only when the store of E707b is built.
        let built = {
            let store = Store::open(&paths.store(), 1_000).expect("store");
            std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                store.put_push_target(&row(&phone)).expect("a row");
                store.put_push_target(&row(&revoked)).expect("a row");
            }))
            .is_ok()
        };
        let (engine, _paths, store) = s7d_engine(dir.path()).await;
        if built {
            let rows = store.lock().expect("lock").push_targets().expect("the rows");
            let ids: Vec<&str> = rows.iter().map(|row| row.device_id.as_str()).collect();
            assert_eq!(ids, vec![phone.as_str()]);
        }
        // The engine serves as before.
        let tool = Caller {
            device_id: CLI_DEVICE_ID.into(),
            local: true,
            connection: 1,
            peer_pid: None,
        };
        let listed = Upper::execute_from(
            &engine,
            s7d_command(Body::ListCheckpoints(pb::ListCheckpoints { workspace_id: new_id() })),
            &tool,
        )
        .await;
        match listed.result {
            Some(Outcome::Error(error)) => assert_eq!(error.code, ErrorCode::NotFound as i32, "{error:?}"),
            other => panic!("list_checkpoints: {other:?}"),
        }
    }

    /// 7.4: the engine hands the end of each connection to push: once card
    /// E707b is built, a phone whose connection showed the chat gets the
    /// push of that chat again after `Upper::connection_closed`.
    #[tokio::test(flavor = "multi_thread")]
    async fn s7d_unit_connection_closed_reaches_push() {
        struct Recorder(Mutex<Vec<String>>);
        impl crate::push_rows::PushSender for Recorder {
            fn send(
                &self,
                push: crate::push_rows::Push,
            ) -> impl std::future::Future<Output = Result<crate::push_rows::PushAnswer, crate::push_rows::PushError>> + Send {
                if let Ok(mut sent) = self.0.lock() {
                    sent.push(push.device_id);
                }
                async { Ok(crate::push_rows::PushAnswer::Sent) }
            }
        }
        let dir = tempfile::Builder::new().prefix("pw7d").tempdir_in("/tmp").expect("temp dir");
        let (engine, paths, store) = s7d_engine(dir.path()).await;
        let devices = DeviceStore::open(&paths.devices_file()).expect("the devices");
        let phone = s7d_phone(&devices);
        let on_ws = Caller {
            device_id: phone.clone(),
            local: false,
            connection: 7,
            peer_pid: None,
        };
        let register = Body::RegisterPush(pb::RegisterPush {
            token: "ab".repeat(32),
            environment: pb::PushEnvironment::Production as i32,
            topic: "com.marclamy.bastion".into(),
        });
        if !s7d_reaches(&engine, &on_ws, register, "E707b", Ok(())).await {
            return;
        }
        let presence = Body::SetPresence(pb::SetPresence {
            active: true,
            chat_id: "c".into(),
        });
        assert!(s7d_reaches(&engine, &on_ws, presence, "E707b", Ok(())).await);
        let note = crate::push::Notification {
            chat_id: "c".into(),
            workspace_name: "w".into(),
            kind: crate::push::NotifyKind::Finished,
            tool_name: String::new(),
            deny_request_id: String::new(),
        };
        let recorder = Recorder(Mutex::new(Vec::new()));
        let now = std::time::Instant::now();
        crate::push_rows::deliver(&recorder, &engine.inner.push, &store, &devices, "h", &note, now).await;
        assert!(recorder.0.lock().expect("lock").is_empty(), "the phone shows the chat");
        Upper::connection_closed(&engine, &on_ws);
        crate::push_rows::deliver(&recorder, &engine.inner.push, &store, &devices, "h", &note, now).await;
        assert_eq!(*recorder.0.lock().expect("lock"), vec![phone]);
    }

    /// 7.3 and the seam of `push::start`: the task of push is no client of
    /// the `host` stream, so it never makes `ports::watch` scan for nobody.
    #[tokio::test(flavor = "multi_thread")]
    async fn s7d_unit_push_task_is_no_host_client() {
        use std::sync::atomic::Ordering;
        let dir = tempfile::Builder::new().prefix("pw7d").tempdir_in("/tmp").expect("temp dir");
        let (engine, _paths, _store) = s7d_engine(dir.path()).await;
        // The push task sets its flag only after subscribing. Let it own that flag.
        let ready = tokio::time::timeout(bastion_core::limits::APNS_TIMEOUT, async {
            while !engine.inner.push_watches_host.load(Ordering::SeqCst) {
                tokio::task::yield_now().await;
            }
        })
        .await;
        assert!(ready.is_ok(), "the push task did not subscribe in time");
        assert_eq!(engine.registry().host_watchers(), 1, "only push is subscribed");
        let base = 0;
        assert_eq!(engine.host_clients(), base);
        let first = engine.registry().subscribe_host();
        assert_eq!(engine.host_clients(), base + 1, "a client");
        drop(first);
        assert_eq!(engine.host_clients(), base, "that one is the task of push");
        let client = engine.registry().subscribe_host();
        assert_eq!(engine.host_clients(), base + 1, "and one client");
        drop(client);
        assert_eq!(engine.host_clients(), base, "the last client left");
    }

    /// The doc of `push_command`: after a task of push panicked while it held
    /// the store lock, the store serves the rest of the engine again.
    #[tokio::test(flavor = "multi_thread")]
    async fn s7d_unit_a_panic_of_push_clears_the_store_lock() {
        let dir = tempfile::Builder::new().prefix("pw7d").tempdir_in("/tmp").expect("temp dir");
        let (engine, _paths, store) = s7d_engine(dir.path()).await;
        let held = store.clone();
        let panicked = tokio::task::spawn_blocking(move || {
            let _guard = held.lock();
            panic!("a fault while the store lock is held");
        })
        .await
        .expect_err("it panicked");
        assert!(store.is_poisoned());
        let error = engine.task_panicked("a test", panicked);
        assert_eq!(error.code, ErrorCode::Internal);
        assert!(error.message.contains("a fault while the store lock is held"), "{}", error.message);
        assert!(!store.is_poisoned());
        engine.store(|s| s.chats()).expect("the store serves");
    }

    /// A long store call that panics while it holds the store lock leaves
    /// the store serving the rest of the engine.
    #[tokio::test(flavor = "multi_thread")]
    async fn fix_agents_engine_a_panic_of_a_long_store_call_clears_the_store_lock() {
        let dir = tempfile::Builder::new().prefix("pw7d").tempdir_in("/tmp").expect("temp dir");
        let (engine, _paths, store) = s7d_engine(dir.path()).await;
        let error = engine
            .store_blocking(|engine| engine.store(|_| -> Result<(), StoreError> { panic!("a fault in a store call") }))
            .await
            .expect_err("it panicked");
        assert_eq!(error.code, ErrorCode::Internal);
        assert!(error.message.contains("a fault in a store call"), "{}", error.message);
        assert!(!store.is_poisoned());
        engine.store(|s| s.chats()).expect("the store serves");
    }
}

#[cfg(test)]
mod part8_tests {
    //! Shared change S8: the guard of the commands of a move
    //! (CONTRACTS-8.md 3.2). Each test passes now and stays true when the
    //! cards of part 8 are built: a caller that the guard lets through gets
    //! whatever the arm answers, never a text of the guard.

    use bastion_term::registry::RegistryOptions;

    use super::*;

    const USE_THE_APP: &str = "Use the app.";
    const FROM_A_MAC: &str = "Move a workspace from a Mac.";

    /// An engine of the upper part on a temp root, with no network.
    async fn s8_engine(dir: &Path) -> (Engine, Paths) {
        let paths = Paths::new(dir.join("root"));
        std::fs::create_dir_all(dir.join("root/state")).expect("state");
        let store: SharedStore = Arc::new(Mutex::new(Store::open(&paths.store(), 1_000).expect("store")));
        let mut options = RegistryOptions::new(paths.clone());
        options.shell = vec!["/bin/sh".into()];
        options.store = Some(store.clone());
        let registry = Registry::load(options).await.expect("the registry");
        let engine = Engine::start(EngineOptions {
            paths: paths.clone(),
            store,
            registry,
            tools: Err(EngineError::not_found("no tools in this test")),
            home: dir.join("home"),
            documents_synced: false,
            desktop_synced: false,
        })
        .await
        .expect("the engine");
        (engine, paths)
    }

    #[tokio::test]
    async fn e4114_owner_commands_never_follow_an_unrelated_id() -> Result<(), Box<dyn std::error::Error>> {
        let temp = tempfile::tempdir()?;
        let (engine, paths) = s8_engine(temp.path()).await;
        let device = new_id();
        let file = paths.devices_file();
        let local = device.clone();
        tokio::task::spawn_blocking(move || DeviceStore::open(&file)?.issue(&local, "Mac")).await??;
        let command_id = new_id();
        let other = pb::CommandResult {
            command_id: command_id.clone(),
            result: Some(Outcome::Done(pb::Done {})),
        };
        let (_hold, waiting) = watch::channel(Some(other));
        engine
            .inner
            .running
            .lock()
            .map_err(|_| "command state")?
            .insert(command_id.clone(), waiting);
        let run = |body, local| {
            let cmd = pb::Command {
                command_id: command_id.clone(),
                body: Some(body),
            };
            Upper::execute_from(&engine, cmd, &caller(&device, local))
        };
        let request = Body::McpHeaderKeys(pb::McpHeaderKeys::default());
        let Some(Outcome::Error(error)) = run(request.clone(), false).await.result else {
            return Err("accepted remote edit".into());
        };
        assert_eq!(error.code, ErrorCode::FailedPrecondition as i32);
        let local = run(request, true).await;
        assert!(matches!(local.result, Some(Outcome::Error(error)) if error.code == ErrorCode::InvalidArgument as i32));
        assert!(matches!(
            run(Body::ListVault(pb::ListVault::default()), true).await.result,
            Some(Outcome::Vault(_))
        ));
        Ok(())
    }

    /// The seven commands that only an approver that is not `cli` sends.
    fn approver_commands() -> [Body; 7] {
        [
            Body::MoveOutPrepare(pb::MoveOutPrepare::default()),
            Body::MoveRead(pb::MoveRead::default()),
            Body::MoveOutFinish(pb::MoveOutFinish::default()),
            Body::MoveCancel(pb::MoveCancel::default()),
            Body::MoveInBegin(pb::MoveInBegin::default()),
            Body::MoveWrite(pb::MoveWrite::default()),
            Body::MoveInFinish(pb::MoveInFinish::default()),
        ]
    }

    fn caller(device_id: &str, local: bool) -> Caller {
        Caller {
            device_id: device_id.to_string(),
            local,
            connection: 1,
            peer_pid: None,
        }
    }

    /// The text of the guard that refused `body` from `caller` with the
    /// command ID `command_id`, or `None` when the guard let it through.
    async fn s8_refusal(engine: &Engine, caller: &Caller, body: Body, command_id: &str) -> Option<String> {
        let what = format!("{} from {caller:?}", body_name(&body));
        let command = pb::Command {
            command_id: command_id.to_string(),
            body: Some(body),
        };
        match Upper::execute_from(engine, command, caller).await.result {
            Some(Outcome::Error(error)) if [USE_THE_APP, FROM_A_MAC].contains(&error.message.as_str()) => {
                assert_eq!(error.code, ErrorCode::FailedPrecondition as i32, "{what}");
                Some(error.message)
            }
            Some(_) => None,
            None => panic!("{what}: no result"),
        }
    }

    /// 3.2: `cli` gets "Use the app." (it is a token device of the file, so
    /// only the guard keeps it out); a keyed phone, a revoked device and an
    /// unknown one get "Move a workspace from a Mac.", on either carrier; a
    /// token device passes on both. `preview_move` is open to every device.
    #[tokio::test(flavor = "multi_thread")]
    async fn s8_guard_cli_and_keyed() {
        let dir = tempfile::Builder::new().prefix("pw-s8g").tempdir_in("/tmp").expect("temp dir");
        let (engine, paths) = s8_engine(dir.path()).await;
        let devices = DeviceStore::open(&paths.devices_file()).expect("the devices");
        devices.issue(CLI_DEVICE_ID, "bastion").expect("the device of the tool");
        let mac = new_id();
        devices.issue(&mac, "MacBook").expect("a token device");
        let revoked = new_id();
        devices.issue(&revoked, "Old Mac").expect("a token device");
        devices.revoke(&revoked).expect("revoke");
        let phone = new_id();
        devices
            .store_paired(&bastion_net::devices::PairedDevice {
                device_id: phone.clone(),
                name: "Phone".into(),
                kind: pb::DeviceKind::Phone,
                public_key: [vec![4u8], vec![7u8; 64]].concat(),
                paired_ms: 1_794_400_000_000,
                approved_by: mac.clone(),
            })
            .expect("a keyed device");
        assert!(devices.is_approver(CLI_DEVICE_ID), "the tool is a token device");

        for body in approver_commands() {
            let name = body_name(&body);
            let refused = async |caller: Caller| s8_refusal(&engine, &caller, body.clone(), &new_id()).await;
            assert_eq!(refused(caller(CLI_DEVICE_ID, true)).await.as_deref(), Some(USE_THE_APP), "{name}");
            for local in [false, true] {
                for device in [&phone, &revoked, &new_id()] {
                    assert_eq!(refused(caller(device, local)).await.as_deref(), Some(FROM_A_MAC), "{name} {local}");
                }
                assert_eq!(refused(caller(&mac, local)).await, None, "{name}: the Mac passes, local {local}");
            }
        }
        for device in [CLI_DEVICE_ID, &phone, &mac] {
            let preview = Body::PreviewMove(pb::PreviewMove::default());
            assert_eq!(
                s8_refusal(&engine, &caller(device, true), preview, &new_id()).await,
                None,
                "{device}"
            );
        }
    }

    /// 3.2: a device file that cannot be read makes no device an approver,
    /// not even one that was; `cli` is still told to use the app. The guard
    /// runs before the stored results: a result that the Mac got before is
    /// not given again to a caller that the guard refuses now.
    #[tokio::test(flavor = "multi_thread")]
    async fn s8_guard_fails_closed() {
        let dir = tempfile::Builder::new().prefix("pw-s8f").tempdir_in("/tmp").expect("temp dir");
        let (engine, paths) = s8_engine(dir.path()).await;
        let devices = DeviceStore::open(&paths.devices_file()).expect("the devices");
        let mac = new_id();
        devices.issue(&mac, "MacBook").expect("a token device");
        let mac = caller(&mac, false);
        let prepared = new_id();
        let prepare = Body::MoveOutPrepare(pb::MoveOutPrepare::default());
        assert_eq!(s8_refusal(&engine, &mac, prepare.clone(), &prepared).await, None, "the Mac passes");

        std::fs::write(paths.devices_file(), "{ not json").expect("a broken device file");
        assert!(DeviceStore::open(&paths.devices_file()).is_err(), "the file does not parse");
        for body in approver_commands() {
            let name = body_name(&body);
            let refused = s8_refusal(&engine, &mac, body.clone(), &new_id()).await;
            assert_eq!(refused.as_deref(), Some(FROM_A_MAC), "{name}");
            let refused = s8_refusal(&engine, &caller(CLI_DEVICE_ID, true), body, &new_id()).await;
            assert_eq!(refused.as_deref(), Some(USE_THE_APP), "{name}");
        }
        assert_eq!(
            s8_refusal(&engine, &mac, prepare, &prepared).await.as_deref(),
            Some(FROM_A_MAC),
            "the same command ID: refused, not the stored result"
        );
        let preview = Body::PreviewMove(pb::PreviewMove::default());
        assert_eq!(
            s8_refusal(&engine, &mac, preview, &new_id()).await,
            None,
            "preview_move needs no file"
        );

        // A file that is gone is an empty store: no approver either.
        std::fs::remove_file(paths.devices_file()).expect("remove");
        let body = Body::MoveInFinish(pb::MoveInFinish::default());
        assert_eq!(s8_refusal(&engine, &mac, body, &new_id()).await.as_deref(), Some(FROM_A_MAC));
    }
}
