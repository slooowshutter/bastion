//! To-do 116 (CONTRACTS-2.md 6.8): the owner's groups of workspaces, on a
//! real engine, registry, store and git. Each command, its refusals, what
//! the `host` stream holds and sends, and what a connection of protocol 1
//! gets.

mod common;

use std::time::{Duration, Instant};

use bastion_core::limits::WORKSPACE_GROUP_NAME_MAX;
use bastion_net::version::{HostNumbers, check_command, rewrite_host_event, rewrite_result};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use bastion_protocol::pb::WorkspaceState;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::host_event::Event;
use common::engine_world::{EngineWorld, PATIENCE};

fn group(group_id: &str, name: &str) -> pb::WorkspaceGroup {
    pb::WorkspaceGroup {
        group_id: group_id.into(),
        name: name.into(),
        glyph: "cpu".into(),
        color: "#64B886".into(),
        ..Default::default()
    }
}

async fn upsert(w: &EngineWorld, group: pb::WorkspaceGroup) -> Result<pb::WorkspaceGroup, pb::Error> {
    let body = Body::UpsertWorkspaceGroup(pb::UpsertWorkspaceGroup { group: Some(group) });
    w.run(body).await.map(|outcome| match outcome {
        Outcome::WorkspaceGroup(group) => group,
        other => panic!("workspace_group: {other:?}"),
    })
}

async fn set(w: &EngineWorld, workspace_id: &str, group_id: &str) -> Result<pb::Workspace, pb::Error> {
    let body = Body::SetWorkspaceGroup(pb::SetWorkspaceGroup {
        workspace_id: workspace_id.into(),
        group_id: group_id.into(),
    });
    w.run(body).await.map(|outcome| match outcome {
        Outcome::Workspace(workspace) => workspace,
        other => panic!("workspace: {other:?}"),
    })
}

async fn done(w: &EngineWorld, body: Body) -> Result<(), pb::Error> {
    w.run(body).await.map(|outcome| match outcome {
        Outcome::Done(_) => {}
        other => panic!("done: {other:?}"),
    })
}

async fn remove(w: &EngineWorld, group_id: &str) -> Result<(), pb::Error> {
    done(
        w,
        Body::RemoveWorkspaceGroup(pb::RemoveWorkspaceGroup { group_id: group_id.into() }),
    )
    .await
}

async fn reorder(w: &EngineWorld, group_ids: &[&str]) -> Result<(), pb::Error> {
    let group_ids = group_ids.iter().map(|id| id.to_string()).collect();
    done(w, Body::ReorderWorkspaceGroups(pb::ReorderWorkspaceGroups { group_ids })).await
}

fn refused<T: std::fmt::Debug>(result: Result<T, pb::Error>) -> (ErrorCode, String) {
    let error = result.expect_err("refused");
    (ErrorCode::try_from(error.code).expect("a known code"), error.message)
}

/// `(group_id, name, position)` of each group of the snapshot, in its order.
fn snapshot_groups(w: &EngineWorld) -> Vec<(String, String, u32)> {
    w.registry
        .host_snapshot()
        .workspace_groups
        .into_iter()
        .map(|group| (group.group_id, group.name, group.position))
        .collect()
}

/// The group of a workspace in the snapshot.
fn snapshot_group_of(w: &EngineWorld, workspace_id: &str) -> String {
    w.registry
        .host_snapshot()
        .workspaces
        .into_iter()
        .find(|workspace| workspace.workspace_id == workspace_id)
        .expect("in the snapshot")
        .group_id
}

/// Every event sent so far on a subscription.
fn sent(events: &mut tokio::sync::broadcast::Receiver<(u64, Event)>) -> Vec<Event> {
    let mut all = Vec::new();
    while let Ok((_, event)) = events.try_recv() {
        all.push(event);
    }
    all
}

/// A project with one workspace, `READY`.
async fn one_workspace(w: &EngineWorld) -> (pb::Project, pb::Workspace) {
    let project = w.project("alpha", "").await;
    let workspace = w.workspace(&project.project_id).await;
    (project, workspace)
}

#[tokio::test(flavor = "multi_thread")]
async fn e116_a_group_is_made_last_and_changed_in_place() {
    let w = EngineWorld::new("exit 1").await;
    let (ui, voice) = (new_id(), new_id());
    let mut host = w.registry.subscribe_host().events;

    let first = upsert(&w, group(&ui, "  UI  ")).await.expect("made");
    assert_eq!((first.name.as_str(), first.position), ("UI", 0), "trimmed, first");
    assert_eq!((first.glyph.as_str(), first.color.as_str()), ("cpu", "#64B886"));
    assert!(first.created_ms > 0);
    let second = upsert(&w, group(&voice, "Voice")).await.expect("made");
    assert_eq!(second.position, 1, "last");

    // A change keeps the place and the time; `position` and `created_ms` of the command are not read.
    let changed = upsert(
        &w,
        pb::WorkspaceGroup {
            position: 9,
            created_ms: 1,
            glyph: String::new(),
            ..group(&ui, "Design")
        },
    )
    .await
    .expect("changed");
    assert_eq!(
        (changed.name.as_str(), changed.glyph.as_str(), changed.position, changed.created_ms),
        ("Design", "", 0, first.created_ms)
    );
    // Two groups may have one name.
    upsert(&w, group(&new_id(), "Design")).await.expect("the same name");

    let names: Vec<(String, u32)> = snapshot_groups(&w).into_iter().map(|(_, name, at)| (name, at)).collect();
    assert_eq!(names, [("Design".into(), 0), ("Voice".into(), 1), ("Design".into(), 2)]);
    let events: Vec<String> = sent(&mut host)
        .into_iter()
        .map(|event| match event {
            Event::WorkspaceGroupUpserted(group) => group.name,
            other => panic!("only the groups: {other:?}"),
        })
        .collect();
    assert_eq!(events, ["UI", "Voice", "Design", "Design"]);
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e116_a_wrong_group_is_refused_and_nothing_is_kept() {
    let w = EngineWorld::new("exit 1").await;
    let id = new_id();
    let invalid = |result| refused(result).0;
    let none = Body::UpsertWorkspaceGroup(pb::UpsertWorkspaceGroup { group: None });
    assert_eq!(refused(w.run(none).await).0, ErrorCode::InvalidArgument);
    assert_eq!(invalid(upsert(&w, group("not-an-id", "UI")).await), ErrorCode::InvalidArgument);
    assert_eq!(invalid(upsert(&w, group(&id, "   ")).await), ErrorCode::InvalidArgument);
    assert_eq!(invalid(upsert(&w, group(&id, "two\nlines")).await), ErrorCode::InvalidArgument);
    let long = "é".repeat(WORKSPACE_GROUP_NAME_MAX + 1);
    assert_eq!(invalid(upsert(&w, group(&id, &long)).await), ErrorCode::InvalidArgument);
    let glyph = pb::WorkspaceGroup {
        glyph: "g".repeat(WORKSPACE_GROUP_NAME_MAX + 1),
        ..group(&id, "UI")
    };
    assert_eq!(invalid(upsert(&w, glyph).await), ErrorCode::InvalidArgument);
    let color = pb::WorkspaceGroup {
        color: "#fff\t".into(),
        ..group(&id, "UI")
    };
    assert_eq!(invalid(upsert(&w, color).await), ErrorCode::InvalidArgument);
    assert!(snapshot_groups(&w).is_empty());
    assert!(w.store.lock().expect("lock").workspace_groups().expect("read").is_empty());

    // Exactly the limit, in characters, is kept.
    let longest = "é".repeat(WORKSPACE_GROUP_NAME_MAX);
    assert_eq!(upsert(&w, group(&id, &longest)).await.expect("kept").name, longest);
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e116_a_workspace_goes_into_a_group_and_out_again() {
    let w = EngineWorld::new("exit 1").await;
    let (_, workspace) = one_workspace(&w).await;
    let id = workspace.workspace_id.clone();
    assert_eq!(workspace.group_id, "", "a new workspace is in no group");
    let ui = upsert(&w, group(&new_id(), "UI")).await.expect("made").group_id;
    let mut host = w.registry.subscribe_host().events;

    let moved = set(&w, &id, &ui).await.expect("in the group");
    assert_eq!(moved.group_id, ui);
    assert_eq!(w.stored_workspace(&id).group_id, ui);
    assert_eq!(snapshot_group_of(&w, &id), ui);
    match sent(&mut host).as_slice() {
        [Event::WorkspaceUpserted(event)] => assert_eq!(event.group_id, ui),
        other => panic!("one workspace_upserted: {other:?}"),
    }

    let out = set(&w, &id, "").await.expect("out");
    assert_eq!(out.group_id, "");
    assert_eq!(snapshot_group_of(&w, &id), "");

    assert_eq!(refused(set(&w, &id, &new_id()).await).0, ErrorCode::NotFound);
    assert_eq!(refused(set(&w, &new_id(), &ui).await).0, ErrorCode::NotFound);
    assert_eq!(w.stored_workspace(&id).group_id, "", "nothing changed");
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e116_a_workspace_is_made_in_a_group_and_its_steps_keep_it() {
    let w = EngineWorld::new("exit 1").await;
    let project = w.project("alpha", "").await;
    let (ui, voice) = (new_id(), new_id());
    upsert(&w, group(&ui, "UI")).await.expect("made");
    upsert(&w, group(&voice, "Voice")).await.expect("made");

    let create = |group_id: &str| {
        Body::CreateWorkspace(pb::CreateWorkspace {
            project_id: project.project_id.clone(),
            group_id: group_id.into(),
            ..Default::default()
        })
    };
    let created = match w.run(create(&ui)).await {
        Ok(Outcome::Workspace(workspace)) => workspace,
        other => panic!("create_workspace: {other:?}"),
    };
    assert_eq!(created.group_id, ui);
    let id = created.workspace_id.clone();
    // Moved while its steps run: each later publish of the steps holds a
    // copy from before, and must not take the old group back.
    set(&w, &id, &voice).await.expect("moved");
    let deadline = Instant::now() + PATIENCE;
    while w.stored_workspace(&id).state == WorkspaceState::Creating as i32 {
        assert!(Instant::now() < deadline, "the workspace never settled");
        tokio::time::sleep(Duration::from_millis(30)).await;
    }
    assert_eq!(w.stored_workspace(&id).state, WorkspaceState::Ready as i32);
    assert_eq!(w.stored_workspace(&id).group_id, voice);
    assert_eq!(snapshot_group_of(&w, &id), voice);

    // An unknown group: no workspace is made.
    let before = w.store.lock().expect("lock").workspaces().expect("read").len();
    assert_eq!(refused(w.run(create(&new_id())).await).0, ErrorCode::NotFound);
    assert_eq!(w.store.lock().expect("lock").workspaces().expect("read").len(), before);
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e116_a_removed_group_leaves_its_workspaces_in_no_group() {
    let w = EngineWorld::new("exit 1").await;
    let (project, first) = one_workspace(&w).await;
    let second = w.workspace(&project.project_id).await;
    let third = w.workspace(&project.project_id).await;
    let (ui, voice) = (new_id(), new_id());
    upsert(&w, group(&ui, "UI")).await.expect("made");
    upsert(&w, group(&voice, "Voice")).await.expect("made");
    for (workspace, group_id) in [(&first, &ui), (&second, &ui), (&third, &voice)] {
        set(&w, &workspace.workspace_id, group_id).await.expect("in");
    }
    let mut host = w.registry.subscribe_host().events;

    remove(&w, &ui).await.expect("removed");
    for workspace in [&first, &second] {
        assert_eq!(w.stored_workspace(&workspace.workspace_id).group_id, "");
        assert_eq!(snapshot_group_of(&w, &workspace.workspace_id), "");
    }
    assert_eq!(snapshot_group_of(&w, &third.workspace_id), voice, "another group stays");
    let names: Vec<String> = snapshot_groups(&w).into_iter().map(|(_, name, _)| name).collect();
    assert_eq!(names, ["Voice"]);
    // Its workspaces first, then the group.
    let events = sent(&mut host);
    let mut left: Vec<String> = events[..2]
        .iter()
        .map(|event| match event {
            Event::WorkspaceUpserted(workspace) if workspace.group_id.is_empty() => workspace.workspace_id.clone(),
            other => panic!("a workspace in no group: {other:?}"),
        })
        .collect();
    left.sort();
    let mut want = vec![first.workspace_id.clone(), second.workspace_id.clone()];
    want.sort();
    assert_eq!(left, want);
    assert_eq!(events[2..], [Event::WorkspaceGroupRemoved(pb::Removed { id: ui.clone() })]);

    assert_eq!(refused(remove(&w, &ui).await).0, ErrorCode::NotFound);
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e116_the_groups_are_reordered_and_a_wrong_order_is_refused() {
    let w = EngineWorld::new("exit 1").await;
    let (a, b, c) = (new_id(), new_id(), new_id());
    for (id, name) in [(&a, "A"), (&b, "B"), (&c, "C")] {
        upsert(&w, group(id, name)).await.expect("made");
    }
    let mut host = w.registry.subscribe_host().events;

    reorder(&w, &[&a, &c, &b]).await.expect("reordered");
    let order: Vec<(String, u32)> = snapshot_groups(&w).into_iter().map(|(_, name, at)| (name, at)).collect();
    assert_eq!(order, [("A".into(), 0), ("C".into(), 1), ("B".into(), 2)]);
    let stored: Vec<String> = w
        .store
        .lock()
        .expect("lock")
        .workspace_groups()
        .expect("read")
        .into_iter()
        .map(|group| group.name)
        .collect();
    assert_eq!(stored, ["A", "C", "B"]);
    // Only the groups whose place changed.
    let moved: Vec<(String, u32)> = sent(&mut host)
        .into_iter()
        .map(|event| match event {
            Event::WorkspaceGroupUpserted(group) => (group.name, group.position),
            other => panic!("only the groups: {other:?}"),
        })
        .collect();
    assert_eq!(moved, [("C".into(), 1), ("B".into(), 2)]);

    for wrong in [
        vec![a.as_str(), c.as_str()],
        vec![&a, &c, &b, &b],
        vec![&a, &c, "x"],
        vec![&a, &a, &b],
    ] {
        assert_eq!(refused(reorder(&w, &wrong).await).0, ErrorCode::InvalidArgument, "{wrong:?}");
    }
    let names: Vec<String> = snapshot_groups(&w).into_iter().map(|(_, name, _)| name).collect();
    assert_eq!(names, ["A", "C", "B"], "nothing changed");
    assert!(sent(&mut host).is_empty());
    // A new group after a reorder is last.
    assert_eq!(upsert(&w, group(&new_id(), "D")).await.expect("made").position, 3);
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e116_the_groups_are_in_the_snapshot_after_a_restart() {
    let mut w = EngineWorld::new("exit 1").await;
    let (_, workspace) = one_workspace(&w).await;
    let (a, b) = (new_id(), new_id());
    upsert(&w, group(&a, "A")).await.expect("made");
    upsert(&w, group(&b, "B")).await.expect("made");
    reorder(&w, &[&b, &a]).await.expect("reordered");
    set(&w, &workspace.workspace_id, &a).await.expect("in");
    let before = snapshot_groups(&w);

    w.restart(true).await;
    assert_eq!(snapshot_groups(&w), before);
    assert_eq!(snapshot_group_of(&w, &workspace.workspace_id), a);
    w.registry.shutdown().await;
}

#[test]
fn e116_the_group_commands_need_protocol_2() {
    for body in [
        Body::UpsertWorkspaceGroup(pb::UpsertWorkspaceGroup::default()),
        Body::RemoveWorkspaceGroup(pb::RemoveWorkspaceGroup::default()),
        Body::ReorderWorkspaceGroups(pb::ReorderWorkspaceGroups::default()),
        Body::SetWorkspaceGroup(pb::SetWorkspaceGroup::default()),
    ] {
        let command = pb::Command {
            command_id: new_id(),
            body: Some(body),
        };
        let error = check_command(1, &command).expect_err("version 1");
        assert_eq!(
            (error.code, error.message.as_str()),
            (ErrorCode::InvalidArgument, "This command needs protocol 2.")
        );
        assert!(check_command(2, &command).is_ok());
    }
}

#[test]
fn e116_protocol_1_gets_no_group() {
    let in_group = pb::Workspace {
        workspace_id: new_id(),
        group_id: new_id(),
        ..Default::default()
    };
    let groups = vec![group(&new_id(), "UI")];
    for (version, kept) in [(1, false), (2, true)] {
        let mut snapshot = pb::HostSnapshot {
            workspaces: vec![in_group.clone()],
            workspace_groups: groups.clone(),
            ..Default::default()
        };
        let mut numbers = HostNumbers::start(version, 4, &mut snapshot);
        assert_eq!(snapshot.workspace_groups.is_empty(), !kept, "{version}");
        assert_eq!(snapshot.workspaces[0].group_id.is_empty(), !kept, "{version}");

        let upserted = Event::WorkspaceGroupUpserted(groups[0].clone());
        let removed = Event::WorkspaceGroupRemoved(pb::Removed { id: new_id() });
        assert_eq!(numbers.number(5, &upserted).is_some(), kept, "{version}");
        assert_eq!(numbers.number(6, &removed).is_some(), kept, "{version}");

        let mut event = Event::WorkspaceUpserted(in_group.clone());
        rewrite_host_event(version, &mut event);
        assert_eq!(event == Event::WorkspaceUpserted(in_group.clone()), kept, "{version}");
        let mut result = pb::CommandResult {
            result: Some(Outcome::Workspace(in_group.clone())),
            ..Default::default()
        };
        rewrite_result(version, &mut result);
        assert_eq!(result.result == Some(Outcome::Workspace(in_group.clone())), kept, "{version}");
    }
}
