//! Card E6 (lead). One terminal: its process, its log and its screen model.
//! CONTRACTS.md section 7.

use std::path::Path;
use std::time::Duration;

use pitwall_core::{EngineError, limits, not_built};
use tokio::sync::watch;

use crate::bytelog::{LogLimits, LogReader};
use crate::pty::{ExitStatus, SpawnSpec};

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

/// A running terminal. Cheap to clone. All clones are the same terminal.
#[derive(Clone)]
pub struct TerminalSession {
    _private: (),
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
        let _ = (spec, log_dir, notice, options);
        not_built("E6")
    }

    /// The status. It changes when the state, the epoch, the size or the
    /// title changes.
    pub fn status(&self) -> watch::Receiver<Status> {
        not_built("E6")
    }

    /// Writes input to the process. `STALE_EPOCH` when `epoch` is not the
    /// current epoch, `TERMINAL_EXITED` when the process ended. In both
    /// cases no byte is written.
    pub async fn input(&self, epoch: u32, bytes: &[u8]) -> Result<(), EngineError> {
        let _ = (epoch, bytes);
        not_built("E6")
    }

    /// Changes the size. `INVALID_ARGUMENT` outside `MIN_TERMINAL_SIZE` to
    /// `MAX_TERMINAL_SIZE`, `TERMINAL_EXITED` when the process ended.
    pub async fn resize(&self, cols: u16, rows: u16) -> Result<(), EngineError> {
        let _ = (cols, rows);
        not_built("E6")
    }

    /// A reader of the log.
    pub fn log(&self) -> LogReader {
        not_built("E6")
    }

    /// The end offset of the log. It changes after each append. A sender
    /// waits on it and then reads the log (stream rule 2).
    pub fn end(&self) -> watch::Receiver<u64> {
        not_built("E6")
    }

    /// A snapshot of the screen, with the log offset where a viewer goes on.
    pub async fn snapshot(&self) -> Result<SnapshotAt, EngineError> {
        not_built("E6")
    }

    /// Changes the PTY size by one row and back, so that a full-screen
    /// program draws again (ARCHITECTURE.md section 6, item 6).
    pub async fn redraw(&self) {
        not_built("E6")
    }

    /// Runs the stop sequence, writes the rest of the output to the log,
    /// closes the log with the clean-stop marker, and returns how the
    /// process ended. A second call returns the same status.
    pub async fn stop(&self) -> ExitStatus {
        not_built("E6")
    }
}
