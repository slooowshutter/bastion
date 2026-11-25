//! Card E1402: the agent of a chat changes in the middle (CONTRACTS-14.md
//! sections 2, 3.3 to 3.5, 4.1, 4.4 and 5, and the tests of 10.2), with the
//! stand-ins of `common/e1402_world.rs`. The failures and the crashes at a
//! moment inside a change are the in-crate tests of `chats.rs`
//! (`e1402_tests`); a move is `e1402_move.rs`.

mod common;
#[path = "common/e1402_world.rs"]
mod e1402_world;

use std::os::unix::fs::PermissionsExt;
use std::time::Duration;

use pitwall_core::Paths;
use pitwall_protocol::ids::new_id;
use pitwall_protocol::pb;
use pitwall_protocol::pb::ErrorCode;
use pitwall_protocol::pb::agent_event::Body as EventBody;
use pitwall_protocol::pb::command::Body;
use pitwall_protocol::pb::command_result::Result as Outcome;
use pitwall_store::ChatRow;
use pitwall_store::chats::ChatSessionRow;
use pitwall_term::registry::Upper;
use serde_json::Value;

use common::codex_world::{notices, turn_completed};
use e1402_world::{PLAIN, SwapWorld, acp_texts, changed_notices, claude_texts, codex_texts, ended, turn_ids};

/// How every handoff text starts (CONTRACTS-14.md 4.3).
const NEW_HEAD: &str = "# The chat so far";

/// The first sentence of the head for an agent that comes back.
const AWAY: &str = "You were away from this chat for";

fn code(error: &pb::Error) -> ErrorCode {
    ErrorCode::try_from(error.code).unwrap_or(ErrorCode::Unspecified)
}

/// The blocks of the newest `turn` note of a chat, as texts.
fn turn_note_texts(w: &SwapWorld, chat_id: &str) -> Vec<String> {
    let turn = w.c.notes(chat_id, "turn").pop().expect("a turn note");
    turn["blocks"]
        .as_array()
        .expect("blocks")
        .iter()
        .map(|block| block["text"].as_str().expect("a text").to_string())
        .collect()
}

/// The handoff file of a note, read from the workspace.
fn handoff_file(w: &SwapWorld, note: &Value) -> String {
    let path = note["handoff"].as_str().expect("a path");
    assert!(!path.is_empty(), "the note names a file: {note}");
    std::fs::read_to_string(w.c.folder().join(path)).expect("the handoff file")
}

/// Section 5 rule 2: the places of the warning of a refused resume and of
/// the note `process` of the start after it.
fn refusal_order(w: &SwapWorld, chat_id: &str, name: &str) -> (usize, usize) {
    let text = format!("{name} could not find its session of this chat. It starts a new one, with the whole chat as text.");
    let journal = w.c.journal(chat_id);
    let engine = |at: usize, kind: &str| journal[at].0 == pitwall_agent::Source::Engine && journal[at].1["pitwall"] == kind;
    let warning_at = (0..journal.len())
        .rfind(|at| engine(*at, "notice") && journal[*at].1["text"] == text.as_str())
        .expect("the warning");
    assert_eq!(journal[warning_at].1["level"], "warning");
    assert_eq!(journal[warning_at].1["action"].as_str().unwrap_or(""), "", "no action");
    let process_at = (warning_at..journal.len())
        .find(|at| engine(*at, "process"))
        .expect("the start after it");
    (warning_at, process_at)
}

/// 2.1 rules 1 to 5, each error, and `account` while `next_agent` is set.
#[tokio::test(flavor = "multi_thread")]
async fn e1402_update_chat_with_agent_refuses_in_the_order_of_the_rules() {
    let mut w = SwapWorld::new().await;
    let chat = w.chat("claude").await;

    // 1. No such chat: the text of `update_chat` of today.
    let error = w.change(&new_id(), "codex", None).await.expect_err("no chat");
    assert_eq!(code(&error), ErrorCode::NotFound, "{error:?}");
    assert!(error.message.starts_with("no chat"), "{error:?}");
    // 2. No such agent.
    let error = w.change(&chat.chat_id, "nobody", None).await.expect_err("no agent");
    assert_eq!((code(&error), error.message.as_str()), (ErrorCode::NotFound, "No agent nobody."));
    // 4. With an account or a new session.
    for update in [
        pb::UpdateChat {
            chat_id: chat.chat_id.clone(),
            agent: Some("codex".to_string()),
            account: Some("a".to_string()),
            ..Default::default()
        },
        pb::UpdateChat {
            chat_id: chat.chat_id.clone(),
            agent: Some("codex".to_string()),
            new_session: Some(true),
            ..Default::default()
        },
    ] {
        let error = w.update(update).await.expect_err("an account with the agent");
        assert_eq!(
            (code(&error), error.message.as_str()),
            (ErrorCode::InvalidArgument, "Change the account after the agent changes.")
        );
    }
    // 2 comes before 4.
    let error = w
        .update(pb::UpdateChat {
            chat_id: chat.chat_id.clone(),
            agent: Some("nobody".to_string()),
            account: Some("a".to_string()),
            ..Default::default()
        })
        .await
        .expect_err("no agent");
    assert_eq!(code(&error), ErrorCode::NotFound);
    // 5. The agent of the chat: nothing changes.
    let same = w.change(&chat.chat_id, "claude", None).await.expect("the same agent");
    assert_eq!((same.agent.as_str(), same.next_agent.as_str()), ("claude", ""));
    assert!(w.c.notes(&chat.chat_id, "agent").is_empty());
    assert!(w.c.notes(&chat.chat_id, "notice").is_empty());

    // 3. A nested chat (a chat of `run_agent`), read by a restart.
    let nested = ChatRow {
        chat_id: new_id(),
        title: "nested".to_string(),
        ..w.row(&chat.chat_id)
    };
    w.c.w
        .store
        .lock()
        .expect("lock")
        .insert_chat_with(&nested, &chat.chat_id, &[])
        .expect("a nested chat");
    w.c.w.restart(true).await;
    let error = w.change(&nested.chat_id, "codex", None).await.expect_err("a nested chat");
    assert_eq!(
        (code(&error), error.message.as_str()),
        (ErrorCode::FailedPrecondition, "A nested chat keeps its agent.")
    );
    // 2 comes before 3.
    let error = w.change(&nested.chat_id, "nobody", None).await.expect_err("no agent");
    assert_eq!(code(&error), ErrorCode::NotFound);
}

/// 2.1 rule 6 with a turn that runs: `next_agent`, stored and sent, the
/// pick's model in the row of `chat_session`, `account` refused, a call-off
/// (rule 5) and a second pick; then the change at the end of the turn,
/// before the prompt that waits in the queue, which runs on the new agent
/// with the handoff as the first block of its `turn/start` and the owner's
/// blocks only in its `turn` note. The rows of `chat_session` and
/// `chat_turn`, the note `agent`, the notice and the handoff file.
#[tokio::test(flavor = "multi_thread")]
async fn e1402_a_change_during_a_turn_runs_at_its_end_before_the_queue() {
    let w = SwapWorld::new().await;
    let chat = w.chat("claude").await;
    w.turn(&chat.chat_id, "one", 1).await;
    let first_session = w.row(&chat.chat_id).native_session_id;
    assert!(!first_session.is_empty());

    w.flag("claude-hold", true);
    w.send(&chat.chat_id, &["two"]).await;
    w.lines_of("prompts.jsonl", 2).await;
    let waiting = w.change(&chat.chat_id, "codex", Some("gpt-5.6")).await.expect("a pick");
    assert_eq!((waiting.agent.as_str(), waiting.next_agent.as_str()), ("claude", "codex"));
    w.c.wait_listed(&chat.chat_id, "next_agent on the host stream", |listed| {
        listed.next_agent == "codex"
    })
    .await;
    assert_eq!(w.agents(&chat.chat_id).next_agent, "codex");
    let picked = w.session_of(&chat.chat_id, "codex").expect("the pick's row");
    assert_eq!(
        picked,
        ChatSessionRow {
            chat_id: chat.chat_id.clone(),
            agent: "codex".to_string(),
            model: "gpt-5.6".to_string(),
            ..ChatSessionRow::default()
        }
    );
    let account = pb::UpdateChat {
        chat_id: chat.chat_id.clone(),
        account: Some("a".to_string()),
        ..Default::default()
    };
    let error = w.update(account).await.expect_err("an account while a change waits");
    assert_eq!(
        (code(&error), error.message.as_str()),
        (ErrorCode::FailedPrecondition, "Change the account after the agent changes.")
    );
    // Rule 5 calls the change off; a second pick sets it again.
    let off = w.change(&chat.chat_id, "claude", None).await.expect("called off");
    assert_eq!(off.next_agent, "");
    assert_eq!(w.agents(&chat.chat_id).next_agent, "");
    w.change(&chat.chat_id, "codex", None).await.expect("picked again");
    w.send(&chat.chat_id, &["three"]).await;
    assert!(w.c.notes(&chat.chat_id, "agent").is_empty(), "no change before the end of the turn");

    w.flag("claude-hold", false);
    let events = w.c.turns(&chat.chat_id, 3).await;
    assert_eq!(ended(&events), [pb::TurnStatus::Completed; 3]);
    assert_eq!(w.claude_prompts().len(), 2, "the queued prompt did not go to Claude");
    let turns = w.codex_turns();
    assert_eq!(turns.len(), 1);
    let texts = codex_texts(&turns[0]);
    assert_eq!(texts.len(), 2, "{texts:?}");
    assert!(texts[0].starts_with(NEW_HEAD), "{}", texts[0]);
    assert!(texts[0].contains("> one") && texts[0].contains("> two"), "{}", texts[0]);
    assert_eq!(texts[1], "three");
    assert_eq!(turns[0]["params"]["model"], "gpt-5.6", "the pick's model");
    assert_eq!(turn_note_texts(&w, &chat.chat_id), ["three"], "the owner's blocks only");

    let row = w.row(&chat.chat_id);
    assert_eq!((row.agent.as_str(), row.model.as_str()), ("codex", "gpt-5.6"));
    assert_eq!(w.agents(&chat.chat_id).next_agent, "");
    assert_eq!(w.agents(&chat.chat_id).first_agent, "claude");
    let ids = turn_ids(&events);
    let left = w.session_of(&chat.chat_id, "claude").expect("the row of the agent that left");
    assert_eq!(left.native_session_id, first_session);
    assert_eq!((left.account.as_str(), left.last_turn_id.as_str()), ("a", ids[1].as_str()));
    assert!(left.left_ms > 0);
    let agents: Vec<(String, Option<pb::AgentKind>)> = w
        .turn_agents(&chat.chat_id)
        .into_iter()
        .map(|turn| (turn.agent, turn.kind))
        .collect();
    assert_eq!(
        agents,
        [
            ("claude".to_string(), Some(pb::AgentKind::Claude)),
            ("claude".to_string(), Some(pb::AgentKind::Claude)),
            ("codex".to_string(), Some(pb::AgentKind::Codex)),
        ]
    );

    let notes = w.c.notes(&chat.chat_id, "agent");
    assert_eq!(notes.len(), 1);
    let note = &notes[0];
    let file = format!(".context/handoff/{}-1.md", chat.chat_id);
    assert_eq!(
        (
            note["from"].as_str(),
            note["from_kind"].as_str(),
            note["to"].as_str(),
            note["kind"].as_str(),
            note["name"].as_str(),
            note["model"].as_str(),
        ),
        (
            Some("claude"),
            Some("claude"),
            Some("codex"),
            Some("codex"),
            Some("Codex"),
            Some("gpt-5.6")
        )
    );
    assert_eq!(
        (
            note["resume"].as_bool(),
            note["turns"].as_u64(),
            note["handoff"].as_str(),
            note["processes"].as_u64()
        ),
        (Some(false), Some(2), Some(file.as_str()), Some(1))
    );
    let text = handoff_file(&w, note);
    assert!(text.starts_with(NEW_HEAD) && text.contains(&file), "{text}");
    let meta = std::fs::metadata(w.c.folder().join(&file)).expect("the file");
    assert_eq!(meta.permissions().mode() & 0o777, 0o600);
    let folder = std::fs::metadata(w.handoff_folder()).expect("the folder");
    assert_eq!(folder.permissions().mode() & 0o777, 0o700);
    let changed = changed_notices(&events);
    assert_eq!(changed.len(), 1);
    assert_eq!(
        (changed[0].level(), changed[0].subject.as_str()),
        (pb::NoticeLevel::Info, file.as_str())
    );
    assert!(changed[0].text.starts_with("Codex"), "{}", changed[0].text);
    // The change came after the end of the turn of Claude and before the
    // turn of Codex.
    let at = |what: &dyn Fn(&pb::AgentEvent) -> bool| events.iter().position(what).expect("the event");
    let changed_at = at(&|event| matches!(&event.body, Some(EventBody::Notice(notice)) if notice.action == "agent_changed"));
    let second_end = events
        .iter()
        .enumerate()
        .filter(|(_, event)| turn_completed(event).is_some())
        .nth(1)
        .map(|(at, _)| at)
        .expect("the end of the second turn");
    let third_start = at(&|event| matches!(event.body, Some(EventBody::TurnStarted(_))) && event.turn_id == ids[2]);
    assert!(second_end < changed_at && changed_at < third_start);
    assert_eq!(w.c.listed(&chat.chat_id).next_agent, "");
    w.c.w.engine.stop_agents().await;
}

/// 2.1 rule 6 with no process (the change before the answer, with no
/// handoff in a chat with no turn), then with an idle process (stopped now),
/// and the line of a plain ACP agent: the start instruction of a new
/// session, then the handoff, then the owner's blocks.
#[tokio::test(flavor = "multi_thread")]
async fn e1402_a_change_with_no_process_and_with_an_idle_process() {
    let w = SwapWorld::new().await;
    let chat = w.chat("codex").await;
    let now = w.change(&chat.chat_id, "claude", None).await.expect("a change with no process");
    assert_eq!((now.agent.as_str(), now.next_agent.as_str()), ("claude", ""));
    assert_eq!(now.state(), pb::SessionState::Exited);
    let notes = w.c.notes(&chat.chat_id, "agent");
    assert_eq!(notes.len(), 1);
    assert_eq!((notes[0]["turns"].as_u64(), notes[0]["handoff"].as_str()), (Some(0), Some("")));
    assert!(!w.handoff_folder().exists(), "no turn, no file");
    assert_eq!(w.agents(&chat.chat_id).first_agent, "codex");
    let left = w.session_of(&chat.chat_id, "codex").expect("its row");
    assert_eq!((left.native_session_id.as_str(), left.last_turn_id.as_str()), ("", ""));

    let events = w.turn(&chat.chat_id, "one", 1).await;
    let prompts = w.claude_prompts();
    assert_eq!(claude_texts(&prompts[0]), ["one"], "no handoff with 0 turns");
    assert!(
        notices(&events).iter().any(|notice| notice.text == "Claude Code from here."),
        "{:?}",
        notices(&events)
    );
    // A live idle process: the change waits for its end, which is now.
    let picked = w.change(&chat.chat_id, PLAIN, None).await.expect("a pick");
    assert_eq!(picked.next_agent, PLAIN);
    w.on_agent(&chat.chat_id, PLAIN).await;
    assert_eq!(w.c.notes(&chat.chat_id, "exit")[0]["reason"], "stopped");
    w.c.wait_listed(&chat.chat_id, "the new agent listed", |listed| {
        listed.agent == PLAIN && listed.next_agent.is_empty()
    })
    .await;
    w.turn(&chat.chat_id, "two", 2).await;
    let prompts = w.acp_prompts();
    assert_eq!(prompts.len(), 1);
    let texts = acp_texts(&prompts[0]);
    assert_eq!(texts.len(), 3, "{texts:?}");
    assert!(texts[0].starts_with("<pitwall>"), "the start instruction first: {}", texts[0]);
    assert!(texts[1].starts_with(NEW_HEAD) && texts[1].contains("> one"), "{}", texts[1]);
    assert_eq!(texts[2], "two");
    assert_eq!(turn_note_texts(&w, &chat.chat_id), ["two"]);
    // The sent record holds the handoff too: that is where it is.
    let sent = w.c.sent_requests(&chat.chat_id, "session/prompt");
    assert!(
        sent[0]["params"]["prompt"][1]["text"]
            .as_str()
            .is_some_and(|text| text.starts_with(NEW_HEAD))
    );
    w.c.w.engine.stop_agents().await;
}

/// 4.4 rule 4: a prompt whose first text block starts with `/` (after
/// spaces) gets no handoff; the next turn gets it. And a second change
/// before any turn: the new agent gets its own handoff (rule 6).
#[tokio::test(flavor = "multi_thread")]
async fn e1402_a_slash_prompt_leaves_the_handoff_to_the_next_turn() {
    let w = SwapWorld::new().await;
    let chat = w.chat("claude").await;
    w.turn(&chat.chat_id, "one", 1).await;
    w.change(&chat.chat_id, PLAIN, None).await.expect("a pick");
    w.on_agent(&chat.chat_id, PLAIN).await;
    // A second change before any turn of the plain agent.
    w.change(&chat.chat_id, "codex", None).await.expect("a second change");
    let notes = w.c.notes(&chat.chat_id, "agent");
    assert_eq!(notes.len(), 2);
    assert_eq!(notes[1]["turns"], 1);
    assert_eq!(notes[1]["handoff"], format!(".context/handoff/{}-2.md", chat.chat_id));
    w.turn(&chat.chat_id, "  /status", 2).await;
    assert_eq!(codex_texts(&w.codex_turns()[0]), ["  /status"]);
    w.turn(&chat.chat_id, "two", 3).await;
    let texts = codex_texts(&w.codex_turns()[1]);
    assert_eq!(texts.len(), 2, "{texts:?}");
    assert!(texts[0].starts_with(NEW_HEAD) && texts[0].contains("> one"), "{}", texts[0]);
    assert!(!texts[0].contains("/status"), "the range ends at its note: {}", texts[0]);
    assert_eq!(texts[1], "two");
    // Used up: the turn after has none.
    w.turn(&chat.chat_id, "three", 4).await;
    assert_eq!(codex_texts(&w.codex_turns()[2]), ["three"]);
    w.c.w.engine.stop_agents().await;
}

/// Section 5 rule 1 and 4.1: an agent that comes back resumes its own
/// session on its account, with the handoff of the turns since it left;
/// and Claude, Codex, Claude in one chat.
#[tokio::test(flavor = "multi_thread")]
async fn e1402_an_agent_that_comes_back_resumes_with_the_turns_it_missed() {
    let w = SwapWorld::new().await;
    let chat = w.chat("claude").await;
    w.turn(&chat.chat_id, "one", 1).await;
    let claude_session = w.row(&chat.chat_id).native_session_id;
    w.change(&chat.chat_id, "codex", None).await.expect("to Codex");
    w.on_agent(&chat.chat_id, "codex").await;
    w.turn(&chat.chat_id, "two", 2).await;
    let thread = w.row(&chat.chat_id).native_session_id;
    w.change(&chat.chat_id, "claude", None).await.expect("back to Claude");
    w.on_agent(&chat.chat_id, "claude").await;
    let notes = w.c.notes(&chat.chat_id, "agent");
    assert_eq!((notes[1]["resume"].as_bool(), notes[1]["turns"].as_u64()), (Some(true), Some(1)));
    assert_eq!(w.row(&chat.chat_id).native_session_id, claude_session);
    assert_eq!(w.session_of(&chat.chat_id, "codex").expect("its row").native_session_id, thread);
    w.turn(&chat.chat_id, "three", 3).await;
    let starts = w.claude_starts();
    let argv: Vec<String> = starts.last().expect("a start")["argv"]
        .as_array()
        .expect("argv")
        .iter()
        .map(|arg| arg.as_str().expect("text").to_string())
        .collect();
    let at = argv.iter().position(|arg| arg == "--resume").expect("--resume");
    assert_eq!(argv[at + 1], claude_session);
    let prompts = w.claude_prompts();
    assert_eq!(prompts.len(), 2);
    assert_eq!(prompts[1]["session"], claude_session.as_str());
    let texts = claude_texts(&prompts[1]);
    assert_eq!(texts.len(), 2, "{texts:?}");
    assert!(texts[0].contains(AWAY), "{}", texts[0]);
    assert!(
        texts[0].contains("> two") && !texts[0].contains("> one"),
        "only the missed turn: {}",
        texts[0]
    );
    assert_eq!(texts[1], "three");
    // Codex comes back too, on its thread.
    w.change(&chat.chat_id, "codex", None).await.expect("to Codex again");
    w.on_agent(&chat.chat_id, "codex").await;
    w.turn(&chat.chat_id, "four", 4).await;
    let turns = w.codex_turns();
    assert_eq!(turns[1]["thread"], thread.as_str());
    let texts = codex_texts(&turns[1]);
    assert!(texts[0].contains(AWAY) && texts[0].contains("> three") && !texts[0].contains("> two"));
    let resumed = w
        .codex_received()
        .into_iter()
        .filter(|line| line["method"] == "thread/resume")
        .count();
    assert_eq!(resumed, 1);
    w.c.w.engine.stop_agents().await;
}

/// Section 5 rule 2: a resume that Codex refuses inside its handshake, in a
/// chat with a note `agent`: no notice `new_session`; the second note comes
/// after the note `exit`, from and to Codex, with no resume and the whole
/// chat; the session is empty in both rows; then a restart before the turn,
/// which still gets the whole chat, and never the refused session.
#[tokio::test(flavor = "multi_thread")]
async fn e1402_a_refused_resume_starts_a_new_session_with_the_whole_chat() {
    let mut w = SwapWorld::new().await;
    let chat = w.chat("codex").await;
    w.turn(&chat.chat_id, "one", 1).await;
    let refused = w.row(&chat.chat_id).native_session_id;
    w.change(&chat.chat_id, "claude", None).await.expect("to Claude");
    w.on_agent(&chat.chat_id, "claude").await;
    w.turn(&chat.chat_id, "two", 2).await;
    w.change(&chat.chat_id, "codex", None).await.expect("back to Codex");
    w.on_agent(&chat.chat_id, "codex").await;
    // The refusal is taken once; the next process ends at `initialize`.
    w.flag("codex-refuse", true);
    w.flag("die-init", true);
    w.send(&chat.chat_id, &["three"]).await;
    let notes = w.agent_notes(&chat.chat_id, 3).await;
    let second = &notes[2];
    assert_eq!(
        (
            second["from"].as_str(),
            second["to"].as_str(),
            second["resume"].as_bool(),
            second["turns"].as_u64()
        ),
        (Some("codex"), Some("codex"), Some(false), Some(2))
    );
    assert_eq!(second["handoff"], format!(".context/handoff/{}-3.md", chat.chat_id));
    // The new start ended at `initialize`: its note `process` is there.
    w.c.notice(&chat.chat_id, "ended before it answered").await;
    let journal = w.c.journal(&chat.chat_id);
    let second_at = journal
        .iter()
        .rposition(|(source, note)| *source == pitwall_agent::Source::Engine && note["pitwall"] == "agent")
        .expect("the note");
    let resume_at = journal
        .iter()
        .rposition(|(source, line)| *source == pitwall_agent::Source::Sent && line["method"] == "thread/resume")
        .expect("the resume");
    assert!(resume_at < second_at, "the note after the refusal");
    let exits_between = journal[resume_at..second_at]
        .iter()
        .filter(|(source, note)| *source == pitwall_agent::Source::Engine && note["pitwall"] == "exit")
        .count();
    assert_eq!(exits_between, 1, "the second note after the note `exit` of the refused process");
    let events =
        w.c.wait(&chat.chat_id, "the start that ends", |events| {
            notices(events)
                .iter()
                .any(|notice| notice.text.contains("ended before it answered"))
        })
        .await;
    assert!(notices(&events).iter().all(|notice| notice.action != "new_session"));
    let (warning_at, process_at) = refusal_order(&w, &chat.chat_id, "Codex");
    assert!(
        resume_at < warning_at && warning_at < second_at && second_at < process_at,
        "the refusal, the warning, the note, the new start: {resume_at} {warning_at} {second_at} {process_at}"
    );
    // The process of the new start never had a session: both rows are empty.
    assert_eq!(w.session_of(&chat.chat_id, "codex").expect("its row").native_session_id, "");
    assert_eq!(w.row(&chat.chat_id).native_session_id, "");
    assert_eq!(journal[process_at].1["resume"], false, "the new start resumes nothing");

    // A restart before the turn.
    w.c.w.restart(true).await;
    assert_eq!(w.row(&chat.chat_id).native_session_id, "", "the refused session never comes back");
    w.c.retry(&chat.chat_id).await;
    w.c.turns(&chat.chat_id, 3).await;
    let turns = w.codex_turns();
    let last = turns.last().expect("the turn");
    let texts = codex_texts(last);
    assert!(texts[0].starts_with(NEW_HEAD), "{}", texts[0]);
    assert!(texts[0].contains("> one") && texts[0].contains("> two"), "{}", texts[0]);
    assert_eq!(texts[1], "three");
    assert_ne!(last["thread"], refused.as_str());
    let resumes: Vec<Value> = w
        .codex_received()
        .into_iter()
        .filter(|line| line["method"] == "thread/resume")
        .collect();
    assert_eq!(resumes.len(), 1, "the refused session never comes back: {resumes:?}");
    assert_ne!(w.row(&chat.chat_id).native_session_id, refused);
    w.c.w.engine.stop_agents().await;
}

/// Section 5 rule 2 for a plain ACP agent: `session/resume` refused.
#[tokio::test(flavor = "multi_thread")]
async fn e1402_a_refused_resume_of_an_acp_agent() {
    let w = SwapWorld::new().await;
    let chat = w.chat(PLAIN).await;
    w.turn(&chat.chat_id, "one", 1).await;
    w.change(&chat.chat_id, "claude", None).await.expect("to Claude");
    w.on_agent(&chat.chat_id, "claude").await;
    w.turn(&chat.chat_id, "two", 2).await;
    w.change(&chat.chat_id, PLAIN, None).await.expect("back");
    w.on_agent(&chat.chat_id, PLAIN).await;
    let refused = w.row(&chat.chat_id).native_session_id;
    assert!(!refused.is_empty());
    w.flag("acp-refuse", true);
    w.turn(&chat.chat_id, "three", 3).await;
    let prompts = w.acp_prompts();
    let last = prompts.last().expect("the prompt");
    let texts = acp_texts(last);
    // A new session of a plain agent: the instruction, the whole chat, the prompt.
    assert!(texts[0].starts_with("<pitwall>"), "{texts:?}");
    assert!(texts[1].starts_with(NEW_HEAD), "{}", texts[1]);
    assert!(
        texts[1].contains("> one") && texts[1].contains("> two"),
        "the whole chat: {}",
        texts[1]
    );
    assert_eq!(texts[2], "three");
    assert_ne!(last["session"], refused.as_str());
    let events = w.c.events(&chat.chat_id).await;
    assert!(notices(&events).iter().all(|notice| notice.action != "new_session"));
    let notes = w.c.notes(&chat.chat_id, "agent");
    assert_eq!(notes.len(), 3);
    assert_eq!(
        (
            notes[2]["from"].as_str(),
            notes[2]["to"].as_str(),
            notes[2]["resume"].as_bool(),
            notes[2]["turns"].as_u64()
        ),
        (Some(PLAIN), Some(PLAIN), Some(false), Some(2))
    );
    let note_at = w
        .place(&chat.chat_id, |source, note| {
            source == pitwall_agent::Source::Engine && note["pitwall"] == "agent"
        })
        .expect("the note");
    let resume_at = w
        .place(&chat.chat_id, |source, line| {
            source == pitwall_agent::Source::Sent && line["method"] == "session/resume"
        })
        .expect("the refused resume");
    let (warning_at, process_at) = refusal_order(&w, &chat.chat_id, "Plain");
    assert!(resume_at < warning_at && warning_at < note_at && note_at < process_at);
    let journal = w.c.journal(&chat.chat_id);
    let exits = journal[resume_at..note_at]
        .iter()
        .filter(|(source, note)| *source == pitwall_agent::Source::Engine && note["pitwall"] == "exit")
        .count();
    assert_eq!(exits, 1, "the note after the note `exit` of the refused process");
    assert_eq!(journal[process_at].1["resume"], false);
    assert_eq!(w.session_of(&chat.chat_id, PLAIN).expect("its row").native_session_id, "");
    assert_ne!(w.row(&chat.chat_id).native_session_id, refused);
    let resumes = w
        .acp_received()
        .into_iter()
        .filter(|line| line["method"] == "session/resume")
        .count();
    assert_eq!(resumes, 1, "the refused session never comes back");
    w.c.w.engine.stop_agents().await;
}

/// 2.4: a turn that ends at a limit while `next_agent` is set: no change of
/// account, the note `limit_wait`, and the turn continues on the new agent
/// at once, with the same prompt (it made no item).
#[tokio::test(flavor = "multi_thread")]
async fn e1402_a_limit_with_a_change_waiting_continues_on_the_new_agent() {
    let w = SwapWorld::new().await;
    let chat = w.chat("codex").await;
    w.flag("codex-hold", true);
    w.flag("limit", true);
    w.send(&chat.chat_id, &["one"]).await;
    w.lines_of("codex-turns.jsonl", 1).await;
    w.change(&chat.chat_id, "claude", None).await.expect("a pick");
    w.flag("codex-hold", false);
    let events = w.c.turns(&chat.chat_id, 2).await;
    let limits: Vec<bool> = events.iter().filter_map(turn_completed).map(|ended| ended.limit).collect();
    assert_eq!(limits, [true, false]);
    assert!(w.c.notes(&chat.chat_id, "account").is_empty(), "no change of account");
    assert_eq!(w.c.notes(&chat.chat_id, "limit_wait").len(), 1);
    let prompts = w.claude_prompts();
    assert_eq!(prompts.len(), 1);
    let texts = claude_texts(&prompts[0]);
    assert!(texts[0].starts_with(NEW_HEAD), "{}", texts[0]);
    assert_eq!(texts[1], "one");
    assert_eq!(w.row(&chat.chat_id).agent, "claude");
    w.c.w.engine.stop_agents().await;
}

/// 2.2 step 3: a chat in `LIMIT_WAIT` changed from the menu, with its
/// process alive and then with none after a restart: the turn starts again
/// on the new agent at once, and its prompt is delivered once.
#[tokio::test(flavor = "multi_thread")]
async fn e1402_a_chat_that_waits_at_a_limit_continues_on_the_new_agent() {
    let mut w = SwapWorld::new().await;
    for live in [true, false] {
        let chat = w.chat("codex").await;
        w.flag("limit", true);
        w.turn(&chat.chat_id, "one", 1).await;
        w.c.wait_listed(&chat.chat_id, "the wait", |listed| listed.state() == pb::SessionState::LimitWait)
            .await;
        if !live {
            w.c.w.restart(true).await;
        }
        let before = w.claude_prompts().len();
        w.change(&chat.chat_id, "claude", None).await.expect("a pick");
        let events = w.c.turns(&chat.chat_id, 2).await;
        assert_eq!(ended(&events).len(), 2);
        let prompts = w.claude_prompts();
        assert_eq!(prompts.len(), before + 1, "once");
        assert_eq!(claude_texts(&prompts[before]).last().map(String::as_str), Some("one"));
        tokio::time::sleep(Duration::from_millis(500)).await;
        assert_eq!(w.claude_prompts().len(), before + 1, "the prompt of step 3 is delivered once");
        let delivered =
            w.c.notes(&chat.chat_id, "turn")
                .iter()
                .filter(|turn| turn["blocks"][0]["text"] == "one")
                .count();
        assert_eq!(delivered, 2, "the limit turn and its one start again");
        assert_eq!(w.c.listed(&chat.chat_id).queued, 0);
    }
    w.c.w.engine.stop_agents().await;
}

/// 2.5 rule 2: a restart with `next_agent` set changes the agent at the
/// open; and a restart between the change and the next turn: the handoff
/// still goes (4.4 rule 2).
#[tokio::test(flavor = "multi_thread")]
async fn e1402_a_restart_with_a_change_waiting_and_before_the_next_turn() {
    let mut w = SwapWorld::new().await;
    let chat = w.chat("claude").await;
    w.turn(&chat.chat_id, "one", 1).await;
    w.flag("claude-hold", true);
    w.send(&chat.chat_id, &["two"]).await;
    w.lines_of("prompts.jsonl", 2).await;
    let pick = pb::UpdateChat {
        chat_id: chat.chat_id.clone(),
        agent: Some("codex".to_string()),
        model: Some("gpt-5.6".to_string()),
        effort: Some("high".to_string()),
        ..Default::default()
    };
    w.update(pick).await.expect("a pick");
    assert_eq!(w.agents(&chat.chat_id).next_agent, "codex");
    // A kill: the turn never ended. Its process stays held, silent, to the
    // end of the test, so the engine of before writes nothing more.
    w.c.w.restart(false).await;
    let row = w.row(&chat.chat_id);
    assert_eq!(
        (row.agent.as_str(), row.model.as_str(), row.effort.as_str()),
        ("codex", "gpt-5.6", "high"),
        "the pick held across the restart"
    );
    assert_eq!(w.agents(&chat.chat_id).next_agent, "");
    assert_eq!(w.c.listed(&chat.chat_id).agent, "codex");
    assert_eq!(w.c.notes(&chat.chat_id, "agent").len(), 1);
    // A restart between the change and the next turn.
    w.c.w.restart(true).await;
    w.turn(&chat.chat_id, "three", 3).await;
    let texts = codex_texts(&w.codex_turns()[0]);
    assert!(texts[0].starts_with(NEW_HEAD) && texts[0].contains("> one"), "{}", texts[0]);
    assert_eq!(texts[1], "three");
    w.c.w.engine.stop_agents().await;
}

/// 3.3 rule 4: the session of the chat row after a reread. Claude, then
/// Codex with a turn (its own thread), then Claude with no turn between
/// (its row of `chat_session`, never the thread of Codex). A cut reads the
/// journal from its start.
#[tokio::test(flavor = "multi_thread")]
async fn e1402_the_session_after_a_reread_is_the_one_of_the_agent_of_now() {
    let mut w = SwapWorld::new().await;
    let chat = w.chat("claude").await;
    w.turn(&chat.chat_id, "one", 1).await;
    let claude_session = w.row(&chat.chat_id).native_session_id;
    w.change(&chat.chat_id, "codex", None).await.expect("to Codex");
    w.on_agent(&chat.chat_id, "codex").await;
    w.turn(&chat.chat_id, "two", 2).await;
    let thread = w.row(&chat.chat_id).native_session_id;
    assert_ne!(thread, claude_session);
    w.c.w.restart(true).await;
    assert_eq!(w.row(&chat.chat_id).native_session_id, thread);
    w.change(&chat.chat_id, "claude", None).await.expect("back to Claude");
    w.on_agent(&chat.chat_id, "claude").await;
    w.c.w.restart(true).await;
    assert_eq!(w.row(&chat.chat_id).native_session_id, claude_session);
    // Again from the start of the journal: a row of `chat_turn` of another
    // decoder version makes every row go.
    let mut row = w.row_of_newest_turn(&chat.chat_id);
    row.turn_no += 1;
    row.decoder_version = 0;
    row.turn_id = new_id();
    w.c.w.store.lock().expect("lock").insert_chat_turn(&row).expect("a stale row");
    w.c.w.restart(true).await;
    assert_eq!(w.row(&chat.chat_id).native_session_id, claude_session);
    // The rows were made again, each with the agent and the kind of its turn.
    let kinds: Vec<Option<pb::AgentKind>> = w.turn_agents(&chat.chat_id).into_iter().map(|turn| turn.kind).collect();
    assert_eq!(kinds, [Some(pb::AgentKind::Claude), Some(pb::AgentKind::Codex)]);
    w.c.w.engine.stop_agents().await;
}

/// 3.4: the epoch is the sum of the versions of the kinds of the chat; a
/// client of before gets `NEW_EPOCH` once; going back to a kind of the chat
/// changes nothing.
#[tokio::test(flavor = "multi_thread")]
async fn e1402_the_epoch_sums_the_kinds_of_the_chat() {
    let w = SwapWorld::new().await;
    let chat = w.chat("claude").await;
    w.turn(&chat.chat_id, "one", 1).await;
    let watch = |position: Option<pb::Position>| Upper::watch_session(&w.c.w.engine, chat.chat_id.clone(), position, false);
    let claude = pitwall_agent::decode::decoder_version(pitwall_agent::decode::AgentKind::Claude);
    let codex = pitwall_agent::decode::decoder_version(pitwall_agent::decode::AgentKind::Codex);
    let first = watch(None).await.expect("subscribe").epoch;
    assert_eq!(first, claude * 65_536);
    let at = w.row(&chat.chat_id).last_seq;
    w.change(&chat.chat_id, "codex", None).await.expect("to Codex");
    w.on_agent(&chat.chat_id, "codex").await;
    let now = watch(None).await.expect("subscribe").epoch;
    assert_eq!(now, (claude + codex) * 65_536);
    let old = watch(Some(pb::Position { epoch: first, at })).await.expect("subscribe");
    assert_eq!(old.reset.map(|(reason, _)| reason), Some(pb::ResetReason::NewEpoch));
    w.turn(&chat.chat_id, "two", 2).await;
    w.change(&chat.chat_id, "claude", None).await.expect("back to Claude");
    w.on_agent(&chat.chat_id, "claude").await;
    assert_eq!(watch(None).await.expect("subscribe").epoch, (claude + codex) * 65_536);
    w.c.w.engine.stop_agents().await;
}

/// 3.5: the usage rows of each turn take its agent, its kind and the account
/// of its process, live and after `rebuild-usage`; with two agents and two
/// accounts.
#[tokio::test(flavor = "multi_thread")]
async fn e1402_usage_of_each_turn_after_a_rebuild() {
    let w = SwapWorld::new().await;
    let mut organization = w.c.w.store.lock().expect("lock").first_organization().expect("read");
    organization.accounts.push(pb::AgentAccount {
        account_id: new_id(),
        agent: "claude".to_string(),
        name: "b".to_string(),
    });
    let update = Body::UpdateOrganization(pb::UpdateOrganization {
        organization: Some(organization),
    });
    assert!(w.c.run(update).await.is_ok());
    let chat = w.chat("claude").await;
    assert_eq!(chat.account, "b");
    w.turn(&chat.chat_id, "one", 1).await;
    w.change(&chat.chat_id, "codex", None).await.expect("to Codex");
    w.on_agent(&chat.chat_id, "codex").await;
    assert_eq!(w.row(&chat.chat_id).account, "a");
    w.turn(&chat.chat_id, "two", 2).await;
    let rows = |w: &SwapWorld| -> Vec<(String, String)> {
        let store = w.c.w.store.lock().expect("lock");
        let mut rows: Vec<(u64, String, String)> = store
            .usage_turns_of(&chat.chat_id)
            .expect("read")
            .into_iter()
            .map(|row| (row.ts_ms, row.agent, row.account))
            .collect();
        rows.sort();
        rows.into_iter().map(|(_, agent, account)| (agent, account)).collect()
    };
    let live = rows(&w);
    assert_eq!(
        live,
        [("claude".to_string(), "b".to_string()), ("codex".to_string(), "a".to_string())]
    );
    let paths = Paths::new(w.c.w.top.join("root"));
    {
        let store = w.c.w.store.lock().expect("lock");
        store.delete_usage_of_chat(&chat.chat_id).expect("clear");
        assert!(store.usage_turns_of(&chat.chat_id).expect("read").is_empty());
        pitwall_work::chats::rebuild_usage(&store, &paths, &chat.chat_id).expect("rebuild");
    }
    assert_eq!(rows(&w), live, "the agent and the account of each turn, not of the chat now");
    w.c.w.engine.stop_agents().await;
}

/// Section 0: `remove_agent` refuses an entry that a chat used (its
/// `first_agent` or a row of `chat_session`, not its agent of now), and
/// takes one whose only chat was deleted with its workspace.
#[tokio::test(flavor = "multi_thread")]
async fn e1402_remove_agent_counts_every_chat_that_used_it() {
    let w = SwapWorld::new().await;
    let entry = pb::Agent {
        agent_id: "other".to_string(),
        kind: pb::AgentKind::Acp as i32,
        name: "Other".to_string(),
        command: vec!["plain-acp".to_string()],
        ..Default::default()
    };
    let upsert = Body::UpsertAgent(pb::UpsertAgent { agent: Some(entry) });
    assert!(matches!(w.c.run(upsert).await, Ok(Outcome::Agent(_))));
    // One chat names it only as its first agent, another only in a row of
    // `chat_session` (a pick that waited).
    let claude = w.chat("claude").await;
    let only_first = ChatRow {
        chat_id: new_id(),
        ..w.row(&claude.chat_id)
    };
    let only_session = ChatRow {
        chat_id: new_id(),
        ..w.row(&claude.chat_id)
    };
    {
        let store = w.c.w.store.lock().expect("lock");
        for row in [&only_first, &only_session] {
            store.insert_chat(row).expect("a chat");
        }
        store.set_first_agent(&only_first.chat_id, "other").expect("first agent");
        store.set_first_agent(&only_session.chat_id, "claude").expect("first agent");
        store
            .put_chat_session(&ChatSessionRow {
                chat_id: only_session.chat_id.clone(),
                agent: "other".to_string(),
                ..ChatSessionRow::default()
            })
            .expect("a row");
    }
    let remove = || {
        Body::RemoveAgent(pb::RemoveAgent {
            agent_id: "other".to_string(),
        })
    };
    let error = w.c.run(remove()).await.expect_err("used");
    assert_eq!(code(&error), ErrorCode::FailedPrecondition, "{error:?}");
    assert!(error.message.contains("used by 2 chats"), "{error:?}");
    // Its chats go with their workspace.
    w.c.w
        .store
        .lock()
        .expect("lock")
        .delete_workspace_rows(&w.c.workspace.workspace_id, &new_id(), 9)
        .expect("delete");
    assert!(matches!(w.c.run(remove()).await, Ok(Outcome::Done(_))));
}

/// 4.4 rule 1: a `.context/handoff` that is a link is never written
/// through: the warning, a note with no file, and the change goes on.
#[tokio::test(flavor = "multi_thread")]
async fn e1402_a_handoff_folder_that_is_a_link_is_not_written() {
    let w = SwapWorld::new().await;
    let chat = w.chat("claude").await;
    w.turn(&chat.chat_id, "one", 1).await;
    let outside = w.c.w.top.join("outside");
    std::fs::create_dir_all(&outside).expect("a folder");
    std::fs::create_dir_all(w.c.folder().join(".context")).expect(".context");
    std::os::unix::fs::symlink(&outside, w.handoff_folder()).expect("a link");
    w.change(&chat.chat_id, "codex", None).await.expect("to Codex");
    w.on_agent(&chat.chat_id, "codex").await;
    assert!(
        std::fs::read_dir(&outside).expect("read").next().is_none(),
        "nothing written through the link"
    );
    let notes = w.c.notes(&chat.chat_id, "agent");
    assert_eq!((notes[0]["handoff"].as_str(), notes[0]["turns"].as_u64()), (Some(""), Some(1)));
    let events = w.c.events(&chat.chat_id).await;
    let warning = notices(&events)
        .into_iter()
        .find(|notice| notice.text.starts_with("The handoff file could not be written:"))
        .expect("the warning");
    assert_eq!(warning.level(), pb::NoticeLevel::Warning);
    assert!(warning.text.contains(".context/handoff is a link"), "{}", warning.text);
    assert!(changed_notices(&events)[0].subject.is_empty());
    // The prompt still has the handoff.
    w.turn(&chat.chat_id, "two", 2).await;
    assert!(codex_texts(&w.codex_turns()[0])[0].starts_with(NEW_HEAD));
    w.c.w.engine.stop_agents().await;
}

/// The protocol rules: a client of protocol 1 gets the notice as it is, a
/// line of text whose action it does not know, and the result of
/// `read_events` is not rewritten for it.
#[tokio::test(flavor = "multi_thread")]
async fn e1402_a_client_of_protocol_1_gets_the_notice_as_text() {
    let w = SwapWorld::new().await;
    let chat = w.chat("claude").await;
    w.turn(&chat.chat_id, "one", 1).await;
    w.change(&chat.chat_id, "codex", None).await.expect("to Codex");
    w.on_agent(&chat.chat_id, "codex").await;
    let events = w.c.events(&chat.chat_id).await;
    let mut event = events
        .iter()
        .find(|event| matches!(&event.body, Some(EventBody::Notice(notice)) if notice.action == "agent_changed"))
        .expect("the notice")
        .clone();
    let before = event.clone();
    pitwall_net::version::rewrite_agent_event(1, &mut event);
    assert_eq!(event, before);
    let Some(EventBody::Notice(notice)) = &event.body else {
        panic!("a notice");
    };
    assert!(!notice.text.is_empty());
    let read = Body::ReadEvents(pb::ReadEvents {
        chat_id: chat.chat_id.clone(),
        before_seq: w.row(&chat.chat_id).last_seq + 1,
    });
    let mut result = pb::CommandResult {
        result: Some(w.c.run(read).await.expect("read_events")),
        ..Default::default()
    };
    let kept = result.clone();
    pitwall_net::version::rewrite_result(1, &mut result);
    assert_eq!(result, kept);
    // `update_chat` is a command of protocol 1; a client of it never sends `agent`.
    let command = pb::Command {
        command_id: new_id(),
        body: Some(Body::UpdateChat(pb::UpdateChat {
            chat_id: chat.chat_id.clone(),
            title: Some("t".to_string()),
            ..Default::default()
        })),
    };
    assert!(pitwall_net::version::check_command(1, &command).is_ok());
}

/// Waits until a file of the stand-ins is there.
async fn file_there(w: &SwapWorld, name: &str) {
    let deadline = std::time::Instant::now() + Duration::from_secs(60);
    while !w.c.bin.join(name).exists() {
        assert!(std::time::Instant::now() < deadline, "never: {name}");
        tokio::time::sleep(Duration::from_millis(10)).await;
    }
}

/// 2.4 with a second account of Codex free, so that the automatic change of
/// account (CONTRACTS-6.md 9.2) could run: with `next_agent` set it does not;
/// the note `limit_wait` comes before the note `agent`, and the turn goes on
/// on the new agent with the same prompt.
#[tokio::test(flavor = "multi_thread")]
async fn e1402_a_limit_with_another_account_free_and_a_change_waiting() {
    let w = SwapWorld::new().await;
    w.accounts(&[("codex", "b"), ("codex", "c")]).await;
    let chat = w.chat("codex").await;
    assert_eq!(chat.account, "b");
    w.flag("codex-hold", true);
    w.flag("limit", true);
    w.send(&chat.chat_id, &["one"]).await;
    w.lines_of("codex-turns.jsonl", 1).await;
    w.change(&chat.chat_id, "claude", None).await.expect("a pick");
    w.flag("codex-hold", false);
    w.c.turns(&chat.chat_id, 2).await;
    assert!(w.c.notes(&chat.chat_id, "account").is_empty(), "no change of account");
    let engine = |kind: &'static str| {
        move |source: pitwall_agent::Source, note: &Value| source == pitwall_agent::Source::Engine && note["pitwall"] == kind
    };
    let wait_at = w.place(&chat.chat_id, engine("limit_wait")).expect("the note limit_wait");
    let agent_at = w.place(&chat.chat_id, engine("agent")).expect("the note agent");
    assert!(wait_at < agent_at, "limit_wait before agent");
    assert_eq!(claude_texts(&w.claude_prompts()[0]).last().map(String::as_str), Some("one"));
    assert_eq!(w.session_of(&chat.chat_id, "codex").expect("its row").account, "b");
    w.c.w.engine.stop_agents().await;
}

/// 2.1 rule 6 and 2.4 (review, finding 1): the automatic change of account
/// began at a limit (its process is being stopped, the prompt of the limit
/// waits in memory, no note `limit_wait`), and the owner picks another agent
/// before the process ended. The change of account is dropped, and the turn
/// goes on on the new agent at once, once, with the prompt of the limit.
#[tokio::test(flavor = "multi_thread")]
async fn e1402_a_pick_while_the_account_changes_at_a_limit_continues_on_the_new_agent() {
    let w = SwapWorld::new().await;
    w.accounts(&[("codex", "b"), ("codex", "c")]).await;
    let chat = w.chat("codex").await;
    w.flag("limit", true);
    w.flag("exit-hold", true);
    w.send(&chat.chat_id, &["one"]).await;
    // The engine stops the process for the change of account: it holds at its end.
    file_there(&w, "eof").await;
    assert!(w.c.notes(&chat.chat_id, "limit_wait").is_empty());
    let picked = w.change(&chat.chat_id, "claude", None).await.expect("a pick");
    assert_eq!(picked.next_agent, "claude");
    w.flag("exit-hold", false);
    w.c.turns(&chat.chat_id, 2).await;
    assert!(w.c.notes(&chat.chat_id, "account").is_empty(), "the change of account was dropped");
    let prompts = w.claude_prompts();
    assert_eq!(prompts.len(), 1);
    let texts = claude_texts(&prompts[0]);
    assert!(texts[0].starts_with(NEW_HEAD), "{}", texts[0]);
    assert_eq!(texts[1], "one");
    tokio::time::sleep(Duration::from_millis(500)).await;
    assert_eq!(w.claude_prompts().len(), 1, "once");
    assert_eq!(w.c.listed(&chat.chat_id).queued, 0);
    assert_eq!(w.session_of(&chat.chat_id, "codex").expect("its row").account, "b");
    w.c.w.engine.stop_agents().await;
}

/// 2.2 step 1 and CONTRACTS-6.md 9.2: a limit turn that made an item goes on
/// on the new agent with `Continue.`.
#[tokio::test(flavor = "multi_thread")]
async fn e1402_a_limit_turn_that_made_an_item_continues_with_continue() {
    let w = SwapWorld::new().await;
    let chat = w.chat("codex").await;
    w.flag("codex-hold", true);
    w.flag("limit-after-item", true);
    w.send(&chat.chat_id, &["one"]).await;
    w.lines_of("codex-turns.jsonl", 1).await;
    w.change(&chat.chat_id, "claude", None).await.expect("a pick");
    w.flag("codex-hold", false);
    w.c.turns(&chat.chat_id, 2).await;
    let texts = claude_texts(&w.claude_prompts()[0]);
    assert_eq!(texts.len(), 2, "{texts:?}");
    assert!(texts[0].starts_with(NEW_HEAD) && texts[0].contains("> pong"), "{}", texts[0]);
    assert_eq!(texts[1], "Continue.");
    w.c.w.engine.stop_agents().await;
}

/// 4.4 rule 5 for the kind `CLAUDE`: the handoff is the first block of the
/// user frame (and of its `sent` record), the note `turn` holds the owner's
/// blocks only, and no event carries the handoff.
#[tokio::test(flavor = "multi_thread")]
async fn e1402_a_claude_turn_keeps_the_owners_blocks_and_no_event_carries_the_handoff() {
    let w = SwapWorld::new().await;
    let chat = w.chat("codex").await;
    w.turn(&chat.chat_id, "one", 1).await;
    w.change(&chat.chat_id, "claude", None).await.expect("to Claude");
    w.on_agent(&chat.chat_id, "claude").await;
    let events = w.turn(&chat.chat_id, "two", 2).await;
    let texts = claude_texts(&w.claude_prompts()[0]);
    assert!(texts[0].starts_with(NEW_HEAD) && texts[1] == "two", "{texts:?}");
    assert_eq!(turn_note_texts(&w, &chat.chat_id), ["two"]);
    let sent =
        w.c.sent(&chat.chat_id)
            .into_iter()
            .rfind(|line| line["type"] == "user")
            .expect("the user frame");
    assert!(
        sent["message"]["content"][0]["text"]
            .as_str()
            .is_some_and(|text| text.starts_with(NEW_HEAD))
    );
    let mut prompts = Vec::new();
    for event in &events {
        let Some(EventBody::ItemCompleted(done)) = &event.body else {
            continue;
        };
        let Some(item) = &done.item else { continue };
        assert!(!item.text.contains(NEW_HEAD), "an item holds the handoff: {item:?}");
        for block in &item.blocks {
            if let Some(pb::prompt_block::Block::Text(text)) = &block.block {
                assert!(!text.contains(NEW_HEAD), "a user_message holds the handoff: {item:?}");
            }
        }
        if item.kind() == pb::ItemKind::UserMessage {
            prompts.push(item.blocks.clone());
        }
    }
    assert_eq!(prompts.last().map(Vec::len), Some(1), "the owner's one block");
    w.c.w.engine.stop_agents().await;
}

/// 2.1 rule 6: a pick drops a change of account that waits for the end of
/// the turn; a second pick replaces the first; the pick's model and effort
/// go into the row of `chat_session` of its agent, whose session stays; the
/// agent then resumes that session with them.
#[tokio::test(flavor = "multi_thread")]
async fn e1402_a_pick_drops_a_waiting_account_and_a_second_pick_replaces_it() {
    let w = SwapWorld::new().await;
    w.accounts(&[("claude", "b")]).await;
    let chat = w.chat("codex").await;
    w.turn(&chat.chat_id, "one", 1).await;
    let thread = w.row(&chat.chat_id).native_session_id;
    w.change(&chat.chat_id, "claude", None).await.expect("to Claude");
    w.on_agent(&chat.chat_id, "claude").await;
    assert_eq!(w.row(&chat.chat_id).account, "b");
    w.flag("claude-hold", true);
    w.send(&chat.chat_id, &["two"]).await;
    w.lines_of("prompts.jsonl", 1).await;
    let account = pb::UpdateChat {
        chat_id: chat.chat_id.clone(),
        account: Some("a".to_string()),
        ..Default::default()
    };
    w.update(account).await.expect("a change of account that waits");
    w.change(&chat.chat_id, PLAIN, None).await.expect("a first pick");
    let second = pb::UpdateChat {
        chat_id: chat.chat_id.clone(),
        agent: Some("codex".to_string()),
        model: Some("gpt-5.6-luna".to_string()),
        effort: Some("high".to_string()),
        ..Default::default()
    };
    assert_eq!(w.update(second).await.expect("a second pick").next_agent, "codex");
    let row = w.session_of(&chat.chat_id, "codex").expect("its row");
    assert_eq!(
        (row.native_session_id.as_str(), row.model.as_str(), row.effort.as_str()),
        (thread.as_str(), "gpt-5.6-luna", "high"),
        "the pick keeps the session of the row"
    );
    w.flag("claude-hold", false);
    w.on_agent(&chat.chat_id, "codex").await;
    assert!(w.c.notes(&chat.chat_id, "account").is_empty(), "the change of account was dropped");
    assert_eq!(w.session_of(&chat.chat_id, "claude").expect("its row").account, "b");
    let tos: Vec<String> =
        w.c.notes(&chat.chat_id, "agent")
            .iter()
            .map(|note| note["to"].as_str().unwrap_or_default().to_string())
            .collect();
    assert_eq!(tos, ["claude", "codex"], "the first pick never ran");
    w.turn(&chat.chat_id, "three", 3).await;
    let turn = w.codex_turns().pop().expect("the turn");
    assert_eq!(turn["thread"], thread.as_str());
    assert_eq!(
        (turn["params"]["model"].as_str(), turn["params"]["effort"].as_str()),
        (Some("gpt-5.6-luna"), Some("high"))
    );
    w.c.w.engine.stop_agents().await;
}

/// 2.3 and review finding 4: an agent that comes back when the account of
/// its session left the organization comes back on the account of 2.3, and
/// its transcript goes there (CONTRACTS-6.md 9.1 step 2), so its resume
/// finds the session.
#[tokio::test(flavor = "multi_thread")]
async fn e1402_an_agent_that_comes_back_on_another_account_takes_its_session_along() {
    let w = SwapWorld::new().await;
    w.accounts(&[("claude", "b")]).await;
    let chat = w.chat("claude").await;
    assert_eq!(chat.account, "b");
    w.turn(&chat.chat_id, "one", 1).await;
    let session = w.row(&chat.chat_id).native_session_id;
    let folder = w.c.folder().canonicalize().expect("the folder");
    let encoded: String = folder
        .to_string_lossy()
        .chars()
        .map(|c| if c.is_ascii_alphanumeric() { c } else { '-' })
        .collect();
    let transcript = |account: &str| {
        let config = if account == "a" {
            ".claude".to_string()
        } else {
            format!(".claude-{account}")
        };
        w.c.w
            .top
            .join("home")
            .join(config)
            .join("projects")
            .join(&encoded)
            .join(format!("{session}.jsonl"))
    };
    common::write(&transcript("b"), "{\"the\":\"transcript\"}\n");
    w.change(&chat.chat_id, "codex", None).await.expect("to Codex");
    w.on_agent(&chat.chat_id, "codex").await;
    let mut organization = w.c.w.store.lock().expect("lock").first_organization().expect("read");
    organization.accounts.retain(|account| account.name != "b");
    w.organization(organization).await;
    // The account `a` logged in on this host: it has its config folder.
    std::fs::create_dir_all(w.c.w.top.join("home/.claude")).expect("its folder");
    w.change(&chat.chat_id, "claude", None).await.expect("back to Claude");
    let row = w.row(&chat.chat_id);
    assert_eq!(
        (row.agent.as_str(), row.account.as_str(), row.native_session_id.as_str()),
        ("claude", "a", session.as_str())
    );
    assert_eq!(
        std::fs::read_to_string(transcript("a")).expect("the transcript moved"),
        "{\"the\":\"transcript\"}\n"
    );
    w.turn(&chat.chat_id, "two", 2).await;
    let argv: Vec<String> = w.claude_starts().last().expect("a start")["argv"]
        .as_array()
        .expect("argv")
        .iter()
        .map(|arg| arg.as_str().expect("text").to_string())
        .collect();
    let at = argv.iter().position(|arg| arg == "--resume").expect("--resume");
    assert_eq!(argv[at + 1], session);
    w.c.w.engine.stop_agents().await;
}

/// 3.4: a stretch with no turn is left out of the epoch; the kind of now
/// counts.
#[tokio::test(flavor = "multi_thread")]
async fn e1402_a_stretch_with_no_turn_is_left_out_of_the_epoch() {
    let w = SwapWorld::new().await;
    let claude = pitwall_agent::decode::decoder_version(pitwall_agent::decode::AgentKind::Claude);
    let acp = pitwall_agent::decode::decoder_version(pitwall_agent::decode::AgentKind::Acp);
    let chat = w.chat("claude").await;
    w.turn(&chat.chat_id, "one", 1).await;
    let epoch = || async {
        Upper::watch_session(&w.c.w.engine, chat.chat_id.clone(), None, false)
            .await
            .expect("subscribe")
            .epoch
    };
    w.change(&chat.chat_id, "codex", None).await.expect("to Codex");
    w.on_agent(&chat.chat_id, "codex").await;
    w.change(&chat.chat_id, PLAIN, None)
        .await
        .expect("to the plain agent, no turn of Codex");
    assert_eq!(epoch().await, (claude + acp) * 65_536, "Codex had no turn");
    w.change(&chat.chat_id, "claude", None).await.expect("back to Claude");
    assert_eq!(epoch().await, claude * 65_536);
    w.c.w.engine.stop_agents().await;
}

/// 3.3 rule 3: a row of `chat_turn` whose version is not the one of its kind
/// makes every row go, also when it is not the newest.
#[tokio::test(flavor = "multi_thread")]
async fn e1402_a_stale_row_that_is_not_the_newest_makes_every_row_go() {
    let mut w = SwapWorld::new().await;
    let chat = w.chat("claude").await;
    w.turn(&chat.chat_id, "one", 1).await;
    w.change(&chat.chat_id, "codex", None).await.expect("to Codex");
    w.on_agent(&chat.chat_id, "codex").await;
    w.turn(&chat.chat_id, "two", 2).await;
    let before = w.turn_agents(&chat.chat_id);
    let mut stale = w.row_of_newest_turn(&chat.chat_id);
    stale.turn_no = 0;
    stale.turn_id = new_id();
    stale.decoder_version = 0;
    w.c.w
        .store
        .lock()
        .expect("lock")
        .insert_chat_turn(&stale)
        .expect("an old stale row");
    w.c.w.restart(true).await;
    let rows = w.c.w.store.lock().expect("lock").chat_turns(&chat.chat_id, 0, 10).expect("read");
    let numbers: Vec<u32> = rows.iter().map(|row| row.turn_no).collect();
    assert_eq!(numbers, [1, 2], "the rows were made again from the journal");
    assert_eq!(w.turn_agents(&chat.chat_id), before);
    w.c.w.engine.stop_agents().await;
}
