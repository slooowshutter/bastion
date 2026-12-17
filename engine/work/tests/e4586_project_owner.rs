//! A project move changes the tool profile of its live agents (CONTRACTS-4 §10.6).
mod common;
mod support;

use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::agent_event::Body as Event;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::{SessionState, ToolState};
use support::{P4World, PATIENCE};
use tokio::sync::broadcast;

fn changed(body: &Event) -> bool {
    matches!(body, Event::Notice(n) if n.level() == pb::NoticeLevel::Info && n.text == "The tools changed. They count from the next prompt.")
}

async fn wait_for(events: &mut broadcast::Receiver<pb::AgentEvent>, what: &str, found: fn(&Event) -> bool) {
    let waited = tokio::time::timeout(PATIENCE, async {
        loop {
            match events.recv().await {
                Ok(event) if event.body.as_ref().is_some_and(found) => break,
                Ok(_) => {}
                Err(error) => panic!("session ended waiting for {what}: {error}"),
            }
        }
    })
    .await;
    assert!(waited.is_ok(), "timed out waiting for {what}");
}

async fn prompt(w: &P4World, chat: &str) {
    let mut events = w.session(chat).await.events;
    w.send(chat, "Say ready").await;
    wait_for(&mut events, "completed turn", |e| matches!(e, Event::TurnCompleted(_))).await;
    w.wait_state(chat, SessionState::Idle).await;
}

async fn restricted(w: &P4World) -> String {
    let organization_id = new_id();
    let create = Body::CreateOrganization(pb::CreateOrganization {
        name: "Work".into(),
        organization_id: organization_id.clone(),
    });
    assert!(matches!(w.run(create).await, Ok(Outcome::Organization(_))));
    w.set_tool(&organization_id, "", "builtin:claude:WebSearch", ToolState::Off).await;
    organization_id
}

fn update(workspace: &pb::Workspace, name: &str, owner: &str) -> Body {
    Body::UpdateProject(pb::UpdateProject {
        project_id: workspace.project_id.clone(),
        name: name.into(),
        organization_id: owner.into(),
        ..Default::default()
    })
}

#[tokio::test(flavor = "multi_thread")]
async fn e4586_only_the_changed_idle_chat_restarts_with_the_new_owners_tools() {
    let w = P4World::new().await;
    w.replay("text", "--loop");
    let work = restricted(&w).await;
    let project = w.workspace("alpha").await;
    let other = w.workspace("beta").await;
    assert!(w.run(update(&other, "beta", &work)).await.is_ok());
    w.set_tool(&w.organization(), &project.workspace_id, "builtin:claude:Edit", ToolState::Off)
        .await;
    let chat = w.chat(&project.workspace_id).await.chat_id;
    let neighbor = w.chat(&other.workspace_id).await.chat_id;
    prompt(&w, &chat).await;
    prompt(&w, &neighbor).await;
    let session = w.read_chat(&chat).await.native_session_id;
    assert!(!session.is_empty());

    // Neither a refused move nor a successful rename should stop the existing process.
    let refused = w.refused(&support::app(), update(&project, "beta", &work)).await;
    assert_eq!(refused.code(), pb::ErrorCode::AlreadyExists);
    assert!(w.run(update(&project, "renamed", &w.organization())).await.is_ok());
    prompt(&w, &chat).await;
    assert_eq!(w.starts().len(), 2);
    assert!(!w.events(&chat).await.iter().any(|event| event.body.as_ref().is_some_and(changed)));

    let moved = w.run(update(&project, "renamed", &work)).await;
    assert!(matches!(moved, Ok(Outcome::Project(p)) if p.organization_id == work));
    w.wait_state(&chat, SessionState::Exited).await;
    let events = w.events(&chat).await;
    assert_eq!(events.iter().filter(|event| event.body.as_ref().is_some_and(changed)).count(), 1);
    assert!(
        events
            .iter()
            .any(|event| matches!(&event.body, Some(Event::SessionExited(exit)) if exit.reason == "stopped"))
    );
    assert_eq!(w.starts().len(), 2, "no process before the next prompt");

    prompt(&w, &chat).await;
    prompt(&w, &neighbor).await;
    let starts = w.starts();
    assert_eq!(starts.len(), 3);
    let Some(args) = starts[2]["argv"].as_array() else {
        panic!("no arguments for the resumed process")
    };
    assert!(args.windows(2).any(|pair| pair[0] == "--resume" && pair[1] == session));
    assert!(args.windows(2).any(|pair| pair[0] == "--disallowedTools" && pair[1] == "WebSearch"));
    assert!(
        !w.events(&neighbor)
            .await
            .iter()
            .any(|event| event.body.as_ref().is_some_and(changed))
    );
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e4586_moving_during_a_turn_stops_only_after_completion() {
    let w = P4World::new().await;
    let work = restricted(&w).await;
    let (workspace, chat) = w.held_chat("active").await;
    let mut events = w.session(&chat).await.events;
    assert!(w.run(update(&workspace, "active", &work)).await.is_ok());
    wait_for(&mut events, "tools changed notice", changed).await;
    assert_eq!(w.read_chat(&chat).await.state(), SessionState::Running);
    w.release();
    wait_for(&mut events, "end of held turn", |e| matches!(e, Event::TurnCompleted(_))).await;
    wait_for(
        &mut events,
        "deferred stop",
        |e| matches!(e, Event::SessionExited(exit) if exit.reason == "stopped"),
    )
    .await;
    w.wait_state(&chat, SessionState::Exited).await;
    w.stop().await;
}
