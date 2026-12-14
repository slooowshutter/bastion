//! A confirmed preference cannot overwrite an unrelated organization edit.
mod common;

use bastion_net::{devices::CLI_DEVICE_ID, version::check_command};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb::{self, ErrorCode, command::Body, command_result::Result as Outcome};
use bastion_term::registry::{Caller, Upper};
use common::engine_world::EngineWorld;

async fn fixture() -> (EngineWorld, pb::Organization) {
    let w = EngineWorld::new("").await;
    let created = Body::CreateOrganization(pb::CreateOrganization {
        organization_id: new_id(),
        name: "Studio".into(),
    });
    let Ok(Outcome::Organization(mut org)) = w.run(created).await else {
        panic!("create organization")
    };
    org.accounts = [
        ("claude", "One"),
        ("codex", "Two"),
        ("claude", "Three"),
        ("acp", "Four"),
        ("claude", "Five"),
    ]
    .into_iter()
    .map(|(agent, name)| pb::AgentAccount {
        account_id: new_id(),
        agent: agent.into(),
        name: name.into(),
    })
    .collect();
    org.git_name = "Studio team".into();
    org.git_email = "studio@example.invalid".into();
    org.account_change = "manual".into();
    org.continue_at_reset = "off".into();
    let Ok(Outcome::Organization(org)) = w
        .run(Body::UpdateOrganization(pb::UpdateOrganization { organization: Some(org) }))
        .await
    else {
        panic!("add accounts")
    };
    (w, org)
}

fn prefer(org: &pb::Organization, index: usize) -> Body {
    Body::PreferClaudeAccount(pb::PreferClaudeAccount {
        organization_id: org.organization_id.clone(),
        organization_name: org.name.clone(),
        expected_accounts: org.accounts.clone(),
        account_id: org.accounts[index].account_id.clone(),
    })
}

fn snapshot(w: &EngineWorld, org: &pb::Organization) {
    let hosts = w.registry.host_snapshot();
    assert_eq!(
        hosts.organizations.iter().find(|it| it.organization_id == org.organization_id),
        Some(org)
    );
}

#[tokio::test]
async fn e3570_reorder_only_claude_slots_and_reject_a_stale_second_device() {
    let (w, org) = fixture().await;
    let id = new_id();
    let first = prefer(&org, 4);
    let stale = prefer(&org, 2);
    let mut preferred = org.clone();
    preferred.accounts.swap(4, 2);
    preferred.accounts.swap(2, 0);
    for _ in 0..2 {
        assert_eq!(w.run_with(&id, first.clone()).await, Ok(Outcome::Organization(preferred.clone())));
    }
    snapshot(&w, &preferred);
    assert_eq!(
        w.run(stale).await.err().map(|error| error.code()),
        Some(ErrorCode::FailedPrecondition)
    );
    assert_eq!(w.run(prefer(&preferred, 0)).await, Ok(Outcome::Organization(preferred)));
}

#[tokio::test]
async fn e3570_never_replace_an_unrelated_change_or_choose_another_kind() {
    let (w, org) = fixture().await;
    for index in [1, 3] {
        assert_eq!(
            w.run(prefer(&org, index)).await.err().map(|e| e.code()),
            Some(ErrorCode::InvalidArgument)
        );
    }
    let mut changed = org.clone();
    changed.name.push_str(" changed");
    assert_eq!(
        w.run(prefer(&changed, 2)).await.err().map(|e| e.code()),
        Some(ErrorCode::FailedPrecondition)
    );
    changed = org.clone();
    changed.accounts[4] = changed.accounts[2].clone();
    assert_eq!(
        w.run(prefer(&changed, 2)).await.err().map(|e| e.code()),
        Some(ErrorCode::FailedPrecondition)
    );
    changed.organization_id.clear();
    assert_eq!(
        w.run(prefer(&changed, 2)).await.err().map(|e| e.code()),
        Some(ErrorCode::InvalidArgument)
    );
    snapshot(&w, &org);
}

#[tokio::test]
async fn e3570_protocol_one_and_cli_may_not_choose_an_account() {
    let (w, org) = fixture().await;
    let command = pb::Command {
        command_id: new_id(),
        body: Some(prefer(&org, 2)),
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

#[tokio::test]
async fn e3570_two_clients_cannot_overwrite_one_another() {
    let (w, org) = fixture().await;
    let (left, right) = tokio::join!(w.run(prefer(&org, 2)), w.run(prefer(&org, 4)));
    let (winner, loser) = match (left, right) {
        (Ok(Outcome::Organization(org)), Err(error)) | (Err(error), Ok(Outcome::Organization(org))) => (org, error),
        _ => panic!("exactly one update must succeed"),
    };
    assert_eq!(loser.code(), ErrorCode::FailedPrecondition);
    snapshot(&w, &winner);
    assert_eq!(w.run(prefer(&winner, 0)).await, Ok(Outcome::Organization(winner)));
}
