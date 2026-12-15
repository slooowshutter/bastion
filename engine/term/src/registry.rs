//! Card E10. The terminals of one engine, the commands, the `host` stream
//! and the state file. CONTRACTS.md section 8.

use std::collections::HashMap;
use std::io::Write;
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use bastion_core::{EngineError, Paths, limits};
use bastion_protocol::ids::{is_valid_id, new_id};
use bastion_protocol::pb;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::host_event::Event;
use prost::Message;
use serde::{Deserialize, Serialize};
use tokio::sync::watch::Receiver as WatchReceiver;
use tokio::sync::{Mutex as AsyncMutex, broadcast};

use bastion_store::{SharedStore, TerminalRow};

use crate::keeper::KeeperClient;
use crate::procinfo;
use crate::pty::{ExitStatus, ProcessIdentity, SpawnSpec};
use crate::session::{SessionOptions, State as SessionState, Status, TerminalSession};

/// How many events a subscriber may fall behind before it is told to start
/// again from a snapshot. Not a contract limit: a buffer, not a rule.
const HOST_EVENT_BUFFER: usize = 1024;

/// Settings of a registry. Tests use a temporary root and `/bin/sh`.
#[derive(Clone)]
pub struct RegistryOptions {
    pub paths: Paths,
    /// The program of a new terminal, with its arguments. Empty: the login
    /// shell of the user, started as a login shell.
    pub shell: Vec<String>,
    pub session: SessionOptions,
    /// How long a stored command result is kept.
    pub result_ttl: Duration,
    /// The store of part 2. With it the registry keeps its terminals and
    /// its stored results there, and the state file of part 1 is moved into
    /// it one time (CONTRACTS-2.md section 2). Without it the registry
    /// writes the state file, as in part 1.
    pub store: Option<SharedStore>,
    /// The socket of the Keeper (CONTRACTS-2.md section 8). With no Keeper
    /// there, the terminals end with the engine, as in part 1.
    pub keeper_socket: Option<PathBuf>,
    /// Where a terminal of a workspace or of a GitHub login starts again
    /// after an engine start, and with which extra variables. The engine
    /// above the registry knows that. `None`: in `folder`, with no extra.
    pub restart_place: Option<RestartPlace>,
}

/// See `RegistryOptions::restart_place`.
pub type RestartPlace = Arc<dyn Fn(&TerminalRow) -> Result<(PathBuf, Vec<(String, String)>), EngineError> + Send + Sync>;

/// What `Registry::open` needs for a new terminal.
#[derive(Debug, Clone, Default)]
pub struct OpenSpec {
    /// The folder as the client named it. Empty for a workspace terminal.
    pub folder: String,
    /// Where the shell starts.
    pub cwd: PathBuf,
    /// Variables on top of the environment of a terminal (CONTRACTS-2.md 3.4).
    pub env: Vec<(String, String)>,
    pub cols: u32,
    pub rows: u32,
    pub workspace_id: String,
    /// A name that the engine gives, for example "Setup".
    pub name: String,
    /// True for a folder that came from a folder token: it is never sent.
    pub folder_private: bool,
    pub git_login_id: String,
}

impl RegistryOptions {
    pub fn new(paths: Paths) -> RegistryOptions {
        RegistryOptions {
            paths,
            shell: Vec::new(),
            session: SessionOptions::default(),
            result_ttl: limits::COMMAND_RESULT_TTL,
            store: None,
            keeper_socket: None,
            restart_place: None,
        }
    }
}

/// The engine above the registry: it runs the commands of part 2
/// (CONTRACTS-2.md section 5). The crate `bastion-work` has it. The registry
/// only knows that it can be there.
pub trait Upper: Send + Sync + 'static {
    /// True when the upper engine runs this command, and not the registry.
    /// `local` says that the command came on the local socket.
    fn takes(&self, command: &pb::Command, local: bool) -> bool;
    /// True for a command that may take long: it runs beside the later
    /// commands of its connection.
    fn beside(&self, command: &pb::Command) -> bool;
    fn execute(&self, command: pb::Command, local: bool) -> std::pin::Pin<Box<dyn std::future::Future<Output = pb::CommandResult> + Send>>;
    /// A client subscribes to the `host` stream: what the upper engine
    /// reads from the disk (the project files) is read again, beside the
    /// snapshot. What changed comes as events.
    fn refresh(&self) -> std::pin::Pin<Box<dyn std::future::Future<Output = ()> + Send>>;
    /// A client subscribes to `git:<workspace_id>` (CONTRACTS-2.md section
    /// 9). The receiver holds the state of now, and then each new state.
    /// It ends when the workspace is gone.
    fn watch_git(
        &self,
        workspace_id: String,
    ) -> std::pin::Pin<Box<dyn std::future::Future<Output = Result<tokio::sync::watch::Receiver<pb::GitState>, EngineError>> + Send>>;
    /// A client subscribes to `session:<chat_id>` (CONTRACTS-3.md section
    /// 11.2). `position` is the one of the subscribe. `lagged` says that
    /// this subscriber lost its place: the answer is then a reset with the
    /// reason `TOO_FAR_BEHIND`. An upper engine with no chats answers
    /// `NOT_FOUND`.
    fn watch_session(
        &self,
        chat_id: String,
        _position: Option<pb::Position>,
        _lagged: bool,
    ) -> std::pin::Pin<Box<dyn std::future::Future<Output = Result<SessionSubscription, EngineError>> + Send>> {
        Box::pin(async move { Err(EngineError::not_found(format!("no chat {chat_id}"))) })
    }
    /// A forward asks for a port of a workspace (CONTRACTS-6.md 11.2, step
    /// 3). The upper engine looks at the ports of the workspace again, now.
    /// The answer is the loopback addresses to try, in this order, when the
    /// workspace is `READY` and the port is one of its ports at this moment.
    /// Everything else is `NOT_FOUND`: an unknown workspace, one in another
    /// state, a port that is not listed. An upper engine with no workspaces
    /// answers `NOT_FOUND`.
    fn forward_target(
        &self,
        workspace_id: String,
        port: u16,
    ) -> std::pin::Pin<Box<dyn std::future::Future<Output = Result<Vec<std::net::SocketAddr>, EngineError>> + Send>> {
        Box::pin(async move { Err(EngineError::not_found(format!("no port {port} of a workspace {workspace_id}"))) })
    }
    /// `execute`, with who sent the command (CONTRACTS-4.md 21.2). The
    /// connection calls this one. The default body calls `execute`, so an
    /// upper engine of a test that does not know `Caller` works unchanged.
    fn execute_from(
        &self,
        command: pb::Command,
        caller: &Caller,
    ) -> std::pin::Pin<Box<dyn std::future::Future<Output = pb::CommandResult> + Send>> {
        self.execute(command, caller.local)
    }
    /// A client subscribes to the `device` stream (CONTRACTS-4.md section 2):
    /// the requests of the device tool for the device of `caller`. A caller
    /// that may not have the stream gets `FAILED_PRECONDITION`.
    fn watch_device(
        &self,
        _caller: &Caller,
    ) -> std::pin::Pin<Box<dyn std::future::Future<Output = Result<DeviceSubscription, EngineError>> + Send>> {
        Box::pin(async move {
            Err(EngineError::new(
                pb::ErrorCode::FailedPrecondition,
                "no device stream on this engine",
            ))
        })
    }
    /// A client subscribes to the `phone` stream (CONTRACTS-26.md section 4):
    /// the live Phone Bridge requests for the phone of `caller`.
    fn watch_phone(
        &self,
        _caller: &Caller,
    ) -> std::pin::Pin<Box<dyn std::future::Future<Output = Result<PhoneSubscription, EngineError>> + Send>> {
        Box::pin(async move {
            Err(EngineError::new(
                pb::ErrorCode::FailedPrecondition,
                "no phone stream on this engine",
            ))
        })
    }
    /// The connection of `caller` ended. Called once, after its last command.
    fn connection_closed(&self, _caller: &Caller) {}
    /// A client subscribes to `talk:<talk_id>` (CONTRACTS-11.md 3.1): the
    /// upper engine starts or resumes that talk in a task of its own, which
    /// owns the end of the part (3.5), and returns at once. `input` is what
    /// the phone says on the handle; the answer is what goes to the phone,
    /// in order. An upper engine with no talks refuses it.
    fn talk(&self, _caller: &Caller, _talk_id: String, _input: TalkInput) -> TalkEvents {
        let (phone, events) = talk_channel();
        let refused = EngineError::new(pb::ErrorCode::FailedPrecondition, "no talk on this engine");
        phone.send(TalkOut::Refused(refused));
        events
    }
    /// Part 28 (CONTRACTS-28.md 2): a client subscribes to
    /// `dictate:<id>`. As `talk`: the dictation runs in a task of its own,
    /// `input` is the mic, the answer its words. An upper engine with no
    /// dictation refuses it.
    fn dictate(&self, _caller: &Caller, _id: String, _input: TalkInput) -> TalkEvents {
        let (phone, events) = talk_channel();
        let refused = EngineError::new(pb::ErrorCode::FailedPrecondition, "no dictation on this engine");
        phone.send(TalkOut::Refused(refused));
        events
    }
}

/// Why a connection lets go of its talk (CONTRACTS-11.md 3.5). A
/// connection that drops `TalkInput::let_go` with no word lost its phone.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TalkLetGo {
    /// `unsubscribe`: Stop on the phone.
    Stopped,
    /// The engine stops, and its connections with it.
    EngineStopped,
}

/// What the phone says to a talk, through its connection.
pub struct TalkInput {
    /// The `pcm` of each `talk_audio` on the handle, as it came.
    pub mic: tokio::sync::mpsc::Receiver<Vec<u8>>,
    /// Why the connection let go of the talk. Closed with no word: the
    /// connection of the phone ended.
    pub let_go: tokio::sync::oneshot::Receiver<TalkLetGo>,
}

/// One thing for the phone on a `talk:` handle.
pub enum TalkOut {
    /// The part runs: `resume_reset` with this state (3.2 step 7).
    Reset(pb::TalkReset),
    /// One `talk_event`. `ended` is the last.
    Event(pb::talk_event::Event),
    /// The part did not start: `stream_error` with `ended` true, the last.
    Refused(EngineError),
}

/// Only the kind: an event holds audio and the words of a talk.
impl std::fmt::Debug for TalkOut {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        use pb::talk_event::Event;
        f.write_str(match self {
            TalkOut::Reset(_) => "Reset",
            TalkOut::Event(Event::Audio(_)) => "Audio",
            TalkOut::Event(Event::Line(_)) => "Line",
            TalkOut::Event(Event::Interruption(_)) => "Interruption",
            TalkOut::Event(Event::IdeaSaved(_)) => "IdeaSaved",
            TalkOut::Event(Event::Ended(_)) => "Ended",
            TalkOut::Refused(_) => "Refused",
        })
    }
}

/// The upper engine's side of what goes to the phone. It never waits: the
/// agent's audio waits in a queue of `TALK_AUDIO_QUEUE` pieces and a new
/// piece is dropped when it is full; everything else is never dropped
/// (CONTRACTS-11.md 3.4). One queue for both, so the order holds: an
/// interruption comes after the audio before it.
#[derive(Clone)]
pub struct TalkSender {
    queue: tokio::sync::mpsc::UnboundedSender<TalkOut>,
    audio: Arc<std::sync::atomic::AtomicUsize>,
}

/// The connection's side of the same queue.
pub struct TalkEvents {
    queue: tokio::sync::mpsc::UnboundedReceiver<TalkOut>,
    audio: Arc<std::sync::atomic::AtomicUsize>,
}

/// A new queue to a phone.
pub fn talk_channel() -> (TalkSender, TalkEvents) {
    let (queue, taken) = tokio::sync::mpsc::unbounded_channel();
    let audio = Arc::new(std::sync::atomic::AtomicUsize::new(0));
    (
        TalkSender {
            queue,
            audio: audio.clone(),
        },
        TalkEvents { queue: taken, audio },
    )
}

impl TalkSender {
    /// Queues a piece of the agent's speech. False: `TALK_AUDIO_QUEUE`
    /// pieces wait already, and this one is dropped. A phone that is gone
    /// takes it and nothing comes of it.
    pub fn audio(&self, pcm: Vec<u8>) -> bool {
        use std::sync::atomic::Ordering;
        if self.audio.fetch_add(1, Ordering::AcqRel) >= limits::TALK_AUDIO_QUEUE {
            self.audio.fetch_sub(1, Ordering::AcqRel);
            return false;
        }
        if self.queue.send(TalkOut::Event(pb::talk_event::Event::Audio(pcm))).is_err() {
            self.audio.fetch_sub(1, Ordering::AcqRel);
        }
        true
    }

    /// Queues anything but audio: never dropped while the phone is there.
    pub fn send(&self, out: TalkOut) {
        // A phone that is gone needs nothing more.
        let _ = self.queue.send(out);
    }
}

impl TalkEvents {
    /// The next thing for the phone. `None`: the talk let go of the phone.
    pub async fn recv(&mut self) -> Option<TalkOut> {
        let out = self.queue.recv().await?;
        if matches!(out, TalkOut::Event(pb::talk_event::Event::Audio(_))) {
            self.audio.fetch_sub(1, std::sync::atomic::Ordering::AcqRel);
        }
        Some(out)
    }
}

/// Who sent a command or a subscribe (CONTRACTS-4.md 21.2).
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct Caller {
    /// The device ID of the `hello`. Empty when not known (a call of `Upper::execute`).
    pub device_id: String,
    /// True on the local socket.
    pub local: bool,
    /// The number of the connection, from 1, unique in this run of the engine. 0: none.
    pub connection: u64,
    /// The process at the other end of the local socket, its pid with its
    /// start time, read when the connection was accepted (CONTRACTS-30.md
    /// 4.3): a later process that gets the same pid is not it. Every
    /// connection of the local socket has one: `conn.rs` serves none
    /// without it. `None`: a connection of the tailnet, or a caller that the
    /// engine makes itself (`Upper::execute`, a test).
    pub peer_pid: Option<crate::pty::ProcessIdentity>,
}

/// What a subscriber of the `device` stream gets.
pub struct DeviceSubscription {
    /// The requests for this device that wait.
    pub reset: pb::DeviceReset,
    /// Each later event. `None`: this subscription ended, because the device
    /// tool is off for this device, or because the subscriber was too slow
    /// for its queue. A new `watch_device` tells which.
    pub events: tokio::sync::mpsc::Receiver<pb::device_event::Event>,
}

/// What a subscriber of the `phone` stream gets (CONTRACTS-26.md section 4).
pub struct PhoneSubscription {
    /// The requests for this phone that wait.
    pub reset: pb::PhoneReset,
    /// Each later event. `None`: this subscription ended, because Phone Bridge
    /// was turned off for this phone or because the subscriber fell behind.
    pub events: tokio::sync::mpsc::Receiver<pb::phone_event::Event>,
}

/// What a subscriber of a `session:` stream gets, taken in one step, so
/// that no event is lost or seen twice. It is sent in the order of the
/// fields.
pub struct SessionSubscription {
    /// `DECODER_VERSION * 65536 + (chat.cuts mod 65536)`.
    pub epoch: u32,
    /// `Some`: the answer is `resume_reset` with this reason and state.
    /// `None`: `resume_current`.
    pub reset: Option<(pb::ResetReason, pb::SessionReset)>,
    /// The stored events that the subscriber does not hold, read from the
    /// journal as they are taken. An error ends the subscription.
    pub replay: tokio::sync::mpsc::Receiver<Result<pb::AgentEvent, EngineError>>,
    /// Transient events for the items that stream now (rule 5).
    pub open: Vec<pb::AgentEvent>,
    /// Every later event, stored and transient.
    pub events: broadcast::Receiver<pb::AgentEvent>,
}

/// What a new subscriber of the `host` stream gets, taken in one step, so
/// that no event is lost or seen twice.
pub struct HostSubscription {
    /// The epoch of the `host` stream: the start count of this engine.
    pub epoch: u32,
    /// The sequence number of the snapshot. The first event of `events` that
    /// the subscriber must apply has `seq + 1`.
    pub seq: u64,
    pub snapshot: pb::HostSnapshot,
    /// Every later event with its sequence number.
    pub events: broadcast::Receiver<(u64, pb::host_event::Event)>,
}

/// One terminal of the registry.
struct Terminal {
    id: String,
    /// The folder as `open_terminal` was given it.
    folder: String,
    created_ms: u64,
    restarts: u32,
    session: TerminalSession,
    /// The last status that was put on the `host` stream.
    status: Status,
    /// Only for this shell and epoch. Never part of the restart record.
    foreground_command: Option<bool>,
    /// Part 2: the workspace, the name, and what a new shell needs to know.
    workspace_id: String,
    name: String,
    folder_private: bool,
    git_login_id: String,
    /// True when the Keeper holds the PTY master of this terminal.
    kept: bool,
}

/// A stored `open_terminal` or `close_terminal` result.
#[derive(Clone)]
struct StoredResult {
    at_ms: u64,
    result: pb::CommandResult,
    /// The store has it. A result is written there once.
    saved: bool,
}

/// Everything that one lock guards.
struct State {
    host_id: String,
    /// The start count of the engine. Also the epoch of `host`.
    starts: u32,
    terminals: HashMap<String, Terminal>,
    results: HashMap<String, StoredResult>,
    host_seq: u64,
    /// The terminals of the `host` snapshot, in the order of section 6.4.
    host_terminals: Vec<pb::TerminalInfo>,
    host_tx: broadcast::Sender<(u64, pb::host_event::Event)>,
    shutting_down: bool,
    /// What part 2 adds to the `host` snapshot: organizations, logins,
    /// projects and workspaces. Its `terminals` stay empty.
    extra: pb::HostSnapshot,
}

struct Inner {
    options: RegistryOptions,
    /// The whole state. A `std` lock so that the synchronous `session` and
    /// `subscribe_host` can read it without an executor.
    state: Mutex<State>,
    /// Held across the whole of `execute`, so that two commands with the
    /// same ID cannot both run (the trap of card E10).
    gate: AsyncMutex<()>,
    /// Serialises the writes of the state file.
    write_lock: AsyncMutex<()>,
    /// The connection to the Keeper. `None`: no Keeper answers now.
    keeper: AsyncMutex<Option<Arc<KeeperClient>>>,
    /// The engine above, when there is one.
    upper: std::sync::OnceLock<Arc<dyn Upper>>,
}

/// The registry. Cheap to clone. All clones are the same registry.
#[derive(Clone)]
pub struct Registry {
    inner: Arc<Inner>,
}

impl Registry {
    /// Reads the state file of `options.paths`, or starts with an empty
    /// state when there is none.
    ///
    /// - Makes the host ID at the first start, and adds 1 to the start count.
    /// - For each terminal that was running: starts a new shell in the same
    ///   folder with the notice of CONTRACTS.md section 7.7, and adds 1 to
    ///   its `restarts`.
    /// - Removes each terminal that had ended. Its log stays on disk.
    /// - Drops stored results that are older than `result_ttl`.
    ///
    /// A state file that cannot be read is an error. It is never replaced by
    /// an empty state.
    pub async fn load(options: RegistryOptions) -> Result<Registry, EngineError> {
        let (loaded, starts, host_id) = match &options.store {
            Some(store) => {
                let (store, paths, ttl) = (store.clone(), options.paths.clone(), options.result_ttl);
                tokio::task::spawn_blocking(move || load_from_store(&store, &paths, ttl))
                    .await
                    .map_err(|error| EngineError::internal("the start of the store did not run", error))??
            }
            None => {
                let (loaded, existed) = read_state_file(&options.paths.state_file()).await?;
                let starts = if existed { loaded.starts.saturating_add(1) } else { 1 };
                let host_id = if existed { loaded.host_id.clone() } else { new_id() };
                (loaded, starts, host_id)
            }
        };
        let now = now_ms();
        let ttl = options.result_ttl.as_millis() as u64;
        let mut results = HashMap::new();
        for record in &loaded.results {
            if now.saturating_sub(record.at_ms) > ttl {
                continue;
            }
            let Some(bytes) = b64_decode(&record.result) else {
                tracing::warn!(command_id = %record.command_id, "a stored command result is not base64 and is dropped");
                continue;
            };
            match pb::CommandResult::decode(bytes.as_slice()) {
                Ok(result) => {
                    results.insert(
                        record.command_id.clone(),
                        StoredResult {
                            at_ms: record.at_ms,
                            result,
                            saved: true,
                        },
                    );
                }
                Err(error) => {
                    tracing::warn!(command_id = %record.command_id, %error, "a stored command result does not parse and is dropped");
                }
            }
        }

        let (host_tx, _) = broadcast::channel(HOST_EVENT_BUFFER);
        let state = State {
            host_id: host_id.clone(),
            starts,
            terminals: HashMap::new(),
            results,
            host_seq: 0,
            host_terminals: Vec::new(),
            host_tx,
            shutting_down: false,
            extra: pb::HostSnapshot::default(),
        };
        let registry = Registry {
            inner: Arc::new(Inner {
                options,
                state: Mutex::new(state),
                gate: AsyncMutex::new(()),
                write_lock: AsyncMutex::new(()),
                keeper: AsyncMutex::new(None),
                upper: std::sync::OnceLock::new(),
            }),
        };
        registry.connect_keeper(true).await;

        for record in loaded.terminals {
            if record.state != "running" {
                continue;
            }
            // The file is from this engine, but a damaged one must not make
            // a terminal with no ID or of 0 by 0.
            let size = limits::MIN_TERMINAL_SIZE..=limits::MAX_TERMINAL_SIZE;
            if !is_valid_id(&record.terminal_id) || !size.contains(&record.cols) || !size.contains(&record.rows) {
                tracing::warn!(terminal_id = %record.terminal_id, "a terminal of the old state has a bad ID or size and is removed");
                continue;
            }
            // First the Keeper: a terminal that it holds goes on with its
            // process (CONTRACTS-2.md section 8.4). Else a new shell.
            match registry.adopt_terminal(&record).await {
                Ok(true) => continue,
                Ok(false) => {}
                Err(error) => {
                    tracing::warn!(terminal_id = %record.terminal_id, %error, "a terminal of the Keeper could not be adopted. It gets a new shell");
                }
            }
            if let Err(error) = registry.restart_terminal(&record).await {
                tracing::warn!(terminal_id = %record.terminal_id, %error, "a terminal of the old state did not start and is removed");
            }
        }
        registry.drop_unknown_from_keeper().await;
        if registry.inner.options.keeper_socket.is_some() {
            tokio::spawn(watch_keeper(Arc::downgrade(&registry.inner)));
        }

        registry.write_state().await;
        Ok(registry)
    }

    /// The ID of this host. It is made once and kept in the state file.
    pub fn host_id(&self) -> String {
        self.lock_state().host_id.clone()
    }

    /// The start count of the engine: the epoch of `host` and of `git:`.
    pub fn epoch(&self) -> u32 {
        self.lock_state().starts
    }

    /// Runs a command and returns its result. A command ID with a stored
    /// result returns that result and does nothing else. Only the results of
    /// `open_terminal` and `close_terminal` are stored (CONTRACTS.md section
    /// 8.1). The table of commands, results and errors is section 8.2.
    pub async fn execute(&self, command: pb::Command) -> pb::CommandResult {
        let gate = self.inner.gate.lock().await;
        let command_id = command.command_id.clone();
        if !is_valid_id(&command_id) {
            return error_result(command_id, EngineError::invalid("the command ID is not a UUID v4"));
        }
        {
            let mut state = self.lock_state();
            if state.shutting_down {
                return error_result(command_id, EngineError::new(pb::ErrorCode::ShuttingDown, "the engine stops"));
            }
            // A result lives for `result_ttl` (CONTRACTS.md section 8.1).
            let ttl = self.inner.options.result_ttl.as_millis() as u64;
            let now = now_ms();
            state.results.retain(|_, stored| now.saturating_sub(stored.at_ms) <= ttl);
            if let Some(stored) = state.results.get(&command_id) {
                return stored.result.clone();
            }
        }
        if let Some(stored) = self.stored_in_store(&command_id).await {
            return stored;
        }
        let Some(body) = command.body else {
            return error_result(command_id, EngineError::invalid("the command has no body"));
        };
        let stored = body.rule().registry_stored;
        let result = match body {
            Body::OpenTerminal(open) => self.open_terminal(command_id.clone(), open).await,
            Body::ResizeTerminal(resize) => self.resize_terminal(command_id.clone(), resize).await,
            Body::CloseTerminal(close) => {
                // The stop sequence of a terminal can take seconds. The other
                // commands of the engine do not wait for it. A second close
                // of the same terminal in that time finds it, stops it again
                // (which waits for the same end) and also answers `done`.
                drop(gate);
                self.close_terminal(command_id.clone(), close).await
            }
            Body::ListTerminals(_) => self.list_terminals(command_id.clone()),
            // The commands of part 2 belong to the engine above the registry
            // (CONTRACTS-2.md section 5). One that reaches this place came to
            // an engine that has no store.
            _ => error_result(
                command_id.clone(),
                EngineError::invalid("this engine has no projects and workspaces"),
            ),
        };
        if stored {
            {
                let mut state = self.lock_state();
                state.results.insert(
                    command_id.clone(),
                    StoredResult {
                        at_ms: now_ms(),
                        result: result.clone(),
                        saved: false,
                    },
                );
            }
            self.write_state().await;
        }
        result
    }

    /// The session of a terminal, for input and for `term:<id>` streams.
    pub fn session(&self, terminal_id: &str) -> Option<TerminalSession> {
        self.lock_state()
            .terminals
            .get(terminal_id)
            .map(|terminal| terminal.session.clone())
    }

    /// Subscribes to the `host` stream.
    pub fn subscribe_host(&self) -> HostSubscription {
        let state = self.lock_state();
        HostSubscription {
            epoch: state.starts,
            seq: state.host_seq,
            snapshot: pb::HostSnapshot {
                terminals: state.host_terminals.clone(),
                ..state.extra.clone()
            },
            // Subscribed while the lock is held, so no event can pass unseen.
            events: state.host_tx.subscribe(),
        }
    }

    /// The host snapshot as it is now, with no subscription: a reader of
    /// the engine itself (the retention of the logs, CONTRACTS-12.md 10.3)
    /// is not a client, so `host_watchers` does not count it.
    pub fn host_snapshot(&self) -> pb::HostSnapshot {
        let state = self.lock_state();
        pb::HostSnapshot {
            terminals: state.host_terminals.clone(),
            ..state.extra.clone()
        }
    }

    /// Sets the engine above the registry. Only the first call counts.
    pub fn set_upper(&self, upper: Arc<dyn Upper>) {
        let _ = self.inner.upper.set(upper);
    }

    pub fn upper(&self) -> Option<Arc<dyn Upper>> {
        self.inner.upper.get().cloned()
    }

    /// One change of part 2 on the `host` stream. `change` gets the part of
    /// the snapshot that part 2 owns, changes it, and returns the event of
    /// that change, or `None` when nothing changed. Both happen in one step,
    /// so a subscriber never sees an event that its snapshot already holds.
    pub fn publish(&self, change: impl FnOnce(&mut pb::HostSnapshot) -> Option<Event>) {
        let mut state = self.lock_state();
        if let Some(event) = change(&mut state.extra) {
            state.host_seq = state.host_seq.saturating_add(1);
            let _ = state.host_tx.send((state.host_seq, event));
        }
    }

    /// True from the start of the planned stop on. A command then answers
    /// `SHUTTING_DOWN` (CONTRACTS.md section 8.1).
    pub fn is_shutting_down(&self) -> bool {
        self.lock_state().shutting_down
    }

    /// The paths of this engine.
    pub fn paths(&self) -> &Paths {
        &self.inner.options.paths
    }

    /// The planned stop: stops every terminal, writes the state file, and
    /// returns. Each terminal keeps its state "running" in the file, so that
    /// the next start gives it a new shell.
    pub async fn shutdown(&self) {
        let _gate = self.inner.gate.lock().await;
        let (sessions, terminals) = {
            let mut state = self.lock_state();
            state.shutting_down = true;
            let sessions: Vec<(TerminalSession, bool)> = state
                .terminals
                .values()
                .map(|terminal| (terminal.session.clone(), terminal.kept))
                .collect();
            (sessions, terminal_records(&state))
        };
        // With a Keeper that holds a terminal: no signal. The session stops
        // reading, logs what it read with the clean-stop marker, and the
        // process lives on for the next engine (CONTRACTS-2.md section 8.3).
        let keeper_alive = match self.keeper().await {
            Some(keeper) => keeper.is_alive().await,
            None => false,
        };
        // All at the same time: ten idle shells take one stop sequence, not ten.
        let mut stops = tokio::task::JoinSet::new();
        for (session, kept) in sessions {
            let detach = kept && keeper_alive && session.status().borrow().state != SessionState::Exited;
            stops.spawn(async move {
                if detach {
                    session.detach().await;
                } else {
                    session.stop().await;
                }
            });
        }
        while stops.join_next().await.is_some() {}
        // The state from before the stop: a terminal that ran then is
        // adopted at the next start, or gets a new process.
        self.write(Some(terminals)).await;
    }

    async fn open_terminal(&self, command_id: String, open: pb::OpenTerminal) -> pb::CommandResult {
        match self.try_open(open).await {
            Ok(info) => ok_terminal(command_id, info),
            Err(error) => error_result(command_id, error),
        }
    }

    async fn try_open(&self, open: pb::OpenTerminal) -> Result<pb::TerminalInfo, EngineError> {
        if !open.workspace_id.is_empty() || !open.folder_token.is_empty() {
            // The engine above the registry turns these into a folder and
            // calls `open`. One that reaches this place has no such engine.
            return Err(EngineError::invalid("this engine has no projects and workspaces"));
        }
        let cwd = resolve_folder(&open.folder)?;
        self.open(OpenSpec {
            folder: open.folder,
            cwd,
            cols: open.cols,
            rows: open.rows,
            ..OpenSpec::default()
        })
        .await
    }

    /// Starts a terminal and puts it on the `host` stream. The engine above
    /// the registry calls this for a terminal of a workspace, of a folder
    /// token or of a GitHub login. Errors: `INVALID_ARGUMENT` (the size),
    /// `NOT_FOUND` (the folder), `SPAWN_FAILED`.
    pub async fn open(&self, spec: OpenSpec) -> Result<pb::TerminalInfo, EngineError> {
        // The engine above calls this without the gate of `execute`.
        if self.is_shutting_down() {
            return Err(EngineError::new(pb::ErrorCode::ShuttingDown, "the engine stops"));
        }
        let (cols, rows) = open_size(spec.cols, spec.rows)?;
        // A path is named in an error only when the client named it itself.
        let shown = if spec.folder.is_empty() || spec.folder_private {
            "the folder of the terminal".to_string()
        } else {
            spec.folder.clone()
        };
        let meta = tokio::fs::metadata(&spec.cwd)
            .await
            .map_err(|error| EngineError::not_found(format!("no folder {shown}: {error}")))?;
        if !meta.is_dir() {
            return Err(EngineError::not_found(format!("{shown} is not a folder")));
        }

        let id = new_id();
        let created_ms = now_ms();
        let mut env = self.environment();
        for (key, value) in &spec.env {
            env.retain(|(name, _)| name != key);
            env.push((key.clone(), value.clone()));
        }
        let spawn = SpawnSpec {
            argv: self.program(),
            cwd: spec.cwd.clone(),
            env,
            cols,
            rows,
        };
        let log_dir = self.inner.options.paths.terminal(&id);
        let session = match TerminalSession::start(spawn, &log_dir, None, self.inner.options.session.clone()).await {
            Ok(session) => session,
            Err(error) => {
                // The log folder of a terminal that never ran has no owner.
                if let Err(io) = tokio::fs::remove_dir_all(&log_dir).await
                    && io.kind() != std::io::ErrorKind::NotFound
                {
                    tracing::warn!(%io, "the log folder of a terminal that did not start cannot be removed");
                }
                return Err(error);
            }
        };
        let kept = self.keep(&id, &session).await;
        let status = session.status().borrow().clone();
        let terminal = Terminal {
            id: id.clone(),
            // For a folder token this is the real path: a new shell after an
            // engine start needs it. It is never sent (`Terminal::info`).
            folder: if spec.folder_private {
                spec.cwd.to_string_lossy().into_owned()
            } else {
                spec.folder.clone()
            },
            created_ms,
            restarts: 0,
            session: session.clone(),
            status: status.clone(),
            foreground_command: None,
            workspace_id: spec.workspace_id,
            name: spec.name,
            folder_private: spec.folder_private,
            git_login_id: spec.git_login_id,
            kept,
        };
        let info = terminal.info(&status);
        let stopping = {
            let mut state = self.lock_state();
            if state.shutting_down {
                true
            } else {
                state.terminals.insert(id.clone(), terminal);
                publish_terminal(&mut state, info.clone());
                false
            }
        };
        if stopping {
            // The stop began while the shell started. The stop took its
            // list of terminals already, so this one must end here.
            session.stop().await;
            if kept {
                self.forget(&id).await;
            }
            return Err(EngineError::new(pb::ErrorCode::ShuttingDown, "the engine stops"));
        }
        self.watch(id.clone(), session.clone());
        // The store has the terminal with its process before the first
        // command after this one: a crash right now must find it.
        self.write_state().await;
        Ok(info)
    }

    /// Closes a terminal for the engine above the registry (a workspace
    /// that is discarded). A terminal that is not there is no error.
    pub async fn close(&self, terminal_id: &str) {
        let _ = self
            .close_terminal(
                new_id(),
                pb::CloseTerminal {
                    terminal_id: terminal_id.to_string(),
                },
            )
            .await;
        self.write_state().await;
    }

    /// The IDs of the terminals of a workspace.
    pub fn terminals_of(&self, workspace_id: &str) -> Vec<String> {
        let state = self.lock_state();
        state
            .terminals
            .values()
            .filter(|terminal| terminal.workspace_id == workspace_id)
            .map(|terminal| terminal.id.clone())
            .collect()
    }

    /// Called by the machine watch on a blocking worker. No kernel reads
    /// under the lock and no sessions kept alive while sampling.
    pub fn sample_foreground_commands(&self) {
        let shells: Vec<_> = {
            let state = self.lock_state();
            if state.shutting_down {
                return;
            }
            state
                .terminals
                .values()
                .filter(|terminal| terminal.status.state == SessionState::Running)
                .map(|terminal| (terminal.id.clone(), terminal.status.epoch, terminal.session.process()))
                .collect()
        };
        for (id, epoch, shell) in shells {
            let foreground = procinfo::foreground_command(shell).unwrap_or_else(|error| {
                tracing::debug!(cause = ?error.kind(), "terminal foreground group unavailable");
                None
            });
            self.apply_foreground_command(&id, epoch, shell, foreground);
        }
    }

    fn apply_foreground_command(&self, id: &str, epoch: u32, shell: ProcessIdentity, foreground: Option<bool>) {
        let mut state = self.lock_state();
        if state.shutting_down {
            return;
        }
        let Some(terminal) = state.terminals.get_mut(id) else { return };
        if terminal.foreground_command == foreground
            || terminal.session.process() != shell
            || terminal.status.state != SessionState::Running
            || terminal.status.epoch != epoch
        {
            return;
        }
        // The status watcher may not have published a recent exit yet.
        let status = terminal.session.status();
        let live = status.borrow();
        if live.state != SessionState::Running || live.epoch != epoch {
            return;
        }
        terminal.foreground_command = foreground;
        let info = terminal.info(&terminal.status);
        publish_terminal(&mut state, info);
    }

    /// The shell of each terminal that belongs to a workspace, with the ID
    /// of the workspace: the roots of the process trees of CONTRACTS-6.md
    /// 11.1. A shell that ended is left out, also when the system gave its
    /// ID to another process since: the start time must still be the same.
    pub fn workspace_processes(&self) -> Vec<(String, u32)> {
        let shells: Vec<(String, ProcessIdentity)> = {
            let state = self.lock_state();
            state
                .terminals
                .values()
                .filter(|terminal| !terminal.workspace_id.is_empty())
                .map(|terminal| (terminal.workspace_id.clone(), terminal.session.process()))
                .collect()
        };
        shells
            .into_iter()
            .filter(|(_, shell)| shell.start_time != 0 && procinfo::start_time(shell.pid).is_ok_and(|now| now == shell.start_time))
            .map(|(workspace_id, shell)| (workspace_id, shell.pid))
            .collect()
    }

    /// How many subscribers the `host` stream has now.
    pub fn host_watchers(&self) -> usize {
        self.lock_state().host_tx.receiver_count()
    }

    /// True while a Keeper holds the terminals of this engine.
    pub async fn has_keeper(&self) -> bool {
        self.keeper().await.is_some()
    }

    /// The same, for code that cannot wait. While the connection is in
    /// use (a request to the Keeper runs), there is a Keeper.
    pub fn has_keeper_now(&self) -> bool {
        self.inner.keeper.try_lock().map(|keeper| keeper.is_some()).unwrap_or(true)
    }

    /// Takes a terminal that the Keeper holds. `Ok(false)`: the Keeper has
    /// none, or there is no Keeper.
    async fn adopt_terminal(&self, record: &TerminalRecord) -> Result<bool, EngineError> {
        let Some(keeper) = self.keeper().await else {
            return Ok(false);
        };
        let internal = |error: crate::keeper::KeeperError| EngineError::internal("the Keeper", error);
        if record.pid == 0 || record.pid_start == 0 {
            // No process is known for it: it cannot be checked. Let go of it.
            keeper.drop_id(&record.terminal_id).await.map_err(internal)?;
            return Ok(false);
        }
        let Some(master) = keeper.take(&record.terminal_id).await.map_err(internal)? else {
            return Ok(false);
        };
        let process = ProcessIdentity {
            pid: record.pid,
            start_time: record.pid_start,
        };
        let log_dir = self.inner.options.paths.terminal(&record.terminal_id);
        let session = match TerminalSession::adopt(
            master,
            process,
            record.cols,
            record.rows,
            &log_dir,
            self.inner.options.session.clone(),
        )
        .await
        {
            Ok(session) => session,
            Err(error) => {
                // What the Keeper gave is not our terminal. It must not stay there.
                keeper.drop_id(&record.terminal_id).await.map_err(internal)?;
                return Err(error);
            }
        };
        let status = session.status().borrow().clone();
        let terminal = Terminal {
            id: record.terminal_id.clone(),
            folder: record.folder.clone(),
            created_ms: record.created_ms,
            // The same process: nothing started again.
            restarts: record.restarts,
            session: session.clone(),
            status: status.clone(),
            foreground_command: None,
            workspace_id: record.workspace_id.clone(),
            name: record.name.clone(),
            folder_private: record.folder_private,
            git_login_id: record.git_login_id.clone(),
            kept: true,
        };
        let info = terminal.info(&status);
        {
            let mut state = self.lock_state();
            state.terminals.insert(record.terminal_id.clone(), terminal);
            push_host_terminal(&mut state, info);
        }
        self.watch(record.terminal_id.clone(), session);
        Ok(true)
    }

    async fn restart_terminal(&self, record: &TerminalRecord) -> Result<(), EngineError> {
        // A terminal of a workspace or of a login starts where the engine
        // above says, with its variables. Any other in its folder.
        let special = !record.workspace_id.is_empty() || !record.git_login_id.is_empty();
        let (cwd, extra) = match (&self.inner.options.restart_place, special) {
            (Some(place), true) => place(&record.to_row())?,
            _ => (resolve_folder(&record.folder)?, Vec::new()),
        };
        let shown = if record.folder_private || special {
            "the folder of the terminal".to_string()
        } else {
            record.folder.clone()
        };
        let meta = tokio::fs::metadata(&cwd)
            .await
            .map_err(|error| EngineError::not_found(format!("no folder {shown}: {error}")))?;
        if !meta.is_dir() {
            return Err(EngineError::not_found(format!("{shown} is not a folder")));
        }

        let mut env = self.environment();
        for (key, value) in extra {
            env.retain(|(name, _)| *name != key);
            env.push((key, value));
        }
        let spec = SpawnSpec {
            argv: self.program(),
            cwd,
            env,
            cols: record.cols,
            rows: record.rows,
        };
        let log_dir = self.inner.options.paths.terminal(&record.terminal_id);
        let session = TerminalSession::start(spec, &log_dir, Some("host restarted"), self.inner.options.session.clone()).await?;
        let kept = self.keep(&record.terminal_id, &session).await;
        let status = session.status().borrow().clone();
        let terminal = Terminal {
            id: record.terminal_id.clone(),
            folder: record.folder.clone(),
            created_ms: record.created_ms,
            restarts: record.restarts.saturating_add(1),
            session: session.clone(),
            status: status.clone(),
            foreground_command: None,
            workspace_id: record.workspace_id.clone(),
            name: record.name.clone(),
            folder_private: record.folder_private,
            git_login_id: record.git_login_id.clone(),
            kept,
        };
        let info = terminal.info(&status);
        {
            let mut state = self.lock_state();
            state.terminals.insert(record.terminal_id.clone(), terminal);
            push_host_terminal(&mut state, info);
        }
        self.watch(record.terminal_id.clone(), session);
        Ok(())
    }

    async fn resize_terminal(&self, command_id: String, resize: pb::ResizeTerminal) -> pb::CommandResult {
        let session = {
            let state = self.lock_state();
            state.terminals.get(&resize.terminal_id).map(|terminal| terminal.session.clone())
        };
        let Some(session) = session else {
            return error_result(command_id, EngineError::not_found(format!("no terminal {}", resize.terminal_id)));
        };
        let Some((cols, rows)) = resize_size(resize.cols, resize.rows) else {
            return error_result(
                command_id,
                EngineError::invalid(format!(
                    "a terminal of {} by {} is outside {} to {}",
                    resize.cols,
                    resize.rows,
                    limits::MIN_TERMINAL_SIZE,
                    limits::MAX_TERMINAL_SIZE
                )),
            );
        };
        match session.resize(cols, rows).await {
            Ok(()) => {
                let status = session.status().borrow().clone();
                let info = {
                    let state = self.lock_state();
                    state.terminals.get(&resize.terminal_id).map(|terminal| terminal.info(&status))
                };
                // Publishes the upsert and writes the file when the size changed.
                self.apply_status(&resize.terminal_id, status).await;
                match info {
                    Some(info) => ok_terminal(command_id, info),
                    // Closed by another connection in this very moment.
                    None => error_result(command_id, EngineError::not_found(format!("no terminal {}", resize.terminal_id))),
                }
            }
            Err(error) => error_result(command_id, error),
        }
    }

    async fn close_terminal(&self, command_id: String, close: pb::CloseTerminal) -> pb::CommandResult {
        let session = {
            let state = self.lock_state();
            state.terminals.get(&close.terminal_id).map(|terminal| terminal.session.clone())
        };
        let Some(session) = session else {
            return error_result(command_id, EngineError::not_found(format!("no terminal {}", close.terminal_id)));
        };
        session.stop().await;
        self.forget(&close.terminal_id).await;
        {
            let mut state = self.lock_state();
            if state.terminals.remove(&close.terminal_id).is_some() {
                state.host_terminals.retain(|terminal| terminal.terminal_id != close.terminal_id);
                state.host_seq = state.host_seq.saturating_add(1);
                let _ = state.host_tx.send((
                    state.host_seq,
                    Event::TerminalRemoved(pb::TerminalRemoved {
                        terminal_id: close.terminal_id.clone(),
                    }),
                ));
            }
        }
        ok_done(command_id)
    }

    fn list_terminals(&self, command_id: String) -> pb::CommandResult {
        let state = self.lock_state();
        let mut terminals: Vec<pb::TerminalInfo> = state.terminals.values().map(info_of).collect();
        terminals.sort_by(|a, b| (a.created_ms, &a.terminal_id).cmp(&(b.created_ms, &b.terminal_id)));
        pb::CommandResult {
            command_id,
            result: Some(Outcome::Terminals(pb::TerminalList { terminals })),
        }
    }

    /// Spawns the task of section 6.4: it puts each change of the status on
    /// the `host` stream and ends when the terminal is closed.
    fn watch(&self, id: String, session: TerminalSession) {
        let registry = self.clone();
        let status = session.status();
        let closed = session.closed();
        tokio::spawn(watch_terminal(registry, id, status, closed));
    }

    /// Puts one status change on the `host` stream. The file is written only
    /// when something that it records changed, and never while the engine
    /// stops (the stop writes its own file).
    async fn apply_status(&self, id: &str, now: Status) {
        let write = {
            let mut state = self.lock_state();
            let Some(terminal) = state.terminals.get_mut(id) else {
                return;
            };
            if terminal.status == now {
                return;
            }
            let persisted = terminal.status.state != now.state || (terminal.status.cols, terminal.status.rows) != (now.cols, now.rows);
            let ended = now.state == SessionState::Exited && terminal.status.state != SessionState::Exited && terminal.kept;
            if ended {
                terminal.kept = false;
            }
            if now.state != SessionState::Running || terminal.status.epoch != now.epoch {
                terminal.foreground_command = None;
            }
            terminal.status = now.clone();
            let info = terminal.info(&now);
            publish_terminal(&mut state, info);
            (persisted && !state.shutting_down, ended)
        };
        let (write, ended) = write;
        if ended {
            // The process is gone: the Keeper lets go of its terminal, or
            // the descriptor would be held for ever (CONTRACTS-2.md 8.3).
            self.forget(id).await;
        }
        if write {
            self.write_state().await;
        }
    }

    /// Writes the state file. The state is read after the write lock is
    /// taken, so two writers can never store the older state last.
    async fn write_state(&self) {
        self.write(None).await;
    }

    /// Writes `terminals`, or those of this moment when there are none, with
    /// the stored results: to the store when the registry has one, else to
    /// the state file.
    async fn write(&self, terminals: Option<Vec<TerminalRecord>>) {
        let _writing = self.inner.write_lock.lock().await;
        if let Some(store) = self.inner.options.store.clone() {
            self.write_to_store(store, terminals).await;
            return;
        }
        let data = {
            let state = self.lock_state();
            let terminals = terminals.unwrap_or_else(|| terminal_records(&state));
            collect(&state, terminals)
        };
        let bytes = match serde_json::to_vec_pretty(&data) {
            Ok(bytes) => bytes,
            Err(error) => {
                tracing::error!(%error, "the state file cannot be made");
                return;
            }
        };
        let dir = self.inner.options.paths.state();
        let file = self.inner.options.paths.state_file();
        let tmp = dir.join("engine.json.tmp");
        match tokio::task::spawn_blocking(move || write_atomic(&dir, &tmp, &file, &bytes)).await {
            Ok(Ok(())) => {}
            Ok(Err(error)) => tracing::error!(%error, "the state file cannot be written"),
            Err(error) => tracing::error!(%error, "the state file task did not run"),
        }
    }

    /// Makes the store hold the terminals, and the results that it does not
    /// have yet. On a blocking thread: SQLite waits for the disk.
    async fn write_to_store(&self, store: SharedStore, terminals: Option<Vec<TerminalRecord>>) {
        let (rows, results) = {
            let state = self.lock_state();
            let terminals = terminals.unwrap_or_else(|| terminal_records(&state));
            let rows: Vec<TerminalRow> = terminals.iter().map(TerminalRecord::to_row).collect();
            let results: Vec<(String, u64, Vec<u8>)> = state
                .results
                .iter()
                .filter(|(_, stored)| !stored.saved)
                .map(|(command_id, stored)| (command_id.clone(), stored.at_ms, stored.result.encode_to_vec()))
                .collect();
            (rows, results)
        };
        let written = tokio::task::spawn_blocking(move || {
            let store = store
                .lock()
                .map_err(|_| EngineError::internal("the store", "its lock is poisoned"))?;
            store.sync_terminals(&rows, &results)?;
            Ok::<_, EngineError>(results)
        })
        .await;
        match written {
            Ok(Ok(results)) => {
                let mut state = self.lock_state();
                for (command_id, ..) in results {
                    if let Some(stored) = state.results.get_mut(&command_id) {
                        stored.saved = true;
                    }
                }
            }
            Ok(Err(error)) => tracing::error!(%error, "the terminals cannot be written to the store"),
            Err(error) => tracing::error!(%error, "the write of the terminals to the store did not run"),
        }
    }

    /// A result that an engine before this one stored.
    async fn stored_in_store(&self, command_id: &str) -> Option<pb::CommandResult> {
        let store = self.inner.options.store.clone()?;
        let ttl = self.inner.options.result_ttl.as_millis() as u64;
        let command_id = command_id.to_string();
        let read = tokio::task::spawn_blocking(move || {
            let store = store
                .lock()
                .map_err(|_| EngineError::internal("the store", "its lock is poisoned"))?;
            Ok::<_, EngineError>(store.stored_result(&command_id, now_ms(), ttl)?)
        })
        .await;
        match read {
            Ok(Ok(Some(bytes))) => pb::CommandResult::decode(bytes.as_slice()).ok(),
            Ok(Ok(None)) => None,
            Ok(Err(error)) => {
                tracing::warn!(%error, "a stored command result cannot be read from the store");
                None
            }
            Err(error) => {
                tracing::warn!(%error, "the read of a stored command result did not run");
                None
            }
        }
    }

    // ---------------------------------------------------------- the Keeper

    /// The connection to the Keeper, when one answers.
    async fn keeper(&self) -> Option<Arc<KeeperClient>> {
        self.inner.keeper.lock().await.clone()
    }

    /// Connects to the Keeper of this root. No Keeper is no error: the
    /// terminals then end with the engine, as in part 1. `report` false: a
    /// failure is a debug line only.
    async fn connect_keeper(&self, report: bool) -> bool {
        let Some(socket) = &self.inner.options.keeper_socket else {
            return false;
        };
        match KeeperClient::connect(socket).await {
            Ok(client) => {
                *self.inner.keeper.lock().await = Some(Arc::new(client));
                tracing::info!("a Keeper holds the terminals of this engine");
                true
            }
            // The watch tries again every `KEEPER_RETRY`. At info, each try
            // was one line, 95% of the log of test 13.
            Err(error) if report => {
                tracing::info!(%error, "no Keeper answers. The terminals end with the engine");
                false
            }
            Err(error) => {
                tracing::debug!(%error, "no Keeper answers yet");
                false
            }
        }
    }

    /// Gives the PTY master of a terminal to the Keeper. False: no Keeper,
    /// or it refused. The terminal is then a terminal of part 1.
    async fn keep(&self, id: &str, session: &TerminalSession) -> bool {
        let Some(keeper) = self.keeper().await else {
            return false;
        };
        let master = match session.master() {
            Ok(master) => master,
            Err(error) => {
                tracing::warn!(%error, terminal_id = id, "the terminal has no descriptor for the Keeper");
                return false;
            }
        };
        use std::os::fd::AsFd;
        match keeper.put(id, master.as_fd()).await {
            Ok(()) => true,
            Err(error) => {
                tracing::warn!(%error, terminal_id = id, "the Keeper did not take the terminal. It ends with the engine");
                false
            }
        }
    }

    /// The Keeper closes its descriptor of this terminal.
    async fn forget(&self, id: &str) {
        if let Some(keeper) = self.keeper().await
            && let Err(error) = keeper.drop_id(id).await
        {
            tracing::warn!(%error, terminal_id = id, "the Keeper did not drop a terminal");
        }
    }

    /// At a start: what the Keeper holds and this engine does not know is
    /// dropped. A leaked descriptor would use up the PTYs of the whole Mac.
    async fn drop_unknown_from_keeper(&self) {
        let Some(keeper) = self.keeper().await else {
            return;
        };
        let held = match keeper.list().await {
            Ok(held) => held,
            Err(error) => {
                tracing::warn!(%error, "the Keeper did not list what it holds");
                return;
            }
        };
        let known: Vec<String> = {
            let state = self.lock_state();
            state
                .terminals
                .values()
                .filter(|terminal| terminal.kept)
                .map(|terminal| terminal.id.clone())
                .collect()
        };
        for id in held.iter().filter(|id| !known.contains(id)) {
            tracing::warn!(terminal_id = %id, "the Keeper held a terminal that this engine does not know. It is dropped");
            self.forget(id).await;
        }
    }

    /// After the Keeper died and came back: every terminal that runs is
    /// given to it again (CONTRACTS-2.md section 8.3).
    async fn keep_all_again(&self) {
        let running: Vec<(String, TerminalSession)> = {
            let state = self.lock_state();
            state
                .terminals
                .values()
                .filter(|terminal| terminal.status.state != SessionState::Exited)
                .map(|terminal| (terminal.id.clone(), terminal.session.clone()))
                .collect()
        };
        for (id, session) in running {
            let kept = self.keep(&id, &session).await;
            if let Some(terminal) = self.lock_state().terminals.get_mut(&id) {
                terminal.kept = kept;
            }
        }
    }

    fn program(&self) -> Vec<String> {
        if !self.inner.options.shell.is_empty() {
            return self.inner.options.shell.clone();
        }
        match std::env::var("SHELL") {
            Ok(shell) if !shell.is_empty() => vec![shell, "-l".to_string()],
            _ => vec!["/bin/sh".to_string(), "-l".to_string()],
        }
    }

    /// The environment of the engine, plus the four of section 7.2.
    fn environment(&self) -> Vec<(String, String)> {
        let mut env: Vec<(String, String)> = std::env::vars_os()
            .map(|(key, value)| (key.to_string_lossy().into_owned(), value.to_string_lossy().into_owned()))
            .collect();
        let set = |env: &mut Vec<(String, String)>, key: &str, value: &str| {
            env.retain(|(name, _)| name != key);
            env.push((key.to_string(), value.to_string()));
        };
        let lang_set = env.iter().any(|(name, _)| name == "LANG");
        set(&mut env, "TERM", "xterm-256color");
        set(&mut env, "COLORTERM", "truecolor");
        set(&mut env, "TERM_PROGRAM", "Bastion");
        if !lang_set {
            env.push(("LANG".to_string(), "en_US.UTF-8".to_string()));
        }
        env
    }

    fn lock_state(&self) -> MutexGuard<'_, State> {
        self.inner.state.lock().unwrap_or_else(|poisoned| poisoned.into_inner())
    }
}

/// Watches the Keeper for as long as the registry lives: when it is gone,
/// tries to reach it again every `KEEPER_RETRY` and gives it every terminal.
async fn watch_keeper(inner: std::sync::Weak<Inner>) {
    loop {
        tokio::time::sleep(limits::KEEPER_RETRY).await;
        let Some(inner) = inner.upgrade() else {
            return;
        };
        let registry = Registry { inner };
        if registry.lock_state().shutting_down {
            return;
        }
        let alive = match registry.keeper().await {
            Some(keeper) => keeper.is_alive().await,
            None => false,
        };
        if alive {
            continue;
        }
        let had_one = registry.inner.keeper.lock().await.take().is_some();
        if had_one {
            tracing::warn!("the Keeper is gone. Until it is back, the terminals would end with the engine");
            for terminal in registry.lock_state().terminals.values_mut() {
                terminal.kept = false;
            }
        }
        if registry.connect_keeper(had_one).await {
            registry.keep_all_again().await;
        }
    }
}

/// Reads the state file of part 1. `(empty, false)` when there is none.
async fn read_state_file(path: &Path) -> Result<(StateFileData, bool), EngineError> {
    match tokio::fs::read(path).await {
        Ok(raw) => {
            let data: StateFileData =
                serde_json::from_slice(&raw).map_err(|error| EngineError::internal("the state file does not parse", error))?;
            // A file of a newer engine is never read by guesswork, and
            // never written over.
            if data.version != 1 {
                return Err(EngineError::internal(
                    "the state file",
                    format!("it has version {}, and this engine reads version 1", data.version),
                ));
            }
            Ok((data, true))
        }
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok((StateFileData::empty(), false)),
        Err(error) => Err(EngineError::internal("the state file cannot be read", error)),
    }
}

/// The start of an engine with a store (CONTRACTS-2.md section 2): moves the
/// state file of part 1 into the store one time, counts the start, and
/// gives the terminals of the store. The stored results stay in the store.
/// It reads and moves files: the caller runs it on a blocking thread.
fn load_from_store(store: &SharedStore, paths: &Paths, result_ttl: Duration) -> Result<(StateFileData, u32, String), EngineError> {
    let poisoned = || EngineError::internal("the store", "its lock is poisoned");
    let store = store.lock().map_err(|_| poisoned())?;
    let state_file = paths.state_file();
    if store.engine_value("host_id")?.is_none() {
        match std::fs::read(&state_file) {
            Ok(raw) => {
                let data: StateFileData =
                    serde_json::from_slice(&raw).map_err(|error| EngineError::internal("the state file does not parse", error))?;
                if data.version != 1 {
                    return Err(EngineError::internal(
                        "the state file",
                        format!("it has version {}, and this engine reads version 1", data.version),
                    ));
                }
                let terminals: Vec<TerminalRow> = data.terminals.iter().map(TerminalRecord::to_row).collect();
                let results: Vec<(String, u64, Vec<u8>)> = data
                    .results
                    .iter()
                    .filter_map(|record| Some((record.command_id.clone(), record.at_ms, b64_decode(&record.result)?)))
                    .collect();
                if store.import_state(&data.host_id, u64::from(data.starts), &terminals, &results)? {
                    // From now on the store is the truth. The file stays
                    // under another name, and is never read again.
                    std::fs::rename(&state_file, paths.state_file_moved())
                        .map_err(|error| EngineError::internal("the state file could not be moved aside", error))?;
                    tracing::info!(terminals = terminals.len(), "the state file of part 1 moved into the store");
                }
            }
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
            Err(error) => return Err(EngineError::internal("the state file cannot be read", error)),
        }
    }
    let host_id = match store.engine_value("host_id")? {
        Some(host_id) => host_id,
        None => {
            let host_id = new_id();
            store.set_engine_value("host_id", &host_id)?;
            host_id
        }
    };
    let starts = u32::try_from(store.count_start()?).unwrap_or(u32::MAX);
    store.prune_results(now_ms(), result_ttl.as_millis() as u64)?;
    let terminals = store.terminals()?.into_iter().map(TerminalRecord::from_row).collect();
    let data = StateFileData {
        version: 1,
        host_id: host_id.clone(),
        starts,
        terminals,
        results: Vec::new(),
    };
    Ok((data, starts, host_id))
}

/// The task of one terminal: the status changes of section 6.4.
async fn watch_terminal(registry: Registry, id: String, mut status: WatchReceiver<Status>, mut closed: WatchReceiver<bool>) {
    // The process may have changed before this task ran. The first compare
    // catches it, for example a shell that ended at once.
    let first = status.borrow_and_update().clone();
    registry.apply_status(&id, first).await;
    loop {
        tokio::select! {
            changed = status.changed() => {
                if changed.is_err() {
                    return;
                }
                let now = status.borrow_and_update().clone();
                registry.apply_status(&id, now).await;
            }
            changed = closed.changed() => {
                if changed.is_err() || *closed.borrow() {
                    return;
                }
            }
        }
    }
}

fn publish_terminal(state: &mut State, info: pb::TerminalInfo) {
    push_host_terminal(state, info.clone());
    state.host_seq = state.host_seq.saturating_add(1);
    let _ = state.host_tx.send((state.host_seq, Event::TerminalUpserted(info)));
}

/// Adds or replaces the terminal of the `host` snapshot and keeps its order.
fn push_host_terminal(state: &mut State, info: pb::TerminalInfo) {
    match state
        .host_terminals
        .iter_mut()
        .find(|terminal| terminal.terminal_id == info.terminal_id)
    {
        Some(slot) => *slot = info,
        None => state.host_terminals.push(info),
    }
    state
        .host_terminals
        .sort_by(|a, b| (a.created_ms, &a.terminal_id).cmp(&(b.created_ms, &b.terminal_id)));
}

/// The `TerminalInfo` of a terminal from its last known status.
fn info_of(terminal: &Terminal) -> pb::TerminalInfo {
    let status = terminal.session.status();
    let now = status.borrow();
    terminal.info(&now)
}

impl Terminal {
    /// What the `host` stream says about this terminal with this status.
    fn info(&self, status: &Status) -> pb::TerminalInfo {
        pb::TerminalInfo {
            terminal_id: self.id.clone(),
            title: status.title.clone(),
            // A folder that came from a folder token, and the folder of a
            // workspace, are never sent (CONTRACTS-2.md section 5.3).
            folder: if self.folder_private || !self.workspace_id.is_empty() {
                String::new()
            } else {
                self.folder.clone()
            },
            state: state_pb(status.state) as i32,
            epoch: status.epoch,
            cols: u32::from(status.cols),
            rows: u32::from(status.rows),
            created_ms: self.created_ms,
            exit: status.exit.clone().map(exit_pb),
            restarts: self.restarts,
            workspace_id: self.workspace_id.clone(),
            name: self.name.clone(),
            foreground_command: if status.state == SessionState::Running && self.status.epoch == status.epoch {
                self.foreground_command
            } else {
                None
            },
        }
    }
}

fn state_pb(state: SessionState) -> pb::TerminalState {
    match state {
        SessionState::Starting => pb::TerminalState::Starting,
        SessionState::Running => pb::TerminalState::Running,
        SessionState::Exited => pb::TerminalState::Exited,
    }
}

fn exit_pb(exit: ExitStatus) -> pb::ExitStatus {
    let how = match exit {
        ExitStatus::Code(code) => pb::exit_status::How::Code(code),
        ExitStatus::Signal(name) => pb::exit_status::How::Signal(name),
        ExitStatus::Unknown => pb::exit_status::How::Unknown(true),
    };
    pb::ExitStatus { how: Some(how) }
}

fn ok_terminal(command_id: String, info: pb::TerminalInfo) -> pb::CommandResult {
    pb::CommandResult {
        command_id,
        result: Some(Outcome::Terminal(info)),
    }
}

fn ok_done(command_id: String) -> pb::CommandResult {
    pb::CommandResult {
        command_id,
        result: Some(Outcome::Done(pb::Done {})),
    }
}

fn error_result(command_id: String, error: EngineError) -> pb::CommandResult {
    pb::CommandResult {
        command_id,
        result: Some(Outcome::Error(error.to_pb())),
    }
}

/// The size of a new terminal. 0 and 0 mean the default (section 8.2).
fn open_size(cols: u32, rows: u32) -> Result<(u16, u16), EngineError> {
    if cols == 0 && rows == 0 {
        return Ok((limits::DEFAULT_COLS, limits::DEFAULT_ROWS));
    }
    in_size(cols, rows).ok_or_else(|| {
        EngineError::invalid(format!(
            "a terminal of {cols} by {rows} is outside {} to {}",
            limits::MIN_TERMINAL_SIZE,
            limits::MAX_TERMINAL_SIZE
        ))
    })
}

/// The size of a resize, or `None` outside the limits.
fn resize_size(cols: u32, rows: u32) -> Option<(u16, u16)> {
    in_size(cols, rows)
}

fn in_size(cols: u32, rows: u32) -> Option<(u16, u16)> {
    let range = u32::from(limits::MIN_TERMINAL_SIZE)..=u32::from(limits::MAX_TERMINAL_SIZE);
    (range.contains(&cols) && range.contains(&rows)).then_some((cols as u16, rows as u16))
}

/// The `~` step of section 8.2. `~` and `~/x` start at the home folder.
/// Anything else must be absolute.
fn resolve_folder(text: &str) -> Result<PathBuf, EngineError> {
    if text.is_empty() {
        return home();
    }
    if text == "~" {
        return home();
    }
    if let Some(rest) = text.strip_prefix("~/") {
        return Ok(home()?.join(rest));
    }
    if text.starts_with('/') {
        return Ok(PathBuf::from(text));
    }
    Err(EngineError::invalid(format!("the folder is not absolute: {text}")))
}

fn home() -> Result<PathBuf, EngineError> {
    std::env::var_os("HOME")
        .filter(|value| !value.is_empty())
        .map(PathBuf::from)
        .ok_or_else(|| EngineError::not_found("the home folder is not known"))
}

fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|elapsed| elapsed.as_millis() as u64)
        .unwrap_or(0)
}

/// The JSON of `CONTRACTS.md` section 8.3.
#[derive(Serialize, Deserialize)]
struct StateFileData {
    version: u32,
    host_id: String,
    starts: u32,
    terminals: Vec<TerminalRecord>,
    results: Vec<ResultRecord>,
}

impl StateFileData {
    fn empty() -> StateFileData {
        StateFileData {
            version: 1,
            host_id: String::new(),
            starts: 0,
            terminals: Vec::new(),
            results: Vec::new(),
        }
    }
}

#[derive(Serialize, Deserialize, Default)]
struct TerminalRecord {
    terminal_id: String,
    folder: String,
    cols: u16,
    rows: u16,
    created_ms: u64,
    restarts: u32,
    state: String,
    // Part 2. A state file of part 1 has none of them, and one that this
    // engine writes with no store leaves the empty ones out.
    #[serde(default, skip_serializing_if = "String::is_empty")]
    workspace_id: String,
    #[serde(default, skip_serializing_if = "String::is_empty")]
    name: String,
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    folder_private: bool,
    #[serde(default, skip_serializing_if = "String::is_empty")]
    git_login_id: String,
    /// The process, for adoption. Never in the state file: only the store
    /// keeps it.
    #[serde(skip)]
    pid: u32,
    #[serde(skip)]
    pid_start: u64,
}

impl TerminalRecord {
    fn from_row(row: TerminalRow) -> TerminalRecord {
        TerminalRecord {
            terminal_id: row.terminal_id,
            folder: row.folder,
            cols: row.cols,
            rows: row.rows,
            created_ms: row.created_ms,
            restarts: row.restarts,
            state: if row.running { "running" } else { "exited" }.to_string(),
            workspace_id: row.workspace_id,
            name: row.name,
            folder_private: row.folder_private,
            git_login_id: row.git_login_id,
            pid: row.pid,
            pid_start: row.pid_start,
        }
    }

    fn to_row(&self) -> TerminalRow {
        TerminalRow {
            terminal_id: self.terminal_id.clone(),
            workspace_id: self.workspace_id.clone(),
            name: self.name.clone(),
            folder: self.folder.clone(),
            folder_private: self.folder_private,
            git_login_id: self.git_login_id.clone(),
            cols: self.cols,
            rows: self.rows,
            created_ms: self.created_ms,
            restarts: self.restarts,
            running: self.state == "running",
            pid: self.pid,
            pid_start: self.pid_start,
        }
    }
}

#[derive(Serialize, Deserialize)]
struct ResultRecord {
    command_id: String,
    at_ms: u64,
    result: String,
}

/// The terminals of `state` as the state file and the store keep them.
fn terminal_records(state: &State) -> Vec<TerminalRecord> {
    let mut terminals: Vec<TerminalRecord> = state
        .terminals
        .values()
        .map(|terminal| TerminalRecord {
            terminal_id: terminal.id.clone(),
            folder: terminal.folder.clone(),
            cols: terminal.status.cols,
            rows: terminal.status.rows,
            created_ms: terminal.created_ms,
            restarts: terminal.restarts,
            state: match terminal.status.state {
                SessionState::Exited => "exited".to_string(),
                _ => "running".to_string(),
            },
            workspace_id: terminal.workspace_id.clone(),
            name: terminal.name.clone(),
            folder_private: terminal.folder_private,
            git_login_id: terminal.git_login_id.clone(),
            pid: terminal.session.process().pid,
            pid_start: terminal.session.process().start_time,
        })
        .collect();
    terminals.sort_by(|a, b| (a.created_ms, &a.terminal_id).cmp(&(b.created_ms, &b.terminal_id)));
    terminals
}

/// The state file with `terminals`.
fn collect(state: &State, terminals: Vec<TerminalRecord>) -> StateFileData {
    let results = state
        .results
        .iter()
        .map(|(command_id, stored)| ResultRecord {
            command_id: command_id.clone(),
            at_ms: stored.at_ms,
            result: b64_encode(&stored.result.encode_to_vec()),
        })
        .collect();
    StateFileData {
        version: 1,
        host_id: state.host_id.clone(),
        starts: state.starts,
        terminals,
        results,
    }
}

/// Writes the file to a temporary file and renames it over the old one.
fn write_atomic(dir: &Path, tmp: &Path, file: &Path, bytes: &[u8]) -> std::io::Result<()> {
    std::fs::create_dir_all(dir)?;
    std::fs::set_permissions(dir, std::fs::Permissions::from_mode(0o700))?;
    {
        let mut handle = std::fs::OpenOptions::new()
            .write(true)
            .create(true)
            .truncate(true)
            .mode(0o600)
            .open(tmp)?;
        handle.write_all(bytes)?;
        handle.sync_all()?;
    }
    std::fs::set_permissions(tmp, std::fs::Permissions::from_mode(0o600))?;
    std::fs::rename(tmp, file)?;
    Ok(())
}

const B64_TABLE: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

/// Standard base64 with padding. No base64 crate is a dependency.
fn b64_encode(bytes: &[u8]) -> String {
    let mut out = String::with_capacity(bytes.len().div_ceil(3) * 4);
    for chunk in bytes.chunks(3) {
        let n = u32::from(chunk[0]) << 16 | u32::from(*chunk.get(1).unwrap_or(&0)) << 8 | u32::from(*chunk.get(2).unwrap_or(&0));
        out.push(B64_TABLE[(n >> 18 & 63) as usize] as char);
        out.push(B64_TABLE[(n >> 12 & 63) as usize] as char);
        out.push(if chunk.len() > 1 {
            B64_TABLE[(n >> 6 & 63) as usize] as char
        } else {
            '='
        });
        out.push(if chunk.len() > 2 {
            B64_TABLE[(n & 63) as usize] as char
        } else {
            '='
        });
    }
    out
}

fn b64_decode(text: &str) -> Option<Vec<u8>> {
    let bytes = text.as_bytes();
    if !bytes.len().is_multiple_of(4) {
        return None;
    }
    let mut out = Vec::with_capacity(bytes.len() / 4 * 3);
    for chunk in bytes.chunks(4) {
        let mut values = [0u8; 4];
        let mut padding = 0usize;
        let mut seen_pad = false;
        for (i, &byte) in chunk.iter().enumerate() {
            if byte == b'=' {
                if i < 2 {
                    return None;
                }
                seen_pad = true;
                padding += 1;
            } else {
                if seen_pad {
                    return None;
                }
                values[i] = b64_value(byte)?;
            }
        }
        let n = u32::from(values[0]) << 18 | u32::from(values[1]) << 12 | u32::from(values[2]) << 6 | u32::from(values[3]);
        out.push((n >> 16) as u8);
        if padding < 2 {
            out.push((n >> 8) as u8);
        }
        if padding == 0 {
            out.push(n as u8);
        }
    }
    Some(out)
}

fn b64_value(byte: u8) -> Option<u8> {
    match byte {
        b'A'..=b'Z' => Some(byte - b'A'),
        b'a'..=b'z' => Some(byte - b'a' + 26),
        b'0'..=b'9' => Some(byte - b'0' + 52),
        b'+' => Some(62),
        b'/' => Some(63),
        _ => None,
    }
}

#[cfg(test)]
mod talk_tests {
    use super::*;

    /// A phone that does not read: past `TALK_AUDIO_QUEUE` pieces the
    /// audio is dropped, never a line, and the order holds.
    #[tokio::test]
    async fn e1101_a_full_queue_drops_audio_and_no_line() {
        let (phone, mut events) = talk_channel();
        for n in 0..limits::TALK_AUDIO_QUEUE + 10 {
            let queued = phone.audio(vec![n as u8]);
            assert_eq!(queued, n < limits::TALK_AUDIO_QUEUE, "piece {n}");
        }
        for seq in 1..=3 {
            phone.send(TalkOut::Event(pb::talk_event::Event::Line(pb::TalkLine {
                seq,
                ..Default::default()
            })));
        }
        let mut seen = Vec::new();
        for _ in 0..limits::TALK_AUDIO_QUEUE + 3 {
            match events.recv().await {
                Some(TalkOut::Event(pb::talk_event::Event::Audio(pcm))) => seen.push(format!("a{}", pcm[0])),
                Some(TalkOut::Event(pb::talk_event::Event::Line(line))) => seen.push(format!("l{}", line.seq)),
                other => panic!("{other:?}"),
            }
        }
        assert_eq!(seen[0], "a0");
        assert_eq!(seen[limits::TALK_AUDIO_QUEUE - 1], format!("a{}", limits::TALK_AUDIO_QUEUE - 1));
        assert_eq!(seen[limits::TALK_AUDIO_QUEUE..], ["l1", "l2", "l3"]);
        // Once read, the queue takes audio again.
        assert!(phone.audio(vec![1]));
        drop(phone);
        assert!(matches!(events.recv().await, Some(TalkOut::Event(pb::talk_event::Event::Audio(_)))));
        assert!(events.recv().await.is_none());
    }

    #[test]
    fn e1101_a_talk_out_prints_its_kind_only() {
        let line = TalkOut::Event(pb::talk_event::Event::Line(pb::TalkLine {
            text: "a secret line".into(),
            ..Default::default()
        }));
        assert_eq!(format!("{line:?}"), "Line");
        assert_eq!(format!("{:?}", TalkOut::Event(pb::talk_event::Event::Audio(vec![7; 3]))), "Audio");
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn options(root: &Path) -> RegistryOptions {
        let mut options = RegistryOptions::new(Paths::new(root));
        options.shell = vec!["/bin/sh".to_string()];
        options.session.step_wait = Duration::from_millis(200);
        options
    }

    #[tokio::test]
    async fn e4229_a_real_terminal_reports_the_foreground_job_without_its_text() -> Result<(), Box<dyn std::error::Error>> {
        let dir = tempfile::tempdir()?;
        let registry = Registry::load(options(dir.path())).await?;
        let info = registry
            .open(OpenSpec {
                cwd: dir.path().to_owned(),
                ..OpenSpec::default()
            })
            .await?;
        let session = registry.session(&info.terminal_id).ok_or("missing session")?;
        let wait_for = |expected| {
            let registry = registry.clone();
            tokio::time::timeout(bastion_core::limits::KEEP_AWAKE_CHECK_EVERY, async move {
                loop {
                    let sample = registry.clone();
                    tokio::task::spawn_blocking(move || sample.sample_foreground_commands()).await?;
                    if registry.host_snapshot().terminals.first().and_then(|row| row.foreground_command) == Some(expected) {
                        return Ok::<(), tokio::task::JoinError>(());
                    }
                    tokio::time::sleep(Duration::from_millis(20)).await;
                }
            })
        };
        let result = async {
            wait_for(false).await??;
            session.input(info.epoch, b"cat\n").await?;
            wait_for(true).await??;
            session.input(info.epoch, b"\x04").await?;
            wait_for(false).await??;
            Ok(())
        }
        .await;
        registry.shutdown().await;
        result
    }

    #[tokio::test]
    async fn e4229_only_foreground_changes_are_sent_and_the_open_result_stays_original() -> Result<(), Box<dyn std::error::Error>> {
        let dir = tempfile::tempdir()?;
        let registry = Registry::load(options(dir.path())).await?;
        let command = pb::Command {
            command_id: new_id(),
            body: Some(Body::OpenTerminal(pb::OpenTerminal {
                folder: dir.path().to_string_lossy().into_owned(),
                ..Default::default()
            })),
        };
        let opened = registry.execute(command.clone()).await;
        let Some(Outcome::Terminal(info)) = &opened.result else {
            panic!("terminal did not open")
        };
        assert_eq!(info.foreground_command, None);
        let id = &info.terminal_id;
        let shell = registry.session(id).ok_or("missing session")?.process();
        let mut host = registry.subscribe_host();
        for (seq, observed) in (host.seq + 1..).zip([Some(false), Some(true), None]) {
            registry.apply_foreground_command(id, info.epoch, shell, observed);
            registry.apply_foreground_command(id, info.epoch, shell, observed);
            let mut expected = info.clone();
            expected.foreground_command = observed;
            assert_eq!(host.events.try_recv()?, (seq, Event::TerminalUpserted(expected.clone())));
            assert!(matches!(host.events.try_recv(), Err(broadcast::error::TryRecvError::Empty)));
            assert_eq!(registry.host_snapshot().terminals, std::slice::from_ref(&expected));
            let Some(Outcome::Terminals(list)) = registry.list_terminals(new_id()).result else {
                panic!("no terminal list")
            };
            assert_eq!(list.terminals, [expected]);
            assert_eq!(registry.execute(command.clone()).await, opened);
        }
        registry.shutdown().await;
        Ok(())
    }

    #[tokio::test]
    async fn e4229_a_sample_preserves_resize_and_cannot_follow_a_different_shell_or_epoch() -> Result<(), Box<dyn std::error::Error>> {
        let dir = tempfile::tempdir()?;
        let registry = Registry::load(options(dir.path())).await?;
        let info = registry
            .open(OpenSpec {
                cwd: dir.path().to_owned(),
                ..OpenSpec::default()
            })
            .await?;
        let id = &info.terminal_id;
        let session = registry.session(id).ok_or("missing session")?;
        let shell = session.process();
        let mut resize = pb::ResizeTerminal {
            terminal_id: id.clone(),
            cols: info.cols + 1,
            rows: info.rows,
        };
        let resized = registry.resize_terminal(new_id(), resize.clone()).await;
        assert!(matches!(resized.result, Some(Outcome::Terminal(_))));
        registry.apply_foreground_command(id, info.epoch, shell, Some(true));
        let mut host = registry.subscribe_host();
        let row = &host.snapshot.terminals[0];
        assert_eq!((row.cols, row.foreground_command), (resize.cols, Some(true)));
        let mut reused = shell;
        reused.start_time += 1;
        registry.apply_foreground_command(id, info.epoch, reused, None);
        let mut other = shell;
        other.pid += 1;
        registry.apply_foreground_command(id, info.epoch, other, Some(false));
        registry.apply_foreground_command(id, info.epoch + 1, shell, Some(false));
        assert!(matches!(host.events.try_recv(), Err(broadcast::error::TryRecvError::Empty)));
        resize.cols = info.cols;
        let Some(Outcome::Terminal(back)) = registry.resize_terminal(new_id(), resize).await.result else {
            panic!("resize failed")
        };
        assert_eq!(back.foreground_command, Some(true));
        session.stop().await;
        let exited = session.status().borrow().clone();
        registry.apply_status(id, exited).await;
        registry.apply_foreground_command(id, info.epoch, shell, Some(true));
        let ended = &registry.host_snapshot().terminals[0];
        assert_eq!((ended.state(), ended.foreground_command), (pb::TerminalState::Exited, None));
        registry.close(id).await;
        registry.apply_foreground_command(id, info.epoch, shell, Some(true));
        assert!(registry.host_snapshot().terminals.is_empty());
        registry.shutdown().await;
        Ok(())
    }

    #[test]
    fn e10_the_home_step_of_a_folder() {
        let home = PathBuf::from(std::env::var_os("HOME").expect("HOME is set for this test"));
        assert_eq!(resolve_folder("").expect("empty is the home folder"), home);
        assert_eq!(resolve_folder("~").expect("~ is the home folder"), home);
        assert_eq!(resolve_folder("~/x").expect("~/x starts at home"), home.join("x"));
        assert_eq!(resolve_folder("/tmp").expect("an absolute folder"), PathBuf::from("/tmp"));
        assert!(resolve_folder("~x").is_err(), "~x is not a home folder");
        assert!(
            resolve_folder("relative/folder").is_err(),
            "a folder must be absolute after the ~ step"
        );
    }

    #[test]
    fn e10_base64_round_trips_with_padding() {
        assert_eq!(b64_encode(b""), "");
        assert_eq!(b64_encode(b"a"), "YQ==");
        assert_eq!(b64_encode(b"ab"), "YWI=");
        assert_eq!(b64_encode(b"abc"), "YWJj");
        assert_eq!(b64_decode("").as_deref(), Some(&b""[..]));
        assert_eq!(b64_decode("YQ==").as_deref(), Some(&b"a"[..]));
        assert_eq!(b64_decode("YWI=").as_deref(), Some(&b"ab"[..]));
        assert_eq!(b64_decode("YWJj").as_deref(), Some(&b"abc"[..]));
        assert!(b64_decode("YQ=").is_none(), "a length that is not a multiple of four");
        assert!(b64_decode("!!!!").is_none(), "a byte that is not in the alphabet");
    }

    #[test]
    fn e10_the_state_file_json_reads_back() {
        let result = pb::CommandResult {
            command_id: new_id(),
            result: Some(Outcome::Done(pb::Done {})),
        };
        let data = StateFileData {
            version: 1,
            host_id: new_id(),
            starts: 3,
            terminals: vec![TerminalRecord {
                terminal_id: new_id(),
                folder: "~/code".to_string(),
                cols: 120,
                rows: 40,
                created_ms: 1_794_400_000_000,
                restarts: 0,
                state: "running".to_string(),
                ..Default::default()
            }],
            results: vec![ResultRecord {
                command_id: result.command_id.clone(),
                at_ms: 1_794_400_000_000,
                result: b64_encode(&result.encode_to_vec()),
            }],
        };

        let bytes = serde_json::to_vec_pretty(&data).expect("the state file is JSON");
        let back: StateFileData = serde_json::from_slice(&bytes).expect("the state file parses back");
        assert_eq!(back.version, 1);
        assert_eq!(back.host_id, data.host_id);
        assert_eq!(back.starts, 3);
        assert_eq!(back.terminals.len(), 1);
        assert_eq!(back.terminals[0].folder, "~/code");
        assert_eq!((back.terminals[0].cols, back.terminals[0].rows), (120, 40));
        let decoded =
            pb::CommandResult::decode(b64_decode(&back.results[0].result).expect("base64").as_slice()).expect("the stored result parses");
        assert_eq!(decoded, result);
    }

    #[tokio::test]
    async fn e1204_reading_the_host_snapshot_is_no_client() {
        let dir = tempfile::tempdir().expect("temp dir");
        let registry = Registry::load(options(dir.path())).await.expect("load");
        let base = registry.host_watchers();
        let snapshot = registry.host_snapshot();
        assert_eq!(registry.host_watchers(), base, "a read is not a client");
        let subscribed = registry.subscribe_host();
        assert_eq!(registry.host_watchers(), base + 1);
        assert_eq!(snapshot, subscribed.snapshot, "the same snapshot");
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e10_a_result_goes_to_the_store_once_and_answers_the_next_engine() {
        let dir = tempfile::tempdir().expect("temp dir");
        let store: SharedStore = Arc::new(Mutex::new(bastion_store::Store::open_in_memory(1).expect("store")));
        let mut with_store = options(dir.path());
        with_store.store = Some(store.clone());
        let registry = Registry::load(with_store.clone()).await.expect("load");
        let command = pb::Command {
            command_id: new_id(),
            body: Some(Body::OpenTerminal(pb::OpenTerminal {
                folder: String::new(),
                cols: 80,
                rows: 24,
                ..Default::default()
            })),
        };
        let answer = registry.execute(command.clone()).await;
        assert!(matches!(answer.result, Some(Outcome::Terminal(_))), "{answer:?}");
        assert!(
            registry.lock_state().results[&command.command_id].saved,
            "written with its terminal"
        );
        let bytes = store
            .lock()
            .expect("lock")
            .stored_result(&command.command_id, now_ms(), 60_000)
            .expect("read")
            .expect("in the store");
        assert_eq!(pb::CommandResult::decode(bytes.as_slice()).expect("parses"), answer);
        assert_eq!(store.lock().expect("lock").terminals().expect("rows").len(), 1);
        registry.shutdown().await;
        drop(registry);

        // The next engine answers the same command from the store, and makes no terminal for it.
        let next = Registry::load(with_store).await.expect("load again");
        assert_eq!(next.execute(command).await, answer);
        assert_eq!(next.lock_state().terminals.len(), 1, "only the one of before, with a new shell");
        next.shutdown().await;
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e10_the_same_new_id_at_once_makes_one_terminal_and_one_result() {
        let dir = tempfile::tempdir().expect("temp dir");
        let registry = Registry::load(options(dir.path())).await.expect("load");
        let command = pb::Command {
            command_id: new_id(),
            body: Some(Body::OpenTerminal(pb::OpenTerminal {
                folder: String::new(),
                cols: 80,
                rows: 24,
                ..Default::default()
            })),
        };

        let (one, two) = tokio::join!(registry.execute(command.clone()), registry.execute(command.clone()));
        assert_eq!(one, two, "two commands with the same ID give the same result");

        let listed = registry
            .execute(pb::Command {
                command_id: new_id(),
                body: Some(Body::ListTerminals(pb::ListTerminals {})),
            })
            .await;
        match listed.result {
            Some(Outcome::Terminals(list)) => assert_eq!(list.terminals.len(), 1, "only one terminal was made"),
            other => panic!("not a list: {other:?}"),
        }
        registry.shutdown().await;
    }
}
