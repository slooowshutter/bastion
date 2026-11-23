//! Card E60 (the lead), round 2. The ACP conversation and process
//! (CONTRACTS-5.md section 7, OpenCode first): the seam that card E59 left
//! in the session manager, with the same shape as `codex.rs`. The session
//! manager (`chats.rs`) calls each function below at the same moment as
//! its Codex twin, for a chat whose agent entry has the kind `ACP`; round 2
//! of E60 filled the bodies with the ACP conversation of
//! `pitwall_agent::acp::process` (round 1), with no change to `chats.rs` or
//! `start.rs`. The fix round of 16 Nov added two calls in `chats.rs`:
//! `acp_answer_check` before the note of an answer, and
//! `acp_before_prompt` before the head of the queue is given.
//!
//! The order of the wire is the conversation of round 1: it does no I/O,
//! and this file does what each of its steps says, through the one path of
//! every record (`send_line`, `notice_with`, `record`). The decoder of E52
//! makes every event; the conversation reads a line only for the answers to
//! its own requests and the requests of the agent.
//!
//! What the session manager already does for every kind, and these must
//! not do again: the journal and the decoder (`record`), the notes
//! `process`, `turn`, `approval` (of an answer of the owner; the
//! `cancelled` ones of an interrupt are written here, 7.4) and `exit`, the
//! queue, the checkpoints, the idle stop, `AGENT_PROCESSES_MAX`, the stop
//! sequence, and the timer of `AGENT_INTERRUPT_WAIT` from the command
//! `interrupt_chat` (so the conversation's own `Step::Stop` is not used).
//!
//! The tools of E59 to reuse: `Engine::project_config_check` and
//! `Engine::allow_project_config_again` (5.10, `project_config.rs`),
//! `Engine::process_started` (the slot, the number, the tasks and the note
//! `process` of a process that started: `chats.rs`), `Engine::notice_with`
//! (a notice with its action of 18.6), `Engine::agent_waits` (the waits of
//! section 20, short in a test), `Engine::agent_program` (3.4), `Failed`,
//! and the process driver's `AgentProcess::start_command(argv, cwd, env,
//! chat_id)`, which clears the engine's environment and gives the child
//! exactly `env`.
//!
//! Card E61: the start runs in two parts, `acp_prepare` beside the lock of
//! the chat and `acp_spawn` under it; an answer of the owner takes a
//! `choice_id` (9.3, `acp_choice`).
//!
//! **Every variable of the process** is built here from the entry, the
//! engine and the workspace, never from a project file:
//! `agent_check::chat_env` (the `OPENCODE_` rule of 7.1 is in its
//! `agent_env`) with the value of `wire::opencode_tools_config` for the
//! flavor `opencode` (with the tools that are off and the sub-agents of
//! CONTRACTS-4.md 10.5 and 12.4, card E417).

use std::collections::{HashMap, VecDeque};
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::{Duration, Instant};

use pitwall_agent::acp::process::{self, Configured, Conversation, OutputError, Setup, Step, Waits};
use pitwall_agent::acp::wire::{self, Block, OpencodeConfig};
use pitwall_agent::claude::driver::{AgentProcess, Output};
use pitwall_agent::tools::Family;
use pitwall_agent::{Source, rpc};
use pitwall_core::EngineError;
use pitwall_core::limits::APPROVAL_CHOICES_MAX;
use pitwall_protocol::pb;
use pitwall_protocol::pb::prompt_block::Block as PromptBlock;
use pitwall_store::ProjectRow;
use serde_json::Value;
use tokio::sync::mpsc;

use super::project_config::Check;
use super::start::{AGENTS_TOO_LARGE, ToolStart};
use super::{Chat, Failed, IMAGE_TYPES, Picture, Recorded, State, approval_note, hub_tool, start_instruction};
use crate::agent_check::{chat_env, engine_env};
use crate::engine::{Engine, workspace_env, workspace_folder};

/// The variables of a process, in their order.
type Env = Vec<(String, String)>;

/// What the session manager keeps of the conversation of one ACP chat: the
/// conversation of its process (which holds the host requests with no
/// answer, the open `session/prompt` and the pending approvals), and the
/// newest `configOptions` of the chat (7.2, 11.2).
#[derive(Default)]
pub(crate) struct AcpState {
    /// The conversation of the process of now.
    run: Option<AcpRun>,
    /// The next start is the one of `list_models` (11.2): steps 1 and 2 of
    /// the handshake; the model and the effort of the chat are set before
    /// the first prompt of that process (7.3).
    pub(super) models_only: bool,
    /// The newest `configOptions` of the chat (7.2), for `list_models`:
    /// those of the live process, or of a start that failed after step 2
    /// (11.2). `Null`: none.
    pub(super) options: Value,
    /// The text of the notice of the newest start that failed, for
    /// `list_models` (11.2). `None`: it did not fail.
    pub(super) failed: Option<String>,
    /// The model or the effort of the chat changed while the process could
    /// not take it (a turn, a handshake or another change ran): it is set at
    /// the next moment that the process is idle (7.3, 11.3).
    change_waits: bool,
    /// The side command (`debug config`, `debug agent`) that the start
    /// beside the lock with this number runs in the worktree now: a stop of
    /// the owner and the planned stop of the engine kill its group and wait
    /// for its end (E61 round 2, item 2; second check, item 1).
    side: Option<(u64, AgentProcess)>,
}

impl AcpState {
    /// The side command of a start, killed (`SIGKILL` to its group), for a
    /// stop of the owner or of the engine, which waits for its end
    /// (`Engine::end_side`).
    pub(super) fn kill_side(&mut self) -> Option<AgentProcess> {
        let (_, mut side) = self.side.take()?;
        side.kill();
        Some(side)
    }

    /// The process of now has its session: step 2 of its handshake
    /// answered, with the `configOptions` that it gave, if any (11.2).
    pub(super) fn session_up(&self) -> bool {
        self.run.as_ref().is_some_and(|run| !run.conversation.session().is_empty())
    }
}

/// The conversation of one process.
struct AcpRun {
    generation: u64,
    conversation: Conversation,
    /// The project's own config was allowed for this start: its digest is
    /// taken again when the session is up (5.10 rule 7).
    allowed: bool,
    /// The deadline that a timer task sleeps for.
    armed: Option<Instant>,
    /// A change of `configure` runs: the process takes no prompt until it
    /// ends (`run.ready` is false), so a prompt that waits for the change
    /// stays `ACCEPTED` when the agent does not take it (11.3).
    changing: bool,
    /// The handshake was the start of `list_models` (11.2), with no step 3:
    /// the model and the effort of the chat are set before the first prompt
    /// of this process, as 7.3 says (`acp_before_prompt`).
    change_due: bool,
}

/// A start of an ACP process, made beside the lock (`acp_prepare`): its
/// entry, its command line, its whole environment, its folder, and the
/// start instruction of a plain ACP agent (15.3; empty for OpenCode).
pub(crate) struct AcpPrep {
    /// The owner allowed the project's own config of OpenCode (5.10).
    allowed: bool,
    /// The sub-agents were too large for the variable of OpenCode, so they
    /// are off in this chat (CONTRACTS-4.md 12.4): the notice of 12.3.
    subagents_cut: bool,
    /// The digest of what the tools gave this start (CONTRACTS-4.md 10.6).
    digest: u64,
    /// The approval mode of the agent that this start was made for
    /// (CONTRACTS-12.md 9.6): for OpenCode, whether the owner's own servers
    /// are off (`ASK` only).
    mode: pb::ApprovalMode,
    agent: pb::Agent,
    argv: Vec<String>,
    env: Env,
    folder: std::path::PathBuf,
    instruction: String,
}

/// The start instruction of an OpenCode chat (section 15), mode 0600. A
/// file or a link that is there is removed first, and the new file is made
/// with `create_new`, so the engine never writes through a link.
fn write_instruction(path: &Path, text: &str) -> std::io::Result<()> {
    use std::io::Write;
    use std::os::unix::fs::OpenOptionsExt;
    match std::fs::remove_file(path) {
        Ok(()) => {}
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
        Err(error) => return Err(error),
    }
    let mut file = std::fs::OpenOptions::new().write(true).create_new(true).mode(0o600).open(path)?;
    file.write_all(text.as_bytes())?;
    file.sync_all()
}

/// The option ID of an answer of the owner (9.3): the first choice of the
/// card whose kind is `decision`, from the same list as the decoder's
/// choices (`usable_options`: an option with no `optionId` is a choice
/// with an empty ID, and counts in `APPROVAL_CHOICES_MAX`), so that the
/// buttons of the card and the answers taken agree (E61 round 2, item 13);
/// `None` for `DENY` of a request with no usable option (the outcome
/// `cancelled`).
fn option_for(request: &Value, decision: pb::ApprovalOption) -> Result<Option<String>, EngineError> {
    let usable = usable_options(request);
    if let Some((id, _)) = usable.iter().find(|(_, kind)| *kind == decision) {
        return Ok(Some(id.clone()));
    }
    if usable.is_empty() && decision == pb::ApprovalOption::Deny {
        return Ok(None);
    }
    Err(EngineError::invalid("the agent offered no answer of this kind"))
}

/// The usable options of a request (9.3), in their order, as the decoder
/// makes its choices: an entry with a kind that the engine knows, at most
/// `APPROVAL_CHOICES_MAX`; its `optionId` (empty when it has none) and kind.
fn usable_options(request: &Value) -> Vec<(String, pb::ApprovalOption)> {
    request
        .pointer("/params/options")
        .and_then(Value::as_array)
        .into_iter()
        .flatten()
        .filter_map(|option| {
            let kind = match option.get("kind").and_then(Value::as_str)? {
                "allow_once" => pb::ApprovalOption::AllowOnce,
                "allow_always" => pb::ApprovalOption::AllowSession,
                "reject_once" | "reject_always" => pb::ApprovalOption::Deny,
                _ => return None,
            };
            let id = option.get("optionId").and_then(Value::as_str).unwrap_or_default();
            Some((id.to_string(), kind))
        })
        .take(APPROVAL_CHOICES_MAX)
        .collect()
}

/// The outcome of the note of a choice of this kind (9.3).
fn outcome_of(kind: pb::ApprovalOption) -> pb::ApprovalOutcome {
    match kind {
        pb::ApprovalOption::AllowOnce => pb::ApprovalOutcome::AllowOnce,
        pb::ApprovalOption::AllowSession => pb::ApprovalOutcome::AllowSession,
        _ => pb::ApprovalOutcome::Deny,
    }
}

/// The answer of the owner to an approval of ACP (9.1 rule 2, 9.3), before
/// its note: the option ID to send (`None`: the outcome `cancelled` of the
/// "Deny" of a request with no usable choice) and the outcome of the note.
/// With `choice_id`, it must be one of the `choices` of the pending request
/// (the decoder's, whose ID can be cut at `EVENT_NAME_MAX_BYTES`: the
/// option at the same place is sent) or an option ID of it, and the outcome
/// is its kind. With none, the first choice whose kind is `decision`.
/// `INVALID_ARGUMENT` else: nothing is written, the agent gets no line,
/// and the card stays.
pub(super) fn acp_choice(
    request: &Value,
    choices: &[pb::ApprovalChoice],
    choice_id: &str,
    decision: pb::ApprovalOption,
) -> Result<(Option<String>, pb::ApprovalOutcome), EngineError> {
    if choice_id.is_empty() {
        let option = option_for(request, decision)?;
        let outcome = match option {
            Some(_) => outcome_of(decision),
            None => pb::ApprovalOutcome::Deny,
        };
        return Ok((option, outcome));
    }
    let usable = usable_options(request);
    let at = choices
        .iter()
        .position(|choice| choice.id == choice_id)
        .or_else(|| usable.iter().position(|(id, _)| id == choice_id))
        .ok_or_else(|| EngineError::invalid("this is not a choice of the approval"))?;
    let (id, kind) = usable
        .get(at)
        .filter(|(id, _)| !id.is_empty())
        .ok_or_else(|| EngineError::invalid("this is not a choice of the approval"))?;
    Ok((Some(id.clone()), outcome_of(*kind)))
}

/// A failure of the conversation as the session manager writes it.
fn failed_of(failure: process::Failure) -> Failed {
    Failed::new(failure.text, failure.action)
}

/// Where the side commands of an OpenCode start run (7.1): the folder of
/// the workspace, and whether its place was plain at the first check of
/// 5.10, so that it is checked again before each `debug agent` (item 3).
struct SidePlace<'a> {
    folder: &'a Path,
    workspace: &'a pb::Workspace,
    project: &'a ProjectRow,
    plain: bool,
}

/// What a side command printed, as `process::command_output` reads it,
/// with the process left to the caller, so that a stop of the owner can
/// kill it while it runs: its lines, each with a line end, when it ends
/// with the status 0 within `wait`.
async fn side_output(output: &mut mpsc::Receiver<Output>, wait: Duration) -> Result<Vec<u8>, OutputError> {
    let deadline = tokio::time::Instant::now() + wait;
    let (mut printed, mut too_long) = (Vec::new(), false);
    loop {
        match tokio::time::timeout_at(deadline, output.recv()).await {
            Err(_) => return Err(OutputError::Wait(wait)),
            Ok(Some(Output::Line(line))) => {
                printed.extend_from_slice(&line);
                printed.push(b'\n');
            }
            Ok(Some(Output::TooLong)) => too_long = true,
            // Nothing is written to it.
            Ok(Some(Output::NotWritten)) => {}
            Ok(Some(Output::Exit { code: Some(0), .. })) if !too_long => return Ok(printed),
            Ok(Some(Output::Exit { .. })) if too_long => return Err(OutputError::TooLong),
            Ok(Some(Output::Exit { code, signal })) => return Err(OutputError::Status { code, signal }),
            Ok(None) => return Err(OutputError::Status { code: None, signal: None }),
        }
    }
}

impl Engine {
    /// What the start of an ACP process does before its program runs, with
    /// no lock of the chat (7.1; lead additions 2 and 20 of card E61). In
    /// this order, and no program of the agent before the first one:
    ///
    /// 1. For the flavor `opencode`, the check of 5.10
    ///    (`project_config_check` with the kind `ACP` and the name of the
    ///    entry): `Refused` is the error as it is (its notice has the action
    ///    `project_config` or `fix_on_host`). A plain ACP agent (no flavor)
    ///    has no check.
    /// 2. The program of 3.4 (`Engine::agent_program`); none: the notice
    ///    "<name> is not installed on this host." with the action `install`.
    /// 3. For the flavor `opencode`: `<program> debug config` in the folder
    ///    of the workspace, with the environment of the chat and without
    ///    `OPENCODE_CONFIG_CONTENT`, at most `agent_waits().status`; the
    ///    keys of its `mcp` and `agent` members. A failure, no JSON object,
    ///    or no end in time: "Bastion could not read the MCP servers of
    ///    <name>." with `retry`. Then `debug agent <name>` for each agent
    ///    with a wildcard rule (7.1), each at most `agent_waits().status`;
    ///    rules that do not ask before every command and every edit, or no
    ///    answer: "The agent <name> of your OpenCode config allows commands
    ///    or edits with a rule that Bastion cannot override. Change its
    ///    permission in the config of OpenCode." with `fix_on_host`.
    /// 4. For the flavor `opencode`, the instruction file
    ///    `<root>/state/chats/<chat_id>/instruction.md` (mode 0600) with
    ///    `start_instruction` (section 15). A plain ACP agent gets it in its
    ///    first prompt (15.3).
    /// 5. The command line of 7.1 (`command` as it is, no argument added)
    ///    and the environment of `agent_check::chat_env` (the engine with
    ///    the workspace on top, the `OPENCODE_` rule of `agent_env`, the
    ///    `env` of the entry), and for the flavor `opencode`
    ///    `OPENCODE_CONFIG_CONTENT` from `acp::wire::opencode_tools_config(…)`.
    ///
    /// Then `acp_spawn` runs under the lock, after the checks of
    /// `Engine::start_holds` (no stop asked, no planned stop of the
    /// engine, no archive): `take_slot`, the process (a start that fails
    /// frees the slot and is "<name> did not start. The log of the engine
    /// has the cause." with `retry`), `process_started` (the note
    /// `process`; a note that cannot be written stops the process), the
    /// line of 7.1 with the first process of a chat of the flavor
    /// `opencode`, the notice of CONTRACTS-4.md 12.3 when its sub-agents
    /// were too large, and `initialize` of 7.2 step 1 with the timers of 5.2.
    /// The rest of the handshake goes on in `acp_frame`: `session/new`
    /// with the hub entry of section 14 in `mcpServers`, or
    /// `session/resume` or `session/load` by 7.5, then step 3 (the model
    /// and the effort, 7.2; for the start of `list_models` before the first
    /// prompt instead, 11.2). After an allowed start the digest is taken
    /// again when the session is up (5.10 rule 7). The process is ready
    /// after the last answer of the handshake.
    ///
    /// Every failure of the handshake (no answer, an error answer, a
    /// `protocolVersion` other than `ACP_PROTOCOL_VERSION`: "This agent
    /// speaks version <n> of ACP. Bastion speaks version 1." with
    /// `manage_agents`; a model or an effort that the option does not list:
    /// `choose_model`; the words of 7.2: `login`; a resume refused:
    /// `new_session`; else `retry`) stops the process with `begin_stop` and
    /// writes its notice with `notice_with`; the prompt stays `ACCEPTED`.
    ///
    /// Each side command starts only while the start holds
    /// (`Engine::start_holds`: no stop of the owner, no archive, no planned
    /// stop of the engine since it began), and runs as the chat's side
    /// command (`AcpState::kill_side`), so `stop_chat` and an archive kill
    /// its group and wait for it. With a place that was plain at the first
    /// check, the check of 5.10 runs again before each `debug agent`: `debug
    /// config` loads the project's config and its plugins, and `debug
    /// agent` would run what it wrote (E61 round 2, items 2 and 3).
    pub(super) async fn acp_prepare(&self, chat: &Chat, token: u64, agent: &pb::Agent, account: &str) -> Result<AcpPrep, Failed> {
        let opencode = agent.flavor == "opencode";
        let workspace = self.workspace(&chat.workspace_id).map_err(Failed::retry)?;
        self.not_archived(&workspace).map_err(Failed::retry)?;
        let project = self.project(&workspace.project_id).map_err(Failed::retry)?;
        let folder = workspace_folder(self.paths(), &project, &workspace);
        // 5.10: no program of the agent runs before this, not even `debug config`.
        let allowed = match opencode {
            false => false,
            true => match self
                .project_config_check(&workspace, &project, pb::AgentKind::Acp, &agent.name)
                .await
                .map_err(Failed::retry)?
            {
                Check::Plain => false,
                Check::Allowed => true,
                Check::Refused(failed) => return Err(failed),
            },
        };
        // 3.4 reads the settings file and looks along `PATH`: off the runtime.
        let program = self
            .agent_program(agent)
            .await
            .map_err(Failed::retry)?
            .ok_or_else(|| Failed::new(format!("{} is not installed on this host.", agent.name), "install"))?
            .to_string_lossy()
            .into_owned();
        let login = self.login_of(&project.organization_id).map_err(Failed::retry)?;
        let place = workspace_env(self.paths(), &project, &workspace, &login);
        let home = self.inner.options.home.clone();
        // 7.1: the environment of the chat, by the one rule of the
        // variables (`agent_check::chat_env`; ACP has the account `a`), with
        // or without the variable of OpenCode.
        let engine = engine_env();
        let env_of = |content: Option<&str>| {
            let extra: Vec<(String, String)> = content
                .map(|content| (wire::CONFIG_VARIABLE.to_string(), content.to_string()))
                .into_iter()
                .collect();
            chat_env(&engine, agent, &home, "a", &place, &extra)
        };
        let instruction = start_instruction(&project, &workspace);
        // CONTRACTS-4.md 10.5 and 10.6: the built-in tools that are off for
        // the chat (OpenCode), and the digest of what the tools give it.
        let facts = self
            .tool_facts(&chat.chat_id, &chat.workspace_id, &agent.agent_id)
            .map_err(Failed::retry)?;
        let tools = self
            .tool_start_with(&facts, &agent.agent_id, account)
            .await
            .map_err(Failed::retry)?;
        // CONTRACTS-12.md 9.6: the mode of the digest.
        let mode = tools.mode;
        let mut subagents_cut = false;
        let content = match opencode {
            false => None,
            true => {
                let file = self.instruction_file(&chat.chat_id);
                let side = SidePlace {
                    folder: &folder,
                    workspace: &workspace,
                    project: &project,
                    plain: !allowed,
                };
                let config = self.acp_owner_config(chat, token, agent, &program, &side, &env_of, &tools).await?;
                subagents_cut = config.subagents_cut;
                let content = config.content;
                tokio::task::spawn_blocking({
                    let (file, instruction) = (file.clone(), instruction.clone());
                    move || write_instruction(&file, &instruction)
                })
                .await
                .map_err(|error| Failed::retry(EngineError::internal("the instruction file", error)))?
                .map_err(|error| {
                    tracing::error!(%error, chat = %chat.chat_id, "the instruction file of an OpenCode chat could not be written");
                    Failed::new(
                        format!(
                            "{} did not start: its instruction file could not be written. The log of the engine has the cause.",
                            agent.name
                        ),
                        "retry",
                    )
                })?;
                Some(content)
            }
        };
        Ok(AcpPrep {
            allowed,
            subagents_cut,
            digest: tools.digest(),
            mode,
            agent: agent.clone(),
            argv: process::command_line(&program, &agent.command),
            env: env_of(content.as_deref()),
            folder,
            // 15.2: OpenCode has it in its file; 15.3: a plain agent in a block.
            instruction: if opencode { String::new() } else { instruction },
        })
    }

    /// The start of a prepared ACP process, under the lock of the chat,
    /// right before its program runs: for the flavor `opencode` with a
    /// place that was plain, the check of 5.10 again with the files of now
    /// (a place that turned not plain since the first check refuses the
    /// start), then the process and its handshake (`acp_prepare`'s doc).
    /// A place that the owner allowed is not checked again here: `debug
    /// config` itself writes into `.opencode/` at the first start of a
    /// plugin (5.10 rule 9), and rule 7 takes the digest again when the
    /// session is up.
    ///
    /// After that check the stop of the owner is compared once more: it
    /// counts `Chat::stops` before it waits for this lock (item 9).
    pub(super) async fn acp_spawn(&self, chat: &Arc<Chat>, st: &mut State, prep: AcpPrep, token: u64) -> Result<(), Failed> {
        let AcpPrep {
            allowed,
            subagents_cut,
            digest,
            mode,
            agent,
            argv,
            env,
            folder,
            instruction,
        } = prep;
        let opencode = agent.flavor == "opencode";
        let allowed = match opencode && !allowed {
            false => allowed,
            true => {
                let workspace = self.workspace(&chat.workspace_id).map_err(Failed::retry)?;
                let project = self.project(&workspace.project_id).map_err(Failed::retry)?;
                match self
                    .project_config_check(&workspace, &project, pb::AgentKind::Acp, &agent.name)
                    .await
                    .map_err(Failed::retry)?
                {
                    Check::Plain => false,
                    Check::Allowed => true,
                    Check::Refused(failed) => return Err(failed),
                }
            }
        };
        self.pause_point("acp:spawn").await;
        if !self.start_holds(chat, st, token)? {
            return Err(Failed::stopped());
        }
        let models_only = std::mem::take(&mut st.acp.models_only);
        st.acp.change_waits = false;
        self.take_slot(&chat.chat_id).map_err(Failed::retry)?;
        let (child, output) = match AgentProcess::start_command(&argv, &folder, &env, &chat.chat_id) {
            Ok(started) => started,
            Err(error) => {
                self.free_slot(&chat.chat_id);
                // The message names the program by its path: the log only.
                tracing::error!(%error, chat = %chat.chat_id, "an ACP process did not start");
                return Err(Failed::new(
                    format!("{} did not start. The log of the engine has the cause.", agent.name),
                    "retry",
                ));
            }
        };
        let resume = !st.row.native_session_id.is_empty();
        let first = !st.had_process;
        let model = st.row.model.clone();
        let generation = match self.process_started(chat, st, child, output, model, resume) {
            Ok(generation) => generation,
            Err(error) => {
                // No conversation and no timer would ever end it: it is
                // stopped, and its slot is free.
                self.begin_stop(chat, st, "stopped");
                return Err(Failed::retry(error));
            }
        };
        // CONTRACTS-4.md 10.6: what the tools gave this process.
        self.keep_digest(chat, st, digest).await;
        // The line of 7.1 says that his servers are off: `ASK` only (9.6).
        if first && opencode && mode != pb::ApprovalMode::Auto {
            self.notice(chat, st, pb::NoticeLevel::Info, process::SERVERS_OFF);
        }
        if subagents_cut {
            self.notice(chat, st, pb::NoticeLevel::Warning, AGENTS_TOO_LARGE);
        }
        let waits = self.agent_waits();
        let setup = Setup {
            name: agent.name.clone(),
            version: pitwall_core::BUILD.to_string(),
            cwd: folder.to_string_lossy().into_owned(),
            mcp_servers: vec![wire::hub_server(
                &hub_tool().to_string_lossy(),
                &self.paths().root().to_string_lossy(),
                &chat.chat_id,
            )],
            session: st.row.native_session_id.clone(),
            model: st.row.model.clone(),
            effort: st.row.effort.clone(),
            models_only,
            instruction,
        };
        let mut conversation = Conversation::new(
            setup,
            Waits {
                init_wait: waits.init,
                init_max: waits.init_max,
                interrupt_wait: waits.interrupt,
            },
        );
        let steps = conversation.begin(Instant::now());
        st.acp.run = Some(AcpRun {
            generation,
            conversation,
            allowed,
            armed: None,
            changing: false,
            change_due: models_only,
        });
        self.acp_apply(chat, st, steps).await;
        Ok(())
    }

    /// The start instruction of an OpenCode chat (section 15).
    fn instruction_file(&self, chat_id: &str) -> PathBuf {
        self.paths().chat(chat_id).join("instruction.md")
    }

    /// Step 3 of `acp_prepare` (7.1): `debug config` with the environment of
    /// the chat and no `OPENCODE_CONFIG_CONTENT`, then `debug agent` for
    /// each agent that a wildcard rule needs (the sub-agent entries too,
    /// CONTRACTS-4.md 12.4), with the variable, each after the check of
    /// 5.10 again when the place was plain; its rules must end with those
    /// of the agent's entry, the `deny` of each tool that is off included.
    /// The answer holds the value of `OPENCODE_CONFIG_CONTENT`, with the
    /// built-in tools that are off for the chat (`off`, 10.5) and the
    /// sub-agents of OpenCode of its organization (12.4). Nothing that they
    /// print is logged: it holds the owner's providers.
    ///
    /// The approval mode `AUTO` of `tools` (CONTRACTS-12.md 9.6): the
    /// variable of `wire::opencode_mode_config`, with no forced `ask`, and
    /// of the owner's servers only those turned off in Bastion (9.4) off.
    /// Its entries keep the `deny` of each tool that is off, and the check
    /// above still runs for each entry that holds one; an entry with no
    /// rule of Bastion (no tool off) has nothing to keep.
    #[allow(clippy::too_many_arguments)]
    async fn acp_owner_config(
        &self,
        chat: &Chat,
        token: u64,
        agent: &pb::Agent,
        program: &str,
        place: &SidePlace<'_>,
        env_of: &(dyn Fn(Option<&str>) -> Env + Sync),
        tools: &ToolStart,
    ) -> Result<wire::ToolsConfig, Failed> {
        let wait = self.agent_waits().status;
        let env = env_of(None);
        let printed = self
            .acp_command(chat, token, &process::debug_config_command(program), place.folder, &env, wait)
            .await?;
        let names = printed.as_deref().and_then(wire::parse_config_names).ok_or_else(|| {
            tracing::warn!(chat = %chat.chat_id, "the output of `debug config` of OpenCode is no JSON object");
            failed_of(process::config_failure(&agent.name))
        })?;
        // CONTRACTS-4.md 12.4: the sub-agents of OpenCode of its organization.
        let mut subagents = self
            .store(|s| s.subagents_of(&place.project.organization_id, Family::OpenCode.name()))
            .map_err(Failed::retry)?;
        // A row stored before the rules of 12.1 for `opencode` is left out.
        subagents.retain(|row| {
            let allowed = crate::tool_profile::opencode_row_allowed(row);
            if !allowed {
                tracing::warn!(chat = %chat.chat_id, subagent = %row.name, "an OpenCode sub-agent breaks a rule of 12.1 (a built-in name, or {{env: or {{file:): it is left out of this chat");
            }
            allowed
        });
        let servers_off = tools.servers_off(&names.servers);
        let tools = wire::opencode_mode_config(
            &OpencodeConfig {
                servers: &names.servers,
                agents: &names.agents,
                instruction_file: &self.instruction_file(&chat.chat_id).to_string_lossy(),
            },
            &tools.disallowed,
            &subagents,
            tools.mode,
            &servers_off,
        );
        let env = env_of(Some(&tools.content));
        for name in wire::agents_to_check_with(&names, &tools) {
            let wanted = tools
                .agents
                .iter()
                .find(|(agent, _)| *agent == name)
                .map(|(_, rules)| rules.as_slice());
            // `AUTO` with no tool off for this agent: no rule to keep. In
            // `ASK` an entry always holds the two `ask` rules.
            if wanted.is_some_and(<[wire::PermissionRule]>::is_empty) {
                continue;
            }
            if place.plain
                && let Check::Refused(failed) = self
                    .project_config_check(place.workspace, place.project, pb::AgentKind::Acp, &agent.name)
                    .await
                    .map_err(Failed::retry)?
            {
                return Err(failed);
            }
            self.pause_point("acp:debug-agent").await;
            let keeps = match (process::debug_agent_command(program, &name), wanted) {
                (Some(argv), Some(wanted)) => self
                    .acp_command(chat, token, &argv, place.folder, &env, wait)
                    .await?
                    .is_some_and(|printed| process::agent_keeps(&printed, wanted)),
                _ => false,
            };
            if !keeps {
                return Err(failed_of(process::agent_failure(&name)));
            }
        }
        Ok(tools)
    }

    /// A short command of OpenCode (7.1) with the process driver, as the
    /// side command of the start `token` of the chat: started under the
    /// lock of the chat only while that start holds (else
    /// `Failed::stopped`), kept in `AcpState::side` while it runs (a stop
    /// kills it), and its whole group killed under the lock at its end or
    /// at the end of `wait` (E61 second check, item 2): no stop waits for a
    /// command that is not in `AcpState::side` any more, so nothing of it
    /// may live on in the worktree, not even a child that ignores
    /// `SIGTERM`. What it printed when it ended with the status 0 within
    /// `wait`; `None` else, with the cause in the log.
    async fn acp_command(
        &self,
        chat: &Chat,
        token: u64,
        argv: &[String],
        folder: &Path,
        env: &[(String, String)],
        wait: Duration,
    ) -> Result<Option<Vec<u8>>, Failed> {
        let mut output = {
            let mut st = chat.state.lock().await;
            if !self.start_holds(chat, &st, token)? {
                return Err(Failed::stopped());
            }
            match AgentProcess::start_command(argv, folder, env, &chat.chat_id) {
                Ok((child, output)) => {
                    st.acp.side = Some((token, child));
                    output
                }
                Err(error) => {
                    tracing::warn!(%error, chat = %chat.chat_id, "a command of OpenCode did not start");
                    return Ok(None);
                }
            }
        };
        let printed = side_output(&mut output, wait).await;
        // Also after its end: what is left of its group is killed before
        // the lock is free, so a stop, an archive or a retry that comes next
        // finds nothing of it. A stop of the owner took it out already, and
        // waits for it.
        let left = {
            let mut st = chat.state.lock().await;
            match st.acp.side.take() {
                Some((started, mut side)) if started == token => {
                    side.kill();
                    Some(side)
                }
                other => {
                    st.acp.side = other;
                    None
                }
            }
        };
        if let Some(mut side) = left {
            // The driver's end of the killed group, and the rest of its output.
            tokio::spawn(async move {
                side.stop().await;
                while output.recv().await.is_some() {}
            });
        }
        match printed {
            Ok(printed) => Ok(Some(printed)),
            Err(error) => {
                tracing::warn!(%error, chat = %chat.chat_id, command = %argv[1..].join(" "), "a command of OpenCode failed");
                Ok(None)
            }
        }
    }

    /// Does what the steps of the conversation say, in their order, then
    /// arms the timer of its next wait.
    async fn acp_apply(&self, chat: &Arc<Chat>, st: &mut State, steps: Vec<Step>) {
        let mut steps: VecDeque<Step> = steps.into();
        while let Some(step) = steps.pop_front() {
            match step {
                Step::Write(line) => {
                    // Nothing is written to a process that is being stopped.
                    if st.process.is_none() {
                        continue;
                    }
                    if let Err(error) = self.send_line(chat, st, &line, None).await {
                        tracing::warn!(%error, chat = %chat.chat_id, "a line for an ACP agent could not be written");
                    }
                }
                Step::Notice { level, text } => self.notice(chat, st, level, &text),
                Step::Cancelled { id } => self.acp_cancelled(chat, st, &id),
                Step::Session { .. } => self.acp_session(chat, st).await,
                Step::Ready => {
                    self.acp_keep_options(st);
                    // A change that came during the handshake is set now.
                    // After the start of `list_models` the model and the
                    // effort of the chat wait for the first prompt (11.2),
                    // and that change with them.
                    let due = st.acp.run.as_ref().is_some_and(|run| run.change_due);
                    if std::mem::take(&mut st.acp.change_waits) && !due {
                        steps.extend(self.acp_change(chat, st));
                    } else {
                        self.acp_ready(chat, st).await;
                    }
                }
                Step::Failed(failure) => {
                    self.acp_keep_options(st);
                    st.acp.failed = Some(failure.text.clone());
                    self.notice_with(chat, st, pb::NoticeLevel::Error, &failure.text, failure.action, "");
                    // The prompt stays `ACCEPTED` (CONTRACTS-3.md 7.3).
                    self.begin_stop(chat, st, "stopped");
                }
                // 7.3: after the end of the turn, which holds the agent's words (8.1).
                Step::NotLoggedIn(failure) => {
                    self.notice_with(chat, st, pb::NoticeLevel::Error, &failure.text, failure.action, "");
                }
                Step::Configured(configured) => {
                    if let Some(more) = self.acp_configured(chat, st, configured).await {
                        steps.extend(more);
                    }
                }
                Step::LateConfigured { model, effort } => self.acp_late(st, model, effort),
                // The decoder ended the turn, and the session manager does
                // the rest; it also runs the wait of an interrupt.
                Step::TurnEnded | Step::Stop => {}
            }
        }
        self.acp_arm(chat, st);
    }

    /// 7.4: the note `approval` with the outcome `cancelled` by `user`, for
    /// the pending approval whose request has this JSON `id`, before its
    /// answer.
    fn acp_cancelled(&self, chat: &Chat, st: &mut State, id: &str) {
        let pending = st
            .pending
            .iter()
            .find(|pending| pending.request.get("id").is_some_and(|own| rpc::id_text(own) == id))
            .map(|pending| pending.request_id.clone());
        let Some(request_id) = pending else { return };
        let note = approval_note(&request_id, pb::ApprovalOutcome::Cancelled, "");
        if let Err(error) = self.record(chat, st, Source::Engine, &note) {
            tracing::error!(%error, chat = %chat.chat_id, "the note of a cancelled approval could not be written");
        }
    }

    /// The session is up (the answer to step 2): the list of `list_models`,
    /// the session of the chat in its row, and after an allowed start the
    /// digest of 5.10 rule 7.
    async fn acp_session(&self, chat: &Chat, st: &mut State) {
        self.acp_keep_options(st);
        self.save_row(st);
        if st.acp.run.as_ref().is_some_and(|run| run.allowed)
            && let Err(error) = self.allow_project_config_again(&chat.workspace_id, pb::AgentKind::Acp).await
        {
            tracing::warn!(%error, chat = %chat.chat_id, "the digest of the project's own config could not be taken again");
        }
    }

    fn acp_keep_options(&self, st: &mut State) {
        if let Some(run) = &st.acp.run
            && !run.conversation.config_options().is_null()
        {
            st.acp.options = run.conversation.config_options().clone();
        }
    }

    /// The process takes a prompt: the head of the queue is delivered, as
    /// `codex_ready` does.
    async fn acp_ready(&self, chat: &Arc<Chat>, st: &mut State) {
        match st.run.as_mut() {
            Some(run) if st.process.is_some() => run.ready = true,
            _ => return,
        }
        self.set_slot(&chat.chat_id, Some(Instant::now()));
        self.start_head(chat, st, false).await;
    }

    /// A change of the model and the effort of the chat (11.3) on an idle
    /// process: the process takes no prompt until it ends. When the
    /// conversation cannot take it now, it waits (`change_waits`).
    fn acp_change(&self, chat: &Chat, st: &mut State) -> Vec<Step> {
        let (model, effort) = (st.row.model.clone(), st.row.effort.clone());
        let Some(run) = st.acp.run.as_mut() else {
            return Vec::new();
        };
        match run.conversation.configure(&model, &effort, Instant::now()) {
            Ok(steps) => {
                run.changing = true;
                // It sets what step 3 would have set.
                run.change_due = false;
                if let Some(process_run) = st.run.as_mut() {
                    process_run.ready = false;
                }
                self.set_slot(&chat.chat_id, None);
                steps
            }
            Err(_) => {
                st.acp.change_waits = true;
                Vec::new()
            }
        }
    }

    /// The end of a change (11.3). Applied: the row holds the values (the
    /// effort empty when the model does not list it), and the head of the
    /// queue goes on. Refused: the row goes back to what the agent has, the
    /// notice with `choose_model`, and the prompt that waited stays
    /// `ACCEPTED`. A change that came meanwhile runs next: its steps.
    async fn acp_configured(&self, chat: &Arc<Chat>, st: &mut State, configured: Configured) -> Option<Vec<Step>> {
        if let Some(run) = st.acp.run.as_mut() {
            run.changing = false;
        }
        self.acp_keep_options(st);
        let newer = std::mem::take(&mut st.acp.change_waits);
        let refused = match configured {
            Configured::Applied { model, effort } => {
                if !newer && (st.row.model != model || st.row.effort != effort) {
                    st.row.model = model;
                    st.row.effort = effort;
                    self.save_row(st);
                }
                false
            }
            Configured::Refused { model, effort, failure } => {
                if !newer {
                    st.row.model = model;
                    st.row.effort = effort;
                    self.save_row(st);
                }
                self.notice_with(chat, st, pb::NoticeLevel::Error, &failure.text, failure.action, "");
                true
            }
        };
        let model = st.row.model.clone();
        if let Some(process_run) = st.run.as_mut() {
            process_run.model = model;
        }
        if newer {
            let more = self.acp_change(chat, st);
            if st.acp.run.as_ref().is_some_and(|run| run.changing) {
                return Some(more);
            }
        }
        match refused {
            // The process is idle again, and the prompt that waited for the
            // change is not given to it.
            true => {
                if let Some(process_run) = st.run.as_mut().filter(|_| st.process.is_some()) {
                    process_run.ready = true;
                }
                self.set_slot(&chat.chat_id, Some(Instant::now()));
            }
            false => self.acp_ready(chat, st).await,
        }
        None
    }

    /// A late answer to a change (11.3): the row takes what the agent has
    /// now, and so does the list of `list_models`. Not while a newer change
    /// of the owner runs or waits: its own end puts the row right.
    fn acp_late(&self, st: &mut State, model: String, effort: String) {
        self.acp_keep_options(st);
        let newer = st.acp.change_waits || st.acp.run.as_ref().is_some_and(|run| run.changing);
        if newer || (st.row.model == model && st.row.effort == effort) {
            return;
        }
        st.row.model = model;
        st.row.effort = effort;
        self.save_row(st);
        let model = st.row.model.clone();
        if let Some(process_run) = st.run.as_mut() {
            process_run.model = model;
        }
    }

    /// The timer of the waits of the conversation (section 20): one task
    /// sleeps until its next deadline, and a newer earlier one gets a task
    /// of its own.
    fn acp_arm(&self, chat: &Arc<Chat>, st: &mut State) {
        let Some(run) = st.acp.run.as_mut() else { return };
        let Some(deadline) = run.conversation.deadline() else { return };
        if run.armed.is_some_and(|armed| armed <= deadline) {
            return;
        }
        run.armed = Some(deadline);
        let (engine, chat, generation) = (self.clone(), chat.clone(), run.generation);
        tokio::spawn(async move { engine.acp_timer(chat, generation, deadline).await });
    }

    async fn acp_timer(self, chat: Arc<Chat>, generation: u64, deadline: Instant) {
        tokio::time::sleep_until(tokio::time::Instant::from_std(deadline)).await;
        let mut st = chat.state.lock().await;
        if st.process.is_none() {
            return;
        }
        let Some(run) = st.acp.run.as_mut().filter(|run| run.generation == generation) else {
            return;
        };
        if run.armed == Some(deadline) {
            run.armed = None;
        }
        let now = Instant::now();
        let mut steps = Vec::new();
        while run.conversation.deadline().is_some_and(|due| due <= now) {
            steps.extend(run.conversation.on_time(now));
        }
        self.acp_apply(&chat, &mut st, steps).await;
        self.publish_chat(&mut st);
    }

    /// One line of the agent, after `record` (the decoder of E52 made its
    /// events): the answers to the host requests of the handshake (7.2,
    /// 7.5) and of `session/set_config_option` outside it (11.3, with
    /// `agent_waits().init` and its failure rule: the row goes back, the
    /// notice "<name> did not take the model <value>." with
    /// `choose_model`); the newest `configOptions` of each answer; the
    /// requests of the agent (7.6): `session/request_permission` of an open
    /// turn waits for the owner (`recorded.approval` is true), one with no
    /// open turn is answered at once with the outcome `cancelled`, and
    /// every other request with the error `-32601` (`fs/write_text_file`
    /// and `fs/read_text_file` too). Nothing is written to a process that
    /// is being stopped (`st.process` is `None`).
    ///
    /// Also: an answer to `session/set_config_option` that comes after its
    /// wait sets the row to what the agent has (11.3), and an error answer
    /// to `session/prompt` with the words of 7.2 gets the notice "<name> is
    /// not logged in." with `login` (7.3).
    pub(super) async fn acp_frame(&self, chat: &Arc<Chat>, st: &mut State, recorded: &Recorded, line: &[u8]) {
        if st.process.is_none() {
            return;
        }
        let Some(run) = st.acp.run.as_mut() else { return };
        let mut steps = run.conversation.on_line(line, Instant::now());
        // A request that the conversation keeps for the owner, and for which
        // the decoder made no card, would wait for ever: it is answered now.
        if !recorded.approval
            && let Ok(message) = serde_json::from_slice::<Value>(line)
            && let rpc::Shape::Request {
                id,
                method: "session/request_permission",
            } = rpc::shape(&message)
            && let Some(answer) = run.conversation.answer(&rpc::id_text(id), None)
        {
            steps.push(Step::Write(answer));
        }
        self.acp_apply(chat, st, steps).await;
    }

    /// Step 3 of a turn for ACP (7.3), after the note `turn` and its row:
    /// `session/prompt` with the blocks (a picture in `pictures` as an image
    /// block when the chat has the capability `images`, followed by its
    /// path; without it, and for any other attachment, its path; for a
    /// plain ACP agent the block of 15.3 first in a new native session). A
    /// model or an effort that changed since the last turn was set before
    /// the head of the queue was given (`acp_turn_ended`,
    /// `acp_before_prompt`), so that a prompt stays `ACCEPTED` when the
    /// agent does not take it (11.3). `session/prompt` has no wait: its
    /// answer ends the turn (section 10). `run.model` is the model of the
    /// turn.
    pub(super) async fn acp_prompt(
        &self,
        chat: &Arc<Chat>,
        st: &mut State,
        blocks: &[pb::PromptBlock],
        pictures: &HashMap<String, Picture>,
    ) -> Result<(), EngineError> {
        let images = st.acp.run.as_ref().is_some_and(|run| run.conversation.images());
        let picture = |attachment: &pb::Attachment| {
            pictures
                .get(&attachment.path)
                .filter(|_| images && IMAGE_TYPES.contains(&attachment.media_type.as_str()))
        };
        // What the record holds in the place of the data (CONTRACTS-3.md 6.3).
        let held: Vec<String> = blocks
            .iter()
            .filter_map(|block| match &block.block {
                Some(PromptBlock::Attachment(attachment)) => {
                    picture(attachment).map(|found| format!("{} bytes, in {}", found.bytes, attachment.path))
                }
                _ => None,
            })
            .collect();
        let (mut line, mut record, mut held_at) = (Vec::new(), Vec::new(), held.iter());
        for block in blocks {
            match &block.block {
                Some(PromptBlock::Text(text)) => {
                    line.push(Block::Text(text));
                    record.push(Block::Text(text));
                }
                Some(PromptBlock::Attachment(attachment)) => {
                    if let Some(found) = picture(attachment) {
                        line.push(Block::Image {
                            mime_type: &attachment.media_type,
                            data: &found.data,
                        });
                        record.push(Block::Image {
                            mime_type: &attachment.media_type,
                            data: held_at.next().map(String::as_str).unwrap_or_default(),
                        });
                    }
                    line.push(Block::Text(&attachment.path));
                    record.push(Block::Text(&attachment.path));
                }
                None => {}
            }
        }
        let run = st
            .acp
            .run
            .as_mut()
            .ok_or_else(|| EngineError::internal("the ACP conversation", "it has no process"))?;
        let outgoing = run.conversation.prompt(&line, (!held.is_empty()).then_some(&record[..]))?;
        self.send_line(chat, st, &outgoing.line, outgoing.record.as_deref()).await?;
        let model = st.row.model.clone();
        if let Some(process_run) = st.run.as_mut() {
            process_run.model = model;
        }
        Ok(())
    }

    /// `interrupt_chat` with a turn that runs (7.4): for each pending
    /// approval of the chat the note `approval` with the outcome
    /// `cancelled` by `user` and the answer `cancelled`, then the
    /// notification `session/cancel`. The session manager runs the timer of
    /// `AGENT_INTERRUPT_WAIT` from the command.
    pub(super) async fn acp_interrupt(&self, chat: &Arc<Chat>, st: &mut State) -> Result<(), EngineError> {
        let Some(run) = st.acp.run.as_mut() else { return Ok(()) };
        let steps = run.conversation.interrupt(Instant::now());
        self.acp_apply(chat, st, steps).await;
        Ok(())
    }

    /// The answer of the owner to an approval of ACP (9.3), after its note:
    /// `request` is the agent's `session/request_permission` as it came
    /// (its JSON `id`); `option` is the option ID of the choice
    /// (`acp_choice`), or `None` for the outcome `cancelled` of the "Deny"
    /// of a request with no usable choice.
    pub(super) async fn acp_answer(
        &self,
        chat: &Arc<Chat>,
        st: &mut State,
        request: &Value,
        option: Option<&str>,
    ) -> Result<(), EngineError> {
        let id = request.get("id").cloned().unwrap_or(Value::Null);
        // No process, or no such request any more: nothing to answer.
        let Some(run) = st.acp.run.as_mut() else { return Ok(()) };
        let Some(line) = run.conversation.answer(&rpc::id_text(&id), option) else {
            return Ok(());
        };
        self.send_line(chat, st, &line, None).await
    }

    /// Before the head of the queue goes to a ready process (11.2, 7.3): the
    /// first prompt of the process that `list_models` started gets step 3
    /// of 7.2 first, as a change of 11.3. True when that change began: its
    /// end gives the head (`acp_configured`), or leaves it `ACCEPTED` when
    /// the agent does not take it. False: the head goes now.
    ///
    /// A boxed future: `acp_configured` comes back to `start_head`, which
    /// calls this.
    pub(super) fn acp_before_prompt<'a>(
        &'a self,
        chat: &'a Arc<Chat>,
        st: &'a mut State,
    ) -> std::pin::Pin<Box<dyn std::future::Future<Output = bool> + Send + 'a>> {
        Box::pin(async move {
            let due = st
                .acp
                .run
                .as_ref()
                .is_some_and(|run| run.change_due && run.conversation.ready() && !run.conversation.turn_open() && !run.changing);
            if !due {
                return false;
            }
            let steps = self.acp_change(chat, st);
            self.acp_apply(chat, st, steps).await;
            true
        })
    }

    /// `update_chat` changed the model or the effort of a chat whose
    /// process lives (11.3): with an idle process `session/set_config_option`
    /// now (the effort read again from its answer); with a turn that runs,
    /// a handshake or another change, at the next moment the process is
    /// idle, before the next prompt.
    pub(super) async fn acp_settings_changed(&self, chat: &Arc<Chat>, st: &mut State) {
        let idle = st.turn.is_none()
            && st
                .acp
                .run
                .as_ref()
                .is_some_and(|run| run.conversation.ready() && !run.conversation.turn_open() && !run.changing);
        if !idle {
            st.acp.change_waits = true;
            return;
        }
        let steps = self.acp_change(chat, st);
        self.acp_apply(chat, st, steps).await;
    }

    /// The end of a turn of an ACP chat, after the session manager's
    /// `end_turn` (`failed`: the turn ended `FAILED`): a change of the
    /// model or the effort that came during the turn is set now, before
    /// the head of the queue (7.3). The conversation dropped what it kept
    /// of the turn at the answer to `session/prompt`.
    pub(super) async fn acp_turn_ended(&self, chat: &Arc<Chat>, st: &mut State, _failed: bool) {
        if st.process.is_none() || !std::mem::take(&mut st.acp.change_waits) {
            return;
        }
        let steps = self.acp_change(chat, st);
        self.acp_apply(chat, st, steps).await;
    }

    /// The end of a process of an ACP chat, after its note `exit`
    /// (`stopped`: the engine stopped it; `ready`: its handshake was done):
    /// a process that ended by itself before its handshake was done is a
    /// failed start, with its notice and action; the conversation of the
    /// process is dropped. The list of a start that failed stays for
    /// `list_models` (11.2).
    pub(super) async fn acp_exited(&self, chat: &Arc<Chat>, st: &mut State, stopped: bool, _ready: bool) {
        st.acp.change_waits = false;
        if let Some(mut run) = st.acp.run.take()
            && let Some(failure) = run.conversation.ended().filter(|_| !stopped)
        {
            st.acp.failed = Some(failure.text.clone());
            self.notice_with(chat, st, pb::NoticeLevel::Error, &failure.text, failure.action, "");
        }
        if st.acp.failed.is_none() {
            st.acp.options = Value::Null;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn request(options: Value) -> Value {
        json!({"jsonrpc":"2.0","id":0,"method":"session/request_permission","params":{"options":options}})
    }

    #[test]
    fn e60_the_answer_is_the_first_option_of_the_kind() {
        let recorded = request(json!([
            {"optionId":"once","kind":"allow_once","name":"Allow once"},
            {"optionId":"always","kind":"allow_always","name":"Always allow"},
            {"optionId":"reject","kind":"reject_once","name":"Reject"}
        ]));
        assert_eq!(
            option_for(&recorded, pb::ApprovalOption::AllowOnce).expect("an option"),
            Some("once".to_string())
        );
        assert_eq!(
            option_for(&recorded, pb::ApprovalOption::Deny).expect("an option"),
            Some("reject".to_string())
        );
        // No usable option: "Deny" is the outcome `cancelled`; "Allow" has nothing.
        let none = request(json!([{"optionId":"x","kind":"its_own"}]));
        assert_eq!(option_for(&none, pb::ApprovalOption::Deny).expect("deny"), None);
        assert!(option_for(&none, pb::ApprovalOption::AllowOnce).is_err());
        let only_reject = request(json!([{"optionId":"no","kind":"reject_always"}]));
        assert!(option_for(&only_reject, pb::ApprovalOption::AllowOnce).is_err());
        assert_eq!(
            option_for(&only_reject, pb::ApprovalOption::Deny).expect("deny"),
            Some("no".to_string())
        );
    }

    /// E61 round 2, item 13: the answer of a decision takes its option
    /// from the choices that the card shows (the decoder's): an option with
    /// no `optionId` is a choice with an empty ID, and it counts in
    /// `APPROVAL_CHOICES_MAX`.
    #[test]
    fn e61_the_answer_of_a_decision_is_a_choice_of_the_card() {
        let first_with_no_id = request(json!([
            {"kind":"allow_once","name":"Allow"},
            {"optionId":"y","kind":"allow_once","name":"Allow too"}
        ]));
        assert_eq!(
            option_for(&first_with_no_id, pb::ApprovalOption::AllowOnce).expect("a choice"),
            Some(String::new()),
            "the first choice of the kind, as the card shows it"
        );
        // A reject after the cut is no choice of the card, which has no
        // button "Deny": the decision is refused.
        let mut options: Vec<Value> = (0..APPROVAL_CHOICES_MAX)
            .map(|_| json!({"kind":"allow_once","name":"Allow"}))
            .collect();
        options.push(json!({"optionId":"z","kind":"reject_once","name":"Reject"}));
        assert!(option_for(&request(json!(options)), pb::ApprovalOption::Deny).is_err());
        // Options with no ID are choices: "Deny" is one of them, not the
        // `cancelled` of a request with no usable choice.
        let no_ids = request(json!([{"kind":"reject_once","name":"No"}]));
        assert_eq!(
            option_for(&no_ids, pb::ApprovalOption::Deny).expect("a choice"),
            Some(String::new())
        );
    }

    #[test]
    fn e60_the_instruction_file_is_new_with_mode_0600_and_never_followed() {
        use std::os::unix::fs::PermissionsExt;
        let dir = tempfile::tempdir().expect("temp dir");
        let file = dir.path().join("instruction.md");
        let target = dir.path().join("elsewhere");
        std::fs::write(&target, "keep").expect("write");
        std::os::unix::fs::symlink(&target, &file).expect("link");
        write_instruction(&file, "Branch: main").expect("written");
        assert_eq!(std::fs::read_to_string(&target).expect("read"), "keep", "the link was not followed");
        assert_eq!(std::fs::read_to_string(&file).expect("read"), "Branch: main");
        let meta = std::fs::symlink_metadata(&file).expect("meta");
        assert!(meta.is_file());
        assert_eq!(meta.permissions().mode() & 0o777, 0o600);
        write_instruction(&file, "again").expect("written again");
        assert_eq!(std::fs::read_to_string(&file).expect("read"), "again");
    }
}
