//! Tests of card E59 (the lead): a Codex chat through the whole engine
//! (CONTRACTS-5.md section 5), with the replay agent of
//! `tests/codex-stream/` and the rows of test 11 (19.2) that this card owns:
//! a thread, approvals, an interrupt, a resume after a restart, a commit in
//! a worktree, the hub and its question, a server that starts against the
//! rule, the project's own config, the names of the owner's servers; and
//! each wait of section 20 at its limit, with a scripted stand-in and the
//! short waits of `Engine::set_agent_waits`.
//!
//! The engine is on a temp root: no sandbox is tested here (19.2), so the
//! repositories may be under `/tmp`. The replay agent starts no thread of
//! a real Codex, so no `CODEX_HOME` is touched.

mod common;

use std::time::{Duration, Instant};

use bastion_agent::Source;
use bastion_protocol::pb;
use bastion_protocol::pb::agent_event::Body as EventBody;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_work::chats::AgentWaits;
use common::codex_world::{CodexWorld, approvals, items, notices, turn_completed};
use common::{git, write};
use serde_json::{Value, json};

/// The flags of every row but the one of 5.8 rule 5 (19.2).
const FLAGS: [&str; 2] = ["--hub-ready", "--only-hub"];

const SERVERS_OFF: &str = "Your own MCP servers, apps and plugins of Codex are off in a Bastion chat. The tools of Bastion are on.";

/// Short waits for one wait at its limit; the others stay long.
fn short(edit: impl FnOnce(&mut AgentWaits)) -> AgentWaits {
    let mut waits = AgentWaits::default();
    edit(&mut waits);
    waits
}

/// The value of the `-c` flag whose key is `key`.
fn flag(argv: &[String], key: &str) -> Option<String> {
    argv.windows(2)
        .find(|pair| pair[0] == "-c" && pair[1].starts_with(&format!("{key}=")))
        .map(|pair| pair[1][key.len() + 1..].to_string())
}

/// The entries of the inline filesystem table of the profile: each key and
/// its access.
fn table(value: &str) -> Vec<(String, String)> {
    let inner = value.trim_start_matches('{').trim_end_matches('}');
    let mut found = Vec::new();
    let mut rest = inner;
    while let Some(start) = rest.find('"') {
        let tail = &rest[start..];
        let mut stream = serde_json::Deserializer::from_str(tail).into_iter::<String>();
        let Some(Ok(key)) = stream.next() else { break };
        let after = &tail[stream.byte_offset()..];
        let after = after.trim_start().trim_start_matches('=').trim_start();
        let mut values = serde_json::Deserializer::from_str(after).into_iter::<String>();
        match values.next() {
            Some(Ok(access)) => {
                found.push((key, access));
                rest = &after[values.byte_offset()..];
            }
            // `":project_roots" = {"." = "write"}`: a table of its own.
            _ => rest = after.split_once('}').map_or("", |(_, more)| more),
        }
    }
    found
}

fn canonical(path: &str) -> String {
    std::fs::canonicalize(path).expect("canonical").to_string_lossy().into_owned()
}

/// A thread (19.2, `text`): the session, "pong", `COMPLETED`, `IDLE`; the
/// command line of 5.1 with the two names of `config-read-two`; the side
/// process of 5.9; the handshake of 5.2 and the line of 5.8 rule 6.
#[tokio::test(flavor = "multi_thread")]
async fn e59_a_thread_answers_with_the_command_line_of_5_1() {
    let c = CodexWorld::new("text", &FLAGS).await;
    c.ask_mode("codex").await;
    let chat = c.chat().await;
    assert_eq!(chat.agent, "codex");
    assert_eq!(chat.account, "a");
    assert_eq!(chat.capabilities, ["images", "model_list", "effort", "account", "limits", "steer"]);
    c.send(&chat.chat_id, "Reply with the single word pong").await;
    let events = c.turns(&chat.chat_id, 1).await;
    let started = events
        .iter()
        .find_map(|event| match &event.body {
            Some(EventBody::SessionStarted(started)) => Some(started.clone()),
            _ => None,
        })
        .expect("session_started");
    assert_eq!(started.native_session_id, "01a1d054-29c4-76b3-ae9f-7d7e6775e80c");
    let texts: Vec<String> = items(&events)
        .into_iter()
        .filter(|item| item.kind() == pb::ItemKind::AssistantText)
        .map(|item| item.text)
        .collect();
    assert_eq!(texts, ["pong"]);
    let ended = events.iter().find_map(turn_completed).expect("the end");
    assert_eq!(ended.status(), pb::TurnStatus::Completed);
    c.wait_listed(&chat.chat_id, "IDLE", |chat| chat.state() == pb::SessionState::Idle)
        .await;
    assert_eq!(c.listed(&chat.chat_id).native_session_id, started.native_session_id);
    let infos: Vec<pb::Notice> = notices(&events).into_iter().filter(|notice| notice.text == SERVERS_OFF).collect();
    assert_eq!(infos.len(), 1);
    assert_eq!(infos[0].level(), pb::NoticeLevel::Info);

    // 5.9 then 5.1: the side processes first (the names of 5.8 rule 2,
    // and the limit probe of 12.3 at the prompt), then the chat process.
    let starts = c.starts();
    assert_eq!(c.chat_starts().len(), 1);
    let (chat_start, sides) = starts.split_last().expect("starts");
    assert_eq!(chat_start["chat"], true);
    assert!(!sides.is_empty() && sides.len() <= 2, "{starts:?}");
    for side in sides {
        assert_eq!(side["chat"], false);
        assert_eq!(
            CodexWorld::argv(side),
            [
                "app-server",
                "-c",
                "notify=[]",
                "-c",
                "features.apps=false",
                "-c",
                "features.plugins=false"
            ]
        );
        assert_eq!(side["cwd"], canonical(&c.w.top.join("root/state/probe").to_string_lossy()));
    }
    let starts = [sides[0].clone(), chat_start.clone()];
    let argv = CodexWorld::argv(&starts[1]);
    assert_eq!(argv[0], "app-server");
    for (key, value) in [
        ("notify", "[]"),
        ("features.multi_agent", "false"),
        ("features.apps", "false"),
        ("features.plugins", "false"),
        ("mcp_servers.alpha.enabled", "false"),
        ("mcp_servers.beta-2.enabled", "false"),
        ("permissions.bastion.network.enabled", "false"),
        ("default_permissions", "\"bastion\""),
    ] {
        assert_eq!(flag(&argv, key).as_deref(), Some(value), "{key}");
    }
    let hub_args: Value = serde_json::from_str(&flag(&argv, "mcp_servers.bastion.args").expect("the hub args")).expect("JSON");
    assert_eq!(
        hub_args,
        json!(["--root", c.w.top.join("root").to_string_lossy(), "mcp", "--chat", chat.chat_id])
    );
    assert!(flag(&argv, "mcp_servers.bastion.command").is_some_and(|tool| tool.ends_with("bastion\"")));
    assert!(
        flag(&argv, "model").is_none() && flag(&argv, "model_provider").is_none(),
        "no model on the command line"
    );
    assert_eq!(starts[1]["cwd"], canonical(&c.folder().to_string_lossy()));
    let env = starts[1]["env"].as_object().expect("the variables");
    assert!(
        !env.keys().any(|name| name.starts_with("CODEX_")),
        "account a: no CODEX_ variable: {env:?}"
    );
    assert_eq!(env["BASTION_WORKSPACE"], c.workspace.name.as_str());

    // 5.2: the handshake as it was written, and the hub before the turn.
    let sent = c.sent(&chat.chat_id);
    assert_eq!(sent[0]["method"], "initialize");
    assert_eq!(sent[0]["params"]["clientInfo"]["name"], "bastion");
    assert_eq!(sent[0]["params"]["clientInfo"]["version"], bastion_core::BUILD);
    assert_eq!(sent[1], json!({"method": "initialized"}));
    let thread = &sent[2];
    assert_eq!(thread["method"], "thread/start");
    assert_eq!(thread["params"]["cwd"], c.folder().to_string_lossy().as_ref());
    assert_eq!(thread["params"]["approvalPolicy"], "on-request");
    assert!(
        thread["params"]["developerInstructions"]
            .as_str()
            .is_some_and(|text| text.contains("\"demo\""))
    );
    assert!(thread["params"].get("sandbox").is_none() && thread["params"].get("model").is_none());
    let turn = c.sent_requests(&chat.chat_id, "turn/start");
    assert_eq!(turn.len(), 1);
    assert_eq!(turn[0]["params"]["threadId"], started.native_session_id.as_str());
    assert_eq!(
        turn[0]["params"]["input"],
        json!([{"type": "text", "text": "Reply with the single word pong"}])
    );
    for key in ["sandboxPolicy", "model", "effort"] {
        assert!(turn[0]["params"].get(key).is_none(), "{key}");
    }
    let journal = c.journal(&chat.chat_id);
    let ready = journal
        .iter()
        .position(|(source, line)| *source == Source::Agent && line["params"]["name"] == "bastion" && line["params"]["status"] == "ready")
        .expect("the hub was ready");
    let turn_at = journal
        .iter()
        .position(|(source, line)| *source == Source::Sent && line["method"] == "turn/start")
        .expect("turn/start");
    assert!(ready < turn_at, "the engine waited for the hub");
}

/// The model and the effort of the chat go into `turn/start` and
/// `thread/start`, only when they are set (5.2, 5.3, 5.6).
#[tokio::test(flavor = "multi_thread")]
async fn e59_the_model_and_the_effort_go_into_the_protocol() {
    let c = CodexWorld::new("text", &FLAGS).await;
    let chat = c.chat().await;
    let update = Body::UpdateChat(pb::UpdateChat {
        chat_id: chat.chat_id.clone(),
        model: Some("gpt-5.6-luna".to_string()),
        effort: Some("low".to_string()),
        ..Default::default()
    });
    assert!(matches!(c.run(update).await, Ok(Outcome::Chat(_))));
    c.send(&chat.chat_id, "Reply with the single word pong").await;
    c.turns(&chat.chat_id, 1).await;
    let thread = c.sent_requests(&chat.chat_id, "thread/start");
    assert_eq!(thread[0]["params"]["model"], "gpt-5.6-luna");
    let turn = c.sent_requests(&chat.chat_id, "turn/start");
    assert_eq!(
        (&turn[0]["params"]["model"], &turn[0]["params"]["effort"]),
        (&json!("gpt-5.6-luna"), &json!("low"))
    );
    let argv = CodexWorld::argv(&c.chat_starts()[0]);
    assert!(flag(&argv, "model").is_none());
}

/// Approval, allowed (19.2, `command-approval`).
#[tokio::test(flavor = "multi_thread")]
async fn e59_an_approval_that_the_owner_allows() {
    let c = CodexWorld::new("command-approval", &FLAGS).await;
    let chat = c.chat().await;
    c.send(&chat.chat_id, "Run it").await;
    let events = c.wait(&chat.chat_id, "an approval", |events| !approvals(events).is_empty()).await;
    let asked = &approvals(&events)[0];
    assert_eq!(
        asked.options().collect::<Vec<_>>(),
        [
            pb::ApprovalOption::AllowOnce,
            pb::ApprovalOption::Deny,
            pb::ApprovalOption::DenyAndStop
        ]
    );
    assert_eq!(asked.tool_name, "shell");
    c.wait_listed(&chat.chat_id, "REQUIRES_ACTION", |chat| {
        chat.state() == pb::SessionState::RequiresAction
    })
    .await;
    c.answer(&chat.chat_id, &asked.request_id, pb::ApprovalOption::AllowOnce).await;
    let events = c.turns(&chat.chat_id, 1).await;
    assert!(c.sent(&chat.chat_id).contains(&json!({"id": 0, "result": {"decision": "accept"}})));
    let call = items(&events)
        .into_iter()
        .find(|item| item.kind() == pb::ItemKind::ToolCall)
        .expect("the call");
    assert_eq!(call.status(), pb::ToolStatus::Completed);
    assert_eq!(call.output.trim(), "42");
    // The note first, then the answer (9.1 rule 2).
    let journal = c.journal(&chat.chat_id);
    let note = journal
        .iter()
        .position(|(_, line)| line["bastion"] == "approval")
        .expect("the note");
    let line = journal
        .iter()
        .position(|(_, line)| line["result"]["decision"] == "accept")
        .expect("the answer");
    assert!(note < line);
}

/// Approval, denied (19.2, `deny`): `decline`, the call `DECLINED`, the
/// turn goes on to `COMPLETED`.
#[tokio::test(flavor = "multi_thread")]
async fn e59_an_approval_that_the_owner_denies() {
    let c = CodexWorld::new("deny", &FLAGS).await;
    let chat = c.chat().await;
    c.send(&chat.chat_id, "Run it").await;
    let events = c.wait(&chat.chat_id, "an approval", |events| !approvals(events).is_empty()).await;
    let asked = approvals(&events)[0].clone();
    c.answer(&chat.chat_id, &asked.request_id, pb::ApprovalOption::Deny).await;
    let events = c.turns(&chat.chat_id, 1).await;
    assert!(c.sent(&chat.chat_id).contains(&json!({"id": 0, "result": {"decision": "decline"}})));
    let call = items(&events)
        .into_iter()
        .find(|item| item.kind() == pb::ItemKind::ToolCall)
        .expect("the call");
    assert_eq!(call.status(), pb::ToolStatus::Declined);
    assert_eq!(
        events.iter().find_map(turn_completed).expect("end").status(),
        pb::TurnStatus::Completed
    );
    // A second answer changes nothing (9.1 rule 2).
    c.answer(&chat.chat_id, &asked.request_id, pb::ApprovalOption::AllowOnce).await;
    assert_eq!(c.sent(&chat.chat_id).iter().filter(|line| line["id"] == 0).count(), 1);
}

/// Approval of a file change (19.2, `file-change`): the card holds the
/// patch of the item.
#[tokio::test(flavor = "multi_thread")]
async fn e59_the_approval_of_a_file_change_holds_its_patch() {
    let c = CodexWorld::new("file-change", &FLAGS).await;
    let chat = c.chat().await;
    c.send(&chat.chat_id, "Write hello.txt").await;
    let events = c.wait(&chat.chat_id, "an approval", |events| !approvals(events).is_empty()).await;
    let asked = approvals(&events)[0].clone();
    assert_eq!(asked.tool_name, "apply_patch");
    assert!(asked.input_json.contains("hello.txt"), "{}", asked.input_json);
    c.answer(&chat.chat_id, &asked.request_id, pb::ApprovalOption::AllowOnce).await;
    c.turns(&chat.chat_id, 1).await;
}

/// Interrupt (19.2, `interrupt`): `turn/interrupt` with the native turn,
/// `INTERRUPTED`, and the second prompt answers on the same process.
#[tokio::test(flavor = "multi_thread")]
async fn e59_an_interrupt_and_the_next_turn_on_the_same_process() {
    let c = CodexWorld::new("interrupt", &FLAGS).await;
    let chat = c.chat().await;
    c.send(&chat.chat_id, "Write an essay").await;
    c.wait(&chat.chat_id, "the turn started", |events| {
        events.iter().any(|event| matches!(event.body, Some(EventBody::TurnStarted(_))))
    })
    .await;
    c.interrupt(&chat.chat_id).await;
    let events = c.turns(&chat.chat_id, 1).await;
    assert_eq!(
        events.iter().find_map(turn_completed).expect("end").status(),
        pb::TurnStatus::Interrupted
    );
    let interrupt = c.sent_requests(&chat.chat_id, "turn/interrupt");
    assert_eq!(interrupt.len(), 1);
    assert_eq!(
        interrupt[0]["params"],
        json!({"threadId": "01a1d055-374a-76b3-b2fb-ae36f39e015e", "turnId": "01a1d055-418c-7b93-a076-a5e7360f49be"})
    );
    c.send(&chat.chat_id, "Reply with the single word pong").await;
    let events = c.turns(&chat.chat_id, 2).await;
    let texts: Vec<String> = items(&events)
        .into_iter()
        .filter(|item| item.kind() == pb::ItemKind::AssistantText)
        .map(|item| item.text)
        .collect();
    assert_eq!(texts, ["pong"]);
    assert_eq!(c.chat_starts().len(), 1, "the same process");
}

/// Resume after a restart of the engine (19.2, `hub-resume`): process 2
/// gets `thread/resume` with the six params, the second turn answers
/// "42 quince-41", and the events of the first turn are the same.
#[tokio::test(flavor = "multi_thread")]
async fn e59_a_resume_after_a_restart_of_the_engine() {
    let mut c = CodexWorld::new("hub-resume", &FLAGS).await;
    c.ask_mode("codex").await;
    let chat = c.chat().await;
    c.send(&chat.chat_id, "Call the tool").await;
    let before = c.turns(&chat.chat_id, 1).await;
    c.w.restart(true).await;
    let after = c.events(&chat.chat_id).await;
    assert_eq!(after[..before.len()], before[..], "the events of the first turn stay");
    c.send(&chat.chat_id, "What was the result?").await;
    let events = c.turns(&chat.chat_id, 2).await;
    let resume = c.sent_requests(&chat.chat_id, "thread/resume");
    assert_eq!(resume.len(), 1);
    let params = &resume[0]["params"];
    assert_eq!(params["threadId"], "01a1d0d9-940a-7640-b873-c5b0d4ec010e");
    assert_eq!(params["excludeTurns"], true);
    assert_eq!(params["cwd"], c.folder().to_string_lossy().as_ref());
    assert_eq!(params["approvalPolicy"], "on-request");
    assert!(params["developerInstructions"].as_str().is_some_and(|text| !text.is_empty()));
    let last = items(&events)
        .into_iter()
        .filter(|item| item.kind() == pb::ItemKind::AssistantText)
        .map(|item| item.text)
        .next_back();
    assert_eq!(last.as_deref(), Some("42 quince-41"));
    assert_eq!(c.chat_starts().len(), 2);
    assert_eq!(c.notes(&chat.chat_id, "process")[1]["resume"], true);
    // The line of 5.8 rule 6 came with the first process only.
    assert_eq!(notices(&events).iter().filter(|notice| notice.text == SERVERS_OFF).count(), 1);
}

/// Resume of the first recording (19.2, `resume`).
#[tokio::test(flavor = "multi_thread")]
async fn e59_a_resume_of_the_first_recording() {
    let mut c = CodexWorld::new("resume", &FLAGS).await;
    let chat = c.chat().await;
    c.send(&chat.chat_id, "Remember this word: marmalade").await;
    c.turns(&chat.chat_id, 1).await;
    c.w.restart(false).await;
    c.send(&chat.chat_id, "Which word did I ask you to remember?").await;
    let events = c.turns(&chat.chat_id, 2).await;
    let last = items(&events)
        .into_iter()
        .filter(|item| item.kind() == pb::ItemKind::AssistantText)
        .map(|item| item.text)
        .next_back();
    assert_eq!(last.as_deref(), Some("marmalade"));
    assert_eq!(c.sent_requests(&chat.chat_id, "thread/resume").len(), 1);
}

/// `git commit` in a worktree (19.2, `profile-commit`): the three
/// `permissions` flags for the real linked worktree, no `sandbox` and no
/// `sandboxPolicy` in any line, no approval, four calls `COMPLETED`.
#[tokio::test(flavor = "multi_thread")]
async fn e59_a_commit_in_a_worktree_with_the_profile_of_5_7() {
    let c = CodexWorld::new("profile-commit", &FLAGS).await;
    let chat = c.chat().await;
    c.send(&chat.chat_id, "Do these steps").await;
    let events = c.turns(&chat.chat_id, 1).await;
    assert_eq!(
        events.iter().find_map(turn_completed).expect("end").status(),
        pb::TurnStatus::Completed
    );
    assert!(approvals(&events).is_empty());
    let calls: Vec<pb::Item> = items(&events)
        .into_iter()
        .filter(|item| item.kind() == pb::ItemKind::ToolCall)
        .collect();
    assert_eq!(calls.len(), 4);
    assert!(calls.iter().all(|call| call.status() == pb::ToolStatus::Completed));
    for line in c.sent(&chat.chat_id) {
        let params = &line["params"];
        assert!(params.get("sandbox").is_none() && params.get("sandboxPolicy").is_none(), "{line}");
    }
    let argv = CodexWorld::argv(&c.chat_starts()[0]);
    assert_eq!(flag(&argv, "permissions.bastion.network.enabled").as_deref(), Some("false"));
    assert_eq!(flag(&argv, "default_permissions").as_deref(), Some("\"bastion\""));
    let filesystem = flag(&argv, "permissions.bastion.filesystem").expect("the table");
    assert!(!filesystem.contains('\n'), "one line");
    let entries = table(&filesystem);
    let folder = c.folder();
    let git_dir = canonical(git(&folder, &["rev-parse", "--absolute-git-dir"]).trim());
    let common = canonical(
        &folder
            .join(git(&folder, &["rev-parse", "--git-common-dir"]).trim())
            .to_string_lossy(),
    );
    let access = |path: &str| entries.iter().find(|(key, _)| key == path).map(|(_, access)| access.as_str());
    assert_eq!(access(":minimal"), Some("read"));
    assert_eq!(access(":tmpdir"), Some("write"));
    assert_eq!(access(&git_dir), Some("write"));
    for part in ["commondir", "gitdir", "config.worktree", "hooks", "info"] {
        assert_eq!(access(&format!("{git_dir}/{part}")), Some("read"), "{part}");
    }
    for part in ["objects", "refs", "logs", "packed-refs", "packed-refs.lock", "packed-refs.new"] {
        assert_eq!(access(&format!("{common}/{part}")), Some("write"), "{part}");
    }
    assert_eq!(access(&format!("{common}/refs/bastion")), Some("read"));
    assert_eq!(access(&common), None, "the config and the hooks of the project stay closed");
}

/// The approval path of a commit (19.2, `commit-in-worktree`): the card
/// holds the reason, and `ALLOW_ONCE` ends the turn `COMPLETED`.
#[tokio::test(flavor = "multi_thread")]
async fn e59_a_commit_that_asks_with_its_reason() {
    let c = CodexWorld::new("commit-in-worktree", &FLAGS).await;
    let chat = c.chat().await;
    c.send(&chat.chat_id, "Create note.txt and commit it").await;
    let events = c.wait(&chat.chat_id, "an approval", |events| !approvals(events).is_empty()).await;
    let asked = approvals(&events)[0].clone();
    assert!(asked.description.contains("linked Git worktree metadata"), "{}", asked.description);
    c.answer(&chat.chat_id, &asked.request_id, pb::ApprovalOption::AllowOnce).await;
    let events = c.turns(&chat.chat_id, 1).await;
    assert_eq!(
        events.iter().find_map(turn_completed).expect("end").status(),
        pb::TurnStatus::Completed
    );
}

/// The hub and its question (19.2, `hub`): the engine waits for `ready` of
/// `bastion`; the elicitation is an approval of `mcp__bastion__workspace_info`;
/// `ALLOW_ONCE` writes its answer; the call ends `COMPLETED` with the text
/// of the hub, and its source is `mcp:bastion`.
#[tokio::test(flavor = "multi_thread")]
async fn e59_the_hub_and_the_mcp_question_as_an_approval() {
    let c = CodexWorld::new("hub", &["--only-hub"]).await;
    let chat = c.chat().await;
    c.send(&chat.chat_id, "Call the tool workspace_info").await;
    let events = c.wait(&chat.chat_id, "an approval", |events| !approvals(events).is_empty()).await;
    let asked = approvals(&events)[0].clone();
    assert_eq!(asked.tool_name, "mcp__bastion__workspace_info");
    c.answer(&chat.chat_id, &asked.request_id, pb::ApprovalOption::AllowOnce).await;
    let events = c.turns(&chat.chat_id, 1).await;
    assert!(
        c.sent(&chat.chat_id)
            .contains(&json!({"id": 0, "result": {"action": "accept", "content": {}}}))
    );
    let call = items(&events)
        .into_iter()
        .find(|item| item.kind() == pb::ItemKind::ToolCall)
        .expect("the call");
    assert_eq!(call.status(), pb::ToolStatus::Completed);
    assert!(call.output.contains("project: demo"), "{}", call.output);
    let journal = c.journal(&chat.chat_id);
    let ready = journal
        .iter()
        .position(|(source, line)| *source == Source::Agent && line["params"]["name"] == "bastion" && line["params"]["status"] == "ready")
        .expect("ready");
    let turn = journal
        .iter()
        .position(|(source, line)| *source == Source::Sent && line["method"] == "turn/start")
        .expect("turn/start");
    assert!(ready < turn);
    let rows = c.w.store.lock().expect("lock").tool_calls_of(&chat.chat_id).expect("the rows");
    assert_eq!(rows.len(), 1);
    assert_eq!(rows[0].source, "mcp:bastion");
}

/// A server that starts against the rule (19.2, 5.8 rule 5): `hub-resume`
/// without `--only-hub`. The process stops at the first server of the
/// owner, starts once more (process 2), stops again, and the notice says
/// it with `retry`; no second `turn/start` follows by itself.
///
/// The replay agent prints a whole process at once, so the first turn can
/// end by its recorded `turn/completed` before the stop takes effect: the
/// test does not tell how that turn ended.
#[tokio::test(flavor = "multi_thread")]
async fn e59_a_server_that_starts_against_the_rule_stops_the_process() {
    let c = CodexWorld::new("hub-resume", &["--hub-ready"]).await;
    c.ask_mode("codex").await;
    let chat = c.chat().await;
    c.send(&chat.chat_id, "Call the tool").await;
    let notice = c.notice(&chat.chat_id, "starts in this chat, and Bastion cannot turn it off").await;
    assert_eq!((notice.level(), notice.action.as_str()), (pb::NoticeLevel::Error, "retry"));
    assert!(notice.text.starts_with("The MCP server "), "{}", notice.text);
    c.wait_listed(&chat.chat_id, "both processes ended", |chat| {
        chat.state() == pb::SessionState::Exited
    })
    .await;
    assert_eq!(c.chat_starts().len(), 2);
    let exits = c.notes(&chat.chat_id, "exit");
    assert_eq!(exits.len(), 2);
    assert!(exits.iter().all(|exit| exit["reason"] == "stopped"), "{exits:?}");
    tokio::time::sleep(Duration::from_millis(500)).await;
    assert_eq!(c.sent_requests(&chat.chat_id, "turn/start").len(), 1, "no second turn by itself");
    assert_eq!(c.chat_starts().len(), 2, "no third start");
    // With an allowed project config such a server is a warning (5.8).
}

/// The project's own config of Codex (19.2, 5.10): refused with no program
/// of the agent run, the notice names the server and its command;
/// `read_project_config` gives the file and a digest; allowed, the start
/// goes on; one more byte, and a new file, are refused again.
#[tokio::test(flavor = "multi_thread")]
async fn e59_the_project_config_of_codex_is_refused_then_allowed_by_digest() {
    let c = CodexWorld::new("text", &FLAGS).await;
    c.set("one-process", "1");
    // Each side process is the stand-in, which writes what it was asked
    // into `sides.jsonl` (E61 item 5).
    c.set("side-mode", "answers");
    let config = c.folder().join(".codex/config.toml");
    write(
        &config,
        "model = \"gpt-5.6\"\n[mcp_servers.x]\ncommand = \"node\"\nargs = [\"x.js\"]\n",
    );
    let chat = c.chat().await;
    c.send(&chat.chat_id, "Reply with the single word pong").await;
    let notice = c.notice(&chat.chat_id, "This workspace has config of Codex").await;
    assert_eq!(notice.level(), pb::NoticeLevel::Error);
    assert_eq!(
        (notice.action.as_str(), notice.subject.as_str()),
        ("project_config", ".codex/config.toml")
    );
    assert!(
        notice.text.contains("[mcp_servers.x]\ncommand = \"node\"\nargs = [\"x.js\"]"),
        "{}",
        notice.text
    );
    // The limit probe of the send runs in `<root>/state/probe` and loads no
    // project config, so 5.10 does not refuse it (lead decision, E61 item
    // 6): only a start in the folder of the workspace counts.
    let workspace_folder = std::fs::canonicalize(c.folder()).expect("canonical");
    assert!(
        c.starts()
            .iter()
            .all(|start| start["cwd"] != workspace_folder.to_string_lossy().as_ref()),
        "no program of the agent ran in the workspace"
    );
    // 5.10 rule 3: not even a side process of the start (`config/read`).
    let asked: Vec<String> = std::fs::read_to_string(c.bin.join("sides.jsonl"))
        .unwrap_or_default()
        .lines()
        .map(|line| {
            let side: serde_json::Value = serde_json::from_str(line).expect("JSON");
            side["asked"].as_str().unwrap_or_default().to_string()
        })
        .collect();
    assert!(asked.iter().all(|asked| asked != "config/read"), "{asked:?}");
    assert_eq!(c.listed(&chat.chat_id).queued, 1, "the prompt stays ACCEPTED");

    let read = |kind: pb::AgentKind| {
        Body::ReadProjectConfig(pb::ReadProjectConfig {
            workspace_id: c.workspace.workspace_id.clone(),
            kind: kind as i32,
        })
    };
    let Ok(Outcome::ProjectConfig(shown)) = c.run(read(pb::AgentKind::Codex)).await else {
        panic!("read_project_config");
    };
    let paths: Vec<&str> = shown.files.iter().map(|file| file.path.as_str()).collect();
    assert_eq!(paths, [".codex/", ".codex/config.toml"]);
    assert!(!shown.files[1].plain && shown.files[1].text.contains("[mcp_servers.x]"));
    assert_eq!(shown.digest.len(), 64);
    let error = c.run(read(pb::AgentKind::Unspecified)).await.expect_err("no kind");
    assert_eq!(error.code, pb::ErrorCode::InvalidArgument as i32);

    let allow = |digest: &str| {
        Body::AllowProjectConfig(pb::AllowProjectConfig {
            workspace_id: c.workspace.workspace_id.clone(),
            kind: pb::AgentKind::Codex as i32,
            digest: digest.to_string(),
        })
    };
    let error = c.run(allow("nope")).await.expect_err("not a digest");
    assert_eq!(error.code, pb::ErrorCode::InvalidArgument as i32);
    let error = c.run(allow(&"0".repeat(64))).await.expect_err("bytes that the owner did not see");
    assert_eq!(error.code, pb::ErrorCode::FailedPrecondition as i32);
    assert!(matches!(c.run(allow(&shown.digest)).await, Ok(Outcome::Done(_))));
    c.retry(&chat.chat_id).await;
    c.turns(&chat.chat_id, 1).await;
    assert_eq!(c.chat_starts().len(), 1);

    // One more byte: refused again at the next start.
    c.stop_chat(&chat.chat_id).await;
    write(
        &config,
        "model = \"gpt-5.6\"\n[mcp_servers.x]\ncommand = \"node\"\nargs = [\"x.js\"]\n#",
    );
    c.send(&chat.chat_id, "Reply with the single word pong").await;
    c.wait(&chat.chat_id, "a second refusal", |events| {
        notices(events).iter().filter(|notice| notice.action == "project_config").count() >= 2
    })
    .await;
    assert_eq!(c.chat_starts().len(), 1);
    // Allowed again, then a new file: refused again.
    let Ok(Outcome::ProjectConfig(shown)) = c.run(read(pb::AgentKind::Codex)).await else {
        panic!("read_project_config");
    };
    assert!(matches!(c.run(allow(&shown.digest)).await, Ok(Outcome::Done(_))));
    write(&c.folder().join(".codex/hooks.json"), "{}");
    c.retry(&chat.chat_id).await;
    let events = c
        .wait(&chat.chat_id, "a third refusal", |events| {
            notices(events).iter().filter(|notice| notice.action == "project_config").count() >= 3
        })
        .await;
    let last = notices(&events).into_iter().rfind(|notice| notice.action == "project_config");
    assert!(last.is_some_and(|notice| notice.text.contains(".codex/hooks.json")));
    assert_eq!(c.chat_starts().len(), 1, "no start after the new file");
}

/// A plain `config.toml` alone starts with no notice; the same file beside
/// any other file in `.codex/` does not (19.2).
#[tokio::test(flavor = "multi_thread")]
async fn e59_a_plain_project_config_starts_and_one_more_file_does_not() {
    let c = CodexWorld::new("text", &FLAGS).await;
    c.set("one-process", "1");
    write(&c.folder().join(".codex/config.toml"), "model = \"gpt-5.6\" # the small one\n");
    let chat = c.chat().await;
    c.send(&chat.chat_id, "Reply with the single word pong").await;
    let events = c.turns(&chat.chat_id, 1).await;
    assert!(
        notices(&events).iter().all(|notice| notice.action.is_empty()),
        "{:?}",
        notices(&events)
    );
    c.stop_chat(&chat.chat_id).await;
    write(&c.folder().join(".codex/notes.md"), "plain words");
    c.send(&chat.chat_id, "Reply with the single word pong").await;
    let notice = c.notice(&chat.chat_id, "This workspace has config of Codex").await;
    assert_eq!(notice.subject, ".codex/notes.md");
    assert_eq!(c.chat_starts().len(), 1);
}

/// The names of the owner's servers (19.2, `config-read`): a name that a
/// bare key cannot hold fails the start with the notice of 5.8 rule 4, and
/// no chat process starts.
#[tokio::test(flavor = "multi_thread")]
async fn e59_a_server_name_that_cannot_be_turned_off_fails_the_start() {
    let c = CodexWorld::new("text", &FLAGS).await;
    c.ask_mode("codex").await;
    c.set("side-fixture", "config-read");
    let chat = c.chat().await;
    c.send(&chat.chat_id, "Reply with the single word pong").await;
    let notice = c.notice(&chat.chat_id, "has a name that Bastion cannot turn off").await;
    assert_eq!(
        notice.text,
        "The MCP server a.b of Codex has a name that Bastion cannot turn off. Rename it in the config of Codex."
    );
    assert_eq!(notice.action, "retry");
    assert!(!c.starts().is_empty(), "the side process ran");
    assert!(c.chat_starts().is_empty(), "no chat process");
}

/// A request of the agent with no open turn: an approval is declined at
/// once, another request gets `-32601` (5.8; E51 round 2, point 3).
#[tokio::test(flavor = "multi_thread")]
async fn e59_requests_of_the_agent_with_no_turn_are_answered_at_once() {
    let c = CodexWorld::new("text", &FLAGS).await;
    c.set("mode", "ask-early");
    let chat = c.chat().await;
    c.send(&chat.chat_id, "one").await;
    let events = c.turns(&chat.chat_id, 1).await;
    let sent = c.sent(&chat.chat_id);
    assert!(sent.contains(&json!({"id": 0, "result": {"decision": "decline"}})), "{sent:?}");
    assert!(sent.contains(&json!({"id": 1, "error": {"code": -32601, "message": "not supported by this host"}})));
    assert!(approvals(&events).is_empty());
    assert!(
        notices(&events)
            .iter()
            .any(|notice| notice.text.contains("does not support yet (item/tool/requestUserInput)"))
    );
}

/// A resume that the agent refuses (5.5): the notice with `new_session`;
/// `update_chat` with `new_session`, then `retry_chat`: `thread/start`.
#[tokio::test(flavor = "multi_thread")]
async fn e59_a_refused_resume_and_a_new_session() {
    let c = CodexWorld::new("text", &FLAGS).await;
    c.set("mode", "resume-refused");
    let chat = c.chat().await;
    c.send(&chat.chat_id, "one").await;
    c.turns(&chat.chat_id, 1).await;
    c.stop_chat(&chat.chat_id).await;
    c.send(&chat.chat_id, "two").await;
    let notice = c.notice(&chat.chat_id, "could not find the session of this chat").await;
    assert_eq!(notice.text, "Codex could not find the session of this chat.");
    assert_eq!(notice.action, "new_session");
    assert_eq!(c.listed(&chat.chat_id).queued, 1, "the prompt waits");
    let update = Body::UpdateChat(pb::UpdateChat {
        chat_id: chat.chat_id.clone(),
        new_session: Some(true),
        ..Default::default()
    });
    let Ok(Outcome::Chat(updated)) = c.run(update).await else {
        panic!("update_chat");
    };
    assert!(updated.native_session_id.is_empty());
    c.retry(&chat.chat_id).await;
    c.turns(&chat.chat_id, 2).await;
    let threads: Vec<String> = c
        .sent(&chat.chat_id)
        .iter()
        .filter_map(|line| {
            line["method"]
                .as_str()
                .filter(|method| method.starts_with("thread/"))
                .map(str::to_string)
        })
        .collect();
    assert_eq!(threads, ["thread/start", "thread/resume", "thread/start"]);
}

/// A process that ends before its handshake is done: a failed start with
/// `retry`, and the prompt waits.
#[tokio::test(flavor = "multi_thread")]
async fn e59_a_process_that_ends_in_its_handshake() {
    let c = CodexWorld::new("text", &FLAGS).await;
    c.set("mode", "ends-early");
    let chat = c.chat().await;
    c.send(&chat.chat_id, "one").await;
    let notice = c.notice(&chat.chat_id, "ended before it answered the start request").await;
    assert_eq!(notice.action, "retry");
    assert_eq!(c.listed(&chat.chat_id).queued, 1);
}

/// `AGENT_INIT_WAIT` at its limit: no answer to `initialize`.
#[tokio::test(flavor = "multi_thread")]
async fn e59_the_wait_for_an_answer_of_the_handshake() {
    let c = CodexWorld::new("text", &FLAGS).await;
    c.set("mode", "silent");
    c.w.engine.set_agent_waits(short(|waits| waits.init = Duration::from_millis(800)));
    let chat = c.chat().await;
    let started = Instant::now();
    c.send(&chat.chat_id, "one").await;
    let notice = c.notice(&chat.chat_id, "did not answer the start request").await;
    assert!(started.elapsed() >= Duration::from_millis(800));
    assert_eq!((notice.level(), notice.action.as_str()), (pb::NoticeLevel::Error, "retry"));
    c.wait_listed(&chat.chat_id, "stopped", |chat| chat.state() == pb::SessionState::Exited)
        .await;
    assert_eq!(c.notes(&chat.chat_id, "exit")[0]["reason"], "stopped");
    assert_eq!(c.listed(&chat.chat_id).queued, 1, "the prompt waits");
}

/// `AGENT_INIT_MAX` at its limit: `initialize` is answered, the thread
/// never is, and each request has a long wait.
#[tokio::test(flavor = "multi_thread")]
async fn e59_the_wait_for_the_whole_handshake() {
    let c = CodexWorld::new("text", &FLAGS).await;
    c.set("mode", "slow-thread");
    c.w.engine
        .set_agent_waits(short(|waits| waits.init_max = Duration::from_millis(900)));
    let chat = c.chat().await;
    let started = Instant::now();
    c.send(&chat.chat_id, "one").await;
    let notice = c.notice(&chat.chat_id, "did not answer the start request").await;
    assert!(started.elapsed() >= Duration::from_millis(900) && started.elapsed() < Duration::from_secs(50));
    assert_eq!(notice.action, "retry");
}

/// `HUB_READY_WAIT` at its limit: no start notification of the hub. The
/// chat goes on with no hub, and the notice says it with `retry`.
#[tokio::test(flavor = "multi_thread")]
async fn e59_the_wait_for_the_hub() {
    let c = CodexWorld::new("text", &FLAGS).await;
    c.set("mode", "no-hub");
    c.w.engine
        .set_agent_waits(short(|waits| waits.hub_ready = Duration::from_millis(700)));
    let chat = c.chat().await;
    let started = Instant::now();
    c.send(&chat.chat_id, "one").await;
    let events = c.turns(&chat.chat_id, 1).await;
    assert!(started.elapsed() >= Duration::from_millis(700));
    let notice = notices(&events)
        .into_iter()
        .find(|notice| notice.text == "The tools of Bastion did not start in this chat.")
        .expect("the notice of the hub");
    assert_eq!(notice.action, "retry");
    assert_eq!(
        events.iter().find_map(turn_completed).expect("end").status(),
        pb::TurnStatus::Completed
    );
}

/// `AGENT_REQUEST_WAIT` at its limit: no answer to `turn/start`. The notice
/// "<name> does not answer." with `retry`, the process stops, and the turn
/// ends by the note `exit`.
#[tokio::test(flavor = "multi_thread")]
async fn e59_the_wait_for_the_answer_to_turn_start() {
    let c = CodexWorld::new("text", &FLAGS).await;
    c.set("mode", "no-turn-answer");
    c.w.engine
        .set_agent_waits(short(|waits| waits.request = Duration::from_millis(700)));
    let chat = c.chat().await;
    c.send(&chat.chat_id, "one").await;
    let events = c.turns(&chat.chat_id, 1).await;
    let notice = notices(&events)
        .into_iter()
        .find(|notice| notice.text == "Codex does not answer.")
        .expect("the notice");
    assert_eq!((notice.level(), notice.action.as_str()), (pb::NoticeLevel::Error, "retry"));
    let ended = events.iter().find_map(turn_completed).expect("end");
    assert_eq!(ended.status(), pb::TurnStatus::Failed);
    assert_eq!(c.notes(&chat.chat_id, "exit")[0]["reason"], "stopped");
}

/// `AGENT_INTERRUPT_WAIT` at its limit, from the command: `turn/interrupt`
/// is answered, the turn never ends, the process stops.
#[tokio::test(flavor = "multi_thread")]
async fn e59_the_wait_for_the_end_of_an_interrupted_turn() {
    let c = CodexWorld::new("text", &FLAGS).await;
    c.set("mode", "no-turn-end");
    c.w.engine
        .set_agent_waits(short(|waits| waits.interrupt = Duration::from_millis(700)));
    let chat = c.chat().await;
    c.send(&chat.chat_id, "one").await;
    c.wait(&chat.chat_id, "the turn started", |events| {
        events.iter().any(|event| matches!(event.body, Some(EventBody::TurnStarted(_))))
    })
    .await;
    // The native turn is known once `turn/start` is answered.
    let deadline = Instant::now() + Duration::from_secs(30);
    while c
        .journal(&chat.chat_id)
        .iter()
        .all(|(source, line)| *source != Source::Agent || line["result"]["turn"]["id"].is_null())
    {
        assert!(Instant::now() < deadline, "turn/start was never answered");
        tokio::time::sleep(Duration::from_millis(25)).await;
    }
    let started = Instant::now();
    c.interrupt(&chat.chat_id).await;
    let events = c.turns(&chat.chat_id, 1).await;
    assert!(started.elapsed() >= Duration::from_millis(700));
    assert_eq!(c.sent_requests(&chat.chat_id, "turn/interrupt")[0]["params"]["turnId"], "turn-1");
    assert_eq!(
        events.iter().find_map(turn_completed).expect("end").status(),
        pb::TurnStatus::Failed
    );
    assert_eq!(c.notes(&chat.chat_id, "exit")[0]["reason"], "stopped");
}

/// `PROBE_WAIT` at its limit: the side process of `config/read` does not
/// answer. The start fails with the notice of 5.8 rule 3.
#[tokio::test(flavor = "multi_thread")]
async fn e59_the_wait_for_a_side_process() {
    let c = CodexWorld::new("text", &FLAGS).await;
    c.set("side-mode", "silent");
    c.w.engine.set_agent_waits(short(|waits| waits.probe = Duration::from_millis(700)));
    let chat = c.chat().await;
    let started = Instant::now();
    c.send(&chat.chat_id, "one").await;
    let notice = c.notice(&chat.chat_id, "Bastion could not read the MCP servers of Codex.").await;
    assert!(started.elapsed() >= Duration::from_millis(700));
    assert_eq!(notice.action, "retry");
    assert!(c.chat_starts().is_empty());
}

/// The limit probe of a Codex account (12.3): a side process with
/// `account/rateLimits/read`; rows with the kind `codex` as their agent.
#[tokio::test(flavor = "multi_thread")]
async fn e59_the_limit_probe_of_a_codex_account() {
    let c = CodexWorld::new("text", &FLAGS).await;
    c.set("side-fixture", "limits");
    let chat = c.chat().await;
    c.send(&chat.chat_id, "one").await;
    let deadline = Instant::now() + Duration::from_secs(60);
    let samples = loop {
        let samples = c.w.store.lock().expect("lock").limit_samples_of(&chat.chat_id).expect("the rows");
        if !samples.is_empty() {
            break samples;
        }
        assert!(Instant::now() < deadline, "no sample");
        tokio::time::sleep(Duration::from_millis(50)).await;
    };
    let mut windows: Vec<String> = samples.iter().map(|sample| sample.window.clone()).collect();
    windows.sort();
    windows.dedup();
    assert_eq!(windows, ["codex:primary:300", "codex:secondary:10080"]);
    assert!(
        samples
            .iter()
            .all(|sample| sample.agent == "codex" && sample.source == "probe" && sample.account == "a")
    );
}

/// A repository that the agent made inside the workspace (5.7 rule 8): the
/// notice with `nested_repo` for each, and "Remove it".
#[tokio::test(flavor = "multi_thread")]
async fn e59_a_nested_repository_is_reported_and_removed() {
    let c = CodexWorld::new("text", &FLAGS).await;
    c.set("mode", "nested");
    let chat = c.chat().await;
    c.send(&chat.chat_id, "one").await;
    let events = c.turns(&chat.chat_id, 1).await;
    let mut reported: Vec<(String, String)> = notices(&events)
        .into_iter()
        .filter(|notice| notice.action == "nested_repo")
        .map(|notice| (notice.subject, notice.text))
        .collect();
    reported.sort();
    assert_eq!(
        reported,
        [
            (
                "inner".to_string(),
                "The agent made a git repository inside this workspace: inner".to_string()
            ),
            (
                "linked".to_string(),
                "The agent made a git repository inside this workspace: linked".to_string()
            ),
        ]
    );
    let workspace_id = c.workspace.workspace_id.clone();
    let remove = |path: &str| {
        Body::RemoveNestedRepo(pb::RemoveNestedRepo {
            workspace_id: workspace_id.clone(),
            path: path.to_string(),
        })
    };
    for bad in ["../linked", "README.md"] {
        let error = c.run(remove(bad)).await.expect_err(bad);
        assert_eq!(error.code, pb::ErrorCode::InvalidArgument as i32, "{bad}");
    }
    assert!(git(&c.folder(), &["ls-files", "-s", "linked"]).starts_with("160000 "));
    assert!(matches!(c.run(remove("linked")).await, Ok(Outcome::Done(_))));
    assert!(
        git(&c.folder(), &["ls-files", "-s", "linked"]).is_empty(),
        "the gitlink left the index"
    );
    assert!(git(&c.folder(), &["ls-files"]).contains("README.md"), "and nothing else did");
    assert!(!c.folder().join("linked").exists());
    let trash = c.w.top.join("root/state/trash").join(&workspace_id);
    let place = std::fs::read_dir(&trash)
        .expect("the trash")
        .next()
        .expect("one")
        .expect("entry")
        .path();
    assert!(place.join("repository/git-removed").is_dir());
    assert!(!place.join("repository/.git").exists());
    assert_eq!(std::fs::read_to_string(place.join("origin.txt")).expect("origin"), "linked\n");
    assert!(matches!(c.run(remove("inner")).await, Ok(Outcome::Done(_))));
    assert!(!c.folder().join("inner").exists());
    let error = c.run(remove("inner")).await.expect_err("removed already");
    assert_eq!(error.code, pb::ErrorCode::InvalidArgument as i32);
}

/// `create_chat` with an agent (CONTRACTS-5.md 3.3, 3.6, 13.1): an entry
/// that the registry does not hold is `NOT_FOUND`; the capabilities of the
/// column "from the start"; the account `a`, or one of the organization of
/// that kind.
#[tokio::test(flavor = "multi_thread")]
async fn e59_create_chat_takes_an_agent_of_the_registry() {
    let c = CodexWorld::new("text", &FLAGS).await;
    let error = c.chat_of("nobody", "").await.expect_err("no such agent");
    assert_eq!(error.code, pb::ErrorCode::NotFound as i32);
    let acp = c.chat_of("opencode", "").await.expect("an OpenCode chat");
    assert_eq!((acp.agent.as_str(), acp.account.as_str()), ("opencode", "a"));
    assert_eq!(acp.capabilities, ["model_list"]);
    let error = c.chat_of("opencode", "b").await.expect_err("one account");
    assert_eq!(error.code, pb::ErrorCode::NotFound as i32);
    let error = c.chat_of("codex", "b").await.expect_err("not an account of the organization");
    assert_eq!(error.code, pb::ErrorCode::NotFound as i32);
    let claude = c.chat_of("claude", "").await.expect("a Claude chat");
    assert_eq!(
        claude.capabilities,
        ["images", "model_list", "effort", "deny_message", "account", "limits", "steer"]
    );
}
