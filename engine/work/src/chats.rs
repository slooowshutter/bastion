//! Card E37. The session manager: the chats of the engine, one agent
//! process for each chat that runs, the queue of prompts, the approvals,
//! and the events of the `session:` streams (CONTRACTS-3.md sections 3, 6,
//! 7, 8 and 11).
//!
//! One path for everything that enters a chat: `Engine::record`. It writes
//! the record into the journal, gives it to the decoder, numbers the stored
//! events and sends them to the subscribers. So the live chat and the chat
//! that is read again from the journal are the same events.
//!
//! The manager is a state machine. One reader task for each agent process
//! takes its lines and calls `record`. No code waits for a frame while it
//! holds the lock of a chat, and none writes to a pipe with it: a line for
//! the agent goes to the writer task of its process. The lock is held over
//! a checkpoint (some git commands), so that its note has its place between
//! two frames.
//!
//! The parts: `start.rs` reads every chat at the start of the engine (6.5),
//! `read.rs` reads stored events from the journal (`read_events`, the
//! subscribe, the usage rows), `checkpoints.rs` keeps the rows of the
//! checkpoints (section 10), `accounts.rs` has the accounts of a chat: the
//! copy of a transcript and the choice at a limit (CONTRACTS-6.md section 9).
//! Part 5 (CONTRACTS-5.md): the kind of the agent of a chat chooses its
//! decoder and its conversation (3.7). `codex.rs` (card E59) is the Codex
//! conversation and process, `acp.rs` the seam of the ACP one (card E60);
//! the Claude conversation is in this file, as in part 3.
//! `project_config.rs` (E59 for Codex and OpenCode, E66 for Claude Code),
//! `nested.rs` (E59) and `models.rs` (E60) hold three commands of section 2.

pub mod accounts;
mod acp;
mod chat_preview;
mod checkpoints;
mod codex;
pub(crate) mod hub_approval;
pub(crate) mod hub_calls;
mod hub_upload;
mod models;
mod nested;
pub(crate) mod new_chat_mode;
mod probe;
mod project_config;
mod project_prompt;
mod read;
mod recent_tools;
mod recent_turns;
mod reset_window;
mod run_agent;
mod start;
// Part 12 (CONTRACTS-12.md sections 2, 3 and 5): the steps of a start of a
// Claude process, card E1201.
mod steer;
mod steps;
// CONTRACTS-2.md 6.7: the title of a workspace from the first message of its
// first chat, and the owner's title.
mod titles;
mod turn_preview;

use std::collections::{HashMap, HashSet};
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use bastion_agent::claude::driver::{AgentProcess, Output, Spec};
use bastion_agent::decode::{self, AgentKind, AnyDecoder, capability, decoder_version};
use bastion_agent::hub;
use bastion_agent::journal::{Journal, JournalError};
use bastion_agent::tools::{Family, is_model_name};
use bastion_agent::usage::{FoldContext, fold};
use bastion_agent::{RecordRef, Source, notes};
use bastion_core::EngineError;
use bastion_core::limits::{
    AGENT_IDLE_STOP, AGENT_INIT_MAX, AGENT_INIT_WAIT, AGENT_INTERRUPT_WAIT, AGENT_PROCESSES_MAX, AGENT_REQUEST_WAIT, AGENT_STATUS_WAIT,
    AGENTS_STOP_MAX, ATTACHMENT_IMAGE_MAX_BYTES, CHAT_RETRY_TEXT_MAX_BYTES, CHAT_TITLE_MAX, CHATS_MAX, CLAUDE_MAX_RETRIES, HUB_CALL_MAX,
    HUB_READY_WAIT, LIMIT_RESET_GRACE, LIMIT_RESET_SPACING, OPEN_ITEM_TEXT_MAX_BYTES, PORT_BLOCK, PROBE_WAIT, PROMPT_BLOCKS_MAX,
    PROMPT_PREVIEW_MAX_BYTES, PROMPT_QUEUE_MAX, PROMPT_TEXT_MAX_BYTES, SESSION_SUBSCRIBER_QUEUE, TOOL_TIMEOUT, WORKSPACE_TITLE_WAIT,
};
use bastion_protocol::ids::{is_valid_id, new_id};
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use bastion_protocol::pb::agent_event::Body as EventBody;
use bastion_protocol::pb::host_event::Event;
use bastion_protocol::pb::prompt_block::Block;
use bastion_store::{ChatPromptRow, ChatRow, ChatTurnRow, ProjectRow, Store};
use bastion_term::procinfo;
use bastion_term::pty::ProcessIdentity;
use serde_json::{Value, json};
use tokio::sync::{Mutex as AsyncMutex, MutexGuard, broadcast, mpsc, watch};
use tracing::Instrument;

use crate::engine::{Engine, failed, now_ms, workspace_env, workspace_folder};

pub use read::{RawRecord, local_time, raw_records, rebuild_usage};
pub use start::check_journal;
// Card E1202: the inventory of an agent in a workspace takes the check of
// CONTRACTS-5.md 5.10 that a chat start takes (`project_config_check`).
pub(crate) use project_config::Check;

/// The waits of the conversations of part 5 (CONTRACTS-5.md section 20).
/// `default()` takes each from `limits.rs`; a test sets short ones with
/// `Engine::set_agent_waits`, as `Engine::start_with_waits` does for the
/// waits of part 4. Every wait of section 20 that is not here has no
/// stand-in (the stop of a process) or no limit (the end of a turn, the
/// answer of the owner to an approval: none, on purpose).
#[derive(Debug, Clone)]
pub struct AgentWaits {
    /// `AGENT_INIT_WAIT`: the answer to one request of a handshake (5.2).
    pub init: Duration,
    /// `AGENT_INIT_MAX`: the whole handshake (5.2).
    pub init_max: Duration,
    /// `HUB_READY_WAIT`: the hub entry of Codex to be ready (5.2 step 4).
    pub hub_ready: Duration,
    /// `AGENT_REQUEST_WAIT`: the answer to `turn/start` and `turn/interrupt`.
    pub request: Duration,
    /// `AGENT_INTERRUPT_WAIT`: the end of a turn after `interrupt_chat`,
    /// from the command, for every kind (5.4, 7.4).
    pub interrupt: Duration,
    /// `PROBE_WAIT`: a side process of Codex (5.9).
    pub probe: Duration,
    /// `AGENT_STATUS_WAIT`: `debug config` and `debug agent` of OpenCode
    /// (7.1, card E60).
    pub status: Duration,
    /// `TOOL_TIMEOUT`: all the listings and looks of one check of 5.10 for
    /// Claude Code, of the places below the workspace folder (card E66c).
    pub listing: Duration,
    /// `LIMIT_RESET_GRACE`: a chat that waits at a limit continues this
    /// long after the reset (CONTRACTS-6.md 9.4).
    pub reset_grace: Duration,
    /// `LIMIT_RESET_SPACING`: between two chats that continue at one reset.
    pub reset_spacing: Duration,
    /// `WORKSPACE_TITLE_WAIT`: one small call for the title of a workspace
    /// (CONTRACTS-2.md 6.7).
    pub workspace_title: Duration,
}

impl Default for AgentWaits {
    fn default() -> AgentWaits {
        AgentWaits {
            init: AGENT_INIT_WAIT,
            init_max: AGENT_INIT_MAX,
            hub_ready: HUB_READY_WAIT,
            request: AGENT_REQUEST_WAIT,
            interrupt: AGENT_INTERRUPT_WAIT,
            probe: PROBE_WAIT,
            status: AGENT_STATUS_WAIT,
            listing: TOOL_TIMEOUT,
            reset_grace: LIMIT_RESET_GRACE,
            reset_spacing: LIMIT_RESET_SPACING,
            workspace_title: WORKSPACE_TITLE_WAIT,
        }
    }
}

/// A start of a process that did not happen, and the notice of the level
/// `error` that says why (CONTRACTS-3.md 7.3, CONTRACTS-5.md 18.6).
#[derive(Debug, Clone)]
pub(crate) struct Failed {
    /// Empty for a start that a stop took back (`Failed::stopped`): that
    /// is no notice.
    pub(crate) text: String,
    /// The button under the notice (18.6), for every kind.
    pub(crate) action: &'static str,
    /// What the button is about: a path relative to the workspace, or empty.
    pub(crate) subject: String,
}

impl Failed {
    pub(crate) fn new(text: impl Into<String>, action: &'static str) -> Failed {
        Failed {
            text: text.into(),
            action,
            subject: String::new(),
        }
    }

    /// "Every other failed start" (18.6): an error of the engine, with
    /// `retry`.
    pub(crate) fn retry(error: EngineError) -> Failed {
        Failed::new(
            format!("The agent did not start: {}. The prompt waits in the queue.", error.message),
            "retry",
        )
    }

    /// A start that the planned stop of the engine, the owner's stop or an
    /// archive took back before its process ran: no notice, and the prompt
    /// stays `ACCEPTED` (lead additions 2 and 20 of card E61).
    pub(crate) fn stopped() -> Failed {
        Failed::new("", "")
    }
}

/// What a start of Claude that failed says, and its button (18.6, the last
/// paragraph): the program not found is `install`, every other cause
/// `retry`. `missing` is true when the program of the start is not there.
fn claude_failed(error: EngineError, missing: bool) -> Failed {
    Failed {
        action: if missing { "install" } else { "retry" },
        ..Failed::retry(error)
    }
}

/// The agent of every chat of part 3, and of every new chat until
/// `create_chat` takes an agent (card E61).
const AGENT: &str = "claude";

/// The notice of `update_chat` with `new_session` (CONTRACTS-5.md 5.5). A
/// start of the engine reads it in the journal too: the session of the
/// agent before it is forgotten.
const NEW_SESSION: &str = "A new session of the agent starts here. The agent does not remember the turns above.";

/// The notice of the engine after an error answer of Claude to the start
/// request, whose words the decoder wrote (CONTRACTS-5.md 18.6).
const REFUSED_START: &str = "The agent did not start: it refused the start request. The prompt waits in the queue.";

/// Why a process of a chat of an agent that the registry does not hold
/// does not start (CONTRACTS-5.md section 21 rule 2).
const NO_AGENT: &str = "This chat's agent is not in the list of agents";

/// What the agent gets after a change of account at a limit, when the turn
/// that ended there had made an item: its work is in the transcript, and
/// the agent must not do it twice (CONTRACTS-6.md 9.2).
const CONTINUE: &str = "Continue.";

/// The note `approval` of an answer of the owner in a chat of a kind of
/// part 5, with the key `choice`: the option ID of an ACP choice, or empty
/// (CONTRACTS-5.md 9.1 rule 5, section 22).
fn approval_note(request_id: &str, outcome: pb::ApprovalOutcome, choice: &str) -> Vec<u8> {
    approval_note_by(request_id, outcome, choice, pb::ApprovalBy::User)
}

fn approval_note_by(request_id: &str, outcome: pb::ApprovalOutcome, choice: &str, by: pb::ApprovalBy) -> Vec<u8> {
    json!({
        "bastion": "approval",
        "request_id": request_id,
        "outcome": notes::outcome_name(outcome),
        "by": notes::by_name(by),
        "choice": choice,
    })
    .to_string()
    .into_bytes()
}

/// What the agent is told when the owner denies a tool and says nothing.
const DENY_MESSAGE: &str = "The user denied this tool use.";

/// The media types that the agent takes as a picture.
pub(crate) const IMAGE_TYPES: [&str; 4] = ["image/png", "image/jpeg", "image/gif", "image/webp"];

/// The host has one Chief workspace. Its images live with engine state so
/// an attachment can never create a file in the agent's working directory.
fn attachment_root(paths: &bastion_core::Paths, project: &ProjectRow, workspace: &pb::Workspace) -> PathBuf {
    if project.chief {
        paths.state()
    } else {
        workspace_folder(paths, project, workspace)
    }
}

/// Every chat of the engine.
#[derive(Default)]
pub(crate) struct Chats {
    all: Mutex<HashMap<String, Arc<Chat>>>,
    /// One line for each workspace: one checkpoint or restore at a time.
    lines: Mutex<HashMap<String, Arc<AsyncMutex<()>>>>,
    /// The agent processes that run, by chat ID. `Some`: the process is
    /// ready and no turn runs, since that moment.
    slots: Mutex<HashMap<String, Option<Instant>>>,
    /// Part 6: the process of each slot, with its workspace: the roots of
    /// the process trees of CONTRACTS-6.md 11.1.
    processes: Mutex<HashMap<String, (String, ProcessIdentity)>>,
    /// The planned stop began: no process starts any more.
    stopping: AtomicBool,
    /// The limit probes of each kind and account (section 17, CONTRACTS-5.md 12.3).
    probes: probe::Probes,
    /// The side processes of Codex (CONTRACTS-5.md 5.9).
    sides: codex::Sides,
    /// The lists of the repositories inside each workspace (5.7 rule 8),
    /// by workspace ID.
    nested: Mutex<HashMap<String, nested::KeptRepos>>,
    /// The small calls for the titles of workspaces (CONTRACTS-2.md 6.7).
    titles: titles::Titles,
    /// The waits of section 20 of CONTRACTS-5.md.
    waits: Mutex<AgentWaits>,
    /// One part of an upload at a time (section 15).
    uploads: AsyncMutex<()>,
    /// The moment, in ms, of the last chat that continued at a reset
    /// (CONTRACTS-6.md 9.4): the next one waits `reset_spacing` after it.
    reset_slot: Mutex<u64>,
    /// Where a test holds a start (`Engine::pause_point`).
    #[cfg(test)]
    pause: PauseHook,
}

/// Where a test holds a task of the engine, once. See `Engine::pause_point`.
#[cfg(test)]
#[derive(Default)]
struct PauseHook {
    at: Mutex<Option<&'static str>>,
    reached: tokio::sync::Notify,
    go: tokio::sync::Notify,
}

/// One chat. Its lock guards everything that changes.
pub(crate) struct Chat {
    chat_id: String,
    workspace_id: String,
    /// The folder of the journal.
    dir: PathBuf,
    events: broadcast::Sender<pb::AgentEvent>,
    /// True while a turn is open. A restore reads it with no lock.
    in_turn: AtomicBool,
    /// How many times `in_turn` became true. A check of a checkpoint that
    /// ran outside the line compares it: a turn that started and ended
    /// meanwhile is not seen in `in_turn` (section 16 rule 5).
    turns_begun: AtomicU64,
    /// The number of the newest process whose `exit` note is written.
    exited: watch::Sender<u64>,
    /// How many times the owner stopped the chat (`stop_chat`, an archive).
    /// It counts before the stop takes the lock, and each stop keeps its
    /// own number: a start that holds the lock, or that runs beside it,
    /// compares it before each of its side commands and right before its
    /// program runs, and starts nothing after a stop (lead additions 2 and
    /// 20; E61 round 2, items 2, 8 and 9).
    stops: AtomicU64,
    /// How many checks at a `commands_changed` frame of a Claude process
    /// ended (`State::frame_check`, card E66c): an answer of the owner to
    /// an approval of that process waits for the end of such a check
    /// (`Engine::answer_approval`).
    frames_checked: watch::Sender<u64>,
    state: AsyncMutex<State>,
}

impl Chat {
    /// A turn is open from now: `in_turn`, and one more in `turns_begun`.
    fn begin_turn(&self) {
        self.turns_begun.fetch_add(1, Ordering::SeqCst);
        self.in_turn.store(true, Ordering::SeqCst);
    }
}

pub(crate) struct State {
    /// The row of the store. `last_seq` and `active_ms` are those of now:
    /// the store gets them at each turn end.
    row: ChatRow,
    journal: Journal,
    /// Of the kind of the chat's agent (CONTRACTS-5.md 3.7).
    decoder: AnyDecoder,
    /// `Chat.capabilities` (CONTRACTS-5.md 3.6), as the store holds them.
    capabilities: Vec<String>,
    /// The owner asked for a new session while this process lived: the
    /// session that it reports is the old one, and is not taken (5.5).
    forget_session: Option<u64>,
    session: pb::SessionState,
    /// The number of the newest turn. 0: none yet.
    turn_no: u32,
    /// The accepted prompts, in the order of their places.
    queue: Vec<Queued>,
    pending: Vec<Pending>,
    /// `None` with `run` set: the process is being stopped.
    process: Option<AgentProcess>,
    run: Option<Run>,
    /// How many processes this chat started.
    started: u64,
    turn: Option<Turn>,
    last_turn: Option<pb::ChatTurnOutcome>,
    failure_set_aside: bool,
    /// The stored events of the open turn, for the usage rows.
    // ponytail: in memory until the turn ends. A turn with hundreds of
    // large tool results holds them all here. The fold needs them as a list.
    turn_events: Vec<pb::AgentEvent>,
    /// The version of the agent, from its newest `init` frame.
    agent_version: String,
    /// The items that stream now, for a subscriber that comes late.
    open: Vec<OpenItem>,
    /// What the `host` stream holds of this chat.
    published: Option<pb::Chat>,
    /// The chat whose `run_agent` made this one; empty for a chat of the
    /// owner (CONTRACTS-4.md 4.2 rule 7). It never changes.
    parent_chat_id: String,
    /// A task reads the pictures of the head of the queue, beside the lock.
    loading: bool,
    /// The pictures of one prompt, read and encoded: its ID, and the base64
    /// data of each picture by its path.
    loaded: Option<(String, HashMap<String, Picture>)>,
    /// The owner asked for the head of the queue (`send_prompt`,
    /// `retry_chat`) while the process was being stopped.
    want_start: bool,
    /// The account that the chat changes to before the next start of a
    /// process, and who asked: `user` or `limit` (CONTRACTS-6.md 9.1).
    next_account: Option<(String, &'static str)>,
    /// The accounts on which a turn of this chat ended at a limit, since
    /// the last turn that ended without one: none of them is tried again
    /// (9.2). In memory only: it survives no restart, and that is accepted.
    limited: HashSet<String>,
    /// The owner chose the account of now: by `update_chat`, or by name at
    /// `create_chat`. Such a chat never goes back to the first account by
    /// itself (9.3).
    // ponytail: in memory only, as `limited`. After a restart of the engine
    // a chat that the owner put on a later account can go back once; read
    // the `by` of its newest `account` note at the load if that matters.
    owner_account: bool,
    /// The continue at the reset of CONTRACTS-6.md 9.4: in ms, when the
    /// engine continues the chat that waits at a limit. 0: it waits for
    /// the owner.
    continues_at: u64,
    /// The first stored limit wait of the turn, retained across later notes.
    wait_since: Option<u64>,
    /// The selected reset before grace, or why no timer should fire.
    reset_plan: reset_window::Plan,
    /// The wait that a timer of 9.4 belongs to: each wait gets the next
    /// number, so the timer of an older wait does nothing.
    wait_no: u64,
    /// The chat's own choice of 9.4, from the switch of its limit line:
    /// `on`, `off`, or empty (its organization's).
    continue_choice: String,
    /// Whether the engine continued this chat at a reset since its last
    /// turn that ended without a limit. In memory only, as `limited`.
    at_reset: AtReset,
    /// The prompt that the engine starts itself after a limit, before the
    /// queue (9.2): it is accepted and delivered at once, to the next
    /// process that is ready.
    again: Option<Again>,
    /// The ID of that prompt from its acceptance to its `turn` note: a
    /// delivery that failed in between leaves it at the head of the queue,
    /// and `retry_chat` starts that head, never a second prompt.
    again_id: Option<String>,
    /// The account that the chat left at a limit, until the first turn
    /// under the new account ends: when that turn fails with no item of
    /// the agent, the chat goes back there.
    came_from: Option<String>,
    /// The account that did not answer: the chat goes back at the end of
    /// its process, and waits.
    gone_back: Option<String>,
    /// A process of this chat started before (CONTRACTS-5.md 5.8 rule 6:
    /// a line comes with the first one).
    had_process: bool,
    /// Keep the most-room choice through this chat's first process only.
    chose_most_room: bool,
    /// The conversation of a Codex chat (CONTRACTS-5.md section 5).
    codex: codex::CodexState,
    /// The conversation of an ACP chat (section 7, card E60).
    acp: acp::AcpState,
    /// A start of a Codex or ACP process runs beside the lock (its check of
    /// 5.10, its side commands): its number, and `Chat::stops` when it
    /// began. A stop of the owner counts `stops`, which takes it back
    /// (`Engine::start_runs`); a newer start takes its place.
    starting: Option<(u64, u64)>,
    /// The number of the newest start beside the lock.
    start_tokens: u64,
    /// Only a failure witnessed on this host can authorize a Dashboard retry.
    start_prompt: Option<StartPrompt>,
    /// The places below the workspace folder are listed beside the lock
    /// before the head of the queue goes to the live Claude process with
    /// this number (CONTRACTS-5.md 5.10, card E66c): the listing comes back
    /// to `start_head` with its list.
    listing: Option<u64>,
    /// A check of 5.10 at a `commands_changed` frame runs beside the lock
    /// for the live Claude process with this number (card E66c); `true`:
    /// another frame came meanwhile, so one more check follows it. Until
    /// it ends, no prompt goes to that process (`start_head_listed`) and
    /// no answer of the owner to its approvals (`answer_approval`).
    frame_check: Option<(u64, bool)>,
    /// The highest number of a stop of the owner that took the lock
    /// (`owner_stop`). A start begins with it, not with the count of now:
    /// a stop that counted before the start began, and takes the lock
    /// after it, takes it back too (E61 second check, item 4).
    stops_seen: u64,
    /// The entry of the chat names a model provider (CONTRACTS-5.md 13.1,
    /// 17.2): no account to change, no limit windows, no limit rule. Read
    /// from the entry at `create_chat` and at each start.
    model_provider: bool,
    /// The steps of the start of a Claude process that runs now
    /// (CONTRACTS-12.md section 2): from `begin_start` to the first output
    /// of the agent, a failure or a stop.
    start: Option<steps::Start>,
    /// `Chat.retry` (CONTRACTS-3.md 5.11, to-do 24): the newest `api_retry`
    /// of the model request that the agent retries now, its texts cut at
    /// `CHAT_RETRY_TEXT_MAX_BYTES`.
    retry: Option<pb::ApiRetry>,
}

/// The process of a start of Codex or ACP, made beside the lock: its
/// entry, its command line, its folder, its whole environment, the digest
/// of what the tools gave it (CONTRACTS-4.md 10.6) and the approval mode
/// that it was made for (CONTRACTS-12.md 9.6).
pub(crate) struct Program {
    agent: pb::Agent,
    argv: Vec<String>,
    cwd: PathBuf,
    env: Vec<(String, String)>,
    digest: u64,
    mode: pb::ApprovalMode,
}

/// What a start of a process made beside the lock, before its program runs
/// (`Engine::begin_start`).
enum Prepared {
    Codex(codex::CodexPrep),
    Acp(acp::AcpPrep),
    Claude(ClaudePrep),
}

/// The places below the workspace folder for Claude Code that a listing
/// beside the lock gave (`Engine::claude_below`, card E66c), or the notice
/// of an engine that could not list them; `None` when none was made.
type Listed = Option<Result<project_config::Below, Failed>>;

/// What a start of a Claude process made beside the lock (CONTRACTS-5.md
/// 5.10, card E66c): its agent entry, and the places below the workspace
/// folder, listed with no lock held. The rest of the check is walked under
/// the lock, right before the program runs.
struct ClaudePrep {
    agent: pb::Agent,
    below: project_config::Below,
}

/// Frees `starting` when a start beside the lock ends while it is still
/// the chat's start: at its end, at a stop that took it back, and at a
/// panic (lead item 16), which would else leave the chat with a start that
/// never ends, so that no prompt starts a process until a stop.
struct StartGuard {
    chat: Arc<Chat>,
    token: u64,
}

impl Drop for StartGuard {
    fn drop(&mut self) {
        if std::thread::panicking() {
            tracing::error!(chat = %self.chat.chat_id, "a start of an agent process ended in a panic");
        }
        let token = self.token;
        let free = move |st: &mut State| {
            if st.starting.is_some_and(|(started, _)| started == token) {
                st.starting = None;
            }
        };
        if let Ok(mut st) = self.chat.state.try_lock() {
            return free(&mut st);
        }
        // The lock is busy: a task frees it as soon as it can.
        let chat = self.chat.clone();
        match tokio::runtime::Handle::try_current() {
            Ok(runtime) => {
                runtime.spawn(async move { free(&mut *chat.state.lock().await) });
            }
            Err(error) => tracing::error!(%error, chat = %self.chat.chat_id, "the start of a chat could not be freed"),
        }
    }
}

/// A prompt that the engine makes: the blocks of the turn that ended at a
/// limit, or `Continue.`.
struct Again {
    prompt_id: String,
    blocks: Vec<pb::PromptBlock>,
    /// Who wrote the prompt of the turn that ended at the limit, when its
    /// blocks are sent again (CONTRACTS-30.md 2.1). `bastion` for `Continue.`.
    author: String,
}

struct Queued {
    row: ChatPromptRow,
    preview: pb::QueuedPrompt,
}

/// An approval that waits. The state of the decoder has no content, so the
/// input of the request is kept here for the answer.
struct Pending {
    request_id: String,
    input: Value,
    event: pb::AgentEvent,
    /// For a Codex or an ACP chat: the request of the agent as it came, for
    /// its JSON `id` and what its answer needs. `Null` for Claude.
    request: Value,
}

/// An attached picture, ready for the user frame.
struct Picture {
    /// The size of the file.
    bytes: usize,
    /// The file in base64.
    data: String,
}

struct Run {
    generation: u64,
    init_id: String,
    /// The agent answered `initialize`.
    ready: bool,
    /// The model that the process runs with.
    model: String,
    /// Why the engine stops it. `None`: it does not.
    reason: Option<&'static str>,
    /// Before the answer to `initialize`: when the agent printed its last
    /// line, and the hooks of the owner that started and did not answer
    /// yet (CONTRACTS-3.md 6.2, the start).
    last_line: Instant,
    hooks: HashSet<String>,
    /// The digest of what the tools put on its command line and in its
    /// environment, and of its offered hub names (CONTRACTS-4.md 10.6).
    digest: u64,
    /// The digest of now differs: it stops when no turn runs.
    stale: bool,
    /// Whether the process started with a worker report tool in its MCP list.
    report_tool: bool,
    /// The check of 5.10 passed at the start of this process (a Claude
    /// process: card E66 sets it at the Claude start). The end of each turn
    /// of the workspace checks such a process again (CONTRACTS-5.md 5.10).
    config_checked: bool,
    /// That check failed since: the process stops at the end of its turn,
    /// by `SIGKILL` to its group (`begin_stop`), and the prompts wait.
    config_refused: bool,
    /// The approval mode that the process started in (CONTRACTS-12.md 9.6):
    /// compared with the mode of now before each prompt (`wants_new_tools`).
    mode: pb::ApprovalMode,
    /// A Claude process: the `mcp_toggle` requests of 9.4 with no answer
    /// yet, by request ID, each with its server and whether it turns that
    /// server off. No prompt goes to the process before they are answered
    /// (`claude_toggled`), or `AGENT_INIT_WAIT` passed (`toggle_timer`).
    toggles: HashMap<String, (String, bool)>,
    /// A Claude process printed a `session_state_changed` frame: it says
    /// when it holds no line (CONTRACTS-3.md 18.6 rule 1).
    states: bool,
    /// A prompt was steered into this Claude process, and it did not say
    /// `idle` since: it may still read that prompt (18.6 rule 1).
    holds: bool,
    /// What follows the end of a turn that ended while the process held a
    /// steered prompt (18.6): done when it holds none.
    after: Option<AfterTurn>,
}

/// The end of a turn, for what follows it (`Engine::queue_after_turn`).
pub(super) struct AfterTurn {
    /// The turn ended at a usage limit.
    limit: bool,
    failed: bool,
    /// The account that the chat left at a limit before this turn.
    came_from: Option<String>,
    /// The agent gave an item of its own in this turn.
    worked: bool,
}

struct StartPrompt {
    prompt_id: String,
    retryable: bool,
}

struct Turn {
    turn_id: String,
    /// The stored TurnStarted event identifies this turn on the session stream.
    first_seq: u64,
    started_ms: u64,
    /// The version of the agent before the turn.
    version: String,
    interrupted: bool,
}

struct OpenItem {
    started: pb::AgentEvent,
    channels: Vec<Channel>,
}

struct Channel {
    channel: i32,
    /// Bytes of this channel so far.
    total: u64,
    /// The end of the text, at most `OPEN_ITEM_TEXT_MAX_BYTES`.
    text: String,
    estimated_tokens: Option<u32>,
}

/// What one `record` gave.
struct Recorded {
    at: Option<RecordRef>,
    /// The record closed the turn.
    turn_completed: bool,
    /// The turn ended at a usage limit (`TurnCompleted.limit`).
    limit: bool,
    /// The turn ended in an error, by its `result` or its status.
    failed: bool,
    /// For a `control_response` of the agent: the request and its subtype.
    response: Option<(String, String)>,
    /// The built-in tools of a `session_started` (CONTRACTS-4.md 10.3).
    builtins: Option<Vec<String>>,
    /// The record gave an `approval_requested`: a request that waits for
    /// the owner (CONTRACTS-5.md 9.1).
    approval: bool,
    /// The record gave the `raw` event of a Claude `system` /
    /// `commands_changed` frame: the agent's commands changed while it runs
    /// (CONTRACTS-5.md 5.10, cards E66b and E66c).
    listed: bool,
    /// The record as `decode::parse` read it, once for the journal rule,
    /// the decoder and the code of each kind. `None`: not JSON.
    frame: Option<Value>,
}

/// What the manager reads of a frame of the agent itself.
#[derive(serde::Deserialize, Default)]
struct Head {
    /// Read for its form only: a frame with a `type` that is no text gives
    /// the default head, as in part 3. `journaled` decides what is kept.
    #[serde(default, rename = "type")]
    _kind: String,
    #[serde(default)]
    request: Option<HeadRequest>,
    #[serde(default)]
    response: Option<HeadResponse>,
    /// Of a `result` frame.
    #[serde(default)]
    is_error: Option<bool>,
}

#[derive(serde::Deserialize)]
struct HeadRequest {
    #[serde(default)]
    input: Option<Value>,
}

#[derive(serde::Deserialize)]
struct HeadResponse {
    #[serde(default)]
    request_id: String,
    #[serde(default)]
    subtype: String,
}

/// An error of the journal for a client: the path stays in the log.
fn journal_error(error: JournalError) -> EngineError {
    tracing::error!(%error, "the journal of a chat");
    let cause = match &error {
        JournalError::Io { source, .. } => source.to_string(),
        JournalError::Corrupt { segment, offset, .. } => format!("damaged in segment {segment} at offset {offset}"),
        other => other.to_string(),
    };
    EngineError::internal("the journal of the chat", cause)
}

fn poisoned<T>(_: T) -> EngineError {
    EngineError::internal("the chats", "their lock is poisoned")
}

/// The paragraph of the start instruction that asks for the test items of
/// the owner (CONTRACTS-17.md 7.4 rule 1).
const REVIEW_INSTRUCTION: &str = "When you finish a change that a person can see (a page, a screen, a form, a button, an email), \
     write `.context/review.json` with what the owner should test: \
     `{\"items\":[{\"id\":\"signup\",\"title\":\"Test the new sign-up form\",\"url\":\"/signup\",\"steps\":[\"Sign up with a new email\"],\"expect\":\"You land on the dashboard\"}]}`. \
     `url` is a full http(s) address or a path on the workspace's dev server. \
     Write the whole file each time; leave out what needs no human eyes.";

/// The start instruction of an agent process (CONTRACTS-3.md section 13).
pub fn start_instruction(project: &ProjectRow, workspace: &pb::Workspace) -> String {
    let mut lines = Vec::new();
    if project.kind == pb::ProjectKind::Folder {
        lines.push(format!(
            "You work in the folder of the project \"{}\". It is not a git repository.",
            project.name
        ));
    } else {
        lines.push(format!(
            "You work in a git worktree of the project \"{}\", on the branch {}, made from {}.",
            project.name, workspace.branch, workspace.start_ref
        ));
    }
    lines.push(
        "The folder .context/ is for notes, plans and files that must not be committed. Git ignores it. \
         Files that the user attached are in .context/attachments/."
            .to_string(),
    );
    // Part 17 (CONTRACTS-17.md 7.4 rule 1): what the owner tests. Only a
    // worktree has test items: a plain folder has no progress.
    if project.kind != pb::ProjectKind::Folder {
        lines.push(REVIEW_INSTRUCTION.to_string());
    }
    if !project.settings.shared_folders.is_empty() {
        lines.push(format!(
            "These paths are links to folders that every workspace of this project shares. \
             A change there is a change for all of them: {}.",
            project.settings.shared_folders.join(", ")
        ));
    }
    if workspace.port_base != 0 {
        lines.push(format!(
            "A dev server must listen on the port in $BASTION_PORT ({}). The {PORT_BLOCK} ports from it are free for this workspace.",
            workspace.port_base
        ));
    }
    lines.join("\n")
}

/// A `system` frame `hook_started` adds its `hook_id`, `hook_response`
/// takes it away. Any other line changes nothing.
fn note_hook(hooks: &mut HashSet<String>, frame: Option<&Value>) {
    let Some(frame) = frame else { return };
    let Some(id) = frame["hook_id"].as_str() else { return };
    match frame["subtype"].as_str() {
        Some("hook_started") => {
            hooks.insert(id.to_string());
        }
        Some("hook_response") => {
            hooks.remove(id);
        }
        _ => {}
    }
}

/// The program `bastion` beside the running `bastiond`: the server of the
/// tool hub for the agent (section 16.3). The two always ship together.
fn hub_tool() -> PathBuf {
    std::env::current_exe()
        .ok()
        .and_then(|exe| exe.parent().map(|folder| folder.join("bastion")))
        .unwrap_or_else(|| PathBuf::from("bastion"))
}

/// The config folder of an account of `claude` (section 3.2). `None` for
/// the alias `a`: the default folder, with the variable not set.
fn config_dir(home: &std::path::Path, account: &str) -> Option<PathBuf> {
    (account != "a").then(|| home.join(format!(".claude-{account}")))
}

/// `state/settings.json` of the engine, parsed. A file that is not there,
/// that cannot be read or that is no JSON is `None`, the last two with the
/// cause in the log. Blocking.
pub(crate) fn engine_settings(paths: &bastion_core::Paths) -> Option<Value> {
    let file = paths.settings_file();
    match std::fs::read(&file) {
        Ok(raw) => serde_json::from_slice::<Value>(&raw)
            .inspect_err(|error| tracing::warn!(file = %file.display(), %error, "the settings file is not JSON"))
            .ok(),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => None,
        Err(error) => {
            tracing::warn!(file = %file.display(), %error, "the settings file cannot be read");
            None
        }
    }
}

/// The program of the agent `claude` (section 6.2), by the rule of every
/// agent (`codex::program_of`): `agent_paths.claude` or `claude_path` of
/// `state/settings.json`, else the first `claude` in the `PATH` of this
/// process.
pub fn claude_program(paths: &bastion_core::Paths) -> Result<String, EngineError> {
    let claude = pb::Agent {
        agent_id: AGENT.to_string(),
        command: vec![AGENT.to_string()],
        ..Default::default()
    };
    entry_program(paths, &claude)
}

/// The program of the entry `agent` by the rule of every agent
/// (`codex::program_of`): the one that `check_agent` finds, also for an
/// entry of the kind Claude that the owner added.
fn entry_program(paths: &bastion_core::Paths, agent: &pb::Agent) -> Result<String, EngineError> {
    codex::program_of(paths, agent)
        .map(|program| program.to_string_lossy().into_owned())
        .ok_or_else(|| {
            let command0 = agent.command.first().map_or("", String::as_str);
            let claude_path = if agent.agent_id == AGENT { " or claude_path" } else { "" };
            EngineError::not_found(format!(
                "{command0} is not installed: it is not in the PATH, and state/settings.json names no agent_paths.{}{claude_path}",
                agent.agent_id
            ))
        })
}

/// The title that a chat gets from its first prompt: the first line of its
/// first text, as `title_line` makes it.
fn title_of(blocks: &[pb::PromptBlock]) -> String {
    let text = blocks.iter().find_map(|block| match &block.block {
        Some(Block::Text(text)) => Some(text.as_str()),
        _ => None,
    });
    title_line(text.unwrap_or("").trim().lines().next().unwrap_or(""))
}

/// `line` as the title of a chat: `title_within` of `CHAT_TITLE_MAX`.
pub(crate) fn title_line(line: &str) -> String {
    title_within(line, CHAT_TITLE_MAX)
}

/// `line` as a title of at most `max` characters, `max` above 1: each
/// control character a space. A longer line ends at the last whole word
/// that fits, then "…", so a title never stops inside a word. A single
/// word longer than the title is cut inside it. Also the first words of a
/// workspace title (CONTRACTS-2.md 6.7).
pub(crate) fn title_within(line: &str, max: usize) -> String {
    let line: String = line.chars().map(|c| if c.is_control() { ' ' } else { c }).collect();
    let line = line.trim();
    if line.chars().count() <= max {
        return line.to_string();
    }
    // The first `max` characters: a space among them ends a word that fits
    // beside the "…".
    let head: String = line.chars().take(max).collect();
    let words: String = match head.rfind(' ') {
        Some(at) if at > 0 => head[..at].to_string(),
        _ => head.chars().take(max - 1).collect(),
    };
    format!("{}…", words.trim_end_matches([' ', ',', ';', ':']))
}

/// The preview of a prompt of the queue: each text cut at a character
/// border at or below `PROMPT_PREVIEW_MAX_BYTES`.
fn preview_of(prompt_id: &str, blocks: &[pb::PromptBlock]) -> pb::QueuedPrompt {
    let mut cut = false;
    let blocks = blocks
        .iter()
        .map(|block| match &block.block {
            Some(Block::Text(text)) if text.len() > PROMPT_PREVIEW_MAX_BYTES => {
                cut = true;
                pb::PromptBlock {
                    block: Some(Block::Text(bastion_core::text::head(text, PROMPT_PREVIEW_MAX_BYTES).to_string())),
                }
            }
            _ => block.clone(),
        })
        .collect();
    pb::QueuedPrompt {
        prompt_id: prompt_id.to_string(),
        blocks,
        cut,
    }
}

/// True for `.context/attachments/<id>/<name>` (section 7.2).
fn is_attachment_path(path: &str) -> bool {
    let Some(rest) = path.strip_prefix(".context/attachments/") else {
        return false;
    };
    let parts: Vec<&str> = rest.split('/').collect();
    parts.len() == 2
        && parts
            .iter()
            .all(|part| !part.is_empty() && *part != "." && *part != ".." && !part.contains('\0'))
}

/// The file of an attachment of a workspace, with every link resolved.
/// `None` when the path has another form, when there is no such file, or
/// when a link leads out of `.context/attachments/` of the workspace: the
/// agent can make links in its workspace, and the engine must not read a
/// file of the host for it.
fn attachment_file(folder: &std::path::Path, path: &str) -> Option<PathBuf> {
    if !is_attachment_path(path) {
        return None;
    }
    let inside = folder.canonicalize().ok()?.join(".context/attachments");
    let file = folder.join(path).canonicalize().ok()?;
    (file.starts_with(&inside) && file.is_file()).then_some(file)
}

/// The paths of the pictures of a prompt.
fn pictures_of(blocks: &[pb::PromptBlock]) -> Vec<String> {
    blocks
        .iter()
        .filter_map(|block| match &block.block {
            Some(Block::Attachment(attachment)) if IMAGE_TYPES.contains(&attachment.media_type.as_str()) => Some(attachment.path.clone()),
            _ => None,
        })
        .collect()
}

/// An attached picture, read and encoded. `None`: it is above
/// `ATTACHMENT_IMAGE_MAX_BYTES`, and goes to the agent as its path.
async fn read_picture(folder: &std::path::Path, path: &str) -> std::io::Result<Option<Picture>> {
    use tokio::io::AsyncReadExt;
    // Checked again: the file can have changed since the prompt was accepted.
    let file = attachment_file(folder, path).ok_or(std::io::ErrorKind::NotFound)?;
    let mut bytes = Vec::new();
    // One byte more than the limit tells a bigger file, however it grows.
    tokio::fs::File::open(file)
        .await?
        .take(ATTACHMENT_IMAGE_MAX_BYTES + 1)
        .read_to_end(&mut bytes)
        .await?;
    if bytes.len() as u64 > ATTACHMENT_IMAGE_MAX_BYTES {
        return Ok(None);
    }
    Ok(Some(Picture {
        bytes: bytes.len(),
        data: base64(&bytes),
    }))
}

/// The user frame of a prompt (section 6.3), and what the `sent` record
/// holds when the frame has a picture: the base64 data is replaced. A
/// picture that is not in `pictures` (too big, or not read) is its path only.
fn user_frame(blocks: &[pb::PromptBlock], pictures: &HashMap<String, Picture>) -> (Vec<u8>, Option<Vec<u8>>) {
    let (mut content, mut journaled, mut has_picture) = (Vec::new(), Vec::new(), false);
    for block in blocks {
        match &block.block {
            Some(Block::Text(text)) => {
                content.push(json!({ "type": "text", "text": text }));
                journaled.push(json!({ "type": "text", "text": text }));
            }
            Some(Block::Attachment(attachment)) => {
                if let Some(picture) = pictures.get(&attachment.path) {
                    let source = |data: &str| json!({ "type": "image", "source": { "type": "base64", "media_type": attachment.media_type, "data": data } });
                    journaled.push(source(&format!("{} bytes, in {}", picture.bytes, attachment.path)));
                    content.push(source(&picture.data));
                    has_picture = true;
                }
                content.push(json!({ "type": "text", "text": attachment.path }));
                journaled.push(json!({ "type": "text", "text": attachment.path }));
            }
            None => {}
        }
    }
    let frame = |content: Vec<Value>| {
        json!({ "type": "user", "message": { "role": "user", "content": content } })
            .to_string()
            .into_bytes()
    };
    (frame(content), has_picture.then(|| frame(journaled)))
}

/// A model or an effort goes on the command line of the agent as one
/// argument: it must not look like a flag.
pub(crate) fn check_argument(what: &str, value: &str) -> Result<(), EngineError> {
    if value.starts_with('-') || value.chars().count() > 64 || value.chars().any(|c| c.is_control() || c.is_whitespace()) {
        return Err(EngineError::invalid(format!(
            "{what} has at most 64 characters, with no space, and it does not start with -"
        )));
    }
    Ok(())
}

/// The model of `create_chat` and `update_chat`: empty, or a model name
/// (CONTRACTS-4.md 13.2 rule 3, 22.5 row 11.1).
pub(crate) fn check_model(model: &str) -> Result<(), EngineError> {
    if is_model_name(model) {
        return Ok(());
    }
    Err(EngineError::invalid(not_a_model(model)))
}

/// "Not a model name: <model>.", the model cut at 64 bytes (13.2 rule 3).
fn not_a_model(model: &str) -> String {
    format!("Not a model name: {}.", bastion_core::text::head(model, 64))
}

fn check_title(title: &str) -> Result<(), EngineError> {
    if title.chars().count() > CHAT_TITLE_MAX || title.chars().any(char::is_control) {
        return Err(EngineError::invalid(format!(
            "the title of a chat has at most {CHAT_TITLE_MAX} characters and no control character"
        )));
    }
    Ok(())
}

/// Base64 with padding, for a picture in a prompt (section 6.3).
fn base64(bytes: &[u8]) -> String {
    use base64::Engine as _;
    base64::engine::general_purpose::STANDARD.encode(bytes)
}

/// How long an idle watcher sleeps before it looks again. `None`: the
/// process was idle with an empty queue for `AGENT_IDLE_STOP`, and stops.
fn idle_left(idle_since: Option<Instant>, queue_empty: bool, now: Instant) -> Option<Duration> {
    match idle_since {
        Some(since) if queue_empty => {
            let idle = now.saturating_duration_since(since);
            (idle < AGENT_IDLE_STOP).then(|| AGENT_IDLE_STOP - idle)
        }
        _ => Some(AGENT_IDLE_STOP),
    }
}

/// The epoch of the `session:` stream of a chat (section 11.2 rule 1), with
/// the decoder version of the kind of its agent (CONTRACTS-5.md 4.4).
fn epoch_of_kind(kind: AgentKind, cuts: u32) -> u32 {
    decoder_version(kind).wrapping_mul(65_536).wrapping_add(cuts % 65_536)
}

/// The epoch of a chat of `claude`, the form of part 3, for its test.
#[cfg(test)]
fn epoch_of(cuts: u32) -> u32 {
    epoch_of_kind(AgentKind::Claude, cuts)
}

/// The kind of an agent entry (CONTRACTS-5.md 3.1). `None` for
/// `UNSPECIFIED`, which the registry never holds.
fn kind_of_entry(agent: &pb::Agent) -> Option<AgentKind> {
    AgentKind::from_pb(agent.kind())
}

/// The family of an agent entry (CONTRACTS-4.md section 1): the kind
/// `claude` or `codex`, or the kind `acp` with the flavor `opencode`; none
/// for a plain ACP agent. The one rule of the engine: the hub, the panel and
/// the start of every process read the family of a chat from the entry of
/// its agent through it (`Engine::tool_facts`).
pub(crate) fn family_of(agent: &pb::Agent) -> Option<Family> {
    kind_of_entry(agent)?.family(&agent.flavor)
}

/// The kind of the agent of a chat, from the registry (`Store::agent`,
/// card E56). `None` when the registry has no entry with that ID: a
/// process of that chat does not start (CONTRACTS-5.md section 21 rule 2).
fn kind_of_agent(store: &Store, agent: &str) -> Result<Option<AgentKind>, EngineError> {
    Ok(store.agent(agent)?.as_ref().and_then(kind_of_entry))
}

/// `CLAUDE_CODE_MAX_RETRIES` of a Claude process (CONTRACTS-3.md 5.11): the
/// most tries that Claude takes, so a short outage costs no turn; or the
/// value that the owner gave the engine's own environment, which wins.
fn max_retries(owner: Option<String>) -> String {
    owner
        .filter(|value| !value.is_empty())
        .unwrap_or_else(|| CLAUDE_MAX_RETRIES.to_string())
}

/// The kind whose decoder reads a chat. A chat of an agent that is gone
/// still opens and reads: every journal of part 3 is of `claude`.
fn read_kind(store: &Store, agent: &str) -> Result<AgentKind, EngineError> {
    Ok(kind_of_agent(store, agent)?.unwrap_or(AgentKind::Claude))
}

/// The model of a chat of an entry with a model provider whose model is
/// `model` (17.2): with `model` empty, the first of the provider's
/// `models`, as `<provider>/<model>` for an ACP agent. `None` when the
/// entry has no provider, or `model` is not empty.
pub(crate) fn provider_model(agent: &pb::Agent, model: &str) -> Option<String> {
    let provider = agent.model_provider.as_ref().filter(|_| model.is_empty())?;
    let first = provider.models.first()?;
    match kind_of_entry(agent) {
        Some(AgentKind::Acp) => Some(format!("{}/{first}", provider.provider)),
        _ => Some(first.clone()),
    }
}

/// Project only numbered journal events. The live and recovery decoders
/// both pass through here, including a crash recorded during recovery.
fn observe_outcome(outcome: &mut Option<pb::ChatTurnOutcome>, event: &pb::AgentEvent, seq: u64) {
    match &event.body {
        Some(EventBody::TurnStarted(_)) => *outcome = None,
        Some(EventBody::TurnCompleted(turn)) => {
            *outcome = Some(pb::ChatTurnOutcome {
                status: turn.status,
                seq,
                completed_ms: event.ts_ms,
                duration_ms: turn.duration_ms,
            });
        }
        _ => {}
    }
}

/// `Chat.retry` of a stored `api_retry`: `error` and `message` cut at
/// `CHAT_RETRY_TEXT_MAX_BYTES`, at a character, because every
/// `chat_upserted` and every list carries it. The stored event keeps its
/// whole text.
fn chat_retry(retry: &pb::ApiRetry) -> pb::ApiRetry {
    let mut shown = retry.clone();
    for text in [&mut shown.error, &mut shown.message] {
        let end = text.floor_char_boundary(CHAT_RETRY_TEXT_MAX_BYTES);
        text.truncate(end);
    }
    shown
}

/// The capabilities of a new chat of an entry: the column "from the start"
/// of CONTRACTS-5.md 3.6, in the row of its kind. An entry with a model
/// provider has no account and no limits; after a handshake
/// `take_capabilities` keeps the answer of the agent.
fn first_capabilities(agent: &pb::Agent, kind: AgentKind) -> Vec<String> {
    let provider = agent.model_provider.is_some();
    let mut capabilities = kind
        .spec()
        .capabilities
        .iter()
        .filter(|name| !(provider && [capability::ACCOUNT, capability::LIMITS].contains(name)))
        .map(|name| name.to_string())
        .collect();
    steer::add_kind_capabilities(kind, &mut capabilities);
    capabilities
}

/// CONTRACTS-6.md 9.4: what the engine did at a reset since the chat's last
/// turn that ended without a limit.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
enum AtReset {
    #[default]
    No,
    /// It continued the chat: a limit with no turn done stops 9.4.
    Continued,
    /// The limit came back: the chat waits for the owner.
    Stopped,
}

impl State {
    fn running_turn(&self) -> Option<&Turn> {
        self.turn.as_ref().filter(|turn| {
            self.session == pb::SessionState::Running
                && self.process.is_some()
                && self.run.as_ref().is_some_and(|run| run.ready && run.reason.is_none())
                && self.pending.is_empty()
                && !turn.interrupted
        })
    }

    fn chat(&self) -> pb::Chat {
        pb::Chat {
            chat_id: self.row.chat_id.clone(),
            workspace_id: self.row.workspace_id.clone(),
            agent: self.row.agent.clone(),
            account: self.row.account.clone(),
            title: self.row.title.clone(),
            model: self.row.model.clone(),
            effort: self.row.effort.clone(),
            native_session_id: self.row.native_session_id.clone(),
            state: self.session as i32,
            last_seq: self.row.last_seq,
            pending_approvals: self.pending.len() as u32,
            created_ms: self.row.created_ms,
            active_ms: self.row.active_ms,
            queued: self.queue.len() as u32,
            resets_at_ms: match self.session {
                pb::SessionState::LimitWait => self.limit_wait().unwrap_or(0),
                _ => 0,
            },
            capabilities: self.capabilities.clone(),
            parent_chat_id: self.parent_chat_id.clone(),
            continues_at_ms: match self.session {
                pb::SessionState::LimitWait => self.continues_at,
                _ => 0,
            },
            continue_at_reset: self.continue_choice.clone(),
            retry: self.retry.clone(),
            turn_started_ms: self.running_turn().map(|turn| turn.started_ms).filter(|ms| *ms > 0),
            last_turn: self.last_turn,
            failure_set_aside: self.settable_failure().map(|_| self.failure_set_aside),
            reset_too_far: (self.session == pb::SessionState::LimitWait && self.reset_plan == reset_window::Plan::Held).then_some(true),
        }
    }

    fn settable_failure(&self) -> Option<pb::ChatTurnOutcome> {
        self.last_turn.filter(|last| {
            last.status() == pb::TurnStatus::Failed
                && last.seq > 0
                && last.seq <= self.row.last_seq
                && last.completed_ms >= self.row.created_ms
                && last.completed_ms <= self.row.active_ms
                && matches!(self.session, pb::SessionState::Idle | pb::SessionState::Exited)
                && self.parent_chat_id.is_empty()
                && self.pending.is_empty()
                && self.queue.is_empty()
                && self.retry.is_none()
                && self.limit_wait().is_none()
        })
    }

    fn chat_for_check(&self, expected: &pb::Chat) -> pb::Chat {
        let mut current = self.chat();
        // Clients built before Chat.last_turn may omit the display field.
        if expected.last_turn.is_none() {
            current.last_turn = None;
        }
        if expected.reset_too_far.is_none() {
            current.reset_too_far = None;
        }
        if expected.failure_set_aside.is_none() {
            current.failure_set_aside = None;
        }
        current
    }

    /// CONTRACTS-3.md 5.11: a stored `api_retry` is the retry of now, until
    /// the next frame of the model ends it: an item event (also a transient
    /// one, the first text that streams), `turn_completed` or
    /// `session_exited`.
    fn follow_retry(&mut self, event: &pb::AgentEvent) {
        match &event.body {
            Some(EventBody::ApiRetry(retry)) if event.raw_ref.is_some() => self.retry = Some(chat_retry(retry)),
            Some(
                EventBody::ItemStarted(_)
                | EventBody::ItemDelta(_)
                | EventBody::ItemUpdated(_)
                | EventBody::ItemCompleted(_)
                | EventBody::TurnCompleted(_)
                | EventBody::SessionExited(_),
            ) => self.retry = None,
            _ => {}
        }
    }

    /// The process of now started before `update_chat` with `new_session`:
    /// the session that it holds is forgotten (CONTRACTS-5.md 5.5).
    fn holds_old_session(&self) -> bool {
        self.forget_session.is_some() && self.forget_session == self.run.as_ref().map(|run| run.generation)
    }

    /// The prompt of the engine after a limit is accepted and not yet
    /// delivered: it is the head of the queue.
    fn again_accepted(&self) -> bool {
        self.again_id.is_some() && self.queue.first().map(|head| &head.row.prompt_id) == self.again_id.as_ref()
    }

    /// `Some` while the chat waits at a limit of its account, from the
    /// note `limit_wait` to the next turn: the reset, or 0 when it is not
    /// known (CONTRACTS-6.md 9.2).
    fn limit_wait(&self) -> Option<u64> {
        self.decoder.limit_turn().and_then(|limit| limit.wait)
    }

    /// A transient event of an item that streams: kept for rule 5 of 11.2.
    fn keep_open(&mut self, event: &pb::AgentEvent) {
        match &event.body {
            Some(EventBody::ItemStarted(_)) => {
                self.open.retain(|item| item.started.item_id != event.item_id);
                self.open.push(OpenItem {
                    started: event.clone(),
                    channels: Vec::new(),
                });
            }
            Some(EventBody::ItemDelta(delta)) => {
                let Some(item) = self.open.iter_mut().find(|item| item.started.item_id == event.item_id) else {
                    return;
                };
                let channel = match item.channels.iter_mut().position(|c| c.channel == delta.channel) {
                    Some(index) => &mut item.channels[index],
                    None => {
                        item.channels.push(Channel {
                            channel: delta.channel,
                            total: 0,
                            text: String::new(),
                            estimated_tokens: None,
                        });
                        let last = item.channels.len() - 1;
                        &mut item.channels[last]
                    }
                };
                channel.total += delta.text.len() as u64;
                channel.text.push_str(&delta.text);
                if channel.text.len() > OPEN_ITEM_TEXT_MAX_BYTES {
                    let start = channel.text.ceil_char_boundary(channel.text.len() - OPEN_ITEM_TEXT_MAX_BYTES);
                    channel.text.drain(..start);
                }
                if delta.estimated_tokens.is_some() {
                    channel.estimated_tokens = delta.estimated_tokens;
                }
            }
            _ => {}
        }
    }

    /// The transient events that a late subscriber gets for the items that
    /// stream now.
    fn open_events(&self) -> Vec<pb::AgentEvent> {
        let mut events = Vec::new();
        // The steps of a start that runs (CONTRACTS-12.md 2.3): a chat
        // opened during a start is never blank.
        if let Some(start) = &self.start {
            let mut event = pb::AgentEvent {
                ts_ms: now_ms(),
                body: Some(EventBody::StartSteps(start.to_pb())),
                ..Default::default()
            };
            bastion_agent::notes_events::bound(&mut event);
            events.push(event);
        }
        for item in &self.open {
            events.push(item.started.clone());
            for channel in &item.channels {
                let hidden = channel.total - channel.text.len() as u64;
                events.push(pb::AgentEvent {
                    body: Some(EventBody::ItemDelta(pb::ItemDelta {
                        channel: channel.channel,
                        text: channel.text.clone(),
                        estimated_tokens: channel.estimated_tokens,
                        cut: hidden > 0,
                        offset: hidden,
                    })),
                    ..item.started.clone()
                });
            }
        }
        events
    }
}

impl Engine {
    /// Part 4 (CONTRACTS-4.md 10.6 rule 2): what an agent may run in the
    /// organization (empty: every organization) or the workspace (empty:
    /// all of the organization) may have changed. Each live process whose
    /// digest changed stops, an `IDLE` one at once, one in a turn at its
    /// end. Called after the event, outside every store closure, by the
    /// writers: `tools_changed` of E410 and E411, `set_tool_state` and the
    /// sub-agent commands of E412, a new or a removed device of E415a.
    pub(crate) fn tools_changed(&self, organization_id: &str, workspace_id: &str) {
        // Sync, and called beside the store: the work is a task of its own.
        let (engine, organization_id, workspace_id) = (self.clone(), organization_id.to_string(), workspace_id.to_string());
        tokio::spawn(async move { engine.restart_for_tools(&organization_id, &workspace_id).await });
    }

    /// Sets the waits of section 20 of CONTRACTS-5.md for the starts and
    /// the requests that come after this call: a test makes them short.
    pub fn set_agent_waits(&self, waits: AgentWaits) {
        match self.chats().waits.lock() {
            Ok(mut now) => *now = waits,
            Err(_) => tracing::error!("the waits of the agents: their lock is poisoned"),
        }
    }

    /// The waits of section 20 of CONTRACTS-5.md, as they are now.
    pub(crate) fn agent_waits(&self) -> AgentWaits {
        self.chats().waits.lock().map(|waits| waits.clone()).unwrap_or_default()
    }

    // ------------------------------------------------------------ helpers

    fn chats(&self) -> &Chats {
        &self.inner.chats
    }

    /// A place where a test holds a start, as the archive's `crash_point`
    /// stops a task: with the hook of a test set to `name`, the first task
    /// that comes here waits until the test lets it go on. Outside the
    /// tests it is nothing.
    #[cfg(test)]
    async fn pause_point(&self, name: &str) {
        let hook = &self.chats().pause;
        let here = hook.at.lock().is_ok_and(|mut at| at.take_if(|at| *at == name).is_some());
        if here {
            hook.reached.notify_one();
            hook.go.notified().await;
        }
    }

    #[cfg(not(test))]
    async fn pause_point(&self, _name: &str) {}

    /// Sequence-only progress stays off the host stream. Sample it without
    /// subscribing to the journal or waiting on a busy chat.
    pub(crate) fn worker_activity(&self, chat_id: &str) -> Result<Option<(pb::Chat, bool)>, EngineError> {
        let Some(chat) = self.chats().all.lock().map_err(poisoned)?.get(chat_id).cloned() else {
            return Ok(None);
        };
        let Ok(st) = chat.state.try_lock() else { return Ok(None) };
        let tool = st.open.iter().any(|open| {
            matches!(&open.started.body,
            Some(EventBody::ItemStarted(item)) if item.item.as_ref().is_some_and(|item| item.kind() == pb::ItemKind::ToolCall))
        });
        Ok(Some((st.chat(), tool)))
    }

    /// The chat of an ID. `NOT_FOUND` for none.
    fn chat(&self, chat_id: &str) -> Result<Arc<Chat>, EngineError> {
        if let Some(chat) = self.chats().all.lock().map_err(poisoned)?.get(chat_id) {
            return Ok(chat.clone());
        }
        match self.store(|s| s.chat(chat_id))? {
            // Its journal did not open at the start of the engine.
            Some(_) => Err(EngineError::internal(
                "the chat",
                "its journal did not open at the start of the engine. The log has the cause",
            )),
            None => Err(EngineError::not_found(format!("no chat {chat_id}"))),
        }
    }

    fn add_chat(&self, state: State) -> Result<Arc<Chat>, EngineError> {
        let chat = Arc::new(Chat {
            chat_id: state.row.chat_id.clone(),
            workspace_id: state.row.workspace_id.clone(),
            dir: self.paths().chat(&state.row.chat_id),
            events: broadcast::channel(SESSION_SUBSCRIBER_QUEUE).0,
            in_turn: AtomicBool::new(false),
            turns_begun: AtomicU64::new(0),
            exited: watch::channel(0).0,
            stops: AtomicU64::new(0),
            frames_checked: watch::channel(0).0,
            state: AsyncMutex::new(state),
        });
        self.chats()
            .all
            .lock()
            .map_err(poisoned)?
            .insert(chat.chat_id.clone(), chat.clone());
        Ok(chat)
    }

    fn all_chats(&self) -> Vec<Arc<Chat>> {
        self.chats()
            .all
            .lock()
            .map(|all| all.values().cloned().collect())
            .unwrap_or_default()
    }

    /// True from the start of the planned stop of the agents on.
    pub(crate) fn chats_stopping(&self) -> bool {
        self.chats().stopping.load(Ordering::SeqCst)
    }

    fn set_slot(&self, chat_id: &str, idle_since: Option<Instant>) {
        if let Ok(mut slots) = self.chats().slots.lock()
            && let Some(slot) = slots.get_mut(chat_id)
        {
            *slot = idle_since;
        }
    }

    /// The agent processes that run, each with the ID of its workspace. One
    /// that ended is left out, also when the system gave its ID to another
    /// process since: the start time must still be the same.
    pub(crate) fn agent_processes(&self) -> Vec<(String, u32)> {
        let Ok(processes) = self.chats().processes.lock() else {
            return Vec::new();
        };
        processes
            .values()
            .filter(|(_, agent)| agent.start_time != 0 && procinfo::start_time(agent.pid).is_ok_and(|now| now == agent.start_time))
            .map(|(workspace_id, agent)| (workspace_id.clone(), agent.pid))
            .collect()
    }

    /// The agent process that the engine started last for the chat, while
    /// it has its slot: its pid and its start time as read at its start
    /// (CONTRACTS-30.md 4.3). It may have ended since: the caller compares
    /// the start time.
    pub(crate) fn agent_process(&self, chat_id: &str) -> Option<ProcessIdentity> {
        let processes = self.chats().processes.lock().ok()?;
        processes.get(chat_id).map(|(_, agent)| *agent)
    }

    fn free_slot(&self, chat_id: &str) {
        if let Ok(mut slots) = self.chats().slots.lock() {
            slots.remove(chat_id);
        }
        if let Ok(mut processes) = self.chats().processes.lock() {
            processes.remove(chat_id);
        }
    }

    fn idle_since(&self, chat_id: &str) -> Option<Instant> {
        self.chats().slots.lock().ok()?.get(chat_id).copied().flatten()
    }

    fn save_row(&self, st: &State) {
        if let Err(error) = self.store(|s| s.update_chat(&st.row)) {
            tracing::error!(%error, chat = %st.row.chat_id, "the row of a chat could not be written");
        }
    }

    /// Puts the chat on the `host` stream when a field of section 3.1
    /// changed: not for each event.
    fn publish_chat(&self, st: &mut State) {
        let now = st.chat();
        let listed = |chat: &pb::Chat| pb::Chat {
            last_seq: 0,
            active_ms: 0,
            ..chat.clone()
        };
        if let Some(old) = &st.published {
            if now.failure_set_aside.is_some() && now.last_turn == old.last_turn && now.last_seq > old.last_seq {
                // A late limit frame or a cancelled prompt can advance the
                // journal after end_turn saved the row used by Set aside.
                let saved = tokio::task::block_in_place(|| {
                    st.journal.sync().map_err(journal_error)?;
                    self.store(|s| s.update_chat(&st.row))
                });
                if let Err(error) = saved {
                    tracing::error!(%error, chat = %st.row.chat_id, "could not save the new boundary of a failed chat");
                    return;
                }
            } else if listed(old) == listed(&now) {
                return;
            }
        }
        self.registry().publish(|snapshot| {
            crate::engine::upsert(&mut snapshot.chats, &now, |old| old.chat_id == now.chat_id);
            Some(Event::ChatUpserted(now.clone()))
        });
        // Part 17 (CONTRACTS-17.md 7.6): the progress of its workspace follows.
        self.inner.progress.changed(&now.workspace_id);
        st.published = Some(now);
    }

    /// The chats for the snapshot of a start, in the order of the store.
    pub(crate) async fn chats_for_snapshot(&self) -> Result<Vec<pb::Chat>, EngineError> {
        let mut chats = Vec::new();
        for row in self.store(|s| s.chats())? {
            let Ok(chat) = self.chat(&row.chat_id) else { continue };
            let mut st = chat.state.lock().await;
            let now = st.chat();
            st.published = Some(now.clone());
            chats.push(now);
        }
        Ok(chats)
    }

    fn fold_context(&self, st: &State, agent_version: &str) -> Result<FoldContext, EngineError> {
        let workspace = self.workspace(&st.row.workspace_id)?;
        let project = self.project(&workspace.project_id)?;
        Ok(FoldContext {
            chat_id: st.row.chat_id.clone(),
            organization_id: project.organization_id,
            workspace_id: st.row.workspace_id.clone(),
            agent: st.row.agent.clone(),
            kind: st.decoder.kind(),
            agent_version: agent_version.to_string(),
            account: st.row.account.clone(),
        })
    }

    /// Writes the usage rows of a list of stored events.
    fn store_usage(&self, st: &State, agent_version: &str, events: &[pb::AgentEvent]) {
        let written = self
            .fold_context(st, agent_version)
            .and_then(|context| self.store(|s| s.insert_usage(&fold(&context, events))));
        if let Err(error) = written {
            tracing::error!(%error, chat = %st.row.chat_id, "the usage rows of a chat could not be written");
        }
    }

    // ------------------------------------------------------- the one path

    /// Everything that enters a chat: the journal, the decoder, the
    /// numbers, the subscribers (section 6.4, step 4). What is not
    /// journaled is decided by the kind of the chat (CONTRACTS-5.md 4.2).
    fn record(&self, chat: &Chat, st: &mut State, source: Source, payload: &[u8]) -> Result<Recorded, EngineError> {
        self.record_parsed(chat, st, source, payload, decode::parse(payload))
    }

    /// `record` of a payload that `decode::parse` read: each record is
    /// parsed once.
    fn record_parsed(
        &self,
        chat: &Chat,
        st: &mut State,
        source: Source,
        payload: &[u8],
        parsed: Option<Value>,
    ) -> Result<Recorded, EngineError> {
        let ts = now_ms();
        let mut head = match (source, &parsed) {
            (Source::Agent, Some(frame)) => serde::Deserialize::deserialize(frame).unwrap_or_default(),
            // JSON that a `Value` does not take but the head does (a lone
            // surrogate escape that Node writes when it cuts a string in an
            // emoji, a number past `f64`): read from the bytes, as before.
            (Source::Agent, None) => serde_json::from_slice::<Head>(payload).unwrap_or_default(),
            _ => Head::default(),
        };
        let at = if !decode::journaled_parsed(st.decoder.kind(), source, parsed.as_ref(), payload) {
            None
        } else {
            // The journal is blocking disk code.
            let at = tokio::task::block_in_place(|| st.journal.append(source, ts, payload)).map_err(journal_error)?;
            st.row.active_ms = ts;
            Some(at)
        };
        let events = st.decoder.push_parsed(source, ts, parsed.as_ref(), at);
        let was_in_turn = st.turn.is_some();
        let (mut turn_completed, mut limit, mut failed) = (false, false, false);
        let mut builtins = None;
        let mut approval = false;
        let mut listed = false;
        let mut questions = Vec::new();
        let mut stored = Vec::new();
        for mut event in events {
            st.follow_retry(&event);
            if event.raw_ref.is_none() {
                st.keep_open(&event);
                let _ = chat.events.send(event);
                continue;
            }
            st.row.last_seq += 1;
            event.seq = st.row.last_seq;
            observe_outcome(&mut st.last_turn, &event, event.seq);
            reset_window::observe(&mut st.wait_since, &event);
            if matches!(event.body, Some(EventBody::TurnStarted(_) | EventBody::TurnCompleted(_))) {
                st.failure_set_aside = false;
            }
            match &event.body {
                Some(EventBody::SessionState(state)) => st.session = state.state(),
                Some(EventBody::SessionStarted(started)) => {
                    // The process of before a new session still reports the old one.
                    if !st.holds_old_session() {
                        st.row.native_session_id = started.native_session_id.clone();
                    }
                    st.agent_version = started.agent_version.clone();
                    builtins = Some(start::builtins_of(&started.tools));
                    // CONTRACTS-5.md 3.6: after each handshake the answer of
                    // the agent, for a kind that takes it.
                    if st.decoder.kind().spec().handshake_capabilities {
                        self.take_capabilities(&chat.chat_id, st, &started.capabilities);
                    }
                }
                Some(EventBody::ApprovalRequested(requested)) => {
                    approval = true;
                    // Part 30 (CONTRACTS-30.md section 6): a question of
                    // the agent, never a permission. Its event goes out
                    // below, once the question is kept.
                    if crate::chief::is_question(st.decoder.kind(), &requested.tool_name) {
                        questions.push(requested.request_id.clone());
                    }
                    // The answer of Codex and of ACP needs the JSON `id` of
                    // the request of the agent (CONTRACTS-5.md 4.4 rule 4).
                    let request = match source {
                        Source::Agent if st.decoder.kind().spec().json_rpc => parsed.clone().unwrap_or(Value::Null),
                        _ => Value::Null,
                    };
                    st.pending.push(Pending {
                        request_id: requested.request_id.clone(),
                        input: head
                            .request
                            .as_mut()
                            .and_then(|request| request.input.take())
                            .unwrap_or_else(|| json!({})),
                        event: event.clone(),
                        request,
                    })
                }
                Some(EventBody::ApprovalResolved(resolved)) => st.pending.retain(|pending| pending.request_id != resolved.request_id),
                Some(EventBody::TurnStarted(_)) if st.turn.is_none() => {
                    st.cancel_reset();
                    st.start_prompt = None;
                    st.turn = Some(Turn {
                        turn_id: event.turn_id.clone(),
                        first_seq: event.seq,
                        started_ms: event.ts_ms,
                        version: st.agent_version.clone(),
                        interrupted: false,
                    });
                    chat.begin_turn();
                    self.set_slot(&chat.chat_id, None);
                }
                Some(EventBody::TurnCompleted(completed)) => {
                    turn_completed = true;
                    limit = completed.limit;
                    failed = head.is_error == Some(true) || completed.status() == pb::TurnStatus::Failed;
                    // A turn ended without a limit: every account can be
                    // tried again at the next one (CONTRACTS-6.md 9.2).
                    if !limit {
                        st.limited.clear();
                        st.at_reset = AtReset::No;
                    }
                    st.open.clear();
                }
                Some(EventBody::SessionExited(_)) => st.open.clear(),
                Some(EventBody::Raw(raw)) if raw.native_type == "system/commands_changed" => listed = true,
                Some(EventBody::ItemCompleted(completed)) => {
                    let id = completed.item.as_ref().map(|item| item.item_id.as_str()).unwrap_or_default();
                    st.open.retain(|item| item.started.item_id != id);
                }
                _ => {}
            }
            let _ = chat.events.send(event.clone());
            stored.push(event);
        }
        if was_in_turn || st.turn.is_some() {
            st.turn_events.append(&mut stored);
        } else if stored
            .iter()
            .any(|event| matches!(event.body, Some(EventBody::RatelimitUpdated(_))))
        {
            // Outside a turn the rows of a record are written at once: a
            // limit frame can come after the `result`.
            self.store_usage(st, &st.agent_version, &stored);
        }
        // After the loop: `pending` holds each question, and its event is
        // on the stream of the chat and among the events of the turn, so a
        // listener finds it there the moment the event of Chief arrives.
        for request_id in questions {
            self.chief_event(crate::chief::ChiefEvent::QuestionAsked {
                chat_id: chat.chat_id.clone(),
                workspace_id: chat.workspace_id.clone(),
                request_id,
            });
        }
        Ok(Recorded {
            at,
            turn_completed,
            limit,
            failed,
            response: head.response.map(|response| (response.request_id, response.subtype)),
            builtins,
            approval,
            listed,
            frame: parsed,
        })
    }

    /// The capabilities that a handshake of a Codex or ACP process gave
    /// (`SessionStarted.capabilities`, the names of 3.6). For a Codex entry
    /// with a model provider `account` and `limits` are left out: the
    /// decoder cannot know the entry (S5c review 10). A change is stored,
    /// and `publish_chat` sends it as `chat_upserted`; a store that fails
    /// keeps the old list there, with the cause in the log.
    fn take_capabilities(&self, chat_id: &str, st: &mut State, given: &[String]) {
        let provider = st.model_provider && st.decoder.kind() == AgentKind::Codex;
        let mut now: Vec<String> = given
            .iter()
            .filter(|name| !(provider && [capability::ACCOUNT, capability::LIMITS].contains(&name.as_str())))
            .cloned()
            .collect();
        steer::add_kind_capabilities(st.decoder.kind(), &mut now);
        if now == st.capabilities {
            return;
        }
        if let Err(error) = self.store(|s| s.set_chat_capabilities(chat_id, &now)) {
            tracing::error!(%error, chat = %chat_id, "the capabilities of a chat could not be stored");
        }
        st.capabilities = now;
    }

    /// A note `notice` of the engine in the chat. The text holds no path of
    /// the host (section 5.6).
    fn notice(&self, chat: &Chat, st: &mut State, level: pb::NoticeLevel, text: &str) {
        if let Err(error) = self.record(chat, st, Source::Engine, &notes::notice(level, text)) {
            tracing::error!(%error, chat = %chat.chat_id, text, "a notice could not be written");
        }
    }

    /// A note `notice` with the button of its action and its subject
    /// (CONTRACTS-5.md 18.6). With no action it is the note of part 3.
    pub(crate) fn notice_with(&self, chat: &Chat, st: &mut State, level: pb::NoticeLevel, text: &str, action: &str, subject: &str) {
        // A start that a stop took back (`Failed::stopped`) says nothing.
        if text.is_empty() {
            return;
        }
        let note = match action.is_empty() && subject.is_empty() {
            true => notes::notice(level, text),
            false => notes::notice_action(level, text, action, subject),
        };
        let recorded = self.record(chat, st, Source::Engine, &note);
        if level == pb::NoticeLevel::Error
            && let Some(prompt) = &mut st.start_prompt
        {
            prompt.retryable =
                recorded.is_ok() && action == "retry" && st.starting.is_none() && st.run.as_ref().is_none_or(|run| !run.ready);
        }
        if let Err(error) = recorded {
            tracing::error!(%error, chat = %chat.chat_id, text, "a notice could not be written");
        }
    }

    /// One line to the agent: the `sent` record first, then the line
    /// (section 6.3). `journaled` is what the record holds when it is not
    /// the line itself. The writer task of the process writes the line, so
    /// the lock of the chat is never held over a pipe.
    async fn send_line(&self, chat: &Chat, st: &mut State, line: &[u8], journaled: Option<&[u8]>) -> Result<(), EngineError> {
        self.record(chat, st, Source::Sent, journaled.unwrap_or(line))?;
        match st.process.as_mut() {
            Some(process) => process.write_line(line).await,
            None => Err(failed(ErrorCode::FailedPrecondition, "the chat has no agent process")),
        }
    }

    // -------------------------------------------------------- the process

    fn agent_spec(&self, row: &ChatRow, tools: &start::ToolStart, program: String) -> Result<Spec, EngineError> {
        let workspace = self.workspace(&row.workspace_id)?;
        // No process starts in a workspace that is archived, or on its way
        // there or back (CONTRACTS-6.md section 2): it has no folder.
        self.not_archived(&workspace)?;
        let project = self.project(&workspace.project_id)?;
        let login = self.login_of(&project.organization_id)?;
        let mut env = workspace_env(self.paths(), &project, &workspace, &login);
        env.push(("MCP_TOOL_TIMEOUT".to_string(), HUB_CALL_MAX.as_millis().to_string()));
        env.push((
            "CLAUDE_CODE_MAX_RETRIES".to_string(),
            max_retries(std::env::var("CLAUDE_CODE_MAX_RETRIES").ok()),
        ));
        // CONTRACTS-3.md 18.6 rule 1: Claude says when it holds no line.
        env.push(("CLAUDE_CODE_EMIT_SESSION_STATE_EVENTS".to_string(), "1".to_string()));
        // Part 30 (CONTRACTS-30.md 4.3): a thread reads nothing of its folder.
        let thread_flags = self
            .thread_spec(&project, Some(Family::Claude))
            .map(|thread| thread.args)
            .unwrap_or_default();
        Ok(Spec {
            program: vec![program],
            cwd: workspace_folder(self.paths(), &project, &workspace),
            env,
            config_dir: config_dir(&self.inner.options.home, &row.account),
            model: row.model.clone(),
            effort: row.effort.clone(),
            system_append: self.start_instructions(&project, &workspace, Some(Family::Claude))?.live(),
            mcp_config: hub::mcp_config(&hub_tool(), self.paths().root(), &row.chat_id),
            allowed_tools: hub::allowed_tools(),
            thread_flags,
            resume: row.native_session_id.clone(),
            disallowed_tools: tools.disallowed.clone(),
            agents_json: tools.agents_json.clone(),
            // Made by `start_claude` right before the spawn.
            debug_file: None,
            // CONTRACTS-12.md 9.6: the mode of the digest of this start.
            approval_mode: tools.mode,
        })
    }

    /// Room for one more process (section 6.2). With `AGENT_PROCESSES_MAX`
    /// running, the one that was idle the longest is stopped first.
    fn take_slot(&self, chat_id: &str) -> Result<(), EngineError> {
        let full = || {
            failed(
                ErrorCode::LimitExceeded,
                format!("{AGENT_PROCESSES_MAX} agent processes run, and none of them is idle"),
            )
        };
        let mut slots = self.chats().slots.lock().map_err(poisoned)?;
        if slots.len() >= AGENT_PROCESSES_MAX {
            let mut idle: Vec<(Instant, String)> = slots.iter().filter_map(|(id, since)| Some(((*since)?, id.clone()))).collect();
            idle.sort();
            let all = self.chats().all.lock().map_err(poisoned)?;
            // `try_lock`: a chat that is busy right now is not idle any
            // more, and two chats never wait for each other.
            let stopped = idle.iter().find_map(|(_, id)| {
                let victim = all.get(id)?;
                let mut state = victim.state.try_lock().ok()?;
                if state.turn.is_some() {
                    return None;
                }
                let process = state.process.take()?;
                state.run.as_mut()?.reason = Some("idle");
                // The reader task of that process writes its note `exit`.
                self.stop_taken(victim, &state, process);
                Some(id.clone())
            });
            let id = stopped.ok_or_else(full)?;
            slots.remove(&id);
            if let Ok(mut processes) = self.chats().processes.lock() {
                processes.remove(&id);
            }
        }
        slots.insert(chat_id.to_string(), None);
        Ok(())
    }

    /// The entry of the chat's agent, read at each start: a change of its
    /// command counts from the next process (CONTRACTS-5.md 3.3). An entry
    /// that the registry does not hold, or of another kind, is the notice
    /// of section 21 rule 2.
    fn entry_of(&self, st: &mut State) -> Result<pb::Agent, Failed> {
        let agent = self.store(|s| s.agent(&st.row.agent)).map_err(Failed::retry)?;
        let kind = st.decoder.kind();
        let agent = agent
            .filter(|agent| kind_of_entry(agent) == Some(kind))
            .ok_or_else(|| Failed::new(format!("{NO_AGENT}."), "manage_agents"))?;
        st.model_provider = agent.model_provider.is_some();
        Ok(agent)
    }

    /// A start of a process beside the lock of the chat (lead additions 2
    /// and 20 of card E61; for Claude Code card E66c): the check of 5.10
    /// and the side commands of the agent (`config/read`, `debug config`,
    /// `debug agent`), and for Claude Code the listings of the places below
    /// the workspace folder, run with no lock held, so `stop_chat`, an
    /// interrupt, `send_prompt` and the snapshot of the host never wait for
    /// them. Each side command of OpenCode starts only while the start
    /// holds (`start_holds`), and `stop_chat` and an archive kill its group
    /// (`AcpState::kill_side`). Then, under the lock again, the start goes
    /// on only when it still holds, and the place passes the check of 5.10
    /// with its files of that moment (for Claude Code, with the places
    /// below of the listing); the stop of the owner is compared once more
    /// right before the program runs.
    fn begin_start(&self, chat: &Arc<Chat>, st: &mut State) {
        st.start_prompt = st.queue.first().map(|head| StartPrompt {
            prompt_id: head.row.prompt_id.clone(),
            retryable: false,
        });
        let again = st.starting.is_some();
        st.start_tokens += 1;
        let token = st.start_tokens;
        st.starting = Some((token, st.stops_seen));
        // CONTRACTS-12.md 2.1: the steps of a start, for Claude only.
        if st.decoder.kind() == AgentKind::Claude {
            self.start_begins(chat, st, again);
        }
        // `list_models` waits for this start's own end, not for the failure
        // of an older one (E61 second check, item 3).
        st.acp.failed = None;
        let (engine, chat) = (self.clone(), chat.clone());
        // In the step `prepare` of a Claude start (CONTRACTS-12.md 5).
        let prepare = steps::step_now(st);
        tokio::spawn(async move { engine.start_beside(chat, token).await }.instrument(prepare));
    }

    /// A start beside the lock runs for the chat, and no stop of the owner
    /// came since it began: it gives the head of the queue when it is
    /// ready.
    fn start_runs(&self, chat: &Chat, st: &State) -> bool {
        st.starting.is_some_and(|(_, stops)| stops == chat.stops.load(Ordering::SeqCst))
    }

    /// The start beside the lock with the number `token` may go on: it is
    /// still the chat's start, no stop of the owner or archive came since
    /// it began (`Chat::stops`), the engine does not stop, no process
    /// runs, and the workspace is not archived nor on its way there. Under
    /// the lock: before each side command of OpenCode, after the side
    /// commands, and right before the program runs. A workspace row that
    /// cannot be read is the failed start of 18.6, with `retry` (E61
    /// second check, item 5): the prompt stays `ACCEPTED`, and the owner
    /// is told.
    fn start_holds(&self, chat: &Chat, st: &State, token: u64) -> Result<bool, Failed> {
        let own = st
            .starting
            .is_some_and(|(started, stops)| started == token && stops == chat.stops.load(Ordering::SeqCst));
        if !own || self.chats_stopping() || st.run.is_some() {
            return Ok(false);
        }
        let workspace = self.workspace(&chat.workspace_id).map_err(Failed::retry)?;
        Ok(self.not_archived(&workspace).is_ok())
    }

    async fn start_beside(self, chat: Arc<Chat>, token: u64) {
        // A panic below must not leave the chat with a start that never
        // ends (lead item 16).
        let _free = StartGuard { chat: chat.clone(), token };
        let (begun, listing) = {
            let mut st = chat.state.lock().await;
            // CONTRACTS-12.md section 5: the listing of a Claude start is
            // timed in the step `prepare`.
            let listing = match &st.start {
                Some(start) => tracing::info_span!(parent: start.step_span(), "claude_below"),
                None => tracing::Span::none(),
            };
            let begun = match self.start_holds(&chat, &st, token) {
                Ok(false) => return self.start_taken_back(&chat, &mut st, token),
                Ok(true) => self.entry_of(&mut st).map(|agent| (agent, st.row.account.clone())),
                Err(failed) => Err(failed),
            };
            (begun, listing)
        };
        let prepared = match begun {
            Ok((agent, account)) => self
                .prepare_start(&chat, token, &agent, &account)
                .instrument(listing)
                .await
                .map(|prepared| (prepared, account)),
            Err(failed) => Err(failed),
        };
        let mut st = chat.state.lock().await;
        let started = match (self.start_holds(&chat, &st, token), prepared) {
            // `stop_chat`, an archive, the planned stop of the engine, or a
            // newer start took this one back: no notice, whatever the side
            // commands answered (a killed one fails).
            (Ok(false), _) => return self.start_taken_back(&chat, &mut st, token),
            (Err(failed), _) | (Ok(true), Err(failed)) => Err(failed),
            // The account changed while the side commands ran: they read
            // the config of the other one, so the start begins again.
            (Ok(true), Ok((_, account))) if account != st.row.account => {
                self.begin_start(&chat, &mut st);
                return;
            }
            (Ok(true), Ok((prepared, _))) => self.spawn_prepared(&chat, &mut st, prepared, token).await,
        };
        st.starting = None;
        // `acp_spawn` took it; a start that did not get there leaves no
        // start of `list_models` behind.
        st.acp.models_only = false;
        if let Err(failed) = started {
            self.notice_with(&chat, &mut st, pb::NoticeLevel::Error, &failed.text, failed.action, &failed.subject);
            // A start that a stop took back says nothing, and was stopped.
            let outcome = match failed.text.is_empty() {
                true => steps::Outcome::Stopped,
                false => steps::Outcome::Failed,
            };
            self.end_start(&chat, &mut st, outcome);
            // `list_models` answers with the text of the notice (11.2).
            if st.decoder.kind() == AgentKind::Acp && !failed.text.is_empty() {
                st.acp.failed = Some(failed.text.clone());
            }
            if st.run.is_none() {
                self.park_again(&chat, &mut st);
            }
        }
        self.publish_chat(&mut st);
    }

    /// A start beside the lock that a stop took back: nothing starts, and
    /// that is no notice. Still the chat's start: it ends here, and the
    /// prompt of the engine after a limit waits. A newer start has the chat
    /// now: nothing changes.
    fn start_taken_back(&self, chat: &Chat, st: &mut State, token: u64) {
        if !st.starting.is_some_and(|(started, _)| started == token) {
            return;
        }
        st.starting = None;
        st.acp.models_only = false;
        self.end_start(chat, st, steps::Outcome::Stopped);
        self.park_again(chat, st);
        self.publish_chat(st);
    }

    /// What a start of a process does before its program runs, with no
    /// lock of the chat (5.10, 5.8, 7.1): for Claude Code the listings of
    /// the places below the workspace folder (card E66c).
    async fn prepare_start(&self, chat: &Chat, token: u64, agent: &pb::Agent, account: &str) -> Result<Prepared, Failed> {
        match kind_of_entry(agent) {
            Some(AgentKind::Codex) => self.codex_prepare(chat, token, agent, account).await.map(Prepared::Codex),
            Some(AgentKind::Acp) => self.acp_prepare(chat, token, agent).await.map(Prepared::Acp),
            Some(AgentKind::Claude) => {
                let below = self.claude_below(&chat.workspace_id).await?;
                Ok(Prepared::Claude(ClaudePrep {
                    agent: agent.clone(),
                    below,
                }))
            }
            None => Err(Failed::new(format!("{NO_AGENT}."), "manage_agents")),
        }
    }

    /// The start of a prepared process, under the lock of the chat, after
    /// `start_holds`: each kind checks 5.10 again and the stop of the owner
    /// once more right before its program runs.
    async fn spawn_prepared(&self, chat: &Arc<Chat>, st: &mut State, prepared: Prepared, token: u64) -> Result<(), Failed> {
        match prepared {
            Prepared::Codex(prepared) => self.codex_spawn(chat, st, prepared, token).await,
            Prepared::Acp(prepared) => self.acp_spawn(chat, st, prepared, token).await,
            Prepared::Claude(prepared) => self.start_claude(chat, st, prepared, token).await,
        }
    }

    /// Starts the Claude process of a chat and writes `initialize` (6.2),
    /// under the lock, after `start_holds` (a start beside the lock, card
    /// E66c). The answer comes to the reader task. The check of the
    /// project's own config of Claude Code (CONTRACTS-5.md 5.10, decision
    /// 41), with the places below the workspace folder that `prep` listed
    /// beside the lock and the other places walked now, is the last await
    /// before the program runs: not plain and not allowed, no program runs,
    /// and the notice is the one of a refused start. Then a stop that came
    /// meanwhile, or the planned stop of the engine, starts nothing
    /// (`start_holds` once more). Each failure has its button (18.6): the
    /// program not found `install`, every other one `retry`.
    async fn start_claude(&self, chat: &Arc<Chat>, st: &mut State, prep: ClaudePrep, token: u64) -> Result<(), Failed> {
        let ClaudePrep { agent, below } = prep;
        let tools = self.tool_start(&st.row).await.map_err(Failed::retry)?;
        let program = entry_program(self.paths(), &agent).map_err(|error| claude_failed(error, true))?;
        let row = st.row.clone();
        let (mut spec, tools) = self
            .store_blocking(move |engine| Ok((engine.agent_spec(&row, &tools, program)?, tools)))
            .await
            .map_err(Failed::retry)?;
        let checked = match &st.start {
            Some(start) => tracing::info_span!(parent: start.step_span(), "claude_checked"),
            None => tracing::Span::none(),
        };
        let agent_id = st.row.agent.clone();
        self.claude_checked(&chat.workspace_id, &agent_id, Ok(below), false)
            .instrument(checked)
            .await?;
        // CONTRACTS-12.md section 3: Claude's debug file of this process,
        // made empty by the engine; with none the start goes on. Before the
        // last check of a stop: a stop during this await starts nothing.
        match steps::new_debug_file(&chat.dir).await {
            Ok(file) => spec.debug_file = Some(file),
            Err(error) => {
                tracing::warn!(%error, chat = %chat.chat_id, "the debug file of a Claude start could not be made: it starts with no debug flags")
            }
        }
        self.pause_point("claude:spawn").await;
        if !self.start_holds(chat, st, token)? {
            return Err(Failed::stopped());
        }
        self.take_slot(&chat.chat_id).map_err(Failed::retry)?;
        // The engine calls spawn: the end of `prepare` (2.2).
        self.start_step(chat, st, steps::PREPARE);
        let (process, output) = match AgentProcess::start(&spec, &chat.chat_id) {
            Ok(started) => started,
            Err(error) => {
                self.free_slot(&chat.chat_id);
                tracing::error!(%error, chat = %chat.chat_id, "an agent process did not start");
                let missing = tokio::fs::metadata(&spec.program[0]).await.is_err();
                // The message names the program by its path: not for a client.
                return Err(claude_failed(
                    EngineError::new(error.code, error.message.replace(&spec.program[0], &agent.agent_id)),
                    missing,
                ));
            }
        };
        let init_id = new_id();
        let generation = match self.process_started(chat, st, process, output, spec.model.clone(), !spec.resume.is_empty()) {
            Ok(generation) => generation,
            Err(error) => {
                // No reader would ever end it: it is stopped, and its slot is free.
                self.begin_stop(chat, st, "stopped");
                return Err(Failed::retry(error));
            }
        };
        if let Some(run) = st.run.as_mut() {
            run.init_id = init_id.clone();
            // CONTRACTS-4.md 10.6: what the tools put on its command line.
            run.digest = tools.digest();
            run.mode = tools.mode;
            // Its place passed the check above: the end of each turn of the
            // workspace checks it again (5.10).
            run.config_checked = true;
        }
        // The steps of the start follow this process; its debug file is
        // read while the start runs (2.4).
        if let Some(start) = st.start.as_mut() {
            start.generation = Some(generation);
            if let Some(file) = spec.debug_file.clone() {
                self.watch_debug_file(chat.clone(), start.start_id.clone(), file);
            }
            let cached = self
                .inner
                .agent_status
                .get(&agent, &st.row.account, Instant::now())
                .map(|status| status.version)
                .unwrap_or_default();
            if start.set_version(&cached) {
                self.start_changed(chat, st);
            }
        }
        tokio::spawn(self.clone().init_timer(chat.clone(), generation));
        if tools.too_large {
            self.notice(chat, st, pb::NoticeLevel::Warning, start::AGENTS_TOO_LARGE);
        }
        let line = json!({ "type": "control_request", "request_id": init_id, "request": { "subtype": "initialize" } });
        if let Err(error) = self.send_line(chat, st, line.to_string().as_bytes(), None).await {
            self.begin_stop(chat, st, "stopped");
            return Err(Failed::retry(error));
        }
        Ok(())
    }

    /// CONTRACTS-5.md 5.10, before a prompt is delivered to a live Claude
    /// process (CONTRACTS-3.md 6.4, before the note `turn`): true when the
    /// place of the workspace passes the check, with the places below the
    /// workspace folder of `listed` (listed beside the lock right before,
    /// `list_before_prompt`, card E66c) and the other places walked now.
    /// Else the process, which is idle, is stopped with the reason
    /// `stopped`, the notice of a refused start is written (once for this
    /// process), and the prompt stays `ACCEPTED` until `retry_chat` starts
    /// a process whose check passes.
    async fn claude_config_holds(&self, chat: &Arc<Chat>, st: &mut State, listed: Listed) -> bool {
        let already = st.run.as_ref().is_some_and(|run| run.config_refused);
        let refused = match (already, listed) {
            // The check failed during its turn: the notice is written.
            (true, _) => None,
            (false, Some(listed)) => match self.claude_checked(&chat.workspace_id, &st.row.agent, listed, false).await {
                Ok(()) => return true,
                Err(refused) => Some(refused),
            },
            // Not reached: `start_head` lists first.
            (false, None) => Some(Failed::retry(EngineError::internal("the check of 5.10 before a prompt", "no list"))),
        };
        if let Some(run) = st.run.as_mut() {
            run.config_refused = true;
        }
        if let Some(refused) = refused {
            self.notice_with(chat, st, pb::NoticeLevel::Error, &refused.text, refused.action, &refused.subject);
        }
        st.want_start = false;
        self.begin_stop(chat, st, "stopped");
        false
    }

    /// CONTRACTS-5.md 5.10, before the head of the queue goes to a live
    /// Claude process that is ready (card E66c): the places below the
    /// workspace folder are listed in a task of its own, with no lock of
    /// the chat held, and the task comes back to `start_head` with its
    /// list (`listed_before_prompt`). One listing at a time for a process.
    fn list_before_prompt(&self, chat: &Arc<Chat>, st: &mut State) {
        let Some(generation) = st.run.as_ref().map(|run| run.generation) else {
            return;
        };
        if st.listing == Some(generation) {
            return;
        }
        st.listing = Some(generation);
        let stops = st.stops_seen;
        // CONTRACTS-12.md section 5: in the step `checkpoint`, the listing
        // in a span of its own.
        let listing = match &st.start {
            Some(start) => tracing::info_span!(parent: start.step_span(), "listed_before_prompt"),
            None => tracing::Span::none(),
        };
        let step = steps::step_now(st);
        tokio::spawn(
            self.clone()
                .listed_before_prompt(chat.clone(), generation, stops, listing)
                .instrument(step),
        );
    }

    /// The listing of `list_before_prompt` for the process `generation`,
    /// begun when the stops of the owner that took the lock were `stops`.
    /// Then, under the lock again, it is taken back when the process is no
    /// longer the same and live, or a stop of the owner came meanwhile (it
    /// stops the process; `Chat::stops`), or the engine stops. Else the
    /// head goes to the process with this list (`start_head_listed`).
    ///
    /// A boxed future, as `load_pictures`: `start_head` starts this task,
    /// and this task comes back to `start_head`.
    fn listed_before_prompt(
        self,
        chat: Arc<Chat>,
        generation: u64,
        stops: u64,
        listing: tracing::Span,
    ) -> std::pin::Pin<Box<dyn std::future::Future<Output = ()> + Send>> {
        Box::pin(async move {
            let listed = self.claude_below(&chat.workspace_id).instrument(listing).await;
            let mut st = chat.state.lock().await;
            if st.listing == Some(generation) {
                st.listing = None;
            }
            let same = st.process.is_some() && st.run.as_ref().is_some_and(|run| run.generation == generation);
            if !same || chat.stops.load(Ordering::SeqCst) != stops || self.chats_stopping() {
                return;
            }
            self.start_head_listed(&chat, &mut st, false, Some(listed)).await;
            self.publish_chat(&mut st);
        })
    }

    /// CONTRACTS-5.md 5.10, card E66c: a `commands_changed` frame of a live
    /// Claude process. The places of the workspace for Claude are checked
    /// with the files of now in a task of its own (`check_at_frame`), which
    /// lists the places below the workspace folder with no lock of the chat
    /// held; the reader of the process goes on meanwhile, but no prompt and
    /// no answer of the owner to an approval goes to the process before the
    /// check ends (`State::frame_check`). One such check at a time for a
    /// process: a frame that comes during one asks for one more after it.
    /// Nothing is matched by the names that the frame lists. A process that
    /// the check at the end of another chat's turn marked refused (it stops
    /// at the end of its turn) is checked too: a place that fails at its
    /// frame stops it at once, as any process.
    fn claude_commands(&self, chat: &Arc<Chat>, st: &mut State) {
        let Some(generation) = st.run.as_ref().filter(|_| st.process.is_some()).map(|run| run.generation) else {
            return;
        };
        match &mut st.frame_check {
            Some((running, again)) if *running == generation => *again = true,
            _ => {
                st.frame_check = Some((generation, false));
                tokio::spawn(self.clone().check_at_frame(chat.clone(), generation));
            }
        }
    }

    /// The check of `claude_commands` for the process `generation`
    /// (`checks_at_frame`), in a task of its own: one that ends in a panic
    /// fails closed, the process is stopped at once, and the answers and
    /// the prompts that wait for the check go on (`frame_checked`).
    async fn check_at_frame(self, chat: Arc<Chat>, generation: u64) {
        let checked = tokio::spawn(self.clone().checks_at_frame(chat.clone(), generation)).await;
        let Err(error) = checked else { return };
        tracing::error!(%error, chat = %chat.chat_id, "a check at a commands_changed frame ended in a panic: the process is stopped");
        let mut st = chat.state.lock().await;
        if st.frame_check.is_some_and(|(running, _)| running == generation) {
            let live = st.process.is_some() && st.run.as_ref().is_some_and(|run| run.generation == generation);
            if live {
                let failed = Failed::retry(EngineError::internal("the check of 5.10 at a commands_changed frame", "a panic"));
                self.stop_at_once(&chat, &mut st, &failed);
            }
            self.frame_checked(&chat, &mut st, generation).await;
        }
    }

    /// The checks of `check_at_frame` for the process `generation`: the
    /// listing with no lock held, then, under the lock again, the rest of
    /// the check with that list, when the process is still the same and
    /// live (a stop of the owner meanwhile stopped it already; a stop by a
    /// check took it out of the chat). When the
    /// check fails, the process is stopped at once (`stop_at_once`); the
    /// notice of rule 3 has as `subject` the first entry below the
    /// workspace folder that is not plain. Then `frame_checked`, under the
    /// same lock.
    async fn checks_at_frame(self, chat: Arc<Chat>, generation: u64) {
        loop {
            let listed = self.claude_below(&chat.workspace_id).await;
            let mut st = chat.state.lock().await;
            // A process marked refused at the end of another chat's turn is
            // still live: it runs its turn (`claude_commands`).
            let live = st.process.is_some() && st.run.as_ref().is_some_and(|run| run.generation == generation);
            let again = match &mut st.frame_check {
                Some((running, again)) if *running == generation => std::mem::take(again),
                _ => false,
            };
            if live {
                let agent = st.row.agent.clone();
                if let Err(refused) = self.claude_checked(&chat.workspace_id, &agent, listed, true).await {
                    self.stop_at_once(&chat, &mut st, &refused);
                } else if again {
                    continue;
                }
            }
            if st.frame_check.is_some_and(|(running, _)| running == generation) {
                self.frame_checked(&chat, &mut st, generation).await;
            }
            return;
        }
    }

    /// The check at a `commands_changed` frame of the process `generation`
    /// ended, under the lock (card E66c): the answers of the owner that
    /// wait for it go on (`Chat::frames_checked`; each sends only to a
    /// process that still lives), and the head of the queue goes to the
    /// process when it is ready and still lives.
    async fn frame_checked(&self, chat: &Arc<Chat>, st: &mut State, generation: u64) {
        st.frame_check = None;
        chat.frames_checked.send_modify(|ended| *ended += 1);
        if st.process.is_some() && st.run.as_ref().is_some_and(|run| run.generation == generation) {
            self.start_head(chat, st, false).await;
        }
        self.publish_chat(st);
    }

    /// CONTRACTS-5.md 5.10, cards E66b and E66c: a live Claude process whose
    /// places failed the check at a `commands_changed` frame, or that sent a
    /// line too long to read, is stopped at once, also in the middle of a
    /// turn: `SIGKILL` to its group with the reason `stopped`
    /// (`config_refused`, `begin_stop`; the note `exit` ends its turn), the
    /// notice `refused`, and the prompts wait for `retry_chat`.
    fn stop_at_once(&self, chat: &Chat, st: &mut State, refused: &Failed) {
        tracing::info!(chat = %chat.chat_id, text = %refused.text, "a live Claude process failed the check of its places: SIGKILL to the process group (CONTRACTS-5.md 5.10)");
        if let Some(run) = st.run.as_mut() {
            run.config_refused = true;
        }
        self.notice_with(chat, st, pb::NoticeLevel::Error, &refused.text, refused.action, &refused.subject);
        st.want_start = false;
        self.begin_stop(chat, st, "stopped");
    }

    /// The program of a prepared start of Codex or ACP, under the lock and
    /// after `start_holds` (CONTRACTS-5.md 5.2 step 1, 7.1): its slot, the
    /// process with exactly the command line, folder and environment of the
    /// prepare (a start that fails frees the slot and is "<name> did not
    /// start." with `retry`), `process_started` (a note that cannot be
    /// written stops it) with `model`, and the digest of what the tools gave
    /// it. The answer is its number, and whether it is the first process of
    /// the chat.
    async fn run_program(&self, chat: &Arc<Chat>, st: &mut State, program: &Program, model: String) -> Result<(u64, bool), Failed> {
        self.take_slot(&chat.chat_id).map_err(Failed::retry)?;
        let (process, output) = match AgentProcess::start_command(&program.argv, &program.cwd, &program.env, &chat.chat_id) {
            Ok(started) => started,
            Err(error) => {
                self.free_slot(&chat.chat_id);
                // The message names the program by its path: the log only.
                tracing::error!(%error, chat = %chat.chat_id, agent = %program.agent.agent_id, "an agent process did not start");
                return Err(Failed::new(
                    format!("{} did not start. The log of the engine has the cause.", program.agent.name),
                    "retry",
                ));
            }
        };
        let resume = !st.row.native_session_id.is_empty();
        let first = !st.had_process;
        let generation = match self.process_started(chat, st, process, output, model, resume) {
            Ok(generation) => generation,
            Err(error) => {
                // No conversation and no timer would ever end it: it is
                // stopped, and its slot is free (E59 checker, finding 9).
                self.begin_stop(chat, st, "stopped");
                return Err(Failed::retry(error));
            }
        };
        self.keep_digest(chat, st, program.digest, program.mode).await;
        Ok((generation, first))
    }

    /// A Codex or ACP process takes a prompt (after step 4 of
    /// CONTRACTS-5.md 5.2, after the handshake of 7.2, after a change of
    /// the model, 11.3): the head of the queue is delivered, once.
    async fn process_ready(&self, chat: &Arc<Chat>, st: &mut State) {
        match st.run.as_mut() {
            Some(run) if !run.ready && st.process.is_some() => run.ready = true,
            _ => return,
        }
        self.set_slot(&chat.chat_id, Some(Instant::now()));
        self.start_head(chat, st, false).await;
    }

    /// A process of the chat started, of any kind (CONTRACTS-3.md 6.2): it
    /// is a root of the process trees of CONTRACTS-6.md 11.1, it gets its
    /// number, its run (not ready), its reader task and its idle watcher,
    /// and the note `process`. `model` is the model that it runs with, and
    /// `resume` whether it goes on with the session of the chat. The answer
    /// is its number. The caller has its slot (`take_slot`).
    pub(crate) fn process_started(
        &self,
        chat: &Arc<Chat>,
        st: &mut State,
        process: AgentProcess,
        output: mpsc::Receiver<Output>,
        model: String,
        resume: bool,
    ) -> Result<u64, EngineError> {
        // A start time of 0: the process ended already, and is no root.
        let identity = ProcessIdentity {
            pid: process.pid(),
            start_time: procinfo::start_time(process.pid()).unwrap_or(0),
        };
        if let Ok(mut processes) = self.chats().processes.lock() {
            processes.insert(chat.chat_id.clone(), (chat.workspace_id.clone(), identity));
        }
        st.started += 1;
        let generation = st.started;
        // With the host, which the notice of a login that failed names
        // (CONTRACTS-12.md 7.1).
        let host = crate::move_in::host_name();
        let note = notes::process_on_host(process.pid(), &st.agent_version, resume, &st.row.account, &host);
        st.process = Some(process);
        st.run = Some(Run {
            generation,
            init_id: String::new(),
            ready: false,
            model,
            reason: None,
            last_line: Instant::now(),
            hooks: HashSet::new(),
            digest: 0,
            stale: false,
            report_tool: self.queued_report_tool(st).unwrap_or_default(),
            config_checked: false,
            config_refused: false,
            // Each kind sets the mode of its start right after this.
            mode: pb::ApprovalMode::Unspecified,
            toggles: HashMap::new(),
            states: false,
            holds: false,
            after: None,
        });
        st.had_process = true;
        tokio::spawn(self.clone().read_process(chat.clone(), generation, output));
        tokio::spawn(self.clone().idle_watcher(chat.clone(), generation));
        self.record(chat, st, Source::Engine, &note)?;
        Ok(generation)
    }

    /// The reader task of one process: each line is a record, and the end
    /// is the note `exit`.
    async fn read_process(self, chat: Arc<Chat>, generation: u64, mut output: mpsc::Receiver<Output>) {
        while let Some(output) = output.recv().await {
            match output {
                Output::Line(line) => self.on_frame(&chat, generation, &line).await,
                Output::TooLong => self.on_too_long(&chat, generation).await,
                Output::NotWritten => self.on_not_written(&chat, generation).await,
                Output::Exit { code, signal } => {
                    self.on_exit(&chat, generation, code, signal).await;
                    return;
                }
            }
        }
    }

    async fn on_frame(&self, chat: &Arc<Chat>, generation: u64, line: &[u8]) {
        let mut st = chat.state.lock().await;
        // The steps of a start, before the frame: the note of a start that
        // ends comes before the first output (CONTRACTS-12.md 2.3).
        let parsed = decode::parse(line);
        self.start_frame(chat, &mut st, generation, parsed.as_ref());
        let recorded = match self.record_parsed(chat, &mut st, Source::Agent, line, parsed) {
            Ok(recorded) => recorded,
            Err(error) => {
                tracing::error!(%error, chat = %chat.chat_id, "a frame of the agent could not be recorded");
                // The frame is lost for good. If it was the `result`, the
                // turn would never end: so the process ends, and its end
                // closes the turn.
                if st.process.is_some() {
                    self.notice_with(
                        chat,
                        &mut st,
                        pb::NoticeLevel::Error,
                        "A frame of the agent could not be written to the journal. The agent was stopped. \
                         The log of the engine has the cause.",
                        "retry",
                        "",
                    );
                    self.end_start(chat, &mut st, steps::Outcome::Failed);
                    self.begin_stop(chat, &mut st, "stopped");
                    self.publish_chat(&mut st);
                }
                return;
            }
        };
        let kind = st.decoder.kind();
        match kind {
            AgentKind::Claude => self.claude_frame(chat, &mut st, &recorded).await,
            AgentKind::Codex => self.codex_frame(chat, &mut st, &recorded).await,
            AgentKind::Acp => self.acp_frame(chat, &mut st, &recorded).await,
        }
        if recorded.approval
            && let Some(at) = recorded.at
            && st.run.as_ref().is_some_and(|run| run.generation == generation)
            && self.approve_all_active(chat, &st)
            && let Err(error) = self.approve_new_permission(chat, &mut st, at).await
        {
            tracing::error!(%error, chat = %chat.chat_id, "could not answer the new permission request");
        }
        // Part 30: how a turn ended, for `ChiefEvent::TurnEnded`.
        let mut ended = None;
        if recorded.turn_completed {
            // The first turn after a change of account at a limit.
            let came_from = st.came_from.take();
            let worked = st.turn_events.iter().any(|event| match &event.body {
                Some(EventBody::ItemCompleted(completed)) => {
                    completed.item.as_ref().is_some_and(|item| item.kind() != pb::ItemKind::UserMessage)
                }
                _ => false,
            });
            ended = self.end_turn(chat, &mut st, true).await;
            match kind {
                AgentKind::Claude => {}
                AgentKind::Codex => self.codex_turn_ended(chat, &mut st, recorded.failed).await,
                AgentKind::Acp => self.acp_turn_ended(chat, &mut st, recorded.failed).await,
            }
            let after = AfterTurn {
                limit: recorded.limit,
                failed: recorded.failed,
                came_from,
                worked,
            };
            // CONTRACTS-3.md 18.6: the agent may still read a steered
            // prompt in a turn of its own; what follows the turn waits.
            match st.steer_holds() {
                true => {
                    if let Some(run) = st.run.as_mut() {
                        run.after = Some(after);
                    }
                }
                // Part 30: a chat that went back to the account it came
                // from waits at that account's limit: for Chief's cards
                // this turn is the one that ended there.
                false => {
                    if self.queue_after_turn(chat, &mut st, after).await {
                        ended = None;
                    }
                }
            }
        }
        // A partial frame changes nothing that the `host` stream holds,
        // except that its first text ends a retry (CONTRACTS-3.md 5.11).
        if recorded.at.is_some() || st.published.as_ref().is_some_and(|chat| chat.retry != st.retry) {
            self.publish_chat(&mut st);
        }
        // Part 30 (CONTRACTS-30.md section 6): after the chat is published,
        // so a card that hears of it reads the state of now.
        self.chief_turn_ended(&chat.chat_id, &chat.workspace_id, ended);
    }

    /// What follows the end of a turn on a process that holds no steered
    /// prompt (CONTRACTS-3.md 18.6): the first of the three moments at
    /// which the queue goes on (7.4). Not when the `result` came while the
    /// process is being stopped: the owner, or the engine, ended this
    /// process. The limit rule is for `claude` and for `codex` with no
    /// model provider: never for `acp` and a model provider (12.4).
    /// True when the chat went back to the account that it came from (part
    /// 30: Chief's cards hear of no end of this turn).
    pub(super) async fn queue_after_turn(&self, chat: &Arc<Chat>, st: &mut State, after: AfterTurn) -> bool {
        let mut gone_back = false;
        if after.limit && self.limit_rule(st) {
            self.at_limit(chat, st);
        } else if let Some(old) = after
            .came_from
            .filter(|_| after.failed && !after.worked && st.next_account.is_none())
        {
            // The new account did not answer (no login, for one): the
            // chat goes back to the account that it came from, where
            // its limit is known, and waits. That account is not tried
            // again by the engine.
            let failed = st.row.account.clone();
            st.limited.insert(failed.clone());
            st.next_account = Some((old, "limit"));
            st.gone_back = Some(failed);
            self.begin_stop(chat, st, "stopped");
            gone_back = true;
        } else if st.next_account.is_some() {
            // The change of account takes effect at the end of the turn
            // (CONTRACTS-6.md 9.1): the end of this process makes it.
            if st.process.is_some() {
                self.begin_stop(chat, st, "stopped");
                st.want_start = !st.queue.is_empty();
            }
        } else if st.process.is_some() && st.run.as_ref().is_some_and(|run| run.config_refused) {
            // CONTRACTS-5.md 5.10: the place changed during this turn.
            self.begin_stop(chat, st, "stopped");
        } else if self.wants_default_model(st) || self.wants_new_session(st) || self.wants_new_tools(st, self.queued_report_tool(st)) {
            self.begin_stop(chat, st, "stopped");
            st.want_start = !st.queue.is_empty();
        } else {
            self.start_head(chat, st, false).await;
        }
        // 5.10: whatever the branch above did (a limit with no other
        // account keeps the process), a process whose place failed the
        // check during this turn stops at its end.
        if st.process.is_some() && st.run.as_ref().is_some_and(|run| run.config_refused) {
            self.begin_stop(chat, st, "stopped");
        }
        gone_back
    }

    /// The Claude conversation of one frame (CONTRACTS-3.md 6.2): the
    /// built-in tools of `init`, the hooks of the owner before the answer
    /// to `initialize`, and that answer.
    async fn claude_frame(&self, chat: &Arc<Chat>, st: &mut State, recorded: &Recorded) {
        if let Some(builtins) = recorded.builtins.clone() {
            self.keep_builtins(&st.row, builtins).await;
        }
        // CONTRACTS-5.md 5.10, card E66c: its commands changed (a skill
        // found below the workspace folder, among others): every place is
        // checked again beside the lock, and the process stops at once
        // when one fails.
        if recorded.listed {
            self.claude_commands(chat, st);
        }
        self.claude_session_state(chat, st, recorded.frame.as_ref()).await;
        if let Some(run) = st.run.as_mut().filter(|run| !run.ready) {
            run.last_line = Instant::now();
            note_hook(&mut run.hooks, recorded.frame.as_ref());
        }
        let answered = match (&recorded.response, &st.run) {
            (Some((request_id, subtype)), Some(run)) if !run.ready && *request_id == run.init_id => Some(subtype == "success"),
            _ => None,
        };
        match answered {
            // The process is ready: the head of the queue is delivered.
            Some(true) => {
                if let Some(run) = st.run.as_mut() {
                    run.ready = true;
                }
                // Up to the user frame: the step `checkpoint` of a start
                // (CONTRACTS-12.md 5).
                let checkpoint = steps::step_now(st);
                async {
                    let sent = self.send_server_choices(chat, st).await;
                    self.set_slot(&chat.chat_id, Some(Instant::now()));
                    // With toggles to answer, their last answer gives the head.
                    if sent && st.run.as_ref().is_some_and(|run| run.toggles.is_empty()) {
                        self.start_head(chat, st, false).await;
                    }
                }
                .instrument(checkpoint)
                .await;
            }
            // The decoder made the notice of the error, with the words of
            // the agent and no action; the notice of the engine after it
            // has `retry` (18.6, lead decision of E61 round 2). The start
            // failed. This is the reader task, which writes the note
            // `exit`: it must not wait for that note.
            Some(false) => {
                self.notice_with(chat, st, pb::NoticeLevel::Error, REFUSED_START, "retry", "");
                self.end_start(chat, st, steps::Outcome::Failed);
                self.begin_stop(chat, st, "stopped");
            }
            None => self.claude_toggled(chat, st, recorded).await,
        }
    }

    /// CONTRACTS-12.md 9.4: the servers the owner turned off or on in
    /// Bastion, as `mcp_toggle` before the user frame. Claude saves a toggle
    /// for one folder only, so every start sends them all, the ones turned
    /// back on too. Each one sent waits for its answer on the run
    /// (`Run::toggles`, `claude_toggled`), at most `AGENT_INIT_WAIT`
    /// (`toggle_timer`). False when the start failed: in `AUTO` choices that
    /// cannot be read, or a toggle that turns a server off and cannot be
    /// sent (`toggles_failed`); in `ASK` such an error is logged and the
    /// start goes on, a card still guards each tool.
    async fn send_server_choices(&self, chat: &Arc<Chat>, st: &mut State) -> bool {
        let Some((generation, auto)) = st.run.as_ref().map(|run| (run.generation, run.mode.is_automatic())) else {
            return false;
        };
        // Part 30 (CONTRACTS-30.md 4.3): a thread loads no server of its
        // agent's own config (`--strict-mcp-config`), so there is none to
        // turn off or on, and Claude answers each toggle "Server not found".
        match self.thread_by_id(&chat.chat_id) {
            Ok(true) => return true,
            Ok(false) => {}
            Err(error) => {
                tracing::warn!(chat = %chat.chat_id, %error, "whether a chat is a thread could not be read: its server choices are sent")
            }
        }
        let choices = match self.server_choices(&st.row.agent) {
            Ok(choices) => choices,
            Err(error) => {
                tracing::warn!(chat = %chat.chat_id, %error, auto, "the servers turned off in Bastion could not be read");
                if auto {
                    self.toggles_failed(chat, st, None);
                }
                return !auto;
            }
        };
        for (server, off) in choices {
            let request_id = new_id();
            let line = bastion_agent::claude::inventory::mcp_toggle(&request_id, &server, !off);
            match self.send_line(chat, st, &line, None).await {
                Ok(()) => {
                    if let Some(run) = st.run.as_mut() {
                        run.toggles.insert(request_id, (server, off));
                    }
                }
                Err(error) => {
                    tracing::warn!(chat = %chat.chat_id, %error, %server, off, auto, "a server choice could not be sent to the agent");
                    if auto && off {
                        self.toggles_failed(chat, st, Some(&server));
                        return false;
                    }
                }
            }
        }
        if st.run.as_ref().is_some_and(|run| !run.toggles.is_empty()) {
            tokio::spawn(self.clone().toggle_timer(chat.clone(), generation));
        }
        true
    }

    /// A `control_response` of a Claude process that is ready: the answer
    /// to one of its `mcp_toggle` requests (9.4). An error that turned a
    /// server off fails the start in `AUTO`; any other error is logged. The
    /// last answer gives the head of the queue.
    async fn claude_toggled(&self, chat: &Arc<Chat>, st: &mut State, recorded: &Recorded) {
        let Some((request_id, subtype)) = &recorded.response else { return };
        let Some(run) = st.run.as_mut().filter(|run| run.ready) else {
            return;
        };
        let Some((server, off)) = run.toggles.remove(request_id) else {
            return;
        };
        let (auto, done) = (run.mode.is_automatic(), run.toggles.is_empty());
        if subtype != "success" {
            tracing::warn!(chat = %chat.chat_id, %server, off, auto, %subtype, "Claude did not take a server choice of Bastion");
            if auto && off {
                return self.toggles_failed(chat, st, Some(&server));
            }
        }
        if done {
            let checkpoint = steps::step_now(st);
            self.start_head(chat, st, false).instrument(checkpoint).await;
        }
    }

    /// `AGENT_INIT_WAIT` after the toggles of the Claude process
    /// `generation` were sent (9.4): those with no answer yet are given up.
    /// In `AUTO` one that turns a server off fails the start; else the head
    /// of the queue goes on.
    async fn toggle_timer(self, chat: Arc<Chat>, generation: u64) {
        tokio::time::sleep(self.agent_waits().init).await;
        let mut st = chat.state.lock().await;
        let Some(run) = st
            .run
            .as_mut()
            .filter(|run| run.generation == generation && !run.toggles.is_empty())
        else {
            return;
        };
        let auto = run.mode.is_automatic();
        let left = std::mem::take(&mut run.toggles);
        if st.process.is_none() {
            return;
        }
        let mut off_left = None;
        for (server, off) in left.into_values() {
            tracing::warn!(chat = %chat.chat_id, %server, off, auto, "Claude did not answer a server choice of Bastion in time");
            if off {
                off_left = Some(server);
            }
        }
        match off_left.filter(|_| auto) {
            Some(server) => self.toggles_failed(&chat, &mut st, Some(&server)),
            None => {
                let checkpoint = steps::step_now(&st);
                self.start_head(&chat, &mut st, false).instrument(checkpoint).await;
            }
        }
        self.publish_chat(&mut st);
    }

    /// The start of a Claude process in `AUTO` failed at the server choices
    /// of 9.4 (`server`: the one that was not turned off; none: the choices
    /// could not be read): the notice with `retry`, and the process stops
    /// before any prompt reaches it. This is the reader task or a timer: it
    /// does not wait for the note `exit`.
    fn toggles_failed(&self, chat: &Chat, st: &mut State, server: Option<&str>) {
        let text = match server {
            Some(server) => format!(
                "The MCP server {server} is off in Bastion, and Claude did not turn it off. The agent was stopped. \
                 The log of the engine has the cause."
            ),
            None => "The MCP servers turned off in Bastion could not be read. The agent was stopped. \
                     The log of the engine has the cause."
                .to_string(),
        };
        self.notice_with(chat, st, pb::NoticeLevel::Error, &text, "retry", "");
        self.end_start(chat, st, steps::Outcome::Failed);
        self.begin_stop(chat, st, "stopped");
    }

    /// A line of the agent above the limit of a record was dropped
    /// (CONTRACTS-3.md 6.2: a warning in the log). The driver does not say
    /// what it was, so for a live Claude process it may be a
    /// `commands_changed` frame, a moment of the check that the engine
    /// would miss (CONTRACTS-5.md 5.10, cards E66b and E66c): the process is
    /// stopped at once. This is the reader task: it does not wait.
    async fn on_too_long(&self, chat: &Arc<Chat>, generation: u64) {
        tracing::warn!(chat = %chat.chat_id, "a line of the agent above the limit of a record was dropped");
        let mut st = chat.state.lock().await;
        let live = st.process.is_some()
            && st.decoder.kind() == AgentKind::Claude
            && st
                .run
                .as_ref()
                .is_some_and(|run| run.generation == generation && !run.config_refused);
        if !live {
            return;
        }
        self.stop_at_once(chat, &mut st, &project_config::too_long());
        self.publish_chat(&mut st);
    }

    /// A line was not written within `AGENT_STOP_WAIT`: the agent does not
    /// read, so it is stopped. This is the reader task: it does not wait.
    async fn on_not_written(&self, chat: &Arc<Chat>, generation: u64) {
        let mut st = chat.state.lock().await;
        if st.process.is_none() || !matches!(&st.run, Some(run) if run.generation == generation) {
            return;
        }
        tracing::warn!(chat = %chat.chat_id, "the agent did not read a line of the engine: it is stopped");
        self.notice_with(
            chat,
            &mut st,
            pb::NoticeLevel::Error,
            "The agent does not read what the engine writes. It was stopped.",
            "retry",
            "",
        );
        self.end_start(chat, &mut st, steps::Outcome::Failed);
        self.begin_stop(chat, &mut st, "stopped");
        self.publish_chat(&mut st);
    }

    async fn on_exit(&self, chat: &Arc<Chat>, generation: u64, code: Option<i32>, signal: Option<String>) {
        let mut st = chat.state.lock().await;
        let run = st.run.take();
        st.process = None;
        self.free_slot(&chat.chat_id);
        let reason = run.as_ref().and_then(|run| run.reason);
        let ready = run.as_ref().is_some_and(|run| run.ready);
        let refused = run.as_ref().is_some_and(|run| run.config_refused);
        let kind = st.decoder.kind();
        if kind == AgentKind::Claude && reason.is_none() && run.is_some_and(|run| !run.ready) {
            self.notice_with(
                chat,
                &mut st,
                pb::NoticeLevel::Error,
                "The agent ended before it answered the start request. The log of the engine has what it printed.",
                "retry",
                "",
            );
        }
        // A start of this process that did not end (CONTRACTS-12.md 2.2):
        // an end that the engine caused is a stop; a crash, or a place that
        // failed its check, a failure.
        if st.start.as_ref().is_some_and(|start| start.generation == Some(generation)) {
            let outcome = match reason {
                Some(_) if !refused => steps::Outcome::Stopped,
                _ => steps::Outcome::Failed,
            };
            self.end_start(chat, &mut st, outcome);
        }
        let note = notes::exit(code, signal.as_deref(), reason.unwrap_or("crashed"));
        if let Err(error) = self.record(chat, &mut st, Source::Engine, &note) {
            tracing::error!(%error, chat = %chat.chat_id, "the note of the end of a process could not be written");
            // The decoder saw no note, so it made no event. The process is
            // gone all the same: no turn runs, and nothing waits for it.
            // The next `process` note, or the next start of the engine,
            // puts the journal right.
            st.session = pb::SessionState::Exited;
            st.pending.clear();
            st.open.clear();
            st.retry = None;
        }
        let ended = self.end_turn(chat, &mut st, false).await;
        match kind {
            AgentKind::Claude => {}
            AgentKind::Codex => self.codex_exited(chat, &mut st, reason.is_some(), ready).await,
            AgentKind::Acp => self.acp_exited(chat, &mut st, reason.is_some(), ready).await,
        }
        self.apply_account(chat, &mut st);
        if let Some(failed) = st.gone_back.take() {
            let text = format!("Account {failed} did not answer; this chat waits on {}", st.row.account);
            self.notice(chat, &mut st, pb::NoticeLevel::Warning, &text);
            self.wait_at_limit(chat, &mut st);
        }
        chat.exited.send_replace(generation);
        if std::mem::take(&mut st.want_start) {
            self.start_head(chat, &mut st, true).await;
        }
        // The turn that the engine was to start again did not start (the
        // engine stops, the new process did not start or ended before it
        // was ready): the journal says that it waits.
        if st.run.is_none() {
            self.park_again(chat, &mut st);
        }
        self.publish_chat(&mut st);
        // Part 30 (CONTRACTS-30.md section 6): a turn that the end of its
        // process ended, after the chat is published.
        self.chief_turn_ended(&chat.chat_id, &chat.workspace_id, ended);
    }

    /// True when the owner set the model of the chat back to the default
    /// of the agent, and the live process runs with another one. No line
    /// tells a process that: it is stopped when no turn runs, and the next
    /// one starts with no `--model`.
    fn wants_default_model(&self, st: &State) -> bool {
        st.process.is_some() && st.row.model.is_empty() && st.run.as_ref().is_some_and(|run| !run.model.is_empty())
    }

    /// True when the owner asked for a new session of the agent while this
    /// process lived: it holds the old session, so it is stopped when no
    /// turn runs, and the next one starts with no `--resume` (5.5).
    fn wants_new_session(&self, st: &State) -> bool {
        st.process.is_some() && st.holds_old_session()
    }

    /// None when there is no new head. Never restart merely because an
    /// agent is idle or handling the automatic continuation of a limit.
    fn queued_assignment(&self, st: &State) -> Result<Option<bool>, EngineError> {
        let Some(head) = st.queue.first().filter(|_| st.again.is_none()) else {
            return Ok(None);
        };
        crate::chief::worker_report::queued(self, &st.chat(), &head.row.prompt_id, &head.row.author).map(Some)
    }

    fn queued_report_tool(&self, st: &State) -> Option<bool> {
        match self.queued_assignment(st) {
            Ok(needed) => needed,
            Err(error) => {
                tracing::warn!(%error, "Cannot verify the tools of a queued worker");
                None
            }
        }
    }

    /// True when the tools of the live process changed (CONTRACTS-4.md
    /// 10.6), or the approval mode that the chat runs in is not the one
    /// that the process started in (CONTRACTS-12.md 9.6): it is stopped
    /// when no turn runs, and the next one starts with the new command
    /// line. A mode that cannot be read counts as changed.
    fn wants_new_tools(&self, st: &State, report_tool: Option<bool>) -> bool {
        let Some(run) = st.run.as_ref().filter(|_| st.process.is_some()) else {
            return false;
        };
        run.stale
            || report_tool.is_some_and(|needed| needed != run.report_tool)
            || match self.chat_approval_mode(&st.row.chat_id, &st.row.agent) {
                Ok(mode) => mode != run.mode,
                Err(error) => {
                    tracing::error!(%error, chat = %st.row.chat_id, "the approval mode of a chat could not be read: its process starts again");
                    true
                }
            }
    }

    /// Takes the process of a chat out and stops it in a task of its own:
    /// a stop can take seconds, and the lock is free for it. The reader
    /// task of the process writes the note `exit`. The answer is the number
    /// of the process that is being stopped, also when another stop took it
    /// already. `None`: the chat has no process.
    fn begin_stop(&self, chat: &Chat, st: &mut State, reason: &'static str) -> Option<u64> {
        let generation = st.run.as_ref()?.generation;
        if let Some(process) = st.process.take() {
            if let Some(run) = st.run.as_mut() {
                run.reason = Some(reason);
            }
            self.stop_taken(chat, st, process);
            // Stopping the process can take seconds before its exit reaches the stream.
            if st.published.as_ref().is_some_and(|chat| chat.turn_started_ms.is_some()) {
                self.publish_chat(st);
            }
        }
        self.free_slot(&chat.chat_id);
        Some(generation)
    }

    /// Stops a process taken out of its chat (`st`), in a task of its own
    /// with no lock of a chat held, by CONTRACTS-5.md 5.10: a process whose
    /// place failed the check is stopped by `SIGKILL` to its group, from
    /// whichever branch its turn boundary reaches here, since a Claude that
    /// ends by itself runs its `SessionEnd` hooks, which may be the ones
    /// just written. Every other stop of a `claude` process runs the check
    /// first, in the task: a hook that a program outside the engine wrote
    /// since the last check must not run either. A place that is not plain
    /// and not allowed, or a check that cannot end (an error, a panic of its
    /// walk), is the same `SIGKILL`; else, and for the other kinds, it is
    /// the stop of CONTRACTS-3.md 7. It holds a stop of the engine up for
    /// the time of one check, whose walks are bounded (`WALK_ENTRIES_MAX`
    /// entries each, rule 6) and whose listings and looks of the places
    /// below the workspace folder end within one `TOOL_TIMEOUT` (card
    /// E66c).
    fn stop_taken(&self, chat: &Chat, st: &State, mut process: AgentProcess) {
        if st.run.as_ref().is_some_and(|run| run.config_refused) {
            process.kill();
            return;
        }
        let claude = (st.decoder.kind() == AgentKind::Claude)
            .then(|| (self.clone(), chat.workspace_id.clone(), st.row.agent.clone(), chat.chat_id.clone()));
        tokio::spawn(async move {
            if let Some((engine, workspace_id, agent, chat_id)) = claude
                && let Err(refused) = engine.claude_config(&workspace_id, &agent).await
            {
                tracing::info!(chat = %chat_id, action = refused.action, text = %refused.text, "the Claude config of the workspace failed the check before a stop: SIGKILL to the process group (CONTRACTS-5.md 5.10)");
                process.kill();
                return;
            }
            process.stop().await;
        });
    }

    /// Stops the process of a chat, and returns when its note `exit` is
    /// written. Never for the reader task of that process: it writes the
    /// note.
    async fn stop_process(&self, chat: &Arc<Chat>, mut st: MutexGuard<'_, State>, reason: &'static str) {
        let Some(generation) = self.begin_stop(chat, &mut st, reason) else {
            return;
        };
        drop(st);
        let mut exited = chat.exited.subscribe();
        let _ = exited.wait_for(|newest| *newest >= generation).await;
    }

    /// The start failed when the agent did not answer `initialize` and was
    /// silent for `AGENT_INIT_WAIT` with no hook of the owner running, or
    /// at `AGENT_INIT_MAX` in any case (CONTRACTS-3.md 6.2). The owner's
    /// `SessionStart` hooks run before the answer: on the 14, under 20
    /// starts, one took more than 30 seconds (test 13, 12 Nov).
    async fn init_timer(self, chat: Arc<Chat>, generation: u64) {
        // The waits of section 20 of CONTRACTS-5.md: a test makes them short.
        let waits = self.agent_waits();
        let (init, init_max) = (waits.init, waits.init_max);
        let started = Instant::now();
        let mut wait = init;
        let mut st = loop {
            tokio::time::sleep(wait).await;
            let st = chat.state.lock().await;
            let Some(run) = st
                .run
                .as_ref()
                .filter(|run| st.process.is_some() && run.generation == generation && !run.ready)
            else {
                return;
            };
            let now = Instant::now();
            if now.duration_since(started) >= init_max {
                break st;
            }
            let silent = now.duration_since(run.last_line);
            if run.hooks.is_empty() && silent >= init {
                break st;
            }
            // A hook runs: look again in a while. Else: when the silence would reach the wait.
            wait = if run.hooks.is_empty() { init - silent } else { init };
            wait = wait.min(init_max.saturating_sub(now.duration_since(started)));
        };
        let text = format!(
            "The agent did not answer the start request in {} seconds. It was stopped. The prompt waits in the queue.",
            started.elapsed().as_secs()
        );
        self.notice_with(&chat, &mut st, pb::NoticeLevel::Error, &text, "retry", "");
        self.end_start(&chat, &mut st, steps::Outcome::Failed);
        self.stop_process(&chat, st, "stopped").await;
    }

    /// The idle stop of section 6.2, for one process.
    async fn idle_watcher(self, chat: Arc<Chat>, generation: u64) {
        let mut wait = AGENT_IDLE_STOP;
        loop {
            tokio::time::sleep(wait).await;
            let st = chat.state.lock().await;
            if st.process.is_none() || !matches!(&st.run, Some(run) if run.generation == generation) {
                return;
            }
            // The queue of a chat in `LIMIT_WAIT` waits for the owner: its
            // process does not live for it.
            let nothing_waits = st.again.is_none() && (st.queue.is_empty() || st.limit_wait().is_some());
            match idle_left(self.idle_since(&chat.chat_id), nothing_waits, Instant::now()) {
                Some(left) => wait = left,
                None => return self.stop_process(&chat, st, "idle").await,
            }
        }
    }

    /// The planned stop of the engine: every agent process is stopped with
    /// the reason `engine_stop` (section 6.2), and the side command of a
    /// start beside the lock is killed with its group and waited for (E61
    /// second check, item 1): at the drop of the runtime `kill_on_drop`
    /// reaches its leader only, and a child of its group would write into
    /// the worktree after the engine. `bastiond` calls it before the
    /// registry shuts down. It returns after `AGENTS_STOP_MAX` at the
    /// latest: a chat that is busy for longer must not hold the engine.
    pub async fn stop_agents(&self) {
        self.chats().stopping.store(true, Ordering::SeqCst);
        // CONTRACTS-12.md 9.1: every inventory session of Claude ends too.
        self.end_inventory_sessions(None);
        // The outside servers stop before the agents (CONTRACTS-4.md 21.4).
        self.stop_mcp_servers().await;
        let deadline = tokio::time::Instant::now() + AGENTS_STOP_MAX;
        let stops: Vec<_> = self
            .all_chats()
            .into_iter()
            .map(|chat| {
                let (engine, chat_id) = (self.clone(), chat.chat_id.clone());
                let stop = tokio::spawn(async move {
                    let mut st = chat.state.lock().await;
                    let side = st.acp.kill_side();
                    tokio::join!(engine.stop_process(&chat, st, "engine_stop"), engine.end_side(&chat, side));
                });
                (chat_id, stop)
            })
            .collect();
        for (chat, stop) in stops {
            match tokio::time::timeout_at(deadline, stop).await {
                Ok(Ok(())) => {}
                Ok(Err(error)) => tracing::error!(%error, %chat, "the stop of an agent process failed"),
                // Its task goes on, for as long as the engine still lives.
                Err(_) => tracing::error!(%chat, "the agent process of a chat did not stop in time: the engine goes on"),
            }
        }
    }

    // ----------------------------------------------------------- the turn

    /// Starts the head of the queue when no turn runs (section 7.4). A
    /// start that fails is a notice in the chat, and the prompt stays.
    ///
    /// `asked`: the owner asked for it, with `send_prompt` or `retry_chat`.
    /// Only then a process is started, now or after the end of the one
    /// that is being stopped. Else the head goes to a process that is ready
    /// (after a `result`), or it waits: the owner looks first.
    async fn start_head(&self, chat: &Arc<Chat>, st: &mut State, asked: bool) {
        self.start_head_listed(chat, st, asked, None).await;
    }

    /// `start_head`. `listed`: the places below the workspace folder that
    /// `list_before_prompt` listed beside the lock for the live Claude
    /// process right before (card E66c). With none, the head of the queue
    /// goes to a live Claude process only after such a listing.
    async fn start_head_listed(&self, chat: &Arc<Chat>, st: &mut State, asked: bool, listed: Listed) {
        // In a planned stop nothing starts, and that is no notice. The agent
        // may still read a steered prompt: the queue waits for it (18.6).
        if st.turn.is_some() || self.chats_stopping() || st.steer_holds() {
            return;
        }
        // The prompt of the engine after a limit goes first. Without it the
        // queue of a chat in `LIMIT_WAIT` waits for the owner's choice
        // (CONTRACTS-6.md 9.2).
        if st.again.is_none() && !st.again_accepted() && (st.queue.is_empty() || st.limit_wait().is_some()) {
            // A ready process with nothing to send: no first reply comes
            // for its start (CONTRACTS-12.md 2.1).
            if st.run.as_ref().is_some_and(|run| run.ready && run.toggles.is_empty()) {
                self.end_start(chat, st, steps::Outcome::Stopped);
            }
            return;
        }
        // This lock also serializes model and effort changes. Recheck on
        // every return from startup, before the queued prompt starts a turn.
        let report_tool = match self.queued_assignment(st) {
            Ok(needed) => needed,
            Err(error) => {
                tracing::warn!(%error, chat = %chat.chat_id, "Held a queued worker prompt");
                self.notice_with(
                    chat,
                    st,
                    pb::NoticeLevel::Error,
                    "The queued assignment could not be verified. Restore its worker, model and effort before retrying, or cancel it.",
                    "retry",
                    "",
                );
                self.end_start(chat, st, steps::Outcome::Failed);
                return;
            }
        };
        match (&st.run, st.process.is_some()) {
            (None, _) if !asked => {}
            // A start beside the lock runs: it gives the head when it is ready.
            (None, _) if self.start_runs(chat, st) => {}
            // Every kind starts beside the lock: Codex and ACP run their
            // side commands there, Claude Code its listings (card E66c).
            (None, _) => {
                self.back_to_first(chat, st);
                self.begin_start(chat, st);
            }
            // CONTRACTS-12.md 9.4: the answers to the server choices of a
            // Claude start come here again (`claude_toggled`, `toggle_timer`).
            (Some(run), true) if run.ready && !run.toggles.is_empty() => {}
            // The head waits for a process with the default model, or with
            // no session of before.
            (Some(run), true)
                if run.ready && (self.wants_default_model(st) || self.wants_new_session(st) || self.wants_new_tools(st, report_tool)) =>
            {
                self.begin_stop(chat, st, "stopped");
                st.want_start = true;
            }
            (Some(run), true) if run.ready => {
                // ACP: the model of the chat first after the start of `list_models` (CONTRACTS-5.md 11.2).
                if st.decoder.kind() == AgentKind::Acp && self.acp_before_prompt(chat, st).await {
                    return;
                }
                // CONTRACTS-5.md 5.10: a live Claude process reads its
                // settings again, so its place is checked before each prompt:
                // the places below the workspace folder are listed beside the
                // lock first (card E66c), and the listing comes back here.
                let claude = st.decoder.kind() == AgentKind::Claude;
                // A check at a `commands_changed` frame of this process runs
                // beside the lock: no prompt goes to it before that check
                // ends, which comes back here (`frame_checked`, card E66c).
                let generation = st.run.as_ref().map(|run| run.generation);
                if claude && st.frame_check.is_some_and(|(running, _)| Some(running) == generation) {
                    return;
                }
                let mut listed = listed;
                if claude && listed.is_none() && !st.run.as_ref().is_some_and(|run| run.config_refused) {
                    self.list_before_prompt(chat, st);
                    return;
                }
                // Codex takes a picture as its path (CONTRACTS-5.md 5.3):
                // its bytes are not read. The reading task takes the list.
                if st.decoder.kind() != AgentKind::Codex && !self.pictures_ready(chat, st, &mut listed) {
                    return;
                }
                let holds = match &st.start {
                    Some(start) => tracing::info_span!(parent: start.step_span(), "claude_config_holds"),
                    None => tracing::Span::none(),
                };
                if claude && !self.claude_config_holds(chat, st, listed).instrument(holds).await {
                    self.end_start(chat, st, steps::Outcome::Failed);
                    return;
                }
                // Before the checkpoint: a restore must see the turn.
                chat.begin_turn();
                if let Err(error) = self.deliver(chat, st).await {
                    tracing::error!(%error, chat = %chat.chat_id, "a prompt could not be given to the agent");
                    self.notice_with(
                        chat,
                        st,
                        pb::NoticeLevel::Error,
                        "The prompt could not be given to the agent. The log of the engine has the cause.",
                        "retry",
                        "",
                    );
                    self.end_start(chat, st, steps::Outcome::Failed);
                }
                chat.in_turn.store(st.turn.is_some(), Ordering::SeqCst);
            }
            // It starts: the answer to `initialize` comes here again.
            (Some(_), true) => {}
            // It is being stopped: its end comes here again.
            (Some(_), false) => st.want_start |= asked,
        }
    }

    /// True when the head of the queue can be given to the agent: it has
    /// no picture, or its pictures are read. Else a task reads them, with
    /// no lock of the chat held over a file of megabytes, and comes back
    /// to `start_head` with `listed` (the listing of a Claude check that
    /// came before it, card E66c), which it takes.
    fn pictures_ready(&self, chat: &Arc<Chat>, st: &mut State, listed: &mut Listed) -> bool {
        let (prompt_id, paths) = match (&st.again, st.queue.first()) {
            (Some(again), _) => (again.prompt_id.clone(), pictures_of(&again.blocks)),
            (None, Some(head)) => (head.row.prompt_id.clone(), pictures_of(&head.preview.blocks)),
            (None, None) => return true,
        };
        if paths.is_empty() || st.loaded.as_ref().is_some_and(|(loaded, _)| *loaded == prompt_id) {
            return true;
        }
        if !std::mem::replace(&mut st.loading, true) {
            tokio::spawn(self.clone().load_pictures(chat.clone(), prompt_id, paths, listed.take()));
        }
        false
    }

    /// Reads the pictures of one prompt, then gives the head of the queue
    /// to a process that is ready, with `listed` (`pictures_ready`). It
    /// starts no process: the owner can have stopped the chat in between.
    ///
    /// A boxed future, as `listed_before_prompt`: `start_head` starts this
    /// task, and this task comes back to `start_head`.
    fn load_pictures(
        self,
        chat: Arc<Chat>,
        prompt_id: String,
        paths: Vec<String>,
        listed: Listed,
    ) -> std::pin::Pin<Box<dyn std::future::Future<Output = ()> + Send>> {
        Box::pin(async move {
            let pictures = self.read_pictures(&chat, paths).await;
            let mut st = chat.state.lock().await;
            st.loading = false;
            st.loaded = Some((prompt_id, pictures));
            self.start_head_listed(&chat, &mut st, false, listed).await;
            // Not given to the agent (no process is ready, or the head is
            // another prompt now): megabytes do not wait in memory. They
            // are read again when the head starts.
            st.loaded = None;
            self.publish_chat(&mut st);
        })
    }

    /// The blocks of an accepted prompt, from its `prompt` note.
    fn prompt_blocks(&self, chat: &Chat, row: &ChatPromptRow) -> Result<Vec<pb::PromptBlock>, EngineError> {
        read::blocks_at(
            &chat.dir,
            RecordRef {
                segment: row.segment,
                offset: row.offset,
            },
        )
    }

    /// Accepts a prompt: the note, `sync`, the row, the queue (section 7.3
    /// rule 2). `first`: at the head of the queue, for the prompt that the
    /// engine makes after a limit. `author`: who wrote it (CONTRACTS-30.md
    /// 2.1), empty for the owner; the note and the row keep it.
    fn accept(
        &self,
        chat: &Chat,
        st: &mut State,
        prompt_id: &str,
        blocks: &[pb::PromptBlock],
        first: bool,
        author: &str,
    ) -> Result<(), EngineError> {
        let recorded = self.record(chat, st, Source::Engine, &notes::prompt_by(prompt_id, blocks, author))?;
        let at = recorded
            .at
            .ok_or_else(|| EngineError::internal("the prompt", "its note has no place"))?;
        // From here the engine owns the prompt (7.1).
        tokio::task::block_in_place(|| st.journal.sync()).map_err(journal_error)?;
        let row = ChatPromptRow {
            chat_id: chat.chat_id.clone(),
            prompt_id: prompt_id.to_string(),
            state: pb::PromptState::Accepted,
            segment: at.segment,
            offset: at.offset,
            accepted_ms: st.row.active_ms,
            author: author.to_string(),
        };
        self.store(|s| s.insert_chat_prompt(&row))?;
        let queued = Queued {
            row,
            preview: preview_of(prompt_id, blocks),
        };
        match first {
            true => st.queue.insert(0, queued),
            false => st.queue.push(queued),
        }
        Ok(())
    }

    /// Steps 2 and 3 of section 6.4 for the head of the queue.
    async fn deliver(&self, chat: &Arc<Chat>, st: &mut State) -> Result<(), EngineError> {
        // The prompt of the engine after a limit: accepted here and
        // delivered at once, so that it never waits in a queue that a
        // restart of the engine would put in another order.
        if let Some(again) = st.again.take() {
            if let Err(error) = self.accept(chat, st, &again.prompt_id, &again.blocks, true, &again.author) {
                st.again = Some(again);
                return Err(error);
            }
            st.again_id = Some(again.prompt_id);
        }
        let Some(head) = st.queue.first().map(|queued| queued.row.clone()) else {
            return Ok(());
        };
        let blocks = tokio::task::block_in_place(|| self.prompt_blocks(chat, &head))?;
        // The owner chose another model since the process started (6.3).
        // Codex takes the model in each `turn/start` (CONTRACTS-5.md 5.6),
        // ACP in `acp_prompt` (7.3).
        let model = st.row.model.clone();
        let kind = st.decoder.kind();
        if kind == AgentKind::Claude && !model.is_empty() && st.run.as_ref().is_some_and(|run| run.model != model) {
            let line = json!({ "type": "control_request", "request_id": new_id(), "request": { "subtype": "set_model", "model": model } });
            self.send_line(chat, st, line.to_string().as_bytes(), None).await?;
            if let Some(run) = st.run.as_mut() {
                run.model = model;
            }
        }
        let turn_id = new_id();
        let checkpoint = match &st.start {
            Some(start) => tracing::info_span!(parent: start.step_span(), "take_checkpoint"),
            None => tracing::Span::none(),
        };
        self.checkpoint_note(chat, st, pb::CheckpointKind::BeforePrompt, &turn_id)
            .instrument(checkpoint)
            .await;
        // The row of the turn holds the state before its note (section 9 rule 1).
        let decoder_state = st.decoder.state();
        let first_seq = st.row.last_seq + 1;
        let note = notes::turn_by(&turn_id, &head.prompt_id, &blocks, &head.author);
        let recorded = self.record(chat, st, Source::Engine, &note)?;
        let at = recorded
            .at
            .ok_or_else(|| EngineError::internal("the turn", "its note has no place"))?;
        let row = ChatTurnRow {
            chat_id: chat.chat_id.clone(),
            turn_no: st.turn_no + 1,
            turn_id,
            first_seq,
            segment: at.segment,
            offset: at.offset,
            decoder_version: decoder_version(st.decoder.kind()),
            decoder_state,
        };
        self.store(|s| {
            s.insert_chat_turn(&row)?;
            s.set_chat_prompt_state(&chat.chat_id, &head.prompt_id, pb::PromptState::Delivered)
        })?;
        st.turn_no = row.turn_no;
        st.queue.remove(0);
        st.again_id = None;
        let pictures = match st.loaded.take() {
            Some((prompt_id, pictures)) if prompt_id == head.prompt_id => pictures,
            _ => HashMap::new(),
        };
        match kind {
            AgentKind::Claude => {
                let (line, journaled) = user_frame(&blocks, &pictures);
                self.send_line(chat, st, &line, journaled.as_deref()).await?;
                // The user frame is written: the end of `checkpoint` (2.2).
                self.start_step(chat, st, steps::CHECKPOINT);
                Ok(())
            }
            AgentKind::Codex => self.codex_prompt(chat, st, &blocks).await,
            AgentKind::Acp => self.acp_prompt(chat, st, &blocks, &pictures).await,
        }
    }

    /// A turn ended: by the `result` of the agent, or by the end of its
    /// process (section 6.4, step 5). Does nothing when none was open.
    /// The answer is for `ChiefEvent::TurnEnded` (CONTRACTS-30.md section
    /// 6): how the turn ended (`chief::turn_end`) when no prompt of the
    /// chat waits, else `None`.
    async fn end_turn(&self, chat: &Arc<Chat>, st: &mut State, by_result: bool) -> Option<Option<String>> {
        // The end of a turn and the end of a process end every call of the
        // chat that waits (CONTRACTS-4.md 5.3); the decoder already ended
        // its questions, so the calls write no second note.
        self.inner.hub_calls.end_chat(&chat.chat_id);
        if st.turn.is_some() && by_result {
            let turn_id = st.turn.as_ref().map(|turn| turn.turn_id.clone()).unwrap_or_default();
            self.checkpoint_note(chat, st, pb::CheckpointKind::TurnEnd, &turn_id).await;
            self.probe_limits(&st.row.agent, &st.row.account, "turn_end", &chat.chat_id, &turn_id);
        }
        // CONTRACTS-5.md 5.10: at the end of every turn of the workspace,
        // the live Claude processes there are checked again. Beside this
        // lock: it takes the locks of other chats.
        if st.turn.is_some() {
            tokio::spawn(self.clone().check_claude_processes(chat.workspace_id.clone(), chat.chat_id.clone()));
        }
        if let Err(error) = tokio::task::block_in_place(|| st.journal.sync()) {
            tracing::error!(%error, chat = %chat.chat_id, "the journal of a chat could not be synced");
        }
        self.save_row(st);
        let turn = st.turn.take()?;
        let events = std::mem::take(&mut st.turn_events);
        self.store_usage(st, &turn.version, &events);
        chat.in_turn.store(false, Ordering::SeqCst);
        if st.process.is_some() {
            self.set_slot(&chat.chat_id, Some(Instant::now()));
        }
        match st.queue.is_empty() {
            true => crate::chief::turn_end(&events, self.limit_rule(st)),
            false => None,
        }
    }

    // ----------------------------------------------------------- commands

    pub(crate) async fn create_chat(&self, create: pb::CreateChat) -> Result<pb::Chat, EngineError> {
        self.create_chat_in(create, "", String::new()).await
    }

    /// Only the user's CreateChat command may opt into most-room selection.
    /// Chief plans also create top-level chats, with an ordered account forecast.
    pub(crate) async fn create_user_chat(&self, create: pb::CreateChat) -> Result<pb::Chat, EngineError> {
        self.create_chat_from(create, "", String::new(), true).await
    }

    /// `create_chat`, with the parent of a nested chat (`run_agent`, empty
    /// for a chat of the owner) and its first title.
    async fn create_chat_in(&self, create: pb::CreateChat, parent_chat_id: &str, title: String) -> Result<pb::Chat, EngineError> {
        self.create_chat_from(create, parent_chat_id, title, false).await
    }

    async fn create_chat_from(
        &self,
        create: pb::CreateChat,
        parent_chat_id: &str,
        title: String,
        user_command: bool,
    ) -> Result<pb::Chat, EngineError> {
        let workspace = self.workspace(&create.workspace_id)?;
        if workspace.state != pb::WorkspaceState::Ready as i32 {
            return Err(failed(ErrorCode::FailedPrecondition, "this workspace is not ready"));
        }
        check_model(&create.model)?;
        check_argument("the effort", &create.effort)?;
        // CONTRACTS-5.md 3.3: the ID of an entry of the registry; empty: `claude`.
        let agent_id = match create.agent.as_str() {
            "" => AGENT,
            named => named,
        };
        let agent = self
            .store(|s| s.agent(agent_id))?
            .ok_or_else(|| EngineError::not_found(format!("no agent {agent_id}")))?;
        let kind = kind_of_entry(&agent).ok_or_else(|| EngineError::internal("the registry", "an entry has no kind"))?;
        // Part 30 (CONTRACTS-30.md 4.3 rule 2): a thread of Chief runs only
        // on an agent whose built-in tools the engine can turn off.
        self.refuse_thread_agent(&workspace, &agent)?;
        let selected = if user_command && kind == AgentKind::Claude && create.account.is_empty() {
            let project_id = workspace.project_id.clone();
            self.store_blocking(move |engine| engine.most_room_account(&project_id)).await?
        } else {
            None
        };
        let chose_most_room = selected.is_some();
        let account = match selected {
            Some(name) => name,
            None => self.account_of_new_chat(&workspace.workspace_id, &agent, kind, &create.account)?,
        };
        // 17.2: the model of a chat of a model provider is one of its
        // models; empty, the first.
        let model = match provider_model(&agent, &create.model) {
            Some(first) => first,
            None => create.model,
        };
        if self.store(|s| s.chats_of(&workspace.workspace_id))?.len() >= CHATS_MAX {
            return Err(failed(
                ErrorCode::LimitExceeded,
                format!("a workspace has at most {CHATS_MAX} chats"),
            ));
        }
        let now = now_ms();
        let row = ChatRow {
            chat_id: new_id(),
            workspace_id: workspace.workspace_id,
            agent: agent.agent_id.clone(),
            account,
            title,
            model,
            effort: create.effort,
            native_session_id: String::new(),
            last_seq: 0,
            cuts: 0,
            created_ms: now,
            active_ms: now,
        };
        let dir = self.paths().chat(&row.chat_id);
        let journal = tokio::task::block_in_place(|| Journal::open(&dir)).map_err(journal_error)?;
        // The column "from the start" of CONTRACTS-5.md 3.6.
        let capabilities = first_capabilities(&agent, kind);
        self.store(|s| s.insert_chat_with(&row, parent_chat_id, &capabilities))?;
        let mut state = State::new(row, journal, kind);
        state.capabilities = capabilities;
        state.owner_account = !create.account.is_empty();
        state.chose_most_room = chose_most_room;
        state.parent_chat_id = parent_chat_id.to_string();
        state.model_provider = agent.model_provider.is_some();
        let chat = self.add_chat(state)?;
        let mut st = chat.state.lock().await;
        self.publish_chat(&mut st);
        Ok(st.chat())
    }

    /// The account of a new chat (13.1, CONTRACTS-3.md 3.2, CONTRACTS-6.md
    /// 9.1): for `claude` and `codex`, empty is the organization's first
    /// account of that kind that is not full (9.3), or its first one when
    /// all are, else `a`; `a` or the name of an account of the
    /// organization of that kind (another one: `NOT_FOUND`). A Codex entry
    /// with a model provider: `provider:<provider>`, and an `account` in
    /// the command is `INVALID_ARGUMENT`. `acp`: always `a` (another:
    /// `NOT_FOUND`).
    fn account_of_new_chat(&self, workspace_id: &str, agent: &pb::Agent, kind: AgentKind, asked: &str) -> Result<String, EngineError> {
        if let (AgentKind::Codex, Some(provider)) = (kind, &agent.model_provider) {
            if !asked.is_empty() {
                return Err(EngineError::invalid(format!(
                    "{} uses the model provider {}: a chat of it has no account to choose",
                    agent.name, provider.provider
                )));
            }
            return Ok(format!("provider:{}", provider.provider));
        }
        if kind == AgentKind::Acp {
            return match asked {
                "" | "a" => Ok("a".to_string()),
                named => Err(EngineError::not_found(format!("an ACP agent has no account {named}"))),
            };
        }
        let (accounts, _) = self.kind_accounts_of(workspace_id, kind)?;
        match asked {
            // The first account that is not full (CONTRACTS-6.md 9.3), so a
            // new chat does not hit a limit that is known. All full: the first.
            "" => Ok(accounts
                .iter()
                .find(|account| accounts::qualifies(&self.fresh_limits(kind, account)))
                .or(accounts.first())
                .cloned()
                .unwrap_or_else(|| "a".to_string())),
            "a" => Ok("a".to_string()),
            named if accounts.iter().any(|account| account == named) => Ok(named.to_string()),
            named => Err(EngineError::not_found(format!(
                "the organization has no {} account {named}",
                kind.name()
            ))),
        }
    }

    /// `update_chat` with `account` (CONTRACTS-6.md 9.1, read for the kind
    /// of the chat, 13.1): `a`, or the name of an account of the
    /// organization of that kind (`NOT_FOUND` else) that has its config
    /// folder on this host (`FAILED_PRECONDITION` else: it never logged in
    /// here, and the engine never makes that folder). An ACP chat takes `a`
    /// only (`NOT_FOUND`). A chat of a Codex entry with a model provider
    /// keeps its account (`INVALID_ARGUMENT` for another one).
    fn check_new_account(&self, chat: &Chat, st: &State, account: &str) -> Result<(), EngineError> {
        let kind = st.decoder.kind();
        if kind.spec().config_folder.is_empty() {
            return match account {
                "a" => Ok(()),
                named => Err(EngineError::not_found(format!("an ACP agent has no account {named}"))),
            };
        }
        if kind == AgentKind::Codex && st.model_provider {
            return match account == st.row.account {
                true => Ok(()),
                false => Err(EngineError::invalid(
                    "this chat's agent uses a model provider: its account does not change",
                )),
            };
        }
        if account == "a" {
            return Ok(());
        }
        if !self
            .kind_accounts_of(&chat.workspace_id, kind)?
            .0
            .iter()
            .any(|named| named == account)
        {
            return Err(EngineError::not_found(format!(
                "the organization has no {} account {account}",
                kind.name()
            )));
        }
        if !accounts::account_folder(&self.inner.options.home, kind.name(), account).is_some_and(|folder| folder.is_dir()) {
            return Err(failed(
                ErrorCode::FailedPrecondition,
                format!("account {account} is not logged in on this host"),
            ));
        }
        Ok(())
    }

    pub(crate) async fn update_chat(&self, update: pb::UpdateChat) -> Result<pb::Chat, EngineError> {
        let chat = self.chat(&update.chat_id)?;
        if let Some(title) = &update.title {
            check_title(title)?;
        }
        if let Some(model) = &update.model {
            check_model(model)?;
        }
        if let Some(effort) = &update.effort {
            check_argument("the effort", effort)?;
        }
        let settings = update.model.is_some() || update.effort.is_some();
        let mut st = chat.state.lock().await;
        if let Some(account) = &update.account {
            self.check_new_account(&chat, &st, account)?;
        }
        if let Some(title) = update.title {
            st.row.title = title;
        }
        // A live process gets `set_model` before its next prompt (6.3). A
        // chat of a model provider has one of its models: empty is the
        // first (17.2).
        if let Some(model) = update.model {
            let entry = match st.model_provider {
                true => self.store(|s| s.agent(&st.row.agent))?,
                false => None,
            };
            st.row.model = entry.and_then(|agent| provider_model(&agent, &model)).unwrap_or(model);
        }
        // Back to the default model: an idle process is stopped now, one
        // in a turn at the end of that turn, one that starts when it is ready.
        if st.turn.is_none() && self.wants_default_model(&st) && st.run.as_ref().is_some_and(|run| run.ready) {
            self.begin_stop(&chat, &mut st, "stopped");
        }
        // The effort counts from the next start of a process. Codex takes
        // both in the next `turn/start` (CONTRACTS-5.md 5.6).
        if let Some(effort) = update.effort {
            st.row.effort = effort;
        }
        // ACP: a live process gets the change now or before the next prompt (11.3).
        if settings && st.decoder.kind() == AgentKind::Acp && st.process.is_some() {
            self.acp_settings_changed(&chat, &mut st).await;
        }
        // The account changes at a turn boundary (CONTRACTS-6.md 9.1): now
        // with no process, at the end of an idle process, which is stopped
        // now, or at the end of the process of the turn that runs, which
        // is stopped at the end of that turn.
        if let Some(account) = update.account {
            st.next_account = (account != st.row.account).then_some((account, "user"));
            if st.next_account.is_some() && st.run.is_none() {
                self.apply_account(&chat, &mut st);
            } else if st.next_account.is_some() && st.turn.is_none() {
                // A process that starts for a prompt: the next one takes it.
                // And one whose head waits for its pictures to be read.
                let starting = st.process.is_some() && st.run.as_ref().is_some_and(|run| !run.ready);
                let waited = starting || st.loading;
                self.begin_stop(&chat, &mut st, "stopped");
                st.want_start |= waited && (st.again.is_some() || !st.queue.is_empty());
            }
        }
        // CONTRACTS-5.md 5.5: the session of the agent is forgotten. A live
        // process holds it: it is stopped now when it is idle, at the end of
        // the turn that runs, or when it is ready. The next one starts a new
        // session. The journal and the events of the chat stay.
        if update.new_session == Some(true) {
            st.row.native_session_id.clear();
            st.forget_session = st.run.as_ref().map(|run| run.generation);
            self.notice(&chat, &mut st, pb::NoticeLevel::Info, NEW_SESSION);
            if st.turn.is_none() && self.wants_new_session(&st) && st.run.as_ref().is_some_and(|run| run.ready) {
                self.begin_stop(&chat, &mut st, "stopped");
            }
        }
        if let Some(on) = update.continue_at_reset {
            self.set_reset_choice(&chat, &mut st, on)?;
        }
        self.store(|s| s.update_chat(&st.row))?;
        self.publish_chat(&mut st);
        Ok(st.chat())
    }

    /// Section 7.2: the blocks of a prompt.
    fn check_blocks(&self, workspace_id: &str, blocks: &[pb::PromptBlock]) -> Result<(), EngineError> {
        if blocks.is_empty() || blocks.len() > PROMPT_BLOCKS_MAX {
            return Err(EngineError::invalid(format!("a prompt has 1 to {PROMPT_BLOCKS_MAX} blocks")));
        }
        let mut text_bytes = 0;
        for block in blocks {
            match &block.block {
                Some(Block::Text(text)) => text_bytes += text.len(),
                Some(Block::Attachment(attachment)) => {
                    let workspace = self.workspace(workspace_id)?;
                    let project = self.project(&workspace.project_id)?;
                    if project.chief && !crate::attachments::is_chief_image(attachment) {
                        return Err(EngineError::invalid("Attach a completed image to Chief."));
                    }
                    let folder = attachment_root(self.paths(), &project, &workspace);
                    if attachment_file(&folder, &attachment.path).is_none() {
                        return Err(EngineError::invalid(
                            "an attachment is a file .context/attachments/<id>/<name> of the workspace",
                        ));
                    }
                }
                None => return Err(EngineError::invalid("a block of a prompt is a text or an attachment")),
            }
        }
        if text_bytes > PROMPT_TEXT_MAX_BYTES {
            return Err(EngineError::invalid(format!(
                "the text of a prompt has at most {PROMPT_TEXT_MAX_BYTES} bytes"
            )));
        }
        Ok(())
    }

    /// The turn that a delivered prompt started. Empty when it is not found.
    fn turn_of_prompt(&self, chat: &Chat, st: &State, prompt_id: &str) -> Result<String, EngineError> {
        for turn_no in (1..=st.turn_no).rev() {
            for row in self.store(|s| s.chat_turns(&chat.chat_id, turn_no, turn_no))? {
                let at = RecordRef {
                    segment: row.segment,
                    offset: row.offset,
                };
                if read::note_at(&chat.dir, at)?["prompt_id"].as_str() == Some(prompt_id) {
                    return Ok(row.turn_id);
                }
            }
        }
        Ok(String::new())
    }

    pub(crate) async fn send_prompt(&self, send: pb::SendPrompt) -> Result<pb::PromptStatus, EngineError> {
        self.send_prompt_as(send, "").await
    }

    /// `send_prompt`, with who wrote the prompt (CONTRACTS-30.md 2.1 and
    /// 5.2): empty for the owner, `chief` for Chief, `bastion` for the
    /// engine (a wake, a prompt of a plan), `cli` for the command line,
    /// `agent` for an agent that starts a chat with `run_agent`; any other
    /// author is `INVALID_ARGUMENT`. The author is kept in the row of the
    /// prompt, in its `prompt` note and its `turn` note, and in
    /// `PromptEvent.author`. For `chief`, `bastion` and `cli` the first line
    /// of 5.2 and an empty line come before the first text block: the line
    /// is part of the text that the agent gets. Where a prompt came from is
    /// said by that line of the engine, never guessed from the text, and no
    /// prompt is refused for its words. `agent` has no line: its prompt
    /// reaches only the chat that `run_agent` made. The title that a first
    /// prompt gives its chat is made from the text without that line. A
    /// prompt of the owner is the prompt of before part 30, and only it
    /// sends `ChiefEvent::OwnerPrompt`.
    pub(crate) async fn send_prompt_as(&self, mut send: pb::SendPrompt, author: &str) -> Result<pb::PromptStatus, EngineError> {
        let line = crate::chief::first_line(author)?;
        let chat = self.chat(&send.chat_id)?;
        self.not_archived(&self.workspace(&chat.workspace_id)?)?;
        if !is_valid_id(&send.prompt_id) {
            return Err(EngineError::invalid("the ID of a prompt is a UUID of version 4"));
        }
        let mut st = chat.state.lock().await;
        // A repeat changes nothing and answers with the state of now (7.3 rule 1).
        if let Some(row) = self.store(|s| s.chat_prompt(&chat.chat_id, &send.prompt_id))? {
            // Part 30: a prompt of another author is not a repeat. The IDs of
            // the prompts of Chief's actions and of a plan are known to the
            // command line, which must not take one first and so make the
            // engine's prompt pass as sent (CONTRACTS-30.md 2.1).
            if row.author != author {
                return Err(failed(ErrorCode::FailedPrecondition, "another prompt has this ID"));
            }
            let turn_id = match row.state {
                pb::PromptState::Delivered => tokio::task::block_in_place(|| self.turn_of_prompt(&chat, &st, &send.prompt_id))?,
                _ => String::new(),
            };
            return Ok(pb::PromptStatus {
                prompt_id: send.prompt_id,
                state: row.state as i32,
                turn_id,
            });
        }
        // The title of a first prompt, and what a small model titles (2.md
        // 6.7), before the line of its author.
        let title = title_of(&send.blocks);
        let titled = line.is_some().then(|| send.blocks.clone());
        if let Some(line) = line {
            send.blocks = crate::chief::with_first_line(send.blocks, line);
        }
        self.check_blocks(&chat.workspace_id, &send.blocks)?;
        // CONTRACTS-3.md 18.5 rule 1: the pictures of a prompt to steer are
        // read with no lock held (6.3). Codex takes a picture as its path.
        let paths = match send.steer && st.decoder.kind() != AgentKind::Codex {
            true => pictures_of(&send.blocks),
            false => Vec::new(),
        };
        let mut pictures = HashMap::new();
        if !paths.is_empty() {
            drop(st);
            pictures = self.read_pictures(&chat, paths).await;
            st = chat.state.lock().await;
            // Sent again meanwhile: the repeat answers (7.3 rule 1).
            if self.store(|s| s.chat_prompt(&chat.chat_id, &send.prompt_id))?.is_some() {
                drop(st);
                return Box::pin(self.send_prompt(send)).await;
            }
        }
        if st.queue.len() >= PROMPT_QUEUE_MAX {
            return Err(failed(
                ErrorCode::LimitExceeded,
                format!("at most {PROMPT_QUEUE_MAX} prompts of a chat wait"),
            ));
        }
        self.accept(&chat, &mut st, &send.prompt_id, &send.blocks, false, author)?;
        let name_chat = st.row.title.is_empty() && st.turn_no == 0 && st.queue.len() == 1;
        if name_chat {
            st.row.title = title;
        }
        // CONTRACTS-2.md 6.7: the first message of a chat names the chat, and
        // a workspace that has no title yet, beside the chat (never before
        // its start).
        let name_workspace = st.turn_no == 0 && st.queue.len() == 1 && st.parent_chat_id.is_empty();
        if name_chat || name_workspace {
            let first_line = name_chat.then(|| st.row.title.clone());
            let words = titled.as_deref().unwrap_or(&send.blocks);
            self.title_first_prompt(&chat, first_line, name_workspace, &st.row.agent, &st.row.account, words);
        }
        let status = match send.steer {
            true => self.steer_sent(&chat, &mut st, &send.prompt_id, &pictures).await,
            false => pb::PromptStatus {
                prompt_id: send.prompt_id.clone(),
                state: pb::PromptState::Accepted as i32,
                turn_id: String::new(),
            },
        };
        self.save_row(&st);
        self.publish_chat(&mut st);
        // Part 30 (CONTRACTS-30.md section 3 rule 7, section 6): Chief's
        // cards hear that the owner wrote, after the chat is published.
        if author.is_empty() {
            self.chief_event(crate::chief::ChiefEvent::OwnerPrompt {
                chat_id: chat.chat_id.clone(),
                workspace_id: chat.workspace_id.clone(),
            });
        }
        self.probe_limits(&st.row.agent, &st.row.account, "turn_start", &chat.chat_id, "");
        drop(st);
        // The answer does not wait for the start: what happens after is
        // not an error of this command (7.3 rule 2).
        let engine = self.clone();
        tokio::spawn(async move {
            let mut st = chat.state.lock().await;
            engine.start_head(&chat, &mut st, true).await;
            engine.publish_chat(&mut st);
        });
        Ok(status)
    }

    /// Takes one accepted prompt out of the queue: the note, then the row.
    fn cancel_queued(&self, chat: &Chat, st: &mut State, prompt_id: &str) -> Result<(), EngineError> {
        self.record(chat, st, Source::Engine, &notes::cancel(prompt_id))?;
        self.store(|s| s.set_chat_prompt_state(&chat.chat_id, prompt_id, pb::PromptState::Cancelled))?;
        st.queue.retain(|queued| queued.row.prompt_id != prompt_id);
        if st.start_prompt.as_ref().is_some_and(|start| start.prompt_id == prompt_id) {
            st.start_prompt = None;
        }
        self.start_without_prompt(chat, st);
        Ok(())
    }

    pub(crate) async fn cancel_prompt(&self, cancel: pb::CancelPrompt) -> Result<(), EngineError> {
        let chat = self.chat(&cancel.chat_id)?;
        let mut st = chat.state.lock().await;
        let row = self
            .store(|s| s.chat_prompt(&chat.chat_id, &cancel.prompt_id))?
            .ok_or_else(|| EngineError::not_found(format!("no prompt {}", cancel.prompt_id)))?;
        match row.state {
            // CONTRACTS-3.md 18.4 rule 4.
            pb::PromptState::Accepted if st.codex.in_flight(&cancel.prompt_id) => {
                return Err(failed(ErrorCode::FailedPrecondition, steer::IN_FLIGHT));
            }
            pb::PromptState::Accepted => self.cancel_queued(&chat, &mut st, &cancel.prompt_id)?,
            pb::PromptState::Delivered => {
                return Err(failed(
                    ErrorCode::FailedPrecondition,
                    "this prompt was given to the agent: its turn started",
                ));
            }
            // Cancelled already: safe to repeat.
            _ => {}
        }
        self.publish_chat(&mut st);
        Ok(())
    }

    /// Dashboard actions follow one observed turn, failed start or limit wait. Keep the
    /// chat locked from the comparison through the ordinary command.
    pub(crate) async fn checked_chat_action(&self, request: pb::CheckedChatAction) -> Result<(), EngineError> {
        use pb::checked_chat_action::Action;

        let (Some(expected), Some(action)) = (request.expected, request.action) else {
            return Err(EngineError::invalid("a Dashboard action needs the observed chat and an action"));
        };
        let chat_id = match &action {
            Action::Interrupt(stop) if stop.cancel_queued => {
                return Err(EngineError::invalid("Dashboard Stop cannot cancel queued prompts"));
            }
            Action::Interrupt(stop) => &stop.chat_id,
            Action::Retry(retry) => &retry.chat_id,
            Action::ContinueAtReset(_) | Action::SetFailureAside(_) => &expected.chat_id,
        };
        if !is_valid_id(chat_id) || chat_id != &expected.chat_id || expected.workspace_id.is_empty() || expected.last_seq == 0 {
            return Err(EngineError::invalid(
                "the action must identify the observed chat, workspace and event",
            ));
        }

        let chat = self.chat(chat_id)?;
        match action {
            Action::SetFailureAside(set) => {
                self.store_blocking(move |engine| {
                    let mut st = chat.state.blocking_lock();
                    engine.check_dashboard_chat(&chat, &st)?;
                    let failure = st
                        .settable_failure()
                        .filter(|_| {
                            set && !st.failure_set_aside
                                && st.chat() == expected
                                && st.turn.is_none()
                                && st.starting.is_none()
                                && st.start_prompt.is_none()
                                && !st.loading
                                && !st.want_start
                                && !st.codex.restart
                                && !st.steer_holds()
                                && st.again.is_none()
                                && !st.again_accepted()
                                && st.run.as_ref().is_none_or(|run| run.ready && run.reason.is_none())
                        })
                        .ok_or_else(|| failed(ErrorCode::FailedPrecondition, "the failed turn is no longer current"))?;
                    engine.store(|store| store.set_failure_aside(&st.row, st.turn_no, &failure))?;
                    st.failure_set_aside = true;
                    engine.publish_chat(&mut st);
                    Ok(())
                })
                .await
            }
            Action::ContinueAtReset(on) => {
                // Keep the lock, SQLite write and in-memory timer update in one
                // blocking task, even if the caller disconnects during the write.
                self.store_blocking(move |engine| {
                    let mut st = chat.state.blocking_lock();
                    engine.check_dashboard_chat(&chat, &st)?;
                    if st.session != pb::SessionState::LimitWait
                        || st.limit_wait() != Some(expected.resets_at_ms)
                        || st.chat_for_check(&expected) != expected
                        || st.turn.is_some()
                        || st.starting.is_some()
                        || st.start_prompt.as_ref().is_some_and(|start| start.retryable)
                        || st.want_start
                        || st.codex.restart
                        || st.loading
                        || st.steer_holds()
                        || st.again.is_some()
                        || st.again_accepted()
                        || st
                            .run
                            .as_ref()
                            .is_some_and(|run| !run.ready || run.reason.is_some() || st.process.is_none())
                    {
                        return Err(failed(
                            ErrorCode::FailedPrecondition,
                            "the chat is no longer waiting at the observed limit",
                        ));
                    }
                    engine.set_reset_choice(&chat, &mut st, on)?;
                    engine.publish_chat(&mut st);
                    Ok(())
                })
                .await
            }
            Action::Interrupt(_) => {
                let mut st = chat.state.lock().await;
                self.check_dashboard_turn(&chat, &st, &expected, &action)?;
                self.interrupt_chat_locked(&chat, &mut st).await
            }
            Action::Retry(_) => {
                let mut st = chat.state.lock().await;
                self.check_dashboard_turn(&chat, &st, &expected, &action)?;
                let waiting = st.start_prompt.as_ref().zip(st.queue.first()).is_some_and(|(prompt, head)| {
                    prompt.retryable && prompt.prompt_id == head.row.prompt_id && head.row.state == pb::PromptState::Accepted
                });
                if !waiting
                    || st.session != pb::SessionState::Exited
                    || st.process.is_some()
                    || st.run.is_some()
                    || st.turn.is_some()
                    || st.starting.is_some()
                    || st.loading
                    || st.steer_holds()
                    || st.again.is_some()
                    || st.limit_wait().is_some()
                {
                    return Err(failed(
                        ErrorCode::FailedPrecondition,
                        "the failed start no longer has a prompt ready to retry",
                    ));
                }
                self.retry_chat_locked(&chat, &mut st).await;
                Ok(())
            }
        }
    }

    fn check_dashboard_chat(&self, chat: &Chat, st: &State) -> Result<(), EngineError> {
        let workspace = self.workspace(&chat.workspace_id)?;
        crate::chief::home::refuse_own(&self.project(&workspace.project_id)?)?;
        self.not_archived(&workspace)?;
        if workspace.state() != pb::WorkspaceState::Ready || !st.parent_chat_id.is_empty() || !st.pending.is_empty() {
            return Err(failed(
                ErrorCode::FailedPrecondition,
                "open a primary chat in a ready workspace and resolve any pending approval",
            ));
        }
        if self.chats_stopping() || chat.stops.load(Ordering::SeqCst) != st.stops_seen || st.next_account.is_some() {
            return Err(failed(ErrorCode::FailedPrecondition, "the chat is stopping or changing account"));
        }
        Ok(())
    }

    fn check_dashboard_turn(
        &self,
        chat: &Chat,
        st: &State,
        expected: &pb::Chat,
        action: &pb::checked_chat_action::Action,
    ) -> Result<(), EngineError> {
        self.check_dashboard_chat(chat, st)?;

        // The host stream omits sequence and timestamp changes alone. The
        // session stream may already have advanced within the running turn.
        let mut actual = st.chat_for_check(expected);
        if st.published.as_ref().is_some_and(|last| last.active_ms == expected.active_ms) {
            actual.active_ms = expected.active_ms;
        }
        if let pb::checked_chat_action::Action::Interrupt(_) = action {
            let live = st
                .running_turn()
                .is_some_and(|turn| (turn.first_seq..=actual.last_seq).contains(&expected.last_seq));
            if !live {
                return Err(failed(
                    ErrorCode::FailedPrecondition,
                    "the observed turn is no longer running or was already interrupted",
                ));
            }
            actual.last_seq = expected.last_seq;
            // Older clients cannot echo the display timestamp. The cursor still identifies the turn.
            if expected.turn_started_ms.is_none() {
                actual.turn_started_ms = None;
            }
        }
        if &actual != expected {
            return Err(failed(
                ErrorCode::FailedPrecondition,
                "the chat changed since it was shown. Refresh and try again",
            ));
        }
        Ok(())
    }

    pub(crate) async fn interrupt_chat(&self, interrupt: pb::InterruptChat) -> Result<(), EngineError> {
        let chat = self.chat(&interrupt.chat_id)?;
        let mut st = chat.state.lock().await;
        if interrupt.cancel_queued {
            // A prompt that Codex is being given is not taken back (18.4 rule 4).
            let queued: Vec<String> = st
                .queue
                .iter()
                .map(|queued| queued.row.prompt_id.clone())
                .filter(|prompt_id| !st.codex.in_flight(prompt_id))
                .collect();
            for prompt_id in queued {
                self.cancel_queued(&chat, &mut st, &prompt_id)?;
            }
            // The prompt that the engine would start after a limit waits
            // before the queue: it goes with it.
            st.again = None;
            st.again_id = None;
            self.start_without_prompt(&chat, &mut st);
        }
        self.interrupt_chat_locked(&chat, &mut st).await
    }

    async fn interrupt_chat_locked(&self, chat: &Arc<Chat>, st: &mut State) -> Result<(), EngineError> {
        let open = st.turn.as_ref().filter(|turn| !turn.interrupted).map(|turn| turn.turn_id.clone());
        if let Some(turn_id) = open
            && st.process.is_some()
        {
            self.interrupt_line(chat, st).await?;
            if let Some(turn) = st.turn.as_mut() {
                turn.interrupted = true;
            }
            tokio::spawn(self.clone().interrupt_timer(chat.clone(), turn_id));
        }
        // Every call of the chat that waits ends (CONTRACTS-4.md 5.3).
        self.inner.hub_calls.end_chat(&chat.chat_id);
        self.publish_chat(st);
        Ok(())
    }

    /// What a turn that runs gets at an interrupt, by the kind of the chat
    /// (CONTRACTS-5.md section 10): the `control_request` of Claude,
    /// `turn/interrupt` of Codex (5.4), `session/cancel` of ACP (7.4).
    async fn interrupt_line(&self, chat: &Arc<Chat>, st: &mut State) -> Result<(), EngineError> {
        match st.decoder.kind() {
            AgentKind::Claude => {
                let line = json!({ "type": "control_request", "request_id": new_id(), "request": { "subtype": "interrupt" } });
                self.send_line(chat, st, line.to_string().as_bytes(), None).await
            }
            AgentKind::Codex => self.codex_interrupt(chat, st).await,
            AgentKind::Acp => self.acp_interrupt(chat, st).await,
        }
    }

    /// No end of the turn in `AGENT_INTERRUPT_WAIT` after an interrupt,
    /// from the command, for every kind: the process is stopped, and the
    /// turn ends by its note `exit` (7.5; CONTRACTS-5.md 5.4, 7.4).
    async fn interrupt_timer(self, chat: Arc<Chat>, turn_id: String) {
        tokio::time::sleep(self.agent_waits().interrupt).await;
        let st = chat.state.lock().await;
        if st.turn.as_ref().is_some_and(|turn| turn.turn_id == turn_id) {
            tracing::warn!(chat = %chat.chat_id, "the agent did not end its turn after an interrupt: it is stopped");
            self.stop_process(&chat, st, "stopped").await;
        }
    }

    /// A settings change cannot authorize an old turn. Recheck the live
    /// process and the current policy under the chat lock at each request.
    fn approve_all_active(&self, chat: &Chat, st: &State) -> bool {
        st.process.is_some()
            && chat.stops.load(Ordering::SeqCst) == st.stops_seen
            && st.next_account.is_none()
            && st.turn.as_ref().is_some_and(|turn| !turn.interrupted)
            && st
                .run
                .as_ref()
                .is_some_and(|run| run.mode == pb::ApprovalMode::ApproveAll && run.ready && run.reason.is_none() && !run.config_refused)
            && !self.chats_stopping()
            && st.frame_check.is_none()
            && !self.wants_new_tools(st, None)
    }

    /// Only the permission just emitted by the agent can be answered.
    /// Never pick a persistent ACP choice or invent an answer to a question.
    async fn approve_new_permission(&self, chat: &Arc<Chat>, st: &mut State, at: RecordRef) -> Result<(), EngineError> {
        let Some(pending) = st.pending.last() else { return Ok(()) };
        let Some(EventBody::ApprovalRequested(request)) = &pending.event.body else {
            return Ok(());
        };
        if pending.event.raw_ref != Some(at.into())
            || request.request_id.is_empty()
            || request.request_id.starts_with("hub-")
            || !request.server.is_empty()
            || request.input_cut
            || crate::chief::is_question(st.decoder.kind(), &request.tool_name)
            || !request.options.contains(&(pb::ApprovalOption::AllowOnce as i32))
            || st.pending.iter().filter(|p| p.request_id == pending.request_id).count() != 1
        {
            return Ok(());
        }
        let tools = self.tool_start(&st.row).await?;
        if tools.mode != pb::ApprovalMode::ApproveAll
            || chat.stops.load(Ordering::SeqCst) != st.stops_seen
            || self.chats_stopping()
            || request.tool_name.is_empty()
            || tools.disallowed.contains(&request.tool_name)
            || st.run.as_ref().is_none_or(|run| run.digest != tools.digest())
        {
            return Ok(());
        }
        let answer = pb::AnswerApproval {
            chat_id: chat.chat_id.clone(),
            request_id: pending.request_id.clone(),
            decision: pb::ApprovalOption::AllowOnce as i32,
            ..Default::default()
        };
        self.answer_agent_permission(chat, st, &answer, pb::ApprovalBy::Agent).await?;
        Ok(())
    }

    /// `answer_approval` (CONTRACTS-3.md section 8, CONTRACTS-5.md section
    /// 9). The decision must be one that the kind of the chat offers:
    /// Claude `ALLOW_ONCE` and `DENY`; Codex these and `DENY_AND_STOP`
    /// (9.2); ACP a `choice_id` of the pending request, or the first choice
    /// whose kind is the decision (9.3). Else `INVALID_ARGUMENT`, and
    /// nothing is written. A request that is not pending answers `done`
    /// and changes nothing. For a pending one the note `approval`, with
    /// the key `choice` (the option ID of ACP, else empty), comes first,
    /// then the answer to the agent (9.1 rule 2). `message` is read only
    /// for a chat with the capability `deny_message` (9.1 rule 4). For a
    /// Claude chat whose live process has a check at a `commands_changed`
    /// frame that runs (CONTRACTS-5.md 5.10, card E66c), the answer waits
    /// for the end of that check, with no lock held; when the process no
    /// longer lives then (the check stopped it), it is `done`, and nothing
    /// is written.
    pub(crate) async fn answer_approval(&self, answer: pb::AnswerApproval) -> Result<(), EngineError> {
        self.answer_approval_if_pending(answer).await.map(|_| ())
    }

    /// Like `answer_approval`, returning `Ok(true)` when a pending request was
    /// answered and `Ok(false)` when it had already resolved or the process
    /// ended while waiting on `frame_check`.
    pub(crate) async fn answer_approval_if_pending(&self, answer: pb::AnswerApproval) -> Result<bool, EngineError> {
        // A question of the engine writes no line to the agent: it is told
        // apart before anything is written (CONTRACTS-4.md 9 rule 3).
        if answer.request_id.starts_with("hub-") {
            return hub_approval::answer_engine_question(self, &answer).await.map(|()| true);
        }
        let chat = self.chat(&answer.chat_id)?;
        let decision = pb::ApprovalOption::try_from(answer.decision).unwrap_or(pb::ApprovalOption::Unspecified);
        let mut st = chat.state.lock().await;
        let kind = st.decoder.kind();
        let spec = kind.spec();
        if !spec.approval_choices && !answer.choice_id.is_empty() {
            return Err(EngineError::invalid(
                "an approval of this agent has no choices: answer with the decision",
            ));
        }
        if answer.choice_id.is_empty() && !spec.approval_options.contains(&decision) {
            return Err(EngineError::invalid(spec.approval_rule));
        }
        if kind == AgentKind::Claude {
            let live = |st: &State| st.run.as_ref().filter(|_| st.process.is_some()).map(|run| run.generation);
            let process = live(&st);
            let mut waited = false;
            while process.is_some() && live(&st) == process && st.frame_check.is_some_and(|(running, _)| Some(running) == process) {
                waited = true;
                let mut ended = chat.frames_checked.subscribe();
                drop(st);
                // The sender lives as long as the chat.
                let _ = ended.changed().await;
                st = chat.state.lock().await;
            }
            if waited && live(&st) != process {
                return Ok(false);
            }
        }
        self.answer_agent_permission(&chat, &mut st, &answer, pb::ApprovalBy::User).await
    }

    async fn answer_agent_permission(
        &self,
        chat: &Arc<Chat>,
        st: &mut State,
        answer: &pb::AnswerApproval,
        by: pb::ApprovalBy,
    ) -> Result<bool, EngineError> {
        let decision = answer.decision();
        // Not pending: another device was first, or the request is over.
        let Some(index) = st.pending.iter().position(|pending| pending.request_id == answer.request_id) else {
            return Ok(false);
        };
        let (input, request) = (st.pending[index].input.clone(), st.pending[index].request.clone());
        let message = match st.capabilities.iter().any(|name| name == capability::DENY_MESSAGE) {
            true => answer.message.as_str(),
            false => "",
        };
        match st.decoder.kind() {
            AgentKind::Claude => {
                let (outcome, response) = match decision {
                    pb::ApprovalOption::AllowOnce => (
                        pb::ApprovalOutcome::AllowOnce,
                        json!({ "behavior": "allow", "updatedInput": input }),
                    ),
                    _ if message.is_empty() => (pb::ApprovalOutcome::Deny, json!({ "behavior": "deny", "message": DENY_MESSAGE })),
                    _ => (pb::ApprovalOutcome::Deny, json!({ "behavior": "deny", "message": message })),
                };
                let line = json!({
                    "type": "control_response",
                    "response": { "subtype": "success", "request_id": answer.request_id, "response": response },
                });
                // The note first, then the line (section 8 rule 2), with the
                // key `choice`, empty, as for every kind (9.1 rule 5,
                // section 22; lead decision of E61 round 2).
                self.record(chat, st, Source::Engine, &approval_note_by(&answer.request_id, outcome, "", by))?;
                self.send_line(chat, st, line.to_string().as_bytes(), None).await?;
            }
            AgentKind::Codex => {
                let outcome = match decision {
                    pb::ApprovalOption::AllowOnce => pb::ApprovalOutcome::AllowOnce,
                    pb::ApprovalOption::DenyAndStop => pb::ApprovalOutcome::DenyAndStop,
                    _ => pb::ApprovalOutcome::Deny,
                };
                let line = codex::codex_answer_line(&request, decision)?;
                self.record(chat, st, Source::Engine, &approval_note_by(&answer.request_id, outcome, "", by))?;
                self.codex_answer(chat, st, &line).await?;
            }
            AgentKind::Acp => {
                let choices = match &st.pending[index].event.body {
                    Some(EventBody::ApprovalRequested(requested)) => requested.choices.clone(),
                    _ => Vec::new(),
                };
                // Checked before the note: an answer that the options of
                // the agent cannot carry writes nothing, and the card stays.
                let (option, outcome) = acp::acp_choice(&request, &choices, &answer.choice_id, decision)?;
                let choice = option.clone().unwrap_or_default();
                self.record(
                    chat,
                    st,
                    Source::Engine,
                    &approval_note_by(&answer.request_id, outcome, &choice, by),
                )?;
                self.acp_answer(chat, st, &request, option.as_deref()).await?;
            }
        }
        self.publish_chat(st);
        Ok(true)
    }

    pub(crate) async fn stop_chat(&self, chat_id: &str) -> Result<(), EngineError> {
        let chat = self.chat(chat_id)?;
        // Before the lock: a start that holds it, or that runs beside it,
        // starts nothing after this.
        let stop = chat.stops.fetch_add(1, Ordering::SeqCst) + 1;
        self.stop_as_owner(&chat, stop, false).await;
        Ok(())
    }

    /// The stop of the owner number `stop` (`stop_chat`, step 1 of an
    /// archive): `owner_stop` under the lock, for an archive the interrupt
    /// line of a turn that runs, then the process with the reason
    /// `stopped` and the side command of a start beside the lock, both
    /// waited for.
    async fn stop_as_owner(&self, chat: &Arc<Chat>, stop: u64, archive: bool) {
        let mut st = chat.state.lock().await;
        let side = self.owner_stop(chat, &mut st, stop);
        let open = st.turn.as_ref().is_some_and(|turn| !turn.interrupted);
        if archive && open && st.process.is_some() {
            // The stop below ends the turn in any case.
            if let Err(error) = self.interrupt_line(chat, &mut st).await {
                tracing::warn!(%error, chat = %chat.chat_id, "the interrupt line of an archive could not be written");
            }
            if let Some(turn) = st.turn.as_mut() {
                turn.interrupted = true;
            }
        }
        self.publish_chat(&mut st);
        tokio::join!(self.stop_process(chat, st, "stopped"), self.end_side(chat, side));
    }

    /// A stop of the owner (`stop_chat`, step 1 of an archive), under the
    /// lock, after `Chat::stops` counted it as the number `stop`: the
    /// engine starts no process for the chat after the end of this one (the
    /// change of account at a limit asks for one, CONTRACTS-6.md 9.2), nor
    /// the one start more of a process that it stopped for a server (5.8
    /// rule 5, item 1). What waits stays for `retry_chat`. A start beside
    /// the lock is taken back (`start_runs`), and the side command that it
    /// runs is killed: the answer is that command, for `end_side`.
    ///
    /// `stops_seen` takes the stop's own number, never the count of now:
    /// with two stops at once, the first one to take the lock must not see
    /// the second, or a start that begins between them would hold after the
    /// second one returned (E61 second check, item 4).
    fn owner_stop(&self, chat: &Chat, st: &mut State, stop: u64) -> Option<AgentProcess> {
        st.start_prompt = None;
        st.stops_seen = st.stops_seen.max(stop);
        // CONTRACTS-12.md 2.2: the step that ran is `FAILED`, and the start
        // is done.
        self.end_start(chat, st, steps::Outcome::Stopped);
        st.want_start = false;
        st.codex.restart = false;
        st.acp.models_only = false;
        // 9.4: a chat that the owner stopped does not go on by itself at a
        // reset, also when the engine was continuing it; his retry does.
        if st.limit_wait().is_some() || st.at_reset == AtReset::Continued {
            st.at_reset = AtReset::Stopped;
            st.cancel_reset();
        }
        self.park_again(chat, st);
        st.acp.kill_side()
    }

    /// Waits for the end of a side command that a stop killed, with its
    /// group, at most `AGENT_STATUS_WAIT` (CONTRACTS-6.md 7.4: no program of
    /// the agent writes into the worktree after the stop returned).
    async fn end_side(&self, chat: &Chat, side: Option<AgentProcess>) {
        let Some(mut side) = side else { return };
        if tokio::time::timeout(self.agent_waits().status, side.stop()).await.is_err() {
            tracing::error!(chat = %chat.chat_id, "a command of OpenCode did not end in time after a stop");
        }
    }

    pub(crate) async fn retry_chat(&self, chat_id: &str) -> Result<(), EngineError> {
        let chat = self.chat(chat_id)?;
        self.not_archived(&self.workspace(&chat.workspace_id)?)?;
        let mut st = chat.state.lock().await;
        self.retry_chat_locked(&chat, &mut st).await;
        Ok(())
    }

    async fn retry_chat_locked(&self, chat: &Arc<Chat>, st: &mut State) {
        // The owner asks again: a server that started against the rule
        // gets its one more start again (CONTRACTS-5.md 5.8 rule 5).
        st.codex.server_stops = 0;
        // The owner continues: the next wait may continue by itself again.
        st.at_reset = AtReset::No;
        // A chat in `LIMIT_WAIT`: the turn that ended at the limit starts
        // again, as the automatic change of account starts it
        // (CONTRACTS-6.md 9.2), under the account that the chat has now.
        if st.limit_wait().is_some() && st.turn.is_none() && st.again.is_none() && !st.again_accepted() {
            st.cancel_reset();
            st.again = Some(self.again_of(chat, st));
            self.probe_limits(&st.row.agent, &st.row.account, "turn_start", &chat.chat_id, "");
        }
        self.start_head(chat, st, true).await;
        self.publish_chat(st);
    }

    // ------------------------------------- the archive of a workspace

    /// The chats of a workspace with a turn that runs, sorted
    /// (CONTRACTS-6.md 7.3).
    pub(crate) fn running_chats_of(&self, workspace_id: &str) -> Vec<String> {
        let mut running: Vec<String> = self
            .all_chats()
            .iter()
            .filter(|chat| chat.workspace_id == workspace_id && chat.in_turn.load(Ordering::SeqCst))
            .map(|chat| chat.chat_id.clone())
            .collect();
        running.sort();
        running
    }

    /// Step 1 of an archive (CONTRACTS-6.md 7.4), for every chat of the
    /// workspace at the same time: a turn that runs gets the interrupt
    /// line, and the process is stopped with the reason `stopped`. From
    /// the first moment the chat is being stopped, so its queue does not
    /// start (CONTRACTS-3.md 7.4), and the queue stays. Returns when the
    /// note `exit` of each process is written, and the side command of a
    /// start beside the lock is gone with its group: no agent writes into
    /// the worktree after that.
    pub(crate) async fn stop_chats_of(&self, workspace_id: &str) {
        // CONTRACTS-12.md 9.1: an inventory session of Claude in its folder ends too.
        match self
            .workspace(workspace_id)
            .and_then(|workspace| Ok(workspace_folder(self.paths(), &self.project(&workspace.project_id)?, &workspace)))
        {
            Ok(folder) => self.end_inventory_sessions(Some(&folder)),
            Err(error) => {
                tracing::warn!(%error, workspace = workspace_id, "the inventory sessions of a workspace that stops were not ended")
            }
        }
        let stops: Vec<_> = self
            .all_chats()
            .into_iter()
            .filter(|chat| chat.workspace_id == workspace_id)
            .map(|chat| {
                let engine = self.clone();
                let stop = chat.stops.fetch_add(1, Ordering::SeqCst) + 1;
                tokio::spawn(async move { engine.stop_as_owner(&chat, stop, true).await })
            })
            .collect();
        for stop in stops {
            if let Err(error) = stop.await {
                tracing::error!(%error, "the stop of a chat for an archive failed");
            }
        }
    }

    /// Takes the chats of a workspace out of the engine, for
    /// `delete_workspace` (CONTRACTS-6.md 7.6): no command finds them any
    /// more, and their `session:` streams end. The rows and the journals
    /// are the caller's.
    pub(crate) fn forget_chats_of(&self, workspace_id: &str) {
        if let Ok(mut all) = self.chats().all.lock() {
            all.retain(|_, chat| chat.workspace_id != workspace_id);
        }
        if let Ok(mut lines) = self.chats().lines.lock() {
            lines.remove(workspace_id);
        }
    }

    // -------------------------------------------- the account of a chat

    /// The prompt that starts a turn again after a limit: the blocks of
    /// the prompt of that turn when the turn made no item of the agent,
    /// else the text `Continue.` (CONTRACTS-6.md 9.2).
    fn again_of(&self, chat: &Chat, st: &State) -> Again {
        // The blocks of the `turn` note, with the author of its prompt
        // (CONTRACTS-30.md 2.1): its first line is in the blocks already.
        let (blocks, author) = match st.decoder.limit_turn() {
            Some(limit) if !limit.worked => tokio::task::block_in_place(|| {
                let turn = self
                    .store(|s| s.newest_chat_turn(&chat.chat_id))?
                    .filter(|turn| turn.turn_id == limit.turn_id);
                match turn {
                    Some(turn) => {
                        let at = RecordRef {
                            segment: turn.segment,
                            offset: turn.offset,
                        };
                        let note = read::note_at(&chat.dir, at)?;
                        Ok((notes::blocks_of(&note["blocks"]), notes::author_of(&note).to_string()))
                    }
                    None => Ok((Vec::new(), String::new())),
                }
            })
            .unwrap_or_else(|error: EngineError| {
                tracing::error!(%error, chat = %chat.chat_id, "the prompt of the turn that ended at a limit could not be read");
                (Vec::new(), String::new())
            }),
            _ => (Vec::new(), String::new()),
        };
        // With no block to send again, the transcript has the prompt.
        // Engine-generated `Continue.` is never the owner's word (2.1, 8.1).
        match blocks.is_empty() {
            true => Again {
                prompt_id: new_id(),
                blocks: vec![pb::PromptBlock {
                    block: Some(Block::Text(CONTINUE.to_string())),
                }],
                author: crate::chief::AUTHOR_BASTION.to_string(),
            },
            false => Again {
                prompt_id: new_id(),
                blocks,
                author,
            },
        }
    }

    /// The limit rule of CONTRACTS-6.md 9.2 holds for the chat: its kind
    /// has limits (`claude`, `codex`) and it has no model provider
    /// (CONTRACTS-5.md 12.4).
    fn limit_rule(&self, st: &State) -> bool {
        st.decoder.kind().spec().limits && !st.model_provider
    }

    /// A turn ended at a usage limit (CONTRACTS-6.md 9.2), for the kind of
    /// the chat (CONTRACTS-5.md 12.4, 13.1). With the
    /// automatic change and a next account: the change of 9.1 and the
    /// start of the turn by the engine. Else the note `limit_wait`: the
    /// queue waits for the owner.
    ///
    /// Two named limits. A new process that dies before its turn (it does
    /// not start, or ends before it is ready) leaves the chat in
    /// `LIMIT_WAIT` on the new account: only a first turn that ends in an
    /// error with no item sends the chat back to the account it came from.
    /// And the ID of the engine's prompt, kept from its acceptance to its
    /// `turn` note so that `retry_chat` starts that head again, is in
    /// memory only: after a restart of the engine in that window a
    /// `retry_chat` makes a second prompt.
    fn at_limit(&self, chat: &Arc<Chat>, st: &mut State) {
        let kind = st.decoder.kind();
        let current = st.row.account.clone();
        st.limited.insert(current.clone());
        let (accounts, automatic) = self.kind_accounts_of(&chat.workspace_id, kind).unwrap_or_else(|error| {
            tracing::error!(%error, chat = %chat.chat_id, "the accounts of a chat at a limit could not be read");
            (Vec::new(), false)
        });
        // An account that the owner chose during the turn comes first. A
        // `result` that came while the process is being stopped starts
        // nothing: the owner stopped the chat.
        let next = (automatic && st.process.is_some())
            .then(|| {
                let chosen = st.next_account.as_ref().map(|(to, _)| to.clone());
                chosen
                    .filter(|to| !st.limited.contains(to))
                    .or_else(|| accounts::next_account(&accounts, &current, &st.limited, |account| self.can_take(kind, account)))
            })
            .flatten();
        match next {
            Some(to) => {
                if !st.next_account.as_ref().is_some_and(|(chosen, _)| *chosen == to) {
                    st.next_account = Some((to, "limit"));
                }
                st.again = Some(self.again_of(chat, st));
                // The end of this process makes the change and starts the next one.
                self.begin_stop(chat, st, "stopped");
                st.want_start = true;
            }
            None => {
                self.wait_at_limit(chat, st);
                if st.next_account.is_some() {
                    self.begin_stop(chat, st, "stopped");
                }
            }
        }
    }

    /// CONTRACTS-6.md 9.3: a prompt starts a process for a chat on a later
    /// account of the order. When an account before it can take the chat
    /// again (its full window reset), the chat goes back to the first such
    /// one before the start, with the note `account` `by` `back`. Only with
    /// the automatic change, never for a chat whose account the owner
    /// chose, and never in the middle of the work of a limit: the prompt
    /// of the engine, a wait, or the first turn on a new account.
    ///
    /// A chat has no process here mostly after the idle stop
    /// (`AGENT_IDLE_STOP`, 1 hour), which is as long as the prompt cache of
    /// Claude Code: the move then costs no cache.
    // ponytail: a start for another reason (a stop by the owner, a restart
    // of the engine) moves the chat too, and its first turn on the first
    // account reads the chat with no cache. Compare the end of its last
    // turn with the cache's life if that cost shows.
    fn back_to_first(&self, chat: &Chat, st: &mut State) {
        if st.chose_most_room && !st.had_process {
            return;
        }
        let busy = st.next_account.is_some() || st.again.is_some() || st.again_accepted() || st.limit_wait().is_some();
        if st.owner_account || busy || st.came_from.is_some() || st.gone_back.is_some() || !self.limit_rule(st) {
            return;
        }
        let kind = st.decoder.kind();
        let (accounts, automatic) = match self.kind_accounts_of(&chat.workspace_id, kind) {
            Ok(found) => found,
            Err(error) => {
                tracing::error!(%error, chat = %chat.chat_id, "the accounts of a chat could not be read; it stays on its account");
                return;
            }
        };
        if !automatic {
            return;
        }
        if let Some(to) = accounts::earlier_account(&accounts, &st.row.account, &st.limited, |account| self.can_take(kind, account)) {
            st.next_account = Some((to, "back"));
            self.apply_account(chat, st);
        }
    }

    /// Writes the note `limit_wait` for the account of now: the chat is in
    /// `LIMIT_WAIT`, with the earliest reset of a full window of that
    /// account, or 0 when its samples name none.
    fn wait_at_limit(&self, chat: &Chat, st: &mut State) {
        let resets_at_ms = accounts::earliest_reset(&self.fresh_limits(st.decoder.kind(), &st.row.account));
        if let Err(error) = self.record(chat, st, Source::Engine, &notes::limit_wait(resets_at_ms)) {
            tracing::error!(%error, chat = %chat.chat_id, "the note of a wait at a limit could not be written");
            st.cancel_reset();
            return;
        }
        self.arm_reset(chat, st);
    }

    /// CONTRACTS-6.md 9.4 (to-do 23): a chat that waits at a limit
    /// continues by itself when an account that it may use has room again,
    /// `reset_grace` after its reset. With the automatic change (and an
    /// account that the owner did not choose), every account of the order
    /// counts, else only the chat's own. The timer is a task of the engine,
    /// no cron job: a restart arms it again from the journal
    /// (`arm_waits_at_start`). Not armed: the setting is off, no account
    /// has room and no reset is known, or the engine continued this chat at
    /// a reset and the limit came back with no turn done in between, which
    /// says so in the chat.
    fn arm_reset(&self, chat: &Chat, st: &mut State) {
        match st.at_reset {
            AtReset::Continued => {
                st.cancel_reset();
                st.at_reset = AtReset::Stopped;
                let text = "The chat did not go on after the reset, so it waits for you. Continue by hand.";
                self.notice(chat, st, pb::NoticeLevel::Warning, text);
            }
            AtReset::Stopped => st.cancel_reset(),
            AtReset::No => self.schedule_reset(chat, st),
        }
    }

    /// Arms 9.4 for every chat that waits at a limit, at the start of the
    /// engine. A reset that passed while the engine was down continues the
    /// chat now, once.
    pub(crate) async fn arm_waits_at_start(&self) {
        if let Err(error) = self
            .store_blocking(|engine| {
                for chat in engine.all_chats() {
                    let mut st = chat.state.blocking_lock();
                    if st.limit_wait().is_some() {
                        engine.arm_reset(&chat, &mut st);
                    }
                }
                Ok(())
            })
            .await
        {
            tracing::error!(%error, "could not check waiting chats at startup");
        }
    }

    /// The timer of 9.4. It reads the clock of the wall in steps of at
    /// most a minute, so a host that slept or changed its clock continues
    /// once when it wakes, never late by the time that it slept.
    async fn continue_at_reset(self, chat_id: String, wait_no: u64) {
        loop {
            let Ok(chat) = self.chat(&chat_id) else { return };
            let due = {
                let st = chat.state.lock().await;
                if st.wait_no != wait_no || st.continues_at == 0 {
                    return;
                }
                st.continues_at
            };
            let now = now_ms();
            if now >= due {
                break;
            }
            tokio::time::sleep(Duration::from_millis((due - now).min(60_000))).await;
        }
        // Many chats at one reset: one after the other.
        let spacing = u64::try_from(self.agent_waits().reset_spacing.as_millis()).unwrap_or(u64::MAX);
        let after = match self.chats().reset_slot.lock() {
            Ok(mut slot) => {
                let now = now_ms();
                let at = now.max(slot.saturating_add(spacing));
                *slot = at;
                at - now
            }
            Err(_) => 0,
        };
        tokio::time::sleep(Duration::from_millis(after)).await;
        let Ok(chat) = self.chat(&chat_id) else { return };
        let mut st = chat.state.lock().await;
        let busy = st.turn.is_some() || st.again.is_some() || st.again_accepted();
        if st.wait_no != wait_no || st.limit_wait().is_none() || busy || self.chats_stopping() {
            return;
        }
        if chat.stops.load(Ordering::SeqCst) != st.stops_seen || st.at_reset != AtReset::No {
            return;
        }
        use reset_window::Delivery;
        let delivery = self.reset_delivery(&chat, &mut st).await;
        st.cancel_reset();
        let to = match delivery {
            Ok(Delivery::Cancel) => {
                self.publish_chat(&mut st);
                return;
            }
            Ok(Delivery::Held) => {
                st.reset_plan = reset_window::Plan::Held;
                self.publish_chat(&mut st);
                return;
            }
            Err(error) => {
                tracing::error!(%error, "could not check the automatic restart before delivery");
                self.publish_chat(&mut st);
                return;
            }
            Ok(Delivery::StillFull) => {
                st.limited.clear();
                self.wait_at_limit(&chat, &mut st);
                self.publish_chat(&mut st);
                return;
            }
            Ok(Delivery::Resume(to)) => to,
        };
        if self.chats_stopping() || chat.stops.load(Ordering::SeqCst) != st.stops_seen {
            self.publish_chat(&mut st);
            return;
        }
        st.limited.clear();
        st.at_reset = AtReset::Continued;
        self.notice(
            &chat,
            &mut st,
            pb::NoticeLevel::Info,
            "The limit reset: this chat goes on by itself.",
        );
        st.again = Some(self.again_of(&chat, &st));
        self.probe_limits(&st.row.agent, &st.row.account, "turn_start", &chat.chat_id, "");
        if to != st.row.account {
            st.next_account = Some((to, "back"));
            // As a change by hand: now with no process, else at the end of
            // the idle process, which takes the start with it.
            if st.run.is_none() {
                self.apply_account(&chat, &mut st);
            } else {
                self.begin_stop(&chat, &mut st, "stopped");
                st.want_start = true;
                self.publish_chat(&mut st);
                return;
            }
        }
        self.start_head(&chat, &mut st, true).await;
        self.publish_chat(&mut st);
    }

    /// The prompt that the engine was to start again after a limit cannot
    /// start now: the chat waits in `LIMIT_WAIT`, so that the journal, and
    /// not only the memory, says that the turn is not done. `retry_chat`
    /// makes the prompt again.
    fn park_again(&self, chat: &Chat, st: &mut State) {
        // A start beside the lock takes the prompt to its new process.
        if self.start_runs(chat, st) {
            return;
        }
        if st.again.take().is_none() {
            return;
        }
        match st.limit_wait() {
            None => self.wait_at_limit(chat, st),
            // A start in a wait that failed (the owner's retry, or the
            // engine's own at a reset): the wait arms again, so it never
            // waits for nothing. A second failure of the engine's start
            // stops it (9.4 rule 5).
            Some(_) if !self.chats_stopping() => self.arm_reset(chat, st),
            Some(_) => {}
        }
    }

    /// Steps 1 and 2 of CONTRACTS-6.md 9.1, with no process: the note
    /// `account`, the copy of the session of the agent (the transcript of
    /// Claude, the session file of Codex by 13.2), and the row of the chat.
    /// The next process starts under the new account, with `--resume` or
    /// `thread/resume`. Does nothing with no change asked.
    fn apply_account(&self, chat: &Chat, st: &mut State) {
        let Some((to, by)) = st.next_account.take() else { return };
        let from = st.row.account.clone();
        if from == to {
            return;
        }
        if let Err(error) = self.record(chat, st, Source::Engine, &notes::account(&from, &to, by)) {
            // No note, no change: the chat stays where its transcript is.
            tracing::error!(%error, chat = %chat.chat_id, "the note of a change of account could not be written");
            return;
        }
        let session = st.row.native_session_id.clone();
        if !session.is_empty() {
            match st.decoder.kind() {
                AgentKind::Claude => self.copy_claude_session(chat, st, &from, &to, &session),
                AgentKind::Codex => self.copy_codex_session(chat, st, &from, &to, &session),
                // One account (13.1): an ACP chat never changes it.
                AgentKind::Acp => {}
            }
        }
        if by == "limit" && st.gone_back.is_none() {
            st.came_from = Some(from);
        }
        st.owner_account = by == "user";
        st.row.account = to;
        self.save_row(st);
        // A chat that waits shows the reset of the account that it has now.
        // Not for the start of the engine's prompt at a reset (9.4).
        if st.limit_wait().is_some() && st.again.is_none() {
            self.wait_at_limit(chat, st);
        }
    }

    /// Step 2 of CONTRACTS-6.md 9.1 for Claude: the transcript of the
    /// session goes to the config folder of `to`.
    fn copy_claude_session(&self, chat: &Chat, st: &mut State, from: &str, to: &str, session: &str) {
        let home = &self.inner.options.home;
        let copied = self
            .workspace(&chat.workspace_id)
            .and_then(|workspace| Ok(workspace_folder(self.paths(), &self.project(&workspace.project_id)?, &workspace)))
            .and_then(|folder| {
                // The agent names the folder of its transcripts after
                // its working folder, with every link resolved.
                let folder = folder.canonicalize().unwrap_or(folder);
                let (from, to) = (accounts::config_folder(home, from), accounts::config_folder(home, to));
                tokio::task::block_in_place(|| accounts::copy_transcript(&from, &to, &folder, session))
                    .map_err(|error| EngineError::internal("the copy of a transcript", error))
            });
        let missing = format!("Account {from} has no transcript of this session. The agent may not find the conversation.");
        let failed = format!(
            "The transcript of this session could not be copied to account {to}. \
             The agent may not find the conversation. The log of the engine has the cause."
        );
        self.copy_notice(chat, st, copied, missing, failed);
    }

    /// The notice of a copy of the session of a chat to its new account
    /// (step 2 of CONTRACTS-6.md 9.1) that did not happen: `missing` when
    /// the old account has no such file, `failed` for an error, whose cause
    /// goes to the log. The texts name no path of the host (CONTRACTS-3.md
    /// 5.6).
    fn copy_notice(&self, chat: &Chat, st: &mut State, copied: Result<accounts::Copied, EngineError>, missing: String, failed: String) {
        let text = match copied {
            Ok(accounts::Copied::Done | accounts::Copied::Same) => return,
            Ok(accounts::Copied::Missing) => missing,
            Err(error) => {
                tracing::error!(%error, chat = %chat.chat_id, "the session of a chat could not be copied to its new account");
                failed
            }
        };
        self.notice(chat, st, pb::NoticeLevel::Warning, &text);
    }

    /// Steps 1 and 2 of CONTRACTS-5.md 13.2 for Codex: the session file of
    /// the thread goes to the same relative path under the `CODEX_HOME` of
    /// `to`. A session ID that is no UUID is not copied, and the change
    /// ends with the notice of a resume that failed (5.5, `new_session`):
    /// no process starts for it until the owner chose. A file that is not
    /// there is a warning: the resume under `to` then fails with that
    /// notice. Step 3 is the next start, with `thread/resume`.
    fn copy_codex_session(&self, chat: &Chat, st: &mut State, from: &str, to: &str, session: &str) {
        let not_copied = |name: &str| {
            format!(
                "The session file of this chat could not be copied to account {to}. \
                 {name} may not find the conversation. The log of the engine has the cause."
            )
        };
        let name = match self.store(|s| s.agent(&st.row.agent)) {
            Ok(Some(agent)) => agent.name,
            // An entry that the registry does not hold any more: its ID.
            Ok(None) => st.row.agent.clone(),
            Err(error) => {
                tracing::error!(%error, chat = %chat.chat_id, "the entry of a Codex chat could not be read: its session file is not copied");
                let text = not_copied("The agent");
                return self.notice(chat, st, pb::NoticeLevel::Warning, &text);
            }
        };
        if !accounts::is_uuid(session) {
            tracing::warn!(chat = %chat.chat_id, "the session of a Codex chat is no UUID: it is not copied to the new account");
            let text = format!("{name} could not find the session of this chat.");
            self.notice_with(chat, st, pb::NoticeLevel::Error, &text, "new_session", "");
            st.want_start = false;
            return;
        }
        let home = &self.inner.options.home;
        let copied = match (accounts::codex_folder(home, from), accounts::codex_folder(home, to)) {
            (Some(from), Some(to)) => tokio::task::block_in_place(|| accounts::copy_codex_session(&from, &to, session)),
            _ => Err(std::io::Error::new(
                std::io::ErrorKind::InvalidInput,
                "an account name that is no folder",
            )),
        };
        let copied = copied.map_err(|error| EngineError::internal("the copy of a session file of Codex", error));
        let missing = format!("Account {from} has no session file of this chat. {name} may not find the conversation.");
        self.copy_notice(chat, st, copied, missing, not_copied(&name));
    }
}

impl State {
    /// A chat with no process, read by the decoder of `kind`. `start.rs`
    /// fills what the journal holds.
    fn new(row: ChatRow, journal: Journal, kind: AgentKind) -> State {
        State {
            decoder: AnyDecoder::new(kind),
            row,
            journal,
            capabilities: Vec::new(),
            forget_session: None,
            // A new chat is `EXITED` with no process (section 6.1).
            session: pb::SessionState::Exited,
            turn_no: 0,
            queue: Vec::new(),
            pending: Vec::new(),
            process: None,
            run: None,
            started: 0,
            turn: None,
            last_turn: None,
            failure_set_aside: false,
            turn_events: Vec::new(),
            agent_version: String::new(),
            open: Vec::new(),
            published: None,
            parent_chat_id: String::new(),
            loading: false,
            loaded: None,
            want_start: false,
            next_account: None,
            limited: HashSet::new(),
            owner_account: false,
            continues_at: 0,
            wait_since: None,
            reset_plan: reset_window::Plan::Off,
            continue_choice: String::new(),
            wait_no: 0,
            at_reset: AtReset::No,
            again: None,
            again_id: None,
            came_from: None,
            gone_back: None,
            had_process: false,
            chose_most_room: false,
            codex: codex::CodexState::default(),
            acp: acp::AcpState::default(),
            starting: None,
            start_tokens: 0,
            start_prompt: None,
            listing: None,
            frame_check: None,
            stops_seen: 0,
            model_provider: false,
            start: None,
            retry: None,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A chat with no engine, its journal in `dir`.
    fn bare_chat(dir: &std::path::Path) -> Arc<Chat> {
        let row = ChatRow {
            chat_id: "c".into(),
            workspace_id: "w".into(),
            agent: "codex".into(),
            account: "a".into(),
            title: String::new(),
            model: String::new(),
            effort: String::new(),
            native_session_id: String::new(),
            last_seq: 0,
            cuts: 0,
            created_ms: 1,
            active_ms: 1,
        };
        let journal = Journal::open(dir).expect("a journal");
        Arc::new(Chat {
            chat_id: "c".into(),
            workspace_id: "w".into(),
            dir: dir.to_path_buf(),
            events: broadcast::channel(SESSION_SUBSCRIBER_QUEUE).0,
            in_turn: AtomicBool::new(false),
            turns_begun: AtomicU64::new(0),
            exited: watch::channel(0).0,
            stops: AtomicU64::new(0),
            frames_checked: watch::channel(0).0,
            state: AsyncMutex::new(State::new(row, journal, AgentKind::Codex)),
        })
    }

    /// Lead item 16: a start beside the lock that ends in a panic frees
    /// `starting` (else no prompt would start a process until a stop); a
    /// newer start keeps its own; a busy lock is freed by a task.
    #[tokio::test(flavor = "multi_thread")]
    async fn e61_a_start_that_panics_frees_the_chat() {
        let dir = tempfile::tempdir().expect("temp dir");
        let chat = bare_chat(dir.path());
        chat.state.lock().await.starting = Some((7, 0));
        let start = {
            let chat = chat.clone();
            tokio::spawn(async move {
                let _free = StartGuard { chat, token: 7 };
                panic!("a fault in a start of a chat");
            })
        };
        assert!(start.await.expect_err("it panicked").is_panic());
        assert_eq!(chat.state.lock().await.starting, None);

        chat.state.lock().await.starting = Some((8, 0));
        drop(StartGuard {
            chat: chat.clone(),
            token: 7,
        });
        assert_eq!(chat.state.lock().await.starting, Some((8, 0)), "the newer start stays");

        let held = chat.state.lock().await;
        drop(StartGuard {
            chat: chat.clone(),
            token: 8,
        });
        drop(held);
        let deadline = Instant::now() + Duration::from_secs(10);
        while chat.state.lock().await.starting.is_some() {
            assert!(Instant::now() < deadline, "a busy lock was never freed");
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
    }

    #[test]
    fn e1901_claude_retries_15_times_unless_the_owner_set_it() {
        assert_eq!(CLAUDE_MAX_RETRIES, 15);
        assert_eq!(max_retries(None), "15");
        assert_eq!(max_retries(Some(String::new())), "15", "an empty value is no choice");
        assert_eq!(max_retries(Some("3".to_string())), "3");
    }

    /// CONTRACTS-3.md 5.11: `Chat.retry` is the newest stored `api_retry`,
    /// until an item event, `turn_completed` or `session_exited`.
    #[tokio::test]
    async fn e1901_the_retry_of_the_record_ends_at_the_next_frame_of_the_model() {
        let dir = tempfile::tempdir().expect("temp dir");
        let chat = bare_chat(dir.path());
        let mut st = chat.state.lock().await;
        let at = Some(pb::RecordRef { segment: 1, offset: 9 });
        let event = |body: EventBody, raw_ref: Option<pb::RecordRef>| pb::AgentEvent {
            body: Some(body),
            raw_ref,
            ..Default::default()
        };
        let retry = |attempt: u32| pb::ApiRetry {
            attempt,
            max_retries: 10,
            retry_delay_ms: 8_000,
            error_status: 529,
            error: "overloaded".to_string(),
            message: String::new(),
        };
        st.follow_retry(&event(EventBody::ApiRetry(retry(3)), None));
        assert_eq!(st.chat().retry, None, "a transient one is no retry of the record");
        for ends in [
            EventBody::ItemStarted(pb::ItemStarted::default()),
            EventBody::ItemDelta(pb::ItemDelta::default()),
            EventBody::ItemUpdated(pb::ItemUpdated::default()),
            EventBody::ItemCompleted(pb::ItemCompleted::default()),
            EventBody::TurnCompleted(pb::TurnCompleted::default()),
            EventBody::SessionExited(pb::SessionExited::default()),
        ] {
            st.follow_retry(&event(EventBody::ApiRetry(retry(2)), at));
            st.follow_retry(&event(EventBody::ApiRetry(retry(3)), at));
            st.follow_retry(&event(EventBody::Notice(pb::Notice::default()), at));
            st.follow_retry(&event(EventBody::RatelimitUpdated(pb::RateLimitUpdated::default()), at));
            assert_eq!(st.chat().retry, Some(retry(3)), "the newest try, over other events");
            // A streamed text has no place: it ends the retry all the same.
            st.follow_retry(&event(ends.clone(), None));
            assert_eq!(st.chat().retry, None, "{ends:?}");
        }
    }

    /// Review fix: `Chat.retry` goes with every `chat_upserted` and list, so
    /// its `error` and `message` are cut at `CHAT_RETRY_TEXT_MAX_BYTES`, at a
    /// character; the stored event keeps its whole text.
    #[tokio::test]
    async fn e1901_the_retry_of_a_chat_cuts_its_texts_and_the_event_keeps_them() {
        use bastion_core::limits::EVENT_TEXT_MAX_BYTES;
        let dir = tempfile::tempdir().expect("temp dir");
        let chat = bare_chat(dir.path());
        let mut st = chat.state.lock().await;
        // Two bytes a character, and one byte before: the cut falls inside one.
        let long = "é".repeat(EVENT_TEXT_MAX_BYTES / 2);
        let stored = pb::ApiRetry {
            attempt: 4,
            max_retries: 5,
            retry_delay_ms: 2_000,
            error_status: 0,
            error: long.clone(),
            message: format!("x{long}"),
        };
        let event = pb::AgentEvent {
            body: Some(EventBody::ApiRetry(stored.clone())),
            raw_ref: Some(pb::RecordRef { segment: 1, offset: 9 }),
            ..Default::default()
        };
        st.follow_retry(&event);
        let shown = st.chat().retry.expect("a retry");
        assert_eq!(shown.error.len(), CHAT_RETRY_TEXT_MAX_BYTES);
        assert_eq!(shown.message.len(), CHAT_RETRY_TEXT_MAX_BYTES - 1, "cut at a character");
        assert!(long.starts_with(&shown.error) && format!("x{long}").starts_with(&shown.message));
        assert_eq!(
            (shown.attempt, shown.max_retries, shown.retry_delay_ms, shown.error_status),
            (4, 5, 2_000, 0)
        );
        let Some(EventBody::ApiRetry(kept)) = &event.body else {
            panic!("the event");
        };
        assert_eq!(kept, &stored, "the event keeps its whole text");
        // A short text stays whole.
        let short = pb::ApiRetry {
            error: "overloaded".to_string(),
            ..stored
        };
        st.follow_retry(&pb::AgentEvent {
            body: Some(EventBody::ApiRetry(short)),
            ..event
        });
        assert_eq!(st.chat().retry.map(|retry| retry.error), Some("overloaded".to_string()));
    }

    fn project(kind: pb::ProjectKind, shared: &[&str]) -> ProjectRow {
        ProjectRow {
            project_id: new_id(),
            name: "alpha".to_string(),
            organization_id: new_id(),
            kind,
            origin_url: String::new(),
            main_path: "/home/ana/Code/alpha".to_string(),
            settings: pb::ProjectSettings {
                base_branch: "main".to_string(),
                shared_folders: shared.iter().map(|folder| folder.to_string()).collect(),
                ..Default::default()
            },
            branch_prefix: String::new(),
            created_ms: 1,
            chief: false,
        }
    }

    fn text(text: &str) -> pb::PromptBlock {
        pb::PromptBlock {
            block: Some(Block::Text(text.to_string())),
        }
    }

    #[test]
    fn e61_a_failed_start_of_claude_has_its_action() {
        let failed = claude_failed(EngineError::not_found("claude is not installed"), true);
        assert_eq!(failed.action, "install");
        assert!(failed.text.starts_with("The agent did not start: claude is not installed."));
        assert_eq!(claude_failed(EngineError::internal("the store", "busy"), false).action, "retry");
        assert_eq!(Failed::retry(EngineError::internal("x", "y")).action, "retry");
        assert!(Failed::stopped().text.is_empty(), "a start that a stop took back says nothing");
    }

    #[test]
    fn e61_the_model_of_a_chat_of_a_model_provider() {
        let entry = |kind: pb::AgentKind| pb::Agent {
            agent_id: "local".to_string(),
            kind: kind as i32,
            model_provider: Some(pb::ModelProvider {
                provider: "lm".to_string(),
                models: vec!["qwen".to_string(), "big".to_string()],
            }),
            ..Default::default()
        };
        assert_eq!(provider_model(&entry(pb::AgentKind::Codex), ""), Some("qwen".to_string()));
        assert_eq!(provider_model(&entry(pb::AgentKind::Acp), ""), Some("lm/qwen".to_string()));
        assert_eq!(
            provider_model(&entry(pb::AgentKind::Codex), "big"),
            None,
            "a model that is set stays"
        );
        let plain = pb::Agent {
            model_provider: None,
            ..entry(pb::AgentKind::Codex)
        };
        assert_eq!(provider_model(&plain, ""), None);
    }

    #[test]
    fn e61_the_note_approval_of_a_kind_of_part_5_has_its_choice() {
        let note: Value = serde_json::from_slice(&approval_note("r1", pb::ApprovalOutcome::DenyAndStop, "")).expect("JSON");
        assert_eq!(
            note,
            json!({ "bastion": "approval", "request_id": "r1", "outcome": "deny_and_stop", "by": "user", "choice": "" })
        );
        let note: Value = serde_json::from_slice(&approval_note("r2", pb::ApprovalOutcome::AllowSession, "always")).expect("JSON");
        assert_eq!(note["choice"], "always");
    }

    #[test]
    fn e37_the_start_instruction_of_a_git_project() {
        let workspace = pb::Workspace {
            name: "caracas".to_string(),
            branch: "ana/caracas".to_string(),
            start_ref: "origin/main".to_string(),
            port_base: 4010,
            ..Default::default()
        };
        assert_eq!(
            start_instruction(&project(pb::ProjectKind::Git, &["data", "models/cache"]), &workspace),
            "You work in a git worktree of the project \"alpha\", on the branch ana/caracas, made from origin/main.\n\
             The folder .context/ is for notes, plans and files that must not be committed. Git ignores it. \
             Files that the user attached are in .context/attachments/.\n\
             When you finish a change that a person can see (a page, a screen, a form, a button, an email), \
             write `.context/review.json` with what the owner should test: \
             `{\"items\":[{\"id\":\"signup\",\"title\":\"Test the new sign-up form\",\"url\":\"/signup\",\"steps\":[\"Sign up with a new email\"],\"expect\":\"You land on the dashboard\"}]}`. \
             `url` is a full http(s) address or a path on the workspace's dev server. \
             Write the whole file each time; leave out what needs no human eyes.\n\
             These paths are links to folders that every workspace of this project shares. \
             A change there is a change for all of them: data, models/cache.\n\
             A dev server must listen on the port in $BASTION_PORT (4010). The 10 ports from it are free for this workspace."
        );
        // A line whose condition is false is left out. Part 17 (CONTRACTS-17.md
        // 7.4 rule 1): the paragraph of the test items is the third line.
        let plain = pb::Workspace { port_base: 0, ..workspace };
        assert_eq!(start_instruction(&project(pb::ProjectKind::Git, &[]), &plain).lines().count(), 3);
    }

    #[test]
    fn e37_the_start_instruction_of_a_folder_project() {
        let workspace = pb::Workspace {
            name: "alpha".to_string(),
            ..Default::default()
        };
        assert_eq!(
            start_instruction(&project(pb::ProjectKind::Folder, &[]), &workspace),
            "You work in the folder of the project \"alpha\". It is not a git repository.\n\
             The folder .context/ is for notes, plans and files that must not be committed. Git ignores it. \
             Files that the user attached are in .context/attachments/."
        );
    }

    #[test]
    fn e37_the_config_folder_of_an_account() {
        let home = std::path::Path::new("/home/ana");
        assert_eq!(config_dir(home, "a"), None, "the default folder: the variable is not set");
        assert_eq!(config_dir(home, "b"), Some(PathBuf::from("/home/ana/.claude-b")));
    }

    #[test]
    fn e37_the_title_is_the_first_line_of_the_first_text() {
        assert_eq!(title_of(&[text("  Fix the login\nIt fails on Safari")]), "Fix the login");
        assert_eq!(title_of(&[text("a\tb")]), "a b");
        assert_eq!(title_of(&[text(&"é".repeat(200))]).chars().count(), CHAT_TITLE_MAX);
        assert_eq!(title_of(&[pb::PromptBlock { block: None }]), "");
    }

    #[test]
    fn title_a_long_line_ends_at_a_whole_word() {
        // The first prompt of 28 Nov whose title stopped inside "first".
        let spoken = "Hey, can you make do you mind making so you know the app in the IDE? I think first of all you should pull";
        let title = title_line(spoken);
        assert_eq!(
            title,
            "Hey, can you make do you mind making so you know the app in the IDE? I think…"
        );
        assert!(title.chars().count() <= CHAT_TITLE_MAX);
        // A word that ends just at the limit stays; a comma before the cut goes.
        let exact = format!("{} tail", "a".repeat(CHAT_TITLE_MAX - 1));
        assert_eq!(title_line(&exact), format!("{}…", "a".repeat(CHAT_TITLE_MAX - 1)));
        assert_eq!(
            title_line(&format!("{}, and more words", "b ".repeat(38).trim_end())),
            format!("{}…", "b ".repeat(38).trim_end())
        );
        // A short line is kept as it is.
        assert_eq!(title_line("Fix the login"), "Fix the login");
    }

    #[test]
    fn e37_the_preview_of_a_prompt_is_cut_at_a_character() {
        let long = "é".repeat(PROMPT_PREVIEW_MAX_BYTES);
        let preview = preview_of("p1", &[text("short"), text(&long)]);
        assert!(preview.cut);
        assert_eq!(preview.blocks[0], text("short"));
        let Some(Block::Text(cut)) = &preview.blocks[1].block else {
            panic!("not a text");
        };
        assert_eq!(cut.len(), PROMPT_PREVIEW_MAX_BYTES);
        assert!(!preview_of("p1", &[text("short")]).cut);
    }

    #[test]
    fn e37_the_path_of_an_attachment() {
        assert!(is_attachment_path(".context/attachments/7/shot.png"));
        for bad in [
            ".context/attachments/shot.png",
            ".context/attachments/7/a/shot.png",
            ".context/attachments/../shot.png",
            ".context/attachments/7/..",
            ".context/attachments//shot.png",
            "/etc/passwd",
            "src/main.rs",
        ] {
            assert!(!is_attachment_path(bad), "{bad}");
        }
    }

    /// Brief "chats", item 6: the program of `claude` takes the rule of
    /// every agent (`codex::program_of`), so the agent check and the start
    /// of a chat find the same one.
    #[test]
    fn fix_chats_claude_program_takes_the_rule_of_every_agent() {
        let dir = tempfile::tempdir().expect("temp dir");
        let paths = bastion_core::Paths::new(dir.path());
        std::fs::create_dir_all(paths.state()).expect("state");
        std::fs::write(paths.settings_file(), json!({ "claude_path": "/x/claude" }).to_string()).expect("settings");
        assert_eq!(claude_program(&paths).expect("named"), "/x/claude");
        let both = json!({ "claude_path": "/x/claude", "agent_paths": { "claude": "/y/claude" } });
        std::fs::write(paths.settings_file(), both.to_string()).expect("settings");
        assert_eq!(claude_program(&paths).expect("named"), "/y/claude");
    }

    #[test]
    fn e37_base64_is_the_one_of_the_fixture() {
        assert_eq!(base64(b""), "");
        assert_eq!(base64(b"f"), "Zg==");
        assert_eq!(base64(b"fo"), "Zm8=");
        assert_eq!(base64(b"foo"), "Zm9v");
        assert_eq!(base64(b"foobar"), "Zm9vYmFy");
        assert_eq!(base64(&[0xfb, 0xff, 0xfe]), "+//+");
    }

    #[test]
    fn e37_an_idle_process_stops_after_the_idle_time_with_an_empty_queue() {
        let now = Instant::now() + AGENT_IDLE_STOP * 2;
        let long_ago = now - AGENT_IDLE_STOP;
        let a_minute_ago = now - Duration::from_secs(60);
        assert_eq!(idle_left(Some(long_ago), true, now), None, "it stops");
        assert_eq!(
            idle_left(Some(a_minute_ago), true, now),
            Some(AGENT_IDLE_STOP - Duration::from_secs(60))
        );
        // A turn runs, or a prompt waits: the count starts again.
        assert_eq!(idle_left(None, true, now), Some(AGENT_IDLE_STOP));
        assert_eq!(idle_left(Some(long_ago), false, now), Some(AGENT_IDLE_STOP));
    }

    #[test]
    fn e37_a_model_must_not_look_like_a_flag() {
        assert!(check_argument("the model", "").is_ok());
        assert!(check_argument("the model", "claude-sonnet-5-5[1m]").is_ok());
        assert!(check_argument("the model", "--dangerously-skip-permissions").is_err());
        assert!(check_argument("the model", "a b").is_err());
    }

    #[test]
    fn e37_the_epoch_changes_with_a_cut() {
        let version = bastion_agent::claude::decode::DECODER_VERSION;
        assert_eq!(epoch_of(0), version * 65_536);
        assert_eq!(epoch_of(3), version * 65_536 + 3);
        assert_eq!(epoch_of(65_536), epoch_of(0));
    }

    #[test]
    fn e37_a_late_subscriber_gets_the_end_of_a_long_streaming_text() {
        let journal = Journal::open(tempfile::tempdir().expect("temp dir").path()).expect("journal");
        let mut st = State::new(
            ChatRow {
                chat_id: new_id(),
                workspace_id: new_id(),
                agent: AGENT.to_string(),
                account: "a".to_string(),
                title: String::new(),
                model: String::new(),
                effort: String::new(),
                native_session_id: String::new(),
                last_seq: 0,
                cuts: 0,
                created_ms: 1,
                active_ms: 1,
            },
            journal,
            AgentKind::Claude,
        );
        let event = |body| pb::AgentEvent {
            item_id: "msg/0".to_string(),
            turn_id: "t1".to_string(),
            body: Some(body),
            ..Default::default()
        };
        let delta = |text: &str| {
            event(EventBody::ItemDelta(pb::ItemDelta {
                channel: pb::DeltaChannel::Text as i32,
                text: text.to_string(),
                ..Default::default()
            }))
        };
        st.keep_open(&event(EventBody::ItemStarted(pb::ItemStarted {
            item: Some(pb::Item::default()),
        })));
        st.keep_open(&delta("one "));
        st.keep_open(&delta("two"));
        let events = st.open_events();
        assert_eq!(events.len(), 2);
        assert!(matches!(events[0].body, Some(EventBody::ItemStarted(_))));
        let Some(EventBody::ItemDelta(so_far)) = &events[1].body else {
            panic!("not a delta");
        };
        assert_eq!((so_far.text.as_str(), so_far.offset, so_far.cut), ("one two", 0, false));
        assert_eq!((events[1].seq, &events[1].raw_ref), (0, &None), "transient");

        // Above the limit: the end of the text, and how much is not sent.
        st.keep_open(&delta(&"é".repeat(OPEN_ITEM_TEXT_MAX_BYTES / 2)));
        let Some(EventBody::ItemDelta(end)) = &st.open_events()[1].body else {
            panic!("not a delta");
        };
        assert!(end.cut && end.text.len() <= OPEN_ITEM_TEXT_MAX_BYTES);
        assert_eq!(end.offset + end.text.len() as u64, 7 + OPEN_ITEM_TEXT_MAX_BYTES as u64);
        assert!(end.text.ends_with('é'));
    }
}

// The tests of the start and stop of a chat's processes hold a start at a
// pause point, or the lock of a chat, so they live in the crate; they use
// the helpers of the acceptance tests, as the crash tests of E45 do. Those
// load them too, as a private module: this is a second copy, in the test
// build only.
#[cfg(test)]
#[allow(clippy::duplicate_mod)]
#[path = "../tests/common/mod.rs"]
mod world;

#[cfg(test)]
mod e3201_tests {
    use super::world::codex_world::{CodexWorld, notices};
    use super::*;
    use pb::checked_chat_action::Action;

    async fn fixture(mode: &str) -> (CodexWorld, String) {
        let c = CodexWorld::new("text", &["--hub-ready", "--only-hub"]).await;
        c.set("mode", mode);
        let id = c.chat().await.chat_id;
        c.send(&id, "one").await;
        (c, id)
    }

    fn stop(chat: &pb::Chat) -> pb::CheckedChatAction {
        pb::CheckedChatAction {
            expected: Some(chat.clone()),
            action: Some(Action::Interrupt(pb::InterruptChat {
                chat_id: chat.chat_id.clone(),
                cancel_queued: false,
            })),
        }
    }

    fn retry(chat: &pb::Chat) -> pb::CheckedChatAction {
        pb::CheckedChatAction {
            expected: Some(chat.clone()),
            action: Some(Action::Retry(pb::RetryChat {
                chat_id: chat.chat_id.clone(),
            })),
        }
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e4802_worker_observation_keeps_sequence_progress_missing_from_the_host_snapshot() -> Result<(), EngineError> {
        let (c, id) = fixture("held-turn").await;
        c.wait_listed(&id, "running", |listed| listed.state() == pb::SessionState::Running)
            .await;
        let engine = &c.w.engine;
        let chat = engine.chat(&id)?;
        let seq = {
            let mut st = chat.state.lock().await;
            engine.notice(&chat, &mut st, pb::NoticeLevel::Info, "still working");
            engine.publish_chat(&mut st);
            st.row.last_seq
        };
        assert!(c.listed(&id).last_seq < seq);
        for _ in 0..2 {
            let Some((observed, tool)) = engine.worker_activity(&id)? else {
                return Err(EngineError::invalid("missing worker observation"));
            };
            assert_eq!(observed.last_seq, seq);
            assert!(!tool);
        }
        c.interrupt(&id).await;
        c.w.registry.shutdown().await;
        Ok(())
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3201_stop_follows_only_the_observed_turn_and_keeps_the_queue() -> Result<(), EngineError> {
        let (c, id) = fixture("held-turn").await;
        let engine = &c.w.engine;
        let chat = engine.chat(&id)?;
        c.wait_listed(&id, "running", |listed| listed.state() == pb::SessionState::Running)
            .await;
        let before_queue = c.listed(&id);
        let second = c.send(&id, "two").await;
        let mut observed = c.listed(&id);
        assert_eq!(observed.queued, 1);
        assert!(engine.checked_chat_action(stop(&before_queue)).await.is_err());
        let first = {
            let mut st = chat.state.lock().await;
            engine.notice(&chat, &mut st, pb::NoticeLevel::Info, "still working");
            assert!(observed.last_seq < st.row.last_seq);
            st.turn.as_ref().map(|turn| turn.first_seq).unwrap_or_default()
        };
        assert!(first > 1);
        for stale in [
            pb::Chat {
                last_seq: first - 1,
                ..observed.clone()
            },
            pb::Chat {
                last_seq: u64::MAX,
                ..observed.clone()
            },
            pb::Chat {
                active_ms: u64::MAX,
                ..observed.clone()
            },
            pb::Chat {
                account: new_id(),
                ..observed.clone()
            },
            pb::Chat {
                workspace_id: new_id(),
                ..observed.clone()
            },
            pb::Chat {
                model: new_id(),
                ..observed.clone()
            },
        ] {
            assert!(engine.checked_chat_action(stop(&stale)).await.is_err());
        }
        assert!(engine.checked_chat_action(retry(&observed)).await.is_err());
        assert!(c.sent_requests(&id, "turn/interrupt").is_empty());
        observed.last_seq = first;
        engine.checked_chat_action(stop(&observed)).await?;
        assert!(engine.checked_chat_action(stop(&observed)).await.is_err());
        c.set("release", "");
        c.wait(&id, "next prompt began", |events| {
            events
                .iter()
                .any(|e| matches!(&e.body, Some(EventBody::TurnStarted(turn)) if turn.prompt_id == second))
        })
        .await;
        // As the host stream shows it: that is the chat that a client sends
        // back. The state itself moves on with each frame of the agent.
        c.wait_listed(&id, "the next turn is listed", |chat| {
            chat.queued == 0 && chat.turn_started_ms.is_some()
        })
        .await;
        let current = c.listed(&id);
        let mut stale = current.clone();
        stale.last_seq = observed.last_seq;
        assert!(engine.checked_chat_action(stop(&stale)).await.is_err());
        assert_eq!(c.sent_requests(&id, "turn/interrupt").len(), 1);
        engine.checked_chat_action(stop(&current)).await?;
        c.turns(&id, 2).await;
        assert_eq!(c.sent_requests(&id, "turn/interrupt").len(), 2);
        Ok(())
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3201_retry_is_once_per_failed_start_and_requires_latest_sequence() -> Result<(), EngineError> {
        let (c, id) = fixture("ends-early").await;
        let engine = &c.w.engine;
        let chat = engine.chat(&id)?;
        c.notice(&id, "ended before it answered the start request").await;
        let mut first = chat.state.lock().await.chat();
        first.active_ms = c.listed(&id).active_ms;
        assert_eq!(first.queued, 1);
        let mut stale = first.clone();
        stale.last_seq -= 1;
        assert!(engine.checked_chat_action(retry(&stale)).await.is_err());
        let (a, b) = tokio::join!(engine.checked_chat_action(retry(&first)), engine.checked_chat_action(retry(&first)));
        assert_ne!(a.is_ok(), b.is_ok());
        c.wait(&id, "another failed start", |events| {
            notices(events).iter().filter(|n| n.action == "retry").count() == 2
        })
        .await;
        assert!(engine.checked_chat_action(retry(&first)).await.is_err());
        let second = chat.state.lock().await.chat();
        c.set("mode", "regular");
        engine.checked_chat_action(retry(&second)).await?;
        c.turns(&id, 1).await;
        assert_eq!(c.chat_starts().len(), 3);
        assert_eq!(c.sent_requests(&id, "turn/start").len(), 1);
        assert_eq!(c.listed(&id).queued, 0);
        Ok(())
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3201_retry_cannot_start_the_prompt_behind_the_one_that_failed() -> Result<(), EngineError> {
        let (c, id) = fixture("ends-early").await;
        let engine = &c.w.engine;
        let chat = engine.chat(&id)?;
        c.notice(&id, "ended before it answered the start request").await;
        let first = chat.state.lock().await.queue[0].row.prompt_id.clone();
        let second = c.send(&id, "two").await;
        c.wait(&id, "another failed start", |events| {
            notices(events).iter().filter(|n| n.action == "retry").count() == 2
        })
        .await;
        engine
            .cancel_prompt(pb::CancelPrompt {
                chat_id: id.clone(),
                prompt_id: first,
            })
            .await?;
        let current = chat.state.lock().await.chat();
        assert_eq!(current.queued, 1);
        assert!(engine.checked_chat_action(retry(&current)).await.is_err());
        assert_eq!(c.chat_starts().len(), 2);
        c.set("mode", "regular");
        c.retry(&id).await;
        let events = c.turns(&id, 1).await;
        assert!(
            events
                .iter()
                .any(|e| matches!(&e.body, Some(EventBody::TurnStarted(turn)) if turn.prompt_id == second))
        );
        Ok(())
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3201_registry_routes_checked_actions_only_from_apps_and_never_replays_a_success() -> Result<(), EngineError> {
        use bastion_net::devices::CLI_DEVICE_ID;
        use bastion_term::registry::Caller;
        use pb::command::Body;
        use pb::command_result::Result as Outcome;

        let (c, id) = fixture("ends-early").await;
        let engine = &c.w.engine;
        let upper =
            c.w.registry
                .upper()
                .ok_or_else(|| EngineError::internal("registry", "missing engine"))?;
        let cli = Caller {
            device_id: CLI_DEVICE_ID.into(),
            local: true,
            ..Default::default()
        };
        let app = Caller {
            device_id: new_id(),
            ..Default::default()
        };
        let command = |request| pb::Command {
            command_id: new_id(),
            body: Some(Body::CheckedChatAction(request)),
        };
        let chief = engine.open_chief().await?;
        let protected = engine
            .create_chat(pb::CreateChat {
                workspace_id: chief.workspace_id,
                agent: "codex".into(),
                ..Default::default()
            })
            .await?;
        c.notice(&id, "ended before it answered the start request").await;
        let observed = engine.chat(&id)?.state.lock().await.chat();
        for action in [stop, retry] {
            let request = command(action(&observed));
            assert!(upper.takes(&request, cli.local) && upper.takes(&request, app.local));
            let denied = upper.execute_from(request, &cli).await;
            assert!(
                matches!(denied.result, Some(Outcome::Error(e)) if e.code() == ErrorCode::FailedPrecondition && e.message == "Use the app.")
            );
            let denied = upper.execute_from(command(action(&protected)), &app).await;
            assert!(
                matches!(denied.result, Some(Outcome::Error(e)) if e.code() == ErrorCode::FailedPrecondition && e.message == "Open Chief to manage this chat.")
            );
        }
        let missing = upper.execute_from(command(pb::CheckedChatAction::default()), &app).await;
        assert!(matches!(missing.result, Some(Outcome::Error(e)) if e.code() == ErrorCode::InvalidArgument));
        c.set("mode", "regular");
        let request = command(retry(&observed));
        let started = upper.execute_from(request.clone(), &app).await;
        assert!(matches!(started.result, Some(Outcome::Done(_))));
        c.turns(&id, 1).await;
        let duplicate = upper.execute_from(request, &app).await;
        assert!(matches!(duplicate.result, Some(Outcome::Error(e)) if e.code() == ErrorCode::FailedPrecondition));
        assert_eq!(c.sent_requests(&id, "turn/start").len(), 1);
        Ok(())
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3201_refuses_malformed_actions_approvals_archives_and_stopped_starts() -> Result<(), EngineError> {
        let (c, id) = fixture("ends-early").await;
        let engine = &c.w.engine;
        let chat = engine.chat(&id)?;
        c.notice(&id, "ended before it answered the start request").await;
        let current = chat.state.lock().await.chat();
        for bad in [
            pb::CheckedChatAction {
                expected: None,
                ..retry(&current)
            },
            pb::CheckedChatAction {
                action: None,
                ..retry(&current)
            },
            pb::CheckedChatAction {
                action: Some(Action::Retry(pb::RetryChat { chat_id: new_id() })),
                ..retry(&current)
            },
            pb::CheckedChatAction {
                action: Some(Action::Interrupt(pb::InterruptChat {
                    chat_id: id.clone(),
                    cancel_queued: true,
                })),
                ..stop(&current)
            },
            stop(&pb::Chat {
                last_seq: 0,
                ..current.clone()
            }),
        ] {
            assert!(
                engine
                    .checked_chat_action(bad)
                    .await
                    .is_err_and(|e| e.code == ErrorCode::InvalidArgument)
            );
        }
        let waiting = {
            let mut st = chat.state.lock().await;
            st.pending.push(Pending {
                request_id: new_id(),
                input: Value::Null,
                request: Value::Null,
                event: pb::AgentEvent::default(),
            });
            st.chat()
        };
        assert!(engine.checked_chat_action(retry(&waiting)).await.is_err());
        chat.state.lock().await.pending.clear();
        for state in [pb::WorkspaceState::Archived, pb::WorkspaceState::Moved] {
            let workspace = pb::Workspace {
                state: state as i32,
                ..c.workspace.clone()
            };
            engine.store(|s| s.update_workspace(&workspace))?;
            assert!(engine.checked_chat_action(retry(&current)).await.is_err());
        }
        engine.store(|s| s.update_workspace(&c.workspace))?;
        c.stop_chat(&id).await;
        let stopped = chat.state.lock().await.chat();
        assert!(engine.checked_chat_action(retry(&stopped)).await.is_err());
        assert_eq!(c.chat_starts().len(), 1);
        assert_eq!(stopped.queued, 1);
        Ok(())
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3201_refuses_chief_helpers_and_failures_that_require_another_action() -> Result<(), EngineError> {
        let (c, id) = fixture("ends-early").await;
        let engine = &c.w.engine;
        let chat = engine.chat(&id)?;
        c.notice(&id, "ended before it answered the start request").await;
        let corrected = {
            let mut st = chat.state.lock().await;
            engine.notice_with(&chat, &mut st, pb::NoticeLevel::Error, "check the host", "fix_on_host", "");
            st.chat()
        };
        assert!(engine.checked_chat_action(retry(&corrected)).await.is_err());
        let chief = engine.open_chief().await?;
        for (workspace_id, parent, reason) in [
            (chief.workspace_id, "", "Chief"),
            (c.workspace.workspace_id.clone(), id.as_str(), "primary chat"),
        ] {
            let create = pb::CreateChat {
                workspace_id,
                agent: "codex".into(),
                ..Default::default()
            };
            let mut protected = engine.create_chat_in(create, parent, String::new()).await?;
            protected.last_seq = corrected.last_seq;
            assert!(
                engine
                    .checked_chat_action(retry(&protected))
                    .await
                    .is_err_and(|e| { e.code == ErrorCode::FailedPrecondition && e.message.contains(reason) })
            );
        }
        assert_eq!(c.chat_starts().len(), 1);
        Ok(())
    }
}

/// The second check of card E61 (16 Nov): the start and the stop of a
/// chat's processes, at the moments that a test outside the crate cannot
/// reach. Each test fails with its fault put back (the report of the fix
/// round says which).
#[cfg(test)]
mod start_stop_tests {
    use std::future::Future;
    use std::pin::{Pin, pin};
    use std::time::{Duration, Instant};

    use super::world::acp_world::AcpWorld;
    use super::world::codex_world::{CodexWorld, notices};
    use super::world::write;
    use super::*;

    /// The flags of the replay agent of Codex (19.2).
    const FLAGS: [&str; 2] = ["--hub-ready", "--only-hub"];

    /// The model of the ACP recordings.
    const DEEPSEEK: &str = "opencode/deepseek-v4.1-flash-free";

    /// An OpenCode config with one agent whose rule has a wildcard: a start
    /// runs `debug agent review` after `debug config` (7.1).
    const WILDCARD: &str = r#"{"mcp": {}, "agent": {"review": {"permission": {"*": "allow"}}}}"#;

    /// The next start that comes to the pause point `name` waits there.
    fn pause_at(engine: &Engine, name: &'static str) {
        *engine.chats().pause.at.lock().expect("the hook") = Some(name);
    }

    /// Waits until a start waits at the pause point `name`.
    async fn paused(engine: &Engine, name: &str) {
        tokio::time::timeout(Duration::from_secs(60), engine.chats().pause.reached.notified())
            .await
            .unwrap_or_else(|_| panic!("no start came to {name}"));
    }

    /// The start at the pause point goes on.
    fn go_on(engine: &Engine) {
        engine.chats().pause.go.notify_one();
    }

    /// Polls a command once: one that waits for the lock of a chat is in its
    /// queue after this, and the lock of tokio is fair, so the commands get
    /// it in the order of these calls.
    async fn waits<F: Future>(mut command: Pin<&mut F>) {
        let pending = std::future::poll_fn(|cx| std::task::Poll::Ready(command.as_mut().poll(cx).is_pending())).await;
        assert!(pending, "the command did not wait for the lock of the chat");
    }

    /// A `stop_chat` that counts while the start waits at `point`, with the
    /// lock of the chat: between the check of 5.10 and `take_slot`.
    async fn stop_at(engine: &Engine, chat_id: &str, point: &str) {
        paused(engine, point).await;
        let mut stop = pin!(engine.stop_chat(chat_id));
        waits(stop.as_mut()).await;
        go_on(engine);
        stop.await.expect("stop_chat");
    }

    /// Item 6b (item 9 of the first check), Codex: a stop that counts right
    /// before the slot is taken starts no process, and says nothing.
    #[tokio::test(flavor = "multi_thread")]
    async fn e61_a_stop_right_before_the_slot_starts_no_codex_process() {
        let c = CodexWorld::new("text", &FLAGS).await;
        let chat = c.chat().await;
        pause_at(&c.w.engine, "codex:spawn");
        c.send(&chat.chat_id, "one").await;
        stop_at(&c.w.engine, &chat.chat_id, "codex:spawn").await;
        tokio::time::sleep(Duration::from_millis(1500)).await;
        assert!(c.chat_starts().is_empty(), "{:?}", c.chat_starts());
        assert_eq!(c.listed(&chat.chat_id).queued, 1);
        assert!(notices(&c.events(&chat.chat_id).await).is_empty());
    }

    /// Item 6b, ACP: the same for OpenCode.
    #[tokio::test(flavor = "multi_thread")]
    async fn e61_a_stop_right_before_the_slot_starts_no_acp_process() {
        let a = AcpWorld::new("text").await;
        let chat = a.chat_of("opencode", DEEPSEEK).await;
        pause_at(&a.c.w.engine, "acp:spawn");
        a.c.send(&chat.chat_id, "one").await;
        stop_at(&a.c.w.engine, &chat.chat_id, "acp:spawn").await;
        tokio::time::sleep(Duration::from_millis(1500)).await;
        assert!(a.starts("acp").is_empty(), "{:?}", a.starts(""));
        assert_eq!(a.c.listed(&chat.chat_id).queued, 1);
        assert!(notices(&a.c.events(&chat.chat_id).await).is_empty());
    }

    /// Card E1203c (CONTRACTS-12.md 9.6): `set_approval_mode` answers only
    /// after the hook marked every live process whose digest changed. While
    /// the lock of a chat with an idle process is held, no answer comes;
    /// once it is free, the answer comes after that process was stopped, so
    /// a prompt sent right after it can never reach it.
    #[tokio::test(flavor = "multi_thread")]
    async fn e1203_set_approval_mode_answers_after_the_live_processes_are_marked() {
        let c = CodexWorld::new("text", &[]).await;
        c.set("mode", "e1203");
        let chat = c.chat().await;
        c.send(&chat.chat_id, "one").await;
        c.turns(&chat.chat_id, 1).await;
        c.wait_listed(&chat.chat_id, "IDLE", |chat| chat.state() == pb::SessionState::Idle)
            .await;
        let engine = &c.w.engine;
        let held = engine.chat(&chat.chat_id).expect("the chat");
        let lock = held.state.lock().await;
        let set = pb::SetApprovalMode {
            agent: "codex".into(),
            mode: pb::ApprovalMode::Ask as i32,
        };
        let mut answer = pin!(engine.set_approval_mode(set));
        let early = tokio::time::timeout(Duration::from_millis(500), answer.as_mut()).await;
        assert!(early.is_err(), "an answer before the hook saw the live process");
        drop(lock);
        answer.await.expect("set_approval_mode");
        assert!(
            held.state.lock().await.process.is_none(),
            "the idle process of AUTO still takes prompts"
        );
        let stopped = |c: &CodexWorld| c.notes(&chat.chat_id, "exit").iter().any(|note| note["reason"] == "stopped");
        let deadline = Instant::now() + Duration::from_secs(60);
        while !stopped(&c) {
            assert!(Instant::now() < deadline, "the process was never stopped");
            tokio::time::sleep(Duration::from_millis(25)).await;
        }
    }

    /// Item 6b, Claude: its start lists the places below the workspace
    /// folder beside the lock (card E66c), then holds the lock from its
    /// check of 5.10 to the program. A stop that counts after that check,
    /// right before the slot, starts no process; nor does a stop that
    /// counted before the start read the count and waits for the lock
    /// behind it: the start compares with the stops that took the lock
    /// (`stops_seen`), never with the count of the moment it began.
    #[tokio::test(flavor = "multi_thread")]
    async fn e61_a_stop_right_before_the_slot_starts_no_claude_process() {
        let c = CodexWorld::new("text", &FLAGS).await;
        let program = c.bin.join("claude");
        // The chat process only: the limit probe of a send runs `claude -p`.
        write(
            &program,
            "#!/bin/sh\ncase \" $* \" in *\" --permission-prompt-tool \"*)\n  echo started >> \"$(dirname \"$0\")/claude-starts\"\n  exec cat > /dev/null ;;\nesac\n",
        );
        std::fs::set_permissions(&program, std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("mode");
        let settings = c.w.top.join("root/state/settings.json");
        let mut written: Value = serde_json::from_str(&std::fs::read_to_string(&settings).expect("settings")).expect("JSON");
        written["claude_path"] = json!(program);
        write(&settings, &written.to_string());
        let chat = c.chat_of("claude", "").await.expect("a Claude chat");
        pause_at(&c.w.engine, "claude:spawn");
        c.send(&chat.chat_id, "one").await;
        stop_at(&c.w.engine, &chat.chat_id, "claude:spawn").await;
        tokio::time::sleep(Duration::from_millis(1500)).await;
        assert!(!c.bin.join("claude-starts").exists(), "a Claude process started after stop_chat");

        let engine = &c.w.engine;
        let held = engine.chat(&chat.chat_id).expect("the chat");
        let lock = held.state.lock().await;
        let mut retry = pin!(engine.retry_chat(&chat.chat_id));
        let mut stop = pin!(engine.stop_chat(&chat.chat_id));
        waits(retry.as_mut()).await;
        waits(stop.as_mut()).await;
        drop(lock);
        let (retry, stop) = tokio::join!(retry, stop);
        retry.expect("retry_chat");
        stop.expect("stop_chat");
        tokio::time::sleep(Duration::from_millis(1500)).await;
        assert!(
            !c.bin.join("claude-starts").exists(),
            "a Claude process started for a retry that a waiting stop counted before"
        );
        assert_eq!(c.listed(&chat.chat_id).queued, 1);
        assert!(notices(&c.events(&chat.chat_id).await).is_empty());
    }

    /// Item 6a: the planned stop of the engine between `debug config` and
    /// `debug agent`, when no side command runs to be killed: `debug agent`
    /// does not start after it (`start_holds` before each side command).
    #[tokio::test(flavor = "multi_thread")]
    async fn e61_no_debug_agent_after_the_stop_of_the_engine() {
        let a = AcpWorld::new("text").await;
        a.c.ask_mode("opencode").await;
        a.c.set("debug-config", WILDCARD);
        let chat = a.chat_of("opencode", DEEPSEEK).await;
        pause_at(&a.c.w.engine, "acp:debug-agent");
        a.c.send(&chat.chat_id, "one").await;
        paused(&a.c.w.engine, "acp:debug-agent").await;
        a.c.w.engine.stop_agents().await;
        go_on(&a.c.w.engine);
        tokio::time::sleep(Duration::from_millis(1500)).await;
        assert_eq!(a.starts("debug-config").len(), 1);
        assert!(a.starts("debug-agent").is_empty(), "{:?}", a.starts(""));
        assert!(a.starts("acp").is_empty(), "{:?}", a.starts(""));
    }

    /// Item 4: two stops of the owner at once, and a `retry_chat` that
    /// takes the lock between them. The first stop must not count the
    /// second as its own: the start of the retry is taken back, and no
    /// process starts after the second stop returned.
    #[tokio::test(flavor = "multi_thread")]
    async fn e61_a_start_between_two_stops_at_once_is_taken_back() {
        let c = CodexWorld::new("text", &FLAGS).await;
        let engine = &c.w.engine;
        let chat = c.chat().await;
        // A prompt that waits with no start: a stop took its start back.
        pause_at(engine, "codex:spawn");
        c.send(&chat.chat_id, "one").await;
        stop_at(engine, &chat.chat_id, "codex:spawn").await;

        let held = engine.chat(&chat.chat_id).expect("the chat");
        let lock = held.state.lock().await;
        let mut first = pin!(engine.stop_chat(&chat.chat_id));
        let mut retry = pin!(engine.retry_chat(&chat.chat_id));
        let mut second = pin!(engine.stop_chat(&chat.chat_id));
        waits(first.as_mut()).await;
        waits(retry.as_mut()).await;
        waits(second.as_mut()).await;
        drop(lock);
        let (first, retry, second) = tokio::join!(first, retry, second);
        first.expect("the first stop");
        retry.expect("retry_chat");
        second.expect("the second stop");
        tokio::time::sleep(Duration::from_millis(1500)).await;
        assert!(c.chat_starts().is_empty(), "a process started after the second stop");
        assert_eq!(c.listed(&chat.chat_id).queued, 1);
    }

    /// Item 5: a workspace row that cannot be read right before the program
    /// runs (the lock of the store is poisoned for that moment) is the
    /// failed start of 18.6, with `retry`; the prompt stays `ACCEPTED`.
    #[tokio::test(flavor = "multi_thread")]
    async fn e61_a_workspace_that_cannot_be_read_at_a_start_is_a_retry_notice() {
        let c = CodexWorld::new("text", &FLAGS).await;
        let chat = c.chat().await;
        pause_at(&c.w.engine, "codex:spawn");
        let prompt_id = c.send(&chat.chat_id, "one").await;
        paused(&c.w.engine, "codex:spawn").await;
        let store = c.w.store.clone();
        let poison = std::thread::spawn(move || {
            let _held = store.lock();
            panic!("a test poisons the lock of the store: it cannot be read");
        });
        assert!(poison.join().is_err());
        go_on(&c.w.engine);
        // From the files of the journal: the engine cannot read the store now.
        let deadline = Instant::now() + Duration::from_secs(30);
        let notice = loop {
            if let Some(notice) = c.notes(&chat.chat_id, "notice").pop() {
                break notice;
            }
            assert!(Instant::now() < deadline, "the start ended with no notice");
            tokio::time::sleep(Duration::from_millis(25)).await;
        };
        c.w.store.clear_poison();
        assert_eq!(notice["level"], "error");
        assert_eq!(notice["action"], "retry");
        assert!(
            notice["text"]
                .as_str()
                .is_some_and(|text| text.starts_with("The agent did not start")),
            "{notice}"
        );
        tokio::time::sleep(Duration::from_millis(500)).await;
        assert!(c.chat_starts().is_empty());
        let row =
            c.w.store
                .lock()
                .expect("the store")
                .chat_prompt(&chat.chat_id, &prompt_id)
                .expect("read");
        assert_eq!(row.expect("the prompt").state, pb::PromptState::Accepted);
    }
}

/// The check of card E417 (16 Nov), finding 1: a change of the tools while
/// a Codex start runs beside the lock of its chat. The hook of 10.6 then
/// finds no process; the start makes the digest again under the lock.
#[cfg(test)]
mod e417_tests {
    use std::time::Duration;

    use super::start::TOOLS_CHANGED;
    use super::world::codex_world::{CodexWorld, notices};
    use super::*;

    /// The next start that comes to the pause point `name` waits there.
    fn pause_at(engine: &Engine, name: &'static str) {
        *engine.chats().pause.at.lock().expect("the hook") = Some(name);
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e417_a_tool_change_while_a_codex_start_runs_restarts_it_before_its_first_prompt() {
        let c = CodexWorld::new("text", &[]).await;
        // The stand-in of `CodexWorld` that answers every turn with "pong".
        c.set("mode", "plain");
        let engine = &c.w.engine;
        let chat = c.chat().await;
        pause_at(engine, "codex:tools");
        c.send(&chat.chat_id, "one").await;
        tokio::time::timeout(Duration::from_secs(60), engine.chats().pause.reached.notified())
            .await
            .expect("the start came to codex:tools");
        // The start has made its flags; the owner turns `shell` off now, and
        // the hook runs while the chat has no process.
        let memory = engine.tool_memory().await.expect("the tool memory");
        memory.set_tool_state(&c.project.organization_id, "", "builtin:codex:shell", Some(pb::ToolState::Off));
        engine.restart_for_tools(&c.project.organization_id, "").await;
        engine.chats().pause.go.notify_one();

        let events = c.turns(&chat.chat_id, 1).await;
        assert_eq!(
            notices(&events).iter().filter(|notice| notice.text == TOOLS_CHANGED).count(),
            1,
            "{events:?}"
        );
        let starts = c.chat_starts();
        assert_eq!(starts.len(), 2, "the process with the old flags stops before its first prompt");
        let flag = "features.shell_tool=false".to_string();
        assert!(!CodexWorld::argv(&starts[0]).contains(&flag));
        assert!(CodexWorld::argv(&starts[1]).contains(&flag), "{:?}", starts[1]);
        // The prompt went to the second process only.
        let journal = c.journal(&chat.chat_id);
        let processes: Vec<usize> = journal
            .iter()
            .enumerate()
            .filter(|(_, (source, line))| *source == Source::Engine && line["bastion"] == "process")
            .map(|(at, _)| at)
            .collect();
        let turn_starts: Vec<usize> = journal
            .iter()
            .enumerate()
            .filter(|(_, (source, line))| *source == Source::Sent && line["method"] == "turn/start")
            .map(|(at, _)| at)
            .collect();
        assert_eq!(processes.len(), 2);
        assert_eq!(turn_starts.len(), 1);
        assert!(turn_starts[0] > processes[1], "the first process got no prompt");
        c.w.engine.stop_agents().await;
    }
}

#[cfg(test)]
mod e3596_tests {
    use super::world::codex_world::CodexWorld;
    use super::*;
    use bastion_net::{devices::CLI_DEVICE_ID, version::check_command};
    use bastion_term::registry::Caller;
    use pb::{checked_chat_action::Action, command::Body, command_result::Result as Outcome};

    fn choice(observed: &pb::Chat, on: bool) -> pb::CheckedChatAction {
        pb::CheckedChatAction {
            expected: Some(observed.clone()),
            action: Some(Action::ContinueAtReset(on)),
        }
    }

    async fn waiting() -> (CodexWorld, pb::Chat) {
        let c = CodexWorld::new("text", &["--hub-ready", "--only-hub"]).await;
        c.set("mode", "limit-reset");
        c.set("limit", "");
        let reset = now_ms() / 1_000 + LIMIT_RESET_GRACE.as_secs();
        c.set("resets-at", &reset.to_string());
        let id = c.chat().await.chat_id;
        c.send(&id, "one").await;
        c.wait_listed(&id, "an armed limit wait", |chat| {
            chat.state() == pb::SessionState::LimitWait && chat.resets_at_ms == reset * 1_000 && chat.continues_at_ms > 0
        })
        .await;
        let observed = c.listed(&id);
        (c, observed)
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3596_updates_the_observed_wait_once_and_preserves_its_queue_and_account() -> Result<(), EngineError> {
        let (c, initial) = waiting().await;
        let engine = &c.w.engine;
        let other = c.chat().await;
        let chat = engine.chat(&initial.chat_id)?;
        let prompt_id = new_id();
        let original_timer = {
            let mut st = chat.state.lock().await;
            let block = pb::PromptBlock {
                block: Some(Block::Text("next".into())),
            };
            engine.accept(&chat, &mut st, &prompt_id, &[block], false, "")?;
            engine.publish_chat(&mut st);
            st.wait_no
        };
        let observed = c.listed(&chat.chat_id);
        assert_eq!(observed.queued, 1);
        assert!(engine.checked_chat_action(choice(&initial, false)).await.is_err());
        let off = Body::CheckedChatAction(choice(&observed, false));
        let (a, b) = tokio::join!(c.w.run(off.clone()), c.w.run(off));
        let refused = match (a, b) {
            (Ok(Outcome::Done(_)), Err(error)) | (Err(error), Ok(Outcome::Done(_))) => error,
            other => panic!("expected exactly one accepted change, got {other:?}"),
        };
        assert_eq!(refused.code(), ErrorCode::FailedPrecondition);
        let disarmed = pb::Chat {
            continue_at_reset: "off".into(),
            continues_at_ms: 0,
            ..observed.clone()
        };
        assert_eq!(c.listed(&chat.chat_id), disarmed);
        assert_eq!(engine.store(|s| s.chat_continue_at_reset(&chat.chat_id))?, "off");
        assert_ne!(chat.state.lock().await.wait_no, original_timer);
        engine.clone().continue_at_reset(chat.chat_id.clone(), original_timer).await;
        assert_eq!(c.listed(&chat.chat_id), disarmed);

        // A start failed after a reset. An explicit on is allowed to arm
        // this wait again, without directly retrying that start.
        chat.state.lock().await.at_reset = AtReset::Stopped;
        engine.checked_chat_action(choice(&disarmed, true)).await?;
        let armed = c.listed(&chat.chat_id);
        assert_eq!(armed.continue_at_reset, "on");
        assert_eq!(armed.continues_at_ms, initial.continues_at_ms);
        assert_eq!(
            armed,
            pb::Chat {
                continue_at_reset: "on".into(),
                ..observed
            }
        );
        assert_eq!(engine.store(|s| s.chat_continue_at_reset(&chat.chat_id))?, "on");
        assert_eq!(c.listed(&other.chat_id), other);
        {
            let st = chat.state.lock().await;
            assert_eq!(st.at_reset, AtReset::No);
            assert_eq!(st.queue.first().map(|head| &head.row.prompt_id), Some(&prompt_id));
            assert!(st.again.is_none() && st.next_account.is_none());
        }
        assert_eq!(c.sent_requests(&chat.chat_id, "turn/start").len(), 1);
        let legacy = engine
            .update_chat(pb::UpdateChat {
                chat_id: chat.chat_id.clone(),
                continue_at_reset: Some(false),
                ..Default::default()
            })
            .await?;
        assert_eq!(legacy, disarmed);
        engine.stop_agents().await;
        Ok(())
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3596_cannot_change_a_stale_wait_or_a_chat_that_is_restarting_or_stopping() -> Result<(), EngineError> {
        let (c, observed) = waiting().await;
        let engine = &c.w.engine;
        let chat = engine.chat(&observed.chat_id)?;
        for stale in [
            pb::Chat {
                resets_at_ms: 0,
                ..observed.clone()
            },
            pb::Chat {
                continues_at_ms: 0,
                ..observed.clone()
            },
            pb::Chat {
                last_seq: observed.last_seq + 1,
                ..observed.clone()
            },
            pb::Chat {
                active_ms: observed.active_ms + 1,
                ..observed.clone()
            },
            pb::Chat {
                workspace_id: new_id(),
                ..observed.clone()
            },
            pb::Chat {
                account: "changed".into(),
                ..observed.clone()
            },
        ] {
            assert!(engine.checked_chat_action(choice(&stale, false)).await.is_err());
        }
        let refuse = || engine.checked_chat_action(choice(&observed, false));
        chat.state.lock().await.want_start = true;
        assert!(refuse().await.is_err());
        {
            let mut st = chat.state.lock().await;
            st.want_start = false;
            st.start_prompt = Some(StartPrompt {
                prompt_id: new_id(),
                retryable: true,
            });
        }
        assert!(refuse().await.is_err());
        let pending = {
            let mut st = chat.state.lock().await;
            st.start_prompt = None;
            st.pending.push(Pending {
                request_id: new_id(),
                input: Value::Null,
                request: Value::Null,
                event: pb::AgentEvent::default(),
            });
            st.chat()
        };
        assert!(engine.checked_chat_action(choice(&pending, false)).await.is_err());
        chat.state.lock().await.pending.clear();
        let archived = pb::Workspace {
            state: pb::WorkspaceState::Archived as i32,
            ..c.workspace.clone()
        };
        engine.store(|s| s.update_workspace(&archived))?;
        assert!(refuse().await.is_err());
        engine.store(|s| s.update_workspace(&c.workspace))?;
        chat.stops.fetch_add(1, Ordering::SeqCst);
        assert!(refuse().await.is_err());
        assert_eq!(engine.store(|s| s.chat_continue_at_reset(&chat.chat_id))?, "");
        assert_eq!(c.listed(&chat.chat_id), observed);
        engine.stop_agents().await;
        Ok(())
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3596_requires_a_real_wait_in_a_primary_chat_from_a_protocol_two_app() -> Result<(), EngineError> {
        let c = CodexWorld::new("text", &["--hub-ready", "--only-hub"]).await;
        let engine = &c.w.engine;
        let chat = engine.chat(&c.chat().await.chat_id)?;
        let missing = {
            let mut st = chat.state.lock().await;
            engine.notice(&chat, &mut st, pb::NoticeLevel::Info, "ready");
            st.session = pb::SessionState::LimitWait;
            st.chat()
        };
        assert!(engine.checked_chat_action(choice(&missing, true)).await.is_err());
        let absent = pb::CheckedChatAction {
            expected: None,
            ..choice(&missing, false)
        };
        assert!(
            engine
                .checked_chat_action(absent)
                .await
                .is_err_and(|e| e.code == ErrorCode::InvalidArgument)
        );
        let command = |request| pb::Command {
            command_id: new_id(),
            body: Some(Body::CheckedChatAction(request)),
        };
        let change = command(choice(&missing, false));
        assert!(check_command(1, &change).is_err());
        assert!(check_command(2, &change).is_ok());
        let upper =
            c.w.registry
                .upper()
                .ok_or_else(|| EngineError::internal("registry", "missing engine"))?;
        let cli = Caller {
            device_id: CLI_DEVICE_ID.into(),
            local: true,
            ..Default::default()
        };
        let refused = upper.execute_from(change, &cli).await;
        assert!(matches!(refused.result, Some(Outcome::Error(e)) if e.message == "Use the app."));
        let chief = engine.open_chief().await?;
        for (workspace_id, parent, reason) in [
            (chief.workspace_id, "", "Chief"),
            (c.workspace.workspace_id.clone(), chat.chat_id.as_str(), "primary chat"),
        ] {
            let create = pb::CreateChat {
                workspace_id,
                agent: "codex".into(),
                ..Default::default()
            };
            let mut protected = engine.create_chat_in(create, parent, String::new()).await?;
            protected.last_seq = missing.last_seq;
            let change = command(choice(&protected, false));
            assert!(
                engine
                    .checked_chat_action(choice(&protected, false))
                    .await
                    .is_err_and(|e| e.message.contains(reason))
            );
            if parent.is_empty() {
                let app = Caller {
                    device_id: new_id(),
                    ..Default::default()
                };
                let result = upper.execute_from(change, &app).await;
                assert!(matches!(result.result, Some(Outcome::Error(e)) if e.message.contains("Chief")));
            }
        }
        Ok(())
    }
}

#[cfg(test)]
mod e3976_tests {
    use super::world::codex_world::CodexWorld;
    use super::*;

    fn interrupt(observed: pb::Chat) -> pb::CheckedChatAction {
        let action = pb::InterruptChat {
            chat_id: observed.chat_id.clone(),
            cancel_queued: false,
        };
        pb::CheckedChatAction {
            action: Some(pb::checked_chat_action::Action::Interrupt(action)),
            expected: Some(observed),
        }
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3976_live_start_survives_queue_changes_but_never_identifies_the_next_turn() -> Result<(), EngineError> {
        let world = CodexWorld::new("text", &["--hub-ready", "--only-hub"]).await;
        // The agent holds the turn until release, even after the host sends an interrupt.
        world.set("mode", "held-turn");
        let engine = &world.w.engine;
        let initial = world.chat().await;
        assert_eq!(initial.turn_started_ms, None);
        let id = initial.chat_id;
        let first = world.send(&id, "first").await;
        world
            .wait_listed(&id, "running", |chat| chat.state() == pb::SessionState::Running)
            .await;
        let listed = world.listed(&id);
        let events = world.events(&id).await;
        let event = events
            .iter()
            .find(|event| matches!(&event.body, Some(EventBody::TurnStarted(turn)) if turn.prompt_id == first))
            .ok_or_else(|| EngineError::internal("test", "first turn did not start"))?;
        assert!(event.ts_ms > 0);
        assert_eq!(listed.turn_started_ms, Some(event.ts_ms));
        let second = world.send(&id, "second").await;
        let mut observed = world.listed(&id);
        assert_eq!(observed.queued, 1);
        assert!(observed.last_seq > listed.last_seq);
        assert_eq!(observed.turn_started_ms, listed.turn_started_ms);
        let mut conflict = observed.clone();
        conflict.turn_started_ms = Some(event.ts_ms + 1);
        assert!(engine.checked_chat_action(interrupt(conflict)).await.is_err());
        observed.turn_started_ms = None;
        for stale in [event.seq - 1, u64::MAX] {
            let mut older = observed.clone();
            older.last_seq = stale;
            assert!(engine.checked_chat_action(interrupt(older)).await.is_err());
        }
        engine.checked_chat_action(interrupt(observed.clone())).await?;
        assert_eq!(world.listed(&id).turn_started_ms, None);
        world.set("release", "");
        let next = world
            .wait(&id, "second turn", |events| {
                events
                    .iter()
                    .any(|e| matches!(&e.body, Some(EventBody::TurnStarted(turn)) if turn.prompt_id == second))
            })
            .await;
        let start = next.iter().rev().find(|e| matches!(&e.body, Some(EventBody::TurnStarted(_))));
        let current = engine.chat(&id)?.state.lock().await.chat();
        assert!(current.turn_started_ms.is_some());
        assert_eq!(current.turn_started_ms, start.map(|event| event.ts_ms));
        let mut wrong_turn = current.clone();
        wrong_turn.last_seq = observed.last_seq;
        wrong_turn.turn_started_ms = None;
        assert!(engine.checked_chat_action(interrupt(wrong_turn)).await.is_err());
        engine.checked_chat_action(interrupt(current)).await?;
        world.turns(&id, 2).await;
        assert_eq!(world.listed(&id).turn_started_ms, None);
        assert_eq!(world.sent_requests(&id, "turn/interrupt").len(), 2);
        Ok(())
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3976_approval_and_stop_hide_the_open_turn() -> Result<(), EngineError> {
        let world = CodexWorld::new("command-approval", &["--hub-ready", "--only-hub"]).await;
        let id = world.chat().await.chat_id;
        world.send(&id, "Run it").await;
        world.wait_listed(&id, "pending approval", |chat| chat.pending_approvals > 0).await;
        let waiting = world.listed(&id);
        assert_eq!(waiting.state(), pb::SessionState::RequiresAction);
        assert_eq!(waiting.turn_started_ms, None);
        let chat = world.w.engine.chat(&id)?;
        assert!(chat.state.lock().await.turn.is_some());
        world.stop_chat(&id).await;
        assert_eq!(world.listed(&id).turn_started_ms, None);
        Ok(())
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3976_losing_the_process_clears_the_start_before_the_exit_record() -> Result<(), EngineError> {
        let world = CodexWorld::new("text", &["--hub-ready", "--only-hub"]).await;
        world.set("mode", "no-turn-end");
        let engine = &world.w.engine;
        let id = world.chat().await.chat_id;
        world.send(&id, "start").await;
        world
            .wait_listed(&id, "running", |chat| chat.state() == pb::SessionState::Running)
            .await;
        let chat = engine.chat(&id)?;
        {
            let mut state = chat.state.lock().await;
            assert!(world.listed(&id).turn_started_ms.is_some());
            assert!(engine.begin_stop(&chat, &mut state, "stopped").is_some());
            assert_eq!(state.session, pb::SessionState::Running);
            assert_eq!(world.listed(&id).turn_started_ms, None);
        }
        world
            .wait_listed(&id, "stopped", |chat| chat.state() == pb::SessionState::Exited)
            .await;
        assert_eq!(world.listed(&id).turn_started_ms, None);
        Ok(())
    }
}

#[cfg(test)]
mod e4132_tests {
    use super::world::codex_world::CodexWorld;
    use super::*;
    use pb::checked_chat_action::Action;

    async fn assert_outcome(world: &CodexWorld, id: &str, status: pb::TurnStatus) -> Result<pb::ChatTurnOutcome, EngineError> {
        world
            .wait_listed(id, "recorded turn outcome", |chat| {
                chat.last_turn.is_some_and(|last| last.status() == status)
            })
            .await;
        let listed = world.listed(id);
        let last = listed.last_turn.ok_or_else(|| EngineError::internal("test", "no last turn"))?;
        assert!(last.seq > 0 && last.seq <= listed.last_seq);
        assert!(last.completed_ms > 0 && last.completed_ms <= listed.active_ms);
        let events = world.events(id).await;
        let stored = events.iter().rev().find_map(|event| match &event.body {
            Some(EventBody::TurnCompleted(turn)) => Some((event.seq, event.ts_ms, turn.status(), turn.duration_ms)),
            _ => None,
        });
        assert_eq!(stored, Some((last.seq, last.completed_ms, status, last.duration_ms)));
        Ok(last)
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e4132_failed_then_interrupted_then_completed_matches_the_journal_even_after_restart() -> Result<(), EngineError> {
        let mut world = CodexWorld::new("text", &["--hub-ready", "--only-hub"]).await;
        world.set("mode", "fail-turn");
        let initial = world.chat().await;
        assert!(initial.last_turn.is_none());
        let id = initial.chat_id;
        world.send(&id, "first").await;
        let failed = assert_outcome(&world, &id, pb::TurnStatus::Failed).await?;
        world.w.restart(true).await;
        assert_eq!(world.listed(&id).last_turn, Some(failed));

        world.set("mode", "held-turn");
        world.send(&id, "second").await;
        world.wait_listed(&id, "running", |chat| chat.turn_started_ms.is_some()).await;
        let current = world.listed(&id);
        assert!(current.last_turn.is_none());
        let interrupt = |last_turn| pb::CheckedChatAction {
            action: Some(Action::Interrupt(pb::InterruptChat {
                chat_id: id.clone(),
                cancel_queued: false,
            })),
            expected: Some(pb::Chat {
                last_turn,
                ..current.clone()
            }),
        };
        assert!(world.w.engine.checked_chat_action(interrupt(Some(failed))).await.is_err());
        world.w.engine.checked_chat_action(interrupt(None)).await?;
        world.set("release", "");
        let interrupted = assert_outcome(&world, &id, pb::TurnStatus::Interrupted).await?;
        assert!(interrupted.seq > failed.seq);
        world.w.restart(true).await;
        assert_eq!(world.listed(&id).last_turn, Some(interrupted));

        world.set("mode", "normal");
        world.send(&id, "third").await;
        let completed = assert_outcome(&world, &id, pb::TurnStatus::Completed).await?;
        assert!(completed.seq > interrupted.seq);
        world.w.restart(true).await;
        assert_eq!(world.listed(&id).last_turn, Some(completed));
        Ok(())
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e4132_recovery_reports_a_recorded_crash_of_an_open_turn() -> Result<(), EngineError> {
        let mut world = CodexWorld::new("text", &["--hub-ready", "--only-hub"]).await;
        world.set("mode", "no-turn-end");
        let id = world.chat().await.chat_id;
        world.send(&id, "held").await;
        world.wait_listed(&id, "running", |chat| chat.turn_started_ms.is_some()).await;
        world.w.restart(false).await;
        let recorded = assert_outcome(&world, &id, pb::TurnStatus::Failed).await?;
        world.w.restart(true).await;
        assert_eq!(world.listed(&id).last_turn, Some(recorded));
        Ok(())
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e4132_omitting_an_outcome_does_not_weaken_cursor_or_conflict_checks() -> Result<(), EngineError> {
        let world = CodexWorld::new("text", &["--hub-ready", "--only-hub"]).await;
        world.set("mode", "limit-reset");
        world.set("limit", "");
        let reset = now_ms() / 1_000 + LIMIT_RESET_GRACE.as_secs();
        world.set("resets-at", &reset.to_string());
        let id = world.chat().await.chat_id;
        world.send(&id, "one").await;
        world
            .wait_listed(&id, "limit", |chat| {
                chat.state() == pb::SessionState::LimitWait && chat.continues_at_ms > 0
            })
            .await;
        let observed = world.listed(&id);
        let request = |last_turn, last_seq| pb::CheckedChatAction {
            expected: Some(pb::Chat {
                last_turn,
                last_seq,
                ..observed.clone()
            }),
            action: Some(Action::ContinueAtReset(false)),
        };
        let mut conflict = observed
            .last_turn
            .ok_or_else(|| EngineError::internal("test", "no limit outcome"))?;
        conflict.status = pb::TurnStatus::Completed as i32;
        let engine = &world.w.engine;
        assert!(
            engine
                .checked_chat_action(request(Some(conflict), observed.last_seq))
                .await
                .is_err()
        );
        assert!(engine.checked_chat_action(request(None, observed.last_seq - 1)).await.is_err());
        engine.checked_chat_action(request(None, observed.last_seq)).await?;
        assert_eq!(world.listed(&id).continues_at_ms, 0);
        engine.stop_agents().await;
        Ok(())
    }
}

#[cfg(test)]
mod e4142_tests {
    use super::world::codex_world::CodexWorld;
    use super::*;
    use pb::checked_chat_action::Action;

    fn set_aside(expected: &pb::Chat, set: bool) -> pb::CheckedChatAction {
        pb::CheckedChatAction {
            expected: Some(expected.clone()),
            action: Some(Action::SetFailureAside(set)),
        }
    }

    async fn failed_turn(world: &CodexWorld, id: &str, after: u64) -> pb::Chat {
        world.send(id, "try it").await;
        world
            .wait_listed(id, "a new failed turn", |chat| {
                chat.failure_set_aside == Some(false) && chat.last_turn.is_some_and(|last| last.seq > after)
            })
            .await;
        world.listed(id)
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e4142_only_the_observed_failure_is_acknowledged_and_never_resubmitted() -> Result<(), EngineError> {
        let mut world = CodexWorld::new("text", &["--hub-ready", "--only-hub"]).await;
        world.set("mode", "fail-turn");
        let blank = world.chat().await;
        let id = blank.chat_id.clone();
        let engine = &world.w.engine;
        assert!(blank.failure_set_aside.is_none());
        assert!(engine.checked_chat_action(set_aside(&blank, true)).await.is_err());
        let shown = failed_turn(&world, &id, 0).await;
        let events = world.events(&id).await;
        assert!(engine.checked_chat_action(set_aside(&shown, false)).await.is_err());
        for mutation in [
            pb::Chat {
                failure_set_aside: None,
                ..shown.clone()
            },
            pb::Chat {
                last_turn: None,
                ..shown.clone()
            },
            pb::Chat {
                workspace_id: new_id(),
                ..shown.clone()
            },
            pb::Chat {
                last_seq: shown.last_seq - 1,
                ..shown.clone()
            },
            pb::Chat {
                created_ms: shown.created_ms + 1,
                ..shown.clone()
            },
        ] {
            assert!(engine.checked_chat_action(set_aside(&mutation, true)).await.is_err());
        }
        let (one, two) = tokio::join!(
            engine.checked_chat_action(set_aside(&shown, true)),
            engine.checked_chat_action(set_aside(&shown, true))
        );
        assert_ne!(one.is_ok(), two.is_ok(), "exactly one acknowledgement must commit: {one:?} {two:?}");
        let marked = world.listed(&id);
        assert_eq!(
            marked,
            pb::Chat {
                failure_set_aside: Some(true),
                ..shown.clone()
            }
        );
        assert!(engine.checked_chat_action(set_aside(&marked, true)).await.is_err());
        assert_eq!(world.events(&id).await, events);

        world.w.restart(true).await;
        let restarted = world.listed(&id);
        assert_eq!(restarted.failure_set_aside, Some(true));
        assert_eq!(restarted.last_turn, shown.last_turn);
        let later = failed_turn(&world, &id, restarted.last_seq).await;
        assert!(world.w.engine.checked_chat_action(set_aside(&shown, true)).await.is_err());
        assert_eq!(world.listed(&id), later);
        world.w.restart(true).await;
        assert_eq!(world.listed(&id).failure_set_aside, Some(false));
        Ok(())
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e4142_a_live_or_interrupted_turn_cannot_be_set_aside() -> Result<(), EngineError> {
        let world = CodexWorld::new("text", &["--hub-ready", "--only-hub"]).await;
        world.set("mode", "held-turn");
        let id = world.chat().await.chat_id;
        world.send(&id, "hold").await;
        world.wait_listed(&id, "running", |chat| chat.turn_started_ms.is_some()).await;
        let active = world.listed(&id);
        let engine = &world.w.engine;
        assert!(active.failure_set_aside.is_none());
        assert!(engine.checked_chat_action(set_aside(&active, true)).await.is_err());
        engine
            .checked_chat_action(pb::CheckedChatAction {
                action: Some(Action::Interrupt(pb::InterruptChat {
                    chat_id: id.clone(),
                    cancel_queued: false,
                })),
                expected: Some(active),
            })
            .await?;
        world.set("release", "");
        world
            .wait_listed(&id, "interrupted", |chat| {
                chat.last_turn.is_some_and(|last| last.status() == pb::TurnStatus::Interrupted)
            })
            .await;
        let stopped = world.listed(&id);
        assert!(stopped.failure_set_aside.is_none());
        assert!(engine.checked_chat_action(set_aside(&stopped, true)).await.is_err());
        engine.stop_agents().await;
        Ok(())
    }

    async fn late_limit(world: &CodexWorld, id: &str) -> Result<pb::AgentEvent, EngineError> {
        let engine = &world.w.engine;
        let chat = engine.chat(id)?;
        let generation = chat
            .state
            .lock()
            .await
            .run
            .as_ref()
            .ok_or_else(|| EngineError::internal("test", "no live process"))?
            .generation;
        let frame = br#"{"method":"account/rateLimits/updated","params":{"rateLimits":{"primary":{"usedPercent":38}}}}"#;
        engine.on_frame(&chat, generation, frame).await;
        let event = world
            .events(id)
            .await
            .pop()
            .ok_or_else(|| EngineError::internal("test", "no rate change in the journal"))?;
        assert!(matches!(event.body, Some(EventBody::RatelimitUpdated(_))));
        Ok(event)
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e4156_late_limit_refreshes_the_checked_failure_and_keeps_its_acknowledgement() -> Result<(), EngineError> {
        let mut world = CodexWorld::new("text", &["--hub-ready", "--only-hub"]).await;
        world.set("mode", "fail-turn");
        let id = world.chat().await.chat_id;
        let shown = failed_turn(&world, &id, 0).await;
        let engine = &world.w.engine;
        for marked in [false, true] {
            let before = world.listed(&id);
            let event = late_limit(&world, &id).await?;
            assert!(event.seq > before.last_seq);
            let refreshed = world.listed(&id);
            assert_eq!(
                refreshed,
                pb::Chat {
                    last_seq: event.seq,
                    active_ms: event.ts_ms,
                    failure_set_aside: Some(marked),
                    ..shown.clone()
                }
            );
            let stored = engine.store(|s| s.chat(&id))?;
            assert_eq!(stored, Some(engine.chat(&id)?.state.lock().await.row.clone()));
            assert!(engine.checked_chat_action(set_aside(&before, true)).await.is_err());
            if !marked {
                engine.checked_chat_action(set_aside(&refreshed, true)).await?;
            }
        }
        world.w.restart(true).await;
        let restarted = world.listed(&id);
        assert_eq!(restarted.last_turn, shown.last_turn);
        assert_eq!(restarted.failure_set_aside, Some(true));
        Ok(())
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e4156_late_limit_after_success_stays_off_the_host_stream() -> Result<(), EngineError> {
        let world = CodexWorld::new("text", &["--hub-ready", "--only-hub"]).await;
        world.set("mode", "normal");
        let id = world.chat().await.chat_id;
        world.send(&id, "one").await;
        world
            .wait_listed(&id, "completed turn", |chat| {
                chat.last_turn.is_some_and(|last| last.status() == pb::TurnStatus::Completed)
            })
            .await;
        let before = world.listed(&id);
        assert!(late_limit(&world, &id).await?.seq > before.last_seq);
        assert_eq!(world.listed(&id), before);
        world.w.engine.stop_agents().await;
        Ok(())
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e4156_cancelling_a_failed_start_releases_only_its_own_prompt() -> Result<(), EngineError> {
        let world = CodexWorld::new("text", &["--hub-ready", "--only-hub"]).await;
        world.set("mode", "fail-turn");
        let id = world.chat().await.chat_id;
        let before = failed_turn(&world, &id, 0).await;
        world.stop_chat(&id).await;
        world.set("mode", "ends-early");
        let first = world.send(&id, "head").await;
        world.notice(&id, "ended before it answered the start request").await;
        let second = world.send(&id, "tail").await;
        world
            .wait(&id, "second failed start", |events| {
                super::world::codex_world::notices(events)
                    .iter()
                    .filter(|n| n.action == "retry")
                    .count()
                    == 2
            })
            .await;
        let engine = &world.w.engine;
        let chat = engine.chat(&id)?;
        let cancel = |prompt_id| pb::CancelPrompt {
            chat_id: id.clone(),
            prompt_id,
        };
        engine.cancel_prompt(cancel(second)).await?;
        assert_eq!(world.listed(&id).queued, 1);
        assert_eq!(world.listed(&id).failure_set_aside, None);
        {
            let state = chat.state.lock().await;
            assert_eq!(state.start_prompt.as_ref().map(|start| &start.prompt_id), Some(&first));
        }
        engine.cancel_prompt(cancel(first)).await?;
        let current = world.listed(&id);
        assert_eq!(current.queued, 0);
        assert_eq!(current.last_turn, before.last_turn);
        assert_eq!(current.failure_set_aside, Some(false));
        assert!(engine.checked_chat_action(set_aside(&before, true)).await.is_err());
        engine.checked_chat_action(set_aside(&current, true)).await?;
        assert_eq!(world.listed(&id).failure_set_aside, Some(true));
        Ok(())
    }
}
