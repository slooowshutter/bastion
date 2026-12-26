//! Recommend before approval. At dispatch, check only the route that was approved.
use bastion_agent::decode::AgentKind;
use bastion_core::{EngineError, limits::PLANS_LIST_MAX};
use bastion_protocol::pb;

use super::{run, run_step::lane_agent};
use crate::engine::{Engine, now_ms};

pub(super) fn matches_lane(lane: &pb::PlanLane, chat: &pb::Chat) -> bool {
    lane_agent(lane) == chat.agent && lane.model == chat.model && lane.effort == chat.effort
}

fn validate_model(lane: &pb::PlanLane, list: &pb::ModelList) -> Option<String> {
    if !lane.model.is_empty() && !list.models.iter().any(|m| m.id == lane.model) {
        return Some("The selected model could not be verified. Review the route.".into());
    }
    if !lane.effort.is_empty() && !list.efforts.contains(&lane.effort) {
        return Some("The selected effort could not be verified. Review the route.".into());
    }
    None
}

fn selected_account(engine: &Engine, lane: &pb::PlanLane) -> Result<(String, bool), EngineError> {
    let (agent, project, samples) = engine.store(|s| Ok((s.agent(lane_agent(lane))?, s.project(&lane.project_id)?, s.latest_limits()?)))?;
    let agent = agent.ok_or_else(|| EngineError::not_found("The agent is unavailable."))?;
    let project = project.ok_or_else(|| EngineError::not_found("The project is unavailable."))?;
    let kind = AgentKind::from_pb(agent.kind()).ok_or_else(|| EngineError::invalid("Unknown agent kind."))?;
    if let Some(provider) = &agent.model_provider {
        let default = crate::chats::provider_model(&agent, "");
        if lane.model.is_empty() && default.is_some() {
            return Err(EngineError::invalid("Review the provider's default model in a revised proposal."));
        }
        if kind == AgentKind::Acp {
            return Ok(("a".into(), default.as_deref() == Some(&lane.model)));
        }
        return Ok((format!("provider:{}", provider.provider), false));
    }
    if kind == AgentKind::Acp {
        return Ok(("a".into(), false));
    }
    let now = now_ms();
    let account = run::route_account(engine, lane, &project.organization_id, kind, &samples, now)?;
    if kind.spec().limits && !crate::chats::accounts::qualifies(&crate::chats::accounts::kind_samples(samples, kind.name(), &account, now))
    {
        return Err(crate::engine::failed(
            pb::ErrorCode::LimitExceeded,
            "The selected account has reached a usage limit.",
        ));
    }
    Ok((account, false))
}

pub(crate) async fn unavailable(engine: &Engine, lane: &pb::PlanLane) -> Option<String> {
    let agent_id = lane_agent(lane).to_string();
    let (account, acp_default) = match selected_account(engine, lane) {
        Ok(account) => account,
        Err(error) if error.code == pb::ErrorCode::LimitExceeded => return Some(error.message),
        Err(error) => {
            tracing::warn!(code=?error.code, "Chief could not verify the routing account");
            return Some("Cannot verify the selected agent and account.".into());
        }
    };
    let check = pb::CheckAgent {
        agent_id: agent_id.clone(),
        account: account.clone(),
    };
    match engine.check_agent(check).await {
        Ok(status) if status.found && status.login() != pb::AgentLogin::LoggedOut => {}
        Ok(_) => return Some("The selected agent is unavailable or signed out.".into()),
        Err(error) => {
            tracing::warn!(code=?error.code, "Chief could not verify the selected agent");
            return Some("Cannot verify the selected agent.".into());
        }
    }
    if (lane.model.is_empty() || acp_default) && lane.effort.is_empty() {
        return None;
    }
    let available = if lane.chat_id.is_empty() {
        engine.entry_models(&agent_id, &account, &lane.model).await
    } else {
        engine
            .list_models(pb::ListModels {
                agent_id,
                chat_id: lane.chat_id.clone(),
            })
            .await
    };
    match available {
        Ok(list) => validate_model(lane, &list),
        Err(error) => {
            tracing::warn!(code=?error.code, "Chief could not verify the selected model");
            Some("The model list is unavailable. Review the selected model and effort.".into())
        }
    }
}

#[derive(Default)]
struct Record {
    finished: usize,
    failed: usize,
    elapsed: u64,
    timed: bool,
    measured: Option<u64>,
}

#[derive(Clone, PartialEq, Eq, Hash)]
struct Route {
    agent: String,
    model: String,
    effort: String,
}

impl Route {
    fn of(lane: &pb::PlanLane) -> Self {
        Self {
            agent: lane_agent(lane).to_owned(),
            model: lane.model.clone(),
            effort: lane.effort.clone(),
        }
    }

    // Provider chats materialize their first model on creation. Show and bind
    // that concrete value before the owner approves the lane.
    fn pin_default(&mut self, agents: &[pb::Agent]) {
        if let Some(agent) = agents.iter().find(|a| a.agent_id == self.agent)
            && let Some(model) = crate::chats::provider_model(agent, &self.model)
        {
            self.model = model;
        }
    }

    fn set(&self, lane: &mut pb::PlanLane) {
        lane.agent.clone_from(&self.agent);
        lane.model.clone_from(&self.model);
        lane.effort.clone_from(&self.effort);
    }
}

struct Sample {
    route: Route,
    kind: String,
    size: String,
    high_risk: bool,
    elapsed: Option<u64>,
    tokens: Option<u64>,
    clean: bool,
}

// A task is measured once, even if several requests link to it. An original
// attempt that needed a second worker turn cannot be counted as a clean win.
fn samples(store: &bastion_store::Store) -> bastion_store::Result<Vec<Sample>> {
    let mut rows = Vec::new();
    for plan in store.plans(PLANS_LIST_MAX)?.into_iter().filter(|p| p.requires_worker_reports) {
        for lane in &plan.lanes {
            let reworked = lane
                .steps
                .iter()
                .any(|step| step.rounds != 0 || step.state() == pb::PlanStepState::Failed);
            for task in &lane.tasks {
                let Some(attempt) = task.attempt.as_ref() else { continue };
                if attempt.agent.is_empty() || attempt.ended_ms == 0 || attempt.outcome() == pb::WorkerOutcome::Unspecified {
                    continue;
                }
                let (input, output) = store.chief_turn_usage(&lane.workspace_id, &lane.chat_id, &attempt.turn_id)?;
                rows.push(Sample {
                    route: Route {
                        agent: attempt.agent.clone(),
                        model: attempt.model.clone(),
                        effort: attempt.effort.clone(),
                    },
                    kind: task.kind.clone(),
                    size: task.size.clone(),
                    high_risk: task.high_risk,
                    elapsed: attempt
                        .ended_ms
                        .checked_sub(attempt.started_ms)
                        .filter(|&v| v > 0 && attempt.started_ms > 0),
                    tokens: input.and_then(|v| v.checked_add(output?)),
                    clean: task.state() == pb::PlanTaskState::Done
                        && attempt.outcome() == pb::WorkerOutcome::Completed
                        && !attempt.report_only
                        && !reworked
                        && !store.chief_task_retried(&plan.plan_id, &task.task_id)?,
                });
            }
        }
    }
    Ok(rows)
}

fn comparable(lane: &pb::PlanLane, sample: &Sample) -> bool {
    lane.tasks
        .iter()
        .any(|t| t.kind == sample.kind && t.size == sample.size && t.high_risk == sample.high_risk)
}

fn observed(task: &pb::PlanTask, route: &Route, history: &[Sample]) -> Record {
    let mut record = Record {
        timed: true,
        measured: Some(0),
        ..Default::default()
    };
    for sample in history
        .iter()
        .filter(|s| &s.route == route && s.kind == task.kind && s.size == task.size && s.high_risk == task.high_risk)
    {
        if sample.clean {
            record.finished += 1;
            record.timed &= sample.elapsed.is_some();
            record.elapsed = record.elapsed.saturating_add(sample.elapsed.unwrap_or_default());
            record.measured = record.measured.and_then(|v| v.checked_add(sample.tokens?));
        } else {
            record.failed += 1;
        }
    }
    record
}

fn stronger(candidate: &Record, current: &Record) -> bool {
    let (Some(proposed), Some(existing)) = (candidate.measured, current.measured) else {
        return false;
    };
    // One observation of either route cannot establish a trend.
    current.finished > 1
        && candidate.finished >= current.finished
        && candidate.failed <= current.failed
        && candidate.timed
        && current.timed
        && u128::from(proposed) * (current.finished as u128) <= u128::from(existing) * (candidate.finished as u128)
        && u128::from(candidate.elapsed) * (current.finished as u128) < u128::from(current.elapsed) * (candidate.finished as u128)
}

pub(super) async fn recommend(engine: &Engine, plan: &mut pb::Plan) -> Result<(), EngineError> {
    if !plan.requires_worker_reports {
        return Ok(());
    }
    let (agents, history) = engine
        .store_blocking(|engine| engine.store(|s| Ok((s.agents()?, samples(s)?))))
        .await?;
    for lane in plan.lanes.iter_mut().filter(|l| l.state() == pb::PlanLaneState::Waiting) {
        if !lane.agent.is_empty() || !lane.model.is_empty() || !lane.effort.is_empty() {
            let mut selected = Route::of(lane);
            selected.pin_default(&agents);
            selected.set(lane);
            lane.route_reason = unavailable(engine, lane)
                .await
                .unwrap_or_else(|| "Selected in the proposal. No automatic substitution.".into());
            continue;
        }
        let mut default = Route::of(lane);
        default.pin_default(&agents);
        let mut choices = vec![default.clone()];
        for agent in &agents {
            if agent.agent_id != default.agent {
                choices.push(Route {
                    agent: agent.agent_id.clone(),
                    model: String::new(),
                    effort: String::new(),
                });
            }
        }
        for sample in history.iter().filter(|s| s.clean && comparable(lane, s)) {
            if !choices.contains(&sample.route) && agents.iter().any(|a| a.agent_id == sample.route.agent) {
                choices.push(sample.route.clone());
            }
        }
        let mut best = None;
        for mut route in choices {
            route.pin_default(&agents);
            // A fast UI task cannot outweigh missing or poor evidence
            // for a higher-risk task that would run on the same route.
            if let Some(prior) = &best
                && !lane
                    .tasks
                    .iter()
                    .filter(|t| t.state() != pb::PlanTaskState::Dropped)
                    .all(|task| stronger(&observed(task, &route, &history), &observed(task, prior, &history)))
            {
                continue;
            }
            let mut candidate = lane.clone();
            route.set(&mut candidate);
            if run::week_full(engine, &candidate, now_ms())?.is_some() || unavailable(engine, &candidate).await.is_some() {
                continue;
            }
            route.set(lane);
            lane.route_reason = if best.is_some() {
                "Faster on similar tasks with no more measured tokens per task or failed attempts.".into()
            } else if route == default {
                "Eligible default. Recent work does not establish a better choice.".into()
            } else {
                "An available alternative to the default. Capacity is checked again at launch.".into()
            };
            best = Some(route);
        }
        if best.is_none() {
            default.set(lane);
            lane.route_reason = "No eligible alternative was verified. Check availability before starting.".into();
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn e4806_a_single_review_correction_excludes_a_clean_sample() -> bastion_store::Result<()> {
        use bastion_protocol::ids::new_id;
        let store = bastion_store::Store::open_in_memory(1)?;
        let mut plan = pb::Plan {
            plan_id: new_id(),
            thread_id: new_id(),
            requires_worker_reports: true,
            lanes: vec![pb::PlanLane {
                lane_id: new_id(),
                workspace_id: new_id(),
                chat_id: new_id(),
                tasks: vec![pb::PlanTask {
                    task_id: new_id(),
                    state: pb::PlanTaskState::Done as i32,
                    attempt: Some(pb::WorkerAttempt {
                        agent: "claude".into(),
                        turn_id: new_id(),
                        prompt_id: new_id(),
                        started_ms: 10,
                        ended_ms: 20,
                        outcome: pb::WorkerOutcome::Completed as i32,
                        ..Default::default()
                    }),
                    ..Default::default()
                }],
                steps: vec![pb::PlanStep {
                    kind: pb::PlanStepKind::Review as i32,
                    state: pb::PlanStepState::Done as i32,
                    ..Default::default()
                }],
                ..Default::default()
            }],
            ..Default::default()
        };
        store.put_plan(&plan)?;
        assert!(samples(&store)?[0].clean);
        plan.lanes[0].steps[0].rounds = 1;
        store.put_plan(&plan)?;
        assert!(!samples(&store)?[0].clean);
        Ok(())
    }

    #[test]
    fn e4806_provider_defaults_are_pinned_to_the_reviewed_route() {
        let mut agent = pb::Agent {
            agent_id: "custom".into(),
            kind: pb::AgentKind::Codex as i32,
            model_provider: Some(pb::ModelProvider {
                provider: "local".into(),
                models: vec!["first".into(), "next".into()],
            }),
            ..Default::default()
        };
        let mut lane = pb::PlanLane {
            agent: agent.agent_id.clone(),
            ..Default::default()
        };
        let mut route = Route::of(&lane);
        route.pin_default(std::slice::from_ref(&agent));
        route.set(&mut lane);
        assert_eq!(lane.model, "first");
        if let Some(provider) = agent.model_provider.as_mut() {
            provider.models.reverse();
        }
        route.pin_default(&[agent]);
        assert_eq!(route.model, "first");
        let mut chat = pb::Chat {
            agent: lane.agent.clone(),
            model: lane.model.clone(),
            ..Default::default()
        };
        assert!(matches_lane(&lane, &chat));
        chat.effort = "high".into();
        assert!(!matches_lane(&lane, &chat));
        chat.effort.clear();
        chat.model = "next".into();
        assert!(!matches_lane(&lane, &chat));
    }

    #[test]
    fn e4806_missing_history_or_extra_rework_does_not_displace_a_route() {
        let baseline = Record {
            finished: 3,
            elapsed: 100,
            timed: true,
            measured: Some(120),
            ..Default::default()
        };
        let mut faster = Record {
            finished: 3,
            elapsed: 50,
            timed: true,
            measured: Some(120),
            ..Default::default()
        };
        assert!(stronger(&faster, &baseline));
        assert!(!stronger(&faster, &Record::default()));
        let one = Record {
            finished: 1,
            elapsed: 100,
            timed: true,
            measured: Some(120),
            ..Default::default()
        };
        assert!(!stronger(&faster, &one));
        faster.measured = Some(121);
        assert!(!stronger(&faster, &baseline));
        faster.measured = None;
        assert!(!stronger(&faster, &baseline));
        faster.measured = Some(119);
        faster.failed = 1;
        assert!(!stronger(&faster, &baseline));
        faster.failed = 0;
        faster.timed = false;
        assert!(!stronger(&faster, &baseline));
    }

    #[test]
    fn e4806_fast_low_risk_tasks_cannot_hide_an_unmeasured_high_risk_task() {
        let route = Route::of(&pb::PlanLane::default());
        let history = [Sample {
            route: route.clone(),
            kind: "test".into(),
            size: "S".into(),
            high_risk: false,
            tokens: Some(20),
            elapsed: Some(25),
            clean: true,
        }];
        let mut task = pb::PlanTask {
            kind: "test".into(),
            size: "S".into(),
            ..Default::default()
        };
        assert_eq!(observed(&task, &route, &history).finished, 1);
        task.high_risk = true;
        assert_eq!(observed(&task, &route, &history).finished, 0);
    }

    #[test]
    fn e4806_a_named_model_or_effort_must_still_exist() {
        let mut lane = pb::PlanLane {
            model: "chosen".into(),
            effort: "deep".into(),
            ..Default::default()
        };
        let mut list = pb::ModelList::default();
        assert!(validate_model(&lane, &list).is_some());
        list.models.push(pb::ModelChoice {
            id: lane.model.clone(),
            ..Default::default()
        });
        assert!(validate_model(&lane, &list).is_some());
        list.efforts.push(lane.effort.clone());
        assert_eq!(validate_model(&lane, &list), None);
        lane.model = "removed".into();
        assert!(validate_model(&lane, &list).is_some());
    }
}
