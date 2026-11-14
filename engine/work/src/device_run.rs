//! Card E416. `run_device_command` on a Local engine (CONTRACTS-4.md 14.5,
//! rules 2 to 9). Rule 1 (only an engine of the role `local`, only on its
//! local socket, never from the device `cli`) is the guard of card E419 in
//! `engine.rs`: this module only runs.
//!
//! The process is the login shell of the user (from the user database, as a
//! terminal finds it: CONTRACTS.md 8.2) with `-l`, `-c`, `<command>`; the
//! environment of the Local engine with `TERM=dumb`, `HOME` set to `home`
//! and no `ZDOTDIR` (so the shell reads the profiles of `home`, and a test
//! gives a temp folder); stdin `/dev/null`;
//! stdout and stderr one pipe; the leader of its own process group. The log
//! holds the length of the command, the exit and the time, never the
//! command or the output.

use std::os::fd::OwnedFd;
use std::os::unix::net::UnixStream;
use std::os::unix::process::ExitStatusExt;
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use pitwall_core::EngineError;
use pitwall_core::limits::{
    DEVICE_COMMAND_MAX_BYTES, DEVICE_CWD_MAX_BYTES, DEVICE_OUTPUT_MAX_BYTES, DEVICE_RUN_MAX_TIMEOUT, STOP_STEP_WAIT, TOOL_DRAIN,
};
use pitwall_protocol::pb;
use rustix::process::{Pid, Signal, kill_process_group};
use tokio::io::AsyncReadExt;

/// Runs one command (14.5 rules 2 to 9).
///
/// - `command`: 1 to `DEVICE_COMMAND_MAX_BYTES`, no NUL; else `INVALID_ARGUMENT`.
/// - `cwd`: at most `DEVICE_CWD_MAX_BYTES`, no NUL. Empty is `home`. Exactly
///   `~` is `home`, and `~/` followed by more is that path under `home`;
///   `~user` and every other form are taken as they are. Then it must be
///   absolute and an existing folder; else `INVALID_ARGUMENT`.
/// - `timeout_s`: 1 to `DEVICE_RUN_MAX_TIMEOUT`; else `INVALID_ARGUMENT`.
/// - Output: the first `DEVICE_OUTPUT_MAX_BYTES` bytes are kept, the rest is
///   read and dropped (`output_cut`); UTF-8 with bad bytes replaced.
/// - At `timeout_s`: `SIGTERM` to the group, `STOP_STEP_WAIT`, then
///   `SIGKILL` to the group; `timed_out` true. After the process ended, the
///   pipe is read for at most `TOOL_DRAIN` more.
/// - The result: `exit_code`, or `signal` (its name, for example `SIGKILL`),
///   `output`, `output_cut`, `timed_out`, `duration_ms`.
pub async fn run(command: &pb::RunDeviceCommand, home: &Path) -> Result<pb::DeviceRunResult, EngineError> {
    let text = command.command.as_str();
    check_command(text)?;
    let cwd = resolve_cwd(&command.cwd, home)?;
    let timeout = check_timeout(command.timeout_s)?;
    let shell = login_shell().await?;

    let started = Instant::now();
    let (reader, stdout, stderr) = output_pair()?;
    let mut child = tokio::process::Command::new(&shell)
        .arg("-l")
        .arg("-c")
        .arg(text)
        .current_dir(&cwd)
        .env_remove("ZDOTDIR")
        .env("TERM", "dumb")
        .env("HOME", home)
        .stdin(Stdio::null())
        .stdout(stdout)
        .stderr(stderr)
        // Its own group, so that a time limit stops what the command started.
        .process_group(0)
        .kill_on_drop(true)
        .spawn()
        .map_err(|error| EngineError::internal("the login shell of the user did not start", error))?;
    let pid = child.id();
    let group = pid.and_then(|pid| Pid::from_raw(pid as i32));
    // `kill_on_drop` reaches the shell only: if this future is dropped (the
    // local connection ends), the guard stops what the command started too.
    let mut guard = GroupGuard { group, armed: true };

    // The pipe is read while the command runs: a full pipe would stop it. The
    // reader keeps going after the limit and drops the bytes above it.
    let kept = Arc::new(Mutex::new(Output::default()));
    let reader_task = tokio::spawn(drain(reader, Arc::clone(&kept)));

    let mut timed_out = false;
    let status = match tokio::time::timeout(timeout, child.wait()).await {
        Ok(Ok(status)) => status,
        Ok(Err(error)) => return Err(EngineError::internal("the device command", error)),
        Err(_) => {
            timed_out = true;
            stop_group(group, Signal::TERM);
            tokio::time::sleep(STOP_STEP_WAIT).await;
            stop_group(group, Signal::KILL);
            child
                .wait()
                .await
                .map_err(|error| EngineError::internal("the device command", error))?
        }
    };
    // The leader was waited for: its id may be given again, so no signal now.
    guard.armed = false;

    // The process ended; a child that it left behind can still hold the pipe,
    // so the reader gets `TOOL_DRAIN` more and is then stopped.
    let quiet = async {
        while !reader_task.is_finished() {
            tokio::time::sleep(Duration::from_millis(5)).await;
        }
    };
    let _ = tokio::time::timeout(TOOL_DRAIN, quiet).await;
    reader_task.abort();

    let (output, output_cut) = match kept.lock() {
        Ok(output) => (String::from_utf8_lossy(&output.kept).into_owned(), output.cut),
        Err(_) => (String::new(), false),
    };
    let signal = status.signal().map_or_else(String::new, signal_name);
    let result = pb::DeviceRunResult {
        exit_code: status.code(),
        signal,
        output,
        output_cut,
        timed_out,
        duration_ms: started.elapsed().as_millis() as u64,
        error: String::new(),
    };
    tracing::info!(
        command_bytes = text.len(),
        exit_code = ?result.exit_code,
        signal = %result.signal,
        timed_out = result.timed_out,
        output_bytes = result.output.len(),
        duration_ms = result.duration_ms,
        "a device command ended"
    );
    Ok(result)
}

/// The bytes that the pipe gave, up to `DEVICE_OUTPUT_MAX_BYTES`, and whether
/// there were more. Shared with the reader task.
#[derive(Default)]
struct Output {
    kept: Vec<u8>,
    cut: bool,
}

/// Reads one pipe to its end, keeping the first `DEVICE_OUTPUT_MAX_BYTES`
/// bytes and dropping the rest.
async fn drain(mut pipe: tokio::net::UnixStream, kept: Arc<Mutex<Output>>) {
    let mut buf = [0u8; 8192];
    loop {
        match pipe.read(&mut buf).await {
            Ok(0) => break,
            Ok(n) => {
                let Ok(mut output) = kept.lock() else { break };
                let room = DEVICE_OUTPUT_MAX_BYTES.saturating_sub(output.kept.len());
                if n > room {
                    output.cut = true;
                }
                output.kept.extend_from_slice(&buf[..room.min(n)]);
            }
            Err(error) => {
                tracing::warn!(%error, "the output of a device command could not be read to its end");
                break;
            }
        }
    }
}

/// The command text: 1 to `DEVICE_COMMAND_MAX_BYTES` bytes, no NUL (14.5 rule 2).
fn check_command(command: &str) -> Result<(), EngineError> {
    if command.is_empty() {
        return Err(EngineError::invalid("The command is empty."));
    }
    if command.len() > DEVICE_COMMAND_MAX_BYTES {
        return Err(EngineError::invalid(format!(
            "The command is longer than {DEVICE_COMMAND_MAX_BYTES} bytes."
        )));
    }
    if command.contains('\0') {
        return Err(EngineError::invalid("The command holds a NUL."));
    }
    Ok(())
}

/// The folder of the command: the `~` step, then an absolute existing folder
/// (14.5 rule 3).
fn resolve_cwd(cwd: &str, home: &Path) -> Result<PathBuf, EngineError> {
    if cwd.len() > DEVICE_CWD_MAX_BYTES {
        return Err(EngineError::invalid(format!(
            "The folder is longer than {DEVICE_CWD_MAX_BYTES} bytes."
        )));
    }
    if cwd.contains('\0') {
        return Err(EngineError::invalid("The folder holds a NUL."));
    }
    let folder = if cwd.is_empty() || cwd == "~" {
        home.to_path_buf()
    } else if let Some(rest) = cwd.strip_prefix("~/") {
        home.join(rest)
    } else {
        PathBuf::from(cwd)
    };
    if !folder.is_absolute() {
        return Err(EngineError::invalid("The folder is not an absolute path."));
    }
    if !folder.is_dir() {
        return Err(EngineError::invalid("The folder does not exist."));
    }
    Ok(folder)
}

/// The time limit: 1 to `DEVICE_RUN_MAX_TIMEOUT` seconds (14.5 rule 4).
fn check_timeout(timeout_s: u32) -> Result<Duration, EngineError> {
    if timeout_s == 0 || u64::from(timeout_s) > DEVICE_RUN_MAX_TIMEOUT.as_secs() {
        return Err(EngineError::invalid(format!(
            "The time limit is not 1 to {} seconds.",
            DEVICE_RUN_MAX_TIMEOUT.as_secs()
        )));
    }
    Ok(Duration::from_secs(u64::from(timeout_s)))
}

/// The login shell of the user, from the user database, not from `$SHELL`
/// (14.5 rule 5, CONTRACTS.md 8.2). The lookup blocks, so it runs on a
/// blocking thread.
async fn login_shell() -> Result<PathBuf, EngineError> {
    tokio::task::spawn_blocking(login_shell_blocking)
        .await
        .map_err(|error| EngineError::internal("the user database lookup of the login shell", error))?
}

fn login_shell_blocking() -> Result<PathBuf, EngineError> {
    let uid = rustix::process::getuid().as_raw().to_string();
    // macOS keeps the user database in Directory Services; `id -P` prints the
    // passwd entry, as `getent passwd` does on Linux.
    let lookup = if cfg!(target_os = "macos") {
        std::process::Command::new("id").arg("-P").arg(&uid).output()
    } else {
        std::process::Command::new("getent").arg("passwd").arg(&uid).output()
    }
    .map_err(|error| EngineError::internal("the user database lookup of the login shell", error))?;
    if !lookup.status.success() {
        return Err(EngineError::internal(
            "the user database lookup of the login shell",
            format!("the lookup ended with {}", lookup.status),
        ));
    }
    let entry = String::from_utf8_lossy(&lookup.stdout);
    let shell = entry.trim().rsplit(':').next().unwrap_or_default();
    if shell.is_empty() {
        return Err(EngineError::internal(
            "the user database lookup of the login shell",
            "the entry has no shell field",
        ));
    }
    Ok(PathBuf::from(shell))
}

/// One pipe for stdout and stderr: a socket pair whose write end goes to both
/// so that the output keeps its order (14.5 rules 5 and 8).
fn output_pair() -> Result<(tokio::net::UnixStream, Stdio, Stdio), EngineError> {
    let (reader, writer) = UnixStream::pair().map_err(|error| EngineError::internal("the pipe of the device command", error))?;
    reader
        .set_nonblocking(true)
        .map_err(|error| EngineError::internal("the pipe of the device command", error))?;
    let reader =
        tokio::net::UnixStream::from_std(reader).map_err(|error| EngineError::internal("the pipe of the device command", error))?;
    let writer = OwnedFd::from(writer);
    let error_end = writer
        .try_clone()
        .map_err(|error| EngineError::internal("the pipe of the device command", error))?;
    Ok((reader, Stdio::from(writer), Stdio::from(error_end)))
}

/// A signal to the process group of the command, so that the shell and every
/// child it started are reached (14.5 rule 7).
fn stop_group(group: Option<Pid>, signal: Signal) {
    if let Some(group) = group
        && let Err(error) = kill_process_group(group, signal)
    {
        tracing::warn!(%error, ?signal, "the group of a device command could not be signalled");
    }
}

/// Sends `SIGKILL` to the group of the command when it is dropped armed:
/// the run was cancelled before its leader was waited for.
struct GroupGuard {
    group: Option<Pid>,
    armed: bool,
}

impl Drop for GroupGuard {
    fn drop(&mut self) {
        if self.armed {
            stop_group(self.group, Signal::KILL);
        }
    }
}

/// The name of a signal, for example `SIGKILL`.
fn signal_name(raw: i32) -> String {
    match Signal::from_named_raw(raw) {
        Some(signal) => {
            let debug = format!("{signal:?}");
            let name = debug.trim_matches('"').strip_prefix("Signal::").unwrap_or(debug.as_str());
            format!("SIG{name}")
        }
        None => format!("SIG{raw}"),
    }
}

#[cfg(test)]
mod tests {
    use std::path::PathBuf;
    use std::time::{Duration, Instant};

    use pitwall_core::limits::DEVICE_OUTPUT_MAX_BYTES;
    use pitwall_protocol::pb;

    use super::run;

    /// A temp home, the path that the command sees (on macOS `/var` is
    /// `/private/var`).
    fn home() -> (tempfile::TempDir, PathBuf) {
        let dir = tempfile::tempdir().expect("temp dir");
        let real = dir.path().canonicalize().expect("canonical home");
        (dir, real)
    }

    fn request(command: &str, timeout_s: u32) -> pb::RunDeviceCommand {
        pb::RunDeviceCommand {
            command: command.to_string(),
            cwd: String::new(),
            timeout_s,
        }
    }

    #[tokio::test]
    async fn e416_bad_utf8_in_the_output_is_replaced() {
        let (_dir, home) = home();
        let result = tokio::time::timeout(Duration::from_secs(30), run(&request("printf '\\377\\376'", 10), &home))
            .await
            .expect("the run ended in time")
            .expect("the run is accepted");
        assert_eq!(result.exit_code, Some(0), "{result:?}");
        assert!(result.output.contains('\u{FFFD}'), "{:?}", result.output);
        assert!(std::str::from_utf8(result.output.as_bytes()).is_ok());
    }

    /// F1E (finding 15): a run whose future is dropped stops the whole
    /// group. The old run killed only the shell, and `sleep` kept running.
    #[tokio::test]
    async fn e416_cancelled_run_stops_the_group() {
        let (_dir, home) = home();
        let pid_file = home.join("pid");
        let command = "sleep 30 & echo $! > \"$HOME/pid.tmp\"; mv \"$HOME/pid.tmp\" \"$HOME/pid\"; wait";
        let asked = request(command, 60);
        let cut = tokio::time::timeout(Duration::from_secs(3), async {
            let running = run(&asked, &home);
            tokio::pin!(running);
            loop {
                tokio::select! {
                    _ = &mut running => panic!("the run ended on its own"),
                    _ = tokio::time::sleep(Duration::from_millis(20)) => {
                        if pid_file.exists() {
                            return;
                        }
                    }
                }
            }
        })
        .await;
        assert!(cut.is_ok(), "the command wrote its pid");
        let pid: i32 = std::fs::read_to_string(&pid_file)
            .expect("the pid file")
            .trim()
            .parse()
            .expect("a pid");
        let pid = rustix::process::Pid::from_raw(pid).expect("a pid above 0");
        let deadline = Instant::now() + Duration::from_secs(3);
        while rustix::process::test_kill_process(pid).is_ok() {
            assert!(Instant::now() < deadline, "the child of the cancelled run still runs");
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
    }

    #[tokio::test]
    async fn e416_output_cut_still_gives_the_exit_code() {
        let (_dir, home) = home();
        let print = format!("head -c {} /dev/zero | tr '\\0' a; exit 3", DEVICE_OUTPUT_MAX_BYTES + 64);
        let started = Instant::now();
        let result = tokio::time::timeout(Duration::from_secs(30), run(&request(&print, 20), &home))
            .await
            .expect("the run ended in time")
            .expect("the run is accepted");
        assert_eq!(result.exit_code, Some(3), "{result:?}");
        assert!(!result.timed_out);
        assert!(result.output_cut);
        assert_eq!(result.output.len(), DEVICE_OUTPUT_MAX_BYTES);
        assert!(started.elapsed() < Duration::from_secs(20));
    }
}
