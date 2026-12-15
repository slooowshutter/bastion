//! Changing the policy on Usage cannot replace another device's organization edits.
mod common;

use bastion_net::{devices::CLI_DEVICE_ID, version::check_command};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb::{self, ErrorCode, command::Body, command_result::Result as Outcome};
use bastion_term::registry::{Caller, Upper};
use common::engine_world::EngineWorld;

async fn fixture() -> (EngineWorld, pb::Organization) {
    let w = EngineWorld::new("").await;
    let Ok(Outcome::Organization(mut org)) = w
        .run(Body::CreateOrganization(pb::CreateOrganization {
            organization_id: new_id(),
            name: "Team".into(),
        }))
        .await
    else {
        panic!("create organization")
    };
    org.accounts = [("claude", "One"), ("codex", "Two"), ("claude", "Three"), ("acp", "Four")]
        .into_iter()
        .map(|(agent, name)| pb::AgentAccount {
            account_id: new_id(),
            agent: agent.into(),
            name: name.into(),
        })
        .collect();
    org.git_name = "Team".into();
    org.git_email = "team@example.invalid".into();
    org.continue_at_reset = "off".into();
    let Ok(Outcome::Organization(org)) = w
        .run(Body::UpdateOrganization(pb::UpdateOrganization { organization: Some(org) }))
        .await
    else {
        panic!("set up accounts")
    };
    (w, org)
}

fn change(org: &pb::Organization, mode: &str) -> Body {
    Body::SetAccountChange(pb::SetAccountChange {
        organization_id: org.organization_id.clone(),
        organization_name: org.name.clone(),
        created_ms: org.created_ms,
        expected_accounts: org.accounts.clone(),
        expected_account_change: org.account_change.clone(),
        account_change: mode.into(),
    })
}

fn snapshot(w: &EngineWorld, org: &pb::Organization) {
    let hosts = w.registry.host_snapshot();
    assert_eq!(
        hosts.organizations.iter().find(|row| row.organization_id == org.organization_id),
        Some(org)
    );
}

#[tokio::test]
async fn e3590_changes_only_limit_behavior_and_does_not_repeat_a_stored_action() {
    let (w, org) = fixture().await;
    let id = new_id();
    let command = change(&org, "manual");
    let mut latest = org.clone();
    latest.git_email = "new@example.invalid".into();
    latest.continue_at_reset = "on".into();
    let update = Body::UpdateOrganization(pb::UpdateOrganization {
        organization: Some(latest.clone()),
    });
    assert_eq!(w.run(update).await, Ok(Outcome::Organization(latest.clone())));
    let mut manual = latest.clone();
    manual.account_change = "manual".into();
    assert_eq!(w.run_with(&id, command.clone()).await, Ok(Outcome::Organization(manual.clone())));
    snapshot(&w, &manual);
    latest.account_change = "automatic".into();
    assert_eq!(w.run(change(&manual, "automatic")).await, Ok(Outcome::Organization(latest.clone())));
    assert_eq!(w.run_with(&id, command).await, Ok(Outcome::Organization(manual)));
    snapshot(&w, &latest);
}

#[tokio::test]
async fn e3590_stale_and_invalid_preferences_preserve_the_snapshot() {
    let (w, org) = fixture().await;
    for value in ["", "manual ", "auto"] {
        assert_eq!(
            w.run(change(&org, value)).await.err().map(|e| e.code()),
            Some(ErrorCode::InvalidArgument)
        );
    }
    for i in 0..4 {
        let mut old = org.clone();
        match i {
            0 => old.created_ms += 1,
            1 => old.name.push_str(" old"),
            2 => old.accounts.swap(0, 2),
            _ => old.account_change = "automatic".into(),
        }
        assert_eq!(
            w.run(change(&old, "manual")).await.err().map(|e| e.code()),
            Some(ErrorCode::FailedPrecondition)
        );
    }
    snapshot(&w, &org);
}

#[tokio::test]
async fn e3590_concurrent_clients_need_fresh_confirmation() {
    let (w, org) = fixture().await;
    let (a, b) = tokio::join!(w.run(change(&org, "manual")), w.run(change(&org, "automatic")));
    let (winner, loser) = match (a, b) {
        (Ok(Outcome::Organization(org)), Err(error)) | (Err(error), Ok(Outcome::Organization(org))) => (org, error),
        _ => panic!("exactly one update must succeed"),
    };
    assert_eq!(loser.code(), ErrorCode::FailedPrecondition);
    snapshot(&w, &winner);
    assert_eq!(
        w.run(change(&winner, &winner.account_change)).await,
        Ok(Outcome::Organization(winner))
    );
}

#[tokio::test]
async fn e3590_protocol_one_and_cli_may_not_set_account_switching() {
    let (w, org) = fixture().await;
    let command = pb::Command {
        command_id: new_id(),
        body: Some(change(&org, "manual")),
    };
    assert!(check_command(1, &command).is_err());
    assert!(check_command(2, &command).is_ok());
    let cli = Caller {
        device_id: CLI_DEVICE_ID.into(),
        ..Default::default()
    };
    let result = w.engine.execute_from(command, &cli).await;
    assert!(matches!(result.result, Some(Outcome::Error(e)) if e.code() == ErrorCode::FailedPrecondition));
    snapshot(&w, &org);
}
