//! Card E60 (the lead), round 2. The ACP conversation and process
//! (CONTRACTS-5.md section 7, OpenCode first): the seam that card E59 left
//! in the session manager, with the same shape as `codex.rs`. The session
//! manager (`chats.rs`) calls each function below at the same moment as
//! its Codex twin, for a chat whose agent entry has the kind `ACP`.
//!
//! The order of the wire is the conversation of round 1
//! (`pitwall_agent::acp::process::Conversation`): it does no I/O, and this
//! file does what each of its steps says, through the one path of every
//! record (`send_line`, `notice_with`, `record`). The decoder of E52 makes
//! every event; the conversation reads a line only for the answers to its
//! own requests and the requests of the agent.
//!
//! What the session manager already does for every kind, and these do not
//! do again: the journal and the decoder (`record`), the notes `process`,
//! `turn`, `approval` (of an answer of the owner) and `exit`, the queue,
//! the checkpoints, the idle stop, `AGENT_PROCESSES_MAX`, the stop
//! sequence, and the timer of `AGENT_INTERRUPT_WAIT` from the command
//! `interrupt_chat` (so the conversation's own `Step::Stop` is not used).
//!
//! **Every variable of the process** is built here from the entry, the
//! engine and the workspace, never from a project file:
//! `process::environment` (the `OPENCODE_` rule of 7.1) with the value of
//! `wire::opencode_config` for the flavor `opencode`.

use std::collections::{HashMap, VecDeque};
use std::path::Path;
use std::sync::Arc;
use std::time::Instant;

use pitwall_agent::acp::process::{self, Configured, Conversation, Setup, Step, Waits};
use pitwall_agent::acp::wire::{self, Block, OpencodeConfig};
use pitwall_agent::claude::driver::AgentProcess;
use pitwall_agent::{Source, notes, rpc};
use pitwall_core::EngineError;
use pitwall_core::limits::APPROVAL_CHOICES_MAX;
use pitwall_protocol::pb;
use pitwall_protocol::pb::prompt_block::Block as PromptBlock;
use serde_json::Value;

use super::codex::program_of;
use super::project_config::Check;
use super::{Chat, Failed, IMAGE_TYPES, Picture, Recorded, State, hub_tool, start_instruction};
use crate::engine::{Engine, workspace_env, workspace_folder};

/// The variables of a process, in their order.
type Env = Vec<(String, String)>;

/// What the session manager keeps of the conversation of one ACP chat.
#[derive(Default)]
pub(crate) struct AcpState {
    /// The conversation of the process of now.
    run: Option<AcpRun>,
    /// The next start is the one of `list_models` (11.2): steps 1 and 2 of
    /// the handshake; the model and the effort of the chat are set after
    /// them as a change of 11.3.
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
}

impl AcpState {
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
    /// The handshake was the start of `list_models` (11.2).
    models_only: bool,
}

/// The variables of the engine whose name and value are both UTF-8, in
/// their order (7.1: the environment of 5.1 starts with the engine's own).
fn engine_env() -> Vec<(String, String)> {
    std::env::vars_os()
        .filter_map(|(name, value)| Some((name.into_string().ok()?, value.into_string().ok()?)))
        .collect()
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

/// The option ID of an answer of the owner (9.3): the first usable option
/// of the request (at most `APPROVAL_CHOICES_MAX`, as the decoder makes the
/// choices) whose kind is `decision`; `None` for `DENY` of a request with no
/// usable option (the outcome `cancelled`).
fn option_for(request: &Value, decision: pb::ApprovalOption) -> Result<Option<String>, EngineError> {
    let usable: Vec<(String, pb::ApprovalOption)> = request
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
            Some((option.get("optionId")?.as_str()?.to_string(), kind))
        })
        .take(APPROVAL_CHOICES_MAX)
        .collect();
    if let Some((id, _)) = usable.iter().find(|(_, kind)| *kind == decision) {
        return Ok(Some(id.clone()));
    }
    if usable.is_empty() && decision == pb::ApprovalOption::Deny {
        return Ok(None);
    }
    Err(EngineError::invalid("the agent offered no answer of this kind"))
}

/// A failure of the conversation as the session manager writes it.
fn failed_of(failure: process::Failure) -> Failed {
    Failed::new(failure.text, failure.action)
}

impl Engine {
    /// Starts the process of an ACP chat (7.1, 7.2 step 1). In this order,
    /// and no program of the agent before the first one:
    ///
    /// 1. For the flavor `opencode`, the check of 5.10. A plain ACP agent
    ///    (no flavor) has no check.
    /// 2. The program of 3.4; none: "<name> is not installed on this host."
    ///    with `install`.
    /// 3. For the flavor `opencode`: `<program> debug config` (the names of
    ///    the owner's servers and agents), then `debug agent <name>` for
    ///    each agent with a wildcard rule (7.1), each at most
    ///    `agent_waits().status`.
    /// 4. The instruction file of section 15 (OpenCode).
    /// 5. The command line and the environment of 7.1.
    /// 6. `process_started` (the note `process`), and with the first
    ///    process of an OpenCode chat the line of 7.1.
    /// 7. `initialize` (7.2 step 1); the rest comes to `acp_frame`.
    pub(super) async fn acp_start(&self, chat: &Arc<Chat>, st: &mut State, agent: &pb::Agent) -> Result<(), Failed> {
        let models_only = std::mem::take(&mut st.acp.models_only);
        st.acp.failed = None;
        st.acp.change_waits = false;
        let opencode = agent.flavor == "opencode";
        let workspace = self.workspace(&st.row.workspace_id).map_err(Failed::retry)?;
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
        let program = program_of(self.paths(), agent)
            .ok_or_else(|| Failed::new(format!("{} is not installed on this host.", agent.name), "install"))?
            .to_string_lossy()
            .into_owned();
        let login = self.login_of(&project.organization_id).map_err(Failed::retry)?;
        let engine = engine_env();
        let place = workspace_env(self.paths(), &project, &workspace, &login);
        let entry: Vec<(String, String)> = agent
            .env
            .iter()
            .map(|variable| (variable.name.clone(), variable.value.clone()))
            .collect();
        // 7.1: the environment of the chat, with or without the variable of OpenCode.
        let env_of = |content: Option<&str>| process::environment(&engine, &place, &entry, content);
        let instruction = start_instruction(&project, &workspace);
        let content = match opencode {
            false => None,
            true => {
                let file = self.paths().chat(&chat.chat_id).join("instruction.md");
                let content = self.acp_owner_config(chat, agent, &program, &folder, &env_of, &file).await?;
                tokio::task::block_in_place(|| write_instruction(&file, &instruction)).map_err(|error| {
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
        let env = env_of(content.as_deref());
        let argv = process::command_line(&program, &agent.command);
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
        let generation = self
            .process_started(chat, st, child, output, model, resume)
            .map_err(Failed::retry)?;
        if first && opencode {
            self.notice(chat, st, pb::NoticeLevel::Info, process::SERVERS_OFF);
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
            // 15.2: OpenCode has it in its file; 15.3: a plain agent in a block.
            instruction: if opencode { String::new() } else { instruction },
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
            models_only,
        });
        self.acp_apply(chat, st, steps).await;
        Ok(())
    }

    /// Step 3 of `acp_start` (7.1): `debug config` with the environment of
    /// the chat and no `OPENCODE_CONFIG_CONTENT`, then `debug agent` for
    /// each agent that a wildcard rule needs, with the variable. The answer
    /// is the value of `OPENCODE_CONFIG_CONTENT`. Nothing that they print
    /// is logged: it holds the owner's providers.
    async fn acp_owner_config(
        &self,
        chat: &Chat,
        agent: &pb::Agent,
        program: &str,
        folder: &Path,
        env_of: &(dyn Fn(Option<&str>) -> Env + Sync),
        instruction_file: &Path,
    ) -> Result<String, Failed> {
        let wait = self.agent_waits().status;
        let env = env_of(None);
        let printed = self
            .acp_command(chat, &process::debug_config_command(program), folder, &env, wait)
            .await;
        let names = printed.as_deref().and_then(wire::parse_config_names).ok_or_else(|| {
            tracing::warn!(chat = %chat.chat_id, "the output of `debug config` of OpenCode is no JSON object");
            failed_of(process::config_failure(&agent.name))
        })?;
        let content = wire::opencode_config(&OpencodeConfig {
            servers: &names.servers,
            agents: &names.agents,
            instruction_file: &instruction_file.to_string_lossy(),
        });
        let env = env_of(Some(&content));
        for name in wire::agents_to_check(&names) {
            let asks = match process::debug_agent_command(program, &name) {
                Some(argv) => self
                    .acp_command(chat, &argv, folder, &env, wait)
                    .await
                    .is_some_and(|printed| process::agent_asks(&printed)),
                None => false,
            };
            if !asks {
                return Err(failed_of(process::agent_failure(&name)));
            }
        }
        Ok(content)
    }

    /// A short command of OpenCode (7.1) with the process driver: what it
    /// printed when it ended with the status 0 within `wait`. `None` else,
    /// with the cause in the log.
    async fn acp_command(
        &self,
        chat: &Chat,
        argv: &[String],
        folder: &Path,
        env: &[(String, String)],
        wait: std::time::Duration,
    ) -> Option<Vec<u8>> {
        let (child, output) = match AgentProcess::start_command(argv, folder, env, &chat.chat_id) {
            Ok(started) => started,
            Err(error) => {
                tracing::warn!(%error, chat = %chat.chat_id, "a command of OpenCode did not start");
                return None;
            }
        };
        match process::command_output(child, output, wait).await {
            Ok(printed) => Some(printed),
            Err(error) => {
                tracing::warn!(%error, chat = %chat.chat_id, command = %argv[1..].join(" "), "a command of OpenCode failed");
                None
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
                    let models_only = st.acp.run.as_ref().is_some_and(|run| run.models_only);
                    // 11.2: the model and the effort of the chat after the
                    // start of `list_models`; and a change that came during
                    // the handshake.
                    if models_only || std::mem::take(&mut st.acp.change_waits) {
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
                Step::Configured(configured) => {
                    if let Some(more) = self.acp_configured(chat, st, configured).await {
                        steps.extend(more);
                    }
                }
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
        let note = notes::approval(&request_id, pb::ApprovalOutcome::Cancelled, pb::ApprovalBy::User);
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
    /// 7.5) and of a change (11.3), and the requests of the agent (7.6):
    /// `session/request_permission` of an open turn waits for the owner,
    /// one with no open turn is answered at once with `cancelled`, and
    /// every other request with the error `-32601`. Nothing is written to a
    /// process that is being stopped.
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
    /// block when the agent takes pictures, then its path; any other
    /// attachment as its path; for a plain ACP agent the block of 15.3 first
    /// in a new native session). A change of the model or the effort was
    /// set before the head of the queue was given (`acp_change`).
    /// `session/prompt` has no wait: its answer ends the turn (section 10).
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
    /// approval the note `approval` with the outcome `cancelled` by `user`
    /// and the answer `cancelled`, then the notification `session/cancel`.
    /// The session manager runs the timer of `AGENT_INTERRUPT_WAIT`.
    pub(super) async fn acp_interrupt(&self, chat: &Arc<Chat>, st: &mut State) -> Result<(), EngineError> {
        let Some(run) = st.acp.run.as_mut() else { return Ok(()) };
        let steps = run.conversation.interrupt(Instant::now());
        self.acp_apply(chat, st, steps).await;
        Ok(())
    }

    /// The answer of the owner to an approval of ACP (9.3), after its note:
    /// `request` is the agent's `session/request_permission` as it came; the
    /// answer is the option ID of the first option whose kind is `decision`,
    /// or the outcome `cancelled` for `DENY` of a request with no usable
    /// option. Card E61 adds `choice_id`.
    pub(super) async fn acp_answer(
        &self,
        chat: &Arc<Chat>,
        st: &mut State,
        request: &Value,
        decision: pb::ApprovalOption,
    ) -> Result<(), EngineError> {
        let option = option_for(request, decision)?;
        let id = request.get("id").cloned().unwrap_or(Value::Null);
        // No process, or no such request any more: nothing to answer.
        let Some(run) = st.acp.run.as_mut() else { return Ok(()) };
        let Some(line) = run.conversation.answer(&rpc::id_text(&id), option.as_deref()) else {
            return Ok(());
        };
        self.send_line(chat, st, &line, None).await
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
    /// `end_turn`: a change of the model or the effort that came during the
    /// turn is set now, before the head of the queue (7.3).
    pub(super) async fn acp_turn_ended(&self, chat: &Arc<Chat>, st: &mut State, _failed: bool) {
        if st.process.is_none() || !std::mem::take(&mut st.acp.change_waits) {
            return;
        }
        let steps = self.acp_change(chat, st);
        self.acp_apply(chat, st, steps).await;
    }

    /// The end of a process of an ACP chat, after its note `exit`
    /// (`stopped`: the engine stopped it): a process that ended by itself
    /// before its handshake was done is a failed start, with its notice and
    /// action. The conversation of the process is dropped; the list of a
    /// start that failed stays for `list_models` (11.2).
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
