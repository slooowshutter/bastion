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
//! their rules are card E66: `place_names` and `claude_plain`; the prompt
//! folders of the main folder of the project are card E66b (`main_places`),
//! and the `.claude/skills/` folders below the workspace folder, listed at
//! each check, card E66c (`Engine::below`, `below_places`).
//!
//! **A security gate**: the engine opens each entry without following a
//! link and without blocking, and reads at most what a rule needs.

use std::collections::{BTreeSet, HashSet};
use std::ffi::OsStr;
use std::io::{BufRead, Read};
use std::os::unix::ffi::OsStrExt;
use std::path::{Path, PathBuf};
use std::sync::Arc;

use bastion_agent::acp::wire::opencode_config_plain;
use bastion_agent::codex::side::{codex_config_plain, codex_server_lines};
use bastion_core::EngineError;
use bastion_core::limits::{
    FILE_READ_MAX_BYTES, PROJECT_CONFIG_FILE_MAX_BYTES, PROJECT_CONFIG_FILES_MAX, PROJECT_CONFIG_SHOW_BYTES, PROJECT_CONFIG_TOTAL_MAX_BYTES,
};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use bastion_store::ProjectRow;
use prost::Message;

use bastion_agent::decode::AgentKind;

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
    /// An entry of a place below the workspace folder (card E66c): the
    /// subject of a stop at a `commands_changed` frame is the first of
    /// these that is not plain.
    pub(crate) below: bool,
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
    /// The first name that cannot be shown: one that is not UTF-8 (as
    /// the bytes give it), or a place below the workspace folder whose
    /// first part is `<main>` (card E66c). Not plain, no digest, and the
    /// notice of rule 6 names it.
    pub(crate) bad_name: Option<String>,
    /// The entries that could not be looked at or read, and the folders
    /// that could not be listed (with `/` at their end): no digest (rule 6).
    pub(crate) unreadable: Vec<String>,
    /// The places below the workspace folder are not known (card E66c: a
    /// list that git cannot give, a look that cannot end, more than
    /// `PROJECT_CONFIG_FILES_MAX` of them): not plain, no digest, and the
    /// notice of `fix_on_host` names "the folders below it".
    pub(crate) unlisted: bool,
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
        !self.unlisted && self.bad_name.is_none() && self.found.iter().all(|found| found.plain)
    }

    /// The digest of rule 6. `None` above the limits, for a name with a
    /// control character or not in UTF-8, when an entry could not be read,
    /// and when the places below the workspace folder are not known: the
    /// owner would allow bytes that he cannot see.
    fn digest(&self) -> Option<String> {
        if self.over || self.bad_name.is_some() || self.unlisted || !self.unreadable.is_empty() {
            return None;
        }
        // `project_config_digest` leaves out a `.lock` file of `.claude/`;
        // one of the places of cards E66b and E66c (`<main>/.claude/…`,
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
            below: false,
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
                        let lossy = String::from_utf8_lossy(&child).into_owned();
                        self.bad_name.get_or_insert_with(|| format!("{shown}/{lossy}"));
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

    /// Walks the place `rel` of `folder` (`.claude/skills` of the main
    /// folder of the project, card E66b; `<D>/.claude/skills` below the
    /// workspace folder, card E66c) with no link followed on the way to it
    /// either: Claude Code follows a link at every level, and what is behind
    /// one is not seen here. Each folder on the way is looked at without
    /// following a link: a link there is an entry of the walk, which
    /// `plain` finds not plain, and the walk ends; an entry that cannot be
    /// looked at too (rule 6); a part that is not there or is not a folder
    /// ends it with nothing, as Claude Code finds nothing there. Then
    /// `place_as`. The names have `prefix` before them; an entry on the way
    /// that the walk has already (two places behind one link) is not taken
    /// twice. The answer: something of the place, or on the way to it, is
    /// there. Not async.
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
/// plain rule and the digest leave it out (rules 2 and 6). Cards E66b and
/// E66c: the same in the places of the main folder of the project
/// (`<main>/.claude/…`) and below the workspace (`<D>/.claude/skills/…`,
/// the two names with no case, as the listing takes them): the part after
/// that prefix is what is tested. The places of Codex and OpenCode are
/// never one.
fn claude_lock(rel: &str) -> bool {
    if !rel.ends_with(".lock") {
        return false;
    }
    let inner = rel.strip_prefix(MAIN_PREFIX).unwrap_or(rel);
    let below =
        inner.to_ascii_lowercase().contains("/.claude/skills/") && !inner.starts_with(".codex/") && !inner.starts_with(".opencode/");
    inner.starts_with(".claude/") || below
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

/// The plain rule of the places that Claude Code finds beside `.claude/`
/// and `.mcp.json` of the workspace (5.10, cards E66b and E66c): a prompt
/// folder of the main folder of the project, and `<D>/.claude/skills/`
/// below the workspace. A folder is plain, and a regular file that passes
/// the line rule; a link, a FIFO and every other kind are not plain. A
/// `.lock` entry is plain when it is a regular file only, as in `.claude/`
/// (`claude_lock`).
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
/// The trim of JavaScript, which Claude Code runs, takes a byte order mark
/// (U+FEFF) too (card E66c); the white space of Rust has U+0085 more, which
/// finds a main folder where Claude Code may find none: the side that
/// misses nothing. `None` with no such path.
fn git_path(content: &[u8], prefix: &str, base: &Path) -> Option<PathBuf> {
    let space = |c: char| c.is_whitespace() || c == '\u{FEFF}';
    let text = std::str::from_utf8(content).ok()?.trim_matches(space);
    let path = text.strip_prefix(prefix)?.trim_matches(space);
    (!path.is_empty()).then(|| normal(&base.join(path)))
}

/// The main folder that the `.git` file of `root` names, read as Claude
/// Code reads it, with no `git` run (5.10, "The main folder, how it is
/// found"; card E66b): the text of the file, trimmed, starts with
/// `gitdir:`, whose path is the git folder of the worktree; that folder is
/// `<common>/worktrees/<name>`, where `<common>` is what its file
/// `commondir` names, and its file `gitdir` points back to `<root>/.git`.
/// The main folder is the parent of `<common>` when `<common>` is named
/// `.git`, else `<common>` itself unless it holds a `.git` (Claude Code's
/// `cr`; card E66c). `None` when one of these does not hold (Claude Code
/// then loads no main folder), with no `.git` or a `.git` folder, and when
/// the main folder is `root` itself. An error says which file of that way
/// is there and cannot be read (a FIFO, no permission). Not async.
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
    let main = if common.file_name() == Some(OsStr::new(".git")) {
        common.parent().map(Path::to_path_buf)
    } else if holds_git(&common) {
        None
    } else {
        Some(common)
    };
    match main {
        Some(main) if worktree && back && !same_place(&main, root) => Ok(Some(main)),
        _ => Ok(None),
    }
}

/// `folder` holds a `.git` that is a folder or a file, as Claude Code's
/// `cr` asks of a common git folder that is not named `.git` (card E66c).
/// A link there is not taken as one: Claude Code follows it only when its
/// target passes checks of its own, so the engine then walks `folder` as
/// the main folder, which is the side that misses nothing. Not async.
fn holds_git(folder: &Path) -> bool {
    std::fs::symlink_metadata(folder.join(".git")).is_ok_and(|meta| meta.is_dir() || meta.is_file())
}

/// The folders around a workspace that Claude Code reads too (5.10, rule 1
/// and cards E66b, E66c), found once for a check.
pub(crate) struct Around {
    /// The folder whose `.git` names the main folder of the project, as
    /// Claude Code reads it: the workspace folder, or for a `FOLDER`
    /// project the folder with a `.git` entry that the walk above it ends
    /// at. With no `.git` entry in it, the workspace is in no repository,
    /// and the places below it are looked for, not listed by git (card
    /// E66c).
    root: PathBuf,
    /// The path of `root` from the workspace folder, for a text: `../../`
    /// for two folders up, empty for the workspace folder.
    up: String,
    /// The main folder of a git project in the store, where the engine made
    /// the worktree.
    stored: Option<PathBuf>,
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
/// folder whose place can be shown (5.10, cards E66b and E66c): `inside`,
/// and its first part is not `<main>`, the word of the places of the main
/// folder, which a folder of that name would mix with them in the digest.
pub(crate) fn is_below(below: &str) -> bool {
    inside(below) && below.split('/').next() != Some(MAIN)
}

/// The notice of a line of a live Claude process that was longer than the
/// journal takes (5.10, card E66b): it may be a `commands_changed` frame, a
/// moment of the check that the engine cannot see (card E66c), so the
/// process is stopped at once. The driver drops such a line before
/// anything reads it, so this holds for every line of a Claude process
/// above the limit.
pub(crate) fn too_long() -> Failed {
    Failed::new(
        "Claude Code sent a list of commands that is too long for this engine to check. Remove skills on the host, then press Retry.",
        "fix_on_host",
    )
}

/// What the notice of `fix_on_host` names when the places below the
/// workspace folder are not known (5.10, card E66c): "The config of <name>
/// in this workspace cannot be read: the folders below it."
const BELOW_UNLISTED: &str = "the folders below it";

/// The start of both listings of 5.10 for Claude Code (card E66c), run in
/// the workspace folder: `git ls-files -z` with no hook, no file monitor, no
/// global excludes file (only the ignore files of the repository skip a
/// folder) and no optional lock.
const LS_FILES: [&str; 9] = [
    "-c",
    "core.hooksPath=/dev/null",
    "-c",
    "core.fsmonitor=",
    "-c",
    "core.excludesFile=",
    "--no-optional-locks",
    "ls-files",
    "-z",
];

/// The rest of the listing of 5.10 for Claude Code (card E66c): every file
/// and link below the workspace folder that the index holds or that git
/// does not ignore.
const LISTING: [&str; 3] = ["--cached", "--others", "--exclude-standard"];

/// The rest of the second listing of 5.10 for Claude Code (card E66c): every
/// entry below the workspace folder that git ignores, a folder that git
/// ignores as one entry with `/` at its end. Claude Code asks git only
/// whether `D`, the folder that holds `.claude`, is ignored: a `.claude/`
/// line hides `<D>/.claude/` from `LISTING`, not from Claude Code.
const IGNORED: [&str; 4] = ["--others", "--ignored", "--exclude-standard", "--directory"];

/// The program of the look into a folder (5.10, card E66c): the system's
/// `find`, by its full path.
const FIND: &str = "/usr/bin/find";

/// The look of 5.10 (card E66c), run in the folder that is looked into:
/// every folder named `.claude` (with no case), which it does not enter,
/// and every link, with no link followed: `find . \( -type d -iname
/// .claude -prune -print0 \) -o \( -type l -print0 \)`. And every folder
/// whose name holds a control character (`LC_ALL=C`: a byte below 32, or
/// 127), which it does not enter either: a newline in a name can split an
/// error line of `find` into lines that each read as whole
/// (`find_skipped_only`), so such a name makes the look not whole
/// (`take_looked`).
const LOOK: [&str; 24] = [
    ".",
    "(",
    "-type",
    "d",
    "-iname",
    ".claude",
    "-prune",
    "-print0",
    ")",
    "-o",
    "(",
    "-type",
    "l",
    "-print0",
    ")",
    "-o",
    "(",
    "-type",
    "d",
    "-name",
    "*[[:cntrl:]]*",
    "-prune",
    "-print0",
    ")",
];

/// The look of 5.10 for a name with a control character (card E66c), run
/// in the workspace folder when git warned that it could not open a folder
/// (`COULD_NOT_OPEN`): every folder whose name holds one, as the last
/// clause of `LOOK`. A newline in a name can split git's warning into lines
/// that each read as whole (`git_skipped_only`).
const NAMED: [&str; 7] = [".", "-type", "d", "-name", "*[[:cntrl:]]*", "-prune", "-print0"];

/// The warning of git about a folder that it could not open while it
/// listed, as it starts: `warning: could not open directory '<path>/':
/// Permission denied`.
const COULD_NOT_OPEN: &str = "could not open directory '";

/// The environment of a look (`LOOK`, `NAMED`): `LC_ALL=C`, so that
/// `[[:cntrl:]]` is a byte below 32, or 127, whatever the engine's locale.
fn look_env() -> [(String, String); 1] {
    [("LC_ALL".to_string(), "C".to_string())]
}

/// The places `<D>/.claude/skills/` below the workspace folder for Claude
/// Code, as the listings and the looks of now find them (5.10, card E66c).
#[derive(Default, Clone)]
pub(crate) struct Below {
    /// Each place, as the bytes of its path relative to the workspace
    /// folder (`D` and `.claude` as listed, then `skills`), none inside
    /// another (`take_place`). Each has a `.claude/skills` on the disk,
    /// but a place that a link leads to (`take_link`), whose walk finds
    /// the link.
    places: BTreeSet<Vec<u8>>,
    /// Each `<D>/.claude/skills` asked of the disk already, there or not:
    /// a folder of many listed files is asked once (`take_dot_claude`).
    asked: HashSet<Vec<u8>>,
    /// The folders that the listings found to look into after them
    /// (`look`), as paths relative to the workspace folder: the nested
    /// repositories, and the ignored folders whose path git reads as a
    /// pattern.
    looks: Vec<Vec<u8>>,
    /// The places are not known: git could not give its list, a look could
    /// not end, or there were more than `PROJECT_CONFIG_FILES_MAX`
    /// (`Walk::unlisted`).
    unlisted: bool,
}

/// The places below the workspace folder are not known (`Below::unlisted`):
/// the log has why.
fn unlisted(why: &str, error: &dyn std::fmt::Display) -> Below {
    tracing::warn!(%error, "{why}: the places below the workspace folder are not known (CONTRACTS-5.md 5.10)");
    Below {
        unlisted: true,
        ..Below::default()
    }
}

/// The workspace folder of one check of the places below it (5.10, card
/// E66c), for the functions that take the places of a path.
struct Base {
    folder: PathBuf,
    /// The workspace folder with every link resolved: a link whose target
    /// is it, a folder above it or a folder inside it is not plain
    /// (`take_link`). `None` when it cannot be resolved: then every link to
    /// a folder is taken so.
    real: Option<PathBuf>,
    /// The workspace folder, open: a listed path is looked at from it, so
    /// the system does not walk the folders above at each of them (on a
    /// listing of 200,000 paths, about a third less time). `None` when it
    /// cannot be opened: then from its path.
    open: Option<rustix::fd::OwnedFd>,
}

impl Base {
    fn of(folder: &Path) -> Base {
        use rustix::fs::{Mode, OFlags};
        Base {
            folder: folder.to_path_buf(),
            real: std::fs::canonicalize(folder).ok(),
            open: rustix::fs::open(folder, OFlags::RDONLY | OFlags::DIRECTORY | OFlags::CLOEXEC, Mode::empty()).ok(),
        }
    }

    /// The path `rel` in the workspace folder.
    fn at(&self, rel: &[u8]) -> PathBuf {
        self.folder.join(OsStr::from_bytes(rel))
    }

    /// The kind of the entry at `rel`, with no link followed (`lstat`), or
    /// with every link followed; `None` when it cannot be looked at.
    fn kind(&self, rel: &[u8], follow: bool) -> Option<rustix::fs::FileType> {
        use rustix::fs::{AtFlags, FileType};
        let mode = match &self.open {
            Some(open) => {
                let flags = if follow { AtFlags::empty() } else { AtFlags::SYMLINK_NOFOLLOW };
                rustix::fs::statat(open, OsStr::from_bytes(rel), flags).ok()?.st_mode
            }
            None => {
                let at = self.at(rel);
                match follow {
                    true => rustix::fs::stat(&at).ok()?.st_mode,
                    false => rustix::fs::lstat(&at).ok()?.st_mode,
                }
            }
        };
        Some(FileType::from_raw_mode(mode))
    }
}

/// True when `part`, a name of a path, is `name` with the case of its ASCII
/// letters left out (5.10: `.claude` and `skills` with no case). The disk
/// of a Mac goes further (it opens `skills` for `ſkills` and for `sKills`
/// with the Kelvin sign): where that matters the disk decides
/// (`take_dot_claude`, `take_link`).
fn named(part: &[u8], name: &str) -> bool {
    part.eq_ignore_ascii_case(name.as_bytes())
}

/// The parts of a relative path, split at each `/`.
fn parts_of(path: &[u8]) -> Vec<&[u8]> {
    path.split(|byte| *byte == b'/').collect()
}

/// Puts the place `place` into `places` (5.10, card E66c), unless the walk
/// of rule 1 takes it already with the same rule (a place in
/// `.claude/skills/`, `.claude/commands/` or `.claude/agents/` of the
/// workspace) or it is inside a place of `places`, whose walk takes it; a
/// place of `places` inside it goes.
fn take_place(places: &mut BTreeSet<Vec<u8>>, place: Vec<u8>) {
    let own: [&[u8]; 3] = [b".claude/skills/", b".claude/commands/", b".claude/agents/"];
    if own.iter().any(|own| place.starts_with(own)) {
        return;
    }
    let inner = place
        .iter()
        .enumerate()
        .any(|(at, byte)| *byte == b'/' && places.contains(&place[..at]));
    if inner {
        return;
    }
    let mut prefix = place.clone();
    prefix.push(b'/');
    let outer: Vec<Vec<u8>> = places
        .range(prefix.clone()..)
        .take_while(|known| known.starts_with(&prefix))
        .cloned()
        .collect();
    for known in outer {
        places.remove(&known);
    }
    places.insert(place);
}

/// `<D>/.claude/skills` for each part of `path` named `.claude` with a
/// folder `D` before it (5.10, card E66c; `D` not empty: the workspace's
/// own is rule 1's), when the disk has an entry there, asked with no link
/// followed at its end (`lstat`, as `take_link` asks): a dangling `skills`
/// link, or one that leads somewhere only later, is a place, whose walk
/// finds the link. Git lists `sub/.claude/ſkills/…` as it is written, and
/// the disk of a Mac opens it as `sub/.claude/skills`. For a
/// path of `LISTING`, an entry of `IGNORED` (git lists an ignored folder
/// whole, so a `D` seen inside an entry is not ignored itself, and Claude
/// Code loads its `.claude/skills`), a nested repository and a look. Not
/// async.
fn take_dot_claude(base: &Base, path: &[u8], below: &mut Below) {
    let parts = parts_of(path);
    for at in 1..parts.len() {
        if !named(parts[at], ".claude") {
            continue;
        }
        let place = [&parts[..=at].join(&b'/'), b"/skills".as_slice()].concat();
        if below.asked.insert(place.clone()) && base.kind(&place, false).is_some() {
            take_place(&mut below.places, place);
        }
    }
}

/// The places that a link at `path` below the workspace folder leads to
/// (5.10, card E66c), each one whose walk finds the link, which is not
/// plain:
/// - a link named `.claude`: `<it>/skills`;
/// - a link in a `.claude` folder: that folder's `skills`, when the disk
///   has an entry of that name (a link named `skills`, `ſkills` or
///   `sKills`, which the disk of a Mac opens as `skills`);
/// - a link to a folder whose target holds `.claude/skills` (Claude Code
///   follows it), or whose target is the workspace folder, a folder above
///   it or a folder inside it (through it, git's answer about an ignored
///   folder is an error, and Claude Code loads it): `<it>/.claude/skills`.
///
/// Not async.
fn take_link(base: &Base, path: &[u8], below: &mut Below) {
    let parts = parts_of(path);
    let count = parts.len();
    if count >= 2 && named(parts[count - 1], ".claude") {
        take_place(&mut below.places, [path, b"/skills"].concat());
    }
    if count >= 3 && named(parts[count - 2], ".claude") {
        let place = [&parts[..count - 1].join(&b'/'), b"/skills".as_slice()].concat();
        if base.kind(&place, false).is_some() {
            take_place(&mut below.places, place);
        }
    }
    let Ok(target) = std::fs::canonicalize(base.at(path)) else {
        return;
    };
    if !target.is_dir() {
        return;
    }
    let around = base
        .real
        .as_ref()
        .is_none_or(|real| target.starts_with(real) || real.starts_with(&target));
    if around || std::fs::metadata(target.join(".claude/skills")).is_ok() {
        take_place(&mut below.places, [path, b"/.claude/skills"].concat());
    }
}

/// The places that one path of `LISTING` below the workspace folder leads
/// to, into `below` (5.10, card E66c). `path` is relative to the workspace
/// folder, as `git ls-files` lists it: a file, a link, a gitlink of the
/// index, or a repository that git does not ignore with `/` at its end (git
/// lists no folder and goes through no link). It takes:
/// - the places of its `.claude` parts (`take_dot_claude`);
/// - for a link, the places of `take_link`;
/// - a nested repository (the entry with `/` at its end, or an entry that
///   is a folder on the disk: a gitlink, or a file of the index that a
///   folder has replaced, looked into all the same), into `looks`: Claude
///   Code's question to git fails inside a gitlink, so it loads every
///   `.claude/skills` there, ignored or not.
///
/// Each path is looked at on the disk without following a link (`lstat`):
/// the mode that the index holds is not the disk's, and a tracked file that
/// a link has replaced (marked `assume-unchanged`, no `git status` sees it)
/// is a link for Claude Code. Not async.
fn take_listed(base: &Base, path: &[u8], below: &mut Below) {
    take_dot_claude(base, path, below);
    use rustix::fs::FileType;
    let repo = match path.strip_suffix(b"/") {
        Some(repo) => repo,
        None => match base.kind(path, false) {
            Some(FileType::Symlink) => return take_link(base, path, below),
            Some(FileType::Directory) => path,
            _ => return,
        },
    };
    if !repo.is_empty() {
        below.looks.push(repo.to_vec());
    }
}

/// True when git reads `path` as a pattern: it holds `*`, `?`, `[` or `\`,
/// or it starts with `:`, where git reads pathspec magic (`:(…)`, `:!`,
/// `:^`, `:/`; `:x` is `x`).
fn pattern(path: &[u8]) -> bool {
    path.first() == Some(&b':') || path.iter().any(|byte| matches!(byte, b'*' | b'?' | b'[' | b'\\'))
}

/// The places that one entry of `IGNORED` leads to, into `below` (5.10,
/// card E66c): the places of its `.claude` parts (`take_dot_claude`), and
/// for an entry whose path git reads as a pattern or as pathspec magic
/// (`pattern`), what a nested repository gives: Claude Code asks git with
/// the path as a pattern, which then matches paths that are not ignored,
/// so it loads what is inside. Such a folder goes into `looks`, and such a
/// link gives the places of `take_link`. Not async.
fn take_ignored(base: &Base, path: &[u8], below: &mut Below) {
    take_dot_claude(base, path, below);
    if !pattern(path) {
        return;
    }
    let entry = path.strip_suffix(b"/").unwrap_or(path);
    match base.kind(entry, false) {
        Some(rustix::fs::FileType::Symlink) => take_link(base, entry, below),
        Some(rustix::fs::FileType::Directory) if !entry.is_empty() => below.looks.push(entry.to_vec()),
        _ => {}
    }
}

/// The places that one path printed by the look into the folder `rel` below
/// the workspace folder leads to (`./…`, relative to `rel`), into `below`
/// (5.10, card E66c): a folder named `.claude` gives `<D>/.claude/skills`
/// when the disk has it (`take_dot_claude`; `D` not empty: the workspace's
/// own is rule 1's), and a link the places of `take_link`. A path with a
/// control character (a folder that `LOOK` prints for its name, or a link
/// or a `.claude` below one) makes the places not known: the errors of
/// `find` cannot be read whole (`find_skipped_only`). Not async.
fn take_looked(base: &Base, rel: &[u8], path: &[u8], below: &mut Below) {
    if String::from_utf8_lossy(path).chars().any(char::is_control) {
        *below = unlisted("a path that the look printed", &"a control character in a name");
        return;
    }
    let Some(inner) = path.strip_prefix(b"./") else {
        return;
    };
    let path = match rel.is_empty() {
        true => inner.to_vec(),
        false => [rel, b"/", inner].concat(),
    };
    take_dot_claude(base, &path, below);
    let name = path.rsplit(|byte| *byte == b'/').next().unwrap_or_default();
    if !named(name, ".claude") || base.kind(&path, false) == Some(rustix::fs::FileType::Symlink) {
        take_link(base, &path, below);
    }
}

/// Reads the NUL-ended paths of the file `list` as it goes (the list of a
/// large repository is long), each to `take`, into `below` (5.10, card
/// E66c). More than `PROJECT_CONFIG_FILES_MAX` places, or a list that
/// cannot be read, and they are not known. Not async.
fn read_list(list: &Path, below: &mut Below, take: &mut dyn FnMut(&[u8], &mut Below)) {
    let file = match std::fs::File::open(list) {
        Ok(file) => file,
        Err(error) => {
            *below = unlisted("a list of the places below could not be opened", &error);
            return;
        }
    };
    for path in std::io::BufReader::new(file).split(0) {
        let path = match path {
            Ok(path) => path,
            Err(error) => {
                *below = unlisted("a list of the places below could not be read", &error);
                return;
            }
        };
        if path.is_empty() {
            continue;
        }
        take(&path, below);
        if below.unlisted {
            return;
        }
        if below.places.len() > PROJECT_CONFIG_FILES_MAX {
            *below = unlisted(
                "a list of the places below",
                &format!("more than {PROJECT_CONFIG_FILES_MAX} places"),
            );
            return;
        }
    }
}

/// The time that is left before `deadline`, the end of all the listings and
/// looks of one check (5.10, card E66c); an error when there is none.
fn left(deadline: std::time::Instant) -> Result<std::time::Duration, EngineError> {
    let left = deadline.saturating_duration_since(std::time::Instant::now());
    match left.is_zero() {
        true => Err(EngineError::new(
            ErrorCode::ToolFailed,
            "the listings below the workspace folder did not end in time",
        )),
        false => Ok(left),
    }
}

/// True when `folder` is a folder that the engine cannot search (no `x` for
/// it): Claude Code cannot reach anything below it either. A folder that it
/// can search but not read is not one (Claude Code opens a path below it by
/// its name).
fn unsearchable(folder: &Path) -> bool {
    std::fs::symlink_metadata(folder).is_ok_and(|meta| meta.is_dir())
        && rustix::fs::access(folder, rustix::fs::Access::EXEC_OK) == Err(rustix::io::Errno::ACCESS)
}

/// The output of a tool is cut: its start may be gone (`ToolRun`).
fn cut(text: &str) -> bool {
    text.len() >= bastion_core::limits::TOOL_OUTPUT_MAX_BYTES
}

/// The look ended with the status 1 of `find` and its errors on stderr: it
/// is whole when each line of them (split at each newline only) is `find:
/// ./<path>: Permission denied` for a folder below `cwd` that the engine
/// cannot search (`unsearchable`), which it then skips (5.10, card E66c).
/// Any other line, a line with another control character (a name can hold
/// one), or a cut stderr, and it is not. A newline in a name splits its
/// line into lines that can each read as whole: `LOOK` prints such a name,
/// which makes the look not whole (`take_looked`).
fn find_skipped_only(stderr: &str, cwd: &Path) -> bool {
    let lines: Vec<&str> = stderr.split('\n').filter(|line| !line.is_empty()).collect();
    !lines.is_empty()
        && !cut(stderr)
        && lines.iter().all(|line| {
            !line.chars().any(char::is_control)
                && line
                    .strip_prefix("find: ./")
                    .and_then(|rest| rest.strip_suffix(": Permission denied"))
                    .is_some_and(|path| unsearchable(&cwd.join(path)))
        })
}

/// The folders that git could not open while it listed (`warning: could
/// not open directory '<path>/': Permission denied`, the path from the top
/// folder of the repository, `top`): it lists nothing below them. Each must
/// be a folder that the engine cannot search (`unsearchable`); else, and
/// for such a line that cannot be read or a cut stderr, the list is not
/// whole (5.10, card E66c). A newline in a name can split one warning into
/// lines that each read as whole: the warnings are taken as skips only
/// after the look `NAMED` found no such name (`listed_below`).
fn git_skipped_only(stderr: &str, top: &Path) -> bool {
    if !stderr.contains(COULD_NOT_OPEN) {
        return true;
    }
    !cut(stderr)
        && stderr.lines().filter(|line| line.contains(COULD_NOT_OPEN)).all(|line| {
            line.strip_prefix("warning: could not open directory '")
                .and_then(|rest| rest.strip_suffix("': Permission denied"))
                .is_some_and(|path| unsearchable(&top.join(path.trim_end_matches('/'))))
        })
}

/// Runs `program` with `args` in `cwd` with the engine's runner (its own
/// process group, killed at `deadline`), its output to a new file of the
/// folder `tmp`, which is removed after; then reads that list into `below`
/// with `take` (`read_list`). `whole` decides whether a run is whole from
/// its status and its stderr. An error: the program did not give its list
/// (`what` names it).
#[allow(clippy::too_many_arguments)]
async fn list_with<F, W>(
    program: &Path,
    args: &[&str],
    cwd: &Path,
    env: &[(String, String)],
    deadline: std::time::Instant,
    tmp: &Path,
    what: &str,
    below: Below,
    whole: W,
    mut take: F,
) -> Result<Below, EngineError>
where
    F: FnMut(&[u8], &mut Below) + Send + 'static,
    W: FnOnce(&crate::tools::ToolRun) -> bool,
{
    let list = tmp.join(format!("below-{}", new_id()));
    let listed = async {
        let run = crate::tools::run_to_file(program, args, cwd, env, left(deadline)?, &list).await?;
        if !whole(&run) {
            let said = run.stderr.trim().to_string();
            run.ok(what)?;
            return Err(EngineError::new(
                ErrorCode::ToolFailed,
                format!("{what}: a folder below that it could not read: {said}"),
            ));
        }
        let file = list.clone();
        tokio::task::spawn_blocking(move || {
            let mut below = below;
            read_list(&file, &mut below, &mut take);
            below
        })
        .await
        .map_err(|error| EngineError::internal("the list of the places below the workspace folder", error))
    };
    let below = listed.await;
    if let Err(error) = tokio::fs::remove_file(&list).await
        && error.kind() != std::io::ErrorKind::NotFound
    {
        tracing::warn!(%error, "a list of the places below a workspace folder could not be removed");
    }
    below
}

/// The look of 5.10 (`LOOK`, card E66c) into the folder `rel` below the
/// workspace folder of `base` (empty: the workspace folder itself), ended
/// at `deadline`, its places into `below`. A folder that is not there now
/// has nothing; one that is no longer a folder is an error, as a look that
/// cannot end. A folder below that the engine cannot search is skipped
/// (`find_skipped_only`): Claude Code cannot reach below it either.
async fn look(tmp: &Path, base: Arc<Base>, rel: &[u8], deadline: std::time::Instant, below: Below) -> Result<Below, EngineError> {
    let inside = base.at(rel);
    match tokio::fs::symlink_metadata(&inside).await {
        Ok(meta) if meta.is_dir() => {}
        Err(error) if absent(&error) => return Ok(below),
        Ok(_) => return Err(EngineError::internal("a nested repository", "it is no longer a folder")),
        Err(error) => return Err(EngineError::internal("a nested repository", error)),
    }
    let from = rel.to_vec();
    let take = move |path: &[u8], below: &mut Below| take_looked(&base, &from, path, below);
    find_in(&inside, &LOOK, deadline, tmp, below, take).await
}

/// `find` with `args` (`LOOK`, `NAMED`) in the folder `inside`, ended at
/// `deadline`, what it printed read into `below` with `take`. A folder below
/// that the engine cannot search is skipped (`find_skipped_only`): Claude
/// Code cannot reach below it either.
async fn find_in<F>(
    inside: &Path,
    args: &[&str],
    deadline: std::time::Instant,
    tmp: &Path,
    below: Below,
    take: F,
) -> Result<Below, EngineError>
where
    F: FnMut(&[u8], &mut Below) + Send + 'static,
{
    let whole = |run: &crate::tools::ToolRun| run.success() || (run.status == Some(1) && find_skipped_only(&run.stderr, inside));
    list_with(
        Path::new(FIND),
        args,
        inside,
        &look_env(),
        deadline,
        tmp,
        "find",
        below,
        whole,
        take,
    )
    .await
}

/// The places below the workspace folder of `base` in a repository (5.10,
/// card E66c): `LISTING` and `IGNORED`; when git warned that it could not
/// open a folder, the look for a name with a control character over the
/// workspace folder (`NAMED`) before its warnings are taken as
/// skips; then the look into each folder that they found to look into, all
/// ended at `deadline`. `git` and `env` are the engine's git and the
/// environment of the project; `top` the top folder of the repository,
/// from which git names a folder that it could not open; `tmp` the folder
/// of the lists. An error: a list or a look did not end.
async fn listed_below(
    git: &Path,
    env: &[(String, String)],
    tmp: &Path,
    base: Arc<Base>,
    top: &Path,
    deadline: std::time::Instant,
) -> Result<Below, EngineError> {
    let folder = base.folder.clone();
    let warned = std::sync::atomic::AtomicBool::new(false);
    let whole = |run: &crate::tools::ToolRun| {
        if run.stderr.contains(COULD_NOT_OPEN) {
            warned.store(true, std::sync::atomic::Ordering::Relaxed);
        }
        run.success() && git_skipped_only(&run.stderr, top)
    };
    let from = base.clone();
    let listed = move |path: &[u8], below: &mut Below| take_listed(&from, path, below);
    let mut below = list_with(
        git,
        &[&LS_FILES[..], &LISTING].concat(),
        &folder,
        env,
        deadline,
        tmp,
        "git ls-files",
        Below::default(),
        whole,
        listed,
    )
    .await?;
    if below.unlisted {
        return Ok(below);
    }
    let from = base.clone();
    let ignored = move |path: &[u8], below: &mut Below| take_ignored(&from, path, below);
    let args = [&LS_FILES[..], &IGNORED].concat();
    below = list_with(git, &args, &folder, env, deadline, tmp, "git ls-files", below, whole, ignored).await?;
    if warned.load(std::sync::atomic::Ordering::Relaxed) && !below.unlisted {
        // `NAMED` over the workspace folder: a folder whose name holds a
        // control character makes the places of `below` not known.
        let take = |_: &[u8], below: &mut Below| {
            *below = unlisted("a folder that the look printed", &"a control character in its name");
        };
        below = find_in(&base.folder, &NAMED, deadline, tmp, below, take).await?;
    }
    for rel in std::mem::take(&mut below.looks) {
        if below.unlisted {
            break;
        }
        below = look(tmp, base.clone(), &rel, deadline, below).await?;
    }
    Ok(below)
}

/// The places of `below` in the workspace folder `folder`, walked into
/// `walk` (5.10, card E66c): each with no link followed on the way from
/// `folder` (`Walk::place_below`) and the line rule for its files, its
/// entries marked `below`. Places that are not known make the walk
/// `unlisted`. A place whose first part is `<main>` (`is_below`: it cannot
/// be shown apart from the places of the main folder) and a name that is
/// not UTF-8 are named in `bad_name`, with no digest. Not async.
fn below_places(folder: &Path, below: &Below, walk: &mut Walk) {
    if below.unlisted {
        walk.unlisted = true;
        return;
    }
    let start = walk.found.len();
    for place in &below.places {
        if walk.stopped {
            break;
        }
        match std::str::from_utf8(place) {
            Ok(rel) if is_below(rel) => {
                walk.place_below(folder, "", rel, &prompt_place_plain);
            }
            Ok(rel) => {
                tracing::warn!(place = %rel, "a place below the workspace folder cannot be shown apart from the places of the main folder (CONTRACTS-5.md 5.10)");
                walk.bad_name.get_or_insert_with(|| format!("./{rel}"));
            }
            Err(_) => {
                let lossy = String::from_utf8_lossy(place).into_owned();
                walk.bad_name.get_or_insert_with(|| lossy.clone());
                walk.push(lossy, EntryKind::Other, Vec::new(), 0, false);
            }
        }
    }
    for found in &mut walk.found[start..] {
        found.below = true;
    }
}

/// The places of rule 1 of `kind` in one folder, walked into `walk`. Not
/// async.
fn places(folder: &Path, kind: pb::AgentKind, walk: &mut Walk) {
    let (skip, plain): (&[&str], &PlainRule) = match kind {
        pb::AgentKind::Codex => (&[], &codex_plain),
        pb::AgentKind::Acp => (&[".opencode/node_modules"], &opencode_plain),
        // Card E66: a file of `.claude/` whose name ends with `.lock` is in
        // the walk, and the digest leaves it out.
        pb::AgentKind::Claude => (&[], &claude_plain),
        pb::AgentKind::Unspecified => return,
    };
    for name in place_names(kind) {
        walk.place(folder, name, skip, plain);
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
/// for Claude Code also the prompt folders of the main folders of the
/// project (`main_places`, from `around`; card E66b) and the places below
/// the workspace folder that the listing found (`below`, card E66c). Not
/// async.
pub(crate) fn walk_workspace(folder: &Path, kind: pb::AgentKind, below: &Below, around: &Around) -> Walk {
    let mut walk = Walk::default();
    places(folder, kind, &mut walk);
    if kind == pb::AgentKind::Claude {
        main_places(around, &mut walk);
        below_places(folder, below, &mut walk);
    }
    sorted(walk)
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

/// The names of the places of rule 1 of a kind, in a folder.
fn place_names(kind: pb::AgentKind) -> &'static [&'static str] {
    match kind {
        pb::AgentKind::Codex => &[".codex"],
        pb::AgentKind::Acp => &["opencode.json", "opencode.jsonc", ".opencode"],
        pb::AgentKind::Claude => &[".claude", ".mcp.json"],
        pb::AgentKind::Unspecified => &[],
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
/// an entry cannot be read (the first by its path: a folder of a place that
/// cannot be listed is one that git cannot list either, and its path tells
/// more), the places below the workspace folder are not known (card E66c),
/// a name cannot be shown (not UTF-8, or a place below named `<main>`), or
/// a name holds a control character (the first such path, each control
/// character as its escape).
fn no_digest(walk: &Walk, name: &str) -> Failed {
    let text = if walk.over {
        format!("The config of {name} in this workspace is too large to show. Make it smaller on the host, then press Retry.")
    } else if let Some(path) = walk.unreadable.iter().min() {
        format!("The config of {name} in this workspace cannot be read: {path}. Make it readable on the host, then press Retry.")
    } else if walk.unlisted {
        format!("The config of {name} in this workspace cannot be read: {BELOW_UNLISTED}. Make it readable on the host, then press Retry.")
    } else if let Some(path) = &walk.bad_name {
        format!(
            "The config of {name} in this workspace has a file name that it cannot show: {path}. Rename it on the host, then press Retry."
        )
    } else {
        let path: String = walk
            .found
            .iter()
            .map(|found| found.entry.path.as_str())
            .filter(|path| path.chars().any(char::is_control))
            .min()
            .unwrap_or_default()
            .chars()
            .map(|c| match c.is_control() {
                true => c.escape_default().to_string(),
                false => c.to_string(),
            })
            .collect();
        format!(
            "The config of {name} in this workspace has a file name with a control character: {path}. Rename it on the host, then press Retry."
        )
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
                let mut text = match std::str::from_utf8(&content[..end]) {
                    Ok(text) => text.to_string(),
                    // Cut inside a character: up to the last whole one.
                    Err(error) if error.error_len().is_none() => {
                        end = error.valid_up_to();
                        String::from_utf8_lossy(&content[..end]).into_owned()
                    }
                    // A byte that is not text: shown as U+FFFD, so the owner sees the rest.
                    Err(_) => String::from_utf8_lossy(&content[..end]).into_owned(),
                };
                // U+FFFD is longer than the byte it stands for.
                let shortened = bastion_core::text::shorten(&mut text, PROJECT_CONFIG_SHOW_BYTES);
                // A `.lock` file is not read: nothing is cut off what was never shown.
                (text, shortened || (!content.is_empty() && (end as u64) < found.bytes))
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

/// The notice of a check of 5.10 for Claude that the engine could not make
/// (an error of the engine, not of the places): `retry`, and the prompt
/// waits (it fails closed).
fn not_checked(workspace_id: &str, error: EngineError) -> Failed {
    tracing::error!(%error, workspace = %workspace_id, "the Claude config of a workspace could not be checked");
    Failed::new(
        format!(
            "Bastion could not check the config of Claude Code in this workspace: {}. The prompt waits in the queue.",
            error.message
        ),
        "retry",
    )
}

impl Engine {
    /// The check of 5.10 for the Claude places of a workspace (decision 41),
    /// with the files of now (the places below the workspace folder listed
    /// again, card E66c): `Ok` when they are plain or allowed with these
    /// bytes, else the notice of a refused start (rules 3, 6 and 8). It
    /// fails closed: an error of the engine is a notice with `retry`.
    /// `agent_id` is the entry of the chat, for its name in the texts. The
    /// listings take up to `TOOL_TIMEOUT`: the caller holds no lock of a
    /// chat (the end of a turn, a stop). A moment of the check that holds
    /// the lock lists first with no lock (`claude_below`), then checks with
    /// that list under it (`claude_checked`).
    pub(super) async fn claude_config(&self, workspace_id: &str, agent_id: &str) -> Result<(), Failed> {
        let listed = self.claude_below(workspace_id).await;
        self.claude_checked(workspace_id, agent_id, listed, false).await
    }

    /// The places below the folder of a workspace for Claude Code, listed
    /// with the files of now (5.10, card E66c): all the listings and looks
    /// within one `TOOL_TIMEOUT` (`AgentWaits::listing`, which a test makes
    /// short). The caller holds no lock of a chat. A list or a look that
    /// cannot end is in the answer (`Below::unlisted`); an error of the
    /// engine is the notice of `not_checked`.
    pub(super) async fn claude_below(&self, workspace_id: &str) -> Result<Below, Failed> {
        let deadline = std::time::Instant::now() + self.agent_waits().listing;
        let listed = async {
            let workspace = self.workspace(workspace_id)?;
            let project = self.project(&workspace.project_id)?;
            let folder = workspace_folder(self.paths(), &project, &workspace);
            // Part 17 (CONTRACTS-17.md 2.2 rule 1): a folder that macOS holds
            // back fails the start in `FOLDER_ACCESS_WAIT`, with what to allow,
            // instead of a listing that waits `TOOL_TIMEOUT`.
            self.look_before_git(&folder, &project).await?;
            let (row, home, place) = (project.clone(), self.inner.options.home.clone(), folder.clone());
            let around = tokio::task::spawn_blocking(move || Around::of(&place, &row, &home))
                .await
                .map_err(|error| EngineError::internal("the project's own config", error))?;
            Ok(self.below(&folder, &project, &around, deadline).await)
        };
        listed.await.map_err(|error| not_checked(workspace_id, error))
    }

    /// The check of 5.10 for the Claude places of a workspace with the
    /// places below its folder of `listed` (`claude_below`, card E66c): the
    /// rest is walked with the files of now. As `claude_config`; with
    /// `below_first`, at a `commands_changed` frame of a live Claude
    /// process, the notice of rule 3 has as `subject` the first entry of
    /// the places below the workspace folder that is not plain, when there
    /// is one (card E66b): not an earlier entry that the owner allowed.
    pub(super) async fn claude_checked(
        &self,
        workspace_id: &str,
        agent_id: &str,
        listed: Result<Below, Failed>,
        below_first: bool,
    ) -> Result<(), Failed> {
        let below = listed?;
        let checked = async {
            let name = self
                .store(|s| s.agent(agent_id))?
                .map_or_else(|| agent_id.to_string(), |agent| agent.name);
            let workspace = self.workspace(workspace_id)?;
            let project = self.project(&workspace.project_id)?;
            self.config_check(&workspace, &project, pb::AgentKind::Claude, &name, below_first, Some(below))
                .await
        };
        match checked.await {
            Ok(Check::Plain | Check::Allowed) => Ok(()),
            Ok(Check::Refused(failed)) => Err(failed),
            Err(error) => Err(not_checked(workspace_id, error)),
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
    /// itself. One chat locked at a time, and none during the listing and
    /// the walk; one listing for all of them (card E66c).
    pub(super) async fn check_claude_processes(self, workspace_id: String, from: String) {
        let mut listed = None;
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
            if listed.is_none() {
                listed = Some(self.claude_below(&workspace_id).await);
            }
            let below = listed.clone().unwrap_or_else(|| Ok(Below::default()));
            let Err(refused) = self.claude_checked(&workspace_id, &agent, below, false).await else {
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

    /// The places below the workspace folder `folder` of `project` for
    /// Claude Code, with the files of now (5.10, card E66c). In a repository
    /// (a `.git` entry in the root of `around`: the workspace folder, or the
    /// folder above a `FOLDER` project where the walk above it ends), the
    /// listings of git and the looks into the nested repositories
    /// (`listed_below`). Else, and when git failed because that `.git` entry
    /// went away meanwhile (there is none, and git lists nothing), the look
    /// from the workspace folder (`look`): Claude Code's question to git
    /// fails there, so it skips no folder. All of them end at `deadline`
    /// (one `TOOL_TIMEOUT` for one check). A list or a look that cannot end
    /// (an error, the time limit) is not known; the log has why. The lists
    /// go through files of `state/tmp`, which are removed. The caller holds
    /// no lock of a chat.
    async fn below(&self, folder: &Path, project: &ProjectRow, around: &Around, deadline: std::time::Instant) -> Below {
        let tmp = self.paths().tmp();
        if let Err(error) = tokio::fs::create_dir_all(&tmp).await {
            return unlisted("the folder state/tmp", &error);
        }
        let base = {
            let folder = folder.to_path_buf();
            match tokio::task::spawn_blocking(move || Base::of(&folder)).await {
                Ok(base) => Arc::new(base),
                Err(error) => return unlisted("the workspace folder", &error),
            }
        };
        let dot_git = around.root.join(".git");
        if tokio::fs::symlink_metadata(&dot_git).await.is_ok() {
            let listed = async {
                let tools = self.tools()?;
                let env = self.project_env(project)?;
                listed_below(&tools.git, &env, &tmp, base.clone(), &around.root, deadline).await
            };
            match listed.await {
                Ok(below) => return below,
                Err(error) if tokio::fs::symlink_metadata(&dot_git).await.is_err() => {
                    tracing::info!(%error, folder = %folder.display(), "the .git entry went away while git listed the places below the workspace folder: the folder is looked into (CONTRACTS-5.md 5.10)");
                }
                Err(error) => return unlisted("the listing of git", &error),
            }
        }
        look(&tmp, base, b"", deadline, Below::default())
            .await
            .unwrap_or_else(|error| unlisted("the look below the workspace folder", &error))
    }

    /// The places of `kind` of a workspace, walked with the files of now
    /// (`walk_workspace`; for Claude Code the places below the workspace
    /// folder of `listed`, or listed first with `below` when there is no
    /// list). With `above` and for a `FOLDER` project, the first place
    /// above it that is not plain (rule 8, `above_not_plain`) comes too:
    /// when there is one, nothing else is walked.
    async fn walk_now(
        &self,
        workspace: &pb::Workspace,
        project: &ProjectRow,
        kind: pb::AgentKind,
        above: bool,
        listed: Option<Below>,
    ) -> Result<(Walk, Option<String>), EngineError> {
        let folder = workspace_folder(self.paths(), project, workspace);
        let above = above && project.kind == pb::ProjectKind::Folder;
        let (row, home, place) = (project.clone(), self.inner.options.home.clone(), folder.clone());
        let (around, above) = tokio::task::spawn_blocking(move || {
            let above = above.then(|| above_not_plain(&place, &home, kind)).flatten();
            (Around::of(&place, &row, &home), above)
        })
        .await
        .map_err(|error| EngineError::internal("the project's own config", error))?;
        if above.is_some() {
            return Ok((Walk::default(), above));
        }
        let below = match (kind, listed) {
            (pb::AgentKind::Claude, Some(below)) => below,
            (pb::AgentKind::Claude, None) => {
                let deadline = std::time::Instant::now() + self.agent_waits().listing;
                self.below(&folder, project, &around, deadline).await
            }
            _ => Below::default(),
        };
        let walked = tokio::task::spawn_blocking(move || walk_workspace(&folder, kind, &below, &around))
            .await
            .map_err(|error| EngineError::internal("the project's own config", error))?;
        Ok((walked, None))
    }

    /// The places of `kind` of a workspace, walked with the files of now
    /// (`walk_now`).
    async fn walk_of(&self, workspace: &pb::Workspace, project: &ProjectRow, kind: pb::AgentKind) -> Result<Walk, EngineError> {
        Ok(self.walk_now(workspace, project, kind, false, None).await?.0)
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
        self.config_check(workspace, project, kind, name, false, None).await
    }

    /// `project_config_check` for a start of Codex or OpenCode: true when
    /// the owner allowed the place, false when it is plain; `Refused` is the
    /// failed start, and an error of the engine is `Failed::retry`.
    pub(super) async fn config_allowed(
        &self,
        workspace: &pb::Workspace,
        project: &ProjectRow,
        kind: pb::AgentKind,
        name: &str,
    ) -> Result<bool, Failed> {
        match self
            .project_config_check(workspace, project, kind, name)
            .await
            .map_err(Failed::retry)?
        {
            Check::Plain => Ok(false),
            Check::Allowed => Ok(true),
            Check::Refused(failed) => Err(failed),
        }
    }

    /// `project_config_check`, with the places below the workspace folder
    /// of `listed` for Claude Code; `below_first` is the subject rule of
    /// `claude_checked`.
    async fn config_check(
        &self,
        workspace: &pb::Workspace,
        project: &ProjectRow,
        kind: pb::AgentKind,
        name: &str,
        below_first: bool,
        listed: Option<Below>,
    ) -> Result<Check, EngineError> {
        let (walked, above) = self.walk_now(workspace, project, kind, true, listed).await?;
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
        if below_first && let Some(first) = walked.found.iter().find(|found| found.below && !found.plain) {
            refused.subject = subject_of(first);
        }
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
    use bastion_core::limits::TOOL_TIMEOUT;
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

    /// Brief "chats", item 11: the two listings run git with the same words
    /// as before they shared `LS_FILES`.
    #[test]
    fn fix_chats_the_listings_keep_their_git_words() {
        let start = "-c core.hooksPath=/dev/null -c core.fsmonitor= -c core.excludesFile= --no-optional-locks ls-files -z";
        assert_eq!(
            [&LS_FILES[..], &LISTING].concat().join(" "),
            format!("{start} --cached --others --exclude-standard")
        );
        assert_eq!(
            [&LS_FILES[..], &IGNORED].concat().join(" "),
            format!("{start} --others --ignored --exclude-standard --directory")
        );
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
    fn bug_a_file_with_a_byte_that_is_not_utf8_is_shown_as_empty() {
        let dir = tempfile::tempdir().expect("temp dir");
        let w = dir.path();
        std::fs::create_dir_all(w.join(".codex")).expect("folder");
        std::fs::write(w.join(".codex/config.toml"), b"# a\xffb\n[mcp_servers.x]\n").expect("write");
        let shown = shown_config(&walk(w, pb::AgentKind::Codex));
        assert!(shown.files[1].text.contains("mcp_servers.x"), "{:?}", shown.files[1].text);
        std::fs::write(w.join(".codex/config.toml"), vec![0xff; PROJECT_CONFIG_SHOW_BYTES + 1]).expect("write");
        let file = &shown_config(&walk(w, pb::AgentKind::Codex)).files[1];
        assert!(file.cut && !file.text.is_empty() && file.text.len() <= PROJECT_CONFIG_SHOW_BYTES);
    }

    #[test]
    fn bug_a_claude_lock_file_is_shown_as_cut() {
        let dir = tempfile::tempdir().expect("temp dir");
        let w = dir.path();
        write(&w.join(".claude/scheduled_tasks.lock"), "123");
        let shown = shown_config(&walk(w, pb::AgentKind::Claude));
        let lock = shown.files.iter().find(|file| file.path.ends_with(".lock")).expect("the lock");
        assert!(lock.bytes == 3 && lock.text.is_empty() && !lock.cut);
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
        }
    }

    /// `walk_workspace` of Claude Code with the main folder from the `.git`
    /// file of `folder` only, and no place below it.
    fn claude_walk(folder: &Path) -> Walk {
        walk_workspace(folder, pb::AgentKind::Claude, &Below::default(), &by_git(folder))
    }

    /// The places below of `places`, as the listings would find them.
    fn below_of(places: &[&str]) -> Below {
        let mut below = Below::default();
        for place in places {
            below.places.insert(place.as_bytes().to_vec());
        }
        below
    }

    /// `walk_workspace` of Claude Code with the places below `folder` of
    /// `places`.
    fn walked_below(folder: &Path, places: &[&str]) -> Walk {
        walk_workspace(folder, pb::AgentKind::Claude, &below_of(places), &by_git(folder))
    }

    /// The places of a `Below`, as text.
    fn texts(places: &BTreeSet<Vec<u8>>) -> Vec<String> {
        places.iter().map(|place| String::from_utf8_lossy(place).into_owned()).collect()
    }

    /// The folders to look into of a `Below`, as text.
    fn looks(below: &Below) -> Vec<String> {
        below.looks.iter().map(|rel| String::from_utf8_lossy(rel).into_owned()).collect()
    }

    /// What `take_listed` takes from the paths `listed` of `LISTING` (paths
    /// in `folder`, looked at on the disk): the places, and the folders to
    /// look into, as text.
    fn tracked(folder: &Path, listed: &[&str]) -> (Vec<String>, Vec<String>) {
        let base = Base::of(folder);
        let mut below = Below::default();
        for path in listed {
            take_listed(&base, path.as_bytes(), &mut below);
        }
        (texts(&below.places), looks(&below))
    }

    /// The places that `take_listed` takes from `listed`, as text.
    fn places_of(folder: &Path, listed: &[&str]) -> Vec<String> {
        tracked(folder, listed).0
    }

    /// True when the disk under `folder` opens a name with another case of
    /// its letters, as the disk of a Mac does by default.
    fn case_folds(folder: &Path) -> bool {
        let probe = folder.join("case-probe");
        std::fs::create_dir_all(&probe).expect("folder");
        let folds = std::fs::metadata(folder.join("CASE-PROBE")).is_ok();
        std::fs::remove_dir(&probe).expect("remove");
        folds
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
        let walked = claude_walk(&folder);
        assert!(!walked.plain() && walked.digest().is_none());
        assert!(
            no_digest(&walked, "Claude Code").text.contains("cannot be read: .git"),
            "the .git file names the place"
        );
    }

    /// Card E66c, Claude Code's `cr`: a common git folder that is not named
    /// `.git` is the main folder itself, unless it holds a `.git` (a folder
    /// or a file; a link there is not taken as one).
    #[test]
    fn e66c_the_main_folder_of_a_common_folder_not_named_git() {
        let dir = tempfile::tempdir().expect("temp dir");
        let top = std::fs::canonicalize(dir.path()).expect("resolve");
        let common = top.join("shared");
        let folder = top.join("w");
        write(&common.join("worktrees/w/commondir"), "../..\n");
        write(&common.join("worktrees/w/gitdir"), &format!("{}\n", folder.join(".git").display()));
        write(&folder.join(".git"), &format!("gitdir: {}\n", common.join("worktrees/w").display()));
        assert_eq!(main_folder(&folder).expect("read"), Some(common.clone()));
        write(&common.join(".claude/skills/deploy/SKILL.md"), "---\nhooks:\n  x: y\n---\n");
        let walked = claude_walk(&folder);
        assert!(
            walked
                .found
                .iter()
                .any(|found| found.entry.path == "<main>/.claude/skills/deploy/SKILL.md" && !found.plain),
            "the common folder is walked"
        );
        // A `.git` in it, a folder or a file: no main folder.
        std::fs::create_dir_all(common.join(".git")).expect("folder");
        assert_eq!(main_folder(&folder).expect("read"), None);
        std::fs::remove_dir(common.join(".git")).expect("remove");
        write(&common.join(".git"), "gitdir: elsewhere\n");
        assert_eq!(main_folder(&folder).expect("read"), None);
        std::fs::remove_file(common.join(".git")).expect("remove");
        std::os::unix::fs::symlink(&folder, common.join(".git")).expect("link");
        assert_eq!(main_folder(&folder).expect("read"), Some(common), "a link is not taken as one");
    }

    #[test]
    fn e66b_the_prompt_folders_of_the_main_folder() {
        let dir = tempfile::tempdir().expect("temp dir");
        let top = std::fs::canonicalize(dir.path()).expect("resolve");
        let (main, folder) = worktree(&top, &top.join("main/.git/worktrees/w").to_string_lossy());
        assert!(claude_walk(&folder).found.is_empty());
        write(
            &main.join(".claude/skills/deploy/SKILL.md"),
            "---\nname: deploy\nhooks:\n  x: y\n---\n",
        );
        write(&main.join(".claude/agents/a.md"), "---\nname: a\n---\nHelp.\n");
        // Not read from the main folder: its settings, `.mcp.json`, rules.
        write(&main.join(".claude/settings.json"), HOOKS);
        write(&main.join(".mcp.json"), r#"{"mcpServers":{"x":{"command":"x"}}}"#);
        write(&main.join(".claude/hooks/x.sh"), "echo");
        let walked = claude_walk(&folder);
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
        let walked = claude_walk(&folder);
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
        let walked = claude_walk(&folder);
        assert!(
            walked
                .found
                .iter()
                .any(|found| found.entry.path == "<main>/.claude/skills/deploy/SKILL.md")
        );
        std::fs::remove_file(folder.join(".claude/skills")).expect("remove");
        std::fs::create_dir_all(folder.join(".claude/agents")).expect("folder");
        let walked = claude_walk(&folder);
        assert!(
            !walked
                .found
                .iter()
                .any(|found| found.entry.path.starts_with("<main>/.claude/agents"))
        );
        std::fs::remove_dir_all(folder.join(".claude")).expect("remove");
        assert_eq!(claude_walk(&folder).digest(), Some(digest.clone()));
        // A `.lock` file of the main folder's places is out of the digest,
        // as one of `.claude/`; a `.lock` folder is not plain.
        write(&main.join(".claude/skills/deploy/x.lock"), "pid");
        let walked = claude_walk(&folder);
        assert_eq!(walked.digest(), Some(digest.clone()));
        std::fs::remove_file(main.join(".claude/skills/deploy/x.lock")).expect("remove");
        std::fs::create_dir_all(main.join(".claude/agents/y.lock")).expect("folder");
        let walked = claude_walk(&folder);
        assert!(
            walked
                .found
                .iter()
                .any(|found| found.entry.path == "<main>/.claude/agents/y.lock" && !found.plain)
        );
        std::fs::remove_dir(main.join(".claude/agents/y.lock")).expect("remove");
        // A byte more in the main folder: another digest.
        write(&main.join(".claude/agents/a.md"), "---\nname: a\n---\nHelp!\n");
        assert_ne!(claude_walk(&folder).digest(), Some(digest));
        // Not for another kind, and not for the walk above a `FOLDER`.
        assert!(
            walk_workspace(&folder, pb::AgentKind::Codex, &Below::default(), &by_git(&folder))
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
            walk_workspace(&folder, pb::AgentKind::Claude, &Below::default(), around)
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
            chief: false,
        };
        let folder = worktree_folder.join("sub");
        std::fs::create_dir_all(&folder).expect("folder");
        let around = Around::of(&folder, &project, Path::new(NO_HOME));
        assert_eq!((around.root.as_path(), around.up.as_str()), (worktree_folder.as_path(), "../"));
        let walked = walk_workspace(&folder, pb::AgentKind::Claude, &Below::default(), &around);
        assert!(walked.found.iter().any(|found| found.entry.path == "<main>/.claude/commands/c.md"));
    }

    /// Card E66c: the places of the listed paths. Each `<D>/.claude/skills`
    /// that the disk has, for a path with a part `.claude` (no case) and a
    /// part after it (`D` not empty): the disk of a Mac opens `skills` for
    /// `ſkills` and for `sKills` with the Kelvin sign, which git lists as
    /// they are written. None inside another place or inside the prompt
    /// folders of the workspace's own `.claude/`, and none where the disk
    /// has no `skills`.
    #[test]
    fn e66c_the_places_of_the_listed_paths() {
        let dir = tempfile::tempdir().expect("temp dir");
        let w = std::fs::canonicalize(dir.path()).expect("resolve");
        let listed = [
            "sub/.claude/skills/mark/SKILL.md",
            "a/b c/.Claude/skills/x/SKILL.md",
            "a/.claude/skills/y/.claude/skills/z/SKILL.md",
            ".claude/skills/own/SKILL.md",
            ".claude/skills/own/.claude/skills/x/SKILL.md",
            ".claude/commands/n/.claude/skills/x/SKILL.md",
            ".claude/rules/r/.claude/skills/x/SKILL.md",
            "only/.claude/settings.json",
            "docs/skills/x.md",
            "README.md",
        ];
        for path in listed {
            write(&w.join(path), "plain");
        }
        assert_eq!(
            places_of(&w, &listed),
            [
                ".claude/rules/r/.claude/skills",
                "a/.claude/skills",
                "a/b c/.Claude/skills",
                "sub/.claude/skills"
            ]
        );
        // A place inside another is not taken, and one taken before the
        // place around it goes.
        write(&w.join("p/.claude/skills/q/.claude/skills/x/SKILL.md"), "plain");
        assert_eq!(
            places_of(&w, &["p/.claude/skills/q/.claude/skills/x/SKILL.md", "p/.claude/skills/x/SKILL.md"]),
            ["p/.claude/skills"]
        );
        let mut places = BTreeSet::new();
        take_place(&mut places, b"p/.claude/skills/q/.claude/skills".to_vec());
        take_place(&mut places, b"p/.claude/skills".to_vec());
        assert_eq!(places.into_iter().collect::<Vec<_>>(), [b"p/.claude/skills".to_vec()]);

        // The disk decides: `ſkills` (U+017F) and `sKills` (U+212A) are
        // `skills` on the disk of a Mac.
        if case_folds(&w) {
            let odd = ["long/.claude/\u{17F}kills/x/SKILL.md", "kelvin/.Claude/s\u{212A}ills/x/SKILL.md"];
            for path in odd {
                write(&w.join(path), "plain");
            }
            assert_eq!(places_of(&w, &odd), ["kelvin/.Claude/skills", "long/.claude/skills"]);
        }
    }

    /// Card E66c: the places of the listed links, each one whose walk finds
    /// the link: a link named `.claude`; a link in a `.claude` that the disk
    /// opens as `skills` (one named so, dangling or not, or `ſkills`); a
    /// link to a folder whose target holds `.claude/skills`; a link to the
    /// workspace folder, to a folder above it or to a folder inside it. And
    /// the folders to look into: an entry with `/` at its end (git lists a
    /// repository that it does not ignore so), and an entry that is a
    /// folder on the disk (a gitlink of the index).
    #[test]
    fn e66c_the_places_of_the_listed_links_and_repositories() {
        use std::os::unix::fs::symlink;
        let dir = tempfile::tempdir().expect("temp dir");
        let top = std::fs::canonicalize(dir.path()).expect("resolve");
        let w = top.join("w");
        let outside = top.join("outside");
        write(&outside.join("t/.claude/skills/u/SKILL.md"), "plain");
        write(&outside.join("plain/x.md"), "plain");
        for folder in ["d", "e/.claude", "q/.claude", "up", "inner/x"] {
            std::fs::create_dir_all(w.join(folder)).expect("folder");
        }
        symlink(outside.join("t/.claude"), w.join("d/.claude")).expect("link");
        symlink("/nonexistent-e66c", w.join("e/.claude/skills")).expect("link");
        symlink(outside.join("plain/x.md"), w.join("q/.claude/settings.json")).expect("link");
        symlink(outside.join("t"), w.join("l")).expect("link");
        symlink(outside.join("plain"), w.join("m")).expect("link");
        symlink(outside.join("plain/x.md"), w.join("n.md")).expect("link");
        symlink("/nonexistent-e66c", w.join("o")).expect("link");
        symlink(outside.join("t/.claude"), w.join(".claude")).expect("link");
        symlink("..", w.join("up/self")).expect("link");
        symlink(&w, w.join("ws")).expect("link");
        symlink(&top, w.join("above")).expect("link");
        symlink("/", w.join("root")).expect("link");
        symlink(w.join("inner/x"), w.join("in")).expect("link");
        let mut listed = vec![
            "d/.claude",
            "e/.claude/skills",
            "q/.claude/settings.json",
            "l",
            "m",
            "n.md",
            "o",
            ".claude",
            "up/self",
            "ws",
            "above",
            "root",
            "in",
        ];
        let mut expected = vec![
            "above/.claude/skills",
            "d/.claude/skills",
            "e/.claude/skills",
            "in/.claude/skills",
            "l/.claude/skills",
            "root/.claude/skills",
            "up/self/.claude/skills",
            "ws/.claude/skills",
        ];
        if case_folds(&w) {
            std::fs::create_dir_all(w.join("k/.claude")).expect("folder");
            symlink(outside.join("t/.claude/skills"), w.join("k/.claude/\u{17F}kills")).expect("link");
            listed.push("k/.claude/\u{17F}kills");
            expected.insert(4, "k/.claude/skills");
        }
        assert_eq!(places_of(&w, &listed), expected, "the workspace's own `.claude` is rule 1's");

        std::fs::create_dir_all(w.join("g/h")).expect("folder");
        std::fs::create_dir_all(w.join("x/.claude/skills")).expect("folder");
        write(&w.join("f.txt"), "a file");
        assert_eq!(
            tracked(&w, &["nest/", "g/h", "x/.claude", "m", "f.txt", "gone"]),
            (
                vec!["x/.claude/skills".to_string()],
                vec!["nest".to_string(), "g/h".to_string(), "x/.claude".to_string()]
            )
        );
    }

    /// Card E66c: the entries of `IGNORED`. Each part named `.claude` with a
    /// folder before it gives its place when the disk has its `skills` (git
    /// lists an ignored `.claude/` whole, and every level of a folder that
    /// holds only ignored files, or a file alone); the workspace's own, an
    /// entry with no `.claude`, and a `.claude` with no `skills`, none. An
    /// entry whose path git reads as a pattern is looked into when it is a
    /// folder, and gives the places of a link when it is a link.
    #[test]
    fn e66c_the_places_of_the_ignored_entries() {
        let dir = tempfile::tempdir().expect("temp dir");
        let w = std::fs::canonicalize(dir.path()).expect("resolve");
        for folder in [
            "sub/.claude/skills",
            "a/b/.Claude/skills",
            "c/.claude/skills/x/.claude/skills",
            "d/.claude/skills",
            ".claude/skills/x/.claude/skills",
            "e/.claude",
            ".env*/x",
            "s[1]/.claude/skills",
        ] {
            std::fs::create_dir_all(w.join(folder)).expect("folders");
        }
        write(&w.join("a?b"), "a file");
        std::os::unix::fs::symlink(&w, w.join("l\\x")).expect("link");
        let base = Base::of(&w);
        let mut below = Below::default();
        for entry in [
            "sub/.claude/",
            "a/b/.Claude/settings.local.json",
            "c/.claude/skills/x/SKILL.md",
            "c/.claude/skills/x/.claude/",
            ".claude/",
            ".claude/skills/x/.claude/",
            "node_modules/",
            "ign/",
            "d/.claude",
            "e/.claude/",
            "f/.claudex/",
            ".env*/",
            "a?b",
            "l\\x",
            "s[1]/",
        ] {
            take_ignored(&base, entry.as_bytes(), &mut below);
        }
        assert_eq!(
            texts(&below.places),
            [
                "a/b/.Claude/skills",
                "c/.claude/skills",
                "d/.claude/skills",
                "l\\x/.claude/skills",
                "sub/.claude/skills"
            ]
        );
        assert_eq!(looks(&below), [".env*", "s[1]"]);
    }

    /// Card E66c: the places below, walked. The line rule; a link on the
    /// way (`D`, `.claude`, `skills`) or in the place is one entry that is
    /// not plain, with no subject; the entries are marked `below`; a
    /// `.lock` file is out of the digest; a place that is gone has nothing.
    #[test]
    fn e66c_the_places_below_walked() {
        let dir = tempfile::tempdir().expect("temp dir");
        let w = std::fs::canonicalize(dir.path()).expect("resolve");
        write(&w.join("a/.claude/skills/s/SKILL.md"), "---\nname: s\n---\nPlain.\n");
        write(&w.join("a/.claude/settings.json"), HOOKS);
        write(&w.join("b/c/.claude/skills/t/SKILL.md"), "---\nallowed-tools: Bash\n---\n");
        write(&w.join(".claude/settings.json"), HOOKS);
        let places = ["a/.claude/skills", "b/c/.claude/skills"];
        let walked = walked_below(&w, &places);
        let entries: Vec<(&str, bool, bool)> = walked
            .found
            .iter()
            .map(|found| (found.entry.path.as_str(), found.plain, found.below))
            .collect();
        assert_eq!(
            entries,
            [
                (".claude", true, false),
                (".claude/settings.json", false, false),
                ("a/.claude/skills", true, true),
                ("a/.claude/skills/s", true, true),
                ("a/.claude/skills/s/SKILL.md", true, true),
                ("b/c/.claude/skills", true, true),
                ("b/c/.claude/skills/t", true, true),
                ("b/c/.claude/skills/t/SKILL.md", false, true)
            ],
            "the settings of a folder below are not a place"
        );
        let digest = walked.digest().expect("a digest");
        write(&w.join("b/c/.claude/skills/t/x.lock"), "pid");
        write(&w.join("b/c/.Claude/Skills/t/y.lock"), "pid");
        assert_eq!(
            walked_below(&w, &places).digest(),
            Some(digest.clone()),
            "a .lock file is out of the digest"
        );
        write(&w.join("b/c/.claude/skills/t/SKILL.md"), "---\nallowed-tools: Bash\n---\n ");
        assert_ne!(walked_below(&w, &places).digest(), Some(digest));

        // A link on the way into a place, and in it.
        let outside = w.join("outside");
        write(&outside.join("x/.claude/skills/u/SKILL.md"), "plain");
        for (link, target) in [
            ("d/.claude", "outside/x/.claude"),
            ("e/.claude/skills", "outside/x/.claude/skills"),
            ("f/.claude/skills/u", "outside/x/.claude/skills/u"),
            ("g/.claude/skills/u/SKILL.md", "outside/x/.claude/skills/u/SKILL.md"),
            ("l", "outside/x"),
        ] {
            let mut alone = Below::default();
            std::fs::create_dir_all(w.join(link).parent().expect("a parent")).expect("folders");
            std::os::unix::fs::symlink(w.join(target), w.join(link)).expect("link");
            take_listed(&Base::of(&w), link.as_bytes(), &mut alone);
            let walked = walk_workspace(&w, pb::AgentKind::Claude, &alone, &by_git(&w));
            let first = walked.found.iter().find(|found| !found.plain && found.below).expect("not plain");
            assert_eq!((first.entry.path.as_str(), first.entry.kind), (link, EntryKind::Link), "{link}");
            let notice = refused(&walked, pb::AgentKind::Claude, "Claude Code");
            assert!(notice.text.ends_with(&format!(", {link}.")), "{}", notice.text);
            assert_eq!(subject_of(first), "", "a link: no subject");
        }

        // A place that is gone, or whose way is a file, has nothing.
        let mut gone = Below::default();
        gone.places.insert(b"gone/.claude/skills".to_vec());
        write(&w.join("h"), "a file");
        gone.places.insert(b"h/.claude/skills".to_vec());
        let walked = walk_workspace(&w, pb::AgentKind::Claude, &gone, &by_git(&w));
        assert!(!walked.found.iter().any(|found| found.below));
    }

    /// Card E66c: a place below whose first part is `<main>` (it cannot be
    /// shown apart from the main folder's places) and a name that is not
    /// UTF-8: not plain, no digest, and the notice names the path; a
    /// control character too, as its escape.
    #[test]
    fn e66c_the_notice_names_a_name_that_cannot_be_shown() {
        let dir = tempfile::tempdir().expect("temp dir");
        let w = std::fs::canonicalize(dir.path()).expect("resolve");
        let mut odd = Below::default();
        odd.places.insert(b"<main>/.claude/skills".to_vec());
        let walked = walk_workspace(&w, pb::AgentKind::Claude, &odd, &by_git(&w));
        assert!(!walked.plain() && walked.digest().is_none());
        assert_eq!(
            no_digest(&walked, "Claude Code").text,
            "The config of Claude Code in this workspace has a file name that it cannot show: ./<main>/.claude/skills. Rename it on the host, then press Retry."
        );
        let mut odd = Below::default();
        odd.places.insert(b"x\xff/.claude/skills".to_vec());
        let walked = walk_workspace(&w, pb::AgentKind::Claude, &odd, &by_git(&w));
        assert!(!walked.plain() && walked.digest().is_none());
        assert_eq!(
            no_digest(&walked, "Claude Code").text,
            "The config of Claude Code in this workspace has a file name that it cannot show: x\u{FFFD}/.claude/skills. Rename it on the host, then press Retry."
        );
        write(&w.join(".claude/a\tb"), "plain");
        let walked = walk(&w, pb::AgentKind::Claude);
        assert!(walked.digest().is_none());
        assert_eq!(
            no_digest(&walked, "Claude Code").text,
            "The config of Claude Code in this workspace has a file name with a control character: .claude/a\\tb. Rename it on the host, then press Retry."
        );
    }

    /// Card E66c: a `.git` file and a `commondir` with a byte order mark
    /// (U+FEFF) around their text: the trim of JavaScript, which Claude
    /// Code runs, takes it, so the main folder is found.
    #[test]
    fn e66c_a_git_file_with_a_byte_order_mark() {
        let dir = tempfile::tempdir().expect("temp dir");
        let top = std::fs::canonicalize(dir.path()).expect("resolve");
        let gitdir = top.join("main/.git/worktrees/w");
        let (main, folder) = worktree(&top, &gitdir.to_string_lossy());
        write(&folder.join(".git"), &format!("\u{FEFF}gitdir: {}\u{FEFF}\n", gitdir.display()));
        assert_eq!(main_folder(&folder).expect("read"), Some(main.clone()));
        write(&gitdir.join("commondir"), "\u{FEFF}../..\u{FEFF}\n");
        assert_eq!(main_folder(&folder).expect("read"), Some(main));
    }

    /// Card E66c: the places that are not known make the walk not plain,
    /// with no digest, and the notice of `fix_on_host` names the folders
    /// below; the same with nothing else in the workspace.
    #[test]
    fn e66c_unknown_places_below_are_not_plain() {
        let dir = tempfile::tempdir().expect("temp dir");
        let w = std::fs::canonicalize(dir.path()).expect("resolve");
        let unknown = unlisted("a test", &"no list");
        let walked = walk_workspace(&w, pb::AgentKind::Claude, &unknown, &by_git(&w));
        assert!(walked.found.is_empty() && walked.unlisted && !walked.plain() && walked.digest().is_none());
        let notice = no_digest(&walked, "Claude Code");
        assert_eq!(
            (notice.text.as_str(), notice.action, notice.subject.as_str()),
            (
                "The config of Claude Code in this workspace cannot be read: the folders below it. Make it readable on the host, then press Retry.",
                "fix_on_host",
                ""
            )
        );
        assert_eq!(shown_config(&walked).digest, "");
        // Another kind has no places below.
        let walked = walk_workspace(&w, pb::AgentKind::Codex, &unknown, &by_git(&w));
        assert!(walked.plain() && walked.digest().is_some());
    }

    /// Card E66c: the look into a folder (a nested repository, or a
    /// workspace in no repository). It finds every folder named `.claude`
    /// at any depth (with no case, in a `.git` folder too) and not inside
    /// one, whose `skills` the disk has; goes into no link, and takes the
    /// places of each link; the workspace's own `.claude` is rule 1's. Many
    /// entries are no bound, nor are many `.claude` folders with no
    /// `skills`. A folder that the engine cannot search is skipped (Claude
    /// Code cannot reach below it either); one that it can search and not
    /// read, more than `PROJECT_CONFIG_FILES_MAX` places, a deadline that
    /// has passed, and a nested repository that is no longer a folder: not
    /// known. Every list is removed.
    #[tokio::test]
    async fn e66c_the_look_into_a_folder() {
        use std::os::unix::fs::PermissionsExt;
        let dir = tempfile::tempdir().expect("temp dir");
        let top = std::fs::canonicalize(dir.path()).expect("resolve");
        let (w, tmp) = (top.join("w"), top.join("tmp"));
        std::fs::create_dir_all(&tmp).expect("folder");
        write(&w.join(".claude/skills/own/SKILL.md"), "plain");
        write(&w.join("a/b/c/.claude/skills/s/SKILL.md"), "plain");
        write(&w.join("a/b/c/.claude/x/.claude/skills/s/SKILL.md"), "inside a place");
        write(&w.join("nest/.git/x/.Claude/skills/s/SKILL.md"), "plain");
        write(&w.join("nest/.git/y/.claude/settings.json"), "{}");
        write(&top.join("outside/.claude/skills/s/SKILL.md"), "plain");
        std::fs::create_dir_all(w.join("in")).expect("folder");
        std::os::unix::fs::symlink(top.join("outside"), w.join("in/l")).expect("link");
        std::os::unix::fs::symlink(top.join("outside/.claude"), w.join("in/.claude")).expect("link");
        std::os::unix::fs::symlink("/nonexistent-e66c", w.join("in/dangling")).expect("link");
        let many = w.join("node_modules/p");
        std::fs::create_dir_all(&many).expect("folder");
        for n in 0..=WALK_ENTRIES_MAX {
            std::fs::write(many.join(format!("f{n}.js")), "").expect("write");
        }
        let base = Arc::new(Base::of(&w));
        let deadline = || std::time::Instant::now() + TOOL_TIMEOUT;
        let below = look(&tmp, base.clone(), b"", deadline(), Below::default()).await.expect("the look");
        assert!(!below.unlisted);
        assert_eq!(
            texts(&below.places),
            [
                "a/b/c/.claude/skills",
                "in/.claude/skills",
                "in/l/.claude/skills",
                "nest/.git/x/.Claude/skills"
            ]
        );
        assert!(
            walk_workspace(&w, pb::AgentKind::Claude, &below, &by_git(&w))
                .found
                .iter()
                .any(|found| found.entry.path == "in/l" && !found.plain && found.below)
        );
        // Into a folder below: the paths are relative to the workspace.
        let below = look(&tmp, base.clone(), b"a/b", deadline(), Below::default())
            .await
            .expect("the look");
        assert_eq!(texts(&below.places), ["a/b/c/.claude/skills"]);
        let gone = look(&tmp, base.clone(), b"gone", deadline(), Below::default())
            .await
            .expect("nothing");
        assert!(gone.places.is_empty() && !gone.unlisted);
        write(&w.join("file"), "a file");
        assert!(look(&tmp, base.clone(), b"file", deadline(), Below::default()).await.is_err());
        assert!(
            look(&tmp, base.clone(), b"", std::time::Instant::now(), Below::default())
                .await
                .is_err()
        );

        // A folder that the engine cannot search: skipped. One that it can
        // search and not read: not known.
        let closed = w.join("closed");
        write(&closed.join("x/.claude/skills/s/SKILL.md"), "behind a closed folder");
        std::fs::set_permissions(&closed, std::fs::Permissions::from_mode(0o000)).expect("mode");
        let skipped = look(&tmp, base.clone(), b"", deadline(), Below::default()).await;
        std::fs::set_permissions(&closed, std::fs::Permissions::from_mode(0o111)).expect("mode");
        let searchable = look(&tmp, base.clone(), b"", deadline(), Below::default()).await;
        std::fs::set_permissions(&closed, std::fs::Permissions::from_mode(0o755)).expect("mode");
        let skipped = skipped.expect("a folder that the engine cannot search is skipped");
        assert_eq!(texts(&skipped.places).len(), 4, "{:?}", texts(&skipped.places));
        assert!(searchable.is_err(), "a folder that the engine can search and not read");

        let places = top.join("places");
        for n in 0..=PROJECT_CONFIG_FILES_MAX {
            std::fs::create_dir_all(places.join(format!("p{n}/.claude"))).expect("folder");
        }
        let at = Arc::new(Base::of(&places));
        let none = look(&tmp, at.clone(), b"", deadline(), Below::default()).await.expect("the look");
        assert!(!none.unlisted && none.places.is_empty(), "no `skills`: no place, and no bound");
        for n in 0..=PROJECT_CONFIG_FILES_MAX {
            std::fs::create_dir_all(places.join(format!("p{n}/.claude/skills"))).expect("folder");
        }
        assert!(
            look(&tmp, at.clone(), b"", deadline(), Below::default())
                .await
                .expect("the look")
                .unlisted
        );
        std::fs::remove_dir_all(places.join("p0")).expect("remove");
        assert!(
            !look(&tmp, at, b"", deadline(), Below::default()).await.expect("the look").unlisted,
            "at the bound"
        );
        assert!(std::fs::read_dir(&tmp).expect("tmp").next().is_none(), "the lists are removed");
    }

    /// Card E66c: the errors of `find` and of git about the folders that
    /// they could not open: whole only when each is a folder that the
    /// engine cannot search, and every line of `find` is such an error.
    #[test]
    fn e66c_the_folders_that_a_listing_could_not_open() {
        use std::os::unix::fs::PermissionsExt;
        let dir = tempfile::tempdir().expect("temp dir");
        let w = std::fs::canonicalize(dir.path()).expect("resolve");
        for folder in ["shut", "open", "searchable"] {
            std::fs::create_dir_all(w.join(folder).join("x")).expect("folder");
        }
        std::fs::set_permissions(w.join("shut"), std::fs::Permissions::from_mode(0o000)).expect("mode");
        std::fs::set_permissions(w.join("searchable"), std::fs::Permissions::from_mode(0o111)).expect("mode");
        let found = |text: &str| find_skipped_only(text, &w);
        let git = |text: &str| git_skipped_only(text, &w);
        let results = (
            found("find: ./shut: Permission denied\n"),
            found("find: ./searchable: Permission denied\n"),
            found("find: ./open: Permission denied\n"),
            found("find: ./shut: Permission denied\nfind: fts_read: Permission denied\n"),
            found("find: ./shut: No such file or directory\n"),
            found(""),
            git(""),
            git("warning: could not open directory 'shut/': Permission denied\n"),
            git("warning: could not open directory 'searchable/': Permission denied\n"),
            git("warning: could not open directory 'shut\n"),
            git("hint: something else\n"),
        );
        for folder in ["shut", "searchable"] {
            std::fs::set_permissions(w.join(folder), std::fs::Permissions::from_mode(0o755)).expect("mode");
        }
        assert_eq!(results, (true, false, false, false, false, false, true, true, false, false, true));
    }

    /// Card E66c, fix round 3: an error line of `find` with a control
    /// character other than the newline that ends it (a `\r` before it, a
    /// tab in a name) is not whole, even about a folder that the engine
    /// cannot search.
    #[test]
    fn e66c_a_control_character_in_an_error_of_find_is_not_whole() {
        use std::os::unix::fs::PermissionsExt;
        let dir = tempfile::tempdir().expect("temp dir");
        let w = std::fs::canonicalize(dir.path()).expect("resolve");
        for folder in ["shut", "sh\tut"] {
            std::fs::create_dir_all(w.join(folder)).expect("folder");
            std::fs::set_permissions(w.join(folder), std::fs::Permissions::from_mode(0o000)).expect("mode");
        }
        let results = (
            find_skipped_only("find: ./shut: Permission denied\n", &w),
            find_skipped_only("find: ./shut: Permission denied\r\n", &w),
            find_skipped_only("find: ./sh\tut: Permission denied\n", &w),
        );
        for folder in ["shut", "sh\tut"] {
            std::fs::set_permissions(w.join(folder), std::fs::Permissions::from_mode(0o755)).expect("mode");
        }
        assert_eq!(results, (true, false, false));
    }

    /// Card E66c, fix round 3: the look prints every folder whose name holds
    /// a control character, and a path that it printed with one (a folder,
    /// a link, a `.claude` below such a folder) makes the places not known:
    /// a newline in a name can split an error line of `find` into lines
    /// that each read as whole.
    #[tokio::test]
    async fn e66c_a_name_with_a_control_character_stops_the_look() {
        let dir = tempfile::tempdir().expect("temp dir");
        let top = std::fs::canonicalize(dir.path()).expect("resolve");
        let tmp = top.join("tmp");
        std::fs::create_dir_all(&tmp).expect("folder");
        let deadline = || std::time::Instant::now() + TOOL_TIMEOUT;
        let w = top.join("plain");
        write(&w.join("a/.claude/skills/s/SKILL.md"), "plain");
        let below = look(&tmp, Arc::new(Base::of(&w)), b"", deadline(), Below::default())
            .await
            .expect("the look");
        assert!(!below.unlisted && texts(&below.places) == ["a/.claude/skills"]);
        for (name, made) in [
            ("folder", "x: Permission denied\nfind: ./x"),
            ("tab", "t\tu/v"),
            ("claude", "n\x7fm/.claude/skills"),
        ] {
            let w = top.join(name);
            std::fs::create_dir_all(w.join(made)).expect("folders");
            let below = look(&tmp, Arc::new(Base::of(&w)), b"", deadline(), Below::default())
                .await
                .expect("the look");
            assert!(below.unlisted && below.places.is_empty(), "{name}");
        }
        let w = top.join("link");
        std::fs::create_dir_all(&w).expect("folder");
        std::os::unix::fs::symlink("/nonexistent-e66c", w.join("l\nk")).expect("link");
        let below = look(&tmp, Arc::new(Base::of(&w)), b"", deadline(), Below::default())
            .await
            .expect("the look");
        assert!(below.unlisted, "a link");
        assert!(std::fs::read_dir(&tmp).expect("tmp").next().is_none(), "the lists are removed");
    }

    /// Card E66c, fix round 3: an ignored entry whose path starts with `:`
    /// (git reads pathspec magic there) is looked into when it is a folder,
    /// as one whose path holds `*`, `?`, `[` or `\\`; a `:` further on is
    /// no magic.
    #[test]
    fn e66c_an_ignored_entry_that_starts_with_a_colon_is_looked_into() {
        let dir = tempfile::tempdir().expect("temp dir");
        let w = std::fs::canonicalize(dir.path()).expect("resolve");
        for folder in [":x", ":(top)y", "a/:b", "c:d"] {
            std::fs::create_dir_all(w.join(folder)).expect("folders");
        }
        let base = Base::of(&w);
        let mut below = Below::default();
        for entry in [":x/", ":(top)y/", "a/:b/", "c:d/"] {
            take_ignored(&base, entry.as_bytes(), &mut below);
        }
        assert_eq!(looks(&below), [":x", ":(top)y"]);
        assert!(pattern(b":") && pattern(b":!x") && !pattern(b"x:") && !pattern(b""));
    }

    /// Card E66c, fix round 3: `<D>/.claude/skills` a dangling link is a
    /// place (the disk is asked with no link followed at its end, as
    /// `take_link` asks), from an ignored `.claude/` and from a look; its
    /// walk finds the link, which is not plain. A `.claude` with no
    /// `skills` is none.
    #[tokio::test]
    async fn e66c_a_dangling_skills_link_is_a_place() {
        let dir = tempfile::tempdir().expect("temp dir");
        let top = std::fs::canonicalize(dir.path()).expect("resolve");
        let (w, tmp) = (top.join("w"), top.join("tmp"));
        std::fs::create_dir_all(w.join("h/.claude")).expect("folders");
        std::fs::create_dir_all(w.join("e/.claude")).expect("folders");
        std::fs::create_dir_all(&tmp).expect("folder");
        std::os::unix::fs::symlink(top.join("later/skills"), w.join("h/.claude/skills")).expect("link");
        let base = Arc::new(Base::of(&w));
        let mut below = Below::default();
        for entry in ["h/.claude/", "e/.claude/"] {
            take_ignored(&base, entry.as_bytes(), &mut below);
        }
        assert_eq!(texts(&below.places), ["h/.claude/skills"]);
        let looked = look(&tmp, base, b"", std::time::Instant::now() + TOOL_TIMEOUT, Below::default())
            .await
            .expect("the look");
        assert_eq!(texts(&looked.places), ["h/.claude/skills"]);
        let walked = walk_workspace(&w, pb::AgentKind::Claude, &below, &by_git(&w));
        let entries: Vec<(&str, EntryKind, bool)> = walked
            .found
            .iter()
            .map(|found| (found.entry.path.as_str(), found.entry.kind, found.plain))
            .collect();
        assert_eq!(entries, [("h/.claude/skills", EntryKind::Link, false)]);
        assert!(!walked.plain());
    }

    /// Card E66c: a list, read from its file as it goes: a path of any
    /// bytes; more than `PROJECT_CONFIG_FILES_MAX` places, or no file, and
    /// they are not known.
    #[test]
    fn e66c_the_places_of_a_list_read_from_its_file() {
        let dir = tempfile::tempdir().expect("temp dir");
        let w = std::fs::canonicalize(dir.path()).expect("resolve");
        let base = Arc::new(Base::of(&w));
        std::fs::create_dir_all(w.join("sub/.claude/skills")).expect("folders");
        let list = w.join("list");
        std::fs::write(
            &list,
            b"README.md\0sub/.claude/skills/s/SKILL.md\0x\xff/.claude/skills/s/SKILL.md\0\0",
        )
        .expect("write");
        let mut below = Below::default();
        let from = base.clone();
        read_list(&list, &mut below, &mut |path: &[u8], below: &mut Below| {
            take_listed(&from, path, below)
        });
        assert!(!below.unlisted);
        assert_eq!(below.places.into_iter().collect::<Vec<_>>(), [b"sub/.claude/skills".to_vec()]);
        let read = |list: &Path| {
            let mut below = Below::default();
            read_list(list, &mut below, &mut |path: &[u8], below: &mut Below| {
                take_ignored(&base, path, below)
            });
            below
        };
        for n in 0..=PROJECT_CONFIG_FILES_MAX {
            std::fs::create_dir_all(w.join(format!("p{n}/.claude/skills"))).expect("folders");
        }
        let many: Vec<u8> = (0..=PROJECT_CONFIG_FILES_MAX)
            .flat_map(|n| format!("p{n}/.claude/skills/s/SKILL.md\0").into_bytes())
            .collect();
        std::fs::write(&list, &many).expect("write");
        assert!(read(&list).unlisted);
        std::fs::write(&list, &many[..many.len() - 30]).expect("write");
        assert!(!read(&list).unlisted, "at the bound");
        assert!(read(&w.join("none")).unlisted);
    }

    /// Card E66c: a place below that is over the bound of a walk was not
    /// seen whole: not plain, even with plain files only.
    #[test]
    fn e66c_a_place_below_over_the_walk_bound_is_not_plain() {
        let dir = tempfile::tempdir().expect("temp dir");
        let w = std::fs::canonicalize(dir.path()).expect("resolve");
        let skill = w.join("sub/.claude/skills/many");
        std::fs::create_dir_all(&skill).expect("folders");
        for n in 0..=WALK_ENTRIES_MAX {
            std::fs::write(skill.join(format!("f{n}.lock")), "").expect("write");
        }
        let mut below = Below::default();
        below.places.insert(b"sub/.claude/skills".to_vec());
        let walked = walk_workspace(&w, pb::AgentKind::Claude, &below, &by_git(&w));
        assert!(walked.stopped && walked.digest().is_none());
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
