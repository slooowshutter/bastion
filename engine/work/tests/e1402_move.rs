//! Card E1402, CONTRACTS-14.md section 6: a move of a workspace whose chat
//! used three agents, out and in with the package of today
//! (CONTRACTS-8.md 7). The target finds `first_agent` and the rows of
//! `chat_session` in the journal at the open of the chat, and reads the
//! same events, although it lacks one of the earlier agents.

mod common;
#[path = "common/e1402_world.rs"]
mod e1402_world;

use pitwall_store::chats::ChatSessionRow;
use pitwall_term::registry::Upper;
use serde_json::json;

use common::engine_world::EngineWorld;
use common::move_world::{move_workspace, ok};
use common::write;
use e1402_world::{PLAIN, SwapWorld};

#[tokio::test(flavor = "multi_thread")]
async fn e1402_a_moved_chat_finds_its_agents_at_its_open() {
    let source = SwapWorld::new().await;
    let target = EngineWorld::new("exit 0").await;
    // The target has the agent of now (Codex) and the config folders of the
    // account `a`; it has no entry `plain`, the first agent of the chat.
    write(
        &target.top.join("root/state/settings.json"),
        &json!({ "agent_paths": { "codex": "/bin/sh" } }).to_string(),
    );
    for folder in [".claude", ".codex"] {
        std::fs::create_dir_all(target.top.join("home").join(folder)).expect("an account folder");
    }
    assert!(target.store.lock().expect("lock").agent(PLAIN).expect("read").is_none());

    let chat = source.chat(PLAIN).await;
    source.turn(&chat.chat_id, "one", 1).await;
    source.change(&chat.chat_id, "claude", None).await.expect("to Claude");
    source.on_agent(&chat.chat_id, "claude").await;
    source.turn(&chat.chat_id, "two", 2).await;
    source.change(&chat.chat_id, "codex", None).await.expect("to Codex");
    source.on_agent(&chat.chat_id, "codex").await;
    source.turn(&chat.chat_id, "three", 3).await;
    source.c.stop_chat(&chat.chat_id).await;
    let before = source.c.events(&chat.chat_id).await;

    let (there, _) = ok(
        "the move",
        move_workspace(&source.c.w, &target, &source.c.workspace.workspace_id).await,
    );
    assert_eq!(there.workspace_id, source.c.workspace.workspace_id);
    let (agents, sessions, row) = {
        let store = target.store.lock().expect("lock");
        (
            store.chat_agents(&chat.chat_id).expect("read"),
            store.chat_sessions(&chat.chat_id).expect("read"),
            store.chat(&chat.chat_id).expect("read").expect("the chat moved"),
        )
    };
    assert_eq!(row.agent, "codex");
    assert_eq!((agents.first_agent.as_str(), agents.next_agent.as_str()), (PLAIN, ""));
    let empty = |agent: &str| ChatSessionRow {
        chat_id: chat.chat_id.clone(),
        agent: agent.to_string(),
        ..ChatSessionRow::default()
    };
    assert_eq!(
        sessions,
        [empty("claude"), empty(PLAIN)],
        "an agent that comes back after a move is new"
    );

    let mut subscription = Upper::watch_session(&target.engine, chat.chat_id.clone(), None, false)
        .await
        .expect("subscribe");
    let mut after = Vec::new();
    while let Some(event) = subscription.replay.recv().await {
        after.push(event.expect("a stored event"));
    }
    assert!(after.len() >= before.len(), "{} events of {}", after.len(), before.len());
    assert_eq!(&after[..before.len()], &before[..], "the same events on the target");
    // The rows of `chat_turn` were made with the agent and the kind of each turn.
    let kinds: Vec<_> = target
        .store
        .lock()
        .expect("lock")
        .turn_agents(&chat.chat_id)
        .expect("read")
        .into_iter()
        .map(|turn| (turn.agent, turn.kind))
        .collect();
    assert_eq!(
        kinds,
        [
            (PLAIN.to_string(), Some(pitwall_protocol::pb::AgentKind::Acp)),
            ("claude".to_string(), Some(pitwall_protocol::pb::AgentKind::Claude)),
            ("codex".to_string(), Some(pitwall_protocol::pb::AgentKind::Codex)),
        ]
    );
}
