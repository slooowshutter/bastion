//! Part 5 meets the guard of part 4 (CONTRACTS-4.md section 2, "Only the
//! app changes the tools"): the device `cli`, whose token any process of
//! the user can read, cannot change an agent entry or allow the project
//! config of a workspace. Lead decision at the merge of part 4 (14 Nov).

mod common;

use bastion_net::devices::CLI_DEVICE_ID;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_term::registry::{Caller, Upper};
use common::engine_world::EngineWorld;

#[tokio::test(flavor = "multi_thread")]
async fn e56_the_cli_cannot_change_an_agent_or_allow_a_project_config() {
    let w = EngineWorld::new("exit 1").await;
    let cli = Caller {
        device_id: CLI_DEVICE_ID.to_string(),
        local: true,
        connection: 1,
        peer_pid: None,
    };
    let agent = pb::Agent {
        agent_id: "mine".into(),
        kind: pb::AgentKind::Acp as i32,
        name: "Mine".into(),
        command: vec!["sh".into()],
        ..Default::default()
    };
    let bodies = [
        Body::UpsertAgent(pb::UpsertAgent { agent: Some(agent) }),
        Body::RemoveAgent(pb::RemoveAgent { agent_id: "codex".into() }),
        Body::AllowProjectConfig(pb::AllowProjectConfig {
            workspace_id: new_id(),
            kind: pb::AgentKind::Codex as i32,
            digest: "0".repeat(64),
        }),
    ];
    for body in bodies {
        let what = format!("{body:?}");
        let command = pb::Command {
            command_id: new_id(),
            body: Some(body),
        };
        match w.engine.execute_from(command, &cli).await.result {
            Some(Outcome::Error(error)) => assert_eq!(
                (error.code, error.message.as_str()),
                (pb::ErrorCode::FailedPrecondition as i32, "Use the app."),
                "{what}"
            ),
            other => panic!("{what}: {other:?}"),
        }
    }
    // The app may: the same entry from the app is stored.
    let app = Caller {
        device_id: "app".into(),
        local: true,
        connection: 2,
        peer_pid: None,
    };
    let agent = pb::Agent {
        agent_id: "mine".into(),
        kind: pb::AgentKind::Acp as i32,
        name: "Mine".into(),
        command: vec!["sh".into()],
        ..Default::default()
    };
    let command = pb::Command {
        command_id: new_id(),
        body: Some(Body::UpsertAgent(pb::UpsertAgent { agent: Some(agent) })),
    };
    let result = w.engine.execute_from(command, &app).await.result;
    assert!(matches!(result, Some(Outcome::Agent(_))), "{result:?}");
}
