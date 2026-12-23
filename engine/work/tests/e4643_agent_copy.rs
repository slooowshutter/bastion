//! Check the real inventory, review, copy and host events using a local OpenCode fixture.
//! The HTTP copy needs a fresh OAuth login, so no transport is started.
mod common;
mod support;

use std::os::unix::fs::PermissionsExt;

use bastion_net::version::{HostNumbers, check_command};
use bastion_protocol::ids::{is_valid_id, new_id};
use bastion_protocol::pb::{
    self, CheckAgentServerCopy as Request, ErrorCode, agent_inventory_action::Action, command::Body, command_result::Result as Outcome,
};
use bastion_term::registry::{Caller, Upper};
use prost::Message;
use serde_json::{Value, json};
use support::{P4World, app, cli};
use tokio::{fs, sync::broadcast::error::TryRecvError};

type Test<T = ()> = Result<T, Box<dyn std::error::Error + Send + Sync>>;

const ENDPOINT: &str = "https://boards.example.com/mcp";
const PROGRAM: &str = r#"#!/bin/sh
set -eu
case "$*" in
    "debug config")
        printf . >> "$0.reads"
        exec /bin/cat "$0.json";;
    --version) echo 1.0.0;;
    *) exit 1;;
esac
"#;

async fn config(w: &P4World, entry: Value) -> Test {
    let data = json!({"mcp":{"Board-Web":entry}});
    fs::write(w.top.join("opencode.json"), data.to_string()).await?;
    Ok(())
}

async fn fixture() -> Test<(P4World, Caller, Request)> {
    let w = P4World::new().await;
    let program = w.top.join("opencode");
    fs::write(&program, PROGRAM).await?;
    fs::set_permissions(&program, std::fs::Permissions::from_mode(0o755)).await?;
    let settings = json!({"agent_paths":{"opencode":program,"codex":w.top.join("absent")},"claude_path":w.top.join("claude")});
    fs::write(w.root().join("state/settings.json"), settings.to_string()).await?;
    config(&w, json!({"type":"remote","url":ENDPOINT})).await?;
    let snapshot = w.registry.host_snapshot();
    let [owner] = snapshot.organizations.as_slice() else {
        return Err("expected just the initial organization".into());
    };
    let request = Request {
        agent: "opencode".into(),
        account: "a".into(),
        organization_id: owner.organization_id.clone(),
        organization_created_ms: owner.created_ms,
        name: "Board-Web".into(),
        url_host: "boards.example.com".into(),
        status: "configured".into(),
        expected_revision: String::new(),
    };
    Ok((w, app(), request))
}

async fn inventory(w: &P4World, caller: &Caller, request: &Request, refresh: bool) -> Test<pb::AgentServer> {
    let list = Body::ListAgentInventory(pb::ListAgentInventory {
        agent: request.agent.clone(),
        account: request.account.clone(),
        organization_id: request.organization_id.clone(),
        workspace_id: String::new(),
        refresh,
    });
    let Ok(Outcome::AgentInventory(mut inventory)) = w.exec(caller, list).await else {
        return Err("inventory was refused".into());
    };
    assert!(inventory.error.is_empty());
    assert_eq!(inventory.servers.len(), 1);
    let row = inventory.servers.remove(0);
    assert_eq!(row.name, request.name);
    Ok(row)
}

fn copy(request: &Request) -> Body {
    Body::CheckAgentServerCopy(request.clone())
}

fn receipt(answer: Result<Outcome, pb::Error>, request: &Request) -> Test<pb::AgentServerCopy> {
    let Ok(Outcome::AgentServerCopy(reply)) = answer else {
        return Err("missing server copy receipt".into());
    };
    assert!(reply.target.as_ref() == Some(request));
    assert_eq!(reply.hub_name, "board-web");
    assert!(is_valid_id(&reply.revision));
    assert!(!String::from_utf8_lossy(&reply.encode_to_vec()).contains("/mcp"));
    if request.expected_revision.is_empty() {
        assert!(reply.server_id.is_empty());
    } else {
        assert!(reply.revision == request.expected_revision);
        assert!(is_valid_id(&reply.server_id));
        assert!(reply.server_id != reply.revision);
    }
    Ok(reply)
}

async fn review(w: &P4World, caller: &Caller, request: &Request) -> Test<Request> {
    let row = inventory(w, caller, request, true).await?;
    assert_eq!(row.status, request.status);
    assert_eq!(row.url_host, request.url_host);
    assert!(row.copyable && !row.in_bastion && !row.off);
    let reply = receipt(w.exec(caller, copy(request)).await, request)?;
    assert!(w.registry.host_snapshot().mcp_servers.is_empty());
    Ok(Request {
        expected_revision: reply.revision,
        ..request.clone()
    })
}

async fn refused(w: &P4World, caller: &Caller, request: &Request) {
    let error = w.refused(caller, copy(request)).await;
    assert!(!error.message.is_empty());
    for hidden in ["Board-Web", "boards.example.com", "private-path", "/mcp", &request.organization_id] {
        assert!(!error.message.contains(hidden));
    }
    if !request.expected_revision.is_empty() {
        assert!(!error.message.contains(&request.expected_revision));
    }
}

#[tokio::test]
async fn e4643_confirmation_requires_a_paired_app_and_a_recent_listing() -> Test {
    let (w, caller, request) = fixture().await?;
    let host = w.host();
    let mut snapshot = host.snapshot;
    assert!(snapshot.supports_checked_server_copy);
    HostNumbers::start(1, host.seq, &mut snapshot);
    assert!(!snapshot.supports_checked_server_copy);
    let command = pb::Command {
        command_id: new_id(),
        body: Some(copy(&request)),
    };
    assert!(check_command(1, &command).is_err() && check_command(2, &command).is_ok());
    assert!(w.engine.beside(&command));
    assert_eq!(w.refused(&cli(), copy(&request)).await.message, "Use the app.");
    refused(&w, &caller, &request).await;
    let confirmation = review(&w, &caller, &request).await?;
    refused(&w, &app(), &confirmation).await;
    refused(&w, &cli(), &confirmation).await;
    assert!(w.registry.host_snapshot().mcp_servers.is_empty());
    let command_id = new_id();
    let made = receipt(w.exec_with(&caller, &command_id, copy(&confirmation)).await, &confirmation)?;
    let reads = fs::read(w.top.join("opencode.reads")).await?;
    assert!(w.exec_with(&caller, &command_id, copy(&confirmation)).await.is_err());
    assert_eq!(fs::read(w.top.join("opencode.reads")).await?, reads);
    let hub = w.wait_server(&made.server_id, pb::McpServerState::NeedsLogin).await;
    assert!(hub.enabled && hub.auth == pb::McpAuth::Oauth as i32 && hub.transport == pb::McpTransport::Http as i32);
    assert!(hub.command.is_empty() && hub.env_names.is_empty() && hub.header_name.is_empty() && hub.secrets_set.is_empty());
    assert_eq!(hub.name, made.hub_name);
    assert_eq!(hub.url, ENDPOINT);
    let original = inventory(&w, &caller, &request, false).await?;
    assert!(original.in_bastion && !original.off && original.status == request.status);
    assert_eq!(w.registry.host_snapshot().mcp_servers.len(), 1);
    w.stop().await;
    Ok(())
}

#[tokio::test]
async fn e4643_each_device_must_request_its_own_listing_even_when_it_is_cached() -> Test {
    let (w, first, request) = fixture().await?;
    let original = inventory(&w, &first, &request, true).await?;
    let second = app();
    refused(&w, &second, &request).await;

    let log = w.top.join("opencode.reads");
    let before = fs::read(&log).await?;
    let cached = inventory(&w, &second, &request, false).await?;
    assert_eq!(cached, original);
    assert_eq!(fs::read(&log).await?, before);
    receipt(w.exec(&second, copy(&request)).await, &request)?;
    assert!(fs::read(&log).await?.len() > before.len());
    assert!(w.registry.host_snapshot().mcp_servers.is_empty());
    w.stop().await;
    Ok(())
}

#[tokio::test]
async fn e4643_interleaved_confirmations_of_one_command_never_share_a_result() -> Test {
    let (w, caller, request) = fixture().await?;
    let confirmation = review(&w, &caller, &request).await?;
    let id = new_id();
    let (left, right) = tokio::join!(
        w.exec_with(&caller, &id, copy(&confirmation)),
        w.exec_with(&caller, &id, copy(&confirmation))
    );
    let winner = match (left, right) {
        (Ok(server), Err(_)) | (Err(_), Ok(server)) => receipt(Ok(server), &confirmation)?,
        _ => return Err("exactly one confirmation must succeed".into()),
    };
    let hub = w.registry.host_snapshot();
    assert_eq!(hub.mcp_servers.len(), 1);
    assert_eq!(hub.mcp_servers[0].server_id, winner.server_id);
    w.stop().await;
    Ok(())
}

#[tokio::test]
async fn e4643_two_devices_may_review_the_same_source_but_only_one_can_add_it() -> Test {
    let (w, first, request) = fixture().await?;
    let left = review(&w, &first, &request).await?;
    let second = app();
    let shown = inventory(&w, &second, &request, false).await?;
    assert!(shown.copyable && !shown.in_bastion);
    let right = Request {
        expected_revision: receipt(w.exec(&second, copy(&request)).await, &request)?.revision,
        ..request
    };
    assert!(left.expected_revision != right.expected_revision);
    let (a, b) = tokio::join!(w.exec(&first, copy(&left)), w.exec(&second, copy(&right)));
    let (winner, rejected) = match (a, b) {
        (Ok(server), Err(error)) => (receipt(Ok(server), &left)?, error),
        (Err(error), Ok(server)) => (receipt(Ok(server), &right)?, error),
        _ => return Err("conflicting copies must result in exactly one creation".into()),
    };
    assert!(matches!(rejected.code(), ErrorCode::AlreadyExists | ErrorCode::FailedPrecondition));
    let hub = w.registry.host_snapshot();
    assert_eq!(hub.mcp_servers.len(), 1);
    assert_eq!(hub.mcp_servers[0].server_id, winner.server_id);
    w.stop().await;
    Ok(())
}

#[tokio::test]
async fn e4643_a_path_change_hidden_behind_the_same_inventory_row_retires_the_review() -> Test {
    let (w, caller, request) = fixture().await?;
    let confirmation = review(&w, &caller, &request).await?;
    config(&w, json!({"type":"remote","url":"https://boards.example.com/"})).await?;
    refused(&w, &caller, &confirmation).await;
    config(&w, json!({"type":"remote","url":ENDPOINT})).await?;
    refused(&w, &caller, &confirmation).await;
    let current = review(&w, &caller, &request).await?;
    assert!(current.expected_revision != confirmation.expected_revision);
    let action = pb::AgentInventoryAction {
        agent: request.agent.clone(),
        account: request.account.clone(),
        organization_id: request.organization_id.clone(),
        action: Some(Action::ServerOff(request.name.clone())),
        ..Default::default()
    };
    assert!(matches!(
        w.exec(&caller, Body::AgentInventoryAction(action)).await,
        Ok(Outcome::AgentInventory(_))
    ));
    refused(&w, &caller, &current).await;
    assert!(w.registry.host_snapshot().mcp_servers.is_empty());
    w.stop().await;
    Ok(())
}

#[tokio::test]
async fn e4643_another_owner_or_changed_input_cannot_receive_a_reviewed_copy() -> Test {
    let (w, caller, request) = fixture().await?;
    let changes: &[fn(&mut Request)] = &[
        |r| r.organization_created_ms += 1,
        |r| r.organization_id = new_id(),
        |r| r.account = "b".into(),
        |r| r.name.make_ascii_lowercase(),
        |r| r.status = "connected".into(),
        |r| r.url_host = "second.example.com".into(),
    ];
    for change in changes {
        let mut confirmation = review(&w, &caller, &request).await?;
        change(&mut confirmation);
        refused(&w, &caller, &confirmation).await;
    }
    let confirmation = review(&w, &caller, &request).await?;
    let add = pb::CreateOrganization {
        organization_id: new_id(),
        name: "Another owner".into(),
    };
    assert!(matches!(
        w.exec(&caller, Body::CreateOrganization(add)).await,
        Ok(Outcome::Organization(_))
    ));
    refused(&w, &caller, &confirmation).await;
    refused(&w, &caller, &request).await;
    assert!(w.registry.host_snapshot().mcp_servers.is_empty());
    w.stop().await;
    Ok(())
}

#[tokio::test]
async fn e4643_hub_collisions_never_turn_on_an_existing_server() -> Test {
    for (name, url) in [("board-web", "https://other.example.com/mcp"), ("different", ENDPOINT)] {
        let (w, caller, request) = fixture().await?;
        let confirmation = review(&w, &caller, &request).await?;
        let existing = w
            .upsert_server(pb::McpServer {
                server_id: new_id(),
                name: name.into(),
                url: url.into(),
                transport: pb::McpTransport::Http as i32,
                auth: pb::McpAuth::Oauth as i32,
                enabled: false,
                ..Default::default()
            })
            .await;
        let error = w.refused(&caller, copy(&confirmation)).await;
        assert_eq!(error.code, ErrorCode::AlreadyExists as i32);
        let snapshot = w.registry.host_snapshot();
        let [only] = snapshot.mcp_servers.as_slice() else {
            return Err("one server expected".into());
        };
        assert_eq!(only.server_id, existing.server_id);
        assert!(only.url == url && !only.enabled && only.secrets_set.is_empty());
        w.stop().await;
    }
    Ok(())
}

#[tokio::test]
async fn e4643_a_private_path_cannot_enter_the_hub_even_for_one_event() -> Test {
    let (w, caller, request) = fixture().await?;
    let mut host = w.host();
    let confirmation = review(&w, &caller, &request).await?;
    config(&w, json!({"type":"remote","url":"https://boards.example.com/private-path"})).await?;
    refused(&w, &caller, &confirmation).await;
    let row = inventory(&w, &caller, &request, true).await?;
    assert_eq!(row.url_host, request.url_host);
    assert!(!String::from_utf8_lossy(&row.encode_to_vec()).contains("private-path"));
    refused(&w, &caller, &request).await;
    assert!(w.registry.host_snapshot().mcp_servers.is_empty());
    loop {
        match host.events.try_recv() {
            Ok((_, pb::host_event::Event::McpServerUpserted(_))) => return Err("a private server was published".into()),
            Ok(_) => {}
            Err(TryRecvError::Empty) => break,
            Err(error) => return Err(error.into()),
        }
    }
    w.stop().await;
    Ok(())
}

#[tokio::test]
async fn e4643_configured_does_not_make_an_unsafe_endpoint_copyable() -> Test {
    let (w, caller, request) = fixture().await?;
    for entry in [
        json!({"type":"remote","url":ENDPOINT,"headers":{"Accept":"text/plain"}}),
        json!({"type":"remote","url":"https://boards.example.com/mcp?mode=public"}),
        json!({"type":"remote","url":"https://boards.example.com:8443/mcp"}),
        json!({"type":"remote","url":"https://boards.example.com/mcp#section"}),
        json!({"type":"remote","url":"https://boards.example.com/%6dcp"}),
        json!({"type":"remote","url":"https://boards.example.com/ignored/../mcp"}),
        json!({"type":"remote","url":"https://127.0.0.1/mcp"}),
        json!({"type":"local","command":["never-run"]}),
    ] {
        config(&w, entry).await?;
        let row = inventory(&w, &caller, &request, true).await?;
        assert_eq!(row.status, request.status);
        refused(
            &w,
            &caller,
            &Request {
                url_host: row.url_host,
                ..request.clone()
            },
        )
        .await;
    }
    assert!(w.registry.host_snapshot().mcp_servers.is_empty());
    w.stop().await;
    Ok(())
}
