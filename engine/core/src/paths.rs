//! Where the engine keeps its files. CONTRACTS.md section 9.
//!
//! ```text
//! <root>/                      host: /opt/pitwall, or ~/.pitwall with no sudo
//!                              local: ~/Library/Application Support/Pitwall/local
//!   bin/pitwalld               the fixed path of the binary (host role)
//!   state/
//!     engine.json              the state file: host ID, terminals, stored results
//!     devices.json             device IDs and the SHA-256 of their tokens
//!     cli.token                the token of the device `cli`, for the tool `pitwall`
//!     pitwalld.sock            the local socket
//!     pitwalld.log             the engine log
//!     terminals/<terminalID>/  the byte log of one terminal: `meta` and `*.seg`
//! ```

use std::path::{Path, PathBuf};

/// The folders of one engine. Nothing here touches the disk.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Paths {
    root: PathBuf,
}

impl Paths {
    pub fn new(root: impl Into<PathBuf>) -> Paths {
        Paths { root: root.into() }
    }

    pub fn root(&self) -> &Path {
        &self.root
    }

    pub fn state(&self) -> PathBuf {
        self.root.join("state")
    }

    pub fn state_file(&self) -> PathBuf {
        self.state().join("engine.json")
    }

    pub fn devices_file(&self) -> PathBuf {
        self.state().join("devices.json")
    }

    pub fn cli_token(&self) -> PathBuf {
        self.state().join("cli.token")
    }

    pub fn socket(&self) -> PathBuf {
        self.state().join("pitwalld.sock")
    }

    pub fn log_file(&self) -> PathBuf {
        self.state().join("pitwalld.log")
    }

    pub fn terminals(&self) -> PathBuf {
        self.state().join("terminals")
    }

    pub fn terminal(&self, terminal_id: &str) -> PathBuf {
        self.terminals().join(terminal_id)
    }
}
