//! Acceptance tests of card E56 through the engine: `upsert_agent` and
//! `remove_agent` (CONTRACTS-5.md section 2), and the registry in the
//! `host` snapshot (3.1, 3.2).

mod common;

use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::host_event::Event;
use common::engine_world::EngineWorld;
use tokio::sync::broadcast::Receiver;

/// The next event of the registry of agents, skipping the others.
async fn agent_event(events: &mut Receiver<(u64, Event)>) -> Event {
    let wait = async {
        loop {
            match events.recv().await {
                Ok((_, event @ (Event::AgentUpserted(_) | Event::AgentRemoved(_)))) => return event,
                Ok(_) => continue,
                Err(error) => panic!("the events of the host: {error}"),
            }
        }
    };
    tokio::time::timeout(common::engine_world::PATIENCE, wait)
        .await
        .expect("an event of the agents")
}

fn gemini() -> pb::Agent {
    pb::Agent {
        agent_id: "gemini".into(),
        kind: pb::AgentKind::Acp as i32,
        name: "Gemini".into(),
        command: vec!["gemini".into(), "--experimental-acp".into()],
        env: Vec::new(),
        flavor: String::new(),
        model_provider: None,
        built_in: false,
    }
}

fn upsert(agent: pb::Agent) -> Body {
    Body::UpsertAgent(pb::UpsertAgent { agent: Some(agent) })
}

fn ids(agents: &[pb::Agent]) -> Vec<&str> {
    agents.iter().map(|agent| agent.agent_id.as_str()).collect()
}

#[tokio::test(flavor = "multi_thread")]
async fn e56_the_snapshot_of_a_start_has_the_three_built_in_entries() {
    let mut w = EngineWorld::new("exit 1").await;
    w.run(upsert(gemini())).await.expect("upsert");
    let snapshot = w.registry.subscribe_host().snapshot;
    assert_eq!(ids(&snapshot.agents), ["claude", "codex", "opencode", "antigravity", "gemini"]);
    assert!(snapshot.agents[..3].iter().all(|agent| agent.built_in));
    // After a restart: the same three, once each, and the added entry stays.
    w.restart(true).await;
    let snapshot = w.registry.subscribe_host().snapshot;
    assert_eq!(ids(&snapshot.agents), ["claude", "codex", "opencode", "antigravity", "gemini"]);
}

#[tokio::test(flavor = "multi_thread")]
async fn e56_upsert_agent_answers_the_entry_and_publishes_it() {
    let w = EngineWorld::new("exit 1").await;
    let mut events = w.registry.subscribe_host().events;
    let stored = match w.run(upsert(gemini())).await {
        Ok(Outcome::Agent(agent)) => agent,
        other => panic!("an agent: {other:?}"),
    };
    assert_eq!(stored, gemini());
    assert_eq!(agent_event(&mut events).await, Event::AgentUpserted(gemini()));
    let snapshot = w.registry.subscribe_host().snapshot;
    assert_eq!(ids(&snapshot.agents), ["claude", "codex", "opencode", "antigravity", "gemini"]);
    // A rename replaces the entry in the snapshot.
    let mut renamed = gemini();
    renamed.name = "Gemini CLI".into();
    w.run(upsert(renamed.clone())).await.expect("rename");
    let snapshot = w.registry.subscribe_host().snapshot;
    assert_eq!(snapshot.agents.len(), 5);
    assert_eq!(snapshot.agents[4], renamed);
}

#[tokio::test(flavor = "multi_thread")]
async fn e56_the_errors_of_upsert_agent() {
    let w = EngineWorld::new("exit 1").await;
    let code = |result: Result<Outcome, pb::Error>| result.expect_err("an error").code();
    assert_eq!(
        code(w.run(Body::UpsertAgent(pb::UpsertAgent { agent: None })).await),
        pb::ErrorCode::InvalidArgument
    );
    let mut path = gemini();
    path.command = vec!["/opt/gemini".into()];
    assert_eq!(code(w.run(upsert(path)).await), pb::ErrorCode::InvalidArgument);
    let mut key = gemini();
    key.env = vec![pb::AgentEnv {
        name: "GEMINI_API_KEY".into(),
        value: "x".into(),
    }];
    assert_eq!(code(w.run(upsert(key)).await), pb::ErrorCode::InvalidArgument);
    let snapshot = w.registry.subscribe_host().snapshot;
    let mut codex = snapshot.agents[1].clone();
    codex.command = vec!["codex-beta".into()];
    assert_eq!(code(w.run(upsert(codex)).await), pb::ErrorCode::FailedPrecondition);
    for n in 0..28 {
        let mut agent = gemini();
        agent.agent_id = format!("a{n}");
        w.run(upsert(agent)).await.expect("under AGENTS_MAX");
    }
    assert_eq!(code(w.run(upsert(gemini())).await), pb::ErrorCode::LimitExceeded);
}

#[tokio::test(flavor = "multi_thread")]
async fn e56_remove_agent() {
    let w = EngineWorld::new("exit 1").await;
    w.run(upsert(gemini())).await.expect("upsert");
    let mut events = w.registry.subscribe_host().events;
    let remove = |agent_id: &str| Body::RemoveAgent(pb::RemoveAgent { agent_id: agent_id.into() });
    assert!(matches!(w.run(remove("gemini")).await, Ok(Outcome::Done(_))));
    assert_eq!(
        agent_event(&mut events).await,
        Event::AgentRemoved(pb::Removed { id: "gemini".into() })
    );
    assert_eq!(
        ids(&w.registry.subscribe_host().snapshot.agents),
        ["claude", "codex", "opencode", "antigravity"]
    );
    let code = |result: Result<Outcome, pb::Error>| result.expect_err("an error").code();
    assert_eq!(code(w.run(remove("gemini")).await), pb::ErrorCode::NotFound);
    assert_eq!(code(w.run(remove("codex")).await), pb::ErrorCode::FailedPrecondition);
}

#[tokio::test(flavor = "multi_thread")]
async fn e56_neither_result_is_stored() {
    let w = EngineWorld::new("exit 1").await;
    let id = new_id();
    w.run_with(&id, upsert(gemini())).await.expect("upsert");
    let mut renamed = gemini();
    renamed.name = "Other".into();
    // The same command ID with another entry runs again: no stored result.
    match w.run_with(&id, upsert(renamed.clone())).await {
        Ok(Outcome::Agent(agent)) => assert_eq!(agent, renamed),
        other => panic!("an agent: {other:?}"),
    }
}
