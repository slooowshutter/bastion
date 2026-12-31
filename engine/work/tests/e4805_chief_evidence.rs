//! Exercise the real Check command, linked worktree and private Chief read.
mod common;

use bastion_protocol::{
    ids::new_id,
    pb::{self, command::Body, command_result::Result as Outcome},
};
use common::{claude_world::ClaudeWorld, git, move_world::as_mac, repo};
use sha2::{Digest, Sha256};

type TestResult<T = ()> = Result<T, Box<dyn std::error::Error + Send + Sync>>;

async fn evidence(world: &ClaudeWorld, target: &pb::ReadChiefWork) -> TestResult<Vec<pb::ChiefEvidence>> {
    let Ok(Outcome::ChiefWork(page)) = world.c.w.run(Body::ReadChiefWork(target.clone())).await else {
        return Err("no Chief work".into());
    };
    let row = page.work.first().ok_or("no linked task")?;
    Ok(row.evidence.clone())
}

#[tokio::test(flavor = "multi_thread")]
async fn e4805_a_claim_is_not_a_check_and_the_check_is_for_one_revision() -> TestResult {
    let world = ClaudeWorld::new().await;
    let w = &world.c.w;
    // A host-local remote is deliberately hidden from the app. Use an
    // independent repository with no remote for this owner-approved Check.
    let main = w.main("observed");
    let main = tokio::task::spawn_blocking(move || {
        repo(&main);
        main
    })
    .await?;
    let project = w.open(&main).await;
    let ws = w.workspace(&project.project_id).await;
    let folder = w.folder(&ws.workspace_id);
    let Ok(Outcome::Chief(home)) = w.run(Body::OpenChief(pb::OpenChief {})).await else {
        return Err("no Chief home".into());
    };
    let thread = world.claude_chat_in(&home.workspace_id).await.chat_id;
    let source = world.c.send(&thread, "Inspect this revision").await;
    world.c.turns(&thread, 1).await;
    let target = pb::ReadChiefWork {
        thread_id: thread.clone(),
        ..Default::default()
    };
    let worker = world.claude_chat_in(&ws.workspace_id).await;
    let task = pb::PlanTask {
        task_id: new_id(),
        state: pb::PlanTaskState::Done as i32,
        attempt: Some(pb::WorkerAttempt {
            prompt_id: new_id(),
            workspace_created_ms: ws.created_ms,
            outcome: pb::WorkerOutcome::Completed as i32,
            report: Some(pb::WorkerReport {
                outcome: pb::WorkerOutcome::Completed as i32,
                summary: "Checked".into(),
                checks: "Tests passed".into(),
                ..Default::default()
            }),
            ended_ms: 1,
            ..Default::default()
        }),
        ..Default::default()
    };
    let lane = pb::PlanLane {
        lane_id: new_id(),
        workspace_id: ws.workspace_id.clone(),
        chat_id: worker.chat_id,
        tasks: vec![task],
        ..Default::default()
    };
    let plan = pb::Plan {
        plan_id: new_id(),
        thread_id: thread.clone(),
        state: pb::PlanState::Proposed as i32,
        requires_worker_reports: true,
        lanes: vec![lane],
        ..Default::default()
    };
    let seed = pb::ChiefRequest {
        title: "Check".into(),
        links: vec![
            pb::ChiefWorkLink {
                kind: pb::ChiefLinkKind::Message as i32,
                chat_id: thread,
                prompt_id: source,
                ..Default::default()
            },
            pb::ChiefWorkLink {
                kind: pb::ChiefLinkKind::Task as i32,
                plan_id: plan.plan_id.clone(),
                lane_id: plan.lanes[0].lane_id.clone(),
                task_id: plan.lanes[0].tasks[0].task_id.clone(),
                ..Default::default()
            },
        ],
        ..Default::default()
    };
    w.store.lock().map_err(|_| "store")?.put_plan_with_requests(&plan, &[seed])?;
    assert!(!evidence(&world, &target).await?.iter().any(|e| e.source == "Mac Check"));
    let owner = w
        .registry
        .host_snapshot()
        .organizations
        .into_iter()
        .find(|org| org.organization_id == project.organization_id)
        .ok_or("organization")?;
    let branch = pb::ReadBranchCommits {
        workspace_id: ws.workspace_id.clone(),
        project_id: project.project_id.clone(),
        workspace_created_ms: ws.created_ms,
        branch: ws.branch.clone(),
        base_branch: project.settings.as_ref().ok_or("settings")?.base_branch.clone(),
    };
    let Ok(Outcome::BranchCommits(history)) = w.run(Body::ReadBranchCommits(branch.clone())).await else {
        return Err("no branch".into());
    };
    let run = pb::RunWorkspaceCommand {
        target: Some(branch),
        project_created_ms: project.created_ms,
        organization_id: owner.organization_id,
        organization_created_ms: owner.created_ms,
        git_login_id: owner.git_login_id,
        origin_sha256: Sha256::digest(project.origin_url.as_bytes()).to_vec(),
        port: ws.port_base,
        command: "true".into(),
    };
    let result = as_mac(
        w,
        Body::CheckWorkspaceCommand(pb::CheckWorkspaceCommand {
            run: Some(run),
            head: history.head.clone(),
            base: history.base,
        }),
    )
    .await;
    assert!(matches!(result, Ok(Outcome::Done(_))), "{result:?}");
    let observed = evidence(&world, &target).await?;
    assert!(
        observed
            .iter()
            .any(|e| e.source == "Mac Check" && e.freshness == "Current" && e.head == history.head && e.scope == "Workspace")
    );
    tokio::fs::write(folder.join("changed.txt"), "after").await?;
    assert!(
        evidence(&world, &target)
            .await?
            .iter()
            .any(|e| e.freshness == "Historical" && e.head == history.head)
    );
    tokio::task::spawn_blocking(move || {
        git(&folder, &["add", "changed.txt"]);
        git(&folder, &["commit", "-qm", "Change after check"]);
    })
    .await?;
    assert!(
        evidence(&world, &target)
            .await?
            .iter()
            .any(|e| e.freshness == "Historical" && e.head == history.head)
    );
    w.engine.stop_agents().await;
    w.registry.shutdown().await;
    Ok(())
}
