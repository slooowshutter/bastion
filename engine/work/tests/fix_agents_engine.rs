//! Fix wave 2, brief "agents-engine": the program of a Claude entry that
//! the owner added, through the whole engine.

mod common;

use std::path::Path;

use common::codex_world::{CodexWorld, notices};
use common::write;
use pitwall_protocol::pb;
use pitwall_protocol::pb::command::Body;
use pitwall_protocol::pb::command_result::Result as Outcome;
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
