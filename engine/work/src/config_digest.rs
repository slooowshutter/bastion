//! Card E54. The digest of the project's own config of an agent in a
//! workspace (CONTRACTS-5.md 5.10 rule 6): what the owner allows with
//! "Start anyway", and what each start compares with the stored one.
//!
//! The walk of the places (cards E59, E60 and E66) gives the entries; this
//! file only hashes them. It is in this crate because `sha2` is a
//! dependency here and not in `pitwall-agent`. **The lead reads it line by
//! line: it is a security gate.**
//!
//! Pure: no I/O, no clock, no log.

use pitwall_protocol::not_built;

/// The kind of one entry of a place, as the digest names it.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum EntryKind {
    /// A regular file: `file`.
    File,
    /// A folder: `dir`.
    Dir,
    /// A symbolic link, never followed: `link`.
    Link,
    /// A FIFO, a socket, a device, anything else: `other`.
    Other,
}

/// One entry of the places of 5.10 rule 1.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ConfigEntry {
    /// Relative to the folder of the workspace, with `/` between the parts,
    /// for example `.codex/config.toml` or `opencode.json`.
    pub path: String,
    pub kind: EntryKind,
    /// The bytes of a file, the target text of a link, and nothing for a
    /// folder and for another kind.
    pub content: Vec<u8>,
}

/// The digest of 5.10 rule 6, as 64 lower-case hex characters, or `None`
/// when the places are too large to allow.
///
/// 1. Two kinds of entries are left out first: an entry of the kind
///    `File` (a regular file) whose path starts with `.claude/` and ends
///    with `.lock` ("a file of `.claude/` whose name ends with `.lock`",
///    rule 6: a link, a folder or another kind of entry with such a name
///    is in the digest), and `.opencode/node_modules` with every entry
///    below it, of any kind (a path that is `.opencode/node_modules` or
///    starts with `.opencode/node_modules/`).
/// 2. `None` when more than `PROJECT_CONFIG_FILES_MAX` entries are left,
///    or when the sum of the lengths of their `content` is more than
///    `PROJECT_CONFIG_TOTAL_MAX_BYTES`. Exactly the limit is allowed.
/// 3. One line for each entry that is left:
///    `<path>\t<kind>\t<hex of SHA-256 of content>\n`, with `<kind>` one
///    of `file`, `dir`, `link`, `other` (for a folder and another kind the
///    SHA-256 of no bytes). The lines are sorted by the bytes of their path
///    (`str::cmp`), and the digest is the SHA-256 of all the lines one
///    after the other, written as lower-case hex (`{byte:02x}`).
/// 4. No entry at all (every place is missing) gives the digest of no
///    bytes. The sort is stable: two entries with the same path both
///    count, in the order that they came.
pub fn project_config_digest(entries: &[ConfigEntry]) -> Option<String> {
    let _ = entries;
    not_built("E54")
}
