//! Card E807a. The files of the chats of a workspace on the source of a
//! move: their entries of `chats.pack` (CONTRACTS-8.md 7.4, 8.1, 8.3, 8.4,
//! 8.5).
//!
//! Only the disk, and not async: the package (card E806b) calls it on a
//! blocking thread, and the preview (card E806a) for `new_session_chats`.
//! The rules of the folders of an agent are those of `chats/accounts.rs`
//! (`config_folder`, `encoded_folder`, `codex_folder`, `find_codex_session`):
//! use them, never a second copy.

use std::fs::FileType;
use std::io;
use std::path::{Path, PathBuf};

use pitwall_core::{EngineError, Paths};
use pitwall_store::ChatRow;

use crate::chats::accounts::{codex_folder, config_folder, encoded_folder, find_codex_session, is_uuid};
use crate::move_pack::PackEntry;

/// What `chats.pack` carries of the chats of one workspace.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct ChatsOut {
    /// The entries, in the order of `chats` and, for one chat, journal
    /// first, then the files of its agent.
    pub entries: Vec<PackEntry>,
    /// The chats whose agent session does not travel (8.5): an OpenCode
    /// chat, a chat with no valid session ID, or a Claude or Codex chat whose
    /// session file is not found. Their next prompt on the target starts a
    /// new session. In the order of `chats`.
    pub new_session_chats: Vec<String>,
}

/// True when the session ID of a chat of `agent` may be part of a path
/// (8.3 rule 2, 8.4): for `claude`, 36 characters, each a hex digit or `-`;
/// for `codex`, a UUID in the form 8-4-4-4-12 (`chats::accounts::is_uuid`,
/// CONTRACTS-5.md 13.2 step 1). False for an empty ID and for any other
/// agent. The target checks `rows.json` with the same function (7.8 step 2).
pub fn session_id_ok(agent: &str, native_session_id: &str) -> bool {
    match agent {
        "claude" => native_session_id.len() == 36 && native_session_id.bytes().all(|byte| byte.is_ascii_hexdigit() || byte == b'-'),
        "codex" => is_uuid(native_session_id),
        _ => false,
    }
}

/// The entries of `chats.pack` for `chats`, the chats of the workspace whose
/// worktree is `worktree` (its real path is used: on macOS `/tmp` is
/// `/private/tmp`). `home` is the home folder of the engine (the account
/// folders are under it), `paths` the root (the journals are under it).
///
/// For each chat:
/// - every segment of its journal, `state/chats/<chat_id>/<segment>`, as
///   `journal/<chat_id>/<segment>` (8.1);
/// - `claude`, with `session_id_ok`: in the account folder of the chat
///   (alias `a`: `<home>/.claude`, `<x>`: `<home>/.claude-<x>`), in
///   `projects/<encoded real worktree>/`: the transcript
///   `<native_session_id>.jsonl`, the folder `<native_session_id>/` beside
///   it when it exists, and the folder `memory/` of that projects folder
///   when it exists, as `claude/<chat_id>/<the same names>` (8.3 rule 2);
/// - `codex`, with `session_id_ok`: the session file of CONTRACTS-5.md 13.2
///   step 2 under the `CODEX_HOME` of the account, found by its name, as
///   `codex/<chat_id>/<yyyy>/<mm>/<dd>/<file name>` (8.4);
/// - any other agent (OpenCode, 8.5): the journal only.
///
/// A chat whose agent files do not travel is listed in
/// `new_session_chats`. A link anywhere among the agent files is left out
/// (`chats.pack` holds no link, 7.5); the pack writer leaves it out with a
/// log line too. A chat with no journal folder is an error
/// (`INTERNAL`): the store and the disk disagree.
pub fn chats_out(paths: &Paths, home: &Path, worktree: &Path, chats: &[ChatRow]) -> Result<ChatsOut, EngineError> {
    let mut out = ChatsOut::default();
    // Made once, and only for a Claude chat: an OpenCode chat needs no worktree.
    let mut encoded: Option<String> = None;
    for chat in chats {
        out.entries.extend(journal_entries(paths, &chat.chat_id)?);
        let agent_entries = if !session_id_ok(&chat.agent, &chat.native_session_id) {
            Vec::new()
        } else if chat.agent == "claude" {
            let encoded = match &encoded {
                Some(encoded) => encoded,
                None => encoded.insert(encoded_folder(&real_path(worktree)?)),
            };
            claude_entries(home, encoded, chat)?
        } else {
            codex_entries(home, chat)?
        };
        if agent_entries.is_empty() {
            out.new_session_chats.push(chat.chat_id.clone());
        }
        out.entries.extend(agent_entries);
    }
    Ok(out)
}

/// The real path of the worktree: Claude names its folder after it (8.3
/// rule 1), and on macOS `/tmp` is `/private/tmp`.
fn real_path(worktree: &Path) -> Result<PathBuf, EngineError> {
    std::fs::canonicalize(worktree)
        .map_err(|error| EngineError::internal(&format!("the real path of the worktree {}", worktree.display()), error))
}

/// True when `path` is there and `wanted` holds for its kind, with no link
/// followed. A link is left out with a log line: `chats.pack` holds none
/// (7.5).
fn kept(path: &Path, wanted: fn(&FileType) -> bool) -> Result<bool, EngineError> {
    match std::fs::symlink_metadata(path) {
        Ok(meta) if meta.file_type().is_symlink() => {
            tracing::info!(path = %path.display(), "a link is left out of chats.pack: it stays in the old copy");
            Ok(false)
        }
        Ok(meta) => Ok(wanted(&meta.file_type())),
        Err(error) if matches!(error.kind(), io::ErrorKind::NotFound | io::ErrorKind::NotADirectory) => Ok(false),
        Err(error) => Err(EngineError::internal(&format!("look at {}", path.display()), error)),
    }
}

/// Every segment of the journal of `chat_id`, in the order of their names,
/// as `journal/<chat_id>/<segment>` (8.1).
fn journal_entries(paths: &Paths, chat_id: &str) -> Result<Vec<PackEntry>, EngineError> {
    let dir = paths.chat(chat_id);
    if !kept(&dir, FileType::is_dir)? {
        return Err(EngineError::internal(
            &format!("the journal of the chat {chat_id}"),
            format!("{} is no folder: the store and the disk disagree", dir.display()),
        ));
    }
    let failed = |error: io::Error| EngineError::internal(&format!("read the journal folder {}", dir.display()), error);
    let mut segments = Vec::new();
    for entry in std::fs::read_dir(&dir).map_err(failed)? {
        let entry = entry.map_err(failed)?;
        let Some(name) = entry.file_name().to_str().filter(|name| name.ends_with(".seg")).map(str::to_string) else {
            continue;
        };
        let kind = entry.file_type().map_err(failed)?;
        if kind.is_symlink() {
            tracing::info!(path = %entry.path().display(), "a link is left out of chats.pack: it stays in the old copy");
        } else if kind.is_file() {
            segments.push(name);
        }
    }
    segments.sort();
    Ok(segments
        .into_iter()
        .map(|name| PackEntry {
            path: format!("journal/{chat_id}/{name}"),
            from: dir.join(&name),
        })
        .collect())
}

/// 8.3 rule 2, for a chat with a valid session ID: the transcript, then the
/// side folder and `memory/` when they are there. Nothing when the
/// transcript is not a regular file: without it the agent has no session to
/// resume, so nothing of it travels.
fn claude_entries(home: &Path, encoded: &str, chat: &ChatRow) -> Result<Vec<PackEntry>, EngineError> {
    let projects = config_folder(home, &chat.account).join("projects").join(encoded);
    let session = chat.native_session_id.as_str();
    let transcript = format!("{session}.jsonl");
    if !kept(&projects.join(&transcript), FileType::is_file)? {
        return Ok(Vec::new());
    }
    let mut names = vec![transcript.as_str()];
    for folder in [session, "memory"] {
        if kept(&projects.join(folder), FileType::is_dir)? {
            names.push(folder);
        }
    }
    Ok(names
        .into_iter()
        .map(|name| PackEntry {
            path: format!("claude/{}/{name}", chat.chat_id),
            from: projects.join(name),
        })
        .collect())
}

/// 8.4, for a chat with a valid session ID: its session file under the
/// `CODEX_HOME` of its account, found by its name, as
/// `codex/<chat_id>/<yyyy>/<mm>/<dd>/<file>`. Nothing for an account name
/// that is no folder, or when no such file is there.
fn codex_entries(home: &Path, chat: &ChatRow) -> Result<Vec<PackEntry>, EngineError> {
    let Some(folder) = codex_folder(home, &chat.account) else {
        return Ok(Vec::new());
    };
    let found = find_codex_session(&folder, &chat.native_session_id).map_err(|error| {
        EngineError::internal(
            &format!("look for the session file of the chat {} in {}", chat.chat_id, folder.display()),
            error,
        )
    })?;
    let Some(relative) = found else {
        return Ok(Vec::new());
    };
    // `sessions/<yyyy>/<mm>/<dd>/<file>`, each part read as UTF-8.
    let parts: Option<Vec<&str>> = relative.iter().skip(1).map(|part| part.to_str()).collect();
    let Some(parts) = parts else {
        return Err(EngineError::internal(
            "the session file of a Codex chat",
            format!("{} is no UTF-8 path", relative.display()),
        ));
    };
    // The target takes only date folders of 4, 2 and 2 digits (8.4): a file
    // in another folder would make it refuse the whole package.
    let dated = parts.len() == 4
        && parts[..3]
            .iter()
            .zip([4, 2, 2])
            .all(|(part, length)| part.len() == length && part.bytes().all(|byte| byte.is_ascii_digit()));
    if !dated {
        tracing::info!(
            chat = %chat.chat_id,
            path = %relative.display(),
            "a Codex session file outside sessions/<yyyy>/<mm>/<dd>/ is left out of chats.pack: the chat starts a new session"
        );
        return Ok(Vec::new());
    }
    Ok(vec![PackEntry {
        path: format!("codex/{}/{}", chat.chat_id, parts.join("/")),
        from: folder.join(&relative),
    }])
}

#[cfg(test)]
mod tests {
    use super::*;

    const CHAT: &str = "44444444-4444-4444-8444-444444444441";
    const SESSION: &str = "5c8e4a0e-6b0f-4b7e-9d3c-2a1f0e9d8c7b";

    /// A temp root with the journal of `CHAT`, a temp home and a worktree.
    struct World {
        _dir: tempfile::TempDir,
        paths: Paths,
        home: PathBuf,
        worktree: PathBuf,
    }

    impl World {
        fn new() -> World {
            let dir = tempfile::tempdir().expect("temp dir");
            let top = std::fs::canonicalize(dir.path()).expect("resolve");
            let worktree = top.join("root/w/ws");
            std::fs::create_dir_all(&worktree).expect("the worktree");
            let paths = Paths::new(top.join("root"));
            put(&paths.chat(CHAT).join("000001.seg"), b"records");
            World {
                _dir: dir,
                paths,
                home: top.join("home"),
                worktree,
            }
        }

        fn claude_projects(&self) -> PathBuf {
            self.home.join(".claude/projects").join(encoded_folder(&self.worktree))
        }

        fn out(&self, chats: &[ChatRow]) -> ChatsOut {
            chats_out(&self.paths, &self.home, &self.worktree, chats).expect("the entries")
        }
    }

    fn put(path: &Path, bytes: &[u8]) {
        std::fs::create_dir_all(path.parent().expect("a parent")).expect("folders");
        std::fs::write(path, bytes).expect("write");
    }

    fn chat(chat_id: &str, agent: &str, account: &str, session: &str) -> ChatRow {
        ChatRow {
            chat_id: chat_id.to_string(),
            workspace_id: "ws".to_string(),
            agent: agent.to_string(),
            account: account.to_string(),
            title: "a chat".to_string(),
            model: String::new(),
            effort: String::new(),
            native_session_id: session.to_string(),
            last_seq: 1,
            cuts: 0,
            created_ms: 1,
            active_ms: 1,
        }
    }

    fn paths_of(out: &ChatsOut) -> Vec<&str> {
        out.entries.iter().map(|entry| entry.path.as_str()).collect()
    }

    fn journal_only(out: &ChatsOut) {
        assert_eq!(paths_of(out), [format!("journal/{CHAT}/000001.seg")], "the journal only");
        assert_eq!(out.new_session_chats, [CHAT.to_string()]);
    }

    #[test]
    fn e807a_transcript_that_is_a_link() {
        let w = World::new();
        let projects = w.claude_projects();
        put(&w.home.join("elsewhere.jsonl"), b"not this\n");
        std::fs::create_dir_all(&projects).expect("folders");
        std::os::unix::fs::symlink(w.home.join("elsewhere.jsonl"), projects.join(format!("{SESSION}.jsonl"))).expect("a link");
        put(&projects.join(SESSION).join("tool-results/r1.txt"), b"a result\n");
        put(&projects.join("memory/MEMORY.md"), b"# memory\n");
        journal_only(&w.out(&[chat(CHAT, "claude", "a", SESSION)]));
    }

    #[test]
    fn e807a_side_folder_without_transcript() {
        let w = World::new();
        let projects = w.claude_projects();
        put(&projects.join(SESSION).join("subagents/agent-1.jsonl"), b"a subagent\n");
        put(&projects.join("memory/MEMORY.md"), b"# memory\n");
        journal_only(&w.out(&[chat(CHAT, "claude", "a", SESSION)]));
    }

    #[test]
    fn e807a_codex_account_dot_names() {
        let id = "01a1d054-29c4-76b3-ae9f-7d7e6775e80c";
        for account in [".", ".."] {
            let w = World::new();
            let file = format!("sessions/2026/11/17/rollout-2026-11-17T10-00-00-{id}.jsonl");
            // The account rule refuses both names: no folder is searched,
            // not even one where the file is.
            for folder in [w.home.clone(), w.home.join(format!(".codex-{account}")), w.home.join(".codex")] {
                put(&folder.join(&file), b"a rollout\n");
            }
            journal_only(&w.out(&[chat(CHAT, "codex", account, id)]));
        }
    }

    #[test]
    fn e807a_codex_odd_date_folders_not_carried() {
        let id = "01a1d054-29c4-76b3-ae9f-7d7e6775e80c";
        for day in ["26/11/17", "2026/1/17", "2026/11/017"] {
            let w = World::new();
            put(
                &w.home.join(".codex/sessions").join(day).join(format!("rollout-x-{id}.jsonl")),
                b"a rollout\n",
            );
            journal_only(&w.out(&[chat(CHAT, "codex", "a", id)]));
        }
    }

    #[test]
    fn e807a_empty_session_id() {
        let w = World::new();
        put(&w.claude_projects().join(".jsonl"), b"a file with no session name\n");
        for agent in ["claude", "codex", "opencode"] {
            assert!(!session_id_ok(agent, ""), "{agent}");
            journal_only(&w.out(&[chat(CHAT, agent, "a", "")]));
        }
    }

    #[test]
    fn e807a_journal_segments_in_order() {
        let w = World::new();
        let dir = w.paths.chat(CHAT);
        put(&dir.join("000003.seg"), b"three");
        put(&dir.join("000002.seg"), b"two");
        let out = w.out(&[chat(CHAT, "opencode", "a", "ses_1")]);
        assert_eq!(
            paths_of(&out),
            ["000001.seg", "000002.seg", "000003.seg"].map(|name| format!("journal/{CHAT}/{name}"))
        );
        for entry in &out.entries {
            assert_eq!(entry.from, dir.join(entry.path.rsplit('/').next().expect("a name")));
        }
    }
}
