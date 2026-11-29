//! Shared by the tests of the lead for the session (E6) and resume (E7).
#![allow(dead_code)]

use std::path::Path;
use std::time::{Duration, Instant};

use bastion_term::bytelog::LogLimits;
use bastion_term::pty::SpawnSpec;
use bastion_term::session::{SessionOptions, State, TerminalSession};

/// The laptop can be very busy. No test waits longer than this for one step.
pub const PATIENCE: Duration = Duration::from_secs(30);

pub fn sh(script: &str) -> SpawnSpec {
    SpawnSpec {
        argv: vec!["/bin/sh".into(), "-c".into(), script.into()],
        cwd: std::env::temp_dir(),
        env: vec![("PATH".into(), "/usr/bin:/bin:/usr/sbin:/sbin".into())],
        cols: 80,
        rows: 24,
    }
}

pub fn options() -> SessionOptions {
    SessionOptions {
        step_wait: Duration::from_millis(300),
        ..SessionOptions::default()
    }
}

pub fn small_log() -> SessionOptions {
    SessionOptions {
        log: LogLimits {
            segment_bytes: 1_000,
            day_limit_bytes: 10_000,
        },
        ..options()
    }
}

pub async fn start(script: &str, dir: &Path) -> TerminalSession {
    TerminalSession::start(sh(script), dir, None, options())
        .await
        .expect("the session starts")
}

/// Every byte of the log from `from` to its current end.
pub fn log_from(session: &TerminalSession, from: u64) -> Vec<u8> {
    let reader = session.log();
    let end = reader.end();
    let mut out = Vec::new();
    let mut at = from;
    let mut buf = vec![0u8; 64 * 1024];
    while at < end {
        let n = reader.read(at, &mut buf).expect("the log reads");
        assert!(n > 0, "the log returned nothing at {at}, before its end {end}");
        out.extend_from_slice(&buf[..n]);
        at += n as u64;
    }
    out
}

pub fn log_text(session: &TerminalSession) -> String {
    String::from_utf8_lossy(&log_from(session, 0)).to_string()
}

/// Waits until the log holds `needle`, and returns the log as text.
pub async fn wait_for(session: &TerminalSession, needle: &str) -> String {
    let deadline = Instant::now() + PATIENCE;
    loop {
        let text = log_text(session);
        if text.contains(needle) {
            return text;
        }
        assert!(Instant::now() < deadline, "no {needle:?} in the log after {PATIENCE:?}: {text:?}");
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
}

pub async fn wait_exited(session: &TerminalSession) {
    let mut status = session.status();
    tokio::time::timeout(PATIENCE, status.wait_for(|s| s.state == State::Exited))
        .await
        .expect("the process ends in time")
        .expect("the status channel");
}
