//! The lead's. Runs `git` and `gh` (CONTRACTS-2.md section 5: the limits
//! `TOOL_TIMEOUT` and `TOOL_OUTPUT_MAX_BYTES`, and section 7 for the
//! environment).

use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::time::Duration;

use bastion_core::EngineError;
use bastion_core::limits::{TOOL_OUTPUT_MAX_BYTES, TOOL_WHOLE_OUTPUT_MAX_BYTES};
use bastion_protocol::pb::ErrorCode;
use tokio::io::AsyncReadExt;

use crate::helpers::lock;
use crate::helpers::{Group, drain};

/// Where the two programs are. A test puts a script in the place of `gh`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Tools {
    pub git: PathBuf,
    pub gh: PathBuf,
}

impl Tools {
    /// Looks for `git` and `gh` in the folders of a `PATH` value. `NOT_FOUND`
    /// names the one that is missing.
    pub fn find(path: &str) -> Result<Tools, EngineError> {
        let find = |name: &str| {
            std::env::split_paths(path)
                .map(|folder| folder.join(name))
                .find(|candidate| candidate.is_file())
                .ok_or_else(|| EngineError::not_found(format!("the program {name} is not in the PATH of the engine")))
        };
        Ok(Tools {
            git: find("git")?,
            gh: find("gh")?,
        })
    }
}

/// How one run of a tool ended.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ToolRun {
    /// The exit status. `None`: a signal ended it.
    pub status: Option<i32>,
    /// At most the last `TOOL_OUTPUT_MAX_BYTES` of each.
    pub stdout: String,
    pub stderr: String,
}

impl ToolRun {
    pub fn success(&self) -> bool {
        self.status == Some(0)
    }

    /// The run, or `TOOL_FAILED` with `what` and the last lines that the tool
    /// printed, when the status is not 0.
    pub fn ok(self, what: &str) -> Result<ToolRun, EngineError> {
        if self.success() {
            return Ok(self);
        }
        let said = if self.stderr.trim().is_empty() {
            &self.stdout
        } else {
            &self.stderr
        };
        let lines: Vec<&str> = said.trim().lines().collect();
        let end = lines[lines.len().saturating_sub(5)..].join("\n");
        Err(EngineError::new(
            ErrorCode::ToolFailed,
            format!(
                "{what} failed with status {}: {end}",
                self.status.map_or("signal".to_string(), |s| s.to_string())
            ),
        ))
    }
}

/// Runs `program` with `args` in `cwd`, as `command` builds it, with no
/// input.
///
/// At `timeout` the whole process group of the tool is killed, and the error
/// is `TOOL_FAILED`. A program that cannot start is `TOOL_FAILED` too, with
/// the cause.
pub async fn run(program: &Path, args: &[&str], cwd: &Path, env: &[(String, String)], timeout: Duration) -> Result<ToolRun, EngineError> {
    Ok(run_with(program, args, cwd, env, timeout, Out::Tail, false, None).await?.0)
}

/// What gets each line of stderr while a tool runs (`run_with_lines`).
pub type Lines = Box<dyn FnMut(&str) + Send>;

/// As `run`, and each line that the tool prints on stderr goes to `lines`
/// while it runs: the text between two `\r` or `\n`, not empty, at most
/// `TOOL_OUTPUT_MAX_BYTES` of it. The last one comes at the end of the
/// pipe even with no line end. For git's progress (CONTRACTS-17.md 3.2),
/// which rewrites its line with `\r`. `stderr` of the answer is as `run`
/// gives it.
pub async fn run_with_lines(
    program: &Path,
    args: &[&str],
    cwd: &Path,
    env: &[(String, String)],
    timeout: Duration,
    lines: Lines,
) -> Result<ToolRun, EngineError> {
    Ok(run_with(program, args, cwd, env, timeout, Out::Tail, false, Some(lines)).await?.0)
}

/// As `run`, and everything that the tool prints on stdout, whole: `stdout`
/// of the answer is empty. For a list that can be longer than
/// `TOOL_OUTPUT_MAX_BYTES`. More than `TOOL_WHOLE_OUTPUT_MAX_BYTES` is
/// `LIMIT_EXCEEDED`, and an output that could not be read to its end is
/// `TOOL_FAILED`: the bytes are never cut.
pub async fn run_to_vec(
    program: &Path,
    args: &[&str],
    cwd: &Path,
    env: &[(String, String)],
    timeout: Duration,
) -> Result<(ToolRun, Vec<u8>), EngineError> {
    run_with(
        program,
        args,
        cwd,
        env,
        timeout,
        Out::Whole(TOOL_WHOLE_OUTPUT_MAX_BYTES),
        false,
        None,
    )
    .await
}

/// As `run`, and everything that the tool prints on stdout goes to the new
/// file `out`, with no limit: `stdout` of the answer is empty. For a list
/// that can be longer than `TOOL_OUTPUT_MAX_BYTES`.
pub async fn run_to_file(
    program: &Path,
    args: &[&str],
    cwd: &Path,
    env: &[(String, String)],
    timeout: Duration,
    out: &Path,
) -> Result<ToolRun, EngineError> {
    Ok(run_with(program, args, cwd, env, timeout, Out::File(out), false, None).await?.0)
}

/// As `run_to_file` into the new file `out`, then that file read whole and
/// removed: no limit of size, for a list of a repository with hundreds of
/// thousands of files (past `TOOL_WHOLE_OUTPUT_MAX_BYTES`, which caps a
/// list that `run_to_vec` holds). The file goes away in every case, an
/// error of its removal in the log.
pub async fn run_via_file(
    program: &Path,
    args: &[&str],
    cwd: &Path,
    env: &[(String, String)],
    timeout: Duration,
    out: &Path,
) -> Result<(ToolRun, Vec<u8>), EngineError> {
    let ran = run_to_file(program, args, cwd, env, timeout, out).await;
    let read = match &ran {
        Ok(_) => tokio::fs::read(out)
            .await
            .map_err(|error| EngineError::internal("the output of a tool", error)),
        Err(_) => Ok(Vec::new()),
    };
    if let Err(error) = tokio::fs::remove_file(out).await
        && error.kind() != std::io::ErrorKind::NotFound
    {
        tracing::warn!(%error, file = %out.display(), "the output file of a tool could not be removed");
    }
    Ok((ran?, read?))
}

/// Where the stdout of a tool goes.
enum Out<'a> {
    /// Its last `TOOL_OUTPUT_MAX_BYTES`, in `ToolRun::stdout`.
    Tail,
    /// All of it, beside the `ToolRun`, up to this many bytes.
    Whole(usize),
    /// A new file.
    File(&'a Path),
}

/// Global options of git that take the next argument as their value.
const GIT_OPTIONS_WITH_VALUE: [&str; 6] = ["-c", "-C", "--config-env", "--git-dir", "--work-tree", "--namespace"];

/// The git commands that can take a path of a workspace: each gets
/// `--literal-pathspecs`, so that a name is never read as a pattern
/// (CONTRACTS-5.md section 16 rule 6, 5.7 rule 8).
const GIT_PATH_COMMANDS: [&str; 7] = ["status", "diff", "add", "rm", "ls-files", "ls-tree", "update-index"];

/// The git commands that compare the work tree or the index with something:
/// each gets `--ignore-submodules=all`.
const GIT_COMPARE_COMMANDS: [&str; 4] = ["status", "diff", "diff-files", "diff-index"];

/// The arguments of one git process with the rules of CONTRACTS-5.md
/// section 16 rule 6, written here once for every git command of the
/// engine. They are enforced, not defaults: what the caller gives against
/// them is taken out.
///
/// - `status`, `diff`, `diff-files` and `diff-index` get
///   `--ignore-submodules=all`, and a `--ignore-submodules…` of the caller
///   (before `--`) is dropped: without it git runs `git status` inside each
///   gitlink, and that runs the programs of the inner repository's own
///   config.
/// - `read-tree` with `-u` gets `-c submodule.recurse=false`, so that a
///   setting of the owner cannot make it walk in. A `-c` or `--config-env`
///   of the caller that sets `submodule.recurse` (in any case), and a
///   `--recurse-submodules…` or `--no-recurse-submodules` of the caller
///   (before `--`), are dropped: the `false` of the helper always wins.
/// - A command of `GIT_PATH_COMMANDS` gets `--literal-pathspecs`. A
///   `--literal-pathspecs` or `--no-literal-pathspecs` of the caller is
///   dropped: only the checkpoint's `git add -u` runs without it, through
///   `add_update_excluding`.
pub fn git_args(args: &[&str]) -> Vec<String> {
    git_args_with(args, false)
}

/// `git_args`. `magic`: the one command whose pathspecs need their magic
/// words (`add_update_excluding`): `--no-literal-pathspecs` in the place of
/// `--literal-pathspecs`.
fn git_args_with(args: &[&str], magic: bool) -> Vec<String> {
    let mut at = 0;
    while at < args.len() && args[at].starts_with('-') {
        at += if GIT_OPTIONS_WITH_VALUE.contains(&args[at]) { 2 } else { 1 };
    }
    let Some(command) = args.get(at).copied() else {
        return args.iter().map(|arg| arg.to_string()).collect();
    };
    let (global, rest) = args.split_at(at);
    let rest = &rest[1..];
    let mut out: Vec<String> = Vec::with_capacity(args.len() + 3);
    if GIT_PATH_COMMANDS.contains(&command) {
        out.push(if magic { "--no-literal-pathspecs" } else { "--literal-pathspecs" }.to_string());
    }
    let no_recurse = command == "read-tree" && rest.iter().take_while(|arg| **arg != "--").any(|arg| *arg == "-u");
    if no_recurse {
        out.extend(["-c".to_string(), "submodule.recurse=false".to_string()]);
    }
    let mut at = 0;
    while at < global.len() {
        let arg = global[at];
        if GIT_OPTIONS_WITH_VALUE.contains(&arg) {
            // The value of `-c` and its kind is never a flag of its own.
            let value = global.get(at + 1).copied();
            let drop = no_recurse && matches!(arg, "-c" | "--config-env") && value.is_some_and(sets_recurse);
            if !drop {
                out.push(arg.to_string());
                out.extend(value.map(str::to_string));
            }
            at += 2;
            continue;
        }
        at += 1;
        let drop = arg == "--literal-pathspecs"
            || arg == "--no-literal-pathspecs"
            || (no_recurse && arg.strip_prefix("--config-env=").is_some_and(sets_recurse));
        if !drop {
            out.push(arg.to_string());
        }
    }
    out.push(command.to_string());
    let compares = GIT_COMPARE_COMMANDS.contains(&command);
    if compares {
        out.push("--ignore-submodules=all".to_string());
    }
    let mut paths = false;
    for arg in rest {
        paths = paths || *arg == "--";
        if compares && !paths && arg.starts_with("--ignore-submodules") {
            continue;
        }
        if no_recurse && !paths && (arg.starts_with("--recurse-submodules") || *arg == "--no-recurse-submodules") {
            continue;
        }
        out.push(arg.to_string());
    }
    out
}

/// True when `setting` (`<key>[=<value>]`, the value of `-c` or
/// `--config-env`) sets `submodule.recurse`. Git reads the section and the
/// key of a name in any case.
fn sets_recurse(setting: &str) -> bool {
    let key = setting.split_once('=').map_or(setting, |(key, _)| key);
    key.eq_ignore_ascii_case("submodule.recurse")
}

/// The one place where the engine builds a process of a tool: the
/// environment of the engine plus `env`, `GIT_TERMINAL_PROMPT=0` (the tool
/// never asks a question: there is nobody to answer),
/// `GIT_NO_REPLACE_OBJECTS=1` (a `refs/replace/…` that an agent wrote must
/// never make git read another object under the engine's ID: CONTRACTS-5.md
/// section 16 rule 5) and `core.commitGraph=false` through
/// `GIT_CONFIG_COUNT` (a `commit-graph` file is in `objects/info`, which the
/// agent can write: git would take the tree and the parents of a commit
/// from it, not from the commit; review of 14 Nov). `gh` gets them too: it
/// runs `git`. For `git` the arguments go through `git_args`. No input; the
/// caller sets the pipes.
pub fn command(program: &Path, args: &[&str], cwd: &Path, env: &[(String, String)]) -> tokio::process::Command {
    command_with(program, args, cwd, env, false)
}

fn command_with(program: &Path, args: &[&str], cwd: &Path, env: &[(String, String)], magic: bool) -> tokio::process::Command {
    let is_git = program.file_name().is_some_and(|name| name == "git");
    let args: Vec<String> = if is_git {
        git_args_with(args, magic)
    } else {
        args.iter().map(|arg| arg.to_string()).collect()
    };
    let mut command = tokio::process::Command::new(program);
    command
        .args(&args)
        .current_dir(cwd)
        .envs(env.iter().map(|(key, value)| (key.as_str(), value.as_str())))
        .env("GIT_TERMINAL_PROMPT", "0")
        .env("GIT_NO_REPLACE_OBJECTS", "1")
        // ponytail: off for every command, so history walks of a very large
        // repository are slower; a list of the commands that read objects if
        // that shows.
        .env("GIT_CONFIG_COUNT", "1")
        .env("GIT_CONFIG_KEY_0", "core.commitGraph")
        .env("GIT_CONFIG_VALUE_0", "false")
        .stdin(Stdio::null());
    command
}

/// The checkpoint's `git add -u` on the index that `env` names, with the
/// pathspecs of the NUL-ended file `pathspecs` (`.` and one
/// `:(exclude,literal)<path>` for each gitlink: CONTRACTS-5.md section 16
/// rule 6). The only git command of the engine that runs without
/// `--literal-pathspecs`, which refuses the magic words: so it takes no
/// other argument. As `run` for the rest.
pub(crate) async fn add_update_excluding(
    git: &Path,
    cwd: &Path,
    env: &[(String, String)],
    pathspecs: &Path,
    timeout: Duration,
) -> Result<ToolRun, EngineError> {
    let from = format!("--pathspec-from-file={}", pathspecs.display());
    Ok(run_with(
        git,
        &["add", "-u", &from, "--pathspec-file-nul"],
        cwd,
        env,
        timeout,
        Out::Tail,
        true,
        None,
    )
    .await?
    .0)
}

#[allow(clippy::too_many_arguments)]
async fn run_with(
    program: &Path,
    args: &[&str],
    cwd: &Path,
    env: &[(String, String)],
    timeout: Duration,
    out_to: Out<'_>,
    magic: bool,
    lines: Option<Lines>,
) -> Result<(ToolRun, Vec<u8>), EngineError> {
    let name = program
        .file_name()
        .map_or_else(|| program.display().to_string(), |n| n.to_string_lossy().to_string());
    let what = format!("{name} {}", args.first().copied().unwrap_or(""));
    let stdout_to = match out_to {
        Out::File(path) => {
            Stdio::from(std::fs::File::create(path).map_err(|error| EngineError::internal("the file for the output of a tool", error))?)
        }
        Out::Tail | Out::Whole(_) => Stdio::piped(),
    };
    let whole = match out_to {
        Out::Whole(max) => Some(max),
        Out::Tail | Out::File(_) => None,
    };
    let mut child = command_with(program, args, cwd, env, magic)
        .stdout(stdout_to)
        .stderr(Stdio::piped())
        // Its own group, so that a timeout also ends what the tool started
        // (`gh` runs `git`).
        .process_group(0)
        .kill_on_drop(true)
        .spawn()
        .map_err(|error| EngineError::new(ErrorCode::ToolFailed, format!("{what} did not start: {error}")))?;
    let mut group = Group::of(&child);
    // Both pipes are read while the tool runs: a full pipe would stop it.
    // The readers are tasks of their own that fill a shared buffer, because
    // the end of the tool is not the end of its pipes (`drain`).
    let (out, err) = (Kept::default(), Kept::default());
    let mut readers = tokio::task::JoinSet::new();
    readers.spawn(read_end(child.stdout.take(), out.clone(), whole, None));
    readers.spawn(read_end(child.stderr.take(), err.clone(), None, lines));
    let ended = tokio::time::timeout(timeout, child.wait()).await;
    match ended {
        Ok(status) => {
            group.ended();
            drain(&mut readers).await;
            let status = status.map_err(|error| EngineError::new(ErrorCode::ToolFailed, format!("{what}: {error}")))?;
            let run = ToolRun {
                status: status.code(),
                stdout: if whole.is_some() { String::new() } else { text_of(&out) },
                stderr: text_of(&err),
            };
            let Some(max) = whole else {
                return Ok((run, Vec::new()));
            };
            let mut pipe = lock(&out);
            if pipe.over {
                return Err(EngineError::new(
                    ErrorCode::LimitExceeded,
                    format!("{what} printed more than {max} bytes, the most that is read of a whole output"),
                ));
            }
            if pipe.broken || !pipe.done {
                return Err(EngineError::new(
                    ErrorCode::ToolFailed,
                    format!("the output of {what} could not be read to its end"),
                ));
            }
            Ok((run, std::mem::take(&mut pipe.bytes)))
        }
        Err(_) => {
            group.kill();
            Err(EngineError::new(
                ErrorCode::ToolFailed,
                format!("{what} did not end in {} seconds", timeout.as_secs()),
            ))
        }
    }
}

/// What a pipe gave. The reader and `run` share it, so that a reader that
/// is stopped loses nothing of what it read.
type Kept = std::sync::Arc<std::sync::Mutex<Pipe>>;

#[derive(Default)]
struct Pipe {
    bytes: Vec<u8>,
    /// A whole output passed its limit: `bytes` is not all of it.
    over: bool,
    /// The read failed before the end.
    broken: bool,
    /// The pipe was read to its end.
    done: bool,
}

fn text_of(kept: &Kept) -> String {
    match kept.lock() {
        Ok(pipe) => String::from_utf8_lossy(&pipe.bytes[pipe.bytes.len().saturating_sub(TOOL_OUTPUT_MAX_BYTES)..]).to_string(),
        // A reader cannot panic with the lock held: it only copies bytes.
        Err(_) => String::new(),
    }
}

/// Reads a pipe to its end into `kept`, which never holds much more than
/// `TOOL_OUTPUT_MAX_BYTES`: the start of a long output is dropped.
/// `whole`: nothing is dropped, up to that many bytes; past them nothing
/// more is kept, `over` is set, and the pipe is still read to its end so
/// that the tool is not stopped by a full pipe. With `lines`, each line
/// goes there too, as `run_with_lines` says.
async fn read_end(pipe: Option<impl tokio::io::AsyncRead + Unpin>, kept: Kept, whole: Option<usize>, mut lines: Option<Lines>) {
    let Some(mut pipe) = pipe else { return };
    let mut buf = [0u8; 8192];
    let mut line = Vec::new();
    loop {
        match pipe.read(&mut buf).await {
            Ok(0) => {
                if let Ok(mut kept) = kept.lock() {
                    kept.done = true;
                }
                break;
            }
            Ok(n) => {
                {
                    let Ok(mut kept) = kept.lock() else { break };
                    match whole {
                        Some(max) if kept.over || kept.bytes.len() + n > max => {
                            kept.over = true;
                            kept.bytes = Vec::new();
                        }
                        Some(_) => kept.bytes.extend_from_slice(&buf[..n]),
                        None => {
                            kept.bytes.extend_from_slice(&buf[..n]);
                            if kept.bytes.len() > 2 * TOOL_OUTPUT_MAX_BYTES {
                                let cut = kept.bytes.len() - TOOL_OUTPUT_MAX_BYTES;
                                kept.bytes.drain(..cut);
                            }
                        }
                    }
                }
                if let Some(hand) = lines.as_mut() {
                    split_lines(&buf[..n], &mut line, hand);
                }
            }
            Err(error) => {
                tracing::warn!(%error, "the output of a tool could not be read to its end");
                if let Ok(mut kept) = kept.lock() {
                    kept.broken = true;
                }
                break;
            }
        }
    }
    if let Some(hand) = lines.as_mut()
        && !line.is_empty()
    {
        hand(&String::from_utf8_lossy(&line));
    }
}

/// Gives `hand` each line of `chunk` that ends in it, with what `line` held
/// from the chunks before; keeps the rest in `line`. `\r` and `\n` end a
/// line, and an empty line is no line. A UTF-8 character never holds either
/// byte, so no character is cut here.
fn split_lines(chunk: &[u8], line: &mut Vec<u8>, hand: &mut Lines) {
    for &byte in chunk {
        if byte == b'\r' || byte == b'\n' {
            if !line.is_empty() {
                hand(&String::from_utf8_lossy(line));
                line.clear();
            }
        } else if line.len() < TOOL_OUTPUT_MAX_BYTES {
            line.push(byte);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sh() -> PathBuf {
        PathBuf::from("/bin/sh")
    }

    fn rules(args: &[&str]) -> Vec<String> {
        git_args(args)
    }

    #[test]
    fn e62_status_and_diff_never_walk_into_a_gitlink() {
        assert_eq!(
            rules(&["--no-optional-locks", "status", "--porcelain=v2", "-z"]),
            [
                "--literal-pathspecs",
                "--no-optional-locks",
                "status",
                "--ignore-submodules=all",
                "--porcelain=v2",
                "-z"
            ]
        );
        assert_eq!(
            rules(&["-c", "core.quotePath=false", "diff", "a", "b"]),
            [
                "--literal-pathspecs",
                "-c",
                "core.quotePath=false",
                "diff",
                "--ignore-submodules=all",
                "a",
                "b"
            ]
        );
        // A path after `--` that looks like the option is a path.
        assert_eq!(
            rules(&["status", "--", "--ignore-submodules=none"]),
            [
                "--literal-pathspecs",
                "status",
                "--ignore-submodules=all",
                "--",
                "--ignore-submodules=none"
            ]
        );
    }

    #[test]
    fn e62_a_restore_read_tree_does_not_recurse_and_the_rest_is_as_given() {
        assert_eq!(
            rules(&["read-tree", "--reset", "-u", "c^{tree}"]),
            ["-c", "submodule.recurse=false", "read-tree", "--reset", "-u", "c^{tree}"]
        );
        assert_eq!(rules(&["read-tree", "HEAD"]), ["read-tree", "HEAD"]);
        assert_eq!(rules(&["rev-parse", "HEAD"]), ["rev-parse", "HEAD"]);
        assert_eq!(rules(&["--version"]), ["--version"]);
    }

    /// The `false` of the helper wins over every way of the caller to set
    /// `submodule.recurse` on a restore's `read-tree -u`.
    #[test]
    fn e62_a_caller_cannot_make_a_restore_read_tree_recurse() {
        assert_eq!(
            rules(&["-c", "core.x=1", "-c", "Submodule.Recurse=true", "read-tree", "--reset", "-u", "t"]),
            ["-c", "submodule.recurse=false", "-c", "core.x=1", "read-tree", "--reset", "-u", "t"]
        );
        assert_eq!(
            rules(&[
                "-c",
                "submodule.recurse",
                "--config-env",
                "submodule.recurse=E",
                "--config-env=submodule.recurse=E",
                "read-tree",
                "--recurse-submodules",
                "--recurse-submodules=yes",
                "--no-recurse-submodules",
                "-u",
                "t",
                "--",
                "--recurse-submodules"
            ]),
            [
                "-c",
                "submodule.recurse=false",
                "read-tree",
                "-u",
                "t",
                "--",
                "--recurse-submodules"
            ]
        );
        // A command that the helper does not make recurse-free keeps its own.
        assert_eq!(
            rules(&["-c", "submodule.recurse=true", "read-tree", "HEAD"]),
            ["-c", "submodule.recurse=true", "read-tree", "HEAD"]
        );
    }

    #[test]
    fn e62_every_path_is_a_name_and_a_caller_cannot_turn_that_off() {
        assert_eq!(
            rules(&["--no-literal-pathspecs", "add", "-u"]),
            ["--literal-pathspecs", "add", "-u"]
        );
        assert_eq!(
            rules(&["--literal-pathspecs", "add", "--pathspec-from-file=f"]),
            ["--literal-pathspecs", "add", "--pathspec-from-file=f"]
        );
        assert_eq!(rules(&["ls-files", "-s", "-z"]), ["--literal-pathspecs", "ls-files", "-s", "-z"]);
        assert_eq!(
            rules(&["rm", "--cached", "-f", "--", "*"]),
            ["--literal-pathspecs", "rm", "--cached", "-f", "--", "*"]
        );
        // The value of `-c` is a value, even when it looks like the flag.
        assert_eq!(
            rules(&["-c", "--no-literal-pathspecs", "rev-parse"]),
            ["-c", "--no-literal-pathspecs", "rev-parse"]
        );
        // Only the checkpoint's own function runs with the magic.
        assert_eq!(
            git_args_with(&["add", "-u", "--pathspec-from-file=f", "--pathspec-file-nul"], true),
            [
                "--no-literal-pathspecs",
                "add",
                "-u",
                "--pathspec-from-file=f",
                "--pathspec-file-nul"
            ]
        );
    }

    #[test]
    fn e62_a_caller_cannot_choose_another_ignore_submodules() {
        for command in ["status", "diff", "diff-files", "diff-index"] {
            let args = rules(&[command, "--ignore-submodules=none", "--ignore-submodules", "x"]);
            let flags: Vec<&String> = args.iter().filter(|arg| arg.starts_with("--ignore-submodules")).collect();
            assert_eq!(flags, ["--ignore-submodules=all"], "{command}: {args:?}");
            assert_eq!(args.last().map(String::as_str), Some("x"));
        }
        assert_eq!(
            rules(&["diff-index", "--cached", "--ignore-submodules=dirty", "HEAD"]),
            ["diff-index", "--ignore-submodules=all", "--cached", "HEAD"]
        );
    }

    /// A stand-in `git` that prints its arguments: what really runs.
    #[tokio::test]
    async fn e62_a_status_asked_with_none_runs_with_all() {
        let dir = tempfile::tempdir().expect("temp dir");
        let git = dir.path().join("git");
        std::fs::write(&git, "#!/bin/sh\nprintf '%s\\n' \"$@\"\n").expect("script");
        std::fs::set_permissions(&git, std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("mode");
        let said = run(
            &git,
            &["status", "--ignore-submodules=none"],
            dir.path(),
            &[],
            Duration::from_secs(10),
        )
        .await
        .expect("it ran");
        assert_eq!(said.stdout, "--literal-pathspecs\nstatus\n--ignore-submodules=all\n");
        let pathspecs = dir.path().join("specs");
        let said = add_update_excluding(&git, dir.path(), &[], &pathspecs, Duration::from_secs(10))
            .await
            .expect("it ran");
        assert_eq!(
            said.stdout,
            format!(
                "--no-literal-pathspecs\nadd\n-u\n--pathspec-from-file={}\n--pathspec-file-nul\n",
                pathspecs.display()
            )
        );
    }

    #[tokio::test]
    async fn e62_every_tool_runs_with_replace_objects_off() {
        let run = run(
            &sh(),
            &["-c", "echo $GIT_NO_REPLACE_OBJECTS"],
            &std::env::temp_dir(),
            &[],
            Duration::from_secs(10),
        )
        .await
        .expect("it ran");
        assert_eq!(run.stdout, "1\n");
    }

    #[tokio::test]
    async fn p20_a_tool_gives_its_status_and_both_outputs() {
        let dir = std::env::temp_dir();
        let run = run(
            &sh(),
            &["-c", "echo out; echo err >&2; echo $PW_X $GIT_TERMINAL_PROMPT; exit 3"],
            &dir,
            &[("PW_X".into(), "x".into())],
            Duration::from_secs(10),
        )
        .await
        .expect("it ran");
        assert_eq!(run.status, Some(3));
        assert_eq!(run.stdout, "out\nx 0\n");
        assert_eq!(run.stderr, "err\n");
        let error = run.ok("the script").expect_err("status 3");
        assert_eq!(error.code, ErrorCode::ToolFailed);
        assert!(
            error.message.contains("status 3") && error.message.contains("err"),
            "{}",
            error.message
        );
    }

    #[tokio::test]
    async fn p20_the_end_of_a_long_output_is_kept() {
        let dir = std::env::temp_dir();
        let run = run(
            &sh(),
            &["-c", "i=0; while [ $i -lt 20000 ]; do echo line-$i; i=$((i+1)); done"],
            &dir,
            &[],
            Duration::from_secs(30),
        )
        .await
        .expect("it ran");
        assert!(run.success());
        assert!(run.stdout.len() <= TOOL_OUTPUT_MAX_BYTES);
        assert!(run.stdout.ends_with("line-19999\n"));
    }

    /// The whole output with its own limit, here a small one: all of it up
    /// to the limit, an error that names the limit past it, never a cut.
    #[tokio::test]
    async fn fix_work_a_whole_output_is_all_of_it_or_an_error_past_its_limit() {
        let dir = std::env::temp_dir();
        let (sh, print) = (sh(), ["-c", "head -c 300000 /dev/zero"]);
        let whole = |max| run_with(&sh, &print, &dir, &[], Duration::from_secs(30), Out::Whole(max), false, None);
        let (done, bytes) = whole(300_000).await.expect("it ran");
        assert!(done.success());
        assert_eq!((done.stdout.as_str(), bytes.len()), ("", 300_000));
        let error = whole(299_999).await.expect_err("past the limit");
        assert_eq!(error.code, ErrorCode::LimitExceeded);
        assert!(error.message.contains("more than 299999 bytes"), "{}", error.message);
        // The limit of the engine is far above what `run` keeps.
        let (_, bytes) = run_to_vec(&sh, &print, &dir, &[], Duration::from_secs(30)).await.expect("it ran");
        assert_eq!(bytes.len(), 300_000);
        const { assert!(TOOL_WHOLE_OUTPUT_MAX_BYTES > 2 * TOOL_OUTPUT_MAX_BYTES) };
    }

    #[tokio::test]
    async fn p20_a_tool_that_does_not_end_is_killed_with_its_children() {
        let dir = tempfile::tempdir().expect("temp dir");
        let script = "sleep 300 & echo $! > child.pid; wait";
        let started = std::time::Instant::now();
        let error = run(&sh(), &["-c", script], dir.path(), &[], Duration::from_millis(500))
            .await
            .expect_err("the limit");
        assert_eq!(error.code, ErrorCode::ToolFailed);
        assert!(started.elapsed() < Duration::from_secs(10));
        let child: i32 = std::fs::read_to_string(dir.path().join("child.pid"))
            .expect("pid")
            .trim()
            .parse()
            .expect("a number");
        let mut gone = false;
        for _ in 0..100 {
            let alive = std::process::Command::new("kill")
                .args(["-0", &child.to_string()])
                .stderr(Stdio::null())
                .status()
                .expect("kill")
                .success();
            if !alive {
                gone = true;
                break;
            }
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
        assert!(gone, "the child {child} of the tool lived on");
    }

    /// Found by the checker of P2.0: a tool that ended with status 0 was
    /// reported as "did not end", because a process that it left behind kept
    /// its pipe open.
    #[tokio::test]
    async fn p20_a_tool_that_leaves_a_process_with_its_pipe_still_ends() {
        let dir = tempfile::tempdir().expect("temp dir");
        // The child ignores the hang-up and keeps stdout and stderr.
        let script = "(trap '' HUP; sleep 30) & echo $! > child.pid; echo done; exit 0";
        let started = std::time::Instant::now();
        let run = run(&sh(), &["-c", script], dir.path(), &[], Duration::from_secs(20))
            .await
            .expect("the tool ended");
        assert!(run.success());
        assert_eq!(run.stdout, "done\n");
        assert!(started.elapsed() < Duration::from_secs(10), "it took {:?}", started.elapsed());
        let child = std::fs::read_to_string(dir.path().join("child.pid")).expect("pid");
        let _ = std::process::Command::new("kill").args(["-9", child.trim()]).status();
    }

    #[tokio::test]
    async fn p20_a_program_that_is_missing_is_an_error_with_its_cause() {
        let error = run(
            Path::new("/no/such/program"),
            &["x"],
            &std::env::temp_dir(),
            &[],
            Duration::from_secs(5),
        )
        .await
        .expect_err("missing");
        assert_eq!(error.code, ErrorCode::ToolFailed);
        assert!(error.message.contains("did not start"), "{}", error.message);
    }

    /// CONTRACTS-17.md 3.2: each line of stderr comes while the tool runs,
    /// split on `\r` and `\n`, and the answer keeps its stderr whole.
    #[tokio::test]
    async fn e1703_each_line_of_stderr_comes_while_the_tool_runs() {
        let dir = tempfile::tempdir().expect("temp dir");
        let seen = std::sync::Arc::new(std::sync::Mutex::new(Vec::<(String, bool)>::new()));
        let (into, mark) = (seen.clone(), dir.path().join("ended"));
        // The first three lines come while the tool sleeps, before it
        // writes the file `ended`; "two" comes in two writes, "last" with
        // no line end.
        let script = "printf 'one 1%%\\rone 2%%\\r\\n' >&2; printf 'two' >&2; printf '\\n' >&2; sleep 0.3; touch ended; printf 'last' >&2";
        let run = run_with_lines(
            &sh(),
            &["-c", script],
            dir.path(),
            &[],
            Duration::from_secs(10),
            Box::new(move |line| {
                if let Ok(mut seen) = into.lock() {
                    seen.push((line.to_string(), mark.exists()));
                }
            }),
        )
        .await
        .expect("it ran");
        assert!(run.success());
        assert_eq!(run.stderr, "one 1%\rone 2%\r\ntwo\nlast");
        let seen = seen.lock().expect("lock").clone();
        assert_eq!(
            seen,
            [
                ("one 1%".to_string(), false),
                ("one 2%".to_string(), false),
                ("two".to_string(), false),
                ("last".to_string(), true),
            ]
        );
    }

    /// Review of E1703: `run_with_lines` keeps the time limit of `run`, and
    /// its kill of the whole group.
    #[tokio::test]
    async fn e1703_the_time_limit_still_kills_a_tool_that_hands_its_lines() {
        let dir = tempfile::tempdir().expect("temp dir");
        let seen = std::sync::Arc::new(std::sync::Mutex::new(Vec::<String>::new()));
        let into = seen.clone();
        let script = "echo begun >&2; sleep 300 & echo $! > child.pid; wait";
        let started = std::time::Instant::now();
        let error = run_with_lines(
            &sh(),
            &["-c", script],
            dir.path(),
            &[],
            Duration::from_secs(1),
            Box::new(move |line| {
                if let Ok(mut seen) = into.lock() {
                    seen.push(line.to_string());
                }
            }),
        )
        .await
        .expect_err("the limit");
        assert_eq!(error.code, ErrorCode::ToolFailed);
        assert!(error.message.contains("did not end in 1 seconds"), "{}", error.message);
        assert!(started.elapsed() < Duration::from_secs(10), "it took {:?}", started.elapsed());
        assert_eq!(*seen.lock().expect("lock"), ["begun"]);
        let child: i32 = std::fs::read_to_string(dir.path().join("child.pid"))
            .expect("pid")
            .trim()
            .parse()
            .expect("a number");
        let mut gone = false;
        for _ in 0..100 {
            let alive = std::process::Command::new("kill")
                .args(["-0", &child.to_string()])
                .stderr(Stdio::null())
                .status()
                .expect("kill")
                .success();
            if !alive {
                gone = true;
                break;
            }
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
        assert!(gone, "the child {child} of the tool lived on");
    }
}
