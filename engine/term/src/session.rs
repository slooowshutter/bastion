//! Card E6 (lead). One terminal: its process, its log and its screen model.
//! CONTRACTS.md section 7.
//!
//! Three tasks run for one terminal:
//!
//! - The core task owns the screen model and the log. It reads the PTY at
//!   full speed and never waits for a viewer or for the process.
//! - The writer task owns the input side of the PTY. A program that does not
//!   read its input blocks only this task.
//! - The process task waits for the end of the process and runs the stop
//!   sequence.

use std::path::Path;
use std::sync::Arc;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use pitwall_core::{EngineError, limits};
use pitwall_protocol::pb::ErrorCode;
use tokio::sync::{mpsc, oneshot, watch};

use crate::bytelog::{ByteLog, LogError, LogLimits, LogReader};
use crate::pty::{ExitStatus, Pty, PtyReader, PtyWriter, SpawnSpec};
use crate::screen::Screen;

/// Settings of a session. Tests use short times and small logs.
#[derive(Debug, Clone)]
pub struct SessionOptions {
    pub log: LogLimits,
    pub step_wait: Duration,
    pub output_window: Duration,
    pub sequence_hold: Duration,
}

impl Default for SessionOptions {
    fn default() -> SessionOptions {
        SessionOptions {
            log: LogLimits::default(),
            step_wait: limits::STOP_STEP_WAIT,
            output_window: limits::OUTPUT_WINDOW,
            sequence_hold: limits::SEQUENCE_HOLD,
        }
    }
}

/// The states of a terminal (CONTRACTS.md section 7.1).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum State {
    Starting,
    Running,
    Exited,
}

/// What the `host` stream shows of a terminal.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Status {
    pub state: State,
    pub epoch: u32,
    pub cols: u16,
    pub rows: u16,
    pub title: String,
    /// Set when `state` is `Exited`.
    pub exit: Option<ExitStatus>,
}

/// A snapshot with its place in the log.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SnapshotAt {
    pub epoch: u32,
    /// The viewer continues with the log byte at this offset.
    pub offset: u64,
    pub cols: u16,
    pub rows: u16,
    pub bytes: Vec<u8>,
}

/// The bytes that put a terminal back into a plain state before the restart
/// notice (CONTRACTS.md section 7.7): leave the alternate screen, switch off
/// the mouse, bracketed paste, application cursor keys, focus reports and
/// the keypad mode, empty the keyboard protocol stack, drop the scroll
/// region, reset the colors, show the cursor.
const RESTART_RESET: &[u8] = b"\x1b[?1049l\x1b[?1000l\x1b[?1002l\x1b[?1003l\x1b[?1006l\x1b[?2004l\x1b[?1l\x1b[?1004l\x1b>\x1b[<99u\x1b[r\x1b[0m\x1b[?25h";

enum Command {
    Input {
        epoch: u32,
        bytes: Vec<u8>,
        reply: oneshot::Sender<Result<(), EngineError>>,
    },
    Resize {
        cols: u16,
        rows: u16,
        reply: oneshot::Sender<Result<(), EngineError>>,
    },
    Snapshot {
        reply: oneshot::Sender<Result<SnapshotAt, EngineError>>,
    },
    Redraw,
    Stop {
        reply: oneshot::Sender<ExitStatus>,
    },
}

enum ToWriter {
    Bytes(Vec<u8>),
    Resize(u16, u16),
    /// Change the size by one row and back.
    Redraw(u16, u16),
}

struct Inner {
    commands: mpsc::UnboundedSender<Command>,
    status: watch::Receiver<Status>,
    end: watch::Receiver<u64>,
    reader: LogReader,
}

/// A running terminal. Cheap to clone. All clones are the same terminal.
/// When the last clone is dropped, the stop sequence runs.
#[derive(Clone)]
pub struct TerminalSession {
    inner: Arc<Inner>,
}

impl TerminalSession {
    /// Opens the log in `log_dir` and starts the process of `spec`.
    ///
    /// - A new log: epoch 1.
    /// - An old log: a new epoch in every case, because the process is new.
    ///   The end of the old log is replayed into the screen model, and
    ///   `notice` is written to the log before the process starts, so that a
    ///   viewer sees the history, then the notice, then the new shell.
    ///
    /// Errors: `SPAWN_FAILED` when the process does not start, `INTERNAL`
    /// when the log does not open.
    pub async fn start(
        spec: SpawnSpec,
        log_dir: &Path,
        notice: Option<&str>,
        options: SessionOptions,
    ) -> Result<TerminalSession, EngineError> {
        let log_error = |error: LogError| EngineError::internal("the terminal log", error);
        let opened = ByteLog::open(log_dir, options.log).map_err(log_error)?;
        let mut log = opened.log;
        let mut screen = Screen::new(spec.cols, spec.rows);
        if !opened.created {
            if opened.clean {
                // A start after a crash made a new epoch already.
                log.begin_epoch().map_err(log_error)?;
            }
            replay(&log.reader(), &mut screen);
            let mut bytes = RESTART_RESET.to_vec();
            bytes.extend_from_slice(
                format!("\r\n\x1b[2m[{}]\x1b[0m\r\n", notice.unwrap_or("new shell")).as_bytes(),
            );
            screen.process(&bytes);
            log.append(&bytes, unix_seconds()).map_err(log_error)?;
        }

        let pty = Pty::spawn(&spec).map_err(|e| {
            EngineError::new(
                ErrorCode::SpawnFailed,
                format!("{} did not start: {e}", spec.argv.join(" ")),
            )
        })?;
        let (reader, writer, mut control) = pty.split();

        let status = Status {
            state: State::Running,
            epoch: log.epoch(),
            cols: spec.cols,
            rows: spec.rows,
            title: screen.title().to_string(),
            exit: None,
        };
        let (status_tx, status_rx) = watch::channel(status);
        let (end_tx, end_rx) = watch::channel(log.end());
        let (command_tx, command_rx) = mpsc::unbounded_channel();
        let (writer_tx, writer_rx) = mpsc::unbounded_channel();
        let (stop_tx, stop_rx) = oneshot::channel::<()>();
        let (exit_tx, exit_rx) = oneshot::channel();
        let log_reader = log.reader();

        tokio::spawn(write_loop(writer, writer_rx));
        let step_wait = options.step_wait;
        tokio::spawn(async move {
            let status = tokio::select! {
                status = control.wait() => status,
                // A stop request, or the session is gone: both run the stop sequence.
                _ = stop_rx => control.stop(step_wait).await,
            };
            let status = status.unwrap_or_else(|error| {
                tracing::warn!(%error, "the end of a terminal process could not be read");
                ExitStatus::Unknown
            });
            let _ = exit_tx.send(status);
        });

        let core = Core {
            screen,
            log: Some(log),
            pending: Vec::new(),
            last_flush: Instant::now() - options.output_window,
            last_output: Instant::now(),
            options,
            status: status_tx,
            end: end_tx,
            writer: writer_tx,
            stop: Some(stop_tx),
            stop_waiters: Vec::new(),
            stopped: None,
            log_broken: false,
        };
        tokio::spawn(core.run(reader, command_rx, exit_rx));

        Ok(TerminalSession {
            inner: Arc::new(Inner {
                commands: command_tx,
                status: status_rx,
                end: end_rx,
                reader: log_reader,
            }),
        })
    }

    /// The status. It changes when the state, the epoch, the size or the
    /// title changes.
    pub fn status(&self) -> watch::Receiver<Status> {
        self.inner.status.clone()
    }

    /// Writes input to the process. `STALE_EPOCH` when `epoch` is not the
    /// current epoch, `TERMINAL_EXITED` when the process ended. In both
    /// cases no byte is written.
    pub async fn input(&self, epoch: u32, bytes: &[u8]) -> Result<(), EngineError> {
        let (reply, answer) = oneshot::channel();
        self.ask(
            Command::Input {
                epoch,
                bytes: bytes.to_vec(),
                reply,
            },
            answer,
        )
        .await?
    }

    /// Changes the size. `INVALID_ARGUMENT` outside `MIN_TERMINAL_SIZE` to
    /// `MAX_TERMINAL_SIZE`, `TERMINAL_EXITED` when the process ended.
    pub async fn resize(&self, cols: u16, rows: u16) -> Result<(), EngineError> {
        let (reply, answer) = oneshot::channel();
        self.ask(Command::Resize { cols, rows, reply }, answer)
            .await?
    }

    /// A reader of the log.
    pub fn log(&self) -> LogReader {
        self.inner.reader.clone()
    }

    /// The end offset of the log. It changes after each append. A sender
    /// waits on it and then reads the log (stream rule 2).
    pub fn end(&self) -> watch::Receiver<u64> {
        self.inner.end.clone()
    }

    /// A snapshot of the screen, with the log offset where a viewer goes on.
    pub async fn snapshot(&self) -> Result<SnapshotAt, EngineError> {
        let (reply, answer) = oneshot::channel();
        self.ask(Command::Snapshot { reply }, answer).await?
    }

    /// Changes the PTY size by one row and back, so that a full-screen
    /// program draws again (ARCHITECTURE.md section 6, item 6).
    pub async fn redraw(&self) {
        let _ = self.inner.commands.send(Command::Redraw);
    }

    /// Runs the stop sequence, writes the rest of the output to the log,
    /// closes the log with the clean-stop marker, and returns how the
    /// process ended. A second call returns the same status.
    pub async fn stop(&self) -> ExitStatus {
        let (reply, answer) = oneshot::channel();
        self.ask(Command::Stop { reply }, answer)
            .await
            .unwrap_or(ExitStatus::Unknown)
    }

    async fn ask<T>(
        &self,
        command: Command,
        answer: oneshot::Receiver<T>,
    ) -> Result<T, EngineError> {
        let gone = || EngineError::new(ErrorCode::Internal, "the terminal session is gone");
        self.inner.commands.send(command).map_err(|_| gone())?;
        answer.await.map_err(|_| gone())
    }
}

/// The state of the core task.
struct Core {
    screen: Screen,
    /// `None` after the clean stop.
    log: Option<ByteLog>,
    /// Bytes for the log that wait for the end of the output window.
    pending: Vec<u8>,
    last_flush: Instant,
    last_output: Instant,
    options: SessionOptions,
    status: watch::Sender<Status>,
    end: watch::Sender<u64>,
    writer: mpsc::UnboundedSender<ToWriter>,
    stop: Option<oneshot::Sender<()>>,
    stop_waiters: Vec<oneshot::Sender<ExitStatus>>,
    /// Set by the clean stop.
    stopped: Option<ExitStatus>,
    log_broken: bool,
}

impl Core {
    async fn run(
        mut self,
        mut reader: PtyReader,
        mut commands: mpsc::UnboundedReceiver<Command>,
        mut exit: oneshot::Receiver<ExitStatus>,
    ) {
        let mut buf = vec![0u8; 64 * 1024];
        let mut reading = true;
        let mut exited = false;
        // After a stop, the output must end soon. If a process keeps the
        // terminal open, the session closes anyway at this time.
        let mut give_up: Option<Instant> = None;
        loop {
            if self.stopped.is_none()
                && !self.stop_waiters.is_empty()
                && exited
                && (!reading || give_up.is_some_and(|at| Instant::now() >= at))
            {
                self.close().await;
            }
            let flush_at =
                (!self.pending.is_empty()).then(|| self.last_flush + self.options.output_window);
            let hold_at = self
                .screen
                .holds()
                .then(|| self.last_output + self.options.sequence_hold);
            // The give-up time counts only while a stop waits for the end of the output.
            let close_at = give_up
                .filter(|_| self.stopped.is_none() && !self.stop_waiters.is_empty() && reading);
            let timer = [flush_at, hold_at, close_at].into_iter().flatten().min();
            tokio::select! {
                read = reader.read(&mut buf), if reading => match read {
                    Ok(0) => reading = false,
                    Ok(n) => self.output(&buf[..n]),
                    Err(error) => {
                        tracing::warn!(%error, "reading a terminal failed");
                        reading = false;
                    }
                },
                status = &mut exit, if !exited => {
                    exited = true;
                    self.flush_all();
                    let status = status.unwrap_or(ExitStatus::Unknown);
                    self.status.send_modify(|s| {
                        s.state = State::Exited;
                        s.exit = Some(status);
                    });
                    give_up = Some(Instant::now() + Duration::from_millis(500));
                }
                command = commands.recv() => match command {
                    Some(command) => self.command(command),
                    // Every handle is gone: stop the process and end.
                    None => {
                        self.stop.take();
                        if !exited {
                            let _ = (&mut exit).await;
                        }
                        self.close().await;
                        return;
                    }
                },
                _ = sleep_until(timer), if timer.is_some() => {
                    let now = Instant::now();
                    if hold_at.is_some_and(|at| now >= at) {
                        let held = self.screen.release_held();
                        self.pending.extend_from_slice(&held);
                    }
                    if !self.pending.is_empty() && now >= self.last_flush + self.options.output_window {
                        self.flush();
                    }
                }
            }
        }
    }

    /// Output of the PTY: answers go back at once, bytes for the log wait
    /// for the window, and the first bytes after an idle time go out at once.
    fn output(&mut self, raw: &[u8]) {
        let processed = self.screen.process(raw);
        if !processed.replies.is_empty() {
            let _ = self.writer.send(ToWriter::Bytes(processed.replies));
        }
        self.last_output = Instant::now();
        self.pending.extend_from_slice(&processed.log);
        if self.last_flush.elapsed() >= self.options.output_window {
            self.flush();
        }
        if self.screen.title() != self.status.borrow().title {
            let title = self.screen.title().to_string();
            self.status.send_modify(|s| s.title = title);
        }
    }

    /// Appends the waiting bytes to the log, then tells the senders.
    // ponytail: the append is a short write to the page cache, done on the
    // async thread. Move it to a blocking thread if a slow disk shows up in
    // the latency of other terminals.
    fn flush(&mut self) {
        self.last_flush = Instant::now();
        if self.pending.is_empty() {
            return;
        }
        let Some(log) = self.log.as_mut() else {
            self.pending.clear();
            return;
        };
        match log.append(&self.pending, unix_seconds()) {
            Ok(_) => {
                self.end.send_replace(log.end());
            }
            Err(error) if !self.log_broken => {
                self.log_broken = true;
                tracing::error!(%error, "the terminal log cannot be written. Output of this terminal is lost from here");
            }
            Err(_) => {}
        }
        self.pending.clear();
    }

    /// Everything to the log, held bytes included.
    fn flush_all(&mut self) {
        let held = self.screen.release_held();
        self.pending.extend_from_slice(&held);
        self.flush();
    }

    fn command(&mut self, command: Command) {
        let exited = self.status.borrow().state == State::Exited;
        let ended = || {
            EngineError::new(
                ErrorCode::TerminalExited,
                "the process of this terminal ended",
            )
        };
        match command {
            Command::Input {
                epoch,
                bytes,
                reply,
            } => {
                let current = self.status.borrow().epoch;
                let result = if epoch != current {
                    Err(EngineError::new(
                        ErrorCode::StaleEpoch,
                        format!("input for epoch {epoch}, the terminal is at epoch {current}"),
                    ))
                } else if exited {
                    Err(ended())
                } else {
                    self.writer
                        .send(ToWriter::Bytes(bytes))
                        .map_err(|_| ended())
                };
                let _ = reply.send(result);
            }
            Command::Resize { cols, rows, reply } => {
                let range = limits::MIN_TERMINAL_SIZE..=limits::MAX_TERMINAL_SIZE;
                let result = if !range.contains(&cols) || !range.contains(&rows) {
                    Err(EngineError::invalid(format!(
                        "a terminal of {cols} by {rows} is outside {range:?}"
                    )))
                } else if exited {
                    Err(ended())
                } else {
                    self.screen.resize(cols, rows);
                    self.status.send_if_modified(|s| {
                        let changed = (s.cols, s.rows) != (cols, rows);
                        (s.cols, s.rows) = (cols, rows);
                        changed
                    });
                    self.writer
                        .send(ToWriter::Resize(cols, rows))
                        .map_err(|_| ended())
                };
                let _ = reply.send(result);
            }
            Command::Snapshot { reply } => {
                // The log must hold everything that the screen saw, except
                // the head of an unfinished sequence that is still held.
                self.flush();
                let snapshot = self.screen.snapshot();
                let status = self.status.borrow();
                let _ = reply.send(Ok(SnapshotAt {
                    epoch: status.epoch,
                    offset: (*self.end.borrow()).saturating_sub(snapshot.behind as u64),
                    cols: snapshot.cols,
                    rows: snapshot.rows,
                    bytes: snapshot.bytes,
                }));
            }
            Command::Redraw => {
                if !exited {
                    let (cols, rows) = self.screen.size();
                    let _ = self.writer.send(ToWriter::Redraw(cols, rows));
                }
            }
            Command::Stop { reply } => match &self.stopped {
                Some(status) => {
                    let _ = reply.send(status.clone());
                }
                None => {
                    self.stop_waiters.push(reply);
                    // The process task runs the stop sequence. A process that ended already ignores it.
                    if let Some(stop) = self.stop.take() {
                        let _ = stop.send(());
                    }
                }
            },
        }
    }

    /// The clean stop: the rest of the output and the marker.
    async fn close(&mut self) {
        self.flush_all();
        if let Some(log) = self.log.take() {
            match tokio::task::spawn_blocking(move || log.close_clean()).await {
                Ok(Ok(())) => {}
                Ok(Err(error)) => {
                    tracing::error!(%error, "the clean-stop marker of a terminal log was not written")
                }
                Err(error) => {
                    tracing::error!(%error, "the clean stop of a terminal log did not run")
                }
            }
        }
        let status = self
            .status
            .borrow()
            .exit
            .clone()
            .unwrap_or(ExitStatus::Unknown);
        for waiter in self.stop_waiters.drain(..) {
            let _ = waiter.send(status.clone());
        }
        self.stopped = Some(status);
    }
}

/// Feeds the end of an old log to the screen model: at most the last
/// `RESUME_WINDOW_BYTES`, and nothing before the last gap.
// ponytail: this parses up to 32 MiB at the start of each terminal, about a
// second. Keep a snapshot beside the clean-stop marker if starts get slow.
fn replay(reader: &LogReader, screen: &mut Screen) {
    let end = reader.end();
    let mut at = end.saturating_sub(limits::RESUME_WINDOW_BYTES);
    let (cols, rows) = screen.size();
    let mut buf = vec![0u8; 64 * 1024];
    while at < end {
        match reader.read(at, &mut buf) {
            Ok(0) => break,
            Ok(n) => {
                screen.process(&buf[..n]);
                at += n as u64;
            }
            Err(LogError::Gap { resume_at }) if resume_at > at => {
                *screen = Screen::new(cols, rows);
                at = resume_at;
            }
            Err(error) => {
                tracing::warn!(%error, "the history of a terminal could not be read back");
                break;
            }
        }
    }
    screen.release_held();
}

/// The writer task: input, answers to queries, and size changes, in order.
// ponytail: the queue has no limit. A program that never reads its input
// while a person pastes without end grows it. Count the bytes if that shows up.
async fn write_loop(mut writer: PtyWriter, mut queue: mpsc::UnboundedReceiver<ToWriter>) {
    while let Some(message) = queue.recv().await {
        let result = match message {
            ToWriter::Bytes(bytes) => writer.write_all(&bytes).await,
            ToWriter::Resize(cols, rows) => writer.resize(cols, rows),
            ToWriter::Redraw(cols, rows) => {
                let other = if rows > limits::MIN_TERMINAL_SIZE {
                    rows - 1
                } else {
                    rows + 1
                };
                let first = writer.resize(cols, other);
                tokio::time::sleep(limits::REDRAW_PAUSE).await;
                first.and(writer.resize(cols, rows))
            }
        };
        if let Err(error) = result {
            // The process is gone. What is still in the queue has nowhere to go.
            tracing::debug!(%error, "writing to a terminal failed");
        }
    }
}

async fn sleep_until(at: Option<Instant>) {
    match at {
        Some(at) => tokio::time::sleep_until(at.into()).await,
        None => std::future::pending().await,
    }
}

fn unix_seconds() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}
