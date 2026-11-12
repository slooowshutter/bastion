//! Card E3. One process on a pseudo terminal. CONTRACTS.md section 7.2.

use std::io;
use std::os::fd::{AsFd, OwnedFd};
use std::os::unix::process::ExitStatusExt;
use std::path::PathBuf;
use std::process::Stdio;
use std::time::Duration;

use rustix::process::{Pid, Signal, kill_process, kill_process_group};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::process::Child;

use crate::procinfo;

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

/// A process is its ID plus its start time (`procinfo::start_time`). The
/// start time is 0 when the process ended before it could be read.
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
    pty: pty_process::Pty,
    /// `None` for an adopted terminal: its process is not a child of this engine.
    child: Option<Child>,
    /// The name of the terminal device, without the `/dev/` head, for `ps -t`.
    tty: String,
    /// A second handle on the terminal, so that `stop` can ask for its
    /// foreground process group after the halves are gone.
    tty_fd: OwnedFd,
    identity: ProcessIdentity,
}

/// The output of the process.
pub struct PtyReader {
    reader: pty_process::OwnedReadPty,
}

/// The input of the process, and the size of the terminal.
pub struct PtyWriter {
    writer: pty_process::OwnedWritePty,
}

/// The terminal itself, beside its reader and its writer.
pub struct PtyHandle {
    fd: OwnedFd,
}

impl PtyHandle {
    /// Sets the size at once. `PtyWriter::resize` is the same call, but the
    /// writer can be busy with input that the program does not read.
    pub fn resize(&self, cols: u16, rows: u16) -> io::Result<()> {
        let size = rustix::termios::Winsize {
            ws_row: rows,
            ws_col: cols,
            ws_xpixel: 0,
            ws_ypixel: 0,
        };
        Ok(rustix::termios::tcsetwinsize(&self.fd, size)?)
    }

    /// Reads output that waits right now, and never waits itself. `Ok(0)`:
    /// nothing waits. Only the task that owns the `PtyReader` may call it,
    /// between two of its reads: the bytes come out of the same stream.
    pub fn read_now(&self, buf: &mut [u8]) -> io::Result<usize> {
        match rustix::io::read(&self.fd, buf) {
            Ok(n) => Ok(n),
            // Nothing waits, or (Linux) every process of the terminal is gone.
            Err(rustix::io::Errno::AGAIN | rustix::io::Errno::IO) => Ok(0),
            Err(error) => Err(error.into()),
        }
    }
}

/// The process itself: its identity, its end and the stop sequence.
pub struct PtyControl {
    /// `None` for an adopted terminal.
    child: Option<Child>,
    tty: String,
    tty_fd: OwnedFd,
    identity: ProcessIdentity,
    /// The first status is kept, so that `wait` and `stop` agree.
    status: Option<ExitStatus>,
    /// The program that lists the processes of a terminal.
    ps: &'static str,
}

/// `ps` by its full path, so that the stop sequence does not depend on the
/// `PATH` of the engine.
const PS: &str = "/bin/ps";

/// How long `stop` waits for the status of the first process after the last
/// step. A process that got `SIGKILL` ends at once: this is for the case
/// that no signal could be sent at all.
const STATUS_WAIT: Duration = Duration::from_secs(2);

/// How often the engine looks if the process of an adopted terminal is gone.
const ADOPTED_POLL: Duration = Duration::from_millis(200);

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
        let program = spec
            .argv
            .first()
            .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidInput, "the argument list of a process is empty"))?;
        let (pty, pts) = open_pair().map_err(|error| pty_error("open a terminal pair", error))?;
        // The size is set before the process runs, so it never sees another one.
        pty.resize(pty_process::Size::new(spec.rows, spec.cols))
            .map_err(|error| pty_error("set the first size", error))?;
        let tty_path =
            rustix::termios::ttyname(&pts, Vec::new()).map_err(|error| io::Error::other(format!("read the terminal name: {error}")))?;
        let tty_path = tty_path.to_string_lossy();
        let tty = tty_path.strip_prefix("/dev/").unwrap_or(&tty_path).to_string();
        let tty_fd = pty.as_fd().try_clone_to_owned()?;
        let child = pty_process::Command::new(program)
            .args(&spec.argv[1..])
            .env_clear()
            .envs(spec.env.iter().map(|(key, value)| (key.as_str(), value.as_str())))
            .current_dir(&spec.cwd)
            .spawn(pts)
            .map_err(|error| pty_error("start the process", error))?;
        let pid = child.id().ok_or_else(|| io::Error::other("the started process has no ID"))?;
        // A process that ended already has no start time to read. Zero is never
        // a real start time, so `stop` then never signals this ID.
        let start_time = procinfo::start_time(pid).unwrap_or(0);
        Ok(Pty {
            pty,
            child: Some(child),
            tty,
            tty_fd,
            identity: ProcessIdentity { pid, start_time },
        })
    }

    /// Takes over a terminal whose process another engine started: `master`
    /// is the PTY master that the Keeper held (CONTRACTS-2.md section 8.4),
    /// and `identity` is its process as the store has it. Nothing is started
    /// and no signal is sent.
    ///
    /// An error when `master` is not a terminal: any process of the user can
    /// reach the socket of the Keeper, so the descriptor is not trusted.
    pub fn adopt(master: OwnedFd, identity: ProcessIdentity) -> io::Result<Pty> {
        if !rustix::termios::isatty(&master) {
            return Err(io::Error::new(
                io::ErrorKind::InvalidInput,
                "the descriptor from the Keeper is not a terminal",
            ));
        }
        let flags = rustix::fs::fcntl_getfl(&master)?;
        rustix::fs::fcntl_setfl(&master, flags | rustix::fs::OFlags::NONBLOCK)?;
        let tty_path =
            rustix::pty::ptsname(&master, Vec::new()).map_err(|error| io::Error::other(format!("read the terminal name: {error}")))?;
        let tty_path = tty_path.to_string_lossy();
        let tty = tty_path.strip_prefix("/dev/").unwrap_or(&tty_path).to_string();
        let tty_fd = master.try_clone()?;
        // The one `unsafe` of adoption (CONTRACTS-2.md section 12, item 13):
        // tokio has no safe way to watch a descriptor that it did not open.
        // SAFETY: `master` is an `OwnedFd`, so it is valid and open, and it
        // stays open for as long as the `Pty` that owns it now. It is a
        // terminal (`isatty` above), and it is in non-blocking mode.
        #[allow(unsafe_code)]
        let pty = unsafe { pty_process::Pty::from_fd(master) }.map_err(|error| pty_error("watch the adopted terminal", error))?;
        Ok(Pty {
            pty,
            child: None,
            tty,
            tty_fd,
            identity,
        })
    }

    /// The process of this terminal.
    pub fn identity(&self) -> ProcessIdentity {
        self.identity
    }

    /// A duplicate of the PTY master, for the Keeper.
    pub fn master(&self) -> io::Result<OwnedFd> {
        self.tty_fd.try_clone()
    }

    /// The three parts, so that one task can read while another writes.
    pub fn split(self) -> (PtyReader, PtyWriter, PtyControl) {
        let Pty {
            pty,
            child,
            tty,
            tty_fd,
            identity,
        } = self;
        let (reader, writer) = pty.into_split();
        let control = PtyControl {
            child,
            tty,
            tty_fd,
            identity,
            status: None,
            ps: PS,
        };
        (PtyReader { reader }, PtyWriter { writer }, control)
    }
}

impl PtyReader {
    /// Reads output into `buf`. `Ok(0)` means the end: every process that
    /// had the terminal open is gone. Linux reports that end as the error
    /// `EIO`. This function turns it into `Ok(0)`. The call is cancel safe:
    /// when its future is dropped before it is done, no byte is lost, and the
    /// next call reads on.
    pub async fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        match self.reader.read(buf).await {
            Err(error) if error.raw_os_error() == Some(libc::EIO) => Ok(0),
            result => result,
        }
    }
}

impl PtyWriter {
    /// Writes all of `bytes` as input of the process.
    pub async fn write_all(&mut self, bytes: &[u8]) -> io::Result<()> {
        self.writer.write_all(bytes).await
    }

    /// Changes the size of the terminal. The foreground process group gets
    /// `SIGWINCH` from the system.
    pub fn resize(&self, cols: u16, rows: u16) -> io::Result<()> {
        self.writer
            .resize(pty_process::Size::new(rows, cols))
            .map_err(|error| pty_error("set the size", error))
    }
}

impl PtyControl {
    /// The ID and the start time of the process that `spawn` started.
    pub fn identity(&self) -> ProcessIdentity {
        self.identity
    }

    /// One more handle on the terminal, for what must not wait behind input
    /// that the program does not read.
    pub fn handle(&self) -> io::Result<PtyHandle> {
        Ok(PtyHandle {
            fd: self.tty_fd.try_clone()?,
        })
    }

    /// Waits for the end of the process and returns how it ended. A second
    /// call returns the same status again.
    pub async fn wait(&mut self) -> io::Result<ExitStatus> {
        if let Some(status) = &self.status {
            return Ok(status.clone());
        }
        let status = match self.child.as_mut() {
            Some(child) => exit_status(child.wait().await?),
            // An adopted process is not a child: nobody tells this engine
            // its exit status. It is gone when its ID has no process any
            // more, or one with another start time (CONTRACTS-2.md 8.4).
            None => {
                while self.adopted_runs() {
                    tokio::time::sleep(ADOPTED_POLL).await;
                }
                ExitStatus::Unknown
            }
        };
        self.status = Some(status.clone());
        Ok(status)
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
        if let Some(status) = self.try_end().await? {
            return Ok(status);
        }
        // Step 0: recorded before any signal, while the terminal still shows
        // the whole session.
        let mut recorded = self.terminal_processes().await;

        // Step 1: interrupt the foreground process group.
        self.interrupt().await;
        self.poll_until(step_wait, &recorded).await;
        if self.none_left(&recorded).await {
            return self.finish().await;
        }

        // Step 2: terminate. A process that started after step 0 (a shell
        // that was still starting, or one that answers the interrupt with a
        // new process) is recorded now, while the terminal still shows it:
        // after the shell ends it would be seen no more and live on.
        self.record_more(&mut recorded).await;
        self.signal(&recorded, &[Signal::HUP, Signal::TERM]).await;
        self.poll_until(step_wait, &recorded).await;
        if self.none_left(&recorded).await {
            return self.finish().await;
        }

        // Step 3: kill.
        self.record_more(&mut recorded).await;
        self.signal(&recorded, &[Signal::KILL]).await;
        self.poll_until(step_wait, &recorded).await;

        if !self.none_left(&recorded).await {
            tracing::warn!(
                pid = self.identity.pid,
                "a process of the terminal is still there after the stop sequence"
            );
        }
        self.finish().await
    }

    /// True while the process of an adopted terminal is still the one that
    /// the store named: the same ID with the same start time.
    fn adopted_runs(&self) -> bool {
        self.identity.start_time != 0 && procinfo::start_time(self.identity.pid).ok() == Some(self.identity.start_time)
    }

    /// The status, when the process already ended. Reaps it too.
    async fn try_end(&mut self) -> io::Result<Option<ExitStatus>> {
        if let Some(status) = &self.status {
            return Ok(Some(status.clone()));
        }
        let ended = match self.child.as_mut() {
            Some(child) => child.try_wait()?.map(exit_status),
            None => (!self.adopted_runs()).then_some(ExitStatus::Unknown),
        };
        if let Some(status) = ended {
            self.status = Some(status.clone());
            return Ok(Some(status));
        }
        Ok(None)
    }

    /// Waits for the status, reaping the child so that it is not a zombie.
    /// `stop` must return in every case (CONTRACTS.md section 7.2), so the
    /// wait has a limit: after it the status is `Unknown`.
    async fn finish(&mut self) -> io::Result<ExitStatus> {
        if let Some(status) = &self.status {
            return Ok(status.clone());
        }
        match tokio::time::timeout(STATUS_WAIT, self.wait()).await {
            Ok(status) => status,
            Err(_) => {
                tracing::error!(pid = self.identity.pid, "the terminal process did not end after the stop sequence");
                Ok(ExitStatus::Unknown)
            }
        }
    }

    /// For a test: the stop sequence with a `ps` that cannot run.
    #[doc(hidden)]
    pub fn use_ps_program(&mut self, program: &'static str) {
        self.ps = program;
    }

    /// The process IDs that the terminal shows now.
    async fn terminal_pids(&self) -> Vec<u32> {
        let output = tokio::process::Command::new(self.ps)
            .args(["-o", "pid=", "-t", &self.tty])
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .output()
            .await;
        match output {
            // `ps` prints nothing and exits 1 when no process is left. That is
            // "no process", not an error, so the status is not checked.
            Ok(output) => String::from_utf8_lossy(&output.stdout)
                .split_whitespace()
                .filter_map(|field| field.parse::<u32>().ok())
                .collect(),
            Err(error) => {
                tracing::warn!(%error, "the processes of the terminal could not be listed");
                Vec::new()
            }
        }
    }

    /// Step 0: the processes of the terminal, each with its start time.
    async fn terminal_processes(&self) -> Vec<ProcessIdentity> {
        // The process that `spawn` started is recorded in every case, also
        // when the list of the terminal cannot be read. Its start time is 0
        // when it ended before it could be read: then it is not recorded.
        let mut recorded = Vec::new();
        if self.identity.start_time != 0 {
            recorded.push(self.identity);
        }
        for pid in self.terminal_pids().await {
            if pid == self.identity.pid {
                continue;
            }
            if let Ok(start_time) = procinfo::start_time(pid) {
                recorded.push(ProcessIdentity { pid, start_time });
            }
        }
        recorded
    }

    /// Adds the processes that the terminal shows now and that are not
    /// recorded yet.
    async fn record_more(&self, recorded: &mut Vec<ProcessIdentity>) {
        for pid in self.terminal_pids().await {
            if recorded.iter().any(|item| item.pid == pid) {
                continue;
            }
            if let Ok(start_time) = procinfo::start_time(pid) {
                recorded.push(ProcessIdentity { pid, start_time });
            }
        }
    }

    /// `SIGINT` to the foreground process group of the terminal.
    async fn interrupt(&self) {
        match rustix::termios::tcgetpgrp(&self.tty_fd) {
            Ok(group) => report_kill(kill_process_group(group, Signal::INT), "the interrupt"),
            Err(error) => {
                tracing::warn!(%error, "the foreground process group of the terminal could not be read");
            }
        }
    }

    /// Sends `signals` to every recorded process that still runs with its
    /// recorded start time, and to every process the terminal shows now.
    async fn signal(&self, recorded: &[ProcessIdentity], signals: &[Signal]) {
        let mut targets: Vec<u32> = Vec::new();
        for item in recorded {
            // A start time that does not match means the system gave the ID to
            // another process. That one is never signalled.
            if procinfo::start_time(item.pid).ok() == Some(item.start_time) {
                targets.push(item.pid);
            }
        }
        for pid in self.terminal_pids().await {
            if !targets.contains(&pid) {
                targets.push(pid);
            }
        }
        for pid in targets {
            let Some(pid) = Pid::from_raw(pid as i32) else {
                continue;
            };
            for &signal in signals {
                report_kill(kill_process(pid, signal), "a signal");
            }
        }
    }

    /// True when the first process ended, no recorded process runs with its
    /// recorded start time, and the terminal shows nothing.
    async fn none_left(&mut self, recorded: &[ProcessIdentity]) -> bool {
        match self.try_end().await {
            Ok(Some(_)) => {}
            Ok(None) => return false,
            Err(error) => {
                tracing::warn!(%error, "the end of the terminal process could not be read");
                return false;
            }
        }
        for item in recorded {
            if procinfo::start_time(item.pid).ok() == Some(item.start_time) {
                return false;
            }
        }
        self.terminal_pids().await.is_empty()
    }

    /// Polls every 20 ms until `wait` passed or no process is left.
    async fn poll_until(&mut self, wait: Duration, recorded: &[ProcessIdentity]) {
        let deadline = tokio::time::Instant::now() + wait;
        loop {
            if self.none_left(recorded).await {
                return;
            }
            let now = tokio::time::Instant::now();
            if now >= deadline {
                return;
            }
            let left = deadline - now;
            tokio::time::sleep(left.min(Duration::from_millis(20))).await;
        }
    }
}

/// A signal that found no process is not an error: the process ended already.
fn report_kill(result: Result<(), rustix::io::Errno>, what: &str) {
    if let Err(error) = result
        && error != rustix::io::Errno::SRCH
    {
        tracing::warn!(%error, %what, "a signal of the stop sequence failed");
    }
}

/// The cause of a `pty-process` error, as an `io::Error`.
/// Opens a terminal pair. macOS sometimes fails the open of `/dev/ptmx` with
/// the code -6 (EREDRIVEOPEN), which is internal to its kernel and means
/// "open again": another terminal closed at the same moment. Measured here:
/// 19 of 150 runs of the 13 tests of card E3 failed that way. So this opens
/// again, a few times.
fn open_pair() -> Result<(pty_process::Pty, pty_process::Pts), pty_process::Error> {
    const OPEN_AGAIN: i32 = -6;
    let mut tries = 0;
    loop {
        match pty_process::open() {
            Err(pty_process::Error::Rustix(errno)) if errno.raw_os_error() == OPEN_AGAIN && tries < 16 => tries += 1,
            other => return other,
        }
    }
}

/// The text names the step, so a failure under load can be placed.
fn pty_error(step: &str, error: pty_process::Error) -> io::Error {
    io::Error::other(format!("{step}: {error:?}"))
}

/// How a finished process ended.
fn exit_status(status: std::process::ExitStatus) -> ExitStatus {
    if let Some(code) = status.code() {
        ExitStatus::Code(code)
    } else if let Some(signal) = status.signal() {
        ExitStatus::Signal(signal_name(signal))
    } else {
        ExitStatus::Unknown
    }
}

/// The name of a signal number. A name outside the list is `SIG` plus the
/// number.
fn signal_name(signal: i32) -> String {
    match signal {
        libc::SIGHUP => "SIGHUP".into(),
        libc::SIGINT => "SIGINT".into(),
        libc::SIGQUIT => "SIGQUIT".into(),
        libc::SIGABRT => "SIGABRT".into(),
        libc::SIGKILL => "SIGKILL".into(),
        libc::SIGSEGV => "SIGSEGV".into(),
        libc::SIGPIPE => "SIGPIPE".into(),
        libc::SIGTERM => "SIGTERM".into(),
        other => format!("SIG{other}"),
    }
}

#[cfg(test)]
mod tests {
    use super::{ExitStatus, exit_status, signal_name};
    use std::process::Command;

    /// Found by the checker of wave 3: a process that starts after step 0 of
    /// the stop sequence and ignores HUP and TERM was not recorded. When the
    /// shell ended, the terminal showed it no more, and it lived on.
    #[tokio::test(flavor = "multi_thread")]
    async fn e03_stop_ends_a_stubborn_process_that_started_after_the_first_step() {
        use super::{Pty, SpawnSpec};
        use crate::procinfo;
        use std::time::Duration;

        let dir = tempfile::tempdir().expect("temp dir");
        let (late, pid_file) = (dir.path().join("late.sh"), dir.path().join("pid"));
        std::fs::write(
            &late,
            format!("trap '' INT HUP TERM; echo $$ > '{}'; exec sleep 300\n", pid_file.display()),
        )
        .expect("write");
        // The shell answers the interrupt of step 1 with a new process.
        let script = format!("trap 'sh {} &' INT; echo ready; while :; do sleep 0.1; done", late.display());
        let spec = SpawnSpec {
            argv: vec!["/bin/sh".into(), "-c".into(), script],
            cwd: std::env::temp_dir(),
            env: vec![("PATH".into(), "/usr/bin:/bin:/usr/sbin:/sbin".into())],
            cols: 80,
            rows: 24,
        };
        let (mut reader, _writer, mut control) = Pty::spawn(&spec).expect("spawn").split();
        let mut seen = Vec::new();
        let mut buf = [0u8; 256];
        while !String::from_utf8_lossy(&seen).contains("ready") {
            let n = tokio::time::timeout(Duration::from_secs(30), reader.read(&mut buf))
                .await
                .expect("ready in time")
                .expect("read");
            assert!(n > 0, "the output ended before ready");
            seen.extend_from_slice(&buf[..n]);
        }
        tokio::time::timeout(Duration::from_secs(30), control.stop(Duration::from_millis(500)))
            .await
            .expect("stop")
            .expect("status");
        // Under a heavy load the stop can kill the late process before it
        // wrote its pid: then nothing lived on, which is what this test
        // checks. A pid file that comes later still names a process that
        // must be gone (lead, 12 Nov: this failed at a load average of 300).
        let mut written = None;
        for _ in 0..40 {
            if let Ok(text) = std::fs::read_to_string(&pid_file) {
                if text.ends_with('\n') {
                    written = Some(text);
                    break;
                }
            }
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
        let Some(text) = written else { return };
        let pid: u32 = text.trim().parse().expect("a pid");
        let mut gone = false;
        for _ in 0..100 {
            if procinfo::start_time(pid).is_err() {
                gone = true;
                break;
            }
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
        if !gone {
            let _ = Command::new("kill").args(["-9", &pid.to_string()]).status();
        }
        assert!(gone, "the process {pid} that started after step 0 lived on after the stop");
    }

    #[test]
    fn e03_signal_name_names_a_known_signal() {
        assert_eq!(signal_name(libc::SIGHUP), "SIGHUP");
        assert_eq!(signal_name(libc::SIGINT), "SIGINT");
        assert_eq!(signal_name(libc::SIGQUIT), "SIGQUIT");
        assert_eq!(signal_name(libc::SIGABRT), "SIGABRT");
        assert_eq!(signal_name(libc::SIGKILL), "SIGKILL");
        assert_eq!(signal_name(libc::SIGSEGV), "SIGSEGV");
        assert_eq!(signal_name(libc::SIGPIPE), "SIGPIPE");
        assert_eq!(signal_name(libc::SIGTERM), "SIGTERM");
    }

    #[test]
    fn e03_signal_name_names_an_unknown_signal_by_its_number() {
        // 64 is not in the list on either macOS or Linux.
        assert_eq!(signal_name(64), "SIG64");
    }

    #[test]
    fn e03_exit_status_maps_a_code_and_a_signal() {
        let code = Command::new("/bin/sh").args(["-c", "exit 7"]).status().expect("run");
        assert_eq!(exit_status(code), ExitStatus::Code(7));

        let signal = Command::new("/bin/sh").args(["-c", "kill -KILL $$"]).status().expect("run");
        assert_eq!(exit_status(signal), ExitStatus::Signal("SIGKILL".into()));
    }
}
