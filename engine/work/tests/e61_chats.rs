//! Tests of card E61 through the whole engine, with the replay agents of
//! `tests/codex-stream/` and `tests/opencode-acp/` and their stand-ins: the
//! agent and the account of a new chat (3.3, 13.1), capabilities (3.6), a
//! model provider (17.2), the change of account of Codex (13.2), the limit
//! rule (12.4), the action of each notice of the level `error` (18.6), the
//! start of a Codex or ACP process beside the lock of the chat (lead items
//! 2 and 20), and the findings of the checkers of E59 and E60 that this
//! card fixes.
//!
//! No real agent runs: `claude` is a script or the replay agent of
//! `tests/claude-stream/`, named by `claude_path`; an entry whose program
//! must not be found has a command that no `PATH` holds.

mod common;

use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use common::acp_world::AcpWorld;
use common::codex_world::{CodexWorld, items, notices, turn_completed};
use common::{git, write};
use pitwall_protocol::ids::new_id;
use pitwall_protocol::pb;
use pitwall_protocol::pb::agent_event::Body as EventBody;
use pitwall_protocol::pb::command::Body;
use pitwall_protocol::pb::command_result::Result as Outcome;
use pitwall_term::registry::Upper;
use pitwall_work::chats::AgentWaits;
use serde_json::{Value, json};

/// The flags of the replay agent of Codex for every row but the one of
/// 5.8 rule 5 (19.2).
const FLAGS: [&str; 2] = ["--hub-ready", "--only-hub"];

/// The thread of the recording `text` of Codex.
const TEXT_THREAD: &str = "01a1d054-29c4-76b3-ae9f-7d7e6775e80c";

/// The thread of the stand-in of Codex.
const STAND_IN_THREAD: &str = "11111111-2222-4333-8444-555555555555";

fn short(edit: impl FnOnce(&mut AgentWaits)) -> AgentWaits {
    let mut waits = AgentWaits::default();
    edit(&mut waits);
    waits
}

/// Adds accounts `(kind, name)` to the organization of the project.
fn add_accounts(c: &CodexWorld, accounts: &[(&str, &str)]) {
    let store = c.w.store.lock().expect("the store");
    let mut organization = store
        .organization(&c.project.organization_id)
        .expect("read")
        .expect("the organization");
    for (agent, name) in accounts {
        organization.accounts.push(pb::AgentAccount {
            account_id: new_id(),
            agent: agent.to_string(),
            name: name.to_string(),
        });
    }
    store.update_organization(&organization).expect("update");
}

async fn create(c: &CodexWorld, agent: &str, account: &str, model: &str) -> Result<pb::Chat, pb::Error> {
    let body = Body::CreateChat(pb::CreateChat {
        workspace_id: c.workspace.workspace_id.clone(),
        agent: agent.to_string(),
        account: account.to_string(),
        model: model.to_string(),
        ..Default::default()
    });
    match c.run(body).await {
        Ok(Outcome::Chat(chat)) => Ok(chat),
        Ok(other) => panic!("create_chat: {other:?}"),
        Err(error) => Err(error),
    }
}

async fn update(c: &CodexWorld, update: pb::UpdateChat) -> Result<pb::Chat, pb::Error> {
    match c.run(Body::UpdateChat(update)).await {
        Ok(Outcome::Chat(chat)) => Ok(chat),
        Ok(other) => panic!("update_chat: {other:?}"),
        Err(error) => Err(error),
    }
}

async fn upsert(c: &CodexWorld, agent: pb::Agent) {
    let done = c.run(Body::UpsertAgent(pb::UpsertAgent { agent: Some(agent) })).await;
    assert!(matches!(done, Ok(Outcome::Agent(_))), "{done:?}");
}

fn names(list: &[String]) -> Vec<&str> {
    list.iter().map(String::as_str).collect()
}

fn code(error: pb::Error) -> pb::ErrorCode {
    pb::ErrorCode::try_from(error.code).unwrap_or(pb::ErrorCode::Unspecified)
}

/// The variables of `starts.jsonl` of one start.
fn env_of(start: &Value) -> Value {
    start["env"].clone()
}

/// A Codex entry `codex-local` with the model provider `local` and two
/// models; its program is the wrapper of the world.
async fn provider_entry(c: &CodexWorld) {
    upsert(
        c,
        pb::Agent {
            agent_id: "codex-local".into(),
            kind: pb::AgentKind::Codex as i32,
            name: "Codex local".into(),
            command: vec!["codex".into()],
            model_provider: Some(pb::ModelProvider {
                provider: "local".into(),
                models: vec!["qwen-coder".into(), "qwen-big".into()],
            }),
            ..Default::default()
        },
    )
    .await;
    let file = c.w.top.join("root/state/settings.json");
    let mut settings: Value = serde_json::from_str(&std::fs::read_to_string(&file).expect("settings")).expect("JSON");
    settings["agent_paths"]["codex-local"] = json!(c.bin.join("codex"));
    write(&file, &settings.to_string());
}

/// `claude_path` of the settings names `bin/claude` with this script.
fn claude(c: &CodexWorld, script: &str) -> PathBuf {
    let path = c.bin.join("claude");
    write(&path, script);
    std::fs::set_permissions(&path, std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("mode");
    let file = c.w.top.join("root/state/settings.json");
    let mut settings: Value = serde_json::from_str(&std::fs::read_to_string(&file).expect("settings")).expect("JSON");
    settings["claude_path"] = json!(path);
    write(&file, &settings.to_string());
    path
}

/// The replay agent of Claude with a recording.
fn claude_replay(c: &CodexWorld, fixture: &str) {
    let replay = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../tests/claude-stream/replay_agent.py");
    let replay = std::fs::canonicalize(replay).expect("the replay agent");
    claude(
        c,
        &format!("#!/bin/sh\nexec python3 '{}' --fixture {fixture} \"$@\"\n", replay.display()),
    );
}

/// The newest `session_started` of the stored events.
fn session_started(events: &[pb::AgentEvent]) -> Option<pb::SessionStarted> {
    events.iter().rev().find_map(|event| match &event.body {
        Some(EventBody::SessionStarted(started)) => Some(started.clone()),
        _ => None,
    })
}

// --------------------------------------------- the agent of a chat (3.3)

/// `create_chat` with each built-in agent: the agent, the account `a`, and
/// the capabilities of the column "from the start" (3.6), also stored.
#[tokio::test(flavor = "multi_thread")]
async fn e61_create_chat_with_each_agent() {
    let c = CodexWorld::new("text", &FLAGS).await;
    let cases = [
        ("", "claude", vec!["images", "effort", "deny_message", "account", "limits"]),
        ("claude", "claude", vec!["images", "effort", "deny_message", "account", "limits"]),
        ("codex", "codex", vec!["images", "model_list", "effort", "account", "limits"]),
        ("opencode", "opencode", vec!["model_list"]),
    ];
    for (asked, agent, capabilities) in cases {
        let chat = create(&c, asked, "", "").await.expect("a chat");
        assert_eq!((chat.agent.as_str(), chat.account.as_str()), (agent, "a"), "{asked:?}");
        assert_eq!(names(&chat.capabilities), capabilities, "{asked:?}");
        let stored = c.w.store.lock().expect("lock").chat_capabilities(&chat.chat_id).expect("stored");
        assert_eq!(names(&stored), capabilities);
        assert_eq!(c.listed(&chat.chat_id).agent, agent);
    }
}

/// An agent that the registry does not hold: `NOT_FOUND`, and no chat.
#[tokio::test(flavor = "multi_thread")]
async fn e61_create_chat_with_an_unknown_agent() {
    let c = CodexWorld::new("text", &FLAGS).await;
    let error = create(&c, "no-such-agent", "", "").await.expect_err("not in the registry");
    assert_eq!(code(error), pb::ErrorCode::NotFound);
    assert!(c.w.store.lock().expect("lock").chats().expect("read").is_empty());
}

// ------------------------------------------------------- accounts (13.1)

/// The accounts of a chat are those of its kind: a Codex chat with no
/// account takes the first account of the kind `codex` (not `a`, not one
/// of `claude`); an account of another kind is `NOT_FOUND`; an ACP chat
/// takes `a` only, at `create_chat` and at `update_chat`.
#[tokio::test(flavor = "multi_thread")]
async fn e61_the_account_of_a_chat_is_one_of_its_kind() {
    let c = CodexWorld::new("text", &FLAGS).await;
    add_accounts(&c, &[("claude", "work"), ("codex", "c1"), ("codex", "c2"), ("acp", "x")]);
    let codex = create(&c, "codex", "", "").await.expect("a Codex chat");
    assert_eq!(codex.account, "c1", "the first account of the kind codex");
    assert_eq!(create(&c, "codex", "c2", "").await.expect("c2").account, "c2");
    assert_eq!(create(&c, "codex", "a", "").await.expect("a").account, "a");
    let error = create(&c, "codex", "work", "").await.expect_err("an account of claude");
    assert_eq!(code(error), pb::ErrorCode::NotFound);
    assert_eq!(create(&c, "", "", "").await.expect("claude").account, "work");
    let error = create(&c, "claude", "c1", "").await.expect_err("an account of codex");
    assert_eq!(code(error), pb::ErrorCode::NotFound);
    let acp = create(&c, "opencode", "", "").await.expect("an ACP chat");
    assert_eq!(acp.account, "a");
    for other in ["x", "c1", "work"] {
        let error = create(&c, "opencode", other, "").await.expect_err("one account");
        assert_eq!(code(error), pb::ErrorCode::NotFound, "{other}");
    }

    // `update_chat` with an account: the same rules.
    let to = |chat: &pb::Chat, account: &str| pb::UpdateChat {
        chat_id: chat.chat_id.clone(),
        account: Some(account.to_string()),
        ..Default::default()
    };
    let error = update(&c, to(&codex, "work")).await.expect_err("an account of claude");
    assert_eq!(code(error), pb::ErrorCode::NotFound);
    let error = update(&c, to(&codex, "c2")).await.expect_err("never logged in on this host");
    assert_eq!(code(error), pb::ErrorCode::FailedPrecondition);
    std::fs::create_dir_all(c.w.top.join("home/.codex-c2")).expect("the folder of c2");
    assert_eq!(update(&c, to(&codex, "c2")).await.expect("c2").account, "c2");
    assert_eq!(update(&c, to(&codex, "a")).await.expect("a").account, "a");
    let error = update(&c, to(&acp, "x")).await.expect_err("one account");
    assert_eq!(code(error), pb::ErrorCode::NotFound);
    assert_eq!(update(&c, to(&acp, "a")).await.expect("a").account, "a");
}

/// A Codex chat on account `b` runs with `CODEX_HOME` = `<home>/.codex-b`,
/// its side process too; on `a` with no `CODEX_HOME` (13.1).
#[tokio::test(flavor = "multi_thread")]
async fn e61_codex_home_is_the_folder_of_the_account() {
    let c = CodexWorld::new("text", &FLAGS).await;
    c.set("one-process", "1");
    add_accounts(&c, &[("codex", "b")]);
    let chat = create(&c, "codex", "b", "").await.expect("a chat on b");
    c.send(&chat.chat_id, "Reply with the single word pong").await;
    c.turns(&chat.chat_id, 1).await;
    let home = c.w.top.join("home/.codex-b").to_string_lossy().into_owned();
    let starts = c.starts();
    assert!(starts.len() >= 2, "a side process and the chat process: {starts:?}");
    for start in &starts {
        assert_eq!(env_of(start)["CODEX_HOME"], home.as_str(), "{start}");
    }
    let process = c.notes(&chat.chat_id, "process");
    assert_eq!(process[0]["account"], "b");

    let on_a = create(&c, "codex", "a", "").await.expect("a chat on a");
    c.send(&on_a.chat_id, "Reply with the single word pong").await;
    c.turns(&on_a.chat_id, 1).await;
    let last = c.chat_starts().pop().expect("a start");
    assert!(env_of(&last).get("CODEX_HOME").is_none(), "{last}");
}

// ----------------------------------------------------- capabilities (3.6)

/// After the handshake of each recording the chat has the capabilities
/// that the agent gave, stored and on the `host` stream: Codex its five,
/// OpenCode `images` from `promptCapabilities.image` and `model_list`.
#[tokio::test(flavor = "multi_thread")]
async fn e61_capabilities_after_the_handshake_of_each_kind() {
    let a = AcpWorld::new("text").await;
    a.c.play("text", &FLAGS);
    let codex = a.c.chat().await;
    a.c.send(&codex.chat_id, "Reply with the single word pong").await;
    let events = a.c.turns(&codex.chat_id, 1).await;
    let started = session_started(&events).expect("session_started");
    assert_eq!(
        names(&started.capabilities),
        ["images", "model_list", "effort", "account", "limits"]
    );
    a.c.wait_listed(&codex.chat_id, "the capabilities", |chat| chat.capabilities == started.capabilities)
        .await;

    // The two wrappers count their starts in one file: OpenCode plays its
    // process 1.
    a.c.set("count", "0");
    let opencode = a.chat_of("opencode", "opencode/deepseek-v4.1-flash-free").await;
    assert_eq!(names(&opencode.capabilities), ["model_list"], "from the start");
    a.c.send(&opencode.chat_id, "Reply with the single word pong").await;
    let events = a.c.turns(&opencode.chat_id, 1).await;
    let started = session_started(&events).expect("session_started");
    assert!(
        names(&started.capabilities).starts_with(&["images", "model_list"]),
        "{:?}",
        started.capabilities
    );
    a.c.wait_listed(&opencode.chat_id, "the capabilities", |chat| {
        chat.capabilities == started.capabilities
    })
    .await;
    let stored =
        a.c.w
            .store
            .lock()
            .expect("lock")
            .chat_capabilities(&opencode.chat_id)
            .expect("stored");
    assert_eq!(stored, started.capabilities);
    // They are there after a restart.
    let mut c = a.c;
    c.w.restart(true).await;
    assert_eq!(c.listed(&opencode.chat_id).capabilities, started.capabilities);
}

/// A Codex entry with a model provider (13.1, 17.2, 3.6): the account
/// `provider:<p>` (an account in the command is `INVALID_ARGUMENT`), the
/// first model, no `account` and no `limits` from the start and after the
/// handshake, the flag of the provider, no `CODEX_HOME`, and its account
/// does not change.
#[tokio::test(flavor = "multi_thread")]
async fn e61_a_codex_entry_with_a_model_provider() {
    let c = CodexWorld::new("text", &FLAGS).await;
    c.set("one-process", "1");
    provider_entry(&c).await;
    add_accounts(&c, &[("codex", "b")]);
    let error = create(&c, "codex-local", "b", "").await.expect_err("no account to choose");
    assert_eq!(code(error), pb::ErrorCode::InvalidArgument);
    let chat = create(&c, "codex-local", "", "").await.expect("a chat");
    assert_eq!(chat.account, "provider:local");
    assert_eq!(chat.model, "qwen-coder", "the first model of the provider");
    assert_eq!(names(&chat.capabilities), ["images", "model_list", "effort"]);
    c.send(&chat.chat_id, "Reply with the single word pong").await;
    let events = c.turns(&chat.chat_id, 1).await;
    assert!(session_started(&events).is_some());
    let listed = c.listed(&chat.chat_id);
    assert_eq!(
        names(&listed.capabilities),
        ["images", "model_list", "effort"],
        "the decoder's five, less two"
    );
    let start = c.chat_starts().pop().expect("the start");
    let argv = CodexWorld::argv(&start);
    assert!(argv.windows(2).any(|pair| pair == ["-c", "model_provider=\"local\""]), "{argv:?}");
    assert!(env_of(&start).get("CODEX_HOME").is_none());
    assert_eq!(c.sent_requests(&chat.chat_id, "turn/start")[0]["params"]["model"], "qwen-coder");
    let error = update(
        &c,
        pb::UpdateChat {
            chat_id: chat.chat_id.clone(),
            account: Some("b".into()),
            ..Default::default()
        },
    )
    .await
    .expect_err("no change of account");
    assert_eq!(code(error), pb::ErrorCode::InvalidArgument);
    // A model set back to empty is the first again (17.2).
    let changed = update(
        &c,
        pb::UpdateChat {
            chat_id: chat.chat_id.clone(),
            model: Some("qwen-big".into()),
            ..Default::default()
        },
    )
    .await
    .expect("a model");
    assert_eq!(changed.model, "qwen-big");
    let back = update(
        &c,
        pb::UpdateChat {
            chat_id: chat.chat_id.clone(),
            model: Some(String::new()),
            ..Default::default()
        },
    )
    .await
    .expect("empty");
    assert_eq!(back.model, "qwen-coder");
}

/// 17.2 (E60 checker): an OpenCode entry with a model provider and an empty
/// model gives a chat the model `<provider>/<first of models>`, which the
/// handshake sets.
#[tokio::test(flavor = "multi_thread")]
async fn e61_an_opencode_entry_with_a_model_provider_takes_its_first_model() {
    let a = AcpWorld::new("text").await;
    upsert(
        &a.c,
        pb::Agent {
            agent_id: "opencode-local".into(),
            kind: pb::AgentKind::Acp as i32,
            name: "OpenCode local".into(),
            command: vec!["opencode".into(), "acp".into()],
            flavor: "opencode".into(),
            model_provider: Some(pb::ModelProvider {
                provider: "opencode".into(),
                models: vec!["deepseek-v4.1-flash-free".into()],
            }),
            ..Default::default()
        },
    )
    .await;
    let file = a.c.w.top.join("root/state/settings.json");
    let mut settings: Value = serde_json::from_str(&std::fs::read_to_string(&file).expect("settings")).expect("JSON");
    settings["agent_paths"]["opencode-local"] = settings["agent_paths"]["opencode"].clone();
    write(&file, &settings.to_string());
    let chat = a.chat_of("opencode-local", "").await;
    assert_eq!(chat.model, "opencode/deepseek-v4.1-flash-free");
    assert_eq!(chat.account, "a");
    a.c.send(&chat.chat_id, "Reply with the single word pong").await;
    a.c.turns(&chat.chat_id, 1).await;
    let set = a.c.sent_requests(&chat.chat_id, "session/set_config_option");
    assert_eq!(set[0]["params"]["value"], "opencode/deepseek-v4.1-flash-free");
}

// ---------------------------------------- the change of account (13.2)

/// The session file of a Codex chat goes to the `CODEX_HOME` of the new
/// account at a change by hand: found by its name among the digit folders
/// (not in a folder of another name, not by the ID in the middle of a
/// name), copied to the same relative path, and the next process resumes
/// the thread under the new account.
#[tokio::test(flavor = "multi_thread")]
async fn e61_the_change_of_account_of_codex_copies_the_session_file() {
    let c = CodexWorld::new("text", &FLAGS).await;
    add_accounts(&c, &[("codex", "b")]);
    let home = c.w.top.join("home");
    std::fs::create_dir_all(home.join(".codex-b")).expect("the folder of b");
    let chat = create(&c, "codex", "a", "").await.expect("a chat");
    c.send(&chat.chat_id, "Reply with the single word pong").await;
    c.turns(&chat.chat_id, 1).await;
    c.wait_listed(&chat.chat_id, "the thread", |chat| chat.native_session_id == TEXT_THREAD)
        .await;
    let day = "sessions/2026/11/12";
    let name = format!("rollout-2026-11-12T09-00-00-{TEXT_THREAD}.jsonl");
    write(&home.join(".codex").join(day).join(&name), "{\"the\":\"thread\"}\n");
    // Neither of these is the file of the thread.
    write(&home.join(".codex/sessions/draft/11/12").join(&name), "not a digit folder\n");
    write(
        &home.join(".codex").join(day).join(format!("rollout-x-{TEXT_THREAD}-old.jsonl")),
        "the ID in the middle\n",
    );

    let changed = update(
        &c,
        pb::UpdateChat {
            chat_id: chat.chat_id.clone(),
            account: Some("b".into()),
            ..Default::default()
        },
    )
    .await
    .expect("b");
    // The idle process stops now, and its end makes the change (9.1).
    assert_eq!(changed.account, "a");
    c.wait_listed(&chat.chat_id, "on account b", |chat| chat.account == "b").await;
    let copied = home.join(".codex-b").join(day).join(&name);
    let deadline = Instant::now() + Duration::from_secs(30);
    while !copied.exists() {
        assert!(Instant::now() < deadline, "the session file was not copied");
        tokio::time::sleep(Duration::from_millis(25)).await;
    }
    assert_eq!(std::fs::read_to_string(&copied).expect("read"), "{\"the\":\"thread\"}\n");
    let others: Vec<String> = std::fs::read_dir(home.join(".codex-b").join(day))
        .expect("the folder")
        .map(|entry| entry.expect("an entry").file_name().to_string_lossy().into_owned())
        .collect();
    assert_eq!(others, std::slice::from_ref(&name), "one file, and no temporary name");
    assert!(!home.join(".codex-b/sessions/draft").exists());
    let account = c.notes(&chat.chat_id, "account");
    assert_eq!(account, [json!({"pitwall": "account", "from": "a", "to": "b", "by": "user"})]);

    // Step 3: the next process, under `b`, with `thread/resume`.
    c.set("mode", "resumes");
    c.send(&chat.chat_id, "again").await;
    c.turns(&chat.chat_id, 2).await;
    let start = c.chat_starts().pop().expect("the start");
    assert_eq!(env_of(&start)["CODEX_HOME"], home.join(".codex-b").to_string_lossy().as_ref());
    let resumed = c.sent_requests(&chat.chat_id, "thread/resume");
    assert_eq!(resumed[0]["params"]["threadId"], TEXT_THREAD);
}

/// 13.2 step 1: a session ID that is no UUID is not copied, and the change
/// ends with the notice of a resume that failed (5.5), with `new_session`.
#[tokio::test(flavor = "multi_thread")]
async fn e61_a_session_that_is_no_uuid_ends_the_change_with_new_session() {
    let c = CodexWorld::new("text", &FLAGS).await;
    c.set("mode", "odd-thread");
    add_accounts(&c, &[("codex", "b")]);
    std::fs::create_dir_all(c.w.top.join("home/.codex-b")).expect("the folder of b");
    let chat = create(&c, "codex", "a", "").await.expect("a chat");
    c.send(&chat.chat_id, "one").await;
    c.turns(&chat.chat_id, 1).await;
    c.wait_listed(&chat.chat_id, "the thread", |chat| {
        chat.native_session_id == "thread-of-another-form"
    })
    .await;
    update(
        &c,
        pb::UpdateChat {
            chat_id: chat.chat_id.clone(),
            account: Some("b".into()),
            ..Default::default()
        },
    )
    .await
    .expect("b");
    let notice = error_notice(&c, &chat.chat_id, "Codex could not find the session of this chat.", 1).await;
    assert_eq!(notice.action, "new_session");
    c.wait_listed(&chat.chat_id, "on account b", |chat| chat.account == "b").await;
    assert!(!c.w.top.join("home/.codex-b/sessions").exists(), "nothing copied");
}

// ------------------------------------------------- the limit rule (12.4)

/// A Codex turn that ends `FAILED` with `usageLimitExceeded` moves the chat
/// to the next account of the kind `codex` (an account of `claude` is not
/// one), and the engine starts the turn again there with its prompt.
#[tokio::test(flavor = "multi_thread")]
async fn e61_a_codex_turn_at_a_usage_limit_moves_to_the_next_codex_account() {
    let c = CodexWorld::new("text", &FLAGS).await;
    c.set("mode", "limit-once");
    add_accounts(&c, &[("claude", "work"), ("codex", "c")]);
    std::fs::create_dir_all(c.w.top.join("home/.codex-c")).expect("the folder of c");
    std::fs::create_dir_all(c.w.top.join("home/.claude-work")).expect("the folder of work");
    let chat = create(&c, "codex", "a", "").await.expect("a chat");
    c.send(&chat.chat_id, "Reply with the single word pong").await;
    let events = c.turns(&chat.chat_id, 2).await;
    let ended: Vec<pb::TurnCompleted> = events.iter().filter_map(turn_completed).cloned().collect();
    assert_eq!(ended[0].status(), pb::TurnStatus::Failed);
    assert!(ended[0].limit, "the limit of 12.4");
    assert_eq!(ended[1].status(), pb::TurnStatus::Completed);
    assert_eq!(
        c.notes(&chat.chat_id, "account"),
        [json!({"pitwall": "account", "from": "a", "to": "c", "by": "limit"})]
    );
    c.wait_listed(&chat.chat_id, "on account c", |chat| chat.account == "c").await;
    let starts = c.chat_starts();
    assert_eq!(starts.len(), 2);
    assert_eq!(
        env_of(&starts[1])["CODEX_HOME"],
        c.w.top.join("home/.codex-c").to_string_lossy().as_ref()
    );
    let prompts: Vec<Value> = c
        .sent_requests(&chat.chat_id, "turn/start")
        .into_iter()
        .map(|line| line["params"]["input"][0]["text"].clone())
        .collect();
    assert_eq!(
        prompts,
        [json!("Reply with the single word pong"), json!("Reply with the single word pong")]
    );
    assert_eq!(
        c.sent_requests(&chat.chat_id, "thread/resume")[0]["params"]["threadId"],
        STAND_IN_THREAD
    );
}

/// No limit rule for an entry with a model provider (12.4): the chat stays
/// on its account and does not wait.
#[tokio::test(flavor = "multi_thread")]
async fn e61_no_limit_rule_for_a_model_provider() {
    let c = CodexWorld::new("text", &FLAGS).await;
    c.set("mode", "limit-once");
    provider_entry(&c).await;
    add_accounts(&c, &[("codex", "c")]);
    std::fs::create_dir_all(c.w.top.join("home/.codex-c")).expect("the folder of c");
    let chat = create(&c, "codex-local", "", "").await.expect("a chat");
    c.send(&chat.chat_id, "Reply with the single word pong").await;
    c.turns(&chat.chat_id, 1).await;
    c.wait_listed(&chat.chat_id, "idle", |chat| chat.state() == pb::SessionState::Idle)
        .await;
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert!(c.notes(&chat.chat_id, "account").is_empty());
    assert!(c.notes(&chat.chat_id, "limit_wait").is_empty());
    assert_eq!(c.listed(&chat.chat_id).account, "provider:local");
    assert_eq!(c.chat_starts().len(), 1);
}

// ------------------------------------ the action of each notice (18.6)

/// An agent that answers `initialize` with an error, and reads on.
const REFUSING_AGENT: &str = r#"#!/usr/bin/env python3
import json, sys
for line in sys.stdin:
    got = json.loads(line)
    if got.get("type") == "control_request":
        answer = {"subtype": "error", "request_id": got["request_id"], "error": "not today"}
        sys.stdout.write(json.dumps({"type": "control_response", "response": answer}) + "\n")
        sys.stdout.flush()
"#;

/// An agent that answers `initialize` and then reads nothing.
const NOT_READING_AGENT: &str = r#"#!/usr/bin/env python3
import json, sys, time
got = json.loads(sys.stdin.readline())
sys.stdout.write(json.dumps({"type": "control_response", "response": {"subtype": "success", "request_id": got["request_id"]}}) + "\n")
sys.stdout.flush()
time.sleep(600)
"#;

/// The newest notice of the level `error` whose text holds `part`, once it
/// is there, and its count with that text so far.
async fn error_notice(c: &CodexWorld, chat_id: &str, part: &str, count: usize) -> pb::Notice {
    let events = c
        .wait(chat_id, &format!("{count} notices with {part}"), |events| {
            notices(events).iter().filter(|notice| notice.text.contains(part)).count() >= count
        })
        .await;
    let notice = notices(&events)
        .into_iter()
        .rfind(|notice| notice.text.contains(part))
        .expect("the notice");
    assert_eq!(notice.level(), pb::NoticeLevel::Error, "{}", notice.text);
    notice
}

/// The Claude start of part 3 (18.6, the last paragraph): the program not
/// found is `install`; a program that cannot run, one that ends before it
/// answers, one that refuses the start request, and one that does not
/// answer it in the wait are `retry`. The prompt waits each time.
#[tokio::test(flavor = "multi_thread")]
async fn e61_each_failed_start_of_claude_has_its_action() {
    let c = CodexWorld::new("text", &FLAGS).await;
    let program = claude(&c, "#!/bin/sh\nexit 7\n");
    std::fs::remove_file(&program).expect("remove");
    let chat = create(&c, "claude", "", "").await.expect("a chat");
    c.send(&chat.chat_id, "one").await;
    let notice = error_notice(&c, &chat.chat_id, "The agent did not start", 1).await;
    assert_eq!(notice.action, "install", "{}", notice.text);

    // A file that cannot run.
    write(&program, "#!/bin/sh\nexit 0\n");
    std::fs::set_permissions(&program, std::os::unix::fs::PermissionsExt::from_mode(0o644)).expect("mode");
    c.retry(&chat.chat_id).await;
    let notice = error_notice(&c, &chat.chat_id, "The agent did not start", 2).await;
    assert_eq!(notice.action, "retry", "{}", notice.text);

    claude(&c, "#!/bin/sh\nexit 7\n");
    c.retry(&chat.chat_id).await;
    let notice = error_notice(&c, &chat.chat_id, "The agent ended before it answered the start request", 1).await;
    assert_eq!(notice.action, "retry");

    claude(&c, REFUSING_AGENT);
    c.retry(&chat.chat_id).await;
    let notice = error_notice(&c, &chat.chat_id, "not today", 1).await;
    assert_eq!(notice.action, "retry", "the answer to the start request");

    claude(&c, "#!/bin/sh\nexec cat > /dev/null\n");
    c.w.engine.set_agent_waits(short(|waits| waits.init = Duration::from_millis(800)));
    c.retry(&chat.chat_id).await;
    let notice = error_notice(&c, &chat.chat_id, "The agent did not answer the start request", 1).await;
    assert_eq!(notice.action, "retry");
    assert_eq!(c.listed(&chat.chat_id).queued, 1, "the prompt waits");

    // Every notice of the level `error` of the chat has its action.
    let events = c.events(&chat.chat_id).await;
    for notice in notices(&events)
        .into_iter()
        .filter(|notice| notice.level() == pb::NoticeLevel::Error)
    {
        assert!(!notice.action.is_empty(), "{}", notice.text);
    }
}

/// A Claude process that does not read what the engine writes is stopped
/// with `retry` (`AGENT_STOP_WAIT` is 5 seconds: this test takes about 10).
#[tokio::test(flavor = "multi_thread")]
async fn e61_an_agent_that_does_not_read_is_stopped_with_retry() {
    let c = CodexWorld::new("text", &FLAGS).await;
    claude(&c, NOT_READING_AGENT);
    let chat = create(&c, "claude", "", "").await.expect("a chat");
    c.send(&chat.chat_id, &"x".repeat(400_000)).await;
    let notice = error_notice(&c, &chat.chat_id, "The agent does not read what the engine writes.", 1).await;
    assert_eq!(notice.action, "retry");
}

/// A Claude process whose start works: no notice of the level `error`.
#[tokio::test(flavor = "multi_thread")]
async fn e61_a_claude_chat_that_starts_has_no_error_notice() {
    let c = CodexWorld::new("text", &FLAGS).await;
    claude_replay(&c, "text");
    let chat = create(&c, "claude", "", "").await.expect("a chat");
    c.send(&chat.chat_id, "Say that you are ready").await;
    let events = c.turns(&chat.chat_id, 1).await;
    assert!(notices(&events).iter().all(|notice| notice.level() != pb::NoticeLevel::Error));
}

/// Codex (5.2, 3.4, 5.6): an entry whose program is not found asks for its
/// install and runs nothing; a start that fails on an account that is not
/// logged in asks for a login; a turn that failed on a model that the
/// account does not list asks to choose a model.
#[tokio::test(flavor = "multi_thread")]
async fn e61_codex_install_login_and_choose_model() {
    let c = CodexWorld::new("text", &FLAGS).await;
    upsert(
        &c,
        pb::Agent {
            agent_id: "codex-gone".into(),
            kind: pb::AgentKind::Codex as i32,
            name: "Codex gone".into(),
            command: vec!["pitwall-e61-no-such-codex".into()],
            ..Default::default()
        },
    )
    .await;
    let gone = create(&c, "codex-gone", "", "").await.expect("a chat");
    c.send(&gone.chat_id, "one").await;
    let notice = error_notice(&c, &gone.chat_id, "Codex gone is not installed on this host.", 1).await;
    assert_eq!(notice.action, "install");

    c.set("mode", "thread-refused");
    c.set("logged-out", "1");
    let chat = c.chat().await;
    c.send(&chat.chat_id, "one").await;
    let notice = error_notice(&c, &chat.chat_id, "Codex is not logged in on account a.", 1).await;
    assert_eq!(notice.action, "login");
    assert_eq!(c.listed(&chat.chat_id).queued, 1);

    std::fs::remove_file(c.bin.join("logged-out")).expect("logged in");
    c.set("mode", "fail-turn");
    c.set("side-mode", "answers");
    let model = create(&c, "codex", "", "gpt-4").await.expect("a chat");
    c.send(&model.chat_id, "one").await;
    let notice = error_notice(&c, &model.chat_id, "gpt-4 is not a model of Codex on this account.", 1).await;
    assert_eq!(notice.action, "choose_model");
    assert!(c.starts().is_empty() || c.starts().iter().all(|start| !CodexWorld::argv(start).is_empty()));
}

/// A chat whose agent entry is of another kind than its journal (a store
/// from a backup): `manage_agents`.
#[tokio::test(flavor = "multi_thread")]
async fn e61_an_entry_of_another_kind_asks_to_manage_agents() {
    let mut c = CodexWorld::new("text", &FLAGS).await;
    let chat_id = new_id();
    c.w.store
        .lock()
        .expect("lock")
        .insert_chat(&pitwall_store::ChatRow {
            chat_id: chat_id.clone(),
            workspace_id: c.workspace.workspace_id.clone(),
            agent: "later".into(),
            account: "a".into(),
            title: String::new(),
            model: String::new(),
            effort: String::new(),
            native_session_id: String::new(),
            last_seq: 0,
            cuts: 0,
            created_ms: 1,
            active_ms: 1,
        })
        .expect("a chat of an entry that is not there");
    c.w.restart(true).await;
    upsert(
        &c,
        pb::Agent {
            agent_id: "later".into(),
            kind: pb::AgentKind::Codex as i32,
            name: "Later".into(),
            command: vec!["codex".into()],
            ..Default::default()
        },
    )
    .await;
    c.send(&chat_id, "one").await;
    let notice = error_notice(&c, &chat_id, "This chat's agent is not in the list of agents.", 1).await;
    assert_eq!(notice.action, "manage_agents");
    assert!(c.starts().is_empty());
}

/// `fix_on_host` (5.8 rule 2, 5.10 rules 6 and 8): an owner server named
/// `pitwall`; the config of Codex in a folder above a `FOLDER` project;
/// a `.codex/` too large to show. No chat process starts.
#[tokio::test(flavor = "multi_thread")]
async fn e61_each_fix_on_host() {
    let c = CodexWorld::new("text", &FLAGS).await;
    c.set("side-mode", "pitwall-server");
    let chat = c.chat().await;
    c.send(&chat.chat_id, "one").await;
    let notice = error_notice(&c, &chat.chat_id, "An MCP server of your Codex config is named pitwall.", 1).await;
    assert_eq!(notice.action, "fix_on_host");
    std::fs::remove_file(c.bin.join("side-mode")).expect("the plain names again");

    for index in 0..501 {
        write(&c.folder().join(format!(".codex/many/{index}.txt")), "x");
    }
    c.retry(&chat.chat_id).await;
    let notice = error_notice(&c, &chat.chat_id, "too large to show", 1).await;
    assert_eq!(notice.action, "fix_on_host");
    std::fs::remove_dir_all(c.folder().join(".codex")).expect("remove");

    let home = c.w.top.join("home");
    let main = home.join("Code/notes");
    write(&main.join("notes.txt"), "plain\n");
    let project = c.w.open(&main).await;
    assert_eq!(project.kind, pb::ProjectKind::Folder as i32);
    let workspace = c.w.only_workspace(&project.project_id);
    std::fs::create_dir_all(home.join("Code/.git")).expect("a repository above");
    write(&home.join("Code/.codex/config.toml"), "[mcp_servers.x]\ncommand = \"node\"\n");
    let body = Body::CreateChat(pb::CreateChat {
        workspace_id: workspace.workspace_id.clone(),
        agent: "codex".into(),
        ..Default::default()
    });
    let Ok(Outcome::Chat(above)) = c.run(body).await else {
        panic!("create_chat");
    };
    c.send(&above.chat_id, "one").await;
    let notice = error_notice(&c, &above.chat_id, "A folder above this project has config of Codex", 1).await;
    assert_eq!(notice.action, "fix_on_host");
    assert!(notice.text.contains("../.codex"), "{}", notice.text);
    assert!(c.chat_starts().is_empty());
}

/// 5.2 step 4: a hub that says `failed` is a notice with `retry` and the
/// chat goes on; a `ready` that comes before the answer to `thread/start`
/// counts, so the turn does not wait for the hub.
#[tokio::test(flavor = "multi_thread")]
async fn e61_the_hub_that_failed_and_the_hub_that_was_ready_early() {
    let c = CodexWorld::new("text", &FLAGS).await;
    c.w.engine.set_agent_waits(short(|waits| waits.hub_ready = Duration::from_secs(40)));
    c.set("mode", "hub-failed");
    let chat = c.chat().await;
    let started = Instant::now();
    c.send(&chat.chat_id, "one").await;
    let events = c.turns(&chat.chat_id, 1).await;
    assert!(started.elapsed() < Duration::from_secs(30), "no wait for the hub");
    let notice = notices(&events)
        .into_iter()
        .find(|notice| notice.text == "The tools of Pitwall did not start in this chat.")
        .expect("the notice");
    assert_eq!((notice.level(), notice.action.as_str()), (pb::NoticeLevel::Error, "retry"));

    c.set("mode", "hub-early");
    let early = c.chat().await;
    let started = Instant::now();
    c.send(&early.chat_id, "one").await;
    let events = c.turns(&early.chat_id, 1).await;
    assert!(started.elapsed() < Duration::from_secs(30), "the early ready counted");
    assert!(notices(&events).iter().all(|notice| notice.level() != pb::NoticeLevel::Error));
}

/// 5.4: an interrupt before the answer to `turn/start` is written as soon
/// as that answer comes; and `AGENT_REQUEST_WAIT` for `turn/interrupt`.
#[tokio::test(flavor = "multi_thread")]
async fn e61_an_interrupt_before_the_answer_to_turn_start_and_its_wait() {
    let c = CodexWorld::new("text", &FLAGS).await;
    c.set("mode", "held-turn");
    let chat = c.chat().await;
    c.send(&chat.chat_id, "one").await;
    let deadline = Instant::now() + Duration::from_secs(30);
    while c.sent_requests(&chat.chat_id, "turn/start").is_empty() {
        assert!(Instant::now() < deadline, "no turn/start");
        tokio::time::sleep(Duration::from_millis(25)).await;
    }
    c.interrupt(&chat.chat_id).await;
    tokio::time::sleep(Duration::from_millis(200)).await;
    assert!(c.sent_requests(&chat.chat_id, "turn/interrupt").is_empty(), "no native turn yet");
    c.set("release", "");
    let events = c.turns(&chat.chat_id, 1).await;
    assert_eq!(c.sent_requests(&chat.chat_id, "turn/interrupt")[0]["params"]["turnId"], "turn-1");
    assert_eq!(
        events.iter().find_map(turn_completed).expect("end").status(),
        pb::TurnStatus::Interrupted
    );

    c.set("mode", "deaf-interrupt");
    c.w.engine
        .set_agent_waits(short(|waits| waits.request = Duration::from_millis(700)));
    let deaf = c.chat().await;
    c.send(&deaf.chat_id, "one").await;
    let deadline = Instant::now() + Duration::from_secs(30);
    while c
        .journal(&deaf.chat_id)
        .iter()
        .all(|(_, line)| line["result"]["turn"]["id"].is_null())
    {
        assert!(Instant::now() < deadline, "turn/start was never answered");
        tokio::time::sleep(Duration::from_millis(25)).await;
    }
    c.interrupt(&deaf.chat_id).await;
    let notice = error_notice(&c, &deaf.chat_id, "Codex does not answer.", 1).await;
    assert_eq!(notice.action, "retry");
    let events = c.turns(&deaf.chat_id, 1).await;
    assert_eq!(
        events.iter().find_map(turn_completed).expect("end").status(),
        pb::TurnStatus::Failed
    );
    assert_eq!(c.notes(&deaf.chat_id, "exit")[0]["reason"], "stopped");
}

/// A server of the project's own config that the owner allowed starts in
/// the chat: a warning for each server, and no stop (5.8).
#[tokio::test(flavor = "multi_thread")]
async fn e61_a_server_of_an_allowed_project_config_is_a_warning() {
    let c = CodexWorld::new("hub-resume", &["--hub-ready"]).await;
    c.set("one-process", "1");
    write(&c.folder().join(".codex/config.toml"), "[mcp_servers.x]\ncommand = \"node\"\n");
    let chat = c.chat().await;
    c.send(&chat.chat_id, "Call the tool").await;
    error_notice(&c, &chat.chat_id, "This workspace has config of Codex", 1).await;
    let read = Body::ReadProjectConfig(pb::ReadProjectConfig {
        workspace_id: c.workspace.workspace_id.clone(),
        kind: pb::AgentKind::Codex as i32,
    });
    let Ok(Outcome::ProjectConfig(shown)) = c.run(read).await else {
        panic!("read_project_config");
    };
    let allow = Body::AllowProjectConfig(pb::AllowProjectConfig {
        workspace_id: c.workspace.workspace_id.clone(),
        kind: pb::AgentKind::Codex as i32,
        digest: shown.digest,
    });
    assert!(matches!(c.run(allow).await, Ok(Outcome::Done(_))));
    c.retry(&chat.chat_id).await;
    let events = c.turns(&chat.chat_id, 1).await;
    let warnings: Vec<pb::Notice> = notices(&events)
        .into_iter()
        .filter(|notice| notice.text.contains("of the project's Codex config started in this chat."))
        .collect();
    assert!(!warnings.is_empty());
    assert!(warnings.iter().all(|notice| notice.level() == pb::NoticeLevel::Warning));
    assert!(
        notices(&events)
            .iter()
            .all(|notice| !notice.text.contains("Pitwall cannot turn it off"))
    );
    assert_eq!(c.chat_starts().len(), 1, "no stop, no second start");
    assert!(c.notes(&chat.chat_id, "exit").is_empty());
}

/// 5.8 rule 5: `retry_chat` counts the stops for a server from 0 again, so
/// the start after it has its one restart again.
#[tokio::test(flavor = "multi_thread")]
async fn e61_retry_chat_counts_the_server_stops_from_zero() {
    let c = CodexWorld::new("text", &FLAGS).await;
    c.set("mode", "owner-server");
    let chat = c.chat().await;
    c.send(&chat.chat_id, "Call the tool").await;
    error_notice(&c, &chat.chat_id, "Pitwall cannot turn it off", 1).await;
    c.wait_listed(&chat.chat_id, "stopped", |chat| chat.state() == pb::SessionState::Exited)
        .await;
    assert_eq!(c.chat_starts().len(), 2);
    c.retry(&chat.chat_id).await;
    error_notice(&c, &chat.chat_id, "Pitwall cannot turn it off", 2).await;
    c.wait_listed(&chat.chat_id, "stopped", |chat| chat.state() == pb::SessionState::Exited)
        .await;
    assert_eq!(c.chat_starts().len(), 4, "a start, and its one restart, again");
}

/// E59 checker, finding 14: the restarted process of 5.8 rule 5 that ends
/// with no turn (here the owner stops it) counts the stops from 0 again,
/// so a later first start, by a prompt and not by `retry_chat`, gets its
/// one restart.
#[tokio::test(flavor = "multi_thread")]
async fn e61_a_restarted_process_that_ends_with_no_turn_counts_from_zero() {
    let c = CodexWorld::new("text", &FLAGS).await;
    c.set("mode", "owner-server-once");
    let chat = c.chat().await;
    c.send(&chat.chat_id, "one").await;
    let deadline = Instant::now() + Duration::from_secs(30);
    while c.chat_starts().len() < 2 {
        assert!(Instant::now() < deadline, "no restart");
        tokio::time::sleep(Duration::from_millis(25)).await;
    }
    c.stop_chat(&chat.chat_id).await;
    std::fs::remove_file(c.bin.join("served")).expect("the server starts again");
    c.send(&chat.chat_id, "two").await;
    let deadline = Instant::now() + Duration::from_secs(30);
    while c.chat_starts().len() < 4 {
        assert!(Instant::now() < deadline, "no second restart: {} starts", c.chat_starts().len());
        tokio::time::sleep(Duration::from_millis(25)).await;
    }
    let events = c.events(&chat.chat_id).await;
    assert!(
        notices(&events)
            .iter()
            .all(|notice| !notice.text.contains("Pitwall cannot turn it off")),
        "{:?}",
        notices(&events)
    );
    c.stop_chat(&chat.chat_id).await;
}

/// The planned stop of the engine: a live Codex process ends with the
/// reason `engine_stop`, and a start that waits for its side process when
/// the stop begins starts no process after it.
#[tokio::test(flavor = "multi_thread")]
async fn e61_the_stop_of_the_engine() {
    let c = CodexWorld::new("text", &FLAGS).await;
    c.set("mode", "ok");
    let live = c.chat().await;
    c.send(&live.chat_id, "one").await;
    c.turns(&live.chat_id, 1).await;
    c.set("side-mode", "slow-side");
    let starting = c.chat().await;
    c.send(&starting.chat_id, "one").await;
    wait_for_side(&c, "config/read", 1).await;
    c.w.engine.stop_agents().await;
    let exit = c.notes(&live.chat_id, "exit");
    assert_eq!(exit[0]["reason"], "engine_stop");
    c.set("release", "");
    tokio::time::sleep(Duration::from_millis(1500)).await;
    assert_eq!(c.chat_starts().len(), 1, "no process after the stop");
    assert!(c.notes(&starting.chat_id, "process").is_empty());
}

// -------------------------------- a start beside the lock (items 2, 20)

/// The lines of `sides.jsonl`: one for each ask of a side process of the
/// stand-in.
fn sides(c: &CodexWorld) -> Vec<Value> {
    std::fs::read_to_string(c.bin.join("sides.jsonl"))
        .unwrap_or_default()
        .lines()
        .map(|line| serde_json::from_str(line).expect("JSON"))
        .collect()
}

async fn wait_for_side(c: &CodexWorld, asked: &str, count: usize) {
    let deadline = Instant::now() + Duration::from_secs(30);
    while sides(c).iter().filter(|side| side["asked"] == asked).count() < count {
        assert!(Instant::now() < deadline, "no side process asked {asked}");
        tokio::time::sleep(Duration::from_millis(25)).await;
    }
}

/// `stop_chat` while the start of a Codex process waits for its side
/// process: the command answers at once (the lock is free), and no
/// process starts after it; the prompt stays `ACCEPTED`, with no notice.
#[tokio::test(flavor = "multi_thread")]
async fn e61_stop_chat_during_a_codex_start_starts_no_process() {
    let c = CodexWorld::new("text", &FLAGS).await;
    c.set("side-mode", "slow-side");
    let chat = c.chat().await;
    c.send(&chat.chat_id, "one").await;
    wait_for_side(&c, "config/read", 1).await;
    let asked = Instant::now();
    c.stop_chat(&chat.chat_id).await;
    assert!(asked.elapsed() < Duration::from_secs(3), "stop_chat waited {:?}", asked.elapsed());
    c.set("release", "");
    tokio::time::sleep(Duration::from_millis(1500)).await;
    assert!(c.chat_starts().is_empty(), "no process after the stop");
    assert_eq!(c.listed(&chat.chat_id).queued, 1);
    let events = c.events(&chat.chat_id).await;
    assert!(notices(&events).is_empty(), "{:?}", notices(&events));
    // `retry_chat` starts it.
    c.retry(&chat.chat_id).await;
    c.turns(&chat.chat_id, 1).await;
    assert_eq!(c.chat_starts().len(), 1);
}

/// The same for an ACP start that waits for `debug config` (E60 fix round).
#[tokio::test(flavor = "multi_thread")]
async fn e61_stop_chat_during_an_acp_start_starts_no_process() {
    let a = AcpWorld::new("text").await;
    a.c.set("mode", "slow-config");
    let chat = a.chat_of("opencode", "opencode/deepseek-v4.1-flash-free").await;
    a.c.send(&chat.chat_id, "one").await;
    let deadline = Instant::now() + Duration::from_secs(30);
    while a.starts("debug-config").is_empty() {
        assert!(Instant::now() < deadline, "no debug config");
        tokio::time::sleep(Duration::from_millis(25)).await;
    }
    let asked = Instant::now();
    a.c.stop_chat(&chat.chat_id).await;
    assert!(asked.elapsed() < Duration::from_secs(3), "stop_chat waited {:?}", asked.elapsed());
    a.c.set("release", "");
    tokio::time::sleep(Duration::from_millis(1500)).await;
    assert!(a.starts("acp").is_empty(), "no process after the stop");
    assert_eq!(a.c.listed(&chat.chat_id).queued, 1);
}

/// A place that turns not plain between the check of 5.10 and the start
/// (a side process writes `.codex/hooks.json` while it answers) refuses
/// the start, with the notice of a refused start.
#[tokio::test(flavor = "multi_thread")]
async fn e61_a_place_that_turns_not_plain_during_the_start_refuses_it() {
    let c = CodexWorld::new("text", &FLAGS).await;
    write(&c.folder().join(".codex/config.toml"), "model = \"gpt-5.6\"\n");
    c.set("workspace-path", &c.folder().to_string_lossy());
    c.set("side-mode", "writes-hooks");
    let chat = c.chat().await;
    c.send(&chat.chat_id, "one").await;
    let notice = error_notice(&c, &chat.chat_id, "This workspace has config of Codex", 1).await;
    assert_eq!(notice.action, "project_config");
    assert!(notice.text.contains(".codex/hooks.json"), "{}", notice.text);
    assert!(c.folder().join(".codex/hooks.json").exists());
    assert!(c.chat_starts().is_empty());
    assert!(!sides(&c).is_empty(), "the side process ran: the place was plain then");
}

/// 5.9: one side process at a time for an agent and an account, and two
/// callers of the same ask share one answer.
#[tokio::test(flavor = "multi_thread")]
async fn e61_side_processes_one_at_a_time_and_a_shared_answer() {
    let c = CodexWorld::new("text", &FLAGS).await;
    c.set("side-mode", "slow-side");
    let chat = c.chat().await;
    let list = || {
        let command = pb::Command {
            command_id: new_id(),
            body: Some(Body::ListModels(pb::ListModels {
                chat_id: chat.chat_id.clone(),
            })),
        };
        let engine = c.w.engine.clone();
        tokio::spawn(async move { Upper::execute(&engine, command, true).await.result })
    };
    let (one, two) = (list(), list());
    wait_for_side(&c, "model/list", 1).await;
    // Another ask of the same account waits for the line.
    c.send(&chat.chat_id, "one").await;
    tokio::time::sleep(Duration::from_millis(700)).await;
    let asked: Vec<Value> = sides(&c).iter().map(|side| side["asked"].clone()).collect();
    assert_eq!(asked, [json!("model/list")], "one side process at a time");
    c.set("release", "");
    let one = one.await.expect("the task");
    let two = two.await.expect("the task");
    let (Some(Outcome::Models(one)), Some(Outcome::Models(two))) = (one, two) else {
        panic!("list_models");
    };
    assert_eq!(one, two);
    assert_eq!(one.models[0].id, "gpt-5.6");
    c.turns(&chat.chat_id, 1).await;
    let asked: Vec<Value> = sides(&c).iter().map(|side| side["asked"].clone()).collect();
    assert_eq!(asked, [json!("model/list"), json!("config/read")], "one model/list for both");
}

// ------------------------------------------- 5.7 rule 8, 5.3, more

/// E59 checker, finding 3: a git list that fails in one turn hides no
/// repository for good. The index is broken for one turn, in which a
/// repository appears; the next turn, with the index whole again, reports
/// it.
#[tokio::test(flavor = "multi_thread")]
async fn e61_a_list_that_fails_hides_no_nested_repository() {
    let c = CodexWorld::new("text", &FLAGS).await;
    c.set("mode", "ok");
    let chat = c.chat().await;
    c.send(&chat.chat_id, "one").await;
    c.turns(&chat.chat_id, 1).await;
    let folder = c.folder();
    let index = PathBuf::from(git(&folder, &["rev-parse", "--absolute-git-dir"]).trim()).join("index");
    let whole = std::fs::read(&index).expect("the index");
    std::fs::write(&index, b"not an index").expect("break");
    git(&folder, &["init", "-q", "inner"]);
    c.send(&chat.chat_id, "two").await;
    let events = c.turns(&chat.chat_id, 2).await;
    assert!(
        notices(&events).iter().all(|notice| notice.action != "nested_repo"),
        "no list, no report"
    );
    std::fs::write(&index, &whole).expect("mend");
    c.send(&chat.chat_id, "three").await;
    let events = c.turns(&chat.chat_id, 3).await;
    let reported: Vec<String> = notices(&events)
        .into_iter()
        .filter(|notice| notice.action == "nested_repo")
        .map(|notice| notice.subject)
        .collect();
    assert_eq!(reported, ["inner"]);
}

/// `remove_nested_repo` while a turn of the workspace runs is
/// `FAILED_PRECONDITION`; with a link as a part of the path it is
/// `INVALID_ARGUMENT`, and nothing moves.
#[tokio::test(flavor = "multi_thread")]
async fn e61_remove_nested_repo_while_a_turn_runs_and_through_a_link() {
    let c = CodexWorld::new("text", &FLAGS).await;
    c.set("mode", "nested");
    let chat = c.chat().await;
    c.send(&chat.chat_id, "one").await;
    c.turns(&chat.chat_id, 1).await;
    let remove = |path: &str| {
        Body::RemoveNestedRepo(pb::RemoveNestedRepo {
            workspace_id: c.workspace.workspace_id.clone(),
            path: path.to_string(),
        })
    };
    c.set("mode", "no-turn-end");
    c.send(&chat.chat_id, "two").await;
    c.wait_listed(&chat.chat_id, "a turn runs", |chat| chat.state() == pb::SessionState::Running)
        .await;
    let error = c.run(remove("inner")).await.expect_err("a turn runs");
    assert_eq!(error.code, pb::ErrorCode::FailedPrecondition as i32);
    c.stop_chat(&chat.chat_id).await;
    let folder = c.folder();
    std::fs::rename(folder.join("inner"), folder.join("inner-real")).expect("move");
    std::os::unix::fs::symlink(folder.join("inner-real"), folder.join("inner")).expect("a link");
    let error = c.run(remove("inner")).await.expect_err("a link");
    assert_eq!(error.code, pb::ErrorCode::InvalidArgument as i32);
    assert!(folder.join("inner-real/.git").exists());
    assert!(
        !c.w.top.join("root/state/trash").exists() || std::fs::read_dir(c.w.top.join("root/state/trash")).expect("read").next().is_none()
    );
}

/// 5.3: a picture goes to Codex as `localImage` with its absolute path,
/// then a text block with its relative path.
#[tokio::test(flavor = "multi_thread")]
async fn e61_a_picture_goes_to_codex_as_a_local_image() {
    let c = CodexWorld::new("text", &FLAGS).await;
    let chat = c.chat().await;
    let relative = ".context/attachments/7/shot.png";
    let file = c.folder().join(relative);
    std::fs::create_dir_all(file.parent().expect("a folder")).expect("folder");
    std::fs::write(&file, b"\x89PNG\r\n\x1a\nnot more").expect("a picture");
    let send = Body::SendPrompt(pb::SendPrompt {
        chat_id: chat.chat_id.clone(),
        prompt_id: new_id(),
        blocks: vec![
            pb::PromptBlock {
                block: Some(pb::prompt_block::Block::Text("What is this?".into())),
            },
            pb::PromptBlock {
                block: Some(pb::prompt_block::Block::Attachment(pb::Attachment {
                    path: relative.into(),
                    media_type: "image/png".into(),
                })),
            },
        ],
    });
    assert!(matches!(c.run(send).await, Ok(Outcome::Prompt(_))));
    c.turns(&chat.chat_id, 1).await;
    let input = &c.sent_requests(&chat.chat_id, "turn/start")[0]["params"]["input"];
    let absolute = std::fs::canonicalize(&file).expect("canonical");
    assert_eq!(
        input,
        &json!([
            {"type": "text", "text": "What is this?"},
            {"type": "localImage", "path": absolute.to_string_lossy()},
            {"type": "text", "text": relative},
        ])
    );
    let items = items(&c.events(&chat.chat_id).await);
    assert!(!items.is_empty());
}
