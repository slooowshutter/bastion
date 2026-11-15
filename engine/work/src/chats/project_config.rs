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

use std::ffi::OsStr;
use std::io::Read;
use std::os::unix::ffi::OsStrExt;
use std::path::{Path, PathBuf};

use pitwall_agent::acp::wire::opencode_config_plain;
use pitwall_agent::codex::side::{codex_config_plain, codex_server_lines};
use pitwall_core::EngineError;
use pitwall_core::limits::{
    FILE_READ_MAX_BYTES, PROJECT_CONFIG_FILE_MAX_BYTES, PROJECT_CONFIG_FILES_MAX, PROJECT_CONFIG_SHOW_BYTES, PROJECT_CONFIG_TOTAL_MAX_BYTES,
};
use pitwall_protocol::not_built;
use pitwall_protocol::pb;
use pitwall_protocol::pb::ErrorCode;
use pitwall_store::ProjectRow;
use prost::Message;

use pitwall_agent::decode::AgentKind;

use super::Failed;
use crate::config_digest::{ConfigEntry, EntryKind, project_config_digest};
use crate::engine::{Engine, failed, workspace_folder};

/// The most paths that the notice of a refused start names (rule 3).
const NAMED_MAX: usize = 10;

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
    /// is no digest (rule 6).
    pub(crate) over: bool,
    /// More entries than that: the walk stopped, so it saw less than all.
    pub(crate) stopped: bool,
    /// A name that is not UTF-8: no digest, as for a control character.
    pub(crate) bad_name: bool,
    /// The bytes of the files so far.
    total: u64,
}

impl Walk {
    fn plain(&self) -> bool {
        self.found.iter().all(|found| found.plain)
    }

    /// The digest of rule 6. `None` above the limits and for a name with a
    /// control character or not in UTF-8.
    fn digest(&self) -> Option<String> {
        if self.over || self.bad_name {
            return None;
        }
        let entries: Vec<ConfigEntry> = self.found.iter().map(|found| found.entry.clone()).collect();
        project_config_digest(&entries)
    }

    /// Takes one entry at `place` (named `rel`): its kind without following
    /// a link, and the bytes of a file or the target of a link. `plain` is
    /// the rule of the kind for it. Not async.
    fn take(&mut self, place: &Path, rel: String, plain: &PlainRule) -> Option<EntryKind> {
        if self.found.len() > PROJECT_CONFIG_FILES_MAX {
            self.over = true;
            self.stopped = true;
            return None;
        }
        let meta = match std::fs::symlink_metadata(place) {
            Ok(meta) => meta,
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => return None,
            // There and not readable: not plain (rule 2).
            Err(_) => {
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
        let (content, bytes, readable) = match kind {
            EntryKind::Link => match std::fs::read_link(place) {
                Ok(target) => {
                    let target = target.as_os_str().as_bytes().to_vec();
                    let bytes = target.len() as u64;
                    (target, bytes, true)
                }
                Err(_) => (Vec::new(), 0, false),
            },
            EntryKind::File => self.read(place, &meta),
            _ => (Vec::new(), 0, true),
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
        self.found.push(Found {
            entry: ConfigEntry { path, kind, content },
            bytes,
            plain,
        });
    }

    /// The bytes of a regular file, opened with no link followed and no
    /// wait (`files::open_checked`), at most what a rule or the digest
    /// needs: always one byte more than `PROJECT_CONFIG_FILE_MAX_BYTES`,
    /// and while a digest can still be made, one byte more than what is
    /// left of `PROJECT_CONFIG_TOTAL_MAX_BYTES`. The answer: the bytes, the
    /// size of the open file, and whether it could be read.
    fn read(&self, place: &Path, meta: &std::fs::Metadata) -> (Vec<u8>, u64, bool) {
        let Ok(file) = crate::files::open_checked(place, meta) else {
            return (Vec::new(), 0, false);
        };
        let size = file.metadata().map(|meta| meta.len()).unwrap_or(0);
        let left = PROJECT_CONFIG_TOTAL_MAX_BYTES.saturating_sub(self.total) + 1;
        let cap = (PROJECT_CONFIG_FILE_MAX_BYTES + 1).max(if self.over { 0 } else { left });
        let mut content = Vec::new();
        match file.take(cap).read_to_end(&mut content) {
            Ok(_) => (content, size, true),
            Err(_) => (Vec::new(), size, false),
        }
    }

    /// Walks the place `name` of `folder` (a file or a folder with all that
    /// is below it, never through a link), with the names relative to
    /// `folder`. A folder named in `skip` is taken as one entry and not
    /// walked (rule 6: `.opencode/node_modules`). Not async.
    fn place(&mut self, folder: &Path, name: &str, skip: &[&str], plain: &PlainRule) {
        let mut stack = vec![name.to_string()];
        while let Some(rel) = stack.pop() {
            let place = folder.join(&rel);
            if self.take(&place, rel.clone(), plain) != Some(EntryKind::Dir) || skip.contains(&rel.as_str()) {
                if self.stopped {
                    return;
                }
                continue;
            }
            let Ok(entries) = std::fs::read_dir(&place) else { continue };
            let mut names: Vec<Vec<u8>> = entries.flatten().map(|entry| entry.file_name().as_bytes().to_vec()).collect();
            names.sort();
            for child in names.into_iter().rev() {
                match std::str::from_utf8(&child) {
                    Ok(child) => stack.push(format!("{rel}/{child}")),
                    Err(_) => {
                        self.bad_name = true;
                        let lossy = String::from_utf8_lossy(&child).into_owned();
                        self.take(
                            &place.join(OsStr::from_bytes(&child)),
                            format!("{rel}/{lossy}"),
                            &|_: &str, _: EntryKind, _: &[u8], _: u64| false,
                        );
                    }
                }
            }
        }
    }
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

/// Card E66: the places of Claude Code in `folder` (5.10 rule 1:
/// `.claude/` and `.mcp.json`), walked into `walk` as `Walk::place` walks
/// one, with the plain rule of each entry (rule 2: the settings files with
/// the keys of the safe list, `CLAUDE.md` and `rules/`, the prompt folders
/// whose files pass the line rule, an `.mcp.json` with no server; a file of
/// `.claude/` whose name ends with `.lock` is in the walk, and the digest
/// leaves it out).
fn claude_places(folder: &Path, walk: &mut Walk) {
    let _ = (folder, walk);
    not_built("E66")
}

/// The places of rule 1 of `kind` in one folder, walked. Not async.
pub(crate) fn walk(folder: &Path, kind: pb::AgentKind) -> Walk {
    let mut walk = Walk::default();
    match kind {
        pb::AgentKind::Codex => walk.place(folder, ".codex", &[], &codex_plain),
        pb::AgentKind::Acp => {
            for name in ["opencode.json", "opencode.jsonc", ".opencode"] {
                walk.place(folder, name, &[".opencode/node_modules"], &opencode_plain);
            }
        }
        pb::AgentKind::Claude => claude_places(folder, &mut walk),
        pb::AgentKind::Unspecified => {}
    }
    // In the order of the digest: the first entry that is not plain is the
    // first by the bytes of its path.
    walk.found.sort_by(|a, b| a.entry.path.cmp(&b.entry.path));
    walk
}

/// The folders above a project of kind `FOLDER` whose places the agent
/// reads too (rule 1): each folder above `folder` up to the first one with
/// a `.git` entry, that one too; none when `folder` has its own `.git`
/// entry, or when no folder above has one. Not async.
fn folders_above(folder: &Path) -> Vec<PathBuf> {
    let has_git = |folder: &Path| std::fs::symlink_metadata(folder.join(".git")).is_ok();
    if has_git(folder) {
        return Vec::new();
    }
    let mut above = Vec::new();
    let mut here = folder.parent();
    while let Some(dir) = here {
        above.push(dir.to_path_buf());
        if has_git(dir) {
            return above;
        }
        here = dir.parent();
    }
    Vec::new()
}

/// The first place above a `FOLDER` project that is not plain (rule 8),
/// as a path relative to the folder of the project (`../../.codex`).
/// Not async.
fn above_not_plain(folder: &Path, kind: pb::AgentKind) -> Option<String> {
    for (depth, above) in folders_above(folder).iter().enumerate() {
        let walked = walk(above, kind);
        if let Some(first) = walked.found.iter().find(|found| !found.plain) {
            let place = first.entry.path.split('/').next().unwrap_or_default();
            return Some(format!("{}{place}", "../".repeat(depth + 1)));
        }
        if walked.stopped {
            return Some(format!("{}{}", "../".repeat(depth + 1), place_names(kind).join(", ")));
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
/// or a name holds a control character (or is not UTF-8).
fn no_digest(walk: &Walk, name: &str) -> Failed {
    let text = match walk.over {
        true => format!("The config of {name} in this workspace is too large to show. Make it smaller on the host, then press Retry."),
        false => format!(
            "The config of {name} in this workspace has a file name with a control character. Rename it on the host, then press Retry."
        ),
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
    /// CONTRACTS-5.md 5.10, for Claude: at the end of every turn of every
    /// chat of a workspace (`from` is that chat), each live Claude process
    /// of the workspace whose start passed the check (`Run::config_checked`,
    /// which card E66 sets at the Claude start) is checked again. A place
    /// that is not plain and not allowed with its bytes of now stops it at
    /// its turn boundary (an idle one now, with the reason `stopped`; one in
    /// a turn at the end of that turn), with the notice of a refused start;
    /// the prompt that waits stays `ACCEPTED`. One chat locked at a time.
    pub(super) async fn check_claude_processes(self, workspace_id: String, from: String) {
        for chat in self.all_chats().into_iter().filter(|chat| chat.workspace_id == workspace_id) {
            let agent = {
                let st = chat.state.lock().await;
                let live = st.process.is_some() && st.run.as_ref().is_some_and(|run| run.config_checked && !run.config_refused);
                if st.decoder.kind() != AgentKind::Claude || !live {
                    continue;
                }
                st.row.agent.clone()
            };
            let checked = async {
                let workspace = self.workspace(&workspace_id)?;
                let project = self.project(&workspace.project_id)?;
                let name = self.store(|s| s.agent(&agent))?.map(|agent| agent.name).unwrap_or_default();
                self.project_config_check(&workspace, &project, pb::AgentKind::Claude, &name).await
            };
            let refused = match checked.await {
                Ok(Check::Refused(failed)) => failed,
                Ok(_) => continue,
                Err(error) => {
                    tracing::warn!(%error, chat = %chat.chat_id, from = %from, "the Claude config of a workspace could not be checked at the end of a turn");
                    continue;
                }
            };
            let mut st = chat.state.lock().await;
            let Some(run) = st.run.as_mut().filter(|run| !run.config_refused) else {
                continue;
            };
            run.config_refused = true;
            self.notice_with(
                &chat,
                &mut st,
                pb::NoticeLevel::Error,
                &refused.text,
                refused.action,
                &refused.subject,
            );
            if st.turn.is_none() {
                self.begin_stop(&chat, &mut st, "stopped");
            }
            self.publish_chat(&mut st);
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
        let (walked, above) = tokio::task::spawn_blocking(move || {
            let above = above.then(|| above_not_plain(&folder, kind)).flatten();
            (walk(&folder, kind), above)
        })
        .await
        .map_err(|error| EngineError::internal("the project's own config", error))?;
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
        let folder = workspace_folder(self.paths(), &project, &workspace);
        let walked = tokio::task::spawn_blocking(move || walk(&folder, kind))
            .await
            .map_err(|error| EngineError::internal("the project's own config", error))?;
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
        let folder = workspace_folder(self.paths(), &project, &workspace);
        tokio::task::spawn_blocking(move || shown_config(&walk(&folder, kind)))
            .await
            .map_err(|error| EngineError::internal("the project's own config", error))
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
        let folder = workspace_folder(self.paths(), &project, &workspace);
        let now = tokio::task::spawn_blocking(move || walk(&folder, kind).digest())
            .await
            .map_err(|error| EngineError::internal("the project's own config", error))?;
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
    fn e59_a_place_above_a_folder_project() {
        let dir = tempfile::tempdir().expect("temp dir");
        let top = dir.path();
        std::fs::create_dir_all(top.join(".git")).expect("a repository above");
        let project = top.join("a/b");
        std::fs::create_dir_all(&project).expect("folders");
        assert_eq!(above_not_plain(&project, pb::AgentKind::Codex), None);
        write(&top.join(".codex/hooks.json"), "{}");
        assert_eq!(above_not_plain(&project, pb::AgentKind::Codex).as_deref(), Some("../../.codex"));
        // With its own `.git` the project reads no folder above it.
        std::fs::create_dir_all(project.join(".git")).expect("its own");
        assert_eq!(above_not_plain(&project, pb::AgentKind::Codex), None);
    }
}
