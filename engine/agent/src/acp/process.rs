//! Card E60 (the lead), round 1. The conversation with one ACP agent
//! process (CONTRACTS-5.md section 7), and the command lines of an
//! OpenCode process (7.1). Its environment is `agent_check::chat_env` of
//! `bastion-work`, the one rule of the variables of an agent (card E61).
//!
//! `Conversation` knows the order of the wire: the handshake (7.2, 7.5), a
//! prompt (7.3), an interrupt (7.4), the requests of the agent (7.6), the
//! answer to an approval (9.3) and a change of model or effort (11.3), with
//! every wait of section 20 that is the conversation's. It does no I/O and
//! reads no clock: the caller gives it each line of the agent and the time,
//! and does what each `Step` says. Every line comes from `acp::wire`.
//!
//! The caller is the session manager (`chats/acp.rs`). It owns the process
//! (the driver of `claude/driver.rs`) and the one path of every record,
//! which journals each line and gives it to `acp::decode` for the events. So
//! a line of the agent is recorded before `on_line` sees it, and each line
//! of a `Step::Write` is recorded (source `Sent`) before it is written. The
//! conversation reads no event: what it needs of a line (an answer to one of
//! its requests, a request of the agent) it reads itself.

use std::collections::{BTreeMap, BTreeSet};
use std::time::{Duration, Instant};

use bastion_core::EngineError;
use bastion_core::limits::{ACP_PROTOCOL_VERSION, AGENT_INIT_MAX, AGENT_INIT_WAIT, AGENT_INTERRUPT_WAIT};
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use serde_json::Value;
use tokio::sync::mpsc;

use crate::acp::wire::{self, Block};
use crate::claude::driver::{AgentProcess, Output};
use crate::rpc::{self, Shape};

/// The actions of a notice (18.6) that a failure of this file names.
pub const RETRY: &str = "retry";
pub const LOGIN: &str = "login";
pub const NEW_SESSION: &str = "new_session";
pub const CHOOSE_MODEL: &str = "choose_model";
pub const MANAGE_AGENTS: &str = "manage_agents";
pub const FIX_ON_HOST: &str = "fix_on_host";

/// The line in the chat with the first `process` note of a chat of the
/// flavor `opencode` (7.1), level `info`.
pub const SERVERS_OFF: &str = "Your own MCP servers of OpenCode are off in a Bastion chat. The tools of Bastion are on.";

/// The notice of 7.5 rule 3, level `warning`: the agent can neither resume
/// nor load a session, so a new one starts.
pub const NO_RESUME: &str = "This agent cannot continue a session. It does not remember the turns above.";

/// The words of 7.2 that make an error answer a missing login (no case).
/// A guess: no recording holds an agent that is not logged in (section 23).
const LOGIN_WORDS: [&str; 3] = ["auth", "login", "api key"];

const INITIALIZE: &str = "initialize";
const SESSION_NEW: &str = "session/new";
const SESSION_RESUME: &str = "session/resume";
const SESSION_LOAD: &str = "session/load";
const SET_CONFIG: &str = "session/set_config_option";
const PROMPT: &str = "session/prompt";

/// The categories of the two config options that a chat sets, in the order
/// of 7.2 step 3: the effort is read from the answer to the model change.
const MODEL: &str = "model";
const EFFORT: &str = "thought_level";

// ------------------------------------------------------------ 7.1

/// The command line of the process of an ACP agent (7.1): the program that
/// 3.4 found, then the rest of `command` of the entry (`command[1..]`). No
/// argument is added: `<program> acp` for the built-in entry.
pub fn command_line(program: &str, command: &[String]) -> Vec<String> {
    std::iter::once(program.to_string())
        .chain(command.iter().skip(1).cloned())
        .collect()
}

/// `<program> debug config` (7.1): the resolved config of OpenCode, in the
/// folder of the workspace, with the environment of the chat and no
/// `OPENCODE_CONFIG_CONTENT` (`agent_check::chat_env` of `bastion-work`).
/// Only after the check of 5.10 passed: it loads the project's config and
/// runs its plugins.
pub fn debug_config_command(program: &str) -> Vec<String> {
    vec![program.to_string(), "debug".to_string(), "config".to_string()]
}

/// `<program> debug agent <agent>` (7.1), in the folder of the workspace,
/// with the environment of the chat and `OPENCODE_CONFIG_CONTENT`. `None`
/// for a name
/// that starts with `-`: OpenCode would read it as a flag, so that agent
/// cannot be checked, and the start fails with `agent_failure`.
pub fn debug_agent_command(program: &str, agent: &str) -> Option<Vec<String>> {
    (!agent.starts_with('-')).then(|| vec![program.to_string(), "debug".to_string(), "agent".to_string(), agent.to_string()])
}

/// One permission rule of an agent of OpenCode, as `debug agent` prints
/// it: the permission (`bash`, `edit`, or a pattern of them), the pattern
/// of the command or path that it is about (`*`: all of them; `None` when
/// the rule has no such key), and its action (`allow`, `ask`, `deny`).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AgentRule {
    pub permission: String,
    pub pattern: Option<String>,
    pub action: String,
}

/// The permission rules that `<program> debug agent <name>` printed (7.1),
/// in their order: the output is one JSON object whose member `permission`
/// is a list of objects, each with a text `permission` and a text `action`,
/// and a text `pattern` or none. `None` for any other output, and the agent
/// fails the check. The form was seen by the lead with OpenCode 1.18.28 and
/// no model: `{"name":…,"permission":[{"permission":"*","action":"allow","pattern":"*"},…],…}`.
pub fn parse_agent_rules(output: &[u8]) -> Option<Vec<AgentRule>> {
    let value: Value = serde_json::from_slice(output).ok()?;
    value
        .get("permission")?
        .as_array()?
        .iter()
        .map(|rule| {
            let pattern = match rule.get("pattern") {
                None => None,
                Some(pattern) => Some(pattern.as_str()?.to_string()),
            };
            Some(AgentRule {
                permission: rule.get("permission")?.as_str()?.to_string(),
                pattern,
                action: rule.get("action")?.as_str()?.to_string(),
            })
        })
        .collect()
}

/// The rule of 7.1 on the rules of one agent, in their order, for `name`
/// (`bash`, `edit`): the last rule whose `permission` matches `name`
/// (`wire::pattern_matches`) and whose `pattern` is `*` has the action
/// `ask`, and no rule after it whose `permission` matches `name` has the
/// action `allow`, whatever its pattern (`git *` after the `ask` would let
/// `git` run with no card). No such rule: false.
fn asks_for(rules: &[AgentRule], name: &str) -> bool {
    let matches = |rule: &AgentRule| wire::pattern_matches(&rule.permission, name);
    let Some(last) = rules.iter().rposition(|rule| matches(rule) && rule.pattern.as_deref() == Some("*")) else {
        return false;
    };
    rules[last].action == "ask" && !rules[last + 1..].iter().any(|rule| matches(rule) && rule.action == "allow")
}

/// True when the output of `debug agent` holds rules that ask before every
/// command and every edit (`asks_for` for `bash` and for `edit`). Output
/// that does not parse: false.
pub fn agent_asks(output: &[u8]) -> bool {
    parse_agent_rules(output).is_some_and(|rules| asks_for(&rules, "bash") && asks_for(&rules, "edit"))
}

/// The `deny` of `asks_for` (CONTRACTS-4.md 10.5, 12.4): the last rule
/// whose `permission` matches `name` and whose `pattern` is `*` has the
/// action `deny`, and no rule after it whose `permission` matches `name`
/// has another action (a narrower `allow` or `ask` after it would let the
/// tool run). No such rule: false.
fn denies(rules: &[AgentRule], name: &str) -> bool {
    let matches = |rule: &AgentRule| wire::pattern_matches(&rule.permission, name);
    let Some(last) = rules.iter().rposition(|rule| matches(rule) && rule.pattern.as_deref() == Some("*")) else {
        return false;
    };
    rules[last].action == "deny" && rules[last + 1..].iter().all(|rule| !matches(rule) || rule.action == "deny")
}

/// The check of 7.1 with the tools of part 4 (card E417): true when the
/// output of `debug agent` holds rules that end with each rule of `wanted`,
/// the `permission` of the agent's entry in the variable
/// (`wire::ToolsConfig::agents`): `asks_for` for an `ask`, `denies` for a
/// `deny`. Output that does not parse, an empty `wanted`, or a rule of
/// `wanted` with another action: false.
pub fn agent_keeps(output: &[u8], wanted: &[wire::PermissionRule]) -> bool {
    let Some(rules) = parse_agent_rules(output) else {
        return false;
    };
    !wanted.is_empty()
        && wanted.iter().all(|rule| match rule.action.as_str() {
            "ask" => asks_for(&rules, &rule.permission),
            "deny" => denies(&rules, &rule.permission),
            _ => false,
        })
}

/// The failed start when `debug config` fails, prints no JSON object, or
/// does not end in `AGENT_STATUS_WAIT` (7.1). `name`: the agent entry.
pub fn config_failure(name: &str) -> Failure {
    Failure {
        text: format!("Bastion could not read the MCP servers of {name}."),
        action: RETRY,
    }
}

/// The failed start when the rules of an agent of OpenCode do not end with
/// `ask` for `bash` and `edit` (or `deny` for a tool that is off,
/// `agent_keeps`), or `debug agent` cannot tell (7.1).
pub fn agent_failure(agent: &str) -> Failure {
    Failure {
        text: format!(
            "The agent {agent} of your OpenCode config allows commands or edits with a rule that Bastion cannot override. \
             Change its permission in the config of OpenCode."
        ),
        action: FIX_ON_HOST,
    }
}

/// Why a short command of 7.1 gave no output to read. The cause is for the
/// log; the notice is `config_failure` or `agent_failure`.
#[derive(Debug, thiserror::Error, PartialEq, Eq)]
pub enum OutputError {
    #[error("it did not end in {0:?}")]
    Wait(Duration),
    #[error("it ended with the status {code:?} and the signal {signal:?}")]
    Status { code: Option<i32>, signal: Option<String> },
    #[error("a line of its output was above the limit of a record")]
    TooLong,
}

/// The standard output of a short command of 7.1 (`debug config`, `debug
/// agent`) that the caller started with the driver: its lines, each with a
/// line end, when it ends with the status 0 within `wait`
/// (`AGENT_STATUS_WAIT`). At the end of `wait` it is stopped by the driver
/// (end of input, `SIGTERM`, `SIGKILL` to its group) in a task of its own,
/// and the answer does not wait for that. Nothing of the output is logged:
/// `debug config` holds the owner's providers.
pub async fn command_output(mut process: AgentProcess, mut output: mpsc::Receiver<Output>, wait: Duration) -> Result<Vec<u8>, OutputError> {
    let ended = read_output(&mut output, wait).await;
    // Also after its end: what is left of its group goes with it.
    tokio::spawn(async move { process.stop().await });
    ended
}

/// The output of a command as `command_output` reads it, with the process
/// left to the caller (a stop of the owner can kill it while it runs): its
/// lines, each with a line end, when it ends with the status 0 within
/// `wait`.
pub async fn read_output(output: &mut mpsc::Receiver<Output>, wait: Duration) -> Result<Vec<u8>, OutputError> {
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

// ------------------------------------------------------------ the conversation

/// How long the conversation waits (section 20). `Waits::default()` holds
/// the numbers of the contract; a test gives short ones.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Waits {
    /// The answer to each request of a handshake, and to a
    /// `session/set_config_option` after it (11.3): `AGENT_INIT_WAIT`.
    pub init_wait: Duration,
    /// The whole handshake, from `begin` (also the start that `list_models`
    /// makes, 11.2): `AGENT_INIT_MAX`.
    pub init_max: Duration,
    /// The end of the turn after `interrupt` (7.4): `AGENT_INTERRUPT_WAIT`.
    pub interrupt_wait: Duration,
}

impl Default for Waits {
    fn default() -> Waits {
        Waits {
            init_wait: AGENT_INIT_WAIT,
            init_max: AGENT_INIT_MAX,
            interrupt_wait: AGENT_INTERRUPT_WAIT,
        }
    }
}

/// What one process of a chat starts with (7.2, 7.5, 11.2, 15).
#[derive(Debug, Clone, Default)]
pub struct Setup {
    /// The name of the agent entry, for the notices.
    pub name: String,
    /// The build of the engine: `clientInfo.version` of `initialize`.
    pub version: String,
    /// The folder of the workspace: `cwd` of `session/new`,
    /// `session/resume` and `session/load`.
    pub cwd: String,
    /// `mcpServers` of the same three: `[wire::hub_server(…)]` (section 14).
    pub mcp_servers: Vec<Value>,
    /// `Chat.native_session_id`. Empty: `session/new` (7.2 step 2); else
    /// the order of 7.5.
    pub session: String,
    /// `Chat.model` and `Chat.effort`, for step 3 of 7.2. Empty: the
    /// agent's own, and nothing is sent.
    pub model: String,
    pub effort: String,
    /// The start of `list_models` (11.2): steps 1 and 2 only. The model and
    /// the effort are set before the first prompt (`configure`).
    pub models_only: bool,
    /// The start instruction of a plain ACP agent (15.3): one more text
    /// block before the blocks of the owner in the first `session/prompt`
    /// of a session that this process made with `session/new`. Empty for
    /// the flavor `opencode`, which has it in a file (15.2).
    pub instruction: String,
}

/// A start that failed: the note `notice` with the level `error`, this
/// text and this action (18.6). The caller stops the process; the prompt
/// stays `ACCEPTED`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Failure {
    pub text: String,
    pub action: &'static str,
}

/// The end of a change of model or effort after the handshake (11.3).
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Configured {
    /// The agent has the values of the chat. The row holds `model` and
    /// `effort`; `effort` is empty when the model does not list the effort
    /// of the chat (11.3: it is set back to empty in the row).
    Applied { model: String, effort: String },
    /// The agent did not take a value, or does not list it: the row goes
    /// back to `model` and `effort`, the values that the agent has now (the
    /// newest `configOptions`), and the note `notice` with the level
    /// `error` holds `failure`. A prompt that waited stays `ACCEPTED`.
    Refused { model: String, effort: String, failure: Failure },
}

/// A prompt line, and what its `sent` record holds when that is not the
/// line itself (the base64 of a picture is replaced, CONTRACTS-3.md 6.3).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Outgoing {
    pub line: Vec<u8>,
    pub record: Option<Vec<u8>>,
}

/// What the caller does, in this order.
#[derive(Debug, Clone, PartialEq)]
pub enum Step {
    /// A line for the agent, with no line end: the `sent` record, then the
    /// line.
    Write(Vec<u8>),
    /// A note `notice` with this level and this text, and no action (the
    /// warning of 7.5 rule 3).
    Notice { level: pb::NoticeLevel, text: String },
    /// The note `approval` (outcome `cancelled`, by `user`) for the pending
    /// request of the agent whose JSON `id` has this text (`rpc::id_text`),
    /// before the `Write` of its answer (7.4).
    Cancelled { id: String },
    /// The native session is up: the answer to `session/new`,
    /// `session/resume` or `session/load` came (5.10 rule 7, 11.2).
    Session { id: String },
    /// The handshake is done: the process takes a prompt (7.2).
    Ready,
    /// The start failed (7.2, 7.5).
    Failed(Failure),
    /// The answer to the open `session/prompt` came: the turn ended (7.3).
    TurnEnded,
    /// After `TurnEnded`: that answer was an error with the words of 7.2
    /// (7.3). The note `notice` with the level `error`, this text and this
    /// action (`login`); the process lives on.
    NotLoggedIn(Failure),
    /// A change of `configure` ended (11.3).
    Configured(Configured),
    /// The answer to a `session/set_config_option` came after its wait
    /// (11.3): the agent has these values now, the current ones of the
    /// newest `configOptions`. The row takes them, so the chat never shows
    /// a model that the agent does not have.
    LateConfigured { model: String, effort: String },
    /// The turn did not end within `AGENT_INTERRUPT_WAIT` of the first
    /// `interrupt`: the caller stops the process, and the note `exit` ends
    /// the turn (7.4).
    Stop,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Phase {
    /// No `begin` yet.
    New,
    /// The handshake runs.
    Starting,
    Ready,
    /// The start failed, or the process ended: nothing more is sent.
    Over,
}

/// A host request with no answer yet (4.3 rule 3).
#[derive(Debug, Clone)]
struct Open {
    method: &'static str,
    /// `None`: no wait (`session/prompt`).
    deadline: Option<Instant>,
}

/// A change of the model and the effort (7.2 step 3, 11.3).
#[derive(Debug, Clone)]
struct Change {
    model: String,
    effort: String,
    /// In a handshake: a failure fails the start (7.2). After it: 11.3.
    start: bool,
    /// The categories done so far: 0, 1 (the model), 2 (both).
    done: usize,
    /// The category whose `session/set_config_option` waits for its answer.
    asked: Option<&'static str>,
}

impl Change {
    fn value(&self, category: &str) -> &str {
        if category == MODEL { &self.model } else { &self.effort }
    }
}

/// What step 3 does for one category.
enum Decision {
    /// Nothing to send: no value, or the option has it now.
    Keep,
    /// `session/set_config_option` with this `configId`.
    Ask(String),
    /// The option does not list the value, or there is no such option.
    NotListed,
}

fn decide(options: &Value, category: &str, value: &str) -> Decision {
    if value.is_empty() {
        return Decision::Keep;
    }
    match wire::config_option(options, category) {
        Some(option) if option.current == value => Decision::Keep,
        Some(option) if option.values.iter().any(|(listed, _)| listed == value) => Decision::Ask(option.id),
        _ => Decision::NotListed,
    }
}

fn current_of(options: &Value, category: &str) -> String {
    wire::config_option(options, category)
        .map(|option| option.current)
        .unwrap_or_default()
}

fn write(line: Vec<u8>) -> Step {
    Step::Write(line)
}

/// The conversation with one ACP process. One for each process: a new
/// process starts a new one.
#[derive(Debug)]
pub struct Conversation {
    setup: Setup,
    waits: Waits,
    phase: Phase,
    /// The time of `begin`: `AGENT_INIT_MAX` counts from it.
    started: Option<Instant>,
    /// The ID of the next host request: from 1 in each process (4.3 rule 3).
    next_id: u64,
    open: BTreeMap<u64, Open>,
    /// `session/set_config_option` requests whose wait ended: their answer
    /// still brings the newest `configOptions`.
    late: BTreeSet<u64>,
    /// The native session, once step 2 answered.
    session: String,
    /// This process made the session with `session/new`, and it had no
    /// prompt yet (15.3).
    fresh: bool,
    /// `agentCapabilities.promptCapabilities.image` of `initialize` (3.6).
    images: bool,
    /// The newest `configOptions` (7.2): `Value::Null` before step 2.
    options: Value,
    /// The ID of the open `session/prompt`.
    prompt: Option<u64>,
    /// The JSON `id` of each `session/request_permission` of the open turn
    /// with no answer of the owner.
    pending: Vec<Value>,
    /// The end of the wait of `interrupt`.
    interrupt_at: Option<Instant>,
    change: Option<Change>,
}

impl Conversation {
    pub fn new(setup: Setup, waits: Waits) -> Conversation {
        Conversation {
            setup,
            waits,
            phase: Phase::New,
            started: None,
            next_id: 1,
            open: BTreeMap::new(),
            late: BTreeSet::new(),
            session: String::new(),
            fresh: false,
            images: false,
            options: Value::Null,
            prompt: None,
            pending: Vec::new(),
            interrupt_at: None,
            change: None,
        }
    }

    /// Step 1 of 7.2, after the note `process`: `initialize`. Once; a second
    /// call gives nothing.
    pub fn begin(&mut self, now: Instant) -> Vec<Step> {
        if self.phase != Phase::New {
            return Vec::new();
        }
        self.phase = Phase::Starting;
        self.started = Some(now);
        let id = self.ask(INITIALIZE, Some(now));
        vec![write(wire::initialize(id, &self.setup.version))]
    }

    /// One line of the agent (after its record).
    pub fn on_line(&mut self, line: &[u8], now: Instant) -> Vec<Step> {
        match crate::decode::parse(line) {
            Some(message) => self.on_message(&message, now),
            None => Vec::new(),
        }
    }

    /// `on_line` of a line that `decode::parse` read.
    pub fn on_message(&mut self, message: &Value, now: Instant) -> Vec<Step> {
        match rpc::shape(message) {
            Shape::Request { id, method } => self.agent_request(id, method, message),
            Shape::Result { id } => self.answered(id, Ok(message.get("result").unwrap_or(&Value::Null)), now),
            Shape::Error { id, message: text, .. } => self.answered(id, Err(text), now),
            Shape::Notification { .. } | Shape::Other => Vec::new(),
        }
    }

    /// The earliest time at which `on_time` has something to do. `None`:
    /// no wait runs (a turn has none, section 20).
    pub fn deadline(&self) -> Option<Instant> {
        let start = match (self.phase, self.started) {
            (Phase::Starting, Some(started)) => Some(started + self.waits.init_max),
            _ => None,
        };
        let interrupt = self.interrupt_at.filter(|_| self.prompt.is_some());
        self.open
            .values()
            .filter_map(|open| open.deadline)
            .chain(start)
            .chain(interrupt)
            .min()
    }

    /// The waits that ended by `now`, each once. The caller calls it again
    /// while `deadline` is not after `now`.
    pub fn on_time(&mut self, now: Instant) -> Vec<Step> {
        if self.interrupt_at.is_some_and(|at| at <= now) {
            self.interrupt_at = None;
            if self.prompt.is_some() {
                return vec![Step::Stop];
            }
        }
        let late = self
            .open
            .iter()
            .find(|(_, open)| open.deadline.is_some_and(|deadline| deadline <= now))
            .map(|(id, open)| (*id, open.method));
        if let Some((id, method)) = late {
            self.open.remove(&id);
            if method == SET_CONFIG {
                self.late.insert(id);
                return self.config_answered(None, now);
            }
            if self.phase == Phase::Starting {
                let text = format!("{} did not answer {method} in time.", self.setup.name);
                return self.fail(Failure { text, action: RETRY });
            }
            return Vec::new();
        }
        let start_over = match (self.phase, self.started) {
            (Phase::Starting, Some(started)) => now >= started + self.waits.init_max,
            _ => false,
        };
        if start_over {
            let text = format!("{} did not finish its start in time.", self.setup.name);
            return self.fail(Failure { text, action: RETRY });
        }
        Vec::new()
    }

    /// The process ended. During the handshake, the failure of the start;
    /// else `None`. Nothing is sent after it.
    pub fn ended(&mut self) -> Option<Failure> {
        let starting = self.phase == Phase::Starting;
        self.phase = Phase::Over;
        self.open.clear();
        self.prompt = None;
        self.pending.clear();
        self.interrupt_at = None;
        self.change = None;
        starting.then(|| Failure {
            text: format!(
                "{} ended before its start was done. The log of the engine has what it printed.",
                self.setup.name
            ),
            action: RETRY,
        })
    }

    /// A change of the model and the effort of the chat, with an idle
    /// process (11.3), or before a prompt when the chat changed during a
    /// turn (7.3). `model` and `effort` are the values of the chat now
    /// (empty: the agent's own, and nothing is sent for it). It ends with
    /// one `Step::Configured`: at once when there is nothing to send, else
    /// at the answer, or at the end of `AGENT_INIT_WAIT`.
    /// `FAILED_PRECONDITION` when the process is not ready, a turn runs, or
    /// another change runs.
    pub fn configure(&mut self, model: &str, effort: &str, now: Instant) -> Result<Vec<Step>, EngineError> {
        self.idle()?;
        self.change = Some(Change {
            model: model.to_string(),
            effort: effort.to_string(),
            start: false,
            done: 0,
            asked: None,
        });
        Ok(self.next_change(now))
    }

    /// The `session/prompt` of a turn (7.3), after the note `turn`. Its
    /// answer, at the end of the turn, gives `Step::TurnEnded` (and then
    /// `Step::NotLoggedIn` for an error answer with the words of 7.2); it
    /// has no wait. `journaled`: the blocks for the `sent` record when they
    /// are not `blocks` (a picture). For a plain ACP agent the first prompt
    /// of a session made by this process starts with the block of 15.3.
    /// `FAILED_PRECONDITION` when the process is not ready, a turn runs, or
    /// a change of `configure` runs.
    pub fn prompt(&mut self, blocks: &[Block<'_>], journaled: Option<&[Block<'_>]>) -> Result<Outgoing, EngineError> {
        self.prompt_with_project(blocks, journaled, None)
    }

    /// On a fresh plain session only, send the extended instruction to the agent.
    /// Keep the original instruction and any attachment redactions in the journal.
    pub fn prompt_with_project(
        &mut self,
        blocks: &[Block<'_>],
        journaled: Option<&[Block<'_>]>,
        with_project: Option<&str>,
    ) -> Result<Outgoing, EngineError> {
        self.idle()?;
        let instruction = (self.fresh && !self.setup.instruction.is_empty()).then(|| wire::instruction_text(&self.setup.instruction));
        let extended = with_project.filter(|_| instruction.is_some()).map(wire::instruction_text);
        let with = |blocks: &[Block<'_>], instruction: Option<&str>| -> Vec<u8> {
            let all: Vec<Block<'_>> = instruction.into_iter().map(Block::Text).chain(blocks.iter().cloned()).collect();
            wire::session_prompt(self.next_id, &self.session, &all)
        };
        let line = with(blocks, extended.as_deref().or(instruction.as_deref()));
        let record = journaled
            .or_else(|| extended.is_some().then_some(blocks))
            .map(|copy| with(copy, instruction.as_deref()));
        let id = self.ask(PROMPT, None);
        self.prompt = Some(id);
        self.fresh = false;
        Ok(Outgoing { line, record })
    }

    /// `interrupt_chat` (7.4): with a turn that runs, each pending approval
    /// gets `Step::Cancelled` and the answer `cancelled`, then the
    /// notification `session/cancel`; `AGENT_INTERRUPT_WAIT` runs from the
    /// first one. With no turn: nothing.
    pub fn interrupt(&mut self, now: Instant) -> Vec<Step> {
        if self.prompt.is_none() {
            return Vec::new();
        }
        let mut steps = Vec::new();
        for id in std::mem::take(&mut self.pending) {
            steps.push(Step::Cancelled { id: rpc::id_text(&id) });
            steps.push(write(wire::permission_cancelled(&id)));
        }
        steps.push(write(wire::session_cancel(&self.session)));
        self.interrupt_at.get_or_insert(now + self.waits.interrupt_wait);
        steps
    }

    /// The answer of the owner to the pending request of the agent whose
    /// JSON `id` has this text (9.3): the option ID of a choice, or `None`
    /// for the "Deny" of a request with no usable choice (`cancelled`). The
    /// caller writes the note `approval` first. `None` when the request is
    /// not pending: nothing changes.
    pub fn answer(&mut self, id: &str, option_id: Option<&str>) -> Option<Vec<u8>> {
        let at = self.pending.iter().position(|pending| rpc::id_text(pending) == id)?;
        let pending = self.pending.remove(at);
        Some(match option_id {
            Some(option) => wire::permission_selected(&pending, option),
            None => wire::permission_cancelled(&pending),
        })
    }

    /// The native session, once step 2 answered.
    pub fn session(&self) -> &str {
        &self.session
    }

    /// The answer to `initialize` said `promptCapabilities.image` (3.6).
    pub fn images(&self) -> bool {
        self.images
    }

    /// The newest `configOptions` (7.2), kept also after a failed step 3
    /// (11.2). `Value::Null` before step 2.
    pub fn config_options(&self) -> &Value {
        &self.options
    }

    /// `list_models` of the chat (11.2), from the newest `configOptions`.
    pub fn models(&self) -> pb::ModelList {
        wire::config_models(&self.options)
    }

    /// The handshake is done.
    pub fn ready(&self) -> bool {
        self.phase == Phase::Ready
    }

    /// A `session/prompt` waits for its answer.
    pub fn turn_open(&self) -> bool {
        self.prompt.is_some()
    }

    // ------------------------------------------------------------ inside

    fn idle(&self) -> Result<(), EngineError> {
        let why = if self.phase != Phase::Ready {
            "the agent process is not ready"
        } else if self.prompt.is_some() {
            "a turn of the agent runs"
        } else if self.change.is_some() {
            "a change of the model runs"
        } else {
            return Ok(());
        };
        Err(EngineError::new(ErrorCode::FailedPrecondition, why))
    }

    /// A new host request: its ID, kept open with its wait.
    fn ask(&mut self, method: &'static str, waits_from: Option<Instant>) -> u64 {
        let id = self.next_id;
        self.next_id += 1;
        let deadline = waits_from.map(|now| now + self.waits.init_wait);
        self.open.insert(id, Open { method, deadline });
        id
    }

    fn fail(&mut self, failure: Failure) -> Vec<Step> {
        self.phase = Phase::Over;
        self.open.clear();
        self.change = None;
        vec![Step::Failed(failure)]
    }

    /// The word rule of 7.2 on the message of an error answer: with one of
    /// its words, "<name> is not logged in." with `login`.
    fn login_failure(&self, message: &str) -> Option<Failure> {
        let lower = message.to_lowercase();
        LOGIN_WORDS.iter().any(|word| lower.contains(word)).then(|| Failure {
            text: format!("{} is not logged in.", self.setup.name),
            action: LOGIN,
        })
    }

    /// The failure of an error answer to `initialize` or `session/new`
    /// (7.2): the word rule.
    fn error_failure(&self, message: &str) -> Failure {
        // The decoder shows the message of the agent (8.1): it is not
        // written a second time.
        self.login_failure(message).unwrap_or_else(|| Failure {
            text: format!("{} did not start.", self.setup.name),
            action: RETRY,
        })
    }

    /// A request of the agent (7.6). Each one is answered, so that the agent
    /// never waits for ever: an approval by the owner, every other at once.
    fn agent_request(&mut self, id: &Value, method: &str, message: &Value) -> Vec<Step> {
        if method != "session/request_permission" {
            return vec![write(wire::not_supported(id))];
        }
        // As the decoder reads it: a request with no `sessionId` is of the
        // session of the chat.
        let ours = match message.pointer("/params/sessionId").and_then(Value::as_str) {
            Some(session) => session == self.session,
            None => true,
        };
        if self.prompt.is_some() && ours {
            if !self.pending.contains(id) {
                self.pending.push(id.clone());
            }
            return Vec::new();
        }
        // With no open turn of this session the decoder makes it `raw`, and
        // no card can answer it.
        vec![write(wire::permission_cancelled(id))]
    }

    fn answered(&mut self, id: &Value, answer: Result<&Value, &str>, now: Instant) -> Vec<Step> {
        let Some(number) = id.as_u64() else {
            return Vec::new();
        };
        let Some(open) = self.open.remove(&number) else {
            // A model change that came after its wait: what the agent has now.
            if self.late.remove(&number)
                && let Ok(result) = answer
            {
                self.keep_options(result);
                return vec![Step::LateConfigured {
                    model: current_of(&self.options, MODEL),
                    effort: current_of(&self.options, EFFORT),
                }];
            }
            return Vec::new();
        };
        match open.method {
            INITIALIZE => self.initialized(answer, now),
            SESSION_NEW | SESSION_RESUME | SESSION_LOAD => self.session_up(open.method, answer, now),
            SET_CONFIG => self.config_answered(Some(answer), now),
            PROMPT => {
                self.prompt = None;
                self.pending.clear();
                self.interrupt_at = None;
                // 7.3: an error answer with the words of 7.2 gets the action `login`.
                let login = answer.err().and_then(|message| self.login_failure(message));
                std::iter::once(Step::TurnEnded).chain(login.map(Step::NotLoggedIn)).collect()
            }
            _ => Vec::new(),
        }
    }

    /// The answer to `initialize`: the version, then step 2 (7.2, 7.5).
    fn initialized(&mut self, answer: Result<&Value, &str>, now: Instant) -> Vec<Step> {
        let result = match answer {
            Ok(result) => result,
            Err(message) => {
                let failure = self.error_failure(message);
                return self.fail(failure);
            }
        };
        let version = result.get("protocolVersion").unwrap_or(&Value::Null);
        if version.as_u64() != Some(u64::from(ACP_PROTOCOL_VERSION)) {
            let spoken = version.as_u64().map_or_else(|| version.to_string(), |number| number.to_string());
            let text = format!("This agent speaks version {spoken} of ACP. Bastion speaks version {ACP_PROTOCOL_VERSION}.");
            return self.fail(Failure {
                text,
                action: MANAGE_AGENTS,
            });
        }
        let capabilities = result.get("agentCapabilities").unwrap_or(&Value::Null);
        self.images = capabilities.pointer("/promptCapabilities/image") == Some(&Value::Bool(true));
        let resume = capabilities
            .pointer("/sessionCapabilities/resume")
            .is_some_and(|value| !value.is_null() && *value != Value::Bool(false));
        let load = capabilities.get("loadSession") == Some(&Value::Bool(true));
        let setup = &self.setup;
        let (cwd, servers, session) = (setup.cwd.clone(), setup.mcp_servers.clone(), setup.session.clone());
        let mut steps = Vec::new();
        let line = if !session.is_empty() && resume {
            let id = self.ask(SESSION_RESUME, Some(now));
            wire::session_resume(id, &session, &cwd, &servers)
        } else if !session.is_empty() && load {
            let id = self.ask(SESSION_LOAD, Some(now));
            wire::session_load(id, &session, &cwd, &servers)
        } else {
            if !session.is_empty() {
                steps.push(Step::Notice {
                    level: pb::NoticeLevel::Warning,
                    text: NO_RESUME.to_string(),
                });
            }
            let id = self.ask(SESSION_NEW, Some(now));
            wire::session_new(id, &cwd, &servers)
        };
        steps.push(write(line));
        steps
    }

    /// The answer to step 2: the session, then step 3 (7.2), or the end of
    /// the start of `list_models` (11.2).
    fn session_up(&mut self, method: &str, answer: Result<&Value, &str>, now: Instant) -> Vec<Step> {
        let result = match answer {
            Ok(result) => result,
            Err(message) => {
                let failure = if method == SESSION_NEW {
                    self.error_failure(message)
                } else {
                    // 7.5, with the notice and the button of 5.5.
                    Failure {
                        text: format!("{} could not find the session of this chat.", self.setup.name),
                        action: NEW_SESSION,
                    }
                };
                return self.fail(failure);
            }
        };
        if method == SESSION_NEW {
            match result.get("sessionId").and_then(Value::as_str).filter(|id| !id.is_empty()) {
                Some(id) => {
                    self.session = id.to_string();
                    self.fresh = true;
                }
                None => {
                    let text = format!("{} started no session.", self.setup.name);
                    return self.fail(Failure { text, action: RETRY });
                }
            }
        } else {
            self.session = self.setup.session.clone();
        }
        self.keep_options(result);
        let mut steps = vec![Step::Session { id: self.session.clone() }];
        if self.setup.models_only {
            self.phase = Phase::Ready;
            steps.push(Step::Ready);
            return steps;
        }
        self.change = Some(Change {
            model: self.setup.model.clone(),
            effort: self.setup.effort.clone(),
            start: true,
            done: 0,
            asked: None,
        });
        steps.extend(self.next_change(now));
        steps
    }

    /// Each answer to `session/new`, `session/resume`, `session/load` and
    /// `session/set_config_option` holds the whole list (7.2).
    fn keep_options(&mut self, result: &Value) {
        if let Some(options) = result.get("configOptions") {
            self.options = options.clone();
        }
    }

    /// Step 3 of 7.2, also for `configure`: the model, then the effort of
    /// the options that the model change gave.
    fn next_change(&mut self, now: Instant) -> Vec<Step> {
        let Some(mut change) = self.change.take() else {
            return Vec::new();
        };
        while change.done < 2 {
            let category = if change.done == 0 { MODEL } else { EFFORT };
            change.done += 1;
            let value = change.value(category).to_string();
            match decide(&self.options, category, &value) {
                Decision::Keep => {}
                Decision::Ask(config_id) => {
                    let id = self.ask(SET_CONFIG, Some(now));
                    let line = wire::set_config_option(id, &self.session, &config_id, &value);
                    change.asked = Some(category);
                    self.change = Some(change);
                    return vec![write(line)];
                }
                // After the handshake an effort that the model does not
                // have is set back to empty in the row (11.3).
                Decision::NotListed if category == EFFORT && !change.start => change.effort.clear(),
                Decision::NotListed => {
                    let text = if category == MODEL {
                        format!("{value} is not a model of this agent.")
                    } else {
                        format!("{value} is not an effort of this model.")
                    };
                    return self.refuse(
                        &change,
                        Failure {
                            text,
                            action: CHOOSE_MODEL,
                        },
                    );
                }
            }
        }
        if change.start {
            self.phase = Phase::Ready;
            return vec![Step::Ready];
        }
        vec![Step::Configured(Configured::Applied {
            model: change.model,
            effort: change.effort,
        })]
    }

    /// The answer to a `session/set_config_option`, or `None` at the end of
    /// its wait: the agent took the value when the option has it now.
    fn config_answered(&mut self, answer: Option<Result<&Value, &str>>, now: Instant) -> Vec<Step> {
        let Some(mut change) = self.change.take() else {
            return Vec::new();
        };
        let Some(category) = change.asked.take() else {
            self.change = Some(change);
            return Vec::new();
        };
        let value = change.value(category).to_string();
        if let Some(Ok(result)) = answer {
            self.keep_options(result);
        }
        if !matches!(answer, Some(Ok(_))) || current_of(&self.options, category) != value {
            let what = if category == MODEL { "model" } else { "effort" };
            let text = format!("{} did not take the {what} {value}.", self.setup.name);
            return self.refuse(
                &change,
                Failure {
                    text,
                    action: CHOOSE_MODEL,
                },
            );
        }
        self.change = Some(change);
        self.next_change(now)
    }

    /// A change that failed: in a handshake the start failed (7.2), after
    /// it the row goes back (11.3).
    fn refuse(&mut self, change: &Change, failure: Failure) -> Vec<Step> {
        if change.start {
            return self.fail(failure);
        }
        vec![Step::Configured(Configured::Refused {
            model: current_of(&self.options, MODEL),
            effort: current_of(&self.options, EFFORT),
            failure,
        })]
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    const DEEPSEEK: &str = "opencode/deepseek-v4.1-flash-free";

    fn parsed(line: &[u8]) -> Value {
        serde_json::from_slice(line).expect("a line is JSON")
    }

    fn written(steps: &[Step]) -> Vec<Value> {
        steps
            .iter()
            .filter_map(|step| match step {
                Step::Write(line) => Some(parsed(line)),
                _ => None,
            })
            .collect()
    }

    fn options(model: &str, effort: Option<&str>) -> Value {
        let mut list = vec![json!({"id":"model","category":"model","currentValue":model,"options":[
            {"value":"opencode/big-pickle","name":"Big Pickle"},{"value":DEEPSEEK,"name":"DeepSeek"}]})];
        if let Some(effort) = effort {
            list.push(json!({"id":"effort","category":"thought_level","currentValue":effort,"options":[
                {"value":"low","name":"Low"},{"value":"high","name":"High"}]}));
        }
        Value::Array(list)
    }

    fn initialize_answer(id: u64, capabilities: Value) -> Value {
        json!({"jsonrpc":"2.0","id":id,"result":{"protocolVersion":1,"agentCapabilities":capabilities,"agentInfo":{"version":"1.18.28"}}})
    }

    fn setup() -> Setup {
        Setup {
            name: "OpenCode".to_string(),
            version: "0.1.0".to_string(),
            cwd: "/w".to_string(),
            mcp_servers: vec![wire::hub_server("/bin/bastion", "/root", "chat")],
            ..Setup::default()
        }
    }

    /// A conversation with a clock that the test moves.
    struct Fake {
        conversation: Conversation,
        now: Instant,
    }

    impl Fake {
        fn new(setup: Setup) -> (Fake, Vec<Step>) {
            let now = Instant::now();
            let waits = Waits {
                init_wait: Duration::from_secs(60),
                init_max: Duration::from_secs(180),
                interrupt_wait: Duration::from_secs(15),
            };
            let mut conversation = Conversation::new(setup, waits);
            let steps = conversation.begin(now);
            (Fake { conversation, now }, steps)
        }

        fn agent(&mut self, message: Value) -> Vec<Step> {
            self.conversation.on_line(message.to_string().as_bytes(), self.now)
        }

        fn after(&mut self, wait: Duration) -> Vec<Step> {
            self.now += wait;
            let mut steps = Vec::new();
            while self.conversation.deadline().is_some_and(|deadline| deadline <= self.now) {
                steps.extend(self.conversation.on_time(self.now));
            }
            steps
        }

        /// The handshake of a new session with this `configOptions`.
        fn up(setup: Setup, options: Value) -> (Fake, Vec<Step>) {
            let (mut fake, _) = Fake::new(setup);
            fake.agent(initialize_answer(1, json!({"sessionCapabilities":{"resume":{}}})));
            let steps = fake.agent(json!({"jsonrpc":"2.0","id":2,"result":{"sessionId":"s","configOptions":options}}));
            (fake, steps)
        }
    }

    fn failure(steps: &[Step]) -> &Failure {
        steps
            .iter()
            .find_map(|step| match step {
                Step::Failed(failure) => Some(failure),
                _ => None,
            })
            .unwrap_or_else(|| panic!("no failure in {steps:?}"))
    }

    // ------------------------------------------------------------ 7.1

    #[test]
    fn e60_the_command_line_is_the_program_and_the_rest_of_the_command() {
        let command = vec!["opencode".to_string(), "acp".to_string()];
        assert_eq!(command_line("/opt/bin/opencode", &command), ["/opt/bin/opencode", "acp"]);
        let other = vec!["my-agent".to_string()];
        assert_eq!(command_line("/x/my-agent", &other), ["/x/my-agent"], "no argument is added");
    }

    #[test]
    fn e60_debug_config_and_debug_agent_take_the_program_alone() {
        assert_eq!(debug_config_command("/o"), ["/o", "debug", "config"]);
        assert_eq!(
            debug_agent_command("/o", "build").expect("a name"),
            ["/o", "debug", "agent", "build"]
        );
        assert_eq!(debug_agent_command("/o", "--help"), None, "a name that would be a flag");
        assert_eq!(debug_agent_command("/o", "-x"), None);
        assert_eq!(debug_agent_command("/o", "a-b").map(|args| args.len()), Some(4));
    }

    /// The value of `OPENCODE_CONFIG_CONTENT` (the variable itself is put
    /// last by `agent_check::chat_env`, whose tests hold it: E61 round 2,
    /// item 6).
    #[test]
    fn e60_the_config_variable_is_the_one_of_opencode_config() {
        let servers = vec!["gitnexus".to_string()];
        let agents = vec!["review".to_string()];
        let content = wire::opencode_config(&wire::OpencodeConfig {
            servers: &servers,
            agents: &agents,
            instruction_file: "/root/state/chats/c/instruction.md",
        });
        assert_eq!(wire::CONFIG_VARIABLE, "OPENCODE_CONFIG_CONTENT");
        let value = parsed(content.as_bytes());
        assert_eq!(value["mcp"], json!({"gitnexus":{"enabled":false}}));
        assert_eq!(value["permission"], json!({"bash":"ask","edit":"ask"}));
        assert_eq!(value["instructions"], json!(["/root/state/chats/c/instruction.md"]));
        let names: Vec<&String> = value["agent"].as_object().expect("agent").keys().collect();
        assert_eq!(names, ["build", "explore", "general", "plan", "review"]);
    }

    #[test]
    fn e60_the_rules_of_debug_agent_are_read_in_their_order() {
        let output = br#"{"name":"build","permission":[
            {"permission":"*","pattern":"*","action":"allow"},
            {"permission":"bash","pattern":"*","action":"ask"},
            {"permission":"edit","pattern":"*","action":"ask"}],"tools":{}}"#;
        let rules = parse_agent_rules(output).expect("rules");
        assert_eq!(rules.len(), 3);
        assert_eq!(rules[0].permission, "*");
        assert_eq!(rules[0].pattern.as_deref(), Some("*"));
        assert!(agent_asks(output));
        // What cannot be read fails the check.
        assert!(!agent_asks(b"not json"));
        assert!(!agent_asks(br#"{"permission":{"bash":"ask"}}"#));
        assert!(!agent_asks(br#"{"permission":[{"permission":"bash","pattern":"*"}]}"#));
        assert!(!agent_asks(br#"{"permission":[{"permission":"bash","pattern":5,"action":"ask"}]}"#));
        assert!(!agent_asks(br#"{"permission":[]}"#), "no rule for bash");
    }

    /// The rules of the engine (`ask` for `bash` and `edit`, pattern `*`),
    /// then `more`, as `debug agent` prints them.
    fn after_ask(more: &str) -> Vec<u8> {
        format!(
            r#"{{"name":"build","permission":[{{"permission":"bash","pattern":"*","action":"ask"}},{{"permission":"edit","pattern":"*","action":"ask"}}{more}]}}"#
        )
        .into_bytes()
    }

    #[test]
    fn e60_a_later_narrow_allow_fails_the_check() {
        // The lead's run: `git *` after the `ask` lets `git` run with no card.
        assert!(!agent_asks(&after_ask(
            r#",{"permission":"bash","pattern":"git *","action":"allow"}"#
        )));
        assert!(!agent_asks(&after_ask(
            r#",{"permission":"edit","pattern":"src/*","action":"allow"}"#
        )));
        // A later `allow` of another permission does not count.
        assert!(agent_asks(&after_ask(
            r#",{"permission":"webfetch","pattern":"*","action":"allow"}"#
        )));
        assert!(agent_asks(&after_ask("")));
    }

    #[test]
    fn e60_a_later_narrow_ask_or_deny_keeps_the_check() {
        assert!(agent_asks(&after_ask(r#",{"permission":"bash","pattern":"rm *","action":"ask"}"#)));
        assert!(agent_asks(&after_ask(r#",{"permission":"bash","pattern":"rm *","action":"deny"}"#)));
        // A later rule with the pattern `*` is the last one: `allow` fails.
        assert!(!agent_asks(&after_ask(r#",{"permission":"bash","pattern":"*","action":"allow"}"#)));
    }

    #[test]
    fn e60_a_star_permission_counts_for_bash_and_for_edit() {
        // After the rules of the engine, a `*` that allows wins (the third checker).
        assert!(!agent_asks(&after_ask(r#",{"permission":"*","pattern":"*","action":"allow"}"#)));
        assert!(agent_asks(&after_ask(r#",{"permission":"*","pattern":"*","action":"ask"}"#)));
        assert!(!agent_asks(&after_ask(r#",{"permission":"b?sh","pattern":"x","action":"allow"}"#)));
    }

    #[test]
    fn e60_a_rule_with_no_pattern_is_not_the_rule_for_every_command() {
        // No rule with the pattern `*`: no last rule, so not `ask`.
        assert!(!agent_asks(
            br#"{"permission":[{"permission":"bash","action":"ask"},{"permission":"edit","action":"ask"}]}"#
        ));
        // And one after the `ask` that allows still counts as an `allow`.
        assert!(!agent_asks(&after_ask(r#",{"permission":"bash","action":"allow"}"#)));
        assert!(agent_asks(&after_ask(r#",{"permission":"bash","action":"ask"}"#)));
    }

    #[test]
    fn e60_an_edit_rule_that_only_matches_through_a_star() {
        let star_ask =
            br#"{"permission":[{"permission":"*","pattern":"*","action":"ask"},{"permission":"bash","pattern":"*","action":"ask"}]}"#;
        assert!(agent_asks(star_ask), "edit has its `ask` through `*`");
        let star_allow =
            br#"{"permission":[{"permission":"*","pattern":"*","action":"allow"},{"permission":"bash","pattern":"*","action":"ask"}]}"#;
        assert!(!agent_asks(star_allow), "edit has `allow` through `*`");
        let no_edit = br#"{"permission":[{"permission":"bash","pattern":"*","action":"ask"}]}"#;
        assert!(!agent_asks(no_edit), "no rule for edit");
    }

    #[test]
    fn e60_the_failures_of_debug_config_and_debug_agent() {
        assert_eq!(
            config_failure("OpenCode").text,
            "Bastion could not read the MCP servers of OpenCode."
        );
        assert_eq!(config_failure("OpenCode").action, RETRY);
        let agent = agent_failure("build");
        assert!(
            agent
                .text
                .starts_with("The agent build of your OpenCode config allows commands or edits")
        );
        assert_eq!(agent.action, FIX_ON_HOST);
    }

    // ------------------------------------------------------------ 7.2

    #[test]
    fn e60_the_handshake_of_a_new_session_sets_the_model_then_the_effort() {
        let mut with_model = setup();
        with_model.model = DEEPSEEK.to_string();
        with_model.effort = "high".to_string();
        let (mut fake, steps) = Fake::new(with_model);
        let sent = written(&steps);
        assert_eq!(sent[0]["method"], "initialize");
        assert_eq!(sent[0]["id"], 1);
        assert_eq!(
            sent[0]["params"]["clientInfo"],
            json!({"name":"bastion","title":"Bastion","version":"0.1.0"})
        );

        let steps = fake.agent(initialize_answer(
            1,
            json!({"loadSession":true,"promptCapabilities":{"image":true}}),
        ));
        let sent = written(&steps);
        assert_eq!(sent[0]["method"], "session/new");
        assert_eq!(sent[0]["id"], 2);
        assert_eq!(sent[0]["params"]["cwd"], "/w");
        assert_eq!(sent[0]["params"]["mcpServers"][0]["name"], "bastion");
        assert!(fake.conversation.images());

        let steps =
            fake.agent(json!({"jsonrpc":"2.0","id":2,"result":{"sessionId":"s1","configOptions":options("opencode/big-pickle", None)}}));
        assert_eq!(steps[0], Step::Session { id: "s1".to_string() });
        let sent = written(&steps);
        assert_eq!(sent[0]["params"], json!({"sessionId":"s1","configId":"model","value":DEEPSEEK}));
        assert_eq!(sent[0]["id"], 3);
        assert!(!fake.conversation.ready());

        // The effort option comes with the model (README of the recordings).
        let steps = fake.agent(json!({"jsonrpc":"2.0","id":3,"result":{"configOptions":options(DEEPSEEK, Some("low"))}}));
        let sent = written(&steps);
        assert_eq!(sent[0]["params"], json!({"sessionId":"s1","configId":"effort","value":"high"}));
        let steps = fake.agent(json!({"jsonrpc":"2.0","id":4,"result":{"configOptions":options(DEEPSEEK, Some("high"))}}));
        assert_eq!(steps, [Step::Ready]);
        assert!(fake.conversation.ready());
        assert_eq!(fake.conversation.models().efforts, ["low", "high"]);
    }

    #[test]
    fn e60_with_the_model_of_the_session_nothing_is_sent() {
        let mut same = setup();
        same.model = "opencode/big-pickle".to_string();
        let (fake, steps) = Fake::up(same, options("opencode/big-pickle", None));
        assert_eq!(steps, [Step::Session { id: "s".to_string() }, Step::Ready]);
        assert!(fake.conversation.ready());
    }

    #[test]
    fn e60_a_model_that_the_option_does_not_list_fails_the_start_with_nothing_sent() {
        let mut other = setup();
        other.model = "openai/gpt-9".to_string();
        let (fake, steps) = Fake::up(other, options("opencode/big-pickle", None));
        assert!(written(&steps).is_empty(), "{steps:?}");
        let failed = failure(&steps);
        assert_eq!(failed.text, "openai/gpt-9 is not a model of this agent.");
        assert_eq!(failed.action, CHOOSE_MODEL);
        // The list of step 2 is kept for `list_models` (11.2).
        assert_eq!(fake.conversation.models().models.len(), 2);
        assert_eq!(fake.conversation.deadline(), None, "nothing waits after a failure");
    }

    #[test]
    fn e60_an_effort_that_the_model_does_not_list_fails_the_start() {
        let mut other = setup();
        other.effort = "max".to_string();
        let (_, steps) = Fake::up(other, options("opencode/big-pickle", Some("low")));
        assert_eq!(failure(&steps).text, "max is not an effort of this model.");
        assert_eq!(failure(&steps).action, CHOOSE_MODEL);
        // No effort option at all: the same.
        let mut none = setup();
        none.effort = "high".to_string();
        let (_, steps) = Fake::up(none, options("opencode/big-pickle", None));
        assert_eq!(failure(&steps).action, CHOOSE_MODEL);
    }

    #[test]
    fn e60_a_model_change_that_the_agent_refuses_in_the_handshake_fails_the_start() {
        let mut with_model = setup();
        with_model.model = DEEPSEEK.to_string();
        let (mut fake, _) = Fake::up(with_model.clone(), options("opencode/big-pickle", None));
        let steps = fake.agent(json!({"jsonrpc":"2.0","id":3,"error":{"code":-32000,"message":"no"}}));
        assert_eq!(failure(&steps).text, format!("OpenCode did not take the model {DEEPSEEK}."));
        assert_eq!(failure(&steps).action, CHOOSE_MODEL);
        // An answer that still has the old model: the same.
        let (mut fake, _) = Fake::up(with_model, options("opencode/big-pickle", None));
        let steps = fake.agent(json!({"jsonrpc":"2.0","id":3,"result":{"configOptions":options("opencode/big-pickle", None)}}));
        assert_eq!(failure(&steps).action, CHOOSE_MODEL);
    }

    #[test]
    fn e60_another_version_of_acp_does_not_start() {
        let (mut fake, _) = Fake::new(setup());
        let steps = fake.agent(json!({"jsonrpc":"2.0","id":1,"result":{"protocolVersion":2}}));
        assert_eq!(
            *failure(&steps),
            Failure {
                text: "This agent speaks version 2 of ACP. Bastion speaks version 1.".to_string(),
                action: MANAGE_AGENTS
            }
        );
        assert!(written(&steps).is_empty());
        // Nothing more is sent after a failure.
        assert!(fake.agent(json!({"jsonrpc":"2.0","id":2,"result":{"sessionId":"s"}})).is_empty());
    }

    #[test]
    fn e60_an_error_answer_with_the_words_of_a_login_asks_for_a_login() {
        for message in ["Authentication required", "Please LOGIN first", "missing API key"] {
            let (mut fake, _) = Fake::new(setup());
            let steps = fake.agent(json!({"jsonrpc":"2.0","id":1,"error":{"code":-32000,"message":message}}));
            assert_eq!(failure(&steps).text, "OpenCode is not logged in.");
            assert_eq!(failure(&steps).action, LOGIN);
        }
        let (mut fake, _) = Fake::new(setup());
        fake.agent(initialize_answer(1, json!({})));
        let steps = fake.agent(json!({"jsonrpc":"2.0","id":2,"error":{"code":-32000,"message":"The disk is full"}}));
        assert_eq!(failure(&steps).text, "OpenCode did not start.", "the decoder shows the message");
        assert_eq!(failure(&steps).action, RETRY);
    }

    #[test]
    fn e60_each_request_of_the_handshake_has_its_wait_and_the_whole_has_its_own() {
        let (mut fake, _) = Fake::new(setup());
        assert_eq!(fake.conversation.deadline(), Some(fake.now + Duration::from_secs(60)));
        assert!(fake.after(Duration::from_secs(59)).is_empty());
        fake.agent(initialize_answer(1, json!({})));
        // The wait of `session/new` counts from its own request.
        assert!(fake.after(Duration::from_secs(59)).is_empty());
        let steps = fake.after(Duration::from_secs(1));
        assert_eq!(
            *failure(&steps),
            Failure {
                text: "OpenCode did not answer session/new in time.".to_string(),
                action: RETRY
            }
        );

        // Each answer just in time, and the whole over AGENT_INIT_MAX.
        let mut slow = setup();
        slow.model = DEEPSEEK.to_string();
        slow.effort = "high".to_string();
        let (mut fake, _) = Fake::new(slow);
        fake.after(Duration::from_secs(59));
        fake.agent(initialize_answer(1, json!({})));
        fake.after(Duration::from_secs(59));
        fake.agent(json!({"jsonrpc":"2.0","id":2,"result":{"sessionId":"s","configOptions":options("opencode/big-pickle", None)}}));
        fake.after(Duration::from_secs(59));
        fake.agent(json!({"jsonrpc":"2.0","id":3,"result":{"configOptions":options(DEEPSEEK, Some("low"))}}));
        assert!(fake.after(Duration::from_secs(2)).is_empty(), "179 seconds");
        let steps = fake.after(Duration::from_secs(1));
        assert_eq!(failure(&steps).text, "OpenCode did not finish its start in time.");
        assert_eq!(failure(&steps).action, RETRY);
    }

    #[test]
    fn e60_the_start_of_list_models_ends_after_step_two() {
        let mut models = setup();
        models.models_only = true;
        models.model = "not/listed".to_string();
        let (fake, steps) = Fake::up(models, options("opencode/big-pickle", Some("low")));
        assert_eq!(steps, [Step::Session { id: "s".to_string() }, Step::Ready]);
        assert_eq!(fake.conversation.models().models[1].id, DEEPSEEK);
        assert_eq!(fake.conversation.deadline(), None);
    }

    #[test]
    fn e60_the_end_of_the_process_in_the_handshake_is_a_failed_start() {
        let (mut fake, _) = Fake::new(setup());
        let failed = fake.conversation.ended().expect("a failure");
        assert_eq!(failed.action, RETRY);
        let (mut fake, _) = Fake::up(setup(), options("m", None));
        assert_eq!(fake.conversation.ended(), None, "a ready process ends with no failure");
    }

    // ------------------------------------------------------------ 7.5

    #[test]
    fn e60_resume_then_load_then_a_new_session_with_its_warning() {
        let mut known = setup();
        known.session = "old".to_string();
        let first = |capabilities: Value| {
            let (mut fake, _) = Fake::new(known.clone());
            let steps = fake.agent(initialize_answer(1, capabilities));
            (fake, steps)
        };
        let (_, steps) = first(json!({"loadSession":true,"sessionCapabilities":{"resume":{}}}));
        let sent = written(&steps);
        assert_eq!(sent[0]["method"], "session/resume");
        assert_eq!(sent[0]["params"]["sessionId"], "old");
        assert_eq!(sent[0]["params"]["cwd"], "/w");
        assert_eq!(sent[0]["params"]["mcpServers"][0]["name"], "bastion");

        let (_, steps) = first(json!({"loadSession":true,"sessionCapabilities":{}}));
        assert_eq!(written(&steps)[0]["method"], "session/load");

        let (mut fake, steps) = first(json!({"loadSession":false}));
        assert_eq!(
            steps[0],
            Step::Notice {
                level: pb::NoticeLevel::Warning,
                text: NO_RESUME.to_string()
            }
        );
        assert_eq!(written(&steps)[0]["method"], "session/new");
        let steps = fake.agent(json!({"jsonrpc":"2.0","id":2,"result":{"sessionId":"new"}}));
        assert_eq!(steps[0], Step::Session { id: "new".to_string() });
    }

    #[test]
    fn e60_a_resume_that_the_agent_refuses_asks_for_a_new_session() {
        let mut known = setup();
        known.session = "gone".to_string();
        let (mut fake, _) = Fake::new(known);
        fake.agent(initialize_answer(1, json!({"sessionCapabilities":{"resume":{}}})));
        let steps = fake.agent(json!({"jsonrpc":"2.0","id":2,"error":{"code":-32602,"message":"Session not found: login"}}));
        assert_eq!(
            *failure(&steps),
            Failure {
                text: "OpenCode could not find the session of this chat.".to_string(),
                action: NEW_SESSION
            }
        );
    }

    #[test]
    fn e60_a_resumed_session_keeps_its_id_and_its_model() {
        let mut known = setup();
        known.session = "ses_1".to_string();
        known.model = DEEPSEEK.to_string();
        let (mut fake, _) = Fake::new(known);
        fake.agent(initialize_answer(1, json!({"sessionCapabilities":{"resume":{}}})));
        let steps = fake.agent(json!({"jsonrpc":"2.0","id":2,"result":{"configOptions":options(DEEPSEEK, Some("low"))}}));
        assert_eq!(steps, [Step::Session { id: "ses_1".to_string() }, Step::Ready]);
        assert_eq!(fake.conversation.session(), "ses_1");
    }

    // ------------------------------------------------------------ 7.3, 7.4, 7.6

    #[test]
    fn e60_a_prompt_is_open_for_the_whole_turn_with_no_wait() {
        let (mut fake, _) = Fake::up(setup(), options("m", None));
        let sent = fake.conversation.prompt(&[Block::Text("hi")], None).expect("a prompt");
        let line = parsed(&sent.line);
        assert_eq!(line["method"], "session/prompt");
        assert_eq!(line["id"], 3);
        assert_eq!(line["params"], json!({"sessionId":"s","prompt":[{"type":"text","text":"hi"}]}));
        assert_eq!(sent.record, None);
        assert_eq!(fake.conversation.deadline(), None, "the end of a turn has no wait");
        assert!(fake.after(Duration::from_secs(3_600)).is_empty());
        assert!(fake.conversation.prompt(&[Block::Text("again")], None).is_err(), "a turn runs");
        let steps = fake.agent(json!({"jsonrpc":"2.0","id":3,"result":{"stopReason":"end_turn"}}));
        assert_eq!(steps, [Step::TurnEnded]);
        assert!(!fake.conversation.turn_open());
        // The IDs of host requests go on in the process.
        let next = fake.conversation.prompt(&[Block::Text("two")], None).expect("a prompt");
        assert_eq!(parsed(&next.line)["id"], 4);
    }

    #[test]
    fn e60_a_picture_has_its_data_only_in_the_line() {
        let (mut fake, _) = Fake::up(setup(), options("m", None));
        let line = [
            Block::Image {
                mime_type: "image/png",
                data: "AAAA",
            },
            Block::Text(".context/attachments/1/a.png"),
        ];
        let record = [
            Block::Image {
                mime_type: "image/png",
                data: "3 bytes, in .context/attachments/1/a.png",
            },
            Block::Text(".context/attachments/1/a.png"),
        ];
        let sent = fake.conversation.prompt(&line, Some(&record)).expect("a prompt");
        assert_eq!(parsed(&sent.line)["params"]["prompt"][0]["data"], "AAAA");
        let journaled = parsed(sent.record.as_deref().expect("a record"));
        assert_eq!(journaled["params"]["prompt"][0]["data"], "3 bytes, in .context/attachments/1/a.png");
        assert_eq!(journaled["id"], parsed(&sent.line)["id"]);
    }

    #[test]
    fn e60_a_plain_agent_gets_the_instruction_in_the_first_prompt_of_a_new_session() {
        let mut plain = setup();
        plain.instruction = "Branch: main".to_string();
        let (mut fake, _) = Fake::up(plain.clone(), options("m", None));
        let first = parsed(&fake.conversation.prompt(&[Block::Text("hi")], None).expect("a prompt").line);
        assert_eq!(
            first["params"]["prompt"],
            json!([{"type":"text","text":"<bastion>\nBranch: main\n</bastion>"},{"type":"text","text":"hi"}])
        );
        fake.agent(json!({"jsonrpc":"2.0","id":3,"result":{"stopReason":"end_turn"}}));
        let second = parsed(&fake.conversation.prompt(&[Block::Text("two")], None).expect("a prompt").line);
        assert_eq!(second["params"]["prompt"], json!([{"type":"text","text":"two"}]));
        // A resumed session had its instruction already.
        plain.session = "old".to_string();
        let (mut fake, _) = Fake::new(plain);
        fake.agent(initialize_answer(1, json!({"sessionCapabilities":{"resume":{}}})));
        fake.agent(json!({"jsonrpc":"2.0","id":2,"result":{}}));
        let resumed = parsed(&fake.conversation.prompt(&[Block::Text("hi")], None).expect("a prompt").line);
        assert_eq!(resumed["params"]["prompt"], json!([{"type":"text","text":"hi"}]));
    }

    #[test]
    fn e4492_plain_start_preserves_the_preference_only_on_the_wire() -> Result<(), EngineError> {
        let mut plain = setup();
        plain.instruction = "Branch: main".into();
        let extended = Some("Branch: main\n\nProject instructions:\nUse the guide.");
        let blocks = [Block::Text("first")];
        let (mut fake, _) = Fake::up(plain.clone(), options("m", None));
        let sent = fake.conversation.prompt_with_project(&blocks, None, extended)?;
        let live = parsed(&sent.line);
        let saved = parsed(
            sent.record
                .as_deref()
                .ok_or_else(|| EngineError::invalid("missing prompt record"))?,
        );
        assert_eq!(
            live["params"]["prompt"][0]["text"],
            "<bastion>\nBranch: main\n\nProject instructions:\nUse the guide.\n</bastion>"
        );
        assert_eq!(saved["params"]["prompt"][0]["text"], "<bastion>\nBranch: main\n</bastion>");
        assert_eq!(live["id"], saved["id"]);
        assert_eq!(live["params"]["prompt"][1], saved["params"]["prompt"][1]);
        fake.agent(json!({"jsonrpc":"2.0","id":live["id"],"result":{"stopReason":"end_turn"}}));
        let later = fake.conversation.prompt_with_project(&blocks, None, extended)?;
        assert!(later.record.is_none());
        assert_eq!(parsed(&later.line)["params"]["prompt"], json!([{"type":"text","text":"first"}]));

        plain.session = "resumed".into();
        let (mut fake, _) = Fake::new(plain);
        fake.agent(initialize_answer(1, json!({"sessionCapabilities":{"resume":{}}})));
        fake.agent(json!({"jsonrpc":"2.0","id":2,"result":{}}));
        let resumed = fake.conversation.prompt_with_project(&blocks, None, extended)?;
        assert!(resumed.record.is_none());
        assert_eq!(parsed(&resumed.line)["params"]["prompt"], json!([{"type":"text","text":"first"}]));
        Ok(())
    }

    #[test]
    fn e4492_private_plain_instruction_keeps_image_redaction() -> Result<(), EngineError> {
        let mut plain = setup();
        plain.instruction = "Branch: main".into();
        let (mut fake, _) = Fake::up(plain, options("m", None));
        let sent = fake.conversation.prompt_with_project(
            &[Block::Image {
                mime_type: "image/png",
                data: "AAAA",
            }],
            Some(&[Block::Image {
                mime_type: "image/png",
                data: "3 bytes",
            }]),
            Some("Branch: main\n\nProject instructions:\nUse the guide."),
        )?;
        let saved = parsed(sent.record.as_deref().ok_or_else(|| EngineError::invalid("missing image record"))?);
        assert_eq!(saved["params"]["prompt"][0]["text"], "<bastion>\nBranch: main\n</bastion>");
        assert_eq!(saved["params"]["prompt"][1]["data"], "3 bytes");
        assert_eq!(parsed(&sent.line)["params"]["prompt"][1]["data"], "AAAA");
        Ok(())
    }

    #[test]
    fn e60_the_requests_of_the_agent_are_answered() {
        let (mut fake, _) = Fake::up(setup(), options("m", None));
        // fs and terminal: the error of 7.6, at once.
        for method in ["fs/write_text_file", "fs/read_text_file", "terminal/create", "x/unknown"] {
            let steps = fake.agent(json!({"jsonrpc":"2.0","id":7,"method":method,"params":{"sessionId":"s"}}));
            assert_eq!(
                written(&steps),
                [json!({"jsonrpc":"2.0","id":7,"error":{"code":-32601,"message":"not supported by this host"}})]
            );
        }
        // A permission request with no open turn: cancelled at once.
        let ask = |id: Value, session: &str| json!({"jsonrpc":"2.0","id":id,"method":"session/request_permission","params":{"sessionId":session,"options":[]}});
        let steps = fake.agent(ask(json!(0), "s"));
        assert_eq!(
            written(&steps),
            [json!({"jsonrpc":"2.0","id":0,"result":{"outcome":{"outcome":"cancelled"}}})]
        );
        // In a turn it waits for the owner; of another session it does not.
        fake.conversation.prompt(&[Block::Text("go")], None).expect("a prompt");
        assert!(fake.agent(ask(json!("a"), "s")).is_empty());
        assert_eq!(
            written(&fake.agent(ask(json!(1), "other")))[0]["result"]["outcome"]["outcome"],
            "cancelled"
        );
        assert_eq!(fake.conversation.answer("1", Some("once")), None, "not pending");
        let line = fake.conversation.answer("\"a\"", Some("once")).expect("pending");
        assert_eq!(
            parsed(&line),
            json!({"jsonrpc":"2.0","id":"a","result":{"outcome":{"outcome":"selected","optionId":"once"}}})
        );
        assert_eq!(fake.conversation.answer("\"a\"", Some("once")), None, "answered once");
        // With no `sessionId` it is of the chat, as the decoder reads it; a
        // request with no usable choice is answered `cancelled` (9.3).
        assert!(
            fake.agent(json!({"jsonrpc":"2.0","id":2,"method":"session/request_permission","params":{}}))
                .is_empty()
        );
        let deny = fake.conversation.answer("2", None).expect("pending");
        assert_eq!(
            parsed(&deny),
            json!({"jsonrpc":"2.0","id":2,"result":{"outcome":{"outcome":"cancelled"}}})
        );
    }

    #[test]
    fn e60_an_interrupt_cancels_the_pending_approvals_then_the_turn() {
        let (mut fake, _) = Fake::up(setup(), options("m", None));
        assert!(fake.conversation.interrupt(fake.now).is_empty(), "no turn: nothing");
        fake.conversation.prompt(&[Block::Text("go")], None).expect("a prompt");
        fake.agent(json!({"jsonrpc":"2.0","id":0,"method":"session/request_permission","params":{"sessionId":"s"}}));
        let steps = fake.conversation.interrupt(fake.now);
        assert_eq!(steps[0], Step::Cancelled { id: "0".to_string() });
        assert_eq!(
            written(&steps),
            [
                json!({"jsonrpc":"2.0","id":0,"result":{"outcome":{"outcome":"cancelled"}}}),
                json!({"jsonrpc":"2.0","method":"session/cancel","params":{"sessionId":"s"}}),
            ]
        );
        assert_eq!(fake.conversation.answer("0", Some("once")), None, "it is not pending any more");
        // A second interrupt does not move the wait.
        fake.now += Duration::from_secs(10);
        fake.conversation.interrupt(fake.now);
        assert!(fake.after(Duration::from_secs(4)).is_empty());
        assert_eq!(fake.after(Duration::from_secs(1)), [Step::Stop]);
        assert!(fake.after(Duration::from_secs(60)).is_empty(), "once");
    }

    #[test]
    fn e60_a_turn_that_ends_in_time_after_an_interrupt_stops_nothing() {
        let (mut fake, _) = Fake::up(setup(), options("m", None));
        fake.conversation.prompt(&[Block::Text("go")], None).expect("a prompt");
        fake.conversation.interrupt(fake.now);
        let steps = fake.agent(json!({"jsonrpc":"2.0","id":3,"result":{"stopReason":"cancelled"}}));
        assert_eq!(steps, [Step::TurnEnded]);
        assert_eq!(fake.conversation.deadline(), None);
        assert!(fake.after(Duration::from_secs(60)).is_empty());
    }

    #[test]
    fn e60_an_error_answer_to_a_prompt_with_the_words_of_a_login_asks_for_a_login() {
        let (mut fake, _) = Fake::up(setup(), options("m", None));
        fake.conversation.prompt(&[Block::Text("go")], None).expect("a prompt");
        let steps = fake.agent(json!({"jsonrpc":"2.0","id":3,"error":{"code":-32000,"message":"Unauthorized: run opencode auth login"}}));
        assert_eq!(
            steps,
            [
                Step::TurnEnded,
                Step::NotLoggedIn(Failure {
                    text: "OpenCode is not logged in.".to_string(),
                    action: LOGIN
                })
            ]
        );
        assert!(!fake.conversation.turn_open());
        // Any other error answer only ends the turn: the decoder shows its words.
        fake.conversation.prompt(&[Block::Text("again")], None).expect("a prompt");
        let steps = fake.agent(json!({"jsonrpc":"2.0","id":4,"error":{"code":-32000,"message":"The model is overloaded"}}));
        assert_eq!(steps, [Step::TurnEnded]);
    }

    // ------------------------------------------------------------ 11.3

    #[test]
    fn e60_a_change_after_the_handshake_is_applied() {
        let (mut fake, _) = Fake::up(setup(), options("opencode/big-pickle", None));
        let steps = fake.conversation.configure("", "", fake.now).expect("idle");
        assert_eq!(
            steps,
            [Step::Configured(Configured::Applied {
                model: String::new(),
                effort: String::new()
            })]
        );
        let steps = fake.conversation.configure(DEEPSEEK, "max", fake.now).expect("idle");
        assert_eq!(written(&steps)[0]["params"]["value"], DEEPSEEK);
        assert!(fake.conversation.configure(DEEPSEEK, "", fake.now).is_err(), "one change at a time");
        assert!(
            fake.conversation.prompt(&[Block::Text("hi")], None).is_err(),
            "the prompt waits for the change"
        );
        // The new model has no effort `max`: it is set back to empty (11.3).
        let steps = fake.agent(json!({"jsonrpc":"2.0","id":3,"result":{"configOptions":options(DEEPSEEK, Some("low"))}}));
        assert_eq!(
            steps,
            [Step::Configured(Configured::Applied {
                model: DEEPSEEK.to_string(),
                effort: String::new()
            })]
        );
    }

    #[test]
    fn e60_a_change_with_no_answer_in_time_goes_back_to_what_the_agent_has() {
        let (mut fake, _) = Fake::up(setup(), options("opencode/big-pickle", Some("low")));
        let steps = fake.conversation.configure(DEEPSEEK, "", fake.now).expect("idle");
        assert_eq!(written(&steps).len(), 1);
        assert!(fake.after(Duration::from_secs(59)).is_empty());
        let steps = fake.after(Duration::from_secs(1));
        assert_eq!(
            steps,
            [Step::Configured(Configured::Refused {
                model: "opencode/big-pickle".to_string(),
                effort: "low".to_string(),
                failure: Failure {
                    text: format!("OpenCode did not take the model {DEEPSEEK}."),
                    action: CHOOSE_MODEL
                }
            })]
        );
        assert!(
            fake.conversation.prompt(&[Block::Text("hi")], None).is_ok(),
            "the process is idle again"
        );
        // The late answer still says what the agent has now.
        fake.agent(json!({"jsonrpc":"2.0","id":3,"result":{"configOptions":options(DEEPSEEK, None)}}));
        assert_eq!(current_of(fake.conversation.config_options(), MODEL), DEEPSEEK);
    }

    #[test]
    fn e60_a_late_answer_to_a_change_says_what_the_agent_has() {
        let (mut fake, _) = Fake::up(setup(), options("opencode/big-pickle", Some("low")));
        fake.conversation.configure(DEEPSEEK, "", fake.now).expect("idle");
        let refused = fake.after(Duration::from_secs(60));
        assert!(matches!(refused[..], [Step::Configured(Configured::Refused { .. })]), "{refused:?}");
        let steps = fake.agent(json!({"jsonrpc":"2.0","id":3,"result":{"configOptions":options(DEEPSEEK, Some("high"))}}));
        assert_eq!(
            steps,
            [Step::LateConfigured {
                model: DEEPSEEK.to_string(),
                effort: "high".to_string()
            }]
        );
        assert!(
            fake.agent(json!({"jsonrpc":"2.0","id":3,"result":{"configOptions":options("x", None)}}))
                .is_empty(),
            "once"
        );
        // A late error answer: the agent did not take it, and nothing changes.
        fake.conversation.configure("opencode/big-pickle", "", fake.now).expect("idle");
        fake.after(Duration::from_secs(60));
        assert!(
            fake.agent(json!({"jsonrpc":"2.0","id":4,"error":{"code":-1,"message":"no"}}))
                .is_empty()
        );
    }

    #[test]
    fn e60_a_change_to_a_model_that_is_not_listed_or_refused_goes_back() {
        let (mut fake, _) = Fake::up(setup(), options("opencode/big-pickle", None));
        let steps = fake.conversation.configure("x/none", "", fake.now).expect("idle");
        assert!(written(&steps).is_empty());
        let Step::Configured(Configured::Refused { model, failure, .. }) = &steps[0] else {
            panic!("{steps:?}");
        };
        assert_eq!(model, "opencode/big-pickle");
        assert_eq!(failure.text, "x/none is not a model of this agent.");
        let steps = fake.conversation.configure(DEEPSEEK, "", fake.now).expect("idle");
        let id = written(&steps)[0]["id"].clone();
        let steps = fake.agent(json!({"jsonrpc":"2.0","id":id,"error":{"code":-1,"message":"no"}}));
        assert!(matches!(&steps[0], Step::Configured(Configured::Refused { failure, .. }) if failure.action == CHOOSE_MODEL));
    }
}
