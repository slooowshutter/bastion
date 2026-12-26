//! Match worker claims to the host's journal. A normal exit alone cannot complete an assignment.
use std::sync::Arc;

use base64::{Engine as _, engine::general_purpose::STANDARD};
use bastion_agent::hub::CallOutcome;
use bastion_agent::tools::{HubTool, HubToolKind};
use bastion_core::EngineError;
use bastion_core::limits::{CHIEF_TEXT_MAX_BYTES, CHIEF_WAKE_ANSWER_BYTES, PLAN_RECHECK};
use bastion_protocol::pb::{self, WorkerAttempt, WorkerOutcome as Outcome, WorkerReport, agent_event::Body};
use bastion_term::registry::Caller;
use prost::Message;
use serde_json::{Value, json};
use tokio::sync::broadcast::error::RecvError;

use super::{
    AUTHOR_BASTION, AUTHOR_CHIEF, ChiefEvent, answered, argument, level_of, refused, run,
    run_step::{Turn, report_prompt_id},
};
use crate::chats::hub_calls::CallGuard;
use crate::engine::{Engine, failed, now_ms};
use crate::logs::redact::hide;

const STALE: &str = "This assignment no longer belongs to the active worker turn.";
const CONFLICT: &str = "A different report was already accepted for this assignment.";
pub(super) const RESOLUTION: &str = "\n\nOwner's resolution of the previous attempt:\n";

pub(super) fn brief(text: &mut String, prompt_id: &str) {
    text.push_str("\n\nBefore ending this turn call report_to_chief exactly once. Use assignment ");
    text.push_str(prompt_id);
    text.push_str(". Report completed, blocked, partial or failed, with a short summary, checks, remaining work and any question. Do not claim completion if blocked.");
}

pub(super) fn reminder(prompt_id: &str) -> String {
    let mut text = "Report only on the work from your previous turn. Do not repeat the task, use other tools, edit files, commit or publish. If unsure, report partial.".to_string();
    brief(&mut text, prompt_id);
    text
}

pub(super) fn request_missing(attempt: &mut WorkerAttempt, now: u64) {
    attempt.started_ms = now;
    attempt.original_prompt_id = std::mem::take(&mut attempt.prompt_id);
    attempt.prompt_id = report_prompt_id(&attempt.original_prompt_id);
    attempt.turn_id.clear();
    attempt.report_only = true;
    attempt.diagnostic = "Waiting for the missing worker report.".into();
}

pub(super) fn finish(attempt: &mut WorkerAttempt, now: u64) -> Outcome {
    let (outcome, diagnostic) = match &attempt.report {
        None => (
            Outcome::Unconfirmed,
            "Worker finished without a report. Review the work before resuming.".to_string(),
        ),
        Some(report) => {
            let why = [&report.question, &report.remaining, &report.summary]
                .into_iter()
                .find(|s| !s.is_empty())
                .map(String::as_str)
                .unwrap_or_default();
            match report.outcome() {
                Outcome::Completed => (Outcome::Completed, String::new()),
                Outcome::Blocked => (Outcome::Blocked, format!("Blocked. {why}")),
                Outcome::Partial => (Outcome::Partial, format!("Partial. {why}")),
                _ => (Outcome::Failed, format!("Worker failed. {why}")),
            }
        }
    };
    attempt.outcome = outcome as i32;
    attempt.ended_ms = now;
    attempt.diagnostic = bastion_core::text::head(&diagnostic, CHIEF_WAKE_ANSWER_BYTES).to_owned();
    outcome
}

pub(super) fn worker(chat: &pb::Chat, workspace: &pb::Workspace) -> WorkerAttempt {
    WorkerAttempt {
        workspace_created_ms: workspace.created_ms,
        agent: chat.agent.clone(),
        model: chat.model.clone(),
        effort: chat.effort.clone(),
        ..Default::default()
    }
}

pub(super) fn matches_route(attempt: &WorkerAttempt, chat: &pb::Chat) -> bool {
    attempt.agent == chat.agent && attempt.model == chat.model && attempt.effort == chat.effort
}

pub(super) fn still_owned(workspace: &pb::Workspace, plan: &pb::Plan, attempt: &WorkerAttempt) -> bool {
    workspace.created_ms == attempt.workspace_created_ms
        && workspace.state() == pb::WorkspaceState::Ready
        && level_of(workspace) == pb::WorkspaceLevel::ChiefSteers
        && workspace.chief_thread_id == plan.thread_id
        && workspace.moved_ms == 0
        && workspace.move_id.is_empty()
        && workspace.moved_to_host_id.is_empty()
        && workspace.archived_ms == 0
}

/// Consult the start by its indexed sequence and the completion by turn ID.
/// A later successful turn cannot provide evidence for an earlier one.
pub(super) async fn observe(
    engine: &Engine,
    chat: &pb::Chat,
    attempt: &WorkerAttempt,
    author: &str,
) -> Result<(Turn, String), EngineError> {
    let id = &chat.chat_id;
    let (prompt, indexed) = engine.store(|s| {
        let turn = if attempt.turn_id.is_empty() {
            s.newest_chat_turn(id)?.map(|row| (row, None))
        } else {
            s.unique_chat_turn(id, &attempt.turn_id)?
        };
        Ok((s.chat_prompt(id, &attempt.prompt_id)?, turn))
    })?;
    let Some(prompt) = prompt else {
        return Ok((
            if attempt.turn_id.is_empty() {
                Turn::Unsent
            } else {
                Turn::Cut(attempt.turn_id.clone())
            },
            String::new(),
        ));
    };
    let cut = || (Turn::Cut(attempt.turn_id.clone()), String::new());
    if prompt.author != author {
        return Ok(cut());
    }
    match prompt.state {
        pb::PromptState::Accepted if attempt.turn_id.is_empty() => return Ok((Turn::Queued, String::new())),
        pb::PromptState::Delivered => {}
        _ => return Ok(cut()),
    }
    let Some((assigned, next)) = indexed else {
        return Ok(cut());
    };
    // A queued owner follow-up can start before reconciliation. In that
    // case verify the earlier report inside its own turn, never ask the
    // new turn for a missing report from the previous one.
    if next.is_some() && attempt.report.is_none() {
        return Ok(cut());
    }
    let read = |before_seq| pb::ReadEvents {
        chat_id: id.clone(),
        before_seq,
    };
    let start = engine.read_events(read(assigned.first_seq + 1)).await?;
    if !start.events.iter().any(|e| {
        e.seq == assigned.first_seq
            && e.turn_id == assigned.turn_id
            && matches!(&e.body, Some(Body::TurnStarted(started)) if started.prompt_id == attempt.prompt_id)
    }) {
        return Ok(cut());
    }
    // The next call and every lifecycle event recheck the binding. Do not
    // replay an entire active turn just to offer an agent its tool list.
    if next.is_none()
        && matches!(
            chat.state(),
            pb::SessionState::Running | pb::SessionState::RequiresAction | pb::SessionState::Compacting
        )
    {
        return Ok((Turn::Running, assigned.turn_id));
    }
    let mut before = next.unwrap_or_else(|| chat.last_seq.saturating_add(1));
    while before > assigned.first_seq {
        let page = engine.read_events(read(before)).await?;
        for event in page.events.iter().rev() {
            if event.seq < assigned.first_seq {
                break;
            }
            if let Some(Body::TurnCompleted(done)) = &event.body
                && event.turn_id == assigned.turn_id
            {
                let turn = match done.status() {
                    pb::TurnStatus::Completed if !done.limit => Turn::Ended,
                    pb::TurnStatus::Interrupted | pb::TurnStatus::Unspecified => Turn::Cut(assigned.turn_id.clone()),
                    _ if done.limit && next.is_none() && chat.state() == pb::SessionState::LimitWait => Turn::Running,
                    _ if done.error_category == "process_exit" => Turn::Cut(assigned.turn_id.clone()),
                    _ => Turn::Failed("The assigned worker turn did not complete successfully.".into()),
                };
                return Ok((turn, assigned.turn_id));
            }
        }
        if page.first_seq >= before {
            return Ok(cut());
        }
        before = page.first_seq;
    }
    if next.is_some() {
        return Ok(cut());
    }
    Ok((Turn::Running, assigned.turn_id))
}

fn tool() -> HubTool {
    HubTool {
        hub_name: "report_to_chief".into(),
        description: "Give the outcome of the current assignment once, at the end of the turn. Keep evidence concise. Never include private paths, commands, output or credentials.".into(),
        input_schema: json!({
            "type": "object", "additionalProperties": false,
            "properties": {
                "assignment": {"type": "string", "description": "The assignment ID in the current brief."},
                "outcome": {"type":"string", "enum":["completed","blocked","partial","failed"]},
                "summary": {"type":"string"},
                "checks":{"type":"string"},
                "remaining":{"type":"string"},
                "question":{"type":"string"},
                "evidence":{"type":"string"}
            }, "required":["assignment","outcome","summary"]
        }),
        kind: HubToolKind::WorkerReport, offered:true, why:String::new(), asks:false, read_only:false,
    }
}

// Reports travel to other devices. Keep relative repository references and
// public links, but refuse local paths even inside Markdown or key=value.
pub(super) fn local_reference(text: &str) -> bool {
    let lower = text.to_ascii_lowercase();
    lower.contains("file:/")
        || lower
            .replace("https://", "")
            .replace("http://", "")
            .split(|c: char| c.is_whitespace() || "`'\"([<{:,;=".contains(c))
            .any(|s| s.starts_with('/') && s.len() > 1 || s.starts_with("~/") || s.starts_with('\\'))
}

fn parse(arguments: &Value) -> Result<(&str, WorkerReport), String> {
    let assignment = argument(arguments, "assignment")?;
    if arguments.as_object().is_none_or(|object| {
        object.iter().any(|(k, v)| {
            !v.is_string()
                || !matches!(
                    k.as_str(),
                    "assignment" | "outcome" | "summary" | "checks" | "remaining" | "question" | "evidence"
                )
        })
    }) {
        return Err("Use only the listed text fields.".into());
    }
    let outcome = match argument(arguments, "outcome")? {
        "completed" => Outcome::Completed,
        "blocked" => Outcome::Blocked,
        "partial" => Outcome::Partial,
        "failed" => Outcome::Failed,
        _ => return Err("Unknown worker outcome.".into()),
    };
    let field = |name: &str| hide(arguments.get(name).and_then(Value::as_str).unwrap_or_default().trim());
    let report = WorkerReport {
        outcome: outcome as i32,
        summary: hide(argument(arguments, "summary")?.trim()),
        checks: field("checks"),
        remaining: field("remaining"),
        question: field("question"),
        evidence: field("evidence"),
    };
    if report.summary.is_empty() || report.encoded_len() > CHIEF_WAKE_ANSWER_BYTES {
        return Err(format!(
            "Give a summary and keep the report within {CHIEF_WAKE_ANSWER_BYTES} bytes."
        ));
    }
    if [
        &report.summary,
        &report.checks,
        &report.remaining,
        &report.question,
        &report.evidence,
    ]
    .iter()
    .any(|field| local_reference(field))
    {
        return Err("Use repository-relative references. Omit private paths and file URLs.".into());
    }
    if outcome == Outcome::Completed && (!report.remaining.is_empty() || !report.question.is_empty()) {
        return Err("Use blocked or partial when work or questions remain.".into());
    }
    Ok((assignment, report))
}

fn accept(attempt: &mut WorkerAttempt, prompt: &str, turn: &str, report: WorkerReport) -> Result<bool, &'static str> {
    if attempt.prompt_id != prompt
        || turn.is_empty()
        || (!attempt.turn_id.is_empty() && attempt.turn_id != turn)
        || attempt.ended_ms != 0
        || attempt.outcome != 0
    {
        return Err(STALE);
    }
    match &attempt.report {
        Some(existing) if existing == &report => Ok(false),
        Some(_) => Err(CONFLICT),
        None => {
            attempt.turn_id = turn.to_string();
            attempt.has_resolution = false;
            attempt.report = Some(report);
            Ok(true)
        }
    }
}

enum Assignment {
    Plan { plan_id: String, lane_id: String, task_id: String },
    Direct { action_id: String },
}

fn plan_assignment(engine: &Engine, chat: &pb::Chat, workspace: &pb::Workspace) -> Option<(Assignment, WorkerAttempt)> {
    let mut found = None;
    engine.registry().publish(|snapshot| {
        for plan in snapshot
            .plans
            .iter()
            .filter(|p| p.requires_worker_reports && p.state() == pb::PlanState::Running)
        {
            for lane in plan
                .lanes
                .iter()
                .filter(|l| l.state() == pb::PlanLaneState::Running && l.chat_id == chat.chat_id && l.workspace_id == chat.workspace_id)
            {
                for task in lane.tasks.iter().filter(|t| t.state() == pb::PlanTaskState::Running) {
                    if let Some(attempt) = &task.attempt
                        && still_owned(workspace, plan, attempt)
                        && attempt.ended_ms == 0
                    {
                        let assignment = Assignment::Plan {
                            plan_id: plan.plan_id.clone(),
                            lane_id: lane.lane_id.clone(),
                            task_id: task.task_id.clone(),
                        };
                        found = Some((assignment, attempt.clone()));
                        return None;
                    }
                }
            }
        }
        None
    });
    found
}

fn candidates(engine: &Engine, chat: &pb::Chat) -> Result<Vec<(Assignment, WorkerAttempt, &'static str)>, EngineError> {
    let mut candidates = Vec::new();
    let workspace = engine.workspace(&chat.workspace_id)?;
    if let Some((assignment, attempt)) = plan_assignment(engine, chat, &workspace) {
        candidates.push((assignment, attempt, AUTHOR_BASTION));
    }
    for entry in pending(engine)?.into_iter().filter(|e| e.chat_id == chat.chat_id) {
        let Some(attempt) = direct_attempt(engine, &entry.action_id)? else {
            continue;
        };
        if !entry.valid(&workspace, &attempt) || attempt.ended_ms != 0 {
            continue;
        }
        let author = entry.author(&attempt);
        candidates.push((
            Assignment::Direct {
                action_id: entry.action_id,
            },
            attempt,
            author,
        ));
    }
    Ok(candidates)
}

/// A process caches its MCP tool list at launch. Switch roles only at the
/// boundary before delivery. The role itself never authorizes a report.
pub(crate) fn queued(engine: &Engine, chat: &pb::Chat, prompt_id: &str, author: &str) -> Result<bool, EngineError> {
    // An edited draft has the owner's author. Check its marker before
    // loading any active workers for an ordinary owner prompt.
    let direct = author != AUTHOR_BASTION;
    if direct && direct_attempt(engine, prompt_id)?.is_none() {
        return Ok(false);
    }
    for (_, attempt, expected) in candidates(engine, chat)? {
        if attempt.prompt_id == prompt_id {
            if author != expected || !matches_route(&attempt, chat) {
                return Err(failed(pb::ErrorCode::FailedPrecondition, STALE));
            }
            return Ok(true);
        }
    }
    // A revoked direct assignment can leave the pending index before the
    // preceding turn ends. It must not be delivered as an ordinary prompt.
    let stale = if direct {
        engine
            .store(|s| s.chief_action(prompt_id))?
            .is_some_and(|a| a.chat_id == chat.chat_id)
    } else {
        direct_reminder(engine, &chat.chat_id, prompt_id)?
    };
    if stale {
        return Err(failed(pb::ErrorCode::FailedPrecondition, STALE));
    }
    Ok(false)
}

/// A process can list its tools during startup before it receives the queued
/// prompt. It can only submit after that exact prompt has started a turn.
async fn active(engine: &Engine, chat: &pb::Chat, starting: Option<&str>) -> Result<Option<(Assignment, String, String)>, EngineError> {
    if super::run::is_reviewer(engine, &chat.chat_id) || engine.is_thread(chat) {
        return Ok(None);
    }
    for (assignment, attempt, author) in candidates(engine, chat)? {
        let (state, turn) = observe(engine, chat, &attempt, author).await?;
        if state == Turn::Queued && starting == Some(&attempt.prompt_id) && matches_route(&attempt, chat)
            || state == Turn::Running && matches!(chat.state(), pb::SessionState::Running | pb::SessionState::RequiresAction)
        {
            return Ok(Some((assignment, attempt.prompt_id, turn)));
        }
    }
    Ok(None)
}

pub(crate) async fn offered(engine: &Engine, chat: &pb::Chat, starting: Option<&str>) -> Option<HubTool> {
    match active(engine, chat, starting).await {
        Ok(Some(_)) => Some(tool()),
        Ok(None) => None,
        Err(error) => {
            tracing::warn!(code=?error.code,"Cannot verify the worker assignment");
            None
        }
    }
}

pub(crate) async fn submit(engine: &Engine, chat: &pb::Chat, arguments: Value, guard: &CallGuard, caller: &Caller) -> Option<CallOutcome> {
    let (prompt, report) = match parse(&arguments) {
        Ok(fields) => fields,
        Err(why) => return refused(why),
    };
    let result = store_report(engine, chat, prompt, report, guard, caller).await;
    if guard.is_ended() {
        return None;
    }
    match result {
        Ok(Ok(())) => answered("Report recorded. End your turn without further edits."),
        Ok(Err(why)) => refused(why),
        Err(error) => {
            tracing::error!(code=?error.code,"Worker report could not be verified or stored");
            refused("Bastion could not keep this report.")
        }
    }
}

async fn store_report(
    engine: &Engine,
    chat: &pb::Chat,
    prompt: &str,
    report: WorkerReport,
    guard: &CallGuard,
    caller: &Caller,
) -> Result<Result<(), &'static str>, EngineError> {
    let _changes = engine.plan_changes().await;
    let _level = engine.inner.chief.act.level_line().await;
    let Some(live) = run::chat_now(engine, &chat.chat_id) else {
        return Ok(Err(STALE));
    };
    let Some((assignment, active_prompt, turn)) = active(engine, &live, None).await? else {
        return Ok(Err(STALE));
    };
    if prompt != active_prompt
        || !engine.chief_answers(caller, &chat.chat_id).await
        || guard.is_ended()
        || engine
            .store(|s| s.newest_chat_turn(&chat.chat_id))?
            .is_none_or(|r| r.turn_id != turn)
    {
        return Ok(Err(STALE));
    }
    match assignment {
        Assignment::Plan { plan_id, lane_id, task_id } => {
            let Some(mut plan) = engine.store(|s| s.plan(&plan_id))? else {
                return Ok(Err(STALE));
            };
            if !plan.requires_worker_reports || plan.state() != pb::PlanState::Running {
                return Ok(Err(STALE));
            }
            let Some(attempt) = plan
                .lanes
                .iter_mut()
                .find(|l| {
                    l.lane_id == lane_id
                        && l.chat_id == chat.chat_id
                        && l.workspace_id == chat.workspace_id
                        && l.state() == pb::PlanLaneState::Running
                })
                .and_then(|l| {
                    l.tasks
                        .iter_mut()
                        .find(|t| t.task_id == task_id && t.state() == pb::PlanTaskState::Running)
                })
                .and_then(|t| t.attempt.as_mut())
            else {
                return Ok(Err(STALE));
            };
            match accept(attempt, prompt, &turn, report) {
                Ok(true) if !guard.is_ended() => {
                    engine.publish_plan(&plan)?;
                    engine.chief_event(ChiefEvent::PlanChanged { plan_id });
                }
                Ok(_) => {}
                Err(why) => return Ok(Err(why)),
            }
        }
        Assignment::Direct { action_id } => {
            let Some(mut attempt) = direct_attempt(engine, &action_id)? else {
                return Ok(Err(STALE));
            };
            match accept(&mut attempt, prompt, &turn, report) {
                Ok(true) if !guard.is_ended() => save_attempt(engine, &action_id, &attempt)?,
                Ok(_) => {}
                Err(why) => return Ok(Err(why)),
            }
        }
    }
    Ok(Ok(()))
}

// A direct action has separate delivery and execution outcomes. The index
// contains only unsettled deliveries so restart never scans historical chats.
const INDEX: &str = "chief.active-assignments";

/// Direct reminders are authored by the engine, but are independent of a
/// plan lane which may happen to use this same chat.
pub(super) fn direct_reminder(engine: &Engine, chat: &str, prompt: &str) -> Result<bool, EngineError> {
    engine.store(|store| {
        let Some(id) = store.engine_value(&format!("chief.reminder.{prompt}"))? else {
            return Ok(false);
        };
        Ok(report_prompt_id(&id) == prompt && store.chief_action(&id)?.is_some_and(|a| a.chat_id == chat))
    })
}

#[derive(serde::Serialize, serde::Deserialize)]
struct Pending {
    action_id: String,
    chat_id: String,
    level: i32,
    thread: String,
    owner_edited: bool,
}

impl Pending {
    fn valid(&self, workspace: &pb::Workspace, attempt: &WorkerAttempt) -> bool {
        workspace.created_ms == attempt.workspace_created_ms
            && workspace.state() == pb::WorkspaceState::Ready
            && workspace.level == self.level
            && workspace.chief_thread_id == self.thread
            && workspace.archived_ms == 0
            && workspace.moved_ms == 0
            && workspace.move_id.is_empty()
            && workspace.moved_to_host_id.is_empty()
    }

    fn author(&self, attempt: &WorkerAttempt) -> &'static str {
        if attempt.report_only {
            AUTHOR_BASTION
        } else if self.owner_edited {
            ""
        } else {
            AUTHOR_CHIEF
        }
    }
}

fn pending(engine: &Engine) -> Result<Vec<Pending>, EngineError> {
    let Some(raw) = engine.store(|s| s.engine_value(INDEX))? else {
        return Ok(Vec::new());
    };
    serde_json::from_str(&raw).map_err(|_| EngineError::internal("Chief assignments", "invalid pending index"))
}

pub(super) fn running_direct(engine: &Engine) -> Result<Vec<(String, String)>, EngineError> {
    let mut active = Vec::new();
    for entry in pending(engine)? {
        if let Some(attempt) = direct_attempt(engine, &entry.action_id)?
            && attempt.ended_ms == 0
        {
            active.push((entry.chat_id, attempt.prompt_id));
        }
    }
    Ok(active)
}

fn save_pending(engine: &Engine, entries: &[Pending]) -> Result<(), EngineError> {
    let raw = serde_json::to_string(entries).map_err(|error| EngineError::internal("Chief assignments", error))?;
    engine.store(|s| s.set_engine_value(INDEX, &raw))
}

pub(crate) fn direct_attempt(engine: &Engine, action_id: &str) -> Result<Option<WorkerAttempt>, EngineError> {
    // A held or dropped draft has no execution attempt yet.
    Ok(read_attempt(engine, action_id, "chief.attempt")?.filter(|a| a.started_ms > 0))
}

pub(super) fn previous_direct(engine: &Engine, action_id: &str) -> Result<Vec<WorkerAttempt>, EngineError> {
    if !direct_attempt(engine, action_id)?.is_some_and(|a| a.report_only) {
        return Ok(Vec::new());
    }
    Ok(read_attempt(engine, action_id, "chief.original")?.into_iter().collect())
}

fn read_attempt(engine: &Engine, action_id: &str, prefix: &str) -> Result<Option<WorkerAttempt>, EngineError> {
    let Some(raw) = engine.store(|s| s.engine_value(&format!("{prefix}.{action_id}")))? else {
        return Ok(None);
    };
    let invalid = || EngineError::internal("Chief assignment", "invalid attempt");
    let bytes = STANDARD.decode(raw).map_err(|_| invalid())?;
    let attempt = WorkerAttempt::decode(bytes.as_slice()).map_err(|_| invalid())?;
    if attempt.prompt_id != action_id
        && !(attempt.report_only && attempt.original_prompt_id == action_id && attempt.prompt_id == report_prompt_id(action_id))
    {
        return Err(invalid());
    }
    Ok(Some(attempt))
}

// Deletion may win while a journal is being read. The key must still
// exist under the same store lock as any update or reminder creation.
fn update_attempt(
    engine: &Engine,
    action_id: &str,
    put: impl FnOnce(&bastion_store::Store, &str) -> bastion_store::Result<()>,
) -> Result<(), EngineError> {
    let key = format!("chief.attempt.{action_id}");
    engine.store(|store| {
        if store.engine_value(&key)?.is_none() {
            return Err(bastion_store::StoreError::NotFound("Chief assignment".into()));
        }
        put(store, &key)
    })
}

fn save_attempt(engine: &Engine, action_id: &str, attempt: &WorkerAttempt) -> Result<(), EngineError> {
    let raw = STANDARD.encode(attempt.encode_to_vec());
    update_attempt(engine, action_id, |store, key| store.set_engine_value(key, &raw))
}

/// Show the owner the same assignment that will be delivered if the draft is accepted.
pub(super) fn mark(action: &mut pb::ChiefAction, arguments: &Value) -> Result<Option<String>, String> {
    match arguments.get("requires_worker_report") {
        None | Some(Value::Bool(false)) => return Ok(None),
        Some(Value::Bool(true)) => {}
        _ => return Err("requires_worker_report must be a boolean.".into()),
    }
    brief(&mut action.text, &action.action_id);
    if action.text.len() > CHIEF_TEXT_MAX_BYTES {
        return Err("The assignment with its reporting instructions is too long.".into());
    }
    let attempt = WorkerAttempt {
        prompt_id: action.action_id.clone(),
        ..Default::default()
    };
    Ok(Some(STANDARD.encode(attempt.encode_to_vec())))
}

/// Held by the same lock as steering decisions and final report writes.
pub(super) fn dispatch(engine: &Engine, action: &pb::ChiefAction, author: &str) -> Result<(), EngineError> {
    let Some(mut attempt) = read_attempt(engine, &action.action_id, "chief.attempt")? else {
        return Ok(());
    };
    if attempt.ended_ms != 0 {
        return Err(failed(pb::ErrorCode::FailedPrecondition, STALE));
    }
    let chat = run::chat_now(engine, &action.chat_id).ok_or_else(|| EngineError::not_found("The assigned worker is missing."))?;
    let workspace = engine.workspace(&action.workspace_id)?;
    if chat.workspace_id != workspace.workspace_id || run::is_reviewer(engine, &chat.chat_id) {
        return Err(failed(pb::ErrorCode::FailedPrecondition, STALE));
    }
    let mut entries = pending(engine)?;
    if let Some(entry) = entries.iter().find(|entry| entry.action_id == action.action_id) {
        if entry.chat_id != action.chat_id || !entry.valid(&workspace, &attempt) || entry.author(&attempt) != author {
            return Err(failed(pb::ErrorCode::FailedPrecondition, STALE));
        }
        return Ok(());
    }
    if attempt.started_ms != 0 && attempt.workspace_created_ms != workspace.created_ms {
        return Err(failed(pb::ErrorCode::FailedPrecondition, STALE));
    }
    attempt = worker(&chat, &workspace);
    attempt.prompt_id.clone_from(&action.action_id);
    attempt.started_ms = now_ms();
    attempt.route_reason = if action.kind() == pb::ChiefActionKind::Send {
        "Existing worker"
    } else {
        "Chief assignment"
    }
    .into();
    save_attempt(engine, &action.action_id, &attempt)?;
    entries.push(Pending {
        action_id: action.action_id.clone(),
        chat_id: action.chat_id.clone(),
        level: workspace.level,
        thread: workspace.chief_thread_id,
        owner_edited: author.is_empty(),
    });
    save_pending(engine, &entries)
}

pub(crate) fn start(engine: &Engine) {
    let weak = Arc::downgrade(&engine.inner);
    let mut events = engine.chief_events();
    tokio::spawn(async move {
        loop {
            {
                let Some(inner) = weak.upgrade() else {
                    return;
                };
                let engine = Engine { inner };
                if engine.registry().is_shutting_down() || engine.chats_stopping() {
                    return;
                }
                if let Err(error) = reconcile(&engine).await {
                    tracing::warn!(code=?error.code,"Could not reconcile Chief assignments");
                }
            }
            loop {
                match tokio::time::timeout(PLAN_RECHECK, events.recv()).await {
                    Ok(Ok(ChiefEvent::TurnEnded { .. } | ChiefEvent::ActionEnded { .. } | ChiefEvent::WorkspaceChanged { .. }))
                    | Err(_)
                    | Ok(Err(RecvError::Lagged(_))) => break,
                    Ok(Ok(_)) => {}
                    Ok(Err(RecvError::Closed)) => return,
                }
            }
        }
    });
}

async fn reconcile(engine: &Engine) -> Result<(), EngineError> {
    for entry in pending(engine)? {
        let _level = engine.inner.chief.act.level_line().await;
        match reconcile_one(engine, &entry).await {
            Ok(true) => {
                let mut entries = pending(engine)?;
                entries.retain(|other| other.action_id != entry.action_id);
                save_pending(engine, &entries)?;
            }
            Ok(false) => {}
            Err(error) => tracing::warn!(code=?error.code,"Cannot confirm direct worker outcome"),
        }
    }
    Ok(())
}

/// Return true once this pending entry can be retired. A committed terminal
/// outcome remains inspectable even if we crash before removing its index entry.
async fn reconcile_one(engine: &Engine, entry: &Pending) -> Result<bool, EngineError> {
    let Some(action) = engine.store(|s| s.chief_action(&entry.action_id))? else {
        return Ok(true);
    };
    // Permanent deletion removes the attempt in the same transaction.
    // A dangling index entry carries no authority to recreate that data.
    let Some(workspace) = engine.store(|s| s.workspace(&action.workspace_id))? else {
        return Ok(true);
    };
    let Some(mut attempt) = direct_attempt(engine, &entry.action_id)? else {
        return Err(EngineError::internal("Chief assignment", "missing worker attempt"));
    };
    if attempt.ended_ms != 0 {
        return Ok(true);
    }
    if matches!(action.state(), pb::ChiefActionState::Held | pb::ChiefActionState::Draft) {
        return Ok(false);
    }
    let chat = run::chat_now(engine, &entry.chat_id);
    let owned = action.state() == pb::ChiefActionState::Done && action.chat_id == entry.chat_id && entry.valid(&workspace, &attempt);
    if let Some(chat) = chat.filter(|chat| owned && chat.workspace_id == action.workspace_id) {
        let (turn, id) = observe(engine, &chat, &attempt, entry.author(&attempt)).await?;
        if !id.is_empty() {
            attempt.turn_id = id;
        }
        match turn {
            Turn::Queued | Turn::Running => return Ok(false),
            Turn::Ended if attempt.report.is_some() || attempt.report_only => {
                finish(&mut attempt, now_ms());
            }
            Turn::Ended | Turn::Unsent
                if !entry.owner_edited
                    && entry.level == pb::WorkspaceLevel::ChiefSteers as i32
                    && entry.thread == action.thread_id
                    && chat.state() != pb::SessionState::LimitWait
                    && chat.queued == 0
                    && (turn == Turn::Ended || attempt.report_only)
                    && matches_route(&attempt, &chat) =>
            {
                if !attempt.report_only {
                    let mut original = attempt.clone();
                    original.ended_ms = now_ms();
                    original.outcome = Outcome::Unconfirmed as i32;
                    original.diagnostic = "Worker finished without a report.".into();
                    let encoded = STANDARD.encode(original.encode_to_vec());
                    request_missing(&mut attempt, original.ended_ms);
                    let reminder = STANDARD.encode(attempt.encode_to_vec());
                    update_attempt(engine, &entry.action_id, |store, key| {
                        store.set_engine_value(&format!("chief.original.{}", entry.action_id), &encoded)?;
                        store.set_engine_value(&format!("chief.reminder.{}", attempt.prompt_id), &entry.action_id)?;
                        store.set_engine_value(key, &reminder)
                    })?;
                }
                let send = pb::SendPrompt {
                    chat_id: chat.chat_id,
                    prompt_id: attempt.prompt_id.clone(),
                    steer: false,
                    blocks: vec![pb::PromptBlock {
                        block: Some(pb::prompt_block::Block::Text(reminder(&attempt.prompt_id))),
                    }],
                };
                engine.send_prompt_as(send, AUTHOR_BASTION).await?;
                return Ok(false);
            }
            Turn::Ended | Turn::Unsent => {
                attempt.outcome = Outcome::Unconfirmed as i32;
                attempt.diagnostic = "No confirmed report. Check the worker's conversation.".into();
            }
            Turn::Failed(why) => {
                attempt.outcome = Outcome::Failed as i32;
                attempt.diagnostic = why;
            }
            Turn::Cut(_) => {
                attempt.outcome = Outcome::Interrupted as i32;
                attempt.diagnostic = "The worker was interrupted or replaced.".into();
            }
        }
    } else {
        attempt.outcome = Outcome::Interrupted as i32;
        attempt.diagnostic = "The assignment or workspace changed.".into();
        attempt.ended_ms = now_ms();
        save_attempt(engine, &entry.action_id, &attempt)?;
        return Ok(true);
    }
    if attempt.ended_ms == 0 {
        attempt.ended_ms = now_ms();
    }
    let encoded = STANDARD.encode(attempt.encode_to_vec());
    update_attempt(engine, &entry.action_id, |store, _| {
        store.put_chief_direct_notice(&entry.action_id, &attempt, &encoded)
    })?;
    super::recovery::changed(engine);
    Ok(true)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn e4801_report_fields_are_bounded_and_worker_cannot_supply_host_facts() {
        let good = json!({"assignment":"a","outcome":"blocked","summary":"Missing fixture","question":"Where is the sample?"});
        assert!(parse(&good).is_ok());
        for (field, bad) in [
            ("outcome", json!("unconfirmed")),
            ("turn_id", json!("turn")),
            ("model", json!("model")),
            ("summary", json!("   ")),
            ("checks", json!({})),
            ("outcome", json!("completed")),
            ("summary", json!("Inspected `/Users/example/project/file`")),
            ("checks", json!("output=/tmp/test.log")),
            ("remaining", json!("Read ~/Documents/sample")),
            ("evidence", json!("[log](FiLe:///example/log)")),
            ("question", json!(r"See C:\example\private")),
            ("summary", json!("x".repeat(CHIEF_WAKE_ANSWER_BYTES))),
        ] {
            let mut changed = good.clone();
            changed[field] = bad;
            assert!(parse(&changed).is_err(), "{field}");
        }
        assert!(!local_reference("See [notes](https://example.invalid/docs) and work/src/main.rs"));
    }

    #[test]
    fn e4801_only_identical_replays_in_the_same_attempt_are_idempotent() {
        let mut attempt = WorkerAttempt {
            prompt_id: "a".into(),
            ..Default::default()
        };
        let report = WorkerReport {
            outcome: Outcome::Completed as i32,
            summary: "Ready".into(),
            ..Default::default()
        };
        assert_eq!(accept(&mut attempt, "a", "one", report.clone()), Ok(true));
        assert_eq!(accept(&mut attempt, "a", "one", report.clone()), Ok(false));
        let different = WorkerReport {
            summary: "Changed".into(),
            ..report.clone()
        };
        assert_eq!(accept(&mut attempt, "a", "one", different), Err(CONFLICT));
        assert_eq!(accept(&mut attempt, "a", "two", report.clone()), Err(STALE));
        assert_eq!(accept(&mut attempt, "b", "one", report.clone()), Err(STALE));
        finish(&mut attempt, 1);
        assert_eq!(accept(&mut attempt, "a", "one", report), Err(STALE));
    }
}
