//! Card E2. IDs and stream names. CONTRACTS.md section 3.

use std::fmt;

/// Makes a new random ID: UUID version 4, lower case, with hyphens, 36
/// characters. Used for commands, terminals, devices, sessions and hosts.
pub fn new_id() -> String {
    crate::not_built("E2")
}

/// True when `id` has exactly the form that `new_id` makes: 36 characters,
/// lower-case hex digits, hyphens at 8, 13, 18 and 23, version digit 4.
pub fn is_valid_id(id: &str) -> bool {
    let _ = id;
    crate::not_built("E2")
}

/// The name of a stream in `subscribe`.
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub enum StreamName {
    /// "host"
    Host,
    /// "term:<terminal_id>"
    Terminal(String),
}

impl StreamName {
    /// Reads a stream name. `None` for any other text, and for a terminal ID
    /// that `is_valid_id` refuses.
    pub fn parse(name: &str) -> Option<StreamName> {
        let _ = name;
        crate::not_built("E2")
    }
}

impl fmt::Display for StreamName {
    /// Writes the name as `parse` reads it.
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        let _ = f;
        crate::not_built("E2")
    }
}
