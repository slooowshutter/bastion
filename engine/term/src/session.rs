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
use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use bastion_core::{EngineError, limits};
use bastion_protocol::pb::ErrorCode;
use tokio::sync::{mpsc, oneshot, watch};

use crate::bytelog::{ByteLog, LogError, LogLimits, LogReader};
use crate::pty::{ExitStatus, ProcessIdentity, Pty, PtyHandle, PtyReader, PtyWriter, SpawnSpec};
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

enum Command {
    Input {
        epoch: u32,
        bytes: Vec<u8>,
        first_only: bool,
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
    /// Lines of the engine for the screen and the log, never for the program.
    Note {
        bytes: Vec<u8>,
        reply: oneshot::Sender<()>,
    },
    Stop {
        reply: oneshot::Sender<ExitStatus>,
    },
    /// The planned stop of an engine with a Keeper: see `detach`.
    Detach {
        reply: oneshot::Sender<()>,
    },
}

/// What the process task is told.
enum Ending {
    /// Run the stop sequence. Also what a dropped sender means.
    Stop,
    /// Leave the process alone and end.
    Detach,
}

enum ToWriter {
    Bytes(Vec<u8>),
    First(FirstInput, oneshot::Sender<Result<(), EngineError>>),
    /// Change the size by one row and back.
    Redraw,
}

/// A Run can still be in the queue or partway through a write when the
/// writer ends. Release the reservation in either case, even on cancellation.
struct FirstInput {
    bytes: Vec<u8>,
    waiting: Arc<AtomicUsize>,
}

impl FirstInput {
    fn new(bytes: Vec<u8>, waiting: &Arc<AtomicUsize>) -> Self {
        waiting.fetch_add(bytes.len(), Ordering::Relaxed);
        Self {
            bytes,
            waiting: waiting.clone(),
        }
    }

    fn finish(self, reply: oneshot::Sender<Result<(), EngineError>>, result: &std::io::Result<()>) {
        drop(self);
        let outcome = result
            .as_ref()
            .map(|_| ())
            .map_err(|_| EngineError::new(ErrorCode::Internal, "The terminal could not confirm its first input."));
        let _ = reply.send(outcome);
    }
}

impl Drop for FirstInput {
    fn drop(&mut self) {
        self.waiting.fetch_sub(self.bytes.len(), Ordering::Relaxed);
    }
}

struct Inner {
    commands: mpsc::UnboundedSender<Command>,
    status: watch::Receiver<Status>,
    end: watch::Receiver<u64>,
    closed: watch::Receiver<bool>,
    reader: LogReader,
    /// A duplicate of the PTY master, for the Keeper.
    master: std::os::fd::OwnedFd,
    process: ProcessIdentity,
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
        let dir = log_dir.to_path_buf();
        let line = format!("\r\n\x1b[2m[{}]\x1b[0m\r\n", notice.unwrap_or("new shell"));
        let (cols, rows, limits) = (spec.cols, spec.rows, options.log);
        let (log, screen) = on_disk(move || {
            let opened = ByteLog::open(&dir, limits)?;
            let mut log = opened.log;
            let mut screen = Screen::new(cols, rows);
            if !opened.created {
                if opened.clean {
                    // A start after a crash made a new epoch already.
                    log.begin_epoch()?;
                }
                replay(&log.reader(), &mut screen);
                let mut bytes = screen.restart_reset();
                screen.process(line.as_bytes());
                bytes.extend_from_slice(line.as_bytes());
                log.append(&bytes, unix_seconds())?;
            }
            Ok((log, screen))
        })
        .await
        .map_err(log_error)?;

        let pty = Pty::spawn(&spec)
            .map_err(|e| EngineError::new(ErrorCode::SpawnFailed, format!("{} did not start: {e}", spec.argv.join(" "))))?;
        TerminalSession::launch(pty, log, screen, spec.cols, spec.rows, options, true)
    }

    /// Takes over a terminal that lived through a stop of the engine
    /// (CONTRACTS-2.md section 8.4). `master` is its PTY master from the
    /// Keeper, `process` its process as the store has it, and `cols` and
    /// `rows` its size as the store has it. No process is started.
    ///
    /// - A log with its clean-stop marker (a planned stop): the epoch and
    ///   the offsets go on. A viewer resumes with a `delta`.
    /// - A log with no marker (the engine crashed): a new epoch. Bytes that
    ///   the old engine read and did not log are lost, so the log gets the
    ///   line `[engine restarted: output may be missing here]` in dim text,
    ///   and the PTY size changes by one row and back after `REDRAW_PAUSE`,
    ///   so that a full-screen program draws again.
    ///
    /// In both cases the end of the log is replayed into the screen model.
    /// Errors: `INTERNAL` when the log does not open or `master` is not a
    /// terminal.
    pub async fn adopt(
        master: std::os::fd::OwnedFd,
        process: ProcessIdentity,
        cols: u16,
        rows: u16,
        log_dir: &Path,
        options: SessionOptions,
    ) -> Result<TerminalSession, EngineError> {
        let log_error = |error: LogError| EngineError::internal("the terminal log", error);
        let pty = Pty::adopt(master, process).map_err(|error| EngineError::internal("the adopted terminal", error))?;
        let dir = log_dir.to_path_buf();
        let limits = options.log;
        let (log, screen, crashed) = on_disk(move || {
            let opened = ByteLog::open(&dir, limits)?;
            let mut log = opened.log;
            let mut screen = Screen::new(cols, rows);
            let crashed = !opened.created && !opened.clean;
            if !opened.created {
                replay(&log.reader(), &mut screen);
            }
            if crashed {
                let line = "\r\n\x1b[2m[engine restarted: output may be missing here]\x1b[0m\r\n";
                screen.process(line.as_bytes());
                log.append(line.as_bytes(), unix_seconds())?;
            }
            Ok((log, screen, crashed))
        })
        .await
        .map_err(log_error)?;
        let session = TerminalSession::launch(pty, log, screen, cols, rows, options, false)?;
        if crashed {
            session.redraw().await;
        }
        Ok(session)
    }

    /// The three tasks of a terminal, around a PTY that runs. `fresh`: the
    /// process is new and the cursor is at the start of a line, so the first
    /// note goes above everything that the process writes.
    fn launch(
        pty: Pty,
        log: ByteLog,
        screen: Screen,
        cols: u16,
        rows: u16,
        options: SessionOptions,
        fresh: bool,
    ) -> Result<TerminalSession, EngineError> {
        let process = pty.identity();
        let master = pty.master().map_err(|e| EngineError::internal("the terminal handle", e))?;
        let (reader, writer, mut control) = pty.split();
        let handle = control.handle().map_err(|e| EngineError::internal("the terminal handle", e))?;
        let waiting = Arc::new(AtomicUsize::new(0));

        let status = Status {
            state: State::Running,
            epoch: log.epoch(),
            cols,
            rows,
            title: screen.title().to_string(),
            exit: None,
        };
        let (status_tx, status_rx) = watch::channel(status);
        let (end_tx, end_rx) = watch::channel(log.end());
        let (closed_tx, closed_rx) = watch::channel(false);
        let (command_tx, command_rx) = mpsc::unbounded_channel();
        let (writer_tx, writer_rx) = mpsc::unbounded_channel();
        let (stop_tx, stop_rx) = oneshot::channel::<Ending>();
        let (exit_tx, exit_rx) = oneshot::channel();
        let log_reader = log.reader();

        tokio::spawn(write_loop(writer, writer_rx, waiting.clone(), status_rx.clone(), || {
            tokio::time::sleep(limits::REDRAW_PAUSE)
        }));
        let step_wait = options.step_wait;
        tokio::spawn(async move {
            let status = tokio::select! {
                status = control.wait() => status,
                ending = stop_rx => match ending {
                    // The engine stops and a Keeper holds the terminal: the
                    // process lives on, and nobody waits for its end here.
                    Ok(Ending::Detach) => return,
                    // A stop request, or the session is gone: both run the stop sequence.
                    Ok(Ending::Stop) | Err(_) => control.stop(step_wait).await,
                },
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
            closed: closed_tx,
            writer: writer_tx,
            waiting,
            handle,
            backlog: Vec::new(),
            backlog_at: 0,
            stop: Some(stop_tx),
            stop_waiters: Vec::new(),
            stopped: None,
            under_note: fresh.then(Vec::new),
            typed: !fresh,
        };
        tokio::spawn(core.run(reader, command_rx, exit_rx));

        Ok(TerminalSession {
            inner: Arc::new(Inner {
                commands: command_tx,
                status: status_rx,
                end: end_rx,
                closed: closed_rx,
                reader: log_reader,
                master,
                process,
            }),
        })
    }

    /// A duplicate of the PTY master of this terminal, for the Keeper.
    pub fn master(&self) -> std::io::Result<std::os::fd::OwnedFd> {
        self.inner.master.try_clone()
    }

    /// The process of this terminal: its ID and its start time.
    pub fn process(&self) -> ProcessIdentity {
        self.inner.process
    }

    /// The planned stop of an engine whose Keeper holds this terminal
    /// (CONTRACTS-2.md section 8.3): the session stops reading the PTY,
    /// writes every byte that it read to the log, closes the log with the
    /// clean-stop marker, and ends. The process gets no signal and lives on.
    /// The next engine goes on with the same epoch. After this call the
    /// session answers nothing more.
    pub async fn detach(&self) {
        let (reply, answer) = oneshot::channel();
        if self.inner.commands.send(Command::Detach { reply }).is_ok() {
            let _ = answer.await;
        }
    }

    /// How many handles of this session exist. A closed terminal that is
    /// still held somewhere keeps its files open: tests look for that.
    pub fn holders(&self) -> usize {
        Arc::strong_count(&self.inner)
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
        self.send_input(epoch, bytes, false).await
    }

    /// The workspace launch must not append to text typed from another
    /// window after the terminal appeared on the host stream. Wait for
    /// the complete write to the PTY, not just the queue reservation.
    pub async fn first_input(&self, epoch: u32, bytes: &[u8]) -> Result<(), EngineError> {
        self.send_input(epoch, bytes, true).await
    }

    async fn send_input(&self, epoch: u32, bytes: &[u8], first_only: bool) -> Result<(), EngineError> {
        let (reply, answer) = oneshot::channel();
        self.ask(
            Command::Input {
                epoch,
                bytes: bytes.to_vec(),
                first_only,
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
        self.ask(Command::Resize { cols, rows, reply }, answer).await?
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

    /// Turns true after `stop`: the log is closed and no byte will follow.
    /// A sender that sent everything up to the end then ends its stream.
    pub fn closed(&self) -> watch::Receiver<bool> {
        self.inner.closed.clone()
    }

    /// A snapshot of the screen, with the log offset where a viewer goes on.
    pub async fn snapshot(&self) -> Result<SnapshotAt, EngineError> {
        let (reply, answer) = oneshot::channel();
        self.ask(Command::Snapshot { reply }, answer).await?
    }

    /// Writes lines of the engine on the screen and into the log, through the
    /// path of the output of the process; the process never reads them
    /// (CONTRACTS-17.md 3.3). `bytes` are whole lines: they end with a line
    /// end. The note goes above what the process wrote since the last note,
    /// until the first input, and above the line of the cursor after it: so
    /// a prompt that waits is written again under the note, and never cuts
    /// it. `INTERNAL` when the session is gone.
    pub async fn note(&self, bytes: &[u8]) -> Result<(), EngineError> {
        let (reply, answer) = oneshot::channel();
        self.ask(
            Command::Note {
                bytes: bytes.to_vec(),
                reply,
            },
            answer,
        )
        .await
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
        self.ask(Command::Stop { reply }, answer).await.unwrap_or(ExitStatus::Unknown)
    }

    async fn ask<T>(&self, command: Command, answer: oneshot::Receiver<T>) -> Result<T, EngineError> {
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
    closed: watch::Sender<bool>,
    writer: mpsc::UnboundedSender<ToWriter>,
    /// The bytes that wait in the queue of the writer.
    waiting: Arc<AtomicUsize>,
    /// The terminal itself: the size, and a read that never waits.
    handle: PtyHandle,
    /// Output that was read and waits for its turn in the screen model:
    /// the bytes from `backlog_at` on. Empty once all had their turn.
    backlog: Vec<u8>,
    backlog_at: usize,
    stop: Option<oneshot::Sender<Ending>>,
    stop_waiters: Vec<oneshot::Sender<ExitStatus>>,
    /// Set by the clean stop.
    stopped: Option<ExitStatus>,
    /// The output that a note goes above: everything since the last note
    /// until the first input (the first prompt of a shell, also on two
    /// lines), then only the line of the cursor. `None` when it is longer
    /// than `OUTPUT_SLICE_BYTES`, or not known: a note then starts on a
    /// new line.
    under_note: Option<Vec<u8>>,
    /// Input reached the process.
    typed: bool,
}

impl Core {
    async fn run(mut self, mut reader: PtyReader, mut commands: mpsc::UnboundedReceiver<Command>, mut exit: oneshot::Receiver<ExitStatus>) {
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
            let flush_at = (!self.pending.is_empty()).then(|| self.last_flush + self.options.output_window);
            let hold_at = self.screen.holds().then(|| self.last_output + self.options.sequence_hold);
            // The give-up time counts only while a stop waits for the end of the output.
            let close_at = give_up.filter(|_| self.stopped.is_none() && !self.stop_waiters.is_empty() && reading);
            let timer = [flush_at, hold_at, close_at].into_iter().flatten().min();
            tokio::select! {
                // One piece of the output that was read. Between two pieces
                // the other arms get their turn: input, a stop, a snapshot.
                _ = std::future::ready(()), if !self.backlog.is_empty() => {
                    // A cursor, so that a piece costs no copy of the rest.
                    let backlog = std::mem::take(&mut self.backlog);
                    let end = backlog.len().min(self.backlog_at + limits::OUTPUT_SLICE_BYTES);
                    self.output(&backlog[self.backlog_at..end]).await;
                    self.backlog = backlog;
                    self.backlog_at = end;
                    if end == self.backlog.len() {
                        self.backlog.clear();
                        self.backlog_at = 0;
                    }
                }
                read = reader.read(&mut buf), if reading && self.backlog.is_empty() => match read {
                    Ok(0) => reading = false,
                    Ok(n) => self.backlog.extend_from_slice(&buf[..n]),
                    Err(error) => {
                        tracing::warn!(%error, "reading a terminal failed");
                        reading = false;
                    }
                },
                status = &mut exit, if !exited => {
                    exited = true;
                    self.flush_all().await;
                    let status = status.unwrap_or(ExitStatus::Unknown);
                    self.status.send_modify(|s| {
                        s.state = State::Exited;
                        s.exit = Some(status);
                    });
                    give_up = Some(Instant::now() + Duration::from_millis(500));
                }
                command = commands.recv() => match command {
                    Some(Command::Detach { reply }) => {
                        // Nothing more is read from here on. What the PTY
                        // still holds waits there for the next engine.
                        let rest = std::mem::take(&mut self.backlog);
                        let at = std::mem::take(&mut self.backlog_at);
                        self.output(&rest[at..]).await;
                        self.flush_all().await;
                        if let Some(log) = self.log.take() {
                            match tokio::task::spawn_blocking(move || log.close_clean()).await {
                                Ok(Ok(())) => {}
                                Ok(Err(error)) => tracing::error!(%error, "the clean-stop marker of a terminal log was not written"),
                                Err(error) => tracing::error!(%error, "the clean stop of a terminal log did not run"),
                            }
                        }
                        if let Some(stop) = self.stop.take() {
                            let _ = stop.send(Ending::Detach);
                        }
                        let _ = reply.send(());
                        return;
                    }
                    Some(command) => self.command(command).await,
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
                        // The wait is over only when no output waits in the
                        // terminal. This task may be late, and the rest of
                        // the sequence may be there already.
                        let more = if reading && self.backlog.is_empty() {
                            self.handle.read_now(&mut buf).unwrap_or(0)
                        } else {
                            self.backlog.len() - self.backlog_at
                        };
                        if more == 0 {
                            let held = self.screen.release_held();
                            self.pending.extend_from_slice(&held);
                        } else if self.backlog.is_empty() {
                            self.backlog.extend_from_slice(&buf[..more]);
                        }
                    }
                    if !self.pending.is_empty() && now >= self.last_flush + self.options.output_window {
                        self.flush().await;
                    }
                }
            }
        }
    }

    /// Output of the PTY.
    async fn output(&mut self, raw: &[u8]) {
        self.keep_under_note(raw);
        self.show(raw, true).await;
    }

    /// Bytes for the screen and the log: with `answer`, answers to the
    /// queries go back to the process at once. Bytes for the log wait for
    /// the window, and the first bytes after an idle time go out at once.
    async fn show(&mut self, raw: &[u8], answer: bool) {
        let processed = self.screen.process(raw);
        if answer && !processed.replies.is_empty() {
            // A program that asks and never reads gets no more answers.
            if self.waiting.load(Ordering::Relaxed) <= limits::ANSWER_QUEUE_BYTES {
                self.write(processed.replies);
            }
        }
        self.last_output = Instant::now();
        self.pending.extend_from_slice(&processed.log);
        if self.last_flush.elapsed() >= self.options.output_window {
            self.flush().await;
        }
        if self.screen.title() != self.status.borrow().title {
            let title = self.screen.title().to_string();
            self.status.send_modify(|s| s.title = title);
        }
    }

    fn keep_under_note(&mut self, raw: &[u8]) {
        let line_end = raw.iter().rposition(|byte| *byte == b'\n');
        match (&mut self.under_note, line_end) {
            (_, Some(at)) if self.typed => self.under_note = Some(raw[at + 1..].to_vec()),
            (Some(under), _) => under.extend_from_slice(raw),
            (None, _) => {}
        }
        if self
            .under_note
            .as_ref()
            .is_some_and(|under| under.len() > limits::OUTPUT_SLICE_BYTES)
        {
            self.under_note = None;
        }
    }

    /// A note of the engine. The output that it goes above is erased, from
    /// the start of its first line, and written again after it, with no
    /// answer to a query a second time. A cursor moved up by a line feed
    /// counts; a line that wrapped does not, and stays above the note.
    async fn note(&mut self, note: &[u8]) {
        let bytes = match self.under_note.take() {
            Some(under) if under.is_empty() => {
                self.under_note = Some(under);
                note.to_vec()
            }
            Some(under) => {
                let lines = under.iter().filter(|byte| **byte == b'\n').count();
                let up = if lines == 0 { String::new() } else { format!("\x1b[{lines}A") };
                let bytes = [format!("\r{up}\x1b[J").as_bytes(), note, &under].concat();
                self.under_note = Some(under);
                bytes
            }
            None => {
                self.under_note = Some(Vec::new());
                [b"\r\n".as_slice(), note].concat()
            }
        };
        self.show(&bytes, false).await;
    }

    /// Gives bytes to the writer and counts them as waiting.
    fn write(&mut self, bytes: Vec<u8>) {
        let len = bytes.len();
        self.waiting.fetch_add(len, Ordering::Relaxed);
        if self.writer.send(ToWriter::Bytes(bytes)).is_err() {
            self.waiting.fetch_sub(len, Ordering::Relaxed);
            tracing::debug!("the terminal writer is closed");
        }
    }

    /// Appends the waiting bytes to the log, then tells the senders. The
    /// append runs on a blocking thread, so a slow disk holds up only this
    /// terminal. The core waits for it: one append at a time keeps the
    /// order, and the end moves only after the bytes are in the log.
    async fn flush(&mut self) {
        self.last_flush = Instant::now();
        if self.pending.is_empty() {
            return;
        }
        let Some(mut log) = self.log.take() else {
            self.pending.clear();
            return;
        };
        let bytes = std::mem::take(&mut self.pending);
        let now = unix_seconds();
        match on_disk(move || log.append(&bytes, now).map(|_| log)).await {
            Ok(log) => {
                self.end.send_replace(log.end());
                self.log = Some(log);
            }
            Err(error) => {
                // A half-written append would shift every later offset. So the log ends here.
                tracing::error!(%error, "the terminal log cannot be written. Output of this terminal is lost from here");
            }
        }
    }

    /// Everything to the log, held bytes included.
    async fn flush_all(&mut self) {
        let held = self.screen.release_held();
        self.pending.extend_from_slice(&held);
        self.flush().await;
    }

    async fn command(&mut self, command: Command) {
        let exited = self.status.borrow().state == State::Exited;
        let ended = || EngineError::new(ErrorCode::TerminalExited, "the process of this terminal ended");
        match command {
            Command::Input {
                epoch,
                bytes,
                first_only,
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
                } else if first_only && (self.typed || !self.stop_waiters.is_empty()) {
                    Err(EngineError::new(
                        ErrorCode::FailedPrecondition,
                        "The new terminal is no longer unused.",
                    ))
                } else if self.waiting.load(Ordering::Relaxed) + bytes.len() > limits::INPUT_QUEUE_BYTES {
                    Err(EngineError::new(
                        ErrorCode::LimitExceeded,
                        "the program of this terminal does not read its input, and too much waits already",
                    ))
                } else if first_only {
                    // Claim the first input before another command can arrive.
                    // A dropped writer closes the reply and fails the request.
                    self.typed = true;
                    let input = FirstInput::new(bytes, &self.waiting);
                    if self.writer.send(ToWriter::First(input, reply)).is_err() {
                        tracing::debug!("the terminal writer closed before its first input");
                    }
                    return;
                } else {
                    self.write(bytes);
                    self.typed = true;
                    Ok(())
                };
                let _ = reply.send(result);
            }
            Command::Note { bytes, reply } => {
                self.note(&bytes).await;
                let _ = reply.send(());
            }
            Command::Resize { cols, rows, reply } => {
                let range = limits::MIN_TERMINAL_SIZE..=limits::MAX_TERMINAL_SIZE;
                let result = if !range.contains(&cols) || !range.contains(&rows) {
                    Err(EngineError::invalid(format!("a terminal of {cols} by {rows} is outside {range:?}")))
                } else if exited {
                    Err(ended())
                } else {
                    self.screen.resize(cols, rows);
                    self.status.send_if_modified(|s| {
                        let changed = (s.cols, s.rows) != (cols, rows);
                        (s.cols, s.rows) = (cols, rows);
                        changed
                    });
                    // At once, on the terminal itself: the writer may be
                    // busy with input that the program does not read.
                    self.handle
                        .resize(cols, rows)
                        .map_err(|e| EngineError::internal("the size of the terminal", e))
                };
                let _ = reply.send(result);
            }
            Command::Snapshot { reply } => {
                // The log must hold everything that the screen saw, except
                // the head of an unfinished sequence that is still held.
                self.flush().await;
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
                    let _ = self.writer.send(ToWriter::Redraw);
                }
            }
            // `run` handles it before it comes here.
            Command::Detach { reply } => {
                let _ = reply.send(());
            }
            Command::Stop { reply } => match &self.stopped {
                Some(status) => {
                    let _ = reply.send(status.clone());
                }
                None => {
                    self.stop_waiters.push(reply);
                    // The process task runs the stop sequence. A process that ended already ignores it.
                    if let Some(stop) = self.stop.take() {
                        let _ = stop.send(Ending::Stop);
                    }
                }
            },
        }
    }

    /// The clean stop: the rest of the output and the marker.
    async fn close(&mut self) {
        // Output that was read and did not have its turn yet.
        let rest = std::mem::take(&mut self.backlog);
        let at = std::mem::take(&mut self.backlog_at);
        self.output(&rest[at..]).await;
        self.flush_all().await;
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
        let status = self.status.borrow().exit.clone().unwrap_or(ExitStatus::Unknown);
        // A stop caller can read the flag as soon as its reply wakes it.
        self.closed.send_replace(true);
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
/// `waiting` counts the bytes in the queue: the session refuses input and
/// drops answers when too much waits for a program that does not read.
/// `status` gives the size of now: a redraw goes back to it, not to the size
/// of the time when it was asked, so a resize from a viewer in the pause of
/// the redraw stays (found with the second viewer, CONTRACTS-7.md 11.5).
/// `pause` is the wait of a redraw: `REDRAW_PAUSE`, or a gate in a test.
async fn write_loop<P, F>(
    mut writer: PtyWriter,
    mut queue: mpsc::UnboundedReceiver<ToWriter>,
    waiting: Arc<AtomicUsize>,
    status: watch::Receiver<Status>,
    pause: P,
) where
    P: Fn() -> F,
    F: std::future::Future<Output = ()>,
{
    while let Some(message) = queue.recv().await {
        let result = match message {
            ToWriter::Bytes(bytes) => {
                let result = writer.write_all(&bytes).await;
                waiting.fetch_sub(bytes.len(), Ordering::Relaxed);
                result
            }
            ToWriter::First(input, reply) => {
                let result = writer.write_all(&input.bytes).await;
                input.finish(reply, &result);
                result
            }
            ToWriter::Redraw => {
                let size = || {
                    let now = status.borrow();
                    (now.cols, now.rows)
                };
                let (cols, rows) = size();
                let other = if rows > limits::MIN_TERMINAL_SIZE { rows - 1 } else { rows + 1 };
                let first = writer.resize(cols, other);
                pause().await;
                let (mut cols, mut rows) = size();
                let mut result = first.and(writer.resize(cols, rows));
                // `Core` sets the status, then resizes: a resize between the
                // read and the call above shows here, and goes last.
                while size() != (cols, rows) {
                    (cols, rows) = size();
                    result = result.and(writer.resize(cols, rows));
                }
                result
            }
        };
        if let Err(error) = result {
            // The process is gone. What is still in the queue has nowhere to go.
            tracing::debug!(%error, "writing to a terminal failed");
        }
    }
}

/// Runs work on the files of a log on a blocking thread: a slow disk, or
/// the replay of a long history, must not hold up the async workers that
/// serve the other terminals and connections.
async fn on_disk<T: Send + 'static>(work: impl FnOnce() -> Result<T, LogError> + Send + 'static) -> Result<T, LogError> {
    tokio::task::spawn_blocking(work)
        .await
        .unwrap_or_else(|error| Err(LogError::Io(std::io::Error::other(error))))
}

async fn sleep_until(at: Option<Instant>) {
    match at {
        Some(at) => tokio::time::sleep_until(at.into()).await,
        None => std::future::pending().await,
    }
}

fn unix_seconds() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0)
}

#[cfg(test)]
mod tests {
    use std::os::fd::OwnedFd;

    use tokio::sync::Notify;
    use tokio::task::JoinHandle;

    use super::*;
    use crate::pty::PtyControl;

    #[tokio::test]
    async fn e4496_a_paused_writer_does_not_confirm_run() -> Result<(), Box<dyn std::error::Error>> {
        let mut rig = Rig::start();
        rig.redraw().await;
        let waiting = Arc::new(AtomicUsize::new(0));
        let bytes = b"input\n";
        let input = FirstInput::new(bytes.to_vec(), &waiting);
        let (reply, mut answer) = oneshot::channel();
        rig.queue.send(ToWriter::First(input, reply)).map_err(|_| "writer closed")?;
        assert_eq!(answer.try_recv(), Err(oneshot::error::TryRecvError::Empty));
        assert_eq!(waiting.load(Ordering::Relaxed), bytes.len());
        rig.go.notify_one();
        answer.await??;
        assert_eq!(waiting.load(Ordering::Relaxed), 0);
        rig.finish().await;
        Ok(())
    }

    #[tokio::test]
    async fn e4496_failed_and_abandoned_writes_release_the_entire_reservation() {
        let waiting = Arc::new(AtomicUsize::new(0));
        let input = || FirstInput::new(b"input\n".to_vec(), &waiting);
        let (reply, answer) = oneshot::channel();
        let failure = std::io::Error::from(std::io::ErrorKind::BrokenPipe);
        input().finish(reply, &Err(failure));
        assert!(matches!(answer.await, Ok(Err(error)) if error.code == ErrorCode::Internal));
        assert_eq!(waiting.load(Ordering::Relaxed), 0);

        // The writer can disappear both before and after the queue accepts the input.
        let (queue, receiver) = mpsc::unbounded_channel();
        let (reply, answer) = oneshot::channel();
        assert!(queue.send(ToWriter::First(input(), reply)).is_ok());
        drop(receiver);
        assert!(answer.await.is_err());
        assert_eq!(waiting.load(Ordering::Relaxed), 0);
        let (reply, answer) = oneshot::channel();
        assert!(queue.send(ToWriter::First(input(), reply)).is_err());
        assert!(answer.await.is_err());
        assert_eq!(waiting.load(Ordering::Relaxed), 0);
    }

    #[tokio::test]
    async fn e4496_rejected_input_does_not_claim_the_shell_but_a_lost_acknowledgment_does() -> Result<(), Box<dyn std::error::Error>> {
        let dir = tempfile::tempdir()?;
        let spec = SpawnSpec {
            argv: vec!["/bin/cat".into()],
            cwd: dir.path().to_path_buf(),
            env: Vec::new(),
            cols: limits::DEFAULT_COLS,
            rows: limits::DEFAULT_ROWS,
        };
        let session = TerminalSession::start(spec, dir.path(), None, SessionOptions::default()).await?;
        let epoch = session.status().borrow().epoch;
        let oversized = session.first_input(epoch, &vec![0; limits::INPUT_QUEUE_BYTES + 1]).await;
        assert_eq!(oversized.err().map(|error| error.code), Some(ErrorCode::LimitExceeded));
        let (reply, answer) = oneshot::channel();
        session
            .inner
            .commands
            .send(Command::Input {
                epoch,
                bytes: b"input\n".to_vec(),
                first_only: true,
                reply,
            })
            .map_err(|_| "terminal closed")?;
        drop(answer);
        let retry = session.first_input(epoch, b"another\n").await;
        assert_eq!(retry.err().map(|error| error.code), Some(ErrorCode::FailedPrecondition));
        session.input(epoch, b"ordinary input\n").await?;
        session.stop().await;
        Ok(())
    }

    #[tokio::test]
    async fn e4474_only_one_input_can_be_first() -> Result<(), Box<dyn std::error::Error>> {
        for already_typed in [false, true] {
            let dir = tempfile::tempdir()?;
            let spec = SpawnSpec {
                argv: vec!["/bin/cat".into()],
                cwd: dir.path().to_path_buf(),
                env: Vec::new(),
                cols: limits::DEFAULT_COLS,
                rows: limits::DEFAULT_ROWS,
            };
            let session = TerminalSession::start(spec, dir.path(), None, SessionOptions::default()).await?;
            let epoch = session.status().borrow().epoch;
            let stale = session.first_input(epoch.wrapping_add(1), b"old").await;
            assert_eq!(stale.err().map(|e| e.code), Some(ErrorCode::StaleEpoch));
            if already_typed {
                session.input(epoch, b"draft").await?;
            }
            let pair = tokio::join!(session.first_input(epoch, b"a"), session.first_input(epoch, b"b"));
            let results = [pair.0, pair.1];
            assert_eq!(results.iter().filter(|r| r.is_ok()).count(), usize::from(!already_typed));
            for error in results.into_iter().filter_map(Result::err) {
                assert_eq!(error.code, ErrorCode::FailedPrecondition);
            }
            session.input(epoch, b"ordinary input\n").await?;
            session.stop().await;
        }
        Ok(())
    }

    /// A writer task on a real PTY, whose redraw pause ends only when the
    /// test says so. The test plays `Core`: it sets the status, then resizes.
    struct Rig {
        master: OwnedFd,
        handle: PtyHandle,
        control: PtyControl,
        status: watch::Sender<Status>,
        queue: mpsc::UnboundedSender<ToWriter>,
        paused: mpsc::UnboundedReceiver<()>,
        go: Arc<Notify>,
        task: JoinHandle<()>,
    }

    impl Rig {
        fn start() -> Rig {
            let spec = SpawnSpec {
                argv: vec!["/bin/sleep".into(), "30".into()],
                cwd: std::env::temp_dir(),
                env: Vec::new(),
                cols: 80,
                rows: 24,
            };
            let pty = Pty::spawn(&spec).expect("a PTY");
            let master = pty.master().expect("the master");
            let (_reader, writer, control) = pty.split();
            let handle = control.handle().expect("a handle");
            let (status, status_rx) = watch::channel(Status {
                state: State::Running,
                epoch: 1,
                cols: 80,
                rows: 24,
                title: String::new(),
                exit: None,
            });
            let (queue, queue_rx) = mpsc::unbounded_channel();
            let (paused_tx, paused) = mpsc::unbounded_channel();
            let go = Arc::new(Notify::new());
            let gate = go.clone();
            let pause = move || {
                let (paused_tx, gate) = (paused_tx.clone(), gate.clone());
                async move {
                    let _ = paused_tx.send(());
                    gate.notified().await;
                }
            };
            let task = tokio::spawn(write_loop(writer, queue_rx, Arc::new(AtomicUsize::new(0)), status_rx, pause));
            Rig {
                master,
                handle,
                control,
                status,
                queue,
                paused,
                go,
                task,
            }
        }

        fn size(&self) -> (u16, u16) {
            let size = rustix::termios::tcgetwinsize(&self.master).expect("the size");
            (size.ws_col, size.ws_row)
        }

        /// What `Core` does for `resize_terminal`.
        fn resize(&self, cols: u16, rows: u16) {
            self.status.send_modify(|s| (s.cols, s.rows) = (cols, rows));
            self.handle.resize(cols, rows).expect("resize");
        }

        /// Asks a redraw, and comes back in its pause.
        async fn redraw(&mut self) {
            self.queue.send(ToWriter::Redraw).expect("the writer runs");
            self.paused.recv().await.expect("the pause starts");
        }

        /// Ends the pause and the writer, and gives the size it left.
        async fn finish(self) -> (u16, u16) {
            let Rig {
                master,
                mut control,
                queue,
                go,
                task,
                ..
            } = self;
            go.notify_one();
            drop(queue);
            task.await.expect("the writer ends");
            let size = rustix::termios::tcgetwinsize(&master).expect("the size");
            let _ = control.stop(Duration::from_millis(300)).await;
            (size.ws_col, size.ws_row)
        }
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e712_unit_a_resize_in_the_pause_of_a_redraw_stays() {
        let mut rig = Rig::start();
        rig.redraw().await;
        assert_eq!(rig.size(), (80, 23), "one row less in the pause");
        rig.resize(100, 30);
        assert_eq!(rig.finish().await, (100, 30));
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e712_unit_two_resizes_in_the_pause_the_last_stays() {
        let mut rig = Rig::start();
        rig.redraw().await;
        rig.resize(100, 30);
        rig.resize(90, 40);
        assert_eq!(rig.finish().await, (90, 40));
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e712_unit_a_redraw_starts_from_the_size_of_now() {
        let mut rig = Rig::start();
        rig.resize(120, 50);
        rig.redraw().await;
        assert_eq!(rig.size(), (120, 49));
        rig.resize(100, 30);
        assert_eq!(rig.finish().await, (100, 30));
    }
}
