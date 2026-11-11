//! Card E3. One process on a pseudo terminal. CONTRACTS.md section 7.2.

use std::io;
use std::path::PathBuf;
use std::time::Duration;

use pitwall_core::not_built;

/// What to start. A process starts from an argument list, never from a shell
/// string (ARCHITECTURE.md section 12, rule 2).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SpawnSpec {
    /// The program and its arguments. `argv[0]` is looked up on `PATH` of
    /// `env` when it has no slash. Never empty.
    pub argv: Vec<String>,
    /// The folder where the process starts.
    pub cwd: PathBuf,
    /// The whole environment of the process. Nothing else is passed on.
    pub env: Vec<(String, String)>,
    pub cols: u16,
    pub rows: u16,
}

/// A process is its ID plus its start time (`procinfo::start_time`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ProcessIdentity {
    pub pid: u32,
    pub start_time: u64,
}

/// How a process ended.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ExitStatus {
    Code(i32),
    /// The name of the signal, for example "SIGKILL".
    Signal(String),
    /// The process ended while nobody watched it.
    Unknown,
}

/// A started process with its pseudo terminal.
pub struct Pty {
    _private: (),
}

/// The output of the process.
pub struct PtyReader {
    _private: (),
}

/// The input of the process, and the size of the terminal.
pub struct PtyWriter {
    _private: (),
}

/// The process itself: its identity, its end and the stop sequence.
pub struct PtyControl {
    _private: (),
}

impl Pty {
    /// Starts the process.
    ///
    /// - It is the leader of a new session and of a new process group, and
    ///   the pseudo terminal is its controlling terminal.
    /// - The terminal has `spec.cols` and `spec.rows` before the process runs.
    /// - Its standard input, output and error are the terminal.
    /// - The environment is exactly `spec.env`.
    ///
    /// Errors: an empty `argv`, a `cwd` that is not a folder, a program that
    /// does not exist. The error names the cause.
    pub fn spawn(spec: &SpawnSpec) -> io::Result<Pty> {
        let _ = spec;
        not_built("E3")
    }

    /// The three parts, so that one task can read while another writes.
    pub fn split(self) -> (PtyReader, PtyWriter, PtyControl) {
        not_built("E3")
    }
}

impl PtyReader {
    /// Reads output into `buf`. `Ok(0)` means the end: every process that
    /// had the terminal open is gone. Linux reports that end as the error
    /// `EIO`. This function turns it into `Ok(0)`. The call is cancel safe:
    /// when its future is dropped before it is done, no byte is lost, and the
    /// next call reads on.
    pub async fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        let _ = buf;
        not_built("E3")
    }
}

impl PtyWriter {
    /// Writes all of `bytes` as input of the process.
    pub async fn write_all(&mut self, bytes: &[u8]) -> io::Result<()> {
        let _ = bytes;
        not_built("E3")
    }

    /// Changes the size of the terminal. The foreground process group gets
    /// `SIGWINCH` from the system.
    pub fn resize(&self, cols: u16, rows: u16) -> io::Result<()> {
        let _ = (cols, rows);
        not_built("E3")
    }
}

impl PtyControl {
    /// The ID and the start time of the process that `spawn` started.
    pub fn identity(&self) -> ProcessIdentity {
        not_built("E3")
    }

    /// Waits for the end of the process and returns how it ended. A second
    /// call returns the same status again.
    pub async fn wait(&mut self) -> io::Result<ExitStatus> {
        not_built("E3")
    }

    /// The stop sequence of CONTRACTS.md section 7.2. Returns the status of
    /// the process that `spawn` started.
    ///
    /// 0. Before any signal: list the processes of the terminal, each as its
    ///    ID plus its start time. These are the recorded processes.
    /// 1. Interrupt: `SIGINT` to the foreground process group of the terminal.
    /// 2. Terminate: `SIGHUP` and `SIGTERM` to every recorded process that
    ///    still runs, and to every process that the terminal shows now.
    /// 3. Kill: `SIGKILL` to the same set.
    ///
    /// After each step it waits at most `step_wait` and goes on at once when
    /// no process is left: no recorded process runs, and the terminal shows
    /// none. It returns when none is left, and at the latest about three
    /// times `step_wait` after it started.
    ///
    /// Why step 0: when the shell ends, the system takes the terminal away
    /// from the other processes of its session, and the terminal shows them
    /// no more. A recorded process is signalled only while its start time is
    /// still the recorded one, so a reused process ID is never signalled.
    pub async fn stop(&mut self, step_wait: Duration) -> io::Result<ExitStatus> {
        let _ = step_wait;
        not_built("E3")
    }
}
