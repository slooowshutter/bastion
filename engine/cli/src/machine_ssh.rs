//! Card E801a. The SSH runner of `pitwall machine` (CONTRACTS-8.md 4.1,
//! 4.2): the rule of an SSH name and of a root, the test options, the ssh
//! and scp lines, the assignments before the script and their quoting, the
//! waits and the cap on what the script prints.
//!
//! The tool runs `/usr/bin/ssh` and `/usr/bin/scp` with argument lists and
//! never a shell on the client; the remote command is the fixed text
//! `/bin/sh -s`, and the standard input is the assignments, then the script
//! (`SCRIPT`). No string of the machine goes into a shell string (4.1 rule
//! 5): what it prints comes back as lines that `machine.rs` checks.

use std::ffi::OsString;
use std::path::PathBuf;
use std::time::Duration;

use pitwall_protocol::not_built;

/// The script of 4.3, the one fixed text that the tool runs on a machine.
pub const SCRIPT: &str = include_str!("../../../deploy/machine.sh");

/// The LaunchAgent template of the engine (5.3): the probe reads `PW_PATH`
/// from it (4.2), and the renderer of `machine_install.rs` fills it.
pub const ENGINE_PLIST: &str = include_str!("../../../deploy/launchagent.plist.template");

/// The remote command, always (4.1 rule 3).
pub const REMOTE_COMMAND: &str = "/bin/sh -s";

/// The text of a name that breaks rule 1, as `pitwall: not an SSH name`
/// on standard error with status 2.
pub const NOT_SSH_NAME: &str = "not an SSH name";

/// What `pitwall machine` was given on its command line: the SSH name and
/// the test options of 4.1 rule 7 (`root` is the global `--root` of the
/// tool: for `machine` it names the root on the machine).
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct MachineArgs {
    pub ssh_name: String,
    pub root: Option<PathBuf>,
    pub port: Option<u16>,
    pub label_suffix: Option<String>,
    /// `-F <file>` for ssh and scp (the Lima VM of 6.2).
    pub ssh_config: Option<PathBuf>,
}

/// A machine and how to reach it, once the rules of 4.1 passed.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Target {
    pub ssh_name: String,
    /// The root on the machine: `/opt/pitwall`, or the test root.
    pub root: String,
    /// `PORT_STABLE`, or the test port.
    pub port: u16,
    /// The test label suffix, or empty.
    pub suffix: String,
    /// The test options were given (`PW_TEST`).
    pub test: bool,
    /// The text of the root starts with `/tmp/` or `/private/tmp/`
    /// (`PW_IN_ROOT`).
    pub in_root: bool,
    pub ssh_config: Option<PathBuf>,
}

/// The modes of the script (`PW_MODE`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Mode {
    Probe,
    Root,
    Install,
    Token,
    Remove,
}

impl Mode {
    /// The text of `PW_MODE`: `probe`, `root`, `install`, `token`, `remove`.
    pub fn as_str(self) -> &'static str {
        match self {
            Mode::Probe => "probe",
            Mode::Root => "root",
            Mode::Install => "install",
            Mode::Token => "token",
            Mode::Remove => "remove",
        }
    }
}

/// The values of 4.2 that depend on the run, not on the target.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Values {
    /// `PW_PATH`: the PATH of the engine job of the service template of the
    /// OS, with `@HOME@` in it (`job_path`).
    pub job_path: String,
    /// `PW_BUILD`: the build of the tool. Empty but for `install`.
    pub build: String,
    /// `PW_NOW`: `--now`.
    pub now: bool,
    /// `PW_NAME`: the device name of `token`, checked by the name rule.
    /// Empty but for `token`.
    pub name: String,
}

/// The programs that the tool runs (4.1 rule 2). `Default` is the fixed
/// pair `/usr/bin/ssh` and `/usr/bin/scp`; a test gives scripts that record.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Programs {
    pub ssh: PathBuf,
    pub scp: PathBuf,
}

impl Default for Programs {
    fn default() -> Programs {
        Programs {
            ssh: PathBuf::from("/usr/bin/ssh"),
            scp: PathBuf::from("/usr/bin/scp"),
        }
    }
}

/// What one run of the script gave.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct ScriptRun {
    /// The exit status of ssh. `None`: killed by a signal.
    pub status: Option<i32>,
    /// What it printed on standard output, at most
    /// `MACHINE_OUTPUT_MAX_BYTES`, split at `\n` (a last line with no `\n`
    /// is a line; bytes that are not UTF-8 become U+FFFD).
    pub lines: Vec<String>,
    /// More than `MACHINE_OUTPUT_MAX_BYTES` came: the rest was not read.
    pub cut: bool,
}

/// Why the tool stops before or during a run.
#[derive(Debug)]
pub enum MachineError {
    /// Rule 1. The text is `NOT_SSH_NAME`.
    NotSshName,
    /// Rules 7 and 8: the test options or the root. The text says which.
    Options(String),
    /// 4.2: a value with a line end or a NUL. The name of the assignment.
    LineEnd(&'static str),
    /// Rule 6: the run went past its wait and was killed. What ran.
    Timeout(&'static str, Duration),
    /// A program could not be started, or its pipes failed.
    Io { what: &'static str, source: std::io::Error },
}

impl std::fmt::Display for MachineError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            MachineError::NotSshName => f.write_str(NOT_SSH_NAME),
            MachineError::Options(text) => f.write_str(text),
            MachineError::LineEnd(name) => write!(f, "the value of {name} holds a line end or a NUL"),
            MachineError::Timeout(what, wait) => write!(f, "{what} took longer than {} seconds", wait.as_secs()),
            MachineError::Io { what, source } => write!(f, "{what}: {source}"),
        }
    }
}

impl std::error::Error for MachineError {
    fn source(&self) -> Option<&(dyn std::error::Error + 'static)> {
        match self {
            MachineError::Io { source, .. } => Some(source),
            _ => None,
        }
    }
}

/// Rule 1: 1 to `SSH_NAME_MAX` characters of `[A-Za-z0-9._@-]`, not
/// starting with `-`. Else `MachineError::NotSshName`.
pub fn check_ssh_name(name: &str) -> Result<(), MachineError> {
    let _ = name;
    not_built("E801a")
}

/// Rule 8: every root matches `^/[A-Za-z0-9._/-]+$`. Else
/// `MachineError::Options` naming the root.
pub fn check_root(root: &str) -> Result<(), MachineError> {
    let _ = root;
    not_built("E801a")
}

/// The target of `args` by rules 1, 7 and 8: the SSH name checked; the test
/// options given together (`root`, `port` and `label_suffix` all, with or
/// without `ssh_config`) or not at all (`ssh_config` alone is a test option
/// too, and alone it is refused); with them, `root` absolute and not
/// `/opt/pitwall`, `port` not `PORT_STABLE`, `label_suffix` 1 to 16
/// characters of `[a-z0-9]`, `test` true; without them, root `/opt/pitwall`,
/// port `PORT_STABLE`, no suffix. `in_root` by the text of the root. Each
/// refusal is `MachineError::Options` with a text that names the option.
pub fn target(args: &MachineArgs) -> Result<Target, MachineError> {
    let _ = args;
    not_built("E801a")
}

/// A value in single quotes, each `'` written `'\''` (4.2).
pub fn quote(value: &str) -> String {
    let _ = value;
    not_built("E801a")
}

/// The PATH of the engine job of a service template: the text of the
/// `<string>` after `<key>PATH</key>` of a plist, or after
/// `Environment=PATH=` of a unit. `None` when there is none.
pub fn job_path(template: &str) -> Option<String> {
    let _ = template;
    not_built("E801a")
}

/// The assignments of 4.2, one line each, in the order of 4.2 (`PW_MODE`,
/// `PW_ROOT`, `PW_PORT`, `PW_SUFFIX`, `PW_TEST`, `PW_IN_ROOT`, `PW_PATH`,
/// `PW_BUILD`, `PW_NOW`, `PW_NAME`, `PW_TURN_TRIES`, `PW_TURN_STEP`,
/// `PW_JOB_TRIES`, `PW_ENGINE_TRIES`, `PW_KEEPER_PAUSE`), each value
/// `quote`d, each line ending with `\n`. The numbers come from the limits:
/// `MACHINE_TURN_WAIT / MACHINE_TURN_STEP`, `MACHINE_TURN_STEP` in seconds,
/// `MACHINE_JOB_WAIT` and `MACHINE_ENGINE_WAIT` in tenths of a second,
/// `KEEPER_RETRY` + 1 second. A value with `\n`, `\r` or a NUL is
/// `MachineError::LineEnd` with its name, and nothing is written.
pub fn assignments(mode: Mode, target: &Target, values: &Values) -> Result<String, MachineError> {
    let _ = (mode, target, values);
    not_built("E801a")
}

/// The arguments after the program for one run of the script (rule 3):
/// `-o BatchMode=yes -o ConnectTimeout=<MACHINE_CONNECT_TIMEOUT in seconds>
/// -o ServerAliveInterval=10 -T [-F <ssh config>] -- <ssh name> /bin/sh -s`.
pub fn ssh_args(target: &Target) -> Vec<OsString> {
    let _ = target;
    not_built("E801a")
}

/// The arguments after `scp` for a copy of `files` into the folder
/// `remote_folder` of the machine: the same `-o` options as `ssh_args`,
/// `-q`, `[-F <ssh config>]`, `--`, the files, `<ssh name>:<remote_folder>/`.
pub fn scp_args(target: &Target, files: &[PathBuf], remote_folder: &str) -> Vec<OsString> {
    let _ = (target, files, remote_folder);
    not_built("E801a")
}

/// Runs `programs.ssh` with `ssh_args(target)`, writes `input` (the
/// assignments and the script) to its standard input and closes it, and
/// reads its standard output up to `MACHINE_OUTPUT_MAX_BYTES` (`cut` when
/// more came; the process is then killed). Its standard error goes to the
/// standard error of the tool. Past `wait` the process is killed and the
/// answer is `MachineError::Timeout`. No shell runs on the client.
pub async fn run_script(programs: &Programs, target: &Target, input: &[u8], wait: Duration) -> Result<ScriptRun, MachineError> {
    let _ = (programs, target, input, wait);
    not_built("E801a")
}

/// Runs `programs.scp` with `scp_args`. Past `wait` the process is killed
/// (`MachineError::Timeout`). The exit status of scp: `Ok(true)` for 0.
pub async fn copy(
    programs: &Programs,
    target: &Target,
    files: &[PathBuf],
    remote_folder: &str,
    wait: Duration,
) -> Result<bool, MachineError> {
    let _ = (programs, target, files, remote_folder, wait);
    not_built("E801a")
}
