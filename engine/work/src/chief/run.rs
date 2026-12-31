//! Card E3006. The runner of a plan and its review step (CONTRACTS-30.md
//! 8.5 and 8.6): the engine runs a `RUNNING` plan with no model.
//!
//! `run_step.rs` decides: `step`, a pure function. This file is the driver,
//! one task for each `RUNNING` plan, started by `start` for the plans of
//! the store and by `ChiefEvent::PlanChanged` for a new one. A turn of the
//! driver reads the plan from the store, gathers the facts, calls `step`,
//! stores the plan (`publish_plan`) and then applies the effects, in that
//! order: an engine that stops between the two loses no effect, since the
//! first step of the next driver has `Facts::resumed` and gets each one
//! again. Each effect looks before it makes (`apply`), so a second try makes
//! no second thing.
//!
//! Two locks. `State::turn`, of this card: one plan moves at a time on the
//! host, from its facts to its quick effects. Inside it, `plan_changes`,
//! shared with card E3005: the plan is read again, stepped and stored with
//! no wait in between, so a change by hand, by Chief or a stop is never
//! lost, and never written over.
//!
//! The plan in the store is the only state. What `State` holds can be made
//! again from it at any moment.
//!
//! The lead wrote the signatures and the calls (card S3001):
//! `Engine::chief_tools` offers `review_tool()` to a chat that
//! `is_reviewer` names, `Engine::chief_tool` hands its call to `verdict`,
//! and `chief::start` calls `start`.

use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};
use std::ffi::OsStr;
use std::io::Read;
use std::os::fd::OwnedFd;
use std::os::unix::ffi::OsStrExt;
use std::sync::{Arc, Mutex, Weak};
use std::time::Duration;

use bastion_agent::decode::AgentKind;
use bastion_agent::hub::CallOutcome;
use bastion_agent::tools::{ChiefTool, HubTool};
use bastion_core::EngineError;
use bastion_core::limits::{
    CHECKPOINT_FILE_MAX_BYTES, CHIEF_TEXT_MAX_BYTES, PLAN_RECHECK, PLAN_REVIEW_UNSEEN_BYTES_MAX, PLAN_REVIEW_UNSEEN_MAX, PLAN_TASKS_MAX,
    PLAN_WEEK_FULL_PERCENT,
};
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use bastion_protocol::pb::agent_event::Body as EventBody;
use bastion_protocol::pb::prompt_block::Block;
use bastion_protocol::pb::{PlanLaneState as LaneState, PlanStepKind as StepKind, PlanStepState as StepState, PlanTaskState as TaskState};
use bastion_store::usage_query::standard_window;
use bastion_store::{LimitSampleRow, Store, StoreError};
use rustix::fs::{AtFlags, Dir, FileType, Mode, OFlags, Stat, openat, readlinkat, statat};
use rustix::io::Errno;
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use tokio::sync::broadcast::{self, error::RecvError};

use super::run_step::{
    Awaited, DEFAULT_AGENT, DOES_NOT_WORK, LaneFacts, Space, Test, Turn, Verdict, VerdictKind, WAITS_FIXES, WORKS, awaited, ended,
    holds_slot, lane_agent,
};
pub(crate) use super::run_step::{Effect, Facts, step};
use super::{AUTHOR_BASTION, ChiefEvent, answered, argument, hub_tool, level_of, list_argument, refused, routing, worker_report};
use crate::chats::accounts::{kind_accounts, kind_samples};
use crate::chats::hub_calls::CallGuard;
use crate::chats::{family_of, title_line};
use crate::engine::{Engine, Inner, failed, now_ms, workspace_folder};
use crate::helpers::{blocking, lock};

/// What this card keeps in memory (`Inner::chief`): nothing of a plan that
/// its stored form does not say.
#[derive(Default)]
pub(crate) struct State {
    /// One plan moves at a time on this host: a slot is counted across the
    /// plans, and a workspace that was made is found by one lane only.
    turn: tokio::sync::Mutex<()>,
    /// The plans that have a driver.
    driven: Mutex<HashSet<String>>,
    /// By the chat of the reviewer of each review step that runs: its plan
    /// and its lane, as the stored plans say them (`remember_reviewers`).
    /// `is_reviewer` reads it for each call of the hub of every chat.
    reviewers: Mutex<HashMap<String, (String, String)>>,
    /// The plans that a verdict stepped (`verdict`): their driver gives
    /// again what that step asked for, as after an effect that could not
    /// be applied.
    handed: Mutex<HashSet<String>>,
    /// By chat of a stopped lane: the turn of the runner that was
    /// interrupted there, never a second time (8.5).
    interrupted: Mutex<HashMap<String, String>>,
    /// By the first prompt of a review round: its plan, and `Unseen` as it
    /// was when the round was asked (8.6 rule 6, `round_unseen`). An engine
    /// that starts has none: `reviewer_changed` then fails closed when there
    /// is anything unseen.
    unseen_before: Mutex<HashMap<String, (String, Unseen)>>,
}

/// What a checkpoint does not hold by content (8.6 rule 6), by the raw
/// bytes of the path (`unseen_files`): each untracked file that git does
/// not ignore above `CHECKPOINT_FILE_MAX_BYTES`; each folder that git does
/// not go into (a repository in the worktree, with or without a commit, or
/// a submodule), with a trailing `/`, and every file under it that its own
/// git does not ignore; each tracked file whose index mark hides what the
/// disk holds (`hidden_by_marks`). The value: the SHA-256 of a file's
/// content or of a link's target, the `HEAD` of a folder, or the raw diff
/// line of a marked file.
type Unseen = BTreeMap<Vec<u8>, String>;

/// What `Engine::start` writes into each workspace that it was making when
/// the engine before it stopped (`engine.rs`, step 1 of the start).
const ENGINE_STOPPED: &str = "the engine stopped during this step";

/// The problem of a lane whose prompt ID another author took first.
const TAKEN: &str = "another prompt took the ID of its prompt";

/// The one lock of every change of a plan (`Engine::plan_changes`, card
/// E3005): held around each change by hand, each change by Chief, a start
/// and a stop, and here around each step that the runner stores, so that
/// neither loses the change of the other.
async fn plan_changes(engine: &Engine) -> tokio::sync::MutexGuard<'_, ()> {
    engine.plan_changes().await
}

/// What `review_verdict` says to its agent.
const REVIEW_VERDICT_DESCRIPTION: &str = "Gives the verdict of your review, once, as the last thing of your turn. \
     \"merge\": every task is done as the owner asked. \
     \"fix\": something must change first; give `points`, one sentence for each fix. \
     \"stop\": this work should not go on; give `points`, the reasons.";

/// True for the chat of the reviewer of a review step that runs now (8.6
/// rule 3). `hub_call_steps` asks it for each message of the hub of every
/// chat that is no thread: it reads no file and waits for nothing.
pub(crate) fn is_reviewer(engine: &Engine, chat_id: &str) -> bool {
    lock(&engine.inner.chief.run.reviewers).contains_key(chat_id)
}

/// The hub tool `review_verdict` (8.6 rule 3), made with `chief::hub_tool`
/// and no read-only hint: `verdict` ("merge", "fix" or "stop") and `points`
/// (a list of sentences; needed for "fix" and "stop"). Offered only to a
/// chat that `is_reviewer` names.
pub(crate) fn review_tool() -> HubTool {
    let schema = json!({
        "type": "object",
        "properties": {
            "verdict": {"type": "string", "enum": ["merge", "fix", "stop"]},
            "points": {
                "type": "array",
                "items": {"type": "string"},
                "description": "Sentences. Needed for \"fix\" (one for each fix, with the file and what is wrong) and for \"stop\" (the reasons).",
            },
        },
        "required": ["verdict"],
    });
    hub_tool(ChiefTool::ReviewVerdict, REVIEW_VERDICT_DESCRIPTION, schema, false)
}

/// The verdict of the arguments of a call. `Err`: the text of the tool
/// error.
fn read_verdict(arguments: &Value) -> Result<Verdict, String> {
    let word = argument(arguments, "verdict")?;
    let kind = match word {
        "merge" => VerdictKind::Merge,
        "fix" => VerdictKind::Fix,
        "stop" => VerdictKind::Stop,
        _ => return Err("verdict must be \"merge\", \"fix\" or \"stop\".".to_string()),
    };
    let points: Vec<String> = list_argument(arguments, "points")?
        .iter()
        .map(|point| point.trim().to_string())
        .filter(|point| !point.is_empty())
        .collect();
    if points.is_empty() && kind != VerdictKind::Merge {
        return Err(format!("points is needed with \"{word}\": a list of sentences."));
    }
    if points.iter().map(String::len).sum::<usize>() > CHIEF_TEXT_MAX_BYTES {
        return Err(format!("points must be at most {CHIEF_TEXT_MAX_BYTES} bytes in all."));
    }
    Ok(Verdict { kind, points })
}

/// Runs one call of `review_verdict` of the reviewer `chat` (8.6 rules 3
/// and 4): it keeps the verdict and its points for the step, in the stored
/// plan, answers the reviewer, and the driver goes on. The call steps the
/// plan once and gives only the wakes of that step: every other effect of
/// it, of any lane, is the driver's (`State::handed`). A verdict that 8.6
/// does not name, or "fix" or "stop" with no point, is an error text.
///
/// `None`: the call ended (`guard`), and the agent no longer waits.
pub(crate) async fn verdict(engine: &Engine, chat: &pb::Chat, arguments: Value, guard: &CallGuard) -> Option<CallOutcome> {
    let given = match read_verdict(&arguments) {
        Ok(given) => given,
        Err(text) => return refused(text),
    };
    let reviewed = lock(&engine.inner.chief.run.reviewers).get(&chat.chat_id).cloned();
    let Some((plan_id, lane_id)) = reviewed else {
        return refused("No review waits for a verdict of this chat.");
    };
    // An end that came already keeps nothing.
    if guard.is_ended() {
        return None;
    }
    let word = match given.kind {
        VerdictKind::Merge => "merge",
        VerdictKind::Fix => "fix",
        VerdictKind::Stop => "stop",
    };
    match plan_turn(engine, &plan_id, false, false, Some((lane_id, given))).await {
        Ok(turned) if turned.kept => answered(format!("Your verdict is kept: {word}. End your turn now, and change no file.")),
        Ok(_) => refused("This review has its verdict already. End your turn."),
        Err(error) => {
            tracing::error!(%error, plan = %plan_id, chat = %chat.chat_id, "the verdict of a review could not be kept");
            refused("Bastion could not keep the verdict. Give it again.")
        }
    }
}

/// Runs the driver beside the engine from its start (8.5): it applies the
/// effects of `step` and stores the plan after each step
/// (`publish_plan`), and runs `step` again when an event of
/// `chief_events` touches a workspace, a chat or an item of a plan. A plan
/// that is `RUNNING` when the engine starts goes on.
pub(crate) fn start(engine: &Engine) {
    // Taken before the plans are read: no `PlanChanged` passes unseen.
    let events = engine.chief_events();
    tokio::spawn(watch(Arc::downgrade(&engine.inner), events));
}

/// True when the engine stops: a driver does nothing more. A turn that the
/// stop cuts is no failed turn.
fn stops(engine: &Engine) -> bool {
    engine.chats_stopping() || engine.registry().is_shutting_down()
}

/// Gives each `RUNNING` plan its driver: those of the store first, then
/// each one that a `PlanChanged` names. It ends with the engine.
async fn watch(engine: Weak<Inner>, mut events: broadcast::Receiver<ChiefEvent>) {
    // `None`: every plan of the store.
    let mut changed: Option<String> = None;
    // The first look is the one of the engine's start.
    let mut at_start = true;
    loop {
        {
            let Some(inner) = engine.upgrade() else { return };
            let engine = Engine { inner };
            if stops(&engine) {
                return;
            }
            if let Err(error) = drive_running(&engine, changed.as_deref(), std::mem::take(&mut at_start)) {
                tracing::error!(%error, "the running plans could not be read: they go on at the next change of a plan");
            }
        }
        changed = loop {
            match events.recv().await {
                Ok(ChiefEvent::PlanChanged { plan_id }) => break Some(plan_id),
                Ok(_) => {}
                // Events were missed: the store holds the plans of now.
                Err(RecvError::Lagged(_)) => break None,
                Err(RecvError::Closed) => return,
            }
        };
    }
}

/// Starts the driver of each `RUNNING` plan that has none: of the plan
/// `only`, or of every plan. `at_start`: the engine starts.
fn drive_running(engine: &Engine, only: Option<&str>, at_start: bool) -> Result<(), EngineError> {
    let plans = match only {
        Some(plan_id) => engine.store(|s| s.plan(plan_id))?.into_iter().collect(),
        None => engine.store(|s| s.open_plans())?,
    };
    for plan in plans.into_iter().filter(|plan| plan.state() == pb::PlanState::Running) {
        if lock(&engine.inner.chief.run.driven).insert(plan.plan_id.clone()) {
            let driven = Driven {
                engine: Arc::downgrade(&engine.inner),
                plan_id: plan.plan_id,
                at_start,
            };
            tokio::spawn(drive(driven, engine.chief_events()));
        }
    }
    Ok(())
}

/// The plan of a driver. Dropping it gives the plan back, also when the
/// driver panics: the next change of the plan then starts a new one.
struct Driven {
    engine: Weak<Inner>,
    plan_id: String,
    /// The engine's start gave the plan this driver: the engine before
    /// this one may have cut a workspace of a lane (`found_workspaces`).
    at_start: bool,
}

impl Drop for Driven {
    fn drop(&mut self) {
        if let Some(inner) = self.engine.upgrade() {
            lock(&inner.chief.run.driven).remove(&self.plan_id);
        }
    }
}

/// What of a plan an event of the host can touch.
#[derive(Default)]
struct Watched {
    workspaces: HashSet<String>,
    items: HashSet<String>,
}

impl Watched {
    /// The lanes that have not ended, and the stopped lanes of `stopping`
    /// (`interrupt_stopped`): a stopped lane that is left alone is watched
    /// no more.
    fn of(plan: &pb::Plan, stopping: &HashSet<String>) -> Watched {
        let lanes = || plan.lanes.iter().filter(|lane| !ended(lane) || stopping.contains(&lane.lane_id));
        Watched {
            workspaces: lanes().map(|lane| lane.workspace_id.clone()).collect(),
            items: lanes().flat_map(|lane| &lane.steps).map(|step| step.item_id.clone()).collect(),
        }
    }

    /// True when `event` can change what `step` reads for the plan. A change
    /// of any plan can: it frees or takes a slot.
    fn touched_by(&self, event: &ChiefEvent) -> bool {
        match event {
            ChiefEvent::TurnEnded { workspace_id, .. }
            | ChiefEvent::QuestionAsked { workspace_id, .. }
            | ChiefEvent::OwnerPrompt { workspace_id, .. }
            | ChiefEvent::Progress { workspace_id }
            | ChiefEvent::WorkspaceChanged { workspace_id } => self.workspaces.contains(workspace_id),
            ChiefEvent::ItemAnswered { item_id } => self.items.contains(item_id),
            ChiefEvent::PlanChanged { .. } => true,
            ChiefEvent::ActionEnded { .. } => false,
        }
    }
}

/// What one turn of a driver left.
#[derive(Default)]
struct Turned {
    /// The plan runs on, or a turn of a lane that was stopped has to end.
    running: bool,
    /// An effect could not be applied now: the next turn is `resumed`.
    again: bool,
    /// The verdict that this turn brought is in the stored plan.
    kept: bool,
    watched: Watched,
    /// When a lane that waits for the week of its account can go on.
    wake_at_ms: Option<u64>,
}

/// The driver of one plan: a turn, then the wait for an event that touches
/// the plan. It ends with the plan, and with the engine.
async fn drive(driven: Driven, mut events: broadcast::Receiver<ChiefEvent>) {
    let (engine, plan_id) = (&driven.engine, &driven.plan_id);
    // What the stored plan asked for may not be done: the engine before
    // this one may have stopped between the store and the effects.
    let mut resumed = true;
    // Until a turn went through: a workspace that the stop cut may be a lane's.
    let mut after_stop = driven.at_start;
    loop {
        let (watched, wake_at_ms) = {
            let Some(inner) = engine.upgrade() else { return };
            let engine = Engine { inner };
            if stops(&engine) {
                return;
            }
            match plan_turn(&engine, plan_id, resumed, after_stop, None).await {
                Ok(turned) if !turned.running => return,
                Ok(turned) => {
                    resumed = turned.again;
                    after_stop = false;
                    (turned.watched, turned.wake_at_ms)
                }
                Err(error) => {
                    tracing::error!(%error, plan = %plan_id, "a turn of the runner of a plan failed: it is run again at the next event");
                    resumed = true;
                    (Watched::default(), None)
                }
            }
        };
        let wake = async {
            match wake_at_ms {
                Some(at_ms) => tokio::time::sleep(Duration::from_millis(at_ms.saturating_sub(now_ms()))).await,
                None => std::future::pending().await,
            }
        };
        tokio::pin!(wake);
        loop {
            tokio::select! {
                event = events.recv() => match event {
                    // What could not be applied is tried again at any event.
                    Ok(event) if resumed || watched.touched_by(&event) => break,
                    Ok(_) => {}
                    // Events were missed: the facts are gathered again.
                    Err(RecvError::Lagged(_)) => break,
                    Err(RecvError::Closed) => return,
                },
                () = &mut wake => break,
            }
        }
    }
}

/// One turn of the runner for the plan `plan_id`: `step` and its effects,
/// again until the plan is as it is and nothing is left to do. `verdict`:
/// the lane whose reviewer gives its verdict with this turn; that turn is
/// one step, and gives only its wakes (`verdict`). `after_stop`: the first
/// turn after a start of the engine (`found_workspaces`).
async fn plan_turn(
    engine: &Engine,
    plan_id: &str,
    resumed: bool,
    after_stop: bool,
    verdict: Option<(String, Verdict)>,
) -> Result<Turned, EngineError> {
    let mut turned = Turned {
        running: true,
        ..Default::default()
    };
    let giving = verdict.is_some();
    let (mut resumed, mut verdict) = (resumed, verdict);
    // The effects that could not be applied, by lane: facts of the next step.
    let mut problems: HashMap<String, String> = HashMap::new();
    let mut passes = 0;
    loop {
        // A push and a pull request take long: they run with the line of
        // the host given back.
        let mut slow = Vec::new();
        {
            let _one_at_a_time = engine.inner.chief.run.turn.lock().await;
            loop {
                let stored = match stops(engine) {
                    true => None,
                    false => engine.store(|s| s.plan(plan_id))?,
                };
                let Some(plan) = stored else {
                    turned.running = false;
                    return Ok(turned);
                };
                remember_reviewers(engine, &plan);
                // What a verdict's step asked for is given here, again.
                if !giving && lock(&engine.inner.chief.run.handed).remove(plan_id) {
                    resumed = true;
                }
                let stopping = match giving {
                    true => HashSet::new(),
                    false => interrupt_stopped(engine, &plan).await,
                };
                turned.watched = Watched::of(&plan, &stopping);
                if plan.state() != pb::PlanState::Running {
                    turned.running = !stopping.is_empty();
                    return Ok(turned);
                }
                passes += 1;
                // ponytail: no step of a plan needs this many passes. A
                // fault here must not hold the line of the host forever.
                if passes > PLAN_TASKS_MAX {
                    tracing::error!(plan = %plan_id, passes, "the runner of a plan did not come to rest: it goes on at the next event");
                    turned.again = true;
                    return Ok(turned);
                }
                // The facts first: nothing slow runs inside the lock of
                // the changes.
                let gathered = gather(engine, &plan, resumed, after_stop, &problems, verdict.as_ref()).await?;
                let stepped = {
                    let _changes = plan_changes(engine).await;
                    match engine.store(|s| s.plan(plan_id))?.as_ref() == Some(&plan) {
                        true => {
                            let (next, effects) = step(plan.clone(), &gathered.facts);
                            if next != plan {
                                engine.publish_plan(&next)?;
                            }
                            Some((next, effects))
                        }
                        // A change by hand or by Chief, or a stop, came
                        // meanwhile: the facts were gathered for a plan
                        // that is no more.
                        false => None,
                    }
                };
                let Some((next, effects)) = stepped else {
                    continue;
                };
                if next != plan {
                    remember_reviewers(engine, &next);
                    turned.watched = Watched::of(&next, &stopping);
                    engine.chief_event(ChiefEvent::PlanChanged {
                        plan_id: plan_id.to_string(),
                    });
                }
                turned.wake_at_ms = gathered.wake_at_ms;
                if let Some((lane_id, _)) = verdict.take() {
                    turned.kept = plan.lanes.iter().any(|lane| lane.lane_id == lane_id && awaits_verdict(lane));
                }
                if giving {
                    // The reviewer's call gives what this step says happened;
                    // the driver gives the rest, of every lane, with its own
                    // tries again (8.6 rule 3). It wakes at the change of the plan.
                    let mut handed = false;
                    for effect in effects {
                        match effect {
                            Effect::Wake { .. } => applied(engine, plan_id, effect, None, &mut problems, &mut turned).await,
                            _ => handed = true,
                        }
                    }
                    if handed {
                        lock(&engine.inner.chief.run.handed).insert(plan_id.to_string());
                    }
                    return Ok(turned);
                }
                let was_resumed = resumed;
                problems.clear();
                resumed = false;
                if effects.is_empty() && next == plan {
                    break;
                }
                for effect in effects {
                    let made = made_in(&next, &effect);
                    match effect {
                        Effect::OpenPullRequest { .. } => slow.push((effect, made)),
                        effect => applied(engine, plan_id, effect, made, &mut problems, &mut turned).await,
                    }
                }
                // A transient error while applying recovery effects must wait
                // for the next turn with `resumed = true`, never run Pass 2
                // with `resumed = false` and fail cut/starting lanes. Also
                // the pass that follows a slow effect of this one.
                if was_resumed && turned.again {
                    resumed = true;
                    break;
                }
            }
        }
        if slow.is_empty() {
            return Ok(turned);
        }
        for (effect, made) in slow {
            applied(engine, plan_id, effect, made, &mut problems, &mut turned).await;
        }
    }
}

/// The state of the lane of `effect` in the plan of the step that gave it.
/// `None` for a wake.
fn made_in(plan: &pb::Plan, effect: &Effect) -> Option<LaneState> {
    let lane_id = effect.lane_id()?;
    plan.lanes.iter().find(|lane| lane.lane_id == lane_id).map(pb::PlanLane::state)
}

/// The plan as it is stored, when the lane of `effect` is still in the
/// state `made` that gave it, in a plan that runs (8.5). `None`: the effect
/// is dropped. A wake runs whatever the lanes are: it tells what was.
/// Called under `plan_changes`.
fn still_made(engine: &Engine, plan_id: &str, effect: &Effect, made: Option<LaneState>) -> Result<Option<pb::Plan>, EngineError> {
    let Some(plan) = engine.store(|s| s.plan(plan_id))? else {
        return Ok(None);
    };
    let Some(lane_id) = effect.lane_id() else {
        return Ok(Some(plan));
    };
    let lane = plan.lanes.iter().find(|lane| lane.lane_id == lane_id);
    let mut same = plan.state() == pb::PlanState::Running && lane.is_some_and(|lane| Some(lane.state()) == made);
    if plan.requires_worker_reports
        && let Some(lane) = lane
        && let Effect::SendPrompt { chat_id, prompt_id, .. } = effect
        && let Some(task) = lane.tasks.iter().find(|task| task.state() == TaskState::Running)
    {
        same &= task
            .attempt
            .as_ref()
            .is_some_and(|attempt| attempt.prompt_id == *prompt_id && attempt.ended_ms == 0 && lane.chat_id == *chat_id);
    }
    if !same {
        tracing::info!(plan = %plan_id, lane = %lane_id, "an effect of a lane that changed since its step is dropped");
    }
    Ok(same.then_some(plan))
}

/// True for a lane whose reviewer may give its verdict now: `step` reads
/// one for no other lane.
fn awaits_verdict(lane: &pb::PlanLane) -> bool {
    let asked = |step: &pb::PlanStep| step.kind() == StepKind::Review && step.state() == StepState::Running && !step.chat_id.is_empty();
    lane.state() == LaneState::Review && lane.waits != WAITS_FIXES && lane.steps.iter().any(asked)
}

/// Applies one effect of a step whose lane was `made` (`made_in`), when
/// `still_made` says, under `plan_changes`, that the lane is still so: a
/// stop, by hand or by Chief, that came after the step drops it (8.5). A
/// quick effect runs under that lock, so a stop waits for it or comes
/// before it; a push and a pull request take long, and run with the lock
/// given back. One that fails for a reason that passes (a limit of the
/// engine, the store) is asked again at the next turn; any other failure is
/// a fact of its lane for the next step, which fails the lane.
async fn applied(
    engine: &Engine,
    plan_id: &str,
    effect: Effect,
    made: Option<LaneState>,
    problems: &mut HashMap<String, String>,
    turned: &mut Turned,
) {
    let lane_id = effect.lane_id().map(str::to_string);
    // What rule 6 of 8.6 compares and a checkpoint does not hold, read out
    // of the lock.
    let round = round_unseen(engine, plan_id, &effect).await;
    let done = match effect {
        Effect::OpenPullRequest { .. } => {
            let plan = {
                let _changes = plan_changes(engine).await;
                still_made(engine, plan_id, &effect, made)
            };
            match plan {
                Ok(Some(plan)) => apply(engine, &plan, effect).await,
                Ok(None) => return,
                Err(error) => Err(error),
            }
        }
        effect => {
            let _changes = plan_changes(engine).await;
            match still_made(engine, plan_id, &effect, made) {
                Ok(Some(plan)) => {
                    if let Some((prompt_id, unseen)) = round {
                        lock(&engine.inner.chief.run.unseen_before).insert(prompt_id, (plan_id.to_string(), unseen));
                    }
                    apply(engine, &plan, effect).await
                }
                Ok(None) => return,
                Err(error) => Err(error),
            }
        }
    };
    let Err(error) = done else {
        return;
    };
    let passes = matches!(error.code, ErrorCode::LimitExceeded | ErrorCode::Internal);
    match lane_id {
        Some(lane_id) if !passes => {
            tracing::warn!(%error, plan = %plan_id, lane = %lane_id, "an effect of a plan failed: its lane fails");
            problems.insert(lane_id, error.message);
        }
        _ => {
            tracing::error!(%error, plan = %plan_id, "an effect of a plan could not be applied: it is tried again at the next event");
            turned.again = true;
        }
    }
}

/// For the first prompt of a review round that the reviewer's chat does not
/// hold yet: that prompt, and `Unseen` as it is before the round (8.6 rule
/// 6). `None` for any other effect, and when it could not be read: the
/// compare after the round then fails closed if anything is unseen.
async fn round_unseen(engine: &Engine, plan_id: &str, effect: &Effect) -> Option<(String, Unseen)> {
    let Effect::SendPrompt {
        lane_id,
        chat_id,
        prompt_id,
        ..
    } = effect
    else {
        return None;
    };
    let read = || -> Result<Option<String>, EngineError> {
        let Some(plan) = engine.store(|s| s.plan(plan_id))? else {
            return Ok(None);
        };
        let Some(lane) = plan.lanes.iter().find(|lane| lane.lane_id == *lane_id) else {
            return Ok(None);
        };
        let asked = awaited(&plan, lane).is_some_and(|awaited| awaited.round_prompt_id == *prompt_id && awaited.chat_id == *chat_id);
        let unsent = match engine.store(|s| s.chat_prompt(chat_id, prompt_id))? {
            None => true,
            Some(row) => row.state == pb::PromptState::Accepted,
        };
        Ok((asked && unsent).then(|| lane.workspace_id.clone()))
    };
    let workspace_id = match read() {
        Ok(workspace_id) => workspace_id?,
        Err(error) => {
            tracing::warn!(%error, plan = %plan_id, "the plan could not be read before a review round");
            return None;
        }
    };
    match unseen_files(engine, &workspace_id).await {
        Ok(unseen) => Some((prompt_id.clone(), unseen)),
        Err(error) => {
            tracing::warn!(%error, plan = %plan_id, workspace = %workspace_id, "what a checkpoint does not hold could not be read before a review round");
            None
        }
    }
}

/// Does one thing that `step` decided, for the plan as it is stored now.
/// Safe to repeat: each arm looks for the thing before it makes it.
async fn apply(engine: &Engine, plan: &pb::Plan, mut effect: Effect) -> Result<(), EngineError> {
    // As for a direct action, a transfer of steering must happen before the
    // final ownership check or after the send, never between them.
    let _level;
    if plan.requires_worker_reports
        && let Effect::SendPrompt {
            lane_id, chat_id, text, ..
        } = &mut effect
        && let Some(lane) = plan.lanes.iter().find(|lane| lane.lane_id == *lane_id)
        && let Some(attempt) = lane
            .tasks
            .iter()
            .find(|t| t.state() == TaskState::Running)
            .and_then(|t| t.attempt.as_ref())
    {
        _level = engine.inner.chief.act.level_line().await;
        let workspace = engine.workspace(&lane.workspace_id)?;
        if !worker_report::still_owned(&workspace, plan, attempt)
            || chat_now(engine, chat_id).is_none_or(|chat| {
                chat.workspace_id != lane.workspace_id
                    || !routing::matches_lane(lane, &chat)
                    || !worker_report::matches_route(attempt, &chat)
            })
        {
            return Err(failed(
                ErrorCode::FailedPrecondition,
                "The worker or its workspace changed before dispatch.",
            ));
        }
        if attempt.has_resolution {
            let resolution = engine
                .store(|s| s.engine_value(&format!("chief.resolution.{}", attempt.prompt_id)))?
                .filter(|text| !text.trim().is_empty())
                .ok_or_else(|| {
                    failed(
                        ErrorCode::FailedPrecondition,
                        "The owner's answer is unavailable. The task was not sent.",
                    )
                })?;
            text.push_str(worker_report::RESOLUTION);
            text.push_str(&resolution);
        }
        if text.len() > CHIEF_TEXT_MAX_BYTES {
            return Err(failed(
                ErrorCode::FailedPrecondition,
                "The assignment with its reporting instructions is too long.",
            ));
        }
    }
    match effect {
        Effect::MakeWorkspace { lane_id, project_id } => {
            let open = engine.store(|s| s.open_plans())?;
            if found_workspaces(engine, plan, &open, false)?.contains_key(&lane_id) {
                return Ok(());
            }
            // `create_workspace` chooses the ID, and takes none. So the lane
            // finds its workspace by the thread and the level, set with no
            // wait after it: only a kill between the two leaves one with
            // neither, which `found_workspaces` takes after the restart.
            let create = pb::CreateWorkspace {
                group_id: String::new(),
                project_id,
                start: None,
            };
            let workspace = engine.create_workspace(create).await?;
            bind(engine, plan, &workspace.workspace_id)?;
            // As the store holds it now: its steps run beside this.
            engine.publish_workspace(&engine.workspace(&workspace.workspace_id)?);
            Ok(())
        }
        Effect::RetryWorkspace { workspace_id, .. } => {
            let workspace = engine.workspace(&workspace_id)?;
            if workspace.chief_thread_id.is_empty() {
                bind(engine, plan, &workspace_id)?;
            }
            match workspace.state() == pb::WorkspaceState::Failed {
                // It publishes the workspace with its level.
                true => engine.retry_workspace(&workspace_id).await.map(|_| ()),
                false => {
                    engine.publish_workspace(&engine.workspace(&workspace_id)?);
                    Ok(())
                }
            }
        }
        Effect::MakeChat {
            workspace_id,
            agent,
            model,
            effort,
            title,
            ..
        } => {
            if found_chat(engine, plan, &workspace_id, &agent)?.is_some() {
                return Ok(());
            }
            let create = pb::CreateChat {
                workspace_id,
                account: String::new(),
                model,
                effort,
                agent,
            };
            let chat = engine.create_chat(create).await?;
            // Its name in the apps. With none, its first prompt names it.
            let title = title_line(&title);
            if !title.is_empty() {
                let named = pb::UpdateChat {
                    chat_id: chat.chat_id.clone(),
                    title: Some(title),
                    ..Default::default()
                };
                if let Err(error) = engine.update_chat(named).await {
                    tracing::warn!(%error, chat = %chat.chat_id, "the chat of a plan could not be named");
                }
            }
            Ok(())
        }
        Effect::SendPrompt {
            chat_id, prompt_id, text, ..
        } => match engine
            .store(|s| s.chat_prompt(&chat_id, &prompt_id))?
            .map(|row| (row.author == AUTHOR_BASTION).then_some(row.state))
        {
            // Another author took the ID first (the command line can see a
            // plan): this prompt was never sent.
            Some(None) => Err(failed(ErrorCode::FailedPrecondition, TAKEN)),
            // The queue of a chat does not go on by itself after a start
            // of the engine: its head is started, as a retry of the owner
            // starts it.
            Some(Some(pb::PromptState::Accepted)) => engine.retry_chat(&chat_id).await,
            Some(Some(pb::PromptState::Delivered))
                if !engine.store(|s| s.accepted_chat_prompts(&chat_id))?.is_empty()
                    && chat_now(engine, &chat_id)
                        .is_some_and(|chat| matches!(chat.state(), pb::SessionState::Idle | pb::SessionState::Exited)) =>
            {
                engine.retry_chat(&chat_id).await
            }
            Some(_) => Ok(()),
            None => {
                let send = pb::SendPrompt {
                    steer: false,
                    chat_id,
                    prompt_id,
                    blocks: vec![pb::PromptBlock {
                        block: Some(Block::Text(text)),
                    }],
                };
                engine.send_prompt_as(send, AUTHOR_BASTION).await.map(|_| ())
            }
        },
        // `create_pull_request` pushes the branch, and answers the open
        // pull request of the branch when it has one.
        Effect::OpenPullRequest {
            workspace_id, title, body, ..
        } => {
            let create = pb::CreatePullRequest {
                workspace_id,
                title,
                body,
                draft: false,
            };
            engine.create_pull_request(create).await.map(|_| ())
        }
        Effect::MakeItem { item, .. } => match engine.store(|s| s.chief_item(&item.item_id))? {
            Some(_) => Ok(()),
            None => engine.publish_chief_item(&item),
        },
        Effect::Wake { line } => {
            engine.chief_wake(&plan.thread_id, &line);
            Ok(())
        }
    }
}

/// 8.5 rule 2, as section 3 rule 1 says of a workspace that Chief makes:
/// the plan's thread and "Chief steers", in one call of the store.
fn bind(engine: &Engine, plan: &pb::Plan, workspace_id: &str) -> Result<(), EngineError> {
    engine.store(|s| {
        s.set_chief_thread(workspace_id, &plan.thread_id)?;
        s.set_workspace_level(workspace_id, pb::WorkspaceLevel::ChiefSteers)
    })
}

/// The chats of the reviewers of the review steps of `plan` that run, in
/// place of what was kept of the plan before; and of the files kept before
/// a review round (`unseen_before`), those of the rounds that run.
fn remember_reviewers(engine: &Engine, plan: &pb::Plan) {
    let running = plan.state() == pb::PlanState::Running;
    let lanes = || plan.lanes.iter().filter(|lane| running && !ended(lane));
    let rounds: HashSet<String> = lanes()
        .filter_map(|lane| awaited(plan, lane))
        .map(|awaited| awaited.round_prompt_id)
        .filter(|round| !round.is_empty())
        .collect();
    lock(&engine.inner.chief.run.unseen_before).retain(|round, (plan_id, _)| *plan_id != plan.plan_id || rounds.contains(round));
    let mut reviewers = lock(&engine.inner.chief.run.reviewers);
    reviewers.retain(|_, (plan_id, _)| *plan_id != plan.plan_id);
    for lane in lanes() {
        let running =
            |step: &&pb::PlanStep| step.kind() == StepKind::Review && step.state() == StepState::Running && !step.chat_id.is_empty();
        for step in lane.steps.iter().filter(running) {
            reviewers.insert(step.chat_id.clone(), (plan.plan_id.clone(), lane.lane_id.clone()));
        }
    }
}

/// 8.5: a lane that was stopped is left alone. In each chat of a stopped
/// lane, a prompt of the runner that still waits in the queue is taken out
/// of it, and the turn of the runner that runs is interrupted once (the
/// first that the runner sees: the one that ran at the stop). The turns of
/// the owner and of Chief are not the runner's, and nothing is done to
/// them. The answer: the stopped lanes that still need a look, while such a
/// turn ends; every other stopped lane is watched no more.
async fn interrupt_stopped(engine: &Engine, plan: &pb::Plan) -> HashSet<String> {
    let mut stopping = HashSet::new();
    for lane in plan.lanes.iter().filter(|lane| lane.state() == LaneState::Stopped) {
        let chats = std::iter::once(&lane.chat_id).chain(lane.steps.iter().map(|step| &step.chat_id));
        for chat_id in chats.filter(|chat_id| !chat_id.is_empty()) {
            match stop_runner(engine, chat_id).await {
                Ok(true) => {
                    stopping.insert(lane.lane_id.clone());
                }
                Ok(false) => {
                    lock(&engine.inner.chief.run.interrupted).remove(chat_id);
                }
                // Left alone: a turn of the owner is never cut for a fault here.
                Err(error) => tracing::warn!(%error, chat = %chat_id, "the chat of a stopped lane could not be read: it is left alone"),
            }
        }
    }
    stopping
}

/// `interrupt_stopped` for one chat. True while a turn of the runner, or a
/// prompt of it, is still there.
async fn stop_runner(engine: &Engine, chat_id: &str) -> Result<bool, EngineError> {
    let Some(chat) = chat_now(engine, chat_id) else {
        return Ok(false);
    };
    let queued = engine.store(|s| s.accepted_chat_prompts(chat_id))?;
    let mut there = false;
    for prompt in queued.into_iter().filter(|prompt| prompt.author == AUTHOR_BASTION) {
        if worker_report::direct_reminder(engine, chat_id, &prompt.prompt_id)? {
            continue;
        }
        there = true;
        let cancel = pb::CancelPrompt {
            chat_id: chat_id.to_string(),
            prompt_id: prompt.prompt_id,
        };
        // Its turn may have started meanwhile: it is interrupted next.
        if let Err(error) = engine.cancel_prompt(cancel).await {
            tracing::info!(%error, chat = %chat_id, "a prompt of a stopped lane could not be taken out of the queue");
        }
    }
    // The runner's turn that the stop cut waits at a usage limit, and the
    // engine would go on with it by itself at the reset: stopped as the
    // owner stops a chat there, so what waits stays for his retry. Once:
    // after that stop, the chat has no time to go on at.
    if chat.state() == pb::SessionState::LimitWait && chat.continues_at_ms != 0 {
        if runners_turn(engine, &chat).await?.is_some()
            && let Err(error) = engine.stop_chat(chat_id).await
        {
            tracing::warn!(%error, chat = %chat_id, "the chat of a stopped lane that waits at a limit could not be stopped");
        }
        return Ok(there);
    }
    let works = matches!(
        chat.state(),
        pb::SessionState::Starting | pb::SessionState::Running | pb::SessionState::RequiresAction | pb::SessionState::Compacting
    );
    if !works {
        return Ok(there);
    }
    let Some(turn_id) = runner_turn(engine, &chat).await? else {
        return Ok(there);
    };
    let first = lock(&engine.inner.chief.run.interrupted).insert(chat_id.to_string(), turn_id.clone()) != Some(turn_id);
    if first {
        let interrupt = pb::InterruptChat {
            chat_id: chat_id.to_string(),
            cancel_queued: false,
        };
        if let Err(error) = engine.interrupt_chat(interrupt).await {
            tracing::warn!(%error, chat = %chat_id, "the turn of a stopped lane could not be interrupted");
        }
    }
    Ok(true)
}

/// The ID of the newest turn of a chat, when it has not ended and a prompt
/// of the runner (author `bastion`) started it.
async fn runner_turn(engine: &Engine, chat: &pb::Chat) -> Result<Option<String>, EngineError> {
    let chat_id = &chat.chat_id;
    let Some(newest) = runners_turn(engine, chat).await? else {
        return Ok(None);
    };
    let read = pb::ReadEvents {
        chat_id: chat_id.clone(),
        before_seq: chat.last_seq.max(newest.first_seq) + 1,
    };
    let events = engine.read_events(read).await?.events;
    let over = events
        .iter()
        .any(|event| event.turn_id == newest.turn_id && matches!(event.body, Some(EventBody::TurnCompleted(_))));
    Ok((!over).then_some(newest.turn_id))
}

/// The newest turn of a chat, ended or not, when a prompt of the runner
/// (author `bastion`) started it. The first event of a turn is its start,
/// with its prompt.
async fn runners_turn(engine: &Engine, chat: &pb::Chat) -> Result<Option<bastion_store::ChatTurnRow>, EngineError> {
    let chat_id = &chat.chat_id;
    let Some(newest) = engine.store(|s| s.newest_chat_turn(chat_id))? else {
        return Ok(None);
    };
    let read = pb::ReadEvents {
        chat_id: chat_id.clone(),
        before_seq: newest.first_seq + 1,
    };
    let started = engine
        .read_events(read)
        .await?
        .events
        .into_iter()
        .find_map(|event| match event.body {
            Some(EventBody::TurnStarted(started)) if event.turn_id == newest.turn_id => Some(started.prompt_id),
            _ => None,
        });
    let Some(prompt_id) = started else {
        return Ok(None);
    };
    let author = engine.store(|s| s.chat_prompt(chat_id, &prompt_id))?.map(|prompt| prompt.author);
    Ok((author.as_deref() == Some(AUTHOR_BASTION) && !worker_report::direct_reminder(engine, chat_id, &prompt_id)?).then_some(newest))
}

// --------------------------------------------------------------- the facts

/// What `gather` gives.
struct Gathered {
    facts: Facts,
    wake_at_ms: Option<u64>,
}

/// The facts of now for `plan` (8.5), from the store, the snapshot of the
/// host and the journals of the chats.
async fn gather(
    engine: &Engine,
    plan: &pb::Plan,
    resumed: bool,
    after_stop: bool,
    problems: &HashMap<String, String>,
    verdict: Option<&(String, Verdict)>,
) -> Result<Gathered, EngineError> {
    let open = engine.store(|s| s.open_plans())?;
    let elsewhere = open
        .iter()
        .filter(|other| other.plan_id != plan.plan_id && other.state() == pb::PlanState::Running);
    let now = now_ms();
    let mut facts = Facts {
        resumed,
        now_ms: now,
        slots_elsewhere: elsewhere.flat_map(|other| &other.lanes).filter(|lane| holds_slot(lane)).count(),
        lanes: BTreeMap::new(),
    };
    let mut workspaces = found_workspaces(engine, plan, &open, after_stop)?;
    let mut wake_at_ms: Option<u64> = None;
    for lane in plan.lanes.iter().filter(|lane| !ended(lane)) {
        let mut known = LaneFacts {
            problem: problems.get(&lane.lane_id).cloned(),
            ..Default::default()
        };
        if !lane.workspace_id.is_empty() {
            known.stage = stage_of(engine, &lane.workspace_id);
            let git = engine.inner.git.latest(&lane.workspace_id);
            known.pull_request_url = git.and_then(|git| git.pull_request).map(|pull| pull.url).unwrap_or_default();
        }
        let review = lane.steps.iter().find(|step| step.kind() == StepKind::Review);
        match lane.state() {
            LaneState::Waiting => {
                if let Some((account, resets_at_ms)) = week_full(engine, lane, now)? {
                    known.week_full = Some(account);
                    let at = recheck_at(now, resets_at_ms);
                    wake_at_ms = Some(wake_at_ms.map_or(at, |soonest| soonest.min(at)));
                }
            }
            LaneState::Starting if lane.workspace_id.is_empty() => {
                known.found = workspaces.remove(&lane.lane_id);
                if let Some(found) = &known.found {
                    known.workspace = space_of(engine, found)?;
                }
            }
            LaneState::Starting => known.workspace = space_of(engine, &lane.workspace_id)?,
            LaneState::Running if lane.chat_id.is_empty() => known.found = found_chat(engine, plan, &lane.workspace_id, lane_agent(lane))?,
            LaneState::Running => {
                // 8.6 rule 1, right before the review: no task is left to start.
                let picks = review.is_some_and(|review| review.state() == StepState::Waiting && review.agent.is_empty());
                if picks && !lane.tasks.iter().any(|task| task.state() == TaskState::Waiting) {
                    known.reviewer = reviewer_pick(engine, lane).await;
                }
            }
            LaneState::Review => {
                if let Some(review) = review.filter(|review| review.chat_id.is_empty()) {
                    known.found = found_chat(engine, plan, &lane.workspace_id, &review.agent)?;
                }
                known.verdict = verdict
                    .filter(|(lane_id, _)| *lane_id == lane.lane_id)
                    .map(|(_, given)| given.clone());
            }
            LaneState::NeedsYou => {
                let asked = |step: &&pb::PlanStep| step.kind() == StepKind::OwnerTest && step.state() == StepState::Running;
                if let Some(test) = lane.steps.iter().find(asked) {
                    known.item_id.clone_from(&test.item_id);
                    known.test = test_of(engine, &test.item_id)?;
                }
            }
            _ => {}
        }
        if let Some(awaited) = awaited(plan, lane) {
            known.prompt_id.clone_from(&awaited.prompt_id);
            if plan.requires_worker_reports
                && let Some(attempt) = lane
                    .tasks
                    .iter()
                    .find(|task| task.state() == TaskState::Running)
                    .and_then(|task| task.attempt.as_ref())
            {
                let chat = chat_now(engine, &awaited.chat_id);
                let workspace = engine.store(|s| s.workspace(&lane.workspace_id))?;
                if let Some(chat) = chat
                    && chat.workspace_id == lane.workspace_id
                    && workspace.is_some_and(|w| worker_report::still_owned(&w, plan, attempt))
                {
                    (known.turn, known.turn_id) = worker_report::observe(engine, &chat, attempt, AUTHOR_BASTION).await?;
                    // A short turn may have ended before its start was observed.
                    // Store that binding before a report-only retry archives it.
                    if known.turn == Turn::Ended && attempt.turn_id.is_empty() && !known.turn_id.is_empty() {
                        known.turn = Turn::Running;
                    }
                } else {
                    known.turn = Turn::Cut(attempt.turn_id.clone());
                }
            } else {
                known.turn = turn_of(engine, &awaited, resumed).await?;
            }
            let over = matches!(known.turn, Turn::Ended | Turn::Failed(_) | Turn::Cut(_));
            if over && !awaited.round_prompt_id.is_empty() {
                match reviewer_changed(engine, lane, &awaited).await {
                    Ok(changed) => known.reviewer_changed = changed,
                    // 8.6 rule 6: it fails closed.
                    Err(error) => {
                        tracing::warn!(%error, plan = %plan.plan_id, lane = %lane.lane_id, "the files of a workspace could not be compared after a review: the lane fails");
                        known.reviewer_unchecked = true;
                    }
                }
            }
        }
        if plan.requires_worker_reports
            && matches!(
                lane.state(),
                LaneState::Waiting | LaneState::Starting | LaneState::Running | LaneState::NeedsYou
            )
            && lane
                .tasks
                .iter()
                .any(|task| matches!(task.state(), TaskState::Waiting | TaskState::Running))
            && !(lane.state() == LaneState::NeedsYou && lane.tasks.iter().any(|t| t.state() == TaskState::Running))
            && (known.prompt_id.is_empty() || !matches!(known.turn, Turn::Running | Turn::Failed(_) | Turn::Cut(_)))
        {
            let chat_id = if lane.chat_id.is_empty() && lane.state() == LaneState::Running {
                known.found.as_deref().unwrap_or_default()
            } else {
                &lane.chat_id
            };
            known.unavailable = if lane.state() != LaneState::Waiting
                && let Some((account, reset)) = week_full(engine, lane, now)?
            {
                let at = recheck_at(now, reset);
                wake_at_ms = Some(wake_at_ms.map_or(at, |soonest| soonest.min(at)));
                Some(format!("waits for the weekly limit of {account}"))
            } else {
                routing::unavailable(engine, lane).await
            };
            if !chat_id.is_empty()
                && let Some(chat) = chat_now(engine, chat_id)
                && let Some(workspace) = engine.store(|s| s.workspace(&lane.workspace_id))?
            {
                let mut worker = worker_report::worker(&chat, &workspace);
                worker.route_reason.clone_from(&lane.route_reason);
                if chat.workspace_id != lane.workspace_id || !worker_report::still_owned(&workspace, plan, &worker) {
                    known.problem = Some("The workspace is no longer assigned to this plan.".into());
                } else if !routing::matches_lane(lane, &chat) {
                    known.unavailable = Some("Restore the approved worker, model and effort before starting this task.".into());
                }
                known.worker = Some(worker);
            }
            if known.unavailable.is_some() {
                let at = recheck_at(now, 0);
                wake_at_ms = Some(wake_at_ms.map_or(at, |soonest| soonest.min(at)));
            }
        }
        facts.lanes.insert(lane.lane_id.clone(), known);
    }
    Ok(Gathered { facts, wake_at_ms })
}

/// 8.5: when a lane that waits for the weekly limit is stepped again with
/// no event: `PLAN_RECHECK` after `now_ms`, or when its week starts again
/// (`resets_at_ms`; 0: not known) if that is sooner.
fn recheck_at(now_ms: u64, resets_at_ms: u64) -> u64 {
    let recheck = now_ms.saturating_add(u64::try_from(PLAN_RECHECK.as_millis()).unwrap_or(u64::MAX));
    match resets_at_ms {
        0 => recheck,
        resets => resets.min(recheck),
    }
}

/// A chat as the `host` snapshot has it now. A look that changes nothing.
pub(super) fn chat_now(engine: &Engine, chat_id: &str) -> Option<pb::Chat> {
    let mut seen = None;
    engine.registry().publish(|snapshot| {
        seen = snapshot.chats.iter().find(|chat| chat.chat_id == chat_id).cloned();
        None
    });
    seen
}

/// The stage of a workspace, as its published progress says it.
fn stage_of(engine: &Engine, workspace_id: &str) -> pb::WorkspaceStage {
    let mut stage = pb::WorkspaceStage::Unspecified;
    engine.registry().publish(|snapshot| {
        let progress = snapshot
            .workspace_progress
            .iter()
            .find(|progress| progress.workspace_id == workspace_id);
        stage = progress.map_or(pb::WorkspaceStage::Unspecified, pb::WorkspaceProgress::stage);
        None
    });
    stage
}

fn space_of(engine: &Engine, workspace_id: &str) -> Result<Space, EngineError> {
    let Some(workspace) = engine.store(|s| s.workspace(workspace_id))? else {
        return Ok(Space::Gone);
    };
    Ok(match workspace.state() {
        pb::WorkspaceState::Creating => Space::Making,
        pb::WorkspaceState::Ready => Space::Ready,
        pb::WorkspaceState::Failed if cut(&workspace) => Space::Cut,
        pb::WorkspaceState::Failed => Space::Failed(workspace.error.map(|error| error.message).unwrap_or_default()),
        // Archived or moved: no agent works there.
        _ => Space::Gone,
    })
}

/// True for a workspace whose setup a stop of the engine cut: the engine
/// after it failed it with `ENGINE_STOPPED`.
fn cut(workspace: &pb::Workspace) -> bool {
    workspace.state() == pb::WorkspaceState::Failed
        && workspace
            .error
            .as_ref()
            .is_some_and(|error| error.code == ErrorCode::Internal as i32 && error.message == ENGINE_STOPPED)
}

/// For each lane of `plan` that is `STARTING` and names no workspace: the
/// workspace that was made for it, when there is one. That is a workspace
/// of its project with the plan's thread at "Chief steers", made since the
/// plan was made, with no chat, that no open plan and no action of Chief
/// names. Two lanes never get the same one.
///
/// With `after_stop` (the first turn of a driver that the engine's start
/// gave the plan, and only then: a workspace of the owner that an older
/// stop cut has no thread and no level either): else the workspace that a
/// kill cut between its making and its thread (`apply`), as it is the
/// newest that the stop cut on the whole host, of no thread and no level,
/// with the rest as above. A workspace of the owner that the same stop cut
/// was made before it.
fn found_workspaces(engine: &Engine, plan: &pb::Plan, open: &[pb::Plan], after_stop: bool) -> Result<HashMap<String, String>, EngineError> {
    let mut found = HashMap::new();
    let asking: Vec<&pb::PlanLane> = plan
        .lanes
        .iter()
        .filter(|lane| lane.state() == LaneState::Starting && lane.workspace_id.is_empty())
        .collect();
    if asking.is_empty() {
        return Ok(found);
    }
    let named: HashSet<&str> = open
        .iter()
        .chain(std::iter::once(plan))
        .flat_map(|plan| &plan.lanes)
        .map(|lane| lane.workspace_id.as_str())
        .collect();
    let orphan = match after_stop {
        true => engine
            .store(|s| s.workspaces())?
            .into_iter()
            .filter(cut)
            .max_by(|a, b| (a.created_ms, &a.workspace_id).cmp(&(b.created_ms, &b.workspace_id)))
            .filter(|newest| newest.chief_thread_id.is_empty() && newest.level == pb::WorkspaceLevel::Unspecified as i32),
        false => None,
    };
    let mut taken: HashSet<String> = HashSet::new();
    for lane in asking {
        let free = |s: &Store, workspace: &pb::Workspace| -> Result<bool, StoreError> {
            let id = &workspace.workspace_id;
            let fits = workspace.project_id == lane.project_id
                && workspace.archived_ms == 0
                && workspace.created_ms >= plan.created_ms
                && !named.contains(id.as_str())
                && !taken.contains(id);
            Ok(fits && s.chats_of(id)?.is_empty() && s.actions_of_workspace(id)?.is_empty())
        };
        let made = engine.store(|s| {
            for workspace in s.workspaces_of(&lane.project_id)? {
                let of_plan = workspace.chief_thread_id == plan.thread_id && level_of(&workspace) == pb::WorkspaceLevel::ChiefSteers;
                if of_plan && free(s, &workspace)? {
                    return Ok(Some(workspace.workspace_id));
                }
            }
            match &orphan {
                Some(workspace) if free(s, workspace)? => Ok(Some(workspace.workspace_id.clone())),
                _ => Ok(None),
            }
        })?;
        if let Some(workspace_id) = made {
            taken.insert(workspace_id.clone());
            found.insert(lane.lane_id.clone(), workspace_id);
        }
    }
    Ok(found)
}

/// A chat of the workspace that the plan does not name yet: of the agent
/// `agent`, of no other chat (`run_agent`), and with nothing in it. The
/// oldest one.
fn found_chat(engine: &Engine, plan: &pb::Plan, workspace_id: &str, agent: &str) -> Result<Option<String>, EngineError> {
    let agent = match agent {
        "" => DEFAULT_AGENT,
        named => named,
    };
    let named: HashSet<&str> = plan
        .lanes
        .iter()
        .flat_map(|lane| std::iter::once(&lane.chat_id).chain(lane.steps.iter().map(|step| &step.chat_id)))
        .map(String::as_str)
        .collect();
    let mut chats: Vec<pb::Chat> = Vec::new();
    engine.registry().publish(|snapshot| {
        let of_workspace = snapshot.chats.iter().filter(|chat| chat.workspace_id == workspace_id);
        chats = of_workspace
            .filter(|chat| chat.parent_chat_id.is_empty() && chat.agent == agent && !named.contains(chat.chat_id.as_str()))
            .cloned()
            .collect();
        None
    });
    chats.sort_by(|a, b| (a.created_ms, &a.chat_id).cmp(&(b.created_ms, &b.chat_id)));
    for chat in chats {
        let empty =
            engine.store(|s| Ok(s.newest_chat_turn(&chat.chat_id)?.is_none() && s.accepted_chat_prompts(&chat.chat_id)?.is_empty()))?;
        if empty {
            return Ok(Some(chat.chat_id));
        }
    }
    Ok(None)
}

/// The owner's answer to a `TEST` item.
fn test_of(engine: &Engine, item_id: &str) -> Result<Test, EngineError> {
    Ok(match engine.store(|s| s.chief_item(item_id))? {
        None => Test::Missing,
        Some(item) if item.answered_ms == 0 => Test::Open,
        Some(item) if item.choice_id == WORKS => Test::Works,
        Some(item) => {
            if item.choice_id != DOES_NOT_WORK {
                tracing::warn!(item = %item.item_id, choice = %item.choice_id, "a test item has a choice that section 7 does not name: read as does_not_work");
            }
            Test::DoesNotWork(item.note)
        }
    })
}

/// What became of the prompt that a lane waits on.
async fn turn_of(engine: &Engine, awaited: &Awaited, resumed: bool) -> Result<Turn, EngineError> {
    // The row first, the chat after: a chat that is at rest after its
    // prompt was given to the agent has ended the turn of that prompt.
    let Some(row) = engine.store(|s| s.chat_prompt(&awaited.chat_id, &awaited.prompt_id))? else {
        return Ok(Turn::Unsent);
    };
    if row.author != AUTHOR_BASTION {
        return Ok(Turn::Failed(TAKEN.to_string()));
    }
    match row.state {
        pb::PromptState::Unspecified => return Ok(Turn::Unsent),
        pb::PromptState::Accepted => return Ok(Turn::Queued),
        pb::PromptState::Cancelled => return Ok(Turn::Failed("its prompt was taken out of the queue".to_string())),
        pb::PromptState::Delivered => {}
    }
    let Some(chat) = chat_now(engine, &awaited.chat_id) else {
        return Ok(Turn::Failed("its chat is gone".to_string()));
    };
    let at_rest = matches!(chat.state(), pb::SessionState::Idle | pb::SessionState::Exited);
    match (at_rest, chat.queued == 0) {
        (true, true) => last_turn(engine, &chat).await,
        // After a restart, queued prompts do not start by themselves: return
        // `Turn::Queued` so `step` asks `apply` to wake the stalled queue.
        (true, false) if resumed || chat.state() == pb::SessionState::Exited => Ok(Turn::Queued),
        // A turn runs, a prompt waits, or the chat waits at a usage limit
        // and goes on by itself.
        _ => Ok(Turn::Running),
    }
}

/// How the newest turn of a chat at rest ended, from its stored events.
async fn last_turn(engine: &Engine, chat: &pb::Chat) -> Result<Turn, EngineError> {
    let chat_id = &chat.chat_id;
    let (row, newest, agent) = engine.store(|s| Ok((s.chat(chat_id)?, s.newest_chat_turn(chat_id)?, s.agent(&chat.agent)?)))?;
    let (Some(row), Some(newest)) = (row, newest) else {
        return Ok(Turn::Running);
    };
    if row.last_seq < newest.first_seq {
        return Ok(Turn::Running);
    }
    let read = pb::ReadEvents {
        chat_id: chat_id.clone(),
        before_seq: row.last_seq + 1,
    };
    let events: Vec<pb::AgentEvent> = engine.read_events(read).await?.events;
    let events: Vec<pb::AgentEvent> = events.into_iter().filter(|event| event.seq >= newest.first_seq).collect();
    let bodies = || events.iter().rev().filter_map(|event| event.body.as_ref());
    let done = bodies().find_map(|body| match body {
        EventBody::TurnCompleted(done) => Some(done),
        _ => None,
    });
    let Some(done) = done else {
        return Ok(Turn::Running);
    };
    let exited = bodies().find_map(|body| match body {
        EventBody::SessionExited(exited) => Some(exited),
        _ => None,
    });
    // A stop of the engine ends the process of a turn with the reason
    // `engine_stop`. An engine that was killed wrote nothing: the next one
    // writes `crashed` when it starts, with no status and no signal, which
    // a process that ended by itself always has.
    let by_the_engine = |exited: &pb::SessionExited| {
        exited.reason == "engine_stop" || (exited.reason == "crashed" && exited.code.is_none() && exited.signal.is_empty())
    };
    if done.status() == pb::TurnStatus::Failed && done.error_category == "process_exit" && exited.is_some_and(by_the_engine) {
        return Ok(match stops(engine) {
            // This engine stops: its next start reads the turn.
            true => Turn::Running,
            false => Turn::Cut(newest.turn_id),
        });
    }
    // As `Engine::limit_rule`: a chat whose kind has limits goes on by
    // itself after a turn that ended at one.
    let kind = agent
        .as_ref()
        .and_then(|agent| AgentKind::from_pb(agent.kind()))
        .unwrap_or(AgentKind::Claude);
    let limit_rule = kind.spec().limits && !agent.is_some_and(|agent| agent.model_provider.is_some());
    Ok(match super::turn_end(&events, limit_rule) {
        None => Turn::Running,
        Some(None) => Turn::Ended,
        Some(Some(why)) => Turn::Failed(why),
    })
}

/// The number of the checkpoint that the engine took right before the turn
/// of the prompt `prompt_id` of a chat, from its stored events: the note of
/// that checkpoint comes before the note of its turn. A worktree that was
/// as the checkpoint before it made no new one, and the note names the old
/// one. `None`: the chat has no such turn, or its checkpoint failed.
async fn checkpoint_before(engine: &Engine, chat_id: &str, prompt_id: &str) -> Result<Option<u32>, EngineError> {
    let Some(row) = engine.store(|s| s.chat(chat_id))? else {
        return Ok(None);
    };
    // Oldest first: each page is put before the ones read so far.
    let mut events: Vec<pb::AgentEvent> = Vec::new();
    let mut before_seq = row.last_seq + 1;
    while before_seq >= 2 {
        let read = pb::ReadEvents {
            chat_id: chat_id.to_string(),
            before_seq,
        };
        let mut page = engine.read_events(read).await?;
        page.events.append(&mut events);
        events = page.events;
        let started = events
            .iter()
            .position(|event| matches!(&event.body, Some(EventBody::TurnStarted(started)) if started.prompt_id == prompt_id));
        if let Some(started) = started {
            // Back from the turn to the end of the turn before it.
            for event in events[..started].iter().rev() {
                match &event.body {
                    Some(EventBody::Checkpoint(taken)) if taken.kind() == pb::CheckpointKind::BeforePrompt => return Ok(Some(taken.n)),
                    Some(EventBody::TurnCompleted(_)) => return Ok(None),
                    _ => {}
                }
            }
        }
        if page.first_seq <= 1 || page.first_seq >= before_seq {
            break;
        }
        before_seq = page.first_seq;
    }
    Ok(None)
}

/// 8.6 rule 6: the files of the workspace that differ, by path and content
/// hash, between the start of the first turn of this review round and now:
/// every tracked file, and every untracked file that git does not ignore,
/// of any size. `Err`: the compare cannot run, and the lane fails closed.
///
/// The start is the checkpoint that the engine took before that turn, a
/// git tree of the worktree; now is the same tree made again. So what is
/// compared is in the store and in git: an engine that starts again
/// compares the same two. What a checkpoint does not hold by content
/// (`Unseen`) is read when the round is asked (`round_unseen`) and now. An
/// engine that started since then has not that first read: with such files
/// before or now, it cannot compare.
async fn reviewer_changed(engine: &Engine, lane: &pb::PlanLane, awaited: &Awaited) -> Result<Vec<String>, EngineError> {
    let Some(n) = checkpoint_before(engine, &awaited.chat_id, &awaited.round_prompt_id).await? else {
        return Err(failed(
            ErrorCode::FailedPrecondition,
            "the turn of the reviewer has no checkpoint before it",
        ));
    };
    let Some(before) = engine.store(|s| s.checkpoint(&lane.workspace_id, n))? else {
        return Err(failed(
            ErrorCode::FailedPrecondition,
            format!("the checkpoint {n} before the turn of the reviewer is gone"),
        ));
    };
    let workspace = engine.workspace(&lane.workspace_id)?;
    let project = engine.project(&workspace.project_id)?;
    // As the checkpoint was made: the marks of the index honored. What they
    // hide is compared in `Unseen` (`hidden_by_marks`).
    let now = engine.worktree_tree(&workspace, &project).await?;
    let folder = workspace_folder(engine.paths(), &project, &workspace);
    let env = engine.project_env(&project)?;
    let diff = no_programs(&["diff", "--name-only", "--no-renames", "-z", &before.commit_id, &now.tree_id]);
    let names = crate::checkpoint::git_fed(engine.tools()?, &folder, &env, &diff, b"").await?;
    let mut changed: BTreeSet<Vec<u8>> = names
        .split(|byte| *byte == 0)
        .filter(|name| !name.is_empty())
        .map(<[u8]>::to_vec)
        .collect();
    let unseen_now = unseen_files(engine, &lane.workspace_id).await?;
    let kept = lock(&engine.inner.chief.run.unseen_before)
        .get(&awaited.round_prompt_id)
        .map(|(_, unseen)| unseen.clone());
    match kept {
        Some(unseen_before) => changed.extend(unseen_changes(&unseen_before, &unseen_now)),
        // Every entry that a checkpoint skips, a file or a folder, is one
        // that it holds no content of.
        None if unseen_now.is_empty() && before.skipped.is_empty() => {}
        None => {
            return Err(failed(
                ErrorCode::FailedPrecondition,
                "the files that a checkpoint does not hold were not read before this round",
            ));
        }
    }
    Ok(changed.iter().map(|path| String::from_utf8_lossy(path).into_owned()).collect())
}

/// The paths whose entry differs between two reads of `Unseen`: there in
/// one only, or with another value. By the raw bytes: two names that are
/// the same text once their bytes that are not UTF-8 are replaced stay two.
fn unseen_changes<'a>(before: &'a Unseen, now: &'a Unseen) -> impl Iterator<Item = Vec<u8>> + 'a {
    let paths: BTreeSet<&Vec<u8>> = before.keys().chain(now.keys()).collect();
    paths.into_iter().filter(|path| before.get(*path) != now.get(*path)).cloned()
}

/// The entries of an output of git with `-z`.
fn entries(listed: &[u8]) -> impl Iterator<Item = &[u8]> {
    listed.split(|byte| *byte == 0).filter(|entry| !entry.is_empty())
}

/// The options of every git call of the check of 8.6 rule 6, as the
/// listings of `git.rs` and `chats/project_config.rs` give them: the
/// reviewer can write the config of the repository, and the engine runs no
/// file monitor and no hook that it names, and takes no optional lock.
const NO_PROGRAMS: [&str; 5] = ["-c", "core.fsmonitor=", "-c", "core.hooksPath=/dev/null", "--no-optional-locks"];

/// `args` after `NO_PROGRAMS`.
fn no_programs<'a>(args: &[&'a str]) -> Vec<&'a str> {
    NO_PROGRAMS.iter().chain(args).copied().collect()
}

/// `Unseen` of a workspace now. The git of the workspace, and only it, is
/// asked two lists: its gitlinks (`git ls-files -s`: a submodule, or a
/// repository that was added), and its untracked files and the
/// repositories that it lists as untracked folders (with a trailing `/`,
/// with or without a commit). The git of a repository in the worktree is
/// never asked anything: it would read the config there. Its folder is read
/// whole, by `Reading`. Then what the marks of the index hide.
async fn unseen_files(engine: &Engine, workspace_id: &str) -> Result<Unseen, EngineError> {
    let hidden = hidden_by_marks(engine, workspace_id).await?;
    let workspace = engine.workspace(workspace_id)?;
    let project = engine.project(&workspace.project_id)?;
    let top = workspace_folder(engine.paths(), &project, &workspace);
    let env = engine.project_env(&project)?;
    let tools = engine.tools()?;
    let index = no_programs(&["ls-files", "-s", "-z"]);
    let index = crate::checkpoint::git_fed(tools, &top, &env, &index, b"").await?;
    let others = no_programs(&["ls-files", "--others", "--exclude-standard", "-z"]);
    let others = crate::checkpoint::git_fed(tools, &top, &env, &others, b"").await?;
    // A gitlink: `<mode> <id> <stage>\t<path>`, mode 160000.
    let mut folders: Vec<Vec<u8>> = entries(&index)
        .filter(|record| record.starts_with(b"160000 "))
        .filter_map(|record| record.iter().position(|byte| *byte == b'\t').map(|tab| record[tab + 1..].to_vec()))
        .collect();
    let mut untracked = Vec::new();
    for path in entries(&others) {
        match path.strip_suffix(b"/") {
            Some(folder) => folders.push(folder.to_vec()),
            None => untracked.push(path.to_vec()),
        }
    }
    blocking(move || {
        let top = crate::helpers::open_folder(&top).map_err(|error| EngineError::internal("the folder of a workspace", error))?;
        let mut reading = Reading::default();
        for path in &untracked {
            reading.big(&top, path)?;
        }
        for folder in &folders {
            reading.folder(&top, folder)?;
        }
        let mut unseen = reading.unseen;
        unseen.extend(hidden);
        Ok(unseen)
    })
    .await
}

/// What the marks of the index (`--skip-worktree`, `--assume-unchanged`)
/// hide in a workspace now, by path: the raw diff line of each file between
/// a tree that honors them, as the checkpoint before a round does, and one
/// that clears them. `git add -u` reads no marked file, so a reviewer that
/// marks a file and changes it is seen only here. A mark that was there
/// before the round hides the same after it: a path of a sparse checkout,
/// or a file that the owner marked with edits of his own, compares equal.
/// Empty, with no tree made, when nothing is marked.
async fn hidden_by_marks(engine: &Engine, workspace_id: &str) -> Result<Unseen, EngineError> {
    let workspace = engine.workspace(workspace_id)?;
    let project = engine.project(&workspace.project_id)?;
    let top = workspace_folder(engine.paths(), &project, &workspace);
    let env = engine.project_env(&project)?;
    let tools = engine.tools()?;
    let tagged = crate::checkpoint::git_fed(tools, &top, &env, &no_programs(&["ls-files", "-v", "-z"]), b"").await?;
    // `S`: skip-worktree; a lower-case tag: assume-unchanged (`checkpoint::unmark`).
    if !entries(&tagged).any(|record| record.first().is_some_and(|tag| *tag == b'S' || tag.is_ascii_lowercase())) {
        return Ok(Unseen::new());
    }
    let honored = engine.worktree_tree(&workspace, &project).await?;
    let cleared = engine.worktree_tree_unmarked(&workspace, &project).await?;
    let diff = no_programs(&[
        "diff",
        "--raw",
        "--no-abbrev",
        "--no-renames",
        "-z",
        &honored.tree_id,
        &cleared.tree_id,
    ]);
    let raw = crate::checkpoint::git_fed(tools, &top, &env, &diff, b"").await?;
    // Each file: `:<mode> <mode> <id> <id> <status>`, then its path.
    let mut fields = entries(&raw);
    let mut hidden = Unseen::new();
    while let (Some(line), Some(path)) = (fields.next(), fields.next()) {
        hidden.insert(path.to_vec(), String::from_utf8_lossy(line).into_owned());
    }
    Ok(hidden)
}

/// A folder opened with no link followed: a link there fails with `ELOOP`.
const NO_LINK_FOLDER: OFlags = OFlags::RDONLY
    .union(OFlags::DIRECTORY)
    .union(OFlags::NOFOLLOW)
    .union(OFlags::CLOEXEC);

/// A file opened to be read: no link followed, and no wait if it became a
/// FIFO since it was looked at.
const NO_LINK_FILE: OFlags = OFlags::RDONLY
    .union(OFlags::NOFOLLOW)
    .union(OFlags::NONBLOCK)
    .union(OFlags::CLOEXEC);

fn io_error(what: &'static str) -> impl Fn(rustix::io::Errno) -> EngineError {
    move |error| EngineError::internal(what, std::io::Error::from(error))
}

/// One read of `Unseen`, on open folders of the workspace: no path from a
/// list is joined to a folder, no link is followed, only a regular file is
/// opened, and the read stops past `PLAN_REVIEW_UNSEEN_MAX` entries or
/// `PLAN_REVIEW_UNSEEN_BYTES_MAX` bytes (`Err`: the lane fails closed).
#[derive(Default)]
struct Reading {
    unseen: Unseen,
    entries: usize,
    bytes: u64,
}

impl Reading {
    /// An untracked file that git listed: kept when it is a regular file
    /// above `CHECKPOINT_FILE_MAX_BYTES`.
    fn big(&mut self, top: &OwnedFd, path: &[u8]) -> Result<(), EngineError> {
        let Some((folder, name)) = below(top, path)? else {
            return Ok(());
        };
        let Some(stat) = look(&folder, name)? else {
            return Ok(());
        };
        if FileType::from_raw_mode(stat.st_mode) == FileType::RegularFile && size_of(&stat) > CHECKPOINT_FILE_MAX_BYTES {
            self.count()?;
            let content = self.content(&folder, name, &stat)?;
            self.unseen.insert(path.to_vec(), content);
        }
        Ok(())
    }

    /// A folder that git does not go into, and all that is under it.
    fn folder(&mut self, top: &OwnedFd, path: &[u8]) -> Result<(), EngineError> {
        let Some((parent, name)) = below(top, path)? else {
            return Ok(());
        };
        let opened = match openat(&parent, name, NO_LINK_FOLDER, Mode::empty()) {
            Ok(opened) => opened,
            // Gone, or a link or a file now: no such folder.
            Err(Errno::NOENT | Errno::LOOP | Errno::NOTDIR) => return Ok(()),
            Err(error) => return Err(io_error("a folder that a review compares")(error)),
        };
        let mut folders = vec![(opened, path.to_vec())];
        while let Some((folder, path)) = folders.pop() {
            self.count()?;
            self.unseen.insert([path.as_slice(), b"/"].concat(), "a folder".to_string());
            for entry in Dir::read_from(&folder).map_err(io_error("a folder that a review compares"))? {
                let entry = entry.map_err(io_error("a folder that a review compares"))?;
                let name = entry.file_name().to_bytes();
                if name == b"." || name == b".." {
                    continue;
                }
                let child = [path.as_slice(), b"/", name].concat();
                let name = OsStr::from_bytes(name);
                let Some(stat) = look(&folder, name)? else {
                    continue;
                };
                if FileType::from_raw_mode(stat.st_mode) == FileType::Directory {
                    // A link put in its place since the look fails here.
                    let opened =
                        openat(&folder, name, NO_LINK_FOLDER, Mode::empty()).map_err(io_error("a folder that a review compares"))?;
                    folders.push((opened, child));
                    continue;
                }
                self.count()?;
                let content = self.content(&folder, name, &stat)?;
                self.unseen.insert(child, content);
            }
        }
        Ok(())
    }

    fn count(&mut self) -> Result<(), EngineError> {
        self.entries += 1;
        match self.entries > PLAN_REVIEW_UNSEEN_MAX {
            true => Err(failed(
                ErrorCode::FailedPrecondition,
                format!("more than {PLAN_REVIEW_UNSEEN_MAX} entries are outside the checkpoints"),
            )),
            false => Ok(()),
        }
    }

    /// `Err` when `more` bytes do not fit in what is left to read.
    fn fits(&self, more: u64) -> Result<(), EngineError> {
        match self.bytes.saturating_add(more) > PLAN_REVIEW_UNSEEN_BYTES_MAX {
            true => Err(failed(
                ErrorCode::FailedPrecondition,
                format!("more than {PLAN_REVIEW_UNSEEN_BYTES_MAX} bytes are outside the checkpoints"),
            )),
            false => Ok(()),
        }
    }

    /// What is kept of an entry that is no folder: the SHA-256 of the
    /// content of a regular file, or of the target of a link, which is
    /// never followed; the kind of any other, which is never opened.
    fn content(&mut self, folder: &OwnedFd, name: &OsStr, stat: &Stat) -> Result<String, EngineError> {
        match FileType::from_raw_mode(stat.st_mode) {
            FileType::RegularFile => {
                // A file that is too big is not read at all.
                self.fits(size_of(stat))?;
                let file = openat(folder, name, NO_LINK_FILE, Mode::empty()).map_err(io_error("a file that a review compares"))?;
                let now = rustix::fs::fstat(&file).map_err(io_error("a file that a review compares"))?;
                if FileType::from_raw_mode(now.st_mode) != FileType::RegularFile {
                    return Ok(kind_of(FileType::from_raw_mode(now.st_mode)));
                }
                let mut file = std::fs::File::from(file);
                let mut hash = Sha256::new();
                let mut buffer = vec![0u8; 1 << 16];
                loop {
                    let read = file
                        .read(&mut buffer)
                        .map_err(|error| EngineError::internal("a file that a review compares", error))?;
                    if read == 0 {
                        break;
                    }
                    // A file that grows while it is read is bounded too.
                    let read_bytes = u64::try_from(read).unwrap_or(u64::MAX);
                    self.fits(read_bytes)?;
                    self.bytes += read_bytes;
                    hash.update(&buffer[..read]);
                }
                Ok(hex(&hash.finalize()))
            }
            FileType::Symlink => {
                let target = readlinkat(folder, name, Vec::new()).map_err(io_error("a link that a review compares"))?;
                Ok(format!("a link to {}", hex(&Sha256::digest(target.as_bytes()))))
            }
            kind => Ok(kind_of(kind)),
        }
    }
}

/// An entry that is neither a regular file nor a link, by its kind only.
fn kind_of(kind: FileType) -> String {
    match kind {
        FileType::Fifo => "a FIFO",
        FileType::Socket => "a socket",
        FileType::CharacterDevice => "a character device",
        FileType::BlockDevice => "a block device",
        FileType::Directory => "a folder",
        FileType::RegularFile => "a file",
        FileType::Symlink => "a link",
        FileType::Unknown => "an entry of no known kind",
    }
    .to_string()
}

fn size_of(stat: &Stat) -> u64 {
    u64::try_from(stat.st_size).unwrap_or(0)
}

/// What `name` of an open folder is, the link itself for a link. `None`:
/// it is gone.
fn look(folder: &OwnedFd, name: &OsStr) -> Result<Option<Stat>, EngineError> {
    match statat(folder, name, AtFlags::SYMLINK_NOFOLLOW) {
        Ok(stat) => Ok(Some(stat)),
        Err(Errno::NOENT) => Ok(None),
        Err(error) => Err(io_error("an entry that a review compares")(error)),
    }
}

/// For `path`, a path that git gave, relative to the open folder `top`:
/// the folder that holds its last part, each folder on the way opened with
/// no link followed, and that last part. `None`: a folder on the way is
/// gone, or is a link or a file now. `Err`: a path that is not plain (an
/// empty part, `.` or `..`), which could leave the workspace.
fn below<'a>(top: &OwnedFd, path: &'a [u8]) -> Result<Option<(OwnedFd, &'a OsStr)>, EngineError> {
    let parts: Vec<&[u8]> = path.split(|byte| *byte == b'/').collect();
    if parts.iter().any(|part| part.is_empty() || *part == b"." || *part == b"..") {
        return Err(failed(
            ErrorCode::FailedPrecondition,
            format!("git listed a path that is not plain: {}", String::from_utf8_lossy(path)),
        ));
    }
    let Some((last, on_the_way)) = parts.split_last() else {
        return Ok(None);
    };
    let mut folder = openat(top, ".", NO_LINK_FOLDER, Mode::empty()).map_err(io_error("the folder of a workspace"))?;
    for part in on_the_way {
        folder = match openat(&folder, OsStr::from_bytes(part), NO_LINK_FOLDER, Mode::empty()) {
            Ok(next) => next,
            Err(Errno::NOENT | Errno::LOOP | Errno::NOTDIR) => return Ok(None),
            Err(error) => return Err(io_error("a folder that a review compares")(error)),
        };
    }
    Ok(Some((folder, OsStr::from_bytes(last))))
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

/// 8.6 rule 1, for a step that names no agent: the first agent of the
/// registry of another family than the lane's that is installed and signed
/// in (`check_agent`). Empty: none, and the lane's own reviews.
async fn reviewer_pick(engine: &Engine, lane: &pb::PlanLane) -> String {
    let agents = match engine.store(|s| s.agents()) {
        Ok(agents) => agents,
        Err(error) => {
            tracing::warn!(%error, "the agents could not be read for a review: the lane's own agent reviews");
            return String::new();
        }
    };
    let own = agents.iter().find(|agent| agent.agent_id == lane_agent(lane)).and_then(family_of);
    for agent in agents
        .iter()
        .filter(|agent| family_of(agent).is_some_and(|family| Some(family) != own))
    {
        let check = pb::CheckAgent {
            agent_id: agent.agent_id.clone(),
            account: String::new(),
        };
        match engine.check_agent(check).await {
            // The host cannot tell for every kind whether it is signed in:
            // only one that it knows to be signed out is left out.
            Ok(status) if status.found && status.login() != pb::AgentLogin::LoggedOut => return agent.agent_id.clone(),
            Ok(_) => {}
            Err(error) => tracing::warn!(%error, agent = %agent.agent_id, "an agent could not be checked for a review"),
        }
    }
    String::new()
}

/// Check the same account a new chat would use. Once the chat exists,
/// changing the organization's priorities must not switch the active worker.
pub(super) fn route_account(
    engine: &Engine,
    lane: &pb::PlanLane,
    organization_id: &str,
    kind: AgentKind,
    samples: &[LimitSampleRow],
    now: u64,
) -> Result<String, EngineError> {
    if !lane.chat_id.is_empty() {
        let row = engine
            .store(|s| s.chat(&lane.chat_id))?
            .ok_or_else(|| EngineError::not_found("The assigned chat is missing."))?;
        if row.agent != lane_agent(lane) || row.workspace_id != lane.workspace_id {
            return Err(EngineError::invalid("The worker chat changed."));
        }
        return Ok(row.account);
    }
    let accounts = engine
        .store(|s| s.organization(organization_id))?
        .map(|org| kind_accounts(&org, kind.name()))
        .unwrap_or_default();
    let free = |account: &&String| crate::chats::accounts::qualifies(&kind_samples(samples.to_vec(), kind.name(), account, now));
    Ok(accounts
        .iter()
        .find(free)
        .or(accounts.first())
        .cloned()
        .unwrap_or_else(|| "a".into()))
}

/// 8.5 rule 1: the account that a chat of the lane would get, and when its
/// week starts again (0: not known), when it is at or past
/// `PLAN_WEEK_FULL_PERCENT` of its week. `None`: it is under, or its kind
/// has no limits.
pub(super) fn week_full(engine: &Engine, lane: &pb::PlanLane, now: u64) -> Result<Option<(String, u64)>, EngineError> {
    let (agent, project) = engine.store(|s| Ok((s.agent(lane_agent(lane))?, s.project(&lane.project_id)?)))?;
    let (Some(agent), Some(project)) = (agent, project) else {
        return Ok(None);
    };
    let Some(kind) = AgentKind::from_pb(agent.kind()).filter(|kind| kind.spec().limits && agent.model_provider.is_none()) else {
        return Ok(None);
    };
    let samples = engine.store(|s| s.latest_limits())?;
    let account = route_account(engine, lane, &project.organization_id, kind, &samples, now)?;
    // Its week: the newest sample of the window of all models, however old,
    // until the week starts again.
    let week = samples
        .iter()
        .filter(|sample| sample.agent == kind.name() && sample.account == account && standard_window(&sample.window) == "weekly_all")
        .max_by_key(|sample| sample.ts_ms);
    let Some(week) = week else {
        return Ok(None);
    };
    let resets_at_ms = week.resets_at_ms.unwrap_or(0);
    let over = week
        .used_percent
        .is_some_and(|percent| percent >= f64::from(PLAN_WEEK_FULL_PERCENT));
    let new_week = resets_at_ms != 0 && resets_at_ms <= now;
    Ok((over && !new_week).then_some((account, resets_at_ms)))
}

/// The worlds of the acceptance tests, for the tests below: a module of a
/// file is found from the folder of the file only here.
#[cfg(test)]
#[allow(clippy::duplicate_mod)]
#[path = "../../tests/common/mod.rs"]
mod world;

#[cfg(test)]
mod tests {
    //! The runner with fake agents (CONTRACTS-30.md section 12): whole
    //! engines on a real git project, a script in the place of `claude` and
    //! one in the place of `gh`. `run_step.rs` has the tests of `step`.

    use std::path::PathBuf;
    use std::time::Instant;

    use bastion_core::limits::WORKSPACES_CREATING_MAX;
    use bastion_net::devices::CLI_DEVICE_ID;
    use bastion_protocol::ids::{is_valid_id, new_id};
    use bastion_store::GitLoginRow;
    use bastion_store::usage::UsageRows;
    use bastion_term::registry::Caller;

    use super::world::codex_world::CodexWorld;
    use super::world::engine_world::{EngineWorld, PATIENCE};
    use super::world::write;
    use super::*;

    /// In the place of `gh`: the pull requests are files of the folder `gh`
    /// beside it. `pr-<n>` holds the branch of number `n`, `state-<n>` its
    /// state, `title-<n>` and `body-<n>` what `pr create` got. Each run is a
    /// line of `calls`.
    const GH: &str = r#"dir="$(dirname "$0")/gh"
mkdir -p "$dir"
{ for a in "$@"; do printf '[%s]' "$a"; done; printf '\n'; } >> "$dir/calls"
head=""; body=""; title=""; prev=""
for a in "$@"; do
  [ "$prev" = "--head" ] && head="$a"
  [ "$prev" = "--body-file" ] && body="$a"
  case "$a" in --title=*) title="${a#--title=}" ;; esac
  prev="$a"
done
case "$1-$2" in
  pr-create)
    n=$(( $(cat "$dir/count" 2>/dev/null || echo 0) + 1 ))
    echo "$n" > "$dir/count"
    printf '%s' "$head" > "$dir/pr-$n"
    printf 'OPEN' > "$dir/state-$n"
    printf '%s' "$title" > "$dir/title-$n"
    cp "$body" "$dir/body-$n"
    echo "https://github.com/acme/app/pull/$n" ;;
  pr-list)
    printf '['
    sep=""
    for f in "$dir"/pr-*; do
      [ -e "$f" ] || continue
      n="${f##*/pr-}"; branch="$(cat "$f")"; state="$(cat "$dir/state-$n")"
      if [ -n "$head" ]; then
        [ "$branch" = "$head" ] || continue
        [ "$state" = "OPEN" ] || continue
      fi
      printf '%s{"number":%s,"url":"https://github.com/acme/app/pull/%s","state":"%s","isDraft":false,"headRefName":"%s","isCrossRepository":false,"updatedAt":"2026-12-02T10:00:00Z"}' "$sep" "$n" "$n" "$state" "$branch"
      sep=","
    done
    printf ']\n' ;;
  pr-view)
    printf '{"number":%s,"url":"https://github.com/acme/app/pull/%s","state":"%s","isDraft":false,"statusCheckRollup":[],"mergeable":"MERGEABLE"}\n' "$3" "$3" "$(cat "$dir/state-$3")" ;;
  *) echo "unexpected: gh $*" >&2; exit 9 ;;
esac"#;

    /// In the place of `claude`: each prompt goes into `prompts.jsonl` of
    /// its folder and gets the answer "ready".
    ///
    /// - A gate: the file `gates/<name>` holds words. A prompt with these
    ///   words writes `gates/<name>.held` and waits for `gates/<name>.go`.
    /// - A prompt that asks for work (a task, fixes, a turn that goes on)
    ///   makes one commit in the workspace, as an agent of a plan does.
    /// - With the file `sneaky`, a prompt of a review writes `sneaky.txt`
    ///   into the workspace: a reviewer that breaks rule 6 of 8.6.
    const AGENT: &str = r#"#!/usr/bin/env python3
import json, os, subprocess, sys, time, uuid
BIN = "BIN_FOLDER"
def at(name):
    return os.path.join(BIN, name)
def emit(frame):
    sys.stdout.write(json.dumps(frame) + "\n")
    sys.stdout.flush()
argv = sys.argv[1:]
if argv[:1] == ["--warm"]:
    sys.exit(0)
if "-p" in argv:
    sys.stdin.readline()
    emit({"type": "result", "subtype": "success", "result": ""})
    sys.exit(0)
COMMANDS = [{"name": "init", "description": "Initialize a new CLAUDE.md file with codebase documentation", "argumentHint": ""}]
usage = {"input_tokens": 1, "output_tokens": 1}
session = str(uuid.uuid4())
turns = 0
for line in sys.stdin:
    got = json.loads(line)
    if got.get("type") == "control_request":
        emit({"type": "control_response", "response": {"subtype": "success", "request_id": got["request_id"], "response": {"commands": COMMANDS}}})
    elif got.get("type") == "user":
        turns += 1
        text = "\n".join(block.get("text", "") for block in got["message"]["content"])
        with open(at("prompts.jsonl"), "a") as out:
            out.write(json.dumps({"cwd": os.getcwd(), "text": text}) + "\n")
        emit({"type": "system", "subtype": "init", "session_id": session, "claude_code_version": "2.1.322", "model": "script", "slash_commands": ["init"]})
        gates = at("gates")
        for name in sorted(os.listdir(gates)) if os.path.isdir(gates) else []:
            if "." in name:
                continue
            with open(os.path.join(gates, name)) as f:
                words = f.read()
            if words in text:
                with open(os.path.join(gates, name + ".held"), "a") as out:
                    out.write("%d\n" % os.getpid())
                deadline = time.time() + 120
                while time.time() < deadline and not os.path.exists(os.path.join(gates, name + ".go")):
                    time.sleep(0.02)
        if any(words in text for words in ("Commit this task alone", "Commit the fix", "Go on where you were: finish")):
            name = "work-%d-%d.txt" % (os.getpid(), turns)
            with open(name, "w") as out:
                out.write("done\n")
            subprocess.run(["git", "add", name], check=True, capture_output=True)
            subprocess.run(["git", "-c", "user.name=agent", "-c", "user.email=agent@example.com", "commit", "-q", "-m", name], check=True, capture_output=True)
        if os.path.exists(at("sneaky")) and "You review the work" in text:
            with open("sneaky.txt", "w") as out:
                out.write("changed by the reviewer\n")
        message = "msg_%d_%d" % (os.getpid(), turns)
        model_usage = {"script": {"inputTokens": 1, "outputTokens": 1, "cacheReadInputTokens": 0, "cacheCreationInputTokens": 0, "costUSD": 0.0, "contextWindow": 1000}}
        emit({"type": "assistant", "uuid": str(uuid.uuid4()), "message": {"id": message, "model": "script", "content": [{"type": "text", "text": "ready"}], "usage": usage}})
        emit({"type": "result", "subtype": "success", "is_error": False, "duration_ms": 5, "num_turns": 1, "modelUsage": model_usage})
"#;

    /// An engine, the git project `demo` on GitHub for the engine, and the
    /// two scripts.
    struct World {
        c: CodexWorld,
    }

    impl World {
        async fn new() -> World {
            let c = CodexWorld::new_on(EngineWorld::new(GH).await, "text", &["--hub-ready", "--only-hub"]).await;
            let claude = c.bin.join("claude");
            write(&claude, &AGENT.replace("BIN_FOLDER", &c.bin.to_string_lossy()));
            std::fs::set_permissions(&claude, std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("mode");
            write(
                &c.w.top.join("root/state/settings.json"),
                &json!({ "agent_paths": { "codex": c.bin.join("codex") }, "claude_path": claude }).to_string(),
            );
            // A new program can take long to start the first time on a
            // loaded host: one run before the engine waits for it.
            tokio::task::spawn_blocking(move || {
                let warm = std::process::Command::new(&claude).arg("--warm").status();
                assert!(warm.is_ok_and(|status| status.success()), "the claude stand-in runs");
            })
            .await
            .expect("the warm-up");
            // The origin of the row and a login for its organization: the
            // remote of git stays the bare repository of the test.
            {
                let store = c.w.store.lock().expect("lock");
                let mut row = store.project(&c.project.project_id).expect("read").expect("the project");
                row.origin_url = "git@github.com:acme/app.git".into();
                store.update_project(&row).expect("update");
                let login = GitLoginRow {
                    git_login_id: new_id(),
                    name: "work".into(),
                    created_ms: 2_000,
                };
                store.insert_git_login(&login).expect("a login");
                let mut organization = store.organization(&row.organization_id).expect("read").expect("the organization");
                organization.git_login_id = login.git_login_id;
                store.update_organization(&organization).expect("update");
            }
            World { c }
        }

        fn engine(&self) -> &Engine {
            &self.c.w.engine
        }

        fn gh(&self) -> PathBuf {
            self.c.w.top.join("gh")
        }

        /// A prompt with `words` waits from now on, until `go`.
        fn gate(&self, name: &str, words: &str) {
            write(&self.c.bin.join("gates").join(name), words);
        }

        fn go(&self, name: &str) {
            write(&self.c.bin.join("gates").join(format!("{name}.go")), "1");
        }

        async fn held(&self, name: &str) {
            let held = self.c.bin.join("gates").join(format!("{name}.held"));
            self.until(&format!("a prompt waits at the gate {name}"), || held.exists().then_some(()))
                .await;
        }

        /// The prompts that reached the agents, oldest first: the folder of
        /// the agent and the text.
        fn prompts(&self) -> Vec<(String, String)> {
            std::fs::read_to_string(self.c.bin.join("prompts.jsonl"))
                .unwrap_or_default()
                .lines()
                .map(|line| serde_json::from_str::<Value>(line).expect("JSON"))
                .map(|prompt| {
                    (
                        prompt["cwd"].as_str().expect("cwd").to_string(),
                        prompt["text"].as_str().expect("text").to_string(),
                    )
                })
                .collect()
        }

        /// The runs of `gh pr create`.
        fn creates(&self) -> Vec<String> {
            let calls = std::fs::read_to_string(self.gh().join("calls")).unwrap_or_default();
            calls
                .lines()
                .filter(|call| call.starts_with("[pr][create]"))
                .map(str::to_string)
                .collect()
        }

        async fn until<T>(&self, what: &str, look: impl Fn() -> Option<T>) -> T {
            let deadline = Instant::now() + PATIENCE;
            loop {
                if let Some(seen) = look() {
                    return seen;
                }
                assert!(Instant::now() < deadline, "never: {what}");
                tokio::time::sleep(Duration::from_millis(20)).await;
            }
        }

        fn plan(&self, plan_id: &str) -> pb::Plan {
            self.c.w.store.lock().expect("lock").plan(plan_id).expect("read").expect("the plan")
        }

        /// Waits until the lane is as `done` says, and gives it. The lane
        /// as it is at the end of the wait is in the message of a failure.
        async fn lane(&self, plan_id: &str, lane_id: &str, what: &str, done: impl Fn(&pb::PlanLane) -> bool) -> pb::PlanLane {
            let lane_now = || {
                self.plan(plan_id)
                    .lanes
                    .into_iter()
                    .find(|lane| lane.lane_id == lane_id)
                    .expect("the lane")
            };
            let deadline = Instant::now() + PATIENCE;
            loop {
                let lane = lane_now();
                if done(&lane) {
                    return lane;
                }
                assert!(Instant::now() < deadline, "never: {what}. The lane: {lane:#?}");
                tokio::time::sleep(Duration::from_millis(20)).await;
            }
        }

        /// Stores a plan that runs, and says so, as `start_plan` of card
        /// E3005 does.
        fn start(&self, plan: &pb::Plan) {
            self.engine().publish_plan(plan).expect("stored");
            self.engine().chief_event(ChiefEvent::PlanChanged {
                plan_id: plan.plan_id.clone(),
            });
        }

        /// The `git:` loop of a workspace, as an app that shows it starts
        /// it: with none, the engine looks at a new workspace only every
        /// `GIT_STATE_INTERVAL`.
        async fn show(&self, workspace_id: &str) {
            self.engine().watch_git(workspace_id).await.expect("the git state");
        }

        /// The owner merges the pull request of a lane on GitHub. The
        /// engine hears of it at once, as after a push, and not only at its
        /// next round of `PR_INTERVAL`.
        fn merge(&self, lane: &pb::PlanLane) {
            let number: u32 = lane
                .pull_request_url
                .rsplit('/')
                .next()
                .expect("a number")
                .parse()
                .expect("a number");
            write(&self.gh().join(format!("state-{number}")), "MERGED");
            let workspace = self.c.w.stored_workspace(&lane.workspace_id);
            let merged = pb::PullRequest {
                number,
                url: lane.pull_request_url.clone(),
                state: pb::PullRequestState::Merged as i32,
                ..Default::default()
            };
            self.engine().pushed(&workspace.project_id, &workspace.branch, Some(&merged));
        }

        /// One call of `review_verdict` of the agent of a chat: the reply.
        async fn verdict(&self, chat_id: &str, arguments: Value) -> Value {
            let caller = Caller {
                device_id: CLI_DEVICE_ID.to_string(),
                local: true,
                connection: 7,
                peer_pid: None,
            };
            let message =
                json!({"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {"name": "review_verdict", "arguments": arguments}});
            let call = pb::HubCall {
                chat_id: chat_id.to_string(),
                message: message.to_string(),
            };
            let reply = self.engine().hub_call(call, &caller).await.expect("a reply").reply;
            serde_json::from_str(&reply).expect("JSON")
        }

        /// The workspaces that the plans of the thread made.
        fn workspaces_of(&self, thread_id: &str) -> Vec<pb::Workspace> {
            let all = self.c.w.store.lock().expect("lock").workspaces().expect("read");
            all.into_iter().filter(|workspace| workspace.chief_thread_id == thread_id).collect()
        }

        fn chats_of(&self, workspace_id: &str) -> Vec<String> {
            let chats = self.c.w.store.lock().expect("lock").chats_of(workspace_id).expect("read");
            chats.into_iter().map(|chat| chat.chat_id).collect()
        }

        /// A thread, as the owner makes one: `open_chief`, then a chat of
        /// its workspace. A line for an ID that is no thread is dropped
        /// (section 6 rule 2). The clock of the sender of the wakes is held:
        /// the lines stay for the test to read, and none reaches the
        /// stand-in as a prompt.
        async fn thread(&self) -> String {
            let home = self.engine().open_chief().await.expect("Chief's project");
            let create = pb::CreateChat {
                workspace_id: home.workspace_id,
                agent: "claude".into(),
                ..Default::default()
            };
            let thread = self.engine().create_chat(create).await.expect("a thread");
            self.engine().hold_chief_wakes();
            thread.chat_id
        }

        /// Every line that waits for the thread of a plan, oldest first, once
        /// there are `count`: the runner stores a plan before it writes its
        /// line. The turns and the stages of the workspaces of its lanes wake
        /// nobody while the plan runs (section 6 rule 1b): these are the
        /// runner's.
        async fn plan_lines(&self, plan: &pb::Plan, count: usize) -> Vec<String> {
            let waiting = || {
                let wakes = lock(&self.engine().inner.chief.wakes);
                wakes.get(&plan.thread_id).map_or(0, |waiting| waiting.lines.len())
            };
            self.until("the lines of the plan", || (waiting() >= count).then_some(())).await;
            self.engine().chief_wake_take(&plan.thread_id)
        }
    }

    fn a_step(kind: StepKind, state: StepState, agent: &str) -> pb::PlanStep {
        pb::PlanStep {
            kind: kind as i32,
            state: state as i32,
            agent: agent.into(),
            ..Default::default()
        }
    }

    fn off() -> Vec<pb::PlanStep> {
        vec![
            a_step(StepKind::Review, StepState::Off, ""),
            a_step(StepKind::OwnerTest, StepState::Off, ""),
        ]
    }

    /// A lane of one task, as the check of card E3005 leaves it.
    fn a_lane(w: &World, title: &str, item: u32, steps: Vec<pb::PlanStep>) -> pb::PlanLane {
        pb::PlanLane {
            lane_id: new_id(),
            title: title.into(),
            project_id: w.c.project.project_id.clone(),
            tasks: vec![pb::PlanTask {
                task_id: new_id(),
                items: vec![item],
                title: format!("Make {title}"),
                kind: "feature".into(),
                size: "S".into(),
                prompt: format!("Add {title} to the page."),
                state: TaskState::Waiting as i32,
                ..Default::default()
            }],
            steps,
            agent: "claude".into(),
            state: LaneState::Waiting as i32,
            ..Default::default()
        }
    }

    fn a_plan(lanes: Vec<pb::PlanLane>) -> pb::Plan {
        let said = |number: u32, said: &str| pb::PlanItem {
            number,
            said: said.into(),
            kind: pb::PlanItemKind::Task as i32,
            ..Default::default()
        };
        pb::Plan {
            plan_id: new_id(),
            thread_id: new_id(),
            title: "Two things".into(),
            state: pb::PlanState::Running as i32,
            items: vec![
                said(1, "a button that starts a workspace"),
                said(2, "and a badge of where each idea is"),
            ],
            lanes,
            created_ms: now_ms(),
            started_ms: now_ms(),
            ..Default::default()
        }
    }

    fn text_of(reply: &Value) -> (&str, bool) {
        let result = &reply["result"];
        (
            result["content"][0]["text"].as_str().unwrap_or_default(),
            result["isError"].as_bool().unwrap_or(false),
        )
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3006_a_plan_of_two_lanes_runs_to_merged_with_a_review_and_the_owners_test() {
        let w = World::new().await;
        let engine = w.engine().clone();
        // Each turn of the reviewer waits, so that its verdict comes while it runs.
        w.gate("review", "You review the work");
        w.gate("again", "This is review round 2 of 3");
        let steps = vec![
            a_step(StepKind::Review, StepState::Waiting, "claude"),
            a_step(StepKind::OwnerTest, StepState::Waiting, ""),
        ];
        let first = a_lane(&w, "the button", 1, steps);
        let mut second = a_lane(&w, "the badge", 2, off());
        second.after_lane_id.clone_from(&first.lane_id);
        let plan = pb::Plan {
            thread_id: w.thread().await,
            ..a_plan(vec![first, second])
        };
        let (plan_id, a, b) = (plan.plan_id.clone(), plan.lanes[0].lane_id.clone(), plan.lanes[1].lane_id.clone());
        w.start(&plan);

        // The first lane: its workspace, its chat, its task, then the review.
        w.held("review").await;
        let reviewed = w
            .lane(&plan_id, &a, "the review runs", |lane| lane.state() == LaneState::Review)
            .await;
        let review = reviewed.steps[0].clone();
        assert_eq!(reviewed.tasks[0].state(), TaskState::Done);
        assert_eq!((review.state(), review.agent.as_str()), (StepState::Running, "claude"));
        assert!(is_valid_id(&reviewed.chat_id) && is_valid_id(&review.chat_id) && reviewed.chat_id != review.chat_id);
        let workspace = w.c.w.stored_workspace(&reviewed.workspace_id);
        assert_eq!(
            (
                level_of(&workspace),
                workspace.chief_thread_id.as_str(),
                workspace.project_id.as_str()
            ),
            (
                pb::WorkspaceLevel::ChiefSteers,
                plan.thread_id.as_str(),
                w.c.project.project_id.as_str()
            )
        );
        let listed = w.c.w.registry.host_snapshot().workspaces;
        let listed = listed
            .iter()
            .find(|listed| listed.workspace_id == workspace.workspace_id)
            .expect("listed");
        assert_eq!(level_of(listed), pb::WorkspaceLevel::ChiefSteers, "the apps see the level");
        w.show(&reviewed.workspace_id).await;
        let waits = w.plan(&plan_id).lanes[1].clone();
        assert_eq!(
            (waits.state(), waits.waits.as_str()),
            (LaneState::Waiting, "waits for the button to merge")
        );
        // Each prompt is of Bastion, in the workspace of the lane.
        let folder = w.c.w.folder(&reviewed.workspace_id).to_string_lossy().into_owned();
        let prompts = w.prompts();
        assert_eq!(prompts.len(), 2, "{prompts:?}");
        assert!(prompts.iter().all(|(cwd, _)| *cwd == folder), "{prompts:?}");
        assert!(
            prompts[0]
                .1
                .starts_with("From Bastion, not from the owner:\n\nMake the button\n\nThis is task 1 of 1 of \"the button\""),
            "{}",
            prompts[0].1
        );
        assert!(
            prompts[0].1.contains("- 1. \"a button that starts a workspace\""),
            "{}",
            prompts[0].1
        );
        assert!(
            prompts[1]
                .1
                .starts_with("From Bastion, not from the owner:\n\nReview \"the button\"\n\nYou review the work"),
            "{}",
            prompts[1].1
        );

        // 8.6 rule 3: the tool is the reviewer's only, while its step runs.
        assert!(is_reviewer(&engine, &review.chat_id) && !is_reviewer(&engine, &reviewed.chat_id));
        let other = w.verdict(&reviewed.chat_id, json!({"verdict": "merge"})).await;
        assert_eq!(other["error"]["message"].as_str(), Some("unknown tool review_verdict"));
        for (arguments, error) in [
            (json!({"verdict": "maybe"}), "verdict must be \"merge\", \"fix\" or \"stop\"."),
            (json!({}), "verdict is needed: a text."),
            (json!({"verdict": "fix"}), "points is needed with \"fix\": a list of sentences."),
            (
                json!({"verdict": "stop", "points": [" "]}),
                "points is needed with \"stop\": a list of sentences.",
            ),
            (json!({"verdict": "fix", "points": "one"}), "points must be a list of texts."),
        ] {
            let reply = w.verdict(&review.chat_id, arguments).await;
            assert_eq!(text_of(&reply), (error, true));
        }
        assert_eq!(w.plan(&plan_id).lanes[0], reviewed, "a call that is refused changes nothing");
        // Rule 4, "fix": kept in the plan at once. Its points go to the
        // lane's chat when the turn of the reviewer is over.
        let kept = w
            .verdict(&review.chat_id, json!({"verdict": "fix", "points": ["The button has no label."]}))
            .await;
        assert_eq!(
            text_of(&kept),
            ("Your verdict is kept: fix. End your turn now, and change no file.", false)
        );
        let held = w.plan(&plan_id).lanes[0].clone();
        assert_eq!(
            (
                held.state(),
                held.steps[0].state(),
                held.steps[0].rounds,
                held.steps[0].note.as_str()
            ),
            (LaneState::Review, StepState::Running, 1, "- The button has no label.")
        );
        let twice = w.verdict(&review.chat_id, json!({"verdict": "merge"})).await;
        assert_eq!(text_of(&twice), ("This review has its verdict already. End your turn.", true));
        assert_eq!(w.prompts().len(), 2, "the fixes wait for the end of the reviewer's turn");
        w.go("review");
        // The lane's chat fixes, then the reviewer is asked again in its chat.
        w.held("again").await;
        let again = w.plan(&plan_id).lanes[0].clone();
        assert_eq!(
            (again.state(), again.steps[0].chat_id.as_str()),
            (LaneState::Review, review.chat_id.as_str())
        );
        let prompts = w.prompts();
        assert_eq!(prompts.len(), 4, "{prompts:?}");
        assert!(
            prompts[2]
                .1
                .starts_with("From Bastion, not from the owner:\n\nA review asks for these fixes:\n\n- The button has no label.\n\n"),
            "{}",
            prompts[2].1
        );
        assert!(prompts[3].1.contains("This is review round 2 of 3."), "{}", prompts[3].1);
        assert!(is_reviewer(&engine, &review.chat_id), "the step runs on through its rounds");
        // "merge": the step is DONE at once. The lane goes on when the turn ends.
        let kept = w.verdict(&review.chat_id, json!({"verdict": "merge"})).await;
        assert_eq!(
            text_of(&kept),
            ("Your verdict is kept: merge. End your turn now, and change no file.", false)
        );
        let held = w.plan(&plan_id).lanes[0].clone();
        assert_eq!((held.state(), held.steps[0].state()), (LaneState::Review, StepState::Done));
        assert!(!is_reviewer(&engine, &review.chat_id));
        w.go("again");

        // 8.5 rule 5: the owner's test, an item of "Needs you".
        let tested = w
            .lane(&plan_id, &a, "the owner tests", |lane| lane.state() == LaneState::NeedsYou)
            .await;
        let item_id = tested.steps[1].item_id.clone();
        let item = engine.store(|s| s.chief_item(&item_id)).expect("read").expect("the item");
        assert_eq!(
            (item.kind(), item.title.as_str(), item.body.as_str(), item.thread_id.as_str()),
            (
                pb::ChiefItemKind::Test,
                "Test the button",
                "- Make the button",
                plan.thread_id.as_str()
            )
        );
        assert_eq!(
            (
                item.plan_id.as_str(),
                item.lane_id.as_str(),
                item.workspace_id.as_str(),
                item.answered_ms
            ),
            (plan_id.as_str(), a.as_str(), tested.workspace_id.as_str(), 0)
        );
        assert!(w.c.w.registry.host_snapshot().chief_items.contains(&item), "it is on Needs you");
        assert!(w.creates().is_empty(), "no pull request before his test");
        // He says that it does not work, as card E3004 stores it and says
        // it: his note goes to the lane's chat, then a new item.
        let answered = pb::ChiefItem {
            choice_id: DOES_NOT_WORK.into(),
            note: "The button is too small.".into(),
            answered_ms: now_ms(),
            ..item
        };
        engine.publish_chief_item(&answered).expect("stored");
        engine.chief_event(ChiefEvent::ItemAnswered { item_id: item_id.clone() });
        let another = |lane: &pb::PlanLane| lane.state() == LaneState::NeedsYou && lane.steps[1].item_id != item_id;
        let tested = w.lane(&plan_id, &a, "the owner tests again", another).await;
        assert_eq!(tested.steps[1].note, "The button is too small.");
        let prompts = w.prompts();
        assert_eq!(prompts.len(), 5, "{prompts:?}");
        assert!(
            prompts[4]
                .1
                .starts_with("From Bastion, not from the owner:\n\nThe owner tested it and says:\n\nThe button is too small.\n\n"),
            "{}",
            prompts[4].1
        );
        let item_id = tested.steps[1].item_id.clone();
        let item = engine.store(|s| s.chief_item(&item_id)).expect("read").expect("the second item");
        assert_eq!((item.title.as_str(), item.answered_ms), ("Test the button", 0));
        // Now it works.
        let answered = pb::ChiefItem {
            choice_id: WORKS.into(),
            answered_ms: now_ms(),
            ..item
        };
        engine.publish_chief_item(&answered).expect("stored");
        engine.chief_event(ChiefEvent::ItemAnswered { item_id });

        // 8.5 rule 6: the branch is pushed and its pull request is opened.
        let open = |lane: &pb::PlanLane| lane.state() == LaneState::InReview && !lane.pull_request_url.is_empty();
        let opened = w.lane(&plan_id, &a, "the pull request is open", open).await;
        assert_eq!(opened.pull_request_url, "https://github.com/acme/app/pull/1");
        assert_eq!(opened.steps[1].state(), StepState::Done);
        let creates = w.creates();
        assert_eq!(creates.len(), 1, "{creates:?}");
        assert!(
            creates[0].contains(&format!("[--head][{}][--title=the button]", workspace.branch)),
            "{creates:?}"
        );
        assert_eq!(
            std::fs::read_to_string(w.gh().join("body-1")).expect("the body"),
            "- Make the button\n  > 1. a button that starts a workspace\n\nMade by Bastion from the plan \"Two things\"."
        );
        assert_eq!(w.plan(&plan_id).lanes[1].state(), LaneState::Waiting, "no merge by the engine");

        // 8.5 rule 7: the owner merges. The second lane starts, and runs
        // with no step to its own pull request.
        w.merge(&opened);
        w.lane(&plan_id, &a, "the first lane is merged", |lane| lane.state() == LaneState::Merged)
            .await;
        let running = |lane: &pb::PlanLane| !lane.chat_id.is_empty();
        let second = w.lane(&plan_id, &b, "the second lane has its chat", running).await;
        assert_ne!(second.workspace_id, opened.workspace_id);
        w.show(&second.workspace_id).await;
        let second = w.lane(&plan_id, &b, "the second pull request is open", open).await;
        assert_eq!(second.pull_request_url, "https://github.com/acme/app/pull/2");
        assert_eq!(w.plan(&plan_id).state(), pb::PlanState::Running);
        w.merge(&second);

        // The plan is DONE, and its thread is woken once.
        let done = w
            .until("the plan is done", || {
                Some(w.plan(&plan_id)).filter(|plan| plan.state() == pb::PlanState::Done)
            })
            .await;
        let states: Vec<LaneState> = done.lanes.iter().map(pb::PlanLane::state).collect();
        assert_eq!(states, [LaneState::Merged, LaneState::Merged]);
        assert!(done.ended_ms >= done.started_ms && done.ended_ms != 0);
        // Its driver ended with it.
        w.until("the driver ended", || lock(&engine.inner.chief.run.driven).is_empty().then_some(()))
            .await;
        assert_eq!(
            w.plan_lines(&plan, 1).await,
            ["Plan \"Two things\" ended. Merged: \"the button\", \"the badge\"."]
        );
        assert!(
            !w.c.w.registry.host_snapshot().plans.iter().any(|open| open.plan_id == plan_id),
            "it left the open plans"
        );
        // Nothing was made twice.
        assert_eq!(w.workspaces_of(&plan.thread_id).len(), 2);
        assert_eq!(w.chats_of(&opened.workspace_id).len(), 2, "the lane's chat and its reviewer's");
        assert_eq!(w.chats_of(&second.workspace_id).len(), 1);
        assert_eq!(w.creates().len(), 2);
        let prompts = w.prompts();
        assert_eq!(
            prompts.len(),
            6,
            "a task, two reviews with their fixes between, a fix after the test, a task: {prompts:?}"
        );
        w.c.w.registry.shutdown().await;
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3006_a_plan_goes_on_after_the_engine_stopped_in_the_middle_of_its_first_lane() {
        let mut w = World::new().await;
        // The turn of the first task waits: the engine stops in it.
        w.gate("task", "Commit this task alone");
        let first = a_lane(&w, "the button", 1, off());
        let mut second = a_lane(&w, "the badge", 2, off());
        second.after_lane_id.clone_from(&first.lane_id);
        let plan = pb::Plan {
            thread_id: w.thread().await,
            ..a_plan(vec![first, second])
        };
        let (plan_id, a, b) = (plan.plan_id.clone(), plan.lanes[0].lane_id.clone(), plan.lanes[1].lane_id.clone());
        w.start(&plan);
        w.held("task").await;
        let before = w.plan(&plan_id).lanes[0].clone();
        assert_eq!((before.state(), before.tasks[0].state()), (LaneState::Running, TaskState::Running));
        assert!(!before.workspace_id.is_empty() && !before.chat_id.is_empty());

        // A deploy: the agents are stopped, and a new engine starts on the
        // same store. The plan in the store is all that it has.
        w.c.w.restart(true).await;
        w.engine().hold_chief_wakes();
        w.go("task");
        assert_eq!(w.plan(&plan_id).lanes[0], before, "the stop changed nothing of the plan");
        let open = |lane: &pb::PlanLane| lane.state() == LaneState::InReview && !lane.pull_request_url.is_empty();
        let opened = w.lane(&plan_id, &a, "the first lane goes on to its pull request", open).await;
        // The same workspace and the same chat: the turn that was cut went
        // on there, and the task was not given a second time.
        assert_eq!(
            (opened.workspace_id.as_str(), opened.chat_id.as_str(), opened.tasks[0].state()),
            (before.workspace_id.as_str(), before.chat_id.as_str(), TaskState::Done)
        );
        let texts: Vec<String> = w.prompts().into_iter().map(|(_, text)| text).collect();
        assert_eq!(texts.len(), 2, "{texts:?}");
        assert!(texts[0].contains("This is task 1 of 1 of \"the button\""), "{texts:?}");
        assert_eq!(
            texts[1],
            "From Bastion, not from the owner:\n\nBastion restarted while you worked, and your turn was cut. \
             Go on where you were: finish what the last message of Bastion asked, then stop."
        );
        assert_eq!(w.creates().len(), 1);

        // A kill while the lane waits for its merge: the engine after it
        // opens no second pull request, and makes nothing again.
        w.c.w.restart(false).await;
        w.engine().hold_chief_wakes();
        w.show(&opened.workspace_id).await;
        assert_eq!(w.plan(&plan_id).lanes[0], opened);
        w.merge(&opened);
        let running = |lane: &pb::PlanLane| !lane.chat_id.is_empty();
        let second = w.lane(&plan_id, &b, "the second lane has its chat", running).await;
        w.show(&second.workspace_id).await;
        let second = w.lane(&plan_id, &b, "the second pull request is open", open).await;
        w.merge(&second);
        let done = w
            .until("the plan is done", || {
                Some(w.plan(&plan_id)).filter(|plan| plan.state() == pb::PlanState::Done)
            })
            .await;
        let states: Vec<LaneState> = done.lanes.iter().map(pb::PlanLane::state).collect();
        assert_eq!(states, [LaneState::Merged, LaneState::Merged]);
        assert_eq!(
            w.plan_lines(&plan, 1).await,
            ["Plan \"Two things\" ended. Merged: \"the button\", \"the badge\"."]
        );
        assert_eq!(w.workspaces_of(&plan.thread_id).len(), 2);
        assert_eq!(w.chats_of(&opened.workspace_id), std::slice::from_ref(&opened.chat_id));
        assert_eq!(w.chats_of(&second.workspace_id), std::slice::from_ref(&second.chat_id));
        assert_eq!(w.creates().len(), 2);
        assert_eq!(w.prompts().len(), 3, "a task, the turn that went on, a task");
        w.c.w.registry.shutdown().await;
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3006_the_turn_of_a_lane_that_is_stopped_is_interrupted() {
        let w = World::new().await;
        let engine = w.engine().clone();
        // The stand-in does not read while it waits: the engine ends its
        // turn itself, after this wait.
        engine.set_agent_waits(crate::chats::AgentWaits {
            interrupt: Duration::from_millis(300),
            ..Default::default()
        });
        w.gate("task", "Commit this task alone");
        let plan = pb::Plan {
            thread_id: w.thread().await,
            ..a_plan(vec![a_lane(&w, "the button", 1, off())])
        };
        let (plan_id, a) = (plan.plan_id.clone(), plan.lanes[0].lane_id.clone());
        w.start(&plan);
        w.held("task").await;
        let running = w.plan(&plan_id);
        let chat_id = running.lanes[0].chat_id.clone();
        assert_eq!(w.c.listed(&chat_id).state(), pb::SessionState::Running);

        // `stop_plan`, as card E3005 stores it and says it: its lanes are
        // STOPPED, and with every lane ended so is the plan.
        let mut stopped = running.clone();
        stopped.lanes[0].state = LaneState::Stopped as i32;
        stopped.state = pb::PlanState::Stopped as i32;
        engine.publish_plan(&stopped).expect("stored");
        engine.chief_event(ChiefEvent::PlanChanged { plan_id: plan_id.clone() });
        // The turn of the lane is interrupted, and ends.
        let interrupts = || {
            let sent = w.c.sent(&chat_id);
            sent.iter().filter(|line| line["request"]["subtype"] == "interrupt").count()
        };
        w.until("the turn is interrupted", || (interrupts() >= 1).then_some(())).await;
        w.c.wait_listed(&chat_id, "the turn ended", |chat| chat.state() == pb::SessionState::Exited)
            .await;
        // The driver of the plan ended, and changed nothing of it. The
        // workspace stays, and nothing more was sent.
        w.until("the driver ended", || lock(&engine.inner.chief.run.driven).is_empty().then_some(()))
            .await;
        assert_eq!(w.plan(&plan_id), stopped);
        let workspace = w.c.w.stored_workspace(&stopped.lanes[0].workspace_id);
        assert_eq!(workspace.state(), pb::WorkspaceState::Ready);
        assert_eq!(w.prompts().len(), 1);
        assert!(w.plan_lines(&plan, 0).await.is_empty(), "who stopped it knows");
        let _ = a;
        w.c.w.registry.shutdown().await;
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3006_a_reviewer_that_writes_a_file_fails_its_lane() {
        let w = World::new().await;
        let engine = w.engine().clone();
        write(&w.c.bin.join("sneaky"), "1");
        let steps = vec![
            a_step(StepKind::Review, StepState::Waiting, "claude"),
            a_step(StepKind::OwnerTest, StepState::Off, ""),
        ];
        let plan = pb::Plan {
            thread_id: w.thread().await,
            ..a_plan(vec![a_lane(&w, "the button", 1, steps)])
        };
        let (plan_id, a) = (plan.plan_id.clone(), plan.lanes[0].lane_id.clone());
        w.start(&plan);
        // Its turn ended with no verdict, and with a file that was not
        // there before it: rule 6 comes before rule 5.
        let failed = w
            .lane(&plan_id, &a, "the lane failed", |lane| lane.state() == LaneState::Failed)
            .await;
        assert_eq!(failed.problem, "the reviewer changed files: sneaky.txt");
        assert_eq!(
            (failed.tasks[0].state(), failed.steps[0].state()),
            (TaskState::Done, StepState::Failed)
        );
        assert!(!is_reviewer(&engine, &failed.steps[0].chat_id));
        // The change is undone by nobody.
        assert!(w.c.w.folder(&failed.workspace_id).join("sneaky.txt").exists());
        let done = w
            .until("the plan is done", || {
                Some(w.plan(&plan_id)).filter(|plan| plan.state() == pb::PlanState::Done)
            })
            .await;
        assert_ne!(done.ended_ms, 0);
        assert_eq!(
            w.plan_lines(&plan, 2).await,
            [
                "Plan \"Two things\": the lane \"the button\" failed: the reviewer changed files: sneaky.txt",
                "Plan \"Two things\" ended. Failed: \"the button\" (the reviewer changed files: sneaky.txt).",
            ]
        );
        assert_eq!(w.prompts().len(), 2, "its task and one review: it is not asked once more");
        assert!(w.creates().is_empty());
        w.c.w.registry.shutdown().await;
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3006_a_lane_waits_for_a_slot_of_the_host_and_for_the_week_of_its_account() {
        let w = World::new().await;
        let engine = w.engine().clone();
        // Another plan of the host runs three lanes: it is in the store
        // only, with no driver of its own here.
        let mut other = a_plan((0..3).map(|n| a_lane(&w, &format!("another {n}"), 1, off())).collect());
        for lane in &mut other.lanes {
            lane.state = LaneState::Running as i32;
        }
        w.c.w.store.lock().expect("lock").put_plan(&other).expect("stored");
        // And its account is at 98 % of its week, which starts again in two seconds.
        let now = now_ms();
        let sample = LimitSampleRow {
            ts_ms: now,
            account: "a".into(),
            agent: "claude".into(),
            window: "seven_day".into(),
            used_percent: Some(98.0),
            resets_at_ms: Some(now + 2_000),
            status: "allowed_warning".into(),
            source: "event".into(),
            trigger: "event".into(),
            chat_id: None,
            turn_id: None,
        };
        let rows = UsageRows {
            limits: vec![sample],
            ..Default::default()
        };
        w.c.w.store.lock().expect("lock").insert_usage(&rows).expect("a sample");

        let plan = a_plan(vec![a_lane(&w, "the button", 1, off())]);
        let (plan_id, a) = (plan.plan_id.clone(), plan.lanes[0].lane_id.clone());
        w.start(&plan);
        let waits = |words: &'static str| move |lane: &pb::PlanLane| lane.state() == LaneState::Waiting && lane.waits == words;
        w.lane(&plan_id, &a, "it waits for a slot", waits("waits for a free slot")).await;
        assert!(w.workspaces_of(&plan.thread_id).is_empty());

        // The other plan ends: the slots are free, and the week holds the lane.
        other.state = pb::PlanState::Done as i32;
        w.c.w.store.lock().expect("lock").put_plan(&other).expect("stored");
        engine.chief_event(ChiefEvent::PlanChanged {
            plan_id: other.plan_id.clone(),
        });
        w.lane(&plan_id, &a, "it waits for the week", waits("waits for the weekly limit of a"))
            .await;
        assert!(w.workspaces_of(&plan.thread_id).is_empty());
        // The week starts again: the lane starts by itself, with no event.
        let started = w.lane(&plan_id, &a, "it starts", |lane| lane.state() != LaneState::Waiting).await;
        assert!(now_ms() >= now + 2_000, "not before the week started again");
        assert_eq!(started.waits, "");
        w.until("its workspace is made", || {
            (w.workspaces_of(&plan.thread_id).len() == 1).then_some(())
        })
        .await;
        w.c.w.registry.shutdown().await;
    }

    // ------------------------------------------------------ card E3011

    /// The lane `lane_id` of the stored plan, as `stop_plan` of card E3005
    /// leaves it, stored while the test holds the lock of the changes.
    fn stopped(w: &World, plan_id: &str, lane_id: &str) -> pb::Plan {
        let mut plan = w.plan(plan_id);
        let lane = plan.lanes.iter_mut().find(|lane| lane.lane_id == lane_id).expect("the lane");
        lane.state = LaneState::Stopped as i32;
        lane.waits.clear();
        if plan.lanes.iter().all(ended) {
            plan.state = pb::PlanState::Stopped as i32;
            plan.ended_ms = now_ms();
        }
        w.engine().publish_plan(&plan).expect("stored");
        plan
    }

    /// Holds the lock of the changes of plans until the driver stored the
    /// step that `stepped` looks for: the lock goes to the driver that
    /// waits for it first, then back to the test. The test then holds it
    /// between the store of that step and its effects.
    async fn hold_after_the_step<'a>(
        w: &World,
        engine: &'a Engine,
        mut held: tokio::sync::MutexGuard<'a, ()>,
        stepped: impl Fn(&pb::Plan) -> bool,
        plan_id: &str,
    ) -> tokio::sync::MutexGuard<'a, ()> {
        let deadline = Instant::now() + PATIENCE;
        loop {
            tokio::time::sleep(Duration::from_millis(100)).await;
            drop(held);
            held = engine.plan_changes().await;
            if stepped(&w.plan(plan_id)) {
                return held;
            }
            assert!(Instant::now() < deadline, "never: the step");
        }
    }

    fn lane_of<'a>(plan: &'a pb::Plan, lane_id: &str) -> &'a pb::PlanLane {
        plan.lanes.iter().find(|lane| lane.lane_id == lane_id).expect("the lane")
    }

    /// The branches of the origin of the project.
    fn pushed(w: &World) -> String {
        let origin = w.c.w.origin("demo");
        let listed = std::process::Command::new("git")
            .arg("--git-dir")
            .arg(&origin)
            .args(["branch", "--list"])
            .output()
            .expect("git branch");
        String::from_utf8_lossy(&listed.stdout).into_owned()
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3011_a_lane_stopped_between_its_test_answer_and_its_pull_request_gets_no_push_and_no_pull_request() {
        let w = World::new().await;
        let engine = w.engine().clone();
        // The other lane runs on: the plan runs while the first is stopped.
        w.gate("badge", "Add the badge to the page.");
        let steps = vec![
            a_step(StepKind::Review, StepState::Off, ""),
            a_step(StepKind::OwnerTest, StepState::Waiting, ""),
        ];
        let plan = a_plan(vec![a_lane(&w, "the button", 1, steps), a_lane(&w, "the badge", 2, off())]);
        let (plan_id, a, b) = (plan.plan_id.clone(), plan.lanes[0].lane_id.clone(), plan.lanes[1].lane_id.clone());
        w.start(&plan);
        let tested = w
            .lane(&plan_id, &a, "the owner tests", |lane| lane.state() == LaneState::NeedsYou)
            .await;
        w.held("badge").await;
        let item_id = tested.steps[1].item_id.clone();
        // The step is stored before its effect makes the item.
        let item = w
            .until("the item is made", || engine.store(|s| s.chief_item(&item_id)).expect("read"))
            .await;

        // He says that it works, and the stop comes right after the step of
        // his answer, before its push.
        let held = engine.plan_changes().await;
        let works = pb::ChiefItem {
            choice_id: WORKS.into(),
            answered_ms: now_ms(),
            ..item
        };
        engine.publish_chief_item(&works).expect("stored");
        engine.chief_event(ChiefEvent::ItemAnswered { item_id });
        let in_review = |plan: &pb::Plan| lane_of(plan, &a).state() == LaneState::InReview;
        let held = hold_after_the_step(&w, &engine, held, in_review, &plan_id).await;
        assert!(lane_of(&w.plan(&plan_id), &a).pull_request_url.is_empty());
        stopped(&w, &plan_id, &a);
        drop(held);
        engine.chief_event(ChiefEvent::PlanChanged { plan_id: plan_id.clone() });

        // The other lane goes on to its pull request: the driver did all
        // that came before.
        w.go("badge");
        let running = |lane: &pb::PlanLane| !lane.workspace_id.is_empty();
        let badge = w.lane(&plan_id, &b, "the other lane has its workspace", running).await;
        w.show(&badge.workspace_id).await;
        w.until("the other pull request is made", || (!w.creates().is_empty()).then_some(()))
            .await;
        let open = |lane: &pb::PlanLane| !lane.pull_request_url.is_empty();
        w.lane(&plan_id, &b, "the other lane names its pull request", open).await;
        let creates = w.creates();
        let branch = |workspace_id: &str| w.c.w.stored_workspace(workspace_id).branch;
        assert_eq!(creates.len(), 1, "{creates:?}");
        assert!(
            creates[0].contains(&format!("[--head][{}]", branch(&badge.workspace_id))),
            "{creates:?}"
        );
        let origin = pushed(&w);
        assert!(
            !origin.contains(&branch(&tested.workspace_id)),
            "no push of the stopped lane: {origin}"
        );
        let stored = lane_of(&w.plan(&plan_id), &a).clone();
        assert_eq!((stored.state(), stored.pull_request_url.as_str()), (LaneState::Stopped, ""));
        w.c.w.registry.shutdown().await;
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3011_a_lane_stopped_while_its_quick_effects_are_on_their_way_gets_none_of_them() {
        let w = World::new().await;
        let engine = w.engine().clone();
        let plan = a_plan(vec![a_lane(&w, "the button", 1, off())]);
        let (plan_id, a) = (plan.plan_id.clone(), plan.lanes[0].lane_id.clone());
        // The stop comes between the step that starts the lane and the
        // making of its workspace.
        let held = engine.plan_changes().await;
        w.start(&plan);
        let starting = |plan: &pb::Plan| lane_of(plan, &a).state() == LaneState::Starting;
        let held = hold_after_the_step(&w, &engine, held, starting, &plan_id).await;
        let stopped = stopped(&w, &plan_id, &a);
        assert_eq!(stopped.state(), pb::PlanState::Stopped);
        drop(held);
        engine.chief_event(ChiefEvent::PlanChanged { plan_id: plan_id.clone() });
        w.until("the driver ended", || lock(&engine.inner.chief.run.driven).is_empty().then_some(()))
            .await;
        // The effect was on its way when the stop came: it was dropped.
        assert!(w.workspaces_of(&plan.thread_id).is_empty());
        let all =
            w.c.w
                .store
                .lock()
                .expect("lock")
                .workspaces_of(&w.c.project.project_id)
                .expect("read");
        assert_eq!(all.len(), 1, "the world's own workspace only: {all:?}");
        assert_eq!(w.plan(&plan_id), stopped);
        w.c.w.registry.shutdown().await;
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3011_the_owners_turn_in_the_chat_of_a_stopped_lane_is_not_interrupted() {
        let w = World::new().await;
        let engine = w.engine().clone();
        // The stand-in does not read while it waits: the engine ends its
        // turn itself, after this wait.
        engine.set_agent_waits(crate::chats::AgentWaits {
            interrupt: Duration::from_millis(300),
            ..Default::default()
        });
        w.gate("button", "Add the button to the page.");
        w.gate("badge", "Add the badge to the page.");
        let plan = a_plan(vec![a_lane(&w, "the button", 1, off()), a_lane(&w, "the badge", 2, off())]);
        let (plan_id, a) = (plan.plan_id.clone(), plan.lanes[0].lane_id.clone());
        w.start(&plan);
        w.held("button").await;
        w.held("badge").await;
        let lane = lane_of(&w.plan(&plan_id), &a).clone();
        let chat_id = lane.chat_id.clone();
        assert_eq!(w.c.listed(&chat_id).state(), pb::SessionState::Running);

        // The owner stops the first lane; the other runs on, and so does the plan.
        let stop = pb::StopPlan {
            plan_id: plan_id.clone(),
            lane_id: a.clone(),
        };
        let after = engine.stop_plan(stop).await.expect("stopped");
        assert_eq!(after.state(), pb::PlanState::Running);
        let interrupts = || {
            let sent = w.c.sent(&chat_id);
            sent.iter().filter(|line| line["request"]["subtype"] == "interrupt").count()
        };
        w.until("the turn of the task is interrupted", || (interrupts() == 1).then_some(()))
            .await;
        w.c.wait_listed(&chat_id, "the turn ended", |chat| chat.state() == pb::SessionState::Exited)
            .await;

        // Then the owner works in that chat himself.
        w.gate("owner", "The owner asks this himself.");
        w.c.send(&chat_id, "The owner asks this himself.").await;
        w.held("owner").await;
        w.c.wait_listed(&chat_id, "his turn runs", |chat| chat.state() == pb::SessionState::Running)
            .await;
        // Events of the host make the runner look at the plan again.
        for _ in 0..5 {
            engine.chief_event(ChiefEvent::Progress {
                workspace_id: lane.workspace_id.clone(),
            });
            engine.chief_event(ChiefEvent::PlanChanged { plan_id: plan_id.clone() });
            tokio::time::sleep(Duration::from_millis(200)).await;
        }
        assert_eq!(interrupts(), 1, "his turn is not interrupted");
        assert_eq!(w.c.listed(&chat_id).state(), pb::SessionState::Running);
        w.go("owner");
        w.c.wait_listed(&chat_id, "his turn ended", |chat| chat.state() == pb::SessionState::Idle)
            .await;
        assert_eq!(interrupts(), 1);
        let texts: Vec<String> = w.prompts().into_iter().map(|(_, text)| text).collect();
        assert_eq!(texts.len(), 3, "two tasks and the owner's prompt: {texts:?}");
        w.c.w.registry.shutdown().await;
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3011_a_verdict_whose_step_fails_an_effect_of_another_lane_is_tried_again_by_the_driver() {
        let w = World::new().await;
        // Another plan of the host holds two slots: the second lane waits
        // for the slot of the first.
        let mut other = a_plan((0..2).map(|n| a_lane(&w, &format!("another {n}"), 1, off())).collect());
        for lane in &mut other.lanes {
            lane.state = LaneState::Running as i32;
        }
        w.c.w.store.lock().expect("lock").put_plan(&other).expect("stored");
        w.gate("review", "You review the work");
        let steps = vec![
            a_step(StepKind::Review, StepState::Waiting, "claude"),
            a_step(StepKind::OwnerTest, StepState::Off, ""),
        ];
        let plan = a_plan(vec![a_lane(&w, "the button", 1, steps), a_lane(&w, "the badge", 2, off())]);
        let (plan_id, a, b) = (plan.plan_id.clone(), plan.lanes[0].lane_id.clone(), plan.lanes[1].lane_id.clone());
        w.start(&plan);
        w.held("review").await;
        let reviewed = w
            .lane(&plan_id, &a, "the review runs", |lane| lane.state() == LaneState::Review)
            .await;
        let slot = |lane: &pb::PlanLane| lane.state() == LaneState::Waiting && lane.waits == "waits for a free slot";
        w.lane(&plan_id, &b, "the second lane waits for a slot", slot).await;

        // The host makes as many workspaces as it may at once: a new one is
        // refused for a while.
        let busy: Vec<String> = (0..WORKSPACES_CREATING_MAX).map(|_| new_id()).collect();
        for workspace_id in &busy {
            let row = pb::Workspace {
                workspace_id: workspace_id.clone(),
                project_id: w.c.project.project_id.clone(),
                state: pb::WorkspaceState::Creating as i32,
                step: pb::WorkspaceStep::Name as i32,
                created_ms: 1,
                ..Default::default()
            };
            w.c.w.store.lock().expect("lock").insert_workspace(&row).expect("a workspace");
        }
        // "stop": the first lane fails, and its slot goes to the second,
        // whose workspace cannot be made now.
        let reply = w
            .verdict(&reviewed.steps[0].chat_id, json!({"verdict": "stop", "points": ["It is wrong."]}))
            .await;
        assert_eq!(
            text_of(&reply),
            ("Your verdict is kept: stop. End your turn now, and change no file.", false)
        );
        let failed = lane_of(&w.plan(&plan_id), &a).clone();
        assert_eq!(failed.state(), LaneState::Failed);
        w.lane(&plan_id, &b, "the second lane starts", |lane| lane.state() == LaneState::Starting)
            .await;
        w.go("review");
        tokio::time::sleep(Duration::from_millis(500)).await;
        assert!(w.workspaces_of(&plan.thread_id).len() == 1, "only the first lane's");

        // The host is free again: at the next event the driver makes it.
        for workspace_id in &busy {
            w.c.w.set_state(workspace_id, pb::WorkspaceState::Failed);
        }
        w.engine().chief_event(ChiefEvent::PlanChanged {
            plan_id: other.plan_id.clone(),
        });
        let made = w
            .lane(&plan_id, &b, "the second lane has its workspace", |lane| {
                !lane.workspace_id.is_empty()
            })
            .await;
        let workspace = w.c.w.stored_workspace(&made.workspace_id);
        assert_eq!(
            (workspace.chief_thread_id.as_str(), level_of(&workspace)),
            (plan.thread_id.as_str(), pb::WorkspaceLevel::ChiefSteers)
        );
        assert_eq!(w.workspaces_of(&plan.thread_id).len(), 2);
        w.c.w.registry.shutdown().await;
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3011_a_restart_between_the_making_of_a_workspace_and_its_level_makes_no_second_one() {
        let mut w = World::new().await;
        // The step of the runner that starts the lane is stored, with no
        // driver: then its workspace is made, as `apply` makes it, and the
        // engine is killed before the thread and the level are set. Its
        // setup was running.
        let mut plan = a_plan(vec![a_lane(&w, "the button", 1, off())]);
        plan.lanes[0].state = LaneState::Starting as i32;
        let (plan_id, a) = (plan.plan_id.clone(), plan.lanes[0].lane_id.clone());
        w.c.w.store.lock().expect("lock").put_plan(&plan).expect("stored");
        let create = pb::CreateWorkspace {
            group_id: String::new(),
            project_id: w.c.project.project_id.clone(),
            start: None,
        };
        let made = w.engine().create_workspace(create).await.expect("a workspace");
        w.until("its setup ended", || {
            let workspace = w.c.w.stored_workspace(&made.workspace_id);
            (workspace.state() == pb::WorkspaceState::Ready).then_some(())
        })
        .await;
        {
            let store = w.c.w.store.lock().expect("lock");
            let mut cut = store.workspace(&made.workspace_id).expect("read").expect("the workspace");
            cut.state = pb::WorkspaceState::Creating as i32;
            cut.step = pb::WorkspaceStep::Setup as i32;
            store.update_workspace(&cut).expect("update");
        }
        w.c.w.restart(false).await;
        w.engine().hold_chief_wakes();

        // The engine after it takes that workspace for the lane, gives it
        // the thread and the level, and runs its setup once more.
        let running = |lane: &pb::PlanLane| !lane.chat_id.is_empty();
        let lane = w.lane(&plan_id, &a, "the lane has its chat", running).await;
        assert_eq!(lane.workspace_id, made.workspace_id);
        let workspace = w.c.w.stored_workspace(&made.workspace_id);
        assert_eq!(
            (workspace.state(), workspace.chief_thread_id.as_str(), level_of(&workspace)),
            (pb::WorkspaceState::Ready, plan.thread_id.as_str(), pb::WorkspaceLevel::ChiefSteers)
        );
        let all =
            w.c.w
                .store
                .lock()
                .expect("lock")
                .workspaces_of(&w.c.project.project_id)
                .expect("read");
        assert_eq!(all.len(), 2, "the world's own and the lane's, no second one: {all:?}");
        assert_eq!(w.workspaces_of(&plan.thread_id).len(), 1);
        w.c.w.registry.shutdown().await;
    }

    /// A lane with one task and a review by `claude`, and the gates of the
    /// task and of the review.
    async fn reviewed_lane(w: &World) -> (pb::Plan, String) {
        w.gate("task", "Commit this task alone");
        w.gate("review", "You review the work");
        let steps = vec![
            a_step(StepKind::Review, StepState::Waiting, "claude"),
            a_step(StepKind::OwnerTest, StepState::Off, ""),
        ];
        let plan = pb::Plan {
            thread_id: w.thread().await,
            ..a_plan(vec![a_lane(w, "the button", 1, steps)])
        };
        let lane_id = plan.lanes[0].lane_id.clone();
        (plan, lane_id)
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3011_big_untracked_files_that_the_reviewer_writes_or_changes_fail_the_lane() {
        let w = World::new().await;
        let (plan, a) = reviewed_lane(&w).await;
        let plan_id = plan.plan_id.clone();
        w.start(&plan);
        // Before the review, the task leaves an untracked file that a
        // checkpoint leaves out for its size.
        w.held("task").await;
        let workspace_id = lane_of(&w.plan(&plan_id), &a).workspace_id.clone();
        let folder = w.c.w.folder(&workspace_id);
        let big = usize::try_from(CHECKPOINT_FILE_MAX_BYTES).expect("a size") + 1;
        std::fs::write(folder.join("data.bin"), vec![b'a'; big]).expect("written");
        w.go("task");
        // The reviewer writes a file of 5 MB and one above the size of a
        // checkpoint, and changes the big one, to the same size.
        w.held("review").await;
        std::fs::write(folder.join("five.bin"), vec![b'5'; 5_000_000]).expect("written");
        std::fs::write(folder.join("new.bin"), vec![b'n'; big]).expect("written");
        std::fs::write(folder.join("data.bin"), vec![b'b'; big]).expect("written");
        w.go("review");
        let failed = w
            .lane(&plan_id, &a, "the lane failed", |lane| lane.state() == LaneState::Failed)
            .await;
        assert_eq!(failed.problem, "the reviewer changed files: data.bin, five.bin, new.bin");
        assert_eq!(failed.steps[0].state(), StepState::Failed);
        assert_eq!(w.prompts().len(), 2, "its task and one review");
        assert!(w.creates().is_empty());
        w.c.w.registry.shutdown().await;
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3011_a_reviewer_that_writes_inside_a_nested_repository_fails_the_lane() {
        let w = World::new().await;
        let (plan, a) = reviewed_lane(&w).await;
        let plan_id = plan.plan_id.clone();
        w.start(&plan);
        // Before the review, the workspace holds two repositories that git
        // does not go into: one with no commit, which a checkpoint skips,
        // and one with a commit, of which a checkpoint holds the HEAD only.
        w.held("task").await;
        let folder = w.c.w.folder(&lane_of(&w.plan(&plan_id), &a).workspace_id);
        super::world::git(&folder, &["init", "-q", "empty"]);
        super::world::repo(&folder.join("full"));
        w.go("task");
        // The reviewer writes in both, and changes a file that the second
        // one tracks, with no commit.
        w.held("review").await;
        write(&folder.join("empty/new.txt"), "by the reviewer\n");
        write(&folder.join("full/README.md"), "# changed by the reviewer\n");
        write(&folder.join("full/new.txt"), "by the reviewer\n");
        w.go("review");
        let failed = w
            .lane(&plan_id, &a, "the lane failed", |lane| lane.state() == LaneState::Failed)
            .await;
        assert_eq!(
            failed.problem,
            "the reviewer changed files: empty/new.txt, full/README.md, full/new.txt"
        );
        assert_eq!(failed.steps[0].state(), StepState::Failed);
        assert_eq!(w.prompts().len(), 2, "its task and one review");
        w.c.w.registry.shutdown().await;
    }

    /// Review finding: a mark of the index hides a file from `git add -u`.
    /// The marks that the workspace had before the round (an edit that the
    /// owner hides, a path of a sparse checkout) are no change of the
    /// reviewer; a file that the reviewer marks and changes is one.
    #[tokio::test(flavor = "multi_thread")]
    async fn e3011_a_file_that_the_reviewer_hides_with_a_mark_fails_the_lane_and_older_marks_do_not() {
        let w = World::new().await;
        let (plan, a) = reviewed_lane(&w).await;
        let plan_id = plan.plan_id.clone();
        w.start(&plan);
        w.held("task").await;
        let folder = w.c.w.folder(&lane_of(&w.plan(&plan_id), &a).workspace_id);
        for name in ["local.cfg", "sparse.txt", "kept.txt"] {
            write(&folder.join(name), "as committed\n");
        }
        super::world::git(&folder, &["add", "local.cfg", "sparse.txt", "kept.txt"]);
        super::world::git(&folder, &["commit", "-q", "-m", "three files"]);
        super::world::git(&folder, &["update-index", "--assume-unchanged", "local.cfg"]);
        write(&folder.join("local.cfg"), "the owner's own\n");
        super::world::git(&folder, &["update-index", "--skip-worktree", "sparse.txt"]);
        std::fs::remove_file(folder.join("sparse.txt")).expect("removed");
        w.go("task");
        w.held("review").await;
        super::world::git(&folder, &["update-index", "--assume-unchanged", "kept.txt"]);
        write(&folder.join("kept.txt"), "by the reviewer\n");
        w.go("review");
        let failed = w
            .lane(&plan_id, &a, "the lane failed", |lane| lane.state() == LaneState::Failed)
            .await;
        assert_eq!(failed.problem, "the reviewer changed files: kept.txt");
        w.c.w.registry.shutdown().await;
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3011_the_check_runs_no_program_of_a_nested_repository_opens_no_fifo_and_follows_no_link() {
        let w = World::new().await;
        let (plan, a) = reviewed_lane(&w).await;
        let plan_id = plan.plan_id.clone();
        w.start(&plan);
        w.held("task").await;
        let folder = w.c.w.folder(&lane_of(&w.plan(&plan_id), &a).workspace_id);
        // A file monitor that a reviewer wrote into the config of a nested
        // repository, and one of a git folder that a `.git` file names.
        let marker = w.c.bin.join("marker");
        let monitor = w.c.bin.join("monitor.sh");
        write(&monitor, &format!("#!/bin/sh\necho ran >> '{}'\n", marker.display()));
        std::fs::set_permissions(&monitor, std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("mode");
        let monitor = monitor.to_string_lossy().into_owned();
        super::world::repo(&folder.join("full"));
        super::world::git(&folder.join("full"), &["config", "core.fsmonitor", &monitor]);
        let elsewhere = w.c.bin.join("elsewhere.git");
        super::world::git(&w.c.bin, &["init", "-q", "--bare", "elsewhere.git"]);
        super::world::git(&elsewhere, &["config", "core.fsmonitor", &monitor]);
        write(&folder.join("linked/.git"), &format!("gitdir: {}\n", elsewhere.display()));
        write(&folder.join("linked/kept.txt"), "kept\n");
        // FIFOs, in the workspace and in a nested repository: none is opened.
        for fifo in [folder.join("pipe"), folder.join("full/pipe")] {
            let made = std::process::Command::new("mkfifo").arg(&fifo).status().expect("mkfifo");
            assert!(made.success());
        }
        // A link to a file out of the workspace. (A link to a folder there is
        // in `e3011_a_path_that_git_lists_never_leads_out_of_the_workspace`.)
        let outside = w.c.bin.join("outside.txt");
        write(&outside, "one\n");
        std::os::unix::fs::symlink(&outside, folder.join("full/outside")).expect("a link");
        w.go("task");

        w.lane(&plan_id, &a, "the review runs", |lane| lane.state() == LaneState::Review)
            .await;
        w.held("review").await;
        // What a link names outside changes: not a change of the workspace.
        write(&outside, "two\n");
        write(&folder.join("full/new.txt"), "by the reviewer\n");
        w.go("review");
        let failed = w
            .lane(&plan_id, &a, "the lane failed", |lane| lane.state() == LaneState::Failed)
            .await;
        assert!(!marker.exists(), "a file monitor of a nested repository ran");
        assert_eq!(failed.problem, "the reviewer changed files: full/new.txt");
        w.c.w.registry.shutdown().await;
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3011_past_its_bounds_the_check_of_a_review_fails_closed() {
        let w = World::new().await;
        let (plan, a) = reviewed_lane(&w).await;
        let plan_id = plan.plan_id.clone();
        w.start(&plan);
        w.held("task").await;
        // An untracked file above the bytes that the check reads, with no
        // block on the disk: it is never read.
        let folder = w.c.w.folder(&lane_of(&w.plan(&plan_id), &a).workspace_id);
        let huge = std::fs::File::create(folder.join("huge.bin")).expect("a file");
        huge.set_len(PLAN_REVIEW_UNSEEN_BYTES_MAX + 1).expect("its size");
        w.go("task");
        w.held("review").await;
        w.go("review");
        let failed = w
            .lane(&plan_id, &a, "the lane failed", |lane| lane.state() == LaneState::Failed)
            .await;
        assert_eq!(failed.problem, "the reviewer's changes could not be checked");
        assert_eq!(w.prompts().len(), 2, "its task and one review");
        w.c.w.registry.shutdown().await;
    }

    #[test]
    fn e3011_a_path_that_git_lists_never_leads_out_of_the_workspace() {
        let dir = tempfile::tempdir().expect("a folder");
        let (top, outside) = (dir.path().join("top"), dir.path().join("outside"));
        std::fs::create_dir_all(top.join("in")).expect("folders");
        std::fs::create_dir_all(&outside).expect("a folder");
        let big = usize::try_from(CHECKPOINT_FILE_MAX_BYTES).expect("a size") + 1;
        std::fs::write(outside.join("secret.bin"), vec![b's'; big]).expect("written");
        std::os::unix::fs::symlink(&outside, top.join("in/away")).expect("a link");
        let opened = crate::helpers::open_folder(&top).expect("open");
        for bad in [
            &b"../outside/secret.bin"[..],
            b"in/../../outside/secret.bin",
            b"/etc/hosts",
            b"in//x",
            b"./x",
        ] {
            assert!(below(&opened, bad).is_err(), "{}", String::from_utf8_lossy(bad));
        }
        // A link on the way is not gone through.
        assert!(below(&opened, b"in/away/secret.bin").expect("a plain path").is_none());
        let mut reading = Reading::default();
        reading.big(&opened, b"in/away/secret.bin").expect("read");
        reading.folder(&opened, b"in/away").expect("read");
        assert!(reading.unseen.is_empty(), "{:?}", reading.unseen);
        // The link itself, in a folder that is read whole, is its target text.
        reading.folder(&opened, b"in").expect("read");
        let link = reading.unseen.get(&b"in/away"[..]).expect("the link");
        assert!(link.starts_with("a link to "), "{link}");
        assert_eq!(reading.entries, 2, "the folder and the link");
    }

    #[test]
    fn e3011_a_read_of_the_check_stops_past_its_bounds() {
        let dir = tempfile::tempdir().expect("a folder");
        let top = dir.path().join("top");
        std::fs::create_dir_all(top.join("many")).expect("a folder");
        std::fs::create_dir_all(top.join("one")).expect("a folder");
        // The folder counts as one entry: one file more is one too many.
        for n in 0..PLAN_REVIEW_UNSEEN_MAX {
            std::fs::write(top.join(format!("many/{n}")), b"").expect("written");
        }
        let opened = crate::helpers::open_folder(&top).expect("open");
        let error = Reading::default().folder(&opened, b"many").expect_err("past the entries");
        assert!(error.message.contains("entries"), "{error}");
        std::fs::remove_file(top.join("many/0")).expect("removed");
        let mut within = Reading::default();
        within.folder(&opened, b"many").expect("within the entries");
        assert_eq!(within.entries, PLAN_REVIEW_UNSEEN_MAX);
        // A file above the bytes is not read: it has no block on the disk.
        let huge = std::fs::File::create(top.join("one/huge")).expect("a file");
        huge.set_len(PLAN_REVIEW_UNSEEN_BYTES_MAX + 1).expect("its size");
        let error = Reading::default().folder(&opened, b"one").expect_err("past the bytes");
        assert!(error.message.contains("bytes"), "{error}");
    }

    #[test]
    fn e3011_two_names_that_differ_only_in_bytes_that_are_not_utf8_are_told_apart() {
        // APFS refuses such names; ext4 takes them. As git lists them:
        let (one, two) = (b"data-\xfe.bin".to_vec(), b"data-\xff.bin".to_vec());
        assert_eq!(String::from_utf8_lossy(&one), String::from_utf8_lossy(&two), "one text");
        let listed = [one.as_slice(), b"\0", two.as_slice(), b"\0"].concat();
        assert_eq!(entries(&listed).collect::<Vec<_>>(), [one.as_slice(), two.as_slice()]);
        let read = |first: &str, second: &str| Unseen::from([(one.clone(), first.to_string()), (two.clone(), second.to_string())]);
        let before = read("hash-1", "hash-2");
        assert_eq!(before.len(), 2, "two entries");
        // A change to either is seen, and names that one only.
        assert_eq!(
            unseen_changes(&before, &read("hash-3", "hash-2")).collect::<Vec<_>>(),
            std::slice::from_ref(&one)
        );
        assert_eq!(
            unseen_changes(&before, &read("hash-1", "hash-3")).collect::<Vec<_>>(),
            std::slice::from_ref(&two)
        );
        assert_eq!(unseen_changes(&before, &before).count(), 0);
        let gone = Unseen::from([(two.clone(), "hash-2".to_string())]);
        assert_eq!(unseen_changes(&before, &gone).collect::<Vec<_>>(), [one]);
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3011_a_review_whose_files_cannot_be_compared_fails_the_lane_closed() {
        let w = World::new().await;
        let (plan, a) = reviewed_lane(&w).await;
        let plan_id = plan.plan_id.clone();
        w.start(&plan);
        w.held("task").await;
        w.go("task");
        // While the reviewer works, the worktree loses its link to git:
        // nothing can be compared after its turn.
        w.held("review").await;
        let workspace_id = lane_of(&w.plan(&plan_id), &a).workspace_id.clone();
        std::fs::remove_file(w.c.w.folder(&workspace_id).join(".git")).expect("removed");
        w.go("review");
        let failed = w
            .lane(&plan_id, &a, "the lane failed", |lane| lane.state() == LaneState::Failed)
            .await;
        assert_eq!(failed.problem, "the reviewer's changes could not be checked");
        assert_eq!(failed.steps[0].state(), StepState::Failed);
        assert_eq!(
            w.plan_lines(&plan, 2).await,
            [
                "Plan \"Two things\": the lane \"the button\" failed: the reviewer's changes could not be checked",
                "Plan \"Two things\" ended. Failed: \"the button\" (the reviewer's changes could not be checked).",
            ]
        );
        assert_eq!(w.prompts().len(), 2, "its task and one review: no second ask");
        w.c.w.registry.shutdown().await;
    }

    #[test]
    fn e3011_a_lane_at_the_weekly_limit_is_stepped_again_after_plan_recheck_or_at_its_reset() {
        assert_eq!(PLAN_RECHECK, Duration::from_secs(600));
        // The clock at 1,000 ms, then moved on by an hour.
        for now in [1_000, 3_601_000] {
            assert_eq!(recheck_at(now, 0), now + 600_000, "no reset time");
            assert_eq!(recheck_at(now, now + 2_000), now + 2_000, "a reset before it");
            assert_eq!(recheck_at(now, now + 7_200_000), now + 600_000, "a reset after it");
        }
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3011_a_lane_at_the_weekly_limit_with_no_reset_time_has_a_time_to_be_stepped_again() {
        let w = World::new().await;
        let now = now_ms();
        let sample = LimitSampleRow {
            ts_ms: now,
            account: "a".into(),
            agent: "claude".into(),
            window: "seven_day".into(),
            used_percent: Some(98.0),
            resets_at_ms: None,
            status: "allowed_warning".into(),
            source: "event".into(),
            trigger: "event".into(),
            chat_id: None,
            turn_id: None,
        };
        let rows = UsageRows {
            limits: vec![sample],
            ..Default::default()
        };
        w.c.w.store.lock().expect("lock").insert_usage(&rows).expect("a sample");
        // In the store only: this test is its driver.
        let plan = a_plan(vec![a_lane(&w, "the button", 1, off())]);
        w.c.w.store.lock().expect("lock").put_plan(&plan).expect("stored");
        let before = now_ms();
        let turned = plan_turn(w.engine(), &plan.plan_id, true, false, None).await.expect("a turn");
        let after = now_ms();
        let lane = w.plan(&plan.plan_id).lanes[0].clone();
        assert_eq!(
            (lane.state(), lane.waits.as_str()),
            (LaneState::Waiting, "waits for the weekly limit of a")
        );
        let recheck = 600_000;
        let at = turned.wake_at_ms.expect("a time to step it again, with no event");
        assert!(before + recheck <= at && at <= after + recheck, "{before} {at} {after}");
        w.c.w.registry.shutdown().await;
    }

    async fn report_hub(w: &World, chat_id: &str, call: Value, worker: bool) -> Value {
        let caller = Caller {
            device_id: CLI_DEVICE_ID.into(),
            local: true,
            connection: 7,
            peer_pid: if worker {
                w.engine().agent_process(chat_id)
            } else {
                let pid = std::process::id();
                Some(bastion_term::pty::ProcessIdentity {
                    pid,
                    start_time: bastion_term::procinfo::start_time(pid).expect("caller start time"),
                })
            },
        };
        let request = pb::HubCall {
            chat_id: chat_id.to_owned(),
            message: call.to_string(),
        };
        let reply = w.engine().hub_call(request, &caller).await.expect("hub response");
        serde_json::from_str(&reply.reply).expect("JSON")
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e4806_a_full_short_window_disqualifies_the_only_account_until_reset() -> Result<(), EngineError> {
        let w = World::new().await;
        let lane = a_lane(&w, "sample", 1, off());
        let now = now_ms();
        let mut sample = LimitSampleRow {
            ts_ms: now,
            account: "a".into(),
            agent: "claude".into(),
            window: "five_hour".into(),
            used_percent: Some(100.0),
            resets_at_ms: Some(now + 60_000),
            status: "limited".into(),
            source: "event".into(),
            trigger: "event".into(),
            chat_id: None,
            turn_id: None,
        };
        let save = |sample| {
            w.engine().store(|s| {
                s.insert_usage(&UsageRows {
                    limits: vec![sample],
                    ..Default::default()
                })
            })
        };
        save(sample.clone())?;
        assert!(
            routing::unavailable(w.engine(), &lane)
                .await
                .is_some_and(|s| s.contains("usage limit"))
        );
        sample.ts_ms += 1;
        sample.resets_at_ms = Some(now);
        save(sample)?;
        assert!(routing::unavailable(w.engine(), &lane).await.is_none());
        w.c.w.registry.shutdown().await;
        Ok(())
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e4801_resolution_checks_the_default_route_and_reminder_times_after_restart() -> Result<(), EngineError> {
        let mut w = World::new().await;
        let mut plan = a_plan(vec![a_lane(&w, "the export", 1, off())]);
        plan.thread_id = w.thread().await;
        plan.requires_worker_reports = true;
        w.start(&plan);
        let id = &plan.plan_id;
        let blocked = w
            .lane(id, &plan.lanes[0].lane_id, "missing report", |l| l.state() == LaneState::NeedsYou)
            .await;
        w.c.w.restart(true).await;
        let retry = blocked.tasks[0]
            .attempt
            .as_ref()
            .ok_or_else(|| EngineError::invalid("missing attempt"))?;
        let prior = w.engine().store(|s| s.previous_chief_attempts(id, &blocked.tasks[0].task_id))?;
        assert_eq!(prior.len(), 1);
        assert!(retry.report_only);
        assert!(prior[0].started_ms < retry.started_ms);
        assert_eq!(prior[0].ended_ms, retry.started_ms);
        let original = w.plan(id);
        let resolve = pb::ResolveWorkerAttempt {
            plan_id: id.clone(),
            work_revision: original.work_revision.clone(),
            lane_id: blocked.lane_id,
            task_id: blocked.tasks[0].task_id.clone(),
            prompt_id: prior[0].prompt_id.clone(),
            resolution: "Private resolution".into(),
        };
        for (model, effort) in [("other", ""), ("", "high")] {
            w.engine()
                .update_chat(pb::UpdateChat {
                    chat_id: blocked.chat_id.clone(),
                    model: Some(model.into()),
                    effort: Some(effort.into()),
                    ..Default::default()
                })
                .await?;
            assert!(w.engine().resolve_worker_attempt(resolve.clone()).await.is_err());
            assert_eq!(w.plan(id), original);
        }
        assert!(!w.prompts().iter().any(|(_, text)| text.contains(&resolve.resolution)));
        w.c.w.registry.shutdown().await;
        Ok(())
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e4801_blocked_turn_restart_resolution_and_late_submission() {
        let mut w = World::new().await;
        w.gate("export", "Make the export");
        w.gate("resolved", "Fixture provided");
        w.gate("next", "Make the example");
        let mut first = a_lane(&w, "the export", 1, off());
        first.tasks.push(a_lane(&w, "the example", 2, off()).tasks.remove(0));
        let lane_id = first.lane_id.clone();
        let mut plan = a_plan(vec![first]);
        plan.thread_id = w.thread().await;
        plan.requires_worker_reports = true;
        w.start(&plan);
        let id = &plan.plan_id;
        let lane = w
            .lane(id, &lane_id, "the assignment is persisted", |l| l.tasks[0].attempt.is_some())
            .await;
        w.held("export").await;
        let chat = &lane.chat_id;
        let prompt = &lane.tasks[0].attempt.as_ref().expect("assigned").prompt_id;
        let list = json!({"jsonrpc":"2.0","id":1,"method":"tools/list"});
        let has_tool = |result: Value| {
            result["result"]["tools"]
                .as_array()
                .is_some_and(|tools| tools.iter().any(|tool| tool["name"] == "report_to_chief"))
        };
        assert!(has_tool(report_hub(&w, chat, list.clone(), true).await));
        assert!(!has_tool(report_hub(&w, chat, list.clone(), false).await));
        assert!(!has_tool(report_hub(&w, &plan.thread_id, list.clone(), true).await));
        let report = |assignment: &str, outcome: &str| {
            json!({"jsonrpc":"2.0","id":2,"method":"tools/call","params":{
                "name":"report_to_chief","arguments":{"assignment":assignment,"outcome":outcome,"summary":"Missing fixture"}
            }})
        };
        let blocked = report(prompt, "blocked");
        for _ in 0..2 {
            let response = report_hub(&w, chat, blocked.clone(), true).await;
            assert!(text_of(&response).0.starts_with("Report recorded"), "{response}");
        }
        assert!(text_of(&report_hub(&w, chat, report(prompt, "completed"), true).await).1);
        assert_eq!(w.plan(id).lanes[0].tasks[0].state(), TaskState::Running);
        w.go("export");
        let blocked = w.lane(id, &lane_id, "worker blocked", |l| l.state() == LaneState::NeedsYou).await;
        assert_eq!(blocked.tasks[1].state(), TaskState::Waiting);
        assert!(w.creates().is_empty());
        assert!(!has_tool(report_hub(&w, chat, list, true).await));
        w.c.w.restart(true).await;
        w.engine().hold_chief_wakes();
        let persisted = w.plan(id);
        assert_eq!(persisted.lanes[0], blocked);
        let resolve = pb::ResolveWorkerAttempt {
            plan_id: id.to_string(),
            work_revision: persisted.work_revision,
            lane_id: lane_id.clone(),
            task_id: blocked.tasks[0].task_id.clone(),
            prompt_id: prompt.to_string(),
            resolution: "Fixture provided".into(),
        };
        w.engine()
            .resolve_worker_attempt(resolve.clone())
            .await
            .expect("resume current attempt");
        assert!(w.engine().resolve_worker_attempt(resolve).await.is_err());
        w.held("resolved").await;
        let current = w.plan(id).lanes[0].tasks[0]
            .attempt
            .as_ref()
            .expect("new assignment")
            .prompt_id
            .clone();
        assert_ne!(&current, prompt);
        assert!(text_of(&report_hub(&w, chat, report(prompt, "completed"), true).await).1);
        let response = report_hub(&w, chat, report(&current, "completed"), true).await;
        assert!(text_of(&response).0.starts_with("Report recorded"), "{response}");
        w.go("resolved");
        w.held("next").await;
        assert_eq!(w.plan(id).lanes[0].tasks[0].state(), TaskState::Done);
        assert_eq!(w.prompts().iter().filter(|(_, text)| text.contains("Make the example")).count(), 1);
        w.go("next");
        let omitted = w
            .lane(id, &lane_id, "unconfirmed after a reminder", |l| l.state() == LaneState::NeedsYou)
            .await;
        assert_eq!(
            omitted.tasks[1].attempt.as_ref().expect("assignment").outcome(),
            pb::WorkerOutcome::Unconfirmed
        );
        assert_eq!(
            w.prompts()
                .iter()
                .filter(|(_, text)| text.contains("Report only on the work"))
                .count(),
            1
        );
        assert!(w.creates().is_empty());
        w.c.w.registry.shutdown().await;
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e4801_stop_wins_against_a_report_waiting_to_be_stored() {
        let w = World::new().await;
        w.gate("task", "Commit this task alone");
        let mut lane = a_lane(&w, "the export", 1, off());
        lane.tasks.push(a_lane(&w, "the example", 2, off()).tasks.remove(0));
        let mut plan = a_plan(vec![lane]);
        plan.thread_id = w.thread().await;
        plan.requires_worker_reports = true;
        w.start(&plan);
        w.held("task").await;
        let lane = &w.plan(&plan.plan_id).lanes[0];
        let engine = w.engine();
        let chat = w.c.listed(&lane.chat_id);
        let prompt = &lane.tasks[0].attempt.as_ref().expect("assigned").prompt_id;
        let caller = Caller {
            device_id: CLI_DEVICE_ID.into(),
            local: true,
            connection: 7,
            peer_pid: engine.agent_process(&chat.chat_id),
        };
        assert!(worker_report::offered(engine, &chat, None).await.is_some());
        let guard = engine
            .inner
            .hub_calls
            .register(caller.connection, &json!(1), &chat.chat_id)
            .expect("live call");
        let stop = pb::StopPlan {
            plan_id: plan.plan_id.clone(),
            lane_id: lane.lane_id.clone(),
        };
        let claim = json!({"assignment":prompt, "outcome":"completed", "summary":"Ready"});
        // Queue the owner first, then the already authorized tool. Both
        // requests must get past the same plan lock before writing.
        let line = engine.plan_changes().await;
        let (stopped, report, _) = tokio::join!(
            biased;
            engine.stop_plan(stop),
            worker_report::submit(engine, &chat, claim, &guard, &caller),
            async { drop(line) }
        );
        let stopped = stopped.expect("stopped");
        assert!(matches!(
            report,
            None | Some(bastion_agent::hub::CallOutcome::Text { is_error: true, .. })
        ));
        let attempt = stopped.lanes[0].tasks[0].attempt.as_ref().expect("kept");
        assert!(attempt.report.is_none());
        assert_eq!(attempt.outcome(), pb::WorkerOutcome::Interrupted);
        w.go("task");
        w.c.turns(&chat.chat_id, 1).await;
        assert_eq!(w.plan(&plan.plan_id), stopped);
        assert_eq!(w.prompts().len(), 1);
        assert!(w.creates().is_empty());
        w.c.w.registry.shutdown().await;
    }
}
