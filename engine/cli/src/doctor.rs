//! Card E12. `pitwall doctor`: the first checks (ARCHITECTURE.md section 13,
//! item 7). CONTRACTS.md section 9.2 lists them.

use pitwall_core::{Paths, not_built};

/// The result of one check.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Check {
    /// A fixed name, for example "state-folder".
    pub name: String,
    pub ok: bool,
    /// What was found, for people.
    pub detail: String,
}

/// Runs every check of CONTRACTS.md section 9.2, in that order. A check that
/// cannot run is a failed check with the cause in `detail`. It never panics.
pub async fn run_checks(paths: &Paths) -> Vec<Check> {
    let _ = paths;
    not_built("E12")
}
