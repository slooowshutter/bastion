//! Fix wave 2, brief "agents-engine": the program of a Claude entry that
//! the owner added, through the whole engine.

mod common;

use std::path::Path;

use bastion_protocol::pb;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use common::codex_world::{CodexWorld, notices};
use common::write;
use serde_json::{Value, json};

/// The flags of the replay agent of Codex.
const FLAGS: [&str; 2] = ["--hub-ready", "--only-hub"];

async fn upsert(c: &CodexWorld, agent: pb::Agent) {
    let done = c.run(Body::UpsertAgent(pb::UpsertAgent { agent: Some(agent) })).await;
    assert!(matches!(done, Ok(Outcome::Agent(_))), "{done:?}");
}

async fn create(c: &CodexWorld, agent: &str) -> Result<pb::Chat, pb::Error> {
    let body = Body::CreateChat(pb::CreateChat {
        workspace_id: c.workspace.workspace_id.clone(),
        agent: agent.to_string(),
        ..Default::default()
    });
    match c.run(body).await {
        Ok(Outcome::Chat(chat)) => Ok(chat),
        Ok(other) => panic!("create_chat: {other:?}"),
        Err(error) => Err(error),
    }
}

/// Edits `state/settings.json`.
fn settings(c: &CodexWorld, edit: impl FnOnce(&mut Value)) {
    let file = c.w.top.join("root/state/settings.json");
    let mut settings: Value = serde_json::from_str(&std::fs::read_to_string(&file).expect("settings")).expect("JSON");
    edit(&mut settings);
    write(&file, &settings.to_string());
}

/// The check of "chats": a Claude entry that the owner added starts its
/// own program (`agent_paths.<its id>`, as `check_agent` finds it), not the
/// one of the built-in entry `claude`. The old code always started the
/// program of `claude`: here a path where nothing is, so the chat failed.
#[tokio::test(flavor = "multi_thread")]
async fn fix_agents_engine_a_claude_entry_of_the_owner_starts_its_own_program() {
    let c = CodexWorld::new("text", &FLAGS).await;
    let replay = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../tests/claude-stream/replay_agent.py");
    let replay = std::fs::canonicalize(replay).expect("the replay agent");
    let program = c.bin.join("claude-work");
    write(
        &program,
        &format!("#!/bin/sh\nexec python3 '{}' --fixture text \"$@\"\n", replay.display()),
    );
    std::fs::set_permissions(&program, std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("mode");
    settings(&c, |settings| {
        settings["claude_path"] = json!("/nowhere/claude");
        settings["agent_paths"]["claude-work"] = json!(program);
    });
    upsert(
        &c,
        pb::Agent {
            agent_id: "claude-work".into(),
            kind: pb::AgentKind::Claude as i32,
            name: "Claude at work".into(),
            command: vec!["claude".into()],
            ..Default::default()
        },
    )
    .await;
    let chat = create(&c, "claude-work").await.expect("a chat");
    c.send(&chat.chat_id, "Say that you are ready").await;
    let events = c.turns(&chat.chat_id, 1).await;
    let errors: Vec<pb::Notice> = notices(&events)
        .into_iter()
        .filter(|notice| notice.level() == pb::NoticeLevel::Error)
        .collect();
    assert!(errors.is_empty(), "{errors:?}");
}

/// `list_models` with a chat or an entry, as an app sends it.
async fn list_models(c: &CodexWorld, chat_id: &str, agent_id: &str) -> Result<pb::ModelList, pb::Error> {
    let list = Body::ListModels(pb::ListModels {
        chat_id: chat_id.to_string(),
        agent_id: agent_id.to_string(),
    });
    match c.run(list).await {
        Ok(Outcome::Models(models)) => Ok(models),
        Ok(other) => panic!("list_models: {other:?}"),
        Err(error) => Err(error),
    }
}

/// The rows of a list: id, name, note, is_default.
fn rows(list: &pb::ModelList) -> Vec<(&str, &str, &str, bool)> {
    list.models
        .iter()
        .map(|model| (model.id.as_str(), model.name.as_str(), model.note.as_str(), model.is_default))
        .collect()
}

/// The Claude list of the brief, in its order.
const CLAUDE: [(&str, &str, &str, bool); 5] = [
    ("", "Default", "The model of your Claude settings", true),
    ("fable", "Fable 5.2", "For the hardest work", false),
    ("opus", "Opus 5.5", "Deep work", false),
    ("sonnet", "Sonnet 5.5", "Everyday work", false),
    ("haiku", "Haiku 5.5", "Fast and light", false),
];

const EFFORTS: [&str; 5] = ["low", "medium", "high", "xhigh", "max"];

fn code(error: &pb::Error) -> pb::ErrorCode {
    pb::ErrorCode::try_from(error.code).unwrap_or(pb::ErrorCode::Unspecified)
}

/// Item 1: every row of the table of `list_models` in the brief.
#[tokio::test(flavor = "multi_thread")]
async fn fix_agents_engine_the_host_holds_every_model_list() {
    let c = CodexWorld::new("text", &FLAGS).await;
    c.set("side-mode", "ok");
    // A Claude chat, and a Claude entry with no chat: the host's list.
    let claude = create(&c, "claude").await.expect("a Claude chat");
    let list = list_models(&c, &claude.chat_id, "").await.expect("the list of the chat");
    assert_eq!(rows(&list), CLAUDE);
    assert_eq!(list.efforts, EFFORTS);
    assert!(!list.cut);
    // `agent_id` is read only when `chat_id` is empty.
    assert_eq!(list_models(&c, &claude.chat_id, "opencode").await.expect("the chat's"), list);
    assert_eq!(list_models(&c, "", "claude").await.expect("the list of the entry"), list);
    // A Codex entry: what the codex path gives a chat of the default account with no model.
    let codex = list_models(&c, "", "codex").await.expect("the list of the entry");
    assert_eq!(codex.models[0].id, "gpt-5.6");
    let chat = c.chat().await;
    assert_eq!(chat.account, "a");
    assert_eq!(list_models(&c, &chat.chat_id, "").await.expect("the list of the chat"), codex);
    // An ACP entry with no chat, nothing named, an entry that is not there.
    let acp = list_models(&c, "", "opencode").await.expect_err("no chat");
    assert_eq!(
        (code(&acp), acp.message.as_str()),
        (
            pb::ErrorCode::FailedPrecondition,
            "An ACP agent lists its models only inside a chat."
        )
    );
    assert_eq!(
        code(&list_models(&c, "", "").await.expect_err("nothing")),
        pb::ErrorCode::InvalidArgument
    );
    assert_eq!(
        code(&list_models(&c, "", "nobody").await.expect_err("no entry")),
        pb::ErrorCode::NotFound
    );
}

/// Item 1: a Claude chat stored before 25 Nov 2026, with no `model_list`,
/// gets it when the engine loads it, in the order of 3.6, and keeps it.
#[tokio::test(flavor = "multi_thread")]
async fn fix_agents_engine_an_old_claude_chat_gets_model_list() {
    let mut c = CodexWorld::new("text", &FLAGS).await;
    let chat = create(&c, "claude").await.expect("a Claude chat");
    let old: Vec<String> = ["images", "effort", "deny_message", "account", "limits"].map(String::from).to_vec();
    c.w.store
        .lock()
        .expect("the store")
        .set_chat_capabilities(&chat.chat_id, &old)
        .expect("stored");
    c.w.restart(true).await;
    // And `steer` (CONTRACTS-3.md 18.3), which an old chat gets the same way.
    let six = ["images", "model_list", "effort", "deny_message", "account", "limits", "steer"];
    assert_eq!(c.listed(&chat.chat_id).capabilities, six);
    let stored = c.w.store.lock().expect("the store").chat_capabilities(&chat.chat_id).expect("read");
    assert_eq!(stored, six);
    let list = list_models(&c, &chat.chat_id, "").await.expect("the list");
    assert_eq!(rows(&list), CLAUDE);
}

/// The lead's item 9: the diff of a workspace reads git's output through a
/// file of `tmp`, with no limit of size, as before wave 1. Here git's
/// output is padded past `TOOL_WHOLE_OUTPUT_MAX_BYTES` with bytes that
/// the parse stops at: the diff is the one of the real output, and no file
/// stays in `tmp`. The in-memory read of wave 1 failed with
/// `LIMIT_EXCEEDED` past that size.
#[tokio::test(flavor = "multi_thread")]
async fn fix_agents_engine_a_workspace_diff_past_the_memory_cap_works() {
    use bastion_work::checkpoint::worktree_tree;
    use bastion_work::diff::{Place, diff_workspace};
    use bastion_work::tools::Tools;

    let dir = tempfile::tempdir().expect("temp dir");
    let top = std::fs::canonicalize(dir.path()).expect("resolve");
    let main = top.join("main");
    common::repo(&main);
    write(&main.join("README.md"), "# test\n\nchanged\n");
    let real = common::tools(&top, "exit 1");
    let padded = top.join("padded-git");
    let pad = bastion_core::limits::TOOL_WHOLE_OUTPUT_MAX_BYTES + (1 << 20);
    write(
        &padded,
        &format!(
            "#!/bin/sh\n'{}' \"$@\"\nstatus=$?\ncase \" $* \" in *\" --raw \"*) head -c {pad} /dev/zero | tr '\\000' x ;; esac\nexit $status\n",
            real.git.display()
        ),
    );
    std::fs::set_permissions(&padded, std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("mode");
    let tmp = top.join("tmp");
    std::fs::create_dir_all(&tmp).expect("tmp");
    let env = common::git_env();
    let tree = worktree_tree(&real, &main, &env).await.expect("the worktree tree");
    let place = |git| Place {
        tools: git,
        worktree: &main,
        env: &env,
        base_branch: "main",
        has_origin: false,
        tmp: &tmp,
    };
    let expected = diff_workspace(place(&real), &tree).await.expect("the diff");
    assert_eq!(expected.files.len(), 1, "{expected:?}");
    let padded_tools = Tools {
        git: padded,
        gh: real.gh.clone(),
    };
    let past = diff_workspace(place(&padded_tools), &tree).await.expect("the diff past the cap");
    assert_eq!(past, expected);
    assert_eq!(std::fs::read_dir(&tmp).expect("tmp").count(), 0, "no output file stays");
}

/// The check of wave 2, should-fix 1: Claude's answer to `initialize` with
/// a lone surrogate escape (Node writes one when it cuts a string inside
/// an emoji) is JSON that a `Value` refuses. The head of that frame is read
/// from its bytes, as before the single parse, so the process becomes
/// ready and gets the prompt. With the single parse alone it never did.
#[tokio::test(flavor = "multi_thread")]
async fn fix_agents_engine_a_lone_surrogate_in_the_initialize_answer_still_starts_the_chat() {
    let c = CodexWorld::new("text", &FLAGS).await;
    let received = c.bin.join("claude-received.jsonl");
    let program = c.bin.join("claude-surrogate");
    write(
        &program,
        &format!(
            r#"#!/usr/bin/env python3
import json, sys
for line in sys.stdin:
    with open({received:?}, "a") as f:
        f.write(line)
    message = json.loads(line)
    if message.get("type") == "control_request" and message.get("request", {{}}).get("subtype") == "initialize":
        sys.stdout.write('{{"type":"control_response","response":{{"subtype":"success","request_id":"' + message["request_id"] + '","response":{{"commands":[{{"name":"x","description":"cut in an emoji \\ud83d"}}]}}}}}}\n')
        sys.stdout.flush()
"#
        ),
    );
    std::fs::set_permissions(&program, std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("mode");
    settings(&c, |settings| settings["claude_path"] = json!(program));
    let chat = create(&c, "claude").await.expect("a Claude chat");
    c.send(&chat.chat_id, "Say that you are ready").await;
    let deadline = std::time::Instant::now() + std::time::Duration::from_secs(30);
    loop {
        let lines = std::fs::read_to_string(&received).unwrap_or_default();
        // The prompt of the chat (the limit probe sends `/usage` too).
        if lines
            .lines()
            .any(|line| line.contains(r#""type":"user""#) && line.contains("Say that you are ready"))
        {
            break;
        }
        assert!(
            std::time::Instant::now() < deadline,
            "the prompt never reached the process: {lines}"
        );
        tokio::time::sleep(std::time::Duration::from_millis(50)).await;
    }
}
