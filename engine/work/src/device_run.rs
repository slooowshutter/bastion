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

use std::path::Path;

use pitwall_core::{EngineError, not_built};
use pitwall_protocol::pb;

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
///   `SIGKILL`; `timed_out` true. After the process ended, the pipe is read
///   for at most `TOOL_DRAIN` more.
/// - The result: `exit_code`, or `signal` (its name, for example `SIGKILL`),
///   `output`, `output_cut`, `timed_out`, `duration_ms`.
pub async fn run(command: &pb::RunDeviceCommand, home: &Path) -> Result<pb::DeviceRunResult, EngineError> {
    let _ = (command, home);
    not_built("E416")
}
