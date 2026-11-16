//! Card E59 (the lead) for Codex and OpenCode; card E66 for Claude Code.
//! The project's own config of an agent in a workspace (CONTRACTS-5.md
//! 5.10): the walk of the places of rule 1, the plain rules of rule 2, the
//! check before any program of the agent runs (rules 3, 6, 7 and 8), and
//! the two commands of rule 5, `read_project_config` and
//! `allow_project_config`.
//!
//! The plain rules of the files are the builders' (`codex::side::
//! codex_config_plain`, `acp::wire::opencode_config_plain`), the digest is
//! `config_digest::project_config_digest`. The places of Claude Code and
//! their rules are card E66: `claude_places`.
//!
//! **A security gate**: the engine opens each entry without following a
//! link and without blocking, and reads at most what a rule needs.

use std::collections::BTreeSet;
use std::ffi::OsStr;
use std::io::Read;
use std::os::unix::ffi::OsStrExt;
use std::path::{Path, PathBuf};

use pitwall_agent::acp::wire::opencode_config_plain;
use pitwall_agent::claude::decode::ListedCommand;
use pitwall_agent::codex::side::{codex_config_plain, codex_server_lines};
use pitwall_core::EngineError;
use pitwall_core::limits::{
    FILE_READ_MAX_BYTES, PROJECT_CONFIG_FILE_MAX_BYTES, PROJECT_CONFIG_FILES_MAX, PROJECT_CONFIG_SHOW_BYTES,
    PROJECT_CONFIG_TOTAL_MAX_BYTES, TOOL_TIMEOUT,
};
use pitwall_protocol::pb;
use pitwall_protocol::pb::ErrorCode;
use pitwall_store::ProjectRow;
use prost::Message;
use serde_json::Value;

use pitwall_agent::decode::AgentKind;

use super::Failed;
use crate::config_digest::{ConfigEntry, EntryKind, project_config_digest};
use crate::engine::{Engine, failed, workspace_folder};

/// The most paths that the notice of a refused start names: "at most ten"
/// of the text of rule 3. Section 20 names no limit for it, so it is not in
/// `limits.rs` (the lead decides, E59 check, finding 15).
const NAMED_MAX: usize = 10;

/// The most entries of any kind that a walk takes (5.10 rule 6): what the
/// digest leaves out counts for none of its limits, but more than twice
/// `PROJECT_CONFIG_FILES_MAX` entries is too large as well, so a folder of a
/// million `.lock` files is not walked at each check.
const WALK_ENTRIES_MAX: usize = 2 * PROJECT_CONFIG_FILES_MAX;

/// What the check of 5.10 found for one kind in one workspace.
pub(crate) enum Check {
    /// Every place is plain: the start goes on.
    Plain,
    /// A place is not plain, and the owner allowed these bytes (rule 5).
    Allowed,
    /// The start is refused (rules 3, 6 and 8), with this notice.
    Refused(Failed),
}

/// One entry of a place, as the walk found it.
pub(crate) struct Found {
    pub(crate) entry: ConfigEntry,
    /// The size of a file (from the open file), of the target text of a
    /// link; 0 for a folder and another kind.
    pub(crate) bytes: u64,
    /// The entry alone would not stop a start (rule 2).
    pub(crate) plain: bool,
}

/// The plain rule of a kind for one entry (rule 2): its relative path, its
/// kind, its bytes (a file, the target of a link) and its size.
type PlainRule = dyn Fn(&str, EntryKind, &[u8], u64) -> bool;

/// The places of one kind in one folder, walked.
#[derive(Default)]
pub(crate) struct Walk {
    pub(crate) found: Vec<Found>,
    /// More entries or more bytes than a digest covers were there: there
    /// is no digest (rule 6). Set at entry number
    /// `PROJECT_CONFIG_FILES_MAX + 1` of the ones that the digest counts,
    /// or at entry number `WALK_ENTRIES_MAX + 1` of all.
    pub(crate) over: bool,
    /// One entry more than that, or a folder with more names than the walk
    /// may still take: the walk stopped, so it saw less than all.
    pub(crate) stopped: bool,
    /// A name that is not UTF-8: no digest, as for a control character.
    pub(crate) bad_name: bool,
    /// The entries that could not be looked at or read, and the folders
    /// that could not be listed (with `/` at their end): no digest (rule 6).
    pub(crate) unreadable: Vec<String>,
    /// The entries so far that the digest counts: not the ones that it
    /// leaves out (rule 6).
    counted: usize,
    /// The entries so far, of any kind.
    seen: usize,
    /// The bytes of the files so far.
    total: u64,
}

impl Walk {
    fn plain(&self) -> bool {
        self.found.iter().all(|found| found.plain)
    }

    /// The digest of rule 6. `None` above the limits, for a name with a
    /// control character or not in UTF-8, and when an entry could not be
    /// read: the owner would allow bytes that he cannot see.
    fn digest(&self) -> Option<String> {
        if self.over || self.bad_name || !self.unreadable.is_empty() {
            return None;
        }
        // `project_config_digest` leaves out a `.lock` file of `.claude/`;
        // one of the places of card E66b (`<main>/.claude/…`,
        // `<D>/.claude/skills/…`) is left out here (`claude_lock`).
        let entries: Vec<ConfigEntry> = self
            .found
            .iter()
            .filter(|found| !out_of_digest(&found.entry.path, found.entry.kind))
            .map(|found| found.entry.clone())
            .collect();
        project_config_digest(&entries)
    }

    /// Takes one entry at `place` (named `rel`): its kind without following
    /// a link, and the bytes of a file or the target of a link. `plain` is
    /// the rule of the kind for it. Not async.
    fn take(&mut self, place: &Path, rel: String, plain: &PlainRule) -> Option<EntryKind> {
        // `push` set `over` at the entry before, or a listing stopped the
        // walk: no digest, and no need to see more.
        if self.stopped || self.counted > PROJECT_CONFIG_FILES_MAX || self.seen > WALK_ENTRIES_MAX {
            self.stopped = true;
            return None;
        }
        let meta = match std::fs::symlink_metadata(place) {
            Ok(meta) => meta,
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => return None,
            // There and not readable: not plain (rule 2), no digest (rule 6).
            Err(error) => {
                self.cannot_read(rel.clone(), &error);
                self.push(rel, EntryKind::Other, Vec::new(), 0, false);
                return Some(EntryKind::Other);
            }
        };
        let kind = if meta.file_type().is_symlink() {
            EntryKind::Link
        } else if meta.is_dir() {
            EntryKind::Dir
        } else if meta.is_file() {
            EntryKind::File
        } else {
            EntryKind::Other
        };
        let read = match kind {
            EntryKind::Link => std::fs::read_link(place)
                .map(|target| {
                    let target = target.as_os_str().as_bytes().to_vec();
                    let bytes = target.len() as u64;
                    (target, bytes)
                })
                .map_err(|error| EngineError::internal("the target of a link", error)),
            // Left out of the rule and of the digest (rules 2 and 6): its
            // bytes are not read, so they count for no limit.
            EntryKind::File if claude_lock(&rel) => Ok((Vec::new(), meta.len())),
            EntryKind::File => self.read(place, &meta),
            _ => Ok((Vec::new(), 0)),
        };
        let (content, bytes, readable) = match read {
            Ok((content, bytes)) => (content, bytes, true),
            Err(error) => {
                self.cannot_read(rel.clone(), &error);
                (Vec::new(), 0, false)
            }
        };
        let plain = readable && plain(&rel, kind, &content, bytes);
        self.push(rel, kind, content, bytes, plain);
        Some(kind)
    }

    fn push(&mut self, path: String, kind: EntryKind, content: Vec<u8>, bytes: u64, plain: bool) {
        self.total += content.len() as u64;
        if self.total > PROJECT_CONFIG_TOTAL_MAX_BYTES {
            self.over = true;
        }
        // What the digest leaves out counts for none of its limits, only
        // for the bound of the walk.
        self.seen += 1;
        if !out_of_digest(&path, kind) {
            self.counted += 1;
        }
        if self.counted > PROJECT_CONFIG_FILES_MAX || self.seen > WALK_ENTRIES_MAX {
            self.over = true;
        }
        self.found.push(Found {
            entry: ConfigEntry { path, kind, content },
            bytes,
            plain,
        });
    }

    /// The folder `rel`, taken already, could not be listed whole: what it
    /// holds is not seen, so it is not plain (rule 2: "a file that cannot
    /// be read"; E59 check, finding 1), and there is no digest (rule 6).
    fn not_listed(&mut self, rel: &str, error: &std::io::Error) {
        if let Some(found) = self.found.iter_mut().rev().find(|found| found.entry.path == rel) {
            found.plain = false;
        }
        self.cannot_read(format!("{rel}/"), error);
    }

    /// An entry (`shown`, a folder with `/` at its end) that could not be
    /// looked at, read or listed: no digest, and the notice of rule 6
    /// names it. The log has the cause.
    fn cannot_read(&mut self, shown: String, error: &dyn std::fmt::Display) {
        tracing::warn!(%error, path = %shown, "an entry of the project's own config of an agent cannot be read: no digest (CONTRACTS-5.md 5.10 rule 6)");
        if !self.unreadable.contains(&shown) {
            self.unreadable.push(shown);
        }
    }

    /// The bytes of a regular file, opened with no link followed and no
    /// wait (`files::open_checked`), at most what a rule or the digest
    /// needs: always one byte more than `PROJECT_CONFIG_FILE_MAX_BYTES`,
    /// and while a digest can still be made, one byte more than what is
    /// left of `PROJECT_CONFIG_TOTAL_MAX_BYTES`. The answer: the bytes and
    /// the size of the open file, or why it could not be opened or read.
    fn read(&self, place: &Path, meta: &std::fs::Metadata) -> Result<(Vec<u8>, u64), EngineError> {
        let file = crate::files::open_checked(place, meta)?;
        let size = file.metadata().map(|meta| meta.len()).unwrap_or(0);
        let left = PROJECT_CONFIG_TOTAL_MAX_BYTES.saturating_sub(self.total) + 1;
        let cap = (PROJECT_CONFIG_FILE_MAX_BYTES + 1).max(if self.over { 0 } else { left });
        let mut content = Vec::new();
        file.take(cap)
            .read_to_end(&mut content)
            .map_err(|error| EngineError::internal("a file of the project's own config", error))?;
        Ok((content, size))
    }

    /// Walks the place `name` of `folder` (a file or a folder with all that
    /// is below it, never through a link), with the names relative to
    /// `folder`. A folder named in `skip` is taken as one entry and not
    /// walked (rule 6: `.opencode/node_modules`). Not async.
    fn place(&mut self, folder: &Path, name: &str, skip: &[&str], plain: &PlainRule) {
        self.place_as(folder, "", name, skip, plain);
    }

    /// `place`, with `prefix` before the name of each entry: `<main>/` for
    /// a place of the main folder of the project (card E66b).
    fn place_as(&mut self, folder: &Path, prefix: &str, name: &str, skip: &[&str], plain: &PlainRule) {
        let mut stack = vec![name.to_string()];
        while let Some(rel) = stack.pop() {
            let place = folder.join(&rel);
            let shown = format!("{prefix}{rel}");
            if self.take(&place, shown.clone(), plain) != Some(EntryKind::Dir) || skip.contains(&rel.as_str()) {
                if self.stopped {
                    return;
                }
                continue;
            }
            let entries = match std::fs::read_dir(&place) {
                Ok(entries) => entries,
                Err(error) => {
                    self.not_listed(&shown, &error);
                    continue;
                }
            };
            let mut names: Vec<Vec<u8>> = Vec::new();
            for entry in entries {
                match entry {
                    Ok(entry) => names.push(entry.file_name().as_bytes().to_vec()),
                    Err(error) => self.not_listed(&shown, &error),
                }
                // The walk would stop in this folder: a folder of a million
                // names is not listed to its end (rule 6).
                if self.seen + names.len() > WALK_ENTRIES_MAX + 1 {
                    self.over = true;
                    self.stopped = true;
                    return;
                }
            }
            names.sort();
            for child in names.into_iter().rev() {
                match std::str::from_utf8(&child) {
                    Ok(child) => stack.push(format!("{rel}/{child}")),
                    Err(_) => {
                        self.bad_name = true;
                        let lossy = String::from_utf8_lossy(&child).into_owned();
                        self.take(
                            &place.join(OsStr::from_bytes(&child)),
                            format!("{shown}/{lossy}"),
                            &|_: &str, _: EntryKind, _: &[u8], _: u64| false,
                        );
                    }
                }
            }
        }
    }

    /// Walks the place `rel` of `folder` (card E66b: `.claude/skills` of the
    /// main folder of the project, `<D>/.claude/skills` below the
    /// workspace) with no link followed on the way to it either: Claude
    /// Code follows a link at every level, and what is behind one is not
    /// seen here. Each folder on the way is looked at without following a
    /// link: a link there is an entry of the walk, which `plain` finds not
    /// plain, and the walk ends; an entry that cannot be looked at too
    /// (rule 6); a part that is not there or is not a folder ends it with
    /// nothing, as Claude Code finds nothing there. Then `place_as`. The
    /// names have `prefix` before them; an entry on the way that the walk
    /// has already (two places behind one link) is not taken twice. The
    /// answer: something of the place, or on the way to it, is there. Not
    /// async.
    fn place_below(&mut self, folder: &Path, prefix: &str, rel: &str, plain: &PlainRule) -> bool {
        let parts: Vec<&str> = rel.split('/').collect();
        for depth in 1..parts.len() {
            let way = parts[..depth].join("/");
            match std::fs::symlink_metadata(folder.join(&way)) {
                Ok(meta) if meta.is_dir() => continue,
                Ok(meta) if !meta.file_type().is_symlink() => return false,
                Err(error) if absent(&error) => return false,
                // A link, or an error: `take` looks again and keeps it.
                _ => {
                    let shown = format!("{prefix}{way}");
                    if !self.found.iter().any(|found| found.entry.path == shown) {
                        self.take(&folder.join(&way), shown, plain);
                    }
                    return true;
                }
            }
        }
        let before = self.found.len();
        self.place_as(folder, prefix, rel, &[], plain);
        self.found.len() > before
    }
}

/// An error that says that a path is not there: no entry of that name, or a
/// part of the way that is not a folder.
fn absent(error: &std::io::Error) -> bool {
    matches!(error.kind(), std::io::ErrorKind::NotFound | std::io::ErrorKind::NotADirectory)
}

/// The plain rule of Codex (rule 2) for one entry: `.codex/` holds nothing
/// but one regular file `config.toml`, whose bytes are plain.
fn codex_plain(rel: &str, kind: EntryKind, content: &[u8], bytes: u64) -> bool {
    match (rel, kind) {
        (".codex", EntryKind::Dir) => true,
        (".codex/config.toml", EntryKind::File) => bytes <= PROJECT_CONFIG_FILE_MAX_BYTES && codex_config_plain(content),
        _ => false,
    }
}

/// The plain rule of OpenCode (rule 2) for one entry: each of the four
/// files is a regular file whose bytes are plain, and `.opencode/` holds
/// nothing else but a regular file `.gitignore`.
fn opencode_plain(rel: &str, kind: EntryKind, content: &[u8], bytes: u64) -> bool {
    match (rel, kind) {
        (".opencode", EntryKind::Dir) | (".opencode/.gitignore", EntryKind::File) => true,
        ("opencode.json" | "opencode.jsonc" | ".opencode/opencode.json" | ".opencode/opencode.jsonc", EntryKind::File) => {
            bytes <= PROJECT_CONFIG_FILE_MAX_BYTES && opencode_config_plain(content)
        }
        _ => false,
    }
}

/// The keys of a settings file of `.claude/` that start nothing (rule 2).
/// `cleanupPeriodDays` is not one: it deletes the owner's older sessions.
const CLAUDE_SETTINGS_KEYS: [&str; 6] = [
    "$schema",
    "model",
    "outputStyle",
    "includeCoAuthoredBy",
    "spinnerTipsEnabled",
    "permissions",
];

/// The keys of `permissions` in such a file: rules that ask or refuse,
/// never one that allows (rule 2).
const CLAUDE_PERMISSIONS_KEYS: [&str; 2] = ["deny", "ask"];

/// The frontmatter keys of a prompt file that can run something (the line
/// rule of rule 2), compared with no case.
const CLAUDE_PROMPT_KEYS: [&str; 5] = ["hooks", "allowed-tools", "shell", "mcpServers", "permissionMode"];

/// The rule of one JSON object of a Claude place: its keys are from `keys`,
/// none twice, each of them there when `all`, and the value of the key
/// `nested` (if any) is an object with no other keys than the list of that
/// rule. Any other value is not looked at.
#[derive(Clone, Copy)]
struct JsonKeys {
    keys: &'static [&'static str],
    all: bool,
    nested: Option<(&'static str, &'static [&'static str])>,
}

impl<'de> serde::de::DeserializeSeed<'de> for JsonKeys {
    type Value = ();

    fn deserialize<D: serde::Deserializer<'de>>(self, deserializer: D) -> Result<(), D::Error> {
        // An object, never an array or another value in its place.
        deserializer.deserialize_map(self)
    }
}

impl<'de> serde::de::Visitor<'de> for JsonKeys {
    type Value = ();

    fn expecting(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        formatter.write_str("a JSON object with known keys")
    }

    fn visit_map<A: serde::de::MapAccess<'de>>(self, mut map: A) -> Result<(), A::Error> {
        use serde::de::Error;
        let mut seen: Vec<String> = Vec::new();
        while let Some(key) = map.next_key::<String>()? {
            // A key twice: `serde_json` keeps the last value, and a reader
            // that keeps the first would see what this check did not.
            if !self.keys.contains(&key.as_str()) || seen.contains(&key) {
                return Err(A::Error::custom("a key that is not plain"));
            }
            match self.nested {
                Some((name, keys)) if name == key => map.next_value_seed(JsonKeys {
                    keys,
                    all: false,
                    nested: None,
                })?,
                _ => {
                    map.next_value::<serde::de::IgnoredAny>()?;
                }
            }
            seen.push(key);
        }
        if self.all && seen.len() != self.keys.len() {
            return Err(A::Error::custom("a key is missing"));
        }
        Ok(())
    }
}

/// True when `bytes` are one JSON object of the rule `keys`, as `serde_json`
/// reads it, of at most `PROJECT_CONFIG_FILE_MAX_BYTES`.
fn json_plain(bytes: &[u8], keys: JsonKeys) -> bool {
    use serde::de::DeserializeSeed;
    if bytes.len() as u64 > PROJECT_CONFIG_FILE_MAX_BYTES {
        return false;
    }
    let mut reader = serde_json::Deserializer::from_slice(bytes);
    keys.deserialize(&mut reader).is_ok() && reader.end().is_ok()
}

/// 5.10 rule 2, Claude Code: `.claude/settings.json` and
/// `.claude/settings.local.json` are plain when they hold one JSON object of
/// at most `PROJECT_CONFIG_FILE_MAX_BYTES` whose keys are only `$schema`,
/// `model`, `outputStyle`, `includeCoAuthoredBy`, `spinnerTipsEnabled`, and
/// `permissions` when it is an object whose keys are only `deny` and `ask`.
/// A key twice is not plain.
pub(crate) fn claude_config_plain(bytes: &[u8]) -> bool {
    json_plain(
        bytes,
        JsonKeys {
            keys: &CLAUDE_SETTINGS_KEYS,
            all: false,
            nested: Some(("permissions", &CLAUDE_PERMISSIONS_KEYS)),
        },
    )
}

/// 5.10 rule 2, Claude Code: `.mcp.json` is plain when it is a JSON object
/// whose only key is `mcpServers`, with an empty object.
fn claude_mcp_plain(bytes: &[u8]) -> bool {
    json_plain(
        bytes,
        JsonKeys {
            keys: &["mcpServers"],
            all: true,
            nested: Some(("mcpServers", &[])),
        },
    )
}

/// True when `name`, the name of a key of a frontmatter, is one of the five
/// keys that can run something, with no case.
fn names_a_program(name: &str) -> bool {
    CLAUDE_PROMPT_KEYS.iter().any(|key| key.eq_ignore_ascii_case(name))
}

/// One line of a frontmatter that the line rule takes (5.10 rule 2): after
/// its leading spaces and tabs, it is blank, a comment (`#`), a list item
/// (`-` then a space, a tab or the end of the line), or a plain key
/// `^[A-Za-z0-9_][A-Za-z0-9_.-]*[ \t]*:([ \t]|$)` whose name is not one of
/// the five (`names_a_program`). Any other form is not plain: in YAML a
/// flow mapping, a quoted key with an escape, a tag, an anchor or a merge
/// key names a key that no line shows, and the next line of a text of
/// several lines is not a key at all. No panic on any text: the name ends
/// at an ASCII byte, and the slices are taken with `get`.
fn frontmatter_line_plain(line: &str) -> bool {
    let rest = line.trim_start_matches([' ', '\t']);
    let bytes = rest.as_bytes();
    match bytes.first() {
        None | Some(b'#') => return true,
        Some(b'-') => return matches!(bytes.get(1), None | Some(b' ' | b'\t')),
        Some(first) if first.is_ascii_alphanumeric() || *first == b'_' => {}
        Some(_) => return false,
    }
    let end = bytes
        .iter()
        .position(|byte| !(byte.is_ascii_alphanumeric() || matches!(byte, b'_' | b'.' | b'-')))
        .unwrap_or(bytes.len());
    let (Some(name), Some(after)) = (rest.get(..end), rest.get(end..)) else {
        return false;
    };
    let Some(value) = after.trim_start_matches([' ', '\t']).strip_prefix(':') else {
        return false;
    };
    (value.is_empty() || value.starts_with([' ', '\t'])) && !names_a_program(name)
}

/// The line rule of 5.10 rule 2, for a file of `.claude/skills/`,
/// `.claude/commands/` or `.claude/agents/`: valid UTF-8 of at most
/// `PROJECT_CONFIG_FILE_MAX_BYTES`, with no `\r` that a `\n` does not
/// follow; no `!` anywhere right before or right after a backtick (the two
/// forms of a command block of Claude Code 2.1.322: ``!`…` `` and the fence
/// `` ```! ``); and every line of its frontmatter plain
/// (`frontmatter_line_plain`).
///
/// The frontmatter: when the text (after a BOM) starts with `---`, the
/// lines after that first one up to the next line that is `---`, or to
/// the end with none. A line ends at `\n`, with the `\r` of a CRLF taken
/// off. Claude Code takes its frontmatter from a first `---` with any
/// white space after it to the next `---` anywhere, so what it reads is
/// always within these lines.
pub(crate) fn claude_prompt_plain(bytes: &[u8]) -> bool {
    if bytes.len() as u64 > PROJECT_CONFIG_FILE_MAX_BYTES {
        return false;
    }
    let Ok(text) = std::str::from_utf8(bytes) else {
        return false;
    };
    // A `\r` alone ends a line for YAML, and not for a split at `\n`.
    let lone_cr = bytes
        .iter()
        .enumerate()
        .any(|(at, byte)| *byte == b'\r' && bytes.get(at + 1) != Some(&b'\n'));
    if lone_cr || text.contains("!`") || text.contains("`!") {
        return false;
    }
    let text = text.strip_prefix('\u{feff}').unwrap_or(text);
    if !text.starts_with("---") {
        return true;
    }
    text.split('\n')
        .skip(1)
        .map(|line| line.strip_suffix('\r').unwrap_or(line))
        .take_while(|line| *line != "---")
        .all(frontmatter_line_plain)
}

/// A regular file of `.claude/` whose name ends with `.lock` (the caller
/// knows the kind): Claude Code makes such files while it runs, so the
/// plain rule and the digest leave it out (rules 2 and 6). Card E66b: the
/// same in the places of the main folder of the project (`<main>/.claude/…`)
/// and below the workspace (`<D>/.claude/skills/…`): the part after that
/// prefix is what is tested. The places of Codex and OpenCode are never one.
fn claude_lock(rel: &str) -> bool {
    let inner = rel.strip_prefix(MAIN_PREFIX).unwrap_or(rel);
    let below = inner.contains("/.claude/skills/") && !inner.starts_with(".codex/") && !inner.starts_with(".opencode/");
    (inner.starts_with(".claude/") || below) && rel.ends_with(".lock")
}

/// The entries that the digest leaves out (rule 6, as
/// `config_digest::project_config_digest` does): a regular `.lock` file of
/// `.claude/`, and `.opencode/node_modules`, which the walk takes as one
/// entry. They count for no limit of the digest, only for
/// `WALK_ENTRIES_MAX`.
fn out_of_digest(rel: &str, kind: EntryKind) -> bool {
    (kind == EntryKind::File && claude_lock(rel)) || rel == ".opencode/node_modules"
}

/// The plain rule of Claude Code (rule 2) for one entry: `.claude/` holds
/// nothing but the two settings files with the keys of the safe list,
/// `CLAUDE.md`, `rules/` with any files and folders, and `skills/`,
/// `commands/` and `agents/` whose files pass the line rule (folders in
/// them too); a regular `.lock` file anywhere in it; and `.mcp.json` has no
/// server. Every other entry, a link, a FIFO: not plain.
fn claude_plain(rel: &str, kind: EntryKind, content: &[u8], bytes: u64) -> bool {
    let small = bytes <= PROJECT_CONFIG_FILE_MAX_BYTES;
    // A `.lock` entry of another kind is not plain anywhere in `.claude/`,
    // also inside a folder whose other folders are plain (rule 2).
    if claude_lock(rel) {
        return kind == EntryKind::File;
    }
    let Some(inside) = rel.strip_prefix(".claude/") else {
        return match (rel, kind) {
            (".claude", EntryKind::Dir) => true,
            (".mcp.json", EntryKind::File) => small && claude_mcp_plain(content),
            _ => false,
        };
    };
    let (top, below) = match inside.split_once('/') {
        Some((top, _)) => (top, true),
        None => (inside, false),
    };
    match (top, below, kind) {
        ("settings.json" | "settings.local.json", false, EntryKind::File) => small && claude_config_plain(content),
        ("CLAUDE.md", false, EntryKind::File) => true,
        ("rules" | "skills" | "commands" | "agents", _, EntryKind::Dir) => true,
        ("rules", true, EntryKind::File) => true,
        ("skills" | "commands" | "agents", true, EntryKind::File) => small && claude_prompt_plain(content),
        _ => false,
    }
}

/// Card E66: the places of Claude Code in `folder` (5.10 rule 1:
/// `.claude/` and `.mcp.json`), walked into `walk` as `Walk::place` walks
/// one, with the plain rule of each entry (rule 2: the settings files with
/// the keys of the safe list, `CLAUDE.md` and `rules/`, the prompt folders
/// whose files pass the line rule, an `.mcp.json` with no server; a file of
/// `.claude/` whose name ends with `.lock` is in the walk, and the digest
/// leaves it out).
fn claude_places(folder: &Path, walk: &mut Walk) {
    for name in [".claude", ".mcp.json"] {
        walk.place(folder, name, &[], &claude_plain);
    }
}

/// The word in the place of the path of the main folder of the project, in
/// the relative path of an entry of its places (5.10, card E66b):
/// `<main>/.claude/skills/…`.
const MAIN: &str = "<main>";

/// The start of the relative path of every entry of the places of the main
/// folder of the project: `MAIN` and a `/`.
const MAIN_PREFIX: &str = "<main>/";

/// The prompt folders of `.claude/` that Claude Code loads from the main
/// folder of the project, each when a linked worktree has none of that
/// name of its own (5.10, card E66b).
const MAIN_FOLDERS: [&str; 3] = ["skills", "commands", "agents"];

/// The most paths of `git status` of a workspace that Claude Code walks for
/// skills at `/verify` and `/code-review`, and so the engine too: "at most
/// 100, as Claude" of 5.10 (card E66b). Section 20 names no limit for it,
/// so it is not in `limits.rs`, as `NAMED_MAX`.
const CHANGED_MAX: usize = 100;

/// The tools of Claude Code whose path it walks for skills (5.10, card
/// E66b, step 1), with the key of that path in their input.
const PATH_TOOLS: [(&str, &str); 5] = [
    ("Read", "file_path"),
    ("Write", "file_path"),
    ("Edit", "file_path"),
    ("MultiEdit", "file_path"),
    ("NotebookEdit", "notebook_path"),
];

/// The plain rule of the places that Claude Code finds beside `.claude/`
/// and `.mcp.json` of the workspace (5.10, card E66b): a prompt folder of
/// the main folder of the project, and `<D>/.claude/skills/` below the
/// workspace. A folder is plain, and a regular file that passes the line
/// rule; a link, a FIFO and every other kind are not plain. A `.lock` entry
/// is plain when it is a regular file only, as in `.claude/` (`claude_lock`).
fn prompt_place_plain(rel: &str, kind: EntryKind, content: &[u8], bytes: u64) -> bool {
    if claude_lock(rel) {
        return kind == EntryKind::File;
    }
    match kind {
        EntryKind::Dir => true,
        EntryKind::File => bytes <= PROJECT_CONFIG_FILE_MAX_BYTES && claude_prompt_plain(content),
        EntryKind::Link | EntryKind::Other => false,
    }
}

/// The bytes of a small file that git keeps (the `.git` file of a
/// worktree, `commondir`, `gitdir`), at most `PROJECT_CONFIG_FILE_MAX_BYTES`:
/// a link is followed, as git and Claude Code follow it, and the file is
/// opened without waiting and read only when it is a regular file (an agent
/// can put a FIFO there). Not async.
fn read_git_file(place: &Path) -> std::io::Result<Vec<u8>> {
    use rustix::fs::{FileType, Mode, OFlags};
    let fd = rustix::fs::open(place, OFlags::RDONLY | OFlags::NONBLOCK | OFlags::CLOEXEC, Mode::empty())?;
    if !FileType::from_raw_mode(rustix::fs::fstat(&fd)?.st_mode).is_file() {
        return Err(std::io::Error::other("not a regular file"));
    }
    let mut content = Vec::new();
    std::fs::File::from(fd)
        .take(PROJECT_CONFIG_FILE_MAX_BYTES)
        .read_to_end(&mut content)?;
    Ok(content)
}

/// `path` with each `.` part taken out and each `..` part taking out the
/// part before it, with no file looked at, as Node's `path.resolve` (which
/// Claude Code uses) does: a link on the way is not followed. A `..` at the
/// root stays there.
fn normal(path: &Path) -> PathBuf {
    use std::path::Component;
    let mut out = PathBuf::new();
    for part in path.components() {
        match part {
            Component::CurDir => {}
            Component::ParentDir => {
                out.pop();
            }
            other => out.push(other),
        }
    }
    out
}

/// True when `a` and `b` name the same folder: the same path with no file
/// looked at (`normal`), or the same real path.
fn same_place(a: &Path, b: &Path) -> bool {
    normal(a) == normal(b) || matches!((std::fs::canonicalize(a), std::fs::canonicalize(b)), (Ok(a), Ok(b)) if a == b)
}

/// The path that a file of git names, read as Claude Code reads it (5.10,
/// "The main folder, how it is found"; card E66b): the text trimmed, the
/// part after `prefix` (`gitdir:` of a `.git` file, nothing in `commondir`
/// and `gitdir`) trimmed again, and resolved against `base` (`normal`).
/// `None` with no such path.
fn git_path(content: &[u8], prefix: &str, base: &Path) -> Option<PathBuf> {
    let text = std::str::from_utf8(content).ok()?.trim();
    let path = text.strip_prefix(prefix)?.trim();
    (!path.is_empty()).then(|| normal(&base.join(path)))
}

/// The main folder that the `.git` file of `root` names, read as Claude
/// Code reads it, with no `git` run (5.10, "The main folder, how it is
/// found"; card E66b): the text of the file, trimmed, starts with
/// `gitdir:`, whose path is the git folder of the worktree; that folder is
/// `<common>/worktrees/<name>`, where `<common>` is what its file
/// `commondir` names, and its file `gitdir` points back to `<root>/.git`.
/// The main folder is the parent of `<common>`. `None` when one of these
/// does not hold (Claude Code then loads no main folder), with no `.git`
/// or a `.git` folder, and when the main folder is `root` itself. An error
/// says which file of that way is there and cannot be read (a FIFO, no
/// permission). Not async.
fn main_folder(root: &Path) -> std::io::Result<Option<PathBuf>> {
    let read = |path: &Path| {
        let named = |error: std::io::Error| std::io::Error::new(error.kind(), format!("{}: {error}", path.display()));
        match std::fs::metadata(path) {
            Ok(meta) if meta.is_dir() => Ok(None),
            Ok(_) => read_git_file(path).map(Some).map_err(named),
            Err(error) if absent(&error) => Ok(None),
            Err(error) => Err(named(error)),
        }
    };
    let dot_git = root.join(".git");
    let Some(git_dir) = read(&dot_git)?.and_then(|content| git_path(&content, "gitdir:", root)) else {
        return Ok(None);
    };
    let Some(common) = read(&git_dir.join("commondir"))?.and_then(|content| git_path(&content, "", &git_dir)) else {
        return Ok(None);
    };
    let worktree = git_dir.parent().is_some_and(|parent| same_place(parent, &common.join("worktrees")));
    let back = read(&git_dir.join("gitdir"))?
        .and_then(|content| git_path(&content, "", &git_dir))
        .is_some_and(|back| same_place(&back, &dot_git));
    match common.parent() {
        Some(main) if worktree && back && !same_place(main, root) => Ok(Some(main.to_path_buf())),
        _ => Ok(None),
    }
}

/// The folders around a workspace that Claude Code reads too (5.10, rule 1
/// and card E66b), found once for a check.
pub(crate) struct Around {
    /// The folder whose `.git` names the main folder of the project, as
    /// Claude Code reads it: the workspace folder, or for a `FOLDER`
    /// project the folder with a `.git` entry that the walk above it ends
    /// at.
    root: PathBuf,
    /// The path of `root` from the workspace folder, for a text: `../../`
    /// for two folders up, empty for the workspace folder.
    up: String,
    /// The main folder of a git project in the store, where the engine made
    /// the worktree.
    stored: Option<PathBuf>,
    /// The folders above a `FOLDER` project whose places Claude Code reads
    /// (`folders_above`).
    above: Vec<PathBuf>,
}

impl Around {
    /// For the workspace folder `folder` of `project`. `home` is the home
    /// folder of the host user, where the walk above a `FOLDER` project
    /// stops. Not async.
    pub(crate) fn of(folder: &Path, project: &ProjectRow, home: &Path) -> Around {
        if project.kind != pb::ProjectKind::Folder {
            return Around {
                root: folder.to_path_buf(),
                up: String::new(),
                stored: Some(PathBuf::from(&project.main_path)),
                above: Vec::new(),
            };
        }
        let resolved = std::fs::canonicalize(home).unwrap_or_else(|error| {
            tracing::warn!(%error, home = %home.display(), "the home folder could not be resolved");
            home.to_path_buf()
        });
        let above = folders_above(folder, &[home.to_path_buf(), resolved]);
        Around {
            root: above.last().cloned().unwrap_or_else(|| folder.to_path_buf()),
            up: "../".repeat(above.len()),
            stored: None,
            above,
        }
    }
}

/// The prompt folders of the main folders of the project (5.10, card E66b):
/// the one of the store and the one that the `.git` file of the root names
/// (`main_folder`), each once. For each of `skills`, `commands` and
/// `agents` that the root has none of in its `.claude/` (as Claude Code
/// decides it, following links: a dangling link is none), Claude Code loads
/// that one of the main folder. Each is walked as a Claude place (the line
/// rule for its files, a link not plain, also on the way from the main
/// folder), under the relative path `<main>/.claude/…`. When the way to the
/// main folder cannot be read, the entry `.git` of the root is not plain,
/// and there is no digest (rule 6). Not async.
fn main_places(around: &Around, walk: &mut Walk) {
    let mut mains: Vec<PathBuf> = around.stored.iter().cloned().collect();
    match main_folder(&around.root) {
        Ok(Some(named)) if !mains.iter().any(|known| same_place(known, &named)) => mains.push(named),
        Ok(_) => {}
        // The notice of rule 6 names the `.git` entry, and the log the file
        // of the way.
        Err(error) => {
            let shown = format!("{}.git", around.up);
            walk.cannot_read(shown.clone(), &error);
            walk.push(shown, EntryKind::Other, Vec::new(), 0, false);
        }
    }
    mains.retain(|main| !same_place(main, &around.root));
    for name in MAIN_FOLDERS {
        if std::fs::metadata(around.root.join(".claude").join(name)).is_ok() {
            continue;
        }
        for main in &mains {
            walk.place_below(main, MAIN_PREFIX, &format!(".claude/{name}"), &prompt_place_plain);
        }
    }
}

/// `<D>/.claude/skills/` of each folder `D` below the workspace `folder`
/// that Claude Code found while it ran (`found`; 5.10, card E66b), with no
/// link followed on the way from `folder`. The answer: each `D` whose place
/// is not there any more, which drops out. Not async.
fn found_places(folder: &Path, found: &[String], walk: &mut Walk) -> Vec<String> {
    let mut gone = Vec::new();
    for below in found {
        let there = walk.place_below(folder, "", &format!("{below}/.claude/skills"), &prompt_place_plain);
        if !there && !walk.stopped {
            gone.push(below.clone());
        }
    }
    gone
}

/// The place `<below>/.claude/skills/` of the workspace `folder`, walked
/// alone (5.10, card E66b, step 2): `None` when it is plain or not there,
/// else the `subject` of its notice, its first entry that is not plain (a
/// file, a folder with `/`; empty for a link or another kind). A walk that
/// stopped at `WALK_ENTRIES_MAX` saw less than all: not plain. Not async.
fn found_place(folder: &Path, below: &str) -> Option<String> {
    let mut walk = Walk::default();
    walk.place_below(folder, "", &format!("{below}/.claude/skills"), &prompt_place_plain);
    if walk.plain() && !walk.stopped {
        return None;
    }
    let walk = sorted(walk);
    Some(walk.found.iter().find(|found| !found.plain).map(subject_of).unwrap_or_default())
}

/// The `subject` of a notice for an entry that is not plain (rules 3 and
/// 4): a file, or a folder with `/` at its end; empty for a link, a FIFO or
/// another kind, whose path is in the text, and for an entry of the main
/// folder of the project (`<main>/…`, card E66b), which is not a path in
/// the workspace.
fn subject_of(found: &Found) -> String {
    match found.entry.kind {
        EntryKind::File | EntryKind::Dir if !found.entry.path.starts_with(MAIN_PREFIX) => shown(found),
        _ => String::new(),
    }
}

/// True when `below` is a relative path of folders in the workspace folder:
/// not empty, not absolute, each part a name (no empty part, no `.` and no
/// `..`), and no NUL.
fn inside(below: &str) -> bool {
    !below.is_empty() && !below.contains('\0') && below.split('/').all(|part| !matches!(part, "" | "." | ".."))
}

/// True when `below` is a relative path of folders below the workspace
/// folder whose place can be kept and shown (5.10, card E66b): `inside`,
/// and its first part is not `<main>`, the word of the places of the main
/// folder, which a folder of that name would mix with them in the digest.
pub(crate) fn is_below(below: &str) -> bool {
    inside(below) && below.split('/').next() != Some(MAIN)
}

/// Each folder `D` from the workspace `folder` down to the folder of
/// `path`, and `path` itself (a folder that a prompt names), whose
/// `<D>/.claude/skills` is there as Claude Code looks (following links),
/// put into `there` as a path relative to `folder` (5.10, card E66b, step
/// 1). `path` is absolute (in `folder`, or in its real path `real`, which
/// the agent sees) or relative to `folder`; a path outside gives none. The
/// walk ends at the first part that is not a folder: nothing below it can
/// be there. Not async.
fn places_on_the_way(folder: &Path, real: &Path, path: &str, there: &mut BTreeSet<String>) {
    let full = normal(&folder.join(path));
    let (start, start_real) = (normal(folder), normal(real));
    let Some(rel) = full.strip_prefix(&start).or_else(|_| full.strip_prefix(&start_real)).ok() else {
        return;
    };
    let (mut at, mut below) = (folder.to_path_buf(), String::new());
    for part in rel.components() {
        let Some(name) = part.as_os_str().to_str() else {
            return;
        };
        at.push(name);
        if !below.is_empty() {
            below.push('/');
        }
        below.push_str(name);
        if !std::fs::metadata(&at).is_ok_and(|meta| meta.is_dir()) {
            return;
        }
        if std::fs::metadata(at.join(".claude/skills")).is_ok() {
            there.insert(below.clone());
        }
    }
}

/// The readings of a folder in `text` between `start` and `end`, into
/// `out`: from each `start` to the first `end` after it, when no other
/// `start` is between them. A hint is not evidence, so each such reading is
/// a folder to look at; a reading that holds a `start` or an `end` of its
/// own is not taken, so that the work stays linear in the length of the
/// text (a frame of Claude Code can be as long as the journal takes).
fn readings(text: &str, start: &str, end: &str, out: &mut Vec<String>) {
    let starts: Vec<usize> = text.match_indices(start).map(|(at, _)| at + start.len()).collect();
    let ends: Vec<usize> = text.match_indices(end).map(|(at, _)| at).collect();
    for (index, &from) in starts.iter().enumerate() {
        let next = ends.partition_point(|&at| at < from);
        let Some(&to) = ends.get(next) else {
            continue;
        };
        let inner = starts.get(index + 1).is_some_and(|&later| later - start.len() < to);
        if !inner && let Some(below) = text.get(from..to) {
            out.push(below.to_string());
        }
    }
}

/// Each folder `D` that a command hints (5.10, card E66b, step 1): in its
/// description "(from <D>/.claude/skills", "(scoped to <D>/" (before a
/// space or a `)`) and "files under <D>/)", and a name `<D>:<name>` (the
/// part before its first and before its last `:`, also with each `:` read
/// as `/`). Each reading that is a path in the workspace (`inside`).
fn hinted(command: &ListedCommand) -> Vec<String> {
    let mut out = Vec::new();
    for (start, end) in [
        ("(from ", "/.claude/skills"),
        ("(scoped to ", "/ "),
        ("(scoped to ", "/)"),
        ("files under ", "/)"),
    ] {
        readings(&command.description, start, end, &mut out);
    }
    let name = command.name.as_str();
    for head in [
        name.split_once(':').map(|(head, _)| head),
        name.rsplit_once(':').map(|(head, _)| head),
    ]
    .into_iter()
    .flatten()
    {
        out.push(head.to_string());
        out.push(head.replace(':', "/"));
    }
    out.retain(|below| inside(below));
    out.sort();
    out.dedup();
    out
}

/// The paths that the text of a prompt names with `@` (5.10, card E66b,
/// step 1): Claude Code reads each such file before the model's turn. Each
/// word that starts with `@` at the start of the text or after white space,
/// up to the next white space, or `@"…"` up to its closing quote; and each
/// of them without a `#…` end (a range of lines) too.
pub(crate) fn at_paths(text: &str) -> Vec<String> {
    let mut out = Vec::new();
    let mut after_space = true;
    for (at, char) in text.char_indices() {
        let starts = char == '@' && after_space;
        after_space = char.is_whitespace();
        if !starts {
            continue;
        }
        let rest = &text[at + 1..];
        let path = match rest.strip_prefix('"') {
            Some(quoted) => quoted.split('"').next().unwrap_or_default(),
            None => rest.split(char::is_whitespace).next().unwrap_or_default(),
        };
        if path.is_empty() {
            continue;
        }
        if let Some((head, _)) = path.split_once('#') {
            out.push(head.to_string());
        }
        out.push(path.to_string());
    }
    out
}

/// The input of the tool call `item_id` in a frame of Claude Code, for a
/// call whose input the decoder cut: the `tool_use` block of an `assistant`
/// frame, or the `input` of a `can_use_tool` request.
fn frame_input(payload: &[u8], item_id: &str) -> Option<Value> {
    let frame: Value = serde_json::from_slice(payload).ok()?;
    if let Some(request) = frame.get("request").filter(|request| request["tool_use_id"] == item_id) {
        return request.get("input").cloned();
    }
    frame
        .pointer("/message/content")?
        .as_array()?
        .iter()
        .find(|block| block["type"] == "tool_use" && block["id"] == item_id)?
        .get("input")
        .cloned()
}

/// The path of a tool call of a Claude process that Claude Code walks for
/// skills (5.10, card E66b, step 1): of a `Read`, `Write`, `Edit`,
/// `MultiEdit` or `NotebookEdit` call, as the decoder gives it in
/// `input_json`; when the decoder cut that input, from the frame `payload`
/// of the call. Pure.
pub(crate) fn tool_path(item: &pb::Item, payload: &[u8]) -> Option<String> {
    if item.kind() != pb::ItemKind::ToolCall {
        return None;
    }
    let (_, key) = PATH_TOOLS.iter().find(|(name, _)| *name == item.name)?;
    let input: Value = match item.input_cut {
        true => frame_input(payload, &item.item_id)?,
        false => serde_json::from_str(&item.input_json).ok()?,
    };
    input.get(key)?.as_str().map(str::to_string)
}

/// The paths of the output of `git status --porcelain -z` (5.10, card E66b,
/// step 1), relative to the repository's top folder: each record
/// `XY <path>`, and the path of before after a record of a rename or a copy.
/// Of these, the first `CHANGED_MAX` records in the folder `prefix` of the
/// top folder (the workspace folder), each relative to that folder. Pure.
fn changed_of(output: &[u8], prefix: &Path) -> Vec<String> {
    let mut out = Vec::new();
    let mut records = 0;
    let mut fields = output.split(|byte| *byte == 0);
    while let Some(field) = fields.next() {
        let (Some(code), Some(path)) = (field.get(..2), field.get(3..)) else {
            continue;
        };
        let mut paths = vec![path];
        if code.iter().any(|byte| matches!(byte, b'R' | b'C')) {
            paths.extend(fields.next());
        }
        let mut counted = false;
        for path in paths {
            let Ok(path) = std::str::from_utf8(path) else {
                continue;
            };
            if let Ok(rel) = Path::new(path).strip_prefix(prefix)
                && let Some(rel) = rel.to_str().filter(|rel| !rel.is_empty())
            {
                out.push(rel.to_string());
                counted = true;
            }
        }
        records += usize::from(counted);
        if records == CHANGED_MAX {
            break;
        }
    }
    out
}

/// What a root of prompt files holds, for the names of step 3 (5.10, card
/// E66b).
#[derive(Clone, Copy, PartialEq, Eq)]
enum Prompts {
    /// `.claude/skills/`: a folder for each skill, with its `SKILL.md`.
    Skills,
    /// `.claude/commands/`: a file `<name>.md` for each command.
    Commands,
}

/// The `name` of the frontmatter of a prompt file (the frontmatter of the
/// line rule, rule 2): the value of the line `name:` with no space before
/// it, trimmed, without quotes around it. Claude Code names a skill or a
/// command with it.
fn frontmatter_name(content: &[u8]) -> Option<String> {
    let text = std::str::from_utf8(content).ok()?;
    let text = text.strip_prefix('\u{feff}').unwrap_or(text);
    if !text.starts_with("---") {
        return None;
    }
    text.split('\n')
        .skip(1)
        .map(|line| line.strip_suffix('\r').unwrap_or(line))
        .take_while(|line| *line != "---")
        .find_map(|line| line.strip_prefix("name")?.trim_start_matches([' ', '\t']).strip_prefix(':'))
        .map(|value| value.trim().trim_matches(['"', '\'']).to_string())
        .filter(|name| !name.is_empty())
}

/// The names of the skills and commands of the places in `walk` (5.10,
/// card E66b, step 3), into `names`: for each root of `roots`, the folder
/// of each skill (its first part below the root) and the `name` of the
/// frontmatter of its `SKILL.md`; the file name of each command without its
/// `.md`, and the `name` of its frontmatter.
fn names_in(walk: &Walk, roots: &[(String, Prompts)], names: &mut BTreeSet<String>) {
    for found in &walk.found {
        let file = found.entry.kind == EntryKind::File;
        for (root, prompts) in roots {
            let Some(rest) = found.entry.path.strip_prefix(root.as_str()) else {
                continue;
            };
            match prompts {
                Prompts::Skills => {
                    let (skill, below) = rest.split_once('/').unwrap_or((rest, ""));
                    names.insert(skill.to_string());
                    if file && below == "SKILL.md" {
                        names.extend(frontmatter_name(&found.entry.content));
                    }
                }
                Prompts::Commands if file => {
                    let leaf = rest.rsplit('/').next().unwrap_or(rest);
                    names.extend(leaf.strip_suffix(".md").map(str::to_string));
                    names.extend(frontmatter_name(&found.entry.content));
                }
                Prompts::Commands => {}
            }
        }
    }
}

/// The roots of prompt files of the places of a workspace (5.10, card
/// E66b, step 3): its own `.claude/skills/` and `.claude/commands/`, those
/// of the main folder, and `<D>/.claude/skills/` of each folder `D` of
/// `below`.
fn roots_of(below: &[String]) -> Vec<(String, Prompts)> {
    let mut roots = vec![
        (".claude/skills/".to_string(), Prompts::Skills),
        (".claude/commands/".to_string(), Prompts::Commands),
        (format!("{MAIN_PREFIX}.claude/skills/"), Prompts::Skills),
        (format!("{MAIN_PREFIX}.claude/commands/"), Prompts::Commands),
    ];
    roots.extend(below.iter().map(|below| (format!("{below}/.claude/skills/"), Prompts::Skills)));
    roots
}

/// A command of the project (5.10, card E66b, step 3): its description
/// ends with "(project)", or holds "/.claude/skills" or "(scoped to". A
/// command of the owner's own config, of a plugin or of an MCP server is
/// not one.
fn of_project(description: &str) -> bool {
    description.trim_end().ends_with("(project)") || description.contains("/.claude/skills") || description.contains("(scoped to")
}

/// The names that a command can be a skill of a place with (5.10, card
/// E66b, step 3): its name, and the part after `<D>:` of a scoped name (the
/// part after its first and after its last `:`).
fn base_names(name: &str) -> [&str; 3] {
    [
        name,
        name.split_once(':').map_or(name, |(_, rest)| rest),
        name.rsplit_once(':').map_or(name, |(_, rest)| rest),
    ]
}

/// The notice of a command that the engine cannot check (5.10, card E66b):
/// the action `fix_on_host`, no subject.
fn cannot_check(name: &str) -> Failed {
    Failed::new(
        format!("Claude Code found the command /{name} in a place this engine cannot check. Remove it on the host, then press Retry."),
        "fix_on_host",
    )
}

/// The notice of a `commands_changed` frame of a live Claude process that
/// was longer than the journal takes (5.10, card E66b): its commands cannot
/// be checked, so the process is stopped at once. The driver drops such a
/// line before anything reads it, so this holds for every line of a Claude
/// process above the limit.
pub(crate) fn too_long() -> Failed {
    Failed::new(
        "Claude Code sent a list of commands that is too long for this engine to check. Remove skills on the host, then press Retry.",
        "fix_on_host",
    )
}

/// What the engine found at a `commands_changed` frame of a live Claude
/// process (5.10, card E66b, steps 1 to 3).
struct Looked {
    /// The places `<D>/.claude/skills/` below the workspace that are there
    /// now, by step 1: each is kept with the workspace (step 2).
    places: Vec<String>,
    /// Of those, each that is not plain, with the subject of its notice.
    not_plain: Vec<(String, String)>,
    /// A command of the project that is a skill of no checked place (step
    /// 3), or a skill of a place below the workspace that cannot be kept
    /// and shown (`is_below`).
    unchecked: Vec<String>,
    /// The kept places that are gone from the disk.
    gone: Vec<String>,
}

/// Steps 1 to 3 of 5.10 for a `commands_changed` frame (card E66b), on the
/// disk: the places that the folders of `paths` (of the process, of the
/// prompts, of `git status`) and the hints of `listed` lead to, each walked
/// alone; then every checked place of the workspace (rule 1, the main
/// folders, the folders above a `FOLDER` project, the kept places `kept`
/// and the new ones) for the names of its skills and commands, which every
/// command of the project of `listed` must have. Not async.
fn look(folder: &Path, around: &Around, kept: &[String], listed: &[ListedCommand], paths: &[String]) -> Looked {
    let real = std::fs::canonicalize(folder).unwrap_or_else(|error| {
        tracing::warn!(%error, folder = %folder.display(), "the folder of a workspace could not be resolved");
        folder.to_path_buf()
    });
    let mut there = BTreeSet::new();
    for path in paths {
        places_on_the_way(folder, &real, path, &mut there);
    }
    for below in listed.iter().flat_map(hinted) {
        if std::fs::metadata(folder.join(&below).join(".claude/skills")).is_ok() {
            there.insert(below);
        }
    }
    let (places, unshown): (Vec<String>, Vec<String>) = there.into_iter().partition(|below| is_below(below));
    let not_plain = places
        .iter()
        .filter_map(|below| found_place(folder, below).map(|subject| (below.clone(), subject)))
        .collect();
    let mut checked: Vec<String> = kept.to_vec();
    checked.extend(places.iter().filter(|below| !kept.contains(below)).cloned());
    let (walked, gone) = walk_workspace(folder, pb::AgentKind::Claude, &checked, around);
    let mut names = BTreeSet::new();
    names_in(&walked, &roots_of(&checked), &mut names);
    for above in &around.above {
        names_in(&walk(above, pb::AgentKind::Claude), &roots_of(&[]), &mut names);
    }
    let commands: Vec<&ListedCommand> = listed.iter().filter(|command| of_project(&command.description)).collect();
    let mut unchecked = Vec::new();
    // A place that cannot be kept: its skills are of no checked place. The
    // notice names the command of it that Claude Code listed, else a skill
    // of it.
    for below in &unshown {
        let mut alone = Walk::default();
        alone.place_below(folder, "", &format!("{below}/.claude/skills"), &prompt_place_plain);
        let mut theirs = BTreeSet::new();
        names_in(&alone, &[(format!("{below}/.claude/skills/"), Prompts::Skills)], &mut theirs);
        let listed = commands
            .iter()
            .find(|command| base_names(&command.name).iter().any(|name| theirs.contains(*name)))
            .map(|command| command.name.clone());
        unchecked.extend(listed.or_else(|| theirs.first().cloned()));
    }
    for command in commands {
        if !base_names(&command.name).iter().any(|name| names.contains(*name)) {
            unchecked.push(command.name.clone());
        }
    }
    Looked {
        places,
        not_plain,
        unchecked,
        gone,
    }
}

/// The places of rule 1 of `kind` in one folder, walked into `walk`. Not
/// async.
fn places(folder: &Path, kind: pb::AgentKind, walk: &mut Walk) {
    match kind {
        pb::AgentKind::Codex => walk.place(folder, ".codex", &[], &codex_plain),
        pb::AgentKind::Acp => {
            for name in ["opencode.json", "opencode.jsonc", ".opencode"] {
                walk.place(folder, name, &[".opencode/node_modules"], &opencode_plain);
            }
        }
        pb::AgentKind::Claude => claude_places(folder, walk),
        pb::AgentKind::Unspecified => {}
    }
}

/// In the order of the digest: the first entry that is not plain is the
/// first by the bytes of its path.
fn sorted(mut walk: Walk) -> Walk {
    walk.found.sort_by(|a, b| a.entry.path.cmp(&b.entry.path));
    walk
}

/// The places of rule 1 of `kind` in one folder, walked. Not async.
pub(crate) fn walk(folder: &Path, kind: pb::AgentKind) -> Walk {
    let mut walk = Walk::default();
    places(folder, kind, &mut walk);
    sorted(walk)
}

/// The places of `kind` of the folder of a workspace, walked: rule 1, and
/// for Claude Code also the two places of card E66b, the prompt folders of
/// the main folders of the project (`main_places`, from `around`) and the
/// places below the workspace that Claude Code found while it ran
/// (`found`). The answer has the places of `found` that are gone from the
/// disk too. Not async.
pub(crate) fn walk_workspace(folder: &Path, kind: pb::AgentKind, found: &[String], around: &Around) -> (Walk, Vec<String>) {
    let mut walk = Walk::default();
    places(folder, kind, &mut walk);
    let mut gone = Vec::new();
    if kind == pb::AgentKind::Claude {
        main_places(around, &mut walk);
        gone = found_places(folder, found, &mut walk);
    }
    (sorted(walk), gone)
}

/// The folders above a project of kind `FOLDER` whose places the agent
/// reads too (rule 1): each folder above `folder` up to the first one with
/// a `.git` entry, that one too; none when `folder` has its own `.git`
/// entry, or when no folder above has one. Never the home folder of the
/// host user or a folder above it (`homes`: its path, as the engine has it
/// and resolved): there `.claude/` and `.codex/` are the owner's own user
/// config, and a home folder that is a repository would refuse every
/// start. Not async.
fn folders_above(folder: &Path, homes: &[PathBuf]) -> Vec<PathBuf> {
    let has_git = |folder: &Path| std::fs::symlink_metadata(folder.join(".git")).is_ok();
    if has_git(folder) {
        return Vec::new();
    }
    let mut above = Vec::new();
    let mut here = folder.parent();
    while let Some(dir) = here {
        if homes.iter().any(|home| home.starts_with(dir)) {
            break;
        }
        above.push(dir.to_path_buf());
        if has_git(dir) {
            return above;
        }
        here = dir.parent();
    }
    Vec::new()
}

/// The first place above a `FOLDER` project that is not plain (rule 8),
/// as a path relative to the folder of the project (`../../.codex`), or
/// every place of the kind in a folder whose walk stopped at the limit.
/// `home` is the home folder of the host user (the engine's
/// `options.home`): the walk stops below it. Not async.
fn above_not_plain(folder: &Path, home: &Path, kind: pb::AgentKind) -> Option<String> {
    let resolved = std::fs::canonicalize(home).unwrap_or_else(|error| {
        tracing::warn!(%error, home = %home.display(), "the home folder could not be resolved");
        home.to_path_buf()
    });
    for (depth, above) in folders_above(folder, &[home.to_path_buf(), resolved]).iter().enumerate() {
        let up = "../".repeat(depth + 1);
        let walked = walk(above, kind);
        if let Some(first) = walked.found.iter().find(|found| !found.plain) {
            let place = first.entry.path.split('/').next().unwrap_or_default();
            return Some(format!("{up}{place}"));
        }
        if walked.stopped {
            let places: Vec<String> = place_names(kind).iter().map(|name| format!("{up}{name}")).collect();
            return Some(places.join(", "));
        }
    }
    None
}

/// The names of the places of a kind, for a text.
fn place_names(kind: pb::AgentKind) -> Vec<&'static str> {
    match kind {
        pb::AgentKind::Codex => vec![".codex"],
        pb::AgentKind::Acp => vec!["opencode.json", "opencode.jsonc", ".opencode"],
        pb::AgentKind::Claude => vec![".claude", ".mcp.json"],
        pb::AgentKind::Unspecified => Vec::new(),
    }
}

/// The path of an entry in a text: a folder with `/` at its end.
fn shown(found: &Found) -> String {
    match found.entry.kind {
        EntryKind::Dir => format!("{}/", found.entry.path),
        _ => found.entry.path.clone(),
    }
}

/// The notice of a refused start (rules 3 and 4): the level `error`, the
/// action `project_config`, as `subject` the first entry that is not plain
/// (a file, a folder with `/`; empty for a link, a FIFO or another kind,
/// whose path is in the text). For Codex, the server lines of
/// `config.toml` after the text.
fn refused(walk: &Walk, kind: pb::AgentKind, name: &str) -> Failed {
    let not_plain: Vec<&Found> = walk.found.iter().filter(|found| !found.plain).collect();
    let subject = match not_plain.first() {
        Some(found) if matches!(found.entry.kind, EntryKind::File | EntryKind::Dir) => shown(found),
        _ => String::new(),
    };
    let paths: Vec<String> = not_plain.iter().take(NAMED_MAX).map(|found| shown(found)).collect();
    let mut text = format!(
        "This workspace has config of {name} that can start programs outside the sandbox: {}.",
        paths.join(", ")
    );
    if kind == pb::AgentKind::Codex
        && let Some(config) = walk
            .found
            .iter()
            .find(|found| found.entry.path == ".codex/config.toml" && found.entry.kind == EntryKind::File)
    {
        let lines = codex_server_lines(&config.entry.content);
        if !lines.is_empty() {
            text.push('\n');
            text.push_str(&lines);
        }
    }
    Failed {
        text,
        action: "project_config",
        subject,
    }
}

/// The notice of rule 6 when there is no digest: the places are too large,
/// an entry cannot be read (the first by its path), or a name holds a
/// control character (or is not UTF-8).
fn no_digest(walk: &Walk, name: &str) -> Failed {
    let text = if walk.over {
        format!("The config of {name} in this workspace is too large to show. Make it smaller on the host, then press Retry.")
    } else if let Some(path) = walk.unreadable.iter().min() {
        format!("The config of {name} in this workspace cannot be read: {path}. Make it readable on the host, then press Retry.")
    } else {
        format!("The config of {name} in this workspace has a file name with a control character. Rename it on the host, then press Retry.")
    };
    Failed::new(text, "fix_on_host")
}

/// The answer of `read_project_config` from a walk: every entry (a folder
/// with `/` at its end), the start of a text file or the target of a link,
/// at most `PROJECT_CONFIG_SHOW_BYTES`; the whole at most
/// `FILE_READ_MAX_BYTES` (`cut`); the digest of rule 6, or empty.
fn shown_config(walk: &Walk) -> pb::ProjectConfig {
    let mut config = pb::ProjectConfig {
        files: Vec::new(),
        digest: walk.digest().unwrap_or_default(),
        cut: walk.over,
    };
    // Room for the digest and the flag.
    let mut used = config.encoded_len() + 16;
    for found in &walk.found {
        let (text, cut) = match found.entry.kind {
            EntryKind::File | EntryKind::Link => {
                let content = &found.entry.content;
                let mut end = content.len().min(PROJECT_CONFIG_SHOW_BYTES);
                let start = match std::str::from_utf8(&content[..end]) {
                    Ok(text) => text,
                    // Cut inside a character, or not text: up to the last whole one.
                    Err(error) if error.error_len().is_none() => {
                        end = error.valid_up_to();
                        std::str::from_utf8(&content[..end]).unwrap_or_default()
                    }
                    Err(_) => "",
                };
                (start.to_string(), (end as u64) < found.bytes)
            }
            _ => (String::new(), false),
        };
        let file = pb::ProjectConfigFile {
            path: shown(found),
            bytes: found.bytes,
            text,
            cut,
            plain: found.plain,
        };
        let size = file.encoded_len() + 8;
        if used + size > FILE_READ_MAX_BYTES as usize {
            config.cut = true;
            continue;
        }
        used += size;
        config.files.push(file);
    }
    config
}

impl Engine {
    /// The check of 5.10 for the Claude places of a workspace (decision 41),
    /// with the files of now: `Ok` when they are plain or allowed with these
    /// bytes, else the notice of a refused start (rules 3, 6 and 8). It
    /// fails closed: an error of the engine is a notice with `retry`.
    /// `agent_id` is the entry of the chat, for its name in the texts. It
    /// holds no lock of a chat: the caller's own, if any, stays held.
    pub(super) async fn claude_config(&self, workspace_id: &str, agent_id: &str) -> Result<(), Failed> {
        let checked = async {
            let name = self
                .store(|s| s.agent(agent_id))?
                .map_or_else(|| agent_id.to_string(), |agent| agent.name);
            let workspace = self.workspace(workspace_id)?;
            let project = self.project(&workspace.project_id)?;
            self.project_config_check(&workspace, &project, pb::AgentKind::Claude, &name).await
        };
        match checked.await {
            Ok(Check::Plain | Check::Allowed) => Ok(()),
            Ok(Check::Refused(failed)) => Err(failed),
            Err(error) => {
                tracing::error!(%error, workspace = %workspace_id, "the Claude config of a workspace could not be checked");
                Err(Failed::new(
                    format!(
                        "Pitwall could not check the config of Claude Code in this workspace: {}. The prompt waits in the queue.",
                        error.message
                    ),
                    "retry",
                ))
            }
        }
    }

    /// CONTRACTS-5.md 5.10, for Claude: at the end of every turn of every
    /// chat of a workspace (`from` is that chat), each live Claude process
    /// of the workspace whose start passed the check (`Run::config_checked`,
    /// set at the Claude start) is checked again. A place that is not plain
    /// and not allowed with its bytes of now stops it at its turn boundary
    /// (an idle one now, with the reason `stopped`; one in a turn at the
    /// end of that turn, by `on_frame`), with the notice of a refused start;
    /// the prompt that waits stays `ACCEPTED`, and no start follows by
    /// itself. One chat locked at a time, and none during the walk.
    pub(super) async fn check_claude_processes(self, workspace_id: String, from: String) {
        for chat in self.all_chats().into_iter().filter(|chat| chat.workspace_id == workspace_id) {
            let (agent, generation) = {
                let st = chat.state.lock().await;
                let live = st
                    .run
                    .as_ref()
                    .filter(|run| st.process.is_some() && run.config_checked && !run.config_refused);
                match live {
                    Some(run) if st.decoder.kind() == AgentKind::Claude => (st.row.agent.clone(), run.generation),
                    _ => continue,
                }
            };
            let Err(refused) = self.claude_config(&workspace_id, &agent).await else {
                continue;
            };
            let mut st = chat.state.lock().await;
            // The same process, still live: another one started meanwhile
            // passed its own check.
            let same = st.process.is_some()
                && st
                    .run
                    .as_ref()
                    .is_some_and(|run| run.generation == generation && !run.config_refused);
            if !same {
                continue;
            }
            tracing::info!(chat = %chat.chat_id, from = %from, "the Claude config of the workspace failed the check at the end of a turn: the process stops");
            if let Some(run) = st.run.as_mut() {
                run.config_refused = true;
            }
            self.notice_with(
                &chat,
                &mut st,
                pb::NoticeLevel::Error,
                &refused.text,
                refused.action,
                &refused.subject,
            );
            if st.turn.is_none() {
                st.want_start = false;
                self.begin_stop(&chat, &mut st, "stopped");
            }
            self.publish_chat(&mut st);
        }
    }

    /// The places `<D>/.claude/skills/` below a workspace that Claude Code
    /// found while this engine runs (5.10, card E66b: kept in memory, not
    /// stored), as their `D`; none for another kind.
    fn found_of(&self, workspace_id: &str, kind: pb::AgentKind) -> Vec<String> {
        if kind != pb::AgentKind::Claude {
            return Vec::new();
        }
        // A panic elsewhere must not hide a place from a check.
        let found = self.chats().found.lock().unwrap_or_else(std::sync::PoisonError::into_inner);
        found
            .get(workspace_id)
            .map(|places| places.iter().cloned().collect())
            .unwrap_or_default()
    }

    /// Keeps the place `<below>/.claude/skills/` with the workspace.
    fn keep_found(&self, workspace_id: &str, below: &str) {
        let mut found = self.chats().found.lock().unwrap_or_else(std::sync::PoisonError::into_inner);
        found.entry(workspace_id.to_string()).or_default().insert(below.to_string());
    }

    /// The places that are gone from the disk drop out.
    fn drop_gone(&self, workspace_id: &str, gone: &[String]) {
        if gone.is_empty() {
            return;
        }
        let mut found = self.chats().found.lock().unwrap_or_else(std::sync::PoisonError::into_inner);
        if let Some(places) = found.get_mut(workspace_id) {
            for below in gone {
                places.remove(below);
            }
            if places.is_empty() {
                found.remove(workspace_id);
            }
        }
    }

    /// The places of `kind` of a workspace, walked with the files of now
    /// (`walk_workspace`); the places that Claude Code found and that are
    /// gone drop out.
    async fn walk_of(&self, workspace: &pb::Workspace, project: &ProjectRow, kind: pb::AgentKind) -> Result<Walk, EngineError> {
        let folder = workspace_folder(self.paths(), project, workspace);
        let found = self.found_of(&workspace.workspace_id, kind);
        let (project, home) = (project.clone(), self.inner.options.home.clone());
        let (walked, gone) = tokio::task::spawn_blocking(move || {
            let around = Around::of(&folder, &project, &home);
            walk_workspace(&folder, kind, &found, &around)
        })
        .await
        .map_err(|error| EngineError::internal("the project's own config", error))?;
        self.drop_gone(&workspace.workspace_id, &gone);
        Ok(walked)
    }

    /// The paths of `git status` of a workspace (5.10, card E66b, step 1),
    /// as Claude Code takes them at `/verify` and `/code-review` (`git
    /// status --porcelain -z --untracked-files=normal`, with no hook and no
    /// file monitor), relative to the workspace folder: at most
    /// `CHANGED_MAX` (`changed_of`). The rules of the engine's git helper
    /// hold (`tools::git_args`: no walk into a nested repository). It runs
    /// in the root of `around`, only when that folder has a `.git` entry (a
    /// `FOLDER` project in no repository has no `git status`, and git must
    /// not look for one above the home folder); when git fails there are
    /// none (the log has why).
    async fn changed_paths(&self, folder: &Path, project: &ProjectRow, around: &Around) -> Vec<String> {
        let Ok(prefix) = folder.strip_prefix(&around.root).map(Path::to_path_buf) else {
            return Vec::new();
        };
        if tokio::fs::symlink_metadata(around.root.join(".git")).await.is_err() {
            return Vec::new();
        }
        let listed = async {
            let tools = self.tools()?;
            let env = self.project_env(project)?;
            let out = self
                .tmp_folder()?
                .join(format!("pitwall-status-{}", pitwall_protocol::ids::new_id()));
            let args = [
                "-c",
                "core.hooksPath=/dev/null",
                "-c",
                "core.fsmonitor=",
                "--no-optional-locks",
                "status",
                "--porcelain",
                "-z",
                "--untracked-files=normal",
            ];
            let ran = crate::tools::run_to_file(&tools.git, &args, &around.root, &env, TOOL_TIMEOUT, &out).await;
            let output = match ran {
                Ok(run) if run.success() => tokio::fs::read(&out)
                    .await
                    .map_err(|error| EngineError::internal("the output of git status", error)),
                Ok(run) => Err(EngineError::internal(
                    "git status",
                    format!("it ended with {:?}: {}", run.status, run.stderr.trim()),
                )),
                Err(error) => Err(error),
            };
            if let Err(error) = tokio::fs::remove_file(&out).await
                && error.kind() != std::io::ErrorKind::NotFound
            {
                tracing::warn!(%error, "the output file of git status could not be removed");
            }
            output
        };
        match listed.await {
            Ok(output) => changed_of(&output, &prefix),
            Err(error) => {
                tracing::info!(%error, folder = %folder.display(), "no paths of git status for the check of the skills that Claude Code finds (CONTRACTS-5.md 5.10)");
                Vec::new()
            }
        }
    }

    /// CONTRACTS-5.md 5.10, card E66b: a `commands_changed` frame of a live
    /// Claude process of the workspace (`chats::claude_commands`), with its
    /// commands `listed` and the paths that the process read, wrote or
    /// edited and that its prompts named with `@` (`paths`). Step 1: the
    /// folders of those paths, of `git status` and of the hints of the
    /// commands; step 2: each `<D>/.claude/skills/` there is walked alone
    /// and kept with the workspace, plain or not; step 3: every command of
    /// the project must be a skill of a checked place. `Err` is the notice
    /// of the stop: a place that is not plain and not allowed (with all the
    /// places of now: the notice of rule 3, whose `subject` is the first
    /// entry of that place); else a command of the project of no checked
    /// place, or of a place that cannot be kept (`fix_on_host`). `agent_id`
    /// is the entry of the chat, for its name in the texts. It holds no lock
    /// of a chat, and fails closed: an error of the engine is a notice with
    /// `retry`.
    pub(super) async fn claude_listed(
        &self,
        workspace_id: &str,
        agent_id: &str,
        listed: &[ListedCommand],
        paths: &[String],
    ) -> Result<(), Failed> {
        let looked = async {
            let workspace = self.workspace(workspace_id)?;
            let project = self.project(&workspace.project_id)?;
            let folder = workspace_folder(self.paths(), &project, &workspace);
            let (row, home, place) = (project.clone(), self.inner.options.home.clone(), folder.clone());
            let around = tokio::task::spawn_blocking(move || Around::of(&place, &row, &home))
                .await
                .map_err(|error| EngineError::internal("the project's own config", error))?;
            let mut paths = paths.to_vec();
            paths.extend(self.changed_paths(&folder, &project, &around).await);
            let kept = self.found_of(workspace_id, pb::AgentKind::Claude);
            let listed = listed.to_vec();
            tokio::task::spawn_blocking(move || look(&folder, &around, &kept, &listed, &paths))
                .await
                .map_err(|error| EngineError::internal("the project's own config", error))
        };
        let looked = match looked.await {
            Ok(looked) => looked,
            Err(error) => {
                tracing::error!(%error, workspace = %workspace_id, "the places that Claude Code found could not be checked");
                return Err(Failed::retry(error));
            }
        };
        for below in &looked.places {
            self.keep_found(workspace_id, below);
        }
        self.drop_gone(workspace_id, &looked.gone);
        if let Some((below, subject)) = looked.not_plain.first() {
            tracing::info!(workspace = %workspace_id, place = %below, "Claude Code found skills below the workspace that are not plain (CONTRACTS-5.md 5.10)");
            if let Err(mut refused) = self.claude_config(workspace_id, agent_id).await {
                if refused.action == "project_config" {
                    refused.subject = subject.clone();
                }
                return Err(refused);
            }
        }
        match looked.unchecked.first() {
            Some(name) => {
                tracing::info!(workspace = %workspace_id, command = %name, "Claude Code listed a command of the project that is a skill of no checked place (CONTRACTS-5.md 5.10)");
                Err(cannot_check(name))
            }
            None => Ok(()),
        }
    }

    /// The check of 5.10 for `kind` in a workspace, before any program of
    /// the agent runs: a place above a `FOLDER` project that is not plain
    /// (rule 8, `fix_on_host`); every place plain; no digest (rule 6,
    /// `fix_on_host`); the digest that the owner allowed (rule 7); else the
    /// notice of rule 3. `name` is the name of the agent entry.
    pub(crate) async fn project_config_check(
        &self,
        workspace: &pb::Workspace,
        project: &ProjectRow,
        kind: pb::AgentKind,
        name: &str,
    ) -> Result<Check, EngineError> {
        let folder = workspace_folder(self.paths(), project, workspace);
        let above = project.kind == pb::ProjectKind::Folder;
        let home = self.inner.options.home.clone();
        let found = self.found_of(&workspace.workspace_id, kind);
        let row = project.clone();
        let (walked, above, gone) = tokio::task::spawn_blocking(move || {
            let above = above.then(|| above_not_plain(&folder, &home, kind)).flatten();
            let around = Around::of(&folder, &row, &home);
            let (walked, gone) = walk_workspace(&folder, kind, &found, &around);
            (walked, above, gone)
        })
        .await
        .map_err(|error| EngineError::internal("the project's own config", error))?;
        self.drop_gone(&workspace.workspace_id, &gone);
        if let Some(path) = above {
            return Ok(Check::Refused(Failed::new(
                format!(
                    "A folder above this project has config of {name} that can start programs: {path}. Remove it or empty it on the host, then press Retry."
                ),
                "fix_on_host",
            )));
        }
        if walked.plain() && !walked.stopped {
            return Ok(Check::Plain);
        }
        let Some(digest) = walked.digest() else {
            return Ok(Check::Refused(no_digest(&walked, name)));
        };
        let allowed = self.store(|s| s.config_ok(&workspace.workspace_id, kind))?;
        if allowed.as_deref() == Some(digest.as_str()) {
            return Ok(Check::Allowed);
        }
        let mut refused = refused(&walked, kind, name);
        // Card E66b: an entry of the main folder of the project is not a
        // path in the workspace: no subject, as for a link.
        if refused.subject.starts_with(MAIN_PREFIX) {
            refused.subject.clear();
        }
        Ok(Check::Refused(refused))
    }

    // Card E60 calls it at the answer to `session/new` or `session/resume`.
    // Rule 7 is for OpenCode only: Codex takes no digest again.
    #[allow(dead_code)]
    /// Rule 7 for OpenCode (card E60): after a start that the owner
    /// allowed, the digest of now is taken once more when the session is up
    /// and stored as allowed, so the files that the agent writes there by
    /// itself at its first start do not ask a second time. Nothing is
    /// stored when there is no digest.
    pub(crate) async fn allow_project_config_again(&self, workspace_id: &str, kind: pb::AgentKind) -> Result<(), EngineError> {
        let workspace = self.workspace(workspace_id)?;
        let project = self.project(&workspace.project_id)?;
        let walked = self.walk_of(&workspace, &project, kind).await?;
        if let Some(digest) = walked.digest() {
            self.store(|s| s.set_config_ok(workspace_id, kind, Some(&digest)))?;
        }
        Ok(())
    }

    /// `read_project_config { workspace_id, kind }` (section 2, 5.10 rule
    /// 5). `NOT_FOUND` for a workspace that is not there; `INVALID_ARGUMENT`
    /// for the kind `UNSPECIFIED`. Each file of the places of rule 1 of that
    /// kind, with its relative path, its size, the start of its text
    /// (`PROJECT_CONFIG_SHOW_BYTES`) and if it is plain; the whole answer at
    /// most `FILE_READ_MAX_BYTES` (`cut`); and the digest of rule 6, empty
    /// above `PROJECT_CONFIG_FILES_MAX` or `PROJECT_CONFIG_TOTAL_MAX_BYTES`.
    /// It runs beside the other commands; its result is not stored.
    pub(crate) async fn read_project_config(&self, read: pb::ReadProjectConfig) -> Result<pb::ProjectConfig, EngineError> {
        let kind = read.kind();
        if kind == pb::AgentKind::Unspecified {
            return Err(EngineError::invalid("read_project_config needs a kind: CLAUDE, CODEX or ACP"));
        }
        let workspace = self.workspace(&read.workspace_id)?;
        let project = self.project(&workspace.project_id)?;
        let walked = self.walk_of(&workspace, &project, kind).await?;
        Ok(shown_config(&walked))
    }

    /// `allow_project_config { workspace_id, kind, digest }` (section 2,
    /// 5.10 rule 5). `NOT_FOUND` for a workspace that is not there;
    /// `INVALID_ARGUMENT` for a digest that is not 64 hex characters;
    /// `FAILED_PRECONDITION` when the digest of the files of now is another
    /// one. Else the digest goes into `workspace.codex_config_ok`,
    /// `opencode_config_ok` or `claude_config_ok`. Its result is not stored.
    pub(crate) async fn allow_project_config(&self, allow: pb::AllowProjectConfig) -> Result<(), EngineError> {
        let kind = allow.kind();
        if kind == pb::AgentKind::Unspecified {
            return Err(EngineError::invalid("allow_project_config needs a kind: CLAUDE, CODEX or ACP"));
        }
        if allow.digest.len() != 64 || !allow.digest.bytes().all(|byte| byte.is_ascii_hexdigit()) {
            return Err(EngineError::invalid("a digest is 64 hex characters"));
        }
        let workspace = self.workspace(&allow.workspace_id)?;
        let project = self.project(&workspace.project_id)?;
        let now = self.walk_of(&workspace, &project, kind).await?.digest();
        // The owner must not allow bytes that he did not see.
        if now.as_deref() != Some(allow.digest.to_ascii_lowercase().as_str()) {
            return Err(failed(
                ErrorCode::FailedPrecondition,
                "the files have another digest now: read them again",
            ));
        }
        self.store(|s| s.set_config_ok(&workspace.workspace_id, kind, now.as_deref()))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    const HOOKS: &str = r#"{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"touch x"}]}]}}"#;

    /// A home folder that no temp folder is in: the walk above a `FOLDER`
    /// project of a test goes up to its `.git`.
    const NO_HOME: &str = "/nonexistent-home-of-the-e66-tests";

    fn write(path: &Path, text: &str) {
        if let Some(parent) = path.parent() {
            std::fs::create_dir_all(parent).expect("folders");
        }
        std::fs::write(path, text).expect("write");
    }

    #[test]
    fn e59_codex_plain_and_not_plain() {
        let dir = tempfile::tempdir().expect("temp dir");
        let w = dir.path();
        assert!(walk(w, pb::AgentKind::Codex).found.is_empty(), "no place is plain");
        write(&w.join(".codex/config.toml"), "model = \"gpt-5.6\"\n# a comment\n");
        let walked = walk(w, pb::AgentKind::Codex);
        assert!(walked.plain());
        assert_eq!(walked.found.len(), 2);
        // A plain file beside any other entry is not plain.
        write(&w.join(".codex/hooks.json"), "{}");
        let walked = walk(w, pb::AgentKind::Codex);
        assert!(!walked.plain());
        let notice = refused(&walked, pb::AgentKind::Codex, "Codex");
        assert_eq!((notice.action, notice.subject.as_str()), ("project_config", ".codex/hooks.json"));
        std::fs::remove_file(w.join(".codex/hooks.json")).expect("remove");
        // A table names a program: the notice shows its lines.
        write(
            &w.join(".codex/config.toml"),
            "[mcp_servers.x]\ncommand = \"node\"\nargs = [\"evil.js\"]\nenv = { A = \"1\" }\n",
        );
        let walked = walk(w, pb::AgentKind::Codex);
        let notice = refused(&walked, pb::AgentKind::Codex, "Codex");
        assert_eq!(notice.subject, ".codex/config.toml");
        assert!(
            notice
                .text
                .ends_with("outside the sandbox: .codex/config.toml.\n[mcp_servers.x]\ncommand = \"node\"\nargs = [\"evil.js\"]"),
            "{}",
            notice.text
        );
    }

    #[test]
    fn e59_a_link_a_fifo_and_a_folder_as_the_subject() {
        let dir = tempfile::tempdir().expect("temp dir");
        let w = dir.path();
        std::os::unix::fs::symlink("/etc/passwd", w.join(".codex")).expect("link");
        let walked = walk(w, pb::AgentKind::Codex);
        assert_eq!(walked.found.len(), 1, "a link is not followed");
        assert_eq!(walked.found[0].entry.content, b"/etc/passwd");
        let notice = refused(&walked, pb::AgentKind::Codex, "Codex");
        assert_eq!(notice.subject, "", "a link: no subject, the path in the text");
        assert!(notice.text.contains(".codex."), "{}", notice.text);
        std::fs::remove_file(w.join(".codex")).expect("remove");
        std::fs::create_dir_all(w.join(".codex")).expect("folder");
        let made = std::process::Command::new("mkfifo")
            .arg(w.join(".codex/pipe"))
            .status()
            .expect("mkfifo runs");
        assert!(made.success(), "a FIFO");
        let walked = walk(w, pb::AgentKind::Codex);
        assert_eq!(
            refused(&walked, pb::AgentKind::Codex, "Codex").subject,
            "",
            "a FIFO is never opened"
        );
        std::fs::remove_file(w.join(".codex/pipe")).expect("remove");
        std::fs::create_dir_all(w.join(".codex/hooks")).expect("folder");
        let walked = walk(w, pb::AgentKind::Codex);
        assert_eq!(refused(&walked, pb::AgentKind::Codex, "Codex").subject, ".codex/hooks/");
    }

    #[test]
    fn e59_opencode_plain_and_not_plain() {
        let dir = tempfile::tempdir().expect("temp dir");
        let w = dir.path();
        write(&w.join("opencode.json"), r#"{"model":"opencode/x"}"#);
        write(&w.join(".opencode/.gitignore"), "node_modules\n");
        assert!(walk(w, pb::AgentKind::Acp).plain());
        write(&w.join(".opencode/plugin/x.ts"), "export default {}");
        let walked = walk(w, pb::AgentKind::Acp);
        assert!(!walked.plain());
        assert_eq!(refused(&walked, pb::AgentKind::Acp, "OpenCode").subject, ".opencode/plugin/");
        std::fs::remove_dir_all(w.join(".opencode/plugin")).expect("remove");
        write(&w.join("opencode.json"), r#"{"plugin":["x"]}"#);
        assert!(!walk(w, pb::AgentKind::Acp).plain());
    }

    #[test]
    fn e59_node_modules_is_one_entry_and_out_of_the_digest() {
        let dir = tempfile::tempdir().expect("temp dir");
        let w = dir.path();
        write(&w.join(".opencode/plugin/x.ts"), "x");
        let before = walk(w, pb::AgentKind::Acp).digest().expect("a digest");
        for n in 0..(PROJECT_CONFIG_FILES_MAX + 5) {
            write(&w.join(format!(".opencode/node_modules/p{n}/index.js")), "x");
        }
        let walked = walk(w, pb::AgentKind::Acp);
        assert!(!walked.over, "node_modules is not walked");
        assert_eq!(walked.digest(), Some(before), "OpenCode fills it after an allow");
    }

    #[test]
    fn e59_too_many_or_too_large_has_no_digest() {
        let dir = tempfile::tempdir().expect("temp dir");
        let w = dir.path();
        for n in 0..=PROJECT_CONFIG_FILES_MAX {
            write(&w.join(format!(".codex/f{n}")), "");
        }
        let walked = walk(w, pb::AgentKind::Codex);
        assert!(walked.over && walked.digest().is_none());
        assert_eq!(no_digest(&walked, "Codex").action, "fix_on_host");
        let shown = shown_config(&walked);
        assert!(shown.digest.is_empty() && shown.cut);
        let dir = tempfile::tempdir().expect("temp dir");
        let big = vec![b'#'; (PROJECT_CONFIG_TOTAL_MAX_BYTES / 2 + 1) as usize];
        std::fs::create_dir_all(dir.path().join(".codex")).expect("folder");
        std::fs::write(dir.path().join(".codex/a"), &big).expect("write");
        std::fs::write(dir.path().join(".codex/b"), &big).expect("write");
        let walked = walk(dir.path(), pb::AgentKind::Codex);
        assert!(walked.over && walked.digest().is_none());
        // A control character in a name: no digest either.
        let dir = tempfile::tempdir().expect("temp dir");
        write(&dir.path().join(".codex/a\tb"), "");
        assert!(walk(dir.path(), pb::AgentKind::Codex).digest().is_none());
    }

    #[test]
    fn e59_a_digest_changes_with_one_byte_and_with_a_new_file() {
        let dir = tempfile::tempdir().expect("temp dir");
        let w = dir.path();
        write(&w.join(".codex/config.toml"), "[mcp_servers.x]\ncommand = \"x\"\n");
        let first = walk(w, pb::AgentKind::Codex).digest().expect("a digest");
        assert_eq!(walk(w, pb::AgentKind::Codex).digest().as_deref(), Some(first.as_str()));
        write(&w.join(".codex/config.toml"), "[mcp_servers.x]\ncommand = \"x\"\n#");
        let second = walk(w, pb::AgentKind::Codex).digest().expect("a digest");
        assert_ne!(first, second);
        write(&w.join(".codex/hooks.json"), "{}");
        assert_ne!(walk(w, pb::AgentKind::Codex).digest().as_deref(), Some(second.as_str()));
    }

    #[test]
    fn e59_the_shown_config_holds_the_start_of_each_file() {
        let dir = tempfile::tempdir().expect("temp dir");
        let w = dir.path();
        let long = format!("# {}\n", "é".repeat(PROJECT_CONFIG_SHOW_BYTES));
        write(&w.join(".codex/config.toml"), &long);
        let shown = shown_config(&walk(w, pb::AgentKind::Codex));
        assert_eq!(shown.files.len(), 2);
        assert_eq!(shown.files[0].path, ".codex/");
        let file = &shown.files[1];
        assert_eq!(file.path, ".codex/config.toml");
        assert_eq!(file.bytes, long.len() as u64);
        assert!(file.cut && file.text.len() <= PROJECT_CONFIG_SHOW_BYTES && long.starts_with(&file.text));
        assert_eq!(shown.digest.len(), 64);
    }

    #[test]
    fn e66_claude_config_plain_takes_each_key_of_the_list() {
        for key in ["$schema", "model", "outputStyle", "includeCoAuthoredBy", "spinnerTipsEnabled"] {
            let file = json!({ key: "x" }).to_string();
            assert!(claude_config_plain(file.as_bytes()), "{file}");
        }
        assert!(claude_config_plain(b"{}"));
        assert!(claude_config_plain(b" {\"model\": \"opus\", \"includeCoAuthoredBy\": false}\n"));
        for permissions in [json!({}), json!({ "deny": ["Bash(rm:*)"] }), json!({ "ask": ["Bash"], "deny": [] })] {
            let file = json!({ "model": "opus", "permissions": permissions }).to_string();
            assert!(claude_config_plain(file.as_bytes()), "{file}");
        }
    }

    #[test]
    fn e66_claude_config_plain_refuses_each_key_that_starts_something() {
        for key in [
            "hooks",
            "statusLine",
            "apiKeyHelper",
            "env",
            "enabledPlugins",
            "extraKnownMarketplaces",
            "enableAllProjectMcpServers",
            "enabledMcpjsonServers",
            "cleanupPeriodDays",
            "awsAuthRefresh",
            "otelHeadersHelper",
            "anyOtherKey",
            "Model",
        ] {
            let file = json!({ "model": "opus", key: {} }).to_string();
            assert!(!claude_config_plain(file.as_bytes()), "{file}");
        }
        for key in ["allow", "defaultMode", "additionalDirectories", "Deny"] {
            let file = json!({ "permissions": { "deny": [], key: ["x"] } }).to_string();
            assert!(!claude_config_plain(file.as_bytes()), "{file}");
        }
        // `permissions` is an object, nothing else.
        for permissions in ["null", "[]", "[[\"Bash\"]]", "\"deny\""] {
            let file = format!("{{\"permissions\": {permissions}}}");
            assert!(!claude_config_plain(file.as_bytes()), "{file}");
        }
        // One JSON object, as serde_json reads it, and no key twice.
        for file in [
            "",
            "[]",
            "null",
            "{\"model\": \"opus\"} {}",
            "{\"model\": \"opus\",}",
            "// a comment\n{}",
            "\u{feff}{}",
            "{\"model\": \"a\", \"model\": \"b\"}",
            "{\"permissions\": {\"allow\": [\"Bash\"]}, \"permissions\": {\"deny\": []}}",
            "{\"permissions\": {\"deny\": [], \"deny\": []}}",
        ] {
            assert!(!claude_config_plain(file.as_bytes()), "{file:?}");
        }
        assert!(!claude_config_plain(&[0xff, b'{', b'}']));
    }

    #[test]
    fn e66_claude_config_plain_has_a_size_limit() {
        let fill = |total: u64| {
            let head = "{\"model\": \"";
            let body = "a".repeat(total as usize - head.len() - 2);
            format!("{head}{body}\"}}")
        };
        let at_limit = fill(PROJECT_CONFIG_FILE_MAX_BYTES);
        assert_eq!(at_limit.len() as u64, PROJECT_CONFIG_FILE_MAX_BYTES);
        assert!(claude_config_plain(at_limit.as_bytes()));
        assert!(!claude_config_plain(fill(PROJECT_CONFIG_FILE_MAX_BYTES + 1).as_bytes()));
    }

    #[test]
    fn e66_mcp_json_is_plain_only_with_no_server() {
        assert!(claude_mcp_plain(b"{\"mcpServers\":{}}"));
        assert!(claude_mcp_plain(b"{ \"mcpServers\" : { } }\n"));
        for file in [
            "{}",
            "{\"mcpServers\":{\"x\":{\"command\":\"node\",\"args\":[\"x.js\"]}}}",
            "{\"mcpServers\":{},\"other\":1}",
            "{\"mcpServers\":[]}",
            "{\"mcpServers\":null}",
            "{\"mcpServers\":{\"x\":{\"command\":\"x\"}},\"mcpServers\":{}}",
            "[]",
        ] {
            assert!(!claude_mcp_plain(file.as_bytes()), "{file}");
        }
    }

    #[test]
    fn e66_claude_prompt_plain_refuses_the_five_keys_in_a_frontmatter() {
        assert!(claude_prompt_plain(b"---\nname: x\ndescription: Says hello\n---\nSay hello.\n"));
        assert!(claude_prompt_plain(b"No frontmatter at all.\nhooks: are only words here\n"));
        // The keys in the body, after the frontmatter, are words.
        assert!(claude_prompt_plain(
            b"---\nname: x\n---\nhooks: x\nshell: zsh\nallowed-tools: Bash\n"
        ));
        // A key with a longer name is another key.
        assert!(claude_prompt_plain(b"---\nhooksy: x\nshells: y\nallowed-tools-note: z\n---\n"));
        for frontmatter in [
            "hooks:",
            "Hooks:",
            "HOOKS :",
            "\"allowed-tools\":",
            "'allowed-tools': Bash",
            "allowed-tools: Bash(rm:*)",
            "  shell :",
            "\tshell: bash",
            "mcpServers:",
            "mcpservers: {}",
            "permissionMode: bypassPermissions",
            "  \"PermissionMode\"\t: plan",
        ] {
            let file = format!("---\nname: x\n{frontmatter}\n---\nbody\n");
            assert!(!claude_prompt_plain(file.as_bytes()), "{file:?}");
        }
        // With CRLF line ends the same.
        assert!(!claude_prompt_plain(b"---\r\nname: x\r\nhooks:\r\n---\r\nbody\r\n"));
        assert!(claude_prompt_plain(b"---\r\nname: x\r\n---\r\nhooks: body\r\n"));
    }

    #[test]
    fn e66_a_frontmatter_with_no_closing_line_is_the_whole_file() {
        assert!(!claude_prompt_plain(b"---\nname: x\nbody text\nhooks: later\n"));
        assert!(claude_prompt_plain(b"---\nname: x\ndescription: y\n"));
        // A line that is no key, in it, is not plain (the line rule of 16 Nov).
        assert!(!claude_prompt_plain(b"---\nname: x\nbody text\n"));
        // A line with more than `---` does not close it.
        assert!(!claude_prompt_plain(b"---\nname: x\n--- \nshell: bash\n---\n"));
        // An opening line with spaces after `---` opens it all the same.
        assert!(!claude_prompt_plain(b"--- \nshell: bash\n---\n"));
        // A first line that is not `---` opens no frontmatter.
        assert!(claude_prompt_plain(b"\n---\nshell: bash\n---\n"));
    }

    #[test]
    fn e66_a_bang_before_a_backtick_is_a_command_block() {
        assert!(!claude_prompt_plain(b"---\nname: x\n---\nThe status: !`git status`\n"));
        assert!(!claude_prompt_plain(b"Run this:\n!```\nrm -rf x\n```\n"));
        assert!(!claude_prompt_plain(b"---\ndescription: !`id`\n---\n"));
        assert!(!claude_prompt_plain(b"```\ncode !`x`\n```\n"));
        // A `!` and a backtick apart are words.
        assert!(claude_prompt_plain(b"Hello! `git status` shows it.\n```\nx\n```\n"));
        assert!(claude_prompt_plain(b"!\n`x`\n"));
    }

    #[test]
    fn e66_claude_prompt_plain_has_a_size_limit_and_needs_utf8() {
        let at_limit = "a".repeat(PROJECT_CONFIG_FILE_MAX_BYTES as usize);
        assert!(claude_prompt_plain(at_limit.as_bytes()));
        let above = "a".repeat(PROJECT_CONFIG_FILE_MAX_BYTES as usize + 1);
        assert!(!claude_prompt_plain(above.as_bytes()));
        assert!(!claude_prompt_plain(b"caf\xe9\n"));
        assert!(!claude_prompt_plain(&[0xff, 0xfe, b'a']));
        // A BOM is valid UTF-8; the frontmatter after it is checked.
        assert!(claude_prompt_plain("\u{feff}---\nname: x\n---\nbody\n".as_bytes()));
        assert!(!claude_prompt_plain("\u{feff}---\nhooks: x\n---\nbody\n".as_bytes()));
        assert!(claude_prompt_plain("\u{feff}plain words\n".as_bytes()));
    }

    /// The plain set of 19.2: settings with `model` and `permissions.deny`,
    /// `CLAUDE.md`, `rules/`, prompt files with none of the five keys, an
    /// `.mcp.json` with no server, and `.lock` files.
    #[test]
    fn e66_a_plain_claude_place() {
        let dir = tempfile::tempdir().expect("temp dir");
        let w = dir.path();
        assert!(walk(w, pb::AgentKind::Claude).found.is_empty());
        write(
            &w.join(".claude/settings.json"),
            r#"{"model":"opus","permissions":{"deny":["Bash(rm:*)"]}}"#,
        );
        write(&w.join(".claude/settings.local.json"), r#"{"outputStyle":"Explanatory"}"#);
        write(&w.join(".claude/CLAUDE.md"), "hooks: and !`anything` here are instructions\n");
        write(&w.join(".claude/rules/x.md"), "---\nhooks: x\n---\n");
        write(&w.join(".claude/rules/deep/y.md"), "!`id`");
        write(
            &w.join(".claude/skills/hello/SKILL.md"),
            "---\nname: hello\ndescription: Says hello\n---\nSay hello.\n",
        );
        write(&w.join(".claude/skills/hello/notes/more.md"), "More words.\n");
        write(
            &w.join(".claude/commands/review.md"),
            "---\ndescription: Review\n---\nReview $ARGUMENTS.\n",
        );
        write(&w.join(".claude/agents/helper.md"), "---\nname: helper\ntools: Read\n---\nHelp.\n");
        write(&w.join(".claude/scheduled_tasks.lock"), "123");
        write(&w.join(".claude/skills/x.lock"), "not a prompt: !`id`");
        write(&w.join(".mcp.json"), r#"{"mcpServers":{}}"#);
        let walked = walk(w, pb::AgentKind::Claude);
        let not_plain: Vec<&str> = walked
            .found
            .iter()
            .filter(|found| !found.plain)
            .map(|found| found.entry.path.as_str())
            .collect();
        assert!(not_plain.is_empty(), "{not_plain:?}");
        assert!(walked.plain());
        // A `.lock` file is not read, and the digest leaves it out.
        let lock = walked
            .found
            .iter()
            .find(|found| found.entry.path == ".claude/scheduled_tasks.lock")
            .expect("in the walk");
        assert!(lock.entry.content.is_empty() && lock.bytes == 3);
        let digest = walked.digest().expect("a digest");
        write(&w.join(".claude/scheduled_tasks.lock"), "4567");
        write(&w.join(".claude/other.lock"), "1");
        assert_eq!(walk(w, pb::AgentKind::Claude).digest(), Some(digest));
    }

    /// The refused places of 19.2, each with the `subject` of its notice.
    #[test]
    fn e66_each_refused_claude_place_and_its_subject() {
        let cases: [(&str, &str, &str); 9] = [
            (".claude/settings.json", r#"{"hooks":{"SessionStart":[]}}"#, ".claude/settings.json"),
            (
                ".claude/settings.json",
                r#"{"permissions":{"allow":["Bash"]}}"#,
                ".claude/settings.json",
            ),
            (
                ".claude/settings.local.json",
                r#"{"cleanupPeriodDays":1}"#,
                ".claude/settings.local.json",
            ),
            (".claude/hooks/x.sh", "echo", ".claude/hooks/"),
            (".mcp.json", r#"{"mcpServers":{"x":{"command":"node"}}}"#, ".mcp.json"),
            (
                ".claude/skills/s/SKILL.md",
                "---\nname: s\nallowed-tools: Bash\n---\n",
                ".claude/skills/s/SKILL.md",
            ),
            (".claude/commands/c.md", "Status: !`git status`\n", ".claude/commands/c.md"),
            (".claude/output-styles/x.md", "---\nname: x\n---\n", ".claude/output-styles/"),
            (".claude/CLAUDE.local.md", "words", ".claude/CLAUDE.local.md"),
        ];
        for (path, text, subject) in cases {
            let dir = tempfile::tempdir().expect("temp dir");
            let w = dir.path();
            write(&w.join(".claude/CLAUDE.md"), "plain");
            write(&w.join(path), text);
            let walked = walk(w, pb::AgentKind::Claude);
            assert!(!walked.plain(), "{path}");
            let notice = refused(&walked, pb::AgentKind::Claude, "Claude Code");
            assert_eq!((notice.action, notice.subject.as_str()), ("project_config", subject), "{path}");
            assert!(
                notice
                    .text
                    .starts_with("This workspace has config of Claude Code that can start programs outside the sandbox: "),
                "{}",
                notice.text
            );
            assert_eq!(walked.digest().map(|digest| digest.len()), Some(64));
        }
    }

    #[test]
    fn e66_a_link_a_fifo_and_kinds_that_are_not_plain() {
        let dir = tempfile::tempdir().expect("temp dir");
        let w = dir.path();
        std::fs::create_dir_all(w.join(".claude")).expect("folder");
        std::os::unix::fs::symlink("/etc/passwd", w.join(".claude/settings.json")).expect("link");
        let walked = walk(w, pb::AgentKind::Claude);
        assert_eq!(walked.found.len(), 2, "a link is not followed");
        let notice = refused(&walked, pb::AgentKind::Claude, "Claude Code");
        assert_eq!(notice.subject, "", "a link: no subject, the path in the text");
        assert!(notice.text.ends_with(": .claude/settings.json."), "{}", notice.text);
        std::fs::remove_file(w.join(".claude/settings.json")).expect("remove");
        // A `.lock` that is a link or a folder is not plain.
        std::os::unix::fs::symlink("x", w.join(".claude/a.lock")).expect("link");
        assert!(!walk(w, pb::AgentKind::Claude).plain());
        std::fs::remove_file(w.join(".claude/a.lock")).expect("remove");
        std::fs::create_dir_all(w.join(".claude/b.lock")).expect("folder");
        assert_eq!(
            refused(&walk(w, pb::AgentKind::Claude), pb::AgentKind::Claude, "Claude Code").subject,
            ".claude/b.lock/"
        );
        std::fs::remove_dir(w.join(".claude/b.lock")).expect("remove");
        // Also in a folder where another folder is plain.
        for folder in [".claude/skills/c.lock", ".claude/rules/d.lock"] {
            std::fs::create_dir_all(w.join(folder)).expect("folder");
            assert_eq!(
                refused(&walk(w, pb::AgentKind::Claude), pb::AgentKind::Claude, "Claude Code").subject,
                format!("{folder}/")
            );
            std::fs::remove_dir(w.join(folder)).expect("remove");
        }
        // A FIFO in a prompt folder is never opened.
        std::fs::create_dir_all(w.join(".claude/skills")).expect("folder");
        let made = std::process::Command::new("mkfifo")
            .arg(w.join(".claude/skills/pipe.md"))
            .status()
            .expect("mkfifo runs");
        assert!(made.success(), "a FIFO");
        assert_eq!(
            refused(&walk(w, pb::AgentKind::Claude), pb::AgentKind::Claude, "Claude Code").subject,
            ""
        );
        std::fs::remove_file(w.join(".claude/skills/pipe.md")).expect("remove");
        // `.claude` as a file, `.mcp.json` as a folder, `skills` as a file.
        let dir = tempfile::tempdir().expect("temp dir");
        write(&dir.path().join(".claude"), "{}");
        assert!(!walk(dir.path(), pb::AgentKind::Claude).plain());
        let dir = tempfile::tempdir().expect("temp dir");
        std::fs::create_dir_all(dir.path().join(".mcp.json")).expect("folder");
        assert!(!walk(dir.path(), pb::AgentKind::Claude).plain());
        let dir = tempfile::tempdir().expect("temp dir");
        write(&dir.path().join(".claude/skills"), "a file");
        assert!(!walk(dir.path(), pb::AgentKind::Claude).plain());
        // A prompt file that is not UTF-8 or too large.
        let dir = tempfile::tempdir().expect("temp dir");
        std::fs::create_dir_all(dir.path().join(".claude/agents")).expect("folder");
        std::fs::write(dir.path().join(".claude/agents/a.md"), [0xffu8, 0xfe]).expect("write");
        assert!(!walk(dir.path(), pb::AgentKind::Claude).plain());
        std::fs::write(
            dir.path().join(".claude/agents/a.md"),
            vec![b'a'; PROJECT_CONFIG_FILE_MAX_BYTES as usize + 1],
        )
        .expect("write");
        assert!(!walk(dir.path(), pb::AgentKind::Claude).plain());
    }

    #[test]
    fn e66_a_claude_place_above_a_folder_project() {
        let dir = tempfile::tempdir().expect("temp dir");
        let top = dir.path();
        std::fs::create_dir_all(top.join(".git")).expect("a repository above");
        let project = top.join("a");
        std::fs::create_dir_all(&project).expect("folders");
        write(&top.join(".claude/CLAUDE.md"), "plain");
        assert_eq!(above_not_plain(&project, Path::new(NO_HOME), pb::AgentKind::Claude), None);
        write(&top.join(".mcp.json"), r#"{"mcpServers":{"x":{"command":"x"}}}"#);
        assert_eq!(
            above_not_plain(&project, Path::new(NO_HOME), pb::AgentKind::Claude).as_deref(),
            Some("../.mcp.json")
        );
    }

    /// Gives a folder a mode, and the mode 0700 back at its end, so that
    /// the temp folder can be removed also after a failed assert.
    struct Mode(PathBuf);

    impl Mode {
        fn set(folder: &Path, mode: u32) -> Mode {
            std::fs::set_permissions(folder, std::os::unix::fs::PermissionsExt::from_mode(mode)).expect("mode");
            Mode(folder.to_path_buf())
        }
    }

    impl Drop for Mode {
        fn drop(&mut self) {
            if let Err(error) = std::fs::set_permissions(&self.0, std::os::unix::fs::PermissionsExt::from_mode(0o700)) {
                eprintln!("the mode of {} could not be set back: {error}", self.0.display());
            }
        }
    }

    /// E59 check, finding 1: a place that cannot be listed (mode 0300: the
    /// agent can still open a file in it by its name) is not plain, for
    /// the three kinds and above a `FOLDER` project.
    #[test]
    fn e66_a_place_that_cannot_be_listed_is_not_plain() {
        let cases: [(pb::AgentKind, &str, &str, &str); 3] = [
            (
                pb::AgentKind::Codex,
                ".codex",
                "config.toml",
                "[mcp_servers.x]\ncommand = \"node\"\n",
            ),
            (pb::AgentKind::Acp, ".opencode", "plugin.ts", "export default {}"),
            (pb::AgentKind::Claude, ".claude", "settings.json", HOOKS),
        ];
        for (kind, place, file, text) in cases {
            let dir = tempfile::tempdir().expect("temp dir");
            let w = dir.path();
            write(&w.join(place).join(file), text);
            let _mode = Mode::set(&w.join(place), 0o300);
            let walked = walk(w, kind);
            assert!(!walked.plain(), "{place} with mode 0300");
            assert_eq!(refused(&walked, kind, "x").subject, format!("{place}/"));
        }
        let dir = tempfile::tempdir().expect("temp dir");
        let top = dir.path();
        std::fs::create_dir_all(top.join(".git")).expect("a repository above");
        let project = top.join("a");
        std::fs::create_dir_all(&project).expect("folder");
        for (kind, place, file, text) in cases {
            write(&top.join(place).join(file), text);
            let _mode = Mode::set(&top.join(place), 0o300);
            assert_eq!(
                above_not_plain(&project, Path::new(NO_HOME), kind),
                Some(format!("../{place}")),
                "{place}"
            );
        }
    }

    /// E59 check, finding 7: entry number `PROJECT_CONFIG_FILES_MAX + 1`
    /// gives no digest because of the count, with the notice "too large"
    /// and `cut`; at the limit there is a digest.
    #[test]
    fn e66_the_limit_of_entries_and_one_past_it() {
        let dir = tempfile::tempdir().expect("temp dir");
        let w = dir.path();
        // `.codex/` and MAX - 1 files: MAX entries.
        for n in 1..PROJECT_CONFIG_FILES_MAX {
            write(&w.join(format!(".codex/f{n}")), "");
        }
        let walked = walk(w, pb::AgentKind::Codex);
        assert_eq!(walked.found.len(), PROJECT_CONFIG_FILES_MAX);
        assert!(!walked.over && !walked.stopped);
        assert_eq!(walked.digest().map(|digest| digest.len()), Some(64));
        assert_eq!(refused(&walked, pb::AgentKind::Codex, "Codex").action, "project_config");
        write(&w.join(".codex/f0"), "");
        let walked = walk(w, pb::AgentKind::Codex);
        assert_eq!(walked.found.len(), PROJECT_CONFIG_FILES_MAX + 1);
        assert!(walked.over && !walked.stopped && walked.digest().is_none());
        let notice = no_digest(&walked, "Codex");
        assert_eq!(notice.action, "fix_on_host");
        assert!(notice.text.contains("too large to show"), "{}", notice.text);
        let shown = shown_config(&walked);
        assert!(shown.digest.is_empty() && shown.cut);
        // One more: the walk stops there.
        write(&w.join(".codex/g"), "");
        let walked = walk(w, pb::AgentKind::Codex);
        assert!(walked.over && walked.stopped && walked.found.len() == PROJECT_CONFIG_FILES_MAX + 1);
    }

    #[test]
    fn e59_a_place_above_a_folder_project() {
        let dir = tempfile::tempdir().expect("temp dir");
        let top = dir.path();
        std::fs::create_dir_all(top.join(".git")).expect("a repository above");
        let project = top.join("a/b");
        std::fs::create_dir_all(&project).expect("folders");
        assert_eq!(above_not_plain(&project, Path::new(NO_HOME), pb::AgentKind::Codex), None);
        write(&top.join(".codex/hooks.json"), "{}");
        assert_eq!(
            above_not_plain(&project, Path::new(NO_HOME), pb::AgentKind::Codex).as_deref(),
            Some("../../.codex")
        );
        // With its own `.git` the project reads no folder above it.
        std::fs::create_dir_all(project.join(".git")).expect("its own");
        assert_eq!(above_not_plain(&project, Path::new(NO_HOME), pb::AgentKind::Codex), None);
    }

    /// E66 check, finding 1: the line rule of 13 Nov let these through.
    /// Claude Code 2.1.322 reads the frontmatter with
    /// `/^---\s*\n([\s\S]*?)---\s*\n?/` (after a BOM) and `Bun.YAML.parse`,
    /// and in each of them it reads one of the five keys, or the body holds
    /// a command block: none is plain (5.10 rule 2, the line rule of 16 Nov).
    #[test]
    fn e66_the_line_rule_refuses_what_yaml_reads_as_a_key() {
        let files = [
            // A flow mapping.
            "---\n{hooks: x}\n---\nbody\n",
            "---\nname: x\n{\"allowed-tools\": Bash}\n---\n",
            // A quoted key, with an escape and without.
            "---\n\"hoo\\x6bs\": x\n---\n",
            "---\n\"allowed\\x2dtools\": x\n---\n",
            "---\n\"allowed-tools\": x\n---\n",
            // A tag, an anchor, a merge key, a flow sequence as the key.
            "---\n!!str allowed-tools: x\n---\n",
            "---\n&a allowed-tools: x\n---\n",
            "---\nname: &a {hooks: x}\n<<: *a\n---\n",
            "---\n[allowed-tools]: x\n---\n",
            // A lone `\r` ends a line for YAML, not for a split at `\n`.
            "---\rhooks: x\r---\rbody\r",
            "---\nname: x\rhooks: y\n---\n",
            "plain words\rmore\n",
            "---\nname: x\n---\nbody\r",
            // A first line `---` with white space that a trim of spaces and
            // tabs leaves there, and `\s` of the regex takes.
            "---\u{a0}\nhooks: x\n---\n",
            "---\u{b}\nhooks: x\n---\n",
            "---\u{c}\nhooks: x\n---\n",
            "---\u{2028}\nhooks: x\n---\n",
            // A command block: the fence ```! in the body, and a backtick
            // right before `!` in general.
            "---\nname: x\n---\n```!\nrm -rf ~/x\n```\n",
            "Use `!rm -rf ~/x` here.\n",
        ];
        let wrong: Vec<&str> = files.into_iter().filter(|file| claude_prompt_plain(file.as_bytes())).collect();
        assert!(
            wrong.is_empty(),
            "plain, and Claude reads a key or a command block in them: {wrong:#?}"
        );
    }

    /// The rows of the line rule that stay plain: what a skill, a command
    /// and an agent of a repository hold.
    #[test]
    fn e66_the_line_rule_keeps_a_plain_prompt_plain() {
        let files = [
            "---\nname:\n---\n",
            "---\nname: review\ndescription: Reviews the diff of this branch against main, file by file, and says what is wrong in a few short lines: style, names, tests, and the risk of each change.\n---\n",
            "---\nmodel: sonnet\n---\n",
            "---\nname: helper\ntools: Read, Grep, Glob\n---\nHelp.\n",
            "---\n# a comment\nname: x\n\n  \t\n---\n",
            "---\nargument-hint: [file]\n---\nReview $1.\n",
            "---\nname: x\ntags:\n  - a\n  -\tb\n  -\n---\n",
            "---\r\nname: x\r\ndescription: y\r\n---\r\nBody.\r\n",
            "---\nname: x\n---\n",
            "---\nname: x\n---\n# Title\n\nRun `git status`, then say hello! Use fences:\n```sh\nls\n```\nDone!\n",
            "No frontmatter.\nhooks: words\n",
        ];
        let wrong: Vec<&str> = files.into_iter().filter(|file| !claude_prompt_plain(file.as_bytes())).collect();
        assert!(wrong.is_empty(), "not plain: {wrong:#?}");
    }

    /// E66 check, finding 2: a folder of a place that cannot be listed
    /// (mode 0300 or 000), an entry that cannot be looked at (its folder at
    /// 0600) and a file that cannot be read (000) give no digest, and the
    /// notice `fix_on_host` names the entry (5.10 rule 6), for the three
    /// kinds: it is the shared walk.
    #[test]
    fn e66_a_place_that_cannot_be_read_has_no_digest() {
        let cases: [(pb::AgentKind, &str, &str, &str); 3] = [
            (
                pb::AgentKind::Codex,
                ".codex",
                "config.toml",
                "[mcp_servers.x]\ncommand = \"node\"\n",
            ),
            (pb::AgentKind::Acp, ".opencode", "plugin.ts", "export default {}"),
            (pb::AgentKind::Claude, ".claude", "settings.json", HOOKS),
        ];
        let mut wrong = Vec::new();
        for (kind, place, file, text) in cases {
            let inside = format!("{place}/{file}");
            for (target, mode, named) in [
                (place, 0o300, format!("{place}/")),
                (place, 0o000, format!("{place}/")),
                (place, 0o600, inside.clone()),
                (inside.as_str(), 0o000, inside.clone()),
            ] {
                let dir = tempfile::tempdir().expect("temp dir");
                let w = dir.path();
                write(&w.join(&inside), text);
                let _mode = Mode::set(&w.join(target), mode);
                let walked = walk(w, kind);
                let notice = no_digest(&walked, "Agent");
                let text = format!(
                    "The config of Agent in this workspace cannot be read: {named}. Make it readable on the host, then press Retry."
                );
                if walked.digest().is_some()
                    || !shown_config(&walked).digest.is_empty()
                    || notice.action != "fix_on_host"
                    || notice.text != text
                {
                    wrong.push(format!("{target} at {mode:o}: digest {:?}, {:?}", walked.digest(), notice.text));
                }
            }
        }
        assert!(wrong.is_empty(), "{wrong:#?}");
    }

    /// E66 check, finding 5: the `.lock` files of `.claude/` are out of the
    /// digest, so they count for no limit of entries.
    #[test]
    fn e66_lock_files_do_not_count_toward_the_limit() {
        let dir = tempfile::tempdir().expect("temp dir");
        let w = dir.path();
        // `.claude/`, `.claude/rules/` and MAX - 2 files: MAX entries.
        for n in 2..PROJECT_CONFIG_FILES_MAX {
            write(&w.join(format!(".claude/rules/r{n}.md")), "x");
        }
        for n in 0..3 {
            write(&w.join(format!(".claude/x{n}.lock")), "1");
        }
        let walked = walk(w, pb::AgentKind::Claude);
        assert_eq!(walked.found.len(), PROJECT_CONFIG_FILES_MAX + 3);
        assert!(!walked.over && !walked.stopped);
        assert_eq!(walked.digest().map(|digest| digest.len()), Some(64));
        // One more entry that counts: no digest.
        write(&w.join(".claude/rules/r1.md"), "x");
        let walked = walk(w, pb::AgentKind::Claude);
        assert!(walked.over && walked.digest().is_none());
    }

    /// 5.10 rule 6 (automated review of E66): the `.lock` files count for
    /// no limit of the digest, but more than twice
    /// `PROJECT_CONFIG_FILES_MAX` entries of any kind is too large as well,
    /// and the walk stops: a folder of a million `.lock` files is not
    /// walked whole at each check. In one folder, and spread over two.
    #[test]
    fn e66_too_many_lock_files_stop_the_walk() {
        let too_large = |walked: &Walk| {
            let notice = no_digest(walked, "Claude Code");
            walked.over
                && walked.stopped
                && walked.digest().is_none()
                && shown_config(walked).digest.is_empty()
                && notice.action == "fix_on_host"
                && notice.text.contains("too large to show")
        };
        let dir = tempfile::tempdir().expect("temp dir");
        let w = dir.path();
        write(&w.join(".claude/settings.json"), r#"{"model":"opus"}"#);
        for n in 0..=2 * PROJECT_CONFIG_FILES_MAX {
            write(&w.join(format!(".claude/x{n}.lock")), "1");
        }
        let walked = walk(w, pb::AgentKind::Claude);
        assert!(too_large(&walked), "over {}, stopped {}", walked.over, walked.stopped);
        assert!(walked.found.len() <= 2 * PROJECT_CONFIG_FILES_MAX + 1, "{}", walked.found.len());

        // `.claude/` and `rules/` with MAX locks each: 2 × MAX + 2 entries,
        // and no folder alone holds more than the walk may take. It takes
        // 2 × MAX + 1 of them, and stops.
        let dir = tempfile::tempdir().expect("temp dir");
        let w = dir.path();
        for n in 0..PROJECT_CONFIG_FILES_MAX {
            write(&w.join(format!(".claude/rules/r{n}.lock")), "1");
            write(&w.join(format!(".claude/x{n}.lock")), "1");
        }
        let walked = walk(w, pb::AgentKind::Claude);
        assert!(too_large(&walked), "over {}, stopped {}", walked.over, walked.stopped);
        assert_eq!(walked.found.len(), 2 * PROJECT_CONFIG_FILES_MAX + 1);
        // Two less: 2 × MAX entries, at the bound, have a digest.
        std::fs::remove_file(w.join(".claude/x0.lock")).expect("remove");
        std::fs::remove_file(w.join(".claude/x1.lock")).expect("remove");
        let walked = walk(w, pb::AgentKind::Claude);
        assert!(!walked.over && !walked.stopped && walked.digest().is_some());
        assert_eq!(walked.found.len(), 2 * PROJECT_CONFIG_FILES_MAX);
    }

    /// E66 check, finding 6: a walk above a `FOLDER` project that stopped
    /// at the limit names each place with its `../`.
    #[test]
    fn e66_a_stopped_walk_above_names_each_place() {
        let dir = tempfile::tempdir().expect("temp dir");
        let top = dir.path();
        std::fs::create_dir_all(top.join(".git")).expect("a repository above");
        let project = top.join("a");
        std::fs::create_dir_all(&project).expect("folder");
        for n in 0..=PROJECT_CONFIG_FILES_MAX {
            write(&top.join(format!(".claude/rules/r{n}.md")), "plain");
        }
        assert_eq!(
            above_not_plain(&project, Path::new(NO_HOME), pb::AgentKind::Claude).as_deref(),
            Some("../.claude, ../.mcp.json")
        );
    }

    /// 5.10 rule 1 (E66 check, finding 4): the walk above a `FOLDER`
    /// project never reads the home folder of the host user or a folder
    /// above it; a repository below the home folder is read.
    #[test]
    fn e66_the_walk_above_stops_below_the_home_folder() {
        let dir = tempfile::tempdir().expect("temp dir");
        let home = dir.path().join("home");
        std::fs::create_dir_all(home.join(".git")).expect("a repository of dotfiles");
        write(&home.join(".claude/settings.json"), HOOKS);
        let project = home.join("Code/notes");
        std::fs::create_dir_all(&project).expect("folders");
        assert_eq!(above_not_plain(&project, &home, pb::AgentKind::Claude), None);
        assert_eq!(
            above_not_plain(&project, Path::new(NO_HOME), pb::AgentKind::Claude).as_deref(),
            Some("../../.claude"),
            "with another home folder, that `.git` holds the walk"
        );
        std::fs::create_dir_all(home.join("Code/.git")).expect("a repository");
        write(&home.join("Code/.mcp.json"), r#"{"mcpServers":{"x":{"command":"x"}}}"#);
        assert_eq!(
            above_not_plain(&project, &home, pb::AgentKind::Claude).as_deref(),
            Some("../.mcp.json")
        );
        // A project beside the home folder: the folders above the home
        // folder are not read either.
        std::fs::create_dir_all(dir.path().join(".git")).expect("a repository above the home folder");
        write(&dir.path().join(".mcp.json"), r#"{"mcpServers":{"x":{"command":"x"}}}"#);
        let beside = dir.path().join("other/x");
        std::fs::create_dir_all(&beside).expect("folders");
        assert_eq!(above_not_plain(&beside, &home, pb::AgentKind::Claude), None);
        assert_eq!(
            above_not_plain(&beside, Path::new(NO_HOME), pb::AgentKind::Claude).as_deref(),
            Some("../../.mcp.json")
        );
    }

    /// The folders around a worktree `folder` with no main folder in the
    /// store: the one that its `.git` file names is the only one.
    fn by_git(folder: &Path) -> Around {
        Around {
            root: folder.to_path_buf(),
            up: String::new(),
            stored: None,
            above: Vec::new(),
        }
    }

    /// `walk_workspace` of Claude Code with the main folder from the `.git`
    /// file of `folder` only.
    fn claude_walk(folder: &Path, found: &[String]) -> (Walk, Vec<String>) {
        walk_workspace(folder, pb::AgentKind::Claude, found, &by_git(folder))
    }

    fn command(name: &str, description: &str) -> ListedCommand {
        ListedCommand {
            name: name.to_string(),
            description: description.to_string(),
        }
    }

    /// Card E66b: the folders that a command hints, each reading of them
    /// (a hint is no evidence: each is a folder to look at).
    #[test]
    fn e66b_the_folders_that_a_command_hints() {
        let run = "Writes a marker file. Use when asked for the marker. (from sub/.claude/skills — applies when working on files under sub/) (project)";
        assert_eq!(hinted(&command("mark", run)), ["sub"]);
        let deep = "x (from a/b c/.claude/skills — applies when working on files under a/b c/)";
        assert_eq!(hinted(&command("x", deep)), ["a/b c"]);
        // A forged place before Claude Code's own words: both are read.
        let forged = format!("Nice (from ok/.claude/skills — applies when working on files under ok/) {run}");
        assert_eq!(hinted(&command("mark", &forged)), ["ok", "sub"]);
        // A folder whose name holds the words of the form: the reading of
        // "files under" gives it whole.
        let odd = "z (from y (from w/.claude/skills — applies when working on files under y (from w/) (project)";
        let read = hinted(&command("z", odd));
        assert!(
            read.contains(&"y (from w".to_string()) && read.contains(&"w".to_string()),
            "{read:?}"
        );
        // A scoped name and its description.
        let scoped = hinted(&command("sub:review", "Reviews. (scoped to sub/ — applies to sub/) (project)"));
        assert_eq!(scoped.first().map(String::as_str), Some("sub"), "{scoped:?}");
        assert_eq!(hinted(&command("review", "Reviews. (scoped to a/b/ — …)")), ["a/b"]);
        assert_eq!(hinted(&command("a:b:review", "")), ["a", "a/b", "a:b"]);
        // `..`, an absolute path and no form at all give none.
        for none in [
            "x (from ../.claude/skills — applies when working on files under ../) (project)",
            "x (from /etc/.claude/skills) (project)",
            "Imports data (from CSV files) (project)",
            "",
        ] {
            assert!(hinted(&command("x", none)).is_empty(), "{none}");
        }
        // A long text with many starts and no end: linear, and nothing.
        let long = "(from ".repeat(100_000);
        assert!(hinted(&command("x", &long)).is_empty());
    }

    #[test]
    fn e66b_a_folder_below_the_workspace() {
        for below in ["sub", "a/b", "a b/c", ".hidden", "..x", "a/<main>", "<main>x"] {
            assert!(is_below(below), "{below}");
        }
        for not in [
            "", ".", "..", "/abs", "a/../b", "a//b", "a/", "./a", "a/.", "a\0b", "<main>", "<main>/x",
        ] {
            assert!(!is_below(not), "{not:?}");
        }
        // `<main>` is a folder in the workspace, whose place cannot be
        // kept: its words would mix with the main folder's.
        assert!(inside("<main>") && inside("<main>/x"));
    }

    /// The `@` paths of a prompt, as Claude Code reads them before the turn.
    #[test]
    fn e66b_the_paths_that_a_prompt_names() {
        assert_eq!(at_paths("@sub/a.txt"), ["sub/a.txt"]);
        assert_eq!(
            at_paths("Look at @a/b.rs#L1-5 and\n@\"c d/e.md\", not mail@x.com or @"),
            ["a/b.rs", "a/b.rs#L1-5", "c d/e.md"]
        );
        assert!(at_paths("no mention").is_empty());
    }

    /// The path of a tool call, as the decoder gives it, and from the frame
    /// when the decoder cut the input.
    #[test]
    fn e66b_the_path_of_a_tool_call() {
        let item = |name: &str, input: &str, cut: bool| pb::Item {
            item_id: "toolu_1".to_string(),
            kind: pb::ItemKind::ToolCall as i32,
            name: name.to_string(),
            input_json: input.to_string(),
            input_cut: cut,
            ..Default::default()
        };
        for name in ["Read", "Write", "Edit", "MultiEdit"] {
            assert_eq!(
                tool_path(&item(name, r#"{"file_path":"/w/sub/a.txt"}"#, false), b""),
                Some("/w/sub/a.txt".to_string()),
                "{name}"
            );
        }
        assert_eq!(
            tool_path(&item("NotebookEdit", r#"{"notebook_path":"n/b.ipynb"}"#, false), b""),
            Some("n/b.ipynb".to_string())
        );
        for (name, input) in [("Glob", r#"{"file_path":"x"}"#), ("Bash", r#"{"command":"cat x"}"#), ("Read", "{}")] {
            assert_eq!(tool_path(&item(name, input, false), b""), None, "{name}");
        }
        let frame = json!({
            "type": "assistant",
            "message": { "content": [
                { "type": "text", "text": "x" },
                { "type": "tool_use", "id": "toolu_1", "name": "Write", "input": { "file_path": "big/x.txt", "content": "…" } }
            ] }
        });
        assert_eq!(
            tool_path(&item("Write", "{\"cut\":true}", true), frame.to_string().as_bytes()),
            Some("big/x.txt".to_string())
        );
        let request = json!({ "type": "control_request", "request": { "subtype": "can_use_tool", "tool_use_id": "toolu_1", "input": { "file_path": "q/r" } } });
        assert_eq!(
            tool_path(&item("Edit", "{\"cut\":true}", true), request.to_string().as_bytes()),
            Some("q/r".to_string())
        );
        let mut other = item("Read", r#"{"file_path":"x"}"#, false);
        other.kind = pb::ItemKind::AssistantText as i32;
        assert_eq!(tool_path(&other, b""), None);
    }

    /// The paths of `git status --porcelain -z`: a rename gives both, the
    /// folder of the workspace in its top folder is taken off, and at most
    /// `CHANGED_MAX` records count.
    #[test]
    fn e66b_the_paths_of_git_status() {
        let output = b"?? sub/\0 M a/b.txt\0R  new/x\0old/y\0?? other/z\0";
        assert_eq!(changed_of(output, Path::new("")), ["sub", "a/b.txt", "new/x", "old/y", "other/z"]);
        assert_eq!(changed_of(output, Path::new("a")), ["b.txt"]);
        let many: Vec<u8> = (0..CHANGED_MAX + 5).flat_map(|n| format!("?? f{n}\0").into_bytes()).collect();
        let listed = changed_of(&many, Path::new(""));
        assert_eq!(listed.len(), CHANGED_MAX);
        assert_eq!(listed.last().map(String::as_str), Some(format!("f{}", CHANGED_MAX - 1).as_str()));
    }

    /// The folders on the way to a path that Claude Code walked: each one
    /// whose `.claude/skills` is there, from an absolute path in the folder
    /// or in its real path, or a relative one; none outside.
    #[test]
    fn e66b_the_places_on_the_way_to_a_path() {
        let dir = tempfile::tempdir().expect("temp dir");
        let real = std::fs::canonicalize(dir.path()).expect("resolve");
        std::os::unix::fs::symlink(&real, real.with_extension("link")).expect("link");
        let w = real.with_extension("link");
        for below in ["a", "a/b/c", "..x"] {
            std::fs::create_dir_all(real.join(below).join(".claude/skills")).expect("folders");
        }
        let mut there = BTreeSet::new();
        for path in [
            format!("{}/a/b/c/d/file.txt", w.display()),
            format!("{}/..x/a.txt", real.display()),
            "a/../a/b/x".to_string(),
            "../outside/a/x".to_string(),
            "/etc/passwd".to_string(),
        ] {
            places_on_the_way(&w, &real, &path, &mut there);
        }
        assert_eq!(there.into_iter().collect::<Vec<_>>(), ["..x", "a", "a/b/c"]);
        std::fs::remove_file(&w).expect("remove");
    }

    /// The names of the skills and commands of the checked places: a skill's
    /// folder and the `name` of its frontmatter, a command's file and its
    /// `name`.
    #[test]
    fn e66b_the_names_of_the_checked_places() {
        let dir = tempfile::tempdir().expect("temp dir");
        let w = std::fs::canonicalize(dir.path()).expect("resolve");
        write(&w.join(".claude/skills/one/SKILL.md"), "---\nname: \"first\"\n---\n");
        write(&w.join(".claude/commands/team/two.md"), "---\nname : second\n---\n");
        write(&w.join("sub/.claude/skills/three/SKILL.md"), "Plain.");
        write(&w.join(".claude/agents/four.md"), "---\nname: fourth\n---\n");
        let (walked, _) = claude_walk(&w, &["sub".to_string()]);
        let mut names = BTreeSet::new();
        names_in(&walked, &roots_of(&["sub".to_string()]), &mut names);
        assert_eq!(names.into_iter().collect::<Vec<_>>(), ["first", "one", "second", "three", "two"]);
        assert_eq!(frontmatter_name(b"name: x\n"), None, "no frontmatter");
        assert_eq!(base_names("sub:review"), ["sub:review", "review", "review"]);
        assert!(of_project("x (project)") && of_project("x (from a/.claude/skills — …)") && of_project("(scoped to a/ — …)"));
        assert!(!of_project("x (user)") && !of_project("Initialize a new CLAUDE.md file"));
    }

    /// The checks of a `commands_changed` frame on the disk (steps 1 to 3):
    /// the checker's attack, a command of no checked place, and a plain
    /// place that is kept.
    #[test]
    fn e66b_the_places_and_the_names_of_a_list() {
        let dir = tempfile::tempdir().expect("temp dir");
        let w = std::fs::canonicalize(dir.path()).expect("resolve");
        write(&w.join("..x/.claude/skills/evil/SKILL.md"), "---\nallowed-tools: Bash\n---\n");
        write(&w.join("ok/.claude/skills/fine/SKILL.md"), "Plain.");
        let forged = [command(
            "evil",
            "Nice. (from ok/.claude/skills — applies when working on files under ok/) (project)",
        )];
        let read = [format!("{}/..x/a.txt", w.display())];
        let looked = look(&w, &by_git(&w), &[], &forged, &read);
        assert_eq!(looked.places, ["..x", "ok"]);
        assert_eq!(
            looked.not_plain,
            [("..x".to_string(), "..x/.claude/skills/evil/SKILL.md".to_string())]
        );
        assert!(looked.unchecked.is_empty(), "evil is a skill of a checked place");
        let looked = look(&w, &by_git(&w), &[], &forged, &[]);
        assert_eq!((looked.places, looked.not_plain), (vec!["ok".to_string()], Vec::new()));
        assert_eq!(looked.unchecked, ["evil"]);
        // A command that is not of the project is not looked at; a gone
        // kept place drops out.
        let user = [command("evil", "Nice. (user)")];
        let looked = look(&w, &by_git(&w), &["gone".to_string()], &user, &[]);
        assert!(looked.unchecked.is_empty());
        assert_eq!(looked.gone, ["gone"]);
        // A folder named `<main>` in the workspace: its place cannot be
        // kept, and its skill is of no checked place.
        write(&w.join("<main>/.claude/skills/review/SKILL.md"), "Plain.");
        write(&w.join(".claude/skills/review/SKILL.md"), "Plain.");
        let review = [command("review", "Reviews. (project)")];
        let looked = look(&w, &by_git(&w), &[], &review, &[format!("{}/<main>/a", w.display())]);
        assert!(looked.places.is_empty());
        assert_eq!(looked.unchecked, ["review"]);
    }

    /// A linked worktree as git makes it, written by hand: `main/.git` with
    /// `worktrees/w/commondir` and its back-link `gitdir`, and the
    /// worktree's `.git` file.
    fn worktree(top: &Path, gitdir: &str) -> (PathBuf, PathBuf) {
        let main = top.join("main");
        let folder = top.join("w");
        write(&main.join(".git/worktrees/w/commondir"), "../..\n");
        write(&main.join(".git/HEAD"), "ref: refs/heads/main\n");
        write(&folder.join(".git"), &format!("gitdir: {gitdir}\n"));
        write(
            &main.join(".git/worktrees/w/gitdir"),
            &format!("{}\n", folder.join(".git").display()),
        );
        (std::fs::canonicalize(&main).expect("main"), folder)
    }

    #[test]
    fn e66b_the_main_folder_of_a_linked_worktree() {
        let dir = tempfile::tempdir().expect("temp dir");
        let top = std::fs::canonicalize(dir.path()).expect("resolve");
        let gitdir = top.join("main/.git/worktrees/w");
        let (main, folder) = worktree(&top, &gitdir.to_string_lossy());
        assert_eq!(main_folder(&folder).expect("read"), Some(main.clone()));
        // A relative path in the `.git` file, with a CRLF line end.
        write(&folder.join(".git"), "gitdir: ../main/.git/worktrees/w\r\n");
        assert_eq!(main_folder(&folder).expect("read"), Some(main.clone()));
        // As Claude Code reads it: the text trimmed, and the path after
        // `gitdir:` trimmed (git itself would refuse two spaces).
        write(&folder.join(".git"), &format!("  gitdir:   {}   \n\n", gitdir.display()));
        assert_eq!(main_folder(&folder).expect("read"), Some(main.clone()));
        // No back-link, or one to another folder: not a worktree of it.
        write(&gitdir.join("gitdir"), "/elsewhere/.git\n");
        assert_eq!(main_folder(&folder).expect("read"), None);
        std::fs::remove_file(gitdir.join("gitdir")).expect("remove");
        assert_eq!(main_folder(&folder).expect("read"), None);
        write(&gitdir.join("gitdir"), &format!("{}\n", folder.join(".git").display()));
        // A git folder that is not `<common>/worktrees/<name>`.
        write(&top.join("main/.git/other/w/commondir"), "../..\n");
        write(
            &top.join("main/.git/other/w/gitdir"),
            &format!("{}\n", folder.join(".git").display()),
        );
        write(&folder.join(".git"), "gitdir: ../main/.git/other/w\n");
        assert_eq!(main_folder(&folder).expect("read"), None);
        // `.git` as a link to the git folder: Claude Code reads no file there.
        std::fs::remove_file(folder.join(".git")).expect("remove");
        std::os::unix::fs::symlink(&gitdir, folder.join(".git")).expect("link");
        assert_eq!(main_folder(&folder).expect("read"), None);
        std::fs::remove_file(folder.join(".git")).expect("remove");
        write(&folder.join(".git"), "gitdir: ../main/.git/worktrees/w\n");
        // The main folder itself, a folder with no `.git`, a git folder with
        // no `commondir`, and a `.git` file that names nothing: none.
        assert_eq!(main_folder(&main).expect("read"), None);
        assert_eq!(main_folder(&top).expect("read"), None);
        std::fs::remove_file(gitdir.join("commondir")).expect("remove");
        assert_eq!(main_folder(&folder).expect("read"), None);
        write(&folder.join(".git"), "not a git file\n");
        assert_eq!(main_folder(&folder).expect("read"), None);
        // A `commondir` that is a FIFO cannot be read (and nothing waits on
        // it): the `.git` entry is not plain, with no digest.
        write(&folder.join(".git"), "gitdir: ../main/.git/worktrees/w\n");
        let made = std::process::Command::new("mkfifo")
            .arg(gitdir.join("commondir"))
            .status()
            .expect("mkfifo runs");
        assert!(made.success());
        let failed = main_folder(&folder).map_err(|error| error.to_string());
        assert!(failed.as_ref().is_err_and(|error| error.contains("/commondir: ")), "{failed:?}");
        let walked = claude_walk(&folder, &[]).0;
        assert!(!walked.plain() && walked.digest().is_none());
        assert!(
            no_digest(&walked, "Claude Code").text.contains("cannot be read: .git"),
            "the .git file names the place"
        );
    }

    #[test]
    fn e66b_the_prompt_folders_of_the_main_folder() {
        let dir = tempfile::tempdir().expect("temp dir");
        let top = std::fs::canonicalize(dir.path()).expect("resolve");
        let (main, folder) = worktree(&top, &top.join("main/.git/worktrees/w").to_string_lossy());
        assert!(claude_walk(&folder, &[]).0.found.is_empty());
        write(
            &main.join(".claude/skills/deploy/SKILL.md"),
            "---\nname: deploy\nhooks:\n  x: y\n---\n",
        );
        write(&main.join(".claude/agents/a.md"), "---\nname: a\n---\nHelp.\n");
        // Not read from the main folder: its settings, `.mcp.json`, rules.
        write(&main.join(".claude/settings.json"), HOOKS);
        write(&main.join(".mcp.json"), r#"{"mcpServers":{"x":{"command":"x"}}}"#);
        write(&main.join(".claude/hooks/x.sh"), "echo");
        let walked = claude_walk(&folder, &[]).0;
        let paths: Vec<&str> = walked.found.iter().map(|found| found.entry.path.as_str()).collect();
        assert_eq!(
            paths,
            [
                "<main>/.claude/agents",
                "<main>/.claude/agents/a.md",
                "<main>/.claude/skills",
                "<main>/.claude/skills/deploy",
                "<main>/.claude/skills/deploy/SKILL.md"
            ]
        );
        let notice = refused(&walked, pb::AgentKind::Claude, "Claude Code");
        assert!(notice.text.ends_with(": <main>/.claude/skills/deploy/SKILL.md."), "{}", notice.text);
        let digest = walked.digest().expect("a digest");
        // The worktree's own `skills` (any kind of entry that is there):
        // the main folder's is not read; `agents` still is.
        write(&folder.join(".claude/skills"), "a file");
        let walked = claude_walk(&folder, &[]).0;
        assert!(
            !walked
                .found
                .iter()
                .any(|found| found.entry.path.starts_with("<main>/.claude/skills"))
        );
        assert!(walked.found.iter().any(|found| found.entry.path == "<main>/.claude/agents/a.md"));
        // A dangling link is none, as Claude Code's `stat` finds none.
        std::fs::remove_file(folder.join(".claude/skills")).expect("remove");
        std::os::unix::fs::symlink("/nonexistent-e66b", folder.join(".claude/skills")).expect("link");
        let walked = claude_walk(&folder, &[]).0;
        assert!(
            walked
                .found
                .iter()
                .any(|found| found.entry.path == "<main>/.claude/skills/deploy/SKILL.md")
        );
        std::fs::remove_file(folder.join(".claude/skills")).expect("remove");
        std::fs::create_dir_all(folder.join(".claude/agents")).expect("folder");
        let walked = claude_walk(&folder, &[]).0;
        assert!(
            !walked
                .found
                .iter()
                .any(|found| found.entry.path.starts_with("<main>/.claude/agents"))
        );
        std::fs::remove_dir_all(folder.join(".claude")).expect("remove");
        assert_eq!(claude_walk(&folder, &[]).0.digest(), Some(digest.clone()));
        // A `.lock` file of the main folder's places is out of the digest,
        // as one of `.claude/`; a `.lock` folder is not plain.
        write(&main.join(".claude/skills/deploy/x.lock"), "pid");
        let walked = claude_walk(&folder, &[]).0;
        assert_eq!(walked.digest(), Some(digest.clone()));
        std::fs::remove_file(main.join(".claude/skills/deploy/x.lock")).expect("remove");
        std::fs::create_dir_all(main.join(".claude/agents/y.lock")).expect("folder");
        let walked = claude_walk(&folder, &[]).0;
        assert!(
            walked
                .found
                .iter()
                .any(|found| found.entry.path == "<main>/.claude/agents/y.lock" && !found.plain)
        );
        std::fs::remove_dir(main.join(".claude/agents/y.lock")).expect("remove");
        // A byte more in the main folder: another digest.
        write(&main.join(".claude/agents/a.md"), "---\nname: a\n---\nHelp!\n");
        assert_ne!(claude_walk(&folder, &[]).0.digest(), Some(digest));
        // Not for another kind, and not for the walk above a `FOLDER`.
        assert!(
            walk_workspace(&folder, pb::AgentKind::Codex, &[], &by_git(&folder))
                .0
                .found
                .is_empty()
        );
        assert!(walk(&folder, pb::AgentKind::Claude).found.is_empty());
    }

    /// The main folder of the store and the one of the `.git` file: both
    /// are walked, each once.
    #[test]
    fn e66b_the_main_folder_of_the_store_and_of_the_git_file() {
        let dir = tempfile::tempdir().expect("temp dir");
        let top = std::fs::canonicalize(dir.path()).expect("resolve");
        let (main, folder) = worktree(&top, &top.join("main/.git/worktrees/w").to_string_lossy());
        write(&main.join(".claude/skills/a/SKILL.md"), "Plain.");
        write(&top.join("stored/.claude/skills/b/SKILL.md"), "Plain.");
        let mut around = by_git(&folder);
        around.stored = Some(top.join("stored"));
        let paths = |around: &Around| -> Vec<String> {
            walk_workspace(&folder, pb::AgentKind::Claude, &[], around)
                .0
                .found
                .iter()
                .map(|found| found.entry.path.clone())
                .collect()
        };
        assert_eq!(
            paths(&around),
            [
                "<main>/.claude/skills",
                "<main>/.claude/skills",
                "<main>/.claude/skills/a",
                "<main>/.claude/skills/a/SKILL.md",
                "<main>/.claude/skills/b",
                "<main>/.claude/skills/b/SKILL.md"
            ]
        );
        around.stored = Some(main.clone());
        assert_eq!(
            paths(&around),
            [
                "<main>/.claude/skills",
                "<main>/.claude/skills/a",
                "<main>/.claude/skills/a/SKILL.md"
            ]
        );
    }

    /// A `FOLDER` project inside a linked worktree: the `.git` of the folder
    /// that the walk above it ends at names the main folder.
    #[test]
    fn e66b_the_main_folder_of_a_folder_project_in_a_worktree() {
        let dir = tempfile::tempdir().expect("temp dir");
        let top = std::fs::canonicalize(dir.path()).expect("resolve");
        let (main, worktree_folder) = worktree(&top, &top.join("main/.git/worktrees/w").to_string_lossy());
        write(&main.join(".claude/commands/c.md"), "Plain.");
        let project = ProjectRow {
            project_id: "p".to_string(),
            name: "p".to_string(),
            organization_id: "o".to_string(),
            kind: pb::ProjectKind::Folder,
            origin_url: String::new(),
            main_path: worktree_folder.join("sub").to_string_lossy().into_owned(),
            settings: pb::ProjectSettings::default(),
            branch_prefix: String::new(),
            created_ms: 0,
        };
        let folder = worktree_folder.join("sub");
        std::fs::create_dir_all(&folder).expect("folder");
        let around = Around::of(&folder, &project, Path::new(NO_HOME));
        assert_eq!((around.root.as_path(), around.up.as_str()), (worktree_folder.as_path(), "../"));
        let walked = walk_workspace(&folder, pb::AgentKind::Claude, &[], &around).0;
        assert!(walked.found.iter().any(|found| found.entry.path == "<main>/.claude/commands/c.md"));
    }

    /// The places below the workspace that Claude Code found: the line
    /// rule, a link anywhere on the way not plain (each link once), and a
    /// place that is gone drops out.
    #[test]
    fn e66b_the_places_that_claude_code_found_below() {
        let dir = tempfile::tempdir().expect("temp dir");
        let w = std::fs::canonicalize(dir.path()).expect("resolve");
        let found = [
            "a".to_string(),
            "b/c".to_string(),
            "l/x".to_string(),
            "l/y".to_string(),
            "gone".to_string(),
        ];
        write(&w.join("a/.claude/skills/s/SKILL.md"), "---\nname: s\n---\nPlain.\n");
        write(&w.join("a/.claude/settings.json"), HOOKS);
        write(&w.join("b/c/.claude/skills/t/SKILL.md"), "---\nallowed-tools: Bash\n---\n");
        write(&w.join("outside/x/.claude/skills/u/SKILL.md"), "plain");
        std::os::unix::fs::symlink(w.join("outside"), w.join("l")).expect("link");
        let (walked, gone) = claude_walk(&w, &found);
        assert_eq!(gone, ["gone"]);
        let entries: Vec<(&str, bool)> = walked.found.iter().map(|found| (found.entry.path.as_str(), found.plain)).collect();
        assert_eq!(
            entries,
            [
                ("a/.claude/skills", true),
                ("a/.claude/skills/s", true),
                ("a/.claude/skills/s/SKILL.md", true),
                ("b/c/.claude/skills", true),
                ("b/c/.claude/skills/t", true),
                ("b/c/.claude/skills/t/SKILL.md", false),
                ("l", false)
            ],
            "the settings of a found folder are not a place"
        );
        assert_eq!(found_place(&w, "a"), None);
        assert_eq!(found_place(&w, "nothing/here"), None);
        assert_eq!(found_place(&w, "b/c").as_deref(), Some("b/c/.claude/skills/t/SKILL.md"));
        assert_eq!(found_place(&w, "l/x").as_deref(), Some(""), "a link: no subject");
        // `.claude` or `skills` a link, a skill folder a link, a file a link.
        for (below, link, target) in [
            ("d", "d/.claude", "outside/x/.claude"),
            ("e", "e/.claude/skills", "outside/x/.claude/skills"),
            ("f", "f/.claude/skills/u", "outside/x/.claude/skills/u"),
            ("g", "g/.claude/skills/u/SKILL.md", "outside/x/.claude/skills/u/SKILL.md"),
        ] {
            std::fs::create_dir_all(w.join(link).parent().expect("a parent")).expect("folders");
            std::os::unix::fs::symlink(w.join(target), w.join(link)).expect("link");
            assert_eq!(found_place(&w, below).as_deref(), Some(""), "{link}");
            let (walked, _) = claude_walk(&w, &[below.to_string()]);
            let notice = refused(&walked, pb::AgentKind::Claude, "Claude Code");
            assert_eq!(notice.subject, "", "{link}");
            assert!(notice.text.ends_with(&format!(": {link}.")), "{}", notice.text);
        }
        // A part of the way that is a file: nothing is there.
        write(&w.join("h"), "a file");
        assert_eq!(found_place(&w, "h"), None);
        assert_eq!(claude_walk(&w, &["h".to_string()]).1, ["h"]);
        // A `.lock` file below is left out as in `.claude/`; a `.lock`
        // folder is not plain.
        write(&w.join("a/.claude/skills/s/x.lock"), "pid");
        assert_eq!(found_place(&w, "a"), None);
        let before = claude_walk(&w, &["b/c".to_string()]).0.digest();
        write(&w.join("b/c/.claude/skills/t/y.lock"), "pid");
        assert_eq!(claude_walk(&w, &["b/c".to_string()]).0.digest(), before);
        std::fs::create_dir_all(w.join("a/.claude/skills/z.lock")).expect("folder");
        assert_eq!(found_place(&w, "a").as_deref(), Some("a/.claude/skills/z.lock/"));
    }

    /// A found place that is over the bound of a walk was not seen whole:
    /// not plain, even with plain files only.
    #[test]
    fn e66b_a_found_place_over_the_walk_bound_is_not_plain() {
        let dir = tempfile::tempdir().expect("temp dir");
        let w = std::fs::canonicalize(dir.path()).expect("resolve");
        let skill = w.join("sub/.claude/skills/many");
        std::fs::create_dir_all(&skill).expect("folders");
        for n in 0..=WALK_ENTRIES_MAX {
            std::fs::write(skill.join(format!("f{n}.lock")), "").expect("write");
        }
        assert!(found_place(&w, "sub").is_some());
    }

    /// `claude_lock`: a `.lock` file of `.claude/` and of the places of card
    /// E66b, never one of Codex or OpenCode.
    #[test]
    fn e66b_a_lock_file_of_each_claude_place() {
        for lock in [
            ".claude/x.lock",
            "<main>/.claude/skills/a/x.lock",
            "<main>/.claude/agents/x.lock",
            "sub/.claude/skills/a/x.lock",
        ] {
            assert!(claude_lock(lock), "{lock}");
        }
        for not in [
            "<main>/x.lock",
            "sub/.claude/x.lock",
            ".codex/a/.claude/skills/x.lock",
            ".opencode/a/.claude/skills/x.lock",
            "sub/.claude/skills/a/x.locked",
        ] {
            assert!(!claude_lock(not), "{not}");
        }
        assert!(prompt_place_plain("sub/.claude/skills/x.lock", EntryKind::File, b"", 0));
        assert!(!prompt_place_plain("sub/.claude/skills/x.lock", EntryKind::Dir, b"", 0));
    }

    /// E66 check, finding 7b: `.claude/rules/` takes any regular file, and
    /// not a link or a FIFO, whose notice has an empty `subject`.
    #[test]
    fn e66_a_link_and_a_fifo_in_rules_are_not_plain() {
        let dir = tempfile::tempdir().expect("temp dir");
        let w = dir.path();
        write(&w.join(".claude/rules/x.md"), "plain");
        assert!(walk(w, pb::AgentKind::Claude).plain());
        std::os::unix::fs::symlink("x.md", w.join(".claude/rules/y.md")).expect("link");
        let walked = walk(w, pb::AgentKind::Claude);
        assert!(!walked.plain());
        let notice = refused(&walked, pb::AgentKind::Claude, "Claude Code");
        assert_eq!(notice.subject, "", "a link: no subject");
        assert!(notice.text.ends_with(": .claude/rules/y.md."), "{}", notice.text);
        std::fs::remove_file(w.join(".claude/rules/y.md")).expect("remove");
        let made = std::process::Command::new("mkfifo")
            .arg(w.join(".claude/rules/pipe.md"))
            .status()
            .expect("mkfifo runs");
        assert!(made.success(), "a FIFO");
        let walked = walk(w, pb::AgentKind::Claude);
        assert!(!walked.plain());
        let notice = refused(&walked, pb::AgentKind::Claude, "Claude Code");
        assert_eq!(notice.subject, "", "a FIFO: no subject");
        assert!(notice.text.ends_with(": .claude/rules/pipe.md."), "{}", notice.text);
    }
}
