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

use pitwall_core::limits::{PROJECT_CONFIG_FILES_MAX, PROJECT_CONFIG_TOTAL_MAX_BYTES};
use sha2::{Digest, Sha256};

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
/// when the places are too large to allow or a relative path holds a
/// control character.
///
/// 0. `None` when the relative path of any entry holds a control character
///    (`char::is_control`): a tab or a line end in a name would let two
///    different sets of files give one digest. Every entry that comes in is
///    checked, the ones left out below too.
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
    if entries.iter().any(|entry| entry.path.chars().any(char::is_control)) {
        return None;
    }

    let mut kept: Vec<&ConfigEntry> = entries.iter().filter(|entry| !left_out(entry)).collect();

    if kept.len() > PROJECT_CONFIG_FILES_MAX {
        return None;
    }
    let total: u64 = kept.iter().map(|entry| entry.content.len() as u64).sum();
    if total > PROJECT_CONFIG_TOTAL_MAX_BYTES {
        return None;
    }

    // Sorted by the bytes of the path; the sort is stable.
    kept.sort_by(|a, b| a.path.cmp(&b.path));

    let mut lines = String::new();
    for entry in kept {
        let hash = match entry.kind {
            EntryKind::File | EntryKind::Link => Sha256::digest(&entry.content),
            EntryKind::Dir | EntryKind::Other => Sha256::digest(b""),
        };
        lines.push_str(&entry.path);
        lines.push('\t');
        lines.push_str(kind_name(entry.kind));
        lines.push('\t');
        for byte in hash {
            lines.push_str(&format!("{byte:02x}"));
        }
        lines.push('\n');
    }

    Some(hex(&Sha256::digest(lines.as_bytes())))
}

/// The two kinds of entries that the digest leaves out (5.10 rule 6): a
/// regular file of `.claude/` whose name ends with `.lock`, and
/// `.opencode/node_modules` with everything below it.
fn left_out(entry: &ConfigEntry) -> bool {
    let path = entry.path.as_str();
    if entry.kind == EntryKind::File && path.starts_with(".claude/") && path.ends_with(".lock") {
        return true;
    }
    path == ".opencode/node_modules" || path.starts_with(".opencode/node_modules/")
}

fn kind_name(kind: EntryKind) -> &'static str {
    match kind {
        EntryKind::File => "file",
        EntryKind::Dir => "dir",
        EntryKind::Link => "link",
        EntryKind::Other => "other",
    }
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn entry(path: &str, kind: EntryKind, content: &[u8]) -> ConfigEntry {
        ConfigEntry {
            path: path.to_string(),
            kind,
            content: content.to_vec(),
        }
    }

    #[test]
    fn e54_a_lock_file_is_left_out_but_a_locked_name_is_not() {
        let base = vec![entry(".claude/settings.json", EntryKind::File, b"{}")];
        let digest = project_config_digest(&base);
        let mut with_lock = base.clone();
        with_lock.push(entry(".claude/x.lock", EntryKind::File, b"pid"));
        assert_eq!(project_config_digest(&with_lock), digest);
        let mut with_locked = base.clone();
        with_locked.push(entry(".claude/x.locked", EntryKind::File, b"pid"));
        assert_ne!(project_config_digest(&with_locked), digest);
    }

    #[test]
    fn e54_node_modules2_is_not_left_out() {
        let base = vec![entry(".claude/settings.json", EntryKind::File, b"{}")];
        let digest = project_config_digest(&base);
        let mut kept = base.clone();
        kept.push(entry(".opencode/node_modules2", EntryKind::File, b"code"));
        assert_ne!(project_config_digest(&kept), digest);
    }

    #[test]
    fn e54_two_lists_in_another_order_give_the_same_digest() {
        let first = [
            entry(".codex/config.toml", EntryKind::File, b"model = \"a\"\n"),
            entry(".claude/settings.json", EntryKind::File, b"{}"),
        ];
        let second = [
            entry(".claude/settings.json", EntryKind::File, b"{}"),
            entry(".codex/config.toml", EntryKind::File, b"model = \"a\"\n"),
        ];
        assert_eq!(project_config_digest(&first), project_config_digest(&second));
    }

    #[test]
    fn e54_a_link_and_a_file_with_the_same_bytes_differ() {
        let as_file = [entry(".mcp.json", EntryKind::File, b"{}")];
        let as_link = [entry(".mcp.json", EntryKind::Link, b"{}")];
        assert_ne!(project_config_digest(&as_file), project_config_digest(&as_link));
    }

    #[test]
    fn e54_a_control_character_in_a_path_gives_no_digest() {
        for path in [".claude/a\tb", ".claude/a\nb"] {
            let entries = [entry(path, EntryKind::File, b"x")];
            assert_eq!(project_config_digest(&entries), None, "{path:?}");
        }
        // An entry that would be left out is still checked.
        let left_out = [entry(".claude/x\t.lock", EntryKind::File, b"pid")];
        assert_eq!(project_config_digest(&left_out), None);
        // A plain path gives a digest.
        let plain = [entry(".claude/a.b", EntryKind::File, b"x")];
        assert!(project_config_digest(&plain).is_some());
    }
}
