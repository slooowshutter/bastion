//! Card E807b. The chats of a move on the target (CONTRACTS-8.md 8.1 to
//! 8.5, 7.8 steps 2 and 12): `bastion_work::move_chats_in`.
//!
//! The target is a whole engine with a workspace whose row and chat rows
//! the test writes as step 8 of `move_in_finish` would; the folder of the
//! unpacked `chats.pack` is laid out as the source writes it (card E807a).
//! Two tests carry the journal of a real Codex chat with one turn, played
//! by the replay agent on a second engine (no real agent, no cost).

mod common;

use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use bastion_core::limits::MOVE_ROWS_MAX_BYTES;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use bastion_store::ChatRow;
use bastion_term::registry::Upper;
use bastion_work::move_chats_in::{NEW_SESSION, place_chats, read_rows};
use bastion_work::move_package::{MoveChatRow, MoveRows, MoveWorkspaceRow};
use common::codex_world::{CodexWorld, items, notices, turn_completed};
use common::engine_world::{EngineWorld, PATIENCE};
use common::write;

const SESSION: &str = "5c8e4a0e-6b0f-4b7e-9d3c-2a1f0e9d8c7b";
const CODEX_ID: &str = "01a1d054-29c4-76b3-ae9f-7d7e6775e80c";
/// The flags of the replay agent for the recording `text` (as card E59).
const FLAGS: [&str; 2] = ["--hub-ready", "--only-hub"];

/// A target engine with the project `demo` and one workspace, an account
/// folder for each kind, and the folder of an unpacked `chats.pack`.
struct Target {
    w: EngineWorld,
    workspace: pb::Workspace,
    unpacked: PathBuf,
}

impl Target {
    async fn new() -> Target {
        let w = EngineWorld::new("exit 0").await;
        let project = w.project("demo", "").await;
        let workspace = w.workspace(&project.project_id).await;
        for account in [".claude", ".claude-b", ".codex"] {
            std::fs::create_dir_all(w.top.join("home").join(account)).expect("an account folder");
        }
        let unpacked = w.top.join("root/state/moves").join(new_id()).join("unpacked/chats.pack");
        std::fs::create_dir_all(&unpacked).expect("the unpacked pack");
        Target { w, workspace, unpacked }
    }

    fn home(&self) -> PathBuf {
        self.w.top.join("home")
    }

    /// The projects folder of Claude of `account` for this host's own
    /// worktree of the workspace (8.3 rule 1).
    fn claude_projects(&self, account: &str) -> PathBuf {
        let real = std::fs::canonicalize(self.w.folder(&self.workspace.workspace_id)).expect("the worktree");
        let encoded: String = real
            .to_string_lossy()
            .chars()
            .map(|c| if c.is_ascii_alphanumeric() { c } else { '-' })
            .collect();
        let folder = if account == "a" {
            ".claude".to_string()
        } else {
            format!(".claude-{account}")
        };
        self.home().join(folder).join("projects").join(encoded)
    }

    /// A chat row of `rows.json` for this workspace.
    fn chat(&self, agent: &str, account: &str, session: &str) -> MoveChatRow {
        MoveChatRow {
            chat_id: new_id(),
            workspace_id: self.workspace.workspace_id.clone(),
            agent: agent.to_string(),
            account: account.to_string(),
            title: format!("a chat of {agent}"),
            model: String::new(),
            effort: String::new(),
            native_session_id: session.to_string(),
            last_seq: 0,
            cuts: 0,
            created_ms: 1_000,
            active_ms: 2_000,
            capabilities: vec!["images".to_string()],
            parent_chat_id: String::new(),
        }
    }

    /// An empty journal of a chat in the unpacked pack.
    fn empty_journal(&self, chat_id: &str) {
        bastion_agent::journal::Journal::open(&self.unpacked.join("journal").join(chat_id)).expect("a journal");
    }

    fn rows(&self, chats: Vec<MoveChatRow>) -> MoveRows {
        MoveRows {
            version: 1,
            workspace: MoveWorkspaceRow {
                name: self.workspace.name.clone(),
                branch: self.workspace.branch.clone(),
                start_ref: self.workspace.start_ref.clone(),
                created_ms: self.workspace.created_ms,
                checkpoint_seq: 0,
            },
            chats,
            checkpoints: Vec::new(),
        }
    }

    /// The chat rows as step 8 writes them: every column of `rows.json`,
    /// and no row of `chat_turn` or `chat_prompt`.
    fn step_8(&self, rows: &MoveRows) {
        let store = self.w.store.lock().expect("lock");
        for chat in &rows.chats {
            store
                .insert_chat(&ChatRow {
                    chat_id: chat.chat_id.clone(),
                    workspace_id: chat.workspace_id.clone(),
                    agent: chat.agent.clone(),
                    account: chat.account.clone(),
                    title: chat.title.clone(),
                    model: chat.model.clone(),
                    effort: chat.effort.clone(),
                    native_session_id: chat.native_session_id.clone(),
                    last_seq: chat.last_seq,
                    cuts: chat.cuts,
                    created_ms: chat.created_ms,
                    active_ms: chat.active_ms,
                })
                .expect("a chat row");
            store
                .set_chat_capabilities(&chat.chat_id, &chat.capabilities)
                .expect("capabilities");
        }
    }

    async fn place(&self, rows: &MoveRows) -> Result<(), bastion_core::EngineError> {
        place_chats(&self.w.engine, &self.workspace, &self.unpacked, rows).await
    }

    fn row(&self, chat_id: &str) -> ChatRow {
        self.w
            .store
            .lock()
            .expect("lock")
            .chat(chat_id)
            .expect("read")
            .expect("the chat row")
    }

    /// The stored events of a chat of this engine.
    async fn events(&self, chat_id: &str) -> Vec<pb::AgentEvent> {
        let mut subscription = Upper::watch_session(&self.w.engine, chat_id.to_string(), None, false)
            .await
            .expect("the chat is a chat of the running engine");
        let mut events = Vec::new();
        while let Some(event) = subscription.replay.recv().await {
            events.push(event.expect("a stored event"));
        }
        events
    }

    fn listed(&self, chat_id: &str) -> Option<pb::Chat> {
        self.w
            .registry
            .subscribe_host()
            .snapshot
            .chats
            .into_iter()
            .find(|chat| chat.chat_id == chat_id)
    }
}

/// A Codex chat with one turn on a source engine, its process stopped (its
/// journal ends with the `exit` note), then laid out in the unpacked pack of
/// `target` with its session file: the row as it was on the source, the
/// rows of `chat_turn` of the source, and `rows.json`.
async fn moved_codex_chat(target: &Target) -> (MoveChatRow, Vec<bastion_store::ChatTurnRow>, MoveRows) {
    let c = CodexWorld::new("text", &FLAGS).await;
    let chat = c.chat().await;
    c.send(&chat.chat_id, "Reply with the single word pong").await;
    c.turns(&chat.chat_id, 1).await;
    c.wait_listed(&chat.chat_id, "IDLE", |chat| chat.state() == pb::SessionState::Idle)
        .await;
    c.stop_chat(&chat.chat_id).await;
    let deadline = Instant::now() + PATIENCE;
    while c.notes(&chat.chat_id, "exit").is_empty() {
        assert!(Instant::now() < deadline, "the process of the chat never ended");
        tokio::time::sleep(Duration::from_millis(25)).await;
    }
    let (source_row, source_turns) = {
        let store = c.w.store.lock().expect("lock");
        let row = store.chat(&chat.chat_id).expect("read").expect("the source row");
        let turns = store.chat_turns(&chat.chat_id, 1, 100).expect("read");
        (row, turns)
    };
    assert_eq!(source_row.native_session_id, CODEX_ID, "the session of the recording");
    assert!(!source_turns.is_empty(), "the source has a turn row");
    let journal = c.w.top.join("root/state/chats").join(&chat.chat_id);
    let into = target.unpacked.join("journal").join(&chat.chat_id);
    std::fs::create_dir_all(&into).expect("folder");
    for entry in std::fs::read_dir(&journal).expect("the journal") {
        let entry = entry.expect("entry");
        std::fs::copy(entry.path(), into.join(entry.file_name())).expect("copy a segment");
    }
    write(
        &target
            .unpacked
            .join("codex")
            .join(&chat.chat_id)
            .join(format!("2026/11/17/rollout-2026-11-17T10-00-00-{CODEX_ID}.jsonl")),
        "{\"type\":\"session_meta\"}\n",
    );
    let moved = MoveChatRow {
        chat_id: source_row.chat_id.clone(),
        workspace_id: target.workspace.workspace_id.clone(),
        agent: source_row.agent.clone(),
        account: source_row.account.clone(),
        title: source_row.title.clone(),
        model: source_row.model.clone(),
        effort: source_row.effort.clone(),
        native_session_id: source_row.native_session_id.clone(),
        last_seq: source_row.last_seq,
        cuts: source_row.cuts,
        created_ms: source_row.created_ms,
        active_ms: source_row.active_ms,
        capabilities: chat.capabilities.clone(),
        parent_chat_id: String::new(),
    };
    let rows = target.rows(vec![moved.clone()]);
    (moved, source_turns, rows)
}

/// 8.3 rule 3: the transcript, its side folder and `memory/` go under the
/// account folder of the chat on this host, in the projects folder encoded
/// from this host's own worktree path; the journal goes to
/// `state/chats/<chat_id>/`. The session travelled: no notice, the session
/// ID stays.
#[tokio::test(flavor = "multi_thread")]
async fn e807b_transcript_under_own_path() {
    let t = Target::new().await;
    let chat = t.chat("claude", "b", SESSION);
    t.empty_journal(&chat.chat_id);
    let from = t.unpacked.join("claude").join(&chat.chat_id);
    write(&from.join(format!("{SESSION}.jsonl")), "the transcript\n");
    write(&from.join(SESSION).join("subagents/agent-1.jsonl"), "a subagent\n");
    write(&from.join("memory/MEMORY.md"), "# memory\n");
    let rows = t.rows(vec![chat.clone()]);
    t.step_8(&rows);
    t.place(&rows).await.expect("the chats placed");

    let projects = t.claude_projects("b");
    let read = |path: PathBuf| std::fs::read_to_string(&path).unwrap_or_else(|_| panic!("{} is missing", path.display()));
    assert_eq!(read(projects.join(format!("{SESSION}.jsonl"))), "the transcript\n");
    assert_eq!(read(projects.join(SESSION).join("subagents/agent-1.jsonl")), "a subagent\n");
    assert_eq!(read(projects.join("memory/MEMORY.md")), "# memory\n");
    assert!(
        !t.home().join(".claude/projects").exists(),
        "nothing under the account a: the chat is of the account b"
    );
    assert!(
        t.w.top.join("root/state/chats").join(&chat.chat_id).is_dir(),
        "the journal is in state/chats"
    );
    assert_eq!(t.row(&chat.chat_id).native_session_id, SESSION, "the session travelled");
    let events = t.events(&chat.chat_id).await;
    assert!(
        notices(&events).iter().all(|notice| notice.text != NEW_SESSION),
        "no notice of a new session"
    );
}

/// 8.4: a Codex session file goes to the same relative path under
/// `sessions/` of the `CODEX_HOME` of its account. Its date parts must be 4,
/// 2 and 2 digits and its name must end with `-<native_session_id>.jsonl`;
/// anything else under `codex/` (or `claude/`) is refused as damaged before
/// anything is written.
#[tokio::test(flavor = "multi_thread")]
async fn e807b_codex_date_digits() {
    let t = Target::new().await;
    let good = t.chat("codex", "a", CODEX_ID);
    t.empty_journal(&good.chat_id);
    let file = format!("rollout-2026-11-17T10-00-00-{CODEX_ID}.jsonl");
    write(
        &t.unpacked.join("codex").join(&good.chat_id).join("2026/11/17").join(&file),
        "the rollout\n",
    );
    let rows = t.rows(vec![good.clone()]);
    t.step_8(&rows);
    t.place(&rows).await.expect("a session file with a date of digits");
    assert_eq!(
        std::fs::read_to_string(t.home().join(".codex/sessions/2026/11/17").join(&file)).expect("the session file"),
        "the rollout\n"
    );

    let bad_paths = [
        format!("2026/1x/17/{file}"),
        format!("26/11/17/{file}"),
        format!("2026/11/7/{file}"),
        "2026/11/17/rollout-2026-11-17T10-00-00-11111111-2222-4333-8444-555555555555.jsonl".to_string(),
        format!("2026/11/17/{file}.bak"),
        "notes.txt".to_string(),
    ];
    for bad in bad_paths {
        let t = Target::new().await;
        let chat = t.chat("codex", "a", CODEX_ID);
        t.empty_journal(&chat.chat_id);
        write(&t.unpacked.join("codex").join(&chat.chat_id).join(&bad), "x\n");
        let rows = t.rows(vec![chat.clone()]);
        t.step_8(&rows);
        match t.place(&rows).await {
            Err(error) => assert_eq!(
                (error.code, error.message.as_str()),
                (ErrorCode::FailedPrecondition, "the package is damaged"),
                "{bad}"
            ),
            Ok(()) => panic!("{bad}: placed"),
        }
        assert!(
            !t.home().join(".codex/sessions").exists(),
            "{bad}: nothing written under the account"
        );
        assert!(
            !t.w.top.join("root/state/chats").join(&chat.chat_id).exists(),
            "{bad}: no journal placed"
        );
    }

    let t = Target::new().await;
    let chat = t.chat("claude", "a", SESSION);
    t.empty_journal(&chat.chat_id);
    write(&t.unpacked.join("claude").join(&chat.chat_id).join("elsewhere/x.jsonl"), "x\n");
    let rows = t.rows(vec![chat]);
    t.step_8(&rows);
    assert!(
        t.place(&rows).await.is_err(),
        "claude/: only the transcript, its folder and memory/"
    );
}

/// 8.5: an OpenCode chat (no session file), and a Claude chat whose
/// transcript did not travel, start a new session here: the session ID of
/// the row is cleared and the journal ends with the notice of CONTRACTS-5.md
/// 5.5 (level `info`). The history stays.
#[tokio::test(flavor = "multi_thread")]
async fn e807b_opencode_new_session_notice() {
    let t = Target::new().await;
    let opencode = t.chat("opencode", "a", "ses_4b1f2c");
    let claude = t.chat("claude", "a", SESSION);
    for chat in [&opencode, &claude] {
        t.empty_journal(&chat.chat_id);
    }
    let rows = t.rows(vec![opencode.clone(), claude.clone()]);
    t.step_8(&rows);
    t.place(&rows).await.expect("the chats placed");
    for chat in [&opencode, &claude] {
        assert_eq!(t.row(&chat.chat_id).native_session_id, "", "{}: the session is cleared", chat.agent);
        let events = t.events(&chat.chat_id).await;
        let new_session: Vec<pb::Notice> = notices(&events).into_iter().filter(|notice| notice.text == NEW_SESSION).collect();
        assert_eq!(new_session.len(), 1, "{}: one notice", chat.agent);
        assert_eq!(new_session[0].level(), pb::NoticeLevel::Info);
    }
    assert_eq!(
        NEW_SESSION,
        "A new session of the agent starts here. The agent does not remember the turns above."
    );
}

/// 8.1: the open of a start reads the journal of a chat that moved, and
/// makes its rows of `chat_turn` again: the same as on the source, and
/// `last_seq` and `cuts` as in the row (nothing was cut).
#[tokio::test(flavor = "multi_thread")]
async fn e807b_rows_rebuilt_same_last_seq() {
    let t = Target::new().await;
    let (chat, source_turns, rows) = moved_codex_chat(&t).await;
    t.step_8(&rows);
    t.place(&rows).await.expect("the chat placed");
    let row = t.row(&chat.chat_id);
    assert_eq!((row.last_seq, row.cuts), (chat.last_seq, chat.cuts), "nothing was cut");
    let turns = t.w.store.lock().expect("lock").chat_turns(&chat.chat_id, 1, 100).expect("read");
    assert_eq!(turns, source_turns, "the rows of chat_turn, made again from the journal");
}

/// 8.1, 7.8 step 12: each chat joins the running engine (no restart): it is
/// on the host stream, and its stored events are those of the source.
#[tokio::test(flavor = "multi_thread")]
async fn e807b_chat_joins_running_engine() {
    let t = Target::new().await;
    let (chat, _, rows) = moved_codex_chat(&t).await;
    t.step_8(&rows);
    assert!(t.listed(&chat.chat_id).is_none(), "not a chat of the engine before");
    t.place(&rows).await.expect("the chat placed");
    let deadline = Instant::now() + PATIENCE;
    let listed = loop {
        if let Some(listed) = t.listed(&chat.chat_id) {
            break listed;
        }
        assert!(Instant::now() < deadline, "the chat never showed on the host stream");
        tokio::time::sleep(Duration::from_millis(25)).await;
    };
    assert_eq!(listed.workspace_id, t.workspace.workspace_id);
    let events = t.events(&chat.chat_id).await;
    let texts: Vec<String> = items(&events)
        .into_iter()
        .filter(|item| item.kind() == pb::ItemKind::AssistantText)
        .map(|item| item.text)
        .collect();
    assert_eq!(texts, ["pong"], "the history of the source");
    assert!(events.iter().any(|event| turn_completed(event).is_some()), "its turn ended there");
}

/// 12, `MOVE_ROWS_MAX_BYTES`: `rows.json` of exactly the limit is read; one
/// byte more is `FAILED_PRECONDITION` "the package is damaged" (and is not
/// read past the limit).
#[test]
fn e807b_rows_at_limit() {
    let dir = tempfile::Builder::new().prefix("pw807b").tempdir_in("/tmp").expect("temp dir");
    let rows = MoveRows {
        version: 1,
        workspace: MoveWorkspaceRow {
            name: "frost".into(),
            branch: "pw/frost".into(),
            start_ref: "main".into(),
            created_ms: 1_000,
            checkpoint_seq: 3,
        },
        chats: Vec::new(),
        checkpoints: Vec::new(),
    };
    let mut bytes = serde_json::to_vec(&rows).expect("JSON");
    let limit = MOVE_ROWS_MAX_BYTES as usize;
    bytes.resize(limit, b' ');
    let at = dir.path().join("at.json");
    std::fs::write(&at, &bytes).expect("write");
    assert_eq!(read_rows(&at).expect("rows.json at the limit"), rows);
    bytes.push(b' ');
    let past = dir.path().join("past.json");
    std::fs::write(&past, &bytes).expect("write");
    damaged(&past, "one byte past the limit");
}

/// 7.8 step 2: `rows.json` that is not JSON, of another version, or with a
/// key that `MoveRows` does not have, is damaged.
#[test]
fn e807b_rows_damaged_refused() {
    let dir = tempfile::Builder::new().prefix("pw807b").tempdir_in("/tmp").expect("temp dir");
    let base = serde_json::json!({
        "version": 1,
        "workspace": {"name": "frost", "branch": "pw/frost", "start_ref": "main", "created_ms": 1, "checkpoint_seq": 0},
        "chats": [],
        "checkpoints": []
    });
    let mut other_version = base.clone();
    other_version["version"] = 2.into();
    let mut extra = base.clone();
    extra["workspace"]["port_base"] = 40_000.into();
    let cases = [
        (b"not json".to_vec(), "not JSON"),
        (serde_json::to_vec(&other_version).expect("JSON"), "another version"),
        (serde_json::to_vec(&extra).expect("JSON"), "a column that does not travel"),
    ];
    for (bytes, what) in cases {
        let path = dir.path().join("rows.json");
        std::fs::write(&path, bytes).expect("write");
        damaged(&path, what);
    }
    let path = dir.path().join("good.json");
    std::fs::write(&path, serde_json::to_vec(&base).expect("JSON")).expect("write");
    read_rows(&path).expect("the same rows, version 1");
}

fn damaged(path: &Path, what: &str) {
    match read_rows(path) {
        Err(error) => assert_eq!(
            (error.code, error.message.as_str()),
            (ErrorCode::FailedPrecondition, "the package is damaged"),
            "{what}"
        ),
        Ok(rows) => panic!("{what}: read as {rows:?}"),
    }
}

/// 8.3 rule 3, a send back: the transcript replaces the older copy that
/// this host kept (a new file and a rename), and `memory/` keeps what the
/// target has (`Conflict::Beside`: the file of the package goes beside it).
#[tokio::test(flavor = "multi_thread")]
async fn e807b_send_back_replaces_transcript() {
    let t = Target::new().await;
    let projects = t.claude_projects("a");
    write(&projects.join(format!("{SESSION}.jsonl")), "the older turns\n");
    write(&projects.join("memory/MEMORY.md"), "what the target remembers\n");
    let chat = t.chat("claude", "a", SESSION);
    t.empty_journal(&chat.chat_id);
    let from = t.unpacked.join("claude").join(&chat.chat_id);
    write(&from.join(format!("{SESSION}.jsonl")), "the older turns\nand the newer ones\n");
    write(&from.join("memory/MEMORY.md"), "what the source remembers\n");
    let rows = t.rows(vec![chat]);
    t.step_8(&rows);
    t.place(&rows).await.expect("the chats placed");
    assert_eq!(
        std::fs::read_to_string(projects.join(format!("{SESSION}.jsonl"))).expect("the transcript"),
        "the older turns\nand the newer ones\n"
    );
    assert_eq!(
        std::fs::read_to_string(projects.join("memory/MEMORY.md")).expect("memory"),
        "what the target remembers\n",
        "nothing of the target's memory is written over"
    );
    let beside: Vec<String> = std::fs::read_dir(projects.join("memory"))
        .expect("memory/")
        .map(|entry| entry.expect("entry").file_name().to_string_lossy().into_owned())
        .filter(|name| name.starts_with("MEMORY.md.bastion-kept-"))
        .collect();
    assert_eq!(beside.len(), 1, "the package's file beside it: {beside:?}");
    assert_eq!(
        std::fs::read_to_string(projects.join("memory").join(&beside[0])).expect("read"),
        "what the source remembers\n"
    );
    let leftovers: Vec<String> = std::fs::read_dir(&projects)
        .expect("the projects folder")
        .map(|entry| entry.expect("entry").file_name().to_string_lossy().into_owned())
        .filter(|name| name != &format!("{SESSION}.jsonl") && name != "memory")
        .collect();
    assert!(leftovers.is_empty(), "no half-made file stays: {leftovers:?}");
}
