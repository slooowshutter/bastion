//! Card E10. The terminals of one engine, the commands, the `host` stream
//! and the state file. CONTRACTS.md section 8.

use std::time::Duration;

use pitwall_core::{EngineError, Paths, limits, not_built};
use pitwall_protocol::pb;
use tokio::sync::broadcast;

use crate::session::{SessionOptions, TerminalSession};

/// Settings of a registry. Tests use a temporary root and `/bin/sh`.
#[derive(Debug, Clone)]
pub struct RegistryOptions {
    pub paths: Paths,
    /// The program of a new terminal, with its arguments. Empty: the login
    /// shell of the user, started as a login shell.
    pub shell: Vec<String>,
    pub session: SessionOptions,
    /// How long a stored command result is kept.
    pub result_ttl: Duration,
}

impl RegistryOptions {
    pub fn new(paths: Paths) -> RegistryOptions {
        RegistryOptions {
            paths,
            shell: Vec::new(),
            session: SessionOptions::default(),
            result_ttl: limits::COMMAND_RESULT_TTL,
        }
    }
}

/// What a new subscriber of the `host` stream gets, taken in one step, so
/// that no event is lost or seen twice.
pub struct HostSubscription {
    /// The epoch of the `host` stream: the start count of this engine.
    pub epoch: u32,
    /// The sequence number of the snapshot. The first event of `events` that
    /// the subscriber must apply has `seq + 1`.
    pub seq: u64,
    pub snapshot: pb::HostSnapshot,
    /// Every later event with its sequence number.
    pub events: broadcast::Receiver<(u64, pb::host_event::Event)>,
}

/// The registry. Cheap to clone. All clones are the same registry.
#[derive(Clone)]
pub struct Registry {
    _private: (),
}

impl Registry {
    /// Reads the state file of `options.paths`, or starts with an empty
    /// state when there is none.
    ///
    /// - Makes the host ID at the first start, and adds 1 to the start count.
    /// - For each terminal that was running: starts a new shell in the same
    ///   folder with the notice of CONTRACTS.md section 7.7, and adds 1 to
    ///   its `restarts`.
    /// - Removes each terminal that had ended. Its log stays on disk.
    /// - Drops stored results that are older than `result_ttl`.
    ///
    /// A state file that cannot be read is an error. It is never replaced by
    /// an empty state.
    pub async fn load(options: RegistryOptions) -> Result<Registry, EngineError> {
        let _ = options;
        not_built("E10")
    }

    /// The ID of this host. It is made once and kept in the state file.
    pub fn host_id(&self) -> String {
        not_built("E10")
    }

    /// Runs a command and returns its result. A command ID with a stored
    /// result returns that result and does nothing else. Only the results of
    /// `open_terminal` and `close_terminal` are stored (CONTRACTS.md section
    /// 8.1). The table of commands, results and errors is section 8.2.
    pub async fn execute(&self, command: pb::Command) -> pb::CommandResult {
        let _ = command;
        not_built("E10")
    }

    /// The session of a terminal, for input and for `term:<id>` streams.
    pub fn session(&self, terminal_id: &str) -> Option<TerminalSession> {
        let _ = terminal_id;
        not_built("E10")
    }

    /// Subscribes to the `host` stream.
    pub fn subscribe_host(&self) -> HostSubscription {
        not_built("E10")
    }

    /// The planned stop: stops every terminal, writes the state file, and
    /// returns. Each terminal keeps its state "running" in the file, so that
    /// the next start gives it a new shell.
    pub async fn shutdown(&self) {
        not_built("E10")
    }
}
