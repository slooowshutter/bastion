//! Card E59 (the lead). The Codex conversation and process
//! (CONTRACTS-5.md section 5): the start of a process (the check of 5.10,
//! the names of the owner's servers, the command line of 5.1), the
//! handshake with the wait for the hub (5.2), a prompt (5.3), an interrupt
//! (5.4), a resume (5.5), the answers to the requests of the agent (5.8,
//! 9.2), the stop at a server that starts against the rule (5.8 rule 5),
//! the waits of section 20, the action of each failed start (18.6), and the
//! side processes of 5.9 that the start, the limit probe (12.3) and the
//! model list (11.1) share.
//!
//! The session manager (`chats.rs`) calls these at its moments, as it does
//! for Claude: the start of a process, each line of the agent after
//! `record`, the delivery of a prompt, an interrupt, an answer of the
//! owner, the end of a turn and the end of a process. Every line goes
//! through `send_line`: journaled first, then written. The decoder (card
//! E51) makes every event; this file reads a line only for what the
//! conversation needs: the answers to its own requests, the requests of
//! the agent, and the start notifications of the MCP servers.
//!
//! **Every flag and variable of the process** is built here from the
//! entry, the account, the engine and the workspace, never from a project
//! file: `wire::chat_args_with_tools` (cards E53, E417) with the names of
//! `config/read`, the built-in tools that are off for the chat
//! (`Engine::tool_start_of`, CONTRACTS-4.md 10.5) and the profile of
//! `codex_profile::sandbox_profile` (card E62), and
//! `agent_check::chat_env` for the environment (the one rule of
//! `agent_env`, card E61).
//!
//! Card E61: a start runs in two parts, `codex_prepare` beside the lock of
//! the chat (the check of 5.10, the side process, the profile) and
//! `codex_spawn` under it, right before the program runs (the check of
//! 5.10 again); a change of account copies the session file (13.2,
//! `accounts.rs`).

use std::collections::{HashMap, HashSet};
use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use bastion_agent::codex::process::{Side, SideError, approval_kind};
use bastion_agent::codex::side::{self as codex_side, CodexModel};
use bastion_agent::codex::wire::{self, ArgsError, ChatArgs, Input};
use bastion_agent::rpc::{self, Shape};
use bastion_agent::tools::{ChiefTool, Family};
use bastion_core::EngineError;
use bastion_core::limits::{ATTACHMENT_IMAGE_MAX_BYTES, MODEL_LIST_FRESH, MODEL_LIST_MAX};
use bastion_protocol::pb;
use bastion_protocol::pb::prompt_block::Block;
use serde_json::{Value, json};
use tokio::sync::{Mutex as AsyncMutex, watch};

use super::nested::NestedRepos;
use super::start::HUB;
use super::{Chat, Failed, IMAGE_TYPES, Program, Recorded, State, attachment_file, engine_settings, hub_tool};
use crate::agent_check::{chat_env, engine_env, find_program};
use crate::engine::{Engine, workspace_env, workspace_folder};

/// The notice of 5.8 rule 6, with the first process of a chat.
const SERVERS_OFF: &str = "Your own MCP servers, apps and plugins of Codex are off in a Bastion chat. The tools of Bastion are on.";

/// 5.8 rule 3.
const SERVERS_UNREAD: &str = "Bastion could not read the MCP servers of Codex.";

/// 5.8 rule 2.
const HUB_NAME_TAKEN: &str =
    "An MCP server of your Codex config is named bastion. Bastion needs that name. Rename it in the config of Codex.";

/// 5.2 step 4 and 6.2: the hub did not get ready in time.
const HUB_NOT_READY: &str = "The tools of Bastion did not start in this chat.";

/// What the session manager keeps of the conversation of one Codex chat.
#[derive(Default)]
pub(crate) struct CodexState {
    /// The conversation of the process of now.
    run: Option<Conversation>,
    /// Processes stopped in a row for a server that started against the
    /// rule (5.8 rule 5). A turn that ends on a live process, and
    /// `retry_chat`, count from 0 again.
    pub(super) server_stops: u32,
    /// The process that ends was stopped for such a server the first time:
    /// it starts once more, with the names read again. A stop of the owner
    /// takes it back (E61 round 2, item 1).
    pub(super) restart: bool,
    /// The repositories inside the workspace at the start of the open turn
    /// (5.7 rule 8). `None`: no turn, or a project with no git.
    nested: Option<NestedRepos>,
}

impl CodexState {
    /// The answer to the `turn/start` of the open turn came: a steer can
    /// name the native turn (CONTRACTS-3.md 18.3).
    pub(super) fn turn_known(&self) -> bool {
        self.run.as_ref().is_some_and(|conversation| !conversation.native_turn.is_empty())
    }

    /// A `turn/steer` waits for its answer (18.6 rule 2).
    pub(super) fn steering(&self) -> bool {
        self.run.as_ref().is_some_and(|conversation| !conversation.steering.is_empty())
    }

    /// A `turn/steer` of this prompt waits for its answer (18.4 rule 4).
    pub(crate) fn in_flight(&self, prompt_id: &str) -> bool {
        self.run
            .as_ref()
            .is_some_and(|conversation| conversation.steering.values().any(|steered| steered == prompt_id))
    }
}

/// The conversation of one process: what the engine asked and what the
/// agent said that the session manager needs.
struct Conversation {
    generation: u64,
    /// The name of the agent entry, for the notices (3.4: never a path).
    name: String,
    agent_id: String,
    next_id: u64,
    /// The host requests with no answer yet, by `rpc::id_text` of their
    /// `id`: the method and when it was written (4.3 rule 3).
    open: HashMap<String, (&'static str, Instant)>,
    /// The answer to step 3 of 5.2 came: the wait for the hub runs.
    threaded: bool,
    /// The start notification of the hub since the start of the process
    /// (5.2 step 4): true `ready`, false `failed`.
    hub: Option<bool>,
    thread_id: String,
    /// `turn.id` of the answer to the `turn/start` of the open turn.
    native_turn: String,
    /// `interrupt_chat` came before that answer (5.4).
    interrupt_pending: bool,
    /// The `turn/steer` requests with no answer yet, by `rpc::id_text` of
    /// their `id`: the prompt of each, in flight (CONTRACTS-3.md 18.5 rule 2).
    steering: HashMap<String, String>,
    /// The project's own config was allowed for this process (5.10): a
    /// server that starts is a warning, not a stop (5.8).
    allowed_config: bool,
    /// Those servers, each named once for each process.
    warned: HashSet<String>,
    /// The engine stopped this process for a server that started against
    /// the rule (5.8 rule 5).
    server_stopped: bool,
    /// The approval mode of the agent at the start of this process
    /// (CONTRACTS-12.md 9.6): the `approvalPolicy` of its thread, and
    /// whether the owner's own servers are off (`ASK` only).
    mode: pb::ApprovalMode,
    /// The servers that the owner turned off in Bastion at that start
    /// (9.4): in `AUTO`, rule 5 of 5.8 still holds for these names.
    bastion_off: Vec<String>,
}

/// A start of a Codex process, made beside the lock (`codex_prepare`): its
/// process, and the servers turned off in Bastion that it was made with (9.4).
pub(crate) struct CodexPrep {
    program: Program,
    bastion_off: Vec<String>,
}

/// The `input` of `turn/start` and `turn/steer` from `codex_parts`.
fn codex_input(parts: &[(Option<String>, String)]) -> Vec<Input<'_>> {
    parts
        .iter()
        .map(|(absolute, text)| match absolute {
            None => Input::Text(text),
            Some(absolute) if !absolute.is_empty() => Input::Picture { absolute, relative: text },
            Some(_) => Input::File { relative: text },
        })
        .collect()
}

/// Why a handshake failed (5.2).
enum Cause {
    /// No answer, or no end, in this wait.
    NoAnswer(Duration),
    /// An error answer to `initialize`, `thread/start` or `thread/resume`.
    Refused { message: String, resume: bool },
    /// The process ended before the handshake was done.
    Ended,
}

/// What a side process of Codex is asked (5.9). Callers of the same ask
/// for the same agent and account share one process.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub(crate) enum Ask {
    /// `config/read`: the names of the owner's MCP servers (5.8 rule 2).
    McpNames,
    /// `account/rateLimits/read`: the limit probe (12.3).
    Limits,
    /// `model/list` with its pages (11.1): `{"pages":[<result>…],"cut":<bool>}`.
    Models,
}

type Shared = watch::Receiver<Option<Result<Value, String>>>;

/// An entry of the registry and an account.
type AgentAccount = (String, String);

/// A model list, when it was read, and whether it is cut.
type KeptModels = (Instant, Vec<CodexModel>, bool);

/// The entry of a side ask that runs (`Sides::running`), taken out when its
/// leader ends, also by a panic or a drop of its future: else every later
/// ask of the same kind would join a sender that is gone.
struct Running<'a> {
    sides: &'a Sides,
    key: (String, String, Ask),
    /// The receiver of this leader: a newer entry of the same key stays.
    receiver: Shared,
}

impl Drop for Running<'_> {
    fn drop(&mut self) {
        match self.sides.running.lock() {
            Ok(mut running) => {
                if running.get(&self.key).is_some_and(|kept| kept.same_channel(&self.receiver)) {
                    running.remove(&self.key);
                }
            }
            Err(_) => tracing::error!("the side processes: their lock is poisoned"),
        }
    }
}

/// The side processes of the engine (5.9): one at a time for an agent and
/// an account, the answer of a running one shared, and the model lists
/// kept for `MODEL_LIST_FRESH`.
#[derive(Default)]
pub(crate) struct Sides {
    lines: Mutex<HashMap<AgentAccount, Arc<AsyncMutex<()>>>>,
    running: Mutex<HashMap<(String, String, Ask), Shared>>,
    models: Mutex<HashMap<AgentAccount, KeptModels>>,
}

/// The program of an agent (3.4), by E57's `agent_check::find_program`:
/// `agent_paths.<agent_id>` of `state/settings.json`, for `claude` also its
/// `claude_path`, else the first `command[0]` in the `PATH` of the engine.
/// A settings file that cannot be read, or that is no JSON, counts as none
/// (`engine_settings`). Blocking: an async caller runs it in
/// `spawn_blocking` (`Engine::agent_program`).
pub(crate) fn program_of(paths: &bastion_core::Paths, agent: &pb::Agent) -> Option<PathBuf> {
    let command0 = agent.command.first().map_or("", String::as_str);
    find_program(
        &agent.agent_id,
        command0,
        engine_settings(paths).as_ref(),
        std::env::var_os("PATH").as_deref(),
    )
}

/// The provider of an entry (17.2). Empty: none.
fn provider_of(agent: &pb::Agent) -> &str {
    agent.model_provider.as_ref().map_or("", |provider| provider.provider.as_str())
}

/// The arguments of `wire::chat_args` with the filesystem table of the
/// sandbox profile of the engine (`sandbox_profile`, card E62) in the place
/// of the table that `chat_args` wrote from an empty list: the wire writes
/// every flag, the profile is the one that card E62 built and checked.
/// `None` when the three flags are not where `chat_args` puts them.
fn with_profile(mut args: Vec<String>, profile: &[String; 3]) -> Option<Vec<String>> {
    let at = args.iter().position(|arg| arg.starts_with("permissions.bastion.filesystem="))?;
    let flag = |index: usize| args.get(index).map(String::as_str);
    let shape = [flag(at.checked_sub(1)?), flag(at + 1), flag(at + 2), flag(at + 3), flag(at + 4)];
    if shape
        != [
            Some("-c"),
            Some("-c"),
            Some(profile[1].as_str()),
            Some("-c"),
            Some(profile[2].as_str()),
        ]
    {
        return None;
    }
    args[at] = profile[0].clone();
    Some(args)
}

/// The line that answers an approval of Codex (9.2), made before its note
/// so that an answer that cannot be made writes nothing: one of the
/// answers of `wire::approval_answer` for the kind of the request, with
/// its JSON `id`. `INVALID_ARGUMENT` for a decision that Codex does not
/// take (`ALLOW_SESSION`, …).
pub(super) fn codex_answer_line(request: &Value, decision: pb::ApprovalOption) -> Result<Vec<u8>, EngineError> {
    let kind = approval_kind(request).ok_or_else(|| EngineError::internal("an approval of Codex", "its request is not an approval"))?;
    let id = request.get("id").cloned().unwrap_or(Value::Null);
    wire::approval_answer(&id, kind, decision)
        .ok_or_else(|| EngineError::invalid("an approval of Codex is answered with ALLOW_ONCE, DENY or DENY_AND_STOP"))
}

/// The text of a notice at a failed start (5.2), and its action.
fn failed_start_notice(name: &str, account: &str, cause: &Cause, logged_out: bool) -> (String, &'static str) {
    if logged_out {
        return (format!("{name} is not logged in on account {account}."), "login");
    }
    match cause {
        Cause::Refused { resume: true, .. } => (format!("{name} could not find the session of this chat."), "new_session"),
        Cause::Refused { message, .. } => (format!("{name} did not start: {message}. The prompt waits in the queue."), "retry"),
        Cause::NoAnswer(wait) => (
            format!(
                "{name} did not answer the start request in {} seconds. It was stopped. The prompt waits in the queue.",
                wait.as_secs()
            ),
            "retry",
        ),
        Cause::Ended => (
            format!("{name} ended before it answered the start request. The log of the engine has what it printed."),
            "retry",
        ),
    }
}

/// True when a turn that failed on `model` is to be told "not a model of
/// this account" (5.6): the model is set, and the list of the account,
/// whole or cut, does not hold it. A cut list holds no proof: no notice.
fn not_a_listed_model(model: &str, models: &[CodexModel], cut: bool) -> bool {
    !model.is_empty() && !cut && !models.iter().any(|listed| listed.id == model)
}

impl Engine {
    /// The program of an agent (3.4, `program_of`), off the runtime.
    pub(crate) async fn agent_program(&self, agent: &pb::Agent) -> Result<Option<PathBuf>, EngineError> {
        let (paths, entry) = (self.paths().clone(), agent.clone());
        tokio::task::spawn_blocking(move || program_of(&paths, &entry))
            .await
            .map_err(|error| EngineError::internal("the program of the agent", error))
    }

    /// What the start of a Codex process does before its program runs,
    /// with no lock of the chat (5.10, 5.8, 5.7, 5.1): the check of the
    /// project's own config (no program of the agent runs before it, not
    /// even a side process), the program of 3.4, the names of the owner's
    /// servers by `config/read` in a side process (5.8 rule 2: read again
    /// at each start, never kept), the sandbox profile, the command line
    /// and the environment (`agent_check::chat_env`: the one rule of the
    /// variables, with `CODEX_HOME` of the account, 13.1). Each failure is
    /// a notice with its action (18.6).
    ///
    /// The side process runs in `<root>/state/probe/` with no variable of
    /// the workspace, and other chats of the account can share it (5.9): a
    /// stop of the owner does not kill it, it never writes into the
    /// worktree, and it ends at its answer or at `PROBE_WAIT`. A start that
    /// a stop took back before it starts none (`start_holds`).
    pub(super) async fn codex_prepare(&self, chat: &Chat, token: u64, agent: &pb::Agent, account: &str) -> Result<CodexPrep, Failed> {
        let workspace = self.workspace(&chat.workspace_id).map_err(Failed::retry)?;
        self.not_archived(&workspace).map_err(Failed::retry)?;
        let project = self.project(&workspace.project_id).map_err(Failed::retry)?;
        let folder = workspace_folder(self.paths(), &project, &workspace);
        // 5.10: no program of the agent runs before this, not even a side process.
        self.config_allowed(&workspace, &project, pb::AgentKind::Codex, &agent.name).await?;
        let program = self
            .agent_program(agent)
            .await
            .map_err(Failed::retry)?
            .ok_or_else(|| Failed::new(format!("{} is not installed on this host.", agent.name), "install"))?;
        if !self.start_holds(chat, &*chat.state.lock().await, token)? {
            return Err(Failed::stopped());
        }
        let (names, default_summary) = match self.side_ask(agent, account, Ask::McpNames).await {
            Ok(result) => codex_side::parse_mcp_names(&result).map(|names| {
                let config = &result["config"];
                let default_summary = agent.agent_id == "codex"
                    && agent.model_provider.is_none()
                    && (config["model_provider"].is_null() || config["model_provider"] == "openai")
                    && config["model_reasoning_summary"].is_null();
                (names, default_summary)
            }),
            Err(cause) => {
                tracing::warn!(chat = %chat.chat_id, %cause, "the names of the MCP servers of Codex could not be read");
                None
            }
        }
        .ok_or_else(|| Failed::new(SERVERS_UNREAD, "retry"))?;
        let tools = self.tools().map_err(Failed::retry)?;
        let profile = crate::codex_profile::sandbox_profile(tools, &self.project_env(&project).map_err(Failed::retry)?, &folder, &project)
            .await
            .map_err(|error| match error.code {
                // A folder with `*`, `?`, `[` or `]`: something on the host
                // that the app cannot change (5.7 rule 2, 18.6).
                pb::ErrorCode::FailedPrecondition => Failed::new(format!("The agent did not start: {}.", error.message), "fix_on_host"),
                _ => Failed::retry(error),
            })?;
        let tool = hub_tool().to_string_lossy().into_owned();
        let root = self.paths().root().to_string_lossy().into_owned();
        // CONTRACTS-4.md 10.5: the built-in tools that are off for the chat,
        // and the digest of 10.6 of what they give this process.
        let facts = self
            .tool_facts(&chat.chat_id, &chat.workspace_id, &agent.agent_id)
            .map_err(Failed::retry)?;
        let tools = self.tool_start_with(&facts, &agent.agent_id).await.map_err(Failed::retry)?;
        self.pause_point("codex:tools").await;
        // CONTRACTS-12.md 9.6: every server of the owner is off in `ASK`; in
        // `AUTO` only those turned off in Bastion (9.4), in the same form,
        // so a name that a flag cannot hold refuses the start in both. In
        // `AUTO` a server of his named `bastion` would still merge with the
        // hub entry, so that name refuses it too. The mode is the one of the
        // digest.
        let mode = tools.mode;
        if mode.is_automatic() && names.iter().any(|name| name == HUB) {
            return Err(Failed::new(HUB_NAME_TAKEN, "fix_on_host"));
        }
        let mut rest: Vec<String> = agent.command.iter().skip(1).cloned().collect();
        if mode == pb::ApprovalMode::ApproveAll {
            // Only Bastion's hub enforces the host's tool states and checks the caller.
            rest.extend(["-c".into(), format!(r#"mcp_servers.{HUB}.default_tools_approval_mode="approve""#)]);
        }
        if let Some(thread) = self.thread_spec(&project, Some(Family::Codex)) {
            if mode == pb::ApprovalMode::Auto {
                // With "never", Codex would reject the call before Bastion
                // could show the archive preview and ask for Allow once.
                let archive = ChiefTool::ArchiveWorkspace.name();
                rest.extend(["-c".into(), format!(r#"mcp_servers.{HUB}.tools.{archive}.approval_mode="approve""#)]);
            }
            rest.extend(thread.args);
        }
        let owner_servers = tools.servers_off(&names);
        let args = wire::chat_args_with_tools(
            &ChatArgs {
                rest: &rest,
                owner_servers: &owner_servers,
                tool: &tool,
                root: &root,
                chat_id: &chat.chat_id,
                profile: &[],
                model_provider: provider_of(agent),
            },
            &tools.disallowed,
        )
        .map_err(|error| match error {
            ArgsError::HubName => Failed::new(HUB_NAME_TAKEN, "fix_on_host"),
            ArgsError::ServerName(name) => Failed::new(
                format!("The MCP server {name} of Codex has a name that Bastion cannot turn off. Rename it in the config of Codex."),
                "retry",
            ),
        })?;
        let mut args = with_profile(args, &profile).ok_or_else(|| {
            tracing::error!(chat = %chat.chat_id, "the sandbox flags are not where the wire wrote them");
            Failed::new(
                "The agent did not start: its command line could not be made. The log of the engine has the cause.",
                "retry",
            )
        })?;
        if default_summary {
            let place = folder.clone();
            let home = self.inner.options.home.clone();
            let above = project.kind == pb::ProjectKind::Folder;
            if project.chief
                || crate::helpers::blocking(move || Ok(super::project_config::codex_summary_unset(&place, &home, above)))
                    .await
                    .map_err(Failed::retry)?
            {
                // Keep the tool and sandbox flags together at the end of the command.
                let after_server = rest.len() + 1;
                args.splice(
                    after_server..after_server,
                    ["-c".to_owned(), r#"model_reasoning_summary="auto""#.to_owned()],
                );
            }
        }
        let login = self.login_of(&project.organization_id).map_err(Failed::retry)?;
        let place = workspace_env(self.paths(), &project, &workspace, &login);
        let env = chat_env(&engine_env(), agent, &self.inner.options.home, account, &place, &[]);
        let mut argv = vec![program.to_string_lossy().into_owned()];
        argv.extend(args);
        Ok(CodexPrep {
            program: Program {
                agent: agent.clone(),
                argv,
                cwd: folder,
                env,
                digest: tools.digest(),
                mode,
            },
            bastion_off: tools.bastion_off().cloned().collect(),
        })
    }

    /// The start of a prepared Codex process, under the lock of the chat,
    /// right before its program runs (5.2 step 1): the check of 5.10 again
    /// with the files of now (a place that turned not plain since the first
    /// check refuses the start), the stop of the owner once more (it counts
    /// `Chat::stops` before it waits for this lock, item 9), then the
    /// process with exactly the environment of `codex_prepare`, its note
    /// `process`, the line of 5.8 rule 6 with the first process of the
    /// chat, and `initialize`. The answer comes to `codex_frame`.
    pub(super) async fn codex_spawn(&self, chat: &Arc<Chat>, st: &mut State, prep: CodexPrep, token: u64) -> Result<(), Failed> {
        let CodexPrep { program, bastion_off } = prep;
        let workspace = self.workspace(&chat.workspace_id).map_err(Failed::retry)?;
        let project = self.project(&workspace.project_id).map_err(Failed::retry)?;
        let agent = &program.agent;
        let allowed = self.config_allowed(&workspace, &project, pb::AgentKind::Codex, &agent.name).await?;
        self.pause_point("codex:spawn").await;
        if !self.start_holds(chat, st, token)? {
            return Err(Failed::stopped());
        }
        let (generation, first) = self.run_program(chat, st, &program, String::new()).await?;
        let mode = program.mode;
        // The line of 5.8 rule 6 says that his servers are off: `ASK` only.
        if first && !mode.is_automatic() {
            self.notice(chat, st, pb::NoticeLevel::Info, SERVERS_OFF);
        }
        st.codex.run = Some(Conversation {
            generation,
            name: agent.name.clone(),
            agent_id: agent.agent_id.clone(),
            next_id: 1,
            open: HashMap::new(),
            threaded: false,
            hub: None,
            thread_id: String::new(),
            native_turn: String::new(),
            interrupt_pending: false,
            steering: HashMap::new(),
            allowed_config: allowed,
            warned: HashSet::new(),
            server_stopped: false,
            mode,
            bastion_off,
        });
        tokio::spawn(self.clone().codex_init_timer(chat.clone(), generation));
        if let Err(error) = self
            .codex_send(chat, st, "initialize", |id| wire::initialize(id, bastion_core::BUILD))
            .await
        {
            self.begin_stop(chat, st, "stopped");
            return Err(Failed::retry(error));
        }
        Ok(())
    }

    /// Writes a host request with the next ID of the process (4.3 rule 3),
    /// and keeps it open until its answer. The answer is its ID.
    async fn codex_send(
        &self,
        chat: &Chat,
        st: &mut State,
        method: &'static str,
        line: impl FnOnce(u64) -> Vec<u8>,
    ) -> Result<u64, EngineError> {
        let id = Self::codex_request_id(st, method)?;
        self.send_line(chat, st, &line(id), None).await?;
        Ok(id)
    }

    fn codex_request_id(st: &mut State, method: &'static str) -> Result<u64, EngineError> {
        let conversation = st
            .codex
            .run
            .as_mut()
            .ok_or_else(|| EngineError::internal("the Codex conversation", "it has no process"))?;
        let id = conversation.next_id;
        conversation.next_id += 1;
        conversation.open.insert(id.to_string(), (method, Instant::now()));
        Ok(id)
    }

    /// One line of the agent, after `record`: the answers to the host
    /// requests (5.2 to 5.5), the requests of the agent (5.8, 9.2) and the
    /// start notifications of the MCP servers (5.2 step 4, 5.8 rule 5).
    /// Nothing is written to a process that is being stopped.
    pub(super) async fn codex_frame(&self, chat: &Arc<Chat>, st: &mut State, recorded: &Recorded) {
        let Some(message) = recorded.frame.as_ref() else {
            return;
        };
        match rpc::shape(message) {
            Shape::Result { id } => {
                let id = rpc::id_text(id);
                let result = message.get("result").cloned().unwrap_or(Value::Null);
                self.codex_answered(chat, st, &id, Ok(result)).await;
            }
            Shape::Error { id, message: text, .. } => {
                let (id, text) = (rpc::id_text(id), text.to_string());
                self.codex_answered(chat, st, &id, Err(text)).await;
            }
            Shape::Request { id, .. } => {
                let id = id.clone();
                self.codex_agent_request(chat, st, &id, message, recorded.approval).await;
            }
            Shape::Notification {
                method: "mcpServer/startupStatus/updated",
            } => {
                let params = message.get("params").cloned().unwrap_or(Value::Null);
                self.codex_server(chat, st, &params).await;
            }
            _ => {}
        }
    }

    /// The answer to a host request. An answer to no open request changes
    /// nothing (the decoder made its `raw`).
    async fn codex_answered(&self, chat: &Arc<Chat>, st: &mut State, id: &str, answer: Result<Value, String>) {
        let Some(conversation) = st.codex.run.as_mut() else { return };
        let Some((method, _)) = conversation.open.remove(id) else { return };
        if st.process.is_none() {
            return;
        }
        match (method, answer) {
            ("initialize", Ok(_)) => {
                // Step 2, then step 3 (5.2): a thread of its own, or the session of the chat (5.5).
                let resume = !st.row.native_session_id.is_empty() && !st.holds_old_session();
                let written = async {
                    self.send_line(chat, st, &wire::initialized(), None).await?;
                    let workspace_id = st.row.workspace_id.clone();
                    let (cwd, instruction) = self.store_blocking(move |engine| engine.codex_place(&workspace_id)).await?;
                    let mode = st
                        .codex
                        .run
                        .as_ref()
                        .map_or(pb::ApprovalMode::Ask, |conversation| conversation.mode);
                    let id = Self::codex_request_id(st, if resume { "thread/resume" } else { "thread/start" })?;
                    let frame = |text: &str| match resume {
                        true => wire::thread_resume_with_mode(id, &st.row.native_session_id, &cwd, &st.row.model, text, mode),
                        false => wire::thread_start_with_mode(id, &cwd, &st.row.model, text, mode),
                    };
                    let record = instruction.with_project.as_ref().map(|_| frame(&instruction.base));
                    let line = frame(&instruction.live());
                    self.send_line(chat, st, &line, record.as_deref()).await
                };
                if let Err(error) = written.await {
                    tracing::error!(%error, chat = %chat.chat_id, "the handshake of Codex could not go on");
                    self.notice_with(
                        chat,
                        st,
                        pb::NoticeLevel::Error,
                        "The agent did not start: its handshake could not be written. The log of the engine has the cause.",
                        "retry",
                        "",
                    );
                    self.begin_stop(chat, st, "stopped");
                } else if let Some(run) = st.run.as_mut() {
                    run.model = st.row.model.clone();
                }
            }
            ("thread/start" | "thread/resume", Ok(result)) => {
                let thread = result["thread"]["id"].as_str().unwrap_or_default().to_string();
                let Some(conversation) = st.codex.run.as_mut() else { return };
                conversation.thread_id = match thread.is_empty() {
                    true => st.row.native_session_id.clone(),
                    false => thread,
                };
                conversation.threaded = true;
                // A `ready` or a `failed` since the start of the process counts (5.2 step 4).
                match conversation.hub {
                    Some(_) => self.process_ready(chat, st).await,
                    None => {
                        let generation = conversation.generation;
                        tokio::spawn(self.clone().codex_hub_timer(chat.clone(), generation));
                    }
                }
            }
            ("initialize" | "thread/start" | "thread/resume", Err(message)) => {
                let cause = Cause::Refused {
                    message,
                    resume: method == "thread/resume",
                };
                self.codex_start_failed(chat, st, cause);
            }
            ("turn/start", Ok(result)) => {
                let native = result["turn"]["id"].as_str().unwrap_or_default().to_string();
                let Some(conversation) = st.codex.run.as_mut() else { return };
                conversation.native_turn = native;
                // 5.4: the interrupt that waited for this answer.
                if std::mem::take(&mut conversation.interrupt_pending)
                    && let Err(error) = self.codex_interrupt_now(chat, st).await
                {
                    tracing::warn!(%error, chat = %chat.chat_id, "the interrupt of a Codex turn could not be written");
                }
            }
            ("turn/steer", answer) => self.codex_steer_answered(chat, st, id, answer).await,
            // An error answer to `turn/start` ends the turn in the decoder
            // (6.3); an interrupt that waited for it has nothing to stop.
            ("turn/start", Err(_)) => {
                if let Some(conversation) = st.codex.run.as_mut() {
                    conversation.interrupt_pending = false;
                }
            }
            _ => {}
        }
    }

    /// The folder of the workspace and the start instruction (section 15),
    /// for `thread/start` and `thread/resume`.
    fn codex_place(&self, workspace_id: &str) -> Result<(String, super::project_prompt::StartInstructions), EngineError> {
        let workspace = self.workspace(workspace_id)?;
        self.not_archived(&workspace)?;
        let project = self.project(&workspace.project_id)?;
        let folder = workspace_folder(self.paths(), &project, &workspace);
        Ok((
            folder.to_string_lossy().into_owned(),
            self.start_instructions(&project, &workspace, Some(bastion_agent::tools::Family::Codex))?,
        ))
    }

    /// A request of the agent (5.8). An approval of an open turn waits for
    /// the owner (9.1 rule 1: no time limit). An approval that the decoder
    /// did not take (no open turn: a `raw` event) is declined at once, and
    /// every other request gets the error `-32601`: the agent never waits
    /// for ever.
    async fn codex_agent_request(&self, chat: &Arc<Chat>, st: &mut State, id: &Value, request: &Value, pending: bool) {
        if st.process.is_none() {
            return;
        }
        let line = match approval_kind(request) {
            Some(_) if pending => return,
            Some(kind) => wire::approval_answer(id, kind, pb::ApprovalOption::Deny),
            None => Some(wire::not_supported(id)),
        };
        let Some(line) = line else { return };
        if let Err(error) = self.send_line(chat, st, &line, None).await {
            tracing::warn!(%error, chat = %chat.chat_id, "a request of Codex could not be answered");
        }
    }

    /// `mcpServer/startupStatus/updated` (5.2 step 4, 5.8 rule 5). The hub:
    /// `ready` or `failed` ends the wait (the decoder writes the notice of
    /// `failed`). Another server: with an allowed project config a warning,
    /// once for each server; else the process stops at once, and starts one
    /// more time; the second time in a row the notice says it, with `retry`.
    async fn codex_server(&self, chat: &Arc<Chat>, st: &mut State, params: &Value) {
        if st.process.is_none() {
            return;
        }
        let Some(conversation) = st.codex.run.as_mut() else { return };
        let name = params["name"].as_str().unwrap_or_default().to_string();
        if name == HUB {
            let ready = match params["status"].as_str() {
                Some("ready") => true,
                Some("failed") => false,
                _ => return,
            };
            if conversation.hub.is_none() {
                conversation.hub = Some(ready);
                if conversation.threaded {
                    self.process_ready(chat, st).await;
                }
            }
            return;
        }
        // CONTRACTS-12.md 9.6: in `AUTO` the owner's own servers are on,
        // so one that starts is expected; one that he turned off in Bastion
        // (9.4) falls under rule 5 as in `ASK`.
        let off_in_bastion = conversation.bastion_off.contains(&name);
        if conversation.mode.is_automatic() && !off_in_bastion {
            return;
        }
        // 5.10: an allowed project config makes a server that starts a
        // warning, but never one turned off in Bastion (card E1203d): a file
        // of the project must not turn on again what the owner turned off.
        if conversation.allowed_config && !off_in_bastion {
            if conversation.warned.insert(name.clone()) {
                let text = format!("The MCP server {name} of the project's Codex config started in this chat.");
                self.notice(chat, st, pb::NoticeLevel::Warning, &text);
            }
            return;
        }
        let agent_name = conversation.name.clone();
        conversation.server_stopped = true;
        st.codex.server_stops += 1;
        if st.codex.server_stops >= 2 {
            let text = format!("The MCP server {name} of {agent_name} starts in this chat, and Bastion cannot turn it off.");
            self.notice_with(chat, st, pb::NoticeLevel::Error, &text, "retry", "");
        } else {
            tracing::warn!(chat = %chat.chat_id, server = %name, "an MCP server of the owner started in a Codex chat: the process is stopped and starts once more");
            st.codex.restart = true;
        }
        self.begin_stop(chat, st, "stopped");
    }

    /// A start failed (5.2): the process is stopped, the prompt stays
    /// `ACCEPTED`, and the notice comes after the login check of 3.5 for
    /// the account, which runs beside the lock of the chat.
    fn codex_start_failed(&self, chat: &Arc<Chat>, st: &mut State, cause: Cause) {
        let Some(conversation) = st.codex.run.as_ref() else { return };
        let (name, agent_id, account) = (conversation.name.clone(), conversation.agent_id.clone(), st.row.account.clone());
        self.begin_stop(chat, st, "stopped");
        let (engine, chat) = (self.clone(), chat.clone());
        tokio::spawn(async move {
            let logged_out = engine.logged_out(&agent_id, &account).await;
            let (text, action) = failed_start_notice(&name, &account, &cause, logged_out);
            let mut st = chat.state.lock().await;
            engine.notice_with(&chat, &mut st, pb::NoticeLevel::Error, &text, action, "");
            engine.publish_chat(&mut st);
        });
    }

    /// The login check of 3.5 (`check_agent`: a status that is kept
    /// counts). In a task of its own: a check that fails in any way leaves
    /// the notice with the message of the agent, and its cause in the log.
    async fn logged_out(&self, agent_id: &str, account: &str) -> bool {
        let engine = self.clone();
        let check = pb::CheckAgent {
            agent_id: agent_id.to_string(),
            account: account.to_string(),
        };
        match tokio::spawn(async move { engine.check_agent(check).await }).await {
            Ok(Ok(status)) => status.login() == pb::AgentLogin::LoggedOut,
            Ok(Err(error)) => {
                tracing::warn!(%error, agent_id, "the login check after a failed start");
                false
            }
            Err(error) => {
                tracing::warn!(%error, agent_id, "the login check after a failed start did not end");
                false
            }
        }
    }

    /// The waits of a handshake (5.2): each request of step 1 or 3 has
    /// `AGENT_INIT_WAIT` for its answer, and steps 1 to 3 have
    /// `AGENT_INIT_MAX` from the start. Step 4 has its own wait.
    async fn codex_init_timer(self, chat: Arc<Chat>, generation: u64) {
        let waits = self.agent_waits();
        let started = Instant::now();
        loop {
            let next = {
                let mut st = chat.state.lock().await;
                let Some(conversation) = st.codex.run.as_ref().filter(|c| c.generation == generation && !c.threaded) else {
                    return;
                };
                if st.process.is_none() {
                    return;
                }
                let now = Instant::now();
                let oldest = conversation
                    .open
                    .values()
                    .filter(|(method, _)| matches!(*method, "initialize" | "thread/start" | "thread/resume"))
                    .map(|(_, since)| *since)
                    .min();
                if now.duration_since(started) >= waits.init_max {
                    self.codex_start_failed(&chat, &mut st, Cause::NoAnswer(waits.init_max));
                    return;
                }
                if let Some(since) = oldest
                    && now.duration_since(since) >= waits.init
                {
                    self.codex_start_failed(&chat, &mut st, Cause::NoAnswer(waits.init));
                    return;
                }
                let to_max = waits.init_max.saturating_sub(now.duration_since(started));
                let to_request = oldest.map_or(waits.init, |since| waits.init.saturating_sub(now.duration_since(since)));
                to_max.min(to_request)
            };
            tokio::time::sleep(next.max(Duration::from_millis(10))).await;
        }
    }

    /// Step 4 of 5.2: no start notification of the hub in
    /// `HUB_READY_WAIT`. The chat goes on with no hub, and a notice with
    /// `retry`.
    async fn codex_hub_timer(self, chat: Arc<Chat>, generation: u64) {
        tokio::time::sleep(self.agent_waits().hub_ready).await;
        let mut st = chat.state.lock().await;
        let waiting = matches!(&st.codex.run, Some(c) if c.generation == generation && c.hub.is_none())
            && st.process.is_some()
            && st.run.as_ref().is_some_and(|run| !run.ready);
        if !waiting {
            return;
        }
        if let Some(conversation) = st.codex.run.as_mut() {
            conversation.hub = Some(false);
        }
        self.notice_with(&chat, &mut st, pb::NoticeLevel::Error, HUB_NOT_READY, "retry", "");
        self.process_ready(&chat, &mut st).await;
        self.publish_chat(&mut st);
    }

    /// After the handshake every host request has `AGENT_REQUEST_WAIT`
    /// (5.2): with no answer, the notice "<name> does not answer." with
    /// `retry`, and the process stops; a turn that was open ends by the
    /// note `exit`.
    fn codex_request_timer(&self, chat: &Arc<Chat>, generation: u64, id: u64) {
        let (engine, chat, wait, id) = (self.clone(), chat.clone(), self.agent_waits().request, id.to_string());
        tokio::spawn(async move {
            tokio::time::sleep(wait).await;
            let mut st = chat.state.lock().await;
            let name = match &st.codex.run {
                Some(c) if c.generation == generation && c.open.contains_key(&id) && st.process.is_some() => c.name.clone(),
                _ => return,
            };
            tracing::warn!(chat = %chat.chat_id, "Codex did not answer a request in time: it is stopped");
            engine.notice_with(
                &chat,
                &mut st,
                pb::NoticeLevel::Error,
                &format!("{name} does not answer."),
                "retry",
                "",
            );
            engine.begin_stop(&chat, &mut st, "stopped");
            engine.publish_chat(&mut st);
        });
    }

    /// Step 3 of a turn for Codex (5.3), after the note `turn` and its row:
    /// the two lists of 5.7 rule 8, then `turn/start` with the blocks of
    /// the prompt, and the model and the effort of the chat when they are
    /// set.
    pub(super) async fn codex_prompt(&self, chat: &Arc<Chat>, st: &mut State, blocks: &[pb::PromptBlock]) -> Result<(), EngineError> {
        st.codex.nested = self.nested_start(chat).await;
        let parts = self.codex_parts(chat, blocks)?;
        let input = codex_input(&parts);
        let conversation = st
            .codex
            .run
            .as_ref()
            .ok_or_else(|| EngineError::internal("the Codex conversation", "it has no process"))?;
        let (generation, thread) = (conversation.generation, conversation.thread_id.clone());
        let (model, effort) = (st.row.model.clone(), st.row.effort.clone());
        let id = self
            .codex_send(chat, st, "turn/start", |id| wire::turn_start(id, &thread, &input, &model, &effort))
            .await?;
        // A model set back to empty later stops this process (5.6).
        if let Some(run) = st.run.as_mut() {
            run.model = model;
        }
        self.codex_request_timer(chat, generation, id);
        Ok(())
    }

    /// `turn/steer` of an accepted prompt into the open turn
    /// (CONTRACTS-3.md 18.5 rule 2). The prompt stays in the queue, in
    /// flight, until the answer (`codex_steer_answered`).
    pub(super) async fn codex_steer(
        &self,
        chat: &Arc<Chat>,
        st: &mut State,
        prompt_id: &str,
        blocks: &[pb::PromptBlock],
    ) -> Result<(), EngineError> {
        let parts = self.codex_parts(chat, blocks)?;
        let input = codex_input(&parts);
        let conversation = st
            .codex
            .run
            .as_ref()
            .ok_or_else(|| EngineError::internal("the Codex conversation", "it has no process"))?;
        let (generation, thread, turn) = (
            conversation.generation,
            conversation.thread_id.clone(),
            conversation.native_turn.clone(),
        );
        let id = self
            .codex_send(chat, st, "turn/steer", |id| wire::turn_steer(id, &thread, &turn, &input))
            .await?;
        if let Some(conversation) = st.codex.run.as_mut() {
            conversation.steering.insert(id.to_string(), prompt_id.to_string());
        }
        self.codex_request_timer(chat, generation, id);
        Ok(())
    }

    /// The answer to a `turn/steer` (18.5 rule 2): a result steers the
    /// prompt (the note, the row, out of the queue); an error leaves it in
    /// the queue, with the cause in the log. Either way, what waited for it
    /// goes on (18.6 rule 2).
    async fn codex_steer_answered(&self, chat: &Arc<Chat>, st: &mut State, id: &str, answer: Result<Value, String>) {
        let Some(prompt_id) = st.codex.run.as_mut().and_then(|conversation| conversation.steering.remove(id)) else {
            return;
        };
        let row = st
            .queue
            .iter()
            .find(|queued| queued.row.prompt_id == prompt_id)
            .map(|queued| queued.row.clone());
        match (answer, row) {
            (Ok(_), Some(row)) => {
                let steered = tokio::task::block_in_place(|| self.prompt_blocks(chat, &row))
                    .and_then(|blocks| self.steered(chat, st, &prompt_id, &blocks));
                if let Err(error) = steered {
                    tracing::error!(%error, chat = %chat.chat_id, "a prompt that Codex took could not be noted");
                }
            }
            (Ok(_), None) => {}
            (Err(message), _) => {
                tracing::info!(chat = %chat.chat_id, %message, "Codex did not take a steered prompt: it waits in the queue");
            }
        }
        self.steer_released(chat, st).await;
    }

    /// The parts of the `input` of `turn/start` and `turn/steer` (5.3),
    /// owned: `Input` borrows them. A picture is a path, never its bytes.
    fn codex_parts(&self, chat: &Chat, blocks: &[pb::PromptBlock]) -> Result<Vec<(Option<String>, String)>, EngineError> {
        let workspace = self.workspace(&chat.workspace_id)?;
        let project = self.project(&workspace.project_id)?;
        let folder = super::attachment_root(self.paths(), &project, &workspace);
        Ok(tokio::task::block_in_place(|| {
            blocks
                .iter()
                .filter_map(|block| match &block.block {
                    Some(Block::Text(text)) => Some((None, text.clone())),
                    Some(Block::Attachment(attachment)) => {
                        let picture = IMAGE_TYPES
                            .contains(&attachment.media_type.as_str())
                            .then(|| attachment_file(&folder, &attachment.path))
                            .flatten()
                            .filter(|file| std::fs::metadata(file).is_ok_and(|meta| meta.len() <= ATTACHMENT_IMAGE_MAX_BYTES));
                        Some((
                            Some(picture.map(|file| file.to_string_lossy().into_owned()).unwrap_or_default()),
                            attachment.path.clone(),
                        ))
                    }
                    None => None,
                })
                .collect()
        }))
    }

    /// `interrupt_chat` with a turn that runs (5.4): `turn/interrupt` with
    /// the native turn, or as soon as the answer to `turn/start` comes.
    pub(super) async fn codex_interrupt(&self, chat: &Arc<Chat>, st: &mut State) -> Result<(), EngineError> {
        let Some(conversation) = st.codex.run.as_mut() else { return Ok(()) };
        if conversation.native_turn.is_empty() {
            conversation.interrupt_pending = true;
            return Ok(());
        }
        self.codex_interrupt_now(chat, st).await
    }

    async fn codex_interrupt_now(&self, chat: &Arc<Chat>, st: &mut State) -> Result<(), EngineError> {
        let Some(conversation) = st.codex.run.as_ref() else { return Ok(()) };
        let (generation, thread, turn) = (
            conversation.generation,
            conversation.thread_id.clone(),
            conversation.native_turn.clone(),
        );
        let id = self
            .codex_send(chat, st, "turn/interrupt", |id| wire::turn_interrupt(id, &thread, &turn))
            .await?;
        self.codex_request_timer(chat, generation, id);
        Ok(())
    }

    /// The answer of the owner to an approval of Codex (9.2), after its
    /// note: the `line` of `codex_answer_line`.
    pub(super) async fn codex_answer(&self, chat: &Arc<Chat>, st: &mut State, line: &[u8]) -> Result<(), EngineError> {
        self.send_line(chat, st, line, None).await
    }

    /// The end of a turn of a Codex chat (after the session manager's
    /// `end_turn`): the new repositories inside the workspace (5.7 rule 8);
    /// a turn that ended on a live process counts the stops of 5.8 rule 5
    /// from 0 again; and a turn that failed on a model that the account
    /// does not list gets the notice of 5.6.
    pub(super) async fn codex_turn_ended(&self, chat: &Arc<Chat>, st: &mut State, failed: bool) {
        if let Some(start) = st.codex.nested.take() {
            self.report_nested(chat, st, &start).await;
        }
        if st.process.is_some() {
            st.codex.server_stops = 0;
        }
        if let Some(conversation) = st.codex.run.as_mut() {
            conversation.native_turn.clear();
            conversation.interrupt_pending = false;
        }
        if failed && !st.row.model.is_empty() {
            self.codex_check_model(chat, st);
        }
    }

    /// The end of a process of a Codex chat (after its note `exit`): the
    /// lists of a turn that ended with it, the notice of a start that ended
    /// before its handshake was done, and the one start more of 5.8 rule 5.
    pub(super) async fn codex_exited(&self, chat: &Arc<Chat>, st: &mut State, stopped: bool, ready: bool) {
        if let Some(start) = st.codex.nested.take() {
            self.report_nested(chat, st, &start).await;
        }
        if !stopped && !ready && st.codex.run.is_some() {
            self.codex_start_failed(chat, st, Cause::Ended);
        }
        // A process that ended for another cause than a server of 5.8 rule
        // 5 (the restarted one too, with no turn): the count starts again,
        // so a later first start gets its one restart (E59 checker, 14).
        if st.codex.run.take().is_some_and(|run| !run.server_stopped) {
            st.codex.server_stops = 0;
        }
        // The one start more, with the names read again: beside the lock,
        // as every start of Codex. A stop of the owner took it back.
        if std::mem::take(&mut st.codex.restart) && !self.chats_stopping() && st.run.is_none() && !self.start_runs(chat, st) {
            self.begin_start(chat, st);
        }
    }

    /// 5.6: a turn of a Codex chat ended `FAILED` with a model set. Beside
    /// the lock: the list of the account (kept, or one side process), then
    /// the notice with `choose_model` when the model is not in it.
    fn codex_check_model(&self, chat: &Arc<Chat>, st: &State) {
        let (engine, chat, agent_id, account, model) = (
            self.clone(),
            chat.clone(),
            st.row.agent.clone(),
            st.row.account.clone(),
            st.row.model.clone(),
        );
        tokio::spawn(async move {
            let agent = match engine.store(|s| s.agent(&agent_id)) {
                Ok(Some(agent)) => agent,
                _ => return,
            };
            let (models, cut) = match engine.codex_models(&agent, &account).await {
                Ok(listed) => listed,
                Err(cause) => return tracing::info!(%cause, "the model list after a failed turn could not be read"),
            };
            if !not_a_listed_model(&model, &models, cut) {
                return;
            }
            let mut st = chat.state.lock().await;
            if st.row.model != model {
                return;
            }
            let text = format!("{model} is not a model of {} on this account.", agent.name);
            engine.notice_with(&chat, &mut st, pb::NoticeLevel::Error, &text, "choose_model", "");
            engine.publish_chat(&mut st);
        });
    }

    // ------------------------------------------------- the side processes

    /// The models of an entry for an account (11.1): the models of its
    /// model provider, or `model/list` of a side process with its pages,
    /// kept for `MODEL_LIST_FRESH`. `true`: the list is cut. For 5.6, and
    /// for `list_models` (card E60).
    pub(crate) async fn codex_models(&self, agent: &pb::Agent, account: &str) -> Result<(Vec<CodexModel>, bool), String> {
        if let Some(provider) = &agent.model_provider {
            let models = provider
                .models
                .iter()
                .enumerate()
                .map(|(index, name)| CodexModel {
                    id: name.clone(),
                    name: name.clone(),
                    is_default: index == 0,
                    efforts: Vec::new(),
                })
                .collect();
            return Ok((models, false));
        }
        let key = (agent.agent_id.clone(), account.to_string());
        let kept = self
            .chats()
            .sides
            .models
            .lock()
            .ok()
            .and_then(|kept| kept.get(&key).cloned())
            .filter(|(at, _, _)| at.elapsed() < MODEL_LIST_FRESH);
        if let Some((_, models, cut)) = kept {
            return Ok((models, cut));
        }
        let answer = self.side_ask(agent, account, Ask::Models).await?;
        let mut models = Vec::new();
        for page in answer["pages"].as_array().into_iter().flatten() {
            models.extend(codex_side::parse_models(page).models);
        }
        let cut = answer["cut"].as_bool().unwrap_or(false) || models.len() > MODEL_LIST_MAX;
        models.truncate(MODEL_LIST_MAX);
        if let Ok(mut kept) = self.chats().sides.models.lock() {
            kept.insert(key, (Instant::now(), models.clone(), cut));
        }
        Ok((models, cut))
    }

    /// Names of the owner's configured Codex MCP servers via `config/read`.
    pub(crate) async fn codex_mcp_names(&self, agent: &pb::Agent, account: &str) -> Vec<String> {
        match self.side_ask(agent, account, Ask::McpNames).await {
            Ok(result) => codex_side::parse_mcp_names(&result).unwrap_or_default(),
            Err(_) => Vec::new(),
        }
    }

    /// One ask of a side process (5.9) for an entry and an account: one
    /// side process at a time for them, and a caller of an ask that runs
    /// now shares its answer. The error is for the log.
    pub(crate) async fn side_ask(&self, agent: &pb::Agent, account: &str, ask: Ask) -> Result<Value, String> {
        let sides = &self.chats().sides;
        let key = (agent.agent_id.clone(), account.to_string(), ask);
        let joined = {
            let mut running = sides
                .running
                .lock()
                .map_err(|_| "the side processes: their lock is poisoned".to_string())?;
            match running.get(&key) {
                Some(shared) => Err(shared.clone()),
                None => {
                    let (sender, receiver) = watch::channel(None);
                    running.insert(key.clone(), receiver.clone());
                    Ok((sender, receiver))
                }
            }
        };
        let (sender, receiver) = match joined {
            Ok(leader) => leader,
            Err(mut shared) => {
                let got = shared.wait_for(Option::is_some).await;
                return match got {
                    Ok(answer) => answer.clone().unwrap_or_else(|| Err("the side process gave nothing".to_string())),
                    Err(_) => Err("the side process that this ask joined ended with no answer".to_string()),
                };
            }
        };
        // The entry goes when this leader ends in any way: its answer, a
        // panic, or its future dropped (E59 checker, finding 10). A joined
        // caller of a leader that did not answer gets an error at once.
        let _entry = Running {
            sides,
            key: key.clone(),
            receiver,
        };
        let line = match sides.lines.lock() {
            Ok(mut lines) => lines.entry((key.0.clone(), key.1.clone())).or_default().clone(),
            Err(_) => Arc::default(),
        };
        let answer = {
            let _one_at_a_time = line.lock().await;
            self.side_run(agent, account, ask).await
        };
        sender.send_replace(Some(answer.clone()));
        answer
    }

    /// One side process (5.9): in `<root>/state/probe/`, with the
    /// environment of 5.1 for the account (no workspace), the flags of
    /// `wire::side_args`, at most `PROBE_WAIT` in all.
    async fn side_run(&self, agent: &pb::Agent, account: &str, ask: Ask) -> Result<Value, String> {
        let program = self
            .agent_program(agent)
            .await
            .map_err(|error| error.message)?
            .ok_or_else(|| format!("{} is not installed on this host", agent.name))?;
        let folder = self.paths().state().join("probe");
        tokio::fs::create_dir_all(&folder)
            .await
            .map_err(|error| format!("the folder of a side process could not be made: {error}"))?;
        let rest: Vec<String> = agent.command.iter().skip(1).cloned().collect();
        let mut argv = vec![program.to_string_lossy().into_owned()];
        argv.extend(wire::side_args(&rest, provider_of(agent)));
        // The environment of 5.1 for the account, with no workspace (5.9).
        let env = chat_env(&engine_env(), agent, &self.inner.options.home, account, &[], &[]);
        let mut side = Side::start_command(&argv, &folder, &env, bastion_core::BUILD, self.agent_waits().probe)
            .await
            .map_err(|error| error.to_string())?;
        let answer = match ask {
            Ask::McpNames => side.ask(wire::config_read).await.map_err(|error| error.to_string()),
            Ask::Limits => side.ask(wire::rate_limits_read).await.map_err(|error| error.to_string()),
            Ask::Models => models_of(&mut side).await,
        };
        side.end();
        answer
    }
}

/// The pages of `model/list` in one side process (11.1), until the cursor
/// is null, `MODEL_LIST_MAX` models came, or the wait is over (then `cut`).
async fn models_of(side: &mut Side) -> Result<Value, String> {
    let (mut pages, mut count, mut cursor): (Vec<Value>, usize, Option<String>) = (Vec::new(), 0, None);
    loop {
        let asked = side.ask(|id| wire::model_list(id, cursor.as_deref())).await;
        let page = match asked {
            Ok(page) => page,
            // Pages came, and the wait is over: what came is the list, cut.
            Err(SideError::Wait) if !pages.is_empty() => return Ok(json!({ "pages": pages, "cut": true })),
            Err(error) => return Err(error.to_string()),
        };
        let parsed = codex_side::parse_models(&page);
        count += parsed.models.len();
        pages.push(page);
        match parsed.next_cursor {
            Some(next) if count < MODEL_LIST_MAX => cursor = Some(next),
            Some(_) => return Ok(json!({ "pages": pages, "cut": true })),
            None => return Ok(json!({ "pages": pages, "cut": false })),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn model(id: &str) -> CodexModel {
        CodexModel {
            id: id.to_string(),
            name: id.to_string(),
            is_default: false,
            efforts: Vec::new(),
        }
    }

    #[test]
    fn e59_the_profile_of_the_engine_takes_the_place_of_the_wire_table() {
        let args = wire::chat_args(&ChatArgs {
            rest: &[],
            owner_servers: &["alpha".to_string()],
            tool: "/t/bastion",
            root: "/r",
            chat_id: "c",
            profile: &[],
            model_provider: "",
        })
        .expect("args");
        let table = r#"{":minimal" = "read", "/g" = "write"}"#;
        let profile = [
            format!("permissions.bastion.filesystem={table}"),
            "permissions.bastion.network.enabled=false".to_string(),
            "default_permissions=\"bastion\"".to_string(),
        ];
        let joined = with_profile(args.clone(), &profile).expect("the three flags");
        assert_eq!(joined.len(), args.len());
        assert!(joined.contains(&profile[0]));
        assert_eq!(
            joined
                .iter()
                .filter(|arg| arg.starts_with("permissions.bastion.filesystem="))
                .count(),
            1
        );
        // Flags in another shape: no command line rather than a wrong one.
        let other = [
            profile[0].clone(),
            "permissions.bastion.network.enabled=true".to_string(),
            profile[2].clone(),
        ];
        assert!(with_profile(args, &other).is_none());
    }

    #[test]
    fn e59_the_notice_of_a_failed_start_and_its_action() {
        let refused = |resume| Cause::Refused {
            message: "no rollout found".to_string(),
            resume,
        };
        assert_eq!(
            failed_start_notice("Codex", "b", &refused(true), true),
            ("Codex is not logged in on account b.".to_string(), "login"),
            "the login check comes first"
        );
        assert_eq!(
            failed_start_notice("Codex", "a", &refused(true), false),
            ("Codex could not find the session of this chat.".to_string(), "new_session")
        );
        let (text, action) = failed_start_notice("Codex", "a", &refused(false), false);
        assert!(text.contains("no rollout found") && action == "retry", "{text}");
        let (text, action) = failed_start_notice("Codex", "a", &Cause::NoAnswer(Duration::from_secs(60)), false);
        assert!(text.contains("60 seconds") && action == "retry", "{text}");
        assert_eq!(failed_start_notice("Codex", "a", &Cause::Ended, false).1, "retry");
    }

    #[test]
    fn e59_a_failed_turn_on_a_model_that_the_account_does_not_list() {
        let listed = [model("gpt-5.6"), model("gpt-5.6-luna")];
        assert!(not_a_listed_model("gpt-4", &listed, false));
        assert!(!not_a_listed_model("gpt-5.6-luna", &listed, false));
        assert!(!not_a_listed_model("", &listed, false), "no model set: the agent chose");
        assert!(!not_a_listed_model("gpt-4", &listed, true), "a cut list proves nothing");
    }

    /// E59 checker, finding 10: the entry of a side ask goes when its
    /// leader is dropped, and a newer entry of the same key stays.
    #[test]
    fn e61_the_entry_of_a_side_ask_goes_with_its_leader() {
        let sides = Sides::default();
        let key = ("codex".to_string(), "a".to_string(), Ask::Models);
        let (_sender, receiver) = watch::channel(None);
        sides.running.lock().expect("lock").insert(key.clone(), receiver.clone());
        let entry = Running {
            sides: &sides,
            key: key.clone(),
            receiver,
        };
        drop(entry);
        assert!(sides.running.lock().expect("lock").is_empty(), "a dropped leader leaves no entry");
        let (_old_sender, old) = watch::channel(None);
        let (_new_sender, newer) = watch::channel(None);
        sides.running.lock().expect("lock").insert(key.clone(), newer);
        drop(Running {
            sides: &sides,
            key: key.clone(),
            receiver: old,
        });
        assert!(sides.running.lock().expect("lock").contains_key(&key), "the newer entry stays");
    }

    #[test]
    fn e59_the_program_of_an_agent() {
        let dir = tempfile::tempdir().expect("temp dir");
        let paths = bastion_core::Paths::new(dir.path());
        std::fs::create_dir_all(paths.state()).expect("state");
        let agent = pb::Agent {
            agent_id: "codex-local".to_string(),
            command: vec!["no-such-program-of-bastion".to_string()],
            ..Default::default()
        };
        assert_eq!(program_of(&paths, &agent), None);
        std::fs::write(
            paths.settings_file(),
            json!({ "agent_paths": { "codex-local": "/opt/codex/bin/codex" }, "claude_path": "/x/claude" }).to_string(),
        )
        .expect("settings");
        assert_eq!(program_of(&paths, &agent), Some(PathBuf::from("/opt/codex/bin/codex")));
        let claude = pb::Agent {
            agent_id: "claude".to_string(),
            command: vec!["claude".to_string()],
            ..Default::default()
        };
        assert_eq!(program_of(&paths, &claude), Some(PathBuf::from("/x/claude")));
    }
}
