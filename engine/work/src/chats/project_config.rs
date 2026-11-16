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
//! their rules are card E66: `claude_places`. Card E66b adds the two places
//! that Claude Code finds while it runs: the prompt folders of the main
//! folder of the project (`main_places`), and the `.claude/skills/` folders
//! below the workspace that it names in a `commands_changed` frame
//! (`found_places`, `Engine::claude_found`).
//!
//! **A security gate**: the engine opens each entry without following a
//! link and without blocking, and reads at most what a rule needs.

use std::ffi::OsStr;
use std::io::Read;
use std::os::unix::ffi::OsStrExt;
use std::path::{Path, PathBuf};

use pitwall_agent::acp::wire::opencode_config_plain;
use pitwall_agent::claude::decode::ListedCommand;
use pitwall_agent::codex::side::{codex_config_plain, codex_server_lines};
use pitwall_core::EngineError;
use pitwall_core::limits::{
    FILE_READ_MAX_BYTES, PROJECT_CONFIG_FILE_MAX_BYTES, PROJECT_CONFIG_FILES_MAX, PROJECT_CONFIG_SHOW_BYTES, PROJECT_CONFIG_TOTAL_MAX_BYTES,
};
use pitwall_protocol::pb;
use pitwall_protocol::pb::ErrorCode;
use pitwall_store::ProjectRow;
use prost::Message;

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
        let entries: Vec<ConfigEntry> = self.found.iter().map(|found| found.entry.clone()).collect();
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
/// plain rule and the digest leave it out (rules 2 and 6).
fn claude_lock(rel: &str) -> bool {
    rel.starts_with(".claude/") && rel.ends_with(".lock")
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

/// The prompt folders of `.claude/` that Claude Code loads from the main
/// folder of the project, each when a linked worktree has none of that
/// name of its own (5.10, card E66b).
const MAIN_FOLDERS: [&str; 3] = ["skills", "commands", "agents"];

/// The plain rule of the places that Claude Code finds beside `.claude/`
/// and `.mcp.json` of the workspace (5.10, card E66b): a prompt folder of
/// the main folder of the project, and `<D>/.claude/skills/` below the
/// workspace. A folder is plain, and a regular file that passes the line
/// rule; a link, a FIFO and every other kind are not plain.
fn prompt_place_plain(_rel: &str, kind: EntryKind, content: &[u8], bytes: u64) -> bool {
    match kind {
        EntryKind::Dir => true,
        EntryKind::File => bytes <= PROJECT_CONFIG_FILE_MAX_BYTES && claude_prompt_plain(content),
        EntryKind::Link | EntryKind::Other => false,
    }
}

/// The bytes of a small file that git keeps (the `.git` file of a
/// worktree, `commondir`), at most `PROJECT_CONFIG_FILE_MAX_BYTES`: a link
/// is followed, as git and Claude Code follow it, and the file is opened
/// without waiting and read only when it is a regular file (an agent can
/// put a FIFO there). Not async.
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

/// The path that the first line of a file of git names after `prefix`
/// (`gitdir: ` in a `.git` file, nothing in `commondir`), with its line end
/// taken off, as git reads it. `None` with no such path.
fn git_path<'a>(content: &'a [u8], prefix: &[u8]) -> Option<&'a Path> {
    let line = content.split(|byte| *byte == b'\n').next()?;
    let line = line.strip_suffix(b"\r").unwrap_or(line);
    let path = line.strip_prefix(prefix)?;
    (!path.is_empty()).then(|| Path::new(OsStr::from_bytes(path)))
}

/// The main folder of the project of the linked worktree `folder`, found as
/// Claude Code and git find it, with no `git` run (5.10, card E66b): the
/// `.git` file of the worktree names its git folder (`gitdir: <path>`; a
/// `.git` folder, also through a link, is its own git folder), whose
/// `commondir` names the common git folder, and the main folder is the
/// parent of that. `None` with no `.git` (nothing), when the git folder has
/// no `commondir` (a main folder of its own), when the common git folder is
/// not there, or when the main folder is `folder` itself. An error says
/// which file or folder of that way could not be read. Not async.
fn main_folder(folder: &Path) -> std::io::Result<Option<PathBuf>> {
    let named = |path: &Path, error: std::io::Error| std::io::Error::new(error.kind(), format!("{}: {error}", path.display()));
    let dot_git = folder.join(".git");
    let git_dir = match std::fs::metadata(&dot_git) {
        Ok(meta) if meta.is_dir() => dot_git,
        Ok(meta) if meta.is_file() => {
            let content = read_git_file(&dot_git).map_err(|error| named(&dot_git, error))?;
            match git_path(&content, b"gitdir: ") {
                Some(path) => folder.join(path),
                None => return Err(named(&dot_git, std::io::Error::other("it names no git folder"))),
            }
        }
        Ok(_) => return Err(named(&dot_git, std::io::Error::other("neither a file nor a folder"))),
        Err(error) if absent(&error) => return Ok(None),
        Err(error) => return Err(named(&dot_git, error)),
    };
    let commondir = git_dir.join("commondir");
    let content = match read_git_file(&commondir) {
        Ok(content) => content,
        Err(error) if absent(&error) => return Ok(None),
        Err(error) => return Err(named(&commondir, error)),
    };
    let Some(common) = git_path(&content, b"").map(|path| git_dir.join(path)) else {
        return Err(named(&commondir, std::io::Error::other("it names no folder")));
    };
    let common = match std::fs::canonicalize(&common) {
        Ok(common) => common,
        Err(error) if absent(&error) => return Ok(None),
        Err(error) => return Err(named(&common, error)),
    };
    let Some(main) = common.parent() else {
        return Ok(None);
    };
    let here = std::fs::canonicalize(folder).unwrap_or_else(|_| folder.to_path_buf());
    Ok((main != here).then(|| main.to_path_buf()))
}

/// The prompt folders of the main folder of the project (5.10, card E66b):
/// in a linked worktree that has no entry `skills`, `commands` or `agents`
/// of its own in `.claude/` (of any kind), Claude Code loads that one of
/// the main folder. Each is walked as a Claude place (the line rule for its
/// files, a link not plain, also on the way from the main folder), under
/// the relative path `<main>/.claude/…`. When the way to the main folder
/// cannot be read, the entry `.git` is not plain, and there is no digest
/// (rule 6). Not async.
fn main_places(folder: &Path, walk: &mut Walk) {
    let main = match main_folder(folder) {
        Ok(Some(main)) => main,
        Ok(None) => return,
        // The way to it starts at `.git` of the workspace: the notice of
        // rule 6 names that, and the log the file of the way.
        Err(error) => {
            walk.cannot_read(".git".to_string(), &error);
            walk.push(".git".to_string(), EntryKind::Other, Vec::new(), 0, false);
            return;
        }
    };
    for name in MAIN_FOLDERS {
        // Its own entry of that name, of any kind, is what Claude Code
        // loads in the place of the main folder's (an error: none known,
        // so the main folder's is walked). A link in the place of `.claude`
        // of the main folder is one entry, taken once.
        if std::fs::symlink_metadata(folder.join(".claude").join(name)).is_ok() {
            continue;
        }
        walk.place_below(&main, &format!("{MAIN}/"), &format!(".claude/{name}"), &prompt_place_plain);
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
/// alone (5.10, card E66b): true when it is plain or not there. Not async.
fn found_place_plain(folder: &Path, below: &str) -> bool {
    let mut walk = Walk::default();
    walk.place_below(folder, "", &format!("{below}/.claude/skills"), &prompt_place_plain);
    walk.plain() && !walk.stopped
}

/// What Claude Code 2.1.322 writes at the end of the description of a
/// command that it found below its start folder, around that folder `D`:
/// `(from <D>/.claude/skills — applies when working on files under <D>/)`,
/// then ` (project)` (5.10, card E66b; the run of 16 Nov).
const FROM: &str = "(from ";
const FROM_MIDDLE: &str = "/.claude/skills — applies when working on files under ";
const FROM_END: &str = "/)";
const FROM_SOURCE: &str = " (project)";

/// Each folder `D` that the end of `description` can be read with (5.10,
/// card E66b): the text ends with `(from <D>/.claude/skills — applies when
/// working on files under <D>/)`, then ` (project)` or nothing, with the
/// same `D` both times. The description of a skill and the name of a folder
/// can hold those words too, so a text can be read in more than one way:
/// each way is given, and the caller checks them all (the one that Claude
/// Code wrote is among them). None: the place cannot be read from the
/// description.
pub(crate) fn found_below(description: &str) -> Vec<String> {
    let text = description.strip_suffix(FROM_SOURCE).unwrap_or(description);
    let Some(text) = text.strip_suffix(FROM_END) else {
        return Vec::new();
    };
    let mut places: Vec<String> = Vec::new();
    for (at, _) in text.match_indices(FROM_MIDDLE) {
        let (head, below) = (&text[..at], &text[at + FROM_MIDDLE.len()..]);
        let read = head.strip_suffix(below).is_some_and(|rest| rest.ends_with(FROM));
        if read && !places.iter().any(|place| place == below) {
            places.push(below.to_string());
        }
    }
    places
}

/// True when `below` is a relative path of folders below the workspace
/// folder (5.10, card E66b): not empty, not absolute, each part a name (no
/// empty part, no `.` and no `..`), and no NUL.
pub(crate) fn is_below(below: &str) -> bool {
    !below.is_empty() && !below.contains('\0') && below.split('/').all(|part| !matches!(part, "" | "." | ".."))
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

/// The places of rule 1 of `kind` in one folder, walked: the folders above
/// a `FOLDER` project. Not async.
pub(crate) fn walk(folder: &Path, kind: pb::AgentKind) -> Walk {
    let mut walk = Walk::default();
    places(folder, kind, &mut walk);
    sorted(walk)
}

/// The places of `kind` of the folder of a workspace, walked: rule 1, and
/// for Claude Code also the two places of card E66b, the prompt folders of
/// the main folder of the project (`main_places`) and the places below the
/// workspace that Claude Code found while it ran (`found`). The answer has
/// the places of `found` that are gone from the disk too. Not async.
pub(crate) fn walk_workspace(folder: &Path, kind: pb::AgentKind, found: &[String]) -> (Walk, Vec<String>) {
    let mut walk = Walk::default();
    places(folder, kind, &mut walk);
    let mut gone = Vec::new();
    if kind == pb::AgentKind::Claude {
        main_places(folder, &mut walk);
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
/// whose path is in the text, and for an entry of the main folder of the
/// project, `<main>/…`, which is not a path in the workspace). For Codex,
/// the server lines of `config.toml` after the text.
fn refused(walk: &Walk, kind: pb::AgentKind, name: &str) -> Failed {
    let not_plain: Vec<&Found> = walk.found.iter().filter(|found| !found.plain).collect();
    let subject = match not_plain.first() {
        Some(found)
            if matches!(found.entry.kind, EntryKind::File | EntryKind::Dir) && !found.entry.path.starts_with(&format!("{MAIN}/")) =>
        {
            shown(found)
        }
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
        let (walked, gone) = tokio::task::spawn_blocking(move || walk_workspace(&folder, kind, &found))
            .await
            .map_err(|error| EngineError::internal("the project's own config", error))?;
        self.drop_gone(&workspace.workspace_id, &gone);
        Ok(walked)
    }

    /// CONTRACTS-5.md 5.10, card E66b: the commands of a list of a live
    /// Claude process of the workspace that the session manager looks at
    /// (`chats::claude_commands`), each with `placed`: true for a command
    /// whose name was not in the list before, whose place must be read from
    /// its description. For each, every folder `D` that its description
    /// names (`found_below`); the place `<D>/.claude/skills/` is walked
    /// alone, and one that is not plain is kept with the workspace, and
    /// then the check of 5.10 runs on all the Claude places of now (allowed
    /// with these bytes: `Ok`). `Err` is the notice of a refused start: a
    /// command that must be placed and whose place cannot be read from its
    /// description, a `D` that is not below the workspace folder, a place
    /// that is not plain and not allowed. `agent_id` is the entry of the
    /// chat, for its name in the texts. It holds no lock of a chat, and
    /// fails closed: an error of the engine is a notice with `retry`.
    pub(super) async fn claude_found(
        &self,
        workspace_id: &str,
        agent_id: &str,
        commands: Vec<(ListedCommand, bool)>,
    ) -> Result<(), Failed> {
        let name = match self.store(|s| s.agent(agent_id)) {
            Ok(agent) => agent.map_or_else(|| agent_id.to_string(), |agent| agent.name),
            Err(error) => return Err(Failed::retry(error)),
        };
        let start = format!("This workspace has config of {name} that can start programs outside the sandbox: ");
        let mut places: Vec<String> = Vec::new();
        for (command, placed) in &commands {
            let below = found_below(&command.description);
            if below.is_empty() && *placed {
                tracing::info!(command = %command.name, "Claude Code listed a new command whose place cannot be read from its description (CONTRACTS-5.md 5.10)");
                return Err(Failed::new(
                    format!(
                        "{start}the command /{} that Claude Code found, whose folder it did not name.",
                        command.name
                    ),
                    "project_config",
                ));
            }
            if let Some(outside) = below.iter().find(|below| !is_below(below)) {
                tracing::info!(command = %command.name, place = %outside, "Claude Code found a command outside the workspace folder (CONTRACTS-5.md 5.10)");
                return Err(Failed::new(format!("{start}{outside}/.claude/skills/."), "project_config"));
            }
            for below in below {
                if !places.contains(&below) {
                    places.push(below);
                }
            }
        }
        if places.is_empty() {
            return Ok(());
        }
        let checked = async {
            let workspace = self.workspace(workspace_id)?;
            let project = self.project(&workspace.project_id)?;
            let folder = workspace_folder(self.paths(), &project, &workspace);
            tokio::task::spawn_blocking(move || {
                places
                    .into_iter()
                    .filter(|below| !found_place_plain(&folder, below))
                    .collect::<Vec<String>>()
            })
            .await
            .map_err(|error| EngineError::internal("the project's own config", error))
        };
        let not_plain = match checked.await {
            Ok(not_plain) => not_plain,
            Err(error) => {
                tracing::error!(%error, workspace = %workspace_id, "a place that Claude Code found could not be checked");
                return Err(Failed::retry(error));
            }
        };
        if not_plain.is_empty() {
            return Ok(());
        }
        for below in &not_plain {
            tracing::info!(workspace = %workspace_id, place = %below, "Claude Code found skills below the workspace that are not plain: a place of the workspace from now on (CONTRACTS-5.md 5.10)");
            self.keep_found(workspace_id, below);
        }
        self.claude_config(workspace_id, agent_id).await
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
        let (walked, above, gone) = tokio::task::spawn_blocking(move || {
            let above = above.then(|| above_not_plain(&folder, &home, kind)).flatten();
            let (walked, gone) = walk_workspace(&folder, kind, &found);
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
        Ok(Check::Refused(refused(&walked, kind, name)))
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

    /// Card E66b: the folder `D` from the end of a description, as Claude
    /// Code 2.1.322 wrote it in the run of 16 Nov.
    #[test]
    fn e66b_the_folder_of_a_found_command_from_its_description() {
        let run = "Writes a marker file. Use when asked for the marker. (from sub/.claude/skills — applies when working on files under sub/) (project)";
        assert_eq!(found_below(run), ["sub"]);
        let deep = "x (from a/b c/.claude/skills — applies when working on files under a/b c/)";
        assert_eq!(found_below(deep), ["a/b c"], "with no source label too");
        for none in [
            "",
            "Does things. (project)",
            "Imports data (from CSV files) (project)",
            "(from sub/.claude/skills) (project)",
            // Two folders that differ: not the form of Claude Code.
            "x (from a/.claude/skills — applies when working on files under b/) (project)",
            // Not at the end.
            "x (from a/.claude/skills — applies when working on files under a/) (project) more",
        ] {
            assert!(found_below(none).is_empty(), "{none}");
        }
        // The words of a description before Claude Code's own end do not
        // move the folder that is read.
        let decoy = format!("Nice (from ok/.claude/skills — applies when working on files under ok/) {run}");
        assert_eq!(found_below(&decoy), ["sub"]);
        // A folder whose name holds the words: every reading is given, the
        // one that Claude Code meant among them.
        let inner = "y/.claude/skills — applies when working on files under y";
        let tricky = format!("z (from {inner}/.claude/skills — applies when working on files under {inner}/) (project)");
        let read = found_below(&tricky);
        assert!(read.contains(&inner.to_string()), "{read:?}");
        // `..` is read, and is not below the workspace.
        let up = "x (from ../.claude/skills — applies when working on files under ../) (project)";
        assert_eq!(found_below(up), [".."]);
        assert!(!is_below(".."));
    }

    #[test]
    fn e66b_a_folder_below_the_workspace() {
        for below in ["sub", "a/b", "a b/c", ".hidden", "<main>"] {
            assert!(is_below(below), "{below}");
        }
        for not in ["", ".", "..", "/abs", "a/../b", "a//b", "a/", "./a", "a/.", "a\0b"] {
            assert!(!is_below(not), "{not:?}");
        }
    }

    /// A linked worktree as git makes it, written by hand: `main/.git` with
    /// `worktrees/w/commondir`, and the worktree's `.git` file.
    fn worktree(top: &Path, gitdir: &str) -> (PathBuf, PathBuf) {
        let main = top.join("main");
        let folder = top.join("w");
        write(&main.join(".git/worktrees/w/commondir"), "../..\n");
        write(&main.join(".git/HEAD"), "ref: refs/heads/main\n");
        write(&folder.join(".git"), &format!("gitdir: {gitdir}\n"));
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
        // `.git` as a link to the git folder of the worktree: git reads its
        // `commondir` the same way.
        std::fs::remove_file(folder.join(".git")).expect("remove");
        std::os::unix::fs::symlink(&gitdir, folder.join(".git")).expect("link");
        assert_eq!(main_folder(&folder).expect("read"), Some(main.clone()));
        std::fs::remove_file(folder.join(".git")).expect("remove");
        write(&folder.join(".git"), "gitdir: ../main/.git/worktrees/w\n");
        // The main folder itself, a folder with no `.git`, and a git folder
        // with no `commondir` (not a linked worktree): none.
        assert_eq!(main_folder(&main).expect("read"), None);
        assert_eq!(main_folder(&top).expect("read"), None);
        std::fs::remove_file(gitdir.join("commondir")).expect("remove");
        assert_eq!(main_folder(&folder).expect("read"), None);
        // A `.git` file that names nothing, and a `commondir` that is a
        // FIFO, cannot be read (and nothing waits on the FIFO).
        write(&folder.join(".git"), "not a git file\n");
        let failed = main_folder(&folder).map_err(|error| error.to_string());
        assert!(failed.as_ref().is_err_and(|error| error.contains("/w/.git: ")), "{failed:?}");
        write(&folder.join(".git"), "gitdir: ../main/.git/worktrees/w\n");
        let made = std::process::Command::new("mkfifo")
            .arg(gitdir.join("commondir"))
            .status()
            .expect("mkfifo runs");
        assert!(made.success());
        let failed = main_folder(&folder).map_err(|error| error.to_string());
        assert!(failed.as_ref().is_err_and(|error| error.contains("/commondir: ")), "{failed:?}");
        let walked = walk_workspace(&folder, pb::AgentKind::Claude, &[]).0;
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
        assert!(walk_workspace(&folder, pb::AgentKind::Claude, &[]).0.found.is_empty());
        write(
            &main.join(".claude/skills/deploy/SKILL.md"),
            "---\nname: deploy\nhooks:\n  x: y\n---\n",
        );
        write(&main.join(".claude/agents/a.md"), "---\nname: a\n---\nHelp.\n");
        // Not read from the main folder: its settings, `.mcp.json`, rules.
        write(&main.join(".claude/settings.json"), HOOKS);
        write(&main.join(".mcp.json"), r#"{"mcpServers":{"x":{"command":"x"}}}"#);
        write(&main.join(".claude/hooks/x.sh"), "echo");
        let walked = walk_workspace(&folder, pb::AgentKind::Claude, &[]).0;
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
        assert_eq!(notice.subject, "", "not a path of the workspace");
        assert!(notice.text.ends_with(": <main>/.claude/skills/deploy/SKILL.md."), "{}", notice.text);
        let digest = walked.digest().expect("a digest");
        // The worktree's own `skills` (any kind of entry): the main
        // folder's is not read; `agents` still is.
        write(&folder.join(".claude/skills"), "a file");
        let walked = walk_workspace(&folder, pb::AgentKind::Claude, &[]).0;
        assert!(
            !walked
                .found
                .iter()
                .any(|found| found.entry.path.starts_with("<main>/.claude/skills"))
        );
        assert!(walked.found.iter().any(|found| found.entry.path == "<main>/.claude/agents/a.md"));
        std::fs::remove_file(folder.join(".claude/skills")).expect("remove");
        std::fs::create_dir_all(folder.join(".claude/agents")).expect("folder");
        let walked = walk_workspace(&folder, pb::AgentKind::Claude, &[]).0;
        assert!(
            !walked
                .found
                .iter()
                .any(|found| found.entry.path.starts_with("<main>/.claude/agents"))
        );
        std::fs::remove_dir_all(folder.join(".claude")).expect("remove");
        assert_eq!(walk_workspace(&folder, pb::AgentKind::Claude, &[]).0.digest(), Some(digest.clone()));
        // A byte more in the main folder: another digest.
        write(&main.join(".claude/agents/a.md"), "---\nname: a\n---\nHelp!\n");
        assert_ne!(walk_workspace(&folder, pb::AgentKind::Claude, &[]).0.digest(), Some(digest));
        // Not for another kind, and not for the walk above a `FOLDER`.
        assert!(walk_workspace(&folder, pb::AgentKind::Codex, &[]).0.found.is_empty());
        assert!(walk(&folder, pb::AgentKind::Claude).found.is_empty());
    }

    #[test]
    fn e66b_a_link_on_the_way_to_a_place_of_the_main_folder() {
        let dir = tempfile::tempdir().expect("temp dir");
        let top = std::fs::canonicalize(dir.path()).expect("resolve");
        let (main, folder) = worktree(&top, &top.join("main/.git/worktrees/w").to_string_lossy());
        write(&top.join("elsewhere/skills/x/SKILL.md"), "plain");
        std::os::unix::fs::symlink(top.join("elsewhere"), main.join(".claude")).expect("link");
        let walked = walk_workspace(&folder, pb::AgentKind::Claude, &[]).0;
        let paths: Vec<&str> = walked.found.iter().map(|found| found.entry.path.as_str()).collect();
        assert_eq!(paths, ["<main>/.claude"], "one entry, not followed");
        assert!(!walked.plain());
        std::fs::remove_file(main.join(".claude")).expect("remove");
        std::fs::create_dir_all(main.join(".claude")).expect("folder");
        std::os::unix::fs::symlink(top.join("elsewhere/skills"), main.join(".claude/skills")).expect("link");
        let walked = walk_workspace(&folder, pb::AgentKind::Claude, &[]).0;
        let paths: Vec<&str> = walked.found.iter().map(|found| found.entry.path.as_str()).collect();
        assert_eq!(paths, ["<main>/.claude/skills"]);
        assert!(!walked.plain());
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
        let (walked, gone) = walk_workspace(&w, pb::AgentKind::Claude, &found);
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
        assert!(found_place_plain(&w, "a"));
        assert!(found_place_plain(&w, "nothing/here"));
        assert!(!found_place_plain(&w, "b/c"));
        assert!(!found_place_plain(&w, "l/x"));
        // `.claude` or `skills` a link, a skill folder a link, a file a link.
        for (below, link, target) in [
            ("d", "d/.claude", "outside/x/.claude"),
            ("e", "e/.claude/skills", "outside/x/.claude/skills"),
            ("f", "f/.claude/skills/u", "outside/x/.claude/skills/u"),
            ("g", "g/.claude/skills/u/SKILL.md", "outside/x/.claude/skills/u/SKILL.md"),
        ] {
            std::fs::create_dir_all(w.join(link).parent().expect("a parent")).expect("folders");
            std::os::unix::fs::symlink(w.join(target), w.join(link)).expect("link");
            assert!(!found_place_plain(&w, below), "{link}");
            let (walked, _) = walk_workspace(&w, pb::AgentKind::Claude, &[below.to_string()]);
            let notice = refused(&walked, pb::AgentKind::Claude, "Claude Code");
            assert_eq!(notice.subject, "", "{link}");
            assert!(notice.text.ends_with(&format!(": {link}.")), "{}", notice.text);
        }
        // A part of the way that is a file: nothing is there.
        write(&w.join("h"), "a file");
        assert!(found_place_plain(&w, "h"));
        assert_eq!(walk_workspace(&w, pb::AgentKind::Claude, &["h".to_string()]).1, ["h"]);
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
