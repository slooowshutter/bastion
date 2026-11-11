//! Card E10. The terminals of one engine, the commands, the `host` stream
//! and the state file. CONTRACTS.md section 8.

use std::collections::HashMap;
use std::io::Write;
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use pitwall_core::{EngineError, Paths, limits};
use pitwall_protocol::ids::{is_valid_id, new_id};
use pitwall_protocol::pb;
use pitwall_protocol::pb::command::Body;
use pitwall_protocol::pb::command_result::Result as Outcome;
use pitwall_protocol::pb::host_event::Event;
use prost::Message;
use serde::{Deserialize, Serialize};
use tokio::sync::watch::Receiver as WatchReceiver;
use tokio::sync::{Mutex as AsyncMutex, broadcast};

use crate::pty::{ExitStatus, SpawnSpec};
use crate::session::{SessionOptions, State as SessionState, Status, TerminalSession};

/// How many events a subscriber may fall behind before it is told to start
/// again from a snapshot. Not a contract limit: a buffer, not a rule.
const HOST_EVENT_BUFFER: usize = 1024;

/// Settings of a registry. Tests use a temporary root and `/bin/sh`.
#[derive(Debug, Clone)]
pub struct RegistryOptions {
    pub paths: Paths,
    /// The program of a new terminal, with its arguments. Empty: the login
    /// shell of the user, started as a login shell.
    pub shell: Vec<String>,
    pub session: SessionOptions,
    /// How long a stored command result is kept.
    pub result_ttl: Duration,
}

impl RegistryOptions {
    pub fn new(paths: Paths) -> RegistryOptions {
        RegistryOptions {
            paths,
            shell: Vec::new(),
            session: SessionOptions::default(),
            result_ttl: limits::COMMAND_RESULT_TTL,
        }
    }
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
}

/// A stored `open_terminal` or `close_terminal` result.
#[derive(Clone)]
struct StoredResult {
    at_ms: u64,
    result: pb::CommandResult,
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
        let state_path = options.paths.state_file();
        let read = tokio::fs::read(&state_path).await;
        let (loaded, existed) = match read {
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
                (data, true)
            }
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => (StateFileData::empty(), false),
            Err(error) => return Err(EngineError::internal("the state file cannot be read", error)),
        };

        let starts = if existed { loaded.starts.saturating_add(1) } else { 1 };
        let host_id = if existed { loaded.host_id.clone() } else { new_id() };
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
        };
        let registry = Registry {
            inner: Arc::new(Inner {
                options,
                state: Mutex::new(state),
                gate: AsyncMutex::new(()),
                write_lock: AsyncMutex::new(()),
            }),
        };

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
            if let Err(error) = registry.restart_terminal(&record).await {
                tracing::warn!(terminal_id = %record.terminal_id, %error, "a terminal of the old state did not start and is removed");
            }
        }

        registry.write_state().await;
        Ok(registry)
    }

    /// The ID of this host. It is made once and kept in the state file.
    pub fn host_id(&self) -> String {
        self.lock_state().host_id.clone()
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
        let Some(body) = command.body else {
            return error_result(command_id, EngineError::invalid("the command has no body"));
        };
        let stored = matches!(&body, Body::OpenTerminal(_) | Body::CloseTerminal(_));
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
                ..Default::default()
            },
            // Subscribed while the lock is held, so no event can pass unseen.
            events: state.host_tx.subscribe(),
        }
    }

    /// The planned stop: stops every terminal, writes the state file, and
    /// returns. Each terminal keeps its state "running" in the file, so that
    /// the next start gives it a new shell.
    pub async fn shutdown(&self) {
        let _gate = self.inner.gate.lock().await;
        let (sessions, data) = {
            let mut state = self.lock_state();
            state.shutting_down = true;
            let sessions: Vec<TerminalSession> = state.terminals.values().map(|terminal| terminal.session.clone()).collect();
            (sessions, collect(&state))
        };
        // All at the same time: ten idle shells take one stop sequence, not ten.
        let mut stops = tokio::task::JoinSet::new();
        for session in sessions {
            stops.spawn(async move {
                session.stop().await;
            });
        }
        while stops.join_next().await.is_some() {}
        // The state from before the stop: a terminal that ran then gets a
        // new process at the next start.
        self.write(Some(data)).await;
    }

    async fn open_terminal(&self, command_id: String, open: pb::OpenTerminal) -> pb::CommandResult {
        match self.try_open(open).await {
            Ok(info) => ok_terminal(command_id, info),
            Err(error) => error_result(command_id, error),
        }
    }

    async fn try_open(&self, open: pb::OpenTerminal) -> Result<pb::TerminalInfo, EngineError> {
        let (cols, rows) = open_size(open.cols, open.rows)?;
        let cwd = resolve_folder(&open.folder)?;
        let meta = tokio::fs::metadata(&cwd)
            .await
            .map_err(|error| EngineError::not_found(format!("no folder {}: {error}", open.folder)))?;
        if !meta.is_dir() {
            return Err(EngineError::not_found(format!("{} is not a folder", open.folder)));
        }

        let id = new_id();
        let created_ms = now_ms();
        let spec = SpawnSpec {
            argv: self.program(),
            cwd,
            env: self.environment(),
            cols,
            rows,
        };
        let log_dir = self.inner.options.paths.terminal(&id);
        let session = match TerminalSession::start(spec, &log_dir, None, self.inner.options.session.clone()).await {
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
        let status = session.status().borrow().clone();
        let info = info_from(&id, &open.folder, created_ms, 0, &status);
        {
            let mut state = self.lock_state();
            state.terminals.insert(
                id.clone(),
                Terminal {
                    id: id.clone(),
                    folder: open.folder.clone(),
                    created_ms,
                    restarts: 0,
                    session: session.clone(),
                    status,
                },
            );
            push_host_terminal(&mut state, info.clone());
            state.host_seq = state.host_seq.saturating_add(1);
            let _ = state.host_tx.send((state.host_seq, Event::TerminalUpserted(info.clone())));
        }
        self.watch(id.clone(), session.clone());
        Ok(info)
    }

    async fn restart_terminal(&self, record: &TerminalRecord) -> Result<(), EngineError> {
        let cwd = resolve_folder(&record.folder)?;
        let meta = tokio::fs::metadata(&cwd)
            .await
            .map_err(|error| EngineError::not_found(format!("no folder {}: {error}", record.folder)))?;
        if !meta.is_dir() {
            return Err(EngineError::not_found(format!("{} is not a folder", record.folder)));
        }

        let spec = SpawnSpec {
            argv: self.program(),
            cwd,
            env: self.environment(),
            cols: record.cols,
            rows: record.rows,
        };
        let log_dir = self.inner.options.paths.terminal(&record.terminal_id);
        let session = TerminalSession::start(spec, &log_dir, Some("host restarted"), self.inner.options.session.clone()).await?;
        let status = session.status().borrow().clone();
        let restarts = record.restarts.saturating_add(1);
        let info = info_from(&record.terminal_id, &record.folder, record.created_ms, restarts, &status);
        {
            let mut state = self.lock_state();
            state.terminals.insert(
                record.terminal_id.clone(),
                Terminal {
                    id: record.terminal_id.clone(),
                    folder: record.folder.clone(),
                    created_ms: record.created_ms,
                    restarts,
                    session: session.clone(),
                    status,
                },
            );
            push_host_terminal(&mut state, info);
        }
        self.watch(record.terminal_id.clone(), session);
        Ok(())
    }

    async fn resize_terminal(&self, command_id: String, resize: pb::ResizeTerminal) -> pb::CommandResult {
        let found = {
            let state = self.lock_state();
            state.terminals.get(&resize.terminal_id).map(|terminal| {
                (
                    terminal.session.clone(),
                    terminal.folder.clone(),
                    terminal.created_ms,
                    terminal.restarts,
                )
            })
        };
        let Some((session, folder, created_ms, restarts)) = found else {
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
                let info = info_from(&resize.terminal_id, &folder, created_ms, restarts, &status);
                // Publishes the upsert and writes the file when the size changed.
                self.apply_status(&resize.terminal_id, status).await;
                ok_terminal(command_id, info)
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
            terminal.status = now.clone();
            let info = info_from(id, &terminal.folder, terminal.created_ms, terminal.restarts, &now);
            push_host_terminal(&mut state, info.clone());
            state.host_seq = state.host_seq.saturating_add(1);
            let _ = state.host_tx.send((state.host_seq, Event::TerminalUpserted(info)));
            persisted && !state.shutting_down
        };
        if write {
            self.write_state().await;
        }
    }

    /// Writes the state file. The state is read after the write lock is
    /// taken, so two writers can never store the older state last.
    async fn write_state(&self) {
        self.write(None).await;
    }

    /// Writes `data`, or the state of this moment when there is none.
    async fn write(&self, data: Option<StateFileData>) {
        let _writing = self.inner.write_lock.lock().await;
        let data = data.unwrap_or_else(|| {
            let state = self.lock_state();
            collect(&state)
        });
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
        set(&mut env, "TERM_PROGRAM", "Pitwall");
        if !lang_set {
            env.push(("LANG".to_string(), "en_US.UTF-8".to_string()));
        }
        env
    }

    fn lock_state(&self) -> MutexGuard<'_, State> {
        self.inner.state.lock().unwrap_or_else(|poisoned| poisoned.into_inner())
    }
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
    info_from(&terminal.id, &terminal.folder, terminal.created_ms, terminal.restarts, &now)
}

fn info_from(id: &str, folder: &str, created_ms: u64, restarts: u32, status: &Status) -> pb::TerminalInfo {
    pb::TerminalInfo {
        terminal_id: id.to_string(),
        title: status.title.clone(),
        folder: folder.to_string(),
        state: state_pb(status.state) as i32,
        epoch: status.epoch,
        cols: u32::from(status.cols),
        rows: u32::from(status.rows),
        created_ms,
        exit: status.exit.clone().map(exit_pb),
        restarts,
        ..Default::default()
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

#[derive(Serialize, Deserialize)]
struct TerminalRecord {
    terminal_id: String,
    folder: String,
    cols: u16,
    rows: u16,
    created_ms: u64,
    restarts: u32,
    state: String,
}

#[derive(Serialize, Deserialize)]
struct ResultRecord {
    command_id: String,
    at_ms: u64,
    result: String,
}

fn collect(state: &State) -> StateFileData {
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
        })
        .collect();
    terminals.sort_by(|a, b| (a.created_ms, &a.terminal_id).cmp(&(b.created_ms, &b.terminal_id)));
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
mod tests {
    use super::*;

    fn options(root: &Path) -> RegistryOptions {
        let mut options = RegistryOptions::new(Paths::new(root));
        options.shell = vec!["/bin/sh".to_string()];
        options.session.step_wait = Duration::from_millis(200);
        options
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
