//! The lead's. Runs `git` and `gh` (CONTRACTS-2.md section 5: the limits
//! `TOOL_TIMEOUT` and `TOOL_OUTPUT_MAX_BYTES`, and section 7 for the
//! environment).

use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::time::Duration;

use pitwall_core::EngineError;
use pitwall_core::limits::TOOL_OUTPUT_MAX_BYTES;
use pitwall_protocol::pb::ErrorCode;
use tokio::io::AsyncReadExt;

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

/// Runs `program` with `args` in `cwd`, with the environment of the engine
/// plus `env` plus `GIT_TERMINAL_PROMPT=0`, and no input. The tool never asks
/// a question: there is nobody to answer.
///
/// At `timeout` the whole process group of the tool is killed, and the error
/// is `TOOL_FAILED`. A program that cannot start is `TOOL_FAILED` too, with
/// the cause.
pub async fn run(program: &Path, args: &[&str], cwd: &Path, env: &[(String, String)], timeout: Duration) -> Result<ToolRun, EngineError> {
    run_with(program, args, cwd, env, timeout, None).await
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
    run_with(program, args, cwd, env, timeout, Some(out)).await
}

async fn run_with(
    program: &Path,
    args: &[&str],
    cwd: &Path,
    env: &[(String, String)],
    timeout: Duration,
    to_file: Option<&Path>,
) -> Result<ToolRun, EngineError> {
    let name = program
        .file_name()
        .map_or_else(|| program.display().to_string(), |n| n.to_string_lossy().to_string());
    let what = format!("{name} {}", args.first().copied().unwrap_or(""));
    let stdout_to = match to_file {
        Some(path) => {
            Stdio::from(std::fs::File::create(path).map_err(|error| EngineError::internal("the file for the output of a tool", error))?)
        }
        None => Stdio::piped(),
    };
    let mut child = tokio::process::Command::new(program)
        .args(args)
        .current_dir(cwd)
        .envs(env.iter().map(|(key, value)| (key.as_str(), value.as_str())))
        .env("GIT_TERMINAL_PROMPT", "0")
        .stdin(Stdio::null())
        .stdout(stdout_to)
        .stderr(Stdio::piped())
        // Its own group, so that a timeout also ends what the tool started
        // (`gh` runs `git`).
        .process_group(0)
        .kill_on_drop(true)
        .spawn()
        .map_err(|error| EngineError::new(ErrorCode::ToolFailed, format!("{what} did not start: {error}")))?;
    let pid = child.id();
    let stdout = child.stdout.take();
    let stderr = child.stderr.take();
    // Both pipes are read while the tool runs: a full pipe would stop it.
    // The readers are tasks of their own that fill a shared buffer, because
    // the end of the tool is not the end of its pipes: a process that it left
    // behind (ssh keeps one for its shared connection) can hold them open.
    let (out, err) = (Kept::default(), Kept::default());
    let readers = [
        tokio::spawn(read_end(stdout, out.clone())),
        tokio::spawn(read_end(stderr, err.clone())),
    ];
    let ended = tokio::time::timeout(timeout, child.wait()).await;
    if ended.is_ok() {
        // The tool ended. Its output gets `TOOL_DRAIN` more to arrive.
        let all = async {
            for reader in &readers {
                while !reader.is_finished() {
                    tokio::time::sleep(Duration::from_millis(5)).await;
                }
            }
        };
        let _ = tokio::time::timeout(pitwall_core::limits::TOOL_DRAIN, all).await;
    }
    for reader in &readers {
        reader.abort();
    }
    match ended {
        Ok(status) => {
            let status = status.map_err(|error| EngineError::new(ErrorCode::ToolFailed, format!("{what}: {error}")))?;
            Ok(ToolRun {
                status: status.code(),
                stdout: text_of(&out),
                stderr: text_of(&err),
            })
        }
        Err(_) => {
            if let Some(group) = pid.and_then(|pid| rustix::process::Pid::from_raw(pid as i32))
                && let Err(error) = rustix::process::kill_process_group(group, rustix::process::Signal::KILL)
            {
                tracing::warn!(%error, tool = %what, "the tool could not be killed at its time limit");
            }
            Err(EngineError::new(
                ErrorCode::ToolFailed,
                format!("{what} did not end in {} seconds", timeout.as_secs()),
            ))
        }
    }
}

/// The end of what a pipe gave. The reader and `run` share it, so that a
/// reader that is stopped loses nothing of what it read.
type Kept = std::sync::Arc<std::sync::Mutex<Vec<u8>>>;

fn text_of(kept: &Kept) -> String {
    match kept.lock() {
        Ok(bytes) => String::from_utf8_lossy(&bytes[bytes.len().saturating_sub(TOOL_OUTPUT_MAX_BYTES)..]).to_string(),
        // A reader cannot panic with the lock held: it only copies bytes.
        Err(_) => String::new(),
    }
}

/// Reads a pipe to its end into `kept`, which never holds much more than
/// `TOOL_OUTPUT_MAX_BYTES`: the start of a long output is dropped.
async fn read_end(pipe: Option<impl tokio::io::AsyncRead + Unpin>, kept: Kept) {
    let Some(mut pipe) = pipe else { return };
    let mut buf = [0u8; 8192];
    loop {
        match pipe.read(&mut buf).await {
            Ok(0) => break,
            Ok(n) => {
                let Ok(mut bytes) = kept.lock() else { break };
                bytes.extend_from_slice(&buf[..n]);
                if bytes.len() > 2 * TOOL_OUTPUT_MAX_BYTES {
                    let cut = bytes.len() - TOOL_OUTPUT_MAX_BYTES;
                    bytes.drain(..cut);
                }
            }
            Err(error) => {
                tracing::warn!(%error, "the output of a tool could not be read to its end");
                break;
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sh() -> PathBuf {
        PathBuf::from("/bin/sh")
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
}
