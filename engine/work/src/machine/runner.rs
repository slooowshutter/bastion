//! Card E1903. How the engine runs the programs of its machine for the
//! health, the restart and "Keep this Mac awake" (CONTRACTS-8.md 19.2 to
//! 19.5). A test gives its own runner, so no test reads the Mac it runs on,
//! holds it awake, or restarts it.

use std::future::Future;
use std::pin::Pin;
use std::process::Stdio;
use std::time::Duration;

use bastion_core::EngineError;
use bastion_core::limits::MACHINE_READ_TIMEOUT;

/// `caffeinate`: `-i` stops idle sleep only, so the screen still turns off
/// and locks; `-w` ends it with the engine. Never `-d`.
pub(crate) const CAFFEINATE: &str = "/usr/bin/caffeinate";

/// What one run printed, and how it ended.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Ran {
    /// `None`: it ended by a signal.
    pub code: Option<i32>,
    pub stdout: String,
    pub stderr: String,
}

impl Ran {
    pub fn ok(&self) -> bool {
        self.code == Some(0)
    }
}

pub type RunFuture<'a> = Pin<Box<dyn Future<Output = Result<Ran, EngineError>> + Send + 'a>>;

/// A `caffeinate` that runs. It ends when it is dropped.
pub trait AwakeHold: Send {
    /// Still runs.
    fn alive(&mut self) -> bool;
}

/// The programs of the machine, as the engine runs them.
pub trait MachineRunner: Send + Sync {
    /// "macos" or "linux": what the engine reads, and whether it may hold or
    /// restart the machine.
    fn os(&self) -> &'static str;

    /// Runs `program` with `args`, its standard input closed, for at most
    /// `MACHINE_READ_TIMEOUT`.
    fn run<'a>(&'a self, program: &'a str, args: &'a [String]) -> RunFuture<'a> {
        self.run_for(program, args, MACHINE_READ_TIMEOUT)
    }

    /// `run`, for at most `wait`.
    fn run_for<'a>(&'a self, program: &'a str, args: &'a [String], wait: Duration) -> RunFuture<'a>;

    /// Reads a text file of the system (`/proc/stat` on Linux).
    fn read(&self, path: &'static str) -> RunFuture<'_>;

    /// Starts `caffeinate -i -w <pid>`.
    fn hold_awake(&self, pid: u32) -> Result<Box<dyn AwakeHold>, EngineError>;
}

/// The runner of the engine: the real programs.
pub(crate) struct SystemRunner;

impl MachineRunner for SystemRunner {
    fn os(&self) -> &'static str {
        std::env::consts::OS
    }

    fn run_for<'a>(&'a self, program: &'a str, args: &'a [String], wait: Duration) -> RunFuture<'a> {
        Box::pin(async move {
            let child = tokio::process::Command::new(program)
                .args(args)
                .stdin(Stdio::null())
                .stdout(Stdio::piped())
                .stderr(Stdio::piped())
                .kill_on_drop(true)
                .spawn()
                .map_err(|error| EngineError::internal(&format!("starting {program}"), error))?;
            let output = tokio::time::timeout(wait, child.wait_with_output())
                .await
                .map_err(|_| EngineError::internal(&format!("running {program}"), "it did not end in time"))?
                .map_err(|error| EngineError::internal(&format!("running {program}"), error))?;
            Ok(Ran {
                code: output.status.code(),
                stdout: String::from_utf8_lossy(&output.stdout).into_owned(),
                stderr: String::from_utf8_lossy(&output.stderr).into_owned(),
            })
        })
    }

    fn read(&self, path: &'static str) -> RunFuture<'_> {
        Box::pin(async move {
            let text = tokio::fs::read_to_string(path)
                .await
                .map_err(|error| EngineError::internal(&format!("reading {path}"), error))?;
            Ok(Ran {
                code: Some(0),
                stdout: text,
                stderr: String::new(),
            })
        })
    }

    fn hold_awake(&self, pid: u32) -> Result<Box<dyn AwakeHold>, EngineError> {
        let child = tokio::process::Command::new(CAFFEINATE)
            .args(["-i", "-w", &pid.to_string()])
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .kill_on_drop(true)
            .spawn()
            .map_err(|error| EngineError::internal("starting caffeinate", error))?;
        Ok(Box::new(Caffeinate { child }))
    }
}

struct Caffeinate {
    child: tokio::process::Child,
}

impl AwakeHold for Caffeinate {
    fn alive(&mut self) -> bool {
        match self.child.try_wait() {
            Ok(None) => true,
            Ok(Some(status)) => {
                tracing::warn!(%status, "caffeinate ended by itself");
                false
            }
            Err(error) => {
                tracing::warn!(%error, "caffeinate could not be asked whether it runs");
                false
            }
        }
    }
}

/// A runner of a test: answers from a script, and writes down each run and
/// each hold.
#[cfg(test)]
pub(crate) mod fake {
    use std::collections::HashMap;
    use std::sync::atomic::{AtomicBool, Ordering};
    use std::sync::{Arc, Mutex};

    use super::*;

    #[derive(Default)]
    pub(crate) struct FakeRunner {
        pub os: &'static str,
        /// The answer to a program, by its path; none: the program is missing.
        pub answers: Mutex<HashMap<String, Ran>>,
        /// Each run and hold, in order: "osascript -e …", "hold 42", "stop".
        pub log: Arc<Mutex<Vec<String>>>,
        /// The holds that run now.
        pub holding: Arc<AtomicBool>,
    }

    impl FakeRunner {
        pub fn mac() -> FakeRunner {
            FakeRunner {
                os: "macos",
                ..Default::default()
            }
        }

        pub fn answer(&self, program: &str, ran: Ran) {
            self.answers.lock().expect("answers").insert(program.to_string(), ran);
        }

        pub fn said(&self, program: &str, code: i32, stdout: &str, stderr: &str) {
            self.answer(
                program,
                Ran {
                    code: Some(code),
                    stdout: stdout.to_string(),
                    stderr: stderr.to_string(),
                },
            );
        }

        pub fn log(&self) -> Vec<String> {
            self.log.lock().expect("log").clone()
        }
    }

    impl MachineRunner for FakeRunner {
        fn os(&self) -> &'static str {
            self.os
        }

        fn run_for<'a>(&'a self, program: &'a str, args: &'a [String], _wait: Duration) -> RunFuture<'a> {
            Box::pin(async move {
                let name = program.rsplit('/').next().unwrap_or(program);
                self.log.lock().expect("log").push(format!("{name} {}", args.join(" ")));
                self.answers
                    .lock()
                    .expect("answers")
                    .get(program)
                    .cloned()
                    .ok_or_else(|| EngineError::not_found(format!("no {program} in this test")))
            })
        }

        fn read(&self, path: &'static str) -> RunFuture<'_> {
            Box::pin(async move {
                self.answers
                    .lock()
                    .expect("answers")
                    .get(path)
                    .cloned()
                    .ok_or_else(|| EngineError::not_found(format!("no {path} in this test")))
            })
        }

        fn hold_awake(&self, pid: u32) -> Result<Box<dyn AwakeHold>, EngineError> {
            self.log.lock().expect("log").push(format!("hold caffeinate -i -w {pid}"));
            self.holding.store(true, Ordering::SeqCst);
            Ok(Box::new(FakeHold {
                log: self.log.clone(),
                holding: self.holding.clone(),
            }))
        }
    }

    struct FakeHold {
        log: Arc<Mutex<Vec<String>>>,
        holding: Arc<AtomicBool>,
    }

    impl AwakeHold for FakeHold {
        fn alive(&mut self) -> bool {
            true
        }
    }

    impl Drop for FakeHold {
        fn drop(&mut self) {
            self.holding.store(false, Ordering::SeqCst);
            if let Ok(mut log) = self.log.lock() {
                log.push("stop caffeinate".to_string());
            }
        }
    }
}
