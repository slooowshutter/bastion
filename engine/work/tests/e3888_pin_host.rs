mod common;

use bastion_protocol::ids::new_id;
use bastion_protocol::pb::{self, ErrorCode, command::Body, command_result::Result as Outcome, host_event::Event};
use common::engine_world::EngineWorld;

fn decision(space: &pb::Workspace, pinned: bool) -> pb::SetWorkspacePin {
    pb::SetWorkspacePin {
        workspace_id: space.workspace_id.clone(),
        created_ms: space.created_ms,
        expected_changed_ms: space.pin.map_or(0, |pin| pin.changed_ms),
        pinned,
    }
}

fn workspace(outcome: Outcome) -> pb::Workspace {
    let Outcome::Workspace(workspace) = outcome else {
        panic!("expected a workspace")
    };
    workspace
}

#[tokio::test(flavor = "multi_thread")]
async fn e3888_host_pin_publishes_preserves_groups_and_replays_only_the_stored_reply() {
    let mut w = EngineWorld::new("exit 1").await;
    let project = w.project("example", "").await;
    let space = w.workspace(&project.project_id).await;
    assert!(w.registry.host_snapshot().supports_workspace_pins);
    let group = pb::WorkspaceGroup {
        group_id: new_id(),
        name: "Design".into(),
        ..Default::default()
    };
    w.run(Body::UpsertWorkspaceGroup(pb::UpsertWorkspaceGroup {
        group: Some(group.clone()),
    }))
    .await
    .expect("group");
    let grouped = workspace(
        w.run(Body::SetWorkspaceGroup(pb::SetWorkspaceGroup {
            workspace_id: space.workspace_id.clone(),
            group_id: group.group_id.clone(),
        }))
        .await
        .expect("move"),
    );
    let mut events = w.registry.subscribe_host().events;
    let command = Body::SetWorkspacePin(decision(&grouped, true));
    let id = new_id();
    let pinned = workspace(w.run_with(&id, command.clone()).await.expect("pin"));
    assert!(pinned.pin.is_some_and(|pin| pin.pinned && pin.changed_ms > 0));
    assert_eq!(
        pinned,
        pb::Workspace {
            pin: pinned.pin,
            ..grouped.clone()
        }
    );
    assert_eq!(w.stored_workspace(&space.workspace_id), pinned);
    assert!(w.registry.host_snapshot().workspaces.contains(&pinned));
    let unpinned = workspace(w.run(Body::SetWorkspacePin(decision(&pinned, false))).await.expect("unpin"));
    assert!(
        unpinned
            .pin
            .is_some_and(|pin| !pin.pinned && pin.changed_ms > decision(&pinned, false).expected_changed_ms)
    );
    assert_eq!(unpinned.group_id, group.group_id);
    let stale = w.run(command.clone()).await.expect_err("the revision changed");
    assert_eq!(stale.code(), ErrorCode::FailedPrecondition);
    assert_eq!(workspace(w.run_with(&id, command).await.expect("same ID")), pinned);
    let mut updates = Vec::new();
    while let Ok((_, event)) = events.try_recv() {
        if let Event::WorkspaceUpserted(shown) = event {
            updates.push(shown);
        }
    }
    assert_eq!(updates, [pinned, unpinned.clone()]);
    assert!(w.registry.host_snapshot().workspaces.contains(&unpinned));
    w.restart(true).await;
    let snapshot = w.registry.host_snapshot();
    assert!(snapshot.supports_workspace_pins && snapshot.workspaces.contains(&unpinned));
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e3888_wrong_target_and_competing_pin_writes_cannot_replace_the_decision() {
    let w = EngineWorld::new("exit 1").await;
    let project = w.project("example", "").await;
    let space = w.workspace(&project.project_id).await;
    let pin = decision(&space, true);
    for (change, code) in [
        (
            pb::SetWorkspacePin {
                workspace_id: String::new(),
                ..pin.clone()
            },
            ErrorCode::InvalidArgument,
        ),
        (
            pb::SetWorkspacePin {
                workspace_id: format!("{} ", space.workspace_id),
                ..pin.clone()
            },
            ErrorCode::InvalidArgument,
        ),
        (
            pb::SetWorkspacePin {
                workspace_id: new_id(),
                ..pin.clone()
            },
            ErrorCode::NotFound,
        ),
        (
            pb::SetWorkspacePin {
                created_ms: 0,
                ..pin.clone()
            },
            ErrorCode::InvalidArgument,
        ),
        (
            pb::SetWorkspacePin {
                created_ms: space.created_ms + 1,
                ..pin.clone()
            },
            ErrorCode::FailedPrecondition,
        ),
    ] {
        assert_eq!(
            w.run(Body::SetWorkspacePin(change)).await.expect_err("wrong workspace").code(),
            code
        );
    }
    assert_eq!(w.stored_workspace(&space.workspace_id), space);
    let (a, b) = tokio::join!(
        w.run(Body::SetWorkspacePin(pin)),
        w.run(Body::SetWorkspacePin(decision(&space, false)))
    );
    let (Ok(saved), Err(refused)) = (if a.is_ok() { (a, b) } else { (b, a) }) else {
        panic!("only the first decision should win")
    };
    assert_eq!(refused.code(), ErrorCode::FailedPrecondition);
    let saved = workspace(saved);
    assert_eq!(w.stored_workspace(&space.workspace_id), saved);
    assert!(w.registry.host_snapshot().workspaces.contains(&saved));
    w.registry.shutdown().await;
}
