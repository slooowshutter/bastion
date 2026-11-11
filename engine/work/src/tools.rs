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
    let name = program
        .file_name()
        .map_or_else(|| program.display().to_string(), |n| n.to_string_lossy().to_string());
    let what = format!("{name} {}", args.first().copied().unwrap_or(""));
    let mut child = tokio::process::Command::new(program)
        .args(args)
        .current_dir(cwd)
        .envs(env.iter().map(|(key, value)| (key.as_str(), value.as_str())))
        .env("GIT_TERMINAL_PROMPT", "0")
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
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
    let work = async {
        // Both pipes are read while the tool runs: a full pipe would stop it.
        let (out, err, status) = tokio::join!(read_end(stdout), read_end(stderr), child.wait());
        (out, err, status)
    };
    match tokio::time::timeout(timeout, work).await {
        Ok((stdout, stderr, status)) => {
            let status = status.map_err(|error| EngineError::new(ErrorCode::ToolFailed, format!("{what}: {error}")))?;
            Ok(ToolRun {
                status: status.code(),
                stdout,
                stderr,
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

/// Reads a pipe to its end and keeps the last `TOOL_OUTPUT_MAX_BYTES`.
async fn read_end(pipe: Option<impl tokio::io::AsyncRead + Unpin>) -> String {
    let Some(mut pipe) = pipe else { return String::new() };
    let mut kept: Vec<u8> = Vec::new();
    let mut buf = [0u8; 8192];
    loop {
        match pipe.read(&mut buf).await {
            Ok(0) => break,
            Ok(n) => {
                kept.extend_from_slice(&buf[..n]);
                if kept.len() > 2 * TOOL_OUTPUT_MAX_BYTES {
                    kept.drain(..kept.len() - TOOL_OUTPUT_MAX_BYTES);
                }
            }
            Err(error) => {
                tracing::warn!(%error, "the output of a tool could not be read to its end");
                break;
            }
        }
    }
    if kept.len() > TOOL_OUTPUT_MAX_BYTES {
        kept.drain(..kept.len() - TOOL_OUTPUT_MAX_BYTES);
    }
    String::from_utf8_lossy(&kept).to_string()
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
