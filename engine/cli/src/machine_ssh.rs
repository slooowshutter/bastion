//! Card E801a. The SSH runner of `bastion machine` (CONTRACTS-8.md 4.1,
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
use std::io;
use std::path::{Component, Path, PathBuf};
use std::process::Stdio;
use std::time::Duration;

use bastion_core::limits::{
    KEEPER_RETRY, LABEL_SUFFIX_MAX, MACHINE_CONNECT_TIMEOUT, MACHINE_ENGINE_WAIT, MACHINE_JOB_WAIT, MACHINE_OUTPUT_MAX_BYTES,
    MACHINE_TURN_STEP, MACHINE_TURN_WAIT, PORT_STABLE, SSH_NAME_MAX,
};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::process::{Child, ChildStdin, ChildStdout, Command};

/// The script of 4.3, the one fixed text that the tool runs on a machine.
pub const SCRIPT: &str = include_str!("../../../deploy/machine.sh");

/// The LaunchAgent template of the engine (5.3): the probe reads `PW_PATH`
/// from it (4.2), and the renderer of `machine_install.rs` fills it.
pub const ENGINE_PLIST: &str = include_str!("../../../deploy/launchagent.plist.template");

/// The remote command, always (4.1 rule 3).
pub const REMOTE_COMMAND: &str = "/bin/sh -s";

/// The text of a name that breaks rule 1, as `bastion: not an SSH name`
/// on standard error with status 2.
pub const NOT_SSH_NAME: &str = "not an SSH name";

/// The root of the stable engine on a machine (4.1 rule 7).
const STABLE_ROOT: &str = "/opt/bastion";

// The numbers of 4.2, computed from the limits when the tool is built.
const TURN_TRIES: u64 = MACHINE_TURN_WAIT.as_secs() / MACHINE_TURN_STEP.as_secs();
const JOB_TRIES: u128 = MACHINE_JOB_WAIT.as_millis() / 100;
const ENGINE_TRIES: u128 = MACHINE_ENGINE_WAIT.as_millis() / 100;
const KEEPER_PAUSE: u64 = KEEPER_RETRY.as_secs() + 1;

/// What `bastion machine` was given on its command line: the SSH name and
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
    /// The root on the machine: `/opt/bastion`, or the test root.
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
    /// Back to the engine that the last update replaced (CONTRACTS-8.md 5.6).
    Back,
    /// Part 24: the programs staged in `state/tmp/install` take the place of
    /// the engine's, on the machine that runs the script (CONTRACTS-24.md 4.3).
    Update,
}

impl Mode {
    /// The text of `PW_MODE`: `probe`, `root`, `install`, `token`, `remove`,
    /// `back`, `update`.
    pub fn as_str(self) -> &'static str {
        match self {
            Mode::Probe => "probe",
            Mode::Root => "root",
            Mode::Install => "install",
            Mode::Token => "token",
            Mode::Remove => "remove",
            Mode::Back => "back",
            Mode::Update => "update",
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
    let allowed = |byte: u8| byte.is_ascii_alphanumeric() || matches!(byte, b'.' | b'_' | b'@' | b'-');
    // Every allowed character is one byte, so the length in bytes is the
    // length in characters of a name that passes.
    if !name.is_empty() && name.len() <= SSH_NAME_MAX && !name.starts_with('-') && name.bytes().all(allowed) {
        Ok(())
    } else {
        Err(MachineError::NotSshName)
    }
}

/// Rule 8: every root matches `^/[A-Za-z0-9._/-]+$`. Else
/// `MachineError::Options` naming the root.
pub fn check_root(root: &str) -> Result<(), MachineError> {
    let allowed = |byte: u8| byte.is_ascii_alphanumeric() || matches!(byte, b'.' | b'_' | b'/' | b'-');
    match root.strip_prefix('/') {
        Some(rest) if !rest.is_empty() && rest.bytes().all(allowed) => Ok(()),
        _ => Err(MachineError::Options(format!(
            "the root {root:?} is not a / followed by only A-Z, a-z, 0-9, '.', '_', '/' and '-'"
        ))),
    }
}

/// The target of `args` by rules 1, 7 and 8: the SSH name checked; the test
/// options given together (`root`, `port` and `label_suffix` all, with or
/// without `ssh_config`) or not at all (`ssh_config` alone is a test option
/// too, and alone it is refused); with them, `root` absolute and not
/// `/opt/bastion`, `port` not `PORT_STABLE`, `label_suffix` 1 to 16
/// characters of `[a-z0-9]`, `test` true; without them, root `/opt/bastion`,
/// port `PORT_STABLE`, no suffix. `in_root` by the text of the root. Each
/// refusal is `MachineError::Options` with a text that names the option.
pub fn target(args: &MachineArgs) -> Result<Target, MachineError> {
    check_ssh_name(&args.ssh_name)?;
    let (root, port, suffix) = match (&args.root, args.port, &args.label_suffix) {
        (None, None, None) if args.ssh_config.is_none() => {
            return Ok(Target {
                ssh_name: args.ssh_name.clone(),
                root: STABLE_ROOT.into(),
                port: PORT_STABLE,
                suffix: String::new(),
                test: false,
                in_root: false,
                ssh_config: None,
            });
        }
        (Some(root), Some(port), Some(suffix)) => (root, port, suffix),
        _ => {
            return Err(MachineError::Options(
                "the test options --root, --port and --label-suffix go together, and --ssh-config needs them".into(),
            ));
        }
    };
    let Some(root) = root.to_str() else {
        return Err(MachineError::Options(format!("the root {root:?} is not UTF-8")));
    };
    check_root(root)?;
    // A `..` can name any folder, the stable root too; the text of the root is
    // all that the tool sees of it.
    if Path::new(root).components().any(|part| part == Component::ParentDir) {
        return Err(MachineError::Options(format!("the root {root:?} holds a '..'")));
    }
    if is_stable_root(root) {
        return Err(MachineError::Options(format!(
            "--root cannot be {STABLE_ROOT}, the root of the stable engine"
        )));
    }
    if port == PORT_STABLE {
        return Err(MachineError::Options(format!(
            "--port cannot be {PORT_STABLE}, the port of the stable engine"
        )));
    }
    let suffix_ok =
        (1..=LABEL_SUFFIX_MAX).contains(&suffix.len()) && suffix.bytes().all(|byte| byte.is_ascii_lowercase() || byte.is_ascii_digit());
    if !suffix_ok {
        return Err(MachineError::Options(format!(
            "--label-suffix is 1 to {LABEL_SUFFIX_MAX} characters of a-z and 0-9"
        )));
    }
    Ok(Target {
        ssh_name: args.ssh_name.clone(),
        root: root.to_string(),
        port,
        suffix: suffix.clone(),
        test: true,
        in_root: root.starts_with("/tmp/") || root.starts_with("/private/tmp/"),
        ssh_config: args.ssh_config.clone(),
    })
}

/// A value in single quotes, each `'` written `'\''` (4.2).
pub fn quote(value: &str) -> String {
    format!("'{}'", value.replace('\'', r"'\''"))
}

/// The PATH of the engine job of a service template: the text of the
/// `<string>` after `<key>PATH</key>` of a plist, or after
/// `Environment=PATH=` of a unit. `None` when there is none.
pub fn job_path(template: &str) -> Option<String> {
    if let Some((_, after)) = template.split_once("<key>PATH</key>") {
        let value = after.trim_start().strip_prefix("<string>")?;
        let (path, _) = value.split_once("</string>")?;
        return Some(path.to_string());
    }
    template
        .lines()
        .find_map(|line| line.trim().strip_prefix("Environment=PATH="))
        .map(str::to_string)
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
    let flag = |on: bool| if on { "1" } else { "0" };
    let port = target.port.to_string();
    let (turn_tries, turn_step) = (TURN_TRIES.to_string(), MACHINE_TURN_STEP.as_secs().to_string());
    let (job_tries, engine_tries, keeper_pause) = (JOB_TRIES.to_string(), ENGINE_TRIES.to_string(), KEEPER_PAUSE.to_string());
    let lines: [(&'static str, &str); 15] = [
        ("PW_MODE", mode.as_str()),
        ("PW_ROOT", &target.root),
        ("PW_PORT", &port),
        ("PW_SUFFIX", &target.suffix),
        ("PW_TEST", flag(target.test)),
        ("PW_IN_ROOT", flag(target.in_root)),
        ("PW_PATH", &values.job_path),
        ("PW_BUILD", &values.build),
        ("PW_NOW", flag(values.now)),
        ("PW_NAME", &values.name),
        ("PW_TURN_TRIES", &turn_tries),
        ("PW_TURN_STEP", &turn_step),
        ("PW_JOB_TRIES", &job_tries),
        ("PW_ENGINE_TRIES", &engine_tries),
        ("PW_KEEPER_PAUSE", &keeper_pause),
    ];
    // Checked before anything is written: a line end would start an
    // assignment or a command of its own.
    if let Some((name, _)) = lines.iter().find(|(_, value)| value.contains(['\n', '\r', '\0'])) {
        return Err(MachineError::LineEnd(name));
    }
    let mut text = String::new();
    for (name, value) in lines {
        text.push_str(name);
        text.push('=');
        text.push_str(&quote(value));
        text.push('\n');
    }
    Ok(text)
}

/// The arguments after the program for one run of the script (rule 3):
/// `-o BatchMode=yes -o ConnectTimeout=<MACHINE_CONNECT_TIMEOUT in seconds>
/// -o ServerAliveInterval=10 -T [-F <ssh config>] -- <ssh name> /bin/sh -s`.
pub fn ssh_args(target: &Target) -> Vec<OsString> {
    let mut args = leading(target, "-T");
    args.push(target.ssh_name.clone().into());
    args.push(REMOTE_COMMAND.into());
    args
}

/// The arguments after `scp` for a copy of `files` into the folder
/// `remote_folder` of the machine: the same `-o` options as `ssh_args`,
/// `-q`, `[-F <ssh config>]`, `--`, the files, `<ssh name>:<remote_folder>/`.
pub fn scp_args(target: &Target, files: &[PathBuf], remote_folder: &str) -> Vec<OsString> {
    let mut args = leading(target, "-q");
    // scp reads a `:` before the first `/` as `host:path`: a relative file
    // starts with `./`, so it is always read as a local file.
    args.extend(files.iter().map(|file| {
        if file.is_relative() {
            Path::new(".").join(file).into_os_string()
        } else {
            file.clone().into_os_string()
        }
    }));
    args.push(format!("{}:{remote_folder}/", target.ssh_name).into());
    args
}

/// Runs `programs.ssh` with `ssh_args(target)`, writes `input` (the
/// assignments and the script) to its standard input and closes it, and
/// reads its standard output up to `MACHINE_OUTPUT_MAX_BYTES` (`cut` when
/// more came; the process is then killed). Its standard error goes to the
/// standard error of the tool. Past `wait` the process is killed and the
/// answer is `MachineError::Timeout`. No shell runs on the client.
pub async fn run_script(programs: &Programs, target: &Target, input: &[u8], wait: Duration) -> Result<ScriptRun, MachineError> {
    let mut child = Command::new(&programs.ssh)
        .args(ssh_args(target))
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::inherit())
        .kill_on_drop(true)
        .spawn()
        .map_err(|source| MachineError::Io { what: "start ssh", source })?;
    let pipes = (child.stdin.take(), child.stdout.take());
    match tokio::time::timeout(wait, talk(&mut child, pipes, input)).await {
        Ok(Ok(run)) => Ok(run),
        Ok(Err(error)) => {
            stop(&mut child, "ssh").await;
            Err(error)
        }
        Err(_) => {
            stop(&mut child, "ssh").await;
            Err(MachineError::Timeout("ssh", wait))
        }
    }
}

/// Part 24 (CONTRACTS-24.md 4.3): the script on this machine, `/bin/sh -s`
/// with no ssh, for `bastion update` on the host itself. As `run_script`
/// otherwise: past `wait` the shell is killed (`MachineError::Timeout`).
pub async fn run_here(input: &[u8], wait: Duration) -> Result<ScriptRun, MachineError> {
    let mut child = Command::new("/bin/sh")
        .arg("-s")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::inherit())
        .kill_on_drop(true)
        .spawn()
        .map_err(|source| MachineError::Io {
            what: "start /bin/sh",
            source,
        })?;
    let pipes = (child.stdin.take(), child.stdout.take());
    match tokio::time::timeout(wait, talk(&mut child, pipes, input)).await {
        Ok(Ok(run)) => Ok(run),
        Ok(Err(error)) => {
            stop(&mut child, "/bin/sh").await;
            Err(error)
        }
        Err(_) => {
            stop(&mut child, "/bin/sh").await;
            Err(MachineError::Timeout("/bin/sh", wait))
        }
    }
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
    // The remote folder is read by the machine: it holds only what a root may.
    check_root(remote_folder)?;
    let mut child = Command::new(&programs.scp)
        .args(scp_args(target, files, remote_folder))
        .stdin(Stdio::null())
        // The standard output of the tool holds its JSON lines only (4.5).
        .stdout(io::stderr())
        .stderr(Stdio::inherit())
        // The leader of its own group: scp runs ssh, and a stop reaches it.
        .process_group(0)
        .kill_on_drop(true)
        .spawn()
        .map_err(|source| MachineError::Io { what: "start scp", source })?;
    match tokio::time::timeout(wait, child.wait()).await {
        Ok(Ok(status)) => Ok(status.success()),
        Ok(Err(source)) => {
            stop_group(&mut child, "scp").await;
            Err(MachineError::Io {
                what: "wait for scp",
                source,
            })
        }
        Err(_) => {
            stop_group(&mut child, "scp").await;
            Err(MachineError::Timeout("scp", wait))
        }
    }
}

/// The options of ssh and scp (rule 3), `flag` (`-T` or `-q`), `-F` with an
/// ssh config, and `--`: what follows is never read as an option.
fn leading(target: &Target, flag: &str) -> Vec<OsString> {
    let mut args: Vec<OsString> = vec![
        "-o".into(),
        "BatchMode=yes".into(),
        "-o".into(),
        format!("ConnectTimeout={}", MACHINE_CONNECT_TIMEOUT.as_secs()).into(),
        "-o".into(),
        "ServerAliveInterval=10".into(),
        flag.into(),
    ];
    if let Some(config) = &target.ssh_config {
        args.push("-F".into());
        args.push(config.clone().into_os_string());
    }
    args.push("--".into());
    args
}

/// Writes the input and reads the output at the same time: a program that
/// prints before it reads would else stop on a full pipe. Past the cap the
/// program is killed at once, and the rest is never read.
async fn talk(child: &mut Child, pipes: (Option<ChildStdin>, Option<ChildStdout>), input: &[u8]) -> Result<ScriptRun, MachineError> {
    let (Some(mut stdin), Some(stdout)) = pipes else {
        return Err(MachineError::Io {
            what: "open the pipes of ssh",
            source: io::Error::from(io::ErrorKind::BrokenPipe),
        });
    };
    let write = async move {
        let written = stdin.write_all(input).await;
        // The end of the input is the end of the script for `/bin/sh -s`.
        drop(stdin);
        written
    };
    let read = async {
        let read = read_capped(stdout).await;
        if let Ok((_, true)) = read
            && let Err(error) = child.start_kill()
        {
            tracing::warn!(%error, "could not stop ssh after the cap on its output");
        }
        read
    };
    let (written, read) = tokio::join!(write, read);
    let (bytes, cut) = read.map_err(|source| MachineError::Io {
        what: "read the output of ssh",
        source,
    })?;
    match written {
        Ok(()) => {}
        // ssh ended, or was stopped, before it read all of its input: its
        // status says why.
        Err(error) if error.kind() == io::ErrorKind::BrokenPipe => {
            tracing::debug!(%error, "ssh did not read all of its input");
        }
        Err(source) => {
            return Err(MachineError::Io {
                what: "write the input of ssh",
                source,
            });
        }
    }
    let status = child.wait().await.map_err(|source| MachineError::Io {
        what: "wait for ssh",
        source,
    })?;
    Ok(ScriptRun {
        status: status.code(),
        lines: lines_of(&bytes),
        cut,
    })
}

/// At most `MACHINE_OUTPUT_MAX_BYTES` of the output, and whether more came:
/// one byte past the cap is read to know it, never kept.
async fn read_capped(stdout: ChildStdout) -> io::Result<(Vec<u8>, bool)> {
    let mut bytes = Vec::new();
    stdout.take(MACHINE_OUTPUT_MAX_BYTES as u64 + 1).read_to_end(&mut bytes).await?;
    let cut = bytes.len() > MACHINE_OUTPUT_MAX_BYTES;
    bytes.truncate(MACHINE_OUTPUT_MAX_BYTES);
    Ok((bytes, cut))
}

/// The lines of an output: split at `\n`, a last line with no `\n` counts.
fn lines_of(bytes: &[u8]) -> Vec<String> {
    String::from_utf8_lossy(bytes).split_terminator('\n').map(str::to_string).collect()
}

/// The stable root by another spelling: a Mac volume ignores case, and
/// `/opt` is also `/System/Volumes/Data/opt` there (a firmlink). The root
/// is ASCII by rule 8, and `..` is refused before.
fn is_stable_root(root: &str) -> bool {
    let folded = PathBuf::from(root.to_ascii_lowercase());
    match folded.strip_prefix("/system/volumes/data") {
        Ok(rest) => Path::new("/").join(rest) == Path::new(STABLE_ROOT),
        Err(_) => folded == Path::new(STABLE_ROOT),
    }
}

/// Kills the group of a program that leads its own group, then the program
/// itself, and reaps it. The group goes first: while the leader is not
/// reaped, its number names no other group.
async fn stop_group(child: &mut Child, what: &'static str) {
    let group = child
        .id()
        .and_then(|id| i32::try_from(id).ok())
        .and_then(rustix::process::Pid::from_raw);
    if let Some(group) = group {
        match rustix::process::kill_process_group(group, rustix::process::Signal::KILL) {
            Ok(()) | Err(rustix::io::Errno::SRCH) => {}
            Err(error) => tracing::warn!(%error, "could not stop the group of {what}"),
        }
    }
    stop(child, what).await;
}

/// Kills a program and reaps it: no process outlives its run.
async fn stop(child: &mut Child, what: &'static str) {
    if let Err(error) = child.kill().await {
        tracing::warn!(%error, "could not stop {what}");
    }
}

#[cfg(test)]
mod tests {
    use std::ffi::OsStr;
    use std::os::unix::ffi::OsStrExt;
    use std::os::unix::fs::PermissionsExt;
    use std::time::Instant;

    use super::*;

    /// What `/bin/sh` reads back from `X=<quote(value)>`.
    fn read_back(value: &str) -> String {
        let out = std::process::Command::new("/bin/sh")
            .arg("-c")
            .arg(format!("X={}\nprintf '%s' \"$X\"", quote(value)))
            .output()
            .expect("sh runs");
        assert!(out.status.success(), "{}", String::from_utf8_lossy(&out.stderr));
        String::from_utf8(out.stdout).expect("utf-8")
    }

    fn test_args(root: &OsStr) -> MachineArgs {
        MachineArgs {
            ssh_name: "build-box".into(),
            root: Some(PathBuf::from(root)),
            port: Some(48101),
            label_suffix: Some("x1".into()),
            ssh_config: None,
        }
    }

    /// A fake ssh in `dir` that runs `body` with `/bin/sh`.
    fn fake(dir: &Path, body: &str) -> Programs {
        let ssh = dir.join("ssh");
        std::fs::write(&ssh, format!("#!/bin/sh\n{body}\n")).expect("write");
        std::fs::set_permissions(&ssh, std::fs::Permissions::from_mode(0o755)).expect("mode");
        Programs {
            ssh,
            scp: dir.join("no-scp"),
        }
    }

    fn temp() -> tempfile::TempDir {
        tempfile::Builder::new().prefix("pw").tempdir_in("/tmp").expect("temp dir")
    }

    #[test]
    fn e801a_quote_only_quotes() {
        for value in ["'", "''", "''''"] {
            assert_eq!(read_back(value), value);
        }
        assert_eq!(quote("''"), r"''\'''\'''");
    }

    #[test]
    fn e801a_quote_tab_and_backslash() {
        for value in ["a\tb", "a\\b", "\t\\'\\\t", "\\n\\0"] {
            assert_eq!(read_back(value), value);
        }
    }

    #[test]
    fn e801a_job_path_plist_without_string() {
        let other = "<dict>\n<key>PATH</key>\n<integer>3</integer>\n<string>/usr/bin</string>\n</dict>";
        assert_eq!(job_path(other), None);
        assert_eq!(job_path("<dict>\n<key>PATH</key>\n</dict>"), None);
        assert_eq!(job_path("<key>PATH</key><string>/usr/bin"), None, "no end of the string");
        assert_eq!(job_path("<key>PATH</key>\n\t<string></string>").as_deref(), Some(""));
    }

    #[test]
    fn e801a_assignments_private_tmp_root() {
        let target = target(&test_args(OsStr::new("/private/tmp/pw-e801a"))).expect("the test options");
        assert!(target.in_root && target.test);
        let text = assignments(Mode::Probe, &target, &Values::default()).expect("the assignments");
        for line in [
            "PW_ROOT='/private/tmp/pw-e801a'",
            "PW_PORT='48101'",
            "PW_SUFFIX='x1'",
            "PW_TEST='1'",
            "PW_IN_ROOT='1'",
        ] {
            assert!(text.lines().any(|l| l == line), "no line {line} in:\n{text}");
        }
    }

    #[test]
    fn e801a_ssh_name_each_kind_at_limit() {
        for kind in [".", "_", "@", "0", "9", "Z"] {
            assert!(check_ssh_name(&kind.repeat(SSH_NAME_MAX)).is_ok(), "{kind}");
            assert!(
                matches!(check_ssh_name(&kind.repeat(SSH_NAME_MAX + 1)), Err(MachineError::NotSshName)),
                "{kind}"
            );
        }
        let dashes = format!("a{}", "-".repeat(SSH_NAME_MAX - 1));
        assert!(check_ssh_name(&dashes).is_ok());
        assert!(matches!(check_ssh_name(&format!("{dashes}-")), Err(MachineError::NotSshName)));
        assert!(matches!(check_ssh_name(&"-".repeat(SSH_NAME_MAX)), Err(MachineError::NotSshName)));
    }

    #[tokio::test]
    async fn e801a_output_exact_limit_no_line_end() {
        let dir = temp();
        let reply = dir.path().join("reply");
        let line = format!("{}\n", "x".repeat(1023));
        let mut text = line.repeat(MACHINE_OUTPUT_MAX_BYTES / line.len() - 1);
        text.push_str(&"x".repeat(line.len()));
        assert_eq!(text.len(), MACHINE_OUTPUT_MAX_BYTES);
        std::fs::write(&reply, &text).expect("write");
        let programs = fake(dir.path(), &format!("cat > /dev/null\ncat '{}'", reply.display()));
        let run = run_script(&programs, &stable(), b"PW_MODE='probe'\n", Duration::from_secs(30))
            .await
            .expect("the run");
        assert_eq!(run.status, Some(0));
        assert!(!run.cut, "exactly the limit is not cut");
        assert_eq!(run.lines.len(), MACHINE_OUTPUT_MAX_BYTES / line.len());
        assert_eq!(
            run.lines.last().map(String::len),
            Some(line.len()),
            "the last line has no line end and counts"
        );
    }

    /// A program that prints much before it reads its input: both go on at
    /// the same time, and neither pipe stops the other.
    #[tokio::test]
    async fn e801a_prints_before_it_reads() {
        let dir = temp();
        let reply = dir.path().join("reply");
        let got = dir.path().join("got");
        std::fs::write(&reply, "y\n".repeat(150_000)).expect("write");
        let programs = fake(dir.path(), &format!("cat '{}'\ncat > '{}'", reply.display(), got.display()));
        let input = "PW_MODE='probe'\n".repeat(20_000);
        let run = run_script(&programs, &stable(), input.as_bytes(), Duration::from_secs(30))
            .await
            .expect("the run");
        assert_eq!(run.status, Some(0));
        assert_eq!(run.lines.len(), 150_000);
        assert_eq!(std::fs::read(&got).expect("the input"), input.as_bytes());
    }

    /// A program that prints forever and never reads its input is stopped at
    /// the cap: the run neither waits for it nor for its input.
    #[tokio::test]
    async fn e801a_prints_forever_never_reads() {
        let dir = temp();
        let programs = fake(dir.path(), "exec /usr/bin/yes");
        let input = vec![b'#'; 4 * MACHINE_OUTPUT_MAX_BYTES];
        let started = Instant::now();
        let run = run_script(&programs, &stable(), &input, Duration::from_secs(30))
            .await
            .expect("the run");
        assert!(run.cut);
        assert_eq!(run.status, None, "killed");
        assert_eq!(run.lines.iter().map(|l| l.len() + 1).sum::<usize>(), MACHINE_OUTPUT_MAX_BYTES);
        assert!(started.elapsed() < Duration::from_secs(10), "{:?}", started.elapsed());
    }

    #[test]
    fn e801a_scp_args_no_file() {
        let args: Vec<String> = scp_args(&stable(), &[], "/opt/bastion/state/tmp/install")
            .iter()
            .map(|arg| arg.to_string_lossy().into_owned())
            .collect();
        assert_eq!(
            args,
            [
                "-o",
                "BatchMode=yes",
                "-o",
                &format!("ConnectTimeout={}", MACHINE_CONNECT_TIMEOUT.as_secs()),
                "-o",
                "ServerAliveInterval=10",
                "-q",
                "--",
                "build-box:/opt/bastion/state/tmp/install/",
            ]
        );
    }

    #[test]
    fn e801a_target_root_not_utf8() {
        let root = OsStr::from_bytes(b"/tmp/pw-\xff");
        assert!(matches!(target(&test_args(root)), Err(MachineError::Options(_))));
    }

    /// The stable root by another spelling is the stable root, and a `..`
    /// could name it.
    #[test]
    fn e801a_stable_root_spelled_otherwise() {
        for root in [
            "/opt/bastion/",
            "/opt//bastion",
            "/opt/./bastion",
            "/opt/x/../bastion",
            "/tmp/../opt/bastion",
        ] {
            assert!(
                matches!(target(&test_args(OsStr::new(root))), Err(MachineError::Options(_))),
                "{root}"
            );
        }
        assert!(target(&test_args(OsStr::new("/opt/bastion2"))).is_ok());
        assert!(target(&test_args(OsStr::new("/opt/bastion/test"))).is_ok());
    }

    /// True while a process lives (a zombie is gone).
    fn alive(pid: &str) -> bool {
        let out = std::process::Command::new("/bin/ps")
            .args(["-o", "state=", "-p", pid])
            .output()
            .expect("ps runs");
        let state = String::from_utf8_lossy(&out.stdout).trim().to_string();
        out.status.success() && !state.is_empty() && !state.starts_with('Z')
    }

    /// The stable root on a Mac machine: by case, and by the firmlink of
    /// `/opt` in the data volume.
    #[test]
    fn e801a_stable_root_mac_spellings() {
        for root in [
            "/OPT/bastion",
            "/opt/Bastion",
            "/Opt/BASTION/",
            "/System/Volumes/Data/opt/bastion",
            "/system/volumes/data/OPT/Bastion",
            "/System//Volumes/Data/opt/bastion/",
        ] {
            assert!(
                matches!(target(&test_args(OsStr::new(root))), Err(MachineError::Options(_))),
                "{root}"
            );
        }
        assert!(target(&test_args(OsStr::new("/System/Volumes/Data/opt/bastion-test"))).is_ok());
        assert!(target(&test_args(OsStr::new("/System/Volumes/opt/bastion"))).is_ok());
    }

    /// A copy past its wait ends what scp started too: scp runs ssh.
    #[tokio::test]
    async fn e801a_copy_timeout_kills_the_group() {
        let dir = temp();
        let child_pid = dir.path().join("child.pid");
        let scp = dir.path().join("scp");
        std::fs::write(
            &scp,
            format!(
                "#!/bin/sh
sleep 30 &
echo $! > '{}'
exec sleep 30
",
                child_pid.display()
            ),
        )
        .expect("write");
        std::fs::set_permissions(&scp, std::fs::Permissions::from_mode(0o755)).expect("mode");
        let programs = Programs {
            ssh: dir.path().join("no-ssh"),
            scp,
        };
        let copied = copy(&programs, &stable(), &[], "/opt/bastion/state/tmp/install", Duration::from_secs(3)).await;
        assert!(matches!(copied, Err(MachineError::Timeout("scp", _))), "{copied:?}");
        let pid = std::fs::read_to_string(&child_pid).expect("the child of scp started");
        let deadline = Instant::now() + Duration::from_secs(5);
        while alive(pid.trim()) && Instant::now() < deadline {
            std::thread::sleep(Duration::from_millis(50));
        }
        assert!(!alive(pid.trim()), "the child of scp was killed");
    }

    /// A relative file is never read as `host:path`.
    #[test]
    fn e801a_scp_relative_file() {
        let files = [PathBuf::from("out:1/bastiond"), PathBuf::from("/tmp/a:b")];
        let args: Vec<String> = scp_args(&stable(), &files, "/opt/bastion")
            .iter()
            .map(|arg| arg.to_string_lossy().into_owned())
            .collect();
        assert_eq!(args[args.len() - 3..], ["./out:1/bastiond", "/tmp/a:b", "build-box:/opt/bastion/"]);
    }

    /// The remote folder of a copy holds only what a root may: nothing runs.
    #[tokio::test]
    async fn e801a_copy_remote_folder_checked() {
        let dir = temp();
        let programs = Programs {
            ssh: dir.path().join("no-ssh"),
            scp: dir.path().join("no-scp"),
        };
        for folder in ["/opt/a b", "/opt/$(id)", "opt/x", "/opt/a;b"] {
            let copied = copy(&programs, &stable(), &[], folder, Duration::from_secs(3)).await;
            assert!(matches!(copied, Err(MachineError::Options(_))), "{folder}: {copied:?}");
        }
    }

    fn stable() -> Target {
        target(&MachineArgs {
            ssh_name: "build-box".into(),
            ..MachineArgs::default()
        })
        .expect("the stable target")
    }
}
