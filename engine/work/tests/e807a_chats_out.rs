//! Card E807a. The files of the chats of a workspace on the source of a
//! move, as entries of `chats.pack` (CONTRACTS-8.md 7.4, 8.1, 8.3, 8.4, 8.5):
//! `pitwall_work::move_chats_out`.
//!
//! Real folders under a temp home (`.claude`, `.claude-b`, `.codex`,
//! `.codex-b`) and a temp root with real journal folders. The entries are
//! read as the pack writer reads them: a folder entry stands for every file
//! below it.

use std::collections::BTreeMap;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};

use pitwall_core::Paths;
use pitwall_protocol::pb::ErrorCode;
use pitwall_store::ChatRow;
use pitwall_work::move_chats_out::{ChatsOut, chats_out, session_id_ok};
use pitwall_work::move_pack::{PackKind, write_pack};

const WORKSPACE: &str = "33333333-3333-4333-8333-333333333333";
const CHAT_A: &str = "44444444-4444-4444-8444-444444444441";
const CHAT_B: &str = "44444444-4444-4444-8444-444444444442";
const SESSION_A: &str = "5c8e4a0e-6b0f-4b7e-9d3c-2a1f0e9d8c7b";
const SESSION_B: &str = "0f1e2d3c-4b5a-4968-8776-5a4b3c2d1e0f";
const CODEX_ID: &str = "01a1d054-29c4-76b3-ae9f-7d7e6775e80c";

/// A temp root, a temp home and a worktree, under /tmp.
struct World {
    _dir: tempfile::TempDir,
    /// The worktree as the engine names it: under `/tmp`, which on macOS
    /// is a link to `/private/tmp`.
    worktree: PathBuf,
    /// Its real path.
    real_worktree: PathBuf,
    paths: Paths,
    home: PathBuf,
    top: PathBuf,
}

impl World {
    fn new() -> World {
        let dir = tempfile::Builder::new().prefix("pw807a").tempdir_in("/tmp").expect("temp dir");
        let named = dir.path().to_path_buf();
        let worktree = named.join("root/w").join(WORKSPACE);
        std::fs::create_dir_all(&worktree).expect("the worktree");
        let real_worktree = std::fs::canonicalize(&worktree).expect("resolve");
        let top = std::fs::canonicalize(&named).expect("resolve");
        let home = top.join("home");
        for account in [".claude", ".claude-b", ".codex", ".codex-b"] {
            std::fs::create_dir_all(home.join(account)).expect("an account folder");
        }
        World {
            _dir: dir,
            worktree,
            real_worktree,
            paths: Paths::new(top.join("root")),
            home,
            top,
        }
    }

    /// `state/chats/<chat_id>/` with segments of the given bytes.
    fn journal(&self, chat_id: &str, segments: &[&[u8]]) {
        let dir = self.paths.chat(chat_id);
        std::fs::create_dir_all(&dir).expect("the journal folder");
        std::fs::set_permissions(&dir, std::fs::Permissions::from_mode(0o700)).expect("mode");
        for (k, bytes) in segments.iter().enumerate() {
            put(&dir.join(format!("{:06}.seg", k + 1)), bytes);
        }
    }

    /// The projects folder of Claude of `account` for this worktree: the
    /// real path, every character that is not an ASCII letter or digit `-`.
    fn claude_projects(&self, account: &str) -> PathBuf {
        let encoded: String = self
            .real_worktree
            .to_string_lossy()
            .chars()
            .map(|c| if c.is_ascii_alphanumeric() { c } else { '-' })
            .collect();
        let folder = if account == "a" {
            ".claude".to_string()
        } else {
            format!(".claude-{account}")
        };
        self.home.join(folder).join("projects").join(encoded)
    }

    fn codex_sessions(&self, account: &str) -> PathBuf {
        let folder = if account == "a" {
            ".codex".to_string()
        } else {
            format!(".codex-{account}")
        };
        self.home.join(folder).join("sessions")
    }

    fn out(&self, chats: &[ChatRow]) -> ChatsOut {
        chats_out(&self.paths, &self.home, &self.worktree, chats).expect("the entries of the chats")
    }
}

fn put(path: &Path, bytes: &[u8]) {
    std::fs::create_dir_all(path.parent().expect("a parent")).expect("folders");
    std::fs::write(path, bytes).expect("write");
}

fn chat(chat_id: &str, agent: &str, account: &str, session: &str) -> ChatRow {
    ChatRow {
        chat_id: chat_id.to_string(),
        workspace_id: WORKSPACE.to_string(),
        agent: agent.to_string(),
        account: account.to_string(),
        title: "a chat".to_string(),
        model: String::new(),
        effort: String::new(),
        native_session_id: session.to_string(),
        last_seq: 3,
        cuts: 0,
        created_ms: 1_000,
        active_ms: 2_000,
    }
}

/// Every file that the entries stand for: its path in the pack and its
/// bytes. A folder entry is walked with no link followed; a link anywhere
/// is listed as `link`.
fn expanded(out: &ChatsOut) -> BTreeMap<String, String> {
    fn walk(path: &str, from: &Path, into: &mut BTreeMap<String, String>) {
        let meta = std::fs::symlink_metadata(from).expect("an entry that exists");
        if meta.file_type().is_symlink() {
            into.insert(path.to_string(), "link".to_string());
        } else if meta.is_dir() {
            for entry in std::fs::read_dir(from).expect("read a folder") {
                let entry = entry.expect("entry");
                let name = entry.file_name().to_string_lossy().into_owned();
                walk(&format!("{path}/{name}"), &entry.path(), into);
            }
        } else {
            let bytes = std::fs::read(from).expect("read");
            into.insert(path.to_string(), String::from_utf8_lossy(&bytes).into_owned());
        }
    }
    let mut files = BTreeMap::new();
    for entry in &out.entries {
        walk(&entry.path, &entry.from, &mut files);
    }
    files
}

fn names(files: &BTreeMap<String, String>) -> Vec<&str> {
    files.keys().map(String::as_str).collect()
}

/// 8.1, 8.3 rule 2: each chat brings its journal segments and the
/// transcript of its session from the projects folder of its own account
/// (`a` is `.claude`, `b` is `.claude-b`), encoded from the real path of the
/// worktree. Another session in the same folder stays. Journal first, then
/// the files of the agent, chat by chat in their order.
#[test]
fn e807a_claude_transcript_names() {
    let w = World::new();
    w.journal(CHAT_A, &[b"segment one of a", b"segment two of a"]);
    w.journal(CHAT_B, &[b"segment one of b"]);
    put(&w.claude_projects("a").join(format!("{SESSION_A}.jsonl")), b"transcript a\n");
    put(&w.claude_projects("b").join(format!("{SESSION_B}.jsonl")), b"transcript b\n");
    put(
        &w.claude_projects("a").join("99999999-9999-4999-8999-999999999999.jsonl"),
        b"another chat\n",
    );
    let out = w.out(&[chat(CHAT_A, "claude", "a", SESSION_A), chat(CHAT_B, "claude", "b", SESSION_B)]);
    let files = expanded(&out);
    let want: BTreeMap<String, String> = [
        (format!("journal/{CHAT_A}/000001.seg"), "segment one of a"),
        (format!("journal/{CHAT_A}/000002.seg"), "segment two of a"),
        (format!("claude/{CHAT_A}/{SESSION_A}.jsonl"), "transcript a\n"),
        (format!("journal/{CHAT_B}/000001.seg"), "segment one of b"),
        (format!("claude/{CHAT_B}/{SESSION_B}.jsonl"), "transcript b\n"),
    ]
    .into_iter()
    .map(|(path, bytes)| (path, bytes.to_string()))
    .collect();
    assert_eq!(files, want);
    assert!(out.new_session_chats.is_empty(), "{:?}", out.new_session_chats);
    let order: Vec<&str> = out.entries.iter().map(|entry| entry.path.as_str()).collect();
    let first_claude_a = order
        .iter()
        .position(|path| path.starts_with(&format!("claude/{CHAT_A}")))
        .expect("a");
    let first_journal_a = order
        .iter()
        .position(|path| path.starts_with(&format!("journal/{CHAT_A}")))
        .expect("a");
    let first_journal_b = order
        .iter()
        .position(|path| path.starts_with(&format!("journal/{CHAT_B}")))
        .expect("b");
    assert!(first_journal_a < first_claude_a && first_claude_a < first_journal_b, "{order:?}");
}

/// 8.3 rule 2: the folder `<session>/` beside the transcript (a turn with
/// tool calls makes one) and the folder `memory/` of the projects folder
/// travel whole. The `memory/` of the projects folder of another path
/// stays.
#[test]
fn e807a_claude_side_folder_and_memory() {
    let w = World::new();
    w.journal(CHAT_A, &[b"records"]);
    let projects = w.claude_projects("b");
    put(&projects.join(format!("{SESSION_A}.jsonl")), b"transcript\n");
    put(&projects.join(SESSION_A).join("subagents/agent-1.jsonl"), b"a subagent\n");
    put(&projects.join(SESSION_A).join("tool-results/r1.txt"), b"a result\n");
    put(&projects.join("memory/MEMORY.md"), b"# memory\n");
    put(&projects.join("memory/notes/x.md"), b"a note\n");
    put(&w.home.join(".claude-b/projects/-elsewhere/memory/MEMORY.md"), b"not this one\n");
    let files = expanded(&w.out(&[chat(CHAT_A, "claude", "b", SESSION_A)]));
    assert_eq!(
        names(&files),
        [
            format!("claude/{CHAT_A}/{SESSION_A}.jsonl"),
            format!("claude/{CHAT_A}/{SESSION_A}/subagents/agent-1.jsonl"),
            format!("claude/{CHAT_A}/{SESSION_A}/tool-results/r1.txt"),
            format!("claude/{CHAT_A}/memory/MEMORY.md"),
            format!("claude/{CHAT_A}/memory/notes/x.md"),
            format!("journal/{CHAT_A}/000001.seg"),
        ]
        .iter()
        .map(String::as_str)
        .collect::<Vec<_>>()
    );
    assert_eq!(files[&format!("claude/{CHAT_A}/memory/MEMORY.md")], "# memory\n");
}

/// 8.3 rule 2, 8.4: a session ID is a part of a path, so only one of its
/// rule is used. A Claude ID that is not 36 characters of hex digits and
/// `-` (here one that climbs out of the folder, and one that is one short)
/// carries nothing but the journal, and the chat starts a new session on
/// the target. `session_id_ok` is the rule, for the target too.
#[test]
fn e807a_bad_session_id_not_carried() {
    let w = World::new();
    let climbing = "../../../../outside/secret";
    let short = &SESSION_A[..35];
    put(&w.top.join("outside/secret.jsonl"), b"not a transcript\n");
    put(&w.claude_projects("a").join(format!("{short}.jsonl")), b"a short name\n");
    for (chat_id, session) in [(CHAT_A, climbing), (CHAT_B, short)] {
        w.journal(chat_id, &[b"records"]);
        let out = w.out(&[chat(chat_id, "claude", "a", session)]);
        assert_eq!(
            names(&expanded(&out)),
            [format!("journal/{chat_id}/000001.seg").as_str()],
            "{session}: the journal only"
        );
        assert_eq!(out.new_session_chats, [chat_id.to_string()], "{session}");
    }

    assert!(session_id_ok("claude", SESSION_A));
    assert!(session_id_ok("claude", "0123456789abcdef0123456789abcdef-123"), "36 of hex and -");
    assert!(!session_id_ok("claude", short), "35 characters");
    assert!(!session_id_ok("claude", &format!("{SESSION_A}0")), "37 characters");
    assert!(!session_id_ok("claude", "5c8e4a0e-6b0f-4b7e-9d3c-2a1f0e9d8c7g"), "a g");
    assert!(!session_id_ok("claude", "5c8e4a0e/6b0f-4b7e-9d3c-2a1f0e9d8c7b"), "a slash");
    assert!(!session_id_ok("claude", ""), "empty");
    assert!(session_id_ok("codex", CODEX_ID));
    assert!(
        !session_id_ok("codex", "0123456789abcdef0123456789abcdef-123"),
        "codex: the form 8-4-4-4-12"
    );
    assert!(!session_id_ok("opencode", SESSION_A), "no session file of OpenCode travels");
    assert!(!session_id_ok("acp", SESSION_A));
}

/// 8.4: the session file of a Codex chat is found by its name under
/// `sessions/<yyyy>/<mm>/<dd>/` of the `CODEX_HOME` of its account (`a` is
/// `.codex`, `b` is `.codex-b`), and travels as
/// `codex/<chat_id>/<yyyy>/<mm>/<dd>/<file>`. Files of other sessions, a
/// name that only holds the ID, and a folder that is not digits stay. A
/// Codex chat whose file is not there starts a new session on the target.
#[test]
fn e807a_codex_file_by_name() {
    let w = World::new();
    w.journal(CHAT_A, &[b"records a"]);
    w.journal(CHAT_B, &[b"records b"]);
    let day = w.codex_sessions("b").join("2026/11/17");
    let file = format!("rollout-2026-11-17T10-00-00-{CODEX_ID}.jsonl");
    put(&day.join(&file), b"the rollout\n");
    put(
        &day.join("rollout-2026-11-17T09-00-00-11111111-2222-4333-8444-555555555555.jsonl"),
        b"another\n",
    );
    put(&day.join(format!("rollout-2026-11-17T08-00-00-{CODEX_ID}.jsonl.bak")), b"a copy\n");
    put(
        &w.codex_sessions("b").join(format!("2026/11/xx/rollout-x-{CODEX_ID}.jsonl")),
        b"not a day\n",
    );
    let out = w.out(&[chat(CHAT_A, "codex", "b", CODEX_ID), chat(CHAT_B, "codex", "a", CODEX_ID)]);
    let files = expanded(&out);
    assert_eq!(
        names(&files),
        [
            format!("codex/{CHAT_A}/2026/11/17/{file}"),
            format!("journal/{CHAT_A}/000001.seg"),
            format!("journal/{CHAT_B}/000001.seg"),
        ]
        .iter()
        .map(String::as_str)
        .collect::<Vec<_>>()
    );
    assert_eq!(files[&format!("codex/{CHAT_A}/2026/11/17/{file}")], "the rollout\n");
    assert_eq!(out.new_session_chats, [CHAT_B.to_string()], "account a has no such file");
}

/// 7.5, 8.3: `chats.pack` holds no link. Links among the agent files (in the
/// side folder, in `memory/`, a transcript that is a link, a Codex file that
/// is a link) are left out: the pack that the writer makes from the entries
/// has no link and none of the bytes the links point to.
#[test]
fn e807a_no_link_carried() {
    let w = World::new();
    put(&w.top.join("secret/key.txt"), b"SECRET-OF-THE-HOST-807\n");
    w.journal(CHAT_A, &[b"records a"]);
    w.journal(CHAT_B, &[b"records b"]);
    let projects = w.claude_projects("a");
    put(&projects.join(format!("{SESSION_A}.jsonl")), b"transcript\n");
    put(&projects.join(SESSION_A).join("subagents/agent-1.jsonl"), b"a subagent\n");
    std::os::unix::fs::symlink(w.top.join("secret"), projects.join(SESSION_A).join("away")).expect("a link");
    put(&projects.join("memory/MEMORY.md"), b"# memory\n");
    std::os::unix::fs::symlink(w.top.join("secret/key.txt"), projects.join("memory/key.md")).expect("a link");
    let day = w.codex_sessions("a").join("2026/11/17");
    std::fs::create_dir_all(&day).expect("folders");
    std::os::unix::fs::symlink(
        w.top.join("secret/key.txt"),
        day.join(format!("rollout-2026-11-17T10-00-00-{CODEX_ID}.jsonl")),
    )
    .expect("a link");
    let out = w.out(&[chat(CHAT_A, "claude", "a", SESSION_A), chat(CHAT_B, "codex", "a", CODEX_ID)]);
    let pack = w.top.join("chats.pack");
    write_pack(PackKind::Chats, &out.entries, &pack).expect("the pack");
    let bytes = std::fs::read(&pack).expect("read the pack");
    assert!(
        !bytes.windows(23).any(|window| window == b"SECRET-OF-THE-HOST-807\n"),
        "the bytes behind a link are in the pack"
    );
    assert!(
        bytes.windows(9).any(|window| window == b"# memory\n"),
        "the files that are no link travel"
    );
    for entry in &out.entries {
        let meta = std::fs::symlink_metadata(&entry.from).expect("an entry that exists");
        assert!(!meta.file_type().is_symlink(), "an entry is a link: {}", entry.path);
    }
    assert!(
        out.new_session_chats.contains(&CHAT_B.to_string()),
        "a Codex file that is a link is no session file"
    );
}

/// 8.5: an OpenCode chat (its session is in a database of the user, not a
/// file) brings its journal only and starts a new session on the target.
/// So does a Claude chat whose transcript is not found.
#[test]
fn e807a_opencode_journal_only() {
    let w = World::new();
    w.journal(CHAT_A, &[b"records a"]);
    w.journal(CHAT_B, &[b"records b"]);
    let out = w.out(&[chat(CHAT_A, "opencode", "a", "ses_4b1f2c"), chat(CHAT_B, "claude", "a", SESSION_B)]);
    assert_eq!(
        names(&expanded(&out)),
        [format!("journal/{CHAT_A}/000001.seg"), format!("journal/{CHAT_B}/000001.seg")]
            .iter()
            .map(String::as_str)
            .collect::<Vec<_>>()
    );
    assert_eq!(out.new_session_chats, [CHAT_A.to_string(), CHAT_B.to_string()]);
}

/// A chat row whose journal folder is not there: the store and the disk
/// disagree, and nothing is carried (`INTERNAL`).
#[test]
fn e807a_missing_journal_is_an_error() {
    let w = World::new();
    match chats_out(&w.paths, &w.home, &w.worktree, &[chat(CHAT_A, "opencode", "a", "")]) {
        Err(error) => assert_eq!(error.code, ErrorCode::Internal, "{error:?}"),
        Ok(out) => panic!("a chat with no journal: {out:?}"),
    }
}
