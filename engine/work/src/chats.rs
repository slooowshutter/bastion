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
//!
//! Part 14 (CONTRACTS-14.md, card E1402): the agent of a chat changes in
//! the middle. `update_chat` with `agent` (2.1), the change (2.2 to 2.5),
//! the handoff file and its prompt (4.4) and the agent that comes back (5)
//! are at the end of this file; the reads of the journal that they need are
//! in `read.rs`, the open of a chat (3.3, 2.5, 6) in `start.rs`.

pub mod accounts;
mod acp;
mod checkpoints;
mod codex;
pub(crate) mod hub_approval;
pub(crate) mod hub_calls;
mod hub_upload;
mod models;
mod nested;
mod probe;
mod project_config;
mod read;
mod run_agent;
mod start;

use std::collections::{HashMap, HashSet};
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use pitwall_agent::claude::driver::{AgentProcess, Output, Spec};
use pitwall_agent::decode::{AgentKind, ChatDecoder, decoder_version, journaled};
use pitwall_agent::handoff::{Handoff, HandoffInput};
use pitwall_agent::hub;
use pitwall_agent::journal::{Journal, JournalError};
use pitwall_agent::notes::AgentNote;
use pitwall_agent::tools::{Family, is_model_name};
use pitwall_agent::usage::{FoldContext, fold};
use pitwall_agent::{RecordRef, Source, notes};
use pitwall_core::EngineError;
use pitwall_core::limits::{
    AGENT_IDLE_STOP, AGENT_INIT_MAX, AGENT_INIT_WAIT, AGENT_INTERRUPT_WAIT, AGENT_PROCESSES_MAX, AGENT_REQUEST_WAIT, AGENT_STATUS_WAIT,
    AGENTS_STOP_MAX, ATTACHMENT_IMAGE_MAX_BYTES, CHAT_TITLE_MAX, CHATS_MAX, HUB_CALL_MAX, HUB_READY_WAIT, OPEN_ITEM_TEXT_MAX_BYTES,
    PORT_BLOCK, PROBE_WAIT, PROMPT_BLOCKS_MAX, PROMPT_PREVIEW_MAX_BYTES, PROMPT_QUEUE_MAX, PROMPT_TEXT_MAX_BYTES, SESSION_SUBSCRIBER_QUEUE,
    TOOL_TIMEOUT,
};
use pitwall_protocol::ids::{is_valid_id, new_id};
use pitwall_protocol::pb;
use pitwall_protocol::pb::ErrorCode;
use pitwall_protocol::pb::agent_event::Body as EventBody;
use pitwall_protocol::pb::host_event::Event;
use pitwall_protocol::pb::prompt_block::Block;
use pitwall_store::chats::{CLAUDE_CAPABILITIES, ChatSessionRow};
use pitwall_store::{ChatPromptRow, ChatRow, ChatTurnRow, ProjectRow, Store};
use pitwall_term::procinfo;
use pitwall_term::pty::ProcessIdentity;
use serde_json::{Value, json};
use tokio::sync::{Mutex as AsyncMutex, MutexGuard, broadcast, mpsc, watch};

use crate::engine::{Engine, failed, now_ms, workspace_env, workspace_folder};

pub use read::{RawRecord, raw_records, rebuild_usage};
pub use start::check_journal;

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
    let action = match missing {
        true => "install",
        false => "retry",
    };
    Failed::new(
        format!("The agent did not start: {}. The prompt waits in the queue.", error.message),
        action,
    )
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

/// The refusal of a change of account and of a new session that come with a
/// change of agent, or while one waits (CONTRACTS-14.md 2.1).
const AGENT_FIRST: &str = "Change the account after the agent changes.";

/// What the agent gets after a change of account at a limit, when the turn
/// that ended there had made an item: its work is in the transcript, and
/// the agent must not do it twice (CONTRACTS-6.md 9.2).
const CONTINUE: &str = "Continue.";

/// The note `approval` of an answer of the owner in a chat of a kind of
/// part 5, with the key `choice`: the option ID of an ACP choice, or empty
/// (CONTRACTS-5.md 9.1 rule 5, section 22).
fn approval_note(request_id: &str, outcome: pb::ApprovalOutcome, choice: &str) -> Vec<u8> {
    let mut note: Value = serde_json::from_slice(&notes::approval(request_id, outcome, pb::ApprovalBy::User)).unwrap_or_else(|_| json!({}));
    note["choice"] = json!(choice);
    note.to_string().into_bytes()
}

/// What the agent is told when the owner denies a tool and says nothing.
const DENY_MESSAGE: &str = "The user denied this tool use.";

/// The media types that the agent takes as a picture.
const IMAGE_TYPES: [&str; 4] = ["image/png", "image/jpeg", "image/gif", "image/webp"];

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
    /// The waits of section 20 of CONTRACTS-5.md.
    waits: Mutex<AgentWaits>,
    /// One part of an upload at a time (section 15).
    uploads: AsyncMutex<()>,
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
    /// Of the kind of the chat's agent (CONTRACTS-5.md 3.7), with the ID of
    /// that agent; it changes kind at a note `agent` (CONTRACTS-14.md 3.2).
    decoder: ChatDecoder,
    /// The agent and the kind of the first stretch of the journal: a read
    /// from its start begins with them (CONTRACTS-14.md 3.3 rule 2).
    first: read::Stretch,
    /// `Chat.next_agent` (CONTRACTS-14.md 2.1 rule 6): the agent that the
    /// chat changes to when its process has ended. Empty: none.
    next_agent: String,
    /// The ID of the newest turn of the chat: `last_turn_id` of the agent
    /// that leaves (2.2 step 4).
    newest_turn: String,
    /// The kinds of the rows of `chat_turn`, for the epoch (3.4).
    kinds: HashSet<AgentKind>,
    /// A change whose note `agent` is written and whose rows are not (2.2,
    /// a failure at step 3 or 4; 2.5 rule 1): every start finishes it first.
    unfinished: Option<AgentNote>,
    /// The newest note `agent` of the chat and its handoff (4.4 rule 2).
    swap: Swap,
    /// The agent of a chat with a note `agent` refused to resume its
    /// session (section 5 rule 2): the end of its process starts it again
    /// with a new session and the whole chat.
    refused: bool,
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
    /// The check of 5.10 passed at the start of this process (a Claude
    /// process: card E66 sets it at the Claude start). The end of each turn
    /// of the workspace checks such a process again (CONTRACTS-5.md 5.10).
    config_checked: bool,
    /// That check failed since: the process stops at the end of its turn,
    /// by `SIGKILL` to its group (`begin_stop`), and the prompts wait.
    config_refused: bool,
}

struct Turn {
    turn_id: String,
    /// The version of the agent before the turn.
    version: String,
    interrupted: bool,
    /// The agent, its kind and the account of the turn: its usage rows
    /// take them (CONTRACTS-14.md 3.5).
    agent: String,
    kind: AgentKind,
    account: String,
}

/// The newest note `agent` of a chat, with its place, and whether its
/// handoff still waits for a turn whose line carries it (CONTRACTS-14.md
/// 4.4 rule 2). No note: the chat never changed its agent.
#[derive(Default)]
pub(super) struct Swap {
    pub(super) note: Option<(RecordRef, AgentNote)>,
    pub(super) due: bool,
    /// The second note of a refused resume is missing (section 5 rule 2):
    /// the handoff is of the whole chat, up to the turn that takes it, and
    /// has no file.
    pub(super) whole: bool,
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
    if !project.settings.shared_folders.is_empty() {
        lines.push(format!(
            "These paths are links to folders that every workspace of this project shares. \
             A change there is a change for all of them: {}.",
            project.settings.shared_folders.join(", ")
        ));
    }
    if workspace.port_base != 0 {
        lines.push(format!(
            "A dev server must listen on the port in $PITWALL_PORT ({}). The {PORT_BLOCK} ports from it are free for this workspace.",
            workspace.port_base
        ));
    }
    lines.join("\n")
}

/// A `system` frame `hook_started` adds its `hook_id`, `hook_response`
/// takes it away. Any other line changes nothing.
fn note_hook(hooks: &mut HashSet<String>, line: &[u8]) {
    // Cheap first: most lines are not hook frames.
    if !line.windows(5).any(|part| part == b"hook_") {
        return;
    }
    let Ok(frame) = serde_json::from_slice::<Value>(line) else { return };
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

/// The program `pitwall` beside the running `pitwalld`: the server of the
/// tool hub for the agent (section 16.3). The two always ship together.
fn hub_tool() -> PathBuf {
    std::env::current_exe()
        .ok()
        .and_then(|exe| exe.parent().map(|folder| folder.join("pitwall")))
        .unwrap_or_else(|| PathBuf::from("pitwall"))
}

/// The config folder of an account of `claude` (section 3.2). `None` for
/// the alias `a`: the default folder, with the variable not set.
fn config_dir(home: &std::path::Path, account: &str) -> Option<PathBuf> {
    (account != "a").then(|| home.join(format!(".claude-{account}")))
}

/// The first `claude` that can run in a `PATH`.
fn find_in_path(path: &std::ffi::OsStr) -> Option<PathBuf> {
    use std::os::unix::fs::PermissionsExt;
    std::env::split_paths(path)
        .map(|folder| folder.join("claude"))
        .find(|program| std::fs::metadata(program).is_ok_and(|meta| meta.is_file() && meta.permissions().mode() & 0o111 != 0))
}

/// The program of the agent: `claude_path` of `state/settings.json`, else
/// the first `claude` in the `PATH` of this process (section 6.2).
pub fn claude_program(paths: &pitwall_core::Paths) -> Result<String, EngineError> {
    let named = std::fs::read(paths.settings_file())
        .ok()
        .and_then(|raw| serde_json::from_slice::<Value>(&raw).ok())
        .and_then(|settings| settings["claude_path"].as_str().map(str::to_string));
    if let Some(named) = named {
        return Ok(named);
    }
    std::env::var_os("PATH")
        .and_then(|path| find_in_path(&path))
        .map(|program| program.to_string_lossy().into_owned())
        .ok_or_else(|| {
            EngineError::not_found("claude is not installed: it is not in the PATH, and state/settings.json names no claude_path")
        })
}

/// The title that a chat gets from its first prompt: the first line of its
/// first text, at most `CHAT_TITLE_MAX` characters.
fn title_of(blocks: &[pb::PromptBlock]) -> String {
    let text = blocks.iter().find_map(|block| match &block.block {
        Some(Block::Text(text)) => Some(text.as_str()),
        _ => None,
    });
    let line = text.unwrap_or("").trim().lines().next().unwrap_or("");
    line.chars()
        .map(|c| if c.is_control() { ' ' } else { c })
        .take(CHAT_TITLE_MAX)
        .collect::<String>()
        .trim()
        .to_string()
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
                let mut end = PROMPT_PREVIEW_MAX_BYTES;
                while !text.is_char_boundary(end) {
                    end -= 1;
                }
                pb::PromptBlock {
                    block: Some(Block::Text(text[..end].to_string())),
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
fn check_argument(what: &str, value: &str) -> Result<(), EngineError> {
    if value.starts_with('-') || value.chars().count() > 64 || value.chars().any(|c| c.is_control() || c.is_whitespace()) {
        return Err(EngineError::invalid(format!(
            "{what} has at most 64 characters, with no space, and it does not start with -"
        )));
    }
    Ok(())
}

/// The model of `create_chat` and `update_chat`: empty, or a model name
/// (CONTRACTS-4.md 13.2 rule 3, 22.5 row 11.1).
fn check_model(model: &str) -> Result<(), EngineError> {
    if is_model_name(model) {
        return Ok(());
    }
    Err(EngineError::invalid(not_a_model(model)))
}

/// "Not a model name: <model>.", the model cut at 64 bytes (13.2 rule 3).
fn not_a_model(model: &str) -> String {
    let mut end = model.len().min(64);
    while !model.is_char_boundary(end) {
        end -= 1;
    }
    format!("Not a model name: {}.", &model[..end])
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
    const ALPHABET: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(bytes.len().div_ceil(3) * 4);
    for chunk in bytes.chunks(3) {
        let group = (u32::from(chunk[0]) << 16) | (u32::from(*chunk.get(1).unwrap_or(&0)) << 8) | u32::from(*chunk.get(2).unwrap_or(&0));
        for (index, shift) in [18, 12, 6, 0].into_iter().enumerate() {
            if index <= chunk.len() {
                out.push(ALPHABET[(group >> shift) as usize & 63] as char);
            } else {
                out.push('=');
            }
        }
    }
    out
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
/// `versions` the decoder versions of the kinds of the chat
/// (CONTRACTS-5.md 4.4; their sum, CONTRACTS-14.md 3.4).
fn epoch_of_versions(versions: u32, cuts: u32) -> u32 {
    versions.wrapping_mul(65_536).wrapping_add(cuts % 65_536)
}

/// The epoch of a chat of one kind.
#[cfg(test)]
fn epoch_of_kind(kind: AgentKind, cuts: u32) -> u32 {
    epoch_of_versions(decoder_version(kind), cuts)
}

/// The epoch of a chat of `claude`, the form of part 3, for its test.
#[cfg(test)]
fn epoch_of(cuts: u32) -> u32 {
    epoch_of_kind(AgentKind::Claude, cuts)
}

/// The kind of an agent entry (CONTRACTS-5.md 3.1). `None` for
/// `UNSPECIFIED`, which the registry never holds.
fn kind_of_entry(agent: &pb::Agent) -> Option<AgentKind> {
    kind_of_pb(agent.kind())
}

/// The kind of a kind of the wire and of the store. `None` for
/// `UNSPECIFIED`.
fn kind_of_pb(kind: pb::AgentKind) -> Option<AgentKind> {
    match kind {
        pb::AgentKind::Claude => Some(AgentKind::Claude),
        pb::AgentKind::Codex => Some(AgentKind::Codex),
        pb::AgentKind::Acp => Some(AgentKind::Acp),
        pb::AgentKind::Unspecified => None,
    }
}

/// The kind of the wire and of the store of a kind (`chat_turn.agent_kind`).
fn pb_kind(kind: AgentKind) -> pb::AgentKind {
    match kind {
        AgentKind::Claude => pb::AgentKind::Claude,
        AgentKind::Codex => pb::AgentKind::Codex,
        AgentKind::Acp => pb::AgentKind::Acp,
    }
}

/// The family of an agent entry (CONTRACTS-4.md section 1): the kind
/// `claude` or `codex`, or the kind `acp` with the flavor `opencode`; none
/// for a plain ACP agent. The one rule of the engine: the hub, the panel and
/// the start of every process read the family of a chat from the entry of
/// its agent through it (`Engine::tool_facts`).
pub(crate) fn family_of(agent: &pb::Agent) -> Option<Family> {
    Family::of(kind_of_entry(agent)?.name(), &agent.flavor)
}

/// The kind of the agent of a chat, from the registry (`Store::agent`,
/// card E56). `None` when the registry has no entry with that ID: a
/// process of that chat does not start (CONTRACTS-5.md section 21 rule 2).
fn kind_of_agent(store: &Store, agent: &str) -> Result<Option<AgentKind>, EngineError> {
    Ok(store.agent(agent)?.as_ref().and_then(kind_of_entry))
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
fn provider_model(agent: &pb::Agent, model: &str) -> Option<String> {
    let provider = agent.model_provider.as_ref().filter(|_| model.is_empty())?;
    let first = provider.models.first()?;
    match kind_of_entry(agent) {
        Some(AgentKind::Acp) => Some(format!("{}/{first}", provider.provider)),
        _ => Some(first.clone()),
    }
}

/// The capabilities of a new chat of an entry: the column "from the start"
/// of CONTRACTS-5.md 3.6. A Codex entry with a model provider has no
/// account and no limits; after a handshake `take_capabilities` keeps the
/// answer of the agent.
fn first_capabilities(agent: &pb::Agent, kind: AgentKind) -> Vec<String> {
    let names: Vec<&str> = match kind {
        AgentKind::Claude => CLAUDE_CAPABILITIES.to_vec(),
        AgentKind::Codex if agent.model_provider.is_some() => vec!["images", "model_list", "effort"],
        AgentKind::Codex => vec!["images", "model_list", "effort", "account", "limits"],
        AgentKind::Acp => vec!["model_list"],
    };
    names.into_iter().map(String::from).collect()
}

impl State {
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
            next_agent: self.next_agent.clone(),
        }
    }

    /// The epoch of the `session:` stream (CONTRACTS-14.md 3.4): the sum of
    /// the decoder versions of the distinct kinds of the rows of
    /// `chat_turn` and of the agent of now.
    fn epoch(&self) -> u32 {
        let mut kinds = self.kinds.clone();
        kinds.insert(self.decoder.kind());
        let versions = kinds.into_iter().map(decoder_version).fold(0, u32::wrapping_add);
        epoch_of_versions(versions, self.row.cuts)
    }

    /// The chat has a note `agent` (CONTRACTS-14.md section 5 rule 2).
    fn changed(&self) -> bool {
        self.swap.note.is_some()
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
                    let mut start = channel.text.len() - OPEN_ITEM_TEXT_MAX_BYTES;
                    while !channel.text.is_char_boundary(start) {
                        start += 1;
                    }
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
        if st.published.as_ref().is_some_and(|old| listed(old) == listed(&now)) {
            return;
        }
        self.registry().publish(|snapshot| {
            match snapshot.chats.iter_mut().find(|old| old.chat_id == now.chat_id) {
                Some(old) => *old = now.clone(),
                None => snapshot.chats.push(now.clone()),
            }
            Some(Event::ChatUpserted(now.clone()))
        });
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

    /// What the rows of a turn need (CONTRACTS-14.md 3.5): the agent, the
    /// kind and the account of that turn; with no turn, of the chat now.
    fn fold_context(&self, st: &State, turn: Option<&Turn>, agent_version: &str) -> Result<FoldContext, EngineError> {
        let workspace = self.workspace(&st.row.workspace_id)?;
        let project = self.project(&workspace.project_id)?;
        let (agent, kind, account) = match turn {
            Some(turn) => (turn.agent.clone(), turn.kind, turn.account.clone()),
            None => (st.row.agent.clone(), st.decoder.kind(), st.row.account.clone()),
        };
        Ok(FoldContext {
            chat_id: st.row.chat_id.clone(),
            organization_id: project.organization_id,
            workspace_id: st.row.workspace_id.clone(),
            agent,
            kind,
            agent_version: agent_version.to_string(),
            account,
        })
    }

    /// Writes the usage rows of a list of stored events, of `turn` or of
    /// none.
    fn store_usage(&self, st: &State, turn: Option<&Turn>, agent_version: &str, events: &[pb::AgentEvent]) {
        let written = self
            .fold_context(st, turn, agent_version)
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
        let ts = now_ms();
        let mut head = match source {
            Source::Agent => serde_json::from_slice::<Head>(payload).unwrap_or_default(),
            _ => Head::default(),
        };
        let at = if !journaled(st.decoder.kind(), source, payload) {
            None
        } else {
            // The journal is blocking disk code.
            let at = tokio::task::block_in_place(|| st.journal.append(source, ts, payload)).map_err(journal_error)?;
            st.row.active_ms = ts;
            Some(at)
        };
        let events = st.decoder.push(source, ts, payload, at);
        let was_in_turn = st.turn.is_some();
        let (mut turn_completed, mut limit, mut failed) = (false, false, false);
        let mut builtins = None;
        let mut approval = false;
        let mut listed = false;
        let mut stored = Vec::new();
        for mut event in events {
            if event.raw_ref.is_none() {
                st.keep_open(&event);
                let _ = chat.events.send(event);
                continue;
            }
            st.row.last_seq += 1;
            event.seq = st.row.last_seq;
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
                    // the agent. Claude keeps its list of part 3.
                    if st.decoder.kind() != AgentKind::Claude {
                        self.take_capabilities(&chat.chat_id, st, &started.capabilities);
                    }
                }
                Some(EventBody::ApprovalRequested(requested)) => {
                    approval = true;
                    // The answer of Codex and of ACP needs the JSON `id` of
                    // the request of the agent (CONTRACTS-5.md 4.4 rule 4).
                    let request = match (st.decoder.kind(), source) {
                        (AgentKind::Claude, _) | (_, Source::Engine | Source::Sent) => Value::Null,
                        _ => serde_json::from_slice(payload).unwrap_or(Value::Null),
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
                    st.newest_turn = event.turn_id.clone();
                    st.turn = Some(Turn {
                        turn_id: event.turn_id.clone(),
                        version: st.agent_version.clone(),
                        interrupted: false,
                        agent: st.decoder.agent().to_string(),
                        kind: st.decoder.kind(),
                        account: st.row.account.clone(),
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
            self.store_usage(st, None, &st.agent_version, &stored);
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
        let now: Vec<String> = given
            .iter()
            .filter(|name| !(provider && matches!(name.as_str(), "account" | "limits")))
            .cloned()
            .collect();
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
        if let Err(error) = self.record(chat, st, Source::Engine, &note) {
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

    fn agent_spec(&self, st: &State, tools: &start::ToolStart, program: String) -> Result<Spec, EngineError> {
        let workspace = self.workspace(&st.row.workspace_id)?;
        // No process starts in a workspace that is archived, or on its way
        // there or back (CONTRACTS-6.md section 2): it has no folder.
        self.not_archived(&workspace)?;
        let project = self.project(&workspace.project_id)?;
        let login = self.login_of(&project.organization_id)?;
        let mut env = workspace_env(self.paths(), &project, &workspace, &login);
        env.push(("MCP_TOOL_TIMEOUT".to_string(), HUB_CALL_MAX.as_millis().to_string()));
        Ok(Spec {
            program: vec![program],
            cwd: workspace_folder(self.paths(), &project, &workspace),
            env,
            config_dir: config_dir(&self.inner.options.home, &st.row.account),
            model: st.row.model.clone(),
            effort: st.row.effort.clone(),
            system_append: start_instruction(&project, &workspace),
            mcp_config: hub::mcp_config(&hub_tool(), self.paths().root(), &st.row.chat_id),
            allowed_tools: hub::allowed_tools(),
            resume: st.row.native_session_id.clone(),
            disallowed_tools: tools.disallowed.clone(),
            agents_json: tools.agents_json.clone(),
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
        // CONTRACTS-14.md 2.2: every start of a process finishes a change of
        // agent that did not finish, so the old agent never runs under the
        // new decoder (2.5 rule 1). One that fails again starts nothing.
        if st.unfinished.is_some()
            && let Err(error) = self.finish_change(chat, st)
        {
            self.change_unfinished(chat, st, &error);
            return;
        }
        st.start_tokens += 1;
        let token = st.start_tokens;
        st.starting = Some((token, st.stops_seen));
        // `list_models` waits for this start's own end, not for the failure
        // of an older one (E61 second check, item 3).
        st.acp.failed = None;
        let (engine, chat) = (self.clone(), chat.clone());
        tokio::spawn(async move { engine.start_beside(chat, token).await });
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
        let begun = {
            let mut st = chat.state.lock().await;
            match self.start_holds(&chat, &st, token) {
                Ok(false) => return self.start_taken_back(&chat, &mut st, token),
                Ok(true) => self.entry_of(&mut st).map(|agent| (agent, st.row.account.clone())),
                Err(failed) => Err(failed),
            }
        };
        let prepared = match begun {
            Ok((agent, account)) => self
                .prepare_start(&chat, token, &agent, &account)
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
        let program = claude_program(self.paths()).map_err(|error| claude_failed(error, true))?;
        let spec = self.agent_spec(st, &tools, program).map_err(Failed::retry)?;
        self.claude_checked(&chat.workspace_id, &st.row.agent, Ok(below), false).await?;
        self.pause_point("claude:spawn").await;
        if !self.start_holds(chat, st, token)? {
            return Err(Failed::stopped());
        }
        self.take_slot(&chat.chat_id).map_err(Failed::retry)?;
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
            // Its place passed the check above: the end of each turn of the
            // workspace checks it again (5.10).
            run.config_checked = true;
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
        tokio::spawn(self.clone().listed_before_prompt(chat.clone(), generation, stops));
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
    ) -> std::pin::Pin<Box<dyn std::future::Future<Output = ()> + Send>> {
        Box::pin(async move {
            let listed = self.claude_below(&chat.workspace_id).await;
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
        let note = notes::process(process.pid(), &st.agent_version, resume, &st.row.account);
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
            config_checked: false,
            config_refused: false,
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
                Output::Line(line) => self.on_frame(&chat, &line).await,
                Output::TooLong => self.on_too_long(&chat, generation).await,
                Output::NotWritten => self.on_not_written(&chat, generation).await,
                Output::Exit { code, signal } => {
                    self.on_exit(&chat, generation, code, signal).await;
                    return;
                }
            }
        }
    }

    async fn on_frame(&self, chat: &Arc<Chat>, line: &[u8]) {
        let mut st = chat.state.lock().await;
        let recorded = match self.record(chat, &mut st, Source::Agent, line) {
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
                    self.begin_stop(chat, &mut st, "stopped");
                    self.publish_chat(&mut st);
                }
                return;
            }
        };
        let kind = st.decoder.kind();
        match kind {
            AgentKind::Claude => self.claude_frame(chat, &mut st, &recorded, line).await,
            AgentKind::Codex => self.codex_frame(chat, &mut st, &recorded, line).await,
            AgentKind::Acp => self.acp_frame(chat, &mut st, &recorded, line).await,
        }
        if recorded.turn_completed {
            // The first turn after a change of account at a limit.
            let came_from = st.came_from.take();
            let worked = st.turn_events.iter().any(|event| match &event.body {
                Some(EventBody::ItemCompleted(completed)) => {
                    completed.item.as_ref().is_some_and(|item| item.kind() != pb::ItemKind::UserMessage)
                }
                _ => false,
            });
            self.end_turn(chat, &mut st, true).await;
            match kind {
                AgentKind::Claude => {}
                AgentKind::Codex => self.codex_turn_ended(chat, &mut st, recorded.failed).await,
                AgentKind::Acp => self.acp_turn_ended(chat, &mut st, recorded.failed).await,
            }
            // The first of the three moments at which the queue goes on
            // (7.4). Not when this `result` came while the process is being
            // stopped: the owner, or the engine, ended this process. The
            // limit rule is for `claude` and for `codex` with no model
            // provider: never for `acp` and a model provider (12.4).
            if recorded.limit && self.limit_rule(&st) && !st.next_agent.is_empty() {
                // CONTRACTS-14.md 2.4: the owner chose another agent, so the
                // account does not change by itself. The chat waits, and the
                // change at the end of the process (`on_exit`) starts the
                // turn again on the new agent.
                self.wait_at_limit(chat, &mut st);
                self.begin_stop(chat, &mut st, "stopped");
            } else if recorded.limit && self.limit_rule(&st) {
                self.at_limit(chat, &mut st);
            } else if !st.next_agent.is_empty() {
                // 2.1 rule 6: the process of the turn stops at its end; the
                // change runs when it has ended, before the next prompt.
                if st.process.is_some() {
                    self.begin_stop(chat, &mut st, "stopped");
                    st.want_start = !st.queue.is_empty();
                }
            } else if let Some(old) = came_from.filter(|_| recorded.failed && !worked && st.next_account.is_none()) {
                // The new account did not answer (no login, for one): the
                // chat goes back to the account that it came from, where
                // its limit is known, and waits. That account is not tried
                // again by the engine.
                let failed = st.row.account.clone();
                st.limited.insert(failed.clone());
                st.next_account = Some((old, "limit"));
                st.gone_back = Some(failed);
                self.begin_stop(chat, &mut st, "stopped");
            } else if st.next_account.is_some() {
                // The change of account takes effect at the end of the turn
                // (CONTRACTS-6.md 9.1): the end of this process makes it.
                if st.process.is_some() {
                    self.begin_stop(chat, &mut st, "stopped");
                    st.want_start = !st.queue.is_empty();
                }
            } else if st.process.is_some() && st.run.as_ref().is_some_and(|run| run.config_refused) {
                // CONTRACTS-5.md 5.10: the place changed during this turn.
                self.begin_stop(chat, &mut st, "stopped");
            } else if self.wants_default_model(&st) || self.wants_new_session(&st) || self.wants_new_tools(&st) {
                self.begin_stop(chat, &mut st, "stopped");
                st.want_start = !st.queue.is_empty();
            } else {
                self.start_head(chat, &mut st, false).await;
            }
            // 5.10: whatever the branch above did (a limit with no other
            // account keeps the process), a process whose place failed the
            // check during this turn stops at its end.
            if st.process.is_some() && st.run.as_ref().is_some_and(|run| run.config_refused) {
                self.begin_stop(chat, &mut st, "stopped");
            }
        }
        // A partial frame changes nothing that the `host` stream holds.
        if recorded.at.is_some() {
            self.publish_chat(&mut st);
        }
    }

    /// The Claude conversation of one frame (CONTRACTS-3.md 6.2): the
    /// built-in tools of `init`, the hooks of the owner before the answer
    /// to `initialize`, and that answer.
    async fn claude_frame(&self, chat: &Arc<Chat>, st: &mut State, recorded: &Recorded, line: &[u8]) {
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
        if let Some(run) = st.run.as_mut().filter(|run| !run.ready) {
            run.last_line = Instant::now();
            note_hook(&mut run.hooks, line);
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
                self.set_slot(&chat.chat_id, Some(Instant::now()));
                self.start_head(chat, st, false).await;
            }
            // The decoder made the notice of the error, with the words of
            // the agent and no action; the notice of the engine after it
            // has `retry` (18.6, lead decision of E61 round 2). The start
            // failed. This is the reader task, which writes the note
            // `exit`: it must not wait for that note.
            Some(false) => {
                self.notice_with(chat, st, pb::NoticeLevel::Error, REFUSED_START, "retry", "");
                self.begin_stop(chat, st, "stopped");
            }
            None => {}
        }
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
        }
        self.end_turn(chat, &mut st, false).await;
        // A change of agent waits: the one start more of a Codex process
        // (5.8 rule 5) is for the agent that leaves.
        if !st.next_agent.is_empty() {
            st.codex.restart = false;
        }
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
        // CONTRACTS-14.md section 5 rule 2: after the note `exit` of the
        // process whose resume was refused.
        if std::mem::take(&mut st.refused) && st.next_agent.is_empty() && st.run.is_none() {
            st.want_start = self.session_refused(chat, &mut st).await;
        }
        // CONTRACTS-14.md 2.4: the change of agent runs last, after
        // `gone_back`, which writes the note `limit_wait`.
        if !st.next_agent.is_empty() && st.run.is_none() {
            let to = st.next_agent.clone();
            if self.change_agent(chat, &mut st, &to, None, None).await {
                st.want_start = true;
            }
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

    /// True when the tools of the live process changed (CONTRACTS-4.md
    /// 10.6): it is stopped when no turn runs, and the next one starts with
    /// the new command line.
    fn wants_new_tools(&self, st: &State) -> bool {
        st.process.is_some() && st.run.as_ref().is_some_and(|run| run.stale)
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
    /// the worktree after the engine. `pitwalld` calls it before the
    /// registry shuts down. It returns after `AGENTS_STOP_MAX` at the
    /// latest: a chat that is busy for longer must not hold the engine.
    pub async fn stop_agents(&self) {
        self.chats().stopping.store(true, Ordering::SeqCst);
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
        // In a planned stop nothing starts, and that is no notice.
        if st.turn.is_some() || self.chats_stopping() {
            return;
        }
        // The prompt of the engine after a limit goes first. Without it the
        // queue of a chat in `LIMIT_WAIT` waits for the owner's choice
        // (CONTRACTS-6.md 9.2).
        if st.again.is_none() && !st.again_accepted() && (st.queue.is_empty() || st.limit_wait().is_some()) {
            return;
        }
        match (&st.run, st.process.is_some()) {
            (None, _) if !asked => {}
            // A start beside the lock runs: it gives the head when it is ready.
            (None, _) if self.start_runs(chat, st) => {}
            // Every kind starts beside the lock: Codex and ACP run their
            // side commands there, Claude Code its listings (card E66c).
            (None, _) => self.begin_start(chat, st),
            // The head waits for a process with the default model, or with
            // no session of before.
            (Some(run), true) if run.ready && (self.wants_default_model(st) || self.wants_new_session(st) || self.wants_new_tools(st)) => {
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
                if claude && !self.claude_config_holds(chat, st, listed).await {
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
            let folder = self
                .workspace(&chat.workspace_id)
                .and_then(|workspace| Ok(workspace_folder(self.paths(), &self.project(&workspace.project_id)?, &workspace)));
            let mut pictures = HashMap::new();
            match folder {
                Ok(folder) => {
                    for path in paths {
                        match read_picture(&folder, &path).await {
                            Ok(Some(picture)) => {
                                pictures.insert(path, picture);
                            }
                            Ok(None) => tracing::info!(%path, "an attached picture is above the limit: the agent gets its path"),
                            // The agent still gets the path, and says what it finds there.
                            Err(error) => tracing::warn!(%error, %path, "an attached picture could not be read"),
                        }
                    }
                }
                Err(error) => tracing::warn!(%error, chat = %chat.chat_id, "the folder of the pictures of a prompt"),
            }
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
    /// engine makes after a limit.
    fn accept(&self, chat: &Chat, st: &mut State, prompt_id: &str, blocks: &[pb::PromptBlock], first: bool) -> Result<(), EngineError> {
        let recorded = self.record(chat, st, Source::Engine, &notes::prompt(prompt_id, blocks))?;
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
            if let Err(error) = self.accept(chat, st, &again.prompt_id, &again.blocks, true) {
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
        self.checkpoint_note(chat, st, pb::CheckpointKind::BeforePrompt, &turn_id).await;
        // The row of the turn holds the state before its note (section 9 rule 1).
        let decoder_state = st.decoder.state();
        let first_seq = st.row.last_seq + 1;
        let recorded = self.record(chat, st, Source::Engine, &notes::turn(&turn_id, &head.prompt_id, &blocks))?;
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
        // CONTRACTS-14.md 3.3 rule 1: the row with its agent and its kind.
        let agent = st.decoder.agent().to_string();
        self.store(|s| {
            s.insert_chat_turn_of(&row, &agent, pb_kind(kind))?;
            s.set_chat_prompt_state(&chat.chat_id, &head.prompt_id, pb::PromptState::Delivered)
        })?;
        st.kinds.insert(kind);
        st.turn_no = row.turn_no;
        st.queue.remove(0);
        st.again_id = None;
        let pictures = match st.loaded.take() {
            Some((prompt_id, pictures)) if prompt_id == head.prompt_id => pictures,
            _ => HashMap::new(),
        };
        // 4.4 rules 2 to 5: the handoff of the newest note `agent` is the
        // first text block of the line of this turn, and of the line only.
        let blocks = match self.handoff_block(chat, st, &blocks, at) {
            Some(handoff) => std::iter::once(handoff).chain(blocks).collect(),
            None => blocks,
        };
        match kind {
            AgentKind::Claude => {
                let (line, journaled) = user_frame(&blocks, &pictures);
                self.send_line(chat, st, &line, journaled.as_deref()).await
            }
            AgentKind::Codex => self.codex_prompt(chat, st, &blocks).await,
            AgentKind::Acp => self.acp_prompt(chat, st, &blocks, &pictures).await,
        }
    }

    /// A turn ended: by the `result` of the agent, or by the end of its
    /// process (section 6.4, step 5). Does nothing when none was open.
    async fn end_turn(&self, chat: &Arc<Chat>, st: &mut State, by_result: bool) {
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
        let Some(turn) = st.turn.take() else { return };
        let events = std::mem::take(&mut st.turn_events);
        self.store_usage(st, Some(&turn), &turn.version, &events);
        chat.in_turn.store(false, Ordering::SeqCst);
        if st.process.is_some() {
            self.set_slot(&chat.chat_id, Some(Instant::now()));
        }
    }

    // ----------------------------------------------------------- commands

    pub(crate) async fn create_chat(&self, create: pb::CreateChat) -> Result<pb::Chat, EngineError> {
        self.create_chat_in(create, "", String::new()).await
    }

    /// `create_chat`, with the parent of a nested chat (`run_agent`, empty
    /// for a chat of the owner) and its first title.
    async fn create_chat_in(&self, create: pb::CreateChat, parent_chat_id: &str, title: String) -> Result<pb::Chat, EngineError> {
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
        let account = self.account_of_new_chat(&workspace.workspace_id, &agent, kind, &create.account)?;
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
        self.store(|s| {
            s.insert_chat_with(&row, parent_chat_id, &capabilities)?;
            // CONTRACTS-14.md section 1: the agent of its first stretch.
            s.set_first_agent(&row.chat_id, &row.agent)
        })?;
        let mut state = State::new(row, journal, kind);
        state.capabilities = capabilities;
        state.parent_chat_id = parent_chat_id.to_string();
        state.model_provider = agent.model_provider.is_some();
        let chat = self.add_chat(state)?;
        let mut st = chat.state.lock().await;
        self.publish_chat(&mut st);
        Ok(st.chat())
    }

    /// The account of a new chat (13.1, CONTRACTS-3.md 3.2, CONTRACTS-6.md
    /// 9.1): for `claude` and `codex`, empty is the organization's first
    /// account of that kind, else `a`; `a` or the name of an account of the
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
            "" => Ok(accounts.first().cloned().unwrap_or_else(|| "a".to_string())),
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
        if kind == AgentKind::Acp {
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
        let home = &self.inner.options.home;
        let folder = match kind {
            AgentKind::Claude => Some(accounts::config_folder(home, account)),
            _ => accounts::account_folder(home, kind.name(), account),
        };
        if !folder.is_some_and(|folder| folder.is_dir()) {
            return Err(failed(
                ErrorCode::FailedPrecondition,
                format!("account {account} is not logged in on this host"),
            ));
        }
        Ok(())
    }

    pub(crate) async fn update_chat(&self, update: pb::UpdateChat) -> Result<pb::Chat, EngineError> {
        let chat = self.chat(&update.chat_id)?;
        // CONTRACTS-14.md 2.1 rules 2 to 4, in this order.
        if let Some(agent) = &update.agent {
            if self.store(|s| s.agent(agent))?.is_none() {
                return Err(EngineError::not_found(format!("No agent {agent}.")));
            }
            if !self.store(|s| s.parent_chat_id(&chat.chat_id))?.is_empty() {
                return Err(failed(ErrorCode::FailedPrecondition, "A nested chat keeps its agent."));
            }
            if update.account.is_some() || update.new_session == Some(true) {
                return Err(EngineError::invalid(AGENT_FIRST));
            }
        }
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
        if update.account.is_some() && !st.next_agent.is_empty() {
            return Err(failed(ErrorCode::FailedPrecondition, AGENT_FIRST));
        }
        if let Some(agent) = update.agent {
            // A change that did not finish is finished first: the agent of
            // the chat is then the one that its journal says.
            if st.run.is_none() && st.unfinished.is_some() {
                self.finish_change(&chat, &mut st)?;
            }
            if agent != st.row.agent {
                return self.update_agent(&chat, st, agent, update.title, update.model, update.effort).await;
            }
            // 2.1 rule 5: a change that waited is called off.
            if !st.next_agent.is_empty() {
                st.next_agent.clear();
                self.store(|s| s.set_next_agent(&chat.chat_id, ""))?;
            }
        }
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
                    let folder = workspace_folder(self.paths(), &self.project(&workspace.project_id)?, &workspace);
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
        let chat = self.chat(&send.chat_id)?;
        self.not_archived(&self.workspace(&chat.workspace_id)?)?;
        if !is_valid_id(&send.prompt_id) {
            return Err(EngineError::invalid("the ID of a prompt is a UUID of version 4"));
        }
        let mut st = chat.state.lock().await;
        // A repeat changes nothing and answers with the state of now (7.3 rule 1).
        if let Some(row) = self.store(|s| s.chat_prompt(&chat.chat_id, &send.prompt_id))? {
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
        self.check_blocks(&chat.workspace_id, &send.blocks)?;
        if st.queue.len() >= PROMPT_QUEUE_MAX {
            return Err(failed(
                ErrorCode::LimitExceeded,
                format!("at most {PROMPT_QUEUE_MAX} prompts of a chat wait"),
            ));
        }
        self.accept(&chat, &mut st, &send.prompt_id, &send.blocks, false)?;
        if st.row.title.is_empty() && st.turn_no == 0 && st.queue.len() == 1 {
            st.row.title = title_of(&send.blocks);
        }
        self.save_row(&st);
        self.publish_chat(&mut st);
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
        Ok(pb::PromptStatus {
            prompt_id: send.prompt_id,
            state: pb::PromptState::Accepted as i32,
            turn_id: String::new(),
        })
    }

    /// Takes one accepted prompt out of the queue: the note, then the row.
    fn cancel_queued(&self, chat: &Chat, st: &mut State, prompt_id: &str) -> Result<(), EngineError> {
        self.record(chat, st, Source::Engine, &notes::cancel(prompt_id))?;
        self.store(|s| s.set_chat_prompt_state(&chat.chat_id, prompt_id, pb::PromptState::Cancelled))?;
        st.queue.retain(|queued| queued.row.prompt_id != prompt_id);
        Ok(())
    }

    pub(crate) async fn cancel_prompt(&self, cancel: pb::CancelPrompt) -> Result<(), EngineError> {
        let chat = self.chat(&cancel.chat_id)?;
        let mut st = chat.state.lock().await;
        let row = self
            .store(|s| s.chat_prompt(&chat.chat_id, &cancel.prompt_id))?
            .ok_or_else(|| EngineError::not_found(format!("no prompt {}", cancel.prompt_id)))?;
        match row.state {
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

    pub(crate) async fn interrupt_chat(&self, interrupt: pb::InterruptChat) -> Result<(), EngineError> {
        let chat = self.chat(&interrupt.chat_id)?;
        let mut st = chat.state.lock().await;
        if interrupt.cancel_queued {
            let queued: Vec<String> = st.queue.iter().map(|queued| queued.row.prompt_id.clone()).collect();
            for prompt_id in queued {
                self.cancel_queued(&chat, &mut st, &prompt_id)?;
            }
            // The prompt that the engine would start after a limit waits
            // before the queue: it goes with it.
            st.again = None;
            st.again_id = None;
        }
        let open = st.turn.as_ref().filter(|turn| !turn.interrupted).map(|turn| turn.turn_id.clone());
        if let Some(turn_id) = open
            && st.process.is_some()
        {
            self.interrupt_line(&chat, &mut st).await?;
            if let Some(turn) = st.turn.as_mut() {
                turn.interrupted = true;
            }
            tokio::spawn(self.clone().interrupt_timer(chat.clone(), turn_id));
        }
        // Every call of the chat that waits ends (CONTRACTS-4.md 5.3).
        self.inner.hub_calls.end_chat(&chat.chat_id);
        self.publish_chat(&mut st);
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
        // A question of the engine writes no line to the agent: it is told
        // apart before anything is written (CONTRACTS-4.md 9 rule 3).
        if answer.request_id.starts_with("hub-") {
            return hub_approval::answer_engine_question(self, &answer).await;
        }
        let chat = self.chat(&answer.chat_id)?;
        let decision = pb::ApprovalOption::try_from(answer.decision).unwrap_or(pb::ApprovalOption::Unspecified);
        let mut st = chat.state.lock().await;
        let kind = st.decoder.kind();
        let offered = match kind {
            AgentKind::Claude => matches!(decision, pb::ApprovalOption::AllowOnce | pb::ApprovalOption::Deny),
            AgentKind::Codex => matches!(
                decision,
                pb::ApprovalOption::AllowOnce | pb::ApprovalOption::Deny | pb::ApprovalOption::DenyAndStop
            ),
            AgentKind::Acp => matches!(
                decision,
                pb::ApprovalOption::AllowOnce | pb::ApprovalOption::AllowSession | pb::ApprovalOption::Deny
            ),
        };
        if kind != AgentKind::Acp && !answer.choice_id.is_empty() {
            return Err(EngineError::invalid(
                "an approval of this agent has no choices: answer with the decision",
            ));
        }
        if answer.choice_id.is_empty() && !offered {
            return Err(EngineError::invalid(match kind {
                AgentKind::Claude => "an approval is answered with ALLOW_ONCE or DENY",
                AgentKind::Codex => "an approval of Codex is answered with ALLOW_ONCE, DENY or DENY_AND_STOP",
                AgentKind::Acp => "an approval of an ACP agent is answered with a choice, or ALLOW_ONCE, ALLOW_SESSION or DENY",
            }));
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
                return Ok(());
            }
        }
        // Not pending: another device was first, or the request is over.
        let Some(index) = st.pending.iter().position(|pending| pending.request_id == answer.request_id) else {
            return Ok(());
        };
        let (input, request) = (st.pending[index].input.clone(), st.pending[index].request.clone());
        let message = match st.capabilities.iter().any(|name| name == "deny_message") {
            true => answer.message.as_str(),
            false => "",
        };
        match kind {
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
                self.record(&chat, &mut st, Source::Engine, &approval_note(&answer.request_id, outcome, ""))?;
                self.send_line(&chat, &mut st, line.to_string().as_bytes(), None).await?;
            }
            AgentKind::Codex => {
                let outcome = match decision {
                    pb::ApprovalOption::AllowOnce => pb::ApprovalOutcome::AllowOnce,
                    pb::ApprovalOption::DenyAndStop => pb::ApprovalOutcome::DenyAndStop,
                    _ => pb::ApprovalOutcome::Deny,
                };
                let line = codex::codex_answer_line(&request, decision)?;
                self.record(&chat, &mut st, Source::Engine, &approval_note(&answer.request_id, outcome, ""))?;
                self.codex_answer(&chat, &mut st, &line).await?;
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
                self.record(&chat, &mut st, Source::Engine, &approval_note(&answer.request_id, outcome, &choice))?;
                self.acp_answer(&chat, &mut st, &request, option.as_deref()).await?;
            }
        }
        self.publish_chat(&mut st);
        Ok(())
    }

    pub(crate) async fn stop_chat(&self, chat_id: &str) -> Result<(), EngineError> {
        let chat = self.chat(chat_id)?;
        // Before the lock: a start that holds it, or that runs beside it,
        // starts nothing after this.
        let stop = chat.stops.fetch_add(1, Ordering::SeqCst) + 1;
        let mut st = chat.state.lock().await;
        let side = self.owner_stop(&chat, &mut st, stop);
        self.publish_chat(&mut st);
        tokio::join!(self.stop_process(&chat, st, "stopped"), self.end_side(&chat, side));
        Ok(())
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
        st.stops_seen = st.stops_seen.max(stop);
        st.want_start = false;
        st.codex.restart = false;
        st.acp.models_only = false;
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
        // CONTRACTS-14.md 2.2: the button of a change that did not finish
        // finishes it, also with no prompt to start.
        if st.unfinished.is_some()
            && let Err(error) = self.finish_change(&chat, &mut st)
        {
            self.change_unfinished(&chat, &mut st, &error);
            return Ok(());
        }
        // The owner asks again: a server that started against the rule
        // gets its one more start again (CONTRACTS-5.md 5.8 rule 5).
        st.codex.server_stops = 0;
        // A chat in `LIMIT_WAIT`: the turn that ended at the limit starts
        // again, as the automatic change of account starts it
        // (CONTRACTS-6.md 9.2), under the account that the chat has now.
        if st.limit_wait().is_some() && st.turn.is_none() && st.again.is_none() && !st.again_accepted() {
            st.again = Some(self.again_of(&chat, &st));
            self.probe_limits(&st.row.agent, &st.row.account, "turn_start", &chat.chat_id, "");
        }
        self.start_head(&chat, &mut st, true).await;
        self.publish_chat(&mut st);
        Ok(())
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
        let stops: Vec<_> = self
            .all_chats()
            .into_iter()
            .filter(|chat| chat.workspace_id == workspace_id)
            .map(|chat| {
                let engine = self.clone();
                let stop = chat.stops.fetch_add(1, Ordering::SeqCst) + 1;
                tokio::spawn(async move {
                    let mut st = chat.state.lock().await;
                    let side = engine.owner_stop(&chat, &mut st, stop);
                    let open = st.turn.as_ref().is_some_and(|turn| !turn.interrupted);
                    if open && st.process.is_some() {
                        // The stop below ends the turn in any case.
                        if let Err(error) = engine.interrupt_line(&chat, &mut st).await {
                            tracing::warn!(%error, chat = %chat.chat_id, "the interrupt line of an archive could not be written");
                        }
                        if let Some(turn) = st.turn.as_mut() {
                            turn.interrupted = true;
                        }
                    }
                    engine.publish_chat(&mut st);
                    tokio::join!(engine.stop_process(&chat, st, "stopped"), engine.end_side(&chat, side));
                })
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
        let blocks = match st.decoder.limit_turn() {
            Some(limit) if !limit.worked => tokio::task::block_in_place(|| {
                let turn = self
                    .store(|s| s.newest_chat_turn(&chat.chat_id))?
                    .filter(|turn| turn.turn_id == limit.turn_id);
                match turn {
                    Some(turn) => read::blocks_at(
                        &chat.dir,
                        RecordRef {
                            segment: turn.segment,
                            offset: turn.offset,
                        },
                    ),
                    None => Ok(Vec::new()),
                }
            })
            .unwrap_or_else(|error| {
                tracing::error!(%error, chat = %chat.chat_id, "the prompt of the turn that ended at a limit could not be read");
                Vec::new()
            }),
            _ => Vec::new(),
        };
        Again {
            prompt_id: new_id(),
            // With no block to send again, the transcript has the prompt.
            blocks: match blocks.is_empty() {
                true => vec![pb::PromptBlock {
                    block: Some(Block::Text(CONTINUE.to_string())),
                }],
                false => blocks,
            },
        }
    }

    /// The limit rule of CONTRACTS-6.md 9.2 holds for the chat: its kind is
    /// `claude`, or `codex` with no model provider (CONTRACTS-5.md 12.4).
    fn limit_rule(&self, st: &State) -> bool {
        match st.decoder.kind() {
            AgentKind::Claude => true,
            AgentKind::Codex => !st.model_provider,
            AgentKind::Acp => false,
        }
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

    /// Writes the note `limit_wait` for the account of now: the chat is in
    /// `LIMIT_WAIT`, with the earliest reset of a full window of that
    /// account, or 0 when its samples name none.
    fn wait_at_limit(&self, chat: &Chat, st: &mut State) {
        let resets_at_ms = accounts::earliest_reset(&self.fresh_limits(st.decoder.kind(), &st.row.account));
        if let Err(error) = self.record(chat, st, Source::Engine, &notes::limit_wait(resets_at_ms)) {
            tracing::error!(%error, chat = %chat.chat_id, "the note of a wait at a limit could not be written");
        }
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
        if st.again.take().is_some() && st.limit_wait().is_none() {
            self.wait_at_limit(chat, st);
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
        st.row.account = to;
        self.save_row(st);
        // A chat that waits shows the reset of the account that it has now.
        if st.limit_wait().is_some() {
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
        // A text with no path of the host (CONTRACTS-3.md 5.6).
        let warning = match copied {
            Ok(accounts::Copied::Done | accounts::Copied::Same) => None,
            Ok(accounts::Copied::Missing) => Some(format!(
                "Account {from} has no transcript of this session. The agent may not find the conversation."
            )),
            Err(error) => {
                tracing::error!(%error, chat = %chat.chat_id, "the transcript of a chat could not be copied to its new account");
                Some(format!(
                    "The transcript of this session could not be copied to account {to}. \
                     The agent may not find the conversation. The log of the engine has the cause."
                ))
            }
        };
        if let Some(text) = warning {
            self.notice(chat, st, pb::NoticeLevel::Warning, &text);
        }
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
        let warning = match copied {
            Ok(accounts::Copied::Done | accounts::Copied::Same) => None,
            Ok(accounts::Copied::Missing) => Some(format!(
                "Account {from} has no session file of this chat. {name} may not find the conversation."
            )),
            Err(error) => {
                tracing::error!(%error, chat = %chat.chat_id, "the session file of a Codex chat could not be copied to its new account");
                Some(not_copied(&name))
            }
        };
        if let Some(text) = warning {
            self.notice(chat, st, pb::NoticeLevel::Warning, &text);
        }
    }
}

/// The values of an agent that comes into a chat (CONTRACTS-14.md 2.3).
struct Values {
    account: String,
    model: String,
    effort: String,
    native_session_id: String,
    /// Of its row of `chat_session`: the newest turn of the chat when it
    /// left. Empty: none, or no row.
    last_turn_id: String,
    /// Of that row: the account that its session is under. Empty: no row.
    session_account: String,
}

/// Step 1 of a change of agent (CONTRACTS-14.md 2.2): what it reads before
/// it writes anything of the chat.
struct Change {
    entry: pb::Agent,
    kind: AgentKind,
    values: Values,
    /// The count of turns of the handoff, and its file relative to the
    /// folder of the workspace (empty: none, or not written).
    turns: u32,
    file: String,
    /// Why the file could not be written (4.4 rule 1).
    file_failed: Option<String>,
    /// The prompt of a chat in `LIMIT_WAIT` (step 3).
    again: Option<Again>,
}

/// A text of a failure for a notice: with no full stop at its end, since
/// the notice puts its own after it.
fn cause_of(error: &EngineError) -> &str {
    error.message.trim_end_matches('.')
}

/// The handoff file of CONTRACTS-14.md 4.4 rule 1, `file` relative to the
/// workspace `folder` (`.context/handoff/<name>`): never through a link.
/// Every step after the open of the workspace folder goes by a folder
/// descriptor, so no path is resolved again after a check: `.context` and
/// `.context/handoff` are opened with `O_DIRECTORY | O_NOFOLLOW` (a link or
/// a file there is refused; one that is missing is made with mode 0700 and
/// opened again the same way); the text goes into a new file beside the
/// target, made in that folder with `O_CREAT | O_EXCL | O_NOFOLLOW` and mode
/// 0600, which is then renamed over the target in that same folder. The
/// error is a text with no path of the host. Blocking.
fn write_handoff(folder: &std::path::Path, file: &str, text: &str) -> Result<(), String> {
    use rustix::fs::{AtFlags, CWD, FileType, Mode, OFlags, mkdirat, openat, renameat, statat, unlinkat};
    use rustix::io::Errno;
    use std::io::Write;
    let in_folder = OFlags::RDONLY | OFlags::DIRECTORY | OFlags::CLOEXEC;
    let workspace =
        openat(CWD, folder, in_folder, Mode::empty()).map_err(|error| format!("the workspace folder cannot be opened: {error}"))?;
    // A folder below, never a link: what is there is told apart for the text only.
    let below = |parent: &rustix::fd::OwnedFd, name: &str, label: &str| -> Result<rustix::fd::OwnedFd, String> {
        let open = || openat(parent, name, in_folder | OFlags::NOFOLLOW, Mode::empty());
        let refused = |error: Errno| match statat(parent, name, AtFlags::SYMLINK_NOFOLLOW) {
            Ok(stat) if FileType::from_raw_mode(stat.st_mode) == FileType::Symlink => format!("{label} is a link"),
            Ok(stat) if FileType::from_raw_mode(stat.st_mode) != FileType::Directory => format!("{label} is not a folder"),
            _ => format!("{label} cannot be opened: {error}"),
        };
        match open() {
            Ok(opened) => Ok(opened),
            Err(Errno::NOENT) => {
                match mkdirat(parent, name, Mode::from_raw_mode(0o700)) {
                    Ok(()) | Err(Errno::EXIST) => {}
                    Err(error) => return Err(format!("{label} could not be made: {error}")),
                }
                open().map_err(refused)
            }
            Err(error) => Err(refused(error)),
        }
    };
    let context = below(&workspace, ".context", ".context")?;
    let handoff = below(&context, "handoff", ".context/handoff")?;
    let name = std::path::Path::new(file)
        .file_name()
        .map(|name| name.to_string_lossy().into_owned())
        .ok_or_else(|| "the handoff file has no name".to_string())?;
    let beside = format!(".{name}.{}", new_id());
    let flags = OFlags::WRONLY | OFlags::CREATE | OFlags::EXCL | OFlags::NOFOLLOW | OFlags::CLOEXEC;
    let written = openat(&handoff, beside.as_str(), flags, Mode::from_raw_mode(0o600))
        .map_err(std::io::Error::from)
        .and_then(|made| {
            let mut out = std::fs::File::from(made);
            out.write_all(text.as_bytes())?;
            out.sync_all()
        })
        .and_then(|()| renameat(&handoff, beside.as_str(), &handoff, name.as_str()).map_err(std::io::Error::from));
    if let Err(error) = written {
        match unlinkat(&handoff, beside.as_str(), AtFlags::empty()) {
            Ok(()) | Err(Errno::NOENT) => {}
            Err(left) => tracing::warn!(error = %left, "a part of a handoff file could not be removed"),
        }
        return Err(error.to_string());
    }
    Ok(())
}

impl Engine {
    /// `update_chat` with `agent` (CONTRACTS-14.md 2.1 rule 6), for an
    /// agent other than the one of the chat: a change of account that waits
    /// is dropped. With no process the change of 2.2 runs now, after a start
    /// beside the lock is taken back (as `owner_stop` does); with a process
    /// `next_agent` is set and stored, a `model` and an `effort` go into
    /// the row of `chat_session` of the agent, and the process stops now
    /// when no turn runs, else at the end of its turn (`on_frame`); the
    /// change runs when it has ended (`on_exit`).
    async fn update_agent(
        &self,
        chat: &Arc<Chat>,
        mut st: MutexGuard<'_, State>,
        agent: String,
        title: Option<String>,
        model: Option<String>,
        effort: Option<String>,
    ) -> Result<pb::Chat, EngineError> {
        if let Some(title) = title {
            st.row.title = title;
        }
        st.next_account = None;
        if st.run.is_none() {
            if st.starting.is_some() {
                let stop = chat.stops.fetch_add(1, Ordering::SeqCst) + 1;
                let side = self.owner_stop(chat, &mut st, stop);
                self.end_side(chat, side).await;
            }
            self.save_row(&st);
            if self.change_agent(chat, &mut st, &agent, model, effort).await {
                self.start_head(chat, &mut st, true).await;
            }
            self.publish_chat(&mut st);
            return Ok(st.chat());
        }
        self.store(|s| {
            s.update_chat(&st.row)?;
            s.set_next_agent(&chat.chat_id, &agent)
        })?;
        st.next_agent = agent.clone();
        if model.is_some() || effort.is_some() {
            // So the pick holds across a restart; 2.3 reads it.
            let kept = self
                .store(|s| s.chat_sessions(&chat.chat_id))?
                .into_iter()
                .find(|row| row.agent == agent);
            let mut row = kept.unwrap_or_else(|| ChatSessionRow {
                chat_id: chat.chat_id.clone(),
                agent: agent.clone(),
                ..ChatSessionRow::default()
            });
            if let Some(model) = model {
                row.model = model;
            }
            if let Some(effort) = effort {
                row.effort = effort;
            }
            self.store(|s| s.put_chat_session(&row))?;
        }
        if st.turn.is_none() {
            // A process that starts for a prompt, or whose head waits for
            // its pictures: the new agent takes that prompt.
            let starting = st.process.is_some() && st.run.as_ref().is_some_and(|run| !run.ready);
            let waited = starting || st.loading;
            self.begin_stop(chat, &mut st, "stopped");
            st.want_start |= waited && (st.again.is_some() || !st.queue.is_empty());
        }
        self.publish_chat(&mut st);
        Ok(st.chat())
    }

    /// The change of the agent of a chat with no process to `to`
    /// (CONTRACTS-14.md 2.2 steps 1 to 6, in that order), with the model and
    /// the effort of the command (2.1 rule 4) in the place of those of 2.3.
    /// True when step 6 starts the turn of step 3 at once: the caller
    /// starts the head of the queue. A failure is a notice in the chat: one
    /// before step 2 leaves the chat on its old agent and clears
    /// `next_agent`; one at step 3 or 4 leaves the change to the next start.
    async fn change_agent(&self, chat: &Arc<Chat>, st: &mut State, to: &str, model: Option<String>, effort: Option<String>) -> bool {
        // The note of a change that did not finish is the newest: it is
        // finished first, so the new note comes from the agent of now.
        if st.unfinished.is_some()
            && let Err(error) = self.finish_change(chat, st)
        {
            self.change_refused(chat, st, &error);
            return false;
        }
        self.pause_point("agent:change").await;
        // 1. Read and write nothing of the chat yet.
        let change = match self.prepare_change(chat, st, to, model, effort) {
            Ok(change) => change,
            Err(error) => {
                self.change_refused(chat, st, &error);
                return false;
            }
        };
        if let Some(cause) = &change.file_failed {
            let text = format!("The handoff file could not be written: {}.", cause.trim_end_matches('.'));
            self.notice(chat, st, pb::NoticeLevel::Warning, &text);
        }
        // 2. The note: from here the journal says the new agent.
        let note = AgentNote {
            from: st.row.agent.clone(),
            from_kind: st.decoder.kind().name().to_string(),
            to: to.to_string(),
            kind: change.kind.name().to_string(),
            name: change.entry.name.clone(),
            model: change.values.model.clone(),
            resume: !change.values.native_session_id.is_empty(),
            turns: change.turns,
            handoff: change.file.clone(),
            processes: st.decoder.processes(),
        };
        let at = match self
            .record(chat, st, Source::Engine, &notes::agent(&note))
            .map(|recorded| recorded.at)
        {
            Ok(Some(at)) => at,
            Ok(None) => {
                let error = EngineError::internal("the note of the change", "it has no place");
                self.change_unfinished(chat, st, &error);
                st.unfinished = Some(note);
                return false;
            }
            Err(error) => {
                self.change_refused(chat, st, &error);
                return false;
            }
        };
        st.swap = Swap {
            due: note.turns > 0,
            note: Some((at, note.clone())),
            whole: false,
        };
        self.pause_point("agent:again").await;
        // 3. The wait at a limit lived in the old decoder: it goes on as
        // the prompt at the head of the queue.
        let mut again_id = st.again_accepted().then(|| st.again_id.clone()).flatten();
        if let Some(again) = change.again {
            if let Err(error) = self.accept(chat, st, &again.prompt_id, &again.blocks, true) {
                st.unfinished = Some(note);
                self.change_unfinished(chat, st, &error);
                return false;
            }
            again_id = Some(again.prompt_id);
        }
        self.pause_point("agent:rows").await;
        // 4 and 5.
        st.unfinished = Some(note);
        if let Err(error) = self.finish_with(chat, st, &change.entry, change.kind, change.values) {
            self.change_unfinished(chat, st, &error);
            return false;
        }
        st.again_id = again_id.clone();
        // 6. The turn of step 3 starts at once. Else the queue goes on as
        // it would: `want_start` stays as the end of the turn left it.
        again_id.is_some()
    }

    /// Step 1 of 2.2: the entry and the values of the new agent (2.3, with
    /// the command's model and effort), the range and the text of its
    /// handoff (4.1, its file written now by 4.4 rule 1), and for a chat in
    /// `LIMIT_WAIT` the prompt that `retry_chat` would start there.
    fn prepare_change(
        &self,
        chat: &Chat,
        st: &State,
        to: &str,
        model: Option<String>,
        effort: Option<String>,
    ) -> Result<Change, EngineError> {
        let entry = self
            .store(|s| s.agent(to))?
            .ok_or_else(|| EngineError::not_found(format!("No agent {to}.")))?;
        let kind = kind_of_entry(&entry).ok_or_else(|| EngineError::internal("the registry", "an entry has no kind"))?;
        let mut values = self.values_of(chat, &entry, kind)?;
        if let Some(model) = model {
            values.model = provider_model(&entry, &model).unwrap_or(model);
        }
        if let Some(effort) = effort {
            values.effort = effort;
        }
        let returning = !values.native_session_id.is_empty();
        let count = tokio::task::block_in_place(|| read::agent_notes(&chat.dir))?.len() + 1;
        let file = format!(".context/handoff/{}-{count}.md", chat.chat_id);
        let after = if returning { values.last_turn_id.clone() } else { String::new() };
        let handoff = self.read_handoff(chat, st, returning, &after, None, &file)?;
        // The prompt that `retry_chat` would start: the one that the
        // automatic change of account made at the limit (CONTRACTS-6.md 9.2)
        // and that is not accepted yet, whose change of account the pick
        // dropped (2.1 rule 6); else, for a chat that waits, a new one.
        let again = match &st.again {
            Some(pending) => Some(Again {
                prompt_id: pending.prompt_id.clone(),
                blocks: pending.blocks.clone(),
            }),
            None => (st.limit_wait().is_some() && !st.again_accepted()).then(|| self.again_of(chat, st)),
        };
        let (file, file_failed) = match handoff.turns {
            0 => (String::new(), None),
            _ => match self.handoff_file(chat, &file, &handoff.file_text) {
                Ok(()) => (file, None),
                Err(cause) => {
                    tracing::warn!(chat = %chat.chat_id, %cause, "the handoff file could not be written");
                    (String::new(), Some(cause))
                }
            },
        };
        Ok(Change {
            entry,
            kind,
            values,
            turns: handoff.turns,
            file,
            file_failed,
            again,
        })
    }

    /// The values of an agent that comes into a chat (CONTRACTS-14.md 2.3).
    /// With a row of `chat_session` (it was in this chat before, or a pick
    /// waited): its session; its model and effort when not empty; its
    /// account when that is still an account of the organization for its
    /// kind. Else, and for what the row does not give: the account of a new
    /// chat (CONTRACTS-5.md 13.1), the model and the effort of the newest
    /// other chat of the workspace with this agent (an entry with a model
    /// provider: its first model when that gives none), no session.
    fn values_of(&self, chat: &Chat, entry: &pb::Agent, kind: AgentKind) -> Result<Values, EngineError> {
        let (sessions, chats) = self.store(|s| Ok((s.chat_sessions(&chat.chat_id)?, s.chats_of(&chat.workspace_id)?)))?;
        let newest = chats
            .into_iter()
            .filter(|other| other.chat_id != chat.chat_id && other.agent == entry.agent_id)
            .max_by_key(|other| other.active_ms);
        let (mut model, effort) = newest.map(|other| (other.model, other.effort)).unwrap_or_default();
        if let Some(first) = provider_model(entry, &model) {
            model = first;
        }
        let fresh = self.account_of_new_chat(&chat.workspace_id, entry, kind, "")?;
        let Some(row) = sessions.into_iter().find(|row| row.agent == entry.agent_id) else {
            return Ok(Values {
                account: fresh,
                model,
                effort,
                native_session_id: String::new(),
                last_turn_id: String::new(),
                session_account: String::new(),
            });
        };
        let kept = match (kind, &entry.model_provider) {
            (AgentKind::Codex, Some(_)) | (AgentKind::Acp, _) => row.account == fresh,
            _ => row.account == "a" || self.kind_accounts_of(&chat.workspace_id, kind)?.0.contains(&row.account),
        };
        let or = |own: String, other: String| if own.is_empty() { other } else { own };
        Ok(Values {
            account: if kept { row.account.clone() } else { fresh },
            model: or(row.model, model),
            effort: or(row.effort, effort),
            native_session_id: row.native_session_id,
            last_turn_id: row.last_turn_id,
            session_account: row.account,
        })
    }

    /// Steps 4 and 5 of 2.2 for the change of `st.unfinished`: one
    /// transaction (the row of `chat_session` of the agent that leaves,
    /// from the chat row; the chat row with `values`; the capabilities of
    /// the new kind from the start; `next_agent` cleared), then the memory
    /// of the chat starts again as for a new chat of the new agent.
    fn finish_with(&self, chat: &Chat, st: &mut State, entry: &pb::Agent, kind: AgentKind, values: Values) -> Result<(), EngineError> {
        let left = ChatSessionRow {
            chat_id: chat.chat_id.clone(),
            agent: st.row.agent.clone(),
            account: st.row.account.clone(),
            model: st.row.model.clone(),
            effort: st.row.effort.clone(),
            native_session_id: st.row.native_session_id.clone(),
            last_turn_id: st.newest_turn.clone(),
            left_ms: now_ms(),
        };
        let row = ChatRow {
            agent: entry.agent_id.clone(),
            account: values.account,
            model: values.model,
            effort: values.effort,
            native_session_id: values.native_session_id,
            ..st.row.clone()
        };
        let capabilities = first_capabilities(entry, kind);
        let moved = (!row.native_session_id.is_empty() && !values.session_account.is_empty() && values.session_account != row.account)
            .then(|| (values.session_account.clone(), row.account.clone(), row.native_session_id.clone()));
        self.store(|s| s.change_agent(&row, &left, &capabilities))?;
        // 5. What a kind, a process or the old wait owns starts again;
        // what the chat owns stays.
        st.row = row;
        st.capabilities = capabilities;
        st.next_agent.clear();
        st.unfinished = None;
        st.codex = codex::CodexState::default();
        st.acp = acp::AcpState::default();
        st.agent_version.clear();
        st.had_process = false;
        st.model_provider = entry.model_provider.is_some();
        st.limited.clear();
        st.came_from = None;
        st.forget_session = None;
        st.gone_back = None;
        st.again = None;
        st.again_id = None;
        st.refused = false;
        // An agent that comes back on another account than the one of its
        // session (2.3: that account is gone): the session goes with it, as
        // at a change of account (CONTRACTS-6.md 9.1 step 2, CONTRACTS-5.md
        // 13.2), so its resume finds it.
        if let Some((from, to, session)) = moved {
            match kind {
                AgentKind::Claude => self.copy_claude_session(chat, st, &from, &to, &session),
                AgentKind::Codex => self.copy_codex_session(chat, st, &from, &to, &session),
                AgentKind::Acp => {}
            }
        }
        self.publish_chat(st);
        Ok(())
    }

    /// CONTRACTS-14.md 2.5 rule 1, and the first step of every start after
    /// a failure at step 3 or 4 of 2.2: step 4 from the note of
    /// `st.unfinished`, the old agent's values from the chat row, the new
    /// agent's by 2.3. No second note, and no prompt of step 3. An agent
    /// that the registry lacks takes the kind and the name of its note.
    fn finish_change(&self, chat: &Chat, st: &mut State) -> Result<(), EngineError> {
        let Some(note) = st.unfinished.clone() else {
            return Ok(());
        };
        let kind = AgentKind::from_name(&note.kind).unwrap_or(st.decoder.kind());
        let entry = self.store(|s| s.agent(&note.to))?.unwrap_or_else(|| pb::Agent {
            agent_id: note.to.clone(),
            name: note.name.clone(),
            kind: pb_kind(kind) as i32,
            ..Default::default()
        });
        let kind = kind_of_entry(&entry).unwrap_or(kind);
        let values = self.values_of(chat, &entry, kind)?;
        self.finish_with(chat, st, &entry, kind, values)
    }

    /// A failure before step 2 of 2.2: the chat keeps its old agent, and
    /// `next_agent` becomes empty. Nothing was queued.
    fn change_refused(&self, chat: &Chat, st: &mut State, error: &EngineError) {
        tracing::warn!(%error, chat = %chat.chat_id, "the agent of a chat could not change");
        self.clear_next_agent(chat, st);
        let text = format!("Bastion could not change the agent: {}. Choose it again.", cause_of(error));
        self.notice(chat, st, pb::NoticeLevel::Warning, &text);
        self.publish_chat(st);
    }

    /// A failure at step 3 or 4 of 2.2 (and of a start that finishes it):
    /// the journal says the new agent already, and the next start finishes
    /// the change (`st.unfinished`).
    fn change_unfinished(&self, chat: &Chat, st: &mut State, error: &EngineError) {
        tracing::error!(%error, chat = %chat.chat_id, "a change of agent did not finish");
        self.clear_next_agent(chat, st);
        let text = format!("Bastion could not finish the change of agent: {}.", cause_of(error));
        self.notice_with(chat, st, pb::NoticeLevel::Error, &text, "retry", "");
        self.publish_chat(st);
    }

    fn clear_next_agent(&self, chat: &Chat, st: &mut State) {
        if std::mem::take(&mut st.next_agent).is_empty() {
            return;
        }
        if let Err(error) = self.store(|s| s.set_next_agent(&chat.chat_id, "")) {
            tracing::error!(%error, chat = %chat.chat_id, "next_agent of a chat could not be cleared");
        }
    }

    /// Reads a handoff of the chat (CONTRACTS-14.md 4.1 to 4.3): of every
    /// turn, or for an agent that comes back (`returning`) of the turns
    /// after `after`, up to the record `until` (the note of the handoff) or
    /// the end. `file` is the path of its file, relative to the workspace.
    fn read_handoff(
        &self,
        chat: &Chat,
        st: &State,
        returning: bool,
        after: &str,
        until: Option<RecordRef>,
        file: &str,
    ) -> Result<Handoff, EngineError> {
        let (rows, agents, entries) = self.store(|s| {
            let rows = match after {
                "" => Vec::new(),
                _ => s.chat_turns(&chat.chat_id, 0, u32::MAX)?,
            };
            Ok((rows, s.turn_agents(&chat.chat_id)?, s.agents()?))
        })?;
        let agent_names: HashMap<String, String> = entries.into_iter().map(|entry| (entry.agent_id, entry.name)).collect();
        let name_of = |agent: &str| agent_names.get(agent).cloned().unwrap_or_else(|| agent.to_string());
        let names = agents
            .iter()
            .map(|row| (row.turn_id.clone(), name_of(&read::stretch_of(&st.first, Some(row)).0)))
            .collect();
        let from = rows.into_iter().find(|row| row.turn_id == after).map(|row| {
            let stretch = read::stretch_of(&st.first, agents.iter().find(|agent| agent.turn_id == row.turn_id));
            (row, stretch)
        });
        let range = read::HandoffRange {
            from,
            after: after.to_string(),
            until,
            input: HandoffInput {
                returning,
                file: file.to_string(),
                names,
                ..HandoffInput::default()
            },
            agent_names,
        };
        tokio::task::block_in_place(|| read::handoff_of(&chat.dir, &st.first, range))
    }

    /// Writes the handoff file (4.4 rule 1) in the folder of the workspace.
    fn handoff_file(&self, chat: &Chat, file: &str, text: &str) -> Result<(), String> {
        let workspace = self.workspace(&chat.workspace_id).map_err(|error| error.message)?;
        let project = self.project(&workspace.project_id).map_err(|error| error.message)?;
        let folder = workspace_folder(self.paths(), &project, &workspace);
        tokio::task::block_in_place(|| write_handoff(&folder, file, text))
    }

    /// The first text block of the line of a turn (CONTRACTS-14.md 4.4
    /// rules 2 to 4): the prompt of the handoff of the newest note `agent`,
    /// built again from the journal, for the first turn after that note
    /// whose first text block does not start with `/`. That turn uses the
    /// handoff up, also when it cannot be built (the log says why).
    fn handoff_block(&self, chat: &Chat, st: &mut State, blocks: &[pb::PromptBlock], turn_at: RecordRef) -> Option<pb::PromptBlock> {
        if !st.swap.due || !read::takes_handoff(blocks) {
            return None;
        }
        st.swap.due = false;
        let (at, note) = st.swap.note.clone()?;
        let built = (|| {
            // The second note of a refused resume is missing: every turn,
            // to the note `turn` of this one.
            if std::mem::take(&mut st.swap.whole) {
                return self.read_handoff(chat, st, false, "", Some(turn_at), "");
            }
            let after = match note.resume {
                true => self
                    .store(|s| s.chat_sessions(&chat.chat_id))?
                    .into_iter()
                    .find(|row| row.agent == st.row.agent)
                    .map(|row| row.last_turn_id)
                    .unwrap_or_default(),
                false => String::new(),
            };
            self.read_handoff(chat, st, note.resume, &after, Some(at), &note.handoff)
        })();
        match built {
            Ok(handoff) if !handoff.prompt_text.is_empty() => Some(pb::PromptBlock {
                block: Some(Block::Text(handoff.prompt_text)),
            }),
            Ok(_) => None,
            Err(error) => {
                tracing::error!(%error, chat = %chat.chat_id, "the handoff of a turn could not be built");
                None
            }
        }
    }

    /// CONTRACTS-14.md section 5 rule 2, after the note `exit` of the process
    /// whose resume the agent refused: the warning, the session emptied in
    /// the chat row and in the agent's row of `chat_session`, and a second
    /// note `agent` from and to this agent, with no resume and the handoff
    /// of every turn of the chat. True: the caller starts the turn again,
    /// with a new session. A note that cannot be written is an error notice
    /// with `retry`, and nothing starts.
    async fn session_refused(&self, chat: &Arc<Chat>, st: &mut State) -> bool {
        let agent = st.row.agent.clone();
        let agent_of_now = agent.clone();
        let entry = match self.store(|s| s.agent(&agent)) {
            Ok(entry) => entry,
            Err(error) => {
                tracing::error!(%error, chat = %chat.chat_id, "the entry of an agent whose session was refused");
                None
            }
        };
        let name = entry.as_ref().map_or_else(|| agent.clone(), |entry| entry.name.clone());
        let text = format!("{name} could not find its session of this chat. It starts a new one, with the whole chat as text.");
        self.notice(chat, st, pb::NoticeLevel::Warning, &text);
        st.row.native_session_id.clear();
        self.save_row(st);
        let emptied = self.store(
            |s| match s.chat_sessions(&chat.chat_id)?.into_iter().find(|row| row.agent == agent) {
                Some(row) => s.put_chat_session(&ChatSessionRow {
                    native_session_id: String::new(),
                    ..row
                }),
                None => Ok(()),
            },
        );
        if let Err(error) = emptied {
            tracing::error!(%error, chat = %chat.chat_id, "the session of an agent could not be emptied in its row");
        }
        let count = match tokio::task::block_in_place(|| read::agent_notes(&chat.dir)) {
            Ok(notes) => notes.len() + 1,
            Err(error) => {
                tracing::error!(%error, chat = %chat.chat_id, "the notes of a chat could not be counted");
                1
            }
        };
        let file = format!(".context/handoff/{}-{count}.md", chat.chat_id);
        let handoff = self.read_handoff(chat, st, false, "", None, &file).unwrap_or_else(|error| {
            tracing::error!(%error, chat = %chat.chat_id, "the handoff of a new session could not be read");
            Handoff::default()
        });
        let file = match handoff.turns {
            0 => String::new(),
            _ => match self.handoff_file(chat, &file, &handoff.file_text) {
                Ok(()) => file,
                Err(cause) => {
                    let text = format!("The handoff file could not be written: {}.", cause.trim_end_matches('.'));
                    self.notice(chat, st, pb::NoticeLevel::Warning, &text);
                    String::new()
                }
            },
        };
        self.pause_point("agent:renew").await;
        let kind = st.decoder.kind().name().to_string();
        let note = AgentNote {
            from: agent.clone(),
            from_kind: kind.clone(),
            to: agent,
            kind,
            name: name.clone(),
            model: st.row.model.clone(),
            resume: false,
            turns: handoff.turns,
            handoff: file,
            processes: st.decoder.processes(),
        };
        match self
            .record(chat, st, Source::Engine, &notes::agent(&note))
            .map(|recorded| recorded.at)
        {
            Ok(Some(at)) => {
                st.swap = Swap {
                    due: note.turns > 0,
                    note: Some((at, note)),
                    whole: false,
                };
                true
            }
            failed => {
                let error = match failed {
                    Err(error) => error,
                    Ok(_) => EngineError::internal("the note of a new session", "it has no place"),
                };
                tracing::error!(%error, chat = %chat.chat_id, "a refused resume: the note of its new session could not be written");
                // The newest note still says `resume`: the next turn gets
                // the whole chat all the same, the session being gone.
                if let Some((_, newest)) = st.swap.note.as_mut()
                    && newest.to == agent_of_now
                {
                    newest.resume = false;
                    st.swap.due = true;
                    st.swap.whole = true;
                }
                let text = format!("Bastion could not start a new session of {name}: {}.", cause_of(&error));
                self.notice_with(chat, st, pb::NoticeLevel::Error, &text, "retry", "");
                false
            }
        }
    }

    /// CONTRACTS-14.md 2.5 rules 1 and 2, at the open of a chat after step
    /// 5 of CONTRACTS-3.md 6.5: a change whose rows are not written is
    /// finished from its note; a `next_agent` that is set changes the agent
    /// now (no process lives after a restart). The queue does not go on by
    /// itself at an open (2.5 rule 3, CONTRACTS-3.md 7.4).
    pub(super) async fn open_change(&self, chat: &Arc<Chat>) {
        let mut st = chat.state.lock().await;
        if st.unfinished.is_some()
            && let Err(error) = self.finish_change(chat, &mut st)
        {
            // As a failure at step 4: the next start finishes it. A change
            // that waited is not made on top of it.
            self.change_unfinished(chat, &mut st, &error);
            return;
        }
        let to = st.next_agent.clone();
        if to.is_empty() {
            return;
        }
        if to == st.row.agent && st.unfinished.is_none() {
            self.clear_next_agent(chat, &mut st);
        } else {
            self.change_agent(chat, &mut st, &to, None, None).await;
        }
        st.want_start = false;
    }
}

impl State {
    /// A chat with no process, read by the decoder of `kind`. `start.rs`
    /// fills what the journal holds.
    fn new(row: ChatRow, journal: Journal, kind: AgentKind) -> State {
        State {
            decoder: ChatDecoder::new(&row.agent, kind),
            first: (row.agent.clone(), kind),
            next_agent: String::new(),
            newest_turn: String::new(),
            kinds: HashSet::new(),
            unfinished: None,
            swap: Swap::default(),
            refused: false,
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
            again: None,
            again_id: None,
            came_from: None,
            gone_back: None,
            had_process: false,
            codex: codex::CodexState::default(),
            acp: acp::AcpState::default(),
            starting: None,
            start_tokens: 0,
            listing: None,
            frame_check: None,
            stops_seen: 0,
            model_provider: false,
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
            json!({ "pitwall": "approval", "request_id": "r1", "outcome": "deny_and_stop", "by": "user", "choice": "" })
        );
        let note: Value = serde_json::from_slice(&approval_note("r2", pb::ApprovalOutcome::AllowSession, "always")).expect("JSON");
        assert_eq!(note["choice"], "always");
    }

    /// CONTRACTS-14.md 4.4 rule 1: the handoff file is made through folder
    /// descriptors, never through a link, with the modes of the rule.
    #[test]
    fn e1402_the_handoff_file_is_never_written_through_a_link() {
        use std::os::unix::fs::{PermissionsExt, symlink};
        let temp = tempfile::tempdir().expect("temp dir");
        let mode = |path: &std::path::Path| std::fs::symlink_metadata(path).expect("there").permissions().mode() & 0o777;
        let workspace = temp.path().join("w");
        let outside = temp.path().join("outside");
        std::fs::create_dir_all(&workspace).expect("w");
        std::fs::create_dir_all(&outside).expect("outside");

        // Made with its folders, then written again over itself.
        let file = ".context/handoff/c-1.md";
        write_handoff(&workspace, file, "one").expect("written");
        write_handoff(&workspace, file, "two").expect("written again");
        assert_eq!(std::fs::read_to_string(workspace.join(file)).expect("read"), "two");
        assert_eq!(mode(&workspace.join(file)), 0o600);
        assert_eq!(mode(&workspace.join(".context/handoff")), 0o700);
        let names: Vec<_> = std::fs::read_dir(workspace.join(".context/handoff")).expect("read").collect();
        assert_eq!(names.len(), 1, "no part is left beside it");

        // A target that is a link is replaced, never followed.
        std::fs::write(outside.join("theirs"), "theirs").expect("a file");
        symlink(outside.join("theirs"), workspace.join(".context/handoff/c-2.md")).expect("a link");
        write_handoff(&workspace, ".context/handoff/c-2.md", "mine").expect("written");
        assert_eq!(std::fs::read_to_string(outside.join("theirs")).expect("read"), "theirs");
        assert!(
            std::fs::symlink_metadata(workspace.join(".context/handoff/c-2.md"))
                .expect("there")
                .is_file()
        );

        // `.context/handoff` a link, or a file; `.context` a link.
        std::fs::remove_dir_all(workspace.join(".context/handoff")).expect("remove");
        symlink(&outside, workspace.join(".context/handoff")).expect("a link");
        assert_eq!(write_handoff(&workspace, file, "x"), Err(".context/handoff is a link".to_string()));
        std::fs::remove_file(workspace.join(".context/handoff")).expect("remove");
        std::fs::write(workspace.join(".context/handoff"), "").expect("a file");
        assert_eq!(
            write_handoff(&workspace, file, "x"),
            Err(".context/handoff is not a folder".to_string())
        );
        std::fs::remove_dir_all(workspace.join(".context")).expect("remove");
        symlink(&outside, workspace.join(".context")).expect("a link");
        assert_eq!(write_handoff(&workspace, file, "x"), Err(".context is a link".to_string()));
        let left: Vec<_> = std::fs::read_dir(&outside)
            .expect("read")
            .flatten()
            .map(|entry| entry.file_name())
            .collect();
        assert_eq!(left, [std::ffi::OsString::from("theirs")], "nothing was written outside");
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
             These paths are links to folders that every workspace of this project shares. \
             A change there is a change for all of them: data, models/cache.\n\
             A dev server must listen on the port in $PITWALL_PORT (4010). The 10 ports from it are free for this workspace."
        );
        // A line whose condition is false is left out.
        let plain = pb::Workspace { port_base: 0, ..workspace };
        assert_eq!(start_instruction(&project(pb::ProjectKind::Git, &[]), &plain).lines().count(), 2);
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
        let version = pitwall_agent::claude::decode::DECODER_VERSION;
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
            .filter(|(_, (source, line))| *source == Source::Engine && line["pitwall"] == "process")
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

// The world of the tests of card E1402, as the acceptance tests load it: it
// names the helpers of `world` as `common`.
#[cfg(test)]
use world as common;
#[cfg(test)]
#[path = "../tests/common/e1402_world.rs"]
mod e1402_world;

/// Card E1402 (CONTRACTS-14.md 2.2, 2.5 and 10.2): a failure or a crash at
/// a moment inside a change of agent, which a test outside the crate cannot
/// reach. A test holds the change at a pause point, then poisons the lock
/// of the store (every write of the next step fails) or kills the engine
/// (`EngineWorld::restart(false)`: the change never goes on).
#[cfg(test)]
mod e1402_tests {
    use std::time::Duration;

    use super::e1402_world::{SwapWorld, claude_texts, codex_texts};
    use super::world::codex_world::notices;
    use super::*;

    fn pause_at(engine: &Engine, name: &'static str) {
        *engine.chats().pause.at.lock().expect("the hook") = Some(name);
    }

    async fn paused(engine: &Engine, name: &str) {
        tokio::time::timeout(Duration::from_secs(60), engine.chats().pause.reached.notified())
            .await
            .unwrap_or_else(|_| panic!("no change came to {name}"));
    }

    fn go_on(engine: &Engine) {
        engine.chats().pause.go.notify_one();
    }

    /// The lock of the store is poisoned: every call of the store fails.
    fn poison(w: &SwapWorld) {
        let store = w.c.w.store.clone();
        let poisoned = std::thread::spawn(move || {
            let _held = store.lock();
            panic!("a test poisons the lock of the store");
        });
        assert!(poisoned.join().is_err());
    }

    /// `update_chat` with `agent` in a task: it waits at a pause point.
    fn change_in_task(w: &SwapWorld, chat_id: &str, agent: &str) -> tokio::task::JoinHandle<Result<pb::Chat, EngineError>> {
        let (engine, update) = (
            w.c.w.engine.clone(),
            pb::UpdateChat {
                chat_id: chat_id.to_string(),
                agent: Some(agent.to_string()),
                ..Default::default()
            },
        );
        tokio::spawn(async move { engine.update_chat(update).await })
    }

    /// A chat of Claude with one turn, and no process.
    async fn claude_chat(w: &SwapWorld) -> pb::Chat {
        let chat = w.chat("claude").await;
        w.turn(&chat.chat_id, "one", 1).await;
        w.c.stop_chat(&chat.chat_id).await;
        chat
    }

    /// 2.2: a failure before step 2 keeps the old agent, with the warning
    /// and no action; nothing is written of the change.
    #[tokio::test(flavor = "multi_thread")]
    async fn e1402_a_failure_before_the_note_keeps_the_old_agent() {
        let w = SwapWorld::new().await;
        let chat = claude_chat(&w).await;
        pause_at(&w.c.w.engine, "agent:change");
        let change = change_in_task(&w, &chat.chat_id, "codex");
        paused(&w.c.w.engine, "agent:change").await;
        poison(&w);
        go_on(&w.c.w.engine);
        let answered = change.await.expect("the task").expect("an answer");
        w.c.w.store.clear_poison();
        assert_eq!((answered.agent.as_str(), answered.next_agent.as_str()), ("claude", ""));
        assert_eq!(w.row(&chat.chat_id).agent, "claude");
        assert!(w.c.notes(&chat.chat_id, "agent").is_empty());
        let warning = notices(&w.c.events(&chat.chat_id).await).pop().expect("the warning");
        assert_eq!((warning.level(), warning.action.as_str()), (pb::NoticeLevel::Warning, ""));
        assert!(
            warning.text.starts_with("Bastion could not change the agent: ") && warning.text.ends_with(". Choose it again."),
            "{}",
            warning.text
        );
        // The chat goes on with its agent.
        w.turn(&chat.chat_id, "two", 2).await;
        assert_eq!(w.claude_prompts().len(), 2);
        w.c.w.engine.stop_agents().await;
    }

    /// 2.2: a failure before the note in a chat that waits at a limit: the
    /// chat keeps its agent and its wait, nothing is queued, and its limit
    /// turn starts again on that agent at `retry_chat`, once.
    #[tokio::test(flavor = "multi_thread")]
    async fn e1402_a_failure_before_the_note_keeps_a_wait_at_a_limit() {
        let w = SwapWorld::new().await;
        let chat = w.chat("codex").await;
        w.flag("limit", true);
        w.turn(&chat.chat_id, "one", 1).await;
        w.c.wait_listed(&chat.chat_id, "the wait", |listed| listed.state() == pb::SessionState::LimitWait)
            .await;
        w.c.stop_chat(&chat.chat_id).await;
        pause_at(&w.c.w.engine, "agent:change");
        let change = change_in_task(&w, &chat.chat_id, "claude");
        paused(&w.c.w.engine, "agent:change").await;
        poison(&w);
        go_on(&w.c.w.engine);
        let answered = change.await.expect("the task").expect("an answer");
        w.c.w.store.clear_poison();
        assert_eq!((answered.agent.as_str(), answered.next_agent.as_str()), ("codex", ""));
        let listed = w.c.listed(&chat.chat_id);
        assert_eq!((listed.state(), listed.queued), (pb::SessionState::LimitWait, 0));
        assert!(w.c.notes(&chat.chat_id, "agent").is_empty());
        assert!(w.c.notes(&chat.chat_id, "prompt").len() == 1, "nothing was queued");
        let warning = notices(&w.c.events(&chat.chat_id).await).pop().expect("the warning");
        assert!(warning.text.starts_with("Bastion could not change the agent: "), "{}", warning.text);
        w.c.retry(&chat.chat_id).await;
        w.c.turns(&chat.chat_id, 2).await;
        assert_eq!(w.codex_turns().len(), 2);
        assert!(w.claude_prompts().is_empty());
        w.c.w.engine.stop_agents().await;
    }

    /// Section 5 rule 2 (review, finding 3): the engine dies after the
    /// sessions of a refused resume were emptied and before the second note
    /// `agent`. The newest note still says `resume`, but the session is
    /// gone: the next turn gets the whole chat.
    #[tokio::test(flavor = "multi_thread")]
    async fn e1402_a_crash_before_the_second_note_of_a_refused_resume() {
        let mut w = SwapWorld::new().await;
        let chat = w.chat("codex").await;
        w.turn(&chat.chat_id, "one", 1).await;
        w.change(&chat.chat_id, "claude", None).await.expect("to Claude");
        w.on_agent(&chat.chat_id, "claude").await;
        w.turn(&chat.chat_id, "two", 2).await;
        w.change(&chat.chat_id, "codex", None).await.expect("back to Codex");
        w.on_agent(&chat.chat_id, "codex").await;
        // Codex comes back, resumes, and its turn takes the handoff.
        w.turn(&chat.chat_id, "three", 3).await;
        assert!(codex_texts(&w.codex_turns()[1])[0].starts_with("# The chat so far"));
        w.c.stop_chat(&chat.chat_id).await;
        // Its next resume is refused; the engine dies before the second note.
        w.flag("codex-refuse", true);
        pause_at(&w.c.w.engine, "agent:renew");
        w.send(&chat.chat_id, &["four"]).await;
        paused(&w.c.w.engine, "agent:renew").await;
        w.c.w.restart(false).await;
        assert_eq!(w.c.notes(&chat.chat_id, "agent").len(), 2, "no second note");
        assert_eq!(w.row(&chat.chat_id).native_session_id, "");
        w.c.retry(&chat.chat_id).await;
        w.c.turns(&chat.chat_id, 4).await;
        let texts = codex_texts(&w.codex_turns().pop().expect("the turn"));
        assert_eq!(texts.len(), 2, "{texts:?}");
        assert!(
            texts[0].starts_with("# The chat so far") && ["> one", "> two", "> three"].iter().all(|turn| texts[0].contains(turn)),
            "the whole chat: {}",
            texts[0]
        );
        assert!(!texts[0].contains("> four"), "not the turn that takes it: {}", texts[0]);
        assert_eq!(texts[1], "four");
        // The sent line of that turn holds it; its note `turn` does not.
        let sent = w.c.sent_requests(&chat.chat_id, "turn/start").pop().expect("the sent line");
        assert_eq!(sent["params"]["input"][0]["text"].as_str(), Some(texts[0].as_str()));
        let turn = w.c.notes(&chat.chat_id, "turn").pop().expect("the note");
        assert_eq!(turn["blocks"].as_array().map(Vec::len), Some(1));
        w.c.w.engine.stop_agents().await;
    }

    /// 2.2: a failure at step 4 is an error with `retry`; `retry_chat`
    /// finishes the change (no second note). In another chat `send_prompt`
    /// finishes it before its start, and the turn runs on the new agent with
    /// the handoff.
    #[tokio::test(flavor = "multi_thread")]
    async fn e1402_a_failure_at_step_4_is_finished_by_the_next_start() {
        let w = SwapWorld::new().await;
        for by_retry in [true, false] {
            let chat = claude_chat(&w).await;
            pause_at(&w.c.w.engine, "agent:rows");
            let change = change_in_task(&w, &chat.chat_id, "codex");
            paused(&w.c.w.engine, "agent:rows").await;
            poison(&w);
            go_on(&w.c.w.engine);
            let answered = change.await.expect("the task").expect("an answer");
            w.c.w.store.clear_poison();
            assert_eq!(answered.state(), pb::SessionState::Exited);
            assert_eq!(w.row(&chat.chat_id).agent, "claude", "step 4 did not run");
            assert_eq!(w.c.notes(&chat.chat_id, "agent").len(), 1, "the journal says the new agent");
            let error = notices(&w.c.events(&chat.chat_id).await).pop().expect("the notice");
            assert_eq!((error.level(), error.action.as_str()), (pb::NoticeLevel::Error, "retry"));
            assert!(
                error.text.starts_with("Bastion could not finish the change of agent: "),
                "{}",
                error.text
            );
            let session = w.row(&chat.chat_id).native_session_id;
            match by_retry {
                true => {
                    w.c.retry(&chat.chat_id).await;
                    assert_eq!(w.row(&chat.chat_id).agent, "codex");
                }
                false => {
                    let before = w.codex_turns().len();
                    w.turn(&chat.chat_id, "two", 2).await;
                    let turns = w.codex_turns();
                    assert_eq!(turns.len(), before + 1);
                    assert!(codex_texts(&turns[before])[0].starts_with("# The chat so far"));
                    assert_eq!(
                        w.claude_prompts().iter().filter(|prompt| claude_texts(prompt) == ["two"]).count(),
                        0
                    );
                }
            }
            assert_eq!(w.c.notes(&chat.chat_id, "agent").len(), 1, "no second note");
            assert_eq!(w.session_of(&chat.chat_id, "claude").expect("its row").native_session_id, session);
            assert_eq!(w.agents(&chat.chat_id).next_agent, "");
        }
        w.c.w.engine.stop_agents().await;
    }

    /// 2.1 rule 6: a change with no process takes back a start of the old
    /// agent that runs beside the lock (as `owner_stop` does): that agent
    /// never starts, and the prompt waits for the new one.
    #[tokio::test(flavor = "multi_thread")]
    async fn e1402_a_change_takes_back_a_start_beside_the_lock() {
        let w = SwapWorld::new().await;
        let chat = w.chat("codex").await;
        pause_at(&w.c.w.engine, "codex:tools");
        w.send(&chat.chat_id, &["one"]).await;
        paused(&w.c.w.engine, "codex:tools").await;
        let now = w.change(&chat.chat_id, "claude", None).await.expect("a change");
        assert_eq!((now.agent.as_str(), now.next_agent.as_str()), ("claude", ""));
        go_on(&w.c.w.engine);
        tokio::time::sleep(Duration::from_millis(1500)).await;
        assert!(w.c.chat_starts().is_empty(), "Codex never started: {:?}", w.c.chat_starts());
        assert_eq!(w.c.listed(&chat.chat_id).queued, 1);
        w.c.retry(&chat.chat_id).await;
        w.c.turns(&chat.chat_id, 1).await;
        assert_eq!(claude_texts(&w.claude_prompts()[0]), ["one"]);
        w.c.w.engine.stop_agents().await;
    }

    /// 2.5 rule 1: the engine dies between the note and the rows. The open
    /// does step 4 from the note, with no second note; the old agent's
    /// session is kept in its row of `chat_session` (3.3 rule 4), and the
    /// handoff goes with the next turn.
    #[tokio::test(flavor = "multi_thread")]
    async fn e1402_a_crash_between_the_note_and_the_rows_keeps_the_old_session() {
        let mut w = SwapWorld::new().await;
        let chat = claude_chat(&w).await;
        let session = w.row(&chat.chat_id).native_session_id;
        pause_at(&w.c.w.engine, "agent:rows");
        let _never = change_in_task(&w, &chat.chat_id, "codex");
        paused(&w.c.w.engine, "agent:rows").await;
        w.c.w.restart(false).await;
        let row = w.row(&chat.chat_id);
        assert_eq!((row.agent.as_str(), row.native_session_id.as_str()), ("codex", ""));
        assert_eq!(w.session_of(&chat.chat_id, "claude").expect("its row").native_session_id, session);
        assert_eq!(w.c.notes(&chat.chat_id, "agent").len(), 1);
        assert_eq!(w.c.listed(&chat.chat_id).agent, "codex");
        w.turn(&chat.chat_id, "two", 2).await;
        let texts = codex_texts(&w.codex_turns()[0]);
        assert!(
            texts[0].starts_with("# The chat so far") && texts[0].contains("> one"),
            "{}",
            texts[0]
        );
        assert_eq!(texts[1], "two");
        w.c.w.engine.stop_agents().await;
    }

    /// 2.2 step 3 and 2.5 rule 1: a chat in `LIMIT_WAIT` whose engine dies
    /// between the note and the prompt of step 3. The limit turn never runs
    /// twice: the chat is `EXITED` on the new agent, and the owner's next
    /// prompt runs once.
    #[tokio::test(flavor = "multi_thread")]
    async fn e1402_a_crash_before_the_prompt_of_a_wait_never_runs_the_turn_twice() {
        let mut w = SwapWorld::new().await;
        let chat = w.chat("codex").await;
        w.flag("limit", true);
        w.turn(&chat.chat_id, "one", 1).await;
        w.c.wait_listed(&chat.chat_id, "the wait", |listed| listed.state() == pb::SessionState::LimitWait)
            .await;
        w.c.stop_chat(&chat.chat_id).await;
        pause_at(&w.c.w.engine, "agent:again");
        let _never = change_in_task(&w, &chat.chat_id, "claude");
        paused(&w.c.w.engine, "agent:again").await;
        w.c.w.restart(false).await;
        assert_eq!(w.row(&chat.chat_id).agent, "claude");
        let listed = w.c.listed(&chat.chat_id);
        assert_eq!((listed.state(), listed.queued), (pb::SessionState::Exited, 0));
        tokio::time::sleep(Duration::from_millis(500)).await;
        assert!(w.claude_prompts().is_empty(), "the limit turn did not run again");
        w.turn(&chat.chat_id, "two", 2).await;
        let prompts = w.claude_prompts();
        assert_eq!(prompts.len(), 1);
        assert_eq!(claude_texts(&prompts[0]).last().map(String::as_str), Some("two"));
        assert_eq!(w.c.notes(&chat.chat_id, "turn").len(), 2);
        w.c.w.engine.stop_agents().await;
    }
}
