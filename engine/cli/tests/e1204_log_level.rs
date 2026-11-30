//! Card E1204: the kept log level of the real `bastiond` (CONTRACTS-12.md
//! 10.2). The engine applies the level kept in `log_setting` at its start,
//! through the reload handle of its filter; `BASTION_LOG` in the
//! environment still wins at the start.

use std::path::Path;
use std::process::{Child, Command, Stdio};
use std::time::{Duration, Instant};

use bastion_core::Paths;
use bastion_store::Store;

const ENGINE: &str = env!("CARGO_BIN_EXE_bastiond");
const TOOL: &str = env!("CARGO_BIN_EXE_bastion");

/// An INFO line that the engine writes once it started, after the kept
/// level applies (`bastiond.rs`).
const RUNS: &str = "the engine runs";

/// Stops the engine also when the test fails.
struct Running(Child);

impl Drop for Running {
    fn drop(&mut self) {
        let _ = self.0.kill();
        let _ = self.0.wait();
    }
}

fn start(root: &Path, bastion_log: Option<&str>) -> Running {
    let mut command = Command::new(ENGINE);
    command
        .args(["--role", "local", "--name", "E1204 test", "--root"])
        .arg(root)
        .env("SHELL", "/bin/sh")
        .env_remove("BASTION_LOG")
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    if let Some(level) = bastion_log {
        command.env("BASTION_LOG", level);
    }
    let running = Running(command.spawn().expect("bastiond starts"));
    let started = Instant::now();
    while !Command::new(TOOL)
        .arg("--root")
        .arg(root)
        .args(["term", "list"])
        .output()
        .expect("the tool")
        .status
        .success()
    {
        assert!(
            started.elapsed() < Duration::from_secs(60),
            "the engine was not ready in 60 seconds"
        );
        std::thread::sleep(Duration::from_millis(20));
    }
    running
}

fn runs_lines(paths: &Paths) -> usize {
    std::fs::read_to_string(paths.log_file()).expect("the log").matches(RUNS).count()
}

#[test]
fn e1204_the_kept_level_applies_at_the_start_and_bastion_log_wins() {
    let root = tempfile::Builder::new().prefix("pw1204").tempdir_in("/tmp").expect("temp dir");
    let paths = Paths::new(root.path());
    std::fs::create_dir_all(paths.state()).expect("state");
    Store::open(&paths.store(), 1)
        .expect("the store")
        .set_log_settings(&[("level".to_string(), "warn".to_string())])
        .expect("the kept level");

    let engine = start(root.path(), None);
    assert_eq!(runs_lines(&paths), 0, "the kept level is warn: no INFO line after the start");
    drop(engine);

    let engine = start(root.path(), Some("info"));
    assert_eq!(runs_lines(&paths), 1, "BASTION_LOG wins at the start");
    drop(engine);
}
