//! The default on Usage changes one field of a single, verified organization.
mod common;

use bastion_net::{devices::CLI_DEVICE_ID, version::check_command};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb::{self, ErrorCode, command::Body, command_result::Result as Outcome};
use bastion_term::registry::{Caller, Upper};
use common::engine_world::EngineWorld;

async fn fixture() -> (EngineWorld, pb::Organization) {
    let w = EngineWorld::new("").await;
    let Ok(Outcome::Organization(org)) = w
        .run(Body::CreateOrganization(pb::CreateOrganization {
            organization_id: new_id(),
            name: "Team".into(),
        }))
        .await
    else {
        panic!("cannot create test organization");
    };
    (w, org)
}

fn change(org: &pb::Organization, value: &str) -> Body {
    Body::SetResetDefault(pb::SetResetDefault {
        organization_id: org.organization_id.clone(),
        organization_name: org.name.clone(),
        created_ms: org.created_ms,
        expected_continue_at_reset: org.continue_at_reset.clone(),
        continue_at_reset: value.into(),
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
async fn e4055_preserves_unrelated_changes_and_deduplicates_an_older_request() {
    let (w, org) = fixture().await;
    assert!(org.continue_at_reset.is_empty());
    let disable = change(&org, "off");
    let mut latest = org.clone();
    latest.account_change = "manual".into();
    latest.accounts.push(pb::AgentAccount {
        account_id: new_id(),
        agent: "claude".into(),
        name: "Review".into(),
    });
    latest.git_email = "review@example.invalid".into();
    latest.git_name = "Reviewer".into();
    let update = Body::UpdateOrganization(pb::UpdateOrganization {
        organization: Some(latest.clone()),
    });
    assert_eq!(w.run(update).await, Ok(Outcome::Organization(latest.clone())));
    let id = new_id();
    let mut disabled = latest.clone();
    disabled.continue_at_reset = "off".into();
    assert_eq!(w.run_with(&id, disable.clone()).await, Ok(Outcome::Organization(disabled.clone())));
    snapshot(&w, &disabled);
    latest.continue_at_reset = "on".into();
    assert_eq!(w.run(change(&disabled, "on")).await, Ok(Outcome::Organization(latest.clone())));
    assert_eq!(w.run_with(&id, disable).await, Ok(Outcome::Organization(disabled)));
    snapshot(&w, &latest);
    assert_eq!(w.run(change(&latest, "on")).await, Ok(Outcome::Organization(latest)));
}

#[tokio::test]
async fn e4055_rejects_bad_values_and_an_outdated_choice() {
    let (w, org) = fixture().await;
    for value in ["", "on ", "automatic"] {
        assert_eq!(
            w.run(change(&org, value)).await.err().map(|e| e.code()),
            Some(ErrorCode::InvalidArgument)
        );
    }
    for i in 0..3 {
        let mut stale = org.clone();
        match i {
            0 => stale.created_ms += 1,
            1 => stale.name.push_str(" old"),
            _ => stale.continue_at_reset = "on".into(),
        }
        assert_eq!(
            w.run(change(&stale, "off")).await.err().map(|e| e.code()),
            Some(ErrorCode::FailedPrecondition)
        );
    }
    snapshot(&w, &org);
}

#[tokio::test]
async fn e4055_two_clients_cannot_overwrite_each_other() {
    let (w, org) = fixture().await;
    let (a, b) = tokio::join!(w.run(change(&org, "on")), w.run(change(&org, "off")));
    let (winner, loser) = match (a, b) {
        (Ok(Outcome::Organization(org)), Err(error)) | (Err(error), Ok(Outcome::Organization(org))) => (org, error),
        _ => panic!("expected exactly one change"),
    };
    assert_eq!(loser.code(), ErrorCode::FailedPrecondition);
    snapshot(&w, &winner);
}

#[tokio::test]
async fn e4055_rejects_cli_and_old_protocol() {
    let (w, org) = fixture().await;
    let command = pb::Command {
        command_id: new_id(),
        body: Some(change(&org, "off")),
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
