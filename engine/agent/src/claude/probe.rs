//! P3.6 (lead). The limit probe: a one-shot `claude -p` that is asked
//! `/usage` (CONTRACTS-3.md section 17.1). It gives the text of the
//! `result` frame. `usage_text` reads the windows out of it.

use std::path::PathBuf;
use std::process::Stdio;
use std::time::Duration;

use pitwall_core::limits::AGENT_KILL_WAIT;
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio::process::Command;

/// What one probe is started with.
#[derive(Debug, Clone)]
pub struct ProbeSpec {
    /// The `claude` program, or a stand-in with its own first arguments.
    pub program: Vec<String>,
    /// An empty folder of the engine: `<root>/state/probe/`.
    pub folder: PathBuf,
    /// `CLAUDE_CONFIG_DIR`. `None`: the default folder, and the variable is not set.
    pub config_dir: Option<PathBuf>,
}

/// Why a probe gave no text.
#[derive(Debug, thiserror::Error)]
pub enum ProbeError {
    #[error("no program for the probe")]
    NoProgram,
    #[error("the probe did not start: {0}")]
    Spawn(std::io::Error),
    #[error("the probe gave no result in {0:?}")]
    Timeout(Duration),
    #[error("the probe ended with no result frame")]
    NoResult,
    #[error("the probe failed to read or write its pipes: {0}")]
    Io(std::io::Error),
}

/// The arguments after the program (section 17.1).
pub fn arguments() -> Vec<String> {
    [
        "-p",
        "--input-format",
        "stream-json",
        "--output-format",
        "stream-json",
        "--verbose",
        "--strict-mcp-config",
        "--setting-sources",
        "",
    ]
    .iter()
    .map(|arg| arg.to_string())
    .collect()
}

/// The one line on stdin.
pub const USAGE_LINE: &str = r#"{"type":"user","message":{"role":"user","content":[{"type":"text","text":"/usage"}]}}"#;

/// Runs one probe and gives the text of its `result` frame. The process is
/// the leader of its own group. At `wait` the group gets `SIGTERM`, then
/// `SIGKILL` after `AGENT_KILL_WAIT`: nothing of a probe outlives it.
pub async fn run(spec: &ProbeSpec, wait: Duration) -> Result<String, ProbeError> {
    let (program, first) = spec.program.split_first().ok_or(ProbeError::NoProgram)?;
    let mut command = Command::new(program);
    command
        .args(first)
        .args(arguments())
        .current_dir(&spec.folder)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .process_group(0)
        .kill_on_drop(true);
    // As for a chat (section 6.2): the settings of an agent that started the engine stay out.
    for (name, _) in std::env::vars_os() {
        let text = name.to_string_lossy();
        if text == "CLAUDECODE" || text.starts_with("CLAUDE_CODE_") {
            command.env_remove(&name);
        }
    }
    match &spec.config_dir {
        Some(dir) => command.env("CLAUDE_CONFIG_DIR", dir),
        None => command.env_remove("CLAUDE_CONFIG_DIR"),
    };
    let mut child = command.spawn().map_err(ProbeError::Spawn)?;
    let group = child.id().and_then(|pid| rustix::process::Pid::from_raw(pid as i32));
    let talk = async {
        if let Some(mut stdin) = child.stdin.take() {
            stdin.write_all(USAGE_LINE.as_bytes()).await.map_err(ProbeError::Io)?;
            stdin.write_all(b"\n").await.map_err(ProbeError::Io)?;
            // Dropped here: the end of stdin.
        }
        let stdout = child.stdout.take().ok_or(ProbeError::NoResult)?;
        let mut reader = BufReader::new(stdout);
        let mut line = Vec::new();
        loop {
            line.clear();
            // Bytes, not text: a line that is not UTF-8 is skipped, not the end of the probe.
            if reader.read_until(b'\n', &mut line).await.map_err(ProbeError::Io)? == 0 {
                break;
            }
            let Ok(frame) = serde_json::from_slice::<serde_json::Value>(&line) else {
                continue;
            };
            if frame["type"] == "result" {
                return Ok(frame["result"].as_str().unwrap_or_default().to_string());
            }
        }
        Err(ProbeError::NoResult)
    };
    let answer = match tokio::time::timeout(wait, talk).await {
        Ok(answer) => answer,
        Err(_) => Err(ProbeError::Timeout(wait)),
    };
    // A probe that gave its result ends by itself. Whatever is left of its
    // group goes: `SIGTERM`, then `SIGKILL` for a member that is still there
    // after `AGENT_KILL_WAIT`, as for a chat (section 6.2).
    if let Some(group) = group {
        let _ = rustix::process::kill_process_group(group, rustix::process::Signal::TERM);
        let _ = tokio::time::timeout(AGENT_KILL_WAIT, child.wait()).await;
        let deadline = tokio::time::Instant::now() + AGENT_KILL_WAIT;
        while rustix::process::test_kill_process_group(group).is_ok() && tokio::time::Instant::now() < deadline {
            tokio::time::sleep(std::time::Duration::from_millis(50)).await;
        }
        if rustix::process::test_kill_process_group(group).is_ok() {
            let _ = rustix::process::kill_process_group(group, rustix::process::Signal::KILL);
        }
        let _ = child.wait().await;
    }
    answer
}

#[cfg(test)]
mod tests {
    use super::*;

    fn spec(script: &str) -> (tempfile::TempDir, ProbeSpec) {
        let dir = tempfile::tempdir().expect("a temp folder");
        let spec = ProbeSpec {
            program: vec!["/bin/sh".into(), "-c".into(), script.into(), "probe".into()],
            folder: dir.path().to_path_buf(),
            config_dir: None,
        };
        (dir, spec)
    }

    #[tokio::test]
    async fn lead_probe_gives_the_text_of_the_result_frame() {
        let (_dir, spec) =
            spec(r#"read line; echo '{"type":"system"}'; echo 'not json'; echo '{"type":"result","result":"Current week: 3% used"}'"#);
        assert_eq!(
            run(&spec, Duration::from_secs(10)).await.expect("a result"),
            "Current week: 3% used"
        );
    }

    #[tokio::test]
    async fn lead_probe_with_no_result_frame_fails() {
        let (_dir, spec) = spec(r#"read line; echo '{"type":"system"}'"#);
        assert!(matches!(run(&spec, Duration::from_secs(10)).await, Err(ProbeError::NoResult)));
    }

    #[tokio::test]
    async fn lead_probe_skips_a_line_that_is_not_utf8() {
        let (_dir, spec) = spec(r#"read line; printf '\377\376 not text\n'; echo '{"type":"result","result":"ok"}'"#);
        assert_eq!(run(&spec, Duration::from_secs(10)).await.expect("a result"), "ok");
    }

    #[tokio::test]
    async fn lead_probe_leaves_no_member_that_ignores_sigterm() {
        let (dir, spec) = spec(r#"read line; (trap '' TERM; sleep 60) & echo $! > child; echo '{"type":"result","result":"ok"}'"#);
        assert_eq!(run(&spec, Duration::from_secs(10)).await.expect("a result"), "ok");
        let child: i32 = std::fs::read_to_string(dir.path().join("child"))
            .expect("the child")
            .trim()
            .parse()
            .expect("a pid");
        tokio::time::sleep(Duration::from_millis(200)).await;
        let alive = rustix::process::Pid::from_raw(child).is_some_and(|pid| rustix::process::test_kill_process(pid).is_ok());
        assert!(!alive, "a member of the group that ignores SIGTERM outlived the probe");
    }

    #[tokio::test]
    async fn lead_probe_that_hangs_is_stopped_with_its_child() {
        let (dir, spec) = spec(r#"sleep 30 & echo $! > child; wait"#);
        let started = std::time::Instant::now();
        assert!(matches!(run(&spec, Duration::from_millis(500)).await, Err(ProbeError::Timeout(_))));
        assert!(started.elapsed() < Duration::from_secs(5));
        let child: i32 = std::fs::read_to_string(dir.path().join("child"))
            .expect("the child")
            .trim()
            .parse()
            .expect("a pid");
        tokio::time::sleep(Duration::from_millis(200)).await;
        let alive = rustix::process::Pid::from_raw(child).is_some_and(|pid| rustix::process::test_kill_process(pid).is_ok());
        assert!(!alive, "the child of the probe outlived it");
    }
}
