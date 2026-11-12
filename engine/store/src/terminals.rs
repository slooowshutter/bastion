//! Card E18. The tables `terminal` and `command_result`, and the move from
//! the state file of part 1 (CONTRACTS-2.md section 2, CONTRACTS.md 8.1).

// The stubs do not use their arguments. Card E18 removes this line.
#![allow(unused_variables)]

use pitwall_core::not_built;

use crate::{Result, Store};

/// One row of `terminal`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TerminalRow {
    pub terminal_id: String,
    /// Empty: a terminal of no workspace.
    pub workspace_id: String,
    /// A name that the engine gave, for example "Setup". Empty: none.
    pub name: String,
    /// Where the shell starts. With `folder_private` it is kept for a new
    /// shell after an engine start and never sent to a client.
    pub folder: String,
    /// True for a terminal that was opened with a folder token.
    pub folder_private: bool,
    /// The GitHub login whose terminal this is. Empty: none.
    pub git_login_id: String,
    pub cols: u16,
    pub rows: u16,
    pub created_ms: u64,
    pub restarts: u32,
    /// False: the process ended (`exited` in the table).
    pub running: bool,
    /// The process of the terminal: its ID and its start time. 0: not known.
    pub pid: u32,
    pub pid_start: u64,
}

impl Store {
    /// Every terminal, in the order of `created_ms`, then of the ID.
    pub fn terminals(&self) -> Result<Vec<TerminalRow>> {
        not_built("E18")
    }

    /// Writes the row, new or not: every column of a terminal that exists is
    /// replaced.
    pub fn put_terminal(&self, terminal: &TerminalRow) -> Result<()> {
        not_built("E18")
    }

    /// Removes the row. A terminal that is not there is no error.
    pub fn remove_terminal(&self, terminal_id: &str) -> Result<()> {
        not_built("E18")
    }

    /// The stored result of a command: the bytes of its `CommandResult`.
    /// `None` when there is none, or when it is older than `ttl_ms` at `now_ms`.
    pub fn stored_result(&self, command_id: &str, now_ms: u64, ttl_ms: u64) -> Result<Option<Vec<u8>>> {
        not_built("E18")
    }

    /// Stores a result. A second call with the same ID keeps the first result.
    pub fn store_result(&self, command_id: &str, at_ms: u64, result: &[u8]) -> Result<()> {
        not_built("E18")
    }

    /// Removes every result that is older than `ttl_ms` at `now_ms`, and
    /// returns how many.
    pub fn prune_results(&self, now_ms: u64, ttl_ms: u64) -> Result<usize> {
        not_built("E18")
    }

    /// The move from the state file of part 1. The caller read the file.
    /// When the table `engine` has no `host_id`: writes `host_id`, `starts`,
    /// every terminal and every stored result (`command_id`, `at_ms`, the
    /// bytes), in one transaction, and returns true. When the store has a
    /// `host_id` already: changes nothing and returns false.
    pub fn import_state(&self, host_id: &str, starts: u64, terminals: &[TerminalRow], results: &[(String, u64, Vec<u8>)]) -> Result<bool> {
        not_built("E18")
    }
}
