//! A proposal travels through the real tool, store, authorization and plan runner.
mod common;
mod support;

use bastion_net::version::{HostNumbers, check_command};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb::{self, command::Body, command_result::Result as Outcome};
use bastion_term::registry::Upper;
use common::{claude_world::ClaudeWorld, engine_world::EngineWorld};
use serde_json::{Value, json};

type TestResult<T = ()> = Result<T, Box<dyn std::error::Error + Send + Sync>>;

async fn tool(world: &EngineWorld, thread: &str, name: &str, arguments: Value) -> TestResult<(String, bool)> {
    let call = pb::HubCall {
        chat_id: thread.into(),
        message: support::tools_call(json!(1), name, arguments).to_string(),
    };
    let Ok(Outcome::HubReply(reply)) = world.run(Body::HubCall(call)).await else {
        return Err("Chief tool failed".into());
    };
    Ok(support::result_text(&serde_json::from_str(&reply.reply)?))
}

fn proposal(project_id: &str) -> Value {
    json!({
        "title":"Shared CSV fixture","requires_worker_reports":true,
        "items":[
            {"number":1,"kind":"task","said":"Prepare a CSV fixture"},
            {"number":2,"kind":"question_for_owner","said":"Confirm the format","note":"Include column headers?"}
        ],
        "lanes":[{
            "title":"CSV fixtures","project_id":project_id,"agent":"claude",
            "tasks":[{"items":[1],"title":"Add fixture","kind":"test","size":"S","high_risk":false,
                "prompt":"Prepare the requested sample.","files":["sample.csv"],"waits_for_item":2}]
        }]
    })
}

fn start(plan: &pb::Plan) -> Body {
    Body::StartReportedPlan(pb::StartReportedPlan {
        plan_id: plan.plan_id.clone(),
        work_revision: plan.work_revision.clone(),
    })
}

fn answer(plan: &pb::Plan, text: &str) -> pb::ChangePlan {
    pb::ChangePlan {
        plan_id: plan.plan_id.clone(),
        change: Some(pb::change_plan::Change::Answer(pb::PlanAnswer {
            number: 2,
            answer: text.into(),
        })),
    }
}

fn checked_answer(plan: &pb::Plan, text: &str) -> Body {
    Body::ChangeReportedPlan(pb::ChangeReportedPlan {
        change: Some(answer(plan, text)),
        work_revision: plan.work_revision.clone(),
    })
}

async fn home(world: &ClaudeWorld) -> TestResult<String> {
    let Ok(Outcome::Chief(home)) = world.c.w.run(Body::OpenChief(pb::OpenChief {})).await else {
        return Err("could not open Chief".into());
    };
    Ok(world.claude_chat_in(&home.workspace_id).await.chat_id)
}

#[tokio::test(flavor = "multi_thread")]
async fn s4800_only_the_reviewed_route_and_revision_can_start_once() -> TestResult {
    let world = ClaudeWorld::new().await;
    let thread = home(&world).await?;
    let w = &world.c.w;
    let mut proposed = proposal(&world.c.project.project_id);
    let (text, refused) = tool(w, &thread, "propose_plan", proposed.clone()).await?;
    assert!(!refused, "{text}");
    let mut snapshot = w.registry.host_snapshot();
    assert!(snapshot.supports_chief_work);
    let original = snapshot.plans.first().ok_or("no proposal")?.clone();
    assert!(original.requires_worker_reports && !original.work_revision.is_empty());
    assert_eq!(original.lanes[0].agent, "claude");
    assert!(!original.lanes[0].route_reason.is_empty());
    HostNumbers::start(1, w.registry.subscribe_host().seq, &mut snapshot);
    assert!(!snapshot.supports_chief_work && snapshot.plans.is_empty());
    let command = pb::Command {
        command_id: new_id(),
        body: Some(start(&original)),
    };
    assert!(check_command(1, &command).is_err() && check_command(2, &command).is_ok());
    assert!(!w.engine.beside(&command));
    let denied = w.engine.execute_from(command, &support::cli()).await;
    assert!(matches!(denied.result, Some(Outcome::Error(error)) if error.message == "Use the app."));
    let legacy = Body::StartPlan(pb::StartPlan {
        plan_id: original.plan_id.clone(),
    });
    assert!(matches!(w.run(legacy).await, Err(error) if error.code == pb::ErrorCode::FailedPrecondition as i32));
    let (text, refused) = tool(w, &thread, "start_plan", json!({"plan":original.plan_id})).await?;
    assert!(refused && text.contains("app"), "{text}");
    // A revision must preserve the agreed report policy even if the tool omits it.
    proposed["plan"] = json!(original.plan_id);
    proposed["title"] = json!("Revised CSV fixture");
    proposed["lanes"][0]["lane_id"] = json!(original.lanes[0].lane_id);
    proposed["lanes"][0]["tasks"][0]["task_id"] = json!(original.lanes[0].tasks[0].task_id);
    proposed.as_object_mut().ok_or("proposal")?.remove("requires_worker_reports");
    let (text, refused) = tool(w, &thread, "change_plan", proposed).await?;
    assert!(!refused, "{text}");
    let current = w.registry.host_snapshot().plans.pop().ok_or("no revision")?;
    assert_ne!(current.work_revision, original.work_revision);
    assert!(current.requires_worker_reports && current.state() == pb::PlanState::Proposed);
    assert!(matches!(w.run(start(&original)).await, Err(error) if error.code == pb::ErrorCode::FailedPrecondition as i32));
    let (left, right) = tokio::join!(w.run(start(&current)), w.run(start(&current)));
    let running = match (left, right) {
        (Ok(Outcome::Plan(plan)), Err(_)) | (Err(_), Ok(Outcome::Plan(plan))) => plan,
        other => panic!("one checked approval must win: {other:?}"),
    };
    assert_eq!(running.state(), pb::PlanState::Running);
    assert_ne!(running.work_revision, current.work_revision);
    assert_eq!(running.lanes[0].agent, current.lanes[0].agent);
    let stop = Body::StopPlan(pb::StopPlan {
        plan_id: running.plan_id.clone(),
        lane_id: String::new(),
    });
    assert!(matches!(w.run(stop).await, Ok(Outcome::Plan(plan)) if plan.state() == pb::PlanState::Stopped));
    assert!(w.run(start(&running)).await.is_err());
    assert!(w.registry.host_snapshot().plans.is_empty());
    w.engine.stop_agents().await;
    w.registry.shutdown().await;
    Ok(())
}

#[tokio::test(flavor = "multi_thread")]
async fn s4800_answers_cannot_follow_a_reused_question_number() -> TestResult {
    let world = ClaudeWorld::new().await;
    let thread = home(&world).await?;
    let w = &world.c.w;
    let mut proposed = proposal(&world.c.project.project_id);
    let (text, refused) = tool(w, &thread, "propose_plan", proposed.clone()).await?;
    assert!(!refused, "{text}");
    let original = w.registry.host_snapshot().plans.pop().ok_or("no proposal")?;
    let command = pb::Command {
        command_id: new_id(),
        body: Some(checked_answer(&original, "Yes")),
    };
    assert!(check_command(1, &command).is_err() && check_command(2, &command).is_ok());
    assert!(!w.engine.beside(&command));
    let denied = w.engine.execute_from(command, &support::cli()).await;
    assert!(matches!(denied.result, Some(Outcome::Error(error)) if error.message == "Use the app."));
    let legacy = Body::ChangePlan(answer(&original, "Yes"));
    assert!(matches!(w.run(legacy).await, Err(error) if error.code == pb::ErrorCode::FailedPrecondition as i32));

    proposed["plan"] = json!(original.plan_id);
    proposed["items"][1]["note"] = json!("Use semicolon delimiters?");
    proposed["lanes"][0]["lane_id"] = json!(original.lanes[0].lane_id);
    proposed["lanes"][0]["tasks"][0]["task_id"] = json!(original.lanes[0].tasks[0].task_id);
    let (text, refused) = tool(w, &thread, "change_plan", proposed).await?;
    assert!(!refused, "{text}");
    let revised = w.registry.host_snapshot().plans.pop().ok_or("no revision")?;
    assert_ne!(revised.work_revision, original.work_revision);
    let stale = checked_answer(&original, "Yes");
    assert!(matches!(w.run(stale).await, Err(error) if error.code == pb::ErrorCode::FailedPrecondition as i32));
    assert_eq!(w.registry.host_snapshot().plans, std::slice::from_ref(&revised));
    let (left, right) = tokio::join!(w.run(checked_answer(&revised, "Yes")), w.run(checked_answer(&revised, "No")));
    let answered = match (left, right) {
        (Ok(Outcome::Plan(plan)), Err(error)) | (Err(error), Ok(Outcome::Plan(plan))) => {
            assert_eq!(error.code, pb::ErrorCode::FailedPrecondition as i32);
            plan
        }
        other => panic!("one checked answer must win: {other:?}"),
    };
    assert_ne!(answered.work_revision, revised.work_revision);
    assert!(matches!(answered.items[1].answer.as_str(), "Yes" | "No"));
    assert_eq!(answered.state(), pb::PlanState::Proposed);
    assert!(w.run(start(&revised)).await.is_err());
    assert_eq!(w.registry.host_snapshot().plans, [answered]);
    w.engine.stop_agents().await;
    w.registry.shutdown().await;
    Ok(())
}

#[tokio::test(flavor = "multi_thread")]
async fn e4806_an_unavailable_explicit_model_cannot_fall_back_on_approval() -> TestResult {
    let world = ClaudeWorld::new().await;
    let thread = home(&world).await?;
    let w = &world.c.w;
    let mut proposed = proposal(&world.c.project.project_id);
    let unavailable = "missing-model-in-this-fixture";
    proposed["lanes"][0]["model"] = json!(unavailable);
    let before = w.registry.host_snapshot().workspaces.len();
    let (text, refused) = tool(w, &thread, "propose_plan", proposed).await?;
    assert!(!refused, "{text}");
    let shown = w.registry.host_snapshot().plans.pop().ok_or("no proposal")?;
    assert_eq!(shown.lanes[0].agent, "claude");
    assert_eq!(shown.lanes[0].model, unavailable);
    assert!(shown.lanes[0].route_reason.contains("model"));
    let Err(reason) = w.run(start(&shown)).await else {
        return Err("unavailable route started".into());
    };
    assert_eq!(reason.code, pb::ErrorCode::FailedPrecondition as i32);
    assert!(reason.message.contains("model"));
    let after = w.registry.host_snapshot();
    assert_eq!(after.plans, [shown]);
    assert_eq!(after.workspaces.len(), before);
    w.engine.stop_agents().await;
    w.registry.shutdown().await;
    Ok(())
}

#[tokio::test(flavor = "multi_thread")]
async fn s4800_one_delivered_owner_prompt_can_reference_one_task_from_two_requests() -> TestResult {
    let world = ClaudeWorld::new().await;
    let thread = home(&world).await?;
    let prompt = world.c.send(&thread, "Prepare one sample for the export and the chart").await;
    world.c.turns(&thread, 1).await;
    let w = &world.c.w;
    let (text, refused) = tool(w, &thread, "overview", json!({"owner_messages":true})).await?;
    assert!(!refused, "{text}");
    let sources: Value = serde_json::from_str(&text)?;
    let delivered = sources["delivered_owner_messages_newest_first"][0]["prompt"]
        .as_str()
        .ok_or("no delivered owner prompt")?;
    assert_eq!(delivered, prompt);
    let mut proposed = proposal(&world.c.project.project_id);
    proposed["lanes"][0].as_object_mut().ok_or("lane")?.remove("agent");
    proposed["requests"] = json!([
        {"title":"Export sample","prompts":[delivered],"items":[1]},
        {"title":"Chart sample","prompts":[delivered],"items":[1]}
    ]);
    let before = w.registry.host_snapshot().workspaces.len();
    let (text, refused) = tool(w, &thread, "propose_plan", proposed).await?;
    assert!(!refused, "{text}");
    let target = pb::ReadChiefWork {
        thread_id: thread.clone(),
        chat_id: thread.clone(),
        prompt_id: prompt,
        ..Default::default()
    };
    let read = Body::ReadChiefWork(target.clone());
    let denied = w
        .engine
        .execute_from(
            pb::Command {
                command_id: new_id(),
                body: Some(read.clone()),
            },
            &support::cli(),
        )
        .await;
    assert!(matches!(denied.result, Some(Outcome::Error(error)) if error.message == "Use the app."));
    let Ok(Outcome::ChiefWork(page)) = w.run(read).await else {
        return Err("missing Chief history".into());
    };
    assert_eq!(page.target.as_ref(), Some(&target));
    assert_eq!(page.requests.len(), 2);
    assert!(page.requests.iter().all(|request| request.thread_id == thread));
    assert_eq!(page.work.len(), 1);
    assert_eq!(page.work[0].request_ids.len(), 2);
    let host = w.registry.host_snapshot();
    assert_eq!(host.workspaces.len(), before);
    assert_eq!(host.plans[0].state(), pb::PlanState::Proposed);
    assert_eq!(host.plans[0].lanes[0].agent, "claude");
    assert!(host.plans[0].lanes[0].route_reason.contains("default"));
    assert_eq!(host.plans[0].lanes[0].tasks.len(), 1);
    w.engine.stop_agents().await;
    w.registry.shutdown().await;
    Ok(())
}

#[tokio::test(flavor = "multi_thread")]
async fn e4801_the_direct_tool_accepts_a_tracked_brief_and_preserves_the_owners_draft() -> TestResult {
    let world = ClaudeWorld::new().await;
    let thread = home(&world).await?;
    let w = &world.c.w;
    let prompt = world.c.send(&thread, "Inspect the report").await;
    world.c.turns(&thread, 1).await;
    let worker = world.claude_chat().await;
    let request = |source: &str| {
        json!({"chat":worker.chat_id, "text":{
            "brief":"Inspect the report", "requests":[{"title":"Review", "prompts":[source]}]
        }})
    };
    let (_, refused) = tool(w, &thread, "send", request(&new_id())).await?;
    assert!(refused);
    assert!(w.registry.host_snapshot().chief_actions.is_empty());
    let (text, refused) = tool(w, &thread, "send", request(&prompt)).await?;
    assert!(!refused, "{text}");
    let action = w.registry.host_snapshot().chief_actions.pop().ok_or("missing draft")?;
    assert_eq!(action.state(), pb::ChiefActionState::Draft);
    assert!(action.text.contains("report_to_chief"));
    let Ok(Outcome::ChiefWork(page)) = w
        .run(Body::ReadChiefWork(pb::ReadChiefWork {
            thread_id: thread,
            ..Default::default()
        }))
        .await
    else {
        return Err("missing history".into());
    };
    assert_eq!(page.requests.len(), 1);
    assert_eq!(page.work.len(), 1);
    assert_eq!(page.work[0].link.as_ref().map(|l| &l.action_id), Some(&action.action_id));
    assert!(page.work[0].attempt.is_none());
    w.engine.stop_agents().await;
    w.registry.shutdown().await;
    Ok(())
}
