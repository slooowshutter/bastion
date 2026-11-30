//! Acceptance tests of card E3: one process on a pseudo terminal.
//! CONTRACTS.md section 7.2. Every test starts real processes.

use std::path::PathBuf;
use std::time::{Duration, Instant};

use bastion_term::procinfo;
use bastion_term::pty::{ExitStatus, Pty, PtyReader, SpawnSpec};

const PATH: &str = "/usr/bin:/bin:/usr/sbin:/sbin";
/// The laptop can be very busy. No test waits longer than this for one step.
const PATIENCE: Duration = Duration::from_secs(30);

fn sh(script: &str) -> SpawnSpec {
    SpawnSpec {
        argv: vec!["/bin/sh".into(), "-c".into(), script.into()],
        cwd: std::env::temp_dir(),
        env: vec![("PATH".into(), PATH.into())],
        cols: 80,
        rows: 24,
    }
}

/// Reads until `needle` is in the output, and returns all output so far.
async fn read_until(reader: &mut PtyReader, seen: &mut Vec<u8>, needle: &str) -> String {
    let deadline = Instant::now() + PATIENCE;
    let mut buf = [0u8; 4096];
    loop {
        let text = String::from_utf8_lossy(seen).to_string();
        if text.contains(needle) {
            return text;
        }
        let left = deadline.saturating_duration_since(Instant::now());
        match tokio::time::timeout(left, reader.read(&mut buf)).await {
            Ok(Ok(0)) => panic!("the output ended before {needle:?}. Output: {text:?}"),
            Ok(Ok(n)) => seen.extend_from_slice(&buf[..n]),
            Ok(Err(e)) => panic!("read failed: {e}. Output: {text:?}"),
            Err(_) => panic!("no {needle:?} in {PATIENCE:?}. Output: {text:?}"),
        }
    }
}

/// Reads to the end of the output.
async fn read_all(reader: &mut PtyReader) -> String {
    let mut seen = Vec::new();
    let mut buf = [0u8; 4096];
    loop {
        match tokio::time::timeout(PATIENCE, reader.read(&mut buf))
            .await
            .expect("the output never ended")
        {
            Ok(0) => return String::from_utf8_lossy(&seen).to_string(),
            Ok(n) => seen.extend_from_slice(&buf[..n]),
            Err(e) => panic!("read failed: {e}"),
        }
    }
}

/// True when the process is gone. A zombie that nobody waits for counts as
/// alive, so this polls for a while.
async fn gone(pid: u32) -> bool {
    for _ in 0..100 {
        if procinfo::start_time(pid).is_err() {
            return true;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    false
}

fn pid_after(text: &str, mark: &str) -> u32 {
    let rest = &text[text.find(mark).unwrap_or_else(|| panic!("no {mark} in {text:?}")) + mark.len()..];
    rest.chars()
        .take_while(char::is_ascii_digit)
        .collect::<String>()
        .parse()
        .unwrap_or_else(|_| panic!("no number after {mark} in {text:?}"))
}

#[tokio::test(flavor = "multi_thread")]
async fn e03_exit_code() {
    let (mut reader, _writer, mut control) = Pty::spawn(&sh("exit 7")).expect("spawn").split();
    assert_eq!(
        tokio::time::timeout(PATIENCE, control.wait()).await.expect("wait").expect("status"),
        ExitStatus::Code(7)
    );
    assert_eq!(
        control.wait().await.expect("a second wait"),
        ExitStatus::Code(7),
        "wait twice gives the same status"
    );
    assert_eq!(read_all(&mut reader).await, "");
}

#[tokio::test(flavor = "multi_thread")]
async fn e03_exit_by_signal_has_the_signal_name() {
    let (_reader, _writer, mut control) = Pty::spawn(&sh("kill -TERM $$")).expect("spawn").split();
    assert_eq!(
        tokio::time::timeout(PATIENCE, control.wait()).await.expect("wait").expect("status"),
        ExitStatus::Signal("SIGTERM".into())
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn e03_output_is_read_to_the_end() {
    let (mut reader, _writer, mut control) = Pty::spawn(&sh("printf 'hello %s\\n' bastion; exit 0")).expect("spawn").split();
    assert_eq!(
        read_all(&mut reader).await,
        "hello bastion\r\n",
        "a terminal turns a line feed into CR LF"
    );
    assert_eq!(control.wait().await.expect("status"), ExitStatus::Code(0));
}

#[tokio::test(flavor = "multi_thread")]
async fn e03_input_reaches_the_process() {
    let (mut reader, mut writer, mut control) = Pty::spawn(&sh("read line; echo got:$line")).expect("spawn").split();
    writer.write_all(b"ping\n").await.expect("write");
    let mut seen = Vec::new();
    read_until(&mut reader, &mut seen, "got:ping").await;
    assert_eq!(
        tokio::time::timeout(PATIENCE, control.wait()).await.expect("wait").expect("status"),
        ExitStatus::Code(0)
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn e03_size_at_the_start_and_after_a_resize() {
    let mut spec = sh("stty size; read line; stty size; read line");
    spec.cols = 120;
    spec.rows = 40;
    let (mut reader, mut writer, _control) = Pty::spawn(&spec).expect("spawn").split();
    let mut seen = Vec::new();
    read_until(&mut reader, &mut seen, "40 120").await;
    writer.resize(100, 30).expect("resize");
    writer.write_all(b"\n").await.expect("write");
    read_until(&mut reader, &mut seen, "30 100").await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e03_own_session_group_and_controlling_terminal() {
    let (mut reader, _writer, control) = Pty::spawn(&sh("echo pgid:$(ps -o pgid= -p $$ | tr -d ' '); echo tty:$(tty); read line"))
        .expect("spawn")
        .split();
    let mut seen = Vec::new();
    let text = read_until(&mut reader, &mut seen, "tty:").await;
    let text = read_until(&mut reader, &mut seen, "\n").await + &text;
    let identity = control.identity();
    assert_eq!(pid_after(&text, "pgid:"), identity.pid, "the process leads its own process group");
    assert!(text.contains("tty:/dev/"), "the process has a controlling terminal: {text:?}");
    assert_eq!(
        identity.start_time,
        procinfo::start_time(identity.pid).expect("start time"),
        "the identity holds the start time"
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn e03_environment_and_folder_are_exactly_the_spec() {
    let dir = tempfile::tempdir().expect("temp dir");
    let mut spec = sh("pwd; env; exit 0");
    spec.cwd = dir.path().to_path_buf();
    spec.env.push(("BASTION_TEST".into(), "yes".into()));
    let (mut reader, _writer, _control) = Pty::spawn(&spec).expect("spawn").split();
    let text = read_all(&mut reader).await;
    let real = dir.path().canonicalize().expect("canonical path");
    assert!(
        text.contains(real.to_str().expect("utf-8 path")),
        "pwd is the folder of the spec: {text:?}"
    );
    assert!(text.contains("BASTION_TEST=yes"));
    assert!(!text.contains("HOME="), "the environment of the test process leaked in: {text:?}");
    assert!(!text.contains("CARGO"), "the environment of the test process leaked in: {text:?}");
}

#[tokio::test(flavor = "multi_thread")]
async fn e03_spawn_errors_name_the_cause() {
    let mut empty = sh("exit 0");
    empty.argv.clear();
    assert!(Pty::spawn(&empty).is_err(), "an empty argv");

    let mut missing = sh("exit 0");
    missing.argv = vec!["/nonexistent/bastion-no-such-program".into()];
    assert!(Pty::spawn(&missing).is_err(), "a program that does not exist");

    let mut no_dir = sh("exit 0");
    no_dir.cwd = PathBuf::from("/nonexistent/bastion-no-such-folder");
    assert!(Pty::spawn(&no_dir).is_err(), "a folder that does not exist");
}

#[tokio::test(flavor = "multi_thread")]
async fn e03_stop_ends_a_process_that_obeys_the_interrupt() {
    let (mut reader, _writer, mut control) = Pty::spawn(&sh("trap 'exit 3' INT; echo ready; while :; do sleep 0.1; done"))
        .expect("spawn")
        .split();
    let mut seen = Vec::new();
    read_until(&mut reader, &mut seen, "ready").await;
    let started = Instant::now();
    let status = tokio::time::timeout(PATIENCE, control.stop(Duration::from_secs(10)))
        .await
        .expect("stop")
        .expect("status");
    assert_eq!(status, ExitStatus::Code(3), "the interrupt reached the process");
    assert!(
        started.elapsed() < Duration::from_secs(8),
        "stop did not go on at once when the process ended: {:?}",
        started.elapsed()
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn e03_stop_kills_a_process_that_ignores_every_signal() {
    let (mut reader, _writer, mut control) = Pty::spawn(&sh("trap '' INT TERM HUP; echo ready; while :; do sleep 0.1; done"))
        .expect("spawn")
        .split();
    let mut seen = Vec::new();
    read_until(&mut reader, &mut seen, "ready").await;
    let pid = control.identity().pid;
    let step = Duration::from_millis(300);
    let started = Instant::now();
    let status = tokio::time::timeout(PATIENCE, control.stop(step))
        .await
        .expect("stop")
        .expect("status");
    assert_eq!(status, ExitStatus::Signal("SIGKILL".into()));
    assert!(
        started.elapsed() >= step * 2,
        "kill came before the two waits: {:?}",
        started.elapsed()
    );
    assert!(
        started.elapsed() < step * 3 + Duration::from_secs(10),
        "stop has an upper bound of about three waits: {:?}",
        started.elapsed()
    );
    assert!(gone(pid).await, "the process is still there");
}

#[tokio::test(flavor = "multi_thread")]
async fn e03_stop_ends_a_child_of_a_child() {
    // The shell starts a second shell, and that one starts sleep.
    let script = "sh -c 'sleep 300 & echo inner:$!; wait' & echo outer:$!; wait";
    let (mut reader, _writer, mut control) = Pty::spawn(&sh(script)).expect("spawn").split();
    let mut seen = Vec::new();
    read_until(&mut reader, &mut seen, "inner:").await;
    let text = read_until(&mut reader, &mut seen, "outer:").await;
    // Both lines are whole only after one more read of the line end.
    tokio::time::sleep(Duration::from_millis(200)).await;
    let (inner, outer) = (pid_after(&text, "inner:"), pid_after(&text, "outer:"));
    tokio::time::timeout(PATIENCE, control.stop(Duration::from_millis(500)))
        .await
        .expect("stop")
        .expect("status");
    assert!(gone(outer).await, "the child is still there");
    assert!(gone(inner).await, "the child of the child is still there");
}

#[tokio::test(flavor = "multi_thread")]
async fn e03_stop_ends_a_job_in_its_own_process_group() {
    // `set -m` is job control: the background job gets its own process
    // group, as in an interactive shell. A signal to the group of the shell
    // does not reach it.
    let (mut reader, _writer, mut control) = Pty::spawn(&sh("set -m; sleep 300 & echo job:$!; wait")).expect("spawn").split();
    let mut seen = Vec::new();
    let text = read_until(&mut reader, &mut seen, "job:").await;
    let text = read_until(&mut reader, &mut seen, "\n").await + &text;
    let job = pid_after(&text, "job:");
    tokio::time::timeout(PATIENCE, control.stop(Duration::from_millis(500)))
        .await
        .expect("stop")
        .expect("status");
    assert!(gone(job).await, "the job in its own process group is still there");
}

#[tokio::test(flavor = "multi_thread")]
async fn e03_stop_after_the_end_returns_the_status() {
    let (_reader, _writer, mut control) = Pty::spawn(&sh("exit 5")).expect("spawn").split();
    assert_eq!(
        tokio::time::timeout(PATIENCE, control.wait()).await.expect("wait").expect("status"),
        ExitStatus::Code(5)
    );
    assert_eq!(control.stop(Duration::from_millis(100)).await.expect("stop"), ExitStatus::Code(5));
}

/// The stop sequence must end the process and return also when the list of
/// the terminal cannot be read: the process that `spawn` started is always
/// one of the recorded processes (CONTRACTS.md section 7.2).
#[tokio::test(flavor = "multi_thread")]
async fn e03_stop_returns_when_the_process_list_cannot_be_read() {
    let (mut reader, _writer, mut control) = Pty::spawn(&sh("trap '' INT TERM HUP; echo ready; while :; do sleep 0.1; done"))
        .expect("spawn")
        .split();
    let mut seen = Vec::new();
    read_until(&mut reader, &mut seen, "ready").await;
    let pid = control.identity().pid;
    control.use_ps_program("/nonexistent/ps");
    let step = Duration::from_millis(300);
    let status = tokio::time::timeout(step * 3 + Duration::from_secs(8), control.stop(step))
        .await
        .expect("stop returns with no list of the terminal")
        .expect("status");
    assert_eq!(status, ExitStatus::Signal("SIGKILL".into()));
    assert!(gone(pid).await, "the process is still there");
}
